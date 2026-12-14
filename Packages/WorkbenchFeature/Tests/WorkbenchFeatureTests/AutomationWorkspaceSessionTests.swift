import Foundation
import Testing
import AICore
import AgentCore
import AutomationCore
import ExecutionCore
import MacAdapters
@testable import WorkbenchFeature

@Suite(.serialized) @MainActor struct AutomationWorkspaceSessionTests {
    @Test func modesPreserveExactDraftsInvalidBudgetTextAndScheduleFieldsWithoutWriting() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store, session = WorkspaceSession()
            session.agentProfile.name = "Synthetic unsaved Agent"
            session.agentInput = "Synthetic task e\u{301}"
            session.setAgentTokenThresholdEnabled(true); session.setAgentTokenThresholdText("not a number")
            session.setAgentCostThresholdEnabled(true); session.setAgentCostCurrencyText("xy"); session.setAgentCostAmountText("invalid amount")
            session.workflowDraft = .init(name: "Synthetic unsaved workflow", steps: (0..<20).map { index in
                .init(operation: .transform(.trim), input: index == 0 ? .literal("e\u{301}") : .previousOutput)
            })
            session.workflowInput = "Synthetic workflow input"
            session.scheduleEditor.name = "Synthetic unfinished plan"; session.scheduleEditor.workflowID = UUID()
            session.scheduleEditor.daily = true; session.scheduleEditor.hour = 17; session.scheduleEditor.minute = 42
            session.scheduleEditor.timeZone = "Asia/Tokyo"
            let agent = session.agentProfile, workflow = session.workflowDraft
            let original = try Data(contentsOf: fixture.directory.appendingPathComponent("configuration.json"))
            for mode in AgentWorkspaceMode.allCases { session.selectAgentWorkspaceMode(mode) }
            for mode in WorkflowWorkspaceMode.allCases { session.selectWorkflowWorkspaceMode(mode) }
            session.navigate(.tasks(nil), store: store); session.navigate(.agent, store: store); session.navigate(.workflows, store: store)
            #expect(session.agentProfile == agent && session.workflowDraft == workflow)
            #expect(session.agentInput == "Synthetic task e\u{301}" && session.workflowInput == "Synthetic workflow input")
            #expect(session.agentRunTokenText == "not a number" && session.agentCostCurrencyText == "xy" && session.agentCostAmountText == "invalid amount")
            #expect(session.scheduleEditor.name == "Synthetic unfinished plan" && session.scheduleEditor.hour == 17 && session.scheduleEditor.minute == 42 && session.scheduleEditor.timeZone == "Asia/Tokyo")
            #expect(try Data(contentsOf: fixture.directory.appendingPathComponent("configuration.json")) == original)
            await fixture.assertNoExecution()
            await session.waitForScheduleEditorShutdown()
        }
    }

    @Test func previewUsesTheExecutionScenesAndOverridesWithoutCredentialsOrDiscovery() async throws {
        let fixture = try WorkflowIntegrationFixture(allowContextCapture: true)
        await fixture.stopAutomaticWork()
        do {
            let store = fixture.store
            store.updateSessionConfiguration { $0.endpoint = "https://synthetic.invalid/v1/chat/completions" }
            store.updateSessionConfiguration { $0.model = "synthetic-global" }
            store.updateSessionConfiguration { $0.aiModelSettings.scenes[AIScene.agent.rawValue] = .init(model: "synthetic-agent-scene", maxOutputTokens: 512) }
            store.updateSessionConfiguration { $0.aiModelSettings.scenes[AIScene.translation.rawValue] = .init(model: "synthetic-translation-scene") }
            store.updateSessionConfiguration { $0.aiModelSettings.scenes[AIScene.workflow.rawValue] = .init(model: "synthetic-workflow-scene", maxOutputTokens: 3072) }
            var agent = AgentDefinition(); agent.name = "Synthetic preview"
            #expect(try store.agentWorkspacePreview(agent).settings.configuration.model == "synthetic-agent-scene")
            agent.modelOptions = .init(model: "synthetic-agent-override", maxOutputTokens: 1024)
            let agentPreview = try store.agentWorkspacePreview(agent)
            #expect(agentPreview.settings.configuration.model == "synthetic-agent-override" && agentPreview.contract.perRequestOutputLimit == 1024)
            var first = AIActionPreset(name: "Synthetic inherited action", prompt: "Synthetic prompt")
            first.scene = .translation
            var second = AIActionPreset(name: "Synthetic overridden action", prompt: "Second synthetic prompt")
            second.modelOptions = .init(model: "synthetic-step-override", maxOutputTokens: 2048)
            store.updateSessionConfiguration { $0.aiActions = [first, second] }
            let workflow = WorkflowDefinition(name: "Synthetic preview workflow", steps: [
                .init(operation: .aiAction(first.id), input: .literal("Synthetic fixed input")),
                .init(operation: .aiAction(second.id), input: .previousOutput)
            ])
            store.updateSessionConfiguration { $0.workflows = [workflow] }
            let preview = try store.workflowWorkspacePreview(workflow)
            #expect(preview.steps.map { $0.settings?.configuration.model } == ["synthetic-workflow-scene", "synthetic-step-override"])
            #expect(preview.steps.map { $0.settings?.configuration.maxOutputTokens } == [3072, 2048])
            #expect(preview.plan.limits.maxSteps == 20 && preview.plan.limits.maxOutputBytes == 1_048_576)
            let review = store.scheduleReview(workflow.id)
            #expect(review.contains("synthetic-workflow-scene") && review.contains("synthetic-step-override") && review.contains("Synthetic fixed input"))
            #expect(!review.contains("synthetic-translation-scene") && !review.contains("synthetic-global"))
            await fixture.assertNoExecution()
            await fixture.cleanup()
        } catch { await fixture.cleanup(); throw error }
    }

    @Test func acceptedWorkflowUsesReturnedUUIDDespiteUnrelatedTaskInsertionAndPreservesFrozenDraft() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store, session = WorkspaceSession()
            store.inputCommitAllowed = { true }
            session.workflowDraft = .init(name: "Synthetic current unsaved draft", steps: [.init(operation: .transform(.uppercase), input: .literal("old text"))])
            session.workflowInput = ""
            var routedID: UUID?
            store.onOpenWorkspace = { route in
                if case .tasks(let id) = route { routedID = id }
                store.tasks.insert(.init(id: UUID(), title: "Synthetic unrelated task", state: .completed), at: 0)
            }
            #expect(session.canRunWorkflowWorkspace(in: store))
            let id = try #require(session.runWorkflowWorkspace(in: store))
            #expect(id == routedID && session.latestWorkflowWorkspaceRunID == id && store.tasks.first?.id != id)
            session.selectWorkflowWorkspaceMode(.edit)
            session.workflowDraft.name = "Synthetic next draft"; session.workflowDraft.steps[0].input = .literal("new text")
            #expect(!session.canRunWorkflowWorkspace(in: store) && session.runWorkflowWorkspace(in: store) == nil)
            try await fixture.drain(id)
            let task = try fixture.task(id)
            #expect(task.title == "Synthetic current unsaved draft" && task.output == "OLD TEXT")
            #expect(session.latestWorkflowWorkspaceRunID == id)
            session.selectWorkflowWorkspaceMode(.run); store.inputCommitAllowed = { false }
            #expect(session.runWorkflowWorkspace(in: store) == nil && session.latestWorkflowWorkspaceRunID == id)
            await session.waitForScheduleEditorShutdown()
        }
    }

    @Test func scheduleEditFailureKeepsIdentityAndLateReviewCannotAffectAnotherSchedule() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store, session = WorkspaceSession(), editor = ScheduleEditorSession()
            let workflow = WorkflowDefinition(name: "Synthetic plan workflow", steps: [.init(operation: .transform(.trim), input: .literal("fixed"))])
            store.updateSessionConfiguration { $0.workflows = [workflow] }
            #expect(await store.addSchedule(name: "Synthetic plan", workflowID: workflow.id, trigger: .interval(seconds: 3600)))
            let saved = try #require(store.schedules.first)
            editor.edit(saved); editor.name = "Synthetic pending rename"
            let file = fixture.directory.appendingPathComponent("schedules/scheduled-workflows.json")
            let bytes = try Data(contentsOf: file)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            editor.save(in: store); await editor.waitForOperations()
            #expect(editor.editing?.id == saved.id && editor.name == "Synthetic pending rename" && !editor.isSaving)
            #expect(store.schedules.first?.definition.name == "Synthetic plan")
            try FileManager.default.removeItem(at: file); try bytes.write(to: file)
            let current = try #require(store.schedules.first)
            session.scheduleEditor.present(current, kind: .remove)
            let first = try #require(session.scheduleEditor.review)
            first.appeared = true
            session.selectWorkflowWorkspaceMode(.schedules)
            #expect(session.workflowWorkspaceMode == .run && session.hasPendingOrDismissingModal)
            session.scheduleEditor.cancelReview(first.id)
            session.scheduleEditor.confirm(first.id, in: store)
            #expect(session.scheduleEditor.review?.id == first.id)
            session.scheduleEditor.didDismiss(first.id)
            session.scheduleEditor.present(current, kind: .acknowledge)
            let second = try #require(session.scheduleEditor.review)
            session.scheduleEditor.didDismiss(first.id)
            #expect(session.scheduleEditor.review?.id == second.id)
            session.scheduleEditor.confirm(first.id, in: store)
            #expect(store.schedules.first?.id == current.id && !second.closed)
            await editor.shutdownAndWait(); await session.waitForScheduleEditorShutdown()
            await fixture.assertNoExecution()
        }
    }

    @Test func serviceLabelsExcludeEmbeddedSecretsAndOnlyPreviewStableDestination() throws {
        let configuration = AIProviderConfiguration(endpoint: try #require(URL(string: "https://user:password@synthetic.invalid/v1?token=private#fragment")), model: "synthetic")
        #expect(automationServiceLabel(configuration) == "https://synthetic.invalid/v1")
    }
    @Test func scheduleSaveCancelledBeforeSchedulingReleasesItsBusyStateWithoutWriting() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let editor = ScheduleEditorSession()
            let workflow = WorkflowDefinition(name: "Synthetic never scheduled", steps: [.init(operation: .transform(.trim), input: .literal("fixed"))])
            fixture.store.updateSessionConfiguration { $0.workflows = [workflow] }
            editor.name = "Synthetic cancelled plan"; editor.workflowID = workflow.id
            editor.save(in: fixture.store); editor.beginShutdown()
            await editor.shutdownAndWait()
            #expect(!editor.isSaving && fixture.store.schedules.isEmpty && !fixture.store.scheduleBusy)
            #expect(await fixture.store.scheduleLedger.snapshots().isEmpty)
            await fixture.assertNoExecution()
        }
    }
    @Test func successfulNewScheduleSaveStoresADisabledDefinitionAndEndsTheDraft() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let editor = ScheduleEditorSession()
            let workflow = WorkflowDefinition(name: "Synthetic saved plan workflow", steps: [.init(operation: .transform(.trim), input: .literal("fixed"))])
            fixture.store.updateSessionConfiguration { $0.workflows = [workflow] }
            editor.name = "Synthetic accepted plan"; editor.workflowID = workflow.id
            editor.save(in: fixture.store); await editor.waitForOperations()
            let saved = try #require(fixture.store.schedules.first)
            #expect(saved.definition.name == "Synthetic accepted plan" && !saved.definition.enabled)
            #expect(editor.name.isEmpty && editor.workflowID == nil && editor.editing == nil && !editor.isSaving)
            await editor.shutdownAndWait(); await fixture.assertNoExecution()
        }
    }
    @Test func disabledOrInvalidSavedCommandsBlockPreviewWithoutDispatch() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store
            store.updateSessionConfiguration { $0.endpoint = "https://synthetic.invalid/v1/chat/completions" }; store.updateSessionConfiguration { $0.model = "synthetic-model" }
            let command = SavedCommand(name: "Synthetic selected command", executable: "/usr/bin/true", workingDirectory: fixture.directory.path)
            store.updateSessionConfiguration { $0.savedCommands = [command] }
            var agent = AgentDefinition(); agent.allowedCommandIDs = [command.id]
            let workflow = WorkflowDefinition(name: "Synthetic selected command workflow", steps: [.init(operation: .savedCommand(command.id))])
            _ = try store.agentWorkspacePreview(agent); _ = try store.workflowWorkspacePreview(workflow)
            #expect(store.setContributionEnabled(false, id: BuiltinContributionID.commands))
            #expect(throws: (any Error).self) { try store.agentWorkspacePreview(agent) }
            #expect(throws: (any Error).self) { try store.workflowWorkspacePreview(workflow) }
            #expect(store.setContributionEnabled(true, id: BuiltinContributionID.commands))
            store.updateSessionConfiguration { $0.savedCommands[0].executable = "relative-command" }
            #expect(throws: (any Error).self) { try store.agentWorkspacePreview(agent) }
            await fixture.assertNoExecution()
        }
    }
}

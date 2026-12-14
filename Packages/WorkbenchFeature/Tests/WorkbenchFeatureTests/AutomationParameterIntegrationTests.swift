import Foundation
import Testing
import AgentCore
import AutomationCore
import ExecutionCore
@testable import WorkbenchFeature

@Suite(.serialized, .timeLimit(.minutes(1))) @MainActor struct AutomationParameterIntegrationTests {
    private func printf(in directory: URL, kind: CommandParameterKind = .text) -> SavedCommand {
        .init(name: "Synthetic parameter printf", executable: "/usr/bin/printf", workingDirectory: directory.path,
              parameterForm: .init(fields: [.init(id: "text", label: "Synthetic text", kind: kind)],
                                   arguments: [.literal("%s"), .value(field: "text")]))
    }
    private func ownedText(_ directory: URL) throws -> [String] {
        let enumerator = try #require(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]))
        var result: [String] = []
        for case let file as URL in enumerator {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if values.isRegularFile == true, values.isSymbolicLink != true {
                result.append(String(decoding: try Data(contentsOf: file), as: UTF8.self))
            }
        }
        return result
    }
    @Test func sameCommandHasIndependentStepBindingsExactApprovalsAndNoRetainedAnswers() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store, command = printf(in: fixture.directory)
            let first = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["text": .stepInput])
            let second = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["text": .promptAtRun])
            let workflow = WorkflowDefinition(name: "Synthetic two-step parameters", steps: [first, second])
            store.updateSessionConfiguration { $0.savedCommands = [command]; $0.workflows = [workflow] }
            #expect(store.setTaskMaterialRetention(true))
            let firstValue = "FIRST_AUTOMATION_RUNTIME_SENTINEL e\u{301}"
            let secondValue = "SECOND_AUTOMATION_RUNTIME_SENTINEL ; $HOME"
            let run = try #require(store.runWorkflow(workflow, input: firstValue, parameterAnswers: [second.id: ["text": .value(.text(secondValue))]]))
            for value in [firstValue, secondValue] {
                try await fixture.eventually { store.pendingApprovals.contains { $0.runID == run } }
                let approval = try #require(store.pendingApprovals.first { $0.runID == run })
                #expect(approval.summary == command.executable + " " + ["%s", value].map { String(reflecting: $0) }.joined(separator: " ") + "\n" + command.workingDirectory)
                #expect(store.taskMaterialCaptures[run] == nil)
                store.resolveApproval(approval.id, approved: true)
            }
            try await fixture.drain(run)
            let task = try fixture.task(run)
            #expect(task.status == .completed && task.output == secondValue && task.inputShape == .unretainedAutomationCommandParameters)
            #expect(await fixture.childReceipts(run).count == 2)
            #expect(!store.commandPreparationBudgets.values.contains { $0.executionID == run })
            for body in try ownedText(fixture.directory) {
                #expect(!body.contains("FIRST_AUTOMATION_RUNTIME_SENTINEL") && !body.contains("SECOND_AUTOMATION_RUNTIME_SENTINEL"))
            }
        }
    }
    @Test func invalidOrDeniedBindingsCannotDispatchAndUnknownAnswersFailBeforeTask() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store, command = printf(in: fixture.directory, kind: .integer(minimum: 0, maximum: 10))
            let step = WorkflowStep(operation: .savedCommand(command.id), input: .previousOutput, commandParameters: ["text": .stepInput])
            let workflow = WorkflowDefinition(name: "Synthetic runtime type rejection", steps: [.init(operation: .transform(.trim), input: .literal("not-an-integer")), step])
            store.updateSessionConfiguration { $0.savedCommands = [command] }
            #expect(store.runWorkflow(workflow, input: "", parameterAnswers: [step.id: ["text": .value(.integer(1))]]) == nil)
            await fixture.assertNoExecution()
            let run = try #require(store.runWorkflow(workflow, input: ""))
            try await fixture.drain(run)
            #expect(try fixture.task(run).status == .failed)
            #expect(await fixture.childReceipts(run).isEmpty && store.pendingApprovals.isEmpty)
        }
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store, marker = fixture.directory.appendingPathComponent("denied-parameter-effect")
            let command = SavedCommand(name: "Synthetic touch parameter", executable: "/usr/bin/touch", workingDirectory: fixture.directory.path,
                parameterForm: .init(fields: [.init(id: "path", label: "Path", kind: .filePath)], arguments: [.value(field: "path")]))
            let step = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["path": .promptAtRun])
            store.updateSessionConfiguration { $0.savedCommands = [command] }
            let run = try #require(store.runWorkflow(.init(name: "Synthetic denied typed command", steps: [step]), input: "",
                                                      parameterAnswers: [step.id: ["path": .value(.path(marker.path))]]))
            try await fixture.eventually { store.pendingApprovals.contains { $0.runID == run } }
            let approval = try #require(store.pendingApprovals.first { $0.runID == run })
            store.resolveApproval(approval.id, approved: false); try await fixture.drain(run)
            #expect(try fixture.task(run).status == .cancelled)
            #expect(await fixture.childReceipts(run).isEmpty && !FileManager.default.fileExists(atPath: marker.path))
        }
    }
    @Test func scheduleReviewBindsStaticArgvAndRejectsPromptOrDynamicSourcesBeforeIntent() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store, command = printf(in: fixture.directory)
            let step = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["text": .literal(.text("STATIC_SCHEDULE_VALUE"))])
            let workflow = WorkflowDefinition(name: "Synthetic static parameters", steps: [step])
            store.updateSessionConfiguration { $0.savedCommands = [command]; $0.workflows = [workflow] }
            let original = try store.scheduleFingerprint(workflow.id)
            #expect(store.scheduleReview(workflow.id).contains(String(reflecting: "STATIC_SCHEDULE_VALUE")))
            var edited = workflow; edited.steps[0].commandParameters = ["text": .literal(.text("CHANGED_STATIC_VALUE"))]
            store.updateSessionConfiguration { $0.workflows = [edited] }
            #expect(try store.scheduleFingerprint(edited.id) != original)
            for source in [WorkflowCommandParameterBinding.promptAtRun, .stepInput] {
                edited.steps[0].commandParameters = ["text": source]
                #expect(throws: (any Error).self) { try store.compileWorkflow(edited, interaction: false) }
                #expect(store.runWorkflow(edited, input: "", interaction: false) == nil)
            }
            await fixture.assertNoExecution()
            let run = try #require(store.runWorkflow(workflow, input: "", interaction: false))
            try await fixture.drain(run)
            #expect(try fixture.task(run).output == "STATIC_SCHEDULE_VALUE")
            #expect(store.pendingApprovals.isEmpty)
        }
    }
    @Test func parameterRecoveryRequiresFreshAnswersAndCannotRecoverBodyFromHistory() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store, command = printf(in: fixture.directory)
            let step = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["text": .promptAtRun])
            let workflow = WorkflowDefinition(name: "Synthetic parameter recovery", steps: [step])
            store.updateSessionConfiguration { $0.savedCommands = [command]; $0.workflows = [workflow] }
            let first = try #require(store.runWorkflow(workflow, input: "", parameterAnswers: [step.id: ["text": .value(.text("FIRST_RECOVERY_RUNTIME_SENTINEL"))]]))
            try await fixture.eventually { store.pendingApprovals.contains { $0.runID == first } }
            store.resolveApproval(try #require(store.pendingApprovals.first { $0.runID == first }).id, approved: true)
            try await fixture.drain(first)
            let presentation = AttemptPreparationPresentation(.init(store: .ai, invocationID: first))
            await presentation.refresh(in: store)?.value
            let review = try #require(presentation.review), group = try #require(review.automationParameters.first)
            #expect(presentation.automationAnswers.isEmpty && !presentation.canSubmit(in: store))
            #expect(group.id == step.id && !review.scopePreview.contains("FIRST_RECOVERY_RUNTIME_SENTINEL"))
            #expect(presentation.editAutomationAnswer(groupID: group.id, fieldID: "text", answer: .value(.text("SECOND_RECOVERY_RUNTIME_SENTINEL")),
                                                      definitionFingerprint: group.definitionFingerprint, in: store))
            presentation.setAutomationInputValid(true)
            #expect(presentation.canSubmit(in: store))
            await presentation.confirm(review.id, in: store)?.value
            let second = try #require(presentation.admittedTaskID)
            #expect(second != first && presentation.automationAnswers.isEmpty)
            try await fixture.eventually { store.pendingApprovals.contains { $0.runID == second } }
            let approval = try #require(store.pendingApprovals.first { $0.runID == second })
            #expect(approval.summary.contains("SECOND_RECOVERY_RUNTIME_SENTINEL") && !approval.summary.contains("FIRST_RECOVERY_RUNTIME_SENTINEL"))
            store.resolveApproval(approval.id, approved: true); try await fixture.drain(second)
            #expect(try fixture.task(second).output == "SECOND_RECOVERY_RUNTIME_SENTINEL")
            let rows = await store.aiInvocationStore.list()
            #expect(rows.first { $0.id == second }?.runAttempt?.recoveryOf == first)
            for body in try ownedText(fixture.directory) { #expect(!body.contains("RECOVERY_RUNTIME_SENTINEL")) }
            presentation.invalidate()
        }
    }
    @Test func agentUsesUserPreparedEmptySchemaToolAndDoesNotRetainTheToolAnswer() async throws {
        try await withStoreHTTPFixture(path: "agent-command") { fixture in
            let store = fixture.store, command = printf(in: fixture.directory)
            var agent = AgentDefinition(); agent.name = "Synthetic parameter Agent"; agent.allowedCommandIDs = [command.id]
            store.updateSessionConfiguration { $0.savedCommands = [command]; $0.agents = [agent] }
            #expect(store.setTaskMaterialRetention(true))
            #expect(store.runAgent(agent, input: "Synthetic request") == nil)
            #expect(try await fixture.server.stats()["post_requests"] == 0)
            let run = try #require(store.runAgent(agent, input: "Synthetic request", commandAnswers: [command.id: ["text": .value(.text("original"))]]))
            try await storeEventually { store.pendingApprovals.contains { $0.runID == run } }
            let approval = try #require(store.pendingApprovals.first { $0.runID == run })
            #expect(approval.summary.contains(String(reflecting: "original")) && store.taskMaterialCaptures[run] == nil)
            store.resolveApproval(approval.id, approved: true); try await fixture.drain(run)
            #expect(store.tasks.first { $0.id == run }?.status == .completed)
            #expect(store.tasks.first { $0.id == run }?.inputShape == .unretainedAutomationCommandParameters)
            let stats = try await fixture.server.stats()
            #expect(stats["post_requests"] == 2 && stats["agent_tool_messages"] == 1)
            #expect(!store.commandPreparationBudgets.values.contains { $0.executionID == run })
            for body in try ownedText(fixture.directory) { #expect(!body.contains("original")) }
        }
    }

    @Test func oversizedEscapedAgentReviewFailsPreviewAndRunBeforeCredentialsOrIntent() async throws {
        let fixture = try WorkflowIntegrationFixture(allowContextCapture: true)
        await fixture.stopAutomaticWork()
        do {
            let store = fixture.store, command = printf(in: fixture.directory)
            var agent = AgentDefinition(); agent.allowedCommandIDs = [command.id]
            store.updateSessionConfiguration {
                $0.endpoint = "https://synthetic.invalid/v1/chat/completions"; $0.model = "synthetic-agent-model"
                $0.savedCommands = [command]; $0.agents = [agent]
            }
            let short: [UUID: [String: CommandParameterAnswer]] = [command.id: ["text": .value(.text("bounded synthetic value"))]]
            #expect(try store.agentWorkspacePreview(agent, commandAnswers: short).settings.configuration.model == "synthetic-agent-model")
            // 原始argv约4KiB；转义为可逐字审阅的控制字符后才超限。
            let answer = String(repeating: "\u{1}", count: 4096)
            let answers: [UUID: [String: CommandParameterAnswer]] = [command.id: ["text": .value(.text(answer))]]
            #expect(throws: CommandParameterError.argumentsTooLarge) { try store.prepareAgentCommands(agent, answers: answers) }
            #expect(throws: CommandParameterError.argumentsTooLarge) { try store.agentWorkspacePreview(agent, commandAnswers: answers) }
            // 此夹具的credentialReader一旦被调用就记录测试失败；合法短参数预览证明模型配置可解析。
            #expect(store.runAgent(agent, input: "Synthetic request", commandAnswers: answers) == nil)
            await fixture.assertNoExecution()
            #expect(store.drafts.isEmpty && store.commandPreparationBudgets.isEmpty)
            #expect(await store.invocationStore.list().isEmpty)
            await fixture.cleanup()
        } catch { await fixture.cleanup(); throw error }
    }
}

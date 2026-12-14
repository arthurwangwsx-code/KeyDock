import Foundation
import Testing
import AICore
import AgentCore
import AutomationCore
@testable import WorkbenchFeature

@Suite(.serialized) @MainActor struct AutomationReadinessTests {
    @Test func localWorkflowIsReadyWithoutAnyModelOrService() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store
            store.updateSessionConfiguration { $0.endpoint = ""; $0.model = "" }
            let local = WorkflowDefinition(name: "Synthetic local trim", steps: [.init(operation: .transform(.trim), input: .workflowInput)])
            let result = store.workflowWorkspaceReadiness(local)
            #expect(result.isReady && result.blocker == nil)
            await fixture.assertNoExecution()
        }
    }
    @Test func workflowDefinitionFailuresPointToEditingBeforeModelSetup() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store
            store.updateSessionConfiguration { $0.endpoint = ""; $0.model = "" }
            var workflow = WorkflowDefinition(name: "", steps: [.init(operation: .transform(.trim), input: .workflowInput)])
            #expect(store.workflowWorkspaceReadiness(workflow).blocker == .workflowName)
            workflow.name = "Synthetic workflow"; workflow.steps[0].input = .previousOutput
            #expect(store.workflowWorkspaceReadiness(workflow).blocker == .previousOutput(1))
            workflow.steps = []
            #expect(store.workflowWorkspaceReadiness(workflow).blocker == .workflowSteps)
            workflow.steps = [.init(operation: .aiAction(UUID()), input: .literal("Synthetic input"))]
            #expect(store.workflowWorkspaceReadiness(workflow).blocker == .actionUnavailable)
            await fixture.assertNoExecution()
        }
    }
    @Test func modelSetupIsRequestedOnlyForPreviewThatNeedsAI() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store
            store.updateSessionConfiguration { $0.endpoint = ""; $0.model = "" }
            var agent = AgentDefinition(); agent.name = ""
            #expect(store.agentWorkspaceReadiness(agent).blocker == .agentName)
            agent.name = "Synthetic agent"
            #expect(store.agentWorkspaceReadiness(agent).blocker == .aiConfiguration)
            let action = AIActionPreset(name: "Synthetic action", prompt: "Synthetic prompt")
            store.updateSessionConfiguration { $0.aiActions = [action] }
            let workflow = WorkflowDefinition(name: "Synthetic AI workflow", steps: [.init(operation: .aiAction(action.id), input: .literal("Synthetic input"))])
            let result = store.workflowWorkspaceReadiness(workflow)
            #expect(result.blocker == .aiConfiguration && result.blocker?.opensAISettings == true)
            await fixture.assertNoExecution()
        }
    }
}

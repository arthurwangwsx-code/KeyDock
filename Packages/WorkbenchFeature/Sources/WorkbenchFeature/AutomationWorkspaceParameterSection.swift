import SwiftUI
import ExecutionCore
import KeyDockUI

enum AutomationParameterWorkspace { case agent, workflow }

struct AutomationWorkspaceParameterSection: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    let workspace: AutomationParameterWorkspace
    private var groups: [AutomationParameterGroup] {
        switch workspace {
        case .agent: (try? store.agentParameterGroups(session.agentProfile)) ?? []
        case .workflow: (try? store.workflowParameterGroups(session.workflowDraft)) ?? []
        }
    }
    private var drafts: Binding<AutomationParameterDraftCollection> {
        switch workspace { case .agent: $session.agentParameterDrafts; case .workflow: $session.workflowParameterDrafts }
    }
    private func accepts(_ group: AutomationParameterGroup) -> Bool {
        !store.isShuttingDown && groups.contains { $0.id == group.id && $0.definitionFingerprint == group.definitionFingerprint }
    }
    var body: some View {
        Group {
            if !groups.isEmpty {
                Section(L("Parameters for this run")) {
                    Text(L("Review these values before starting. Each parameterized command requires approval of its exact arguments. Values are not saved in history."))
                        .font(.caption).foregroundStyle(.secondary)
                    AutomationParameterFieldsView(groups: groups, drafts: drafts, acceptsGroup: accepts)
                }.disabled(store.isShuttingDown)
            }
        }
        .onAppear { drafts.wrappedValue.reconcile(groups) }
        .onChange(of: groups.map { $0.id.uuidString + $0.definitionFingerprint }) { _, _ in drafts.wrappedValue.reconcile(groups) }
    }
}

extension WorkspaceSession {
    func agentRunReadiness(in store: WorkbenchModel) -> AutomationWorkspaceReadiness<AgentWorkspacePreview> {
        do {
            let groups = try store.agentParameterGroups(agentProfile)
            let answers = try agentParameterDrafts.answers(for: groups)
            return store.agentWorkspaceReadiness(agentProfile, commandAnswers: answers)
        } catch { return .blocked(.shared(error, fallback: .agentDefinition)) }
    }
    func workflowRunReadiness(in store: WorkbenchModel) -> AutomationWorkspaceReadiness<WorkflowWorkspacePreview> {
        do {
            let groups = try store.workflowParameterGroups(workflowDraft)
            let answers = try workflowParameterDrafts.answers(for: groups)
            return store.workflowWorkspaceReadiness(workflowDraft, input: workflowInput, parameterAnswers: answers)
        } catch { return .blocked(.workflow(error)) }
    }
    func agentRunParameterAnswers(in store: WorkbenchModel) throws -> [UUID: [String: CommandParameterAnswer]] {
        try agentParameterDrafts.answers(for: store.agentParameterGroups(agentProfile))
    }
    func workflowRunParameterAnswers(in store: WorkbenchModel) throws -> [UUID: [String: CommandParameterAnswer]] {
        try workflowParameterDrafts.answers(for: store.workflowParameterGroups(workflowDraft))
    }
}

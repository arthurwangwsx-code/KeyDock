import Foundation
import AutomationCore
import AgentCore

enum WorkspaceDefinitionSaveState: Equatable {
    case notSaved, modified, sourceChanged, saved(Int)

    var title: String {
        switch self {
        case .notSaved: L("Not saved")
        case .modified: L("Unsaved changes")
        case .sourceChanged: L("Saved profile changed")
        case .saved(let version): L("Saved version") + ": \(version)"
        }
    }
    var symbol: String { if case .saved = self { "checkmark.circle" } else { "square.and.pencil" } }
}

extension WorkspaceSession {
    func agentProfileSaveState(in store: WorkbenchModel) -> WorkspaceDefinitionSaveState {
        switch agentEditorSource {
        case .new(let id): return id != agentProfile.id || store.configuration.agents.contains { $0.id == id } ? .sourceChanged : .notSaved
        case .unavailable: return .sourceChanged
        case .saved(let origin):
            guard origin.id == agentProfile.id, store.isCurrentAgentProfileOrigin(origin),
                  let saved = store.configuration.agents.first(where: { $0.id == origin.id }) else { return .sourceChanged }
            return RunDefinitionFingerprint.agentEditFingerprint(agentProfile) == origin.fingerprint ? .saved(saved.version) : .modified
        }
    }

    func workflowSaveState(in store: WorkbenchModel) -> WorkspaceDefinitionSaveState {
        guard let saved = store.configuration.workflows.first(where: { $0.id == workflowDraft.id }) else { return .notSaved }
        let exactText = saved.name.utf8.elementsEqual(workflowDraft.name.utf8)
            && zip(saved.steps, workflowDraft.steps).allSatisfy { old, draft in
                if case .literal(let left) = old.input, case .literal(let right) = draft.input { return left.utf8.elementsEqual(right.utf8) }
                return true
            }
        return saved == workflowDraft && exactText ? .saved(saved.version) : .modified
    }

    @discardableResult func saveAgentProfile(in store: WorkbenchModel) -> Bool {
        guard !agentProfileMutationInProgress, !hasPendingOrDismissingModal else { return false }
        agentProfileMutationInProgress = true; defer { agentProfileMutationInProgress = false }
        agentProfileLoaded = true
        let draft = agentProfile, birth = agentEditorBirth, source = agentEditorSource
        guard store.saveAgentProfile(draft, source: source),
              let saved = store.configuration.agents.first(where: { $0.id == draft.id }),
              let origin = store.agentProfileOrigin(for: saved) else { return false }
        // 保存回调可能改换窗口草稿；提交成功也不能覆盖回调后的新编辑。
        guard agentEditorBirth == birth, agentProfile.id == draft.id,
              let fingerprint = RunDefinitionFingerprint.agentEditFingerprint(draft),
              RunDefinitionFingerprint.agentEditFingerprint(agentProfile) == fingerprint else { return true }
        agentEditorSource = .saved(origin); agentProfile = saved
        return true
    }

    func editAgentProfile(_ value: AgentDefinition, in store: WorkbenchModel) {
        guard !agentProfileMutationInProgress, !hasPendingOrDismissingModal else { return }
        agentProfileMutationInProgress = true; defer { agentProfileMutationInProgress = false }
        agentParameterDrafts.clear()
        agentEditorBirth = UUID()
        agentEditorSource = store.agentProfileOrigin(for: value).map(AgentProfileEditorSource.saved) ?? .unavailable
        agentProfile = value; agentProfileLoaded = true
    }

    func newAgentProfile() {
        guard !agentProfileMutationInProgress, !hasPendingOrDismissingModal else { return }
        agentProfileMutationInProgress = true; defer { agentProfileMutationInProgress = false }
        agentParameterDrafts.clear()
        let profile = AgentDefinition()
        agentEditorBirth = UUID(); agentEditorSource = .new(profile.id)
        agentProfile = profile; agentProfileLoaded = true
    }

    func copyAgentDraftToNewProfile() {
        guard !agentProfileMutationInProgress, !hasPendingOrDismissingModal else { return }
        agentProfileMutationInProgress = true; defer { agentProfileMutationInProgress = false }
        agentParameterDrafts.clear()
        var draft = agentProfile; draft.id = UUID(); draft.version = 1
        let token = agentRunTokenText, currency = agentCostCurrencyText, amount = agentCostAmountText
        agentEditorBirth = UUID(); agentEditorSource = .new(draft.id); agentProfile = draft; agentProfileLoaded = true
        agentRunTokenText = token; agentCostCurrencyText = currency; agentCostAmountText = amount
    }

    func loadInitialAgentProfile(in store: WorkbenchModel) {
        guard !agentProfileLoaded else { return }
        if let first = store.configuration.agents.first { editAgentProfile(first, in: store) }
        else { newAgentProfile() }
    }

    @discardableResult func saveWorkflow(in store: WorkbenchModel) -> Bool {
        guard sourceRemoval == nil, !sourceRemovalDismissing else { return false }
        let current = store.configuration.workflows.first { $0.id == workflowDraft.id }
        if let origin = workflowEditorOrigin, origin.id == workflowDraft.id {
            guard let current, store.objectFingerprint(current) == origin.fingerprint else {
                store.workspaceNoticeMessage = noticeKey("This workflow was removed or changed. Keep this draft and choose New workflow or edit the current version."); return false
            }
        } else if current != nil {
            store.workspaceNoticeMessage = noticeKey("This workflow was removed or changed. Keep this draft and choose New workflow or edit the current version."); return false
        }
        guard store.saveWorkflow(workflowDraft), let saved = store.configuration.workflows.first(where: { $0.id == workflowDraft.id }) else { return false }
        workflowDraft = saved
        workflowEditorOrigin = store.objectFingerprint(saved).map { (saved.id, $0) }
        return true
    }
    func editWorkflow(_ value: WorkflowDefinition, in store: WorkbenchModel) {
        guard sourceRemoval == nil, !sourceRemovalDismissing else { return }
        guard !hasPendingOrDismissingModal else { return }
        workflowParameterDrafts.clear()
        workflowDraft = value; workflowEditorOrigin = store.objectFingerprint(value).map { (value.id, $0) }
    }
    func newWorkflow() {
        guard sourceRemoval == nil, !sourceRemovalDismissing else { return }
        guard !hasPendingOrDismissingModal else { return }
        workflowParameterDrafts.clear()
        workflowDraft = WorkflowDefinition(name: "", steps: [.init(operation: .transform(.trim))]); workflowEditorOrigin = nil
    }
}

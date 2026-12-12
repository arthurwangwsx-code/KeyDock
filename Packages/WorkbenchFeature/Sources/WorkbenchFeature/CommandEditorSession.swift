import Foundation
import ExecutionCore

struct CommandEditorPresentation: Identifiable {
    let id = UUID()
    let draftID: UUID
    var dismissing = false
}

extension SettingsSession {
    /// 预算、队列领取和草稿发布共用占位；willSet回调看不到可再次领取的空窗口。
    @discardableResult func beginCommandEditor(_ definition: SavedCommand, source: CommandEditorSource,
                                               reviewID: UUID? = nil) -> Bool {
        guard canBeginSavedItemEditor, let store = commandEditingStore else { return false }
        commandEditorTransition = true; defer { finishCommandEditorTransition() }
        let id = UUID()
        guard let limits = try? CommandEditorDraft.limits(for: definition), store.reserveCommandEditor(id, bytes: limits.budgetBytes) else { return false }
        guard !commandEditorCancelTransition, !store.isShuttingDown else { store.releaseCommandEditor(id); return false }
        guard let draft = try? CommandEditorDraft(definition, source: source, sourceRunID: reviewID, id: id) else { store.releaseCommandEditor(id); return false }
        commandEditorStaging = draft
        if let reviewID {
            guard let pending = store.pendingCommandReviews.first(where: { $0.id == reviewID }),
                  RunDefinitionFingerprint.commandEditFingerprint(pending.command) == RunDefinitionFingerprint.commandEditFingerprint(definition),
                  store.takeCommandReview(reviewID) != nil else { store.releaseCommandEditor(draft.id); return false }
        }
        draft.onClosed = { [weak self, weak draft] in
            guard let self, let draft else { return }
            self.commandEditorClosed(draft.id)
        }
        commandEditor = draft
        commandEditorReferencesChanged()
        if commandEditorCancelTransition || store.isShuttingDown { draft.invalidate() }
        if !draft.closed, commandEditor === draft, commandEditorVisible {
            commandEditorPresentation = .init(draftID: draft.id)
        }
        if commandEditorCancelTransition || store.isShuttingDown { draft.invalidate() }
        return !draft.closed && commandEditor === draft
    }
    public func ownsCommandReview(_ id: UUID) -> Bool {
        commandEditor?.closed == false && commandEditor?.sourceRunID == id && commandEditorPresentation?.dismissing == false
    }
    func ownsCommandEditorPresentation(_ presentationID: UUID, draftID: UUID) -> Bool {
        commandEditorVisible && commandEditorPresentation?.id == presentationID && commandEditorPresentation?.draftID == draftID &&
            commandEditorPresentation?.dismissing == false && commandEditor?.id == draftID && commandEditor?.closed == false
    }
    public func invalidateCommandEditor() {
        if commandEditorTransition { commandEditorCancelTransition = true }
        (commandEditor ?? commandEditorStaging)?.invalidate()
    }
    func cancelCommandEditor(_ id: UUID) {
        guard (commandEditor ?? commandEditorStaging)?.id == id else { return }
        invalidateCommandEditor()
    }
    func commandEditorVisibilityChanged() {
        if commandEditorTransition { commandEditorVisibilityDirty = true }
        guard !commandEditorTransition else { return }
        commandEditorTransition = true; defer { finishCommandEditorTransition() }
        if !commandEditorVisible {
            if var presentation = commandEditorPresentation, !presentation.dismissing { presentation.dismissing = true; commandEditorPresentation = presentation }
        } else if commandEditorPresentation == nil, let draft = commandEditor, !draft.closed {
            commandEditorPresentation = .init(draftID: draft.id)
        }
    }
    func commandEditorDidAppear(_ presentationID: UUID) {
        guard let presentation = commandEditorPresentation, presentation.id == presentationID,
              let draft = commandEditor, ownsCommandEditorPresentation(presentationID, draftID: draft.id) else { return }
        draft.appeared = true
    }
    func commandEditorRequestedDismiss(_ presentationID: UUID) {
        guard let presentation = commandEditorPresentation, presentation.id == presentationID,
              !presentation.dismissing, commandEditorVisible else { return }
        cancelCommandEditor(presentation.draftID)
    }
    func commandEditorDidDismiss(_ presentationID: UUID) {
        guard commandEditorPresentation?.id == presentationID else { return }
        if commandEditorTransition { commandEditorPendingDismiss = presentationID; return }
        commandEditorTransition = true; defer { finishCommandEditorTransition() }
        let suspended = commandEditorPresentation?.dismissing == true
        commandEditorPresentation = nil
        guard let draft = commandEditor else { return }
        draft.appeared = false
        if !suspended && !draft.closed { draft.invalidate() }
        if draft.closed { releaseCommandEditor(draft) }
        else if commandEditorVisible { commandEditorPresentation = .init(draftID: draft.id) }
    }
    private func commandEditorClosed(_ id: UUID) {
        guard let draft = commandEditor ?? commandEditorStaging, draft.id == id else { return }
        if commandEditorTransition { return }
        commandEditorTransition = true; defer { finishCommandEditorTransition() }
        if commandEditorPresentation == nil { releaseCommandEditor(draft) }
        // 有原生呈现时保留预算与AI来源pin，直到准确onDismiss。
    }
    private func releaseCommandEditor(_ draft: CommandEditorDraft) {
        guard commandEditor?.id == draft.id else { return }
        commandEditor = nil
        commandEditingStore?.releaseCommandEditor(draft.id)
        if let id = draft.sourceRunID { commandEditingStore?.finishCommandReview(id) }
        commandEditorReferencesChanged()
    }
    private func finishCommandEditorTransition() {
        let cancel = commandEditorCancelTransition
        commandEditorCancelTransition = false; commandEditorStaging = nil; commandEditorTransition = false
        if cancel { commandEditor?.invalidate() }
        if let pending = commandEditorPendingDismiss {
            commandEditorPendingDismiss = nil; commandEditorDidDismiss(pending)
        }
        if let draft = commandEditor, draft.closed, commandEditorPresentation == nil { commandEditorClosed(draft.id) }
        if commandEditorVisibilityDirty { commandEditorVisibilityDirty = false; commandEditorVisibilityChanged() }
    }
}

extension WorkbenchModel {
    func reserveCommandEditor(_ id: UUID, bytes: Int) -> Bool {
        guard !isShuttingDown, !isClearingHistory, !mutatingSession, commandEditorBudgets[id] == nil,
              bytes > 0, bytes <= sessionLimits.textBytes else { admissionNotice(); return false }
        commandEditorBudgets[id] = bytes
        guard makeSessionRoom() else { commandEditorBudgets[id] = nil; admissionNotice(); return false }
        return true
    }
    func releaseCommandEditor(_ id: UUID) { commandEditorBudgets[id] = nil }
}

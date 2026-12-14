import Foundation

extension WorkspaceSession {
    public var hasPendingOrDismissingModal: Bool {
        commandPreparationTransitionInProgress || commandPreparation != nil || attemptPreparationTransition || attemptPreparation != nil || attemptPreparationDismissing || sourceRemoval != nil || sourceRemovalDismissing ||
        workflowLaunch != nil || savedToolRemoval != nil || ownsTaskMaterialReview || scheduleEditor.review != nil || agentRemovalReviewActive ||
        workflowParameterEditorActive || agentParameterDrafts.choosingPath || workflowParameterDrafts.choosingPath
    }
    public func prepareAttempt(_ taskID: UUID, in store: WorkbenchModel) {
        guard !store.isShuttingDown, !hasPendingOrDismissingModal,
              let task = store.tasks.first(where: { $0.id == taskID }), !task.isRunning, task.runAttempt != nil else { return }
        prepareAttempt(.init(store: task.runAttempt?.definition.kind == .savedCommand ? .cli : .ai, invocationID: taskID), in: store)
    }
    func prepareAttempt(_ origin: AttemptOrigin, in store: WorkbenchModel) {
        guard !store.isShuttingDown, !store.isClearingHistory, !hasPendingOrDismissingModal else { return }
        attemptPreparationTransition = true; defer { finishAttemptTransition() }
        let presentation = AttemptPreparationPresentation(origin)
        attemptPreparationStaging = presentation
        presentation.onClosed = { [weak self, weak presentation] in
            guard let self, let presentation, !presentation.appeared, !self.attemptPreparationTransition else { return }
            self.invalidateAttemptPreparation()
        }
        attemptPreparation = presentation
        guard !attemptPreparationCancelTransition, !presentation.shouldDismiss else { presentation.invalidate(); return }
        presentation.refresh(in: store)
    }
    func attemptPreparationDidAppear(_ id: UUID) { if attemptPreparation?.id == id { attemptPreparation?.didAppear() } }
    func attemptPreparationDidDismiss(_ id: UUID) {
        guard let current = attemptPreparation ?? attemptPreparationStaging, current.id == id else { return }
        if attemptPreparationTransition { attemptPreparationPendingDismiss = id; current.invalidate(); return }
        attemptPreparationTransition = true; defer { finishAttemptTransition() }
        let accepted = current.admittedTaskID
        current.invalidate(); current.releaseCommandParameterBudget(); attemptPreparation = nil; attemptPreparationDismissing = false
        if let accepted { selectedTaskID = accepted; page = .tasks }
    }
    func cancelAttemptPreparation(_ id: UUID) {
        guard let current = attemptPreparation ?? attemptPreparationStaging, current.id == id, !current.isSubmitting, current.admittedTaskID == nil else { return }
        invalidateAttemptPreparation()
    }
    public func invalidateAttemptPreparation() {
        if attemptPreparationTransition { attemptPreparationCancelTransition = true; (attemptPreparation ?? attemptPreparationStaging)?.invalidate(); return }
        guard let current = attemptPreparation else { return }
        attemptPreparationTransition = true; defer { finishAttemptTransition() }
        current.invalidate()
        if current.appeared { if !attemptPreparationDismissing { attemptPreparationDismissing = true } }
        else { current.releaseCommandParameterBudget(); attemptPreparation = nil; attemptPreparationDismissing = false }
    }
    private func finishAttemptTransition() {
        let cancel = attemptPreparationCancelTransition
        attemptPreparationCancelTransition = false; attemptPreparationStaging = nil; attemptPreparationTransition = false
        if cancel { invalidateAttemptPreparation() }
        if let pending = attemptPreparationPendingDismiss { attemptPreparationPendingDismiss = nil; attemptPreparationDidDismiss(pending) }
        if let current = attemptPreparation, current.phase == .closed, !current.appeared { invalidateAttemptPreparation() }
    }
    func workflowLaunchDidDismiss(_ id: UUID) {
        guard let current = workflowLaunch, current.id == id else { return }
        let accepted = current.startedTaskID
        workflowLaunch = nil
        if let accepted { selectedTaskID = accepted; page = .tasks }
    }
    func toolRemovalDidDismiss(_ id: UUID) { if savedToolRemoval?.id == id { savedToolRemoval = nil } }
    public func attemptHistoryChanged(_ removed: Set<UUID>, in store: WorkbenchModel) {
        guard let current = attemptPreparation else { return }
        if removed.contains(current.origin.invocationID) { current.sourceRemoved() }
        else { current.validateReview(in: store) }
    }
}

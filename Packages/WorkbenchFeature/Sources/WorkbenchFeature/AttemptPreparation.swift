import Foundation
import Combine
import ExecutionCore
import AICore

enum AttemptReceiptStore: Sendable, Equatable { case cli, ai }
struct AttemptOrigin: Sendable, Equatable {
    let store: AttemptReceiptStore
    let invocationID: UUID
}
enum AttemptPreparationError: Error { case unavailable, changed, busy, needsMCPConnection, invalidInput, scopeTooLarge, admissionFailed, parameterDefinitionChanged }

struct AttemptReviewStamp: Equatable, Sendable {
    let history: UInt64
    let configuration: UUID
    let contribution: UUID
    let mcp: UUID
    let catalogs: UUID
}
struct AttemptMCPScope: Codable, Equatable, Sendable {
    let serverID: UUID
    let configurationRevision: UUID
    let selectedNames: [String]
    let catalogRevision: String
    let contractDigest: String
}
struct AttemptScopeLine: Identifiable, Sendable {
    let id = UUID()
    enum Kind: String, Sendable { case command, service, tools, budget, cost, steps, turns, calls, builtIn, directory, environment }
    let kind: Kind
    let value: String
    var title: String {
        switch kind {
        case .command: L("Saved command")
        case .service: L("AI service and model")
        case .tools: L("MCP tool")
        case .budget: L("Timeout")
        case .cost: L("Estimated cost threshold")
        case .steps: L("Steps")
        case .turns: L("Maximum turns")
        case .calls: L("Maximum tool calls")
        case .builtIn: L("Built-in tools")
        case .directory: L("Working directory")
        case .environment: L("Environment overrides")
        }
    }
}
struct AttemptPreparationReview: Identifiable, Sendable {
    let id = UUID()
    let origin: AttemptOrigin
    let recovery: RunRecoveryCheck
    let definition: RunDefinitionReference
    let stamp: AttemptReviewStamp
    let dependencyFingerprint: String
    let mcpScopes: [AttemptMCPScope]
    let title: String
    let lines: [AttemptScopeLine]
    let scopePreview: String
    let allowsInput: Bool
    let requiresInput: Bool
    var agentRunContractFingerprint: String? = nil
    var commandParameters: CommandPreparationRequest? = nil
    var automationParameters: [AutomationParameterGroup] = []
    var definitionChanged: Bool { recovery.receipt.runAttempt?.definition != definition }
    var requiresImageDecision: Bool { recovery.receipt.inputShape == .unretainedImage }
    var requiresEffectAcknowledgment: Bool {
        recovery.receipt.state == .interrupted || recovery.receipt.message.hasPrefix("terminal.")
    }
    var previousState: String {
        if recovery.receipt.message == "ai.paused" { return TaskStatus.paused.title }
        if recovery.receipt.message == "terminal.handedOff" { return TaskStatus.handedOff.title }
        return switch recovery.receipt.state {
        case .queued: TaskStatus.queued.title
        case .running: TaskStatus.running.title
        case .succeeded: TaskStatus.completed.title
        case .failed: TaskStatus.failed.title
        case .cancelled: TaskStatus.cancelled.title
        case .timedOut: TaskStatus.timedOut.title
        case .interrupted: TaskStatus.interrupted.title
        }
    }
}

/// worker持有本次begin的准确actor与出生身份，不在清理时按ID重新猜测所有权。
struct InvocationWorkerOwnership: Sendable {
    let store: InvocationStore
    let begun: InvocationBeginReceipt
    var id: UUID { begun.receipt.id }
    func finish(_ result: ProcessResult, runTokenBudget: RunTokenBudgetSnapshot? = nil, runEstimatedCostBudget: RunEstimatedCostBudget? = nil) async throws {
        try await store.finish(id: id, result: result, runTokenBudget: runTokenBudget, runEstimatedCostBudget: runEstimatedCostBudget, expectedRunStamp: begun.runStamp)
    }
    func release() async { await store.releaseProtection(for: id, expectedRunStamp: begun.runStamp) }
    func abandon() async { await store.abandonUndispatched(id, expectedRunStamp: begun.runStamp) }
}

/// 仅存于本进程的提交门票。审阅围栏止于首次派发，之后沿用既有运行生命周期／撤权合同。
@MainActor final class AttemptExecutionContext {
    let id = UUID()
    let review: AttemptPreparationReview
    let input: String
    let image: AISelectedImage?
    let imageOmissionAcknowledged: Bool
    private let commandSubmission: CommandAttemptSubmission?
    private let presentationIsCurrent: @MainActor () -> Bool
    private var completion: ((Result<InvocationWorkerOwnership, Error>) -> Void)?
    private(set) var admitted = false
    private(set) var dispatched = false
    private var rejected = false
    init(review: AttemptPreparationReview, input: String, image: AISelectedImage? = nil, imageOmissionAcknowledged: Bool = false,
         commandSubmission: CommandAttemptSubmission? = nil, isCurrent: @escaping @MainActor () -> Bool,
         completion: @escaping (Result<InvocationWorkerOwnership, Error>) -> Void) {
        self.review = review; self.input = input; self.image = image; self.imageOmissionAcknowledged = imageOmissionAcknowledged
        self.commandSubmission = commandSubmission
        presentationIsCurrent = isCurrent; self.completion = completion
    }
    func validate(in store: WorkbenchModel) throws {
        guard !review.requiresImageDecision || image != nil || imageOmissionAcknowledged else { throw AttemptPreparationError.invalidInput }
        guard !rejected, !store.isShuttingDown, !store.cancelledTaskIDs.contains(id), !Task.isCancelled else { throw CancellationError() }
        if review.commandParameters != nil, !admitted {
            guard commandSubmission?.isCurrent(review: review, in: store) == true else { throw AttemptPreparationError.changed }
        }
        guard dispatched || (store.isCurrentAttemptReview(review) && (admitted || presentationIsCurrent())) else { throw AttemptPreparationError.changed }
    }
    func accept(_ owner: InvocationWorkerOwnership, in store: WorkbenchModel) throws {
        try validate(in: store)
        guard owner.id == id, owner.begun.runStamp != nil, !admitted else { throw AttemptPreparationError.admissionFailed }
        admitted = true
        let callback = completion; completion = nil; callback?(.success(owner))
    }
    func willDispatch(in store: WorkbenchModel) throws { try validate(in: store); dispatched = true }
    func fail(_ error: Error) {
        guard !admitted else { return }
        rejected = true; let callback = completion; completion = nil; callback?(.failure(error))
    }
}

/// 只有父呈现能从当前精确审阅铸造的进程内票据；host不能另塞一份DTO或Terminal同意。
@MainActor final class CommandAttemptSubmission {
    let request: CommandPreparationRequest
    let invocation: PreparedCommandInvocation
    let allowsTerminalScript: Bool
    fileprivate let nonce: UUID, reviewID: UUID, revision: UUID
    fileprivate weak var owner: AttemptPreparationPresentation?
    fileprivate weak var draft: CommandPreparationDraft?
    fileprivate init?(owner: AttemptPreparationPresentation, draft: CommandPreparationDraft, reviewID: UUID, nonce: UUID) {
        guard let review = draft.review, review.revision == draft.revision else { return nil }
        self.owner = owner; self.draft = draft; self.reviewID = reviewID; self.nonce = nonce
        request = draft.request; invocation = review.invocation; revision = review.revision; allowsTerminalScript = draft.allowsTerminalScript
    }
    func isCurrent(review: AttemptPreparationReview, in store: WorkbenchModel) -> Bool {
        self.reviewID == review.id && review.commandParameters?.id == request.id &&
            store.commandPreparationIsCurrent(request) && owner?.ownsCommandSubmission(self, in: store) == true
    }
}

/// 独立输入和呈现身份；刷新不丢文本，迟到读取、旧确认与旧dismiss都不能接纳新工作。
@MainActor final class AttemptPreparationPresentation: ObservableObject, Identifiable {
    enum Phase: Equatable { case idle, reading(UUID), ready, needsReview, unavailable, submitting(UUID), admitted(UUID), closed }
    let id = UUID()
    let origin: AttemptOrigin
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var review: AttemptPreparationReview?
    @Published private(set) var input = ""
    @Published private(set) var inputRejected = false
    @Published var effectsChecked = false
    @Published private(set) var notice: LocalizedNotice = .none
    private(set) var appeared = false
    private(set) var admittedTaskID: UUID?
    private(set) var inputRevision = UUID()
    let materialInput = AttemptMaterialInput()
    let imageInput: AIImageDraft
    @Published private(set) var imageOmissionAcknowledged = false
    @Published private(set) var commandParameters: CommandPreparationDraft?
    @Published private(set) var automationAnswers: [UUID: [String: CommandParameterAnswer]] = [:]
    private var automationInputValid = true
    private weak var commandParameterStore: WorkbenchModel?
    private var commandParameterBudgetID: UUID?
    private var commandParameterSubscription: AnyCancellable?
    private var pendingBudgetRelease = false
    private var mutationInProgress = false
    private var pendingInvalidation = false
    private var commandSubmission: CommandAttemptSubmission?
    var onClosed: (@MainActor () -> Void)?
    private var notifiedClosed = false
    private var operation: Task<Void, Never>?
    var isSubmitting: Bool { if case .submitting = phase { true } else { false } }
    var isReading: Bool { if case .reading = phase { true } else { false } }
    var shouldDismiss: Bool { if case .closed = phase { true } else if case .admitted = phase { true } else { false } }
    init(_ origin: AttemptOrigin) {
        self.origin = origin; imageInput = AIImageDraft()
        imageInput.onMutation = { [weak self] in
            guard let self else { return }
            inputRevision = UUID(); imageOmissionAcknowledged = false; materialInput.invalidate(); objectWillChange.send()
        }
    }
    func didAppear() { if !shouldDismiss { appeared = true } }
    func editInput(_ value: String) {
        guard !mutationInProgress, !isSubmitting, !shouldDismiss else { return }
        mutationInProgress = true; defer { finishMutation() }
        if !input.utf8.elementsEqual(value.utf8) { imageInput.invalidatePending(); inputRevision = UUID(); materialInput.invalidate() }
        guard value.utf8.count <= TaskTextLimits.inputBytes else {
            inputRejected = true; notice = noticeKey("Input is too long. Split it into smaller parts; nothing was sent."); return
        }
        if !input.utf8.elementsEqual(value.utf8) { input = value }
        inputRejected = false
        if phase == .ready { notice = .none }
    }
    func canSubmit(in store: WorkbenchModel) -> Bool {
        guard !mutationInProgress, phase == .ready, !inputRejected, automationInputValid, !imageInput.isLoading, !imageInput.needsSelectionReview, let review, store.isCurrentAttemptReview(review),
              !review.requiresInput || !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || imageInput.selection != nil,
              !review.requiresImageDecision || imageInput.selection != nil || imageOmissionAcknowledged,
              !review.requiresEffectAcknowledgment || effectsChecked else { return false }
        if imageInput.selection != nil, store.imageSettingsForAttempt(review).map({ AIImageInputPolicy.evidence(for: $0.configuration) != .unknown }) != true { return false }
        if let request = review.commandParameters {
            guard let commandParameters, commandParameters.request.id == request.id, commandParameters.canSubmit(in: store) else { return false }
        }
        guard (try? store.validateAttemptAutomationParameters(review, input: input, answers: automationAnswers)) != nil else { return false }
        return true
    }
    @discardableResult func editAutomationAnswer(groupID: UUID, fieldID: String, answer: CommandParameterAnswer?,
                                                 definitionFingerprint: String, in store: WorkbenchModel) -> Bool {
        guard !mutationInProgress, !isSubmitting, !shouldDismiss, let review, store.isCurrentAttemptReview(review),
              let group = review.automationParameters.first(where: { $0.id == groupID }),
              group.definitionFingerprint == definitionFingerprint, group.fields.contains(where: { $0.id == fieldID }) else { return false }
        mutationInProgress = true; defer { finishMutation() }
        var next = automationAnswers
        var values = next[groupID] ?? [:]; values[fieldID] = answer; next[groupID] = values
        do { try AutomationParameterValidation.validate(next, groups: review.automationParameters, requireValues: false) }
        catch { automationInputValid = false; objectWillChange.send(); return false }
        automationAnswers = next; inputRevision = UUID(); materialInput.invalidate()
        return true
    }
    func setAutomationInputValid(_ valid: Bool) {
        guard !mutationInProgress, !isSubmitting, !shouldDismiss else { return }
        mutationInProgress = true; defer { finishMutation() }
        if automationInputValid != valid { automationInputValid = valid; inputRevision = UUID(); objectWillChange.send() }
    }
    func setImageOmissionAcknowledged(_ value: Bool) {
        guard !mutationInProgress, !isSubmitting, !shouldDismiss else { return }
        mutationInProgress = true; defer { finishMutation() }
        if value { imageInput.clear() }
        imageOmissionAcknowledged = value; inputRevision = UUID(); materialInput.invalidate()
    }
    @discardableResult func refresh(in store: WorkbenchModel) -> Task<Void, Never>? {
        guard !mutationInProgress, !isSubmitting, !shouldDismiss else { return nil }
        mutationInProgress = true; defer { finishMutation() }
        commandParameters?.discardReview()
        automationAnswers = [:]; automationInputValid = false; inputRevision = UUID()
        imageInput.invalidatePending(); imageOmissionAcknowledged = false
        materialInput.invalidate(); operation?.cancel(); let token = UUID(); phase = .reading(token); notice = .none; effectsChecked = false
        guard !pendingInvalidation else { return nil }
        operation = Task { [weak self] in
            do {
                guard let self else { return }
                let value = try await store.reviewAttempt(origin)
                guard phase == .reading(token), !Task.isCancelled else { return }
                guard store.isCurrentAttemptReview(value) else { throw AttemptPreparationError.changed }
                try installReview(value, token: token, in: store)
            } catch { self?.report(error, while: .reading(token)) }
        }
        return operation
    }
    @discardableResult func confirm(_ reviewID: UUID, in store: WorkbenchModel) -> Task<Void, Never>? {
        guard canSubmit(in: store), let review, review.id == reviewID else { return nil }
        mutationInProgress = true; defer { finishMutation() }
        materialInput.invalidate()
        let nonce = UUID(), revision = inputRevision, text = input, image = imageInput.selection, omission = imageOmissionAcknowledged, acknowledgedEffects = effectsChecked
        let answers = automationAnswers
        let submission: CommandAttemptSubmission?
        if review.commandParameters != nil {
            guard let parameters = commandParameters, let sealed = CommandAttemptSubmission(owner: self, draft: parameters, reviewID: reviewID, nonce: nonce) else { return nil }
            submission = sealed
        } else { submission = nil }
        commandSubmission = submission
        phase = .submitting(nonce); notice = .none
        guard !pendingInvalidation else { return nil }
        operation = Task { [weak self] in
            do {
                let owner = try await store.admitAttempt(review, input: text, image: image, imageOmissionAcknowledged: omission,
                    commandSubmission: submission, automationAnswers: answers, isCurrent: { [weak self] in
                    guard let self, !self.pendingInvalidation, self.phase == .submitting(nonce), self.review?.id == reviewID, self.inputRevision == revision else { return false }
                    guard !review.requiresEffectAcknowledgment || (acknowledgedEffects && self.effectsChecked) else { return false }
                    if let submission { return submission.isCurrent(review: review, in: store) }
                    return review.commandParameters == nil
                }, didAdmit: { [weak self] id in
                    self?.acceptAdmission(id, nonce: nonce)
                })
                guard let self, admittedTaskID == owner.id else { return }
                operation = nil
            } catch { self?.report(error, while: .submitting(nonce)) }
        }
        return operation
    }
    func validateReview(in store: WorkbenchModel) {
        guard !mutationInProgress, phase == .ready, let review, !store.isCurrentAttemptReview(review) else { return }
        mutationInProgress = true; defer { finishMutation() }
        commandParameters?.discardReview()
        imageInput.invalidatePending(); imageOmissionAcknowledged = false; materialInput.invalidate()
        phase = .needsReview; notice = noticeKey("This attempt or its settings changed. Review again before starting. Your input was kept.")
    }
    func sourceRemoved() {
        guard !mutationInProgress, !shouldDismiss, !isSubmitting else { return }
        mutationInProgress = true; defer { finishMutation() }
        commandParameters?.invalidate()
        automationAnswers = [:]; automationInputValid = false; inputRevision = UUID()
        imageInput.discard(); materialInput.invalidate()
        operation?.cancel(); operation = nil; phase = .unavailable
        notice = noticeKey("This attempt or its saved definition is no longer available. History remains read-only.")
    }
    private func report(_ error: Error, while expected: Phase) {
        guard !mutationInProgress, phase == expected else { return }
        mutationInProgress = true; defer { finishMutation() }; operation = nil
        switch error {
        case AttemptPreparationError.unavailable, InvocationStoreError.recoveryUnavailable:
            phase = .unavailable; notice = noticeKey("This attempt or its saved definition is no longer available. History remains read-only.")
        case AttemptPreparationError.needsMCPConnection:
            phase = .needsReview; notice = noticeKey("Connect or refresh the selected MCP sources first, then review this attempt again. Nothing was sent.")
        case AIProviderError.invalidConfiguration:
            phase = .needsReview; notice = noticeKey("Set a compatible AI endpoint and model in Settings, then review again.")
        case AttemptPreparationError.busy, InvocationStoreError.activeRecovery:
            phase = .needsReview; notice = noticeKey("The previous worker is still finishing. Wait, then review again.")
        case AttemptPreparationError.scopeTooLarge:
            phase = .needsReview; notice = noticeKey("This saved definition is too large for an attempt review. Edit it before trying again.")
        case AttemptPreparationError.parameterDefinitionChanged:
            phase = .needsReview; notice = noticeKey("This command definition or its availability changed. Your values were kept. Cancel and prepare a new attempt to use its current definition.")
        case SessionAdmissionError.capacity:
            phase = .needsReview; notice = noticeKey("KeyDock is at its task or text limit. Finish a task or clear older history, then try again.")
        case AttemptPreparationError.changed, InvocationStoreError.staleRecovery, is CancellationError:
            phase = .needsReview; notice = noticeKey("This attempt or its settings changed. Review again before starting. Your input was kept.")
        default:
            phase = .needsReview; notice = noticeKey("The new attempt could not be admitted. Your input was kept; review settings and try again.")
        }
    }
    private func installReview(_ proposed: AttemptPreparationReview, token: UUID, in store: WorkbenchModel) throws {
        guard !mutationInProgress, phase == .reading(token) else { throw CancellationError() }
        mutationInProgress = true; defer { finishMutation() }
        var value = proposed
        if let request = value.commandParameters {
            if let existing = commandParameters {
                guard !existing.closed, existing.request.origin == request.origin, store.commandPreparationIsCurrent(existing.request) else {
                    throw AttemptPreparationError.parameterDefinitionChanged
                }
                // 只保留本次填写的准确同源稿；不从历史答案或新定义的位置猜测迁移。
                value.commandParameters = existing.request
            } else {
                commandParameterBudgetID = request.id; commandParameterStore = store
                guard store.reserveCommandPreparation(request) else {
                    commandParameterBudgetID = nil; commandParameterStore = nil; throw SessionAdmissionError.capacity
                }
                guard !pendingInvalidation, !pendingBudgetRelease else { throw CancellationError() }
                let draft = CommandPreparationDraft(request)
                commandParameterSubscription = draft.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
                commandParameters = draft
            }
        } else if commandParameters != nil { throw AttemptPreparationError.parameterDefinitionChanged }
        guard !pendingInvalidation, !pendingBudgetRelease else { throw CancellationError() }
        automationAnswers = [:]
        automationInputValid = (try? AutomationParameterValidation.validate([:], groups: value.automationParameters)) != nil
        inputRevision = UUID()
        review = value; phase = .ready; operation = nil
    }
    private func acceptAdmission(_ id: UUID, nonce: UUID) {
        guard !mutationInProgress, phase == .submitting(nonce) else { return }
        mutationInProgress = true; defer { finishMutation() }
        admittedTaskID = id; automationAnswers = [:]; phase = .admitted(id)
    }
    fileprivate func ownsCommandSubmission(_ submission: CommandAttemptSubmission, in store: WorkbenchModel) -> Bool {
        guard commandSubmission === submission, !pendingInvalidation, phase == .submitting(submission.nonce),
              review?.id == submission.reviewID, let draft = commandParameters, submission.draft === draft,
              !draft.closed, draft.revision == submission.revision, draft.review?.revision == submission.revision,
              draft.canSubmit(in: store), review?.requiresEffectAcknowledgment != true || effectsChecked else { return false }
        return true
    }
    func releaseCommandParameterBudget() {
        if mutationInProgress { pendingBudgetRelease = true; return }
        if let id = commandParameterBudgetID { commandParameterStore?.releaseCommandPreparationPresentation(id) }
        commandParameterBudgetID = nil; commandParameterStore = nil
    }
    func invalidate() {
        if mutationInProgress { pendingInvalidation = true; return }
        guard phase != .closed else { return }
        mutationInProgress = true; defer { finishMutation() }
        commandParameters?.invalidate(); imageInput.discard(); materialInput.invalidate()
        automationAnswers = [:]; automationInputValid = false; inputRevision = UUID()
        commandSubmission = nil
        phase = .closed; operation?.cancel(); operation = nil
    }
    private func finishMutation() {
        mutationInProgress = false
        if pendingInvalidation { pendingInvalidation = false; invalidate() }
        if pendingBudgetRelease { pendingBudgetRelease = false; releaseCommandParameterBudget() }
        if phase == .closed, !notifiedClosed { notifiedClosed = true; onClosed?() }
    }
}

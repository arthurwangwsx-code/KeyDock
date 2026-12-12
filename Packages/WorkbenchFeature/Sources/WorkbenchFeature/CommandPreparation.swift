import Foundation
import Combine
import CommandCore
import ExecutionCore

struct CommandPreparationOrigin: Equatable, Sendable {
    let id: UUID
    let generation: UUID
    let fingerprint: String
}

struct CommandDefinitionRevisions {
    private var entries: [UUID: CommandPreparationOrigin] = [:]
    init(commands: [SavedCommand] = []) { reconcile(commands) }
    mutating func reconcile(_ commands: [SavedCommand]) {
        var next: [UUID: CommandPreparationOrigin] = [:]
        for (id, values) in Dictionary(grouping: commands, by: \.id) {
            guard values.count == 1, let digest = RunDefinitionFingerprint.commandEditFingerprint(values[0]) else { continue }
            if let old = entries[id], old.fingerprint == digest { next[id] = old }
            else { next[id] = .init(id: id, generation: UUID(), fingerprint: digest) }
        }
        entries = next
    }
    func origin(for command: SavedCommand) -> CommandPreparationOrigin? {
        guard let origin = entries[command.id], let digest = RunDefinitionFingerprint.commandEditFingerprint(command),
              origin.fingerprint == digest else { return nil }
        return origin
    }
}

/// 呈现身份不是任务ID，不写盘；App回调须实际取得窗口会话的模态owner才返回true。
public struct CommandPreparationRequest: Sendable {
    public let id = UUID()
    let command: SavedCommand
    let origin: CommandPreparationOrigin
    let contribution: ResolvedContributionAction
    let caller: ExecutionCaller
}

struct CommandPreparationBudget {
    let bytes: Int
    var presentationOwned = true
    var executionID: UUID?
}

enum CommandParameterInputMode: CaseIterable, Hashable { case useDefault, custom, omit }
struct CommandParameterInput {
    var mode: CommandParameterInputMode = .useDefault
    var text: String
}
struct CommandInvocationReview {
    let invocation: PreparedCommandInvocation
    let revision: UUID
    let preview: String
}

/// 字段原文、审阅与提交共享一个非Published占位；通知重入不能消费半更新的预览。
@MainActor final class CommandPreparationDraft: ObservableObject, Identifiable {
    let id: UUID
    let request: CommandPreparationRequest
    @Published private(set) var inputs: [String: CommandParameterInput]
    @Published private(set) var review: CommandInvocationReview?
    @Published private(set) var errors: Set<String> = []
    @Published private(set) var notice: LocalizedNotice = .none
    @Published private(set) var closed = false
    @Published private(set) var allowsTerminalScript = false
    @Published private(set) var choosingPath = false
    var appeared = false
    var onClosed: (@MainActor () -> Void)?
    private var closedNotificationSent = false
    private var pendingInvalidation = false
    private(set) var startedTaskID: UUID?
    private(set) var revision = UUID()
    private(set) var mutationInProgress = false
    private var rejectedInputs: Set<String> = []
    private var pathChoice: (id: UUID, field: String, revision: UUID)?
    var fields: [CommandParameterDefinition] { request.command.parameterForm?.fields ?? [] }
    init(_ request: CommandPreparationRequest) {
        id = request.id
        self.request = request
        inputs = Dictionary(uniqueKeysWithValues: (request.command.parameterForm?.fields ?? []).map { field in
            let text: String
            switch field.defaultValue {
            case .text(let value), .choice(let value), .path(let value): text = value
            case .integer(let value): text = String(value)
            case .boolean(let value): text = value ? "true" : "false"
            case nil:
                switch field.kind { case .boolean: text = "false"; case .choice(let values): text = values.first ?? ""; default: text = "" }
            }
            return (field.id, .init(text: text))
        })
    }
    func edit(_ id: String, mode: CommandParameterInputMode? = nil, text: String? = nil) {
        guard !closed, !mutationInProgress, let field = fields.first(where: { $0.id == id }), var input = inputs[id] else { return }
        guard mode != .omit || !field.required else { return }
        if !rejectedInputs.contains(id), (mode == nil || mode == input.mode), text.map({ input.text.utf8.elementsEqual($0.utf8) }) ?? true { return }
        mutationInProgress = true; defer { finishMutation() }
        revision = UUID(); review = nil; allowsTerminalScript = false; notice = .none; errors.remove(id)
        if let mode { input.mode = mode; if mode != .custom { rejectedInputs.remove(id) } }
        if let text {
            guard text.utf8.prefix(CommandParameterForm.maximumValueBytes + 1).count <= CommandParameterForm.maximumValueBytes else {
                rejectedInputs.insert(id); errors.insert(id); notice = noticeKey("A parameter value is too long. Shorten it before reviewing."); return
            }
            input.text = text; rejectedInputs.remove(id)
        }
        inputs[id] = input
    }
    func discardReview() {
        guard !closed, !mutationInProgress else { return }
        mutationInProgress = true; defer { finishMutation() }
        review = nil; revision = UUID(); allowsTerminalScript = false
    }
    func beginPathChoice(_ field: String) -> UUID? {
        guard !closed, !mutationInProgress, !choosingPath,
              fields.contains(where: { $0.id == field && ($0.kind == .filePath || $0.kind == .directoryPath) }), inputs[field]?.mode == .custom else { return nil }
        mutationInProgress = true; defer { finishMutation() }
        let id = UUID(); revision = UUID(); pathChoice = (id, field, revision); choosingPath = true; review = nil; allowsTerminalScript = false
        return id
    }
    func finishPathChoice(_ id: UUID, field: String, path: String?) {
        guard !closed, !mutationInProgress, pathChoice?.id == id, pathChoice?.field == field else { return }
        let current = pathChoice?.revision == revision && inputs[field]?.mode == .custom
        mutationInProgress = true; pathChoice = nil; choosingPath = false; finishMutation()
        if current, let path { edit(field, mode: .custom, text: path) }
    }
    func setTerminalConsent(_ value: Bool) {
        guard !closed, !mutationInProgress else { return }
        mutationInProgress = true; defer { finishMutation() }
        allowsTerminalScript = value
    }
    func makeReview(in store: WorkbenchModel) {
        guard !closed, !mutationInProgress, !choosingPath, store.canCommitCurrentInput else { return }
        mutationInProgress = true; defer { finishMutation() }
        review = nil; errors = rejectedInputs
        guard store.commandPreparationIsCurrent(request) else { notice = noticeKey("This command changed or was disabled. Cancel and prepare its current version."); return }
        var answers: [String: CommandParameterAnswer] = [:]
        for field in fields {
            guard let input = inputs[field.id] else { errors.insert(field.id); continue }
            switch input.mode {
            case .useDefault: break
            case .omit: answers[field.id] = .omit
            case .custom:
                do { answers[field.id] = .value(try field.parse(input.text)) }
                catch { errors.insert(field.id) }
            }
        }
        guard errors.isEmpty else { notice = noticeKey("Check the parameter values before reviewing."); return }
        do {
            let invocation = try PreparedCommandInvocation.prepare(request.command, answers: answers)
            struct Preview: Encodable {
                let executable: String, arguments: [String], workingDirectory: String, environment: [String: String]
                let timeout: TimeInterval, interactive: Bool, shellMode: Bool
            }
            let execution = invocation.execution
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(Preview(executable: execution.executable, arguments: execution.arguments,
                workingDirectory: execution.workingDirectory, environment: execution.environment,
                timeout: execution.timeout, interactive: execution.interactive, shellMode: execution.shellMode))
            review = .init(invocation: invocation, revision: revision, preview: String(decoding: data, as: UTF8.self)); notice = .none
        } catch let error as CommandParameterError {
            switch error { case .missingValue(let index), .invalidValue(let index): if fields.indices.contains(index) { errors.insert(fields[index].id) }; default: break }
            notice = noticeKey("Check the parameter values before reviewing.")
        } catch { notice = noticeKey("This command could not be prepared. Check its definition.") }
    }
    func canSubmit(in store: WorkbenchModel) -> Bool {
        !closed && !mutationInProgress && !choosingPath && review?.revision == revision && store.canCommitCurrentInput
        && store.commandPreparationIsCurrent(request) && (!request.command.interactive || allowsTerminalScript)
    }
    @discardableResult func submit(in store: WorkbenchModel) -> UUID? {
        guard canSubmit(in: store), let review else { return nil }
        mutationInProgress = true; defer { finishMutation() }
        guard let id = store.runReviewedCommand(review.invocation, request: request, allowsTerminalScript: allowsTerminalScript, admissionCheck: { [weak self] in self?.closed == false && self?.pendingInvalidation == false }) else {
            notice = noticeKey("The command was not accepted. Your parameters were kept; check task capacity and the command definition."); return nil
        }
        startedTaskID = id
        close(); return id
    }
    func invalidate() {
        guard !closed else { return }
        guard !mutationInProgress else { pendingInvalidation = true; return }
        mutationInProgress = true; defer { finishMutation() }
        close()
    }
    private func finishMutation() {
        mutationInProgress = false
        if pendingInvalidation { pendingInvalidation = false; if !closed { invalidate() } }
        if closed, !closedNotificationSent { closedNotificationSent = true; onClosed?() }
    }
    private func close() {
        closed = true; review = nil; inputs.removeAll(); errors.removeAll(); rejectedInputs.removeAll(); allowsTerminalScript = false; pathChoice = nil; choosingPath = false
    }
}

extension WorkbenchModel {
    func reserveCommandPreparation(_ request: CommandPreparationRequest) -> Bool {
        guard commandPreparationBudgets[request.id] == nil, let form = request.command.parameterForm else { return false }
        // 原文、JSON最坏转义与冻结执行对象共用保守上界；任务和sheet双owner均释放后回收。
        let limit = sessionLimits.textBytes / 8
        var definitionBytes = 0
        let command = request.command
        for value in [command.name, command.executable, command.workingDirectory] + command.environment.flatMap({ [$0.key, $0.value] }) {
            let size = value.utf8.prefix(limit + 1).count
            guard size <= limit - definitionBytes else { return false }
            definitionBytes += size
        }
        let fixed = form.fields.count * CommandParameterForm.maximumValueBytes
            + 8 * (CommandParameterForm.maximumArgumentBytes + CommandParameterForm.maximumDefinitionBytes) + 65_536
        let scaled = definitionBytes.multipliedReportingOverflow(by: 8), total = scaled.partialValue.addingReportingOverflow(fixed)
        guard !scaled.overflow, !total.overflow else { return false }
        let bytes = total.partialValue
        commandPreparationBudgets[request.id] = .init(bytes: bytes)
        guard makeSessionRoom(), commandPreparationIsCurrent(request) else { commandPreparationBudgets[request.id] = nil; return false }
        return true
    }
    func claimCommandPreparation(_ presentation: UUID, execution: UUID) -> Bool {
        guard var budget = commandPreparationBudgets[presentation], budget.presentationOwned, budget.executionID == nil else { return false }
        budget.executionID = execution; commandPreparationBudgets[presentation] = budget; return true
    }
    func releaseCommandPreparationPresentation(_ id: UUID) {
        guard var budget = commandPreparationBudgets[id] else { return }
        budget.presentationOwned = false
        commandPreparationBudgets[id] = budget.executionID == nil ? nil : budget
    }
    func releaseCommandPreparationExecution(_ id: UUID) {
        guard let pair = commandPreparationBudgets.first(where: { $0.value.executionID == id }) else { return }
        var budget = pair.value; budget.executionID = nil
        commandPreparationBudgets[pair.key] = budget.presentationOwned ? budget : nil
    }
    func commandPreparationIsCurrent(_ request: CommandPreparationRequest) -> Bool {
        guard !isShuttingDown, !configurationMutationInProgress, request.command.parameterForm != nil,
              contributionEpoch == request.contribution.epoch, contributionSnapshot.isEnabled(BuiltinContributionID.commands),
              configuration.savedCommands.filter({ $0.id == request.command.id }).count == 1,
              commandDefinitionRevisions.origin(for: request.command) == request.origin,
              let current = configuration.savedCommands.first(where: { $0.id == request.command.id }),
              commandDefinitionRevisions.origin(for: current) == request.origin else { return false }
        return true
    }
    func presentCommandPreparation(_ command: SavedCommand, contribution: ResolvedContributionAction, caller: ExecutionCaller) -> ContributionOutcome {
        guard !commandPreparationRequestInProgress, !isShuttingDown, !configurationMutationInProgress, canCommitCurrentInput,
              command.parameterForm != nil,
              let origin = commandDefinitionRevisions.origin(for: command) else { return .rejected }
        commandPreparationRequestInProgress = true; defer { commandPreparationRequestInProgress = false }
        let request = CommandPreparationRequest(command: command, origin: origin, contribution: contribution, caller: caller)
        guard commandPreparationIsCurrent(request), onPrepareCommand?(request) == true else {
            let notice = noticeKey("Command preparation could not open. Finish other reviews or free task history, then try again.")
            settingsNoticeMessage = notice; launcherNoticeMessage = notice; workspaceNoticeMessage = notice
            return .rejected
        }
        return .presented(request.id)
    }
    @discardableResult func launchSavedCommand(_ command: SavedCommand, caller: ExecutionCaller = .user) -> ContributionOutcome {
        guard !isShuttingDown, canCommitCurrentInput else { return .rejected }
        do {
            let resolved = try prepareCommandContribution(command)
            return try contributions.invoke(resolved, payload: PreparedSavedCommand(command: command, showWorkspace: true, requestsPreparation: true), store: self, caller: caller)
        } catch { contributionUnavailable(); return .rejected }
    }
}

extension WorkspaceSession {
    public var hasActiveCommandPreparation: Bool { commandPreparation?.closed == false }
    public func ownsCommandPreparation(_ id: UUID, in store: WorkbenchModel) -> Bool {
        guard let draft = commandPreparation, draft.id == id, !draft.closed else { return false }
        return store.commandPreparationIsCurrent(draft.request)
    }
    @discardableResult public func presentCommandPreparation(_ request: CommandPreparationRequest, in store: WorkbenchModel) -> Bool {
        guard !hasPendingOrDismissingModal, store.commandPreparationIsCurrent(request) else { return false }
        commandPreparationTransitionInProgress = true; defer { finishCommandPreparationTransition() }
        guard store.reserveCommandPreparation(request) else { return false }
        guard !commandPreparationCancelTransition else { store.releaseCommandPreparationPresentation(request.id); return false }
        let draft = CommandPreparationDraft(request)
        commandPreparationStaging = draft; commandPreparationStore = store
        draft.onClosed = { [weak self, weak draft] in
            guard let self, let draft, !draft.appeared else { return }
            self.commandPreparationDidDismiss(draft.id)
        }
        commandPreparation = draft
        guard !commandPreparationCancelTransition, !draft.closed, commandPreparation === draft,
              store.commandPreparationIsCurrent(request) else { draft.invalidate(); return false }
        return true
    }
    public func invalidateCommandPreparation() {
        if commandPreparationTransitionInProgress { commandPreparationCancelTransition = true }
        guard let draft = commandPreparation ?? commandPreparationStaging else { return }
        draft.invalidate()
    }
    public func cancelCommandPreparation(_ id: UUID) { if (commandPreparation ?? commandPreparationStaging)?.id == id { invalidateCommandPreparation() } }
    func commandPreparationDidDismiss(_ id: UUID) {
        guard let draft = commandPreparation ?? commandPreparationStaging, draft.id == id else { return }
        if commandPreparationTransitionInProgress { commandPreparationPendingDismiss = id; draft.invalidate(); return }
        commandPreparationTransitionInProgress = true; defer { finishCommandPreparationTransition() }
        let accepted = draft.startedTaskID; draft.invalidate()
        let store = commandPreparationStore; commandPreparation = nil
        store?.releaseCommandPreparationPresentation(id); commandPreparationStore = nil
        if let accepted { selectedTaskID = accepted; page = .tasks }
    }
    public func canSubmitCommandPreparation(in store: WorkbenchModel) -> Bool { commandPreparation?.canSubmit(in: store) == true }
    public func submitCommandPreparation(in store: WorkbenchModel) { if let draft = commandPreparation { submitCommandPreparation(draft.id, in: store) } }
    func submitCommandPreparation(_ id: UUID, in store: WorkbenchModel) {
        guard !commandPreparationTransitionInProgress, let draft = commandPreparation, draft.id == id else { return }
        commandPreparationTransitionInProgress = true
        defer { finishCommandPreparationTransition() }
        _ = draft.submit(in: store)
    }
    private func finishCommandPreparationTransition() {
        commandPreparationStaging = nil; commandPreparationTransitionInProgress = false; commandPreparationCancelTransition = false
        if let pending = commandPreparationPendingDismiss { commandPreparationPendingDismiss = nil; commandPreparationDidDismiss(pending) }
    }
}

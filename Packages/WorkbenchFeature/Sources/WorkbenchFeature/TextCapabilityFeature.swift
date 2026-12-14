import Foundation
import CommandCore
import ExecutionCore
import AgentCore

extension WorkbenchModel {
    func freezeBuiltinTextCapabilities(_ references: Set<CommandExecutionReference>) throws -> [FrozenTextCapability] {
        guard references.isEmpty || isContributionEnabled(BuiltinContributionID.text) else { throw ContributionCatalogError.unavailable }
        return try references.sorted {
            $0.toolID == $1.toolID ? $0.toolVersion < $1.toolVersion : $0.toolID < $1.toolID
        }.map { try BuiltinTextCapabilities.registry.freeze($0) }
    }

    /// 输入由显式工具页提供；不读取剪贴板、选区或文件，不使用AI任务身份。
    @discardableResult func runTextCapability(_ reference: CommandExecutionReference, input: String,
        caller: ExecutionCaller = .user, registry: TextCapabilityRegistry = BuiltinTextCapabilities.registry) -> UUID? {
        let id = UUID()
        do {
            try requireGeneralRuntime()
            guard !isShuttingDown, reference == BuiltinTextCapabilities.trimV1, isContributionEnabled(BuiltinContributionID.text),
                  input.utf8.count <= TaskTextLimits.inputBytes else { throw ContributionCatalogError.unavailable }
            // 参数注入只用于编译期注册/合成测试；运行数据不能注册handler。
            _ = try BuiltinTextCapabilities.registry.freeze(reference)
            let frozen = try registry.freeze(reference), action = frozen.descriptor.action
            let descriptor = try CommandDescriptor(id: "keydock.command.text.trim", version: 1, title: action.title,
                providerID: "keydock.provider.text", actions: [action])
            let authorization = try HostDescriptorPolicy.authorize(descriptor: descriptor, availableContext: [.explicitInput],
                resourceScope: .exact(namespace: "keydock.text-input", identifier: fingerprint(input)),
                caller: caller, callerInstanceID: caller == .shortcut ? "shortcut.text" : "interactive-ui", invocationID: id)
            guard reserveExecution(id) else { return nil }
            guard let worker = taskRuntime.register(id: id, cancellation: .cooperative) else { finishExecutionReservation(id); return nil }
            tasks.insert(.init(id: id, title: L("Trim text"), state: .queued, titleKey: "Trim text"), at: 0)
            registerActivity(id, commandID: reference.toolID, category: .utility)
            taskRuntime.start(worker) { [weak self] in
                guard let self else { return }
                var owner: InvocationWorkerOwnership?
                do {
                    owner = try await beginOwnedReceipt(store: invocationStore, id: id, name: "Trim text",
                        authorization: authorization, configurationFingerprint: fingerprint(reference.toolID + "@\(reference.toolVersion)"),
                        initialMessage: "text.intent")
                    try taskRuntime.checkCancellation(worker)
                    guard !isShuttingDown else { throw CancellationError() }
                    let result = frozen.perform(.init(text: input))
                    try taskRuntime.checkCancellation(worker)
                    guard result.text.utf8.count <= TaskTextLimits.outputBytes else { throw SessionAdmissionError.capacity }
                    guard appendOutput(id, text: result.text) else { throw SessionAdmissionError.capacity }
                    try taskRuntime.checkCancellation(worker)
                    updateTask(id, state: .completed, finished: true)
                    try taskRuntime.checkCancellation(worker)
                    do { try await owner?.finish(.init(state: .succeeded, message: "text.completed")) }
                    catch { textCapabilityReceiptFailed(id) }
                } catch {
                    let cancelled = isShuttingDown || taskRuntime.isCancellationRequested(worker) || error is CancellationError
                    updateTask(id, state: cancelled ? .cancelled : .failed, finished: true)
                    if let owner {
                        do { try await owner.finish(.init(state: cancelled ? .cancelled : .failed, message: cancelled ? "text.cancelled" : "text.failed")) }
                        catch { textCapabilityReceiptFailed(id) }
                    }
                }
                finishExecutionReservation(id, worker: worker, owner: owner)
            }
            return id
        } catch {
            workspaceNoticeMessage = noticeKey("Text tool could not start. Check the tool version and input size.")
            return nil
        }
    }

    private func textCapabilityReceiptFailed(_ id: UUID) {
        let notice = noticeKey("Text tool finished, but its receipt could not be saved. Do not retry automatically.")
        if let index = tasks.firstIndex(where: { $0.id == id }) { tasks[index].noticeMessage = tasks[index].noticeMessage.appending(notice) }
        workspaceNoticeMessage = notice
    }
}

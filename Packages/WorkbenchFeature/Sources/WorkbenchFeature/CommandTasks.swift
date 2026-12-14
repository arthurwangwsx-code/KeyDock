import AppKit
import Foundation
import ExecutionCore
import CommandCore
import MacAdapters

extension WorkbenchModel {
    func restoreReceipt(_ receipt: InvocationReceipt) {
        guard !isDesktopReview else { return }
        guard !tasks.contains(where: { $0.id == receipt.id }) else { return }
        guard !isShuttingDown, !isClearingHistory, makeSessionRoom(taskSlots: 1) else { return }
        tasks.append(RunningTaskItem(id: receipt.id, title: receipt.name, state: receipt.message == "terminal.handedOff" ? .handedOff : stateLabel(receipt.state), output: "", exitCode: receipt.exitCode, startedAt: receipt.startedAt, finishedAt: receipt.finishedAt))
        tasks[tasks.count - 1].restoredFromReceipt = true
        tasks[tasks.count - 1].runAttempt = receipt.runAttempt
        tasks[tasks.count - 1].inputShape = receipt.inputShape
        if receipt.message.hasPrefix("desktop.") { tasks[tasks.count - 1].titleKey = "Desktop action" }
        if receipt.message.hasPrefix("text.") { tasks[tasks.count - 1].titleKey = "Trim text" }
        if receipt.message == "terminal.handoffUnknown" {
            tasks[tasks.count - 1].noticeMessage = noticeKey("Terminal did not confirm opening the command. It may already be running. Check Terminal before retrying.")
        } else if receipt.message == "desktop.quitRequested" {
            tasks[tasks.count - 1].noticeMessage = noticeKey("Quit was requested once. The application may be waiting for you to save; check it before retrying.")
        } else if receipt.message == "desktop.windowsRequested" {
            tasks[tasks.count - 1].noticeMessage = noticeKey("macOS accepted the request to bring all application windows forward. Check their arrangement; minimized windows and Spaces were not individually verified.")
        } else if receipt.message.hasPrefix("desktop.declined.systemRequest") {
            tasks[tasks.count - 1].noticeMessage = noticeKey("macOS declined the application request. Check the target application before trying again.")
        } else if receipt.message.hasPrefix("desktop.declined") {
            tasks[tasks.count - 1].noticeMessage = noticeKey("The desktop target is unavailable or changed. Refresh it and try again.")
        } else if receipt.state == .interrupted { tasks[tasks.count - 1].noticeMessage = noticeKey("Previous execution was interrupted. Outcome is unknown; it was not replayed.") }
    }
    @discardableResult public func runCommand(_ command: SavedCommand, caller: ExecutionCaller = .user, showWorkspace: Bool = true) -> UUID? {
        runCommand(command, caller: caller, showWorkspace: showWorkspace, attempt: nil)
    }
    @discardableResult func runCommand(_ command: SavedCommand, caller: ExecutionCaller, showWorkspace: Bool, attempt: AttemptExecutionContext?) -> UUID? {
        do {
            guard command.parameterForm == nil else { throw SavedCommandValidationError.parametersRequired }
            let resolved = try prepareCommandContribution(command)
            return try contributions.invoke(resolved,payload:PreparedSavedCommand(command:command,showWorkspace:showWorkspace,attempt:attempt),store:self,caller:caller).taskID
        } catch SavedCommandValidationError.parametersRequired {
            let notice = noticeKey("Prepare this command's parameters before running it.")
            if showWorkspace { settingsNoticeMessage = notice } else { launcherNoticeMessage = notice }; return nil
        } catch is SavedCommandValidationError {
            let notice = noticeKey("Check name, absolute paths, arguments, environment and timeout")
            if showWorkspace { settingsNoticeMessage = notice } else { launcherNoticeMessage = notice }; return nil
        } catch { contributionUnavailable(); return nil }
    }
    @discardableResult func runPreparedCommand(_ command: SavedCommand, resolved:ResolvedContributionAction, caller: ExecutionCaller, showWorkspace:Bool, attempt: AttemptExecutionContext? = nil) -> UUID? {
        guard command.parameterForm == nil else {
            let notice = noticeKey("Prepare this command's parameters before running it.")
            if showWorkspace { settingsNoticeMessage = notice } else { launcherNoticeMessage = notice }; return nil
        }
        do { return runPreparedCommand(try PreparedCommandInvocation.prepare(command), resolved: resolved, caller: caller, showWorkspace: showWorkspace, attempt: attempt) }
        catch {
            let notice = noticeKey("Check name, absolute paths, arguments, environment and timeout")
            if showWorkspace { settingsNoticeMessage = notice } else { launcherNoticeMessage = notice }; return nil
        }
    }
    @discardableResult func runReviewedCommand(_ invocation: PreparedCommandInvocation, request: CommandPreparationRequest, allowsTerminalScript: Bool,
        attempt: AttemptExecutionContext? = nil, admissionCheck: @escaping @MainActor @Sendable () -> Bool) -> UUID? {
        guard commandPreparationIsCurrent(request), invocation.form != nil,
              commandDefinitionRevisions.origin(for: invocation.definition) == request.origin else { return nil }
        let check: @MainActor @Sendable () -> Bool = { [weak self] in
            guard let self else { return false }
            return admissionCheck() && self.commandPreparationIsCurrent(request)
        }
        do {
            return try contributions.invoke(request.contribution, payload: PreparedSavedCommand(command: request.command, showWorkspace: false,
                attempt: attempt, invocation: invocation, allowsTerminalScript: allowsTerminalScript, admissionCheck: check, preparationID: request.id), store: self, caller: request.caller).taskID
        } catch { return nil }
    }
    @discardableResult func runPreparedCommand(_ invocation: PreparedCommandInvocation, resolved: ResolvedContributionAction,
        caller: ExecutionCaller, showWorkspace: Bool, attempt: AttemptExecutionContext? = nil, allowsTerminalScript: Bool = false,
        admissionCheck: (@MainActor @Sendable () -> Bool)? = nil, preparationID: UUID? = nil) -> UUID? {
        let command = invocation.definition
        guard invocation.form == nil || !command.interactive || allowsTerminalScript else { return nil }
        guard !isShuttingDown, admissionCheck?() != false else { return nil }
        let id = attempt?.id ?? UUID()
        let runDefinition = savedRunReference(.command(command))
        let authorization: ExecutionRequest
        let configFingerprint: String
        do {
            try command.validate()
            configFingerprint = try fingerprint(command)
            let resource: String
            if invocation.form == nil { resource = configFingerprint }
            else {
                struct Resource: Encodable { let definitionFingerprint: String; let arguments: [String] }
                let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                resource = fingerprint(String(decoding: try encoder.encode(Resource(definitionFingerprint: configFingerprint, arguments: invocation.execution.arguments)), as: UTF8.self))
            }
            authorization = try authorizeContribution(resolved,resource:resource,context:[.workingDirectory],caller:caller,invocation:id)
        } catch is SavedCommandValidationError {
            let notice = noticeKey("Check name, absolute paths, arguments, environment and timeout")
            if showWorkspace { settingsNoticeMessage = notice } else { launcherNoticeMessage = notice }; return nil
        } catch { showError(error); return nil }
        guard reserveExecution(id) else { return nil }
        guard admissionCheck?() != false else { executionReservations.remove(id); return nil }
        if let preparationID, !claimCommandPreparation(preparationID, execution: id) { executionReservations.remove(id); return nil }
        let cancellation: TaskRuntime.CancellationPolicy = command.interactive ? .terminal : .process({ [processRunner] in await processRunner.cancel(id) })
        guard let workerTicket = taskRuntime.register(id: id, cancellation: cancellation) else { finishExecutionReservation(id); return nil }
        var task = RunningTaskItem(id: id, title: command.name, state: .queued)
        let shape: InvocationInputShape? = invocation.form == nil ? nil : .unretainedCommandParameters
        task.inputShape = shape; tasks.insert(task, at: 0)
        // 参数命令的输出可能回显答案；仅本次内存保留，用户仍可明确保存结果。
        let materialCapture = invocation.form == nil ? beginTaskMaterialCapture(id, definition: runDefinition, input: nil) : nil
        registerActivity(id,commandID:"command."+command.id.uuidString,category:.command)
        taskRuntime.start(workerTicket) { [weak self] in
            guard let self else { return }
            var owner: InvocationWorkerOwnership?
            do {
                owner = try await beginOwnedReceipt(store: invocationStore, id: id, name: command.name, authorization: authorization,
                    configurationFingerprint: configFingerprint, initialMessage: command.interactive ? "terminal.handoffIntent" : "",
                    runDefinition: runDefinition, attempt: attempt, materialCapture: materialCapture, inputShape: shape)
                try Task.checkCancellation()
                guard !isShuttingDown else { throw CancellationError() }
                if cancelledTaskIDs.contains(id) { throw CancellationError() }
                try attempt?.willDispatch(in: self)
                // recent会发布配置代次；先跨过本次冻结派发围栏，再复查写入回调中的取消／退出。
                if invocation.form != nil { recordPreparedCommandSelection(command.id) }
                try Task.checkCancellation()
                guard !isShuttingDown, !cancelledTaskIDs.contains(id) else { throw CancellationError() }
                try attempt?.validate(in: self)
                try taskRuntime.checkCancellation(workerTicket)
                if command.interactive {
                    let outcome = try await openInTerminal(invocation, id: id, worker: workerTicket)
                    await completeTerminalHandoff(id, outcome: outcome, owner: owner)
                } else {
                    let events = await processRunner.run(invocation, id: id)
                    if taskRuntime.isCancellationRequested(workerTicket) || Task.isCancelled { await processRunner.cancel(id) }
                    for await event in events {
                        switch event {
                        case .started: updateTask(id, state: .running)
                        case let .output(text, isError):
                            _ = isError
                            let upstreamTruncated = text.contains("[process.outputTruncated]")
                            let accepted = appendOutput(id, text: text.replacingOccurrences(of: "[process.outputTruncated]", with: ""))
                            if upstreamTruncated || !accepted { markIncompleteOutput(id, notice: noticeKey("Output limit reached; remaining output was discarded")) }
                        case let .finished(result):
                            await persistResult(id, result: result, owner: owner)
                            updateTask(id, state: stateLabel(result.state), finished: true, exitCode: result.exitCode)
                            if result.state == .failed, let index = tasks.firstIndex(where: { $0.id == id }) {
                                tasks[index].noticeMessage = tasks[index].noticeMessage.appending(noticeKey("Command failed. Check executable, arguments and directory."))
                            }
                        }
                    }
                    await processRunner.waitForCompletion(id)
                }
            } catch {
                attempt?.fail(error)
                let cancelled = error is CancellationError || cancelledTaskIDs.contains(id)
                let result = ProcessResult(state: cancelled ? .cancelled : .failed, exitCode: nil, message: cancelled ? "host.cancelled" : "host.executionFailed")
                if let owner { try? await owner.finish(result) }
                updateTask(id, state: stateLabel(result.state), finished: true)
                if let index = tasks.firstIndex(where: { $0.id == id }) {
                    tasks[index].noticeMessage = cancelled ? noticeKey("Cancelled before execution") : noticeKey("Command could not be started or its receipt could not be saved.")
                }
            }
            finishExecutionReservation(id, worker: workerTicket, owner: owner)
        }
        if showWorkspace { onOpenWorkspace?(.tasks(id)) }
        return id
    }
    private func persistResult(_ id: UUID, result: ProcessResult, owner: InvocationWorkerOwnership? = nil) async {
        do {
            if let owner { try await owner.finish(result) }
            else { try await invocationStore.finish(id: id, result: result) }
        }
        catch {
            workspaceNoticeMessage = noticeKey("Execution finished, but its receipt could not be saved. Do not rerun automatically.")
            if let index = tasks.firstIndex(where: { $0.id == id }) {
                tasks[index].noticeMessage = tasks[index].noticeMessage.appending(noticeKey("Receipt unavailable; outcome after restart may be unknown."))
            }
        }
    }
    public func cancelTask(_ id: UUID) {
        // 登记早于第一次 Published willSet；尚未出现的行仍属于本次已接纳 worker。
        guard let worker = taskRuntime.ticket(for: id),
              tasks.first(where: { $0.id == id }).map(\.canCancel) ?? executionReservations.contains(id),
              taskRuntime.cancel(worker) else { return }
        cancelledTaskIDs.insert(id)
        cancelApprovals(runID: id)
        cancelWorkflowInputs(runID: id)
    }
    func updateTask(_ id: UUID, state: TaskStatus, output: String? = nil, finished: Bool = false, exitCode: Int32? = nil) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].status = state
        if let output { tasks[i].output = output }
        if finished { tasks[i].finishedAt = Date(); tasks[i].exitCode = exitCode; completeActivity(id,state:state) }
    }
    func stateLabel(_ state: ExecutionState) -> TaskStatus {
        switch state { case .queued: .queued; case .running: .running; case .succeeded: .completed; case .failed: .failed; case .cancelled: .cancelled; case .timedOut: .timedOut; case .interrupted: .interrupted }
    }
    private func openInTerminal(_ invocation: PreparedCommandInvocation, id: UUID, worker: TaskRuntime.Ticket) async throws -> TerminalHandoffOutcome {
        let folder = directory.appendingPathComponent("terminal-launches", isDirectory: true)
        let file = folder.appendingPathComponent(UUID().uuidString + ".command")
        let script = try TerminalLaunchScript.make(invocation: invocation, launchFile: file)
        do {
            try PrivateFiles.write(Data(script.utf8), to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        let outcome = await terminalHandoff.open(file: file, beforeSubmission: {
            !self.isShuttingDown && !self.taskRuntime.isCancellationRequested(worker) && !Task.isCancelled
        }, onSubmission: {
            self.taskRuntime.markIrrevocable(worker)
            self.updateTask(id, state: .handoffPending)
            self.setTerminalNotice(id, noticeKey("Terminal handoff requested. Manage execution in Terminal; this request cannot be recalled."))
        })
        // unknown 的脚本仍可能被 OS 打开，不能把停止等待伪装成撤回请求。
        if outcome == .notSubmitted || outcome == .rejected { try? FileManager.default.removeItem(at: file) }
        return outcome
    }
    private func completeTerminalHandoff(_ id: UUID, outcome: TerminalHandoffOutcome, owner: InvocationWorkerOwnership? = nil) async {
        let result: ProcessResult
        let state: TaskStatus
        switch outcome {
        case .notSubmitted:
            result = .init(state: .cancelled, message: "host.cancelled")
            state = .cancelled
            setTerminalNotice(id, noticeKey("Cancelled before execution"))
        case .acknowledged:
            result = .init(state: .succeeded, message: "terminal.handedOff")
            state = .handedOff
            setTerminalNotice(id, noticeKey("Interactive execution is managed by Terminal; output and cancellation remain there."))
        case .rejected:
            result = .init(state: .failed, message: "terminal.handoffFailed")
            state = .failed
            setTerminalNotice(id, noticeKey("Terminal could not open this command. Check Terminal before retrying."))
        case .unknown:
            result = .init(state: .interrupted, message: "terminal.handoffUnknown")
            state = .interrupted
            setTerminalNotice(id, noticeKey("Terminal did not confirm opening the command. It may already be running. Check Terminal before retrying."))
        }
        await persistResult(id, result: result, owner: owner)
        updateTask(id, state: state, finished: true)
    }
    private func setTerminalNotice(_ id: UUID, _ text: LocalizedNotice) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].noticeMessage = text
    }
}

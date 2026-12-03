import Foundation
import ExecutionCore

/// P1 只保存最小调用元数据；正文、用户动作名、模型消息、AX 目标和密钥不进入回执。
enum AITaskReceiptKind: String {
    case text = "AI action"
    case proposal = "Command proposal"
    case readOnlyAgent = "Read-only agent"
    case agent = "Agent run"
    case workflow = "Workflow run"
    case context = "Text import"
}

enum AITaskReceiptError: Error { case intentUnavailable }

extension WorkbenchModel {
    @discardableResult func beginAIReceipt(id: UUID, kind: AITaskReceiptKind, authorization: ExecutionRequest,
                        runDefinition: RunDefinitionReference? = nil, attempt: AttemptExecutionContext? = nil,
                        materialCapture: TaskMaterialCapture? = nil, configurationFingerprint: String? = nil, runTokenBudget: RunTokenBudgetSnapshot? = nil, runEstimatedCostBudget: RunEstimatedCostBudget? = nil, workflowRun: WorkflowRunRecord? = nil, inputShape: InvocationInputShape? = nil) async throws -> InvocationWorkerOwnership {
        try await beginOwnedReceipt(store: aiInvocationStore, id: id, name: kind.rawValue, authorization: authorization,
                                    configurationFingerprint: configurationFingerprint,
                                    runDefinition: runDefinition, attempt: attempt, materialCapture: materialCapture, runTokenBudget: runTokenBudget, runEstimatedCostBudget: runEstimatedCostBudget, workflowRun: workflowRun, inputShape: inputShape)
    }

    func finishAIReceipt(_ id: UUID, owner: InvocationWorkerOwnership? = nil) async {
        guard let task = tasks.first(where: { $0.id == id }) else { return }
        let state: ExecutionState
        switch task.status {
        case .completed, .draftReady: state = .succeeded
        case .cancelled: state = .cancelled
        case .timedOut: state = .timedOut
        case .interrupted, .paused: state = .interrupted
        default: state = .failed
        }
        var message = task.status == .draftReady ? "ai.proposal.draftReady" : "ai." + task.status.rawValue
        if task.status == .paused, task.runTokenPauseReason == .thresholdReached { message = "ai.paused.tokens" }
        if task.status == .paused, task.runTokenPauseReason == .usageUnavailable { message = "ai.paused.usage" }
        if task.status == .paused, task.runCostPauseReason == .thresholdReached { message = "ai.paused.cost" }
        if task.status == .paused, task.runCostPauseReason == .usageUnavailable { message = "ai.paused.costUsage" }
        do {
            if let owner {
                guard owner.id == id else { throw InvocationStoreError.staleRecovery }
                try await owner.finish(.init(state: state, message: message), runTokenBudget: task.runTokenBudget, runEstimatedCostBudget: task.runEstimatedCostBudget)
            } else { try await aiInvocationStore.finish(id: id, result: .init(state: state, message: message), runTokenBudget: task.runTokenBudget, runEstimatedCostBudget: task.runEstimatedCostBudget) }
        }
        catch {
            // 实际模型结果不因落盘失败被改写；旧 intent 仍是重启时的保守 unknown 围栏。
            let notice = noticeKey("AI finished, but its task receipt could not be saved. Do not retry automatically.")
            if let index = tasks.firstIndex(where: { $0.id == id }) {
                tasks[index].noticeMessage = tasks[index].noticeMessage.appending(notice)
            }
            workspaceNoticeMessage = notice
        }
    }

    func restoreAIReceipt(_ receipt: InvocationReceipt, usageRead: UsageRestoreReadTicket? = nil) {
        guard !isDesktopReview else { return }
        // 启动读取与用户新建任务可能交错；当前进程已有任务不能被恢复列表重复插入。
        guard !tasks.contains(where: { $0.id == receipt.id }) else { return }
        guard !isShuttingDown, !isClearingHistory, makeSessionRoom(taskSlots: 1) else { return }
        let kind = AITaskReceiptKind(rawValue: receipt.name) ?? .text
        let paused = ["ai.paused", "ai.paused.tokens", "ai.paused.usage", "ai.paused.cost", "ai.paused.costUsage"].contains(receipt.message)
        let status: TaskStatus = receipt.message == "ai.proposal.draftReady" ? .draftReady : (paused ? .paused : stateLabel(receipt.state))
        var task = RunningTaskItem(id: receipt.id, title: L(kind.rawValue), state: status,
            output: "",
            startedAt: receipt.startedAt, finishedAt: receipt.finishedAt, titleKey: kind.rawValue)
        task.restoredFromReceipt = true
        task.receiptIsAI = true
        task.runAttempt = receipt.runAttempt
        task.inputShape = receipt.inputShape
        if let budget = receipt.runTokenBudget {
            if !acceptsUsageRestoreRead(usageRead) {
                task.runTokenBudget = .init(maximumTokens: budget.maximumTokens, knownTokens: nil, completedTurns: 0, status: .usageUnavailable)
            } else {
                task.runTokenBudget = budget.status == .awaitingUsage ? .init(maximumTokens: budget.maximumTokens, knownTokens: budget.knownTokens, completedTurns: budget.completedTurns, status: .usageUnavailable) : budget
            }
        }
        if let budget = receipt.runEstimatedCostBudget {
            task.runEstimatedCostBudget = !acceptsUsageRestoreRead(usageRead) ? budget.redactingUsage :
                (budget.status == .awaitingUsage ? budget.markingUsageUnavailable : budget)
        }
        if receipt.message == "ai.paused.cost" { task.runCostPauseReason = .thresholdReached; task.noticeMessage = agentCostPauseNotice(.thresholdReached) }
        if receipt.message == "ai.paused.costUsage" { task.runCostPauseReason = .usageUnavailable; task.noticeMessage = agentCostPauseNotice(.usageUnavailable) }
        if receipt.message == "ai.paused.tokens" { task.runTokenPauseReason = .thresholdReached; task.noticeMessage = agentTokenPauseNotice(.thresholdReached) }
        if receipt.message == "ai.paused.usage" { task.runTokenPauseReason = .usageUnavailable; task.noticeMessage = agentTokenPauseNotice(.usageUnavailable) }
        if kind != .context { task.aiUsageSummary = .unknown }
        task.outputIsIncomplete = status == .interrupted
        if status == .interrupted { task.noticeMessage = noticeKey("Previous execution was interrupted. Outcome is unknown; it was not replayed.") }
        if receipt.inputShape == .unretainedImage { task.noticeMessage = task.noticeMessage.appending(noticeKey("This run included an image that is not saved in task history.")) }
        // 没有draft、执行Task、resultTarget或审批callback；后续Task只读取子metadata，不重发或复制。
        tasks.append(task)
        if let record = receipt.workflowRun {
            workflowRuns[receipt.id] = record
            let generation = historyGeneration
            Task { [weak self, agentToolStore] in
                let children = await agentToolStore.list()
                guard let self, !self.isShuttingDown, self.historyGeneration == generation,
                      self.tasks.contains(where: { $0.id == receipt.id && $0.restoredFromReceipt }),
                      self.workflowRuns[receipt.id] == record else { return }
                self.restoredWorkflowSteps[receipt.id] = record.recordedSteps(parentID: receipt.id, active: false, children: children)
            }
        }
        if kind == .workflow { loadRestoredWorkflowUsage(receipt.id) }
        else if kind != .context { loadRestoredAIUsage(receipt.id, interrupted: status == .interrupted) }
    }
}

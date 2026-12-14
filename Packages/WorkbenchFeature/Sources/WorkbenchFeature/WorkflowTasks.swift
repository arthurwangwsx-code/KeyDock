import Foundation
import AutomationCore
import AICore
import ExecutionCore

func workflowPhaseTitle(_ phase: WorkflowCheckpointPhase) -> String {
    switch phase { case .running: L("Running"); case .succeeded: L("Completed"); case .failed: L("Failed"); case .cancelled: L("Cancelled"); case .timedOut: L("Timed out"); case .unknown: L("Interrupted / unknown outcome") }
}

struct WorkflowScheduleAuthorization { let scheduleID:UUID; let revision:Int; let fingerprint:String }

public struct PendingWorkflowInput: Identifiable, Sendable {
    public let id: UUID
    public let runID: UUID
    public let stepIndex: Int
    public let initialValue: String
}

extension WorkbenchModel {
    /// 专用工作流快捷键不需要原选区，跳过Launcher的通用目标捕获。
    public func performWorkflowShortcut(id: String) {
        guard !isShuttingDown else { return }
        launcherNoticeMessage = .none
        if id.hasPrefix("workflow."), let item = catalog.first(where: { $0.id == id && $0.kind == .utility && $0.payload == id }) {
            execute(item, caller: .shortcut)
        } else { launcherNoticeMessage = noticeKey("This saved workflow is no longer available.") }
        if !launcherNotice.isEmpty { workspaceNoticeMessage = launcherNoticeMessage; onOpenWorkspace?(.workflows) }
    }

    func launchSavedWorkflow(_ id: UUID) {
        guard !isShuttingDown else { return }
        guard let definition = configuration.workflows.first(where: { $0.id == id }) else {
            launcherNoticeMessage = noticeKey("This saved workflow is no longer available."); return
        }
        do {
            let plan = try compileWorkflow(definition)
            if definition.steps.contains(where:{ if case .savedCommand = $0.operation { true } else { false } }) { _ = try requireCommandContribution() }
            let commandsUsingInput = Set(configuration.savedCommands.filter { $0.arguments.contains("{{input}}") }.map(\.id))
            if plan.requiresInitialInput(commandsUsingInput: commandsUsingInput) || plan.requiresParameterInput { onOpenWorkspace?(.workflowInput(id)) }
            else if runWorkflow(definition, input: "") == nil { launcherNoticeMessage = noticeKey("Workflow could not start. Check its steps and AI configuration.") }
        } catch { launcherNoticeMessage = noticeKey("Workflow could not start. Check its steps and AI configuration.") }
    }

    @discardableResult public func removeWorkflow(_ id:UUID) -> Bool {
        workspaceNoticeMessage = noticeKey("Review this workflow in Workflows before removing it.")
        return false
    }

    @discardableResult public func saveWorkflow(_ definition: WorkflowDefinition) -> Bool {
        guard !isShuttingDown else { workspaceNoticeMessage = noticeKey("KeyDock is quitting. No new action was started."); return false }
        do {
            _ = try compileWorkflow(definition)
            var next = configuration, value = definition
            value.version = (next.workflows.first(where:{$0.id == value.id})?.version ?? 0)+1
            if let index = next.workflows.firstIndex(where:{$0.id == value.id}) { next.workflows[index] = value }
            else { guard next.workflows.count < 32 else { throw WorkflowCompileError.tooManySteps }; next.workflows.append(value) }
            guard try JSONEncoder().encode(next).count <= 4*1_048_576 else { throw WorkflowCompileError.tooManySteps }
            return commitWorkspaceConfiguration(next)
        } catch { workspaceNoticeMessage = noticeKey("Workflow is invalid. Check names, inputs, references and budgets."); return false }
    }
    func compileWorkflow(_ definition: WorkflowDefinition, interaction: Bool = true) throws -> WorkflowPlan {
        guard Set(configuration.savedCommands.map(\.id)).count == configuration.savedCommands.count,
              Set(configuration.aiActions.map(\.id)).count == configuration.aiActions.count else { throw WorkflowCompileError.duplicateCatalogID }
        let plan = try WorkflowCompiler.compile(definition,availableCommandIDs:Set(configuration.savedCommands.map(\.id)),availableAIActionIDs:Set(configuration.aiActions.map(\.id)),allowsInteraction:interaction,commandDefinitions:configuration.savedCommands)
        for step in definition.steps {
            if case .savedCommand(let id) = step.operation {
                guard let command = configuration.savedCommands.first(where:{$0.id == id}), !command.interactive,
                      !(command.shellMode && command.arguments.contains("{{input}}")) else { throw WorkflowCompileError.missingCommand(id) }
                try WorkflowCommandBinding.validate(step: step, command: command, allowsInteraction: interaction)
                if !interaction && command.arguments.contains("{{input}}") { throw WorkflowCompileError.interactionNotAllowed(0) }
            }
        }
        return plan
    }
    @discardableResult public func runWorkflow(_ definition:WorkflowDefinition,input:String,interaction:Bool = true,
                                              parameterAnswers: [UUID: [String: CommandParameterAnswer]] = [:]) -> UUID? {
        runWorkflow(definition,input:input,interaction:interaction,runID:UUID(),parameterAnswers:parameterAnswers)
    }
    @discardableResult func runWorkflow(_ definition: WorkflowDefinition, input: String, interaction: Bool, runID id: UUID,
                                       parameterAnswers: [UUID: [String: CommandParameterAnswer]] = [:], scheduleAuthorization: WorkflowScheduleAuthorization? = nil,
                                       attempt: AttemptExecutionContext? = nil, onFinished: (@MainActor (TaskStatus) async -> Void)? = nil) -> UUID? {
        var parametersAdmitted = false, parameterBudgetReserved = false
        defer { if parameterBudgetReserved && !parametersAdmitted { releaseCommandPreparationExecution(id) } }
        do {
            guard !isShuttingDown, !executionReservations.contains(id), !tasks.contains(where:{$0.id == id}), input.utf8.count <= TaskTextLimits.inputBytes else { return nil }
            let plan = try compileWorkflow(definition,interaction:interaction)
            _ = try workflowParameterPreviews(definition, input: input, answers: parameterAnswers)
            let runDefinition = savedRunReference(.workflow(definition))
            let stepRecord = WorkflowRunRecord(definitionID: definition.id, definitionVersion: definition.version,
                stepIDs: definition.steps.map(\.id), externalStepIndices: definition.steps.indices.filter {
                    switch definition.steps[$0].operation { case .savedCommand, .aiAction: true; default: false }
                })
            let referencedCommands = Set(definition.steps.compactMap { if case .savedCommand(let id) = $0.operation { id } else { nil as UUID? } })
            var commands: [UUID:PreparedWorkflowCommand] = [:]
            if !referencedCommands.isEmpty {
                let contract = try FrozenCommandContribution(requireCommandContribution())
                for command in configuration.savedCommands where referencedCommands.contains(command.id) { commands[command.id] = .init(command:command,contract:contract) }
            }
            let referencedAI = Set(definition.steps.compactMap { step -> UUID? in if case .aiAction(let id) = step.operation { id } else { nil } })
            var actions: [UUID:PreparedWorkflowAI] = [:]
            for action in configuration.aiActions where referencedAI.contains(action.id) {
                let settings = try resolveAISettings(action: action, scene: .workflow)
                actions[action.id] = PreparedWorkflowAI(action:action,provider:try provider(settings: settings), settings: settings)
            }
            let modelFingerprint = objectFingerprint(actions.keys.sorted { $0.uuidString < $1.uuidString }.map { $0.uuidString + "|" + actions[$0]!.settings.fingerprint })
            let authorization: ExecutionRequest
            if let scheduleAuthorization {
                guard !interaction, scheduleAuthorization.fingerprint == (try scheduleFingerprint(definition.id)) else { throw ScheduleError.revisionConflict }
                let scope = ExecutionResourceScope.exact(namespace:"keydock.schedule",identifier:fingerprint(scheduleAuthorization.scheduleID.uuidString+"|"+String(scheduleAuthorization.revision)+"|"+scheduleAuthorization.fingerprint))
                authorization = ExecutionRequest(invocationID:id,commandID:"keydock.workflow."+definition.id.uuidString,commandVersion:definition.version,toolID:"keydock.schedule.workflow",toolVersion:1,caller:.workflow,callerInstanceID:scheduleAuthorization.scheduleID.uuidString,resourceScope:scope,effects:[.read])
                let grant = PolicyGrant(caller:.workflow,callerInstanceID:scheduleAuthorization.scheduleID.uuidString,commandID:authorization.commandID,commandVersion:definition.version,toolID:authorization.toolID,toolVersion:1,resourceScope:scope,allowedEffects:[.read],expiresAt:Date().addingTimeInterval(30),sideEffectsApproved:true,invocationID:id)
                try ExecutionPolicy.authorize(request:authorization,grant:grant)
            } else { authorization = try authorizeHostAction(id:"workflow."+definition.id.uuidString,operation:.navigate,resource:definition.id.uuidString+"|"+String(definition.version),invocation:id) }
            let selectedCommands = commands.values.map(\.command)
            let usesParameters = selectedCommands.contains { $0.parameterForm != nil }
            guard reserveAutomationParameterExecution(id, commands: selectedCommands) else { admissionNotice(); return nil }
            parameterBudgetReserved = usesParameters
            let draft = createDraft(input:input)
            guard ownsDraft(draft), reserveExecution(id,draft:draft,aiConversation:actions.values.contains { $0.provider.configuration.requestProtocol == .responses }) else { return nil }
            guard let workerTicket = taskRuntime.register(id: id, cancellation: .cooperative) else { finishExecutionReservation(id); return nil }
            tasks.insert(RunningTaskItem(id:id,title:definition.name,state:.running,draftID:draft.id),at:0)
            AIInputOrigin(draft).apply(to: &tasks[0])
            if scheduleAuthorization != nil { tasks[0].source = .scheduled }
            tasks[0].receiptIsAI = true
            // 前序输出、参数命令输出和后续AI均可能包含答案，不自动保留正文。
            let materialCapture = usesParameters ? nil : beginTaskMaterialCapture(id, definition: runDefinition, input: input)
            let inputShape: InvocationInputShape? = usesParameters ? .unretainedAutomationCommandParameters : nil
            tasks[0].aiUsageSummary = .pending; workflowAIUsage[id] = WorkflowUsageState()
            aiTaskIDs.insert(id); registerActivity(id,commandID:"workflow."+definition.id.uuidString,category:.workflow)
            let host = WorkflowExecutionHost(commands:commands,actions:actions,steps:Dictionary(uniqueKeysWithValues:definition.steps.map { ($0.id, $0) }),parameterAnswers:parameterAnswers,runner:processRunner,journal:agentToolStore,manual:{ [weak self] request in await self?.requestWorkflowInput(request) },onUsage:{ [weak self] value in
                await self?.recordUsage(id:value.id,endpoint:value.endpoint,model:value.model,purpose:"workflow."+definition.id.uuidString,observations:value.usage,outcome:value.outcome,
                                       recorder:value.recorder,parentRunID:value.parentRunID,workflowStepID:value.stepID)
            },approve:{ [weak self] proposal in guard let self else { return false }; return try await self.requestApproval(proposal) })
            taskRuntime.start(workerTicket) { [weak self] in
                guard let self else { return }
                var started = false
                var owner: InvocationWorkerOwnership?
                do {
                    let ownership = try await beginAIReceipt(id:id,kind:.workflow,authorization:authorization,runDefinition:runDefinition,attempt:attempt,materialCapture:materialCapture,configurationFingerprint:modelFingerprint,workflowRun:stepRecord,inputShape:inputShape)
                    owner = ownership; started = true
                    guard let ticket = ownership.begun.workflowStamp else { throw InvocationStoreError.invalidMetadata }
                    workflowRuns[id] = stepRecord
                    try Task.checkCancellation()
                    guard !isShuttingDown, !cancelledTaskIDs.contains(id) else { throw CancellationError() }
                    try attempt?.willDispatch(in: self)
                    let result = await WorkflowRunner.run(plan,input:input,runID:id,host:{ request in try await host.invoke(request) },persistence:.init { [weak self] checkpoint in
                        let fact = WorkflowStepFact(sequence: checkpoint.sequence, stepIndex: checkpoint.stepIndex,
                            stepID: checkpoint.stepID, childInvocationID: checkpoint.childInvocationID,
                            phase: WorkflowStepFact.Phase(rawValue: checkpoint.phase.rawValue)!,
                            inputBytes: checkpoint.inputBytes, outputBytes: checkpoint.outputBytes,
                            totalOutputBytes: checkpoint.totalOutputBytes, reason: checkpoint.reason?.rawValue)
                        let record = try await ownership.store.appendWorkflowFact(id: id, fact: fact, ticket: ticket)
                        await self?.publishWorkflowRecord(record, runID: id)
                    },materialObservation:materialCapture.map { capture in .init { capture.observe($0) } },onCheckpoint:{ [weak self] checkpoint in
                        Task { @MainActor [weak self] in self?.publishWorkflowCheckpoint(checkpoint) }
                    })
                    await host.close(cancel:result.outcome != .succeeded)
                    if let checkpoint = result.checkpoints.last { publishWorkflowCheckpoint(checkpoint) }
                    let state: TaskStatus
                    switch result.outcome { case .succeeded: state = .completed; case .cancelled: state = .cancelled; case .timedOut: state = .timedOut; case .unknown: state = .interrupted; case .failed: state = .failed }
                    _ = appendOutput(id,text:result.output); updateTask(id,state:result.hasUncertainHostOutcome ? .interrupted:state,finished:true)
                    if result.hasUncertainHostOutcome, let index = tasks.firstIndex(where:{$0.id == id}) { tasks[index].noticeMessage = noticeKey("A workflow step may have effects. Check the result before starting a new run; nothing was replayed.") }
                    if result.reason == .checkpointPersistence, let index = tasks.firstIndex(where: { $0.id == id }) {
                        tasks[index].noticeMessage = tasks[index].noticeMessage.appending(noticeKey("Workflow step records could not be saved. No later step was started."))
                    }
                } catch {
                    attempt?.fail(error); await host.close(cancel:true)
                    updateTask(id,state:Task.isCancelled || error is CancellationError ? .cancelled:.failed,finished:true)
                }
                cancelWorkflowInputs(runID:id)
                await finishWorkflowUsage(id)
                if started { await finishAIReceipt(id, owner: owner) }; await agentToolStore.releaseParentProtection(for:id); finishExecutionReservation(id, worker: workerTicket, owner: owner)
                if let onFinished { await onFinished(tasks.first(where:{$0.id == id})?.status ?? .interrupted) }
            }
            parametersAdmitted = true
            if interaction { onOpenWorkspace?(.tasks(id)) }; return id
        } catch { workspaceNoticeMessage = noticeKey("Workflow could not start. Check its steps and AI configuration."); return nil }
    }
    func publishWorkflowRecord(_ record: WorkflowRunRecord, runID: UUID) {
        guard !isShuttingDown, tasks.contains(where: { $0.id == runID && $0.isRunning }),
              (workflowRuns[runID]?.facts.count ?? -1) <= record.facts.count else { return }
        workflowRuns[runID] = record
    }
    func publishWorkflowCheckpoint(_ checkpoint: WorkflowCheckpoint) {
        guard !isShuttingDown, tasks.first(where:{$0.id == checkpoint.runID})?.isRunning == true,
              (workflowCheckpoints[checkpoint.runID]?.sequence ?? -1) < checkpoint.sequence else { return }
        workflowCheckpoints[checkpoint.runID] = checkpoint
    }
    func requestWorkflowInput(_ request: WorkflowHostRequest) async -> String? {
        guard request.allowsInteraction, !isShuttingDown, !Task.isCancelled else { return nil }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, !isShuttingDown, !cancelledTaskIDs.contains(request.runID) else { continuation.resume(returning:nil); return }
                pendingWorkflowInputs.append(.init(id:id,runID:request.runID,stepIndex:request.stepIndex,initialValue:request.input)); workflowInputContinuations[id] = continuation
                updateTask(request.runID,state:.awaitingApproval)
            }
        } onCancel: { Task { @MainActor [weak self] in self?.resolveWorkflowInput(id,value:nil) } }
    }
    public func resolveWorkflowInput(_ id: UUID,value: String?) {
        guard let request = pendingWorkflowInputs.first(where:{$0.id == id}) else { return }
        pendingWorkflowInputs.removeAll{$0.id == id}
        let permitted = !isShuttingDown && !cancelledTaskIDs.contains(request.runID) && tasks.first(where:{$0.id == request.runID})?.canCancel == true && (value?.utf8.count ?? 0) <= TaskTextLimits.inputBytes
        if tasks.first(where:{$0.id == request.runID})?.isRunning == true { updateTask(request.runID,state:.running) }
        workflowInputContinuations.removeValue(forKey:id)?.resume(returning:permitted ? value:nil)
    }
    func cancelWorkflowInputs(runID: UUID) { for id in pendingWorkflowInputs.filter({$0.runID == runID}).map(\.id) { resolveWorkflowInput(id,value:nil) } }
}

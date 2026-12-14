import Foundation
import Combine
import CommandCore
import ExecutionCore
import MacAdapters
import AgentCore
import AutomationCore
import AICore

/// 当前缓存目录作为真实 Provider 接入统一查询链路，不再在 UI 旁路调用 rank。
private struct LauncherCatalogProvider: CommandProviding {
    let id = "keydock.catalog"
    let items: [CommandItem]
    func commands(matching query: String) async throws -> [CommandItem] {
        try Task.checkCancellation()
        return items
    }
}

@MainActor public final class LauncherSession: ObservableObject {
    @Published public var query = "" { didSet { if !query.utf8.elementsEqual(oldValue.utf8) { store.invalidateLauncherReplies() }; search() } }
    @Published public var results: [CommandItem] = []
    @Published public var selectedID: String?
    @Published public private(set) var selectionScrollRequest = UUID()
    @Published public var focusRequest = UUID()
    @Published public var actionsVisible = false { didSet { if oldValue != actionsVisible { layoutModeRevision &+= 1 } } }
    @Published public var contextCapturePending = false
    @Published public private(set) var queryRequest: QueryRequest?
    @Published public private(set) var resultBatch: ResultBatch?
    public var onExecute: ((CommandItem) -> Void)?
    @Published public var draft: AIDraftDocument? { didSet { if oldValue?.id != draft?.id { layoutModeRevision &+= 1 }; updateVisibleReferences() } }
    var layoutModeRevision: UInt64 = 0
    @Published var draftCloseIntent: AIDraftCloseIntent?
    public var ownsDraftCloseReview: Bool { draftCloseIntent != nil }
    private let visibilityOwner = UUID()
    private var visible = false
    private let store: WorkbenchModel
    private let coordinator = QueryCoordinator()
    private let fileService = try? FileSearchService()
    private var generation: UInt64 = 0
    private var searchTask: Task<Void, Never>?
    private var contributionQueryPlan: ContributionQueryPlan?
    private var subscriptions: Set<AnyCancellable> = []
    public init(store: WorkbenchModel) {
        self.store = store
        store.$catalog.sink { [weak self] _ in Task { @MainActor in self?.search() } }.store(in: &subscriptions)
        store.$configuration.sink { [weak self] _ in Task { @MainActor in self?.search() } }.store(in: &subscriptions)
    }
    public var selection: CommandItem? { results.first { $0.id == selectedID } }
    public func setVisible(_ value: Bool) { visible = value; if !value { searchTask?.cancel(); queryRequest = nil; resultBatch = nil }; updateVisibleReferences() }
    private func updateVisibleReferences() {
        if visible { store.setVisibleReferences(owner: visibilityOwner, draftID: draft?.id, taskID: nil) }
        else { store.releaseVisibleReferences(owner: visibilityOwner) }
    }
    public func removeHistory(draftIDs: Set<UUID>) { if let draft, draftIDs.contains(draft.id) { self.draft = nil } }
    public func reset() {
        guard !ownsDraftCloseReview else { return }
        draft = nil; query = ""; selectedID = nil; actionsVisible = false; focusRequest = UUID(); search()
    }
    func prepareDraftClose(_ document: AIDraftDocument) {
        guard !ownsDraftCloseReview, draft === document, store.ownsDraft(document), !document.isClosing, !store.isShuttingDown else { return }
        // 先登记逻辑owner，早于原生sheet让出父窗口key；直到实际dismiss才释放。
        draftCloseIntent = AIDraftCloseIntent(document: document)
    }
    func draftCloseDidDismiss(_ id: UUID) {
        guard draftCloseIntent?.id == id else { return }
        draftCloseIntent = nil
    }
    public func search() {
        searchTask?.cancel(); generation &+= 1
        let request = QueryRequest(generation: generation, text: query, source: "keydock.launcher")
        queryRequest = request; resultBatch = nil
        let snapshot = store.contributionSnapshot, configuration = store.configuration
        let items = store.catalog.filter { (!query.isEmpty || $0.kind != .window) && ($0.contribution == nil || $0.contribution?.epoch == snapshot.epoch) }
        let provider = LauncherCatalogProvider(items: items), preferences = configuration.preferences
        let plan: ContributionQueryPlan
        if store.isDesktopReview { plan = ContributionQueryPlan(epoch: snapshot.epoch, sources: [:]) }
        else { plan = (try? store.contributions.queryPlan(configuration:configuration,snapshot:snapshot,files:fileService)) ?? ContributionQueryPlan(epoch:snapshot.epoch,sources:[:]) }
        contributionQueryPlan = plan
        searchTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let stream = await coordinator.search(request:request,providers:[provider]+plan.providers,preferences:preferences)
            for await batch in stream {
                guard !Task.isCancelled, store.contributionEpoch == snapshot.epoch, queryRequest?.queryID == batch.queryID,
                      queryRequest?.generation == batch.generation else { return }
                // 初始空批次只是等待状态，不闪出“无结果”，也不使旧结果变成可执行的新结果。
                guard !batch.items.isEmpty || batch.isComplete else { continue }
                results = batch.items; resultBatch = batch
                if !results.contains(where: { $0.id == selectedID }) {
                    selectedID = results.first?.id; selectionScrollRequest = UUID()
                }
            }
        }
    }
    public func move(_ delta: Int) {
        let visible = results; guard !visible.isEmpty else { return }
        let index = visible.firstIndex { $0.id == selectedID } ?? 0
        selectedID = visible[max(0, min(visible.count - 1, index + delta))].id
        selectionScrollRequest = UUID()
    }
    public func execute() {
        guard let request = queryRequest, let batch = resultBatch,
              request.queryID == batch.queryID, request.generation == batch.generation,
              let selection else { return }
        let captured = request.queryID
        if let plan = contributionQueryPlan, store.dispatchContributionSelection(selection,plan:plan,stillCurrent:{ [weak self] in
            self?.visible == true && self?.queryRequest?.queryID == captured && self?.selectedID == selection.id
        }) { return }
        if let onExecute { onExecute(selection) } else { store.execute(selection) }
    }
}

@MainActor public final class SettingsSession: ObservableObject {
    @Published public var mcpDraft = MCPServerDraft()
    @Published var aiRateDraft: AIRateEditorDraft?
    @Published var aiRateDismissing = false
    var mcpDraftEpoch = UUID()
    @Published public var pane: SettingsPane = .general { didSet { if pane != .aiService { invalidateModelInventory(clear: false) }; UserDefaults.standard.set(pane.rawValue, forKey: panePreferenceKey); onPaneChanged?() } }
    private var panePreferenceKey = "KeyDock.SettingsPane"
    public var onPaneChanged: (() -> Void)?
    public var editedCommandSourceRunID: UUID? { commandEditor?.sourceRunID }
    private weak var store: WorkbenchModel?
    private let visibilityOwner = UUID()
    private var visible = false
    public var editedCommand: SavedCommand? { commandEditor?.closed == false ? commandEditor?.initialDefinition : nil }
    @Published var commandEditor: CommandEditorDraft?
    @Published var commandEditorPresentation: CommandEditorPresentation?
    var commandEditorStaging: CommandEditorDraft?
    var commandEditorTransition = false
    var commandEditorCancelTransition = false
    var commandEditorVisibilityDirty = false
    var commandEditorPendingDismiss: UUID?
    var commandEditingStore: WorkbenchModel? { store }
    var commandEditorVisible: Bool { visible }
    func commandEditorReferencesChanged() { updateVisibleReferences() }
    @Published public var editedAction: AIActionPreset?
    var editedActionExistingID: UUID?
    @Published var savedItemRemoval: SavedItemRemovalPresentation?
    @Published var deletedToolPreferencesReview: DeletedToolPreferencePresentation?
    @Published var settingsSummaryExport: SettingsSummaryPresentation?
    @Published var settingsSummaryDismissing = false
    @Published var configurationExport: ConfigurationExportPresentation?
    @Published var configurationExportDismissing = false
    @Published var sourceRemoval: SourceRemovalPresentation?
    @Published var sourceRemovalDismissing = false
    @Published var desktopWorkspaceEditor: DesktopWorkspaceEditorDraft?
    @Published var applicationActionEditor: ApplicationActionEditorDraft?
    @Published var applicationActionEditorDismissing = false
    var canBeginSavedItemEditor: Bool {
        store?.isShuttingDown == false && !commandEditorTransition && commandEditor == nil && commandEditorPresentation == nil && editedAction == nil && aiRateDraft == nil && !aiRateDismissing && savedItemRemoval == nil && deletedToolPreferencesReview == nil && desktopWorkspaceEditor == nil && applicationActionEditor == nil && !applicationActionEditorDismissing && settingsSummaryExport == nil && !settingsSummaryDismissing && configurationExport == nil && !configurationExportDismissing && sourceRemoval == nil && !sourceRemovalDismissing
    }
    @Published var apiSaveNotice: LocalizedNotice = .none
    @Published public var apiKey = "" { didSet { apiSaveNotice = .none; invalidateModelInventory() } }
    @Published public var keyStored = false
    @Published public var endpoint = "" {
        didSet {
            apiSaveNotice = .none; invalidateModelInventory()
            // 草稿密钥只属于输入时的准确端点；改地址后必须重新明确输入。
            if !endpoint.utf8.elementsEqual(oldValue.utf8) { apiKey = "" }
        }
    }
    @Published public var modelName = "" { didSet { apiSaveNotice = .none } }
    @Published var aiModelSettings = AIModelSettings() { didSet { apiSaveNotice = .none } }
    @Published var aiImageSettings = AIImageSettings() { didSet { apiSaveNotice = .none } }
    @Published var aiModelScene = AIScene.translation
    @Published public var localHTTP = false { didSet { apiSaveNotice = .none; invalidateModelInventory() } }
    @Published public var tokenParameter = "max_completion_tokens" { didSet { apiSaveNotice = .none } }
    @Published var modelInventory: AIModelInventory?
    @Published var modelInventoryBusy = false
    @Published var modelInventoryNotice: LocalizedNotice = .none
    var modelInventoryRequestID = UUID()
    var modelInventoryTask: Task<Void, Never>?
    var modelInventorySubscription: AnyCancellable?
    var modelInventoryVisible: Bool { visible }
    @Published public var shortcutQuery = ""
    @Published public var shortcutCategory: ShortcutCategory = .all {
        didSet { if shortcutCategory != oldValue { shortcutTargetID = nil; shortcutQuery = "" } }
    }
    @Published public private(set) var shortcutTargetID: String?
    public func focusShortcut(_ item: CommandItem) {
        if item.id == "utility.clipboard" { shortcutCategory = .all; shortcutQuery = ""; shortcutTargetID = nil; pane = .shortcuts; return }
        shortcutCategory = .all; shortcutQuery = item.title; shortcutTargetID = item.id; pane = .shortcuts
    }
    public func editShortcutQuery(_ query: String) { shortcutTargetID = nil; shortcutQuery = query }
    public func shortcutItems(in catalog: [CommandItem], preferences: CommandPreferences) -> [CommandItem] {
        // 具体窗口ID含PID与AX对象身份，不能作为持久快捷键；只绑定稳定窗口动作。
        let stable = catalog.filter { $0.kind != .window && $0.id != "utility.clipboard" && shortcutCategory.contains($0) }
        if let shortcutTargetID, let target = stable.first(where: { $0.id == shortcutTargetID }) { return [target] }
        if !shortcutQuery.isEmpty { return Array(CommandSearch.rank(query: shortcutQuery, items: stable, preferences: preferences).prefix(40)) }
        return Array(stable.filter { shortcutCategory != .all || $0.kind != .application || preferences.favorites.contains($0.id) || store?.shortcut(for: $0.id) != nil }.prefix(150))
    }
    public init(store: WorkbenchModel) {
        self.store = store
        panePreferenceKey = store.allowContextCapture ? "KeyDock.SettingsPane" : "KeyDock.Smoke.SettingsPane"
        pane = UserDefaults.standard.string(forKey: panePreferenceKey).flatMap(SettingsPane.init(rawValue:)) ?? .general
        endpoint = store.configuration.endpoint; modelName = store.configuration.model
        aiModelSettings = store.configuration.aiModelSettings
        aiImageSettings = store.configuration.aiImageSettings
        localHTTP = store.configuration.localHTTP; tokenParameter = store.configuration.tokenLimitParameter
        prepareInitialAIService()
        modelInventorySubscription = store.$modelInventoryEpoch.dropFirst().sink { [weak self] _ in self?.invalidateModelInventory() }
    }
    public func beginNewCommand() {
        let command = SavedCommand(name: "", executable: "/usr/bin/printf")
        _ = beginCommandEditor(command, source: .new(command.id))
    }
    public func beginNewAction() {
        guard canBeginSavedItemEditor else { return }
        editedActionExistingID = nil; editedAction = AIActionPreset(name: "", prompt: "")
    }
    @discardableResult func beginNextCommandReview(in store: WorkbenchModel) -> Bool {
        guard let id = store.pendingCommandReviews.first?.id else { return false }
        return beginCommandReview(id, in: store)
    }
    @discardableResult public func beginCommandReview(_ id: UUID, in store: WorkbenchModel) -> Bool {
        guard commandEditingStore === store, let review = store.pendingCommandReviews.first(where: { $0.id == id }) else { return false }
        return beginCommandEditor(review.command, source: .new(review.command.id), reviewID: id)
    }
    public func setVisible(_ value: Bool) { visible = value; commandEditorVisibilityChanged(); if !value { invalidateModelInventory(clear: false); invalidateSettingsSummaryExport(); invalidateConfigurationExport(); invalidateSourceRemoval(); if let draft = aiRateDraft { cancelAIRate(draft.id) }; mcpDraftEpoch = UUID(); mcpDraft.apiKey = "" }; updateVisibleReferences() }
    private func updateVisibleReferences() {
        guard let store else { return }
        if visible { store.setVisibleReferences(owner: visibilityOwner, draftID: nil, taskID: editedCommandSourceRunID) }
        else { store.releaseVisibleReferences(owner: visibilityOwner) }
    }
    public func removeHistory(taskIDs: Set<UUID>) {
        if editedCommandSourceRunID.map(taskIDs.contains) == true { invalidateCommandEditor() }
    }
}

@MainActor public final class WorkspaceSession: ObservableObject {
    public enum Page: String, CaseIterable { case tasks, retainedTaskContent, ai, clipboard, agent, activity, workflows, tools }
    @Published public var page: Page = .tasks { didSet { if page != .tools { files.cancelPendingSearch() } } }
    @Published public var selectedTool: WorkspaceTool? {
        didSet { if oldValue == .files && selectedTool != .files { files.cancelPendingSearch() } }
    }
    @Published var toolQuery = ""
    @Published public var selectedTaskID: UUID? { didSet { updateVisibleReferences() } }
    @Published public var draft: AIDraftDocument? { didSet { updateVisibleReferences() } }
    @Published public var agentInput = ""
    @Published var agentParameterDrafts = AutomationParameterDraftCollection()
    @Published var workflowParameterDrafts = AutomationParameterDraftCollection()
    @Published var workflowParameterEditorActive = false
    @Published var agentWorkspaceMode: AgentWorkspaceMode = .run
    @Published var workflowWorkspaceMode: WorkflowWorkspaceMode = .run
    @Published var latestAgentWorkspaceRunID: UUID?
    @Published var latestWorkflowWorkspaceRunID: UUID?
    @Published var agentRemovalReviewActive = false
    var agentEditorSource: AgentProfileEditorSource = .unavailable
    var agentEditorBirth = UUID()
    var agentProfileMutationInProgress = false
    let scheduleEditor = ScheduleEditorSession()
    private var editingAgentTokenThreshold = false
    @Published var agentRunTokenText = "32000"
    private var editingAgentCostThreshold = false
    @Published var agentCostCurrencyText = ""
    @Published var agentCostAmountText = ""
    @Published public var agentProfile = AgentDefinition() {
        didSet {
            agentParameterDrafts.clear()
            if !editingAgentTokenThreshold && (agentProfile.id != oldValue.id || agentProfile.version != oldValue.version || agentProfile.maxRunTokens != oldValue.maxRunTokens) {
                agentRunTokenText = agentProfile.maxRunTokens.map(String.init) ?? "32000"
            }
            if !editingAgentCostThreshold && (agentProfile.id != oldValue.id || agentProfile.version != oldValue.version || agentProfile.estimatedCostLimit != oldValue.estimatedCostLimit) {
                agentCostCurrencyText = agentProfile.estimatedCostLimit?.currency ?? ""
                agentCostAmountText = agentProfile.estimatedCostLimit?.maximumAmount ?? ""
            }
        }
    }
    var hasValidAgentTokenThresholdDraft: Bool { agentProfile.maxRunTokens.map { (1...RunTokenBudgetSnapshot.maximumThreshold).contains($0) } ?? true }
    var hasValidAgentCostThresholdDraft: Bool { agentProfile.estimatedCostLimit?.isValid != false }
    func setAgentCostCurrencyText(_ text: String) {
        editingAgentCostThreshold = true; defer { editingAgentCostThreshold = false }
        agentCostCurrencyText = text
        if agentProfile.estimatedCostLimit != nil { agentProfile.estimatedCostLimit = costThresholdDraft }
    }
    func setAgentCostAmountText(_ text: String) {
        editingAgentCostThreshold = true; defer { editingAgentCostThreshold = false }
        agentCostAmountText = text
        if agentProfile.estimatedCostLimit != nil { agentProfile.estimatedCostLimit = costThresholdDraft }
    }
    private var costThresholdDraft: EstimatedCostLimit {
        .init(currency: agentCostCurrencyText.trimmingCharacters(in: .whitespacesAndNewlines),
              maximumAmount: agentCostAmountText.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    func setAgentCostThresholdEnabled(_ enabled: Bool) {
        editingAgentCostThreshold = true; defer { editingAgentCostThreshold = false }
        agentProfile.estimatedCostLimit = enabled ? costThresholdDraft : nil
    }
    func setAgentTokenThresholdText(_ text: String) {
        editingAgentTokenThreshold = true; defer { editingAgentTokenThreshold = false }
        agentRunTokenText = text; agentProfile.maxRunTokens = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }
    func setAgentTokenThresholdEnabled(_ enabled: Bool) {
        editingAgentTokenThreshold = true; defer { editingAgentTokenThreshold = false }
        agentProfile.maxRunTokens = enabled ? (Int(agentRunTokenText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) : nil
    }
    var agentProfileLoaded = false
    @Published public var workflowDraft = WorkflowDefinition(name:"",steps:[.init(operation:.transform(.trim))]) {
        didSet { workflowParameterDrafts.clear() }
    }
    var workflowEditorOrigin: (id: UUID, fingerprint: String)?
    @Published public var workflowInput = ""
    @Published var workflowLaunch: WorkflowLaunchDraft?
    @Published var attemptPreparation: AttemptPreparationPresentation?
    @Published var attemptPreparationDismissing = false
    var attemptPreparationTransition = false
    var attemptPreparationStaging: AttemptPreparationPresentation?
    var attemptPreparationCancelTransition = false
    var attemptPreparationPendingDismiss: UUID?
    @Published var commandPreparation: CommandPreparationDraft?
    var commandPreparationTransitionInProgress = false
    var commandPreparationPendingDismiss: UUID?
    var commandPreparationStaging: CommandPreparationDraft?
    var commandPreparationCancelTransition = false
    weak var commandPreparationStore: WorkbenchModel?
    @Published var taskMaterialPresentation: TaskMaterialPresentation?
    @Published var taskMaterialDismissing = false
    var workflowLoaded = false
    @Published public private(set) var toolsInput: TextContextInput = .empty
    public var toolsText: String { toolsInput.text }
    public var toolsSourceName: String { toolsInput.provenance?.title ?? "" }
    let contextOwnerID = UUID()
    weak var toolsOwner: WorkbenchModel?
    func setToolsInput(_ value: TextContextInput) { toolsInput = value }
    @Published public var selectedWebActionID: UUID?
    @Published var webActionDraft = WebActionEditorDraft()
    @Published public var selectedCollectionID: UUID?
    @Published var collectionDraft = CollectionEditorDraft()
    @Published public var webQuery = ""
    @Published public var unitInput = ""
    @Published public var unitResult = ""
    @Published public var calculatorInput = ""
    @Published public var calculatorResult = ""
    @Published var snippetDraft = SnippetEditorDraft()
    @Published var savedToolRemoval: SavedItemRemovalPresentation?
    @Published var sourceRemoval: SourceRemovalPresentation?
    @Published var sourceRemovalDismissing = false
    @Published public var selectedMCPSourceID: UUID?
    @Published public var mcpPromptArguments = "{}"
    var contextGeneration = UUID()
    private weak var store: WorkbenchModel?
    private let visibilityOwner = UUID()
    private var visible = false
    public let clipboard = ClipboardBrowserSession()
    public let files = FileSearchSession()
    public var clipboardQuery: String {
        get { clipboard.query }
        set { clipboard.query = newValue }
    }
    private var clipboardChanges: AnyCancellable?
    private var scheduleEditorChanges: AnyCancellable?
    public init() {
        agentEditorSource = .new(agentProfile.id)
        clipboardChanges = clipboard.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        scheduleEditorChanges = scheduleEditor.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
    public func setVisible(_ value: Bool, in store: WorkbenchModel) {
        self.store = store; visible = value
        if !value {
            agentParameterDrafts.clear(); workflowParameterDrafts.clear(); workflowParameterEditorActive = false
            invalidateCommandPreparation()
            scheduleEditor.cancelReview()
            files.cancelPendingSearch(); invalidateSourceRemoval(); invalidateAttemptPreparation()
            invalidateTaskMaterialPresentation()
            if let launch = workflowLaunch { cancelWorkflowLaunch(launch.id) }
            if let removal = savedToolRemoval { cancelToolRemoval(removal.id) }
        }
        updateVisibleReferences()
    }
    public func present(_ route: WorkspaceRoute? = nil, in store: WorkbenchModel) {
        setVisible(true, in: store)
        guard !hasPendingOrDismissingModal else { return }
        if let route { navigate(route, store: store) }
        else if page == .tasks && selectedTaskID == nil { navigate(.tasks(nil), store: store) }
    }
    private func updateVisibleReferences() {
        guard let store else { return }
        if visible { store.setVisibleReferences(owner: visibilityOwner, draftID: draft?.id, taskID: selectedTaskID) }
        else { store.releaseVisibleReferences(owner: visibilityOwner) }
    }
    public func removeHistory(taskIDs: Set<UUID>, draftIDs: Set<UUID>, in store: WorkbenchModel) {
        if let current = taskMaterialPresentation, taskIDs.contains(current.key.invocationID) { invalidateTaskMaterialPresentation() }
        if let draft, draftIDs.contains(draft.id) { self.draft = nil }
        if selectedTaskID.map(taskIDs.contains) == true { selectedTaskID = store.tasks.first?.id }
    }
    public func navigate(_ route: WorkspaceRoute, store: WorkbenchModel) {
        switch route {
        case .tasks(let id): page = .tasks; if let id { selectedTaskID = id } else if selectedTaskID == nil { selectedTaskID = store.tasks.first?.id }
        case .retainedTaskContent: page = .retainedTaskContent
        case .ai(let id): page = .ai; draft = store.drafts[id]
        case .clipboard: page = .clipboard
        case .agent: page = .agent
        case .activity: page = .activity
        case .workflows: page = .workflows
        case .workflowInput(let id): prepareWorkflowLaunch(id, in: store)
        case .tools: page = .tools
        case .textTool: page = .tools; selectedTool = .text
        case .web(let id): page = .tools; selectedTool = .urls; selectedWebActionID = id
        case .collection(let id): page = .tools; selectedTool = .collections; selectedCollectionID = id
        }
    }
    public func createDraft(in store: WorkbenchModel) {
        let next = store.createDraft()
        guard store.ownsDraft(next) else { return }
        draft = next; page = .ai
    }
    public func availableDrafts(in store: WorkbenchModel) -> [AIDraftDocument] {
        store.draftOrder.reversed().compactMap { store.drafts[$0] }.filter { store.ownsDraft($0) }
    }
}


extension LauncherSession {
    public var layoutSnapshot: LauncherLayoutSnapshot {
        let request = queryRequest
        let batch = resultBatch.flatMap { value in
            request?.queryID == value.queryID && request?.generation == value.generation ? value : nil
        }
        let notices = [!store.applicationIndexNotice.isEmpty, store.shortcutsUnavailable, !store.launcherNotice.isEmpty].filter { $0 }.count
        return .init(mode: draft == nil ? .search : .compactAI, modeRevision: layoutModeRevision,
            queryID: request?.queryID, generation: request?.generation ?? 0,
            resultCount: batch?.items.count, isComplete: batch?.isComplete ?? false, noticeSlots: notices,
            held: actionsVisible || ownsDraftCloseReview)
    }
}

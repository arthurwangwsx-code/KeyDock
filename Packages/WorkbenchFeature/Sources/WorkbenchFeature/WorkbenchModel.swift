import AppKit
import SwiftUI
import CommandCore
import ExecutionCore
import AICore
import MacAdapters
import KeyDockUI
import AgentCore
import AutomationCore
import MCPAdapters

enum WorkbenchLifecycleError: Error { case shuttingDown }

struct ConfigurationMutationToken: Equatable {
    fileprivate let id: UUID
    fileprivate init() { id = UUID() }
}

/// 唯一业务 Store：共享服务、配置、任务与文档；窗口导航、搜索和编辑状态由各 Session 拥有。
@MainActor public final class WorkbenchModel: ObservableObject {
    @Published public private(set) var isShuttingDown = false
    @Published public var shortcutsUnavailable = false
    @Published public private(set) var configuration: AppConfiguration {
        didSet {
            agentProfileRevisions.reconcile(configuration.agents)
            commandDefinitionRevisions.reconcile(configuration.savedCommands)
            configurationExportGeneration = UUID()
            if (configuration.savedApplicationActions ?? legacyApplicationActions?.actions) != (oldValue.savedApplicationActions ?? legacyApplicationActions?.actions) {
                applicationActionsEpoch = UUID()
                for lease in desktopLeases.values { lease.revoke() }
            }
            if configuration.disabledContributions != oldValue.disabledContributions { contributionEpoch = UUID() }
            if !configuration.endpoint.utf8.elementsEqual(oldValue.endpoint.utf8) || configuration.localHTTP != oldValue.localHTTP { invalidateModelInventories() }
        }
    }
    var configurationExportGeneration = UUID()
    var agentProfileRevisions = AgentProfileRevisions()
    var commandDefinitionRevisions = CommandDefinitionRevisions()
    var commandPreparationRequestInProgress = false
    var commandPreparationBudgets: [UUID: CommandPreparationBudget] = [:]
    var commandEditorBudgets: [UUID: Int] = [:]
    // 必须早于writer和Published通知占位，MainActor本身不能拒绝同步回调重入。
    private var configurationMutationOwner: ConfigurationMutationToken?
    var configurationMutationInProgress: Bool { configurationMutationOwner != nil }
    func beginConfigurationMutation() -> ConfigurationMutationToken? {
        guard configurationMutationOwner == nil else { return nil }
        let token = ConfigurationMutationToken(); configurationMutationOwner = token
        return token
    }
    func endConfigurationMutation(_ token: ConfigurationMutationToken) {
        if configurationMutationOwner == token { configurationMutationOwner = nil }
    }
    func publishConfiguration(_ next: AppConfiguration, mutation: ConfigurationMutationToken) throws {
        guard configurationMutationOwner == mutation else { throw ConfigurationPublicationError.changed }
        configuration = next
    }
    /// 仅用于本会话的暂停/隔离状态；持久化候选必须走设置事务。通知回调不能重入。
    @discardableResult func updateSessionConfiguration(_ update: (inout AppConfiguration) throws -> Void) rethrows -> Bool {
        guard let mutation = beginConfigurationMutation() else { return false }
        defer { endConfigurationMutation(mutation) }
        var next = configuration; try update(&next)
        configuration = next
        return true
    }
    @Published public private(set) var contributionEpoch = UUID()
    @Published public private(set) var catalog: [CommandItem] = []
    @Published public private(set) var clipboardRevision: UInt64 = 0
    public let clipboardPreferences: ClipboardPanelPreferences
    @Published private var clipboardCaptureIssue: ClipboardRejection?
    @Published public private(set) var clipboardPauseNeedsPersistence = false
    public var clipboardCaptureNotice: String {
        if clipboardPauseNeedsPersistence { return L("Clipboard recording is paused for this session because settings could not be saved. The previous recording setting may return after restarting. Save settings again before restarting.") }
        return switch clipboardCaptureIssue {
        case .capacity: L("The last clipboard item was not recorded: history is full. Delete or unpin some items to make room.")
        case .itemTooLarge: L("The last clipboard item was not recorded: it exceeds the 1 MiB text limit.")
        case nil: ""
        }
    }
    @Published public var tasks: [RunningTaskItem] = []
    @Published public var launcherNoticeMessage: LocalizedNotice = .none
    public var launcherNotice: String {
        get { launcherNoticeMessage.rendered() }
        set { launcherNoticeMessage = .verbatim(newValue) }
    }
    @Published public var settingsNoticeMessage: LocalizedNotice = .none
    public var settingsNotice: String {
        get { settingsNoticeMessage.rendered() }
        set { settingsNoticeMessage = .verbatim(newValue) }
    }
    @Published public var workspaceNoticeMessage: LocalizedNotice = .none
    public var workspaceNotice: String {
        get { workspaceNoticeMessage.rendered() }
        set { workspaceNoticeMessage = .verbatim(newValue) }
    }
    @Published public private(set) var applicationIndexNoticeMessage: LocalizedNotice = .none
    public private(set) var applicationIndexNotice: String {
        get { applicationIndexNoticeMessage.rendered() }
        set { applicationIndexNoticeMessage = .verbatim(newValue) }
    }
    @Published public internal(set) var drafts: [UUID: AIDraftDocument] = [:]
    var imageReadOperations: [UUID: Task<Void, Never>] = [:]
    @Published public internal(set) var pendingCommandReviews: [PendingCommandReview] = []
    var activeCommandReviews: [UUID: PendingCommandReview] = [:]
    @Published public internal(set) var isClearingHistory = false
    @Published public internal(set) var isClearingUsage = false
    public var onHistoryRemoved: ((Set<UUID>, Set<UUID>) -> Void)?
    public var onAttemptHistoryChanged: ((Set<UUID>) -> Void)?
    let sessionLimits: SessionRetentionPolicy
    let taskMaterialFence: TaskMaterialFence
    let taskMaterialStore: TaskMaterialStore
    var taskMaterialCaptures: [UUID: TaskMaterialCapture] = [:]
    var taskMaterialPauseNeedsPersistence = false
    var taskMaterialBuffers: [UUID: TaskMaterialBuffer] = [:]
    @Published var taskMaterialHandles: [TaskMaterialKey: TaskMaterialHandle] = [:]
    @Published var taskMaterialRecords: [TaskMaterialListRecord] = []
    @Published var taskMaterialIndexPhase: TaskMaterialIndexPhase = .idle
    @Published var taskMaterialNotice: LocalizedNotice = .none
    @Published var taskMaterialGeneration = UUID()
    @Published var taskMaterialClearing = false
    var taskMaterialIndexRequest = UUID()
    var taskMaterialReadOperations: [UUID: Task<TaskMaterialBuffer, Error>] = [:]
    var taskMaterialSaveOperations: [UUID: Task<TaskMaterialHandle, Error>] = [:]
    var taskMaterialWriteReservations: [UUID: Int] = [:]
    var taskMaterialMutationOperations: [UUID: Task<TaskMaterialMutationReport, Never>] = [:]
    var taskMaterialMaintenanceTask: Task<Void, Never>?
    var taskMaterialPermissionTask: Task<Void, Never>?
    @Published var taskMaterialPermissionChanging = false
    var executionReservations: Set<UUID> = []
    var aiConversationReservations: Set<UUID> = []
    var visibleDraftReferences: [UUID: UUID] = [:]
    var visibleTaskReferences: [UUID: UUID] = [:]
    var draftOrder: [UUID] = []
    var mutatingSession = false
    var historyGeneration: UInt64 = 0
    var usageHistoryGeneration: UInt64 = 0
    let usageRestoreReadFence = UsageRestoreReadFence()
    var usageSummaryGenerations: [UUID: UInt64] = [:]
    var usageSummaryRevisions: [UUID: UInt64] = [:]
    var invalidatedUsageRuns: Set<UUID> = []
    let usageMetadataStore: AIUsageMetadataStore
    var workflowAIUsage: [UUID: WorkflowUsageState] = [:]
    var workflowUsageDependencies: [UUID: [UUID: UInt64]] = [:]
    var lastUsageClearRevision: UInt64 = 0
    @Published var usageAnalysisReport: AIUsageAnalysisReport?
    @Published var usageAnalysisLoading = false
    @Published var usageAnalysisRefreshToken = UUID()
    var usageAnalysisRequestID = UUID()
    var receiptMaintenanceTask: Task<Void, Never>?
    public var onDismiss: ((Bool) -> Void)?
    public var onOpenSettings: ((SettingsPane?) -> Void)?
    public var onOpenShortcutSettings: ((CommandItem) -> Void)?
    public var onOpenWorkspace: ((WorkspaceRoute) -> Void)?
    public var onPrepareCommand: ((CommandPreparationRequest) -> Bool)?
    public var onOpenClipboard: (() -> Void)?
    public var onPrepareAttempt: ((UUID) -> Void)?
    public var onDesktopAction: ((CommandItem, ExecutionCaller) -> Void)?
    public var onDesktopActionFinished: ((UUID) -> Void)?
    public var onAIAction: ((AIDraftDocument, ExecutionCaller) -> Void)?
    public var onCaptureRequested: (() -> Void)?
    public var onReviewCommand: ((SavedCommand) -> Void)?
    public var onRequestCommandReview: ((UUID) -> Bool)?
    public var onLanguageChanged: (() -> Void)?
    public var onAppearanceChanged: (() -> Void)?
    /// 同步提交候选注册；失败必须保留旧方案，已保存方案恢复失败必须停用全部并报告状态。
    public var onShortcutConfigurationChanged: ((AppConfiguration) throws -> Void)?
    public var onShortcutRecordingChanged: ((Bool) -> Void)?
    public func reportShortcutRegistrationFailure() {
        shortcutsUnavailable = true
        let message = noticeKey("Shortcut could not be registered. It may be used by macOS or another application.")
        settingsNoticeMessage = message; launcherNoticeMessage = message
    }
    public let desktop: DesktopService
    let windowLayouts = WindowLayoutController()
    let windowCommands = WindowCommandController()
    let applicationControl: ApplicationControlService
    let workspaceApplications: DesktopApplicationPreparationService
    lazy var desktopWorkspaceRunner = DesktopWorkspaceRunner(desktop: desktop, applications: workspaceApplications, layouts: windowLayouts)
    var desktopWorkspaceGroups: [UUID: (definitionID: UUID, group: DesktopOperationGroup)] = [:]
    var legacyApplicationActions: LegacyApplicationActionSnapshot?
    var applicationActionsEpoch = UUID()
    public var applicationActions: [SavedApplicationAction] { configuration.savedApplicationActions ?? legacyApplicationActions?.actions ?? [] }
    @Published public internal(set) var applicationActionsWritable = false { didSet { configurationExportGeneration = UUID() } }
    let desktopWorkspaceStore: DesktopWorkspaceStore?
    @Published public internal(set) var desktopWorkspaces: [SavedDesktopWorkspace] = [] { didSet { configurationExportGeneration = UUID() } }
    @Published public internal(set) var desktopWorkspacesWritable = false { didSet { configurationExportGeneration = UUID() } }
    var desktopLeases: [UUID: DesktopOperationLease] = [:]
    public var target: TargetSnapshot?
    public let clipboardStore: ClipboardStore
    let monitor: ClipboardMonitor
    let processRunner = ProcessRunner()
    let terminalHandoff: TerminalHandoffAdapter
    let invocationStore: InvocationStore
    let aiInvocationStore: InvocationStore
    let agentToolStore: InvocationStore
    let scheduleLedger: ScheduleLedger
    @Published public internal(set) var schedules: [ScheduleSnapshot] = []
    @Published public internal(set) var scheduleBusy = false
    var scheduleMutationOwner: UUID?
    var scheduleTimer: Task<Void,Never>?
    var scheduleSuspended: Set<UUID> = []
    var scheduledRuns: [UUID:UUID] = [:]
    let activityLedger: ActivityLedger
    @Published public internal(set) var activityReport: ActivityReport?
    @Published public internal(set) var activityChanging = false
    var activityGeneration: UInt64 = 0
    var activityIsClearing = false
    var taskActivity: [UUID: (String, ActivityCategory)] = [:]
    @Published public internal(set) var workflowCheckpoints: [UUID: WorkflowCheckpoint] = [:]
    @Published public internal(set) var workflowRuns: [UUID: WorkflowRunRecord] = [:]
    @Published public internal(set) var restoredWorkflowSteps: [UUID: [WorkflowRecordedStep]] = [:]
    @Published public internal(set) var pendingWorkflowInputs: [PendingWorkflowInput] = []
    var workflowInputContinuations: [UUID: CheckedContinuation<String?, Never>] = [:]
    @Published public internal(set) var mcpCatalogs: [UUID: MCPToolCatalog] = [:] { didSet { mcpCatalogEpoch = UUID() } }
    var mcpCatalogEpoch = UUID()
    @Published public internal(set) var mcpResources: [UUID: MCPResourceCatalog] = [:]
    @Published public internal(set) var mcpPrompts: [UUID: MCPPromptCatalog] = [:]
    @Published public internal(set) var mcpBusy = false
    @Published public internal(set) var mcpSettingsChanging = false
    var mcpSettingsOwner: UUID?
    var configurationOperations: [UUID: ConfigurationOperation] = [:]
    @Published var modelInventoryEpoch = UUID()
    @Published var savedServiceModels: [AIModelID] = []
    var modelInventoryOperationIDs: Set<UUID> = []
    var modelInventoryWorkingBytes = 0
    @Published public internal(set) var mcpCapabilities: [UUID: Set<String>] = [:]
    var mcpSessionDisabled: Set<UUID> = []
    var mcpClients: [UUID: MCPHTTPClient] = [:]
    var mcpRunClients: [UUID: [MCPHTTPClient]] = [:]
    var mcpRunScopes: [UUID: Set<UUID>] = [:]
    var mcpGeneration = UUID()
    var mcpConnectionTask: Task<Void,Never>?
    var timedOutTaskIDs: Set<UUID> = []
    var pausedAgentIDs: Set<UUID> = []
    var agentRunDefinitions: [UUID: AgentDefinition] = [:]
    @Published public internal(set) var pendingApprovals: [AgentToolApproval] = []
    var approvalContinuations: [UUID: CheckedContinuation<Bool, Never>] = [:]
    let directory: URL
    let configurationDirectoryIdentity: PrivateDirectoryIdentity?
    var inputCommitAllowed: @MainActor () -> Bool = { KDTextInputState.permitsCurrentAction }
    var taskHandles: [UUID: Task<Void, Never>] = [:]
    var ownerReleaseTasks: [UUID: Task<Void, Never>] = [:]
    var aiTaskIDs: Set<UUID> = []
    var cancelledTaskIDs: Set<UUID> = []
    var resultTargets: [UUID: TargetSnapshot] = [:]
    var proposalRequests: [UUID: UUID] = [:]
    private var windowGeneration = UUID()
    private var launcherReplyGeneration = UUID()
    private var applicationItems: [CommandItem] = []
    public let allowContextCapture: Bool
    public let desktopReviewScope: (any DesktopReviewRuntimeScope)?
    let clipboardWriter: @MainActor (String) throws -> Void
    let clipboardSelectionWriter: @MainActor (String) throws -> Void
    let clipboardChangeCount: @MainActor () -> Int
    private let clipboardReader: @MainActor () -> String?
    private let applicationLauncher: @MainActor (CommandItem) async throws -> PreparedApplicationLaunch
    let credentialReader: @MainActor (String) throws -> String?
    let credentialWriter: @MainActor (String, String) throws -> Void
    let configurationWriter: @MainActor (Data, URL) throws -> Void
    private let languageApplier: @MainActor (String) -> Void
    // 剪贴板是全局资源；不同草稿的迟到结果也不能覆盖较新的复制请求。
    var latestAutoCopyRunID: UUID?
    var contextSessions: [UUID: WeakTextContextSession] = [:]
    let contributions: WorkbenchContributionRuntime
    var contributionActionTasks: [UUID:Task<Void,Never>] = [:]
    var fileRevealer: @MainActor ([URL])->Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }

    public convenience init(dataDirectory: URL? = nil, allowContextCapture: Bool = true,
                desktopReviewScope: (any DesktopReviewRuntimeScope)? = nil,
                clipboardWriter: (@MainActor (String) throws -> Void)? = nil,
                clipboardSelectionWriter: (@MainActor (String) throws -> Void)? = nil,
                clipboardChangeCount: @escaping @MainActor () -> Int = { NSPasteboard.general.changeCount },
                clipboardReader: @escaping @MainActor () -> String? = { ClipboardMonitor.explicitTextInput() },
                credentialReader: @escaping @MainActor (String) throws -> String? = { try CredentialStore.load(account: $0) },
                credentialWriter: @escaping @MainActor (String, String) throws -> Void = { try CredentialStore.save($0, account: $1) },
                configurationWriter: @escaping @MainActor (Data, URL) throws -> Void = { try PrivateFiles.write($0, to: $1) },
                desktopWorkspaceFaultHook: @escaping @MainActor (DesktopWorkspaceStoreFaultStage) throws -> Void = { _ in },
                terminalHandoff: TerminalHandoffAdapter = TerminalHandoffAdapter(),
                applicationCatalog: ApplicationCatalog? = nil,
                applicationLauncher: (@MainActor (CommandItem) async throws -> PreparedApplicationLaunch)? = nil,
                sessionLimits: SessionRetentionPolicy = SessionRetentionPolicy(),
                clipboardCaptureSource: (any ClipboardCaptureSource)? = nil,
                invocationPersistenceFault: @escaping @Sendable (String, InvocationPersistencePoint) -> Int32? = { _, _ in nil },
                taskMaterialPersistenceFault: @escaping @Sendable (TaskMaterialWriteRole, TaskMaterialPersistencePoint, String) -> Int32? = { _, _, _ in nil },
                taskMaterialReadObserver: @escaping @Sendable (TaskMaterialReadKind, Int) -> Void = { _, _ in },
                languageApplier: @escaping @MainActor (String) -> Void = { KDLocalizer.setLanguage($0) }) throws {
        try self.init(dataDirectory: dataDirectory, allowContextCapture: allowContextCapture, desktopReviewScope: desktopReviewScope,
            clipboardWriter: clipboardWriter, clipboardSelectionWriter: clipboardSelectionWriter, clipboardChangeCount: clipboardChangeCount,
            clipboardReader: clipboardReader, credentialReader: credentialReader, credentialWriter: credentialWriter, configurationWriter: configurationWriter,
            desktopWorkspaceFaultHook: desktopWorkspaceFaultHook, terminalHandoff: terminalHandoff, applicationCatalog: applicationCatalog,
            applicationLauncher: applicationLauncher, sessionLimits: sessionLimits, clipboardCaptureSource: clipboardCaptureSource,
            invocationPersistenceFault: invocationPersistenceFault, taskMaterialPersistenceFault: taskMaterialPersistenceFault,
            taskMaterialReadObserver: taskMaterialReadObserver, usageStorage: .init(), languageApplier: languageApplier)
    }

    init(dataDirectory: URL? = nil, allowContextCapture: Bool = true,
                desktopReviewScope: (any DesktopReviewRuntimeScope)? = nil,
                clipboardWriter: (@MainActor (String) throws -> Void)? = nil,
                clipboardSelectionWriter: (@MainActor (String) throws -> Void)? = nil,
                clipboardChangeCount: @escaping @MainActor () -> Int = { NSPasteboard.general.changeCount },
                clipboardReader: @escaping @MainActor () -> String? = { ClipboardMonitor.explicitTextInput() },
                credentialReader: @escaping @MainActor (String) throws -> String? = { try CredentialStore.load(account: $0) },
                credentialWriter: @escaping @MainActor (String, String) throws -> Void = { try CredentialStore.save($0, account: $1) },
                configurationWriter: @escaping @MainActor (Data, URL) throws -> Void = { try PrivateFiles.write($0, to: $1) },
                desktopWorkspaceFaultHook: @escaping @MainActor (DesktopWorkspaceStoreFaultStage) throws -> Void = { _ in },
                terminalHandoff: TerminalHandoffAdapter = TerminalHandoffAdapter(),
                applicationCatalog: ApplicationCatalog? = nil,
                applicationLauncher: (@MainActor (CommandItem) async throws -> PreparedApplicationLaunch)? = nil,
                sessionLimits: SessionRetentionPolicy = SessionRetentionPolicy(),
                clipboardCaptureSource: (any ClipboardCaptureSource)? = nil,
                invocationPersistenceFault: @escaping @Sendable (String, InvocationPersistencePoint) -> Int32? = { _, _ in nil },
                taskMaterialPersistenceFault: @escaping @Sendable (TaskMaterialWriteRole, TaskMaterialPersistencePoint, String) -> Int32? = { _, _, _ in nil },
                taskMaterialReadObserver: @escaping @Sendable (TaskMaterialReadKind, Int) -> Void = { _, _ in },
                usageStorage: AIUsageStorageDependencies,
                languageApplier: @escaping @MainActor (String) -> Void = { KDLocalizer.setLanguage($0) }) throws {
        let reviewConfiguration: AppConfiguration?
        if let scope = desktopReviewScope {
            guard !allowContextCapture, dataDirectory == scope.dataDirectory, scope.isCurrent else { throw DesktopReviewError.invalidScope }
            reviewConfiguration = try DesktopReviewConfigurationCodec.load(scope.initialConfigurationData)
            clipboardPreferences = try ClipboardPanelPreferences.desktopReview(directory: scope.dataDirectory)
        } else {
            reviewConfiguration = nil; clipboardPreferences = ClipboardPanelPreferences()
        }
        self.desktopReviewScope = desktopReviewScope
        let isReview = desktopReviewScope != nil
        contributions = try WorkbenchContributionRuntime()
        self.sessionLimits = sessionLimits
        let desktop = DesktopService(applicationCatalog: isReview ? ApplicationCatalog(roots: []) : (applicationCatalog ?? ApplicationCatalog()))
        self.desktop = desktop
        applicationControl = ApplicationControlService(catalog: desktop.applicationCatalog)
        workspaceApplications = DesktopApplicationPreparationService(catalog: desktop.applicationCatalog)
        if isReview { self.applicationLauncher = { _ in throw DesktopReviewError.unavailable } }
        else { self.applicationLauncher = applicationLauncher ?? { try await desktop.launchApplication($0) } }
        self.allowContextCapture = allowContextCapture
        if isReview {
            self.clipboardWriter = { _ in throw DesktopReviewError.unavailable }
            self.clipboardReader = { nil }
            self.credentialReader = { _ in throw DesktopReviewError.unavailable }
            self.credentialWriter = { _, _ in throw DesktopReviewError.unavailable }
            self.configurationWriter = { _, _ in throw DesktopReviewError.unavailable }
        } else {
            self.clipboardWriter = clipboardWriter ?? { try ClipboardMonitor.copy($0) }
            self.clipboardReader = clipboardReader
            self.credentialReader = credentialReader
            self.credentialWriter = credentialWriter
            self.configurationWriter = configurationWriter
        }
        // 既有注入仍覆盖所有复制，避免测试或隔离宿主意外触及真实剪贴板。
        self.clipboardSelectionWriter = clipboardSelectionWriter ?? (isReview ? nil : clipboardWriter) ?? { try ClipboardMonitor.copyHistory($0) }
        self.clipboardChangeCount = clipboardChangeCount
        self.languageApplier = languageApplier
        self.terminalHandoff = terminalHandoff
        if let scope = desktopReviewScope { directory = scope.dataDirectory }
        else { directory = try dataDirectory ?? PrivateFiles.applicationDirectory() }
        let auxiliary = desktopReviewScope?.sessionDirectory ?? directory
        if !isReview {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
        configurationDirectoryIdentity = isReview ? nil : try PrivateDirectoryIdentity(directory: directory)
        let url = directory.appendingPathComponent("configuration.json")
        var statisticsEnabled = false
        let bootstrapConfiguration: AppConfiguration
        if let reviewConfiguration { bootstrapConfiguration = reviewConfiguration }
        else if FileManager.default.fileExists(atPath: url.path) {
            let decoded = try JSONDecoder().decode(AppConfiguration.self, from: Data(contentsOf: url))
            guard decoded.schemaVersion == AppConfiguration.currentSchemaVersion else { throw CocoaError(.coderReadCorrupt) }
            bootstrapConfiguration = decoded
            statisticsEnabled = decoded.activityEnabled
        } else {
            var c = AppConfiguration()
            c.aiActions = AppConfiguration.builtins
            c.savedApplicationActions = nil
            bootstrapConfiguration = c
        }
        configuration = bootstrapConfiguration
        agentProfileRevisions = .init(profiles: bootstrapConfiguration.agents)
        commandDefinitionRevisions = .init(commands: bootstrapConfiguration.savedCommands)
        if isReview { desktopWorkspaceStore = nil }
        else {
            if bootstrapConfiguration.savedApplicationActions == nil {
                let snapshot = try? LegacyApplicationActionSnapshot(directory: directory)
                legacyApplicationActions = snapshot; applicationActionsWritable = snapshot?.actions != nil
            } else { applicationActionsWritable = true }
            do {
                let workspaces = try DesktopWorkspaceStore(directory: directory, faultHook: desktopWorkspaceFaultHook)
                desktopWorkspaceStore = workspaces; desktopWorkspaces = workspaces.workspaces; desktopWorkspacesWritable = workspaces.writable
            } catch { desktopWorkspaceStore = nil }
        }
        let materialFence = TaskMaterialFence(); taskMaterialFence = materialFence
        taskMaterialGeneration = materialFence.current.generation
        taskMaterialStore = try TaskMaterialStore(directory: auxiliary.appendingPathComponent("task-materials"), fence: materialFence,
            fault: taskMaterialPersistenceFault, observeRead: taskMaterialReadObserver)
        let clipboardLifetime = try desktopReviewScope?.prepareClipboardStorage()
        clipboardStore = try ClipboardStore(url: directory.appendingPathComponent("clipboard.sqlite"), storageLifetime: clipboardLifetime)
        monitor = ClipboardMonitor(store: clipboardStore, source: isReview ? DisabledClipboardCaptureSource() : clipboardCaptureSource)
        invocationStore = try InvocationStore(directory: auxiliary.appendingPathComponent("invocations"), persistenceFault: { invocationPersistenceFault("cli", $0) })
        aiInvocationStore = try InvocationStore(directory: auxiliary.appendingPathComponent("ai-invocations"), persistenceFault: { invocationPersistenceFault("ai", $0) })
        usageMetadataStore = usageStorage.makeStore(directory: auxiliary.appendingPathComponent("usage"), budgetStore: aiInvocationStore)
        agentToolStore = try InvocationStore(directory: auxiliary.appendingPathComponent("agent-tool-invocations"), persistenceFault: { invocationPersistenceFault("tools", $0) })
        let scheduler = isReview
            ? try ScheduleLedger(persistence: .init(load: { nil }, save: { _ in throw ScheduleError.invalidStorage }), now: Date())
            : try ScheduleLedger(directory:directory.appendingPathComponent("schedules"),now:Date())
        scheduleLedger = scheduler; _schedules = Published(initialValue:scheduler.initialSnapshots)
        do {
            activityLedger = isReview
                ? try ActivityLedger(persistence: .init(load: { nil }, save: { _ in throw ActivityError.invalidStorage }))
                : try ActivityLedger(directory:directory.appendingPathComponent("activity"),enabled:statisticsEnabled)
        }
        catch {
            activityLedger = try ActivityLedger(persistence:.init(load:{nil},save:{_ in throw ActivityError.invalidStorage}))
            configuration.activityEnabled = false
        }
        languageApplier(configuration.language)
        if !isReview { applyTaskMaterialPermission() }
        monitor.enabled = allowContextCapture && configuration.clipboardEnabled
        monitor.excludedApplications = Set(configuration.clipboardExclusions)
        monitor.onChange = { [weak self] in self?.refreshClipboard() }
        monitor.onFailure = { [weak self] in self?.workspaceNoticeMessage = noticeKey("Clipboard storage failed") }
        monitor.onCaptureIssue = { [weak self] in self?.clipboardCaptureIssue = $0 }
        if isReview { rebuildCatalog(); return }
        monitor.start()
        desktop.applicationCatalog.onChange = { [weak self] items in
            guard let self, !self.isShuttingDown else { return }
            self.applicationItems = items; self.applicationIndexNoticeMessage = .none; self.rebuildCatalog()
        }
        desktop.applicationCatalog.onFailure = { [weak self] in self?.applicationIndexNoticeMessage = noticeKey("The application list may be out of date. Refresh it and try again.") }
        rebuildCatalog() // 首帧先提供内置能力，不等待磁盘索引或回执恢复。
        desktop.applicationCatalog.start(observing: false)
        let restoreGeneration = historyGeneration
        Task { [weak self] in
            guard let self else { return }
            await usageMetadataStore.setReportHandler { [weak self] report in
                await usageStorage.beforeReport(report)
                await self?.handleUsageMaintenance(report)
            }
            guard !isShuttingDown else { return }
            await usageMetadataStore.start()
            let usageRead = captureUsageRestoreRead()
            let cli = await invocationStore.list()
            guard !isShuttingDown, historyGeneration == restoreGeneration else { return }
            let ai = await aiInvocationStore.list()
            guard !isShuttingDown, historyGeneration == restoreGeneration else { return }
            restoreHistorySnapshot(cli: cli, ai: ai, generation: restoreGeneration, usageRead: usageRead)
            await invocationStore.acknowledgeRecovery(); await aiInvocationStore.acknowledgeRecovery()
            await agentToolStore.acknowledgeRecovery()
            await maintainTaskHistory()
            guard !isShuttingDown else { return }
            guard !isShuttingDown else { return }; rebuildCatalog()
        }
        startSchedules()
        scheduleTaskMaterialMaintenance()
        startReceiptMaintenance() // 恢复快照过时不能取消每日保留维护。
    }
    public func shutdown() {
        isShuttingDown = true; monitor.stop(); desktop.applicationCatalog.stop()
        for draft in drafts.values { draft.imageInput.discard() }
        for task in imageReadOperations.values { task.cancel() }
        revokeTaskMaterialCaptures(disabling: true)
        clearTextContextInputs()
        cancelDesktopWorkspaceRuns(); workspaceApplications.close()
        windowLayouts.close()
        windowCommands.close()
        for lease in desktopLeases.values { lease.revoke() }
        scheduleTimer?.cancel()
        mcpConnectionTask?.cancel()
        for operation in configurationOperations.values { operation.cancel() }
        receiptMaintenanceTask?.cancel(); receiptMaintenanceTask = nil
        let usage = usageMetadataStore; Task { await usage.stop() }
        // 退出围栏与现有工作的取消同步生效，不能等异步终止回调开始后才取消网络。
        for id in Array(taskHandles.keys) { cancelTask(id) }
        for task in contributionActionTasks.values { task.cancel() }
    }
    public func shutdownAndWait() async {
        shutdown(); let handles = taskHandles
        for task in Array(imageReadOperations.values) { await task.value }
        let configurationHandles = Array(configurationOperations.values)
        for handle in handles.values { await handle.value }
        let contributionHandles = Array(contributionActionTasks.values)
        for handle in contributionHandles { await handle.value }
        await scheduleTimer?.value
        await mcpConnectionTask?.value
        for operation in configurationHandles { await operation.wait() }
        let clients = Array(mcpClients.values) + mcpRunClients.values.flatMap{$0}
        for client in clients { await client.invalidate() }
        mcpClients.removeAll(); mcpRunClients.removeAll(); mcpRunScopes.removeAll()
        for release in Array(ownerReleaseTasks.values) { await release.value }
        await usageMetadataStore.close()
        let materialReads = Array(taskMaterialReadOperations.values), materialWrites = Array(taskMaterialSaveOperations.values)
        for operation in materialReads { _ = try? await operation.value }
        for operation in materialWrites { _ = try? await operation.value }
        for operation in Array(taskMaterialMutationOperations.values) { _ = await operation.value }
        await taskMaterialPermissionTask?.value
        await taskMaterialMaintenanceTask?.value
        await taskMaterialStore.shutdown()
    }
    public func startApplicationUpdates() { guard !isDesktopReview, !isShuttingDown else { return }; desktop.applicationCatalog.start() }
    public func refreshApplications() { guard !isDesktopReview, !isShuttingDown else { return }; desktop.applicationCatalog.refresh() }
    public func invalidateLauncherReplies() { launcherReplyGeneration = UUID() }
    public func prepareLauncher(target: TargetSnapshot?) { guard !isDesktopReview else { return }; invalidateLauncherReplies(); self.target = target; desktop.applicationCatalog.refreshIfStale(); refreshWindows() }
    public func refreshWindows() {
        guard allowContextCapture else { rebuildCatalog(); return }
        windowGeneration = UUID(); let current = windowGeneration
        Task { [weak self] in
            guard let self else { return }
            let windows = await desktop.windows()
            guard windowGeneration == current else { return }
            rebuildCatalog(windows: windows)
        }
    }
    private func commandItems() -> [CommandItem] {
        if isDesktopReview { return [CommandItem(id: "utility.clipboard", title: L("Clipboard history"), kind: .utility, payload: "clipboard")] }
        let saved = contributionItems()
        let ai: [CommandItem] = configuration.aiActions.compactMap { action in
            guard let revision = objectFingerprint(action) else { return nil }
            return CommandItem(id:"ai."+action.id.uuidString,title:action.displayName,subtitle:L("AI action"),kind:.ai,payload:action.id.uuidString,objectRevision:revision)
        }
        let builtins = [("clipboard", L("Clipboard history")), ("tasks", L("Running tasks")), ("commands", L("Saved commands")), ("ai", L("AI workspace")), ("agent", L("Agent workspace")), ("settings", L("Settings"))].map { CommandItem(id: "utility." + $0.0, title: $0.1, kind: .utility, payload: $0.0) }
        let layouts = WindowLayout.allCases.map { layout in
            CommandItem(id: "utility.window-layout." + layout.rawValue, title: L(layout.titleKey), subtitle: L("Original window"), keywords: ["window", "layout", "窗口", "布局"], kind: .utility, payload: "window-layout." + layout.rawValue)
        }
        let windowActions = WindowCommand.allCases.map { CommandItem(id: "utility.window-command." + $0.rawValue, title: L($0.titleKey), subtitle: L("Original application"), keywords: ["window", "窗口"], kind: .utility, payload: "window-command." + $0.rawValue) }
        let appActions = applicationActions.map { CommandItem(id: "application-action." + $0.id.uuidString, title: $0.name, subtitle: L($0.behavior.titleKey), keywords: ["application", "应用"], kind: .utility, payload: "application-action." + $0.id.uuidString, objectRevision: fingerprint($0.applicationID + "|" + $0.behavior.rawValue + "|" + $0.name)) }
        let additional = [("activity",L("Usage insights")),("workflows",L("Workflows")),("tools",L("Tools")),("capture",L("Capture a region")),("desktop-workspaces",L("Manage desktop workspaces"))].map { CommandItem(id:"utility."+$0.0,title:$0.1,kind:.utility,payload:$0.0) }
        let workflows: [CommandItem] = configuration.workflows.compactMap { value in
            guard let revision = objectFingerprint(value) else { return nil }; return CommandItem(id:"workflow."+value.id.uuidString,title:value.name,subtitle:L("Workflow"),kind:.utility,payload:"workflow."+value.id.uuidString,objectRevision:revision)
        }
        let snippets: [CommandItem] = configuration.snippets.compactMap { value in
            guard let revision = objectFingerprint(value) else { return nil }; return CommandItem(id:"snippet."+value.id.uuidString,title:value.name,subtitle:L("Snippet"),kind:.utility,payload:"snippet."+value.id.uuidString,objectRevision:revision)
        }
        let web: [CommandItem] = configuration.webActions.compactMap { value in
            guard let revision = objectFingerprint(value) else { return nil }; return CommandItem(id:"web."+value.id.uuidString,title:value.name,subtitle:L("URL action"),kind:.utility,payload:"web."+value.id.uuidString,objectRevision:revision)
        }
        let collections: [CommandItem] = configuration.collections.compactMap { value in
            guard let revision = objectFingerprint(value) else { return nil }; return CommandItem(id:"collection."+value.id.uuidString,title:value.name,subtitle:L("Command collection"),kind:.utility,payload:"collection."+value.id.uuidString,objectRevision:revision)
        }
        return saved + ai + builtins + layouts + windowActions + appActions + additional + workflows + snippets + web + collections + desktopWorkspaces.map(desktopWorkspaceItem)
    }
    func rebuildCatalog(windows: [CommandItem]? = nil) {
        let next = isDesktopReview ? commandItems()
            : applicationItems + (windows ?? catalog.filter { $0.kind == .window }) + commandItems()
        if catalog != next { catalog = next }
    }
    public func execute(_ item: CommandItem, caller: ExecutionCaller = .user) {
        guard !isShuttingDown else { launcherNoticeMessage = noticeKey("KeyDock is quitting. No new action was started."); return }
        if isDesktopReview {
            guard desktopReviewAvailable, item.id == "utility.clipboard", item.kind == .utility,
                  item.payload == "clipboard", item.contribution == nil, caller == .user || caller == .shortcut else { desktopReviewUnavailable(); return }
            onOpenClipboard?(); return
        }
        if isSavedToolShortcut(item.id) || item.id.hasPrefix("workflow."), !isCurrentCommandItem(item) {
            workspaceNoticeMessage = noticeKey("This saved tool changed or is no longer available. Choose it again.")
            launcherNoticeMessage = workspaceNoticeMessage
            return
        }
        if executeContributionItem(item,caller:caller) { return }
        if isDesktopItem(item) { onDesktopAction?(item, caller); return }
        let previousWorkspaceRuns = desktopWorkspaceGroups.keys.compactMap { taskHandles[$0] }
        cancelDesktopWorkspaceRuns()
        invalidateLauncherReplies()
        var next = configuration; next.preferences.recent[item.id] = Date(); _ = commitSettingsConfiguration(next)
        switch item.kind {
        case .application:
            do { try authorizeHostItem(item, caller: caller) } catch { showError(error); return }
            let replyGeneration = launcherReplyGeneration, actionStarted = Date()
            Task {
                do {
                    for handle in previousWorkspaceRuns { await handle.value }
                    guard !isShuttingDown, launcherReplyGeneration == replyGeneration else { return }
                    let launch = try await applicationLauncher(item)
                    guard !isShuttingDown, launcherReplyGeneration == replyGeneration else { return }
                    guard launch.activate() else {
                        recordDirectActivity(commandID:item.id,category:.application,outcome:.failed,startedAt:actionStarted)
                        launcherNoticeMessage = noticeKey("The application opened, but macOS could not bring it to the front.")
                        return
                    }
                    recordDirectActivity(commandID:item.id,category:.application,outcome:.succeeded,startedAt:actionStarted)
                    onDismiss?(false)
                }
                catch {
                    guard !isShuttingDown else { return }
                    recordDirectActivity(commandID:item.id,category:.application,outcome:.failed,startedAt:actionStarted)
                    refreshApplications()
                    guard launcherReplyGeneration == replyGeneration else { return }
                    launcherNoticeMessage = noticeKey("Application could not be opened. It may have moved or changed; refreshing the list.")
                }
            }
        case .window:
            do { try authorizeHostItem(item, caller: caller); try desktop.activateWindow(item.payload); recordDirectActivity(commandID:item.id,category:.window,outcome:.succeeded); onDismiss?(false) } catch { showError(error) }
        case .command:
            contributionUnavailable()
        case .ai:
            guard let action = configuration.aiActions.first(where: { $0.id.uuidString == item.payload }) else { return }
            do { try authorizeHostItem(item, caller: caller) } catch { showError(error); return }
            let draft = createDraft(actionID: action.id, target: target, caller: caller)
            guard ownsDraft(draft) else { return }
            onAIAction?(draft, caller)
        case .utility:
            do { try authorizeHostItem(item, caller: caller) } catch { showError(error); return }
            if item.payload.hasPrefix("web."), let id = UUID(uuidString:String(item.payload.dropFirst(4))), let action = configuration.webActions.first(where:{$0.id == id}) { if action.requiresQuery { onOpenWorkspace?(.web(id)) } else { openWebAction(id,caller:caller) }; return }
            if item.payload.hasPrefix("collection."),let id = UUID(uuidString:String(item.payload.dropFirst(11))) { onOpenWorkspace?(.collection(id)); return }
            if item.payload.hasPrefix("snippet."), let id = UUID(uuidString:String(item.payload.dropFirst(8))) { copySnippet(id,caller:caller); onDismiss?(true); return }
            if item.payload.hasPrefix("workflow.") {
                if let id = UUID(uuidString:String(item.payload.dropFirst("workflow.".count))) { launchSavedWorkflow(id) }
                return
            }
            switch item.payload {
            case "activity": onOpenWorkspace?(.activity)
            case "workflows": onOpenWorkspace?(.workflows)
            case "tools": onOpenWorkspace?(.tools)
            case "capture": onCaptureRequested?()
            case "settings": onOpenSettings?(nil)
            case "desktop-workspaces": onOpenSettings?(.desktopWorkspaces)
            case "commands": onOpenSettings?(.commands)
            case "clipboard": onOpenClipboard?()
            case "agent": onOpenWorkspace?(.agent)
            case "ai": let draft = createDraft(); if ownsDraft(draft) { onOpenWorkspace?(.ai(draft.id)) }
            default: onOpenWorkspace?(.tasks(nil))
            }
        case .clipboard: break
        }
    }
    @discardableResult public func toggleFavorite(_ item: CommandItem) -> Bool {
        guard !isDesktopReview else { desktopReviewUnavailable(); return false }
        var next = configuration
        if next.preferences.favorites.contains(item.id) { next.preferences.favorites.remove(item.id) } else { next.preferences.favorites.insert(item.id) }
        let saved = commitSettingsConfiguration(next)
        launcherNoticeMessage = saved ? .none : settingsNoticeMessage
        return saved
    }
    @discardableResult public func setAlias(_ alias: String, for id: String) -> Bool {
        var next = configuration
        next.preferences.aliases[id] = alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : alias
        return commitSettingsConfiguration(next)
    }
    public func save() {
        guard !isDesktopReview else { desktopReviewUnavailable(); return }
        _ = commitSettingsConfiguration(configuration)
    }
    func applyConfigurationEffects() {
        if isDesktopReview { monitor.enabled = false; languageApplier(configuration.language); rebuildCatalog(); return }
        if configuration.savedApplicationActions != nil { legacyApplicationActions = nil; applicationActionsWritable = true }
        applyTaskMaterialPermission()
        monitor.excludedApplications = Set(configuration.clipboardExclusions)
        monitor.enabled = !isShuttingDown && allowContextCapture && configuration.clipboardEnabled
        clipboardPauseNeedsPersistence = false
        languageApplier(configuration.language); rebuildCatalog()
    }
    @discardableResult public func setClipboardRecording(_ enabled: Bool) -> Bool {
        guard allowContextCapture, !isShuttingDown, let mutation = beginConfigurationMutation() else { return false }
        defer { endConfigurationMutation(mutation) }
        var next = configuration; next.clipboardEnabled = enabled
        if !enabled { monitor.enabled = false; configuration.clipboardEnabled = false }
        guard commitSettingsConfigurationOwned(next, mutation: mutation) else {
            monitor.enabled = false; configuration.clipboardEnabled = false; clipboardPauseNeedsPersistence = true
            return false
        }
        return true
    }
    @discardableResult public func saveClipboardExclusions(_ applications: [String]) -> Bool {
        guard !isDesktopReview, !isShuttingDown, let mutation = beginConfigurationMutation() else { return false }
        defer { endConfigurationMutation(mutation) }
        monitor.enabled = false
        var next = configuration; next.clipboardExclusions = applications
        guard commitSettingsConfigurationOwned(next, mutation: mutation) else {
            configuration.clipboardEnabled = false; clipboardPauseNeedsPersistence = true
            return false
        }
        return true
    }
    @discardableResult public func setLanguage(_ language: String) -> Bool {
        guard ["system", "en", "zh-Hans"].contains(language) else { return false }
        var next = configuration; next.language = language
        guard commitSettingsConfiguration(next) else { return false }
        onLanguageChanged?(); return true
    }
    @discardableResult public func setAppearance(_ appearance: String) -> Bool {
        guard ["system", "light", "dark"].contains(appearance) else { return false }
        var next = configuration; next.appearance = appearance
        guard commitSettingsConfiguration(next) else { return false }
        onAppearanceChanged?(); return true
    }
    /// 各窗口按自己的查询重读；不把整库正文发布到 MainActor。
    public func refreshClipboard() { clipboardRevision &+= 1 }
    public func requestAccessibility() { guard allowContextCapture || desktopReviewAvailable else { settingsNoticeMessage = noticeKey("Context capture is disabled in isolated smoke mode"); return }; desktop.requestAccessibility() }
    public func saveAPIConfiguration(endpoint: String, modelName: String, localHTTP: Bool, tokenParameter: String, apiKey: String, modelSettings: AIModelSettings? = nil, imageSettings: AIImageSettings? = nil) -> Bool {
        guard let mutation = beginConfigurationMutation() else { return false }
        defer { endConfigurationMutation(mutation) }
        invalidateModelInventories()
        guard !isDesktopReview else { desktopReviewUnavailable(); return false }
        guard allowContextCapture || apiKey.isEmpty else {
            settingsNoticeMessage = noticeKey("API keys cannot be stored in this isolated preview. Use a regular build to save a key.")
            return false
        }
        do {
            guard let url = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw AIProviderError.invalidConfiguration }
            try AIProviderConfiguration(endpoint: url, model: modelName.isEmpty && modelSettings != nil ? "unconfigured-default" : modelName, allowsLocalHTTP: localHTTP).validate()
            var next = configuration
            next.endpoint = url.absoluteString; next.model = modelName; next.localHTTP = localHTTP; next.tokenLimitParameter = tokenParameter
            if let modelSettings { try modelSettings.validate(); next.aiModelSettings = modelSettings }
            if let imageSettings { try imageSettings.validate(); next.aiImageSettings = imageSettings }
            next = try preparedApplicationActionConfiguration(preparedAIConfiguration(next))
            try persistAPIConfiguration(next, apiKey: apiKey)
            try publishConfiguration(next, mutation: mutation); applyConfigurationEffects(); settingsNoticeMessage = noticeKey("API configuration saved"); return true
        } catch AIProviderError.invalidConfiguration { settingsNoticeMessage = noticeKey("Configure a valid API endpoint and model in Settings") }
        catch APIConfigurationPersistenceError.rollbackIncomplete { settingsNoticeMessage = noticeKey("API configuration could not be saved and rollback was incomplete. Check the saved endpoint and API key before retrying.") }
        catch { settingsNoticeMessage = noticeKey("API configuration could not be saved; active settings were preserved") }
        return false
    }
    public func credentialExists() -> Bool { guard allowContextCapture else { return false }; return (try? credentialReader(configuration.endpoint)) != nil }
    public func removeCredential() {
        guard allowContextCapture, let mutation = beginConfigurationMutation() else { return }
        defer { endConfigurationMutation(mutation) }
        invalidateModelInventories()
        do { try credentialWriter("", configuration.endpoint) }
        catch { settingsNoticeMessage = noticeKey("Keychain operation failed") }
    }
    @discardableResult public func saveCommand(_ command: SavedCommand) -> Bool {
        guard !configurationMutationInProgress else { return false }
        do { try command.validate() }
        catch { settingsNoticeMessage = noticeKey("Check name, absolute paths, arguments, environment and timeout"); return false }
        var next = configuration
        if let i = next.savedCommands.firstIndex(where: { $0.id == command.id }) { next.savedCommands[i] = command } else { next.savedCommands.append(command) }
        return commitSettingsConfiguration(next)
    }
    @discardableResult public func saveAction(_ action: AIActionPreset) -> Bool {
        do { try action.modelOptions?.validate() }
        catch { settingsNoticeMessage = noticeKey("Configure a valid API endpoint and model in Settings"); return false }
        var next = configuration
        if let i = next.aiActions.firstIndex(where: { $0.id == action.id }) { next.aiActions[i] = action } else { next.aiActions.append(action) }
        return commitShortcutConfiguration(next)
    }
    public func createDraft(actionID: UUID? = nil, input: String? = nil, target: TargetSnapshot? = nil, source: AIDraftSource? = nil, provenance: TextContextProvenance? = nil, caller: ExecutionCaller = .user) -> AIDraftDocument {
        if isDesktopReview {
            let draft = AIDraftDocument(input: "", actionID: nil, target: nil)
            _ = registerDraft(draft); return draft
        }
        let action = configuration.aiActions.first { $0.id == actionID } ?? configuration.aiActions.first
        var value = input ?? "", original: TargetSnapshot?
        var origin = source ?? .manual
        var noticeMessage: LocalizedNotice = .none
        if input == nil, let action {
            switch action.input {
            case .selection: value = target?.selectedText ?? ""; original = target; origin = .selection
            case .clipboard:
                origin = .clipboard
                if allowContextCapture {
                    do { value = try authorizedClipboardInput(caller: caller) ?? ""; if value.isEmpty { noticeMessage = noticeKey("No clipboard text is available. Enter text manually.") } }
                    catch { noticeMessage = errorNotice(error) }
                } else { noticeMessage = noticeKey("Context capture is disabled in isolated smoke mode") }
            case .manual: break
            }
        }
        if original?.selectedTextExceedsLimit == true { noticeMessage = noticeKey("Input is too long. Split it into smaller parts; nothing was sent.") }
        let draft = AIDraftDocument(input: value, actionID: action?.id, target: original, source: origin, provenance: provenance)
        if draft.isDiscarded { launcherNoticeMessage = draft.noticeMessage; workspaceNoticeMessage = draft.noticeMessage; return draft }
        draft.noticeMessage = noticeMessage
        _ = registerDraft(draft)
        return draft
    }
    private func authorizedClipboardInput(caller: ExecutionCaller) throws -> String? {
        try requireGeneralRuntime()
        try authorizeHostAction(id: "clipboard.input", operation: .readClipboard, resource: "general|\(clipboardChangeCount())", availableContext: [.clipboard], caller: caller)
        return clipboardReader()
    }
    public func useClipboardInput(_ draft: AIDraftDocument) {
        guard ownsDraft(draft), !draft.isClosing, !isClearingHistory else { return }
        guard allowContextCapture else { draft.noticeMessage = noticeKey("Context capture is disabled in isolated smoke mode"); return }
        do {
            guard let text = try authorizedClipboardInput(caller: .user), !text.isEmpty else { draft.noticeMessage = noticeKey("No clipboard text is available. Enter text manually."); return }
            draft.useClipboard(text)
        } catch { draft.noticeMessage = errorNotice(error) }
    }
    public func copyResult(_ id: UUID) {
        guard let task = tasks.first(where: { $0.id == id }) else { return }
        guard !task.output.isEmpty else { resultNotice(noticeKey("No output"), id: id); return }
        do { try copyAuthorizedText(task.output) } catch { resultError(error, id: id) }
    }
    public func copyClipboardText(_ text: String) {
        do { try copyClipboardSelection(text) } catch { workspaceNoticeMessage = errorNotice(error) }
    }
    public func copyClipboardSelection(_ text: String) throws {
        try copyAuthorizedText(text, historySelection: true)
        recordDirectActivity(commandID:"clipboard.copy",category:.clipboard,outcome:.succeeded)
    }
    func copyAuthorizedText(_ text: String, caller: ExecutionCaller = .user, historySelection: Bool = false) throws {
        try authorizeHostAction(id: historySelection ? "clipboard.copy" : "result.copy", operation: .copyText, resource: "general|" + fingerprint(text), caller: caller)
        latestAutoCopyRunID = nil
        if historySelection { try clipboardSelectionWriter(text) }
        else { try clipboardWriter(text) }
    }
    public func canReplaceResult(_ id: UUID) -> Bool {
        guard resultTargets[id] != nil, let task = tasks.first(where: { $0.id == id }) else { return false }
        return task.status == .completed && !task.outputIsIncomplete
    }
    public func replaceResult(_ id: UUID) {
        guard canReplaceResult(id), let original = resultTargets[id], let task = tasks.first(where: { $0.id == id }) else { resultNotice(noticeKey("Original selection is unavailable"), id: id); return }
        do {
            let context: Set<CommandContextRequirement> = original.selectedText == nil ? [] : [.selection]
            try authorizeHostAction(id: "selection.replace", operation: .replaceSelection,
                resource: "\(original.pid).\(original.launchDate?.timeIntervalSince1970 ?? 0).\(original.selectedText.map(fingerprint) ?? "")|" + fingerprint(task.output), availableContext: context)
            try desktop.replaceSelection(task.output, target: original); onDismiss?(false)
        } catch { resultError(error, id: id) }
    }
    private func resultNotice(_ text: LocalizedNotice, id: UUID) {
        if let index = tasks.firstIndex(where: { $0.id == id }) { tasks[index].noticeMessage = text; if let draftID = tasks[index].draftID { drafts[draftID]?.noticeMessage = text } }
    }
    private func resultError(_ error: Error, id: UUID) { resultNotice(errorNotice(error), id: id) }
    public func showError(_ error: Error) {
        launcherNoticeMessage = errorNotice(error)
    }
    func errorNotice(_ error: Error) -> LocalizedNotice {
        switch error {
        case WorkbenchLifecycleError.shuttingDown: noticeKey("KeyDock is quitting. No new action was started.")
        case HostDescriptorPolicyError.unavailable(let reasonKey): noticeKey(reasonKey)
        case HostDescriptorPolicyError.missingContext: noticeKey("Original selection is unavailable")
        case DesktopError.accessibilityRequired: noticeKey("Accessibility permission is required")
        case DesktopError.windowActivationFailed: noticeKey("macOS could not bring this window to the front. Try selecting it again.")
        case DesktopError.targetExpired: noticeKey("Original target changed; no text was replaced")
        case DesktopError.selectionUnavailable: noticeKey("Original selection is unavailable")
        case DesktopError.replacementUnsupported: noticeKey("This application does not support selection replacement; copy the result instead")
        default: noticeKey("Operation failed")
        }
    }
    public func shortcut(for id: String) -> HotkeyBinding? {
        if id.hasPrefix("ai."), let action = configuration.aiActions.first(where: { "ai." + $0.id.uuidString == id }) { return action.shortcut }; return configuration.commandShortcuts[id]
    }
    @discardableResult public func setShortcut(_ binding: HotkeyBinding?, for id: String) -> Bool {
        guard !isDesktopReview || id == "utility.clipboard" else { desktopReviewUnavailable(); return false }
        if binding != nil && id.hasPrefix("desktop-workspace.") && !desktopWorkspaces.contains(where: { $0.commandID == id }) {
            settingsNoticeMessage = noticeKey("The shortcut target is no longer available"); return false
        }
        var next = configuration
        if id.hasPrefix("ai."), let i = next.aiActions.firstIndex(where: { "ai." + $0.id.uuidString == id }) { next.aiActions[i].shortcut = binding; next.commandShortcuts[id] = nil }
        else { next.commandShortcuts[id] = binding }
        return commitShortcutConfiguration(next)
    }
    public var directShortcuts: [(String, HotkeyBinding)] {
        ShortcutPlan.entries(configuration).compactMap { entry in entry.commandID.map { ($0, entry.binding) } }
    }
    public func performCommand(id: String) { if let invocation = prepareShortcutInvocation(id:id) { performCommand(invocation) } }
}

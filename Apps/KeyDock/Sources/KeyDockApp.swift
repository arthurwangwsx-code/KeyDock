import AppKit
import SwiftUI
import WorkbenchFeature
import CommandCore
import ExecutionCore
import MacAdapters
import KeyDockUI
import Darwin
import Combine

@main @MainActor enum KeyDockApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate(); app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: (any KeyDockWindowCoordinating)?
    private var terminating = false
    private var dataLease: RuntimeDirectoryLease?
    private var startup: Task<Void, Never>?
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if KEYDOCK_DESKTOP_REVIEW
        startup = Task { [weak self] in
            guard let self else { return }
            do {
                let launch = try DesktopReviewLaunch.current()
                if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }) { throw DesktopReviewError.alreadyOwned }
                let scope = try await DesktopReviewScope.prepare(binding: launch.binding, root: launch.root)
                guard !Task.isCancelled, !terminating else { scope.revoke(); return }
                let store = try WorkbenchModel(dataDirectory: scope.dataDirectory, allowContextCapture: false, desktopReviewScope: scope)
                coordinator = DesktopReviewCoordinator(store: store, scope: scope); coordinator?.start()
            } catch {
                guard !terminating else { return }
                reportStartupFailure(error)
            }
        }
        #else
        do {
            guard !ProcessInfo.processInfo.arguments.contains("--desktop-review-root") else { throw RuntimeDirectoryLeaseError.invalidDirectory }
            #if !KEYDOCK_PREVIEW
            // 显式合成域只属于Preview；正式App拒绝此参数，不能误落入真实用户数据域。
            guard !ProcessInfo.processInfo.arguments.contains("--review-fixture-root") else { throw RuntimeDirectoryLeaseError.invalidDirectory }
            #endif
            let smoke = (Bundle.main.object(forInfoDictionaryKey: "KeyDockSafeSmoke") as? Bool == true) || ProcessInfo.processInfo.arguments.contains("--safe-smoke")
            if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier:id).contains(where:{$0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated}) { throw RuntimeDirectoryLeaseError.alreadyOwned }
            let directory: URL
            if smoke { directory = try previewDataDirectory() }
            else { directory = try PrivateFiles.applicationDirectory() }
            dataLease = try RuntimeDirectoryLease(directory:directory)
            let store = try WorkbenchModel(dataDirectory: directory, allowContextCapture: !smoke)
            let windows = WindowCoordinator(store: store, safeSmoke: smoke)
            coordinator = windows; windows.start()
            #if KEYDOCK_PREVIEW
            if smoke, ProcessInfo.processInfo.arguments.contains("--review-fixture-root"),
               ProcessInfo.processInfo.arguments.contains("--review-task-views") {
                windows.reviewTaskViews(in: directory)
            }
            #endif
            // 仅隔离Preview可用：使用明确的合成夹具做界面验收，不启用系统采集。
            if smoke && ProcessInfo.processInfo.arguments.contains("--demo-clipboard") {
                windows.loadClipboardDemo()
            }
        } catch {
            reportStartupFailure(error)
        }
        #endif
    }
    private func reportStartupFailure(_ error: any Error) {
        let alert = NSAlert(); alert.messageText = "KeyDock"
        alert.informativeText = error as? RuntimeDirectoryLeaseError == .alreadyOwned ? AppL("Another KeyDock instance owns this data directory. Close it before opening this copy.") : AppL("Local data could not be opened. Existing files were preserved.")
        alert.runModal(); NSApp.terminate(nil)
    }
    private func previewDataDirectory() throws -> URL {
        #if KEYDOCK_PREVIEW
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--review-fixture-root") {
            guard arguments.filter({ $0 == "--review-fixture-root" }).count == 1, index + 1 < arguments.count,
                  Bundle.main.object(forInfoDictionaryKey: "KeyDockSafeSmoke") as? Bool == true,
                  let metadata = Bundle.main.url(forResource: "BuildInfo", withExtension: "json"),
                  let info = try JSONSerialization.jsonObject(with: Data(contentsOf: metadata)) as? [String: Any], info["profile"] as? String == "preview" else { throw RuntimeDirectoryLeaseError.invalidDirectory }
            let path = arguments[index + 1], root = URL(fileURLWithPath: path, isDirectory: true)
            guard path.hasPrefix("/"), root.standardizedFileURL.path == path, root.resolvingSymlinksInPath().path == path,
                  root.lastPathComponent.hasPrefix("KeyDock-Review-"), UUID(uuidString: String(root.lastPathComponent.dropFirst("KeyDock-Review-".count))) != nil else { throw RuntimeDirectoryLeaseError.invalidDirectory }
            var attributes = stat(), markerAttributes = stat()
            let marker = root.appendingPathComponent("synthetic-review.json")
            guard lstat(root.path, &attributes) == 0, attributes.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR), attributes.st_uid == getuid(), attributes.st_mode & 0o077 == 0,
                  lstat(marker.path, &markerAttributes) == 0, markerAttributes.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), markerAttributes.st_uid == getuid(), markerAttributes.st_mode & 0o077 == 0,
                  markerAttributes.st_nlink == 1, markerAttributes.st_size <= 4096,
                  let value = try JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: String], value == ["fixture": "keydock-native-review-v1"] else { throw RuntimeDirectoryLeaseError.invalidDirectory }
            return root.appendingPathComponent("KeyDock-Smoke", isDirectory: true)
        }
        #endif
        return try PrivateFiles.physicalTemporaryDirectory().appendingPathComponent("KeyDock-Smoke")
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { coordinator?.reopen(); return false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating else { return .terminateLater }; terminating = true
        startup?.cancel()
        coordinator?.beginShutdown()
        Task { await startup?.value; await coordinator?.prepareForQuit(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationDidResignActive(_ notification: Notification) { coordinator?.deactivate() }
    func applicationWillTerminate(_ notification: Notification) { coordinator?.shutdown() }
}

@MainActor final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var onEscape: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// 只负责窗口生命周期、路由、系统菜单与全局触发；业务服务只有一个 Store。
@MainActor final class WindowCoordinator: NSObject, KeyDockWindowCoordinating, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    let store: WorkbenchModel
    let launcherSession: LauncherSession
    let settingsSession: SettingsSession
    let workspaceSession = WorkspaceSession()
    let clipboardSession: ClipboardPanelSession
    private let hotkeys = HotkeyCenter()
    private let informationWindows = AppInformationWindows()
    private let safeSmoke: Bool
    private let visualReview: KDVisualReviewState
    private var launcher: LauncherPanel?
    private var launcherLayout = LauncherLayoutState()
    private var launcherPresentation = UUID()
    private var launcherLayoutRequest: UUID?
    private var launcherLayoutTask: Task<Void, Never>?
    private var launcherLayoutSubscriptions: Set<AnyCancellable> = []
    private var settings: NSWindow?
    private var workspace: NSWindow?
    private var clipboardPanel: LauncherPanel?
    private var clipboardGeneration = UUID()
    private var clipboardCapture: Task<Void, Never>?
    private var clipboardPaste: Task<Void, Never>?
    private var clipboardTarget: ClipboardPasteTarget?
    private var clipboardFence: ClipboardPasteActivationFence?
    private var clipboardActivationObserver: NSObjectProtocol?
    private struct DesktopInvocation {
        let lease: DesktopOperationLease
        let source: TargetIdentity?
        let destinationPath: String?
        let allowsDeactivationAfterSubmission: Bool
        let isWindowCycle: Bool
    }
    private var desktopInvocations: [UUID: DesktopInvocation] = [:]
    private var statusItem: NSStatusItem?
    private var generation = UUID()
    private var captureTask: Task<Void, Never>?
    private var originalIdentity: TargetIdentity?
    private var pendingCommand: ShortcutInvocation?
    private var capturePending = false
    init(store: WorkbenchModel, safeSmoke: Bool) {
        self.store = store; self.safeSmoke = safeSmoke
        #if KEYDOCK_PREVIEW
        let previewBuild = true
        #else
        let previewBuild = false
        #endif
        var buildProfile: String?
        if let url = Bundle.main.url(forResource: "BuildInfo", withExtension: "json"), let data = try? Data(contentsOf: url),
           let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { buildProfile = info["profile"] as? String }
        visualReview = KDVisualReviewState(previewBuild: previewBuild, isolatedPreview: safeSmoke && (Bundle.main.object(forInfoDictionaryKey: "KeyDockSafeSmoke") as? Bool == true),
                                          bundleIdentifier: Bundle.main.bundleIdentifier, buildProfile: buildProfile)
        clipboardSession = ClipboardPanelSession(preferences: store.clipboardPreferences)
        launcherSession = LauncherSession(store: store); settingsSession = SettingsSession(store: store)
        super.init()
        settingsSession.onPaneChanged = { [weak self] in self?.refreshTitles() }
        launcherSession.onExecute = { [weak self] item in
            guard let self else { return }
            store.invalidateLauncherReplies()
            if self.capturePending && item.kind == .ai { self.pendingCommand = store.prepareShortcutInvocation(id:item.id) }
            else { store.execute(item) }
        }
        store.onDismiss = { [weak self] in self?.dismissLauncher(restore: $0) }
        store.onOpenSettings = { [weak self] in self?.openSettings($0) }
        store.onRequestCommandReview = { [weak self] id in
            guard let self else { return false }
            guard !self.launcherSession.ownsDraftCloseReview else { _ = self.focusBlockingReview(); return false }
            self.openSettings(.commands)
            guard self.settings?.isVisible == true else { return false }
            return self.settingsSession.beginCommandReview(id, in: self.store) && self.settingsSession.ownsCommandReview(id)
        }
        store.onOpenShortcutSettings = { [weak self] item in
            self?.settingsSession.focusShortcut(item); self?.openSettings(.shortcuts)
        }
        store.onOpenWorkspace = { [weak self] in self?.openWorkspace($0) }
        store.onPrepareCommand = { [weak self] request in
            guard let self, !self.store.isShuttingDown, !self.focusBlockingReview(),
                  self.workspaceSession.presentCommandPreparation(request, in: self.store) else { return false }
            self.openWorkspace()
            guard self.workspace?.isVisible == true, self.workspaceSession.ownsCommandPreparation(request.id, in: self.store) else {
                self.workspaceSession.cancelCommandPreparation(request.id); return false
            }
            return true
        }
        store.onOpenClipboard = { [weak self] in self?.presentClipboard() }
        store.onDesktopAction = { [weak self] item, caller in self?.runDesktopAction(item, caller: caller) }
        store.onDesktopActionFinished = { [weak self] id in self?.desktopInvocations[id] = nil }
        clipboardSession.onCopy = { [weak self] text in
            guard let self else { return }; try self.store.copyClipboardSelection(text); self.dismissClipboard(restore: true)
        }
        clipboardSession.onInsert = { [weak self] text, token in self?.insertClipboard(text, token: token) }
        clipboardActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = application.processIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                for invocation in self.desktopInvocations.values {
                    let isSource = invocation.source?.pid == pid && invocation.source?.launchDate == application.launchDate
                    let isDestination = invocation.destinationPath != nil && invocation.destinationPath == application.bundleURL?.path
                    let expectedDeactivation = invocation.allowsDeactivationAfterSubmission && invocation.lease.didSubmit
                    if pid != ProcessInfo.processInfo.processIdentifier && !isSource && !isDestination && !expectedDeactivation { invocation.lease.revoke() }
                }
                guard let fence = self.clipboardFence else { return }
                fence.observeActivation(pid: pid)
                if fence.revoked { self.dismissClipboard(restore: false) }
            }
        }
        store.onCaptureRequested = { [weak self] in
            guard let self else { return }; self.openWorkspace(.tools); store.captureRegion(session:self.workspaceSession)
        }
        store.onAIAction = { [weak self] draft, caller in
            guard let self, store.ownsDraft(draft) else { return }
            self.launcherSession.draft = draft
            if !draft.input.isEmpty, let action = store.configuration.aiActions.first(where: { $0.id == draft.actionID }) { store.runAI(action: action, draft: draft, caller: caller) }
        }
        store.onHistoryRemoved = { [weak self] taskIDs, draftIDs in
            guard let self else { return }
            self.launcherSession.removeHistory(draftIDs: draftIDs)
            self.workspaceSession.removeHistory(taskIDs: taskIDs, draftIDs: draftIDs, in: store)
            self.settingsSession.removeHistory(taskIDs: taskIDs)
        }
        store.onAttemptHistoryChanged = { [weak self] removed in
            guard let self else { return }; self.workspaceSession.attemptHistoryChanged(removed, in: self.store)
        }
        store.onPrepareAttempt = { [weak self] id in
            guard let self else { return }
            self.openWorkspace(.tasks(id)); self.workspaceSession.prepareAttempt(id, in: self.store)
        }
        store.onLanguageChanged = { [weak self] in self?.installMenus(); self?.refreshTitles() }
        store.onAppearanceChanged = { [weak self] in self?.applyAppearance() }
        store.onShortcutConfigurationChanged = { [weak self] configuration in
            guard let self else { throw HotkeyRegistrationError(status: -50) }
            try self.installShortcuts(configuration: configuration)
        }
        store.onShortcutRecordingChanged = { [weak self] recording in
            guard let self, !self.store.isShuttingDown else { return }
            if recording { self.hotkeys.suspend() }
            else {
                do { try self.hotkeys.resume(); try self.installShortcuts(configuration: self.store.configuration) }
                catch { self.store.reportShortcutRegistrationFailure() }
            }
        }
    }
    func start() {
        if launcherLayoutSubscriptions.isEmpty {
            launcherSession.objectWillChange.sink { [weak self] in self?.scheduleLauncherLayout() }.store(in: &launcherLayoutSubscriptions)
            store.objectWillChange.sink { [weak self] in self?.scheduleLauncherLayout() }.store(in: &launcherLayoutSubscriptions)
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.scheduleLauncherLayout(); self?.constrainClipboardPanel() }.store(in: &launcherLayoutSubscriptions)
        }
        store.startApplicationUpdates(); applyAppearance(); installMenus()
        do { try installShortcuts(configuration: store.configuration) }
        catch { store.reportShortcutRegistrationFailure() }
        presentLauncher()
    }
    private func scheduleLauncherLayout() {
        guard launcherLayoutTask == nil, launcher?.isVisible == true, !store.isShuttingDown else { return }
        let presentation = launcherPresentation, request = UUID()
        launcherLayoutRequest = request
        launcherLayoutTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, launcherLayoutRequest == request else { return }
            launcherLayoutTask = nil; launcherLayoutRequest = nil
            guard !Task.isCancelled, launcherPresentation == presentation, !store.isShuttingDown,
                  let panel = launcher, panel.isVisible, panel.attachedSheet == nil,
                  let screen = panel.screen ?? NSScreen.main else { return }
            let snapshot = launcherSession.layoutSnapshot
            var candidate = launcherLayout
            let height: CGFloat
            switch candidate.resolve(snapshot, maximumHeight: screen.visibleFrame.height-48) {
            case .rejected: return
            case .held: launcherLayout = candidate; return
            case .place(let value): height = value
            }
            guard let next = LauncherFrameGeometry.resized(panel.frame, height: height, visibleFrame: screen.visibleFrame) else { return }
            launcherLayout = candidate
            guard next != panel.frame else { return }
            panel.setFrame(next, display: true, animate: false)
            traceLauncherLayout(panel, snapshot: snapshot, event: "resized")
        }
    }
    private func traceLauncherLayout(_ panel: NSWindow, snapshot: LauncherLayoutSnapshot, event: String) {
        // 仅owned Preview验收日志；不记录查询正文、选区、目标或授权。
        guard safeSmoke, ProcessInfo.processInfo.arguments.contains("--review-fixture-root") else { return }
        let frame = panel.frame
        let value: [String: Any] = ["event": event, "mode": snapshot.mode.rawValue, "generation": snapshot.generation,
            "count": snapshot.resultCount.map { $0 as Any } ?? NSNull(), "complete": snapshot.isComplete,
            "x": Double(frame.minX), "y": Double(frame.minY), "width": Double(frame.width), "height": Double(frame.height)]
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), let text = String(data: data, encoding: .utf8) {
            print("KEYDOCK_LAUNCHER_LAYOUT " + text)
        }
    }
    private func applyAppearance() {
        switch store.configuration.appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
    private func buildLauncher() -> LauncherPanel {
        let panel = LauncherPanel(contentRect: NSRect(x: 0, y: 0, width: KDTokens.launcherWidth, height: KDTokens.launcherHeight), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "KeyDock"; panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.isFloatingPanel = true
        panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true; panel.delegate = self
        panel.contentView = KDLauncherSurface.make(root: LauncherView(store: store, session: launcherSession), review: visualReview)
        panel.onEscape = { [weak self] in
            if self?.launcherSession.actionsVisible == true { self?.launcherSession.actionsVisible = false }
            else { self?.store.cancelDesktopWorkspaceRuns(); self?.dismissLauncher(restore: true) }
        }
        return panel
    }
    func reopen() {
        guard !store.isShuttingDown else { return }
        if focusBlockingReview() { return }
        // Dock/reopen不能把正在审阅或保存的sheet盖在启动台后面；按当前窗口前后顺序选择。
        for window in NSApp.orderedWindows where (window === settings || window === workspace) && window.isVisible {
            guard window.attachedSheet != nil else { continue }
            var target = window
            while let child = target.attachedSheet, child.isVisible { target = child }
            NSApp.activate(ignoringOtherApps: true); target.makeKeyAndOrderFront(nil)
            return
        }
        presentLauncher()
    }
    func presentLauncher(commandID: String? = nil) {
        guard !store.isShuttingDown else { return }
        if focusBlockingReview() { return }
        let invocation = commandID.flatMap { store.prepareShortcutInvocation(id:$0) }
        if commandID != nil && invocation == nil { return }
        revokeDesktopInvocations()
        dismissClipboard(restore: false)
        if launcher == nil { launcher = buildLauncher() }
        guard let launcher else { return }
        if launcher.isKeyWindow {
            if let invocation {
                store.invalidateLauncherReplies()
                if capturePending { pendingCommand = invocation } else { store.performCommand(invocation) }
            }
            return
        }
        launcherPresentation = UUID(); launcherLayoutRequest = nil; launcherLayoutTask?.cancel(); launcherLayoutTask = nil
        generation = UUID(); let current = generation
        captureTask?.cancel(); originalIdentity = safeSmoke ? nil : store.desktop.frontmostTarget()
        let identity = originalIdentity
        capturePending = identity != nil; launcherSession.contextCapturePending = capturePending; pendingCommand = invocation
        launcherSession.reset(); store.launcherNotice = ""; store.prepareLauncher(target: nil)
        if !launcher.isVisible {
            let point = NSEvent.mouseLocation
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main {
                var frame = launcher.frame; let visible = screen.visibleFrame
                frame.size.height = min(KDTokens.launcherHeight, max(1, visible.height-48))
                frame.origin.x = visible.midX - frame.width / 2
                frame.origin.y = visible.maxY - visible.height * 0.22 - frame.height
                frame.origin.y = max(visible.minY + 24, frame.origin.y)
                launcher.setFrame(frame, display: false)
            }
            launcherLayout.reset(initialHeight: launcher.frame.height)
        }
        launcherSession.setVisible(true)
        NSApp.activate(ignoringOtherApps: true); launcher.makeKeyAndOrderFront(nil)
        traceLauncherLayout(launcher, snapshot: launcherSession.layoutSnapshot, event: "present")
        scheduleLauncherLayout()
        if let identity {
            captureTask = Task { [weak self] in
                guard let self else { return }
                let snapshot = await store.desktop.captureTarget(identity)
                guard !Task.isCancelled, self.generation == current, launcher.isVisible else { return }
                store.target = snapshot; capturePending = false; launcherSession.contextCapturePending = false
                if let command = pendingCommand { pendingCommand = nil; store.performCommand(command) }
            }
        } else if let command = pendingCommand { pendingCommand = nil; store.performCommand(command) }
    }
    private func runDesktopAction(_ item: CommandItem, caller: ExecutionCaller) {
        guard !store.isShuttingDown else { return }
        if launcherSession.ownsDraftCloseReview { _ = focusBlockingReview(); return }
        if store.isDesktopWorkspace(item) {
            revokeDesktopInvocations()
            guard !safeSmoke, let app = NSWorkspace.shared.frontmostApplication else { store.showError(DesktopError.accessibilityRequired); store.settingsNotice = store.launcherNotice; return }
            let source = TargetIdentity(pid: app.processIdentifier, launchDate: app.launchDate, name: "")
            let invokingWindow = [launcher, settings, workspace].compactMap { $0 }.first { $0.isKeyWindow }
            let display = app.processIdentifier == ProcessInfo.processInfo.processIdentifier
                ? (invokingWindow?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue : nil
            let launcherWasVisible = launcher?.isVisible == true
            var hidden = false
            _ = store.runDesktopWorkspace(item, source: source, invocationDisplayID: display, caller: caller) { [weak self] in
                if launcherWasVisible && !hidden { hidden = true; self?.dismissLauncher(restore: false) }
            }
            return
        }
        let inherited = launcher?.isKeyWindow == true && NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let identity = inherited ? originalIdentity : store.desktop.frontmostTarget()
        let isCycle = item.payload == "window-command.focusNext" || item.payload == "window-command.focusPrevious"
        revokeDesktopInvocations(keepingCyclesFor: isCycle ? identity : nil)
        let window = inherited ? store.target.flatMap { try? store.desktop.windowTarget(from: $0) } : nil
        let destination: String?
        let behavior: ApplicationBehavior
        if item.kind == .application { destination = String(item.id.dropFirst(4)); behavior = .launchOrActivate }
        else {
            let definition = store.applicationActions.first(where: { "application-action." + $0.id.uuidString == item.id })
            destination = definition.map { String($0.applicationID.dropFirst(4)) }; behavior = definition?.behavior ?? .launchOrActivate
        }
        let togglesOriginal = behavior == .toggleVisibility && identity.flatMap { NSRunningApplication(processIdentifier: $0.pid)?.bundleURL?.path } == destination
        let allowsDeactivation = behavior == .hide || behavior == .requestQuit || togglesOriginal
        let lease = DesktopOperationLease()
        guard let id = store.runDesktopCommand(item, original: identity, window: window, caller: caller, lease: lease,
                                               captureFrontmostWindow: !inherited) else { lease.revoke(); return }
        desktopInvocations[id] = DesktopInvocation(lease: lease, source: identity, destinationPath: destination, allowsDeactivationAfterSubmission: allowsDeactivation, isWindowCycle: isCycle)
        dismissClipboard(restore: false)
        dismissLauncher(restore: false)
    }
    private func revokeDesktopInvocations(keepingCyclesFor identity: TargetIdentity? = nil) {
        store.cancelDesktopWorkspaceRuns()
        for invocation in desktopInvocations.values {
            if let identity, invocation.isWindowCycle, invocation.source?.pid == identity.pid, invocation.source?.launchDate == identity.launchDate { continue }
            invocation.lease.revoke()
        }
    }
    func dismissLauncher(restore: Bool) {
        guard !launcherSession.ownsDraftCloseReview else { return }
        launcherPresentation = UUID(); launcherLayoutRequest = nil; launcherLayoutTask?.cancel(); launcherLayoutTask = nil
        launcherSession.setVisible(false)
        store.invalidateLauncherReplies()
        generation = UUID(); captureTask?.cancel(); capturePending = false; launcherSession.contextCapturePending = false; pendingCommand = nil; launcherSession.actionsVisible = false; launcher?.orderOut(nil)
        if restore {
            if let target = store.target { store.desktop.restore(target) }
            else if let originalIdentity { store.desktop.restore(identity: originalIdentity) }
        }
        store.target = nil
    }
    func openSettings(_ pane: SettingsPane? = nil) {
        guard !store.isShuttingDown else { return }
        if launcherSession.ownsDraftCloseReview { _ = focusBlockingReview(); return }
        revokeDesktopInvocations()
        dismissClipboard(restore: false)
        settingsSession.setVisible(true)
        dismissLauncher(restore: false); if let pane { settingsSession.pane = pane }
        if settings == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 620), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.delegate = self
            window.toolbarStyle = .unified; window.standardWindowButton(.zoomButton)?.isHidden = true
            installContent(SettingsRootView(store: store, session: settingsSession, openInformation: { [weak self] in self?.openInformation($0) }), in: window)
            window.setFrameAutosaveName("KeyDock.Settings"); settings = window
            installToolbar("KeyDock.Settings.Toolbar", in: window)
            constrainContentSize(of: window, minimum: NSSize(width: 740, height: 530)); window.center()
        }
        refreshTitles(); NSApp.activate(ignoringOtherApps: true); settings?.makeKeyAndOrderFront(nil)
    }
    func openWorkspace(_ route: WorkspaceRoute? = nil) {
        guard !store.isShuttingDown else { return }
        if launcherSession.ownsDraftCloseReview { _ = focusBlockingReview(); return }
        revokeDesktopInvocations()
        dismissClipboard(restore: false)
        workspaceSession.present(route, in: store)
        dismissLauncher(restore: false)
        if workspace == nil {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: KDTokens.workspaceDefaultSize), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.delegate = self
            window.toolbarStyle = .unified; installContent(WorkspaceView(store: store, session: workspaceSession), in: window)
            window.setFrameAutosaveName("KeyDock.Workspace"); workspace = window
            installToolbar("KeyDock.Workspace.Toolbar", in: window)
            constrainContentSize(of: window, minimum: KDTokens.workspaceMinimumSize); window.center()
        }
        refreshTitles(); NSApp.activate(ignoringOtherApps: true); workspace?.makeKeyAndOrderFront(nil)
    }
    func presentClipboard() {
        guard !store.isShuttingDown else { return }
        if focusBlockingReview() { return }
        revokeDesktopInvocations()
        if clipboardPanel?.isKeyWindow == true { dismissClipboard(restore: true); return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let fromLauncher = launcher?.isKeyWindow == true && NSWorkspace.shared.frontmostApplication?.processIdentifier == ownPID
        let inherited = fromLauncher ? store.target : nil
        // 复制/Esc只需应用身份；不能因为没有AX输入权限就丢失返回路径。
        let identity = safeSmoke ? nil : (fromLauncher ? originalIdentity : store.desktop.frontmostTarget())
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        dismissClipboard(restore: false)
        let request = clipboardGeneration
        clipboardCapture = Task { [weak self] in
            guard let self else { return }
            let captured: ClipboardPasteTarget?
            if let inherited { captured = await store.desktop.pasteTarget(from: inherited) }
            else if !fromLauncher, let identity { captured = await store.desktop.capturePasteTarget(identity) }
            else { captured = nil }
            // 抢焦点前完成元数据捕获；用户已经转去另一应用时不迟到抢回焦点。
            guard !Task.isCancelled, clipboardGeneration == request, !store.isShuttingDown,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == frontPID else { return }
            dismissLauncher(restore: false)
            clipboardTarget = captured
            if clipboardPanel == nil {
                let panel = LauncherPanel(contentRect: NSRect(origin: .zero, size: ClipboardPanelLayout.preferredSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                panel.title = AppL("Clipboard history"); panel.backgroundColor = .clear; panel.isOpaque = false
                panel.hasShadow = true; panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
                panel.isFloatingPanel = true; panel.level = .floating
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.delegate = self
                panel.isMovableByWindowBackground = true
                panel.contentView = KDLauncherSurface.make(root: ClipboardPanelView(store: store, session: clipboardSession, dismiss: { [weak self] in self?.dismissClipboard(restore: true) }), review: visualReview)
                panel.onEscape = { [weak self] in self?.dismissClipboard(restore: true) }
                clipboardPanel = panel
            }
            clipboardSession.present(access: store.clipboardStore, returnTarget: identity ?? captured?.identity, onMutation: { [weak self] in self?.store.refreshClipboard() })
            clipboardSession.canInsert = captured != nil && !safeSmoke && store.desktop.clipboardInsertionAvailable
            clipboardSession.targetName = captured?.identity.name ?? ""
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main, let panel = clipboardPanel,
               let frame = ClipboardPanelLayout.frame(in: screen.visibleFrame) {
                panel.setFrame(frame, display: false)
            }
            NSApp.activate(ignoringOtherApps: true); clipboardPanel?.makeKeyAndOrderFront(nil)
        }
    }
    private func constrainClipboardPanel() {
        guard let panel = clipboardPanel, panel.isVisible, let screen = panel.screen ?? NSScreen.main,
              let frame = ClipboardPanelLayout.frame(in: screen.visibleFrame, preserving: panel.frame), frame != panel.frame else { return }
        panel.setFrame(frame, display: true)
    }
    private func dismissClipboard(restore: Bool) {
        let identity = clipboardSession.returnTarget
        clipboardGeneration = UUID(); clipboardCapture?.cancel(); clipboardCapture = nil
        clipboardPaste?.cancel(); clipboardPaste = nil
        clipboardPanel?.orderOut(nil); clipboardSession.dismiss(); clipboardTarget = nil; clipboardFence = nil
        if restore, let identity { store.desktop.restore(identity: identity) }
    }
    private func insertClipboard(_ text: String, token: UUID) {
        guard !store.isShuttingDown, clipboardPaste == nil, let target = clipboardTarget, !safeSmoke, clipboardSession.acceptsCommit(token) else { return }
        let request = clipboardGeneration
        let fence = ClipboardPasteActivationFence(ownPID: ProcessInfo.processInfo.processIdentifier, targetPID: target.identity.pid)
        clipboardFence = fence
        // 提交期间只隐藏，不触发用户dismiss；事务有独立nonce，新入口会撤销它。
        clipboardPanel?.orderOut(nil)
        clipboardPaste = Task { [weak self] in
            guard let self else { return }
            do {
                try await store.insertClipboardText(text, target: target, isCurrent: { [weak self] in
                    guard let self else { return false }
                    return self.clipboardGeneration == request && !self.store.isShuttingDown && self.clipboardSession.acceptsCommit(token) && !fence.revoked
                })
                if clipboardGeneration == request { dismissClipboard(restore: false) }
            } catch {
                guard clipboardGeneration == request, !Task.isCancelled, !store.isShuttingDown else { return }
                clipboardPaste = nil; clipboardTarget = nil; clipboardFence = nil; clipboardSession.canInsert = false
                clipboardSession.reportInsertionFailure()
                // 失败提示不抢回其他应用的键盘焦点，也不会自动重试。
                clipboardPanel?.orderFrontRegardless()
            }
        }
    }
    private func constrainContentSize(of window: NSWindow, minimum: NSSize) {
        // contentViewController安装及autosave恢复后才由AppKit应用下限，也修复旧的过小frame。
        window.contentMinSize = minimum
        let size = window.contentRect(forFrameRect: window.frame).size
        if size.width < minimum.width || size.height < minimum.height {
            window.setContentSize(NSSize(width: max(size.width, minimum.width), height: max(size.height, minimum.height)))
        }
    }
    private func installContent<Content: View>(_ content: Content, in window: NSWindow) {
        let hosting = NSHostingController(rootView: KDVisualReviewHost(review: visualReview) { content })
        // AppKit独占窗口尺寸与工具栏，SwiftUI负责正文。
        hosting.sizingOptions = []
        hosting.sceneBridgingOptions = []
        window.contentViewController = hosting
    }
    private func installToolbar(_ name: String, in window: NSWindow) {
        let toolbar = NSToolbar(identifier: name)
        toolbar.delegate = self; toolbar.displayMode = .iconOnly; toolbar.allowsUserCustomization = false
        window.toolbar = toolbar; window.toolbarStyle = .unified
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, .init("KeyDock.Controls")] }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarAllowedItemIdentifiers(toolbar) }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard itemIdentifier.rawValue == "KeyDock.Controls" else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        if toolbar.identifier == "KeyDock.Workspace.Toolbar" {
            item.view = NSHostingView(rootView: KDVisualReviewHost(review: visualReview) { WorkspaceToolbarView(store: store, session: workspaceSession) })
        } else { configureSettingsToolbarItem(item) }
        return item
    }
    private func configureSettingsToolbarItem(_ item: NSToolbarItem) {
        let command = settingsSession.pane == .commands
        let title = command ? AppL("New command") : AppL("New action")
        item.label = title; item.toolTip = title
        item.target = self; item.action = command ? #selector(newCommandAction) : #selector(newAIAction)
        // 显式的原生图文按钮使创建入口在图标未绘制时仍有可辨文字。
        let button = (item.view as? NSButton) ?? NSButton()
        button.title = title; button.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        button.imagePosition = .imageLeading; button.bezelStyle = .texturedRounded
        button.target = self; button.action = item.action; button.toolTip = title
        button.setAccessibilityLabel(title); button.sizeToFit(); item.view = button
    }
    private func refreshTitles() {
        informationWindows.refreshLanguage()
        clipboardPanel?.title = AppL("Clipboard history")
        settings?.title = settingsSession.pane.title + " — KeyDock"
        if let item = settings?.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "KeyDock.Controls" }) {
            configureSettingsToolbarItem(item)
        }
        settings?.toolbar?.isVisible = settingsSession.pane == .commands || settingsSession.pane == .aiActions
        workspace?.title = AppL("Workspace") + " — KeyDock"
    }
    private var workspaceSheetOwnsKeyboard: Bool {
        guard let workspace, let key = NSApp.keyWindow else { return false }
        let belongs = key === workspace || key.sheetParent === workspace || workspace.attachedSheet.map { key === $0 || key.sheetParent === $0 } == true
        return belongs && (workspaceSession.hasPendingOrDismissingModal || workspace.attachedSheet != nil)
    }
    private var blockingReviewOwnsKeyboard: Bool {
        if workspaceSheetOwnsKeyboard { return true }
        guard let launcher, let key = NSApp.keyWindow else { return false }
        let belongs = key === launcher || key.sheetParent === launcher || launcher.attachedSheet.map { key === $0 || key.sheetParent === $0 } == true
        return belongs && (launcherSession.ownsDraftCloseReview || launcher.attachedSheet != nil)
    }
    private var keyboardDraft: AIDraftDocument? {
        guard !blockingReviewOwnsKeyboard, let keyWindow = NSApp.keyWindow else { return nil }
        if keyWindow === workspace, workspaceSession.page == .ai { return workspaceSession.draft }
        if keyWindow === launcher { return launcherSession.draft }
        return nil
    }
    private var keyboardCancellationID: UUID? {
        guard !blockingReviewOwnsKeyboard, let keyWindow = NSApp.keyWindow else { return nil }
        let id: UUID?
        if keyWindow === workspace, workspaceSession.page == .tasks { id = workspaceSession.selectedTaskID }
        else { id = keyboardDraft?.latestRunID }
        return store.tasks.first { $0.id == id && $0.canCancel }?.id
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if informationWindows.ownsKeyWindow, let action = menuItem.action,
           [#selector(newAITaskAction), #selector(runCurrentAction), #selector(stopCurrentTaskAction)].contains(action) { return false }
        if menuItem.action == #selector(visualPresetAction(_:)) {
            menuItem.state = menuItem.tag == visualReview.preset.rawValue ? .on : .off
            return visualReview.allowsChanges && safeSmoke && !store.isShuttingDown
        }
        if menuItem.action == #selector(runCurrentAction) {
            if workspaceSheetOwnsKeyboard, workspaceSession.hasActiveCommandPreparation {
                menuItem.title = AppL("Run command")
                return workspaceSession.canSubmitCommandPreparation(in: store)
            }
            // 模态输入拥有键盘；不能让主窗口的快捷键运行被遮住的编辑稿。
            if blockingReviewOwnsKeyboard || !store.canCommitCurrentInput { return false }
            if NSApp.keyWindow === clipboardPanel {
                let alternate = clipboardSession.preferences.primaryAction.alternate
                menuItem.title = alternate == .copy ? AppL("Copy clipboard selection") : AppL("Insert clipboard selection")
                return !store.isShuttingDown && clipboardSession.canCommit && (alternate == .copy || clipboardSession.canInsert)
            }
            // Return只有一个菜单owner；同一keyEquivalent的禁用项仍可能挡住后续项。
            if NSApp.keyWindow === workspace, workspaceSession.page == .agent {
                menuItem.title = AppL("Run agent")
                return workspaceSession.canRunAgentWorkspace(in: store)
            }
            if NSApp.keyWindow === workspace, workspaceSession.page == .workflows {
                menuItem.title = AppL("Run workflow")
                return workspaceSession.canRunWorkflowWorkspace(in: store)
            }
            menuItem.title = AppL("Run AI action")
            return store.canRunAIFromInput(keyboardDraft)
        }
        if menuItem.action == #selector(stopCurrentTaskAction) { return !store.isShuttingDown && keyboardCancellationID != nil }
        return !store.isShuttingDown
    }
    private func installMenus() {
        let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "command.square", accessibilityDescription: "KeyDock")
        let menu = NSMenu()
        for (title, action, key) in [(AppL("Open KeyDock"), #selector(openLauncherAction), ""), (AppL("Clipboard history"), #selector(openClipboardAction), ""), (AppL("Workspace"), #selector(openWorkspaceAction), ""), (AppL("Settings…"), #selector(openSettingsAction), ",")] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key); entry.target = self; menu.addItem(entry)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: AppL("Quit KeyDock"), action: #selector(quitAction), keyEquivalent: "q"); quit.target = self; menu.addItem(quit)
        item.menu = menu; statusItem = item
        let main = NSMenu(); let appItem = NSMenuItem(title: "KeyDock", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "KeyDock")
        let about = NSMenuItem(title: AppL("About KeyDock"), action: #selector(openAboutAction), keyEquivalent: ""); about.target = self; appMenu.addItem(about)
        appMenu.addItem(.separator())
        let preferences = NSMenuItem(title: AppL("Settings…"), action: #selector(openSettingsAction), keyEquivalent: ","); preferences.target = self; appMenu.addItem(preferences)
        appMenu.addItem(.separator())
        let appQuit = NSMenuItem(title: AppL("Quit KeyDock"), action: #selector(quitAction), keyEquivalent: "q"); appQuit.target = self; appMenu.addItem(appQuit)
        appItem.submenu = appMenu; main.addItem(appItem)
        let fileMenu = NSMenu(title: AppL("File"))
        let newAI = NSMenuItem(title: AppL("New AI task"), action: #selector(newAITaskAction), keyEquivalent: "n"); newAI.target = self; fileMenu.addItem(newAI)
        let run = NSMenuItem(title:AppL("Run AI action"),action:#selector(runCurrentAction),keyEquivalent:"\r")
        run.target = self; run.keyEquivalentModifierMask = .command; fileMenu.addItem(run)
        let stop = NSMenuItem(title: AppL("Stop current task"), action: #selector(stopCurrentTaskAction), keyEquivalent: "."); stop.target = self; fileMenu.addItem(stop)
        fileMenu.addItem(.separator())
        let close = NSMenuItem(title: AppL("Close Window"), action: #selector(closeWindowAction), keyEquivalent: "w"); close.target = self; fileMenu.addItem(close)
        let fileItem = NSMenuItem(); fileItem.submenu = fileMenu; main.addItem(fileItem)
        let editMenu = NSMenu(title: AppL("Edit"))
        for (title, selector, key) in [(AppL("Undo"), Selector(("undo:")), "z"), (AppL("Redo"), Selector(("redo:")), "Z"), (AppL("Cut"), #selector(NSText.cut(_:)), "x"), (AppL("Copy"), #selector(NSText.copy(_:)), "c"), (AppL("Paste"), #selector(NSText.paste(_:)), "v"), (AppL("Select All"), #selector(NSText.selectAll(_:)), "a")] {
            editMenu.addItem(NSMenuItem(title: title, action: selector, keyEquivalent: key))
        }
        let editItem = NSMenuItem(); editItem.submenu = editMenu; main.addItem(editItem)
        let viewMenu = NSMenu(title: AppL("View"))
        for (title, selector) in [(AppL("Open KeyDock"), #selector(openLauncherAction)), (AppL("Clipboard history"), #selector(openClipboardAction)), (AppL("Workspace"), #selector(openWorkspaceAction))] {
            let entry = NSMenuItem(title: title, action: selector, keyEquivalent: ""); entry.target = self; viewMenu.addItem(entry)
        }
        let viewItem = NSMenuItem(); viewItem.submenu = viewMenu; main.addItem(viewItem)
        if safeSmoke {
            let previewMenu = NSMenu(title: AppL("Preview"))
            let demo = NSMenuItem(title: AppL("Sample clipboard history"), action: #selector(openClipboardDemoAction), keyEquivalent: "")
            demo.target = self; previewMenu.addItem(demo)
            if visualReview.allowsChanges {
                for (tag, title) in [(0, AppL("Minimum workspace size")), (1, AppL("Standard workspace size"))] {
                    let entry = NSMenuItem(title: title, action: #selector(resizeReviewWorkspace(_:)), keyEquivalent: "")
                    entry.target = self; entry.tag = tag; previewMenu.addItem(entry)
                }
                for (tag, title) in [(0, AppL("Compact clipboard size")), (1, AppL("Standard clipboard size"))] {
                    let entry = NSMenuItem(title: title, action: #selector(resizeReviewClipboard(_:)), keyEquivalent: "")
                    entry.target = self; entry.tag = tag; previewMenu.addItem(entry)
                }
                let attempts = NSMenuItem(title: AppL("Sample task attempts"), action: #selector(openAttemptDemoAction), keyEquivalent: "")
                attempts.target = self; previewMenu.addItem(attempts)
                let workspaceSample = NSMenuItem(title: AppL("Sample workspace results"), action: #selector(openWorkspaceResultsDemoAction), keyEquivalent: "")
                workspaceSample.target = self; previewMenu.addItem(workspaceSample)
                let samples = NSMenuItem(title: AppL("Visual samples (KeyDock controls)"), action: nil, keyEquivalent: "")
                let presets = NSMenu(title: samples.title)
                for (preset, title) in [(KDVisualReviewPreset.system, AppL("Follow system visuals")), (.contrast, AppL("Higher contrast sample")), (.opaque, AppL("Opaque surface sample")), (.motion, AppL("Reduced motion sample")), (.all, AppL("All visual samples"))] {
                    let entry = NSMenuItem(title: title, action: #selector(visualPresetAction(_:)), keyEquivalent: "")
                    entry.target = self; entry.tag = preset.rawValue; presets.addItem(entry)
                }
                samples.submenu = presets; previewMenu.addItem(samples)
            }
            let previewItem = NSMenuItem(); previewItem.submenu = previewMenu; main.addItem(previewItem)
        }
        let helpMenu = NSMenu(title: AppL("Help"))
        for topic in AppInformationTopic.allCases {
            let entry = NSMenuItem(title: topic.title, action: #selector(openInformationAction(_:)), keyEquivalent: "")
            entry.target = self; entry.representedObject = topic.rawValue; helpMenu.addItem(entry)
        }
        let helpItem = NSMenuItem(); helpItem.submenu = helpMenu; main.addItem(helpItem)
        NSApp.mainMenu = main; NSApp.helpMenu = helpMenu
    }
    #if KEYDOCK_PREVIEW
    /// 只绘制当前合成域中本应用自己的工作区内容，不采集屏幕、其他窗口或外部输入。
    func reviewTaskViews(in directory: URL) {
        let arguments = ProcessInfo.processInfo.arguments
        guard safeSmoke, visualReview.allowsChanges, directory.lastPathComponent == "KeyDock-Smoke",
              arguments.filter({ $0 == "--review-task-views" }).count == 1,
              let flag = arguments.firstIndex(of: "--review-task-views"), flag + 2 < arguments.count,
              let first = UUID(uuidString: arguments[flag + 1]), let second = UUID(uuidString: arguments[flag + 2]),
              first != second else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let deadline = ContinuousClock.now + .seconds(15)
            while !store.isShuttingDown && ![first, second].allSatisfy({ id in store.tasks.contains { $0.id == id } }) {
                guard ContinuousClock.now < deadline else { return }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !store.isShuttingDown else { return }
            let output = directory.deletingLastPathComponent().appendingPathComponent("task-views-" + UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                for id in [first, second] {
                    openWorkspace(.tasks(id))
                    // 等待真实窗口呈现并让 SwiftUI 完成本次选中变化的布局。
                    try await Task.sleep(for: .milliseconds(500))
                    guard !store.isShuttingDown, let window = workspace, window.isVisible,
                          workspaceSession.selectedTaskID == id, let view = window.contentView,
                          view.bounds.width > 0, view.bounds.height > 0 else { return }
                    view.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    guard let pixels = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                    view.cacheDisplay(in: view.bounds, to: pixels)
                    // 语义色随本窗口外观解析；透明区域只合成本窗口底色，不读取桌面背景。
                    guard let source = pixels.cgImage, let rgb = CGColorSpace(name: CGColorSpace.sRGB),
                          let canvas = CGContext(data: nil, width: source.width, height: source.height,
                                                 bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
                    let bounds = CGRect(x: 0, y: 0, width: source.width, height: source.height)
                    view.effectiveAppearance.performAsCurrentDrawingAppearance {
                        canvas.setFillColor(NSColor.windowBackgroundColor.cgColor)
                        canvas.fill(bounds)
                    }
                    canvas.draw(source, in: bounds)
                    guard let composed = canvas.makeImage(),
                          let data = NSBitmapImageRep(cgImage: composed).representation(using: .png, properties: [:]) else { return }
                    try data.write(to: output.appendingPathComponent(id.uuidString + ".png"), options: .withoutOverwriting)
                }
                print("KEYDOCK_REVIEW_TASK_VIEWS " + output.lastPathComponent)
            } catch {
                print("KEYDOCK_REVIEW_TASK_VIEWS_FAILED")
            }
        }
    }
    #endif

    @objc private func resizeReviewWorkspace(_ sender: NSMenuItem) {
        guard safeSmoke, visualReview.allowsChanges, let window = workspace, window.isVisible, sender.tag == 0 || sender.tag == 1 else { return }
        window.setContentSize(sender.tag == 0 ? KDTokens.workspaceMinimumSize : KDTokens.workspaceDefaultSize)
        // 仅自有Preview壳的无正文几何收据；不控制其他应用或改变系统设置。
        if ProcessInfo.processInfo.arguments.contains("--review-fixture-root") {
            let size = window.contentRect(forFrameRect: window.frame).size
            if let data = try? JSONSerialization.data(withJSONObject: ["width": size.width, "height": size.height], options: [.sortedKeys]), let line = String(data: data, encoding: .utf8) {
                print("KEYDOCK_WORKSPACE_LAYOUT " + line)
            }
        }
    }
    @objc private func resizeReviewClipboard(_ sender: NSMenuItem) {
        guard safeSmoke, visualReview.allowsChanges, let panel = clipboardPanel, panel.isVisible,
              let screen = panel.screen ?? NSScreen.main, sender.tag == 0 || sender.tag == 1 else { return }
        var area = screen.visibleFrame
        if sender.tag == 0 {
            let size = CGSize(width: min(640, area.width), height: min(480, area.height))
            area = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        }
        guard let frame = ClipboardPanelLayout.frame(in: area) else { return }
        panel.setFrame(frame, display: true)
        if ProcessInfo.processInfo.arguments.contains("--review-fixture-root"),
           let data = try? JSONSerialization.data(withJSONObject: ["width": frame.width, "height": frame.height], options: [.sortedKeys]),
           let line = String(data: data, encoding: .utf8) { print("KEYDOCK_CLIPBOARD_LAYOUT " + line) }
    }
    @objc private func openWorkspaceResultsDemoAction() {
        #if KEYDOCK_PREVIEW
        guard safeSmoke, visualReview.allowsChanges, !store.isShuttingDown,
              let id = UUID(uuidString: "ED000000-0000-4000-8000-000000000001") else { return }
        var result = DesktopWorkspaceRunResult(entryIDs: (0..<3).map { _ in UUID() })
        result.entries[0].launch = .notRequired; result.entries[0].focus = .confirmed; result.entries[0].layout = .confirmed
        result.entries[1].launch = .confirmed; result.entries[1].focus = .confirmed; result.entries[1].layout = .unknown
        var task = RunningTaskItem(id: id, title: AppL("Sample workspace results"), state: .interrupted, finishedAt: Date())
        task.desktopWorkspaceResult = result
        task.desktopWorkspaceLabels = Dictionary(uniqueKeysWithValues: zip(result.entries.map(\.entryID), [AppL("Browser sample"), AppL("Editor sample"), AppL("Notes sample")]))
        store.tasks.removeAll { $0.id == id }; store.tasks.insert(task, at: 0)
        openWorkspace(.tasks(id))
        #endif
    }
    @objc private func openAttemptDemoAction() {
        #if KEYDOCK_PREVIEW
        guard safeSmoke, visualReview.allowsChanges, !store.isShuttingDown, !workspaceSession.hasPendingOrDismissingModal else { return }
        // 隔离Preview里也走真正的保存／执行入口；仅固定printf和纯文本变换，无外部服务或桌面上下文。
        let command = SavedCommand(name: "Synthetic printf attempt", executable: "/usr/bin/printf", arguments: ["Synthetic previous CLI result"], workingDirectory: FileManager.default.temporaryDirectory.path)
        if store.saveCommand(command) { store.runCommand(command) }
        let workflow = store.configuration.workflows.first { $0.name == "Synthetic uppercase attempt" }
            ?? .init(name: "Synthetic uppercase attempt", steps: [.init(operation: .transform(.uppercase))])
        guard store.saveWorkflow(workflow), let current = store.configuration.workflows.first(where: { $0.id == workflow.id }),
              let id = store.runWorkflow(current, input: "Synthetic previous workflow input") else { return }
        openWorkspace(.tasks(id))
        #endif
    }
    @objc private func openClipboardDemoAction() { loadClipboardDemo() }
    @objc private func visualPresetAction(_ sender: NSMenuItem) {
        guard safeSmoke, visualReview.allowsChanges, !store.isShuttingDown, let preset = KDVisualReviewPreset(rawValue: sender.tag) else { return }
        visualReview.select(preset)
    }
    func loadClipboardDemo() {
        guard safeSmoke, !store.isShuttingDown else { return }
        Task { [weak self] in
            guard let self else { return }
            for text in ["KeyDock clipboard demo\nSearch with arrow keys. Copy with Command-Return.\nSynthetic text only.", "会议摘要示例\n核对快捷键、窗口控制与中英文界面。\n这是一段合成验收文本。", "https://example.com/search?q=KeyDock"] {
                _ = try? await store.clipboardStore.insert(text: text, source: "KeyDock Synthetic Demo")
            }
            guard !store.isShuttingDown else { return }
            presentClipboard()
        }
    }
    @objc private func openLauncherAction() { presentLauncher() }
    @objc private func openClipboardAction() { presentClipboard() }
    @objc private func openSettingsAction() { openSettings(settingsSession.pane) }
    @objc private func openWorkspaceAction() { openWorkspace() }
    @objc private func newAITaskAction() {
        guard !blockingReviewOwnsKeyboard, !informationWindows.ownsKeyWindow else { return }
        workspaceSession.createDraft(in: store); openWorkspace()
    }
    @objc private func newCommandAction() { settingsSession.beginNewCommand() }
    @objc private func newAIAction() { settingsSession.beginNewAction() }
    @objc private func runCurrentAction() {
        guard store.canCommitCurrentInput, !informationWindows.ownsKeyWindow else { return }
        if workspaceSheetOwnsKeyboard, workspaceSession.hasActiveCommandPreparation { workspaceSession.submitCommandPreparation(in: store); return }
        guard !blockingReviewOwnsKeyboard else { return }
        if NSApp.keyWindow === clipboardPanel { clipboardSession.commitAlternate() }
        else if NSApp.keyWindow === workspace, workspaceSession.page == .agent { runAgentAction() }
        else if NSApp.keyWindow === workspace, workspaceSession.page == .workflows { runWorkflowAction() }
        else { runAIAction() }
    }
    @objc private func runAIAction() { store.runAIFromInput(keyboardDraft) }
    @objc private func runAgentAction() {
        guard store.canCommitCurrentInput, NSApp.keyWindow === workspace, workspaceSession.page == .agent else { return }
        workspaceSession.runAgentWorkspace(in: store)
    }
    @objc private func runWorkflowAction() {
        guard store.canCommitCurrentInput, NSApp.keyWindow === workspace, workspaceSession.page == .workflows else { return }
        workspaceSession.runWorkflowWorkspace(in: store)
    }
    @objc private func stopCurrentTaskAction() { if let id = keyboardCancellationID { store.cancelTask(id) } }
    @objc private func openAboutAction() { openSettings(.about) }
    @objc private func closeWindowAction() {
        if NSApp.keyWindow === clipboardPanel { dismissClipboard(restore: true) }
        else if NSApp.keyWindow === launcher { dismissLauncher(restore: true) }
        else { NSApp.keyWindow?.performClose(nil) }
    }
    @objc private func quitAction() { NSApp.terminate(nil) }
    private func focusBlockingReview() -> Bool {
        let owner: NSWindow?
        if launcherSession.ownsDraftCloseReview { owner = launcher }
        else if workspaceSession.ownsTaskMaterialReview { owner = workspace }
        else { return false }
        if var target = owner {
            while let child = target.attachedSheet, child.isVisible { target = child }
            NSApp.activate(ignoringOtherApps: true); target.makeKeyAndOrderFront(nil)
        }
        return true
    }
    private func installShortcuts(configuration: AppConfiguration) throws {
        guard !store.isShuttingDown else { throw HotkeyRegistrationError(status: -50) }
        let entries = ShortcutPlan.entries(configuration)
        let definitions = entries.map { entry in
            HotkeyDefinition(id: entry.id, binding: entry.binding) { [weak self] in
                guard let self else { return }
                if self.focusBlockingReview() { return }
                if entry.commandID == "utility.clipboard" { self.presentClipboard() }
                else if let command = entry.commandID, command.hasPrefix("desktop-workspace.") { self.store.performDesktopWorkspaceShortcut(id: command) }
                else if let command = entry.commandID, self.store.isDesktopCommand(command) { self.store.desktopShortcut(command) }
                else if entry.commandID == "utility.desktop-workspaces" { self.store.performCommand(id: "utility.desktop-workspaces") }
                else if let command = entry.commandID, command.hasPrefix("workflow.") {
                    self.revokeDesktopInvocations(); self.dismissClipboard(restore: false); self.dismissLauncher(restore: false)
                    self.store.performWorkflowShortcut(id: command)
                }
                else if let command = entry.commandID, self.store.isParameterCommandShortcut(command) {
                    guard let invocation = self.store.prepareShortcutInvocation(id: command) else { return }
                    self.revokeDesktopInvocations(); self.dismissClipboard(restore: false); self.dismissLauncher(restore: false)
                    self.originalIdentity = nil
                    self.store.performCommand(invocation)
                }
                else if let command = entry.commandID, self.store.isSavedToolShortcut(command) {
                    guard let invocation = self.store.prepareSavedToolShortcut(id: command) else { return }
                    self.revokeDesktopInvocations(); self.dismissClipboard(restore: false); self.dismissLauncher(restore: false)
                    // 三类工具不需要原目标；复制完成后的通用dismiss也不能恢复旧Launcher目标。
                    self.originalIdentity = nil
                    self.store.performCommand(invocation)
                }
                else if let command = entry.commandID { self.presentLauncher(commandID: command) }
                else if self.launcher?.isKeyWindow == true { self.dismissLauncher(restore: true) }
                else { self.presentLauncher() }
            }
        }
        do { try hotkeys.replace(definitions); store.shortcutsUnavailable = false }
        catch {
            // 恢复已提交配置失败时，不能把刚刚注册的新配置继续留在 OS 中。
            if entries == ShortcutPlan.entries(store.configuration) { hotkeys.invalidate() }
            store.shortcutsUnavailable = hotkeys.isUnavailable
            throw error
        }
    }
    func deactivate() {
        if launcher?.isVisible == true, !launcherSession.ownsDraftCloseReview, launcher?.attachedSheet == nil { dismissLauncher(restore: false) }
        if clipboardPanel?.isVisible == true && clipboardPaste == nil { dismissClipboard(restore: false) }
    }
    func windowDidChangeScreen(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === launcher { scheduleLauncherLayout() }
        if let window = notification.object as? NSWindow, window === clipboardPanel { constrainClipboardPanel() }
    }
    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === launcher, window.isVisible,
              abs(window.frame.height-launcherLayout.currentHeight) > 0.5 else { return }
        launcherLayout.synchronizeActualHeight(window.frame.height)
        scheduleLauncherLayout()
    }
    func windowDidResignKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === clipboardPanel {
            if clipboardPanel?.isVisible == true && clipboardPaste == nil { dismissClipboard(restore: false) }
            return
        }
        guard let window = notification.object as? NSWindow, window === launcher,
              !launcherSession.actionsVisible, !launcherSession.ownsDraftCloseReview, window.attachedSheet == nil else { return }
        dismissLauncher(restore: false)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === workspace { workspaceSession.setVisible(false, in: store) }
        if sender === launcher { dismissLauncher(restore: true); return false }
        if sender === clipboardPanel { dismissClipboard(restore: true); return false }
        if sender === settings { settingsSession.apiKey = ""; settingsSession.setVisible(false) }
        return true
    }
    private func openInformation(_ topic: AppInformationTopic) {
        guard !store.isShuttingDown else { return }
        if launcherSession.ownsDraftCloseReview { _ = focusBlockingReview(); return }
        let sourceScreen = NSApp.keyWindow?.screen
        dismissClipboard(restore: false); dismissLauncher(restore: false)
        informationWindows.open(topic, preferredScreen: sourceScreen)
    }
    @objc private func openInformationAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let topic = AppInformationTopic(rawValue: raw) else { return }
        openInformation(topic)
    }
    func beginShutdown() { settingsSession.invalidateCommandEditor(); workspaceSession.invalidateCommandPreparation(); informationWindows.beginShutdown(); workspaceSession.scheduleEditorBeginShutdown(); settingsSession.invalidateSettingsSummaryExport(); settingsSession.invalidateConfigurationExport(); settingsSession.invalidateSourceRemoval(); workspaceSession.invalidateSourceRemoval(); workspaceSession.invalidateAttemptPreparation(); dismissClipboard(restore: false); hotkeys.suspend(); store.shutdown() }
    func prepareForQuit() async { await informationWindows.shutdownAndWait(); await workspaceSession.waitForScheduleEditorShutdown(); await store.shutdownAndWait() }
    func shutdown() {
        informationWindows.beginShutdown()
        workspaceSession.scheduleEditorBeginShutdown()
        if let observer = clipboardActivationObserver { NSWorkspace.shared.notificationCenter.removeObserver(observer) }; clipboardActivationObserver = nil
        settingsSession.invalidateCommandEditor()
        hotkeys.shutdown(); store.shutdown(); settingsSession.apiKey = ""; settingsSession.invalidateSettingsSummaryExport(); settingsSession.invalidateConfigurationExport(); settingsSession.invalidateSourceRemoval(); workspaceSession.invalidateSourceRemoval(); workspaceSession.invalidateCommandPreparation()
    }
}

func AppL(_ key: String) -> String { KDLocalizer.string(key, bundle: .main) }

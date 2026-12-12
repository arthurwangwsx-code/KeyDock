import AppKit
import SwiftUI
import WorkbenchFeature

/// 组合根持有最多三个只读窗口；隐藏后复用，worker仍归原会话收口。
@MainActor final class AppInformationWindows: NSObject, NSWindowDelegate {
    private struct Entry { let window: NSWindow; let session: AppInformationSession }
    private var entries: [AppInformationTopic: Entry] = [:]
    private var closed = false
    private var screenObserver: NSObjectProtocol?
    var ownsKeyWindow: Bool { entries.values.contains { $0.window === NSApp.keyWindow } }
    override init() {
        super.init()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                for entry in self.entries.values where entry.window.isVisible && !entry.window.isMiniaturized {
                    self.fitOnScreen(entry.window, preferred: NSScreen.main)
                }
            }
        }
    }

    func open(_ topic: AppInformationTopic, preferredScreen: NSScreen? = nil) {
        guard !closed else { return }
        let anchor = preferredScreen ?? NSApp.keyWindow?.screen ?? NSScreen.main
        let entry: Entry
        if let existing = entries[topic] { entry = existing }
        else {
            let session = AppInformationSession(topic: topic)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 600),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.delegate = self
            let hosting = NSHostingController(rootView: AppInformationView(session: session) { [weak window] in window?.performClose(nil) })
            hosting.sizingOptions = []; hosting.sceneBridgingOptions = []
            window.contentViewController = hosting; window.contentMinSize = NSSize(width: 480, height: 360)
            // 安装controller会按其当前view尺寸重设窗口；AppKit在安装完成后恢复阅读尺寸。
            window.setContentSize(NSSize(width: 680, height: 600))
            if let frame = anchor?.visibleFrame { window.setFrameOrigin(NSPoint(x: frame.midX - window.frame.width / 2, y: frame.midY - window.frame.height / 2)) }
            else { window.center() }
            entry = Entry(window: window, session: session); entries[topic] = entry
        }
        entry.window.title = topic.title + " — KeyDock"
        fitOnScreen(entry.window, preferred: anchor)
        entry.session.show()
        if entry.window.isMiniaturized { entry.window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true); entry.window.makeKeyAndOrderFront(nil)
    }
    func refreshLanguage() {
        for (topic, entry) in entries { entry.window.title = topic.title + " — KeyDock"; entry.session.refreshLanguage() }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        entries.values.first { $0.window === sender }?.session.hide()
        return true
    }
    func beginShutdown() {
        closed = true
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }; screenObserver = nil
        for entry in entries.values { entry.session.beginShutdown(); entry.window.orderOut(nil) }
    }
    func shutdownAndWait() async {
        beginShutdown()
        for entry in entries.values { await entry.session.shutdownAndWait() }
    }
    private func fitOnScreen(_ window: NSWindow, preferred: NSScreen?) {
        let screens = NSScreen.screens
        var screen: NSScreen?, bestArea: CGFloat = 0
        for candidate in screens {
            let intersection = NSIntersectionRect(candidate.visibleFrame, window.frame)
            let area = intersection.width * intersection.height
            if area > bestArea || (area > 0 && area == bestArea && candidate === window.screen) {
                screen = candidate; bestArea = area
            }
        }
        if screen == nil { screen = screens.first { $0 === preferred } ?? NSScreen.main ?? screens.first }
        guard let screen else { return }
        let visible = screen.visibleFrame
        var frame = window.frame
        let minimum = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).size
        // 保留用户尺寸，同时修复过小的复用窗口；屏幕较小时仍以实际可见范围为上限。
        frame.size.width = min(max(frame.width, minimum.width), visible.width)
        frame.size.height = min(max(frame.height, minimum.height), visible.height)
        frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
        frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        if frame != window.frame { window.setFrame(frame, display: false) }
    }
}

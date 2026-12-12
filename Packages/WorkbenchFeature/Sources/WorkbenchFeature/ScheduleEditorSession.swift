import Foundation
import Combine
import AutomationCore
import ExecutionCore

@MainActor final class ScheduleReviewPresentation: ObservableObject, Identifiable {
    enum Kind { case enable(fingerprint: String, text: String), remove, acknowledge }
    let id = UUID()
    let snapshot: ScheduleSnapshot
    let kind: Kind
    @Published var closed = false
    var appeared = false
    init(snapshot: ScheduleSnapshot, kind: Kind) { self.snapshot = snapshot; self.kind = kind }
}

/// 计划表单属于窗口会话；切模式不创建第二份定义，也不丢失失败的编辑身份。
@MainActor final class ScheduleEditorSession: ObservableObject {
    @Published var name = ""
    @Published var workflowID: UUID?
    @Published var daily = false
    @Published var minutes = 60
    @Published var hour = 9
    @Published var minute = 0
    @Published var timeZone = TimeZone.current.identifier
    @Published private(set) var editing: ScheduleSnapshot?
    @Published private(set) var review: ScheduleReviewPresentation?
    @Published private(set) var isSaving = false
    private let lifetime = OwnedTaskLifetime()
    private var closed = false
    func edit(_ value: ScheduleSnapshot) {
        guard !closed, !isSaving, review == nil else { return }
        editing = value; name = value.definition.name; workflowID = value.definition.workflowID
        switch value.definition.trigger {
        case .interval(let seconds): daily = false; minutes = min(10_080, max(1, Int(seconds / 60)))
        case .daily(let h, let m, let zone): daily = true; hour = h; minute = m; timeZone = zone
        }
    }
    func cancelEditing() {
        guard !isSaving else { return }
        editing = nil; name = ""; workflowID = nil
    }
    func save(in store: WorkbenchModel) {
        guard !closed, !isSaving, review == nil, !store.scheduleBusy, !store.isShuttingDown, let workflowID else { return }
        let name = name, editing = editing
        let trigger: ScheduleTrigger = daily ? .daily(hour: hour, minute: minute, timeZoneID: timeZone) : .interval(seconds: Double(minutes) * 60)
        isSaving = true
        lifetime.start(onCompletion: { [weak self] in self?.isSaving = false }) { [weak self, weak store] in
            guard let self, let store else { return }
            let succeeded: Bool
            if let editing { succeeded = await store.editSchedule(editing, name: name, workflowID: workflowID, trigger: trigger) }
            else { succeeded = await store.addSchedule(name: name, workflowID: workflowID, trigger: trigger) }
            if succeeded, !self.closed { self.editing = nil; self.name = ""; self.workflowID = nil }
        }
    }
    func present(_ snapshot: ScheduleSnapshot, kind: ScheduleReviewPresentation.Kind) {
        guard !closed, !isSaving, review == nil else { return }
        review = .init(snapshot: snapshot, kind: kind)
    }
    func cancelReview(_ id: UUID? = nil) {
        guard let current = review, id == nil || current.id == id else { return }
        if current.appeared { current.closed = true } else { review = nil }
    }
    func didDismiss(_ id: UUID) { if review?.id == id { review = nil } }
    func confirm(_ id: UUID, in store: WorkbenchModel) {
        guard !closed, !isSaving, !store.isShuttingDown, !store.scheduleBusy, let current = review, current.id == id, !current.closed else { return }
        // 接纳后立即使按钮失效，真正执行仍使用审阅时的snapshot与fingerprint。
        current.closed = true
        isSaving = true
        lifetime.start(onCompletion: { [weak self] in self?.isSaving = false }) { [weak store] in
            guard let store else { return }
            switch current.kind {
            case .enable(let fingerprint, _): await store.setSchedule(current.snapshot, enabled: true, approvedFingerprint: fingerprint)
            case .remove: await store.removeSchedule(current.snapshot)
            case .acknowledge: await store.acknowledgeSchedule(current.snapshot)
            }
        }
    }
    func disable(_ snapshot: ScheduleSnapshot, in store: WorkbenchModel) {
        guard !closed, !isSaving, review == nil, !store.isShuttingDown, !store.scheduleBusy else { return }
        isSaving = true
        lifetime.start(onCompletion: { [weak self] in self?.isSaving = false }) { [weak store] in
            guard let store else { return }
            await store.setSchedule(snapshot, enabled: false)
        }
    }
    func beginShutdown() { closed = true; cancelReview(); lifetime.close() }
    func shutdownAndWait() async { beginShutdown(); await lifetime.shutdownAndWait() }
    func waitForOperations() async {
        // 不关闭会话，供确定性行为验证等待现有操作。
        while lifetime.activeCount > 0 { await Task.yield() }
    }
}

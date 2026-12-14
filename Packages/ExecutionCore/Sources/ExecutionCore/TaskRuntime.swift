import Foundation

/// 仅拥有worker生命周期；任务状态、会话预算与持久回执仍由原宿主管理。
@MainActor public final class TaskRuntime {
    public struct Ticket: Hashable, Sendable {
        public let taskID: UUID
        private let birth: UUID
        fileprivate init(taskID: UUID) { self.taskID = taskID; birth = UUID() }
    }

    public enum CancellationPolicy: Sendable {
        case cooperative
        // Process消费者必须读到真实结束，不能用取消AsyncStream消费代替进程drain。
        case process(@MainActor @Sendable () async -> Void)
        case desktop(@MainActor @Sendable () -> Void)
        // 只有实际提交回调才能转为不可撤回；此前取消仍阻止提交。
        case terminal
    }

    @MainActor private final class Entry {
        let ticket: Ticket
        let cancellation: CancellationPolicy
        var worker: Task<Void, Never>?
        var cancellationWorker: Task<Void, Never>?
        var cleanupWorkers: [Task<Void, Never>] = []
        var completionRevision = 0
        var cancellationRequested = false
        var irrevocable = false
        var waiters: [CheckedContinuation<Void, Never>] = []
        init(ticket: Ticket, cancellation: CancellationPolicy) {
            self.ticket = ticket; self.cancellation = cancellation
        }
    }

    private var entries: [UUID: Entry] = [:]
    private var closed = false
    public init() {}
    public var activeIDs: Set<UUID> { Set(entries.keys) }
    public var activeCount: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }
    public func contains(_ id: UUID) -> Bool { entries[id] != nil }
    public func isAttached(_ id: UUID) -> Bool { entries[id]?.worker != nil }
    public func ticket(for id: UUID) -> Ticket? { entries[id]?.ticket }
    public func isCurrent(_ ticket: Ticket) -> Bool { entries[ticket.taskID]?.ticket == ticket }
    public func tickets(for ids: Set<UUID>) -> [Ticket] { ids.compactMap { entries[$0]?.ticket } }
    public func isCancellationRequested(_ ticket: Ticket) -> Bool {
        guard let entry = entries[ticket.taskID], entry.ticket == ticket else { return true }
        return entry.cancellationRequested
    }
    public func checkCancellation(_ ticket: Ticket) throws {
        guard !isCancellationRequested(ticket) else { throw CancellationError() }
        try Task.checkCancellation()
    }

    /// 在任何Published更新或外部回调之前登记；同UUID必须等旧birth真实收口。
    public func register(id: UUID, cancellation: CancellationPolicy) -> Ticket? {
        guard !closed, entries[id] == nil else { return nil }
        let ticket = Ticket(taskID: id)
        entries[id] = Entry(ticket: ticket, cancellation: cancellation)
        return ticket
    }

    /// 已取消的晚挂载仍进入宿主收尾路径，但在执行前立即得到取消策略。
    @discardableResult public func start(_ ticket: Ticket, _ operation: @escaping @MainActor @Sendable () async -> Void) -> Bool {
        guard let entry = entries[ticket.taskID], entry.ticket == ticket, entry.worker == nil else { return false }
        let worker = Task { await operation() }
        entry.worker = worker
        if entry.cancellationRequested { applyCancellation(entry, attaching: true) }
        // 观察真实Task返回；UI终态、宿主释放预算或调用者取消等待都不能提前移除此票据。
        Task { [weak self] in
            await worker.value
            while true {
                let revision = entry.completionRevision
                await entry.cancellationWorker?.value
                for cleanup in entry.cleanupWorkers { await cleanup.value }
                if revision == entry.completionRevision { self?.retire(entry); return }
            }
        }
        return true
    }

    /// 宿主保留回执owner；它异步释放保护的任务也必须在同一birth内真实收口。
    @discardableResult public func join(_ ticket: Ticket, cleanup: Task<Void, Never>) -> Bool {
        guard let entry = entries[ticket.taskID], entry.ticket == ticket else { return false }
        entry.cleanupWorkers.append(cleanup); entry.completionRevision += 1
        return true
    }

    @discardableResult public func cancel(_ id: UUID) -> Bool {
        guard let ticket = entries[id]?.ticket else { return false }
        return cancel(ticket)
    }
    @discardableResult public func cancel(_ ticket: Ticket) -> Bool {
        guard let entry = entries[ticket.taskID], entry.ticket == ticket, !entry.irrevocable else { return false }
        guard !entry.cancellationRequested else { return true }
        // 必须先记账，再调用可能同步重入的desktop撤权回调。
        entry.cancellationRequested = true
        applyCancellation(entry, attaching: false)
        return true
    }
    @discardableResult public func markIrrevocable(_ ticket: Ticket) -> Bool {
        guard let entry = entries[ticket.taskID], entry.ticket == ticket,
              !entry.cancellationRequested, case .terminal = entry.cancellation else { return false }
        entry.irrevocable = true
        return true
    }

    private func applyCancellation(_ entry: Entry, attaching: Bool) {
        switch entry.cancellation {
        case .cooperative, .terminal: entry.worker?.cancel()
        case .desktop(let revoke): revoke(); entry.worker?.cancel()
        case .process(let cancel):
            // 取消可早于runner注册。晚挂载再次通知runner，同时取消尚未执行的宿主任务。
            // 已在执行的消费者不取消，仍负责收取finished与真实进程完成屏障。
            if attaching { entry.worker?.cancel() }
            let previous = entry.cancellationWorker
            entry.completionRevision += 1
            entry.cancellationWorker = Task { await previous?.value; await cancel() }
        }
    }

    private func retire(_ entry: Entry) {
        guard entries[entry.ticket.taskID] === entry else { return }
        entries[entry.ticket.taskID] = nil
        let waiters = entry.waiters; entry.waiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    /// 绑定birth等待；未attach的登记也受保护，旧快照不会等待同UUID的新任务。
    public func wait(for tickets: [Ticket]) async {
        for ticket in tickets {
            await withCheckedContinuation { continuation in
                guard let entry = entries[ticket.taskID], entry.ticket == ticket else { continuation.resume(); return }
                entry.waiters.append(continuation)
            }
        }
    }
    public func close() {
        closed = true
        for ticket in entries.values.map(\.ticket) { cancel(ticket) }
    }
    public func drain() async {
        while let ticket = entries.values.first?.ticket { await wait(for: [ticket]) }
    }
}

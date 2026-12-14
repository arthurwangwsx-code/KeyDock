import Foundation
import Testing
@testable import ExecutionCore

@MainActor private final class RuntimeDrainGate {
    var entered = false
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        entered = true
        if open { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        open = true
        let pending = waiters; waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) @MainActor struct TaskRuntimeTests {
    private enum ProbeError: Error { case timeout }
    private func eventually(_ predicate: @MainActor () -> Bool) async throws {
        let limit = ContinuousClock.now.advanced(by: .seconds(5))
        while !predicate() {
            guard ContinuousClock.now < limit else { throw ProbeError.timeout }
            await Task.yield()
        }
    }

    @Test func cancellationBeforeAttachStillRunsCleanupWithoutAnEffect() async throws {
        let runtime = TaskRuntime(), id = UUID()
        let ticket = try #require(runtime.register(id: id, cancellation: .cooperative))
        #expect(runtime.contains(id) && !runtime.isAttached(id))
        #expect(runtime.cancel(ticket))
        var effects = 0, cleanup = 0
        #expect(runtime.start(ticket) {
            if !Task.isCancelled { effects += 1 }
            cleanup += 1
        })
        await runtime.wait(for: [ticket])
        #expect(effects == 0 && cleanup == 1 && runtime.isEmpty)
    }

    @Test func quitAndCancelledWaiterStillWaitForLateAttachedNonCooperativeWorker() async throws {
        let runtime = TaskRuntime(), gate = RuntimeDrainGate(), id = UUID()
        let ticket = try #require(runtime.register(id: id, cancellation: .cooperative))
        runtime.close()
        var waiting = false, drained = false, sawCancellation = false
        let waiter = Task { waiting = true; await runtime.drain(); drained = true }
        try await eventually { waiting }
        waiter.cancel()
        #expect(!drained && runtime.contains(id))
        #expect(runtime.start(ticket) { sawCancellation = Task.isCancelled; await gate.wait() })
        try await eventually { gate.entered }
        #expect(sawCancellation && !drained && runtime.activeCount == 1)
        #expect(runtime.register(id: UUID(), cancellation: .cooperative) == nil)
        gate.release(); await waiter.value
        #expect(drained && runtime.isEmpty)
    }

    @Test func desktopRevocationIsSynchronousAndReentrantCancellationIsIdempotent() async throws {
        let runtime = TaskRuntime(), gate = RuntimeDrainGate(), id = UUID()
        var revoked = 0
        let ticket = try #require(runtime.register(id: id, cancellation: .desktop {
            revoked += 1
            runtime.cancel(id)
        }))
        #expect(runtime.start(ticket) { await gate.wait() })
        try await eventually { gate.entered }
        #expect(runtime.cancel(ticket) && revoked == 1)
        #expect(runtime.cancel(ticket) && revoked == 1 && runtime.contains(id))
        gate.release(); await runtime.wait(for: [ticket])
        #expect(runtime.isEmpty)
    }

    @Test func processCancellationKeepsConsumerAndCancellationWorkerUntilBothDrain() async throws {
        let runtime = TaskRuntime(), consumer = RuntimeDrainGate(), cancellation = RuntimeDrainGate(), id = UUID()
        var ended = false, consumerWasCancelled = false
        let ticket = try #require(runtime.register(id: id, cancellation: .process { await cancellation.wait() }))
        #expect(runtime.start(ticket) {
            await consumer.wait()
            consumerWasCancelled = Task.isCancelled
            ended = true
        })
        try await eventually { consumer.entered }
        #expect(runtime.cancel(ticket))
        try await eventually { cancellation.entered }
        consumer.release()
        try await eventually { ended }
        #expect(!consumerWasCancelled && runtime.contains(id))
        #expect(runtime.register(id: id, cancellation: .cooperative) == nil)
        var waiting = false, drained = false
        let waiter = Task { waiting = true; await runtime.wait(for: [ticket]); drained = true }
        try await eventually { waiting }
        #expect(!drained)
        cancellation.release(); await waiter.value
        #expect(drained && runtime.isEmpty)
    }

    @Test func processCancellationBeforeAttachIsRememberedAndNoDispatchOccurs() async throws {
        let runtime = TaskRuntime(), id = UUID()
        var cancellationCalls = 0, dispatches = 0, sawCancellation = false
        let ticket = try #require(runtime.register(id: id, cancellation: .process { cancellationCalls += 1 }))
        #expect(runtime.cancel(ticket))
        #expect(runtime.start(ticket) {
            do { try runtime.checkCancellation(ticket); dispatches += 1 }
            catch { sawCancellation = error is CancellationError }
        })
        await runtime.wait(for: [ticket])
        #expect(sawCancellation && dispatches == 0 && cancellationCalls == 2 && runtime.isEmpty)
    }

    @Test func oldBirthCannotCancelAttachOrWaitForReusedUUID() async throws {
        let runtime = TaskRuntime(), id = UUID(), gate = RuntimeDrainGate()
        let old = try #require(runtime.register(id: id, cancellation: .cooperative))
        #expect(runtime.start(old) {})
        await runtime.wait(for: [old])
        let current = try #require(runtime.register(id: id, cancellation: .cooperative))
        #expect(current != old && runtime.ticket(for: id) == current)
        var unexpectedEffects = 0
        #expect(!runtime.start(old) { unexpectedEffects += 1 })
        #expect(!runtime.cancel(old) && !runtime.markIrrevocable(old))
        #expect(runtime.start(current) { await gate.wait() })
        #expect(!runtime.start(current) { unexpectedEffects += 1 })
        await runtime.wait(for: [old, old])
        #expect(runtime.contains(id) && !runtime.isCancellationRequested(current) && unexpectedEffects == 0)
        gate.release(); await runtime.wait(for: [current, current])
        #expect(runtime.isEmpty)
    }

    @Test func terminalIsCancellableOnlyBeforeItsSubmissionBoundary() async throws {
        let runtime = TaskRuntime(), gate = RuntimeDrainGate()
        let rejected = try #require(runtime.register(id: UUID(), cancellation: .terminal))
        #expect(runtime.cancel(rejected) && !runtime.markIrrevocable(rejected))
        let rejectedStarted = runtime.start(rejected) { #expect(Task.isCancelled) }
        #expect(rejectedStarted)
        await runtime.wait(for: [rejected])
        let committed = try #require(runtime.register(id: UUID(), cancellation: .terminal))
        var cancelled = false, ended = false
        let committedStarted = runtime.start(committed) {
            #expect(runtime.markIrrevocable(committed))
            await gate.wait(); cancelled = Task.isCancelled; ended = true
        }
        #expect(committedStarted)
        try await eventually { gate.entered }
        #expect(!runtime.cancel(committed))
        runtime.close()
        #expect(runtime.contains(committed.taskID) && !ended)
        gate.release(); await runtime.drain()
        #expect(ended && !cancelled && runtime.isEmpty)
    }

    @Test func completedWorkersLeaveNoRuntimeHistory() async throws {
        let runtime = TaskRuntime()
        for _ in 0..<20 {
            let ticket = try #require(runtime.register(id: UUID(), cancellation: .cooperative))
            #expect(runtime.start(ticket) {})
            await runtime.wait(for: [ticket])
            #expect(runtime.activeCount == 0 && runtime.activeIDs.isEmpty)
        }
    }

    @Test func lateOwnerCleanupKeepsItsBirthAndRejectsUUIDReuseUntilItReturns() async throws {
        let runtime = TaskRuntime(), id = UUID(), cleanupGate = RuntimeDrainGate()
        defer { cleanupGate.release() }
        let ticket = try #require(runtime.register(id: id, cancellation: .cooperative))
        var workerEnded = false, cleanupEnded = false, drained = false, waiting = false
        let started = runtime.start(ticket) {
            let cleanup = Task { await cleanupGate.wait(); cleanupEnded = true }
            #expect(runtime.join(ticket, cleanup: cleanup))
            workerEnded = true
        }
        #expect(started)
        try await eventually { workerEnded && cleanupGate.entered }
        let waiter = Task { waiting = true; await runtime.wait(for: [ticket]); drained = true }
        try await eventually { waiting }
        waiter.cancel()
        #expect(!drained && !cleanupEnded && runtime.contains(id))
        #expect(runtime.register(id: id, cancellation: .cooperative) == nil)
        cleanupGate.release(); await waiter.value
        #expect(drained && cleanupEnded && runtime.isEmpty)
        let next = try #require(runtime.register(id: id, cancellation: .cooperative))
        #expect(next != ticket && !runtime.cancel(ticket))
        #expect(runtime.start(next) {})
        await runtime.wait(for: [next])
    }
}

import Foundation
import Testing
import ExecutionCore
@testable import WorkbenchFeature

@MainActor private final class RuntimeHostGate {
    var entered = false
    private var open = false
    private var continuation: CheckedContinuation<Void, Never>?
    func wait() async {
        entered = true
        if open { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func release() { open = true; continuation?.resume(); continuation = nil }
}

@Suite(.serialized, .timeLimit(.minutes(1))) @MainActor struct TaskRuntimeHostTests {
    @Test func oldBirthAndDuplicateFinishCannotReleaseTheCurrentReservation() async throws {
        let fixture = try RetentionFixture(), store = fixture.store, id = UUID()
        defer { Task { await fixture.cleanup() } }
        #expect(store.reserveExecution(id))
        let old = try #require(store.taskRuntime.register(id: id, cancellation: .cooperative))
        #expect(store.taskRuntime.start(old) { store.finishExecutionReservation(id, worker: old) })
        await store.taskRuntime.wait(for: [old])
        #expect(store.reserveExecution(id))
        let current = try #require(store.taskRuntime.register(id: id, cancellation: .cooperative))
        store.cancelledTaskIDs.insert(id)
        store.finishExecutionReservation(id, worker: old)
        store.finishExecutionReservation(id)
        #expect(store.executionReservations.contains(id) && store.cancelledTaskIDs.contains(id))
        #expect(store.taskRuntime.isCurrent(current) && !store.reserveExecution(id))
        #expect(store.taskRuntime.start(current) {
            store.finishExecutionReservation(id, worker: current)
            store.finishExecutionReservation(id, worker: current)
        })
        await store.taskRuntime.wait(for: [current])
        #expect(!store.executionReservations.contains(id) && !store.cancelledTaskIDs.contains(id))
        await fixture.cleanup()
    }

    @Test func completedUIAndReleasedBudgetStillProtectHistoryUntilTheWorkerReturns() async throws {
        let fixture = try RetentionFixture(limits: .init(tasks: 1)), store = fixture.store
        let id = UUID(), gate = RuntimeHostGate()
        defer { gate.release(); Task { await fixture.cleanup() } }
        #expect(store.reserveExecution(id))
        let ticket = try #require(store.taskRuntime.register(id: id, cancellation: .cooperative))
        store.tasks.insert(.init(id: id, title: "Synthetic generic worker", state: .running), at: 0)
        #expect(store.taskRuntime.start(ticket) {
            store.updateTask(id, state: .completed, finished: true)
            store.finishExecutionReservation(id, worker: ticket)
            await gate.wait()
        })
        try await storeEventually { gate.entered }
        #expect(!store.executionReservations.contains(id) && store.taskRuntime.contains(id))
        #expect(store.protectedTaskIDs.contains(id) && !store.makeSessionRoom(taskSlots: 1))
        await store.clearFinishedHistory()
        #expect(store.tasks.contains { $0.id == id })
        gate.release(); await store.taskRuntime.wait(for: [ticket])
        await store.clearFinishedHistory()
        #expect(!store.tasks.contains { $0.id == id } && store.taskRuntime.isEmpty)
        await fixture.cleanup()
    }

    @Test func closingADraftWaitsForItsRegisteredButNotYetAttachedWorker() async throws {
        let fixture = try RetentionFixture(), store = fixture.store, gate = RuntimeHostGate()
        defer { gate.release(); Task { await fixture.cleanup() } }
        let id = UUID(), draft = store.createDraft(input: "Synthetic late attach")
        #expect(store.reserveExecution(id, draft: draft))
        let ticket = try #require(store.taskRuntime.register(id: id, cancellation: .cooperative))
        store.tasks.insert(.init(id: id, title: "Synthetic late worker", state: .running, draftID: draft.id), at: 0)
        var closed = false
        let closing = Task { closed = await store.closeDraftAndWait(draft) }
        try await storeEventually { draft.isClosing }
        #expect(!closed && store.ownsDraft(draft) && store.taskRuntime.contains(id))
        let started = store.taskRuntime.start(ticket) {
            #expect(Task.isCancelled)
            await gate.wait()
            store.updateTask(id, state: .cancelled, finished: true)
            store.finishExecutionReservation(id, worker: ticket)
        }
        #expect(started)
        try await storeEventually { gate.entered }
        #expect(!closed && store.ownsDraft(draft))
        gate.release(); await closing.value
        #expect(closed && draft.isDiscarded && store.taskRuntime.isEmpty)
        await fixture.cleanup()
    }
}

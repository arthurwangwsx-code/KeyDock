import Darwin
import Foundation
import Testing
import AutomationCore
import ExecutionCore
@testable import WorkbenchFeature

private final class WorkflowParentWriteFault: @unchecked Sendable {
    private let lock = NSLock()
    private var target = 0, count = 0
    func arm(_ value: Int) { lock.withLock { target = value; count = 0 } }
    func check(_ role: String, _ point: InvocationPersistencePoint) -> Int32? {
        lock.withLock {
            guard role == "ai", point == .beforeWrite, target > 0 else { return nil }
            count += 1
            if count == target { target = 0; return EIO }
            return nil
        }
    }
}
@Suite(.serialized, .timeLimit(.minutes(1))) @MainActor struct WorkflowDurabilityIntegrationTests {
    @Test func realCommandSuccessFailureAndPendingSurviveReadOnlyRestore() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store, marker = fixture.directory.appendingPathComponent("synthetic-must-not-run")
            let commands = [
                SavedCommand(name: "Synthetic A", executable: "/usr/bin/printf", arguments: ["%s", "Synthetic private output"], workingDirectory: fixture.directory.path),
                SavedCommand(name: "Synthetic B", executable: "/usr/bin/false", arguments: [], workingDirectory: fixture.directory.path),
                SavedCommand(name: "Synthetic C", executable: "/usr/bin/touch", arguments: [marker.path], workingDirectory: fixture.directory.path)
            ]
            store.updateSessionConfiguration { $0.savedCommands = commands }
            let definition = WorkflowDefinition(name: "Synthetic durable A B C", steps: commands.map { .init(operation: .savedCommand($0.id)) })
            let id = try #require(store.runWorkflow(definition, input: "Synthetic input"))
            try await fixture.drain(id)
            let reopened = try InvocationStore(directory: fixture.directory.appendingPathComponent("ai-invocations"))
            let receipt = try #require(await reopened.list().first { $0.id == id })
            let record = try #require(receipt.workflowRun), children = await fixture.childReceipts(id)
            #expect(record.facts.count == 4 && children.count == 2 && receipt.state == .failed)
            #expect(record.facts[0].childInvocationID != record.facts[2].childInvocationID)
            #expect(Set(record.facts.compactMap(\.childInvocationID)) == Set(children.map(\.id)))
            let bytes = try JSONEncoder().encode(receipt)
            #expect(!String(decoding: bytes, as: UTF8.self).contains("Synthetic private output"))
            store.tasks.removeAll(); store.workflowRuns.removeAll(); store.workflowCheckpoints.removeAll()
            store.restoreAIReceipt(receipt)
            #expect(store.workflowRuns[id]?.recordedSteps(parentID: id, active: false).map(\.state) == [.succeeded, .failed, .notStarted])
            #expect(try fixture.task(id).restoredFromReceipt && fixture.task(id).output.isEmpty)
            #expect(store.taskHandles.isEmpty && store.executionReservations.isEmpty && store.pendingApprovals.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: marker.path))
            #expect(await fixture.childReceipts(id).count == 2)
        }
    }
    @Test(arguments: [2, 3]) func parentIntentOrTerminalEIOStopsRealCommands(failAt: Int) async throws {
        let fault = WorkflowParentWriteFault()
        let fixture = try WorkflowIntegrationFixture(invocationPersistenceFault: { fault.check($0, $1) })
        await fixture.stopAutomaticWork()
        do {
            let store = fixture.store, first = fixture.directory.appendingPathComponent("synthetic-first"),
                later = fixture.directory.appendingPathComponent("synthetic-later")
            let commands = [first, later].map { SavedCommand(name: "Synthetic marker", executable: "/usr/bin/touch", arguments: [$0.path], workingDirectory: fixture.directory.path) }
            store.updateSessionConfiguration { $0.savedCommands = commands }
            let definition = WorkflowDefinition(name: "Synthetic EIO", steps: commands.map { .init(operation: .savedCommand($0.id)) })
            fault.arm(failAt)
            let id = try #require(store.runWorkflow(definition, input: "Synthetic"))
            try await fixture.drain(id)
            #expect(FileManager.default.fileExists(atPath: first.path) == (failAt == 3))
            #expect(!FileManager.default.fileExists(atPath: later.path))
            let task = try fixture.task(id), children = await fixture.childReceipts(id)
            #expect(task.status == (failAt == 3 ? .interrupted : .failed))
            #expect(children.count == (failAt == 3 ? 1 : 0))
            if case .joined(let parts) = task.noticeMessage {
                #expect(parts.contains(noticeKey("Workflow step records could not be saved. No later step was started.")))
            } else { Issue.record("Missing durable-step failure notice") }
            let parent = try #require(await store.aiInvocationStore.list().first { $0.id == id })
            #expect(parent.workflowRun?.facts.count == (failAt == 3 ? 1 : 0))
            await fixture.cleanup()
        } catch { await fixture.cleanup(); throw error }
    }
}

import Darwin
import Foundation
import Testing
@testable import ExecutionCore

private final class WorkflowRecordFault: @unchecked Sendable {
    private let lock = NSLock()
    private var point: InvocationPersistencePoint?
    func arm(_ value: InvocationPersistencePoint) { lock.withLock { point = value } }
    func check(_ value: InvocationPersistencePoint) -> Int32? {
        lock.withLock { guard point == value else { return nil }; point = nil; return EIO }
    }
}
@Suite struct WorkflowRecordTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Synthetic-Workflow-Record-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
    private func record(_ count: Int = 3) -> WorkflowRunRecord {
        .init(definitionID: UUID(), definitionVersion: 1, stepIDs: (0..<count).map { _ in UUID() }, externalStepIndices: [0])
    }
    private func fact(_ record: WorkflowRunRecord, _ sequence: Int, _ step: Int, _ phase: WorkflowStepFact.Phase, child: UUID? = nil, output: Int = 0, total: Int = 0, reason: String? = nil) -> WorkflowStepFact {
        .init(sequence: sequence, stepIndex: step, stepID: record.stepIDs[step], childInvocationID: child, phase: phase,
            inputBytes: 1, outputBytes: output, totalOutputBytes: total, reason: reason)
    }
    @Test func unsavedWorkflowVersionFiveSurvivesRestartWithOrderedFacts() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try InvocationStore(directory: root), manifest = record(), id = UUID(), child = UUID()
        let begun = try await store.begin(id: id, name: "Workflow run", workflowRun: manifest)
        let ticket = try #require(begun.workflowStamp)
        #expect(begun.runStamp == nil)
        let facts = [
            fact(manifest, 0, 0, .running, child: child),
            fact(manifest, 1, 0, .succeeded, child: child, output: 1, total: 1),
            fact(manifest, 2, 1, .running, total: 1),
            fact(manifest, 3, 1, .failed, total: 1, reason: "hostFailed")
        ]
        for value in facts { _ = try await store.appendWorkflowFact(id: id, fact: value, ticket: ticket) }
        try await store.finish(id: id, result: .init(state: .failed))
        let reopened = try InvocationStore(directory: root), receipt = try #require(await reopened.list().first)
        #expect(receipt.workflowRun?.facts == facts && receipt.runAttempt == nil)
        #expect(receipt.workflowRun?.recordedSteps(parentID: id, active: false).map(\.state) == [.succeeded, .failed, .notStarted])
        let raw = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("invocations.json"))) as? [String: Any])
        #expect(raw["version"] as? Int == 5)
        await #expect(throws: InvocationStoreError.staleRecovery) { try await store.appendWorkflowFact(id: id, fact: facts[0], ticket: ticket) }
        await #expect(throws: InvocationStoreError.foreignRecovery) { try await reopened.appendWorkflowFact(id: id, fact: facts[0], ticket: ticket) }
    }
    @Test(arguments: [InvocationPersistencePoint.beforeRename, .afterRename]) func writeFailureRemainsConservative(point: InvocationPersistencePoint) async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let fault = WorkflowRecordFault(), store = try InvocationStore(directory: root, persistenceFault: { fault.check($0) })
        let manifest = record(), id = UUID(), child = UUID()
        let begun = try await store.begin(id: id, name: "Workflow run", workflowRun: manifest)
        let ticket = try #require(begun.workflowStamp), value = fact(manifest, 0, 0, .running, child: child)
        fault.arm(point)
        await #expect(throws: (any Error).self) { try await store.appendWorkflowFact(id: id, fact: value, ticket: ticket) }
        let reopened = try InvocationStore(directory: root), receipt = try #require(await reopened.list().first)
        #expect(receipt.state == .interrupted)
        let state = receipt.workflowRun?.recordedSteps(parentID: id, active: false).first?.state
        #expect(state == (point == .afterRename ? .unknown : .notStarted))
        if point == .afterRename {
            await #expect(throws: InvocationStoreError.recoveryPersistenceUncertain) {
                try await store.appendWorkflowFact(id: id, fact: value, ticket: ticket)
            }
        }
    }
    @Test func exactChildCanExplainUnknownButWrongOrDuplicateChildCannot() throws {
        let manifest = record(), parent = UUID(), child = UUID()
        let intent = try manifest.appending(fact(manifest, 0, 0, .running, child: child))
        let receipt = InvocationReceipt(id: child, name: "Workflow step", state: .succeeded, message: "workflow.step.succeeded",
            commandID: "keydock.workflow-run." + parent.uuidString, commandVersion: 1)
        #expect(intent.recordedSteps(parentID: parent, active: false)[0].state == .unknown)
        let linked = intent.recordedSteps(parentID: parent, active: false, children: [receipt])[0]
        #expect(linked.state == .unknown && linked.linkedActionState == .succeeded)
        #expect(intent.recordedSteps(parentID: UUID(), active: false, children: [receipt])[0].state == .unknown)
        #expect(intent.recordedSteps(parentID: parent, active: false, children: [receipt, receipt])[0].state == .unknown)
        #expect(intent.recordedSteps(parentID: parent, active: false, children: [receipt, receipt])[0].linkedActionState == nil)
    }
    @Test func legacyEnvelopeOrNullRecordNeverRewritesBytes() throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let row = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(InvocationReceipt(id: UUID(), name: "Workflow run", state: .interrupted, workflowRun: record()))) as? [String: Any])
        let file = root.appendingPathComponent("invocations.json")
        for version in 1...4 {
            let bytes = try JSONSerialization.data(withJSONObject: ["version": version, "receipts": [row]])
            try bytes.write(to: file)
            #expect(throws: (any Error).self) { try InvocationStore(directory: root) }
            #expect(try Data(contentsOf: file) == bytes)
        }
        var null = row; null["workflowRun"] = NSNull()
        let bytes = try JSONSerialization.data(withJSONObject: ["version": 5, "receipts": [null]])
        try bytes.write(to: file)
        #expect(throws: (any Error).self) { try InvocationStore(directory: root) }
        #expect(try Data(contentsOf: file) == bytes)
    }
    @Test func completeStepSpaceIsReservedBeforeAdmission() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let manifest = record(20), id = UUID(), child = UUID()
        let store = try InvocationStore(directory: root, retention: .init(maxFileBytes: 30_000))
        let begun = try await store.begin(id: id, name: "Workflow run", workflowRun: manifest)
        let ticket = try #require(begun.workflowStamp)
        for index in 0..<20 {
            let childID: UUID? = index == 0 ? child : nil
            _ = try await store.appendWorkflowFact(id: id, fact: fact(manifest, index * 2, index, .running, child: childID, total: index), ticket: ticket)
            _ = try await store.appendWorkflowFact(id: id, fact: fact(manifest, index * 2 + 1, index, .succeeded, child: childID, output: 1, total: index + 1), ticket: ticket)
        }
        try await store.finish(id: id, result: .init(state: .succeeded))
        #expect(await store.list().first?.workflowRun?.facts.count == 40)
        let other = try directory(); defer { try? FileManager.default.removeItem(at: other) }
        let small = try InvocationStore(directory: other, retention: .init(maxFileBytes: 8_000))
        await #expect(throws: InvocationStoreError.capacityExceeded) { try await small.begin(id: UUID(), name: "Workflow run", workflowRun: manifest) }
        #expect(await small.list().isEmpty)
    }
    @Test func oldTicketCannotWriteRecreatedInvocationOrSkipASequence() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try InvocationStore(directory: root), manifest = record(1), id = UUID()
        let first = try await store.begin(id: id, name: "Workflow run", workflowRun: manifest)
        let old = try #require(first.workflowStamp)
        try await store.finish(id: id, result: .init(state: .failed))
        await store.releaseProtection(for: id)
        let clear = await store.clearFinished(onlyIDs: [id])
        #expect(clear.removedIDs == [id])
        let fresh = try await store.begin(id: id, name: "Workflow run", workflowRun: manifest)
        let current = try #require(fresh.workflowStamp), value = fact(manifest, 0, 0, .running, child: UUID())
        await #expect(throws: InvocationStoreError.staleRecovery) { try await store.appendWorkflowFact(id: id, fact: value, ticket: old) }
        await #expect(throws: InvocationStoreError.invalidMetadata) {
            try await store.appendWorkflowFact(id: id, fact: fact(manifest, 1, 0, .running, child: UUID()), ticket: current)
        }
        _ = try await store.appendWorkflowFact(id: id, fact: value, ticket: current)
        #expect(await store.list().first?.workflowRun?.facts == [value])
    }
}

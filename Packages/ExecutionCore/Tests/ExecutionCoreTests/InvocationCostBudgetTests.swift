import Foundation
import Darwin
import Testing
@testable import ExecutionCore

@Suite struct InvocationCostBudgetTests {
    @Test func crossLanguageExactAmountGoldenVectors() throws {
        struct Vector: Decodable { let text: String; let computed: Bool; let threshold: Bool }
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { directory.deleteLastPathComponent() }
        let vectors = try JSONDecoder().decode([Vector].self, from: Data(contentsOf: directory.appendingPathComponent("Tests/Fixtures/estimated-cost-amounts.json")))
        for vector in vectors {
            #expect((ExactCostAmount.computed(vector.text) != nil) == vector.computed, "Computed: \(vector.text)")
            #expect((ExactCostAmount.threshold(vector.text) != nil) == vector.threshold, "Threshold: \(vector.text)")
        }
    }
    private let limit = EstimatedCostLimit(currency: "USD", maximumAmount: "0.01")
    private let basis = String(repeating: "a", count: 64)
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Synthetic-Cost-Store-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
    @Test func unsavedReceiptVersionFourSurvivesReopenAndClearRetainsLimitAndBasis() async throws {
        let directory = try root(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = try InvocationStore(directory: directory), id = UUID()
        try await store.begin(id: id, name: "Synthetic unsaved agent", runEstimatedCostBudget: .init(limit: limit, rateFingerprint: basis))
        let final = RunEstimatedCostBudget(limit: limit, rateFingerprint: basis, knownAmount: "0.000000000000000000000001", completedTurns: 1, status: .verified)
        try await store.finish(id: id, result: .init(state: .succeeded), runEstimatedCostBudget: final)
        await store.releaseProtection(for: id)
        let file = directory.appendingPathComponent("invocations.json")
        let raw = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(raw["version"] as? Int == 4)
        let reopened = try InvocationStore(directory: directory)
        #expect(await reopened.list().first?.runEstimatedCostBudget == final)
        let cleared = try await reopened.prepareUsageRemoval(for: [], clearingAllRecorded: true)
        #expect(cleared.budgetRedactedIDs == [id])
        let afterClear = try InvocationStore(directory: directory)
        #expect(await afterClear.list().first?.runEstimatedCostBudget == final.redactingUsage)
        let after = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(after["version"] as? Int == 4)
    }
    @Test func invalidEnvelopeOrNullBudgetNeverRewritesInput() throws {
        let directory = try root(); defer { try? FileManager.default.removeItem(at: directory) }
        let receipt = InvocationReceipt(id: UUID(), name: "Synthetic cost", state: .succeeded, runEstimatedCostBudget: .init(limit: limit, rateFingerprint: basis))
        let row = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(receipt)) as? [String: Any])
        let file = directory.appendingPathComponent("invocations.json")
        for version in 1...3 {
            let bytes = try JSONSerialization.data(withJSONObject: ["version": version, "receipts": [row]])
            try bytes.write(to: file)
            #expect(throws: (any Error).self) { try InvocationStore(directory: directory) }
            #expect(try Data(contentsOf: file) == bytes)
        }
        var null = row; null["runEstimatedCostBudget"] = NSNull()
        let bytes = try JSONSerialization.data(withJSONObject: ["version": 4, "receipts": [null]])
        try bytes.write(to: file)
        #expect(throws: (any Error).self) { try InvocationStore(directory: directory) }
        #expect(try Data(contentsOf: file) == bytes)
    }
    @Test func finishCannotChangeFrozenLimitOrBasisAndInterruptedUsageIsUnknown() async throws {
        let directory = try root(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = try InvocationStore(directory: directory), id = UUID()
        try await store.begin(id: id, name: "Synthetic bound cost", runEstimatedCostBudget: .init(limit: limit, rateFingerprint: basis))
        for budget in [
            RunEstimatedCostBudget(limit: .init(currency: "EUR", maximumAmount: "0.01"), rateFingerprint: basis, knownAmount: "0.001", completedTurns: 1, status: .verified),
            .init(limit: limit, rateFingerprint: String(repeating: "b", count: 64), knownAmount: "0.001", completedTurns: 1, status: .verified)
        ] {
            await #expect(throws: InvocationStoreError.invalidMetadata) {
                try await store.finish(id: id, result: .init(state: .succeeded), runEstimatedCostBudget: budget)
            }
        }
        let reopened = try InvocationStore(directory: directory)
        let receipt = try #require(await reopened.list().first)
        #expect(receipt.state == .interrupted && receipt.runEstimatedCostBudget?.status == .usageUnavailable)
        #expect(receipt.runEstimatedCostBudget?.limit == limit && receipt.runEstimatedCostBudget?.knownAmount == "0")
    }
    @Test func feeOnlyTerminalOwnerDefersClearAndOldTicketCannotClearLaterRun() async throws {
        let directory = try root(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = try InvocationStore(directory: directory), first = UUID(), later = UUID()
        let initial = RunEstimatedCostBudget(limit: limit, rateFingerprint: basis)
        let final = RunEstimatedCostBudget(limit: limit, rateFingerprint: basis, knownAmount: "0.001", completedTurns: 1, status: .verified)
        try await store.begin(id: first, name: "Synthetic fee-only owner", runEstimatedCostBudget: initial)
        try await store.finish(id: first, result: .init(state: .succeeded), runEstimatedCostBudget: final)
        let deferred = try await store.prepareUsageRemoval(for: [], clearingAllRecorded: true)
        #expect(deferred.deferredIDs == [first] && deferred.deferredBudgets.count == 1)
        await store.releaseProtection(for: first)
        try await store.begin(id: later, name: "Synthetic later cost", runEstimatedCostBudget: initial)
        try await store.finish(id: later, result: .init(state: .succeeded), runEstimatedCostBudget: final)
        await store.releaseProtection(for: later)
        let retried = try await store.prepareUsageRemoval(for: [], retrying: deferred.deferredBudgets)
        #expect(retried.budgetRedactedIDs == [first])
        let rows = await store.list()
        #expect(rows.first { $0.id == first }?.runEstimatedCostBudget == final.redactingUsage)
        #expect(rows.first { $0.id == later }?.runEstimatedCostBudget == final)
    }
}

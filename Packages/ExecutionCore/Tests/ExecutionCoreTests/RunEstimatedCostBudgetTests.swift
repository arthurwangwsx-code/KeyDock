import Foundation
import Testing
@testable import ExecutionCore

struct RunEstimatedCostBudgetTests {
    @Test func computedAmountsKeepPrecisionBeyondTheUserInputScale() throws {
        let tiny = "0.000000000000000000000001"
        #expect(ExactCostAmount.threshold(tiny) == nil)
        let value = try #require(ExactCostAmount.computed(tiny))
        #expect(value > 0 && value == ExactCostAmount.computed("1e-24"))
        #expect(ExactCostAmount.computed(ExactCostAmount.string(value)) == value)
        #expect(ExactCostAmount.computed("12345678901234567890123456789012345678") != nil)
        #expect(ExactCostAmount.computed("123456789012345678901234567890123456789") == nil)
    }
    @Test(arguments: ["", "0", "0.000", "-1", "+1", "01", "1e-3", "1.", ".1", "NaN", "１", "0.0000000000000000001", "1000000000000000000"])
    func malformedOrZeroUserLimitsAreRejected(_ amount: String) throws {
        let limit = EstimatedCostLimit(currency: "USD", maximumAmount: amount)
        #expect(!limit.isValid)
        #expect(throws: (any Error).self) { try JSONEncoder().encode(limit) }
    }
    @Test(arguments: ["1e-999", "1e999", "1foo", " 1", "1\n", "-0", "0x10", "1e", "1e+", "1.1.1", "∞"])
    func computedFactsCannotRoundOrPartiallyParseInvalidNumbers(_ amount: String) {
        #expect(ExactCostAmount.computed(amount) == nil)
    }
    @Test func tinySnapshotAndRedactionRoundTripWithoutRepricing() throws {
        let limit = EstimatedCostLimit(currency: "USD", maximumAmount: "0.000000000000000001")
        let snapshot = RunEstimatedCostBudget(limit: limit, rateFingerprint: String(repeating: "a", count: 64),
            knownAmount: "0.000000000000000000000001", completedTurns: 1, status: .verified)
        #expect(snapshot.isValid)
        #expect(try JSONDecoder().decode(RunEstimatedCostBudget.self, from: JSONEncoder().encode(snapshot)) == snapshot)
        let redacted = snapshot.redactingUsage
        #expect(redacted.limit == limit && redacted.knownAmount == nil && redacted.completedTurns == 0 && redacted.status == .usageUnavailable)
        #expect(try JSONDecoder().decode(RunEstimatedCostBudget.self, from: JSONEncoder().encode(redacted)) == redacted)
    }
    @Test func invalidSnapshotStatesCannotBeEncoded() throws {
        let limit = EstimatedCostLimit(currency: "USD", maximumAmount: "0.1"), basis = String(repeating: "b", count: 64)
        for snapshot in [RunEstimatedCostBudget(limit: limit, rateFingerprint: basis, knownAmount: "0.1", completedTurns: 1, status: .verified),
                         .init(limit: limit, rateFingerprint: basis, knownAmount: nil, completedTurns: 1, status: .verified),
                         .init(limit: limit, rateFingerprint: basis, knownAmount: "0", completedTurns: 1, status: .thresholdReached),
                         .init(limit: limit, rateFingerprint: "foreign", status: .usageUnavailable)] {
            #expect(!snapshot.isValid)
            #expect(throws: (any Error).self) { try JSONEncoder().encode(snapshot) }
        }
        for currency in ["usd", "", "US", "ＵＳＤ"] { #expect(!EstimatedCostLimit(currency: currency, maximumAmount: "1").isValid) }
    }
}

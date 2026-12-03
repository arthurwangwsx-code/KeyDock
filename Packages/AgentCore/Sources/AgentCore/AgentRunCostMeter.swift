import Foundation
import AICore
import ExecutionCore

public enum AgentRunCostError: Error, Equatable, Sendable { case invalidThreshold, rateUnavailable, usageUnavailable, thresholdReached }

/// 每run独享；只接纳每轮一个新attempt，始终使用同一冻结费率且不封口recorder。
public struct AgentRunCostMeter: Sendable {
    private let limit: EstimatedCostLimit?
    private let rate: AIRateSnapshot?
    private let basis: String?
    private var accepted: [AIRecordedCall] = []
    private var knownAmount = Decimal.zero
    private var turns = 0
    private var roundOpen = false
    private var state = RunEstimatedCostBudget.Status.awaitingUsage
    public init(limit: EstimatedCostLimit?, rate: AIRateSnapshot?, identity: AIUsageIdentity?) throws {
        self.limit = limit; self.rate = rate
        guard let limit else { basis = nil; return }
        guard limit.isValid else { throw AgentRunCostError.invalidThreshold }
        guard let rate, let identity, rate.isValid(endpointFingerprint: identity.endpointFingerprint, model: identity.model),
              rate.rate.currency == limit.currency, let fingerprint = rate.basisFingerprint else { throw AgentRunCostError.rateUnavailable }
        basis = fingerprint
    }
    public var snapshot: RunEstimatedCostBudget? {
        guard let limit, let basis else { return nil }
        return .init(limit: limit, rateFingerprint: basis, knownAmount: ExactCostAmount.string(knownAmount), completedTurns: turns, status: state)
    }
    public mutating func validateInitialUsage(_ recorded: AIRecordedUsage?) throws {
        guard limit != nil else { return }
        guard let recorded, recorded.calls.isEmpty, !recorded.overflowed, !recorded.incomplete else { throw unavailable() }
    }
    public mutating func beginTurn(_ recorded: AIRecordedUsage?) throws {
        guard limit != nil else { return }
        guard state != .thresholdReached else { throw AgentRunCostError.thresholdReached }
        guard let recorded, !roundOpen, turns < 16, state != .usageUnavailable,
              !recorded.overflowed, !recorded.incomplete, recorded.calls == accepted else { throw unavailable() }
        roundOpen = true; state = .awaitingUsage
    }
    public mutating func finishTurn(_ recorded: AIRecordedUsage?) {
        guard let limit, let rate else { return }
        guard roundOpen else { _ = unavailable(); return }
        roundOpen = false; turns += 1
        guard let recorded, recorded.calls.count == accepted.count + 1,
              Array(recorded.calls.dropLast()) == accepted,
              recorded.calls.allSatisfy({ call in
                  !call.rateCorrupt && call.endpointFingerprint == rate.rate.endpointFingerprint && call.model.utf8.elementsEqual(rate.rate.model.utf8) &&
                      call.rate?.basisFingerprint == basis
              }) else { _ = unavailable(); return }
        let summary = AICostSummary.estimate(recorded)
        let amount = summary.amounts.count == 1 && summary.amounts[0].currency == limit.currency
            ? ExactCostAmount.computed(summary.amounts[0].amount) : nil
        if summary.invalidCalls == 0, summary.unpricedCalls == 0, !summary.overflowed, !summary.scopeIncomplete,
           let amount, amount >= knownAmount { knownAmount = amount }
        guard summary.isComplete, let amount, amount == knownAmount, let maximum = limit.amount else { _ = unavailable(); return }
        accepted = recorded.calls
        state = amount >= maximum ? .thresholdReached : .verified
    }
    public func authorizeContinuation(hasToolCalls: Bool) throws {
        guard let limit else { return }
        guard !roundOpen, turns > 0, state != .usageUnavailable, let maximum = limit.amount else { throw AgentRunCostError.usageUnavailable }
        if knownAmount > maximum || (knownAmount == maximum && hasToolCalls) { throw AgentRunCostError.thresholdReached }
    }
    private mutating func unavailable() -> AgentRunCostError { state = .usageUnavailable; return .usageUnavailable }
}

import Foundation
import Testing
import AgentCore
import ExecutionCore
@testable import AICore

struct AgentRunCostMeterTests {
    private var configuration: AIProviderConfiguration { .init(endpoint: URL(string: "https://cost.invalid/v1/chat/completions")!, model: "synthetic-cost") }
    private func rate(input: String = "1", output: String = "1") -> AIRateSnapshot {
        .init(rate: .init(endpointFingerprint: AIServiceIdentity.fingerprint(configuration.serviceIdentityEndpoint), model: configuration.model,
                         currency: "USD", inputPerMillion: input, outputPerMillion: output))
    }
    private func meter(_ rate: AIRateSnapshot, maximum: String = "1") throws -> AgentRunCostMeter {
        try .init(limit: .init(currency: "USD", maximumAmount: maximum), rate: rate, identity: .init(configuration: configuration))
    }
    private func append(_ recorder: AIUsageRecorder, input: Int?, output: Int?, response: String = "same-response", outcome: AIRecordedCall.Outcome = .succeeded) throws {
        let worker = try #require(recorder.beginWorker()), attempt = try #require(recorder.beginAttempt(worker: worker, configuration: configuration))
        recorder.observe(.init(inputTokens: input, outputTokens: output, attemptID: attempt, responseID: response))
        recorder.finishAttempt(attempt, outcome: outcome); recorder.endWorker(worker)
    }
    @Test func costsAccumulatePerAttemptAndExactLineOnlyAllowsACompletedAnswer() throws {
        let rate = rate(), recorder = AIUsageRecorder(rate: rate)
        var meter = try meter(rate, maximum: "0.000020")
        try meter.validateInitialUsage(recorder.snapshot())
        for turn in 1...2 {
            try meter.beginTurn(recorder.snapshot())
            try append(recorder, input: 5, output: 5)
            meter.finishTurn(recorder.snapshot())
            #expect(meter.snapshot?.completedTurns == turn)
            if turn == 1 { try meter.authorizeContinuation(hasToolCalls: true) }
        }
        #expect(meter.snapshot?.status == .thresholdReached)
        #expect(ExactCostAmount.computed(try #require(meter.snapshot?.knownAmount)) == Decimal(string: "0.00002"))
        try meter.authorizeContinuation(hasToolCalls: false)
        #expect(throws: AgentRunCostError.thresholdReached) { try meter.authorizeContinuation(hasToolCalls: true) }
        #expect(throws: AgentRunCostError.thresholdReached) { try meter.beginTurn(recorder.snapshot()) }
        #expect(recorder.snapshot().calls.count == 2)
    }
    @Test func tinyPriceCostsRemainNonzeroAndDoNotBorrowTheInputScaleValidator() throws {
        let rate = rate(input: "0.000000000000000001", output: "0"), recorder = AIUsageRecorder(rate: rate)
        var meter = try meter(rate, maximum: "0.000000000000000001")
        try meter.beginTurn(recorder.snapshot()); try append(recorder, input: 1, output: 0); meter.finishTurn(recorder.snapshot())
        try meter.authorizeContinuation(hasToolCalls: true)
        let snapshot = try #require(meter.snapshot)
        #expect(ExactCostAmount.computed(try #require(snapshot.knownAmount)) == Decimal(string: "1e-24"))
        #expect(try JSONDecoder().decode(RunEstimatedCostBudget.self, from: JSONEncoder().encode(snapshot)) == snapshot)
    }
    @Test(arguments: ["missing", "partial", "failed", "delta", "duplicate", "rate-corrupt", "overflow", "incomplete", "old-call-change"])
    func unknownCostsPauseAndCannotResumeWithinTheSameRun(_ mode: String) throws {
        let rate = rate(), recorder = AIUsageRecorder(rate: rate)
        var meter = try meter(rate)
        try meter.beginTurn(recorder.snapshot())
        if mode != "missing" { try append(recorder, input: 5, output: mode == "partial" ? nil : 5, outcome: mode == "failed" ? .failed : .succeeded) }
        var recorded = recorder.snapshot()
        if mode == "delta" { recorded.calls[0].usage?.counting = .delta }
        if mode == "duplicate" { recorded.calls.append(recorded.calls[0]) }
        if mode == "rate-corrupt" { recorded.calls[0].rateCorrupt = true }
        if mode == "overflow" { recorded.overflowed = true }
        if mode == "incomplete" { recorded.incomplete = true }
        if mode == "old-call-change" {
            meter.finishTurn(recorded); try meter.beginTurn(recorded)
            try append(recorder, input: 1, output: 1); recorded = recorder.snapshot()
            recorded.calls[0].usage?.inputTokens = 100
        }
        meter.finishTurn(recorded)
        #expect(meter.snapshot?.status == .usageUnavailable && meter.snapshot?.isValid == true)
        #expect(throws: AgentRunCostError.usageUnavailable) { try meter.authorizeContinuation(hasToolCalls: false) }
        #expect(throws: AgentRunCostError.usageUnavailable) { try meter.beginTurn(recorded) }
    }
    @Test func partialKnownCostSurvivesButZeroRateNeverMakesMissingUsageComplete() throws {
        let priced = rate(), recorder = AIUsageRecorder(rate: priced)
        var meter = try meter(priced)
        try meter.beginTurn(recorder.snapshot()); try append(recorder, input: 5, output: nil); meter.finishTurn(recorder.snapshot())
        #expect(meter.snapshot?.knownAmount == "0.000005" && meter.snapshot?.status == .usageUnavailable)
        let zero = rate(input: "0", output: "0"), zeroRecorder = AIUsageRecorder(rate: zero)
        var zeroMeter = try self.meter(zero)
        try zeroMeter.beginTurn(zeroRecorder.snapshot()); try append(zeroRecorder, input: 0, output: 0); zeroMeter.finishTurn(zeroRecorder.snapshot())
        try zeroMeter.authorizeContinuation(hasToolCalls: true)
        #expect(zeroMeter.snapshot?.knownAmount == "0" && zeroMeter.snapshot?.status == .verified)
        try zeroMeter.beginTurn(zeroRecorder.snapshot()); try append(zeroRecorder, input: 5, output: nil); zeroMeter.finishTurn(zeroRecorder.snapshot())
        #expect(throws: AgentRunCostError.usageUnavailable) { try zeroMeter.authorizeContinuation(hasToolCalls: true) }
    }
    @Test func inexactArithmeticCannotAuthorizeAContinuation() throws {
        let rate = rate(input: "999999999999999999", output: "0.000000000000000001"), recorder = AIUsageRecorder(rate: rate)
        var meter = try meter(rate, maximum: "999999999999999999")
        try meter.beginTurn(recorder.snapshot()); try append(recorder, input: 1_000_000, output: 1); meter.finishTurn(recorder.snapshot())
        #expect(meter.snapshot?.status == .usageUnavailable)
        #expect(throws: AgentRunCostError.usageUnavailable) { try meter.authorizeContinuation(hasToolCalls: false) }
    }
    @Test func rateBasisIgnoresTimeButIncludesRevisionAndExactWireIdentity() throws {
        let rate = rate(), same = AIRateSnapshot(rate: rate.rate, frozenAt: rate.frozenAt.addingTimeInterval(10))
        #expect(rate.basisFingerprint == same.basisFingerprint)
        var changed = rate.rate; changed.revision = UUID()
        #expect(rate.basisFingerprint != AIRateSnapshot(rate: changed).basisFingerprint)
        let wrong = AIProviderConfiguration(endpoint: URL(string: "https://other.invalid/v1/chat/completions")!, model: configuration.model)
        #expect(throws: AgentRunCostError.rateUnavailable) { try AgentRunCostMeter(limit: .init(currency: "USD", maximumAmount: "1"), rate: rate, identity: .init(configuration: wrong)) }
        #expect(throws: AgentRunCostError.rateUnavailable) { try AgentRunCostMeter(limit: .init(currency: "EUR", maximumAmount: "1"), rate: rate, identity: .init(configuration: configuration)) }
        #expect(throws: AgentRunCostError.rateUnavailable) { try AgentRunCostMeter(limit: .init(currency: "USD", maximumAmount: "1"), rate: nil, identity: .init(configuration: configuration)) }
    }
    @Test func disabledLimitsPreserveUnknownUsageAndEachRunStartsIndependently() throws {
        var disabled = try AgentRunCostMeter(limit: nil, rate: nil, identity: nil)
        try disabled.validateInitialUsage(nil); try disabled.beginTurn(nil); disabled.finishTurn(nil)
        try disabled.authorizeContinuation(hasToolCalls: true); #expect(disabled.snapshot == nil)
        let rate = rate(), recorder = AIUsageRecorder(rate: rate)
        var first = try meter(rate), second = try meter(rate)
        try first.beginTurn(recorder.snapshot()); try append(recorder, input: 1, output: 1); first.finishTurn(recorder.snapshot())
        #expect(second.snapshot?.knownAmount == "0")
        #expect(throws: AgentRunCostError.usageUnavailable) { try second.validateInitialUsage(recorder.snapshot()) }
    }
}

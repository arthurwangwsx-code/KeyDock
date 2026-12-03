import Foundation
import Testing
import AgentCore
import ExecutionCore
@testable import AICore

private actor CostWireTransport: AIHTTPTransport {
    var responses: [Data]
    var requests: [[String: JSONValue]] = []
    let held: Bool
    init(_ responses: [Data], held: Bool = false) { self.responses = responses; self.held = held }
    func open(_ request: URLRequest) throws -> AIHTTPResponse {
        requests.append(try JSONDecoder().decode([String: JSONValue].self, from: #require(request.httpBody)))
        if held {
            let (body, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
            return .init(statusCode: 200, body: body, cancel: { continuation.finish(throwing: CancellationError()) })
        }
        guard !responses.isEmpty else { throw AIProviderError.invalidRequest }
        let bytes = responses.removeFirst()
        return .init(statusCode: 200, body: .init { $0.yield(bytes); $0.finish() })
    }
}
private actor CostWireBroker: AgentToolRouting {
    var definitionReads = 0
    var invoked: [String] = []
    func definitions() -> [AIToolDefinition] { definitionReads += 1; return [CurrentTimeTool().definition] }
    func invoke(_ call: AIToolCall, allowed: Set<String>) -> String { invoked.append(call.id); return "Synthetic tool result" }
}

struct AgentCostWireTests {
    private func configuration(_ responses: Bool) -> AIProviderConfiguration {
        .init(endpoint: URL(string: responses ? "https://cost.invalid/v1/responses" : "https://cost.invalid/v1/chat/completions")!,
              model: "synthetic-cost", requestProtocol: responses ? .responses : .chatCompletions, maxOutputTokens: 64)
    }
    private func frozenRate(_ configuration: AIProviderConfiguration) -> AIRateSnapshot {
        .init(rate: .init(endpointFingerprint: AIServiceIdentity.fingerprint(configuration.serviceIdentityEndpoint), model: configuration.model,
                         currency: "USD", inputPerMillion: "1", outputPerMillion: "1"))
    }
    private func reply(_ responses: Bool, tools: Bool, usage: Bool = true, id: String = "same-response") throws -> Data {
        var bytes = Data()
        func emit(_ object: [String: JSONValue]) throws {
            bytes.append(Data("data: ".utf8)); bytes.append(try JSONEncoder().encode(object)); bytes.append(Data("\n\n".utf8))
        }
        if !responses {
            let delta: JSONValue = tools ? .object(["tool_calls": .array((0..<2).map { index in
                .object(["index": .number(Double(index)), "id": .string("call_\(index)"), "type": .string("function"),
                         "function": .object(["name": .string("current_time"), "arguments": .string("{}")])])
            })]) : .object(["content": .string("Synthetic final")])
            var object: [String: JSONValue] = ["id": .string(id), "choices": .array([.object([
                "index": .number(0), "delta": delta, "finish_reason": .string(tools ? "tool_calls" : "stop")])])]
            if usage { object["usage"] = .object(["prompt_tokens": .number(6), "completion_tokens": .number(4)]) }
            try emit(object); bytes.append(Data("data: [DONE]\n\n".utf8)); return bytes
        }
        var sequence = 0
        func event(_ type: String, _ fields: [String: JSONValue]) throws {
            var object = fields; object["type"] = .string(type); object["sequence_number"] = .number(Double(sequence)); sequence += 1
            try emit(object)
        }
        let output: [JSONValue] = tools ? (0..<2).map { index in .object([
            "type": .string("function_call"), "id": .string("fc_\(index)"), "call_id": .string("call_\(index)"),
            "name": .string("current_time"), "arguments": .string("{}")]) } : [.object([
                "type": .string("message"), "id": .string("msg_final"), "role": .string("assistant"), "status": .string("completed"),
                "phase": .string("final_answer"), "content": .array([.object([
                    "type": .string("output_text"), "text": .string("Synthetic final"), "annotations": .array([])])])])]
        try event("response.created", ["response": .object(["id": .string(id)])])
        for (index, item) in output.enumerated() {
            try event("response.output_item.added", ["output_index": .number(Double(index)), "item": item])
            try event("response.output_item.done", ["output_index": .number(Double(index)), "item": item])
        }
        var response: [String: JSONValue] = ["id": .string(id), "status": .string("completed"), "output": .array(output)]
        if usage { response["usage"] = .object(["input_tokens": .number(6), "output_tokens": .number(4)]) }
        try event("response.completed", ["response": .object(response)])
        return bytes
    }
    @Test(arguments: [false, true])
    func exactLineAndOvershootStopBeforeEveryToolInABatch(_ responses: Bool) async throws {
        for maximum in ["0.000010", "0.000009"] {
            let configuration = configuration(responses), broker = CostWireBroker()
            let recorder = AIUsageRecorder(rate: frozenRate(configuration)), transport = CostWireTransport([try reply(responses, tools: true)])
            let service = ResolvedAIProvider(configuration: configuration, apiKey: "", transport: transport, usageRecorder: recorder)
            let runner = BoundedAgentRunner(provider: service, broker: broker, estimatedCostLimit: .init(currency: "USD", maximumAmount: maximum))
            var last: RunEstimatedCostBudget?
            do {
                for try await event in runner.run(messages: [.init(role: "user", content: "Synthetic budget")], allowedTools: ["current_time"]) {
                    if case .estimatedCostBudget(let snapshot) = event { last = snapshot }
                }
                Issue.record("A cost-bound run dispatched pending tools")
            } catch { #expect(error as? AgentRunCostError == .thresholdReached) }
            let invocations = await broker.invoked, requestCount = await transport.requests.count
            #expect(invocations.isEmpty && requestCount == 1)
            #expect(last?.status == .thresholdReached && last?.knownAmount == "0.00001")
            let recorded = await recorder.closeAndSnapshot()
            #expect(recorded.calls.count == 1 && recorded.calls.first?.outcome == .succeeded && AICostSummary.estimate(recorded).isComplete)
        }
    }
    @Test(arguments: [false, true])
    func twoRoundsDoNotSealTheRecorderAndCanFinishExactlyAtLine(_ responses: Bool) async throws {
        let configuration = configuration(responses), broker = CostWireBroker()
        let recorder = AIUsageRecorder(rate: frozenRate(configuration))
        let transport = CostWireTransport([try reply(responses, tools: true), try reply(responses, tools: false, id: "second-response")])
        let runner = BoundedAgentRunner(provider: ResolvedAIProvider(configuration: configuration, apiKey: "", transport: transport, usageRecorder: recorder),
            broker: broker, estimatedCostLimit: .init(currency: "USD", maximumAmount: "0.000020"))
        var text = "", last: RunEstimatedCostBudget?
        for try await event in runner.run(messages: [.init(role: "user", content: "Synthetic two rounds")], allowedTools: ["current_time"]) {
            if case .text(let value) = event { text += value }
            if case .estimatedCostBudget(let value) = event { last = value }
        }
        #expect(text == "Synthetic final" && last?.status == .thresholdReached && last?.completedTurns == 2)
        #expect(await broker.invoked.count == 2)
        let requests = await transport.requests
        #expect(requests.count == 2 && !recorder.isClosed)
        #expect(requests.allSatisfy { $0[responses ? "max_output_tokens" : "max_completion_tokens"] == .number(64) })
        let recorded = await recorder.closeAndSnapshot()
        #expect(recorded.calls.count == 2 && AICostSummary.estimate(recorded).amounts.first?.amount == "0.00002")
    }
    @Test(arguments: [false, true])
    func missingUsagePausesWithoutTurningASuccessfulRequestIntoAFailure(_ responses: Bool) async throws {
        let configuration = configuration(responses), broker = CostWireBroker()
        let recorder = AIUsageRecorder(rate: frozenRate(configuration)), transport = CostWireTransport([try reply(responses, tools: true, usage: false)])
        let runner = BoundedAgentRunner(provider: ResolvedAIProvider(configuration: configuration, apiKey: "", transport: transport, usageRecorder: recorder),
            broker: broker, estimatedCostLimit: .init(currency: "USD", maximumAmount: "1"))
        do {
            for try await _ in runner.run(messages: [.init(role: "user", content: "Synthetic missing usage")], allowedTools: ["current_time"]) {}
            Issue.record("Missing cost usage continued")
        } catch { #expect(error as? AgentRunCostError == .usageUnavailable) }
        let invocations = await broker.invoked, requestCount = await transport.requests.count
        #expect(invocations.isEmpty && requestCount == 1)
        let recorded = await recorder.closeAndSnapshot()
        #expect(recorded.calls.first?.outcome == .succeeded && recorded.calls.first?.hasUnknownUsage == true)
    }
    @Test(arguments: [false, true])
    func invalidPriceIdentityOrThresholdFailsBeforeHTTPAndBrokerLookup(_ responses: Bool) async throws {
        for mode in ["no-rate", "wrong-model", "wrong-currency", "no-recorder", "invalid-limit"] {
            let configuration = configuration(responses), broker = CostWireBroker(), transport = CostWireTransport([])
            var rate: AIRateSnapshot? = frozenRate(configuration)
            if mode == "no-rate" { rate = nil }
            if mode == "wrong-model", let original = rate { var definition = original.rate; definition.model = "foreign"; rate = .init(rate: definition) }
            let recorder: AIUsageRecorder? = mode == "no-recorder" ? nil : AIUsageRecorder(rate: rate)
            let runner = BoundedAgentRunner(provider: ResolvedAIProvider(configuration: configuration, apiKey: "", transport: transport, usageRecorder: recorder),
                broker: broker, estimatedCostLimit: .init(currency: mode == "wrong-currency" ? "EUR" : "USD", maximumAmount: mode == "invalid-limit" ? "0" : "1"))
            do {
                for try await _ in runner.run(messages: [.init(role: "user", content: "Synthetic preflight")], allowedTools: ["current_time"]) {}
                Issue.record("Invalid cost preflight was accepted")
            } catch { #expect(error as? AgentRunCostError == (mode == "invalid-limit" ? .invalidThreshold : .rateUnavailable)) }
            let requests = await transport.requests, lookups = await broker.definitionReads, invocations = await broker.invoked
            #expect(requests.isEmpty && lookups == 0 && invocations.isEmpty)
            if let recorder { _ = await recorder.closeAndSnapshot() }
        }
    }
    @Test(arguments: [false, true])
    func tokenStopStillTakesPrecedenceWhenBothBudgetsStop(_ responses: Bool) async throws {
        let configuration = configuration(responses), broker = CostWireBroker()
        let recorder = AIUsageRecorder(rate: frozenRate(configuration)), transport = CostWireTransport([try reply(responses, tools: true)])
        let runner = BoundedAgentRunner(provider: ResolvedAIProvider(configuration: configuration, apiKey: "", transport: transport, usageRecorder: recorder),
            broker: broker, maxRunTokens: 10, estimatedCostLimit: .init(currency: "USD", maximumAmount: "0.000001"))
        do {
            for try await _ in runner.run(messages: [.init(role: "user", content: "Synthetic precedence")], allowedTools: ["current_time"]) {}
            Issue.record("Token threshold was bypassed")
        } catch { #expect(error as? AgentRunTokenError == .thresholdReached) }
        let invocations = await broker.invoked, requestCount = await transport.requests.count
        #expect(invocations.isEmpty && requestCount == 1)
        _ = await recorder.closeAndSnapshot()
    }
    @Test(arguments: [false, true])
    func cancellationDoesNotBecomeAnUnknownCostPause(_ responses: Bool) async throws {
        let configuration = configuration(responses), broker = CostWireBroker()
        let recorder = AIUsageRecorder(rate: frozenRate(configuration)), transport = CostWireTransport([], held: true)
        let runner = BoundedAgentRunner(provider: ResolvedAIProvider(configuration: configuration, apiKey: "", transport: transport, usageRecorder: recorder),
            broker: broker, estimatedCostLimit: .init(currency: "USD", maximumAmount: "1"))
        let task = Task {
            for try await _ in runner.run(messages: [.init(role: "user", content: "Synthetic cancel")], allowedTools: ["current_time"]) {}
            try Task.checkCancellation()
        }
        defer { task.cancel() }
        for _ in 0..<200 { if await transport.requests.count == 1 { break }; try await Task.sleep(for: .milliseconds(10)) }
        #expect(await transport.requests.count == 1)
        task.cancel()
        do { try await task.value; Issue.record("Cancellation unexpectedly succeeded") } catch { #expect(error is CancellationError) }
        #expect(await broker.invoked.isEmpty)
        _ = await recorder.closeAndSnapshot()
    }
    @Test(arguments: [false, true])
    func deadlineRemainsATimeoutInsteadOfAnUnknownCostPause(_ responses: Bool) async throws {
        let configuration = configuration(responses), broker = CostWireBroker()
        let recorder = AIUsageRecorder(rate: frozenRate(configuration)), transport = CostWireTransport([], held: true)
        let runner = BoundedAgentRunner(provider: ResolvedAIProvider(configuration: configuration, apiKey: "", transport: transport, usageRecorder: recorder),
            broker: broker, wallTimeout: .milliseconds(30), estimatedCostLimit: .init(currency: "USD", maximumAmount: "1"))
        do {
            for try await _ in runner.run(messages: [.init(role: "user", content: "Synthetic deadline")], allowedTools: ["current_time"]) {}
            Issue.record("Deadline unexpectedly succeeded")
        } catch { #expect(error as? AIProviderError == .deadlineExceeded) }
        let invocations = await broker.invoked, requestCount = await transport.requests.count
        #expect(invocations.isEmpty && requestCount <= 1)
        _ = await recorder.closeAndSnapshot()
    }
}

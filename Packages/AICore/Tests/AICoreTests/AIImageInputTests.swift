import Foundation
import ImageIO
import CoreGraphics
import Testing
@testable import AICore

func syntheticAIImage(_ format: AIImageInput.Format = .png, width: Int = 3, height: Int = 2, noise: Bool = false) throws -> AIImageInput {
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.7, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    if noise {
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var state: UInt32 = 17
        for offset in stride(from: 0, to: width * height * 4, by: 4) {
            state = state &* 1_664_525 &+ 1_013_904_223
            pixels[offset] = UInt8(truncatingIfNeeded: state >> 24); pixels[offset + 1] = UInt8(truncatingIfNeeded: state >> 16)
            pixels[offset + 2] = UInt8(truncatingIfNeeded: state >> 8); pixels[offset + 3] = 255
        }
    }
    let output = NSMutableData(), image = try #require(context.makeImage())
    let destination = try #require(CGImageDestinationCreateWithData(output, (format == .png ? "public.png" : "public.jpeg") as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil); #expect(CGImageDestinationFinalize(destination))
    return try AIImageInput(data: output as Data, format: format, pixelWidth: width, pixelHeight: height)
}

private actor ImageCaptureTransport: AIHTTPTransport {
    var requests: [Data] = []
    func open(_ request: URLRequest) throws -> AIHTTPResponse {
        requests.append(try #require(request.httpBody))
        let response: String
        if request.url!.path.hasSuffix("responses") {
            response = "data: {\"type\":\"response.created\",\"sequence_number\":0,\"response\":{\"id\":\"resp_image\"}}\n\n"
                + "data: {\"type\":\"response.completed\",\"sequence_number\":1,\"response\":{\"id\":\"resp_image\",\"status\":\"completed\",\"output\":[]}}\n\n"
        } else {
            response = "data: {\"id\":\"image_chat\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"synthetic\"}}]}\n\n"
                + "data: {\"id\":\"image_chat\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
        }
        return .init(statusCode: 200, body: .init { $0.yield(Data(response.utf8)); $0.finish() })
    }
    func bodies() -> [Data] { requests }
}

private actor ImageDrainTransport: AIHTTPTransport {
    private var opened = false, drained = false, drainEntered = false, released = false
    private var drainWaiter: CheckedContinuation<Void, Never>?
    func open(_ request: URLRequest) throws -> AIHTTPResponse {
        #expect(try #require(request.httpBody).count > 0)
        opened = true
        let (body, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        return .init(statusCode: 200, body: body, cancel: { continuation.finish(throwing: CancellationError()) },
            waitForCompletion: { await self.finishDrain() })
    }
    private func finishDrain() async {
        // 使用显式屏障而非可被取消的sleep，真实worker必须等测试主动释放。
        drainEntered = true
        if !released { await withCheckedContinuation { drainWaiter = $0 } }
        drained = true
    }
    func releaseDrain() { released = true; drainWaiter?.resume(); drainWaiter = nil }
    func state() -> (Bool, Bool, Bool) { (opened, drained, drainEntered) }
}

private actor ImageSnapshotCompletion {
    var finished = false
    func markFinished() { finished = true }
}

@Suite struct AIImageInputTests {
    private func config(_ kind: AIRequestProtocol = .chatCompletions) -> AIProviderConfiguration {
        .init(endpoint: URL(string: "https://api.openai.com/v1/" + (kind == .responses ? "responses" : "chat/completions"))!, model: "gpt-6.2-sol", requestProtocol: kind)
    }
    @Test func malformedAndOversizeSnapshotsCannotBeConstructed() throws {
        let image = try syntheticAIImage()
        #expect(throws: AIImageInputError.invalidImage) { try AIImageInput(data: image.data, format: .jpeg, pixelWidth: 3, pixelHeight: 2) }
        #expect(throws: AIImageInputError.invalidImage) { try AIImageInput(data: image.data, format: .png, pixelWidth: 4, pixelHeight: 2) }
        #expect(throws: AIImageInputError.invalidImage) { try AIImageInput(data: image.data.dropLast(), format: .png, pixelWidth: 3, pixelHeight: 2) }
        var badCRC = image.data; badCRC[29] ^= 1
        #expect(throws: AIImageInputError.invalidImage) { try AIImageInput(data: badCRC, format: .png, pixelWidth: 3, pixelHeight: 2) }
        #expect(throws: AIImageInputError.limitExceeded) { try AIImageInput(data: image.data, format: .png, pixelWidth: Int.max, pixelHeight: Int.max) }
        #expect(throws: AIImageInputError.limitExceeded) { try AIImageInput(data: Data(repeating: 0, count: AIImageInput.maximumBytes + 1), format: .png, pixelWidth: 3, pixelHeight: 2) }
        #expect(throws: AIImageInputError.limitExceeded) { try AIImageInput(data: Data(), format: .png, pixelWidth: 1, pixelHeight: 1) }
    }
    @Test func capabilityIsExactAndNeverInferredFromCustomModelName() throws {
        var value = config()
        #expect(AIImageInputPolicy.evidence(for: value) == .officialCatalog)
        value.endpoint = URL(string: "https://example.invalid/v1/chat/completions")!
        #expect(AIImageInputPolicy.evidence(for: value) == .unknown)
        value.imageCapabilityDeclaration = .init(endpoint: value.endpoint, model: value.model, requestProtocol: .chatCompletions)
        #expect(AIImageInputPolicy.evidence(for: value) == .userDeclaration)
        value.model += "-different"; #expect(AIImageInputPolicy.evidence(for: value) == .unknown)
        value.model = "gpt-6.2-sol"; value.requestProtocol = .responses
        #expect(AIImageInputPolicy.evidence(for: value) == .unknown)
        value.requestProtocol = .chatCompletions; value.endpoint = URL(string: "https://other.invalid/v1/chat/completions")!
        #expect(AIImageInputPolicy.evidence(for: value) == .unknown)
        let decoded = try JSONDecoder().decode(AIProviderConfiguration.self, from: JSONEncoder().encode(value))
        #expect(decoded == value)
        #expect(!String(decoding: try JSONEncoder().encode(AIMessage(role: "user", content: "synthetic")), as: UTF8.self).contains("image"))
        // 视觉等价的模型标识仍是不同API字节；配置相等性不能掩盖能力声明变化。
        value.model = "caf\u{e9}"
        value.imageCapabilityDeclaration = .init(endpoint: value.endpoint, model: value.model, requestProtocol: value.requestProtocol)
        var distinct = value
        distinct.imageCapabilityDeclaration = .init(endpoint: value.endpoint, model: "cafe\u{301}", requestProtocol: value.requestProtocol)
        #expect(value.imageCapabilityDeclaration != distinct.imageCapabilityDeclaration && value != distinct)
        #expect(AIImageInputPolicy.evidence(for: value) == .userDeclaration)
        #expect(AIImageInputPolicy.evidence(for: distinct) == .unknown)
    }
    @Test(arguments: [AIImageInput.Format.png, .jpeg]) func chatHasExactMIMEAndBytes(_ format: AIImageInput.Format) throws {
        let image = try syntheticAIImage(format), attachment = AIImageAttachment(messageIndex: 1, image: image)
        let request = AIRequest(messages: [.init(role: "system", content: "synthetic-system"), .init(role: "user", content: "synthetic-instruction")], image: attachment)
        let wire = try ChatCompletionsProvider(configuration: config(), apiKey: "").makeURLRequest(request)
        let body = try JSONDecoder().decode([String: JSONValue].self, from: #require(wire.httpBody))
        let messages = try #require(body["messages"]?.arrayValue), parts = try #require(messages[1].objectValue?["content"]?.arrayValue)
        #expect(messages[0].objectValue?["content"]?.stringValue == "synthetic-system")
        #expect(parts.count == 2 && parts[0].objectValue?["text"]?.stringValue == "synthetic-instruction")
        let uri = try #require(parts[1].objectValue?["image_url"]?.objectValue?["url"]?.stringValue)
        #expect(uri.hasPrefix("data:" + format.mimeType + ";base64,"))
        #expect(Data(base64Encoded: String(uri.split(separator: ",", maxSplits: 1)[1])) == image.data)
        #expect(body["store"] == .bool(false))
        let plain = try ChatCompletionsProvider(configuration: config(), apiKey: "").makeURLRequest(.init(messages: request.messages))
        let plainBody = try JSONDecoder().decode([String: JSONValue].self, from: #require(plain.httpBody))
        #expect(plainBody["messages"]?.arrayValue?[1].objectValue?["content"]?.stringValue == "synthetic-instruction")
    }
    @Test(arguments: [AIRequestProtocol.chatCompletions, .responses]) func unsupportedAndWrongBindingsProduceZeroHTTP(_ kind: AIRequestProtocol) async throws {
        let image = try syntheticAIImage(), transport = ImageCaptureTransport()
        var configuration = config(kind); configuration.model = "unknown-custom-id"
        let service = ResolvedAIProvider(configuration: configuration, apiKey: "", transport: transport)
        let request = AIRequest(messages: [.init(role: "user", content: "synthetic")], image: .init(messageIndex: 0, image: image))
        await #expect(throws: AIImageInputError.unsupportedModel) { for try await _ in service.stream(request) {} }
        var wrong = request; wrong.image = .init(messageIndex: 2, image: image)
        await #expect(throws: AIImageInputError.invalidAttachment) { for try await _ in service.stream(wrong) {} }
        wrong.image = .init(messageIndex: 0, image: image); wrong.messages[0].role = "system"
        await #expect(throws: AIImageInputError.invalidAttachment) { for try await _ in service.stream(wrong) {} }
        #expect(await transport.bodies().isEmpty)
    }
    @Test func responsesKeepsImageOutOfTextHistoryAndDoesNotRaiseTextLimit() async throws {
        let image = try syntheticAIImage(), transport = ImageCaptureTransport()
        let configuration = config(.responses)
        let conversation = ResponsesAIConversation(configuration: configuration, apiKey: "", transport: transport, recorder: nil)
        let request = AIRequest(messages: [.init(role: "user", content: "synthetic")], image: .init(messageIndex: 0, image: image))
        for try await _ in await conversation.stream(.initial(request)) {}
        let history = try JSONEncoder().encode(await conversation.history)
        #expect(!String(decoding: history, as: UTF8.self).contains("image"))
        let data = try #require(await transport.bodies().first), body = try JSONDecoder().decode([String: JSONValue].self, from: data)
        let parts = try #require(body["input"]?.arrayValue?.first?.objectValue?["content"]?.arrayValue)
        #expect(parts.count == 2 && parts[1].objectValue?["type"] == .string("input_image"))
        #expect(parts[1].objectValue?["image_url"]?.stringValue == "data:image/png;base64," + image.data.base64EncodedString())
        await conversation.close(); #expect(await conversation.request == nil); #expect(await conversation.history.isEmpty)
        let oversized = AIRequest(messages: [.init(role: "user", content: String(repeating: "t", count: 1_048_560))], image: request.image)
        let rejected = ImageCaptureTransport(), service = ResolvedAIProvider(configuration: configuration, apiKey: "", transport: rejected)
        await #expect(throws: AIProviderError.outputLimit) { for try await _ in service.stream(oversized) {} }
        #expect(await rejected.bodies().isEmpty)
    }
    @Test(arguments: [AIRequestProtocol.chatCompletions, .responses]) func cancelledImageCallWaitsForActualTransportDrain(_ kind: AIRequestProtocol) async throws {
        let image = try syntheticAIImage(), transport = ImageDrainTransport(), recorder = AIUsageRecorder()
        let service = ResolvedAIProvider(configuration: config(kind), apiKey: "", transport: transport, usageRecorder: recorder)
        let request = AIRequest(messages: [.init(role: "user", content: "synthetic")], image: .init(messageIndex: 0, image: image))
        let consumer = Task {
            // AsyncThrowingStream取消可以正常结束迭代；不能要求必须抛出CancellationError。
            do { for try await _ in service.stream(request) {}; #expect(Task.isCancelled) }
            catch { #expect(Task.isCancelled) }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !(await transport.state().0), ContinuousClock.now < deadline { await Task.yield() }
        #expect(await transport.state().0)
        consumer.cancel(); await consumer.value
        let completion = ImageSnapshotCompletion()
        let closing = Task { let value = await recorder.closeAndSnapshot(); await completion.markFinished(); return value }
        let drainDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !(await transport.state().2), ContinuousClock.now < drainDeadline { await Task.yield() }
        #expect(await transport.state().2)
        #expect(!(await transport.state().1))
        #expect(!(await completion.finished))
        await transport.releaseDrain()
        let snapshot = await closing.value
        #expect(await transport.state().1)
        #expect(snapshot.calls.count == 1 && snapshot.calls.first?.outcome == .cancelled)
    }
}

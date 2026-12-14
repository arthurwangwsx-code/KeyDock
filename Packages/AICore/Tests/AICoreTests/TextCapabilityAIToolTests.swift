import Foundation
import Testing
import AICore
import AgentCore
import CommandCore
import ExecutionCore

private final class BuiltinToolProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private var failingWrites = false
    func dispatched() { lock.lock(); calls += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return calls }
    func failWrites() { lock.lock(); failingWrites = true; lock.unlock() }
    var writeFault: Int32? { lock.lock(); defer { lock.unlock() }; return failingWrites ? 5 : nil }
}

@Suite(.serialized) struct TextCapabilityAIToolTests {
    private func frozen(_ probe: BuiltinToolProbe, result: String? = nil) throws -> FrozenTextCapability {
        let reference = try CommandExecutionReference(toolID: "synthetic.text.identity", toolVersion: 1)
        let registration = TextCapabilityRegistration(descriptor: try .init(reference: reference, titleKey: "Synthetic text")) { input in
            probe.dispatched(); return .init(text: result ?? input.text)
        }
        return try TextCapabilityRegistry([registration]).freeze(reference)
    }
    private func arguments(_ text: String) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(["text": text]), as: UTF8.self)
    }

    @Test func namesAndPolicyScopeBindTheExactFrozenVersion() throws {
        let first = try TextCapabilityAITool.make(BuiltinTextCapabilities.registry.freeze(BuiltinTextCapabilities.trimV1))
        let repeated = try TextCapabilityAITool.make(BuiltinTextCapabilities.registry.freeze(BuiltinTextCapabilities.trimV1))
        #expect(first.definition.name == repeated.definition.name && first.definition.name.utf8.count == 64)
        #expect(first.definition.name.range(of: "^builtin_[0-9a-f]{56}$", options: .regularExpression) != nil)
        #expect(first.effects == [.read] && first.executionToolID == "keydock.text.trim" && first.version == 1)
        #expect(first.actionID == "keydock.text.trim" && first.actionVersion == 1)
        #expect(first.resource == .exact(namespace: "keydock.text-capability", identifier: "keydock.text.trim@1"))
        try ToolJSONSchema.checkSchema(first.definition.parameters)
        let missing = try CommandExecutionReference(toolID: "keydock.text.trim", toolVersion: 2)
        #expect(throws: TextCapabilityError.unavailable(missing)) { try BuiltinTextCapabilities.registry.freeze(missing) }
        let other = try TextCapabilityRegistry([.init(descriptor: .init(reference: missing, titleKey: "Synthetic v2")) { .init(text: $0.text) }])
        #expect(try TextCapabilityAITool.make(other.freeze(missing)).definition.name != first.definition.name)
    }

    @Test(arguments: ["", "é", "e\u{301}", "  中文 👨‍👩‍👧‍👦\n", "\u{0}literal"])
    func adapterPreservesExactInputAndOutputUTF8(_ input: String) async throws {
        let probe = BuiltinToolProbe(), tool = try TextCapabilityAITool.make(frozen(probe))
        let output = try await tool.invoke(["text": .string(input)], UUID())
        #expect(output.utf8.elementsEqual(input.utf8) && probe.count == 1)
    }

    @Test func registeredTrimRunsThroughTheBrokerAndKeepsInteriorUnicodeBytes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Builtin-Trim-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = try InvocationStore(directory: directory)
        let tool = try TextCapabilityAITool.make(BuiltinTextCapabilities.registry.freeze(BuiltinTextCapabilities.trimV1))
        let broker = try ScopedToolBroker(runID: UUID(), tools: [tool], journal: journal) { _ in false }
        let input = " \n e\u{301} / é / 中文 \t\r\n", expected = "e\u{301} / é / 中文"
        let output = try await broker.invoke(.init(id: "trim-v1", name: tool.definition.name, arguments: arguments(input)), allowed: [tool.definition.name])
        #expect(output.utf8.elementsEqual(expected.utf8))
        #expect(await journal.list().first?.state == .succeeded)
        await broker.close(cancel: false)
    }

    @Test func malformedSchemaAndDeniedAllowlistCannotJournalOrRunTheHandler() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Builtin-Schema-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = try InvocationStore(directory: directory), probe = BuiltinToolProbe()
        let tool = try TextCapabilityAITool.make(frozen(probe)), name = tool.definition.name
        let broker = try ScopedToolBroker(runID: UUID(), tools: [tool], journal: journal) { _ in Issue.record("Read capability unexpectedly requested effect approval"); return false }
        await #expect(throws: AIProviderError.unknownTool) { try await broker.invoke(.init(id: "denied", name: name, arguments: "{\"text\":\"synthetic\"}"), allowed: []) }
        for (index, bad) in ["{}", "{\"text\":false}", "{\"text\":null}", "{\"text\":\"x\",\"clipboard\":true}"].enumerated() {
            await #expect(throws: AIProviderError.invalidToolArguments) { try await broker.invoke(.init(id: "bad-\(index)", name: name, arguments: bad), allowed: [name]) }
        }
        #expect(probe.count == 0); #expect(await journal.list().isEmpty)
        await broker.close(cancel: false)
    }

    @Test func durableIntentFailureNeverRunsThePureHandler() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Builtin-Intent-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = BuiltinToolProbe()
        let journal = try InvocationStore(directory: directory, persistenceFault: { _ in probe.writeFault })
        let tool = try TextCapabilityAITool.make(frozen(probe)), name = tool.definition.name
        let broker = try ScopedToolBroker(runID: UUID(), tools: [tool], journal: journal) { _ in false }
        probe.failWrites()
        await #expect(throws: (any Error).self) { try await broker.invoke(.init(id: "intent-fails", name: name, arguments: "{\"text\":\"synthetic\"}"), allowed: [name]) }
        #expect(probe.count == 0); #expect(await broker.unknownInvocationCount() == 0)
        await broker.close(cancel: false)
    }

    @Test func brokerAndAdapterKeepByteLimitsAndEmptySuccess() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Builtin-Bounds-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = try InvocationStore(directory: directory), probe = BuiltinToolProbe()
        let tool = try TextCapabilityAITool.make(frozen(probe)), name = tool.definition.name
        let broker = try ScopedToolBroker(runID: UUID(), tools: [tool], journal: journal) { _ in false }
        let maximum = String(repeating: "a", count: 65_536)
        let encoded = try arguments(maximum)
        #expect(encoded.utf8.count > 65_536)
        await #expect(throws: AIProviderError.invalidToolArguments) { try await broker.invoke(.init(id: "wire-large", name: name, arguments: encoded), allowed: [name]) }
        await #expect(throws: AIProviderError.invalidToolArguments) { try await tool.invoke(["text": .string(String(repeating: "🙂", count: 16_385))], UUID()) }
        #expect(probe.count == 0); #expect(await journal.list().isEmpty)
        let empty = try await broker.invoke(.init(id: "empty-success", name: name, arguments: arguments("")), allowed: [name])
        #expect(empty.isEmpty && probe.count == 1)
        #expect(await journal.list().first?.state == .succeeded)
        let large = try TextCapabilityAITool.make(frozen(probe, result: maximum + "a"))
        await #expect(throws: AIProviderError.outputLimit) { try await large.invoke(["text": .string("x")], UUID()) }
        await broker.close(cancel: false)
    }

    @Test @MainActor func cancellationBeforeDispatchPreventsHandlerAndReceipt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Builtin-Cancel-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = try InvocationStore(directory: directory), probe = BuiltinToolProbe()
        let tool = try TextCapabilityAITool.make(frozen(probe)), name = tool.definition.name
        let broker = try ScopedToolBroker(runID: UUID(), tools: [tool], journal: journal) { _ in false }
        let call = Task { @MainActor in try await broker.invoke(.init(id: "cancel-before", name: name, arguments: "{\"text\":\"synthetic\"}"), allowed: [name]) }
        call.cancel()
        await #expect(throws: CancellationError.self) { try await call.value }
        #expect(probe.count == 0); #expect(await journal.list().isEmpty)
        let direct = Task { @MainActor in try await tool.invoke(["text": .string("synthetic")], UUID()) }
        direct.cancel()
        await #expect(throws: CancellationError.self) { try await direct.value }
        #expect(probe.count == 0)
        await broker.close(cancel: false)
    }
}

import Foundation
import Testing
import CommandCore
@testable import AutomationCore

private enum TrimCheckpointFailure: Error { case injected }
private final class TrimCapabilityProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private var stored: [WorkflowSuccessfulMaterial] = []
    func transform(_ input: TextCapabilityInput) -> TextCapabilityResult {
        lock.withLock { calls += 1 }
        return .init(text: input.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    func observe(_ value: WorkflowSuccessfulMaterial) { lock.withLock { stored.append(value) } }
    var callCount: Int { lock.withLock { calls } }
    var materials: [WorkflowSuccessfulMaterial] { lock.withLock { stored } }
}

struct WorkflowTextCapabilityTests {
    private func makeDefinition() -> WorkflowDefinition { .init(name: "Synthetic frozen trim", steps: [.init(operation: .transform(.trim))]) }
    private func registry(version: Int = 1, prefix: String) throws -> TextCapabilityRegistry {
        let reference = try CommandExecutionReference(toolID: BuiltinTextCapabilities.trimV1.toolID, toolVersion: version)
        return try TextCapabilityRegistry([.init(descriptor: .init(reference: reference, titleKey: "Synthetic trim")) { .init(text: prefix + $0.text) }])
    }
    @Test func onlyTrimStepsRequireTheExactCompiledVersion() throws {
        let empty = try TextCapabilityRegistry([])
        #expect(throws: TextCapabilityError.unavailable(BuiltinTextCapabilities.trimV1)) {
            try WorkflowCompiler.compile(makeDefinition(), availableCommandIDs: [], availableAIActionIDs: [], textCapabilities: empty)
        }
        #expect(throws: TextCapabilityError.unavailable(BuiltinTextCapabilities.trimV1)) {
            try WorkflowCompiler.compile(makeDefinition(), availableCommandIDs: [], availableAIActionIDs: [], textCapabilities: registry(version: 2, prefix: "v2"))
        }
        let noTrim = WorkflowDefinition(name: "Synthetic uppercase", steps: [.init(operation: .transform(.uppercase))])
        let plan = try WorkflowCompiler.compile(noTrim, availableCommandIDs: [], availableAIActionIDs: [], textCapabilities: empty)
        #expect(plan.textCapabilityReferences.isEmpty)
    }
    @Test func compiledPlansHoldTheirFunctionAndRuntimeRegistrationIdentity() async throws {
        let definition = makeDefinition()
        var published = try registry(prefix: "old:")
        let compiled = try WorkflowCompiler.compile(definition, availableCommandIDs: [], availableAIActionIDs: [], textCapabilities: published)
        #expect(compiled == (try WorkflowCompiler.compile(definition, availableCommandIDs: [], availableAIActionIDs: [], textCapabilities: published)))
        published = try registry(prefix: "new:")
        let next = try WorkflowCompiler.compile(definition, availableCommandIDs: [], availableAIActionIDs: [], textCapabilities: published)
        #expect(compiled != next && compiled.textCapabilityReferences == [BuiltinTextCapabilities.trimV1])
        let oldResult = await WorkflowRunner.run(compiled, input: "input") { _ in Issue.record("Local trim must not call a host"); return .init(outcome: .failed) }
        let newResult = await WorkflowRunner.run(next, input: "input") { _ in Issue.record("Local trim must not call a host"); return .init(outcome: .failed) }
        #expect(oldResult.output == "old:input" && newResult.output == "new:input")
    }
    @Test func legacyDefinitionBytesStepIdentityAndLocalCheckpointShapeArePreserved() async throws {
        let definition = makeDefinition(), encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(definition)
        let compiled = try WorkflowCompiler.compile(definition, availableCommandIDs: [], availableAIActionIDs: [])
        let input = "\u{2003} e\u{301}\0body \r\n"
        let result = await WorkflowRunner.run(compiled, input: input) { _ in Issue.record("Local trim must not call a host"); return .init(outcome: .failed) }
        #expect(try encoder.encode(compiled.definition) == bytes)
        #expect(result.outcome == .succeeded && result.completedSteps == 1 && !result.hasUncertainHostOutcome)
        #expect(Data(result.output.utf8) == Data(input.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        #expect(result.checkpoints.map(\.phase) == [.running, .succeeded])
        #expect(result.checkpoints.allSatisfy { $0.childInvocationID == nil && $0.stepID == definition.steps[0].id })
    }
    @Test func explicitOneMiBInputStillWorksAndDefaultInputBudgetStillRejectsIt() async throws {
        let input = String(repeating: "界", count: 349_525) + " "
        #expect(input.utf8.count == 1_048_576)
        let plan = try WorkflowCompiler.compile(makeDefinition(), availableCommandIDs: [], availableAIActionIDs: [],
            limits: .init(maxInputBytes: 1_048_576, maxOutputBytes: 1_048_576))
        let result = await WorkflowRunner.run(plan, input: input) { _ in Issue.record("Local trim must not call a host"); return .init(outcome: .failed) }
        #expect(result.outcome == .succeeded && result.output.utf8.count == 1_048_575)
        let defaultPlan = try WorkflowCompiler.compile(makeDefinition(), availableCommandIDs: [], availableAIActionIDs: [])
        let rejected = await WorkflowRunner.run(defaultPlan, input: input) { _ in Issue.record("Oversized input must not call a host"); return .init(outcome: .failed) }
        #expect(rejected.outcome == .failed && rejected.reason == .inputLimit && rejected.checkpoints.isEmpty)
    }
    @Test func cumulativeOutputLimitStillTruncatesAtTheRunnerAndDoesNotPublishMaterial() async throws {
        let log = TrimCapabilityProbe()
        let plan = try WorkflowCompiler.compile(makeDefinition(), availableCommandIDs: [], availableAIActionIDs: [], limits: .init(maxOutputBytes: 5))
        let result = await WorkflowRunner.run(plan, input: "  éééé  ", host: { _ in Issue.record("Local trim must not call a host"); return .init(outcome: .failed) },
            materialObservation: .init(log.observe))
        #expect(result.outcome == .failed && result.reason == .outputLimit && result.output == "éé")
        #expect(result.completedSteps == 0 && result.checkpoints.last?.totalOutputBytes == 4 && log.materials.isEmpty)
        #expect(result.checkpoints.allSatisfy { $0.childInvocationID == nil })
    }
    @Test(arguments: [0, 1]) func failedLocalPersistenceNeverBecomesAnUnknownExternalEffect(sequence: Int) async throws {
        let log = TrimCapabilityProbe()
        let registry = try TextCapabilityRegistry([.init(descriptor: .init(reference: BuiltinTextCapabilities.trimV1, titleKey: "Synthetic trim"), handler: log.transform)])
        let plan = try WorkflowCompiler.compile(makeDefinition(), availableCommandIDs: [], availableAIActionIDs: [], textCapabilities: registry)
        let result = await WorkflowRunner.run(plan, input: " input ", host: { _ in Issue.record("Local trim must not call a host"); return .init(outcome: .failed) },
            persistence: .init { if $0.sequence == sequence { throw TrimCheckpointFailure.injected } }, materialObservation: .init(log.observe))
        #expect(result.outcome == .failed && result.reason == .checkpointPersistence && !result.hasUncertainHostOutcome)
        #expect(result.completedSteps == 0 && log.callCount == sequence && log.materials.isEmpty)
    }
    @Test func observerCancellationPreventsTheFrozenFunctionAndEmptySuccessRemainsValid() async throws {
        let log = TrimCapabilityProbe()
        let registry = try TextCapabilityRegistry([.init(descriptor: .init(reference: BuiltinTextCapabilities.trimV1, titleKey: "Synthetic trim"), handler: log.transform)])
        let plan = try WorkflowCompiler.compile(makeDefinition(), availableCommandIDs: [], availableAIActionIDs: [], textCapabilities: registry)
        let task = Task {
            await WorkflowRunner.run(plan, input: " input ", host: { _ in Issue.record("Cancelled trim must not call a host"); return .init(outcome: .failed) },
                onCheckpoint: { value in if value.phase == .running { withUnsafeCurrentTask { $0?.cancel() } } })
        }
        let cancelled = await task.value
        #expect(cancelled.outcome == .cancelled && log.callCount == 0)
        let success = await WorkflowRunner.run(plan, input: " \r\n\t ", host: { _ in Issue.record("Empty local result must not call a host"); return .init(outcome: .failed) }, materialObservation: .init(log.observe))
        #expect(success.outcome == .succeeded && success.output.isEmpty && success.completedSteps == 1)
        #expect(log.callCount == 1 && log.materials.count == 1 && log.materials.first?.output == "")
    }
}

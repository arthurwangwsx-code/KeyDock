import Foundation
import CommandCore
import ExecutionCore

public enum WorkflowTextTransform: String, Codable, Sendable, CaseIterable { case trim, uppercase, lowercase }
public enum WorkflowInputBinding: Codable, Sendable, Equatable {
    case workflowInput
    case previousOutput
    /// 字面值只是输入数据，不能作为可执行代码或额外授权。
    case literal(String)
}
public enum WorkflowOperation: Codable, Sendable, Equatable {
    case savedCommand(UUID)
    case aiAction(UUID)
    case transform(WorkflowTextTransform)
    case manualInput
}
public struct WorkflowStep: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var operation: WorkflowOperation
    public var input: WorkflowInputBinding
    /// nil 是旧固定 argv；[:] 显式使用参数表单的全部默认值。
    public var commandParameters: [String: WorkflowCommandParameterBinding]?
    public init(id: UUID = UUID(), operation: WorkflowOperation, input: WorkflowInputBinding = .workflowInput,
                commandParameters: [String: WorkflowCommandParameterBinding]? = nil) {
        self.id = id; self.operation = operation; self.input = input; self.commandParameters = commandParameters
    }
    private enum CodingKeys: String, CodingKey { case id, operation, input, commandParameters }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); operation = try c.decode(WorkflowOperation.self, forKey: .operation)
        input = try c.decode(WorkflowInputBinding.self, forKey: .input)
        if c.contains(.commandParameters), try c.decodeNil(forKey: .commandParameters) { throw WorkflowParameterBindingError.bindingsRequired }
        commandParameters = try c.decodeIfPresent([String: WorkflowCommandParameterBinding].self, forKey: .commandParameters)
        try validateParameterStructure()
    }
    public func encode(to encoder: any Encoder) throws {
        try validateParameterStructure()
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(operation, forKey: .operation); try c.encode(input, forKey: .input)
        try c.encodeIfPresent(commandParameters, forKey: .commandParameters)
    }
    func validateParameterStructure() throws {
        guard let parameters = commandParameters else { return }
        guard case .savedCommand = operation else { throw WorkflowParameterBindingError.bindingsForNonCommand }
        guard parameters.count <= CommandParameterForm.maximumFields else { throw CommandParameterError.tooManyFields }
        var bytes = 0
        for (key, binding) in parameters {
            guard (1...32).contains(key.utf8.count), let first = key.utf8.first,
                  (65...90).contains(first) || (97...122).contains(first),
                  key.utf8.dropFirst().allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }) else {
                throw WorkflowParameterBindingError.unknownField
            }
            if case .literal(let value) = binding { bytes += CommandParameterAnswer.value(value).retainedByteCount }
            guard bytes <= CommandParameterForm.maximumValueBytes else { throw CommandParameterError.valuesTooLarge }
        }
    }
}
public struct WorkflowDefinition: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var version: Int
    public var steps: [WorkflowStep]
    public init(id: UUID = UUID(), name: String, version: Int = 1, steps: [WorkflowStep]) {
        self.id = id; self.name = name; self.version = version; self.steps = steps
    }
}
public struct WorkflowLimits: Sendable, Equatable {
    public let maxSteps: Int
    public let wallTimeout: TimeInterval
    public let maxInputBytes: Int
    /// 全部步骤输出的累计字节预算，不是每步重新获得一份额度。
    public let maxOutputBytes: Int
    public init(maxSteps: Int = 20, wallTimeout: TimeInterval = 300,
                maxInputBytes: Int = 131_072, maxOutputBytes: Int = 1_048_576) {
        self.maxSteps = maxSteps; self.wallTimeout = wallTimeout
        self.maxInputBytes = maxInputBytes; self.maxOutputBytes = maxOutputBytes
    }
}

/// 只能经Compiler生成。定义与预算按值冻结，宿主闭包还必须捕获真实Command／AIAction配置快照。
public struct WorkflowPlan: Sendable, Equatable {
    public let definition: WorkflowDefinition
    public let limits: WorkflowLimits
    public let allowsInteraction: Bool
    private let trimCapability: FrozenTextCapability?
    fileprivate init(definition: WorkflowDefinition, limits: WorkflowLimits, allowsInteraction: Bool, trimCapability: FrozenTextCapability?) {
        precondition(trimCapability != nil || !definition.steps.contains { if case .transform(.trim) = $0.operation { true } else { false } })
        self.definition = definition; self.limits = limits; self.allowsInteraction = allowsInteraction
        self.trimCapability = trimCapability
    }
    func trim(_ text: String) -> String {
        guard let trimCapability else { preconditionFailure("Workflow trim was not compiled") }
        return trimCapability.perform(.init(text: text)).text
    }
    public var textCapabilityReferences: [CommandExecutionReference] { trimCapability.map { [$0.descriptor.reference] } ?? [] }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.definition == rhs.definition && lhs.limits == rhs.limits && lhs.allowsInteraction == rhs.allowsInteraction && lhs.trimCapability == rhs.trimCapability
    }

    public var requiresParameterInput: Bool {
        definition.steps.contains { $0.commandParameters?.values.contains(.promptAtRun) == true }
    }

    /// 追踪初始输入是否会被宿主消费或成为最终输出；固定命令和人工输入形成数据屏障。
    public func requiresInitialInput(commandsUsingInput: Set<UUID>) -> Bool {
        var previousDependsOnInitial = false
        for step in definition.steps {
            let dependsOnInitial: Bool
            switch step.input {
            case .workflowInput: dependsOnInitial = true
            case .previousOutput: dependsOnInitial = previousDependsOnInitial
            case .literal: dependsOnInitial = false
            }
            switch step.operation {
            case .transform: previousDependsOnInitial = dependsOnInitial
            case .aiAction:
                if dependsOnInitial { return true }
                previousDependsOnInitial = false
            case .savedCommand(let id):
                if (commandsUsingInput.contains(id) || step.commandParameters?.values.contains(.stepInput) == true) && dependsOnInitial { return true }
                previousDependsOnInitial = false
            case .manualInput: previousDependsOnInitial = false
            }
        }
        return previousDependsOnInitial
    }
}
public enum WorkflowCompileError: Error, Sendable, Equatable {
    case invalidName, invalidVersion, emptySteps, invalidLimits, tooManySteps, duplicateStepID
    case missingCommand(UUID), missingAIAction(UUID), previousOutputUnavailable(Int)
    case literalTooLarge(Int), interactionNotAllowed(Int), duplicateCatalogID
}
public enum WorkflowCompiler {
    public static func compile(_ definition: WorkflowDefinition,
                               availableCommandIDs: Set<UUID>, availableAIActionIDs: Set<UUID>,
                               limits: WorkflowLimits = .init(), allowsInteraction: Bool = true,
                               textCapabilities: TextCapabilityRegistry? = nil,
                               commandDefinitions: [SavedCommand] = []) throws -> WorkflowPlan {
        guard !definition.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              definition.name.utf8.count <= 200 else { throw WorkflowCompileError.invalidName }
        guard definition.version > 0 else { throw WorkflowCompileError.invalidVersion }
        guard (1...100).contains(limits.maxSteps), limits.wallTimeout.isFinite,
              limits.wallTimeout > 0 && limits.wallTimeout <= 3_600,
              (1...1_048_576).contains(limits.maxInputBytes),
              (1...4 * 1_048_576).contains(limits.maxOutputBytes) else { throw WorkflowCompileError.invalidLimits }
        guard !definition.steps.isEmpty else { throw WorkflowCompileError.emptySteps }
        guard definition.steps.count <= limits.maxSteps else { throw WorkflowCompileError.tooManySteps }
        guard Set(definition.steps.map(\.id)).count == definition.steps.count else { throw WorkflowCompileError.duplicateStepID }
        guard Set(commandDefinitions.map(\.id)).count == commandDefinitions.count else { throw WorkflowCompileError.duplicateCatalogID }
        let commands = Dictionary(uniqueKeysWithValues: commandDefinitions.map { ($0.id, $0) })
        for (index, step) in definition.steps.enumerated() {
            try step.validateParameterStructure()
            switch step.input {
            case .previousOutput where index == 0: throw WorkflowCompileError.previousOutputUnavailable(index)
            case .literal(let value) where value.utf8.count > limits.maxInputBytes: throw WorkflowCompileError.literalTooLarge(index)
            default: break
            }
            if case .savedCommand(let id) = step.operation {
                if let command = commands[id] {
                    if command.parameterForm == nil && !allowsInteraction && command.arguments.contains("{{input}}") { throw WorkflowCompileError.interactionNotAllowed(index) }
                    try WorkflowCommandBinding.validate(step: step, command: command, allowsInteraction: allowsInteraction)
                }
                else if step.commandParameters != nil { throw WorkflowCompileError.missingCommand(id) }
            } else if step.commandParameters != nil { throw WorkflowParameterBindingError.bindingsForNonCommand }
            switch step.operation {
            case .savedCommand(let id) where !availableCommandIDs.contains(id): throw WorkflowCompileError.missingCommand(id)
            case .aiAction(let id) where !availableAIActionIDs.contains(id): throw WorkflowCompileError.missingAIAction(id)
            case .manualInput where !allowsInteraction: throw WorkflowCompileError.interactionNotAllowed(index)
            default: break
            }
        }
        let needsTrim = definition.steps.contains { if case .transform(.trim) = $0.operation { true } else { false } }
        let trim: FrozenTextCapability?
        if needsTrim { trim = try (textCapabilities ?? BuiltinTextCapabilities.registry).freeze(BuiltinTextCapabilities.trimV1) }
        else { trim = nil }
        return WorkflowPlan(definition: definition, limits: limits, allowsInteraction: allowsInteraction, trimCapability: trim)
    }
}

public enum WorkflowHostOutcome: String, Codable, Sendable { case succeeded, failed, cancelled, unknown }
public struct WorkflowHostRequest: Sendable, Equatable {
    /// Runner在持久派发意图前生成，Host不能换成另一个子调用身份。
    public let invocationID: UUID
    public let runID: UUID
    public let definitionID: UUID
    public let definitionVersion: Int
    public let stepID: UUID
    public let stepIndex: Int
    public let operation: WorkflowOperation
    public let input: String
    /// 明确是调用者的运行模式；不能因为当前有窗口就临时升级为交互式。
    public let allowsInteraction: Bool
}
public struct WorkflowHostResult: Sendable, Equatable {
    public let outcome: WorkflowHostOutcome
    /// 正文仅沿内存返回，不会进入checkpoint或Core持久化。
    public let output: String
    public init(outcome: WorkflowHostOutcome, output: String = "") { self.outcome = outcome; self.output = output }
}
/// 宿主必须在真实副作用前写既有intent，并把Task取消传播到网络／进程；Core不会重试这个闭包。
public typealias WorkflowHostOperation = @Sendable (WorkflowHostRequest) async throws -> WorkflowHostResult
public enum WorkflowRunOutcome: String, Codable, Sendable { case succeeded, failed, cancelled, timedOut, unknown }
public enum WorkflowStopReason: String, Codable, Sendable {
    case inputLimit, outputLimit, hostFailed, hostCancelled, hostUnknown, hostThrew, cancelled, wallTimeout
    case checkpointPersistence
}
public enum WorkflowCheckpointPhase: String, Codable, Sendable { case running, succeeded, failed, cancelled, timedOut, unknown }
/// 只投影元数据，无输入／输出正文。它不是新任务数据库，也不替代宿主的durable intent。
public struct WorkflowCheckpoint: Codable, Sendable, Equatable {
    public let runID: UUID
    public let definitionID: UUID
    public let definitionVersion: Int
    public let sequence: Int
    public let stepIndex: Int
    public let stepID: UUID
    public let childInvocationID: UUID?
    public let phase: WorkflowCheckpointPhase
    public let inputBytes: Int
    public let outputBytes: Int
    public let totalOutputBytes: Int
    public let reason: WorkflowStopReason?
}
public typealias WorkflowCheckpointObserver = @Sendable (WorkflowCheckpoint) -> Void

/// 与同步UI observer分离；成功返回才能继续派发或消费下一步。
public struct WorkflowCheckpointPersistence: Sendable {
    private let writer: @Sendable (WorkflowCheckpoint) async throws -> Void
    public init(_ writer: @escaping @Sendable (WorkflowCheckpoint) async throws -> Void) { self.writer = writer }
    func save(_ checkpoint: WorkflowCheckpoint) async throws { try await writer(checkpoint) }
}

/// 只报告已确认成功的文本边界；不是继续运行的授权或checkpoint执行指令。
public struct WorkflowSuccessfulMaterial: Sendable {
    public let runID: UUID
    public let definitionID: UUID
    public let definitionVersion: Int
    public let stepID: UUID
    public let stepIndex: Int
    public let sequence: Int
    public let input: String
    public let output: String
}
public typealias WorkflowSuccessfulMaterialObserver = @Sendable (WorkflowSuccessfulMaterial) -> Void

/// 使用值参数，避免新增闭包改变既有host／onCheckpoint的trailing closure绑定。
public struct WorkflowMaterialObservation: Sendable {
    private let observer: WorkflowSuccessfulMaterialObserver
    public init(_ observer: @escaping WorkflowSuccessfulMaterialObserver) { self.observer = observer }
    func observe(_ value: WorkflowSuccessfulMaterial) { observer(value) }
}

public struct WorkflowRunResult: Sendable, Equatable {
    public let runID: UUID
    public let outcome: WorkflowRunOutcome
    public let output: String
    public let completedSteps: Int
    public let stoppedAtStepIndex: Int?
    public let reason: WorkflowStopReason?
    /// 超时／取消可能先于真实宿主任务收口；宿主继续保留其own receipt与容量reservation，不能重放。
    public let hasUncertainHostOutcome: Bool
    public let checkpoints: [WorkflowCheckpoint]
}

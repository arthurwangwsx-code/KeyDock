import Foundation

public struct SavedCommand: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var executable: String
    public var arguments: [String]
    /// 非nil表示运行前填写；与固定arguments互斥，不能降级为空argv。
    public var parameterForm: CommandParameterForm?
    public var workingDirectory: String
    public var environment: [String: String]
    public var timeout: TimeInterval
    public var interactive: Bool
    /// 只标记已明确选择解释器的命令；runner 不会拼接或改写 argv。
    public var shellMode: Bool

    public init(
        id: UUID = UUID(), name: String, executable: String, arguments: [String] = [],
        workingDirectory: String = NSHomeDirectory(), environment: [String: String] = [:],
        timeout: TimeInterval = 60, interactive: Bool = false, shellMode: Bool = false,
        parameterForm: CommandParameterForm? = nil
    ) {
        self.id = id
        self.name = name
        self.executable = executable
        self.arguments = arguments
        self.parameterForm = parameterForm
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.timeout = timeout
        self.interactive = interactive
        self.shellMode = shellMode
    }
    private enum CodingKeys: String, CodingKey { case id, name, executable, arguments, parameterForm, workingDirectory, environment, timeout, interactive, shellMode }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); name = try c.decode(String.self, forKey: .name)
        executable = try c.decode(String.self, forKey: .executable); arguments = try c.decode([String].self, forKey: .arguments)
        workingDirectory = try c.decode(String.self, forKey: .workingDirectory); environment = try c.decode([String: String].self, forKey: .environment)
        timeout = try c.decode(TimeInterval.self, forKey: .timeout); interactive = try c.decode(Bool.self, forKey: .interactive); shellMode = try c.decode(Bool.self, forKey: .shellMode)
        parameterForm = nil
        if c.contains(.parameterForm) {
            parameterForm = try c.decode(CommandParameterForm.self, forKey: .parameterForm)
            guard arguments.isEmpty else { throw CommandParameterError.conflictingArgumentSources }
            try parameterForm?.validate()
        }
    }
    public func encode(to encoder: any Encoder) throws {
        if let parameterForm {
            guard arguments.isEmpty else { throw CommandParameterError.conflictingArgumentSources }
            try parameterForm.validate()
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(executable, forKey: .executable)
        try c.encode(arguments, forKey: .arguments); try c.encodeIfPresent(parameterForm, forKey: .parameterForm)
        try c.encode(workingDirectory, forKey: .workingDirectory); try c.encode(environment, forKey: .environment)
        try c.encode(timeout, forKey: .timeout); try c.encode(interactive, forKey: .interactive); try c.encode(shellMode, forKey: .shellMode)
    }
}

public enum ExecutionState: String, Codable, Sendable, CaseIterable {
    case queued, running, succeeded, failed, cancelled, timedOut, interrupted

    public var isTerminal: Bool {
        switch self {
        case .queued, .running: false
        default: true
        }
    }
}

public struct ProcessResult: Codable, Sendable, Equatable {
    public let state: ExecutionState
    public let exitCode: Int32?
    /// 稳定的本地化键；原始输出和敏感参数不进入结果元数据。
    public let message: String

    public init(state: ExecutionState, exitCode: Int32? = nil, message: String = "") {
        self.state = state
        self.exitCode = exitCode
        self.message = message
    }
}

public enum ProcessEvent: Sendable, Equatable {
    case started(Int32)
    case output(String, isError: Bool)
    case finished(ProcessResult)
}

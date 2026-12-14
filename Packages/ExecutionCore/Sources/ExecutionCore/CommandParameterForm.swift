import Foundation

public enum CommandParameterKind: Codable, Sendable, Equatable {
    case text, boolean, filePath, directoryPath
    case integer(minimum: Int64?, maximum: Int64?)
    case choice([String])
    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.text, .text), (.boolean, .boolean), (.filePath, .filePath), (.directoryPath, .directoryPath): true
        case (.integer(let a, let b), .integer(let c, let d)): a == c && b == d
        case (.choice(let a), .choice(let b)): ParameterBytes.equal(a, b)
        default: false
        }
    }
}

public enum CommandParameterValue: Codable, Sendable, Equatable {
    case text(String), choice(String), path(String)
    case integer(Int64), boolean(Bool)
    fileprivate var argument: String {
        switch self {
        case .text(let text), .choice(let text), .path(let text): text
        case .integer(let number): String(number)
        case .boolean(let value): value ? "true" : "false"
        }
    }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.text(let a), .text(let b)), (.choice(let a), .choice(let b)), (.path(let a), .path(let b)): ParameterBytes.equal(a, b)
        case (.integer(let a), .integer(let b)): a == b
        case (.boolean(let a), .boolean(let b)): a == b
        default: false
        }
    }
}

/// 缺少key使用定义默认值；omit明确省略可选参数，不与空文字或false混为一谈。
public enum CommandParameterAnswer: Sendable, Equatable {
    case value(CommandParameterValue), omit
    public var retainedByteCount: Int {
        switch self { case .value(let value): value.argument.utf8.count; case .omit: 0 }
    }
}

public struct CommandParameterDefinition: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let kind: CommandParameterKind
    public let required: Bool
    public let defaultValue: CommandParameterValue?
    public init(id: String, label: String, kind: CommandParameterKind, required: Bool = true, defaultValue: CommandParameterValue? = nil) {
        self.id = id; self.label = label; self.kind = kind; self.required = required; self.defaultValue = defaultValue
    }
    /// 只解析字段值；不做shell分词、路径展开或文件访问。
    public func parse(_ text: String) throws -> CommandParameterValue {
        guard ParameterBytes.count(text, limit: CommandParameterForm.maximumValueBytes) != nil else { throw CommandParameterError.valuesTooLarge }
        let value: CommandParameterValue
        switch kind {
        case .text: value = .text(text)
        case .choice: value = .choice(text)
        case .filePath, .directoryPath: value = .path(text)
        case .boolean:
            guard text == "true" || text == "false" else { throw CommandParameterError.invalidInput }
            value = .boolean(text == "true")
        case .integer:
            let digits = text.hasPrefix("-") ? text.utf8.dropFirst() : text.utf8.dropFirst(0)
            guard !digits.isEmpty, digits.allSatisfy({ (48...57).contains($0) }), let number = Int64(text) else { throw CommandParameterError.invalidInput }
            value = .integer(number)
        }
        guard ParameterBytes.accepts(value, kind: kind) else { throw CommandParameterError.invalidInput }
        return value
    }
    public func validate(_ value: CommandParameterValue) throws {
        guard ParameterBytes.accepts(value, kind: kind) else { throw CommandParameterError.invalidInput }
    }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && ParameterBytes.equal(lhs.label, rhs.label) && lhs.kind == rhs.kind && lhs.required == rhs.required && lhs.defaultValue == rhs.defaultValue
    }
}

public enum CommandArgumentPart: Codable, Sendable, Equatable {
    case literal(String), value(field: String)
    case option(name: String, field: String), flag(name: String, field: String)
    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.literal(let a), .literal(let b)), (.value(let a), .value(let b)): ParameterBytes.equal(a, b)
        case (.option(let a, let b), .option(let c, let d)), (.flag(let a, let b), .flag(let c, let d)): ParameterBytes.equal(a, c) && ParameterBytes.equal(b, d)
        default: false
        }
    }
}

/// 错误只携带定义索引，不包含运行答案或整份命令。
public enum CommandParameterError: Error, Equatable, Sendable {
    case tooManyFields, tooManyParts, definitionTooLarge, valuesTooLarge, argumentsTooLarge
    case invalidField(Int), duplicateField(Int), unusedField(Int)
    case invalidPart(Int), unknownField(Int), missingValue(Int), invalidValue(Int)
    case unknownAnswer, invalidInput, conflictingArgumentSources, answersForFixedCommand
}

public struct CommandParameterForm: Codable, Sendable, Equatable {
    public static let maximumFields = 32
    public static let maximumChoices = 64
    public static let maximumParts = 256
    /// 定义字符串的UTF8合计；不是Codable编码后的JSON字节数。
    public static let maximumDefinitionBytes = 262_144
    public static let maximumValueBytes = 131_072
    /// 新表单的UTF8正文预算，不等于操作系统的argv＋environment容量。
    public static let maximumArgumentBytes = 196_608
    public let fields: [CommandParameterDefinition]
    public let arguments: [CommandArgumentPart]
    public init(fields: [CommandParameterDefinition], arguments: [CommandArgumentPart]) { self.fields = fields; self.arguments = arguments }

    public func validate() throws {
        guard fields.count <= Self.maximumFields else { throw CommandParameterError.tooManyFields }
        guard arguments.count <= Self.maximumParts else { throw CommandParameterError.tooManyParts }
        var textBytes = 0, fieldIDs = Set<String>(), referenced = Set<String>()
        func charge(_ value: String) throws {
            guard let size = ParameterBytes.count(value, limit: Self.maximumDefinitionBytes - textBytes), !value.utf8.contains(0) else { throw CommandParameterError.definitionTooLarge }
            textBytes += size
        }
        for (index, field) in fields.enumerated() {
            guard ParameterBytes.identifier(field.id), let labelSize = ParameterBytes.count(field.label, limit: 256), labelSize > 0,
                  !field.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !field.label.utf8.contains(0) else { throw CommandParameterError.invalidField(index) }
            guard fieldIDs.insert(field.id).inserted else { throw CommandParameterError.duplicateField(index) }
            try charge(field.id); try charge(field.label)
            switch field.kind {
            case .integer(let minimum, let maximum):
                if let minimum, let maximum, minimum > maximum { throw CommandParameterError.invalidField(index) }
            case .choice(let choices):
                guard !choices.isEmpty, choices.count <= Self.maximumChoices else { throw CommandParameterError.invalidField(index) }
                var seen = Set<Data>()
                for choice in choices {
                    guard ParameterBytes.count(choice, limit: Self.maximumValueBytes) != nil, !choice.utf8.contains(0), seen.insert(Data(choice.utf8)).inserted else { throw CommandParameterError.invalidField(index) }
                    try charge(choice)
                }
            default: break
            }
            if let value = field.defaultValue {
                guard ParameterBytes.accepts(value, kind: field.kind) else { throw CommandParameterError.invalidField(index) }
                try charge(value.argument)
            }
        }
        let byID = Dictionary(uniqueKeysWithValues: fields.map { ($0.id, $0) })
        for (index, part) in arguments.enumerated() {
            let fieldID: String
            switch part {
            case .literal(let text):
                guard ParameterBytes.count(text, limit: Self.maximumDefinitionBytes - textBytes) != nil else { throw CommandParameterError.definitionTooLarge }
                guard !text.utf8.contains(0) else { throw CommandParameterError.invalidPart(index) }
                try charge(text); continue
            case .value(let id): fieldID = id
            case .option(let name, let id):
                guard ParameterBytes.optionName(name) else { throw CommandParameterError.invalidPart(index) }
                try charge(name); fieldID = id
            case .flag(let name, let id):
                guard ParameterBytes.optionName(name) else { throw CommandParameterError.invalidPart(index) }
                try charge(name); fieldID = id
                guard ParameterBytes.identifier(id), byID[id]?.kind == .boolean else { throw CommandParameterError.invalidPart(index) }
            }
            guard ParameterBytes.identifier(fieldID), byID[fieldID] != nil else { throw CommandParameterError.unknownField(index) }
            try charge(fieldID); referenced.insert(fieldID)
        }
        for (index, field) in fields.enumerated() where !referenced.contains(field.id) { throw CommandParameterError.unusedField(index) }
    }

    public func resolve(_ answers: [String: CommandParameterAnswer]) throws -> [String] {
        try validate()
        let known = Set(fields.map(\.id))
        guard answers.keys.allSatisfy({ ParameterBytes.identifier($0) && known.contains($0) }) else { throw CommandParameterError.unknownAnswer }
        var values: [String: CommandParameterValue] = [:], valueBytes = 0
        for (index, field) in fields.enumerated() {
            let value: CommandParameterValue?
            switch answers[field.id] {
            case .some(.value(let answer)): value = answer
            case .some(.omit): value = nil
            case nil: value = field.defaultValue
            }
            guard let value else {
                if field.required { throw CommandParameterError.missingValue(index) }
                continue
            }
            guard ParameterBytes.accepts(value, kind: field.kind) else { throw CommandParameterError.invalidValue(index) }
            guard let size = ParameterBytes.count(value.argument, limit: Self.maximumValueBytes - valueBytes) else { throw CommandParameterError.valuesTooLarge }
            valueBytes += size; values[field.id] = value
        }
        var result: [String] = [], argumentBytes = 0
        func append(_ value: String) throws {
            guard let size = ParameterBytes.count(value, limit: Self.maximumArgumentBytes - argumentBytes) else { throw CommandParameterError.argumentsTooLarge }
            argumentBytes += size; result.append(value)
        }
        for part in arguments {
            switch part {
            case .literal(let value): try append(value)
            case .value(let field): if let value = values[field] { try append(value.argument) }
            case .option(let name, let field): if let value = values[field] { try append(name); try append(value.argument) }
            case .flag(let name, let field): if case .some(.boolean(true)) = values[field] { try append(name) }
            }
        }
        return result
    }
}

/// 无保存ID且不实现Codable；运行答案不能作为保存定义被误写回。
public struct ResolvedCommandInvocation: Sendable {
    private let validationName: String
    public let executable: String
    public let arguments: [String]
    public let workingDirectory: String
    public let environment: [String: String]
    public let timeout: TimeInterval
    public let interactive: Bool
    public let shellMode: Bool
    init(_ command: SavedCommand, arguments: [String]) {
        validationName = command.name
        executable = command.executable; self.arguments = arguments; workingDirectory = command.workingDirectory
        environment = command.environment; timeout = command.timeout; interactive = command.interactive; shellMode = command.shellMode
    }
    public func validate() throws {
        guard !validationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SavedCommandValidationError.invalidName }
        try CommandExecutionValidation.validate(executable: executable, arguments: arguments, workingDirectory: workingDirectory, environment: environment, timeout: timeout)
    }
}

public struct PreparedCommandInvocation: Sendable {
    public let definition: SavedCommand
    public let form: CommandParameterForm?
    public let execution: ResolvedCommandInvocation
    private init(definition: SavedCommand, form: CommandParameterForm?, arguments: [String]) {
        self.definition = definition; self.form = form; execution = .init(definition, arguments: arguments)
    }
    public static func prepare(_ definition: SavedCommand, answers: [String: CommandParameterAnswer] = [:]) throws -> Self {
        try definition.validate()
        if let form = definition.parameterForm {
            return .init(definition: definition, form: form, arguments: try form.resolve(answers))
        }
        guard answers.isEmpty else { throw CommandParameterError.answersForFixedCommand }
        // 旧固定模式保留原校验与argv，不借参数表单给旧命令增加新上限。
        return .init(definition: definition, form: nil, arguments: definition.arguments)
    }
}

private enum ParameterBytes {
    static func equal(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
    static func equal(_ a: [String], _ b: [String]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { equal($0.0, $0.1) } }
    static func count(_ text: String, limit: Int) -> Int? {
        let size = text.utf8.prefix(limit + 1).count
        return size <= limit ? size : nil
    }
    static func identifier(_ text: String) -> Bool {
        guard let size = count(text, limit: 32), size > 0, let first = text.utf8.first,
              (65...90).contains(first) || (97...122).contains(first) else { return false }
        return text.utf8.dropFirst().allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
    }
    static func optionName(_ text: String) -> Bool {
        // 名称原样作为独立argv项；不要求短横线前缀，也不自动拼接等号或参数值。
        guard let size = count(text, limit: 256), size > 0, text != "--" else { return false }
        return !text.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }
    }
    static func accepts(_ value: CommandParameterValue, kind: CommandParameterKind) -> Bool {
        guard count(value.argument, limit: CommandParameterForm.maximumValueBytes) != nil, !value.argument.utf8.contains(0) else { return false }
        switch (kind, value) {
        case (.text, .text), (.boolean, .boolean): return true
        case (.integer(let minimum, let maximum), .integer(let number)): return (minimum.map { number >= $0 } ?? true) && (maximum.map { number <= $0 } ?? true)
        case (.choice(let choices), .choice(let selected)): return choices.contains { equal($0, selected) }
        case (.filePath, .path(let path)), (.directoryPath, .path(let path)): return path.hasPrefix("/") && count(path, limit: 4_096) != nil
        default: return false
        }
    }
}

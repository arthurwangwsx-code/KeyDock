import Foundation
import ExecutionCore

/// 只有定义中的字面值可编码；本次用户答案始终使用非 Codable 的 CommandParameterAnswer。
public enum WorkflowCommandParameterBinding: Codable, Sendable, Equatable {
    case literal(CommandParameterValue)
    case stepInput
    case promptAtRun
    case omit
}

public enum WorkflowParameterBindingError: Error, Sendable, Equatable {
    case bindingsRequired, bindingsForFixedCommand, bindingsForNonCommand
    case unknownField, answersForUnpromptedField, interactionRequired
}

extension WorkflowCommandBinding {
    /// 编译时校验定义与可静态求值的值，不伪造尚未产生的前序输出。
    public static func validate(step: WorkflowStep, command: SavedCommand, allowsInteraction: Bool = true) throws {
        guard case .savedCommand(let id) = step.operation, id == command.id else {
            throw WorkflowParameterBindingError.bindingsForNonCommand
        }
        try command.validate()
        guard !command.interactive else { throw SavedCommandValidationError.invalidArguments }
        guard let form = command.parameterForm else {
            guard step.commandParameters == nil else { throw WorkflowParameterBindingError.bindingsForFixedCommand }
            guard !command.shellMode || !command.arguments.contains("{{input}}") else { throw SavedCommandValidationError.invalidArguments }
            if !allowsInteraction && command.arguments.contains("{{input}}") { throw WorkflowParameterBindingError.interactionRequired }
            return
        }
        guard let bindings = step.commandParameters else { throw WorkflowParameterBindingError.bindingsRequired }
        let known = Set(form.fields.map(\.id))
        guard bindings.count <= CommandParameterForm.maximumFields, Set(bindings.keys).isSubset(of: known) else {
            throw WorkflowParameterBindingError.unknownField
        }
        var staticAnswers: [String: CommandParameterAnswer] = [:], isStatic = true
        for (index, field) in form.fields.enumerated() {
            switch bindings[field.id] {
            case .literal(let value):
                do { try field.validate(value) } catch { throw CommandParameterError.invalidValue(index) }
                staticAnswers[field.id] = .value(value)
            case .omit:
                guard !field.required else { throw CommandParameterError.missingValue(index) }
                staticAnswers[field.id] = .omit
            case .stepInput:
                if case .literal(let text) = step.input {
                    do { staticAnswers[field.id] = .value(try field.parse(text)) }
                    catch { throw CommandParameterError.invalidValue(index) }
                } else {
                    guard allowsInteraction else { throw WorkflowParameterBindingError.interactionRequired }
                    isStatic = false
                }
            case .promptAtRun:
                guard allowsInteraction else { throw WorkflowParameterBindingError.interactionRequired }
                isStatic = false
            case nil:
                if field.required && field.defaultValue == nil { throw CommandParameterError.missingValue(index) }
            }
        }
        if isStatic { _ = try form.resolve(staticAnswers) }
    }

    /// 只接受标为 promptAtRun 的字段；调用者不能覆盖字面绑定、stepInput 或未声明字段。
    public static func validateAnswers(_ answers: [String: CommandParameterAnswer], step: WorkflowStep, command: SavedCommand) throws {
        try validate(step: step, command: command)
        guard let form = command.parameterForm else {
            guard answers.isEmpty else { throw CommandParameterError.answersForFixedCommand }
            return
        }
        let prompts = Set(form.fields.filter { step.commandParameters?[$0.id] == .promptAtRun }.map(\.id))
        guard Set(answers.keys).isSubset(of: prompts) else { throw WorkflowParameterBindingError.answersForUnpromptedField }
        var bytes = 0
        for (index, field) in form.fields.enumerated() where prompts.contains(field.id) {
            let value: CommandParameterValue?
            switch answers[field.id] {
            case .value(let supplied): value = supplied
            case .omit: value = nil
            case nil: value = field.defaultValue
            }
            guard let value else {
                if field.required { throw CommandParameterError.missingValue(index) }
                continue
            }
            do { try field.validate(value) } catch { throw CommandParameterError.invalidValue(index) }
            bytes += CommandParameterAnswer.value(value).retainedByteCount
            guard bytes <= CommandParameterForm.maximumValueBytes else { throw CommandParameterError.valuesTooLarge }
        }
    }

    /// 保留原始保存定义；派发对象没有保存 ID 或 Codable，不能把运行答案写回定义。
    public static func prepare(input: String, step: WorkflowStep, command: SavedCommand,
                               answers: [String: CommandParameterAnswer] = [:]) throws -> PreparedCommandInvocation {
        try validateAnswers(answers, step: step, command: command)
        guard let form = command.parameterForm else {
            return try .prepare(apply(input, to: command))
        }
        guard input.utf8.count <= CommandParameterForm.maximumValueBytes else { throw CommandParameterError.valuesTooLarge }
        var resolved: [String: CommandParameterAnswer] = [:]
        for (index, field) in form.fields.enumerated() {
            switch step.commandParameters?[field.id] {
            case .literal(let value): resolved[field.id] = .value(value)
            case .omit: resolved[field.id] = .omit
            case .stepInput:
                do { resolved[field.id] = .value(try field.parse(input)) }
                catch { throw CommandParameterError.invalidValue(index) }
            case .promptAtRun: resolved[field.id] = answers[field.id]
            case nil: break
            }
        }
        return try .prepare(command, answers: resolved)
    }
}

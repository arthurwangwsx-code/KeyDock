import Foundation
import AgentCore
import AutomationCore
import ExecutionCore

struct AutomationParameterGroup: Identifiable, Sendable {
    let id: UUID
    let title: String
    let definitionFingerprint: String
    let fields: [CommandParameterDefinition]
}

/// 参数表单的 UI 原文与答案都只有本次呈现生命周期；不参与 Codable 或配置导出。
enum AutomationParameterValidation {
    static func validate(_ answers: [UUID: [String: CommandParameterAnswer]], groups: [AutomationParameterGroup],
                         requireValues: Bool = true) throws {
        let ids = Set(groups.map(\.id))
        guard ids.count == groups.count, Set(answers.keys).isSubset(of: ids) else { throw CommandParameterError.unknownAnswer }
        var bytes = 0
        for group in groups {
            let supplied = answers[group.id] ?? [:]
            guard Set(supplied.keys).isSubset(of: Set(group.fields.map(\.id))) else { throw CommandParameterError.unknownAnswer }
            for (index, field) in group.fields.enumerated() {
                let value: CommandParameterValue?
                switch supplied[field.id] {
                case .value(let answer): value = answer
                case .omit: value = nil
                case nil: value = field.defaultValue
                }
                guard let value else {
                    if requireValues && field.required { throw CommandParameterError.missingValue(index) }
                    continue
                }
                do { try field.validate(value) } catch { throw CommandParameterError.invalidValue(index) }
                bytes += CommandParameterAnswer.value(value).retainedByteCount
                guard bytes <= CommandParameterForm.maximumValueBytes else { throw CommandParameterError.valuesTooLarge }
            }
        }
    }

    static func validateArguments(_ prepared: [PreparedCommandInvocation]) throws {
        var bytes = 0
        for invocation in prepared where invocation.form != nil {
            for argument in invocation.execution.arguments {
                bytes += argument.utf8.count
                guard bytes <= CommandParameterForm.maximumArgumentBytes else { throw CommandParameterError.argumentsTooLarge }
            }
        }
    }
}

extension WorkbenchModel {
    func agentParameterGroups(_ definition: AgentDefinition) throws -> [AutomationParameterGroup] {
        guard Set(configuration.savedCommands.map(\.id)).count == configuration.savedCommands.count else { throw AgentToolError.invalidDefinition }
        let commands = configuration.savedCommands.filter { definition.allowedCommandIDs.contains($0.id) }
        guard Set(commands.map(\.id)) == definition.allowedCommandIDs else { throw AgentToolError.invalidDefinition }
        return try commands.compactMap { command in
            try command.validate()
            guard !command.interactive else { throw AgentToolError.invalidDefinition }
            guard let form = command.parameterForm else { return nil }
            guard let origin = commandDefinitionRevisions.origin(for: command) else { throw CommandParameterError.invalidInput }
            guard let fingerprint = objectFingerprint([origin.fingerprint, origin.generation.uuidString]) else { throw CommandParameterError.invalidInput }
            return .init(id: command.id, title: command.name,
                         definitionFingerprint: fingerprint, fields: form.fields)
        }
    }

    func workflowParameterGroups(_ definition: WorkflowDefinition) throws -> [AutomationParameterGroup] {
        guard Set(configuration.savedCommands.map(\.id)).count == configuration.savedCommands.count else { throw WorkflowCompileError.duplicateCatalogID }
        return try definition.steps.enumerated().compactMap { index, step in
            guard case .savedCommand(let id) = step.operation else { return nil }
            guard let command = configuration.savedCommands.first(where: { $0.id == id }) else { throw WorkflowCompileError.missingCommand(id) }
            try WorkflowCommandBinding.validate(step: step, command: command)
            guard let form = command.parameterForm else { return nil }
            let fields = form.fields.filter { step.commandParameters?[$0.id] == .promptAtRun }
            guard !fields.isEmpty else { return nil }
            guard let bindingFingerprint = SavedItemIdentity.fingerprint(step) else { throw CommandParameterError.invalidInput }
            guard let origin = commandDefinitionRevisions.origin(for: command) else { throw CommandParameterError.invalidInput }
            guard let fingerprint = objectFingerprint([origin.fingerprint, origin.generation.uuidString, bindingFingerprint]) else { throw CommandParameterError.invalidInput }
            return .init(id: step.id, title: String(index + 1) + ". " + command.name,
                         definitionFingerprint: fingerprint, fields: fields)
        }
    }

    func prepareAgentCommands(_ definition: AgentDefinition, answers: [UUID: [String: CommandParameterAnswer]]) throws -> [PreparedCommandInvocation] {
        try definition.validate()
        try AutomationParameterValidation.validate(answers, groups: agentParameterGroups(definition))
        let selected = configuration.savedCommands.filter { definition.allowedCommandIDs.contains($0.id) }
        let prepared = try selected.map { try PreparedCommandInvocation.prepare($0, answers: answers[$0.id] ?? [:]) }
        try AutomationParameterValidation.validateArguments(prepared)
        if prepared.contains(where: { $0.form != nil }) {
            let contract = try FrozenCommandContribution(requireCommandContribution())
            for invocation in prepared where invocation.form != nil {
                // 预览和运行共享同一纯构造校验，须在provider或凭据读取前检查实际转义后的审批正文。
                _ = try SavedCommandAITool.make(prepared: invocation, resourceFingerprint: contract.fingerprint(invocation),
                    runner: processRunner, version: contract.execution.toolVersion, executionToolID: contract.execution.toolID,
                    actionID: contract.action.toolID, actionVersion: contract.action.toolVersion)
            }
        }
        return prepared
    }

    /// 返回可静态预览的步骤；前序输出必须在真正派发前解析，不能用空字符串冒充。
    func workflowParameterPreviews(_ definition: WorkflowDefinition, input: String?,
                                   answers: [UUID: [String: CommandParameterAnswer]]) throws -> [UUID: PreparedCommandInvocation] {
        try AutomationParameterValidation.validate(answers, groups: workflowParameterGroups(definition))
        var previews: [UUID: PreparedCommandInvocation] = [:]
        for step in definition.steps {
            guard case .savedCommand(let id) = step.operation,
                  let command = configuration.savedCommands.first(where: { $0.id == id }) else { continue }
            try WorkflowCommandBinding.validateAnswers(answers[step.id] ?? [:], step: step, command: command)
            guard command.parameterForm != nil else { continue }
            let resolvedInput: String
            if step.commandParameters?.values.contains(.stepInput) == true {
                switch step.input {
                case .literal(let value): resolvedInput = value
                case .workflowInput: guard let input else { continue }; resolvedInput = input
                case .previousOutput: continue
                }
            } else { resolvedInput = "" }
            previews[step.id] = try WorkflowCommandBinding.prepare(input: resolvedInput, step: step, command: command, answers: answers[step.id] ?? [:])
        }
        try AutomationParameterValidation.validateArguments(Array(previews.values))
        return previews
    }

    /// 复用同一份全局预算，execution owner 在实际 worker drain 后释放。
    func reserveAutomationParameterExecution(_ id: UUID, commands: [SavedCommand]) -> Bool {
        let forms = commands.filter { $0.parameterForm != nil }
        guard !forms.isEmpty else { return true }
        guard commandPreparationBudgets[id] == nil, !isShuttingDown else { return false }
        var definitionBytes = 0
        for command in forms {
            guard let encoded = try? JSONEncoder().encode(command), encoded.count <= 4 * 1_048_576 - definitionBytes else { return false }
            definitionBytes += encoded.count
        }
        let bytes = 2 * definitionBytes + 8 * CommandParameterForm.maximumArgumentBytes
            + 2 * CommandParameterForm.maximumValueBytes + 65_536
        commandPreparationBudgets[id] = .init(bytes: bytes, presentationOwned: false, executionID: id)
        guard makeSessionRoom() else { commandPreparationBudgets[id] = nil; return false }
        return true
    }

    func validateAttemptAutomationParameters(_ review: AttemptPreparationReview, input: String,
                                            answers: [UUID: [String: CommandParameterAnswer]]) throws {
        guard let definition = SavedRunDefinition.resolve(review.definition, in: configuration) else { throw AttemptPreparationError.changed }
        switch definition {
        case .agent(let value): _ = try prepareAgentCommands(value, answers: answers)
        case .workflow(let value): _ = try workflowParameterPreviews(value, input: input, answers: answers)
        default: guard answers.isEmpty else { throw CommandParameterError.unknownAnswer }
        }
    }
}

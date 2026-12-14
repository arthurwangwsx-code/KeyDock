import Foundation
import Testing
import ExecutionCore
@testable import AutomationCore

@Suite struct WorkflowCommandParameterTests {
    private func command(_ kind: CommandParameterKind = .text, defaultValue: CommandParameterValue? = nil) -> SavedCommand {
        .init(name: "Synthetic typed command", executable: "/usr/bin/printf", workingDirectory: "/tmp",
              parameterForm: .init(fields: [.init(id: "value", label: "Value", kind: kind, defaultValue: defaultValue)],
                                   arguments: [.literal("%s"), .value(field: "value")]))
    }
    @Test func sourceBindingsRemainTypedAndPerStepWithoutShellExpansion() throws {
        let command = command(), input = "$(touch impossible) ; $HOME * \"quoted\"\n中文🙂"
        let dynamic = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["value": .stepInput])
        let prompted = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["value": .promptAtRun])
        let fixed = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["value": .literal(.text("literal"))])
        let first = try WorkflowCommandBinding.prepare(input: input, step: dynamic, command: command)
        let second = try WorkflowCommandBinding.prepare(input: "ignored", step: prompted, command: command, answers: ["value": .value(.text("typed answer"))])
        let third = try WorkflowCommandBinding.prepare(input: input, step: fixed, command: command)
        #expect(first.execution.arguments == ["%s", input] && first.definition == command && first.definition.arguments.isEmpty)
        #expect(second.execution.arguments == ["%s", "typed answer"] && third.execution.arguments == ["%s", "literal"])
        #expect(throws: WorkflowParameterBindingError.answersForUnpromptedField) {
            try WorkflowCommandBinding.prepare(input: input, step: fixed, command: command, answers: ["value": .value(.text("override"))])
        }
    }
    @Test func defaultsOptionalOmissionAndFalseKeepDistinctArgv() throws {
        let command = SavedCommand(name: "Synthetic flags", executable: "/usr/bin/printf", workingDirectory: "/tmp",
            parameterForm: .init(fields: [
                .init(id: "text", label: "Text", kind: .text, required: false, defaultValue: .text("default")),
                .init(id: "flag", label: "Flag", kind: .boolean, defaultValue: .boolean(true))
            ], arguments: [.value(field: "text"), .flag(name: "--flag", field: "flag")]))
        let defaults = WorkflowStep(operation: .savedCommand(command.id), commandParameters: [:])
        let omitted = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["text": .omit, "flag": .literal(.boolean(false))])
        #expect(try WorkflowCommandBinding.prepare(input: "", step: defaults, command: command).execution.arguments == ["default", "--flag"])
        #expect(try WorkflowCommandBinding.prepare(input: "", step: omitted, command: command).execution.arguments.isEmpty)
        let missing = WorkflowStep(operation: .savedCommand(command.id))
        #expect(throws: WorkflowParameterBindingError.bindingsRequired) { try WorkflowCommandBinding.validate(step: missing, command: command) }
    }
    @Test func staticScheduleCompilationRejectsEveryUnresolvedSource() throws {
        let command = command(.integer(minimum: 1, maximum: 9), defaultValue: .integer(2))
        func compile(_ step: WorkflowStep) throws {
            _ = try WorkflowCompiler.compile(.init(name: "Synthetic schedule", steps: [step]),
                availableCommandIDs: [command.id], availableAIActionIDs: [], allowsInteraction: false, commandDefinitions: [command])
        }
        try compile(.init(operation: .savedCommand(command.id), commandParameters: [:]))
        try compile(.init(operation: .savedCommand(command.id), input: .literal("7"), commandParameters: ["value": .stepInput]))
        for source in [WorkflowCommandParameterBinding.stepInput, .promptAtRun] {
            #expect(throws: WorkflowParameterBindingError.interactionRequired) {
                try compile(.init(operation: .savedCommand(command.id), commandParameters: ["value": source]))
            }
        }
        #expect(throws: CommandParameterError.invalidValue(0)) {
            try compile(.init(operation: .savedCommand(command.id), input: .literal("10"), commandParameters: ["value": .stepInput]))
        }
    }
    @Test func compileRequiresDefinitionsAndRejectsBindingShapeAbuse() throws {
        let command = command()
        let step = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["value": .promptAtRun])
        #expect(throws: WorkflowCompileError.missingCommand(command.id)) {
            try WorkflowCompiler.compile(.init(name: "Missing command catalog", steps: [step]), availableCommandIDs: [command.id], availableAIActionIDs: [])
        }
        let plan = try WorkflowCompiler.compile(.init(name: "Synthetic prompt", steps: [step]), availableCommandIDs: [command.id],
                                                availableAIActionIDs: [], commandDefinitions: [command])
        #expect(plan.requiresParameterInput && !plan.requiresInitialInput(commandsUsingInput: []))
        let nonCommand = WorkflowStep(operation: .transform(.trim), commandParameters: [:])
        #expect(throws: WorkflowParameterBindingError.bindingsForNonCommand) {
            try WorkflowCompiler.compile(.init(name: "Invalid binding target", steps: [nonCommand]), availableCommandIDs: [], availableAIActionIDs: [])
        }
        var unknown = step; unknown.commandParameters = ["unknown": .promptAtRun]
        #expect(throws: WorkflowParameterBindingError.unknownField) { try WorkflowCommandBinding.validate(step: unknown, command: command) }
    }
    @Test func dynamicInputIsParsedAtDispatchAndMissingPromptIsNeverInvented() throws {
        let command = command(.integer(minimum: 0, maximum: 100))
        let dynamic = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["value": .stepInput])
        try WorkflowCommandBinding.validate(step: dynamic, command: command)
        #expect(throws: CommandParameterError.invalidValue(0)) { try WorkflowCommandBinding.prepare(input: "-", step: dynamic, command: command) }
        #expect(try WorkflowCommandBinding.prepare(input: "12", step: dynamic, command: command).execution.arguments == ["%s", "12"])
        let prompt = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["value": .promptAtRun])
        #expect(throws: CommandParameterError.missingValue(0)) { try WorkflowCommandBinding.prepare(input: "12", step: prompt, command: command) }
    }
    @Test func fixedCommandEncodingAndBindingStayOnTheLegacyPath() throws {
        let command = SavedCommand(name: "Fixed command", executable: "/usr/bin/printf", arguments: ["%s", "{{input}}"], workingDirectory: "/tmp")
        let step = WorkflowStep(operation: .savedCommand(command.id))
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(step)) as? [String: Any])
        #expect(object["commandParameters"] == nil)
        let prepared = try WorkflowCommandBinding.prepare(input: "exact input", step: step, command: command)
        #expect(prepared.form == nil && prepared.execution.arguments == ["%s", "exact input"])
        var invalid = step; invalid.commandParameters = [:]
        #expect(throws: WorkflowParameterBindingError.bindingsForFixedCommand) { try WorkflowCommandBinding.validate(step: invalid, command: command) }
    }
}

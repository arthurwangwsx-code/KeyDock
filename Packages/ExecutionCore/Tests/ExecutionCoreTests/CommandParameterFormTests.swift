import Foundation
import Testing
@testable import ExecutionCore

struct CommandParameterFormTests {
    @Test func defaultsOmissionEmptyAndFalseHaveDistinctArgumentShapes() throws {
        let form = CommandParameterForm(fields: [
            .init(id: "text", label: "Synthetic text", kind: .text, required: false, defaultValue: .text("default")),
            .init(id: "count", label: "Synthetic count", kind: .integer(minimum: -2, maximum: 2), defaultValue: .integer(0)),
            .init(id: "verbose", label: "Synthetic flag", kind: .boolean, defaultValue: .boolean(false))
        ], arguments: [.literal("run"), .option(name: "--text", field: "text"), .option(name: "--count", field: "count"), .flag(name: "--verbose", field: "verbose"), .value(field: "verbose")])
        #expect(try form.resolve([:]) == ["run", "--text", "default", "--count", "0", "false"])
        #expect(try form.resolve(["text": .value(.text("")), "verbose": .value(.boolean(true))]) == ["run", "--text", "", "--count", "0", "--verbose", "true"])
        #expect(try form.resolve(["text": .omit]) == ["run", "--count", "0", "false"])
        #expect(throws: CommandParameterError.missingValue(2)) { try form.resolve(["verbose": .omit]) }
        #expect(throws: CommandParameterError.unknownAnswer) { try form.resolve(["unknown": .value(.text("private answer"))]) }
        let requiredEmpty = CommandParameterForm(fields: [.init(id: "text", label: "Synthetic required text", kind: .text, defaultValue: .text(""))], arguments: [.value(field: "text")])
        #expect(try requiredEmpty.resolve([:]) == [""])
        #expect(try requiredEmpty.resolve(["text": .value(.text(""))]) == [""])
    }
    @Test func typedParsingRejectsOverflowWhitespaceAndWrongShapes() throws {
        let integer = CommandParameterDefinition(id: "number", label: "Synthetic number", kind: .integer(minimum: nil, maximum: nil))
        #expect(try integer.parse(String(Int64.min)) == .integer(Int64.min))
        #expect(try integer.parse(String(Int64.max)) == .integer(Int64.max))
        #expect(try integer.parse("-0") == .integer(0))
        for invalid in ["9223372036854775808", "-9223372036854775809", " 1", "1 ", "+1", "", "-", "١", "1.0"] {
            #expect(throws: CommandParameterError.invalidInput) { try integer.parse(invalid) }
        }
        let flag = CommandParameterDefinition(id: "flag", label: "Synthetic bool", kind: .boolean)
        #expect(try flag.parse("false") == .boolean(false))
        #expect(try CommandParameterForm(fields: [flag], arguments: [.option(name: "enabled", field: "flag")]).resolve(["flag": .value(.boolean(false))]) == ["enabled", "false"])
        #expect(throws: CommandParameterError.invalidInput) { try flag.parse("False") }
        let form = CommandParameterForm(fields: [integer], arguments: [.value(field: "number")])
        #expect(throws: CommandParameterError.invalidValue(0)) { try form.resolve(["number": .value(.text("1"))]) }
    }
    @Test func unicodeChoicesAndEqualityUseExactUTF8InsteadOfCanonicalEquivalence() throws {
        let composed = "é", decomposed = "e\u{301}"
        #expect(composed == decomposed)
        let field = CommandParameterDefinition(id: "choice", label: "Synthetic choice", kind: .choice([composed, decomposed]))
        let form = CommandParameterForm(fields: [field], arguments: [.value(field: "choice")])
        let result = try form.resolve(["choice": .value(.choice(decomposed))])
        let selected = try #require(result.first)
        #expect(Data(selected.utf8) == Data(decomposed.utf8))
        #expect(CommandParameterValue.choice(composed) != .choice(decomposed))
        #expect(CommandArgumentPart.literal(composed) != .literal(decomposed))
        #expect(CommandParameterKind.choice([composed]) != .choice([decomposed]))
        let duplicate = CommandParameterForm(fields: [.init(id: "choice", label: "Synthetic", kind: .choice([composed, composed]))], arguments: [.value(field: "choice")])
        #expect(throws: CommandParameterError.invalidField(0)) { try duplicate.validate() }
    }
    @Test func definitionAndReferenceErrorsPrecedeAnswerResolution() throws {
        let field = CommandParameterDefinition(id: "value", label: "Synthetic", kind: .text)
        for invalidID in ["", "1field", "has space", "界", String(repeating: "a", count: 33)] {
            #expect(throws: CommandParameterError.invalidField(0)) {
                try CommandParameterForm(fields: [.init(id: invalidID, label: "Synthetic", kind: .text)], arguments: []).validate()
            }
        }
        #expect(throws: CommandParameterError.invalidPart(0)) { try CommandParameterForm(fields: [], arguments: [.literal("bad\0literal")]).validate() }
        #expect(throws: CommandParameterError.duplicateField(1)) { try CommandParameterForm(fields: [field, field], arguments: [.value(field: "value")]).validate() }
        #expect(throws: CommandParameterError.unusedField(0)) { try CommandParameterForm(fields: [field], arguments: [.literal("literal")]).validate() }
        #expect(throws: CommandParameterError.unknownField(0)) { try CommandParameterForm(fields: [field], arguments: [.value(field: "unknown")]).validate() }
        #expect(throws: CommandParameterError.invalidPart(0)) { try CommandParameterForm(fields: [field], arguments: [.flag(name: "--flag", field: "value")]).validate() }
        for invalidName in ["", "--", "has space", "line\nbreak", "bad\0name"] {
            #expect(throws: CommandParameterError.invalidPart(0)) { try CommandParameterForm(fields: [field], arguments: [.option(name: invalidName, field: "value")]).validate() }
        }
        let badDefault = CommandParameterDefinition(id: "number", label: "Synthetic", kind: .integer(minimum: 0, maximum: 1), defaultValue: .integer(2))
        #expect(throws: CommandParameterError.invalidField(0)) {
            try CommandParameterForm(fields: [badDefault], arguments: [.value(field: "number")]).resolve(["number": .value(.integer(1))])
        }
        let invalidBounds = CommandParameterDefinition(id: "number", label: "Synthetic", kind: .integer(minimum: 2, maximum: 1))
        #expect(throws: CommandParameterError.invalidField(0)) { try CommandParameterForm(fields: [invalidBounds], arguments: [.value(field: "number")]).validate() }
    }
    @Test func limitsAreInclusiveAndRepeatedReferencesHaveAnIndependentOutputBudget() throws {
        let field = CommandParameterDefinition(id: "text", label: "Synthetic", kind: .text)
        let exact = String(repeating: "界", count: 43_690) + "ab"
        #expect(exact.utf8.count == CommandParameterForm.maximumValueBytes)
        let form = CommandParameterForm(fields: [field], arguments: [.literal(String(repeating: "x", count: 65_536)), .value(field: "text")])
        #expect(try form.resolve(["text": .value(.text(exact))]).reduce(0, { $0 + $1.utf8.count }) == CommandParameterForm.maximumArgumentBytes)
        let over = CommandParameterForm(fields: [field], arguments: [.literal(String(repeating: "x", count: 65_537)), .value(field: "text")])
        #expect(throws: CommandParameterError.argumentsTooLarge) { try over.resolve(["text": .value(.text(exact))]) }
        let repeated = CommandParameterForm(fields: [field], arguments: [.value(field: "text"), .value(field: "text")])
        #expect(throws: CommandParameterError.argumentsTooLarge) { try repeated.resolve(["text": .value(.text(exact))]) }
        #expect(throws: CommandParameterError.invalidValue(0)) { try form.resolve(["text": .value(.text(exact + "c"))]) }
        let second = CommandParameterDefinition(id: "second", label: "Synthetic second", kind: .text)
        let aggregate = CommandParameterForm(fields: [field, second], arguments: [.value(field: "text"), .value(field: "second")])
        let half = String(repeating: "x", count: 65_536)
        #expect(try aggregate.resolve(["text": .value(.text(half)), "second": .value(.text(half))]).count == 2)
        #expect(throws: CommandParameterError.valuesTooLarge) { try aggregate.resolve(["text": .value(.text(half)), "second": .value(.text(half + "x"))]) }
    }
    @Test func definitionChoiceFieldAndPartBudgetsAreBounded() throws {
        let fields = (0..<32).map { CommandParameterDefinition(id: "field\($0)", label: "Synthetic", kind: .text, required: false) }
        let arguments = fields.map { CommandArgumentPart.value(field: $0.id) }
        try CommandParameterForm(fields: fields, arguments: arguments).validate()
        #expect(throws: CommandParameterError.tooManyFields) { try CommandParameterForm(fields: fields + [.init(id: "extra", label: "Synthetic", kind: .text)], arguments: arguments).validate() }
        let many = CommandParameterForm(fields: [fields[0]], arguments: Array(repeating: .option(name: "--value", field: fields[0].id), count: 256))
        #expect(try many.resolve([fields[0].id: .value(.text("x"))]).count == 512)
        #expect(throws: CommandParameterError.tooManyParts) { try CommandParameterForm(fields: [], arguments: Array(repeating: .literal(""), count: 257)).validate() }
        try CommandParameterForm(fields: [], arguments: [.literal(String(repeating: "x", count: CommandParameterForm.maximumDefinitionBytes))]).validate()
        #expect(throws: CommandParameterError.definitionTooLarge) { try CommandParameterForm(fields: [], arguments: [.literal(String(repeating: "x", count: CommandParameterForm.maximumDefinitionBytes + 1))]).validate() }
        let choices = (0..<64).map(String.init)
        try CommandParameterForm(fields: [.init(id: "choice", label: "Synthetic", kind: .choice(choices))], arguments: [.value(field: "choice")]).validate()
        #expect(throws: CommandParameterError.invalidField(0)) { try CommandParameterForm(fields: [.init(id: "choice", label: "Synthetic", kind: .choice(choices + ["extra"]))], arguments: [.value(field: "choice")]).validate() }
    }
    @Test func pathValuesArePreservedWithoutFilesystemResolution() throws {
        for kind in [CommandParameterKind.filePath, .directoryPath] {
            let field = CommandParameterDefinition(id: "path", label: "Synthetic path", kind: kind)
            let path = "/synthetic-not-required-to-exist/$HOME/../name with space\n界"
            #expect(try field.parse(path) == .path(path))
            #expect(try field.parse("/" + String(repeating: "x", count: 4_095)) == .path("/" + String(repeating: "x", count: 4_095)))
            for invalid in ["relative", "~/file", "$HOME/file", "/nul\0path", "/" + String(repeating: "x", count: 4_096)] {
                #expect(throws: CommandParameterError.invalidInput) { try field.parse(invalid) }
            }
        }
    }
    @Test func preparationPreservesTheDefinitionAndProducesOnlyCompleteArgumentAtoms() throws {
        let text = "space 'quote' \"double\" $(not-a-command) `not-a-command` $HOME;\n界"
        var base = SavedCommand(name: "Synthetic", executable: "/synthetic/executable", workingDirectory: "/synthetic/directory", environment: ["SYNTHETIC": "kept"], timeout: 42, interactive: true, shellMode: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let form = CommandParameterForm(fields: [.init(id: "text", label: "Synthetic", kind: .text)], arguments: [.literal("--"), .value(field: "text")])
        base.parameterForm = form
        let original = try encoder.encode(base)
        let prepared = try PreparedCommandInvocation.prepare(base, answers: ["text": .value(.text(text))])
        #expect(prepared.execution.arguments == ["--", text] && prepared.execution.interactive && prepared.execution.shellMode)
        #expect(prepared.execution.executable == base.executable && prepared.execution.workingDirectory == base.workingDirectory && prepared.execution.environment == base.environment && prepared.execution.timeout == base.timeout)
        #expect(try encoder.encode(prepared.definition) == original)
        base.executable = "/synthetic/next-executable"; base.environment["SYNTHETIC"] = "next"
        #expect(prepared.execution.executable == "/synthetic/executable" && prepared.execution.environment["SYNTHETIC"] == "kept")
        var conflicting = base; conflicting.arguments = ["old literal"]
        #expect(throws: CommandParameterError.conflictingArgumentSources) { try PreparedCommandInvocation.prepare(conflicting, answers: ["text": .value(.text(text))]) }
        #expect(throws: CommandParameterError.invalidValue(0)) { try form.resolve(["text": .value(.text("bad\0value"))]) }
    }
    @Test func fixedModeKeepsItsExistingValidationAndDoesNotInheritTheNewArgumentCap() throws {
        let arguments = [String(repeating: "x", count: 200_000)]
        let command = SavedCommand(name: "Synthetic fixed", executable: "/synthetic/program", arguments: arguments, workingDirectory: "/synthetic")
        #expect(try PreparedCommandInvocation.prepare(command).execution.arguments == arguments)
        #expect(throws: CommandParameterError.answersForFixedCommand) { try PreparedCommandInvocation.prepare(command, answers: ["text": .value(.text("answer"))]) }
        #expect(try CommandParameterForm(fields: [], arguments: []).resolve([:]).isEmpty)
    }
    @Test func definitionRoundTripPreservesDefaultsAndExactUnicodeBytes() throws {
        let form = CommandParameterForm(fields: [.init(id: "text", label: "Synthetic e\u{301}", kind: .text, defaultValue: .text("e\u{301}"))], arguments: [.value(field: "text")])
        let bytes = try JSONEncoder().encode(form)
        let decoded = try JSONDecoder().decode(CommandParameterForm.self, from: bytes)
        let argument = try #require(try decoded.resolve([:]).first)
        #expect(decoded == form && Data(argument.utf8) == Data("e\u{301}".utf8))
    }
}

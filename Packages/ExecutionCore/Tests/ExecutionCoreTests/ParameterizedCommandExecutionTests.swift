import Foundation
import Testing
@testable import ExecutionCore

@Suite(.serialized) struct ParameterizedCommandExecutionTests {
    private func command(defaultValue: CommandParameterValue? = nil, interactive: Bool = false) -> SavedCommand {
        .init(name: "Synthetic parameter command", executable: "/usr/bin/printf", workingDirectory: "/tmp", interactive: interactive,
            parameterForm: .init(fields: [.init(id: "text", label: "Synthetic text", kind: .text, defaultValue: defaultValue)],
                                 arguments: [.literal("%s\n"), .value(field: "text")]))
    }

    @Test func definitionOwnsItsModeAndFixedEncodingStaysLegacy() throws {
        let fixed = SavedCommand(name: "Synthetic fixed", executable: "/synthetic/program", arguments: [], workingDirectory: "/synthetic")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let raw = try encoder.encode(fixed), object = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        #expect(Set(object.keys) == ["id", "name", "executable", "arguments", "workingDirectory", "environment", "timeout", "interactive", "shellMode"])
        #expect(try JSONDecoder().decode(SavedCommand.self, from: raw) == fixed)
        let required = command()
        #expect(throws: CommandParameterError.missingValue(0)) { try PreparedCommandInvocation.prepare(required) }
        let defaulted = command(defaultValue: .text("Synthetic default"))
        #expect(try PreparedCommandInvocation.prepare(defaulted).execution.arguments == ["%s\n", "Synthetic default"])
        var conflicting = required; conflicting.arguments = ["Synthetic fixed argument"]
        #expect(throws: CommandParameterError.conflictingArgumentSources) { try conflicting.validate() }
        #expect(throws: CommandParameterError.conflictingArgumentSources) { try encoder.encode(conflicting) }
        var null = object; null["parameterForm"] = NSNull()
        #expect(throws: (any Error).self) { try JSONDecoder().decode(SavedCommand.self, from: JSONSerialization.data(withJSONObject: null)) }
        let prepared = try PreparedCommandInvocation.prepare(required, answers: ["text": .value(.text("RUNTIME_ANSWER_SENTINEL"))])
        #expect(!String(decoding: try encoder.encode(prepared.definition), as: UTF8.self).contains("RUNTIME_ANSWER_SENTINEL"))
    }

    @Test func unpreparedDefaultsNeverSpawnButPreparedArgvRemainsLiteral() async throws {
        let runner = ProcessRunner(), blocked = command(defaultValue: .text("Synthetic default")), blockedID = UUID()
        var rejected: [ProcessEvent] = []
        for await event in await runner.run(blocked, id: blockedID) { rejected.append(event) }
        #expect(rejected == [.finished(.init(state: .failed, message: "process.parametersRequired"))])
        await runner.waitForCompletion(blockedID)
        let text = "space 'quote' \"double\" $(synthetic_no_exec) `synthetic_no_exec` $HOME;界"
        let prepared = try PreparedCommandInvocation.prepare(blocked, answers: ["text": .value(.text(text))]), id = UUID()
        var output = "", started = 0, result: ProcessResult?
        for await event in await runner.run(prepared, id: id) {
            switch event { case .started: started += 1; case .output(let value, _): output += value; case .finished(let value): result = value }
        }
        await runner.waitForCompletion(id)
        #expect(started == 1 && result?.state == .succeeded && output == text + "\n")
        #expect(prepared.definition.arguments.isEmpty && prepared.definition.parameterForm != nil)
    }

    @Test func oldWorkflowAndTerminalRejectFormsIncludingDefaults() throws {
        let form = command(defaultValue: .text("Synthetic default"), interactive: true)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Synthetic-not-written-" + UUID().uuidString + ".command")
        #expect(throws: SavedCommandValidationError.parametersRequired) { try TerminalLaunchScript.make(command: form, launchFile: file) }
        var workflow = form; workflow.interactive = false
        #expect(throws: SavedCommandValidationError.parametersRequired) { try WorkflowCommandBinding.apply("Synthetic input", to: workflow) }
        let prepared = try PreparedCommandInvocation.prepare(form, answers: ["text": .value(.text("Synthetic 'quoted' value"))])
        let script = try TerminalLaunchScript.make(invocation: prepared, launchFile: file)
        #expect(script.contains("'Synthetic '\"'\"'quoted'\"'\"' value'"))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func parameterShapeNeedsNewEnvelopeAndRestoresWithoutAnswers() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-ParameterShape-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try InvocationStore(directory: root), id = UUID()
        let reference = RunDefinitionReference(kind: .savedCommand, definitionID: UUID(), fingerprint: String(repeating: "a", count: 64))
        _ = try await store.begin(id: id, name: "Synthetic command", runDefinition: reference, inputShape: .unretainedCommandParameters)
        let file = root.appendingPathComponent("invocations.json"), data = try Data(contentsOf: file)
        var body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["version"] as? Int == 7)
        let restored = try InvocationStore(directory: root), receipt = try #require(await restored.list().first)
        #expect(receipt.state == .interrupted && receipt.inputShape == .unretainedCommandParameters && receipt.runAttempt?.definition == reference)
        for version in 1...6 {
            body["version"] = version; try JSONSerialization.data(withJSONObject: body).write(to: file)
            #expect(throws: (any Error).self) { try InvocationStore(directory: root) }
        }
        try data.write(to: file)
        let wrong = RunDefinitionReference(kind: .agent, definitionID: UUID(), definitionVersion: 1, fingerprint: String(repeating: "b", count: 64))
        await #expect(throws: InvocationStoreError.invalidMetadata) { try await store.begin(id: UUID(), name: "Synthetic invalid shape", runDefinition: wrong, inputShape: .unretainedCommandParameters) }
    }
}

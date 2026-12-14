import Foundation
import Testing
import AgentCore
import AutomationCore
import ExecutionCore
@testable import WorkbenchFeature

@Suite(.serialized) @MainActor struct AutomationParameterFormatTests {
    @Test func schemaEightAndExportFiveCarryDefinitionsButNoRuntimeAnswers() throws {
        var configuration = AppConfiguration(); configuration.agents = []
        let command = SavedCommand(name: "Synthetic parameter definition", executable: "/usr/bin/printf", workingDirectory: "/tmp",
            parameterForm: .init(fields: [.init(id: "text", label: "Text", kind: .text)], arguments: [.literal("%s"), .value(field: "text")]))
        let step = WorkflowStep(operation: .savedCommand(command.id), commandParameters: ["text": .promptAtRun])
        let workflow = WorkflowDefinition(name: "Synthetic bound workflow", steps: [step])
        configuration.savedCommands = [command]; configuration.workflows = [workflow]
        let encoder = JSONEncoder(), data = try encoder.encode(configuration)
        #expect(try JSONDecoder().decode(AppConfiguration.self, from: data).workflows == [workflow])
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["schemaVersion"] as? Int == 8)
        for version in 1...7 {
            var legacy = object; legacy["schemaVersion"] = version
            if version < 7 { legacy["savedCommands"] = [] }
            if version < 6 { legacy.removeValue(forKey: "aiImageSettings") }
            if version < 3 { legacy.removeValue(forKey: "savedApplicationActions") }
            if version < 2 { legacy.removeValue(forKey: "aiModelSettings"); legacy.removeValue(forKey: "aiSettingsRevision") }
            #expect(throws: (any Error).self) { try JSONDecoder().decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: legacy)) }
        }
        _ = try WorkflowCommandBinding.prepare(input: "", step: step, command: command, answers: ["text": .value(.text("AUTOMATION_EXPORT_RUNTIME_SENTINEL"))])
        let export = try ConfigurationExportProjection.make(source: ConfigurationExportFixture.source(configuration), sections: [.definitions])
        let document = try #require(JSONSerialization.jsonObject(with: export.data) as? [String: Any])
        let definitions = try #require(document["definitions"] as? [String: Any])
        let workflows = try #require(definitions["workflows"] as? [[String: Any]])
        let steps = try #require(workflows[0]["steps"] as? [[String: Any]])
        #expect(definitions["schemaVersion"] as? Int == 5 && steps[0]["commandParameters"] != nil)
        #expect(!export.preview.contains("AUTOMATION_EXPORT_RUNTIME_SENTINEL"))
        var rows = try #require(object["workflows"] as? [[String: Any]])
        var nullSteps = try #require(rows[0]["steps"] as? [[String: Any]])
        nullSteps[0]["commandParameters"] = NSNull(); rows[0]["steps"] = nullSteps; object["workflows"] = rows
        #expect(throws: (any Error).self) { try JSONDecoder().decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: object)) }
    }
    @Test func parameterFingerprintAndApprovalResourceCoverExactBindingsWithoutChangingLegacy() throws {
        let command = SavedCommand(name: "Synthetic exact parameter", executable: "/usr/bin/printf", workingDirectory: "/tmp",
            parameterForm: .init(fields: [.init(id: "text", label: "Text", kind: .text)], arguments: [.literal("%s"), .value(field: "text")]))
        var workflow = WorkflowDefinition(name: "Synthetic precise bindings", steps: [.init(operation: .savedCommand(command.id), commandParameters: ["text": .literal(.text("é"))])])
        let first = try RunDefinitionFingerprint.reference(workflow)
        workflow.steps[0].commandParameters = ["text": .literal(.text("e\u{301}"))]
        #expect(try RunDefinitionFingerprint.reference(workflow) != first)
        let a = try PreparedCommandInvocation.prepare(command, answers: ["text": .value(.text("one"))])
        let b = try PreparedCommandInvocation.prepare(command, answers: ["text": .value(.text("two"))])
        let contract = try FrozenCommandContribution(manifest: SavedCommandContribution.manifest())
        #expect(try contract.fingerprint(a) != contract.fingerprint(b))
        #expect(try RunDefinitionFingerprint.reference(a.definition) == RunDefinitionFingerprint.reference(b.definition))
        let fixed = SavedCommand(name: "Legacy fixed", executable: "/usr/bin/printf", arguments: ["%s", "old"], workingDirectory: "/tmp")
        #expect(try contract.fingerprint(PreparedCommandInvocation.prepare(fixed)) == contract.fingerprint(fixed))
    }
}

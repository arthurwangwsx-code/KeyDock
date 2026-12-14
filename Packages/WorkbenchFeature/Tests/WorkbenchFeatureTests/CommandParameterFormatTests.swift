import Foundation
import Testing
import ExecutionCore
import AgentCore
import AICore
import AutomationCore
import MacAdapters
@testable import WorkbenchFeature

@Suite(.serialized) @MainActor struct CommandParameterFormatTests {
    private func command() -> SavedCommand {
        .init(name: "Synthetic form", executable: "/synthetic/program", workingDirectory: "/synthetic",
            parameterForm: .init(fields: [.init(id: "text", label: "Synthetic text", kind: .text)], arguments: [.value(field: "text")]))
    }

    @Test func currentRoundTripAndLegacyHeadersCannotHideTheNewMode() throws {
        var configuration = AppConfiguration(); configuration.agents = []
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let original = try #require(JSONSerialization.jsonObject(with: encoder.encode(configuration)) as? [String: Any])
        let form = try #require(JSONSerialization.jsonObject(with: encoder.encode(command())) as? [String: Any])
        for version in 1...6 {
            var legacy = original; legacy["schemaVersion"] = version
            if version < 6 { legacy.removeValue(forKey: "aiImageSettings") }
            if version < 3 { legacy.removeValue(forKey: "savedApplicationActions") }
            if version < 2 { legacy.removeValue(forKey: "aiModelSettings"); legacy.removeValue(forKey: "aiSettingsRevision") }
            #expect(try decoder.decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: legacy)).schemaVersion == AppConfiguration.currentSchemaVersion)
            for row in [form, ["parameterForm": NSNull()]] {
                legacy["savedCommands"] = [row]
                #expect(throws: (any Error).self) { try decoder.decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: legacy)) }
            }
        }
        configuration.savedCommands = [command()]
        let decoded = try decoder.decode(AppConfiguration.self, from: encoder.encode(configuration))
        #expect(decoded.schemaVersion == AppConfiguration.currentSchemaVersion && decoded.savedCommands == configuration.savedCommands)
    }

    @Test func definitionFingerprintExcludesAnswersAndPreservesExactDefaults() throws {
        var definition = command()
        let original = try RunDefinitionFingerprint.reference(definition)
        let prepared = try PreparedCommandInvocation.prepare(definition, answers: ["text": .value(.text("RUNTIME_SENTINEL"))])
        #expect(try RunDefinitionFingerprint.reference(prepared.definition) == original)
        definition.parameterForm = .init(fields: [.init(id: "text", label: "Synthetic text", kind: .text, defaultValue: .text("é"))], arguments: [.value(field: "text")])
        let composed = try RunDefinitionFingerprint.reference(definition)
        definition.parameterForm = .init(fields: [.init(id: "text", label: "Synthetic text", kind: .text, defaultValue: .text("e\u{301}"))], arguments: [.value(field: "text")])
        #expect(try RunDefinitionFingerprint.reference(definition) != composed)
        #expect(original != composed)
        definition.parameterForm = nil
        #expect(try RunDefinitionFingerprint.reference(definition) != original)
    }

    @Test func exportIncludesDefinitionsAndDefaultsButNeverPreparedAnswers() throws {
        var configuration = AppConfiguration(); configuration.agents = []; configuration.savedCommands = [command()]
        _ = try PreparedCommandInvocation.prepare(configuration.savedCommands[0], answers: ["text": .value(.text("RUNTIME_SENTINEL"))])
        let export = try ConfigurationExportProjection.make(source: ConfigurationExportFixture.source(configuration), sections: [.definitions])
        let body = try #require(JSONSerialization.jsonObject(with: export.data) as? [String: Any])
        let definitions = try #require(body["definitions"] as? [String: Any]), commands = try #require(definitions["commands"] as? [[String: Any]])
        #expect(definitions["schemaVersion"] as? Int == 5 && commands.first?["parameterForm"] != nil)
        #expect(!export.preview.contains("RUNTIME_SENTINEL"))
        // 合法语义预算可在JSON中六倍转义；不能套1MiB单值上限误拒绝完整定义。
        configuration.savedCommands[0].parameterForm = .init(fields: [], arguments: [.literal(String(repeating: "\u{1}", count: CommandParameterForm.maximumArgumentBytes))])
        let large = try ConfigurationExportProjection.make(source: ConfigurationExportFixture.source(configuration), sections: [.definitions])
        #expect(large.data.count > 1_048_576 && large.data.count <= ConfigurationExportBudget.maximumBytes)
    }

    @Test func everyLegacyHostPathRefusesFormsBeforeCredentialsTasksOrIntent() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-CommandFormHost-" + UUID().uuidString)
        var credentialReads = 0
        let store = try WorkbenchModel(dataDirectory: directory, allowContextCapture: true,
            clipboardWriter: { _ in }, clipboardChangeCount: { 0 }, clipboardReader: { nil },
            credentialReader: { _ in credentialReads += 1; throw CocoaError(.fileReadUnknown) }, credentialWriter: { _, _ in },
            applicationCatalog: ApplicationCatalog(roots: []), languageApplier: { _ in })
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        store.updateSessionConfiguration { $0.endpoint = "https://synthetic.invalid/v1" }; store.updateSessionConfiguration { $0.model = "synthetic-model" }
        let settings = try store.resolveAISettings(scene: .agent, override: .init(), requiresTools: true)
        #expect(throws: (any Error).self) { try store.provider(settings: settings) }
        #expect(credentialReads == 1); credentialReads = 0
        let definition = command(); #expect(store.saveCommand(definition))
        #expect(store.runCommand(definition) == nil)
        let resolved = try store.prepareCommandContribution(definition)
        #expect(store.runPreparedCommand(definition, resolved: resolved, caller: .user, showWorkspace: false) == nil)
        let item = try #require(store.catalog.first { $0.id == "command." + definition.id.uuidString })
        store.execute(item); store.execute(item, caller: .shortcut)
        var agent = AgentDefinition(); agent.allowedCommandIDs = [definition.id]
        #expect(throws: (any Error).self) { try store.agentWorkspacePreview(agent) }
        #expect(store.runAgent(agent, input: "Synthetic task") == nil)
        let workflow = WorkflowDefinition(name: "Synthetic flow", steps: [.init(operation: .savedCommand(definition.id))])
        #expect(throws: (any Error).self) { try store.compileWorkflow(workflow) }
        #expect(store.runWorkflow(workflow, input: "Synthetic input") == nil)
        #expect(store.tasks.isEmpty && credentialReads == 0)
        #expect(await store.invocationStore.list().isEmpty)
        #expect(await store.aiInvocationStore.list().isEmpty)
        #expect(await store.agentToolStore.list().isEmpty)
    }
}

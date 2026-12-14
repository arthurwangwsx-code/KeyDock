import Foundation
import Testing
import AICore
@testable import WorkbenchFeature

@Suite(.serialized) @MainActor struct AIImageConfigurationTests {
    private func legacy(_ canonical: [String: Any], version: Int) -> [String: Any] {
        var value = canonical; value["schemaVersion"] = version; value.removeValue(forKey: "aiImageSettings")
        if version < 3 { value.removeValue(forKey: "savedApplicationActions") }
        if version == 1 { value.removeValue(forKey: "aiModelSettings"); value.removeValue(forKey: "aiSettingsRevision") }
        value["agents"] = (value["agents"] as! [[String: Any]]).map { row in
            var row = row
            if version < 4 { row.removeValue(forKey: "maxRunTokens") }
            if version < 5 { row.removeValue(forKey: "estimatedCostLimit") }
            row.removeValue(forKey: "allowedBuiltinCapabilities")
            return row
        }
        return value
    }
    @Test func legacySchemasMigrateReadOnlyAndCannotSmuggleImageSettings() throws {
        let canonical = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(AppConfiguration())) as? [String: Any])
        for version in 1...5 {
            var old = legacy(canonical, version: version)
            let bytes = try JSONSerialization.data(withJSONObject: old)
            let first = try JSONDecoder().decode(AppConfiguration.self, from: bytes)
            let second = try JSONDecoder().decode(AppConfiguration.self, from: bytes)
            #expect(first.schemaVersion == AppConfiguration.currentSchemaVersion && first.aiImageSettings == .init())
            #expect(first.aiSettingsRevision == second.aiSettingsRevision)
            let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as? [String: Any])
            #expect(encoded["schemaVersion"] as? Int == AppConfiguration.currentSchemaVersion && encoded["aiImageSettings"] != nil)
            old["aiImageSettings"] = canonical["aiImageSettings"]
            #expect(throws: (any Error).self) { try JSONDecoder().decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: old)) }
        }
    }
    @Test func currentSchemaRequiresExplicitValidImageMetadataWithoutRewritingBadBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-ImageSchema-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("bad-image-settings.json")
        let canonical = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(AppConfiguration())) as? [String: Any])
        for invalid: Any in [NSNull(), [:], ["defaults": "inherit", "scenes": [:], "declarations": []],
                             ["defaults": "automatic", "scenes": ["unknown": "disabled"], "declarations": []]] {
            var document = canonical; document["aiImageSettings"] = invalid
            let bytes = try JSONSerialization.data(withJSONObject: document); try bytes.write(to: path)
            #expect(throws: (any Error).self) { try JSONDecoder().decode(AppConfiguration.self, from: Data(contentsOf: path)) }
            #expect(try Data(contentsOf: path) == bytes)
        }
        var missing = canonical; missing.removeValue(forKey: "aiImageSettings")
        #expect(throws: (any Error).self) { try JSONDecoder().decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: missing)) }
    }
    @Test func settingsDraftSavesScenesAndDeclarationsAndRevokesSettingsABA() async throws {
        let f = try WorkflowIntegrationFixture(); await f.stopAutomaticWork()
        let endpoint = "https://synthetic.invalid/chat/completions", model = "synthetic-A"
        let before = f.store.configuration.aiSettingsRevision
        var images = AIImageSettings(defaults: .disabled, scenes: [AIScene.translation.rawValue: .automatic])
        try images.setDeclared(true, for: .init(endpoint: URL(string: endpoint)!, model: model))
        #expect(f.store.saveAPIConfiguration(endpoint: endpoint, modelName: model, localHTTP: false,
            tokenParameter: "max_completion_tokens", apiKey: "", imageSettings: images))
        let savedRevision = f.store.configuration.aiSettingsRevision
        #expect(savedRevision != before)
        let session = SettingsSession(store: f.store)
        #expect(session.aiImageSettings == images)
        let text = try f.store.resolveAISettings(scene: .text)
        #expect(!text.configuration.imageInputEnabled)
        let translation = try f.store.resolveAISettings(scene: .translation)
        #expect(AIImageInputPolicy.evidence(for: translation.configuration) == .userDeclaration)
        session.aiImageSettings.scenes[AIScene.translation.rawValue] = .disabled
        #expect(f.store.configuration.aiImageSettings == images)
        #expect(session.saveQuickAIConfiguration(in: f.store))
        let middle = f.store.configuration.aiSettingsRevision
        #expect(middle != savedRevision)
        #expect(f.store.saveAPIConfiguration(endpoint: endpoint, modelName: model, localHTTP: false,
            tokenParameter: "max_completion_tokens", apiKey: "", imageSettings: images))
        #expect(f.store.configuration.aiSettingsRevision != middle && f.store.configuration.aiSettingsRevision != savedRevision)
        let disk = try JSONDecoder().decode(AppConfiguration.self, from: Data(contentsOf: f.directory.appendingPathComponent("configuration.json")))
        #expect(disk.schemaVersion == AppConfiguration.currentSchemaVersion && disk.aiImageSettings == images)
        #expect(AIImageInputPolicy.evidence(for: translation.configuration) == .userDeclaration)
        await f.cleanup()
    }
    @Test func invalidSettingsFailBeforeAnyCredentialReadOrWrite() async throws {
        let f = try WorkflowIntegrationFixture(allowContextCapture: true); await f.stopAutomaticWork()
        let path = f.directory.appendingPathComponent("configuration.json"), bytes = try Data(contentsOf: path)
        #expect(!f.store.saveAPIConfiguration(endpoint: "https://synthetic.invalid/chat/completions", modelName: "synthetic-A",
            localHTTP: false, tokenParameter: "max_completion_tokens", apiKey: "synthetic-key-not-real",
            imageSettings: .init(defaults: .inherit)))
        #expect(try Data(contentsOf: path) == bytes && f.store.configuration.aiImageSettings == .init())
        await f.cleanup()
    }
    @Test func definitionExportContainsOnlyBoundedImagePolicyMetadata() throws {
        var configuration = AppConfiguration()
        configuration.aiImageSettings = .init(defaults: .disabled, scenes: [AIScene.summary.rawValue: .automatic],
            declarations: [.init(endpoint: URL(string: "https://synthetic.invalid/chat/completions")!, model: "synthetic-A", requestProtocol: .responses)])
        let frozen = try ConfigurationExportProjection.make(source: ConfigurationExportFixture.source(configuration), sections: [.resources])
        let document = try ConfigurationExportFixture.object(frozen)
        let resources = try #require(document["resources"] as? [String: Any]), service = try #require(resources["aiService"] as? [String: Any])
        let images = try #require(service["imageSettings"] as? [String: Any])
        #expect(resources["schemaVersion"] as? Int == 4 && images["defaults"] as? String == "disabled")
        #expect(service["imageCatalogVersion"] as? String == AIImageInputPolicy.catalogVersion)
        let declaration = try #require((images["declarations"] as? [[String: Any]])?.first)
        #expect(Set(declaration.keys) == ["serviceFingerprint", "model", "requestProtocol"])
        #expect(!frozen.preview.contains("data:image/") && !frozen.preview.contains("pixelWidth"))
    }
}

import Foundation
import Testing
import AgentCore
import CommandCore
import AICore
import ExecutionCore
@testable import WorkbenchFeature

struct AgentBuiltinProjectionTests {
    @Test(arguments: [1, 2, 3, 4]) func emptyAllowlistPreservesEachLegacyProjectionAndRemovingItRestoresTheSameReference(_ version: Int) throws {
        var value = AgentDefinition()
        if version >= 2 { value.modelOptions = .init(model: "synthetic", maxOutputTokens: 32) }
        if version >= 3 { value.maxRunTokens = 100 }
        if version >= 4 { value.estimatedCostLimit = .init(currency: "USD", maximumAmount: "0.01") }
        let baseline = try RunDefinitionFingerprint.reference(value)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        object.removeValue(forKey: "allowedBuiltinCapabilities")
        let legacy = try JSONDecoder().decode(AgentDefinition.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(try RunDefinitionFingerprint.reference(legacy) == baseline)
        value.allowedBuiltinCapabilities = [BuiltinTextCapabilities.trimV1]
        #expect(try RunDefinitionFingerprint.reference(value) != baseline)
        value.allowedBuiltinCapabilities = []
        #expect(try RunDefinitionFingerprint.reference(value) == baseline)
    }

    @Test func nonemptyReferenceOrderIsStableAndExactVersionChangesTheFingerprint() throws {
        let first = try CommandExecutionReference(toolID: "synthetic.text.a", toolVersion: 1)
        let second = try CommandExecutionReference(toolID: "synthetic.text.b", toolVersion: 1)
        var value = AgentDefinition(); value.allowedBuiltinCapabilities = [first, second]
        let baseline = try RunDefinitionFingerprint.reference(value)
        value.allowedBuiltinCapabilities = [second, first]
        #expect(try RunDefinitionFingerprint.reference(value) == baseline)
        value.allowedBuiltinCapabilities = [first, try .init(toolID: second.toolID, toolVersion: 2)]
        #expect(try RunDefinitionFingerprint.reference(value) != baseline)
    }

    @Test func exportKeepsTheFrozenReferenceAndRejectsUnavailableVersions() throws {
        var configuration = AppConfiguration()
        configuration.agents[0].allowedBuiltinCapabilities = [BuiltinTextCapabilities.trimV1]
        let source = try ConfigurationExportFixture.source(configuration)
        let export = try ConfigurationExportProjection.make(source: source, sections: [.definitions])
        let document = try ConfigurationExportFixture.object(export)
        let definitions = try #require(document["definitions"] as? [String: Any])
        let agents = try #require(definitions["agents"] as? [[String: Any]])
        let references = try #require(agents.first?["allowedBuiltinCapabilities"] as? [[String: Any]])
        #expect(references.count == 1 && references[0]["toolID"] as? String == "keydock.text.trim" && references[0]["toolVersion"] as? Int == 1)
        configuration.agents[0].allowedBuiltinCapabilities = [try .init(toolID: "keydock.text.trim", toolVersion: 2)]
        let unavailable = try ConfigurationExportFixture.source(configuration)
        #expect(throws: ConfigurationExportError.self) { try ConfigurationExportProjection.make(source: unavailable, sections: [.definitions]) }
    }

    @Test func configurationEightRequiresExplicitAllowlistAndLegacyHeadersCannotSmuggleIt() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let current = try #require(JSONSerialization.jsonObject(with: encoder.encode(AppConfiguration())) as? [String: Any])
        #expect(current["schemaVersion"] as? Int == 8)
        let agents = try #require(current["agents"] as? [[String: Any]])
        for version in 1...7 {
            var body = current; body["schemaVersion"] = version
            if version < 6 { body.removeValue(forKey: "aiImageSettings") }
            if version < 3 { body.removeValue(forKey: "savedApplicationActions") }
            if version == 1 { body.removeValue(forKey: "aiModelSettings"); body.removeValue(forKey: "aiSettingsRevision") }
            let rows = agents.map { value in
                var row = value
                if version < 5 { row.removeValue(forKey: "estimatedCostLimit") }
                if version < 4 { row.removeValue(forKey: "maxRunTokens") }
                return row
            }
            body["agents"] = rows
            #expect(throws: (any Error).self) { try decoder.decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: body)) }
            body["agents"] = rows.map { value in var row = value; row.removeValue(forKey: "allowedBuiltinCapabilities"); return row }
            let old = try decoder.decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: body))
            #expect(old.agents.allSatisfy { $0.allowedBuiltinCapabilities.isEmpty })
        }
        var missing = current
        missing["agents"] = agents.map { value in var row = value; row.removeValue(forKey: "allowedBuiltinCapabilities"); return row }
        #expect(throws: (any Error).self) { try decoder.decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: missing)) }
    }
}

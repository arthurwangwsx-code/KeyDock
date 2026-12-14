import Foundation
import Testing
import AgentCore
import AICore
import ExecutionCore
import MacAdapters
@testable import WorkbenchFeature

@Suite(.serialized) @MainActor struct AgentCostConfigurationTests {
    @Test func costDraftKeepsRawInputAcrossEditsAndDisableUntilValidSave() async throws {
        try await withStoreHTTPFixture(path: "agent") { f in
            let session = WorkspaceSession()
            session.setAgentCostThresholdEnabled(true)
            #expect(!session.hasValidAgentCostThresholdDraft && session.agentCostCurrencyText.isEmpty)
            session.setAgentCostCurrencyText("USD"); session.setAgentCostAmountText("bad amount")
            session.agentProfile.name = "Synthetic retained cost draft"
            #expect(session.agentCostAmountText == "bad amount" && !session.hasValidAgentCostThresholdDraft)
            #expect(!session.saveAgentProfile(in: f.store))
            session.setAgentCostThresholdEnabled(false)
            #expect(session.hasValidAgentCostThresholdDraft && session.agentCostAmountText == "bad amount")
            session.setAgentCostThresholdEnabled(true)
            #expect(!session.hasValidAgentCostThresholdDraft)
            session.setAgentCostAmountText(" 0.000000000000000001 ")
            #expect(session.hasValidAgentCostThresholdDraft)
            #expect(session.saveAgentProfile(in: f.store))
            #expect(session.agentProfile.estimatedCostLimit == .init(currency: "USD", maximumAmount: "0.000000000000000001"))
            let stats = try await f.server.stats(); #expect(stats["post_requests"] == 0)
        }
    }
    @Test func schemaFiveRequiresExplicitNullableCostAndOldBytesMigrateReadOnly() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let current = try #require(JSONSerialization.jsonObject(with: encoder.encode(AppConfiguration())) as? [String: Any])
        let agents = try #require(current["agents"] as? [[String: Any]])
        #expect(current["schemaVersion"] as? Int == AppConfiguration.currentSchemaVersion && agents[0]["estimatedCostLimit"] is NSNull)
        for version in 1...4 {
            var body = current; body["schemaVersion"] = version; body.removeValue(forKey: "aiImageSettings")
            if version < 3 { body.removeValue(forKey: "savedApplicationActions") }
            if version == 1 { body.removeValue(forKey: "aiModelSettings"); body.removeValue(forKey: "aiSettingsRevision") }
            body["agents"] = agents.map { value in var row = value; row.removeValue(forKey: "allowedBuiltinCapabilities"); if version < 4 { row.removeValue(forKey: "maxRunTokens") }; return row }
            #expect(throws: (any Error).self) { try decoder.decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: body)) }
            body["agents"] = (body["agents"] as! [[String: Any]]).map { value in var row = value; row.removeValue(forKey: "estimatedCostLimit"); return row }
            let old = try JSONSerialization.data(withJSONObject: body)
            let first = try decoder.decode(AppConfiguration.self, from: old), second = try decoder.decode(AppConfiguration.self, from: old)
            #expect(first.schemaVersion == AppConfiguration.currentSchemaVersion && first.agents[0].estimatedCostLimit == nil && second.agents == first.agents)
        }
        for value: Any in [0, true, "0.1", [:], ["currency": "usd", "maximumAmount": "1"],
                           ["currency": "USD", "maximumAmount": "0"], ["currency": "USD", "maximumAmount": "1e-3"]] {
            var body = current, rows = agents; rows[0]["estimatedCostLimit"] = value; body["agents"] = rows
            #expect(throws: (any Error).self) { try decoder.decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: body)) }
        }
        var body = current, missing = agents; missing[0].removeValue(forKey: "estimatedCostLimit"); body["agents"] = missing
        #expect(throws: (any Error).self) { try decoder.decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: body)) }
    }

    @Test func frozenContractSharesExactRateAndKeepsLegacyFingerprintsStable() async throws {
        try await withStoreHTTPFixture(path: "agent") { f in
            let settings = try f.store.resolveAISettings(scene: .agent, requiresTools: true)
            let off = AgentDefinition(), legacy = try RunDefinitionFingerprint.reference(off)
            let disabled = try f.store.freezeAgentRunContract(off, settings: settings)
            let rate = AIRateDefinition(endpointFingerprint: AIServiceIdentity.fingerprint(settings.configuration.serviceIdentityEndpoint),
                model: settings.configuration.model, currency: "USD", inputPerMillion: "1", outputPerMillion: "2")
            f.store.updateSessionConfiguration { $0.aiRates = [rate] }
            #expect(try f.store.freezeAgentRunContract(off, settings: settings).fingerprint == disabled.fingerprint)
            var enabled = off; enabled.estimatedCostLimit = .init(currency: "USD", maximumAmount: "0.001")
            let contract = try f.store.freezeAgentRunContract(enabled, settings: settings)
            let service = try f.store.provider(settings: settings, contract: contract)
            #expect(service.usageRecorder?.frozenRate == contract.frozenRate)
            #expect(contract.initialEstimatedCostBudget?.rateFingerprint == contract.frozenRate?.basisFingerprint)
            #expect(contract.fingerprint != disabled.fingerprint && contract.estimatedCostLimit == enabled.estimatedCostLimit)
            #expect(try RunDefinitionFingerprint.reference(enabled) != legacy)
            let repeated = try f.store.freezeAgentRunContract(enabled, settings: settings)
            #expect(repeated.fingerprint == contract.fingerprint)
            f.store.updateSessionConfiguration { $0.aiRates[0].revision = UUID() }
            #expect(try f.store.freezeAgentRunContract(enabled, settings: settings).fingerprint != contract.fingerprint)
            #expect(service.usageRecorder?.frozenRate?.rate == rate)
            enabled.estimatedCostLimit = nil
            #expect(try RunDefinitionFingerprint.reference(enabled) == legacy)
            let stats = try await f.server.stats(); #expect(stats["post_requests"] == 0)
        }
    }

    @Test func costConfigurationIsSavedAndExportedWithoutUsageFacts() async throws {
        try await withStoreHTTPFixture(path: "agent") { f in
            var definition = AgentDefinition(); definition.estimatedCostLimit = .init(currency: "EUR", maximumAmount: "0.000000000000000001")
            #expect(f.store.saveAgent(definition))
            let disk = try JSONDecoder().decode(AppConfiguration.self, from: Data(contentsOf: f.directory.appendingPathComponent("configuration.json")))
            #expect(disk.schemaVersion == AppConfiguration.currentSchemaVersion && disk.agents.first { $0.id == definition.id }?.estimatedCostLimit == definition.estimatedCostLimit)
            let export = try ConfigurationExportProjection.make(source: ConfigurationExportFixture.source(disk), sections: [.definitions])
            let body = try #require(JSONSerialization.jsonObject(with: export.data) as? [String: Any])
            let definitions = try #require(body["definitions"] as? [String: Any]), rows = try #require(definitions["agents"] as? [[String: Any]])
            let row = try #require(rows.first { $0["id"] as? String == definition.id.uuidString })
            let limit = try #require(row["estimatedCostLimit"] as? [String: String])
            #expect(definitions["schemaVersion"] as? Int == 5 && limit["currency"] == "EUR" && limit["maximumAmount"] == definition.estimatedCostLimit?.maximumAmount)
            #expect(!export.preview.contains("knownAmount") && !export.preview.contains("rateFingerprint"))
        }
    }
}

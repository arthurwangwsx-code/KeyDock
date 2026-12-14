import Foundation
import Testing
import AgentCore
import CommandCore

struct AgentBuiltinDefinitionTests {
    @Test func legacyMissingAllowlistDecodesEmptyAndRoundTripsWithoutExtraAuthority() throws {
        let original = AgentDefinition()
        #expect(original.allowedBuiltinCapabilities.isEmpty)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        #expect((object["allowedBuiltinCapabilities"] as? [Any])?.isEmpty == true)
        object.removeValue(forKey: "allowedBuiltinCapabilities")
        let legacy = try JSONDecoder().decode(AgentDefinition.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(legacy == original && legacy.allowedBuiltinCapabilities.isEmpty)
        #expect(try JSONDecoder().decode(AgentDefinition.self, from: JSONEncoder().encode(legacy)) == original)
    }

    @Test func builtinReferencesHaveTheirOwnLimitAndShareTheTotalToolBudget() throws {
        var value = AgentDefinition()
        value.allowedBuiltinCapabilities = Set(try (0..<16).map { try CommandExecutionReference(toolID: "synthetic.text.\($0)", toolVersion: 1) })
        value.allowedCommandIDs = Set((0..<32).map { _ in UUID() })
        value.allowedMCPServerIDs = [UUID()]
        value.allowedMCPToolNames = Set((0..<15).map { "mcp_synthetic_\($0)" })
        try value.validate()
        value.allowedMCPToolNames.insert("mcp_synthetic_16")
        #expect(throws: AgentToolError.invalidDefinition) { try value.validate() }
        value.allowedMCPToolNames = []
        value.allowedBuiltinCapabilities.insert(try .init(toolID: "synthetic.text.extra", toolVersion: 1))
        #expect(throws: AgentToolError.invalidDefinition) { try value.validate() }
    }

    @Test func malformedDuplicateAndOversizedNewAllowlistNeverDecodesAsEmptyAuthority() throws {
        let original = AgentDefinition()
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        let reference: [String: Any] = ["toolID": "keydock.text.trim", "toolVersion": 1]
        let bad: [Any] = [NSNull(), [reference, reference], [["toolID": "keydock.text.trim", "toolVersion": 0]],
            [["toolID": "undotted", "toolVersion": 1]], [["toolID": "keydock.text.trim", "toolVersion": true]],
            (0..<17).map { ["toolID": "synthetic.text.\($0)", "toolVersion": 1] }]
        for value in bad {
            object["allowedBuiltinCapabilities"] = value
            #expect(throws: (any Error).self) { try JSONDecoder().decode(AgentDefinition.self, from: JSONSerialization.data(withJSONObject: object)) }
        }
    }
}

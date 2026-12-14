import Foundation
import Testing
@testable import ExecutionCore

@Suite struct InvocationAutomationParameterShapeTests {
    @Test(arguments: [RecoverableRunKind.agent, .workflow]) func shapeSurvivesRestoreAndRequiresEnvelopeEight(_ kind: RecoverableRunKind) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Synthetic-AutomationShape-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try InvocationStore(directory: directory), id = UUID()
        let reference = RunDefinitionReference(kind: kind, definitionID: UUID(), definitionVersion: 1, fingerprint: String(repeating: "a", count: 64))
        let begun = try await store.begin(id: id, name: "Synthetic automation", runDefinition: reference, inputShape: .unretainedAutomationCommandParameters)
        let stamp = try #require(begun.runStamp)
        await #expect(throws: InvocationStoreError.staleRecovery) {
            try await store.finish(id: id, result: .init(state: .succeeded))
        }
        try await store.finish(id: id, result: .init(state: .succeeded), expectedRunStamp: stamp)
        let file = directory.appendingPathComponent("invocations.json"), bytes = try Data(contentsOf: file)
        let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(object["version"] as? Int == 8)
        let reopened = try InvocationStore(directory: directory)
        #expect(await reopened.list().first?.inputShape == .unretainedAutomationCommandParameters)
        for version in 1...7 {
            var legacy = object; legacy["version"] = version
            let invalid = try JSONSerialization.data(withJSONObject: legacy)
            try invalid.write(to: file)
            #expect(throws: (any Error).self) { try InvocationStore(directory: directory) }
            #expect(try Data(contentsOf: file) == invalid)
        }
    }
    @Test func wrongRecoverableKindIsRejectedBeforeIntentButUnsavedRunsStillKeepShape() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Synthetic-AutomationKind-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try InvocationStore(directory: directory)
        let reference = RunDefinitionReference(kind: .savedCommand, definitionID: UUID(), fingerprint: String(repeating: "b", count: 64))
        await #expect(throws: InvocationStoreError.invalidMetadata) {
            try await store.begin(id: UUID(), name: "Synthetic mismatch", runDefinition: reference, inputShape: .unretainedAutomationCommandParameters)
        }
        #expect(await store.list().isEmpty)
        let id = UUID()
        _ = try await store.begin(id: id, name: "Unsaved synthetic automation", inputShape: .unretainedAutomationCommandParameters)
        #expect(await store.list().first?.inputShape == .unretainedAutomationCommandParameters)
    }
}

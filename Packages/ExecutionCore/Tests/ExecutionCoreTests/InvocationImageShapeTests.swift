import Foundation
import Testing
@testable import ExecutionCore

@Suite struct InvocationImageShapeTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Synthetic-ImageShape-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
    @Test(arguments: [false, true]) func savedAndUnsavedInputsKeepTheirShapeAcrossColdRestore(_ saved: Bool) async throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try InvocationStore(directory: root), id = UUID()
        let definition: RunDefinitionReference? = saved ? .init(kind: .aiAction, definitionID: UUID(), definitionVersion: 1, fingerprint: String(repeating: "a", count: 64)) : nil
        let begun = try await store.begin(id: id, name: "AI action", runDefinition: definition, inputShape: .unretainedImage)
        #expect(begun.receipt.inputShape == .unretainedImage)
        let file = root.appendingPathComponent("invocations.json"), raw = try Data(contentsOf: file)
        let object = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        #expect(object["version"] as? Int == 6)
        let reopened = try InvocationStore(directory: root), row = try #require(await reopened.list().first)
        #expect(row.inputShape == .unretainedImage && row.state == .interrupted)
        #expect(row.runAttempt?.definition == definition)
        #expect(!String(decoding: raw, as: UTF8.self).contains("base64") && !String(decoding: raw, as: UTF8.self).contains(".png"))
    }
    @Test func oldEnvelopesNullAndUnknownShapesDoNotRewriteBytes() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let row = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(InvocationReceipt(id: UUID(), name: "AI action", state: .succeeded, inputShape: .unretainedImage))) as? [String: Any])
        let file = root.appendingPathComponent("invocations.json")
        for version in 1...6 {
            let shapes: [Any] = version == 6 ? [NSNull(), "futureImageShape"] : ["unretainedImage"]
            for shape in shapes {
                var invalid = row; invalid["inputShape"] = shape
                let bytes = try JSONSerialization.data(withJSONObject: ["version": version, "receipts": [invalid]])
                try bytes.write(to: file)
                #expect(throws: (any Error).self) { try InvocationStore(directory: root) }
                #expect(try Data(contentsOf: file) == bytes)
            }
        }
    }
}

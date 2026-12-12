import Foundation
import Darwin
import Testing
@testable import MacAdapters

struct AppBundleResourceReaderTests {
    @Test func readsOnlyThePackagedResourceAndDoesNotChangePublicBundlePermissions() throws {
        let fixture = try BundleResourceFixture(); defer { fixture.remove() }
        let original = Data("MIT License\nSynthetic license text.\n".utf8)
        let file = fixture.resources.appendingPathComponent("LICENSE.txt")
        try original.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(try fixture.reader.read(.license) == original)
        #expect(try Data(contentsOf: file) == original)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o644)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.resources.path) == ["LICENSE.txt"])
    }
    @Test(arguments: [AppBundleResource.license, .buildInfo]) func exactByteBoundAndOverLimit(resource: AppBundleResource) throws {
        let fixture = try BundleResourceFixture(); defer { fixture.remove() }
        let file = fixture.resources.appendingPathComponent(resource.fileName)
        let exact = Data(repeating: 65, count: resource.maximumBytes)
        try exact.write(to: file)
        #expect(try fixture.reader.read(resource) == exact)
        try (exact + Data([65])).write(to: file)
        #expect(throws: AppBundleResourceError.tooLarge) { try fixture.reader.read(resource) }
    }
    @Test func missingInvalidUTF8DirectoriesSymlinksAndFIFOAreRejected() throws {
        let fixture = try BundleResourceFixture(); defer { fixture.remove() }
        let file = fixture.resources.appendingPathComponent("LICENSE.txt")
        #expect(throws: AppBundleResourceError.missing) { try fixture.reader.read(.license) }
        try Data([0xff, 0xfe]).write(to: file)
        #expect(throws: AppBundleResourceError.invalid) { try fixture.reader.read(.license) }
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(throws: AppBundleResourceError.invalid) { try fixture.reader.read(.license) }
        try FileManager.default.removeItem(at: file)
        let other = fixture.root.appendingPathComponent("outside.txt")
        try Data("Must not follow".utf8).write(to: other)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        #expect(throws: AppBundleResourceError.unavailable) { try fixture.reader.read(.license) }
        try FileManager.default.removeItem(at: file)
        #expect(mkfifo(file.path, 0o600) == 0)
        #expect(throws: AppBundleResourceError.invalid) { try fixture.reader.read(.license) }
    }
    @Test(arguments: ["Contents", "Resources"]) func directorySymlinksAreRejected(component: String) throws {
        let fixture = try BundleResourceFixture(); defer { fixture.remove() }
        let source = component == "Contents" ? fixture.app.appendingPathComponent("Contents") : fixture.resources
        let moved = fixture.root.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: source, to: moved)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: moved)
        #expect(throws: AppBundleResourceError.unavailable) { try fixture.reader.read(.license) }
    }
    @Test func buildMetadataMatchesTheRunningBundleAndNeverDefaultsDirtyToFalse() throws {
        let commit = String(repeating: "a", count: 40)
        let info = AppBundleVersion(releaseVersion: "0.1.0-test.1", shortVersion: "0.1.0", buildNumber: "1", commit: commit)
        var object: [String: Any] = ["schemaVersion": 1, "version": "0.1.0-test.1", "buildNumber": "1",
                                   "profile": "preview", "architecture": "arm64", "source": ["commit": commit, "dirty": true],
                                   "ignoredPrivatePath": "/synthetic/not-for-display"]
        func decode() throws -> AppBuildMetadata { try .decode(JSONSerialization.data(withJSONObject: object), matching: info) }
        let value = try decode()
        #expect(value.dirty && value.commit == commit && value.version == "0.1.0-test.1")
        object["source"] = ["commit": commit]
        #expect(throws: AppBundleResourceError.invalid) { try decode() }
        object["source"] = ["commit": commit, "dirty": false]
        object["schemaVersion"] = 2
        #expect(throws: AppBundleResourceError.invalid) { try decode() }
        object["schemaVersion"] = 1; object["buildNumber"] = "2"
        #expect(throws: AppBundleResourceError.invalid) { try decode() }
        object["buildNumber"] = "1"; object["source"] = ["commit": String(repeating: "b", count: 40), "dirty": false]
        #expect(throws: AppBundleResourceError.invalid) { try decode() }
    }
    @Test func versionHasNoInventedFallbackOrControlCharacters() {
        #expect(AppBundleVersion(releaseVersion: nil, shortVersion: nil, buildNumber: nil).label == nil)
        #expect(AppBundleVersion(releaseVersion: nil, shortVersion: "1.2.3", buildNumber: "7").label == "1.2.3 (7)")
        #expect(AppBundleVersion(releaseVersion: "bad\nversion", shortVersion: nil, buildNumber: "7").label == nil)
    }
    @Test func nonFileBundleURLIsRejected() throws {
        let reader = AppBundleResourceReader(bundleURL: try #require(URL(string: "https://example.com/Synthetic.app")))
        #expect(throws: AppBundleResourceError.unavailable) { try reader.read(.license) }
    }
}

private struct BundleResourceFixture {
    let root: URL
    var app: URL { root.appendingPathComponent("Synthetic.app") }
    var resources: URL { app.appendingPathComponent("Contents/Resources") }
    var reader: AppBundleResourceReader { .init(bundleURL: app) }
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-BundleResource-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

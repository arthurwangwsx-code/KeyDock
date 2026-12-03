import Foundation
import ImageIO
import CoreGraphics
import Testing
@testable import MacAdapters

@Suite struct ExplicitImageTests {
    private func fixture(_ type: String = "public.png", width: Int = 3, height: Int = 2, orientation: Int = 1) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.1, green: 0.3, blue: 0.8, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = NSMutableData(), image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithData(output, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination)); return output as Data
    }
    private func folder() throws -> URL {
        let value = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-image-test-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: value, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]); return value
    }
    @Test(arguments: ["public.png", "public.jpeg"]) func actualFormatOverridesExtension(_ type: String) async throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("synthetic.wrong-extension"), bytes = try fixture(type); try bytes.write(to: url)
        let selection = try ExplicitImageSelection.capture(url), snapshot = try await ExplicitImageService.read(selection)
        #expect(snapshot.data == bytes && snapshot.pixelWidth == 3 && snapshot.pixelHeight == 2)
        #expect(snapshot.format == (type == "public.png" ? .png : .jpeg))
        #expect(snapshot.displayName == "synthetic.wrong-extension")
        #expect(snapshot.thumbnail.width <= 512 && snapshot.thumbnail.height <= 512)
        #expect(snapshot.thumbnail.bitsPerComponent == 8 && snapshot.thumbnail.bytesPerRow * snapshot.thumbnail.height <= 1_048_576)
    }
    @Test func selectionCannotFollowReplacementOrInPlaceMutation() async throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("synthetic.png"), bytes = try fixture(); try bytes.write(to: url)
        let beforeReplacement = try ExplicitImageSelection.capture(url)
        try bytes.write(to: url, options: .atomic)
        await #expect(throws: ExplicitImageError.changed) { try await ExplicitImageService.read(beforeReplacement) }
        let beforeMutation = try ExplicitImageSelection.capture(url)
        let handle = try FileHandle(forWritingTo: url); try handle.write(contentsOf: Data([0])); try handle.close()
        await #expect(throws: ExplicitImageError.changed) { try await ExplicitImageService.read(beforeMutation) }
    }
    @Test func previewAppliesOrientationAndEdgeLimitPrecedesFullDecode() async throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("synthetic-oriented.jpg")
        let bytes = try fixture("public.jpeg", width: 1200, height: 600, orientation: 6); try bytes.write(to: file)
        let snapshot = try await ExplicitImageService.read(file)
        #expect(snapshot.data == bytes && snapshot.pixelWidth == 1200 && snapshot.pixelHeight == 600)
        #expect(snapshot.thumbnail.width == 256 && snapshot.thumbnail.height == 512)
        #expect(snapshot.thumbnail.bitsPerComponent == 8 && snapshot.thumbnail.bytesPerRow * snapshot.thumbnail.height <= 1_048_576)
        try fixture(width: ExplicitImageService.maximumDimension + 1, height: 1).write(to: file, options: .atomic)
        await #expect(throws: ExplicitImageError.tooLarge) { try await ExplicitImageService.read(file) }
    }
    @Test func directoryReplacementSymlinksAndNonRegularFilesAreRefused() async throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let child = root.appendingPathComponent("parent", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
        let file = child.appendingPathComponent("synthetic.png"); try fixture().write(to: file)
        let selection = try ExplicitImageSelection.capture(file)
        try FileManager.default.moveItem(at: child, to: root.appendingPathComponent("old-parent"))
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false); try fixture().write(to: file)
        await #expect(throws: ExplicitImageError.changed) { try await ExplicitImageService.read(selection) }
        let link = root.appendingPathComponent("link.png"); try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(throws: ExplicitImageError.invalidFile) { try ExplicitImageSelection.capture(link) }
        #expect(throws: ExplicitImageError.invalidFile) { try ExplicitImageSelection.capture(child) }
    }
    @Test func malformedUnsupportedOversizeAndCancellationNeverReturnSnapshots() async throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("synthetic.png")
        try Data("synthetic plain text".utf8).write(to: file)
        let plain = try ExplicitImageSelection.capture(file)
        await #expect(throws: ExplicitImageError.unsupported) { try await ExplicitImageService.read(plain) }
        try fixture().dropLast(20).write(to: file, options: .atomic)
        let corrupt = try ExplicitImageSelection.capture(file)
        await #expect(throws: ExplicitImageError.invalidImage) { try await ExplicitImageService.read(corrupt) }
        var brokenCRC = try fixture(); brokenCRC[29] ^= 1; try brokenCRC.write(to: file, options: .atomic)
        let crcSelection = try ExplicitImageSelection.capture(file)
        await #expect(throws: ExplicitImageError.invalidImage) { try await ExplicitImageService.read(crcSelection) }
        try Data(repeating: 0, count: ExplicitImageService.maximumBytes + 1).write(to: file, options: .atomic)
        #expect(throws: ExplicitImageError.tooLarge) { try ExplicitImageSelection.capture(file) }
        try fixture().write(to: file, options: .atomic); let valid = try ExplicitImageSelection.capture(file)
        let task = Task { withUnsafeCurrentTask { $0?.cancel() }; return try await ExplicitImageService.read(valid) }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

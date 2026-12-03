import Foundation
import ImageIO
import Darwin
import AICore

public enum ExplicitImageError: Error, Equatable, Sendable { case invalidFile, changed, unsupported, tooLarge, invalidImage }

/// 选择时固定文件与父目录对象；异步读取不重新解释一个可能已被替换的URL。
public struct ExplicitImageSelection: Sendable {
    let root: FileSearchRootIdentity
    let name: String
    let identity: FileSearchObjectIdentity
    public let displayName: String

    public static func capture(_ url: URL) throws -> Self {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              FileSearchPOSIX.validComponent(url.lastPathComponent), url.lastPathComponent.utf8.count <= 512 else { throw ExplicitImageError.invalidFile }
        let root: FileSearchRootIdentity, descriptor: Int32
        do { (root, descriptor) = try FileSearchPOSIX.prepare(url.deletingLastPathComponent(), excludesPackages: false) }
        catch { throw ExplicitImageError.invalidFile }
        defer { Darwin.close(descriptor) }
        var info = stat()
        guard Darwin.fstatat(descriptor, url.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) == 0,
              FileSearchPOSIX.isRegularFile(info), info.st_size > 0 else { throw ExplicitImageError.invalidFile }
        guard info.st_size <= ExplicitImageService.maximumBytes else { throw ExplicitImageError.tooLarge }
        return .init(root: root, name: url.lastPathComponent, identity: .init(info), displayName: url.lastPathComponent)
    }
}

/// 原图快照不含文件URL、OCR正文或序列化入口；调用方只作当前草稿／请求使用。
public struct ExplicitImageSnapshot: Sendable {
    public typealias Format = AIImageInput.Format
    public let image: AIImageInput
    public var data: Data { image.data }
    public var format: Format { image.format }
    public var pixelWidth: Int { image.pixelWidth }
    public var pixelHeight: Int { image.pixelHeight }
    public let displayName: String
}

public enum ExplicitImageService {
    public static let maximumBytes = AIImageInput.maximumBytes
    public static let maximumPixels = AIImageInput.maximumPixels
    private static let worker = ExplicitImageWorker()
    public static func read(_ selection: ExplicitImageSelection) async throws -> ExplicitImageSnapshot {
        try Task.checkCancellation()
        return try await worker.read(selection)
    }
}

/// 全局串行解码，最坏单图RGBA约128MB；不会同时展开多个32MP图像。
private actor ExplicitImageWorker {
    func read(_ selection: ExplicitImageSelection) throws -> ExplicitImageSnapshot {
        try Task.checkCancellation()
        let parent: Int32
        do { parent = try FileSearchPOSIX.verifiedRoot(selection.root) }
        catch is CancellationError { throw CancellationError() }
        catch { throw ExplicitImageError.changed }
        defer { Darwin.close(parent) }
        let descriptor = Darwin.openat(parent, selection.name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw ExplicitImageError.changed }
        defer { Darwin.close(descriptor) }
        var before = stat()
        guard Darwin.fstat(descriptor, &before) == 0, FileSearchPOSIX.isRegularFile(before),
              FileSearchObjectIdentity(before) == selection.identity else { throw ExplicitImageError.changed }
        var bytes = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            try Task.checkCancellation()
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw ExplicitImageError.invalidFile }
            if count == 0 { break }
            guard bytes.count + count <= ExplicitImageService.maximumBytes else { throw ExplicitImageError.tooLarge }
            bytes.append(contentsOf: buffer.prefix(count))
        }
        var after = stat(), named = stat()
        guard Darwin.fstat(descriptor, &after) == 0,
              Darwin.fstatat(parent, selection.name, &named, AT_SYMLINK_NOFOLLOW) == 0,
              FileSearchObjectIdentity(after) == selection.identity, FileSearchObjectIdentity(named) == selection.identity,
              bytes.count == after.st_size else { throw ExplicitImageError.changed }
        let verified: Int32
        do { verified = try FileSearchPOSIX.verifiedRoot(selection.root) }
        catch is CancellationError { throw CancellationError() }
        catch { throw ExplicitImageError.changed }
        Darwin.close(verified)
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String? else { throw ExplicitImageError.unsupported }
        let format: ExplicitImageSnapshot.Format
        switch type { case "public.png": format = .png; case "public.jpeg": format = .jpeg; default: throw ExplicitImageError.unsupported }
        guard CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw ExplicitImageError.invalidImage }
        guard width <= ExplicitImageService.maximumPixels, height <= ExplicitImageService.maximumPixels / width else { throw ExplicitImageError.tooLarge }
        let input: AIImageInput
        do { input = try .init(data: bytes, format: format, pixelWidth: width, pixelHeight: height) }
        catch { throw ExplicitImageError.invalidImage }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0,
                [kCGImageSourceShouldCache: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              image.width == width, image.height == height, CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw ExplicitImageError.invalidImage }
        try Task.checkCancellation()
        return .init(image: input, displayName: selection.displayName)
    }
}

import Foundation
import Darwin

public enum AppBundleResource: Equatable, Sendable {
    case license, buildInfo
    var fileName: String { self == .license ? "LICENSE.txt" : "BuildInfo.json" }
    var maximumBytes: Int { self == .license ? 49_152 : 16_384 }
}

public enum AppBundleResourceError: Error, Equatable, Sendable {
    case unavailable, missing, invalid, tooLarge, changed
}

/// 只读主App已打包的两个固定资源；不查源码、不创建目录，也不读取用户配置。
public struct AppBundleResourceReader: Sendable {
    private let bundleURL: URL
    public init(bundleURL: URL = Bundle.main.bundleURL) { self.bundleURL = bundleURL }

    public func read(_ resource: AppBundleResource) throws -> Data {
        try Task.checkCancellation()
        guard bundleURL.isFileURL else { throw AppBundleResourceError.unavailable }
        let root = open(bundleURL.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw AppBundleResourceError.unavailable }
        defer { Darwin.close(root) }
        let contents = try directory(root, "Contents")
        defer { Darwin.close(contents) }
        let resources = try directory(contents, "Resources")
        defer { Darwin.close(resources) }
        let fd = openat(resources, resource.fileName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0, errno == ENOENT { throw AppBundleResourceError.missing }
        guard fd >= 0 else { throw AppBundleResourceError.unavailable }
        defer { Darwin.close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), before.st_size >= 0 else {
            throw AppBundleResourceError.invalid
        }
        guard before.st_size <= resource.maximumBytes else { throw AppBundleResourceError.tooLarge }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            try Task.checkCancellation()
            let count = Darwin.read(fd, &buffer, min(buffer.count, resource.maximumBytes + 1 - data.count))
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw AppBundleResourceError.unavailable }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
            guard data.count <= resource.maximumBytes else { throw AppBundleResourceError.tooLarge }
        }
        var after = stat(), named = stat()
        guard fstat(fd, &after) == 0,
              fstatat(resources, resource.fileName, &named, AT_SYMLINK_NOFOLLOW) == 0,
              same(before, after), same(after, named), after.st_size == data.count else { throw AppBundleResourceError.changed }
        // 同时核对目录和App入口，拒绝读取期间替换成的另一个bundle。
        try verifyDirectory(resources, parent: contents, name: "Resources")
        try verifyDirectory(contents, parent: root, name: "Contents")
        var rootInfo = stat(), pathInfo = stat()
        guard fstat(root, &rootInfo) == 0, lstat(bundleURL.path, &pathInfo) == 0,
              rootInfo.st_dev == pathInfo.st_dev, rootInfo.st_ino == pathInfo.st_ino,
              pathInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { throw AppBundleResourceError.changed }
        try Task.checkCancellation()
        guard String(data: data, encoding: .utf8) != nil else { throw AppBundleResourceError.invalid }
        return data
    }
    private func directory(_ parent: Int32, _ name: String) throws -> Int32 {
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw AppBundleResourceError.unavailable }
        return fd
    }
    private func verifyDirectory(_ fd: Int32, parent: Int32, name: String) throws {
        var opened = stat(), named = stat()
        guard fstat(fd, &opened) == 0, fstatat(parent, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
              opened.st_dev == named.st_dev, opened.st_ino == named.st_ino,
              named.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { throw AppBundleResourceError.changed }
    }
    private func same(_ a: stat, _ b: stat) -> Bool {
        a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_mode == b.st_mode && a.st_size == b.st_size &&
        a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec &&
        a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
    }
}

/// Info.plist的窄投影；不把缺失版本替换成某个历史版本。
public struct AppBundleVersion: Equatable, Sendable {
    public let releaseVersion: String?
    public let shortVersion: String?
    public let buildNumber: String?
    public let commit: String?
    public init(releaseVersion: String?, shortVersion: String?, buildNumber: String?, commit: String? = nil) {
        self.releaseVersion = Self.clean(releaseVersion); self.shortVersion = Self.clean(shortVersion)
        self.buildNumber = Self.clean(buildNumber); self.commit = Self.clean(commit)
    }
    public static var current: Self {
        let bundle = Bundle.main
        return .init(releaseVersion: bundle.object(forInfoDictionaryKey: "KeyDockReleaseVersion") as? String,
                     shortVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                     buildNumber: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                     commit: bundle.object(forInfoDictionaryKey: "KeyDockGitCommit") as? String)
    }
    public var label: String? {
        guard let version = releaseVersion ?? shortVersion else { return nil }
        return version + (buildNumber.map { " (" + $0 + ")" } ?? "")
    }
    private static func clean(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 128,
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return value
    }
}

public struct AppBuildMetadata: Equatable, Sendable {
    public let version: String
    public let buildNumber: String
    public let profile: String
    public let architecture: String
    public let commit: String
    public let dirty: Bool
    /// 只显示schema 1的固定字段；工具链路径、qualification等不会进入诊断正文。
    public static func decode(_ data: Data, matching info: AppBundleVersion) throws -> Self {
        struct Source: Decodable { let commit: String; let dirty: Bool }
        struct Metadata: Decodable {
            let schemaVersion: Int; let version: String; let buildNumber: String
            let profile: String; let architecture: String; let source: Source
        }
        guard data.count <= 16_384, let value = try? JSONDecoder().decode(Metadata.self, from: data),
              value.schemaVersion == 1, ["preview", "release", "desktop-review"].contains(value.profile),
              value.architecture == "arm64", value.source.commit.utf8.count == 40,
              value.source.commit.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let release = info.releaseVersion, release == value.version,
              let build = info.buildNumber, build == value.buildNumber,
              info.commit == value.source.commit else { throw AppBundleResourceError.invalid }
        return .init(version: value.version, buildNumber: value.buildNumber, profile: value.profile,
                     architecture: value.architecture, commit: value.source.commit, dirty: value.source.dirty)
    }
}

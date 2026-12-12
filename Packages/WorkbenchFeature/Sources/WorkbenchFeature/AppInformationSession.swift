import Foundation
import Combine
import ExecutionCore
import MacAdapters

public enum AppInformationTopic: String, CaseIterable, Identifiable, Sendable {
    case help, privacy, license
    public var id: Self { self }
    public var title: String {
        switch self {
        case .help: L("KeyDock Help")
        case .privacy: L("Privacy & Data")
        case .license: L("License")
        }
    }
}

public enum AppInformationPayload: Equatable, Sendable {
    case license(String), build(AppBuildMetadata)
}

/// 独立阅读窗口的状态，不持有WorkbenchModel或任何用户内容／授权。
@MainActor public final class AppInformationSession: ObservableObject {
    public enum State: Equatable, Sendable {
        case idle, loading, loaded(AppInformationPayload?), failed
    }
    public typealias Loader = @Sendable (AppInformationTopic) async throws -> AppInformationPayload?
    public let topic: AppInformationTopic
    public let version: AppBundleVersion
    @Published public private(set) var state: State = .idle
    @Published public private(set) var languageRevision = 0
    public private(set) var isVisible = false
    private let loader: Loader
    private let lifetime = OwnedTaskLifetime()
    private var requestID: UUID?
    private var workerID: UUID?
    private var worker: Task<Void, Never>?
    private var closed = false
    public var activeReadCount: Int { lifetime.activeCount }

    public init(topic: AppInformationTopic, version: AppBundleVersion = .current, loader: Loader? = nil) {
        self.topic = topic; self.version = version
        self.loader = loader ?? Self.bundleLoader(version: version)
    }
    public func show() {
        guard !closed, !isVisible else { return }
        isVisible = true
        if topic == .privacy { state = .loaded(nil); return }
        requestID = UUID(); state = .loading; startIfAvailable()
    }
    public func hide() {
        isVisible = false; requestID = nil; state = .idle; worker?.cancel()
    }
    public func retry() {
        guard !closed, isVisible, state == .failed else { return }
        requestID = UUID(); state = .loading; startIfAvailable()
    }
    public func refreshLanguage() { languageRevision &+= 1 }
    public func beginShutdown() { closed = true; hide(); lifetime.close() }
    public func shutdownAndWait() async { beginShutdown(); await lifetime.shutdownAndWait() }
    /// 测试与收口只等待已有worker，不关闭可再次打开的阅读会话。
    func waitForReads() async { while let worker { await worker.value } }

    private func startIfAvailable() {
        guard !closed, isVisible, workerID == nil, let id = requestID else { return }
        workerID = id
        let loader = loader, topic = topic
        worker = lifetime.start(onCompletion: { [weak self] in
            guard let self, self.workerID == id else { return }
            self.worker = nil; self.workerID = nil
            // 关闭再打开时，等原worker真实返回才启动新读取；每个主题最多一个worker。
            if self.requestID != id { self.startIfAvailable() }
        }) { [weak self] in
            do {
                let payload = try await loader(topic)
                try Task.checkCancellation()
                switch (topic, payload) {
                case (.help, .some(.build(_))): break
                case (.license, .some(.license(let text))) where !text.isEmpty && text.utf8.count <= 49_152: break
                default: throw AppBundleResourceError.invalid
                }
                if let self, self.accepts(id) { self.state = .loaded(payload) }
            } catch {
                if let self, self.accepts(id), !Task.isCancelled { self.state = .failed }
            }
        }
    }
    private func accepts(_ id: UUID) -> Bool { !closed && isVisible && requestID == id && workerID == id }
    private static func bundleLoader(version: AppBundleVersion) -> Loader {
        let reader = AppBundleResourceReader()
        return { topic in
            let task = Task.detached(priority: .utility) { () throws -> AppInformationPayload? in
                switch topic {
                case .privacy: return nil
                case .help: return .build(try AppBuildMetadata.decode(reader.read(.buildInfo), matching: version))
                case .license:
                    let data = try reader.read(.license)
                    guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { throw AppBundleResourceError.invalid }
                    return .license(text)
                }
            }
            return try await withTaskCancellationHandler(operation: {
                let result = try await task.value
                try Task.checkCancellation()
                return result
            }, onCancel: { task.cancel() })
        }
    }
}

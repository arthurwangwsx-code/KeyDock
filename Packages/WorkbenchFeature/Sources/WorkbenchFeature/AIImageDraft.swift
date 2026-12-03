import Foundation
import Combine
import AICore
import MacAdapters

/// 只有当前会话持有；没有URL、Codable或磁盘保存入口。
final class AISelectedImage: Sendable {
    let snapshot: ExplicitImageSnapshot
    private let lease: AIImageMemoryLease
    init(snapshot: ExplicitImageSnapshot, lease: AIImageMemoryLease) { self.snapshot = snapshot; self.lease = lease }
}

@MainActor final class AIImageDraft: ObservableObject {
    typealias Reader = @Sendable (URL) async throws -> ExplicitImageSnapshot
    @Published private(set) var selection: AISelectedImage?
    @Published private(set) var isLoading = false
    @Published private(set) var needsSelectionReview = false
    @Published private(set) var notice: LocalizedNotice = .none
    var onMutation: (() -> Void)?
    private let pool: AIImageMemoryPool
    private var generation = UUID()
    private var closed = false
    private var operations: [UUID: Task<Void, Never>] = [:]
    init(pool: AIImageMemoryPool = .shared) { self.pool = pool }

    /// 新读取有自己的槽位；替换失败保留原选择，但读取中不能提交旧图。
    @discardableResult func load(_ url: URL, isCurrent: @escaping @MainActor () -> Bool,
                                reader: @escaping Reader = { try await ExplicitImageService.read($0) }) -> Task<Void, Never>? {
        guard !closed, isCurrent() else { return nil }
        invalidatePending()
        let lease: AIImageMemoryLease
        do { lease = try pool.acquire(.selection) }
        catch { needsSelectionReview = true; notice = noticeKey("Image memory is full. Remove an image or wait for a request to finish."); onMutation?(); return nil }
        let token = UUID(); generation = token; needsSelectionReview = true; isLoading = true; notice = .none; onMutation?()
        let task = Task { [weak self] in
            defer { withExtendedLifetime(lease) {} }
            do {
                let value = try await reader(url)
                try Task.checkCancellation()
                guard let self, !closed, generation == token else { self?.operations[token] = nil; return }
                guard isCurrent() else {
                    isLoading = false; notice = noticeKey("The input or model changed while reading the image. Choose it again.")
                    operations[token] = nil; onMutation?(); return
                }
                selection = AISelectedImage(snapshot: value, lease: lease)
                isLoading = false; needsSelectionReview = false; notice = .none; operations[token] = nil; onMutation?()
            } catch {
                guard let self else { return }
                operations[token] = nil
                guard !closed, generation == token else { return }
                isLoading = false
                notice = error is CancellationError ? .none : noticeKey("Could not read this image. Choose a valid PNG or JPEG within 4 MiB, 32 megapixels and 32768 pixels per edge.")
                onMutation?()
            }
        }
        operations[token] = task
        return task
    }
    func invalidatePending() {
        generation = UUID()
        for task in operations.values { task.cancel() }
        if isLoading { isLoading = false; notice = .none; onMutation?() }
    }
    func clear() { invalidatePending(); selection = nil; needsSelectionReview = false; notice = .none; onMutation?() }
    func keepCurrentImage() {
        guard !closed, !isLoading, selection != nil else { return }
        needsSelectionReview = false; notice = .none; onMutation?()
    }
    func reportPickerFailure(_ error: Error) {
        let failure = error as NSError
        guard !closed, failure.domain != NSCocoaErrorDomain || failure.code != NSUserCancelledError else { return }
        needsSelectionReview = true; notice = noticeKey("Could not open the image picker. Try again."); onMutation?()
    }
    func adopt(_ image: AISelectedImage) { guard !closed else { return }; invalidatePending(); selection = image; needsSelectionReview = false; notice = .none; onMutation?() }
    func discard() { closed = true; clear() }
    func waitForReads() async { for task in Array(operations.values) { await task.value } }
}

extension WorkbenchModel {
    func selectAIImage(_ url: URL, draft: AIDraftDocument, reader: @escaping AIImageDraft.Reader = { try await ExplicitImageService.read($0) }) {
        guard ownsDraft(draft), !draft.isClosing, !isShuttingDown else { return }
        let settingsRevision = configuration.aiSettingsRevision
        let configurationGeneration = configurationExportGeneration
        trackImageRead(draft.imageInput.load(url, isCurrent: { [weak self, weak draft] in
            guard let self, let draft else { return false }
            return !self.isShuttingDown && self.ownsDraft(draft) && !draft.isClosing
                && self.configuration.aiSettingsRevision == settingsRevision && self.configurationExportGeneration == configurationGeneration
        }, reader: reader))
    }
    func trackImageRead(_ task: Task<Void, Never>?) {
        guard let task else { return }
        let id = UUID(); imageReadOperations[id] = task
        Task { [weak self] in await task.value; self?.imageReadOperations[id] = nil }
    }
}

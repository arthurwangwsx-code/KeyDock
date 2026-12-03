import Foundation

public enum AIImageMemoryError: Error, Equatable, Sendable { case capacity }

/// 图片驻留与编码各自限流；不借用文字／opaque历史的预算。
/// 租约按引用寿命归还，取消请求本身不能提前释放仍被worker持有的槽位。
public final class AIImageMemoryPool: @unchecked Sendable {
    public enum Kind: Sendable { case selection, request }
    public static let shared = AIImageMemoryPool()
    public static let selectionBytes = 6 * 1_048_576
    public static let requestBytes = 32 * 1_048_576
    private let lock = NSLock()
    private let selectionLimit: Int
    private let requestLimit: Int
    private var selections = 0
    private var requests = 0

    public init(selectionLimit: Int = 4, requestLimit: Int = 2) {
        self.selectionLimit = max(1, min(4, selectionLimit))
        self.requestLimit = max(1, min(2, requestLimit))
    }
    public var reservedBytes: Int {
        lock.withLock { selections * Self.selectionBytes + requests * Self.requestBytes }
    }
    public func acquire(_ kind: Kind) throws -> AIImageMemoryLease {
        try lock.withLock {
            switch kind {
            case .selection:
                guard selections < selectionLimit else { throw AIImageMemoryError.capacity }
                selections += 1
            case .request:
                guard requests < requestLimit else { throw AIImageMemoryError.capacity }
                requests += 1
            }
            return AIImageMemoryLease(pool: self, kind: kind)
        }
    }
    fileprivate func release(_ kind: Kind) {
        lock.withLock {
            switch kind { case .selection: selections -= 1; case .request: requests -= 1 }
        }
    }
}

public final class AIImageMemoryLease: Sendable {
    private let pool: AIImageMemoryPool
    private let kind: AIImageMemoryPool.Kind
    fileprivate init(pool: AIImageMemoryPool, kind: AIImageMemoryPool.Kind) { self.pool = pool; self.kind = kind }
    deinit { pool.release(kind) }
}

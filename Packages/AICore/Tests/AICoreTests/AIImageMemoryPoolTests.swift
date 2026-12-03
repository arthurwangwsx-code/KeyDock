import Testing
@testable import AICore

@Suite struct AIImageMemoryPoolTests {
    @Test func referencesKeepSelectionsAndRequestsReservedIndependently() throws {
        let pool = AIImageMemoryPool(selectionLimit: 1, requestLimit: 1)
        var selection: AIImageMemoryLease? = try pool.acquire(.selection)
        var retained = selection
        var request: AIImageMemoryLease? = try pool.acquire(.request)
        #expect(pool.reservedBytes == AIImageMemoryPool.selectionBytes + AIImageMemoryPool.requestBytes)
        #expect(throws: AIImageMemoryError.capacity) { try pool.acquire(.selection) }
        #expect(throws: AIImageMemoryError.capacity) { try pool.acquire(.request) }
        selection = nil
        #expect(pool.reservedBytes == AIImageMemoryPool.selectionBytes + AIImageMemoryPool.requestBytes)
        withExtendedLifetime(retained) {}; retained = nil
        #expect(pool.reservedBytes == AIImageMemoryPool.requestBytes)
        withExtendedLifetime(request) {}; request = nil
        #expect(pool.reservedBytes == 0)
        let next = try pool.acquire(.selection)
        #expect(pool.reservedBytes == AIImageMemoryPool.selectionBytes)
        withExtendedLifetime(next) {}
    }
}

import Foundation
import Testing
@testable import WorkbenchFeature

@Suite(.serialized) @MainActor struct AppInformationSessionTests {
    @Test func closeAndReopenBeforeWorkerStartsDoesNotLeaveAPermanentLoadingSlot() async {
        let gate = InformationReadGate()
        let session = AppInformationSession(topic: .license, loader: { _ in try await gate.read() })
        session.show(); session.hide(); session.show()
        await gate.waitForStarted(1)
        #expect(session.state == .loading && session.activeReadCount == 1)
        await gate.finish(1, result: .success(.license("Reopened before scheduling")))
        await session.waitForReads()
        #expect(session.state == .loaded(.license("Reopened before scheduling")))
        #expect(await gate.startedCount == 1)
        await session.shutdownAndWait()
    }
    @Test func hideReopenWaitsForOldWorkerAndRejectsItsLateSuccess() async {
        let gate = InformationReadGate()
        let session = AppInformationSession(topic: .license, loader: { _ in try await gate.read() })
        session.show(); await gate.waitForStarted(1)
        #expect(session.state == .loading && session.activeReadCount == 1)
        session.hide(); session.show()
        #expect(session.state == .loading && session.activeReadCount == 1)
        await gate.finish(1, result: .success(.license("Old synthetic license")))
        await gate.waitForStarted(2)
        #expect(session.state == .loading)
        await gate.finish(2, result: .success(.license("Current synthetic license")))
        await session.waitForReads()
        #expect(session.state == .loaded(.license("Current synthetic license")))
        session.show(); session.refreshLanguage()
        #expect(await gate.startedCount == 2)
        #expect(session.state == .loaded(.license("Current synthetic license")))
        await session.shutdownAndWait()
    }
    @Test func staleFailureCannotReplaceNewPresentationAndCurrentFailureCanRetry() async {
        let gate = InformationReadGate()
        let session = AppInformationSession(topic: .license, loader: { _ in try await gate.read() })
        session.show(); await gate.waitForStarted(1)
        session.hide(); session.show()
        await gate.finish(1, result: .failure(InformationReadError.synthetic))
        await gate.waitForStarted(2)
        #expect(session.state == .loading)
        await gate.finish(2, result: .failure(InformationReadError.synthetic))
        await session.waitForReads()
        #expect(session.state == .failed)
        session.retry(); await gate.waitForStarted(3)
        await gate.finish(3, result: .success(.license("Retried synthetic license")))
        await session.waitForReads()
        #expect(session.state == .loaded(.license("Retried synthetic license")))
        await session.shutdownAndWait()
    }
    @Test func shutdownCancelsAndDrainsOwnedReadWithoutPublishingOrReopening() async {
        let gate = InformationReadGate()
        let session = AppInformationSession(topic: .license, loader: { _ in try await gate.read() })
        session.show(); await gate.waitForStarted(1)
        session.beginShutdown()
        #expect(session.state == .idle && !session.isVisible && session.activeReadCount == 1)
        session.show(); session.retry()
        #expect(await gate.startedCount == 1)
        await gate.finish(1, result: .success(.license("Must not publish")))
        await session.shutdownAndWait()
        #expect(session.activeReadCount == 0 && session.state == .idle && !session.isVisible)
    }
    @Test func shutdownBeforeSchedulingNeverStartsTheLoaderAndStillDrains() async {
        let gate = InformationReadGate()
        let session = AppInformationSession(topic: .license, loader: { _ in try await gate.read() })
        session.show(); session.beginShutdown()
        await session.shutdownAndWait()
        #expect(await gate.startedCount == 0)
        #expect(session.activeReadCount == 0 && session.state == .idle)
    }
    @Test(arguments: [nil, AppInformationPayload.license(""), .license(String(repeating: "a", count: 49_153))])
    func missingEmptyOrOversizedPayloadCanBeRetried(payload: AppInformationPayload?) async {
        let session = AppInformationSession(topic: .license, loader: { _ in payload })
        session.show(); await session.waitForReads()
        #expect(session.state == .failed)
        await session.shutdownAndWait()
    }
    @Test func privacyIsOfflineAndLanguageChangeDoesNotReadResources() async {
        let gate = InformationReadGate()
        let session = AppInformationSession(topic: .privacy, loader: { _ in try await gate.read() })
        session.show(); session.refreshLanguage(); session.hide(); session.show()
        #expect(session.state == .loaded(nil) && session.activeReadCount == 0)
        #expect(await gate.startedCount == 0)
        #expect(!AppInformationContent.sections(for: .privacy).isEmpty)
        await session.shutdownAndWait()
    }
}

private enum InformationReadError: Error { case synthetic }
private actor InformationReadGate {
    private(set) var startedCount = 0
    private var reads: [Int: CheckedContinuation<AppInformationPayload?, Error>] = [:]
    private var startedWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    func read() async throws -> AppInformationPayload? {
        startedCount += 1
        let id = startedCount
        return try await withCheckedThrowingContinuation { continuation in
            reads[id] = continuation
            let ready = startedWaiters.filter { $0.0 <= startedCount }
            startedWaiters.removeAll { $0.0 <= startedCount }
            for (_, waiter) in ready { waiter.resume() }
        }
    }
    func waitForStarted(_ count: Int) async {
        if startedCount >= count { return }
        await withCheckedContinuation { startedWaiters.append((count, $0)) }
    }
    func finish(_ id: Int, result: Result<AppInformationPayload?, Error>) { reads.removeValue(forKey: id)?.resume(with: result) }
}

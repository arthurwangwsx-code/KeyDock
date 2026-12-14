import Foundation
import Combine
import Darwin
import Testing
import CommandCore
import ExecutionCore
import AutomationCore
@testable import WorkbenchFeature

private final class TextHostPersistenceFault: @unchecked Sendable {
    private let lock = NSLock()
    private var armed = false
    let point: InvocationPersistencePoint
    init(_ point: InvocationPersistencePoint = .beforeRename) { self.point = point }
    func arm() { lock.lock(); armed = true; lock.unlock() }
    func failure(_ namespace: String, _ point: InvocationPersistencePoint) -> Int32? {
        lock.lock(); defer { lock.unlock() }
        return armed && namespace == "cli" && point == self.point ? EIO : nil
    }
}

private final class TextHostHandlerProbe: @unchecked Sendable {
    private struct Envelope: Decodable { let receipts: [InvocationReceipt] }
    private let lock = NSLock()
    private var calls = 0
    private var expectedID: UUID?
    private var observedIntent = false
    private let journal: URL
    private let output: String?
    private let onCall: @Sendable () -> Void
    init(journal: URL, output: String? = nil, onCall: @escaping @Sendable () -> Void = {}) {
        self.journal = journal; self.output = output; self.onCall = onCall
    }
    func expect(_ id: UUID) { lock.lock(); expectedID = id; lock.unlock() }
    var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls }
    var sawDurableIntent: Bool { lock.lock(); defer { lock.unlock() }; return observedIntent }
    func perform(_ input: TextCapabilityInput) -> TextCapabilityResult {
        lock.lock(); calls += 1; let id = expectedID; lock.unlock()
        let receipt = (try? JSONDecoder().decode(Envelope.self, from: Data(contentsOf: journal)))?.receipts.first { $0.id == id }
        let present = receipt?.state == .running && receipt?.message == "text.intent" && receipt?.caller == "user"
        lock.lock(); observedIntent = present; lock.unlock()
        onCall()
        return .init(text: output ?? input.text)
    }
    func registry(reference: CommandExecutionReference = BuiltinTextCapabilities.trimV1) throws -> TextCapabilityRegistry {
        try .init([.init(descriptor: .init(reference: reference, titleKey: "Synthetic frozen text")) { [self] in perform($0) }])
    }
}

@MainActor private func withTextHostFixture(
    fault: TextHostPersistenceFault = .init(),
    clipboardReader: @escaping @MainActor () -> String? = { Issue.record("Unexpected text-tool clipboard read"); return nil },
    _ body: @MainActor (WorkflowIntegrationFixture) async throws -> Void
) async throws {
    let fixture = try WorkflowIntegrationFixture(allowContextCapture: true, clipboardReader: clipboardReader,
        invocationPersistenceFault: { fault.failure($0, $1) })
    await fixture.stopAutomaticWork()
    do { try await body(fixture); await fixture.cleanup() }
    catch { await fixture.cleanup(); throw error }
}

@Suite(.serialized, .timeLimit(.minutes(1))) @MainActor struct TextCapabilityHostTests {
    @Test(arguments: [InvocationPersistencePoint.beforeWrite, .beforeRename, .afterRename])
    func failedGenericIntentNeverCallsTheHandlerOrLeaksRuntimeCapacity(_ point: InvocationPersistencePoint) async throws {
        let fault = TextHostPersistenceFault(point)
        try await withTextHostFixture(fault: fault) { fixture in
            let store = fixture.store
            let probe = TextHostHandlerProbe(journal: fixture.directory.appendingPathComponent("invocations/invocations.json"))
            fault.arm()
            let id = try #require(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: "SYNTHETIC_INTENT_INPUT", registry: probe.registry()))
            probe.expect(id)
            try await fixture.drain(id)
            let task = try fixture.task(id)
            #expect(probe.callCount == 0 && task.status == .failed && task.output.isEmpty)
            #expect(!task.receiptIsAI && store.taskRuntime.isEmpty && store.executionReservations.isEmpty)
            #expect(await store.aiInvocationStore.list().isEmpty)
            #expect(await store.agentToolStore.list().isEmpty)
            #expect(!(await store.invocationStore.list()).contains { $0.id == id && $0.state == .succeeded })
        }
    }

    @Test(arguments: [false, true])
    func firstPublishedTaskCanBeCancelledOrQuitBeforeWorkerAttachment(_ quit: Bool) async throws {
        try await withTextHostFixture { fixture in
            let store = fixture.store
            let probe = TextHostHandlerProbe(journal: fixture.directory.appendingPathComponent("invocations/invocations.json"))
            var intercepted = false
            let observation = store.$tasks.sink { incoming in
                MainActor.assumeIsolated {
                    guard !intercepted, let id = incoming.first?.id, store.taskRuntime.contains(id),
                          !store.taskRuntime.isAttached(id) else { return }
                    // @Published 的第一次 willSet：真实 worker 已登记，UI 行尚未赋值。
                    #expect(!store.tasks.contains { $0.id == id })
                    intercepted = true
                    if quit { store.shutdown() } else { store.cancelTask(id) }
                }
            }
            defer { observation.cancel() }
            let id = try #require(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: "SYNTHETIC_EARLY_CANCEL", registry: probe.registry()))
            probe.expect(id)
            try await fixture.drain(id)
            #expect(intercepted && probe.callCount == 0)
            #expect(try fixture.task(id).status == .cancelled)
            #expect(try fixture.task(id).output.isEmpty)
            #expect(await store.invocationStore.list().first { $0.id == id }?.state == .cancelled)
            #expect(store.taskRuntime.isEmpty && store.executionReservations.isEmpty && store.cancelledTaskIDs.isEmpty)
        }
    }

    @Test func explicitTextRunHasDurableGenericIntentAndKeepsItsFrozenHandler() async throws {
        try await withTextHostFixture { fixture in
            let store = fixture.store, journal = fixture.directory.appendingPathComponent("invocations/invocations.json")
            let old = TextHostHandlerProbe(journal: journal, output: "frozen result")
            let replacement = TextHostHandlerProbe(journal: journal, output: "replacement result")
            var registry = try old.registry()
            let input = "TEXT_HOST_UNRETAINED_INPUT_SENTINEL"
            let first = try #require(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: input, registry: registry))
            old.expect(first)
            registry = try replacement.registry()
            try await fixture.drain(first)
            #expect(old.callCount == 1 && old.sawDurableIntent && replacement.callCount == 0)
            let task = try fixture.task(first)
            #expect(task.status == .completed && task.output == "frozen result" && !task.receiptIsAI && task.draftID == nil)
            #expect(store.taskRuntime.isEmpty && store.executionReservations.isEmpty)
            let receipt = try #require(await store.invocationStore.list().first { $0.id == first })
            #expect(receipt.state == .succeeded && receipt.runAttempt == nil && receipt.caller == "user")
            #expect(await store.aiInvocationStore.list().isEmpty)
            #expect(await store.agentToolStore.list().isEmpty)
            let bytes = try Data(contentsOf: journal)
            #expect(!String(decoding: bytes, as: UTF8.self).contains(input) && !String(decoding: bytes, as: UTF8.self).contains("frozen result"))
            let second = try #require(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: "", registry: registry))
            replacement.expect(second); try await fixture.drain(second)
            #expect(replacement.callCount == 1 && replacement.sawDurableIntent)
            #expect(try fixture.task(second).output == "replacement result")
        }
    }

    @Test func exactVersionsEnablementCallerAndInputBudgetAreCheckedBeforeAdmission() async throws {
        try await withTextHostFixture { fixture in
            let store = fixture.store
            let probe = TextHostHandlerProbe(journal: fixture.directory.appendingPathComponent("invocations/invocations.json"))
            let future = try CommandExecutionReference(toolID: BuiltinTextCapabilities.trimV1.toolID, toolVersion: 2)
            let futureRegistry = try probe.registry(reference: future), currentRegistry = try probe.registry()
            #expect(store.runTextCapability(future, input: "synthetic", registry: futureRegistry) == nil)
            #expect(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: "synthetic", registry: futureRegistry) == nil)
            #expect(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: "synthetic", caller: .agent, registry: currentRegistry) == nil)
            #expect(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: "synthetic", caller: .workflow, registry: currentRegistry) == nil)
            #expect(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: String(repeating: "x", count: TaskTextLimits.inputBytes + 1), registry: currentRegistry) == nil)
            #expect(store.setContributionEnabled(false, id: BuiltinContributionID.text))
            #expect(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: "synthetic", registry: currentRegistry) == nil)
            #expect(throws: ContributionCatalogError.unavailable) { try store.freezeBuiltinTextCapabilities([BuiltinTextCapabilities.trimV1]) }
            #expect(probe.callCount == 0 && store.taskRuntime.isEmpty)
            await fixture.assertNoExecution()
            #expect(await store.invocationStore.list().isEmpty)
        }
    }

    @Test func launcherAndSavedShortcutOnlyNavigateWithNoClipboardOrExecution() async throws {
        var clipboardReads = 0
        try await withTextHostFixture(clipboardReader: { clipboardReads += 1; return "SYNTHETIC_CLIPBOARD_MUST_NOT_BE_READ" }) { fixture in
            let store = fixture.store, session = WorkspaceSession(), launcher = LauncherSession(store: store)
            store.editToolsInput("SYNTHETIC_EXISTING_EXPLICIT_INPUT", session: session)
            var routes = 0
            store.onOpenWorkspace = { route in
                guard case .textTool = route else { Issue.record("Unexpected text navigation route"); return }
                routes += 1; session.navigate(route, store: store)
            }
            launcher.setVisible(true); launcher.query = "trim"
            try await fixture.eventually { launcher.resultBatch?.isComplete == true }
            let item = try #require(launcher.results.first { $0.id == TextCapabilityContribution.commandID })
            launcher.selectedID = item.id; launcher.execute()
            #expect(routes == 1 && session.page == .tools && session.selectedTool == .text)
            #expect(store.isSavedToolShortcut(item.id))
            let pending = try #require(store.prepareSavedToolShortcut(id: item.id))
            store.performCommand(pending)
            #expect(routes == 2)
            #expect(store.setContributionEnabled(false, id: BuiltinContributionID.text))
            store.performCommand(pending); store.execute(item)
            #expect(routes == 2)
            #expect(store.setContributionEnabled(true, id: BuiltinContributionID.text))
            store.performCommand(pending); store.execute(item)
            #expect(routes == 2)
            let current = try #require(store.prepareSavedToolShortcut(id: item.id)); store.performCommand(current)
            #expect(routes == 3 && clipboardReads == 0)
            #expect(session.toolsText == "SYNTHETIC_EXISTING_EXPLICIT_INPUT" && store.drafts.isEmpty)
            #expect(await store.invocationStore.list().isEmpty)
            await fixture.assertNoExecution()
            launcher.setVisible(false); await session.waitForScheduleEditorShutdown()
        }
    }

    @Test func localHostAndWorkflowUseTheSameExactTrimResultIncludingEmptyAndUnicode() async throws {
        let samples: [(String, String)] = [
            ("", ""), (" \t\r\n\u{2003}", ""), (" \t hello 世界 \r\n", "hello 世界"),
            ("\u{2003} e\u{301} inside\0body \r\n", "e\u{301} inside\0body")
        ]
        try await withTextHostFixture { fixture in
            let store = fixture.store
            for (input, expected) in samples {
                let local = try #require(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: input))
                try await fixture.drain(local)
                let workflow = WorkflowDefinition(name: "Synthetic shared trim", steps: [.init(operation: .transform(.trim))])
                let automated = try #require(store.runWorkflow(workflow, input: input))
                try await fixture.drain(automated)
                let localTask = try fixture.task(local), automatedTask = try fixture.task(automated)
                #expect(localTask.status == .completed && automatedTask.status == .completed)
                #expect(Data(localTask.output.utf8) == Data(expected.utf8) && Data(automatedTask.output.utf8) == Data(expected.utf8))
                #expect(!localTask.receiptIsAI && automatedTask.receiptIsAI)
            }
            #expect(await store.agentToolStore.list().isEmpty)
            #expect(store.taskRuntime.isEmpty && store.executionReservations.isEmpty)
        }
    }

    @Test func excessiveHandlerOutputDoesNotPublishAResultOrLeakTheWorker() async throws {
        try await withTextHostFixture { fixture in
            let store = fixture.store
            let probe = TextHostHandlerProbe(journal: fixture.directory.appendingPathComponent("invocations/invocations.json"),
                                            output: String(repeating: "x", count: TaskTextLimits.outputBytes + 1))
            let id = try #require(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: "", registry: probe.registry()))
            probe.expect(id); try await fixture.drain(id)
            #expect(probe.callCount == 1 && probe.sawDurableIntent)
            #expect(try fixture.task(id).status == .failed && fixture.task(id).output.isEmpty)
            #expect(await store.invocationStore.list().first { $0.id == id }?.state == .failed)
            #expect(store.taskRuntime.isEmpty && store.executionReservations.isEmpty)
        }
    }

    @Test func completionWriteFailureKeepsActualOutputAndReportsItsMissingReceipt() async throws {
        let fault = TextHostPersistenceFault(.beforeRename)
        try await withTextHostFixture(fault: fault) { fixture in
            let store = fixture.store
            let probe = TextHostHandlerProbe(journal: fixture.directory.appendingPathComponent("invocations/invocations.json"),
                                            output: "actual synthetic result", onCall: { fault.arm() })
            let id = try #require(store.runTextCapability(BuiltinTextCapabilities.trimV1, input: "synthetic", registry: probe.registry()))
            probe.expect(id); try await fixture.drain(id)
            let task = try fixture.task(id)
            #expect(probe.sawDurableIntent && probe.callCount == 1)
            #expect(task.status == .completed && task.output == "actual synthetic result" && !task.notice.isEmpty)
            #expect(store.taskRuntime.isEmpty && store.executionReservations.isEmpty)
        }
    }
}

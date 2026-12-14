import Foundation
import CoreGraphics
import ImageIO
import Testing
import AICore
import ExecutionCore
import MacAdapters
@testable import WorkbenchFeature

private actor ImageReadBarrier {
    private var entered = false
    private var released = false
    private var entry: CheckedContinuation<Void, Never>?
    private var resume: CheckedContinuation<Void, Never>?
    func wait() async {
        entered = true; entry?.resume(); entry = nil
        if !released { await withCheckedContinuation { resume = $0 } }
    }
    func waitForEntry() async { if !entered { await withCheckedContinuation { entry = $0 } } }
    func release() { released = true; resume?.resume(); resume = nil }
}

@MainActor private func imageFile(_ format: String = "public.png", name: String = "synthetic-image.png") throws -> (URL, URL) {
    let root = try PrivateFiles.physicalTemporaryDirectory().appendingPathComponent("KeyDock-Synthetic-Input-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let context = try #require(CGContext(data: nil, width: 9, height: 6, bitsPerComponent: 8, bytesPerRow: 36,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 9, height: 6))
    let output = NSMutableData(), destination = try #require(CGImageDestinationCreateWithData(output, format as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
    try #require(CGImageDestinationFinalize(destination))
    let url = root.appendingPathComponent(name); try (output as Data).write(to: url)
    return (root, url)
}

@Suite(.serialized) @MainActor struct AIImageInputIntegrationTests {
    private func jsonFiles(_ root: URL) -> [URL] {
        (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "json" }
    }
    @Test func cancelledReadKeepsItsSlotUntilActualWorkerReturns() async throws {
        let (root, url) = try imageFile(); defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = try await ExplicitImageService.read(url), barrier = ImageReadBarrier()
        let pool = AIImageMemoryPool(selectionLimit: 1), state = AIImageDraft(pool: pool)
        let pending = state.load(url, isCurrent: { true }, reader: { _ in await barrier.wait(); return snapshot })
        let task = try #require(pending)
        await barrier.waitForEntry()
        state.clear()
        #expect(state.selection == nil && !state.isLoading && pool.reservedBytes == AIImageMemoryPool.selectionBytes)
        #expect(throws: AIImageMemoryError.capacity) { try pool.acquire(.selection) }
        await barrier.release(); await task.value; await state.waitForReads()
        #expect(state.selection == nil && pool.reservedBytes == 0)
    }
    @Test func replacementRejectsLateCallbacksAndFailedReplacementPreservesPreview() async throws {
        let (root, url) = try imageFile(); defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = try await ExplicitImageService.read(url), barrier = ImageReadBarrier()
        let pool = AIImageMemoryPool(), state = AIImageDraft(pool: pool)
        let pending = state.load(url, isCurrent: { true }, reader: { _ in await barrier.wait(); return snapshot })
        let old = try #require(pending)
        await barrier.waitForEntry()
        await state.load(url, isCurrent: { true })?.value
        let selected = try #require(state.selection)
        await barrier.release(); await old.value
        #expect(state.selection === selected)
        await state.load(root.appendingPathComponent("missing.png"), isCurrent: { true })?.value
        #expect(state.selection === selected && !state.notice.rendered().isEmpty)
        state.discard()
    }
    @Test(arguments: ["edit", "clear", "action", "close", "settingsABA"])
    func changedDraftCannotAcceptLateImage(_ change: String) async throws {
        let (root, url) = try imageFile(); defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = try await ExplicitImageService.read(url), barrier = ImageReadBarrier()
        let draft = AIDraftDocument(input: "Synthetic input", actionID: UUID(), target: nil)
        var settings = UUID(); let original = settings
        let pending = draft.imageInput.load(url, isCurrent: { settings == original }, reader: { _ in await barrier.wait(); return snapshot })
        let task = try #require(pending)
        await barrier.waitForEntry(); let revision = draft.revision
        switch change {
        case "edit": draft.editInput("Synthetic changed input")
        case "clear": draft.clearInput()
        case "action": draft.selectAction(UUID())
        case "close": draft.beginClosing()
        default: settings = UUID()
        }
        await barrier.release(); await task.value
        #expect(draft.imageInput.selection == nil && draft.revision != revision)
        draft.discard()
    }
    @Test(arguments: [AIRequestProtocol.chatCompletions, .responses], ["public.png", "public.jpeg"])
    func actualHostSendsFrozenImageOnlyInputWithoutPersistingIt(_ kind: AIRequestProtocol, _ format: String) async throws {
        let (root, url) = try imageFile(format); defer { try? FileManager.default.removeItem(at: root) }
        let server = try StoreSSEServer(); defer { server.stop() }
        let f = try WorkflowIntegrationFixture(); await f.stopAutomaticWork()
        do {
            let store = f.store
            store.updateSessionConfiguration { $0.endpoint = server.endpoint(kind == .responses ? "image-responses" : "image-chat") }
            store.updateSessionConfiguration { $0.localHTTP = true }; store.updateSessionConfiguration { $0.model = "synthetic-image-model" }
            store.updateSessionConfiguration { $0.aiModelSettings.defaults.requestProtocol = kind == .responses ? .responses : .chatCompletions }
            let action = AIActionPreset(name: "Synthetic image action", prompt: "Describe only this synthetic image.")
            #expect(store.saveAction(action))
            try store.updateSessionConfiguration { try $0.aiImageSettings.setDeclared(true, for: store.resolveAISettings(action: action).configuration) }
            let draft = store.createDraft(actionID: action.id, input: "", source: .manual)
            let baseline = AIImageMemoryPool.shared.reservedBytes
            store.selectAIImage(url, draft: draft); await draft.imageInput.waitForReads()
            let image = try #require(draft.imageInput.selection?.snapshot.image)
            #expect(store.canRunAIFromInput(draft))
            let id = try #require(store.runAI(action: action, draft: draft))
            draft.clearInput()
            #expect(AIImageMemoryPool.shared.reservedBytes >= baseline + AIImageMemoryPool.selectionBytes + AIImageMemoryPool.requestBytes)
            try await f.drain(id)
            #expect(AIImageMemoryPool.shared.reservedBytes == baseline)
            let task = try f.task(id)
            #expect(task.status == .completed && task.inputShape == .unretainedImage)
            store.updateSessionConfiguration { $0.model = "synthetic-next-model" }
            draft.editInput("Synthetic input for the next run")
            #expect(try store.resolveAISettings(action: action).configuration.model == "synthetic-next-model")
            #expect(draft.input == "Synthetic input for the next run" && draft.latestRunID == id)
            #expect(try f.task(id).modelName == "synthetic-image-model")
            let answer = try #require(JSONSerialization.jsonObject(with: Data(task.output.utf8)) as? [String: Any])
            #expect(answer["sha256"] as? String == image.fingerprint && answer["bytes"] as? Int == image.data.count)
            #expect(answer["mime"] as? String == image.format.mimeType)
            let receipt = try #require(await store.aiInvocationStore.list().first { $0.id == id })
            #expect(receipt.inputShape == .unretainedImage && receipt.runAttempt != nil)
            let path = f.directory.appendingPathComponent("ai-invocations/invocations.json")
            let document = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
            #expect(document["version"] as? Int == 6)
            for file in jsonFiles(f.directory) {
                let bytes = try Data(contentsOf: file), text = String(decoding: bytes, as: UTF8.self)
                #expect(!text.contains("data:image/") && !text.contains(image.data.base64EncodedString()))
                #expect(!text.contains(url.path) && !text.contains(url.lastPathComponent))
            }
            let stats = try await server.stats(); #expect(stats["post_requests"] == 1)
            await f.cleanup()
        } catch { await f.cleanup(); throw error }
    }
    @Test func hostConfigurationABARejectsPendingReadEvenWhenModelReturnsToOriginal() async throws {
        let (root, url) = try imageFile(); defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = try await ExplicitImageService.read(url), barrier = ImageReadBarrier()
        let f = try WorkflowIntegrationFixture(); await f.stopAutomaticWork()
        let draft = f.store.createDraft(input: "Synthetic pending input", source: .manual)
        f.store.selectAIImage(url, draft: draft, reader: { _ in await barrier.wait(); return snapshot })
        await barrier.waitForEntry()
        let original = f.store.configuration.model
        f.store.updateSessionConfiguration { $0.model = "synthetic-model-B" }; f.store.updateSessionConfiguration { $0.model = original }
        await barrier.release(); await draft.imageInput.waitForReads()
        #expect(draft.imageInput.selection == nil && !draft.imageInput.notice.rendered().isEmpty)
        await f.cleanup()
    }
    @Test func unsupportedModelAndTextOnlyHelpersNeverReadCredentialsOrPost() async throws {
        let (root, url) = try imageFile(); defer { try? FileManager.default.removeItem(at: root) }
        let server = try StoreSSEServer(); defer { server.stop() }
        let f = try WorkflowIntegrationFixture(allowContextCapture: true); await f.stopAutomaticWork()
        do {
            let store = f.store; store.updateSessionConfiguration { $0.endpoint = server.endpoint("image-chat") }
            store.updateSessionConfiguration { $0.localHTTP = true }; store.updateSessionConfiguration { $0.model = "synthetic-unknown-image" }
            let action = AIActionPreset(name: "Synthetic unsupported action", prompt: "Synthetic prompt")
            #expect(store.saveAction(action))
            let draft = store.createDraft(actionID: action.id, input: "Synthetic text", source: .manual)
            store.selectAIImage(url, draft: draft); await draft.imageInput.waitForReads()
            #expect(!store.canRunAIFromInput(draft) && store.runAI(action: action, draft: draft) == nil)
            try store.updateSessionConfiguration { try $0.aiImageSettings.setDeclared(true, for: store.resolveAISettings(action: action).configuration) }
            store.generateCommandProposal(draft: draft); store.runReadOnlyAgent(draft: draft)
            await f.assertNoExecution()
            let stats = try await server.stats(); #expect(stats["post_requests"] == 0)
            await f.cleanup()
        } catch { await f.cleanup(); throw error }
    }
    @Test func failedSelectionCannotFallBackToTextOrAnOlderImageWithoutAChoice() async throws {
        let (root, url) = try imageFile(); defer { try? FileManager.default.removeItem(at: root) }
        let server = try StoreSSEServer(); defer { server.stop() }
        let f = try WorkflowIntegrationFixture(allowContextCapture: true); await f.stopAutomaticWork()
        do {
            let store = f.store; store.updateSessionConfiguration { $0.endpoint = server.endpoint("image-chat") }
            store.updateSessionConfiguration { $0.localHTTP = true }; store.updateSessionConfiguration { $0.model = "synthetic-image-choice" }
            let action = AIActionPreset(name: "Synthetic image choice", prompt: "Synthetic prompt")
            #expect(store.saveAction(action))
            try store.updateSessionConfiguration { try $0.aiImageSettings.setDeclared(true, for: store.resolveAISettings(action: action).configuration) }
            let draft = store.createDraft(actionID: action.id, input: "Synthetic text must not be sent alone", source: .manual)
            store.selectAIImage(root.appendingPathComponent("missing.png"), draft: draft); await draft.imageInput.waitForReads()
            #expect(draft.imageInput.needsSelectionReview && draft.imageInput.selection == nil)
            #expect(!store.canRunAIFromInput(draft) && store.runAI(action: action, draft: draft) == nil)
            store.generateCommandProposal(draft: draft); store.runReadOnlyAgent(draft: draft)
            draft.imageInput.clear()
            #expect(!draft.imageInput.needsSelectionReview && store.canRunAIFromInput(draft))
            store.selectAIImage(url, draft: draft); await draft.imageInput.waitForReads()
            let original = try #require(draft.imageInput.selection)
            store.selectAIImage(root.appendingPathComponent("missing-replacement.png"), draft: draft); await draft.imageInput.waitForReads()
            #expect(draft.imageInput.selection === original && draft.imageInput.needsSelectionReview)
            #expect(!store.canRunAIFromInput(draft) && store.runAI(action: action, draft: draft) == nil)
            draft.imageInput.keepCurrentImage()
            #expect(!draft.imageInput.needsSelectionReview && store.canRunAIFromInput(draft))
            await f.assertNoExecution()
            let stats = try await server.stats(); #expect(stats["post_requests"] == 0)
            await f.cleanup()
        } catch { await f.cleanup(); throw error }
    }
    @Test(arguments: [false, true]) func recoveryRequiresReselectionOrExplicitTextDecision(_ reselect: Bool) async throws {
        let (root, url) = try imageFile(); defer { try? FileManager.default.removeItem(at: root) }
        let server = try StoreSSEServer(); defer { server.stop() }
        let f = try WorkflowIntegrationFixture(); await f.stopAutomaticWork()
        do {
            let store = f.store; store.updateSessionConfiguration { $0.endpoint = server.endpoint("image-chat") }
            store.updateSessionConfiguration { $0.localHTTP = true }; store.updateSessionConfiguration { $0.model = "synthetic-image-recovery" }
            let action = AIActionPreset(name: "Synthetic recoverable image", prompt: "Synthetic prompt")
            #expect(store.saveAction(action))
            try store.updateSessionConfiguration { try $0.aiImageSettings.setDeclared(true, for: store.resolveAISettings(action: action).configuration) }
            let draft = store.createDraft(actionID: action.id, input: "Synthetic original", source: .manual)
            store.selectAIImage(url, draft: draft); await draft.imageInput.waitForReads()
            let oldID = try #require(store.runAI(action: action, draft: draft)); try await f.drain(oldID)
            draft.clearInput()
            let oldReceipt = try #require(await store.aiInvocationStore.list().first { $0.id == oldID })
            store.tasks.removeAll { $0.id == oldID }
            store.restoreAIReceipt(oldReceipt)
            let restored = try f.task(oldID)
            #expect(restored.restoredFromReceipt && restored.inputShape == .unretainedImage)
            #expect(restored.noticeMessage == .none)
            if !reselect { store.updateSessionConfiguration { $0.endpoint = server.endpoint("attempt-echo") } }
            let presentation = AttemptPreparationPresentation(.init(store: .ai, invocationID: oldID))
            await presentation.refresh(in: store)?.value
            let review = try #require(presentation.review)
            #expect(review.requiresImageDecision && presentation.imageInput.selection == nil)
            presentation.editInput("Synthetic new input")
            #expect(!presentation.canSubmit(in: store) && presentation.confirm(review.id, in: store) == nil)
            await #expect(throws: (any Error).self) { try await store.admitAttempt(review, input: "Synthetic bypass", isCurrent: { true }) }
            if reselect {
                store.selectAttemptImage(url, presentation: presentation); await presentation.imageInput.waitForReads()
            } else { presentation.setImageOmissionAcknowledged(true) }
            #expect(presentation.canSubmit(in: store))
            await presentation.confirm(review.id, in: store)?.value
            let nextID = try #require(presentation.admittedTaskID); try await f.drain(nextID)
            let next = try f.task(nextID)
            #expect(next.status == .completed && next.runAttempt?.recoveryOf == oldID)
            #expect(next.inputShape == (reselect ? .unretainedImage : nil))
            #expect(try f.task(oldID).inputShape == .unretainedImage)
            let stats = try await server.stats(); #expect(stats["post_requests"] == 2)
            presentation.invalidate(); await f.cleanup()
        } catch { await f.cleanup(); throw error }
    }
}

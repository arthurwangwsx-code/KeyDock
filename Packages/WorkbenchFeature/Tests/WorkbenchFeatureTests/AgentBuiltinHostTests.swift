import Foundation
import Testing
import AgentCore
import AICore
import CommandCore
import ExecutionCore
@testable import WorkbenchFeature

@MainActor @Suite(.serialized) struct AgentBuiltinHostTests {
    @Test func emptySelectionKeepsCurrentTimeOnlyEvenWhenTextContributionIsDisabled() async throws {
        try await withStoreHTTPFixture(path: "agent") { f in
            let definition = AgentDefinition()
            #expect(definition.allowedBuiltinCapabilities.isEmpty)
            #expect(f.store.setContributionEnabled(false, id: BuiltinContributionID.text))
            #expect(try f.store.agentWorkspacePreview(definition).builtinToolNames.isEmpty)
            let id = try #require(f.store.runAgent(definition, input: "Synthetic empty tool selection"))
            try await f.drain(id)
            #expect(f.store.tasks.first { $0.id == id }?.status == .completed)
            let tools = await f.store.agentToolStore.list()
            #expect(tools.count == 1 && tools[0].name == "current_time")
            let stats = try await f.server.stats()
            #expect(stats["post_requests"] == 2 && stats["agent_tool_messages"] == 1)
            try f.assertNoCommandEffects()
        }
    }

    @Test func selectedTrimUsesTheBrokerAndAReviewedNewAttemptKeepsExactScope() async throws {
        try await withStoreHTTPFixture(path: "agent-builtin") { f in
            var definition = AgentDefinition(); definition.name = "Synthetic text Agent"
            definition.allowedBuiltinCapabilities = [BuiltinTextCapabilities.trimV1]
            #expect(f.store.saveAgent(definition))
            definition = try #require(f.store.configuration.agents.first { $0.id == definition.id })
            let preview = try f.store.agentWorkspacePreview(definition)
            #expect(preview.builtinToolNames == ["Trim text"])
            let expectedTool = try TextCapabilityAITool.make(BuiltinTextCapabilities.registry.freeze(BuiltinTextCapabilities.trimV1))
            let firstID = try #require(f.store.runAgent(definition, input: "Synthetic explicit trim scope"))
            try await f.drain(firstID)
            let first = try #require(f.store.tasks.first { $0.id == firstID })
            #expect(first.status == .completed && first.output.contains("Synthetic e\u{0301} \u{0000} middle"))
            #expect(first.output.contains("Synthetic builtin text round-trip complete"))
            let parent = try #require(await f.store.aiInvocationStore.list().first { $0.id == firstID })
            let expectedDefinition = try RunDefinitionFingerprint.reference(definition)
            #expect(parent.state == .succeeded && parent.runAttempt?.definition == expectedDefinition)
            let toolReceipts = await f.store.agentToolStore.list()
            #expect(toolReceipts.count == 1 && toolReceipts[0].name == expectedTool.definition.name)
            #expect(toolReceipts[0].commandID == "keydock.agent." + firstID.uuidString && toolReceipts[0].state == .succeeded)
            #expect(toolReceipts[0].configurationFingerprint == first.agentRunContractFingerprint)
            #expect(f.store.pendingApprovals.isEmpty)

            let review = try await f.store.reviewAttempt(.init(store: .ai, invocationID: firstID))
            #expect(review.lines.contains { $0.kind == .builtIn && $0.value.contains("keydock.text.trim@1") })
            #expect(review.scopePreview.contains("keydock.text.trim@1"))
            let owner = try await f.store.admitAttempt(review, input: "Synthetic reviewed new trim input", isCurrent: { true })
            try await f.drain(owner.id)
            #expect(owner.id != firstID)
            let second = try #require(f.store.tasks.first { $0.id == owner.id })
            #expect(second.status == .completed && second.runAttempt?.recoveryOf == firstID)
            let toolsAfter = await f.store.agentToolStore.list()
            #expect(toolsAfter.count == 2 && toolsAfter.allSatisfy { $0.name == expectedTool.definition.name && $0.state == .succeeded })
            let stats = try await f.server.stats()
            #expect(stats["post_requests"] == 4 && stats["agent_tool_messages"] == 2)
            try f.assertNoCommandEffects()
        }
    }

    @Test func modelCannotRequestAnUnselectedBuiltin() async throws {
        try await withStoreHTTPFixture(path: "agent-builtin-forbidden") { f in
            let id = try #require(f.store.runAgent(AgentDefinition(), input: "Synthetic rejected tool request"))
            try await f.drain(id)
            #expect(f.store.tasks.first { $0.id == id }?.status == .failed)
            #expect(await f.store.agentToolStore.list().isEmpty)
            let stats = try await f.server.stats()
            #expect(stats["post_requests"] == 1 && stats["agent_tool_messages"] == 0)
            #expect(f.store.pendingApprovals.isEmpty)
            try f.assertNoCommandEffects()
        }
    }

    @Test func invalidVersionAndDisabledContributionFailBeforeCredentialReadsOrAdmission() async throws {
        try await withWorkflowIntegrationFixture { f in
            let original = f.store.configuration.agents
            let drafts = f.store.drafts.count
            let unavailable = try CommandExecutionReference(toolID: "keydock.text.trim", toolVersion: 2)
            var definition = AgentDefinition(); definition.allowedBuiltinCapabilities = [unavailable]
            #expect(!f.store.saveAgent(definition))
            #expect(throws: TextCapabilityError.unavailable(unavailable)) { try f.store.agentWorkspacePreview(definition) }
            #expect(f.store.runAgent(definition, input: "Synthetic unavailable version") == nil)
            definition.allowedBuiltinCapabilities = [BuiltinTextCapabilities.trimV1]
            #expect(f.store.setContributionEnabled(false, id: BuiltinContributionID.text))
            #expect(!f.store.saveAgent(definition))
            #expect(throws: ContributionCatalogError.unavailable) { try f.store.agentWorkspacePreview(definition) }
            #expect(f.store.runAgent(definition, input: "Synthetic disabled tool") == nil)
            #expect(f.store.workspaceNoticeMessage == noticeKey("A selected local text tool is disabled or unavailable. Review your selection or enable it in Tools settings."))
            #expect(f.store.configuration.agents == original && f.store.drafts.count == drafts)
            await f.assertNoExecution()
        }
    }

    @Test func contributionChangeInvalidatesReviewAndRemovalChangesTheReviewedScope() async throws {
        try await withWorkflowIntegrationFixture { f in
            f.store.updateSessionConfiguration { $0.endpoint = "http://127.0.0.1:1"; $0.localHTTP = true; $0.model = "synthetic-builtin-review" }
            var definition = AgentDefinition(); definition.allowedBuiltinCapabilities = [BuiltinTextCapabilities.trimV1]
            #expect(f.store.saveAgent(definition))
            definition = try #require(f.store.configuration.agents.first { $0.id == definition.id })
            let id = UUID(), journal = f.store.aiInvocationStore
            let begun = try await journal.begin(id: id, name: "Synthetic prior Agent", runDefinition: RunDefinitionFingerprint.reference(definition))
            try await journal.finish(id: id, result: .init(state: .failed), expectedRunStamp: begun.runStamp)
            await journal.releaseProtection(for: id, expectedRunStamp: begun.runStamp)
            f.store.tasks.removeAll { $0.id == id }
            f.store.restoreAIReceipt(try #require(await journal.list().first { $0.id == id }))
            let origin = AttemptOrigin(store: .ai, invocationID: id)
            let first = try await f.store.reviewAttempt(origin)
            #expect(f.store.isCurrentAttemptReview(first))
            #expect(first.lines.contains { $0.kind == .builtIn && $0.value.contains("keydock.text.trim@1") })
            #expect(f.store.setContributionEnabled(false, id: BuiltinContributionID.text))
            #expect(!f.store.isCurrentAttemptReview(first))
            await #expect(throws: ContributionCatalogError.unavailable) { try await f.store.reviewAttempt(origin) }
            #expect(f.store.setContributionEnabled(true, id: BuiltinContributionID.text))
            #expect(!f.store.isCurrentAttemptReview(first))
            definition.allowedBuiltinCapabilities = []
            #expect(f.store.saveAgent(definition))
            let next = try await f.store.reviewAttempt(origin)
            #expect(next.dependencyFingerprint != first.dependencyFingerprint)
            #expect(!next.lines.contains { $0.value.contains("keydock.text.trim@1") })
            #expect(!next.scopePreview.contains("keydock.text.trim@1"))
            #expect(f.store.taskRuntime.isEmpty && f.store.executionReservations.isEmpty && f.store.pendingApprovals.isEmpty)
            #expect(await f.store.agentToolStore.list().isEmpty)
        }
    }
}

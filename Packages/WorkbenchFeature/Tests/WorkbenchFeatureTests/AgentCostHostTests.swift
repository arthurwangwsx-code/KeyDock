import Foundation
import Testing
import AgentCore
import AICore
import ExecutionCore
import MacAdapters
import CommandCore
@testable import WorkbenchFeature

@Suite(.serialized) @MainActor struct AgentCostHostTests {
    @Test func partialFinalUsageCannotKeepVerifiedCost() async throws {
        try await withStoreHTTPFixture(path: "usage") { f in
            let id = UUID()
            var row = RunningTaskItem(id: id, title: "Synthetic partial cost", state: .cancelled)
            row.runEstimatedCostBudget = .init(limit: .init(currency: "USD", maximumAmount: "1"),
                rateFingerprint: String(repeating: "a", count: 64), knownAmount: "1e-24", completedTurns: 1, status: .verified)
            row.aiUsageSummary = .init(state: .partial, reportedInputTokens: 1, reportedOutputTokens: nil)
            f.store.tasks = [row]; f.store.finalizeRunEstimatedCostBudget(id)
            #expect(f.store.tasks[0].runEstimatedCostBudget?.status == .usageUnavailable)
            #expect(f.store.tasks[0].runEstimatedCostBudget?.knownAmount == "1e-24")
        }
    }
    private func rate(_ store: WorkbenchModel) throws -> AIRateDefinition {
        let settings = try store.resolveAISettings(scene: .agent, requiresTools: true)
        return .init(endpointFingerprint: AIServiceIdentity.fingerprint(settings.configuration.serviceIdentityEndpoint),
                     model: settings.configuration.model, currency: "USD", inputPerMillion: "1", outputPerMillion: "1")
    }
    @Test func concurrentRunsUseSeparateRecordersAndCostTotals() async throws {
        try await withStoreHTTPFixture(path: "agent") { f in
            try f.store.updateSessionConfiguration { $0.aiRates = [try rate(f.store)] }
            var definition = AgentDefinition(); definition.estimatedCostLimit = .init(currency: "USD", maximumAmount: "0.000014")
            let first = try #require(f.store.runAgent(definition, input: "Synthetic independent first"))
            let second = try #require(f.store.runAgent(definition, input: "Synthetic independent second"))
            try await f.drain(first); try await f.drain(second)
            for id in [first, second] {
                let task = try #require(f.store.tasks.first { $0.id == id })
                #expect(task.status == .paused && task.runCostPauseReason == .thresholdReached)
                #expect(task.runEstimatedCostBudget?.knownAmount == "0.000014" && task.runEstimatedCostBudget?.completedTurns == 1)
            }
            let stats = try await f.server.stats(); #expect(stats["post_requests"] == 2 && stats["agent_tool_messages"] == 0)
        }
    }
    @Test func pendingApprovalKeepsFrozenCostAndLateApprovalAfterPauseDoesNothing() async throws {
        try await withStoreHTTPFixture(path: "agent-command") { f in
            let originalRate = try rate(f.store); f.store.updateSessionConfiguration { $0.aiRates = [originalRate] }
            let command = SavedCommand(name: "Synthetic fee approval", executable: "/usr/bin/printf", arguments: ["%s","synthetic"], workingDirectory: f.directory.path)
            f.store.updateSessionConfiguration { $0.savedCommands = [command] }
            var definition = AgentDefinition(); definition.allowedCommandIDs = [command.id]
            definition.estimatedCostLimit = .init(currency: "USD", maximumAmount: "1")
            f.store.updateSessionConfiguration { $0.agents = [definition] }
            let id = try #require(f.store.runAgent(definition, input: "Synthetic frozen fee approval"))
            try await storeEventually { f.store.pendingApprovals.contains { $0.runID == id } }
            let approval = try #require(f.store.pendingApprovals.first { $0.runID == id })
            let frozen = try #require(f.store.tasks.first { $0.id == id }?.runEstimatedCostBudget)
            definition.estimatedCostLimit = .init(currency: "USD", maximumAmount: "2")
            #expect(f.store.saveAgent(definition))
            var changed = originalRate; changed.inputPerMillion = "99"
            #expect(f.store.saveAIRate(changed, replacing: originalRate))
            #expect(approval.estimatedCostLimit?.maximumAmount == "1" && f.store.approvalMatchesFrozenRun(approval))
            #expect(f.store.tasks.first { $0.id == id }?.runEstimatedCostBudget == frozen)
            f.store.pauseAgent(id); f.store.resolveApproval(approval.id, approved: true); try await f.drain(id)
            let invocations = await f.store.invocationStore.list(), stats = try await f.server.stats()
            #expect(invocations.isEmpty && stats["post_requests"] == 1 && stats["agent_tool_messages"] == 0)
        }
    }
    @Test(arguments: ["agent", "responses-agent-budget"])
    func unsavedCostLimitStopsBeforeToolAndPersistsWithoutRepricing(_ path: String) async throws {
        try await withStoreHTTPFixture(path: path) { f in
            if path.hasPrefix("responses") {
                f.store.updateSessionConfiguration { $0.aiModelSettings.defaults.requestProtocol = .responses }
                f.store.updateSessionConfiguration { $0.aiModelSettings.defaults.reasoning = .low }
                f.store.updateSessionConfiguration { $0.aiModelSettings.allowsUnverifiedReasoning = true }
                f.store.updateSessionConfiguration { $0.aiModelSettings.reasoningServiceFingerprint = AIServiceIdentity.fingerprint(URL(string: f.store.configuration.endpoint)!) }
            }
            let frozenRate = try rate(f.store); f.store.updateSessionConfiguration { $0.aiRates = [frozenRate] }
            var definition = AgentDefinition(); definition.estimatedCostLimit = .init(currency: "USD", maximumAmount: "0.000014")
            let id = try #require(f.store.runAgent(definition, input: "Synthetic cost threshold"))
            try await f.drain(id)
            let task = try #require(f.store.tasks.first { $0.id == id })
            #expect(task.status == .paused && task.runCostPauseReason == .thresholdReached && task.runTokenPauseReason == nil)
            #expect(task.runEstimatedCostBudget?.knownAmount == "0.000014" && task.runEstimatedCostBudget?.completedTurns == 1)
            #expect(task.aiUsageSummary?.state == .reported)
            let receipt = try #require(await f.store.aiInvocationStore.list().first { $0.id == id })
            #expect(receipt.runAttempt == nil && receipt.runEstimatedCostBudget == task.runEstimatedCostBudget)
            let raw = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: f.directory.appendingPathComponent("ai-invocations/invocations.json"))) as? [String: Any])
            #expect(raw["version"] as? Int == 4)
            f.store.updateSessionConfiguration { $0.aiRates = [] }
            let ticket = f.store.captureUsageRestoreRead()
            f.store.tasks.removeAll { $0.id == id }; f.store.restoreAIReceipt(receipt, usageRead: ticket)
            #expect(f.store.tasks.first { $0.id == id }?.runEstimatedCostBudget == task.runEstimatedCostBudget)
            let tools = await f.store.agentToolStore.list(), stats = try await f.server.stats()
            #expect(tools.isEmpty && stats["post_requests"] == 1 && stats["agent_tool_messages"] == 0)
            await f.store.clearAIUsageHistory()
            let cleared = try #require(await f.store.aiInvocationStore.list().first { $0.id == id })
            #expect(cleared.runEstimatedCostBudget?.knownAmount == nil && cleared.runEstimatedCostBudget?.completedTurns == 0)
            #expect(cleared.runEstimatedCostBudget?.limit == definition.estimatedCostLimit && cleared.runEstimatedCostBudget?.rateFingerprint == task.runEstimatedCostBudget?.rateFingerprint)
            f.store.tasks.removeAll { $0.id == id }; f.store.restoreAIReceipt(receipt, usageRead: ticket)
            #expect(f.store.tasks.first { $0.id == id }?.runEstimatedCostBudget?.knownAmount == nil)
            let restarted = try WorkbenchModel(dataDirectory: f.directory, allowContextCapture: false, clipboardWriter: { _ in }, clipboardChangeCount: { 0 },
                clipboardReader: { nil }, credentialReader: { _ in nil }, applicationCatalog: ApplicationCatalog(roots: []))
            try await storeEventually { restarted.tasks.contains { $0.id == id } }
            #expect(restarted.tasks.first { $0.id == id }?.runEstimatedCostBudget?.knownAmount == nil)
            #expect(restarted.taskRuntime.isEmpty && restarted.pendingApprovals.isEmpty)
            await restarted.shutdownAndWait()
            try f.assertNoCommandEffects()
        }
    }

    @Test func noMatchingRateRejectsBeforeModelAndMCPAndMissingUsagePauses() async throws {
        try await withStoreHTTPFixture(path: "no-usage") { f in
            let valid = try rate(f.store)
            var definition = AgentDefinition(); definition.estimatedCostLimit = .init(currency: "USD", maximumAmount: "1")
            for mode in 0...4 {
                var changed = valid
                switch mode {
                case 0: f.store.updateSessionConfiguration { $0.aiRates = [] }
                case 1: f.store.updateSessionConfiguration { $0.aiRates = [valid, valid] }
                case 2: changed.currency = "EUR"; f.store.updateSessionConfiguration { $0.aiRates = [changed] }
                case 3: changed.model += "-other"; f.store.updateSessionConfiguration { $0.aiRates = [changed] }
                default: changed.enabled = false; f.store.updateSessionConfiguration { $0.aiRates = [changed] }
                }
                #expect(f.store.runAgent(definition, input: "Synthetic rejected rate") == nil)
            }
            let before = try await f.server.stats(); #expect(before["post_requests"] == 0 && f.store.tasks.isEmpty)
            f.store.updateSessionConfiguration { $0.aiRates = [valid] }
            let id = try #require(f.store.runAgent(definition, input: "Synthetic missing usage")); try await f.drain(id)
            let task = try #require(f.store.tasks.first { $0.id == id })
            #expect(task.status == .paused && task.runCostPauseReason == .usageUnavailable)
            #expect(task.runEstimatedCostBudget?.status == .usageUnavailable && task.output == "Synthetic no-usage result")
            let tools = await f.store.agentToolStore.list(); #expect(tools.isEmpty)
        }
    }

    @Test func rateFrozenBeforeCredentialCallbackAndMissingRateReadsNoCredential() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Synthetic-Cost-Credential-" + UUID().uuidString)
        var target: WorkbenchModel?, reads = 0
        let store = try WorkbenchModel(dataDirectory: root, allowContextCapture: true,
            clipboardWriter: { _ in Issue.record("No clipboard operation") }, clipboardChangeCount: { 0 }, clipboardReader: { nil },
            credentialReader: { _ in
                reads += 1
                target?.updateSessionConfiguration { $0.aiRates[0].inputPerMillion = "99" }
                target?.updateSessionConfiguration { $0.aiRates[0].revision = UUID() }
                return ""
            }, credentialWriter: { _, _ in Issue.record("No credential writes") }, applicationCatalog: ApplicationCatalog(roots: []), languageApplier: { _ in })
        target = store
        do {
            store.updateSessionConfiguration { $0.endpoint = "https://synthetic.invalid/v1/chat/completions" }; store.updateSessionConfiguration { $0.model = "synthetic-store-model" }
            var definition = AgentDefinition(); definition.estimatedCostLimit = .init(currency: "USD", maximumAmount: "1")
            #expect(store.runAgent(definition, input: "Synthetic missing rate preflight") == nil && reads == 0)
            let settings = try store.resolveAISettings(scene: .agent, requiresTools: true), original = try rate(store)
            store.updateSessionConfiguration { $0.aiRates = [original] }
            let contract = try store.freezeAgentRunContract(definition, settings: settings)
            let service = try store.provider(settings: settings, contract: contract)
            #expect(reads == 1 && service.usageRecorder?.frozenRate?.rate == original && service.usageRecorder?.frozenRate == contract.frozenRate)
            #expect(store.configuration.aiRates[0].inputPerMillion == "99")
            var wrongSettings = settings.configuration; wrongSettings.model += "-other"
            #expect(contract.frozenRate?.isValid(endpointFingerprint: AIServiceIdentity.fingerprint(wrongSettings.serviceIdentityEndpoint), model: wrongSettings.model) == false)
            await store.shutdownAndWait(); target = nil
            try FileManager.default.removeItem(at: root)
        } catch {
            await store.shutdownAndWait(); target = nil; try? FileManager.default.removeItem(at: root); throw error
        }
    }
}

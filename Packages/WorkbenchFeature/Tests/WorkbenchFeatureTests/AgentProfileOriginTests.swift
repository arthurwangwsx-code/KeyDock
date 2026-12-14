import Foundation
import Combine
import Testing
import AgentCore
import AICore
import MacAdapters
@testable import WorkbenchFeature

@MainActor private final class AgentOriginWriter {
    let relay = InterfaceWriteRelay()
    var callback: (() -> Void)?
    var writes = 0
    func write(_ bytes: Data, to url: URL) throws {
        writes += 1; callback?(); try relay.write(bytes, to: url)
    }
}

/// 合成文件／同步重入，不访问模型、权限、真实剪贴板或钥匙串。
@Suite(.serialized) @MainActor struct AgentProfileOriginTests {
    private func withStore(profiles: [AgentDefinition] = [], _ body: (WorkbenchModel, AgentOriginWriter, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-AgentOrigin-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("configuration.json")
        var configuration = AppConfiguration(); configuration.agents = profiles
        try PrivateFiles.write(JSONEncoder().encode(configuration), to: file)
        let writer = AgentOriginWriter()
        let store = try WorkbenchModel(dataDirectory: directory, allowContextCapture: false,
            clipboardWriter: { _ in }, clipboardChangeCount: { 0 }, clipboardReader: { nil },
            credentialReader: { _ in nil }, credentialWriter: { _, _ in }, configurationWriter: writer.write,
            applicationCatalog: ApplicationCatalog(roots: []), languageApplier: { _ in })
        defer { writer.callback = nil; store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        try body(store, writer, file)
    }

    @Test(arguments: [false, true]) func removedOrChangedSourceCannotBeResaved(deleted: Bool) throws {
        try withStore { store, writer, file in
            let editor = WorkspaceSession(); #expect(editor.saveAgentProfile(in: store))
            let original = editor.agentProfile
            editor.agentProfile.instructions = "Synthetic kept draft"; editor.agentInput = "Synthetic kept task"
            if deleted { #expect(store.removeAgent(original.id)) }
            else { var update = original; update.name = "Synthetic changed elsewhere"; #expect(store.saveAgent(update)) }
            let bytes = try Data(contentsOf: file), writes = writer.writes, draft = editor.agentProfile
            #expect(editor.agentProfileSaveState(in: store) == .sourceChanged)
            #expect(!editor.saveAgentProfile(in: store))
            #expect(editor.agentProfile == draft && editor.agentInput == "Synthetic kept task")
            #expect(writer.writes == writes)
            #expect(try Data(contentsOf: file) == bytes)
            if !deleted {
                editor.editAgentProfile(try #require(store.configuration.agents.first), in: store)
                #expect(editor.agentProfileSaveState(in: store) == .saved(2))
                editor.agentProfile.instructions = "Synthetic new edit"; #expect(editor.saveAgentProfile(in: store))
            }
        }
    }

    @Test(arguments: [false, true]) func exactABACannotReuseEditOrRemovalOrigin(deleteAndRecreate: Bool) throws {
        try withStore { store, writer, file in
            let editor = WorkspaceSession(); #expect(editor.saveAgentProfile(in: store))
            let original = editor.agentProfile, origin = try #require(store.agentProfileOrigin(for: editor.agentProfile))
            let review = AgentProfileRemovalReview(profile: original, origin: origin)
            if deleteAndRecreate {
                #expect(store.removeAgent(original.id)); #expect(store.saveAgent(original))
            } else {
                var changed = store.configuration; changed.agents[0].instructions += "Synthetic B"
                #expect(store.commitSettingsConfiguration(changed))
                changed.agents = [original]; #expect(store.commitSettingsConfiguration(changed))
            }
            #expect(store.configuration.agents == [original])
            #expect(store.agentProfileOrigin(for: original) != origin)
            let writes = writer.writes, bytes = try Data(contentsOf: file)
            #expect(!editor.saveAgentProfile(in: store) && !store.removeAgentProfile(review))
            #expect(writer.writes == writes)
            #expect(try Data(contentsOf: file) == bytes)
            // 给旧快照套当前来源也必须核对其准确内容。
            var stale = original; stale.instructions += "Synthetic stale"
            let other = WorkspaceSession(); other.editAgentProfile(stale, in: store)
            #expect(!other.saveAgentProfile(in: store))
        }
    }

    @Test func unrelatedConfigurationAndCollectionOrderKeepOrigin() throws {
        let first = AgentDefinition(); var second = AgentDefinition(); second.name = "Synthetic second"
        try withStore(profiles: [first, second]) { store, _, _ in
            let editor = WorkspaceSession(); editor.loadInitialAgentProfile(in: store)
            let origin = try #require(store.agentProfileOrigin(for: first))
            var next = store.configuration; next.language = "zh-Hans"; next.appearance = "dark"
            next.agents.reverse(); next.agents[0].instructions += "Synthetic other update"
            #expect(store.commitSettingsConfiguration(next))
            #expect(store.agentProfileOrigin(for: first) == origin)
            editor.agentProfile.instructions = "Synthetic valid edit"; #expect(editor.saveAgentProfile(in: store))
            #expect(editor.agentProfile.version == 2)
        }
        var definition = first
        let a = UUID(), b = UUID()
        definition.allowedCommandIDs = [a, b]; definition.allowedMCPToolNames = ["SyntheticA", "SyntheticB"]
        var revisions = AgentProfileRevisions(profiles: [definition])
        let origin = try #require(revisions.origin(for: definition))
        definition.allowedCommandIDs = [b, a]; definition.allowedMCPToolNames = ["SyntheticB", "SyntheticA"]
        revisions.reconcile([definition]); #expect(revisions.origin(for: definition) == origin)
        definition.modelOptions = .init(model: "Café")
        revisions.reconcile([definition]); let composed = try #require(revisions.origin(for: definition))
        definition.modelOptions = .init(model: "Cafe\u{301}")
        revisions.reconcile([definition]); #expect(revisions.origin(for: definition) != composed)
        revisions.reconcile([definition, definition]); #expect(revisions.origin(for: definition) == nil)
    }

    @Test(arguments: [InterfaceWriteRelay.Failure.before, .after]) func persistenceFailureDoesNotRotateOrigin(failure: InterfaceWriteRelay.Failure) throws {
        try withStore { store, writer, file in
            let editor = WorkspaceSession(); #expect(editor.saveAgentProfile(in: store))
            let original = editor.agentProfile, origin = store.agentProfileOrigin(for: editor.agentProfile)
            let bytes = try Data(contentsOf: file)
            editor.agentProfile.instructions = "Synthetic pending edit"; writer.relay.failure = failure
            #expect(!editor.saveAgentProfile(in: store))
            #expect(store.agentProfileOrigin(for: original) == origin)
            #expect(editor.agentProfileSaveState(in: store) == .modified)
            #expect(try Data(contentsOf: file) == bytes)
            #expect(editor.saveAgentProfile(in: store))
            #expect(editor.agentProfile.version == 2)
        }
    }

    @Test(arguments: [0, -1, Int.max]) func invalidOrExhaustedVersionLoadsAndHasExplicitRecovery(version: Int) throws {
        var definition = AgentDefinition(); definition.version = version; definition.instructions = "Synthetic old instructions"
        try withStore(profiles: [definition]) { store, writer, file in
            let editor = WorkspaceSession(); editor.loadInitialAgentProfile(in: store)
            #expect(editor.agentProfile == definition && store.agentProfileOrigin(for: definition) != nil)
            if version <= 0 { #expect(throws: (any Error).self) { try RunDefinitionFingerprint.reference(definition) } }
            let bytes = try Data(contentsOf: file)
            #expect(!editor.saveAgentProfile(in: store) && writer.writes == 0)
            #expect((try Data(contentsOf: file)) == bytes)
            editor.agentInput = "Synthetic task kept"
            editor.copyAgentDraftToNewProfile()
            #expect(editor.agentProfile.id != definition.id && editor.agentProfile.version == 1)
            #expect(editor.agentProfile.instructions == definition.instructions && editor.agentInput == "Synthetic task kept")
            #expect(editor.saveAgentProfile(in: store))
            #expect(store.configuration.agents.count == 2 && store.configuration.agents.first == definition)
            let origin = try #require(store.agentProfileOrigin(for: definition))
            #expect(store.removeAgentProfile(.init(profile: definition, origin: origin)))
        }
    }

    @Test func newSourceIsBoundToItsIDAndCopyKeepsRawBudgetText() throws {
        try withStore { store, _, _ in
            let editor = WorkspaceSession(), other = WorkspaceSession()
            #expect(editor.saveAgentProfile(in: store))
            other.agentProfile.id = editor.agentProfile.id
            #expect(!other.saveAgentProfile(in: store))
            #expect(store.removeAgent(editor.agentProfile.id))
            #expect(!other.saveAgentProfile(in: store))
            editor.setAgentTokenThresholdEnabled(true); editor.setAgentTokenThresholdText("  bad token  ")
            editor.setAgentCostThresholdEnabled(true); editor.setAgentCostCurrencyText(" usd "); editor.setAgentCostAmountText(" bad cost ")
            editor.copyAgentDraftToNewProfile()
            #expect(editor.agentRunTokenText == "  bad token  " && editor.agentCostCurrencyText == " usd " && editor.agentCostAmountText == " bad cost ")
            #expect(editor.agentProfileSaveState(in: store) == .notSaved && !editor.saveAgentProfile(in: store))
            editor.setAgentTokenThresholdText("100"); editor.setAgentCostCurrencyText("USD"); editor.setAgentCostAmountText("1.5")
            #expect(editor.saveAgentProfile(in: store))
        }
    }

    @Test func writerAndPublishedCallbacksCannotCommitNestedChanges() throws {
        try withStore { store, writer, file in
            let editor = WorkspaceSession(); #expect(editor.saveAgentProfile(in: store))
            let original = editor.agentProfile, origin = try #require(store.agentProfileOrigin(for: original))
            let other = WorkspaceSession(); other.editAgentProfile(original, in: store)
            var callbackCount = 0, nestedAccepted = false
            let attempt = {
                callbackCount += 1
                nestedAccepted = nestedAccepted || other.saveAgentProfile(in: store)
                nestedAccepted = nestedAccepted || store.saveAgent(original)
                nestedAccepted = nestedAccepted || store.removeAgent(original.id)
                nestedAccepted = nestedAccepted || store.removeAgentProfile(.init(profile: original, origin: origin))
                nestedAccepted = nestedAccepted || store.setLanguage("zh-Hans")
                nestedAccepted = nestedAccepted || store.setLauncherShortcut(nil)
                nestedAccepted = nestedAccepted || store.saveAPIConfiguration(endpoint: "https://synthetic.invalid/v1", modelName: "synthetic", localHTTP: false, tokenParameter: "max_tokens", apiKey: "")
            }
            writer.callback = attempt
            let subscription = store.objectWillChange.sink { attempt() }
            defer { subscription.cancel(); writer.callback = nil }
            editor.agentProfile.instructions = "Synthetic outer edit"
            #expect(editor.saveAgentProfile(in: store))
            #expect(callbackCount >= 3 && !nestedAccepted && writer.writes == 2)
            #expect(editor.agentProfile.version == 2 && editor.agentProfile.instructions == "Synthetic outer edit")
            let persisted = try JSONDecoder().decode(AppConfiguration.self, from: Data(contentsOf: file))
            #expect(persisted.agents == store.configuration.agents && persisted.language == "system")
        }
    }

    @Test func writerDraftChangeIsKeptAndEditorTransitionsRejectReentrantSaves() throws {
        try withStore { store, writer, _ in
            let editor = WorkspaceSession(); #expect(editor.saveAgentProfile(in: store))
            let original = editor.agentProfile
            writer.callback = { editor.agentProfile.instructions = "Synthetic callback edit" }
            editor.agentProfile.instructions = "Synthetic submitted edit"
            #expect(editor.saveAgentProfile(in: store))
            writer.callback = nil
            #expect(editor.agentProfile.instructions == "Synthetic callback edit")
            #expect(store.configuration.agents.first?.instructions == "Synthetic submitted edit")
            #expect(editor.agentProfileSaveState(in: store) == .sourceChanged)
            editor.loadInitialAgentProfile(in: store)
            #expect(editor.agentProfile.instructions == "Synthetic callback edit")
            #expect(store.removeAgent(original.id))
            var reentrantAccepted = false
            let subscription = editor.objectWillChange.sink { reentrantAccepted = reentrantAccepted || editor.saveAgentProfile(in: store) }
            editor.copyAgentDraftToNewProfile(); editor.newAgentProfile()
            subscription.cancel()
            #expect(!reentrantAccepted && store.configuration.agents.isEmpty)
            let copiedID = editor.agentProfile.id
            editor.loadInitialAgentProfile(in: store)
            #expect(editor.agentProfile.id == copiedID)
        }
    }

    @Test func directWriterConfigurationMutationIsRejectedBeforePublication() throws {
        try withStore { store, writer, file in
            let editor = WorkspaceSession(); #expect(editor.saveAgentProfile(in: store))
            var nestedAccepted = false
            writer.callback = {
                writer.callback = nil
                nestedAccepted = store.updateSessionConfiguration { $0.agents[0].instructions = "Synthetic synchronous external change" }
            }
            editor.agentProfile.instructions = "Synthetic submitted edit"
            #expect(editor.saveAgentProfile(in: store) && !nestedAccepted)
            #expect(store.configuration.agents.first?.instructions == "Synthetic submitted edit")
            let persisted = try JSONDecoder().decode(AppConfiguration.self, from: Data(contentsOf: file))
            #expect(persisted.agents == store.configuration.agents)
            #expect(editor.agentProfileSaveState(in: store) == .saved(2))
        }
    }

    @Test(arguments: ["settings", "workspace", "api", "shortcut"])
    func configurationPublisherRejectsReentrantMutationThroughFeedback(path: String) throws {
        try withStore { store, writer, file in
            var attempts = 0, nestedAccepted = false
            let attempt = {
                attempts += 1
                nestedAccepted = store.updateSessionConfiguration { $0.language = "zh-Hans" } || nestedAccepted
                nestedAccepted = store.setLanguage("zh-Hans") || nestedAccepted
            }
            writer.callback = attempt
            let subscription = store.objectWillChange.sink { attempt() }
            defer { subscription.cancel(); writer.callback = nil }
            var candidate = store.configuration; candidate.language = "en"
            let accepted: Bool
            switch path {
            case "settings": accepted = store.commitSettingsConfiguration(candidate)
            case "workspace": accepted = store.commitWorkspaceConfiguration(candidate)
            case "shortcut": accepted = store.commitShortcutConfiguration(candidate)
            default: accepted = store.saveAPIConfiguration(endpoint: "https://synthetic.invalid/v1", modelName: "synthetic-model", localHTTP: false, tokenParameter: "max_tokens", apiKey: "")
            }
            #expect(accepted && attempts >= 2 && !nestedAccepted)
            let persisted = try JSONDecoder().decode(AppConfiguration.self, from: Data(contentsOf: file))
            #expect(persisted.language == store.configuration.language && persisted.endpoint == store.configuration.endpoint)
            #expect(store.configuration.language == (path == "api" ? "system" : "en"))
            #expect(!store.configurationMutationInProgress)
        }
    }
}

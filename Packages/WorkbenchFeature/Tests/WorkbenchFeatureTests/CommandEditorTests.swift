import Foundation
import Combine
import Testing
import ExecutionCore
import MacAdapters
@testable import WorkbenchFeature

@Suite(.serialized) @MainActor struct CommandEditorTests {
    @Test func fixedArgumentsAndIndependentModeDraftsKeepExactBytes() throws {
        let argv = ["", "a b", "'\"", "e\u{301}", "$(synthetic)"]
        let command = SavedCommand(name: "Synthetic", executable: "/usr/bin/printf", arguments: argv)
        let draft = try CommandEditorDraft(command, source: .new(command.id))
        draft.requestMode(.parameters); #expect(draft.value.mode == .fixed)
        draft.confirmModeChange()
        let resolved = try draft.value.form().resolve([:])
        #expect(resolved.map { Data($0.utf8) } == argv.map { Data($0.utf8) })
        draft.edit { $0.parts[0].text = "form only" }
        draft.requestMode(.fixed)
        #expect(try draft.value.fixedArguments() == argv)
        draft.setAdvanced(true); let fixedJSON = draft.value.fixedJSON
        draft.setAdvanced(false); draft.requestMode(.parameters)
        #expect(draft.value.parts[0].text == "form only" && draft.value.fixedJSON == fixedJSON)
        draft.requestMode(.fixed)
        #expect(try draft.value.definition(id: command.id).arguments.map { Data($0.utf8) } == argv.map { Data($0.utf8) })
    }

    @Test func sixFieldKindsKeepEmptyFalseUnicodeAndRequiredWithoutDefault() throws {
        let form = CommandParameterForm(fields: [
            .init(id: "text", label: "Text", kind: .text, defaultValue: .text("")),
            .init(id: "int", label: "Int", kind: .integer(minimum: -9, maximum: 9), defaultValue: .integer(-9)),
            .init(id: "bool", label: "Bool", kind: .boolean, defaultValue: .boolean(false)),
            .init(id: "choice", label: "Choice", kind: .choice(["", "é", "e\u{301}"]), defaultValue: .choice("e\u{301}")),
            .init(id: "file", label: "File", kind: .filePath, defaultValue: .path("/tmp/synthetic file")),
            .init(id: "dir", label: "Dir", kind: .directoryPath, defaultValue: .path("/tmp"))
        ], arguments: [.value(field: "text"), .value(field: "int"), .flag(name: "--synthetic", field: "bool"),
                       .value(field: "choice"), .value(field: "file"), .value(field: "dir")])
        let command = SavedCommand(name: "Synthetic", executable: "/usr/bin/printf", parameterForm: form)
        let draft = try CommandEditorDraft(command, source: .new(command.id))
        #expect(try draft.value.form() == form)
        draft.setAdvanced(true); draft.setAdvanced(false)
        #expect(try draft.value.form() == form)
        #expect(try draft.value.form().resolve([:]).map { Data($0.utf8) } == ["", "-9", "e\u{301}", "/tmp/synthetic file", "/tmp"].map { Data($0.utf8) })
        draft.edit { $0.fields[0].hasDefault = false }
        let definition = try draft.value.definition(id: command.id)
        #expect(definition.parameterForm?.fields.first?.defaultValue == nil)
        #expect((try? definition.parameterForm?.resolve([:])) == nil)
        draft.requestMode(.fixed); draft.confirmModeChange()
        #expect(draft.value.mode == .fixed && draft.value.fixed.isEmpty)
        draft.requestMode(.parameters); #expect(draft.value.fields.count == 6)
    }

    @Test func bindingsFollowRowIdentityAndNeverRebindToDeletedKey() throws {
        let command = parameterCommand()
        let draft = try CommandEditorDraft(command, source: .new(command.id))
        let fieldID = try #require(draft.value.fields.first?.id)
        draft.edit { $0.fields[0].key = "renamed" }
        #expect(draft.value.parts[0].fieldID == fieldID && draft.value.parts[0].lastFieldKey == "renamed")
        #expect(try draft.value.form().arguments == [.value(field: "renamed")])
        draft.edit { $0.fields.removeAll() }
        draft.edit { var field = CommandFieldRow(); field.key = "renamed"; field.label = "Replacement"; $0.fields.append(field) }
        #expect(draft.value.parts[0].fieldID == fieldID && draft.value.fields[0].id != fieldID)
        #expect((try? draft.value.form()) == nil)
        draft.showPreview(); #expect(draft.errorRow == draft.value.parts[0].id)
    }

    @Test func typeChangeRequiresExplicitDefaultConfirmationAndKeepsInvalidInput() throws {
        let command = parameterCommand(defaultValue: .text("false"))
        let draft = try CommandEditorDraft(command, source: .new(command.id))
        let field = draft.value.fields[0].id
        draft.edit { $0.fields[0].kind = .boolean }
        #expect(draft.value.fields[0].defaultNeedsReview && (try? draft.value.form()) == nil)
        draft.confirmDefault(field)
        #expect(try draft.value.form().fields[0].defaultValue == .boolean(false))
        draft.edit { $0.fields[0].kind = .integer; $0.fields[0].defaultText = "+1"; $0.fields[0].minimum = "bad bound" }
        draft.confirmDefault(field)
        #expect(draft.value.fields[0].defaultText == "+1" && draft.value.fields[0].minimum == "bad bound" && draft.value.fields[0].defaultNeedsReview)
    }

    @Test func invalidAndUnknownJSONStayVisibleAndFeedbackCannotReenter() throws {
        let command = parameterCommand()
        let draft = try CommandEditorDraft(command, source: .new(command.id))
        draft.setAdvanced(true)
        var object = try #require(JSONSerialization.jsonObject(with: Data(draft.value.formJSON.utf8)) as? [String: Any])
        object["unsupportedSentinel"] = "KEEP"
        let raw = String(decoding: try JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
        draft.edit { $0.formJSON = raw }
        var notifications = 0
        let observer = draft.$notice.dropFirst().sink { _ in notifications += 1; draft.setAdvanced(false); draft.showPreview() }
        draft.setAdvanced(false)
        #expect(draft.value.formAdvanced && draft.value.formJSON == raw && notifications == 1)
        draft.edit { $0.formJSON = "{ invalid raw" }
        draft.setAdvanced(false)
        #expect(draft.value.formAdvanced && draft.value.formJSON == "{ invalid raw")
        observer.cancel()
    }

    @Test func structureAndDisplayConversionCannotBypassBudgetOrInvalidateKeptDefinition() async throws {
        try await withFixture { fixture in
        let command = SavedCommand(name: "Synthetic", executable: "/usr/bin/printf", arguments: [String(repeating: "\u{1}", count: 400_000)])
        let draft = try CommandEditorDraft(command, source: .new(command.id))
        draft.setAdvanced(true)
        #expect(!draft.value.fixedAdvanced && draft.value.fixed[0].text.utf8.count == 400_000)
        draft.showPreview(); #expect(draft.preview == nil) // 编码前拒绝过大显示，保存资格仍保留。
        #expect(draft.save(in: fixture.store))
        let second = SavedCommand(name: "Synthetic second", executable: "/usr/bin/printf")
        let limited = try CommandEditorDraft(second, source: .new(second.id))
        #expect(!limited.edit { $0.fixed.append(contentsOf: (0..<10_000).map { _ in CommandTextRow() }) })
        #expect(limited.value.fixed.isEmpty && !limited.save(in: fixture.store))
        limited.edit { $0.name = "Synthetic corrected" }
        #expect(limited.save(in: fixture.store))
        let nodes = try CommandEditorDraft(second, source: .new(UUID()))
        let manyEmpty = "[" + Array(repeating: "\"\"", count: 20_000).joined(separator: ",") + "]"
        nodes.edit { $0.fixedAdvanced = true; $0.fixedJSON = manyEmpty }
        nodes.setAdvanced(false)
        #expect(nodes.value.fixedAdvanced && nodes.value.fixedJSON == manyEmpty)
        let old = SavedCommand(name: "Synthetic legacy", executable: "/usr/bin/printf", arguments: Array(repeating: "", count: 10_000))
        let legacy = try CommandEditorDraft(old, source: .new(old.id))
        #expect(try legacy.value.definition(id: old.id).arguments.count == 10_000)
        legacy.requestMode(.parameters); legacy.confirmModeChange()
        #expect(legacy.value.mode == .fixed && legacy.value.fixed.count == 10_000)
        }
    }

    @Test func sourceChangesAndABACannotOverwriteButCopyPreservesDraft() async throws {
        try await withFixture { fixture in
            let store = fixture.store, original = parameterCommand()
            #expect(store.saveCommand(original))
            let session = SettingsSession(store: store); session.editCommand(original)
            let draft = try #require(session.commandEditor)
            draft.edit { $0.name = "Unsaved name"; $0.fields[0].defaultText = "kept"; $0.fields[0].hasDefault = true }
            var changed = original; changed.name = "Other editor"
            #expect(store.saveCommand(changed)); #expect(!draft.save(in: store))
            #expect(store.saveCommand(original)); #expect(!draft.save(in: store))
            #expect(!draft.closed && draft.value.name == "Unsaved name")
            draft.copyToNewCommand(); let newID = draft.commandID
            #expect(newID != original.id && draft.value.fields[0].defaultText == "kept")
            #expect(draft.save(in: store))
            #expect(store.configuration.savedCommands.contains { $0.id == newID && $0.name == "Unsaved name" })
            #expect(store.configuration.savedCommands.contains { $0.id == original.id && $0.name == original.name })
            #expect(store.tasks.isEmpty && store.commandEditorBudgets.isEmpty)
        }
    }

    @Test func loadableInvalidLegacyDefinitionCanBeRepairedWithoutChangingRunFingerprintRules() async throws {
        try await withFixture { fixture in
            let store = fixture.store
            let invalid = SavedCommand(name: "Synthetic invalid", executable: "/usr/bin/printf", timeout: 0)
            store.updateSessionConfiguration { $0.savedCommands.append(invalid) }
            #expect((try? RunDefinitionFingerprint.reference(invalid)) == nil)
            let session = SettingsSession(store: store); session.editCommand(invalid)
            let draft = try #require(session.commandEditor)
            draft.edit { $0.timeout = "15" }
            #expect(draft.save(in: store))
            #expect(store.configuration.savedCommands.first { $0.id == invalid.id }?.timeout == 15)
        }
    }

    @Test(arguments: [false, true]) func persistenceFailuresKeepDraftAndOldDiskBytes(afterWrite: Bool) async throws {
        let writer = EditorWriteRelay()
        try await withFixture(writer: { try writer.write($0, to: $1) }) { fixture in
            let store = fixture.store, original = parameterCommand()
            #expect(store.saveCommand(original))
            let file = fixture.directory.appendingPathComponent("configuration.json"), oldBytes = try Data(contentsOf: file)
            let session = SettingsSession(store: store); session.editCommand(original)
            let draft = try #require(session.commandEditor)
            draft.setAdvanced(true); draft.edit { $0.name = "Changed synthetic name" }
            let raw = draft.value.formJSON, id = draft.id
            writer.faultAfterWrite = afterWrite
            #expect(!draft.save(in: store))
            #expect(!draft.closed && session.commandEditor?.id == id && draft.value.name == "Changed synthetic name" && draft.value.formJSON == raw)
            #expect(store.configuration.savedCommands.first { $0.id == original.id } == original)
            #expect(try Data(contentsOf: file) == oldBytes)
            writer.faultAfterWrite = nil
            #expect(draft.save(in: store))
        }
    }

    @Test func hidingReopensWithNewTicketAndLateDismissCannotReleaseNewOwner() async throws {
        try await withFixture { fixture in
            let store = fixture.store, session = SettingsSession(store: fixture.store)
            session.setVisible(true); session.beginNewCommand()
            let draft = try #require(session.commandEditor), old = try #require(session.commandEditorPresentation)
            session.commandEditorDidAppear(old.id)
            draft.edit { $0.name = "Synthetic preserved"; $0.fixedAdvanced = true; $0.fixedJSON = "[ invalid raw" }
            session.setVisible(false)
            #expect(!draft.closed && store.commandEditorBudgets[draft.id] != nil)
            session.setVisible(true)
            session.commandEditorDidDismiss(old.id)
            let current = try #require(session.commandEditorPresentation)
            #expect(current.id != old.id && current.draftID == draft.id)
            session.commandEditorDidAppear(current.id)
            session.commandEditorDidDismiss(old.id)
            #expect(session.commandEditor === draft && draft.value.fixedJSON == "[ invalid raw")
            session.invalidateCommandEditor()
            #expect(store.commandEditorBudgets[draft.id] != nil && !session.canBeginSavedItemEditor)
            session.commandEditorDidDismiss(current.id)
            #expect(session.commandEditor == nil && store.commandEditorBudgets.isEmpty && session.canBeginSavedItemEditor)
        }
    }

    @Test func incomingQueueCancellationReclaimsActivePinAndBudget() async throws {
        try await withFixture { fixture in
            let store = fixture.store, session = SettingsSession(store: fixture.store), run = UUID()
            try store.enqueueCommandReview(parameterCommand(), runID: run)
            let observer = store.$pendingCommandReviews.dropFirst().sink { _ in session.invalidateCommandEditor(); session.beginNewCommand() }
            #expect(!session.beginCommandReview(run, in: store))
            #expect(session.commandEditor == nil && store.activeCommandReviews.isEmpty && store.commandEditorBudgets.isEmpty)
            observer.cancel()
        }
    }

    @Test func hidingDuringTicketPublicationSuspendsWithoutCancellingDraft() async throws {
        try await withFixture { fixture in
            let session = SettingsSession(store: fixture.store)
            session.setVisible(true)
            let observer = session.$commandEditorPresentation.dropFirst().sink { ticket in
                if ticket != nil { session.setVisible(false) }
            }
            session.beginNewCommand()
            let draft = try #require(session.commandEditor), old = try #require(session.commandEditorPresentation)
            #expect(!draft.closed && old.dismissing && !session.commandEditorVisible)
            session.commandEditorDidDismiss(old.id)
            #expect(session.commandEditor === draft && fixture.store.commandEditorBudgets[draft.id] != nil)
            observer.cancel()
            session.setVisible(true)
            let current = try #require(session.commandEditorPresentation)
            #expect(current.id != old.id && session.ownsCommandEditorPresentation(current.id, draftID: draft.id))
            session.commandEditorDidAppear(old.id)
            #expect(!draft.appeared)
            session.invalidateCommandEditor(); session.commandEditorDidDismiss(current.id)
            #expect(fixture.store.commandEditorBudgets.isEmpty)
        }
    }

    @Test func claimedAIReviewStaysPinnedUntilAccurateNativeDismissal() async throws {
        try await withFixture { fixture in
            let store = fixture.store, session = SettingsSession(store: fixture.store), other = SettingsSession(store: fixture.store), run = UUID()
            try store.enqueueCommandReview(parameterCommand(), runID: run)
            session.setVisible(true); #expect(session.beginCommandReview(run, in: store))
            let ticket = try #require(session.commandEditorPresentation)
            session.commandEditorDidAppear(ticket.id)
            #expect(!other.beginCommandReview(run, in: store)); other.invalidateCommandEditor()
            session.invalidateCommandEditor()
            #expect(store.activeCommandReviews[run] != nil && !store.commandEditorBudgets.isEmpty)
            session.commandEditorDidDismiss(UUID())
            #expect(store.activeCommandReviews[run] != nil)
            session.commandEditorDidDismiss(ticket.id)
            #expect(store.activeCommandReviews.isEmpty && store.commandEditorBudgets.isEmpty)
        }
    }

    @Test func cancellingBeforeSheetAppearsStillWaitsForExactTicketRelease() async throws {
        try await withFixture { fixture in
            let store = fixture.store, session = SettingsSession(store: fixture.store), run = UUID()
            try store.enqueueCommandReview(parameterCommand(), runID: run)
            session.setVisible(true); #expect(session.beginCommandReview(run, in: store))
            let draft = try #require(session.commandEditor), ticket = try #require(session.commandEditorPresentation)
            #expect(!draft.appeared)
            session.invalidateCommandEditor()
            #expect(draft.closed && !session.ownsCommandEditorPresentation(ticket.id, draftID: draft.id))
            #expect(store.activeCommandReviews[run] != nil && store.commandEditorBudgets[draft.id] != nil)
            session.commandEditorDidAppear(ticket.id); #expect(!draft.appeared)
            session.commandEditorDidDismiss(ticket.id)
            #expect(store.activeCommandReviews.isEmpty && store.commandEditorBudgets.isEmpty && session.commandEditor == nil)
        }
    }

    @Test func writerReentryCannotSubmitOrOpenAnotherEditor() async throws {
        let writer = EditorWriteRelay()
        try await withFixture(writer: { try writer.write($0, to: $1) }) { fixture in
            let store = fixture.store, session = SettingsSession(store: fixture.store)
            session.beginNewCommand(); let draft = try #require(session.commandEditor)
            draft.edit { $0.name = "Synthetic new" }
            var nestedSave: Bool?, otherSave: Bool?
            writer.onWrite = {
                nestedSave = draft.save(in: store)
                otherSave = store.saveCommand(.init(name: "Synthetic reentry", executable: "/usr/bin/true"))
                session.beginNewCommand()
            }
            #expect(draft.save(in: store))
            #expect(nestedSave == false && otherSave == false && writer.writes == 1)
            #expect(store.configuration.savedCommands.filter { $0.id == draft.commandID }.count == 1)
            #expect(store.configuration.savedCommands.allSatisfy { $0.name != "Synthetic reentry" })
            writer.onWrite = nil
        }
    }

    @Test func capacityFailureDoesNotConsumePendingReview() async throws {
        let fixture = try WorkflowIntegrationFixture(sessionLimits: .init(textBytes: 8 * 1_048_576))
        do {
            await fixture.stopAutomaticWork()
            let store = fixture.store, session = SettingsSession(store: fixture.store), run = UUID()
            try store.enqueueCommandReview(parameterCommand(), runID: run)
            #expect(!session.beginCommandReview(run, in: store))
            #expect(store.pendingCommandReviews.map(\.id) == [run] && store.activeCommandReviews.isEmpty && store.commandEditorBudgets.isEmpty)
            await fixture.cleanup()
        } catch { await fixture.cleanup(); throw error }
    }

    private func parameterCommand(defaultValue: CommandParameterValue? = nil) -> SavedCommand {
        .init(name: "Synthetic parameters", executable: "/usr/bin/printf", parameterForm: .init(
            fields: [.init(id: "text", label: "Synthetic text", kind: .text, defaultValue: defaultValue)], arguments: [.value(field: "text")]))
    }
    private func withFixture(writer: (@MainActor (Data, URL) throws -> Void)? = nil,
                             _ body: @MainActor (WorkflowIntegrationFixture) async throws -> Void) async throws {
        let fixture = try WorkflowIntegrationFixture(configurationWriter: writer)
        do { await fixture.stopAutomaticWork(); try await body(fixture); await fixture.cleanup() }
        catch { await fixture.cleanup(); throw error }
    }
}

@MainActor private final class EditorWriteRelay {
    var faultAfterWrite: Bool?
    var onWrite: (@MainActor () -> Void)?
    var writes = 0
    func write(_ data: Data, to url: URL) throws {
        writes += 1; onWrite?()
        if faultAfterWrite == false { throw POSIXError(.EIO) }
        try PrivateFiles.write(data, to: url)
        if faultAfterWrite == true { throw POSIXError(.EIO) }
    }
}

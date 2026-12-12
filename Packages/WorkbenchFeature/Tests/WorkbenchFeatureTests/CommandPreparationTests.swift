import Foundation
import Combine
import Darwin
import Testing
import ExecutionCore
import MacAdapters
@testable import WorkbenchFeature

enum CommandUserEntry: CaseIterable, Sendable, Equatable { case launcher, shortcut, settings, collection }
private final class CommandPreparationFault: @unchecked Sendable {
    let point: InvocationPersistencePoint
    private let lock = NSLock()
    private var armed = false
    init(_ point: InvocationPersistencePoint) { self.point = point }
    func arm() { lock.lock(); armed = true; lock.unlock() }
    func check(_ kind: String, _ point: InvocationPersistencePoint) -> Int32? {
        lock.lock(); defer { lock.unlock() }
        guard armed, kind == "cli", point == self.point else { return nil }
        armed = false; return EIO
    }
}
@MainActor private final class CommandTerminalProbe { var files: [URL] = [] }

/// UI接纳使用真实会话，进程只运行本地合成argv探针，Terminal由注入opener替代。
@Suite(.serialized) @MainActor struct CommandPreparationTests {
    private func withFixture(limits: SessionRetentionPolicy = .init(), terminal: TerminalHandoffAdapter = .init(),
        fault: @escaping @Sendable (String, InvocationPersistencePoint) -> Int32? = { _, _ in nil },
        _ body: (WorkflowIntegrationFixture, WorkspaceSession) async throws -> Void) async throws {
        let fixture = try WorkflowIntegrationFixture(terminalHandoff: terminal, sessionLimits: limits, invocationPersistenceFault: fault)
        await fixture.stopAutomaticWork()
        let session = WorkspaceSession(); session.setVisible(true, in: fixture.store)
        fixture.store.inputCommitAllowed = { true }
        fixture.store.onPrepareCommand = { [weak store = fixture.store, weak session] request in
            guard let store, let session else { return false }; return session.presentCommandPreparation(request, in: store)
        }
        let cleanup: @MainActor () async -> Void = {
            session.invalidateCommandPreparation()
            if let draft = session.commandPreparation { session.commandPreparationDidDismiss(draft.id) }
            fixture.store.onPrepareCommand = nil
            await fixture.cleanup()
        }
        do { try await body(fixture, session); await cleanup() }
        catch { await cleanup(); throw error }
    }
    private func makeCommand(_ directory: URL, executable: String = "/usr/bin/printf", interactive: Bool = false) -> SavedCommand {
        .init(name: "Synthetic prepared command", executable: executable, workingDirectory: directory.path, interactive: interactive,
            parameterForm: .init(fields: [.init(id: "text", label: "Synthetic text", kind: .text, defaultValue: .text("Synthetic default"))],
                                 arguments: executable == "/usr/bin/printf" ? [.literal("%s"), .value(field: "text")] : [.value(field: "text")]))
    }
    private func prepare(_ command: SavedCommand, in store: WorkbenchModel, session: WorkspaceSession) throws -> CommandPreparationDraft {
        #expect(store.saveCommand(command))
        guard case .presented(let id) = store.launchSavedCommand(command) else { Issue.record("Preparation was not accepted"); throw WorkflowIntegrationFixtureError.unexpectedCapability }
        let draft = try #require(session.commandPreparation); #expect(draft.id == id)
        return draft
    }

    @Test(arguments: CommandUserEntry.allCases) func fourEntriesPrepareWithoutEffectsThenRunExactArgv(entry: CommandUserEntry) async throws {
        try await withFixture { f, session in
            let command = makeCommand(f.directory); #expect(f.store.saveCommand(command)); #expect(f.store.setTaskMaterialRetention(true))
            var dismissals: [Bool] = []; f.store.onDismiss = { dismissals.append($0) }
            let key = "command." + command.id.uuidString
            switch entry {
            case .launcher:
                let item = try #require(f.store.catalog.first { $0.id == key }); f.store.execute(item)
                #expect(dismissals == [false])
            case .shortcut:
                #expect(f.store.isParameterCommandShortcut(key))
                f.store.performCommand(try #require(f.store.prepareShortcutInvocation(id: key)))
                #expect(dismissals == [false])
            case .settings:
                guard case .presented = f.store.launchSavedCommand(command) else { Issue.record("Settings did not present"); return }
            case .collection:
                #expect(f.store.saveCollection(id: nil, name: "Synthetic collection", commandIDs: [key]))
                f.store.runCollectionAction(key)
            }
            let draft = try #require(session.commandPreparation)
            #expect(f.store.tasks.isEmpty && f.store.executionReservations.isEmpty && f.store.configuration.preferences.recent[key] == nil)
            #expect(await f.store.invocationStore.list().isEmpty)
            let text = "RUNTIME_ANSWER_SENTINEL 'quote' $(synthetic_no_exec) $HOME;界"
            draft.edit("text", mode: .custom, text: text); draft.makeReview(in: f.store)
            #expect(try #require(draft.review).invocation.execution.arguments == ["%s", text])
            let reentry = f.store.$tasks.dropFirst().sink { _ in session.submitCommandPreparation(in: f.store) }
            session.submitCommandPreparation(in: f.store); reentry.cancel()
            let id = try #require(draft.startedTaskID)
            #expect(f.store.tasks.count == 1 && draft.closed && draft.inputs.isEmpty && draft.review == nil)
            #expect(f.store.configuration.preferences.recent[key] == nil && !f.store.commandPreparationBudgets.isEmpty)
            try await f.drain(id)
            #expect(try f.task(id).output == text && f.task(id).status == .completed)
            let receipt = try #require(await f.store.invocationStore.list().first { $0.id == id })
            let reference = try RunDefinitionFingerprint.reference(command), fingerprint = try f.store.fingerprint(command)
            #expect(receipt.inputShape == .unretainedCommandParameters && receipt.runAttempt?.definition == reference)
            #expect(receipt.configurationFingerprint == fingerprint)
            #expect(f.store.configuration.preferences.recent[key] != nil && f.store.commandPreparationBudgets.isEmpty && f.store.taskMaterialCaptures[id] == nil)
            var exported = f.store.configuration; exported.agents = []
            let export = try ConfigurationExportProjection.make(source: ConfigurationExportFixture.source(exported), sections: [.definitions, .shortcuts])
            #expect(!export.preview.contains("RUNTIME_ANSWER_SENTINEL"))
            let enumerator = try #require(FileManager.default.enumerator(at: f.directory, includingPropertiesForKeys: [.isRegularFileKey]))
            for case let url as URL in enumerator {
                if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                    #expect(try Data(contentsOf: url).range(of: Data("RUNTIME_ANSWER_SENTINEL".utf8)) == nil)
                }
            }
            let reopened = try InvocationStore(directory: f.directory.appendingPathComponent("invocations"))
            #expect(await reopened.list().first { $0.id == id }?.inputShape == .unretainedCommandParameters)
        }
    }

    @Test(arguments: [0, 1, 2]) func sourceABADeletionAndContributionToggleInvalidateOnlyTheTarget(change: Int) async throws {
        try await withFixture { f, session in
            let command = makeCommand(f.directory), draft = try prepare(command, in: f.store, session: session)
            draft.makeReview(in: f.store)
            var next = f.store.configuration; next.language = "zh-Hans"; next.savedCommands.append(.init(name: "Synthetic other", executable: "/usr/bin/true"))
            #expect(f.store.commitSettingsConfiguration(next) && draft.canSubmit(in: f.store))
            if change == 0 {
                var changed = command; changed.name += " B"; #expect(f.store.saveCommand(changed)); #expect(f.store.saveCommand(command))
            } else if change == 1 {
                next = f.store.configuration; next.savedCommands.removeAll { $0.id == command.id }; #expect(f.store.commitSettingsConfiguration(next)); #expect(f.store.saveCommand(command))
            } else {
                f.store.onShortcutConfigurationChanged = { _ in }
                #expect(f.store.setContributionEnabled(false, id: BuiltinContributionID.commands))
                #expect(f.store.setContributionEnabled(true, id: BuiltinContributionID.commands))
            }
            #expect(!draft.canSubmit(in: f.store)); session.submitCommandPreparation(in: f.store)
            #expect(f.store.tasks.isEmpty && !draft.closed && !draft.inputs.isEmpty)
            session.cancelCommandPreparation(draft.id)
            #expect(draft.closed && draft.inputs.isEmpty && session.commandPreparation == nil && f.store.commandPreparationBudgets.isEmpty)
        }
    }

    @Test func defaultsFalseOmissionAndByteExactChoicesStayDistinctAndOldPathsCannotOverwrite() async throws {
        try await withFixture { f, session in
            var command = makeCommand(f.directory)
            command.parameterForm = .init(fields: [
                .init(id: "text", label: "Synthetic text", kind: .text, defaultValue: .text("A")),
                .init(id: "flag", label: "Synthetic flag", kind: .boolean, required: false),
                .init(id: "choice", label: "Synthetic choice", kind: .choice(["é", "e\u{301}"])),
                .init(id: "path", label: "Synthetic path", kind: .filePath, required: false)
            ], arguments: [.value(field: "text"), .value(field: "flag"), .value(field: "choice"), .value(field: "path")])
            let draft = try prepare(command, in: f.store, session: session)
            draft.edit("text", mode: .custom, text: "B"); draft.edit("text", mode: .useDefault)
            draft.edit("flag", mode: .custom, text: "false"); draft.edit("choice", mode: .custom, text: "e\u{301}"); draft.edit("path", mode: .omit)
            draft.makeReview(in: f.store)
            let argv = try #require(draft.review).invocation.execution.arguments
            #expect(argv.count == 3 && argv[0] == "A" && argv[1] == "false" && Data(argv[2].utf8) == Data("e\u{301}".utf8))
            #expect(draft.inputs["text"]?.text == "B")
            draft.discardReview(); draft.edit("path", mode: .custom, text: "/synthetic/first")
            let old = try #require(draft.beginPathChoice("path")); draft.edit("path", text: "/synthetic/new")
            draft.finishPathChoice(old, field: "path", path: "/synthetic/old")
            #expect(draft.inputs["path"]?.text == "/synthetic/new" && !draft.choosingPath)
            let late = try #require(draft.beginPathChoice("path")); session.cancelCommandPreparation(draft.id)
            draft.finishPathChoice(late, field: "path", path: "/synthetic/late")
            #expect(draft.closed && draft.inputs.isEmpty)
        }
    }

    @Test func presentationAndReviewNotificationsCannotLoseWindowClosure() async throws {
        try await withFixture { f, session in
            let command = makeCommand(f.directory); #expect(f.store.saveCommand(command))
            let presentation = session.$commandPreparation.dropFirst().sink { incoming in if incoming != nil { session.setVisible(false, in: f.store) } }
            #expect(!f.store.launchSavedCommand(command).accepted); presentation.cancel()
            #expect(session.commandPreparation == nil && f.store.commandPreparationBudgets.isEmpty)
            session.setVisible(true, in: f.store)
            let draft = try prepare(command, in: f.store, session: session)
            let review = draft.$review.dropFirst().sink { incoming in if incoming != nil { session.setVisible(false, in: f.store) } }
            draft.makeReview(in: f.store); review.cancel()
            #expect(draft.closed && draft.review == nil && draft.inputs.isEmpty && session.commandPreparation == nil && f.store.tasks.isEmpty)
        }
    }

    @Test func incomingCancelByIDAndIMEKeepZeroEffects() async throws {
        try await withFixture { f, session in
            let command = makeCommand(f.directory); #expect(f.store.saveCommand(command))
            let incoming = session.$commandPreparation.dropFirst().sink { draft in if let draft { session.cancelCommandPreparation(draft.id) } }
            #expect(!f.store.launchSavedCommand(command).accepted); incoming.cancel()
            #expect(session.commandPreparation == nil && f.store.commandPreparationBudgets.isEmpty)
            let draft = try prepare(command, in: f.store, session: session)
            f.store.inputCommitAllowed = { false }; draft.makeReview(in: f.store)
            #expect(draft.review == nil && f.store.tasks.isEmpty)
            f.store.inputCommitAllowed = { true }; draft.makeReview(in: f.store)
            f.store.inputCommitAllowed = { false }; session.submitCommandPreparation(in: f.store)
            #expect(draft.startedTaskID == nil && !draft.closed)
            f.store.inputCommitAllowed = { true }; session.cancelCommandPreparation(draft.id)
            #expect(f.store.commandPreparationBudgets.isEmpty)
        }
    }

    @Test(arguments: [false, true]) func budgetWaitsForBothPresentationAndWorker(workerFirst: Bool) async throws {
        try await withFixture { f, session in
            let draft = try prepare(makeCommand(f.directory, executable: "/usr/bin/true"), in: f.store, session: session)
            draft.appeared = true; draft.makeReview(in: f.store)
            session.submitCommandPreparation(in: f.store); let id = try #require(draft.startedTaskID)
            if workerFirst {
                try await f.drain(id)
                #expect(f.store.commandPreparationBudgets[draft.id]?.executionID == nil && f.store.commandPreparationBudgets[draft.id]?.presentationOwned == true)
                session.commandPreparationDidDismiss(draft.id)
            } else {
                session.commandPreparationDidDismiss(draft.id)
                #expect(f.store.commandPreparationBudgets[draft.id]?.executionID == id && f.store.commandPreparationBudgets[draft.id]?.presentationOwned == false)
                try await f.drain(id)
            }
            #expect(f.store.commandPreparationBudgets.isEmpty)
        }
    }

    @Test func textCapacityRefusesBeforePublishingAForm() async throws {
        try await withFixture(limits: .init(textBytes: 1_048_576)) { f, session in
            let command = makeCommand(f.directory); #expect(f.store.saveCommand(command))
            #expect(!f.store.launchSavedCommand(command).accepted)
            #expect(session.commandPreparation == nil && f.store.tasks.isEmpty && f.store.commandPreparationBudgets.isEmpty)
        }
    }

    @Test func capacityRefusalKeepsAnswersButCancellationDuringFailureIsHonored() async throws {
        try await withFixture { f, session in
            let draft = try prepare(makeCommand(f.directory), in: f.store, session: session); draft.makeReview(in: f.store)
            let occupied = Set((0..<f.store.sessionLimits.activeTasks).map { _ in UUID() }); f.store.executionReservations.formUnion(occupied)
            defer { f.store.executionReservations.subtract(occupied) }
            session.submitCommandPreparation(in: f.store)
            #expect(!draft.closed && draft.review != nil && draft.startedTaskID == nil && f.store.tasks.isEmpty)
            let notice = draft.$notice.dropFirst().sink { _ in session.invalidateCommandPreparation() }
            session.submitCommandPreparation(in: f.store); notice.cancel()
            #expect(draft.closed && draft.inputs.isEmpty && session.commandPreparation == nil && f.store.commandPreparationBudgets.isEmpty)
        }
    }

    @Test(arguments: [InvocationPersistencePoint.beforeWrite, .afterRename]) func failedIntentNeverDispatchesOrRecordsRecent(point: InvocationPersistencePoint) async throws {
        let fault = CommandPreparationFault(point)
        try await withFixture(fault: { kind, point in fault.check(kind, point) }) { f, session in
            let marker = f.directory.appendingPathComponent("Synthetic-must-not-exist")
            let command = makeCommand(f.directory, executable: "/usr/bin/touch"), draft = try prepare(command, in: f.store, session: session)
            draft.edit("text", mode: .custom, text: marker.path); draft.makeReview(in: f.store); fault.arm()
            session.submitCommandPreparation(in: f.store); let id = try #require(draft.startedTaskID)
            try await f.drain(id)
            #expect(!FileManager.default.fileExists(atPath: marker.path) && f.store.configuration.preferences.recent["command." + command.id.uuidString] == nil)
            #expect(try f.task(id).status == .failed && f.store.commandPreparationBudgets.isEmpty)
        }
    }

    @Test(arguments: [0, 1, 2]) func terminalConsentAndScriptLifecycleAreExplicit(outcome: Int) async throws {
        let probe = CommandTerminalProbe()
        let adapter = TerminalHandoffAdapter(acknowledgementTimeout: .milliseconds(20), opener: { url, reply in
            probe.files.append(url); if outcome != 1 { reply(outcome == 2) }
        })
        try await withFixture(terminal: adapter) { f, session in
            let command = makeCommand(f.directory, interactive: true), draft = try prepare(command, in: f.store, session: session)
            draft.makeReview(in: f.store); session.submitCommandPreparation(in: f.store)
            #expect(f.store.tasks.isEmpty && probe.files.isEmpty)
            draft.setTerminalConsent(true); draft.edit("text", mode: .custom, text: "Synthetic 'quoted' Terminal parameter")
            draft.makeReview(in: f.store); #expect(!draft.canSubmit(in: f.store))
            let invocation = try #require(draft.review).invocation
            draft.setTerminalConsent(true); session.submitCommandPreparation(in: f.store)
            let id = try #require(draft.startedTaskID); try await f.drain(id)
            let file = try #require(probe.files.first); #expect(probe.files.count == 1)
            if outcome == 0 { #expect(!FileManager.default.fileExists(atPath: file.path)) }
            else {
                #expect(try String(contentsOf: file, encoding: .utf8) == TerminalLaunchScript.make(invocation: invocation, launchFile: file))
                #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o700)
            }
            #expect(try f.task(id).status == (outcome == 0 ? .failed : (outcome == 1 ? .interrupted : .handedOff)))
        }
    }
}

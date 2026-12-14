import Foundation
import Testing
import ExecutionCore
import AutomationCore
@testable import WorkbenchFeature

@Suite(.serialized) @MainActor struct AutomationParameterDraftTests {
    @Test func exactEmptyFalseOmissionAndUnicodeAreDistinct() throws {
        let empty = CommandParameterDefinition(id: "empty", label: "Synthetic empty", kind: .text, required: false)
        let flag = CommandParameterDefinition(id: "flag", label: "Synthetic boolean", kind: .boolean, required: false)
        let choice = CommandParameterDefinition(id: "choice", label: "Synthetic choice", kind: .choice(["é", "e\u{301}"]))
        let group = AutomationParameterGroup(id: UUID(), title: "Synthetic", definitionFingerprint: "first", fields: [empty, flag, choice])
        var draft = AutomationParameterDraftCollection()
        let acceptedEmpty = draft.edit(.init(mode: .custom, text: ""), field: empty, group: group)
        #expect(acceptedEmpty)
        let acceptedFalse = draft.edit(.init(mode: .custom, text: "false"), field: flag, group: group)
        #expect(acceptedFalse)
        let acceptedChoice = draft.edit(.init(mode: .custom, text: "e\u{301}"), field: choice, group: group)
        #expect(acceptedChoice)
        var answers = try draft.answers(for: [group])
        #expect(answers[group.id]?["empty"] == .value(.text("")))
        #expect(answers[group.id]?["flag"] == .value(.boolean(false)))
        #expect(answers[group.id]?["choice"] == .value(.choice("e\u{301}")))
        #expect(answers[group.id]?["choice"] != .value(.choice("é")))
        let acceptedOmission = draft.edit(.init(mode: .omit, text: ""), field: empty, group: group)
        #expect(acceptedOmission)
        answers = try draft.answers(for: [group])
        #expect(answers[group.id]?["empty"] == .omit)
        let acceptedDefault = draft.edit(.init(mode: .useDefault, text: ""), field: empty, group: group)
        #expect(acceptedDefault)
        #expect(try draft.answers(for: [group])[group.id]?["empty"] == nil)
    }
    @Test func invalidIntegerTextCannotReuseLastValidValue() throws {
        let field = CommandParameterDefinition(id: "number", label: "Synthetic integer", kind: .integer(minimum: -9, maximum: 9))
        let group = AutomationParameterGroup(id: UUID(), title: "Synthetic", definitionFingerprint: "first", fields: [field])
        var draft = AutomationParameterDraftCollection()
        let acceptedValidInteger = draft.edit(.init(mode: .custom, text: "4"), field: field, group: group)
        #expect(acceptedValidInteger)
        #expect(try draft.answers(for: [group])[group.id]?["number"] == .value(.integer(4)))
        let acceptedIncompleteInteger = draft.edit(.init(mode: .custom, text: "-"), field: field, group: group)
        #expect(acceptedIncompleteInteger)
        #expect(draft.input(field, group: group).text == "-")
        #expect(throws: AutomationParameterDraftError.invalidValues) { try draft.answers(for: [group]) }
        let acceptedNegativeInteger = draft.edit(.init(mode: .custom, text: "-9"), field: field, group: group)
        #expect(acceptedNegativeInteger)
        #expect(try draft.answers(for: [group])[group.id]?["number"] == .value(.integer(-9)))
    }
    @Test func changedDefinitionAndLatePathChoiceCannotReusePriorAnswers() throws {
        let field = CommandParameterDefinition(id: "path", label: "Synthetic path", kind: .filePath)
        let id = UUID()
        let first = AutomationParameterGroup(id: id, title: "Synthetic", definitionFingerprint: "first", fields: [field])
        let next = AutomationParameterGroup(id: id, title: "Synthetic", definitionFingerprint: "next", fields: [field])
        var draft = AutomationParameterDraftCollection()
        let acceptedOriginalPath = draft.edit(.init(mode: .custom, text: "/tmp/old"), field: field, group: first)
        #expect(acceptedOriginalPath)
        let proposedPicker = draft.beginPathChoice(field: field, group: first)
        let picker = try #require(proposedPicker)
        #expect(throws: AutomationParameterDraftError.pathChoicePending) { try draft.answers(for: [first]) }
        draft.reconcile([next])
        #expect(draft.needsReview(next))
        #expect(throws: AutomationParameterDraftError.definitionChanged) { try draft.answers(for: [next]) }
        draft.reviewCurrent(next)
        draft.finishPathChoice(picker, path: "/tmp/late", field: field, group: first)
        #expect(draft.input(field, group: next).mode == .useDefault)
        #expect(draft.input(field, group: next).text.isEmpty)
        #expect(throws: AutomationParameterDraftError.invalidValues) { try draft.answers(for: [next]) }
    }
    @Test func observedDefinitionABANeverReactivatesOldAnswers() throws {
        let field = CommandParameterDefinition(id: "text", label: "Synthetic text", kind: .text)
        let id = UUID()
        let first = AutomationParameterGroup(id: id, title: "Synthetic", definitionFingerprint: "first", fields: [field])
        let other = AutomationParameterGroup(id: id, title: "Synthetic", definitionFingerprint: "other", fields: [field])
        var draft = AutomationParameterDraftCollection()
        let acceptedOriginalAnswer = draft.edit(.init(mode: .custom, text: "Synthetic private answer"), field: field, group: first)
        #expect(acceptedOriginalAnswer)
        draft.reconcile([other]); draft.reconcile([first])
        #expect(draft.needsReview(first) && draft.entries[id]?.inputs.isEmpty == true)
        #expect(draft.input(field, group: first).mode == .useDefault)
        #expect(throws: AutomationParameterDraftError.definitionChanged) { try draft.answers(for: [first]) }
        draft.reviewCurrent(first)
        #expect(throws: AutomationParameterDraftError.invalidValues) { try draft.answers(for: [first]) }
    }
    @Test func allGroupsShareOneRawTextBudget() throws {
        let field = CommandParameterDefinition(id: "text", label: "Synthetic text", kind: .text)
        let first = AutomationParameterGroup(id: UUID(), title: "First", definitionFingerprint: "first", fields: [field])
        let second = AutomationParameterGroup(id: UUID(), title: "Second", definitionFingerprint: "second", fields: [field])
        var draft = AutomationParameterDraftCollection()
        let acceptedMaximum = draft.edit(.init(mode: .custom, text: String(repeating: "a", count: AutomationParameterDraftCollection.maximumBytes)), field: field, group: first)
        #expect(acceptedMaximum)
        let acceptedOverLimit = draft.edit(.init(mode: .custom, text: "b"), field: field, group: second)
        #expect(!acceptedOverLimit)
        #expect(draft.invalid(field, group: second))
        #expect(throws: AutomationParameterDraftError.invalidValues) { try draft.answers(for: [first, second]) }
        draft.clear()
        #expect(draft.entries.isEmpty && !draft.choosingPath)
    }
    @Test func workflowRunReadinessUsesCurrentFingerprintAndNeverExecutesDuringEditing() async throws {
        try await withWorkflowIntegrationFixture { fixture in
            let store = fixture.store, session = WorkspaceSession()
            let field = CommandParameterDefinition(id: "text", label: "Synthetic text", kind: .text)
            var command = SavedCommand(name: "Synthetic command", executable: "/usr/bin/printf", workingDirectory: fixture.directory.path)
            command.parameterForm = .init(fields: [field], arguments: [.literal("%s"), .value(field: "text")])
            store.updateSessionConfiguration { $0.savedCommands = [command] }
            var step = WorkflowStep(operation: .savedCommand(command.id), input: .literal("unused"))
            step.commandParameters = ["text": .promptAtRun]
            session.workflowDraft = .init(name: "Synthetic prompt workflow", steps: [step])
            let group = try #require(store.workflowParameterGroups(session.workflowDraft).first)
            #expect(session.workflowRunReadiness(in: store).blocker == .parameterValues)
            let acceptedAnswer = session.workflowParameterDrafts.edit(.init(mode: .custom, text: "Synthetic e\u{301}"), field: field, group: group)
            #expect(acceptedAnswer)
            #expect(session.workflowRunReadiness(in: store).isReady)
            store.updateSessionConfiguration { $0.savedCommands[0].executable = "/usr/bin/false" }
            #expect(session.workflowRunReadiness(in: store).blocker == .parameterDefinitionChanged)
            let changed = try #require(store.workflowParameterGroups(session.workflowDraft).first)
            session.workflowParameterDrafts.reviewCurrent(changed)
            #expect(session.workflowRunReadiness(in: store).blocker == .parameterValues)
            await fixture.assertNoExecution()
        }
    }
}

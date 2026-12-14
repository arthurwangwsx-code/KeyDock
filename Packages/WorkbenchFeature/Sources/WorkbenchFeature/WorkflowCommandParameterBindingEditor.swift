import SwiftUI
import ExecutionCore
import AutomationCore
import KeyDockUI

private enum WorkflowParameterSource: Hashable {
    case useDefault, literal, stepInput, promptAtRun, omit
}

/// 修改绑定按步骤ID重新定位；异步选择或已关闭的sheet不能写到重排后的数组位置。
struct WorkflowCommandParameterBindingEditor: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    let stepID: UUID
    @State private var literalEditor: WorkflowParameterLiteralDraft?

    private var step: WorkflowStep? { session.workflowDraft.steps.first { $0.id == stepID } }
    private var command: SavedCommand? {
        guard let step, case .savedCommand(let id) = step.operation else { return nil }
        return store.configuration.savedCommands.first { $0.id == id }
    }
    var body: some View {
        if let step, let command {
            if let form = command.parameterForm {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("Command parameters")).font(.headline).accessibilityAddTraits(.isHeader)
                Text(L("Fixed values are saved with this workflow. Values entered at run time stay in this session.")).font(.caption).foregroundStyle(.secondary)
                if step.commandParameters == nil {
                    KDInlineNotice(L("This command requires parameter bindings. Configure them before running."))
                    Button(L("Configure parameter bindings")) { initializeBindings(command) }
                } else {
                    if (step.commandParameters ?? [:]).keys.contains(where: { id in !form.fields.contains(where: { $0.id == id }) }) {
                        KDInlineNotice(L("Some saved parameter bindings no longer match this command."))
                        Button(L("Reset parameter bindings")) { initializeBindings(command) }
                    }
                    ForEach(form.fields) { field in
                        VStack(alignment: .leading, spacing: 6) {
                            Picker(field.label, selection: Binding(get: { source(field.id, in: step) }, set: { setSource($0, field: field, command: command) })) {
                                Text(L("Use default")).tag(WorkflowParameterSource.useDefault)
                                Text(L("Fixed value…")).tag(WorkflowParameterSource.literal)
                                Text(L("Use this step's input")).tag(WorkflowParameterSource.stepInput)
                                Text(L("Fill before running")).tag(WorkflowParameterSource.promptAtRun)
                                if !field.required { Text(L("Omit parameter")).tag(WorkflowParameterSource.omit) }
                            }.accessibilityLabel(L("Command parameters") + ": " + field.label)
                            if case .literal(let value) = step.commandParameters?[field.id] {
                                HStack(alignment: .top) {
                                    Text(AutomationParameterDraftCollection.display(value).debugDescription).font(.caption.monospaced()).lineLimit(3).textSelection(.enabled)
                                    Spacer()
                                    Button(L("Edit fixed value…")) { openLiteral(field, command: command) }
                                }
                            } else if case .stepInput = step.commandParameters?[field.id] {
                                Text(L("The full step input is parsed as this field's type. It is never split into shell arguments.")).font(.caption).foregroundStyle(.secondary)
                            } else if case .promptAtRun = step.commandParameters?[field.id] {
                                Text(L("Fill this field in Run. Scheduled workflows cannot ask for values.")).font(.caption).foregroundStyle(.secondary)
                            } else if step.commandParameters?[field.id] == nil {
                                if let value = field.defaultValue {
                                    Text(AutomationParameterDraftCollection.display(value).debugDescription).font(.caption.monospaced()).lineLimit(3).textSelection(.enabled)
                                } else if field.required {
                                    Text(L("No default is defined. Choose a value source for this required field.")).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }.sheet(item: $literalEditor, onDismiss: { session.workflowParameterEditorActive = false }) { draft in
                WorkflowParameterLiteralEditor(draft: draft, cancel: { literalEditor = nil }, apply: { value in
                    guard literalEditor?.id == draft.id, session.workflowDraft.id == draft.workflowID,
                          self.step.flatMap({ store.objectFingerprint($0) }) == draft.stepFingerprint,
                          updateBinding(.literal(value), fieldID: draft.field.id, commandID: draft.commandID,
                        fingerprint: draft.fingerprint, allowsOwnedModal: true) else { return false }
                    literalEditor = nil; return true
                })
            }.onDisappear { literalEditor = nil }
            } else if step.commandParameters != nil {
                KDInlineNotice(L("This command no longer has a parameter form. Clear its old bindings before running."))
                Button(L("Clear parameter bindings")) { clearFixedCommandBindings(command) }
            }
        }
    }
    private func source(_ id: String, in step: WorkflowStep) -> WorkflowParameterSource {
        switch step.commandParameters?[id] {
        case .literal: .literal
        case .stepInput: .stepInput
        case .promptAtRun: .promptAtRun
        case .omit: .omit
        case nil: .useDefault
        }
    }
    private func initializeBindings(_ command: SavedCommand) {
        guard !session.hasPendingOrDismissingModal, !store.isShuttingDown,
              let index = session.workflowDraft.steps.firstIndex(where: { $0.id == stepID }),
              case .savedCommand(let id) = session.workflowDraft.steps[index].operation, id == command.id,
              let current = store.configuration.savedCommands.first(where: { $0.id == id }),
              RunDefinitionFingerprint.commandEditFingerprint(current) == RunDefinitionFingerprint.commandEditFingerprint(command),
              current.parameterForm != nil else { return }
        session.workflowDraft.steps[index].commandParameters = [:]
    }
    private func clearFixedCommandBindings(_ command: SavedCommand) {
        guard !session.hasPendingOrDismissingModal, !store.isShuttingDown,
              let index = session.workflowDraft.steps.firstIndex(where: { $0.id == stepID }),
              case .savedCommand(let id) = session.workflowDraft.steps[index].operation, id == command.id,
              let current = store.configuration.savedCommands.first(where: { $0.id == id }), current.parameterForm == nil,
              RunDefinitionFingerprint.commandEditFingerprint(current) == RunDefinitionFingerprint.commandEditFingerprint(command) else { return }
        session.workflowDraft.steps[index].commandParameters = nil
    }
    private func setSource(_ source: WorkflowParameterSource, field: CommandParameterDefinition, command: SavedCommand) {
        if source == .literal { openLiteral(field, command: command); return }
        guard let fingerprint = RunDefinitionFingerprint.commandEditFingerprint(command) else { return }
        let binding: WorkflowCommandParameterBinding? = switch source {
        case .useDefault: nil
        case .stepInput: .stepInput
        case .promptAtRun: .promptAtRun
        case .omit: .omit
        case .literal: nil
        }
        _ = updateBinding(binding, fieldID: field.id, commandID: command.id, fingerprint: fingerprint)
    }
    private func openLiteral(_ field: CommandParameterDefinition, command: SavedCommand) {
        guard !session.hasPendingOrDismissingModal, !store.isShuttingDown,
              let fingerprint = RunDefinitionFingerprint.commandEditFingerprint(command), let step,
              let stepFingerprint = store.objectFingerprint(step) else { return }
        let initial: String
        if case .literal(let value) = step.commandParameters?[field.id] { initial = AutomationParameterDraftCollection.display(value) }
        else { initial = AutomationParameterDraftCollection.initialInput(field).text }
        session.workflowParameterEditorActive = true
        literalEditor = .init(workflowID: session.workflowDraft.id, stepFingerprint: stepFingerprint, commandID: command.id, fingerprint: fingerprint, field: field, initialText: initial)
    }
    private func updateBinding(_ value: WorkflowCommandParameterBinding?, fieldID: String, commandID: UUID,
                               fingerprint: String, allowsOwnedModal: Bool = false) -> Bool {
        guard !store.isShuttingDown, allowsOwnedModal ? session.workflowParameterEditorActive : !session.hasPendingOrDismissingModal,
              let index = session.workflowDraft.steps.firstIndex(where: { $0.id == stepID }),
              case .savedCommand(let currentID) = session.workflowDraft.steps[index].operation, currentID == commandID,
              let command = store.configuration.savedCommands.first(where: { $0.id == commandID }),
              RunDefinitionFingerprint.commandEditFingerprint(command) == fingerprint,
              command.parameterForm?.fields.contains(where: { $0.id == fieldID }) == true,
              session.workflowDraft.steps[index].commandParameters != nil else { return false }
        session.workflowDraft.steps[index].commandParameters?[fieldID] = value
        return true
    }
}

private struct WorkflowParameterLiteralDraft: Identifiable {
    let id = UUID()
    let workflowID: UUID
    let stepFingerprint: String
    let commandID: UUID
    let fingerprint: String
    let field: CommandParameterDefinition
    let initialText: String
}
private struct WorkflowParameterLiteralEditor: View {
    let draft: WorkflowParameterLiteralDraft
    let cancel: () -> Void
    let apply: (CommandParameterValue) -> Bool
    @State private var text: String
    @State private var rejected = false
    @State private var changed = false
    @State private var pathChoice: UUID?
    init(draft: WorkflowParameterLiteralDraft, cancel: @escaping () -> Void, apply: @escaping (CommandParameterValue) -> Bool) {
        self.draft = draft; self.cancel = cancel; self.apply = apply; _text = State(initialValue: draft.initialText)
    }
    private var parsed: CommandParameterValue? {
        guard !rejected else { return nil }
        return try? draft.field.parse(text)
    }
    private func edit(_ value: String) {
        guard value.utf8.prefix(CommandParameterForm.maximumValueBytes + 1).count <= CommandParameterForm.maximumValueBytes else { rejected = true; return }
        text = value; rejected = false; changed = false
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Fixed command parameter")).font(.headline)
            Text(draft.field.label).font(.title3)
            Text(L("This value will be saved in the workflow definition.")).font(.caption).foregroundStyle(.secondary)
            AutomationParameterValueEditor(field: draft.field, text: Binding(get: { text }, set: edit), beginPathChoice: {
                guard pathChoice == nil else { return nil }; let id = UUID(); pathChoice = id; return id
            }, finishPathChoice: { id, path in
                guard pathChoice == id else { return }; pathChoice = nil; if let path { edit(path) }
            })
            if parsed == nil { KDInlineNotice(L("Check this parameter value.")) }
            if changed { KDInlineNotice(L("This command or step changed. Cancel and review its current definition.")) }
            HStack {
                Button(L("Cancel"), action: cancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("Apply value")) {
                    guard let parsed else { return }; if !apply(parsed) { changed = true }
                }.buttonStyle(.borderedProminent).disabled(parsed == nil || pathChoice != nil)
            }
        }.padding(24).frame(minWidth: 460, idealWidth: 560, maxWidth: 680)
    }
}

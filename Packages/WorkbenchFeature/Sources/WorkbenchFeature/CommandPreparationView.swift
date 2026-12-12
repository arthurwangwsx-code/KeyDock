import SwiftUI
import UniformTypeIdentifiers
import ExecutionCore
import KeyDockUI

struct CommandPreparationSheetHost: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    @ObservedObject var draft: CommandPreparationDraft
    @State private var presented = false
    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .sheet(isPresented: Binding(get: { presented && !draft.closed }, set: { value in
                if !value { session.cancelCommandPreparation(draft.id) }; presented = value
            }), onDismiss: { session.commandPreparationDidDismiss(draft.id) }) {
                CommandPreparationView(store: store, session: session, draft: draft).onAppear { draft.appeared = true }
            }
            .onAppear { if !draft.closed { presented = true } else { session.commandPreparationDidDismiss(draft.id) } }
            .onChange(of: draft.closed) { _, value in if value { presented = false } }
    }
}

struct CommandPreparationView: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    @ObservedObject var draft: CommandPreparationDraft
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Prepare command parameters")).font(.headline)
            Text(draft.request.command.name).font(.title2.weight(.semibold)).lineLimit(2).textSelection(.enabled)
            Text(L("Nothing runs until you review the arguments and choose Run command.")).foregroundStyle(.secondary)
            Divider()
            CommandParameterContentView(store: store, draft: draft)
            if !store.commandPreparationIsCurrent(draft.request) {
                KDInlineNotice(L("This command changed or was disabled. Cancel and prepare its current version."))
            } else if !draft.notice.rendered().isEmpty { KDInlineNotice(draft.notice.rendered()) }
            CommandParameterRetentionNotice(interactive: draft.request.command.interactive)
            Divider()
            HStack {
                Button(L("Cancel")) { session.cancelCommandPreparation(draft.id) }.keyboardShortcut(.cancelAction)
                if draft.review != nil {
                    Button(L("Edit parameters")) { store.performUserInputAction { draft.discardReview() } }
                } else {
                    Button(L("Review arguments")) { store.performUserInputAction { draft.makeReview(in: store) } }
                        .disabled(draft.choosingPath || !store.commandPreparationIsCurrent(draft.request))
                }
                Spacer()
                Button(L("Run command")) { store.performUserInputAction { session.submitCommandPreparation(draft.id, in: store) } }
                    .buttonStyle(.borderedProminent).disabled(!draft.canSubmit(in: store))
                    .help(L("Command-Return runs the reviewed command."))
            }
        }.padding(24).frame(minWidth: 560, idealWidth: 660, maxWidth: 760, minHeight: 460, idealHeight: 600, maxHeight: 720)
            .environment(\.locale, KDLocalizer.locale)

    }
}

/// 普通运行和历史新尝试共用填写／精确预览；派发与取消仍由各自宿主持有。
struct CommandParameterContentView: View {
    @FocusState private var focusedField: String?
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var draft: CommandPreparationDraft
    var scrollFields = true
    var reviewHeight: CGFloat?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let review = draft.review {
                ReadOnlyTextPreview(text: review.preview, transparent: true, accessibilityLabel: L("Exact command arguments and environment"), monospaced: true, pointSize: 12)
                    .frame(height: reviewHeight).frame(maxWidth: .infinity, maxHeight: scrollFields ? .infinity : nil)
                if draft.request.command.interactive {
                    Text(L("Terminal uses a private temporary script containing these parameters. The script removes itself when it starts and may remain if it never starts. After handoff, manage execution in Terminal; cancelling here cannot recall it.")).font(.caption).foregroundStyle(.secondary)
                    Toggle(L("Allow this temporary Terminal script"), isOn: Binding(get: { draft.allowsTerminalScript }, set: draft.setTerminalConsent))
                }
            } else {
                if scrollFields { ScrollView { fields } } else { fields }
            }
        }.frame(maxWidth: .infinity, maxHeight: scrollFields ? .infinity : nil).disabled(draft.closed)
            .task(id: draft.id) {
                await Task.yield()
                guard !Task.isCancelled, !draft.closed else { return }
                if let field = draft.fields.first(where: { $0.required && $0.defaultValue == nil }) ?? draft.fields.first { focusedField = "source." + field.id }
            }
            .onChange(of: draft.errors) { _, errors in
                if let field = draft.fields.first(where: { errors.contains($0.id) }) {
                    focusedField = (draft.inputs[field.id]?.mode == .custom ? "value." : "source.") + field.id
                }
            }
    }
    private var fields: some View {
        VStack(alignment: .leading, spacing: 18) {
            if draft.fields.isEmpty { Text(L("This command has no fields. Review its literal arguments before running.")) }
            ForEach(draft.fields) { field in CommandParameterFieldView(draft: draft, field: field, focus: $focusedField) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
    }
}

struct CommandParameterRetentionNotice: View {
    let interactive: Bool
    var body: some View {
        Group {
            if interactive { Text(L("Parameter values are not saved in history. After handoff, output is managed in Terminal.")) }
            else { Text(L("Parameter values are not saved in history. Output stays in this session unless you explicitly save it.")) }
        }.font(.caption).foregroundStyle(.secondary)
    }
}

private struct CommandParameterFieldView: View {
    @ObservedObject var draft: CommandPreparationDraft
    let field: CommandParameterDefinition
    var focus: FocusState<String?>.Binding
    @State private var pathPicker = false
    @State private var pathChoiceID: UUID?
    private var input: CommandParameterInput { draft.inputs[field.id] ?? .init(text: "") }
    private var text: Binding<String> { .init(get: { input.text }, set: { draft.edit(field.id, text: $0) }) }
    private var defaultText: String {
        switch field.defaultValue {
        case .some(.text(let value)), .some(.choice(let value)), .some(.path(let value)): value.debugDescription
        case .some(.integer(let value)): String(value)
        case .some(.boolean(let value)): value ? "true" : "false"
        case nil: ""
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(field.label).font(.headline).accessibilityAddTraits(.isHeader)
                Text(field.required ? L("Required") : L("Optional")).font(.caption).foregroundStyle(.secondary)
            }
            Picker(L("Parameter source"), selection: Binding(get: { input.mode }, set: { draft.edit(field.id, mode: $0) })) {
                Text(L("Use default")).tag(CommandParameterInputMode.useDefault)
                Text(L("Enter a value")).tag(CommandParameterInputMode.custom)
                if !field.required { Text(L("Omit parameter")).tag(CommandParameterInputMode.omit) }
            }.pickerStyle(.segmented).accessibilityLabel(field.label + ": " + L("Parameter source")).focused(focus, equals: "source." + field.id)
            if input.mode == .custom { valueEditor }
            else if input.mode == .useDefault {
                if field.defaultValue != nil { Text(defaultText).font(.caption.monospaced()).lineLimit(3).textSelection(.enabled) }
                else { Text(L("No default is defined. Enter a value if this field is required.")).font(.caption).foregroundStyle(.secondary) }
            }
            if draft.errors.contains(field.id) { Text(L("Check this parameter value.")).font(.caption).foregroundStyle(.red) }
        }
        .fileImporter(isPresented: $pathPicker, allowedContentTypes: field.kind == .directoryPath ? [.folder] : [.item], allowsMultipleSelection: false) { result in
            guard let id = pathChoiceID else { return }; pathChoiceID = nil
            let path = (try? result.get())?.first?.path
            draft.finishPathChoice(id, field: field.id, path: path)
        }
    }
    @ViewBuilder private var valueEditor: some View {
        switch field.kind {
        case .text:
            TextEditor(text: text).font(.body).frame(minHeight: 72, maxHeight: 120).modifier(KDReadingSurface()).accessibilityLabel(field.label).focused(focus, equals: "value." + field.id)
        case .integer(let minimum, let maximum):
            TextField(L("Whole number"), text: text).accessibilityLabel(field.label).focused(focus, equals: "value." + field.id)
            if minimum != nil || maximum != nil {
                Text(L("Whole number range") + ": " + [minimum.map { "≥ " + String($0) }, maximum.map { "≤ " + String($0) }].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .boolean:
            Toggle(L("Enabled"), isOn: Binding(get: { input.text == "true" }, set: { draft.edit(field.id, text: $0 ? "true" : "false") }))
                .accessibilityLabel(field.label + ": " + L("Enabled")).focused(focus, equals: "value." + field.id)
        case .choice(let choices):
            Picker(field.label, selection: Binding(get: { Data(input.text.utf8) }, set: { bytes in
                if let selected = choices.first(where: { Data($0.utf8) == bytes }) { draft.edit(field.id, text: selected) }
            })) {
                ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                    Text((choice.isEmpty ? L("Empty value") : choice) + (choices.filter { $0 == choice }.count > 1 ? " (" + String(index + 1) + ")" : ""))
                        .tag(Data(choice.utf8))
                }
            }.focused(focus, equals: "value." + field.id)
        case .filePath, .directoryPath:
            HStack {
                TextField(L("Absolute path"), text: text).accessibilityLabel(field.label).focused(focus, equals: "value." + field.id)
                Button(L("Choose…")) { if let id = draft.beginPathChoice(field.id) { pathChoiceID = id; pathPicker = true } }.accessibilityLabel(L("Choose…") + " " + field.label)
            }
        }
    }
}

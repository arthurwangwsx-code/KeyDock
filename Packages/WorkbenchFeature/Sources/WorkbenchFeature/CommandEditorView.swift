import SwiftUI
import ExecutionCore
import KeyDockUI

struct CommandEditorSheetHost: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: SettingsSession
    @ObservedObject var draft: CommandEditorDraft
    let presentation: CommandEditorPresentation
    @State private var presented = false
    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .sheet(isPresented: Binding(get: { presented && session.ownsCommandEditorPresentation(presentation.id, draftID: draft.id) }, set: { value in
                if !value { session.commandEditorRequestedDismiss(presentation.id) }; presented = value
            }), onDismiss: { session.commandEditorDidDismiss(presentation.id) }) {
                CommandEditorView(store: store, draft: draft).onAppear { session.commandEditorDidAppear(presentation.id) }
            }
            .onAppear {
                if session.ownsCommandEditorPresentation(presentation.id, draftID: draft.id) { presented = true }
                else { session.commandEditorDidDismiss(presentation.id) }
            }
            .onChange(of: draft.closed) { _, value in if value { presented = false } }
            .onChange(of: presentation.dismissing) { _, value in if value { presented = false } }
    }
}

struct CommandEditorView: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var draft: CommandEditorDraft
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Review command")).font(.title2.weight(.semibold))
            Text(L("Define a reusable command. Saving does not run it; parameter values are entered separately before execution.")).foregroundStyle(.secondary)
            Divider()
            if let preview = draft.preview {
                Text(L("Command definition preview")).font(.headline)
                ReadOnlyTextPreview(text: preview, transparent: true, accessibilityLabel: L("Command definition preview"), monospaced: true, pointSize: 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                Form {
                    Section(L("Command")) {
                        TextField(L("Name"), text: binding(\.name))
                        TextField(L("Executable (absolute path)"), text: binding(\.executable))
                        TextField(L("Working directory"), text: binding(\.directory))
                        TextField(L("Timeout in seconds"), text: binding(\.timeout))
                        Toggle(L("Interactive: open in Terminal"), isOn: binding(\.interactive))
                        Toggle(L("Explicit shell mode"), isOn: binding(\.shellMode))
                    }
                    Section(L("Arguments")) {
                        Picker(L("Argument mode"), selection: Binding(get: { draft.value.mode }, set: { mode in store.performUserInputAction { draft.requestMode(mode) } })) {
                            Text(L("Fixed arguments")).tag(CommandArgumentMode.fixed)
                            Text(L("Parameter form")).tag(CommandArgumentMode.parameters)
                        }.pickerStyle(.segmented)
                        Toggle(L("Advanced JSON editing"), isOn: Binding(get: {
                            draft.value.mode == .fixed ? draft.value.fixedAdvanced : draft.value.formAdvanced
                        }, set: { value in store.performUserInputAction { draft.setAdvanced(value) } }))
                        if draft.value.mode == .fixed { fixedArguments }
                        else { parameterForm }
                    }
                    environment
                }.formStyle(.grouped)
                    .onChange(of: draft.errorRow) { _, id in if let id { reader.scrollTo(id, anchor: .center) } }
                }
            }
            if !store.commandEditorSourceIsCurrent(draft.source, id: draft.commandID) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("This command was removed or changed. Keep this draft and create a new command to save it.")).foregroundStyle(.orange)
                    Button(L("Copy draft to a new command")) { store.performUserInputAction { draft.copyToNewCommand() } }
                }
            }
            if !draft.notice.rendered().isEmpty { KDInlineNotice(draft.notice.rendered()) }
            Text(L("Arguments are passed individually. For shell pipelines, explicitly choose an interpreter and its arguments. Environment values are saved locally; avoid putting secrets here.")).font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack {
                Button(L("Cancel")) { draft.invalidate() }.keyboardShortcut(.cancelAction)
                Spacer()
                if draft.preview != nil { Button(L("Back to editing")) { draft.hidePreview() } }
                else { Button(L("Preview definition")) { store.performUserInputAction { draft.showPreview() } } }
                Button(L("Save command")) { store.performUserInputAction { draft.save(in: store) } }
                    .disabled(draft.closed || !store.canCommitCurrentInput)
            }
        }.padding(20).frame(minWidth: 660, idealWidth: 760, maxWidth: 940, minHeight: 520, idealHeight: 720, maxHeight: 920)
            .disabled(draft.closed)
            .confirmationDialog(L("Change command argument mode?"), isPresented: Binding(get: { draft.pendingMode != nil }, set: { if !$0 { draft.cancelModeChange() } })) {
                Button(L("Continue")) { store.performUserInputAction { draft.confirmModeChange() } }
                Button(L("Cancel"), role: .cancel) { draft.cancelModeChange() }
            } message: {
                if draft.pendingMode == .parameters {
                    Text(L("Each fixed argument will become a literal argument in the parameter form. The fixed draft is kept until this editor closes."))
                } else {
                    Text(L("Start a separate empty fixed-argument draft. The parameter form is kept until this editor closes; no default values are substituted."))
                }
            }
    }
    private func binding<Value>(_ path: WritableKeyPath<CommandEditorValue, Value>) -> Binding<Value> {
        Binding(get: { draft.value[keyPath: path] }, set: { value in
            guard value is String || KDTextInputState.permitsCurrentAction else { return }
            draft.edit { $0[keyPath: path] = value }
        })
    }
    @ViewBuilder private var fixedArguments: some View {
        if draft.value.fixedAdvanced {
            jsonEditor(binding(\.fixedJSON), label: L("Arguments (JSON array)"))
        } else {
            Text(L("Each row is one argument, including an empty row. Row order is execution order.")).font(.caption).foregroundStyle(.secondary)
            ForEach(draft.value.fixed) { row in
                HStack {
                    TextField(L("Argument value"), text: fixedBinding(row), axis: .vertical).lineLimit(1...6)
                    orderButtons(row.id, ids: draft.value.fixed.map(\.id), context: L("Argument value") + " " + String((draft.value.fixed.firstIndex { $0.id == row.id } ?? 0) + 1)) { id, delta in draft.edit { move(id, by: delta, in: &$0.fixed) } }
                    removeButton(L("Remove argument") + " " + String((draft.value.fixed.firstIndex { $0.id == row.id } ?? 0) + 1)) { draft.edit { $0.fixed.removeAll { $0.id == row.id } } }
                }
            }
            Button(L("Add argument")) { store.performUserInputAction { draft.edit { $0.fixed.append(.init()) } } }
        }
    }
    @ViewBuilder private var parameterForm: some View {
        if draft.value.formAdvanced { jsonEditor(binding(\.formJSON), label: L("Parameter form JSON")) }
        else {
            Text(L("Define fields, then bind them in argument order. Defaults are part of the saved definition; per-run answers are not saved.")).font(.caption).foregroundStyle(.secondary)
            ForEach(draft.value.fields) { field in CommandFieldEditor(store: store, draft: draft, row: field).id(field.id) }
            Button(L("Add parameter field")) { store.performUserInputAction { draft.edit { $0.fields.append(.init()) } } }
                .disabled(draft.value.fields.count >= CommandParameterForm.maximumFields)
            Divider()
            Text(L("Argument bindings")).font(.headline)
            ForEach(draft.value.parts) { part in CommandPartEditor(draft: draft, row: part).id(part.id) }
            Button(L("Add argument binding")) { store.performUserInputAction { draft.edit { $0.parts.append(.init()) } } }
                .disabled(draft.value.parts.count >= CommandParameterForm.maximumParts)
        }
    }
    private var environment: some View {
        Section(L("Environment")) {
            ForEach(draft.value.environment) { row in
                HStack {
                    TextField(L("Variable name"), text: environmentBinding(row, \.key))
                    TextField(L("Variable value"), text: environmentBinding(row, \.value))
                    removeButton(L("Remove environment variable") + ": " + row.key) { draft.edit { $0.environment.removeAll { $0.id == row.id } } }
                }
            }
            Button(L("Add environment variable")) { store.performUserInputAction { draft.edit { $0.environment.append(.init()) } } }
        }
    }
    private func fixedBinding(_ row: CommandTextRow) -> Binding<String> {
        Binding(get: { draft.value.fixed.first { $0.id == row.id }?.text ?? row.text }, set: { value in
            guard draft.value.fixed.contains(where: { $0.id == row.id }) else { return }
            draft.edit { if let index = $0.fixed.firstIndex(where: { $0.id == row.id }) { $0.fixed[index].text = value } }
        })
    }
    private func environmentBinding(_ row: CommandEnvironmentRow, _ path: WritableKeyPath<CommandEnvironmentRow, String>) -> Binding<String> {
        Binding(get: { (draft.value.environment.first { $0.id == row.id } ?? row)[keyPath: path] }, set: { value in
            guard draft.value.environment.contains(where: { $0.id == row.id }) else { return }
            draft.edit { if let index = $0.environment.firstIndex(where: { $0.id == row.id }) { $0.environment[index][keyPath: path] = value } }
        })
    }
}

private struct CommandFieldEditor: View {
    @ObservedObject var store: WorkbenchModel
    @FocusState private var focused: Bool
    @ObservedObject var draft: CommandEditorDraft
    let row: CommandFieldRow
    private var field: CommandFieldRow { draft.value.fields.first { $0.id == row.id } ?? row }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Parameter field")).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                orderButtons(row.id, ids: draft.value.fields.map(\.id), context: L("Parameter field") + ": " + field.key) { id, delta in draft.edit { move(id, by: delta, in: &$0.fields) } }
                removeButton(L("Remove parameter field") + ": " + field.key) { draft.edit { $0.fields.removeAll { $0.id == row.id } } }
            }
            TextField(L("Field key"), text: binding(\.key)).focused($focused)
            TextField(L("Field label"), text: binding(\.label))
            Picker(L("Field type"), selection: binding(\.kind)) {
                ForEach(CommandFieldKind.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
            }
            Toggle(L("Required parameter"), isOn: binding(\.required))
            if field.kind == .integer {
                HStack { TextField(L("Minimum integer (optional)"), text: binding(\.minimum)); TextField(L("Maximum integer (optional)"), text: binding(\.maximum)) }
            }
            if field.kind == .choice { choices }
            Toggle(L("Use a saved default"), isOn: binding(\.hasDefault))
            if field.hasDefault {
                // 原文可见；空值不冒充false，改类型后也不默默重写旧默认。
                TextField(L("Default value"), text: binding(\.defaultText), axis: .vertical).lineLimit(1...6)
                if field.kind == .boolean { Text(L("Enter true or false for a boolean default.")).font(.caption).foregroundStyle(.secondary) }
                if field.defaultNeedsReview {
                    Text(L("The field type changed. Check and confirm its default value.")).foregroundStyle(.orange)
                    Button(L("Confirm default value")) { store.performUserInputAction { draft.confirmDefault(row.id) } }
                }
            }
            if draft.errorRow == row.id { Text(L("Check this field and its default value.")).foregroundStyle(.red) }
        }.padding(12).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            .onChange(of: draft.errorRow) { _, id in if id == row.id { focused = true } }
    }
    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Choice values (empty text is allowed)")).font(.subheadline)
            ForEach(field.choices) { choice in
                HStack {
                    TextField(L("Choice value"), text: Binding(get: { field.choices.first { $0.id == choice.id }?.text ?? choice.text }, set: { value in
                        guard field.choices.contains(where: { $0.id == choice.id }) else { return }
                        edit { if let index = $0.choices.firstIndex(where: { $0.id == choice.id }) { $0.choices[index].text = value } }
                    }), axis: .vertical).lineLimit(1...6)
                    orderButtons(choice.id, ids: field.choices.map(\.id), context: field.key + ": " + L("Choice value") + " " + String((field.choices.firstIndex { $0.id == choice.id } ?? 0) + 1)) { id, delta in edit { move(id, by: delta, in: &$0.choices) } }
                    removeButton(L("Remove choice") + ": " + field.key + " " + String((field.choices.firstIndex { $0.id == choice.id } ?? 0) + 1)) { edit { $0.choices.removeAll { $0.id == choice.id } } }
                }
            }
            Button(L("Add choice")) { store.performUserInputAction { edit { $0.choices.append(.init()) } } }.disabled(field.choices.count >= CommandParameterForm.maximumChoices)
        }
    }
    private func edit(_ change: (inout CommandFieldRow) -> Void) {
        guard draft.value.fields.contains(where: { $0.id == row.id }) else { return }
        draft.edit { if let index = $0.fields.firstIndex(where: { $0.id == row.id }) { change(&$0.fields[index]) } }
    }
    private func binding<Value>(_ path: WritableKeyPath<CommandFieldRow, Value>) -> Binding<Value> {
        Binding(get: { field[keyPath: path] }, set: { value in
            guard value is String || KDTextInputState.permitsCurrentAction else { return }
            edit { $0[keyPath: path] = value }
        })
    }
}

private struct CommandPartEditor: View {
    @FocusState private var focused: Bool
    @ObservedObject var draft: CommandEditorDraft
    let row: CommandPartRow
    private var part: CommandPartRow { draft.value.parts.first { $0.id == row.id } ?? row }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker(L("Argument kind"), selection: binding(\.kind)) {
                    ForEach(CommandPartKind.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
                }.focused($focused)
                orderButtons(row.id, ids: draft.value.parts.map(\.id), context: L("Argument binding") + " " + String((draft.value.parts.firstIndex { $0.id == row.id } ?? 0) + 1)) { id, delta in draft.edit { move(id, by: delta, in: &$0.parts) } }
                removeButton(L("Remove argument binding") + " " + String((draft.value.parts.firstIndex { $0.id == row.id } ?? 0) + 1)) { draft.edit { $0.parts.removeAll { $0.id == row.id } } }
            }
            if part.kind == .literal { TextField(L("Literal argument"), text: binding(\.text), axis: .vertical).lineLimit(1...6) }
            else {
                if part.kind != .value { TextField(L("Option or flag name"), text: binding(\.text)) }
                Picker(L("Bound parameter field"), selection: binding(\.fieldID)) {
                    Text(L("Choose a field")).tag(Optional<UUID>.none)
                    if let id = part.fieldID, !draft.value.fields.contains(where: { $0.id == id }) {
                        Text(L("Missing field") + ": " + part.lastFieldKey).tag(Optional(id))
                    }
                    ForEach(draft.value.fields) { field in Text(field.key + " — " + field.label).tag(Optional(field.id)) }
                }
                if part.kind == .flag { Text(L("A flag requires a boolean field; false omits the flag.")).font(.caption).foregroundStyle(.secondary) }
            }
            if draft.errorRow == row.id { Text(L("Check this argument binding and its field.")).foregroundStyle(.red) }
        }.padding(12).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            .onChange(of: draft.errorRow) { _, id in if id == row.id { focused = true } }
    }
    private func binding<Value>(_ path: WritableKeyPath<CommandPartRow, Value>) -> Binding<Value> {
        Binding(get: { part[keyPath: path] }, set: { value in
            guard value is String || KDTextInputState.permitsCurrentAction else { return }
            guard draft.value.parts.contains(where: { $0.id == row.id }) else { return }
            draft.edit { if let index = $0.parts.firstIndex(where: { $0.id == row.id }) { $0.parts[index][keyPath: path] = value } }
        })
    }
}

@MainActor private func jsonEditor(_ binding: Binding<String>, label: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(label).font(.subheadline)
        TextEditor(text: binding).font(.system(.body, design: .monospaced)).frame(minHeight: 160, idealHeight: 230).accessibilityLabel(label)
    }
}
@MainActor private func removeButton(_ label: String, action: @escaping () -> Void) -> some View {
    Button(role: .destructive, action: { guard KDTextInputState.permitsCurrentAction else { return }; action() }) { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help(label).accessibilityLabel(label)
}
@MainActor private func orderButtons(_ id: UUID, ids: [UUID], context: String, move: @escaping (UUID, Int) -> Void) -> some View {
    HStack(spacing: 6) {
        Button { guard KDTextInputState.permitsCurrentAction else { return }; move(id, -1) } label: { Image(systemName: "arrow.up") }.disabled(ids.first == id).help(L("Move up")).accessibilityLabel(L("Move up") + ": " + context)
        Button { guard KDTextInputState.permitsCurrentAction else { return }; move(id, 1) } label: { Image(systemName: "arrow.down") }.disabled(ids.last == id).help(L("Move down")).accessibilityLabel(L("Move down") + ": " + context)
    }.buttonStyle(.borderless)
}
private func move<Row: Identifiable>(_ id: UUID, by delta: Int, in rows: inout [Row]) where Row.ID == UUID {
    guard let index = rows.firstIndex(where: { $0.id == id }), rows.indices.contains(index + delta) else { return }
    rows.swapAt(index, index + delta)
}
private extension CommandFieldKind {
    var title: String { switch self { case .text: L("Text"); case .integer: L("Integer"); case .boolean: L("Boolean"); case .choice: L("Choice"); case .filePath: L("File path"); case .directoryPath: L("Directory path") } }
}
private extension CommandPartKind {
    var title: String { switch self { case .literal: L("Literal argument"); case .value: L("Field value"); case .option: L("Option and value"); case .flag: L("Boolean flag") } }
}

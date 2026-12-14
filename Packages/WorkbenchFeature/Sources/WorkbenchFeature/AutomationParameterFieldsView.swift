import SwiftUI
import UniformTypeIdentifiers
import ExecutionCore
import KeyDockUI

struct AutomationParameterFieldsView: View {
    let groups: [AutomationParameterGroup]
    @Binding var drafts: AutomationParameterDraftCollection
    var acceptsGroup: (AutomationParameterGroup) -> Bool
    var didChange: () -> Void = {}
    var body: some View {
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: 14) {
                Text(group.title).font(.headline).accessibilityAddTraits(.isHeader)
                if drafts.needsReview(group) {
                    KDInlineNotice(L("This command or step changed. Review its current parameters before running."))
                    Button(L("Review current parameters")) {
                        guard acceptsGroup(group) else { return }
                        drafts.reviewCurrent(group); didChange()
                    }
                }
                ForEach(group.fields) { field in
                    AutomationParameterInputField(field: field, input: Binding(get: { drafts.input(field, group: group) }, set: { value in
                        guard acceptsGroup(group) else { return }
                        _ = drafts.edit(value, field: field, group: group); didChange()
                    }), invalid: drafts.invalid(field, group: group), beginPathChoice: {
                        guard acceptsGroup(group) else { return nil }
                        let id = drafts.beginPathChoice(field: field, group: group); didChange(); return id
                    }, finishPathChoice: { id, path in
                        guard acceptsGroup(group) else { return }
                        drafts.finishPathChoice(id, path: path, field: field, group: group); didChange()
                    }).disabled(drafts.needsReview(group))
                }
            }.id(group.id.uuidString + group.definitionFingerprint)
        }
    }
}

struct AutomationParameterInputField: View {
    let field: CommandParameterDefinition
    @Binding var input: CommandParameterInput
    let invalid: Bool
    var beginPathChoice: () -> UUID?
    var finishPathChoice: (UUID, String?) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(field.label).font(.callout.weight(.semibold))
                Text(field.required ? L("Required") : L("Optional")).font(.caption).foregroundStyle(.secondary)
            }
            Picker(L("Parameter source"), selection: $input.mode) {
                Text(L("Use default")).tag(CommandParameterInputMode.useDefault)
                Text(L("Enter a value")).tag(CommandParameterInputMode.custom)
                if !field.required { Text(L("Omit parameter")).tag(CommandParameterInputMode.omit) }
            }.pickerStyle(.segmented).accessibilityLabel(field.label + ": " + L("Parameter source"))
            if input.mode == .custom {
                AutomationParameterValueEditor(field: field, text: $input.text, beginPathChoice: beginPathChoice, finishPathChoice: finishPathChoice)
            } else if input.mode == .useDefault {
                if let value = field.defaultValue {
                    Text(AutomationParameterDraftCollection.display(value).debugDescription).font(.caption.monospaced()).lineLimit(3).textSelection(.enabled)
                } else { Text(L("No default is defined. Enter a value if this field is required.")).font(.caption).foregroundStyle(.secondary) }
            }
            if invalid { Text(L("Check this parameter value.")).font(.caption).foregroundStyle(.red) }
        }
    }
}

struct AutomationParameterValueEditor: View {
    let field: CommandParameterDefinition
    @Binding var text: String
    var beginPathChoice: () -> UUID?
    var finishPathChoice: (UUID, String?) -> Void
    @State private var pathPicker = false
    @State private var pathChoiceID: UUID?
    var body: some View {
        Group {
            switch field.kind {
            case .text:
                TextEditor(text: $text).font(.body).frame(minHeight: 72, maxHeight: 120).modifier(KDReadingSurface()).accessibilityLabel(field.label)
            case .integer(let minimum, let maximum):
                TextField(L("Whole number"), text: $text).accessibilityLabel(field.label)
                if minimum != nil || maximum != nil {
                    Text(L("Whole number range") + ": " + [minimum.map { "≥ " + String($0) }, maximum.map { "≤ " + String($0) }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .boolean:
                Toggle(L("Enabled"), isOn: Binding(get: { text == "true" }, set: { text = $0 ? "true" : "false" })).accessibilityLabel(field.label + ": " + L("Enabled"))
            case .choice(let choices):
                Picker(field.label, selection: Binding(get: { Data(text.utf8) }, set: { value in
                    if let choice = choices.first(where: { Data($0.utf8) == value }) { text = choice }
                })) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                        Text((choice.isEmpty ? L("Empty value") : choice) + (choices.filter { $0 == choice }.count > 1 ? " (" + String(index + 1) + ")" : "")).tag(Data(choice.utf8))
                    }
                }
            case .filePath, .directoryPath:
                HStack {
                    TextField(L("Absolute path"), text: $text).accessibilityLabel(field.label)
                    Button(L("Choose…")) {
                        if let id = beginPathChoice() { pathChoiceID = id; pathPicker = true }
                    }.accessibilityLabel(L("Choose…") + " " + field.label)
                }
            }
        }.fileImporter(isPresented: $pathPicker, allowedContentTypes: field.kind == .directoryPath ? [.folder] : [.item], allowsMultipleSelection: false) { result in
            guard let id = pathChoiceID else { return }; pathChoiceID = nil
            finishPathChoice(id, (try? result.get())?.first?.path)
        }
    }
}

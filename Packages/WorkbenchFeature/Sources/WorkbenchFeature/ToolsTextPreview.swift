import SwiftUI
import CommandCore
import KeyDockUI

/// Text/OCR与MCP读取共用原有单槽输入；此视图不复制正文或来源。
struct ToolsTextPreview: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    var body: some View {
        Section(L("Loaded text")) {
            if !session.toolsSourceName.isEmpty {
                Text(session.toolsSourceName).font(.caption).foregroundStyle(.secondary)
            }
            if store.isRemovedMCPSource(session.toolsInput.provenance) {
                Text(L("This MCP source was removed. The imported text is kept as a snapshot.")).font(.caption).foregroundStyle(.secondary)
            }
            if session.toolsText.isEmpty {
                Text(L("Add text here or choose content to review before using an AI action.")).font(.caption).foregroundStyle(.secondary)
            }
            TextEditor(text: Binding(get: { session.toolsText }, set: { store.editToolsInput($0, session: session) }))
                .font(.body).frame(minHeight: 140, maxHeight: 300).modifier(KDReadingSurface())
                .accessibilityLabel(L("Imported text")).disabled(store.isClearingHistory)
            HStack {
                Button(L("Trim text")) {
                    store.performUserInputAction {
                        if let id = store.runTextCapability(BuiltinTextCapabilities.trimV1, input: session.toolsText) { session.navigate(.tasks(id), store: store) }
                    }
                }.disabled(store.isClearingHistory || !store.canCommitCurrentInput || !store.isContributionEnabled(BuiltinContributionID.text))
                Menu {
                    ForEach(store.configuration.aiActions) { action in
                        Button(action.displayName) {
                            guard let draft = store.createToolsDraft(actionID: action.id, session: session) else { return }
                            session.navigate(.ai(draft.id), store: store)
                        }
                    }
                } label: { Label(L("Use with AI"), systemImage: "sparkles") }
                    .disabled(session.toolsText.isEmpty || store.configuration.aiActions.isEmpty || store.isClearingHistory)
                Spacer(minLength: 8)
                Button(L("Clear input")) { store.clearToolsInput(session) }
            }
            Text(L("Remove leading and trailing whitespace. The result opens in Tasks; the original input is kept.")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

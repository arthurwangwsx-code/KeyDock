import SwiftUI
import UniformTypeIdentifiers
import CommandCore
import MacAdapters
import KeyDockUI

struct ToolsWorkspaceView: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    @State private var chooseFile = false
    var body: some View {
        Group {
            if let tool = session.selectedTool {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Button { session.selectedTool = nil } label: { Label(L("All tools"), systemImage: "chevron.left") }
                        Divider().frame(height: 18)
                        Label(tool.title, systemImage: tool.symbol).font(.headline)
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 20).padding(.vertical, 12)
                    Divider()
                    Form { detail(tool) }.formStyle(.grouped)
                }
            } else { directory }
        }
        .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.text, .pdf, .image]) { result in
            if case .success(let url) = result { store.importDocument(url, session: session) }
        }
    }
    private var directory: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Tools")).font(.title2.weight(.semibold))
                Text(L("Choose a tool. Your inputs and drafts stay here when you return.")).font(.callout).foregroundStyle(.secondary)
                TextField(L("Find a tool"), text: Binding(get: { session.toolQuery }, set: session.editToolQuery))
                    .textFieldStyle(.roundedBorder)
            }
            if session.matchingTools.isEmpty {
                KDEmptyState(symbol: "magnifyingglass", title: L("No matching tools"), detail: L("Try another tool name or clear the search."))
                Button(L("Clear search")) { session.editToolQuery("") }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                        ForEach(session.matchingTools) { tool in
                            Button { session.selectedTool = tool } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label(tool.title, systemImage: tool.symbol).font(.headline)
                                    Text(tool.summary).font(.callout).foregroundStyle(.secondary)
                                    if !isEnabled(tool) { Label(L("Turned off in Settings"), systemImage: "pause.circle").font(.caption).foregroundStyle(.secondary) }
                                }
                                .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading).padding(16)
                                .modifier(KDReadingSurface())
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(tool.title + ". " + tool.summary)
                                .accessibilityValue(isEnabled(tool) ? "" : L("Turned off in Settings"))
                        }
                    }.padding(.bottom, 8)
                }
            }
            Spacer(minLength: 0)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private func isEnabled(_ tool: WorkspaceTool) -> Bool {
        switch tool {
        case .calculator, .conversion: store.isContributionEnabled(BuiltinContributionID.calculator)
        case .files: store.isContributionEnabled(BuiltinContributionID.files)
        default: true
        }
    }
    @ViewBuilder private func detail(_ tool: WorkspaceTool) -> some View {
        switch tool {
        case .calculator:
            Section(L("Calculator")) {
                if !store.isContributionEnabled(BuiltinContributionID.calculator) { BuiltinToolDisabledContent(store:store) }
                HStack {
                    TextField(L("Arithmetic expression"),text:$session.calculatorInput).onSubmit(calculate)
                    Button(L("Calculate"),action:calculate)
                }.disabled(!store.isContributionEnabled(BuiltinContributionID.calculator))
                if !session.calculatorResult.isEmpty { Text(session.calculatorResult).font(.title2.monospaced()).textSelection(.enabled) }
                Text(L("Arithmetic only: +, −, ×, / and parentheses. No scripts or functions are executed.")).font(.caption).foregroundStyle(.secondary)
            }
        case .conversion:
            Section(L("Unit conversion")) {
                if !store.isContributionEnabled(BuiltinContributionID.calculator) { BuiltinToolDisabledContent(store:store) }
                HStack { TextField(L("Example: 10 km to mi"),text:$session.unitInput).onSubmit(convert); Button(L("Convert"),action:convert) }.disabled(!store.isContributionEnabled(BuiltinContributionID.calculator))
                if !session.unitResult.isEmpty { Text(session.unitResult).font(.title2.monospaced()).textSelection(.enabled) }
                Text(L("Length, mass, absolute temperature and data bytes. MB and MiB use different scales. Approximate results.")).font(.caption).foregroundStyle(.secondary)
            }
        case .text:
            Section(L("Text and OCR")) {
                ViewThatFits(in: .horizontal) {
                    HStack { importActions }
                    VStack(alignment: .leading) { importActions }
                }
                DisclosureGroup(L("Import limits and storage")) {
                    Text(L("OCR runs locally. Files are limited to 16 MiB, images to 20 million pixels and PDFs to 30 pages. Text is limited to 128 KiB. Nothing is sent to AI until you choose an action.")).font(.caption).foregroundStyle(.secondary)
                    Text(L("One text input is kept in this session. A new import replaces it. Clear input removes its text and source; existing AI drafts and task results are kept in history.")).font(.caption).foregroundStyle(.secondary)
                }
            }
            ToolsTextPreview(store: store, session: session)
        case .snippets:
            snippets
        case .urls:
            URLActionsPanel(store: store, session: session)
        case .collections:
            CollectionPanel(store: store, session: session) { session.prepareToolRemoval(.collection($0), in: store) }
        case .files:
            FileSearchPanel(store: store, search: session.files)
        case .mcp:
            MCPContentPanel(store: store, session: session)
            ToolsTextPreview(store: store, session: session)
        }
    }
    @ViewBuilder private var importActions: some View {
        Button(L("Choose text, PDF or image")) { chooseFile = true }.disabled(store.isClearingHistory)
        Button(L("Capture a region")) { store.captureRegion(session: session) }.disabled(!store.allowContextCapture || store.isClearingHistory)
        Button(L("Screen Recording settings")) { DocumentContextService.openScreenRecordingSettings() }.disabled(!store.allowContextCapture)
    }
    private var snippets: some View {
            Section(L("Snippets")) {
                ForEach(store.configuration.snippets) { snippet in
                    HStack {
                        Text(snippet.name).lineLimit(1); Spacer()
                        Button(L("Copy")) { store.copySnippet(snippet.id) }.accessibilityLabel(L("Copy snippet") + " · " + snippet.name)
                        Button(L("Edit")) { session.editSnippet(snippet) }.accessibilityLabel(L("Edit snippet") + " · " + snippet.name)
                        Button(L("Remove"),role:.destructive) { session.prepareToolRemoval(.snippet(snippet.id), in: store) }.accessibilityLabel(L("Remove snippet") + " · " + snippet.name)
                    }
                }
                Text(session.snippetDraft.editingID == nil ? L("New snippet") : L("Editing snippet")).font(.headline)
                TextField(L("Snippet name"),text:$session.snippetDraft.name)
                TextEditor(text:$session.snippetDraft.text).frame(minHeight:80,maxHeight:160).modifier(KDReadingSurface()).accessibilityLabel(L("Snippet text"))
                HStack {
                    Button(L("Save snippet")) { session.saveSnippet(in: store) }
                    Button(L("New snippet")) { session.newSnippet() }
                }
                Text(L("Snippets are copied only when you choose them. KeyDock does not listen to your typing or expand hidden templates.")).font(.caption).foregroundStyle(.secondary)
            }
    }
    private func convert() {
        do { session.unitResult = try store.calculate(.conversion(session.unitInput)) }
        catch { session.unitResult = L("Invalid conversion. Use a supported unit and the format: 10 km to mi.") }
    }
    private func calculate() {
        do { session.calculatorResult = try store.calculate(.expression(session.calculatorInput)) }
        catch { session.calculatorResult = L("Invalid or unsupported expression") }
    }
}

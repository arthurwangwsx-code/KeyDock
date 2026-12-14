import SwiftUI
import AutomationCore
import KeyDockUI

struct WorkflowWorkspaceView: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("Workflows")).font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if session.workflowWorkspaceMode != .schedules {
                        let state = session.workflowSaveState(in: store)
                        Label(state.title, systemImage: state.symbol).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if session.workflowWorkspaceMode != .schedules {
                    Picker(L("Workflow"), selection: Binding(get: { session.workflowDraft.id }, set: { id in
                        if let value = store.configuration.workflows.first(where: { $0.id == id }) { session.editWorkflow(value, in: store) }
                    })) {
                        if !store.configuration.workflows.contains(where: { $0.id == session.workflowDraft.id }) { Text(L("Unsaved workflow")).tag(session.workflowDraft.id) }
                        ForEach(store.configuration.workflows) { Text($0.name).tag($0.id) }
                    }.disabled(session.hasPendingOrDismissingModal)
                }
                Picker(L("Workflow workspace mode"), selection: Binding(get: { session.workflowWorkspaceMode }, set: { mode in
                    store.performUserInputAction { session.selectWorkflowWorkspaceMode(mode) }
                })) {
                    ForEach(WorkflowWorkspaceMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).disabled(session.hasPendingOrDismissingModal)
            }.padding(16)
            Divider()
            switch session.workflowWorkspaceMode {
            case .run:
                Form {
                    Section(L("Workflow input")) {
                        TextEditor(text: $session.workflowInput).font(.body).frame(minHeight: 100, maxHeight: 180)
                            .modifier(KDReadingSurface()).accessibilityLabel(L("Workflow input"))
                    }
                    AutomationWorkspaceParameterSection(store: store, session: session, workspace: .workflow)
                    WorkflowRunPreviewView(store: store, session: session)
                    AutomationLastRunView(store: store, runID: session.latestWorkflowWorkspaceRunID)
                }.formStyle(.grouped)
                Divider()
                HStack {
                    Text(L("Review the current draft before running.")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Run workflow")) { store.performUserInputAction { session.runWorkflowWorkspace(in: store) } }
                        .buttonStyle(.borderedProminent).disabled(!session.canRunWorkflowWorkspace(in: store))
                }.padding(16)
            case .edit:
                Form {
                    Section(L("Workflow")) {
                        TextField(L("Name"), text: $session.workflowDraft.name)
                        HStack {
                            Button(L("New workflow")) { session.newWorkflow() }
                            Button(L("Save workflow")) { session.saveWorkflow(in: store) }
                            if store.configuration.workflows.contains(where: { $0.id == session.workflowDraft.id }) {
                                Button(L("Remove"), role: .destructive) { session.prepareSourceRemoval(.workflow(session.workflowDraft.id), in: store) }.disabled(!session.canPresentSourceRemoval)
                            }
                        }
                        Text(L("Steps use a frozen snapshot of saved commands and AI actions. Parameterized commands use explicit value sources. Fixed commands accept step input only through a whole {{input}} argument outside shell mode.")).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach($session.workflowDraft.steps) { $step in
                        Section {
                            let position = (session.workflowDraft.steps.firstIndex(where: { $0.id == step.id }) ?? 0) + 1
                            HStack {
                                Text(L("Step") + " \(position)").font(.headline).accessibilityAddTraits(.isHeader)
                                Spacer()
                                Button { move(step.id, by: -1) } label: { Image(systemName: "arrow.up") }
                                    .accessibilityLabel(L("Move step up") + " · " + L("Step") + " \(position)").disabled(position == 1)
                                Button { move(step.id, by: 1) } label: { Image(systemName: "arrow.down") }
                                    .accessibilityLabel(L("Move step down") + " · " + L("Step") + " \(position)").disabled(position == session.workflowDraft.steps.count)
                                Button(L("Remove"), role: .destructive) { session.workflowDraft.steps.removeAll { $0.id == step.id } }
                                    .accessibilityLabel(L("Remove") + " · " + L("Step") + " \(position)")
                            }
                            WorkflowStepEditor(step: $step, store: store, session: session, position: position)
                        }
                    }
                    Section {
                        Button(L("Add step")) { if session.workflowDraft.steps.count < 20 { session.workflowDraft.steps.append(.init(operation: .transform(.trim), input: .previousOutput)) } }
                            .disabled(session.workflowDraft.steps.count >= 20)
                    }
                }.formStyle(.grouped)
            case .schedules:
                Form { SchedulePanel(store: store, workspace: session, editor: session.scheduleEditor) }.formStyle(.grouped)
            }
        }.onAppear {
            if !session.workflowLoaded { if let value = store.configuration.workflows.first { session.editWorkflow(value, in: store) }; session.workflowLoaded = true }
        }
    }
    private func move(_ id: UUID, by offset: Int) {
        guard let index = session.workflowDraft.steps.firstIndex(where: { $0.id == id }), session.workflowDraft.steps.indices.contains(index + offset) else { return }
        session.workflowDraft.steps.swapAt(index, index + offset)
    }
}

private struct WorkflowStepEditor: View {
    @Binding var step: WorkflowStep
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    let position: Int
    var body: some View {
        Picker(L("Action"),selection:Binding(get:{operationKey},set:{setOperation($0)})) {
            Text(L("Trim text")).tag("transform:trim")
            Text(L("Uppercase")).tag("transform:uppercase")
            Text(L("Lowercase")).tag("transform:lowercase")
            Text(L("Ask for input")).tag("manual")
            ForEach(store.configuration.savedCommands.filter{!$0.interactive}) { item in Text(item.name).tag("command:"+item.id.uuidString) }
            ForEach(store.configuration.aiActions) { item in Text(item.displayName).tag("ai:"+item.id.uuidString) }
        }.accessibilityLabel(L("Action") + " · " + L("Step") + " \(position)")
        Picker(L("Input source"),selection:Binding(get:{inputKey},set:{setInput($0)})) {
            Text(L("Workflow input")).tag("input"); Text(L("Previous output")).tag("previous"); Text(L("Fixed text")).tag("literal")
        }.accessibilityLabel(L("Input source") + " · " + L("Step") + " \(position)")
        if case .literal(let text) = step.input { TextField(L("Fixed text"),text:Binding(get:{ if case .literal(let current) = step.input { current } else { text } },set:{step.input = .literal($0)})).accessibilityLabel(L("Fixed text") + " · " + L("Step") + " \(position)") }
        WorkflowCommandParameterBindingEditor(store: store, session: session, stepID: step.id)
    }
    private var operationKey: String {
        switch step.operation { case .savedCommand(let id): "command:"+id.uuidString; case .aiAction(let id): "ai:"+id.uuidString; case .manualInput: "manual"; case .transform(let value): "transform:"+value.rawValue }
    }
    private var inputKey: String { switch step.input { case .workflowInput: "input"; case .previousOutput:"previous"; case .literal:"literal" } }
    private func setInput(_ key: String) { switch key { case "previous": step.input = .previousOutput; case "literal": step.input = .literal(""); default: step.input = .workflowInput } }
    private func setOperation(_ key: String) {
        guard key != operationKey, !session.hasPendingOrDismissingModal else { return }
        step.commandParameters = nil
        if key == "manual" { step.operation = .manualInput }
        else if key.hasPrefix("command:"),let id = UUID(uuidString:String(key.dropFirst(8))) {
            step.operation = .savedCommand(id)
            if store.configuration.savedCommands.first(where: { $0.id == id })?.parameterForm != nil { step.commandParameters = [:] }
        }
        else if key.hasPrefix("ai:"),let id = UUID(uuidString:String(key.dropFirst(3))) { step.operation = .aiAction(id) }
        else if key.hasPrefix("transform:"),let value = WorkflowTextTransform(rawValue:String(key.dropFirst(10))) { step.operation = .transform(value) }
    }
}

struct WorkflowInputView: View {
    @ObservedObject var store: WorkbenchModel
    let request: PendingWorkflowInput
    @State private var text = ""
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text(L("Workflow needs input")).font(.headline)
            TextEditor(text:$text).frame(minHeight:80,maxHeight:160).modifier(KDReadingSurface()).accessibilityLabel(L("Workflow input"))
            HStack {
                Button(L("Cancel")) { store.cancelTask(request.runID) }
                Button(L("Continue")) { store.resolveWorkflowInput(request.id,value:text) }.buttonStyle(.borderedProminent)
            }
        }.onAppear { text = request.initialValue }
    }
}

import SwiftUI
import AgentCore
import KeyDockUI
import AICore

struct AgentWorkspaceView: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    @State private var profileToRemove: AgentProfileRemovalReview?
    private var hasMatchingCostRate: Bool {
        guard session.agentProfile.estimatedCostLimit != nil else { return true }
        guard let settings = try? store.resolveAISettings(scene: .agent, override: session.agentProfile.modelOptions ?? .init(),
            legacyModelOverride: session.agentProfile.modelOptions == nil ? session.agentProfile.modelOverride : "", requiresTools: true) else { return false }
        return (try? store.freezeAgentRunContract(session.agentProfile, settings: settings)) != nil
    }
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("Agent workspace")).font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    let state = session.agentProfileSaveState(in: store)
                    Label(state.title, systemImage: state.symbol).font(.caption).foregroundStyle(.secondary)
                }
                Picker(L("Agent profile"), selection: Binding(get: { session.agentProfile.id }, set: { id in
                    if let profile = store.configuration.agents.first(where: { $0.id == id }) { session.editAgentProfile(profile, in: store) }
                })) {
                    if !store.configuration.agents.contains(where: { $0.id == session.agentProfile.id }) { Text(L("Unsaved profile")).tag(session.agentProfile.id) }
                    ForEach(store.configuration.agents) { Text($0.name).tag($0.id) }
                }.disabled(session.hasPendingOrDismissingModal)
                Picker(L("Agent workspace mode"), selection: Binding(get: { session.agentWorkspaceMode }, set: { mode in
                    store.performUserInputAction { session.selectAgentWorkspaceMode(mode) }
                })) {
                    ForEach(AgentWorkspaceMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).disabled(session.hasPendingOrDismissingModal)
            }.padding(16)
            Divider()
            if session.agentWorkspaceMode == .run {
                Form {
                    Section(L("Your task")) {
                        TextEditor(text: $session.agentInput).font(.body).frame(minHeight: 120, maxHeight: 180)
                            .modifier(KDReadingSurface()).accessibilityLabel(L("Agent task input"))
                    }
                    AutomationWorkspaceParameterSection(store: store, session: session, workspace: .agent)
                    AgentRunPreviewView(store: store, session: session)
                    AutomationLastRunView(store: store, runID: session.latestAgentWorkspaceRunID)
                }.formStyle(.grouped)
                Divider()
                HStack {
                    Text(L("Review the current draft before running.")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Run agent")) { store.performUserInputAction { session.runAgentWorkspace(in: store) } }
                        .buttonStyle(.borderedProminent).disabled(!session.canRunAgentWorkspace(in: store))
                }.padding(16)
            } else {
                Form {
                    Section(L("Agent profile")) {
                        TextField(L("Name"), text: $session.agentProfile.name)
                        HStack {
                            Button(L("New profile")) { session.newAgentProfile() }
                            Button(L("Save profile")) { session.saveAgentProfile(in: store) }.disabled(!session.hasValidAgentTokenThresholdDraft || !session.hasValidAgentCostThresholdDraft)
                            if let saved = store.configuration.agents.first(where: { $0.id == session.agentProfile.id }) {
                                Button(L("Remove"), role: .destructive) {
                                    guard let origin = store.agentProfileOrigin(for: saved) else { return }
                                    profileToRemove = .init(profile: saved, origin: origin); session.agentRemovalReviewActive = true
                                }
                            }
                        }
                        if session.agentProfileSaveState(in: store) == .sourceChanged || session.agentProfile.version <= 0 || session.agentProfile.version == Int.max {
                            KDInlineNotice(L("The saved source changed or its version cannot be updated. Your draft is kept. Select a current profile or copy this draft to a new profile."))
                            if session.agentProfileSaveState(in: store) == .sourceChanged,
                               let current = store.configuration.agents.first(where: { $0.id == session.agentProfile.id }) {
                                Button(L("Replace draft with current saved profile")) { session.editAgentProfile(current, in: store) }
                            }
                            Button(L("Copy draft to new profile")) { session.copyAgentDraftToNewProfile() }
                        }
                        TextEditor(text: $session.agentProfile.instructions).font(.body).frame(minHeight: 90)
                            .modifier(KDReadingSurface()).accessibilityLabel(L("Agent instructions"))
                        DisclosureGroup(L("Model and reasoning overrides")) {
                            AIModelSettingsFields(options: Binding(get: { session.agentProfile.modelOptions ?? .init(model: session.agentProfile.modelOverride) }, set: { session.agentProfile.modelOptions = $0; session.agentProfile.modelOverride = "" }),
                                endpoint: store.configuration.endpoint, globalModel: store.configuration.model, settings: store.configuration.aiModelSettings,
                                scene: .agent, localHTTP: store.configuration.localHTTP, language: store.configuration.language, requiresTools: true,
                                inventoryModels: store.savedServiceModels)
                        }
                    }
                    DisclosureGroup(L("Tools and budgets")) {
                        Label(L("Current time · read only"),systemImage:"clock")
                        AgentBuiltinToolFields(store: store, profile: $session.agentProfile)
                        ForEach(store.configuration.savedCommands) { command in
                            Toggle(command.name,isOn:Binding(get:{session.agentProfile.allowedCommandIDs.contains(command.id)},set:{ if $0 { session.agentProfile.allowedCommandIDs.insert(command.id) } else { session.agentProfile.allowedCommandIDs.remove(command.id) } })).disabled(command.interactive && !session.agentProfile.allowedCommandIDs.contains(command.id))
                        }
                        ForEach(session.agentProfile.allowedCommandIDs.filter { id in !store.configuration.savedCommands.contains(where: { $0.id == id }) }.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                            HStack {
                                Text(L("Unavailable saved command") + ": " + id.uuidString).font(.caption)
                                Spacer()
                                Button(L("Remove unavailable tool")) { session.agentProfile.allowedCommandIDs.remove(id) }
                            }
                        }
                        ForEach(store.configuration.mcpServers) { source in
                            Toggle(source.name,isOn:Binding(get:{session.agentProfile.allowedMCPServerIDs.contains(source.id)},set:{ enabled in
                                if enabled { session.agentProfile.allowedMCPServerIDs.insert(source.id) }
                                else {
                                    session.agentProfile.allowedMCPServerIDs.remove(source.id)
                                    let prefix = "mcp_"+String(source.id.uuidString.replacingOccurrences(of:"-",with:"").lowercased().prefix(12))+"_"
                                    session.agentProfile.allowedMCPToolNames = session.agentProfile.allowedMCPToolNames.filter{!$0.hasPrefix(prefix)}
                                }
                            })).disabled(!source.enabled && !session.agentProfile.allowedMCPServerIDs.contains(source.id))
                            if session.agentProfile.allowedMCPServerIDs.contains(source.id), let catalog = store.mcpCatalogs[source.id] {
                                ForEach(catalog.tools) { tool in
                                    Toggle(tool.originalName,isOn:Binding(get:{session.agentProfile.allowedMCPToolNames.contains(tool.definition.name)},set:{if $0 {session.agentProfile.allowedMCPToolNames.insert(tool.definition.name)} else {session.agentProfile.allowedMCPToolNames.remove(tool.definition.name)}})).padding(.leading,16)
                                }
                            }
                        }
                        ForEach(session.agentProfile.allowedMCPServerIDs.filter { id in !store.configuration.mcpServers.contains(where: { $0.id == id }) }.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                            HStack {
                                Text(L("Unavailable MCP source") + ": " + id.uuidString).font(.caption)
                                Spacer()
                                Button(L("Remove unavailable source")) {
                                    session.agentProfile.allowedMCPServerIDs.remove(id)
                                    session.agentProfile.allowedMCPToolNames = session.agentProfile.allowedMCPToolNames.filter { !MCPToolReference.references($0, sourceID: id) }
                                }
                            }
                        }
                        let visibleTools = Set(store.mcpCatalogs.filter { session.agentProfile.allowedMCPServerIDs.contains($0.key) }.values.flatMap { $0.tools.map(\.definition.name) })
                        ForEach(session.agentProfile.allowedMCPToolNames.subtracting(visibleTools).sorted(), id: \.self) { name in
                            HStack {
                                Text(L("Saved MCP tool") + ": " + name).font(.caption).textSelection(.enabled)
                                Spacer()
                                Button(L("Remove saved tool")) { session.agentProfile.allowedMCPToolNames.remove(name) }
                            }
                        }
                        Button(L("Manage MCP servers")) { store.onOpenSettings?(.mcp) }
                        Stepper(L("Tool calls")+": \(session.agentProfile.maxToolCalls)",value:$session.agentProfile.maxToolCalls,in:0...20)
                        Stepper(L("Model turns")+": \(session.agentProfile.maxTurns)",value:$session.agentProfile.maxTurns,in:1...16)
                        Stepper(L("Time budget (seconds)")+": \(session.agentProfile.timeoutSeconds)",value:$session.agentProfile.timeoutSeconds,in:15...300,step:15)
                        Toggle(L("Stop at a reported token threshold"), isOn: Binding(get: { session.agentProfile.maxRunTokens != nil }, set: session.setAgentTokenThresholdEnabled))
                        if session.agentProfile.maxRunTokens != nil {
                            TextField(L("Reported token threshold"), text: Binding(get: { session.agentRunTokenText }, set: session.setAgentTokenThresholdText))
                            if !session.hasValidAgentTokenThresholdDraft { KDInlineNotice(L("Enter a whole number from 1 to 1000000000.")) }
                            Text(L("Counts include reported input and output tokens. Missing or conflicting usage pauses the run. A request can exceed this threshold before its usage is returned; this is not a billing hard limit.")).font(.caption).foregroundStyle(.secondary)
                        }
                        Toggle(L("Stop at an estimated cost threshold"), isOn: Binding(get: { session.agentProfile.estimatedCostLimit != nil }, set: session.setAgentCostThresholdEnabled))
                        if session.agentProfile.estimatedCostLimit != nil {
                            TextField(L("Currency code"), text: Binding(get: { session.agentCostCurrencyText }, set: session.setAgentCostCurrencyText))
                            TextField(L("Estimated cost threshold"), text: Binding(get: { session.agentCostAmountText }, set: session.setAgentCostAmountText))
                            if !session.hasValidAgentCostThresholdDraft {
                                KDInlineNotice(L("Enter a three-letter uppercase currency and a positive decimal amount."))
                            } else if !hasMatchingCostRate {
                                KDInlineNotice(L("Configure one matching rate and currency for this service and model before running the cost-limited Agent."))
                            }
                            Text(L("Uses your saved rate for this exact service and model, frozen for the run. Unknown cost pauses further work. A request can exceed the threshold before usage is returned; this is an estimate, not a billing hard limit."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(L("Budgets are frozen when a run starts. Profile edits affect new runs; pause the current run to stop it.")).font(.caption).foregroundStyle(.secondary)
                        Text(L("Tool scope is frozen when a run starts. Every command call needs approval; its output is sent to the selected model. Cancelling does not undo effects already completed.")).font(.caption).foregroundStyle(.secondary)
                    }
                }.formStyle(.grouped)
            }
        }.confirmationDialog(L("Remove this Agent profile? Running tasks keep their original snapshot."),
            isPresented: Binding(get: { profileToRemove != nil }, set: { if !$0 { profileToRemove = nil; session.agentRemovalReviewActive = false } }),
            presenting: profileToRemove) { reviewed in
                Button(L("Remove"), role: .destructive) {
                    // 确认消失前保持原草稿；删除成功后也不自动覆盖尚未保存的正文。
                    store.removeAgentProfile(reviewed)
                }
            } message: { reviewed in
                Text(reviewed.profile.name)
            }
            .onAppear {
                session.loadInitialAgentProfile(in: store)
            }.onDisappear { session.agentRemovalReviewActive = false }
    }
}

struct AgentApprovalView: View {
    @ObservedObject var store: WorkbenchModel
    let runID: UUID
    var body: some View {
        ForEach(store.pendingApprovals.filter {$0.runID == runID}) { approval in
            VStack(alignment:.leading,spacing:10) {
                Label(L("Approve this tool call?"),systemImage:"hand.raised")
                Text(approval.displayTitle).font(.headline).lineLimit(2).textSelection(.enabled)
                if approval.displayTitle != approval.toolName {
                    Text(L("Tool identifier") + ": " + approval.toolName).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                ReadOnlyTextPreview(text: approval.summary, transparent: true, accessibilityLabel: L("Tool arguments"), monospaced: true, pointSize: 12)
                    .frame(height: 140)
                Text(L("This tool may change your computer. Review its full arguments. Output may be sent to AI by this run.")).font(.caption).foregroundStyle(.secondary)
                if approval.runContractFingerprint != nil {
                    Text(L("Frozen run token threshold") + ": " + (approval.maxRunTokens.map(String.init) ?? L("Off"))).font(.caption)
                    if let limit = approval.estimatedCostLimit {
                        Text(L("Frozen estimated cost threshold") + ": " + limit.currency + " " + limit.maximumAmount).font(.caption).monospacedDigit()
                    }
                    Text(L("Profile edits affect new runs. Pause this run before changing its execution budget.")).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button(L("Deny")) { store.resolveApproval(approval.id,approved:false) }
                    Button(L("Approve once")) { store.resolveApproval(approval.id,approved:true) }.buttonStyle(.borderedProminent)
                }
            }.padding(16).modifier(KDReadingSurface())
        }
    }
}

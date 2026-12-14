import SwiftUI
import Foundation
import AICore
import KeyDockUI

struct AutomationModelPreview: View {
    let settings: FrozenAIExecutionSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L("Effective model") + ": " + settings.configuration.model).font(.callout.weight(.medium))
            Text(automationServiceLabel(settings.configuration)).font(.caption).foregroundStyle(.secondary)
            Text((settings.configuration.requestProtocol == .responses ? "Responses" : "Chat Completions") + " · " +
                 (settings.configuration.reasoningEffort.flatMap { AIReasoningSelection(rawValue: $0)?.title } ?? L("Model default")))
                .font(.caption).foregroundStyle(.secondary)
            Text(L("Output token limit") + ": " + String(settings.configuration.maxOutputTokens)).font(.caption).foregroundStyle(.secondary)
        }.textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

struct AutomationLastRunView: View {
    @ObservedObject var store: WorkbenchModel
    let runID: UUID?
    var body: some View {
        if let runID, let task = store.tasks.first(where: { $0.id == runID }) {
            Section(L("Last accepted run")) {
                Text(task.displayTitle).font(.headline)
                Text(task.state).font(.caption).foregroundStyle(.secondary)
                if let model = task.modelName { Text(L("Run model") + ": " + model).font(.caption).textSelection(.enabled) }
                Button(L("View task and approvals")) { store.onOpenWorkspace?(.tasks(runID)) }
            }
        }
    }
}

struct AgentRunPreviewView: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    var body: some View {
        Section(L("Next run · current draft")) {
            Text(session.agentProfile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L("Unsaved profile") : session.agentProfile.name).font(.headline).textSelection(.enabled)
            Text(L("Runs the current draft, including unsaved changes. Starting a run freezes its configuration; later edits affect new runs.")).font(.caption).foregroundStyle(.secondary)
            switch session.agentRunReadiness(in: store) {
            case .ready(let preview):
                AutomationModelPreview(settings: preview.settings)
                DisclosureGroup(L("Selected tool scope")) {
                    Label(L("Current time · read only"), systemImage: "clock")
                    ForEach(Array(preview.builtinToolNames.enumerated()), id: \.offset) { _, name in
                        Label(L(name), systemImage: "textformat")
                    }
                    ForEach(Array(preview.commandNames.enumerated()), id: \.offset) { _, name in Text(name) }
                    ForEach(Array(preview.sourceNames.enumerated()), id: \.offset) { _, name in Text(name) }
                    Text(L("Saved MCP tool references") + ": " + String(preview.mcpToolReferences.count))
                    ForEach(preview.mcpToolReferences, id: \.self) { reference in Text(reference).font(.caption.monospaced()).textSelection(.enabled) }
                    Text(L("MCP tools are rediscovered and checked at run time. This preview does not connect to a source or verify credentials.")).font(.caption).foregroundStyle(.secondary)
                }
                Text(L("Tool calls") + ": \(session.agentProfile.maxToolCalls) · " + L("Model turns") + ": \(session.agentProfile.maxTurns) · \(session.agentProfile.timeoutSeconds)s").font(.caption)
                Text(L("Reported token threshold") + ": " + (preview.contract.maxRunTokens.map(String.init) ?? L("Off"))).font(.caption)
                if let cost = preview.contract.estimatedCostLimit { Text(L("Estimated cost threshold") + ": " + cost.currency + " " + cost.maximumAmount).font(.caption) }
                Text(L("Thresholds can be exceeded before a request returns usage. They are not provider billing hard limits.")).font(.caption).foregroundStyle(.secondary)
                Text(L("Tool scope is frozen when a run starts. Every command call needs approval; its output is sent to the selected model. Cancelling does not undo effects already completed.")).font(.caption).foregroundStyle(.secondary)
            case .blocked(let issue):
                KDInlineNotice(issue.message)
                if !issue.isParameterInput { Button(L("Configure profile")) { session.selectAgentWorkspaceMode(.configure) } }
                if issue.opensAISettings { Button(L("Open AI settings")) { store.onOpenSettings?(.aiService) } }
            }
            if session.agentInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { KDInlineNotice(L("Add the task you want the agent to perform.")) }
            if !session.hasValidAgentTokenThresholdDraft { KDInlineNotice(L("Enter a whole number from 1 to 1000000000.")) }
            if !session.hasValidAgentCostThresholdDraft { KDInlineNotice(L("Enter a three-letter uppercase currency and a positive decimal amount.")) }
            if session.agentInput.utf8.count > TaskTextLimits.inputBytes { KDInlineNotice(L("Input is too long. Split it into smaller parts; nothing was sent.")) }
        }
    }
}

struct WorkflowRunPreviewView: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var session: WorkspaceSession
    var body: some View {
        Section(L("Next run · current draft")) {
            Text(session.workflowDraft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L("Unsaved workflow") : session.workflowDraft.name).font(.headline).textSelection(.enabled)
            Text(L("Runs the current draft, including unsaved changes. Starting a run freezes its configuration; later edits affect new runs.")).font(.caption).foregroundStyle(.secondary)
            switch session.workflowRunReadiness(in: store) {
            case .ready(let preview):
                Text(L("Steps") + ": \(preview.steps.count) · " + L("Time budget (seconds)") + ": \(Int(preview.plan.limits.wallTimeout))").font(.caption)
                Text(L("Input byte limit") + ": \(preview.plan.limits.maxInputBytes) · " + L("Total output byte limit") + ": \(preview.plan.limits.maxOutputBytes)").font(.caption)
                DisclosureGroup(L("Review ordered steps")) {
                    ForEach(preview.steps) { step in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(step.position). " + step.title).font(.headline).accessibilityAddTraits(.isHeader)
                            AutomationBoundedPreviewText(text: step.input, label: L("Step") + " \(step.position) · " + L("Input source"))
                            if let settings = step.settings { AutomationModelPreview(settings: settings) }
                            if let command = step.command {
                                Text(L("Saved command definition · arguments are resolved at run time")).font(.caption).foregroundStyle(.secondary)
                                AutomationBoundedPreviewText(text: command, label: L("Step") + " \(step.position) · " + L("Saved command"))
                            }
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text(L("Approvals, manual input, progress and results appear in Tasks. This preview does not verify credentials or contact a service.")).font(.caption).foregroundStyle(.secondary)
            case .blocked(let issue):
                KDInlineNotice(issue.message)
                if !issue.isParameterInput { Button(L("Edit workflow")) { session.selectWorkflowWorkspaceMode(.edit) } }
                if issue.opensAISettings { Button(L("Open AI settings")) { store.onOpenSettings?(.aiService) } }
            }
            if session.workflowInput.utf8.count > TaskTextLimits.inputBytes { KDInlineNotice(L("Input is too long. Split it into smaller parts; nothing was sent.")) }
        }
    }
}

private struct AutomationBoundedPreviewText: View {
    let text: String
    let label: String
    var body: some View {
        if text.utf8.count <= 512 && text.prefix(513).filter({ $0 == "\n" }).count < 8 {
            Text(text).font(.caption).textSelection(.enabled)
        } else {
            ReadOnlyTextPreview(text: text, accessibilityLabel: label).frame(height: 120)
        }
    }
}

import Foundation
import AgentCore
import AutomationCore
import AICore

enum AgentWorkspaceMode: String, CaseIterable { case run, configure
    var title: String { self == .run ? L("Run") : L("Configure") }
}
enum WorkflowWorkspaceMode: String, CaseIterable { case run, edit, schedules
    var title: String { switch self { case .run: L("Run"); case .edit: L("Edit"); case .schedules: L("Schedules") } }
}

struct AgentWorkspacePreview {
    let settings: FrozenAIExecutionSettings
    let contract: FrozenAgentRunContract
    let commandNames: [String]
    let sourceNames: [String]
    let mcpToolReferences: [String]
}
struct WorkflowStepPreview: Identifiable {
    let id: UUID
    let position: Int
    let title: String
    let input: String
    let command: String?
    let settings: FrozenAIExecutionSettings?
}
struct WorkflowWorkspacePreview { let plan: WorkflowPlan; let steps: [WorkflowStepPreview] }

func automationServiceLabel(_ configuration: AIProviderConfiguration) -> String {
    guard var components = URLComponents(url: configuration.endpoint, resolvingAgainstBaseURL: false) else { return L("Unavailable") }
    components.user = nil; components.password = nil; components.query = nil; components.fragment = nil
    return components.string ?? L("Unavailable")
}

extension WorkbenchModel {
    /// 只解析当前草稿和本机配置；绝不调用provider、凭据reader或MCP发现。
    func agentWorkspacePreview(_ definition: AgentDefinition) throws -> AgentWorkspacePreview {
        try definition.validate()
        let commands = configuration.savedCommands.filter { definition.allowedCommandIDs.contains($0.id) }
        let sources = configuration.mcpServers.filter { definition.allowedMCPServerIDs.contains($0.id) && $0.enabled && !mcpSessionDisabled.contains($0.id) }
        guard Set(configuration.savedCommands.map(\.id)).count == configuration.savedCommands.count,
              Set(commands.map(\.id)) == definition.allowedCommandIDs, commands.allSatisfy({ $0.parameterForm == nil && !$0.interactive }),
              Set(sources.map(\.id)) == definition.allowedMCPServerIDs,
              definition.allowedMCPToolNames.allSatisfy({ name in MCPToolReference.validName(name) && definition.allowedMCPServerIDs.filter { MCPToolReference.references(name, sourceID: $0) }.count == 1 }) else { throw AgentToolError.invalidDefinition }
        if !commands.isEmpty { _ = try FrozenCommandContribution(requireCommandContribution()) }
        for command in commands { try command.validate() }
        let settings = try resolveAISettings(scene: .agent, override: definition.modelOptions ?? .init(),
            legacyModelOverride: definition.modelOptions == nil ? definition.modelOverride : "", requiresTools: true)
        return .init(settings: settings, contract: try freezeAgentRunContract(definition, settings: settings),
                     commandNames: commands.map(\.name), sourceNames: sources.map(\.name), mcpToolReferences: definition.allowedMCPToolNames.sorted())
    }
    func workflowWorkspacePreview(_ definition: WorkflowDefinition) throws -> WorkflowWorkspacePreview {
        let plan = try compileWorkflow(definition)
        if definition.steps.contains(where: { if case .savedCommand = $0.operation { true } else { false } }) {
            _ = try FrozenCommandContribution(requireCommandContribution())
        }
        let steps = try definition.steps.enumerated().map { index, step -> WorkflowStepPreview in
            let title: String, command: String?, settings: FrozenAIExecutionSettings?
            switch step.operation {
            case .savedCommand(let id):
                guard let value = configuration.savedCommands.first(where: { $0.id == id }) else { throw WorkflowCompileError.missingCommand(id) }
                title = value.name; command = ([value.executable] + value.arguments + [value.workingDirectory]).joined(separator: "\n"); settings = nil
            case .aiAction(let id):
                guard let action = configuration.aiActions.first(where: { $0.id == id }) else { throw WorkflowCompileError.missingAIAction(id) }
                title = action.displayName; command = nil; settings = try resolveAISettings(action: action, scene: .workflow)
            case .manualInput: title = L("Ask for input"); command = nil; settings = nil
            case .transform(let value):
                title = switch value { case .trim: L("Trim text"); case .uppercase: L("Uppercase"); case .lowercase: L("Lowercase") }
                command = nil; settings = nil
            }
            let input = switch step.input { case .workflowInput: L("Workflow input"); case .previousOutput: L("Previous output"); case .literal(let text): L("Fixed text") + ": " + text }
            return .init(id: step.id, position: index + 1, title: title, input: input, command: command, settings: settings)
        }
        return .init(plan: plan, steps: steps)
    }
}

extension WorkspaceSession {
    public var isAgentWorkspaceRunMode: Bool { agentWorkspaceMode == .run }
    public var isWorkflowWorkspaceRunMode: Bool { workflowWorkspaceMode == .run }
    func selectAgentWorkspaceMode(_ mode: AgentWorkspaceMode) { if !hasPendingOrDismissingModal { agentWorkspaceMode = mode } }
    func selectWorkflowWorkspaceMode(_ mode: WorkflowWorkspaceMode) { if !hasPendingOrDismissingModal { workflowWorkspaceMode = mode } }
    public func canRunAgentWorkspace(in store: WorkbenchModel) -> Bool {
        isAgentWorkspaceRunMode && !hasPendingOrDismissingModal && store.canCommitCurrentInput &&
        !agentInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && agentInput.utf8.count <= TaskTextLimits.inputBytes &&
        hasValidAgentTokenThresholdDraft && hasValidAgentCostThresholdDraft && (try? store.agentWorkspacePreview(agentProfile)) != nil
    }
    public func canRunWorkflowWorkspace(in store: WorkbenchModel) -> Bool {
        isWorkflowWorkspaceRunMode && !hasPendingOrDismissingModal && store.canCommitCurrentInput &&
        workflowInput.utf8.count <= TaskTextLimits.inputBytes && (try? store.workflowWorkspacePreview(workflowDraft)) != nil
    }
    @discardableResult public func runAgentWorkspace(in store: WorkbenchModel) -> UUID? {
        guard canRunAgentWorkspace(in: store) else { return nil }
        guard let id = store.runAgent(agentProfile, input: agentInput) else { return nil }
        latestAgentWorkspaceRunID = id
        return id
    }
    @discardableResult public func runWorkflowWorkspace(in store: WorkbenchModel) -> UUID? {
        guard canRunWorkflowWorkspace(in: store) else { return nil }
        guard let id = store.runWorkflow(workflowDraft, input: workflowInput) else { return nil }
        latestWorkflowWorkspaceRunID = id
        return id
    }
    public func scheduleEditorBeginShutdown() { scheduleEditor.beginShutdown() }
    public func waitForScheduleEditorShutdown() async { await scheduleEditor.shutdownAndWait() }
}

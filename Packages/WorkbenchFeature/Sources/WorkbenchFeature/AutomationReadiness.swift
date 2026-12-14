import Foundation
import AICore
import AgentCore
import AutomationCore
import ExecutionCore
import CommandCore

/// 预览沿用实际编译／模型解析；这里只将失败类别投影为下一步指引，不执行或读取凭据。
enum AutomationWorkspaceReadiness<Value> {
    case ready(Value)
    case blocked(AutomationPreviewIssue)
    var isReady: Bool { if case .ready = self { true } else { false } }
    var blocker: AutomationPreviewIssue? { if case .blocked(let value) = self { value } else { nil } }
}

enum AutomationPreviewIssue: Equatable {
    case agentName, agentDefinition, workflowName, workflowSteps, workflowDefinition
    case previousOutput(Int), stepInputTooLarge(Int), interactionUnavailable(Int)
    case commandUnavailable, actionUnavailable, commandDefinition
    case parameterValues, parameterDefinitionChanged, parameterBindings
    case aiConfiguration, reasoning, toolProtocol, costRate, costThreshold
    case builtinToolUnavailable

    var message: String {
        switch self {
        case .agentName: L("Add a profile name in Configure before running.")
        case .agentDefinition: L("Review the profile instructions, selected tools and budgets in Configure.")
        case .workflowName: L("Review the workflow name in Edit. It is empty or too long.")
        case .workflowSteps: L("Add at least one step in Edit before running.")
        case .workflowDefinition: L("Review the workflow steps, references and limits in Edit.")
        case .previousOutput(let step): L("Step") + " \(step): " + L("The first step cannot use previous output. Choose workflow input or fixed text.")
        case .stepInputTooLarge(let step): L("Step") + " \(step): " + L("The fixed input is too long. Shorten it in Edit.")
        case .interactionUnavailable(let step): L("Step") + " \(step): " + L("This step needs interactive input. Run it manually or change its inputs before scheduling.")
        case .commandUnavailable: L("A referenced command is unavailable or incompatible. Review the command and its parameter bindings in Edit.")
        case .actionUnavailable: L("A referenced AI action is unavailable. Select a current action in Edit.")
        case .commandDefinition: L("A command definition is invalid. Review its executable, arguments, working directory and parameter bindings.")
        case .parameterValues: L("Fill the required command parameters and correct invalid values before running.")
        case .parameterDefinitionChanged: L("This command or step changed. Review its current parameters before running.")
        case .parameterBindings: L("Review the command parameter value sources in Edit before running.")
        case .aiConfiguration: L("Configure a valid API endpoint and model in AI Service settings. Your draft is kept.")
        case .reasoning: L("The selected reasoning setting is not supported by this model. Review model settings.")
        case .toolProtocol: L("The selected model requires a different protocol for tool calls. Review model settings.")
        case .costRate: L("This cost threshold has no matching model rate and currency. Review the rate or turn off the threshold.")
        case .costThreshold: L("Enter a three-letter uppercase currency and a positive decimal amount.")
        case .builtinToolUnavailable: L("A selected local text tool is disabled or unavailable. Review your selection or enable it in Tools settings.")
        }
    }
    var opensAISettings: Bool {
        switch self { case .aiConfiguration, .reasoning, .toolProtocol, .costRate: true; default: false }
    }
    var isParameterInput: Bool {
        switch self { case .parameterValues, .parameterDefinitionChanged: true; default: false }
    }
    static func shared(_ error: any Error, fallback: Self) -> Self {
        if error is TextCapabilityError { return .builtinToolUnavailable }
        if let value = error as? AutomationParameterDraftError {
            return value == .definitionChanged ? .parameterDefinitionChanged : .parameterValues
        }
        if let value = error as? CommandParameterError {
            switch value {
            case .missingValue, .invalidValue, .invalidInput, .valuesTooLarge, .argumentsTooLarge: return .parameterValues
            default: return .commandDefinition
            }
        }
        if let value = error as? AIModelSettingsError {
            return value == .unsupportedReasoning ? .reasoning : .toolProtocol
        }
        if let value = error as? AIProviderError, value == .invalidConfiguration { return .aiConfiguration }
        if let value = error as? AgentRunCostError {
            if value == .rateUnavailable { return .costRate }
            if value == .invalidThreshold { return .costThreshold }
        }
        if error is SavedCommandValidationError { return .commandDefinition }
        return fallback
    }
    static func workflow(_ error: any Error) -> Self {
        if let value = error as? WorkflowParameterBindingError {
            switch value {
            case .interactionRequired: return .parameterValues
            case .answersForUnpromptedField: return .parameterDefinitionChanged
            default: return .parameterBindings
            }
        }
        guard let value = error as? WorkflowCompileError else { return shared(error, fallback: .workflowDefinition) }
        switch value {
        case .invalidName: return .workflowName
        case .emptySteps: return .workflowSteps
        case .previousOutputUnavailable(let index): return .previousOutput(index + 1)
        case .literalTooLarge(let index): return .stepInputTooLarge(index + 1)
        case .interactionNotAllowed(let index): return .interactionUnavailable(index + 1)
        case .missingCommand: return .commandUnavailable
        case .missingAIAction: return .actionUnavailable
        default: return .workflowDefinition
        }
    }
}

extension WorkbenchModel {
    func agentWorkspaceReadiness(_ definition: AgentDefinition, commandAnswers: [UUID: [String: CommandParameterAnswer]] = [:]) -> AutomationWorkspaceReadiness<AgentWorkspacePreview> {
        guard !definition.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .blocked(.agentName) }
        if !definition.allowedBuiltinCapabilities.isEmpty && !isContributionEnabled(BuiltinContributionID.text) {
            return .blocked(.builtinToolUnavailable)
        }
        do { return .ready(try agentWorkspacePreview(definition, commandAnswers: commandAnswers)) }
        catch { return .blocked(.shared(error, fallback: .agentDefinition)) }
    }
    func workflowWorkspaceReadiness(_ definition: WorkflowDefinition, input: String = "", parameterAnswers: [UUID: [String: CommandParameterAnswer]] = [:]) -> AutomationWorkspaceReadiness<WorkflowWorkspacePreview> {
        do { return .ready(try workflowWorkspacePreview(definition, input: input, parameterAnswers: parameterAnswers)) }
        catch { return .blocked(.workflow(error)) }
    }
}

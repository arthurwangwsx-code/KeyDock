import Foundation
import CryptoKit
import AICore
import CommandCore
import ExecutionCore

/// 只有显式allowlist解析出的冻结纯文本能力可进入Broker；不读取选区、剪贴板或文件。
public enum TextCapabilityAITool {
    public static let maximumTextBytes = 65_536

    public static func make(_ frozen: FrozenTextCapability) throws -> ScopedAITool {
        let action = frozen.descriptor.action, reference = frozen.descriptor.reference
        guard action.inputType == .text, action.outputType == .text, action.effects == [.read],
              action.requiredContext == [.explicitInput], action.availability == .available else { throw AgentToolError.invalidDefinition }
        let identity = reference.toolID + "@" + String(reference.toolVersion)
        let digest = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        let name = "builtin_" + String(digest.prefix(56))
        let definition = AIToolDefinition(name: name,
            description: "Transform only the supplied text using " + identity + ". No selection, clipboard, files or implicit context are read.",
            parameters: ["type": .string("object"), "properties": .object([
                "text": .object(["type": .string("string"), "maxLength": .number(Double(maximumTextBytes))])
            ]), "required": .array([.string("text")]), "additionalProperties": .bool(false)])
        return ScopedAITool(definition: definition, version: reference.toolVersion, executionToolID: reference.toolID,
            actionID: action.id, actionVersion: action.version, effects: [.read],
            resource: .exact(namespace: "keydock.text-capability", identifier: identity), approvalSummary: "", displayTitle: action.title) { arguments, _ in
            try Task.checkCancellation()
            guard arguments.count == 1, let value = arguments["text"], case .string(let input) = value, input.utf8.count <= maximumTextBytes else {
                throw AIProviderError.invalidToolArguments
            }
            let result = frozen.perform(.init(text: input))
            try Task.checkCancellation()
            guard result.text.utf8.count <= maximumTextBytes else { throw AIProviderError.outputLimit }
            return result.text
        }
    }
}

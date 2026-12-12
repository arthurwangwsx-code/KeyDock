import Foundation

public enum BuiltinTextCapabilities {
    // 字面量由工程拥有；启动时只建立纯文本注册，不产生授权或系统操作。
    public static let trimV1 = try! CommandExecutionReference(toolID: "keydock.text.trim", toolVersion: 1)
    public static let registry = try! TextCapabilityRegistry([
        TextCapabilityRegistration(descriptor: try! TextCapabilityDescriptor(reference: trimV1, titleKey: "Trim text")) { input in
            TextCapabilityResult(text: input.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    ])
}

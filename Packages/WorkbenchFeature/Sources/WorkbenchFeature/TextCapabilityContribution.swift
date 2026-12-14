import Foundation
import CommandCore

/// Launcher与快捷键只导航到显式文本输入；实际运行由同一个冻结的typed handler处理。
enum TextCapabilityContribution {
    static let commandID = "utility.text.trim"
    static let payload = "text-capability.open.trim"
    static func manifest() throws -> ContributionManifest {
        let action = try ActionDescriptor(id: "keydock.text.prepare", version: 1, title: "Trim text",
            effects: [.read], execution: .init(toolID: "keydock.text.prepare", toolVersion: 1))
        let provider = try CommandExecutionReference(toolID: "keydock.provider.text", toolVersion: 1)
        return try ContributionManifest(reference: .init(toolID: BuiltinContributionID.text, toolVersion: 1), provider: provider,
            descriptor: .init(id: BuiltinContributionID.text, version: 1, title: "Local text tools", providerID: provider.toolID, actions: [action]),
            commandPrefixes: [commandID], payloadPrefixes: [payload])
    }
    @MainActor static func definition() throws -> BuiltinContributionDefinition {
        let manifest = try manifest(), action = manifest.descriptor.defaultAction
        let provider = ContributionProviderRegistration(manifest: manifest,
            presentation: { (L("Local text tools"), L("Open a text tool and enter text explicitly. Nothing is read from the clipboard or selection.")) },
            dismissAfterSelection: true, catalogItems: { _, snapshot in
                [.init(id: commandID, title: L("Trim text"), subtitle: L("Open text input"), keywords: ["trim", "text", "空白", "文本"],
                    kind: .utility, payload: payload, contribution: try snapshot.binding(for: BuiltinContributionID.text))]
            }, querySource: { _, _, _, _ in nil }, prepareItem: { _, item in
                guard item.id == commandID, item.kind == .utility, item.payload == payload, item.contribution?.input == nil else { throw ContributionCatalogError.invalidInput }
                return ()
            }, read: nil)
        let handler = ContributionHandlerRegistration(contract: .init(action: action), body: .immediate { store, resolved, _, caller in
            _ = try store.authorizeContribution(resolved, resource: "explicit-text-input", caller: caller)
            store.onOpenWorkspace?(.textTool)
            return .completed
        })
        return .init(provider: provider, handlers: [handler])
    }
}

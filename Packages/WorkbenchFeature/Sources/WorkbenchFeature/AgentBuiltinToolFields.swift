import SwiftUI
import AgentCore
import CommandCore
import KeyDockUI

/// 只编辑当前草稿的确切能力引用；列表展示不会解析输入或调用 handler。
struct AgentBuiltinToolFields: View {
    @ObservedObject var store: WorkbenchModel
    @Binding var profile: AgentDefinition

    private var descriptors: [TextCapabilityDescriptor] { BuiltinTextCapabilities.registry.descriptors }
    private var unavailable: [CommandExecutionReference] {
        let known = Set(descriptors.map(\.reference))
        return profile.allowedBuiltinCapabilities.subtracting(known).sorted {
            $0.toolID == $1.toolID ? $0.toolVersion < $1.toolVersion : $0.toolID < $1.toolID
        }
    }
    var body: some View {
        Group {
            Text(L("Local text tools")).font(.subheadline.weight(.semibold))
            Text(L("Local text tools receive text supplied by the agent. Their results return to the selected model."))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(descriptors, id: \.reference) { descriptor in
                Toggle(L(descriptor.action.title), isOn: Binding(
                    get: { profile.allowedBuiltinCapabilities.contains(descriptor.reference) },
                    set: { enabled in
                        if enabled { profile.allowedBuiltinCapabilities.insert(descriptor.reference) }
                        else { profile.allowedBuiltinCapabilities.remove(descriptor.reference) }
                    }))
            }
            ForEach(unavailable, id: \.self) { reference in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Unavailable local text tool")).font(.caption)
                        Text(reference.toolID + " · v" + String(reference.toolVersion))
                            .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    Button(L("Remove unavailable tool")) { profile.allowedBuiltinCapabilities.remove(reference) }
                }
            }
            if !store.isContributionEnabled(BuiltinContributionID.text) {
                KDInlineNotice(L("Local text tools are disabled in Tools settings."))
                Button(L("Open tool settings")) { store.onOpenSettings?(.tools) }
            }
        }
    }
}

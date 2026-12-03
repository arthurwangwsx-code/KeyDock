import SwiftUI
import AICore
import KeyDockUI

/// 声明只修改设置草稿；网络请求和凭据读取不在编辑器中发生。
struct AIImageSettingsFields: View {
    @Binding var settings: AIImageSettings
    let configuration: AIProviderConfiguration?
    let scene: AIScene?
    @State private var notice: LocalizedNotice = .none

    var policySelection: Binding<AIImageScenePolicy> {
        Binding(get: { scene.map { settings.scenes[$0.rawValue] ?? .inherit } ?? settings.defaults }, set: { value in
            if let scene { settings.scenes[scene.rawValue] = value == .inherit ? nil : value }
            else if value != .inherit { settings.defaults = value }
            notice = .none
        })
    }
    var declaredSelection: Binding<Bool> {
        Binding(get: { configuration.map { value in settings.declarations.contains { $0.matches(value) } } ?? false }, set: { enabled in
            guard let configuration else { return }
            do { var next = settings; try next.setDeclared(enabled, for: configuration); settings = next; notice = .none }
            catch { notice = noticeKey("Image support could not be declared. Check the model, protocol and 64-model limit.") }
        })
    }
    private var matchingServiceDeclarations: [AIImageCapabilityDeclaration] {
        guard let configuration else { return [] }
        let fingerprint = AIServiceIdentity.fingerprint(configuration.serviceIdentityEndpoint)
        return settings.declarations.filter { $0.serviceFingerprint == fingerprint }
    }
    private var supportTitle: String {
        guard let configuration else { return L("Choose valid model settings to review image support.") }
        if !configuration.imageInputEnabled { return L("Image input is disabled for this scope.") }
        switch AIImageInputPolicy.evidence(for: configuration) {
        case .officialCatalog: return L("Image support confirmed by the official model catalog")
        case .userDeclaration: return L("Image support declared for this service, model and protocol")
        case .unknown: return L("Image support is unverified. Image requests will be blocked.")
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("Image input policy"), selection: policySelection) {
                if scene != nil { Text(L("Inherit from parent")).tag(AIImageScenePolicy.inherit) }
                Text(L("Use verified or declared image support")).tag(AIImageScenePolicy.automatic)
                Text(L("Disable image input")).tag(AIImageScenePolicy.disabled)
            }.accessibilityLabel((scene?.title ?? L("Global AI defaults")) + " · " + L("Image input policy"))
            Text(supportTitle).font(.callout)
            if let configuration {
                Text(configuration.model + " · " + (configuration.requestProtocol == .responses ? "Responses" : "Chat Completions"))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                if !AIModelCatalog.isOfficial(configuration.endpoint) || !AIImageInputPolicy.verifiedModels.contains(configuration.model) {
                    Toggle(L("Declare image support for this exact model and protocol"), isOn: declaredSelection)
                        .disabled(!configuration.imageInputEnabled)
                    Text(L("This declaration applies only to this service, exact model ID and protocol. Other models need their own declaration."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !matchingServiceDeclarations.isEmpty {
                DisclosureGroup(L("Declared image models for this service")) {
                    ForEach(matchingServiceDeclarations, id: \.identity) { value in
                        HStack {
                            Text(value.model).textSelection(.enabled)
                            Text(value.requestProtocol == .responses ? "Responses" : "Chat Completions").foregroundStyle(.secondary)
                            Spacer()
                            Button(role: .destructive) { settings.declarations.removeAll { $0.identity == value.identity }; notice = .none } label: {
                                Image(systemName: "trash")
                            }.buttonStyle(.borderless).accessibilityLabel(L("Remove declared image support") + " · " + value.model)
                        }.font(.caption)
                    }
                }
            }
            if scene == nil, !settings.declarations.isEmpty {
                Button(L("Clear all manual image declarations"), role: .destructive) { settings.declarations = []; notice = .none }
            }
            Text(L("Images are included only when you explicitly choose one for an AI action."))
                .font(.caption).foregroundStyle(.secondary)
            if !notice.rendered().isEmpty { KDInlineNotice(notice.rendered()) }
        }
    }
}

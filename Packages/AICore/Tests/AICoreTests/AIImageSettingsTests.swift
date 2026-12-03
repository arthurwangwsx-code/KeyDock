import Foundation
import Testing
@testable import AICore

@Suite struct AIImageSettingsTests {
    private let endpoint = URL(string: "https://synthetic.invalid/chat/completions")!
    private func resolve(_ images: AIImageSettings, models: AIModelSettings = .init(), scene: AIScene = .text,
                         override: AIModelOptions = .init(), model: String = "synthetic-A") throws -> FrozenAIExecutionSettings {
        try AIModelResolver.resolve(endpoint: endpoint, globalModel: model, settings: models, scene: scene,
            override: override, outputLanguage: "en", imageSettings: images)
    }
    @Test func exactDeclarationsDoNotExpandToOtherModelsProtocolsOrServices() throws {
        var images = AIImageSettings()
        let original = try resolve(images)
        #expect(AIImageInputPolicy.evidence(for: original.configuration) == .unknown)
        try images.setDeclared(true, for: original.configuration)
        let frozen = try resolve(images)
        #expect(AIImageInputPolicy.evidence(for: frozen.configuration) == .userDeclaration)
        #expect(frozen.fingerprint != original.fingerprint)
        let modelOverride = try resolve(images, override: .init(model: "synthetic-B"))
        let protocolOverride = try resolve(images, override: .init(requestProtocol: .responses))
        #expect(AIImageInputPolicy.evidence(for: modelOverride.configuration) == .unknown)
        #expect(AIImageInputPolicy.evidence(for: protocolOverride.configuration) == .unknown)
        let other = try AIModelResolver.resolve(endpoint: URL(string: "https://other.invalid/chat/completions")!,
            globalModel: "synthetic-A", settings: .init(), scene: .text, outputLanguage: "en", imageSettings: images)
        #expect(AIImageInputPolicy.evidence(for: other.configuration) == .unknown)
        images.declarations = []
        #expect(AIImageInputPolicy.evidence(for: frozen.configuration) == .userDeclaration)
        #expect(AIImageInputPolicy.evidence(for: try resolve(images).configuration) == .unknown)
    }
    @Test func sceneInheritanceAndExplicitDisableAreFrozenEvenForOfficialModels() throws {
        let official = URL(string: "https://api.openai.com/v1/chat/completions")!
        var images = AIImageSettings(defaults: .disabled, scenes: [AIScene.translation.rawValue: .automatic])
        func officialSettings(_ scene: AIScene) throws -> FrozenAIExecutionSettings {
            try AIModelResolver.resolve(endpoint: official, globalModel: "gpt-6.2-sol", settings: .init(),
                scene: scene, outputLanguage: "en", imageSettings: images)
        }
        let disabled = try officialSettings(.text), translation = try officialSettings(.translation)
        #expect(!disabled.configuration.imageInputEnabled)
        #expect(AIImageInputPolicy.evidence(for: disabled.configuration) == .unknown)
        #expect(AIImageInputPolicy.evidence(for: translation.configuration) == .officialCatalog)
        let image = try syntheticAIImage()
        let request = AIRequest(messages: [.init(role: "user", content: "synthetic")], image: .init(messageIndex: 0, image: image))
        #expect(throws: AIImageInputError.unsupportedModel) { try AIImageInputPolicy.validate(request, configuration: disabled.configuration) }
        try AIImageInputPolicy.validate(request, configuration: translation.configuration)
        images.scenes[AIScene.translation.rawValue] = .inherit
        let inherited = try officialSettings(.translation)
        #expect(!inherited.configuration.imageInputEnabled && inherited.fingerprint != translation.fingerprint)
        #expect(translation.configuration.imageInputEnabled)
        // 禁用图片不禁用文字，也不改变provider的文字body。
        let body = try ChatCompletionsProvider(configuration: .init(endpoint: official, model: "gpt-6.2-sol", imageInputEnabled: false), apiKey: "")
            .makeURLRequest(.init(messages: [.init(role: "user", content: "synthetic")]))
        let value = try JSONDecoder().decode([String: JSONValue].self, from: #require(body.httpBody))
        #expect(value["messages"]?.arrayValue?.first?.objectValue?["content"]?.stringValue == "synthetic")
        #expect(value["imageInputEnabled"] == nil)
    }
    @Test func scenarioAndActionModelOverridesUseTheirActualIdentity() throws {
        var models = AIModelSettings(), images = AIImageSettings()
        models.scenes[AIScene.summary.rawValue] = .init(model: "synthetic-summary", requestProtocol: .responses)
        let summary = try resolve(images, models: models, scene: .summary)
        try images.setDeclared(true, for: summary.configuration)
        #expect(AIImageInputPolicy.evidence(for: try resolve(images, models: models, scene: .summary).configuration) == .userDeclaration)
        let action = try resolve(images, models: models, scene: .summary, override: .init(model: "synthetic-action"))
        #expect(AIImageInputPolicy.evidence(for: action.configuration) == .unknown)
        try images.setDeclared(true, for: action.configuration)
        #expect(images.declarations.count == 2)
        let declared = try resolve(images, models: models, scene: .summary, override: .init(model: "synthetic-action"))
        #expect(AIImageInputPolicy.evidence(for: declared.configuration) == .userDeclaration)
        #expect(declared.configuration.model == "synthetic-action" && declared.configuration.requestProtocol == .responses)
    }
    @Test func malformedDuplicateAndUnboundedMetadataAreRefusedAndByteDistinctIDsSurvive() throws {
        #expect(throws: AIProviderError.invalidConfiguration) { try AIImageSettings(defaults: .inherit).validate() }
        #expect(throws: AIProviderError.invalidConfiguration) { try AIImageSettings(scenes: ["unknown": .automatic]).validate() }
        let declaration = AIImageCapabilityDeclaration(endpoint: endpoint, model: "caf\u{e9}", requestProtocol: .chatCompletions)
        let distinct = AIImageCapabilityDeclaration(endpoint: endpoint, model: "cafe\u{301}", requestProtocol: .chatCompletions)
        var images = AIImageSettings(declarations: [declaration, distinct]); try images.validate()
        #expect(declaration.identity != distinct.identity)
        let data = try JSONEncoder().encode(images), restored = try JSONDecoder().decode(AIImageSettings.self, from: data)
        #expect(restored == images)
        #expect(restored.declarations[0].model.utf8.elementsEqual(declaration.model.utf8))
        images.declarations.append(declaration)
        #expect(throws: AIProviderError.invalidConfiguration) { try images.validate() }
        images.declarations = (0..<65).map { .init(endpoint: endpoint, model: "synthetic-" + String($0), requestProtocol: .chatCompletions) }
        #expect(throws: AIProviderError.invalidConfiguration) { try images.validate() }
        images.declarations.removeLast(); try images.validate()
        let full = images
        #expect(throws: AIProviderError.invalidConfiguration) { try images.setDeclared(true, for: .init(endpoint: endpoint, model: "synthetic-over-limit")) }
        #expect(images == full)
        try images.setDeclared(false, for: .init(endpoint: endpoint, model: "synthetic-0")); #expect(images.declarations.count == 63)
    }
}

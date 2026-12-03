import Foundation

public enum AIImageScenePolicy: String, Codable, CaseIterable, Sendable { case inherit, automatic, disabled }

/// 能力声明独立于模型选项，准确绑定服务／模型／协议；场景可以禁止图片输入。
/// 这里只保存能力依据，永远不保存图片、路径或发送授权。
public struct AIImageSettings: Codable, Equatable, Sendable {
    public static let maximumDeclarations = 64
    public var defaults: AIImageScenePolicy
    public var scenes: [String: AIImageScenePolicy]
    public var declarations: [AIImageCapabilityDeclaration]
    public init(defaults: AIImageScenePolicy = .automatic, scenes: [String: AIImageScenePolicy] = [:],
                declarations: [AIImageCapabilityDeclaration] = []) {
        self.defaults = defaults; self.scenes = scenes; self.declarations = declarations
    }
    public func validate() throws {
        guard defaults != .inherit, scenes.count <= AIScene.allCases.count,
              scenes.keys.allSatisfy({ AIScene(rawValue: $0) != nil }),
              declarations.count <= Self.maximumDeclarations,
              Set(declarations.map(\.identity)).count == declarations.count else { throw AIProviderError.invalidConfiguration }
        for value in declarations { try value.validate() }
    }
    public func policy(for scene: AIScene?) -> AIImageScenePolicy {
        guard let scene, let value = scenes[scene.rawValue], value != .inherit else { return defaults }
        return value
    }
    public func applying(to configuration: AIProviderConfiguration, scene: AIScene?) -> AIProviderConfiguration {
        var value = configuration
        value.imageInputEnabled = policy(for: scene) == .automatic
        value.imageCapabilityDeclaration = value.imageInputEnabled ? declarations.first { $0.matches(configuration) } : nil
        return value
    }
    public mutating func setDeclared(_ enabled: Bool, for configuration: AIProviderConfiguration) throws {
        try configuration.validate()
        if declarations.contains(where: { $0.matches(configuration) }) == enabled { return }
        var next = self
        next.declarations.removeAll { $0.matches(configuration) }
        if enabled {
            next.declarations.append(.init(endpoint: configuration.serviceIdentityEndpoint, model: configuration.model,
                                           requestProtocol: configuration.requestProtocol))
        }
        try next.validate()
        self = next
    }
}

public extension AIImageCapabilityDeclaration {
    var identity: String { serviceFingerprint + "|" + requestProtocol.rawValue + "|" + Data(model.utf8).base64EncodedString() }
}

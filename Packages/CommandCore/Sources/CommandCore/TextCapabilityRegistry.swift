import Foundation

public struct TextCapabilityInput: Sendable, Equatable {
    public let text: String
    public init(text: String) { self.text = text }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.text.utf8.elementsEqual(rhs.text.utf8) }
}

public struct TextCapabilityResult: Sendable, Equatable {
    public let text: String
    public init(text: String) { self.text = text }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.text.utf8.elementsEqual(rhs.text.utf8) }
}

/// 文本能力复用现有命令合同；声明不是授权，调用方仍拥有范围、预算、取消和结果去向。
public struct TextCapabilityDescriptor: Sendable, Equatable {
    public let action: ActionDescriptor
    public var reference: CommandExecutionReference { action.execution }
    public init(reference: CommandExecutionReference, titleKey: String) throws {
        guard titleKey.utf8.prefix(257).count <= 256, !titleKey.utf8.contains(0) else { throw CommandContractError.emptyTitle }
        action = try ActionDescriptor(id: reference.toolID, version: reference.toolVersion, title: titleKey,
            inputType: .text, outputType: .text, requiredContext: [.explicitInput], effects: [.read], execution: reference)
    }
}

/// 只能由宿主编译期注册代码提供handler；外部数据不成为执行闭包。
public struct TextCapabilityRegistration: Sendable {
    public typealias Handler = @Sendable (TextCapabilityInput) -> TextCapabilityResult
    public let descriptor: TextCapabilityDescriptor
    fileprivate let registrationID = UUID()
    fileprivate let handler: Handler
    public init(descriptor: TextCapabilityDescriptor, handler: @escaping Handler) { self.descriptor = descriptor; self.handler = handler }
}

/// 缓存确切函数与运行期注册身份，不在调用时重新查找“最新”版本。
public struct FrozenTextCapability: Sendable, Equatable {
    public let descriptor: TextCapabilityDescriptor
    private let registrationID: UUID
    private let handler: TextCapabilityRegistration.Handler
    fileprivate init(_ registration: TextCapabilityRegistration) {
        descriptor = registration.descriptor; registrationID = registration.registrationID; handler = registration.handler
    }
    public func perform(_ input: TextCapabilityInput) -> TextCapabilityResult { handler(input) }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.registrationID == rhs.registrationID && lhs.descriptor == rhs.descriptor }
}

public enum TextCapabilityError: Error, Equatable, Sendable {
    case tooManyRegistrations, duplicateReference(CommandExecutionReference), unavailable(CommandExecutionReference)
}

public struct TextCapabilityRegistry: Sendable {
    public static let maximumRegistrations = 128
    private let entries: [CommandExecutionReference: FrozenTextCapability]
    public init(_ registrations: [TextCapabilityRegistration]) throws {
        guard registrations.count <= Self.maximumRegistrations else { throw TextCapabilityError.tooManyRegistrations }
        var entries: [CommandExecutionReference: FrozenTextCapability] = [:]
        for registration in registrations {
            let reference = registration.descriptor.reference
            guard entries[reference] == nil else { throw TextCapabilityError.duplicateReference(reference) }
            entries[reference] = FrozenTextCapability(registration)
        }
        self.entries = entries
    }
    public var descriptors: [TextCapabilityDescriptor] {
        entries.values.map(\.descriptor).sorted {
            if $0.reference.toolID == $1.reference.toolID { return $0.reference.toolVersion < $1.reference.toolVersion }
            return $0.reference.toolID < $1.reference.toolID
        }
    }
    public func freeze(_ reference: CommandExecutionReference) throws -> FrozenTextCapability {
        guard let value = entries[reference] else { throw TextCapabilityError.unavailable(reference) }
        return value
    }
}

import Foundation
import Testing
@testable import CommandCore

struct TextCapabilityRegistryTests {
    private func registration(version: Int, prefix: String = "") throws -> TextCapabilityRegistration {
        let reference = try CommandExecutionReference(toolID: "synthetic.text", toolVersion: version)
        return TextCapabilityRegistration(descriptor: try .init(reference: reference, titleKey: "Synthetic text")) { input in
            .init(text: prefix + input.text)
        }
    }
    @Test func metadataUsesTheExistingExplicitTextContractWithoutGrantingExecution() throws {
        let descriptor = try #require(BuiltinTextCapabilities.registry.descriptors.first)
        #expect(descriptor.reference == BuiltinTextCapabilities.trimV1)
        #expect(descriptor.action.inputType == .text && descriptor.action.outputType == .text)
        #expect(descriptor.action.requiredContext == [.explicitInput] && descriptor.action.effects == [.read])
        #expect(throws: CommandContractError.emptyTitle) { try TextCapabilityDescriptor(reference: BuiltinTextCapabilities.trimV1, titleKey: "\n ") }
    }
    @Test func duplicateExactReferencesFailAndVersionsNeverFallBack() throws {
        let first = try registration(version: 1), second = try registration(version: 2)
        #expect(throws: TextCapabilityError.duplicateReference(first.descriptor.reference)) { try TextCapabilityRegistry([first, first]) }
        let registry = try TextCapabilityRegistry([second, first])
        #expect(registry.descriptors.map(\.reference.toolVersion) == [1, 2])
        let missing = try CommandExecutionReference(toolID: "synthetic.text", toolVersion: 3)
        #expect(throws: TextCapabilityError.unavailable(missing)) { try registry.freeze(missing) }
        let onlyNew = try TextCapabilityRegistry([second])
        #expect(throws: TextCapabilityError.unavailable(first.descriptor.reference)) { try onlyNew.freeze(first.descriptor.reference) }
    }
    @Test func frozenFunctionsKeepTheirRegistrationWhenThePublishedRegistryIsReplaced() throws {
        let old = try registration(version: 1, prefix: "old:")
        var registry = try TextCapabilityRegistry([old])
        let frozen = try registry.freeze(old.descriptor.reference)
        #expect(frozen == (try registry.freeze(old.descriptor.reference)))
        registry = try TextCapabilityRegistry([try registration(version: 1, prefix: "new:")])
        let replacement = try registry.freeze(old.descriptor.reference)
        #expect(frozen != replacement)
        #expect(frozen.perform(.init(text: "input")).text == "old:input")
        #expect(replacement.perform(.init(text: "input")).text == "new:input")
    }
    @Test func trimV1KeepsLegacyWhitespaceUnicodeAndEmptyResultSemantics() throws {
        let frozen = try BuiltinTextCapabilities.registry.freeze(BuiltinTextCapabilities.trimV1)
        for text in ["", " \t\r\n\u{2003}", "\u{2003} e\u{301} inside\0body \r\n", "  界\n界  "] {
            let result = frozen.perform(.init(text: text))
            #expect(Data(result.text.utf8) == Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        }
        #expect(TextCapabilityInput(text: "é") != TextCapabilityInput(text: "e\u{301}"))
        #expect(TextCapabilityResult(text: "é") != TextCapabilityResult(text: "e\u{301}"))
    }
    @Test func registrySizeIsBoundedAndDescriptorOrderIsStable() throws {
        let registrations = try (0..<128).map { index in
            TextCapabilityRegistration(descriptor: try .init(reference: .init(toolID: "synthetic.text.\(index)", toolVersion: 1), titleKey: "Synthetic")) { $0.text.isEmpty ? .init(text: "") : .init(text: $0.text) }
        }
        let registry = try TextCapabilityRegistry(Array(registrations.reversed()))
        #expect(registry.descriptors.map(\.reference.toolID) == registrations.map(\.descriptor.reference.toolID).sorted())
        #expect(throws: TextCapabilityError.tooManyRegistrations) { try TextCapabilityRegistry(registrations + [try registration(version: 1)]) }
    }
}

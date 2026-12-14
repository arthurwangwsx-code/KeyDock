import Foundation
import ExecutionCore

enum AutomationParameterDraftError: Error, Equatable { case invalidValues, definitionChanged, pathChoicePending }

/// 仅存当前窗口填写的原文；不编码、不从历史答案恢复，且全组共用一个正文上限。
struct AutomationParameterDraftCollection {
    struct Entry {
        let fingerprint: String
        var inputs: [String: CommandParameterInput] = [:]
        var rejected: Set<String> = []
        var requiresReview = false
    }
    struct PathChoice {
        let id: UUID
        let groupID: UUID
        let fingerprint: String
        let fieldID: String
    }
    private(set) var entries: [UUID: Entry] = [:]
    private(set) var pathChoice: PathChoice?
    var choosingPath: Bool { pathChoice != nil }
    static let maximumBytes = CommandParameterForm.maximumValueBytes

    static func initialInput(_ field: CommandParameterDefinition) -> CommandParameterInput {
        let text: String
        if let value = field.defaultValue { text = display(value) }
        else { switch field.kind { case .boolean: text = "false"; case .choice(let values): text = values.first ?? ""; default: text = "" } }
        return .init(text: text)
    }
    static func display(_ value: CommandParameterValue) -> String {
        switch value {
        case .text(let value), .choice(let value), .path(let value): value
        case .integer(let value): String(value)
        case .boolean(let value): value ? "true" : "false"
        }
    }
    func needsReview(_ group: AutomationParameterGroup) -> Bool {
        entries[group.id].map { $0.requiresReview || $0.fingerprint != group.definitionFingerprint } ?? false
    }
    func input(_ field: CommandParameterDefinition, group: AutomationParameterGroup) -> CommandParameterInput {
        guard let entry = entries[group.id], !entry.requiresReview, entry.fingerprint == group.definitionFingerprint else { return Self.initialInput(field) }
        return entry.inputs[field.id] ?? Self.initialInput(field)
    }
    func invalid(_ field: CommandParameterDefinition, group: AutomationParameterGroup) -> Bool {
        if needsReview(group) { return false }
        if entries[group.id]?.rejected.contains(field.id) == true { return true }
        let value = input(field, group: group)
        switch value.mode {
        case .useDefault: return field.required && field.defaultValue == nil
        case .omit: return field.required
        case .custom: return (try? field.parse(value.text)) == nil
        }
    }
    @discardableResult mutating func edit(_ value: CommandParameterInput, field: CommandParameterDefinition, group: AutomationParameterGroup) -> Bool {
        guard !needsReview(group), !choosingPath, group.fields.contains(where: { $0.id == field.id }),
              value.mode != .omit || !field.required else { return false }
        var entry = entries[group.id] ?? Entry(fingerprint: group.definitionFingerprint)
        var remaining = Self.maximumBytes
        for (groupID, item) in entries {
            for (fieldID, stored) in item.inputs where groupID != group.id || fieldID != field.id {
                let bytes = stored.text.utf8.prefix(remaining + 1).count
                guard bytes <= remaining else { entry.rejected.insert(field.id); entries[group.id] = entry; return false }
                remaining -= bytes
            }
        }
        guard value.text.utf8.prefix(remaining + 1).count <= remaining else {
            entry.rejected.insert(field.id); entries[group.id] = entry; return false
        }
        entry.inputs[field.id] = value; entry.rejected.remove(field.id); entries[group.id] = entry
        return true
    }
    mutating func reviewCurrent(_ group: AutomationParameterGroup) {
        entries[group.id] = Entry(fingerprint: group.definitionFingerprint)
        if pathChoice?.groupID == group.id { pathChoice = nil }
    }
    mutating func clear() { entries.removeAll(); pathChoice = nil }
    mutating func reconcile(_ groups: [AutomationParameterGroup]) {
        let ids = Set(groups.map(\.id)); entries = entries.filter { ids.contains($0.key) }
        for group in groups {
            if var entry = entries[group.id], entry.fingerprint != group.definitionFingerprint {
                entry.inputs.removeAll(); entry.rejected.removeAll(); entry.requiresReview = true
                entries[group.id] = entry
            }
        }
        if let choice = pathChoice, !groups.contains(where: { $0.id == choice.groupID && $0.definitionFingerprint == choice.fingerprint }) { pathChoice = nil }
    }
    mutating func beginPathChoice(field: CommandParameterDefinition, group: AutomationParameterGroup) -> UUID? {
        guard !choosingPath, !needsReview(group), input(field, group: group).mode == .custom else { return nil }
        let id = UUID(); pathChoice = .init(id: id, groupID: group.id, fingerprint: group.definitionFingerprint, fieldID: field.id)
        return id
    }
    mutating func finishPathChoice(_ id: UUID, path: String?, field: CommandParameterDefinition, group: AutomationParameterGroup) {
        guard let choice = pathChoice, choice.id == id else { return }
        pathChoice = nil
        guard choice.groupID == group.id, choice.fieldID == field.id, choice.fingerprint == group.definitionFingerprint,
              !needsReview(group), let path else { return }
        var value = input(field, group: group); value.mode = .custom; value.text = path
        _ = edit(value, field: field, group: group)
    }
    func answers(for groups: [AutomationParameterGroup]) throws -> [UUID: [String: CommandParameterAnswer]] {
        guard !choosingPath else { throw AutomationParameterDraftError.pathChoicePending }
        var result: [UUID: [String: CommandParameterAnswer]] = [:]
        for group in groups {
            guard !needsReview(group) else { throw AutomationParameterDraftError.definitionChanged }
            var values: [String: CommandParameterAnswer] = [:]
            for field in group.fields {
                guard !invalid(field, group: group) else { throw AutomationParameterDraftError.invalidValues }
                let value = input(field, group: group)
                switch value.mode {
                case .useDefault: break
                case .omit: values[field.id] = .omit
                case .custom: values[field.id] = .value(try field.parse(value.text))
                }
            }
            result[group.id] = values
        }
        return result
    }
}

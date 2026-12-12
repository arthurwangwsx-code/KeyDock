import Foundation
import Combine
import ExecutionCore

enum CommandArgumentMode: CaseIterable, Hashable { case fixed, parameters }
enum CommandFieldKind: String, CaseIterable, Hashable { case text, integer, boolean, choice, filePath, directoryPath }
enum CommandPartKind: String, CaseIterable, Hashable { case literal, value, option, flag }
enum CommandEditorSource { case new(UUID), saved(CommandPreparationOrigin), unavailable }

struct CommandTextRow: Identifiable { let id = UUID(); var text: String = "" }
struct CommandEnvironmentRow: Identifiable { let id = UUID(); var key = ""; var value = "" }
struct CommandFieldRow: Identifiable {
    let id = UUID()
    var key = "", label = ""
    var kind: CommandFieldKind = .text
    var required = true, hasDefault = false, defaultNeedsReview = false
    var defaultText = "", minimum = "", maximum = ""
    var choices: [CommandTextRow] = []
    init() {}
    init(_ definition: CommandParameterDefinition) {
        key = definition.id; label = definition.label; required = definition.required; hasDefault = definition.defaultValue != nil
        switch definition.kind {
        case .text: kind = .text
        case .boolean: kind = .boolean
        case .filePath: kind = .filePath
        case .directoryPath: kind = .directoryPath
        case .integer(let low, let high): kind = .integer; minimum = low.map(String.init) ?? ""; maximum = high.map(String.init) ?? ""
        case .choice(let values): kind = .choice; choices = values.map { .init(text: $0) }
        }
        switch definition.defaultValue {
        case .text(let value), .choice(let value), .path(let value): defaultText = value
        case .integer(let value): defaultText = String(value)
        case .boolean(let value): defaultText = value ? "true" : "false"
        case nil: defaultText = kind == .boolean ? "false" : ""
        }
    }
    func definition(allowDefaultReview: Bool = false) throws -> CommandParameterDefinition {
        guard allowDefaultReview || !defaultNeedsReview || !hasDefault else { throw CommandEditorError.field(id) }
        let type: CommandParameterKind
        switch kind {
        case .text: type = .text
        case .boolean: type = .boolean
        case .filePath: type = .filePath
        case .directoryPath: type = .directoryPath
        case .choice: type = .choice(choices.map(\.text))
        case .integer:
            func bound(_ text: String) throws -> Int64? {
                if text.isEmpty { return nil }
                let probe = CommandParameterDefinition(id: "bound", label: "bound", kind: .integer(minimum: nil, maximum: nil))
                guard case .integer(let value) = try probe.parse(text) else { throw CommandEditorError.field(id) }
                return value
            }
            type = .integer(minimum: try bound(minimum), maximum: try bound(maximum))
        }
        let base = CommandParameterDefinition(id: key, label: label, kind: type, required: required)
        return .init(id: key, label: label, kind: type, required: required, defaultValue: hasDefault ? try base.parse(defaultText) : nil)
    }
}
struct CommandPartRow: Identifiable {
    let id = UUID()
    var kind: CommandPartKind = .literal
    var text = ""
    var fieldID: UUID?
    var lastFieldKey = ""
}
enum CommandEditorError: Error { case fixedJSON, formJSON, environment, timeout, field(UUID), part(UUID), definition, textLimit, previewLimit }

struct CommandEditorValue {
    private let fixedJSONRowLimit: Int
    var name: String, executable: String, directory: String, timeout: String
    var interactive: Bool, shellMode: Bool
    var mode: CommandArgumentMode
    var fixedAvailable: Bool, formAvailable: Bool
    var fixed: [CommandTextRow], environment: [CommandEnvironmentRow], fields: [CommandFieldRow], parts: [CommandPartRow]
    var fixedJSON = "", formJSON = ""
    var fixedAdvanced = false, formAdvanced = false
    init(_ value: SavedCommand) {
        fixedJSONRowLimit = max(8_192, value.arguments.count * 2 + 256)
        name = value.name; executable = value.executable; directory = value.workingDirectory; timeout = String(value.timeout)
        interactive = value.interactive; shellMode = value.shellMode; mode = value.parameterForm == nil ? .fixed : .parameters
        fixedAvailable = value.parameterForm == nil; formAvailable = value.parameterForm != nil
        fixed = value.arguments.map { .init(text: $0) }
        environment = value.environment.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }.map { .init(key: $0.key, value: $0.value) }
        fields = []; parts = []
        if let form = value.parameterForm { loadForm(form) }
    }
    mutating func loadForm(_ form: CommandParameterForm) {
        fields = form.fields.map(CommandFieldRow.init)
        parts = form.arguments.map { part in
            var row = CommandPartRow()
            switch part {
            case .literal(let value): row.text = value
            case .value(let key): row.kind = .value; row.lastFieldKey = key
            case .option(let name, let key): row.kind = .option; row.text = name; row.lastFieldKey = key
            case .flag(let name, let key): row.kind = .flag; row.text = name; row.lastFieldKey = key
            }
            if row.kind != .literal { row.fieldID = fields.first { $0.key == row.lastFieldKey }?.id }
            return row
        }
        formAvailable = true
    }
    func fixedArguments() throws -> [String] {
        if !fixedAdvanced { return fixed.map(\.text) }
        do {
            try CommandEditorJSONBoundary.check(fixedJSON, strings: fixedJSONRowLimit, containers: 64)
            return try JSONDecoder().decode([String].self, from: Data(fixedJSON.utf8))
        }
        catch { throw CommandEditorError.fixedJSON }
    }
    func form() throws -> CommandParameterForm {
        if formAdvanced {
            do {
                try CommandEditorJSONBoundary.check(formJSON, strings: 8_192, containers: 2_048)
                let input = Data(formJSON.utf8), value = try JSONDecoder().decode(CommandParameterForm.self, from: input)
                try value.validate()
                // Codable忽略未知键；编辑器必须拒绝会在保存时静默丢弃的内容。
                let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
                let original = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: input), options: options)
                let encoded = try JSONEncoder().encode(value)
                let canonical = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: encoded), options: options)
                guard original == canonical else { throw CommandEditorError.formJSON }
                return value
            }
            catch { throw CommandEditorError.formJSON }
        }
        guard Set(fields.map(\.id)).count == fields.count else { throw CommandEditorError.definition }
        let definitions = try fields.map { field in
            do { return try field.definition() } catch { throw CommandEditorError.field(field.id) }
        }
        let byID = Dictionary(uniqueKeysWithValues: fields.map { ($0.id, $0.key) })
        let arguments = try parts.map { row -> CommandArgumentPart in
            if row.kind == .literal { return .literal(row.text) }
            guard let id = row.fieldID, let key = byID[id] else { throw CommandEditorError.part(row.id) }
            switch row.kind { case .value: return .value(field: key); case .option: return .option(name: row.text, field: key); case .flag: return .flag(name: row.text, field: key); case .literal: return .literal(row.text) }
        }
        let value = CommandParameterForm(fields: definitions, arguments: arguments)
        do { try value.validate() }
        catch let error as CommandParameterError {
            switch error {
            case .invalidField(let index), .duplicateField(let index), .unusedField(let index):
                if fields.indices.contains(index) { throw CommandEditorError.field(fields[index].id) }
            case .invalidPart(let index), .unknownField(let index):
                if parts.indices.contains(index) { throw CommandEditorError.part(parts[index].id) }
            default: break
            }
            throw CommandEditorError.definition
        }
        return value
    }
    func definition(id: UUID) throws -> SavedCommand {
        guard let duration = Double(timeout), duration.isFinite, duration > 0, duration <= 86_400 else { throw CommandEditorError.timeout }
        guard Set(environment.map(\.key)).count == environment.count else { throw CommandEditorError.environment }
        let arguments = mode == .fixed ? try fixedArguments() : []
        let parameterForm = mode == .parameters ? try form() : nil
        let result = SavedCommand(id: id, name: name, executable: executable, arguments: arguments, workingDirectory: directory,
            environment: Dictionary(uniqueKeysWithValues: environment.map { ($0.key, $0.value) }), timeout: duration,
            interactive: interactive, shellMode: shellMode, parameterForm: parameterForm)
        try result.validate(); return result
    }
    var textBytes: Int {
        strings.reduce(0) { $0 + $1.utf8.count }
    }
    private var strings: [String] {
        [name, executable, directory, timeout, fixedJSON, formJSON] + fixed.map(\.text)
            + environment.flatMap { [$0.key, $0.value] }
            + fields.flatMap { [$0.key, $0.label, $0.defaultText, $0.minimum, $0.maximum] + $0.choices.map(\.text) }
            + parts.flatMap { [$0.text, $0.lastFieldKey] }
    }
    /// 编码前检查最坏转义；含控制字符的旧固定命令不套用新表单cap，也不分配无界预览。
    var previewByteUpperBound: Int {
        strings.reduce(retainedBytes - textBytes + 1_024) { sum, text in
            sum + text.utf8.reduce(0) { $0 + (($1 < 0x20 || $1 >= 0x80) ? 6 : (($1 == 0x22 || $1 == 0x5c) ? 2 : 1)) }
        }
    }
    // 空字符串也占用UUID行、数组和视图身份；计入预算，避免无限空行绕过文本上限。
    var retainedBytes: Int {
        textBytes + 512 + (fixed.count + environment.count + parts.count) * 256
            + fields.reduce(0) { $0 + 512 + $1.choices.count * 256 }
    }
}

/// 单一草稿真值；无运行答案、文件访问或进程派发。所有UI修改经过plain占位。
@MainActor final class CommandEditorDraft: ObservableObject, Identifiable {
    let id: UUID
    private(set) var commandID: UUID
    let initialDefinition: SavedCommand
    let sourceRunID: UUID?
    private(set) var source: CommandEditorSource
    @Published private(set) var value: CommandEditorValue
    @Published private(set) var preview: String?
    @Published private(set) var notice: LocalizedNotice = .none
    @Published private(set) var errorRow: UUID?
    @Published private(set) var closed = false
    @Published private(set) var pendingMode: CommandArgumentMode?
    var appeared = false
    var onClosed: (@MainActor () -> Void)?
    private var notifiedClosed = false, pendingClose = false
    private(set) var mutationInProgress = false
    private var rejectedInput = false
    let rawLimit: Int
    let budgetBytes: Int
    static func limits(for definition: SavedCommand) throws -> (rawLimit: Int, budgetBytes: Int) {
        // 先扫描原定义，尚未分配UUID行或JSON；Session在据此准入后才构造草稿。
        var bytes = 512
        func add(_ size: Int) throws {
            let result = bytes.addingReportingOverflow(size)
            guard !result.overflow else { throw CommandEditorError.textLimit }; bytes = result.partialValue
        }
        func text(_ value: String) throws { try add(value.utf8.count) }
        try text(definition.name); try text(definition.executable); try text(definition.workingDirectory); try text(String(definition.timeout))
        for argument in definition.arguments { try text(argument); try add(256) }
        for (key, value) in definition.environment { try text(key); try text(value); try add(256) }
        if let form = definition.parameterForm {
            for field in form.fields {
                try add(512); try text(field.id); try text(field.label)
                switch field.kind {
                case .integer(let low, let high): if let low { try text(String(low)) }; if let high { try text(String(high)) }
                case .choice(let values): for value in values { try text(value); try add(256) }
                default: break
                }
                switch field.defaultValue {
                case .text(let value), .choice(let value), .path(let value): try text(value)
                case .integer(let value): try text(String(value))
                case .boolean(let value): try text(value ? "true" : "false")
                case nil: if case .boolean = field.kind { try text("false") }
                }
            }
            for part in form.arguments {
                try add(256)
                switch part {
                case .literal(let value): try text(value)
                case .value(let field): try text(field)
                case .option(let name, let field), .flag(let name, let field): try text(name); try text(field)
                }
            }
        }
        let growth = bytes.multipliedReportingOverflow(by: 2)
        guard !growth.overflow else { throw CommandEditorError.textLimit }
        let rawLimit = max(2 * 1_048_576, growth.partialValue)
        let budget = rawLimit.multipliedReportingOverflow(by: 6), total = budget.partialValue.addingReportingOverflow(131_072)
        guard !budget.overflow, !total.overflow else { throw CommandEditorError.textLimit }
        return (rawLimit, total.partialValue)
    }
    init(_ definition: SavedCommand, source: CommandEditorSource, sourceRunID: UUID? = nil, id: UUID = UUID()) throws {
        let limits = try Self.limits(for: definition)
        self.id = id; initialDefinition = definition; commandID = definition.id; self.source = source; self.sourceRunID = sourceRunID
        rawLimit = limits.rawLimit; budgetBytes = limits.budgetBytes
        value = CommandEditorValue(definition)
    }
    @discardableResult func edit(_ change: (inout CommandEditorValue) -> Void) -> Bool {
        guard !closed, !mutationInProgress else { return false }
        mutationInProgress = true; defer { finishMutation() }
        var next = value; change(&next); return apply(next, rejectingInput: true)
    }
    private func apply(_ input: CommandEditorValue, rejectingInput: Bool = false) -> Bool {
        var next = input
        for index in next.fields.indices {
            let field = next.fields[index]
            if let old = value.fields.first(where: { $0.id == field.id }), old.kind != field.kind, field.hasDefault { next.fields[index].defaultNeedsReview = true }
            if !field.hasDefault { next.fields[index].defaultNeedsReview = false }
        }
        for index in next.parts.indices { if let field = next.fields.first(where: { $0.id == next.parts[index].fieldID }) { next.parts[index].lastFieldKey = field.key } }
        preview = nil; errorRow = nil
        guard next.retainedBytes <= rawLimit else {
            if rejectingInput { rejectedInput = true }
            notice = noticeKey("The editor text limit was reached. The previous draft was kept; shorten your input before saving."); return false
        }
        value = next; rejectedInput = false; notice = .none; return true
    }
    func requestMode(_ mode: CommandArgumentMode) {
        guard !closed, !mutationInProgress, mode != value.mode else { return }
        if (mode == .fixed && !value.fixedAvailable) || (mode == .parameters && !value.formAvailable) {
            mutationInProgress = true; defer { finishMutation() }; pendingMode = mode
        } else { edit { $0.mode = mode } }
    }
    func cancelModeChange() {
        guard !closed, !mutationInProgress else { return }
        mutationInProgress = true; defer { finishMutation() }; pendingMode = nil
    }
    func confirmModeChange() {
        guard let mode = pendingMode, !closed, !mutationInProgress else { return }
        mutationInProgress = true; defer { finishMutation() }
        do {
            var next = value
            if mode == .parameters {
                let form = CommandParameterForm(fields: [], arguments: try value.fixedArguments().map(CommandArgumentPart.literal))
                try form.validate(); _ = try form.resolve([:]); next.loadForm(form)
            } else { next.fixed = []; next.fixedAvailable = true }
            next.mode = mode
            if apply(next) { pendingMode = nil }
        } catch { report(error) }
    }
    func setAdvanced(_ enabled: Bool) {
        guard !closed, !mutationInProgress else { return }
        mutationInProgress = true; defer { finishMutation() }
        do {
            if enabled {
                guard value.previewByteUpperBound <= rawLimit - value.retainedBytes else { throw CommandEditorError.previewLimit }
            }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            var next = value
            if value.mode == .fixed {
                if enabled { next.fixedJSON = String(decoding: try encoder.encode(value.fixedArguments()), as: UTF8.self) }
                else { next.fixed = try value.fixedArguments().map { .init(text: $0) } }
                next.fixedAdvanced = enabled
            } else {
                if enabled { next.formJSON = String(decoding: try encoder.encode(value.form()), as: UTF8.self) }
                else { next.loadForm(try value.form()) }
                next.formAdvanced = enabled
            }
            _ = apply(next)
        } catch { report(error) }
    }
    func confirmDefault(_ id: UUID) {
        guard !closed, !mutationInProgress, let field = value.fields.first(where: { $0.id == id }) else { return }
        mutationInProgress = true; defer { finishMutation() }
        do {
            _ = try field.definition(allowDefaultReview: true)
            var next = value
            if let index = next.fields.firstIndex(where: { $0.id == id }) { next.fields[index].defaultNeedsReview = false }
            _ = apply(next)
        } catch { report(CommandEditorError.field(id)) }
    }
    func showPreview() {
        guard !closed, !mutationInProgress else { return }
        mutationInProgress = true; defer { finishMutation() }
        do {
            guard !rejectedInput else { throw CommandEditorError.textLimit }
            guard value.previewByteUpperBound <= rawLimit else { throw CommandEditorError.previewLimit }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            preview = String(decoding: try encoder.encode(value.definition(id: commandID)), as: UTF8.self); notice = .none; errorRow = nil
        } catch { report(error) }
    }
    func hidePreview() {
        guard !mutationInProgress, !closed else { return }
        mutationInProgress = true; defer { finishMutation() }; preview = nil
    }
    @discardableResult func save(in store: WorkbenchModel) -> Bool {
        guard !closed, !mutationInProgress, store.canCommitCurrentInput else { return false }
        mutationInProgress = true; defer { finishMutation() }
        do {
            guard !rejectedInput else { throw CommandEditorError.textLimit }
            let candidate = try value.definition(id: commandID)
            guard candidate.id == commandID, store.saveCommandDefinition(candidate, source: source) else { notice = store.settingsNoticeMessage; return false }
            close(); return true
        } catch { report(error); return false }
    }
    func copyToNewCommand() {
        guard !closed, !mutationInProgress else { return }
        mutationInProgress = true; defer { finishMutation() }
        let id = UUID(); commandID = id; source = .new(id); preview = nil; notice = noticeKey("This draft now has a new command identity. Choose Save command to save it.")
    }
    func invalidate() {
        guard !closed else { return }
        if mutationInProgress { pendingClose = true; return }
        mutationInProgress = true; defer { finishMutation() }; close()
    }
    private func report(_ error: Error) {
        if case CommandEditorError.field(let id) = error { errorRow = id }
        if case CommandEditorError.part(let id) = error { errorRow = id }
        switch error {
        case CommandEditorError.previewLimit: notice = noticeKey("This definition exceeds the preview display budget. The draft was kept and can still be saved without a preview.")
        case CommandEditorError.formJSON: notice = noticeKey("The parameter JSON is invalid or contains unsupported keys or values. The original text was kept.")
        case CommandEditorError.fixedJSON: notice = noticeKey("Arguments must be a JSON array of strings. The original text was kept.")
        default: notice = noticeKey("Check the command name, paths, timeout, environment, parameter fields and argument bindings. Your input was kept.")
        }
    }
    private func close() { closed = true; preview = nil; pendingMode = nil }
    private func finishMutation() {
        mutationInProgress = false
        if pendingClose { pendingClose = false; if !closed { invalidate() } }
        if closed, !notifiedClosed { notifiedClosed = true; onClosed?() }
    }
}

/// 先限制解析节点和深度，避免少量JSON中的大量空数组／字符串在解码前放大内存。
/// 这里只做无分配边界检查；语法、字段和类型仍由后面的解码及Core验证。
private enum CommandEditorJSONBoundary {
    static func check(_ text: String, strings maximumStrings: Int, containers maximumContainers: Int) throws {
        var inString = false, escaped = false, depth = 0, strings = 0, containers = 0
        for byte in text.utf8 {
            if inString {
                if escaped { escaped = false }
                else if byte == 0x5c { escaped = true }
                else if byte == 0x22 { inString = false }
            } else if byte == 0x22 {
                strings += 1; inString = true
                guard strings <= maximumStrings else { throw CommandEditorError.definition }
            } else if byte == 0x5b || byte == 0x7b {
                containers += 1; depth += 1
                guard containers <= maximumContainers, depth <= 16 else { throw CommandEditorError.definition }
            } else if byte == 0x5d || byte == 0x7d { depth -= 1 }
        }
    }
}

extension WorkbenchModel {
    func commandEditorOrigin(for value: SavedCommand) -> CommandPreparationOrigin? {
        guard configuration.savedCommands.filter({ $0.id == value.id }).count == 1 else { return nil }
        return commandDefinitionRevisions.origin(for: value)
    }
    func commandEditorSourceIsCurrent(_ source: CommandEditorSource, id: UUID) -> Bool {
        switch source {
        case .new(let bound): return bound == id && !configuration.savedCommands.contains { $0.id == id }
        case .saved(let origin):
            guard origin.id == id, let current = configuration.savedCommands.first(where: { $0.id == id }) else { return false }
            return commandEditorOrigin(for: current) == origin
        case .unavailable: return false
        }
    }
    @discardableResult func saveCommandDefinition(_ value: SavedCommand, source: CommandEditorSource) -> Bool {
        guard !configurationMutationInProgress else { return false }
        guard commandEditorSourceIsCurrent(source, id: value.id) else {
            settingsNoticeMessage = noticeKey("This command was removed or changed. Keep this draft and create a new command to save it."); return false
        }
        return saveCommand(value)
    }
}

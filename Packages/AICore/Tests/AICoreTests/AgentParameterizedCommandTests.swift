import Foundation
import Testing
import AICore
@testable import AgentCore
import ExecutionCore

private actor ParameterApprovalRecorder {
    private var values: [AgentToolApproval] = []
    func accept(_ value: AgentToolApproval) -> Bool { values.append(value); return true }
    func proposals() -> [AgentToolApproval] { values }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct AgentParameterizedCommandTests {
    @Test func preparedToolHasEmptySchemaExactReviewAndRejectsModelArgvChanges() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeyDock-Synthetic-PreparedAgent-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("never-created")
        let answer = "$(/usr/bin/touch '" + marker.path + "') ; \"quote\" * e\u{301}"
        let command = SavedCommand(name: "Synthetic parameter tool", executable: "/usr/bin/printf", workingDirectory: directory.path,
            parameterForm: .init(fields: [.init(id: "text", label: "Text", kind: .text)], arguments: [.literal("%s"), .value(field: "text")]))
        let prepared = try PreparedCommandInvocation.prepare(command, answers: ["text": .value(.text(answer))])
        let journal = try InvocationStore(directory: directory.appendingPathComponent("receipts")), approvals = ParameterApprovalRecorder()
        let runner = ProcessRunner()
        #expect(throws: AgentToolError.invalidDefinition) { try SavedCommandAITool.make(command: command, resourceFingerprint: "synthetic", runner: runner) }
        let tool = try SavedCommandAITool.make(prepared: prepared, resourceFingerprint: "synthetic-exact-resource", runner: runner)
        let expectedSummary = command.executable + " " + ["%s", answer].map { String(reflecting: $0) }.joined(separator: " ") + "\n" + command.workingDirectory
        #expect(Data(tool.approvalSummary.utf8) == Data(expectedSummary.utf8))
        #expect(tool.definition.parameters["properties"] == .object([:]) && tool.definition.parameters["additionalProperties"] == .bool(false))
        let broker = try ScopedToolBroker(runID: UUID(), tools: [tool], journal: journal) { await approvals.accept($0) }
        do {
            await #expect(throws: (any Error).self) {
                try await broker.invoke(.init(id: "forbidden", name: tool.definition.name, arguments: "{\"text\":\"model override\"}"), allowed: [tool.definition.name])
            }
            let beforeReceipts = await journal.list(), beforeApprovals = await approvals.proposals()
            #expect(beforeReceipts.isEmpty && beforeApprovals.isEmpty)
            let result = try await broker.invoke(.init(id: "approved", name: tool.definition.name, arguments: "{}"), allowed: [tool.definition.name])
            await broker.close(cancel: false)
            #expect(result == answer && !FileManager.default.fileExists(atPath: marker.path))
            let proposal = try #require(await approvals.proposals().first)
            let prefix = Data((expectedSummary + "\n").utf8), full = Data(proposal.summary.utf8)
            #expect(full.starts(with: prefix))
            let modelArguments = try JSONDecoder().decode([String: JSONValue].self, from: Data(full.dropFirst(prefix.count)))
            #expect(modelArguments.isEmpty)
            #expect(await journal.list().first?.state == .succeeded)
            let bytes = try Data(contentsOf: directory.appendingPathComponent("receipts/invocations.json"))
            #expect(!String(decoding: bytes, as: UTF8.self).contains(answer) && !String(decoding: bytes, as: UTF8.self).contains("model override"))
        } catch { await broker.close(cancel: true); throw error }
    }

    @Test func summaryBudgetChecksEscapedArgvWhileFixedCommandConstructionKeepsItsContract() throws {
        let value = String(repeating: "\u{1}", count: ScopedToolBroker.maximumApprovalSummaryBytes / 2)
        let fixed = SavedCommand(name: "Synthetic fixed summary", executable: "/usr/bin/printf", arguments: ["%s", value],
                                 workingDirectory: FileManager.default.temporaryDirectory.path)
        let runner = ProcessRunner()
        let fixedTool = try SavedCommandAITool.make(command: fixed, resourceFingerprint: "synthetic-fixed", runner: runner)
        #expect(fixedTool.approvalSummary.utf8.count > ScopedToolBroker.maximumApprovalSummaryBytes)
        let parameterized = SavedCommand(name: "Synthetic typed summary", executable: fixed.executable, workingDirectory: fixed.workingDirectory,
            parameterForm: .init(fields: [.init(id: "text", label: "Text", kind: .text)], arguments: [.literal("%s"), .value(field: "text")]))
        let prepared = try PreparedCommandInvocation.prepare(parameterized, answers: ["text": .value(.text(value))])
        #expect(prepared.execution.arguments.reduce(0) { $0 + $1.utf8.count } < CommandParameterForm.maximumArgumentBytes)
        #expect(throws: CommandParameterError.argumentsTooLarge) {
            try SavedCommandAITool.make(prepared: prepared, resourceFingerprint: "synthetic-typed", runner: runner)
        }
    }
}

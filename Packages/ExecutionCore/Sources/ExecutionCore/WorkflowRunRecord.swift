import Foundation

/// 有序、无正文的事实；running是已保存的派发意图，不能作为重放指令。
public struct WorkflowStepFact: Codable, Sendable, Equatable {
    public enum Phase: String, Codable, Sendable { case running, succeeded, failed, cancelled, timedOut, unknown }
    public let sequence: Int
    public let stepIndex: Int
    public let stepID: UUID
    public let childInvocationID: UUID?
    public let phase: Phase
    public let inputBytes: Int
    public let outputBytes: Int
    public let totalOutputBytes: Int
    public let reason: String?
    public init(sequence: Int, stepIndex: Int, stepID: UUID, childInvocationID: UUID?, phase: Phase,
                inputBytes: Int, outputBytes: Int, totalOutputBytes: Int, reason: String?) {
        self.sequence = sequence; self.stepIndex = stepIndex; self.stepID = stepID
        self.childInvocationID = childInvocationID; self.phase = phase; self.inputBytes = inputBytes
        self.outputBytes = outputBytes; self.totalOutputBytes = totalOutputBytes; self.reason = reason
    }
}

public struct WorkflowRunRecord: Codable, Sendable, Equatable {
    public let policyVersion: Int
    public let definitionID: UUID
    public let definitionVersion: Int
    public let stepIDs: [UUID]
    public let externalStepIndices: [Int]
    public private(set) var facts: [WorkflowStepFact]
    public init(definitionID: UUID, definitionVersion: Int, stepIDs: [UUID], externalStepIndices: [Int]) {
        policyVersion = 1; self.definitionID = definitionID; self.definitionVersion = definitionVersion
        self.stepIDs = stepIDs; self.externalStepIndices = externalStepIndices; facts = []
    }
    /// begin预留全部步骤事实的空间，每次写入消耗该预留；finish另有通用预留。
    var remainingReservedBytes: Int {
        max(0, 2_048 + stepIDs.count * 1_024 - ((try? JSONEncoder().encode(self).count) ?? 0))
    }
    public func appending(_ fact: WorkflowStepFact) throws -> Self {
        var next = self; next.facts.append(fact)
        guard next.isValid else { throw InvocationStoreError.invalidMetadata }
        return next
    }
    public var isValid: Bool {
        guard policyVersion == 1, definitionVersion > 0, (1...100).contains(stepIDs.count),
              Set(stepIDs).count == stepIDs.count, externalStepIndices == externalStepIndices.sorted(),
              Set(externalStepIndices).count == externalStepIndices.count,
              externalStepIndices.allSatisfy({ stepIDs.indices.contains($0) }), facts.count <= 2 * stepIDs.count else { return false }
        let reasons: Set<String> = ["inputLimit","outputLimit","hostFailed","hostCancelled","hostUnknown","hostThrew","cancelled","wallTimeout"]
        var previous: WorkflowStepFact?
        var children: Set<UUID> = []
        for (sequence, fact) in facts.enumerated() {
            guard fact.sequence == sequence, stepIDs.indices.contains(fact.stepIndex), stepIDs[fact.stepIndex] == fact.stepID,
                  (0...4_194_304).contains(fact.inputBytes), (0...4_194_304).contains(fact.outputBytes),
                  (0...4_194_304).contains(fact.totalOutputBytes),
                  fact.reason.map(reasons.contains) != false else { return false }
            if fact.inputBytes > 1_048_576 && !(fact.phase == .failed && fact.reason == "inputLimit") { return false }
            if let previous, previous.stepIndex == fact.stepIndex {
                guard previous.phase == .running, fact.phase != .running, previous.childInvocationID == fact.childInvocationID,
                      previous.inputBytes == fact.inputBytes,
                      fact.totalOutputBytes == previous.totalOutputBytes + fact.outputBytes else { return false }
            } else {
                guard fact.stepIndex == (previous.map { $0.stepIndex + 1 } ?? 0),
                      previous == nil || previous?.phase == .succeeded,
                      fact.outputBytes == 0, fact.totalOutputBytes == (previous?.totalOutputBytes ?? 0) else { return false }
                // 输入超限在任何派发意图之前失败；其计数可超过通常单步上限。
                guard fact.phase == .running || (fact.phase == .failed && fact.reason == "inputLimit" && fact.childInvocationID == nil) else { return false }
                if fact.phase == .running {
                    guard (fact.childInvocationID != nil) == externalStepIndices.contains(fact.stepIndex) else { return false }
                    if let child = fact.childInvocationID { guard children.insert(child).inserted else { return false } }
                }
            }
            if fact.phase == .running || fact.phase == .succeeded { guard fact.reason == nil else { return false } }
            switch fact.phase {
            case .running, .succeeded: break
            case .failed: guard ["inputLimit", "outputLimit", "hostFailed"].contains(fact.reason ?? "") else { return false }
            case .cancelled: guard ["cancelled", "hostCancelled"].contains(fact.reason ?? "") else { return false }
            case .timedOut: guard fact.reason == "wallTimeout" else { return false }
            case .unknown: guard ["hostThrew", "hostUnknown", "cancelled", "wallTimeout"].contains(fact.reason ?? "") else { return false }
            }
            previous = fact
        }
        return true
    }
    public func validate(definition: RunDefinitionReference?) throws {
        guard isValid else { throw InvocationStoreError.invalidMetadata }
        if let definition {
            guard definition.kind == .workflow, definition.definitionID == definitionID,
                  definition.definitionVersion == definitionVersion else { throw InvocationStoreError.invalidMetadata }
        }
    }
    var completedAllSteps: Bool { facts.last?.phase == .succeeded && facts.last?.stepIndex == stepIDs.count - 1 }
}

/// 未保存工作流也需要出生围栏，但不会因此取得保存定义的新尝试权限。
public struct WorkflowRunWriteTicket: Sendable {
    let invocationID: UUID
    let storeIdentity: UUID
    let birth: UUID
}

public struct WorkflowRecordedStep: Identifiable, Sendable, Equatable {
    public enum State: String, Sendable { case notStarted, running, succeeded, failed, cancelled, timedOut, unknown }
    public let id: UUID
    public let index: Int
    public let state: State
    public let childInvocationID: UUID?
    public let linkedActionState: State?
    init(id: UUID, index: Int, state: State, childInvocationID: UUID?, linkedActionState: State? = nil) {
        self.id = id; self.index = index; self.state = state
        self.childInvocationID = childInvocationID; self.linkedActionState = linkedActionState
    }
}
extension WorkflowRunRecord {
    /// 仅核对准确child；不通过名称、时间、顺序或“最新一个”推断执行成功。
    public func recordedSteps(parentID: UUID, active: Bool, children: [InvocationReceipt] = []) -> [WorkflowRecordedStep] {
        stepIDs.enumerated().map { index, id in
            guard let fact = facts.last(where: { $0.stepIndex == index }) else {
                return .init(id: id, index: index, state: .notStarted, childInvocationID: nil)
            }
            var state = WorkflowRecordedStep.State(rawValue: fact.phase.rawValue) ?? .unknown
            var linkedActionState: WorkflowRecordedStep.State?
            if fact.phase == .running && !active {
                state = .unknown
                if let childID = fact.childInvocationID {
                    let matches = children.filter { $0.id == childID && $0.commandID == "keydock.workflow-run." + parentID.uuidString && $0.commandVersion == definitionVersion }
                    if matches.count == 1, let child = matches.first {
                        // child成功仅证明动作完成，不证明Runner的输出预算／步骤终态已保存。
                        if child.state == .succeeded && child.message == "workflow.step.succeeded" { linkedActionState = .succeeded }
                        if child.state == .failed && child.message == "workflow.step.failed" { linkedActionState = .failed }
                        if child.state == .cancelled && ["workflow.step.cancelled", "workflow.stepNotDispatched"].contains(child.message) { linkedActionState = .cancelled }
                    }
                }
            }
            return .init(id: id, index: index, state: state, childInvocationID: fact.childInvocationID, linkedActionState: linkedActionState)
        }
    }
}

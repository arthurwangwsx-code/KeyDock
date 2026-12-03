import Foundation
import Testing
@testable import AutomationCore

private enum SyntheticCheckpointFailure: Error { case injected }
private actor WorkflowPersistenceProbe {
    var saved: [WorkflowCheckpoint] = []
    var requests: [WorkflowHostRequest] = []
    func save(_ checkpoint: WorkflowCheckpoint) { saved.append(checkpoint) }
    func invoke(_ request: WorkflowHostRequest) -> WorkflowHostResult {
        let intent = saved.last
        #expect(intent?.phase == .running && intent?.childInvocationID == request.invocationID)
        #expect(intent?.stepID == request.stepID)
        requests.append(request)
        return .init(outcome: .succeeded, output: "Synthetic")
    }
    func counts() -> (Int, Int) { (saved.count, requests.count) }
}
@Suite struct WorkflowPersistenceTests {
    private func plan(timeout: TimeInterval = 5) throws -> WorkflowPlan {
        let command = UUID()
        return try WorkflowCompiler.compile(.init(name: "Synthetic durability", steps: [
            .init(operation: .savedCommand(command)), .init(operation: .savedCommand(command))
        ]), availableCommandIDs: [command], availableAIActionIDs: [], limits: .init(wallTimeout: timeout))
    }
    @Test func intentAndTerminalBarriersPrecedeDispatchAndNextStep() async throws {
        let probe = WorkflowPersistenceProbe()
        let result = await WorkflowRunner.run(try plan(), input: "Synthetic", host: { await probe.invoke($0) },
            persistence: .init { await probe.save($0) })
        #expect(result.outcome == .succeeded && result.completedSteps == 2)
        let counts = await probe.counts()
        #expect(counts.0 == 4 && counts.1 == 2)
        #expect(result.checkpoints[0].childInvocationID == result.checkpoints[1].childInvocationID)
        #expect(result.checkpoints[0].childInvocationID != result.checkpoints[2].childInvocationID)
    }
    @Test(arguments: [0, 1]) func failedPersistenceNeverDispatchesOrAdvances(failingSequence: Int) async throws {
        let probe = WorkflowPersistenceProbe()
        let result = await WorkflowRunner.run(try plan(), input: "Synthetic", host: { await probe.invoke($0) },
            persistence: .init { checkpoint in
                if checkpoint.sequence == failingSequence { throw SyntheticCheckpointFailure.injected }
                await probe.save(checkpoint)
            })
        #expect(result.reason == .checkpointPersistence && result.completedSteps == 0)
        let counts = await probe.counts()
        #expect(counts.1 == failingSequence && counts.0 == failingSequence)
        #expect(result.hasUncertainHostOutcome == (failingSequence == 1))
        #expect(result.outcome == (failingSequence == 1 ? .unknown : .failed))
    }
    @Test func deadlineDuringIntentPersistenceStillPreventsHost() async throws {
        let probe = WorkflowPersistenceProbe()
        let result = await WorkflowRunner.run(try plan(timeout: 0.01), input: "Synthetic", host: { await probe.invoke($0) },
            persistence: .init { checkpoint in
                if checkpoint.sequence == 0 { try await Task.sleep(for: .milliseconds(50)) }
                await probe.save(checkpoint)
            })
        let counts = await probe.counts()
        #expect(result.outcome == .timedOut && result.reason == .wallTimeout && counts.1 == 0)
    }
    @Test func cancellationDuringIntentPersistenceDoesNotBecomeOrdinaryFailure() async throws {
        let probe = WorkflowPersistenceProbe(), compiled = try plan()
        let task = Task {
            await WorkflowRunner.run(compiled, input: "Synthetic", host: { await probe.invoke($0) },
                persistence: .init { checkpoint in
                    await probe.save(checkpoint)
                    try await Task.sleep(for: .seconds(5))
                })
        }
        while await probe.counts().0 == 0 { await Task.yield() }
        task.cancel()
        let result = await task.value, counts = await probe.counts()
        #expect(result.outcome == .cancelled && result.reason == .cancelled && counts.1 == 0)
    }
}

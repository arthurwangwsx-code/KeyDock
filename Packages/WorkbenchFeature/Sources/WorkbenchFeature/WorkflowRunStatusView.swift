import SwiftUI
import ExecutionCore
import KeyDockUI

struct WorkflowRunStatusView: View {
    let steps: [WorkflowRecordedStep]
    let language: String
    var body: some View {
        let _ = language
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Workflow steps")).font(.caption.weight(.semibold))
            ForEach(steps) { step in
                HStack(alignment: .firstTextBaseline) {
                    Text(L("Step") + " \(step.index + 1)")
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(title(step.state))
                        if let linked = step.linkedActionState { Text(L("Linked action") + ": " + title(linked)) }
                    }.foregroundStyle(.primary)
                }.font(.callout).accessibilityElement(children: .combine)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .modifier(KDReadingSurface())
        .accessibilityElement(children: .contain)
    }
    private func title(_ state: WorkflowRecordedStep.State) -> String {
        switch state {
        case .notStarted: L("Not started")
        case .running: L("Running")
        case .succeeded: L("Completed")
        case .failed: L("Failed")
        case .cancelled: L("Cancelled")
        case .timedOut: L("Timed out")
        case .unknown: L("Interrupted / unknown outcome")
        }
    }
}

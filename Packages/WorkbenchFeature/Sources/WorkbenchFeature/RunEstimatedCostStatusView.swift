import SwiftUI
import ExecutionCore
import KeyDockUI

struct RunEstimatedCostStatusView: View {
    let snapshot: RunEstimatedCostBudget
    let language: String
    private var stateTitle: String {
        switch snapshot.status {
        case .awaitingUsage: L("Waiting for this request's final usage")
        case .verified: L("Estimated cost verified for completed requests")
        case .thresholdReached: L("Estimated cost threshold reached")
        case .usageUnavailable: L("Estimated cost could not be verified")
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L("Estimated cost threshold") + ": " + snapshot.limit.currency + " " + snapshot.limit.maximumAmount, systemImage: "gauge")
                .fontWeight(.semibold).monospacedDigit()
            Text(L("Known estimated cost") + ": " + (snapshot.knownAmount.map { snapshot.limit.currency + " " + $0 } ?? L("Unknown"))).monospacedDigit()
            Label(stateTitle, systemImage: snapshot.status == .verified ? "checkmark.circle" : (snapshot.status == .awaitingUsage ? "hourglass" : "pause.circle"))
                .fontWeight(.medium)
            if snapshot.status == .usageUnavailable {
                Text(L("Known cost may be partial. It is not a remaining quota.")).font(.caption).foregroundStyle(.secondary)
            }
            Text(L("The rate was frozen for this run. This threshold stops later work after usage is reported; it does not cap your provider's bill."))
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: 720, alignment: .leading)
        }.font(.callout).foregroundStyle(.primary).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .modifier(KDReadingSurface()).accessibilityElement(children: .combine)
    }
}

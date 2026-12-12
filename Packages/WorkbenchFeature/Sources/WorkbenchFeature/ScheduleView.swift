import SwiftUI
import AutomationCore

struct SchedulePanel: View {
    @Environment(\.timeZone) private var displayTimeZone
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var workspace: WorkspaceSession
    @ObservedObject var editor: ScheduleEditorSession
    var body: some View {
        Section(L("Schedules")) {
            Text(L("Schedules use saved workflows. Unsaved workflow edits do not affect a schedule.")).font(.callout)
            Text(L("Runs only while KeyDock is open. Missed times after sleep merge into one run. Interactive steps and dynamic command arguments cannot run unattended. Changed commands or AI targets require a new approval.")).font(.caption).foregroundStyle(.secondary)
            if store.schedules.isEmpty { Text(L("No schedules yet")).foregroundStyle(.secondary) }
            ForEach(store.schedules) { value in
                VStack(alignment: .leading, spacing: 8) {
                    Text(value.definition.name).font(.headline).accessibilityAddTraits(.isHeader)
                    ViewThatFits(in: .horizontal) {
                        HStack { scheduleActions(value) }
                        VStack(alignment: .leading) { scheduleActions(value) }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(L("Next run")); Text(value.nextFireAt, style: .date); Text(value.nextFireAt, style: .time)
                        }
                        Text(L("Displayed time zone") + ": " + displayTimeZone.identifier).foregroundStyle(.secondary)
                    }.font(.caption).accessibilityElement(children: .combine)
                    if value.activeAttempt != nil { Text(L("Running")).foregroundStyle(.secondary) }
                    if let last = value.lastAttempt { Text(outcome(last.outcome)).font(.caption).foregroundStyle(.secondary) }
                    if value.reviewRequired { Button(L("I checked the unknown result")) { beginReview(value, kind: .acknowledge) } }
                }
            }
        }.disabled(store.scheduleBusy || editor.isSaving || workspace.hasPendingOrDismissingModal)
        Section(editor.editing == nil ? L("New schedule") : L("Edit schedule")) {
            TextField(L("Schedule name"), text: $editor.name)
            Picker(L("Workflow"), selection: $editor.workflowID) {
                Text(L("Choose a workflow")).tag(Optional<UUID>.none)
                if let id = editor.workflowID, !store.configuration.workflows.contains(where: { $0.id == id }) {
                    Text(L("Unavailable workflow")).tag(Optional(id))
                }
                ForEach(store.configuration.workflows) { Text($0.name).tag(Optional($0.id)) }
            }
            Toggle(L("Daily at a local time"), isOn: $editor.daily)
            if editor.daily {
                Stepper(String(format: L("Hour: %d"), editor.hour), value: $editor.hour, in: 0...23)
                Stepper(String(format: L("Minute: %d"), editor.minute), value: $editor.minute, in: 0...59)
                TextField(L("Time zone identifier"), text: $editor.timeZone)
            } else { Stepper(String(format: L("Every %d minutes"), editor.minutes), value: $editor.minutes, in: 1...10_080) }
            Button(L("Save disabled schedule")) { store.performUserInputAction { editor.save(in: store) } }
                .disabled(editor.workflowID == nil || editor.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if editor.editing != nil { Button(L("Cancel editing")) { editor.cancelEditing() } }
        }.disabled(store.scheduleBusy || editor.isSaving || workspace.hasPendingOrDismissingModal)
    }
    @ViewBuilder private func scheduleActions(_ value: ScheduleSnapshot) -> some View {
            if value.definition.enabled && !store.scheduleSuspended.contains(value.id) {
                Button(L("Disable")) { editor.disable(value, in: store) }.accessibilityLabel(L("Disable") + " · " + value.definition.name)
            } else {
                Button(L("Review and enable")) {
                    guard !workspace.hasPendingOrDismissingModal else { return }
                    if let hash = try? store.scheduleFingerprint(value.definition.workflowID) {
                        beginReview(value, kind: .enable(fingerprint: hash, text: store.scheduleReview(value.definition.workflowID)))
                    } else { store.workspaceNoticeMessage = noticeKey("This workflow is unavailable for unattended execution. Check its steps and AI configuration.") }
                }.disabled(value.reviewRequired)
            }
            Button(L("Edit")) { editor.edit(value) }.accessibilityLabel(L("Edit") + " · " + value.definition.name)
            Button(L("Remove"), role: .destructive) { beginReview(value, kind: .remove) }.accessibilityLabel(L("Remove") + " · " + value.definition.name)
    }
    private func beginReview(_ value: ScheduleSnapshot, kind: ScheduleReviewPresentation.Kind) {
        guard !store.isShuttingDown, !workspace.hasPendingOrDismissingModal else { return }
        editor.present(value, kind: kind)
    }
    private func outcome(_ value: ScheduleAttemptOutcome?) -> String {
        switch value { case .succeeded: L("Completed"); case .failed: L("Failed"); case .cancelled: L("Cancelled"); default: L("Interrupted / unknown outcome") }
    }
}

/// 呈现host常驻Workspace根，不随Run／Edit／Schedules的内容分支销毁。
struct ScheduleReviewRoot: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var editor: ScheduleEditorSession
    var body: some View {
        if let review = editor.review { ScheduleReviewSheetHost(store: store, editor: editor, review: review).id(review.id) }
    }
}
private struct ScheduleReviewSheetHost: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var editor: ScheduleEditorSession
    @ObservedObject var review: ScheduleReviewPresentation
    @State private var presented = false
    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .sheet(isPresented: Binding(get: { presented && !review.closed }, set: { value in
                if !value { editor.cancelReview(review.id) }; presented = value
            }), onDismiss: { editor.didDismiss(review.id) }) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(title).font(.title2).accessibilityAddTraits(.isHeader)
                    Text(review.snapshot.definition.name).font(.headline).textSelection(.enabled)
                    if case .enable(_, let text) = review.kind {
                        Text(L("This saved workflow may launch commands and send its input or output to the displayed AI service without another prompt at each scheduled time. Review every command and destination."))
                        ReadOnlyTextPreview(text: text, accessibilityLabel: L("Schedule review")).frame(height: 220)
                    }
                    HStack {
                        Button(L("Cancel")) { editor.cancelReview(review.id) }.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button(actionTitle, role: isRemoval ? .destructive : nil) { editor.confirm(review.id, in: store) }.disabled(store.scheduleBusy || store.isShuttingDown)
                    }
                }.padding(24).frame(width: 580).onAppear { review.appeared = true }
            }
            .onAppear { if !review.closed { presented = true } else { editor.didDismiss(review.id) } }
            .onChange(of: review.closed) { _, value in if value { presented = false } }
    }
    private var title: String { switch review.kind { case .enable: L("Approve unattended workflow"); case .remove: L("Remove this schedule?"); case .acknowledge: L("Confirm that you checked any effects. This does not retry the unknown run.") } }
    private var actionTitle: String { switch review.kind { case .enable: L("Enable schedule"); case .remove: L("Remove"); case .acknowledge: L("Confirm review") } }
    private var isRemoval: Bool { if case .remove = review.kind { true } else { false } }
}

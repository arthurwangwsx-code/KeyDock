import SwiftUI
import ExecutionCore
import KeyDockUI

struct AutomationAttemptParametersView: View {
    @ObservedObject var store: WorkbenchModel
    @ObservedObject var presentation: AttemptPreparationPresentation
    let reviewID: UUID
    let groups: [AutomationParameterGroup]
    @State private var drafts = AutomationParameterDraftCollection()

    private func accepts(_ group: AutomationParameterGroup) -> Bool {
        !presentation.isReading && !presentation.isSubmitting && !presentation.shouldDismiss &&
        presentation.review?.id == reviewID &&
        presentation.review?.automationParameters.contains { $0.id == group.id && $0.definitionFingerprint == group.definitionFingerprint } == true
    }
    private func synchronize() {
        guard presentation.review?.id == reviewID else { return }
        // 先关闭提交门；Published通知重入不能在逐字段同步中消费半份新答案。
        presentation.setAutomationInputValid(false)
        var valid = !drafts.choosingPath
        for group in groups {
            if !accepts(group) || drafts.needsReview(group) { valid = false; continue }
            for field in group.fields {
                let input = drafts.input(field, group: group)
                let answer: CommandParameterAnswer?
                switch input.mode {
                case .useDefault: answer = nil
                case .omit: answer = .omit
                case .custom: answer = (try? field.parse(input.text)).map { .value($0) }
                }
                if drafts.invalid(field, group: group) { valid = false }
                if !presentation.editAutomationAnswer(groupID: group.id, fieldID: field.id, answer: answer,
                    definitionFingerprint: group.definitionFingerprint, in: store) { valid = false }
            }
        }
        presentation.setAutomationInputValid(valid)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Parameters for this run")).font(.headline)
            Text(L("Fill this attempt's parameters again. Previous values and output are never loaded into this form.")).font(.caption).foregroundStyle(.secondary)
            Text(L("Saved defaults come from the current command definition.")).font(.caption).foregroundStyle(.secondary)
            AutomationParameterFieldsView(groups: groups, drafts: $drafts, acceptsGroup: accepts, didChange: synchronize)
            Text(L("Each parameterized command requires approval of its exact arguments before execution.")).font(.caption).foregroundStyle(.secondary)
        }.disabled(presentation.isReading || presentation.isSubmitting || presentation.shouldDismiss)
            .onAppear(perform: synchronize)
            .onDisappear { if presentation.review?.id == reviewID { presentation.setAutomationInputValid(false) } }
    }
}

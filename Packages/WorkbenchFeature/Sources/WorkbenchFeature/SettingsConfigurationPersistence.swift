import Foundation
import ExecutionCore

enum ConfigurationPublicationError: Error { case changed }

extension WorkbenchModel {
    /// 工作区提交共用设置事务，同时把失败反馈留在发起操作的窗口。
    @discardableResult func commitWorkspaceConfiguration(_ next: AppConfiguration) -> Bool {
        guard let mutation = beginConfigurationMutation() else { return false }
        defer { endConfigurationMutation(mutation) }
        let saved = commitSettingsConfigurationOwned(next, mutation: mutation)
        workspaceNoticeMessage = saved ? .none : settingsNoticeMessage
        return saved
    }

    /// 先持久化候选，成功后才更新界面；写入后抛错也补偿旧文件。
    @discardableResult func commitSettingsConfiguration(_ input: AppConfiguration) -> Bool {
        guard let mutation = beginConfigurationMutation() else { return false }
        defer { endConfigurationMutation(mutation) }
        return commitSettingsConfigurationOwned(input, mutation: mutation)
    }

    private func commitSettingsConfigurationOwned(_ input: AppConfiguration, mutation: ConfigurationMutationToken) -> Bool {
        if isDesktopReview { return commitDesktopReviewConfiguration(input, mutation: mutation) }
        let generation = configurationExportGeneration
        let next: AppConfiguration
        do { next = try preparedApplicationActionConfiguration(preparedAIConfiguration(input)) }
        catch { settingsNoticeMessage = noticeKey("Application actions changed or remain unconfirmed. Restart and review their source before changing them."); return false }
        guard !isShuttingDown else { settingsNoticeMessage = noticeKey("KeyDock is quitting. No new action was started."); return false }
        let url = directory.appendingPathComponent("configuration.json")
        do {
            let snapshot: ConfigurationSnapshot = FileManager.default.fileExists(atPath: url.path)
                ? .bytes(try Data(contentsOf: url)) : .absent
            do {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try configurationDirectoryIdentity?.validateCurrent()
                try configurationWriter(encoder.encode(next), url)
                try validatePreparedApplicationActionConfiguration(next)
                guard configurationExportGeneration == generation else { throw ConfigurationPublicationError.changed }
                try publishConfiguration(next, mutation: mutation)
            } catch {
                do { try restoreConfiguration(snapshot, at: url) }
                catch { settingsNoticeMessage = noticeKey("Settings could not be saved and the previous file could not be restored. Check settings before restarting."); return false }
                throw error
            }
            applyConfigurationEffects(); settingsNoticeMessage = .none
            return true
        } catch { settingsNoticeMessage = noticeKey("Configuration could not be saved"); return false }
    }
}

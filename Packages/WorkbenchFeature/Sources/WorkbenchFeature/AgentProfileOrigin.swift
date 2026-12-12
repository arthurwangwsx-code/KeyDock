import Foundation
import AgentCore

/// 仅进程内编辑／删除身份，不写入配置、授权或在途运行合同。
struct AgentProfileOrigin: Equatable {
    let id: UUID
    let generation: UUID
    let fingerprint: String
}

enum AgentProfileEditorSource {
    case new(UUID), saved(AgentProfileOrigin), unavailable
}

struct AgentProfileRemovalReview {
    let profile: AgentDefinition
    let origin: AgentProfileOrigin
}

struct AgentProfileRevisions {
    private var entries: [UUID: AgentProfileOrigin] = [:]

    init(profiles: [AgentDefinition] = []) { reconcile(profiles) }

    mutating func reconcile(_ profiles: [AgentDefinition]) {
        let grouped = Dictionary(grouping: profiles, by: \.id)
        var next: [UUID: AgentProfileOrigin] = [:]
        for (id, matches) in grouped {
            guard matches.count == 1, let fingerprint = RunDefinitionFingerprint.agentEditFingerprint(matches[0]) else { continue }
            if let old = entries[id], old.fingerprint == fingerprint { next[id] = old }
            else { next[id] = .init(id: id, generation: UUID(), fingerprint: fingerprint) }
        }
        entries = next
    }

    func origin(for profile: AgentDefinition) -> AgentProfileOrigin? {
        guard let entry = entries[profile.id],
              RunDefinitionFingerprint.agentEditFingerprint(profile) == entry.fingerprint else { return nil }
        return entry
    }
}

extension WorkbenchModel {
    func agentProfileOrigin(for profile: AgentDefinition) -> AgentProfileOrigin? {
        guard configuration.agents.filter({ $0.id == profile.id }).count == 1 else { return nil }
        return agentProfileRevisions.origin(for: profile)
    }

    func isCurrentAgentProfileOrigin(_ origin: AgentProfileOrigin) -> Bool {
        guard let current = configuration.agents.first(where: { $0.id == origin.id }) else { return false }
        return agentProfileOrigin(for: current) == origin
    }

    @discardableResult func saveAgentProfile(_ draft: AgentDefinition, source: AgentProfileEditorSource) -> Bool {
        guard !configurationMutationInProgress else { return false }
        let matches: Bool
        switch source {
        case .new(let id): matches = id == draft.id && !configuration.agents.contains { $0.id == id }
        case .saved(let origin): matches = origin.id == draft.id && isCurrentAgentProfileOrigin(origin)
        case .unavailable: matches = false
        }
        guard matches else {
            workspaceNoticeMessage = noticeKey("This Agent profile was removed or changed. Your draft was kept. Save it as a new profile or select the current version.")
            return false
        }
        return saveAgent(draft)
    }

    @discardableResult func removeAgentProfile(_ review: AgentProfileRemovalReview) -> Bool {
        guard !configurationMutationInProgress else { return false }
        guard review.profile.id == review.origin.id, isCurrentAgentProfileOrigin(review.origin),
              agentProfileOrigin(for: review.profile) == review.origin else {
            workspaceNoticeMessage = noticeKey("This Agent profile changed. Review its current version before removing it.")
            return false
        }
        return removeAgent(review.origin.id)
    }
}

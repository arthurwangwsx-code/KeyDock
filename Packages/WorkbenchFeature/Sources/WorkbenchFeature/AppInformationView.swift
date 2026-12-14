import SwiftUI
import KeyDockUI

public struct AppInformationView: View {
    @ObservedObject private var session: AppInformationSession
    private let close: @MainActor () -> Void
    public init(session: AppInformationSession, close: @escaping @MainActor () -> Void) {
        self.session = session; self.close = close
    }
    public var body: some View {
        let _ = session.languageRevision
        VStack(alignment: .leading, spacing: 0) {
            Text(session.topic.title).font(.title2.bold()).accessibilityAddTraits(.isHeader).padding(20)
            Divider()
            if session.topic == .license {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("The original license text bundled with this app is shown below.")).font(.callout).foregroundStyle(.secondary)
                    if case .loaded(.some(.license(let text))) = session.state {
                        ReadOnlyTextPreview(text: text, accessibilityLabel: session.topic.title)
                    } else { resourceState }
                }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(AppInformationContent.sections(for: session.topic), id: \.id) { section in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                                Text(section.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if session.topic == .help {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(L("This build")).font(.headline).accessibilityAddTraits(.isHeader)
                                if case .loaded(.some(.build(let metadata))) = session.state {
                                    LabeledContent(L("Version"), value: metadata.version + " (" + metadata.buildNumber + ")")
                                    LabeledContent(L("Build profile"), value: metadata.profile)
                                    LabeledContent(L("Architecture"), value: metadata.architecture)
                                    LabeledContent(L("Source commit")) { Text(metadata.commit).textSelection(.enabled).font(.caption.monospaced()).fixedSize(horizontal: false, vertical: true) }
                                    Text(metadata.dirty ? L("Built with uncommitted source changes.") : L("Built from committed source."))
                                    Text(L("Build information describes this app's source. It does not certify signing, notarization or product acceptance.")).font(.caption).foregroundStyle(.secondary)
                                } else { resourceState }
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Support, feedback and privacy requests")).font(.headline).accessibilityAddTraits(.isHeader)
                            Link("arthur.wang.wsx@gmail.com", destination: URL(string: "mailto:arthur.wang.wsx@gmail.com")!)
                            Text(L("Include the app version and steps to reproduce. Review any attachment before sending personal content.")).font(.callout).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: 720, alignment: .leading).padding(20).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Divider()
            HStack {
                Text(session.version.label ?? L("Version unavailable")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Spacer()
                Button(L("Close"), action: close).keyboardShortcut(.cancelAction)
            }.padding(16)
        }.background(Color(nsColor: .textBackgroundColor)).environment(\.locale, KDLocalizer.locale)
    }
    @ViewBuilder private var resourceState: some View {
        switch session.state {
        case .loading: ProgressView(L("Loading bundled information…"))
        case .failed:
            Text(session.topic == .license ? L("The bundled license could not be read. No online replacement was loaded.") : L("Build information is missing, unsupported or inconsistent with this app."))
            Button(L("Retry")) { session.retry() }
        default: EmptyView()
        }
    }
}

struct AppInformationSection { let id: String; let title: String; let body: String }
enum AppInformationContent {
    static func sections(for topic: AppInformationTopic) -> [AppInformationSection] {
        switch topic {
        case .license: return []
        case .help:
            return [
                .init(id: "find-and-run", title: L("Find and run"), body: L("Use your configured global shortcut to open the launcher. Search apps, windows and saved actions, then review the selected item before running it. Manage shortcuts and aliases in Settings; add or remove favorites through the launcher's Actions menu. Window and selected-text operations may require Accessibility permission.")),
                .init(id: "tasks-and-ai-drafts", title: L("Tasks and AI drafts"), body: L("Open Workspace to review tasks and create AI drafts. Choose an action, review its input and the resolved service and model, then run it. Input changes prepare the next run; an existing result keeps the model and source used for that run. Use Stop to cancel managed work. Restarting restores metadata, not automatic execution.")),
                .init(id: "set-up-an-ai-service", title: L("Set up an AI service"), body: L("In Settings, choose AI Service and review the endpoint, protocol, API key and default model. AI actions may inherit this model or use an explicit override. Refreshing the model list contacts that service; a listed model does not prove its capabilities, price or availability for generation. Review the resolved model before each run.")),
                .init(id: "choose-the-input-deliberately", title: L("Choose the input deliberately"), body: L("Typed text, selected text, clipboard text, imported text and OCR have different sources. Review the visible input before sending it. An explicitly selected original PNG or JPEG is sent to the configured model when supported. Images are not saved in task history by default. Preparing a new attempt from restored image history requires selecting the image again or explicitly using text only.")),
                .init(id: "tools-and-reusable-actions", title: L("Tools and reusable actions"), body: L("The Tools directory opens calculation, conversion, text, snippets, URL actions, collections, file search and MCP as separate tools. Text and MCP use the same reviewed text input. In Tools, Trim text runs locally on the visible input and opens its result in Tasks, keeping the original input. Saved definitions are edited separately from running them. File search requires folders you explicitly authorize.")),
                .init(id: "clipboard-and-insertion", title: L("Clipboard and insertion"), body: L("Enable clipboard recording in Settings only when you want it. Search and select items in the clipboard panel; merge order and separator are shown before copying or inserting. Insertion requires a valid target and permission. If focus or permission changes, capture a new target and review again.")),
                .init(id: "commands-agents-and-workflows", title: L("Commands, agents and workflows"), body: L("Review command arguments, working directory and environment before execution, including AI-generated drafts. Review parameter forms before starting an Agent and explicitly allow any local text tools in its profile. Workflow parameters can use saved defaults, fixed values, step input or values entered before a run; scheduled runs require static values. Agent command calls and interactive parameterized workflow steps require approval of the resolved arguments. External tools may have effects outside KeyDock. Cancellation cannot undo completed effects; check uncertain results before retrying.")),
                .init(id: "permissions-and-troubleshooting", title: L("Permissions and troubleshooting"), body: L("Grant only the macOS permissions needed for the operation you choose. Capturing a screen region requires Screen Recording permission. OCR on a chosen file runs locally without using that permission. A denied or revoked permission can stop an operation. Check the task's error, current target and input before retrying; reconnect a trusted MCP source explicitly when required.")),
                .init(id: "offline-help-and-external-services", title: L("Offline help and external services"), body: L("These help, privacy and license pages are available offline. AI services, model-list refresh, HTTP MCP sources and URL actions can use the network. Local MCP sources start configured programs under your user permissions.")),
                .init(id: "install-update-and-roll-back", title: L("Install, update and roll back"), body: L("Install only a release you trust and follow its packaged installation instructions. Quit KeyDock normally before replacing it, then open the installed app and check its version in About. Keep a verified backup for rollback. An older app may not support newer data formats; check compatibility before downgrading."))
            ]
        case .privacy:
            return [
                .init(id: "local-storage-and-credentials", title: L("Local storage and credentials"), body: L("Settings, saved actions and commands, clipboard history and task metadata are stored locally. These files do not have a single app-level encryption layer. Model API keys and MCP bearer keys are stored in Keychain.")),
                .init(id: "ai-requests-and-model-refresh", title: L("AI requests and model refresh"), body: L("Running an AI action sends its input, prompt and required parameters to your configured service. An explicitly selected original image is also sent. Agent tool results enter later model requests, and a workflow may pass earlier output to a later AI step. Refreshing the model list sends an authenticated request when a key is configured. The selected service determines how it handles this data.")),
                .init(id: "mcp-and-external-commands", title: L("MCP and external commands"), body: L("Connecting an HTTP MCP source communicates with that server. Connecting a local source starts the configured program and performs protocol negotiation and discovery. Local programs run with your user permissions and may access files or networks. KeyDock's tool authorization is not an operating-system sandbox. Enable only trusted sources.")),
                .init(id: "command-parameters", title: L("Command parameters"), body: L("KeyDock keeps answers entered for the current command run in memory and excludes them from task history and definition exports. Saved command defaults and fixed workflow values remain part of saved definitions. Resolved values are passed to the command; its output may echo them and may then be sent to a model through Agent or workflow steps. Parameterized Agent and workflow runs do not automatically capture original input or workflow checkpoints for retention. If task content retention is enabled, you can still review and explicitly save their visible output.")),
                .init(id: "clipboard-retention", title: L("Clipboard retention"), body: L("Clipboard recording is off by default and records only eligible plain text when enabled. Ordinary items are retained for 24 hours, with limits of 500 items, 1 MiB per item and 32 MiB of text in total. Pinned items count toward capacity and do not expire after 24 hours. New content may be skipped when capacity is unavailable.")),
                .init(id: "sensitive-clipboard-content", title: L("Sensitive clipboard content"), body: L("KeyDock skips configured excluded sources and content marked as concealed or transient. Some apps do not mark secrets, so filtering cannot identify all sensitive text. Clipboard history is not automatically added to AI context.")),
                .init(id: "task-history-and-saved-content", title: L("Task history and saved content"), body: L("Unsaved inputs, results and drafts are primarily kept in session memory. Restarting restores task metadata rather than continuing old work. Finished metadata has a 90-day retention limit. Task content retention is off by default; when enabled, you must review and select text to save. Saved content is retained for up to 7 days. Turning off new retention does not delete existing saved content.")),
                .init(id: "usage-and-optional-activity", title: L("Usage and optional activity"), body: L("AI usage records are separate from optional action statistics. Usage metadata can include service host, exact model, purpose, time, outcome, token usage, saved rate basis and task relationships; it excludes prompts, results and API keys. Usage is retained for up to 90 days. Action statistics are off by default and cover only recorded actions inside KeyDock, with up to 30 days of retention. Cost estimates are not provider bills, and missing usage is not treated as zero.")),
                .init(id: "review-exports-before-saving", title: L("Review exports before saving"), body: L("A settings summary contains selected preferences, the global shortcut and configuration counts. A full definition export may contain saved prompts, snippets, command arguments, paths and URLs, and can be previewed before saving. It excludes Keychain values and task, clipboard and usage history.")),
                .init(id: "clearing-data-and-temporary-files", title: L("Clearing data and temporary files"), body: L("Each data category is cleared separately. Clearing local records does not recall data already sent to services or stop commands already managed by Terminal. Clearing usage does not reset a running task's token or cost stop rules; running requests may create new usage records after a clear. Screen capture, Terminal handoff and safe file updates may create temporary files; abnormal exit may leave some files behind.")),
                .init(id: "retention-and-deletion-limits", title: L("Retention and deletion limits"), body: L("Count and byte limits may remove eligible records earlier. Protected or failed records can delay cleanup or block new writes. Expired content is refused when read, with files removed by later maintenance. Retention periods are not promises of immediate deletion or physical secure erasure on an SSD."))
            ]
        }
    }
}

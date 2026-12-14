import Foundation
import Testing
@testable import WorkbenchFeature

/// 导航仅改变呈现；合成正文、编辑身份和来源仍属于原会话。
@Suite(.serialized) @MainActor struct ToolNavigationTests {
    @Test func directoryFilteringAndReturningKeepAllToolDrafts() {
        let session = WorkspaceSession()
        session.calculatorInput = "(2 + 3) * 4"; session.calculatorResult = "20"
        session.unitInput = "10 km to mi"; session.unitResult = "6.21371 mi"
        session.snippetDraft.name = "Synthetic snippet"; session.snippetDraft.text = "Synthetic body"
        session.webActionDraft.name = "Synthetic URL"; session.webActionDraft.urlTemplate = "https://example.com/{query}"
        session.collectionDraft.name = "Synthetic collection"
        let snippet = session.snippetDraft, web = session.webActionDraft, collection = session.collectionDraft
        let search = session.files, context = session.contextGeneration
        for tool in WorkspaceTool.allCases {
            session.selectedTool = tool
            session.editToolQuery(tool.title)
            #expect(session.matchingTools.contains(tool))
            session.selectedTool = nil
        }
        session.editToolQuery("no-such-synthetic-tool-7d08")
        #expect(session.matchingTools.isEmpty)
        session.editToolQuery("")
        #expect(session.matchingTools == WorkspaceTool.allCases)
        #expect(session.calculatorInput == "(2 + 3) * 4" && session.calculatorResult == "20")
        #expect(session.unitInput == "10 km to mi" && session.unitResult == "6.21371 mi")
        #expect(session.snippetDraft == snippet && session.webActionDraft == web && session.collectionDraft == collection)
        #expect(session.files === search && session.contextGeneration == context)
    }

    @Test func directoryQueryRejectsOversizeBytesWithoutChangingSelection() {
        let session = WorkspaceSession(); session.selectedTool = .snippets
        let full = String(repeating: "界", count: 341) + "a"
        session.editToolQuery(full)
        #expect(session.toolQuery.utf8.count == 1_024)
        session.editToolQuery(full + "b")
        #expect(session.toolQuery == full && session.selectedTool == .snippets)
    }

    @Test func deepLinksChooseTheCorrectDetailWithoutChangingEditors() async throws {
        let fixture = try RetentionFixture(); defer { Task { await fixture.cleanup() } }
        let session = WorkspaceSession(), webID = UUID(), collectionID = UUID()
        session.webActionDraft.name = "Synthetic unsaved URL"
        session.collectionDraft.name = "Synthetic unsaved collection"
        let web = session.webActionDraft, collection = session.collectionDraft
        session.editToolQuery("no-such-synthetic-tool")
        session.navigate(.web(webID), store: fixture.store)
        #expect(session.page == .tools && session.selectedTool == .urls && session.selectedWebActionID == webID)
        session.navigate(.collection(collectionID), store: fixture.store)
        #expect(session.page == .tools && session.selectedTool == .collections && session.selectedCollectionID == collectionID)
        session.navigate(.tasks(nil), store: fixture.store)
        session.navigate(.tools, store: fixture.store)
        #expect(session.selectedTool == .collections && session.webActionDraft == web && session.collectionDraft == collection)
        #expect(fixture.store.tasks.isEmpty && fixture.store.taskRuntime.isEmpty && fixture.store.drafts.isEmpty)
        await fixture.cleanup()
    }

    @Test func sharedPreviewRetainsProvenanceAndClearStillRejectsLateDelivery() async throws {
        let fixture = try RetentionFixture(); defer { Task { await fixture.cleanup() } }
        let session = WorkspaceSession(), store = fixture.store, source = UUID()
        session.selectedTool = .mcp; session.navigate(.tools, store: store)
        let token = try #require(store.beginTextContextImport(session))
        #expect(store.commitTextContext("Synthetic selected resource", kind: .mcpResource,
            name: "Synthetic source", session: session, token: token, mcpSourceID: source))
        let input = session.toolsInput
        session.selectedTool = .text; session.selectedTool = nil; session.selectedTool = .mcp
        session.navigate(.tools, store: store)
        #expect(session.selectedTool == .mcp && session.toolsText == input.text)
        #expect(session.toolsInput.revision == input.revision && session.toolsInput.provenance == input.provenance)
        #expect(session.contextGeneration == token && session.toolsOwner === store)
        store.clearToolsInput(session)
        session.selectedTool = .text
        #expect(!store.commitTextContext("Late synthetic content", kind: .mcpResource,
            name: "Synthetic source", session: session, token: token, mcpSourceID: source))
        #expect(session.toolsText.isEmpty && session.toolsInput.provenance == nil && store.contextSessions.isEmpty)
        #expect(store.tasks.isEmpty && store.drafts.isEmpty)
        await fixture.cleanup()
    }
}

import Foundation

/// 工具目录只描述页面；业务输入、授权与运行继续归原有会话和宿主。
public enum WorkspaceTool: String, CaseIterable, Identifiable, Sendable {
    case calculator, conversion, text, snippets, urls, collections, files, mcp
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .calculator: L("Calculator")
        case .conversion: L("Unit conversion")
        case .text: L("Text and OCR")
        case .snippets: L("Snippets")
        case .urls: L("URL actions")
        case .collections: L("Command collections")
        case .files: L("File search")
        case .mcp: L("MCP resources and prompts")
        }
    }
    var summary: String {
        switch self {
        case .calculator: L("Calculate an arithmetic expression without running scripts.")
        case .conversion: L("Convert length, mass, temperature and data units.")
        case .text: L("Import a file or capture a region, then review its text.")
        case .snippets: L("Save reusable text and copy it when you choose.")
        case .urls: L("Open a saved website or search template.")
        case .collections: L("Organize related actions and run them individually.")
        case .files: L("Find file names within folders you have chosen.")
        case .mcp: L("Choose content from a connected source and review it locally.")
        }
    }
    var symbol: String {
        switch self {
        case .calculator: "plus.forwardslash.minus"
        case .conversion: "arrow.left.arrow.right"
        case .text: "text.viewfinder"
        case .snippets: "text.alignleft"
        case .urls: "link"
        case .collections: "square.stack.3d.up"
        case .files: "folder"
        case .mcp: "network"
        }
    }
    static func matching(_ query: String) -> [Self] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return allCases }
        return allCases.filter { $0.title.localizedStandardContains(query) || $0.summary.localizedStandardContains(query) }
    }
}

extension WorkspaceSession {
    var matchingTools: [WorkspaceTool] { WorkspaceTool.matching(toolQuery) }
    func editToolQuery(_ text: String) {
        // 目录搜索不保存正文，也不随过滤修改当前工具或编辑稿。
        guard text.utf8.count <= 1_024 else { return }
        toolQuery = text
    }
}

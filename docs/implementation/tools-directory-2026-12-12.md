# Tools目录与有状态详情实施

2026-12-12，持续目标首切片。基线master为`c5f46d1`，候选分支`feature/tools-workspace-navigation`；本记录不代表整个八项目标或原P0–P4完成。

## 当前代码行为

Tools改为八项可搜索目录：计算、单位换算、Text/OCR、Snippets、URL动作、命令集合、文件搜索、MCP资源／提示词。每项进入独立详情，返回目录只改变导航。卡片复用KeyDockUI稳定阅读背景和高对比边界，停用状态同时提供给辅助功能描述；详情使用原生Form，不叠加玻璃或常驻第二侧栏。

`WorkspaceTool`仅保存导航描述；`WorkspaceSession.selectedTool`与有界目录查询属于窗口会话，不写配置schema。所有原输入、结果、编辑稿与来源仍在原session；不以新工具视图建立第二份业务对象。目录过滤不执行工具，也不修改正文。

- `.web(id)`与`.collection(id)`显式定位对应详情／准确对象，不把使用变成编辑；`.tools`保留当前子工具，因此MCP成功回调不会意外返回目录。
- URL与集合仅拆展示，仍使用原配置、保存／移除事务、任务和授权合同。
- Text/OCR与MCP共用`ToolsTextPreview`和单槽`toolsInput`；所有AI动作从菜单明确选择后走原草稿创建路径，默认不发送。
- MCP详情保留来源、目录与共享预览，提供“审阅已载入文字”入口；同步参数错误和当前真实加载错误在Workspace可见。正常取消、旧MCP generation或用户已编辑／清除输入后的迟到错误不覆盖新提示。
- 离开文件工具、工作区或隐藏窗口时取消仍运行的文件查询；已完成报告继续保留原session。重新进入详情或贡献epoch改变时复核报告计划，失效则清理并提示重新搜索；Reveal仍使用原scope／文件身份／贡献epoch复核。改查询、移除范围或停用能力等显式失效不保留旧结果。
- 导入动作使用水平／纵向适配；限制与保留规则可展开。没有更改TCC、截图权限或正式用户数据域。

## 验证状态

| 验证面 | 本次状态 | 证据／后续 |
|---|---|---|
| 产品与架构只读评审 | 已执行，按发现修正 | 深链、单槽、文件生命周期、取消／迟到错误、高对比及辅助状态；不是编译证明 |
| 新回归代码 | 已添加，NOT_RUN | 导航与深链、无匹配／查询字节上限、跨工具／切页／隐藏保留、文件取消／Reveal、MCP同步错误及取消／旧generation／旧输入迟到失败 |
| 定向Swift测试 | BLOCKED，未编译 | 原4GiB、2CPU／4GiB内存、checkout独占正常门禁退出75；存储receipt `run-4b5c372cd7914c009a9cba6a1c28004d`，iSpec测量`5bdb14c2-dd24-4b4e-be98-f052758ff05b`绑定apply attempt |
| String Catalog静态检查 | PASS：1131个中英文key／2个bundle | iSpec lint测量`4b2f57c8-8daa-4d7c-afc3-062370427240`；新增21条，仍不证明原生双语布局 |
| 文档／规格／diff静态检查 | PASS | 最终192篇Markdown／65要求／218场景／301任务、strict iSpec及diff；文档测量`51da918a-419e-405d-bd49-9f6ac4c4e55b` |
| 完整回归／生产OCR／优化Preview | NOT_RUN | 需要正常准入后运行原流水线，候选代码不能借alpha.33历史绿测获资格 |
| 目录／八详情原生截图 | NOT_RUN | 与任务57的22页／二级状态关联；键盘、IME、VoiceOver、尺寸和深浅色另验 |

门禁拒绝后没有改预算、改阈值、删租约、结束其他任务或从未包裹的编译器重跑。原先请求的专项空间例外仍未得到明确答复。

下一次准入后的定向范围应包含`ToolNavigationTests`、`FileSearchHostTests`、`TextContextInputTests`、`WebActionEditingTests`、`CollectionEditingTests`与`SourceRemovalMCPTests`，随后按变更范围完整检查和原生观察。最终以实际执行结果更新任务59，不提前勾选实现／验证义务。

## 当前仍需实际观察

目录Tab导航及返回焦点、直接深链进入时详情滚动位置、最小尺寸中文长标签、Snippets／URL／集合动作行、MCP长目录与结果定位均未验证。静态拆分正确不等于这些体验已经通过。

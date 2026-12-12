# Agent与Workflow工作区模式候选

2026-12-12，完整持续目标5／3的任务60切片。当前集成分支`integration/keydock-product-readiness`从master `c5f46d1`创建，已保留Tools及离线说明候选；本轮从`6833471`串行继续。尚未编译、运行或晋升master，不替代原P0–P4、22页截图、实际模型、最低系统和长期稳定性义务。

## 页面目标与代码变化

Agent固定头部显示选择的配置、保存状态及Run／Configure模式。Run首先呈现本次目标，随后展示当前草稿的实际模型、服务目的地、协议、推理及输出限制、工具范围与预算；运行按钮留在独立固定底栏。Configure保留原名称／保存、指令、模型覆盖、工具与token／费用编辑逻辑。运行使用当前草稿，包含未保存更改；模式往返不保存、重载、换ID或清输入。

Workflow固定Run／Edit／Schedules入口。Run含本次输入、步骤数量／预算与可展开的有序预览，运行栏不依赖20步编辑末尾。Edit保留原步骤ID、排序、绑定、保存版本与移除事务；重复步骤控件的辅助名称带序号。Schedules使用保存定义及自己的目标选择，不显示无关Workflow编辑稿的保存状态。大段固定输入和命令使用有限高度的完整原生只读控件，未静默截断。

这是一份源码候选结构，不是已观察到的Apple Liquid Glass／视觉结论。正文仍用稳定系统Form／阅读背景，模式由原生segmented Picker显示；完整布局、焦点与辅助技术必须以截图和交互验证。

## 下次配置与真实运行的边界

- Agent摘要使用同一个`resolveAISettings(scene: .agent, requiresTools: true)`和冻结预算解析；Workflow每个AI步骤显式使用`.workflow`场景和各动作覆盖，避免误用全局或动作原场景模型。
- 摘要只读内存配置和本机贡献声明，不调用provider、钥匙串、HTTP、模型刷新或MCP发现。命令贡献停用／命令无效时预览不可运行；MCP显示精确保存工具引用和“运行时重新发现核对”，不把整个来源目录当作授权。
- 目的地显示实际解析的请求URL，去掉userInfo、query和fragment。预览不证明凭据／网络／服务可用，也不显示伪造的已花费／剩余额度。
- 按钮与⌘Return共用WorkspaceSession提交方法、模式／模态及IME门禁。Configure／Edit／Schedules不能运行隐藏稿；纯固定或变换Workflow仍允许空输入。
- 反馈只使用host返回的准确UUID，不从任务列表首项或旧selection猜测；“上次接纳的运行”显示该任务真实名称、状态和冻结模型。新接纳失败不伪造任务，也不清除上次入口。审批与结果仍在原Tasks页。
- Agent移除确认显示冻结名称，并检查所审定义与当前保存定义指纹；不会因确认期间切换选择而移除新目标。Agent旧编辑稿删除后保存的完整围栏仍是原有后续缺口，不能因此宣称已全部修复。

## 计划稿、审批与退出

原SchedulePanel的字段迁入唯一ScheduleEditorSession，由WorkspaceSession持有；条件卸载Schedules视图不会丢稿。ScheduleLedger仍拥有持久定义和执行真值，没有第二份计划数据库。

add／edit显式返回Bool，成功后才结束编辑，持久失败保留原snapshot与全部字段。计划仍先保存为禁用状态，启用另行审阅；未保存Workflow不自动写入计划。启用预览改为实际workflow模型解析，并列步骤序号／动作、输入来源及固定正文、命令和AI提示词；授权fingerprint格式不变。

审阅host常驻工作区根，使用不可变snapshot／revision／fingerprint与独立呈现UUID。取消、关闭、旧按钮和旧onDismiss不会作用于新确认；退场前仍占模态owner。未知结果确认只确认已检查，不重试。隐藏工作区取消未提交审阅，保留表单；已接纳操作通过自有lifetime收口，正常退出关闭新操作、取消并等待。预调度取消也清理isSaving。

## 验证状态

| 验证面 | 状态 | 证据／待办 |
|---|---|---|
| 三Agent只读审查 | 已执行并修正 | 模式丢稿、workflow场景、准确UUID、保存失败、命令停用、长文有界、目标与辅助名称；不代表编译 |
| 新行为回归 | 已写，NOT_RUN | 模式／非法预算文字／20步／计划稿、零凭据预览及模型覆盖、精确UUID与在途冻结、IME／模式门禁、真实持久失败保留、旧审阅迟到、预调度退出与命令停用 |
| Swift定向测试 | BLOCKED，编译未开始 | 原4GiB、2CPU／4GiB内存、checkout独占正常门禁退出75；存储receipt `run-00bbcfc3d9e343eabfca76fd6a8c7def`，测量`c8f6b24f-21b3-4328-9feb-0caadfe024ce`绑定attempt `dbe741ad-e8cf-4fdc-a001-0eced3b6072b`；随后审查修正同样未编译 |
| 中英文catalog静态检查 | PASS：1217个源码key／2个bundle | 新增28条catalog条目；测量`d53cf98a-71d7-4e0a-bc10-cc710474efbf`，不证明实际双语布局 |
| 文档与规格静态检查 | PASS：194篇Markdown／67要求／228场景／301任务 | 文档测量`e691a45e-8a4b-4dfb-8691-fc8a9305075b`，strict测量`368a1514-181a-45e5-9c2a-ce11426eac06`；历史metrics的partial不解释为全历史可核验 |
| 优化Preview与全部原生交互 | NOT_RUN | 820×560、中英明暗、20步／长名／大输入、模式后焦点、⌘Return与IME、VoiceOver、计划审批退场及退出 |
| 全部22页／真实服务／发布 | NOT_RUN／原缺口保留 | 没有push、签名发布、正式替换或真实个人数据操作；不继承历史alpha.33资格 |

没有降低存储阈值、减少原预算、移除租约、结束别人的任务或使用未包裹编译器。准入恢复后先实际执行上述测试及现有Schedule／Workflow／Agent预算回归，再完整检查、准确源优化Preview和原生矩阵；任务60保持开放。

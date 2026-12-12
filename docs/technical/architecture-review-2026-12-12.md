# 架构扩展性评估

日期：2026-12-12。源码基线 `d116f51`。只读审查模块与真实调用链；未用新构建或测试结果证明运行时性能。产品与页面规划见[整体规划](../product/release-plan-2026-12-12.md)。

后续候选增量：[CLI参数Core](../implementation/command-parameter-core-2026-12-12.md)与[精确版本文本能力／Workflow trim](../implementation/typed-text-capability-2026-12-12.md)已写，均未编译。后者增加AutomationCore→CommandCore单向依赖；原Contribution目录三类、全局Store及跨入口合同仍未全面统一，下文基线发现不因此整体关闭。

## 结论

[历史参数新尝试候选](../implementation/parameter-attempt-2026-12-13.md)沿原AttemptExecutionContext／InvocationStore恢复谱系与runner复用共享参数模型，通过封闭进程内审阅票据串联父呈现、精确DTO、双owner预算和durable intent；没有新增持久答案或另一套任务宿主。仍未编译／原生验收，不能关闭TaskRuntime与全局配置／内容生命周期缺口。

2026-12-13[Commands定义编辑候选](../implementation/command-editor-2026-12-13.md)进一步把原始编辑状态迁到SettingsSession-owned模型，逐命令代次复用准备索引；显示ticket／AI claim／隐藏与取消分离，分配行前预留全局预算。保存只消费单一草稿并复用原配置事务，未新增执行宿主。回归和原生未运行，不能据源码关闭生命周期或扩展性风险。

后续[CLI准备页候选](../implementation/command-preparation-2026-12-12.md)增加逐命令来源、单一呈现owner、pending关闭与sheet／worker双owner文本预留，执行仍复用原Task与InvocationStore。源码审查不证明实际预算／取消／窗口行为，TaskRuntime与更广泛的配置／内容生命周期演进仍开放。

CLI参数由[格式与DTO候选](../implementation/command-parameter-format-2026-12-12.md)继续接入SavedCommand、ProcessRunner与reader；未准备表单不会进入旧固定执行路径。App准备页随后已接候选，但Workflow／Agent预绑定及新运行资格仍缺，不据此关闭统一任务或全入口扩展义务。

配置事务新增[Agent编辑来源候选](../implementation/agent-profile-origin-2026-12-12.md)：逐ID generation／规范摘要、严格新建／编辑／删除、共享提交重入占位与writer后发布代次检查已写。公开setter与失效关闭直接写入仍未全面收敛；测试受空间门禁阻挡，不能将此切片当作全局事务或运行时验收完成。

原生模块化单体足以继续交付和维护近期的 macOS 快捷操作产品，不需要重写。搜索 Provider、AI Provider／Transport、执行策略、任务回执、窗口会话及共享原生 UI 都有可复用边界。

但是，统一能力平台还没有全面落地。在把更多工具普遍接入 Agent、Workflow、多模态和后台前，应补齐统一能力、任务宿主、配置事务与内容寿命边界。评价为“近期可用；扩大能力前需渐进治理”，不是无限制的扩展性承诺。

## 已经成立的基础

| 基础 | 当前证据 | 可支持的演进 |
|---|---|---|
| 单向模块依赖 | `Package.swift:25–48`；Core 不反向 import UI／Feature | 增加适配器和独立测试；不代表跨平台，ProcessRunner 仍依赖 Darwin |
| 搜索 Provider 与查询代次 | `CommandCore/QueryCoordinator.swift:3–95` | 新搜索来源、慢结果、取消与过期拒绝 |
| 命令合同 | `CommandCore/CommandContracts.swift:45–115` | 稳定 ID、版本、输入输出、上下文、effects |
| AI 协议接缝 | `AICore/AIModels.swift:176`、`AIConversation.swift:76–114` | 新兼容服务与 wire adapter，无需重写 Agent 回路 |
| 副作用与审批 | `ExecutionCore/ExecutionPolicy.swift:94–127`、`AgentCore/ScopedToolBroker.swift:97–154` | caller／资源／版本／单次批准、intent 先于派发 |
| 冻结与取消 | `WorkbenchFeature/WorkflowExecutionHost.swift:15–102`、`AgentTasks.swift:81–113` | 在途定义不漂移、取消等真实子任务收口 |
| 回执与恢复 | `ExecutionCore/InvocationStore.swift:60–245` | unknown 不自动重放、显式新尝试关联旧任务 |
| 窗口／文档身份 | `WorkbenchFeature/WindowSessions.swift:20–48,226–340`、`Configuration.swift:230` | 导航与输入稿、结果分离；跨窗口引用同一业务对象 |
| 材质集中适配 | `KeyDockUI/KDLauncherSurface.swift:5–49` | 新系统 glass、旧系统材质与辅助功能回退 |
| 数据 reader 保护 | `scripts/keydock_common.py:22–25`、`scripts/install-app.py:70–94` | 升级／回退前拒绝不兼容旧 reader |

上述 Swift 路径位于 `Packages/<模块>/Sources/<模块>/`；源码行号对应本次基线，后续以符号和文件为准。

## A1：能力接入尚未统一（高优先级）

`ContributionRuntime.swift:6–9,42–77` 当前只登记计算、保存 CLI、文件搜索三类编译期贡献，回调依赖整个 WorkbenchModel 并以 `Any` 传递 payload。`WorkbenchModel.swift:505–581` 的应用／窗口／AI／网页／集合等仍经分支派发。`AutomationCore/WorkflowModels.swift:10–15` 把 operation 限于 CLI／AI／transform／manual；Agent 在 `AgentTasks.swift:43–91` 另行投影 CLI 和 MCP。

因此，新增一个工具到搜索，不会自然成为工作流步骤或 Agent 工具。重复接线会带来版本、冻结、授权和取消语义不一致的维护风险；不能把“共用能力合同”描述为所有现有功能均已统一。

建议先迁一项低风险文本能力：类型化 PreparedInvocation／输入输出取代跨注册 `Any`，由同一版本化合同产生搜索、快捷键、Workflow 与 Agent 投影。各 caller 的授权仍独立，搜索可见不等于允许模型调用。

验收：该能力只登记一次；各入口使用同一版本和输入合同；停用阻止新运行，在途冻结不变；Agent 仍须明确 allowlist；原有目标／审批／unknown 围栏不弱化。

## A2：WorkbenchModel 的多域宿主职责（高优先级）

`WorkbenchModel.swift:15–18,44–228` 同时持有配置、草稿、任务、材料、用量、桌面、剪贴板、Process、三种 InvocationStore、调度、Workflow、MCP、审批和 UI 回调。退出路径在 `:416–456` 人工逐一取消、等待与释放；页面普遍直接观察整个 Store，例如 `SettingsView.swift:8–17`。流式任务直接更新共享集合（`AgentTasks.swift:94–101`）。

扩展风险在于每个后台工作都必须记得加入 admission、预算、清除、退出和恢复路径。全局观察也可能扩大无关页面失效范围；这是待测风险，不能只凭文件大小断言已经卡顿。

建议按域提取窄服务，暂保留兼容 façade：TaskRuntime（注册／owner／取消／drain／预算／历史投影）、AIWorkspaceStore（草稿／引用）、MCPConnectionManager、ConfigurationCoordinator，以及桌面／剪贴板／分析 facade。不要另建第二任务真值或数据库。

验收：跨窗口仍只有一个任务身份；关闭窗口不取消；正常退出等待所有 owned 工作；清除、迟到回调和重启不会复活旧任务；并发流式场景测主线程耗时、页面失效与实际交互延迟。

## A3：整包配置与分散事务（高优先级）

`Configuration.swift:31–140` 把各域定义和 schema1–6 迁移集中；`SettingsConfigurationPersistence.swift:13–35` 在 MainActor 同步读取／编码／写文件，快捷键和 Keychain 另有补偿事务（`ShortcutConfiguration.swift:37–83`、`APIConfigurationPersistence.swift:16–62`）。已有补偿保护是优点，当前没有据此认定数据丢失。

建议统一 candidate／revision／commit／rollback，串行配置服务承担 I/O 和大编码，UI 发布已提交快照；OS 注册和 Keychain 仍走受控协调。先保持兼容格式，再按实际规模决定拆域。

验收：旧 schema 迁移幂等；未来版本拒绝且原字节不变；写后抛错、Keychain／注册失败补偿一致；迟到保存不覆盖新 revision；最大允许定义规模下测保存时间，避免 UI 卡顿。

## A4–A6：下一阶段边界（中优先级）

| 风险 | 当前证据与限制 | 演进与验收 |
|---|---|---|
| 多模态／结构化步骤 | Command 有类型声明，但 WorkflowHostRequest.input／Result.output 仍为 String（WorkflowModels.swift:115–136）；图片独立草稿；MCP 文本范围有限 | 设计有界 ContentHandle／typed result；来源、预算、保留和删除随 handle；步骤不猜 JSON 字符串类型，取消释放附件 |
| MCP 多来源并发 | 单个 mcpBusy／generation／connectionTask（WorkbenchModel.swift:177–195；MCPFeature.swift:149–168,269–278） | 按 source／session／run 管理请求和取消；断开 A 不影响 B；不能据全局管理状态推断所有 Agent 调用都串行 |
| 外部平台与后台 | App 内 timer（ScheduleFeature.swift:39–48）；编译期受信 handler；ACP 仅评估；Broker 不是 OS sandbox | 后台 helper、ACP、不可信插件分别建立 ADR：进程／IPC／身份／权限／签名更新／崩溃与恢复；真实验证前不作支持承诺 |

## 推荐演进顺序

1. 发布收口：保持模块化单体，补页面状态契约、实机验收和陈旧文档。
2. 下一批工具前：统一一项能力合同，提取 TaskRuntime 和配置事务，证明收益后逐域迁移。
3. 复杂自动化：typed content/result、资源寿命、能力版控；再按实际团队与依赖拆 Feature target。
4. 外部平台：按明确产品需求分别评估 helper／ACP／插件，不以启动一个 Process 作为协议或隔离验收。

最终架构验收应包含“新增一项能力”的纵向样例，以及跨窗口、取消、恢复、清除、兼容和性能回归；仅画依赖图或移动文件不能算完成。

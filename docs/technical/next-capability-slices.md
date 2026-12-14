# 后续纵向切片与迁移协调

2026-12-12，多Agent只读提案由主Agent汇总。本文保留已授权完整目标的设计合同；2026-12-14的实现与实际回归见[本轮实施](../implementation/readiness-delivery-2026-12-14.md)。执行与验收只维护在`keydock-foundation`的59–64及原有任务，不建立第二任务账本。

当前增量：任务61.1的[纯参数Core](../implementation/command-parameter-core-2026-12-12.md)及后续定义／执行／格式、自动化接线均已有实际编译和回归；完整入口原生、安装与长期验收仍逐项保留。`196608`原先只明确用于Workflow输入绑定，不应描述为全部旧固定命令的统一上限；新表单单独采用该UTF8正文额度。

## 完整目标的连续覆盖

| 用户目标 | 主要既有义务／任务 | 本轮后继续推进的证据 |
|---|---|---|
| 基础日用 | 2／3／10／11／20／36／39／44 | 真实热键、AX窗口、A准确一次插入与B/C零次、CLI参数准备及真实取消 |
| AI快捷动作 | 4／18／23／24／37／38／46／53／55 | 真实模型、至少20条质量人工评阅、选区替换／原图／失败／长流式与来源 |
| 受控自动化 | 5／6／19／26／31／33／35／40／50／52 | 工具范围／审批／预算／取消／恢复／unknown／睡眠计划故障矩阵 |
| 工具体系 | 7／25／27／59 | Tools目录及八详情只是首切片，实际工具闭环与使用分析仍分别验证 |
| 22页与原生体验 | 10／17／29／41／49／55／57 | 每页及二级状态新截图；中英明暗、尺寸／键盘／IME／VoiceOver／多屏 |
| 架构扩展 | 架构评估、下述统一能力／TaskRuntime | 一项能力跨入口共用精确合同、没有第二任务真值，测量性能而非只移动文件 |
| 真实发布 | 7.5／8／34／45／48／51／56 | 帮助／法律、最低系统、8小时含睡眠唤醒、干净安装／升级／启动／回退 |

## A. CLI参数表单：定义、填写、冻结、派发

实现后续：[定义／runner／格式接线](../implementation/command-parameter-format-2026-12-12.md)占用配置7、参数输入Envelope7和definitions4，并已在2026-12-13完整检查中通过。2026-12-14共享自动化参数准备、逐step绑定与Agent预填接线使用配置8、自动化输入Envelope8和definitions5，未独立复用7；原生与安装验收继续维护在61.5。

不能仅在CommandEditor增加字段后沿旧固定argv入口执行。建议ExecutionCore提供纯类型`CommandParameterForm`、`CommandParameterDefinition`、`CommandParameterValue`和`CommandArgumentPart`；表单模式与旧固定arguments只有一个真值。

字段覆盖有界文字、整数、choice、布尔及显式文件／目录路径；argv片段为literal、完整value、option或flag。每值生成完整argv项，不shell求值、分词或环境替换。保留UTF8；缺失、空字符串和false不同。建议32字段、每choice64项、256片段、值合计128KiB，解析argv沿原196608字节上限；实际实现前核对当前合同。

`PreparedCommandInvocation`分开保存原定义引用和解析后的执行DTO／资源指纹。解析副本不冒充保存定义，runner／终端适配必须拒绝未解析表单对象。

完整入口：Launcher／shortcut／Settings Run／Collection统一`launchSavedCommand`，返回presented／started／rejected；打开或取消准备页不建假任务。准备页检查定义revision、贡献状态、身份和值，显示准确argv预览；Run一次冻结，防双击。intent持久成功后才执行，任务继续共用原取消／终端unknown／结果合同。

运行答案默认只在本次内存，不写回配置、回执或最近值。新attempt重新填写，历史持久化参数输入形态而非答案。固定命令沿旧fingerprint；参数化定义使用新版本投影。配置、导出、Envelope与安装reader必须协同升级，旧header混入新字段拒绝。

Workflow按step保存typed literal／stepInput／promptAtRun绑定，同一命令在不同步骤可不同值；动态输入在派发前校验并准确审批。计划只允许静态可解析绑定。Agent可由用户在运行前填写并冻结工具参数，模型仍用空object、不能改argv；未来模型填值须另有Broker准确资源与审批合同，不能直接放宽旧工具schema。

必须验证实际argv探针、缺失／空／false、边界／NUL、全部入口零效果取消、旧review／删除／停用／双击、intent失败零派发、在途冻结、Workflow与Agent审批等于实际argv、冷启动零重放、旧reader拒绝及答案哨兵不落盘。

## B. 统一能力纵切：trim v1

实现增量：[typed文本能力与Workflow](../implementation/typed-text-capability-2026-12-12.md)以原有reference／action合同冻结trim v1，2026-12-13已实际编译／回归。2026-12-14补齐Tools、Launcher／shortcut、Agent默认空allowlist及TaskRuntime接线并通过定向联合验证；63.5继续承担原生与性能纵切。

选已有Workflow文本trim为首样例，纯text→text、不读取剪贴板／选区／文件或执行Process。CommandCore提供精确版本注册及类型化`TextCapabilityInput/Result`和冻结handler；重复、缺失或错版拒绝，不回退最新版。

同一handler投影到Tools、Launcher／shortcut、Workflow与Agent。导航入口默认只打开工具输入，不隐式捕获或执行。旧`.transform(.trim)`继续映射trim v1，保留定义字节、fingerprint、步骤ID和本地变换无child回执规则；不改成external step，不降低原Workflow输入预算。

Agent新增内置能力必须独立allowlist，默认空；不能塞进CLI UUID或MCP名，也不因搜索可见就默认授权。保存Profile时显式版本化配置及导出；空新集合保留旧fingerprint，非空用新投影。运行前解析／冻结版本，继续Broker schema／审批／journal／预算／取消，不自动扩大固定只读Agent的current-time工具范围。

直接纯文本任务需先登记cooperative取消策略；当前cancelTask对非AI／桌面分支只发ProcessRunner，不能用aiTaskIDs冒充文本任务。复用现有任务列表、generic receipt和精确worker owner；不新建RunStore或假CLI恢复类型。空文本结果是合法成功，不自动清空剪贴板。

## C. TaskRuntime渐进提取

先只提取worker注册、取消策略和drain，不复制RunningTaskItem／任务状态或InvocationStore。Ticket含出生nonce；在发布UI前登记，attach遇已取消ticket立即执行对应策略，保留“发布后handle赋值前被取消”的既有行为。

策略区分cooperative、Process、desktop revoke和已提交Terminal不可撤回。所有taskHandles写入点及历史保护／关闭草稿／attempt／退出读取方必须同补丁迁移，禁止双写新旧字典。会话预算与持久回执owner先留原宿主，测晚attach、重复finish、同UUID新birth、非合作worker退出等待与clear保护。

## D. 帮助、隐私与许可证

About提供离线使用帮助、隐私与数据、许可证入口，构建来源放诊断详情。LICENSE.txt已由打包器复制到资源，可直接只读呈现；不需要为此部署站点。

帮助覆盖三窗口、本地工具起步、AI配置、按需权限、停止／新尝试、固定剪贴板规则、数据清除、升级回退。隐私准确区分本地资料、主动发送给所选服务的输入／工具输出、可选正文、MCP同用户进程权限及供应商规则；不宣称数据永不离设备。支持邮箱统一，法律发布者身份仍须核实，不能用邮箱代替。

## 版本与集成纪律

两个最初独立提案都以schema6为基线，曾建议下一版schema7；这只是相对版本建议，不允许两个不同数据合同各自复用“7”。实际由主Agent串行分配7与8，Envelope／导出共同迁移。本轮按用户授权在固定`integration/keydock-product-readiness`上单写者集成并逐段验证，再受控整合master；不重写既有历史或未经验证替换发行基线。

以上设计不取消原有能力范围，也不把存储、权限、硬件或真实模型缺证据解释为通过。外部发布仍需具体目标授权和独立发行门槛。

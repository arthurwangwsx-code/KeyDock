## ADDED Requirements

### Requirement: Agent编辑与删除的准确来源
Agent配置编辑 SHALL 区分绑定新UUID的新稿与绑定当前唯一保存ID／generation／规范摘要的编辑稿；目标来源失效 MUST 拒绝覆盖或重新插入且保留草稿。generation仅用于进程内定义管理，不得改变在途运行的冻结定义或持久授权／历史身份。受控配置提交和会话转换 MUST 在writer／Published通知之前取得同步重入占位，失败保留现有补偿事实。

#### Scenario: 删除重建及内容往返
- **WHEN** 其他窗口删除后以同ID／version／内容重建配置，或将目标从A改为B再改回A
- **THEN** 旧编辑和旧删除确认均失效；不写入文件、不将编辑降级为新建，保留本次输入与草稿

#### Scenario: 非目标变动
- **WHEN** 语言／外观／其他Agent发生变动，或定义数组与Set枚举顺序调整
- **THEN** 未变目标的来源仍有效；所有真实文本字段按UTF8字节区分，重复ID和摘要失败不能取得有效来源

#### Scenario: 明确恢复与版本边界
- **WHEN** 来源已失效，或历史version非法／达到Int.max
- **THEN** 用户可明确替换为当前保存版本，或保留内容与预算原始文字复制到新UUID／version1；正常保存拒绝非法／溢出版本，查看／准确审阅删除不受版本非法阻断

#### Scenario: 写失败与同步回调
- **WHEN** writer写前／写后抛错，或writer／配置／反馈通知同步调用受控保存、删除、API或快捷键提交
- **THEN** 失败不发布目标或轮转来源，保留旧文件补偿；重入零重复提交，会话新建／选择／复制转换不能将旧稿误作新稿

#### Scenario: 回调改变草稿或内存配置
- **WHEN** 保存回调改变当前编辑草稿，或writer返回前直接修改内存配置
- **THEN** 成功提交的回填不覆盖后续草稿；writer后发布代次不符时拒绝外层候选并执行既有文件／凭据／注册补偿，补偿失败明确未确认

### Requirement: Agent估算费用停止阈值
Agent SHALL 提供默认关闭的可选币种／正十进制费用阈值，在凭据读取、MCP连接及首个模型请求之前冻结准确服务／模型的唯一有效费率；无匹配费率、币种不符或配置非法 MUST 零派发。每轮经核实的完整用量按冻结费率进行无舍入Decimal估算，核实后才允许工具或下一轮；取消／超时优先，未知费用暂停且保留已知事实。该阈值是报告用量上的继续规则，不承诺账单硬上限或把金额换算为安全token额度。

#### Scenario: 达线、越线与多工具批次
- **WHEN** 完整成功请求的累计估算低于、等于或超过阈值，且可能包含多个工具
- **THEN** 低于可继续；等于且无工具可完成，等于仍有工具或超过时暂停，停后零工具及零后续HTTP，不改写已成功请求为失败或退款

#### Scenario: 未知与极小金额
- **WHEN** 存在缺报、partial、delta、重复请求身份、费率冲突、算术精度损失或上溢／下溢
- **THEN** 暂停并保留可核实部分，不将未知当零；合法1e-24计算结果精确比较及持久往返，显式零费率仍须完整用量

#### Scenario: 在途改价与旧审阅
- **WHEN** 费率或费用阈值被编辑、删除、恢复旧值，或旧审批迟到
- **THEN** 在途run使用冻结依据，新准备及审批按稳定依据指纹核验，frozenAt不制造变化，revision／ABA使旧审阅失效，双run不共享额度

#### Scenario: 重启、清除与旧reader
- **WHEN** 费用数字进入回执、发生清除／自动维护、重启或尝试安装旧reader
- **THEN** 未保存定义也由独立Envelope版本保护；旧reader拒绝而不改数据，清除／TTL和旧快照围栏同步剥离已结束费用数字，保留阈值与执行身份，重启不重定价或自动继续

### Requirement: Agent 定义与运行分离
系统 SHALL 分离可复用 AgentDefinition 与单次 AgentRun，并保留模型/工具/策略版本。

#### Scenario: 运行中工具更新
- **WHEN** 外部工具目录变化但已有 run 正在执行
- **THEN** 系统继续使用已冻结范围或暂停重新评估，不自动扩大 run 权限

#### Scenario: 工作区定义保存失败
- **WHEN** 用户在Agent或工作流工作区保存，验证失败或文件写入前后抛错
- **THEN** 发起页面显示明确失败，保留全部编辑字段、输入和版本；沿用配置补偿恢复旧文件或原无文件状态，不显示成功

#### Scenario: 保存版本与未保存编辑
- **WHEN** Agent或工作流定义成功保存，或用户随后修改、导航离开再返回
- **THEN** 当前会话同步真实持久化版本并显示已保存状态；后续修改显示未保存，不把先前成功或规范等价但不同UTF8的文本当作当前草稿已保存

### Requirement: 自动化工作区的明确模式
系统 SHALL 将Agent运行与配置、Workflow运行与编辑及计划分为独立模式，固定模式入口与当前运行按钮；模式切换只改变呈现，不保存、重载或重新生成定义、步骤、输入和计划编辑稿。

#### Scenario: 当前草稿与保存定义
- **WHEN** 用户修改未保存的Agent或Workflow并往返不同模式
- **THEN** 保留原ID、步骤顺序、输入、预算原始编辑文字与保存状态，运行摘要明确说明使用当前草稿；计划仅使用保存定义且有独立编辑目标

#### Scenario: 下一次模型与工具摘要
- **WHEN** 运行页生成摘要
- **THEN** Agent使用agent场景，Workflow每个AI步骤使用workflow场景及定义覆盖的执行解析器；不读取凭据、连接服务或发现MCP，已选命令失效／停用时拒绝预览，MCP只列精确保存引用并在运行时核对

#### Scenario: 长流程与完整审阅
- **WHEN** 用户配置20步或展开大段固定输入／命令
- **THEN** 模式和运行控件不依赖滚到步骤末尾，长正文通过有限高度的完整只读控件呈现，不静默截断审批材料；重复控件的辅助名称包含目标或步骤序号

#### Scenario: 菜单与准确任务反馈
- **WHEN** 用户使用按钮或菜单运行
- **THEN** 两入口共用模式、模态和IME门禁，只在Run模式提交；反馈绑定实际返回的任务UUID，不因其他任务插入而误关联，接纳失败不伪造新任务或清掉上次接纳记录

#### Scenario: 计划稿与审批退出
- **WHEN** 用户切模式、关闭工作区或正常退出应用
- **THEN** 计划编辑稿属于窗口会话，保存失败保留编辑身份；审阅绑定原snapshot／revision／fingerprint，关闭后的旧按钮不能作用于新审阅，模态退场前不接受另一呈现；正常退出取消并等待自有计划操作

### Requirement: 有界工具回路
系统 MUST 让所有工具调用经 Broker，并支持步数、时间、token/可测费用预算及取消。

#### Scenario: 达到调用预算
- **WHEN** Agent 达到允许的最大工具调用数
- **THEN** 系统暂停或结束并给出原因，不继续循环等待模型自行停止

#### Scenario: 等待授权时取消
- **WHEN** 用户取消等待授权的 run
- **THEN** run 标记 cancelled，后续迟到的授权或模型结果不派发工具

### Requirement: 副作用回执与恢复
P2 系统 MUST 记录有副作用调用的 intent/result，重启后的 unknown outcome 不自动重放。

#### Scenario: 写入期间崩溃
- **WHEN** run 重启时存在 intent 但无完成回执
- **THEN** 系统标记 interrupted/结果未定并要求核对，不能静默再次写入

### Requirement: 冻结的跨轮token停止阈值
系统 MUST 将定义级可选已报告token阈值及内建只读Agent固定阈值纳入实际运行合同，按请求身份合并input+output累计，并在工具及后续模型派发前检查。它不是账单硬上限，不自动加额度或重试；原可测费用预算义务继续保留。

#### Scenario: 已达阈值或用量未确认
- **WHEN** 完整响应返回后总量达到阈值且仍需工具、超过阈值，或本轮缺报／不完整／身份冲突／回退／delta／溢出无法确认消耗
- **THEN** 运行暂停并保留输出和真实已知用量，后续工具及模型请求均为零；同轮可补齐partial不提前失败，恰好达线的最终答案可完成

#### Scenario: 准确下一轮输出额度
- **WHEN** Agent仍有已确认剩余额度并提交工具结果
- **THEN** Chat及Responses仅将下一次输出上限缩为冻结每请求上限与剩余量的较小值，历史／callID／phase／reasoning保持准确且先验证后修改

#### Scenario: 预算编辑及旧审批
- **WHEN** 运行中编辑profile预算、运行暂停／取消，或新尝试重新审阅
- **THEN** 旧运行继续使用原冻结阈值，旧审批不能派发已关闭run；新尝试核对当前定义／预算并创建新UUID和空累计器，不恢复旧队列

#### Scenario: schema4显式预算与回退
- **WHEN** 保存新配置或旧reader尝试安装／回退
- **THEN** schema4 Agent显式编码nullable阈值，旧1–3不接纳新字段且合法旧定义迁移为关闭阈值；缺失／非法新字段拒绝，签名reader门禁防止旧版重写丢弃预算

### Requirement: 第三方协议边界
P3 系统 SHALL 区分 MCP 工具适配与 ACP 外部 Agent 适配，不将进程隔离描述为 OS 权限沙箱。

#### Scenario: 导入 MCP server
- **WHEN** 用户启用外部 MCP server
- **THEN** 系统展示来源与实际进程权限边界，远端 annotations 不提升本机权限

### Requirement: Frozen effectful Agent tools

The Agent runtime MUST freeze the selected command and MCP tool scopes, validate arguments before dispatch, obtain invocation-bound approval for effects, persist intent first and retain unknown outcomes without replay.

#### Scenario: Cancelled approval arrives late

- **WHEN** a user cancels while a tool awaits approval and a late approval arrives
- **THEN** no intent or tool dispatch occurs, and the closed run cannot accept another call.

#### Scenario: Tool completed but receipt failed

- **WHEN** a tool may have effects and result persistence fails after dispatch
- **THEN** the parent run preserves an unknown outcome and cannot silently retry the tool.

### Requirement: Explicit external sources

The host MUST keep MCP source transport, protocol version, catalog revision and tool selection independent from model instructions and must recheck invalidation after asynchronous connection cleanup.

#### Scenario: Source revoked during cleanup

- **WHEN** a source is disabled while an older connection is closing
- **THEN** a late discovery result cannot reinstall its client or tools, and a cancelled stdio launch cannot start another process.

#### Scenario: Resource preview

- **WHEN** the user selects a listed resource or prompt
- **THEN** bounded text enters the selected preview as data and is not sent to AI automatically.

### Requirement: 独立服务互通与schema语义

系统 MUST 使用固定来源与完整依赖哈希的独立官方MCP服务验证生产adapter，原样保留服务端schema与协议；合法annotation和默认值不产生权限或偷偷填入参数，未知约束不得静默忽略。兼容修补不得改变原allowlist、逐次审批、来源revision、取消和输出预算。

#### Scenario: 官方工具目录
- **WHEN** 独立服务提供含title／default和省略additionalProperties的合法schema
- **THEN** 宿主按明确支持的JSON Schema语义接受并验证参数，保留原schema；未知约束拒绝并给出目录拒绝事实，零工具或只有握手不算互通成功

#### Scenario: 两版本两传输
- **WHEN** 使用owned环境的未修改官方服务进行stdio及loopback HTTP、2025-11-25及2026-07-28验收
- **THEN** 每格创建新连接，实际发现并调用工具，核对结构化结果和isError，断开后旧目录不可调用，并核对owned进程收口；无密钥且不访问个人数据

#### Scenario: 验收覆盖边界
- **WHEN** 时间服务的四格工具互通通过
- **THEN** 回执绑定KeyDock源、解释器、全部依赖及服务版本哈希，保留先前失败；未覆盖的真实resources／prompts、长耗时取消、其他服务和全产品验收继续开放

#### Scenario: 旧HTTP取消与会话生命周期
- **WHEN** 2025-11-25的已派发带ID请求被取消／超时、显式断开或重新发现
- **THEN** 宿主仅对仍在途的原请求发送一次取消通知，不取消initialize或notification；清理已知session时使用同endpoint／revision的原认证上下文发送DELETE并收口，迟到session仅能进入旧channel清理，失败保留未确认；2026-07-28仅关闭自身请求流

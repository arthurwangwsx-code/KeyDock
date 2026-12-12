# 参数命令的新尝试候选

日期：2026-12-13。本次继续完整八项目标，承接[定义编辑器](command-editor-2026-12-13.md)和[共享参数准备](command-preparation-2026-12-12.md)。canonical分支`integration/keydock-product-readiness`，父HEAD仍`5423221`，master为`c5f46d1`；编辑器和本次代码均为本地未提交WIP。产品、原生与发行状态仍PARTIAL，不使用旧发行资格证明这些新代码。

## 产品行为

历史中的直接CLI参数命令现在有源码候选可在原“准备新尝试”窗口重新填写。父窗口保留原结果状态、定义变化提示及未知效果确认；共享字段、精确argv／环境预览和Terminal本次同意来自同一`CommandPreparationDraft`。不新开另一个独立执行sheet，不将恢复操作改为普通运行。

新稿只取当前保存定义和默认值，绝不读取旧答案或旧输出。填入、参数审阅与持久准入是三个不同状态；Start在完整参数审阅、当前来源、未知效果确认及Terminal同意满足后才可用。只有原InvocationStore的durable begin成功才记admitted，并沿原`AttemptExecutionContext`保留新任务ID、logicalRunID、recoveryOf、来源出生与revision。

同源Review again保留本次填写，但清除参数审阅、Terminal同意和效果确认。定义或贡献代次发生变化时保留原文并明确要求取消后重开，不按位置、标签或同名字段猜着迁移答案。原定义fixed→form可在新审阅进入填写；form→fixed不回放旧答案，执行当前固定定义；已有打开的form稿遇到模式变化不能静默转型。

## 提交、预算与数据

host不独立接受任意Prepared＋Terminal Bool。只有父呈现可铸造`CommandAttemptSubmission`，封装精确DTO、参数revision、父review／nonce、当前owner及同意；host和intent接纳前后复查。子稿变更、同步通知关闭、未知确认撤销或来源变化都会拒绝未接纳的派发。任务接纳后使用冻结答案，关闭父窗口不撤销已经接纳的执行。

Parent和WorkspaceSession增加非Published变更／transition占位、staging与pending关闭／预算释放。参数模型安装前使用原全局SessionRetention预留；sheet与worker继续共享双owner预算，准确dismiss释放presentation，真实worker drain释放执行。没有新增runner、持久答案表或恢复格式；配置7／Envelope7／definitions4不变。

recent写入移到首次冻结派发围栏之后；否则recent自身发布的配置代次会使参数attempt误判为过期。其后仍复查任务取消与退出，不全局放宽来源检查。参数输出仍不自动进入材料，即使用户开启普通任务材料；用户明确保存结果的入口保留。Terminal仍需本次脚本同意，真实输出在Terminal管理。

合法大form不再整份复制进旧1MiB scope摘要；摘要只显示可执行文件和字段／绑定数量，完整准确argv仍在共享审阅中显示。UI为合法空choice提供名称，使用原Data(utf8)标签保留精确值；视觉等价的Unicode选项附顺序以区分，整数上下限可见。历史填写页由父ScrollView负责字段滚动，只有精确预览保留独立视口；普通准备页继续使用自己的字段视口。已保存默认值的来源有明确说明。

## 验证状态与剩余工作

`ParameterAttemptIntegrationTests`新增9个测试函数（含参数化故障与竞态）：合成printf真实argv／新答案与旧结果隔离、准确恢复关系及source revision、recent不自失效、落盘扫描、同源刷新、定义／贡献ABA、EIO三点零marker、intent等待期间改答案／强关、未知效果／Terminal同意与无封闭票据拒绝、合法大form、Session和phase发布取消。三位Agent只读复核推动封闭提交、scope摘要、滚动、空choice及输出文案修正；源码审查不证明编译、测试或原生效果。

本轮最初复核的4GiB完整检查正常门禁在等待30秒后退出75，receipt `run-888142c0c12e4e83bbda9374b63881c6`，测量`ce1cb682-7d06-404b-8e23-83a7b9f5aef2`，绑定attempt `e211db27-ddc2-4c87-8f35-05dd5ce02961`。Python／Swift测试未启动，之后新增代码同样未编译。最新验证与收口以同attempt的iSpec原始测量为准；此前Git记录门禁也未准入，不能把WIP当作已提交或已合并。

最终源码的4GiB完整检查也被正常门禁拒绝，退出75；receipt `run-2a367f8b72f14e309e8e8c3dcfd5657d`、测量`c4ac3390-08de-4e4d-97fc-4dc719d900bd`。8GiB Preview同样退出75；receipt `run-a6c2e7e4598346778629e83e1d22a384`、测量`c7ab7ac2-b712-4f15-94a8-cb9ce349ce77`，Xcode／安装／启动均未发生。复查实测285.34GB（265.74GiB）、其他活跃预留44GiB、buildHeadroom101.74GiB；既未达到500GB日常目标，也未通过当前任务准入，三者不混算。

元数据检查PASS：201份Markdown、14个固定引用、72项requirement、261个scenario、304个task，两个bundle的1331条中英文UI key。对应测量`16d29ebb-2289-4c70-bca5-b16f28d5cf90`／`7c71ce17-8e3f-4710-9dc2-59da7c1c02fb`／`7fa8e755-9fba-4002-b151-b488d159fecf`均绑定本attempt；这不等于Swift类型检查。新增专属参数attempt测试为9个函数，所有执行状态仍NOT_RUN。

61.3保持开放：需要实际执行上述用例、冷恢复／历史清除／全部故障矩阵及原生键盘、IME、滚动、VoiceOver、明暗与最小尺寸。61.4 Workflow／Agent参数预绑定未完成，旧自动化helper继续拒绝未准备form。全部22页截图、主线晋升、最低系统、真实模型、至少8小时含睡眠唤醒及正式发行继续开放。没有使用空间例外、降低预算、强退其他任务或推送代码。


## 运行验证阻塞复查与恢复

2026-12-13后续复查没有修改业务代码。同一阻塞连续出现在命令定义编辑、参数新尝试、当前验收复查三个goal turn：正常4GiB测试门禁分别为`run-c453ae6060e440f3a9c01dc4e1ece092`、`run-2a367f8b72f14e309e8e8c3dcfd5657d`、`run-12c4d205168c41acaeec93434e8d490f`，均退出75；前两轮8GiB Preview也未启动。当前receipt状态WAIT_TIMEOUT，任务准入实读空闲292542824448字节、其他预留13958643712字节、自己的预算4294967296字节，不满足正常准入；不能把120GiB硬底线、500GB日常目标或buildHeadroom当作已通过准入。

最新测量`6a01538e-dc7b-496f-a97d-e1ccc9faa130`绑定attempt `2405e663-2cc9-4127-9c8b-b88a3d7b990b`。本机没有属于本任务的构建／测试／App等待进程；该次等待已终止，不当作仍在后台运行。未获得专项空间例外，没有缩预算、绕过门禁、停止其他任务或扩大清理范围。

保留状态：canonical仍是`/Users/ai/project/macOS/KeyDock`，仅一个checkout；integration分支HEAD`5423221c60589dc3762f088a307723c5a416c8da`，master`c5f46d1e2aba7e16bca58f6edf2246d5ed07f6e3`。master之后9个候选提交均保留；37项WIP含本轮定义编辑、历史参数attempt和文档，暂存区为空，未提交、未合并、未推送。这里的保留仅指本机源码，不代表另行备份或云端同步。

只读架构审计没有发现可独立验证并推进发布验收的其他动作。61.4依赖Prepared解析、准确审批、intent和恢复，63.2依赖registry／冻结handler及旧Workflow golden，63.3依赖Agent事务／Broker／指纹与reader，63.4会同时改变taskHandles、取消、保护读取和drain；必须先编译并验证现有基础。Python reader／pipeline测试也属于受控测试，不能拆小预算绕过准入。元数据重复通过不补运行证据。

恢复时保留完整八项目标和唯一keydock-foundation任务账本：

1. 先复查当前Git／WIP／项目绑定与共享准入，不覆盖现有输入或复用旧包冒充新源；正常准入恢复或有明确专项授权后，再启动受控流水线。
2. 读取`ispec instructions apply --change keydock-foundation --json`并开始新attempt；以原4GiB预算运行`python3 scripts/keydock.py check`，修复实际编译问题，完成新旧Swift、Python、reader和既有golden回归。所有结果经changes measure与metrics记录。
3. 以原8GiB完整Preview流水线构建／安装准确候选，并以原2GiB隔离native-review证据预算运行合成场景；不读取正式个人剪贴板、选区、凭据或历史。完成参数四入口、定义编辑、fresh attempt、关闭与取消，再完成22主页面及关键二级状态的截图、AX、双语明暗／尺寸／IME／VoiceOver／多屏验收。
4. 验证相关现有基础后继续61.4与63.x及其余96项待办；代码审查、实际检查通过后才受控提交和fast-forward到master。最低系统、真实模型、至少8小时含睡眠唤醒与安装／升级／回退及发行资格继续独立验收，不把Git成功当作整体完成。

此记录不缩小目标，不清除任何未完成项；当前需要外部存储状态变化或明确任务授权才能继续运行验证。

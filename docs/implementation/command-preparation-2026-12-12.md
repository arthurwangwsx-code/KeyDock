# CLI共享参数准备页候选

2026-12-12开始，跨至本机2026-12-13收口，从`fb71f5a`串行继续任务61.2／61.3。在[参数格式与DTO](command-parameter-format-2026-12-12.md)基础上接四个用户入口、完整审阅和实际宿主。尚未编译／运行，master仍为`c5f46d1`，没有新App或截图；不把本增量称为完整CLI参数功能交付。

## 四入口与两阶段交互

Launcher／快捷键的贡献handler，以及Settings Run／Collection的launchSavedCommand，共用一个参数准备合同。ContributionOutcome新增presented：仅取得真实Workspace会话owner才返回，taskID为空；没有伪造UUID任务、不写intent／recent／Activity。专用Bool回调在打开窗口前后都检查准确呈现ID、可见窗口和当前来源，拒绝时不覆盖已有参数。

参数快捷键直接冻结ShortcutInvocation并请求准备页，跳过通用Launcher选区捕获；旧快捷键generation围栏保留。打开准备页只隐藏Launcher，不恢复原应用焦点。普通runCommand仍是不会暗中弹UI的执行API，未准备form继续明确拒绝。

每字段区分默认／自定义／省略，保留空文字、false、无默认值和非法整数的不同状态。默认摘要来自定义，切回默认不显示残留custom文字；custom原文保留供切回。Choice使用Data(utf8)标签，路径选择绑定呈现／字段／输入revision，迟到结果先释放自己的槽再丢弃。字段有独立辅助名称，首次聚焦与验证失败焦点只在对应事件触发；真实键盘／VoiceOver／文件选择体验仍待验。

先填写，再明确审阅。审阅一次性冻结PreparedCommandInvocation，完整JSON逐项显示executable、argv、cwd、environment、timeout及执行模式，原生只读文本独立滚动；修改答案撤销旧审阅。Run按钮和App唯一⌘Return菜单owner只提交这份冻结对象，后台AI／Agent／Workflow不可接收同一按键。IME拒绝时不创建任务。

## 身份、收口与文本预算

按唯一command ID保存进程内generation与完整定义摘要。目标A→B→A、删除同ID重建及贡献停用／再启用使旧准备失效；语言、recent、其他命令和数组顺序不误伤当前填写。review与提交另核对精确贡献epoch／声明，不悄悄读取新定义或重解参数。

draft mutation、Session transition及请求回调分别用非Published占位；staging持有正在发布的incoming owner，支持willSet通知中的按ID取消。同步关闭请求记pending，当前变更结束后兑现；未出现的owner立即清除，已出现的sheet等准确onDismiss。旧回调不能清空新准备页。进入队列前的同步admissionCheck再核对关闭和来源，拒绝时释放仅本次取得的执行预留。

准备对象计入原SessionRetention全局文本预算。预算覆盖最多32字段原文、定义快照、JSON最坏转义及冻结执行对象，容量不足时拒绝呈现且无残留预留。sheet和执行双owner共享一份预算：无论先dismiss还是先worker drain，都在双方收口后释放。CLI读取流结束后显式等待ProcessRunner真实worker完成，再释放执行预留；不创建第二任务系统。

## 队列、intent与数据

确认后沿用reserveExecution → queued任务 → beginOwnedReceipt → 取消检查 → ProcessRunner.run(Prepared)。返回UUID表示队列接纳，尚不代表intent成功或进程启动；容量拒绝保留答案，intent失败留下准确失败任务，不自动重试。参数recent只在intent成功后写入。

授权resource在内存中绑定定义加实际argv，receipt.configurationFingerprint与RunDefinitionReference仍只定位原保存定义。任务与恢复详情接入unretainedCommandParameters／Envelope7，不保存答案或其稳定执行摘要。参数命令跳过自动TaskMaterialCapture，即使全局自动保留开启也仅在本次内存显示输出；用户仍可明确保存结果。命令自行回显／写文件与App保存答案对象是不同边界。

交互参数命令完整接入现有Terminal交接，但必须在审阅后单独同意本次私有临时脚本；编辑参数撤销同意。脚本在真正开始时自删，NSWorkspace acknowledged只说明打开请求收到回执，并不证明脚本已执行／已删除。notSubmitted／rejected清理脚本，unknown保留且不重试；UI明确说明可能遗留与交接后无法撤回，不能称所有答案始终纯内存。

## 当前证据与未完成范围

新增CommandPreparationTests已写：四个库级入口、真实printf argv、ShortcutInvocation API、默认／false／omit／字节精确choice、路径迟到、源ABA／贡献关开、输入法门禁、incoming取消／review通知hide、容量失败保稿和取消、双owner释放、journal写前／rename后EIO零touch、开启材料时落盘哨兵、冷恢复、注入Terminal的拒绝／unknown／ack及脚本字节／权限。测试数据均为owned合成目录；Terminal opener注入，不打开真实Terminal。App真实热键与窗口焦点未被这些测试替代。

实际4GiB／2CPU／4GiB内存／checkout独占的Swift定向＋Python完整流水线被正常共享空间门禁拒绝，退出75，测试未启动。receipt `run-748f8a6a01d54233b618d0fe18b0841c`、测量`be967a23-bfeb-4bff-a1db-b7da17c8d4cf`。准确源Preview构建／安装的8GiB外层门禁也退出75，receipt `run-926bb99c0eda4898ba6b842340861fc4`、测量`b04702b9-8fec-4f09-bbe0-5d2422ced104`；Xcode、安装与启动均未发生。二者绑定attempt `8ec421b5-1258-4347-9436-41ef82671cd6`；之后的源级收口修正同样未编译。

三位只读Agent推动修正默认展示、路径revision、关闭重入、文本预算、staging取消、App owner复核和测试API标签。新增29条Feature／1条App双语文案；文档／本地化／规格检查另记本attempt测量，不冒充Swift类型检查。没有获得空间例外，没有修改预算／阈值、强退其他任务或晋升master。

实际静态检查通过199篇Markdown／14参考／71要求／254场景／304任务、1253中英文key／两个bundle、strict iSpec及git diff检查，测量`2ca9ff2b-de0a-428a-96f3-8bd5790ebfc1`、`2e6633eb-7a92-4d71-aae8-85040040e6b3`、`98865ff0-b32f-4aec-8cfb-824f46128622`、`b2a1edb6-21f3-47a7-b05e-f54362b464ff`均绑定本attempt。这些检查没有运行Swift解析器、类型检查器、测试或原生UI。

仍须完成Commands表单定义／字段／argv编辑及原始稿来源，Workflow按stepID绑定、Agent用户预填和完整审批预算、新attempt重新填写。当前新attempt在旧式review前明确拒绝form，避免生成错误intent；这条用户路径尚未完成，不能以“重新点Run”替代恢复合同。实际进程取消／终端全部边界、真实快捷键、长期／最低系统、全部尺寸／中英明暗／IME／VoiceOver及22页截图继续开放，全八项目标不缩小。

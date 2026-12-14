# 2026-12-14 产品后续实施与发行记录

## 范围与协作

用户本轮明确授权多Agent继续实现、提交代码及向既有GitHub仓库打包发布。规范工程仍为`/Users/ai/project/macOS/KeyDock`，在`integration/keydock-product-readiness`上串行集成；主Agent是唯一工作区写入者，三名子Agent分别承担核心实现提案、原生界面提案、发布与生命周期审查。原有P0–P4及59–63任务没有被本次发行目标替换。

## 上下文导入取消竞态

基线`908da1a04b27cdb053f972e88a08a7488e39b1f2`在发布任务后、worker句柄绑定前，允许同步观察者取消或开始退出。旧worker只检查Swift Task的取消状态，因此仍会调用文件/OCR工作，并把结果写成失败。

新增真实store回归分别在这两个时点触发取消和退出，检查工作调用次数为零、无结果/上下文写入、任务与持久回执均为cancelled且执行预留释放。首次运行两例产生6个失败断言；修复在开始实际读取前、返回后及输出通知后同时检查应用退出与任务取消集合，错误路径也保留取消状态。修复后整组13项文本上下文测试通过。

| 验证 | 实际结果 | iSpec测量/共享执行收据 |
|---|---|---|
| 精确基线Preview Release构建 | PASS，优化App构建 | `78b42ef0-5a22-467d-ba75-bec2123b0c68` / `run-d08704cebb974c458c955772823b2c37` |
| 新取消/退出回归，修复前 | FAIL，两例共6个断言 | `7cba58d6-eab8-4bc6-9687-f77ee90f550c` / `run-27014b51795a4377b17f9ce8c6a3d588` |
| 修复后TextContextInputTests | PASS，13项 | `b9283258-ae16-4b8c-96f6-3f6797828437` / `run-44aa058bb7dd46c686906a9c3b749a40` |

以上只收口上下文取消代码合同；完整App、自动化、跨入口和系统原生矩阵继续单列验收。原始执行日志保留在本机`.local/alpha34-context-cancel-{red,green}.log`，iSpec apply沿用原运行attempt，不改写历史失败。

## 配置发布事务收口

`configuration`改为公开只读的Published快照。设置、工作区、API、快捷键和隔离Review持久化发布必须持有本次事务token；token在writer或任何通知之前取得，并覆盖后续设置/工作区反馈。公开调用者不能再在willSet通知中直接覆盖配置；本会话权限暂停和测试fixture也经同一不重入入口。Recent更新改为先形成候选，再持久化后发布。

新增四条入口的同步writer/Published/反馈重入测试，验证嵌套会话更新与设置保存均被拒绝，外层成功且磁盘与内存一致。原API/文件/快捷键失败补偿、Agent来源、剪贴板权限及材料暂停合同一并验证：7组53项测试PASS，iSpec测量`d1cd8ddd-a106-444a-a688-237533a5bb41`，共享收据`run-0274b809e9bc49168b6be3a580880e66`。测试fixture中的直接赋值和可变方法已迁移；迁移初次编译发现的遗漏保留为失败记录，没有将编译失败算作执行通过。

配置独立复核进一步找出材料撤权通知和快捷键重试两个入口未持有事务。新增3个场景在修复前实际产生9个失败断言（测量`aa53ad25-9ff5-4913-9519-da26cf2d90a0`），修复将材料/剪贴板暂停与快捷键重试从入口到反馈保持同一token。29项相关回归PASS（`1638e79d-7ed1-43d4-8660-b69b2674945b` / `run-a030174a8f054f8c8725cbdf0d5c6ef0`）。共享资源等待按调度器正常排队，未跳过资源门禁。

## 空状态与自动化指引

AI空状态改为内容与按钮紧邻；Tasks增加新AI任务/Commands入口，保留内容库和剪贴板空态增加相关设置/返回入口。Agent与Workflow预览复用实际模型解析及编译器，将错误投影为明确下一步；纯本地Workflow无需AI服务。11项自动化预览/会话回归PASS（iSpec `175f12e7-d152-40cb-b9b9-90d381ddcda8`，共享收据`run-e46624af488e4519adce852fe5f92d6b`）；中英文1348个键检查通过。原生布局和点击结果仍待最终候选App实测。

## TaskRuntime 生命周期收口

ExecutionCore新增唯一worker注册表，登记先于Published通知和外部回调，取消与等待绑定本次任务birth。九处宿主创建点和草稿关闭、历史删除、退出等读取点迁移到同一runtime；任务UI状态、预算及持久回执继续由既有宿主管理。Process消费者等待真实结束，Terminal只在实际提交边界成为不可撤回；回执owner的异步清理加入同一birth的完成屏障，避免旧任务误清理复用UUID的新任务。

取消晚挂载、进程drain、Terminal提交、草稿关闭、退出、历史及预算回归合计9组68项PASS（59项Workbench及9项ExecutionCore），iSpec测量`9d05a07e-cda1-4f9e-9fe2-1fcd377b3589`，共享执行收据`run-fdbe8f5c81214a09b85972e88ecc0f69`。前两次编译暴露嵌套测试宏问题，修正后实际执行通过，失败记录保留。独立复核确认无第二份worker真相；没有据此声称已完成统一内存预算或完整系统稳定性矩阵。

## 参数化自动化与显式本地文本能力

Workflow逐步骤保存literal／stepInput／promptAtRun／omit绑定，缺省使用字段默认值；同一命令不同步骤分别准备答案，前序输出到派发前才解析，日程仅接受静态可解析绑定。Agent参数由用户预填并冻结，模型仍只能提交空对象；准确argv、cwd及模型空对象参与逐次审批，转义后的摘要上限在预览／启动及凭据读取前统一校验。表单保留空字符串、false、omit和默认值的区别；非法整数保留原文并阻止运行，命令／步骤身份及A→B→A变化清除旧答案。

运行答案仅属于本次呈现与执行；参数化自动化禁止自动捕获正文，回执只记录新输入形态，重新尝试必须重新填写。保存的字段默认值与Workflow固定值仍属于定义；用户也可以在核对后显式保存可见输出，因此帮助／隐私不使用“参数绝不会落盘”的过宽承诺。

统一trim v1现投影到Tools显式文本输入、Launcher／快捷键导航、原Workflow transform与Agent显式内置allowlist。直接文本使用generic receipt及cooperative worker，不冒充AI或CLI恢复任务；导航不读取剪贴板或选区。Agent默认内置范围为空，错版／禁用在provider前拒绝，已选能力冻结后经现有Broker和intent屏障执行。新增allowlist以独立精确版本引用表达，不复用CLI UUID或MCP名。

配置schema8、自动化参数Envelope8及definitions5共同迁移；resources仍为4，旧固定命令及空内置allowlist的历史fingerprint保持不变。所有旧header混入新字段的用例保留拒绝保护；尚未把安装／回退资格当作通过。

实际联合验证29组182项PASS（Workbench141、Execution11、Command5、Automation13、AI12），iSpec测量`9948b26a-ae96-4e99-8081-2ed90fb8c7f8`，共享收据`run-e79df6f9a6204ed9a5c9cb828820dffd`。测试覆盖真实printf argv、loopback模型往返、NFD／NUL／空结果、默认空授权、未授权工具零intent、故障intent零handler、首次Published通知取消／退出、准确出生stamp、答案哨兵不落盘以及既有迁移／fingerprint回归。先前失败包括测试宏、旧stamp及Broker追加空对象合同的夹具遗漏；保留失败记录并补强断言，没有放宽生产约束。中英1387个UI键检查PASS。后续完整检查、准确源App原生观察及发行资格独立记录。

## 准确源App与原生验收入口

候选`2279a6c5cbbb262d5dcbf92811b0e60b0ca60319`的alpha.34／build34优化Preview构建PASS，iSpec测量`ec70c04a-a064-43d0-ad9c-6b13902f6c34`，共享收据`run-c73b310c506b46b1a1c69fdc6c18a601`。首次owned native进程实际完成启动并正常退出，但桌面控制器未枚举该App，因此没有将进程exit0作为UI验收通过。

只读诊断确认实际App已finishedLaunching，阻塞来自控制器只列出regular App而本产品采用accessory策略；没有改动共享桌面服务或权限。验收入口仅在Preview编译、SafeSmoke、显式owned fixture及既有目录校验／lease通过后切换为regular，并从普通工作区开始，避免仅有随失焦隐藏的非激活LauncherPanel。保留真实子进程退出收据。此入口用于窗口、表单和内容观察，正式accessory模式的焦点、实体热键及目标还原继续单列。

## 发行准备审查

新增公开历史`d116f51..908da1a`共14个提交，233个最终变更文件、346个新增历史blob。审查实际覆盖47/47张新增窗口截图及图片元数据、文本新增内容和AX证据；未发现真实凭据或个人正文。当前范围只覆盖该增量，本轮后续提交和媒体还要复核。

既有`devspace-release`公证profile已用只读历史命令验证可认证；仅记录统计，不读取或导出凭据。新发行仍须独立取得同源完整检查、CI、真实签名、公证与回下载校验结果。

## 准确源原生观察的实际边界

`ef45c4cc2d9e3edf46f84d54827d4e62c4cb315f`的干净DebugPreview包完成构建（测量`67b9006c-08e6-48d7-be69-fb634e2d5583`，共享收据`run-17f506ee3add49109c8016d86061d3d5`）。owned regular fixture的bundle SHA-256为`bd87eb317a29e38b748557e88d1cc2fb3bd47a2a01b3293e1b70951b63d16d7d`。实际观察到工作区Tasks空态及相邻操作按钮，以及AI动作设置页中可读的“新建动作”按钮。

原生交互仍为PARTIAL：桌面控制器将一次打开设置的AX动作标为未知结果并锁定后续物理GUI操作。独立窗口观察确认设置已打开，但原动作没有冻结的后置条件，普通observe不能替代恢复协议要求的typed wait证明；已请求用户确认，没有绕过该安全门。随后按准确PID及包路径正常终止owned App，实际子进程exitCode为0；此退出只证明进程收口，不证明创建／取消／保存、六类运行表单、文件选择器或完整原生矩阵通过。原生测量`aea9c1b1-fe17-4a9f-af1d-deda930ee662`，共享收据`run-6f06a33c4ee34d9ea7ee0efadf29655c`；64.2及相关61.5／63.5义务保持开放。此前的优化Preview构建与本次DebugPreview观察按各自准确源单独记录。

## 完整本机资格与同源CI

准确发行源`ef45c4cc2d9e3edf46f84d54827d4e62c4cb315f`在干净工作树完成一次完整`make check`等价入口，全部阶段PASS：205份文档、1387个中英文UI键、220项Python发布脚本测试、1358项Swift核心测试、9项独立Terminal测试以及1项真实Vision OCR测试。Swift实际执行合计1368项；声明inventory为1347项，参数化执行数量单独保留。OCR按生产accurate／automatic-language／language-correction配置对owned合成图实际执行两轮，均识别预期内容。资格主机为Apple M1 Pro、macOS 27.2、Xcode 27.2；这不扩展为最低系统或云端OCR资格。

完整检查iSpec测量`e3ef11a4-59f6-4249-8c07-6af48f5e5c7c`，共享收据`run-816d2ff046514c94b13f32482c5e213f`，本机记录`.local/pipeline/20261214T074809623743Z/qualification.json`。公开资格摘要SHA-256为`6208333654825c6d891520880bd5c1c0aa62f0dd8cd6f1a42d6f0a875cb730bd`。

完整检查结束后才受控快进master，保持同一SHA和clean状态；24个先前未同步到origin/master的提交已全部推送。[准确源GitHub core CI 49238858646](https://github.com/arthurwangwsx-code/KeyDock/actions/runs/49238858646)为push、master、同一完整SHA，实际completed／success。云端core CI不冒充本机生产OCR资格。

发布前独立公开内容审查覆盖原`d116f51..908da1a`的14提交及47张截图，也覆盖本轮`908da1a..2279a6c`的192个新增历史blob及`2279a6c..ef45c4c`的5个新增历史blob；后两个增量均为文本，没有新增媒体、真实凭据或个人正文。此结论不将既有整个仓库的历史当作新的全量安全审计。

## alpha.34实际发行与下载

[KeyDock v0.1.0-alpha.34](https://github.com/arthurwangwsx-code/KeyDock/releases/tag/v0.1.0-alpha.34)已于2026-12-14 16:04:21（UTC+8）公开，GitHub状态为`isDraft=false`、`isPrerelease=true`，build34。tag固定在上述准确发行源。正式包为Release配置、Apple Silicon arm64、最低构建目标macOS14.0，`safeSmoke=false`，包含Developer ID签名与Hardened Runtime；App和DMG的Apple公证均Accepted，staple／validate／Gatekeeper阶段全部成功。

| 公开资产 | 字节数 | SHA-256 |
|---|---:|---|
| [KeyDock-0.1.0-alpha.34-macos-arm64.dmg](https://github.com/arthurwangwsx-code/KeyDock/releases/download/v0.1.0-alpha.34/KeyDock-0.1.0-alpha.34-macos-arm64.dmg) | 6661951 | `aa06802d1a55c0fff36dd47bd3e13c5612d3ff34f28d58199908a1791f04f7b8` |
| [KeyDock-0.1.0-alpha.34-macos-arm64.zip](https://github.com/arthurwangwsx-code/KeyDock/releases/download/v0.1.0-alpha.34/KeyDock-0.1.0-alpha.34-macos-arm64.zip) | 6056063 | `f040c25f6a909caeafdc5bbf58d7b591527f0176af2141f15b56bd0822a04247` |
| [release-manifest.json](https://github.com/arthurwangwsx-code/KeyDock/releases/download/v0.1.0-alpha.34/release-manifest.json) | 5714 | `b1bdd76ad80ea6fe600f4f2e486bd190aee44a69c5c80a0eab6ed6d6143e9bf8` |
| [SHA256SUMS.txt](https://github.com/arthurwangwsx-code/KeyDock/releases/download/v0.1.0-alpha.34/SHA256SUMS.txt) | 298 | `f4dd1bba7c29f88482d60a2e1383f589be39e4ed6be1933d84c61b3601843ddc` |

`make ship`测量`379e774d-924e-44c6-8544-a7eaeeecac9f`及共享收据`run-2fb76470388e4afda59e254708e08dd9`均exit0；`.local/pipeline/20261214T075422345044Z/ship.json`最终为`published-and-verified`。流水线在公开前后实际回下载资产、校验哈希及ZIP／DMG中的App身份，随后单独执行`make verify-release`再次PASS（iSpec `2929d07b-d56a-4632-a11c-ac8d0df1dd42`，共享`run-06026e00edef4ad4a04873f25f34f76e`）。本轮没有用旧App、旧CI或草稿状态代替最终发行证据。

GitHub在公开发行后自动触发的[Verify published release审计49240696728](https://github.com/arthurwangwsx-code/KeyDock/actions/runs/49240696728)也已completed／success；事件为release，headSha仍为准确发行源ef45c4c。独立只读审查同时核对公开四件资产的名称、大小、服务端SHA-256与本机清单一致。

本节是发行后的证据文档追加提交；它不重写tag或已发行资产，也不把文档HEAD当作原构建SHA。完整产品接受度继续为PARTIAL，未完成的原生交互、正式accessory焦点／热键、IME／VoiceOver、多屏、最低系统、外部模型质量、8小时含睡眠唤醒驻留和正式安装／升级／回退矩阵仍由原iSpec任务承担。

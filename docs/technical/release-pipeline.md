# 构建、调试、安装与发行流水线

2026-12-04 alpha.33已公开并通过独立本地／GitHub回下载审计，准确源ef95892；正式本机App尚未替换。完整12GiB构建与已有候选4GiB恢复分别记录，工作镜像元数据归一化后仍须原App摘要、文件系统、签名、公证及全部资产核验。[交付证据](../implementation/alpha33-release-2026-12-04.md)与[可复用恢复入口](dmg-verification-cleanup.md)保留各阶段失败和待清理状态。

2026-12-04发行恢复：发布环节每次核对准确镜像SHA、缓存inode、OS只读自有挂载、App身份及Gatekeeper；只有验证成功后的已知CoreDeviceService／模拟器关闭卸载拒绝可单独记pending并继续发行。缓存保留独立输入，重试重新验证并复用同一挂载；未知错误、超时或身份漂移继续停止。安装仍走严格卸载流程。实现与实际资格边界见[恢复记录](../implementation/dmg-cleanup-recovery-2026-12-04.md)及[技术合同](dmg-verification-cleanup.md)。

2026-12-03独立Review补证：418e937的原12GiB／2CPU／4GiB流程完成真实优化构建、旧配对归档校验、Developer ID签名与最终绑定；实际30处codegen线程均1。与此前两CLI／普通App证据共同覆盖任务54的四条构建路径。原生权限拒绝与scope失效另行记录，不将编译／签名成功当作桌面操作通过，见[本轮复查](../implementation/desktop-review-current-2026-12-03.md)。

实际App补证：98749b3的原8GiB／2CPU／4GiB内存整段流程已完成完整本机检查、优化Preview及两次合成原生启动，测量`f47ada87-cfe3-406b-b57a-8a79ea5728c5`为0。实际App日志`.local/pipeline/20261203T130821735334Z/build-preview.log`保留-O／WMO且最终线程值全部1，正常退出后自有服务／App均结束。此前5a55ad1的两CLI证据仍只归属工具，独立Desktop Review实编和正式发行继续分别验证。

实际CI修补：59e2399的性能CI47101461361失败，原工件15715649470显示Swift Build后端把显式num-threads1后追加为3，日志围栏正确拒绝，未获得性能结果。性能探针改为本项目两个独立Xcode tool scheme，与App复用相同的受控构建设置及固定Release DerivedData；不切换到已弃用的SwiftPM native后端，不降低-O／WMO或50ms预算。两个scheme只构建对应CLI源，探针路径与实际产品一致；真实有界构建和新CI继续验证。

2026-12-03并发增量：cab6080的优化Preview日志显示，只有xcodebuild jobs2仍会生成WMO的num-threads10。非轻量统一入口现在申报写锁、2CPU／4GiB内存，原存储预算不变；App、独立Desktop Review及性能探针均使用Xcode的`SWIFT_USE_PARALLEL_WHOLE_MODULE_OPTIMIZATION=NO`保留-O／WMO而关闭内部并行codegen。共用`scripts/compiler_budget.py`先通过`-showBuildSettings`检查目标有效设置，再检查实际编译日志；设置缺失／错误或显式线程覆盖在编译前拒绝，实际日志按每条命令的最后一个线程参数核对。设置预检不等同完整执行计划，依赖模块最终仍以实际日志为依据；实际日志违规则停止后续打包／签名。

真实首轮测量`2ed59b8f-4ac3-44c1-a9fa-7d5d8f5d5575`以1失败：Xcode27.2明确移除`-dry-run`，并未开始编译、性能采样或后续完整检查。独立help测量`df1be9de-c4e9-4a20-8713-093969ad1df1`确认当前支持的`-showBuildSettings`；本工程改用该预检，不伪称存在完整干运行计划。命令行设置优先级按Apple[目标设置文档](https://developer.apple.com/documentation/xcode/configuring-the-build-settings-of-a-target/)核对，实际codegen仍单独验证。

ec01a92的性能CI47105957259／job144251711619另在XcodeGen缺失处失败，尚未调用Xcode；现在从官方[2.43.0 Release](https://github.com/yonaskolb/XcodeGen/releases/tag/2.43.0)准备与本机一致的工具，固定ZIP SHA-256 `a4847ed77d3341a4d24049bc4424a3babca4c94ff1dcaaee923eaca2b32c678f`，只加入runner临时PATH。测量`7f90eecf-7029-4f08-8045-11f85b55bef5`已从官方资产核对4275931字节、摘要及bin布局，未执行下载工具；实际CI安装仍单独验收。

设置依据为本机Xcode27.2随附Swift.xcspec的parallel-WMO开关；线程模式参见Swift官方[Driver说明](https://github.com/swiftlang/swift/blob/main/docs/Driver.md)及[编译性能说明](https://github.com/swiftlang/swift/blob/main/docs/CompilerPerformance.md)。最新196项Python／文档／本地化检查已通过，原8GiB预算内的实际有界构建仍待验，不能仅据传参认定已生效。此增量不放宽签名、公证、同源、存储或安装保护。

2026-11-23。统一入口为 `python3 scripts/keydock.py`，Makefile提供短命令；Python3.9+标准库、Xcode27.2、XcodeGen、Git与GitHub CLI即可运行。版本／build、架构、bundleID、签名team与目标仓库由 [release/config.json](../../release/config.json)管理。

2026-11-25个人Mac补充：统一CLI在共享`build_storage.py`存在时自动包裹整个命令，包括release内的检查／构建／导出／安装／上传及回执；已持有外层租约时仍经共享工具验证后复用。可用`PERSONAL_BUILD_STORAGE_TOOL`指定治理器，显式配置缺失时失败，不转未包裹编译器。其他开源开发机及CI未部署此个人工具时保留原工程容量检查。

通用Swift／iSpec原生命令须在整段外层使用`python3 /Users/ai/project/_workspace/tools/build_storage.py run --source-root <canonical> --expected-gib N -- COMMAND ARG`。日常目标至少300 GB（优先350 GB）、物理硬底线120 GiB，按status的活跃预留和buildHeadroomGiB准入；当前KeyDock为admission-only，不自动扩大清理白名单。复用固定缓存，保留各平台最新完整可用发行／导出、必要当前缓存和引用中的失败证据；历史可再生产物须经任务owner核验后精确清理。结束记录源身份／退出状态／证据位置并仅收尾任务自有scratch。空间治理与产品验收分别报告。

DMG与ZIP中App的一致性通过独占目录只读挂载验证。系统阻止正常卸载时，流水线保留卷并停止安装，输出准确路径和有界的系统诊断；若验证与卸载都失败，两种原因同时保留。不要强制卸载或停止CoreDevice等系统服务；系统状态恢复后，核对该卷仍属于本次镜像与目录，再执行普通卸载并重新运行完整安装。

```mermaid
flowchart LR
  Source[已审查源提交] --> Check[文档 / 本地化 / Python / Swift测试]
  Check --> Preview[隔离Preview / 调试安装]
  Check --> Release[Release archive / 完整SHA与版本]
  Release --> Sign[Developer ID / Hardened Runtime]
  Sign --> Notary[App公证Accepted / 装订 / Gatekeeper]
  Notary --> Assets[最终ZIP / DMG签名公证装订 / SHA256]
  Assets --> Install[身份核验 / 正常退出 / 原子交换 / 回执]
  Install --> Rollback[核对双方身份后回退]
  Assets --> Draft[精确tag的GitHub draft]
  Draft --> Verify[回下载 / 解包 / 验签和摘要]
  Verify --> Publish[公开prerelease / Actions资产复核]
```

## 工程入口

| 命令 | 行为 |
|---|---|
| `make doctor` | 版本、Git状态、工具与公证profile是否配置，不读取凭据正文 |
| `make check` | 分支、文档、本地化、Python流水线边界、Swift测试与lifecycle helper编译 |
| `make performance` | Release合成查询原始样本与50ms预算；自有进程采样见[性能采样](performance-sampling.md) |
| `make debug` | 构建隔离Preview，正常退出旧Preview，原子替换到用户Applications并启动 |
| `make desktop-fixture` | 构建独立的三个合成文本窗口宿主，保留全新App与收据，不启动、不替换生产数据 |
| `make build` | 只构建允许WIP的Preview |
| `KEYDOCK_NOTARY_PROFILE=<profile> make release` | 干净提交的Release archive、签名、公证、装订、Gatekeeper与最终资产 |
| `make install` | 核验当前版本包的ZIP／DMG同源同字节App后安装至 `/Applications/KeyDock.app`，保留旧App与回退凭据 |
| `make rollback RECEIPT=<receipt.json>` | 核对当前包／备份，正常退出目标后回退 |
| `make publish` | 核对源／master可达性／tag，补齐draft，回下载通过后公开 |
| `make ship-plan` | 只读检查master、远端、版本tag与发行说明，预览本机发布步骤 |
| `KEYDOCK_NOTARY_PROFILE=<profile> make ship` | 一次执行本机检查／签名公证打包、精确tag、draft回下载验证与公开后复核；默认不安装 |
| `make verify-release` | 下载当前版本，核对摘要、tag、实际签名／公证与Gatekeeper |

check与build要求工程所在卷至少2GiB可用空间，doctor的buildStorage返回实际值与准备状态。容量不足时在编译前失败，check仍记录失败attempt；不会自动删除缓存、修改源码或复用该次失败为发行资格。临时调试缓存只能在确认无本工程活动构建后按准确目录清理，保留发行资产、回退包和验证证据。

2026-11-27建立一键入口；2026-12-14按当前用户Git规范在命名分支串行开发，master保持唯一长期稳定基线。默认运行 `make ship-plan`、`KEYDOCK_NOTARY_PROFILE=<profile> make ship`。在命名分支更新版本/build和说明，小步提交并完成相关检查与评审，再受控fast-forward回master并按已有授权推送。ship只接受干净且与远端master完全一致的源，校验origin读写目标，拒绝旧版tag复用。复用当前合格的本机检查、等待同源core CI（最多10分钟，失败不自动重跑）；如最新本机检查失败或资格过期，显式重新 `make check` 后再试。已有冻结候选/完整DIST直接恢复验证，不重复archive；无候选才新建本机Release包。包验证通过后才创建/推送精确tag，再上传draft并回下载；发布后复核本地与远端manifest一致。`ship --install` 显式在公开验证通过后安装；默认不替换用户App。每次ship在 `.local/pipeline/<run>/ship.json` 记录最后完成阶段。分步 `release`、`package`、`publish` 保留（publish不隐式创建tag）。已存在版本只复用相同源和摘要；签名时间戳使重复构建字节不同，不承诺逐位可复现。

公证／打包中断按[冻结候选与公证恢复](release-candidate-recovery.md)处理。`.local/release-delivery`和被引用candidate是协议状态，不能当可重建缓存清理；package默认继续原候选，unknown无ID不自动重投。已Accept的输入不修改，装订在独立副本进行。

Swift检查采用互补独立阶段：主体、Terminal生命周期和生产Vision OCR。原有两秒退出／回执时限断言不变；完整本机任一阶段失败或没有匹配用例都会停止。`--jobs 2`仅限制构建并发，不会串行Swift Testing的MainActor套件；拆分避免大批合成磁盘／主线程工作污染时间测量，不表示繁忙系统具备硬实时保证。完整本机合并覆盖全部Swift用例，云端scope另行标识，禁止失败后自动fallback或重试变绿。

从alpha.4起，测试清单分为core、Terminal和生产Vision OCR三个互补分区，发现的清单必须包含精确OCR用例，分区非空且无遗漏。参数化用例使执行数量可高于声明数量。云端`check --ci`仅运行前两个分区，summary明确`system OCR: NOT_QUALIFIED`；此前VM上的真实OCR错误保留，不宣称云端识别通过。完整本机check还必须独立运行生产OCR，先在新测试进程提取，再重复提取同一合成PNG；校验accurate／revision3／自动语言／纠正／支持CPU设备配置和实际识别结果。该阶段180秒超时即失败，只结束其独占验证进程组。

干净源的完整检查生成受控资格回执，绑定完整SHA、version/build、实际系统／芯片／工具链、测试清单摘要、生产代码／资格测试／门禁源码摘要、图片摘要及每轮判定、各阶段原始日志摘要。App BuildInfo包含资格摘要；schema2发行manifest携带对应资格和同SHA的指定push core CI记录。构建、打包、既有DIST重用、publish均重读实际本机日志和源码核对；回下载再验证App摘要、tag源文件和指定CI结果。缺资格、云端scope、模式不符、漏OCR、失败／超时、源变化或日志被改都会拒绝。摘要用于绑定证据，不是硬件远程证明；实际系统与更广产品验收仍分别报告。alpha.1／alpha.2原资产继续按旧schema复核；未公开的alpha.3候选保留原字节，不补造新资格。

Release构建前后还比较资格与当前OS build／Swift／完整Xcode及SDK版本。完整clean检查记录running／failed／passed，后续失败或未结束会阻止继续消费历史PASS；新完整PASS后才恢复。资格锚点和对应原日志须保留，重复同源检查不会覆盖已装入不可变包的摘要。ZIP与DMG不仅验签：DMG只读／nobrowse挂载到独占目录，核对内部App的源、版本、build、资格及整个bundle摘要与ZIP一致，再精确正常卸载；不选择用户现有卷、不force detach。`make install`消费已核验发行包，避免误装build目录里残留的旧候选；旧alpha.3缺资格，默认安装拒绝。

alpha.24配置reader为[1,2,3]、writer为[3]；旧包副本即使验签成功，也不能在配置升级到3后无条件回退。配置probe包含null待迁移状态，安装／回退在替换前拒绝不兼容reader，原数据保留。

普通隔离 Preview 通过 `native-review --fixture` 复用合成数据。每次启动生成独立的 `run-<UUID>` 目录，保存启动意图、实际 PID、包摘要、退出结果及该次进程日志。根目录的 `review-process.json` 供既有调用方查看最近运行。退出以进程回执为准。已校验的owned fixture在取得目录lease后使用regular窗口策略，供仅枚举常规App的桌面控制服务观察；这仅支持窗口／表单验收，不能外推正式accessory模式的焦点／热键／目标还原合同。正式App及无fixture的Preview继续使用accessory策略。alpha.24 的 AX 观察曾使默认 Preview 额外启动，已正常收口并保留原记录。签名 DesktopReview 另有独立的启动回执与权限范围。

各阶段均显式传入`--no-parallel`，因为CLI帮助中的默认值未让Swift Testing顶层套件串行。集成夹具的合成进程startup／cleanup含同步poll／usleep，并发时会延迟另一套件的SSE消费，导致五秒drain时限误触发。明确串行后日志按套件顺序执行；应用任务的五秒drain、输出上限、真实进程／网络和全部断言保留。隔离Python合成服务使用`-I -S`，准备就绪预算20秒，不占用应用任务断言的时间。

`gh workflow run ci.yml --ref <已推送功能分支> -f diagnose_ocr=true`只运行独立的OCR诊断job，不替代native验收，也不会取消该分支的native job。探针`Tools/Fixtures/vision_diagnostic.swift`只生成自己的同一张合成PNG，准确模式场景分别使用自动语言、英语、两种中英顺序、无语言纠正、旧公共CPU标志和revision2；每场景独占子进程45秒时限，记录设备／revision／原始NSError及PNG摘要。识别错误、超时或结果不匹配返回非零，artifact照常保留，不回退fast，也不读取个人文件或下载模型。诊断工具允许旧公共CPU标志的弃用警告，产品不因此使用旧标志或更改准确模式；`--only <scenario>`可只运行一个已登记场景。

发行后的证据文档可以追加提交，发行tag仍固定在原始构建源。复核已有版本使用`make verify-release`；再次发行先更新version／build，不从新HEAD覆盖旧版本。若确需重试未完成的同版发布，先回到对应干净源提交。

## 调试与正式身份

| 项目 | Preview | 正式身份 |
|---|---|---|
| bundleID | com.arthurwangwsx.KeyDock.preview | com.arthurwangwsx.KeyDock |
| 安装位置 | 用户Applications中的KeyDock Preview.app | /Applications/KeyDock.app |
| 构建 | DebugPreview；CI用ReleasePreview优化 | Release archive |
| 上下文／凭据 | SafeSmoke隔离数据，停用真实采集、权限请求和凭据存储 | 按配置与系统权限按需启用，剪贴板默认关闭 |
| 信任 | 明确隔离的本地ad-hoc预览 | 项目Developer ID team、runtime、公证装订和Gatekeeper |

`python3 scripts/keydock.py install --app <App> --dry-run`检查并报告目标／备份／退出计划，不替换或退出App；wrapper可能先编译工程helper。`--quit-running`请求准确路径的App正常退出，取消其可取消任务并结束内存会话，不能宣称未保存正文已持久化。未知同bundleID进程整批拒绝；20秒超时停止，不force kill。

Debug使用单一可执行文件（`ENABLE_DEBUG_DYLIB=NO`），保留Hardened Runtime；避免Xcode未统一签名的debug dylib在安装后触发库验证失败。此路径覆盖构建、安装和UI／日志调试；Xcode／LLDB断点与附加权限尚待专项验收。

合成原生复查使用`python3 scripts/keydock.py native-review`（先构建Preview）；它创建`.local/desktop/KeyDock-Review-UUID`及private marker，等待GUI正常退出并保存进程回执。`--fixture <上次目录>`复用同一owned域供重启验证。只有Preview编译／SafeSmoke／BuildInfo preview接受显式根，runner在写日志前检查owner／marker，日志拒绝symlink和多hardlink。系统Foundation临时目录在本机不随gate TMPDIR变化，不能再以继承环境推断隔离成功；正式／普通Preview默认域与安装器定位不受此入口影响。

alpha.19候选增加签名BuildInfo／manifest数据能力声明与安装／回退门禁。正常退出后持有runtime-owner lease，检查三个固定Invocation Envelope及目录映射，交换和失败补偿均重新验证。已知旧alpha.1–18缺省为read/write v1，未知缺声明拒绝；生成v2后旧alpha.18回退被拒绝并保留App和数据。二进制备份不等于可读数据恢复，跨版本archive／restore尚未实现；手动覆盖和历史脚本不在新门禁范围内。

安装器完成路径／重叠／身份／进程预检后才按显式参数创建父目录，再在目标同卷复制并验证资源与权限摘要，使用macOS renamex_np原子交换；首次安装使用EXCL拒绝后来出现的目标。旧App保存在回执指定的隐藏备份路径，不自动删除。回退再次检查真实签名team与双方摘要，退出等待后重新核对目标；无法确认时保留双方和needs-recovery回执。不改用户配置、Keychain、TCC或quarantine，不自动授予AX权限，不使用sudo。

## 发行与CI

正式App嵌入干净完整SHA、版本/build、profile、架构与工具链。签名和公证仅引用系统已有身份／Keychain profile。App公证Accepted后装订，ZIP取装订后的App；DMG另行签名、公证和装订。最终摘要完成后，只上传ZIP、DMG、release-manifest.json与SHA256SUMS.txt；已有不同字节的资产不clobber。Release说明保留物理交互、最低系统、真实模型等未验项。

CI使用GitHub官方 [`xcode-27` arm64 image](https://github.com/actions/runner-images)，显式选择Xcode27.2；runner目前为public preview，实际远端结果单独记录。PR/master保持contents: read，运行共用core check（Swift测试编译仍保留），不再运行额外Xcode Preview构建或上传Preview ZIP。签名、公证、正式资产全部在本机生成；公开后release-audit再次下载并验签／验摘要。Actions固定经核对的完整commit SHA。[文档工作流](../../.github/workflows/docs.yml)继续快速反馈。

参考 [Apple命令行公证](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)和[GitHub Release CLI](https://cli.github.com/manual/gh_release_create)。工程思路参考本机DevSpace的来源绑定、公证、摘要与回下载；使用KeyDock自己的源码仓与身份配置。

原生CI成功和失败均保留该VM上的合成验证日志7天；失败摘要优先输出具体测试错误，再保留末尾上下文。公开Release使用本机固定四项资产清单，云端日志不作为安装包发布。

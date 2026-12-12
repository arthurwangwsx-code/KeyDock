# 本任务授权恢复与实际完整检查

日期：2026-12-13（本机UTC+8）。用户明确授权“本次任务推进不做存储的限制，你继续来推进吧。”本次沿共享run记录任务专属空间策略例外，原4GiB检查／8GiB Preview／2GiB证据预算继续使用；实际物理容量、其它任务预留、checkout／设备锁与CPU／内存仍核验。未修改全局存储配置，原先门禁退出75的记录保留为历史。

## 实际结果

在`integration/keydock-product-readiness`、父HEAD`5423221`及本机WIP稳定期间，完整`python3 scripts/keydock.py check`实际通过。准确原始日志为`.local/pipeline/20261212T213708713727Z/`，共享receipt `run-7f1c073e73b64debae747f4e769a7ce3`状态PASS／exit0，测量`28bd1c9a-2c12-4d7e-bfcd-e10f746fc27e`绑定attempt `9ab0d850-3b15-43f3-a4ca-fdbf8911e5dc`。

| 验证 | 实际结果与范围 |
|---|---|
| 文档／本地化 | PASS：201份Markdown、14个固定引用、72项要求、261个场景、304项任务、1331条双语UI key；本记录新增后另行复核 |
| Python pipeline／reader | 216项PASS；不等于独立安装／回退资格 |
| Swift主分区 | 7个test run分别639／226／35／108／100／51／129项，共1288项PASS |
| 终端生命周期独立分区 | 4＋5项PASS；模拟opener不等于真实Terminal GUI交接 |
| 生产OCR独立分区 | 1项PASS，系统Vision两轮均识别owned合成图；实际fixture SHA及配置在日志中 |
| Swift合计／inventory／helper | 1298项PASS；实际inventory及生命周期helper构建完成 |

参数attempt的实际inventory为9个测试函数，不按参数化case数量混算。此轮确实执行了新答案真实printf、恢复谱系与source revision、自动材料关闭、答案哨兵落盘扫描、EIO／取消／ABA、准确呈现关闭等回归；仍不将测试调用shortcut API视作实体键盘验收。

## 本次发现并修复的真实问题

首次实际编译退出1：`CommandPreparationDraft.id`的MainActor计算属性不能满足Identifiable的非隔离合同。改为初始化时捕获准确request.id的不可变标识，未创建另一运行身份。

第二次编译退出1：Swift Testing宏在短路布尔右侧的throwing表达式需要独立处理；拆为同等的独立断言／先计算引用，没有移除检查。新Foundation枚举器不能在async上下文直接makeIterator；在owned fixture同步方法内完整收集普通文件URL，再由异步测试逐项读取，答案落盘扫描仍保留。

第三次完整执行发现一项真实失败：完成的文件搜索在授权目录变化后未清除，因为reconcile只比较贡献epoch。现在同时核对plan中冻结的目录快照，并观察目录设置变化；补充语言等无关设置变化仍保留结果的正向断言。最终完整执行通过，没有将失败用例排除或改为预期失败。

之前失败原始测量分别为`2055c862-f1ee-4dea-b89a-b51a2f96ae20`、`14130a5f-d1bd-400c-b2bd-9d718407e859`、`d159798d-8779-47d3-b063-9288c209cc45`，均为exit1；对应日志目录分别为`20261212T212824963498Z`、`20261212T213012654940Z`、`20261212T213307672934Z`。它们不是存储拒绝，也没有被最后一次PASS抹除。

## 收口与继续验收

59.4、61.1、63.1的独立代码／回归范围已具有本次真实证据；旧Workflow v1 golden、精确版本／冻结handler与兼容运行均实际通过。其余状态按唯一iSpec任务账本分别推进，不能用完整check整体关闭59–63或八项产品目标。

根Package不编译`Apps/KeyDock`。完整check之后，已检查候选提交为`268445b7cec41063a4f32a60d986d1fbcf5dcccb`，工作区干净；准确来源的Xcode优化Preview实际构建通过。此前的正式安装、最低系统、真实模型质量、至少8小时含睡眠唤醒及签名发行／升级回退缺口继续保留。

WIP只用HEAD＋dirty不能区分两份内容，因此验证期间主Agent保持源码单写且冻结，原始日志与当前diff共同保留；后续原生观察优先绑定干净提交及实际bundle SHA。没有推送、发布或将Git结果当作产品验收。

## 准确来源的App构建

`build --profile preview --configuration Release`实际退出0，日志`.local/pipeline/20261212T214318935128Z/`，共享receipt `run-f3c1b62232244fb9a41593a66ba11fac`，compile测量`d2c17ab4-7386-4b31-a58e-3cbe24984771`，同一apply attempt。使用原8GiB预算、2CPU／4GiB内存，实际优化及内部线程围栏均通过；没有创建新的checkout或Agent缓存。

| 身份 | 实际值 |
|---|---|
| App | `build/pipeline/preview/KeyDock Preview.app` |
| Bundle／架构 | `com.arthurwangwsx.KeyDock.preview`／arm64 |
| 来源 | `268445b7cec41063a4f32a60d986d1fbcf5dcccb`，`source_dirty=false` |
| 版本 | `0.1.0-alpha.33`／build33；本轮开发Preview，不是新的正式发行 |
| Binary SHA-256 | `dd1d3da42250a51d6dfd538a250c73c523466f322b7eddb1fab41b4b0b705e72` |
| Bundle SHA-256 | `33bc814032300d0bd014d8d95454363dc399f76a4d473211c3fc4a5bfb08157b` |
| 签名 | ad-hoc／hardened runtime；没有公证资格 |
| 数据合同 | configuration写7／读1–7；Invocation Envelope读写1–7；TaskMaterial读写1 |

完整事实文件为`build/pipeline/preview/build-result.json`。App编译通过不证明资源阅读、原生交互或22页视觉通过。第一次2GiB原生启动准入`run-330aa8fb624e43c5a51be09c42c67016`因共享CPU／内存容量等待60秒退出75，测量`743135c2-9bc5-4bb1-a5a8-5464374ee2a4`；空间例外已生效，该轮App未启动。原生截图仍由独立运行及逐页观察记录证明。

## 原生发现修复后的完整检查

268445b首轮38张截图发现信息窗口初开阅读失败及两页新建空圆，串行修改三个UI源文件后，补齐Workbench模块的“New command”中英key。第一轮因缺key在localizations阶段真实退出1，测量`b5d4f6dc-5e44-45eb-bb9a-cf3d883139b3`／receipt `run-ae89fc42396d449595f091054788c4c6`，Swift未开始；没有隐藏该失败。

修复后完整检查实际PASS：216 Python、1298 Swift及系统Vision双轮，203份Markdown／14引用／72要求／261场景／304任务、1332条双语key。日志`.local/pipeline/20261212T221952398741Z/`，测量`f505caaa-3511-4a1f-94d6-be0657bbd3b1`／receipt `run-ef156fa8e95542f28164572c49430126`；同一apply attempt。该次在268445b父源及稳定WIP上执行，App组合根修复仍须后续准确提交的Xcode构建及原生复验，不能从根Package绿测关闭阅读故障。

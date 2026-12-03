# 工作流步骤持久化增量

2026-12-03，主Agent在canonical master串行实现。完整七类能力及P0–P4继续，正式本机仍为alpha.28；alpha.32为本增量开发版本，尚未发行。

## 实现

父intent冻结完整有序stepID和外部步骤索引。Runner先生成子调用UUID，再await保存running记录；Host使用同一UUID创建既有子intent。每步结果也await保存，失败时停止后续步骤。同步UI observer保留为投影，不承接执行授权。

Envelope5同时保护保存和未保存工作流；未保存定义不因步骤记录得到新尝试权限。独立出生票据拒绝旧actor、终态、清除后重建同UUID及乱序事实。新begin预留全部步骤记录空间，终态仍共用父回执的TTL／数量／字节维护。

任务详情按顺序显示步骤，冷启动只读恢复。准确子回执只补充关联动作的确定结果，不能将缺少步骤终态的unknown升级为成功。步骤记录无正文、命令、路径、提示词或凭据；用量清除保留原有数字剥离围栏。

## 已有验证及边界

- 首轮Python185通过，Swift核心与主要实际副作用条件通过；两个测试错误依赖英文提示，本机实际为中文。原始失败和receipt保留，未以修改系统语言规避。
- 第二轮Python186及八组Swift定向通过，测量56a68b11-3ee6-4366-8436-a8bff99451e2；源为b4e2e2e加本增量dirty修改，不是发行资格。
- 真实合成命令A成功／B失败／C未执行，磁盘重新打开后顺序事实保留；恢复不创建Task或审批，不新增子调用。前置EIO零命令，后置EIO仅第一条命令发生、后续零派发；调用UUID与父步骤记录准确一致。
- beforeRename／afterRename故障、缺写／重复／错位身份、旧Envelope／null保护、取消及跨deadline前置屏障分别核对。子动作成功与完整步骤成功的区别另外保留回归。
- 新增容量预留及同UUID重建票据测试通过；完整本机检查通过，测量9b5ac086-0207-40f2-8ccf-0fa204d3c322，路径.local/pipeline/20261203T071740843907Z/check-summary.json。1162 Swift执行、176文档、1075中英key、186 Python及生产OCR两轮通过；源为b4e2e2e加本增量dirty修改，不是干净发行资格。同源CI、原生中英展示及正式包仍须分别验证。

最新定向路径为.local/acceptance/2026-12-03/workflow-steps-latest-targeted.json，原始日志和iSpec receipt均保留。全部数据为自有合成样本，无真实凭据／剪贴板／截图或付费API调用。

首个提交c6eaca63426242d1d1d66e235a67d52f1de91678已推送master，Docs CI47057702267成功、Core CI47057701818在Python阶段失败：新增fixture保留系统/var别名，受生产O_NOFOLLOW路径门禁拒绝。源c6的clean优化Preview构建已通过（测量1b5b4fab-d225-455c-a8c0-77fd66d336dc），不据此宣称CI通过。修正仅让新fixture像既有测试一样resolve物理目录，不修改生产门禁。本机追加别名复现被共享存储门禁REFUSED_LOW_SPACE拒绝（run-9a6dd52971284f47a5c5ba5af5defd76），没有执行测试；修正源同源CI及原生观察继续。

修正源defe1406d1c360f24441771a581dac7816e46369的Core CI47058271916及Docs CI47058271913均成功；云端仍不作为系统OCR资格。本机实际/var别名环境186 Python、同源clean ReleasePreview及隔离原生进程78348正常退出通过，测量d09138d5-f4be-4d79-b0c4-d0209b4c1d74。中英×明暗×两种任务共八张真实JPEG保留于.local/acceptance/2026-12-03/workflow-native-pipeline-3337d601-2c9f-4c77-9584-b095812a130a。任务顺序、unknown与关联动作成功分离、单独设置及旧任务即时切语言均已看到；浅色状态文字偏淡判为待修，不将该进程退出0写成视觉全PASS。

本次只提升步骤状态的文字层级与对比，并将单行步骤合为可访问组；后续以同根冷启动、中英明暗重新观察，不增加与样式等价的单元测试。正式包／安装和完整产品资格继续开放。

## 文字修补后的同源复查

源008c14dbb8469963ca5911a7783acaff36649a42的Core CI47062017761及Docs CI47062017732均成功。针对样式的WorkbenchFeature编译通过（49ae97c6-cb82-4a6c-bb61-fca57fc61492），未追加镜像样式实现的单元测试。

同源clean ReleasePreview以同一个owned合成根冷启动为进程94391，观察目录run-dd356fb7-7faf-438c-b2ab-010ed33d7fc3；步骤记录仍为两个父／两个子、事实数1与4，没有新增子执行。中英×明暗×两种任务的八张JPEG及对应AX文本位于.local/acceptance/2026-12-03/workflow-native-recheck-780025db-7f81-4fba-833e-09844c2cc806；浅色文字修补复查通过，unknown／关联动作分开、语言刷新和任务选择保留均已看到。

正常退出0、PID消失和完整脚本结果已核对，测量eed1a546-5a97-4b0b-bead-7ab30d557aa8。方向键为CUA注入，仅证明本次列表选择，不是实体键盘验收。截图任务为合成metadata投影，不冒充本轮执行了真实命令或模型；真实命令及故障效果沿用前述集成证据。

曾因真实容量／CPU额度拒绝或排队的回执保留，未降低门槛或停止其他任务。DMG默认文件系统与显式HFS+的比较探针已准备，但首个请求run-d516cbec0651462db2aa07417c2f526a在测试前被容量门禁拒绝，不能写成探针已运行或已找到系统根因。正式交付和完整P0–P4仍PARTIAL。

资源变化后，文件系统探针实际运行（f7561055-4324-436b-b6f1-99cc2d2117f1；run-6ba95c10914749c1a1173de74eff5c6b）。同一owned文字／链接输入的默认模式和显式HFS+均在create阶段退出1、报告资源忙，未进入挂载／payload核验。源为008c14d加本轮文档WIP，macOS27.2；原始stdout／stderr及结果见.local/acceptance/2026-12-03/dmg-filesystem-probe-latest.json。改变文件系统同样未解决问题，不修改生产制作方式或宣称已查明系统根因；保留alpha.31Accepted输入、现有校验卷及正式App。

## alpha.31保留的发行失败

固定干净源b4e2e2e1e5169754686524b1ada61229d68b970b的本机1150 Swift／182 Python／1071 key、生产OCR双轮、Core CI47046300540和Docs CI47046300520成功。App公证22f8a624-91fb-41d7-87b6-d167fdae07bf为Accepted，装订及Gatekeeper通过。

DMG制作报资源忙；合成小镜像的hdiutil和diskutil同样失败。重新核对身份后，alpha.19遗留卷已正常卸载；alpha.30校验卷仍以“Simulators are still shutting down”拒绝正常卸载，两种制作命令仍失败，测量a8c41224-5b4f-45f9-9f38-1651f867a4b4。未强制卸载、停止系统服务、清除其他任务或覆盖App。无alpha.31 tag／公开包／安装成功。

冻结候选.local/pipeline/20261203T061407717762Z/package和Accepted输入／索引保留，新源码不重绑该版本。最新公开alpha.30，正式安装alpha.28，完整产品PARTIAL。

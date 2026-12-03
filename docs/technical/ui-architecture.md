# UI 架构与组件库

2026-12-03 AI结果切片：紧凑面板把下次输入来源、实际解析模型、图片名及最多256 UTF-8字节的文字投影放在滚动区外；该摘要不改写编辑器或请求。仅任务UUID变化时定位结果，输出／用量／状态更新保持用户滚动。结果先展示动作、状态、记录模型与输出，再展示来源及用量。恢复图片标识由结构化inputShape在详情投影一次，不叠加为通用notice；列表时间直接使用原startedAt，原UUID、名称和状态不变。此次实现及原生定位仍按任务55单独验证。

2026-11-23。实现路径为原生模块化单体，UI 不引入 Web runtime 或第三方主题框架。

```mermaid
flowchart TD
  App[KeyDockApp / WindowCoordinator] --> Windows[LauncherPanel / Settings NSWindow / Workspace NSWindow]
  Windows --> Sessions[LauncherSession / SettingsSession / WorkspaceSession]
  Windows --> Views[WorkbenchFeature Views]
  Views --> UI[KeyDockUI]
  Sessions --> Store[唯一 WorkbenchModel]
  Store --> Docs[AIDraftDocument / RunningTaskItem]
  Store --> Services[CommandCore / ExecutionCore / AICore / AgentCore / MacAdapters]
```

## 状态所有权

| 对象 | 拥有状态 | 不拥有 |
|---|---|---|
| WindowCoordinator | 窗口、菜单、快捷键、展示 generation、原目标快照捕获 | 模型请求与进程执行实现 |
| LauncherSession | 查询、结果选择、焦点请求、动作菜单、当前草稿引用 | 设置表单和任务生命周期 |
| SettingsSession | 分类、命令／动作编辑 sheet、服务草稿与未保存 key、当前审阅表单/来源ID | AI 输入和工作区路由 |
| WorkspaceSession | 当前页、任务选择、ClipboardBrowserSession、草稿引用 | 设置表单与全量剪贴板正文 |
| ClipboardBrowserSession | 查询generation、轻量预览、单项详情、变更通知 | 共享业务任务和持久配置 |
| WorkbenchModel | 配置、能力目录、服务、任务、文档注册表、运行与目标映射 | 窗口搜索／选择／导航 |
| AIDraftDocument | input、actionID、revision、输入来源与原目标、latestRunID、提示 | 任意新前台窗口的可变选区 |
| RunningTaskItem | runID、运行时标题／模型／来源、状态、输出、结果提示 | 当前设置中的可变模型名 |

长任务与窗口生命周期解耦；窗口关闭不取消，App 正常退出先同步设置围栏与取消可取消的工作，再等待任务和回执收尾；已提交的Terminal交接不可撤回，有界等待后显示unknown。启动台选择与滚动请求分离：悬停只改选择，键盘导航或结果回退才请求滚动，避免静止鼠标引发列表连续跳动。结果按 runID 查找，原目标按结果保存；只因当前窗口切换不能扩大替换权限。配置保存、运行失败和草稿提示分别归属，避免跨窗口旧消息。

## KeyDockUI

独立 SwiftPM library，依赖 AppKit／SwiftUI，不依赖业务模块。包含 KDTokens、KDLauncherSurface、KDSearchField、KDCommandRow、KDKeycap、KDIconButton、KDEmptyState、KDInlineNotice、KDKeyboardHint、KDResultSectionHeader、KDReadingSurface 与跨 bundle 的 KDLocalizer。可复用组件只接受展示数据和回调，文案与业务动作由 Feature 提供。

材质选择集中在 KDLauncherSurface：26+原生SwiftUI glassEffect regular，减少透明度动态切换identity与系统实色；旧系统使用NSVisualEffectView。hosting和输入前景保持身份，背景参数变化不重建焦点树；容器不设interactive，不叠加玻璃；KDIconButton区分玻璃内部、正文浮动控件与系统toolbar角色。减少动态效果关闭自定义动画，高对比度提高自绘边界。应用外观可跟随系统或选择浅／深色，由NSApp.appearance统一应用。标准侧栏／工具栏／表单由当前SDK与系统绘制。Launcher通过CatalogProvider→QueryCoordinator actor接收携带完整QueryRequest的ResultBatch，排序离主线程；慢网络、AX与进程流不在View body运行。

剪贴板全文搜索在数据库 actor 运行，列表只接收受字节数和字符数限制的预览；明确预览／复制时才读取单项正文。行使用独立可访问按钮，查询和单项预览分别以 generation 拒绝迟到结果，数据库变更不重置窗口查询。

视觉抽样使用独立可写环境键`kdVisualReview`，不改写SDK只读的系统辅助功能环境值。`KDVisualReviewState`只在Preview编译标记、隔离Info标记、safeSmoke、preview bundle与构建profile一致时接受样例；状态只存内存。有效设置是系统需求与样例的OR，不能关闭真实高对比、减少透明度或减少动态效果。四窗口及工作区独立工具栏共用状态和固定`KDVisualReviewHost`，不按预设替换hosting或会话。

26+的`glassEffect`放在不接受点击的背景形状上，前景不再由材质修饰器包裹。原生发现并修补了材质切换时文本选区重置；不能只以hosting对象未变化推断焦点稳定。剪贴板选中行加强有效高对比边界，减少透明度时正文使用完整系统阅读背景，合并操作辅助名称含当前位置。样例只覆盖自有组件，系统侧栏、菜单、原生控件、VoiceOver、IME和实际OS偏好须独立验收，详见[视觉样例复查](../implementation/visual-samples-2026-11-25.md)。

## 快捷键与迟到交互

快捷键配置由同一ShortcutPlan投影：Carbon注册层整组替换，传输token与持久动作ID分离，每次注册使用新token。设置先验证系统注册再写私有配置，失败分别补偿文件与OS，无法完整恢复时明确告警；注册恢复失败停用并提供重试。录制结束后才提交候选，保存失败保留AI动作草稿。已绑定动作始终可见，不可用目标保留清理入口；“已向macOS注册”仅表示系统接受注册，不等同物理按键、IME和全屏验收。

应用启动先后台打开，PreparedApplicationLaunch仅提供后续激活；Store在同一交互generation仍有效时激活并收起Panel。新presentation、真实query编辑、dismiss和新动作使旧回调失效；配置/目录重搜不失效。等待选区捕获的动作在登记pending意图时就失效旧回调，不能等真正dispatch。

AIUsageStatusView由AI结果和任务详情复用；事实聚合继续使用AICore accumulator，缺报Agent轮次通过独立usageUnknown事件标记，不生成虚假的提供商观察。恢复只异步读取有界元数据，缺失/损坏保持unknown；不会加载正文或创建请求。

## 本地化约定

Feature 与 App 各自处理 xcstrings，调用 L／AppL；KeyDockUI 不保存业务文案。`scripts/update-localizations.py --check` 验证两个 bundle 的英中 key 覆盖。语言／外观候选先持久化再publish，失败补偿原始文件，保持界面选择和活动外观。KDLocalizer集中解析system／en／zh-Hans，系统语言取本次进程快照，下次启动重新解析。设置保存语言后更新 Store、菜单标题和环境 locale，原生 NSTextField 同步更新 placeholder 与 accessibility label。任务状态、内置动作、应用提示按key运行时翻译；LocalizedNotice明确区分key、原文suffix与verbatim，不反向猜测用户文本。Task／Draft提示实际保留和渲染均限8KiB；CLI宿主错误进入提示域，stdout／stderr保持原文。key在所属Feature bundle构造和解析，App通过Feature错误入口报告注册失败。测试可注入languageApplier，避免异步合成采集测试更改全局语言偏好。权限InfoPlist.strings由系统决定弹窗语言。

## 语义、文本与时间

2026-11-25后续修补：只读NSTextView按实际UTF8同步正文，相同字节时保留选区；不能用String的规范等价比较替代准确正文更新。Agent、临时Workflow、Prompt与排除列表编辑器使用本地化辅助功能名称，不将输入正文当成控件名称。

Launcher视觉行与辅助名称共用呈现副标题，只有实际需要区分重复应用时才展示技术路径。计划时间从同一个SwiftUI时区环境格式化并明确显示该时区，不修改保存的trigger或审批。源代码标签、单元测试和Catalog通过仍不能替代真实VoiceOver、时区及四组合视觉验收。

URL动作的运行选择与编辑草稿分别归WorkspaceSession，Use／Launcher不赋予编辑身份，只有Edit载入指定ID。View重建或导航保留完整草稿，成功持久化才清空，失败保留字段并在工作区显示语义提示。编辑目标删除后拒绝旧ID保存，不能走upsert复活；新建上限与更新既有项分别处理。配置仍使用统一事务写入和原文件补偿。

## 继续拆分边界

当前 WorkbenchFeature 包含 View 与应用服务编排，适合首阶段小团队；后续功能增多时按 Launcher／Settings／Clipboard／AIWorkspace 拆 feature target，保持 Store 接口和文档引用合同。不允许基础模块反向 import UI；插件通过命令／工具合同接入，不直接操纵任意窗口状态。

验证包含纯模型／配置迁移、窗口会话隔离、草稿版本、键盘导航和实际系统截图。编译成功仅证明 API／类型兼容，不证明材质、布局或系统焦点通过验收。

提案队列由Store持有runID与预算，待审和正在审阅合计最多10份，进入设置表单后仍保留源数据记账。窗口通过可见引用保护草稿和当前结果；清除成功联动移除窗口引用、复制标记与来源。新编辑用revision保留，历史和用量各用generation拒绝迟到恢复；定时维护不依赖恢复快照是否过时。

快捷键深链接把CommandItem稳定ID送入SettingsSession，按ID显示精确目标；修改查询才解除定位。菜单栏reveal工作区不发送新route。AI工具栏提供可返回的会话草稿列表，空白新草稿请求输入焦点；界面关闭仍不取消任务。

原生Picker按语言设置重建控件身份，保留草稿ID和输入，避免AppKit桥接控件缓存旧标题。启动台高度调整为456pt以显示六行完整结果；英文空态说明按自然高度换行。

窗口尺寸／工具栏由AppKit统一管理：直接NSHostingController关闭sizingOptions和sceneBridgingOptions，使用contentMinSize；普通SwiftUI工具栏控件通过独立NSHostingView放入NSToolbar。NavigationSplitView只布局正文。AI工作区的草稿／空态共用GeometryReader给出的有限视口，标题、底部动作与关闭入口由AIContentView布局，输入／结果正文仅在其内容区滚动；不在外层再套整页ScrollView。非compact结果区保留180–420pt有界正文，不能用自然高度撑高根分栏。0c6a32e最小工作区中英明暗四格及匹配的在途关闭复查通过，侧栏可直接点击；原裁切失败和完整矩阵继续留证，不能把一次不复现直接称为唯一根因已确定。

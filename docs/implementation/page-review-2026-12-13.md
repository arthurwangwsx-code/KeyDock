# 22页真实截图、产品差距与修复复验

日期：2026-12-13。此次完成22个主页面及16个二级状态的真实窗口采集，共38张原始截图。当前是中文浅色、空或未配置状态的基线审查，功能操作只覆盖下表明示的范围；不是完整产品验收通过。

关联：[逐页目标与退出标准](../product/page-targets-and-gaps-2026-12-12.md)、[完整能力与发布规划](../product/release-plan-2026-12-12.md)、[架构评估](../technical/architecture-review-2026-12-12.md)、[实际检查与构建](authorized-validation-2026-12-13.md)、[唯一执行账本](../../ispec/changes/keydock-foundation/30-tasks.md)。旧[未能启动的审查记录](page-review-2026-12-12.md)保留历史，不再代表本次覆盖状态。

## 证据身份与方法

- 运行包：干净源`268445b7cec41063a4f32a60d986d1fbcf5dcccb`，`KeyDock Preview.app`，alpha.33／build33，ad-hoc arm64；本次Preview不是新的正式发行。
- Bundle SHA-256：`33bc814032300d0bd014d8d95454363dc399f76a4d473211c3fc4a5bfb08157b`。系统为macOS27.2（26B123）。
- 原生进程48359使用owned合成域`e58803ab-b7fe-4fb6-98c1-b17f53e7bc95`，观察`efebd0fd-d10c-4c56-bd48-b4cce86dcae1`；不读取正式剪贴板、选区、凭据或个人任务。只使用应用内合成文字和定义。
- 原生运行测量`6405343b-8753-4130-a3c4-f8937af911ef`，共享receipt `run-ae3d14a49d2d49cabbcf2b2811becb0d`；正常⌘Q后exit0。先前一次资源等待退出75单独保留，不冒充启动。
- 主Agent独占UI、截图与写入；产品／视觉／架构Agent只读复核。截图按原始字节保存，没有修图、补画、缩放或伪造；实际返回格式为JPEG。
- [逐图索引](../assets/page-review-2026-12-13/268445b/index.json)包含时间、像素尺寸、格式和SHA；[运行身份](../assets/page-review-2026-12-13/268445b/run.json)绑定包与数据域。每张图有同名`.ax.txt`，源码库内保留可回读证据，原始运行副本仍在`.local/desktop/`。
- Settings大多为740×582，AI动作／Commands为740×634；Workspace为1000×732（含标题／工具栏），独立Clipboard860×540，Launcher680×456。这里是截图像素范围，不把它们称作全部content尺寸。

部分截图呈非活动灰态，需激活后复拍确认；不将灰态直接判为对比度失败，也不将其作为1×32阅读故障的解释。自动输入中一次中文没有进入，随后通过AX准确设值并核对；该操作不是中文IME验收。两次控制连接重置及若干切页后的AX暂时失败均通过重新观察实际状态恢复，不把控制工具故障算作应用崩溃。

## 视觉与Liquid Glass判断

目前截图中的侧栏／工具栏承担导航控制，表单、全文和结果使用稳定阅读背景，没有观察到主页面正文滥用多层玻璃的问题。Launcher与独立Clipboard是瞬时导航／操作浮层，其整体材质角色合理。这个判断只涉及角色与当前画面，白色背景的单张图不能证明实际桌面合成、动态反射或数值对比度。

Apple的[Materials规范](https://developer.apple.com/design/human-interface-guidelines/materials)将Liquid Glass用于导航控制层，正文采用标准材质；文字较多的浮层使用regular，clear用于丰富的媒体背景。规范于2026-12-13实读。后续应先修操作发现性、窗口尺寸和阅读问题，避免把“增加透明效果”当作设计目标。

## 22个主页面逐图结论

表中“视觉可审查”表示本图可完整观察其列出的状态；全部页面的完整交互、辅助功能及发行资格仍为PARTIAL／NOT_RUN。用户任务和达标条件详见逐页目标表，本表补充真实画面与用户影响。

| 页面／证据 | 实际视觉与布局 | 功能观察、产品差距及下一步 |
|---|---|---|
| [L01 Launcher](../assets/page-review-2026-12-13/268445b/L01-launcher-zh-light-empty.jpg) | 搜索突出、建议和选中项清楚；底部键盘提示可见，瞬时导航玻璃角色合理 | 已打开建议态并从设置图标进入Settings。搜索质量、无匹配、Actions、实体热键和焦点恢复未验 |
| [C01独立Clipboard](../assets/page-review-2026-12-13/268445b/C01-clipboard-panel-zh-light-empty.jpg) | 搜索、历史与全文双栏、底栏分层清楚；正文稳定 | 空库、禁用复制／插入及无目标说明可见；Esc返回Workspace已观察。隔离域禁用采集符合预期，合并与准确插入仍未验 |
| [W01 Tasks](../assets/page-review-2026-12-13/268445b/W01-tasks-zh-light-empty.jpg) | 三栏分界清楚，但空列表占据大块空间 | 空态只有说明，没有直接开始入口。建议引导至AI草稿／命令；任务结果、步骤、取消与恢复未验 |
| [W02已保存内容](../assets/page-review-2026-12-13/268445b/W02-saved-content-zh-light-empty.jpg) | 标题、规则、空态清楚；设置入口在底部，与说明较远 | 可辨明需要在Tasks审阅保存。建议统一“已保存／保留”术语并靠近空态放入口；保存、查看、复用及删除未验 |
| [W03 AI工作台](../assets/page-review-2026-12-13/268445b/W03-ai-workspace-zh-light-unconfigured.jpg) | 中央空态可读，但新建按钮沉到页面底部 | 新建任务入口可见。建议将按钮与中央说明组成同一操作组；真实模型、图片、流式、取消与关闭审阅未验 |
| [W04 Agent运行](../assets/page-review-2026-12-13/268445b/W04-agent-run-zh-light-empty.jpg) | Profile与模式固定在头部，输入／摘要／运行栏分区；无本图明显裁切 | Run／Configure切换已操作。未配置时只有通用核对提示，缺少具体阻止条件；应明确指出缺模型或无输入，预算与工具审批另验 |
| [W05 Workflow运行](../assets/page-review-2026-12-13/268445b/W05-workflow-run-zh-light-empty.jpg) | Run／Edit／Schedules及固定底栏可见；空名称导致摘要顶部空白 | 三模式实际可切换。初始纯文本流程也显示泛化的“检查步骤和AI配置”；应明确未填名称／非法步骤等实际原因，20步骤与真实运行未验 |
| [W06使用分析](../assets/page-review-2026-12-13/268445b/W06-usage-zh-light-off.jpg) | AI账本与可选动作统计分组清楚；密度高，小字较多 | 采集默认关闭，零请求与未知token区分可见。下部、真实用量、币种、清除及AI总结未验；需测量小字对比度 |
| [W07 Tools](../assets/page-review-2026-12-13/268445b/W07-tools-directory-zh-light.jpg) | 八工具同屏、搜索明确；卡片边界很淡但没有玻璃叠加 | 八详情均实际打开，计算／换算／输入／片段保存已操作，详见二级表。键盘焦点与搜索空态仍未验；不再是旧长Form |
| [W08工作区Clipboard](../assets/page-review-2026-12-13/268445b/W08-clipboard-workspace-zh-light-empty.jpg) | 查询与空态清楚，正文阅读层稳定 | 空态说可开启记录，但没有就地设置入口；仅靠右上设置图标发现性弱。双窗口查询、合并、清除与晚结果未验 |
| [S01 General](../assets/page-review-2026-12-13/268445b/S01-general-zh-light.jpg) | 原生侧栏与分组表单清楚；首屏无明显裁切 | 语言／外观／热键注册与刷新可见，预览边界明确；实际切换与刷新、实体快捷键未验 |
| [S02 Shortcuts](../assets/page-review-2026-12-13/268445b/S02-shortcuts-zh-light.jpg) | 分类、查询、全局键与动作组清楚；只覆盖上段 | 录制／别名入口可见；冲突、长名、停用动作和重启持久化未验，不能把下方未截图直接判为裁切 |
| [S03内置工具](../assets/page-review-2026-12-13/268445b/S03-builtins-zh-light.jpg) | 三能力开关与停用范围说明清楚，正文背景稳定 | 当前三个开关启用；跨入口停用、在途冻结及恢复未操作 |
| [S04应用动作](../assets/page-review-2026-12-13/268445b/S04-application-actions-zh-light-empty.jpg) | 空态有说明及明确添加按钮，下一步直接 | 本图未见布局问题；目标选择、保存、快捷键、引用删除及真实AX执行未验 |
| [S05桌面工作区](../assets/page-review-2026-12-13/268445b/S05-desktop-workspaces-zh-light-empty.jpg) | 简短说明与添加按钮形成紧凑空态 | 明确说明保存不会启动／移动窗口；多应用编辑、Apply、断屏与取消未验 |
| [S06 AI服务](../assets/page-review-2026-12-13/268445b/S06-ai-service-zh-light-unconfigured.jpg) | 快速设置先于模型，首次配置顺序可理解；首屏止于保存区 | 隔离Preview密钥输入禁用、无模型状态符合边界。高级协议／九场景／费率及真实服务不由本图证明 |
| [S07 AI动作](../assets/page-review-2026-12-13/268445b/S07-ai-actions-zh-light-defaults.jpg) | 三个默认动作及未配置模型可读；右上只见空圆 | **FAIL：新建动作按钮缺少可见图标／文字**，AX名称存在。需原生图文入口并复验实际新建；编辑／删除闭环未验 |
| [S08 Commands](../assets/page-review-2026-12-13/268445b/S08-commands-zh-light-empty.jpg) | 空页只有“创建可复用命令”文字，右上空圆 | **FAIL：唯一新建入口不可辨**。修复工具栏并补空态新建按钮；已实现参数编辑器，但本轮基线尚未操作六类字段／四入口 |
| [S09 MCP服务器](../assets/page-review-2026-12-13/268445b/S09-mcp-servers-zh-light-empty.jpg) | 信任说明、新建与连接表单分组清楚；长页仅首段 | HTTP配置与协议字段可见；stdio、连接、取消、目录变化与移除引用未验 |
| [S10 Clipboard设置](../assets/page-review-2026-12-13/268445b/S10-clipboard-settings-zh-light.jpg) | 主动作、记录与排除列表分层，固定保留规则可见 | 默认关闭；没有自定义期限控件，不能宣传可调。保存排除、真实记录与过滤未验 |
| [S11隐私与权限](../assets/page-review-2026-12-13/268445b/S11-privacy-zh-light-top.jpg) | 权限、导出、任务／用量清除分组清楚；非key灰态不作缺陷 | 当前显示辅助功能已开启，不能外推准确目标插入已验；下半页、两类导出、清除确认与保留策略未操作 |
| [S12 About](../assets/page-review-2026-12-13/268445b/S12-about-zh-light.jpg) | 身份、版本、统一支持邮箱和三个阅读入口可见；版本小字偏淡待测 | 三入口均实际打开、资源AX可读，但默认窗口几何**FAIL**，详见下表。修复前不能关闭62.2 |

## 16个二级状态与实际操作

| 证据 | 实际观察与分项结论 |
|---|---|
| [Agent Configure](../assets/page-review-2026-12-13/268445b/W04-agent-configure-zh-light.jpg) | 名称／保存／指令与折叠模型／预算分组可见；模式切换PASS，完整保存／来源失效矩阵未验 |
| [Workflow Edit](../assets/page-review-2026-12-13/268445b/W05-workflow-edit-zh-light-draft.jpg) | 一步trim、输入来源和添加步骤可见；单步布局可审查，20步操作可达未验 |
| [Workflow Schedules](../assets/page-review-2026-12-13/268445b/W05-workflow-schedules-zh-light-empty.jpg) | 已保存定义与App内调度边界清楚，新建表单可见；实际保存、批准和触发未验 |
| [计算成功](../assets/page-review-2026-12-13/268445b/W07-calculator-zh-light-success.jpg) | 实际输入`(12+8)*3`并计算得到`60`，该操作PASS |
| [计算失败](../assets/page-review-2026-12-13/268445b/W07-calculator-zh-light-error.jpg) | 改为`1/0`并计算，显示“表达式无效或不受支持”，旧60不再显示；该错误反馈PASS，原因文案可更具体 |
| [换算成功](../assets/page-review-2026-12-13/268445b/W07-conversion-zh-light-success.jpg) | 实际`10 km to mi`得到`6.21371192237 mi`；该操作PASS，其他单位和错误输入未验 |
| [文本与OCR](../assets/page-review-2026-12-13/268445b/W07-text-ocr-zh-light-manual-input.jpg) | 人工设置中英两行合成文字并回读一致；输入PASS。区域采集在Preview禁用；选择文件／OCR与发送未操作 |
| [片段保存](../assets/page-review-2026-12-13/268445b/W07-snippets-zh-light-saved.jpg) | 保存`Review snippet`及合成正文，列表出现复制／编辑／移除并清空新建稿；保存PASS，复制字节及冷启动未验 |
| [URL动作](../assets/page-review-2026-12-13/268445b/W07-url-actions-zh-light-empty.jpg) | 新建名称、URL／模板和保存入口可见；模板运行及非法协议拒绝未操作 |
| [命令集合](../assets/page-review-2026-12-13/268445b/W07-command-collections-zh-light-empty.jpg) | 选择、顺序、查找与逐项运行说明可见；保存／重排／参数命令深链未操作 |
| [文件搜索](../assets/page-review-2026-12-13/268445b/W07-file-search-zh-light-no-folder.jpg) | 无授权目录时搜索禁用，添加目录入口明确；生产搜索、离开取消和目录变更原生未验，代码回归另已PASS |
| [MCP内容](../assets/page-review-2026-12-13/268445b/W07-mcp-content-zh-light-no-source-preserved-input.jpg) | 未连接来源态可见；离开Text工具经多个详情返回，此处完整保留同一中英输入，保稿PASS。真实来源加载／参数错误未验 |
| [Help初开](../assets/page-review-2026-12-13/268445b/S12-help-zh-light-top.jpg) | **FAIL：1×32**。AX含10节帮助及准确commit，像素正文不可读；不能称窗口阅读通过 |
| [Privacy初开](../assets/page-review-2026-12-13/268445b/S12-privacy-information-zh-light-top.jpg) | **FAIL：1×32**。AX内容存在，实际阅读不可用 |
| [License初开](../assets/page-review-2026-12-13/268445b/S12-license-zh-light.jpg) | **FAIL：1×32**。重新选择App与Raise仍无改善，MIT资源AX完整 |
| [License缩放](../assets/page-review-2026-12-13/268445b/S12-license-zh-light-zoomed.jpg) | 操作系统Zoom后1920×960，许可证正文及底部关闭可见；只证明资源可显示，不抵销初开FAIL |

## 已观察问题与实现规划

| 优先级 | 预期→实际→用户影响 | 修复与验收 |
|---|---|---|
| P0 阅读窗口 | 帮助／隐私／许可证直接可读→初开截图仅1×32→发布必需信息无法阅读 | HostingController安装后显式恢复680×600内容尺寸，并在屏幕范围内修复低于最低尺寸的复用窗口；三主题冷开、加载稳定、关闭重开和尺寸复用逐一截图，不用Zoom代替修复 |
| P1 新建入口 | AI动作／Commands直接可新建→工具栏空圆→用户难以发现定义编辑器 | 原生图文按钮保留标题，Commands空态增加明确新建按钮；分别点击实际打开编辑器，再检查取消／隐藏与中英明暗 |
| P2 空态引导 | 空页应有就地下一步→Tasks缺开始、AI按钮远离说明、Clipboard缺直接设置→首次使用成本高 | 使用现有导航／新建动作，不造新任务类型；在空态组合内放主操作，检查焦点及窄窗，不把空态导向自动执行 |
| P2 阻止原因 | 用户知道如何启用运行→Agent／Workflow泛化检查提示→容易误查AI或无法理解无名称 | 从已有校验结果显示具体缺项及对应入口，不在主流程展示schema或内部错误；合法纯文本流程不得暗示一定需要AI |
| 待验 阅读与适配 | 小字／较淡说明、长表单和卡片边界→当前图只能提出风险 | 中英明暗、最小尺寸、滚动、键盘焦点与系统辅助偏好分别实测；没有数值测量不报告对比度达标或失败 |

P0与P1的最小修复已开始串行实现，当前本报告基线图片仍绑定268445b，不能覆盖失败图或把后续代码补算到旧包。安装controller会按其当前视图尺寸调整窗口，这是[AppKit的明确行为](https://developer.apple.com/documentation/appkit/nswindow/contentviewcontroller)；仅设置最低尺寸不会恢复已经缩小的初始frame。

## 覆盖结论与原目标保留

本轮审查交付：主页面22／22、二级状态16张、八工具详情8／8；部分实际操作PASS，三个信息窗口初开及两个新建图标FAIL，整个产品仍PARTIAL。57.2的真实采集范围已满足；57.3的逐图分析交付已具备，但不能把其中的FAIL／未验改称视觉全PASS。57.5在文档与引用校验通过后才收口。57.6的首发承诺／最低系统仍需用户具体决定。

59.2–59.3仍缺深链、全部保稿／取消及MCP错误原生闭环；59.5仍缺双语明暗、最小尺寸与键盘矩阵。60仍缺长流程、来源失效及保存／运行完整状态。61仍缺四入口和历史恢复的原生验收，以及61.4自动化绑定实现。62.2等待修复后实际三窗口复验；62.3的VoiceOver及安装／升级／回退继续开放。63.2–63.5的统一能力投影及窄TaskRuntime仍是工程待办。

真实模型质量、准确插入／选区替换、权限撤销、IME／VoiceOver、多屏、最低系统、至少8小时含睡眠唤醒与正式签名发行均不由本轮截图替代。全部八项产品建设目标持续保留，实际状态只更新原iSpec账本。

## 第一轮修复复验：9331fdf

干净`9331fdf0004657b74ced5150447e775b6930c089`优化Preview构建PASS，测量`f2466c1f-3841-4ddb-9d6d-f2cc43b099a3`，receipt `run-80b4e6426fdc42d585a738d516aed2f6`，日志`.local/pipeline/20261212T222404427571Z/`。Bundle SHA-256为`25e06cc6bbca8540ff28a60e07ce2c601de2958af0b49cf46722ad780c123d9a`。同一合成根的新观察`8895bbd9-d9d0-433c-ae36-483259121c59`、进程78895正常退出0；测量`f7d10eed-a97c-4345-b1ad-39c01d4f9529`、receipt `run-1569c4cd54704ca1927a1f450ba8552f`。以下9张后续图不改写首轮38张失败证据。

用户在此阶段要求控制成本、改为单Agent，三个子Agent已停止；后续由主Agent独立复验。9张图的[索引](../assets/page-review-2026-12-13/9331fdf/index.json)及[运行身份](../assets/page-review-2026-12-13/9331fdf/run.json)分别绑定本次包。

| 后续证据 | 实际结果 |
|---|---|
| [Help初开](../assets/page-review-2026-12-13/9331fdf/S12-help-zh-light-fixed-first-open.jpg) | PASS：截图680×632，未用Zoom，标题、正文与固定关闭栏可读 |
| [Help底部](../assets/page-review-2026-12-13/9331fdf/S12-help-zh-light-fixed-bottom.jpg) | PASS：真实滚动至底，准确9331fdf来源、profile、版本和支持邮箱可见 |
| [Privacy初开](../assets/page-review-2026-12-13/9331fdf/S12-privacy-zh-light-fixed-first-open.jpg) | PASS：680×632，正文可读，⌘W正常关闭 |
| [License初开](../assets/page-review-2026-12-13/9331fdf/S12-license-zh-light-fixed-first-open.jpg) | PASS：680×632，MIT原文完整可见，Esc关闭回About |
| [Help重开](../assets/page-review-2026-12-13/9331fdf/S12-help-zh-light-fixed-reopened.jpg) | PASS：关闭重开仍680×632，可继续阅读；用户手动resize／跨屏复用尚未测试 |
| [AI动作创建入口](../assets/page-review-2026-12-13/9331fdf/S07-ai-actions-zh-light-fixed-create.jpg) | FAIL：NSButton候选将圆变为宽胶囊，文字及图标仍不可辨；不能宣布工具栏修复成功 |
| [AI编辑器](../assets/page-review-2026-12-13/9331fdf/S07-ai-action-editor-opened-from-toolbar.jpg) | 实际点击工具栏打开编辑器，功能入口存在。AX点击取消后侧栏切换一度不响应；重新打开并Esc取消后恢复，原因尚未分离，不把它直接归因为Session或控制工具 |
| [Commands空态](../assets/page-review-2026-12-13/9331fdf/S08-commands-zh-light-fixed-empty-action.jpg) | PASS：正文新建按钮可辨并能打开编辑器；工具栏胶囊仍FAIL |
| [Command编辑器](../assets/page-review-2026-12-13/9331fdf/S08-command-editor-fixed-new.jpg) | 新编辑器首屏与固定底栏可见，实际取消后侧栏可切换；六字段／四入口完整矩阵仍未验 |

第二次调整将两个创建动作放入对应页面的正文首段，空库和已有定义时均可发现；复用原Session和互斥预算，移除设置专用工具栏，不继续依赖空胶囊。Workspace工具栏保留。该调整的34项现有编辑／生命周期／信息会话回归实际PASS，测量`74c483a7-ed9c-46c8-84d6-edc7a099e1f9`／receipt `run-014a90a957e94ce6940236fbe116fbf4`，日志`.local/validation/20261213-single-agent-creation-controls.log`；203文档、1331中英UI key通过。新布局仍须准确来源App构建与原生点击复验，不能从定向测试推断视觉成功。

本次正常退出后，控制工具的AX观察曾自动重开一个没有fixture参数的Preview；已单独正常退出该进程1471，不纳入合成域验收。后续退出以原生receipt／准确PID确认，避免退出后再请求AX触发重开。

# 原始规划、当前进展与master开发规范

核查日期：2026-12-03。依据原始规划提交`5ff5b66`、当前源码、iSpec未完成项、GitHub与本机安装包交叉核对。本次是进展审计及开发规则调整，没有安装新版或重新执行完整产品验收。

## Git与版本事实

本次修改前，canonical checkout `/Users/ai/project/macOS/KeyDock`已在master，工作区干净，仅一个worktree。执行`git fetch origin`后，本地master和origin/master均为`41df7273cdd768f075d9123696fb4366c41f0ea7`。逐个检查68个本地分支与45个远端分支引用，未发现不属于master祖先的提交；`31a17ca`自动清理工作、alpha.28源`6490bc5`及alpha.30源`315b499`均已包含。历史分支名称保留，无需再合并或删除。

| 层次 | 核查结果 |
|---|---|
| 当前master | `41df727`，含alpha.30后的交付文档；本次规范提交另行记录，不改变应用发行源 |
| 最新公开包 | [alpha.30／build 30](https://github.com/arthurwangwsx-code/KeyDock/releases/tag/v0.1.0-alpha.30)，非draft的预发行，精确源`315b499d959cb0297a1d35e81216eee926b88c1c` |
| 本机正式安装 | `/Applications/KeyDock.app`的Info.plist／BuildInfo实读为alpha.28／build 28，源`6490bc51d00b45c47e0450c90b8f25f5c508c5b6`；没有在本次重新做UI观察 |
| 已有检查 | 修改前master的[Core CI](https://github.com/arthurwangwsx-code/KeyDock/actions/runs/45967117223)和文档CI均success；alpha.30源的既有本机1109次Swift、168项Python、1054条中英文案及生产OCR两轮见[发行证据](alpha30-release-2026-11-27.md)，不作为本次新提交的全产品资格 |

## 与最早P0–P4的对照

最早方向见[产品愿景](../product/vision.md)、[需求](../product/requirements.md)和[路线](../product/roadmap.md)：P0基础接缝，P1首个日用闭环，P2桌面／受限Agent，P3扩展与上下文，P4完整工作台。如今已有跨阶段实现，阶段出口仍须按实际系统行为验收。

| 原始能力域 | 当前实现 | 仍缺的主要证据或工程 |
|---|---|---|
| 原生架构／入口 | CommandCore、ExecutionCore、AICore、AgentCore、AutomationCore、MCPAdapters、MacAdapters、WorkbenchFeature和KeyDockUI；独立Launcher／Settings／Workspace及菜单栏入口 | 最低macOS、全屏／多屏／焦点、IME、VoiceOver、完整系统显示矩阵 |
| 应用／窗口／CLI | 应用搜索启动、自定义动作、窗口切换／布局／恢复／跨屏／最小化、分类热键；结构化CLI运行、输出、取消及终端交接 | 正式身份的实际切窗、同应用A→B、实体热键、第二屏和权限撤销；受控零写入测试不替代真实动作 |
| 独立剪贴板 | 专用热键面板、查询、预览、键盘选择、复制、插入事务、有序多条合并、暂停／过滤／保留及失败重试 | A准确一次且字节正确，B/C零次；双Return、Esc、目标漂移、Secure Input、权限撤销及真实接收端的完整矩阵 |
| AI动作／模型 | 兼容API、翻译／总结／命令草稿；全局／九类场景／定义覆盖、思考／协议／输出上限、账号模型清单；alpha.30新增OpenAI快速配置和图标 | alpha.30正式安装后的原生点击、保存／重启及真实账号生成；20条质量样本、全部服务／故障组合和推荐目录按日期复核 |
| Agent／使用分析 | 审批Broker、多轮工具、token停止阈值、本地用量／可选费率、历史恢复及清除／TTL事务；已有真实OpenAI合成调用子集 | 估算费用金额停止阈值仍未实现；缺报不能当零，历史价格不能套当前配置，完整模型质量仍未关闭 |
| MCP／工作流／上下文 | MCP HTTP／stdio、工作流、调度、文本／PDF／本地OCR、显式新尝试及可选内容保留 | 完整持久步骤／checkpoint、原图多模态附件、稳定身份的增量用量；AIMessage仍为字符串内容，OCR不等于原图发送 |
| 开源／发布／安装 | 公开MIT仓库、本机make ship、签名公证、精确tag、draft回下载及公开审计、原子安装／回退；alpha.29／30已实际发行 | 最新公开版尚未替换本机alpha.28；发行成功不关闭日用、视觉、长期驻留及实际首帧验收 |

完整P0–P4保持PARTIAL。代码已远超过只有页面的原型；当前工作的重心应转向日用闭环取证和明确工程缺口，而不是按发行次数或任务勾选比例估算产品完成度。历史记录中的“真实API待配置”仅属于其当时范围，后续真实OpenAI证据须按各自源版本阅读。

## 后续目标与验收顺序

1. **先收口当前可用版本。** 核对alpha.30安装替换、图标和AI快速配置的中英文原生流程；默认／场景／动作设置保存并重启不丢，正式App以合成输入验证翻译／总结及既有模型服务。凭据只留钥匙串，不从CLI提取。
2. **完成快捷操作日用闭环。** 独立剪贴板从原目标唤起、查询／选择／合并、准确一次插入并核对字节；目标变化、取消和权限不足零发送。窗口／应用动作、冲突回滚及实体热键分别留证。
3. **完成视觉和系统矩阵。** Launcher／Clipboard／Settings／Workspace按中英×深浅×最小／常规窗口查看首帧和稳定画面；重点处理剪贴板固定860×540的窄屏边界、长正文、焦点、IME、VoiceOver、对比度／透明度／动态及多屏。
4. **补齐AI与Agent工程。** 按依赖顺序实现费用估算停止阈值、持久步骤／显式恢复、原图附件和增量用量。源码复核入口为`AgentRunBudget.swift`、`WorkflowTasks.swift`和`AIModels.swift`；保持审批、不重放副作用及缺报未知。
5. **完成可靠性和发布验收。** 最低系统、实际首帧／热唤起trace、至少8小时含睡眠驻留分别测量；最终干净源码走同源CI、本机签名公证、公开资产和安装回退全链路，再按原目标逐项审计。

## 本次落地的开发规则

2026-12-03用户决定覆盖此前KeyDock强制feature／fix分支开发的规则：默认直接在master开发，由主Agent独占串行修改，相关检查／审查后小步提交。用户明确要求隔离时才创建临时分支，并保留从master起步及受控fast-forward的要求。单checkout、无worktree、保护WIP、无强推／自动删分支及发布授权规则继续生效。

同步入口是`AGENTS.md`、`CONTRIBUTING.md`、分支检查脚本、统一check、发布说明和iSpec。`check-branch-policy.sh`无参数即可接受master，`--allow-master`兼容旧调用；既有合法分支仍可核验，非法／detached或不包含master的分支拒绝。本次规范改变不自动授权其他仓库发布或修改历史。

本次规范验证：173项Python流水线回归通过，含5项分支行为测试；文档校验、Shell语法及canonical checkout的无参数master检查通过。Python measure `007e80a7-a55e-4480-80bb-03e7edfb3437`，receipt摘要`662eaf4168951a54559f94b92a2f857581256d8906c7e87200ffaca3b41e35b2`；master检查measure `277b808f-5f9b-490d-961a-40b9265d3063`。未生成新App、tag或发行物；记录不替代前述实机验收。

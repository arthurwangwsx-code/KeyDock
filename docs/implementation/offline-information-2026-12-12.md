# 离线帮助、隐私与许可证候选

2026-12-12，完整持续目标8的实施切片。基线master为`c5f46d1`，从master创建的`integration/keydock-product-readiness`已用保留历史的merge纳入Tools候选`61cf5ca`。本切片在该集成分支串行实现，尚未编译、运行或晋升master；不是完整目标完成记录。

## 用户可见目标与当前实现

About新增帮助、隐私与数据、许可证入口，原生Help菜单提供同样三个主题。App组合根按主题最多缓存三个普通原生阅读窗口；重复打开可见主题复用窗口及选择，关闭后重开重新读取相应资源。正文使用系统阅读背景和滚动，标题与关闭按钮留在滚动区外，分节标题独立供辅助功能识别。许可证正文使用可选择的原生只读文本控件，保留打包MIT英文原文。

帮助十节覆盖搜索与收藏入口、任务／草稿、AI服务设置、明确输入、工具、剪贴板与插入、命令／Agent／工作流、权限故障、外部服务以及安装／升级／回退。隐私十节覆盖本地数据与钥匙串、AI与模型刷新、MCP、剪贴板规则与敏感过滤、任务内容、用量与统计、导出、清除／临时文件及实际删除边界。英文正文与简中翻译在String Catalog，支持／隐私邮箱统一为`arthur.wang.wsx@gmail.com`；没有声明邮箱代表法律发布者。

独立事实审查已纠正四点：收藏在Launcher Actions而非Settings管理；图片重选规则针对未保存图片的恢复历史；所选文件OCR不需要屏幕录制权限；清除用量不重置在途token／费用停止规则。隐私说明明确AI用量并不依赖默认关闭的活动统计开关，完整定义导出可能包含个人保存内容，MCP同用户进程权限不是OS沙箱，取消不能撤销已完成的外部效果。

## 状态与资源所有权

- `AppInformationSession`是窗口会话，不持有WorkbenchModel、用户配置或正文档案；只有主题、版本窄投影、显示状态和有界读取结果。
- 每主题最多一个真实worker；请求ID使关闭／重开后的迟到成功和错误失效。旧worker返回后才能为新呈现读取。`OwnedTaskLifetime.onCompletion`在预调度取消时也执行，修复“show／hide／show同一MainActor无yield后永久loading”的审查发现。
- App正常退出先取消并封住新读，再等待全部owned reads。读完／取消都关闭FD；关闭阅读窗口不取消业务任务。阅读窗口为key时Run／Stop／New AI菜单不可作用于后台任务，复制、全选及关闭仍走原生路径。
- 固定读取主App的`Contents/Resources/LICENSE.txt`（48KiB）和`BuildInfo.json`（16KiB）；file URL、逐层no-follow、普通文件、有界UTF8、读前后文件／目录身份复核。不是用于用户私有档案的0700／0600创建器，不修改包权限或文件。
- 构建来源仅显示schema1白名单版本、build、profile、architecture、完整commit及dirty；须与当前Info.plist吻合。缺失、未知格式或不一致明确失败并可重试，不使用源码或在线替代，不声称已签名、公证或验收。
- 语言变化刷新标题与正文，分节使用与语言无关的稳定ID，不重建窗口或重读；窗口继承App外观，在隐藏Launcher前捕获调用屏幕，按最大交集面积选屏（平局优先当前屏幕），复用及显示器变化时夹紧可见窗口。打开说明不调用会取消桌面工作区任务的revoke入口。真实语言、断屏与多屏行为仍需原生验证。

## 验证与当前差距

| 验证面 | 状态 | 当前证据 |
|---|---|---|
| 产品事实／架构只读审查 | 已执行并修正发现 | 数据事实、预调度取消、固定包资源、无全局业务状态；不能代替编译 |
| 回归代码 | 已添加，NOT_RUN | 精确大小、缺失／UTF8／目录／文件链接／FIFO、版本与dirty；立即关闭重开、迟到成功／错误、重试、预调度退出、隐私零读取及语言不重读 |
| Swift定向测试 | BLOCKED，编译未开始 | 原4GiB、2CPU／4GiB内存、checkout独占正常门禁退出75；存储receipt `run-52d35b3fc71148c7b0924d86eb8a91aa`，iSpec测量`fbb92802-fba1-4fe5-9bd7-fbc7c6a2a1f9`绑定attempt `902e78e5-3db9-4ccf-9ea5-086d4bd214a1`；此后仅补静态审查修正，仍未获得编译资格 |
| 中英文catalog静态检查 | PASS：1189个源码key／2个bundle | 测量`b285e157-ea06-4c67-98a0-54017e253eaf`，新增59条catalog条目；不证明原生翻译布局 |
| 文档与规格静态检查 | PASS：193篇Markdown／66要求／223场景／301任务 | 文档测量`332862fe-f803-4ea7-bd2f-7a9575b66a26`，strict iSpec测量`f5b97797-b8fa-4d15-bd05-358da9dbcf61`；metrics已核对当前attempt绑定，历史measurementAudit的partial不伪装成全历史完整 |
| 优化App构建／真实打包资源 | NOT_RUN | 生产打包器已有LICENSE和BuildInfo复制步骤，新reader及App菜单尚需实际包验证 |
| 三窗口原生与辅助功能 | NOT_RUN | About／Help点击、离线、重开、缺资源、长文、选择、⌘W／Escape、VoiceOver、中英明暗、最小尺寸及多屏 |
| 正式发布与安装回退 | NOT_RUN | 没有发布、push、替换正式App或更改用户数据；不继承旧alpha.33完整资格 |

正常门禁拒绝后未降低阈值、改原预算、删租约、结束其他任务或改用未包裹编译器。资源准入恢复后先运行新增两套及OwnedTaskLifetime／Tools相关回归，再进行完整检查、优化Preview和22页／关键二级页面真实截图。任务62.2／62.3与完整八项目标仍开放。

# 独立桌面验收最新构建与原生复查

干净源418e937的独立配对已真实构建并完成Developer ID签名。测量`b9c771f4-61b6-41ae-a6f9-95970a90dd27`为0，原12GiB／2CPU／4GiB租约`run-46715f390bcd4e29961e823d206d388f`正常结束。实际日志`.local/pipeline/20261203T145631132846Z/review-build.log`保留-O／WMO，30处线程值全部1；目标设置预检、旧配对归档还原校验及最终签名绑定通过。manifest为`build/pipeline/desktop-review/pair/pair.json`，Review binary摘要`d258b99e151586559527556ad2c1ad6c3838dedb5cfa95447a0268d477f42138`，fixture为`9263667e4ac68a0c34b57ccd547dc0f869e3b4e768b7915790b10d8c649cf655`。编译额度实现自5a55ad1起未变化；此前两CLI与普通App的实际证据分别保留，不将此配对当成正式安装包。

原生生命周期测量`d2a30e44-387f-4f4b-a495-d4440c0e797f`为0，只证明本次启动／精确正常退出；功能资格为PARTIAL。Review83230、fixture83226最初会话可用，载入3条合成记录后，查询无匹配／恢复、Shift-Return、跨查询保留合并、顺序调整和预览均已观察。从预览按Command-Return执行复制并关闭面板，未读取系统剪贴板正文回验，不将它称为真实插入成功。

辅助功能权限不足时Insert禁用，连续两次Return保留拒绝反馈。随后逐个读取A／B／C合成窗口，计数全部0、正文与初始内容一致；没有通过手动Paste替代应用的自动插入验证。拒绝后的权限提示同时出现在预览与底部，视觉问题保留。手动授权问题已通过异步询问集中提出，未收到开启确认，也未由Agent更改TCC。

本次会话随后失效，所有设置与热键被禁用。精确PID／subsystem／ReviewScope类别的OSLog捕获到`2026-12-03 23:08:27.078763+0800`的`targetIdentityChanged:applicationUnavailable`。诊断测量`0e16f480-756e-467f-a83c-40abe48b1767`为0。此记录说明当次原生进程查询不可用；稍后正常退出的PID／birth一致，不能据此倒推失效时的内核身份或唯一原因。旧scope未重启、重试恢复或放宽比较；真实插入、窗口控制、权限撤销及实体热键仍待有效新会话验收。

启动回执为`.local/desktop-review/sessions/KeyDock-DesktopReview-e196ea0c-3930-4d6b-8155-fad6fa7f825c/launch-95a8efd0-e5e4-4337-8c26-1f9bc9e30e94.json`，stop记录Review／fixture均为空。观察与固定诊断在`.local/acceptance/2026-12-03/desktop-review-native-5d07e070-5e05-458b-bf63-9c01556789ef/native-ui-observations.json`及同目录`scope-diagnostics.json`。截图仅在本会话CUA中，无本地PNG声明。最新配对未包含于公开资产；正式App身份与原P0–P4验收保持独立。

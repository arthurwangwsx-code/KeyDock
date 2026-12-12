# master整合与范围核验

日期：2026-12-12。用户明确要求把本项目所有有效代码合入master，并整理页面效果、功能目标和差距。此次仅本地整合，不推送、发布、改写历史或删除分支／tag。

## 整合前核对

- canonical checkout：`/Users/ai/project/macOS/KeyDock`；仅一个worktree。
- master基线：`d116f51fb38f5e97c33061a7ea22e0d5441c8605`。
- 当前审查分支：`chore/product-release-review-20261212`，从该master创建；没有独立已提交代码，工作区仅上轮主Agent留下的文档修改和新文档。
- 通过GitHub只读API实时枚举68个分支；全部准确tip对象在本地存在，全部为master祖先，远端master与本地基线一致。该结论是本次远端读取，不是cached tracking equality。
- 逐项SHA／包含关系的本地回执：`.local/acceptance/2026-12-12/master-ancestry.json`；仅作为本机核验材料，不自动公开上传。
- 本地69个分支（含本次审查分支）及68个非HEAD远端跟踪引用均已包含于master；未合入差集为空。
- 29个tag解引用到commit后也全部可从master到达；未发现heads／remotes／tags之外的命名refs。历史分支和tag保留。
- 最初盘点的`git ls-files --others --exclude-standard`仅列上轮三份文档；本轮再新增页面目标对照和整合记录两份，共五份新文档，均由主Agent串行创建。`Apps/`、`Packages/`、`Package.swift`、`project.yml`相对master无未提交差异。

因此，没有需要从历史分支再次cherry-pick／merge的独立有效产品代码；不能为了产生合并数量，重放已在master的旧提交。本轮需要提交和快进整合的是产品／页面／架构文档及现有iSpec记录。

此检查覆盖可见Git引用与未忽略文件，不声称重新审查了所有忽略的构建／取证文件、reflog-only对象或历史个人数据；它们不被删除或自动发布。工作区中没有其它所有者的未提交源码需要转移。

## 本轮交付范围

- [整体产品定义与发布规划](../product/release-plan-2026-12-12.md)：全部能力的准确边界、里程碑和待决定事项。
- [逐页效果／功能／差距对照](../product/page-targets-and-gaps-2026-12-12.md)：22页分别列视觉目标、功能目标、当前源码差距与达标验证。
- [逐页截图覆盖](page-review-2026-12-12.md)：保留尚未运行事实与具体门禁，不把规划当作截图结论。
- [架构扩展性评估](../technical/architecture-review-2026-12-12.md)：可继续发布维护；统一能力、任务宿主、配置事务和类型化内容的演进边界。
- README和文档总览作为统一入口，现有keydock-foundation维护任务状态；原P0–P4、失败和待验项均保留。
- AGENTS.md同步用户已确定的500 GB实测空闲目标，保留120 GiB硬底线与准入／预留分开；不修改存储工具策略。

## 验证与收口

本次产品源码／工程配置无改动，验证范围为文档链接／规范／任务结构、Git差异与引用包含关系；不重复完整Swift／OCR构建，也不把历史发行测试记为本次测试。

原生截图流程按原2GiB预算复查正常门禁，等待到期退出75，receipt为`run-389400b4899b40a582d25c18ed04e617`；App未启动，没有降低阈值或停止其他任务。用户此前未答复的专项空间例外没有被视为授权。

已按“文档审查分支提交 → 检查通过 → master受控fast-forward”完成主体整合：`bd31976895f8c8914437e44fa314b28e2bc4a9d8`，10份Markdown文件、364行新增／1行删除。合并后已实际复核master工作区干净、全部本地／tracking／tag引用均为祖先，产品代码／脚本／发布配置与d116f51完全相同。随后仅补充本收口记录与iSpec完成状态，同样经检查快进；准确最终提交以Git历史为准。

静态验证：190篇Markdown、14个固定参考、64项要求、214个场景、279项任务的文档链接／结构检查PASS；strict iSpec PASS；分支策略与diff whitespace检查PASS。两位只读Agent复核新增逐页矩阵，修正文档证据文件名、Tools详情措辞、安装与Git边界后收口。

master基线与旧分支／tag均保留。此次本地整合没有push，远端master仍停在本次读取的d116f51；本地ahead不等于云端已同步。正式应用安装、当前截图与全部产品验收仍PARTIAL／NOT_RUN，不能由这次Git和文档通过替代。

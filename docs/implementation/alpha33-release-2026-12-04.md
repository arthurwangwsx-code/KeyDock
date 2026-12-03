# alpha.33 公开交付与镜像恢复

[alpha.33](https://github.com/arthurwangwsx-code/KeyDock/releases/tag/v0.1.0-alpha.33)已于2026-12-03 18:18:08 UTC公开预发行，面向Apple Silicon。精确tag与App来源为干净`ef95892f3c59c33570fa9f12a653340a88696404`，build33。后续文档和恢复工具提交不改写该tag，也不把其资格转算到其他源码。

## 交付证据

- 本机1195次Swift执行、210项Python、1110条中英文案及生产OCR双轮通过；资格在`.local/pipeline/20261203T164800247902Z/qualification.json`。
- 同源[Core CI47150807626](https://github.com/arthurwangwsx-code/KeyDock/actions/runs/47150807626)、[文档与210项脚本回归47150807606](https://github.com/arthurwangwsx-code/KeyDock/actions/runs/47150807606)和[优化查询性能47150806998](https://github.com/arthurwangwsx-code/KeyDock/actions/runs/47150806998)成功。云端系统OCR仍NOT_QUALIFIED，不能替代本机OCR证明。
- App公证`9a6dec9a-1c80-49c7-bfb1-786f0e837019`、DMG公证`cbb836b4-ebe6-49fa-8000-8a7e58a7c493`均Accepted，装订、严格签名及Gatekeeper通过。
- 四项公开资产齐全；ZIP为5427464字节、SHA256 `2c5ab52a6ce58ee815faf62e1dfcad5d6ece8bba3a52bbe5c57ed5a8ae27093e`；DMG为5802450字节、SHA256 `0e89b3467a8c9c262e7f6c259e982eaaf4e77a338ed28de7e81a3773ba16d9a4`。完整清单与校验文件随发行提供。
- draft、公开后及独立回下载均验证manifest、完整资产、源码、App与DMG信任和内容一致性。恢复／交付测量`badf312b-dc77-4b1a-9dd5-d5958ac3bc7e`退出0；[GitHub公开资产审计47172242269](https://github.com/arthurwangwsx-code/KeyDock/actions/runs/47172242269)也成功。

## 实际恢复与保留的失败

原12GiB完整构建流程已完成本机资格及正式App／公证，但`hdiutil create -srcfolder`返回资源忙；新版`diskutil image create from`的小型自造目录也以156失败。旧失败及alpha.31／alpha.32候选保留，不重复提交已Accepted的App输入。

发布验证现把可信资产与普通卸载清理分开：只读自有卷、准确SHA／inode／UID、App及Gatekeeper本次全部验证成功后，已知CoreDeviceService拒绝才单独记pending。旧alpha.32资产在新源码下连续验证两次通过，同一受控路径／缓存inode复用；不将其作为新App源码的资格。

HFS+直接生成虽能保留链接，但额外FinderInfo使正式App严格签名失败，未进入发布；UDF探针也因链接兼容问题被拒绝。最终恢复仅对自有工作镜像去除生成器额外加入、且原App不存在的FinderInfo／ResourceFork；不修改原App或用户quarantine／TCC。独立副本通过完整HFS文件系统检查、严格签名、原App全部字节与模式摘要及链接／安装文字验证后，才生成未提交creator并走原签名、公证、四资产和公开回下载流程。

该恢复使用工程原有`package --resume-work`的4GiB配置，只消费原有资格与冻结App，没有重新编译；完整构建仍使用原12GiB配置。源、版本、build、team、资格摘要及指定CI全部继续绑定。原App完整bundle SHA为`0c83a9b0de8edea687605b49fecefef1f738b5a5bccc5c59569d110dddf9231b`，未因恢复改变。

已知系统拒绝的只读验证卷和私有构建卷以待清理状态保留；这不等于清理成功。没有强制卸载、结束系统服务或扩大清理范围。恢复入口及限制见[镜像恢复合同](../technical/dmg-verification-cleanup.md)。

交付后将同一恢复方法固化为`recover_dmg_creator.py`及`dmg_metadata_builder.py`，新增源／路径／提交回执／creator checkpoint拒绝和4GiB入口回归；完整214项Python通过，测量`cb1fc829-f8a8-4fff-8312-b3d31e89a43b`。这属于后续工具源码的测试，不能补算为ef95892以外的App完整资格；旧版tag和资产保持不变。

## 产品与安装边界

本轮完成公开发行。正式`/Applications/KeyDock.app`尚未在本轮替换，最后实读仍为build28；不能把已上传、签名或公证等同于安装／实际启动成功。安装继续使用独立严格规则和reader兼容保护。

完整产品仍PARTIAL：目标恰好一次插入、权限、实体热键、IME／VoiceOver、多屏、最低系统、真实图片服务、完整视觉及长期驻留继续独立验收。独立Review的scope失效和此前所有原生失败保持，不随本次发行补算。

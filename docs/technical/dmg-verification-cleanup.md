# 发行镜像验证与待清理状态

alpha.32的App与DMG均已通过公证，实际只读内容验证也通过，但CoreDeviceService拒绝普通卸载使发布停止。本轮将发行资产可信度与本机卷清理分别记录，完整内容和签名门禁仍必须成功。安装替换沿用严格规则，不能把待清理状态称为安装成功。

发行核验先把准确DMG复制到`.local/release-delivery/verified-images/<sha>`的新inode，并保存输入身份。每次消费都核对源字节、缓存inode及摘要；只认领准确镜像路径、当前UID、单一准确挂载点和系统只读标志。挂载保持独占，持久输入不随远端回下载的临时目录移除。

同一镜像重试使用原挂载位置，但重新读取App完整身份、资源摘要和Gatekeeper结果。不会用旧PASS替代本次核验。验证前后及清理后再次核对输入；身份漂移、外来／可写挂载、验证失败、未知清理错误和超时均停止。

只有内容验证PASS，且普通卸载明确报告CoreDeviceService或模拟器仍在关闭，同时该自有卷仍以准确只读身份存在时，发行才可带`pending-os-dissent`继续。每次消费在`.local/pipeline/<run>/dmg-verifications`保存独立回执，并在镜像目录保存最新状态。回执失败也会停止；不强制卸载、不结束系统服务、不把本机路径加入公开资产清单。

alpha.31与alpha.32冻结候选保持原源和回执。修复另起新版本，以新的干净源码重新完成本机资格、同源CI、公证和公开回下载，不把旧资格转算到新版本。真实系统验证、公开交付和后续安装分别记录。

## 未提交creator的恢复入口

alpha.33已通过完整恢复公开发行，见[交付证据](../implementation/alpha33-release-2026-12-04.md)。后续遇到同类故障，在原候选对应的干净源执行：

```sh
python3 scripts/recover_dmg_creator.py
KEYDOCK_NOTARY_PROFILE='<已有profile>' python3 scripts/keydock.py ship
```

恢复工具使用原有package4GiB／2CPU／4GiB内存配置；只消费既有合格App，不运行编译或建立新资格。它核对当前源、版本／build／team、注册候选、本机资格摘要和指定CI；只恢复尚未checkpoint且尚无DMG提交回执的creator。已经有unknown／ID／Accepted请求时拒绝重建，继续使用原公证恢复协议。已经发布的版本不能借此重打或覆盖，下一次发行应先更新版本。

可用`make recover-creator`调用同一入口。工具从冻结image目录构造私有HFS+工作镜像，仅删除生成器新加且原App不存在的FinderInfo／ResourceFork。原App、quarantine、TCC及其他卷保持受保护。工作镜像复制到独立inode并提取HFS文件系统；只在准确文件路径、UID、未挂载设备、HFS头及容量一致时，对自有副本执行fsck修复和无写入复核。清洁副本压缩为UDZO后，再验证全部App身份、字节／模式摘要、链接和安装文字，才写creator checkpoint。完整签名、公证、Gatekeeper及公开回下载仍由原package／ship完成。

系统拒绝正常卸载时私有工作镜像与回执保留，不能报告清理成功；未知拒绝、身份漂移、文件系统检查失败及签名／内容不一致均停止。该工具不公开资产、不创建tag，也不授予系统权限。

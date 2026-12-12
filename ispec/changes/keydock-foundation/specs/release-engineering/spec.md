## ADDED Requirements

### Requirement: 随应用可用的离线说明
系统 SHALL 在About和Help菜单提供离线帮助、隐私与数据说明和随App打包的许可证；支持、反馈与隐私请求统一使用arthur.wang.wsx@gmail.com，不从邮箱推断法律发布者身份。

#### Scenario: 打开与重复打开说明
- **WHEN** 用户打开帮助、隐私或许可证主题
- **THEN** 每个主题最多复用一个独立原生只读窗口，保持可选择的稳定阅读正文；重复打开可见主题不重读或重置选择，不修改业务草稿、任务、配置或审批

#### Scenario: 许可证或构建信息不可用
- **WHEN** 当前主App的固定资源缺失、非普通文件、符号链接、超限、非UTF8或读取期间身份改变
- **THEN** 拒绝该资源并提供明确反馈和重试，不读取源码目录、用户配置或网络替代；LICENSE上限48KiB、BuildInfo上限16KiB

#### Scenario: 构建元数据不一致
- **WHEN** BuildInfo的schema不受支持、dirty缺失或版本／build／commit与当前Info.plist不一致
- **THEN** 显示构建信息不可用，不伪造版本或推断签名、公证、安装及产品验收资格

#### Scenario: 关闭重开或退出期间读取尚未结束
- **WHEN** 读取在调度前或执行中被取消，或者旧读取迟到完成
- **THEN** 旧请求不能发布到新呈现，每主题真实worker收口后才能重读；正常退出取消并等待全部自有读取，不把取消槽位当作worker已完成

#### Scenario: 阅读时的业务快捷键与语言
- **WHEN** 说明窗口拥有键盘或用户切换语言
- **THEN** Run／Stop／New AI菜单不能作用于后台任务，复制／全选／关闭保持原生行为；窗口标题和说明按当前语言更新，不因此重新读取资源，许可证原文保持不变

### Requirement: 默认master开发
工程 SHALL 按2026-12-03用户决定，以master作为唯一长期基线与默认开发分支，使用单canonical checkout和单写入者；常规任务不自动新建分支。

#### Scenario: 日常开发与检查
- **WHEN** 主Agent在master进行日常实现、文档或相关验证
- **THEN** 默认分支检查直接通过，不要求特殊allow参数；相关检查和审查后小步提交，保留WIP、历史、已批准远端及既有发布门禁

#### Scenario: 明确要求临时隔离
- **WHEN** 用户明确要求使用临时分支
- **THEN** 只从干净master的精确HEAD创建，经验证后受控fast-forward回master；历史分支保留，不创建worktree、不复制checkout、不强推或自动删远端分支

### Requirement: 单一源码与工程流水线
系统 SHALL 让本地与CI复用同一检查／构建入口，正式包绑定完整且干净的源commit、版本/build、架构与精确tag。

#### Scenario: 构建期间源码改变
- **WHEN** 正式构建或公证期间HEAD／工作区发生改变
- **THEN** 流程停止，保留日志与产物，不把新旧来源混为同一可发布版本

#### Scenario: 调试安装
- **WHEN** 开发者运行统一调试命令
- **THEN** 构建并安装独立preview身份，使用隔离数据并停用真实上下文采集／凭据存储

#### Scenario: 编译器内部并发与共享额度
- **WHEN** 本机通过统一入口构建、检查或采样
- **THEN** 重任务显式申报checkout写锁及CPU／内存，Swift任务内部不按整机核心数再次并行；保留优化级别与存储门禁，解析后的目标设置不满足codegen额度时不编译，实际日志违规则拒绝继续签名交付；设置预检不冒充完整执行计划

### Requirement: 可信发行资产
正式发行流水线 MUST 验证Developer ID team、Hardened Runtime、Apple公证Accepted、装订与Gatekeeper，全部修改完成后计算最终ZIP／DMG摘要。

#### Scenario: 内容合格但系统拒绝普通卸载
- **WHEN** 发布环节已重新验证准确镜像SHA、只读自有卷、App完整身份及Gatekeeper，而普通卸载明确被CoreDeviceService或模拟器关闭状态拒绝
- **THEN** 内容记录PASS，清理单独记录pending并保留持久镜像、挂载路径和系统原因；可继续发行该合格资产，每次再次消费须重新核验，不能把清理记成成功；安装替换仍使用严格停止规则

#### Scenario: 待清理挂载复用或未知清理错误
- **WHEN** 同一SHA镜像再次核验，或系统返回未识别的卸载失败
- **THEN** 只复用准确缓存inode、当前UID、准确路径和只读状态全部匹配的挂载，并重验App和Gatekeeper；身份漂移、验证失败、未知错误或清理超时均停止发行，保留失败证据

#### Scenario: 公证失败
- **WHEN** Apple返回非Accepted或缺少有效结果
- **THEN** 流程停止且不公开发行，不自动降级签名或篡改系统安全策略

#### Scenario: 资产与源码不一致
- **WHEN** 资产内容、版本或源commit与清单／tag不一致
- **THEN** 上传或公开步骤拒绝执行，保留已有不同字节的资产供核查

### Requirement: 不可变公证输入与恢复
流水线 MUST 保留creator原件、独立inode的签名提交输入及独立装订资产，以源／版本／team／本机资格／指定CI／准确输入SHA绑定持久候选和公证回执；默认重试只复用同一候选，不自动重复提交未知请求。

#### Scenario: creator仍被系统持有
- **WHEN** 系统镜像helper在创建结束后仍持有creator原件
- **THEN** 通过普通复制和复制前／副本／复制后摘要验证创建独立消费文件，验证／签名该副本，不杀系统helper、不强制detach或删除原件

#### Scenario: 上传中断或丢失ID
- **WHEN** 上传超时、取消、异常退出或ID落盘失败
- **THEN** 保留unknown或已知ID；完整响应中已得到的ID先持久保存，没有ID则停止。显式提供服务ID后，只有Apple日志jobID与提交SHA匹配才可绑定，不凭文件名或时间推断

#### Scenario: Accepted后装订失败
- **WHEN** 同源候选已确认Accepted而最终资产装订失败
- **THEN** 保留失败输出，从原不可变输入重建装订副本并重新验票／Gatekeeper／ZIP与DMG一致性，不再次生成、重签或提交输入

#### Scenario: 候选索引丢失或协议未知
- **WHEN** 持久索引缺失而仍有候选，或回执schema／输入／源发生变化
- **THEN** 默认入口拒绝新提交；未知协议和改变的输入保持拒绝，仅显式路径可在完整验证后重建兼容索引，不能自动认领最新目录

### Requirement: 安装替换与回退
安装工具 MUST 核验目标身份、签名team与资源摘要，使用同卷原子交换和受身份保护的回退回执；不能覆盖用户配置或强制结束未知进程。

#### Scenario: 只读校验卷不能正常卸载
- **WHEN** 系统阻止流水线自有DMG校验卷正常卸载
- **THEN** 安装停止并保留卷，报告有界的系统原因及准确路径；同时发生的App验证错误也必须保留，不强制卸载、停止系统服务或把清理失败报告为安装成功

#### Scenario: 目标存在未知进程或目标漂移
- **WHEN** 同bundleID进程来自未批准路径，或退出等待期间目标改变
- **THEN** 安装／回退停止，不退出未知进程或覆盖新目标

#### Scenario: 替换后检查失败
- **WHEN** 原子替换后可确认身份的检查发生失败
- **THEN** 尝试补偿已知交换并保留两份App与回执；无法确认时明确needs-recovery，不静默删除备份

### Requirement: 公开仓库与可验证预发行
系统 SHALL 保留master为长期基线，在已核对账号的KeyDock公开源码仓创建精确tag的预发行，公开前后回下载验证资产与签名。

#### Scenario: 断点重试上传
- **WHEN** draft已有部分资产
- **THEN** 逐一比较现有字节，只补传缺失资产；不同内容不clobber，验证完整后才公开

#### Scenario: 预发行与产品验收
- **WHEN** alpha已通过签名公证与上传
- **THEN** 仍单独记录UI、AX、IME、物理快捷键、最低系统与真实模型的未完成验收，不宣称可日用全部通过

### Requirement: 本机一键发布
正式发布 SHALL 由本机干净且与GitHub master一致的源码完成全部Release构建、签名、公证和打包；云端仅执行独立同源core验证及公开资产审计，不再默认构建Preview安装包。

#### Scenario: 发布预检或恢复
- **WHEN** 运行ship预览或再次发布同一版本
- **THEN** 预览只读；源、远端、tag不一致立即拒绝，已有同源冻结候选或完整包不重复构建，CI失败或资格失效不继续上传

#### Scenario: 从本地到GitHub
- **WHEN** 同源core、本机资格、签名公证及包校验均通过
- **THEN** 创建或复用精确tag，上传draft并回下载比较本地manifest和资产，成功才公开并再次复核；安装必须显式请求

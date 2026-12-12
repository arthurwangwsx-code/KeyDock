# typed文本能力与Workflow候选

2026-12-12，完整目标7的任务63.1切片，从`da8a5a9`串行继续。当前集成分支仍未取得新代码编译／原生资格，master仍保留`c5f46d1`。本文记录已写候选及兼容合同，不把独立Core、单一Workflow接线或源级审查当作统一能力平台全部完成。

## Registry与冻结

CommandCore新增TextCapabilityInput／Result和TextCapabilityRegistry。输入／结果为文字值，按UTF8字节比较；没有Any载荷、系统上下文采集或第二任务数据源。Descriptor复用CommandExecutionReference与ActionDescriptor，声明text→text、显式输入和read效果；声明本身不是执行授权，调用方仍拥有范围、预算、取消和输出去向。

宿主编译期注册同步、非throwing、Sendable函数。目录最多128项，按ID／版本确定排序，重复精确reference拒绝，不静默去重；缺v1而只有v2时拒绝，不回退最新版。FrozenTextCapability持有实际函数和注册期UUID，替换目录不会重绑定旧冻结函数。注册UUID只区分进程内注册，不写配置、持久任务或授权指纹，也不是代码签名／行为证明。

内建`keydock.text.trim` v1继续调用原来的`trimmingCharacters(in: .whitespacesAndNewlines)`，不引入Unicode规范化。空文字／空结果合法。注册和文本函数不创建Task、Process、网络、剪贴板或文件动作；任意扩展同步代码的耗时不能靠这一纯函数合同强制抢占。

## Workflow兼容接线

AutomationCore新增对CommandCore的单向依赖。WorkflowCompiler仅在确有trim步骤时解析精确v1并把冻结函数放进WorkflowPlan；无trim流程不依赖该版本。Plan构造限于同文件Compiler并检查不变量，Equatable保留原定义／预算／交互字段并比较冻结注册身份，避免同reference不同注册被混为同一执行快照。计划相等不代替授权。

Runner只将原trim表达式改为计划中的冻结函数，仍处于本地`.transform`分支；没有移入host／WorkflowTimedCall，也没有生成外部child或unknown副作用。原`.running`持久屏障、取消／deadline检查、累计输出额度、UTF8裁断、终态持久化以及成功材料发布顺序保留。Registry没有另加更小输入／输出限制，显式Workflow输入预算最高1MiB继续可用。

WorkflowDefinition的操作枚举和Codable没有新字段；冻结缓存不进入旧定义／fingerprint。源码上的编码未改与新测试中的编码前后相等只说明候选设计，历史兼容仍须实际执行既有RunDefinitionFingerprintTests的v1 golden向量，不能提前宣称通过。

## 验证状态

| 验证面 | 当前状态 | 证据／后续 |
|---|---|---|
| 独立架构源码审查 | 已执行 | Sendable／闭包、精确版本、Plan构造与相等、单向依赖、Runner本地顺序；不是编译结论 |
| 新Core与Workflow回归 | 已写，NOT_RUN | 重复／错版、冻结后替换、Unicode／空结果、1MiB、累计输出裁断、持久屏障、无child／host、成功材料及observer取消 |
| 实际Swift定向测试 | BLOCKED，未编译 | 原4GiB／2CPU／4GiB内存／checkout独占正常门禁退出75；receipt `run-f127acad8dc54a34a931d44020b98d14`，测量`8efe9feb-9449-4c3d-ad6b-99f3db4d72d8`绑定attempt `d9315357-7f9e-482a-b716-b3dd1500d8d3` |
| 文档／本地化／规格静态检查 | PASS | 196篇Markdown／68要求／236场景／301任务、1217中英文key／2个bundle；测量`14567f3c-a5b0-4d4e-844e-3ce94d44ff72`、`44f508a3-a176-4f45-8210-587711e07e6d`、`94158386-580d-4886-8b7e-44a69b2d15b3` |
| 历史golden／完整回归 | NOT_RUN | 本次过滤已包含RunDefinitionFingerprintTests，但门禁未放行；旧alpha.33资格不扩展到本候选 |
| App／22页／原生／发行 | NOT_RUN | 没有新截图、真实服务、安装／签名发布或master晋升；全八项目标仍开放 |

空间例外仍未获得用户明确答复，未启用；没有改变原预算、阈值或其他任务。Core合同和审查仍可独立推进，不能把当前编译门禁表述为整个项目没有可做工作。

## 完整纵切还需完成

Tools、Launcher／shortcut的发现与显式输入，Agent独立且默认空的精确版本allowlist、Broker／审批／journal、cooperative worker取消及TaskRuntime票据都尚未接入。相关配置／导出／Envelope／reader版本必须与参数表单迁移串行协调；不能因read声明自动扩大内建只读Agent，不能创建第二RunStore，也不能用新registry掩盖原全局Store耦合。

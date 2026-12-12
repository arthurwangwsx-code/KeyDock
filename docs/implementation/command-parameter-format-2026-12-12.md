# CLI参数定义、执行对象与格式迁移候选

后续：[共享参数准备页](command-preparation-2026-12-12.md)已写四入口和Prepared宿主接线、Terminal明确同意、源／关闭围栏与预算。以下保留本格式阶段事实；新候选仍未编译，定义编辑、自动化绑定与新attempt尚未完成。

2026-12-12，从`b4baf67`继续任务61。此增量把先前纯Core参数模型接入保存定义、底层执行及reader合同；不代表参数功能全链路完成。仍未编译，稳定master保留`c5f46d1`，没有新App或截图。

## 唯一模式与执行边界

SavedCommand新增可选parameterForm；nil省略编码，旧固定arguments及校验预算保持。非nil与非空固定arguments互斥，编码／解码／保存均核对表单；显式null不当作旧固定模式。PreparedCommandInvocation移除独立form入参，只从definition.parameterForm解析答案，不能遗漏form或用旁表覆盖保存定义。答案与ResolvedCommandInvocation仍不实现Codable。

ProcessRunner新增Prepared入口，内部worker持有无保存ID的ResolvedCommandInvocation；普通SavedCommand入口看到form即返回parametersRequired，不分配worker，也不因所有字段有默认值而自动执行。固定入口保持旧会话容量、校验、取消、超时及真实worker回收路径。TerminalLaunchScript新增Prepared纯文字重载，但不写文件或打开Terminal；旧SavedCommand重载、WorkflowCommandBinding、SavedCommandAITool及App直接／Contribution运行路径均拒绝未准备form。

当前Agent运行在读取provider／凭据前拒绝尚无用户预绑定的form，预览同步拒绝；Workflow编译阶段拒绝尚无逐step typed绑定的form，包括调度预检。不将空argv、默认答案或一份commandID缓存冒充完整自动化接线。四个用户入口目前只有明确拒绝，尚无共享准备页，故不能宣称参数命令已经可在App中使用。

## 串行分配的格式

| 合同 | 候选版本／行为 |
|---|---|
| AppConfiguration | 当前6→7；读取1…6迁移为7，旧header按键存在性拒绝parameterForm，包括null；7只接受合法单一参数模式 |
| SavedCommand定义指纹 | 固定继续旧投影1；form使用投影2，包含完整定义／默认值及UTF8字节，不含本次答案 |
| 导出definitions | 3→4，显式投影form／默认值，固定省略；整体仍8MiB，不借1MiB单值限制误拒绝合法六倍JSON转义；根格式1／resources4不变 |
| Invocation输入形态 | 增加unretainedCommandParameters，必须属于SavedCommand的typed运行引用，不包含答案、argv或再次执行授权 |
| Invocation Envelope | 参数形态写7且旧header拒绝；纯图片仍6，其余沿原最小版本选择，冷启动仍转interrupted且不重放 |
| 安装reader声明 | Invocation读写1…7；配置读1…7、写7；声明schema3及材料v1不变，旧reader在退出／交换前拒绝不兼容数据 |

Python reader探测同步header、形状与参数运行类型；它不是Swift字段解析器的完整重复实现，form的类型、值及argv语义由Swift验证。配置／Envelope7已由本候选占用；后续Workflow绑定、Agent allowlist等格式必须串行重新分配，不能另一个合同独立复用7。安装后第一次保存设置即可能写7，即使没有form，也不能声称旧alpha.33可不恢复数据直接回退。

qualify-install新增合成签名v6 reader对configuration7及空Envelope7的安装／回退拒绝、当前reader放行和数据／双App摘要保留场景。脚本尚未执行；它不启动App、不证明真实旧二进制或参数运行。正式打包版本、签名公证、安装启动及实际升级／回退均另验。

## 回归与审查

新增Core回归包括固定编码键、默认／缺失、冲突及null拒绝、Process原始argv探针、Terminal纯脚本文字、旧Workflow拒绝、Envelope7／错类型／冷恢复。新增Feature回归包括1…6旧header、新模式roundtrip、精确Unicode默认值指纹、无答案导出、大量控制字符JSON展开及各旧宿主零任务／零intent。凭据测试先用合成有效配置与注入抛错reader证明路径可达，再核对form拒绝时不读取；没有网络请求或真实钥匙串访问。

当前版本／definitions断言、Python reader矩阵同步，保留历史图片Envelope6断言。另修正上轮AgentProfileOriginTests的fixture：始终显式写入profiles；默认空测试域不能意外继承App默认自带的Agent，否则first／count／ABA断言前提不成立。这是源码审查修正，没有实际测试失败或通过记录。

只读架构审查推动修正测试参数顺序、Agent预览与运行不一致、JSON展开导出上限；没有替代编译。正常4GiB／2CPU／4GiB内存／checkout独占的Swift定向＋Python完整流水线被共享空间门禁拒绝，退出75，测试进程未启动。receipt `run-f19b9d1f05f94db6b4ba249e52880735`，测量`0bf0bc93-3eae-4e45-810b-f6e7ae228972`，attempt `725fdc4d-b7b3-4e1c-8a49-862b4bab3bb0`。空间例外没有明确答复，未启用，预算／阈值不降低。

本轮实际静态检查通过198篇Markdown／14参考／70要求／246场景／304任务、1223中英文key／两个bundle、strict iSpec、六个修改Python文件的AST语法与git diff检查。对应测量`1693f577-e539-485c-9bc2-cce670f95dd7`、`14cda3c1-c723-4168-88ba-565c9f1bec71`、`c5cead68-f4a0-4f0a-b409-dee426f27626`、`f0747355-07b2-429f-8076-09dba39b193f`、`83c1ba6f-a6ca-4c60-8b7d-aa8a08c125e1`均绑定本attempt。AST不执行代码，以上检查不证明Swift语法／类型、Python行为或运行验收。

## 完整参数功能仍需完成

Commands需有可保稿的定义编辑、字段和argv片段；Launcher／shortcut／Settings／Collection须统一presented／started／rejected语义，准备／取消不建任务或写intent。准备页要区分默认／自定义／省略及空／false，choice用字节精确UI身份，审阅后冻结准确argv，再检查定义代次、contribution epoch与单次提交。

Workflow需要按stepID保存与解析literal／stepInput／promptAtRun，静态计划完整预检；Agent由用户预填，模型仍是严格空object，审批／资源／runner使用同一个冻结DTO。旧Broker的16KiB完整审批预算与新form较大argv需明确衔接，不能截断摘要后批准未显示的参数。新attempt必须重新填写，不从历史恢复答案。

Terminal当前App路径会将argv写入临时.command，unknown时可能保留；参数化Terminal必须另完成明确的传递、说明及临时数据生命周期后接入，不能把现有路径当成“答案纯内存”。命令输出也可能回显参数，用户选择保存输出与自动保存答案对象是不同合同。所有入口的真实argv、失败／取消／unknown／intent故障、冷恢复、答案落盘哨兵、双语尺寸／键盘／IME／VoiceOver和逐页截图仍未执行，任务61及全八项目标保持开放。

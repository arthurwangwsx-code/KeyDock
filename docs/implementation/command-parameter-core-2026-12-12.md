# CLI参数纯Core候选

后续接线见[CLI参数定义、执行对象与格式迁移](command-parameter-format-2026-12-12.md)。本文保留原纯Core阶段记录；后续候选已把form归入SavedCommand、移除工厂独立form参数并接入runner／格式，但仍未编译，完整App准备与自动化绑定未完成。

2026-12-12，完整目标1的任务61.1基础实现，从集成候选`b007ac6`串行继续。当前为独立新增ExecutionCore模型与测试；现有SavedCommand、App、runner、配置、导出和Invocation格式没有接入新字段。本记录不代表完整参数表单、四入口、审批或真实argv已完成。

## 已写入的合同

`CommandParameterDefinition`定义稳定ASCII字段ID、显示名称、类型、required和可选默认值。类型覆盖文字、Int64整数及上下界、精确choice、布尔和显式文件／目录路径。`CommandArgumentPart`定义literal、完整value、两个argv项的option和true时输出的flag，按照片段顺序确定性生成参数。

- 无答案key使用定义默认值；显式`omit`覆盖默认并省略可选字段；required检查是否存在，空文字、零和false均可为合法显式值。缺失可选option连同名称一起省略，false flag不输出，布尔作为value／option时统一输出`true`或`false`。
- 完整定义和全部默认值先校验，非法默认值不会因后来答案覆盖而被掩盖。未知答案、未知引用、重复ID、未引用字段、错类型、NUL和非法整数拒绝。错误只携带定义索引，不包含答案正文。
- choice匹配、去重与模型相等使用UTF8字节，不将规范等价Unicode序列合并。文字、路径和literal不分词、不规范化、不进行shell或环境变量求值。Int64使用十进制标准表示；需要保留前导零的参数应使用文字字段。
- 文件／目录路径只校验绝对形式、NUL和4096字节上限，不读取磁盘，不展开`~`／环境变量，不证明存在、类型或访问权限。解释器／终端标记保留原命令值；该标记不构成“程序不会解释参数”的保证。
- option／flag名称是原样输出的独立argv项，不要求短横线前缀，不自动生成`--name=value`；空白、控制字符、空名和单独`--`拒绝。明确的`--`可用literal表达。

## 预算

| 范围 | 上限与语义 |
|---|---|
| 字段／choice／片段 | 32字段、每choice最多64项、256片段；每片段最多两个argv项，总计最多512项 |
| ID／label／option名称 | ID为字母起始、字母数字下划线、最多32 ASCII字节；label与option名最多256 UTF8字节 |
| 定义文字 | ID、label、choice、默认值及片段字符串合计262144 UTF8字节；不是Codable JSON编码字节数 |
| 有效值 | 全部最终有效字段各计一次，合计131072 UTF8字节；不重复计算被多次引用的同一字段 |
| 展开argv | UTF8正文合计196608字节；重复引用另计，逐项检查剩余额度后才追加；不等于OS的argv＋environment限制 |

新表单采用单独argv额度；旧固定命令保留原校验和原argv，不因新模型被加上该上限。表单准备要求基础SavedCommand的固定arguments为空，拒绝同时存在两个实参真值。零字段的literal表单及零片段空表单均有明确语义。

`PreparedCommandInvocation`仅可通过类型内的`prepare`创建，保存不可变原定义／表单与独立`ResolvedCommandInvocation`。执行DTO没有保存ID，Prepared和执行DTO均不实现Codable；本次答案与定义里的可保存默认值区分。准备过程无文件、网络、Process、权限或任务副作用。准确资源指纹、定义revision／贡献epoch复核、intent与执行器接入属于后续完整合同，不能借Prepared类型视为已获得执行资格。

## 验证与资源状态

| 验证面 | 状态 | 证据 |
|---|---|---|
| 独立架构源码审查 | 已执行 | 校验顺序、默认／omit／空／false、精确Unicode、剩余额度、旧固定行为及DTO所有权；不是编译证明 |
| 新Core测试 | 已写，NOT_RUN | 十项测试函数覆盖预算边界／＋1、重复膨胀、非法默认／定义／答案／引用／NUL、整数溢出、Unicode编解码、路径、旧固定、冻结定义及原子参数 |
| 准确干净候选验证 | BLOCKED，未编译 | `b007ac6`且Git干净，正常4GiB门禁仍75；receipt `run-c7437deb022c4356a415e6886151d1ea`，测量`5c9eaf5a-d1f2-4e02-833d-91fb69d2ae53` |
| 参数Core定向测试 | BLOCKED，未编译 | 正常4GiB／2CPU／4GiB内存／checkout独占门禁75；receipt `run-202913a8ee174c7bb6edf18a0df01a69`，测量`7c419774-2a6a-4bc8-9e18-26eec269470a`；两者绑定attempt `31415d7a-3b6e-4109-b593-16423ec0d046` |
| 文档／本地化／规格静态检查 | PASS | 195篇Markdown、67要求／232场景／301任务、1217中英文key／2个bundle；测量`f4898893-3397-4600-89ca-96210b41fb7f`、`b82834ee-3902-48d6-8374-1ba8365ccb26`、`a0f9a3d9-6f4e-4a65-96e9-913069881cea`，不替代编译或原生资格 |
| App／真实argv／原生／迁移／发行 | NOT_RUN | 没有生产接线、版本迁移、真实命令执行、截图、push或发布 |

本轮只读检查KeyDock的build／.build／.local，总计约4.5GB且混有需保留发行资产与证据，不足补齐正常准入缺口；未删除任何目录。已向用户提出明确4GiB测试／8GiB Preview／2GiB截图的一次任务空间例外，记录时尚未答复，未使用该例外。原门槛、预算、租约和其他任务保持不变；源码与独立Core工作仍可推进，不能称全部目标停止或完整验收通过。

## 完整目标下一段

任务61继续要求Commands编辑、Launcher／shortcut／Settings／Collection四入口统一准备、准确预览与审批、一次提交与持久intent、Workflow逐step绑定、Agent预绑定、冷启动／新attempt及答案不落盘，配置／导出／Envelope和安装reader串行分配版本。现有59／60／62候选先取得真实编译和回归资格，再做共享宿主及模态生命周期接线。全部八项目标保持开放。

# Agent费用阈值：精确金额与运行核心

2026-12-03，基于master `d7b7739ae93938b80b56c04c69de3ed860a68a3a`的增量。原5.4及任务50的完整费用能力仍在建设；本切片完成基础值与Runner门禁，不代表App已经提供费用限制设置、持久恢复或正式发行资格。[完整合同](../technical/agent-estimated-cost-limit.md)。

## 已接入的核心

- `ExecutionCore`提供正十进制阈值及纯数字费用快照。输入沿用18位有效数字／小数位限制；计算结果另用有界精确往返验证，接受合法1e-24，不经过Double、显示舍入或单价输入解析器。快照支持只剥离数字、保留阈值与费率依据的投影，尚未接入Invocation持久化。
- 费率依据包含准确服务指纹、wire模型、币种、单价、ID／revision及策略，排除frozenAt；改价及ABA会改变依据，重新冻结时间不会。Provider声明实际用量身份，无法核对则费用准入拒绝。
- 每run独立meter接收非封口recorder快照，要求每轮一个新attempt、旧事实不变、完整用量及同一冻结费率。未知状态保持不可继续，并保留可核实的部分金额。关闭阈值沿用原未知用量行为。
- Runner先检查费用准入，再创建conversation或查询broker；每轮先核实token，再授权费用继续。等于且没有工具可完成；等于仍有工具或超出即停止，整批工具及后续模型请求均不派发。取消／超时保持原优先级，不把成功模型调用改写为失败或退款。

## 合成验证

金额／快照、meter、原token门禁、单价与Chat兼容回归，工具报告27项通过，测量`f62a7933-5ab7-49c1-ac4c-e58afcecb49d`。追加两种协议的实际生产Provider／Conversation／JSON请求构造与受控transport后，47项定向通过，测量`a9604bee-9e3b-48fc-a357-8f16b3fdb31a`。参数化样本另含达线／越线、两工具批次、两轮非封口、缺用量、五类前置拒绝、token优先与取消；同responseID的独立attempt分别收费。

回归使用合成输入、合成费率与内存transport，没有外部网络、Keychain或真实账单。零HTTP结论对应生产Provider没有调用transport.open；不冒充真实外部服务资格。

首轮有测试声明缺少func、跨actor复合断言的编译失败，测量`021fa833-4e8a-4a02-b130-351d8bc90853`和`a0205d4c-991c-45ff-ae7b-a100220368e0`已保留；修正测试后通过。这些不是已复现的产品RED。日志位于`.local/acceptance/2026-12-03/agent-cost/`。

## 后续完整接线

开发态完整本机检查通过：Swift工具计数1132次、177项Python、1056条中英文案及生产OCR两轮，测量`17bcf1b0-01c9-4765-9a8c-505151cb7d7f`。准确汇总为`.local/pipeline/20261203T044503239327Z/check-summary.json`，源`d7b7739`加本轮dirty增量，不作为干净正式发行资格。之后仅追加了超时优先的测试，两种协议样本均通过，测量`fb763d54-2272-4542-88a8-ffcfd2550363`；没有修改生产代码或以该单项替代全量检查。

1. Host在读取凭据与连接MCP前冻结唯一费率，同一快照进入Provider和运行合同；审批、新attempt、改价／删价／ABA及在途编辑分别验证。
2. Agent定义／配置schema5／完整导出，以及Invocation Envelope4保护未保存profile的费用事实；任务恢复、手动清除、自动TTL及晚快照围栏同步剥离数字。
3. 原生中英设置、任务／审批状态、缺价及达线／未知反馈；完整回归、干净源CI、签名安装回退与真实服务分别验收。

当前App没有开放费用字段，也没有把本切片数字写入旧版Invocation Envelope3。旧正式安装仍为alpha.28，公开包为alpha.30；不能据此宣称用户已能在设置里启用费用限制。

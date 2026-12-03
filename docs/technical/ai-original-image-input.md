# AI原图输入建设方案（进行中）

2026-12-03。初稿基于KeyDock 008c14d与AiBox Provider的只读设计分析。临时图片值、身份固定读取、双协议wire、全局／场景设置、App选图／预览、内存池、请求与恢复保护已接线。98749b3完整本机1195项Swift执行／197 Python／1110 key及生产OCR双轮、有界优化Preview和两次原生运行通过；观察中英明暗、损坏替换、图片单独输入、PNG／JPEG、模型分离、恢复决策及真实在途取消。紧凑结果定位与重复提示继续打磨，带图直接退出、在途关闭草稿、真实服务、峰值／长期RSS及正式交付另验，完整能力仍PARTIAL。见[基础层复查](../implementation/ai-image-foundation-2026-12-03.md)、[设置接线](../implementation/ai-image-settings-2026-12-03.md)和[App增量](../implementation/ai-image-input-2026-12-03.md)。不把OCR文字或底层API当作App原图闭环已完成。

## 现状与参考

- AIMessage继续只有字符串content；新AIRequest.image是非Codable的单张临时载荷。Responses文字history保持原预算，图片只在当前wire投影；App当前OCR／导入文本入口仍不等于已能发送原图。
- AiBox的OpenAIResponsesWire与OpenAICompatibleProvider+Requests按模型图像输入能力决定content parts，再分协议编码。只借鉴能力判断与adapter分层，不复制私有实现，也不迁移真实附件、会话或凭据。
- 只读参考版本为AiBox 19aa63e7cdc827d728745635a41b37c1d20dcfe4，上述两个provider文件在检查时无工作区修改。
- OpenAI官方[图像输入指南](https://developers.openai.com/api/docs/guides/images-vision?api-mode=chat)及[Responses参考](https://developers.openai.com/api/reference/resources/responses/methods/create)支持Base64 data URL；两种协议的图像part结构不同。支持的detail依模型而异，不能从模型名或服务清单推断。

## 拟建合同

1. 先完成明确选择的一张PNG／JPEG从入口、预览、模型判断到发送／取消的完整闭环。默认仍为文字输入；不支持图像时明确阻止发送，由用户另选本地OCR动作，不静默丢图后发送文本。
2. MacAdapters负责固定文件身份、有界读取与实际格式／尺寸检查；输入草稿负责显示、替换、移除与revision，AICore只接收不可变的内存快照。初稿建议原始字节4MiB、像素3200万；具体上限须和编码膨胀／解码内存预算一起验证。
3. 模型设置增加可冻结的图像输入能力依据：官方推荐能力与用户明确自定义声明分开，服务/models返回ID不构成图像能力证明。不满足能力时在读取凭据及创建transport之前拒绝。
4. Chat Completions与Responses各有显式wire adapter；无图片时保持现有文字请求。只在user内容中带入选定图片，不把图像能力当作工具授权；Agent仍走原ToolBroker。
5. 原图与Base64只留在草稿／准备请求／当前transport所需内存中，排除配置、普通日志、导出、Invocation及可选任务材料的默认存储。输入来源只显示通用来源及用户正在审阅的文件信息；不将真实路径塞进模型正文。
6. 关闭、移除、重试及在途改模型继续使用现有draft出生身份、取消与冻结合同。worker真正收口后释放请求持有的bytes；重启不会自动恢复图片或发送。
7. 当前Responses history编码总量有1MiB围栏，不能为图像把所有文字／工具预算一起放大。图片原始字节、Base64膨胀、文字与opaque续接分别计量，发送前再验证总wire上限；优先让图片Data只存在非Codable的AIRequest瞬时载荷中，保持通用AIMessage序列化不含原图。
8. 恢复记录可保留“曾含未保留图片”的最小形态标识，但不含图片、路径或Base64；新尝试须重新提供图片或明确改为纯文字，不能只恢复文字材料后静默改变原任务范围。同步考虑reader版本保护、全局图片内存预算与worker取消后的实际释放。

## 完成证据

用自有生成的PNG/JPEG验证两种协议的准确MIME、原始字节与wire parts；不兼容模型零HTTP／零凭据访问，坏格式、超限、文件替换、取消与迟到回调有确定性回归。实际中英深浅色审阅预览、移除、关闭和切换模型；确认导出／磁盘metadata不含图片。真实服务联调另记，不能以loopback宣称所有自定义兼容服务支持。

通用Agent／Workflow若后续接入图片，须消费同一冻结输入合同，不能另建绕开权限、预算与生命周期的图片旁路。

## 当前实现边界

纯AICore提供4MiB／32MP快照、PNG分块CRC及JPEG头尾／尺寸检查、准确user消息绑定、官方能力依据和按服务／模型／协议绑定的自定义声明。MacAdapters单向依赖AICore复用快照与上限，另做真实ImageIO解码、全局串行解码和文件读前／读后身份核对；基础层不反向依赖平台。

2026-12-03逐项核对官方模型页面：[Sol](https://developers.openai.com/api/docs/models/gpt-6.2-sol)、[Astra](https://developers.openai.com/api/docs/models/gpt-6.2-astra)、[Terra](https://developers.openai.com/api/docs/models/gpt-6.1-terra)、[Luna](https://developers.openai.com/api/docs/models/gpt-6-luna)及[4.1 mini](https://developers.openai.com/api/docs/models/gpt-4.1-mini)。只登记明确核对的图像输入与两种端点，不根据名称前缀或/models新增能力；不改变用户默认模型和现有推荐目录。

全局／场景图片策略已进入共同解析器，准确服务／模型／协议声明与目录版本进入冻结指纹；schema6和resources导出4显式保存有界metadata，旧reader安装／回退拒绝已合成验证。新增App主动作已在读取凭据前连接图片预检，草稿与准备页共用选择／预览／移除；共享4×6MiB选择和2×32MiB编码槽，寿命覆盖真实worker收口。Mac实际解码另限制单边32768像素，方向修正只作用于512边长8bit预览，发送原字节不改。Invocation新增Envelope6的最小未保留图片标识，恢复须重选或明确改纯文字，相关reader／安装保护已写入；这些App代码的276项Swift／190项Python定向通过，完整本机、原生与正式资格仍待验证。

# AI原图输入基础层复查

2026-12-03。承接[原图合同](../technical/ai-original-image-input.md)和iSpec任务53。基础代码与定向验证PASS，完整App能力PARTIAL；当前没有原图选择入口、配置声明编辑器或图片恢复执行。开发版本仍为alpha.32，未制作或安装新正式包。

## 当前实现

- `AIRequest.image`固定一张图片及准确user消息下标，不给通用Codable消息添加Data。4MiB原始字节、32MP尺寸和PNG／JPEG实际头部必须一致；PNG还检查完整分块、CRC及IEND。MacAdapters复用这份纯AICore值，额外做ImageIO真实解码；全局actor串行展开图片，单图RGBA上界约128MB，不等于已完成App所有图片驻留预算。
- 用户选择时固定父目录与文件身份，读取用目录fd与不跟随符号链接的文件fd；读前、读后及用户原路径分别复核，拒绝替换、就地变更、目录替换和非普通文件。快照不保留URL，文件名不进入模型正文。
- 官方图像能力目录逐型号核对；未知服务即使返回同名模型也不继承能力。自定义声明准确绑定服务指纹、模型字节及协议。当前只提供核心类型，App设置和冻结解析仍待接入。
- Chat用`image_url`，Responses用`input_image`；无图片时保留文字请求形态。Responses的1MiB文字／工具／opaque history和2MiB普通wire预算保持，图片Base64及总wire另计，图片不塞入history。两种协议都在HTTP创建前拒绝不兼容能力和错误绑定。
- 图片值不实现Codable；能力声明只保存支持依据。当前App尚不生成图片回执，因此没有新增正文保存／恢复旁路。后续须在凭据读取前做App预检，保存最小未保留图片标识并同步reader保护，不能把底层预检说成App零凭据闭环已完成。

## 验证与保留的失败

本机均为基线7213ba9加本轮WIP的开发态验证，非干净提交正式资格。只使用生成的PNG／JPEG、loopback和注入transport，没有真实凭据／个人图片／付费请求。

1. 首次CPU配额排队超时75，编译未启动，iSpec测量`1fbcbed9-a988-472a-8282-763794eb199c`。后续真实改为`swift test --jobs 1 --no-parallel`并声明CPU1，4GiB存储／4GiB内存预算保持；`-num-threads 1`在batch模式被编译器提示忽略，该模式自身不启用多线程。
2. 首轮完整编译后，截断PNG被ImageIO容忍并错误返回快照，测量`992e013f-3849-4ef0-b50e-09599c8805ee`失败。保留失败，补严格PNG完整性／CRC并让读取与请求复用同一模型；测量`365158a8-1f29-4da3-a112-9ed933863969`的141项回归通过。
3. 新取消测试最初错误假设AsyncThrowingStream取消必然抛错，测量`4d26d0a9-2201-4c36-bfea-eaae699cf2df`失败；修正为检查取消状态，并用显式、不可被取消的drain屏障证明recorder仍未完成，释放屏障后才关闭。没有为测试改变生产取消语义。
4. 最终测量`b3a297b5-57db-40f8-bb07-5c892e537d3a`：4项文件搜索Host、14项图片／文件搜索Adapter、124项全部AICore，共142项、20个suite通过。两种协议×PNG/JPEG的真实HTTP校验MIME、原始长度和SHA；大于1MiB的PNG不占用文字history预算。不兼容模型在真实loopback为零POST。预算、损坏、身份替换、旧文字行为、工具用量与取消收口分别覆盖。
5. 测量`79e6db38-c3fe-4cfb-9052-c8a9d4355994`的186项Python流水线回归通过。打印的synthetic ship／package路径均是受控测试fixture，未创建正式tag、发行或App替换。

本地日志和源身份收据位于`.local/acceptance/2026-12-03/ai-image-foundation-summary.json`；iSpec测量均归属当前apply attempt。上述结果不扩展成真实外部服务、原生UI、完整产品或正式发行资格。

提交fbef499后复查补充：自定义能力声明的Equatable也必须按模型UTF-8字节比较，避免视觉等价的不同ID掩盖能力变化，新增同形Unicode回归。该补充的本机测量`c9fa43ac-74f7-404b-bd25-2c43bf6ba221`被共享存储门禁以3拒绝，编译未开始；当时物理约335GB、活跃预留35GiB，不能把此前142项算作补充源的本机资格。补充提交由精确源CI验证，不减少4GiB申报预算或绕过300GB工作目标。

## 下一段完整闭环

先接通全局／场景解析与自定义能力依据、显式选择／缩略预览／移除、草稿revision及全局图片内存池；实际worker收口后才能归还图片驻留额度。未接图片的Agent／命令草稿入口须明确拒绝，不能只发送文字部分。恢复时重新选图或明确改纯文字，并同步配置／回执reader和安装兼容保护。最后做中英明暗原生观察、同源CI、正式打包与真实服务资格。

本轮独立编写基础实现，没有迁入AiBox源码、私有会话或媒体。alpha.31已公证App候选和既有DMG／正常卸载失败证据保留；公开最新仍为alpha.30，本机正式App仍为build28。

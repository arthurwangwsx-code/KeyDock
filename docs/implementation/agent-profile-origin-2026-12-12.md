# Agent配置编辑来源与保存事务候选

2026-12-12，从`553cb0d`串行继续完整目标3、5、7。本增量处理Agent页的保存／删除身份，不替代22页截图、完整功能、原生体验与发行验收。当前仅候选源码与只读评审，未编译，master仍为`c5f46d1`。

## 问题与产品行为

原编辑会话只有AgentDefinition值，保存按ID直接upsert；另一窗口删除或更新配置后，旧草稿可以重新插入或覆盖。原删除确认使用通用Codable摘要，既没有删除重建的代次，也受Set编码顺序影响。版本号直接加一可能溢出。

候选为每个唯一保存ID记录进程内generation与规范摘要。选中保存配置时核对传入快照确实等于当前保存内容，再绑定来源；新稿绑定准确新UUID。保存严格区分新建与编辑，失效编辑不会降级为新建。同ID同version同内容删除重建，以及A→B→A，都产生新的generation；语言、外观、其他Agent、数组顺序及Set枚举顺序不改变目标来源。重复ID或摘要失败没有有效来源。

来源改变时显示状态和说明，保留正文、本次输入及预算原始文字。用户可明确选择“用当前保存版本替换草稿”，或“将草稿复制为新配置”；后者保留字段和预算文字，生成新UUID、version1，不自动保存。删除确认冻结被审阅定义与来源，再次检查后才删除；删除成功也不自动切换到第一个配置覆盖旧稿。普通Picker切换与New仍是显式替换操作，尚未增加未保存稿的二次确认，不能称所有编辑场景均有恢复历史。

已保存历史version为0、负数或Int.max时，仍能查看、按来源审阅删除及显式复制为新配置。正常保存拒绝非法／溢出版本并保稿，不静默修复原ID。编辑摘要复用运行投影的完整字段和集合排序，仅允许编辑身份计算绕过运行引用的版本合法性检查；正常RunDefinitionReference继续验证，旧投影字节没有主动变更，兼容性仍待实际golden测试。

## 事务与边界

普通设置、工作区、API和快捷键提交使用非Published占位，先于writer、OS／凭据回调和配置通知。工作区反馈也在同一owner内发布，嵌套提交直接拒绝且不再发布递归失败通知。API／快捷键保留原有独立补偿；writer返回后核对configurationExportGeneration，期间直接修改内存配置则拒绝外层候选发布，走既有文件／凭据／注册补偿。补偿失败仍明确保留未确认状态。

Session另有非Published转换占位，覆盖保存回填、选择、New和Copy；new来源还绑定新UUID，避免Published willSet仍读到旧稿时被误当新建。保存前冻结draft／editor birth／目标ID；writer或配置通知改变当前草稿时，已提交结果不覆盖后续编辑。

这些是受控提交入口的围栏，configuration仍保留公开可写属性；任意内部代码在Published willSet期间直接重写该属性属于尚未收敛的可信写通道，不能宣称全局配置已成为不可绕过的事务API。后续应串行收敛公开setter及Activity／Clipboard等失效关闭写入。此增量不改变在途Agent冻结定义、模型、工具、预算、审批或RunStore，不将编辑generation写入持久配置、授权、导出或历史。

## 验证与剩余义务

新增AgentProfileOriginTests覆盖删除／更新、两类ABA、唯一ID、Set／Unicode、磁盘bootstrap非法及耗尽版本、写前／写后故障不轮转、预算原文复制修复、writer／ObservableObject通知重入、编辑转换与writer直接内存修改。既有WorkspaceDefinitionSavingTests改用显式New入口；回归源码已写，不代表测试通过。

正常4GiB／2CPU／4GiB内存／checkout独占定向测试因共享空间准入等待超时退出75，编译没有开始。receipt为`run-be505d3fe9644864806187199499c9ac`，iSpec测量`b7a26a5b-98e3-462e-9cf6-01ed974c1106`，绑定attempt `ae7d9b90-7807-4542-98f8-59744a6cf018`。专项空间例外尚无用户答复，未启用，未降低预算或静态阈值。

最后源码包含保存后首次加载保稿修正，测试过滤更正为实际AgentBudgetConfigurationTests，并纳入在途预算／费用、API／快捷键、ApplicationAction和DesktopReview原有回归。最终同预算门禁仍75：receipt `run-e51b3c7534874e3692a62cafec333b58`、测量`468a33cc-87ba-4d4f-a8cf-b0ccfe59a712`，同一attempt。无测试进程启动，不能将过滤清单当作已执行覆盖。

三位Agent只读审查发现并推动修正反馈尾部重入、new转换ABA与同UUID缺少明确重载入口；这属于源码评审，不是编译／原生PASS。新增五条中英String Catalog文案；文档、本地化与规格检查的实际结果在本轮iSpec测量中记录。

实际静态检查通过：197篇Markdown／14参考／69要求／241场景／304任务，1222中英文key／2个bundle，strict iSpec与git diff检查。测量分别为`e5bad840-c78b-4a43-8030-7d62e106fa53`、`ef78e07e-bf7b-4910-9c33-c097183fa308`、`5d004d88-1db2-4b35-8b78-80c69ab67794`、`35151f00-323b-4041-88be-b77fb6b02d3c`，均绑定上述attempt；这些检查不包含Swift语法／类型／运行验证。

仍须实际运行定向及完整回归、旧fingerprint golden、并发在途冻结与所有补偿故障，再构建准确源Preview，对Configure／Run、保存失败、失效来源、Copy／替换、删除取消、长中文、最小尺寸及键盘／VoiceOver截图验证。没有新截图、真实服务、签名公证、安装或master晋升；全八项目标保持开放。

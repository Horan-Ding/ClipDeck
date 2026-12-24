# 小贴商店发行准备（2026-11-09）

本轮用户授权核对后台、完善资料和截图、校验及上传正式包、执行 Sandbox 验证。最终提交 App Review 和开售仍保留用户决定。本轮没有接受新协议、修改银行税务、申请新证书或上传真实剪贴板历史。

## 当前结论

- **1.0.0 / build 30** 已通过 Apple 服务端 Validate、上传、处理并选入版本草稿。
- 两个内购已在 **20:19（北京时间）** 加入同一个 macOS 审核草稿，状态为“可供审核”。这只是收集审核条目的草稿，**没有发送 App Review，也没有启用销售**。
- App 版本尚未加入该审核草稿；本次点击“添加以供审核”后，Apple 明确列出的阻塞为“你必须至少上传一张截屏”。这份预检结果不替代真实交易验收或最终审核。
- 商店截图尚未生成可接受的成品，真实 Sandbox 购买和恢复等交易仍未验收。
- 用户已离开办公室，当前无法访问 ding/libin，**所有远端连接探针已停止**。不在当前 Mac 运行 App、测试或界面演示。待办公室访问恢复后继续。

## 已完成的后台资料

- 官方后台实时确认：付费协议有效、银行账户可用、税表使用中；没有修改或复制银行、地址、税表资料。
- build 30 于 **15:56:24（北京时间）** 上传成功，之后处理完成并选入 1.0.0 草稿。归档未改业务代码；验证日志显示 `VERIFY SUCCEEDED with no errors` 和 `EXPORT SUCCEEDED`。
- 根据实际源码仅使用 Apple 系统加密与 CryptoKit SHA256 摘要的情况完成出口合规问卷，缺少证明的提示已清除。
- 支持、营销、隐私网址及审核说明已保存。审核联系电话由用户提供，只填写在 Apple 表单，不保存在源码、发布 JSON 或本记录中。版本采用手动发布。
- 隐私标签在用户当场确认准确性和法律声明后，已发布“未收集数据”。副标题、效率类别和内容版权声明已保存；年龄分级为 4+，地区例外按 Apple 显示，不属于儿童专用类别。
- App 下载价格已实际核对为中国大陆 ¥0，试用 ¥0、永久解锁 ¥68。App 与两项内购的供应草稿均为中国大陆，未来新增地区不会自动开放；首发范围仍待最终发布确认。
- 两个内购审核图均成功上传并保存，浏览器实际图片尺寸为 2560×1600，PNG 无 alpha。来源为 libin 上 Apple 本地 StoreKit 原生购买页验收，**不代表真实 Sandbox 交易通过**。初次 1020×1080 编码因尺寸被拒绝，未作为最终素材。
- 中国大陆 Sandbox 测试员已由用户创建，并在后台确认存在。报告只记录存在与地区，不保存账号或密码。

## 草稿关联与证据

| 项目 | 当前状态 |
| --- | --- |
| `dev.clipdeck.local.trial14`（6831529970） | 已加入 macOS 审核草稿，可供审核 |
| `dev.clipdeck.local.lifetime`（6831532526） | 已加入同一审核草稿，可供审核 |
| App 1.0.0 / 30 | 版本草稿已选 build；缺商店截图，尚未加入审核草稿 |
| 最终 Submit for Review / 销售 | 均未执行 |

Apple 当前使用统一草稿提交流程：“添加以供审核”收集 App 与内购条目，最终发送审核是独立步骤。官方依据：
https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase

本地证据位于 `build/store-release-20261109/reports/`：

- `submission-draft-created.png`：私密窗口中两项内购、macOS 平台及待添加 App 版本提示。
- `version-screenshot-required.png`：版本添加预检的缺截图提示。
- `privacy-published.png`：隐私答复发布状态。
- `version-public-urls-saved.png`：网址保存状态。

普通 Chrome 标签曾返回 `ITC.signin.error.invalidLogin.require2sv`。用户后来在新开的无痕窗口完成登录，已成功继续后台操作；它不再是本轮最新阻塞。没有改动系统代理、浏览器安全设置或提取登录凭证。

## 商店截图：最新实现尚待验证

- `scripts/StoreMarketingCapture.swift` 与 `capture-store-marketing.sh` 使用生产 `ShelfView`、`ShelfMaterial`、`PrivacySettingsView` 和自有内存演示资料生成四张 2560×1600 素材。不调用 `AppController.start()`，不监听真实剪贴板、不注册快捷键、不连接 CloudKit。
- 购买状态仅用于画面的合成 fixture，显示“已解锁”；购买/恢复实现直接拒绝。它不能作为真实购买证据。报告区分合成内容、合成权益与真实交易。
- 旧 `cacheDisplay` 路径在锁屏时得到全零图；**ding 解锁后仍得到全零图**。因此不能把失败只归因于锁屏，先前的单一归因已纠正。失败图均拒收，未上传 Apple；最终商店截图目录仍无成品。
- 最新方案在 macOS 14.4+ 使用 `SCShareableContent.currentProcess` 与 `SCScreenshotManager.captureImage`，严格只匹配本进程窗口，不枚举或捕获桌面/其他进程；低版本保留自身视图缓存路径。SDK 允许获取本进程内容，无需全局屏幕录制授权。
- 新方案的编译连接中断，**未确认最新修订构建成功或完成运行验证**。ding 既有程序仍是旧的失败版本；恢复连接后须核对源文件标记/哈希，不可复用旧二进制冒称通过。
- 最终 PNG 用 RGB 编码去除 alpha；源诊断图移至成品目录外。像素范围门槛只负责拒绝全空图，仍须逐张视觉检查原生面板、文字和素材。只上传 `capture-report.json` 中列出的四张最终图。

## 真实 Sandbox：商品发现通过，交易未开始

- ding 独立商品发现助手从真实 Apple 服务找到 trial14 与 lifetime，无本地 `.storekit` fixture。其当时 storefront 为 USA，价格为 US$0.00 / US$9.99；这不证明中国区交易通过，¥0/¥68 已另在后台核对。
- 发现助手未购买、恢复、读取交易历史、访问剪贴板或 iCloud，已退出；没有替换或停止正常小贴。
- `scripts/CommerceSandboxAcceptance.swift` 与 `build-commerce-sandbox-acceptance.sh` 使用实际 `CommerceView` 和 `AppleCommerceClient`，不初始化 AppController/ClipStore，不接剪贴板或 CloudKit。
- 最新修订已在 libin 编译，**尚待本机签名并重新部署 ding**；旧的已签名程序在 ding 从未启动。签名私钥始终留当前 Mac。
- 验收工具须先验证签名 AppTransaction 属于 Sandbox、bundle ID 匹配、storefront 为 CHN、实际商品价格为 0/68，才允许交易。缺少凭证时由用户明确点击刷新，不自动购买。
- 每轮验证重置旧状态，交易期间禁止重复验证。私有日志仅保留两项自有 SKU 的安全状态与必要日期，不记录账号、密码、交易 ID、原始 JWS 或支付资料。恢复接口返回不代表权益正确，仍须比对原试用日期与前后权益。

## 网络与恢复后的步骤

- ding 此前已验证解锁；之后两台 SSH 在认证前关闭，表现为未收到服务端 banner，不能据此认定密钥、签名或 App 有问题。用户确认离开办公室后，已停止所有继续探测。
- 恢复办公室网络后，先确认连接与测试机资源。ding 的 Xcode 许可待用户接受，不能直接调用其编译器；在 libin 编译、ding 运行，当前 Mac 只编辑、接收制品、签名和静态检查。
- 重新构建并核对最新截图导出器，在远端运行并取回四张成品；检查完整画面、尺寸、无 alpha、无真实资料后上传商店。
- 取回最新交易验收助手，本机签名后部署 ding，以已存在的中国区 Sandbox 账号验收免费试用、¥68 买断、取消、待批准、退款、恢复和跨设备权益。不重建测试账号，不在当前 Mac 测试。
- 将 App 版本加入现有两项内购所在草稿，复核完整材料和首发地区，再请用户决定最终 App Review 提交。

支持/隐私/营销网址分别为 `https://hk.jisuibenxin.com/xiaotie/support/`、`https://hk.jisuibenxin.com/xiaotie/private/` 和 `https://hk.jisuibenxin.com/xiaotie/`。主域名就绪后计划随新版改用 `jisuibenxin.com`，保留旧链接访问。

结构化进度：`build/store-release-20261109/release-state.json`；发布清单：`release/app-store/submission-checklist.txt`。Xcode distribution 原始日志可能包含账号会话信息，只留本机，不上传 OSS、GitHub 或公开材料。

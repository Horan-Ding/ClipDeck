# 小贴续测（2026-11-10）

用户回到公司并要求继续测试。ding / libin 的 SSH 已恢复、资源负载低，ding console session 已登录。所有编译和界面运行仍只在远端，本机只接收、签名和静态检查。

## 当前结论

- 用户明确授权“提交正式审核吧”后，App1.0.0/build30与两项内购已正式提交。Apple确认“已提交3个项目”，当前正在等待审核；手动发布、未开售，内部31未送审。
- 中国大陆真实商品发现通过：CHN、试用 ¥0、永久解锁 ¥68。无购买或恢复，不代表真实交易验收通过。
- 历史侧载助手的shared/refresh失败仍保留；已安装TestFlight31在用户从App Store设置的Sandbox入口登录后，最新refresh已完整验证Sandbox、CHN和0/68价格，gate=true，凭证与地区阻塞均已解决。
- 测试容器临时写0时，正常域偏好查询也变化，检测到共享偏好。已立即回滚，随后只读确认两域记录/云同意均恢复1，正常进程未变；隔离未成功，记录并未关闭。
- 用户已完成四步实际交易；两份安全日志独立核对支持本机核心场景通过，最终已永久解锁，恢复保留原试用日期。额外一次unknown买断失败后未误增永久权益，随后取消与重试成功，不能省略这段失败。
- 31冷启动永久权益与清理已完成；真实跨设备、真实退款/待批准仍未通过，`allReleaseAcceptancePassed=false`。正式30已提交、正在等待审核，仍未开售。
- 31验收进程已停止；原有`~/Applications/小贴.app`0.7.0/build19经签名与备份二进制一致性核对后重新打开，实测PID71724。旧文件未变，没有从备份覆盖；程序和TestFlight仍安装，无卸载、数据删除或偏好再次修改。

## 正式提交成功（本轮用户授权）

用户明确指令“提交正式审核吧”，覆盖此前仅准备草稿的保留边界；没有授权开售或接受新的法律协议。父任务实时核对正式App1.0.0/build30、trial14（6831529970）、永久解锁（6831532526）共3项，并确认手动发布选项后点击最终提交。Apple显示“已提交3个项目”，背景正式状态“正在等待审核”；31仍是内部验收构建，未送审。

Submission ID：`46ed596e-33f4-4588-ad03-fbcf3115a848`。详情：[App Store Connect审核提交](https://appstoreconnect.apple.com/apps/6831480984/distribution/reviewsubmissions/details/46ed596e-33f4-4588-ad03-fbcf3115a848)。

成功观察时间为2026-11-10 08:35:28 UTC / 上海16:35:28，记作observed/submittedApprox；这不是Apple精确服务器提交秒。Apple页面提示审核可能需要48小时，完成后邮件通知。

证据`build/store-release-20261110/reports/app-review-submitted.png`已由父任务看图核验，结果页已标记为deliverable保留；结构化回执为`build/store-release-20261110/reports/app-review-submission-result.json`。`appReviewSubmitted=true`、`currentStatus=正在等待审核`、`releaseMode=manual`、`salesEnabled=false`。

本机核心交易、冷启动、清理通过仍成立；额外unknown买断失败后重试的记录保留。跨设备、真实退款、真实待批准未实测，`allReleaseAcceptancePassed=false`不因提交成功而改变。早先并发审批技术故障与浏览器kernel超时已通过内置浏览器、用户登录及原流程重试解决，不再作为当前阻塞。不保存审核电话或登录凭证。

## 商店图与正式审核提交

四张 2560×1600 无 alpha PNG 已在 ding 独立程序生成、取回，并由父任务和独立复核者逐张检查。内容是生产视图与自有合成演示资料，不连接剪贴板或 CloudKit。源码、二进制与图片哈希见[截图验收记录](store-marketing-capture-2026-11-10.md)。

成品目录：`build/store-release-20261110/marketing/capture-sck-20261110-attempt-1/`。已上传 Apple 并保存，原缺截图的版本预检阻塞已清除。App与`dev.clipdeck.local.trial14`、`dev.clipdeck.local.lifetime`曾同处三项草稿，本轮已按用户明确授权点击最终“提交以供审核”。Apple实际确认已提交3个项目，当前为“正在等待审核”。

证据：

- `build/store-release-20261110/reports/store-screenshots-uploaded.png`
- `build/store-release-20261110/reports/review-draft-three-items.png`

## TestFlight 内部测试

“小贴内部验收”组标识为`99dc58de-327e-4754-ac45-1692089ca84d`。自动分发关闭，仅添加已有账户持有人/管理员本人。当前组实际有30+31、1名测试员、2个构建；31加入组后状态“正在测试”。用户现已接受邀请并安装31，不保存账户标识或登录信息。

`build/store-release-20261110/reports/testflight-internal-ready.png`、商店图上传证据和三项审核草稿证据均已由父任务视觉核验有效。

31的Apple build标识为`244623dd-4cc5-4817-a694-235f95fd15a1`。后台先显示“内部”/“准备测试”，加入内部组后为“正在测试”，证据`build/store-release-20261110/reports/testflight-31-ready.png`已由父任务看图确认。ding的TestFlight客户端实测4.4.0；现在31安装及来源已由父任务实际核验。

组中的30仍在，不能写成组内仅有31，也不能直接启动30验收。移除30的AX点击没有效果；随后坐标点击被自动安全审查拒绝，理由是无法验证坐标、可能误移其他构建关联。父任务已停止移除，没有绕过拒绝。安全替代为用户只安装1.0.0(31)，我们在安装后核对实际版本再继续验收。

新的31只包含购买验收页，不初始化AppController/ClipStore，不录制真实剪贴板或连接CloudKit。已在libin完成目标macOS14的arm64/x86_64编译，制品取回SHA验证、47项完整源码清单和实际lipo双架构检查均通过。本机只静态组装独立归档，复用30非代码资源，正式30归档保持只读。

31已使用Apple Distribution身份在本机签名，签名后entitlements精确为sandbox、network client、team identifier、application identifier四项，无CloudKit。未签名二进制SHA256为`07542fee912162d71c822e2bae7dd5857aa3e7e2132b9eaa1ed640387801dcf3`；已签名二进制为`a802a92a92cc0f0eae932219e4d1e7bdbddcc83a48354eac64e6d8d39f2061ab`。来源和最小权限记录在`build/store-release-20261110/internal-commerce-31/archive-provenance.json`。

Apple校验结果见`build/store-release-20261110/internal-commerce-31/apple-validation-result.json`：exitCode 0、serverVerifySucceeded=true、exportSucceeded=true；ContentDelivery.log明确为`VERIFY SUCCEEDED with no errors`，Xcode为`EXPORT SUCCEEDED`。这证明上传前校验成功，不证明上传、处理或真实交易已完成。

Validate/Upload两个ExportOptions都配置`testFlightInternalTestingOnly=true`；父任务已核对Apple官方Help，该内部专用开关使构建不能用于外部TestFlight或App Store分发。上传session97201已成功结束，`build/store-release-20261110/internal-commerce-31/apple-upload-result.json`记录exitCode=0、exportSucceeded=true、appleUploadAcknowledged=true、appleProcessingStarted=true。随后后台“内部”/“准备测试”及入组后的“正在测试”证明31已处理并供内部测试。全部CLI任务已完成，无后台上传；正式送审版本为30；内部31不在正式送审项目中。

上传CLI退出码0，日志同时确认`UPLOAD SUCCEEDED`、`Upload succeeded`、`Uploaded package is processing`。31的uploaded/processingCompleted/downloadedViaTestFlight均为true，真实交易通过标记仍为false；安装、Sandbox下载凭证通过都不能代替完整门禁及交易验收。

## TestFlight31运行：完整Sandbox门禁已通过

父任务已核对`/Applications/小贴.app`的CFBundleVersion为31、`XiaotieInternalCommerceAcceptance=true`、codesign strict通过，TestFlight `_MASReceipt`文件存在；未读取receipt原文。旧`~/Applications/小贴.app`代码仍为build19。

31首次运行PID67959；随后按精确路径以`--verify-on-launch`重启为PID68119。该阶段shared已成功，日志明确`appEnvironment=sandbox`，但曾在storefront被blocked，当时countryCode未记录，不能推断USA。这个早期阻塞现已由后续完整验证取代。

在早期阻塞阶段，另进程Development只读发现曾返回CHN、¥0/¥68；该结果不能代替31本进程证明。31当时的单次重检仍blocked，历史记录为`2026-11-10T06:49:08Z`、operation前缀`0C0226EB`，不再是当前状态。

用户随后确认已在ding App Store→设置的Sandbox入口登录并重新验证。父任务读到31的`refresh-sandbox-receipt`、operation前缀`A1745B9B`、end=verified：`appEnvironment=sandbox`、`storefront=CHN`、`trialPriceCNY=0`、`lifetimePriceCNY=68`、`sandboxGateOpen=true`。最新`recordedAt=2026-11-10T06:52:43Z`，状态为“已验证Sandbox·中国大陆·试用免费/永久解锁¥68”。不再卡app-receipt或storefront，也没有修改普通Apple账户国家或iCloud。

开始交易前的06:52:43Z状态为`commerceStatus=尚未开始试用`、`receipts=[]`、`allowsPaidFeatures=false`。此快照已由后续实际交易取代；当前四步核心场景通过情况如下。

交易阶段曾只观察到31 PID68724，旧正常PID85323已不在；最终清理后正常版以新PID71724重开。旧`~/Applications/小贴.app`仍build19，文件未被替换，未直接操作正常历史数据。

## 本机核心四场景通过，额外失败完整保留

独立复核文件：

- `build/store-release-20261110/sandbox-acceptance-31/primary-acceptance-summary.json`
- `build/store-release-20261110/sandbox-acceptance-31/after-four-steps-actions.jsonl`

动作日志与摘要一致，所有相关凭证均为StoreKit验证通过的Sandbox凭证，未撤销。它们支持以下本机核心验收，不能替代跨设备或其他真实场景：

| 动作结束时间（UTC） | 结果及权益证据 |
| --- | --- |
| 06:58:49.506 | 试用verified，仅有trial14；原始购买日期06:58:40.000Z，界面试用剩余14天 |
| 06:59:21.830 | 额外买断尝试failed，typed case为StoreKitError.unknown、NSError code2；仍只有原trial，没有lifetime凭证 |
| 06:59:29.911 | 买断cancelled，仍只有原trial，没有新增永久权益 |
| 06:59:42.001 | 再次买断verified，首次出现lifetime凭证，原始购买日期06:59:38.000Z；随后界面已永久解锁 |
| 06:59:57.493 | restore completed，两张凭证均sandbox verified；trial原始购买日期仍06:58:40.000Z，lifetime仍06:59:38.000Z |

失败与取消期间，合法试用仍在，所以不能说“所有付费功能都未解锁”；证据支持的是**没有误新增永久买断权益**。后续重试才得到已验证lifetime。恢复不仅接口返回completed，摘要还确认最终“已永久解锁”、`allowsPaidFeatures=true`、两张已验证Sandbox凭证及原试用日期未变。

核心四场景可标通过，`realSandboxPurchaseRestorePassed=true`仅限ding上内部31本机购买/恢复。独立冷启动也已通过；`crossDeviceVerified=false`、真实退款=false、真实待批准=false，`allReleaseAcceptancePassed=false`，不能把本机冷启动当成跨设备恢复。

## 冷启动与清理已完成

首次重启请求曾因审批服务user concurrency limit / stream disconnected技术失败而未执行，非unsafe决定。父任务随后按原审批路径重试，获准且执行成功；该技术故障已解决，没有绕过审批。

`build/store-release-20261110/sandbox-acceptance-31/cold-start-summary.json`确认`2026-11-10T07:20:04Z`冷启动仍为Sandbox/CHN、已永久解锁、2张已验证Sandbox凭证，原trial与lifetime购买日期和四步后相同。purchaseEndCount仍为4（含unknown失败及取消），restoreEndCount仍为1，未新增交易。`coldStartVerified=true`。

随后核对原`~/Applications/小贴.app`为0.7.0/build19、codesign strict有效，二进制与ding私有`private/normal-app-0.7.0.app`的备份cmp一致。仅停止`/Applications`的31验收进程，再重开已有旧版，实测新PID71724。CLI的“original code restored to use”指重新使用原有旧程序，**不是从备份覆盖恢复文件**。

31程序和TestFlight仍安装，验收进程已停止；没有卸载、数据删除或偏好再次修改。`cleanupComplete=true`。相关汇总为`build/store-release-20261110/sandbox-acceptance-31/cleanup-summary.json`，核心摘要也已合并冷启动/清理通过及全部发布验收仍false的界限。

## 侧载助手：shared 与 refresh 已失败

最新 `CommerceSandboxAcceptance.swift` 源码 SHA256 为 `3329916cb2d009b7cc8c075deb8c4737845c1a962f0ac67058706e1c79062150`，libin 未签名二进制为 `74beae2862a15835e8048463d433bace45a559d65ba0fa2742f2cbda845de7ae`。已在本机用已有开发身份签名，签名后二进制为 `30eb34acdf570cf1e7706002c248fd8b170fc6f0f06261f1a29ffa973a5a8036`；私钥未传出。

助手位于 ding 的隔离目录 `~/codex-workspaces/xiaotie-commerce-sandbox-20261110/`。使用 `open -n -a` 精确路径、`--verify-on-launch` 启动，PID 58001；参数只运行一次原有 `verify(refreshCredentials: false)`，不自动刷新或购买。shared 在约 0.8 秒内于 `app-receipt` 阶段失败，Swift case 明确为 `StoreKitError.unknown`，NSError 为 `StoreKit.StoreKitError / 2`。没有根据数值 2 映射旧 SKError，也未把 unknown 等同网络错误。

此前用户主动点击“登录/刷新沙盒凭证”，确认 Apple 登录框出现且认证已完成；刷新仍在 `app-receipt` 阶段返回 `StoreKit.StoreKitError / 2`，未取得 AppTransaction。该次旧日志没有 typed case，不能把后来 shared 的 unknown 追溯写到 refresh。当前不再处于“用户正在刷新”或“尚未观察到刷新日志”的阶段。

侧载助手从未打开交易门禁，无购买、恢复或支付尝试，PID58001已停止。安全日志只保留case标签、白名单系统域/code，不保存描述、原始userInfo、账号密码、交易ID、原始JWS或支付资料。旧正常PID85323曾在安装31后退出；最终已停止31并重开原正常版为PID71724，85323不再作为当前PID。

## 容器隔离失败与已验证回滚

正常 App 实测 Info 为 **0.7.0 / dev.clipdeck.local**，codesign 的 sandbox 为 false，PID 85323。`~/Library/Preferences/dev.clipdeck.local.plist` 没有文件；不能因此推断正常偏好域没有有效设置。

父任务先只读核对测试容器，再把原值快照仅保存在 ding 私有目录 `private/consent-before-test.txt`，没有下载其内容。初始值如下：

| 项目 | 观察 |
| --- | --- |
| `privacy.acceptedVersion` | 1 |
| `cloudSync.consentVersion` | 1 |
| `cloudSync.consentScope.v1` | 缺失；按现有 Production 逻辑，不构成匹配的 Production 云同意 |
| 容器内 `Data/Library/Application Support/ClipDeck/Clips.sqlite` | 不存在；交易助手未初始化 ClipStore |

随后尝试将容器两个版本键临时写为0，同时比较 `defaults read dev.clipdeck.local` 的正常域查询，发现正常域查询结果也随之变化。父任务立即将两个值恢复为原值1并停止该隔离路径；该检查以退出码6中止，没有继续安装或启动 build 30。

回滚后再次只读确认：

| 有效偏好域 | `privacy.acceptedVersion` | `cloudSync.consentVersion` |
| --- | --- | --- |
| 测试容器 | 1 | 1 |
| 正常域查询 | 1 | 1 |

临时设置回滚时（TestFlight安装前）正常PID85323未变。结论是**检测到共享偏好、已完整回滚并复核恢复值；隔离失败**，不是“隔离成功”“记录已关闭”或“正常域未受临时写入影响”。未修改正常资料库，也没有上传旧历史。正常0.7.0代码备份不含历史资料；该旧文件始终build19未替换，最终与备份cmp核对一致后重新打开为PID71724。

build 30 配置为 `iCloud.dev.clipdeck.local`、`CloudKitEnvironment=Production`。正常非沙盒库位于 `~/Library/Application Support/ClipDeck/`，沙盒库位于应用容器内的 Application Support。Production 选项关闭旧引擎自动迁移，但路径不同不代表偏好已经隔离。

ClipStore 初始化时依据云同意状态启动同步，独立于记录授权和购买状态。`paused` 只是启动默认 false 的内存变量；商店版不接受 `--demo` 作为隔离方式。购买不会自动同意记录或启用云同步，但旧记录同意若已经生效，解锁后可能开始记录。因此不再直接启动30验收，改用不初始化这些组件的仅交易页31。

build 30 使用生产购买流程，没有独立助手的 AppTransaction/CHN/0/68 前置门禁。生产适配器验证交易签名、SKU、bundle 和类型，允许 production 或 sandbox；TestFlight 的环境需以实际安装来源与 Apple 确认界面核对，不能宣称助手门禁自动存在于 build 30。

## 后续

1. 真实跨设备权益、真实退款和真实待批准继续独立验收；本机核心四场景及冷启动通过不代表这些场景已覆盖。
2. 等待Apple审核及邮件结果，需要时响应审核问题；获批后仍手动发布，开售需用户另行授权。
31仅内部验收，不用于商店分发；正式审核已提交30，不能把已提交误写成已获批或开售。

## Apple 官方流程依据

- [AppTransaction.shared](https://developer.apple.com/documentation/storekit/apptransaction/shared)：凭证不可用或未向 App Store 认证时可能抛错，官方指向 refresh()。
- [AppTransaction.refresh()](https://developer.apple.com/documentation/storekit/apptransaction/refresh%28%29)：只应由用户明确操作触发认证。本轮已完成认证，但刷新仍失败。
- [Sandbox 测试](https://developer.apple.com/documentation/storekit/testing-in-app-purchases-with-sandbox)：TestFlight 安装的 App 使用 sandbox。当前文档只对 macOS 11.1 及以下明确要求首次 Finder 启动；本轮 ding 26.1 已做 open 启动对照仍失败，不能把直接执行二进制定为根因。
- [Bundle.appStoreReceiptURL](https://developer.apple.com/documentation/foundation/bundle/appstorereceipturl)：Mac TestFlight 的传统 receipt 始终存在，不等于保证 AppTransaction.shared 成功。实际下载仅减少侧载下载凭证这一变量；不复制 receipt 回侧载助手、不降低门禁，unknown 具体根因仍未确定。

## TestFlight 客户端未显示 App 的续查

历史阶段用户曾反馈TestFlight里未显示小贴或31，当时后台仍为“已邀请”。此邀请阻塞已解决；31完整门禁、本机核心场景、冷启动和清理现均通过。剩余界限是真实跨设备/退款/待批准未覆盖，正式审核已提交，销售仍未执行。

接受邀请使用已有普通开发者/TestFlight账号，购买控制使用专用Sandbox测试员；两者不是同一种用途。没有创建第二个测试员或更改iCloud账户。

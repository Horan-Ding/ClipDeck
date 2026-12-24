# 小贴 iPhone 中英文键盘交付与验收

日期：2026-11-11。版本 **0.2.0 / build 3**。主 App 显示“小贴输入法演示”，归档中的产物名称仍为 `小贴填充演示.app`。

**当前结论：实现和远端离线验证已完成；新版开发签名、手机安装和人工验收尚未闭环。** 以下待验项不能因为编译成功、先前 AutoFill 成功或固定快捷指令成功而标记通过。本文只记录本次 iPhone 工程，未修改正在审核的 Mac App、商店元数据或内购配置。

## 本次交付内容

| 组成 | 行为 |
| --- | --- |
| 主 App `dev.xiaotie.autofilldemo` | 记录新增/编辑/移除、试打框、启用说明、本机清理及显式开启 iCloud 只读下载 |
| AutoFill `dev.xiaotie.autofilldemo.provider` | 从手机资料库选普通文字，由系统填回宿主输入框；不提供密码、passkey、OTP |
| 键盘 `dev.xiaotie.autofilldemo.keyboard` | 离线中文全拼、词句候选、中英文切换、英文 QWERTY、大小写、数字符号、长按删除，以及点卡直接输入 |
| App Intent `GetRecentClipsIntent` | “获取最近小贴”，参数“最多条数”默认 30；不打开 App，返回手机当前资料库中的文字数组 |
| 动态快捷指令 | “获取最近小贴 → 从列表中选择 → 复制到剪贴板”，每次运行重新读取；当前系统弹窗不会实时插入新记录 |

中文采用 `libgooglepinyin 0.1.2`，随附词典约 65,105 条。一次组词窗口上限为 39 个字符，UI 到达上限时先上屏已有内容，再接收后续按键。该处理已进入最终归档，其实际按键行为仍待真机确认。英文已实现字母、大小写、数字和符号输入；没有把完整英文自动纠错或滑行输入计入本轮交付。

主 App 和扩展通过 `group.dev.xiaotie.autofilldemo` 共享原子 JSON。中英文打字不需要“完全访问”；共享卡片读取需要系统允许该键盘完全访问。未允许时卡片页明确显示固定演示数据。键盘不上传按键或宿主输入内容，iCloud 下载只由主 App 执行。

## 已完成的工程与离线验证

| 检查 | 证据与结果 |
| --- | --- |
| 最终 iPhoneOS 归档 | libin 完成，版本 0.2.0 / 3；`build/ios-keyboard-20261111/unsigned/archive.log` |
| 取回制品身份 | `build-provenance.json` 记录 `sourceManifestVerified=true`、91 项源码/资源逐项匹配 |
| 拼音引擎普通验证 | `Keyboard/Engine/validation-result.json` 的 12 类用例通过 |
| 拼音引擎 ASan 验证 | `validation-asan-result.json` 同 12 类用例通过，含 512 次确定性随机输入及候选选择 |
| 文字库及协议兼容 | `library-verification/result.json` 的 15 项离线检查通过，最终 iPhoneOS SDK 类型检查 exit 0 |
| Apple 后台能力配置 | 用户当场确认后，App Group、键盘标识、主 App CloudKit 绑定已在后台保存；本机开发描述文件更新及签名核验仍在进行 |

引擎验证涵盖 `nihao`、`zhongguo`、`zhongwen`、`shurufa`、`woaizhongguo`、`jintiantianqihenhao`，以及部分选择后续写、删除重输、原文提交、长度/索引边界、随机按键与候选选择、资源缺失回退。它们是远端固定输入的可执行验证，不是 iPhone 键盘触摸验收。

引擎上游长输入边界问题已通过本地补丁修正，补丁和修改声明随源代码及 NOTICE 保存。未用“所有输入都安全”替代实际测试范围；真实扩展的内存、启动速度、布局和按键体验仍需手机检查。

文字库验证实际编译了 Mac 的 `Sources/ClipDeck/CloudSyncRecord.swift`，使用原始 `SyncDocument` 和 `SyncRecordCodec.make` 生成合成 CKRecord/CKAsset，再由手机解码器读取。另覆盖坏 checksum、未知格式失败后原本地文件及 token 保持不变、显式清空后不重新 seed、空云增量不误删，以及稳定 ID 编辑替换。整个服务验证只用固定文字和专用临时目录，没有连接真实 iCloud、读取剪贴板或用户资料库。

所有编译和测试在 libin 执行。本机只处理编辑、接收、静态核验、开发签名及经用户指定的实体 iPhone 部署；签名私钥未传往远端。

## 许可及资源来源

已核对实际资源文件存在，最终归档的键盘扩展也包含 `Pinyin/`：

- `MobileAutoFillDemo/Keyboard/Resources/Pinyin/dict_pinyin.dat`
- `LICENSE.libgooglepinyin.txt`
- `NOTICE.libgooglepinyin.txt`
- `COPYRIGHT.libgooglepinyin.txt`

源码与词库取自 Debian 官方 `libgooglepinyin_0.1.2.orig.tar.bz2` 分发。下载 SHA256 与 Debian `.dsc` 的 `Checksums-Sha256` 一致，但 Debian 归档签名本身未在本地验证。引擎与所用原始词典依据随附版权声明采用 Apache-2.0；完整来源、授权依据、构建资源哈希及本地补丁见 `MobileAutoFillDemo/Keyboard/Engine/dependency-provenance.json` 与 `Keyboard/Vendor/libgooglepinyin-ios/build-provenance.json`。没有随包带入 Rime 或 GPL/LGPL 词库。

## 数据与同步范围

当前 iCloud 实现是 **主 App 前台或手动刷新、只读 Development 下载**，来源为 `iCloud.dev.clipdeck.local` 私人数据库的 `XiaotieSync-v2` 区域。用户显式启用后才执行下载，键盘和 Intent 读取手机缓存；没有后台即时同步承诺。Mac 与手机必须处于同一账户、同一 CloudKit 环境，Development 不能读取 Production 的记录。

手机本地文字不会上传，下载过程不创建云端区域或订阅、不修改或删除云端记录。编辑下载卡片会另存手机本地卡片；移除只删除本机副本，后续云端更新或完整下载可能再次出现。“清空全部”会暂停下载；Mac/iCloud 原记录保持原状。图片、手机全局后台剪贴板记录和双向同步不属于本版。

共享 JSON 使用原子写入和 iOS 完整文件保护，最多 200 条文字、每条 65,536 个字符。拼音用户词典仅保存在键盘自己的私有目录，不通过 App Group 或 CloudKit 共享。主 App 试打内容仅留在当前页面，不自动保存到文字库。

## 待完成的真机验收

先安装正确的 0.2.0 / 3，确认主 App 版本，再逐项操作。使用新建空白笔记、专用测试文字和未发送草稿。**微信测试只点卡片或候选，不按回车；宿主可能把回车解释为发送。**

| 项目 | 操作与预期 | 0.2.0 真机状态 |
| --- | --- | --- |
| 开发签名与三包权限 | 验证 host/provider/keyboard 签名、profile、App Group、主 App Development CloudKit 权限 | 待签名核验 |
| 安装及启动 | 在指定 iPhone 安装 0.2.0 / 3，主 App 三个页签可打开 | 待安装 |
| 键盘启用 | 设置 → 通用 → 键盘 → 键盘 → 添加新键盘，添加小贴；长按地球键切换 | 待验收 |
| 无完全访问的离线打字 | 中文全拼有候选、英文可输入；共享卡片状态说明准确 | 待验收 |
| 中文候选与续写 | `nihao`、`zhongguo`、长句、先选一部分再续选；没有重复或漏字 | 待验收 |
| 组词窗口边界 | 专用试打框连续超过 39 个字符，先前内容上屏，后续按键继续生效 | 待验收 |
| 英文与基础键 | Shift、双击锁定、数字/符号页、空格、删除/长按删除、切回其他键盘 | 待验收 |
| 本 App 卡片直插 | 点卡直接进入试打框，保持多行和 Emoji；有未提交拼音时不丢输入 | 待验收 |
| 共享动态卡片 | 主 App 新增/编辑专用文字，允许共享后返回键盘刷新；无需重装可见变更 | 待验收 |
| 动态快捷指令 | 导入新版“小贴最近记录”，读到新增文字；取消不覆盖剪贴板，选完仍在宿主 | 待验收 |
| 备忘录宿主 | 中文、英文、卡片及换行符合预期，键盘不异常退出 | 待验收 |
| Safari 普通文本框 | 字母、候选和卡片能在普通网页输入框工作 | 待验收 |
| 微信未发送草稿 | 仅点卡/候选验证直接输入与多行；不按回车、不发送 | 待验收 |
| Development 下载 | 启用只读下载，用 Mac 的专用新文字确认主 App 刷新后到手机，再供键盘/Intent读取 | 待验收 |
| 本地清理 | 在专用演示记录上验证移除/清空及暂停下载，明确不把手机移除当云端删除 | 待验收 |
| 新版 AutoFill 回归 | 从原系统入口选动态卡片，回填原输入框，非文字请求仍拒绝 | 待验收 |

回车只在专用演示输入框或空白备忘录中测试。宿主的键盘类型、提交方式和系统限制需要分别判断；密码字段使用系统键盘不作为普通文本输入失败。

## 既有结果的保留边界

- **0.1.0 / 1，2026-11-10 AutoFill**：用户在 iOS 27.2 真机确认 Demo 自身、备忘录 XT-02 多行、Safari XT-03、微信草稿 XT-01 可填入。实际入口为“自动填充 → 密码 → 小贴”。详见 `ios-autofill-demo-2026-11-10.md`。
- **0.1.1 / 2，2026-11-11 固定快捷指令 A**：三击背面，在备忘录 XT-S01、微信草稿 XT-S02 上选完保留原 App 与键盘，手动粘贴成功；取消后原内容保持，多行正常。详见 `ios-backtap-shortcut-demo-2026-11-11.md`。
- 上述结果只覆盖原版本、固定数据和指定输入框；**本版键盘、动态列表、动态 AutoFill 和 iCloud 下载均未继承人工通过状态**。

后续实际安装及人工反馈应更新上表，并同时保留证据来源是“工具核验”还是“用户手动反馈”；不读取个人聊天、密码或剪贴板来补造证据。


## 2026-11-11 暂停节点

用户要求暂停，已设置单次提醒：2026-11-12 10:30（Asia/Shanghai），automation id `automation`；仅提醒，不自动恢复设备操作。

官方三份七天离线描述文件已生成并安装，到期日均为11月18日。Mac核验签名与代码身份通过；最初仅安装App仍遭设备拒启，随后通过 Xcode 原生 `devicectl device profile install` 直接重新注册三份文件，App启动返回成功。实际设备清单确认新旧描述文件均存在，未删除旧文件，也未修改构建号。

手动验收尚未完成：中文 nihao→你好、English Hello 123!、大小写/删除/回车、XT-02多行卡片直插，之后再验共享动态卡片、动态快捷指令和iCloud只读下载。继续前若控制台仍采集，需在Mac解锁后停止；此前停止操作被锁屏拦住。

当前证据：`build/ios-keyboard-20261111/direct-profile-registration.json`、`offline-signed-payload/offline-signing-verification.json`、`validation-result.json`。

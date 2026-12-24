# 小贴

原生 macOS 剪贴板应用，使用可配置的卡片／列表悬浮面板。独立实现，使用系统图标和自行绘制的演示素材，MIT 许可。

当前自用版本 **0.7.0**，商店候选 **1.0.0 / 30**。使用自己的内容卡片、来源栏和工具栏设计；已提供独立选择的 CloudKit 同步；已切换为 CKSyncEngine 并完成迁移与数据完整性验证。[沙盒核心交互验证](docs/diagnostics/sandbox-feasibility-2026-11-05.md)已通过，正式构建 1.0.0 / 26 曾通过 Apple Validate；新增买断试用后的 build 30 已远端归档并签名，本地制品预检通过，仍需 Apple 校验。详细范围见 [交互对照与缺口](docs/interaction-parity.md)。

[完整本地沙盒候选与旧资料迁移](docs/diagnostics/sandbox-candidate-migration-2026-11-05.md)已在 ding 验证，保留正常版；[沙盒 CloudKit](docs/diagnostics/sandbox-cloud-2026-11-05.md)也已完成 ding/libin 双机 Development 验收，Production schema 和双机迁移/同步已验收，商店材料和提交仍待完成。

## 14 天试用与买断

商店版本免费下载，用户主动开始 14 天完整试用；到期不自动扣费，一次购买永久解锁，无订阅或开发者账户服务器。设置 → 购买和面板右上角可查看状态、开始试用或恢复购买；正式价格来自 App Store，不写死。购买不会代替记录许可或开启 iCloud。

到期仍可查看、搜索、复制、拖出、导出和删除已有内容；停止新增记录、导入、编辑整理和粘贴栈。已有资料的 iCloud 收发及删除继续工作。普通自用/开发构建保持不限时。

[实现与验收记录](docs/diagnostics/commerce-2026-11-06.md) · [产品与边界设计](docs/design/commerce-trial.md)。代码及 Apple 本地 StoreKit 测试已通过，App Store Connect 两个内购草稿已创建并设定免费试用与 ¥68 买断；供应范围、审核截图、真实 Sandbox 购买/恢复和最新包的 Apple 校验尚未完成。用户确认买断价 ¥68；`Configuration/Xiaotie.storekit` 已更新为对应本地测试价格，不进入商店包，两个正式商品的价格草稿已配置，尚未提审或开售。

## 隐私与启用

首次启动及升级后，在确认隐私说明并选择“同意并启用记录”前，不读取并保存新复制内容。设置 → 隐私可查看完整政策、撤回授权，以及确认“全部删除并停止记录”。全部删除包括收藏、分类、图片、临时栈与撤销记录，不能撤销；系统剪贴板可单独选择清空。系统/手工备份需另行管理，不承诺磁盘覆写。

政策署名为丁浩然，联系邮箱 netcasemail@163.com。[隐私政策正文](docs/privacy-policy.md)与[可托管网页](docs/privacy-policy.html)从 App 内同一份文本导出。当前网页只作为本地文件准备，尚未托管到公网。

## 功能

- 磨砂横向卡片；文字、原始图片、链接、颜色和文件引用。
- 卡片／列表可切换；上下铺满屏幕宽度，左右铺满可用高度，列表另有居中浮窗，自动保存选择。右上角切换视图与位置，「…」进入设置和粘贴栈。
- 默认底部横排卡片，侧边竖排卡片；列表纵向浏览，面板内不显示滚动条。搜索栏始终可见，支持内容、来源与图片文字。
- 面板从选定的屏幕边缘滑入，Esc 或回车后沿原方向滑出；遵循系统减少动态效果设置。
- 默认 ⌘⇧V 呼出复制面板；⌘←/→ 切分类；⌘↑/↓ 到首尾；侧边卡片和列表支持 ↑/↓ 选择，兼容 ←/→；范围连选、加选、全选。
- 从历史成功复制或粘贴后，该条移到历史最新位置，保留原始图片、收藏、分类与标签；多选保持复制顺序。
- 回车复制并收起面板，回到原 App 后按 ⌘V 粘贴。⌘C 可仅复制。
- ⌘R 命名、⌘E 富文本编辑、⌘N 新建；⌘Z / ⇧⌘Z 撤销重做。
- 收藏、分类、分类内顺序；单分类移动及可撤销的删除。
- 全局搜索，类型/来源/时间/设备筛选；标签搜索、本地 OCR 和匹配区域标记。
- 多项预览与左右浏览、图片旋转、图片文字提取。
- ⇧⌘C 粘贴栈：临时顺序队列、反序和手动出栈。每次复制下一项后，在目标 App 按 ⌘V。
- 快捷键录制、修饰键配置、始终纯文本、暂停、应用排除、私密标记过滤和保留期限。
- Core Data + 私人 CloudKit 同步；配置及签名后，在设置中另行同意并重启才启用，已有历史也会上传。两机数据一致性已验证，后台自动及时性仍在验收，详见两机报告。

最低 macOS 14。SwiftUI + AppKit + Vision，无第三方包依赖。文字与图片原始表示保留用于恢复复制；SQLite 不放入 iCloud Drive。

## CKSyncEngine 同步

本地存储使用 Core Data，云同步由 CKSyncEngine 管理。新复制后主动上传，打开面板时主动收取，也可在 iCloud 设置选择“立即同步”。面板可见时约 5 秒、后台约 30 秒检查增量，实际送达仍取决于系统、网络及限流。升级时先完成旧镜像的最后一次收发并关闭，随后仅使用新引擎。

[迁移与验证记录](docs/design/cksyncengine-migration.md)区分常规测试、同机隔离双客户端与真实两机结果。所有设备应升级到 0.7，旧云区域暂保留为迁移备份。

## 构建与运行

此工作区的代理编译、测试、演示与界面验证均在 SSH 远端 `libin` 或 `ding` 执行，参见 AGENTS.md。下面的开发命令在远端仓库执行。

```sh
./scripts/build-app.sh
open build/小贴.app --args --show
```

演示模式仅使用内存样例，不记录系统剪贴板：

```sh
open build/小贴.app --args --demo --show
```

退出已运行实例后再切换模式。普通模式只记录启动后的新复制。回车或双击卡片会复制并收起面板，再按 ⌘V 粘贴。

当前快捷键可在设置中修改；录制时按 Esc 取消。普通呼出的默认快捷键为 ⌘⇧V，粘贴栈为 ⌘⇧C，切换分类为 ⌘←/→。搜索框第一次回车转到结果，再按回车确认所选卡片。

面板使用 macOS 原生毛玻璃，窗口焦点变化时保持同一种材质。“磨砂浓淡”默认 100%（最浓），全程连续调节染色，保持前景清晰。面板右上角与设置使用同一项偏好。

## 存储与同步

0.6.1 的后台自动接收问题记录在 [旧版双机报告](docs/diagnostics/cloudkit-two-mac-2026-11-04.md)。0.7 使用新引擎，不能把旧版结果套用于新版，详见迁移验证记录。

- 默认资料库：`~/Library/Application Support/ClipDeck/`。
- [iCloud 配置](docs/iCloud.md)。未配置容器或未同意同步的构建明确显示“仅本机”；启用及关闭均须重启，关闭不删除云端副本。
- 图片保存实际二进制；文件卡片仅保存引用，不代表文件已上传。
- 编辑、标签、分类和排序均在持久化模型中，方便之后启用私人同步；两机图文、富文本、收藏分类和删除传播已有实际结果，后台延迟另行记录。
- 本地 OCR 不请求第三方服务，HTML 文本导入也不创建网页视图或加载远程资源。

## 完整备份与沙盒候选版

设置 → 备份可以导出或导入 `.xiaotiebackup`。备份包含全部原始记录、图片附件、富文本、收藏、分类与顺序，以及外观、快捷键、保留期、忽略应用和纯文本设置；不会迁移记录许可、云同步许可、系统授权或登录项。文件卡片只包含引用，不包含原文件。

导入会替换当前本地资料，操作前会确认并自动保存导入前备份。备份包含完整复制内容且未加密，请妥善保管；可以在备份设置中打开自动备份目录，需要回退时导入对应文件。“全部删除并停止记录”也会删除本机自动生成的导入前备份，手工导出的副本与旧版升级备份仍须单独管理。

正在同步的资料库会阻止整体导入，须关闭同步并重开。导入先校验版本、内容和附件完整性；提交前失败回滚，内容提交后异常退出则在下次打开时补完设置恢复。

完整沙盒候选使用独立 `SandboxCandidate` 配置和 scheme（`dev.clipdeck.sandboxcheck`），保留正常版。远端执行 `bash scripts/build-sandbox-candidate.sh`；本机只用 `scripts/sign-sandbox-candidate.py` 给本地候选制品签名。云候选另用 `SandboxCloudCandidate` 配置和 `sign-cloud-app.py --sandbox`，需专用描述文件；已完成物理双机开发环境验证，真实历史的同步仍单独同意。不在本机编译或运行候选。范围见 [迁移方案](docs/design/sandbox-candidate-migration.md)及[云验收报告](docs/diagnostics/sandbox-cloud-2026-11-05.md)。

## 开发和验证

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test
python3 scripts/generate-project.py
open ClipDeck.xcodeproj
```

新增/删除源文件后重新生成 Xcode 项目。团队配置写入被 Git 忽略的 `Configuration/Local.xcconfig`。

[验证记录](docs/validation.md)区分构建、单元测试、实际窗口和真实跨设备/跨应用验收。普通单元测试使用临时资料库和命名剪贴板；原生交互验收使用演示样例。

0.4.1 起应用名称为「小贴」（此前暂用拾贴、ClipDeck）。为兼容既有安装，内部 Swift 模块、Xcode 工程、bundle ID 与资料库目录继续使用旧标识；对外 App 与分发包使用新名称。

## 官网版与商店版

两版从同一份 `Sources/ClipDeck` 构建，共享记录、卡片、搜索、备份与 iCloud 同步实现。官网版和商店版各自保留版本号、包标识、签名和发行记录。修复核心功能后，在要发布的渠道各自构建和验收。

| 渠道 | 构建入口 | 授权方式 |
| --- | --- | --- |
| 官网版 | `scripts/build-direct-app.sh` | 首次打开免费试用 7 天，兑换码与 iCloud 授权恢复 |
| 商店版 | `scripts/build-app-store-archive.sh` | Apple 管理的 14 天试用、一次买断与恢复购买 |

官网构建默认使用发行配置。`XIAOTIE_DIRECT_LICENSE_BUILD=candidate` 生成独立授权预览，使用专用资料目录和钥匙串条目。`XIAOTIE_DIRECT_LICENSE_BUILD=off` 仅用于复现旧的不限时自用版。正式官网包的服务接入、签名和验收步骤见 [官网版授权](services/direct-license/README.md)。

## 边界

- 单次复制原始数据上限 30 MiB；索引正文最多 200,000 字符，原始文本复制仍完整。
- 撤销保留本次运行的 50 次操作/128 MiB；粘贴栈保留 100 项/128 MiB。
- 复杂 HTML/CSS、复杂富文本表格、全部鼠标/触控手势和真实目标应用仍存在兼容性验证缺口。
- 网页在线预览、音频专用卡片、Apple Intelligence/MCP、iOS 和共享分类未实现；签名公证发布也未完成。

[MIT License](LICENSE)。当前源码位于本地，尚未发布 GitHub 仓库。


发布准备文件：[隐私实现](docs/review/privacy-implementation-2026-11-03.md)、[界面与素材复核](docs/review/design-review-2026-11-03.md)、[中国大陆名称/专利公开初筛](docs/review/china-public-search-2026-11-03.md)。公开初筛不是权利清查通过，未完成正式商标与专利/注册设计核验。原创图标源位于 Assets/ 与 scripts/generate-icon.swift。

## 商店填写与静态页面

`release/app-store/zh-Hans.json` 保存中文商店文案、免费本体与两个非消耗内购商品的填写草案，审核说明、隐私标签和提交清单在同目录。运行 `python3 scripts/prepare-store-materials.py` 可导出字段文本与静态支持/隐私页面到 `build/store-materials-20261106/`。当前只在本地准备，未公开发布或提交 App Review，公开 URL 和审核联系电话仍待补充。

## 即随本心产品网站与 OSS

已为用户申请的 jisuibenxin.com 准备完整个人产品站，以及 xiaotie 子域名的介绍、支持和完整隐私政策页。源码和配置在 [website/](website/README.md)，交付文件为 `build/website/即随本心-OSS静态站.zip`，含主站/小贴两个上传根、无后缀对象及 MIME 清单。它替代早期 release-materials 中的简版网页，当前尚未公开发布；App Store 正式网址仍待上线验证后填写。[网站验证记录](docs/diagnostics/website-2026-11-06.md)。

# 沙盒核心交互可行性验证（2026-11-05）

## 范围

libin 编译，ding（macOS 26.1）实际运行。使用独立 ID dev.clipdeck.sandboxcheck 的非沙盒/沙盒对照包，签同一 Apple Development 身份和团队要求；接收器为独立测试 NSTextView。正常小贴 0.7.0 保留，测试期间临时停止以避免快捷键冲突，结束后恢复正常进程。没有改 TCC 数据库、申请全磁盘访问或使用私有/临时例外权限。本轮没有更改生产源码及正常版签名配置。

沙盒仅包含公开的 app-sandbox、network.client、user-selected.read-only 和 bookmarks.app-scope。无 CloudKit 容器或云权限，不读取正常资料库、不同步测试内容。探针复用生产 AppController、ClipStore 和 ClipboardCapture；控制器仅使用内存演示资料，不启动系统剪贴板记录。

## 已授权的对照结果

用户明确同意为独立测试 App 授予辅助功能权限，并在 ding 的系统设置中开启。先在固定位置 /Users/dhr/Applications/小贴沙盒验证.app 运行非沙盒正对照，再替换为沙盒包；bundle ID、团队和 designated requirement 相同。两次启动均实际返回 AXIsProcessTrusted=true，排除了“缺辅助功能授权”这一混淆因素。

| 项目 | 非沙盒对照 | 沙盒 | 结论 |
| --- | --- | --- | --- |
| 内部文件读写 | 通过 | 通过 | 基础存储可行 |
| 生产 Core Data 写入 | 通过 | 通过，且关闭后重新打开可读 | 可在沙盒容器内持久化 |
| 命名剪贴板文字/RTF 读写 | 通过 | 通过 | 已知原始表示一致 |
| PNG 图片捕获、缩略图、落库、重开、还原到命名剪贴板 | 未补验 | 通过 | 2×2 自有测试图，原始 PNG 字节一致；不代表所有图片尺寸与目标 App 已验 |
| Carbon 呼出/粘贴栈热键注册 | 成功 | 成功 | 两项热键注册成功 |
| 实际 ⌘⇧V 呼出 | 未单独人工补验 | 通过 | 用户在 ding 按键确认；探针记录 shelfVisibleDuringHotkeyWatch=true |
| 原始外部文件路径存在性 | 可见 | 可见 | 文件存在不等于有权读正文 |
| 外部测试文件正文读取 | 通过 | Cocoa 257 拒绝 | 需用户选择/安全作用域访问 |
| NSOpenPanel 用户选中外部测试文件 | 未补验 | 通过 | 用户选择后实际字节符合测试内容 |
| 安全作用域书签创建及另一进程重开读取 | 未补验 | 通过 | bookmarkReadableAfterRelaunch=true，bookmarkStale=false |
| AXIsProcessTrusted | true | true | 固定测试身份授权生效 |
| 发事件/监听预检查 | true | true | 预检查不是实际送达的替代证据 |
| 活跃 session event tap 创建 | 成功 | 成功 | 生产粘贴栈也返回 stackAutomatic=true |
| 生产直接粘贴 | 接收器收到生产标记 | 接收器收到生产标记 | 实际调用生产 AppController.paste，复用回车的后续路径；并非自动模拟一次物理回车 |
| 绕过 AX 前置检查直接 postToPid | 接收器收到原始 API 标记 | 接收器收到原始 API 标记 | 有实际接收证据，非仅调用 void API |

沙盒运行时 home 确认在 Library/Containers/dev.clipdeck.sandboxcheck/Data；非沙盒 home 为用户原 home，且同一个外部测试文件可读，证明实验实际启用了系统沙盒。

直接粘贴报告分别为 authorized-control / authorized-sandbox。接收器两次均为 83 字符，productionMarkerReceived 与 rawMarkerReceived 均为 true；只保存标记判定、长度与摘要，没有记录真实剪贴板正文。粘贴栈此轮仅确认监听创建，尚未验证多项队列在真实按键下的顺序消费。

## 原始基线与证据

授权前两种包的 AX、事件预检查和 tap 均为 false，接收器也未收到标记。该原始结果保留在 baseline-* / exercise-*，不能单独解释为沙盒不支持。授权后正对照和沙盒实测推翻了“沙盒必然阻止自动粘贴/创建事件监听”的猜测。

本机证据目录：build/sandbox-20261105/reports/。主要文件：

- authorized-control.json、receiver-authorized-control.json
- authorized-sandbox.json、receiver-authorized-sandbox.json
- sandbox-hotkey.json
- sandbox-user-file.json、sandbox-bookmark-relaunch.json
- sandbox-images.json

只有预先创建的 outside-fixture.txt 用于文件授权实验。探针源码见 scripts/sandbox-feasibility.swift，接收器见 scripts/sandbox-receiver.swift；构建与签名分别由 build-sandbox-feasibility.sh 和 sign-sandbox-feasibility.py 执行。所有编译和运行都在远端；私钥只在本机用于签名，没有传到远端。

## 结论边界

**沙盒核心交互验证通过，可以继续制作商店构建。** macOS 26.1 上，在用户授予辅助功能权限后，当前公开权限的沙盒包保留了实际快捷键呼出、生产直接粘贴和事件 tap 创建能力。无需仅因这三项能力放弃 Mac App Store 路线。该结论仅覆盖独立开发签名探针，不是完整生产 App 的沙盒验收，也不是 App Review 接受保证。

下一阶段仍需：

1. 独立商店配置与最终商店签名复验，包括最低 macOS 14、目标输入 App、真实回车事件、Esc/焦点与完整顺序粘贴。
2. 旧版非沙盒资料库向容器迁移：备份、导入、回滚及已有记录完整性。不能把本次隔离资料库实验当成迁移通过。
3. 文件引用的沙盒访问改造。当前生产文件卡片仅保存原始 URL；需要验证剪贴板文件访问授权、持久书签及失效处理。NSOpenPanel 路径可行，不等于 Finder 复制与跨设备文件引用已通过；原始 URL 也不代表文件内容云同步。
4. 带正式 CloudKit 权限的沙盒双机测试、Production schema/区域与迁移、同步推送、登录启动。本轮云权限为空，不能沿用非沙盒同步结果作为该项验收。
5. 公开 HTTPS 隐私政策、隐私清单及商店披露、名称/设计/权利核查和商店审核材料。

正常版未替换为沙盒包，没有提交商店或更改云端 schema。独立测试 App 已退出，正常小贴 0.7.0 已恢复；测试包及隔离资料保留用于下一阶段复验。

后续更新：同日已完成完整本地沙盒候选与真实 0.7 资料的迁移/重开验证，且补验生产真实回车、Esc、顺序粘贴及登录项注册/注销。见 [完整候选与迁移报告](sandbox-candidate-migration-2026-11-05.md)。沙盒 CloudKit 与商店签名仍未验收。

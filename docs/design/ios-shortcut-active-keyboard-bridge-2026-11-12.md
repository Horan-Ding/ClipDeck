# 快捷指令与已激活小贴键盘的桥接验证

日期：2026-11-12。状态：协议、发送端、接收端原型及远端37项检查已有证据，正在接入实验版 Controller；尚未进行桥接的手机验证。独立的0.3.1 / 5键盘修复已通过用户真机输入验收。

## 结论与范围

值得验证“快捷指令交付文字、当前小贴键盘执行输入”的合作路径。它不是 iOS 提供的通用跨 App 填入接口，也不能自动将讯飞切换成小贴。必须在目标输入框已经使用小贴键盘时才尝试；不满足条件就拒绝，不模拟粘贴、不自动打开其他 App。

Apple 当前文档明确，标准键盘可读取包含 App 的共享容器，禁止的是共享写入和网络访问。本设计保留 `RequestsOpenAccess=false`：App Intent 写请求，键盘只读请求，输入仍使用公开 `textDocumentProxy`。

真实的两个门槛尚未证明：标准键盘沙箱能否接收并回复公开 Darwin 通知；系统“从列表中选择”结束后是否仍保留可用的源输入上下文。两者必须由真机结果决定，不能用编译成功代替。

## 最小动作链

1. `PrepareKeyboardInsertionIntent` 不打开 App。在键盘确实处于使用状态、没有未确认拼音且没有选区时，建立一个仅在键盘内存中的会话，返回随机 token。
2. 现有 `GetRecentClipsIntent` 读取缓存，系统 `Choose from List` 选择一条文字。
3. `FillPreparedKeyboardTextIntent(sessionToken, text)` 不打开 App，将选择结果交给键盘。键盘重新核对会话和输入位置，通过后一次消费、发出输入请求并回复状态。

取消列表不会执行第三步，因而不改变原输入框。第一步不提前上屏拼音；有未确认拼音时应提示先确认再呼出。输入框、键盘或进程发生变化则拒绝，不把旧文字排队等待到另一个输入框。

## 会话与数据

键盘会话只保存 token、`documentIdentifier`、有限光标前后上下文的进程内指纹、`hasText`/选区状态、到期时间及是否已消费。不把文档标识或光标内容写到共享容器。

建议选择窗口最长45秒，实际提交命令最长2秒。请求文本沿用文字记录长度上限，拒绝空白/仅换行内容；临时请求文件使用完整文件保护并排除备份，发送端在 ACK、失败或超时后清理。

空输入框的前后文可能为 nil，不能简单把它判为不支持。若 `hasText=false` 且同一 document 仍为空，可以确认其空字段位置；若有文字但两侧均不可读，则初版拒绝，避免假称已核实光标未变化。有限上下文并不能唯一标识所有重复文本位置，这一边界仍须如实保留。

## 传输与回执

先试公开 `CFNotificationCenterGetDarwinNotifyCenter` 传递唤醒和 nonce 状态信号。文字仅放在 App Group 文件中，通知名不包含文字。回执只表示 prepared、handled、rejected 或 unconfirmed 等状态；不传出按键、文档标识、上下文或其指纹。

App 端必须防止并发请求互相覆盖，可在共享目录用宿主独占的非阻塞文件锁串行化单次“写请求→等待回执→清理”。键盘不创建、不写入该锁或请求。若通知入站不可靠，可实测只读文件系统监视，但没有可靠回执的方案不能当成已完成的桥接。

`insertText` 返回 Void。键盘回执应明确区分“已处理输入请求”和“能够核对到预期后缀”；不能仅因通知发出就报告成功。没有足够上下文时只能报告无法确认，提示用户先查看输入框，不自动重试提交。进程重启后会话丢失即拒绝；内存内重复提交同一会话不得再次插入。

如果标准沙箱阻断通知或 ACK，不擅自打开完全访问、不使用私有声明或额外 IPC 绕行。应报告该路线在当前权限下未通过，保留键盘内手动点记录的已支持路径。

## 建议代码边界

| 文件 | 责任 |
| --- | --- |
| `Shared/KeyboardRelayProtocol.swift` | 只读请求格式、限额和纯状态校验；不包含共享写入 |
| `Shared/KeyboardRelaySignal.swift` | 公开 CF Darwin 通知的注册、取消和状态信号；不得有全局启动副作用 |
| `App/KeyboardRelayClient.swift` | 唯一共享写端、并发门闩、超时与清理 |
| `App/KeyboardRelayIntents.swift` | 两个薄 App Intent，`openAppWhenRun=false`，本机认证策略与现有读取动作一致 |
| 键盘控制器适配（由父任务协调） | 提供 active/snapshot/pending-pinyin/insert 回调及生命周期清理 |
| `Validation/KeyboardRelaySmoke.swift` | 会话、到期、重复、位置变化、取消等固定样例；不读取真实用户数据 |

通知回调生命周期应使用弱引用或受锁保护的回调注册表；取消后排队到达的旧回调不得触达已释放控制器。Keyboard 与 App Intent 两端都必须在完成、取消或销毁时移除观察者。

## 已做的只读核实

- 已读现有 `GetRecentClipsIntent`：输出 `[String]`、每次读取本机库、`openAppWhenRun=false`、本机认证。
- libin / iPhoneOS / arm64 / iOS18：公开 CF Darwin 注册、发布、移除 API 的 Swift 类型检查通过，函数没有执行。
- `notify_register_dispatch`、`notify_post` 在公开 SDK `notify.h` 中存在，但直接 `import Darwin` 的 Swift scratch 找不到它们。无需因此引入私有 `@_silgen_name`；CF 入口已经可以类型检查。
- 没有访问手机、触发通知、读取真实剪贴板、发送消息、改权限、签名或安装。

## 真机验收顺序

远端原型证据：`build/ios-keyboard-startup-20261112/relay-evidence/relay-smoke-result.json`，37项状态、超时、取消及清理检查通过，7份源码指纹由独立只读复核匹配。该报告没有接收端 ACK、键盘沙箱或真实输入证据；不能将它描述为跨进程桥接成功。新增的宿主启动清理及 Controller 集成需要新的构建和验证记录。

先在演示 App 空白试打框中，用固定 `XT-BRIDGE-01` 执行“准备→提交”，证明标准沙箱下的通道与活动输入代理。再加入原生选择器，检查确认填入、取消不改文本、选择器搜索/切字段拒绝、过期拒绝、重复提交不重复输入。最后接现有动态历史，不直接用真实记录代替第一轮安全验证。

来源：

- [Apple：键盘完全访问与只读共享容器](https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard.md)
- [Apple：textDocumentProxy](https://developer.apple.com/documentation/uikit/uiinputviewcontroller/textdocumentproxy)
- 本机 Xcode 公开 iPhoneOS SDK 的 `usr/include/notify.h`（状态码及公开函数声明）；类型检查实际在 libin 执行。

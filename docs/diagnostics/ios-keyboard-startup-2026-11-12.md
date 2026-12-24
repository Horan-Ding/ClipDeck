# 小贴键盘启动回退：真机崩溃诊断

用户确认在系统键盘列表中选择“小贴”后，会立即回退到 iOS 自带键盘；在演示 App 的普通试打输入框内也相同。因此先前“看不到记录或中文/English”不是已确认的工具栏裁剪，而是键盘扩展没有完成启动。

## 证据与原因

仅读取 `XiaotieKeyboard` 自身的三份崩溃报告；原始报告仅临时处理，持久化摘要去掉设备标识。0.2.0 / 3 与 0.3.0 / 4 均为 `SIGABRT`，栈经过 `CoreAutoLayout` 激活约束。

0.3.0 / 4 的匹配 dSYM 符号化结果：

```text
KeyboardViewController.addRow(_:insetUnits:) — KeyboardViewController.swift:414
KeyboardViewController.rebuildRows() — KeyboardViewController.swift:381
KeyboardViewController.viewDidLoad() — KeyboardViewController.swift:80
```

`addRow` 在构建有左右缩进的第二排按键时，先把 leading spacer 加到行里，随后立即激活 `spacer.width == firstButton.width × ratio`；此时 firstButton 还没有进入视图层级，两个锚没有共同父视图，激活约束会抛出 Objective-C 异常。输入状态测试和 Swift 类型检查没有执行这段 UIKit 视图创建路径，主 App 成功启动也不能替代键盘扩展启动验收。

## 修复与验证

生产行构建提取为 `Keyboard/UI/KeyboardRowLayout.swift`：先加入所有按键和 spacer，再统一激活比例约束；可隐藏的地球键保留999优先级，避免与 stack 隐藏约束冲突。Controller 仅调用该生产 utility。

`Validation/KeyboardRowLayoutSmoke.swift` 和 `run_keyboard_row_layout.py` 已在 libin 已有的 iOS 26.5 Simulator runtime 上运行实际 UIKit，40 项检查全部通过，覆盖缩进行、320/390/430/812 宽度、加权底排、隐藏/恢复地球键和四排行布局。临时模拟器已关闭并删除；未在用户当前 Mac 运行编译或测试。结果保存在 `build/ios-keyboard-startup-20261112/uikit-row-verification/result.json`，其源码指纹与本次构建快照一致。该结果只覆盖行布局，尚不替代真机键盘启动验收。

目标修复版本为 **0.3.1 / 5**，复用已批准且未过期的三份离线描述文件和原开发证书。新快捷指令与已激活键盘的两阶段桥接作为独立原型准备，尚未接入 Controller；先恢复基本键盘显示，再验证桥接的通知、生命周期与实际输入。

## 当前交付状态

0.3.1 / 5 已在 libin 编译并在本机完成签名，97 项源码及资源指纹与构建快照核对一致，严格签名校验通过。新桥接原型未包含在本次热修复中。产物和来源记录位于 `build/ios-keyboard-031-20261112/`。

初次安装前的实时设备服务检查返回 `CoreDeviceError 4016`，缺少可信调试连接及电源断言；用户重新接线、解锁后连接恢复。0.3.1 / 5 已安装，版本及三份离线 profile 的设备匹配、UUID、有效期均已核实。

本次自动启动遇到 `CoreDeviceError 10002`。仅限本应用的系统日志显示 `Profile Needs Network Validation`，且 misagent 返回的是普通 `iOS Team Provisioning Profile: dev.xiaotie.autofilldemo`。手机同时还保留5份小贴普通开发 profile；已仅清理这三个 bundle ID、同一团队的普通 profile，保留三份已批准的七天离线 profile，再覆盖安装本次修复版。未卸载 App、撤销证书或修改网络代理。清理后的 SDK 自动启动仍被拒绝，不能把清理直接记为自动启动成功。

随后用户从主屏幕手动打开 App 成功，并逐项确认：

- 在试打普通输入框选择小贴，键盘保持显示，不再回退系统键盘；“中文 / English”和“记录”按钮齐全。
- 中文 `nihao` 选择“你好”正常。
- English `Hello 123!`、大小写、删除、回车正常。
- 点“记录”选择测试卡片，可以直接填入输入框。

以上为用户真机手动验收。快捷指令桥接、不同宿主、共享库新建记录的读取尚未继承这些通过状态；新的0.4.0 / 6实验版将单独验证。

证据目录：`build/ios-keyboard-startup-20261112/`。这里不包含完整原始手机崩溃文件或其它 App 数据。

# 小贴背面复制 Demo

验证 iPhone 上更短的取用路径：**三击背面 → 系统列表选文字 → 复制 → 在原输入框手动粘贴**。

本版本只有五条固定的 XT-S01…05 演示文字，不连接正式小贴历史或 iCloud。用户选择后写入手机剪贴板；不读取当前剪贴板，不自动粘贴、不发送消息。

## 当前进度（2026-11-11）

- 已生成并用 Apple `shortcuts sign --mode anyone` 签名，未在 Mac 上运行快捷指令。
- 已向用户的实体 iPhone 安装“小贴填充演示”0.1.1 / 2。仅启用演示 App 的 Documents 文件共享，复用远端编译的 Swift 二进制、原有证书及描述文件。
- 已通过 USB 将签名文件传入该演示 App 的 `Documents/小贴背面复制.shortcut`。
- 用户已在 iOS 27.2 真机确认：导入并绑定三击背面后，在备忘录选 XT-S01、手动粘贴成功；选择完成后仍留在备忘录，键盘保留。
- 再次触发并取消后，仍能粘贴此前的 XT-S01。
- 在微信空白聊天草稿中选 XT-S02，手动粘贴成功、换行正常；选择完成后仍留在微信，键盘保留。
- Safari 尚未验证本快捷指令路径；此前 AutoFill 路径的验收不替代本路径验证。

以上运行结果来自用户手动反馈，不是自动化 UI 或剪贴板内容检查。通过范围是上述备忘录及微信场景；原光标和选区的精确位置未单独测量，不宣称所有 App 都兼容。

## 手机安装及使用

1. 在“文件 → 浏览 → 我的 iPhone → 小贴填充演示”打开“小贴背面复制.shortcut”，添加到快捷指令。
2. 在“设置 → 辅助功能 → 触控 → 轻点背面 → 三击”选择“小贴背面复制”。无需修改操作按钮。
3. 在备忘录空白笔记点出键盘，三击背面并选择 XT-S01，然后长按粘贴。
4. 再次触发并取消，检查是否留在原 App，随后粘贴确认仍是上次选中的 XT-S01。
5. 用 XT-S02 检查换行；在 Safari 普通文字框、微信未发送草稿中复核触发和焦点。不要发送测试消息。

导入与系统设置需要用户在手机上操作。本项目不访问个人快捷指令库。

## 实现与返回行为

`generate_shortcut.py` 只生成三个动作：List、Choose from List、Copy to Clipboard。选择结果直接连到复制动作，`WFLocalOnly=true`，避免演示文字通过通用剪贴板影响 Mac。

此变体不打开其他 App，系统列表关闭后直接留在原 App；这一行为已在上述备忘录和微信场景获得用户真机确认，因此这两个已测场景不需要额外的返回动作。其他 App 的页面、键盘和光标保留仍须分别验证。

独立备选 `generate_return_shortcut.py` 生成“小贴背面复制并返回”，在开头捕获当前 App、结尾动态打开该 App；序列化来源记录在 `unsigned/return-serialization-provenance.md`。该备选仅做静态结构核验，未签名、导入或执行，暂不部署。公开导出的字段结构不代表该备选已在本机手机运行通过。

## 制品与复现

```sh
python3 MobileShortcutsDemo/generate_shortcut.py
shortcuts sign --mode anyone \
  --input 'MobileShortcutsDemo/unsigned/小贴背面复制.shortcut' \
  --output 'build/ios-shortcuts-20261111/signed/小贴背面复制.shortcut'
```

生成和签名不执行快捷指令。`unsigned/*.review.plist` 用于审查动作，`artifact-manifest.json` 记录生成当时的静态范围及待验项；当前真机验收以 `build/ios-shortcuts-20261111/validation-result.json` 为准。签名文件位于 `build/ios-shortcuts-20261111/signed/`。

设备部署记录位于 `build/ios-shortcuts-20261111/transport-package-verification.json` 和 `device-transfer.json`，不保存设备唯一标识或个人剪贴板。正式 Mac App、App Store 提交和内购配置均未改动。

验收说明：`docs/diagnostics/ios-backtap-shortcut-demo-2026-11-11.md`。当前 Demo 不包含真实历史、图片或 iCloud；这些能力若纳入产品，需要独立实现及验收。


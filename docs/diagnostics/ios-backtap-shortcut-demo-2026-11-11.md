# iPhone 背面轻点复制 Demo 验收

日期：2026-11-11。目标是验证不更换输入法、不占用操作按钮的取用路径，并检查复制后是否仍在原 App。

## 已通过的范围

用户在其 iOS 27.2 实体 iPhone 上手动操作后，明确反馈以下结果：

| 场景 | 操作 | 结果 |
| --- | --- | --- |
| 快捷指令安装 | 从“文件 → 我的 iPhone → 小贴填充演示”导入，绑定三击背面 | 后续背面触发成功 |
| 备忘录空白笔记 | 点出键盘，三击背面，选 XT-S01，手动粘贴 | 成功粘贴，仍在备忘录，键盘保留 |
| 备忘录取消 | 再次触发并取消，随后手动粘贴 | 仍是此前的 XT-S01 |
| 微信空白聊天草稿 | 点出键盘，三击背面，选 XT-S02，手动粘贴 | 成功粘贴，仍在微信，键盘保留，换行正常 |

运行结果均来自用户反馈。工具没有读取手机剪贴板、检查聊天内容或执行发送操作。原光标及选区的精确位置没有单独测量，Safari 没有验证本路径。

## 实现及部署证据

快捷指令只有 List → Choose from List → Copy to Clipboard 三个动作，使用五条固定演示文字，设置 `WFLocalOnly=true`。本版本不打开其他 App；已测场景中，选择列表消失后直接留在原 App，不需要另加返回动作。用户随后手动粘贴，当前没有自动粘贴功能。

生成器是 `MobileShortcutsDemo/generate_shortcut.py`；签名制品位于 `build/ios-shortcuts-20261111/signed/小贴背面复制.shortcut`，签名由 Apple `shortcuts sign --mode anyone` 完成，未在 Mac 上运行快捷指令。

仅为文件导入，将已远端编译的“小贴填充演示”更新到 0.1.1 / 2，并启用 `UIFileSharingEnabled`、`LSSupportsOpeningDocumentsInPlace`。复用原有开发证书、描述文件和权限，未新增设备登记。通过 USB 复制文件后，工具仅查询演示 App 的 Documents，确认“小贴背面复制.shortcut”存在、大小 22,247 字节。

用户最初找不到“我的 iPhone”；回到系统“文件”App 的“浏览”顶层并展开“位置”后找到，后续导入和触发成功。

## 产品边界

- 目前只提供固定 XT-S01…05 文字，不连接真实小贴历史、CloudKit 或其他 App 数据。
- 图片复制、真实历史同步、其他宿主和其他 iOS 版本不在本次通过范围。
- 独立“获取当前 App → 复制 → 打开原 App”的备选 B 已生成并做静态核验，未签名、部署或执行；已测场景不需要启用它。
- 没有修改正在审核的 Mac App、商店提交或内购配置。

机器部署及当前验收事实分别保存在 `build/ios-shortcuts-20261111/transport-package-verification.json`、`device-transfer.json`、`validation-result.json`。`MobileShortcutsDemo/unsigned/` 的 manifest 是生成时的静态快照，当前手动验收结果以 `validation-result.json` 为准。

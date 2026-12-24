# 7 天离线开发描述文件重签

`resign_offline.py` 只为已经编译、已签名的 **0.2.0 / 3** iPhone App 更换三份官方离线开发描述文件并重新签名，不编译、不安装、不启动，也不导出私钥。

准备同一目录中的三份新 `.mobileprovision`，分别匹配 host、provider、keyboard。来源是已确认的 Apple Developer“Offline Yes → Development - Offline”申请及下载流程。当前 Apple CMS 没有显式 `PPQCheckBypass` 键；脚本不伪造该字段，而是验证真实的 `TimeToLive=7`、Creation→Expiration 精确七天、名称含 Offline、剩余有效期在未来且不超过八天。另要求团队 `DWC76J37VD`、明确 App ID、仅覆盖当前连接的本人 iPhone，以及输入 App 既有证书的同一 DER。复用现有开发证书 SHA-1，不新增凭证。

脚本验证 CMS 内容签名及 Apple provisioning-profile signer，信任锚必须与 macOS 系统根库中的 Apple Root CA 精确匹配；证书链检查使用本地证书和离线撤销缓存，不请求 Apple 账户。报告区分脚本的 CMS 字段/签名检查与 root 已确认的官方页面来源证据，不声称脚本独立观察过该页面。若发现显式 PPQ 字段，会如实记录；矛盾的 false 值会停止重签。

```sh
python3 MobileAutoFillDemo/Signing/resign_offline.py \
  --app 'build/ios-keyboard-20261111/final-signed-payload/Payload/小贴填充演示.app' \
  --output 'build/ios-keyboard-20261111/offline-signed-payload/Payload/小贴填充演示.app' \
  --profiles-dir '离线描述文件目录' \
  --signing-certificate '现有 ExportOptions 中的 40 位证书 SHA-1' \
  --device-name '本人已连接 iPhone 的完整名称'
```

输出路径和对应 `offline-signing-verification.json` 必须尚不存在。设备名只用于内部选择，UDID 仅在内存中与 profile 匹配，不写报告或日志。设备需已配对、可连接，便于确认实际设备身份。

脚本从当前工程的 `App/App.entitlements`、`Extension/Provider.entitlements`、`Keyboard/Keyboard.entitlements` 读取目标权限，加入 App ID、team、development debug 和对应 keychain group。签名前逐项检查 profile 授权；先签两个扩展，再签主 App，禁用时间戳联网。签后核对权限精确一致、叶证书不变、完整签名有效、字典与许可文件存在。

输入 App 全程只读。输出只允许 executable 的签名部分、`_CodeSignature/` 和 `embedded.mobileprovision` 变化；另比较规范化 Mach-O 的实际代码/数据载荷以及其余所有文件。任一不符即停止并删除本次创建的不完整输出，保留输入 App 与输入 profiles。

报告只记录 device count、匹配布尔值、公开 App ID、证书指纹、profile 到期时间与校验结果，不含唯一设备标识。签名阶段若钥匙串要求授权，由用户在系统安全窗口自行完成；脚本不处理密码或安全窗口。

这份包用于当前设备的短期开发验收，到期后需更新描述文件并重签，不是 App Store 发行包。是否解决手机端在线验证问题，仍须后续安装及启动的实际结果确认。

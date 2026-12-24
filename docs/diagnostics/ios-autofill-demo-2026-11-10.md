# iPhone 文字自动填充可行性验证

用户批准制作最小 Demo。已实现独立 App 与 AutoFill 扩展，在 libin 编译、当前 Mac 静态核验/开发签名，并安装到用户已连接的 iPhone。签名私钥未离开当前 Mac；没有新增手机登记。

结果：**公开文字自动填充路线在本次 iOS 27.2 真机上可用。** 用户确认 Demo 自身、备忘录多行、Safari 网页输入框及微信草稿均可选卡并填入。

实际菜单路径是 **自动填充 → 密码 → 小贴**。这比最初设想的直接“小贴”入口多一层，不能仅凭 API 可用就判断体验一定优于切换输入法。普通文字最终通过系统插入，App 不需要成为用户输入法。

扩展只提供五条静态演示文字，没有真实历史库、CloudKit、网络业务、StoreKit、图片填入或密码管理。`ProvidesPasswords`、`ProvidesPasskeys`、`ProvidesOneTimeCodes` 均为 false；只有 `ProvidesTextToInsert` 为 true。非文字凭证回调拒绝，不伪造密码身份。

证据分类：

- 远端 Xcode archive 编译成功、13项源/资源指纹、开发签名有效、两份描述文件覆盖该手机及 AutoFill 能力、真机安装/启动：工具核验。
- 系统扩展启用、实际菜单路径、Demo/备忘录/Safari/微信插入成功与多行结果：用户手动真机反馈。
- 一张赶上切换动画的截图不作为验收证据，已丢弃；未保留其他 App 画面或真实密码。

工程与详细说明：[MobileAutoFillDemo](../../MobileAutoFillDemo/README.md)。本轮没有修改已正式送审的 Mac build 30，iOS Demo 也未上传 App Store。

# 沙盒 CloudKit 第三阶段（2026-11-05）

用户授权继续第三步：独立沙盒候选接入现有私人 CloudKit 容器，验证沙盒云访问和物理双机收发。保持正常版、正常区域 XiaotieSync-v2 和迁移快照不变；真实迁移来的 277 条记录默认不上传。

候选 ID dev.clipdeck.sandboxcheck 需独立 Apple Developer App ID、CloudKit/推送能力和匹配描述文件。复用 iCloud.dev.clipdeck.local 容器，默认候选区域 XiaotieSandbox-v1，禁止读取旧镜像迁移。自动验收只用额外的 XiaotieSandboxAcceptance-<run> 区域、独立资料库和明确标注的合成图文。

编译仅 libin，运行仅 libin/ding；私钥留当前 Mac 本地签名。现有描述文件只含当前 Mac 和 ding；如要在 libin 实际运行云签名 App，须用户确认登记该 Mac，不能拿本地双客户端代替物理双机通过。系统账户元数据提示两台使用相同 AccountID，仍须实际 CKContainer 账户可用性及匿名摘要一致性确认，不能凭缓存认定已登录。

验收顺序：sandbox + CloudKit 签名与隔离区域测试 → 两台账户可用且一致 → ding 主动上传图文/富文本/收藏分类、libin 自动收到 → libin 保留待发送修改后退出重开补传、ding 自动收到 → 删除传播 → 测试区清理与正常版恢复。暂缓自动发送用于确定性验证 outbox 持久化，不把它当作实际拔网/恢复网络验收。

不部署 Production schema、不提交商店、不迁移正常 App 的身份，不用测试模式隐式开启真实候选资料库的云同步同意。真实网络中断、睡眠及最终商店签名另列边界。

实施结果：已登记用户授权的 libin，创建候选 App ID 并生成两台测试机的描述文件。实际验收发现主动收取被 SDK 自动调度合并为空操作，候选改为由应用周期/推送明确调度引擎；修正后的自动发送、后台收取、重开补传和删除传播均通过。测试区及订阅已清理，真实资料保留且未开启同步。完整证据见 [第三阶段报告](../diagnostics/sandbox-cloud-2026-11-05.md)。

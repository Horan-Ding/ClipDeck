# 正式商店构建与 Production 迁移（2026-11-05）

用户授权本轮先做发行准备 1/2：正式商店包、归档/上传校验，以及 Production CloudKit 与旧资料迁移验证。此轮不提交 App Review、不启用收费、不改正常版，不自动上传真实历史。编译/运行只在 libin/ding，本机仅管理签名私钥、证书、归档导出与包校验。

正式配置 AppStore：品牌小贴、ID dev.clipdeck.local、1.0.0 / build 26，启用沙盒和 Production CloudKit；编译条件 APP_STORE 排除候选验收入口和演示 CLI。创建正式分发证书/描述文件、installer 签名；无可用私钥时只在当前 Mac 生成，CSR 只含公钥，禁止把私钥发远端。先输出 unsigned universal xcarchive，再本机签名导出。

迁移范围由容器、环境、区域三者共同标识。开发环境的 CKSyncEngine 序列化、记录系统字段/ETag、区域/订阅状态和账号绑定不能用于 Production。切换前通过 Core Data 公开复制 API 保存完整本机快照（含外部附件与同步状态），然后在同一事务中绑定新身份、清除传输缓存、把已有文档放回待上传队列；记录 ID、附件、收藏分类、字段版本和删除标记保持保留。失败回滚，备份失败时不能继续。

同步同意按容器/环境绑定。旧 Development 同意可在 Development 内升级保留，但不能自动授权 Production 上传；正式版需重新明确同意。Production 禁止启动旧镜像 drain；未知容器切换及向旧环境回退先停止同步，原资料保持可恢复。

验收：本地状态迁移单元测试（已授权旧数据、环境同意、快照及外部附件、失败回滚、重复打开、反向切换保护）；ding 真实旧库只读克隆的离线完整性；合成资料在 Dev 上传形成真实服务端标签，再以 Production 签名包打开同一本机库，验证重建状态后的双机收发/删除。测试云区有固定前缀且单独清理。真实开发库、旧云区和正常进程不参与故障注入。

Production schema 仅从已核对的 Development schema 部署所需变更，不重置数据库、不删除已有生产字段。商店归档校验和真实上传校验分开记录；需要 App Store Connect 最小 App 记录或账户登录时，在制品已具体可检查后处理。后续公开政策、商店文案/定价/收款以及法律复核仍按原发布清单。

## 2026-11-06 验收检查点

- 远端 97 项测试、universal 发行归档及修复后的 Production 双机收发、暂停补发、删除同步通过；393 条真实旧资料的离线克隆迁移保留数据，真实历史未上传 Production。
- Production schema 已部署；专用 Development / Production 测试云区和订阅已清理，正常进程与云区保留。
- 正式分发证书及 Mac App Store profile 已生成，1.0.0 / 26 的签名 xcarchive 和 PKG 在 `build/app-store-20261105/distribution-fixed/`，签名/双架构/dSYM/权限预检通过。私钥保留当前 Mac 钥匙串，临时原始 PEM 已清理。
- App Store Connect 最小应用记录已创建。用户完成 Xcode 私钥授权后，Organizer 于 11月6日 14:01 显示 Validation succeeded / Validated，1.0.0 / 26 正式归档通过 Apple 校验。本轮 1/2 完成；未执行正式构建上传、提交 App Review 或启用销售。证据与后续材料清单见 `docs/diagnostics/app-store-production-2026-11-06.md`。

## 后续内购版本边界（2026-11-06）

用户授权新增 14 天非订阅试用和一次买断。商店候选已升 build 29；远端测试、本地 StoreKitTest 和 universal archive 通过，详见 `docs/diagnostics/commerce-2026-11-06.md`。此前 build 26 的正式签名及 Apple Validate 不覆盖此次新增代码。build 29 仍需正式内购商品配置、真实 Sandbox 验收、新签名包及服务端 Validate；没有自动提交审核。

# 正式归档与 Production 迁移准备（2026-11-05～06）

状态（11月6日 14:01 最终校验）：本轮授权的发行准备 1/2 已完成。正式分发证书、Mac App Store 描述文件、签名 xcarchive / PKG、本地制品复验，以及 Xcode Organizer 的 Apple 服务端 Validate App 均通过；Production schema、真实旧库离线副本和 Production 双机迁移/收发/暂停补发/删除传播通过。没有提交 App Review、启用销售或把真实剪贴板历史上传 Production。以下保留前次失败与恢复记录。

## 已完成的可检查结果

- AppStore scheme/configuration：小贴、dev.clipdeck.local、1.0.0 / build 26，Production CloudKit、沙盒、production 推送、Productivity 分类。编译条件 APP_STORE 排除候选验收、演示和诊断 CLI；资源包含 PrivacyInfo.xcprivacy（自有偏好使用 UserDefaults / CA92.1）。
- libin 上完整 universal archive 成功，本机只接收及读取制品；实际 Intel/Apple 芯片架构、正式环境、版本号、分类、隐私清单及四类测试参数缺席均预检通过。unsigned 归档位于 build/app-store-20261105/unsigned/小贴.xcarchive；报告为 reports/unsigned-preflight.json。
- 正式签名导出脚本 scripts/sign-app-store-archive.py 已准备，分离应用/installer 身份，要求显式商店描述文件、Production CloudKit/推送和同一团队签名，输出已签名 xcarchive 与 pkg。负向检查确认开发描述文件被拒绝，未生成冒充的商店包。
- 两个本机 RSA 私钥及公共 CSR 已生成，私钥目录权限 0700、文件 0600，没有传到远端或 Apple。供浏览器选择的公共 CSR 单独放在 build/app-store-20261105/csr/；并未上传私钥。
- CloudSyncIdentity 使用容器/环境/区域共同区分游标、区域与订阅状态；切换前复制完整 SQLite/外部附件及可导入恢复备份，再在单事务中清除旧系统字段/标签、账号绑定和传输状态，标记待上传。保留用户记录、附件、ID、文档版本与删除标记。
- 旧 Development 客户端可采用旧游标而不重新发送；Production 不自动沿用 Development 同意，需按容器/环境重新启用。Production 不执行旧 NSCloudKit 镜像 drain，未知来源/容器变更/反向切换保护会停止同步并保留本机浏览。
- libin 首轮 97 项测试：94 通过、3 项可选原生窗口测试跳过、0 失败，覆盖范围隔离、完整快照/外部 PNG 恢复、失败回滚、重复打开和重新同意。之后补齐了自动同步迁移备份的删除告知，以及合成 schema 全字段覆盖；最新源码应在连接恢复后重新测试、归档。

## 前次检查点的阻塞（已被下方恢复记录部分替代）

1. 应用分发与安装包分发证书：现有 Keychain 只有开发身份，尚未签发新证书/创建商店描述文件。已请求用户当场确认 Apple Distribution 与 Mac Installer Distribution；电脑操作工具把签发新凭证列为需当场确认的安全动作。待确认后才执行证书申请的最终 Continue。
2. CSR 上传：Chrome 文件接口要求 Allow access to file URLs，当前未开启。没有扩大扩展权限。可在 Apple 页通过系统选择框选择公共 CSR；本轮 native 尝试遇到用户正使用其他 Chrome 页面，没有操作其无关页面。CSR 尚未上传。
3. 办公室网络：libin 10.6.0.66 与 ding 10.6.0.72 均 SSH 超时，短超时重试也失败。真实旧库离线验证器和 Production 候选的新增编译/运行尚未执行；没有转而在用户当前 Mac 运行测试。
4. CloudKit Console：页面明确报告 Invalid or expired user session，已转到 Apple 官方登录表单并交由用户登录。未部署 Production schema、未重置或删除数据库。Xcode 的 cktool 可用，但没有现成 management token；没有新建额外管理凭证。
5. 没有向 App Store Connect 上传包、提交 Review、启用收费或填写金融资料。本地预检不是 Apple 服务端校验，也不能替代最终商店签名包复验。

## 恢复后顺序

1. 取回签发确认及 Apple 登录，上传两个公共 CSR，签发、下载并导入对应证书/本机私钥；核对公钥匹配和团队身份，再清理临时 PEM。生成 dev.clipdeck.local 的 Mac App Store Connect 描述文件。保持正常版证书及描述文件不变。
2. 恢复 SSH 后同步源码并重跑测试与 AppStore archive。编译 scripts/build-production-clone-validation.sh，在 ding 的只读快照副本上验证真实数据、删除标记、旧标签清理与备份恢复，不让验证器连接 CloudKit。
3. 用 SandboxCloudCandidate 与现有开发 profile 形成合成 Development 资料和真实服务器标签。seed 现在覆盖 payload/thumbnail/OCR 区域/分类顺序全部 CKAsset 字段；部署前按 Configuration/CloudSchemaContract.json 核对 Development schema，避免可选字段漏部署。
4. 在 CloudKit Console 查看 schema 差异后部署必要 Production 变更，不执行 reset-schema。用 SandboxProductionCandidate 和同一开发 profile 的 Production entitlement，在相同测试本机库上验证安全切换及物理双机 Production 收发。真实历史只做离线副本核对，不自动上传。
5. 本机签名/打包并校验 installer、entitlements、dSYM 和最终参数排除；再通过 Apple 正式认证做上传校验，需要时处理 App Store Connect 最小应用记录。提交 Review 仍是后续独立步骤。

完整恢复过程继续遵守远端编译/测试、私钥留本机。所有自动备份都保存在用户私有目录；源码包不包含资料库、描述文件或签名私钥。上一次已验证的正常版没有在本轮被替换。

## 11月6日恢复与当前证据

- 网络恢复后，libin 最新测试 97 项（94 通过、3 可选窗口测试跳过、0 失败），日志 `build/production-migration-tests-fix.log`；AppStore universal archive 与 SandboxProductionCandidate 均重新构建成功。所有 Swift 编译/运行在远端。
- 本机导入 Apple Distribution 与 Mac Installer Distribution，团队均为 DWC76J37VD；证书、公共 CSR、本机私钥公钥相符。证书核对报告在 `build/app-store-20261105/reports/application-identity.json`、`installer-identity.json`，私钥未离开本机。
- 已生成并下载 `XiaoTie Mac App Store Production 20261106` 商店描述文件，UUID 96379218-2455-477e-afb9-36e64e20d3ff。授权显式 ID dev.clipdeck.local、指定容器、production 推送和本次分发证书，无开发设备限制。应用签名只选 Production，虽然描述文件允许两种 CloudKit 环境。
- CloudKit Console 已部署 Production schema；部署前核对七个自有字段及类型，部署后 XiaotieItem 有十三个字段（六个系统字段加七个自有字段）。原先只有 Users；新增类型和必要索引，不重置数据库。部署截图 `reports/production-schema-deployed.jpg`。
- ding 正常旧库的只读克隆完成离线迁移：393 条 / 45 图片、397 份旧服务端状态清零、记录和版本/删除标记全保留、恢复备份匹配、全部文档待上传。原数据没有连 Production。远端报告 `private/normal-clone-3-report.json`；首次克隆因缺少 history 选项失败，保留失败记录，没有通过改文件权限掩盖问题。
- 合成云测试 session `release-20261106-a` 使用专属区域。Development seed 含 3 条、1 图片、1 分类及全部可选 Asset 字段，产生四份真实服务端状态。首轮 Production 迁移在 ding macOS 26.1 失败：只读备份连接固定 query generation 时，Core Data 尝试插入 Z_METADATA 哨兵而触发 readonly database。失败后原资料和 Development 传输状态保留，未发送到 Production。
- 修复只针对已由 Core Data 复制且没有写者的私有备份快照：`readLegacy(... immutableSnapshot: true)` 不固定 query generation，保持只读；普通旧库导出仍固定快照，同时匹配 persistent history 选项。迁移测试新增恢复副本只读导出核对；libin 回归通过。
- 修复后的真实 Development→Production 切换成功：ding 3 条 / 1 图片 / 1 分类、pending 0，libin 全新 B 客户端从 0 自动收到相同资料约 30.88 秒。两端及 Development 的完整记录 digest 均为 `9207aa0a1f40ffc68c362a80c28b3d1e30cfcb0ed76d2a84bd8781323848ad99`。
- 反向补发验证：libin 暂停发送新增第 4 条，退出后 pending 1；ding 只读计数仍为 3。libin 重开 resume 后 pending 0，ding 自动到 4，两端完整 digest `22a7652c76df89f385f4041794320b130d5a7923e627c2bc06824665304dd377`。watch 共 61 秒包括人为暂停时间，不能当作上传后的延迟；也不能认定接收由 APNs 单独触发。
- 对应脱敏 JSON 在 `build/app-store-20261105/reports/production-validation/`。原失败报告保留在无 fixed 前缀的文件中。
- 用户完成钥匙串授权后，正式归档及 PKG 签名成功，输出 `build/app-store-20261105/distribution-fixed/`；本机严格签名校验、Production entitlements、双架构、二进制/dSYM UUID 匹配、测试参数排除均通过。PKG 使用同团队 Mac Installer Distribution 和可信时间戳。`pkgutil` 将这类商店证书的状态显示为 Apple (Development)，不能把该状态字符串误判成开发设备 profile；已按实际证书身份和商店描述文件复核。报告 `distribution-fixed/signed-preflight.json`。

- 删除验证通过：ding 从 4 条 / 1 分类删除至 0，pending 0；libin 自动接收到 0，watch 耗时 30.55 秒，两端空库 digest 一致。删除操作也按设计清理了合成库的环境迁移备份。
- Development 与 Production 的 `XiaotieSandboxAcceptance-release-20261106-a` 专用区域及精确匹配订阅均清理成功，报告 `development-cleanup-ding.json` / `production-cleanup-ding.json`。正常区域未参与清理；没有删除真实云资料。
- 两机固定候选路径恢复修复后的 Production 候选并保持关闭；旧候选制品移回专用测试工作目录。ding 正常版进程仍为 85323，未替换。

## 11月6日正式签名与服务端校验进度

- 小贴 1.0.0 / 26 的签名安装包为 `build/app-store-20261105/distribution-fixed/小贴-1.0.0.pkg`，SHA256 `f52ec809abdd36b32e74d2d3265393f964bc4007ecc3cd2a67ec6cdadd82d785`。本地原始 PEM 临时文件在两个身份均成功签名后清理，私钥保留登录钥匙串，没有导出到远端。
- Xcode Organizer 识别 macOS App Archive、正确团队、ID 和双架构。通过 Validate App → Custom 创建所需 App Store Connect 应用记录，名称“小贴”、ID/SKU dev.clipdeck.local、主要语言简体中文；无销售/审核提交。
- 自定义校验固定 1.0.0 / 26，取消自动管理版本号。Xcode 初次未更新导入后的 installer 私钥缓存，尽管 productbuild 已成功使用；取消校验并重启 Xcode 后识别成功。手动选择本次 Mac Installer Distribution 和 XiaoTie Mac App Store Production 20261106 profile 后，进入 Preparing app for distribution。Apple 服务端结果待完成，不能以本地签名校验代替。

- 本地正式签名已完成；Xcode Validate 的独立 codesign 再次停在私钥签名调用。没有改钥匙串 ACL、导出密码或自动操作 SecurityAgent；已请用户允许此次系统提示。当前准备阶段截图 `reports/xcode-validation-signing.jpg`，没有宣称 Apple 校验通过。

## 最终结果：Apple 发行校验通过（11月6日 14:01）

- 用户允许 Xcode 独立签名调用后，Organizer 对小贴 1.0.0 / 26 显示 **Validation succeeded**；Submission Status 为 **Validated**，Build Number 为 **26**。界面确认 Bundle ID dev.clipdeck.local、团队 haoran ding 和 Intel / Apple silicon 架构。权威截图：`build/app-store-20261105/reports/apple-validation-succeeded.jpg`。
- 本轮 Validate App 使用同一份正式归档，并由 Xcode 以本机 Apple Distribution、Mac Installer Distribution 和正式商店 profile 重新准备签名包。该结果证明归档通过 Apple 校验；不要把原手工生成的 PKG 字节哈希与 Xcode 内部重新打包的字节哈希混同。
- 手工签名归档及安装包在 `build/app-store-20261105/distribution-fixed/`，对应 `signed-preflight.json` 与 `package-signature.txt` 保留。安装包 SHA256 见上文。
- 完成的发布准备范围：正式归档/签名/服务端校验，以及 Production schema/安全迁移/双机同步验收。Validate 并非上传正式构建、提交 App Review 或商店获批；没有执行后续发布动作。
- 下一阶段为商店资料（截图、介绍、隐私政策公开地址和隐私标签、年龄分级、审核说明）、收费/税务/银行资料及最终提交前复核。新协议和财务资料仍由用户处理；审核提交需后续明确指令。

## 后续付费功能（build 29）

在上述 build 26 校验后，用户授权新增 14 天试用和买断。build 29 已完成代码、远端回归、本地 Apple StoreKitTest 和 universal 归档；原 build 26 的服务端校验结果仅覆盖原版本。新增内购的上线门槛及证据见 `commerce-2026-11-06.md`，未进行正式商品配置或审核提交。

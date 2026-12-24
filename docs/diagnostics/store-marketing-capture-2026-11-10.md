# 小贴商店截图验收（2026-11-10）

四张最终候选商店图已在 ding 的独立程序中生成并取回，逐张视觉检查通过。没有上传 Apple；不代表真实 Sandbox 交易通过。

## 制品与来源

- libin 编译目录：`~/codex-workspaces/xiaotie-marketing-20261109`。
- ding 独立程序：`~/codex-workspaces/xiaotie-marketing-20261109/capture-sck-20261110`；该次运行以退出码 0 正常结束，截图窗口已关闭。
- ding 输出：`~/codex-workspaces/xiaotie-marketing-20261109/capture-sck-20261110-attempt-1`。
- 本机成品目录：`build/store-release-20261110/marketing/capture-sck-20261110-attempt-1/`。
- 本机原始源图、运行日志及哈希：同级的 `capture-sck-20261110-attempt-1-diagnostics/`、`.log`、`.sha256`。
- 本机编译证据：`build/store-release-20261110/marketing/build/StoreMarketing/` 内的 `build.log`、`source.sha256` 和 `capture`。

源码及编译链没有为本次成功修改业务代码。`StoreMarketingCapture.swift` 的 SHA256 为 `d264c085d5d653d6925229d611e59a5f562f2f747e7f34c64f372c8eb5f25a8c`；`capture-store-marketing.sh` 为 `5fc151c7c2ab68b8ce6258fa41ceefe375b376e63c1fe9080044bad46600e9c3`。从 libin 取回的完整编译源码清单在本机执行 SHA256 逐项比对，全部一致。

libin 编译、取回本机、部署 ding 三处二进制 SHA256 均为 `a888f6a3c2206c4211c6ec5f8eb6d81da8b124811fa0dee994fa0f8722fd463e`。制品为 arm64、目标 macOS 14.0；仅 linker ad-hoc 签名，没有使用或传输签名私钥。本机只接收、存储及静态检查，未编译或运行程序。

## 捕获范围与检查

ding 为 macOS 26.1，运行前确认 console session 已登录，未见锁屏标记。本次成功走 macOS 14.4+ 的 `SCShareableContent.currentProcess` / `SCScreenshotManager.captureImage` 路径，按本进程 PID 与窗口号匹配；未枚举或捕获桌面及其他程序，未申请全局屏幕录制权限。

使用生产 `ShelfView`、`ShelfMaterial`、`PrivacySettingsView` 与自有合成内存资料。不调用 `AppController.start()`，不启动剪贴板监听或全局快捷键，不启用 CloudKit；购买状态是仅供画面的合成已解锁状态，购买/恢复直接拒绝。未触碰正常小贴、真实剪贴板或用户云端历史。

四张源图均为 2560×1600，源采样值覆盖 0…255；经过 RGB 输出的四张最终 PNG 由 `sips` 静态确认均为 2560×1600、`hasAlpha: no`。取回后的最终图片 SHA256 与 ding 清单一致。逐张查看结果如下：

| 文件 | 视觉结果 | SHA256 |
| --- | --- | --- |
| `01-history.png` | 图文卡片、产品图标与分类清晰；右端卡片属于真实横向列表的滚动裁剪。 | `be4052d3c19a4f1a6065c38bd86146b2d35b00aeda836187ce135024ac641e49` |
| `02-search.png` | “灵感”查询及三条高亮结果正常；快捷键和辅助功能权限说明清晰。 | `24f274d937dc663012c1c82877597846d7ff7e2fd65f68a61a452bc29c904ea0` |
| `03-layout.png` | 居中列表、选择状态与工具栏正常；底部条目按真实列表视口裁剪。 | `9167061e84f8f1de83bdda53fa57e78e46658bcca4ee7fa8e95b23d7ac31b704` |
| `04-privacy.png` | 真实隐私设置中的授权、删除及排除应用可读；未显示真实账号或私人资料。 | `70e5757f70f40ec958ab5b722b99dff42e844b23e96e5892f99e5cba83822099` |

最终上传范围仅限成品目录内 `capture-report.json` 列出的这四张 PNG。源诊断图、日志、二进制、归档和哈希记录不作为商店截图上传。旧 `cacheDisplay` 的空白失败图及旧二进制均原样保留，没有用旧制品代替本次验证。

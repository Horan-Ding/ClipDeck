# 小贴官网版授权

官网版首次打开后本机试用 7 天。首次激活和换机恢复都用 Apple 核实当前 iCloud 账号。试用到期后，用户仍可查看、搜索、手动复制、导出和删除历史。有效的付费授权在 App 启动时联网查询，运行期间约每五分钟复验。当前运行会话在短时断网时最多沿用 24 小时的上次成功结果。切换 iCloud 账号会清除该结果。商店构建继续使用 StoreKit。

## 云函数

将 `server.py` 和 `requirements.txt` 中的依赖打包在同一 ZIP 根目录。香港 FC Web 函数使用 Debian 12、Python 3.13，运行 `python3 -u server.py`，监听 `9000`。`GET /healthz` 验证程序初始化。上线验收应另外运行发码、兑码、恢复和撤销，确认表格存储实际可用。

| 服务端环境变量 | 用途 |
| --- | --- |
| `XIAOTIE_CK_CONTAINER` | 授权身份验证使用的 CloudKit 容器 |
| `XIAOTIE_CK_ENVIRONMENT` | `development` 或 `production` |
| `XIAOTIE_CK_API_TOKEN` | 对应容器与环境的客户端 API token |
| `XIAOTIE_CK_ORIGIN` | CloudKit API token 允许的来源，默认为 `https://license.jisuibenxin.com` |
| `XIAOTIE_OTS_INSTANCE` | `xiaotie-license` |
| `XIAOTIE_OTS_ENDPOINT` | 表格存储绑定到函数 VPC 后，控制台显示的专用访问地址 |
| `XIAOTIE_OTS_TABLE` | `DirectLicense` |
| `XIAOTIE_LICENSE_HMAC_KEY` | 至少 32 个随机字节，以十六进制配置。已有授权使用后需保留此值 |
| `XIAOTIE_LICENSE_MODE` | `signed`（默认）用于后台发码与撤销，`public` 用于官网 App 兑码与恢复 |
| `XIAOTIE_LICENSE_ADMIN_TOKEN` | 仅管理函数需要，建议用 32 个随机字节生成 |

FC 使用函数角色提供的临时凭据 `ALIBABA_CLOUD_ACCESS_KEY_ID`、`ALIBABA_CLOUD_ACCESS_KEY_SECRET`、`ALIBABA_CLOUD_SECURITY_TOKEN`。角色只需要对香港实例的 `DirectLicense` 表执行 `ots:GetRow`、`ots:GetRange`、`ots:PutRow`、`ots:UpdateRow`。该表以字符串 `license_id` 为主键、允许更新、数据长期保留。香港开发联调的函数与表格存储使用同一 VPC。保留函数的 CloudKit 公网出站能力用于 Apple 身份验证。旧的 CloudKit 服务端私钥及密钥 ID 可从函数环境移除。

授权记录与按账号查找的索引行使用不同主键前缀。服务端只持久化激活码和 Apple 账号标识的 HMAC。绑定前先写入索引行，再按授权记录的 `revision` 条件写入。恢复时重新核验授权记录的状态和绑定账号，未赢得绑定竞争的索引行无法授予权益。

后台管理员应保存 `issue` 返回的 `licenseId` 以便撤销。服务的管理令牌通过 `X-Xiaotie-Admin-Token` 传入，方便与 FC 网关的签名认证并用。可在允许调用的管理端运行 `python3 admin.py <HTTPS根地址> issue <订单号>` 或 `python3 admin.py <HTTPS根地址> revoke <licenseId>`。脚本会在终端询问管理令牌。签名认证的触发器还需要另行通过 FC 网关认证，例如用控制台或 OpenAPI 调用验收。

## 客户端兑换入口

为官网 App 单独配置一个使用 `public` 模式的 Web 函数。它与签名认证的后台函数使用相同的授权表、CloudKit 环境与 HMAC 密钥，客户端通过 HTTPS 调用 `/v1/redeem` 和 `/v1/restore`。两个请求都需要 Apple 核验当前账号。公开函数没有发码和撤销入口，也不需要管理令牌。使用网关或前置代理给兑换和恢复设定独立的请求速率限制。

真机联调需要客户端能直接调用的 HTTPS 地址。现有 `xiaotie-license` 签名认证触发器用于后台管理，不适合作为 App 的授权地址。用真实账号验证之前先核对两个函数指向同一个授权环境，避免测试码进入发行环境。

## 官网构建

`scripts/build-direct-app.sh` 默认构建启用授权的官网发行版。设置 `XIAOTIE_LICENSE_CONTAINER`、`XIAOTIE_LICENSE_API_TOKEN`、`XIAOTIE_LICENSE_ENDPOINT`、`XIAOTIE_DIRECT_PROVISIONING_PROFILE` 和 `XIAOTIE_DEVELOPER_ID_IDENTITY`。描述文件需要允许授权容器和剪贴板同步容器两者，后者通过 `XIAOTIE_CLIPBOARD_CONTAINER` 指定，默认为 `iCloud.dev.clipdeck.local`。应用只内置 CloudKit 客户端 API token。管理令牌及 HMAC 密钥保留在服务端。

显式设置 `XIAOTIE_DIRECT_LICENSE_BUILD=candidate` 可构建授权预览。预览使用独立的资料库和钥匙串条目，可以检查 7 天试用与兑换界面。使用正式签名和 HTTPS 入口验证真实 iCloud 兑换。

联调时验证新装开始试用、试用结束、有效码兑码、并发兑码、同账号换机恢复、换账号和撤销。正式官网发行包需要完成 Developer ID 签名与公证。官网授权隐私说明随发布更新。

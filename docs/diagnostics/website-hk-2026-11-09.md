# 香港 OSS 单域名目录改造（2026-11-09）

用户已把 hk.jisuibenxin.com 绑定到香港 OSS，要求改成单 Bucket 目录并提供 HTTPS 证书，由用户自行上传。当前网站目录已完成；用户同意 CA 协议并添加 DNS TXT 后，正式 TLS 证书已签发且完成本机验证，尚未安装到 OSS。

## 目录改造与交付

- 默认 hosting.layout 改为 single，主机 hk.jisuibenxin.com，产品前缀 /xiaotie。
- 交付 ZIP 第一层直接是 index.html、404.html、assets/、xiaotie/；不含 hub/、site/ 等包装目录，也不含任何证书/CSR/私钥。
- 主页、产品、支持、隐私、canonical、sitemap 和分享元数据统一到 HK 单域名。内部导航为同域路径，没有跳回待备案的主域名或旧产品子域名。
- 隐私和支持保留 .html 实际文件，同时提供目录 index.html；目录 URL 使用尾随斜杠，需在 OSS 开通子目录首页，文件 404 规则用 Redirect。
- 用户上传包：build/website-hk-20261109/hk-OSS网站.zip。上传步骤在同目录“上传步骤.txt”，明确将解压第一层直接上传根，不开放 Bucket 列表权限来掩盖缺少默认首页。
- 仍保留 --layout dual 为后续正式根域与产品子域部署使用，不破坏原方案。

## 验证

生成及检查在 libin 的 /Users/fenglibin/codex-workspaces/xiaotie-website-hk-20261109 执行。单域名 1 站/17 对象/10 HTML，双站回归 2 站/27 对象/13 HTML 均通过：链接、锚点、政策完整、路由文件和 Content-Type、ZIP 普通解压、排除 TLS 私有材料。

本机只接收并解压制品，逐对象核对 SHA256、首页及 assets 根路径、无旧域名与无证书私钥。报告 delivery-checks.json。

远端 HTTP 预览虽成功监听 loopback，但该机器自身请求报 EADDRNOTAVAIL / curl 连接失败；已确认不是 Python 代理环境导致，没有修改网络/防火墙，也未改代码补偿环境。网站样式未改，本轮浏览器/真实 HTTP 路由验证记为未验证，上传后仍需公网复查。临时预览和转发在收尾时停止。

## HTTPS 状态

本机现有 Aliyun CLI profile 是其他项目的 legacy-conversion-audit / dev，没有用于个人域名签发。本轮 oo 没有发现匹配的可直接签发连接，未连接不相关服务。

已在本机受限目录 build/https-hk-20261109 生成 RSA 2048 PKCS#1 私钥与仅含 hk.jisuibenxin.com 的公共 CSR，并验证公钥匹配。私钥未上传远端、未放入公开网站包、未输出聊天。

拟使用 Let's Encrypt，官方 ACME directory 返回订阅协议 LE-SA-v1.8-July-06-2026.pdf。已经请求用户同意协议和以公开邮箱注册，并说明需要 DNS TXT 所有权验证；收到确认前没有创建 CA 账户/证书订单，没有同意协议、没有生成假证书或关闭 TLS 校验。

当前只有 CSR 和私钥，不是已签发受信任证书。确认并完成 DNS 验证后，才能交付正式证书链与私钥；用户应在 OSS“证书托管”中配置，不能作为公开对象上传。

本轮没有上传 Bucket、改 DNS、安装证书或更新 App Store 正式网址。

## 后续完成：正式 TLS 签发

用户同意 Let’s Encrypt 当前协议并添加指定 TXT。系统解析器、dns15.hichina.com、dns16.hichina.com 三处均返回该订单期望值后，继续原 Certbot 会话并成功签发；未重新询问同一授权。拒绝了额外 EFF 营销邮件分享。

签发域名 hk.jisuibenxin.com，issuer Let's Encrypt YR2，有效至北京时间 2027-02-07 13:20:32。用 Certifi 的公开信任根核验证书链 OK，SAN 主机名匹配，证书/CSR/本机 RSA 2048 PKCS#1 私钥公钥完全一致，证书链包含中间证书。

证书包位于本机受限目录 build/https-hk-20261109，文件权限 0600，单独交付供用户填 OSS 证书托管；不包含 ACME 账户密钥/缓存或日志，不放在网站包内，私钥未打印或上传远端。使用 --csr 加手动 DNS 的此流程不会自动续期，已说明到期前需重签并替换。

尚未上传、安装或验证公网 HTTPS，不能以本机证书签发成功描述为 OSS 已生效。网站包仍由用户上传。

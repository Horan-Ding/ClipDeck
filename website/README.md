# 即随本心 · 春风不语的小作品

网站为纯 HTML/CSS/JavaScript。当前默认生成香港单域名布局：`hk.jisuibenxin.com` 根目录是作品合集，`/xiaotie/` 是小贴介绍，`/xiaotie/privacy/` 和 `/xiaotie/support/` 为隐私与支持。部署到 `jisuibenxin-hk` Bucket；所有上传对象必须来自生成的 object-metadata.json，凭证、证书和私钥不属于公开网站。

## 生成与验证

在 libin/ding 副本执行：

```sh
python3 scripts/build-website.py --layout single --host hk.jisuibenxin.com --output build/website-hk
python3 scripts/validate-website.py --directory build/website-hk
python3 scripts/preview-website.py --directory build/website-hk/site --port 18771
```

`build/website-hk/oss-upload.zip` 解压后第一层直接是 `index.html`、`assets/`、`xiaotie/`，没有包装目录。将这些内容直接上传 Bucket 根目录；完整设置步骤见 [OSS-HK-DEPLOY.txt](OSS-HK-DEPLOY.txt)。默认首页 `index.html`、404 页面 `404.html`，需开通子目录首页并使用 Redirect 文件 404 规则。另有 `.html` 实际文件地址，便于不依赖目录路由定位。

单域名包所有内部导航为同域路径，canonical、sitemap、分享元数据均指向香港域名；没有跳到尚未就绪的正式根域/产品子域名。所有对象和 HTTP Content-Type / Cache-Control / SHA256 见输出的 object-metadata.json。源代码不需要 npm、Node、第三方 Python 包或服务器 API。

## 以后切回正式域名

仍保留双站模式：

```sh
python3 scripts/build-website.py --layout dual --output build/website-dual
python3 scripts/validate-website.py --directory build/website-dual
```

双站输出 `hub/`、`xiaotie/` 两个独立根目录及 exact-objects/，接入主域名和产品子域名；原始说明见 [OSS-DEPLOY.txt](OSS-DEPLOY.txt)。不能把两个根文件夹原样上传到一个 Bucket 后，期待根 `/index.html` 和 `/assets/` 自动出现。

## 内容和状态

- 品牌“即随本心”、署名“春风不语”，提供者丁浩然，支持邮箱 netcasemail@163.com。
- 展示“小贴”和“照见己”两件作品。小贴当前明确为准备上架，没有假的商店下载按钮；照见己链接到已上线的 https://xinxianglab.com/，介绍依据该站实际内容，图标沿用该站自有图标。
- 引文“遇事不决，可问春风。春风不语，即随本心。”注明来自用户喜欢的小说《剑来》，纸页插画同时保留出处。
- 自有风纹/纸页/山景 SVG/CSS、项目自绘 App 图标及系统字体；不包含第三方字体、分析脚本、用户表单或账户服务器。
- 隐私正文来自 App 内 PrivacyPolicy.swift，完整保留十个段落，JavaScript 关闭也能阅读。
- 交互示意标明为演示素材，支持筛选和键盘切换；FAQ 使用原生 details。
- 上架后在 site.json 中把 product.status 设为 released，并填写真实 apps.apple.com HTTPS URL，再重新生成。真实备案号填入对应配置后再输出，不编造号码。

证书和私钥永远不属于网站包；它们通过 OSS 的证书托管配置。正式公网 HTTPS、页面类型和链接全部验证后，才能填写 App Store 的正式支持/隐私网址。

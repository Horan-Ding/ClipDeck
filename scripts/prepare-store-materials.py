#!/usr/bin/env python3
"""Prepare local, reviewable App Store text and static support pages; never publish."""
from pathlib import Path
import argparse, html, json, shutil
from urllib.parse import urlsplit
root = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output', type=Path, default=root/'build/store-materials-20261106')
args = parser.parse_args()
metadata = json.loads((root/'release/app-store/zh-Hans.json').read_text())
for key, limit in [('name',30),('subtitle',30)]:
    assert len(metadata['app'][key]) <= limit, key
for key, limit in [('promotionalText',170),('description',4000),('keywords',100)]:
    assert len(metadata[key]) <= limit, key
# Keep keywords within even the more conservative UTF-8 byte budget.
assert len(metadata['keywords'].encode()) <= 100
for product in metadata['inAppPurchases']:
    for locale in ['zh-Hans','en-US']:
        assert len(product[locale]['displayName']) <= 30
        assert len(product[locale]['description']) <= 45
assert metadata['app']['downloadPriceCNY']==0
assert {p['productID']:p['priceCNY'] for p in metadata['inAppPurchases']} == {
    'dev.clipdeck.local.trial14':0,'dev.clipdeck.local.lifetime':68}
urls={key:metadata['app'].get(key) for key in ['supportURL','privacyPolicyURL','marketingURL']}
for key,url in urls.items():
    if url: assert urlsplit(url).scheme=='https' and urlsplit(url).netloc, key
args.output.mkdir(parents=True,exist_ok=True)
(args.output/'metadata.json').write_text(json.dumps(metadata,ensure_ascii=False,indent=2)+'\n')
for key in ['promotionalText','keywords','description']:
    (args.output/(key+'.txt')).write_text(metadata[key]+'\n')
for filename in ['review-notes.txt','privacy-label-draft.txt','submission-checklist.txt','screenshot-plan.txt']:
    source=root/'release/app-store'/filename
    if source.is_file(): shutil.copyfile(source,args.output/filename)
site=args.output/'site';site.mkdir(exist_ok=True)
shutil.copyfile(root/'docs/privacy-policy.html',site/'privacy.html')
sections=[
 ('开始使用','启动后可从菜单栏打开小贴，或按 ⌘⇧V 呼出。首次阅读并同意记录说明后，才会保存之后的新复制内容。'),
 ('试用与购买','可在设置的“购买”页面主动开始 14 天免费完整试用。到期不自动扣费；一次购买永久解锁，无订阅。价格以 App 内和 Apple 购买确认页面为准。'),
 ('恢复购买','在 App Store 登录购买时的 Apple 账户，打开小贴的“购买”页面，点击“恢复购买”。恢复试用会保留原始开始时间。iCloud 账户与购买账户可能不同。'),
 ('到期后的历史','试用到期不会删除历史。仍可查看、搜索、复制、导出和删除；新增记录、导入、编辑整理和粘贴栈需要解锁。'),
 ('取用记录','回车复制并收起面板，回到原 App 后按 ⌘V 粘贴。也可以用 ⌘C 仅复制。'),
 ('iCloud 同步','在设备上登录 iCloud，并在小贴设置中单独同意启用同步，重启后生效。图文历史、收藏和分类可在相同 iCloud 账户的 Mac 间同步；文件卡片只保存引用。网络及 Apple 服务会影响同步时机。'),
 ('备份、暂停与删除','设置中可以导出完整备份、暂停记录、排除应用或全部删除。备份未加密，请妥善保管；需要删除云端记录时，请保持同步开启并等待删除传播完成。'),
 ('联系支持','请发邮件到 netcasemail@163.com，描述 macOS 版本、操作步骤和错误提示即可。请先遮盖截图中的敏感内容，无需提供密码、支付卡信息或整份剪贴板历史。')]
article='\n'.join('<section><h2>'+html.escape(title)+'</h2><p>'+html.escape(body)+'</p></section>' for title,body in sections)
page='''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>小贴使用支持</title><style>body{font:16px/1.8 system-ui,sans-serif;color:#193334;background:#f7faf8;margin:0}main{max-width:760px;margin:48px auto;padding:0 24px 64px}h1{font-size:32px;line-height:1.3}h2{font-size:21px;margin-top:32px}a{color:#166c62}nav{display:flex;gap:24px;flex-wrap:wrap}</style><main><h1>小贴使用支持</h1><p>让复制过的文字和图片，随时找回来。</p><nav><a href="privacy.html">隐私政策</a><a href="mailto:netcasemail@163.com">联系开发者</a></nav>'''+article+'<footer><p>© 2026 丁浩然 · 需要 macOS 14 或更新版本</p></footer></main></html>'
(site/'index.html').write_text(page)
(args.output/'status.json').write_text(json.dumps({'published':False,'appStoreSubmitted':False,
    'baseDownloadPriceCNY':0,'lifetimePriceCNY':68,'trialDays':14,
    'textLimitsPassed':True,'publicURLsConfigured':all(urls.values()),'publicURLs':urls,
    'backendURLsUpdated':metadata['websitePlan'].get('backendURLsUpdated',False)},indent=2)+'\n')
print('Prepared local App Store metadata and two static pages:',args.output)
print('Text field limits verified; nothing published or submitted.')

#!/usr/bin/env python3
"""Export the native policy text as standalone, offline HTML and Markdown."""
from pathlib import Path
import html, json, re
root = Path(__file__).resolve().parent.parent
source = (root / 'Sources/ClipDeck/PrivacyPolicy.swift').read_text()
rows = re.findall(r'\("((?:[^"\\]|\\.)*)",\s*"((?:[^"\\]|\\.)*)"\)', source)
sections = [(json.loads('"'+a+'"'), json.loads('"'+b+'"')) for a,b in rows]
assert len(sections) >= 8, 'Policy export must include all native sections'
markdown = '# 小贴隐私政策\n\n' + '\n\n'.join('## '+title+'\n\n'+body for title,body in sections) + '\n'
(root/'docs/privacy-policy.md').write_text(markdown)
article = '\n'.join('<section><h2>'+html.escape(title)+'</h2><p>'+html.escape(body)+'</p></section>' for title,body in sections)
page = '''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>小贴隐私政策</title><style>body{font:16px/1.8 system-ui,sans-serif;color:#193334;background:#f7faf8;margin:0}main{max-width:760px;margin:48px auto;padding:0 24px 64px}h1{font-size:32px}h2{font-size:21px;margin-top:32px}a{color:#166c62}</style><main><h1>小贴隐私政策</h1>''' + article + '<p><a href="mailto:netcasemail@163.com">联系开发者</a></p></main></html>'
(root/'docs/privacy-policy.html').write_text(page)
print('Exported privacy policy HTML and Markdown from native policy text')

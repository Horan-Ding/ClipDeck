#!/usr/bin/env python3
"""Build the personal product site and XiaoTie pages as OSS-ready static objects."""
from pathlib import Path
import argparse, hashlib, html, json, re, shutil, zipfile
from urllib.parse import urlparse
ROOT = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output', type=Path, default=ROOT/'build/website')
parser.add_argument('--layout', choices=['dual','single'])
parser.add_argument('--host', help='Hostname for a single-host OSS deployment')
args = parser.parse_args()
config = json.loads((ROOT/'website/site.json').read_text())
assert re.fullmatch(r'[a-z0-9.-]+', config['domain']) and '..' not in config['domain']
product = config['product']; domain = config['domain']; product_domain = product['subdomain']+'.'+domain
hosting=config.get('hosting',{})
layout=args.layout or hosting.get('layout','dual')
single_host=args.host or hosting.get('hostname','hk.'+domain)
assert re.fullmatch(r'[a-z0-9.-]+',single_host) and '..' not in single_host
product_path=hosting.get('productPath','/xiaotie').rstrip('/')
assert re.fullmatch(r'/[a-z0-9-]+',product_path)
primary_origin='https://'+(single_host if layout=='single' else domain)
product_origin=primary_origin+product_path if layout=='single' else 'https://'+product_domain
if product['status'] == 'released':
    assert urlparse(product['appStoreURL']).scheme=='https' and urlparse(product['appStoreURL']).hostname=='apps.apple.com'
policy_source = (ROOT/'Sources/ClipDeck/PrivacyPolicy.swift').read_text()
rows = re.findall(r'\("((?:[^"\\]|\\.)*)",\s*"((?:[^"\\]|\\.)*)"\)', policy_source)
policy = [(json.loads('"'+title+'"'),json.loads('"'+body+'"')) for title,body in rows]
assert len(policy) >= 10
updated = re.search(r'static let updated = "([0-9-]+)"', policy_source).group(1)
E = html.escape
PRICE = str(product['priceCNY']); TRIAL = str(product['trialDays'])
external_projects=config.get('externalProjects',[])
for project in external_projects:
    assert urlparse(project['url']).scheme=='https' and urlparse(project['url']).hostname
    assert re.fullmatch(r'[a-z0-9-]+\.svg',project['icon'])
asset_names = ['site.css','site.js','wind.svg','landscape.svg']+[project['icon'] for project in external_projects]
asset_versions={name:hashlib.sha256((ROOT/'website/assets'/name).read_bytes()).hexdigest()[:12] for name in ['site.css','site.js']}

class Pages:
    def __init__(self, preview=False):
        self.preview=preview
        self.hub='/' if preview or layout=='single' else 'https://'+domain+'/'
        self.product=product_path+'/' if preview or layout=='single' else 'https://'+product_domain+'/'
        self.prefix=product_path if preview or layout=='single' else ''
    def page(self, name): return self.prefix+'/'+name+('/' if layout=='single' else '')
    def header(self, is_product=False):
        nav = f'<a href="{self.hub}#works">全部作品</a><a href="{self.product}">小贴</a><a href="{self.page("support")}" class="optional-nav">使用支持</a>' if is_product else f'<a href="{self.hub}#works">作品</a><a href="{self.hub}#about">关于</a>'
        return f'''<a class="skip-link" href="#main">跳到正文</a><header class="site-header"><div class="wrap header-inner"><a class="wordmark" href="{self.hub}" aria-label="即随本心首页"><img src="/assets/wind.svg" alt="" width="34" height="34"><span>即随本心</span></a><nav class="site-nav" aria-label="主导航">{nav}<a class="nav-contact" href="mailto:{E(config['email'])}">联系 ↗</a></nav></div></header>'''
    def footer(self, is_product=False):
        links = f'<a href="{self.hub}">全部作品</a><a href="{self.page("privacy")}">隐私政策</a><a href="{self.page("support")}">使用支持</a>' if is_product else f'<a href="{self.product}">小贴</a><a href="mailto:{E(config["email"])}">联系春风不语 ↗</a>'
        filing=''
        if config.get('icpNumber'): filing=f'<p class="filing"><a href="https://beian.miit.gov.cn/" rel="noopener noreferrer">{E(config["icpNumber"])}</a></p>'
        police_url=config.get('policeRecordURL','')
        if config.get('policeRecordNumber'):
            assert urlparse(police_url).scheme=='https' and urlparse(police_url).hostname=='beian.mps.gov.cn'
            filing += f'<p class="filing"><a href="{E(police_url)}" rel="noopener noreferrer">{E(config["policeRecordNumber"])}</a></p>'
        if not is_product:
            links=''.join(f'<a href="{E(project["url"])}" target="_blank" rel="noopener noreferrer">{E(project["name"])} ↗</a>' for project in external_projects)+links
        return f'''<footer class="site-footer"><div class="wrap"><div class="footer-inner"><span>© {E(config['copyrightYear'])} {E(config['publisher'])} · 春风不语的小作品</span><nav class="footer-links" aria-label="页脚导航">{links}</nav></div>{filing}</div></footer>'''
    def frame(self,title,description,content,path='/',is_product=False):
        canonical=(product_origin if is_product else primary_origin)+path
        if layout=='single' and is_product and path not in ['/'] and not path.endswith('.html'): canonical+='/'
        return f'''<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>{E(title)}</title><meta name="description" content="{E(description)}"><meta name="theme-color" content="#f4f2e9"><meta name="color-scheme" content="light"><meta http-equiv="Content-Security-Policy" content="default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'none'"><meta name="referrer" content="strict-origin-when-cross-origin"><link rel="canonical" href="{canonical}"><meta property="og:type" content="website"><meta property="og:title" content="{E(title)}"><meta property="og:description" content="{E(description)}"><meta property="og:url" content="{canonical}"><link rel="icon" href="/assets/wind.svg" type="image/svg+xml"><link rel="stylesheet" href="/assets/site.css?v={asset_versions['site.css']}"><script src="/assets/site.js?v={asset_versions['site.js']}" defer></script></head><body>{self.header(is_product)}<main id="main">{content}</main>{self.footer(is_product)}</body></html>'''
    def cards(self, interactive=False):
        name='history-demo' if interactive else 'project-demo'
        tabs=''
        if interactive:
            tabs=f'''<div class="demo-tabs" role="tablist" aria-label="演示内容筛选"><button id="{name}-all" role="tab" aria-selected="true" aria-controls="{name}-panel" tabindex="0" data-filter="all">全部</button><button id="{name}-image" role="tab" aria-selected="false" aria-controls="{name}-panel" tabindex="-1" data-filter="image">图片</button><button id="{name}-text" role="tab" aria-selected="false" aria-controls="{name}-panel" tabindex="-1" data-filter="text">文字</button></div>'''
        panel_attr=f'role="tabpanel" id="{name}-panel" aria-labelledby="{name}-all"' if interactive else ''
        return f'''{tabs}<div class="mini-cards" {panel_attr}><article class="mini-card selected" data-demo-kind="text"><div class="card-label">文字</div><div class="card-body">留住每一次灵感。<br><br>有些想法稍纵即逝，<br>有些画面值得珍藏。</div><div class="card-foot">备忘录 · 刚刚</div></article><article class="mini-card image" data-demo-kind="image"><div class="card-label">图片</div><img src="/assets/landscape.svg" alt="暖色天空下的层叠青绿色山峦" width="480" height="360"><div class="card-foot">图片 · 今天</div></article><article class="mini-card code" data-demo-kind="text"><div class="card-label">灵感</div><div class="card-body">let ideas =<br>&nbsp;clipboard.history<br><br>keep(ideas)<br><br>// 留在手边</div><div class="card-foot">代码 · 今天</div></article></div>'''
    def home(self):
        external_cards=[]
        for project in external_projects:
            topics=''.join(f'<div class="observation-topic"><span>{i:02d}</span><strong>{E(topic)}</strong></div>' for i,topic in enumerate(project['topics'],1))
            headline='<br>'.join(E(line) for line in project['headline'].splitlines())
            external_cards.append(f'''<article class="featured featured--explore" aria-labelledby="explore-title">
              <div class="featured-copy"><div class="product-id"><img class="app-icon" src="/assets/{E(project['icon'])}" width="66" height="66" alt="{E(project['name'])}图标"><div><h3 id="explore-title">{E(project['name'])}</h3><p class="platform">{E(project['platform'])}</p></div></div>
              <h4>{headline}</h4><p>{E(project['description'])}<br><span class="status-pill status-pill--live">已上线</span></p><a class="text-link" href="{E(project['url'])}" target="_blank" rel="noopener noreferrer">去{E(project['name'])}看看 <span aria-hidden="true">↗</span><span class="sr-only">（在新标签页打开）</span></a></div>
              <div class="featured-visual exploration-visual"><div class="observation-notebook"><div class="observation-heading"><span>SELF EXPLORATION</span><span aria-hidden="true">✧</span></div><p class="observation-title">认识自己，<br>不急着下定义。</p><div class="observation-topics">{topics}</div><div class="observation-foot"><span>从一个问题，走近自己。</span><span aria-hidden="true">↗</span></div></div><p class="demo-caption">内容示意 · {E(project['name'])}</p></div>
            </article>''')
        content=f'''<div class="wrap">
          <section class="hero" aria-labelledby="home-title"><div><p class="eyebrow">春风不语 · 独立开发</p><h1 id="home-title">顺着本心，<br>做些<em>顺手</em>的东西。</h1><p class="hero-intro">把日常里的小想法，做成自己想用的东西。<br>这里是我的作品集，慢慢做，也慢慢添。</p><div class="actions"><a class="button" href="#works">看看作品 <span aria-hidden="true">↓</span></a><a class="text-link" href="#about">名字背后的那句话 ↗</a></div></div>
          <div class="hero-art" aria-label="小说《剑来》引文的纸页插画"><div class="orbit" aria-hidden="true"></div><svg class="wind-lines" viewBox="0 0 400 300" fill="none" aria-hidden="true"><path d="M10 190C90 60 230 260 390 90M0 220C100 90 240 290 400 120M30 150C120 20 210 210 370 50" stroke="#a8b99a" stroke-width="1"/></svg><div class="art-page"><span class="page-number">NOTE TO SELF / 001</span><div class="small-quote">春风不语，<br>即随本心。</div><span class="signature">《剑来》</span><span class="seal" aria-hidden="true">心</span></div><span class="art-caption">MADE WITH PATIENCE, AND A LITTLE CURIOSITY.</span></div></section>
          <section class="works" id="works" aria-labelledby="works-title"><div class="section-top"><div><p class="section-label">SELECTED WORKS</p><h2 id="works-title">把想法，慢慢做成作品。</h2></div><span class="section-count">作品 / {1+len(external_projects):02d}</span></div>
          <article class="featured"><div class="featured-copy"><div class="product-id"><img class="app-icon" src="/assets/xiaotie-icon.svg" width="66" height="66" alt="小贴图标"><div><h3>小贴</h3><p class="platform">macOS · 剪贴板历史</p></div></div><h4>复制过的，<br>随时找回来。</h4><p>文字、图片和灵感，收在随手可及的面板里。<br><span class="status-pill">{('已在 App Store 上架' if product['status']=='released' else '准备上架')}</span></p><a class="text-link" href="{self.product}">认识小贴 <span aria-hidden="true">↗</span></a></div><div class="featured-visual"><div class="mini-shelf"><div class="mini-toolbar"><i class="window-dot"></i><i class="window-dot"></i><i class="window-dot"></i><span class="mini-title">小贴</span><span class="mini-shortcut">⌘ ⇧ V</span></div><div class="mini-search">⌕ 搜索复制过的内容</div>{self.cards()}</div><p class="demo-caption">功能示意 · 展示内容为自有演示素材</p></div></article>
          {''.join(external_cards)}</section>
          <section class="about" id="about" aria-labelledby="about-title"><div><p class="section-label">A NOTE FROM THE MAKER</p><h2 id="about-title">没想好答案时，<br>就听听自己的。</h2></div><div><p>你好，我是春风不语。喜欢把想法变成能用的小东西，也喜欢让工具安静一点、顺手一点。</p><p>我喜欢小说《剑来》，也喜欢书里的这句话。网名“春风不语”和站名“即随本心”，都从这里来，也是留给自己的一句提醒：</p><blockquote class="literary-quote"><p class="quote">遇事不决，可问春风。<br>春风不语，即随本心。</p><cite>——《剑来》</cite></blockquote><div class="about-links"><a class="text-link" href="mailto:{E(config['email'])}">给我写封邮件 ↗</a><a class="text-link" href="#works">看看我的作品 ↗</a></div></div></section></div>'''
        names='、'.join(['小贴']+[project['name'] for project in external_projects])
        return self.frame('即随本心 · 春风不语的小作品',f'春风不语的个人作品集。顺着本心，做些喜欢的东西。作品包括{names}。',content)
    def product_home(self):
        direct_url = product.get('directDownloadURL', '')
        direct_ver = product.get('directVersion', '0.8.0')
        if product['status']=='released':
            direct_btn = f'<a class="button" href="{E(direct_url)}" rel="noopener noreferrer">下载官网版 v{E(direct_ver)}（支持直贴）↓</a>' if direct_url else ''
            store_btn = f'<a class="button secondary" href="{E(product["appStoreURL"])}" target="_blank" rel="noopener noreferrer">Mac App Store 获取 ↗</a>'
            action = direct_btn + store_btn
            status='官网版与 Mac App Store 均已发布'
            launch='官网版支持回车直接粘贴（7 天试用 + 兑换码买断）；商店版 14 天试用（Apple 内购）。Apple 芯片与 Intel 通用。'
        else:
            action='<a class="button" href="#pricing">了解试用与买断 <span aria-hidden="true">↓</span></a>'
            status='App Store 版本准备中'
            launch='正在准备上架，下载入口会在正式发布后开放。'
        features=[('01','留住文字，也留住画面。','保存复制过的文字、原始图片、链接和富文本。在本机识别图片文字，找内容时，记得一个词就够了。'),('02','少切几个窗口，<br>多留一点专注。','默认 ⌘⇧V 呼出，方向键选择，⌘← / → 切换分类。回车复制所选内容并收起面板，再在原 App 按 ⌘V 粘贴。'),('03','用你喜欢的方式收纳。','卡片或列表，上下左右贴边，列表还可居中显示。收藏常用内容，整理分类，编辑文字；需要依次粘贴时，把内容放进粘贴栈。'),('04','同步与记录，<br>都由你决定。','默认仅在本机保存。你可以单独启用私人 iCloud 同步，也能暂停记录、排除应用、调整保留期限、导出和删除。文件卡片同步引用，不上传原文件。')]
        feature_html=''.join(f'<div class="feature-row"><span class="feature-number">{number}</span><h3>{title}</h3><p>{text}</p></div>' for number,title,text in features)
        faq=[('需要注册小贴账户吗？','不需要。购买和恢复购买由 Apple 处理；可选 iCloud 同步使用设备登录的 iCloud 账户。购买账户与 iCloud 账户可以不同。'),('14 天试用到期，会自动扣费吗？','不会。你需要在 App 内主动开始试用，试用结束后自行决定是否买断，没有订阅或自动续费。'),('到期后，我的历史会被删除吗？','不会。仍可查看、搜索、复制、导出和删除已有记录。新增记录、导入、编辑整理与粘贴栈需要有效试用或永久解锁。'),('如何取用历史记录？','选中卡片后按回车复制并收起，再按 ⌘V 粘贴。后台记录剪贴板需在小贴内单独同意。')]
        content=f'''<div class="wrap"><section class="product-hero" aria-labelledby="product-title"><div class="product-heading"><img class="app-icon" src="/assets/xiaotie-icon.svg" width="76" height="76" alt="小贴图标"><span class="name">小贴</span></div><span class="status-pill">{status}</span><h1 id="product-title">复制过的文字和图片，<br>随时找回来。</h1><p class="hero-intro">一个安静、顺手的 macOS 剪贴板历史工具。<br>把用过的内容留在手边，把注意力留给正在做的事。</p><div class="actions">{action}<a class="button secondary" href="{self.page('support')}">使用支持 ↗</a></div><p class="launch-note">{launch}</p><div class="product-demo" data-demo-tabs><div class="mini-shelf"><div class="demo-top"><span class="demo-name">小贴 / 剪贴板历史</span><span class="mini-shortcut">⌘ ⇧ V</span></div><div class="mini-search">⌕ 搜索文字、图片或来源</div>{self.cards(True)}<div class="demo-bottom"><span data-demo-count aria-live="polite">3 条演示内容</span><span>← → 选择 · ↩ 粘贴 · esc 收起</span></div></div><p class="demo-caption">可点击标签切换的功能示意 · 非用户真实历史</p></div></section><section class="product-features" id="features" aria-label="小贴功能">{feature_html}</section><section class="pricing" id="pricing" aria-labelledby="pricing-title"><div><p class="section-label">TRY IT, AT YOUR OWN PACE</p><h2 id="pricing-title">先用 {TRIAL} 天，<br>喜欢再留下。</h2><p>免费完整试用需在 App 内主动开启，到期不自动扣费。<br>一次购买，永久解锁。没有订阅，也不催着你续费。</p></div><div class="price-box"><div class="price"><span aria-label="人民币">¥</span>{PRICE}<small>一次买断 · 永久解锁</small></div><p class="price-note">实际成交价以 App 内和 Apple 确认页面为准。</p><a class="text-link" href="{self.page('support')}#purchase">了解试用、恢复购买和到期规则 ↗</a></div></section><section class="faq" aria-labelledby="faq-title"><div><p class="section-label">BEFORE YOU START</p><h2 id="faq-title">还有一点，<br>你可能想知道。</h2><p class="small">需要 macOS {E(product['minimumMacOS'])} 或更新版本。<br>支持 Intel 和 Apple 芯片 Mac。</p><a class="text-link" href="{self.page('support')}">查看完整使用支持 ↗</a></div><div>{''.join('<details><summary>'+E(q)+'</summary><p>'+E(a)+'</p></details>' for q,a in faq)}</div></section></div>'''
        return self.frame('小贴 · 复制过的，随时找回来','原生 macOS 剪贴板历史工具。保存文字和图片，搜索、收藏、再次粘贴。14 天免费试用，一次买断，无订阅。',content,is_product=True)
    def support(self):
        sections=[
          ('start','开始使用',f'<ol><li>启动小贴，从菜单栏图标打开面板，或使用 <kbd>⌘⇧V</kbd>。</li><li>阅读记录说明。只有选择“同意并启用记录”，才开始保存之后的新复制内容。</li><li>前往“购买”页面主动开始 {TRIAL} 天试用或永久解锁，然后复制一段新文字试试看。</li></ol><p>如果快捷键被其他 App 占用，先用菜单栏打开，再到设置 → 快捷键调整。</p>'),
          ('purchase','试用、买断与恢复购买',f'<p>试用从 Apple 原始交易时间开始，持续 {TRIAL} × 24 小时，不会自动扣费或转为订阅。买断参考价为人民币 {PRICE} 元，实际价格以 App 内和 Apple 购买确认页为准。</p><p>换设备或重装后，请在 App Store 登录购买时的 Apple 账户，在小贴“购买”页面点“恢复购买”。恢复试用保留原始开始时间，不重新开始计时。首次开始试用、购买或恢复时需要可用网络，Apple 可能要求你验证账户。</p><p>如显示“等待批准”，在 Apple 批准前不会新增解锁。交易退款或撤销后，买断权益会移除；若试用仍有效，则保留剩余试用时间。</p>'),
          ('expired','试用到期后，已有内容怎么办？','<p>历史不会被删除，仍可查看、搜索、复制、拖出、导出与删除。停止新增记录、备份导入、编辑整理和粘贴栈；已有资料的 iCloud 收发与删除传播继续工作。</p><p>没有有效购买凭证时，先检查购买账户与网络，再恢复购买。仅离线读取已验证的权益依赖 Apple 的本机交易缓存，不保证第一次离线也能启用。</p>'),
          ('paste','从历史复制和粘贴','<p>回车或双击卡片会复制并收起面板。回到原 App 后按 <kbd>⌘V</kbd> 粘贴。</p><p>也可以用 <kbd>⌘C</kbd> 仅复制。使用粘贴栈时，先点「复制下一项」，再到目标 App 手动粘贴。</p>'),
          ('cloud','iCloud 同步','<p>在各台 Mac 登录相同 iCloud 账户，在小贴设置中单独阅读并同意启用同步，重启后生效。购买账户与 iCloud 账户可能不同，恢复购买不等于开启同步。</p><p>同步包含图文历史、来源、设备名称、收藏与分类。文件卡片只同步引用，不上传原文件；路径在其他 Mac 上可能不存在。网络、锁屏和 Apple 服务都可能影响同步时机。</p><p>关闭同步须重启才停止，不删除云端或本机副本。需要删除云端记录时，应保持同步开启、网络可用，并等待其他设备完成同步。</p>'),
          ('privacy','暂停、忽略应用与删除','<p>设置 → 隐私可撤回记录许可或增加忽略的应用。默认排除 1Password、钥匙串访问和已声明私密/临时的剪贴板内容，但不能保证识别所有密码和验证码。</p><p>“全部删除并停止记录”包括收藏、分类、附件、临时粘贴栈、撤销记录及应用自动创建的导入前和同步迁移备份。操作有单独确认，不能撤销；可另外勾选清空当前系统剪贴板。</p>'),
          ('backup','备份与迁移','<p>设置 → 备份可导出完整备份，包含历史、原始图片、富文本、分类和日常设置。备份未加密，请妥善保管。</p><p>导入会替换本机资料，并先自动备份。启用同步时需先关闭同步并重启再导入。手工导出的文件、系统备份和旧版历史备份需要另行管理；导入不会恢复购买许可或替你同意记录与同步。</p>'),
          ('contact','联系开发者',f'<p>请描述 macOS 版本、操作步骤和错误提示。截图里如有敏感内容，请先遮盖；无需提供密码、支付卡信息或整份剪贴板历史。</p><div class="contact-box"><p class="email">{E(config["email"])}</p><div class="contact-actions"><a class="text-link" href="mailto:{E(config["email"])}?subject=%E5%B0%8F%E8%B4%B4%E4%BD%BF%E7%94%A8%E5%8F%8D%E9%A6%88">发送使用反馈 ↗</a><button class="copy-button" type="button" data-copy-email="{E(config["email"])}">复制邮箱</button></div><span class="copy-status" role="status" data-copy-status></span></div>')]
        nav=''.join(f'<a href="#{key}">{title}</a>' for key,title,_ in sections)
        body=''.join(f'<section class="support-section" id="{key}"><h2>{title}</h2>{text}</section>' for key,title,text in sections)
        content=f'<div class="wrap"><div class="page-intro"><p class="breadcrumb"><a href="{self.product}">小贴</a> / 使用支持</p><h1>用得顺手，也用得明白。</h1><p>从第一次复制，到换一台 Mac。常见的问题，都放在这里。</p></div><div class="support-layout"><nav class="support-nav" aria-label="支持目录">{nav}<a href="{self.page("privacy")}">完整隐私政策 ↗</a></nav><div class="support-main">{body}</div></div></div>'
        return self.frame('小贴使用支持 · 即随本心','小贴的开始使用、试用买断、恢复购买、iCloud 同步、隐私删除、备份与联系支持。',content,'/support',True)
    def privacy(self):
        toc=''.join(f'<a href="#policy-{i}">{E(title)}</a>' for i,(title,_) in enumerate(policy,1))
        body=''.join(f'<section class="legal-section" id="policy-{i}"><h2>{i:02d} · {E(title)}</h2><p>{E(text)}</p></section>' for i,(title,text) in enumerate(policy,1))
        content=f'<div class="wrap"><div class="page-intro"><p class="breadcrumb"><a href="{self.product}">小贴</a> / 隐私政策</p><h1>小贴隐私政策</h1><p>更新于 {updated} · 提供者：{E(config["publisher"])}<br>这份政策与 App 内的完整政策保持一致。</p></div><div class="legal-layout"><nav class="legal-toc" aria-label="隐私政策目录">{toc}<a href="{self.page("support")}">使用支持 ↗</a></nav><div>{body}</div></div></div>'
        return self.frame('小贴隐私政策 · 即随本心','小贴处理剪贴板、购买、iCloud 同步、备份与删除的完整隐私说明。',content,'/privacy',True)
    def missing(self,is_product=False):
        dest=self.product if is_product else self.hub
        content=f'<div class="wrap"><section class="not-found"><p class="eyebrow">404 / LOST IN THE BREEZE</p><h1>这阵风，吹偏了一点。</h1><p>这个页面没有找到。回到首页，看看那些已经做好的小东西。</p><a class="button" href="{dest}">返回首页 ↗</a></section></div>'
        return self.frame('页面未找到 · 即随本心','页面不存在，请返回即随本心首页。',content,'/404.html',is_product)

out=args.output
out.mkdir(parents=True,exist_ok=True)
public=Pages(); preview=Pages(True)
def assets(dest):
    (dest/'assets').mkdir(parents=True,exist_ok=True)
    for name in asset_names: shutil.copyfile(ROOT/'website/assets'/name,dest/'assets'/name)
    shutil.copyfile(ROOT/'Assets/AppIcon.svg',dest/'assets/xiaotie-icon.svg')
def reset(name):
    target=out/name
    if target.exists(): shutil.rmtree(target)
    target.mkdir(parents=True)
    return target
preview_root=reset('preview');assets(preview_root)
(preview_root/'index.html').write_text(preview.home())
(preview_root/'404.html').write_text(preview.missing())
preview_product=preview_root/product_path.lstrip('/');preview_product.mkdir(parents=True)
(preview_product/'index.html').write_text(preview.product_home())
(preview_product/'404.html').write_text(preview.missing(True))
for name,method in [('privacy','privacy'),('support','support'),('private','privacy')]:
    data=getattr(preview,method)()
    (preview_product/name).write_text(data)
    (preview_product/(name+'.html')).write_text(data)
(preview_root/'robots.txt').write_text('User-agent: *\nDisallow: /\n')

def content_type(path):
    return {'html':'text/html; charset=utf-8','css':'text/css; charset=utf-8','js':'application/javascript; charset=utf-8','svg':'image/svg+xml','txt':'text/plain; charset=utf-8','xml':'application/xml; charset=utf-8'}.get(path.suffix.lstrip('.'),'text/html; charset=utf-8')
def sitemap(base,origin,paths):
    (base/'robots.txt').write_text('User-agent: *\nAllow: /\nSitemap: '+origin+'/sitemap.xml\n')
    locations=''.join('<url><loc>'+origin+path+'</loc></url>' for path in paths)
    (base/'sitemap.xml').write_text('<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'+locations+'</urlset>')

manifest=[]
if layout=='single':
    site=reset('site');assets(site)
    (site/'index.html').write_text(public.home())
    (site/'404.html').write_text(public.missing())
    product_root=site/product_path.lstrip('/');product_root.mkdir(parents=True)
    (product_root/'index.html').write_text(public.product_home())
    (product_root/'404.html').write_text(public.missing(True))
    for name,method in [('privacy','privacy'),('support','support'),('private','privacy')]:
        data=getattr(public,method)()
        (product_root/(name+'.html')).write_text(data)
        (product_root/name).mkdir()
        (product_root/name/'index.html').write_text(data)
    sitemap(site,primary_origin,['/',product_path+'/',product_path+'/privacy/',product_path+'/support/'])
    roots=['site'];hosts={single_host:'site'}
    deployment={'layout':'single','origin':primary_origin,'hosts':hosts,'root':'site','productPrefix':product_path,'deployed':False,'defaultIndex':'index.html','errorPage':'404.html','supportSubdirectoryIndex':True,'file404Rule':'Redirect','canonicalPrivacyURL':product_origin+'/privacy/','supportURL':product_origin+'/support/','privacyFallbackURL':product_origin+'/privacy.html','appStoreStatus':product['status'],'requiresMIMEHeaders':True}
    instructions=ROOT/'website/OSS-HK-DEPLOY.txt'
else:
    hub=reset('hub');assets(hub)
    product_root=reset('xiaotie');assets(product_root)
    exact=reset('exact-objects')/'xiaotie';exact.mkdir()
    (hub/'index.html').write_text(public.home());(hub/'404.html').write_text(public.missing())
    (product_root/'index.html').write_text(public.product_home());(product_root/'404.html').write_text(public.missing(True))
    for name,method in [('privacy','privacy'),('support','support'),('private','privacy')]:
        data=getattr(public,method)()
        (exact/name).write_text(data);(product_root/(name+'.html')).write_text(data)
        (product_root/name).mkdir();(product_root/name/'index.html').write_text(data)
    sitemap(hub,primary_origin,['/']);sitemap(product_root,product_origin,['/','/privacy','/support'])
    roots=['hub','xiaotie'];hosts={domain:'hub',product_domain:'xiaotie'}
    deployment={'layout':'dual','hosts':hosts,'origin':primary_origin,'productDomain':product_domain,'deployed':False,'hubRoot':'hub','productRoot':'xiaotie','defaultIndex':'index.html','errorPage':'404.html','canonicalPrivacyURL':product_origin+'/privacy','supportURL':product_origin+'/support','requiresMIMEHeaders':True}
    instructions=ROOT/'website/OSS-DEPLOY.txt'

for folder in roots:
    for path in sorted((out/folder).rglob('*')):
        if not path.is_file():continue
        key=str(path.relative_to(out/folder));kind=content_type(path)
        manifest.append({'site':folder,'key':key,'source':str(path.relative_to(out)),'contentType':kind,'cacheControl':'public, max-age=300' if kind.startswith('text/html') else 'public, max-age=3600','sha256':hashlib.sha256(path.read_bytes()).hexdigest()})
if layout=='dual':
    for route in ['privacy','support','private']:
        path=out/'exact-objects/xiaotie'/route
        manifest.append({'site':'xiaotie','key':route,'source':str(path.relative_to(out)),'contentType':'text/html; charset=utf-8','cacheControl':'public, max-age=300','sha256':hashlib.sha256(path.read_bytes()).hexdigest()})
(out/'object-metadata.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
(out/'deployment.json').write_text(json.dumps(deployment,ensure_ascii=False,indent=2)+'\n')
shutil.copyfile(instructions,out/'UPLOAD-STEPS.txt')
with zipfile.ZipFile(out/'oss-upload.zip','w',zipfile.ZIP_DEFLATED) as archive:
    if layout=='single':
        # The ZIP opens directly to index.html / assets / xiaotie. No wrapper folder.
        for item in manifest:archive.write(out/item['source'],item['key'])
    else:
        for item in manifest:archive.write(out/item['source'],item['source'])
        for name in ['object-metadata.json','deployment.json','UPLOAD-STEPS.txt']:archive.write(out/name,name)
print('Built OSS static website:',out,flush=True)
print('Layout:',layout,'Origin:',primary_origin,flush=True)
print('OSS package:',out/'oss-upload.zip',flush=True)
print('No deployment, DNS or App Store URL change performed.',flush=True)

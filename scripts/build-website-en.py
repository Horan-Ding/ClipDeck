#!/usr/bin/env python3
"""Build the overseas English static website for Pastelet (Cloudflare Workers Static Assets)."""
from pathlib import Path
import argparse
import hashlib
import html
import json
import re
import shutil
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output', type=Path, default=ROOT / 'build/website-en')
parser.add_argument('--host', help='Hostname for the overseas English site')
args = parser.parse_args()

config = json.loads((ROOT / 'website/site.json').read_text())
product = config['product']
host = args.host or product.get('overseasHost', 'pastelet.luxbitlabs.com')
assert re.fullmatch(r'[a-z0-9.-]+', host) and '..' not in host

origin = f'https://{host}'
brand = product.get('overseasBrand', 'Luxbit Labs')
brand_url = product.get('overseasBrandURL', 'https://luxbitlabs.com/')
email = product.get('overseasEmail', 'support@luxbitlabs.com')
app_name = product.get('englishName', 'Pastelet')
app_store_url = product.get('appStoreURL', 'https://apps.apple.com/app/id6831480984')
direct_download_url = product.get('directDownloadURL', '')
price_usd = str(product.get('priceUSD', '9.99'))
store_trial = str(product.get('trialDays', 14))
direct_trial = str(product.get('directTrialDays', 7))
min_macos = str(product.get('minimumMacOS', '14'))
copyright_year = str(config.get('copyrightYear', '2026'))

policy_source = (ROOT / 'Sources/ClipDeck/PrivacyPolicy.swift').read_text()
updated = re.search(r'static let updated = "([0-9-]+)"', policy_source).group(1)

E = html.escape
asset_names = ['site.css', 'site.js', 'wind.svg', 'landscape.svg']
asset_versions = {
    name: hashlib.sha256((ROOT / 'website/assets' / name).read_bytes()).hexdigest()[:12]
    for name in ['site.css', 'site.js']
}

PRIVACY_SECTIONS = [
    (
        'Recording Consent & Scope',
        'Before you explicitly choose "Agree and Enable Recording", Pastelet does not read or save new clipboard content. Once enabled, Pastelet records items you copy while running—including text, rich text, links, colors, original image data, and file references (references only, never uploading original files)—along with source app metadata and timestamps.'
    ),
    (
        'Local-First Storage',
        'All clipboard history, thumbnails, favorites, custom boards, tags, and search indexes are stored locally on your Mac using Core Data / SQLite. Pastelet does not run developer-operated analytics, tracking SDKs, ads, or user account servers.'
    ),
    (
        'Sensitive Apps & Concealed Content',
        'By default, Pastelet ignores common password managers (such as 1Password and Keychain Access) and skips clipboard items marked as concealed or transient by source apps. You can pause recording at any time or exclude additional apps in Settings. No automated filter can guarantee detection of every password or one-time code.'
    ),
    (
        'On-Device Image OCR & Local Processing',
        'Image text recognition uses Apple Vision entirely on your Mac. HTML and rich-text processing runs locally without creating hidden web views or loading remote resources.'
    ),
    (
        'Optional Private iCloud Sync',
        'iCloud sync is disabled by default and requires your separate consent and an app restart. When enabled, Pastelet syncs history, images, favorites, and boards solely through your private Apple CloudKit database via CKSyncEngine. Turning sync off requires a restart and does not delete existing cloud copies.'
    ),
    (
        'Trial, Purchase & Licensing',
        f'The Mac App Store edition uses Apple StoreKit for its {store_trial}-day free trial and ${price_usd} one-time lifetime unlock—no subscriptions, no auto-renewal, and no payment card data touches our servers. The Direct edition offers a {direct_trial}-day local trial stored in macOS Keychain; redeeming or restoring a Direct license key verifies your current iCloud account identity through Apple CloudKit and stores only keyed cryptographic hashes (HMAC) of the license code and account identifier on our license service.'
    ),
    (
        'Direct Paste (Direct Edition)',
        'The Direct edition includes an optional Direct Paste Helper that requests macOS Accessibility permission solely to deliver Command-V to your previous app after you press Return. It does not monitor keystrokes or transmit input anywhere. The Mac App Store edition runs inside App Sandbox without Accessibility permission and copies items for manual Command-V.'
    ),
    (
        'Full Backups & Import',
        'You can export or import complete .xiaotiebackup archives in Settings. Backup files contain your full copied history and original images unencrypted—please store them safely. Backups never include your recording consent, iCloud consent, or purchase credentials.'
    ),
    (
        'Deletion & Revoking Consent',
        'In Settings -> Privacy, you can withdraw recording consent at any time or run "Delete All and Stop Recording" (with confirmation). Full deletion removes all history, images, favorites, boards, Paste Stack items, undo history, and app-created pre-import backups. You may also opt to clear the current system clipboard.'
    ),
    (
        'Contact',
        f'Publisher: haoran ding ({brand}). For privacy questions or data inquiries, email {email}.'
    ),
]

TERMS_SECTIONS = [
    (
        'Acceptance of Terms',
        f'By downloading, installing, or using {app_name} (the "Software"), you agree to these Terms of Service. The Software is published by haoran ding ({brand}).'
    ),
    (
        'Merchant of Record & Checkout',
        f'Our order process for {app_name} Direct Edition is conducted by our online reseller Paddle.com. Paddle.com is the Merchant of Record for all Direct Edition orders, handles customer billing inquiries, sales tax/VAT collection, invoicing, and refunds. Mac App Store purchases are billed and processed by Apple.'
    ),
    (
        'License Grant & Scope',
        f'Purchasing a {app_name} Direct Edition lifetime license (${price_usd} one-time) grants you a personal, non-exclusive, non-transferable license to use {app_name} on macOS devices signed in to your Apple iCloud account. You may not redistribute, resell, reverse engineer, or share your license key with third parties.'
    ),
    (
        'Free Trial & Expiry Behavior',
        f'The Direct Edition includes a {direct_trial}-day free trial with no credit card required and no automatic charges. When a trial ends without an active license, your existing clipboard history remains readable, searchable, copyable, exportable, and deletable; capturing new clips, editing, organizing, and Paste Stack require an active license.'
    ),
    (
        'License Restoration & Revocation',
        'Direct Edition licenses are bound to your Apple iCloud account identity upon redemption so you can restore your license on another Mac signed in to the same iCloud account. Licenses refunded or obtained through fraud or chargeback may be revoked.'
    ),
    (
        'Updates & Compatibility',
        f'{app_name} requires macOS {min_macos} or later on Apple Silicon or Intel Macs. We provide bug fixes and compatibility updates on a best-effort basis without guaranteeing indefinite support for future macOS versions.'
    ),
    (
        'Disclaimer & Limitation of Liability',
        f'The Software is provided "as is" without warranties of any kind. To the maximum extent permitted by applicable law, {brand} shall not be liable for indirect, incidental, or consequential damages, including loss of clipboard data or unsaved work.'
    ),
    (
        'Contact',
        f'For questions regarding these Terms of Service or your license, contact {email}.'
    ),
]

REFUND_SECTIONS = [
    (
        '14-Day Refund Guarantee (Direct Edition)',
        f'If {app_name} Direct Edition does not fit your workflow, you may request a full refund within 14 calendar days of purchase—no hoops or complicated forms required.'
    ),
    (
        'How to Request a Refund',
        f'Direct Edition purchases are processed by Paddle.com (our Merchant of Record). You can request a refund directly through your Paddle order receipt link, or email {email} with your order number or purchase email and we will coordinate the refund promptly.'
    ),
    (
        'What Happens After a Refund',
        'Once a Direct Edition refund is approved, the associated license key is revoked and the app returns to read-only post-trial mode. Your existing local clipboard history on your Mac is never deleted automatically.'
    ),
    (
        'Mac App Store Purchases',
        'Purchases made through the Mac App Store are billed and managed directly by Apple. To request a refund for a Mac App Store purchase, please visit reportaproblem.apple.com and sign in with your Apple ID.'
    ),
    (
        'Need Help First?',
        f'If you ran into an issue with Direct Paste, macOS Accessibility permissions, or iCloud license activation, email {email} and we will be glad to help resolve it.'
    ),
]


def header():
    return (
        '<a class="skip-link" href="#main">Skip to content</a>'
        '<header class="site-header"><div class="wrap header-inner">'
        f'<a class="wordmark" href="/" aria-label="{E(app_name)} home">'
        '<img src="/assets/pastelet-icon.svg" alt="" width="34" height="34">'
        f'<span>{E(app_name)}</span></a>'
        '<nav class="site-nav" aria-label="Primary">'
        '<a href="/#features">Features</a>'
        '<a href="/#editions">Editions</a>'
        '<a href="/support/" class="optional-nav">Support</a>'
        '<a href="/privacy/" class="optional-nav">Privacy</a>'
        f'<a class="nav-contact" href="mailto:{E(email)}">Contact ↗</a>'
        '</nav></div></header>'
    )


def footer():
    return (
        '<footer class="site-footer"><div class="wrap"><div class="footer-inner">'
        f'<span>© {E(copyright_year)} {E(brand)} · {E(app_name)} for macOS</span>'
        '<nav class="footer-links" aria-label="Footer">'
        f'<a href="{E(brand_url)}" target="_blank" rel="noopener noreferrer">{E(brand)} ↗</a>'
        '<a href="/support/">Support</a>'
        '<a href="/privacy/">Privacy Policy</a>'
        '<a href="/terms/">Terms of Service</a>'
        '<a href="/refund/">Refund Policy</a>'
        '<a href="https://hk.jisuibenxin.com/xiaotie/" hreflang="zh-CN">中文版 ↗</a>'
        f'<a href="mailto:{E(email)}">{E(email)}</a>'
        '</nav></div></div></footer>'
    )


def frame(title, description, content, path='/'):
    canonical = origin + (path if path.endswith(('/', '.html')) else path + '/')
    return (
        f'<!doctype html><html lang="en"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        f'<title>{E(title)}</title>'
        f'<meta name="description" content="{E(description)}">'
        '<meta name="theme-color" content="#f4f2e9">'
        '<meta name="color-scheme" content="light">'
        '<meta http-equiv="Content-Security-Policy" content="default-src \'self\'; script-src \'self\'; style-src \'self\'; img-src \'self\' data:; font-src \'self\'; connect-src \'self\'; object-src \'none\'; base-uri \'self\'; form-action \'none\'">'
        '<meta name="referrer" content="strict-origin-when-cross-origin">'
        f'<link rel="canonical" href="{E(canonical)}">'
        '<link rel="alternate" hreflang="zh-Hans" href="https://hk.jisuibenxin.com/xiaotie/">'
        f'<link rel="alternate" hreflang="en" href="{E(canonical)}">'
        '<meta property="og:type" content="website">'
        f'<meta property="og:title" content="{E(title)}">'
        f'<meta property="og:description" content="{E(description)}">'
        f'<meta property="og:url" content="{E(canonical)}">'
        '<link rel="icon" href="/assets/pastelet-icon.svg" type="image/svg+xml">'
        f'<link rel="stylesheet" href="/assets/site.css?v={asset_versions["site.css"]}">'
        f'<script src="/assets/site.js?v={asset_versions["site.js"]}" defer></script>'
        f'</head><body>{header()}<main id="main">{content}</main>{footer()}</body></html>'
    )


def demo_cards():
    return (
        '<div class="demo-tabs" role="tablist" aria-label="Filter sample clips">'
        '<button id="history-demo-all" role="tab" aria-selected="true" aria-controls="history-demo-panel" tabindex="0" data-filter="all">All</button>'
        '<button id="history-demo-image" role="tab" aria-selected="false" aria-controls="history-demo-panel" tabindex="-1" data-filter="image">Images</button>'
        '<button id="history-demo-text" role="tab" aria-selected="false" aria-controls="history-demo-panel" tabindex="-1" data-filter="text">Text</button>'
        '</div>'
        '<div class="mini-cards" role="tabpanel" id="history-demo-panel" aria-labelledby="history-demo-all">'
        '<article class="mini-card selected" data-demo-kind="text">'
        '<div class="card-label">Text</div>'
        '<div class="card-body">Keep every useful snippet.<br><br>Notes, links, and drafts stay right where you can reach them.</div>'
        '<div class="card-foot">Notes · Just now</div></article>'
        '<article class="mini-card image" data-demo-kind="image">'
        '<div class="card-label">Image</div>'
        '<img src="/assets/landscape.svg" alt="Layered sage green hills under a warm sky" width="480" height="360">'
        '<div class="card-foot">Preview · Today</div></article>'
        '<article class="mini-card code" data-demo-kind="text">'
        '<div class="card-label">Code</div>'
        '<div class="card-body">let clips =<br>&nbsp;clipboard.history<br><br>paste(clips.first)<br><br>// Back in flow</div>'
        '<div class="card-foot">Xcode · Today</div></article>'
        '</div>'
    )


def home_page():
    if direct_download_url:
        direct_cta = f'<a class="button" href="{E(direct_download_url)}" rel="noopener noreferrer">Download Direct Edition (.dmg) ↓</a>'
        direct_card_cta = f'<a class="button" href="{E(direct_download_url)}" rel="noopener noreferrer">Download Direct Edition ↓</a>'
        direct_note = f'Universal binary (Apple Silicon & Intel) · macOS {E(min_macos)}+ · {E(direct_trial)}-day free trial.'
    else:
        direct_cta = '<a class="button secondary" href="#editions">Compare Editions ↓</a>'
        direct_card_cta = f'<a class="button secondary" href="mailto:{E(email)}?subject=Pastelet%20Direct%20Edition">Request Direct Build / License ↗</a>'
        direct_note = f'Notarized Direct Edition (.dmg) is being finalized — {E(direct_trial)}-day trial with Direct Paste.'

    features = [
        (
            '01',
            'Keep text and images intact.',
            'Captures plain text, rich text, links, colors, original image data, and file references. Built-in on-device Apple Vision OCR makes text inside screenshots searchable instantly.'
        ),
        (
            '02',
            'Fewer window switches,<br>more focus.',
            'Summon anywhere with ⌘⇧V, navigate with arrow keys, and switch boards with ⌘← / →. Press Return to reuse a clip immediately without breaking your typing flow.'
        ),
        (
            '03',
            'Organize it your way.',
            'Switch between horizontal cards, vertical edge panels, or a centered list. Pin favorites, sort custom boards, edit rich text inline, and queue multi-step pastes with Paste Stack.'
        ),
        (
            '04',
            'Local-first.<br>Private by design.',
            'Everything stays on your Mac by default. Opt in to private iCloud sync anytime, pause recording with one click, exclude password managers, export full backups, or wipe all history cleanly.'
        ),
    ]
    feature_html = ''.join(
        f'<div class="feature-row"><span class="feature-number">{num}</span><h3>{title}</h3><p>{body}</p></div>'
        for num, title, body in features
    )

    faq = [
        (
            'Do I need to create a Pastelet account?',
            'No. Mac App Store purchases and restores are handled by Apple. Direct Edition license activation verifies your existing iCloud account without a separate password or user profile.'
        ),
        (
            'Will the free trial auto-charge me?',
            f'Never. There are no subscriptions or automatic renewals. Try Pastelet free ({store_trial} days on Mac App Store, {direct_trial} days on Direct Edition), then unlock permanently with a single ${price_usd} purchase if you love it.'
        ),
        (
            'What happens to my history when the trial ends?',
            'Your history is never deleted or locked away. You can always browse, search, copy, drag out, export backups, and delete existing clips. Capturing new clips, editing, organizing, and Paste Stack require an active trial or lifetime unlock.'
        ),
        (
            'What is the difference between Direct Edition and Mac App Store Edition?',
            'Both share the same core clipboard engine, search, OCR, boards, backups, and optional private iCloud sync. Because Mac App Store apps run inside App Sandbox, Return copies the clip so you press ⌘V. The Direct Edition includes Direct Paste Helper for instant Return-to-paste into your previous app.'
        ),
    ]

    content = (
        '<div class="wrap">'
        '<section class="product-hero" aria-labelledby="product-title">'
        '<div class="product-heading">'
        '<img class="app-icon" src="/assets/pastelet-icon.svg" width="76" height="76" alt="Pastelet app icon">'
        f'<span class="name">{E(app_name)}</span></div>'
        '<span class="status-pill status-pill--live">Available for macOS 14+</span>'
        '<h1 id="product-title">Everything you copy,<br>right at hand.</h1>'
        '<p class="hero-intro">A quiet, native macOS clipboard history manager.<br>Keep text, images, and snippets within reach without breaking your flow.</p>'
        f'<div class="actions"><a class="button" href="{E(app_store_url)}" target="_blank" rel="noopener noreferrer">Get on Mac App Store ↗</a>{direct_cta}<a class="button secondary" href="/support/">Support ↗</a></div>'
        f'<p class="launch-note">Universal for Apple Silicon &amp; Intel · macOS {E(min_macos)}+ · One-time ${E(price_usd)} unlock, no subscription.</p>'
        '<div class="product-demo" data-demo-tabs><div class="mini-shelf">'
        f'<div class="demo-top"><span class="demo-name">{E(app_name)} / Clipboard History</span><span class="mini-shortcut">⌘ ⇧ V</span></div>'
        '<div class="mini-search">⌕ Search text, images, or source app</div>'
        f'{demo_cards()}'
        '<div class="demo-bottom"><span data-demo-count aria-live="polite">3 sample items</span><span>← → Select · ↩ Reuse · esc Close</span></div>'
        '</div><p class="demo-caption">Interactive preview · Sample items only</p></div>'
        '</section>'
        f'<section class="product-features" id="features" aria-label="Pastelet features">{feature_html}</section>'
        '<section id="editions" aria-labelledby="editions-title">'
        '<div class="section-top"><div><p class="section-label">TWO EDITIONS, ONE CORE</p><h2 id="editions-title">Choose how you install.</h2></div></div>'
        '<div class="editions">'
        '<article class="edition-card edition-card--highlight">'
        '<span class="status-pill status-pill--live">Mac App Store</span>'
        '<h3>Mac App Store Edition</h3>'
        f'<div class="edition-price">${E(price_usd)}<small>one-time · {E(store_trial)}-day free trial</small></div>'
        '<ul>'
        '<li>Automatic updates &amp; StoreKit purchase restore via Apple</li>'
        '<li>App Sandbox security; Return copies and dismisses, then press ⌘V</li>'
        '<li>Full history, Vision OCR, boards, Paste Stack &amp; optional private iCloud sync</li>'
        '</ul>'
        f'<div class="actions"><a class="button" href="{E(app_store_url)}" target="_blank" rel="noopener noreferrer">Get on Mac App Store ↗</a></div>'
        '</article>'
        '<article class="edition-card">'
        '<span class="status-pill">Direct Distribution</span>'
        '<h3>Direct Edition (with Direct Paste)</h3>'
        f'<div class="edition-price">${E(price_usd)}<small>one-time · {E(direct_trial)}-day free trial</small></div>'
        '<ul>'
        '<li>Includes Direct Paste Helper for instant Return-to-paste into your previous app</li>'
        '<li>One-time license key tied to your iCloud identity for easy Mac-to-Mac restore</li>'
        f'<li>{direct_note}</li>'
        '</ul>'
        f'<div class="actions">{direct_card_cta}</div>'
        '</article>'
        '</div></section>'
        '<section class="pricing" id="pricing" aria-labelledby="pricing-title">'
        '<div><p class="section-label">TRY IT AT YOUR OWN PACE</p>'
        '<h2>Try it first.<br>Pay once if it sticks.</h2>'
        '<p>No subscriptions, no dark patterns, and no automatic charges after your trial ends.<br>Unlock permanently once, and keep access to your history forever.</p></div>'
        f'<div class="price-box"><div class="price">${E(price_usd)}<small>one-time · lifetime unlock</small></div>'
        '<p class="price-note">Mac App Store displays your local currency price at checkout.</p>'
        '<a class="text-link" href="/support/#purchase">Read trial, restore &amp; expiry rules ↗</a></div>'
        '</section>'
        '<section class="faq" aria-labelledby="faq-title">'
        f'<div><p class="section-label">QUESTIONS</p><h2 id="faq-title">Good to know<br>before you start.</h2>'
        f'<p class="small">Requires macOS {E(min_macos)} or later.<br>Native SwiftUI &amp; AppKit for Apple Silicon and Intel Macs.</p>'
        '<a class="text-link" href="/support/">Read full support guide ↗</a></div>'
        f'<div>{"".join(f"<details><summary>{E(q)}</summary><p>{E(a)}</p></details>" for q, a in faq)}</div>'
        '</section></div>'
    )
    return frame(
        f'{app_name} — Native macOS Clipboard History Manager',
        f'Native macOS clipboard manager for text, images, OCR search, boards, and optional private iCloud sync. One-time ${price_usd} unlock, no subscription.',
        content,
        '/'
    )


def support_page():
    sections = [
        (
            'start',
            'Getting Started',
            '<ol>'
            f'<li>Launch {E(app_name)} from Applications. It runs quietly in your menu bar; summon the shelf anytime with <kbd>⌘⇧V</kbd>.</li>'
            '<li>Review the recording notice. Clipboard capture only begins after you click "Agree and Enable Recording".</li>'
            f'<li>Start your free trial ({E(store_trial)} days on Mac App Store, {E(direct_trial)} days on Direct Edition) and copy any text or image to see it appear.</li>'
            '</ol>'
            '<p>If <kbd>⌘⇧V</kbd> is already used by another app, open the shelf from the menu bar icon and customize your shortcut in Settings → Shortcuts.</p>'
        ),
        (
            'purchase',
            'Trial, Lifetime Unlock & Restore',
            f'<p><strong>Mac App Store Edition:</strong> Free {E(store_trial)}-day trial and ${E(price_usd)} one-time lifetime unlock handled by Apple StoreKit. On a new Mac, sign in with the same Apple Account in the App Store and click "Restore Purchases" in Settings → Purchase.</p>'
            f'<p><strong>Direct Edition:</strong> Starts a local {E(direct_trial)}-day trial on first launch. Enter your license key in Settings → License to unlock permanently. To restore on another Mac, sign in to the same iCloud account in System Settings and click "Restore License".</p>'
        ),
        (
            'expired',
            'After Trial Expiration',
            '<p>Your saved clipboard history is never deleted. You can still browse, search, copy, drag out, export backups, and delete existing items. Capturing new clips, importing backups, editing/organizing, and Paste Stack pause until unlocked.</p>'
        ),
        (
            'paste',
            'Copying & Direct Paste',
            '<p>In the Mac App Store edition, pressing Return or double-clicking a card copies it and dismisses the panel so you can press <kbd>⌘V</kbd> in your target app. Press <kbd>⌘C</kbd> to copy without closing.</p>'
            '<p>In the Direct Edition, granting Accessibility permission to Direct Paste Helper enables instant Return-to-paste directly into the previous app. Hold <kbd>⇧</kbd> + Return to paste as plain text.</p>'
        ),
        (
            'cloud',
            'Optional Private iCloud Sync',
            '<p>Sign in to the same iCloud account on each Mac, enable iCloud Sync in Settings, and restart the app. Sync uses only your private Apple CloudKit database via CKSyncEngine. File cards sync references only and never upload original files.</p>'
        ),
        (
            'privacy',
            'Pausing, Excluded Apps & Deletion',
            '<p>Visit Settings → Privacy to pause recording, add excluded apps, or run "Delete All and Stop Recording". Full deletion clears all clips, images, favorites, boards, Paste Stack items, and undo history.</p>'
        ),
        (
            'backup',
            'Backups & Migration',
            '<p>Export or import complete <code>.xiaotiebackup</code> archives in Settings → Backup. Backups include original images, rich text, boards, and preferences. Turn off iCloud sync and restart before importing a full archive.</p>'
        ),
        (
            'contact',
            'Contact Support',
            '<p>Include your macOS version, Pastelet edition (Mac App Store or Direct), and steps to reproduce. Please redact any sensitive clipboard text before sending screenshots.</p>'
            f'<div class="contact-box"><p class="email">{E(email)}</p>'
            f'<div class="contact-actions"><a class="text-link" href="mailto:{E(email)}?subject=Pastelet%20Support">Email Support ↗</a>'
            f'<button class="copy-button" type="button" data-copy-email="{E(email)}">Copy email</button></div>'
            '<span class="copy-status" role="status" data-copy-status></span></div>'
        ),
    ]
    nav = ''.join(f'<a href="#{k}">{E(t)}</a>' for k, t, _ in sections)
    body = ''.join(f'<section class="support-section" id="{k}"><h2>{E(t)}</h2>{b}</section>' for k, t, b in sections)
    content = (
        '<div class="wrap"><div class="page-intro">'
        f'<p class="breadcrumb"><a href="/">{E(app_name)}</a> / Support</p>'
        '<h1>Simple to use,<br>clear on every detail.</h1>'
        '<p>From your first copied snippet to restoring a license on a new Mac.</p></div>'
        f'<div class="support-layout"><nav class="support-nav" aria-label="Support sections">{nav}<a href="/privacy/">Privacy Policy ↗</a></nav>'
        f'<div class="support-main">{body}</div></div></div>'
    )
    return frame(
        f'{app_name} Support · {brand}',
        f'Getting started, trials, lifetime unlock, Direct Paste, private iCloud sync, backups, and support for {app_name}.',
        content,
        '/support/'
    )


def privacy_page():
    toc = ''.join(f'<a href="#policy-{i}">{E(title)}</a>' for i, (title, _) in enumerate(PRIVACY_SECTIONS, 1))
    body = ''.join(
        f'<section class="legal-section" id="policy-{i}"><h2>{i:02d} · {E(title)}</h2><p>{E(text)}</p></section>'
        for i, (title, text) in enumerate(PRIVACY_SECTIONS, 1)
    )
    content = (
        '<div class="wrap"><div class="page-intro">'
        f'<p class="breadcrumb"><a href="/">{E(app_name)}</a> / Privacy Policy</p>'
        f'<h1>{E(app_name)} Privacy Policy</h1>'
        f'<p>Updated {E(updated)} · Publisher: haoran ding ({E(brand)})<br>Local-first clipboard storage with zero tracking or developer account servers.</p></div>'
        f'<div class="legal-layout"><nav class="legal-toc" aria-label="Privacy sections">{toc}<a href="/support/">Support ↗</a></nav>'
        f'<div>{body}</div></div></div>'
    )
    return frame(
        f'{app_name} Privacy Policy · {brand}',
        f'How {app_name} handles clipboard history, on-device OCR, optional private iCloud sync, licensing, backups, and deletion.',
        content,
        '/privacy/'
    )


def terms_page():
    toc = ''.join(f'<a href="#terms-{i}">{E(title)}</a>' for i, (title, _) in enumerate(TERMS_SECTIONS, 1))
    body = ''.join(
        f'<section class="legal-section" id="terms-{i}"><h2>{i:02d} · {E(title)}</h2><p>{E(text)}</p></section>'
        for i, (title, text) in enumerate(TERMS_SECTIONS, 1)
    )
    content = (
        '<div class="wrap"><div class="page-intro">'
        f'<p class="breadcrumb"><a href="/">{E(app_name)}</a> / Terms of Service</p>'
        f'<h1>{E(app_name)} Terms of Service</h1>'
        f'<p>Updated {E(updated)} · Publisher: haoran ding ({E(brand)})<br>Clear licensing terms for {E(app_name)} Direct Edition (billed via Paddle.com) and Mac App Store Edition.</p></div>'
        f'<div class="legal-layout"><nav class="legal-toc" aria-label="Terms sections">{toc}<a href="/refund/">Refund Policy ↗</a><a href="/privacy/">Privacy Policy ↗</a></nav>'
        f'<div>{body}</div></div></div>'
    )
    return frame(
        f'{app_name} Terms of Service · {brand}',
        f'Terms of Service, Paddle.com Merchant of Record disclosure, license grant, and trial rules for {app_name}.',
        content,
        '/terms/'
    )


def refund_page():
    toc = ''.join(f'<a href="#refund-{i}">{E(title)}</a>' for i, (title, _) in enumerate(REFUND_SECTIONS, 1))
    body = ''.join(
        f'<section class="legal-section" id="refund-{i}"><h2>{i:02d} · {E(title)}</h2><p>{E(text)}</p></section>'
        for i, (title, text) in enumerate(REFUND_SECTIONS, 1)
    )
    content = (
        '<div class="wrap"><div class="page-intro">'
        f'<p class="breadcrumb"><a href="/">{E(app_name)}</a> / Refund Policy</p>'
        f'<h1>{E(app_name)} Refund Policy</h1>'
        f'<p>Updated {E(updated)} · 14-day full refund guarantee for Direct Edition purchases via Paddle.com.</p></div>'
        f'<div class="legal-layout"><nav class="legal-toc" aria-label="Refund sections">{toc}<a href="/terms/">Terms of Service ↗</a><a href="/support/">Support ↗</a></nav>'
        f'<div>{body}</div></div></div>'
    )
    return frame(
        f'{app_name} Refund Policy · {brand}',
        f'14-day refund policy for {app_name} Direct Edition (via Paddle.com) and Mac App Store purchases.',
        content,
        '/refund/'
    )


def missing_page():
    content = (
        '<div class="wrap"><section class="not-found">'
        '<p class="eyebrow">404 / NOT FOUND</p>'
        '<h1>Page not found.</h1>'
        f'<p>This page does not exist. Head back to {E(app_name)} home.</p>'
        '<a class="button" href="/">Back to Home ↗</a>'
        '</section></div>'
    )
    return frame(f'Page Not Found · {app_name}', 'The requested page could not be found.', content, '/404.html')


def content_type(path: Path) -> str:
    return {
        'html': 'text/html; charset=utf-8',
        'css': 'text/css; charset=utf-8',
        'js': 'application/javascript; charset=utf-8',
        'svg': 'image/svg+xml',
        'txt': 'text/plain; charset=utf-8',
        'xml': 'application/xml; charset=utf-8',
    }.get(path.suffix.lstrip('.'), 'application/octet-stream')


out = args.output
site = out / 'site'
if site.exists():
    shutil.rmtree(site)
site.mkdir(parents=True)
(site / 'assets').mkdir()

for name in asset_names:
    shutil.copyfile(ROOT / 'website/assets' / name, site / 'assets' / name)
shutil.copyfile(ROOT / 'Assets/AppIcon.svg', site / 'assets/pastelet-icon.svg')

(site / 'index.html').write_text(home_page())
(site / '404.html').write_text(missing_page())

for route, content in [
    ('support', support_page()),
    ('privacy', privacy_page()),
    ('private', privacy_page()),
    ('terms', terms_page()),
    ('refund', refund_page()),
]:
    (site / f'{route}.html').write_text(content)
    (site / route).mkdir()
    (site / route / 'index.html').write_text(content)

(site / 'robots.txt').write_text(f'User-agent: *\nAllow: /\nSitemap: {origin}/sitemap.xml\n')
sitemap_paths = ['/', '/support/', '/privacy/', '/terms/', '/refund/']
locations = ''.join(f'<url><loc>{origin}{p}</loc></url>' for p in sitemap_paths)
(site / 'sitemap.xml').write_text(
    f'<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">{locations}</urlset>'
)

manifest = []
for path in sorted(site.rglob('*')):
    if not path.is_file():
        continue
    rel = '/' + str(path.relative_to(site).as_posix())
    manifest.append({
        'path': rel,
        'source': str(path.relative_to(out).as_posix()),
        'contentType': content_type(path),
        'size': path.stat().st_size,
        'sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
    })

(out / 'object-metadata.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
(out / 'deployment.json').write_text(json.dumps({
    'host': host,
    'origin': origin,
    'workerName': 'pastelet-web',
    'objectCount': len(manifest),
}, ensure_ascii=False, indent=2) + '\n')

print(f'Built English Pastelet site: {site} ({len(manifest)} files) -> {origin}')

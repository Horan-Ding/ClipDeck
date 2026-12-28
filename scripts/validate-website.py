#!/usr/bin/env python3
"""Verify the generated OSS objects, links, privacy text and upload archive."""
from pathlib import Path
from html.parser import HTMLParser
from urllib.parse import urlsplit,unquote
import argparse,hashlib,json,re,zipfile
ROOT=Path(__file__).resolve().parent.parent
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--directory',type=Path,default=ROOT/'build/website')
a=p.parse_args();out=a.directory
config=json.loads((ROOT/'website/site.json').read_text())
manifest=json.loads((out/'object-metadata.json').read_text())
objects={(x['site'],x['key']):x for x in manifest}
assert len(objects)==len(manifest),'Duplicate OSS object keys'
deployment=json.loads((out/'deployment.json').read_text())
layout=deployment.get('layout','dual')
hosts=deployment.get('hosts',{config['domain']:'hub',config['product']['subdomain']+'.'+config['domain']:'xiaotie'})
class Page(HTMLParser):
 def __init__(self):super().__init__(convert_charrefs=True);self.ids=set();self.links=[];self.text=[];self.h1=0;self.title=0;self.forbidden=[]
 def handle_starttag(self,tag,attrs):
  d=dict(attrs)
  if 'id' in d:
   assert d['id'] not in self.ids,('Duplicate ID',d['id'])
   self.ids.add(d['id'])
  if tag=='h1':self.h1+=1
  if tag=='title':self.title+=1
  if tag in ['iframe','form','input']:self.forbidden.append(tag)
  if tag=='script':assert urlsplit(d.get('src','')).path=='/assets/site.js' and not urlsplit(d.get('src','')).netloc
  if 'href' in d:self.links.append(d['href'])
  if 'src' in d:self.links.append(d['src'])
 def handle_data(self,text):self.text.append(text)
pages={}
for key,item in objects.items():
 path=out/item['source'];assert path.is_file(),path
 assert hashlib.sha256(path.read_bytes()).hexdigest()==item['sha256']
 if item['contentType'].startswith('text/html'):
  page=Page();page.feed(path.read_text());assert page.h1==1 and page.title==1,(key,page.h1,page.title)
  assert not page.forbidden
  pages[key]=page
for (site,key),page in pages.items():
 for href in page.links:
  url=urlsplit(href)
  if url.scheme=='mailto':continue
  if url.scheme in ['https','http']:
   if url.hostname in ['beian.miit.gov.cn','beian.mps.gov.cn']:continue
   if href==config['product'].get('appStoreURL') and config['product']['status']=='released':continue
   if href==config['product'].get('directDownloadURL') and config['product'].get('directDownloadURL'):continue
   if href in [project['url'] for project in config.get('externalProjects',[])]:continue
   assert url.scheme=='https' and url.hostname in hosts,('Unexpected external request',href)
   target_site=hosts[url.hostname]
  else:target_site=site
  target_path=unquote(url.path)
  if not target_path:target_key=key
  elif target_path.startswith('/'):target_key=target_path.lstrip('/')
  else:target_key=str((Path(key).parent/target_path).as_posix())
  if target_key=='' or target_path.endswith('/'):target_key+='index.html'
  assert (target_site,target_key) in objects,('Broken link',site,key,href,target_site,target_key)
  if url.fragment:assert url.fragment in pages[(target_site,target_key)].ids,('Broken anchor',key,href)
source=(ROOT/'Sources/ClipDeck/PrivacyPolicy.swift').read_text()
policy=re.findall(r'\("((?:[^"\\]|\\.)*)",\s*"((?:[^"\\]|\\.)*)"\)',source)
privacy_site='site' if layout=='single' else 'xiaotie'
prefix=deployment.get('productPrefix','').lstrip('/')+'/' if layout=='single' else ''
policy_keys=[prefix+'privacy/index.html',prefix+'private/index.html',prefix+'privacy.html']
if layout=='dual':policy_keys.append('privacy')
for key in policy_keys:
 text=' '.join(pages[(privacy_site,key)].text)
 for title,body in policy:
  assert json.loads('"'+title+'"') in text
  assert json.loads('"'+body+'"') in text,('Missing privacy section',title,key)
if layout=='dual':
 for key in ['privacy','support','private']:
  assert objects[('xiaotie',key)]['contentType']=='text/html; charset=utf-8'
  assert objects[('xiaotie',key)]['sha256']==objects[('xiaotie',key+'/index.html')]['sha256']
else:
 assert ('site','index.html') in objects and ('site','assets/site.css') in objects
 assert deployment['supportSubdirectoryIndex'] is True
 for key in ['privacy','support','private']:
  assert objects[('site',prefix+key+'.html')]['sha256']==objects[('site',prefix+key+'/index.html')]['sha256']
with zipfile.ZipFile(out/'oss-upload.zip') as z:
 names=z.namelist();assert len(names)==len(set(names));assert z.testzip() is None
 for site,key in objects:
  item=objects[(site,key)]
  archive_key=item['key'] if layout=='single' else item['source']
  assert archive_key in names,archive_key
 if layout=='single':
  assert 'index.html' in names and 'assets/site.css' in names and 'xiaotie/index.html' in names
  assert not any(name.startswith(('hub/','site/','exact-objects/')) for name in names)
 for name in names:
  assert Path(name).suffix.lower() not in ['.pem','.key','.csr','.p12','.pfx','.crt'],('Certificate material in public website',name)
  assert b'PRIVATE KEY-----' not in z.read(name),('Private key in public website',name)
 # A normal unzip must work; exact extensionless objects have their own upload source.
 for name in names:
  assert not any(name.startswith(other+'/') for other in names if not other.endswith('/') and other!=name),('File/directory collision',name)
report={'passed':True,'sites':len(hosts),'layout':layout,'objects':len(objects),'HTMLDocuments':len(pages),'linksAndAnchors':True,'completePrivacyPolicy':True,'routeFilesAndContentTypes':True,'TLSPrivateMaterialExcluded':True,'zipExtractable':True,'noExternalScriptsOrFonts':True,'deployed':False,'domain':urlsplit(deployment['origin']).hostname}
(out/'validation.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
print(json.dumps(report,ensure_ascii=False,indent=2))

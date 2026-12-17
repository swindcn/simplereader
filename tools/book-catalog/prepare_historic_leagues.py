#!/usr/bin/env python3
"""Repackage the historic PG164/Mercier transcription, preserving prose and 12 illustrations.

Uses previously downloaded source artifacts only. PG packaging/trademark boilerplate
is excluded; provenance is acknowledged in Source & License, per PG policy examples.
No claim that this source's contributions are Standard Ebooks/CC0.
"""
import copy
import html
import json
import posixpath
import re
import shutil
import uuid
import zipfile
import xml.etree.ElementTree as E
from html.parser import HTMLParser
from pathlib import Path
from datetime import datetime,timezone
from prepare_catalog import ROOT,pack_epub,inspect_epub,sha

BASE=ROOT/'output/book-catalog-v1.2.0';SUP=BASE/'supplement-2026-12-11';ID='se-pg-164-mercier-1872';X='http://www.w3.org/1999/xhtml';EP='http://www.idpf.org/2007/ops'
E.register_namespace('',X);E.register_namespace('epub',EP)
VOID={'area','base','br','col','embed','hr','img','input','link','meta','param','source','track','wbr'}
class TreeParser(HTMLParser):
 def __init__(self):super().__init__(convert_charrefs=True);self.root=E.Element('document');self.stack=[self.root]
 def handle_starttag(self,tag,attrs):
  node=E.SubElement(self.stack[-1],tag,dict((k,v or '') for k,v in attrs))
  if tag not in VOID:self.stack.append(node)
 def handle_startendtag(self,tag,attrs):
  self.handle_starttag(tag,attrs)
  if tag not in VOID:self.stack.pop()
 def handle_endtag(self,tag):
  for i in range(len(self.stack)-1,0,-1):
   if self.stack[i].tag==tag:self.stack=self.stack[:i];break
 def handle_data(self,data):
  parent=self.stack[-1]
  if len(parent):parent[-1].tail=(parent[-1].tail or '')+data
  else:parent.text=(parent.text or '')+data

def parse_html(text):
 p=TreeParser();p.feed(text);p.close();return p.root

def chapter_nodes(root):return [e for e in root.iter('div') if 'chapter' in e.attrib.get('class','').split()]
def plain(node):return ' '.join(''.join(node.itertext()).split())
def page(title,fragment,kind='bodymatter'):
 return f'''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="{X}" xmlns:epub="{EP}" xml:lang="en-GB"><head><title>{html.escape(title)}</title><link href="../css/source.css" rel="stylesheet" type="text/css"/></head><body epub:type="{kind}">{fragment}</body></html>'''.encode()

def prepare():
 from PIL import Image
 import io
 raw=SUP/'pg164-source.html';downloaded=SUP/'pg164-original.epub';assert raw.exists() and downloaded.exists()
 folder=BASE/'books'/ID;folder.mkdir(parents=True,exist_ok=True)
 if (folder/'optimization-f.json').exists():return json.loads((folder/'original/record.json').read_text())
 tree=parse_html(raw.read_text());chapters=chapter_nodes(tree);assert len(chapters)==48,len(chapters)
 # Independent downloaded EPUB chapter text must match the complete HTML transcription.
 with zipfile.ZipFile(downloaded) as z:
  source_pages=[]
  opf=E.fromstring(z.read('OEBPS/content.opf'));ns={'o':'http://www.idpf.org/2007/opf'};items={e.attrib['id']:'OEBPS/'+e.attrib['href'] for e in opf.findall('o:manifest/o:item',ns)}
  for ref in opf.findall('o:spine/o:itemref',ns):
   path=items[ref.attrib['idref']]
   if not path.endswith('.xhtml'):continue
   root=E.fromstring(z.read(path))
   for e in root.iter():
    if e.tag.endswith('}div') and 'chapter' in e.attrib.get('class','').split():source_pages.append(plain(e))
  a=' '.join(plain(c) for c in chapters);b=' '.join(source_pages)
  assert a==b,('HTML/independent EPUB text differs',len(a),len(b))
  images={}
  for n in z.namelist():
   m=re.search(r'_(img\d+\.jpg)$',n)
   if m:images[m[1]]=z.read(n)
  assert len(images)==12
  cover=next(n for n in z.namelist() if n.endswith('_164-cover.png'));Image.open(io.BytesIO(z.read(cover))).convert('RGB').save(folder/'cover.jpg',quality=95)
 files={'src/mimetype':b'application/epub+zip','src/META-INF/container.xml':b'<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="epub/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'}
 files['src/epub/css/source.css']=b'@charset "utf-8"; body {margin:0;padding:0;} p {line-height:1.5;text-indent:1.2em;} h2 {text-align:center;} .fig,figure {margin:0.8em auto;text-align:center;} img {max-width:100%;height:auto;} .fig p,figure p {text-indent:0;text-align:center;}'
 for name,data in images.items():files['src/epub/images/'+name]=data
 plans=[];chapter_no=0;part_no=0
 for node in chapters:
  heading=node.find('h2');label=plain(heading);is_part=label.startswith('PART ')
  if is_part:part_no+=1;name=f'part-{part_no}';kind='part'
  else:chapter_no+=1;name=f'chapter-{chapter_no:02}';kind='chapter'
  plans.append({'node':copy.deepcopy(node),'name':name,'label':label,'kind':kind,'part':part_no})
 assert chapter_no==46 and part_no==2
 idpaths={}
 for p in plans:
  for e in p['node'].iter():
   if 'id' in e.attrib:
    assert e.attrib['id'] not in idpaths;idpaths[e.attrib['id']]=p['name']+'.xhtml'
 image_count=0
 for p in plans:
  node=p['node'];node.tag='section';node.set('id',p['name']);node.set('{'+EP+'}type',p['kind'])
  for e in node.iter():
   tag=e.tag
   if tag=='img':
    name=posixpath.basename(e.attrib['src']);assert name in images;e.set('src','../images/'+name);e.attrib.pop('style',None);image_count+=1
   if tag=='div' and 'fig' in e.attrib.get('class','').split():e.tag='figure';e.attrib.pop('style',None)
   if tag=='a' and 'href' not in e.attrib:e.tag='span'
   if 'href' in e.attrib:
    href=e.attrib['href']
    if href.startswith('#'):
     frag=href[1:];assert frag in idpaths;e.set('href',idpaths[frag]+'#'+frag)
   e.tag='{'+X+'}'+e.tag
  files['src/epub/text/'+p['name']+'.xhtml']=page(p['label'],E.tostring(node,encoding='unicode'))
 assert image_count==12
 files['src/epub/text/titlepage.xhtml']=page('Titlepage','<section id="titlepage" epub:type="titlepage"><h1>Twenty Thousand Leagues under the Sea</h1><p>By Jules Verne.</p><p>Translated by Lewis Page Mercier (1872).</p></section>','frontmatter')
 files['src/epub/text/imprint.xhtml']=page('Source','<section id="imprint" epub:type="imprint"><p>This particular ebook uses a historic English transcription, with original illustrations retained.</p><p>The original work and historic 1872 English translation are public domain in the United States; rights may differ elsewhere. Sources and translation attribution are preserved in the accompanying record.</p></section>','frontmatter')
 nav=E.Element('{'+X+'}html',{'{http://www.w3.org/XML/1998/namespace}lang':'en-GB'});head=E.SubElement(nav,'{'+X+'}head');E.SubElement(head,'{'+X+'}title').text='Contents';body=E.SubElement(nav,'{'+X+'}body');toc=E.SubElement(body,'{'+X+'}nav',{'{'+EP+'}type':'toc','id':'toc'});E.SubElement(toc,'{'+X+'}h2').text='Contents';ol=E.SubElement(toc,'{'+X+'}ol')
 for name,title in [('titlepage','Titlepage'),('imprint','Source')]:li=E.SubElement(ol,'{'+X+'}li');E.SubElement(li,'{'+X+'}a',{'href':'text/'+name+'.xhtml'}).text=title
 nested=None
 for p in plans:
  parent=ol if p['kind']=='part' else nested;li=E.SubElement(parent,'{'+X+'}li');E.SubElement(li,'{'+X+'}a',{'href':'text/'+p['name']+'.xhtml'}).text=p['label']
  if p['kind']=='part':nested=E.SubElement(li,'{'+X+'}ol')
 files['src/epub/toc.xhtml']=E.tostring(nav,encoding='utf-8',xml_declaration=True)
 manifest=['<item id="nav" href="toc.xhtml" media-type="application/xhtml+xml" properties="nav"/>','<item id="css" href="css/source.css" media-type="text/css"/>'];spine=[]
 for name in ['titlepage','imprint']+[p['name'] for p in plans]:manifest.append(f'<item id="{name}" href="text/{name}.xhtml" media-type="application/xhtml+xml"/>');spine.append(f'<itemref idref="{name}"/>')
 for name in images:manifest.append(f'<item id="{name}" href="images/{name}" media-type="image/jpeg"/>')
 uid='urn:uuid:'+str(uuid.uuid5(uuid.NAMESPACE_URL,'https://www.gutenberg.org/ebooks/164/mercier-1872/'+sha(raw.read_bytes())))
 modified=datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ');rights='Original work and historic English translation: public domain in the United States. Other territories require review.'
 opf=f'''<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" unique-identifier="uid" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">{uid}</dc:identifier><dc:title>Twenty Thousand Leagues under the Sea</dc:title><dc:creator>Jules Verne</dc:creator><dc:contributor id="translator">Lewis Page Mercier</dc:contributor><meta refines="#translator" property="role" scheme="marc:relators">trl</meta><dc:language>en-GB</dc:language><dc:rights>{rights}</dc:rights><meta property="dcterms:modified">{modified}</meta></metadata><manifest>{''.join(manifest)}</manifest><spine>{''.join(spine)}</spine></package>'''
 files['src/epub/content.opf']=opf.encode();dest=folder/'book.epub';normalizations=pack_epub(files,dest);qa=inspect_epub(dest);assert qa['structural_status']=='passed',qa['errors']
 (folder/'content.opf').write_text(opf)
 # Archive original license separately from the reformatted, unbranded public-domain work.
 source=parse_html(raw.read_text());footer=next(n for n in source.iter() if n.attrib.get('id')=='pg-footer');(folder/'LICENSE.md').write_text('Source provenance and historical license record\n\n'+plain(footer)+'\n')
 archive=BASE/'sources'/f'{ID}.zip'
 with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as z:
  z.write(raw,'pg164-source.html');z.write(downloaded,'pg164-original.epub');z.write(folder/'LICENSE.md','LICENSE-source.txt')
 row={'id':ID,'source_path':'jules-verne/twenty-thousand-leagues-under-the-sea/lewis-page-mercier-1872','category':'science-fiction','category_zh':'科幻与幻想','selection_reason_zh':'用户推荐补充：历史英译海底冒险。','target_territories':['US'],'featured':False,'title':'Twenty Thousand Leagues under the Sea','authors':['Jules Verne'],'translators':['Lewis Page Mercier'],'languages':['en-GB'],'abstract':'Professor Aronnax and his companions explore the oceans aboard Captain Nemo’s extraordinary submarine, the Nautilus.','description_html':'<p>After reports of a mysterious sea creature, Professor Aronnax, his servant Conseil, and the harpooner Ned Land discover Captain Nemo and the submarine Nautilus. Their voyage takes them through extraordinary underwater landscapes and dangerous encounters.</p><p>This edition uses the historic English translation attributed to Lewis Page Mercier, first published in 1872, rather than a modern translation. It retains the selected source’s forty-six chapters and twelve in-text illustrations. The historic translation contains abridgments and period language; it is not presented as an unabridged modern translation.</p>','subjects':['Submarines -- Fiction','Sea stories','Adventure stories'],'genres':['Science Fiction','Adventure'],'word_count':len(re.findall(r"\b[\w’'-]+\b",a)),'source':'Project Gutenberg','source_name':'Project Gutenberg','source_url':'https://www.gutenberg.org/ebooks/164','repository':None,'source_commit':None,'source_archive_kind':'PG164_HTML_and_EPUB_snapshot','source_archive':str(archive.relative_to(ROOT)),'source_archive_sha256':sha(archive.read_bytes()),'source_version':'PG164 updated 2025-03-18; historic Mercier 1872 translation','source_html_sha256':sha(raw.read_bytes()),'source_epub_sha256':sha(downloaded.read_bytes()),'source_rights_notice':rights+' The source transcription is acknowledged above; this is an independent, reformatted edition. No rights are claimed over the underlying public-domain text.','formatting_rights_token':'public domain','license_url':'https://www.gutenberg.org/policy/license.html','rights':{'territory':'US','basis':'PG164_US_public_domain_declaration_and_historic_translation_bibliography','statement':rights,'license':'Historic original work/translation: US public domain; source packaging license archived separately','license_file':str((folder/'LICENSE.md').relative_to(ROOT)),'review_status':'source_declaration_verified; editorial_release_review_pending','global_distribution_approved':False},'file':{'path':str(dest.relative_to(ROOT)),'bytes':dest.stat().st_size,'sha256':sha(dest.read_bytes()),'format':'application/epub+zip','build_kind':'historic_transcription_OCF_before_F'},'cover':{'path':str((folder/'cover.jpg').relative_to(ROOT)),'sha256':sha((folder/'cover.jpg').read_bytes())},'qa':qa,'normalizations':normalizations,'publication_status':'draft','download_url':None,'source_verification':{'HTML_matches_downloaded_EPUB_chapter_text':True,'chapters':46,'part_dividers':2,'original_illustrations':12,'body_text_sha256':sha(a.encode()),'trademark_handling':'source packaging header/footer and list of illustrations omitted; acknowledgement retained per PG policy examples','translation_evidence':['https://onlinebooks.library.upenn.edu/webbin/book/lookupid?key=olbp30922','https://en.wikisource.org/wiki/20,000_Leagues_Under_the_Sea']}}
 (folder/'record.json').write_text(json.dumps(row,ensure_ascii=False,indent=2)+'\n');(SUP/'leagues-source.json').write_text(json.dumps(row,ensure_ascii=False,indent=2)+'\n');print('Prepared historic source:',ID,'46 chapters, 12 illustrations, HTML/EPUB text identical');return row
if __name__=='__main__':prepare()

#!/usr/bin/env python3
"""F comparison: AI covers, no illustration index, one concise source/license page."""
import html
import json
import posixpath
import re
import shutil
import subprocess
import uuid
import zipfile
import xml.etree.ElementTree as E
from pathlib import Path
from urllib.parse import urlsplit
from make_refined_samples import ROOT,NS,sha,load_helper

OUT=ROOT/'output/book-catalog-v1.2.0/comparison-5-f'
REMOVED={'epub/text/loi.xhtml','epub/text/colophon.xhtml','epub/text/uncopyright.xhtml'}
NOTES='epub/text/publication-notes.xhtml'
X='{'+NS['x']+'}'
E.register_namespace('',NS['x']);E.register_namespace('epub','http://www.idpf.org/2007/ops')

def target(path,href):
 u=urlsplit(html.unescape(href))
 if u.scheme or u.netloc:return None
 return posixpath.normpath(posixpath.join(posixpath.dirname(path),u.path)) if u.path else path

def clean_links(markup,path):
 def anchor(m):
  dest=target(path,m[2])
  if dest=='epub/text/loi.xhtml':return m[4]
  if dest in REMOVED or dest==NOTES:
   fragment='license' if dest.endswith('uncopyright.xhtml') or m[2].endswith('#license') else 'source'
   href=posixpath.relpath(NOTES,posixpath.dirname(path))+'#'+fragment
   return m[1]+href+m[3]+m[4]+'</a>'
  return m[0]
 return re.sub(r'(<a\b[^>]*\bhref=")([^"]+)("[^>]*>)(.*?)</a>',anchor,markup,flags=re.S)

def clean_nav(data,path):
 root=E.fromstring(data)
 def prune(ol):
  for li in list(ol):
   for child in li.findall(X+'ol'):prune(child)
   a=li.find(X+'a')
   if a is not None and target(path,a.attrib.get('href','')) in REMOVED|{NOTES}:
    idx=list(ol).index(li)
    for nested in li.findall(X+'ol'):
     for child in list(nested):ol.insert(idx,child);idx+=1
    ol.remove(li)
   elif a is None and not li.findall(X+'ol'):ol.remove(li)
 for nav in root.iter(X+'nav'):
  ol=nav.find(X+'ol')
  if ol is None:continue
  prune(ol)
  if 'toc' in nav.attrib.get('{http://www.idpf.org/2007/ops}type','').split():
   li=E.SubElement(ol,X+'li');a=E.SubElement(li,X+'a',{'href':posixpath.relpath(NOTES,posixpath.dirname(path))});a.text='Source & License'
 # Drop empty optional navs; toc itself always has source notes.
 for parent in root.iter():
  for child in list(parent):
   if child.tag==X+'nav' and not child.findall('.//'+X+'a'):parent.remove(child)
 return E.tostring(root,encoding='utf-8',xml_declaration=True)

def concise_notes(original,book):
 root=E.fromstring(original);head=root.find(X+'head')
 head.find(X+'title').text='Source & License'
 body=root.find(X+'body');body.clear();body.set('{http://www.idpf.org/2007/ops}type','backmatter');body.set('class','lr-source-license')
 E.SubElement(body,X+'h1').text='Source & License'
 source=E.SubElement(body,X+'section',{'id':'source'});E.SubElement(source,X+'h2').text=book['original_title']
 E.SubElement(source,X+'p').text='By '+', '.join(book['catalog_cover']['authors'])+'.'
 source_name=book.get('source_name','Standard Ebooks')
 if source_name!='Standard Ebooks' and not book.get('source_rights_notice'):raise ValueError('non-SE source requires its own rights notice')
 p=E.SubElement(source,X+'p');p.text='Adapted for LucidRead from ';a=E.SubElement(p,X+'a',{'href':book['source_url']});a.text=source_name;a.tail='. This is an independent edition, not endorsed by '+source_name+'.'
 # Retain transcription/scans attribution (and any translator/illustrator credits).
 old=E.fromstring(original)
 for p in old.iter(X+'p'):
  text=' '.join(''.join(p.itertext()).split())
  if text.startswith('This particular ebook') or text.startswith('Translated by') or text.startswith('Illustrated by'):source.append(p)
 license=E.SubElement(body,X+'section',{'id':'license'});E.SubElement(license,X+'h2').text='Rights'
 p=E.SubElement(license,X+'p')
 if book.get('source_rights_notice'):p.text=book['source_rights_notice']
 else:
  p.text='The source text and original artwork are believed to be public domain in the United States. Rights may differ elsewhere. Standard Ebooks contributors dedicate their contributions under ';a=E.SubElement(p,X+'a',{'href':'https://creativecommons.org/publicdomain/zero/1.0/'});a.text='CC0 1.0';a.tail='.'
 E.SubElement(license,X+'p').text='New cover artwork was AI-generated for this LucidRead sample. Original text and in-book illustrations are retained.'
 style=E.SubElement(head,X+'style',{'type':'text/css'});style.text='body.lr-source-license { margin:0; padding:0; } .lr-source-license section,.lr-source-license p { max-width:100%; width:auto; margin:0.5em 0; padding:0; text-align:start; text-indent:0; } .lr-source-license h1 { margin:0.5em 0; font-size:1.25em; } .lr-source-license h2 { margin:0.6em 0 0.3em; font-size:1.05em; }'
 return E.tostring(root,encoding='utf-8',xml_declaration=True)

def build(source,destination,cover,book):
 if source.resolve()==destination.resolve():raise ValueError('cannot overwrite source')
 with zipfile.ZipFile(source) as z:files={n:z.read(n) for n in z.namelist()}
 original=dict(files);opf=files['epub/content.opf'].decode();root=E.fromstring(opf)
 removed_ids=[]
 def item(m):
  element=E.fromstring('<root xmlns="'+NS['o']+'">'+m[0]+'</root>')[0]
  if posixpath.normpath('epub/'+element.attrib['href']) in REMOVED:removed_ids.append(element.attrib['id']);return ''
  return m[0]
 opf=re.sub(r'<item\b[^>]*/>',item,opf)
 for id in removed_ids:opf=re.sub(r'<itemref\b(?=[^>]*\bidref="'+re.escape(id)+r'")[^>]*/>','',opf)
 helper=load_helper('comparison','make_comparison_samples.py')
 uid_id=root.attrib['unique-identifier'];uid=next(e.text for e in root.findall('o:metadata/d:identifier',NS) if e.attrib.get('id')==uid_id)
 opf=helper.replace_text(opf,'dc:title',book.get('edition_title',book['original_title']+' [LucidRead AI F]'))
 opf=helper.replace_text(opf,'dc:identifier','urn:uuid:'+str(uuid.uuid5(uuid.NAMESPACE_URL,uid+'/ai-f-v1')),uid_id)
 files['epub/content.opf']=opf.encode();files['epub/images/lucidread-designed-cover.jpg']=cover
 files[NOTES]=concise_notes(files[NOTES],book)
 for name in REMOVED:files.pop(name,None)
 for name in list(files):
  if name.endswith('.xhtml'):
   if name=='epub/toc.xhtml':files[name]=clean_nav(files[name],name)
   files[name]=clean_links(files[name].decode(),name).encode()
 # Any old cover SVG is unmarked and not used by the reading order; keep source provenance asset.
 destination.parent.mkdir(parents=True,exist_ok=True)
 with zipfile.ZipFile(destination,'w') as z:
  for name in ['mimetype',*sorted(n for n in files if n!='mimetype')]:z.writestr(name,files[name],compress_type=zipfile.ZIP_STORED if name=='mimetype' else zipfile.ZIP_DEFLATED)
 # Every retained prose/poetry/figure resource is identical apart from links to removed ancillary pages.
 for n,data in original.items():
  if n in REMOVED or n in {NOTES,'epub/toc.xhtml','epub/content.opf','epub/images/lucidread-designed-cover.jpg'}:continue
  expected=clean_links(data.decode(),n).encode() if n.endswith('.xhtml') else data
  assert files[n]==expected,n
 return len(removed_ids)

def main():
 from PIL import Image
 jobs=json.loads((OUT/'cover-generation.json').read_text());books=json.loads((ROOT/'output/book-catalog-v1.2.0/comparison-5-d/manifest.json').read_text())['books']
 prepare=load_helper('prepare','prepare_catalog.py');results=[]
 jar=ROOT/'output/book-catalog-v1.2.0/tooling/epubcheck-5.4.0/epubcheck.jar';java='/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java'
 for b in books:
  slug=b['slug'];folder=OUT/slug;folder.mkdir(parents=True,exist_ok=True);covers=OUT/'catalog-covers'/slug;covers.mkdir(parents=True,exist_ok=True)
  job=jobs[slug];shutil.copyfile(job['source_png'],covers/'cover-generated.png');im=Image.open(covers/'cover-generated.png').convert('RGB')
  if slug=='pride-and-prejudice':
   shutil.copyfile(OUT/'pride-cover-editable.svg',covers/'cover-editable.svg')
   shutil.copyfile(job['art_source'],covers/'cover-ai-art.png')
  im.save(covers/'cover-master.jpg',quality=95,subsampling=0,optimize=True)
  for name,size in [('cover-web.jpg',(700,1050)),('cover-thumb.jpg',(280,420))]:im.resize(size,Image.Resampling.LANCZOS).save(covers/name,quality=92,optimize=True)
  source=ROOT/b['path'];assert sha(source.read_bytes())==b['sha256'];dest=folder/(slug+'-F-ai.epub');cover=(covers/'cover-master.jpg').read_bytes();removed=build(source,dest,cover,b)
  report=prepare.inspect_epub(dest);assert report['structural_status']=='passed',report['errors']
  check=folder/'epubcheck-F.json';p=subprocess.run([java,'-Xmx512m','-jar',jar.name,str(dest),'--json',str(check)],cwd=jar.parent,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=120);(folder/'epubcheck-F.log').write_text(p.stdout);assert p.returncode==0,p.stdout
  assert not any(m['severity'] in ['WARNING','ERROR','FATAL'] for m in json.loads(check.read_text())['messages'])
  shutil.copyfile(source.parent/'LICENSE.md',folder/'LICENSE.md')
  result={'slug':slug,'title':b['original_title'],'path':str(dest.relative_to(ROOT)),'sha256':sha(dest.read_bytes()),'source_D_sha256':b['sha256'],'removed_ancillary_documents':removed,'cover_master':str((covers/'cover-master.jpg').relative_to(ROOT)),'cover_dimensions':list(im.size),'cover_sha256':sha(cover),'style':job['style'],'epubcheck':'passed_zero_warnings'};results.append(result)
  (folder/'record.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n');print('F validated:',slug,flush=True)
 (OUT/'manifest.json').write_text(json.dumps({'status':'five_samples_not_release','app_modified':False,'books':results},ensure_ascii=False,indent=2)+'\n')
 for archive,paths in [('LucidRead-5-books-F-ai.zip',[p for b in results for p in [ROOT/b['path'],(ROOT/b['path']).parent/'LICENSE.md']]+[OUT/'manifest.json']),('LucidRead-5-AI-covers.zip',list((OUT/'catalog-covers').rglob('*'))+[OUT/'cover-generation.json'])]:
  with zipfile.ZipFile(OUT/archive,'w',zipfile.ZIP_DEFLATED) as z:
   for p in paths:
    if p.is_file():z.write(p,p.relative_to(OUT))
 gallery=Image.new('RGB',(1400,420),'white')
 for i,b in enumerate(results):gallery.paste(Image.open(OUT/'catalog-covers'/b['slug']/'cover-thumb.jpg'),(i*280,0))
 gallery.save(OUT/'cover-gallery.jpg',quality=95)
if __name__=='__main__':main()

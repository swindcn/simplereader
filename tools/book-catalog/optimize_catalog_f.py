#!/usr/bin/env python3
"""Versioned F baseline authoring and per-book store handoff, resumable and offline."""
import argparse
import copy
import html
import json
import re
import shutil
import subprocess
import uuid
import zipfile
import xml.etree.ElementTree as E
from concurrent.futures import ThreadPoolExecutor,as_completed
from datetime import datetime,timezone
from pathlib import Path
from html.parser import HTMLParser
from make_comparison_samples import build_variant
from make_streamlined_samples import build_streamlined
from make_refined_samples import ROOT,NS,sha,build_refined
from make_final_samples import build as build_f,REMOVED,NOTES
from prepare_catalog import inspect_epub

BASE=ROOT/'output/book-catalog-v1.2.0';WORK=BASE/'f-work';JOBS=BASE/'f-cover-jobs';CATALOG=ROOT/'docs/book-catalog/catalog-us-120.json'
PROFILE='lucidread-epub-f-1.0.0'

def dump(p,data):
 p=Path(p);p.parent.mkdir(parents=True,exist_ok=True);tmp=p.with_suffix(p.suffix+'.partial');tmp.write_text(json.dumps(data,ensure_ascii=False,indent=2)+'\n');tmp.replace(p)

def backup_originals(folder):
 original=folder/'original';original.mkdir(exist_ok=True)
 for name in ['book.epub','cover.jpg','content.opf','record.json','epubcheck-details.json','epubcheck.json','epubcheck.log']:
  source=folder/name;dest=original/name
  if source.exists() and not dest.exists():shutil.copyfile(source,dest)

def clean_description(markup):
 class Text(HTMLParser):
  def __init__(self):super().__init__(convert_charrefs=True);self.parts=[]
  def handle_starttag(self,tag,attrs):
   if tag in ['p','div']:self.parts.append('\n\n')
   elif tag=='br':self.parts.append('\n')
  def handle_data(self,data):self.parts.append(data)
 p=Text();p.feed(markup or '')
 return '\n\n'.join(' '.join(x.split()) for x in ''.join(p.parts).split('\n\n') if x.strip())

def build_metadata(book,file,cover):
 return {'schema_version':1,'id':book['id'],'title':book['title'],'authors':book['authors'],'translators':book.get('translators',[]),'languages':book.get('languages',[]),
  'category':book.get('category'),'category_zh':book.get('category_zh'),'featured':book.get('featured',False),'selection_reason_zh':book.get('selection_reason_zh'),
  'abstract_en':book.get('abstract',''),'description_html_en':book.get('description_html',''),'description_text_en':clean_description(book.get('description_html','')),
  'subjects':book.get('subjects',[]),'genres':book.get('genres',[]),'word_count':book.get('word_count'),
  'file':file,'cover':cover,'edition':{'profile':PROFILE,'version':1,'replaces_source_file':False,'automatic_update_existing_books':False},
  'source':{'name':book.get('source'),'url':book.get('source_url'),'repository':book.get('repository'),'commit':book.get('source_commit'),'archive_sha256':book.get('source_archive_sha256'),'license_url':book.get('license_url')},
  'rights':book.get('rights',{}),'target_territories':book.get('target_territories',['US']),
  'access':{'content_price':0,'feature_access':'existing_app_trial_and_subscription','trial_days':3},'publication_status':'draft','download_url':None,
  'app_qa':{'readium':'not_run','voiceover':'not_run','tts':'not_run'}}

def source_catalog():
 saved=WORK/'source-catalog.json'
 if not saved.exists():dump(saved,json.loads(CATALOG.read_text()))
 return json.loads(saved.read_text())

def stage(book):
 folder=WORK/book['id'];folder.mkdir(parents=True,exist_ok=True);source=ROOT/book['file']['path'];backup=source.parent/'original/book.epub'
 if backup.exists():source=backup
 assert sha(source.read_bytes())==book['file']['sha256'],book['id']
 marker=folder/'layout.json'
 if marker.exists() and (folder/'D.epub').exists():return {'id':book['id'],'cached':True}
 build_variant(source,folder/'B.epub');c=build_streamlined(folder/'B.epub',folder/'C.epub')
 rawcover=ROOT/book['cover']['path'];old=rawcover.parent/'original/cover.jpg'
 if old.exists():rawcover=old
 d=build_refined(folder/'C.epub',folder/'D.epub',rawcover.read_bytes(),book['source_url'],source_name=book.get('source','Standard Ebooks'),rights_token=book.get('formatting_rights_token','CC0'))
 dump(marker,{'profile':PROFILE,'source_sha256':book['file']['sha256'],'C':c,'D':d,'D_sha256':sha((folder/'D.epub').read_bytes())})
 return {'id':book['id'],'parts_merged':len(c['parts_merged'])}

def validate_content(source,dest,layout):
 """All retained body text in reading order, and every original non-cover asset."""
 def order(z):
  o=E.fromstring(z.read('epub/content.opf'));items={i.attrib['id']:'epub/'+i.attrib['href'] for i in o.findall('o:manifest/o:item',NS)}
  return [items[i.attrib['idref']] for i in o.findall('o:spine/o:itemref',NS)]
 def text(z,n):return ' '.join(''.join(E.fromstring(z.read(n)).find('x:body',NS).itertext()).split())
 front=set(layout['C']['frontmatter_consolidated']);merged={p['source'] for p in layout['C']['parts_merged']}
 with zipfile.ZipFile(source) as a,zipfile.ZipFile(dest) as z:
  expected=' '.join(text(a,n) for n in order(a) if n not in REMOVED|front)
  actual=' '.join(text(z,n) for n in order(z) if n!=NOTES)
  assert expected==actual,'retained reading-order text changed'
  for n in a.namelist():
   if not n.endswith(('.xhtml','.opf')):assert a.read(n)==z.read(n),('original asset changed',n)
  assert not REMOVED.intersection(z.namelist())
  nav=E.fromstring(z.read('epub/toc.xhtml'));toc=next(x for x in nav.findall('.//x:nav',NS) if 'toc' in x.attrib.get('{http://www.idpf.org/2007/ops}type','').split());spine=order(z)
  import posixpath
  from urllib.parse import urlsplit
  targets=[posixpath.normpath('epub/'+urlsplit(x.attrib['href']).path) for x in toc.findall('.//x:a',NS)]
  positions=[spine.index(n) for n in targets];assert positions==sorted(positions),'TOC not in reading order'
  assert targets.count(NOTES)==1
  old=E.fromstring(a.read('epub/content.opf'));new=E.fromstring(z.read('epub/content.opf'))
  for key in ['creator','language','rights']:
   assert [e.text for e in old.findall('o:metadata/d:'+key,NS)]==[e.text for e in new.findall('o:metadata/d:'+key,NS)]
 return {'reading_order_text':'identical_except_removed_ancillary_pages','original_assets':'identical','toc_order':'passed','source_metadata_preserved':True}

def finish(book):
 from PIL import Image
 id=book['id'];work=WORK/id;record=JOBS/id/'generation.json'
 if not record.exists():return {'id':id,'status':'waiting_for_cover'}
 generation=json.loads(record.read_text())
 if generation['status']!='generated':return {'id':id,'status':'cover_failed'}
 folder=BASE/'books'/id;completed=folder/'optimization-f.json'
 if completed.exists():
  old=json.loads(completed.read_text())
  same_art=(folder/'cover-generated.png').exists() and sha((folder/'cover-generated.png').read_bytes())==sha(Path(generation['source_png']).read_bytes())
  if old['profile']==PROFILE and same_art and sha((folder/'book.epub').read_bytes())==old['file']['sha256']:return {'id':id,'status':'cached'}
 coverfolder=work/'covers';coverfolder.mkdir(exist_ok=True);src=Path(generation['source_png']);shutil.copyfile(src,coverfolder/'cover-generated.png')
 im=Image.open(src).convert('RGB');assert im.size[0]*3==im.size[1]*2,('cover aspect ratio',im.size)
 im.save(coverfolder/'cover-master.jpg',quality=95,subsampling=0,optimize=True)
 for name,size in [('cover.jpg',(700,1050)),('cover-thumb.jpg',(280,420))]:im.resize(size,Image.Resampling.LANCZOS).save(coverfolder/name,quality=92,optimize=True)
 cover=(coverfolder/'cover-master.jpg').read_bytes();dest=work/'book-F.epub';b={'original_title':book['title'],'edition_title':book['title'],'source_url':book['source_url'],'catalog_cover':{'authors':book['authors']}}
 for key in ['source_name','source_rights_notice']:
  if key in book:b[key]=book[key]
 build_f(work/'D.epub',dest,cover,b)
 # Remove temporary sample-title suffixes only from package metadata, never prose.
 assert E.fromstring(zipfile.ZipFile(dest).read('epub/content.opf')).find('o:metadata/d:title',NS).text==book['title']
 structure=inspect_epub(dest);assert structure['structural_status']=='passed',structure['errors']
 source=ROOT/book['file']['path'];original=source.parent/'original/book.epub'
 if original.exists():source=original
 layout=json.loads((work/'layout.json').read_text());content=validate_content(source,dest,layout)
 java='/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java';jar=BASE/'tooling/epubcheck-5.4.0/epubcheck.jar';report=work/'epubcheck-f.json'
 p=subprocess.run([java,'-Xmx512m','-jar',jar.name,str(dest),'--json',str(report)],cwd=jar.parent,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=180);(work/'epubcheck-f.log').write_text(p.stdout)
 assert p.returncode==0,p.stdout
 messages=json.loads(report.read_text())['messages'];assert not any(m['severity'] in ['WARNING','ERROR','FATAL'] for m in messages),messages
 # Only a fully validated edition can replace the canonical deliverable; source stays in original/.
 backup_originals(folder)
 for name in ['epubcheck-details.json','epubcheck.json','epubcheck.log']:
  stale=folder/name;archived=folder/'original'/name
  if stale.exists():
   assert archived.exists() and sha(stale.read_bytes())==sha(archived.read_bytes())
   stale.unlink()
 for src,name in [(dest,'book.epub'),(report,'epubcheck-f.json'),(work/'epubcheck-f.log','epubcheck-f.log')]+[(f,f.name) for f in coverfolder.iterdir()]:
  tmp=folder/(name+'.partial');shutil.copyfile(src,tmp);tmp.replace(folder/name)
 with zipfile.ZipFile(dest) as z:(folder/'content.opf').write_bytes(z.read('epub/content.opf'))
 dump(folder/'cover-generation.json',generation)
 for name in ['cover-editable.svg','cover-ai-art.png']:
  asset=JOBS/id/name
  if asset.exists():shutil.copyfile(asset,folder/name)
 if generation.get('reuse'):
  # Editable source and illustration-only original for the typeset approved cover.
  samples=BASE/'comparison-5-f/catalog-covers/pride-and-prejudice'
  if book['title']=='Pride and Prejudice':
   for n in ['cover-editable.svg','cover-ai-art.png']:shutil.copyfile(samples/n,folder/n)
 file={'path':str((folder/'book.epub').relative_to(ROOT)),'format':'application/epub+zip','bytes':dest.stat().st_size,'sha256':sha(dest.read_bytes()),'build_kind':PROFILE}
 covers={'path':str((folder/'cover.jpg').relative_to(ROOT)),'sha256':sha((folder/'cover.jpg').read_bytes()),'dimensions':[700,1050],'master':str((folder/'cover-master.jpg').relative_to(ROOT)),'master_sha256':sha(cover),'master_dimensions':list(im.size),'thumbnail':str((folder/'cover-thumb.jpg').relative_to(ROOT)),'thumbnail_dimensions':[280,420],'style':generation['style'],'ai_generated':True,'embedded_matches_master':True}
 metadata=build_metadata(book,file,covers);dump(folder/'metadata.json',metadata)
 (folder/'description.html').write_text(book.get('description_html','').strip()+'\n');(folder/'description.txt').write_text(clean_description(book.get('description_html',''))+'\n');(folder/'abstract.txt').write_text(book.get('abstract','')+'\n')
 result={'id':id,'title':book['title'],'profile':PROFILE,'file':file,'cover':covers,'source_file':str((folder/'original/book.epub').relative_to(ROOT)),'source_sha256':book['file']['sha256'],'content_verification':content,'layout':layout['C'],'epubcheck':'passed_zero_warnings','generation_status':'ai_generated','app_qa':'not_run'}
 dump(completed,result)
 updated=copy.deepcopy(book);updated['original_file']={**book['file'],'path':result['source_file']};updated['original_cover']={**book['cover'],'path':str((folder/'original/cover.jpg').relative_to(ROOT))};updated['file']=file;updated['cover']=covers;updated['metadata_file']=str((folder/'metadata.json').relative_to(ROOT));updated['optimization']=result;updated['qa']={'structural_status':'passed','errors':[],'epubcheck':{'status':'passed','tool':'EPUBCheck 5.4.0','file_sha256':file['sha256'],'report':str((folder/'epubcheck-f.json').relative_to(ROOT))},'app_readium':'not_run','voiceover':'not_run','tts':'not_run'};dump(folder/'record.json',updated)
 return {'id':id,'status':'finished','title':book['title']}

def main():
 ap=argparse.ArgumentParser();ap.add_argument('action',choices=['stage','finish','index']);ap.add_argument('--workers',type=int,default=3);ap.add_argument('--ids',nargs='*');args=ap.parse_args();catalog=source_catalog();books=catalog['books']
 if args.ids:books=[b for b in books if b['id'] in args.ids]
 if args.action=='index':
  records=[]
  for b in books:
   f=BASE/'books'/b['id']/'optimization-f.json';assert f.exists(),b['id'];records.append(json.loads((f.parent/'record.json').read_text()))
  catalog.update(edition_profile=PROFILE,generated_at=datetime.now(timezone.utc).isoformat(),books=records,notes='F baseline optimized local editions; original files retained per book. Not hosted or app-QA approved.');dump(CATALOG,catalog);dump(BASE/'catalog-f.json',catalog);return
 failures=[];counts={}
 with ThreadPoolExecutor(max_workers=args.workers) as pool:
  jobs={pool.submit(stage if args.action=='stage' else finish,b):b for b in books}
  for future in as_completed(jobs):
   b=jobs[future]
   try:r=future.result();counts[r.get('status','staged')]=counts.get(r.get('status','staged'),0)+1;print(json.dumps(r,ensure_ascii=False),flush=True)
   except Exception as e:failures.append({'id':b['id'],'title':b['title'],'error':str(e)});print('FAILED '+json.dumps(failures[-1],ensure_ascii=False),flush=True)
 dump(WORK/(args.action+'-status.json'),{'counts':counts,'failures':failures});print('RESULT',counts,'FAILURES',len(failures),flush=True)
 if failures:raise SystemExit(1)
if __name__=='__main__':main()

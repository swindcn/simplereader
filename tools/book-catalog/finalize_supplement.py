#!/usr/bin/env python3
"""Audit 16 recommendations and create a 123-book local draft; preserve frozen 120 release input."""
import csv
import hashlib
import html
import json
import shutil
import sys
import zipfile
import xml.etree.ElementTree as E
from pathlib import Path
from make_refined_samples import ROOT,NS,sha
from optimize_catalog_f import validate_content,clean_description
from prepare_catalog import inspect_epub

BASE=ROOT/'output/book-catalog-v1.2.0';SUP=BASE/'supplement-2026-12-11';DOC=ROOT/'docs/book-catalog'
REQUESTS=[
 ('Mystery & Gothic Thriller','The Hound of the Baskervilles','Arthur Conan Doyle','The Hound of the Baskervilles'),
 ('Mystery & Gothic Thriller','The Mysterious Affair at Styles','Agatha Christie','The Mysterious Affair at Styles'),
 ('Mystery & Gothic Thriller','Strange Case of Dr Jekyll and Mr Hyde','Robert Louis Stevenson','The Strange Case of Dr. Jekyll and Mr. Hyde'),
 ('Mystery & Gothic Thriller','Dracula','Bram Stoker','Dracula'),
 ('Sci-Fi & Adventure','The Time Machine','H. G. Wells','The Time Machine'),
 ('Sci-Fi & Adventure','The War of the Worlds','H. G. Wells','The War of the Worlds'),
 ('Sci-Fi & Adventure','Twenty Thousand Leagues Under the Seas','Jules Verne','Twenty Thousand Leagues under the Sea'),
 ('Sci-Fi & Adventure','A Princess of Mars','Edgar Rice Burroughs','A Princess of Mars'),
 ('Romance & Classics','Pride and Prejudice','Jane Austen','Pride and Prejudice'),
 ('Romance & Classics','Jane Eyre','Charlotte Brontë','Jane Eyre'),
 ('Romance & Classics','The Great Gatsby','F. Scott Fitzgerald','The Great Gatsby'),
 ('Romance & Classics','Anne of Green Gables','L. M. Montgomery','Anne of Green Gables'),
 ('Short Stories','The Gift of the Magi and Other Stories','O. Henry','Short Fiction'),
 ('Short Stories','Tales of Mystery and Imagination','Edgar Allan Poe','Short Fiction'),
 ('Short Stories','The Adventures of Sherlock Holmes','Arthur Conan Doyle','The Adventures of Sherlock Holmes'),
 ('Short Stories','Dubliners','James Joyce','Dubliners')]

def main():
 from PIL import Image
 frozen=DOC/'catalog-us-120.json';original_bytes=frozen.read_bytes();base=json.loads(original_bytes);assert len(base['books'])==120
 originals={b['id']:b for b in base['books']}
 # This also verifies that the original 120 EPUBs/covers have not been changed by supplementation.
 for b in base['books']:
  assert sha((ROOT/b['file']['path']).read_bytes())==b['file']['sha256']
  assert sha((ROOT/b['cover']['path']).read_bytes())==b['cover']['sha256']
  assert sha((ROOT/b['cover']['master']).read_bytes())==b['cover']['master_sha256']
 new_sources=json.loads((SUP/'all-source-books.json').read_text());assert len(new_sources)==3
 additions=[];verified=[]
 for s in new_sources:
  p=BASE/'books'/s['id'];b=json.loads((p/'record.json').read_text());meta=json.loads((p/'metadata.json').read_text());r=json.loads((p/'optimization-f.json').read_text());assert b['id'] not in originals
  assert b['file']==meta['file']==r['file'];assert sha((p/'book.epub').read_bytes())==b['file']['sha256'];assert sha((p/'original/book.epub').read_bytes())==s['file']['sha256']
  qa=inspect_epub(p/'book.epub');assert qa['structural_status']=='passed',qa['errors'];check=json.loads((p/'epubcheck-f.json').read_text());assert not any(x['severity'] in ['WARNING','ERROR','FATAL'] for x in check['messages'])
  validate_content(p/'original/book.epub',p/'book.epub',{'C':r['layout']})
  with zipfile.ZipFile(p/'book.epub') as z:
   opf=E.fromstring(z.read('epub/content.opf'));covers=[i for i in opf.findall('o:manifest/o:item',NS) if 'cover-image' in i.attrib.get('properties','').split()];assert len(covers)==1
   assert z.read('epub/'+covers[0].attrib['href'])==(p/'cover-master.jpg').read_bytes()
   if s['id']=='se-pg-164-mercier-1872':
    figures=[n for n in z.namelist() if n.startswith('epub/images/img') and n.endswith('.jpg')];assert len(figures)==12
    notes=E.fromstring(z.read('epub/text/publication-notes.xhtml'));text=' '.join(notes.itertext());assert 'Mercier' in text and '1872' in text and 'CC0' not in text and 'Standard Ebooks' not in text
  assert Image.open(p/'cover.jpg').size==(700,1050);assert Image.open(p/'cover-thumb.jpg').size==(280,420)
  assert meta['abstract_en'].strip() and meta['description_text_en']==clean_description(meta['description_html_en'])
  assert b['publication_status']==meta['publication_status']=='draft' and b['download_url'] is None
  for name in ['cover-generated.png','cover-generation.json','description.txt','description.html','abstract.txt','LICENSE.md','original/content.opf','original/record.json']:assert (p/name).is_file(),name
  additions.append(b);verified.append({'id':b['id'],'title':b['title'],'epubcheck':'passed_zero_warnings','source_text_and_images_preserved':True,'embedded_cover_matches_master':True,'sha256':b['file']['sha256']})
 catalog={**base,'generated_at':'2026-12-11','publication_status':'draft','catalog_revision':'2026-12-11-f1-123-local','frozen_base':{'path':str(frozen.relative_to(ROOT)),'sha256':sha(original_bytes),'books':120},'notes':'123 local F editions. Three added titles are draft only; deployed 120-book test catalog unchanged.','books':base['books']+additions}
 assert len({b['id'] for b in catalog['books']})==123
 for dest in [DOC/'catalog-us-123.json',BASE/'catalog-f-123.json']:dest.write_text(json.dumps(catalog,ensure_ascii=False,indent=2)+'\n')
 audit=[]
 for group,requested,author,title in REQUESTS:
  matched=[b for b in catalog['books'] if b['title']==title and author in b['authors']];assert len(matched)==1,(requested,matched);b=matched[0];status='already_present' if b['id'] in originals else 'added'
  item={'group':group,'requested':requested,'matched_title':b['title'],'authors':b['authors'],'id':b['id'],'status':status,'file':b['file']['path']}
  if author in ['O. Henry','Edgar Allan Poe']:
   wanted=['The Gift of the Magi'] if author=='O. Henry' else ['The Telltale Heart','The Fall of the House of Usher','The Murders in the Rue Morgue']
   with zipfile.ZipFile(ROOT/b['file']['path']) as z:
    tree=E.fromstring(z.read('epub/toc.xhtml'));links=[(' '.join(''.join(a.itertext()).split()),a.attrib['href']) for a in tree.findall('.//x:a',NS)];selected=[]
    for name in wanted:
     found=[href for label,href in links if label==name];assert len(found)==1,(name,found);selected.append({'title':name,'href':found[0]})
   item.update(status='covered_in_existing_collection',stories=selected,note='Existing Short Fiction is a broader collection, not the same named anthology; no duplicate book created.')
  audit.append(item)
 assert len(audit)==16 and sum(a['status']=='added' for a in audit)==3
 (SUP/'recommendation-audit.json').write_text(json.dumps(audit,ensure_ascii=False,indent=2)+'\n')
 report={'requested_items':16,'already_covered':13,'new_books':3,'total_local_books':123,'old_120_epubs_and_covers_unchanged':True,'deployed_catalog_modified':False,'app_modified_by_this_task':False,'new_books_verification':verified}
 (SUP/'verification.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
 # Reuse the existing local preview style; write separate 123-book files, not the frozen 120 preview.
 cards=[]
 for b in additions:
  id=b['id'];e=html.escape;search=' '.join([b['title'],*b['authors'],b['category'],b['category_zh']]).lower()
  cards.append(f'<article data-search="{e(search,quote=True)}"><a href="{id}/book.epub"><img loading="lazy" src="{id}/cover.jpg" alt="{e(b["title"],quote=True)} cover" width="280" height="420"></a><div class="copy"><div class="category">{e(b["category_zh"])}</div><h2>{e(b["title"])}</h2><p class="author">{e(", ".join(b["authors"]))}</p><p class="brief">{e(b["abstract"])}</p><nav><a href="{id}/book.epub">EPUB</a><a href="{id}/metadata.json">资料</a><a href="{id}/cover-master.jpg">封面</a></nav></div></article>')
 preview=(BASE/'books/index.html').read_text();assert preview.count('<article ')==120;preview=preview.replace('</div></main>',''.join(cards)+'</div></main>',1).replace('120 本本地交付素材','123 本本地交付素材');assert preview.count('<article ')==123;(BASE/'books/index-123.html').write_text(preview)
 lines=['# 123 本英文书库 · 本地 F 扩展版','','原 120 本测试目录保持不变；新增三本尚未上传服务端。','', '[打开 123 本封面预览](index-123.html)','','| 书名 | 作者 | 目录 | 资料 |','| --- | --- | --- | --- |']
 for b in catalog['books']:lines.append(f'| [{b["title"]}]({b["id"]}/book.epub) | {", ".join(b["authors"])} | [{b["id"]}]({b["id"]}/) | [metadata]({b["id"]}/metadata.json) |')
 (BASE/'books/README-123.md').write_text('\n'.join(lines)+'\n')
 with (BASE/'catalog-f-123.csv').open('w',newline='',encoding='utf-8-sig') as f:
  w=csv.writer(f);w.writerow(['id','title','authors','category','epub_path','cover_path','metadata_path','epub_sha256'])
  for b in catalog['books']:w.writerow([b['id'],b['title'],', '.join(b['authors']),b['category'],b['file']['path'],b['cover']['path'],b['metadata_file'],b['file']['sha256']])
 with zipfile.ZipFile(SUP/'LucidRead-3-additional-F-books.zip','w',zipfile.ZIP_DEFLATED) as z:
  for b in additions:
   folder=BASE/'books'/b['id']
   for name in ['book.epub','cover-master.jpg','cover.jpg','cover-thumb.jpg','metadata.json','abstract.txt','description.txt','description.html','LICENSE.md']:
    z.write(folder/name,b['id']+'/'+name)
  for name in ['verification.json','recommendation-audit.json']:z.write(SUP/name,name)
 assert frozen.read_bytes()==original_bytes
 print(json.dumps(report,ensure_ascii=False,indent=2))
if __name__=='__main__':main()

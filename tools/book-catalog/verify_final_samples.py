#!/usr/bin/env python3
"""Independent output checks against immutable D samples, including TOC order."""
import json
import posixpath
import zipfile
import xml.etree.ElementTree as E
from pathlib import Path
from urllib.parse import urlsplit
from make_refined_samples import ROOT,NS,sha
from make_final_samples import OUT,REMOVED,NOTES,clean_links

def check():
 from PIL import Image
 before={b['slug']:b for b in json.loads((ROOT/'output/book-catalog-v1.2.0/comparison-5-d/manifest.json').read_text())['books']}
 results=json.loads((OUT/'manifest.json').read_text())['books'];assert len(results)==5
 for b in results:
  old=before[b['slug']];source=ROOT/old['path'];assert sha(source.read_bytes())==old['sha256']
  dest=ROOT/b['path'];assert sha(dest.read_bytes())==b['sha256']
  with zipfile.ZipFile(source) as a,zipfile.ZipFile(dest) as z:
   assert z.testzip() is None
   original=E.fromstring(a.read('epub/content.opf'));current=E.fromstring(z.read('epub/content.opf'))
   def order(opf):
    items={i.attrib['id']:posixpath.normpath('epub/'+i.attrib['href']) for i in opf.findall('o:manifest/o:item',NS)}
    return [items[i.attrib['idref']] for i in opf.findall('o:spine/o:itemref',NS)]
   spine=order(current);assert spine==[n for n in order(original) if n not in REMOVED]
   assert not REMOVED.intersection(z.namelist())
   # Images, fonts, all chapters/poetry and endnotes are unchanged; only ancillary references may redirect.
   for n in a.namelist():
    if n in REMOVED|{NOTES,'epub/toc.xhtml','epub/content.opf','epub/images/lucidread-designed-cover.jpg'}:continue
    original_data=a.read(n);new=z.read(n)
    if n.endswith('.xhtml'):
     assert E.tostring(E.fromstring(clean_links(original_data.decode(),n)))==E.tostring(E.fromstring(new)),n
    else:assert original_data==new,n
   for n in z.namelist():
    if not n.endswith('.xhtml'):continue
    doc=E.fromstring(z.read(n))
    for e in doc.iter():
     for k in ['href','src']:
      href=e.attrib.get(k)
      if not href:continue
      u=urlsplit(href)
      if u.scheme or u.netloc:continue
      target=posixpath.normpath(posixpath.join(posixpath.dirname(n),u.path)) if u.path else n
      assert target not in REMOVED,(n,href)
      assert target in z.namelist(),(n,href)
      if u.fragment:
       assert any(x.attrib.get('id')==u.fragment for x in E.fromstring(z.read(target)).iter()),(n,href)
   nav=E.fromstring(z.read('epub/toc.xhtml'));toc=next(n for n in nav.findall('.//x:nav',NS) if n.attrib.get('{http://www.idpf.org/2007/ops}type')=='toc')
   targets=[posixpath.normpath('epub/'+urlsplit(a.attrib['href']).path) for a in toc.findall('.//x:a',NS)]
   indexes=[spine.index(n) for n in targets];assert indexes==sorted(indexes)
   assert targets.count(NOTES)==1
   covers=[i for i in current.findall('o:manifest/o:item',NS) if 'cover-image' in i.attrib.get('properties','').split()];assert len(covers)==1
   cover=covers[0];assert cover.attrib['media-type']=='image/jpeg'
   assert current.find("o:metadata/o:meta[@name='cover']",NS).attrib['content']==cover.attrib['id']
   master=ROOT/b['cover_master'];assert z.read('epub/'+cover.attrib['href'])==master.read_bytes();assert sha(master.read_bytes())==b['cover_sha256']
   assert Image.open(master).size==tuple(b['cover_dimensions'])
   assert Image.open(master.parent/'cover-web.jpg').size==(700,1050)
   assert Image.open(master.parent/'cover-thumb.jpg').size==(280,420)
   assert current.find('o:metadata/d:rights',NS).text==original.find('o:metadata/d:rights',NS).text
   assert current.find('o:metadata/d:identifier',NS).text!=original.find('o:metadata/d:identifier',NS).text
  print('Verified content, illustrations, navigation, cover:',b['slug'])
 for name in ['LucidRead-5-books-F-ai.zip','LucidRead-5-AI-covers.zip']:
  with zipfile.ZipFile(OUT/name) as z:assert z.testzip() is None
 print('All 5 F samples and both ZIPs passed.')
if __name__=='__main__':check()

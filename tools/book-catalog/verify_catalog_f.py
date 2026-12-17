#!/usr/bin/env python3
"""Audit all published local F deliverables against the frozen pre-optimization catalog."""
import json
import zipfile
import xml.etree.ElementTree as E
from pathlib import Path
from PIL import Image
from optimize_catalog_f import BASE,WORK,PROFILE,ROOT,NS,sha,validate_content,clean_description
from prepare_catalog import inspect_epub

def main():
 old=json.loads((WORK/'source-catalog.json').read_text())['books'];current=json.loads((BASE/'catalog-f.json').read_text());lookup={b['id']:b for b in current['books']};assert len(old)==len(lookup)==120
 count=0;removed=0;parts=0;total=0;styles={}
 for b in old:
  id=b['id'];folder=BASE/'books'/id;r=json.loads((folder/'optimization-f.json').read_text());m=json.loads((folder/'metadata.json').read_text());c=lookup[id]
  assert r['profile']==PROFILE and c['publication_status']==m['publication_status']=='draft' and c['download_url'] is None
  assert sha((folder/'original/book.epub').read_bytes())==b['file']['sha256']
  assert sha((folder/'original/cover.jpg').read_bytes())==b['cover']['sha256']
  assert sha((folder/'book.epub').read_bytes())==r['file']['sha256']==c['file']['sha256']==m['file']['sha256']
  assert c['original_file']['sha256']==b['file']['sha256'];assert c['original_cover']['sha256']==b['cover']['sha256']
  assert m['title']==b['title'] and m['authors']==b['authors'] and m['translators']==b['translators']
  assert m['abstract_en']==b['abstract'] and m['description_html_en']==b['description_html']
  assert m['abstract_en'].strip() and m['description_text_en'].strip()
  assert (folder/'abstract.txt').read_text().strip()==b['abstract'].strip()
  assert (folder/'description.txt').read_text().strip()==clean_description(b['description_html'])
  assert (folder/'description.html').read_text().strip()==b['description_html'].strip()
  assert m['access']=={'content_price':0,'feature_access':'existing_app_trial_and_subscription','trial_days':3}
  assert m['source']['commit']==b['source_commit'];assert (folder/'LICENSE.md').is_file()
  for n,size in [('cover.jpg',(700,1050)),('cover-thumb.jpg',(280,420))]:assert Image.open(folder/n).size==size
  assert sha((folder/'cover.jpg').read_bytes())==c['cover']['sha256'];assert sha((folder/'cover-master.jpg').read_bytes())==c['cover']['master_sha256']
  with zipfile.ZipFile(folder/'book.epub') as z:
   assert z.testzip() is None;assert z.read('epub/content.opf')==(folder/'content.opf').read_bytes();opf=E.fromstring(z.read('epub/content.opf'))
   assert opf.find('o:metadata/d:title',NS).text==b['title']
   primary=[x for x in opf.findall('o:manifest/o:item',NS) if 'cover-image' in x.attrib.get('properties','').split()];assert len(primary)==1 and primary[0].attrib['media-type']=='image/jpeg'
   assert z.read('epub/'+primary[0].attrib['href'])==(folder/'cover-master.jpg').read_bytes()
   assert opf.find("o:metadata/o:meta[@name='cover']",NS).attrib['content']==primary[0].attrib['id']
  check=json.loads((folder/'epubcheck-f.json').read_text());assert not any(x['severity'] in ['FATAL','ERROR','WARNING'] for x in check['messages'])
  qa=inspect_epub(folder/'book.epub');assert qa['structural_status']=='passed',qa['errors']
  validate_content(folder/'original/book.epub',folder/'book.epub',{'C':r['layout']})
  layout=r['layout'];parts+=len(layout['parts_merged']);removed+=layout['spine_before']-qa['spine_items'];total+=(folder/'book.epub').stat().st_size;styles[r['cover']['style']]=styles.get(r['cover']['style'],0)+1
  for name in ['cover-generated.png','cover-generation.json','record.json','optimization-f.json','original/content.opf','original/record.json']:assert (folder/name).is_file(),(id,name)
  count+=1
 report={'profile':PROFILE,'verified_books':count,'epubcheck_zero_warnings':count,'content_and_original_illustrations_verified':count,'covers_match_embedded':count,'descriptions_complete':count,'source_backups_verified':count,'net_reading_documents_removed':removed,'pure_part_dividers_merged':parts,'epub_bytes':total,'styles':styles,'app_qa':'not_run','hosted':False}
 (BASE/'verification-f.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n');print(json.dumps(report,ensure_ascii=False,indent=2))
if __name__=='__main__':main()

#!/usr/bin/env python3
"""Verify D/E cover declarations, exported covers, unchanged text and source files."""
import hashlib
import json
import posixpath
import xml.etree.ElementTree as E
import zipfile
from pathlib import Path
from PIL import Image

ROOT=Path(__file__).resolve().parents[2];OUT=ROOT/'output/book-catalog-v1.2.0/comparison-5-d'
NS={'o':'http://www.idpf.org/2007/opf','x':'http://www.w3.org/1999/xhtml','d':'http://purl.org/dc/elements/1.1/'}
manifest=json.loads((OUT/'manifest.json').read_text());old=json.loads((ROOT/'output/book-catalog-v1.2.0/comparison-5-c/manifest.json').read_text());sources={b['slug']:b for b in old['books']}
assert len(manifest['books'])==5

def sha(data):return hashlib.sha256(data).hexdigest()
def check_cover(path,master):
    with zipfile.ZipFile(path) as z:
        assert z.testzip() is None
        opf=E.fromstring(z.read('epub/content.opf'))
        covers=[e for e in opf.findall('o:manifest/o:item',NS) if 'cover-image' in e.attrib.get('properties','').split()]
        assert len(covers)==1 and covers[0].attrib['media-type']=='image/jpeg'
        assert opf.find("o:metadata/o:meta[@name='cover']",NS).attrib['content']==covers[0].attrib['id']
        assert z.read(posixpath.normpath('epub/'+covers[0].attrib['href']))==master.read_bytes()
        assert z.infolist()[0].filename=='mimetype' and z.infolist()[0].compress_type==zipfile.ZIP_STORED
        return opf

def check_report(path):
    r=json.loads(path.read_text());assert not any(m['severity'] in ['WARNING','ERROR','FATAL'] for m in r['messages'])

for b in manifest['books']:
    source=ROOT/sources[b['slug']]['path'];assert sha(source.read_bytes())==sources[b['slug']]['sha256']
    path=ROOT/b['path'];assert sha(path.read_bytes())==b['sha256'];cover=b['catalog_cover'];master=ROOT/cover['master']
    assert sha(master.read_bytes())==cover['master_sha256']==b['cover_sha256']
    opf=check_cover(path,master);check_report(ROOT/b['epubcheck_report'])
    for role,size in [('master',(2100,3150)),('web',(700,1050)),('thumbnail',(280,420))]:
        with Image.open(ROOT/cover[role]) as image:
            image.verify()
        with Image.open(ROOT/cover[role]) as image:assert image.size==size
    with zipfile.ZipFile(source) as before,zipfile.ZipFile(path) as after:
        old_opf=E.fromstring(before.read('epub/content.opf'))
        assert E.tostring(old_opf.find('o:spine',NS))==E.tostring(opf.find('o:spine',NS))
        for name in before.namelist():
            if name.endswith('.xhtml') and not name.endswith('publication-notes.xhtml'):
                assert E.tostring(E.fromstring(before.read(name)).find('x:body',NS))==E.tostring(E.fromstring(after.read(name)).find('x:body',NS))
        notes=after.read('epub/text/publication-notes.xhtml').decode()
        assert 'CC0' in notes and 'uncopyright.xhtml' in notes
        assert 'many hours of hard work' not in notes and 'volunteer-driven project' not in notes
    assert len(b['promotional_paragraphs_removed'])==2
ai=json.loads((OUT/'ai-cover-preview/sample-E.json').read_text());ai_path=ROOT/ai['path']
assert sha(ai_path.read_bytes())==ai['sha256']
check_cover(ai_path,ROOT/ai['cover_master']);check_report(OUT/'ai-cover-preview/epubcheck-E.json')
for archive_name,expected in [('LucidRead-5-books-D-refined.zip',5),('LucidRead-5-catalog-covers.zip',0)]:
    with zipfile.ZipFile(OUT/archive_name) as z:
        assert z.testzip() is None
        assert len([n for n in z.namelist() if n.endswith('.epub')])==expected
        if expected:
            for b in manifest['books']:
                p=ROOT/b['path'];assert z.read(str(p.relative_to(OUT)))==p.read_bytes()
        else:
            for b in manifest['books']:
                p=ROOT/b['catalog_cover']['master'];assert z.read(str(p.relative_to(OUT)))==p.read_bytes()
result={'D_books':5,'AI_cover_E_books':1,'epubcheck_passed':6,'epubcheck_warnings':0,'primary_jpeg_cover_and_legacy_meta_valid':True,
        'exported_covers_equal_embedded_covers':True,'original_C_unchanged':True,'poetry_and_main_text_unchanged':True,
        'no_added_cover_page':True,'catalog_cover_sizes':[[2100,3150],[700,1050],[280,420]],'app_modified':False,'on_device_visual_acceptance':'pending'}
(OUT/'verification.json').write_text(json.dumps(result,indent=2)+'\n');print(json.dumps(result,ensure_ascii=False,indent=2))

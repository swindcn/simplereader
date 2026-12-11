#!/usr/bin/env python3
"""Verify final C files, unchanged baselines, ordered TOC and packaged bundle."""
import hashlib
import json
import posixpath
import xml.etree.ElementTree as E
import zipfile
from pathlib import Path
from urllib.parse import urlsplit,unquote

ROOT=Path(__file__).resolve().parents[2]
OUT=ROOT/'output/book-catalog-v1.2.0/comparison-5-c'
NS={'o':'http://www.idpf.org/2007/opf','x':'http://www.w3.org/1999/xhtml'}
EP='http://www.idpf.org/2007/ops'
manifest=json.loads((OUT/'manifest.json').read_text())
old=json.loads((ROOT/'output/book-catalog-v1.2.0/comparison-5/comparison-manifest.json').read_text())
baselines={b['slug']:b for b in old['books']}
assert len(manifest['books'])==5
warnings=0
for b in manifest['books']:
    p=ROOT/b['path'];assert hashlib.sha256(p.read_bytes()).hexdigest()==b['sha256']
    for v in baselines[b['slug']]['variants'].values():
        assert hashlib.sha256((ROOT/v['path']).read_bytes()).hexdigest()==v['sha256']
    report=json.loads((ROOT/b['epubcheck_report']).read_text())
    assert not any(m['severity'] in ['ERROR','FATAL'] for m in report['messages'])
    warnings+=sum(m['severity']=='WARNING' for m in report['messages'])
    with zipfile.ZipFile(p) as z:
        assert z.testzip() is None
        opf=E.fromstring(z.read('epub/content.opf'))
        items={e.attrib['id']:'epub/'+e.attrib['href'] for e in opf.findall('o:manifest/o:item',NS)}
        spine=[items[e.attrib['idref']] for e in opf.findall('o:spine/o:itemref',NS)]
        assert len(spine)==b['spine_after']
        assert all(p not in spine for p in b['redirects'])
        assert spine[-1]==b['notes_path']
        toc=E.fromstring(z.read('epub/toc.xhtml'))
        toc_nav=next(e for e in toc.iter('{'+NS['x']+'}nav') if 'toc' in e.attrib.get('{'+EP+'}type','').split())
        ranks=[]
        for a in toc_nav.findall('.//x:a',NS):
            u=urlsplit(a.attrib['href'])
            if u.scheme:continue
            target=posixpath.normpath(posixpath.join('epub',unquote(u.path)))
            assert target in spine,(b['title'],target)
            ids={e.attrib['id']:i for i,e in enumerate(E.fromstring(z.read(target)).iter()) if 'id' in e.attrib}
            fragment=unquote(u.fragment)
            if fragment:assert fragment in ids
            ranks.append((spine.index(target),ids[fragment] if fragment else 0))
        assert ranks==sorted(ranks),(b['title'],'TOC reading order')
        if b['slug']=='alice-in-wonderland':
            assert 'epub/text/halftitlepage.xhtml' not in spine
            assert 'epub/text/epigraph.xhtml' in spine and 'epub/text/frontispiece.xhtml' in spine
        if b['slug']=='middlemarch':assert len(b['parts_merged'])==8
archive=OUT/'LucidRead-5-books-C-streamlined.zip'
with zipfile.ZipFile(archive) as z:
    assert z.testzip() is None
    assert len([n for n in z.namelist() if n.endswith('.epub')])==5
    for b in manifest['books']:
        p=ROOT/b['path'];assert z.read(str(p.relative_to(OUT)))==p.read_bytes()
assert warnings==0,warnings
result={'books':5,'epubcheck_passed':5,'epubcheck_warnings':warnings,
        'toc_targets_and_fragments_valid':True,'toc_reading_order_valid':True,
        'original_A_B_unchanged':True,'alice_halftitle_not_separate':True,
        'middlemarch_part_headings_merged':8,
        'net_fewer_reading_documents':sum(b['net_fewer_reading_documents'] for b in manifest['books']),
        'bundle_bytes':archive.stat().st_size}
(OUT/'verification.json').write_text(json.dumps(result,indent=2)+'\n')
print(json.dumps(result,ensure_ascii=False,indent=2))

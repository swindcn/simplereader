#!/usr/bin/env python3
"""Independently verify catalog count, assets, and structural report integrity."""
import hashlib
import json
import zipfile
import xml.etree.ElementTree as ET
from collections import Counter
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
doc=ROOT/'docs/book-catalog/catalog-us-120.json'
catalog=json.loads(doc.read_text())
books=catalog['books']
assert len(books)==120, f'expected 120 books, got {len(books)}'
assert not catalog['failures'], catalog['failures']
assert len({b['id'] for b in books})==120
assert len({b['source_url'] for b in books})==120
assert len({(b['title'].casefold(), tuple(b['authors'])) for b in books})==120
counts=Counter()
for b in books:
    assert b['target_territories']==['US']
    assert b['publication_status']=='draft' and b['download_url'] is None
    assert not b['rights']['global_distribution_approved']
    assert b['qa']['structural_status']=='passed', (b['title'],b['qa']['errors'])
    assert b['qa']['epubcheck']['status']=='passed'
    assert b['qa']['epubcheck']['file_sha256']==b['file']['sha256']
    diagnostics=json.loads((ROOT/b['qa']['epubcheck']['report']).read_text())
    assert not any(m['severity'] in ('ERROR','FATAL') for m in diagnostics.get('messages', []))
    assert len(b['source_commit'])==40
    assert b['source_commit'] in b['immutable_source_url']
    for path,key in [(b['file']['path'],b['file']['sha256']),
                     (b['source_archive'],b['source_archive_sha256']),
                     (b['cover']['path'],b['cover']['sha256'])]:
        data=(ROOT/path).read_bytes()
        assert hashlib.sha256(data).hexdigest()==key,path
    assert (ROOT/b['file']['path']).stat().st_size==b['file']['bytes']
    assert 'CC0' in (ROOT/b['rights']['license_file']).read_text()
    changed={r['path'] for r in b['normalizations']}
    with zipfile.ZipFile(ROOT/b['source_archive']) as original, zipfile.ZipFile(ROOT/b['file']['path']) as packaged:
        for name in original.namelist():
            parts=name.split('/',1)
            if len(parts)!=2 or not parts[1].startswith('src/') or name.endswith('/'):
                continue
            relative=parts[1][4:]
            before=original.read(name);after=packaged.read(relative)
            if relative=='mimetype':
                assert before.strip()==after==b'application/epub+zip'
            elif relative not in changed:
                assert before==after, (b['title'],relative,'unexpected source change')
            else:
                a=ET.fromstring(before);c=ET.fromstring(after)
                aa=list(a.iter());cc=list(c.iter())
                assert len(aa)==len(cc)
                labels={e.attrib['id']: ' '.join(''.join(e.itertext()).split()) for e in aa if 'id' in e.attrib}
                for x,y in zip(aa,cc):
                    assert x.tag==y.tag and x.text==y.text and x.tail==y.tail
                    attrs=dict(x.attrib)
                    if x.tag.endswith('}nav') and 'aria-labelledby' in attrs and 'title' not in attrs:
                        refs=attrs.pop('aria-labelledby').split()
                        attrs['title']=' '.join(labels[ref] for ref in refs)
                    assert attrs==y.attrib, (b['title'],relative,'unexpected markup change')
    counts[b['category_zh']]+=1
print(json.dumps({'books':len(books),'structure_passed':120,'checksums_verified':360,'source_content_preserved':120,
                  'categories':counts,'publication_status':'draft'},ensure_ascii=False,indent=2))

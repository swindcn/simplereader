#!/usr/bin/env python3
"""Local F2 editions: one compressed cover page; remove unused publisher frontmatter.

Never overwrites F1, source backups, bookstore art or deployed assets. No network.
"""
import argparse
import copy
import html
import io
import json
import posixpath
import re
import subprocess
import uuid
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import xml.etree.ElementTree as ET
from PIL import Image
from prepare_catalog import ROOT, sha, dump, inspect_epub

BASE = ROOT / 'output/book-catalog-v1.2.0'
PROFILE = 'lucidread-epub-f-2.0.0'
OPF = 'epub/content.opf'
NOTES = 'epub/text/publication-notes.xhtml'
COVER = 'epub/text/lucidread-cover.xhtml'
IMAGE = 'epub/images/lucidread-designed-cover.jpg'
# Only the already-consolidated publisher pages, never an author's preface/poem.
STALE = {'epub/text/' + n + '.xhtml' for n in ('imprint', 'titlepage', 'halftitlepage')}
OLD_IMAGES = {'epub/images/' + n + '.svg' for n in ('cover', 'logo', 'titlepage')}
PROMO = re.compile(r'volunteer-driven project|product of many hours of hard work|download this and other ebooks|https?://[^\s"<>]*(?:/donate\b|/donations\b|patreon\.com)', re.I)


def read_epub(path):
    with zipfile.ZipFile(path) as z:
        assert z.testzip() is None
        return {n: z.read(n) for n in z.namelist()}


def spine_paths(files):
    opf = ET.fromstring(files[OPF])
    items = {e.attrib['id']: 'epub/' + e.attrib['href'] for e in opf.findall('{*}manifest/{*}item')}
    return [items[e.attrib['idref']] for e in opf.findall('{*}spine/{*}itemref')]


def audit(files):
    spine = set(spine_paths(files))
    docs = []
    for n, data in files.items():
        if not n.endswith('.xhtml'):
            continue
        root = ET.fromstring(data)
        body = root.find('{*}body')
        text = ' '.join(''.join(body.itertext()).split())
        links = [e.attrib['href'] for e in root.iter() if e.attrib.get('href', '').startswith(('https://', 'http://'))]
        matches = PROMO.findall(text + ' ' + ' '.join(links))
        if links or matches:
            docs.append({'path': n, 'in_reading_order': n in spine,
                         'purpose': 'source_and_license' if n == NOTES else 'unused_publisher_page' if n in STALE else 'work_content',
                         'external_links': links, 'promotion_matches': matches})
    return docs


def compress_cover(data):
    master = Image.open(io.BytesIO(data)).convert('RGB')
    # Keep typography clear: prioritize resolution, then moderate JPEG quality.
    for bounds in ((800, 1200), (720, 1080), (640, 960), (600, 900)):
        im = master.copy()
        im.thumbnail(bounds, Image.Resampling.LANCZOS)
        for quality in (80, 76, 72, 68, 64):
            out = io.BytesIO()
            im.save(out, 'JPEG', quality=quality, optimize=True, progressive=True)
            result = out.getvalue()
            if len(result) <= 180 * 1024:
                return result, im.size, quality
    raise ValueError('Cover exceeds compression budget')


def transform(files, title, authors, cover, dimensions):
    files = dict(files)
    before_spine = spine_paths(files)
    if set(before_spine) & STALE:
        raise ValueError('Expected publisher pages already removed from reading order')
    if COVER in files:
        raise ValueError('Already has F2 cover')
    removed = STALE & files.keys()
    # Only delete obsolete art when no surviving document/CSS/resource references it.
    for name in OLD_IMAGES & files.keys():
        referenced = False
        for owner, data in files.items():
            if owner in removed or owner == OPF or owner in OLD_IMAGES:
                continue
            if owner.endswith(('.xhtml', '.svg', '.css')):
                relative = posixpath.relpath(name, posixpath.dirname(owner))
                if relative in data.decode():
                    referenced = True
                    break
        if not referenced:
            removed.add(name)
    for n in removed:
        files.pop(n)
    opf = files[OPF].decode()
    def item(match):
        attrs = dict(re.findall(r'([\w:-]+)="([^"]*)"', match[0]))
        return '' if 'epub/' + attrs['href'] in removed else match[0]
    opf = re.sub(r'<item\b[^>]*/>', item, opf)
    old = ET.fromstring(files[OPF])
    uid_id = old.attrib['unique-identifier']
    identifier = next(e.text for e in old.findall('{*}metadata/{http://purl.org/dc/elements/1.1/}identifier') if e.attrib.get('id') == uid_id)
    new_identifier = 'urn:uuid:' + str(uuid.uuid5(uuid.NAMESPACE_URL, identifier + '/lucidread-f2-cover'))
    opf = opf.replace('>' + identifier + '</dc:identifier>', '>' + new_identifier + '</dc:identifier>')
    opf = re.sub(r'(<meta property="dcterms:modified">).*?(</meta>)', r'\g<1>2026-12-12T00:00:00Z\2', opf)
    opf = opf.replace('</manifest>', '<item id="lucidread-cover-page" href="text/lucidread-cover.xhtml" media-type="application/xhtml+xml" properties="svg"/></manifest>')
    opf = re.sub(r'(<spine\b[^>]*>)', r'\1<itemref idref="lucidread-cover-page"/>', opf)
    files[OPF] = opf.encode()
    w, h = dimensions
    label = html.escape(title + ' — ' + ', '.join(authors), quote=True)
    # A reflowable cover compatible with Readium, which chooses layout per book.
    # SVG meet fits artwork without cropping; viewport height prevents font-driven pagination.
    files[COVER] = f'''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="en" class="lr-cover-document">
<head><title>Cover — {html.escape(title)}</title><meta name="viewport" content="width=device-width, initial-scale=1.0"/>
<style>html.lr-cover-document,html.lr-cover-document body{{margin:0!important;padding:0!important;width:100%!important;height:100vh!important;min-height:0!important;max-width:none!important;overflow:hidden!important}}html.lr-cover-document svg{{display:block!important;margin:0!important;padding:0!important;width:100%!important;height:100%!important;max-width:100%!important;max-height:100vh!important}}</style></head>
<body epub:type="cover"><svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{w}" height="{h}" viewBox="0 0 {w} {h}" preserveAspectRatio="xMidYMid meet" role="img" aria-label="{label}"><title>{label}</title><image width="{w}" height="{h}" xlink:href="../images/lucidread-designed-cover.jpg"/></svg></body></html>'''.encode()
    files[IMAGE] = cover
    # The original concise attribution and US/CC0 notices remain at the end.
    files[NOTES] = files[NOTES].replace(b'for this LucidRead sample', b'for this LucidRead edition')
    assert spine_paths(files) == [COVER] + before_spine
    # Unaltered work content, styles, navigation, illustrations and other resources.
    return files, sorted(removed), new_identifier


def write_epub(files, path):
    with zipfile.ZipFile(path, 'w') as z:
        for n in ['mimetype', *sorted(n for n in files if n != 'mimetype')]:
            z.writestr(n, files[n], compress_type=zipfile.ZIP_STORED if n == 'mimetype' else zipfile.ZIP_DEFLATED)


def process(entry):
    source = ROOT / entry['file']['path']
    assert sha(source.read_bytes()) == entry['file']['sha256']
    folder = source.parent / 'f2'
    folder.mkdir(exist_ok=True)
    original = read_epub(source)
    cover, dimensions, quality = compress_cover(original[IMAGE])
    files, removed, identifier = transform(original, entry['title'], entry['authors'], cover, dimensions)
    changed = {OPF, NOTES, IMAGE}
    assert all(files[n] == data for n, data in original.items() if n not in removed and n not in changed)
    before_audit, after_audit = audit(original), audit(files)
    assert not any(d['promotion_matches'] for d in after_audit), after_audit
    dest = folder / 'book.epub'
    write_epub(files, dest)
    structural = inspect_epub(dest)
    assert structural['structural_status'] == 'passed', structural
    jar = BASE / 'tooling/epubcheck-5.4.0/epubcheck.jar'
    java = '/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java'
    check = folder / 'epubcheck-f2.json'
    run = subprocess.run([java, '-Xmx256m', '-jar', jar.name, str(dest), '--json', str(check)], cwd=jar.parent, capture_output=True, text=True, timeout=150)
    (folder / 'epubcheck-f2.log').write_text(run.stdout + run.stderr)
    report = json.loads(check.read_text())
    assert run.returncode == 0 and not any(m['severity'] in ('WARNING','ERROR','FATAL') for m in report['messages']), run.stdout + run.stderr
    (folder / 'cover-embedded.jpg').write_bytes(cover)
    file = {'path': str(dest.relative_to(ROOT)), 'format':'application/epub+zip', 'bytes':dest.stat().st_size, 'sha256':sha(dest.read_bytes()), 'build_kind':PROFILE}
    record = {'id':entry['id'], 'title':entry['title'], 'file':file, 'previous_file':entry['file'], 'package_identifier':identifier,
              'removed_resources':removed, 'audit_before':before_audit, 'audit_after':after_audit,
              'cover':{'path':str((folder/'cover-embedded.jpg').relative_to(ROOT)), 'bytes':len(cover), 'dimensions':dimensions, 'quality':quality, 'sha256':sha(cover)},
              'verification':{'retained_resources':'byte_identical_except_opf_notes_and_cover', 'reading_order':'one_cover_then_exact_F1_order', 'epubcheck':'zero_errors_zero_warnings', 'app_readium':'not_run', 'voiceover':'not_run'}, 'published':False}
    dump(folder / 'verification.json', record)
    result = copy.deepcopy(entry)
    result['previous_file'] = entry['file']
    result['file'] = file
    result['qa'] = {'structural_status':'passed','epubcheck':{'status':'passed','report':str(check.relative_to(ROOT)), 'file_sha256':file['sha256']},'app_readium':'not_run','voiceover':'not_run','tts':'not_run'}
    result['optimization'] = record
    result['cover']['embedded_matches_master'] = False
    result['cover']['embedded'] = record['cover']
    metadata = json.loads((ROOT / entry['metadata_file']).read_text())
    metadata.update(file=file, cover=result['cover'], edition={'profile':PROFILE, 'version':2, 'automatic_update_existing_books':False, 'replaces_source_file':False})
    metadata['previous_file'] = entry['file']
    dump(folder/'metadata.json', metadata)
    result['metadata_file'] = str((folder/'metadata.json').relative_to(ROOT))
    assert sha(source.read_bytes()) == entry['file']['sha256']
    print('F2 validated: ' + entry['title'], flush=True)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--limit', type=int)
    args = parser.parse_args()
    source = json.loads((ROOT/'docs/book-catalog/catalog-us-123.json').read_text())
    books = source['books'][:args.limit] if args.limit else source['books']
    with ThreadPoolExecutor(max_workers=3) as pool:
        results = list(pool.map(process, books))
    if args.limit:
        return
    source['books'] = results
    source['edition_profile'] = PROFILE
    source['publication_status'] = 'draft'
    dump(ROOT/'docs/book-catalog/catalog-us-123-f2.json', source)
    records = [b['optimization'] for b in results]
    summary = {'books':len(records), 'profile':PROFILE, 'epub_bytes_before':sum(b['previous_file']['bytes'] for b in records), 'epub_bytes_after':sum(b['file']['bytes'] for b in records), 'cover_bytes':sum(b['cover']['bytes'] for b in records), 'cover_min_bytes':min(b['cover']['bytes'] for b in records), 'cover_max_bytes':max(b['cover']['bytes'] for b in records), 'unused_promotional_pages_removed':sum(len([a for a in b['audit_before'] if a['promotion_matches']]) for b in records), 'removed_resource_count':sum(len(b['removed_resources']) for b in records), 'epubcheck':'123_zero_errors_zero_warnings', 'published':False, 'books_detail':records}
    dump(BASE/'f2-verification.json', summary)
    cards = ''.join(f'<article><a href="{b["id"]}/f2/book.epub"><img src="{b["id"]}/f2/cover-embedded.jpg" alt="{html.escape(b["title"],quote=True)}"/><h2>{html.escape(b["title"])}</h2></a><p>{html.escape(", ".join(b["authors"]))}</p><p>{b["file"]["bytes"]/1024:.0f} KiB · EPUB F2</p></article>' for b in results)
    (BASE/'books/index-f2.html').write_text('<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>LucidRead F2 — 123 books</title><style>body{font-family:system-ui;margin:24px;background:#f6f3ed}main{display:grid;grid-template-columns:repeat(auto-fill,minmax(160px,1fr));gap:24px}img{width:100%;max-width:240px}h2{font-size:16px}a{color:inherit}p{font-size:13px}</style><h1>LucidRead F2 · Local preview</h1><p>123 compressed cover editions. Click a cover to download its EPUB. Not published.</p><main>'+cards+'</main></html>')
    print(json.dumps({k:v for k,v in summary.items() if k!='books_detail'}, indent=2))

if __name__ == '__main__':
    main()

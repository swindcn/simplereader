#!/usr/bin/env python3
"""Prepare a local, unpublished US English catalog from official SE source archives.

No source EPUB text is edited; OCF packaging is NOT the official compatibility build.
Uses no API token, restricted feed or standardebooks.org download path.
"""
from __future__ import annotations
import argparse
import concurrent.futures
import csv
import hashlib
import io
import html
import http.client
import json
import posixpath
import re
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[2]
NS = {'opf': 'http://www.idpf.org/2007/opf', 'dc': 'http://purl.org/dc/elements/1.1/',
      'x': 'http://www.w3.org/1999/xhtml', 'epub': 'http://www.idpf.org/2007/ops'}
UA = 'LucidRead-CatalogPreparation/1.2 (+https://www.wildgrassx.com; OpenAI-assisted)'
MAX_ARCHIVE = 80 * 1024 * 1024


def sha(data):
    return hashlib.sha256(data).hexdigest()


def dump(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n')


def fetch(url, path):
    if path.exists():
        return path.read_bytes()
    for attempt in range(3):
        try:
            req = urllib.request.Request(url, headers={'User-Agent': UA})
            with urllib.request.urlopen(req, timeout=40) as response:
                data = response.read(MAX_ARCHIVE + 1)
            if len(data) > MAX_ARCHIVE:
                raise ValueError('archive exceeds download limit')
            path.parent.mkdir(parents=True, exist_ok=True)
            temp = path.with_suffix('.partial')
            temp.write_bytes(data)
            temp.replace(path)
            return data
        except urllib.error.HTTPError as error:
            if error.code in (401, 403, 404, 429):
                raise  # no auth bypass, rate-limit retries or alternate identity
            if attempt == 2:
                raise
        except (OSError, TimeoutError, http.client.IncompleteRead):
            if attempt == 2:
                raise
        time.sleep(2 ** (attempt + 1))
    raise RuntimeError('unreachable')


def source_files(data):
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        if archive.testzip():
            raise ValueError('source archive CRC failed')
        if sum(i.file_size for i in archive.infolist()) > 250 * 1024 * 1024:
            raise ValueError('source archive expanded size exceeds limit')
        files = {}
        roots = set()
        for entry in archive.infolist():
            if entry.is_dir():
                continue
            parts = entry.filename.split('/')
            if '..' in parts or entry.filename.startswith('/'):
                raise ValueError('unsafe source archive path')
            roots.add(parts[0])
            relative = '/'.join(parts[1:])
            if relative in files:
                raise ValueError('duplicate source path')
            files[relative] = archive.read(entry)
        if len(roots) != 1:
            raise ValueError('multiple archive roots')
        commit = archive.comment.decode('ascii').strip()
        if not re.fullmatch(r'[0-9a-f]{40}', commit):
            raise ValueError('source archive lacks immutable commit identity')
        return files, commit


def pack_epub(files, destination):
    contents = {k[4:]: v for k, v in files.items() if k.startswith('src/')}
    if contents.get('mimetype', b'').strip() != b'application/epub+zip':
        raise ValueError('invalid source mimetype')
    # The EPUB navigation schema rejects aria-labelledby on these source navs.
    # Use the same accessible-name text in title, keeping the referenced heading,
    # IDs, links and body text intact. Record every transformation.
    normalizations = []
    for name, data in list(contents.items()):
        if not name.endswith('.xhtml'):
            continue
        text = data.decode('utf-8')
        if '<nav ' not in text or 'aria-labelledby=' not in text:
            continue
        tree = ET.fromstring(data)
        labels = {e.attrib['id']: ' '.join(''.join(e.itertext()).split())
                  for e in tree.iter() if 'id' in e.attrib}
        def normalize_nav(match):
            tag = match.group(0)
            label_match = re.search(r'aria-labelledby="([^"]+)"', tag)
            if not label_match or 'title=' in tag:
                return tag
            ids = label_match.group(1).split()
            if not all(key in labels for key in ids):
                return tag
            label = html.escape(' '.join(labels[key] for key in ids), quote=True)
            normalizations.append({'path':name,'change':'nav aria-labelledby to equivalent title; referenced heading retained',
                                   'label_ids':ids})
            return tag.replace(label_match.group(0), 'title="' + label + '"')
        contents[name] = re.sub(r'<nav\b[^>]*>', normalize_nav, text).encode('utf-8')
    destination.parent.mkdir(parents=True, exist_ok=True)
    staging = destination.with_suffix('.epub.partial')
    with zipfile.ZipFile(staging, 'w') as z:
        def add(name, data, compression):
            entry = zipfile.ZipInfo(name, (2026, 12, 9, 0, 0, 0))
            entry.compress_type = compression
            entry.external_attr = 0o100644 << 16
            z.writestr(entry, data)
        add('mimetype', b'application/epub+zip', zipfile.ZIP_STORED)
        for name in sorted(contents):
            if name != 'mimetype':
                add(name, contents[name], zipfile.ZIP_DEFLATED)
    staging.replace(destination)
    return normalizations


def local_target(base, href):
    parts = urlsplit(href)
    if parts.scheme or parts.netloc:
        return None
    if not parts.path:
        return base
    path = posixpath.normpath(posixpath.join(posixpath.dirname(base), unquote(parts.path)))
    if path.startswith('../') or path.startswith('/'):
        raise ValueError('resource reference escapes EPUB')
    return path


def inspect_epub(path):
    errors, warnings = [], []
    with zipfile.ZipFile(path) as z:
        entries = z.infolist()
        files = {i.filename: z.read(i) for i in entries}
        if z.testzip(): errors.append('zip_crc')
        if entries[0].filename != 'mimetype' or entries[0].compress_type != zipfile.ZIP_STORED:
            errors.append('ocf_mimetype_order_or_compression')
        container = ET.fromstring(files['META-INF/container.xml'])
        package_path = next(e.attrib['full-path'] for e in container.iter() if e.tag.endswith('rootfile'))
        opf = ET.fromstring(files[package_path])
        items = {}
        nav_paths = []
        for item in opf.findall('opf:manifest/opf:item', NS):
            item_id = item.attrib['id']
            if item_id in items: errors.append('duplicate_manifest_id:' + item_id)
            target = local_target(package_path, item.attrib['href'])
            items[item_id] = (target, item.attrib.get('media-type'))
            if target and target not in files: errors.append('missing_manifest_resource:' + target)
            if 'nav' in item.attrib.get('properties', '').split(): nav_paths.append(target)
        spine = opf.findall('opf:spine/opf:itemref', NS)
        if not spine: errors.append('empty_spine')
        for item in spine:
            if item.attrib['idref'] not in items: errors.append('missing_spine_id:' + item.attrib['idref'])
        if not nav_paths: errors.append('missing_navigation')
        xml_trees = {}
        for name, data in files.items():
            if name.endswith(('.xhtml', '.xml', '.opf', '.svg', '.ncx')):
                try: xml_trees[name] = ET.fromstring(data)
                except ET.ParseError as error: errors.append('xml_parse:' + name + ':' + str(error))
        ids = {name: {e.attrib['id'] for e in tree.iter() if 'id' in e.attrib} for name, tree in xml_trees.items()}
        for name, tree in xml_trees.items():
            for e in tree.iter():
                if e.tag.rsplit('}', 1)[-1] == 'script':
                    errors.append('scripted_content:' + name)
                for attr, href in e.attrib.items():
                    if attr.rsplit('}', 1)[-1] not in ('href', 'src'): continue
                    if href.startswith(('http:', 'https:', 'mailto:', 'data:', 'tel:', '//')): continue
                    try: target = local_target(name, href)
                    except ValueError: errors.append('unsafe_reference:' + name); continue
                    if target and target not in files: errors.append('broken_reference:' + name + '->' + href)
                    fragment = unquote(urlsplit(href).fragment)
                    if fragment and target in ids and fragment not in ids[target]:
                        errors.append('broken_fragment:' + name + '->' + href)
        nav_links = 0
        for name in nav_paths:
            tree = xml_trees.get(name)
            if tree is not None:
                for nav in tree.findall('.//x:nav', NS):
                    if 'toc' in nav.attrib.get('{'+NS['epub']+'}type', '').split():
                        nav_links += len(nav.findall('.//x:a', NS))
        if not nav_links: errors.append('empty_toc')
        text_chars = sum(len(''.join(xml_trees[target].itertext())) for target, mime in items.values()
                         if mime == 'application/xhtml+xml' and target in xml_trees and target not in nav_paths)
        if text_chars < 500: errors.append('insufficient_text')
        warnings.append('source-packaged EPUB; official compatibility transformations not applied')
        return {'structural_status': 'passed' if not errors else 'failed', 'errors': sorted(set(errors)),
                'warnings': warnings, 'spine_items': len(spine), 'toc_links': nav_links,
                'text_characters': text_chars, 'epubcheck': 'not_run', 'app_readium': 'not_run',
                'voiceover': 'not_run', 'tts': 'not_run'}


def prepare(seed, base):
    source_path = seed['source_path']
    if not re.fullmatch(r'[a-z0-9-]+(?:/[a-z0-9_-]+){1,3}', source_path):
        raise ValueError('invalid source path')
    repo = source_path.replace('/', '_')
    book_id = 'se-' + sha(source_path.encode())[:16]
    source_url = 'https://github.com/standardebooks/' + repo
    zip_path = base / 'sources' / (book_id + '.zip')
    if seed.get('source_archive_kind') and not zip_path.exists():
        raise ValueError('selected-file snapshot missing: restore it or use snapshot_sparse_source.py at the pinned commit')
    revision = seed.get('source_commit', 'refs/heads/master')
    data = fetch('https://codeload.github.com/standardebooks/' + repo + '/zip/' + revision, zip_path)
    files, commit = source_files(data)
    if seed.get('source_commit') and seed['source_commit'] != commit:
        raise ValueError('cached source differs from pinned commit')
    opf = ET.fromstring(files['src/epub/content.opf'])
    def dc(name): return [e.text or '' for e in opf.findall('opf:metadata/dc:' + name, NS)]
    def meta(prop): return [e.text or '' for e in opf.findall('opf:metadata/opf:meta', NS) if e.attrib.get('property') == prop]
    license_text = files.get('LICENSE.md', b'').decode()
    rights = '\n'.join(dc('rights'))
    if not license_text or 'CC0' not in license_text or 'United States public domain' not in license_text:
        raise ValueError('missing expected US public-domain/CC0 source license')
    languages = dc('language')
    if not any(lang.startswith('en') for lang in languages): raise ValueError('non-English edition')
    book_dir = base / 'books' / book_id
    book_dir.mkdir(parents=True, exist_ok=True)
    epub = book_dir / 'book.epub'
    normalizations = pack_epub(files, epub)
    qa = inspect_epub(epub)
    if (book_dir/'epubcheck.json').exists():
        cached_check = json.loads((book_dir/'epubcheck.json').read_text())
        if cached_check.get('file_sha256') == sha(epub.read_bytes()):
            qa['epubcheck'] = cached_check
    (book_dir / 'LICENSE.md').write_text(license_text)
    (book_dir / 'content.opf').write_bytes(files['src/epub/content.opf'])
    cover_source = next((p for p in ('images/cover.jpg', 'images/cover.png', 'src/epub/images/cover.svg') if p in files), None)
    cover = None
    if cover_source:
        cover = book_dir / ('cover' + Path(cover_source).suffix)
        cover.write_bytes(files[cover_source])
    role_map = {}
    for e in opf.findall('opf:metadata/opf:meta', NS):
        if e.attrib.get('property') == 'role': role_map.setdefault(e.attrib.get('refines', ''), []).append(e.text)
    translators = [e.text for e in opf.findall('opf:metadata/dc:contributor', NS)
                   if 'trl' in role_map.get('#' + e.attrib.get('id', ''), [])]
    entry = dict(seed, normalizations=normalizations, id=book_id, title=dc('title')[0], authors=dc('creator'), translators=translators,
                 languages=languages, abstract=(meta('schema:abstract') or [''])[0],
                 description_html=(dc('description') or [''])[0], subjects=dc('subject'), genres=meta('schema:genre'),
                 word_count=int((meta('schema:wordCount') or ['0'])[0]),
                 source='Standard Ebooks', source_url='https://standardebooks.org/ebooks/' + source_path,
                 repository=source_url, source_commit=commit,
                 source_archive_kind=seed.get('source_archive_kind','github_codeload_archive'),
                 immutable_source_url=(source_url+'/tree/'+commit if seed.get('source_archive_kind') else 'https://codeload.github.com/standardebooks/' + repo + '/zip/' + commit),
                 license_url=source_url+'/blob/'+commit+'/LICENSE.md',
                 source_archive=str(zip_path.relative_to(ROOT)), source_archive_sha256=sha(data),
                 retrieved_at=datetime.fromtimestamp(zip_path.stat().st_mtime, timezone.utc).isoformat(),
                 rights={'territory':'US', 'basis':'publisher_asserts_US_public_domain_and_CC0_contributions',
                         'statement':rights, 'license':'CC0-1.0 (SE contributions)',
                         'license_file':str((book_dir/'LICENSE.md').relative_to(ROOT)),
                         'review_status':'source_declaration_verified; editorial_release_review_pending',
                         'global_distribution_approved':False},
                 file={'path':str(epub.relative_to(ROOT)), 'bytes':epub.stat().st_size,
                       'sha256':sha(epub.read_bytes()), 'format':'application/epub+zip',
                       'build_kind':'source_ocf_with_equivalent_nav_titles_not_official_release'},
                 cover={'path':str(cover.relative_to(ROOT)), 'sha256':sha(cover.read_bytes())} if cover else None,
                 qa=qa, publication_status='draft', download_url=None)
    dump(book_dir/'record.json', entry)
    return entry


def export(records, failures, base):
    doc = ROOT/'docs/book-catalog'
    catalog = {'schema_version':1, 'territory':'US', 'publication_status':'draft',
               'generated_at':datetime.now(timezone.utc).isoformat(),
               'notes':'Local preparation only. No hosted download URL. Source-packaged editions require release review and app QA.',
               'books': records, 'failures':failures}
    dump(doc/'catalog-us-120.json', catalog)
    fields=['id','category','title','authors','translators','languages','word_count','bytes','sha256','source_url','source_commit','structure','publication_status','local_epub']
    with (doc/'catalog-us-120.csv').open('w', newline='',encoding='utf-8-sig') as f:
        w=csv.DictWriter(f,fieldnames=fields); w.writeheader()
        for r in records:
            w.writerow({'id':r['id'],'category':r['category_zh'],'title':r['title'],'authors':'; '.join(r['authors']),
                        'translators':'; '.join(r['translators']),'languages':'; '.join(r['languages']),
                        'word_count':r['word_count'],'bytes':r['file']['bytes'],'sha256':r['file']['sha256'],
                        'source_url':r['source_url'],'source_commit':r['source_commit'],
                        'structure':r['qa']['structural_status'],'publication_status':r['publication_status'],
                        'local_epub':r['file']['path']})
    lines=['# 美国优先英文精选书单（本地候选）','',
           '来源为 Standard Ebooks 官方公开源码；书名/作者/简介来自实际 OPF。所有条目尚未发布，文件为本地 OCF 打包版，不能当作官网兼容版。', '',
           '| # | 分类 | 书名 | 作者 | 字数 | 结构检查 | 本地文件 |','| --- | --- | --- | --- | ---: | --- | --- |']
    for i,r in enumerate(records,1):
        title=r['title'].replace('|','\\|')
        lines.append(f"| {i} | {r['category_zh']} | [{title}]({r['source_url']}) | {' / '.join(r['authors'])} | {r['word_count']:,} | {r['qa']['structural_status']} | [EPUB](../../{r['file']['path']}) |")
    (doc/'catalog-us-120.md').write_text('\n'.join(lines)+'\n')
    featured = [r for r in records if r.get('featured')]
    starter=['# 首屏推荐 20 本（编辑候选）', '', '书单已选定；书城未发布。理由为人工编辑建议，并非年龄评级或已通过听书验收。', '']
    for r in featured:
        starter += [f"- **{r['title']}** — {' / '.join(r['authors'])}：{r['selection_reason_zh']}"]
    (doc/'editors-picks-20.md').write_text('\n'.join(starter)+'\n')
    counts=Counter(r['category_zh'] for r in records)
    passed=sum(r['qa']['structural_status']=='passed' for r in records)
    epubcheck_passed=sum(isinstance(r['qa']['epubcheck'],dict) and r['qa']['epubcheck']['status']=='passed' for r in records)
    epubcheck_failed=sum(isinstance(r['qa']['epubcheck'],dict) and r['qa']['epubcheck']['status']=='failed' for r in records)
    report=['# 英文书库准备结果','',f"- 本地取得：{len(records)} 本；获取失败：{len(failures)}。",
            f'- 结构检查通过：{passed}；失败：{len(records)-passed}。',
            f'- EPUBCheck 5.4.0：通过 {epubcheck_passed}，失败 {epubcheck_failed}，未运行 {len(records)-epubcheck_passed-epubcheck_failed}。',
            f"- EPUB 总大小：{sum(r['file']['bytes'] for r in records)/1024/1024:.1f} MiB（不含源码、封面及证据）。",
            '- 目标发行范围：美国优先；未批准其他地区。',
            '- 120 本目标为人工按标题挑选，实际元数据从官方源码取得，并非随机取热门榜前 120 本。',
            '', '| 分类 | 数量 |','| --- | ---: |']+[f'| {k} | {v} |' for k,v in counts.items()]
    report += ['', '## 权利与版本证据', '',
               '每本保留完整 LICENSE、OPF 权利声明、来源仓库、固定 commit、源码与 EPUB SHA-256。核对的是来源明确声明的美国公版与 SE 贡献 CC0，不声称完成独立法律鉴定，也不把美国公版扩展为全球授权。',
               '', '## 发布前门槛', '',
               '- 本次文件为保留正文的源码 OCF 打包版；仅对目录 nav 的 aria-labelledby 转为同名 title（保留被引用标题，逐书记录 normalizations），解决 EPUBCheck 的导航文档属性兼容问题。该版本不是 Standard Ebooks 官网兼容性构建成品；EPUBCheck 结果见上方，实际 Readium/VoiceOver 验收仍需完成，必要时使用官方工具链生成兼容版。',
               '- 逐本 App 打开、首中末章、目录定位、恢复进度、系统语音、VoiceOver 尚未验收。',
               '- 内容适宜性、历史偏见/暴力提示、译本和封面权利需完成上架编辑复核；分类并非年龄评级。',
               '- 所有条目 publication_status=draft，download_url=null；尚未部署存储、公开下载或修改 App。',
               '- 书籍下载免费，读听沿用现有 3 天试用/订阅；内容来源不重置试用。',
               '', '## 本地资源', '',f'`{base.relative_to(ROOT)}/books/<id>/`：book.epub、封面、LICENSE.md、content.opf、record.json。',
               f'`{base.relative_to(ROOT)}/sources/`：官方源码 ZIP。',
               '', '## 重新执行', '', '`python3 tools/book-catalog/prepare_catalog.py`；已有源码缓存会复用，不重新获取浮动分支。更新来源需另建版本目录。']
    if failures: report += ['', '## 获取失败', '', '```json',json.dumps(failures,ensure_ascii=False,indent=2),'```']
    (doc/'preparation-report.md').write_text('\n'.join(report)+'\n')
    dump(base/'preparation-result.json',catalog)


def main():
    p=argparse.ArgumentParser();p.add_argument('--workers',type=int,default=2)
    args=p.parse_args()
    if not 1 <= args.workers <= 3: p.error('workers must be 1..3')
    base=ROOT/'output/book-catalog-v1.2.0'
    seeds=json.loads((ROOT/'docs/book-catalog/english-selection-120.json').read_text())
    if len({r['source_path'] for r in seeds}) != len(seeds): raise ValueError('duplicate selection')
    done={};failures=[]
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as pool:
        tasks={pool.submit(prepare,s,base):s for s in seeds}
        for f in concurrent.futures.as_completed(tasks):
            s=tasks[f]
            try:
                r=f.result();done[s['source_path']]=r
                print(f"[{len(done)}/{len(seeds)}] {r['title']}: {r['qa']['structural_status']}",flush=True)
            except Exception as error:
                failures.append({'source_path':s['source_path'],'error':str(error)})
                print('FAILED '+s['source_path']+': '+str(error),flush=True)
            export([done[s['source_path']] for s in seeds if s['source_path'] in done],failures,base)
    print('DONE',len(done),'failures',len(failures),flush=True)
    return bool(failures)

if __name__=='__main__':
    raise SystemExit(main())

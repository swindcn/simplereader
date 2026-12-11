#!/usr/bin/env python3
"""Build independent C samples: consolidate publication pages and merge pure part headings."""
from __future__ import annotations
import hashlib
import html
import importlib.util
import json
import posixpath
import re
import shutil
import subprocess
import uuid
import xml.etree.ElementTree as E
import zipfile
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlsplit,unquote

ROOT=Path(__file__).resolve().parents[2]
BASE=ROOT/'output/book-catalog-v1.2.0/comparison-5'
OUT=ROOT/'output/book-catalog-v1.2.0/comparison-5-c'
X='http://www.w3.org/1999/xhtml';EP='http://www.idpf.org/2007/ops'
NS={'o':'http://www.idpf.org/2007/opf','d':'http://purl.org/dc/elements/1.1/','x':X}
E.register_namespace('',X);E.register_namespace('epub',EP)


def sha(data):return hashlib.sha256(data).hexdigest()
def body(data):return E.fromstring(data).find('x:body',NS)
def text(data):return ' '.join(''.join(body(data).itertext()).split())
def inner(data):
    match=re.search(r'<body\b[^>]*>(.*?)</body>',data.decode(),re.S)
    if not match:raise ValueError('missing body')
    return match.group(1)

def is_part_divider(node):
    if 'bodymatter' not in node.attrib.get('{'+EP+'}type','').split():return False
    sections=node.findall('x:section',NS)
    if len(sections)!=1 or 'part' not in sections[0].attrib.get('{'+EP+'}type','').split():return False
    if not sections[0].attrib.get('id'):return False
    parents={c:p for p in node.iter() for c in p}
    allowed={'body','section','hgroup','h1','h2','h3','p','span','abbr','em','i','b','strong'}
    for e in node.iter():
        if e.tag.rsplit('}',1)[-1] not in allowed:return False
        if e.tag=='{'+X+'}p':
            ancestor=parents.get(e)
            while ancestor is not None and ancestor.tag!='{'+X+'}hgroup':ancestor=parents.get(ancestor)
            if ancestor is None:return False
    return len(' '.join(''.join(node.itertext()).split()))<250

def build_streamlined(source,destination):
    source=Path(source);destination=Path(destination)
    if source.resolve()==destination.resolve():raise ValueError('source must remain unchanged')
    spec=importlib.util.spec_from_file_location('comparison',Path(__file__).with_name('make_comparison_samples.py'))
    cm=importlib.util.module_from_spec(spec);spec.loader.exec_module(cm)
    with zipfile.ZipFile(source) as z:
        assert z.testzip() is None
        files={i.filename:z.read(i) for i in z.infolist()}
    original=dict(files)
    container=E.fromstring(files['META-INF/container.xml'])
    opf_path=next(e.attrib['full-path'] for e in container.iter() if e.tag.endswith('rootfile'))
    opf_dir=posixpath.dirname(opf_path);opf=files[opf_path].decode();package=E.fromstring(files[opf_path])
    items={e.attrib['id']:posixpath.normpath(posixpath.join(opf_dir,e.attrib['href'])) for e in package.findall('o:manifest/o:item',NS)}
    refs=package.findall('o:spine/o:itemref',NS);spine=[items[e.attrib['idref']] for e in refs]
    front=[p for p in spine if posixpath.basename(p) in ('titlepage.xhtml','imprint.xhtml','halftitlepage.xhtml')
           and 'frontmatter' in body(files[p]).attrib.get('{'+EP+'}type','').split()]
    if not front:raise ValueError('no known publication pages')
    notes=posixpath.join(opf_dir,'text/publication-notes.xhtml');css=posixpath.join(opf_dir,'css/lucidread-streamlined-c.css')
    if notes in files:raise ValueError('already streamlined')
    redirects={p:(notes,'lucidread-note-'+Path(p).stem) for p in front}
    parts=[]
    chapter_start_anchors={}
    for i,p in enumerate(spine):
        node=body(files[p])
        if not is_part_divider(node):continue
        if i+1>=len(spine):raise ValueError('part heading without following chapter')
        target=spine[i+1]
        target_body=body(files[target])
        if 'bodymatter' not in target_body.attrib.get('{'+EP+'}type','').split() or is_part_divider(target_body):
            raise ValueError('cannot safely merge part into non-chapter')
        start=next((e.attrib['id'] for e in list(target_body) if e.attrib.get('id')),None)
        if not start:raise ValueError('following chapter lacks a stable starting anchor')
        chapter_start_anchors[target]=start
        anchor=node.find('x:section',NS).attrib['id']
        existing={e.attrib['id'] for e in target_body.iter() if 'id' in e.attrib}
        moved_ids={e.attrib['id'] for e in node.iter() if 'id' in e.attrib}
        if existing & moved_ids:raise ValueError('part anchor collision')
        target_text=files[target].decode()
        files[target]=re.sub(r'(<body\b[^>]*>)',lambda m:m[1]+'\n'+inner(files[p])+'\n',target_text,count=1).encode()
        redirects[p]=(target,anchor);parts.append({'source':p,'target':target,'anchor':anchor})
    ids=set();fragments=[];styles=[]
    for p in front:
        node=body(original[p]);newids={e.attrib['id'] for e in node.iter() if 'id' in e.attrib}
        if ids & newids:raise ValueError('publication page anchor collision')
        ids |= newids
        fragments.append('<section id="'+redirects[p][1]+'">'+inner(original[p])+'</section>')
        for link in E.fromstring(original[p]).findall('x:head/x:link',NS):
            if link.attrib.get('rel')=='stylesheet':
                target=posixpath.normpath(posixpath.join(posixpath.dirname(p),link.attrib['href']))
                href=posixpath.relpath(target,posixpath.dirname(notes))
                if href not in styles:styles.append(href)
    language=package.find('o:metadata/d:language',NS).text
    css_href=posixpath.relpath(css,posixpath.dirname(notes));styles.append(css_href)
    head=''.join('<link href="'+html.escape(s,quote=True)+'" rel="stylesheet" type="text/css"/>' for s in styles)
    files[notes]=('''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" epub:prefix="z3998: http://www.daisy.org/z3998/2012/vocab/structure/, se: https://standardebooks.org/vocab/1.0" xml:lang="'''+html.escape(language,quote=True)+'''">
<head><title>Publication Information</title>'''+head+'''</head>
<body epub:type="backmatter" class="lr-publication-notes"><h1>Publication Information</h1>'''+''.join(fragments)+'''</body></html>''').encode()
    files[css]=b'''@charset "utf-8";
.lr-publication-notes section { margin: 0.65em 0 !important; break-before: auto !important; break-after: auto !important; }
.lr-publication-notes h1, .lr-publication-notes h2, .lr-publication-notes header { margin: 0.65em 0 0.3em !important; line-height: inherit !important; }
.lr-publication-notes #titlepage h1, .lr-publication-notes #titlepage p { display: block !important; position: static !important; width: auto !important; height: auto !important; clip: auto !important; overflow: visible !important; }
.lr-publication-notes #titlepage img[alt=""] { display: none !important; }
.lr-publication-notes p { width: auto !important; margin: 0.3em 0 !important; line-height: inherit !important; text-align: start !important; }
'''
    rewrite_count=0
    def rewrite_page(path,data):
        def sub(match):
            nonlocal rewrite_count
            href=html.unescape(match[2]);url=urlsplit(href)
            if url.scheme or url.netloc:return match[0]
            target=posixpath.normpath(posixpath.join(posixpath.dirname(path),unquote(url.path))) if url.path else path
            if target in redirects:
                new,anchor=redirects[target];fragment=url.fragment or anchor
            elif target in chapter_start_anchors and not url.fragment:
                new=target;fragment=chapter_start_anchors[target]
            else:return match[0]
            new_href=posixpath.relpath(new,posixpath.dirname(path))+'#'+fragment
            rewrite_count+=1
            return match[1]+html.escape(new_href,quote=True)+match[3]
        return re.sub(r'(\bhref=")([^"]*)(")',sub,data.decode()).encode()
    for p in list(files):
        if p.endswith('.xhtml') and p not in redirects:files[p]=rewrite_page(p,files[p])
    nav=next((items[e.attrib['id']] for e in package.findall('o:manifest/o:item',NS) if 'nav' in e.attrib.get('properties','').split()),None)
    if nav:
        tree=E.fromstring(files[nav])
        toc=next((e for e in tree.iter('{'+X+'}nav') if 'toc' in e.attrib.get('{'+EP+'}type','').split()),None)
        if toc is None:raise ValueError('missing toc')
        ol=toc.find('x:ol',NS)
        moved_entries=[]
        for entry in list(ol):
            a=entry.find('x:a',NS)
            if a is not None:
                target=posixpath.normpath(posixpath.join(posixpath.dirname(nav),urlsplit(a.attrib.get('href','')).path))
                if target==notes:
                    # A half-title may be a TOC parent for the whole novel.
                    # Promote its chapter children at the current position;
                    # move only the title entry to publication information.
                    nested=entry.find('x:ol',NS)
                    if nested is not None:
                        position=list(ol).index(entry)
                        entry.remove(nested)
                        for offset,child in enumerate(list(nested)):
                            ol.insert(position+offset,child)
                    ol.remove(entry);moved_entries.append(entry)
        li=E.SubElement(ol,'{'+X+'}li');link=E.SubElement(li,'{'+X+'}a',{'href':posixpath.relpath(notes,posixpath.dirname(nav))})
        link.text='Publication Information'
        if moved_entries:
            nested=E.SubElement(li,'{'+X+'}ol')
            for entry in moved_entries:nested.append(entry)
        files[nav]=b'<?xml version="1.0" encoding="utf-8"?>\n'+E.tostring(tree,encoding='utf-8')
    removed_ids={e.attrib['idref'] for e in refs if items[e.attrib['idref']] in redirects}
    opf=re.sub(r'<itemref\b[^>]*/>',lambda m:'' if re.search(r'\bidref="([^"]+)"',m[0])[1] in removed_ids else m[0],opf)
    additions='\n<item id="lucidread-publication-notes" href="'+posixpath.relpath(notes,opf_dir)+'" media-type="application/xhtml+xml"/>\n<item id="lucidread-streamlined-style" href="'+posixpath.relpath(css,opf_dir)+'" media-type="text/css"/>\n'
    opf=opf.replace('</manifest>',additions+'</manifest>',1)
    opf=opf.replace('</spine>','<itemref idref="lucidread-publication-notes"/>\n</spine>',1)
    title=package.find('o:metadata/d:title',NS).text
    title=title.replace(' [LucidRead Compact B]','')+' [LucidRead Streamlined C]'
    uid_id=package.attrib['unique-identifier'];uid=next(e.text for e in package.findall('o:metadata/d:identifier',NS) if e.attrib.get('id')==uid_id)
    opf=cm.replace_text(opf,'dc:title',title)
    opf=cm.replace_text(opf,'dc:identifier','urn:uuid:'+str(uuid.uuid5(uuid.NAMESPACE_URL,uid+'/streamlined-c-v1')),uid_id)
    now=datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    opf=re.sub(r'(<meta\b[^>]*property="dcterms:modified"[^>]*>).*?(</meta>)',lambda m:m[1]+now+m[2],opf,flags=re.S)
    files[opf_path]=opf.encode()
    # Source publication pages stay in the archive unchanged; all active links
    # resolve to the consolidated document or the retained part anchor.
    for p in front:assert original[p]==files[p]
    for p,(target,anchor) in redirects.items():
        assert text(original[p]) in text(files[target]),(p,'moved text missing')
    for p in spine:
        if p not in redirects:assert text(original[p]) in text(files[p]),(p,'chapter text changed')
    for p,data in original.items():
        if not p.endswith(('.xhtml','.opf')):assert data==files[p],(p,'asset changed')
    destination.parent.mkdir(parents=True,exist_ok=True)
    staging=destination.with_suffix('.partial')
    with zipfile.ZipFile(staging,'w') as z:
        for p in ['mimetype',*sorted(p for p in files if p!='mimetype')]:
            info=zipfile.ZipInfo(p,(2026,12,9,0,0,0));info.compress_type=zipfile.ZIP_STORED if p=='mimetype' else zipfile.ZIP_DEFLATED
            z.writestr(info,files[p])
    staging.replace(destination)
    return {'title':title,'frontmatter_consolidated':front,'parts_merged':parts,'redirects':redirects,
            'links_rewritten':rewrite_count,'spine_before':len(spine),'spine_after':len(spine)-len(removed_ids)+1,
            'net_fewer_reading_documents':len(removed_ids)-1,'notes_path':notes,'content_preserved':True}

def main():
    original=json.loads((BASE/'comparison-manifest.json').read_text())['books'];results=[]
    spec=importlib.util.spec_from_file_location('prepare',Path(__file__).with_name('prepare_catalog.py'));m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
    java='/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java';jar=ROOT/'output/book-catalog-v1.2.0/tooling/epubcheck-5.4.0/epubcheck.jar'
    for book in original:
        source=ROOT/book['variants']['B']['path'];assert sha(source.read_bytes())==book['variants']['B']['sha256']
        folder=OUT/book['slug'];dest=folder/(book['slug']+'-C-streamlined.epub')
        result=build_streamlined(source,dest);result.update(slug=book['slug'],original_title=book['original_title'],source_B_sha256=sha(source.read_bytes()))
        qa=m.inspect_epub(dest);assert qa['structural_status']=='passed',qa['errors']
        report=folder/'epubcheck-C.json'
        p=subprocess.run([java,'-Xmx512m','-jar',jar.name,str(dest),'--json',str(report)],cwd=jar.parent,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=120)
        (folder/'epubcheck-C.log').write_text(p.stdout);assert p.returncode==0,(book['slug'],p.stdout)
        shutil.copyfile(BASE/book['slug']/'LICENSE.md',folder/'LICENSE.md')
        result.update(path=str(dest.relative_to(ROOT)),sha256=sha(dest.read_bytes()),bytes=dest.stat().st_size,
                      structural_status='passed',epubcheck='passed',epubcheck_report=str(report.relative_to(ROOT)))
        (folder/'record.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n');results.append(result)
        print(book['original_title'],'fewer reading documents:',result['net_fewer_reading_documents'],flush=True)
    manifest={'status':'C_comparison_not_release','app_modified':False,'books':results}
    (OUT/'manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
    lines=['# C 版：减少独立前置页与分卷页','',
           '延续 B 版排版，使用独立书名标识 [LucidRead Streamlined C]。原 A/B 和 120 本文件均保留。', '',
           '| 书籍 | C 文件 | 合并出版页 | 并入后章的卷名页 | 阅读资源净减少 |','| --- | --- | ---: | ---: | ---: |']
    for r in results:lines.append(f"| {r['original_title']} | [C]({r['slug']}/{Path(r['path']).name}) | {len(r['frontmatter_consolidated'])} | {len(r['parts_merged'])} | {r['net_fewer_reading_documents']} |")
    lines+=['','扉页、半扉页与出版说明合并到书末 Publication Information，目录提供入口。分卷标题保留在后续章节开头，目录中的卷名链接跟随新位置。诗歌、序言、献词、插图、注释均保留。',
            '', '截图中的 Alice 半扉页不再独占正文前的顺序阅读位置；Alice 仍保留开篇诗歌和卷首插图。Middlemarch 的 8 个纯分卷标题并入后续章节，其独立正文与目录锚点保持。',
            '', '这里统计的是 EPUB 的独立阅读资源，不是设备实际页数；屏幕、字号和阅读器规则会改变页数。未在简声真机验证最终效果。',
            '', 'C 版为新书，原有 B 进度不迁移、不覆盖。请导入后从开头/目录比较。所有 C 文件通过结构及 EPUBCheck 校验，原始正文、出版信息和资产保留。']
    (OUT/'README.md').write_text('\n'.join(lines)+'\n')
    archive=OUT/'LucidRead-5-books-C-streamlined.zip'
    with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as z:
        for r in results:
            p=ROOT/r['path'];z.write(p,p.relative_to(OUT));p=p.parent/'LICENSE.md';z.write(p,p.relative_to(OUT))
        for name in ['README.md','manifest.json']:z.write(OUT/name,name)
    print('Created',archive,flush=True)

if __name__=='__main__':main()

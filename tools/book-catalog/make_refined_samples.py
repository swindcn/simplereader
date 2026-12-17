#!/usr/bin/env python3
"""D samples: readable front matter, concise source notes, designed raster covers."""
from __future__ import annotations
import hashlib
import html
import importlib.util
import io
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

ROOT=Path(__file__).resolve().parents[2]
SOURCE=ROOT/'output/book-catalog-v1.2.0/comparison-5-c'
OUT=ROOT/'output/book-catalog-v1.2.0/comparison-5-d'
STYLE=Path(__file__).with_name('refined-frontmatter.css')
NS={'o':'http://www.idpf.org/2007/opf','d':'http://purl.org/dc/elements/1.1/','x':'http://www.w3.org/1999/xhtml'}

def sha(data):return hashlib.sha256(data).hexdigest()
def load_helper(name,file):
    s=importlib.util.spec_from_file_location(name,Path(__file__).with_name(file));m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m

def build_refined(source,destination,cover_bytes,source_url,source_name='Standard Ebooks',rights_token='CC0'):
    source=Path(source);destination=Path(destination)
    if source.resolve()==destination.resolve():raise ValueError('source must remain unchanged')
    if not cover_bytes.startswith(b'\xff\xd8\xff'):raise ValueError('expected JPEG cover')
    helper=load_helper('compare','make_comparison_samples.py')
    with zipfile.ZipFile(source) as z:
        assert z.testzip() is None
        files={i.filename:z.read(i) for i in z.infolist()}
    old=dict(files);opf_path='epub/content.opf';opf=files[opf_path].decode();root=E.fromstring(files[opf_path])
    cover_path='epub/images/lucidread-designed-cover.jpg';style_path='epub/css/lucidread-refined-frontmatter.css'
    if cover_path in files:raise ValueError('already contains D cover')
    # One authoritative EPUB3 cover-image and matching EPUB2 compatibility meta.
    def unmark(match):
        tag=match[0]
        def prop(p):
            values=[v for v in p[1].split() if v!='cover-image']
            return ' properties="'+' '.join(values)+'"' if values else ''
        return re.sub(r'\s+properties="([^"]*)"',prop,tag)
    opf=re.sub(r'<item\b[^>]*>',unmark,opf)
    opf=re.sub(r'<meta\b(?=[^>]*\bname="cover")[^>]*/>','',opf)
    opf=opf.replace('</metadata>','<meta name="cover" content="lucidread-designed-cover"/>\n</metadata>',1)
    items='<item id="lucidread-designed-cover" href="images/lucidread-designed-cover.jpg" media-type="image/jpeg" properties="cover-image"/>\n<item id="lucidread-refined-style" href="css/lucidread-refined-frontmatter.css" media-type="text/css"/>\n'
    opf=opf.replace('</manifest>',items+'</manifest>',1)
    old_title=root.find('o:metadata/d:title',NS).text
    title=re.sub(r' \[LucidRead [^\]]+\]$','',old_title)+' [LucidRead Refined D]'
    uid_id=root.attrib['unique-identifier'];uid=next(e.text for e in root.findall('o:metadata/d:identifier',NS) if e.attrib.get('id')==uid_id)
    opf=helper.replace_text(opf,'dc:title',title)
    opf=helper.replace_text(opf,'dc:identifier','urn:uuid:'+str(uuid.uuid5(uuid.NAMESPACE_URL,uid+'/refined-d-v1')),uid_id)
    now=datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    opf=re.sub(r'(<meta\b[^>]*property="dcterms:modified"[^>]*>).*?(</meta>)',lambda m:m[1]+now+m[2],opf,flags=re.S)
    files[opf_path]=opf.encode();files[cover_path]=cover_bytes;files[style_path]=STYLE.read_bytes()
    notes='epub/text/publication-notes.xhtml';s=files[notes].decode()
    imprint=re.search(r'(<section\b[^>]*\bid="imprint"[^>]*>)(.*?)(</section>)',s,re.S)
    if not imprint:raise ValueError('imprint not found in consolidated notes')
    # Preserve source/rights paragraphs byte-for-byte; drop only two recognized
    # promotional paragraphs and the decorative publisher header.
    paragraphs=re.findall(r'<p\b[^>]*>.*?</p>',imprint[2],re.S)
    kept=[];removed=[]
    for p in paragraphs:
        plain=' '.join(''.join(E.fromstring('<div xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'+p+'</div>').itertext()).split())
        if plain.startswith('This ebook is the product of many hours') or plain.startswith('Standard Ebooks is a volunteer-driven project'):
            removed.append(plain)
        else:kept.append(p)
    if not rights_token or not any(rights_token in p for p in kept):raise ValueError('rights paragraph not found')
    replacement=imprint[1]+'<h2>Source and License</h2><p>Based on the edition from <a href="'+html.escape(source_url,quote=True)+'">'+html.escape(source_name)+'</a>. Adapted for LucidRead; this is an independent edition.</p>'+''.join(kept)+imprint[3]
    files[notes]=(s[:imprint.start()]+replacement+s[imprint.end():]).encode()
    for p in list(files):
        if p.endswith('.xhtml'):
            markup=files[p].decode();href=posixpath.relpath(style_path,posixpath.dirname(p))
            if '</head>' not in markup:raise ValueError('missing XHTML head')
            files[p]=markup.replace('</head>','<link href="'+href+'" rel="stylesheet" type="text/css"/>\n</head>',1).encode()
    # Poetry, all other front matter and the main text must remain unchanged.
    for p,data in old.items():
        if p.endswith('.xhtml') and p!=notes:
            before=E.fromstring(data).find('x:body',NS);after=E.fromstring(files[p]).find('x:body',NS)
            assert E.tostring(before)==E.tostring(after),(p,'body altered')
        elif not p.endswith(('.xhtml','.opf')):assert data==files[p],(p,'asset altered')
    new=E.fromstring(files[opf_path])
    assert E.tostring(root.find('o:spine',NS))==E.tostring(new.find('o:spine',NS))
    destination.parent.mkdir(parents=True,exist_ok=True)
    temp=destination.with_suffix('.partial')
    with zipfile.ZipFile(temp,'w') as z:
        for name in ['mimetype',*sorted(p for p in files if p!='mimetype')]:
            i=zipfile.ZipInfo(name,(2026,12,9,0,0,0));i.compress_type=zipfile.ZIP_STORED if name=='mimetype' else zipfile.ZIP_DEFLATED
            z.writestr(i,files[name])
    temp.replace(destination)
    return {'title':title,'cover_path':cover_path,'cover_sha256':sha(cover_bytes),'style_sha256':sha(files[style_path]),
            'promotional_paragraphs_removed':removed,'source_rights_paragraphs_retained':len(kept),
            'spine_unchanged':True,'original_poetry_and_main_text_unchanged':True,'no_new_cover_page':True}

def render_cover(svg,folder):
    import cairosvg
    from PIL import Image
    # Render vector title/author outlines, not the unlettered cover-art JPEG.
    tree=E.fromstring(svg)
    for e in tree.iter():
        if e.tag.endswith('}image'):
            href=e.attrib.get('{http://www.w3.org/1999/xlink}href',e.attrib.get('href',''))
            if not href.startswith('data:'):raise ValueError('unexpected external SVG image')
    png=cairosvg.svg2png(bytestring=svg,output_width=2100,output_height=3150)
    image=Image.open(io.BytesIO(png)).convert('RGB')
    folder.mkdir(parents=True,exist_ok=True)
    (folder/'cover-original-design.svg').write_bytes(svg)
    image.save(folder/'cover-master.jpg',quality=95,subsampling=0,optimize=True)
    for name,size in [('cover-web.jpg',(700,1050)),('cover-thumb.jpg',(280,420))]:
        thumb=image.resize(size,Image.Resampling.LANCZOS);thumb.save(folder/name,quality=92,optimize=True)
    return (folder/'cover-master.jpg').read_bytes()

def main():
    current=json.loads((SOURCE/'manifest.json').read_text())['books']
    ab={b['slug']:b for b in json.loads((ROOT/'output/book-catalog-v1.2.0/comparison-5/comparison-manifest.json').read_text())['books']}
    catalog={b['id']:b for b in json.loads((ROOT/'docs/book-catalog/catalog-us-120.json').read_text())['books']}
    prepare=load_helper('prepare','prepare_catalog.py')
    java='/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java';jar=ROOT/'output/book-catalog-v1.2.0/tooling/epubcheck-5.4.0/epubcheck.jar'
    results=[];covers=[]
    for c in current:
        source=ROOT/c['path'];assert sha(source.read_bytes())==c['sha256']
        book=catalog[ab[c['slug']]['source_id']];folder=OUT/c['slug'];coverfolder=OUT/'catalog-covers'/c['slug']
        with zipfile.ZipFile(source) as z:
            opf=E.fromstring(z.read('epub/content.opf'))
            declared=next(i for i in opf.findall('o:manifest/o:item',NS) if 'cover-image' in i.attrib.get('properties','').split())
            assert declared.attrib['media-type']=='image/svg+xml'
            svg=z.read(posixpath.normpath('epub/'+declared.attrib['href']))
        raster=render_cover(svg,coverfolder)
        dest=folder/(c['slug']+'-D-refined.epub');result=build_refined(source,dest,raster,book['source_url'])
        structure=prepare.inspect_epub(dest);assert structure['structural_status']=='passed',structure['errors']
        report=folder/'epubcheck-D.json'
        p=subprocess.run([java,'-Xmx512m','-jar',jar.name,str(dest),'--json',str(report)],cwd=jar.parent,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=120)
        (folder/'epubcheck-D.log').write_text(p.stdout);assert p.returncode==0,p.stdout
        diagnostics=json.loads(report.read_text());assert not any(m['severity'] in ['WARNING','ERROR','FATAL'] for m in diagnostics['messages'])
        shutil.copyfile(SOURCE/c['slug']/'LICENSE.md',folder/'LICENSE.md')
        result.update(slug=c['slug'],original_title=c['original_title'],source_C_sha256=c['sha256'],
                      path=str(dest.relative_to(ROOT)),sha256=sha(dest.read_bytes()),bytes=dest.stat().st_size,
                      epubcheck='passed',epubcheck_report=str(report.relative_to(ROOT)),source_url=book['source_url'])
        cover={'id':book['id'],'title':book['title'],'authors':book['authors'],'source':'original_designed_SVG_rasterized',
               'master':str((coverfolder/'cover-master.jpg').relative_to(ROOT)),'master_dimensions':[2100,3150],
               'master_sha256':sha(raster),'web':str((coverfolder/'cover-web.jpg').relative_to(ROOT)),
               'thumbnail':str((coverfolder/'cover-thumb.jpg').relative_to(ROOT)),
               'source_svg_sha256':sha(svg),'embedded_cover_matches_master':True}
        covers.append(cover);result['catalog_cover']=cover;results.append(result)
        (folder/'record.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
        print('D validated and cover exported:',book['title'],flush=True)
    manifest={'status':'D_comparison_not_release','app_modified':False,'ai_cover_embedded':False,'books':results}
    (OUT/'manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
    (OUT/'catalog-covers/catalog.json').write_text(json.dumps(covers,ensure_ascii=False,indent=2)+'\n')
    lines=['# D 版样书与书城封面','', '基于 C 版，保留其减少独立页面的处理。书架标题带 Refined D，作为独立新书导入。','',
           '| 书籍 | D 版 EPUB | 完整设计封面 |','| --- | --- | --- |']
    for r in results:lines.append(f"| {r['original_title']} | [D]({r['slug']}/{Path(r['path']).name}) | [JPEG](catalog-covers/{r['slug']}/cover-master.jpg) |")
    lines += ['', '## 改动', '',
              '- 前置诗歌/题记取消接近整屏的最小高度、垂直居中和 80% 限宽；保留原文与换行，收紧诗节间距及交替行缩进。字体、字号和主题继续由阅读器控制。',
              '- 书末出版信息删除两段志愿者宣传文字，保留转录/扫描来源、公版范围、CC0 及完整许可链接；声明文字使用正常内容宽度。原诗歌、序言、正文和注释未删改。',
              '- 封面从原 SVG 完整设计渲染，含书名/作者，不使用无文字的底图。JPEG 封面作为唯一 cover-image，并提供旧式 cover 元数据；没有新增整页封面或改变 reading order。',
              '- 书城 cover-master.jpg 为 2100×3150，cover-web.jpg 为 700×1050，cover-thumb.jpg 为 280×420；嵌入 EPUB 的 JPEG 与 master 逐字节相同，可直接提取复用。',
              '', '## 验证与限制', '',
              '5 本通过结构和 EPUBCheck 5.4.0（零错误、零警告）；检查正文/诗歌、目录链接、章节顺序和原插图保留。简声真机视觉、VoiceOver 和实际封面显示仍需导入验收；已导入的旧书不会自动刷新封面。上下滚动的原生段落视图仍不读取书内 CSS。',
              '', 'imagegen 新设计作为独立比较素材，不默认替换上述原设计封面。']
    (OUT/'README.md').write_text('\n'.join(lines)+'\n')
    with zipfile.ZipFile(OUT/'LucidRead-5-books-D-refined.zip','w',zipfile.ZIP_DEFLATED) as z:
        for r in results:
            p=ROOT/r['path'];z.write(p,p.relative_to(OUT));p=p.parent/'LICENSE.md';z.write(p,p.relative_to(OUT))
        for n in ['README.md','manifest.json']:z.write(OUT/n,n)
    with zipfile.ZipFile(OUT/'LucidRead-5-catalog-covers.zip','w',zipfile.ZIP_DEFLATED) as z:
        for p in sorted((OUT/'catalog-covers').rglob('*')):
            if p.is_file():z.write(p,p.relative_to(OUT))
    print('D samples and catalog covers ready',flush=True)

if __name__=='__main__':main()

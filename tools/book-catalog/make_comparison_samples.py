#!/usr/bin/env python3
"""Create five local A/B EPUB typography samples; never changes app or originals."""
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
import xml.etree.ElementTree as ET
import zipfile
from datetime import datetime, timezone
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
OUT=ROOT/'output/book-catalog-v1.2.0/comparison-5'
CSS_FILE=Path(__file__).with_name('compact-sample.css')
NS={'o':'http://www.idpf.org/2007/opf','d':'http://purl.org/dc/elements/1.1/'}
SELECTED=[
 ('jane-austen/pride-and-prejudice','pride-and-prejudice','普通小说：对比第一章标题、段落、英文行尾。'),
 ('arthur-conan-doyle/the-adventures-of-sherlock-holmes','sherlock-holmes','短篇合集：对比独立故事开篇及章间导航。'),
 ('lewis-carroll/alices-adventures-in-wonderland/john-tenniel','alice-in-wonderland','插图童话：对比第一/三章图片占位与诗歌，检查图片前后分页。'),
 ('marcus-aurelius/meditations/george-long','meditations','带注释作品：对比第一卷正文及注释跳转/返回。'),
 ('george-eliot/middlemarch','middlemarch','长篇小说：对比第一章正文、分卷页和中后章节；独立分卷页保留。'),
]

def digest(data):return hashlib.sha256(data).hexdigest()

def replace_text(xml,tag,new_value,element_id=None):
    pattern=rf'(<{tag}\b[^>]*>)(.*?)(</{tag}>)'
    done=False
    def sub(match):
        nonlocal done
        if done:return match.group(0)
        if element_id and not re.search(r'\bid=[\"\']'+re.escape(element_id)+r'[\"\']',match.group(1)):return match.group(0)
        done=True
        return match.group(1)+html.escape(new_value,quote=False)+match.group(3)
    result=re.sub(pattern,sub,xml,flags=re.S)
    if not done:raise ValueError('missing metadata element '+tag)
    return result

def build_variant(source,destination):
    source=Path(source);destination=Path(destination)
    if source.resolve()==destination.resolve():raise ValueError('source must remain unchanged')
    with zipfile.ZipFile(source) as z:
        if z.testzip():raise ValueError('source CRC error')
        files={i.filename:z.read(i) for i in z.infolist()}
    container=ET.fromstring(files['META-INF/container.xml'])
    opf_path=next(e.attrib['full-path'] for e in container.iter() if e.tag.endswith('rootfile'))
    tree=ET.fromstring(files[opf_path]);opf=files[opf_path].decode()
    uid_id=tree.attrib['unique-identifier']
    uid=next(e.text for e in tree.findall('o:metadata/d:identifier',NS) if e.attrib.get('id')==uid_id)
    title=tree.find('o:metadata/d:title',NS).text
    new_uid='urn:uuid:'+str(uuid.uuid5(uuid.NAMESPACE_URL,uid+'/lucidread-compact-b-v1'))
    opf=replace_text(opf,'dc:title',title+' [LucidRead Compact B]')
    opf=replace_text(opf,'dc:identifier',new_uid,uid_id)
    modified=datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    opf=re.sub(r'(<meta\b[^>]*property="dcterms:modified"[^>]*>).*?(</meta>)',lambda m:m[1]+modified+m[2],opf,flags=re.S)
    css_path=posixpath.join(posixpath.dirname(opf_path),'css/lucidread-compact.css')
    if css_path in files:raise ValueError('input is already a compact variant')
    href=posixpath.relpath(css_path,posixpath.dirname(opf_path))
    item='\n\t\t<item id="lucidread-compact-style" href="'+href+'" media-type="text/css"/>\n\t'
    if '</manifest>' not in opf:raise ValueError('missing manifest')
    files[opf_path]=opf.replace('</manifest>',item+'</manifest>',1).encode()
    files[css_path]=CSS_FILE.read_bytes()
    changed=[]
    for path in list(files):
        if not path.endswith('.xhtml'):continue
        s=files[path].decode();link=posixpath.relpath(css_path,posixpath.dirname(path))
        if '</head>' not in s:raise ValueError('missing head in '+path)
        files[path]=s.replace('</head>','\t<link href="'+link+'" rel="stylesheet" type="text/css"/>\n\t</head>',1).encode()
        changed.append(path)
    destination.parent.mkdir(parents=True,exist_ok=True)
    staging=destination.with_suffix('.partial')
    with zipfile.ZipFile(staging,'w') as z:
        for name in ['mimetype',*sorted(n for n in files if n!='mimetype')]:
            i=zipfile.ZipInfo(name,(2026,12,9,0,0,0));i.compress_type=zipfile.ZIP_STORED if name=='mimetype' else zipfile.ZIP_DEFLATED
            i.external_attr=0o100644<<16;z.writestr(i,files[name])
    staging.replace(destination)
    return {'original_title':title,'sample_title':title+' [LucidRead Compact B]',
            'original_identifier':uid,'sample_identifier':new_uid,'css_sha256':digest(files[css_path]),'stylesheet':css_path,'xhtml_link_count':len(changed)}

def verify_pair(original,variant):
    with zipfile.ZipFile(original) as a,zipfile.ZipFile(variant) as b:
        assert a.testzip() is None and b.testzip() is None
        for name in a.namelist():
            before=a.read(name);after=b.read(name)
            if name.endswith('.xhtml'):
                # Compare every original element, attribute and text. Only the
                # additional stylesheet element and head whitespace may differ.
                aa=ET.fromstring(before);bb=ET.fromstring(after)
                head=bb.find('{http://www.w3.org/1999/xhtml}head')
                for e in list(head):
                    if e.tag.endswith('}link') and e.attrib.get('href','').endswith('lucidread-compact.css'):head.remove(e)
                def semantic(e):return (e.tag,e.attrib,(e.text or '').strip(),[semantic(c) for c in e],(e.tail or '').strip())
                assert semantic(aa)==semantic(bb),(name,'unexpected XHTML change')
            elif name.endswith('.opf'):
                aa=ET.fromstring(before);bb=ET.fromstring(after)
                assert ET.tostring(aa.find('o:spine',NS))==ET.tostring(bb.find('o:spine',NS))
                for name2 in ['creator','language','rights']:
                    assert [e.text for e in aa.findall('o:metadata/d:'+name2,NS)]==[e.text for e in bb.findall('o:metadata/d:'+name2,NS)]
            else:assert before==after,(name,'resource changed')
    return {'content_and_links_preserved':True,'spine_preserved':True,'images_and_original_css_preserved':True}

def main():
    catalog=json.loads((ROOT/'docs/book-catalog/catalog-us-120.json').read_text())['books']
    spec=importlib.util.spec_from_file_location('prepare',Path(__file__).with_name('prepare_catalog.py'));m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
    java=Path('/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java')
    jar=ROOT/'output/book-catalog-v1.2.0/tooling/epubcheck-5.4.0/epubcheck.jar'
    records=[]
    for path,slug,focus in SELECTED:
        record=next(b for b in catalog if b['source_path']==path)
        original=ROOT/record['file']['path'];assert digest(original.read_bytes())==record['file']['sha256']
        folder=OUT/slug;folder.mkdir(parents=True,exist_ok=True)
        a=folder/(slug+'-A-current.epub');b=folder/(slug+'-B-compact.epub')
        shutil.copyfile(original,a)
        result=build_variant(a,b);result.update(verify_pair(a,b))
        result.update(slug=slug,focus_zh=focus,source_id=record['id'],source_commit=record['source_commit'],source_url=record['source_url'],
                      original_path=str(original.relative_to(ROOT)),variants={})
        shutil.copyfile(ROOT/record['rights']['license_file'],folder/'LICENSE.md')
        for label,file in [('A',a),('B',b)]:
            structure=m.inspect_epub(file);assert structure['structural_status']=='passed',structure['errors']
            report=folder/('epubcheck-'+label+'.json')
            check=subprocess.run([str(java),'-Xmx512m','-jar',jar.name,str(file),'--json',str(report)],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=120,cwd=jar.parent)
            (folder/('epubcheck-'+label+'.log')).write_text(check.stdout)
            assert check.returncode==0,(slug,label,check.stdout)
            result['variants'][label]={'path':str(file.relative_to(ROOT)),'sha256':digest(file.read_bytes()),'bytes':file.stat().st_size,
                                       'structure':'passed','epubcheck':'passed','epubcheck_report':str(report.relative_to(ROOT))}
        (folder/'comparison.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
        records.append(result);print('Validated A/B:',record['title'],flush=True)
    manifest={'schema_version':1,'status':'comparison_samples_not_release','app_modified':False,'originals_modified':False,
              'warning':'Book CSS may be overridden in paginated mode; native continuous-scroll renderer does not apply book CSS. No in-app improvement claimed.',
              'books':records}
    (OUT/'comparison-manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
    write_readme(records)
    archive=OUT/'LucidRead-5-books-A-B.zip'
    with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as z:
        for r in records:
            for v in r['variants'].values():
                p=ROOT/v['path'];z.write(p,p.relative_to(OUT))
            p=OUT/r['slug']/'LICENSE.md';z.write(p,p.relative_to(OUT))
        for name in ['README.md','comparison-manifest.json']:z.write(OUT/name,name)
    print('Bundle:',archive,flush=True)

def write_readme(records):
    lines=['# 简声 5 本 A/B 排版对照样书','',
           'A 为当前候选文件的完整副本；B 为紧凑排版实验版，书架标题带 [LucidRead Compact B]，并使用独立标识。两版均保留原著、封面、插图、目录和许可。', '',
           '| 书籍 | A 当前版 | B 紧凑版 | 对比重点 |','| --- | --- | --- | --- |']
    for r in records:
        a=r['variants']['A']['path'].split('/comparison-5/')[1];b=r['variants']['B']['path'].split('/comparison-5/')[1]
        lines.append(f"| {r['original_title']} | [A]({a}) | [B]({b}) | {r['focus_zh']} |")
    lines += ['', '## B 版改动', '',
              '- 普通正文段前后各 0.18em、后续段落首行缩进 1.2em；开篇首段不缩进。行高继承阅读器，不固定字体、字号或颜色。',
              '- 普通英文段落两端对齐并允许自动断词，段落末行自然排列；诗歌、引用和题记保留自然对齐。',
              '- 标题顶部/底部留白压至 0.9em / 0.65em，标题后的正文减少额外顶部留白。',
              '- 插图适应正文宽度、最大高度 55vh；取消 full-page 插图的强制前后分页，仍尽量整图显示。',
              '- 独立分卷页、封面、版权、来源及注释页保留，不删除或重排 spine。',
              '', '## 在简声里比较', '',
              '1. 用同一设备、同一阅读模式、同一字体/字号/行距/主题导入 A 与 B；已导入 A 的书可直接使用原书。',
              '2. 从目录进入同一章再比较，避免把两版不同阅读位置当作排版变化。重点检查表中位置、段落行尾、标题留白、插图前后及注释跳转。',
              '3. B 版为新书，原书进度不迁移、不覆盖；源文件及现有 120 本目录未替换。',
              '', '## 必须区分：文件样式与 App 样式', '',
              '简声分页目前设置 publisherStyles=false，用户排版规则可能覆盖书内 CSS；上下滚动使用原生段落视图，不读取这些 CSS，因此 B 版不能改变原生滚动模式的每侧 48 点边距、字号和段距。若两版在该模式下相同，这是阅读器的渲染路径限制，不说明需要转 TXT。',
              '本轮交付是文件对照，不修改 App，不声称解决真机空白页或 VoiceOver 问题。App 侧排版优化需另行实现并按项目规则构建、回归。',
              '', '## 验证', '',
              '10 个文件均通过结构检查与 EPUBCheck 5.4.0；逐元素检查确认正文、原有元素属性/ID、链接和章节顺序保持，插图与原有 CSS 字节不变。B 只增加样式链接/样式文件，并修改包级标题、唯一标识及修改日期。',
              'comparison-manifest.json 包含各文件 SHA-256、来源版本及校验记录。尚未在简声真机进行视觉与 VoiceOver 验收。']
    (OUT/'README.md').write_text('\n'.join(lines)+'\n')

if __name__=='__main__':main()

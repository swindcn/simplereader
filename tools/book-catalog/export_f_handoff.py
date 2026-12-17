#!/usr/bin/env python3
"""Produce a portable local browsing index and file inventory for the completed library."""
import csv
import html
import json
from pathlib import Path
from optimize_catalog_f import BASE,ROOT,PROFILE

def main():
 cat=json.loads((BASE/'catalog-f.json').read_text());books=cat['books'];folder=BASE/'books';rows=[];cards=[]
 for b in books:
  id=b['id'];p=folder/id;m=json.loads((p/'metadata.json').read_text());e=html.escape
  rows.append([id,b['title'],', '.join(b['authors']),b['category'],b.get('abstract',''),str((p/'book.epub').relative_to(ROOT)),str((p/'cover.jpg').relative_to(ROOT)),str((p/'metadata.json').relative_to(ROOT)),b['file']['sha256'],b['cover']['master_sha256']])
  text=' '.join([b['title'],*b['authors'],b['category'],b.get('category_zh','')]).lower()
  cards.append(f'<article data-search="{e(text,quote=True)}"><a href="{id}/book.epub"><img loading="lazy" src="{id}/cover.jpg" alt="{e(b["title"],quote=True)} cover" width="280" height="420"></a><div class="copy"><div class="category">{e(b.get("category_zh",b["category"]))}</div><h2>{e(b["title"])}</h2><p class="author">{e(", ".join(b["authors"]))}</p><p class="brief">{e(b.get("abstract",""))}</p><nav><a href="{id}/book.epub">EPUB</a><a href="{id}/metadata.json">资料</a><a href="{id}/cover-master.jpg">封面</a></nav></div></article>')
 with (BASE/'catalog-f.csv').open('w',newline='',encoding='utf-8-sig') as f:
  w=csv.writer(f);w.writerow(['id','title','authors','category','abstract_en','epub_path','cover_path','metadata_path','epub_sha256','embedded_cover_sha256']);w.writerows(rows)
 css='''*{box-sizing:border-box}body{margin:0;background:#f6f4ef;color:#242820;font:16px -apple-system,BlinkMacSystemFont,sans-serif}header,main{max-width:1440px;margin:auto;padding:30px}header{border-bottom:1px solid #d8dbd2}h1{font-size:32px;margin:8px 0 12px}.eyebrow{font-size:12px;letter-spacing:.14em;color:#62705b}header p{color:#697064;line-height:1.7;max-width:850px}input{margin:12px 0;width:min(100%,520px);padding:14px;border:1px solid #bbbfb3;border-radius:8px;background:white;font:inherit}#count{margin-left:18px;color:#62705b}.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(210px,1fr));gap:28px}article{min-width:0;background:#fff;border:1px solid #e1e2db;border-radius:6px;overflow:hidden}article[hidden]{display:none}article img{display:block;width:100%;height:auto;aspect-ratio:2/3;object-fit:cover}.copy{padding:16px}.category{font-size:11px;color:#66775d}h2{font-family:Georgia,serif;font-size:20px;line-height:1.2;margin:10px 0}.author{font-size:13px;color:#666}.brief{font-size:13px;line-height:1.6;min-height:62px;display:-webkit-box;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden}nav{display:flex;gap:16px;margin-top:20px}a{color:#35543d;text-decoration:none}a:hover{text-decoration:underline}footer{max-width:1440px;margin:0 auto;padding:30px;color:#66775d;font-size:13px}@media(max-width:500px){header,main{padding:20px}.grid{grid-template-columns:repeat(2,minmax(0,1fr));gap:12px}.copy{padding:12px}h2{font-size:17px}.brief{display:none}nav{gap:10px;font-size:12px}}'''
 js='''const input=document.getElementById('search');const cards=[...document.querySelectorAll('article')];function filter(){const query=input.value.trim().toLowerCase();let n=0;for(const card of cards){card.hidden=!card.dataset.search.includes(query);if(!card.hidden)n++}document.getElementById('count').textContent=n+' / '+cards.length+' 本'}input.addEventListener('input',filter);filter();'''
 markup='<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>简声 · F 版英文书库交付预览</title><style>'+css+'</style><header><div class="eyebrow">LUCIDREAD · LOCAL LIBRARY · F BASELINE</div><h1>英文精选书库</h1><p>120 本本地交付素材。新 AI 封面、优化 EPUB 和来源资料已按书整理；这是本地预览，尚未上线书城。内容免费下载，阅读与听书沿用 App 试用及订阅规则。</p><input id="search" type="search" placeholder="搜索书名、作者或分类" aria-label="搜索书名、作者或分类"><span id="count"></span></header><main><div class="grid">'+''.join(cards)+'</div></main><footer>美国优先 · 来源许可随书保存 · App 真机读听/VoiceOver 验收待完成 · '+PROFILE+'</footer><script>'+js+'</script></html>'
 (folder/'index.html').write_text(markup)
 lines=['# 简声英文书库 · F 基线','', '120 本当前优化版，原 EPUB 和旧封面保存在各书 original/ 子目录。所有素材为本地 draft，尚未生产上架。','', '[打开封面及书籍预览](index.html)','', '每本目录包含 book.epub、cover-master.jpg、cover.jpg、cover-thumb.jpg、cover-generated.png、cover-generation.json、metadata.json、abstract.txt、description.txt、description.html、LICENSE.md、content.opf、record.json、optimization-f.json 和 EPUBCheck 报告。','', '| 书名 | 作者 | 目录 | 简介/资料 |','| --- | --- | --- |']
 for b in books:lines.append(f'| [{b["title"]}]({b["id"]}/book.epub) | {", ".join(b["authors"])} | [{b["id"]}]({b["id"]}/) | [metadata]({b["id"]}/metadata.json) |')
 (folder/'README.md').write_text('\n'.join(lines)+'\n')
 print('Exported 120-book HTML preview, README and CSV inventory')
if __name__=='__main__':main()

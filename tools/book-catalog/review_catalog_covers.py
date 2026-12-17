#!/usr/bin/env python3
import json,unicodedata,re
from pathlib import Path
from PIL import Image,ImageDraw,ImageFont
ROOT=Path(__file__).resolve().parents[2];BASE=ROOT/'output/book-catalog-v1.2.0';JOBS=BASE/'f-cover-jobs'
def words(s):return set(re.findall(r'[a-z0-9]+',unicodedata.normalize('NFKD',s.replace('’', '').replace("'", '')).encode('ascii','ignore').decode().lower()))
def main():
 jobs=json.loads((JOBS/'jobs.json').read_text());ocr={x['id']:x for x in json.loads((JOBS/'ocr.json').read_text())} if (JOBS/'ocr.json').exists() else {};available=[];issues=[]
 for job in jobs:
  p=JOBS/job['id']/'generation.json'
  if not p.exists():continue
  g=json.loads(p.read_text())
  if g['status']!='generated':issues.append({'id':job['id'],'title':job['title'],'issue':'generation_failed'});continue
  available.append((job,g));seen=words(' '.join(ocr.get(job['id'],{}).get('lines',[])))
  for field,value in [('title',job['title']),('author',' '.join(job['authors']))]:
   expected=words(value)-{'the','of','and','a','in','to','from','with','at','on','an','s'}
   missing={w for w in expected if len(w)>1 and not any(w in x for x in seen)}
   if missing and job['id'] in ocr:issues.append({'id':job['id'],'title':job['title'],'field':field,'missing':sorted(missing),'ocr':ocr[job['id']].get('lines')})
 out=BASE/'f-cover-review';out.mkdir(exist_ok=True)
 font=ImageFont.truetype('/Library/Fonts/Arial Unicode.ttf',16)
 for start in range(0,len(available),12):
  sheet=Image.new('RGB',(1440,900),'#eeeeee');d=ImageDraw.Draw(sheet)
  for i,(job,g) in enumerate(available[start:start+12]):
   im=Image.open(g['source_png']).convert('RGB');im.thumbnail((220,330));x=(i%6)*240+10;y=(i//6)*450+10;sheet.paste(im,(x,y));label=f"{job['index']+1:03} {job['title']}"
   rows=[]
   while len(label)>25:
    split=label.rfind(' ',0,25);split=split if split>0 else 25;rows.append(label[:split]);label=label[split:].strip()
   rows.append(label);rows.append(', '.join(job['authors']));rows.append(g['style'])
   d.multiline_text((x,y+340),'\n'.join(rows),font=font,fill='black',spacing=4)
  sheet.save(out/f"sheet-{start//12+1:02}.jpg",quality=92)
 (out/'issues.json').write_text(json.dumps(issues,ensure_ascii=False,indent=2)+'\n');print('Available',len(available),'OCR issues',len(issues))
 for issue in issues:print(json.dumps(issue,ensure_ascii=False))
if __name__=='__main__':main()

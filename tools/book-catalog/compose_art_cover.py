#!/usr/bin/env python3
"""Native SVG typography on independently generated art; preserve all source assets."""
import base64
import json
import shutil
from pathlib import Path
import cairosvg
ROOT=Path(__file__).resolve().parents[2];JOBS=ROOT/'output/book-catalog-v1.2.0/f-cover-jobs'
LAYOUTS={
 'se-0c47a413efda5b13':[(160,44,4,'THE ADVENTURES OF'),(298,106,0,'HUCKLEBERRY'),(458,146,8,'FINN'),(575,46,6,'MARK TWAIN')],
 'se-ca6cfe222efe0f2c':[(130,52,3,'THE WONDERFUL'),(252,106,2,'WIZARD'),(372,104,2,'OF OZ'),(470,42,5,'L. FRANK BAUM')]
}
def main():
 for id,lines in LAYOUTS.items():
  folder=JOBS/id;source=folder/'generation-art.json'
  if not source.exists():continue
  record=json.loads(source.read_text());art=Path(record['source_png']);shutil.copyfile(art,folder/'cover-ai-art.png')
  svg='<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1024" height="1536" viewBox="0 0 1024 1536"><image width="1024" height="1536" xlink:href="data:image/png;base64,'+base64.b64encode(art.read_bytes()).decode()+'"/><g fill="#ffdfa3" text-anchor="middle" font-family="Baskerville,serif">'
  for y,size,spacing,text in lines:svg+=f'<text x="512" y="{y}" font-size="{size}" letter-spacing="{spacing}">{text}</text>'
  svg+='</g></svg>';editable=folder/'cover-editable.svg';editable.write_text(svg);dest=folder/'cover-typed.png';cairosvg.svg2png(bytestring=svg.encode(),write_to=str(dest))
  original=folder/'generation.json';backup=folder/'generation-initial.json'
  if not backup.exists():shutil.copyfile(original,backup)
  record.update(status='generated',source_png=str(dest),art_source=str(art),tool='image_gen.imagegen + native SVG typography',typography_lines=[x[-1] for x in lines],note='AI artwork plus separately typeset title/author; output errors affected full-cover image generation. Source illustration and editable layout retained.')
  (folder/'generation.json').write_text(json.dumps(record,ensure_ascii=False,indent=2)+'\n');print('Composed',id)
if __name__=='__main__':main()

#!/usr/bin/env python3
"""Create a separate Alice E cover trial from the generated image; preserve D."""
import io
import json
import re
import subprocess
import uuid
import xml.etree.ElementTree as E
import zipfile
from pathlib import Path
from PIL import Image
import make_refined_samples as d

out=d.OUT/'ai-cover-preview';generation=json.loads((out/'generation.json').read_text())
image=Image.open(out/'alice-new-cover.png').convert('RGB')
image.save(out/'cover-master.jpg',quality=95,subsampling=0,optimize=True)
for name,size in [('cover-web.jpg',(700,1050)),('cover-thumb.jpg',(280,420))]:
    image.resize(size,Image.Resampling.LANCZOS).save(out/name,quality=92,optimize=True)
c=next(b for b in json.loads((d.SOURCE/'manifest.json').read_text())['books'] if b['slug']=='alice-in-wonderland')
source=d.ROOT/c['path'];dest=out/'alice-in-wonderland-E-ai-cover.epub'
source_url=next(b['source_url'] for b in json.loads((d.OUT/'manifest.json').read_text())['books'] if b['slug']=='alice-in-wonderland')
result=d.build_refined(source,dest,(out/'cover-master.jpg').read_bytes(),source_url)
with zipfile.ZipFile(dest) as z:files={i.filename:z.read(i) for i in z.infolist()}
helper=d.load_helper('comparison','make_comparison_samples.py')
opf=files['epub/content.opf'].decode();root=E.fromstring(files['epub/content.opf']);uid_id=root.attrib['unique-identifier']
uid=next(e.text for e in root.findall('o:metadata/d:identifier',d.NS) if e.attrib.get('id')==uid_id)
opf=helper.replace_text(opf,'dc:title','Alice’s Adventures in Wonderland [LucidRead AI Cover E]')
opf=helper.replace_text(opf,'dc:identifier','urn:uuid:'+str(uuid.uuid5(uuid.NAMESPACE_URL,uid+'/imagegen-cover-e-v1')),uid_id)
files['epub/content.opf']=opf.encode()
with zipfile.ZipFile(dest,'w') as z:
    for name in ['mimetype',*sorted(n for n in files if n!='mimetype')]:
        info=zipfile.ZipInfo(name,(2026,12,9,0,0,0));info.compress_type=zipfile.ZIP_STORED if name=='mimetype' else zipfile.ZIP_DEFLATED
        z.writestr(info,files[name])
prepare=d.load_helper('prepare','prepare_catalog.py');qa=prepare.inspect_epub(dest);assert qa['structural_status']=='passed',qa
java='/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java';jar=d.ROOT/'output/book-catalog-v1.2.0/tooling/epubcheck-5.4.0/epubcheck.jar';report=out/'epubcheck-E.json'
p=subprocess.run([java,'-Xmx512m','-jar',jar.name,str(dest),'--json',str(report)],cwd=jar.parent,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=120)
(out/'epubcheck-E.log').write_text(p.stdout);assert p.returncode==0,p.stdout
assert not any(m['severity'] in ['WARNING','ERROR','FATAL'] for m in json.loads(report.read_text())['messages'])
result.update(title='Alice’s Adventures in Wonderland [LucidRead AI Cover E]',path=str(dest.relative_to(d.ROOT)),sha256=d.sha(dest.read_bytes()),
              epubcheck='passed',cover_source='built-in imagegen',cover_master=str((out/'cover-master.jpg').relative_to(d.ROOT)),cover_dimensions=list(image.size))
(out/'sample-E.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
generation['status']='separate_E_trial_embedded; original_design_D_preserved';generation['epub']='alice-in-wonderland-E-ai-cover.epub'
(out/'generation.json').write_text(json.dumps(generation,ensure_ascii=False,indent=2)+'\n')
print('AI cover E EPUB validated',dest,flush=True)

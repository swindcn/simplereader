#!/usr/bin/env python3
"""Validate locally prepared EPUBs; logs and original diagnostics are retained."""
import argparse
import concurrent.futures
import importlib.util
import json
import subprocess
from collections import Counter
from pathlib import Path

spec=importlib.util.spec_from_file_location('prep',Path(__file__).with_name('prepare_catalog.py'))
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
ROOT=m.ROOT

def check(seed,java,jar):
    base=ROOT/'output/book-catalog-v1.2.0'
    # Only process archives the acquisition stage has finished reading.
    book_id='se-'+m.sha(seed['source_path'].encode())[:16]
    folder=base/'books'/book_id
    if not (folder/'record.json').exists(): return None
    record=m.prepare(seed,base)
    path=ROOT/record['file']['path']
    summary=folder/'epubcheck.json'
    if summary.exists():
        cached=json.loads(summary.read_text())
        if cached.get('file_sha256')==record['file']['sha256']: return cached
    report=folder/'epubcheck-details.json'
    process=subprocess.run([str(java),'-Xmx512m','-jar',str(jar),str(path),'--json',str(report)],
                           stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=120)
    (folder/'epubcheck.log').write_text(process.stdout)
    details=json.loads(report.read_text())
    counts=Counter()
    for msg in details.get('messages',[]):
        # A single diagnostic can carry several affected locations.
        counts[msg['severity']]+=max(1,len(msg.get('locations',[]))+msg.get('additionalLocations',0))
    result={'title':record['title'],'status':'passed' if process.returncode==0 else 'failed',
            'tool':'EPUBCheck 5.4.0','exit_code':process.returncode,'messages_by_severity':dict(counts),
            'file_sha256':record['file']['sha256'],'report':str(report.relative_to(ROOT))}
    m.dump(summary,result)
    print(result['status']+': '+record['title'],flush=True)
    return result

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--java',required=True);p.add_argument('--jar',required=True)
    args=p.parse_args()
    seeds=json.loads((ROOT/'docs/book-catalog/english-selection-120.json').read_text())
    results=[]
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        jobs=[pool.submit(check,s,Path(args.java),Path(args.jar)) for s in seeds]
        for job in concurrent.futures.as_completed(jobs):
            r=job.result()
            if r:results.append(r)
    m.dump(ROOT/'output/book-catalog-v1.2.0/epubcheck-summary.json',results)
    print('Checked',len(results),'failed',sum(r['status']=='failed' for r in results),flush=True)

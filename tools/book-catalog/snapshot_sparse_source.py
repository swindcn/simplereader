#!/usr/bin/env python3
"""Create a pinned selected-file source snapshot from a completed sparse checkout."""
import argparse
import hashlib
import json
import subprocess
import zipfile
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--source-path',required=True);p.add_argument('--checkout',required=True)
    args=p.parse_args()
    checkout=Path(args.checkout).resolve()
    assert checkout.is_relative_to(ROOT/'output/book-catalog-v1.2.0')
    seedfile=ROOT/'docs/book-catalog/english-selection-120.json'
    seeds=json.loads(seedfile.read_text());seed=next(r for r in seeds if r['source_path']==args.source_path)
    def git(*args): return subprocess.check_output(['git','-C',str(checkout),*args],text=True).strip()
    repo=args.source_path.replace('/','_')
    assert git('remote','get-url','origin')=='https://github.com/standardebooks/'+repo+'.git'
    commit=git('rev-parse','HEAD')
    if seed.get('source_commit'):
        assert seed['source_commit']==commit, 'checkout differs from the pinned source revision'
    entries=[checkout/'LICENSE.md',*sorted((checkout/'src').rglob('*')),checkout/'images/cover.jpg']
    assert (checkout/'src/epub/content.opf').exists()
    assert (checkout/'LICENSE.md').exists()
    dest=ROOT/'output/book-catalog-v1.2.0/sources'/('se-'+hashlib.sha256(args.source_path.encode()).hexdigest()[:16]+'.zip')
    dest.parent.mkdir(parents=True,exist_ok=True)
    with zipfile.ZipFile(dest,'w',zipfile.ZIP_DEFLATED) as z:
        z.comment=commit.encode('ascii')
        for f in entries:
            if f.is_file(): z.write(f,repo+'-'+commit+'/'+str(f.relative_to(checkout)))
    seed['source_archive_kind']='selected_files_from_pinned_git_sparse_checkout'
    seedfile.write_text(json.dumps(seeds,ensure_ascii=False,indent=2)+'\n')
    print(dest, dest.stat().st_size,commit)

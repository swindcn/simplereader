// Assemble offline review materials only. This is not an App Store distribution step.
import './collect-notices.mjs';
import {createHash} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {cpSync, existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
const root = fileURLToPath(new URL('../../',import.meta.url));
const cache = join(root,'.piper-local');
const kit = join(cache,'source-kit');
mkdirSync(kit,{recursive:true});
const sources = [
  ['eigen-5.0.1.tar.gz','https://gitlab.com/libeigen/eigen/-/archive/5.0.1/eigen-5.0.1.tar.gz',
    'e9c326dc8c05cd1e044c71f30f1b2e34a6161a3b6ecf445d56b53ff1669e3dec'],
  ['eigen-ort.zip','https://github.com/eigen-mirror/eigen/archive/1d8b82b0740839c0de7f1242a3585e3390ff5f33/eigen-1d8b82b0740839c0de7f1242a3585e3390ff5f33.zip',
    '6a60d76351f97132669daeeb721d6bf14b008101883ad2d687a3201c5c461eb0']
];
for (const [name,url,hash] of sources) {
  const file = join(cache,name);
  if (!existsSync(file)) execFileSync('curl',['-fsSL','--retry','2','--max-time','120',url,'-o',file]);
  if (createHash('sha256').update(readFileSync(file)).digest('hex') !== hash) throw Error('Invalid source: '+name);
  cpSync(file,join(kit,name));
}
writeFileSync(join(kit,'source-archives.json'),JSON.stringify(sources,null,2)+'\n');
for (const dir of ['piper-notices','piper-models']) {
  cpSync(join(root,'docs/version-planning',dir),join(kit,dir),{recursive:true});
}
cpSync(join(root,'docs/version-planning/V1.2.1-piper-license-audit.md'),join(kit,'audit.md'));
console.log('Review only: two verified source archives plus notices and model evidence, no voice weights.');

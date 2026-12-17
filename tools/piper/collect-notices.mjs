import {createHash} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';

const root = fileURLToPath(new URL('../../docs/version-planning/piper-notices/',import.meta.url));
const sources = {
  CMUdict:'cmusphinx/cmudict/74790861f652b15e4ac49015a90074ad62a27690/LICENSE',
  'sherpa-onnx':'k2-fsa/sherpa-onnx/v2.0.4/LICENSE',
  onnxruntime:'microsoft/onnxruntime/v1.28.2/LICENSE',
  'onnxruntime-ThirdPartyNotices':'microsoft/onnxruntime/v1.28.2/ThirdPartyNotices.txt',
  'kaldi-native-fbank':'csukuangfj/kaldi-native-fbank/v1.23.3/LICENSE',
  kaldi_native_io:'csukuangfj/kaldi_native_io/v1.23.2/LICENSE',
  kissfft:'mborgerding/kissfft/febd4caeed32e33ad8b2e0bb5ea77542c40f18ec/COPYING',
  'kissfft-terms':'mborgerding/kissfft/febd4caeed32e33ad8b2e0bb5ea77542c40f18ec/LICENSES/BSD-3-Clause',
  openfst:'csukuangfj/openfst/v1.8.5-2026-11-21/COPYING',
  kaldifst:'k2-fsa/kaldifst/v1.9.2/LICENSE',
  'kaldi-decoder':'k2-fsa/kaldi-decoder/v0.6.5/LICENSE',
  'kaldi-hmm-gmm':'csukuangfj/kaldi-hmm-gmm/v1.4.0/LICENSE',
  'simple-sentencepiece':'pkufool/simple-sentencepiece/v0.7/LICENSE',
  utf8proc:'JuliaStrings/utf8proc/v2.12.0/LICENSE.md',
  'nlohmann-json':'nlohmann/json/v3.12.0/LICENSE.MIT',
  'hclust-cpp':'csukuangfj/hclust-cpp/2026-02-25/LICENSE',
  'Eigen-ORT':'eigen-mirror/eigen/1d8b82b0740839c0de7f1242a3585e3390ff5f33/COPYING.MPL2',
  'Eigen-Sherpa':'eigen-mirror/eigen/5.0.1/COPYING.MPL2',
};
const manifest = join(root,'sources.json');
const pinned = existsSync(manifest) ? JSON.parse(readFileSync(manifest)) : null;
if (!pinned && process.argv[2] !== '--record') throw Error('Missing notice manifest');
mkdirSync(root,{recursive:true});
const index = {};
for (const [key,source] of Object.entries(sources)) {
  const url = 'https://raw.githubusercontent.com/'+source;
  const path = join(root,key+'.txt');
  try {
    const data = existsSync(path) ? readFileSync(path) :
      execFileSync('curl',['-fsSL','--max-time','25','--retry','1',url],{maxBuffer:8<<20});
    if (data.length < 200 || !/license|copyright/i.test(data.toString()) || /<html/i.test(data.toString().slice(0,200))) throw Error('invalid notice');
    const sha256 = createHash('sha256').update(data).digest('hex');
    if (pinned && (pinned[key]?.sha256 !== sha256 || pinned[key]?.url !== url)) throw Error('unverified source');
    if (!existsSync(path)) writeFileSync(path,data);
    index[key] = {url,sha256};
  } catch (error) {
    process.exitCode = 1;
    console.error(key, error.message.slice(0,150));
  }
}
if (!process.exitCode && !pinned) writeFileSync(manifest,JSON.stringify(index,null,2)+'\n');
console.log(Object.keys(index).length,'verified notice files');

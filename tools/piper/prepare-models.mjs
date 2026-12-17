import {createHash} from 'node:crypto';
import {existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';

const revision = '787e2bde51f316fdd6727dbe37b765f37c766413';
const evidence = fileURLToPath(new URL('../../docs/version-planning/piper-models/',import.meta.url));
const sha = data => createHash('sha256').update(data).digest('hex');
const models = [
  ['kristin','medium','5849957f929cbf720c258f8458692d6103fff2f0e3d3b19c8259474bb06a18d4','f9a5c375c70ddc33ccdb3969c76a4d7cc5255ac08119a312b0034a1d07041be6'],
  ['john','medium','789c6c875726e627ddee93d51d8727859abe9c091c3d141591f4b83c2072e988','7ab60237f77e06c8f32b811080b7ad82d23bc5bacc4bba2c35e58aeae6833364'],
  ['ljspeech','high','5d4f08ba6a2a48c44592eed3ce56bf85e9de3dd4e20df90541ae68a8310c029a','fea8faae21240174e972568a004f1d7afb01a93dbc7b3a58c36ecdc1bae82e33'],
];
const tokensSHA256 = 'ef3a7e4a8d1af0c9d4dc45aaae1a6242ebe24a7ed6f3d025a49eb29682784c6d';

// Append only ONNX ModelProto.metadata_props (field 14). Each fixed ASCII field
// is shorter than 128 bytes, so all lengths have a single-byte varint.
function metadata() {
  const fields = {model_type:'vits',comment:'piper',language:'English',voice:'en',
    has_espeak:'1',n_speakers:'1',sample_rate:'22050'};
  return Buffer.concat(Object.entries(fields).map(([key,value]) =>
    Buffer.from([114,4+key.length+value.length,10,key.length,...Buffer.from(key),18,value.length,...Buffer.from(value)])));
}
const fetchBytes = url => execFileSync('curl',['-fsSL','--retry','2','--max-time','240',url],{maxBuffer:128<<20});
export function prepareModels(directory, lab, cache, record = false) {
  const index = join(evidence,'manifest.json');
  const pins = existsSync(index) ? JSON.parse(readFileSync(index)) : null;
  if (!pins && !record) throw Error('Missing model evidence');
  mkdirSync(evidence,{recursive:true});
  const manifest = {};
  for (const [name,quality,original,converted] of models) {
    const id = 'en_US-'+name+'-'+quality;
    const base = 'https://huggingface.co/rhasspy/piper-voices/resolve/'+revision+'/en/en_US/'+name+'/'+quality+'/';
    const file = id+'.onnx';
    const checksums = {};
    for (const suffix of ['.json','.card']) {
      const path = join(evidence,id+suffix);
      const bytes = existsSync(path) ? readFileSync(path) : fetchBytes(base+(suffix === '.json' ? file+'.json' : 'MODEL_CARD'));
      checksums[suffix] = sha(bytes);
      if (pins && pins[id]?.checksums[suffix] !== checksums[suffix]) throw Error('Model evidence modified: '+path);
      if (!existsSync(path)) writeFileSync(path, bytes);
    }
    const config = JSON.parse(readFileSync(join(evidence,id+'.json')));
    if (config.audio.sample_rate !== 22050 || config.audio.quality !== quality || config.num_speakers !== 1) throw Error('Unexpected voice configuration: '+id);
    const tokens = Object.entries(config.phoneme_id_map).filter(([key])=>key!=='\n' && [...key].length===1)
      .map(([key,ids])=>key+' '+ids[0]+'\n').join('');
    const sorted = tokens.trimEnd().split('\n').sort().join('\n')+'\n';
    const tokenData = sha(tokens) === tokensSHA256 ? tokens : sorted;
    if (sha(tokenData) !== tokensSHA256) throw Error('Token map mismatch: '+id);
    const target = join(directory,file);
    const footer = metadata();
    let raw;
    for (const path of [target,join(lab,file),join(cache,name+'-upstream.onnx')]) {
      if (!existsSync(path)) continue;
      const bytes = readFileSync(path);
      if (sha(bytes) === original) { raw = bytes; break; }
      if (sha(bytes) === converted) { raw = bytes.subarray(0,-footer.length); break; }
    }
    raw ??= fetchBytes(base+file);
    if (sha(raw) !== original) throw Error('Model source mismatch: '+id);
    const ready = Buffer.concat([raw,footer]);
    if (sha(ready) !== converted) throw Error('ONNX conversion mismatch: '+id);
    writeFileSync(target,ready);
    writeFileSync(join(directory,name === 'kristin' ? 'tokens.txt' : id+'-tokens.txt'),tokenData);
    manifest[id] = {base,original,converted,checksums,tokensSHA256};
  }
  if (pins && JSON.stringify(pins) !== JSON.stringify(manifest)) throw Error('Model metadata changed');
  if (!pins) writeFileSync(index,JSON.stringify(manifest,null,2)+'\n');
}

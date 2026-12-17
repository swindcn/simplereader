import {createHash} from 'node:crypto';
import {existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {execFileSync} from 'node:child_process';

const revision = '74790861f652b15e4ac49015a90074ad62a27690';
const sources = {
  'cmudict.dict': '81917843c7f44ce2b094ac63873c2c7a4cf802040792c455ba3ca406891c3d22',
  LICENSE: 'bd4ce8e44170a5f9f481310ca85c51de3c4f851a65e679b40e603b143bd3542a',
};
const sha = data => createHash('sha256').update(data).digest('hex');

// Original ARPAbet -> American English IPA mapping. No eSpeak data or old lexicon input.
const phones = {
  AA:'ɑː', AE:'æ', AH:'ʌ', AO:'ɔː', AW:'aʊ', AY:'aɪ', EH:'ɛ', ER:'ɜː',
  EY:'eɪ', IH:'ɪ', IY:'iː', OW:'oʊ', OY:'ɔɪ', UH:'ʊ', UW:'uː',
  B:'b', CH:'tʃ', D:'d', DH:'ð', F:'f', G:'ɡ', HH:'h', JH:'dʒ', K:'k',
  L:'l', M:'m', N:'n', NG:'ŋ', P:'p', R:'ɹ', S:'s', SH:'ʃ', T:'t',
  TH:'θ', V:'v', W:'w', Y:'j', Z:'z', ZH:'ʒ',
};
function phone(token) {
  const base = token.replace(/\d$/, '');
  if (!phones[base]) throw new Error('Unknown CMU phone: '+token);
  if (token === 'ER0') return 'ɚ';
  if (token === 'AH0') return 'ə';
  if (token === 'IY0') return 'i';
  return (token.endsWith('1') ? 'ˈ' : token.endsWith('2') ? 'ˌ' : '') + phones[base];
}

export function prepareEnglish(directory, cache, tokensPath) {
  mkdirSync(cache, {recursive:true});
  for (const [name, hash] of Object.entries(sources)) {
    const path = join(cache, name);
    if (!existsSync(path)) {
      const url = 'https://raw.githubusercontent.com/cmusphinx/cmudict/'+revision+'/'+name;
      const data = execFileSync('curl', ['-fsSL','--retry','2','--max-time','90',url], {maxBuffer: 8 << 20});
      if (sha(data) !== hash) throw new Error('Unexpected download: '+name);
      writeFileSync(path,data);
    }
    if (sha(readFileSync(path)) !== hash) throw new Error('Untrusted CMU input: '+name);
  }
  const tokens = new Set(readFileSync(tokensPath,'utf8').split('\n').map(line=>line[0]));
  const entries = new Map();
  for (const line of readFileSync(join(cache,'cmudict.dict'),'utf8').split('\n')) {
    const [key,...arpabet] = line.split('#')[0].trim().split(/\s+/);
    if (!/^[a-z]+(?:'[a-z]+)*$/.test(key)) continue; // primary pronunciation only
    const ipa = arpabet.map(phone).join('');
    if (!ipa || [...ipa].some(c=>!tokens.has(c))) throw new Error('Invalid IPA for '+key);
    entries.set(key,ipa);
  }
  for (const word of ['her','or','seem','technician','per']) {
    if (!entries.has(word)) throw new Error('Missing word: '+word);
  }
  const data = [...entries].map(([key,ipa])=>key+'\t'+ipa+'\n').join('');
  const license = readFileSync(join(cache,'LICENSE'));
  writeFileSync(join(directory,'CMUdict-LICENSE.txt'),license);
  writeFileSync(join(directory,'en-US.ipa.tsv'),data);
  const info = {source:'https://github.com/cmusphinx/cmudict/tree/'+revision, sources,
    format:'LucidRead CMU primary pronunciation, ARPAbet mapped to IPA v1',
    entries:entries.size,sha256:sha(data)};
  writeFileSync(join(directory,'en-US.provenance.json'),JSON.stringify(info,null,2)+'\n');
  return info;
}

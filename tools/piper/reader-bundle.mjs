import {createHash} from 'node:crypto';
import {copyFileSync, mkdirSync, readFileSync, readdirSync} from 'node:fs';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';

const local = fileURLToPath(new URL('../../.piper-local/', import.meta.url));
const docs = fileURLToPath(new URL('../../docs/version-planning/', import.meta.url));
const digest = path => createHash('sha256').update(readFileSync(path)).digest('hex');
const weights = {
  'en_US-kristin-medium.onnx': '8c587920c067fc24c1af61e548bc15d7236880a4965b4300144db4b4294d414e',
  'en_US-john-medium.onnx': '7e67fe8ea046722483b19217399b3a8cf4160863bf4da58b201a6ad09239ffea',
  'en_US-ljspeech-high.onnx': '3c82b96e8847799899fcbd6a782865495c412a4e8e6dbd8853906d3ff1b9e8a3'
};

function resources() {
  const files = new Map();
  const include = (folder, name, hash = digest(join(folder, name))) => {
    files.set(name, {source: join(folder, name), hash});
  };
  for (const [file, hash] of Object.entries(weights)) include(join(local, 'English-fp16'), file, hash);
  include(join(local,'English-v1'), 'en-US.ipa.tsv', '74f6db5357079a658f325adeead02055ebadb27d01f1332e82f8cdce627b29af');
  include(join(local,'English-v1'), 'tokens.txt', 'ef3a7e4a8d1af0c9d4dc45aaae1a6242ebe24a7ed6f3d025a49eb29682784c6d');
  const notices = join(docs, 'piper-notices');
  include(notices, 'VoiceSources.txt');
  include(notices, 'sources.json');
  for (const [id, pin] of Object.entries(JSON.parse(readFileSync(join(notices, 'sources.json'))))) {
    include(notices, id+'.txt', pin.sha256);
  }
  const models = join(docs, 'piper-models');
  include(models, 'manifest.json');
  for (const [id, pin] of Object.entries(JSON.parse(readFileSync(join(models, 'manifest.json'))))) {
    include(models, id+'.card', pin.checksums['.card']);
  }
  return files;
}

export function checkReaderBundle(directory) {
  const expected = resources();
  const files = readdirSync(directory, {withFileTypes: true});
  if (files.length !== expected.size) throw Error('incomplete_or_extra_piper_resources');
  for (const file of files) {
    if (!file.isFile() || !expected.has(file.name)
        || digest(join(directory, file.name)) !== expected.get(file.name).hash) {
      throw Error('unexpected_piper_resource: '+file.name);
    }
  }
}

export function prepareReaderBundle() {
  const directory = join(local, 'PiperEnglish');
  mkdirSync(directory, {recursive:true});
  for (const [name, {source}] of resources()) copyFileSync(source, join(directory, name));
  checkReaderBundle(directory);
  return directory;
}

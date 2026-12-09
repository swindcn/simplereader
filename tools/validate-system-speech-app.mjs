import {readdirSync, statSync} from 'node:fs';
import {join, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {execFileSync} from 'node:child_process';

export function validateServiceEnvironment(actual, expected = 'test') {
  if (!['test', 'production'].includes(expected)) throw new Error('invalid_expected_environment');
  if (actual !== expected) throw new Error(`environment_mismatch: expected ${expected}, got ${actual}`);
  return actual;
}

export function validateNoRetiredSpeechAssets(root) {
  let bytes = 0;
  function visit(directory) {
    for (const entry of readdirSync(directory, {withFileTypes: true})) {
      if (/onnx|sherpa|kokoro|offlinevoicekit|offlinespeech|\.(?:ort|safetensors)$/i.test(entry.name)) {
        throw new Error(`retired_speech_asset: ${entry.name}`);
      }
      const path = join(directory, entry.name);
      if (entry.isDirectory()) visit(path);
      else if (entry.isFile()) bytes += statSync(path).size;
    }
  }
  visit(root);
  return {bytes};
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const app = resolve(process.argv[2]);
  const result = validateNoRetiredSpeechAssets(app);
  const environment = execFileSync('/usr/libexec/PlistBuddy',
    ['-c', 'Print :LucidReadServiceEnvironment', join(app, 'Info.plist')], {encoding: 'utf8'}).trim();
  validateServiceEnvironment(environment, process.argv[3]);
  const libraries = execFileSync('xcrun', ['otool', '-L', join(app, 'PureVoice')], {encoding: 'utf8'});
  if (/onnx|sherpa|kokoro|offlinevoicekit/i.test(libraries)) throw new Error('retired_speech_linkage');
  console.log(JSON.stringify({...result, environment, systemSpeechOnly: true}));
}

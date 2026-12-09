import {execFileSync} from 'node:child_process';
import {existsSync, readdirSync} from 'node:fs';
import {join, resolve} from 'node:path';
import {validateNoRetiredSpeechAssets, validateServiceEnvironment} from './validate-system-speech-app.mjs';

const archive = resolve(process.argv[2]);
const app = join(archive, 'Products/Applications/PureVoice.app');
validateNoRetiredSpeechAssets(app);
function plistValue(path, key) {
  return execFileSync('/usr/libexec/PlistBuddy', ['-c', `Print :${key}`, path], {encoding: 'utf8'}).trim();
}
function version(value) { return value.split('.').map(Number); }
function lower(a, b) {
  const left = version(a), right = version(b);
  for (let i = 0; i < 3; i++) {
    if ((left[i] ?? 0) !== (right[i] ?? 0)) return (left[i] ?? 0) < (right[i] ?? 0);
  }
  return false;
}
const info = join(app, 'Info.plist');
const environment = validateServiceEnvironment(plistValue(info, 'LucidReadServiceEnvironment'), process.argv[3]);
const frameworks = join(app, 'Frameworks');
for (const name of (existsSync(frameworks) ? readdirSync(frameworks) : []).filter(name => name.endsWith('.framework'))) {
  const framework = join(app, 'Frameworks', name), plist = join(framework, 'Info.plist');
  const binary = join(framework, plistValue(plist, 'CFBundleExecutable'));
  const commands = execFileSync('xcrun', ['vtool', '-show-build', binary], {encoding: 'utf8'});
  const minimums = [...commands.matchAll(/\bminos\s+(\d+(?:\.\d+)*)/g)].map(match => match[1]);
  const declared = plistValue(plist, 'MinimumOSVersion');
  if (!minimums.length || minimums.some(minimum => lower(declared, minimum))) {
    throw new Error(`framework_minimum_os_mismatch: ${name} declares ${declared}, binary ${minimums.join(',')}`);
  }
  if (lower(plistValue(info, 'MinimumOSVersion'), declared)) throw new Error(`app_minimum_os_too_low: ${name}`);
}
console.log(JSON.stringify({version: plistValue(info, 'CFBundleShortVersionString'),
  build: plistValue(info, 'CFBundleVersion'), environment, frameworkMinimumsValid: true}));

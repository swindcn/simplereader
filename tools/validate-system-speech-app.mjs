import {readFileSync, readdirSync, statSync, lstatSync} from 'node:fs';
import {checkReaderBundle} from './piper/reader-bundle.mjs';
import {join, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {execFileSync} from 'node:child_process';

export function validateServiceEnvironment(actual, expected = 'test') {
  if (!['test', 'production'].includes(expected)) throw new Error('invalid_expected_environment');
  if (actual !== expected) throw new Error(`environment_mismatch: expected ${expected}, got ${actual}`);
  return actual;
}

export function validateSpeechCapabilities(root, {capability = 'system', platform, localDevelopment = false, fp16 = false, bundleId} = {}) {
  if (!['system', 'piper-local-simulator', 'piper-fp16-simulator', 'piper-fp16'].includes(capability)) throw new Error('unsupported_speech_capability');
  const reader = capability === 'piper-fp16';
  const bundled = reader || capability === 'piper-fp16-simulator';
  const localPiper = capability.endsWith('-simulator');
  if (reader && (platform !== 'iphoneos' || localDevelopment || fp16 || bundleId !== 'com.simplevoice.reader')) {
    throw new Error('invalid_piper_device_build');
  }
  if (localPiper && (platform !== 'iphonesimulator' || localDevelopment !== true)) {
    throw new Error('piper_requires_marked_local_simulator');
  }
  if ((capability === 'piper-fp16-simulator') !== fp16) throw new Error('fp16_marker_mismatch');
  const resources = join(root, 'PiperEnglish');
  if (bundled) {
    if (!lstatSync(resources, {throwIfNoEntry:false})?.isDirectory()) throw new Error('missing_piper_bundle');
    checkReaderBundle(resources);
  }
  const localFrameworks = new Set(['SherpaOnnxC.framework', 'SherpaOnnx.framework', 'sherpa-onnx.framework', 'onnxruntime.framework']);
  const readerFrameworks = new Map([
    ['SherpaOnnxC.framework', ['com.k2-fsa.sherpa-onnx', '2.0.4']],
    ['onnxruntime.framework', ['com.microsoft.onnxruntime', '1.28.2']]
  ]);
  let bytes = 0;
  function visit(directory, inAllowedFramework = false) {
    for (const entry of readdirSync(directory, {withFileTypes: true})) {
      const path = join(directory, entry.name);
      const deviceFramework = reader && directory === join(root, 'Frameworks') &&
        entry.isDirectory() && readerFrameworks.has(entry.name);
      if (deviceFramework) {
        const [identifier, version] = readerFrameworks.get(entry.name);
        const plist = JSON.parse(execFileSync('plutil', ['-convert','json','-o','-',join(path,'Info.plist')]));
        if (plist.CFBundleIdentifier !== identifier || plist.CFBundleShortVersionString !== version ||
            plist.CFBundleExecutable + '.framework' !== entry.name ||
            plist.CFBundleSupportedPlatforms?.join(',') !== 'iPhoneOS') throw Error('invalid_reader_framework: '+entry.name);
      }
      const allowedFramework = deviceFramework || (localPiper && entry.isDirectory() && localFrameworks.has(entry.name));
      if (bundled && directory === resources) {
        bytes += statSync(join(directory, entry.name)).size;
        continue;
      }
      if (/\.(?:onnx|ort|safetensors|ipa\.tsv)$|lexicon.*\.txt$|^cmudict\.dict$/i.test(entry.name)
          || (/kokoro|offlinevoicekit|offlinespeech/i.test(entry.name))
          || (/onnx|sherpa/i.test(entry.name) && !allowedFramework && !inAllowedFramework)) {
        throw new Error(`retired_speech_asset: ${entry.name}`);
      }
      if (entry.isDirectory()) visit(path, inAllowedFramework || allowedFramework);
      else if (entry.isFile()) bytes += statSync(path).size;
    }
  }
  visit(root);
  if (reader) {
    const executable = readFileSync(join(root, 'PureVoice'));
    for (const text of ['PiperEnglish', 'piper.en_US-kristin-medium', 'SherpaOnnx']) {
      if (!executable.includes(text)) throw new Error('missing_reader_speech_engine: ' + text);
    }
    for (const text of ['LUCIDREAD_PIPER_LOCAL_VOICE_DIRECTORY', 'PUREVOICE_UI_TEST_', 'OfflineVoiceKit']) {
      if (executable.includes(text)) throw new Error('unexpected_test_or_legacy_code: ' + text);
    }
  }
  return {bytes, capability};
}

export function validateNoRetiredSpeechAssets(root) {
  const {bytes} = validateSpeechCapabilities(root);
  return {bytes};
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const app = resolve(process.argv[2]);
  const capability = process.argv[4] ?? 'system';
  const plistValue = key => execFileSync('/usr/libexec/PlistBuddy', ['-c', `Print :${key}`, join(app, 'Info.plist')], {encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore']}).trim();
  let localDevelopment = false;
  let fp16 = false;
  if (capability !== 'system') {
    try { localDevelopment = plistValue('LucidReadPiperLocalDevelopment') === 'true'; } catch { }
    try { fp16 = plistValue('LucidReadPiperFP16') === 'true'; } catch { }
  }
  const result = validateSpeechCapabilities(app, {capability,
    bundleId: plistValue('CFBundleIdentifier'),
    platform: capability !== 'system' ? plistValue('DTPlatformName') : undefined, localDevelopment, fp16});
  const environment = execFileSync('/usr/libexec/PlistBuddy',
    ['-c', 'Print :LucidReadServiceEnvironment', join(app, 'Info.plist')], {encoding: 'utf8'}).trim();
  validateServiceEnvironment(environment, process.argv[3]);
  if (fp16 && (environment !== 'test' || plistValue('CFBundleIdentifier') !== 'com.simplevoice.reader.piperfp16')) {
    throw new Error('invalid_fp16_build');
  }
  const libraries = execFileSync('xcrun', ['otool', '-L', join(app, 'PureVoice')], {encoding: 'utf8'});
  if (/kokoro|offlinevoicekit/i.test(libraries)
      || (capability === 'system' && /onnx|sherpa/i.test(libraries))) throw new Error('retired_speech_linkage');
  console.log(JSON.stringify({...result, environment, systemSpeechOnly: capability === 'system', distributionAllowed: !capability.endsWith('-simulator')}));
}

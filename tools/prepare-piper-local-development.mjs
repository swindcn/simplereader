import {readFileSync, writeFileSync, mkdirSync, cpSync} from 'node:fs';
import {resolve, dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {prepareModels} from './piper/prepare-models.mjs';
import './piper/collect-notices.mjs';
import {execFileSync} from 'node:child_process';
import {prepareEnglish} from './piper/english-dictionary.mjs';
import {prepareReaderBundle} from './piper/reader-bundle.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const reader = process.argv[2] === '--reader';
if (!reader && process.argv[2] !== '--simulator-only') throw new Error('Expected --reader or --simulator-only');
const bundled = process.argv[3] === '--bundle-fp16';
const modelDirectory = resolve(process.argv[bundled ? 4 : 3] ?? join(root, 'prototypes/PiperLab/Resources/Voice'));
const voiceDirectory = join(root, '.piper-local/English-v1');
mkdirSync(voiceDirectory, {recursive: true});
prepareModels(voiceDirectory, modelDirectory, join(root,'.piper-local'));
const dictionary = prepareEnglish(voiceDirectory, join(root,'.piper-local/cmudict'), join(voiceDirectory,'tokens.txt'));

if (dictionary.sha256 !== '74f6db5357079a658f325adeead02055ebadb27d01f1332e82f8cdce627b29af') throw Error('Unexpected dictionary version');

if (reader) {
  execFileSync('uv', ['run','--python','3.12',join(root,'tools/piper/compact_models.py')], {stdio:'inherit'});
  console.log('Verified FP16 assets for PureVoice.xcodeproj:', prepareReaderBundle());
  process.exit(0);
}

// The sibling checkout retains original source paths but never changes the formal project graph.
const projectName = bundled ? 'PureVoice-PiperFP16.xcodeproj' : 'PureVoice-PiperLocal.xcodeproj';
const plist = bundled ? '.piper-local/FP16.plist' : '.piper-local/Info.plist';
const output = join(root, projectName);
cpSync(join(root, 'PureVoice.xcodeproj'), output, {recursive: true});
let pbx = readFileSync(join(output, 'project.pbxproj'), 'utf8');
if (!pbx.includes('/* sherpa-onnx in Frameworks */') || !pbx.includes('/* PiperEnglish in Resources */')) {
  throw Error('Reader project does not contain the expected voice dependencies');
}
if (!bundled) {
  // The FP32 comparison project loads its weights exclusively from the scheme.
  pbx = pbx.replace(/^.*B1210D00000000000000000[45].*\n/gm, '');
}
pbx = pbx.replaceAll('SDKROOT = iphoneos;', 'SDKROOT = iphonesimulator;\nSUPPORTED_PLATFORMS = iphonesimulator;\nCODE_SIGNING_ALLOWED = NO;');
pbx = pbx.replaceAll('PRODUCT_BUNDLE_IDENTIFIER = com.simplevoice.reader;', 'PRODUCT_BUNDLE_IDENTIFIER = com.simplevoice.reader.'+(bundled ? 'piperfp16' : 'piperlocal')+';');
pbx = pbx.replaceAll('INFOPLIST_FILE = PureVoice/Resources/Info.plist;', 'INFOPLIST_FILE = '+plist+';');
const flags = bundled ? ' PIPER_BUNDLED_SIMULATOR' : '';
pbx = pbx.replace('SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;', 'SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG PIPER_LOCAL_DEVELOPMENT'+flags+'";');
if (bundled) {
  prepareReaderBundle();
  pbx = pbx.replaceAll('LUCIDREAD_SERVICE_ENVIRONMENT = production;', 'LUCIDREAD_SERVICE_ENVIRONMENT = test; EXCLUDED_SOURCE_FILE_NAMES = PiperEnglish;');
}
writeFileSync(join(output, 'project.pbxproj'), pbx);
mkdirSync(join(root, '.piper-local'), {recursive: true});
cpSync(join(root, 'PureVoice/Resources/Info.plist'), join(root, plist));
execFileSync('/usr/bin/plutil', ['-insert', 'LucidReadPiperLocalDevelopment', '-bool', 'YES', join(root, plist)]);
if (bundled) execFileSync('/usr/bin/plutil', ['-insert', 'LucidReadPiperFP16', '-bool', 'YES', join(root, plist)]);
execFileSync('/usr/bin/plutil', ['-replace', 'CFBundleDisplayName', '-string', bundled ? 'LucidRead FP16' : 'LucidRead Piper Local', join(root, plist)]);

const schemePath = join(output, 'xcshareddata/xcschemes/PureVoice.xcscheme');
const xml = voiceDirectory.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;');
let scheme = readFileSync(schemePath, 'utf8').replaceAll('container:PureVoice.xcodeproj', `container:${projectName}`)
  .replaceAll('buildForArchiving = "YES"', 'buildForArchiving = "NO"');
const env = `<EnvironmentVariables><EnvironmentVariable key="LUCIDREAD_PIPER_LOCAL_VOICE_DIRECTORY" value="${xml}" isEnabled="YES"/></EnvironmentVariables>`;
if (!bundled) scheme = scheme.replace('</LaunchAction>', env + '\n</LaunchAction>');
writeFileSync(schemePath, scheme);
console.log(JSON.stringify({project: output, voiceDirectory: bundled ? 'PiperEnglish' : voiceDirectory, dictionary,
  resourcesBundled: bundled ? 3 : 0, capabilities: bundled ? 'piper-fp16-simulator' : 'piper-local-simulator', distributionAllowed: false}, null, 2));

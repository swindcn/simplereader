import test from 'node:test';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';

const path = fileURLToPath(new URL('../PureVoice/Resources/PrivacyInfo.xcprivacy', import.meta.url));
const manifest = JSON.parse(execFileSync('/usr/bin/plutil', ['-convert', 'json', '-o', '-', path], {encoding: 'utf8'}));
test('verified purchases and catalog permissions declare functional processing', () => {
  for (const type of ['NSPrivacyCollectedDataTypePurchaseHistory', 'NSPrivacyCollectedDataTypeProductInteraction']) {
    const item = manifest.NSPrivacyCollectedDataTypes.find(item => item.NSPrivacyCollectedDataType === type);
    assert.ok(item?.NSPrivacyCollectedDataTypePurposes.includes('NSPrivacyCollectedDataTypePurposeAppFunctionality'), type);
  }
});
test('catalog functional identity is not advertising tracking', () => {
  assert.equal(manifest.NSPrivacyTracking, false);
  const identity = manifest.NSPrivacyCollectedDataTypes.find(item => item.NSPrivacyCollectedDataType === 'NSPrivacyCollectedDataTypeDeviceID');
  assert.ok(identity.NSPrivacyCollectedDataTypePurposes.includes('NSPrivacyCollectedDataTypePurposeAppFunctionality'));
  assert.ok(manifest.NSPrivacyCollectedDataTypes.every(item => item.NSPrivacyCollectedDataTypeTracking === false));
});

import {mkdtempSync, mkdirSync, writeFileSync, rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import assert from 'node:assert/strict';
import test from 'node:test';
import {validateNoRetiredSpeechAssets, validateServiceEnvironment, validateSpeechCapabilities} from './validate-system-speech-app.mjs';

test('environment validation defaults to test and requires explicit production', () => {
  assert.equal(validateServiceEnvironment('test'), 'test');
  assert.equal(validateServiceEnvironment('production', 'production'), 'production');
  assert.throws(() => validateServiceEnvironment('production'), /environment_mismatch/);
  assert.throws(() => validateServiceEnvironment('test', 'production'), /environment_mismatch/);
  assert.throws(() => validateServiceEnvironment('production', 'prod'), /invalid_expected_environment/);
});

test('Piper frameworks require explicit marked simulator capability, never allow model/lexicon copies', () => {
  const root = mkdtempSync(join(tmpdir(), 'piper-capability-check-'));
  const options = {capability: 'piper-local-simulator', platform: 'iphonesimulator', localDevelopment: true};
  try {
    mkdirSync(join(root, 'SherpaOnnxC.framework'));
    assert.throws(() => validateSpeechCapabilities(root), /retired_speech_asset/);
    assert.throws(() => validateSpeechCapabilities(root, {...options, platform: 'iphoneos'}), /requires_marked/);
    assert.throws(() => validateSpeechCapabilities(root, {...options, localDevelopment: false}), /requires_marked/);
    assert.equal(validateSpeechCapabilities(root, options).capability, 'piper-local-simulator');
    writeFileSync(join(root, 'voice.onnx'), 'model');
    assert.throws(() => validateSpeechCapabilities(root, options), /retired_speech_asset/);
    rmSync(join(root, 'voice.onnx'));
    writeFileSync(join(root, 'en-US.ipa.tsv'), 'words');
    assert.throws(() => validateSpeechCapabilities(root, options), /retired_speech_asset/);
    rmSync(join(root, 'en-US.ipa.tsv'));
    writeFileSync(join(root, 'lexicon-en-us.txt'), 'words');
    assert.throws(() => validateSpeechCapabilities(root, options), /retired_speech_asset/);
    assert.throws(() => validateSpeechCapabilities(root, {capability: 'anything'}), /unsupported_speech_capability/);
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('FP16 requires an isolated marked simulator and exact resource set', () => {
  const root = mkdtempSync(join(tmpdir(), 'fp16-check-'));
  const options = {capability: 'piper-fp16-simulator', platform: 'iphonesimulator', localDevelopment: true, fp16: true};
  try {
    assert.throws(() => validateSpeechCapabilities(root, {...options, platform:'iphoneos'}), /requires_marked/);
    assert.throws(() => validateSpeechCapabilities(root, {...options, fp16:false}), /marker_mismatch/);
    assert.throws(() => validateSpeechCapabilities(root, options), /missing_piper_bundle/);
    mkdirSync(join(root, 'PiperEnglish'));
    writeFileSync(join(root, 'PiperEnglish', 'en_US-john-medium.onnx'), 'unverified');
    assert.throws(() => validateSpeechCapabilities(root, options), /incomplete_or_extra/);
    assert.throws(() => validateSpeechCapabilities(root), /retired_speech_asset/);
  } finally { rmSync(root, {recursive:true, force:true}); }
});

test('device Piper requires the reader identity, no simulator markers and a verified bundle', () => {
  const root = mkdtempSync(join(tmpdir(), 'piper-device-'));
  const options = {capability: 'piper-fp16', platform:'iphoneos', bundleId:'com.simplevoice.reader'};
  try {
    for (const override of [{platform:'iphonesimulator'}, {bundleId:'com.simplevoice.reader.piperfp16'}, {localDevelopment:true}, {fp16:true}]) {
      assert.throws(() => validateSpeechCapabilities(root, {...options,...override}), /invalid_piper_device/);
    }
    assert.throws(() => validateSpeechCapabilities(root, options), /missing_piper_bundle/);
    mkdirSync(join(root,'PiperEnglish'));
    writeFileSync(join(root,'PiperEnglish','test.onnx'), 'unverified');
    assert.throws(() => validateSpeechCapabilities(root, options), /incomplete_or_extra/);
  } finally { rmSync(root, {recursive:true, force:true}); }
});

test('allows normal app resources and rejects retired models/frameworks', () => {
  const root = mkdtempSync(join(tmpdir(), 'system-speech-check-'));
  try {
    writeFileSync(join(root, 'book.epub'), 'book');
    assert.equal(validateNoRetiredSpeechAssets(root).bytes, 4);
    writeFileSync(join(root, 'model.onnx'), 'model');
    assert.throws(() => validateNoRetiredSpeechAssets(root), /retired_speech_asset/);
    rmSync(join(root, 'model.onnx'));
    mkdirSync(join(root, 'SherpaOnnxC.framework'));
    assert.throws(() => validateNoRetiredSpeechAssets(root), /retired_speech_asset/);
  } finally { rmSync(root, {recursive: true, force: true}); }
});

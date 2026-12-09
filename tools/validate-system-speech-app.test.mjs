import {mkdtempSync, mkdirSync, writeFileSync, rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import assert from 'node:assert/strict';
import test from 'node:test';
import {validateNoRetiredSpeechAssets, validateServiceEnvironment} from './validate-system-speech-app.mjs';

test('environment validation defaults to test and requires explicit production', () => {
  assert.equal(validateServiceEnvironment('test'), 'test');
  assert.equal(validateServiceEnvironment('production', 'production'), 'production');
  assert.throws(() => validateServiceEnvironment('production'), /environment_mismatch/);
  assert.throws(() => validateServiceEnvironment('test', 'production'), /environment_mismatch/);
  assert.throws(() => validateServiceEnvironment('production', 'prod'), /invalid_expected_environment/);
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

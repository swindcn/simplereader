import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { TEST_REF, validateTarget, selectKeys } from './provision-test-admin.mjs';

const ref = validateTarget(process.argv[2]);
const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const catalog = JSON.parse(await readFile(join(root, 'Packages/OfflineVoiceKit/Sources/OfflineVoiceKit/Resources/voices.json')));
const { serviceKey } = selectKeys(JSON.parse(execFileSync('supabase', ['projects', 'api-keys', '--project-ref', ref,
  '--reveal', '--output-format', 'json'], {encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe']})));
const base = `https://${ref}.supabase.co/storage/v1`;
const headers = {apikey: serviceKey, authorization: `Bearer ${serviceKey}`};
const bucket = 'voice-assets';
let response = await fetch(`${base}/bucket/${bucket}`, {headers, signal: AbortSignal.timeout(20000)});
const lookup = await response.clone().json().catch(() => ({}));
if (response.status === 404 || (response.status === 400 && lookup.message === 'Bucket not found')) {
  response = await fetch(`${base}/bucket`, {method: 'POST', headers: {...headers, 'content-type': 'application/json'},
    body: JSON.stringify({id: bucket, name: bucket, public: true, file_size_limit: 1048576,
      allowed_mime_types: ['application/octet-stream', 'text/plain']}), signal: AbortSignal.timeout(20000)});
  if (!response.ok) throw Error(`test_bucket_creation_failed_${response.status}`);
} else {
  if (!response.ok) throw Error(`test_bucket_lookup_failed_${response.status}`);
  if ((await response.json()).public !== true) throw Error('existing_private_bucket_will_not_be_made_public');
}
for (const voice of catalog.voices.filter(v => !v.bundled)) {
  if (!/^[a-z_]+$/.test(voice.id) || catalog.version !== 'kokoro-en-v0_19') throw Error('unexpected_voice_catalog');
  const bytes = await readFile(join(root, 'output/voice-resources', catalog.version, `${voice.id}.bin`));
  if (bytes.length !== voice.bytes || createHash('sha256').update(bytes).digest('hex') !== voice.sha256) throw Error('voice_checksum_mismatch');
  const path = `${bucket}/${catalog.version}/${voice.id}.bin`;
  const previous = await fetch(`${base}/object/${path}`, {headers, signal: AbortSignal.timeout(20000)});
  if (previous.ok) {
    const old = Buffer.from(await previous.arrayBuffer());
    if (old.length !== bytes.length || createHash('sha256').update(old).digest('hex') !== voice.sha256) throw Error('existing_asset_will_not_be_overwritten');
    continue;
  }
  if (![400, 404].includes(previous.status)) throw Error(`test_asset_lookup_failed_${previous.status}`);
  const upload = await fetch(`${base}/object/${path}`, {method: 'POST', headers: {...headers,
    'content-type': 'application/octet-stream', 'cache-control': 'max-age=31536000', 'x-upsert': 'false'},
    body: bytes, signal: AbortSignal.timeout(30000)});
  if (!upload.ok) throw Error(`test_voice_upload_failed_${upload.status}`);
}
console.log(JSON.stringify({projectRef: TEST_REF, bucket, downloadableVoices: 7,
  publicBaseURL: `${base}/object/public/${bucket}`, credentialsExposed: false}));

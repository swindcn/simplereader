import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { TEST_REF, validateTarget } from './provision-test-admin.mjs';

const ref = validateTarget(process.argv[2]);
const directory = join(homedir(), '.config/lucidread');
const credentials = JSON.parse(await readFile(join(directory, `test-admin-${ref}.json`)));
const config = JSON.parse(await readFile(join(directory, `admin-public-config-${ref}.json`)));
const request = (url, options = {}) => fetch(url, {...options, signal: AbortSignal.timeout(20000)});
const login = await request(config.supabaseUrl + '/auth/v1/token?grant_type=password', {method: 'POST',
  headers: {apikey: config.publishableKey, 'content-type': 'application/json'},
  body: JSON.stringify({email: credentials.email, password: credentials.password})});
assert.equal(login.status, 200);
const session = await login.json();
try {
  const summaryURL = config.analyticsUrl + '/admin/summary?app_version=0.0.0';
  const headers = {authorization: `Bearer ${session.access_token}`};
  const beforeResponse = await request(summaryURL, {headers}); assert.equal(beforeResponse.status, 200);
  const before = await beforeResponse.json();
  const identity = randomUUID(), token = randomBytes(32).toString('hex');
  const stamp = new Date(Date.now() - 5000).toISOString();
  const event = payload => ({event_id: randomUUID(), analytics_id: identity, occurred_at: stamp,
    app_version: '0.0.0', schema_version: 1, os_version: {major: 26, minor: 5, patch: 0}, payload});
  const events = [event({name: 'voice_selected', voice_id: 'af_nicole'}),
    event({name: 'listening_duration', app_state: 'foreground', duration_seconds: 1}),
    event({name: 'voice_usage_duration', voice_id: 'af_nicole', app_state: 'foreground', duration_seconds: 1})];
  const ingest = () => request(config.analyticsUrl + '/events', {method: 'POST',
    headers: {'content-type': 'application/json', 'x-analytics-id': identity, 'x-analytics-token': token},
    body: JSON.stringify({events})});
  const first = await ingest(); assert.equal(first.status, 200);
  assert.ok((await first.json()).results.every(r => r.status === 'accepted'));
  const repeated = await ingest(); assert.equal(repeated.status, 200);
  assert.ok((await repeated.json()).results.every(r => r.status === 'duplicate'));
  const afterResponse = await request(summaryURL, {headers}); assert.equal(afterResponse.status, 200);
  const after = await afterResponse.json();
  const row = data => data.voices.find(v => v.voice_id === 'af_nicole') ?? {selections: 0, listening_seconds: 0};
  assert.equal(row(after).selections - row(before).selections, 1);
  assert.equal(row(after).listening_seconds - row(before).listening_seconds, 1);
  assert.equal(after.overview.listening_seconds - before.overview.listening_seconds, 1);
  console.log(JSON.stringify({projectRef: TEST_REF, syntheticAppVersion: '0.0.0', accepted: 3, duplicates: 3,
    selectionIncrement: 1, voiceSecondsIncrement: 1, totalSecondsIncrement: 1, adminSummaryStatus: 200}));
} finally {
  await request(config.supabaseUrl + '/auth/v1/logout?scope=local', {method: 'POST',
    headers: {apikey: config.publishableKey, authorization: `Bearer ${session.access_token}`}});
}

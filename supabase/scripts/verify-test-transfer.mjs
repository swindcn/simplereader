import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { validateTarget } from './provision-test-admin.mjs';

const ref = validateTarget(process.argv[2]);
const base = `https://${ref}.supabase.co/functions/v1/transfer`;
const deviceId = randomUUID(), deviceSecret = randomBytes(32).toString('hex');
const headers = {'content-type': 'application/json', 'x-transfer-device-id': deviceId,
  'x-transfer-device-secret': deviceSecret};
async function request(path, body) {
  const response = await fetch(base + path, {method: body === undefined ? 'GET' : 'POST',
    headers, body: body === undefined ? undefined : JSON.stringify(body), signal: AbortSignal.timeout(20000)});
  assert.equal(response.status, 200, `test_transfer_${path}_${response.status}`);
  return response.json();
}
await request('/device/register', {deviceId, deviceSecret});
const {code} = await request('/pairing-code', {});
assert.match(code, /^\d{8}$/);
assert.equal((await request('/pairing-code', {code})).code, code);
await request('/web/resolve-code', {code});
await request('/inbox');
assert.equal((await request('/entitlement')).entitlement, null);
console.log(JSON.stringify({projectRef: ref, registered: true, stableCode: true,
  verified: true, inbox: true, entitlement: true, credentialsExposed: false}));

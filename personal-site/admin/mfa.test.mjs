import assert from 'node:assert/strict';
import {AdminSession, totpQRImageURL, validateConfig} from './api.js';

const config = {
  supabaseUrl: 'https://nzksxspznpkquybprqms.supabase.co',
  analyticsUrl: 'https://nzksxspznpkquybprqms.supabase.co/functions/v1/analytics',
  publishableKey: 'sb_publishable_fixture', environment: 'production', requireMFA: true,
};
assert.throws(() => validateConfig({...config, supabaseUrl: 'https://txjgilxfwoxwplwrtgvj.supabase.co'}));
assert.match(totpQRImageURL('<svg xmlns="http://www.w3.org/2000/svg"></svg>'), /^data:image\/svg\+xml/);
const actualShapeFixture = '<?xml version="1.0" encoding="UTF-8"?>\n' +
  '<svg xmlns="http://www.w3.org/2000/svg">' + '<path d="M0 0h1v1z"/>'.repeat(15000) + '</svg>';
assert.ok(actualShapeFixture.length > 200000);
assert.match(totpQRImageURL(actualShapeFixture), /^data:image\/svg\+xml/);
assert.throws(() => totpQRImageURL('https://untrusted.example/qr'));
assert.throws(() => totpQRImageURL('<?xml version="1.0"?><html></html>'));
assert.throws(() => totpQRImageURL('<svg>' + 'x'.repeat(1048576) + '</svg>'));

const calls = [];
const token = (mfa = false) => ({access_token: mfa ? 'aal2' : 'aal1', refresh_token: 'refresh', expires_in: 3600,
  user: {id: 'admin', factors: mfa ? [{id: 'factor', factor_type: 'totp', status: 'verified'}] : []}});
const session = new AdminSession(config, async (url, options) => {
  calls.push({url, options});
  if (url.includes('grant_type=password')) return Response.json(token());
  if (url.endsWith('/factors')) return Response.json({id: 'factor', type: 'totp', totp: {qr_code: '<svg xmlns="http://www.w3.org/2000/svg"></svg>'}});
  if (url.endsWith('/challenge')) return Response.json({id: 'challenge'});
  if (url.endsWith('/verify')) return Response.json(token(true));
  return Response.json({overview: {active_devices: 0}});
});
await session.signIn('fixture@example.test', 'fixture');
assert.equal(session.needsEnrollment, true);
await assert.rejects(() => session.summary({from: '2026-12-01', to: '2026-12-09'}), /mfa_required/);
const enrollment = await session.enrollMFA();
assert.match(enrollment.qrImageURL, /^data:image\/svg\+xml/);
await assert.rejects(() => session.verifyMFA('bad'), /invalid_mfa/);
await session.verifyMFA('123456');
assert.equal(session.needsEnrollment, false);
assert.equal(session.needsMFA, false);
await session.summary({from: '2026-12-01', to: '2026-12-09'});
assert.equal(calls.find(x => x.url.endsWith('/verify')).options.headers.authorization, 'Bearer aal1');
assert.ok(calls.some(x => x.options.headers?.authorization === 'Bearer aal2'));
await session.signOut();
assert.equal(session.user, null);

let releaseEnrollment;
const late = new AdminSession(config, async (url) => {
  if (url.includes('grant_type=password')) return Response.json(token());
  if (url.endsWith('/factors')) return new Promise(resolve => {
    releaseEnrollment = () => resolve(Response.json({id: 'late', type: 'totp', totp: {qr_code: '<svg></svg>'}}));
  });
  return new Response(null, {status: 204});
});
await late.signIn('fixture@example.test', 'fixture');
const pending = late.enrollMFA();
await new Promise(resolve => setImmediate(resolve));
await late.signOut();
releaseEnrollment();
await assert.rejects(() => pending, /session_expired/);
assert.equal(late.user, null);
console.log('Production MFA enrollment, gating, verification and stale-session checks passed');

const expiredCalls = [];
const expired = new AdminSession(config, async url => {
  expiredCalls.push(url);
  if (url.includes('grant_type=password')) return Response.json({...token(true), access_token: 'expired', expires_in: 0});
  if (url.includes('grant_type=refresh_token')) return Response.json({...token(), access_token: 'refreshed'});
  if (url.endsWith('/challenge')) return Response.json({id: 'challenge'});
  if (url.endsWith('/verify')) return Response.json(token(true));
  return new Response(null, {status: 204});
});
await expired.signIn('fixture@example.test', 'fixture');
await expired.verifyMFA('123456');
assert.ok(expiredCalls.some(url => url.includes('grant_type=refresh_token')));
assert.equal(expired.needsMFA, false);
await expired.signOut();

import {execFileSync} from 'node:child_process';
import {readFileSync, writeFileSync, chmodSync} from 'node:fs';
import {homedir} from 'node:os';
import {join} from 'node:path';
import {selectKeys} from './provision-test-admin.mjs';
import {validateProductionTarget} from './provision-production-admin.mjs';

const ref = validateProductionTarget(process.argv[2]);
const path = join(homedir(), '.config', 'lucidread', `production-admin-${ref}.json`);
const credentials = JSON.parse(readFileSync(path, 'utf8'));
if (credentials.projectRef !== ref || credentials.email !== 'admin@wildgrassx.com') throw new Error('production_identity_mismatch');
const {serviceKey, publicKey} = selectKeys(JSON.parse(execFileSync('supabase', ['projects', 'api-keys',
  '--project-ref', ref, '--reveal', '--output-format', 'json'], {encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe']})));
const root = `https://${ref}.supabase.co`;
function request(route, headers = {}, body) {
  const input = [`url = ${JSON.stringify(root + route)}`,
    `request = ${JSON.stringify(body === undefined ? 'GET' : 'POST')}`,
    'header = "Content-Type: application/json"',
    ...Object.entries(headers).map(([key,value]) => `header = ${JSON.stringify(`${key}: ${value}`)}`),
    ...(body === undefined ? [] : [`data = ${JSON.stringify(JSON.stringify(body))}`]),
    'write-out = "\\n%{http_code}"'].join('\n');
  let raw;
  try { raw = execFileSync('curl', ['-sS', '--max-time', '25', '--config', '-'],
    {input, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe']}); }
  catch { throw new Error('production_verification_network_failed'); }
  const split = raw.lastIndexOf('\n');
  return {status: Number(raw.slice(split + 1)), data: raw.slice(0,split) ? JSON.parse(raw.slice(0,split)) : null};
}
const settings = request('/auth/v1/settings', {apikey: publicKey});
if (settings.status !== 200 || settings.data.disable_signup !== true) throw new Error('public_signup_not_disabled');
const anonymous = request('/functions/v1/analytics/admin/summary');
if (anonymous.status !== 401) throw new Error('anonymous_admin_access_not_denied');
const session = request('/auth/v1/token?grant_type=password', {apikey: publicKey},
  {email: credentials.email, password: credentials.password});
if (session.status !== 200 || session.data.user?.id !== credentials.userId) throw new Error('production_login_verification_failed');
try {
  const result = request('/functions/v1/analytics/admin/summary', {authorization: `Bearer ${session.data.access_token}`});
  if (result.status !== 403 || result.data?.error?.code !== 'mfa_required') {
    throw new Error('password_only_access_not_denied_by_mfa');
  }
  const directRPC = request('/rest/v1/rpc/analytics_summary', {apikey: publicKey,
    authorization: `Bearer ${session.data.access_token}`}, {p_from: '2026-12-09', p_to: '2026-12-09'});
  if (![401,403,404].includes(directRPC.status)) throw new Error('authenticated_role_can_bypass_admin_api');
  const admin = request(`/auth/v1/admin/users/${encodeURIComponent(credentials.userId)}`,
    {apikey: serviceKey, authorization: `Bearer ${serviceKey}`});
  if (admin.status !== 200 || admin.data.id !== credentials.userId) throw new Error('production_user_lookup_failed');
  const mfaVerified = Boolean(admin.data.factors?.some(f => f.factor_type === 'totp' && f.status === 'verified'));
  credentials.mfaVerified = mfaVerified;
  credentials.status = mfaVerified ? 'mfa_verified' : 'awaiting_user_mfa';
  credentials.securityVerifiedAt = new Date().toISOString();
  writeFileSync(path, JSON.stringify(credentials,null,2), {mode: 0o600});
  chmodSync(path, 0o600);
  console.log(JSON.stringify({projectRef: ref, publicSignupDisabled: true, anonymousDenied: true,
    passwordOnlyDenied: true, directRPCDenied: true, mfaVerified}));
} finally {
  request('/auth/v1/logout?scope=local', {apikey: publicKey, authorization: `Bearer ${session.data.access_token}`}, {});
}

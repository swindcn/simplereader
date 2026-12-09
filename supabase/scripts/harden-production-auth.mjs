import {execFileSync} from 'node:child_process';
import {validateProductionTarget} from './provision-production-admin.mjs';

const ref = validateProductionTarget(process.argv[2]);
let token = process.env.SUPABASE_ACCESS_TOKEN;
if (!token) {
  try { token = execFileSync('security', ['find-generic-password', '-s', 'Supabase CLI', '-w'],
    {encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe']}).trim(); }
  catch { throw new Error('supabase_management_authentication_required'); }
}
const desired = {disable_signup: true, jwt_exp: 300,
  mfa_totp_enroll_enabled: true, mfa_totp_verify_enabled: true};
function request(method, body) {
  const config = [`url = "https://api.supabase.com/v1/projects/${ref}/config/auth"`,
    `request = ${JSON.stringify(method)}`, `header = ${JSON.stringify(`Authorization: Bearer ${token}`)}`,
    'header = "Content-Type: application/json"',
    ...(body ? [`data = ${JSON.stringify(JSON.stringify(body))}`] : []),
    'write-out = "\\n%{http_code}"'].join('\n');
  let raw;
  try { raw = execFileSync('curl', ['-sS', '--max-time', '30', '--config', '-'],
    {input: config, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe']}); }
  catch { throw new Error('production_auth_config_network_failed'); }
  const split = raw.lastIndexOf('\n'), status = Number(raw.slice(split + 1));
  if (status < 200 || status >= 300) throw new Error(`production_auth_config_failed_${status}`);
  return JSON.parse(raw.slice(0, split));
}
const before = request('GET');
if (typeof before.disable_signup !== 'boolean' || typeof before.jwt_exp !== 'number') {
  throw new Error('unexpected_production_auth_config');
}
request('PATCH', desired);
const after = request('GET');
if (Object.entries(desired).some(([key, value]) => after[key] !== value)) {
  throw new Error('production_auth_config_verification_failed');
}
console.log(JSON.stringify({projectRef: ref, verified: desired}));

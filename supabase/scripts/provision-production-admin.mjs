import {execFileSync} from 'node:child_process';
import {chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {homedir} from 'node:os';
import {join, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {generatePassword, selectKeys} from './provision-test-admin.mjs';

export const PRODUCTION_REF = 'nzksxspznpkquybprqms';
export function validateProductionTarget(ref) {
  if (ref !== PRODUCTION_REF) throw new Error('explicit_production_project_required');
  return ref;
}

async function main() {
  const ref = validateProductionTarget(process.argv[2]);
  const email = 'admin@wildgrassx.com';
  let keys;
  try {
    keys = selectKeys(JSON.parse(execFileSync('supabase', ['projects', 'api-keys', '--project-ref', ref,
      '--reveal', '--output-format', 'json'], {encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe']})));
  } catch { throw new Error('production_key_lookup_failed'); }
  const root = `https://${ref}.supabase.co`;
  const directory = join(homedir(), '.config', 'lucidread');
  mkdirSync(directory, {recursive: true, mode: 0o700});
  chmodSync(directory, 0o700);
  const credentialsPath = join(directory, `production-admin-${ref}.json`);
  let credentials = existsSync(credentialsPath) ? JSON.parse(readFileSync(credentialsPath, 'utf8')) : null;
  if (credentials && (credentials.projectRef !== ref || credentials.email !== email)) {
    throw new Error('existing_production_credentials_mismatch');
  }
  function request(path, body, token = keys.serviceKey) {
    const config = [
      `url = ${JSON.stringify(`${root}/auth/v1/${path}`)}`,
      `request = ${JSON.stringify(body === undefined ? 'GET' : 'POST')}`,
      `header = ${JSON.stringify(`apikey: ${keys.serviceKey}`)}`,
      `header = ${JSON.stringify(`Authorization: Bearer ${token}`)}`,
      'header = "Content-Type: application/json"',
      ...(body === undefined ? [] : [`data = ${JSON.stringify(JSON.stringify(body))}`]),
      'write-out = "\\n%{http_code}"',
    ].join('\n');
    let raw;
    try { raw = execFileSync('curl', ['-sS', '--max-time', '25', '--config', '-'],
      {input: config, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe']}); }
    catch { throw new Error('production_auth_network_failed'); }
    const split = raw.lastIndexOf('\n'), status = Number(raw.slice(split + 1));
    if (status < 200 || status >= 300) throw new Error(`production_auth_request_failed_${status}`);
    return status === 204 ? null : JSON.parse(raw.slice(0, split));
  }
  let existing;
  for (let page = 1; page <= 10; page++) {
    const users = request(`admin/users?page=${page}&per_page=1000`).users ?? [];
    existing = users.find(user => user.email?.toLowerCase() === email);
    if (existing || users.length < 1000) break;
    if (page === 10) throw new Error('admin_user_lookup_limit');
  }
  if (existing && (!credentials?.password || credentials.userId !== existing.id)) {
    throw new Error('existing_admin_without_managed_credentials_no_reset_performed');
  }
  if (!existing) {
    if (credentials?.userId) throw new Error('previous_admin_missing_explicit_recovery_required');
    if (!credentials) {
      credentials = {projectRef: ref, email, password: generatePassword(), createdAt: new Date().toISOString(), status: 'pending'};
      writeFileSync(credentialsPath, JSON.stringify(credentials, null, 2), {mode: 0o600, flag: 'wx'});
    }
    const user = request('admin/users', {email, password: credentials.password, email_confirm: true,
      user_metadata: {display_name: 'LucidRead production admin'}});
    credentials = {...credentials, userId: user.id, status: 'created'};
    writeFileSync(credentialsPath, JSON.stringify(credentials, null, 2), {mode: 0o600});
  }
  chmodSync(credentialsPath, 0o600);
  const session = request('token?grant_type=password', {email, password: credentials.password});
  if (session.user?.id !== credentials.userId) throw new Error('production_login_identity_mismatch');
  request('logout?scope=local', {}, session.access_token);
  credentials.passwordVerifiedAt = new Date().toISOString();
  credentials.mfaVerified = Boolean(session.user?.factors?.some(f => f.factor_type === 'totp' && f.status === 'verified'));
  credentials.status = credentials.mfaVerified ? 'mfa_verified' : 'awaiting_user_mfa';
  writeFileSync(credentialsPath, JSON.stringify(credentials, null, 2), {mode: 0o600});
  const secretsPath = join(directory, `analytics-secrets-${ref}.env`);
  const secrets = new Map(readFileSync(secretsPath, 'utf8').trim().split('\n').map(line => {
    const index = line.indexOf('='); return [line.slice(0, index), line.slice(index + 1)];
  }));
  if (secrets.get('ANALYTICS_ADMIN_USER_ID') && secrets.get('ANALYTICS_ADMIN_USER_ID') !== credentials.userId) {
    throw new Error('different_production_admin_already_configured');
  }
  if ((secrets.get('ANALYTICS_RATE_SALT')?.length ?? 0) < 32 ||
      (secrets.get('ANALYTICS_MAINTENANCE_SECRET')?.length ?? 0) < 32) throw new Error('production_secrets_missing');
  secrets.set('ANALYTICS_ADMIN_USER_ID', credentials.userId);
  secrets.set('ANALYTICS_REQUIRE_MFA', 'true');
  secrets.set('ANALYTICS_ALLOWED_ORIGINS', 'https://www.wildgrassx.com');
  writeFileSync(secretsPath, [...secrets].map(([key,value]) => `${key}=${value}`).join('\n') + '\n', {mode: 0o600});
  chmodSync(secretsPath, 0o600);
  try { execFileSync('supabase', ['secrets', 'set', '--project-ref', ref, '--env-file', secretsPath],
    {stdio: ['ignore', 'pipe', 'pipe']}); }
  catch { throw new Error('production_admin_secret_configuration_failed_credentials_preserved'); }
  const config = {supabaseUrl: root, publishableKey: keys.publicKey, analyticsUrl: `${root}/functions/v1/analytics`,
    environment: 'production', requireMFA: true};
  const publicConfigPath = join(directory, `production-admin-public-config-${ref}.mjs`);
  writeFileSync(publicConfigPath, '// Public connection settings only; authorization stays server-side.\n' +
    `export const config = Object.freeze(${JSON.stringify(config)});\n`, {mode: 0o600});
  console.log(JSON.stringify({projectRef: ref, email, userId: credentials.userId, credentialsPath, publicConfigPath,
    passwordVerified: true, mfaVerified: credentials.mfaVerified, serverRequiresMFA: true}));
}
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch(error => {console.error(error.message); process.exitCode = 1;});
}

import {execFileSync} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {homedir} from 'node:os';
import {join} from 'node:path';

const projectRef = 'nzksxspznpkquybprqms';
if (process.argv[2] !== projectRef) throw new Error('explicit_production_project_required');
const directory = join(homedir(), '.config', 'lucidread');
mkdirSync(directory, {recursive: true, mode: 0o700});
chmodSync(directory, 0o700);
const path = join(directory, `analytics-secrets-${projectRef}.env`);
if (!existsSync(path)) {
  writeFileSync(path, [
    `ANALYTICS_RATE_SALT=${randomBytes(32).toString('hex')}`,
    `ANALYTICS_MAINTENANCE_SECRET=${randomBytes(32).toString('hex')}`,
    'ANALYTICS_REQUIRE_MFA=true',
    'ANALYTICS_ALLOWED_ORIGINS=https://www.wildgrassx.com',
  ].join('\n') + '\n', {mode: 0o600, flag: 'wx'});
}
chmodSync(path, 0o600);
const values = Object.fromEntries(readFileSync(path, 'utf8').trim().split('\n').map(line => {
  const index = line.indexOf('=');
  return [line.slice(0, index), line.slice(index + 1)];
}));
if ((values.ANALYTICS_RATE_SALT?.length ?? 0) < 32 || (values.ANALYTICS_MAINTENANCE_SECRET?.length ?? 0) < 32 ||
    values.ANALYTICS_REQUIRE_MFA !== 'true' || values.ANALYTICS_ALLOWED_ORIGINS !== 'https://www.wildgrassx.com') {
  throw new Error('production_analytics_secrets_invalid');
}
try {
  execFileSync('supabase', ['secrets', 'set', '--project-ref', projectRef, '--env-file', path],
    {stdio: ['ignore', 'pipe', 'pipe']});
} catch { throw new Error('production_analytics_secrets_configuration_failed'); }
console.log(JSON.stringify({projectRef, secretsConfigured: true, adminAccess: 'disabled_until_separately_provisioned'}));

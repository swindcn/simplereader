import { execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { mkdirSync, existsSync, readFileSync, writeFileSync, chmodSync } from 'node:fs';
import { homedir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

export const TEST_REF='txjgilxfwoxwplwrtgvj';
const EMAIL='admin@lucidread.test';
export function validateTarget(ref) {
  if(ref!==TEST_REF)throw new Error('This helper is restricted to the confirmed LucidRead test project');
  return ref;
}
export function selectKeys(response) {
  const keys=Array.isArray(response)?response:response.api_keys??response.keys;
  if(!Array.isArray(keys))throw new Error('api_key_response_unrecognized');
  const value=item=>item?.api_key??item?.key;
  const serviceKey=value(keys.find(item=>item.name==='service_role'));
  const publicKey=value(keys.find(item=>item.type==='publishable'))??value(keys.find(item=>item.name==='anon'));
  if(typeof serviceKey!=='string' || typeof publicKey!=='string')throw new Error('required_test_project_keys_unavailable');
  return {serviceKey,publicKey};
}
export function generatePassword() { return `Lr!${randomBytes(24).toString('base64url')}9aZ`; }

async function main() {
  const ref=validateTarget(process.argv[2]);
  let keyResponse;
  try {
    keyResponse=JSON.parse(execFileSync('supabase',['projects','api-keys','--project-ref',ref,'--reveal','--output-format','json'],{encoding:'utf8',stdio:['ignore','pipe','pipe']}));
  } catch { throw new Error('test_project_key_lookup_failed'); }
  const {serviceKey,publicKey}=selectKeys(keyResponse);
  const baseURL=`https://${ref}.supabase.co`;
  const directory=join(homedir(),'.config','lucidread');
  mkdirSync(directory,{recursive:true,mode:0o700});chmodSync(directory,0o700);
  const credentialsPath=join(directory,`test-admin-${ref}.json`);
  let credentials=existsSync(credentialsPath)?JSON.parse(readFileSync(credentialsPath,'utf8')):null;
  if(credentials && (credentials.projectRef!==ref || credentials.email!==EMAIL))throw new Error('existing_credentials_do_not_match_test_target');
  async function request(path,body,token=serviceKey) {
    const response=await fetch(`${baseURL}/auth/v1/${path}`,{method:body===undefined?'GET':'POST',
      headers:{apikey:serviceKey,authorization:`Bearer ${token}`,'content-type':'application/json'},
      body:body===undefined?undefined:JSON.stringify(body),signal:AbortSignal.timeout(20_000)});
    if(!response.ok)throw new Error(`test_auth_request_failed_${response.status}`);
    return response.status===204?null:response.json();
  }
  const users=await request('admin/users?page=1&per_page=1000');
  const existing=(users.users??[]).find(user=>user.email===EMAIL);
  if(existing && (!credentials?.password || credentials.userId!==existing.id))throw new Error('test_admin_already_exists_without_managed_credentials_no_password_reset_performed');
  if(!existing) {
    if(credentials?.userId)throw new Error('previous_test_admin_was_deleted_explicit_recreation_required');
    if(!credentials) {
      credentials={projectRef:ref,email:EMAIL,password:generatePassword(),displayName:'admin',createdAt:new Date().toISOString(),status:'pending'};
      writeFileSync(credentialsPath,JSON.stringify(credentials,null,2),{mode:0o600,flag:'wx'});
    }
    const user=await request('admin/users',{email:EMAIL,password:credentials.password,email_confirm:true,user_metadata:{display_name:'admin'}});
    credentials={...credentials,userId:user.id,status:'created'};
    writeFileSync(credentialsPath,JSON.stringify(credentials,null,2),{mode:0o600});chmodSync(credentialsPath,0o600);
  }
  // Verify the actual password without exposing either password or session tokens.
  const signedIn=await request('token?grant_type=password',{email:EMAIL,password:credentials.password});
  if(signedIn.user?.id!==credentials.userId)throw new Error('test_admin_login_identity_mismatch');
  await request('logout?scope=local',{},signedIn.access_token);
  credentials.verifiedAt=new Date().toISOString();credentials.status='verified';
  writeFileSync(credentialsPath,JSON.stringify(credentials,null,2),{mode:0o600});chmodSync(credentialsPath,0o600);
  const secretsPath=join(directory,`analytics-secrets-${ref}.env`);
  if(!existsSync(secretsPath)) {
    writeFileSync(secretsPath,[`ANALYTICS_ADMIN_USER_ID=${credentials.userId}`,`ANALYTICS_RATE_SALT=${randomBytes(32).toString('hex')}`,
      `ANALYTICS_MAINTENANCE_SECRET=${randomBytes(32).toString('hex')}`,'ANALYTICS_REQUIRE_MFA=false',
      'ANALYTICS_ALLOWED_ORIGINS=http://127.0.0.1:4173,http://localhost:4173,http://127.0.0.1:4174,http://localhost:4174'].join('\n')+'\n',{mode:0o600,flag:'wx'});
  }
  const configuredID=readFileSync(secretsPath,'utf8').split('\n').find(line=>line.startsWith('ANALYTICS_ADMIN_USER_ID='))?.split('=')[1];
  if(configuredID!==credentials.userId)throw new Error('existing_test_secrets_reference_a_different_administrator');
  try { execFileSync('supabase',['secrets','set','--project-ref',ref,'--env-file',secretsPath],{stdio:['ignore','pipe','pipe']}); }
  catch { throw new Error('test_function_secret_configuration_failed_credentials_preserved'); }
  const publicConfigPath=join(directory,`admin-public-config-${ref}.json`);
  writeFileSync(publicConfigPath,JSON.stringify({supabaseUrl:baseURL,publishableKey:publicKey,analyticsUrl:`${baseURL}/functions/v1/analytics`},null,2),{mode:0o600});
  console.log(JSON.stringify({projectRef:ref,email:EMAIL,userId:credentials.userId,credentialsPath,publicConfigPath,loginVerified:true,secretsConfigured:true}));
}
if(process.argv[1] && resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  main().catch(error=>{console.error(error.message);process.exitCode=1;});
}

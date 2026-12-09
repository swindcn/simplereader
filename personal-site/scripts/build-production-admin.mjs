import {cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {validateConfig} from '../admin/api.js';
import {config} from '../admin/production-deployment-config.js';

if (!validateConfig(config).ready || config.environment !== 'production' || config.requireMFA !== true) {
  throw new Error('production_admin_configuration_required');
}
const source = new URL('../admin/', import.meta.url);
const destination = new URL('../admin-production/', import.meta.url);
mkdirSync(destination, {recursive: true});
for (const name of ['api.js', 'app.js', 'model.js', 'admin.css', 'brand.png', 'refresh.svg']) {
  cpSync(new URL(name, source), new URL(name, destination));
}
const html = readFileSync(new URL('index.html', source), 'utf8')
  .replaceAll('/admin/', '/admin-production/')
  .replaceAll('测试运营工作台', '正式运营工作台')
  .replaceAll('测试环境', '正式环境')
  .replaceAll('TEST ANALYTICS', 'PRODUCTION ANALYTICS');
writeFileSync(new URL('index.html', destination), html);
writeFileSync(new URL('runtime-config.js', destination),
  '// Generated public production configuration. No private credentials.\n' +
  `export const config = Object.freeze(${JSON.stringify(config)});\n`);
console.log('Built isolated production admin page with mandatory MFA');

import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {buildTestTransferPage} from './scripts/build-test-transfer-page.mjs';

const source = await readFile(new URL('./transfer.html', import.meta.url), 'utf8');
const generated = await readFile(new URL('./transfer-test.html', import.meta.url), 'utf8');
assert.equal(generated, buildTestTransferPage(source));
assert.ok(generated.includes('data-transfer-environment="test"'));
assert.ok(generated.includes('content="noindex, nofollow, noarchive"'));
assert.ok(generated.includes('transfer.test.notice'));
assert.ok(!source.includes('data-transfer-environment="test"'));
const sitemap = await readFile(new URL('./sitemap.xml', import.meta.url), 'utf8');
assert.ok(!sitemap.includes('/transfer-test'));
for (const name of ['index.html', 'lucidread.html', 'transfer.html']) {
  assert.ok(!(await readFile(new URL(name, import.meta.url), 'utf8')).includes('href="transfer-test'));
}
const config = JSON.parse(await readFile(new URL('./vercel.json', import.meta.url), 'utf8'));
assert.ok(config.headers.some(rule => rule.source === '/transfer-test(.*)'
  && rule.headers.some(header => header.key === 'X-Robots-Tag' && header.value.includes('noindex'))));
console.log('Test transfer page isolation checks passed.');

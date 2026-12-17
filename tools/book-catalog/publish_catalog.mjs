import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';

const projects = { test: 'txjgilxfwoxwplwrtgvj', production: 'nzksxspznpkquybprqms' };
function requireValue(condition, message) { if (!condition) throw new Error(message); }
function assetPath(value, bookID, filename) {
  requireValue(typeof value === 'string' && value.startsWith(`books/${bookID}/`) &&
    /^[A-Za-z0-9_./-]+$/.test(value) && value.split('/').every(piece => piece && piece !== '.' && piece !== '..') &&
    value.endsWith(`/${filename}`), 'Unsafe or mismatched asset path');
  return value;
}

// Input is the strict runtime export, not the editable source index.
export function createPublicationPlan(source, options) {
  requireValue(projects[options.environment] === options.projectRef, 'Explicit matching environment/project required');
  requireValue(source.schema_version === 1 && source.territory === 'US' && Array.isArray(source.books), 'Unsupported catalog');
  requireValue(options.environment !== 'production' || !options.reviewTestDrafts, 'Test draft approval cannot publish production');
  const catalog = structuredClone(source);
  if (options.ids) {
    requireValue(new Set(options.ids).size === options.ids.length, 'Duplicate selected IDs');
    catalog.books = catalog.books.filter(book => options.ids.includes(book.id));
    requireValue(catalog.books.length === options.ids.length, 'Unknown selected ID');
  }
  requireValue(catalog.books.length > 0 && catalog.books.length <= 123, 'Empty or oversized release');
  const files = [];
  const seen = new Set();
  for (const book of catalog.books) {
    requireValue(/^se-[a-zA-Z0-9_-]{1,80}$/.test(book.id) && !seen.has(book.id), 'Invalid or duplicate book ID');
    seen.add(book.id);
    requireValue(book.rights?.territories?.length === 1 && book.rights.territories[0] === 'US', 'Unreviewed territory');
    requireValue(book.visibility === 'published' ||
      (options.environment === 'test' && options.reviewTestDrafts && book.visibility === 'draft'), 'Draft release needs explicit test review');
    book.visibility = 'published';
    const epub = book.assets.epub;
    requireValue(Number.isSafeInteger(epub.bytes) && epub.bytes > 0 && epub.bytes <= 262144000 && /^[0-9a-f]{64}$/.test(epub.sha256), 'Invalid EPUB metadata');
    files.push({ bookID: book.id, kind: 'epub', bucket: 'book-catalog',
      path: assetPath(epub.path, book.id, 'book.epub'), bytes: epub.bytes, sha256: epub.sha256 });
    for (const [kind, filename] of [['cover', 'cover.jpg'], ['thumbnail', 'cover-thumb.jpg']]) {
      files.push({ bookID: book.id, kind, bucket: 'book-catalog-assets', path: assetPath(book.assets[kind].path, book.id, filename) });
    }
  }
  requireValue(/^[A-Za-z0-9._-]{1,100}$/.test(catalog.catalog_version), 'Invalid release version');
  catalog.catalog_version += `-${catalog.books.length}-${options.environment}`;
  return { catalog, files, environment: options.environment, projectRef: options.projectRef };
}

function localFile(root, relative) {
  requireValue(typeof relative === 'string' && !path.isAbsolute(relative), 'Expected repository-relative file');
  const absolute = fs.realpathSync(path.resolve(root, relative));
  requireValue(absolute.startsWith(fs.realpathSync(root) + path.sep), 'Source file escapes repository');
  return absolute;
}
async function digestFile(file) {
  const hash = createHash('sha256');
  for await (const data of fs.createReadStream(file)) hash.update(data);
  return hash.digest('hex');
}
async function digestResponse(response, expectedBytes) {
  const hash = createHash('sha256'); let bytes = 0;
  for await (const chunk of response.body) {
    bytes += chunk.length;
    requireValue(bytes <= expectedBytes, 'Remote object size mismatch');
    hash.update(chunk);
  }
  requireValue(bytes === expectedBytes, 'Remote object size mismatch');
  return hash.digest('hex');
}
function serviceKey(projectRef) {
  const result = spawnSync('supabase', ['projects', 'api-keys', '--project-ref', projectRef, '--output-format', 'json'],
    { encoding: 'utf8', timeout: 60000, maxBuffer: 1048576 });
  requireValue(result.status === 0, 'Unable to load project credential from authorized CLI');
  let value;
  try { value = JSON.parse(result.stdout); }
  catch { throw new Error('Invalid project credential response'); }
  const rows = Array.isArray(value) ? value : value.api_keys ?? value.keys;
  const key = rows?.find(row => row.name === 'service_role')?.api_key;
  requireValue(typeof key === 'string' && key.startsWith('eyJ'), 'Legacy service role credential unavailable');
  return key;
}

export async function publish(plan, root, sourceIndex, approvedProduction = false) {
  requireValue(plan.environment === 'test' || approvedProduction, 'Production execution requires separate approval');
  const key = serviceKey(plan.projectRef);
  const base = `https://${plan.projectRef}.supabase.co`;
  const headers = { apikey: key, authorization: `Bearer ${key}` };
  async function request(route, init = {}) {
    return fetch(base + route, { ...init, headers: { ...headers, ...init.headers }, redirect: 'error', signal: AbortSignal.timeout(120000) });
  }
  const sources = new Map(sourceIndex.books.map(book => [book.id, book]));
  let verified = 0;
  async function uploadFile(file) {
    const source = sources.get(file.bookID);
    requireValue(source, 'Missing source metadata');
    const metadata = JSON.parse(fs.readFileSync(localFile(root, source.metadata_file), 'utf8'));
    const relative = file.kind === 'epub' ? metadata.file.path : file.kind === 'cover' ? metadata.cover.path : metadata.cover.thumbnail;
    const local = localFile(root, relative);
    const bytes = fs.statSync(local).size;
    const sha = await digestFile(local);
    requireValue(file.kind !== 'epub' || (bytes === file.bytes && sha === file.sha256), 'Local EPUB changed after export');
    const route = `/storage/v1/object/${file.bucket}/${file.path}`;
    const existing = await request(route);
    if (existing.ok) {
      requireValue(await digestResponse(existing, bytes) === sha, 'Immutable edition would be overwritten');
    } else {
      requireValue(existing.status === 404 || existing.status === 400, `Object lookup failed (${existing.status})`);
      const uploaded = await request(route, { method: 'POST',
        headers: { 'content-type': file.kind === 'epub' ? 'application/epub+zip' : 'image/jpeg', 'x-upsert': 'false', 'cache-control': '31536000' },
        body: fs.readFileSync(local) });
      requireValue(uploaded.ok, `Immutable object upload failed (${uploaded.status})`);
      const checked = await request(route);
      requireValue(checked.ok && await digestResponse(checked, bytes) === sha, 'Uploaded asset readback mismatch');
    }
    verified += 1;
    if (verified % 24 === 0 || verified === plan.files.length) console.log(`Verified assets: ${verified}/${plan.files.length}`);
  }
  for (let start = 0; start < plan.files.length; start += 4) {
    // All immutable objects must be verified before any live catalog is changed.
    await Promise.all(plan.files.slice(start, start + 4).map(uploadFile));
  }
  const items = plan.catalog.books.map(book => ({ id: book.id, edition_version: book.edition_version,
    storage_path: book.assets.epub.path, byte_size: book.assets.epub.bytes, sha256: book.assets.epub.sha256, is_available: true }));
  const existingItems = await request('/rest/v1/catalog_items?select=id,edition_version,sha256');
  requireValue(existingItems.ok, 'Cannot inspect existing catalog versions');
  for (const existing of await existingItems.json()) {
    const next = items.find(item => item.id === existing.id);
    requireValue(!next || next.edition_version !== existing.edition_version || next.sha256 === existing.sha256, 'Same edition has different bytes');
  }
  const saved = await request('/rest/v1/catalog_items?on_conflict=id', { method: 'POST',
    headers: { 'content-type': 'application/json', prefer: 'resolution=merge-duplicates' }, body: JSON.stringify(items) });
  requireValue(saved.ok, `Catalog metadata commit failed (${saved.status})`);
  const data = JSON.stringify(plan.catalog);
  const versionRoute = `/storage/v1/object/book-catalog-assets/catalog/releases/${plan.catalog.catalog_version}.json`;
  const version = await request(versionRoute);
  if (version.ok) requireValue(await version.text() === data, 'Immutable release document differs');
  else {
    const written = await request(versionRoute, { method: 'POST', headers: { 'content-type': 'application/json', 'x-upsert': 'false' }, body: data });
    requireValue(written.ok, `Version manifest failed (${written.status})`);
  }
  const pointer = await request('/storage/v1/object/book-catalog-assets/catalog/current.json', { method: 'POST',
    headers: { 'content-type': 'application/json', 'x-upsert': 'true', 'cache-control': '60' }, body: data });
  requireValue(pointer.ok, `Current manifest commit failed (${pointer.status}); prior pointer retained`);
  const check = await request('/storage/v1/object/book-catalog-assets/catalog/current.json');
  requireValue(check.ok && await check.text() === data, 'Current manifest readback mismatch');
}

async function main() {
  const args = process.argv.slice(2);
  const flag = name => args.includes(name);
  const value = name => args[args.indexOf(name) + 1];
  requireValue(flag('--environment') && flag('--project-ref'), 'Pass --environment and --project-ref explicitly; default is dry-run');
  const environment = value('--environment'); const projectRef = value('--project-ref');
  requireValue(projects[environment] === projectRef, 'Environment/project mismatch');
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
  const exporterArgs = [path.join(root, 'tools/book-catalog/build_release_catalog.py'), '--environment', environment];
  if (flag('--source')) exporterArgs.push('--source', value('--source'));
  if (flag('--catalog-version')) exporterArgs.push('--catalog-version', value('--catalog-version'));
  if (environment === 'production') exporterArgs.push('--publishable');
  const exported = spawnSync('python3', exporterArgs, { cwd: root, encoding: 'utf8', maxBuffer: 10 * 1024 * 1024 });
  requireValue(exported.status === 0, 'Strict catalog export refused; review source metadata and rights');
  const plan = createPublicationPlan(JSON.parse(exported.stdout), { environment, projectRef,
    reviewTestDrafts: flag('--review-test-drafts'), ids: flag('--ids') ? value('--ids').split(',') : undefined });
  console.log(JSON.stringify({ mode: flag('--execute') ? 'execute' : 'dry-run', environment, projectRef,
    books: plan.catalog.books.length, assets: plan.files.length,
    epubBytes: plan.files.filter(file => file.kind === 'epub').reduce((sum, file) => sum + file.bytes, 0),
    version: plan.catalog.catalog_version }));
  if (!flag('--execute')) return;
  const sourcePath = flag('--source') ? value('--source') : path.join(root, 'docs/book-catalog/catalog-us-120.json');
  await publish(plan, root, JSON.parse(fs.readFileSync(sourcePath, 'utf8')), flag('--approved-production-release'));
  console.log('Catalog published and readback verified. No original sources were modified.');
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch(error => { console.error(error.message); process.exitCode = 1; });
}

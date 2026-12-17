import test from 'node:test';
import assert from 'node:assert/strict';
import { createPublicationPlan } from './publish_catalog.mjs';

const testRef = 'txjgilxfwoxwplwrtgvj';
test('123 reviewed books fit the production release; 124 are rejected', () => {
  const source = catalog();
  source.books = Array.from({ length: 123 }, (_, i) => {
    const book = structuredClone(catalog().books[0]);
    book.id = 'se-fixture-' + i;
    book.visibility = 'published';
    for (const asset of Object.values(book.assets)) asset.path = asset.path.replace('se-fixture', book.id);
    return book;
  });
  const options = { environment: 'production', projectRef: 'nzksxspznpkquybprqms' };
  assert.equal(createPublicationPlan(source, options).catalog.books.length, 123);
  source.books.push(structuredClone(source.books[0]));
  assert.throws(() => createPublicationPlan(source, options));
});
function catalog() {
  return { schema_version: 1, catalog_version: 'fixture-f1', territory: 'US', categories: [], books: [{
    id: 'se-fixture', edition_version: 'f1', visibility: 'draft',
    assets: { epub: { path: 'books/se-fixture/f1/book.epub', bytes: 3, sha256: 'a'.repeat(64) },
      cover: { path: 'books/se-fixture/f1/cover.jpg' }, thumbnail: { path: 'books/se-fixture/f1/cover-thumb.jpg' } },
    rights: { territories: ['US'] }
  }] };
}
test('publication requires explicit matching environment and never promotes production drafts', () => {
  assert.throws(() => createPublicationPlan(catalog(), { environment: 'production', projectRef: testRef, reviewTestDrafts: true }));
  assert.throws(() => createPublicationPlan(catalog(), { environment: 'test', projectRef: testRef }));
  assert.throws(() => createPublicationPlan(catalog(), { environment: 'production', projectRef: 'nzksxspznpkquybprqms', reviewTestDrafts: true }));
});
test('test release is explicit, leaves source draft unchanged and separates public assets from private EPUB', () => {
  const source = catalog();
  const plan = createPublicationPlan(source, { environment: 'test', projectRef: testRef, reviewTestDrafts: true });
  assert.equal(source.books[0].visibility, 'draft');
  assert.equal(plan.catalog.books[0].visibility, 'published');
  assert.equal(plan.files.filter(file => file.bucket === 'book-catalog').length, 1);
  assert.equal(plan.files.filter(file => file.bucket === 'book-catalog-assets').length, 2);
  assert.ok(plan.catalog.catalog_version.endsWith('-test'));
});
test('publication rejects path traversal and asset/book identity mismatches', () => {
  for (const path of ['../book.epub', 'https://evil.example/book.epub', 'books/se-other/f1/book.epub']) {
    const source = catalog(); source.books[0].assets.epub.path = path;
    assert.throws(() => createPublicationPlan(source, { environment: 'test', projectRef: testRef, reviewTestDrafts: true }));
  }
});

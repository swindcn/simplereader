import fs from 'node:fs';
import path from 'node:path';

// Separate release snapshot: never mutate the original drafts or EPUB assets.
const source = JSON.parse(fs.readFileSync('docs/book-catalog/catalog-us-123-f2.json', 'utf8'));
const folder = 'output/book-catalog-v1.2.1-production-approved';
const target = path.join(folder, 'catalog.json');
if (fs.existsSync(target)) throw new Error('Release snapshot already exists');
fs.mkdirSync(folder, { recursive: true });
const decision = {
  date: '2026-12-16',
  authority: 'project_owner_explicit_publication_instruction',
  statement: 'Owner selected these works as public domain and instructed publication of all 123 titles.',
  scope: 'Publication decision, not an independent worldwide rights opinion.',
  geography_verified: ['US'],
  pg164_packaging_review: 'Residual review item disclosed; owner instructed publication.',
};
for (const book of source.books) {
  const metadata = JSON.parse(fs.readFileSync(book.metadata_file, 'utf8'));
  for (const value of [book, metadata]) {
    value.publication_status = 'published';
    value.rights.review_status = 'approved';
    value.rights.release_decision = decision;
  }
  const file = path.join(folder, book.id + '.json');
  fs.writeFileSync(file, JSON.stringify(metadata, null, 2) + '\n', { flag: 'wx' });
  book.metadata_file = file;
}
source.publication_status = 'published';
source.release_decision = decision;
fs.writeFileSync(target, JSON.stringify(source, null, 2) + '\n', { flag: 'wx' });
console.log(target);

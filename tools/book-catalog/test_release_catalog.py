import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = Path(__file__).with_name('build_release_catalog.py')


class ReleaseCatalogTests(unittest.TestCase):
    def require_private_assets(self):
        source = ROOT / 'docs/book-catalog/catalog-us-120.json'
        if not source.is_file():
            self.skipTest('Private 120-book catalog is not available in this checkout')
        catalog = json.loads(source.read_text())
        for book in catalog['books']:
            paths = [book['metadata_file'], book['file']['path'], book['original_file']['path'],
                     book['cover']['path'], book['cover']['thumbnail']]
            if any(not (ROOT / path).is_file() for path in paths):
                self.skipTest('Private 120-book assets are not available in this checkout')

    def exporter(self):
        self.assertTrue(SCRIPT.exists(), 'runtime catalog exporter must exist')
        spec = importlib.util.spec_from_file_location('release_catalog', SCRIPT)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    def test_full_f_catalog_contract_and_verified_aliases(self):
        self.require_private_assets()
        result = self.exporter().build_catalog(ROOT)
        self.assertEqual(result['schema_version'], 1)
        self.assertEqual(result['territory'], 'US')
        self.assertEqual(len(result['books']), 120)
        self.assertEqual(len(result['categories']), 8)
        self.assertEqual(sum(b['assets']['epub']['bytes'] for b in result['books']), 279752048)
        self.assertEqual(sorted(b['featured_order'] for b in result['books'] if b['featured_order']), list(range(1, 21)))
        for book in result['books']:
            self.assertEqual(book['visibility'], 'draft')
            self.assertEqual(book['edition_version'], book['assets']['epub']['version'])
            self.assertEqual(len(book['known_editions']), 2)
            self.assertTrue(all(e['package_identifier'] and len(e['sha256']) == 64 for e in book['known_editions']))
            self.assertTrue(book['description_paragraphs'])
            self.assertTrue(book['rights']['statement'])
        original = json.loads((ROOT / 'docs/book-catalog/catalog-us-120.json').read_text())
        self.assertEqual([b['id'] for b in result['books']], [b['id'] for b in original['books']])
        for book, entry in zip(result['books'], original['books']):
            metadata = json.loads((ROOT / entry['metadata_file']).read_text())
            self.assertEqual(book['description_paragraphs'], self.exporter().description_paragraphs(metadata['description_html_en']))
            self.assertEqual(book['abstract'], metadata['abstract_en'])

    def test_source_rejects_invalid_schema_paths_and_missing_hashes(self):
        self.require_private_assets()
        module = self.exporter()
        source = json.loads((ROOT / 'docs/book-catalog/catalog-us-120.json').read_text())
        mutations = [
            lambda c: c.update(schema_version=True),
            lambda c: c['books'][0].update(metadata_file='https://evil.test/metadata.json'),
            lambda c: c['books'][0]['original_file'].pop('sha256'),
            lambda c: c['books'][0]['original_file'].update(bytes=-1),
        ]
        for mutation in mutations:
            broken = copy.deepcopy(source)
            mutation(broken)
            with tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / 'source.json'
                path.write_text(json.dumps(broken))
                with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                    module.build_catalog(ROOT, source=path)

    def test_fixture_resource_size_and_hash_match(self):
        fixture = json.loads((ROOT / 'PureVoiceTests/Fixtures/bookstore/catalog-v1.json').read_text())
        resource = (ROOT / 'PureVoiceTests/Fixtures/bookstore/tiny-resource.txt').read_bytes()
        self.assertEqual(fixture['books'][0]['assets']['epub']['bytes'], len(resource))
        self.assertEqual(fixture['books'][0]['assets']['epub']['sha256'], hashlib.sha256(resource).hexdigest())

    def test_production_and_publishable_reject_existing_draft(self):
        module = self.exporter()
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / 'draft.json'
            source.write_text(json.dumps({'schema_version': 1, 'territory': 'US', 'publication_status': 'draft', 'books': []}))
            for options in ({'environment': 'production'}, {'publishable': True}, {'environment': 'production', 'publishable': True}):
                with self.subTest(options=options), self.assertRaises(ValueError):
                    module.build_catalog(ROOT, source=source, **options)

    def test_fixture_contract_has_strict_shapes(self):
        module = self.exporter()
        fixture = json.loads((ROOT / 'PureVoiceTests/Fixtures/bookstore/catalog-v1.json').read_text())
        module.validate_catalog(fixture)
        mutations = [('catalog_version', []), ('categories', {}), ('books', {})]
        for field, value in mutations:
            broken = copy.deepcopy(fixture)
            broken[field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                module.validate_catalog(broken)
        invalid_fields = {
            'id': [22, 'fixture-book'], 'title': [[], ' '], 'authors': ['Author', ['']],
            'translators': [{}, [False]], 'languages': [{'en': True}, [' ']],
            'abstract': [True, ''], 'description_paragraphs': [[{}], 'Paragraph', ['']],
            'subjects': ['Subject', [1]], 'word_count': [True, -1, 1.5],
            'featured_order': [False, 0, '1'], 'edition_version': [True, []],
            'assets': [[], {}], 'rights': [[], {}], 'known_editions': [{}, [True]],
        }
        for field, values in invalid_fields.items():
            for value in values:
                broken = copy.deepcopy(fixture)
                broken['books'][0][field] = value
                with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                    module.validate_catalog(broken)
        for field in ['license', 'statement', 'adaptation_notice', 'source', 'source_url']:
            broken = copy.deepcopy(fixture)
            broken['books'][0]['rights'][field] = True
            with self.subTest(rights=field), self.assertRaises(ValueError):
                module.validate_catalog(broken)
        self.assertEqual(fixture['books'][0]['id'], 'se-fixture-book')

    def test_runtime_validation_rejects_corruption(self):
        module = self.exporter()
        fixture = json.loads((ROOT / 'PureVoiceTests/Fixtures/bookstore/catalog-v1.json').read_text())
        module.validate_catalog(fixture)
        mutations = [
            lambda c: c.update(schema_version=2),
            lambda c: c['books'].append(copy.deepcopy(c['books'][0])),
            lambda c: c['books'][0]['assets']['epub'].pop('sha256'),
            lambda c: c['books'][0]['assets']['epub'].update(bytes=0),
            lambda c: c['books'][0]['assets']['epub'].update(version='other'),
        ]
        for path in ['../book.epub', '/book.epub', 'http://evil.test/book.epub', 'https://evil.test/book.epub', 'books/%2e%2e/book.epub', 'books\\book.epub', '//evil.test/book.epub']:
            mutations.append(lambda c, path=path: c['books'][0]['assets']['epub'].update(path=path))
        for mutation in mutations:
            broken = copy.deepcopy(fixture)
            mutation(broken)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                module.validate_catalog(broken)

    def test_plaintext_preserves_paragraphs_and_inline_words(self):
        self.assertEqual(self.exporter().description_paragraphs('<p>One <i>whole</i> paragraph &amp; more.</p><p>Second<br/>line.</p>'), ['One whole paragraph & more.', 'Second line.'])

    def test_dry_run_outputs_json_without_touching_source(self):
        self.require_private_assets()
        self.exporter()
        source = ROOT / 'docs/book-catalog/catalog-us-120.json'
        before = source.read_bytes()
        result = subprocess.run([sys.executable, str(SCRIPT), '--environment', 'test', '--dry-run'], cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(json.loads(result.stdout)['books']), 120)
        self.assertEqual(before, source.read_bytes())


if __name__ == '__main__':
    unittest.main()

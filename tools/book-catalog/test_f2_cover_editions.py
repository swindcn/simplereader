import io
import json
import unittest
import xml.etree.ElementTree as ET
from PIL import Image
from build_f2_cover_editions import ROOT, OPF, COVER, IMAGE, NOTES, STALE, audit, compress_cover, read_epub, spine_paths, transform
from build_release_catalog import build_catalog


class F2EditionsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        index = ROOT / 'docs/book-catalog/catalog-us-123.json'
        if not index.exists():
            raise unittest.SkipTest('Local authoring assets absent')
        cls.entry = json.loads(index.read_text())['books'][0]
        cls.source = ROOT / cls.entry['file']['path']
        if not cls.source.exists():
            raise unittest.SkipTest('Local EPUB absent')
        cls.files = read_epub(cls.source)

    def test_one_new_cover_and_exact_original_work_resources(self):
        image, size, _ = compress_cover(self.files[IMAGE])
        result, removed, identifier = transform(self.files, self.entry['title'], self.entry['authors'], image, size)
        self.assertEqual(spine_paths(result), [COVER] + spine_paths(self.files))
        for path, data in self.files.items():
            if path not in set(removed) | {OPF, NOTES, IMAGE}:
                self.assertEqual(result[path], data, path)
        self.assertEqual(result[IMAGE], image)
        self.assertEqual(sum(1 for n in result if n.endswith('lucidread-designed-cover.jpg')), 1)
        opf = ET.fromstring(result[OPF])
        self.assertEqual(len([n for n in opf.findall('{*}manifest/{*}item') if 'cover-image' in n.attrib.get('properties','').split()]), 1)
        self.assertNotIn(identifier.encode(), self.files[OPF])
        self.assertTrue(set(removed) & STALE)
        self.assertIn(b'CC0', result[NOTES])
        self.assertIn(b'United States', result[NOTES])
        self.assertFalse(any(d['promotion_matches'] for d in audit(result)))
        self.assertIn(b'xMidYMid meet', result[COVER])
        self.assertIn(self.entry['title'].encode(), result[COVER])

    def test_rejects_publisher_page_still_in_reading_order_and_double_cover(self):
        files = dict(self.files)
        opf = ET.fromstring(files[OPF])
        item = next(n for n in opf.findall('{*}manifest/{*}item') if n.attrib['href']=='text/imprint.xhtml')
        files[OPF] = files[OPF].replace(b'<spine>', ('<spine><itemref idref="'+item.attrib['id']+'"/>').encode())
        with self.assertRaises(ValueError):
            transform(files, 'T', ['A'], b'', (800,1200))
        files = dict(self.files); files[COVER] = b'existing'
        with self.assertRaises(ValueError):
            transform(files, 'T', ['A'], b'', (800,1200))

    def test_compression_budget_and_no_upscaling(self):
        image = Image.new('RGB', (120,180), 'navy'); buffer=io.BytesIO();image.save(buffer,'JPEG')
        data, size, quality = compress_cover(buffer.getvalue())
        self.assertEqual(size, (120,180))
        self.assertLessEqual(len(data),180*1024)
        self.assertGreaterEqual(quality,64)

    def test_ordinary_donation_word_is_not_promotional(self):
        files=dict(self.files)
        path=spine_paths(files)[0]
        files[path]=b'<html xmlns="http://www.w3.org/1999/xhtml"><head/><body><p>He made a donation to the village.</p></body></html>'
        self.assertFalse(any(d['promotion_matches'] for d in audit(files) if d['path']==path))

    def test_f2_export_preserves_f1_identity_and_separate_object_namespace(self):
        path=ROOT/'docs/book-catalog/catalog-us-123-f2.json'
        if not path.exists():
            self.skipTest('F2 batch not yet complete')
        runtime=build_catalog(ROOT,source=path,catalog_version='2026-12-12-f2-123-draft')
        previous=json.loads((ROOT/'docs/book-catalog/catalog-us-123.json').read_text())
        self.assertEqual(len(runtime['books']),123)
        for book, old in zip(runtime['books'],previous['books']):
            self.assertEqual(book['id'],old['id'])
            self.assertEqual(book['visibility'],'draft')
            self.assertIn('/f2/',book['assets']['epub']['path'])
            self.assertEqual(len(book['known_editions']),3)
            self.assertEqual(book['known_editions'][1]['sha256'],old['file']['sha256'])

if __name__=='__main__':
    unittest.main()

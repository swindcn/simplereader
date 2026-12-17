import importlib.util
import io
import tempfile
import unittest
import zipfile
from pathlib import Path

spec = importlib.util.spec_from_file_location('prepare_catalog', Path(__file__).with_name('prepare_catalog.py'))
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

class CatalogSafetyTests(unittest.TestCase):
    def archive(self, path='book/src/mimetype', commit=True):
        stream = io.BytesIO()
        with zipfile.ZipFile(stream, 'w') as z:
            z.writestr(path, b'application/epub+zip')
            if commit: z.comment = b'a' * 40
        return stream.getvalue()

    def test_source_traversal_rejected(self):
        with self.assertRaisesRegex(ValueError, 'unsafe'):
            m.source_files(self.archive('book/../../outside'))

    def test_unpinned_source_rejected(self):
        with self.assertRaisesRegex(ValueError, 'commit'):
            m.source_files(self.archive(commit=False))

    def test_immutable_revision_preserved(self):
        files, commit = m.source_files(self.archive())
        self.assertEqual(commit, 'a' * 40)
        self.assertEqual(files['src/mimetype'], b'application/epub+zip')

    def test_external_url_not_treated_as_local_resource(self):
        self.assertIsNone(m.local_target('epub/text/chapter.xhtml', 'https://example.org/book'))

    def test_relative_resource_escape_rejected(self):
        with self.assertRaises(ValueError): m.local_target('epub/text/ch.xhtml', '../../../outside')

    def test_same_document_fragment_keeps_document_path(self):
        self.assertEqual(m.local_target('epub/text/endnotes.xhtml', '#note-5'), 'epub/text/endnotes.xhtml')

    def test_encoded_local_reference_resolves(self):
        self.assertEqual(m.local_target('epub/text/ch.xhtml', '../images/a%20b.jpg#x'), 'epub/images/a b.jpg')

    def test_ocf_first_entry_and_source_bytes_preserved(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)/'book.epub'
            m.pack_epub({'src/mimetype':b'application/epub+zip\n', 'src/epub/text/ch.xhtml':b'<p>unchanged</p>'},p)
            with zipfile.ZipFile(p) as z:
                self.assertEqual(z.infolist()[0].filename,'mimetype')
                self.assertEqual(z.infolist()[0].compress_type,zipfile.ZIP_STORED)
                self.assertEqual(z.read('epub/text/ch.xhtml'),b'<p>unchanged</p>')

    def test_navigation_compatibility_retains_heading_and_label(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)/'book.epub'
            nav=b'<html xmlns="http://www.w3.org/1999/xhtml"><body><nav aria-labelledby="heading"><h2 id="heading">Contents &amp; Chapters</h2><ol><li>One</li></ol></nav></body></html>'
            changes=m.pack_epub({'src/mimetype':b'application/epub+zip','src/epub/toc.xhtml':nav},p)
            self.assertEqual(len(changes),1)
            with zipfile.ZipFile(p) as z:
                text=z.read('epub/toc.xhtml').decode()
            self.assertIn('title="Contents &amp; Chapters"',text)
            self.assertIn('<h2 id="heading">Contents &amp; Chapters</h2>',text)
            self.assertIn('<li>One</li>',text)

if __name__=='__main__': unittest.main()

import importlib.util
import tempfile
import unittest
import zipfile
from pathlib import Path
import xml.etree.ElementTree as ET

script=Path(__file__).with_name('make_comparison_samples.py')

class ComparisonSampleTests(unittest.TestCase):
    def setUp(self):
        spec=importlib.util.spec_from_file_location('samples',script)
        self.m=importlib.util.module_from_spec(spec);spec.loader.exec_module(self.m)
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name)
        self.source=self.root/'source.epub'
        self.chapter=b'''<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Chapter</title></head><body epub:type="bodymatter"><section id="chapter-1"><h2>One</h2><p>A <em>careful</em> sample.<a href="notes.xhtml#note-1">1</a></p><figure><img src="../images/picture.svg" alt="Sample illustration"/></figure></section></body></html>'''
        opf=b'''<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="uid" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">https://example.org/book</dc:identifier><dc:title>Sample &amp; Book</dc:title><dc:language>en</dc:language><meta property="dcterms:modified">2026-01-01T00:00:00Z</meta></metadata><manifest><item id="chapter" href="text/chapter.xhtml" media-type="application/xhtml+xml"/><item id="notes" href="text/notes.xhtml" media-type="application/xhtml+xml"/><item id="picture" href="images/picture.svg" media-type="image/svg+xml"/></manifest><spine><itemref idref="chapter"/></spine></package>'''
        with zipfile.ZipFile(self.source,'w') as z:
            z.writestr('mimetype','application/epub+zip')
            z.writestr('META-INF/container.xml','<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="epub/content.opf"/></rootfiles></container>')
            z.writestr('epub/content.opf',opf)
            z.writestr('epub/text/chapter.xhtml',self.chapter)
            z.writestr('epub/text/notes.xhtml','<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Notes</title></head><body><p id="note-1">Note</p></body></html>')
            z.writestr('epub/images/picture.svg','<svg xmlns="http://www.w3.org/2000/svg"/>')

    def build(self):
        out=self.root/'compact.epub'
        self.m.build_variant(self.source,out)
        return out

    def test_body_and_illustration_preserved(self):
        out=self.build()
        with zipfile.ZipFile(self.source) as before,zipfile.ZipFile(out) as after:
            self.assertEqual(after.read('epub/images/picture.svg'),before.read('epub/images/picture.svg'))
            old=ET.fromstring(before.read('epub/text/chapter.xhtml')).find('{http://www.w3.org/1999/xhtml}body')
            new=ET.fromstring(after.read('epub/text/chapter.xhtml')).find('{http://www.w3.org/1999/xhtml}body')
            self.assertEqual(ET.tostring(old),ET.tostring(new))

    def test_variant_has_distinct_identity_and_same_spine(self):
        out=self.build();ns={'o':'http://www.idpf.org/2007/opf','d':'http://purl.org/dc/elements/1.1/'}
        with zipfile.ZipFile(out) as z:
            opf=ET.fromstring(z.read('epub/content.opf'))
            self.assertNotEqual(opf.find('o:metadata/d:identifier',ns).text,'https://example.org/book')
            self.assertIn('Compact B',opf.find('o:metadata/d:title',ns).text)
            self.assertEqual(opf.find('o:spine/o:itemref',ns).attrib,{'idref':'chapter'})
            css=opf.find("o:manifest/o:item[@id='lucidread-compact-style']",ns)
            self.assertIsNotNone(css)
            self.assertIn(b'../css/lucidread-compact.css',z.read('epub/text/chapter.xhtml'))
            self.assertEqual(z.infolist()[0].filename,'mimetype')
            self.assertEqual(z.infolist()[0].compress_type,zipfile.ZIP_STORED)

    def test_original_file_not_overwritten(self):
        digest=self.source.read_bytes()
        self.build()
        self.assertEqual(digest,self.source.read_bytes())
        with self.assertRaises(ValueError):self.m.build_variant(self.source,self.source)

if __name__=='__main__':unittest.main()

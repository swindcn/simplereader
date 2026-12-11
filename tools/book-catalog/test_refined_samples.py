import importlib.util
import tempfile
import unittest
import zipfile
from pathlib import Path
import xml.etree.ElementTree as E

class RefinedTests(unittest.TestCase):
    def setUp(self):
        s=importlib.util.spec_from_file_location('refined',Path(__file__).with_name('make_refined_samples.py'))
        self.m=importlib.util.module_from_spec(s);s.loader.exec_module(self.m)
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.root=Path(self.tmp.name)
        self.source=self.root/'C.epub'
        self.poem=b'<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Poem</title></head><body epub:type="frontmatter"><section epub:type="epigraph" id="epigraph"><blockquote epub:type="z3998:poem"><p>Line one<br/><span class="i1">Line two</span></p></blockquote></section></body></html>'
        with zipfile.ZipFile(self.source,'w') as z:
            z.writestr('mimetype','application/epub+zip')
            z.writestr('epub/content.opf','''<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="uid" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">urn:test:C</dc:identifier><dc:title>Book [LucidRead Streamlined C]</dc:title><meta property="dcterms:modified">2026-01-01T00:00:00Z</meta></metadata><manifest><item id="cover" href="images/cover.svg" media-type="image/svg+xml" properties="cover-image"/><item id="poem" href="text/epigraph.xhtml" media-type="application/xhtml+xml"/><item id="notes" href="text/publication-notes.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="poem"/><itemref idref="notes"/></spine></package>''')
            z.writestr('epub/text/epigraph.xhtml',self.poem)
            z.writestr('epub/text/publication-notes.xhtml','''<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Notes</title></head><body><section id="imprint"><header><h2>Imprint</h2></header><p>This ebook is the product of many hours of hard work by volunteers.</p><p>This particular ebook is based on a transcription from Original Source.</p><p>Source rights in United States public domain; CC0. <a href="uncopyright.xhtml">Full license</a>.</p><p>Standard Ebooks is a volunteer-driven project.</p></section></body></html>''')
            z.writestr('epub/images/cover.svg','<svg xmlns="http://www.w3.org/2000/svg"><title>Full designed cover</title></svg>')
        self.cover=b'\xff\xd8\xfftest-jpeg-bytes\xff\xd9'

    def build(self):
        p=self.root/'D.epub';self.m.build_refined(self.source,p,self.cover,'https://example.org/source');return p

    def test_embedded_cover_matches_export_and_has_one_primary_declaration(self):
        with zipfile.ZipFile(self.build()) as z:
            ns={'o':'http://www.idpf.org/2007/opf'};o=E.fromstring(z.read('epub/content.opf'))
            covers=[i for i in o.findall('o:manifest/o:item',ns) if 'cover-image' in i.attrib.get('properties','').split()]
            self.assertEqual(len(covers),1);self.assertEqual(covers[0].attrib['media-type'],'image/jpeg')
            self.assertEqual(z.read('epub/'+covers[0].attrib['href']),self.cover)
            self.assertEqual(o.find("o:metadata/o:meta[@name='cover']",ns).attrib['content'],covers[0].attrib['id'])
            self.assertEqual([e.attrib['idref'] for e in o.findall('o:spine/o:itemref',ns)],['poem','notes'])

    def test_poetry_words_line_breaks_and_ids_are_preserved(self):
        with zipfile.ZipFile(self.build()) as z:
            before=E.fromstring(self.poem).find('{http://www.w3.org/1999/xhtml}body')
            after=E.fromstring(z.read('epub/text/epigraph.xhtml')).find('{http://www.w3.org/1999/xhtml}body')
            self.assertEqual(E.tostring(before),E.tostring(after))

    def test_only_promotional_paragraphs_are_removed(self):
        with zipfile.ZipFile(self.build()) as z:
            s=z.read('epub/text/publication-notes.xhtml').decode()
            self.assertNotIn('volunteer-driven',s);self.assertNotIn('many hours of hard work',s)
            self.assertIn('Original Source',s);self.assertIn('CC0',s);self.assertIn('uncopyright.xhtml',s)
            self.assertIn('id="imprint"',s)

    def test_source_cannot_be_overwritten(self):
        with self.assertRaises(ValueError):self.m.build_refined(self.source,self.source,self.cover,'https://example.org')

if __name__=='__main__':unittest.main()

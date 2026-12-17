import importlib.util
import tempfile
import unittest
import zipfile
from pathlib import Path
import xml.etree.ElementTree as E

class StreamlinedTests(unittest.TestCase):
    def setUp(self):
        s=importlib.util.spec_from_file_location('streamlined',Path(__file__).with_name('make_streamlined_samples.py'))
        self.m=importlib.util.module_from_spec(s);s.loader.exec_module(self.m)
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.root=Path(self.tmp.name)
        self.source=self.root/'B.epub'
        def page(inner,kind='bodymatter'):
            return f'<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Test</title></head><body epub:type="{kind}">{inner}</body></html>'
        with zipfile.ZipFile(self.source,'w') as z:
            z.writestr('mimetype','application/epub+zip')
            z.writestr('META-INF/container.xml','<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="epub/content.opf"/></rootfiles></container>')
            z.writestr('epub/content.opf','''<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="uid" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">urn:test:B</dc:identifier><dc:title>Book [LucidRead Compact B]</dc:title><dc:language>en</dc:language><meta property="dcterms:modified">2026-01-01T00:00:00Z</meta></metadata><manifest><item id="titlepage" href="text/titlepage.xhtml" media-type="application/xhtml+xml"/><item id="imprint" href="text/imprint.xhtml" media-type="application/xhtml+xml"/><item id="part" href="text/book-1.xhtml" media-type="application/xhtml+xml"/><item id="chapter" href="text/chapter-1.xhtml" media-type="application/xhtml+xml"/><item id="toc" href="toc.xhtml" media-type="application/xhtml+xml" properties="nav"/></manifest><spine><itemref idref="titlepage"/><itemref idref="imprint"/><itemref idref="part"/><itemref idref="chapter"/></spine></package>''')
            z.writestr('epub/text/titlepage.xhtml',page('<section id="titlepage"><h1>Book</h1></section>','frontmatter'))
            z.writestr('epub/text/imprint.xhtml',page('<section id="imprint"><p>Full rights and attribution retained.</p></section>','frontmatter'))
            z.writestr('epub/text/book-1.xhtml',page('<section id="book-1" epub:type="part"><hgroup><h2>Part One</h2><p epub:type="title">Beginning</p></hgroup></section>'))
            z.writestr('epub/text/chapter-1.xhtml',page('<section id="chapter-1"><h2>Chapter One</h2><p id="paragraph">The original body text.</p></section>'))
            z.writestr('epub/toc.xhtml',page('<nav epub:type="toc"><ol><li><a href="text/titlepage.xhtml">Title</a></li><li><a href="text/book-1.xhtml#book-1">Part</a></li><li><a href="text/chapter-1.xhtml">Chapter</a></li></ol></nav>','frontmatter'))

    def test_title_and_rights_moved_to_end_not_deleted(self):
        out=self.root/'C.epub';r=self.m.build_streamlined(self.source,out)
        self.assertEqual(r['frontmatter_consolidated'],['epub/text/titlepage.xhtml','epub/text/imprint.xhtml'])
        with zipfile.ZipFile(out) as z:
            notes=z.read('epub/text/publication-notes.xhtml').decode()
            self.assertIn('Full rights and attribution retained.',notes)
            self.assertEqual(z.read('epub/text/titlepage.xhtml'),zipfile.ZipFile(self.source).read('epub/text/titlepage.xhtml'))
            opf=E.fromstring(z.read('epub/content.opf'));ns={'o':'http://www.idpf.org/2007/opf'}
            order=[e.attrib['idref'] for e in opf.findall('o:spine/o:itemref',ns)]
            self.assertEqual(order,['chapter','lucidread-publication-notes'])

    def test_part_anchor_and_toc_follow_merged_heading(self):
        out=self.root/'C.epub';r=self.m.build_streamlined(self.source,out)
        with zipfile.ZipFile(out) as z:
            chapter=z.read('epub/text/chapter-1.xhtml').decode();toc=z.read('epub/toc.xhtml').decode()
            self.assertIn('id="book-1"',chapter);self.assertIn('The original body text.',chapter)
            self.assertIn('text/chapter-1.xhtml#book-1',toc)
            self.assertIn('text/chapter-1.xhtml#chapter-1',toc)
            tree=E.fromstring(z.read('epub/toc.xhtml'));ns={'x':'http://www.w3.org/1999/xhtml'}
            tocnav=tree.find('.//x:nav',ns);items=tocnav.find('x:ol',ns).findall('x:li',ns)
            self.assertEqual(items[-1].find('x:a',ns).text,'Publication Information')
            self.assertIsNotNone(items[-1].find('x:ol/x:li/x:a',ns))
            self.assertIn('text/publication-notes.xhtml#lucidread-note-titlepage',toc)

    def test_chapters_under_half_title_stay_before_publication_notes(self):
        with zipfile.ZipFile(self.source) as z:files={n:z.read(n) for n in z.namelist()}
        files['epub/toc.xhtml']=b'<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>TOC</title></head><body><nav epub:type="toc"><ol><li><a href="text/titlepage.xhtml">Title</a><ol><li><a href="text/book-1.xhtml">Part</a><ol><li><a href="text/chapter-1.xhtml">Chapter</a></li></ol></li></ol></li></ol></nav></body></html>'
        with zipfile.ZipFile(self.source,'w') as z:
            for n,b in files.items():z.writestr(n,b)
        out=self.root/'C.epub';self.m.build_streamlined(self.source,out)
        with zipfile.ZipFile(out) as z:tree=E.fromstring(z.read('epub/toc.xhtml'))
        ns={'x':'http://www.w3.org/1999/xhtml'}
        li=tree.find('.//x:nav/x:ol',ns).findall('x:li',ns)
        self.assertEqual(li[0].find('x:a',ns).text,'Part')
        self.assertEqual([a.text for a in li[-1].findall('.//x:a',ns)],['Publication Information','Title'])

    def test_short_content_is_not_treated_as_divider(self):
        body=E.fromstring('<body xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" epub:type="bodymatter"><section id="part" epub:type="part"><h2>Part</h2><p>Actual prose must stay.</p></section></body>')
        self.assertFalse(self.m.is_part_divider(body))

    def test_source_not_overwritten(self):
        with self.assertRaises(ValueError):self.m.build_streamlined(self.source,self.source)

if __name__=='__main__':unittest.main()

import importlib.util
import unittest
from pathlib import Path
import xml.etree.ElementTree as E

class FinalSampleTests(unittest.TestCase):
 def setUp(self):
  s=importlib.util.spec_from_file_location('final',Path(__file__).with_name('make_final_samples.py'));self.m=importlib.util.module_from_spec(s);s.loader.exec_module(self.m)
 def test_nav_pruning_promotes_retained_chapters(self):
  raw=b'<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol><li><a href="text/publication-notes.xhtml">Old notes</a><ol><li><a href="text/chapter.xhtml#part">Chapter</a></li></ol></li><li><a href="text/loi.xhtml">Illustrations</a></li><li><a href="text/uncopyright.xhtml">Uncopyright</a></li></ol></nav></body></html>'
  result=self.m.clean_nav(raw,'epub/toc.xhtml');root=E.fromstring(result)
  links=root.findall('.//{http://www.w3.org/1999/xhtml}a')
  self.assertEqual([a.attrib['href'] for a in links],['text/chapter.xhtml#part','text/publication-notes.xhtml'])
 def test_links_to_deleted_pages_redirect_or_unwrap_without_losing_words(self):
  raw='<p><a href="loi.xhtml#figure">Picture list</a> <a href="uncopyright.xhtml">Terms</a> <a href="publication-notes.xhtml#old">Source</a> <a href="chapter.xhtml#figure">Drawing</a></p>'
  result=self.m.clean_links(raw,'epub/text/imprint.xhtml')
  self.assertNotIn('loi.xhtml',result);self.assertIn('Picture list',result)
  self.assertIn('publication-notes.xhtml#license',result);self.assertIn('publication-notes.xhtml#source',result)
  self.assertIn('chapter.xhtml#figure',result)
if __name__=='__main__':unittest.main()

import unittest
import xml.etree.ElementTree as E
from make_final_samples import concise_notes

class SourceRightsTests(unittest.TestCase):
 def test_non_se_source_does_not_inherit_se_license(self):
  original=b'<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Notes</title></head><body><p>Translated by Lewis Page Mercier.</p></body></html>'
  book={'original_title':'Twenty Thousand Leagues under the Sea','catalog_cover':{'authors':['Jules Verne']},'source_url':'https://www.gutenberg.org/ebooks/164','source_name':'Project Gutenberg','source_rights_notice':'Historic 1872 translation: public domain in the United States.'}
  result=concise_notes(original,book).decode()
  self.assertNotIn('Standard Ebooks',result);self.assertNotIn('CC0',result)
  self.assertIn('Project Gutenberg',result);self.assertIn('1872',result);self.assertIn('Lewis Page Mercier',result)

if __name__=='__main__':unittest.main()

class HistoricHTMLTests(unittest.TestCase):
 def test_void_elements_preserve_inline_order_and_chapter_boundaries(self):
  from prepare_historic_leagues import parse_html,chapter_nodes,plain
  root=parse_html('<html><body><div class="chapter"><h2><a id="c1"></a>I<br>Title</h2><p>A &amp; B <em>word</em> after.<img src="images/img01.jpg" alt="art"></p></div><div class="chapter"><p>Next.</p></div></body></html>')
  nodes=chapter_nodes(root);self.assertEqual(len(nodes),2);self.assertEqual(plain(nodes[0]),'ITitleA & B word after.');self.assertEqual(plain(nodes[1]),'Next.')
 def test_non_se_source_requires_explicit_rights(self):
  original=b'<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Notes</title></head><body/></html>'
  with self.assertRaises(ValueError):concise_notes(original,{'original_title':'T','catalog_cover':{'authors':['A']},'source_url':'https://example.com','source_name':'Other'})

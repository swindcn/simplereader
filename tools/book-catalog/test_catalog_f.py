import unittest
import tempfile
from pathlib import Path
from optimize_catalog_f import backup_originals,build_metadata,clean_description
class CatalogFTests(unittest.TestCase):
 def test_backup_is_idempotent_and_never_replaces_original(self):
  with tempfile.TemporaryDirectory() as d:
   p=Path(d);(p/'book.epub').write_bytes(b'original');backup_originals(p);(p/'book.epub').write_bytes(b'new');backup_originals(p)
   self.assertEqual((p/'original/book.epub').read_bytes(),b'original')
 def test_store_metadata_keeps_provenance_and_reading_gates(self):
  b={'id':'x','title':'Title','authors':['Writer'],'abstract':'Brief','description_html':'<p>Hello <i>world</i>.</p>','file':{'path':'source.epub'},'cover':{'path':'old.jpg'},'source_commit':'abc','rights':{'territory':'US'}}
  m=build_metadata(b,{'sha256':'new','bytes':123},{'sha256':'cover'})
  self.assertEqual(m['abstract_en'],'Brief');self.assertEqual(m['description_text_en'],'Hello world.')
  self.assertEqual(m['publication_status'],'draft');self.assertEqual(m['access']['content_price'],0)
  self.assertEqual(m['access']['feature_access'],'existing_app_trial_and_subscription');self.assertEqual(m['source']['commit'],'abc')
 def test_description_preserves_paragraphs_and_unescapes_entities(self):
  self.assertEqual(clean_description('<p>A &amp; B</p><p>Next <b>part</b>.</p>'),'A & B\n\nNext part.')
if __name__=='__main__':unittest.main()

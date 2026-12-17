"""Read-only F catalog export. No network, uploads, or source-file writes.

Default invocation emits a test-only draft catalog to stdout. Production requires
--publishable and a separately reviewed source with published/approved statuses.
"""
import argparse
import hashlib
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import sys
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET
import zipfile


CATEGORIES = {
    'classics': ('Classics', '\u7ecf\u5178\u5c0f\u8bf4'),
    'mystery': ('Mystery', '\u60ac\u7591\u63a8\u7406'),
    'science-fiction': ('Science Fiction & Fantasy', '\u79d1\u5e7b\u4e0e\u5e7b\u60f3'),
    'adventure': ('Adventure & Travel', '\u5192\u9669\u4e0e\u65c5\u884c'),
    'gothic': ('Gothic & Supernatural', '\u54e5\u7279\u4e0e\u5947\u8c2d'),
    'children': ("Children & Coming of Age", '\u513f\u7ae5\u4e0e\u6210\u957f'),
    'short-fiction': ('Short Fiction & Novellas', '\u77ed\u7bc7\u4e0e\u4e2d\u7bc7'),
    'nonfiction': ('Memoirs & Ideas', '\u56de\u5fc6\u5f55\u4e0e\u601d\u60f3'),
}
SHA = re.compile(r'^[0-9a-f]{64}$')
ID = re.compile(r'^[a-z0-9][a-z0-9-]*$')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def safe_path(value):
    require(isinstance(value, str) and bool(value), 'Missing asset path')
    decoded = unquote(value)
    require(decoded == value and not urlsplit(value).scheme and not urlsplit(value).netloc,
            'Asset path must be an unencoded relative path')
    require(not value.startswith('/') and not any(c in value for c in '\\?#:\x00'), 'Unsafe asset path')
    require(all(part not in ('', '.', '..') for part in value.split('/')), 'Unsafe asset path component')
    return value


def local_path(root, value):
    path = (root / safe_path(value)).resolve()
    require(path.is_relative_to(root.resolve()), 'Local path escapes repository')
    require(path.is_file(), 'Missing local asset: ' + value)
    return path


class ParagraphParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.paragraphs = []
        self.parts = []
        self.hidden = 0

    def flush(self):
        text = ' '.join(''.join(self.parts).split())
        if text:
            self.paragraphs.append(text)
        self.parts = []

    def handle_starttag(self, tag, attrs):
        if tag in ('script', 'style'):
            self.hidden += 1
        elif tag in ('p', 'div', 'li', 'blockquote'):
            self.flush()
        elif tag == 'br':
            self.parts.append(' ')

    def handle_endtag(self, tag):
        if tag in ('script', 'style'):
            self.hidden = max(0, self.hidden - 1)
        elif tag in ('p', 'div', 'li', 'blockquote'):
            self.flush()

    def handle_data(self, data):
        if not self.hidden:
            self.parts.append(data)


def description_paragraphs(html):
    parser = ParagraphParser()
    parser.feed(html)
    parser.close()
    parser.flush()
    return parser.paragraphs


def checked_file(root, record):
    require(isinstance(record.get('bytes'), int) and not isinstance(record['bytes'], bool)
            and record['bytes'] > 0, 'Invalid EPUB size')
    require(isinstance(record.get('sha256'), str) and SHA.fullmatch(record['sha256']), 'Missing/invalid SHA-256')
    path = local_path(root, record['path'])
    require(path.stat().st_size == record['bytes'], 'EPUB byte count mismatch')
    digest = hashlib.sha256()
    with path.open('rb') as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b''):
            digest.update(chunk)
    require(digest.hexdigest() == record['sha256'], 'EPUB SHA-256 mismatch')
    return path


def package_identifier(path):
    with zipfile.ZipFile(path) as archive:
        container = ET.fromstring(archive.read('META-INF/container.xml'))
        rootfile = container.find('.//{*}rootfile')
        require(rootfile is not None, 'EPUB rootfile missing')
        opf = ET.fromstring(archive.read(safe_path(rootfile.attrib['full-path'])))
        identifier_id = opf.attrib.get('unique-identifier')
        identifiers = opf.findall('.//{http://purl.org/dc/elements/1.1/}identifier')
        identifier = next((node.text for node in identifiers if node.attrib.get('id') == identifier_id), None)
        require(bool(identifier), 'EPUB package identifier missing')
        return identifier


def validate_catalog(catalog):
    def text(value, label):
        require(isinstance(value, str) and bool(value.strip()), 'Invalid ' + label)
        return value

    def object_value(value, label):
        require(isinstance(value, dict), 'Invalid ' + label)
        return value

    def array(value, label):
        require(isinstance(value, list), 'Invalid ' + label)
        return value

    def strings(value, label, nonempty=False):
        values = array(value, label)
        require(not nonempty or bool(values), 'Empty ' + label)
        for item in values:
            text(item, label + ' member')
        return values

    object_value(catalog, 'catalog')
    require(type(catalog.get('schema_version')) is int and catalog['schema_version'] == 1, 'Unsupported schema version')
    require(catalog.get('territory') == 'US', 'Invalid catalog territory')
    text(catalog.get('catalog_version'), 'catalog version')
    categories = array(catalog.get('categories'), 'categories')
    ids = []
    for category in categories:
        object_value(category, 'category')
        ids.append(text(category.get('id'), 'category ID'))
        text(category.get('name_en'), 'category English name')
        text(category.get('name_zh'), 'category Chinese name')
    require(len(ids) == len(set(ids)), 'Duplicate category ID')
    seen = set()
    for book in array(catalog.get('books'), 'books'):
        object_value(book, 'book')
        identifier = text(book.get('id'), 'book ID')
        require(identifier.startswith('se-') and ID.fullmatch(identifier) and identifier not in seen, 'Duplicate/invalid book ID')
        seen.add(identifier)
        text(book.get('category_id'), 'category ID')
        require(book.get('category_id') in ids, 'Unknown category')
        require(book.get('visibility') in ('draft', 'published', 'hidden'), 'Invalid visibility')
        for field in ('title', 'abstract'):
            text(book.get(field), field)
        for field in ('authors', 'languages', 'description_paragraphs'):
            strings(book.get(field), field, nonempty=True)
        for field in ('translators', 'subjects'):
            strings(book.get(field), field)
        require(type(book.get('word_count')) is int and book['word_count'] >= 0, 'Invalid word count')
        require('featured_order' in book, 'Missing featured order')
        order = book['featured_order']
        require(order is None or (type(order) is int and order > 0), 'Invalid featured order')
        version = text(book.get('edition_version'), 'edition version')
        assets = object_value(book.get('assets'), 'assets')
        for name in ('epub', 'cover', 'thumbnail'):
            asset = object_value(assets.get(name), name + ' asset')
            safe_path(asset.get('path'))
        epub = assets['epub']
        text(epub.get('version'), 'EPUB version')
        require(epub.get('version') == version, 'Conflicting edition version')
        require(type(epub.get('bytes')) is int and epub['bytes'] > 0, 'Invalid EPUB size')
        require(isinstance(epub.get('sha256'), str) and SHA.fullmatch(epub['sha256']), 'Missing/invalid SHA-256')
        rights = object_value(book.get('rights'), 'rights')
        for field in ('license', 'statement', 'adaptation_notice', 'source', 'source_url'):
            text(rights.get(field), 'rights ' + field)
        require(strings(rights.get('territories'), 'territories', nonempty=True) == ['US'], 'Invalid rights territories')
        source = urlsplit(rights['source_url'])
        require(source.scheme == 'https' and bool(source.hostname) and not source.username and not source.password, 'Unsafe rights source URL')
        for edition in array(book.get('known_editions'), 'known editions'):
            object_value(edition, 'known edition')
            text(edition.get('edition_version'), 'known edition version')
            text(edition.get('package_identifier'), 'package identifier')
            require(isinstance(edition.get('sha256'), str) and SHA.fullmatch(edition['sha256']), 'Invalid known edition SHA-256')


def build_catalog(root, source=None, environment='test', publishable=False, catalog_version='2026-12-09-f1'):
    root = Path(root).resolve()
    require(environment in ('test', 'production'), 'Unknown environment')
    require(environment != 'production' or publishable, 'Production requires explicit --publishable')
    source = Path(source) if source else root / 'docs/book-catalog/catalog-us-120.json'
    catalog = json.loads(source.read_text(encoding='utf-8'))
    require(type(catalog.get('schema_version')) is int and catalog['schema_version'] == 1, 'Unsupported source schema')
    require(catalog.get('territory') == 'US', 'Unsupported territory')
    if publishable:
        require(catalog.get('publication_status') == 'published', 'Draft catalog cannot be published')
    books = []
    featured = 0
    for entry in catalog['books']:
        metadata = json.loads(local_path(root, entry['metadata_file']).read_text(encoding='utf-8'))
        require(type(metadata.get('schema_version')) is int and metadata['schema_version'] == 1, 'Unsupported metadata schema')
        require(entry['id'] == metadata['id'], 'Metadata book ID mismatch')
        identifier = entry['id']
        require(ID.fullmatch(identifier), 'Invalid book ID')
        if publishable:
            require(entry.get('publication_status') == metadata.get('publication_status') == 'published', 'Draft book cannot be published')
            require(entry['rights'].get('review_status') == metadata['rights'].get('review_status') == 'approved', 'Unreviewed rights cannot be published')
        require(entry['file'] == metadata['file'], 'Index/metadata edition mismatch')
        version = metadata['file']['build_kind']
        current = checked_file(root, metadata['file'])
        original = checked_file(root, entry['original_file'])
        local_path(root, metadata['cover']['path'])
        local_path(root, metadata['cover']['thumbnail'])
        require(entry['category'] in CATEGORIES, 'Unknown category')
        if entry.get('featured'):
            featured += 1
        # An edition must never overwrite the already deployed F1 object paths.
        edition_folders = {'lucidread-epub-f-1.0.0': 'f1', 'lucidread-epub-f-2.0.0': 'f2'}
        require(version in edition_folders, 'Unknown edition asset namespace')
        asset_root = 'books/' + identifier + '/' + edition_folders[version] + '/'
        previous_editions = []
        if version == 'lucidread-epub-f-2.0.0':
            previous = entry.get('previous_file')
            require(isinstance(previous, dict) and previous == metadata.get('previous_file'), 'Missing/mismatched previous F edition')
            require(previous.get('build_kind') == 'lucidread-epub-f-1.0.0', 'Expected previous F1 edition')
            previous_path = checked_file(root, previous)
            previous_editions.append({'edition_version': previous['build_kind'], 'sha256': previous['sha256'], 'package_identifier': package_identifier(previous_path)})
        rights = metadata['rights']
        books.append({
            'id': identifier, 'edition_version': version, 'title': metadata['title'],
            'authors': metadata['authors'], 'translators': metadata['translators'], 'languages': metadata['languages'],
            'category_id': entry['category'], 'featured_order': featured if entry.get('featured') else None,
            'word_count': metadata['word_count'], 'abstract': metadata['abstract_en'],
            'description_paragraphs': description_paragraphs(metadata['description_html_en']),
            'subjects': metadata['subjects'], 'visibility': 'published' if publishable else 'draft',
            'assets': {
                'epub': {'path': asset_root + 'book.epub', 'version': version, 'bytes': metadata['file']['bytes'], 'sha256': metadata['file']['sha256']},
                'cover': {'path': asset_root + 'cover.jpg'}, 'thumbnail': {'path': asset_root + 'cover-thumb.jpg'},
            },
            'rights': {'territories': ['US'], 'license': rights['license'], 'statement': rights['statement'],
                       'source': metadata['source']['name'], 'source_url': metadata['source']['url'],
                       'adaptation_notice': 'LucidRead F edition; original source and license retained.'},
            'known_editions': [
                {'edition_version': entry['original_file']['build_kind'], 'sha256': entry['original_file']['sha256'], 'package_identifier': package_identifier(original)},
                *previous_editions,
                {'edition_version': version, 'sha256': metadata['file']['sha256'], 'package_identifier': package_identifier(current)},
            ],
        })
    result = {'schema_version': 1, 'catalog_version': catalog_version, 'territory': 'US',
              'categories': [{'id': key, 'name_en': names[0], 'name_zh': names[1]} for key, names in CATEGORIES.items()], 'books': books}
    validate_catalog(result)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--environment', choices=['test', 'production'], default='test')
    parser.add_argument('--dry-run', action='store_true', help='Emit JSON only; exporter never uploads or writes files')
    parser.add_argument('--publishable', action='store_true')
    parser.add_argument('--source', type=Path, help='Separate explicitly reviewed release input')
    parser.add_argument('--catalog-version', default='2026-12-09-f1')
    args = parser.parse_args()
    try:
        result = build_catalog(Path(__file__).resolve().parents[2], args.source, args.environment, args.publishable, args.catalog_version)
    except (ValueError, KeyError, OSError, zipfile.BadZipFile, ET.ParseError) as error:
        parser.exit(1, 'Catalog export refused: ' + str(error) + '\n')
    json.dump(result, sys.stdout, ensure_ascii=False, indent=2)
    sys.stdout.write('\n')


if __name__ == '__main__':
    main()

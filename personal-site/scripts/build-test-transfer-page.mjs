import {readFile, writeFile} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';

const root = new URL('../', import.meta.url);
export function buildTestTransferPage(source) {
  const replacements = [
    ['<body>', '<body data-transfer-environment="test">'],
    ['<meta name="robots" content="index, follow, max-image-preview:large" />',
      '<meta name="robots" content="noindex, nofollow, noarchive" />'],
    ['<title data-i18n="transfer.metaTitle">', '<title data-i18n="transfer.test.metaTitle">'],
    ['<link rel="stylesheet" href="css/app.css" />',
      '<link rel="stylesheet" href="css/app.css" />\n  <link rel="stylesheet" href="css/transfer-test.css" />'],
    ['  <!-- ===================== Page hero ===================== -->',
      '  <aside class="transfer-test-banner" role="note" aria-labelledby="transfer-test-label">\n'
      + '    <div class="container">\n'
      + '      <strong id="transfer-test-label" data-i18n="transfer.test.label">Test environment</strong>\n'
      + '      <p data-i18n="transfer.test.notice">For the LucidRead test app only. Production transfer codes will not work here.</p>\n'
      + '    </div>\n  </aside>\n\n  <!-- ===================== Page hero ===================== -->'],
  ];
  let html = source;
  for (const [from, to] of replacements) {
    if (!html.includes(from)) throw new Error('transfer_template_changed');
    html = html.replace(from, to);
  }
  return html.replaceAll('https://wildgrassx.com/transfer', 'https://wildgrassx.com/transfer-test')
    .replace('LucidRead Transfer — Send EPUB & TXT Books to iPhone by Code</title>', 'LucidRead Test Transfer</title>');
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const html = buildTestTransferPage(await readFile(new URL('transfer.html', root), 'utf8'));
  await writeFile(new URL('transfer-test.html', root), html);
  console.log('Built isolated test transfer page.');
}

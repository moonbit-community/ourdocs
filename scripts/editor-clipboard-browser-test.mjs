import assert from 'node:assert/strict';
import { mkdir, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, webkit } from 'playwright';
import { chooseBlockType, openBlockActions } from './editor-test-actions.mjs';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const compatibility = process.env.OURDOCS_EDITOR_POLYFILL === '1';
const browser = await ({ chromium, webkit }[engine]).launch({ headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
const context = await browser.newContext({ viewport: { width: 1440, height: 1100 }, reducedMotion: 'reduce' });
if (compatibility) await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const page = await context.newPage();
const errors = [];
page.on('pageerror', error => errors.push(error.message));
const left = page.locator('[data-editor-panel="editor.left"]');
const surface = panel => panel.locator('.blocks-surface');
const url = process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501';
const output = resolve('.preview/editor-clipboard-' + engine + (compatibility ? '-fallback' : ''));
await mkdir(output, { recursive: true });
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const frames = p => p.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
async function ready(p) {
  await p.goto(url);
  await p.waitForFunction(() => {
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    return manager?.entries.size === 2 && [...manager.entries.values()].every(entry => entry.element);
  });
  await frames(p);
}
async function reset(text = '', p = page) {
  await ready(p);
  const panel = p.locator('[data-editor-panel="editor.left"]');
  await surface(panel).focus(); await frames(p);
  await p.keyboard.press('ControlOrMeta+a'); await p.keyboard.press('Backspace');
  if (text) await p.keyboard.insertText(text);
  await p.keyboard.press('ControlOrMeta+a');
  await chooseBlockType(panel, 'paragraph');
  await frames(p);
}
async function select(index, offset = 0, last = index, end = offset, panel = left) {
  await surface(panel).evaluate((element, [index, offset, last, end]) => {
    element.focus({ preventScroll: true });
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: entry.state.leaves[index].start + offset, focus: entry.state.leaves[last].start + end }));
  }, [index, offset, last, end]);
  await frames(panel.page());
}
async function paste(data, panel = left, plain = false) {
  await surface(panel).evaluate((element, { data, plain }) => {
    const transfer = new DataTransfer();
    for (const [type, value] of Object.entries(data)) transfer.setData(type, value);
    if (plain) element.dispatchEvent(new KeyboardEvent('keydown', { key: 'v', code: 'KeyV', ctrlKey: true, shiftKey: true, bubbles: true }));
    const event = new Event('paste', { bubbles: true, cancelable: true });
    Object.defineProperty(event, 'clipboardData', { value: transfer });
    element.dispatchEvent(event);
    if (plain) element.dispatchEvent(new KeyboardEvent('keyup', { key: 'v', bubbles: true }));
  }, { data, plain });
  await frames(panel.page());
}
async function copy(cut = false) {
  return surface(left).evaluate((element, cut) => {
    const transfer = new DataTransfer();
    const event = new Event(cut ? 'cut' : 'copy', { bubbles: true, cancelable: true });
    Object.defineProperty(event, 'clipboardData', { value: transfer });
    element.dispatchEvent(event);
    return Object.fromEntries([...transfer.types].map(type => [type, transfer.getData(type)]));
  }, cut);
}
async function text(panel = left) {
  return surface(panel).locator('[data-block-id]').evaluateAll(nodes => nodes.map(node => node.textContent.replace(/\n/g, '\u2028')).join('\n'));
}
const pasteOptions = () => left.locator('[data-paste-options]');
async function caretInView(panel = left) {
  return surface(panel).evaluate(element => {
    const caret = element.parentElement.querySelector('[data-blocks-caret]');
    const rect = caret.getBoundingClientRect();
    const pane = element.closest('[data-editor-scrollport]')?.getBoundingClientRect();
    return !caret.hidden && rect.height > 0 && rect.top >= Math.max(0, pane?.top ?? 0) &&
      rect.bottom <= Math.min(innerHeight, pane?.bottom ?? innerHeight) + 1;
  });
}
async function converged() {
  await page.waitForFunction(() => {
    const surfaces = [...document.querySelectorAll('.blocks-surface')];
    const content = surface => {
      const clone = surface.cloneNode(true);
      for (const node of clone.querySelectorAll('[style]')) node.removeAttribute('style');
      // A caret hint is local UI; document structure and inline content still
      // have to agree on both peers.
      for (const node of clone.querySelectorAll('[data-paragraph-placeholder]')) node.removeAttribute('data-paragraph-placeholder');
      return clone.innerHTML;
    };
    return surfaces.length === 2 && content(surfaces[0]) === content(surfaces[1]);
  });
}
const fixture = '<h2>Shared <strong>plan</strong></h2><ol><li>First<ul><li><em>讨论 👩🏽‍💻</em></li></ul></li><li><a href="https://example.org">Next</a></li></ol><blockquote><p><code>keep  spaces</code><br>next line</p></blockquote><p><br></p>';
try {
  await reset('beforeAFTER'); await select(0, 6);
  await paste({ 'text/html': '<span><b><ol><li>Wrapped item</li></ol></b></span>' });
  check(await text() === 'before\nWrapped item\nAFTER' && await surface(left).locator('ol > li').count() === 1,
    'a list inside foreign inline wrappers retains its closed block boundary');
  await reset();
  await paste({ 'text/html': '<table><tr><td><ul><li>Alpha</li><li><strong>Beta</strong></li></ul><p>After list</p></td><td><blockquote><p>Quoted cell</p></blockquote></td></tr></table>' });
  check(await text() === 'Alpha\nBeta\nAfter list\nQuoted cell' && await surface(left).locator('strong').textContent() === 'Beta',
    'native table import retains nested list quote and paragraph text in cell order');
  check(await surface(left).locator('[data-table-content]').count()===1&&await surface(left).locator('[data-table-cell]').count()===2,
    'HTML table import preserves its rectangular cell structure');
  await reset();
  const feishuHtml = '<meta charset="utf-8"><div data-lark-html-role="root" data-docx-has-block-data="true">' +
    '<ul class="list-bullet1"><li data-list="bullet"><div>Parent</div><ul class="list-bullet2"><div class="ace-line">&nbsp;&nbsp;<strong>Owned paragraph</strong></div><li data-list="bullet"><div>Child item</div></li></ul></li><li data-list="bullet"><div>Sibling item</div></li></ul>' +
    '<ul class="list-check1"><li data-list="done"><div>Checked from Feishu</div></li><li data-list="check"><div>Unchecked from Feishu</div></li></ul>' +
    '<table class="ace-table" data-ace-table-col-widths="186;142"><colgroup><col width="186"><col></colgroup><tbody><tr><td colspan="2" style="text-align:center;vertical-align:middle"><h4>Cell heading</h4><pre><code data-lark-language="JavaScript"><div>let x = 1;\n  x++;</div></code></pre></td></tr><tr><td>Alpha</td><td>Beta</td></tr></tbody></table>' +
    '</div><span data-lark-record-data="private source data">Ignored source data</span>';
  await paste({ 'text/html': feishuHtml });
  const owned = surface(left).locator('li > [data-list-content]');
  check(await owned.locator('strong').textContent() === 'Owned paragraph' &&
    await surface(left).locator('ul > li > ul > li').textContent() === 'Child item',
    'Feishu list content keeps its owner, formatting and nested list');
  check(await surface(left).locator('[data-todo-checkbox]').first().isChecked() &&
    !(await surface(left).locator('[data-todo-checkbox]').last().isChecked()),
    'Feishu checked and unchecked items paste as native tasks');
  const importedTable = surface(left).locator('[data-table-content]');
  check(await importedTable.locator('col').evaluateAll(cols => cols.map(col => col.style.width).join('|')) === '186px|142px' &&
    await importedTable.locator('td[colspan="2"] h4').textContent() === 'Cell heading' &&
    await importedTable.locator('.blocks-code-block').textContent() === 'let x = 1;\n  x++;' &&
    !(await text()).includes('Ignored source data'), 'Feishu table columns, merge, and rich cell content survive paste without source records');
  const feishuPeer = surface(page.locator('[data-editor-panel="editor.right"]'));
  await feishuPeer.locator('td[colspan="2"] h4').getByText('Cell heading').waitFor();
  check(await feishuPeer.locator('[data-list-content] strong').textContent() === 'Owned paragraph' &&
    await feishuPeer.locator('[data-todo-checkbox]').first().isChecked(),
    'pasted Feishu list content and task state converge on the second editor');
  await reset('left|right');
  await select(0, 4, 0, 5);
  const feishuCombination = [
    '<div data-lark-html-role="root">',
    '<h2><strong>Release <span style="color:#d83931;background-color:#ffe928"><u>plan</u></span></strong></h2>',
    '<blockquote><ol><li data-list="number"><div>Parent item</div><ol>',
    '<div class="ace-line">&nbsp;&nbsp;<em>Owned notes</em></div>',
    '<table class="ace-table" data-ace-table-col-widths="160;120"><tbody>',
    '<tr><td colspan="2" style="text-align:center;vertical-align:middle"><h3>Cell heading</h3>',
    '<ul><li data-list="done"><div>Done <a href="https://example.org/">review</a></div></li>',
    '<li data-list="check"><div>Pending <code>deploy()</code></div></li></ul>',
    '<blockquote><p>First line<br>second line</p></blockquote>',
    '<pre><code data-lark-language="JavaScript">const x = 1;\n  x++;</code></pre>',
    '<hr><p>End of cell</p></td></tr>',
    '<tr><td><table><tr><td>Nested cell</td></tr></table></td><td>Neighbor</td></tr>',
    '</tbody></table><li data-list="number"><div>Nested item</div></li>',
    '</ol></li></ol></blockquote><p>After the quote</p></div>',
  ].join('');
  await paste({ 'text/html': feishuCombination, 'text/plain': 'Incorrect plain fallback' });
  const combined = surface(left);
  const combinedCell = combined.locator('blockquote ol > li > [data-list-content] td[colspan="2"]');
  check(await combined.locator('h2 .blocks-underline').evaluate(node =>
    node.textContent === 'plan' && !!node.querySelector('strong') &&
    !!node.closest('[data-text-color="red"]') && !!node.closest('[data-background-color="yellow"]')),
    'mixed Feishu paste keeps nested emphasis, foreground and highlight in a heading');
  const combinedOrder = await combinedCell.evaluate(cell =>
    [...cell.querySelectorAll('[data-block-id]')].map(block =>
      block.matches('[data-block-atomic="divider"]') ? 'divider' : block.textContent.trim()));
  check(combinedOrder.join('|') === 'Cell heading|Done review|Pending deploy()|First line\nsecond line|const x = 1;\n  x++;|divider|End of cell' &&
    await combinedCell.locator('a').getAttribute('href') === 'https://example.org/' &&
    await combinedCell.locator('code').first().textContent() === 'deploy()' &&
    await combinedCell.locator('[data-todo-checkbox]').first().isChecked() &&
    !(await combinedCell.locator('[data-todo-checkbox]').last().isChecked()),
    'merged Feishu cell keeps child order, task states, links, code, quote and divider');
  check(await combinedCell.evaluate(cell => cell.style.textAlign === 'center' && cell.style.verticalAlign === 'middle') &&
    await combined.locator('blockquote ol > li > [data-list-content] td td').textContent() === 'Nested cell' &&
    await combined.locator('blockquote ol > li > ol > li').textContent() === 'Nested item' &&
    (await text()).startsWith('left\nRelease plan\n') &&
    (await text()).endsWith('After the quote\nright'),
    'nested tables and list content keep their owners and the selection keeps surrounding prose');
  await page.keyboard.press('ControlOrMeta+z');
  await frames(page);
  check(await text() === 'left|right', 'one undo restores the selection replaced by a mixed Feishu paste');
  await select(0, 0, 0, 'left|right'.length);
  await paste({ 'text/html': '<div data-lark-html-role="root"><ul><li data-list="bullet"><div>Owner</div><ul>' +
    '<div>Before child</div><li data-list="done"><div>Child task</div></li><div><em>After child</em></div>' +
    '</ul></li></ul></div>' });
  check(await text() === 'Owner\nBefore child\nChild task\nAfter child' &&
    await combined.locator('li > [data-list-content] [data-todo-checkbox]').isChecked() &&
    await combined.locator('li > [data-list-content] em').textContent() === 'After child',
    'a task between two blocks in Feishu list content keeps its order and owner');
  await reset();
  const feishuHighlights = [
    ['lightGray', 'rgb(242,243,245)'],
    ['lightRed', 'rgb(251,191,188)'],
    ['lightOrange', 'rgba(254,212,164,0.8)'],
    ['lightYellow', 'rgba(255,246,122,0.8)'],
    ['lightGreen', 'rgba(183,237,177,0.8)'],
    ['lightBlue', 'rgba(186,206,253,0.7)'],
    ['lightPurple', 'rgba(205,178,250,0.7)'],
    ['gray', 'rgba(222,224,227,0.8)'],
    ['darkGray', 'rgb(187,191,196)'],
    ['red', 'rgb(247,105,100)'],
    ['orange', 'rgb(255,165,61)'],
    ['yellow', 'rgb(255,233,40)'],
    ['green', 'rgb(98,210,86)'],
    ['blue', 'rgba(78,131,253,0.55)'],
    ['purple', 'rgba(147,90,246,0.55)'],
  ];
  await paste({ 'text/html': '<div data-lark-html-role="root"><p>' +
    feishuHighlights.map(([key, css]) => '<span style="background-color:' + css + '">' + key + '</span>').join(' ') +
    '</p></div>' });
  const importedHighlights = () => surface(left).locator('[data-background-color]').evaluateAll(nodes =>
    nodes.map(node => [node.getAttribute('data-background-color'), node.textContent]));
  const expectedHighlights = feishuHighlights.map(([key]) => [key, key]);
  check(JSON.stringify(await importedHighlights()) === JSON.stringify(expectedHighlights),
    'all 15 native Feishu background colors import with the correct semantic keys');
  await select(0, 0, 0, expectedHighlights.map(([key]) => key).join(' ').length);
  const highlightCopy = (await copy())['text/html'];
  const exportedHighlights = await page.evaluate(html => {
    const template = document.createElement('template');
    template.innerHTML = html;
    return [...template.content.querySelectorAll('[data-ourdocs-background-color]')].map(node =>
      [node.getAttribute('data-ourdocs-background-color'), node.style.backgroundColor.replaceAll(' ', '')]);
  }, highlightCopy);
  check(JSON.stringify(exportedHighlights) === JSON.stringify(feishuHighlights),
    'clipboard HTML writes all 15 Feishu CSS values along with OurDocs color keys');
  await writeFile(resolve(output, 'copy-feishu-highlights.html'), highlightCopy);
  await reset();
  await paste({ 'text/html': highlightCopy.replaceAll(/ data-ourdocs-background-color="[^"]*"/g, '') });
  check(JSON.stringify(await importedHighlights()) === JSON.stringify(expectedHighlights),
    'all 15 backgrounds survive an HTML-only round trip with the semantic keys removed');
  await reset();
  // Word desktop retains list definitions outside the selected HTML.
  const word = [
    '<html xmlns:w="urn:schemas-microsoft-com:office:word"><head><style>',
    '@list l3:level1 {mso-level-number-format:decimal;}',
    '@list l3:level2 {mso-level-number-format:bullet;}',
    '</style></head><body><div class="WordSection1"><p>Outside the selection</p>',
    '<!--StartFragment--><h2><b>Office plan</b></h2>',
    '<p class="MsoListParagraphCxSpFirst" style="mso-list:l3 level1 lfo2">',
    '<![if !supportLists]><span><span style="mso-list:Ignore">1.&nbsp;</span></span><![endif]>',
    '<a href="https://example.org/">List owner</a><o:p>&nbsp;</o:p></p>',
    '<p class="MsoListParagraphCxSpMiddle" style="mso-list:l3 level2 lfo2;margin-left:36pt">',
    '<!--[if !supportLists]><span style="mso-list:Ignore">•</span><![endif]--><em>Nested bullet</em></p>',
    '<p class="MsoListParagraphCxSpMiddle"><span style="mso-highlight:yellow"><u>Owned continuation</u></span></p>',
    '<p class="MsoListParagraphCxSpLast" style="mso-list:l3 level1 lfo2">Second item</p>',
    '<table class="MsoTableGrid" style="width:360pt"><tr><th colspan="2" valign="middle"><p align="center">Merged title</p></th></tr>',
    '<tr><td width="60%"><p><b>Cell text</b><br>Soft line</p></td>',
    '<td width="40%"><p style="mso-list:l3 level1 lfo4"><span style="mso-list:Ignore">1.&nbsp;</span>Table list</p></td></tr></table>',
    '<!--EndFragment--><p>Also outside</p></div></body></html>',
  ].join('');
  await paste({ 'text/html': word, 'text/plain': 'Incorrect plain fallback' });
  const office = surface(left);
  const officeOwner = office.locator(':scope > ol > li').first();
  check(await office.locator('h2 strong').textContent() === 'Office plan' &&
    await officeOwner.locator('a').textContent() === 'List owner' &&
    await officeOwner.locator('[data-list-content] ul em').textContent() === 'Nested bullet' &&
    await officeOwner.locator('[data-list-content] [data-background-color="yellow"] .blocks-underline').textContent() === 'Owned continuation' &&
    (await text()).startsWith('Office plan\nList owner\nNested bullet\nOwned continuation\nSecond item\n') &&
    !(await text()).includes('outside'), 'Word fragment boundaries, styled list items and continuations keep their order');
  const officeTable = office.locator('[data-table-content]');
  check(await officeTable.locator('col').evaluateAll(cols => cols.map(col => col.style.width).join('|')) === '288px|192px' &&
    await officeTable.locator('th[colspan="2"]').evaluate(cell => cell.style.textAlign === 'center' && cell.style.verticalAlign === 'middle') &&
    (await text()).includes('Cell text\u2028Soft line\nTable list') &&
    await officeTable.locator('td ol > li').textContent() === 'Table list',
    'Word merges, percentage widths, alignment, soft breaks and lists paste as editable table content');
  await officeTable.locator('td ol > li').click();
  await page.keyboard.press('ControlOrMeta+a');
  const officeExport = (await copy())['text/html'];
  const externalTable = await page.evaluate(html => {
    const template = document.createElement('template');
    template.innerHTML = html;
    const table = template.content.querySelector('table');
    return {
      widths: [...table.querySelectorAll('col')].map(col => col.getAttribute('width')),
      header: table.rows[0].cells[0].outerHTML,
      list: table.rows[1].cells[1].querySelector('ol > li').textContent,
    };
  }, officeExport);
  check(externalTable.widths.join('|') === '288|192' && externalTable.list === 'Table list' &&
    externalTable.header.includes('colspan="2"') && externalTable.header.includes('text-align:center') &&
    externalTable.header.includes('border:1px solid'), 'copy supplies standard table widths, merges, borders, alignment and list markup');
  await writeFile(resolve(output, 'copy-office-table.html'), officeExport);
  await reset();
  await paste({ 'text/html': '<b id="docs-internal-guid-example" style="font-weight:normal">' +
    '<h2>Web document</h2><p><span>Plain text</span> <span style="font-weight:700">bold</span> ' +
    '<i>italic <span style="font-style:normal">upright</span></i></p></b>' });
  check(await office.locator('h2 strong').count() === 0 &&
    await office.locator('p strong').allTextContents().then(parts => parts.join()) === 'bold' &&
    await office.locator('p em').allTextContents().then(parts => parts.join().trim()) === 'italic',
    'Google Docs wrappers and explicit normal CSS keep emphasis limited to the formatted text');
  await reset();
  await paste({ 'text/html': '<table><tr><td><p>Outer before</p><table><colgroup><col data-ourdocs-column-width="210"><col></colgroup><tr><th colspan="2">Inner header</th></tr><tr><td><blockquote><p>Inner quote</p></blockquote></td><td><ul><li>Inner list</li></ul></td></tr></table><p>Outer after</p></td></tr></table><p>Outside</p>' });
  await surface(left).locator(':scope > p').last().click();
  await page.keyboard.press('ControlOrMeta+a');
  const nestedHtml = (await copy())['text/html'];
  check(nestedHtml.includes('<table class="ace-table">') &&
    nestedHtml.includes('<blockquote data-ourdocs-nested-part="tr">') &&
    nestedHtml.indexOf('Outer before') < nestedHtml.indexOf('Inner quote') &&
    nestedHtml.indexOf('Inner list') < nestedHtml.indexOf('Outer after'),
    'nested tables export readable row groups in cell order for external paste');
  await writeFile(resolve(output, 'copy-nested-table.html'), nestedHtml);
  await reset();
  await paste({ 'text/html': nestedHtml });
  const nestedTable = surface(left).locator('[data-table-cell] [data-table-content]');
  check(await nestedTable.count()===1 &&
    await nestedTable.locator('th[colspan="2"]').textContent()==='Inner header' &&
    await nestedTable.locator('col').first().evaluate(col=>col.style.width)==='210px' &&
    await nestedTable.locator('td blockquote').textContent()==='Inner quote' &&
    (await nestedTable.locator('td li').textContent())?.trim()==='Inner list',
    'HTML-only paste restores the nested grid, spans, column widths, and rich cell content');
  await reset();
  await paste({ 'text/html': '<ol>\n<li>Parent\n  <ul><li>Child</li></ul>\n</li>\n<li>Next</li>\n</ol>' });
  check((await text()).split('\n').map(line => line.trimEnd()).join('\n') === 'Parent\nChild\nNext' && await surface(left).locator('[data-block-id]').count() === 3,
    'HTML indentation around a nested list does not become a phantom paragraph');
  await reset();
  await paste({ 'text/html': fixture, 'text/plain': 'WRONG fallback' });
  assert.equal(await text(), 'Shared plan\nFirst\n讨论 👩🏽‍💻\nNext\nkeep  spaces\u2028next line\n', 'HTML imports text soft breaks and empty paragraphs'); assertions++;
  check(await surface(left).locator('h2 strong').textContent() === 'plan', 'headings and bold runs survive HTML import');
  check(await surface(left).locator('ol > li > ul > li em').textContent() === '讨论 👩🏽‍💻', 'nested mixed lists preserve CJK emoji and italic marks');
  check(await surface(left).locator('a').getAttribute('href') === 'https://example.org', 'safe links survive HTML import');
  check(await surface(left).locator('blockquote code').textContent() === 'keep  spaces', 'quotes and code runs survive HTML import');
  const softRows = await surface(left).locator('blockquote [data-block-id]').evaluate(block => {
    const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT);
    const rects = [];
    while (walker.nextNode()) {
      const node = walker.currentNode;
      for (let i = 0; i < node.length; i++) {
        if (node.data[i] === '\n') continue;
        const range = document.createRange(); range.setStart(node, i); range.setEnd(node, i + 1);
        rects.push(...[...range.getClientRects()].filter(rect => rect.width > 0).map(rect => rect.top));
      }
    }
    return Math.max(...rects) - Math.min(...rects);
  });
  check(softRows > 15, 'imported BR renders as two actual visual lines inside one block');
  await converged(); check(true, 'structured paste converges on the other replica');
  const sourceText = await text();
  await surface(left).focus(); await page.keyboard.press('ControlOrMeta+a');
  const copied = await copy();
  check(copied['application/x-ourdocs-fragment+json']?.includes('"version":1'), 'copy supplies a versioned independent fragment');
  check(copied['text/html'].includes('<ol') && copied['text/html'].includes('<blockquote>'), 'copy supplies semantic HTML for other applications');
  check(copied['text/plain'].includes('1. First\n  - 讨论') && copied['text/plain'].includes('2. Next'), 'plain text export includes readable list markers and nesting');
  await page.keyboard.press('ControlOrMeta+z'); await frames(page);
  check(await text() === '', 'one undo removes the complete paste');
  await page.keyboard.press('ControlOrMeta+Shift+z'); await frames(page);
  check(await text() === sourceText, 'redo restores all text and structure');
  await reset(); await paste(copied);
  check(await text() === sourceText, 'internal clipboard roundtrip retains blank paragraphs and soft breaks');
  await converged();
  await reset(); await paste({ 'text/html': copied['text/html'], 'text/plain': copied['text/plain'] });
  check(await text() === sourceText && await surface(left).locator('ol > li > ul > li').count() === 1, 'HTML-only roundtrip retains nesting when custom MIME is stripped');
  await select(0, 7, 0, 11);
  const inline = await copy();
  await reset('AB'); await select(0, 1); await paste(inline);
  check(await text() === 'AplanB' && await surface(left).locator('p strong').textContent() === 'plan', 'partial rich selection pastes inline in the target paragraph');
  check(await surface(left).locator('[data-block-id]').count() === 1, 'inline paste does not create spurious blocks');
  await reset('beforeAFTER'); await select(0, 6);
  await paste({ 'text/html': '<ol><li><strong>One</strong><ul><li>Two</li></ul></li></ol>', 'text/plain': 'One\nTwo' });
  check(await text() === 'before\nOne\nTwo\nAFTER', 'closed list paste preserves both surrounding paragraph fragments');
  const focus = await surface(left).evaluate(element => document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state.focus);
  check(focus === 'before\nOne\nTwo'.length, 'paste caret lands after the fragment and before the surviving suffix');
  await converged();
  await reset('prefix'); await select(0, 6);
  await paste({ 'application/x-ourdocs-fragment+json': '{invalid', 'text/html': '<em>HTML fallback</em>', 'text/plain': 'WRONG' });
  check(await text() === 'prefixHTML fallback' && await surface(left).locator('em').count() === 1, 'invalid internal JSON falls back to valid inline HTML');
  await paste({ 'application/x-ourdocs-fragment+json': JSON.stringify({ version: 999 }), 'text/html': '<script>window.clipboardAttack=1</script>', 'text/plain': ' plain fallback' });
  check((await text()).endsWith(' plain fallback'), 'unsupported formats fall back without deleting selected content');
  await reset();
  await paste({ 'text/html': '<p onclick="window.clipboardAttack=1">Safe <a href="javascript:window.clipboardAttack=1">bad link</a><script>window.clipboardAttack=1</script><iframe src="https://example.invalid/"></iframe><img src="https://example.invalid/image" alt="image alt"></p>' });
  check(await text() === 'Safe bad linkimage alt', 'unsupported executable elements are discarded while readable image alt text remains');
  check(await surface(left).locator('a,script,iframe,img,[onclick]').count() === 0 && await page.evaluate(() => window.clipboardAttack === undefined), 'HTML is converted to domain content instead of being mounted');
  await reset();
  await paste({ 'text/html': '<table><tr><td>A</td><td><strong>B</strong></td></tr><tr><td>C</td><td>D</td></tr></table>' });
  check(await text() === 'A\nB\nC\nD'&&await surface(left).locator('[data-table-cell]').count()===4, 'native tables retain readable rows and cells');
  await reset();
  await paste({'text/html':'<table><tr><td rowspan="2" colspan="2"><p>Merged</p></td><td>Right</td></tr><tr><td>Bottom</td></tr></table>'});
  check(await surface(left).locator('[data-table-cell]').count()===3&&await surface(left).locator('[data-table-cell]').first().getAttribute('rowspan')==='2','HTML import preserves merged grid spans and content');
  await reset('one'); await select(0, 3); await page.keyboard.press('Shift+Enter'); await frames(page);
  const softCaret = await surface(left).evaluate(element => {
    const block = element.querySelector('[data-block-id]');
    const text = document.createTreeWalker(block, NodeFilter.SHOW_TEXT).nextNode();
    const range = document.createRange(); range.setStart(text, 0); range.setEnd(text, 1);
    const first = range.getBoundingClientRect();
    const caret = element.parentElement.querySelector('[data-blocks-caret]').getBoundingClientRect();
    return { difference: caret.top - first.top, height: caret.height, text: block.textContent,
      count: element.querySelectorAll('[data-block-id]').length };
  });
  check(softCaret.text === 'one\n' && softCaret.count === 1 && softCaret.difference > 15 && softCaret.height > 10, 'a trailing soft break exposes an empty visual row and places the caret on it: ' + JSON.stringify(softCaret));
  await page.keyboard.insertText('two'); await frames(page);
  check(await text() === 'one\u2028two', 'typing after a soft break stays in the same logical block');
  await reset('X'); await select(0, 1); await page.keyboard.press('Shift+Enter');
  await select(0, 0, 0, 1); await page.keyboard.press('Backspace');
  await select(0, 0, 0, 1);
  const blankLine = await copy();
  await reset(); await paste({ 'text/html': blankLine['text/html'] });
  check(await text() === '\u2028', 'HTML-only roundtrip distinguishes an explicit blank soft line from an empty paragraph');
  await reset(); await paste({ 'text/html': '<h2><br></h2><p>tail</p>' });
  await surface(left).focus(); await page.keyboard.press('ControlOrMeta+a');
  const emptyHeading = await copy();
  await reset(); await paste({ 'text/html': emptyHeading['text/html'] });
  check(await text() === '\ntail' && await surface(left).locator('h2').textContent() === '', 'HTML-only roundtrip retains an empty heading without adding a soft line');
  await reset();
  await paste({ 'text/html': '<b id="docs-internal-guid"><p>Wrapped <i>paragraph</i></p><ol><li>Parent<span><div><ul><li>Child</li></ul></div></span>Tail</li></ol></b>' });
  check(await text() === 'Wrapped paragraph\nParent\nChild\nTail' && await surface(left).locator('ol > li > ul > li').count() === 1, 'foreign document wrappers preserve block structure and text order around nested lists');
  check(await surface(left).locator('p em strong').textContent() === 'paragraph', 'inherited marks survive wrappers around block content');
  await reset();
  await paste({ 'text/html': '<h2></h2><p>one<br>two</p><p></p><pre>  code\nline</pre><table><tr><td></td><td>cell</td></tr></table>' });
  check(await text() === '\none\u2028two\n\n  code\u2028line\n\ncell', 'empty headings paragraphs preformatted whitespace and empty table cells retain their boundaries');
  await reset(); await paste({ 'text/html': fixture, 'text/plain': 'plain only' }, left, true);
  check(await text() === 'plain only' && await surface(left).locator('ol,strong').count() === 0, 'paste as plain text bypasses both rich formats');
  await reset();
  const ordinaryText = 'Use snake_case_name, issue #42, and x * y.';
  await paste({ 'text/plain': ordinaryText });
  check(await pasteOptions().count() === 0 && await text() === ordinaryText,
    'ordinary punctuation and identifiers do not offer Markdown interpretation');
  await reset();
  await paste({ 'text/plain': 'A long wrapped paragraph with no Markdown syntax '.repeat(180).trimEnd() });
  check(await caretInView(), 'pasting a tall paragraph scrolls its last visual line into view');
  await reset();
  const longMarkdown = '# A heading\n' + '\n'.repeat(65) + '**The end**';
  await paste({ 'text/plain': longMarkdown });
  check(await caretInView() && await pasteOptions().isVisible(),
    'a long default paste reveals the caret and its paste options');
  await pasteOptions().getByRole('button', { name: 'Paste as Markdown' }).click();
  await frames(page);
  check(await surface(left).locator('strong').textContent() === 'The end' && await caretInView(),
    'the caret stays visible when choosing Markdown moves it back up the document');
  await reset();
  await paste({ 'text/plain': '# A title\n- one\n- **two**' });
  await pasteOptions().waitFor();
  check(await surface(left).locator('h1').count() === 0 && await text() === '# A title\n- one\n- **two**',
    'Markdown candidates appear after the default literal paste');
  await pasteOptions().getByRole('button', { name: 'Paste as Markdown' }).click();
  await frames(page);
  check(await text() === 'A title\none\ntwo' && await surface(left).locator('h1').count() === 1 &&
    await surface(left).locator('ul > li').count() === 2 && await surface(left).locator('strong').textContent() === 'two',
    'Markdown choice replaces the default paste with parsed structure and marks');
  await page.keyboard.press('ControlOrMeta+z'); await frames(page);
  check(await text() === '', 'one undo restores the content from before choosing Markdown');
  await reset();
  await paste({ 'text/html': '<p><strong>formatted</strong></p>', 'text/plain': 'formatted' });
  await pasteOptions().waitFor();
  await pasteOptions().getByRole('button', { name: 'Paste as plain text' }).click();
  await frames(page);
  check(await text() === 'formatted' && await surface(left).locator('strong').count() === 0,
    'plain-text choice replaces rich pasted content and strips formatting');
  await page.keyboard.press('ControlOrMeta+z'); await frames(page);
  check(await text() === '', 'one undo restores content from before choosing plain text');
  await reset('left replace right'); await select(0, 5, 0, 12);
  await paste({ 'text/plain': '**bold**' });
  await pasteOptions().waitFor();
  await pasteOptions().getByRole('button', { name: 'Paste as Markdown' }).click();
  await frames(page);
  check(await text() === 'left bold right' && await surface(left).locator('strong').textContent() === 'bold',
    'inline Markdown replaces the original selection without changing surrounding text');
  check(await surface(left).evaluate(element => document.activeElement === element),
    'choosing a paste format returns focus to the editor');
  await page.keyboard.press('ControlOrMeta+z'); await frames(page);
  check(await text() === 'left replace right', 'undo restores the original selected text');
  await reset();
  const rawHtmlMarkdown = '**bold**\n\n<div>keep this text</div>\n\nDone';
  await paste({ 'text/plain': rawHtmlMarkdown });
  check(await pasteOptions().count() === 0 && await text() === rawHtmlMarkdown,
    'Markdown choice is suppressed when conversion would drop raw HTML blocks');
  await reset();
  await paste({ 'text/plain': '- parent\n- child' });
  await pasteOptions().waitFor();
  await pasteOptions().getByRole('button', { name: 'Paste as Markdown' }).click();
  await frames(page);
  await select(1, (await text()).split('\n')[1].length);
  await paste({ 'text/plain': '**nested**' });
  await pasteOptions().waitFor();
  await page.keyboard.press('Tab');
  await frames(page);
  check(await surface(left).locator('ul > li > ul > li').count() === 1 &&
    (await text()).includes('child**nested**') && await pasteOptions().count() === 0,
    'Tab indents the current list item while its paste options are open');
  await reset();
  await paste({ 'text/html': '<table><tr><td>Cell</td><td>Next</td></tr></table>' });
  await select(0, 4);
  await paste({ 'text/plain': '**cell**' });
  await pasteOptions().waitFor();
  await page.keyboard.press('Tab');
  await frames(page);
  check(await pasteOptions().count() === 0 && await surface(left).evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const leaf = entry.state.leaves.find(leaf => leaf.start === entry.state.focus);
    return leaf?.text === 'Next';
  }), 'Tab keeps its table-cell navigation command while paste options are open');
  await reset();
  await paste({ 'text/plain': '# A title\n- one' });
  await pasteOptions().waitFor();
  await page.keyboard.press('Tab');
  const invalidatedMenu = pasteOptions();
  await surface(page.locator('[data-editor-panel="editor.right"]')).evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const leaf = entry.state.leaves.at(-1);
    const offset = leaf.start + leaf.text.length;
    const text = ' remote';
    entry.callback(JSON.stringify({ kind: 'text', start: offset, end: offset, text, anchor: offset + text.length, focus: offset + text.length }));
  });
  await converged();
  await invalidatedMenu.waitFor({ state: 'hidden' });
  await frames(page);
  check(await surface(left).evaluate(element => document.activeElement === element),
    'closing invalid paste options returns keyboard focus to the editor');
  await reset('left replace right'); await select(0, 18);
  await paste({ 'text/plain': ' **literal**' });
  await pasteOptions().waitFor();
  await page.keyboard.press('Escape'); await frames(page);
  check(await pasteOptions().count() === 0 && await text() === 'left replace right **literal**',
    'Escape dismisses paste options and preserves the literal paste');
  await reset();
  await paste({ 'text/plain': '1. first\n2. second' });
  await pasteOptions().waitFor();
  await page.keyboard.press('Tab');
  check(await pasteOptions().getByRole('button', { name: 'Paste as Markdown' }).evaluate(button => document.activeElement === button),
    'Tab moves focus from the editor into the paste options');
  await page.keyboard.press('Enter');
  await frames(page);
  check(await surface(left).locator('ol > li').count() === 2 && await text() === 'first\nsecond',
    'ordered-list prefixes trigger a Markdown paste option');
  await reset('-'); await select(0, 1); await paste({ 'text/plain': ' ' });
  check(await text() === '- ' && await surface(left).locator('ul').count() === 0, 'plain paste does not trigger a typed Markdown shortcut');
  await reset('Alpha\nBeta\nGamma'); await select(2, 2, 0, 2);
  await paste({ 'text/html': '<strong>replaced</strong>' });
  check(await text() === 'Alreplacedmma', 'backward cross-block selection is replaced without losing outside text');
  await page.keyboard.press('ControlOrMeta+z'); await frames(page);
  check(await text() === 'Alpha\nBeta\nGamma', 'cross-block paste undo restores original blocks');
  await select(0, 1, 1, 2);
  const cut = await copy(true); await frames(page);
  check(cut['text/html'].includes('lpha') && await text() === 'Ata\nGamma', 'cut exports the exact slice before deleting it');
  await page.keyboard.press('ControlOrMeta+z'); await frames(page);
  check(await text() === 'Alpha\nBeta\nGamma', 'cut is one undo item');
  await select(0, 0, 0, 5);
  await left.getByRole('button', { name: 'Make read-only', exact: true }).click();
  const readonly = await copy(true); await paste({ 'text/plain': 'mutation' });
  check(readonly['text/plain'] === 'Alpha' && await text() === 'Alpha\nBeta\nGamma', 'read-only copy works while cut and paste cannot mutate');
  await reset('preserved'); await select(0, 0, 0, 9);
  await paste({ 'text/html': '<div>'.repeat(100) + 'too deep' + '</div>'.repeat(100), 'text/plain': 'bounded fallback' });
  check(await text() === 'bounded fallback', 'overdeep HTML takes the plain-text fallback');
  await paste({ 'text/html': 'x'.repeat(1048577), 'text/plain': '!' });
  check(await text() === 'bounded fallback!', 'oversized HTML is rejected before DOM parsing');

  if (engine === 'chromium') {
    await context.grantPermissions(['clipboard-read', 'clipboard-write']);
    await reset(); await paste({ 'text/html': fixture });
    await surface(left).focus(); await page.keyboard.press('ControlOrMeta+a');
    await page.keyboard.press('ControlOrMeta+c');
    const system = await page.evaluate(async () => {
      const items = await navigator.clipboard.read();
      const result = {};
      for (const item of items) for (const type of item.types) {
        if (type === 'text/plain' || type === 'text/html') result[type] = await (await item.getType(type)).text();
      }
      return result;
    });
    check(system['text/plain']?.includes('1. First') && system['text/html']?.includes('<ol'), 'trusted keyboard copy writes HTML and plain text to the real browser clipboard');
    await page.keyboard.press('ControlOrMeta+x'); await frames(page);
    check(await text() === '', 'trusted keyboard cut exports and removes the complete selection');
    await page.keyboard.press('ControlOrMeta+z'); await frames(page);
    check(await text() === sourceText, 'trusted keyboard cut undo restores the original rich structure');
    const target = await context.newPage();
    target.on('pageerror', error => errors.push(error.message));
    await reset('', target);
    const targetPanel = target.locator('[data-editor-panel="editor.left"]');
    await surface(targetPanel).focus(); await target.keyboard.press('ControlOrMeta+v'); await frames(target);
    check(await text(targetPanel) === sourceText && await surface(targetPanel).locator('ol > li > ul > li').count() === 1, 'trusted paste across independent documents retains rich structure');
    await target.evaluate(() => {
      const input = document.createElement('textarea'); input.id = 'external-clipboard-target'; document.body.append(input); input.focus();
    });
    await target.keyboard.press('ControlOrMeta+v');
    check(await target.locator('#external-clipboard-target').inputValue() === system['text/plain'], 'ordinary form controls receive the readable clipboard without editor interception');
    await target.close();
    await reset();
    await page.evaluate(async () => navigator.clipboard.write([new ClipboardItem({
      'text/html': new Blob(['<p><strong>External</strong></p><ul><li>item</li></ul>'], { type: 'text/html' }),
      'text/plain': new Blob(['External\nitem'], { type: 'text/plain' }),
    })]));
    await surface(left).focus(); await page.keyboard.press('ControlOrMeta+v'); await frames(page);
    check(await surface(left).locator('strong').textContent() === 'External' && await surface(left).locator('ul > li').count() === 1, 'trusted paste imports external HTML through the real browser clipboard');
    await page.keyboard.press('ControlOrMeta+a');
    if (process.platform === 'darwin') {
      // Playwright's macOS command map omits pasteAndMatchStyle. Supply the
      // native Chromium editing command while retaining the actual key event.
      const cdp = await context.newCDPSession(page);
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'v', code: 'KeyV', modifiers: 12, windowsVirtualKeyCode: 86, commands: ['pasteAndMatchStyle'] });
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'v', code: 'KeyV', modifiers: 12, windowsVirtualKeyCode: 86 });
      await cdp.detach();
    } else { await page.keyboard.press('Control+Shift+v'); }
    await frames(page);
    check(await text() === 'External\nitem' && await surface(left).locator('strong,ul').count() === 0, 'trusted paste-as-plain-text strips source formatting');
  }
  await converged();
  check(errors.length === 0, 'no browser errors: ' + errors.join(', '));
  await writeFile(resolve(output, 'result.json'), JSON.stringify({ engine, compatibility, assertions, systemClipboard: engine === 'chromium' }, null, 2));
  console.log('Clipboard acceptance: ' + assertions + ' assertions passed (' + engine + (compatibility ? ', fallback' : '') + ')');
} catch (error) {
  await writeFile(resolve(output, 'failure.html'), await page.content().catch(() => '')).catch(() => {});
  await page.screenshot({ path: resolve(output, 'failure.png'), fullPage: true }).catch(() => {});
  throw error;
} finally { await browser.close(); }

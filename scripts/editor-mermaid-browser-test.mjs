import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { join } from 'node:path';
import { chromium, webkit } from 'playwright';
import { closeBrowser } from './browser-test-cleanup.mjs';

const engine = process.env.OURDOCS_EDITOR_BROWSER === 'webkit' ? webkit : chromium;
const browser = await engine.launch({
  headless: true,
  ...(engine === chromium && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
});
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
if (process.env.OURDOCS_EDITOR_POLYFILL === '1') {
  await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined }));
}
const page = await context.newPage();
const errors = [], assetRequests = [];
page.on('pageerror', error => errors.push(error.message));
page.on('request', request => {
  if (new URL(request.url()).pathname.endsWith('/mermaid/render.js')) assetRequests.push(request.url());
});

const alice = page.locator('[data-editor-panel="editor.left"]');
const bob = page.locator('[data-editor-panel="editor.right"]');
const surface = panel => panel.locator('.blocks-surface');
const diagram = panel => surface(panel).locator('[data-mermaid-layout]');
const picker = panel => diagram(panel).getByRole('combobox', { name: 'Mermaid layout' });
const source = panel => diagram(panel).locator('pre');
const preview = panel => diagram(panel).locator('[data-mermaid-preview]');
const zoomLabel = panel => preview(panel).locator('[data-mermaid-zoom]');
const viewControl = (panel, name) => preview(panel).getByRole('button', { name, exact: true });
const selection = panel => surface(panel).evaluate(editor => {
  const { anchor, focus } = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(editor.id).state;
  return { anchor, focus };
});
const softKey = (panel, inputType) => surface(panel).evaluate((editor, inputType) => {
  const target = editor.shadowRoot?.activeElement || editor;
  const event = new InputEvent('beforeinput', { inputType, bubbles: true, cancelable: true, composed: true });
  return !target.dispatchEvent(event);
}, inputType);
const nativeDeleteSelection = panel => surface(panel).evaluate(editor => {
  if (!editor.editContext) return false;
  const { selectionStart: from, selectionEnd: to } = editor.editContext;
  editor.editContext.dispatchEvent(Object.assign(new Event('textupdate'), {
    updateRangeStart: from, updateRangeEnd: to, text: '', selectionStart: from, selectionEnd: from,
  }));
  return true;
});

async function choose(panel, name, layout, { focus = layout !== 'preview' } = {}) {
  await picker(panel).click();
  await diagram(panel).getByRole('option', { name, exact: true }).click();
  await diagram(panel).and(panel.locator(`[data-mermaid-layout="${layout}"]`)).waitFor();
  if (focus) await surface(panel).and(panel.locator(':focus')).waitFor();
}

async function waitForDiagram(panel, label, alt = 'Mermaid diagram') {
  const image = preview(panel)
    .and(panel.locator('[data-mermaid-status="ready"]'))
    .getByRole('img', { name: alt, exact: true });
  const svg = await image.evaluate(async image => {
    await image.decode();
    return (await fetch(image.src)).text();
  });
  assert.ok(svg.includes(label), `the SVG contains ${label}`);
  const dimensions = await image.boundingBox();
  assert.ok(dimensions.width > 70 && dimensions.height > 25, 'the diagram has visible, nonempty geometry');
  return svg;
}

try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface(alice).focus();
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.press('Backspace');
  assert.equal(assetRequests.length, 0, 'a document without Mermaid does not load its runtime');

  await page.keyboard.type('/mermaid');
  await alice.getByRole('option', { name: /Mermaid diagram/ }).waitFor();
  await page.keyboard.press('Enter');
  await source(alice).waitFor();
  assert.equal(await diagram(alice).getAttribute('data-mermaid-layout'), 'source');
  assert.equal(await source(alice).textContent(), 'flowchart LR\n  A[Start] --> B[Finish]');
  await diagram(bob).and(bob.locator('[data-mermaid-layout="preview"]')).waitFor();

  const caret = await selection(alice);
  await picker(alice).press('Enter');
  await picker(alice).press('ArrowDown');
  await picker(alice).press('Enter');
  await waitForDiagram(alice, 'Finish');
  assert.equal(await diagram(alice).getAttribute('data-mermaid-layout'), 'split');
  assert.deepEqual(await selection(alice), caret, 'choosing dual pane preserves the source selection');
  assert.equal(await surface(alice).evaluate(editor => document.activeElement === editor), true);
  assert.equal(assetRequests.length, 1, 'both editors share one on-demand Mermaid runtime');

  const panes = async () => [await source(alice).boundingBox(), await preview(alice).boundingBox()];
  const codeToolbar = diagram(alice).locator('.blocks-code-controls');
  const toolbarEndPadding = () => codeToolbar.evaluate(toolbar => getComputedStyle(toolbar).paddingInlineEnd);
  const [left, right] = await panes();
  assert.ok(left.x + left.width <= right.x, 'source and preview share one row when the block fits');
  assert.equal(await toolbarEndPadding(), '10px', 'the source toolbar uses its normal inset when the picker sits on the preview');
  await page.setViewportSize({ width: 390, height: 844 });
  const [top, bottom] = await panes();
  assert.ok(top.y + top.height <= bottom.y && bottom.x < top.x + top.width, 'a narrow block stacks the panes');
  assert.equal(await toolbarEndPadding(), '72px', 'the stacked source toolbar leaves room for the picker');
  await page.setViewportSize({ width: 1440, height: 1000 });

  const chinese = 'sequenceDiagram\n  accTitle: Order sequence\n  participant A as 客户\n  participant B as 服务\n  A->>B: 订单提交';
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.insertText(chinese);
  await source(alice).getByText(/订单提交/).waitFor();
  await waitForDiagram(alice, '订单提交', 'Order sequence');
  assert.match(await waitForDiagram(bob, '订单提交', 'Order sequence'), /<title[^>]*>Order sequence<\/title>/);

  const image = preview(alice).getByRole('img', { name: 'Order sequence' });
  const fitted = await image.boundingBox();
  const panelBounds = await preview(alice).boundingBox();
  const sourceSelection = await selection(alice);
  await viewControl(alice, 'Zoom in').press('Enter');
  await zoomLabel(alice).getByText('125%', { exact: true }).waitFor();
  assert.ok((await image.boundingBox()).width > fitted.width);
  assert.equal(await zoomLabel(bob).textContent(), '100%', 'zoom stays local to the active preview');
  await viewControl(alice, 'Zoom out').click();
  assert.equal(await zoomLabel(alice).textContent(), '100%');

  const viewport = preview(alice).locator('[data-mermaid-image]');
  const box = await viewport.boundingBox();
  const anchor = { x: box.x + box.width * 0.55, y: box.y + box.height / 2 };
  const documentScroll = await page.evaluate(() => scrollY);
  await page.mouse.move(anchor.x, anchor.y);
  await page.mouse.wheel(0, -210);
  await page.waitForFunction(element => parseFloat(element.style.getPropertyValue('--mermaid-scale')) > 1.5, await viewport.elementHandle());
  const magnified = await image.boundingBox();
  const scale = magnified.width / fitted.width;
  assert.ok(Math.abs((anchor.x - magnified.x) - (anchor.x - fitted.x) * scale) < 2, 'wheel zoom anchors to the pointer');
  assert.equal(await page.evaluate(() => scrollY), documentScroll, 'wheel zoom does not scroll the document');

  await page.mouse.down();
  await page.mouse.move(anchor.x - 22, anchor.y, { steps: 4 });
  await page.mouse.up();
  assert.ok((await image.boundingBox()).x < magnified.x - 10, 'dragging pans a zoomed diagram');
  assert.deepEqual(await preview(alice).boundingBox(), panelBounds, 'zoom and pan keep the preview size stable');
  await viewControl(alice, 'Reset view').click();
  assert.equal(await zoomLabel(alice).textContent(), '100%');
  assert.deepEqual(await image.boundingBox(), fitted, 'reset restores the fitted scale and center');
  assert.deepEqual(await selection(alice), sourceSelection, 'view controls preserve the source selection');
  await page.mouse.move(anchor.x, anchor.y);
  await page.mouse.wheel(0, 100);
  await page.waitForFunction(element => parseFloat(element.style.getPropertyValue('--mermaid-scale')) < 0.95, await viewport.elementHandle());
  const smaller = await image.boundingBox();
  assert.ok(smaller.width < box.width && smaller.height < box.height);
  await page.mouse.down();
  await page.mouse.move(box.x + box.width + smaller.width / 2 + 20, anchor.y + 12, { steps: 8 });
  await page.mouse.up();
  const outside = await image.boundingBox();
  assert.ok(outside.x >= box.x + box.width - 1 && outside.y > smaller.y + 5,
    'a diagram smaller than the canvas can pan in both axes and entirely out of view');
  assert.deepEqual(await preview(alice).boundingBox(), panelBounds, 'dragging offscreen keeps the controls in place');
  await viewControl(alice, 'Reset view').click();
  assert.deepEqual(await image.boundingBox(), fitted, 'reset recovers a diagram moved out of view');

  if (process.env.OURDOCS_MERMAID_CAPTURE === '1') {
    const directory = '.preview/editor-mermaid';
    await mkdir(directory, { recursive: true });
    await page.screenshot({ path: join(directory, `split-${engine.name()}.png`) });
  }

  await surface(alice).focus();
  await page.keyboard.press('ControlOrMeta+a');
  const beforePreview = await selection(alice);
  assert.notEqual(beforePreview.anchor, beforePreview.focus);
  const collapsed = { anchor: beforePreview.focus, focus: beforePreview.focus };
  await choose(alice, 'Preview', 'preview');
  await source(alice).waitFor({ state: 'hidden' });
  assert.deepEqual(await selection(alice), collapsed, 'preview clears the selected source range');
  assert.equal(await diagram(alice).getAttribute('data-block-selected'), null, 'the source selection does not select the preview block');
  await waitForDiagram(alice, '订单提交', 'Order sequence');
  await preview(alice).hover();
  const blockId = await source(alice).getAttribute('data-block-id');
  const rail = alice.locator(`[data-block-rail=${JSON.stringify(blockId)}] [data-drag-handle]`);
  await rail.waitFor();
  assert.ok(Math.abs((await rail.boundingBox()).y - (await preview(alice).boundingBox()).y) < 2,
    'the diagram block handle follows the visible card');
  await choose(alice, 'Source', 'source');
  await source(alice).waitFor();
  assert.deepEqual(await selection(alice), collapsed, 'returning to source restores just the caret');
  await choose(alice, 'Side by side', 'split');
  await page.keyboard.press('ControlOrMeta+a');
  const invalid = 'This is not a Mermaid diagram';
  await page.keyboard.insertText(invalid);
  await source(alice).getByText(invalid, { exact: true }).waitFor();
  await preview(alice).getByText('Check the Mermaid syntax to preview this diagram.').waitFor();
  assert.equal(await preview(alice).locator('img').count(), 0, 'an invalid edit clears the previous preview');
  await viewControl(alice, 'Zoom in').waitFor({ state: 'hidden' });
  await preview(alice).getByRole('button', { name: 'Edit source' }).click();
  await diagram(alice).and(alice.locator('[data-mermaid-layout="source"]')).waitFor();
  await surface(alice).and(alice.locator(':focus')).waitFor();
  assert.equal(await source(alice).textContent(), invalid);
  await preview(bob).getByText('Check the Mermaid syntax to preview this diagram.').waitFor();
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.insertText(chinese);

  await bob.getByRole('button', { name: 'Make read-only' }).click();
  await waitForDiagram(bob, '订单提交', 'Order sequence');
  await viewControl(bob, 'Zoom in').click();
  assert.equal(await zoomLabel(bob).textContent(), '125%', 'read-only previews also support zoom');
  await viewControl(bob, 'Reset view').click();
  await picker(bob).click();
  assert.deepEqual(await diagram(bob).getByRole('option').allTextContents(), ['Source', 'Preview']);
  await diagram(bob).getByRole('option', { name: 'Source', exact: true }).click();
  await source(bob).waitFor();
  assert.equal(await source(bob).textContent(), chinese);
  assert.equal(await surface(bob).getAttribute('aria-readonly'), 'true');
  await choose(bob, 'Preview', 'preview');
  await waitForDiagram(bob, '订单提交', 'Order sequence');
  const savedRatio = await preview(bob).evaluate(panel => panel.style.getPropertyValue('--mermaid-saved-ratio'));
  assert.ok(savedRatio);
  await source(alice).click();
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.insertText('flowchart TD\nA[Top] --> B --> C --> D --> E --> F[Bottom]');
  await waitForDiagram(bob, 'Bottom');
  assert.equal(await preview(bob).evaluate(panel => panel.style.getPropertyValue('--mermaid-saved-ratio')), savedRatio);
  const readerRatio = await preview(bob).locator('img').evaluate(image => getComputedStyle(image).getPropertyValue('--mermaid-ratio').trim());
  assert.notEqual(readerRatio, savedRatio.trim(), 'the reader uses fresh geometry when the saved size belongs to older source');
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.insertText(chinese);
  await source(alice).getByText(/订单提交/).waitFor();

  await choose(alice, 'Preview', 'preview');
  await waitForDiagram(alice, '订单提交', 'Order sequence');
  const selectedDiagram = diagram(alice).and(alice.locator('[data-block-selected]'));
  await image.click();
  await selectedDiagram.waitFor();
  await page.keyboard.press('Enter');
  await page.keyboard.press('Backspace');
  await selectedDiagram.waitFor();
  assert.equal(await source(alice).textContent(), chinese, 'Backspace from an empty follower selects the complete preview');
  await page.keyboard.press('Enter');
  await page.keyboard.insertText('After the diagram');
  const prose = surface(alice).getByText('After the diagram', { exact: true });
  await prose.waitFor();
  await page.keyboard.press('Home');
  await page.keyboard.press('Backspace');
  await selectedDiagram.waitFor();
  assert.equal(await prose.textContent(), 'After the diagram');
  await page.keyboard.press('Backspace');
  await diagram(alice).waitFor({ state: 'detached' });
  assert.equal(await prose.textContent(), 'After the diagram', 'the second Backspace only removes the diagram block');
  await page.keyboard.press('ControlOrMeta+z');
  await waitForDiagram(alice, '订单提交', 'Order sequence');
  assert.equal(await source(alice).getAttribute('data-block-id'), blockId, 'undo restores the original diagram');
  await image.click();
  await selectedDiagram.waitFor();
  if (!await nativeDeleteSelection(alice)) await page.keyboard.press('Backspace');
  await diagram(alice).waitFor({ state: 'detached' });
  assert.equal(await prose.textContent(), 'After the diagram', 'Backspace deletes a preview selected by clicking');

  await page.keyboard.press('ControlOrMeta+z');
  await waitForDiagram(alice, '订单提交', 'Order sequence');
  await choose(alice, 'Source', 'source');
  await source(alice).click();
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.press('Backspace');
  await page.waitForFunction(editor => editor.querySelector('[data-code-language="mermaid"]')?.textContent === '', await surface(alice).elementHandle());
  assert.equal(await source(alice).textContent(), '', 'editing can leave an empty Mermaid block');
  await choose(alice, 'Preview', 'preview');
  await preview(alice).click();
  await selectedDiagram.waitFor();
  assert.equal(await softKey(alice, 'insertParagraph'), true);
  assert.equal(await source(alice).textContent(), '', 'soft Enter exits the block without editing hidden source');
  assert.equal(await softKey(alice, 'deleteContentBackward'), true);
  await selectedDiagram.waitFor();
  assert.equal(await source(alice).textContent(), '', 'soft Backspace from the follower selects an empty preview');
  await page.keyboard.press('ArrowRight');
  await selectedDiagram.waitFor({ state: 'detached' });
  await preview(alice).click();
  await selectedDiagram.waitFor();
  assert.equal(await softKey(alice, 'deleteContentBackward'), true);
  await diagram(alice).waitFor({ state: 'detached' });
  assert.equal(await prose.textContent(), 'After the diagram');
  assert.deepEqual(errors, []);
  console.log(`Mermaid editor acceptance passed (${engine.name()}).`);
} finally {
  await closeBrowser(browser);
}

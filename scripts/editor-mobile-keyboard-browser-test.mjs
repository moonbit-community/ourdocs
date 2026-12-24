import assert from 'node:assert/strict';
import { chromium } from 'playwright';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { setTimeout as delay } from 'node:timers/promises';

const url = process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501';
let preview;
if (!process.env.OURDOCS_EDITOR_URL) {
  preview = spawn('node', ['scripts/editor-preview.mjs'], { stdio: 'ignore' });
  const deadline = Date.now() + 60_000;
  while (Date.now() < deadline) {
    if (preview.exitCode !== null) throw new Error('Editor preview exited before becoming ready.');
    try {
      if ((await fetch(url, { signal: AbortSignal.timeout(500) })).ok) break;
    } catch {}
    await delay(100);
  }
  if (!(await fetch(url, { signal: AbortSignal.timeout(500) }).catch(() => null))?.ok) {
    preview.kill('SIGTERM');
    throw new Error('Editor preview startup timed out.');
  }
}
const browser = await chromium.launch({ headless: true });
const context = await browser.newContext({
  viewport: { width: 390, height: 844 },
  hasTouch: true,
  isMobile: true,
});
await context.addInitScript(() => {
  Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true });
  const viewport = window.visualViewport;
  const originalHeight = viewport.height;
  const originalOffsetTop = viewport.offsetTop;
  window.__originalVisualViewportHeight = originalHeight;
  Object.defineProperty(viewport, 'height', {
    configurable: true,
    get: () => window.__simulatedViewportHeight ?? originalHeight,
  });
  Object.defineProperty(viewport, 'offsetTop', {
    configurable: true,
    get: () => window.__simulatedViewportOffsetTop ?? originalOffsetTop,
  });
});

const page = await context.newPage();
const errors = [];
page.on('pageerror', error => errors.push(error.message));

try {
  await page.goto(url);
  const editor = page.locator('[data-editor-panel="editor.left"]');
  const surface = editor.locator('.blocks-surface');
  const toggle = editor.locator('[data-mobile-keyboard-toggle]');
  await surface.waitFor();
  await surface.click({ force: true });
  await page.waitForFunction(() =>
    document.querySelector('[data-editor-panel="editor.left"] .editor-mobile-keyboard-controls')
      ?.matches(':popover-open'));

  const closed = await surface.evaluate(element => {
    const context = document[Symbol.for('ourdocs.blocks.context.v1')];
    return {
      mode: element.inputMode,
      contextMode: context.input.inputMode,
      focused: document.activeElement === element &&
        element.shadowRoot.activeElement?.tagName === 'TEXTAREA',
    };
  });
  assert.deepEqual(closed, {
    mode: 'none',
    contextMode: 'none',
    focused: true,
  });

  for (let index = 0; index < 16; index++) {
    await page.keyboard.press('End');
    await page.keyboard.press('Enter');
    await page.keyboard.type(`Mobile caret line ${index}`);
  }
  await page.keyboard.press('ControlOrMeta+End');
  const toggleBeforeKeyboardOpen = await toggle.boundingBox();
  assert.ok(toggleBeforeKeyboardOpen);
  await toggle.click({ force: true });
  await page.evaluate(() => {
    window.__simulatedViewportHeight = 500;
    window.visualViewport.dispatchEvent(new Event('resize'));
  });
  await page.waitForFunction(() =>
    document.querySelector('[data-editor-panel="editor.left"] [data-editor-chrome]')
      ?.dataset.mobileKeyboardOpen === 'true');
  const toolbar = editor.locator('[data-mobile-keyboard-toolbar]');
  await page.waitForFunction(() => document.querySelector('[data-editor-panel="editor.left"] [data-mobile-keyboard-toolbar]')
    ?.matches(':popover-open'));
  assert.equal(await toolbar.evaluate(element => getComputedStyle(element).display), 'flex');
  assert.equal(await toolbar.evaluate(element => element.matches(':popover-open')), true);
  await page.evaluate(() => {
    window.__simulatedViewportHeight = 500;
    window.visualViewport.dispatchEvent(new Event('resize'));
  });
  await page.waitForFunction(() => {
    const element = document.querySelector('[data-editor-panel="editor.left"] .blocks-surface');
    return document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).keyboardVisible;
  });
  await page.waitForTimeout(1300);
  assert.equal(await toggle.getAttribute('aria-pressed'), 'true');
  const keyboardControls = editor.locator('.editor-mobile-keyboard-controls');
  assert.notEqual(await keyboardControls.evaluate(element => element.style.top), '');
  await page.evaluate(() => {
    window.__simulatedViewportHeight = 774;
    window.visualViewport.dispatchEvent(new Event('resize'));
  });
  await page.waitForTimeout(300);
  assert.equal(await surface.evaluate(element =>
    document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).keyboardVisible), true);
  await page.evaluate(() => {
    window.__simulatedViewportHeight = window.__originalVisualViewportHeight;
  });
  await page.waitForFunction(() =>
    document.querySelector('[data-editor-panel="editor.left"] [data-editor-chrome]')
      ?.dataset.mobileKeyboardOpen === 'false');
  assert.deepEqual(await surface.evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    return { enabled: entry.keyboardEnabled, visible: entry.keyboardVisible };
  }), { enabled: false, visible: false });
  assert.equal(await keyboardControls.evaluate(element => element.style.top), '');
  assert.equal(await keyboardControls.evaluate(element => element.style.bottom), '');
  const toggleAfterKeyboardClose = await toggle.boundingBox();
  assert.ok(toggleAfterKeyboardClose);
  assert.ok(Math.abs(toggleAfterKeyboardClose.y - toggleBeforeKeyboardOpen.y) < 2,
    JSON.stringify({
      toggleBeforeKeyboardOpen,
      toggleAfterKeyboardClose,
      controls: await keyboardControls.evaluate(element => ({
        dataset: element.dataset.mobileKeyboardOpen,
        top: element.style.top,
        bottom: element.style.bottom,
        computedInsetBlockEnd: getComputedStyle(element).insetBlockEnd,
      })),
    }));
  await page.evaluate(() => {
    const element = document.querySelector('[data-editor-panel="editor.left"] .blocks-surface');
    document[Symbol.for('ourdocs.blocks.input.v1')].toggleKeyboard(element.id);
    window.__simulatedViewportHeight = 500;
    window.visualViewport.dispatchEvent(new Event('resize'));
    window.dispatchEvent(new Event('resize'));
  });
  await page.waitForFunction(() =>
    document.querySelector('[data-editor-panel="editor.left"] [data-editor-chrome]')
      ?.dataset.mobileKeyboardOpen === 'true');
  await page.waitForFunction(() => document.querySelector('[data-editor-panel="editor.left"] [data-editor-chrome]')
    ?.style.getPropertyValue('--editor-viewport-inset') === '344px');
  await page.evaluate(() => {
    window.__simulatedViewportHeight = 500;
    window.dispatchEvent(new Event('resize'));
  });
  await page.waitForFunction(() => document.querySelector('[data-editor-panel="editor.left"] [data-editor-chrome]')
    ?.style.getPropertyValue('--editor-viewport-inset') === '344px');
  assert.equal(await toggle.evaluate(element => getComputedStyle(element).display), 'grid');
  const toolbarBox = await toolbar.boundingBox();
  assert.ok(
    toolbarBox && Math.abs(toolbarBox.y + toolbarBox.height - 500) < 1 && toolbarBox.width >= 380,
    JSON.stringify({
      toolbarBox,
      fixedGeometry: await toolbar.evaluate(element => ({
        inset: element.closest('[data-editor-chrome]').style.getPropertyValue('--editor-viewport-inset'),
        clientHeight: document.documentElement.clientHeight,
        innerHeight,
        viewportHeight: visualViewport.height,
        viewportOffsetTop: visualViewport.offsetTop,
        bottom: getComputedStyle(element).bottom,
        position: getComputedStyle(element).position,
      })),
      viewportHeight: await page.evaluate(() => window.visualViewport.height),
      inset: await editor.locator('[data-editor-chrome]').getAttribute('style'),
    }),
  );
  await page.evaluate(() => {
    window.__simulatedViewportHeight = 300;
    window.dispatchEvent(new Event('resize'));
  });
  await page.waitForTimeout(80);
  const resizedToolbar = await toolbar.boundingBox();
  assert.ok(resizedToolbar && Math.abs(resizedToolbar.y + resizedToolbar.height - 300) < 1);
  assert.equal(await editor.locator('[data-editor-chrome]').getAttribute('data-mobile-keyboard-open'), 'true');
  await page.evaluate(() => {
    window.__simulatedViewportHeight = 500;
    window.dispatchEvent(new Event('resize'));
  });
  await page.evaluate(() => {
    window.__simulatedViewportOffsetTop = 24;
    window.visualViewport.dispatchEvent(new Event('scroll'));
  });
  await page.waitForTimeout(80);
  const toolbarAfterViewportPan = await toolbar.boundingBox();
  assert.ok(toolbarAfterViewportPan && Math.abs(toolbarAfterViewportPan.y + toolbarAfterViewportPan.height - 524) < 1);
  assert.equal(await editor.locator('[data-mobile-keyboard-toggle]').count(), 1);
  const caretTapTarget = await surface.evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const current = entry.state.leaves.find(leaf => entry.state.focus <= leaf.start + leaf.text.length);
    const toolbarTop = document.querySelector('[data-mobile-keyboard-toolbar]').getBoundingClientRect().top;
    const candidate = [...element.querySelectorAll('[data-block-id]')]
      .filter(block => block.dataset.blockId !== current.id)
      .map(block => ({ block, rect: block.getBoundingClientRect() }))
      .filter(({ rect }) => rect.top >= 0 && rect.bottom < toolbarTop)
      .at(-1);
    if (!candidate) return null;
    return {
      id: candidate.block.dataset.blockId,
      x: candidate.rect.left + Math.min(36, candidate.rect.width / 2),
      y: candidate.rect.top + candidate.rect.height / 2,
    };
  });
  assert.ok(caretTapTarget, 'another block is visible above the keyboard toolbar');
  const previousCaretBlock = await surface.evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    return entry.state.leaves.find(leaf => entry.state.focus <= leaf.start + leaf.text.length).id;
  });
  await page.touchscreen.tap(
    caretTapTarget.x,
    caretTapTarget.y,
  );
  await page.waitForTimeout(650);
  assert.equal(await toggle.getAttribute('aria-pressed'), 'true');
  assert.notEqual(await surface.evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    return entry.state.leaves.find(leaf => entry.state.focus <= leaf.start + leaf.text.length).id;
  }), previousCaretBlock);
  assert.equal(await surface.evaluate(element =>
    document.activeElement === element &&
    element.shadowRoot.activeElement?.tagName === 'TEXTAREA'), true);
  assert.equal(await toolbar.evaluate(element => element.matches(':popover-open')), true);
  assert.equal(await toggle.evaluate(element => element.closest('.editor-mobile-keyboard-controls').matches(':popover-open')), true);
  const toolbarBeforeAncestorMove = await toolbar.boundingBox();
  const toggleBeforeAncestorMove = await toggle.boundingBox();
  await editor.locator('.editor-composition').evaluate(element => {
    element.style.transform = 'translateY(-96px)';
  });
  const toolbarAfterAncestorMove = await toolbar.boundingBox();
  const toggleAfterAncestorMove = await toggle.boundingBox();
  assert.ok(toolbarBeforeAncestorMove && toolbarAfterAncestorMove &&
    Math.abs(toolbarBeforeAncestorMove.y - toolbarAfterAncestorMove.y) < 1);
  assert.ok(toggleBeforeAncestorMove && toggleAfterAncestorMove &&
    Math.abs(toggleBeforeAncestorMove.y - toggleAfterAncestorMove.y) < 1);
  await editor.locator('.editor-composition').evaluate(element => {
    element.style.removeProperty('transform');
  });
  await page.waitForFunction(() => {
    const surface = document.querySelector('[data-editor-panel="editor.left"] .blocks-surface');
    const caret = surface?.parentElement.querySelector('[data-blocks-caret]');
    const toolbar = document.querySelector('[data-editor-panel="editor.left"] [data-mobile-keyboard-toolbar]');
    return caret && toolbar && !caret.hidden &&
      caret.getBoundingClientRect().bottom <= toolbar.getBoundingClientRect().top;
  });
  const scrollport = editor.locator('.editor-composition');
  await scrollport.evaluate(element => {
    element.setAttribute('data-editor-scrollport', '');
    element.style.height = '240px';
    element.style.overflow = 'auto';
    element.scrollTop = 0;
  });
  for (let index = 0; index < 4; index++) {
    await scrollport.evaluate(element => { element.scrollTop += 40; });
    await page.waitForTimeout(50);
  }
  const scrollBeforeSettle = await scrollport.evaluate(element => element.scrollTop);
  await page.waitForTimeout(500);
  const scrollAfterSettle = await scrollport.evaluate(element => element.scrollTop);
  assert.ok(scrollAfterSettle >= scrollBeforeSettle - 1,
    `caret reveal pulled the editor back from ${scrollBeforeSettle} to ${scrollAfterSettle}`);
  assert.deepEqual(
    await toolbar.locator('button').evaluateAll(buttons =>
      buttons.map(button => button.getAttribute('aria-label'))),
    ['Undo', 'Redo', 'Bold', 'Italic'],
  );

  await toolbar.getByRole('button', { name: 'Bold', exact: true }).click({ force: true });
  const afterFormat = await surface.evaluate(element => ({
    focused: document.activeElement === element &&
      element.shadowRoot.activeElement?.tagName === 'TEXTAREA',
    mode: element.inputMode,
  }));
  assert.deepEqual(afterFormat, { focused: true, mode: 'text' });
  assert.equal(await toggle.getAttribute('aria-pressed'), 'true');
  assert.equal(await toolbar.evaluate(element => element.matches(':popover-open')), true);

  await surface.focus();
  await page.keyboard.press('ControlOrMeta+End');
  await page.keyboard.press('Enter');
  await page.keyboard.type('/bullet');
  await page.getByRole('option').first().waitFor();
  await page.keyboard.press('Enter');
  await page.waitForFunction(() => document.querySelector('[data-editor-panel="editor.left"] .blocks-surface [data-list-depth]'));
  await page.keyboard.press('End');
  await page.keyboard.press('Enter');
  await page.waitForFunction(() => document.querySelectorAll('[data-editor-panel="editor.left"] .blocks-surface [data-list-depth]').length >= 2);
  const list = await surface.evaluate(element =>
    [...element.querySelectorAll('[data-block-id][data-list-depth]')].at(-1).dataset.blockId);
  await surface.evaluate((element, block) => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const leaf = entry.state.leaves.find(item => item.id === block);
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: leaf.start, focus: leaf.start }));
    element.focus({ preventScroll: true });
  }, list);
  await page.waitForTimeout(80);
  assert.equal(await toolbar.getByRole('button', { name: 'Indent list item', exact: true }).count(), 1);
  assert.equal(await toolbar.getByRole('button', { name: 'Outdent list item', exact: true }).count(), 1);
  assert.equal(await toggle.evaluate(element => getComputedStyle(element).display), 'grid');
  await toolbar.getByRole('button', { name: 'Indent list item', exact: true }).click({ force: true });
  await page.waitForFunction(block =>
    document.querySelector(`[data-editor-panel="editor.left"] [data-block-id="${CSS.escape(block)}"]`)
      ?.getAttribute('data-list-depth') === '1', list);
  await toolbar.getByRole('button', { name: 'Outdent list item', exact: true }).click({ force: true });
  await page.waitForFunction(block =>
    document.querySelector(`[data-editor-panel="editor.left"] [data-block-id="${CSS.escape(block)}"]`)
      ?.getAttribute('data-list-depth') === '0', list);

  await toggle.click({ force: true });
  await page.evaluate(() => {
    window.__simulatedViewportHeight = 844;
    window.visualViewport.dispatchEvent(new Event('resize'));
  });
  await page.waitForFunction(() =>
    document.querySelector('[data-editor-panel="editor.left"] [data-mobile-keyboard-toggle]')
      ?.getAttribute('aria-pressed') === 'false');
  const afterClose = await surface.evaluate(element => ({
    mode: element.inputMode,
    contextMode: document[Symbol.for('ourdocs.blocks.context.v1')].input.inputMode,
    focused: document.activeElement === element &&
      element.shadowRoot.activeElement?.tagName === 'TEXTAREA',
  }));
  assert.deepEqual(afterClose, {
    mode: 'none',
    contextMode: 'none',
    focused: true,
  });
  assert.deepEqual(errors, []);
  console.log('Mobile keyboard controls passed (12 assertions; Chromium).');
} finally {
  await context.close();
  await browser.close();
  if (preview && preview.exitCode === null && preview.signalCode === null) {
    const stopped = once(preview, 'exit');
    preview.kill('SIGTERM');
    const timeout = setTimeout(() => preview.kill('SIGKILL'), 5000);
    try { await stopped; } finally { clearTimeout(timeout); }
  }
}

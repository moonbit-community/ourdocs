import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, webkit } from 'playwright';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const browser = await ({ chromium, webkit }[engine]).launch({
  headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}),
});
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
if (process.env.OURDOCS_EDITOR_POLYFILL === '1') {
  await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
}
const page = await context.newPage();
const errors = [];
page.on('pageerror', error => errors.push(error.message));
const left = page.locator('[data-editor-panel="editor.left"]');
const right = page.locator('[data-editor-panel="editor.right"]');
const surface = panel => panel.locator('.blocks-surface');
const block = (panel, id) => surface(panel).locator(`[data-block-id=${JSON.stringify(id)}]`);
const handleFor = id => left.locator(`[data-block-rail=${JSON.stringify(id)}] [data-drag-handle]`);
const ids = panel => surface(panel).locator('[data-block-id]').evaluateAll(elements => elements.map(el => el.dataset.blockId));
const output = resolve('.preview/editor-sorting-' + engine + (process.env.OURDOCS_EDITOR_POLYFILL === '1' ? '-fallback' : ''));
await mkdir(output, { recursive: true });
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const frames = () => page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));

async function converge() {
  await page.waitForFunction(() => {
    const a = [...document.querySelectorAll('[data-editor-panel="editor.left"] [data-block-id]')];
    const b = [...document.querySelectorAll('[data-editor-panel="editor.right"] [data-block-id]')];
    return a.length === b.length && a.every((element, i) => element.dataset.blockId === b[i].dataset.blockId && element.innerHTML === b[i].innerHTML);
  });
}

async function at(id, index) {
  await page.waitForFunction(({ id, index }) => [...document.querySelectorAll('[data-editor-panel="editor.left"] [data-block-id]')].at(index)?.dataset.blockId === id, { id, index });
  await converge();
}

async function beginDrag(source, target, after = true, marker = source === target ? '[data-drag-source="origin"]' : '.editor-drop-indicator') {
  await block(left, source).hover();
  const handle = handleFor(source);
  await handle.waitFor();
  await handle.hover();
  const from = await handle.boundingBox();
  const to = await block(left, target).boundingBox();
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2);
  await page.mouse.down();
  await page.mouse.move(to.x + Math.min(to.width / 2, 80), after ? to.y + to.height - 2 : to.y + 2, { steps: 12 });
  await page.locator(marker).waitFor();
  await frames();
}

try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface(left).waitFor();
  const initial = await ids(left);
  check(initial.length >= 4, 'sample has independent blocks');
  const rich = await block(left, initial[2]).innerHTML();
  const firstY = await block(left, initial[0]).evaluate(el => el.getBoundingClientRect().top + scrollY);
  const nextBlock = await block(left, initial[1]).boundingBox();
  const firstBlock = await block(left, initial[0]).boundingBox();
  const placeholder = surface(left).locator('.editor-drop-indicator');
  const origin = block(left, initial[0]);
  await page.evaluate(() => {
    window.__blockDropCount = 0;
    document.addEventListener('ourdocs-block-drop', () => window.__blockDropCount++);
  });
  await beginDrag(initial[0], initial[0]);
  const originStyles = await origin.evaluate(el => {
    const { borderTopStyle, borderRadius, top, bottom } = getComputedStyle(el, '::after');
    return { opacity: getComputedStyle(el).opacity, borderTopStyle, borderRadius, top, bottom };
  });
  check(originStyles.opacity === '1' && originStyles.borderTopStyle === 'dashed', 'hovering the source outlines it without dimming');
  check(originStyles.borderRadius === '4px' && originStyles.top === '0px' && originStyles.bottom === '0px', 'the origin frame matches the block height and uses the same radius as the gap');
  check(await placeholder.count() === 0 && (await block(left, initial[1]).boundingBox()).y === nextBlock.y, 'the source outline leaves surrounding blocks in place');
  check(await page.locator('.editor-drag-preview').evaluate(el => Number(getComputedStyle(el).opacity)) === .78, 'the moving preview is translucent');
  await page.mouse.move(nextBlock.x + 40, nextBlock.y + nextBlock.height - 2);
  await page.waitForFunction(() => document.querySelector('[data-drag-source="true"]'));
  check(await placeholder.count() === 1 && await origin.evaluate(el => Number(getComputedStyle(el).opacity)) < 1, 'a different drop position opens a gap and dims the source');
  await page.mouse.move(nextBlock.x + 40, nextBlock.y + 2);
  await page.locator('[data-drag-source="origin"]').waitFor();
  check(await placeholder.count() === 0 && await origin.evaluate(el => getComputedStyle(el).opacity) === '1', 'the equivalent slot before the next block restores the origin outline and opacity');
  await page.mouse.up();
  await frames();
  check(JSON.stringify(await ids(left)) === JSON.stringify(initial) && await page.evaluate(() => window.__blockDropCount === 0), 'an origin drop keeps the same order and emits no move');
  check(await page.locator('.editor-drag-preview,[data-drag-source]').count() === 0, 'an origin drop clears the outline and preview');

  await beginDrag(initial[2], initial[0], false);
  check(await page.locator('.editor-drag-preview').count() === 1, 'drag has a text preview');
  check(await placeholder.getAttribute('data-drop-target') === initial[0], 'drop placeholder targets a stable block ID');
  const layout = await placeholder.evaluate(el => {
    const style = getComputedStyle(el);
    return {height: el.getBoundingClientRect().height, gap: parseFloat(style.getPropertyValue('--blocks-text-block-gap')),
      nextY: el.nextElementSibling.getBoundingClientRect().top + scrollY};
  });
  check(Math.abs(layout.nextY - firstY - layout.height - layout.gap) < 1, 'the placeholder pushes the next block down by one line and one block gap');
  await frames();
  check(await placeholder.getAttribute('data-drop-target') === initial[0] && await block(left, initial[0]).evaluate(el => el.getBoundingClientRect().top + scrollY) === layout.nextY, 'the slot stays put when the pointer stops');
  await page.screenshot({ path: output + '/drag-desktop.png', fullPage: true });
  await page.mouse.move(nextBlock.x + 40, nextBlock.y + nextBlock.height / 2 + 2); await frames();
  check(await placeholder.count() === 1 && await placeholder.getAttribute('data-drop-target') === initial[1], 'moving the pointer opens a single slot at the new target');
  check(Math.abs(await block(left, initial[0]).evaluate(el => el.getBoundingClientRect().top + scrollY) - firstY) < 1, 'moving the slot closes the previous gap');
  await page.mouse.move(firstBlock.x + 40, firstBlock.y + 2); await frames();
  await page.mouse.up();
  await at(initial[2], 0);
  check((await ids(left))[0] === initial[2], 'drop moves the rich block before the first block');
  check(await block(left, initial[2]).innerHTML() === rich, 'move retains rich content and block identity');
  check(await page.locator('.editor-drag-preview,.editor-drop-indicator').count() === 0, 'drop disposes transient overlays');

  await page.keyboard.press('ControlOrMeta+z');
  await at(initial[0], 0);
  check(JSON.stringify(await ids(left)) === JSON.stringify(initial), 'move is one local undo item');
  await page.keyboard.press('ControlOrMeta+Shift+z');
  await at(initial[2], 0);
  check((await ids(left))[0] === initial[2], 'redo restores ordering');

  const beforeCancel = await ids(left);
  await beginDrag(initial[0], initial.at(-1), true);
  await page.keyboard.press('Escape');
  await page.mouse.up();
  check(JSON.stringify(await ids(left)) === JSON.stringify(beforeCancel), 'Escape cancels without reordering');
  check(await page.locator('.editor-drag-preview,.editor-drop-indicator').count() === 0, 'cancel disposes preview and indicator');

  for (const kind of ['pointercancel', 'blur']) {
    await beginDrag(initial[0], initial.at(-1), true);
    await page.evaluate(kind => (kind === 'blur' ? window : document).dispatchEvent(new Event(kind)), kind);
    await page.mouse.up();
    await frames();
    check(JSON.stringify(await ids(left)) === JSON.stringify(beforeCancel) && await page.locator('.editor-drag-preview,.editor-drop-indicator').count() === 0, `${kind} cancels without retaining drag state`);
  }

  await block(left, initial[0]).hover();
  await handleFor(initial[0]).click();
  await left.getByRole('menuitem', { name: /^Move block down/ }).click();
  await at(initial[0], 2);
  check((await ids(left)).indexOf(initial[0]) === 2, 'menu exposes keyboard-equivalent movement');
  await block(left, initial[0]).hover();
  await handleFor(initial[0]).focus();
  await page.keyboard.press('Alt+Shift+ArrowUp');
  await at(initial[0], 1);
  check((await ids(left)).indexOf(initial[0]) === 1, 'handle keyboard shortcut moves the same block up');

  // A paused remote writer edits shared characters while the other peer moves.
  await page.getByRole('button', { name: 'Pause sync', exact: true }).click();
  await surface(right).evaluate((element, id) => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const leaf = entry.state.leaves.find(leaf => leaf.id === id);
    entry.callback(JSON.stringify({ kind: 'text', start: leaf.start + 1, end: leaf.start + 1, text: 'REMOTE ', anchor: leaf.start + 8, focus: leaf.start + 8 }));
  }, initial[0]);
  await beginDrag(initial[0], initial.at(-1), true);
  await page.mouse.up();
  await page.getByRole('button', { name: 'Resume sync', exact: true }).click();
  await at(initial[0], -1);
  await page.waitForFunction(() => document.querySelector('[data-editor-panel="editor.left"] .blocks-surface').textContent.includes('REMOTE '));
  await converge();
  check((await ids(left)).at(-1) === initial[0] && (await surface(left).textContent()).includes('REMOTE '), 'concurrent move and typing retain the remote edit and converge');

  // Leave the editor before release: cross-editor drops are canceled.
  const beforeOutside = await ids(left);
  await beginDrag(initial[1], initial.at(-1), true);
  const other = await surface(right).boundingBox();
  await page.mouse.move(other.x + other.width / 2, other.y + 20);
  await frames();
  await page.mouse.up();
  check(JSON.stringify(await ids(left)) === JSON.stringify(beforeOutside), 'dropping on another editor cannot move local blocks');

  await page.setViewportSize({ width: 390, height: 844 });
  const first = surface(left).locator('[data-block-id]').first();
  await first.scrollIntoViewIfNeeded();
  await first.hover();
  await frames();
  const railBounds = await handleFor(await first.getAttribute('data-block-id')).boundingBox();
  const textBounds = await first.boundingBox();
  check(railBounds.x + railBounds.width <= textBounds.x, 'compact block controls leave the first line unobstructed');
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'block handle fits the narrow document layout');
  await page.screenshot({ path: output + '/mobile.png' });
  const narrowOrder = await ids(left);
  await beginDrag(narrowOrder[0], narrowOrder[1], true);
  const ghost = await page.locator('.editor-drag-preview').boundingBox();
  check(ghost.x >= 0 && ghost.x + ghost.width <= 390, 'drag preview fits the narrow viewport');
  await page.keyboard.press('Escape'); await page.mouse.up();

  await page.setViewportSize({ width: 1440, height: 1000 });
  const beforeReadOnly = await ids(left);
  await beginDrag(initial[1], initial.at(-1), true);
  await left.getByRole('button', { name: 'Make read-only', exact: true }).evaluate(button => button.click());
  await page.waitForFunction(() => !document.querySelector('.editor-drag-preview,.editor-drop-indicator'));
  await page.mouse.up();
  check(JSON.stringify(await ids(left)) === JSON.stringify(beforeReadOnly), 'becoming read-only cancels an in-progress move');
  await left.locator('[data-drag-handle]').waitFor({ state: 'hidden' });
  check(await left.locator('[data-drag-handle]').count() === 0, 'read-only suppresses drag handles');

  // Deleting a source remotely invalidates the active move on the next frame.
  await left.getByRole('button', { name: 'Enable editing', exact: true }).click();
  const removable = (await ids(left))[0];
  await beginDrag(removable, (await ids(left))[1], true);
  await block(right, removable).evaluate(element => {
    element.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: element.getBoundingClientRect().left + 10, clientY: element.getBoundingClientRect().top + 10 }));
  });
  await right.locator('[data-drag-handle]').evaluate(button => button.click());
  await right.getByRole('menuitem', { name: /^Delete block/ }).evaluate(button => button.click());
  await page.waitForFunction(() => !document.querySelector('.editor-drag-preview,.editor-drop-indicator'));
  await page.mouse.up(); await converge();
  check(!(await ids(left)).includes(removable), 'a removed source cancels the move without restoring the deleted block');

  // Unmount the editor that owns an active drag; the shared peer stays usable.
  const unmountSource = (await ids(right))[0];
  await block(right, unmountSource).hover();
  const rightHandle = await right.locator('[data-drag-handle]').boundingBox();
  await page.mouse.move(rightHandle.x + rightHandle.width / 2, rightHandle.y + rightHandle.height / 2);
  await page.mouse.down(); await page.mouse.move(rightHandle.x + 70, rightHandle.y + 40, { steps: 10 });
  await page.locator('.editor-drag-preview').waitFor();
  await page.getByRole('button', { name: "Unmount Bob's editor", exact: true }).evaluate(button => button.click());
  await page.waitForFunction(() => !document.querySelector('.editor-drag-preview,.editor-drop-indicator'));
  await page.mouse.up();
  check(await surface(left).count() === 1 && !await page.locator('html').evaluate(element => element.classList.contains('editor-is-dragging')), 'unmount disposes drag overlays and global source styling');

  await page.reload();
  await surface(left).focus();
  await page.keyboard.press('ControlOrMeta+a');
  await surface(left).evaluate(element => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/html', '<p><strong>Move me</strong></p><p>Between</p><p></p><p>After</p>');
    element.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  });
  const blank = surface(left).locator('[data-empty-paragraph]');
  await blank.waitFor();
  await converge();
  const [moving, between, empty, following] = await ids(left);
  await block(left, moving).hover();
  await handleFor(moving).waitFor();
  await blank.hover();
  const blankButton = left.locator(`[data-block-rail=${JSON.stringify(empty)}] .editor-rail-button`);
  await blankButton.waitFor();
  check(await blankButton.locator('.editor-rail-type').isVisible() && await blankButton.locator(':scope > .editor-glyph').count() === 0 && await handleFor(empty).count() === 0, 'the empty paragraph has a type icon and no six-dot grip');
  const emptyBounds = await blank.boundingBox();
  const followingBounds = await block(left, following).boundingBox();
  await blankButton.hover();
  await page.mouse.down();
  await page.mouse.move(emptyBounds.x + 60, emptyBounds.y + 3);
  await frames();
  check(await page.locator('.editor-drag-preview').count() === 0, 'starting from the type-only button does not drag the empty paragraph');
  await page.mouse.up();
  await blankButton.click();
  const blankMenu = left.locator('[data-command-menu]');
  await blankMenu.waitFor();
  check(await blankMenu.getAttribute('data-menu-target') === empty && await blankButton.getAttribute('aria-expanded') === 'true', 'the type-only button opens the empty paragraph actions');
  await page.keyboard.press('Escape');
  await blankMenu.waitFor({ state: 'detached' });
  await blank.click();
  await page.keyboard.press('Alt+F10');
  await blankMenu.waitFor();
  check(await blankMenu.getAttribute('data-menu-target') === empty && await handleFor(empty).count() === 0, 'the empty paragraph still exposes its actions by keyboard');
  await page.keyboard.press('Escape');
  await blankMenu.waitFor({ state: 'detached' });

  const replacement = '[data-drop-placement="replace-empty"]';
  await beginDrag(moving, empty, false, replacement);
  check(await blank.evaluate(el => {
    const frame = getComputedStyle(el, '::after');
    return frame.borderTopStyle === 'dashed' && frame.borderRadius === '4px' && frame.top === '0px' && frame.bottom === '0px';
  }), 'the dashed frame fits the empty paragraph and matches the regular placeholder');
  check(await placeholder.count() === 0 && (await block(left, following).boundingBox()).y === followingBounds.y, 'replacement leaves the next paragraph in place');
  check(await block(left, moving).getAttribute('data-drag-source') === 'true', 'the source dims because replacement changes the document');
  await page.mouse.move(emptyBounds.x + 45, emptyBounds.y + emptyBounds.height - 2);
  await frames();
  check(await blank.getAttribute('data-drop-placement') === 'replace-empty', 'both halves of the empty paragraph replace the same slot');
  await page.mouse.up();
  await at(moving, 1);
  check(JSON.stringify(await ids(left)) === JSON.stringify([between, moving, following]) && await block(left, moving).locator('strong').textContent() === 'Move me', 'drop replaces only the blank and keeps source identity and formatting');
  check(await page.locator(replacement).count() === 0, 'release clears the replacement frame');
  await page.keyboard.press('ControlOrMeta+z');
  await at(moving, 0);
  check(JSON.stringify(await ids(left)) === JSON.stringify([moving, between, empty, following]), 'one undo restores both the source order and the empty paragraph');
  await beginDrag(moving, empty, true, replacement);
  await surface(right).evaluate((element, id) => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const leaf = entry.state.leaves.find(leaf => leaf.id === id);
    entry.callback(JSON.stringify({ kind: 'text', start: leaf.start, end: leaf.start, text: 'Peer text', anchor: leaf.start + 9, focus: leaf.start + 9 }));
  }, empty);
  await page.locator(replacement).waitFor({ state: 'detached' });
  await page.keyboard.press('Escape');
  await page.mouse.up();
  await converge();
  check(await block(left, empty).textContent() === 'Peer text' && (await ids(left))[0] === moving, 'an edited target loses its replacement frame without losing the peer text');
  await block(left, empty).hover();
  await handleFor(empty).waitFor();
  check(await handleFor(empty).isVisible(), 'a filled paragraph gets its drag handle back');
  check(errors.length === 0, `no browser exceptions: ${errors.join(', ')}`);
  console.log(`Block sorting passed (${assertions} assertions; ${engine}). Evidence: ${output}`);
} catch (error) {
  console.error(await page.locator('body').innerText());
  throw error;
} finally {
  await context.close();
  await browser.close();
}

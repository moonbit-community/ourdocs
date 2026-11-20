import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {resolve} from 'node:path';
import {chromium, webkit} from 'playwright';
import {chooseBlockType} from './editor-test-actions.mjs';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const browser = await ({chromium, webkit}[engine]).launch({headless:true});
const context = await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page = await context.newPage(), errors = [];
page.on('pageerror', error => errors.push(error.message));
const panel = page.locator('[data-editor-panel="editor.left"]'), surface = panel.locator('.blocks-surface');
const output = resolve('.preview/editor-typography-'+engine);
await mkdir(output,{recursive:true});
const frames = () => page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions = 0;
const check = (value,message) => {assert.ok(value,message);assertions++;};
async function reset() {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface.click(); await page.keyboard.press('ControlOrMeta+a'); await page.keyboard.press('Backspace');
  await chooseBlockType(panel,'paragraph');
  await frames();
}
async function pasteHTML(html) {
  await surface.evaluate((el,html)=>{
    const data = new DataTransfer(); data.setData('text/html',html);
    const event = new Event('paste',{bubbles:true,cancelable:true});
    Object.defineProperty(event,'clipboardData',{value:data});el.dispatchEvent(event);
  },html);
  await frames();
}
try {
  await reset(); await page.keyboard.insertText('/');
  const menu = panel.locator('[data-command-menu]'); await menu.waitFor(); await frames();
  const ids = await menu.locator('[data-command-id]').evaluateAll(nodes=>nodes.map(el=>el.dataset.commandId));
  check(['heading2','heading3','heading4'].every(id=>ids.includes(id))&&!ids.includes('heading1'),'ordinary insertion offers section levels H2–H4');
  check(await menu.locator('.ui-menu-items').evaluate(el=>getComputedStyle(el).scrollbarGutter)==='auto','compact menus do not reserve a stable gutter');
  const insets = await menu.evaluate(el=>{
    const r=el.getBoundingClientRect(),item=el.querySelector('.ui-menu-item').getBoundingClientRect();
    const items=el.querySelector('.ui-menu-items');
    return {left:item.left-r.left,right:r.right-item.right,overflow:items.scrollHeight>items.clientHeight};
  });
  check(insets.overflow||Math.abs(insets.left-insets.right)<1,'fitting menu items retain symmetric horizontal insets');
  await page.setViewportSize({width:390,height:500}); await frames();
  check(await menu.locator('.ui-menu-items').evaluate(el=>el.scrollHeight>el.clientHeight),'short viewports retain an actually scrollable menu');
  await menu.locator('[data-command-id=divider]').scrollIntoViewIfNeeded();
  check(await menu.locator('[data-command-id=divider]').isVisible(),'the final item remains reachable');
  await page.screenshot({path:output+'/menu-mobile.png'});
  await page.keyboard.press('Escape');
  await reset(); await page.setViewportSize({width:1440,height:1000});
  await page.keyboard.type('#### '); await surface.locator('h4').waitFor(); await frames();
  await page.keyboard.insertText('Fourth level'); await frames();
  check(await surface.locator('h4').textContent()==='Fourth level','Markdown H4 input removes only its prefix');
  await page.keyboard.press('ControlOrMeta+z'); await frames();
  await page.keyboard.press('ControlOrMeta+Shift+z'); await frames();
  check(await surface.locator('h4').textContent()==='Fourth level','H4 text and type survive undo and redo');
  await reset(); await page.keyboard.insertText('/h1');
  await panel.locator('[data-command-id=heading1]').click(); await surface.locator('h1').waitFor();
  check(await surface.locator('h1').count()===1,'explicit H1 search remains available');
  await reset();
  await pasteHTML('<h1>Document title</h1><h2>Section</h2><h3>Subsection</h3><h4>Detail</h4><ul><li>Bullet</li></ul>');
  const kinds = await surface.locator('[data-block-id]').evaluateAll(nodes=>nodes.map(el=>el.tagName));
  check(['H1','H2','H3','H4'].every(tag=>kinds.includes(tag)),'rich clipboard retains all four heading levels');
  await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.right"] h4')?.textContent==='Detail');
  check(await page.locator('[data-editor-panel="editor.right"] li').textContent()==='Bullet','collaboration keeps H4 distinct from bulleted lists');
  for(const [width,sizes] of [[1440,[32,26,22,18]],[390,[27,24,21,18]]]) {
    await page.setViewportSize({width,height:1000});
    const actual=await surface.locator('h1,h2,h3,h4').evaluateAll(nodes=>nodes.map(el=>parseFloat(getComputedStyle(el).fontSize)));
    check(JSON.stringify(actual)===JSON.stringify(sizes),'heading hierarchy matches the intended scale at '+width+'px');
  }
  await page.setViewportSize({width:1440,height:1000});
  await page.screenshot({path:output+'/headings-desktop.png',fullPage:true});
  await reset(); await chooseBlockType(panel,'code-block'); await surface.locator('.blocks-code-controls').waitFor();
  await page.keyboard.insertText('fn main {\n  println("Hello")\n}');
  for(const theme of ['light','dark']) {
    await page.evaluate(theme=>document.documentElement.dataset.theme=theme,theme);
    const paint=await panel.evaluate(el=>{
      const header = getComputedStyle(el.querySelector('.blocks-code-controls'));
      const body = getComputedStyle(el.querySelector('.blocks-code-body'));
      const channels = header.backgroundColor.match(/\d+/g).map(Number);
      return {
        background: header.backgroundColor,
        sourceBackground: body.backgroundColor,
        border: header.borderTopColor,
        sourceBorder: body.borderTopColor,
        brightness: Math.max(...channels),
      };
    });
    check(paint.background === paint.sourceBackground && paint.border === paint.sourceBorder,
      'code header and source share their ' + theme + ' palette');
    if(theme==='dark')check(paint.brightness<80,'dark code header has no bright surface');
    await page.screenshot({path:output+'/code-'+theme+'.png'});
  }
  check(errors.length===0,'no browser errors: '+errors.join('; '));
  console.log(`Editor typography passed (${assertions} assertions; ${engine}). Evidence: ${output}`);
} catch(error) {
  console.error(await surface.innerText());
  await page.screenshot({path:output+'/failure.png',fullPage:true});
  throw error;
} finally {await context.close();await browser.close();}

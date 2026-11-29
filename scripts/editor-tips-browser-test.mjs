import {openBlockActions} from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import {chromium} from 'playwright';
const browser=await chromium.launch({headless:true});
try{
 const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce',permissions:['clipboard-read','clipboard-write']});const page=await context.newPage();
 const errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4503');
 const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
 await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/bullet');await panel.locator('[data-command-id=bulleted-list]').click();
 const item=await surface.locator('li [data-block-id]').getAttribute('data-block-id');
 await openBlockActions(panel,item);
 const tips=panel.locator('[data-tips]');await tips.waitFor();const initial=await tips.getAttribute('data-tip-index');const originalHeight=(await tips.boundingBox()).height;
 await page.mouse.move(5,5);await page.waitForFunction(index=>document.querySelector('[data-tips]')?.dataset.tipIndex!==index,initial,{timeout:18000});assert.equal((await tips.boundingBox()).height,originalHeight);
 await tips.hover();const paused=await tips.getAttribute('data-tip-index');await page.waitForTimeout(15500);assert.equal(await tips.getAttribute('data-tip-index'),paused);
 const tipText=await tips.locator('[data-tip-active="true"]').innerText();
 await tips.locator('[data-tip-copy]').click();await page.locator('[data-toast-id="clipboard:copy"][data-toast-tone="success"]').getByText('Tip copied',{exact:true}).waitFor();
 const copied=await page.evaluate(()=>navigator.clipboard.readText());assert.equal(copied,tipText);assert.ok(copied.startsWith('💡'));
 await tips.locator('[data-tip-previous]').click();await page.waitForFunction(index=>document.querySelector('[data-tips]')?.dataset.tipIndex!==index,paused);
 await page.keyboard.press('Escape');await panel.locator('[data-command-menu]').waitFor({state:'hidden'});await openBlockActions(panel,item);
 await page.mouse.move(5,5);const reopened=await tips.getAttribute('data-tip-index');await page.waitForFunction(index=>document.querySelector('[data-tips]')?.dataset.tipIndex!==index,reopened,{timeout:18000});
 assert.deepEqual(errors,[]);console.log('Tips randomize, rotate, pause, copy with emoji, and resume after reopening.');
}finally{await browser.close();}

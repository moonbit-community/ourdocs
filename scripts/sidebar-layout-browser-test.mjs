import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {mkdir,mkdtemp,copyFile} from 'node:fs/promises';
import {existsSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {chromium,webkit} from 'playwright';
import {syntaxAssets} from './syntax-assets.mjs';
import {shellAssets} from './shell-assets.mjs';
import {stopChildServer,closeBrowser} from './browser-test-cleanup.mjs';
const root=resolve(import.meta.dirname,'..');await mkdir(join(root,'.preview'),{recursive:true});
const directory=await mkdtemp(join(root,'.preview/sidebar-layout-')),assets=join(directory,'public');await mkdir(assets);await syntaxAssets(assets);
for(const file of ['index.html','styles.css','favicon.svg','offline-worker.js'])await copyFile(join(root,'frontend/public',file),join(assets,file));
await writeEditorCss(root, assets);await copyFile(join(root,'_build/js/release/build/ourdocs/frontend/main/main.js'),join(assets,'app.js'));await shellAssets(assets);
const port=process.env.OURDOCS_SIDEBAR_PORT||'4550',base='http://127.0.0.1:'+port,env={...process.env,OURDOCS_DB:join(directory,'data.sqlite'),OURDOCS_ASSETS:assets,OURDOCS_PORT:port,OURDOCS_ORIGIN:base};
const dependencies=join(root,'.preview/editor-ci-deps');
if(process.platform==='linux'&&existsSync(join(dependencies,'root'))){const arch=process.arch==='arm64'?'aarch64-linux-gnu':'x86_64-linux-gnu';env.LD_LIBRARY_PATH=[join(dependencies,'root/usr/lib',arch),join(dependencies,'root/lib',arch),env.LD_LIBRARY_PATH].filter(Boolean).join(':');env.FONTCONFIG_FILE=join(dependencies,'fonts.conf');}
assert.equal(spawnSync(join(root,'_build/native/release/build/ourdocs/backend/seed/seed.exe'),[],{env,encoding:'utf8'}).status,0);
const desktop={width:1680,height:1000},wideDesktop={width:2560,height:1000};
const browser=await {chromium,webkit}[process.env.OURDOCS_BROWSER||'chromium'].launch({headless:true,env}),context=await browser.newContext({viewport:desktop,serviceWorkers:'block',reducedMotion:'reduce'}),page=await context.newPage(),errors=[];
page.on('pageerror',error=>errors.push(error.message));
const sidebar=page.locator('.sidebar'),resize=page.locator('[data-sidebar-resize]'),collapse=page.locator('[data-sidebar-toggle=collapse]'),expand=page.locator('[data-sidebar-toggle=expand]'),surface=page.locator('.blocks-surface');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const width=async()=>Math.round((await sidebar.boundingBox()).width);
const stored=()=>page.evaluate(()=>JSON.parse(localStorage.getItem('ourdocs.sidebar.v1:alice')));
async function sizeShell(available){
 const scrollbar=await page.locator('.app-shell').evaluate(el=>innerWidth-el.clientWidth);
 await page.setViewportSize({width:available+scrollbar,height:1000});await frames();
}
const widthLimits=()=>page.locator('.app-shell').evaluate(root=>{
 const maximum=Math.max(200,Math.min(480,root.clientWidth-580));
 return {automatic:Math.min(maximum,Math.max(200,innerWidth/4)),maximum};
});
let server,log='',assertions=0;
const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function aligned(label){
 const button=await collapse.locator('svg').boundingBox(),chevron=await page.locator('#space-switcher > .icon svg').boundingBox();
 check(Math.abs(button.x+button.width/2-chevron.x-chevron.width/2)<.6,label+': collapse and space-switcher icons share a center line: '+JSON.stringify({button,chevron,heading:await page.locator('.sidebar-heading').boundingBox(),control:await collapse.boundingBox(),switcher:await page.locator('#space-switcher').boundingBox()}));
 const topbarItem=await page.locator('.workspace-topbar .breadcrumbs li > a').first().boundingBox();
 const logo=await sidebar.locator('.brand-mark').boundingBox();
 for (const item of [button, logo]) {
  check(Math.abs(item.y + item.height / 2 - topbarItem.y - topbarItem.height / 2) < 1,
   label + ': the logo and collapse button share the topbar navigation center line');
 }
 const positions=await sidebar.evaluate(rail=>{
  const box=selector=>rail.querySelector(selector).getBoundingClientRect().toJSON();
  const links=[...rail.querySelectorAll('nav .nav-link')].map(link=>({
   row:link.getBoundingClientRect().toJSON(),
   alignedItem:(link.querySelector('.icon') ?? link.firstElementChild).getBoundingClientRect().toJSON(),
  }));
  return {rail:rail.getBoundingClientRect().toJSON(),brand:box('.brand-mark'),caption:box('.sidebar-open-heading .nav-caption'),
   selected:box('.document-link.selected'),action:box('.selected + .document-actions .document-more'),
   avatar:box('#space-switcher .space-avatar'),switcher:box('#space-switcher'),links};
 });
 const {rail,brand,caption,selected,action,avatar,switcher,links}=positions;
 const near=(left,right)=>Math.abs(left-right)<1;
 check([caption,avatar,...links.map(link=>link.alignedItem)].every(item=>near(item.left,brand.left)),label+': the logo, menu icons, group titles and space avatar align: '+JSON.stringify(positions));
 check([switcher,...links.map(link=>link.row)].every(item=>near(item.left,selected.left)&&near(item.right,selected.right)),label+': navigation highlights and the bottom switcher share the same row edges');
 const inset=selected.left-rail.left;
 check(inset>=8&&inset<20&&near(inset,rail.right-selected.right),label+': the selected background uses compact symmetric outer insets');
 check(brand.left>selected.left&&near(brand.left-selected.left,selected.right-action.right),label+': the selected background extends evenly past the logo column and trailing action');
}
async function toggleAtMidpoint(button){
 return button.evaluate(async control=>{
  const shell=control.closest('.app-shell'),sidebar=shell.querySelector('.sidebar'),main=shell.querySelector('.main-panel');
  const before=main.getBoundingClientRect().left;
  control.click();
  const deadline=performance.now()+1000;
  let transition,space;
  do{
   await new Promise(done=>requestAnimationFrame(done));
   transition=sidebar.getAnimations().find(animation=>animation.transitionProperty==='transform');
   space=shell.getAnimations().find(animation=>animation.transitionProperty==='--sidebar-space');
  }while(!transition&&performance.now()<deadline);
  if(!transition)throw new Error('Expected a sidebar transition');
  const duration=transition.effect.getTiming().duration;
  transition.pause();transition.currentTime=duration/4;
  if(space){
   space.pause();
   space.currentTime=duration/4;
  }
  const rail=sidebar.getBoundingClientRect();
  const frame={before,width:rail.width,right:rail.right,mainLeft:main.getBoundingClientRect().left,inert:sidebar.inert,spaceDelay:space?.effect.getTiming().delay};
  transition.finish();
  space?.finish();
  return {...frame,after:main.getBoundingClientRect().left};
 });
}
try{
 server=spawn(join(root,'_build/native/release/build/ourdocs/backend/server/server.exe'),[],{env,stdio:['ignore','pipe','pipe']});for(const stream of [server.stdout,server.stderr])stream.on('data',value=>log+=value);
 for(let i=0;i<100;i++){if(server.exitCode!==null)throw Error(log);try{if((await fetch(base+'/api/health')).ok)break;}catch{}await new Promise(done=>setTimeout(done,100));}
 await page.goto(base+'/documents/welcome');await page.getByLabel('Username or email',{exact:true}).fill('alice');await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await page.getByRole('button',{name:'Sign in',exact:true}).click();await surface.waitFor();await page.locator('[data-save-status=saved]').waitFor({ state: 'attached' });
 check(await width()===420,'desktop starts with a sidebar one quarter of the viewport');
 check(await resize.getAttribute('aria-valuemax')==='480'&&await resize.getAttribute('aria-valuenow')==='420','separator announces the actual width and cap on mount');
 for(const available of [830,840,1000,1132,1280,1440,1683,1920,2560]){
  await sizeShell(available);
  const viewport=page.viewportSize().width,gutter=Math.max(56,viewport*.05);
  const fullPaper=760+2*gutter;
  const {automatic,maximum}=await widthLimits();
  const [start,end]=await page.locator('.reading-area').evaluate(el=>{
   const style=getComputedStyle(el);
   return [parseFloat(style.paddingInlineStart),parseFloat(style.paddingInlineEnd)];
  });
  check(Math.abs(start-gutter)<.05&&Math.abs(end-gutter)<.05,`${available}px of available width gives equal ${gutter}px desktop gutters`);
  check(Math.abs((await sidebar.boundingBox()).width-automatic)<.05,`${available}px of available width gives a ${automatic}px automatic sidebar`);
  check(await resize.getAttribute('aria-valuemax')===String(maximum),'separator announces the maximum width after resizing the window');
  check(await resize.getAttribute('aria-valuenow')===String(Math.round(automatic)),'separator announces the automatic width after resizing the window');
  check((await page.locator('.main-panel').boundingBox()).width>=580,'automatic sidebar leaves at least 580px for the main column');
  if(available-automatic>=fullPaper){
   check((await page.locator('.document-paper').boundingBox()).width>=759.95,'growing the sidebar leaves the full document width and reading gutters');
  }
 }
 check((await stored())?.width==null,'resizing the window does not save a manual width');
 await page.setViewportSize({width:1377,height:1000});await frames();
 check(Math.abs((await sidebar.boundingBox()).width-344.25)<.05&&await resize.getAttribute('aria-valuemax')==='480','a 1377px viewport defaults to 344.25px and offers a 480px maximum');
 const separator=await resize.boundingBox(),dragX=separator.x+separator.width/2,dragY=separator.y+300;
 await page.mouse.move(dragX,dragY);await page.mouse.down();await page.mouse.move(dragX+200,dragY,{steps:8});
 check(await width()===480,'dragging can reach 480px at a 1377px viewport');
 await page.mouse.up();await frames();check((await stored()).width===480,'the maximum width persists after dragging');
 await resize.press('Enter');await frames();check(await width()===344&&(await stored()).width==null,'reset restores the proportional default');
 await page.setViewportSize(desktop);await frames();
 await page.mouse.move(1400,800);await page.locator('.workspace-topbar').click();await frames();await page.waitForTimeout(150);
 check(await collapse.evaluate(el=>getComputedStyle(el).opacity==='0'&&getComputedStyle(el).pointerEvents==='none'),'collapse action stays hidden outside sidebar hover and focus');
 await sidebar.hover();await page.waitForTimeout(150);
 check(await collapse.evaluate(el=>getComputedStyle(el).opacity==='1'),'hovering any part of the sidebar reveals its collapse action');
 await page.mouse.move(1400,800);await collapse.focus();await frames();
 check(await collapse.evaluate(el=>getComputedStyle(el).opacity==='1'),'keyboard focus reveals the collapse action');
 await aligned('Default width');
 check(await page.locator('#space-switcher').evaluate(el=>el.closest('.sidebar-bottom')!==null),'space switcher belongs to the bottom sidebar section');
 check(await page.locator('.user-row').evaluate(el=>el.closest('.workspace-topbar')!==null),'personal account actions belong to the top-right header');
 check(await page.locator('.workspace-topbar').getByRole('button',{name:'Sign out',exact:true}).count()===0,'sign out stays folded inside the account menu');
 await page.locator('#account-menu-trigger').click();await page.getByRole('menu',{name:'Account menu',exact:true}).waitFor();
 check(await page.getByRole('menuitem',{name:'Personal settings',exact:true}).count()===1&&await page.getByRole('menuitem',{name:'Sign out',exact:true}).count()===1,'account menu contains settings and sign out');
 await page.keyboard.press('Escape');await page.locator('#account-menu').waitFor({state:'hidden'});
 check(await page.locator('#account-menu-trigger').evaluate(el=>el===document.activeElement),'Escape restores the account-menu trigger');
 await page.locator('#account-menu-trigger').focus();await page.keyboard.press('ArrowDown');await page.locator('#account-menu').waitFor();
 check(await page.locator('#account-menu').evaluate(el=>el===document.activeElement),'account menu shares keyboard navigation');
 await page.keyboard.press('Escape');
 const breadcrumb=page.locator('[data-breadcrumb-title]');check(await breadcrumb.innerText()==='Welcome to our shared space','breadcrumb shows the real document title');
 check(!await breadcrumb.isVisible(),'the final breadcrumb is hidden while the page title is visible');
 await page.getByRole('button',{name:'Edit title: Welcome to our shared space',exact:true}).click();await page.getByLabel('Document title',{exact:true}).fill('Navigation title');await page.getByLabel('Document title',{exact:true}).blur();
 await page.waitForFunction(()=>document.querySelector('[data-breadcrumb-title]')?.textContent==='Navigation title');check(true,'saving the document title updates the breadcrumb');
 const pane = page.locator('.main-panel');
 const topbar = page.locator('.workspace-topbar');
 const paneBox = await pane.boundingBox();
 const sidebarTop = (await sidebar.boundingBox()).y;
 const topbarTop = (await topbar.boundingBox()).y;
 await pane.evaluate(el => { el.style.paddingBottom = '110vh'; });
 await page.mouse.move(paneBox.x + paneBox.width / 2, paneBox.y + paneBox.height / 2);
 await page.mouse.wheel(0, 250);
 await page.waitForFunction(() => document.querySelector('.main-panel').scrollTop > 0);
 check(await page.evaluate(() => window.scrollY === 0) &&
   (await sidebar.boundingBox()).y === sidebarTop && (await topbar.boundingBox()).y === topbarTop,
 'the document scrolls independently of the page, sidebar and top navigation');
 check(await pane.evaluate(el => {
   const style = getComputedStyle(el);
   const viewport = getComputedStyle(document.documentElement);
   return style.overflowY === 'auto' && style.overscrollBehaviorY === 'contain' &&
     viewport.overflowY === 'clip' && viewport.overscrollBehaviorY === 'auto' &&
     getComputedStyle(document.querySelector('.sidebar-tree')).overscrollBehaviorY === 'none';
 }), 'the document allows native vertical overscroll within the locked shell');
 const documentScroll = await pane.evaluate(el => el.scrollTop);
 await page.mouse.move(paneBox.x + paneBox.width / 2, topbarTop + 20);
 await page.mouse.wheel(0, 250);
 await frames();
 check(await pane.evaluate(el => el.scrollTop) === documentScroll, 'wheel input over the topbar leaves the document in place');

 await page.mouse.move(paneBox.x + paneBox.width / 2, paneBox.y + paneBox.height / 2);
 for (const direction of [-1, 1]) {
  const boundary = await pane.evaluate((el, direction) => {
   el.scrollTop = direction < 0 ? 0 : el.scrollHeight;
   return el.scrollTop;
  }, direction);
  await frames();
  await page.mouse.wheel(0, 190 * direction);
  await frames();
  check(await pane.evaluate(el => el.scrollTop) === boundary &&
    (await sidebar.boundingBox()).y === sidebarTop && (await topbar.boundingBox()).y === topbarTop &&
    await page.evaluate(() => window.scrollY === 0),
  `wheel input at the ${direction < 0 ? 'top' : 'bottom'} document boundary leaves the shell pinned`);
 }
 await pane.evaluate(el => { el.scrollTop = 0; el.style.removeProperty('padding-bottom'); });
 await frames();
 await page.locator('#space-switcher').click();await page.locator('#space-switcher-panel').waitFor();
 const popup=await page.locator('#space-switcher-panel').boundingBox(),switcher=await page.locator('#space-switcher').boundingBox();
 check(popup.y+popup.height<=switcher.y+1,'bottom space switcher opens upward without clipping');
 await page.keyboard.press('Escape');
 check(await resize.getAttribute('role')==='separator'&&await resize.getAttribute('aria-orientation')==='vertical','resize edge exposes keyboard separator semantics');
 await surface.evaluate(el=>{window.originalSidebarEditor=el;window.originalSidebarEntry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id);});
 let box=await resize.boundingBox();await page.mouse.move(box.x+box.width/2,box.y+300);await page.mouse.down();await page.mouse.move(box.x+box.width/2-100,box.y+300,{steps:8});
 check(await width()===320,'pointer dragging resizes immediately before release');
 await page.mouse.up();await frames();check((await stored()).width===320,'release persists the new width');
 check(await resize.getAttribute('aria-valuenow')==='320','separator announces the current width');
 await aligned('Resized width');
 await sizeShell(830);check(await width()===(await widthLimits()).maximum&&(await stored()).width===320,'a narrow desktop clamps the manual width without overwriting it');
 await page.setViewportSize(desktop);await frames();check(await width()===320,'the manual width returns as space becomes available');
 await page.reload();await surface.waitFor();check(await width()===320,'refresh restores the chosen width');
 await surface.evaluate(el=>{window.originalSidebarEditor=el;window.originalSidebarEntry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id);});
 await sidebar.hover();await collapse.hover();await page.waitForTimeout(650);await page.locator('[data-ui-tooltip]').filter({visible:true}).waitFor();await collapse.click();await expand.waitFor();check(!(await sidebar.isVisible()),'collapse removes the sidebar from layout');
 check(await pane.evaluate(el=>el.scrollHeight===el.clientHeight),'collapsing the left sidebar leaves no scroll range for a short document');
 await page.waitForTimeout(650);check(await page.locator('[data-ui-tooltip]').filter({visible:true}).count()===0,'clicking collapse retires the hidden trigger hint and does not reveal a programmatically focused expand hint');
 check(await expand.evaluate(el=>document.activeElement===el),'collapse moves focus to the visible expand control');
 check((await stored()).collapsed===true,'collapse preference is persisted');
 check(await surface.evaluate(el=>el===window.originalSidebarEditor&&document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id)===window.originalSidebarEntry),'collapse keeps the current document editor and input session mounted');
 await expand.click();await collapse.waitFor();check(await width()===320,'expanding restores the previous width');
 check(await collapse.evaluate(el=>document.activeElement===el),'expanding restores focus to the sidebar control');
 await page.emulateMedia({reducedMotion:'no-preference'});
 for(const [toggle,closing] of [[collapse,true],[expand,false]]){
  const frame=await toggleAtMidpoint(toggle);
  check(frame.right>0&&frame.right<320&&Math.abs(frame.width-320)<1,'the fixed-width sidebar slides independently: '+JSON.stringify(frame));
  check(frame.mainLeft===0&&frame.before===(closing?320:0)&&frame.after===(closing?0:320)&&frame.spaceDelay===(closing?undefined:220),'the document widens before the sidebar exits and narrows after the sidebar enters: '+JSON.stringify(frame));
  check(frame.inert===closing,'the closing sidebar leaves the tab order immediately');
 }
 await page.emulateMedia({reducedMotion:'reduce'});
 await resize.focus();await page.keyboard.press('ArrowRight');await frames();check(await width()===328,'Right arrow increases width');
 await page.keyboard.press('Shift+ArrowLeft');await frames();check(await width()===296,'Shift arrow uses the larger width increment');
 await page.keyboard.press('Home');await frames();check(await width()===200,'Home selects minimum width');
 await aligned('Minimum width');
 await page.keyboard.press('End');await frames();check(await width()===480,'End selects the 480px maximum when the main column fits');
 await page.keyboard.press('Enter');await frames();check((await stored()).width==null&&await width()===420,'Enter restores automatic sizing');
 await sizeShell(1000);check(await width()===Math.round((await widthLimits()).automatic),'reset width follows the viewport');
 await resize.focus();await page.keyboard.press('End');await frames();check(await width()===420,'End leaves 580px for the main column at 1000px of available width');
 await page.keyboard.press('Enter');await frames();
 box=await resize.boundingBox();await page.mouse.move(box.x+box.width/2,box.y+200);await page.mouse.down();await page.mouse.move(box.x+80,box.y+200);await page.keyboard.press('Escape');await page.mouse.up();await frames();
 check(await width()===Math.round((await widthLimits()).automatic)&&(await stored()).width==null,'Escape cancels a resize without saving the intermediate width');
 await resize.focus();await page.keyboard.press('ArrowRight');await frames();await resize.dblclick();await frames();check(await width()===Math.round((await widthLimits()).automatic),'double-click resets the width');
 await page.screenshot({path:join(directory,'expanded.png')});
 await sidebar.hover();await collapse.click();await expand.waitFor();await page.waitForFunction(()=>JSON.parse(localStorage.getItem('ourdocs.sidebar.v1:alice')).collapsed);await page.reload();await expand.waitFor();check(!(await sidebar.isVisible()),'collapsed state survives refresh');
 await page.getByRole('link',{name:'Product & Design',exact:true}).click();await page.getByRole('heading',{name:'Product & Design',exact:true}).waitFor();
 check(await expand.isVisible(),'workspace navigation keeps the collapsed preference');
 await expand.click();await collapse.waitFor();
 await page.goto(base+'/documents/welcome');await surface.waitFor();
 await page.setViewportSize(wideDesktop);await frames();check(await width()===480,'automatic sizing survives reload and reaches its maximum on a wide viewport');
 await resize.focus();await page.keyboard.press('End');await frames();
 await page.keyboard.press('ArrowLeft');await frames();check(await width()===472,'keyboard resize can save a manual width near the maximum');
 await sizeShell(1000);check(await width()===420,'narrowing the viewport applies the smaller cap to the saved width');
 await page.reload();await surface.waitFor();check(await width()===420,'reload respects the viewport cap on a wide manual preference');
 for(const width of [821,820,768,601,600]){
   await page.setViewportSize({width,height:844});await frames();
   check(await resize.isVisible()===(width>820),`resize edge follows the compact breakpoint at ${width}px`);
   const minimumTextWidth=width>820?468:480;
   check((await page.locator('.document-paper').boundingBox()).width>=minimumTextWidth,`reader keeps at least ${minimumTextWidth}px of text space at ${width}px`);
 }
 check((await stored()).width===472,'compact layout does not overwrite the desktop preference');
 await page.setViewportSize(wideDesktop);await frames();check(await width()===472,'wider viewport restores the preferred sidebar width after reload');
 await page.setViewportSize({width:390,height:844});await frames();check(!(await resize.isVisible()),'mobile layout removes the desktop resize edge');
 check(await page.locator('.reading-area').evaluate(el=>getComputedStyle(el).paddingInlineStart==='20px'),'phone layouts keep compact reading gutters');
 check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'mobile sidebar does not create horizontal overflow');
 const mobileNavigation=page.locator('#workspace-sidebar-navigation-trigger');
 const mobilePanel=page.locator('#workspace-sidebar-navigation');
 check(await page.locator('#space-switcher .space-trigger-name').isHidden(),'mobile uses the space icon without the workspace name');
 const preference=await stored();
 const sheetStyle = panel => panel.evaluate(el => {
  const style = getComputedStyle(el), header = getComputedStyle(el.querySelector('.ui-bottom-sheet-header'));
  return [style.width,style.height,style.backgroundColor,style.borderTopLeftRadius,
   getComputedStyle(el,'::backdrop').backgroundColor,header.padding,header.borderBottomWidth];
 });
 const sheetMotion = panel => panel.evaluate(async el => {
  const motion = el.getAnimations().find(animation => animation.animationName === 'ui-bottom-sheet-enter');
  if(!motion)return null;
  const data = [motion.effect.getKeyframes()[0].translate,motion.effect.getTiming().duration];
  await motion.finished;
  return data;
 });
 await page.emulateMedia({reducedMotion:'no-preference'});
 await mobileNavigation.click();
 await mobilePanel.waitFor();
 const navigationMotion = await sheetMotion(mobilePanel);
 const navigationStyle = await sheetStyle(mobilePanel);
 check(navigationMotion?.[0]==='0px 100%','mobile navigation slides up from the bottom edge');
 check(await mobilePanel.evaluate(panel=>panel.matches(':modal')&&Math.abs(panel.getBoundingClientRect().bottom-innerHeight)<1),
   'mobile sidebar uses a modal sheet attached to the bottom edge');
 check(await mobilePanel.locator('.document-link[href="/documents/welcome"]').isVisible(),'mobile sidebar opens the document navigation');
 await page.keyboard.press('Escape');
 await mobilePanel.waitFor({state:'hidden'});
 check(await mobileNavigation.evaluate(button=>button===document.activeElement),'dismissing mobile navigation returns focus');
 await mobileNavigation.click();
 await mobilePanel.locator('.document-link[href="/documents/product-notes"]').click();
 await page.waitForURL('**/documents/product-notes');
 await mobilePanel.waitFor({state:'hidden'});
 check(JSON.stringify(await stored())===JSON.stringify(preference),'mobile navigation preserves the desktop sidebar preference');
 const bell=page.locator('#notification-bell');
 const inbox=page.locator('#notification-inbox');
 await bell.click();
 await inbox.waitFor();
 check(JSON.stringify(await sheetMotion(inbox))===JSON.stringify(navigationMotion) &&
   JSON.stringify(await sheetStyle(inbox))===JSON.stringify(navigationStyle),
   'mobile notifications share the navigation sheet surface and motion');
 check(await inbox.evaluate(panel=>panel.matches(':modal')&&Math.abs(panel.getBoundingClientRect().bottom-innerHeight)<1),
   'the narrow notification inbox opens as a bottom sheet');
 await inbox.getByRole('button',{name:'Close notifications'}).click();
 await inbox.waitFor({state:'hidden'});
 check(await bell.evaluate(button=>button===document.activeElement),'dismissing notifications returns focus to the bell');
 await page.locator('#reader-actions-trigger').click();
 await page.locator('#reader-actions').getByRole('button',{name:'Document outline',exact:true}).click();
 const outlineSheet=page.locator('.comments-dialog[open]');
 await outlineSheet.waitFor();
 check(JSON.stringify(await sheetMotion(outlineSheet))===JSON.stringify(navigationMotion) &&
   JSON.stringify(await sheetStyle(outlineSheet))===JSON.stringify(navigationStyle),
   'document tools share the same mobile sheet surface and motion');
 await page.keyboard.press('Escape');
 await outlineSheet.waitFor({state:'hidden'});
 await page.emulateMedia({reducedMotion:'reduce'});
 await bell.click();
 await inbox.locator('xpath=self::*[@open]').waitFor();
 check(await sheetMotion(inbox)===null,'the sheets respect reduced motion');
 await page.keyboard.press('Escape');
 await inbox.waitFor({state:'hidden'});
 await page.setViewportSize({width:320,height:844});await frames();
 check(await page.locator('.workspace-topbar .ui-select').count()===0,'the smallest header leaves room for the workspace name');
 await page.locator('#account-menu-trigger').click();await page.getByRole('menuitem',{name:'Preferences',exact:true}).click();
 await page.getByRole('heading',{name:'Preferences',exact:true}).waitFor();
 check(await page.locator('#settings-language-trigger').isVisible(),'account Preferences keeps the language control available');
 await page.goto(base+'/documents/welcome');await surface.waitFor();
 await page.screenshot({path:join(directory,'mobile.png')});
 await page.setViewportSize({width:1440,height:1000});await page.evaluate(()=>document.documentElement.dataset.theme='dark');await frames();await page.screenshot({path:join(directory,'dark.png')});
 check(errors.length===0,'no browser errors: '+errors.join('; '));
 console.log('Sidebar layout passed ('+assertions+' assertions). Evidence: '+directory);
}finally{await context.close();await closeBrowser(browser);if(server)await stopChildServer(server);}

// Browser acceptance helpers exercise the same contextual controls as a writer.
export async function revealTableControls(control, { refreshHover = false } = {}) {
  // A passive control may still be in its exit grace period. Refresh content
  // ownership unless a menu or selection explicitly pins the control.
  if (!refreshHover && await control.evaluate(el =>
    el.dataset.hoverPinned === 'true' && getComputedStyle(el).pointerEvents !== 'none')) return;
  const {table,owner}=await control.evaluate(el=>({table:el.closest('[data-table-id]').dataset.tableId,owner:el.closest('.blocks-surface').id}));
  const page=control.page(),block=page.locator('[id='+JSON.stringify(owner)+'] [data-table-id='+JSON.stringify(table)+']');
  const cell=block.locator(':scope > .blocks-table-scroller > .blocks-table-grid > table > tbody > tr').first().locator(':scope > th,:scope > td').first();
  await cell.scrollIntoViewIfNeeded();const box=await cell.boundingBox();
  await page.mouse.move(5,5);await page.mouse.move(box.x+Math.min(40,box.width/2),box.y+Math.min(18,box.height/2));
  await page.waitForFunction(({owner,table})=>[...document.getElementById(owner).querySelectorAll('[data-table-id]')].find(el=>el.dataset.tableId===table)?.hasAttribute('data-table-hover'),{owner,table});
}

export async function hoverTableControls(block) {
  const zone=block.locator('[data-table-handle-zone=column]'),page=block.page();
  await zone.scrollIntoViewIfNeeded();const box=await zone.boundingBox();
  // Axis buttons intentionally cover this semantic gutter; move the pointer
  // through the real surface instead of demanding the background be topmost.
  await page.mouse.move(box.x+Math.min(60,box.width/2),box.y+box.height/2);
}

export async function selectWholeTable(block) {
  const page=block.page(),corner=block.locator(':scope > [data-table-axis-controls] > [data-table-axis=table]');
  const owner=await block.evaluate(el=>el.closest('.blocks-surface').id);
  const tools=page.locator('[data-table-selection='+JSON.stringify(owner)+']');
  for(let attempt=0;attempt<3&&await tools.count();attempt++){await page.keyboard.press('Escape');await page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));}
  // The preceding selection can still pin the corner until the next render.
  await revealTableControls(corner, { refreshHover: true });
  await corner.click();
  await tools.locator('[data-grid-toolbar]').waitFor();
  return tools;
}

export async function openTableActions(block) {
  const tools=await selectWholeTable(block);await tools.locator('[data-grid-action=more]').click();
  const menu=tools.locator('[data-menu-component]');await menu.waitFor();return menu;
}

export async function openBlockActions(scope, block) {
  const surface=scope.locator('.blocks-surface');
  const selected=await surface.evaluate(el=>{const state=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state;return state.anchor!==state.focus;});
  if(selected){
    // Selection tools deliberately suppress handle hover. The documented
    // keyboard command opens block actions without discarding that selection.
    await surface.press('Alt+F10');
  }else{
    await surface.locator(`[data-block-id=${JSON.stringify(block)}]`).hover();
    await scope.locator(`[data-block-rail=${JSON.stringify(block)}] .editor-rail-button`).click();
  }
  await scope.locator('[data-command-menu]').waitFor();
}

export async function chooseBlockType(scope, command) {
  const surface=scope.locator('.blocks-surface'),page=typeof scope.page==='function'?scope.page():scope;
  for(let attempt=0;attempt<4&&await scope.locator('[data-command-menu]').count();attempt++){await surface.press('Escape');await page.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));}
  const block=await surface.evaluate(element=>{
    const state=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
    return state.leaves.find(leaf=>state.focus<=leaf.start+leaf.text.length)?.id||state.leaves.at(-1).id;
  });
  await surface.locator('[data-block-id]').evaluateAll((elements,block)=>{
    const el=elements.find(el=>el.dataset.blockId===block);el?.scrollIntoView({block:'nearest'});
  },block);
  await openBlockActions(scope,block);
  if(['duplicate','delete','indent-list','outdent-list','move-up','move-down','insert','insert-before'].includes(command)){
    await scope.locator(`[data-command-menu] > .ui-menu-items [data-command-id=${JSON.stringify(command)}]`).click();
    await scope.locator('[data-command-menu]').waitFor({state:'hidden'});return;
  }
  if(command==='divider'||command==='image'){
    await scope.locator('[data-command-id=insert]').click();
    await scope.locator('[data-command-menu]').waitFor({state:'hidden'});
    await surface.pressSequentially('/'+command);
    await scope.locator(`[data-command-menu] [data-command-id=${JSON.stringify(command)}]`).click();
    await scope.locator('[data-command-menu]').waitFor({state:'hidden'});return;
  }
  const current=await scope.locator(`[data-block-rail=${JSON.stringify(block)}] .editor-rail-button`).getAttribute('data-block-type');
  const quoted=await surface.locator(`[data-block-id=${JSON.stringify(block)}]`).evaluate(el=>!!el.closest('blockquote'));
  if(command==='quote'&&quoted){
    await surface.press('Escape');await scope.locator('[data-command-menu]').waitFor({state:'hidden'});
    const box=await surface.locator(`[data-block-id=${JSON.stringify(block)}]`).evaluate(el=>el.closest('blockquote').getBoundingClientRect().toJSON());
    const quoteId=await surface.locator(`[data-block-id=${JSON.stringify(block)}]`).evaluate(el=>el.closest('blockquote').dataset.quoteId);
    await page.mouse.move(5,5);await scope.locator('[data-block-rail]').waitFor({state:'detached'});
    await page.mouse.move(box.x+2,box.y+Math.min(10,box.height/2));await scope.locator(`[data-block-rail=${JSON.stringify(quoteId)}] button`).click();
    await scope.locator('[data-command-id=unwrap]').click();await scope.locator('[data-command-menu]').waitFor({state:'hidden'});return;
  }
  if(current===command){
    await surface.press('Escape');
    await scope.locator('[data-command-menu]').waitFor({state:'hidden'});
    return;
  }
  await scope.locator('[data-command-id=turn]').click();
  await scope.locator(`[data-menu-depth="1"] [data-command-id=${JSON.stringify(command)}]`).click();
  // A command click queues rendering; the old menu can still capture Enter.
  await scope.locator('[data-command-menu]').waitFor({state:'hidden'});
}

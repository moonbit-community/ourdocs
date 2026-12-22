///|
/// Block and grid drags share preview rendering and cleanup.
/// Hit testing and the domain move remain with their respective controllers.
#external
priv type DragFeedback

///|
extern "js" fn create_drag_feedback(
  owner : String,
  source : String,
  axis : String,
) -> DragFeedback =
  #|(owner,source,axis)=>{
  #| const root=document.getElementById(owner),block=[...(root?.querySelectorAll('[data-block-id],[data-quote-id],[data-table-id]')||[])].find(el=>(el.dataset.blockId||el.dataset.quoteId||el.dataset.tableId)===source);
  #| const selected=axis==='block'?[block?.parentElement?.matches('li')?block.parentElement:block]:[...(root?.querySelectorAll('[data-cell-selected]')||[])];
  #| const sources=selected.filter(Boolean),preview=document.createElement('div');preview.className='editor-drag-preview';preview.setAttribute('aria-hidden','true');preview.dataset.dragPreview=axis;
  #| const clean=node=>{
  #|   const copy=node.cloneNode(true);
  #|   for(const control of copy.querySelectorAll('button,[data-resize-column],.blocks-code-controls')){
  #|     if(control.matches('.attachment-open')){
  #|       const details=document.createElement('div');details.className='attachment-info';
  #|       details.append(...control.querySelectorAll(':scope > .attachment-badge, :scope > .attachment-details'));control.replaceWith(details);
  #|     }else control.remove();
  #|   }
  #|   for(const element of [copy,...copy.querySelectorAll('*')]){
  #|     element.removeAttribute('id');element.removeAttribute('contenteditable');element.removeAttribute('tabindex');
  #|     for(const name of element.getAttributeNames())if(name.startsWith('data-')||name.startsWith('aria-'))element.removeAttribute(name);
  #|     element.style.removeProperty('anchor-name');
  #|   }
  #|   return copy;
  #| };
  #| const table=axis==='block'?(block?.matches('[data-table-id]')?block.querySelector('table'):null):sources[0]?.closest('table');
  #| const tableNodes=selector=>[...table.querySelectorAll(selector)].filter(node=>node.closest('table')===table);
  #| if(table){
  #|   const wrapper=document.createElement('div');wrapper.className='blocks-table editor-drag-grid';
  #|   const clone=table.cloneNode(false),group=document.createElement('colgroup'),body=document.createElement('tbody');
  #|   const allCols=tableNodes('col'),selectedIds=[...table.closest('[data-table-id]').querySelectorAll('[data-table-axis=column][aria-pressed=true]')].filter(button=>button.dataset.tableOwner===table.dataset.tableContent).map(button=>button.dataset.tableTarget),selectedColumns=allCols.filter(col=>axis!=='column'||selectedIds.includes(col.dataset.tableColumn));
  #|   const tracks=table.parentElement.querySelector(':scope > [data-table-column-tracks]')?.children;
  #|   let width=0;for(const original of selectedColumns){const col=document.createElement('col'),index=allCols.indexOf(original),w=tracks?.[index]?.getBoundingClientRect().width||original.getBoundingClientRect().width||parseFloat(original.style.width)||80;col.style.width=w+'px';width+=w;group.append(col);}
  #|   const rows=tableNodes('tr').filter(row=>axis!=='row'||row.querySelector('[data-cell-selected]')).slice(0,6);
  #|   for(const row of rows){const tr=document.createElement('tr');for(const original of row.children){if(axis==='column'&&!original.hasAttribute('data-cell-selected'))continue;const cell=clean(original);cell.style.height=Math.min(72,original.getBoundingClientRect().height)+'px';tr.append(cell);}body.append(tr);}
  #|   clone.removeAttribute('data-table-content');clone.removeAttribute('data-table-alignment');clone.style.width=width+'px';clone.style.margin='0';clone.append(group,body);wrapper.append(clone);
  #|   const scale=Math.min(1,Math.max(120,Math.min(360,innerWidth-48))/Math.max(1,width));wrapper.style.width=width+'px';wrapper.style.transform=`scale(${scale})`;wrapper.style.transformOrigin='top left';
  #|   preview.style.width=Math.min(360,width*scale)+24+'px';preview.style.height=Math.min(160,rows.reduce((h,row)=>h+Math.min(72,row.getBoundingClientRect().height),0)*scale+20)+'px';preview.append(wrapper);
  #| }else if(block?.matches('[data-block-atomic=image]')){
  #|   const image=block.querySelector('img');
  #|   if(image){
  #|     const {width,height}=image.getBoundingClientRect();
  #|     const scale=Math.min(1,360/Math.max(1,width),120/Math.max(1,height));
  #|     const clone=image.cloneNode();
  #|     clone.removeAttribute('loading');
  #|     clone.style.inlineSize=width*scale+'px';
  #|     clone.style.aspectRatio=height>0 ? 'auto '+width+' / '+height : 'auto';
  #|     preview.classList.add('editor-drag-image');
  #|     preview.append(clone);
  #|   }
  #| }else if(block?.matches('[data-block-atomic=divider]'))preview.append(document.createElement('hr'));
  #| else if(sources[0]){preview.append(clean(sources[0]));preview.style.width=Math.min(360,sources[0].getBoundingClientRect().width)+'px';}
  #| const chrome=document.querySelector(`[data-editor-ui="${owner}"]`);chrome?.setAttribute('data-dragging','');if(axis!=='block')for(const node of sources)node.setAttribute('data-drag-source','true');document.documentElement.classList.add('editor-is-dragging');document.body.append(preview);
  #| const releaseInput=document[Symbol.for('ourdocs.blocks.input.v1')]?.suspendInput(owner)||(()=>{});
  #| let disposed=false;
  #| return {move(x,y){if(disposed)return;preview.style.left=`${Math.max(8,Math.min(x+14,innerWidth-preview.offsetWidth-8))}px`;preview.style.top=`${Math.max(8,Math.min(y+12,innerHeight-preview.offsetHeight-8))}px`;},dispose(){if(disposed)return;disposed=true;preview.remove();for(const node of sources)node.removeAttribute('data-drag-source');chrome?.removeAttribute('data-dragging');document.documentElement.classList.remove('editor-is-dragging');releaseInput();}};
  #|}

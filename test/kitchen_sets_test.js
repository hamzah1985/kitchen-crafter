'use strict';
const assert = require('node:assert/strict');
const { test, before, after } = require('node:test');
const { chromium } = require('playwright');
const { startFixture } = require('./compact_ui_test');
let browser, fixture;
before(async () => { fixture = await startFixture(); browser = await chromium.launch({ channel:'chrome', headless:true }); });
after(async () => { if (browser) await browser.close(); if (fixture) await new Promise(resolve => fixture.server.close(resolve)); });
async function dialog(t, width = 380) {
  const page = await browser.newPage({viewport:{width,height:724}}), errors=[];
  page.on('pageerror', error => errors.push(error.message));
  t.after(async () => {
    assert.deepEqual(errors, []);
    assert.deepEqual(await page.evaluate(() => window.__observerLoops), []);
    await page.close();
  });
  await page.goto(fixture.url);
  await page.locator('#workflowSets').click();
  await page.waitForSelector('.kc-set-card');
  return page;
}
async function ready(page) { await page.waitForFunction(() => !document.getElementById('setsPlace').disabled); }

async function holdNativeLengths(page) {
  await page.evaluate(() => {
    const bridge=window.sketchup;
    window.heldSetLengths=[];
    window.sketchup=new Proxy({}, {get(_o,name){
      if(name!=='cm_lengths')return bridge[name];
      return function(id,json){
        const entries=JSON.parse(json);
        if(entries.some(entry=>entry.text!=null)){heldSetLengths.push({id,entries});return;}
        setTimeout(()=>KCSLengths.receive(id,entries.map(e=>({id:e.id,mm:e.mm,text:String(e.mm)+' mm'}))),1);
      };
    }});
    KCSLengths.configure({factor:1,unit:'mm',decimals:0,signature:[2,0,0]});
  });
}

test('cabinet width edits update the run length without replacing editor controls',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.locator('.sets-run-length').evaluate(input=>{window.originalRunLength=input;});
  const width=page.locator('.sets-width').nth(1);
  await width.fill('500');await width.press('Tab');await ready(page);
  assert.equal(await page.locator('.sets-run-length').inputValue(),'3200');
  assert.equal(await page.evaluate(()=>originalRunLength.isConnected),true);
});

test('pending native lengths survive add, reorder, remove and select actions',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await holdNativeLengths(page);
  await page.locator('.sets-width').nth(1).evaluate(input=>{window.editedSetWidth=input;});
  await page.locator('.sets-width').nth(1).fill('850 mm');
  await page.getByRole('button',{name:'Add cabinet to main run'}).click();
  await page.locator('.kc-sets-row').nth(1).getByRole('button',{name:'Move cabinet later'}).click();
  await page.getByRole('button',{name:'Remove cabinet 6',exact:true}).click();
  await page.locator('.kc-sets-row select').nth(1).selectOption('pantry');
  await page.locator('#setsShape').selectOption('l');
  await page.locator('#setsUpperDesign').selectOption('glass');
  assert.equal(await page.locator('.kc-sets-row').count(),6);
  assert.equal(await page.locator('.kc-sets-row select').nth(1).inputValue(),'storage');
  assert.equal(await page.locator('#setsShape').inputValue(),'straight');
  assert.equal(await page.locator('#setsUpperDesign').inputValue(),'closed');
  assert.equal(await page.evaluate(()=>editedSetWidth.isConnected),true);
  await page.evaluate(()=>heldSetLengths.forEach(request=>KCSLengths.receive(request.id,[{id:'0',mm:850,text:'850 mm'}])));
  await page.locator('.sets-width').nth(1).dispatchEvent('change');await ready(page);
  await page.getByRole('button',{name:'Add cabinet to main run'}).click();await ready(page);
  await page.locator('#setsPlace').click();
  const recipe=await page.evaluate(()=>JSON.parse(__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop()[1]));
  assert.equal(recipe.modules.find(m=>m.id==='A2').width_mm,850);
  assert.equal(recipe.runs[0].clear_length_mm,4150);
});

test('typing a name or native width stops drawing and rejects the old completion',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.locator('#setsDraw').click();
  const call=await page.evaluate(()=>__bridgeCalls.filter(c=>c[0]==='cm_draw_kitchen_set').pop());
  await page.locator('#setsSaveName').fill('Renamed during drawing');
  await page.locator('#setsSaveName').press('Tab');
  assert.equal(await page.locator('#setsDraw').getAttribute('aria-pressed'),'false');
  assert.equal(await page.evaluate(c=>CM.kitchenSetDrawFinished(JSON.parse(c[1]),c[6]),call),false);
  assert.equal(await page.locator('#setsSaveName').inputValue(),'Renamed during drawing');
  await page.locator('#setsDraw').click();
  await holdNativeLengths(page);
  await page.locator('.sets-width').nth(1).fill('850 mm');
  assert.equal(await page.locator('#setsDraw').getAttribute('aria-pressed'),'false');
  assert.equal(await page.evaluate(()=>__bridgeCalls.filter(c=>c[0]==='cm_draw_kitchen_set_stop').length),2);
});

test('unchanged unit polling preserves open selectors and an in-progress width edit', async t => {
  const page = await dialog(t);
  await page.evaluate(() => CM.setUnits(10, 'cm', 1));
  await page.locator('[data-set-id=linear_compact]').click(); await ready(page);
  await page.evaluate(() => {
    const bridge = window.sketchup;
    window.sketchup = new Proxy({}, {get(_object, name) {
      if(name !== 'cm_lengths') return bridge[name];
      return function(id,json) {
        const rows=JSON.parse(json).map(entry=>{
          const mm=entry.text==null?entry.mm:Number(entry.text.replace(/\s*cm$/, ''))*10;
          return {id:entry.id,mm,text:(mm/10).toFixed(1)+' cm'};
        });
        setTimeout(()=>KCSLengths.receive(id,rows),1);
      };
    }});
    KCSLengths.configure({factor:10,unit:'cm',decimals:1,signature:[3,0,1]});
    window.originalSetSelect=document.querySelector('.kc-sets-row select');
    window.originalSetWidth=document.querySelectorAll('.sets-width')[1];
  });
  await page.locator('.kc-sets-row select').first().focus();
  await page.evaluate(() => {for(let i=0;i<8;i++)CM.setUnits(10,'cm',1);});
  assert.equal(await page.evaluate(()=>originalSetSelect.isConnected&&document.activeElement===originalSetSelect),true);
  const width=page.locator('.sets-width').nth(1);
  await width.fill('35.');
  await page.waitForFunction(()=>!originalSetWidth._kcsLength.pending);
  await page.evaluate(() => {for(let i=0;i<8;i++)CM.setUnits(10,'cm',1);});
  assert.equal(await page.evaluate(()=>originalSetWidth.isConnected&&document.activeElement===originalSetWidth),true);
  assert.equal(await width.evaluate(e=>Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').get.call(e)),'35.');
  await width.press('Tab'); await ready(page);
  await page.locator('#setsPlace').click();
  const recipe=await page.evaluate(()=>JSON.parse(__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop()[1]));
  assert.equal(recipe.modules.find(m=>m.id==='A2').width_mm,350);
});
test('five tabs and all twelve set cards fit narrow light and dark dialogs', async t => {
  const page = await dialog(t,340);
  assert.equal(await page.locator('.workflow-tabs [role=tab]').count(),5);
  assert.equal(await page.locator('.kc-set-card').count(),12);
  assert.match(await page.locator('#setsCatalogIntro').textContent(),/^12 complete sets with base and upper cabinets/);
  assert.equal(await page.locator('#setsUppers').count(),0,'upper cabinets are included as standard');
  assert.match(await page.locator('[data-set-id=l_small_family]').textContent(),/Separate refrigerator/);
  assert.equal(await page.locator('#kcCatalogPage').isVisible(),false);
  assert.equal(await page.locator('#viewpane').isVisible(),false);
  assert.equal(await page.locator('#setsPlace').isDisabled(),true);
  for(const width of [340,380,430]) for(const theme of ['light','dark']) {
    await page.setViewportSize({width,height:724});
    await page.evaluate(theme => document.documentElement.setAttribute('data-theme',theme),theme);
    const result = await page.evaluate(() => ({
      overflow:document.documentElement.scrollWidth-window.innerWidth,
      clipped:Array.from(document.querySelectorAll('.workflow-tabs button')).filter(el => el.scrollWidth>el.clientWidth+1).map(el=>el.id)
    }));
    assert.ok(result.overflow<=1,JSON.stringify(result)); assert.deepEqual(result.clipped,[]);
  }
  await page.locator('#workflowSets').focus(); await page.keyboard.press('ArrowRight');
  assert.equal(await page.locator('#workflowCustom').getAttribute('aria-selected'),'true');
  await page.keyboard.press('ArrowLeft');
  assert.equal(await page.locator('#workflowSets').getAttribute('aria-selected'),'true');
});

test('pending native width parsing blocks Save, Draw and Place until the exact edit is committed',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.evaluate(()=>{
    const bridge=window.sketchup;
    window.sketchup=new Proxy({}, {get(_o,name){
      if(name!=='cm_lengths')return bridge[name];
      return function(id,json){const entries=JSON.parse(json);
        if(entries.some(entry=>entry.text!=null)){window.pendingSetWidth={id,entries};return;}
        setTimeout(()=>KCSLengths.receive(id,entries.map(e=>({id:e.id,mm:e.mm,text:String(e.mm)+' mm'}))),1);
      };
    }});
    KCSLengths.configure({factor:1,unit:'mm',decimals:0,signature:[2,0,0]});
  });
  const width=page.locator('.sets-width').nth(1);await width.fill('850 mm');
  await page.evaluate(()=>['setsSave','setsDraw','setsPlace'].forEach(id=>document.getElementById(id).dispatchEvent(new MouseEvent('click',{bubbles:true}))));
  assert.equal(await page.evaluate(()=>__bridgeCalls.filter(c=>['cm_save_kitchen_set','cm_draw_kitchen_set','cm_build_auto_layout'].includes(c[0])).length),0);
  await page.evaluate(()=>KCSLengths.receive(pendingSetWidth.id,[{id:'0',mm:850,text:'850 mm'}]));
  await width.dispatchEvent('change');await ready(page);
  await page.locator('#setsPlace').click();
  const state=await page.evaluate(()=>({call:__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop(),
    invalid:Array.from(document.querySelectorAll('.kcs-native-length')).filter(e=>e.offsetParent!==null&&(e._kcsLength.pending||e.validationMessage)).map(e=>({value:e.value,message:e.validationMessage,pending:e._kcsLength.pending})),
    pending:window.pendingSetWidth,error:document.getElementById('setsError').textContent,
    invalidAll:Array.from(document.querySelectorAll('#kitchenSets input')).filter(e=>e.offsetParent!==null&&e.validationMessage).map(e=>({value:e.value,message:e.validationMessage})),
    disabled:document.getElementById('setsPlace').disabled,status:document.getElementById('setsStatus').textContent,calls:__bridgeCalls.slice(-6).map(c=>c[0])}));
  assert.ok(state.call,JSON.stringify(state));
  const recipe=JSON.parse(state.call[1]);assert.equal(recipe.modules.find(m=>m.id==='A2').width_mm,850);
});

test('a user can extend an existing set, remove cabinets, fit lengths and save reusable versions', async t => {
  const page=await dialog(t,340);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.getByRole('button',{name:'Add cabinet to main run'}).click();await ready(page);
  assert.equal(await page.locator('.kc-sets-row').count(),7);
  await page.getByRole('button',{name:'Remove cabinet 7',exact:true}).click();await ready(page);
  await page.locator('.sets-run-length').fill('3500');await page.locator('.sets-run-length').press('Tab');await ready(page);
  assert.match(await page.locator('#setsDimensions').textContent(),/3500 mm/);
  assert.equal(await page.locator('.sets-width').first().isDisabled(),true);
  await page.locator('#setsSaveName').fill('Studio kitchen');await page.locator('#setsSaveName').press('Tab');await ready(page);
  await page.locator('#setsStyle').selectOption('smooth');await ready(page);
  await page.locator('#setsSave').click();
  await page.waitForFunction(()=>document.getElementById('setsSave').textContent==='Update saved set');await ready(page);
  await page.locator('#setsBack').click();assert.equal(await page.locator('.kc-set-card').count(),13);
  await page.reload();await page.locator('#workflowSets').click();
  await page.locator('.kc-set-card').filter({hasText:'Studio kitchen'}).click();await ready(page);
  assert.equal(await page.locator('#setsStyle').inputValue(),'smooth');
  assert.match(await page.locator('#setsDimensions').textContent(),/3500 mm/);
  await page.locator('#setsSaveCopy').click();
  await page.waitForFunction(()=>document.getElementById('setsSaveName').value==='Studio kitchen copy');await ready(page);
  await page.locator('#setsBack').click();assert.equal(await page.locator('.kc-set-card').count(),14);
  await page.locator('#setsNew').click();await ready(page);
  assert.equal(await page.locator('.kc-sets-row').count(),2);
  await page.locator('#setsShape').selectOption('l');await ready(page);
  assert.equal(await page.locator('.kc-sets-run').count(),2);
  await page.locator('#setsPlace').click();
  const recipe=await page.evaluate(()=>JSON.parse(__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop()[1]));
  assert.equal(recipe.provenance.kitchen_set_custom,true);
  assert.deepEqual(recipe.modules.filter(m=>m.kind==='blind_corner').map(m=>m.width_mm),[1270,875]);
});

test('the set pencil passes the selected design and style and releases the controls on stop or completion', async t => {
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.locator('#setsStyle').selectOption('shaker');await ready(page);
  await page.locator('#setsDraw').click();
  assert.equal(await page.locator('#setsDraw').getAttribute('aria-pressed'),'true');
  assert.equal(await page.locator('#setsPlace').isDisabled(),true);
  let call=await page.evaluate(()=>__bridgeCalls.filter(c=>c[0]==='cm_draw_kitchen_set').pop());
  assert.equal(call[2],'shaker');assert.equal(JSON.parse(call[1]).preset_id,'linear_compact');
  await page.locator('#setsDraw').click();
  assert.equal(await page.evaluate(()=>__bridgeCalls.filter(c=>c[0]==='cm_draw_kitchen_set_stop').length),1);
  assert.equal(await page.locator('#setsDraw').getAttribute('aria-pressed'),'false');
  await page.locator('#setsDraw').click();
  call=await page.evaluate(()=>__bridgeCalls.filter(c=>c[0]==='cm_draw_kitchen_set').pop());
  const fitted=JSON.parse(call[1]);fitted.rows[0][1].width_mm=500;
  await page.evaluate(({fitted,token})=>CM.kitchenSetDrawFinished(fitted,token),{fitted,token:call[6]});await ready(page);
  assert.match(await page.locator('#setsDimensions').textContent(),/3200 mm/);
  assert.equal(await page.locator('#setsDraw').getAttribute('aria-pressed'),'false');
});

test('a late save reply preserves edits made while saving',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  let release;const gate=new Promise(resolve=>{release=resolve;});let intercepted=false;
  await page.route('**/qa-kitchen-set-save',async route=>{
    const response=await route.fetch();intercepted=true;await gate;await route.fulfill({response});
  });
  await page.locator('#setsSaveName').fill('Pending save');
  await page.locator('#setsSave').click();
  while(!intercepted)await new Promise(resolve=>setTimeout(resolve,10));
  await page.locator('.sets-width').nth(1).fill('500');await page.locator('.sets-width').nth(1).press('Tab');await ready(page);
  release();await page.waitForFunction(()=>document.getElementById('setsSave').textContent!=='Saving…');
  assert.equal(await page.locator('.sets-width').nth(1).inputValue(),'500');
  assert.match(await page.locator('#setsDimensions').textContent(),/3200 mm/);
  assert.equal(await page.locator('#setsSave').textContent(),'Update saved set');
  const savedCount=await page.locator('.kc-set-card').count();
  assert.match(await page.locator('#setsCatalogIntro').textContent(),new RegExp('^'+savedCount+' complete sets'));
  await page.unroute('**/qa-kitchen-set-save');
  await page.locator('#setsSave').click();
  await page.waitForFunction(()=>document.getElementById('setsSave').textContent!=='Saving…');await ready(page);
  assert.equal(await page.locator('.kc-set-card').count(),savedCount,'saving the latest edits updates the same design');
});

test('a late save reply preserves a width still being typed before blur',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  let release;const gate=new Promise(resolve=>{release=resolve;});let intercepted=false;
  await page.route('**/qa-kitchen-set-save',async route=>{
    const response=await route.fetch();intercepted=true;await gate;await route.fulfill({response});
  });
  await page.locator('#setsSaveName').fill('Typing while saving');
  await page.locator('#setsSave').click();
  while(!intercepted)await new Promise(resolve=>setTimeout(resolve,10));
  const width=page.locator('.sets-width').nth(1);
  await width.fill('575');
  await width.evaluate(input=>{window.typingSetWidth=input;});
  release();await page.waitForFunction(()=>document.getElementById('setsSave').textContent!=='Saving…');
  assert.equal(await page.evaluate(()=>typingSetWidth.isConnected&&document.activeElement===typingSetWidth),true);
  assert.equal(await width.inputValue(),'575');
  assert.equal(await page.locator('#setsSave').textContent(),'Update saved set');
  await width.press('Tab');await ready(page);
  assert.match(await page.locator('#setsDimensions').textContent(),/3275 mm/);
});

test('Reset restores the selected set style',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.locator('#setsStyle').selectOption('shaker');await ready(page);
  await page.locator('#setsReset').click();await ready(page);
  assert.equal(await page.locator('#setsStyle').inputValue(),'scandi');
  await page.locator('#setsPlace').click();
  const call=await page.evaluate(()=>__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop());
  assert.equal(call[2],'scandi');
});

test('a save reply for an earlier editor session leaves the newly selected set intact',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.locator('#setsSaveName').fill('Saved before navigation');
  let release;
  const gate=new Promise(resolve=>{release=resolve;});let intercepted=false;
  t.after(()=>release());
  await page.route('**/qa-kitchen-set-save',async route=>{
    const response=await route.fetch();intercepted=true;await gate;await route.fulfill({response});
  });
  await page.locator('#setsSave').click();
  await page.waitForFunction(()=>document.getElementById('setsSave').textContent==='Saving…');
  while(!intercepted)await new Promise(resolve=>setTimeout(resolve,10));
  await page.locator('#setsBack').click();
  await page.locator('[data-set-id=l_standard]').click();await ready(page);
  release();await page.waitForFunction(()=>document.getElementById('setsSave').textContent!=='Saving…');
  assert.equal(await page.locator('#setsSaveName').inputValue(),'Standard L');
  assert.equal(await page.locator('#setsShape').inputValue(),'l');
  await page.locator('#setsPlace').click();
  const recipe=await page.evaluate(()=>JSON.parse(__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop()[1]));
  assert.equal(recipe.provenance.kitchen_set_id,'l_standard');
  assert.equal(recipe.provenance.kitchen_set_custom,false);
});

test('sideways expansion preserves the Sets editor and narrow custom controls fit the dialog',async t=>{
  const page=await dialog(t,340);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  await page.locator('#kcViewerExpand').click();await page.setViewportSize({width:740,height:724});
  await page.waitForFunction(()=>document.body.classList.contains('kc-viewer-side'));
  assert.equal(await page.locator('#setsEditor').isVisible(),true);
  assert.equal(await page.locator('.sets-width').nth(1).isVisible(),true);
  const bounds=await page.locator('#viewpane').boundingBox();assert.ok(Math.abs(bounds.x-340)<=1);
  await page.locator('#kcViewerExpand').click();await page.setViewportSize({width:340,height:724});
  assert.equal(await page.locator('#setsEditor').isVisible(),true);
});
test('each card creates its exact managed recipe once and retains the other workflows', async t => {
  const page = await dialog(t);
  const expected = [[3000],[3600],[4200],[3000,2100],[3600,2400],[3000,2100],
    [3300],[3900],[4800],[2700,2100],[3300,2400],[3900,2700]];
  for(let i=0;i<12;i++) {
    await page.locator('.kc-set-card').nth(i).click(); await ready(page);
    assert.equal(await page.locator('#setsEditor').isVisible(),true);
    assert.equal(await page.locator('#kcCompactFooter').isVisible(),false);
    assert.equal(await page.locator('#viewpane').isVisible(),true);
    await page.locator('#setsPlace').click();
    const call=await page.evaluate(()=>window.__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop());
    const recipe=JSON.parse(call[1]);
    assert.deepEqual(recipe.runs.map(run=>run.clear_length_mm),expected[i]);
    assert.equal(recipe.schema_id,'kcs.auto_layout_recipe');
    assert.equal(recipe.build_settings.resolved_dimensions.wall_cabinet_depth_mm,389);
    assert.ok(recipe.modules.filter(m=>m.level==='wall'&&m.kind==='storage'&&['door','glass_door'].includes(m.front))
      .every(m=>m.doors===(m.width_mm>=800?'double':'single')));
    assert.match(await page.locator('#setsUpperRows').textContent(),/389 mm deep/);
    assert.match(await page.locator('#setsUpperRows').textContent(),/Hood and adjacent upper fronts align/);
    assert.equal(recipe.modules.filter(m=>m.kind==='refrigeration').length,[4,9].includes(i)?0:1);
    assert.equal(recipe.modules.filter(m=>m.kind==='pantry').length,[4,8,11].includes(i)?1:0);
    assert.equal(recipe.modules.filter(m=>m.kind==='dishwasher').length,[8,11].includes(i)?1:0);
    assert.equal(JSON.parse(call[5]).countertop_thickness,20);
    assert.equal(await page.locator('#setsPlace').isDisabled(),true);
    await page.evaluate(token=>CM.autoBuildFinished(token),call[6]); await ready(page);
    await page.locator('#setsBack').click();
  }
  assert.equal(await page.evaluate(()=>window.__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').length),12);
  await page.locator('#workflowIsland').click(); assert.equal(await page.locator('#islandBuilder').isVisible(),true);
  assert.equal(await page.locator('#setsFooter').isVisible(),false);
});
test('editing widths, service order, corner, orientation and style revalidates before placement', async t => {
  const page = await dialog(t,340);
  await page.locator('[data-set-id=l_standard]').click(); await ready(page);
  assert.equal(await page.locator('#setsCorner option').count(),1);
  await page.locator('#setsRotation').selectOption('180'); await ready(page);
  await page.locator('#setsStyle').selectOption('shaker'); await ready(page);
  const width = page.locator('.sets-width').nth(1);
  await width.fill('700'); await width.press('Tab'); await ready(page);
  await page.locator('#setsPlace').click();
  const call=await page.evaluate(()=>window.__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop());
  const recipe=JSON.parse(call[1]);
  assert.deepEqual(recipe.runs.map(run=>run.clear_length_mm),[3170,2100]);
  assert.deepEqual(recipe.runs[0].direction,[-1,0]);
  assert.equal(recipe.joins[0].levels.base.solution,'blind_corner');
  assert.equal(recipe.joins[0].levels.base.takeoff_mm.B,669);
  assert.equal(recipe.modules.some(m=>m.level==='wall'),true);
  assert.equal(recipe.build_settings.resolved_dimensions.wall_mount_height_mm,1480);
  assert.match(await page.locator('#setsUpperRows').textContent(),/Shared corner/);
  assert.equal(call[2],'shaker');
  await page.evaluate(token=>CM.autoBuildFinished(token),call[6]); await ready(page);
  await page.locator('#setsBack').click(); await page.locator('[data-set-id=linear_compact]').click(); await ready(page);
  await page.locator('.kc-sets-row').nth(4).getByRole('button',{name:'Move cabinet earlier'}).click();
  await page.waitForFunction(()=>!document.getElementById('setsError').hidden);
  assert.match(await page.locator('#setsError').textContent(),/SEPARATOR/);
  assert.equal(await page.locator('#setsPlace').isDisabled(),true);
  await page.locator('#setsReset').click(); await ready(page);
  await page.locator('#setsAppearance').click();
  assert.equal(await page.locator('#setsFooter').isVisible(),false);
  await page.locator('#kcSubpageDone').click();
  assert.equal(await page.locator('#setsFooter').isVisible(),true);
  await page.locator('#setsBack').click(); await page.locator('[data-set-id=linear_family]').click(); await ready(page);
  await page.evaluate(()=>CM.setUnits(25.4,'in',2));
  assert.match(await page.locator('#setsDimensions').textContent(),/in/);
  assert.ok(Math.abs(Number(await page.locator('.sets-width').nth(1).inputValue())-600/25.4)<0.001);
});

test('run-length targets survive name and style edits while a fit is pending',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  let release,intercepted=false;const gate=new Promise(resolve=>{release=resolve;});t.after(()=>release());
  await page.route('**/qa-kitchen-set',async route=>{
    if(!JSON.parse(route.request().postData())[4])return route.continue();
    const response=await route.fetch();intercepted=true;await gate;await route.fulfill({response});
  });
  await page.locator('.sets-run-length').fill('3500');await page.locator('.sets-run-length').press('Tab');
  while(!intercepted)await new Promise(resolve=>setTimeout(resolve,10));
  await page.locator('#setsSaveName').fill('Fitted after renaming');await page.locator('#setsSaveName').press('Tab');
  await page.locator('#setsStyle').selectOption('smooth');
  release();await ready(page);
  await page.locator('#setsPlace').click();
  const recipe=await page.evaluate(()=>JSON.parse(__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop()[1]));
  assert.equal(recipe.name,'Fitted after renaming');
  assert.ok(Math.abs(recipe.runs[0].clear_length_mm-3500)<0.001);
  assert.ok(Math.abs(Number(await page.locator('.sets-run-length').inputValue())-3500)<0.001);
});

test('a failed fit stays blocked through revalidation until the requested length is corrected',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.locator('.sets-run-length').fill('2000');await page.locator('.sets-run-length').press('Tab');
  await page.waitForFunction(()=>!document.getElementById('setsError').hidden);
  await page.locator('#setsStyle').selectOption('shaker');
  await page.waitForFunction(()=>document.getElementById('setsStatus').textContent!=='Checking cabinet layout…');
  assert.equal(await page.locator('#setsPlace').isDisabled(),true);
  assert.equal(await page.locator('#setsError').isVisible(),true);
  assert.equal(await page.locator('.sets-run-length').inputValue(),'2000');
  await page.locator('.sets-run-length').fill('3000');await page.locator('.sets-run-length').press('Tab');await ready(page);
  await page.locator('#setsPlace').click();
  assert.equal(await page.evaluate(()=>JSON.parse(__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop()[1]).runs[0].clear_length_mm),3000);
});

test('unit changes preserve a native width being parsed and its exact committed millimetres',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);await holdNativeLengths(page);
  await page.locator('.sets-width').nth(1).evaluate(input=>{window.unitChangeWidth=input;});
  await page.locator('.sets-width').nth(1).fill('850 mm');
  await page.evaluate(()=>{
    CM.setUnits(10,'cm',1);
    KCSLengths.configure({factor:10,unit:'cm',decimals:1,signature:[3,0,1]});
    heldSetLengths.forEach(r=>KCSLengths.receive(r.id,[{id:'0',mm:850,text:'85 cm'}]));
  });
  assert.equal(await page.evaluate(()=>unitChangeWidth.isConnected),true);
  await page.locator('.sets-width').nth(1).dispatchEvent('change');await ready(page);
  assert.equal(await page.locator('.sets-run-length').evaluate(input=>input.value),'355');
  await page.locator('#setsPlace').click();
  const recipe=await page.evaluate(()=>JSON.parse(__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop()[1]));
  assert.equal(recipe.modules.find(m=>m.id==='A2').width_mm,850);
  assert.equal(recipe.runs[0].clear_length_mm,3550);
});

test('a timed-out save remains owned, accepts its late reply and cannot create duplicate retries',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.locator('#setsSaveName').fill('Slow save stays unique');
  await page.evaluate(()=>{
    const timeout=window.setTimeout;
    window.setTimeout=function(fn,ms){
      if(ms===10000){window.expireSetSave=fn;return timeout(function(){},60000);}
      return timeout.apply(window,arguments);
    };
  });
  let release,intercepted=false;const gate=new Promise(resolve=>{release=resolve;});t.after(()=>release());
  await page.route('**/qa-kitchen-set-save',async route=>{
    const response=await route.fetch();intercepted=true;await gate;await route.fulfill({response});
  });
  const count=await page.locator('.kc-set-card').count();
  await page.locator('#setsSave').click();
  while(!intercepted)await new Promise(resolve=>setTimeout(resolve,10));
  await page.evaluate(()=>expireSetSave());
  assert.equal(await page.locator('#setsSave').isDisabled(),true);
  await page.locator('.sets-width').nth(1).fill('500');await page.locator('.sets-width').nth(1).press('Tab');await ready(page);
  release();await page.waitForFunction(()=>document.getElementById('setsSave').textContent==='Update saved set');
  assert.equal(await page.locator('#setsError').isHidden(),true);
  await page.unroute('**/qa-kitchen-set-save');
  await page.locator('#setsSave').click();
  await page.waitForFunction(()=>document.getElementById('setsSave').textContent==='Update saved set');await ready(page);
  assert.equal(await page.locator('.kc-set-card').count(),count+1);
  assert.equal(await page.locator('.kc-set-card').filter({hasText:'Slow save stays unique'}).count(),1);
});

test('the refrigerator note follows edited cabinet roles rather than the starter',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=l_large]').click();await ready(page);
  assert.match(await page.locator('#setsCornerNote').textContent(),/refrigerator separate/);
  await page.locator('.kc-sets-run').first().locator('select').nth(3).selectOption('fridge');await ready(page);
  assert.doesNotMatch(await page.locator('#setsCornerNote').textContent(),/refrigerator separate/);
});

test('editing both L run lengths before either fit returns preserves both targets',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=l_standard]').click();await ready(page);
  let release;const gate=new Promise(resolve=>{release=resolve;});t.after(()=>release());
  await page.route('**/qa-kitchen-set',async route=>{
    const response=await route.fetch();await gate;await route.fulfill({response});
  });
  await page.locator('.sets-run-length').nth(0).fill('3300');await page.locator('.sets-run-length').nth(0).press('Tab');
  await page.locator('.sets-run-length').nth(1).fill('2400');await page.locator('.sets-run-length').nth(1).press('Tab');
  release();await ready(page);
  await page.locator('#setsPlace').click();
  const recipe=await page.evaluate(()=>JSON.parse(__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop()[1]));
  recipe.runs.forEach((run,i)=>assert.ok(Math.abs(run.clear_length_mm-[3300,2400][i])<0.001));
});

test('an out-of-range native width remains invalid through style checks and recovers after correction',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.evaluate(()=>{
    const bridge=window.sketchup;
    window.sketchup=new Proxy({}, {get(_o,name){
      if(name!=='cm_lengths')return bridge[name];
      return function(id,json){
        const rows=JSON.parse(json).map(e=>{
          const mm=e.text==null?e.mm:Number(e.text.replace(/\s*mm$/,''));
          return {id:e.id,mm,text:String(mm)+' mm'};
        });
        setTimeout(()=>KCSLengths.receive(id,rows),1);
      };
    }});
    KCSLengths.configure({factor:1,unit:'mm',decimals:0,signature:[2,0,0]});
  });
  const width=page.locator('.sets-width').nth(1);
  await width.fill('1500 mm');await width.dispatchEvent('change');
  await page.waitForFunction(()=>document.getElementById('setsError').textContent.indexOf('Cabinet widths')>=0);
  await width.press('Tab');
  await page.locator('#setsStyle').selectOption('shaker');
  await page.waitForFunction(()=>document.getElementById('setsStatus').textContent!=='Checking cabinet layout…');
  assert.equal(await page.locator('#setsPlace').isDisabled(),true);
  assert.match(await width.evaluate(input=>input.validationMessage),/Cabinet widths/);
  await page.evaluate(()=>document.getElementById('setsPlace').dispatchEvent(new MouseEvent('click',{bubbles:true})));
  assert.equal(await page.evaluate(()=>__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').length),0);
  await width.fill('500 mm');await width.dispatchEvent('change');await ready(page);
  await page.locator('#setsPlace').click();
  const recipe=await page.evaluate(()=>JSON.parse(__bridgeCalls.filter(c=>c[0]==='cm_build_auto_layout').pop()[1]));
  assert.equal(recipe.modules.find(m=>m.id==='A2').width_mm,500);
});

test('drawing waits for the pending save so its completion cannot cancel pencil picks',async t=>{
  const page=await dialog(t);
  await page.locator('[data-set-id=linear_compact]').click();await ready(page);
  await page.locator('#setsSaveName').fill('Save before drawing');
  let release,intercepted=false;const gate=new Promise(resolve=>{release=resolve;});t.after(()=>release());
  await page.route('**/qa-kitchen-set-save',async route=>{
    const response=await route.fetch();intercepted=true;await gate;await route.fulfill({response});
  });
  await page.locator('#setsSave').click();
  while(!intercepted)await new Promise(resolve=>setTimeout(resolve,10));
  assert.equal(await page.locator('#setsDraw').isDisabled(),true);
  await page.evaluate(()=>document.getElementById('setsDraw').dispatchEvent(new MouseEvent('click',{bubbles:true})));
  assert.equal(await page.evaluate(()=>__bridgeCalls.filter(c=>c[0]==='cm_draw_kitchen_set').length),0);
  release();await page.waitForFunction(()=>document.getElementById('setsSave').textContent==='Update saved set');await ready(page);
  await page.locator('#setsDraw').click();
  assert.equal(await page.locator('#setsDraw').getAttribute('aria-pressed'),'true');
});

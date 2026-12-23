'use strict';
const assert = require('node:assert/strict');
const { test, before, after } = require('node:test');
const { chromium } = require('playwright');
const { startFixture } = require('./compact_ui_test');
let browser, fixture;
test('preview tools reflect selection and Plan shortcuts open settings',async t=>{
  const p=await dialog(t);
  assert.equal((await p.locator('#workflowCustom').innerText()).trim(),'Custom');
  assert.equal((await p.locator('#workflowSettings').innerText()).trim(),'Plan');
  await p.locator('#grid .card').first().locator('.thumb').click();
  assert.equal(await p.locator('.kc-preview-size').count(),0,
    'the compact viewer must not reserve a visible dimensions readout row');
  assert.equal(await p.locator('#viewdims').isVisible(),false,
    'the shared viewer must not show a duplicate dimensions readout');
  assert.equal(await p.locator('#kcCatalogHeading h2').count(), 0,
    'the compact catalog should not reserve space for a redundant heading');
  assert.equal(await p.locator('#kcCatalogHeading').isVisible(), false,
    'the compact catalog should omit the redundant category and unit label');
  await p.waitForFunction(() => document.getElementById('viewpane').classList.contains('on'));
  assert.equal(await p.locator('.kc-preview-tools').evaluate(node => node.parentElement.id), 'catalogTools',
    'Appearance and Style must live below the viewer in the catalog toolbar');
  assert.deepEqual(await p.locator('#catalogTools > *').evaluateAll(nodes => nodes.map(node => node.id || node.className)),
    ['kc-preview-tools', 'catalog-saved-toggle', 'catalog-saved-toggle catalog-draw-toggle', 'kcCatalogBase', 'kcCatalogFilters'],
    'preview actions must precede Saved presets and the catalog filters in one row');
  assert.equal(await p.locator('.kc-preview-tools button').count(), 1,
    'the compact preview toolbar should keep only Appearance');
  assert.equal(await p.locator('.kc-preview-tools button').first().textContent(), 'Appearance');
  assert.ok((await p.locator('#glcanvas').boundingBox()).height > 190,
    'the compact viewer canvas must use the reclaimed readout height');
  await p.evaluate(()=>CM.setSelectionAvailable(1));await p.waitForTimeout(50);
  assert.equal(await p.locator('.kc-selection-tools').isVisible(),true);
  await p.locator('.kc-selection-tools button').click();
  assert.ok(await p.evaluate(()=>window.__bridgeCalls.some(c=>c[0]==='cm_load_selection')));
  await p.locator('#workflowSettings').click();
  assert.equal(await p.locator('.kc-plan-steps [role=button]').count(),5);
  await p.locator('.kc-plan-steps [role=button]').nth(1).click();
  assert.equal(await p.locator('#kcSubpage').isVisible(),true);
});
before(async () => { fixture = await startFixture(); browser = await chromium.launch({ channel: 'chrome', headless: true }); });
test('expanded Catalog preview fills the right pane and reduces to its inline size', async t => {
  const page = await dialog(t);
  const canvas = page.locator('#glcanvas');
  const expand = page.locator('#kcViewerExpand');
  await canvas.waitFor({ state: 'visible' });
  const inline = await canvas.boundingBox();
  await expand.click();
  for (const height of [782, 620]) {
    await page.setViewportSize({ width: 780, height });
    await page.waitForSelector('body.kc-viewer-side');
    const header = await page.locator('#pane-toggle-btn').boundingBox();
    const drawing = await canvas.boundingBox();
    assert.ok(drawing.x >= inline.width, 'preview should sit beside the catalog');
    assert.equal(drawing.y, header.y + header.height);
    assert.equal(drawing.y + drawing.height, height);
    assert.equal(drawing.x + drawing.width, 780);
  }
  await expand.click();
  await page.setViewportSize({ width: 380, height: 724 });
  assert.deepEqual(await canvas.boundingBox(), inline);
});
test('expanded WebGL preview restores its context after loss', async t => {
  const page = await dialog(t);
  await page.locator('#kcViewerExpand').click();
  await page.setViewportSize({ width: 780, height: 724 });
  await page.waitForSelector('body.kc-viewer-side');
  const restored = await page.evaluate(async () => {
    const canvas = document.getElementById('glcanvas');
    const gl = canvas.getContext('webgl2') || canvas.getContext('webgl');
    const extension = gl && gl.getExtension('WEBGL_lose_context');
    if (!extension) return 'unsupported';
    return new Promise(resolve => {
      canvas.addEventListener('webglcontextlost', e => {
        if (!e.defaultPrevented) return resolve(false);
        setTimeout(() => extension.restoreContext(), 100);
      }, { once: true });
      canvas.addEventListener('webglcontextrestored', () => resolve(!gl.isContextLost()), { once: true });
      extension.loseContext();
      setTimeout(() => resolve(false), 3000);
    });
  });
  if (restored === 'unsupported') return t.skip('WEBGL_lose_context unavailable');
  assert.equal(restored, true);
});
test('Catalog style placement and remembered selections stay independent of Custom and Plan', async t => {
  const p = await dialog(t);
  await p.locator('#workflowCustom').click();
  await p.evaluate(() => KCCompact.openFinish());
  await p.locator('#stylePick').selectOption('smooth');
  await p.locator('#kcSubpageDone').click();
  await p.locator('#workflowCatalog').click();
  await p.locator('#catalogStylePick').selectOption('shaker');
  assert.equal(await p.locator('#stylePick').inputValue(), 'smooth');
  assert.equal(await p.locator('#autoKitchenStyle').inputValue(), 'scandi');
  await p.locator('#kcFooterPlace').click();
  const build = await p.evaluate(() => window.__bridgeCalls.filter(c => c[0] === 'cm_build').pop());
  assert.ok(build);
  assert.equal(build[2], 'shaker');
  await p.locator('#workflowCustom').click();
  assert.equal(await p.locator('#stylePick').inputValue(), 'smooth');
  await p.reload();
  assert.equal(await p.locator('#catalogStylePick').inputValue(), 'shaker');
  assert.equal(await p.locator('#stylePick').inputValue(), 'smooth');
  assert.equal(await p.locator('#autoKitchenStyle').inputValue(), 'scandi');
});
after(async () => { if (browser) await browser.close(); if (fixture) await new Promise(resolve => fixture.server.close(resolve)); });
async function dialog(t) {
  const page = await browser.newPage({ viewport: { width: 380, height: 724 } });
  const errors=[];page.on('pageerror',e=>errors.push(e.message));
  page.setDefaultTimeout(4000);
  t.after(async()=>{assert.deepEqual(errors,[]);assert.deepEqual(await page.evaluate(()=>window.__observerLoops),[]);await page.close();});
  await page.goto(fixture.url);await page.waitForSelector('#grid .card');return page;
}
test('Catalog More Save as preset survives the synchronous Custom handoff and saves the selected design',async t=>{
  const p=await dialog(t);await p.locator('#grid .card').nth(1).locator('.thumb').click();
  const selectedWidth=await p.locator('#grid .card.selected .dims').textContent();
  await p.locator('#kcMoreBtn').click();await p.locator('.kc-compact-menu [data-action=preset]').click();
  await p.waitForTimeout(50);
  assert.equal(await p.locator('#app-column').getAttribute('data-workflow'),'custom');
  assert.equal(await p.locator('#cSaveName').isVisible(),true);
  await p.locator('#cSaveName').fill('Actual selected preset');await p.locator('#cSave').click();
  const save=await p.evaluate(()=>window.__bridgeCalls.filter(c=>c[0]==='cm_save').pop());
  assert.ok(save,'must dispatch real preset callback');
  assert.ok(selectedWidth.includes(await p.locator('#cW').inputValue()));
});
test('a native same-workflow cabinet edit restores shared Finish controls instead of leaving a blank page',async t=>{
  const p=await dialog(t);await p.locator('#workflowCustom').click();await p.evaluate(()=>KCCompact.openFinish());
  assert.equal(await p.locator('#finishPick').isVisible(),true);
  await p.evaluate(()=>CM.loadForEdit({category:'Base',front:'door',width:700,height:800,depth:600,plinth:80,style:'scandi'},1));
  await p.waitForTimeout(50);
  assert.equal(await p.locator('#kcSubpage').isVisible(),false,'native edit must reveal the loaded Custom editor');
  assert.equal(await p.locator('#cW').inputValue(),'700');
  await p.evaluate(()=>KCCompact.openFinish());assert.equal(await p.locator('#finishPick').isVisible(),true);
  await p.locator('#kcSubpageDone').click();
  assert.equal(await p.locator('#cW').isVisible(),true);
});
test('nested detail pages restore live controls across keyboard tab changes',async t=>{
  const p=await dialog(t);await p.locator('#workflowCustom').click();await p.evaluate(()=>KCCompact.openFinish());
  await p.locator('#stylePick').selectOption('smooth');
  await p.locator('#finishbar .kc-disclosure').filter({has:p.locator('summary', {hasText:'Handles'})}).last().locator('summary').first().click();
  await p.locator('.kc-hardware-link').click();await p.locator('#handleLength').fill('188');await p.locator('#handleLength').press('Tab');
  await p.locator('#workflowCustom').focus();await p.keyboard.press('ArrowRight');await p.waitForTimeout(50);
  assert.equal(await p.locator('#app-column').getAttribute('data-workflow'),'island');
  assert.equal(await p.locator('#kcSubpage').isVisible(),false);
  await p.evaluate(()=>KCCompact.openFinish());
  assert.equal(await p.locator('#islandStylePick').inputValue(),'scandi');
  await p.locator('#islandStylePick').selectOption('smooth');
  await p.locator('.kc-hardware-link').click();
  assert.equal(await p.locator('#handleLength').inputValue(),'188');
  assert.equal(await p.locator('#handleLength').count(),1);
});
test('invalid exact widths restore the real active filter and explain the rejection',async t=>{
  const p=await dialog(t);await p.locator('#kcCatalogFilters').click();await p.locator('#kcExactWidth').fill('600');await p.locator('#kcExactWidth').press('Tab');
  await p.locator('#kcExactWidth').fill('-5');await p.locator('#kcExactWidth').press('Tab');
  assert.equal(await p.locator('#kcExactWidth').inputValue(),'600');
  assert.equal(await p.locator('#kcExactWidthError').isVisible(),true);
  assert.equal(await p.evaluate(()=>CM.compactCatalogWidthState()),600);
  await p.locator('#kcExactWidth').fill('');await p.locator('#kcExactWidth').press('Tab');
  assert.equal(await p.locator('#kcExactWidthError').isVisible(),false);
  assert.equal(await p.evaluate(()=>CM.compactCatalogWidthState()),'');
});

test('Island and Plan cannot save the unrelated hidden Custom cabinet as a preset',async t=>{
  const p=await dialog(t);
  for(const workflow of ['workflowIsland','workflowSettings']){
    await p.locator('#'+workflow).click();await p.locator('#kcMoreBtn').click();
    assert.equal(await p.locator('.kc-compact-menu [data-action=preset]').isDisabled(),true);
    await p.keyboard.press('Escape');
  }
});

test('export actions report bridge failures instead of changing UI state silently',async t=>{
  const p=await dialog(t);
  await p.locator('#kcMoreBtn').click();
  await p.locator('.kc-compact-menu [data-action=export]').click();
  assert.ok(await p.evaluate(() => window.__bridgeCalls.some(call => call[0] === 'cm_open_export')));
  assert.equal(await p.locator('.kc-compact-menu').isVisible(),false);

  await p.evaluate(() => { window.sketchup = {}; });
  await p.locator('#kcMoreBtn').click();
  await p.locator('.kc-compact-menu [data-action=export]').click();
  assert.equal(await p.locator('.kc-compact-menu').isVisible(),true,
    'a failed export remains actionable so the user can retry');
});

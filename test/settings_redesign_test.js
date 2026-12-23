'use strict';
const assert = require('node:assert/strict');
const {test, before, after} = require('node:test');
const {chromium} = require('playwright');
const {startFixture} = require('./compact_ui_test');
let browser, fixture;
before(async () => { fixture = await startFixture(); browser = await chromium.launch({channel:'chrome', headless:true}); });
after(async () => { await browser.close(); await new Promise(resolve => fixture.server.close(resolve)); });
async function dialog(t) {
  const page = await browser.newPage({viewport:{width:340,height:724}});
  const errors=[];page.on('pageerror',error=>errors.push(error.message));
  t.after(async()=>{assert.deepEqual(errors,[]);assert.deepEqual(await page.evaluate(()=>window.__observerLoops),[]);await page.close();});
  await page.goto(fixture.url);await page.waitForSelector('#grid .card');return page;
}
test('draft interiors reach placement without changing defaults; explicit defaults apply to the next catalog choice',async t=>{
  const p=await dialog(t);
  await p.locator('#grid .card').nth(1).locator('.thumb').click();
  await p.evaluate(()=>KCCompact.openInteriors());
  assert.equal(await p.locator('#openAmt').isVisible(),false);
  await p.locator('#kcGenerateInteriors').check();
  assert.equal(await p.locator('#openAmt').isEnabled(),true);
  assert.equal(await p.evaluate(()=>CM.settingsDefaults().interiors),false);
  await p.locator('#kcSubpageDone').click();await p.locator('#kcFooterPlace').click();
  assert.equal(await p.evaluate(()=>JSON.parse(window.__bridgeCalls.filter(c=>c[0]==='cm_place').pop()[6]).hide_interior),false);
  await p.locator('#kcPreferencesBtn').click();
  await p.locator('#kcDefaultInteriors').check();await p.locator('#kcDefaultAppliances').uncheck();
  assert.equal(await p.evaluate(()=>CM.settingsDefaults().interiors),false,'unsaved changes are not defaults');
  await p.locator('#kcSaveDefaults').click();
  assert.equal(await p.locator('#showApplianceModels').isChecked(),true,'saving defaults leaves current draft unchanged');
  await p.locator('#kcSubpageDone').click();await p.locator('#grid .card').nth(3).locator('.thumb').click();
  assert.equal(await p.locator('#hideInterior').isChecked(),false);
  assert.equal(await p.locator('#showApplianceModels').isChecked(),false);
  await p.reload();await p.waitForSelector('#grid .card');
  assert.equal(await p.locator('#hideInterior').isChecked(),false);
  assert.equal(await p.locator('#showApplianceModels').isChecked(),false);
});
test('placed cabinet restores its detail, exposes relevant controls, and retains explicit edit scope',async t=>{
  const p=await dialog(t);
  await p.evaluate(()=>CM.loadForEdit({category:'Base',front:'drawers',width:600,height:880,depth:619,drawers:3,hide_interior:false,show_appliance_models:false},1));
  await p.locator('#kcCustomInteriorsRow').click();
  assert.equal(await p.locator('#kcGenerateInteriors').isChecked(),true);
  assert.equal(await p.locator('#drawerBoxType').isVisible(),true);
  assert.equal(await p.locator('#hingeModel').isVisible(),false);
  assert.match(await p.locator('#kcSubpageContext').textContent(),/Editing selected cabinet/);
  await p.locator('#kcGenerateInteriors').uncheck();
  assert.equal(await p.locator('#drawerBoxType').isVisible(),false);
  assert.equal(await p.evaluate(()=>CM.settingsDefaults().interiors),false);
  await p.locator('#kcSubpageDone').click();await p.locator('#kcCustomConstructionRow').click();
  assert.equal(await p.locator('#panelThickness').isVisible(),true);
  assert.equal(await p.locator('#detailQuality').isVisible(),false);
  assert.equal(await p.locator('#constructionRealismDetails label').evaluateAll(labels=>labels.filter(l=>!l.querySelector('input,select')).length),0);
});
test('settings pages fit narrow light and dark panels and restore their controls after navigation',async t=>{
  const p=await dialog(t);
  for(const theme of ['light','dark']) {
    await p.evaluate(theme=>{KCCompact.closePages();KCCompact.openPreferences();const e=document.getElementById('themePreference');e.value=theme;e.dispatchEvent(new Event('change',{bubbles:true}));},theme);
    for(const method of ['openPreferences','openFinish','openInteriors','openConstruction']) {
      await p.evaluate(method=>{KCCompact.closePages();KCCompact[method]();},method);
      assert.equal(await p.locator('#kcSubpage').evaluate(e=>e.scrollWidth<=e.clientWidth),true,theme+' '+method);
    }
  }
  await p.locator('#workflowCustom').click();await p.locator('#kcCustomFinishRow').click();
  await p.locator('summary').filter({hasText:'Front details'}).click();
  await p.locator('#detailQuality').selectOption('ultra');
  assert.equal(await p.locator('#hideInterior').isChecked(),true,'surface detail does not enable interiors');
  await p.locator('#workflowIsland').click();await p.locator('#kcIslandFinishRow').click();
  assert.equal(await p.locator('#detailQuality').inputValue(),'ultra');
  assert.equal(await p.locator('#detailQuality').count(),1);
});

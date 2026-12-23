// Native Custom/Island controls after compact reparenting and rerendering.
'use strict';
const assert = require('node:assert/strict');
const { test, before, after } = require('node:test');
const { chromium } = require('playwright');
const { startFixture } = require('./compact_ui_test');
let fixture, browser;

before(async () => {
  fixture = await startFixture();
  browser = await chromium.launch({ channel: 'chrome', headless: true });
});
after(async () => {
  if (browser) await browser.close();
  if (fixture) await new Promise(resolve => fixture.server.close(resolve));
});
async function dialog(t) {
  const context = await browser.newContext({ viewport: { width: 340, height: 724 } });
  const page = await context.newPage(), errors = [];
  page.setDefaultTimeout(5000);
  page.on('pageerror', error => errors.push(error.message));
  t.after(async () => {
    const loops = await page.evaluate(() => window.__observerLoops);
    await context.close();
    assert.deepEqual(errors, []);
    assert.deepEqual(loops, []);
  });
  await page.goto(fixture.url);
  await page.locator('#grid .card').first().waitFor();
  return page;
}

test('keyboard section reordering keeps focus on the moved section through compact decoration', async t => {
  const page = await dialog(t);
  await page.locator('#workflowCustom').click();
  await page.locator('#kcCustomFrontDetails summary').click();
  await page.locator('[data-compact-front="mixed"]').click();
  await page.locator('.kc-builder-sections-link').click();
  const initial = await page.locator('#rowList .row-type').evaluateAll(nodes => nodes.map(node => node.value));
  await page.locator('#rowList .drag-handle').first().focus();
  await page.keyboard.press('ArrowDown');
  await page.waitForTimeout(80);
  assert.equal(await page.locator('#rowList .drag-handle').nth(1).evaluate(node => node === document.activeElement), true,
    'moving native controls into the compact row must not discard their restored focus');
  await page.keyboard.press('ArrowUp');
  await page.waitForTimeout(80);
  assert.equal(await page.locator('#rowList .drag-handle').first().evaluate(node => node === document.activeElement), true);
  assert.deepEqual(await page.locator('#rowList .row-type').evaluateAll(nodes => nodes.map(node => node.value)), initial);
});

test('an island front change keeps keyboard focus after native row replacement', async t => {
  const page = await dialog(t);
  await page.locator('#workflowIsland').click();
  const front = page.locator('#islandModuleList .island-module').first().locator('.island-module-front');
  await front.focus();
  await front.selectOption('drawers');
  await page.waitForTimeout(80);
  assert.equal(await front.evaluate(node => node === document.activeElement), true);
  assert.equal(await page.evaluate(() => window.CM.compactCaptureIslandDraft().state.modules[0].front), 'drawers');
});

test('the compact island editor keeps module controls without a redundant 2D lineup', async t => {
  const page = await dialog(t);
  await page.locator('#workflowIsland').click();
  await page.locator('#islandModuleList .island-module').first().waitFor();
  assert.equal(await page.locator('#kcIslandLineup').count(), 0,
    'the compact Island page should not render the decorative front-elevation strip');
  assert.equal(await page.locator('#islandModuleList .island-module').count(), 4,
    'module editing rows must remain available after removing the strip');
  assert.equal(await page.locator('#islandAddModule').isVisible(), true);
});

test('the compact Custom editor keeps its controls without a redundant 2D summary', async t => {
  const page = await dialog(t);
  await page.locator('#workflowCustom').click();
  const pane = page.locator('#viewpane');
  await page.waitForFunction(() => document.getElementById('viewpane').classList.contains('on'));
  await page.locator('#pane-toggle-btn').click();
  await page.waitForFunction(() => !document.getElementById('viewpane').classList.contains('on'));
  assert.equal(await page.locator('#kcCustomMini').count(), 0,
    'Custom should not render the decorative cabinet summary when the 3D viewer is closed');
  assert.equal(await page.locator('#cType').isVisible(), true);
  assert.equal(await page.locator('#kcCustomFrontDetails').isVisible(), true);
  assert.equal(await page.locator('#kcCustomFinishRow').isVisible(), true,
    'the real finish editor must remain available after removing the summary shortcut');
  assert.equal(await pane.isVisible(), true, 'the normal collapsed viewer control must remain available');
});

test('Undo includes edits made in the island module detail page', async t => {
  const page = await dialog(t);
  await page.locator('#workflowIsland').click();
  const before = await page.evaluate(() => window.CM.compactCaptureIslandDraft().state.modules[1].drawers);
  await page.locator('#islandModuleList .island-module').nth(1).locator('.kc-builder-module-number').click();
  await page.locator('#kcSubpage .island-module-drawers').selectOption('2');
  await page.locator('#kcSubpageDone').click();
  assert.equal(await page.locator('#kcIslandUndo').isEnabled(), true,
    'temporarily moving controls outside the module row must not bypass Undo capture');
  assert.equal(await page.evaluate(() => window.CM.compactCaptureIslandDraft().state.modules[1].drawers), 2);
  await page.locator('#kcIslandUndo').click();
  assert.equal(await page.evaluate(() => window.CM.compactCaptureIslandDraft().state.modules[1].drawers), before);
});

test('native unit refresh replaces an open island inspector without leaving stale controls', async t => {
  const page = await dialog(t);
  await page.locator('#workflowIsland').click();
  const moduleButton = page.locator('#islandModuleList .island-module').nth(1).locator('.kc-builder-module-number');
  await moduleButton.click();
  await page.locator('#kcSubpage .island-module-drawers').focus();
  await page.evaluate(() => window.CM.setUnits(10, 'cm', 1));
  await page.waitForTimeout(80);
  assert.equal(await page.locator('#kcSubpage .island-module-drawers').evaluate(node => node === document.activeElement), true);
  await page.locator('#kcSubpage .island-module-drawers').selectOption('2');
  await page.locator('#kcSubpageDone').click();
  await moduleButton.click();
  assert.equal(await page.locator('#kcSubpage .island-module-drawers').inputValue(), '2',
    'reopening must show the current native recipe, not the old row copied during a unit update');
  assert.equal(await page.evaluate(() => window.CM.compactCaptureIslandDraft().state.modules[1].drawers), 2);
});

test('selected cabinet and island updates retain a working create-new path', async t => {
  const page = await dialog(t);
  await page.evaluate(() => window.CM.loadForEdit({ category: 'Base', front: 'door', width: 650,
    height: 880, depth: 619, plinth_h: 80, doors: 'single', shelves: 1 }, 1));
  await page.locator('#cUpdate').click();
  await page.locator('#cancelEditMode').click();
  await page.locator('#cCreate').click();
  const cabinet = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_update' || call[0] === 'cm_build'));
  assert.deepEqual(cabinet.map(call => call[0]), ['cm_update', 'cm_build']);
  cabinet.forEach(call => assert.equal(JSON.parse(call[1]).width, 650));
  await page.locator('#workflowIsland').click();
  await page.locator('#islandCreate').click();
  const recipe = await page.evaluate(() => JSON.parse(window.__bridgeCalls.filter(call => call[0] === 'cm_build_island').pop()[1]));
  await page.evaluate(recipe => window.CM.loadIslandForEdit(recipe, 1), recipe);
  await page.locator('#islandUpdate').click();
  await page.locator('#cancelIslandEditMode').click();
  await page.locator('#islandCreate').click();
  const island = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_update_island' || call[0] === 'cm_build_island'));
  assert.deepEqual(island.map(call => call[0]), ['cm_build_island', 'cm_update_island', 'cm_build_island']);
  island.forEach(call => assert.deepEqual(JSON.parse(call[1]).modules, recipe.modules));
});

test('loading another placed island clears Undo from the preceding draft', async t => {
  const page = await dialog(t);
  await page.locator('#workflowIsland').click();
  await page.locator('#islandAddModule').click();
  await page.waitForFunction(() => !document.getElementById('kcIslandUndo').disabled);
  assert.equal(await page.locator('#kcIslandUndo').isEnabled(), true);
  await page.evaluate(() => {
    const recipe = window.CM.compactCaptureIslandDraft().state;
    recipe.name = 'Different selected island';
    recipe.modules.forEach(module => { module.width = 800; });
    window.CM.loadIslandForEdit(recipe, 1);
  });
  await page.waitForTimeout(80);
  assert.equal(await page.locator('#kcIslandUndo').isEnabled(), false,
    'an Undo snapshot from a different draft must never replace the newly loaded selection');
  assert.deepEqual(await page.evaluate(() => window.CM.compactCaptureIslandDraft().state.modules.map(module => module.width)), [800, 800, 800, 800, 800]);
});

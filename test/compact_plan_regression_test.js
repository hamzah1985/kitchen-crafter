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

function selectedLine(length = 3600) {
  return {
    display_label: 'linear', topology: {}, tolerances: {},
    runs: [{ id: 'A', clear_length_mm: length, origin_mm: [120, 240],
      direction: [1, 0], room_facing_normal: [0, -1], room_facing_normal_status: 'inferred' }]
  };
}

function recipe(length = 3600) {
  return {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, display_label: 'linear',
    runs: [{ id: 'A', source_run_id: 'A', kind: 'wall', clear_length_mm: length,
      origin_mm: [120, 240], direction: [1, 0], room_facing_normal: [0, -1],
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
      width_mm: length, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 600, wall_cabinet_depth_mm: 389 } }
  };
}

async function dialog(t) {
  const context = await browser.newContext({ viewport: { width: 380, height: 724 } });
  const page = await context.newPage();
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  t.after(async () => {
    const loops = await page.evaluate(() => window.__observerLoops);
    await context.close();
    assert.deepEqual(errors, [], 'native Plan callbacks and compact adapters must not throw');
    assert.deepEqual(loops, [], 'Plan observers must settle');
  });
  await page.goto(fixture.url);
  await page.waitForSelector('#grid .card');
  return page;
}

async function planRequest(page, afterCount = 0) {
  await page.waitForFunction(count => window.__bridgeCalls.filter(call => call[0] === 'cm_plan_auto_layout').length > count, afterCount);
  return page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_plan_auto_layout').slice(-1)[0]);
}

test('visible Plan footer advances from preview to Create without a separate Load step', async t => {
  const page = await dialog(t);
  await page.evaluate(() => {
    var custom = document.getElementById('stylePick');
    custom.value = 'smooth'; custom.dispatchEvent(new Event('change'));
  });
  assert.equal(await page.locator('#autoKitchenStyle').inputValue(), 'scandi');
  await page.evaluate(() => {
    var plan = document.getElementById('autoKitchenStyle');
    plan.value = 'shaker'; plan.dispatchEvent(new Event('change'));
  });
  assert.equal(await page.locator('#stylePick').inputValue(), 'smooth');
  assert.equal(await page.locator('#catalogStylePick').inputValue(), 'scandi');
  await page.evaluate(data => window.CM.setSelectedLineData(data), selectedLine());
  await page.waitForFunction(() => document.getElementById('kcPlanLineDescription').textContent === '1 line · 3600 mm');
  await page.evaluate(() => { window.__bridgeCalls.length = 0; });
  await page.locator('#kcPlanPrimary').click();
  await page.waitForFunction(() => window.__bridgeCalls.some(call => call[0] === 'cm_line_preview_update'));
  await page.waitForFunction(() => document.getElementById('kcPlanPrimary').textContent.indexOf('Create kitchen') !== -1);
  const preview = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_line_preview_update').slice(-1)[0]);
  const previewPayload = JSON.parse(preview[1]);
  assert.equal(previewPayload.enabled, true, 'the visible footer must enable the native viewport preview');
  assert.equal(previewPayload.style, 'shaker');
  assert.equal(previewPayload.planning_payload.selected_line_data.runs[0].clear_length_mm, 3600,
    'the viewport preview must use the highlighted SketchUp graph');
  assert.equal(await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_plan_auto_layout').length), 0,
    'preview alone must not start creating a kitchen');
  assert.equal(await page.locator('#loadSelectedLines').isVisible(), false);
  await page.locator('#kcPlanPrimary').click();
  const request = await planRequest(page);
  assert.equal(await page.locator('#kcPlanLineDescription').textContent(), '1 line · 3600 mm');
  assert.equal(await page.locator('#kcPlanPrimary').isDisabled(), true);
  await page.locator('[data-plan-page="appliances"]').click();
  await page.locator('#kcPlanApplianceModels').uncheck();
  await page.evaluate(args => window.CM.receiveAutoRecipe(args.recipe, args.requestId, { counts: {} }, false), {
    recipe: recipe(), requestId: request[4]
  });
  assert.equal(await page.locator('#kcPlanApplianceModels').isChecked(), false);
  assert.equal(await page.locator('#showApplianceModels').isChecked(), false);
  assert.equal(await page.locator('#kcPlanFooter').isVisible(), false, 'the detail page owns the footer until Done');
  await page.locator('#kcSubpageDone').click();
  await page.waitForFunction(() => window.__bridgeCalls.some(call => call[0] === 'cm_build_auto_layout'));
  assert.equal(await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_build_auto_layout').length), 1,
    'Create must build exactly once when the selected-line recipe arrives');
  const build = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_build_auto_layout').slice(-1)[0]);
  assert.ok(build, 'Generate delegates to the native kitchen build');
  assert.equal(build[2], 'shaker');
  assert.equal(JSON.parse(build[1]).recipe.modules[0].width_mm, 3600);
  assert.equal(JSON.parse(build[5]).show_appliance_models, false);
  await page.waitForFunction(() => document.getElementById('kcPlanPrimary').textContent.indexOf('Building kitchen') !== -1);
  assert.equal(await page.locator('#kcPlanPrimary').getAttribute('aria-busy'), 'true');
  await page.evaluate(token => window.CM.autoBuildFinished(token), build[6]);
  await page.waitForFunction(() => document.getElementById('kcPlanPrimary').textContent.indexOf('Create kitchen') !== -1);
  assert.equal(await page.locator('#kcPlanPrimary').getAttribute('aria-busy'), 'false');
});

test('failed Plan stays a failed preview and its footer retries the original selected graph', async t => {
  const page = await dialog(t);
  await page.evaluate(data => window.CM.setSelectedLineData(data), selectedLine());
  await page.locator('#loadSelectedLines').click();
  const first = await planRequest(page);
  await page.evaluate(id => window.CM.autoRecipeError('No appliance layout fits this room.', id), first[4]);
  await page.waitForFunction(() => document.getElementById('kcPlanPrimary').textContent.indexOf('Retry') !== -1);
  assert.equal(await page.locator('#kcPlanPrimary').isEnabled(), true);
  assert.equal(await page.locator('#kcPlanLineTitle').textContent(), 'Couldn’t prepare this layout');
  assert.equal(await page.locator('#kcPlanVariant').isVisible(), false, 'there is no generated variation to browse');
  assert.equal(await page.locator('#kcPlanLineNote').textContent(), 'No appliance layout fits this room.');
  await page.locator('#kcPlanPrimary').click();
  const retried = await planRequest(page, 1);
  assert.notEqual(retried[4], first[4]);
  assert.equal(JSON.parse(retried[1]).selected_line_data.runs[0].clear_length_mm, 3600);
});

test('deselecting room lines cancels Plan instead of planning from stale hidden dimensions', async t => {
  const page = await dialog(t);
  await page.evaluate(data => window.CM.setSelectedLineData(data), selectedLine());
  await page.locator('[data-plan-page="layout"]').click();
  assert.equal(await page.locator('#kcPlanResetRecommendation').isDisabled(), true,
    'a reset proxy must not advertise an unavailable native reset before a recipe exists');
  await page.evaluate(() => { window.__bridgeCalls.length = 0; window.CM.setSelectedLineData(null); });
  await page.waitForTimeout(400);
  const requests = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_plan_auto_layout'));
  assert.equal(requests.length, 0, 'cleared selection must not dispatch an unrelated typed-length recommendation');
  await page.locator('#kcSubpageDone').click();
  assert.equal(await page.locator('#kcPlanLineTitle').textContent(), 'Start with your room outline');
  assert.equal(await page.locator('#kcPlanPrimary').isDisabled(), true);
  assert.equal(await page.locator('#kitchenSelectLines').isVisible(), true);
  assert.equal(await page.locator('#loadSelectedLines').isVisible(), false);
});

test('loaded kitchen editing and runtime units stay synchronized through Plan detail pages', async t => {
  const page = await dialog(t);
  await page.evaluate(value => window.CM.loadAutoForEdit({ recipe: value, shape: 'straight',
    run_length: 3600, seed: 7, edit_target_token: 'qa-plan-root' }), recipe());
  await page.waitForFunction(() => document.getElementById('kcPlanPrimary').textContent.indexOf('Update kitchen') !== -1);
  assert.equal(await page.locator('#kcPlanVariant').isVisible(), false, 'manual kitchens do not expose nonfunctional previous-variation controls');
  assert.equal(await page.locator('#loadSelectedLines').isVisible(), false, 'a saved root is not an active edge selection');
  assert.equal(await page.locator('#kcPlanFooterLabel').textContent(), 'Ready to update');
  await page.locator('[data-plan-page="appliances"]').click();
  await page.evaluate(() => window.CM.setUnits(10, 'cm', 1));
  await page.locator('#kcSubpageDone').click();
  assert.equal(await page.locator('#kcPlanLineDescription').textContent(), '1 line · 360 cm');
  assert.equal(await page.locator('#kcPlanFooterMeta').textContent(), 'Selected kitchen');
  await page.locator('#kcPlanPrimary').click();
  const calls = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_update_auto_layout'));
  assert.equal(calls.length, 1, 'Update uses the existing root callback exactly once');
  const update = JSON.parse(calls[0][1]);
  assert.equal((update.recipe || update).modules[0].width_mm, 3600, 'unit changes affect display only');
  await page.evaluate(token => window.CM.autoBuildFinished(token), calls[0][7]);
  await page.evaluate(() => window.CM.invalidateAutoEditTarget());
  await page.waitForFunction(() => document.getElementById('kcPlanPrimary').textContent.indexOf('Create kitchen') !== -1);
});

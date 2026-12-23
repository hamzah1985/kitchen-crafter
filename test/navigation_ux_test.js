'use strict';

const assert = require('node:assert/strict');
const { test } = require('node:test');
const { loadApp } = require('./support/ui_ux_harness');

function click(sandbox, id) {
  const control = sandbox.document.markupElement(id);
  assert.ok(control.fire('click') > 0, id + ' must have a production click handler');
  return control;
}

function press(control, key, keyCode) {
  const handled = { prevented: false, stopped: false };
  assert.ok(control.fire('keydown', {
    key,
    keyCode,
    preventDefault() { handled.prevented = true; },
    stopPropagation() { handled.stopped = true; }
  }) > 0, 'control must have a production keydown handler');
  assert.equal(handled.prevented, true, key + ' must not scroll the dialog');
  assert.equal(handled.stopped, true, key + ' must stay inside the tab/card interaction');
}

test('workflow tabs expose panels and use arrow, Home and End navigation', () => {
  const sandbox = loadApp();
  const element = id => sandbox.document.markupElement(id);
  const catalog = element('workflowCatalog');
  const sets = element('workflowSets');
  const custom = element('workflowCustom');
  const island = element('workflowIsland');
  const settings = element('workflowSettings');

  assert.equal(catalog.tabIndex, 0);
  [sets, custom, island, settings].forEach(tab => assert.equal(tab.tabIndex, -1));
  [
    [catalog, 'grid'],
    [sets, 'kitchenSets'],
    [custom, 'advanced'],
    [island, 'islandBuilder'],
    [settings, 'autoBuilder']
  ].forEach(([tab, panelId]) => {
    const panel = element(panelId);
    assert.equal(tab.getAttribute('aria-controls'), panelId);
    assert.equal(panel.getAttribute('role'), 'tabpanel');
    assert.equal(panel.getAttribute('aria-labelledby'), tab.id);
  });

  press(catalog, 'ArrowRight', 39);
  assert.equal(sets.focused, true);
  assert.equal(sets.getAttribute('aria-selected'), 'true');
  press(sets, 'ArrowRight', 39);
  assert.equal(custom.focused, true);
  assert.equal(custom.getAttribute('aria-selected'), 'true');
  assert.equal(custom.tabIndex, 0);
  assert.equal(catalog.tabIndex, -1);

  press(custom, 'End', 35);
  assert.equal(settings.focused, true);
  assert.equal(settings.getAttribute('aria-selected'), 'true');
  assert.equal(element('app-column').dataset.workflow, 'auto');

  press(settings, 'Home', 36);
  assert.equal(catalog.getAttribute('aria-selected'), 'true');
  press(catalog, 'ArrowLeft', 37);
  assert.equal(settings.getAttribute('aria-selected'), 'true', 'Left wraps to the final visible tab');
});

test('preview canvas accepts programmatic focus after its context menu closes', () => {
  const sandbox = loadApp();
  assert.equal(sandbox.document.markupElement('glcanvas').getAttribute('tabindex'), '-1');
});

test('catalog thumbnail is a keyboard Preview control distinct from Place and Edit', () => {
  const sandbox = loadApp();
  assert.equal(sandbox.CM.load([
    {
      category: 'Base', front: 'door', name: 'Test base',
      lib: 'Built-in', file: 'test_base',
      dw: 60, dh: 88, dd: 61.9,
      wmm: 600, hmm: 880, dmm: 619,
      unit: 'cm', ufactor: 10, udec: 1
    },
    {
      category: 'Base', front: 'drawers', name: 'Test drawers',
      lib: 'Built-in', file: 'test_drawers',
      dw: 80, dh: 88, dd: 61.9,
      wmm: 800, hmm: 880, dmm: 619,
      unit: 'cm', ufactor: 10, udec: 1
    }
  ]), true);

  const grid = sandbox.document.markupElement('grid');
  const cards = grid.childNodes.filter(node => node.className === 'card');
  assert.equal(cards.length, 2, 'catalog load must render both cards');
  cards.forEach(item => {
    item.querySelector = selector => selector === '.thumb' ? item.childNodes[0] : null;
  });
  grid.querySelector = selector => selector === '.card.selected'
    ? cards.find(node => node.getAttribute('aria-current') === 'true') || null
    : null;
  const card = cards[0];
  const thumb = card.childNodes[0];
  const meta = card.childNodes[1];
  const actions = meta.childNodes.find(node => node.className === 'card-actions');
  assert.equal(thumb.getAttribute('role'), 'button');
  assert.equal(thumb.getAttribute('tabindex'), '0');
  assert.match(thumb.getAttribute('aria-label'), /^Preview Base /);
  assert.deepEqual(actions.childNodes.map(node => node.textContent), ['Place', 'Edit']);

  press(thumb, 'Enter', 13);
  assert.equal(card.getAttribute('aria-current'), 'true');
  assert.equal(thumb.getAttribute('aria-pressed'), 'true');
  assert.equal(sandbox.__bridgeCalls.some(call => call[0] === 'place'), false,
    'Preview activation must not trigger Place');

  const nextThumb = cards[1].childNodes[0];
  press(nextThumb, ' ', 32);
  assert.equal(card.getAttribute('aria-current'), null);
  assert.equal(thumb.getAttribute('aria-pressed'), 'false');
  assert.equal(cards[1].getAttribute('aria-current'), 'true');
  assert.equal(nextThumb.getAttribute('aria-pressed'), 'true');
});

test('catalog filters use dimensions and Saved only without a search control', () => {
  const sandbox = loadApp();
  assert.equal(sandbox.CM.load([
    {
      category: 'Base', front: 'door', name: 'Built-in base',
      lib: 'Built-in', file: 'base',
      dw: 60, dh: 88, dd: 61.9, wmm: 600, hmm: 880, dmm: 619,
      unit: 'cm', ufactor: 10, udec: 1
    },
    {
      category: 'Tall', front: 'pantry', name: 'Oak pantry tower', user: true,
      lib: 'Saved', file: 'oak_pantry',
      dw: 80, dh: 220, dd: 61.9, wmm: 800, hmm: 2200, dmm: 619,
      unit: 'cm', ufactor: 10, udec: 1
    }
  ]), true);

  const element = id => sandbox.document.markupElement(id);
  const cards = () => element('grid').childNodes.filter(node => node.className === 'card');
  const saved = element('catalogSavedOnly');
  assert.equal(element('count').textContent, '2 items');
  assert.throws(() => element('catalogSearch'), /No production HTML element/,
    'catalog must not expose a free-text search control');
  assert.throws(() => element('catalogSearchClear'), /No production HTML element/,
    'catalog must not expose a search clear control');
  assert.doesNotThrow(() => element('dimfilters'), 'catalog must expose dimension filters');
  assert.match(cards()[0].childNodes[1].childNodes.find(node => node.className === 'dims').textContent,
    /^W .* × H .* × D /, 'card dimensions must identify each axis');

  assert.equal(sandbox.CM.compactCatalogWidth(80), true);
  assert.equal(element('count').textContent, '1 item');
  assert.equal(cards().slice(-1)[0].childNodes[1].childNodes[1].textContent, 'Oak pantry tower');

  assert.equal(sandbox.CM.compactCatalogWidth(''), true);
  assert.equal(element('count').textContent, '2 items');

  saved.checked = true;
  saved.fire('change');
  assert.equal(element('count').textContent, '1 item');
  assert.equal(cards().slice(-1)[0].childNodes[1].childNodes[1].textContent, 'Oak pantry tower');

  element('reset').fire('click');
  assert.equal(saved.checked, false);
  assert.equal(element('count').textContent, '2 items');
  assert.equal(element('reset').hidden, true);
});

test('Custom and Island keep essentials before a collapsed Finish editor', () => {
  const sandbox = loadApp({
    hook: 'window.CM.__openFinishForTest = openFinishEditor;'
  });
  const element = id => sandbox.document.markupElement(id);
  const html = sandbox.html;

  assert.ok(html.indexOf('id="customFinishDetails"') > html.indexOf('class="adv-grid adv-options-grid"'),
    'Custom Finish must follow the cabinet dimensions and options');
  assert.ok(html.indexOf('id="islandFinishDetails"') > html.indexOf('id="islandModuleList"'),
    'Island Finish must follow the cabinet lineup');

  click(sandbox, 'workflowCustom');
  assert.equal(element('customFinishDetails').hidden, false);
  assert.equal(element('customFinishDetails').open, false, 'Custom Finish starts collapsed');
  assert.equal(element('finishbar').hidden, false);
  assert.ok(element('customFinishSlot').childNodes.includes(element('finishbar')),
    'Custom reuses the shared Finish editor');
  assert.equal(element('customFinishName').textContent, 'as-is');
  sandbox.CM.__openFinishForTest();
  assert.equal(element('customFinishDetails').open, true,
    'a preview/context-menu Finish command opens the inline disclosure');

  click(sandbox, 'workflowIsland');
  assert.equal(element('customFinishDetails').hidden, true);
  assert.equal(element('islandFinishDetails').hidden, false);
  assert.equal(element('islandFinishDetails').open, false, 'Island Finish starts collapsed');
  assert.equal(element('finishbar').hidden, false);
  assert.ok(element('islandFinishSlot').childNodes.includes(element('finishbar')),
    'Island reuses the shared Finish editor');
  sandbox.CM.__openFinishForTest();
  assert.equal(element('islandFinishDetails').open, true,
    'the same Finish command opens the Island disclosure');
});

test('editing an island exposes its primary Update action in the form', () => {
  const sandbox = loadApp({
    hook: `
      window.CM.__setIslandEditForTest = function (active, count) {
        _editingIslandSelection = active;
        _selectionCount = count;
        updateIslandEditingMode();
      };
    `
  });
  const element = id => sandbox.document.markupElement(id);
  click(sandbox, 'workflowIsland');

  sandbox.CM.__setIslandEditForTest(true, 1);
  assert.equal(element('islandCreate').hidden, false);
  assert.equal(element('islandCreate').textContent, 'Create as new');
  assert.equal(element('islandCreate').className, 'savebtn');
  assert.equal(element('islandUpdate').hidden, false);
  assert.equal(element('islandUpdate').textContent, 'Update selected');
  assert.match(element('islandEditModeDetail').textContent, /Update selected below/);

  sandbox.CM.__setIslandEditForTest(true, 3);
  assert.equal(element('islandUpdate').textContent, 'Update 3 islands');
  sandbox.CM.__setIslandEditForTest(false, 0);
  assert.equal(element('islandCreate').hidden, false);
  assert.equal(element('islandCreate').textContent, 'Create & place');
  assert.equal(element('islandCreate').className, 'createbtn');
  assert.equal(element('islandUpdate').hidden, true);
});

test('whole-kitchen entry opens the planner with preferences collapsed', () => {
  const sandbox = loadApp();
  const element = id => sandbox.document.markupElement(id);
  const preferences = element('settingsPanel');
  assert.equal(preferences.tagName, 'DETAILS');
  assert.equal(preferences.open, false);
  assert.equal(element('autoBuilder').hidden, true);

  click(sandbox, 'workflowCustom');
  assert.equal(element('app-column').dataset.workflow, 'custom');
  click(sandbox, 'kitchenStartBtn');
  assert.equal(element('app-column').dataset.workflow, 'auto');
  assert.equal(element('autoBuilder').hidden, false);
  assert.equal(element('advanced').hidden, true);
  assert.equal(preferences.hidden, false);
  assert.equal(preferences.open, false, 'opening planning must not expand general preferences');
  assert.equal(element('workflowSettings').getAttribute('aria-selected'), 'true');
});

test('Start line preview enables the SketchUp preview and repeated clicks keep it enabled', () => {
  const calls = [];
  const sandbox = loadApp({ bridge: {
    cm_line_preview_update(payload) { calls.push(JSON.parse(payload)); }
  } });
  click(sandbox, 'kitchenStartBtn');
  sandbox.runTimers(90);
  assert.equal(calls.length, 0, 'navigation alone must not activate the preview tool');

  for (let attempt = 0; attempt < 2; attempt++) {
    click(sandbox, 'kitchenSelectLines');
    assert.ok(sandbox.runTimers(90) > 0, 'preview update must be scheduled');
    assert.equal(calls.length, attempt + 1);
    assert.equal(calls[attempt].enabled, true, 'Start must enable, rather than toggle off, the preview');
    assert.ok(calls[attempt].planning_payload, 'preview must include the planner request');
  }
});

test('Finish action tracks live selection counts and disables when selection clears', () => {
  const sandbox = loadApp();
  const apply = sandbox.document.markupElement('recolorBtn');
  const summary = sandbox.document.markupElement('finishApplySummary');
  [[0, 'Apply to selection'], [1, 'Apply to 1 selected item'],
    [3, 'Apply to 3 selected items'], [0, 'Apply to selection']].forEach(([count, label]) => {
    sandbox.CM.setSelectionAvailable(count);
    assert.equal(apply.textContent, label);
    assert.equal(apply.disabled, count === 0);
    if (count) {
      assert.match(summary.textContent, /finish, handles/i);
      assert.match(summary.textContent, /construction/i);
      assert.match(summary.textContent, /existing design|types and sizes/i);
    } else {
      assert.match(summary.textContent, /select cabinets or islands/i);
    }
  });
});

test('legacy Finish action remains hidden and cannot apply an empty selection', () => {
  const calls = [];
  const sandbox = loadApp({ bridge: {
    cm_update_settings(...args) { calls.push(args); }
  } });
  const legacy = sandbox.document.markupElement('finishUpdate');
  assert.equal(legacy.hidden, true);
  assert.equal(legacy.tabIndex, -1);
  assert.equal(legacy.getAttribute('aria-hidden'), 'true');
  sandbox.CM.setSelectionAvailable(0);
  click(sandbox, 'recolorBtn');
  click(sandbox, 'finishUpdate');
  assert.equal(calls.length, 0, 'even programmatic activation must reject an empty selection');
  sandbox.CM.setSelectionAvailable(2);
  assert.equal(legacy.hidden, true, 'selection changes must not reveal a second apply action');
});

test('both Finish actions use the same payload and preserve selected cabinet designs', () => {
  const calls = [];
  const sandbox = loadApp({ bridge: {
    cm_update_settings(...args) { calls.push(args); }
  } });
  const element = id => sandbox.document.markupElement(id);
  sandbox.CM.setUnits(1, 'mm', 0);
  sandbox.CM.setSelectionAvailable(3);
  element('handleStyle').value = 'bar';
  element('panelThickness').value = '19';
  element('optShelves').value = '6';
  element('optDrawers').value = '5';
  element('optDoors').value = '2';
  element('optHinge').value = 'right';

  click(sandbox, 'recolorBtn');
  click(sandbox, 'finishUpdate');
  assert.equal(calls.length, 2);
  assert.deepEqual(calls[1], calls[0], 'legacy and primary actions must apply identical settings');
  const options = JSON.parse(calls[0][2]);
  assert.equal(options.handle_style, 'bar');
  assert.equal(options.panel_thickness, 19);
  assert.equal(options.finish_modified_in_plugin, true);
  ['shelves', 'drawers', 'doors', 'hinge', 'width', 'height', 'depth'].forEach(key => {
    assert.equal(Object.hasOwn(options, key), false,
      'Finish action must not copy Custom cabinet design field ' + key);
  });
});

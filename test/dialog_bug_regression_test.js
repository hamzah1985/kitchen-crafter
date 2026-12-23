'use strict';

const assert = require('node:assert/strict');
const { test } = require('node:test');
const { loadApp } = require('./support/ui_ux_harness');

function session() {
  return loadApp({ hook: `
    window.audit = {
      locale: function (value) { NUMBER_LOCALE = value; },
      number: regionalNumber, spec: buildCustomSpec, options: currentOpts,
      filters: state,
      visible: function () { return ALL.filter(passAll).map(function (card) { return card.file; }); }
    };
  ` });
}

function card(factor, decimals) {
  const display = mm => Number((mm / factor).toFixed(decimals));
  return { file: 'base-600', category: 'Base', front: 'door',
    wmm: 600, hmm: 880, dmm: 619, dw: display(600), dh: display(880), dd: display(619),
    unit: factor === 1 ? 'mm' : factor === 10 ? 'cm' : 'in', ufactor: factor, udec: decimals };
}

test('decimal-comma locales preserve invariant number-field decimals in the build payload', () => {
  ['de-DE', 'es-ES', 'fr-FR'].forEach(locale => {
    const s = session();
    s.audit.locale(locale);
    s.CM.setUnits(10, 'cm', 1);
    assert.equal(s.document.markupElement('frontThickness').value, '1.9');
    assert.equal(s.audit.spec().depth, 619, locale);
    assert.equal(s.audit.options().front_thickness, 19, locale);
    assert.equal(s.audit.options().panel_thickness, 18, locale);
    s.CM.setUnits(1, 'mm', 0);
    assert.equal(s.audit.spec().depth, 619, locale + ' unit conversion');
  });
});

test('number parsing accepts invariant decimals and unambiguous localized input', () => {
  const s = session();
  s.audit.locale('de-DE');
  [['1.9', 1.9], ['0.125', 0.125], ['1.234,5', 1234.5], ['1,9', 1.9], ['-0.5', -0.5], ['1.5e2', 150]]
    .forEach(([value, expected]) => assert.equal(s.audit.number(value), expected, value));
  assert.ok(Number.isNaN(s.audit.number('')));
  assert.ok(Number.isNaN(s.audit.number('wrong')));
  s.audit.locale('en-US');
  assert.equal(s.audit.number('1,234.5'), 1234.5);
});

test('catalog size filters track physical cabinets through live unit changes', () => {
  [10, 25.4].forEach(factor => {
    const s = session();
    const original = card(factor, 1);
    s.CM.load([original]);
    s.audit.filters.width.add(original.dw);
    s.audit.filters.depth.add(original.dd);
    assert.deepEqual(Array.from(s.audit.visible()), ['base-600']);
    s.CM.setUnits(1, 'mm', 0);
    assert.deepEqual(Array.from(s.audit.visible()), ['base-600']);
    assert.deepEqual(Array.from(s.audit.filters.width), [600]);
    assert.deepEqual(Array.from(s.audit.filters.depth), [619]);
  });
});

test('catalog refresh converts existing filters when the returned model unit changes', () => {
  const s = session();
  s.CM.load([card(25.4, 1)]);
  s.audit.filters.width.add(23.6);
  s.CM.load([card(1, 0)]);
  assert.deepEqual(Array.from(s.audit.visible()), ['base-600']);
  assert.deepEqual(Array.from(s.audit.filters.width), [600]);
});

test('invalid catalog entries retain the last catalog and allow a valid retry', () => {
  const s = session();
  const valid = card(1, 0);
  s.CM.load([valid]);
  [null, 42, 'broken', []].forEach(invalid => {
    assert.equal(s.CM.load([valid, invalid]), false);
    assert.deepEqual(Array.from(s.audit.visible()), ['base-600']);
    assert.equal(s.CM.load([valid]), true);
  });
});

test('custom front rows are stored to fill the body exactly, not within the 6 mm editor tolerance', () => {
  // The row editor shows ✓ for up to 6 mm of drift, but dmCardIsListed and
  // LayoutRecipe::EPSILON demand rows == height - plinth within 0.001 mm.
  // Three 26.6 cm sections in an 80 cm body used to save as 798 mm and then
  // vanish from the direct-manipulation catalog.
  [['Base', true], ['Wall', false]].forEach(([type, hasPlinth]) => {
    const s = loadApp({ hook: `
      window.rowAudit = {
        spec: buildCustomSpec,
        setRows: function (rows) { _rows = rows; }
      };
    ` });
    s.CM.setUnits(10, 'cm', 1);
    s.document.markupElement('cType').value = type;
    s.document.markupElement('cFront').value = 'custom';
    s.document.markupElement('cH').value = '80';
    s.rowAudit.setRows([
      { type: 'drawer', h: 26.6, locked: false },
      { type: 'drawer', h: 26.6, locked: false },
      { type: 'door', h: 26.6, locked: true, shelves: 1 }
    ]);
    const spec = s.rowAudit.spec();
    const plinth = hasPlinth ? spec.plinth_h : 0;
    const total = spec.rows.reduce((sum, row) => sum + row.height, 0);
    assert.ok(Math.abs(total - (spec.height - plinth)) <= 0.001,
      type + ': rows total ' + total + ' mm for a ' + (spec.height - plinth) + ' mm body');
    assert.equal(spec.rows[2].height, 266, type + ': the locked section absorbed the residual');
    assert.equal(spec.rows[1].height, 268, type + ': the last unlocked section absorbs the residual');
  });
});

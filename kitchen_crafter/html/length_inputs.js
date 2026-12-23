/* Copyright 2026 Bogdan Demchenko. SPDX-License-Identifier: GPL-3.0-only */
(function () {
  "use strict";
  // Preserve the editor's numeric value contract while the visible text uses
  // SketchUp's native parser/formatter. Rounded display strings never feed
  // back into a recipe unless the user actually edits the field.
  var valueProperty = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value");
  var metadata = null, serial = 0, requests = {}, queue = [], timer = null;
  var selector = [
    "#cW", "#cH", "#cDcarc", "#cPlinth", "#autoRunLength", "#autoLegB", "#autoLegC",
    "#autoPeninsulaLength", "#freeformBackRun", "#freeformLeg", "#freeformRightArm", "#freeformPeninsula",
    "#textureWidth", "#textureHeight", "#textureOffsetX", "#textureOffsetY",
    "#handleLength", "#handleDiameter", "#handleProjection", "#handleInset",
    "#panelThickness", "#backThickness", "#frontThickness", "#frontReveal", "#edgeRadius",
    "#serviceVoid", "#cooktopOvenGap", "#countertopThickness", "#finishPanelThickness",
    "#upstandHeight", "#upstandThickness", "[data-island-key]", ".row-h", ".island-module-width-input", ".sets-width", ".sets-run-length"
  ].join(",");

  function connected(input) { return document.documentElement.contains(input); }
  function invalid(input, message) {
    input.setCustomValidity(message || "");
    if (message) input.setAttribute("aria-invalid", "true");
    else input.removeAttribute("aria-invalid");
  }
  function submit(items, callback) {
    var id = String(++serial);
    var timeout = setTimeout(function () {
      if (requests[id]) window.KCSLengths.fail(id, "Length conversion timed out. Please try again.");
    }, 5000);
    requests[id] = { callback: callback, timeout: timeout };
    try { window.sketchup.cm_lengths(id, JSON.stringify(items)); }
    catch (error) { window.KCSLengths.fail(id, error.message); }
  }
  function format(input) {
    if (!metadata || !connected(input)) return;
    queue = queue.filter(function (entry) { return entry.input !== input; });
    queue.push({ input: input, revision: input._kcsLength.revision });
    if (timer) return;
    timer = setTimeout(function () {
      timer = null;
      var batch = queue.splice(0, 256).filter(function (entry) {
        return connected(entry.input) && entry.revision === entry.input._kcsLength.revision &&
          !entry.input._kcsLength.pending && !entry.input.validationMessage && isFinite(Number(entry.input._kcsLength.value));
      });
      if (!batch.length) return;
      submit(batch.map(function (entry, index) {
        var state=entry.input._kcsLength;
        return { id: String(index), mm: Number(state.value) * (state.displayFactor || metadata.factor) };
      }), function (rows) {
        rows.forEach(function (row) {
          var entry = batch[Number(row.id)];
          if (!entry || !connected(entry.input)) return;
          var state = entry.input._kcsLength;
          if (entry.revision !== state.revision || state.pending || entry.input.validationMessage || row.error || document.activeElement === entry.input) return;
          state.acceptedText = row.text;
          valueProperty.set.call(entry.input, row.text);
        });
      });
    }, 20);
  }
  function attach(input) {
    if (input._kcsLength) return;
    var state = { value: input.value, acceptedText: input.value, revision: 0, pending: false, replay: false };
    input._kcsLength = state;
    input.type = "text";
    input.removeAttribute("inputmode");
    input.classList.add("kcs-native-length");
    input.setAttribute("autocomplete", "off");
    Object.defineProperty(input, "value", {
      configurable: true,
      get: function () { return state.value; },
      set: function (value) {
        state.value = String(value == null ? "" : value);
        state.revision += 1;
        state.pending = false;
        state.acceptedText = state.value;
        invalid(input, "");
        valueProperty.set.call(input, state.value);
        format(input);
      }
    });
    function edit(event) {
      if (state.replay) return;
      var text = valueProperty.get.call(input);
      // Browsers emit another change on blur after a validated input or an
      // explicit change. Reuse that exact result so clicking Create does not
      // start a duplicate parse and block the click.
      if (!state.pending && event.type === "change" && state.committedText === text && input.validationMessage) {
        event.stopImmediatePropagation();
        return;
      }
      if (!state.pending && !input.validationMessage && text === state.acceptedText) {
        if (event.type === "change") format(input);
        return;
      }
      event.stopImmediatePropagation();
      state.committedText = null;
      var revision = ++state.revision;
      state.pending = true;
      invalid(input, "Finish entering this length.");
      submit([{ id: "0", text: text }], function (rows) {
        if (!connected(input) || revision !== state.revision) return;
        state.pending = false;
        var row = rows[0] || { error: "Length conversion failed. Please try again." };
        if (row.error) { invalid(input, row.error); return; }
        var value = row.mm / (state.displayFactor || metadata.factor);
        if ((input.dataset.minMm != null && row.mm < Number(input.dataset.minMm) - 1e-8) ||
            (input.dataset.maxMm != null && row.mm > Number(input.dataset.maxMm) + 1e-8)) {
          invalid(input, "Enter a length within the allowed range.");
          return;
        }
        state.value = String(value);
        invalid(input, "");
        // Keep partial text while typing, then show the model's display format
        // after a committed change. The editor always reads the exact number.
        state.acceptedText = event.type === "change" ? row.text : text;
        if (event.type === "change") state.committedText = state.acceptedText;
        valueProperty.set.call(input, state.acceptedText);
        state.replay = true;
        try { input.dispatchEvent(new Event(event.type, { bubbles: true })); }
        finally { state.replay = false; }
      });
    }
    // Capture runs before existing per-field editor handlers.
    input.addEventListener("input", edit, true);
    input.addEventListener("change", edit, true);
    input.addEventListener("blur", function () { if (!state.pending && !input.validationMessage) format(input); });
    format(input);
  }
  function scan() {
    if (!metadata) return;
    Array.prototype.forEach.call(document.querySelectorAll(selector), attach);
  }
  window.KCSLengths = {
    configure: function (next) {
      if (!next || !(Number(next.factor) > 0) || !(window.sketchup && window.sketchup.cm_lengths)) return;
      if (metadata && JSON.stringify(metadata) === JSON.stringify(next)) return;
      metadata = next;
      scan();
      Array.prototype.forEach.call(document.querySelectorAll(".kcs-native-length"), function (input) {
        // A native parse already owns an exact millimetre reply. A display
        // unit/precision change must not invalidate it and leave it pending.
        if(!input._kcsLength.pending)input._kcsLength.revision += 1;
        format(input);
      });
    },
    rebase: function (input, previousFactor, nextFactor) {
      var state=input._kcsLength;
      if(!state||!(nextFactor>0))return false;
      if (state.value !== "") state.value=String(Number(state.value)*(state.displayFactor||previousFactor)/nextFactor);
      state.displayFactor=nextFactor;
      if(!state.pending)state.revision+=1;
      format(input);
      return true;
    },
    receive: function (id, rows) {
      var request = requests[id];
      if (!request) return;
      delete requests[id];
      clearTimeout(request.timeout);
      request.callback(rows);
    },
    fail: function (id, message) {
      this.receive(id, [{ id: "0", error: message || "Length conversion failed." }]);
    }
  };
  new MutationObserver(scan).observe(document.documentElement, { childList: true, subtree: true });
  document.addEventListener("click", function (event) {
    var button = event.target.closest && event.target.closest(
      ".createbtn,.kc-footer-primary,.savebtn,#autoSaveConfig,#finishUpdate"
    );
    if (!metadata || !button) return;
    var invalidInput = Array.prototype.filter.call(document.querySelectorAll(".kcs-native-length"), function (input) {
      return input.offsetParent !== null && (input._kcsLength.pending || input.validationMessage);
    })[0];
    if (invalidInput) {
      event.preventDefault();
      event.stopImmediatePropagation();
      if (invalidInput._kcsLength.pending) invalidInput.focus();
      else invalidInput.reportValidity();
    }
  }, true);
}());

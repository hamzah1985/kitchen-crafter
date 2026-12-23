/* Compact Custom and Island inspectors. Native inputs and their listeners stay intact. */
(function () {
  "use strict";
  var initialized = false, api, selectedModule = null, syncQueued = false, islandUndo = null, refreshingModulePage = false;
  var proxies = [], customPage, islandPage, customFooter, islandFooter, expandedSections = {};
  function byId(id) { return document.getElementById(id); }
  function all(selector, root) { return Array.prototype.slice.call((root || document).querySelectorAll(selector)); }
  function el(tag, className, text) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    if (text != null) node.textContent = text;
    return node;
  }
  function icon(name) { return api && api.icon ? api.icon(name) : ""; }
  function button(className, text, action) {
    var node = el("button", className, text);
    node.type = "button";
    if (action) node.addEventListener("click", action);
    return node;
  }
  function move(id, parent) {
    var node = typeof id === "string" ? byId(id) : id;
    if (node && parent) parent.appendChild(node);
    return node;
  }
  function ancestor(node, className) {
    while (node && node !== document) {
      if (node.classList && node.classList.contains(className)) return node;
      node = node.parentNode;
    }
    return null;
  }
  function labelOf(node) {
    while (node && node.tagName !== "LABEL") node = node.parentNode;
    return node;
  }
  function field(id, parent, caption) {
    var input = byId(id), label = input && labelOf(input);
    if (!label) return null;
    label.classList.add("kc-builder-field");
    if (caption) {
      var found = false;
      Array.prototype.forEach.call(label.childNodes, function (child) {
        if (!found && child.nodeType === 3 && /\S/.test(child.nodeValue)) {
          if (child.nodeValue !== caption + " ") child.nodeValue = caption + " "; found = true;
        }
      });
    }
    if (input.type === "number" && input.parentNode === label) {
      var number = el("span", "number-unit");
      label.insertBefore(number, input);
      number.appendChild(input);
      var unit = label.querySelector(".u");
      if (unit) number.appendChild(unit);
    }
    if (parent) parent.appendChild(label);
    return label;
  }
  function trigger(input, type) {
    if (!input) return;
    var event = document.createEvent("HTMLEvents");
    event.initEvent(type || "change", true, false);
    input.dispatchEvent(event);
  }
  function setInput(id, value) {
    var input = byId(id);
    if (!input || input.disabled) return false;
    if (input.tagName === "SELECT" && !all("option", input).some(function (option) { return option.value === value; })) return false;
    input.value = value;
    trigger(input);
    return true;
  }
  function value(id) { var node = byId(id); return node ? node.value : ""; }
  function selectedText(id) {
    var node = byId(id);
    return node && node.options && node.selectedIndex >= 0 ? node.options[node.selectedIndex].textContent : "";
  }
  function text(id) { var node = byId(id); return node ? node.textContent : ""; }
  function setText(node, content) { if (node && node.textContent !== content) node.textContent = content; }
  function setHTML(node, content) { if (node && node.innerHTML !== content) node.innerHTML = content; }
  function heading(title, suffix) {
    var row = el("div", "kc-builder-head");
    row.appendChild(el("h2", "", title));
    if (suffix) row.appendChild(suffix);
    return row;
  }
  function grid(ids, parent) {
    var node = el("div", "kc-builder-form-grid");
    (ids || []).forEach(function (id) { field(id, node); });
    if (parent) parent.appendChild(node);
    return node;
  }
  function disclosure(title, summary, open) {
    var node = el("details", "kc-builder-disclosure");
    node.open = !!open;
    var head = el("summary");
    head.appendChild(el("span", "", title));
    head.appendChild(el("small", "kc-builder-disclosure-meta", summary || ""));
    node.appendChild(head);
    var body = el("div", "kc-builder-disclosure-body");
    node.appendChild(body);
    node.content = body;
    return node;
  }
  function drill(title, summary, action) {
    var node = button("kc-builder-drill", null, action);
    node.appendChild(el("span", "", title));
    node.appendChild(el("small", "", summary || ""));
    node.insertAdjacentHTML("beforeend", icon("chevron"));
    return node;
  }
  function openDetails(name, title, elements) {
    if (api && api.openDetails) api.openDetails(name, title, elements.filter(function (node) { return !!node; }));
  }
  function proxySelect(id, title) {
    var label = el("label", "kc-builder-field", title);
    var proxy = el("select");
    proxy.setAttribute("aria-label", title);
    label.appendChild(proxy);
    proxies.push({ id: id, node: proxy });
    proxy.addEventListener("change", function () { setInput(id, proxy.value); sync(); });
    return label;
  }
  function nativeToggle(id, caption, hint) {
    var input = byId(id), label = input && labelOf(input);
    if (!label) return el("div");
    while (label.firstChild) label.removeChild(label.firstChild);
    label.className = "kc-builder-toggle-row";
    var copy = el("span", "", caption);
    if (hint) copy.appendChild(el("small", "", hint));
    label.appendChild(copy); label.appendChild(input);
    return label;
  }
  function syncProxies() {
    proxies.forEach(function (pair) {
      var original = byId(pair.id);
      if (!original) return;
      if (pair.signature !== original.innerHTML) {
        pair.signature = original.innerHTML; pair.node.innerHTML = original.innerHTML;
        if (pair.id === "stylePick") all("option", pair.node).forEach(function (option) {
          var name = ({ scandi: "Scandi", smooth: "Smooth", shaker: "Shaker" })[option.value];
          if (name) { option.title = option.textContent; option.textContent = name; }
        });
      }
      pair.node.value = original.value;
      pair.node.disabled = original.disabled || !original.options.length;
    });
  }
  function cabinetSVG(front, color) {
    if (api && api.cabinetSVG) return api.cabinetSVG(front, color);
    var lines = "", y = front === "tall" ? 6 : 25, h = front === "tall" ? 85 : 66;
    function line(a, b, c, d) { return '<path d="M' + a + ' ' + b + 'L' + c + ' ' + d + '"/>'; }
    if (front === "drawers") {
      [y + 18, y + 42].forEach(function (v) { lines += line(25, v, 83, v) + line(47, v + 6, 63, v + 6); });
      lines += line(47, y + 6, 63, y + 6);
    } else if (front === "mixed") lines += line(25, y + 20, 83, y + 20) + line(47, y + 7, 63, y + 7) + line(75, y + 30, 75, y + 42);
    else if (front === "double" || front === "sink") lines += line(54, y, 54, y + h) + line(49, y + 12, 49, y + 24) + line(59, y + 12, 59, y + 24);
    else if (front === "oven") lines += '<rect x="30" y="' + (y + 15) + '" width="48" height="35" fill="#52564e"/><path d="M34 ' + (y + 21) + 'h40M37 ' + (y + 28) + 'h34" stroke="#cccfc5"/>';
    else if (front === "glass") lines += '<rect x="31" y="' + (y + 6) + '" width="46" height="51" fill="#cfdbd4"/>' + line(31, y + 31, 77, y + 31);
    else { lines += line(74, y + 16, 74, y + 29); if (front === "tall") lines += line(25, y + 42, 83, y + 42); }
    color = /^#[0-9a-f]{3,8}$/i.test(color || "") || /^rgba?\([\d\s.,]+\)$/.test(color || "") ? color : "#cbb48e";
    return '<svg viewBox="0 -12 132 123" aria-hidden="true"><ellipse cx="69" cy="106" rx="45" ry="5" fill="#5563440c"/><g stroke="#777b6e" stroke-width=".8" stroke-linejoin="round"><path d="M25 ' + y + 'l22 -14h58l-22 14z" fill="#e5d8be"/><path d="M83 ' + y + 'l22 -14v' + h + 'l-22 14z" fill="#b4ab94"/><path d="M25 ' + y + 'h58v' + h + 'h-58z" fill="' + color + '"/><path d="M28 ' + (y + h) + 'v8h52v-8" fill="#8e8979"/>' + lines + '</g></svg>';
  }
  function finishColor() {
    var swatch = byId("finishMini");
    var color = swatch && window.getComputedStyle(swatch).backgroundColor;
    return color && color !== "rgba(0, 0, 0, 0)" ? color : "#cbb48e";
  }
  function frontArt() {
    var front = value("cFront");
    if (front === "custom" || front === "pantry") return "mixed";
    if (front === "door") return value("optDoors") === "double" ? "double" : (value("cType") === "Tall" ? "tall" : "door");
    if (front === "oven_housing" || front === "oven_micro") return "oven";
    if (front === "glass_door") return "glass";
    return front;
  }
  function makeFooter(mode) {
    var footer = el("footer", "kc-builder-footer");
    footer.id = mode === "custom" ? "kcCustomFooter" : "kcIslandFooter";
    footer.setAttribute("data-builder-workflow", mode);
    var meta = el("div", "kc-builder-footer-meta");
    var summary = el("strong");
    summary.id = mode === "custom" ? "kcCustomSize" : "kcIslandSize";
    meta.appendChild(summary);
    meta.appendChild(el("span", "", mode === "custom" ? "Finished size" : "Finished worktop"));
    footer.appendChild(meta);
    var actions = el("div", "kc-builder-footer-actions");
    footer.appendChild(actions);
    if (mode === "custom") {
      var save = button("kc-builder-secondary kc-builder-save", null, function () {
        var details = byId("savePresetDetails");
        if (details) details.open = true;
        openDetails("preset", "Save as preset", [details]);
      });
      save.setAttribute("aria-label", "Save preset");
      save.title = "Save preset";
      save.innerHTML = icon("bookmark");
      actions.appendChild(save);
      ["cCreate", "cUpdate", "cApplyToSet", "cCancelSetEdit"].forEach(function (id) { move(id, actions); });
    } else {
      var undo = button("kc-builder-secondary", "Undo", function () {
        if (!islandUndo || !window.CM || typeof window.CM.compactRestoreIslandDraft !== "function") return;
        var snapshot = islandUndo; islandUndo = null;
        if (!snapshot.restoreAll) {
          var current = captureIslandDraft();
          if (current && current.state) {
            current.state.modules = snapshot.state.modules;
            snapshot.state = current.state;
          }
        }
        window.CM.compactRestoreIslandDraft(snapshot); sync();
      });
      undo.id = "kcIslandUndo"; undo.disabled = true; actions.appendChild(undo);
      ["islandCreate", "islandUpdate"].forEach(function (id) { move(id, actions); });
    }
    move(footer, byId("app-column"));
    return footer;
  }
  function buildCustom() {
    var host = byId("advanced");
    if (!host) return;
    host.classList.add("kc-builder-host");
    var original = host.querySelector(".adv-section");
    if (original) original.classList.add("kc-builder-original");
    customPage = el("div", "kc-builder-page");
    host.appendChild(customPage);
    var standard = byId("standardDims");
    if (standard) { standard.className = "kc-builder-smallbtn"; standard.textContent = "Standard sizes"; }
    var head = heading("Your custom cabinet", standard);
    head.id = "kcCustomHeading";
    customPage.appendChild(head);
    move("editModeBanner", customPage);
    move("builderNotice", customPage);
    var typeGrid = grid([], customPage);
    field("cType", typeGrid, "Cabinet type");
    typeGrid.appendChild(proxySelect("stylePick", "Front style"));
    customPage.appendChild(el("div", "kc-builder-divider"));
    grid(["cW", "cH", "cDcarc", "cPlinth"], customPage);
    field("cPlinth", null, "Plinth height");
    var dims = el("div", "kc-builder-dims-note"); dims.id = "kcCustomDims"; customPage.appendChild(dims);
    move("builderValidation", customPage);
    var fronts = disclosure("Front layout", "Door layout", false);
    fronts.id = "kcCustomFrontDetails";
    var choices = el("div", "kc-builder-front-options");
    [["door", "Door"], ["double", "Double"], ["drawers", "Drawers"], ["mixed", "Mixed"]].forEach(function (item) {
      var choice = button("kc-builder-front-option", null, function () {
        var nativeFront = item[0] === "double" ? "door" : item[0] === "mixed" ? "custom" : item[0];
        if (setInput("cFront", nativeFront) && nativeFront === "door") setInput("optDoors", item[0] === "double" ? "double" : "single");
        sync();
      });
      choice.setAttribute("data-compact-front", item[0]);
      choice.setAttribute("aria-pressed", "false");
      choice.innerHTML = cabinetSVG(item[0], finishColor());
      choice.appendChild(el("span", "", item[1]));
      choices.appendChild(choice);
    });
    fronts.content.appendChild(choices);
    grid(["optHinge", "optDoors", "optDrawers"], fronts.content);
    field("optHinge", null, "Hinge side"); field("optDoors", null, "Door layout");
    var family = grid(["cFront", "cornerVariant"], fronts.content); family.classList.add("kc-builder-family-grid");
    field("cFront", family, "Cabinet family");
    var sections = button("kc-builder-smallbtn kc-builder-sections-link", "Edit individual front sections ", function () {
      if (value("cFront") !== "custom") setInput("cFront", "custom");
      openDetails("sections", "Front sections", [byId("rowEditor")]);
    });
    sections.insertAdjacentHTML("beforeend", icon("chevron")); fronts.content.appendChild(sections);
    customPage.appendChild(fronts);
    var finish = drill("Appearance", "", function () { if (api.openFinish) api.openFinish(); }); finish.id = "kcCustomFinishRow"; customPage.appendChild(finish);
    var interiors = drill("Interiors", "Off", function () { api.openInteriors(); });interiors.id="kcCustomInteriorsRow";customPage.appendChild(interiors);
    var surfaces = el("div", "kc-builder-surfaces-page"); surfaces.id = "kcCustomSurfaces";
    surfaces.appendChild(nativeToggle("optCountertop", "Add worktop"));
    grid(["countertopThickness", "countertopProfile"], surfaces);
    field("countertopProfile", null, "Edge profile");
    surfaces.appendChild(nativeToggle("optSink", "Add sink"));
    field("sinkModel", surfaces);
    var upstand = disclosure("Backsplash / upstand", "Off", false); upstand.id = "kcCustomUpstand";
    upstand.content.appendChild(nativeToggle("optUpstand", "Add upstand"));
    grid(["upstandHeight", "upstandThickness"], upstand.content);
    field("upstandHeight", null, "Height"); field("upstandThickness", null, "Thickness");
    surfaces.appendChild(upstand);
    var sides = disclosure("Side finishing panels", "Left / right", true);
    grid(["leftSidePanel", "rightSidePanel", "finishPanelThickness"], sides.content);
    sides.content.appendChild(el("p", "kc-builder-helper", "End panels finish the body; cover panels extend to the finished front and floor."));
    surfaces.appendChild(sides);
    if (original) original.appendChild(surfaces);
    var surfaceRow = drill("Worktop & side panels", "Optional", function () { openDetails("surfaces", "Worktop & side panels", [surfaces]); });
    surfaceRow.id = "kcCustomSurfacesRow"; customPage.appendChild(surfaceRow);
    var construction = drill("Advanced dimensions", "18 mm panel · 19 mm front", function () {
      var details = byId("constructionRealismDetails"); if (details) details.open = true;
      openDetails("construction", "Advanced dimensions", [details]);
    }); construction.id = "kcCustomConstructionRow"; customPage.appendChild(construction);
    customPage.appendChild(drill("Notes & references", "Product / installation", function () {
      if (api.openNotes) api.openNotes(); else openDetails("notes", "Notes & references", [byId("notesbar")]);
    }));
    customFooter = makeFooter("custom");
    prepareSectionsEditor();
  }
  function prepareSectionsEditor() {
    var editor = byId("rowEditor"), list = byId("rowList");
    if (!editor || !list) return;
    editor.classList.add("kc-builder-sections-editor");
    var oldHead = editor.querySelector(".row-editor-hdr"), oldBody = editor.querySelector(".row-editor-body");
    if (oldHead) oldHead.classList.add("kc-builder-legacy-hidden");
    if (oldBody) oldBody.classList.add("kc-builder-legacy-hidden");
    var intro = el("p", "kc-builder-helper kc-builder-sections-intro", "Split the cabinet front into rows, from top to bottom.");
    editor.appendChild(intro); editor.appendChild(list);
    var toolbar = el("div", "kc-builder-section-toolbar");
    ["addRowBtn", "duplicateRowBtn", "undoRowBtn"].forEach(function (id) {
      var control = move(id, toolbar);
      if (control) control.className = "kc-builder-smallbtn";
    });
    editor.appendChild(toolbar);
    var add = byId("addRowBtn"); if (add) add.innerHTML = icon("plus") + " Add row";
    move("rowStatus", editor);
    var tools = disclosure("Section tools", "Elevation & redo", false);
    move("rowEditorAvail", tools.content); move("frontElevation", tools.content);
    var redo = move("redoRowBtn", tools.content); if (redo) redo.className = "kc-builder-smallbtn";
    editor.appendChild(tools);
  }
  function prepareSectionRows() {
    all("#rowList .row-item").forEach(function (row, index) {
      if (row.getAttribute("data-compact-prepared") === "true") return;
      var focused = row.contains(document.activeElement) ? document.activeElement : null;
      row.setAttribute("data-compact-prepared", "true");
      var main = el("div", "kc-builder-section-main"), extras = el("div", "kc-builder-section-extras");
      var drag = row.querySelector(".drag-handle"), lock = row.querySelector(".row-lock"), shelves = row.querySelector(".row-shelves");
      if (drag) {
        drag.textContent = String(index + 1);
        drag.title = "Section " + (index + 1) + " details. Drag or use Up / Down arrows to reorder.";
        drag.setAttribute("aria-label", drag.title); drag.setAttribute("aria-expanded", String(!!expandedSections[index]));
        drag.addEventListener("click", function () {
          expandedSections[index] = !expandedSections[index]; extras.hidden = !expandedSections[index];
          drag.setAttribute("aria-expanded", String(!!expandedSections[index]));
        }); main.appendChild(drag);
      }
      if (lock) {
        // Keep the height lock beside the section number so it remains
        // available even when the row details are collapsed.
        lock.title = lock.classList.contains("locked") ? "Unlock height" : "Lock height";
        lock.setAttribute("aria-label", lock.title + " for section " + (index + 1));
        main.appendChild(lock);
      }
      [".row-type", ".row-h", ".row-unit", ".row-del"].forEach(function (selector) {
        var control = row.querySelector(selector);
        if (control) { if (selector === ".row-del") control.innerHTML = icon("trash"); main.appendChild(control); }
      });
      if (shelves) { var shelfIcon = shelves.querySelector(".row-shelf-icon"); if (shelfIcon) shelfIcon.textContent = "Shelves"; extras.appendChild(shelves); }
      extras.hidden = !expandedSections[index]; row.appendChild(main); row.appendChild(extras);
      // Native row rendering restores keyboard focus before this compact
      // decoration runs. Reparenting its control would otherwise drop focus.
      if (focused && document.activeElement !== focused) focused.focus();
    });
  }
  function buildIsland() {
    var host = byId("islandBuilder");
    if (!host) return;
    host.classList.add("kc-builder-host");
    var original = host.querySelector(".adv-section");
    if (original) original.classList.add("kc-builder-original");
    islandPage = el("div", "kc-builder-page"); host.appendChild(islandPage);
    var count = el("span", "kc-builder-eyebrow"); count.id = "kcIslandModuleCount";
    islandPage.appendChild(heading("Build an island", count));
    move("islandEditModeBanner", islandPage);
    var add = byId("islandAddModule");
    if (add) { add.className = "kc-builder-smallbtn"; add.innerHTML = icon("plus") + " Add"; }
    islandPage.appendChild(heading("Cabinet lineup", add));
    move("islandModuleList", islandPage);
    var helper = el("p", "kc-builder-helper"); helper.id = "kcIslandUnitHint"; islandPage.appendChild(helper);
    var dimensions = disclosure("Size & worktop", "", false); dimensions.id = "kcIslandSizeDetails";
    grid(["islandBodyHeight", "islandPlinth", "islandCabinetDepth", "islandWorktopDepth", "islandWorktopThickness", "islandWaterfall", "islandWaterfallHeight", "islandFrontOverhang", "islandLeftOverhang", "islandRightOverhang"], dimensions.content);
    [["islandPlinth", "Plinth height"], ["islandWorktopDepth", "Worktop depth"], ["islandWorktopThickness", "Top thickness"], ["islandWaterfall", "Waterfall sides"], ["islandFrontOverhang", "Front overhang"]].forEach(function (item) { field(item[0], null, item[1]); });
    field("islandName", dimensions.content);
    var reset = move("islandReset", dimensions.content);
    if (reset) { reset.textContent = "Reset island draft"; reset.className = "kc-builder-smallbtn kc-builder-reset"; }
    islandPage.appendChild(dimensions);
    var lighting = disclosure("Lighting", "Optional", false);
    var lampRow = el("label", "kc-builder-toggle-row");
    var lampLabel = el("span", "", "Add pendant lamps");
    lampLabel.appendChild(el("small", "", "Up to three, spaced over the island.")); lampRow.appendChild(lampLabel);
    var lamps = el("input"); lamps.type = "checkbox"; lamps.id = "kcIslandLamps";
    lamps.addEventListener("change", function () {
      if (window.CM && typeof window.CM.compactIslandLamps === "function") window.CM.compactIslandLamps(lamps.checked);
      sync();
    }); lampRow.appendChild(lamps); lighting.content.appendChild(lampRow);
    islandPage.appendChild(lighting);
    var finish = drill("Appearance", "", function () { if (api.openFinish) api.openFinish(); }); finish.id = "kcIslandFinishRow"; islandPage.appendChild(finish);
    var interiors = drill("Interiors", "Off", function () { api.openInteriors(); });interiors.id="kcIslandInteriorsRow";islandPage.appendChild(interiors);
    islandPage.appendChild(drill("Advanced dimensions", "Shared by all modules", function () {
      var details = byId("constructionRealismDetails"); if (details) details.open = true;
      openDetails("construction", "Advanced dimensions", [details]);
    }));
    move("islandValidation", islandPage);
    islandFooter = makeFooter("island");
  }
  function prepareModuleRows() {
    var list = byId("islandModuleList");
    if (!list) return;
    all(".island-module", list).forEach(function (row, index) {
      if (row.getAttribute("data-compact-prepared") === "true") return;
      var focused = row.contains(document.activeElement) ? document.activeElement : null;
      row.setAttribute("data-compact-prepared", "true");
      var nativeFields = row.querySelector(".island-module-fields");
      var nativeId = row.querySelector(".island-module-id");
      var front = row.querySelector(".island-module-front");
      var width = row.querySelector(".island-module-width-input");
      var actions = row.querySelector(".island-module-actions");
      var main = el("div", "kc-builder-module-main");
      var extras = el("div", "kc-builder-module-extras kc-builder-form-grid");
      extras.setAttribute("data-module-id", row.getAttribute("data-module-id"));
      extras._kcModuleRow = row;
      var number = button("kc-builder-module-number", String(index + 1), function () {
        selectModule(row.getAttribute("data-module-id"));
        openDetails("island-module", "Cabinet " + (index + 1) + " details", [extras]);
      });
      number.setAttribute("aria-label", "Module " + (index + 1) + " details");
      number.title = "Module " + (index + 1) + " details";
      main.appendChild(number);
      if (front) {
        front.setAttribute("aria-label", "Module " + (index + 1) + " front");
        main.appendChild(front);
      }
      if (width) {
        width.setAttribute("aria-label", "Module " + (index + 1) + " width");
        main.appendChild(width);
      }
      if (actions) {
        all("button", actions).forEach(function (action, actionIndex) {
          action.innerHTML = icon(actionIndex === 0 ? "back" : actionIndex === 1 ? "chevron" : "trash");
        });
        main.appendChild(actions);
      }
      if (nativeFields) {
        all("label", nativeFields).forEach(function (label) {
          if (!label.querySelector("input, select, textarea")) return;
          label.classList.add("kc-builder-field"); extras.appendChild(label);
        });
      }
      row.appendChild(main); row.appendChild(extras);
      if (nativeId) nativeId.classList.add("kc-builder-legacy-hidden");
      if (nativeFields) nativeFields.classList.add("kc-builder-legacy-hidden");
      row.addEventListener("focusin", function () { selectModule(row.getAttribute("data-module-id")); });
      if (focused && document.activeElement !== focused) focused.focus();
    });
  }
  function selectModule(id) {
    selectedModule = id;
  }
  function refreshOpenModuleDetails() {
    if (refreshingModulePage || !api.back) return;
    var frame = document.querySelector('#kcSubpage [data-kc-page="island-module"]:not([hidden])');
    var old = frame && frame.querySelector(".kc-builder-module-extras");
    if (!old || !old._kcModuleRow || document.documentElement.contains(old._kcModuleRow)) return;
    var id = old.getAttribute("data-module-id"), replacement = null, index = -1;
    all("#islandModuleList .island-module").some(function (row, position) {
      if (row.getAttribute("data-module-id") !== id) return false;
      replacement = row; index = position; return true;
    });
    var focused = old.contains(document.activeElement) ? document.activeElement.getAttribute("data-island-control") : null;
    // Native unit/recipe refreshes replace module rows. Reopen the inspector
    // against those new controls, so it cannot keep editing a detached row.
    refreshingModulePage = true;
    api.back();
    if (replacement) {
      var source = replacement.querySelector(".kc-builder-module-number");
      var extras = replacement.querySelector(".kc-builder-module-extras");
      if (source) source.focus();
      openDetails("island-module", "Cabinet " + (index + 1) + " details", [extras]);
      if (focused && extras) all("[data-island-control]", extras).some(function (control) {
        if (control.getAttribute("data-island-control") !== focused || control.disabled) return false;
        control.focus(); return true;
      });
    }
    refreshingModulePage = false;
  }
  function syncIslandModules() {
    var rows = all("#islandModuleList .island-module");
    rows.forEach(function (row) {
      var front = row.querySelector(".island-module-front"), drawers = row.querySelector(".island-module-drawers");
      var names = { door: "Doors", drawers: drawers ? drawers.value + " drawers" : "Drawers", oven_housing: "Oven housing", built_in_dishwasher_598: "Dishwasher", under_counter_fridge: "Mini fridge", pullout_waste_sorting_600: "Pull-out waste", under_sink_waste_sorting_600: "Under-sink waste" };
      if (front) all("option", front).forEach(function (option) { if (names[option.value]) setText(option, names[option.value]); });
    });
    if (!rows.some(function (row) { return row.getAttribute("data-module-id") === selectedModule; })) {
      selectedModule = rows.length ? rows[0].getAttribute("data-module-id") : null;
    }
    setText(byId("kcIslandModuleCount"), rows.length + " modules");
  }
  function displayedUnit() {
    var unit = byId("islandBodyHeight");
    unit = unit && unit.parentNode.querySelector(".u");
    return unit ? unit.textContent.trim() : "mm";
  }
  function syncFooter() {
    if (customFooter) {
      var apply = byId("cApplyToSet"), update = byId("cUpdate"), create = byId("cCreate");
      var editing = !!((apply && !apply.hidden) || (update && !update.hidden));
      customFooter.setAttribute("data-editing", String(editing));
      setText(byId("kcCustomSize"), text("builderSizeSummary"));
      setText(customFooter.querySelector(".kc-builder-footer-meta > span"), editing ? "Selected cabinet" : "Finished size");
      if (create) setHTML(create, icon("pointer") + " Create cabinet");
      if (update && !update.hidden) setHTML(update, icon("check") + " Update selected");
    }
    if (islandFooter) {
      var islandUpdate = byId("islandUpdate"), islandCreate = byId("islandCreate");
      islandFooter.setAttribute("data-editing", String(!!(islandUpdate && !islandUpdate.hidden)));
      var span = text("islandWorktopSpan").replace(/\s*(mm|cm|m|in|ft)\s*$/, "");
      setText(byId("kcIslandSize"), span + " × " + value("islandWorktopDepth") + " " + displayedUnit());
      if (islandCreate) setHTML(islandCreate, icon("pointer") + " Create island");
      if (islandUpdate && !islandUpdate.hidden) setHTML(islandUpdate, icon("check") + " Update selected");
      var undo = byId("kcIslandUndo");
      if (undo) undo.disabled = !islandUndo;
    }
  }
  function sync() {
    if (!initialized) return;
    syncProxies(); prepareModuleRows(); refreshOpenModuleDetails(); prepareSectionRows(); syncIslandModules(); syncFooter();
    var front = frontArt(), color = finishColor();
    var finishName = text("finishName") || text("customFinishName") || "Finish";
    var selected = byId("editModeBanner");
    var headingNode = byId("kcCustomHeading");
    if (headingNode) setText(headingNode.querySelector("h2"), selected && !selected.hidden ? "Editing cabinet · " + value("cW") + " " + displayedUnit() : "New cabinet");
    var type = value("cType"), choices = all(".kc-builder-front-option");
    if (type !== "Accessories") setText(byId("cDLabel"), "Carcass depth");
    [["optHinge", "Hinge side"], ["optDoors", "Door layout"], ["cFront", "Cabinet family"], ["countertopProfile", "Edge profile"], ["upstandHeight", "Height"], ["upstandThickness", "Thickness"]].forEach(function (item) { field(item[0], null, item[1]); });
    choices.forEach(function (choice) {
      var key = choice.getAttribute("data-compact-front"), nativeKey = key === "double" ? "door" : key === "mixed" ? "custom" : key;
      var native = byId("cFront");
      choice.disabled = !native || !all("option", native).some(function (option) { return option.value === nativeKey; });
      choice.classList.toggle("active", key === front);
      choice.setAttribute("aria-pressed", String(key === front));
    });
    var frontDetails = byId("kcCustomFrontDetails");
    if (frontDetails) setText(frontDetails.querySelector("summary small"), front === "drawers" ? value("optDrawers") + " drawers" : front === "mixed" ? "Custom sections" : "Door layout");
    var unit = displayedUnit(), height = Number(value("cH")) || 0, plinth = Number(value("cPlinth")) || 0;
    var plinthLabel = byId("plinthLabel");
    if (type === "Wall" || type === "Accessories" || (plinthLabel && plinthLabel.hidden)) plinth = 0;
    var note = byId("kcCustomDims");
    if (note) {
      var hText = text("heightBreakdown").replace(/\s+/g, " ").trim();
      var finished = text("builderSizeSummary").split(/×|x/);
      setHTML(note, '<span>Installed H <b>' + String(finished.length > 1 ? finished[1].trim() : Math.round((height + plinth) * 1000) / 1000) + '</b> ' + unit + '</span><span>Finished D <b>' + String(finished.length > 2 ? finished[2].trim().replace(/\s*(mm|cm|m|in|ft)\s*$/, "") : value("cDcarc")) + '</b> ' + unit + '</span>');
      if (type === "Accessories" && value("cFront") === "countertop") {
        setHTML(note, '<span>Slab depth <b>' + Number(value("cH")) + '</b> ' + unit + '</span><span>Thickness <b>' + Number(value("cDcarc")) + '</b> ' + unit + '</span>');
      }
      note.title = hText;
    }
    var customFinishRow = byId("kcCustomFinishRow"), islandFinishRow = byId("kcIslandFinishRow");
    if (customFinishRow) {
      var finishMeta = customFinishRow.querySelector("small"), miniSwatch = finishMeta.querySelector("i");
      if (!miniSwatch) { miniSwatch = el("i", "kc-builder-finish-swatch"); miniSwatch.setAttribute("aria-hidden", "true"); finishMeta.appendChild(miniSwatch); finishMeta.appendChild(el("span")); }
      miniSwatch.style.backgroundColor = color;
      setText(finishMeta.querySelector("span"), finishName);
    }
    if (islandFinishRow) setText(islandFinishRow.querySelector("small"), finishName);
    var worktop = byId("optCountertop"), surfaceRow = byId("kcCustomSurfacesRow");
    if (surfaceRow) setText(surfaceRow.querySelector("small"), worktop && worktop.checked ? "Worktop on" : "Optional");
    var upstandDetails = byId("kcCustomUpstand"), upstandInput = byId("optUpstand");
    if (upstandDetails) setText(upstandDetails.querySelector("summary small"), upstandInput && upstandInput.checked ? "On" : "Off");
    var construction = byId("kcCustomConstructionRow");
    if (construction) setText(construction.querySelector("small"), value("panelThickness") + " " + unit + " panel · " + value("frontThickness") + " " + unit + " front");
    var sizeDetails = byId("kcIslandSizeDetails");
    if (sizeDetails) setText(sizeDetails.querySelector("summary small"), text("kcIslandSize"));
    setText(byId("kcIslandUnitHint"), "Cabinet widths set the island length. All values in " + unit + ".");
    [["islandPlinth", "Plinth height"], ["islandWorktopDepth", "Worktop depth"], ["islandWorktopThickness", "Top thickness"], ["islandWaterfall", "Waterfall sides"], ["islandFrontOverhang", "Front overhang"]].forEach(function (item) { field(item[0], null, item[1]); });
    var lamps = byId("kcIslandLamps");
    if (lamps) {
      lamps.disabled = !(window.CM && typeof window.CM.compactIslandLamps === "function");
      if (window.CM && typeof window.CM.compactIslandLampsState === "function") lamps.checked = !!window.CM.compactIslandLampsState();
    }
  }
  function queueSync() {
    if (syncQueued) return;
    syncQueued = true;
    window.setTimeout(function () { syncQueued = false; sync(); }, 0);
  }
  function captureIslandDraft() {
    return window.CM && typeof window.CM.compactCaptureIslandDraft === "function" ? window.CM.compactCaptureIslandDraft() : null;
  }
  function clearIslandUndo() {
    islandUndo = null;
    all("#islandModuleList input, #kcSubpage .kc-builder-module-extras input").forEach(function (input) {
      input._kcIslandBeforeEdit = null;
      input._kcIslandEditStarted = false;
    });
    queueSync();
  }
  function prepareIslandUndo(event) {
    var target = event.target, row = ancestor(target, "island-module");
    // A module's detail controls temporarily live in the shared subpage.
    // Retain the same Undo transaction there as in the inline module row.
    if (!row) row = ancestor(target, "kc-builder-module-extras");
    if (event.type === "focusin" && row && target.tagName === "INPUT") {
      target._kcIslandBeforeEdit = captureIslandDraft();
      target._kcIslandEditStarted = false;
      return;
    }
    if (event.type === "input" && row && target.tagName === "INPUT") {
      if (!target._kcIslandEditStarted) {
        islandUndo = target._kcIslandBeforeEdit || captureIslandDraft();
        target._kcIslandEditStarted = true;
      }
    } else if (event.type === "change" && row && target.tagName === "SELECT") {
      islandUndo = captureIslandDraft();
    } else if (event.type === "click" && ((row && ancestor(target, "island-module-action")) ||
      target === byId("islandReset") || target === byId("islandAddModule") ||
      (byId("islandAddModule") && byId("islandAddModule").contains(target)))) {
      islandUndo = captureIslandDraft();
      if (islandUndo && target === byId("islandReset")) islandUndo.restoreAll = true;
    }
  }
  function init() {
    if (initialized || !byId("advanced") || !byId("islandBuilder")) return;
    api = window.KCCompact || {};
    initialized = true;
    buildCustom(); buildIsland(); sync();
    document.addEventListener("input", queueSync);
    document.addEventListener("change", queueSync);
    document.addEventListener("click", queueSync);
    ["focusin", "input", "change", "click"].forEach(function (name) { document.addEventListener(name, prepareIslandUndo, true); });
    if (api.registerWorkflowHook) api.registerWorkflowHook(queueSync);
    if (window.MutationObserver) {
      var observer = new MutationObserver(queueSync);
      ["islandModuleList", "rowList", "stylePick", "builderSizeSummary", "islandWorktopSpan", "finishName"].forEach(function (id) {
        var node = byId(id); if (node) observer.observe(node, { childList: true, subtree: true, characterData: true });
      });
      ["editModeBanner", "islandEditModeBanner", "cUpdate", "cApplyToSet", "islandUpdate"].forEach(function (id) {
        var node = byId(id); if (node) observer.observe(node, { attributes: true, attributeFilter: ["hidden", "disabled"] });
      });
    }
  }
  window.KCCompactBuilders = { init: init, sync: sync, clearIslandUndo: clearIslandUndo };
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", init);
  else init();
}());

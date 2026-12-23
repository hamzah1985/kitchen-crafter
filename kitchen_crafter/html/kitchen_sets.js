/* Exact kitchen set starters; ES5 for the supported SketchUp dialog hosts. */
(function () {
  "use strict";
  var CM = window.CM, compact = window.KCCompact;
  var page = document.getElementById("kitchenSets");
  if (!page || !CM || !compact) return;
  function byId(id) { return document.getElementById(id); }
  function clone(value) { return JSON.parse(JSON.stringify(value)); }
  function esc(value) { return String(value).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/"/g, "&quot;"); }
  var labels = { fridge: "Fridge", storage: "Storage", sink: "Sink", prep: "Prep drawers", hob: "Hob / oven", cooktop: "Cooktop drawers", oven_tower: "Oven tower", oven_micro: "Oven + combi tower", drawers: "Drawers", pantry: "Tall pantry", dishwasher: "Dishwasher" };
  var letters = { fridge: "F", sink: "S", hob: "H", cooktop: "H", oven_tower: "O", oven_micro: "M", prep: "P", pantry: "T", dishwasher: "D", storage: "", drawers: "" };
  var catalog = [], selected = null, draft = null, recipe = null;
  var serial = 0, activeRequest = null, requestTimer = null, busyToken = null, busyTimer = null;
  var requestSignature = "", styleValue = "scandi", activeWorkflow = "catalog";
  var isBrowsing = true;
  var saveRequest = null, saveTimer = null, saveSignature = '', drawToken = null, parkedReturn = null, editorRevision = 0;
  var editorSession = 0, saveSession = null;
  var fitLengths = null, saveTimedOut = false;
  function length(mm) { return CM.kitchenSetLength(mm); }
  function cornerWidths(value) {
    return value.rows.length === 1 ? [0, 0] : [1270, 669];
  }
  function spans(value) {
    var corners = cornerWidths(value);
    return value.rows.map(function (rows, index) {
      return rows.reduce(function (total, row) { return total + Number(row.width_mm); }, corners[index]);
    });
  }
  function sizeText(value) { return spans(value).map(length).join(" × "); }
  function diagram(value, className) {
    var sizes = spans(value), corners = cornerWidths(value), l = value.rows.length > 1;
    var scale = Math.min(292 / sizes[0], l ? 110 / sizes[1] : 0.1);
    var width = sizes[0] * scale, depth = 619 * scale;
    var x = (340 - width) / 2, y = l ? 13 : (145 - depth) / 2;
    var svg = '<svg class="' + (className || "") + '" viewBox="0 0 340 145" role="img" aria-label="Schematic top view, F fridge, S sink, H hob, O oven tower, M oven/combi tower, P preparation, T pantry, D dishwasher">';
    function box(px, py, w, h, role, extra) {
      if (value.rotation === 180) { px = 340 - px - w; py = 145 - py - h; }
      svg += '<rect class="' + (extra || (/fridge|sink|hob|cooktop|oven_tower|oven_micro|pantry|dishwasher/.test(role) ? "set-appliance" : "")) + '" x="' + px + '" y="' + py + '" width="' + w + '" height="' + h + '" rx="1"/>';
      if (letters[role] && w > 12 && h > 12) svg += '<text x="' + (px + w / 2) + '" y="' + (py + h / 2 + 1) + '">' + letters[role] + '</text>';
    }
    if (l) box(x, y, corners[0] * scale, depth, "", "set-corner");
    var cursor = corners[0] * scale;
    value.rows[0].forEach(function (row) { var w = row.width_mm * scale; box(x + cursor, y, w, depth, row.role); cursor += w; });
    if (l) {
      cursor = corners[1] * scale;
      value.rows[1].forEach(function (row) { var h = row.width_mm * scale; box(x, y + cursor, depth, h, row.role); cursor += h; });
    }
    return svg + '</svg>';
  }
  function frontThumbnail(value, className) {
    var rows = value.rows || [], main = rows[0] || [], lShape = rows.length > 1;
    var cornerWidth = lShape ? 1270 : 0, total = cornerWidth;
    main.forEach(function (row) { total += Number(row.width_mm); });
    var scaleX = 300 / Math.max(total, 1), scaleY = 130 / 2280;
    var x = (340 - total * scaleX) / 2, floor = 140;
    var upperTop = floor - 2280 * scaleY, upperHeight = 800 * scaleY;
    var upperBottom = upperTop + upperHeight;
    var counterY = floor - 900 * scaleY, baseTop = floor - 880 * scaleY;
    var bodyBottom = floor - 80 * scaleY, bodyHeight = bodyBottom - baseTop;
    var counterSegments = [];
    var svg = '<svg class="' + (className || '') + '" viewBox="0 0 340 150" role="img" aria-label="Front elevation with base and upper kitchen cabinets">';
    function rect(cls, px, py, w, h, radius) {
      if (w <= 0 || h <= 0) return;
      svg += '<rect class="' + cls + '" x="' + px.toFixed(2) + '" y="' + py.toFixed(2) + '" width="' + w.toFixed(2) + '" height="' + h.toFixed(2) + '"' + (radius ? ' rx="' + radius + '"' : '') + '/>';
    }
    function line(cls, x1, y1, x2, y2) {
      svg += '<path class="' + cls + '" d="M' + x1.toFixed(2) + ' ' + y1.toFixed(2) + 'L' + x2.toFixed(2) + ' ' + y2.toFixed(2) + '"/>';
    }
    function doors(px, py, w, h, count, appliance) {
      rect('set-cabinet' + (appliance ? ' set-appliance' : ''), px, py, w, h, 1);
      var doorCount = count || (w >= 800 * scaleX ? 2 : 1), gap = 1.2;
      for (var d = 0; d < doorCount; d++) {
        var dw = w / doorCount, insetX = Math.max(1.2, dw * 0.12), insetY = Math.max(1.2, h * 0.08);
        rect('set-panel', px + d * dw + insetX, py + insetY, dw - insetX * 2 - gap, h - insetY * 2, 0.6);
        if (dw > 7 && h > 9) {
          var hx = px + (d + (d === 0 ? 0.82 : 0.18)) * dw;
          line('set-handle', hx, py + h * 0.43, hx, py + h * 0.59);
        }
      }
    }
    function upperUnits(px, mmWidth, hood) {
      var parts = Math.abs(mmWidth - 750) < 0.001 ? [450, 300] : mmWidth > 600 ? [mmWidth / 2, mmWidth / 2] : [mmWidth];
      parts.forEach(function (part) {
        var w = part * scaleX;
        doors(px, upperTop, w, upperHeight, part >= 800 ? 2 : 1, false);
        if (hood && w > 9) {
          var slotW = Math.min(w * 0.66, 19 * scaleX);
          rect('set-hood-slot', px + (w - slotW) / 2, upperBottom - 5 * scaleY, slotW, 3 * scaleY, 0.5);
          line('set-detail', px + w * 0.28, upperBottom - 9 * scaleY, px + w * 0.72, upperBottom - 9 * scaleY);
        }
        px += w;
      });
      return px;
    }
    function tallUnit(px, mmWidth, role) {
      var w = mmWidth * scaleX, h = floor - upperTop;
      doors(px, upperTop, w, h, role === 'fridge' ? 1 : 1, role === 'fridge');
      if (role === 'fridge') {
        line('set-detail', px + w * 0.08, upperTop + h * 0.52, px + w * 0.92, upperTop + h * 0.52);
        line('set-handle', px + w * 0.82, upperTop + h * 0.32, px + w * 0.82, upperTop + h * 0.46);
        line('set-handle', px + w * 0.82, upperTop + h * 0.61, px + w * 0.82, upperTop + h * 0.74);
      } else if (role === 'oven_tower' || role === 'oven_micro') {
        var applianceH = Math.max(7, h * 0.22), applianceY = upperTop + h * 0.28;
        rect('set-appliance-face', px + w * 0.12, applianceY, w * 0.76, applianceH, 0.8);
        rect('set-appliance-glass', px + w * 0.2, applianceY + applianceH * 0.2, w * 0.6, applianceH * 0.5, 0.5);
        if (role === 'oven_micro') rect('set-appliance-face', px + w * 0.12, applianceY + applianceH + h * 0.035, w * 0.76, applianceH, 0.8);
        line('set-detail', px + w * 0.2, applianceY + applianceH * 0.12, px + w * 0.8, applianceY + applianceH * 0.12);
      }
      return px + w;
    }
    line('set-floor', x - 5, floor, x + total * scaleX + 5, floor);
    var cursor = x;
    if (cornerWidth) {
        var cw = cornerWidth * scaleX;
      doors(cursor, baseTop, cw, bodyHeight, 2, false);
      line('set-detail', cursor + cw * 0.69, baseTop + 2, cursor + cw * 0.69, bodyBottom - 2);
      counterSegments.push([cursor, cw]);
      cursor = upperUnits(cursor, 875, false);
      cursor = upperUnits(cursor, cornerWidth - 875, false);
      cursor = x + cw;
    }
    main.forEach(function (row) {
      var mmWidth = Number(row.width_mm), w = mmWidth * scaleX, role = row.role;
      if (/^(fridge|pantry|oven_tower|oven_micro)$/.test(role)) {
        cursor = tallUnit(cursor, mmWidth, role);
        return;
      }
      if (role === 'hob') {
        doors(cursor, baseTop, w, bodyHeight, 1, false);
        rect('set-appliance-face', cursor + w * 0.16, baseTop + bodyHeight * 0.27, w * 0.68, bodyHeight * 0.48, 0.8);
        rect('set-appliance-glass', cursor + w * 0.22, baseTop + bodyHeight * 0.34, w * 0.56, bodyHeight * 0.3, 0.5);
      } else if (role === 'prep' || role === 'drawers' || role === 'cooktop') {
        rect('set-cabinet', cursor, baseTop, w, bodyHeight, 1);
        for (var drawer = 1; drawer < 3; drawer++) line('set-detail', cursor + 1, baseTop + bodyHeight * drawer / 3, cursor + w - 1, baseTop + bodyHeight * drawer / 3);
        line('set-handle', cursor + w * 0.38, baseTop + bodyHeight / 6, cursor + w * 0.62, baseTop + bodyHeight / 6);
        line('set-handle', cursor + w * 0.38, baseTop + bodyHeight / 2, cursor + w * 0.62, baseTop + bodyHeight / 2);
        line('set-handle', cursor + w * 0.38, baseTop + bodyHeight * 5 / 6, cursor + w * 0.62, baseTop + bodyHeight * 5 / 6);
      } else {
        doors(cursor, baseTop, w, bodyHeight, role === 'sink' ? 2 : 1, role === 'dishwasher');
      }
      upperUnits(cursor, mmWidth, role === 'hob' || role === 'cooktop');
      counterSegments.push([cursor, w]);
      cursor += w;
    });
    var runWidth = total * scaleX;
    counterSegments.forEach(function (segment) {
      rect('set-counter', segment[0] - 0.5, counterY, segment[1] + 1, Math.max(1.2, 20 * scaleY), 0.5);
    });
    rect('set-plinth', x, bodyBottom, runWidth, Math.max(1, 80 * scaleY), 0);
    return svg + '</svg>';
  }
  function error(message) {
    byId("setsError").hidden = !message;
    byId("setsError").textContent = message || "";
  }
  function controlsReady(report) {
    var inputs=page.querySelectorAll('input'),bad=null;
    for(var i=0;i<inputs.length;i++){
      var input=inputs[i];
      if(!input.disabled&&input.offsetParent!==null&&(input.validationMessage||input._kcsLength&&input._kcsLength.pending)){bad=input;break;}
    }
    if(!bad&&draft&&draft.custom&&!byId('setsSaveName').value.trim())bad=byId('setsSaveName');
    if(bad&&report){if(bad._kcsLength&&bad._kcsLength.pending)bad.focus();else bad.reportValidity();}
    return !bad;
  }
  function lengthsReady(report) {
    var inputs=byId('setsRows').querySelectorAll('input');
    for(var i=0;i<inputs.length;i++){
      var input=inputs[i];
      if(!input.disabled&&(input.validationMessage||input._kcsLength&&input._kcsLength.pending)){
        if(report){if(input._kcsLength&&input._kcsLength.pending)input.focus();else input.reportValidity();}
        return false;
      }
    }
    return true;
  }
  function editorSignature(){return JSON.stringify([draft,byId('setsSaveName').value,byId('setsStyle').value,byId('setsUpperDesign').value,isBrowsing,activeWorkflow,editorRevision]);}
  function planSignature(){return JSON.stringify([draft,byId('setsStyle').value,fitLengths]);}
  function footer() {
    var active = activeWorkflow === "sets";
    var valid = controlsReady(false);
    byId("setsFooter").hidden = !active;
    byId("setsPlace").disabled = isBrowsing || !valid || !recipe || !!activeRequest || !!busyToken || !!drawToken;
    byId("setsFooterName").textContent = selected && !isBrowsing ? (draft.name || selected.name) : "Choose a kitchen set";
    byId("setsPlace").textContent = busyToken ? "Building…" : "Create & place";
    byId('setsSave').disabled = !valid || !recipe || !!activeRequest || !!busyToken || !!saveRequest || !!drawToken;
    byId('setsSaveCopy').disabled = byId('setsSave').disabled;
    byId('setsSave').textContent = saveRequest ? (saveTimedOut?'Waiting for save…':'Saving…') : draft && /^user_set_/.test(draft.preset_id) ? 'Update saved set' : 'Save set';
    byId('setsDraw').disabled = !drawToken && (isBrowsing || !valid || !recipe || !!activeRequest || !!busyToken || !!saveRequest);
    byId('setsDraw').setAttribute('aria-pressed',drawToken?'true':'false');
    var drawLabel=byId('setsDraw').querySelector('span');if(drawLabel)drawLabel.textContent=drawToken?'Stop drawing':'Draw set';
  }
  function status(message) { byId("setsStatus").textContent = message; footer(); }
  function browse() {
    stopDrawing();
    isBrowsing = true;
    byId("setsCatalog").hidden = false;
    byId("setsEditor").hidden = true;
    byId("app-column").classList.add("kc-sets-browsing");
    error(""); status("Select a layout to begin");
  }
  function makeEditable() {
    if (!draft || draft.custom) return;
    draft.custom = true; draft.preset_id = 'custom';
    draft.name = byId('setsSaveName').value || selected.name;
    draft.shape = draft.rows.length > 1 ? 'l' : 'straight';
    draft.style_id = byId('setsStyle').value || 'scandi';
    draft.upper_design = selected.upper_design || 'closed';
  }
  function editSet(item) {
    stopDrawing();
    editorSession++;
    fitLengths=null;
    selected = item; draft = clone(item.draft); recipe = null; parkedReturn = null;
    styleValue = item.style_id || 'scandi'; byId('setsStyle').value = styleValue;
    isBrowsing = false; byId('setsCatalog').hidden = true; byId('setsEditor').hidden = false;
    byId('app-column').classList.remove('kc-sets-browsing');
    byId('setsSaveName').value = item.name; byId('setsName').textContent = item.name;
    error(''); renderEditor(); request(); page.scrollTop = 0;
  }
  function renderCatalog() {
    var grid = byId("setsGrid");
    grid.innerHTML = "";
    catalog.forEach(function (item) {
      var button = document.createElement("button");
      var topView = item.draft.rows.length > 1;
      var artwork = topView ? diagram(item.draft, "kc-set-art") : frontThumbnail(item.draft, "kc-set-art");
      var viewLabel = topView ? "top view of L layout" : "front view with upper cabinets";
      button.type = "button"; button.className = "kc-set-card";
      button.setAttribute("data-set-id", item.id);
      button.setAttribute("aria-label", item.name + ", " + viewLabel + ", " + sizeText(item.draft) + (item.separate_fridge ? ", separate refrigerator" : "") + ". Customize set");
      button.innerHTML = artwork + '<strong>' + esc(item.name) + '</strong><span>' + esc(sizeText(item.draft)) + '</span>' + '<span>' + esc(item.description || '') + '</span>' + (item.separate_fridge ? '<span>Separate refrigerator</span>' : '');
      button.addEventListener("click", function () { editSet(item); });
      grid.appendChild(button);
    });
    byId('setsCatalogIntro').textContent = catalog.length + ' complete sets with base and upper cabinets. Select a layout to adjust its cabinets.';
  }
  function renderRows() {
    var container = byId("setsRows"); container.innerHTML = "";
    draft.rows.forEach(function (rows, runIndex) {
      var section = document.createElement("section"); section.className = "kc-sets-run";
      var head = document.createElement('div'); head.className = 'kc-sets-run-head';
      var heading = document.createElement("h3");
      heading.textContent = runIndex === 0 ? "Main run" : "Return run"; head.appendChild(heading);
      var lengthLabel = document.createElement('label'); lengthLabel.textContent = 'Run length';
      var runLength = document.createElement('input'); runLength.type = 'number'; runLength.className = 'sets-run-length';
      runLength.step = 'any'; runLength.min = String(CM.kitchenSetDisplayLength(200));
      runLength.max = String(CM.kitchenSetDisplayLength(12000));
      runLength.setAttribute('aria-label', (runIndex === 0 ? 'Main' : 'Return') + ' run length');
      runLength.value = CM.kitchenSetDisplayLength((fitLengths||spans(draft))[runIndex]); lengthLabel.appendChild(runLength); head.appendChild(lengthLabel); section.appendChild(head);
      runLength.addEventListener('input', function () {
        var mm=CM.kitchenSetReadLength(Number(runLength.value));
        if(!runLength.validationMessage&&isFinite(mm)&&Math.abs(mm-(fitLengths||spans(draft))[runIndex])<0.000001)return;
        clearTimeout(requestTimer); activeRequest = null; recipe = null; footer();
      });
      runLength.addEventListener('change', function () {
        if(runLength.validationMessage || runLength._kcsLength && runLength._kcsLength.pending)return;
        var targets=fitLengths?fitLengths.slice():spans(draft); targets[runIndex]=CM.kitchenSetReadLength(Number(runLength.value));
        if(!fitLengths&&Math.abs(targets[runIndex]-spans(draft)[runIndex])<0.000001){if(!recipe&&!activeRequest)request();return;}
        makeEditable(); request(targets);
      });
      rows.forEach(function (row, index) {
        var el = document.createElement("div"); el.className = "kc-sets-row";
        var choices = Object.keys(labels).map(function (key) { return '<option value="' + key + '">' + labels[key] + '</option>'; }).join("");
        el.innerHTML = '<label>Cabinet ' + (index + 1) + '<select aria-label="Cabinet ' + (index + 1) + ' function">' + choices + '</select></label>' +
          '<label>Width<input class="sets-width" type="number" min="' + CM.kitchenSetDisplayLength(200) + '" max="' + CM.kitchenSetDisplayLength(1200) + '" step="any" aria-label="Cabinet ' + (index + 1) + ' width"></label>' +
          '<button type="button" class="kc-secondary" aria-label="Move cabinet earlier">↑</button><button type="button" class="kc-secondary" aria-label="Move cabinet later">↓</button><button type="button" class="kc-secondary" aria-label="Remove cabinet ' + (index + 1) + '">×</button>';
        var select = el.querySelector("select"), width = el.querySelector("input"), buttons = el.querySelectorAll("button");
        select.value = row.role; width.value = CM.kitchenSetDisplayLength(row.width_mm);
        width.disabled = /^(fridge|sink|hob|cooktop|oven_tower|oven_micro|dishwasher)$/.test(row.role);
        if (width.disabled) {
          width.parentNode.firstChild.nodeValue = 'Width (fixed)';
          width.setAttribute('aria-label', 'Cabinet ' + (index + 1) + ' width, fixed appliance slot');
        }
        select.addEventListener("change", function () {
          if(!lengthsReady(true)){select.value=row.role;return;}
          fitLengths=null;
          makeEditable();
          row.role = select.value;
          if (/^(fridge|sink|hob|cooktop|oven_tower|oven_micro|dishwasher)$/.test(row.role)) row.width_mm = 600;
          renderEditor(); request();
        });
        width.addEventListener("change", function () {
          if(width._setsWidthError){width._setsWidthError=false;width.setCustomValidity('');width.removeAttribute('aria-invalid');}
          if (width.validationMessage || width._kcsLength && width._kcsLength.pending) { recipe = null; footer(); return; }
          var mm = CM.kitchenSetReadLength(Number(width.value));
          if (!isFinite(mm) || mm < 200 || mm > 1200) {
            var message="Cabinet widths must be between " + length(200) + " and " + length(1200) + ".";
            width._setsWidthError=true;width.setCustomValidity(message);width.setAttribute('aria-invalid','true');
            recipe = null; error(message); footer(); return;
          }
          if(Math.abs(mm-Number(row.width_mm))<0.000001){if(!recipe&&!activeRequest)request();return;}
          fitLengths=null;
          makeEditable();
          row.width_mm = mm; renderSummary(); request();
        });
        width.addEventListener("input", function () {
          var mm=CM.kitchenSetReadLength(Number(width.value));
          if(!width.validationMessage&&isFinite(mm)&&Math.abs(mm-Number(row.width_mm))<0.000001)return;
          clearTimeout(requestTimer); activeRequest = null; recipe = null; footer();
        });
        buttons[0].disabled = index === 0; buttons[1].disabled = index === rows.length - 1;
        [0, 1].forEach(function (n) {
          buttons[n].addEventListener("click", function () {
            if(!lengthsReady(true))return;
            fitLengths=null;
            makeEditable();
            var target = index + (n === 0 ? -1 : 1);
            rows[index] = rows[target]; rows[target] = row;
            renderEditor(); request();
            var next = container.querySelectorAll(".kc-sets-run")[runIndex].querySelectorAll(".kc-sets-row")[target];
            next.querySelector("select").focus();
          });
        });
        buttons[2].disabled = rows.length <= 1;
        buttons[2].addEventListener('click', function () {
          if(rows.length <= 1||!lengthsReady(true))return;
          fitLengths=null;
          makeEditable(); rows.splice(index,1); renderEditor(); request();
        });
        section.appendChild(el);
      });
      var add=document.createElement('button'); add.type='button'; add.className='kc-secondary kc-sets-add';
      add.textContent='+ Add cabinet'; add.setAttribute('aria-label','Add cabinet to '+(runIndex===0?'main':'return')+' run'); add.disabled=rows.length>=16;
      add.addEventListener('click',function(){if(!lengthsReady(true))return;fitLengths=null;makeEditable();rows.push({role:'storage',width_mm:600});renderEditor();request();}); section.appendChild(add);
      container.appendChild(section);
    });
  }
  function renderSummary() {
    if (!draft) return;
    var sizes=fitLengths||spans(draft),inputs=byId('setsRows').querySelectorAll('.sets-run-length');
    for(var i=0;i<inputs.length;i++){
      var input=inputs[i];
      if(document.activeElement!==input&&!input.validationMessage&&!(input._kcsLength&&input._kcsLength.pending)&&
          Math.abs(CM.kitchenSetReadLength(Number(input.value))-sizes[i])>0.000001){
        input.value=CM.kitchenSetDisplayLength(sizes[i]);
      }
    }
    byId("setsDiagram").innerHTML = diagram(draft);
    byId("setsDimensions").textContent = sizeText(draft);
    byId("setsCornerField").hidden = draft.rows.length === 1;
    byId("setsCornerNote").textContent = draft.rows.length === 1 ?
      "F Fridge · S Sink · H Cooktop · O Oven tower · M Oven/combi · P Prep · T Pantry · D Dishwasher. Schematic top view." :
      "Native catalog blind corners: base " + length(1270) + " owner / " + length(669) + " return; upper " + length(875) + " owner / " + length(475) + " return. Wall lengths are preserved.";
    if (!draft.rows.some(function(rows){return rows.some(function(row){return row.role==='fridge';});})) byId("setsCornerNote").textContent += " This set leaves the refrigerator separate.";
  }
  function renderEditor() {
    if (!draft) return;
    byId("setsRotation").value = String(draft.rotation);
    byId("setsCorner").value = draft.corner;
    byId('setsShape').value = draft.rows.length>1?'l':'straight';
    byId('setsUpperDesign').value = draft.upper_design || selected.upper_design || 'closed';
    var name=draft.custom?draft.name:selected.name;
    if(document.activeElement!==byId('setsSaveName'))byId('setsSaveName').value=name;
    byId('setsName').textContent=name;
    renderSummary(); renderRows();
  }
  function renderUppers(value) {
    var container = byId("setsUpperRows"), rows = value.provenance && value.provenance.kitchen_set_upper_rows || {};
    var names = { wall: "Wall", corner: "Shared corner", sink_top: "Sink top", hood: "Hood", fridge_top: "Fridge tower", oven_top: "Oven tower", pantry_top: "Pantry top", filler: "Filler" };
    var dimensions = value.build_settings.resolved_dimensions;
    container.innerHTML = '<p class="kc-sets-note">' + esc(length(dimensions.wall_cabinet_height_mm) + " high × " + length(dimensions.wall_cabinet_depth_mm) + " deep · bottom " + length(dimensions.wall_mount_height_mm) + " · top " + length(dimensions.wall_mount_height_mm + dimensions.wall_cabinet_height_mm) + ". Hood and adjacent upper fronts align. Single doors below " + length(800) + "; double doors from " + length(800) + ". Native 2280 mm tall cabinets; closed and glazed uppers vary by design.") + '</p>';
    Object.keys(rows).forEach(function (key) {
      var text = rows[key].map(function (entry) { return (names[entry.role] || "Wall") + " " + length(entry.width_mm); }).join(" + ");
      var p = document.createElement("p"); p.className = "kc-sets-note";
      p.textContent = (key === "A" ? "Main: " : "Return: ") + text; container.appendChild(p);
    });
    var notes = byId("setsPlanningNotes"); notes.innerHTML = "";
    (value.provenance.kitchen_set_planning_notes || []).forEach(function (note) {
      var li = document.createElement("li"); li.textContent = note; notes.appendChild(li);
    });
  }
  function request(lengths) {
    if (!draft) return;
    if(lengths)fitLengths=lengths.slice();
    stopDrawing();
    recipe = null; clearTimeout(requestTimer);
    activeRequest=null;
    if(!lengthsReady(false)){status('Correct the length fields to continue');return;}
    activeRequest = "set-plan-" + (++serial);
    var id = activeRequest;
    requestSignature = planSignature();
    error(""); status("Checking cabinet layout…");
    requestTimer = setTimeout(function () {
      if (activeRequest === id) CM.kitchenSetError("Layout checking timed out. Change a setting to retry.", id);
    }, 30000);
    try { CM.requestKitchenSet(draft, byId("setsStyle").value || "scandi", id, fitLengths); }
    catch (err) { CM.kitchenSetError(err.message || String(err), id); }
  }
  CM.loadKitchenSets = function (items, libraryError) {
    if (!Array.isArray(items) || !items.length) { error("The kitchen set catalog could not be loaded. Reopen the panel to retry."); return; }
    catalog = clone(items); renderCatalog();
    if(libraryError)error('Your saved sets could not be loaded: '+libraryError);
  };
  CM.receiveKitchenSetFit = function (fitted,value,id) {
    if(String(id)!==activeRequest)return false;
    if(!controlsReady(false)){clearTimeout(requestTimer);activeRequest=null;recipe=null;footer();return false;}
    if(requestSignature!==planSignature()){request();return false;}
    draft=clone(fitted);fitLengths=null;requestSignature=planSignature();renderEditor();
    return CM.receiveKitchenSetRecipe(value,id);
  };
  CM.receiveKitchenSetRecipe = function (value, id) {
    if (String(id) !== activeRequest) return false;
    clearTimeout(requestTimer); activeRequest = null;
    if (requestSignature !== planSignature()) { request(); return false; }
    recipe = value;
    renderUppers(value);
    status("Ready · " + sizeText(draft));
    if (activeWorkflow === "sets" && !isBrowsing) CM.previewKitchenSet(recipe);
    return true;
  };
  CM.kitchenSetError = function (message, id) {
    if (String(id) !== activeRequest) return false;
    clearTimeout(requestTimer); activeRequest = null; recipe = null;
    error(String(message)); status("Adjust the layout to continue"); return true;
  };
  function syncStyles() {
    var source = byId("stylePick"), target = byId("setsStyle");
    if (!source.options.length || target.innerHTML === source.innerHTML) return;
    target.innerHTML = source.innerHTML; target.value = styleValue;
    if (!target.value && target.options.length) target.selectedIndex = 0;
  }
  byId("setsStyle").addEventListener("change", function () { styleValue = this.value; request(); });
  byId('setsNew').addEventListener('click',function(){
    editSet({id:'custom',name:'My kitchen set',style_id:byId('setsStyle').value||'scandi',upper_design:'closed',custom:true,
      draft:{preset_id:'custom',custom:true,name:'My kitchen set',shape:'straight',style_id:byId('setsStyle').value||'scandi',upper_design:'closed',corner:'blind',rotation:0,uppers:true,rows:[[{role:'storage',width_mm:600},{role:'drawers',width_mm:600}]]}});
  });
  byId('setsSaveName').addEventListener('input',function(){
    makeEditable();draft.name=this.value.trim();byId('setsName').textContent=draft.name;
    if(recipe){recipe.name=draft.name;recipe.provenance.kitchen_set_id=draft.preset_id;recipe.provenance.kitchen_set_custom=true;}
    footer();
  });
  byId('setsSaveName').addEventListener('change',function(){if(!recipe&&!activeRequest)request();});
  byId('setsShape').addEventListener('change',function(){
    if(!lengthsReady(true)){this.value=draft.rows.length>1?'l':'straight';return;}
    fitLengths=null;
    makeEditable();draft.shape=this.value;
    if(this.value==='l'&&draft.rows.length===1)draft.rows.push(parkedReturn||[{role:'storage',width_mm:600}]);
    if(this.value==='straight'&&draft.rows.length>1)parkedReturn=draft.rows.pop();
    renderEditor();request();
  });
  byId('setsUpperDesign').addEventListener('change',function(){
    if(!lengthsReady(true)){this.value=draft.upper_design||selected.upper_design||'closed';return;}
    makeEditable();draft.upper_design=this.value;renderEditor();request();
  });
  function saveSet(copy) {
    if(!recipe||activeRequest||saveRequest||busyToken||drawToken||!controlsReady(true))return;
    var payload=clone(draft);payload.custom=true;payload.preset_id=!copy&&draft.custom&&/^user_set_/.test(draft.preset_id)?draft.preset_id:'custom';
    payload.name=byId('setsSaveName').value.trim();payload.shape=draft.rows.length>1?'l':'straight';payload.style_id=byId('setsStyle').value||'scandi';payload.upper_design=byId('setsUpperDesign').value;
    if(copy)payload.name=payload.name.slice(0,75)+' copy';
    saveRequest='set-save-'+(++serial);var id=saveRequest;
    saveTimedOut=false;error('');
    saveSignature=editorSignature();
    saveSession=editorSession;
    saveTimer=setTimeout(function(){
      if(saveRequest!==id)return;
      saveTimedOut=true;
      error('Saving has not been confirmed. Wait for the reply, or reopen the panel to check your library.');footer();
    },10000);
    footer();try{CM.saveKitchenSet(payload,id);}catch(err){CM.kitchenSetSaveError(err.message||String(err),id);}
  }
  byId('setsSave').addEventListener('click',function(){saveSet(false);});
  byId('setsSaveCopy').addEventListener('click',function(){saveSet(true);});
  CM.kitchenSetSaved=function(item,items,id){
    if(String(id)!==saveRequest)return false;clearTimeout(saveTimer);saveRequest=null;
    if(saveTimedOut)error('');saveTimedOut=false;
    catalog=clone(items);renderCatalog();
    if(saveSignature===editorSignature())editSet(item);
    else {
      if(saveSession===editorSession){
        // Keep the active fields, but attach subsequent saves to the design
        // just created rather than creating another library entry.
        makeEditable();draft.preset_id=item.id;selected=item;
        if(recipe){recipe.provenance.kitchen_set_id=item.id;recipe.provenance.kitchen_set_custom=true;}
      }
      status('Saved the previous version. Your latest edits are still here and unsaved.');
    }
    return true;
  };
  CM.kitchenSetSaveError=function(message,id){
    if(String(id)!==saveRequest)return false;clearTimeout(saveTimer);saveRequest=null;saveTimedOut=false;error(String(message));footer();return true;
  };
  byId('setsDraw').innerHTML='<svg class="kc-ic" viewBox="0 0 24 24" aria-hidden="true"><path d="m3.25 20.75 1.22-4.43L16.2 4.6a2.4 2.4 0 0 1 3.4 0l.05.05a2.4 2.4 0 0 1 0 3.4L7.9 19.8l-4.65.95Z"/><path d="m4.47 16.32 3.43 3.43m7.68-14.53 3.2 3.2"/></svg><span>Draw set</span>';
  function stopDrawing(){
    if(!drawToken)return;
    drawToken=null;
    try{CM.stopKitchenSetDrawing();}catch(err){error(err.message||String(err));}
    footer();
  }
  byId('setsDraw').addEventListener('click',function(){
    if(drawToken){stopDrawing();status('Drawing stopped');return;}
    if(!recipe||activeRequest||busyToken||saveRequest||!controlsReady(true))return;
    drawToken='set-draw-'+(++serial);var token=drawToken;footer();
    status(draft.rows.length>1?'Click the inside corner, main endpoint, then the perpendicular return.':'Click the wall start and endpoint, or type a length.');
    try{CM.drawKitchenSet(draft,token);}catch(err){CM.kitchenSetDrawFinished(null,token,err.message||String(err));}
  });
  CM.kitchenSetDrawFinished=function(fitted,token,message){
    if(String(token)!==drawToken)return false;
    drawToken=null;
    if(message){error(String(message));footer();return true;}
    if(fitted){draft=clone(fitted);renderEditor();request();}
    else status('Drawing stopped');
    return true;
  };
  byId("setsAppearance").addEventListener("click", function () { compact.openFinish(); });
  byId("setsBack").addEventListener("click", function () { browse(); });
  byId("setsRotation").addEventListener("change", function () { draft.rotation = Number(this.value); renderSummary(); request(); });
  byId("setsCorner").addEventListener("change", function () {
    if(!lengthsReady(true)){this.value=draft.corner;return;}
    fitLengths=null;
    var rotation = draft.rotation;
    draft = clone(selected.draft);
    draft.rotation = rotation;
    renderEditor(); request();
  });
  byId("setsReset").addEventListener("click", function () {
    editorSession++;
    fitLengths=null;
    draft = clone(selected.draft); parkedReturn=null;
    styleValue=selected.style_id||'scandi';byId('setsStyle').value=styleValue;
    renderEditor(); request();
  });
  byId("setsPlace").addEventListener("click", function () {
    if (!recipe || activeRequest || busyToken || drawToken || isBrowsing || !controlsReady(true)) return;
    var invalid = page.querySelector("input:invalid");
    if (invalid) { invalid.reportValidity(); return; }
    busyToken = "set-build-" + (++serial) + "-" + Date.now();
    status("Building kitchen…");
    busyTimer = setTimeout(function () {
      if (busyToken) { busyToken = null; error("Placement has not finished. Complete or cancel placement in SketchUp before trying again."); status("Check SketchUp placement"); }
    }, 330000);
    try { CM.placeKitchenSet(recipe, busyToken); }
    catch (err) { clearTimeout(busyTimer); busyToken = null; error(err.message || String(err)); status("Placement unavailable"); }
  });
  window.KCKitchenSets = {
    buildProgress: function (token, message) {
      if (!busyToken || String(token) !== busyToken) return false;
      status(message); return true;
    },
    buildFinished: function (token) {
      if (!busyToken || String(token) !== busyToken) return false;
      clearTimeout(busyTimer); busyToken = null;
      status("Placement finished · ready to place another"); return true;
    },
    unitsChanged: function (previousFactor,nextFactor) {
      renderCatalog();
      if(!draft)return;
      nextFactor=nextFactor||1/CM.kitchenSetDisplayLength(1);previousFactor=previousFactor||nextFactor;
      var inputs=byId('setsRows').querySelectorAll('input');
      for(var i=0;i<inputs.length;i++){
        var input=inputs[i],run=input.classList.contains('sets-run-length');
        if(!(window.KCSLengths&&KCSLengths.rebase(input,previousFactor,nextFactor)))input.value=Number(input.value)*previousFactor/nextFactor;
        input.min=String(CM.kitchenSetDisplayLength(200));input.max=String(CM.kitchenSetDisplayLength(run?12000:1200));
      }
      renderSummary();if(recipe)renderUppers(recipe);footer();
    }
  };
  compact.registerWorkflowHook(function (workflow) {
    var entering = workflow === "sets" && activeWorkflow !== "sets";
    activeWorkflow = workflow;
    if(workflow!=='sets')stopDrawing();
    syncStyles(); footer();
    if (entering && draft && !isBrowsing) request();
  });
  // Shared appearance controls retain their native event handlers. Recheck the
  // exact set after an edit so preview and placement use the same option bag.
  document.addEventListener("change", function (event) {
    if (activeWorkflow === "sets" && draft && !page.contains(event.target) && event.target.closest && event.target.closest("#kcSubpage")) request();
  });
  // Capture typing before native length parsing, including text not committed
  // to the draft yet. A save reply must never rebuild that active field.
  page.addEventListener('input',function(){editorRevision++;stopDrawing();setTimeout(footer,0);},true);
  page.addEventListener('change',function(){setTimeout(footer,0);},true);
  var originalUnits = CM.setUnits;
  CM.setUnits = function () {
    var previousFactor=1/CM.kitchenSetDisplayLength(1),result=originalUnits.apply(CM,arguments);
    if(result===true)window.KCKitchenSets.unitsChanged(previousFactor,1/CM.kitchenSetDisplayLength(1));return result;
  };
  syncStyles(); browse(); footer();
}());

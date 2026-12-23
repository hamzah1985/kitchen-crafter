require 'minitest/autorun'
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'

class UiContractTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__).freeze
  DIALOG_PATH = File.join(ROOT, 'kitchen_crafter', 'html', 'dialog.html').freeze
  APP_PATH = File.join(ROOT, 'kitchen_crafter', 'html', 'app.js').freeze
  BUILDER_PATH = File.join(ROOT, 'kitchen_crafter', 'builder.rb').freeze
  MAIN_PATH = File.join(ROOT, 'kitchen_crafter', 'main.rb').freeze
  MESH_PREVIEW_PATH = File.join(ROOT, 'kitchen_crafter', 'mesh_preview.rb').freeze
  LINE_PREVIEW_PATH = File.join(ROOT, 'kitchen_crafter', 'line_preview.rb').freeze
  SMART_CUTOUTS_PATH = File.join(ROOT, 'kitchen_crafter', 'smart_cutouts.rb').freeze
  EXPORT_DIALOG_PATH = File.join(ROOT, 'kitchen_crafter', 'html', 'export_dialog.html').freeze
  EXPORT_APP_PATH = File.join(ROOT, 'kitchen_crafter', 'html', 'export_app.js').freeze
  EXPORTER_PATH = File.join(ROOT, 'kitchen_crafter', 'exporter.rb').freeze
  LOADER_PATH = File.join(ROOT, 'kitchen_crafter.rb').freeze
  THUMBNAILER_PATH = File.join(ROOT, 'kitchen_crafter', 'thumbnailer.rb').freeze
  FREEFORM_SCENE_PATH = File.join(ROOT, 'kitchen_crafter', 'html', 'freeform_scene.js').freeze
  NATIVE_CONTEXT_PATH = File.join(ROOT, 'kitchen_crafter', 'native_context_menu.rb').freeze
  LAYOUT_BUILDER_PATH = File.join(ROOT, 'kitchen_crafter', 'layout_builder.rb').freeze
  CONTEXT_MENU_CONTRACT_PATH = File.join(
    ROOT, 'kitchen_crafter', 'context_menu_contract.json'
  ).freeze
  THUMBS_DIR = File.join(ROOT, 'kitchen_crafter', 'thumbs').freeze

  CONSTRUCTION_FIELDS = {
    panel_thickness: ['panelThickness', :number],
    back_thickness: ['backThickness', :number],
    front_thickness: ['frontThickness', :number],
    front_reveal: ['frontReveal', :number],
    edge_radius: ['edgeRadius', :number],
    service_void: ['serviceVoid', :number],
    cooktop_oven_gap: ['cooktopOvenGap', :number],
    hinge_model: ['hingeModel', :select],
    drawer_box_type: ['drawerBoxType', :select],
    detail_quality: ['detailQuality', :select],
    countertop_profile: ['countertopProfile', :select]
  }.freeze

  HANDLE_FIELDS = {
    handle_length: 'handleLength',
    handle_diameter: 'handleDiameter',
    handle_projection: 'handleProjection',
    handle_orientation: 'handleOrientation',
    handle_placement: 'handlePlacement',
    handle_inset: 'handleInset',
    handle_manufacturer: 'handleManufacturer',
    handle_sku: 'handleSku'
  }.freeze

  EXPORT_FIELDS = {
    camera_behavior: ['cameraBehavior', :value],
    image_format: ['imageFormat', :value],
    image_quality: ['imageQuality', :value],
    print_dpi: ['printDpi', :value],
    font_family: ['fontFamily', :value],
    brand_logo: ['brandLogo', :value],
    image_shadows: ['imageShadows', :boolean]
  }.freeze

  def read_utf8(path)
    File.read(path, encoding: 'UTF-8')
  end

  def setup
    @dialog = read_utf8(DIALOG_PATH)
    # Keep structural assertions independent of the deployed app.js line-ending
    # convention (the browser asset is shipped with CRLF on macOS installs).
    @app = read_utf8(APP_PATH).gsub("\r\n", "\n")
    @builder_source = read_utf8(BUILDER_PATH)
    @main = read_utf8(MAIN_PATH).gsub("\r\n", "\n")
    @mesh_preview = read_utf8(MESH_PREVIEW_PATH).gsub("\r\n", "\n")
    @line_preview = read_utf8(LINE_PREVIEW_PATH).gsub("\r\n", "\n")
    @smart_cutouts = read_utf8(SMART_CUTOUTS_PATH).gsub("\r\n", "\n")
    @export_dialog = read_utf8(EXPORT_DIALOG_PATH)
    @export_app = read_utf8(EXPORT_APP_PATH)
    @exporter = read_utf8(EXPORTER_PATH)
    @loader = read_utf8(LOADER_PATH)
    @thumbnailer = read_utf8(THUMBNAILER_PATH).gsub("\r\n", "\n")
    @native_context = read_utf8(NATIVE_CONTEXT_PATH).gsub("\r\n", "\n")
    @layout_builder = read_utf8(LAYOUT_BUILDER_PATH).gsub("\r\n", "\n")
    @context_menu_contract = JSON.parse(read_utf8(CONTEXT_MENU_CONTRACT_PATH))
  end

  def test_settings_tab_shows_only_settings
    # Settings is a preferences page. The catalog grid, the shared toolbar, the
    # catalog rail and the 3D preview all belong to building, not to settings.
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))
    block = style[/#app-column\[data-workflow="settings"\] \#categories,.*?display: none; \}/m]
    refute_nil block, 'Settings needs its own hide rules or it inherits the catalog view'
    ['.dimbar', '#dimfilters', '#finishbar', '#notesbar', '.grid',
     '~ #dmRail', '~ #viewpane'].each do |selector|
      assert_includes block, selector, "Settings must hide #{selector}"
    end
    # The tab strip itself must survive, or there is no way back out.
    refute_includes block, '.workflow-tab'
  end

  def test_native_menu_supports_material_style_clipboard
    assert_includes @native_context, "'Copy appearance'"
    assert_includes @native_context, "'Paste appearance'"
    assert_includes @native_context, 'def copy_material_style'
    assert_includes @native_context, 'Main.copy_material_style'
    assert_includes @native_context, 'Main.update_settings_selection'
    assert_includes @main, 'def self.copy_material_style'
    assert_includes @main, 'MATERIAL_STYLE_OPTION_KEYS'
    assert_includes @main, 'def self.material_style_settings'
  end

  def test_every_workflow_tab_stays_reachable_when_the_strip_overflows
    # With the catalog rail open the panel is too narrow for five tabs, which
    # left Island and Settings unreachable with no affordance.
    assert_includes @dialog, 'id="workflowTabsPrev"'
    assert_includes @dialog, 'id="workflowTabsNext"'
    assert_includes @dialog, 'class="workflow-tabs-wrap"'
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))
    assert_includes style, '.workflow-tabs-wrap .workflow-tabs'
    assert_includes style, 'overflow-x: auto'

    assert_includes @app, 'function updateWorkflowTabArrows()'
    assert_includes @app, 'function scrollWorkflowTabs(direction)'
    # Switching tab from code must pull the active one back into view.
    assert_includes @app, 'function revealWorkflowTab(button)'
    assert_includes @app, 'revealWorkflowTab('
    # The old CEF build ignores scrollIntoView options, so the reveal itself
    # must use scrollLeft arithmetic (other call sites are free to use it).
    reveal = @app[/function revealWorkflowTab\(button\).*?
  \}/m]
    refute_nil reveal
    refute_includes reveal, 'scrollIntoView'
    assert_includes reveal, 'scrollLeft'
  end

  def test_hidden_viewer_control_groups_are_not_forced_visible_by_flex_layout
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))

    assert_match(/\.viewctl-group\[hidden\]\s*\{\s*display:\s*none;/, style)
  end

  def test_hide_interior_is_an_app_setting_not_a_per_cabinet_finish_option
    # It moved out of the Finish card into the Settings tab, because it applies
    # to every cabinet in every workflow rather than to one design.
    assert_includes @dialog, 'id="workflowSettings"'
    assert_includes @dialog, 'id="settingsPanel"'
    assert_includes @dialog, 'id="hideInterior"'

    settings_panel = @dialog[/<(?:div|details) id="settingsPanel".*?
  <\/div>/m]
    refute_nil settings_panel, 'the Settings panel must exist as a top-level panel'
    assert_includes settings_panel, 'id="hideInterior"',
                    'the control must live inside the Settings panel'

    finishbar = @dialog[/<div id="finishbar".*?<main /m] || @dialog
    refute_match(/id="hideInterior"[^>]*>\s*Hide interior parts/, finishbar.to_s.split('settingsPanel').first.to_s,
                 'the finish card must no longer carry the hide-interior control')
  end

  def test_hide_interior_defaults_to_hidden_and_persists
    assert_includes @app, 'var HIDE_INTERIOR_KEY = "kcs_hide_interior";'
    assert_includes @app, 'var HIDE_INTERIOR_DEFAULT = true;'
    # Checked in the markup so the very first paint matches the default.
    assert_match(/<input type="checkbox" id="hideInterior" checked>/, @dialog)
    # Only explicit Save defaults persists; draft and context-menu edits do not.
    assert_equal 2, @app.scan('rememberHideInterior(').length,
                 'only the helper definition and explicit defaults API may persist'
    assert_includes @app, 'rememberHideInterior(!values.interiors);'
    assert_includes @app, 'hi.checked = storedHideInterior();'
  end

  def test_general_settings_expose_theme_and_detail_with_a_fixed_high_viewer
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))
    %w[themePreference modelDetail].each do |id|
      assert_includes @dialog, "id=\"#{id}\""
    end
    refute_includes @dialog, 'id="previewQuality"'
    refute_includes @dialog, 'id="glquality"'
    assert_match(/<select id="themePreference">.*<option value="light" selected>Light<\/option>/,
                 @dialog)
    assert_operator @dialog.index('id="settingsPanel"'), :<,
                    @dialog.index('id="autoBuilder"'),
                    'General settings must appear before native kitchen settings'
    assert_includes @dialog, 'localStorage.getItem("kcs_theme")'
    assert_includes @dialog, 'var choice = "light";'
    assert_includes @app, 'rememberThemePreference(themePreference.value)'
    assert_includes @app, 'String(value || "light")'
    assert_includes @app, 'modelDetail.value !== "detailed"'
    refute_includes @app, 'previewQuality'
    refute_includes @app, 'glquality'
    refute_includes @app, 'kcs_preview_quality'
    refute_includes @app, 'glSetPreviewQuality'
    refute_includes @app, 'glSyncQualityButton'
    assert_includes @app, 'var cap = 2;'
    assert_includes @app, 'return 1024;'
    assert_includes @app, 'var wanted = 8;'
    assert_includes @app, 'var limit = 12;'
    assert_includes @app, 'if(glSoftEdges.length>=12){'
    refute_includes style, '.quality-btn'
    refute_includes style, '@media (prefers-color-scheme: dark)'
    assert_includes style, ':root[data-theme="dark"]'
  end

  def test_appliance_model_visibility_is_an_app_setting_and_build_option
    assert_includes @dialog, 'id="showApplianceModels"'
    assert_includes @dialog, 'without the appliance bodies'
    assert_includes @app, 'var SHOW_APPLIANCE_MODELS_KEY = "kcs_show_appliance_models";'
    assert_includes @app, 'show_appliance_models: showApplianceModelsOn()'
    assert_includes @app, 'applianceModels.checked = storedShowApplianceModels();'
    assert_includes @main, 'show_appliance_models: h.key?(\'show_appliance_models\')'
    assert_includes @main, 'show_appliance_models'
    assert_includes @builder_source, 'show_appliance_models'
  end

  def test_compact_shell_keeps_the_viewer_inline_and_plan_viewport_only
    compact_css = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'compact_ui.css'))
    assert_includes @dialog, 'class="kc-compact-ui"'
    assert_includes @dialog, 'compact_ui.css'
    assert_includes @dialog, 'id="kcPreferencesBtn"'
    assert_includes @dialog, 'id="kcMoreBtn"'
    assert_includes @dialog, 'id="kcViewerExpand"'
    assert_includes @dialog, 'id="kcCompactFooter"'
    assert_match(/#app-column\[data-workflow=["']?auto["']?\]\s*#viewpane\s*\{\s*display:\s*none\s*!important;?\s*\}/, compact_css)
    assert_includes compact_css, '.kc-catalog-heading'
    assert_includes compact_css, '.kc-compact-footer'
    assert_includes compact_css, 'grid-template-columns:repeat(3,minmax(0,1fr))'
    assert_includes compact_css, '.kc-windowbar{display:none}'
    assert_includes @app,
                    'if (compactPreviewShell || !localStorage.getItem("kcs_pane_opened"))'
    assert_includes @app, 'initialPaneOpenTimer = setTimeout'
    refute_includes compact_css, '.kc-brandmark'
    assert_includes compact_css, '.thumb[role="button"]:focus,body.kc-compact-ui .thumb[role="button"]:focus-visible{outline:none}'
    refute_includes @app, 'showToast("Previewing " + frontLabel(c)'
    assert_includes @dialog, 'column.insertBefore(pane'
  end

  def test_compact_catalog_exposes_missing_thumbnail_generation_below_line_planning
    compact_ui = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'compact_ui.js'))
    compact_css = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'compact_ui.css'))
    assert_includes @dialog, 'id="kitchenStart"'
    assert_includes @dialog, 'id="thumbnailPrompt"'
    assert_includes @dialog, 'Generate missing thumbnails'
    assert_includes compact_ui, '"kitchenStart", "thumbnailPrompt"'
    assert_includes compact_ui, 'cm_generate_missing_thumbnails'
    assert_includes compact_css, '.kc-catalog-prompt'
    assert_includes @main, "add_action_callback('cm_generate_missing_thumbnails')"
    assert_includes @main, 'Thumbs.generate_all(true)'
  end

  def test_compact_catalog_exposes_a_direct_plinth_control
    compact_ui = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'compact_ui.js'))
    assert_includes @dialog, 'id="optBase"'
    assert_includes @dialog, 'Recessed plinth'
    assert_includes @dialog, 'Built-in kick'
    assert_includes @dialog, 'Metal base'
    assert_includes @dialog, 'Island base'
    assert_includes compact_ui, 'baseButton.id="kcCatalogBase"'
    assert_includes compact_ui, 'title="Plinth & feet"'
    assert_includes compact_ui, 'function openBase(){openPage("base","Base & plinth",baseDetails);sync();}'
    assert_includes compact_ui, 'insertBefore(baseButton,filters)'
  end

  # The header is a single row: the tab strip carries the panel actions, so the
  # old title row (product name plus collapse button) must not come back.
  def test_compact_header_keeps_only_the_tab_row
    refute_includes @dialog, 'class="title-row"'
    refute_includes @dialog, '<h1>Kitchen Crafter</h1>'
    refute_includes @dialog, 'id="kcCollapseBtn"'
    assert_includes @dialog, '<span>Custom</span>'
    assert_includes @dialog, '<span>Plan</span>'
    refute_includes @dialog, '<span>Custom Cabinet</span>'
    refute_includes @dialog, '<span>Kitchen Plan</span>'

    actions = @dialog[/<div class="kc-topbar-actions">.*?<\/div>/m].to_s
    refute_empty actions, 'the tab row needs its own actions group'
    assert_includes actions, 'id="kcPreferencesBtn"'
    assert_includes actions, 'id="kcMoreBtn"'
    refute_includes actions, 'kc-brandmark'
    refute_includes actions, '<path d="M84 46 L84 210"/>'
    refute_includes actions, 'm12 2 10 5v10l-10 5L2 17V7'

    tabs = @dialog[/<div class="workflow-tabs"[^>]*>(.*?)<\/div>/m, 1].to_s
    refute_empty tabs
    refute_includes tabs, '<svg',
                    'the segmented chips are text only, or they cannot fit 340px'
  end

  def test_compact_title_surface_follows_the_active_theme
    compact_css = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'compact_ui.css'))
    assert_includes compact_css,
                    'body.kc-compact-ui .workflow-tabs-wrap{background:var(--paper);border-bottom:1px solid var(--line)}'
    assert_includes compact_css,
                    'body.kc-compact-ui .workflow-tabs-wrap .kc-iconbtn{color:var(--ink)}'
    refute_includes compact_css, 'body.kc-compact-ui .workflow-tabs-wrap{background:#234d3a}'
    # The active chip is a tinted bordered segment, not a hard-coded green.
    assert_includes compact_css,
                    'body.kc-compact-ui .workflow-tabs .workflow-tab.active{color:var(--accent);border-color:var(--kc-accent-border);background:var(--accent-soft)'
    assert_includes compact_css,
                    'body.kc-compact-ui .workflow-tab.active:after{display:none}'
  end

  def test_loading_a_cabinet_does_not_rewrite_the_hide_interior_setting
    # A universal setting must not be silently reassigned by whatever cabinet,
    # island or draft the user happens to load.
    refute_includes @app, 'setCheck("hideInterior"'
    refute_match(/hiEl\.checked = \(s\.hide_interior/, @app)
    refute_match(/hiddenInterior\.checked = s\.hide_interior/, @app)
    refute_match(/draftHideInterior\.checked = draft\.hide_interior/, @app)
  end

  def test_settings_is_a_real_workflow_tab
    tabs = @dialog[/<div class="workflow-tabs"[^>]*>(.*?)<\/div>/m, 1].to_s
    refute_empty tabs
    assert_includes tabs, 'id="workflowSettings"'
    refute_includes tabs, 'id="workflowAuto"',
                    'Configurator must not return as a fifth visible workflow tab'
    assert_match(/<button id="workflowAuto"[^>]*hidden[^>]*aria-hidden="true"/,
                 @dialog)

    assert_includes @app, 'if (mode === "settings") mode = "auto";'
    assert_includes @app, 'settingsPanel.hidden = _workflow !== "auto"'
    assert_includes @app,
                    'workflowSettings.classList.toggle("active", _workflow === "auto")'
    assert_includes @app,
                    'workflowSettings.addEventListener("click", function () { setWorkflow("auto"); })'
  end

  def test_original_catalog_custom_and_island_keep_the_shared_3d_viewer
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))
    %w[workflowCatalog workflowCustom workflowIsland grid viewpane glcanvas pane-toggle-btn].each do |id|
      assert_includes @dialog, "id=\"#{id}\""
    end

    assert_includes style,
                    '#app-column[data-workflow="auto"] ~ #viewpane { display: none; }'
    assert_match(/#viewpane\s*\{[^}]*width:\s*36px/m, style)
    assert_includes style, '#viewpane.on { flex: 1; width: auto; }'
    assert_includes @app, 'if (_workflow === "auto") return false;'
    assert_includes @app, 'scheduleCustomPreview();'
    assert_includes @app, 'scheduleIslandPreview();'
    assert_includes @app, 'var AUTO_NATIVE_SETTINGS_ONLY = true;'
  end

  def test_generated_kitchens_have_a_native_deep_pick_context_menu
    assert_includes @main, "Sketchup.require 'kitchen_crafter/native_context_menu'"
    assert_includes @main, 'KitchenCrafter::NativeContextMenu.install'
    assert_includes @main, "kcs_menu.add_item('Edit Generated Kitchen Cabinets')"
    refute_includes @main, 'NativeContextMenu.activate(model) if Sketchup.active_model == model'
    assert_includes @main, 'def self.open_managed_module_editor'
    assert_includes @main, 'CM.openManagedModuleFromSketchUp'

    assert_includes @native_context, 'def getMenu(menu, _flags = nil, x = nil, y = nil, view = nil)'
    assert_includes @native_context, 'next if @active_tool'
    assert_includes @native_context, 'def clear_active_tool(tool)'
    assert_includes @native_context, 'helper.path_at(index)'
    assert_includes @native_context,
                    "contract_label('worktop_appliances', 'Worktop & appliances')"
    assert_includes @native_context, "contract_items('base_replacements').each"
    assert_includes @native_context, 'def add_finishing_menu(menu, context, document, entry)'
    assert_includes @app, 'window.CM.openManagedModuleFromSketchUp = function (moduleId, target)'
    assert_includes @app, 'dmEditInCustom(moduleId);'
    refute_includes @app, 'Copy to…',
                    'the browser right-click menu must not offer cross-run copying'
  end

  def test_review_sensitive_dialog_values_use_json_and_safe_preview_text
    assert_includes @main, 'CM.toast && CM.toast(#{msg.to_json})'
    assert_includes @thumbnailer, '#{label.to_s.to_json}'
    refute_includes @thumbnailer, 'js_escape(label)'
    assert_includes @exporter, 'safe_metadata_json'
    assert_includes @exporter, 'title.textContent=(i+1)+\'. \'+m.title'
    assert_includes @exporter, 'note.textContent=m.note'
    refute_match(/d\.innerHTML=.*m\.title/, @exporter)
  end

  def test_stretch_resizer_is_native_context_action_not_toolbar_button
    assert_includes @native_context, 'def resizer_target_from_selection(model)'
    assert_includes @native_context, 'def standalone_resize_available?(context)'
    assert_includes @native_context, "when 'cabinet.resize'"
    resize_action = @context_menu_contract['menu_actions'].detect do |item|
      item['command'] == 'cabinet.resize'
    end
    assert_equal 'Resize cabinet (stretch)', resize_action['label']
    assert_includes @native_context, 'Resizer.activate_tool'
    assert_includes @main, "kcs_menu.add_item('Resize Cabinet (Stretch)')"
    refute_includes @main, '@resize_command = UI::Command'
    refute_includes @main, '@toolbar.add_item(@resize_command)'
    assert_includes @main, '@toolbar.add_item(@open_command)'
  end

  # Built-in cards place in the catalog-wide style, so the catalog needs one
  # image PER STYLE. The viewer must pick from the real on-disk inventory Ruby
  # ships rather than hardcoding a style, and the SVG silhouette is a last
  # resort for presets with no image — not the response to any customisation.
  def test_card_images_cover_every_style_and_svg_is_the_last_resort
    refute_match(/dynamicCard\s*=.*STYLE !== "scandi"/, @app,
                 'the thumbnail gate must not hardcode a style')
    refute_includes @app, 'thumbStillMatches',
                    'the finish/hardware gate is gone; images win when they exist'
    assert_includes @app, 'function cardImageSrc(c) {'
    assert_includes @app, 'if (c.thumbs && c.thumbs[CATALOG_STYLE]) return c.thumbs[CATALOG_STYLE];'
    assert_includes @app, 'var imageSrc = cardImageSrc(c);'
    # A saved card keeps its own single image whatever style is selected.
    assert_includes @app, 'if (c.user) return c.thumb || "";'

    # Ruby ships the real per-style inventory.
    assert_includes @main, "'thumbs' => builtin_thumbnail_urls(p[:key])"
    assert_includes @main, 'def self.builtin_thumbnail_urls(key)'
    assert_includes @main, "File.join(THUMBS_DIR, \"\#{key}__\#{style}.png\")"
    assert_includes @main, 'def self.usable_thumbnail_file?(path)'
    assert_includes @main, 'def self.thumbnail_url(path)'
    assert_includes @thumbnailer, 'Main.usable_thumbnail_file?(path)'
  end

  # "Generate Card Images" must cover every style, or switching style still
  # lands on silhouettes for anything not yet rendered.
  def test_thumbnail_generator_renders_every_builtin_in_every_style
    thumbs = read_utf8(File.join(ROOT, 'kitchen_crafter', 'thumbnailer.rb')).gsub("\r\n", "\n")
    generator = thumbs[/def self\.generate_all.*?^    end$/m].to_s
    refute_empty generator, 'could not locate generate_all'

    assert_includes generator, 'Main::STYLES.each do |style_entry|'
    assert_includes generator, 'Main::PRESETS.each do |p|'
    # Generated art must land in the writable user-data folder, NEVER inside the
    # signed extension folder, which is replaced wholesale on every update.
    assert_includes generator, 'Main.generated_thumbnail_path(item[:key], item[:style])'
    assert_includes generator, 'FileUtils.mkdir_p(Main::GENERATED_THUMBS_DIR)'
    refute_includes generator, 'FileUtils.mkdir_p(Main::THUMBS_DIR)'
    # only_missing skips per style+preset, counting art the package already ships.
    assert_includes generator, 'if only_missing && (valid_thumbnail?(out) || already_shipped?(item))'
    # A total failure must reach the user, not just the Ruby Console.
    assert_includes generator, 'UI.messagebox("Card image generation failed'
    # A run that renders nothing has to say WHY, in the dialog and in a log
    # file — the Ruby Console is not a diagnostic channel real users have open.
    assert_includes generator, 'first_error ||='
    assert_includes generator, 'log_line("FAIL'
    assert_includes generator, 'First failure:'
    assert_includes @thumbnailer, 'def self.log_path'
    assert_includes @thumbnailer, "File.join(Main::GENERATED_THUMBS_DIR, 'generation.log')"
  end

  # `target[key] = value rescue nil` is a TRAP: Ruby parses it as
  # `target[key] = (value rescue nil)`, so the rescue guards the value and the
  # assignment itself runs bare. That is what let an ArgumentError from one
  # unsupported rendering option escape and kill card-image generation outright.
  # Any such assignment must be parenthesised or wrapped in begin/rescue.
  def test_no_unguarded_assignment_rescue_modifiers
    offenders = []
    Dir.glob(File.join(ROOT, 'kitchen_crafter', '**', '*.rb')).sort.each do |path|
      File.readlines(path, encoding: 'UTF-8').each_with_index do |line, index|
        next unless line =~ /\brescue\b/
        # lhs[...] = value rescue   /   lhs.attr = value rescue   (unparenthesised)
        next unless line =~ /^\s*[A-Za-z_@][A-Za-z0-9_.:]*(\[[^\]]*\]|\.[a-z_]+)\s*=\s*[^=(]/
        offenders << "#{File.basename(path)}:#{index + 1}: #{line.strip}"
      end
    end
    assert_empty offenders,
                 "rescue modifier does not protect these assignments:\n#{offenders.join("\n")}"
  end

  # One refused option must not abort the whole render run.
  def test_rendering_options_are_applied_individually
    apply = @thumbnailer[/def self\.apply_studio_options.*?\n    end/m].to_s
    refute_empty apply, 'could not locate apply_studio_options'
    assert_includes apply, "set_option(model.rendering_options, STUDIO_RENDER, 'rendering')"
    assert_includes apply, "set_option(model.shadow_info, STUDIO_SHADOW, 'shadow')"
    code = apply.lines.reject { |l| l.strip.start_with?('#') }.join
    refute_match(/options\[key\] = value rescue nil/, code,
                 'the bare rescue-modifier form must not come back')

    setter = @thumbnailer[/def self\.set_option.*?\n    end/m].to_s
    assert_includes setter, 'begin'
    assert_includes setter, 'rescue StandardError => e'
    assert_includes setter, 'log_line('
  end

  # Saving a design renders its card image immediately, and a render failure is
  # reported without falsely claiming the preset itself was not saved.
  def test_saving_a_preset_renders_its_card_image
    save = @main[/def self\.save_preset.*?\n    end/m].to_s
    refute_empty save, 'could not locate save_preset'

    assert_includes save, 'rendered = Thumbs.generate_one('
    assert_includes save, 'refresh_catalog'
    assert_includes save, 'if rendered.nil?'
    assert_includes save, 'CM.toast'
    assert_includes save, 'display_dimensions(s[:width], s[:height])'
    refute_includes save, '(s[:width] / 10.0).round'
    # The write must happen before the render, so a failed picture never costs
    # the user the preset.
    write_at  = save.index('edit_user_presets')
    render_at = save.index('Thumbs.generate_one')
    assert_operator write_at, :<, render_at
  end

  # The catalog must prefer locally generated art over whatever shipped, or
  # regenerating a style would appear to do nothing.
  def test_generated_images_win_over_shipped_ones
    assert_includes @main, 'GENERATED_THUMBS_DIR = File.join(USER_DATA_DIR'
    assert_includes @main, 'def self.generated_thumbnail_path(key, style)'
    urls = @main[/def self\.builtin_thumbnail_urls\(key\).*?\n    end/m].to_s
    refute_empty urls, 'could not locate builtin_thumbnail_urls'
    generated_at = urls.index('generated_thumbnail_path')
    shipped_at   = urls.index('builtin_thumbnail_path')
    legacy_at    = urls.index('legacy_builtin_thumbnail_path')
    refute_nil generated_at
    assert_operator generated_at, :<, shipped_at, 'generated art must be checked first'
    assert_operator shipped_at, :<, legacy_at, 'shipped per-style art beats the legacy single image'
  end

  # The startup handshake is a JS ping that Ruby answers with CM.load. The
  # re-ping used to be scheduled on the line AFTER sketchup.cm_ready(), so one
  # throw from a not-yet-wired bridge killed the retry loop permanently and the
  # panel sat on "Loading cabinets…" until the window was reopened.
  def test_catalog_handshake_retry_survives_a_failed_ping
    body = @app[/function ready\(\) \{.*?\n  \}/m].to_s
    refute_empty body, 'could not locate the ready() handshake'

    assert_includes body, 'try {', 'the bridge ping must be guarded'
    assert_includes body, 'sketchup.cm_ready();'
    assert_includes body, 'catch (pingError)'
    # The re-ping must be scheduled OUTSIDE the guarded call, so a throw can
    # never skip it.
    ping_at = body.index('sketchup.cm_ready();')
    catch_at = body.index('catch (pingError)')
    reschedule_at = body.index('_readyTimer = setTimeout(ready,')
    refute_nil reschedule_at, 'ready() must always reschedule itself'
    assert_operator reschedule_at, :>, catch_at,
                    'the retry must be scheduled after the catch, not inside the try'
    assert_operator catch_at, :>, ping_at

    # ...and the user must eventually be told, with a way to act.
    assert_includes @app, 'function showCatalogStalled()'
    assert_includes @app, 'CATALOG_STALL_MS'
    assert_includes body, '_readyWaitMs += retryDelay;'
    assert_includes @app, 'retry.textContent = "Retry";'
  end

  # A raise inside cm_ready used to abort the callback silently — no CM.load,
  # no message, trace only in the Ruby Console nobody has open.
  def test_catalog_callback_reports_failure_to_the_dialog
    callback = @main[/add_action_callback\('cm_ready'\).*?\n      end/m].to_s
    refute_empty callback, 'could not locate the cm_ready callback'

    assert_includes callback, 'rescue StandardError => e'
    assert_includes callback, 'catalog load failed'
    assert_includes callback, 'report_catalog_failure(e)'
    assert_includes @main, 'CM.catalogError'
  end

  def test_whole_set_finish_diagnostic_is_debug_only
    diagnostic = @main.index('puts "[Kitchen Crafter] whole-set finish:')
    refute_nil diagnostic
    guard = @main.rindex('if KitchenCrafter.debug?', diagnostic)
    refute_nil guard
    assert_operator diagnostic - guard, :<, 120,
                    'the whole-set success diagnostic escaped its debug guard'
  end

  def test_catalog_bootstrap_loads_the_shared_context_menu_contract_before_cards
    callback = @main[/add_action_callback\('cm_ready'\).*?push_selection_state\(true\)/m].to_s
    refute_empty callback, 'could not locate the complete cm_ready bootstrap'

    contract_at = callback.index('CM.setContextMenuContract')
    catalog_at = callback.index('CM.load(')
    refute_nil contract_at, 'cm_ready does not send the shared context-menu contract'
    refute_nil catalog_at, 'cm_ready does not send the catalog'
    assert_operator contract_at, :<, catalog_at,
                    'the menu contract must arrive before cards can open a preview menu'
    assert_includes @app, 'setContextMenuContract: function (contract)'
    assert_includes @app, 'contract.schema_id !== "kcs.cabinet_context_menu"'
  end

  def test_open_dialog_rechecks_model_units_without_reloading_the_catalog
    callback = @main[/add_action_callback\('cm_units'\).*?\n      end/m].to_s
    refute_empty callback, 'the open dialog needs a unit-refresh bridge'
    assert_includes callback, 'display_unit'
    assert_includes callback, 'CM.setUnits'
    assert_includes @app, 'function startModelUnitPolling()'
    assert_includes @app, 'sketchup.cm_units()'
    assert_includes @app, 'setUnits: function (factor, unit, decimals)'
    assert_includes @app, 'card.dw = uget(Number(card.wmm))'
    assert_includes @app, '"autoRunLength", "autoLegB"'
    assert_includes @app, '"freeformBackRun", "freeformLeg"'
  end

  def test_3d_viewer_does_not_expose_worktop_toggle
    refute_includes @dialog, 'id="dmWorktopRegen"'
    refute_includes @app, 'function dmRegenerateWorktop()'
    refute_includes @app, 'function dmSyncWorktopButton()'
  end

  def test_3d_viewer_does_not_expose_plan_view_toggle
    refute_includes @dialog, 'id="viewPlan"'
    refute_includes @app, 'viewPlan'
  end

  def test_configurator_uses_the_3d_preview_without_an_embedded_2d_plan
    assert_includes @dialog, 'id="autoBuilder"'
    assert_includes @dialog, 'id="glcanvas"'
    refute_includes @dialog, 'id="autoPlanSketch"'
    refute_includes @dialog, 'synchronized 2D and 3D views'
    refute_includes @dialog, '2D plan and 3D preview'
    refute_includes @app, 'auto-plan-sketch'
  end

  def test_island_3d_viewer_has_a_module_aware_context_menu
    assert_includes @app,
                    'function dmShowIslandViewportMenu(clientX, clientY, moduleId, returnFocus)'
    assert_includes @app, 'if (_workflow === "island")'
    assert_includes @app, 'dmIslandModuleById(islandId)'
    labels = @context_menu_contract['menu_actions'].map { |item| item['label'] }
    %w[Sink Cooktop].each { |label| assert_includes labels, label }
    [
      'Open all island cabinets', 'Add lamps', 'Module type',
      'Oven appliance', 'Edit module width…', 'Move module left',
      'Move module right'
    ].each { |label| assert_includes labels, label }
    assert_includes @app, 'var ISLAND_LAMP_COUNT = 3;'
    assert_includes @app, 'var ISLAND_LAMP_DIAMETER_MM = 330;'
    assert_includes @app, 'var ISLAND_LAMP_SPACING_MM = 625;'
    assert_includes @app, 'var ISLAND_LAMP_CEILING_HEIGHT_MM = 3000;'
    assert_includes @app, 'var ISLAND_LAMP_THREE_MIN_WORKTOP_SPAN_MM = 2300;'
    assert_includes @app, 'var ISLAND_LAMP_TWO_MIN_WORKTOP_SPAN_MM = 1700;'
    assert_includes @app, 'var ISLAND_LAMP_ONE_MIN_WORKTOP_SPAN_MM = ISLAND_LAMP_DIAMETER_MM;'
    assert_includes @app, 'function islandLampCountForWidth(widthMm)'
    assert_includes @app, 'function islandLampLayoutAvailable()'
    assert_includes @context_menu_contract['island_module_types'].map { |item| item['label'] },
                    'Built-in bar fridge'
    assert_includes @mesh_preview, "get_attribute(dict, 'island_module_id', nil)"
    assert_includes @mesh_preview, 'plinth, or island worktop'
  end

  def test_island_has_its_own_countertop_thickness_and_waterfall_contract
    assert_includes @dialog, 'id="islandWorktopThickness"'
    assert_includes @dialog, 'data-island-key="worktop_thickness"'
    assert_includes @dialog, 'id="islandWaterfallHeight"'
    assert_includes @dialog, 'data-island-key="waterfall_height"'
    assert_includes @dialog, 'id="islandSurfaceDimensions"'
    waterfall = @dialog[/<select id="islandWaterfall">.*?<\/select>/m].to_s
    assert_equal %w[none left right both], waterfall.scan(/<option value="([^"]+)"/).flatten
    assert_includes waterfall, '<option value="both" selected>Both sides</option>'
    assert_includes @app, 'function islandWaterfallValue(value)'
    assert_includes @app, 'island_worktop_thickness = isFinite(thickness) ? thickness : 20'
    assert_includes @app, 'options.island_waterfall_height = isFinite(waterfallHeight)'
    assert_includes @app, 'worktop_thickness: _islandState.worktop_thickness'
    assert_includes @app, 'waterfall_height: _islandState.waterfall_height'
    assert_includes @app, 'function islandSurfaceDimensionText()'
    assert_includes @app, 'function dmRenderIslandSurfaceDimensions(svg, recipe, mvp, cssW, cssH)'
    assert_includes @app,
                    'var height = recipe.lamps === true ? ISLAND_LAMP_CEILING_HEIGHT_MM :'
    assert_includes @app,
                    'recipe.body_height + recipe.plinth_h + recipe.worktop_thickness;'
    assert_includes @builder_source, "when 'island_countertop'"
    assert_includes @builder_source, 'def build_island_countertop'
    assert_includes @builder_source, "'Island Countertop'"
    assert_includes @builder_source, 'add_island_waterfall_legs'
    assert_includes @builder_source, 'island_waterfall_piece_count'
    assert_includes @smart_cutouts, 'Island Countertop'
    assert_includes @smart_cutouts, "get_attribute(Builder.adict_for(entity), 'island_role')"
  end

  def test_island_exposes_the_custom_construction_and_realism_card
    assert_includes @dialog, 'id="constructionRealismDetails"'
    assert_includes @dialog, 'id="constructionDetailsHome"'
    assert_includes @dialog, 'id="islandConstructionDetailsSlot"'
    assert_includes @dialog, 'Construction &amp; realism below applies to every island module.'
    assert_includes @app, 'function placeConstructionDetails(mode)'
    assert_includes @app, 'prepareIslandConstructionDetails()'
    assert_includes @app, 'constructionOpts())'
    assert_includes @app, 'placeConstructionDetails(_workflow)'
  end

  def test_island_base_is_exposed_and_keeps_the_island_selector_live
    assert_equal %w[plinth builtin legs island_base], select_values(@dialog, 'optBase')
    assert_includes @dialog, '>Island base</option>'
    assert_includes @app, 'base: elVal("optBase") || "plinth"'
    assert_includes @app, 'setNA("optBase", true)'
    assert_includes @builder_source, "ISLAND_BASE_COLOR"
    refute_includes @builder_source, 'ISLAND_STOOL_ASSET_FILENAME'
    refute_includes @builder_source, 'def build_island_stools'
    refute_includes @dialog, 'id="islandStools"'
  end

  def test_auto_recommendations_expose_the_required_cooking_separator
    sink_select = @dialog[/<select id="autoSinkGap">.*?<\/select>/m].to_s
    refute_empty sink_select
    assert_match(/value="one_cabinet" selected/, sink_select)
    assert_includes sink_select, 'Adjacent (compact)'

    oven_select = @dialog[/<select id="autoOvenGap">.*?<\/select>/m].to_s
    refute_empty oven_select
    assert_equal ['one_cabinet'], select_values(@dialog, 'autoOvenGap')
    assert_match(/value="one_cabinet" selected/, oven_select)
    assert_includes oven_select, 'At least one cabinet (required)'
    refute_includes oven_select, 'value="adjacent"'

    tall_policy = @dialog[/<select id="autoTallCabinetPolicy">.*?<\/select>/m].to_s
    refute_empty tall_policy
    assert_match(/value="omit" selected/, tall_policy)
    assert_equal %w[omit include], select_values(@dialog, 'autoTallCabinetPolicy')

    tall_type = @dialog[/<select id="autoTallCabinetType">.*?<\/select>/m].to_s
    refute_empty tall_type
    assert_equal %w[oven_micro], select_values(@dialog, 'autoTallCabinetType')
    assert_match(/value="oven_micro" selected/, tall_type)
    assert_includes tall_type, 'Tall oven + microwave'
    # True remains the default, while an explicit false restored from a saved
    # recipe/configuration must survive the next planner/build round trip.
    assert_includes @app, 'feng_shui: _autoFengShui !== false'
    assert_includes @app, 'feng_shui: legacyBooleanValue(preferences.feng_shui, true)'
  end

  # Settings describes work-zone relationships in user terms while the two
  # historical leg fields remain hidden persistence bridges.
  def test_l_work_zone_arrangement_defaults_to_auto_and_reaches_the_planner
    arrangement = @dialog[/<select id="autoWorkZoneArrangement">.*?<\/select>/m].to_s
    refute_empty arrangement
    assert_match(/value="auto" selected/, arrangement)
    %w[cold_wet cold_hot wet_hot custom].each do |value|
      assert_includes arrangement, "value=\"#{value}\""
    end
    assert_includes arrangement, 'Refrigerator + sink · cooking opposite'
    assert_includes arrangement, 'Refrigerator + cooking · sink opposite'
    assert_includes arrangement, 'Sink + cooking · refrigerator opposite'

    %w[autoSinkLeg autoCookingLeg].each do |id|
      assert_match(/class="native-settings-compat" hidden aria-hidden="true">[^<]*[^\n]*\n\s*<select id="#{id}"/m,
                   @dialog)
    end
    assert_includes @app, 'function autoWorkZoneLegs(value, savedSinkLeg, savedCookingLeg)'
    assert_includes @app, 'sink_leg: workZoneLegs.sink_leg'
    assert_includes @app, 'cooking_leg: workZoneLegs.cooking_leg'
    assert_includes @app, 'sink_leg: recipe.sink_leg'

    # Auto is a standing instruction, so the planner's chosen leg must never be
    # written back over the relationship control.
    sync = @app[/function syncAutoPlanningPreferences.*?\n  \}/m].to_s
    refute_empty sync
    refute_includes sync, 'autoWorkZoneArrangement'
  end

  def test_native_settings_has_no_configurator_catalog_rail
    %w[dmRail dmRailResizer dmRailToggle autoCatalogList].each do |id|
      refute_includes @dialog, "id=\"#{id}\""
    end
    refute_includes @dialog, 'aria-label="Catalog cabinets and accessories"'

    # Removing the Configurator rail must not remove the original product grid.
    %w[workflowCatalog categories grid].each do |id|
      assert_includes @dialog, "id=\"#{id}\""
    end
  end

  def test_javascript_dom_lookups_document_the_retired_and_dynamic_exceptions
    html_ids = @dialog.scan(/\bid=["']([^"']+)["']/).flatten.uniq
    js_ids = @app.scan(/getElementById\(\s*["']([^"']+)["']\s*\)/).flatten.uniq
    missing = js_ids - html_ids

    # These are deliberately retained compatibility lookups for the archived
    # Configurator/preview controls or for inspector fields moved into Custom.
    # Keep this list explicit: a new unmounted id must fail this contract test
    # instead of being hidden by the app-load harness's universal DOM stubs.
    retired = %w[
      autoAddModule autoCatalogCount autoCatalogFilter autoCatalogList
      autoDetailed3dEnabled autoDetailed3dLive autoDetailed3dStatus autoFinishMini
      autoFlipRoomSide autoModuleCount autoModuleList autoPlanSketch
      autoPreviewControls autoPreviewOpacity autoPreviewOpacityLabel
      autoRefreshDetailed3d autoViewportPreview dmDeleteBtn dmInspDepth
      dmInspHeight dmInspWidth dmRail dmRailResizer dmRailToggle dmSelectionInfo
    ]
    dynamic = %w[dmMenu]
    assert_equal (retired + dynamic).sort, missing.sort,
                 'an app.js DOM lookup is missing from dialog.html without an explicit compatibility reason'
    assert_includes @app, 'function dmCatalogReplacementActive()'
  end

  def test_native_replacement_handoff_uses_the_live_catalog_grid
    assert_includes @app, 'function dmCatalogReplacementActive()'
    assert_includes @app, 'dmApplyCatalogReplacement(dmReplacementTargetIds(), c,'
    assert_includes @app, 'setWorkflow("catalog");'
    assert_includes @app, 'returnWorkflow === "auto"'
    assert_includes @app, 'case "embedded_viewer": return !AUTO_NATIVE_SETTINGS_ONLY;'
    assert_includes @app, 'if (AUTO_NATIVE_SETTINGS_ONLY) return null;'
    action = @context_menu_contract['menu_actions'].detect do |item|
      item['command'] == 'kitchen.open_catalog'
    end
    refute_nil action
    assert_equal 'embedded_viewer', action['visible_when']
  end

  def test_run_extension_prompt_has_a_clear_space_check_hierarchy
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))
    assert_includes @dialog, 'id="dmExtendTitle"'
    assert_includes @dialog, 'id="dmExtendShortfall"'
    assert_includes @dialog, 'id="dmExtendExtension"'
    assert_includes @dialog, 'id="dmExtendNote"'
    assert_includes @app, 'title: refrigeratorContext ? "More room needed" : "Not enough room"'
    assert_includes @app, 'yesLabel: "Extend by " + extensionLabel'
    assert_match(/\.dm-extend-prompt\s*\{[^}]*inset:\s*0/m, style)
    assert_match(/\.dm-extend-facts\s*\{[^}]*grid-template-columns/m, style)
    assert_match(/\.dm-extend-card\s*\{[^}]*border-radius:\s*var\(--r-xl\)/m, style)
  end

  def test_active_dialog_has_old_cef_fallbacks_and_safe_finish_controls
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))

    assert_includes @app, 'function scrollDialogTop(scroller)'
    assert_equal 4, @app.scan('scrollDialogTop(scroller);').length
    assert_includes @app, 'typeof finishPick.click === "function"'
    assert_includes @app,
                    'finishSwatch.addEventListener("click", function () {'
    refute_includes @app, 'Â', 'catalog product copy still contains mojibake'

    inset_rules = {
      'finishswatchwrap' => /\.finishswatchwrap input\[type=color\]\s*\{[^}]*\}/m,
      'dim-layer' => /\.dim-layer\s*\{[^}]*\}/m,
      'dim-svg' => /\.dim-svg\s*\{[^}]*\}/m,
      'dm-extend-prompt' => /\.dm-extend-prompt\s*\{[^}]*\}/m
    }
    inset_rules.each do |selector, pattern|
      rule = style[pattern]
      refute_nil rule, "missing #{selector} rule"
      %w[top right bottom left].each do |edge|
        assert_match(/#{edge}:\s*0/, rule,
                     "#{selector} has no pre-inset #{edge} fallback")
      end
    end

    assert_includes style, '@supports not (display: grid)'
    assert_includes style, '@supports not (gap: 1px)'
    %w[fs-row3 adv-grid row-editor-body save-name-row island-module
       island-module-width auto-config-grid dm-rail-item dm-extend-prompt
       dm-extend-facts auto-module grid freeform-shape-row].each do |selector|
      rule = style[/\.#{Regexp.escape(selector)}(?:\s+[^\{]+)?\s*\{[^}]*display:\s*grid[^}]*\}/m]
      refute_nil rule, "#{selector} lost its Grid rule"
    end
    assert_operator style.scan(/grid-gap:/).length, :>=, 8,
                    'old Grid implementations have no gap aliases'
  end

  def test_island_and_auto_module_rows_cannot_push_controls_outside_the_panel
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))

    assert_includes @app, 'className = "island-module-fields"'
    assert_includes style, 'grid-template-columns: repeat(auto-fit, minmax(96px, 1fr));'
    assert_includes style, 'grid-column: 2;'
    assert_includes style, 'grid-column: 1 / -1;'
    assert_includes style, '.adv-actions > * { min-width: 0; max-width: 100%; }'
    assert_includes style, '.island-module-fields > label { flex: 1 1 96px;'
    assert_includes style, '.auto-module > .auto-module-actions { flex: 1 0 100%;'

    refute_includes @dialog, 'id="islandLoad"',
                    'the island panel should not expose a duplicate Edit selected button'
    refute_includes @app, 'var islandLoad =',
                    'island loading should be reached from the 3D context menu'
    assert_includes @app, 'create.hidden = false;'
    assert_includes @app, 'update.hidden = !_editingIslandSelection;'
  end

  def test_sink_contract_and_drop_paths_preserve_custom_design_choices
    @context_menu_contract.fetch('sinks').each do |sink|
      refute_includes sink.fetch('clears'), 'rows',
                      "#{sink['id']} destroys custom rows when fitted"
      refute_includes sink.fetch('deactivate_clears'), 'rows',
                      "#{sink['id']} destroys custom rows when removed"
    end

    scene = read_utf8(FREEFORM_SCENE_PATH)
    assert_includes scene, 'function normalizeSinkModel(value)'
    assert_includes scene, 'referenceId(cardOpts.sink_model)'
    assert_includes scene, 'function cardOption(key, fallback)'
    refute_includes @app, 'Math.round(cardShelfCount)',
                    'direct-manipulation cards must not truncate shelf counts'
    assert_includes @app, 'cardShelfCount'
    assert_includes @app, 'cardOption("open", null)'
  end

  def test_retired_configurator_catalog_is_not_live_markup
    refute_includes @dialog, 'click an accessory to place'
    refute_includes @dialog, 'click an automatic corner to select it'
    refute_includes @dialog, 'aria-label="Catalog cabinets and accessories"'
    assert_includes @dialog, 'aria-label="Cabinet categories"'
    assert_includes @dialog, 'id="grid"'
  end

  # A cooktop, hood, or selectable built-in appliance attaches to a host from
  # that host's controls, so it must not also appear as a loose rail card.
  def test_configurator_rail_omits_cooktops_and_hoods
    unlisted = @app[/var DM_UNLISTED_ACCESSORY_FRONTS = \{.*?\n  \};/m]
    refute_nil unlisted, 'app.js no longer declares DM_UNLISTED_ACCESSORY_FRONTS'
    %w[cooktop_600 cooktop_400 gas_hob_600 gas_hob_780 integrated_hood_600
       built_in_combi_microwave_595].each do |front|
      assert_includes unlisted, front,
                      "#{front} must be unlisted in the configurator rail"
    end
    assert_includes @app, 'return !DM_UNLISTED_ACCESSORY_FRONTS[String(card.front || "")];'
  end

  def test_gas_hob_ui_exposes_exact_600_and_800_mm_installation_families
    products = @app[/var DM_STOVE_PRODUCTS = \{.*?\n  \};/m]
    refute_nil products
    assert_includes products, 'generic_gas_hob_600'
    assert_includes products, 'nominal: 600, required: 600, min_depth: 570'
    assert_includes products,
                    'cutout_width: 555, cutout_depth: 475, cutout_radius: 15'
    assert_includes products, 'generic_gas_hob_780'
    assert_includes products, 'nominal: 800, required: 800, min_depth: 570'
    assert_includes products,
                    'cutout_width: 700, cutout_depth: 400, cutout_radius: 20'
    assert_includes @app,
                    'formatDimensionsMm([product.cutout_width, product.cutout_depth])'
    assert_includes @app, 'formatRadiusMm(product.cutout_radius)'

    fit = @app[/function dmStoveFitsHostWidth\(product, width\).*?\n  \}/m]
    refute_nil fit
    assert_includes fit,
                    'Math.abs(Number(width) - Number(product.required)) <= 0.5'
    assert_includes fit, 'Number(width) >= Number(product.nominal)'

    resize = @app[/function dmApplyInspectorWidth\(\).*?\n  \}/m]
    refute_nil resize
    assert_includes resize, 'dmStoveFitsHostWidth(attachedStove, requestedWidth)'
    gas_600 = @context_menu_contract['cooktops'].detect do |item|
      item['model'] == 'generic_gas_hob_600'
    end
    gas_780 = @context_menu_contract['cooktops'].detect do |item|
      item['model'] == 'generic_gas_hob_780'
    end
    refute_nil gas_600
    refute_nil gas_780
    assert_equal 600, gas_600.dig('requirements', 'required_width_mm')
    assert_equal 800, gas_780.dig('requirements', 'required_width_mm')
    assert_equal 570, gas_600.dig('requirements', 'min_depth_mm')
    assert_equal 570, gas_780.dig('requirements', 'min_depth_mm')
    assert_includes @app, 'function dmStandaloneActionEligible(action, state)'
    assert_includes @app, 'requirements.required_width_mm'
    assert_includes @app, 'front === "gas_hob_600"'
    assert_includes @app, 'front === "gas_hob_780"'
  end

  def test_integrated_hood_ui_requires_and_preserves_an_exact_600_mm_host
    eligibility = @app[/function dmCanAddHood\(entry, modelId\).*?\n  \}/m]
    refute_nil eligibility
    assert_includes eligibility,
                    'Math.abs(Number(entry.width_mm) - product.nominal) <= 0.5'
    refute_includes eligibility, 'Number(entry.width_mm) >= product.nominal'

    resize = @app[/function dmApplyInspectorWidth\(\).*?\n  \}/m]
    refute_nil resize
    hood_guard = resize.index('if (entry.hood_model)')
    freeform_branch = resize.index('if (ffActive())')
    refute_nil hood_guard
    refute_nil freeform_branch
    assert_operator hood_guard, :<, freeform_branch,
                    'free-design must not resize an attached exact-width hood host'
    assert_includes resize, 'dmRenderInspector();'
  end

  # The freeform scene builds its own module entries, so its accessory table has
  # to agree with the configurator's or the same card drops as two different
  # things depending on which mode is open.
  def test_accessory_module_roles_match_across_configurator_and_freeform
    scene = read_utf8(FREEFORM_SCENE_PATH)
    configurator = @app[/var DM_ACCESSORY_MODULES = \{.*?\n  \};/m]
    freeform = scene[/var ACCESSORY_MODULES = \{.*?\n  \};/m]
    refute_nil configurator, 'app.js no longer declares DM_ACCESSORY_MODULES'
    refute_nil freeform, 'freeform_scene.js no longer declares ACCESSORY_MODULES'
    %w[filler plinth_panel open_shelf freestanding_fridge_836
       freestanding_fridge_top_freezer_700 freestanding_washing_machine_600 wall_mounted_hood_598].each do |front|
      assert_includes configurator, "#{front}:"
      assert_includes freeform, "#{front}:"
    end
    exact_fridge_role =
      'freestanding_fridge_836: { kind: "refrigeration", level: "tall" }'
    assert_includes configurator, exact_fridge_role
    assert_includes freeform, exact_fridge_role
    exact_hood_role =
      'wall_mounted_hood_598: { kind: "hood", level: "wall" }'
    assert_includes configurator, exact_hood_role
    assert_includes freeform, exact_hood_role
    exact_laundry_role =
      'freestanding_washing_machine_600: { kind: "laundry", level: "base" }'
    assert_includes configurator, exact_laundry_role
    assert_includes freeform, exact_laundry_role
  end

  def test_freeform_shape_fields_reveal_before_apply_and_use_mm_defaults
    %w[freeformShape freeformLegField freeformRightField freeformPeninsulaField].each do |id|
      assert_includes @dialog, "id=\"#{id}\""
    end
    visibility = @app[/function updateFreeformShapeFields\(shapeValue\) \{.*?\n  \}/m]
    refute_nil visibility, 'app.js no longer declares updateFreeformShapeFields'
    assert_includes visibility, 'legField.hidden = value === "straight"'
    assert_includes visibility, 'rightField.hidden = value !== "g"'
    assert_includes visibility, 'peninsulaField.hidden = value !== "g"'
    assert_includes @app, 'shapeControl.addEventListener("change", function () {'
    assert_includes @app, 'updateFreeformShapeFields(shapeControl.value);'

    assert_includes @app,
                    'leftRun && leftRun.clear_length_mm) || 2600)'
    assert_includes @app,
                    'rightRun && rightRun.clear_length_mm) || 2600)'
    assert_includes @app,
                    'peninsulaRun && peninsulaRun.clear_length_mm) || 1000)'
    scene = read_utf8(FREEFORM_SCENE_PATH)
    assert_includes scene, 'var leg = requestedLength("leg", 2600);'
    assert_includes scene, '!isFinite(length) || length <= 0 || length > MAX_RUN_LENGTH_MM',
                    'explicit invalid shape lengths must be refused, not replaced by defaults'
  end

  def test_native_settings_derives_shape_and_lengths_from_selected_lines
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))
    assert_includes @dialog, 'Line-based recommendation'
    assert_includes @dialog, 'Start by selecting room lines'
    assert_includes @dialog, 'Lengths are measured from your selected lines.'
    assert_includes @dialog, 'Up/Down flips the line direction.'
    assert_includes @dialog, 'class="native-line-source"'
    assert_includes @dialog, 'class="native-settings-compat" hidden aria-hidden="true"'
    assert_includes style, '.native-settings-compat { display: none !important; }'

    %w[autoShape autoRunLength autoLegB autoLegC autoPeninsulaLength].each do |id|
      assert_includes @dialog, "id=\"#{id}\"",
                      "legacy planner field ##{id} must remain as a hidden data bridge"
    end
    %w[autoKitchenStyle autoBaseStorageFront autoAisleProfile autoFridgeSide autoFridgeModel autoWorkZoneArrangement autoSinkSelection
       autoSinkGap autoTallCabinetPolicy autoTallCabinetType autoSinkLeg autoCookingLeg autoOvenGap autoHoodType
       autoDishwasherPolicy autoLayoutPriority autoCornerAccess].each do |id|
      assert_includes @dialog, "id=\"#{id}\""
    end

    assert_includes @app, 'setAutoControlValue("autoShape", shape)'
    assert_includes @app, 'result.autoRunLength = runs[0]'
    assert_includes @app, 'setAutoControlValue(controlId, selectedLineLength(controlRun))'
    assert_includes @main, 'planning_profile: h[\'planning_profile\']'
    assert_includes @main, 'peninsula_join_type'
    assert_includes @main, "elsif shape == 'u'"
    assert_includes @main, "elsif shape == 'galley'"
  end

  def test_native_recommendation_controls_use_one_settings_row_per_choice
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))
    planner = @dialog[
      /<div class="adv-grid native-planner-settings">(.*?)<\/div>\s*<div class="builder-action-summary auto-summary-card">/m,
      1
    ]
    refute_nil planner, 'native planner settings container is missing'

    visible_controls = %w[
      autoKitchenStyle autoBaseStorageFront autoAisleProfile autoFridgeSide autoFridgeModel
      autoWorkZoneArrangement autoSinkSelection autoSinkGap autoTallCabinetPolicy autoOvenGap
      autoHoodType autoDishwasherPolicy autoLayoutPriority autoCornerAccess
    ]
    labels = planner.scan(/<label\b[^>]*>.*?<\/label>/m)
    visible_controls.each do |id|
      label = labels.detect { |candidate| candidate.include?("id=\"#{id}\"") }
      refute_nil label, "missing row label for ##{id}"
      assert_match(
        /\A<label class="settings-row settings-select-row native-planner-setting">/,
        label,
        "##{id} must use the shared settings-row presentation"
      )
      assert_match(
        />\s*<span>.*?<\/span>\s*<select id="#{id}"/m,
        label,
        "##{id} needs a copy column beside its control"
      )
    end
    assert_equal visible_controls.length,
                 planner.scan('class="settings-row settings-select-row native-planner-setting"').length
    assert_match(
      /class="native-settings-compat"[^>]*hidden[^>]*>Tall cabinet type.*?id="autoTallCabinetType"/m,
      planner
    )

    container_rule = style[/\.native-planner-settings\s*\{[^}]*\}/m]
    refute_nil container_rule
    assert_match(/display:\s*flex/, container_rule)
    assert_match(/flex-wrap:\s*nowrap/, container_rule)
    assert_match(/flex-direction:\s*column/, container_rule)

    row_rule = style[
      /\.auto-settings-card \.native-planner-settings > \.native-planner-setting\s*\{[^}]*\}/m
    ]
    refute_nil row_rule
    assert_match(/flex-direction:\s*row/, row_rule)
    assert_match(/justify-content:\s*space-between/, row_rule)

    default_dialog_rules = style[
      /@media \(max-width: 760px\) \{(.*?)\n\}\n\n@media \(max-width: 520px\)/m,
      1
    ]
    refute_nil default_dialog_rules
    refute_includes default_dialog_rules, '.native-planner-setting',
                    'the normal 560px Settings dialog must keep horizontal rows'

    narrow_rules = style[
      /@media \(max-width: 520px\) \{(.*?)\n\}\n\n:root\[data-theme="dark"\]/m,
      1
    ]
    refute_nil narrow_rules
    assert_includes narrow_rules,
                    '.auto-settings-card .native-planner-settings > .native-planner-setting'
    assert_match(/flex-direction:\s*column/, narrow_rules)
    assert_match(/width:\s*100%/, narrow_rules)
    assert_match(/margin-top:\s*6px/, narrow_rules)

    gap_fallback = style[
      /@supports not \(gap: 1px\) \{(.*?)\n\}\n\n@media \(max-width: 760px\)/m,
      1
    ]
    refute_nil gap_fallback
    assert_includes gap_fallback,
                    '.auto-settings-card .native-planner-settings > .native-planner-setting'
    assert_match(/margin-bottom:\s*8px/, gap_fallback)
  end

  def test_native_style_lives_in_settings_and_persists_to_the_viewport_tool
    css = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))
    selector = @dialog[/<select id="autoKitchenStyle">.*?<\/select>/m].to_s
    refute_empty selector
    %w[scandi smooth shaker].each do |value|
      assert_includes selector, "value=\"#{value}\""
    end
    assert_includes @dialog, 'Style is no longer changed by the arrow keys.'
    assert_includes @app, 'var autoKitchenStyle = document.getElementById("autoKitchenStyle")'
    assert_includes @app, 'function syncAutoKitchenStyleOptions()'
    assert_includes @app, 'sketchup.cm_set_native_kitchen_style(PLAN_STYLE)'
    assert_includes @main, "add_action_callback('cm_set_native_kitchen_style')"
    assert_includes @main, 'LinePreview.remember_style(style)'
    assert_includes @line_preview, "PREFERRED_STYLE_KEY = 'native_kitchen_style'.freeze"
    assert_includes @line_preview, 'style_keys.index(preferred_style)'
    assert_includes css, '#app-column[data-workflow="auto"] .stylesel { display: none; }'
  end

  def test_model_detail_setting_persists_to_the_native_line_tool
    assert_includes @app, 'function persistNativeHideInterior(value)'
    assert_includes @app, 'sketchup.cm_set_native_hide_interior(hidden)'
    assert_includes @main, "add_action_callback('cm_set_native_hide_interior')"
    assert_includes @main, 'LinePreview.remember_hide_interior(value)'
    assert_includes @main, 'hide_interior: legacy_boolean(hide_interior, true)'
    assert_includes @app, 'hide_interior: hideInteriorOn(),'
    assert_includes @line_preview,
                    "PREFERRED_HIDE_INTERIOR_KEY = 'native_hide_interior'.freeze"
    assert_includes @line_preview, 'def preferred_hide_interior'
    assert_includes @line_preview, 'def remember_hide_interior'
    assert_includes @line_preview, 'current_hide_interior'
  end

  def test_base_storage_front_setting_persists_to_the_viewport_tool
    selector = @dialog[/<select id="autoBaseStorageFront">.*?<\/select>/m].to_s
    refute_empty selector
    assert_includes @dialog, 'Base storage fronts'
    assert_includes selector, '<option value="drawers" selected>Drawers</option>'
    assert_includes selector, '<option value="doors">Doors</option>'
    assert_includes selector,
                    '<option value="drawer_door">Doors with one top drawer</option>'
    assert_includes @app, 'function autoBaseStorageFrontValue(value)'
    assert_includes @app, '"kcs_auto_base_storage_front"'
    assert_includes @app,
                    'sketchup.cm_set_native_base_storage_front(front)'
    assert_includes @line_preview,
                    "PREFERRED_BASE_STORAGE_FRONT_KEY = 'native_base_storage_front'.freeze"
    assert_includes @line_preview, 'def preferred_base_storage_front'
    assert_includes @line_preview, 'def remember_base_storage_front'
  end

  def test_configurator_defaults_fridge_to_right_and_has_no_random_side
    assert_includes @dialog,
                    '<select id="autoFridgeSide"><option value="left">Left end</option><option value="right" selected>Right end</option></select>'
    refute_includes @dialog, 'Random end'
    assert_includes @app, 'fridge_side: autoFridgeSideValue(side ? side.value : "right")'
    assert_includes @app, 'function autoFridgeSideValue(value)'
    assert_includes @main, "side = LayoutContract::DEFAULT_FRIDGE_SIDE if side.empty? || side == 'random'"
  end

  def test_configurator_exposes_remembered_default_fridge_choices_and_converts_their_sizes
    selector = @dialog[/<select id="autoFridgeModel">.*?<\/select>/m].to_s
    assert_includes @dialog, 'Default refrigerator'
    assert_includes @dialog, 'used for new native-viewport kitchens'
    assert_includes selector, 'value="integrated_fridge_freezer_540"'
    assert_includes selector, 'value="integrated_fridge_freezer_1200"'
    assert_includes selector, 'value="freestanding_fridge_836"'
    assert_includes selector, 'value="top_freezer_700"'
    refute_includes selector, 'under_counter_fridge'
    assert_includes @app, 'function autoFridgeModelValue(value)'
    assert_includes @app, 'function storedAutoDefaultFridgeModel()'
    assert_includes @app, 'function rememberAutoDefaultFridgeModel(value)'
    assert_includes @app, 'kcs_auto_default_fridge_model'
    assert_includes @app, 'function updateAutoFridgeModelLabels()'
    assert_includes @app, 'formatDimensionsMm([700, 1845, 725])'
    assert_includes @app, 'option.textContent = names[id] + " · " + sizes[id]'
    assert_includes @app, 'fridge_model: autoFridgeModelValue'
    assert_includes @main, "fridge_model: incoming['fridge_model']"
    assert_includes @main, "'fridge_model' => fridge_model"
    assert_includes @app, 'top_freezer_700: formatDimensionsMm([700, 1845, 725])'
  end

  def test_selected_lines_feed_the_configurator_and_planner_after_explicit_load
    assert_includes @main, 'def self.push_selected_line_state(force = false)'
    assert_includes @main, 'CM.setSelectedLineData'
    assert_includes @main, "incoming['selected_line_data']"
    assert_includes @main, "'acquisition_mode' => 'picked_run_edges'"
    assert_includes @app, 'window.CM.setSelectedLineData = function (data)'
    assert_includes @app, 'selectedLinePayload.selected_line_data = autoSelectedLinePlanningData()'
    assert_includes @app, 'Selected lines ready · click Load selection or press Enter'
    assert_includes @app, 'function loadSelectedLinesIntoViewer(generateAfterLoad)'
    assert_includes @app, 'function generateSelectedLinesFromPreview()'
    assert_includes @app, 'action === "generate_selection"'
    assert_includes @dialog, 'id="loadSelectedLines"'
    assert_includes @dialog, 'id="viewSelectedLineGroup"'
    assert_includes @dialog,
                    'title="Load the highlighted SketchUp lines into the native kitchen planner"'
    refute_includes @dialog, 'id="autoLineRoomSideConfirmed"'
    refute_includes @dialog, 'id="autoLineRoomSideField"'
    refute_includes @dialog, 'Build from selected lines'
    auto_shape_select = @dialog[/<select id="autoShape">.*?<\/select>/m].to_s
    assert_match(/<option value="u">U shape<\/option>/, auto_shape_select)
    assert_match(/<option value="galley">Galley<\/option>/, auto_shape_select)
    assert_match(/<div class="native-settings-compat"[^>]*>.*?<select id="autoShape">/m,
                 @dialog)
    freeform_shape_select = @dialog[/<select id="freeformShape">.*?<\/select>/m].to_s
    assert_includes freeform_shape_select, '<option value="galley">Galley</option>'
    refute_includes @dialog, '<option value="u" disabled>'
    refute_includes @dialog, '<option value="galley" disabled>'
    refute_includes @app, 'confirm the room side before Generate'
    assert_includes @app, 'run.room_facing_normal_status = "user_confirmed"'
    assert_includes read_utf8(FREEFORM_SCENE_PATH),
                    'room_input: clone(source.room_input || {})'
    assert_includes @app, 'function autoRoomSideConfirmationRequired()'
    assert_includes @app,
                    '_autoState.freeformScene.room_input.mode = "picked_run_edges"'
    assert_includes @app, 'room_input: recipe.room_input'
    assert_includes @main, 'PlanningRequest.assert_buildable!'
    assert_includes @main, 'FreeformScene.assert_buildable!'
    assert_includes @main, "seed: incoming['seed']"
  end

  def test_selected_line_viewport_preview_is_fast_synchronized_and_non_manufacturing
    assert_includes @main, "Sketchup.require 'kitchen_crafter/line_preview'"
    assert_includes @main, "kcs_menu.add_item('Preview Selected Lines')"
    assert_includes @main, "UI::Toolbar.new('Kitchen Crafter')"
    assert_equal 1, @main.scan(/UI::Toolbar\.new\('Kitchen Crafter'\)/).length,
                 'the extension must register one shared toolbar'
    refute_includes @main, "UI::Command.new('Viewport Preview')"
    refute_includes @main, "UI::Command.new('Previous Layout Variant')"
    refute_includes @main, "UI::Command.new('Next Layout Variant')"
    refute_includes @main, "UI::Command.new('Flip Cabinet Side')"
    refute_includes @main, "UI::Command.new('Open Configurator')"
    assert_includes @main, '@toolbar.add_item(@open_command)'
    refute_includes @main, '@toolbar.add_item(@preview_command)'
    assert_includes @main, "vector_extension = Sketchup.platform == :platform_osx ? 'pdf' : 'svg'"
    assert_includes @main, "'toolbar_kitchen_crafter', 'toolbar_kitchen_crafter_24.png'"
    assert_includes @main, "'toolbar_kitchen_crafter', 'toolbar_kitchen_crafter_48.png'"
    refute_includes @main, 'toolbar_preview_selected_lines'
    refute_includes @main, "require_relative 'exporter'"
    assert_includes @main, "Sketchup.require 'kitchen_crafter/exporter'"
    assert File.file?(File.join(ROOT, 'kitchen_crafter', 'icons',
                                'toolbar_kitchen_crafter.pdf'))
    assert File.file?(File.join(ROOT, 'kitchen_crafter', 'icons',
                                'toolbar_kitchen_crafter_24.png'))
    assert File.file?(File.join(ROOT, 'kitchen_crafter', 'icons',
                                'toolbar_kitchen_crafter_48.png'))
    refute_includes @main, "UI::Toolbar.new('Kitchen Crafter Preview')"
    refute_includes @main, '@preview_toolbar'
    assert_includes @main, "@dialog.add_action_callback('cm_line_preview_update')"
    assert_includes @main, 'def self.preview_dialog_action(action)'
    assert_includes @main,
                    'LinePreview.selection_changed(model || Sketchup.active_model)'
    assert_includes @line_preview, 'model.select_tool(@tool)'
    assert_includes @line_preview, 'view.draw(GL_QUADS'
    assert_includes @line_preview, 'view.draw(GL_TRIANGLES'
    assert_includes @line_preview, 'def onKeyDown(key, _repeat, _flags, view)'
    assert_includes @line_preview, 'KEY_RETURN'
    assert_includes @line_preview, 'LinePreview.cycle_layout'
    assert_includes @line_preview, 'LinePreview.cycle_orientation'
    assert_includes @line_preview, 'def cycle_style(delta, model = @model)'
    assert_includes @line_preview, 'def update_from_configurator(payload, model = Sketchup.active_model)'
    assert_includes @line_preview, 'def flip_room_side(model = @model)'
    assert_includes @line_preview, 'def normalized_layers(value)'
    assert_includes @line_preview, 'add_sink_fixture'
    assert_includes @line_preview, 'add_cooktop_fixture'
    assert_includes @line_preview, 'add_appliance_fixture'
    assert_includes @line_preview, 'corner_closures'
    assert_includes @main, "topology['line_reference'] = 'wall_boundary'"
    assert_includes @main, 'def self.flipped_picked_interpretation(interpreted)'
    %w[autoPreviewControls autoViewportPreview autoDetailed3dEnabled autoDetailed3dLive
       autoRefreshDetailed3d autoFlipRoomSide autoViewportOptions
       autoPreviewBase autoPreviewWall autoPreviewWorktops
       autoPreviewFixtures autoPreviewOpacity autoDetailed3dStatus].each do |id|
      refute_includes @dialog, "id=\"#{id}\""
    end
    refute_includes @dialog, 'class="auto-preview-settings"'
    assert_includes @dialog, 'id="viewFlipRoomSide"'
    assert_includes @app, 'var _autoViewportPreviewEnabled = false;'
    assert_includes @app, 'var AUTO_NATIVE_SETTINGS_ONLY = true;'
    assert_includes @app, 'var _autoDetailed3dEnabled = false;'
    assert_includes @app, 'var _autoDetailed3dLive = false;'
    assert_includes @app, 'function setAutoDetailed3dEnabled(enabled, force)'
    assert_includes @app, 'if (AUTO_NATIVE_SETTINGS_ONLY) {'
    assert_includes @app, 'function scheduleNativeViewportPreview()'
    assert_includes @app, 'function scheduleAuto3dPreview(forceDetailed)'
    assert_includes @app, 'if (_workflow === "auto") return false;'
    assert_includes @app, 'window.CM.linePreviewToolbarAction = function (action)'
    assert_includes @app, 'action === "load_selection"'
    assert_includes @app, 'action === "previous_orientation"'
    assert_includes @app, 'action === "next_orientation"'
    assert_includes @line_preview, '←/→ layout · ↑/↓ line direction'
    refute_includes @line_preview, '↑/↓ style'
    assert_includes @line_preview, 'Kitchen Crafter preview — '
    refute_includes @line_preview, 'model.start_operation'
    refute_includes @line_preview, 'Builder.build'
    refute_includes @line_preview, 'add_instance'
  end

  def test_toolbar_launcher_vector_is_a_glyph_on_transparent_canvas
    stem = 'toolbar_kitchen_crafter'
    svg = read_utf8(File.join(ROOT, 'kitchen_crafter', 'icons', "#{stem}.svg"))
    refute_match(/<rect\b[^>]*x=["']0["'][^>]*y=["']0["'][^>]*width=["']256["']/,
                 svg, "#{stem} must not ship a full-bleed toolbar background")
    assert_includes svg, 'role="img"'
    assert_includes svg, 'aria-labelledby="title desc"'
  end

  def test_configurator_can_save_and_load_with_destructive_action_guards
    %w[autoSaveConfig autoLoadConfig autoRegenerate autoUseRecommendation autoUseRecommendationBanner].each do |id|
      assert_includes @dialog, "id=\"#{id}\""
    end
    assert_includes @app, 'AUTO_CONFIG_SCHEMA = "kcs.configurator_config"'
    assert_includes @app, 'function confirmAutoDiscard(action)'
    assert_includes @app, 'sketchup.cm_save_config(JSON.stringify(autoConfigPayload()))'
    assert_includes @app, 'sketchup.cm_load_config()'
    assert_includes @app, 'window.CM.loadConfiguratorConfig = function (payload)'
    assert_includes @app, 'LEGACY_AUTO_CONFIG_AUTOSAVE_KEY = "kcs_configurator_autosave_v1"'
    assert_includes @app, 'function discardLegacyAutoConfigAutosave()'
    assert_includes @app, 'discardLegacyAutoConfigAutosave();'
    refute_includes @app, 'function maybeRestoreAutoConfigAutosave()'
    refute_includes @app, 'scheduleAutoConfigAutosave'
    refute_includes @app, 'window.addEventListener("beforeunload"'
    assert_includes @app, 'var migrateLegacyCorner = !isFreeform && autoHasLegacySquareCorner(loadedRecipe);'
    assert_includes @app, 'function ffGenerateRecommendationsForSelection()'
    assert_includes @app, 'function ffGenerateRecommendationsForGuides(selectedGuides)'
    assert_includes @app, 'function ffSelectedGuides(scene)'
    assert_includes @app, 'function ffAddHood(id, modelId)'
    assert_includes @app, 'function ffRemoveHood(id)'
    assert_match(/if \(ffActive\(\)\)\s*\{\s*ffAddHood\(id, modelId\);/m, @app)
    assert_includes @app, 'Generate all from recommendation'
    assert_includes @app, 'var DM_MULTI_RED'
    assert_includes @app, 'if (ev.shiftKey) { dmToggleSelect(id);'
    assert_match(/var guide = ffGuideById\(ffScene\(\), id\);/, @app)
    assert_match(/if \(guide\) \{\s*if \(ev\.shiftKey\) dmToggleSelect\(id\);\s*else dmSelectOnly\(id\);/m,
                 @app)
    assert_match(/else if \(dmModuleMap\(ffScene\(\)\)\[id\]\) \{\s*if \(!dmIsSelected\(id\)\) dmSelectOnly\(id\);\s*dmShowMenu\(ev\.clientX, ev\.clientY, id, canvas\);/m,
                 @app)
    assert_includes @main, "add_action_callback('cm_save_config')"
    assert_includes @main, "add_action_callback('cm_load_config')"
    assert_includes @main, 'def self.validate_config_file!(payload)'
    assert_includes @app, 'window.CM.autoBuildProgress = function (token, message)'
    assert_includes @app, 'window.CM.autoBuildFinished = function (token)'
    assert_includes @main, 'def self.notify_auto_build_progress'
    assert_includes @main, 'def self.notify_auto_build_finished'
    %w[cm_update_auto_layout cm_build_freeform_scene cm_update_freeform_scene
       cm_build_auto_layout].each do |callback_name|
      callback = @main[
        /add_action_callback\('#{callback_name}'\).*?(?=\n      @dialog\.add_action_callback|\n      #)/m
      ].to_s
      assert_includes callback, 'notify_auto_build_finished',
                      "#{callback_name} can leave Configurator Generate/Update locked"
    end
  end

  # Legacy images (rendered before per-style art existed) are Scandi renders, so
  # they may only be offered for the style a fresh install opens in.
  def test_legacy_images_are_only_offered_for_the_panels_default_style
    default_style = @main[/STYLES = \[\s*\{ key: '([a-z]+)'/m, 1]
    assert_equal 'scandi', default_style, 'STYLES.first drives both the panel default and the thumbs'
    assert_equal "\"#{default_style}\"", @app[/var STYLE = ("\w+");/, 1]

    assert_includes @main, 'def self.default_thumb_style'
    assert_includes @main, 'STYLES.first[:key].to_s'
    assert_includes @main,
                    'elsif style == default_thumb_style &&'
    assert_includes @main, 'usable_thumbnail_file?(legacy_builtin_thumbnail_path(key))'
    # The old single-style constant is gone; nothing may reintroduce a global one.
    refute_includes @thumbnailer, 'def self.catalog_style_key'
  end

  # The style dropdown sits in the header and is shared by every workflow, so it
  # gets exactly ONE change handler — the one that re-previews whatever the pane
  # is currently showing. Adding it to the builder's bulk-bind list gave it a
  # second, later listener that unconditionally ran scheduleCustomPreview; since
  # both routes share one debounce timer, the builder request cancelled the
  # island/catalog one and the pane silently swapped to a plain base cabinet.
  def test_style_dropdown_repreviews_the_active_workflow_not_the_builder
    bulk_binds = @app.scan(/^\s*\[[^\]]*\]\.forEach\(function \(id\) \{.*?\n  \}\);/m)
    offenders = bulk_binds.select do |block|
      block.include?('"stylePick"') && block.include?('scheduleCustomPreview')
    end
    assert_empty offenders,
                 'stylePick must not be bulk-bound to scheduleCustomPreview; it would ' \
                 "clobber the Island/Catalog preview:\n#{offenders.join("\n")}"

    handler = @app[/stylePick\.addEventListener\("change".*?\n    \}\);/m].to_s
    refute_empty handler, 'could not locate the stylePick change handler'
    assert_includes handler, 'if (_workflow === "custom")'
    assert_includes handler, 'scheduleCustomPreview();'
    refute_includes handler, 'scheduleIslandPreview'
    refute_includes handler, 'scheduleAuto3dPreview'

    # The Configurator route and the single-spec route share one debounce timer,
    # so they are mutually exclusive rather than both firing.
    assert_includes @app, 'localStorage.setItem("kcs_plan_style", PLAN_STYLE)'
    assert_includes @app, 'localStorage.setItem("kcs_catalog_style", CATALOG_STYLE)'
    assert_includes @app[/function scheduleAuto3dPreview\(forceDetailed\) \{.*?\n  \}/m].to_s,
                    'return true;'

    # Only one listener may be registered on the element at all.
    assert_equal 1, @app.scan(/stylePick\.addEventListener\(/).length
  end

  def test_auto_corner_rows_are_structural_and_stale_builds_use_the_repair_path
    assert_includes @app, 'function autoStructuralCorner(module)'
    assert_includes @app, 'module.kind === "corner" ||'
    assert_includes @app,
                    '(module.kind === "blind_corner" && !dmBaseBlindDrawerDoorProfile(module))'
    assert_includes @app, 'autoStructuralCorner(module) && kind !== module.kind'
    assert_includes @app, 'The corner cabinet is structural and cannot be removed.'
    assert_includes @app, 'The corner cabinet is structural and cannot be moved.'
    assert_includes @app, 'var structuralCorner = autoStructuralCorner(module);'
    assert_includes @app, 'Managed corner cabinet · kept connected to both legs'
    assert_includes @main, 'LayoutMigration.migrate_faulty_l_corner(incoming)'
    assert_includes @main, 'LayoutPlanner.repair_structural_corners!(migrated)'
    assert_includes @app, 'function autoHasLegacySquareCorner(recipe)'
    assert_includes @app, '_skipAutoPlanOnce = !migrateLegacyCorner;'
    assert_includes @layout_builder,
                    'migrated = LayoutMigration.migrate_faulty_l_corner(stored)'
  end

  def test_auto_round_trip_restores_and_overlays_the_saved_builder_options
    assert_includes @app, 'savedBuilderOptions = buildSettings.builder_options'
    assert_includes @app, 'restoreIslandSharedSettings(shared, false, "auto");'
    %w[finish_panel_thickness upstand_height upstand_thickness sink_model].each do |key|
      assert_includes @app, "s.#{key}",
                      "Configurator option restore omits #{key}"
    end
    assert_includes @main, 'def self.auto_recipe_with_live_options'
    assert_includes @main, "settings['builder_options'] = live['builder_options']"
    assert_includes @mesh_preview, 'Main.auto_recipe_with_live_options(h, style, opts)'
    assert_includes @app,
                    'entry.fixture_model = { id: modelId, version: 1, source: "module_override" };'
  end

  def test_custom_set_handoff_updates_recipe_construction_and_locks_layout_worktop
    assert_includes @app, 'function autoApplyLiveBuildSettings(recipe)'
    assert_includes @app, 'settings.builder_options = autoConfigClone(options);'
    assert_includes @app, '["carcass_thickness_mm", options.panel_thickness]'
    assert_includes @app, '["front_thickness_mm", options.front_thickness]'
    assert_includes @app, '["worktop_thickness_mm", options.countertop_thickness]'
    assert_includes @app, 'worktopSurface.thickness_mm = dims.worktop_thickness_mm;'
    assert_includes @app, 'autoApplyLiveBuildSettings(recipe);'
    assert_match(/var worktop = document\.getElementById\("optCountertop"\).*?worktop\.disabled = on/m,
                 @app)
  end

  # The 200 mm bay is a single drawer — the card title, the built geometry and
  # the drawer slider all read this one value.
  def test_narrow_base_preset_is_a_single_drawer
    preset = @main[/\{ key: 'base_200_1drawer'.*?\}/m].to_s
    refute_empty preset, 'could not locate the base_200_1drawer preset'
    assert_includes preset, 'front: :drawers'
    assert_match(/drawers:\s*1\b/, preset, 'a 200 mm bay builds one full-height drawer')
    # The old door-shaped key is gone, and no stale image may be left behind.
    refute_includes @main, "key: 'base_200_door'"
    refute_path_exists File.join(THUMBS_DIR, 'base_200_door.png')
  end

  # The package deliberately ships Scandi, the panel default, and lets each
  # user render Smooth and Shaker locally. Locally generated art lives outside
  # the source tree, so it cannot be packaged by accident — but a stray image
  # for another style copied into the shipped thumbs folder WOULD be, roughly
  # tripling the download. Fail the release build rather than quietly shipping it.
  def test_package_ships_scandi_card_images_only
    styled = Dir.glob(File.join(THUMBS_DIR, '*__*.png')).map { |p| File.basename(p) }
    refute_empty styled, 'the package should ship the Scandi card art'
    assert styled.all? { |name| name.end_with?('__scandi.png') },
           "only Scandi images may ship:\n#{styled.reject { |name| name.end_with?('__scandi.png') }.join("\n")}"

    # And the generated folder must stay outside the packaged tree.
    assert_includes @main, "GENERATED_THUMBS_DIR = File.join(USER_DATA_DIR, 'thumbs_generated')"
    refute_includes @main, "File.join(THUMBS_DIR, 'thumbs_generated')"
  end

  # Every built-in preset key must have a matching image filename, or the card
  # silently drops to an SVG silhouette.
  def test_every_shipped_image_matches_a_preset_key
    keys = @main.scan(/\{ key: '([a-z0-9_]+)',\s*category:/).flatten
    refute_empty keys, 'catalog presets not parsed'
    # The glazed wall family is generated by a product/map loop, so its keys are
    # interpolated and invisible to the literal scan above. Expand them from the
    # width and height lists they are built from, or every shipped glass image
    # reads as an orphan. A change to that generator drops this match and the
    # glass images fail here — which is the intended alarm, not a false one.
    glass = @main.match(
      /\*\[([\d,\s]+)\]\.product\(\[([\d,\s]+)\]\)\.map\b.*?key: "wall_glass_/m
    )
    refute_nil glass, 'glazed wall preset generator not parsed'
    keys += glass[1].scan(/\d+/).product(glass[2].scan(/\d+/))
                    .map { |width, height| "wall_glass_#{width}_#{height}" }
    # The full-height pull-out pantry family is generated by the same kind of
    # product/map loop. Keep shipped Scandi art for that family tied to the
    # actual catalog rather than treating its interpolated keys as orphans.
    pullout = @main.match(
      /Tall cabinets: complete front-attached pull-out larder.*?\*\[([\d,\s]+)\]\.product\(\[([\d,\s]+)\]\)\.map\b.*?key: "tall_#\{width\}_pantry_pullout_#\{height\}"/m
    )
    refute_nil pullout, 'tall pantry pull-out preset generator not parsed'
    keys += pullout[1].scan(/\d+/).product(pullout[2].scan(/\d+/))
                     .map { |width, height| "tall_#{width}_pantry_pullout_#{height}" }
    shipped = Dir.glob(File.join(THUMBS_DIR, '*.png')).map { |p| File.basename(p, '.png') }
    orphans = shipped.reject { |name| keys.include?(name.sub(/__[a-z]+\z/, '')) }
    assert_empty orphans, "images with no matching preset key: #{orphans.join(', ')}"
  end

  def test_release_version_build_and_browser_cache_keys_stay_aligned
    version = @loader[/\bVERSION\s*=\s*'([^']+)'/, 1]
    build = @loader[/\bBUILD\s*=\s*(\d+)/, 1]

    refute_nil version
    refute_nil build
    assert_match(/extension\.version\s*=\s*VERSION/, @loader)
    # The product name is whatever the loader registers, so a rebrand is one
    # edit rather than a hunt through hardcoded strings.
    name = @loader[/SketchupExtension\.new\(\s*'([^']+)'/m, 1]
    refute_nil name, 'extension display name not found in loader'
    assert_includes @dialog, "#{name} v#{version} (build #{build})"
    assert_includes @app, "#{name} v#{version} (build #{build})"
    assert_equal ["#{version}-b#{build}"], @dialog.scan(/[?&]v=([^\"']+)/).flatten.uniq
    assert_equal ["#{version}-b#{build}"], @export_dialog.scan(/[?&]v=([^\"']+)/).flatten.uniq
  end

  def test_every_interactive_placement_returns_focus_to_the_model_last
    focus_helper = @main[
      /def self\.focus_model_window\b.*?^    end$/m
    ].to_s
    refute_empty focus_helper
    assert_includes focus_helper, 'return false unless Sketchup.respond_to?(:focus)'
    assert_includes focus_helper, 'Sketchup.focus'
    assert_includes focus_helper, 'model focus failed'

    %w[place_spec build_island build_auto_layout build_freeform_scene].each do |name|
      body = @main[/def self\.#{name}\b.*?^    end$/m]
      assert_includes body, 'CabinetPlacementTool.start('
      refute_includes body, 'model.place_component'
    end
    tool = File.read(File.expand_path('../kitchen_crafter/cabinet_placement_tool.rb', __dir__))
    assert_match(/model\.select_tool\(tool\)\s+Main\.focus_model_window/, tool)

    auto_start = @main.index('def self.build_auto_layout')
    auto_end = @main.index('# --- Edit a placed cabinet', auto_start)
    auto_body = @main[auto_start...auto_end]
    assert_includes auto_body, "line_anchored = recipe['exact_recipe'] == true"
    # Line-anchored kitchens sit on the picked lines' elevation, not model Z=0.
    assert_includes auto_body,
                    "picked_floor_transformation(recipe['selected_line_data'], recipe)"
    refute_includes auto_body, 'model.entities.add_instance(defn, Geom::Transformation.new)'
    assert_includes auto_body, 'LinePreview.stop(model, true)'
  end

  def test_opening_an_already_visible_dialog_preserves_its_draft
    body = @main[
      /def self\.show_dialog\b.*?@dialog = UI::HtmlDialog\.new/m
    ].to_s

    refute_empty body
    visible_at = body.index('@dialog.visible?')
    front_at = body.index('@dialog.bring_to_front')
    return_at = body.index('return @dialog')
    close_at = body.index('@dialog.close')
    refute_nil visible_at
    refute_nil front_at
    refute_nil return_at
    refute_nil close_at
    assert_operator visible_at, :<, front_at
    assert_operator front_at, :<, return_at
    assert_operator return_at, :<, close_at
  end

  def test_set_pencil_returns_focus_only_after_tool_and_completion_state_exist
    body=@main[/def self\.draw_kitchen_set\b.*?^    end$/m].to_s
    refute_empty body
    activated=body.index('SetDrawTool.start(model, draft, settings, commit, finished)')
    focused=body.index('focus_model_window',activated)
    refute_nil activated
    refute_nil focused
    assert_operator body.index('finished = lambda'),:<,activated
    assert_operator activated,:<,body.index('Sketchup.status_text',activated)
    assert_operator body.index('Sketchup.status_text',activated),:<,focused
    assert_includes body,'notify_set_draw_finished(nil, token, error.message)'
  end

  def test_dialog_uses_the_sticky_utility_window_style
    style_method = @main[
      /def self\.dialog_window_style\b.*?^    end$/m
    ].to_s
    refute_empty style_method
    assert_includes style_method, 'defined?(UI::HtmlDialog::STYLE_UTILITY)'
    assert_includes style_method, 'UI::HtmlDialog::STYLE_UTILITY'
    assert_includes style_method, 'UI::HtmlDialog::STYLE_DIALOG'

    dialog_call = @main[
      /def self\.show_dialog\b.*?style:\s*dialog_window_style/m
    ].to_s
    assert_includes dialog_call, 'style: dialog_window_style'
  end

  def test_user_data_bootstrap_loads_the_logger_before_profile_resolution
    builder_load = @main.index("Sketchup.require 'kitchen_crafter/builder'")
    data_load = @main.index("Sketchup.require 'kitchen_crafter/user_data'")
    resolution = @main.index('USER_DATA_DIR = UserData.directory.freeze')
    assert builder_load && data_load && resolution
    assert_operator builder_load, :<, data_load
    assert_operator data_load, :<, resolution
    refute_includes @main, 'FileUtils.mv(legacy, path)'
  end

  def test_dialog_selection_observer_is_bound_to_the_active_model_lifecycle
    assert_includes @main, 'class DialogAppWatcher < Sketchup::AppObserver'
    assert_includes @main, 'def onActivateModel(model)'
    assert_includes @main, 'rebind_dialog_selection(model)'

    body = @main[/def self\.show_dialog\b.*?^    end$/m].to_s
    refute_empty body
    assert_includes body, 'rebind_dialog_selection(Sketchup.active_model, false)'
    assert_includes body, 'detach_dialog_observers'
  end

  def test_uploaded_textures_use_file_identity_and_are_transactional
    body = @main[
      /def self\.upload_material\b.*?^    end$/m
    ].to_s

    refute_empty body
    assert_includes @main, 'def self.same_texture_file?'
    assert_includes @main, 'File.identical?(left, right)'
    refute_includes body, 'File.basename(t.filename).casecmp(file)'
    assert_includes body, 'next false unless plugin_finish_material?(m)'
    assert_includes body, 'allocate_plugin_finish_material(model, name, '
    assert_includes body, "mark_plugin_finish_material(mat, 'upload')"
    assert_includes body, "model.start_operation('Upload Cabinet Material', true)"
    assert_includes body, 'model.commit_operation'
    assert_includes body, "model.abort_operation rescue KitchenCrafter.swallow('main.rb:5854')"
    assert_includes @main, 'def self.trusted_texture_source_path(path)'
    assert_includes @main, 'def self.copy_texture_to_user_data(path)'
    assert_includes body, 'source = local_texture_source(selected_path)'
    assert_includes @main, 'return nil if !src.empty? && !trusted_src'
    refute_includes body, 'File.exist?(path)'
  end

  def test_deferred_auto_build_rescue_is_ruby_2_2_parseable
    callback = @main[/@dialog\.add_action_callback\('cm_build_auto_layout'.*?^      end$/m].to_s
    refute_empty callback, 'could not locate the automatic build callback'
    lambda_body = callback[/perform_build = lambda do(.*?)^        end\n        begin/m, 1].to_s
    assert_match(/\A\s*begin/m, lambda_body)
    assert_match(/rescue StandardError => e.*?\n\s+end\s*\z/m, lambda_body)
  end

  def test_selection_finish_ui_ignores_native_materials_until_the_panel_changes_finish
    assert_includes @main, 'def self.dialog_finish_settings'
    assert_includes @main, 'plugin_finish_material?(material)'
    assert_includes @main, "result['finish_ui_managed'] = managed"
    assert_includes @main, 'DEFAULT_DIALOG_FINISH_COLOR'
    assert_includes @main, 'def self.capture_native_texture_overrides'
    assert_includes @main, 'def self.restore_native_texture_overrides'

    assert_includes @app, 'var finishModifiedInPlugin = false;'
    assert_includes @app,
                    'preserve_native_finish: editingPlacedProduct() && !finishModifiedInPlugin'
    assert_includes @app,
                    'if (legacyBooleanValue(s.finish_ui_managed, true) === false) finish = defaultPluginFinish();'
    assert_includes @app, 'markFinishModifiedInPlugin();'
  end

  def test_appliance_card_dimensions_match_the_appliance_builder_contract
    assert_includes @app,
                    'var OVEN_CAV_MM = 599, MICRO_CAV_MM = 398, APPL_DRW_MM = 600;'
    assert_includes @app, 'var ovenH2  = uget(595);'
    assert_includes @app, 'var microH  = uget(394);'
    assert_includes @app,
                    '"Oven " + formatLengthMm(595) + " + Micro " + formatLengthMm(394)'
    refute_match(/MICRO_CAV_MM\s*=\s*401/, @app)
    refute_includes @app, 'var microH  = uget(455);'
    assert_includes @app, 'widthMm - 2 * panelMm < 557'
    assert_includes @app,
                    '" clear width; the oven body needs " + formatLengthMm(557) + ".";'
    assert_includes @app, 'var CUSTOM_APPL_ROW_MIN_MM = 180;'
    assert_includes @app, 'currentFrontThicknessMm()'
    assert_includes @app, 'dmm - currentFrontThicknessMm()'
    assert_includes @app, 'depthMm - savedFrontMm'
    refute_includes @app, 'return (type !== "Accessories") ? carc + uget(19) : carc;'
    assert_includes @app, 'return row.type === "oven" && umm(row.h) < CUSTOM_APPL_ROW_MIN_MM;'
  end

  def test_dialog_and_export_dialog_ids_are_unique
    assert_unique_ids(@dialog, 'main dialog')
    assert_unique_ids(@export_dialog, 'export dialog')
  end

  def test_export_settings_normalize_legacy_checkbox_values
    assert_includes @export_app, 'function legacyBooleanValue(value,fallback)'
    assert_includes @export_app,
                    'el.checked=legacyBooleanValue(value,false)'
    assert_includes @exporter, 'EXPORT_BOOLEAN_KEYS = %w['
    assert_includes @exporter, 'normalize_export_boolean_options(defaults.merge(payload), defaults)'
  end

  def test_front_style_list_contains_only_supported_styles
    styles_body = @main[/STYLES\s*=\s*\[(.*?)\]\.freeze/m, 1].to_s
    style_keys = styles_body.scan(/key:\s*'([^']+)'/).flatten

    assert_equal %w[scandi smooth shaker], style_keys
    assert_includes @main, "front: :glass_door"
    assert_includes @main, "front: :display"
    assert_includes @main, "base_blind_1270"
    assert_includes @app, 'Blind corner (door + hidden return)'
    refute_includes @app, 'ME188_PRODUCT_MODEL'
    refute_includes @app, 'ME188_DEFAULTS ='
    refute_match /category:\s*'Base'[^\n]*front:\s*:glass_door/, @main
    assert_match /category:\s*'Wall'.{0,160}?front:\s*:glass_door/m, @main
    # Corner category retired — the only corner cabinet is the Base blind corner.
    refute_match /category:\s*'Corner'/, @main
  end

  def test_every_construction_field_has_payload_draft_and_load_round_trip
    extended_keys = extended_option_keys
    CONSTRUCTION_FIELDS.each do |key, (id, kind)|
      assert_includes html_ids(@dialog), id, "missing ##{id}"
      writer = case kind
               when :number then /\b#{key}:\s*(?:readNumber|readProjectLength)\("#{id}"/
               when :boolean then /\b#{key}:\s*readChecked\("#{id}"/
               else /\b#{key}:\s*elVal\("#{id}"/
               end
      assert_match writer, @app, "#{key} is not written from ##{id}"
      assert_match /\b#{key}:\s*"#{id}"/, @app, "#{key} is absent from builder-draft restore"
      if kind == :boolean
        assert_match /\["#{id}",\s*s\.#{key},\s*(?:true|false)\]/, @app,
                     "#{key} is absent from edit-mode checkbox restore"
        assert_match /\b#{key}:\s*h\.key\?\('#{key}'\)/, @main,
                     "#{key} is absent from Ruby payload parsing"
      else
        assert_match /\["#{id}",\s*s\.#{key}\]/, @app,
                     "#{key} is absent from edit-mode value restore"
        assert_match /\b#{key}:\s*h\['#{key}'\]/, @main,
                     "#{key} is absent from Ruby payload parsing"
      end
      assert_includes extended_keys, key.to_s, "#{key} is not persisted by EXTENDED_OPTION_KEYS"
    end
  end

  def test_construction_select_values_match_builder_validation
    assert_equal %w[draft standard ultra], select_values(@dialog, 'detailQuality')
    assert_equal %w[square bullnose half_bullnose bevel ogee], select_values(@dialog, 'countertopProfile')
  end

  def test_handle_style_and_spacing_values_match_builder_validation
    ui_styles = select_values(@dialog, 'handleStyle')
    ui_sizes = select_values(@dialog, 'handleSize').map(&:to_i)

    assert_equal KitchenCrafter::Builder::HANDLE_STYLES.sort, ui_styles.sort
    assert_equal ui_styles.uniq, ui_styles
    assert_equal KitchenCrafter::Builder::HANDLE_SIZES, ui_sizes
  end

  def test_handle_numeric_bounds_match_builder_authority
    assert_input_bounds('handleLength', 30, 1_400)
    assert_input_bounds('handleDiameter', 3, 40)
    assert_input_bounds('handleProjection', 8, 90)
    assert_input_bounds('handleInset', 10, 250)
  end

  def test_handle_style_size_and_tone_round_trip_paths_exist
    %w[handleStyle handleSize handleTone handleColor].each do |id|
      assert_includes html_ids(@dialog), id
    end
    assert_match /handle_style:\s*handleStyle\s*\?\s*handleStyle\.value/, @app
    assert_match /handle_size:\s*parseInt\(elVal\("handleSize"\)/, @app
    # Tone "auto" is sent as a sentinel so the builder can pick the product
    # colour per style (black bar pull / brass knob).
    assert_match /handleTone\.value === "auto"\)\s*\?\s*"auto"/m, @app
    assert_match /handleColor\s*\?\s*handleColor\.value\s*:\s*"auto"/m, @app
    assert_equal 'auto', select_values(@dialog, 'handleTone').first,
                 'Automatic must be the first/default metal tone'
    assert_match /handleStyle\.value\s*=.*s\.handle_style/, @app
    assert_match /handleSize\.value\s*=.*s\.handle_size/, @app
    assert_match /handleColor\.value\s*=.*s\.handle_color/m, @app
    assert_match /handle_style:\s*h\['handle_style'\]/, @main
    assert_match /handle_size:\s*h\['handle_size'\]/, @main
    assert_match /handle_color:\s*h\['handle_color'\]/, @main
    assert_includes select_values(@dialog, 'handleTone'), 'custom'
  end

  def test_expanded_handle_fields_round_trip_through_js_and_ruby
    extended_keys = extended_option_keys
    HANDLE_FIELDS.each do |key, id|
      assert_includes html_ids(@dialog), id, "missing ##{id}"
      assert_match /\b#{key}:\s*(?:readNumber|readProjectLength|readText|elVal)\("#{id}"/, @app,
                   "#{key} is not emitted from ##{id}"
      assert_match /\["#{id}",\s*s\.#{key}\]/, @app,
                   "#{key} is absent from edit-mode restore"
      assert_match /\b#{key}:\s*h\['#{key}'\]/, @main,
                   "#{key} is absent from Ruby payload parsing"
      assert_includes extended_keys, key.to_s
    end
  end

  def test_physical_controls_follow_project_units_without_changing_storage_units
    %w[textureWidth textureHeight textureOffsetX textureOffsetY
       handleLength handleDiameter handleProjection handleInset
       panelThickness backThickness frontThickness frontReveal
       edgeRadius serviceVoid cooktopOvenGap countertopThickness
       finishPanelThickness upstandHeight upstandThickness].each do |id|
      assert_match /\b#{id}:\s*\[/, @app, "##{id} is absent from the project-unit registry"
      assert_match /\["#{id}",\s*s\./, @app, "##{id} is not restored from stored millimetres"
    end
    assert_includes @app, 'applyUnitsToPhysicalControls();'
    assert_includes @app, 'new Intl.NumberFormat(NUMBER_LOCALE'
    units = read_utf8(File.join(ROOT, 'kitchen_crafter', 'units.rb'))
    assert_includes units, "options['LengthPrecision']"
    assert_includes units, 'value.to_l'
    assert_includes units, 'number.mm.to_s'
    assert_equal 19, @dialog.scan(/class="project-unit"/).size

    %w[formatLengthMm formatDimensionsMm formatRangeMm
       formatDiameterMm formatRadiusMm].each do |formatter|
      assert_includes @app, "function #{formatter}("
    end
    %w[cornerBaseOption cornerWallOption sinkQuartzOption
       autoAisleEuropeanOption freeformUnitCopy].each do |id|
      assert_includes html_ids(@dialog), id, "missing live unit-aware ##{id}"
    end
    assert_operator @app.scan('updateUnitAwareDescriptions();').length, :>=, 2
    assert_operator @app.scan('updateHeightBreakdown();').length, :>=, 2
    assert_operator @app.scan('updateBuilderUI();').length, :>=, 2
    assert_includes @app, 'cornerBase.textContent = "Base · " + formatDimensionsMm([880, 880])'
    assert_includes @app, 'sinkQuartz.textContent = "Double sink · " + formatLengthMm(760)'
    assert_includes @app,
                    'Exact positions are available in Free design; Auto uses cabinet slots.'
    refute_includes @app, 'Exact millimetre positions are available'
  end

  def test_finishing_parts_round_trip_through_custom_and_configurator_controls
    %w[optUpstand upstandHeight upstandThickness leftSidePanel rightSidePanel
       finishPanelThickness finishPanelOptions].each do |id|
      assert_includes html_ids(@dialog), id, "missing ##{id}"
    end
    assert_equal %w[none end cover], select_values(@dialog, 'leftSidePanel')
    assert_equal %w[none end cover], select_values(@dialog, 'rightSidePanel')

    assert_match(/left_side_panel:\s*sideMode\("leftSidePanel"\)/, @app)
    assert_match(/right_side_panel:\s*sideMode\("rightSidePanel"\)/, @app)
    assert_match(/upstand:\s*worktopOn && readChecked\("optUpstand", false\)/, @app)
    assert_match(/finish_panel_thickness:\s*readProjectLength\("finishPanelThickness", 19\)/,
                 @app)
    assert_match(/upstand_height:\s*readProjectLength\("upstandHeight", 100\)/, @app)
    assert_match(/upstand_thickness:\s*readProjectLength\("upstandThickness", 20\)/,
                 @app)

    assert_includes @app, 'function dmFinishingParts(recipe, entry)'
    assert_equal 'Materials & hardware…',
                 @context_menu_contract.dig('labels', 'finish_panel')
    assert_includes @app, 'dmMenuActionLabel(action)'
    finish_action = @context_menu_contract['menu_actions'].detect do |item|
      item['target'] == 'cabinet' && item['command'] == 'open_finish'
    end
    refute_nil finish_action
    assert_equal 'Materials & hardware…', finish_action['label']
    assert_includes @app, 'function () { adapter.openFinish(); }'
    assert_match(/adapter\.setOptions\(\{ upstand: !upstandActive \},/, @app)
    assert_includes @app, 'var finishControls = finishingPartOpts();'
    assert_includes @app, 'entry.finishing_parts = normalizedFinishing;'
    assert_includes @app, 'var finishing = dmFinishingPartsFromCard(recipe, entry, card.opts);'
    assert_includes @app, 'setProjectLength("finishPanelThickness", finishing.panel_thickness_mm);'
    assert_includes @app, 'finishing_parts: module.finishing_parts'

    %w[finish_panel_thickness upstand_height upstand_thickness].each do |key|
      assert_match(/\b#{key}:\s*h\['#{key}'\]/, @main,
                   "#{key} is absent from Ruby payload parsing")
      assert_includes extended_option_keys, key
    end
    %w[left_side_panel right_side_panel].each do |key|
      assert_match(/\b#{key}:\s*Builder\.normalized_side_panel_mode\(h\['#{key}'\]\)/,
                   @main, "#{key} is absent from canonical Ruby payload parsing")
      assert_includes extended_option_keys, key
    end
    assert_match(/upstand:\s*h\.key\?\('upstand'\)\s*\?\s*legacy_boolean\(h\['upstand'\], false\)/,
                 @main)
    assert_includes extended_option_keys, 'upstand'
  end

  def test_configurator_mutations_keep_recipe_contracts_intact
    assert_includes @app, 'function ffReplaceModule(scene, moduleId, card)'
    assert_includes @app, 'var next = KCSFreeform.replace(scene, moduleId, replacement);'
    assert_includes @app, 'dmSameOccupiedLevels(original, replacement)'
    assert_includes @app, 'dmFinishingExposureMessageForRuns(next, [original.run_id])'
    assert_includes @app, 'if (entry.front === "freestanding_cooker_600") return false;'
    assert_includes @app, 'function dmFixedProductEntry(entry)'
    assert_includes @app, 'Fixed product envelope — width, height, and depth are not resizable'
    assert_includes @app, 'function dmClearRowsForFront(entry)'
    assert_includes @app, 'dmClearRowsForFront(module);'
    assert_includes @app, 'dmRememberSinkStove(entry);'
    assert_includes @app, 'dmRestoreSinkStove(entry);'
    assert_includes @app, 'dmRememberHoodState(entry);'
    assert_includes @app, 'dmRestoreHoodState(entry, recipe);'
    assert_includes @app,
                    ': wall ? (Number(card.dmm) || umm(card.dd || uget(dmWallDepthMm(recipe))))'
    assert_includes @app, 'Tall units are fixed planning reservations'
  end

  def test_freeform_scene_exposes_transactional_replacement
    assert_includes read_utf8(FREEFORM_SCENE_PATH), 'function replace(scene, id, entry)'
    assert_includes read_utf8(FREEFORM_SCENE_PATH), 'replace: replace,'
  end

  def test_place_click_does_not_start_a_competing_preview_build
    place_handler = @app[/placeBtn\.addEventListener\("click".*?\n\s*\}\)\);/m].to_s

    assert_includes place_handler, 'clearTimeout(_previewTimer)'
    assert_includes place_handler, '_previewGeneration += 1'
    assert_includes place_handler, 'setPreviewLoading(false)'
    refute_includes place_handler, 'previewThis();'
    refute_match /defn = Builder\.build\(model, spec, build_style, front_mat, opts\) unless defn/, @main
    assert_includes @main, 'build_failure_message(\'the cabinet\', Builder)'
  end

  def test_catalog_edit_restores_every_cards_builder_state
    # The handler is wrapped in guard(...), so it closes with "}));".
    edit_handler = @app[
      /editBtn\.addEventListener\("click".*?\r?\n\s*\}\)+;\r?\n\s*function placeThis/m
    ].to_s
    load_card = @app[/function loadCardIntoBuilder\(c\).*?\n  \}/m].to_s
    restore_method = @app[/function restoreCardBuilderState\(.*?^  \}/m].to_s

    # Catalog Edit and "select card + Custom tab" both populate the builder
    # through the shared loadCardIntoBuilder, so they behave identically.
    refute_empty edit_handler, 'could not locate the catalog Edit click handler'
    assert_includes edit_handler, 'loadCardIntoBuilder(editCard);'
    # Custom mode is entered BEFORE the form is filled, so a failure mid-load
    # still leaves the user in the builder instead of looking like a dead button.
    assert_operator edit_handler.index('setWorkflow("custom")'), :<, edit_handler.index('loadCardIntoBuilder')
    assert_operator edit_handler.index('loadCardIntoBuilder'), :<, edit_handler.index('scheduleCustomPreview();')
    assert_match(/function enterCustomWorkflow\(\)[\s\S]*?loadCardIntoBuilder\(catalogCardForEdit\(pendingCard\)\)/, @app)
    assert_includes load_card, 'restoreCardBuilderState(c, setV);'
    %w[optShelves optHinge optDoors optDrawers frontReveal].each do |id|
      assert_includes restore_method, %("#{id}"), "catalog Edit does not restore ##{id}"
    end
    assert_includes @main, "preset_options = p['opts'].is_a?(Hash) ? p['opts'] : {}"
    assert_includes @main, "'opts' => preset_options"
  end

  def test_versioned_base_blind_products_keep_identity_through_edit_and_preview
    %w[
      base_blind_drawer_door_shelf_1275_v1
      base_blind_drawer_door_pullout_1275_v1
    ].each do |profile|
      assert_includes @app, %(") + profile + %("),
                      "missing browser identity for #{profile}"
    end

    load_card = @app[/function loadCardIntoBuilder\(c\).*?^  \}/m].to_s
    load_selection = @app[
      /window\.CM\.loadForEdit = function \(s, count\).*?window\.CM\.flashError/m
    ].to_s
    build_spec = @app[
      /function buildCustomSpec\(\).*?^  function validateBuilder/m
    ].to_s
    custom_preview = @app[
      /function scheduleCustomPreview\(\).*?^  function scheduleIslandPreview/m
    ].to_s
    configurator_edit = @app[
      /function dmEditInCustom\(id\).*?^  function dmApplyCustomToSet/m
    ].to_s

    assert_includes load_card, 'rememberCustomBlindIdentities(c);'
    assert_includes load_selection, 'rememberCustomBlindIdentities(s);'
    assert_includes configurator_edit, 'rememberCustomBlindIdentities(entry);'
    assert_includes build_spec, 'applyCustomBaseBlindSpec(spec);'
    assert_includes custom_preview, 'applyCustomBaseBlindSpec(spec);'
    assert_includes @app, 'applyBaseBlindDrawerDoorSpec('
    assert_includes @app, 'data-front-rows-mm="200,600"'
    assert_includes @app, 'data-access-width-mm="600"'
    assert_match(/var baseBlindProduct = !!customBaseBlindProfile\(type, front\);[\s\S]*?field\.readOnly = fixedProduct;/,
                 @app)
    assert_match(/spec\.width = d\.width;[\s\S]*?spec\.height = d\.installedHeight;[\s\S]*?spec\.depth = d\.railDepth;/,
                 @app)
  end

  # loadCardIntoBuilder lives at the top level of the app IIFE. If these helpers
  # are nested inside makeCard instead, every Edit click dies with
  # "restoreCardBuilderState is not defined" and the button looks inert.
  def test_edit_helpers_are_reachable_from_the_shared_card_loader
    %w[cardToRows restoreCardBuilderState loadCardIntoBuilder].each do |fn|
      assert_match(/^  function #{fn}\(/, @app,
                   "#{fn} must be declared at the IIFE top level so Edit can reach it")
    end
  end

  # Editing a card must hand back the SAME kind of cabinet. A card whose front
  # has no matching option in the Custom builder silently becomes something else.
  def test_every_catalog_card_keeps_its_front_when_edited
    body = @app[/var FRONT_OPTS = \{(.*?)\n  \};/m, 1].to_s
    fronts = body.scan(/(\w+): \[(.*?)\]/m).each_with_object({}) do |(cat, list), memo|
      memo[cat] = list.scan(/value: "(\w+)"/).flatten
    end
    refute_empty fronts, 'FRONT_OPTS not found in app.js'

    cards = @main.scan(/\{ key: '([a-z0-9_]+)',\s*category: '(\w+)',[^}]*?front: :(\w+)/m)
    assert_operator cards.length, :>, 40, 'catalog presets not parsed'

    cards.each do |key, category, front|
      next if front == 'display'                       # mixed glass/solid -> custom sections
      next if category == 'Tall' && front == 'door'    # stacked pair -> custom sections
      assert_includes fronts.fetch(category, []), front,
                      "card #{key} (#{category}/#{front}) has no Custom front option, " \
                      'so Edit would build a different cabinet'
    end
  end

  # Every card must be editable. Glazed units used to ship with Edit hard
  # disabled because the Custom builder could not express glass at all.
  def test_glazed_cabinets_are_editable_in_the_custom_builder
    refute_match(/editBtn\.disabled\s*=\s*true/, @app,
                 'the catalog Edit button must not be disabled for any card')
    refute_match(/_pendingCardForCustom\s*=\s*\(c\.front ===/, @app,
                 'glazed cards must arm the Custom tab like every other card')

    # A glazed section is a first-class row kind in the section editor.
    assert_match(/var ADDABLE_TYPES = \[[^\]]*"glass"/, @app)
    assert_match(/glass: "Glass door"/, @app)
    assert_match(/r\.type === "door" && r\.style === "glass"/, @app)

    # ...and "Glass door(s)" is a front option wherever glazed cabinets exist.
    body = @app[/var FRONT_OPTS = \{(.*?)\n  \};/m, 1].to_s
    %w[Base Wall Tall].each do |cat|
      list = body[/#{cat}: \[(.*?)\]/m, 1].to_s
      assert_includes list, 'glass_door', "#{cat} has no Glass door front option"
    end
  end

  # The per-section style is the only record that a section is glazed. Every
  # place that rebuilds a row must carry it, or the glass silently disappears
  # on the next unit switch / draft restore / duplicate / build.
  def test_row_style_survives_every_row_rebuild
    spec_rows = @app[/spec\.rows = _rows\.map\(function\(r\) \{.*?\}\);/m].to_s
    refute_empty spec_rows, 'could not locate the spec row builder'
    assert_includes spec_rows, 'row.style = r.style'

    draft = @app[/_rows = Array\.isArray\(draft\.rows\).*?: \[\];/m].to_s
    assert_includes draft, 'style: r.style || null'

    assert_match(/_rows = _rows\.map\(function \(r\) \{ return cloneRow\(r,/, @app)
    assert_match(/_rows\.splice\(_activeRowIdx \+ 1, 0, cloneRow\(source,/, @app)
    assert_includes @app, 'style: r.style || null'
  end

  def test_expanded_tool_panel_releases_sticky_header_for_compact_windows
    style = read_utf8(File.join(ROOT, 'kitchen_crafter', 'html', 'style.css'))

    assert_match /\.topbar\.tool-panel-open\s*\{[^}]*position:\s*relative/m, style
    assert_match /openToolPanel.*?classList\.add\("tool-panel-open"\)/m, @app
    assert_match /closeToolPanels.*?classList\.remove\("tool-panel-open"\)/m, @app
  end

  def test_finish_session_slots_restore_the_finish_for_each_scope
    assert_match /var finishSessionSlots\s*=\s*\{\};/, @app
    assert_match(/function rememberFinishSlot\(scope\)\s*\{.*?finishSlots\[scope\]\s*=\s*identity;.*?finishSessionSlots\[scope\]\s*=\s*\{.*?tex:\s*safeFinishTexture\(finish\.tex\).*?\};/m, @app)
    assert_match(/matModeEl\.addEventListener\("change".*?rememberFinishSlot\(lastFinishScope\);.*?var nextScope\s*=\s*activeFinishScope\(\);.*?var savedFinish\s*=\s*finishSessionSlots\[nextScope\]\s*\|\|\s*finishSlots\[nextScope\];.*?finish\.tex\s*=\s*safeFinishTexture\(savedFinish\.tex\)/m, @app)
  end

  def test_persisted_finish_values_are_allowlisted_before_css_or_svg_rendering
    assert_includes @app, 'function safeFinishColor(value)'
    assert_includes @app, 'function safeFinishTexture(value)'
    assert_includes @app, 'finish.tex = safeFinishTexture(payload.finish.tex)'
    assert_includes @app, 'var finishColor = safeFinishColor(finish.color)'
    assert_includes @app, 'var finishTexture = safeFinishTexture(finish.tex)'
    assert_includes @main, 'FINISH_TEXTURE_URI_PATTERN'
    assert_includes @main, 'validate_config_finish_slots!'
  end

  def test_configured_front_repaint_preserves_texture_mapping_options
    front_zone = @main[/def self\.paint_front_zone\b(.*?)\n\s*rescue StandardError/m, 1].to_s
    cabinet_paint = @main[/def self\.paint_cabinet\b(.*?)\n\s*def self\.paint_fronts/m, 1].to_s
    configured = @main[/def self\.apply_configured_finish_slots\b(.*?)\n\s*rescue StandardError/m, 1].to_s

    assert_match /finish_opts\s*=\s*\{\}/, front_zone
    assert_match /Builder\.apply_directional_fronts\(.*?finish_opts\)/m, front_zone
    assert_match /finish_opts\s*=\s*\{\}/, cabinet_paint
    assert_match /Builder\.apply_directional_fronts\(.*?finish_opts\)/m, cabinet_paint
    assert_match /paint_cabinet\(.*?texture_direction,\s*opts\)/m, configured
    assert_match /paint_front_zone\(.*?texture_direction,\s*opts\)/m, configured
  end

  def test_every_dialog_finish_scope_has_a_main_application_path
    ui_scopes = select_values(@dialog, 'matMode')
    slot_order = @main[/FINISH_SLOT_ORDER\s*=\s*%w\[(.*?)\]\.freeze/m, 1].to_s.split
    front_scopes = @main[/def self\.finish_scope_affects_fronts\?\(scope\).*?%w\[([^\]]+)\]/m, 1].to_s.split
    named_body = @main[/FINISH_SCOPE_NAMES\s*=\s*\{(.*?)\n\s*\}\.freeze/m, 1].to_s
    named_scopes = named_body.scan(/^\s*'([^']+)'\s*=>/).flatten
    configured_body = @main[/def self\.apply_configured_finish_slots\b(.*?)\n\s*rescue StandardError/m, 1].to_s

    assert_equal ui_scopes.uniq, ui_scopes, 'finish scope option values must be unique'
    assert_equal %w[full fronts fronts_only], slot_order,
                 'configured finishes must paint broad scopes before narrow scopes'
    assert_empty ui_scopes - slot_order, 'dialog finish scopes missing from FINISH_SLOT_ORDER'
    assert_match /else\s+count \+= paint_finish_scope\(container, mat, scope, opts\)/m, configured_body

    ui_scopes.each do |scope|
      if %w[full fronts fronts_only].include?(scope)
        assert_includes front_scopes, scope, "#{scope} is not identified as a front/full scope"
        assert_match /when '#{Regexp.escape(scope)}'/, configured_body,
                     "#{scope} has no explicit configured-finish application path"
      elsif scope == 'exposed_sides'
        assert_match /names\s*=\s*\['Left Side', 'Right Side'\]\s*if scope == 'exposed_sides'/, @main
      else
        assert_includes named_scopes, scope, "#{scope} has no FINISH_SCOPE_NAMES mapping"
      end
    end
  end

  def test_sink_toggle_enforces_its_supporting_worktop_in_every_ui_payload
    assert_operator @app.scan(/readChecked\("optCountertop", false\) \|\| sinkOn\(\)/).length,
                    :>=, 2
    assert_match(/id === "optSink" && visEl\.checked && worktop.*?worktop\.checked = true/m, @app)
    assert_match(/id === "optCountertop" && !visEl\.checked.*?if \(sink\) sink\.checked = false/m,
                 @app)
    assert_match(/worktopRelevant = \(type === "Base" &&\s*\(underSinkWaste \|\| readChecked\("optCountertop", false\) \|\| readChecked\("optSink", false\)\)\)/m, @app)
  end

  def test_sink_model_menu_is_conditional_and_round_trips_everywhere
    assert_match(/<label id="sinkModelLabel" hidden>Sink model/, @dialog)
    assert_equal %w[apron_ceramic quartz_double_760],
                 select_values(@dialog, 'sinkModel')
    assert_match(/setNA\("sinkModel", sinkCapable && readChecked\("optSink", false\)\)/,
                 @app)
    assert_match(
      /quartzOption\.disabled = !sinkCabinetMeetsMinimumWidth\(\s*cabinetWidth,\s*QUARTZ_DOUBLE_SINK_MODEL\s*\)/m,
      @app
    )
    assert_match(/sink_model:\s*selectedSinkModel\(\)/, @app)
    assert_match(
      /setV\("sinkModel", normalizeSinkModel\(own\("sink_model", "apron_ceramic"\)\)\)/,
      @app
    )
    assert_match(/\bsink:\s*sinkOn\(\),\s*\n\s*construction:/, @app)
    assert_match(/\bsink_model:\s*"sinkModel"/, @app)
    assert_match(/\["sinkModel", normalizeSinkModel\(s\.sink_model\)\]/, @app)
    assert_includes @app, 'var QUARTZ_DOUBLE_SINK_MODEL = "quartz_double_760";'
    assert_includes @app, 'var LEGACY_QUARTZ_DOUBLE_SINK_MODEL = "quartz_double_926";'
    assert_match(
      /value === LEGACY_QUARTZ_DOUBLE_SINK_MODEL \? QUARTZ_DOUBLE_SINK_MODEL : value/,
      @app
    )
    assert_match(/list\.map\(normalizedSinkCard\)/, @app)
    assert_match(
      /key === "sink_model"\s*\?\s*normalizeSinkModel\(draft\.construction\[key\]\)/m,
      @app
    )
    assert_match(/\bsink_model:\s*h\['sink_model'\]/, @main)
    assert_includes extended_option_keys, 'sink_model'
    assert_includes @builder_source,
                    "sink_model: APRON_CERAMIC_SINK_MODEL"
  end

  def test_sink_width_guard_absorbs_display_rounding_but_rejects_799_mm
    assert_match(/SINK_STRUCTURAL_DISPLAY_EPSILON_MM\s*=\s*0\.001/, @app)
    assert_match(/var displayedMinimum = umm\(uget\(minimum\)\)/, @app)
    assert_match(
      /Math\.abs\(width - displayedMinimum\) <= SINK_STRUCTURAL_DISPLAY_EPSILON_MM/,
      @app
    )
    assert_match(
      /normalizeSinkCabinetWidthMm\(widthMm, model\) >= sinkMinimumWidthMm\(model\)/,
      @app
    )
    assert_operator(
      @app.scan(/spec\.width = normalizeSinkCabinetWidthMm\(spec\.width, selectedSinkModel\(\)\)/).length,
      :>=,
      2,
      'both the submitted custom spec and its live preview must send the normalized width'
    )

    # Mirror uget -> input -> umm for the project units whose rounded display
    # values can put an exact 800 mm cabinet below the hard guard (most notably
    # 800 mm -> 2.62 ft -> 798.576 mm).
    display_units = {
      'mm' => [1.0, 0],
      'cm' => [10.0, 1],
      'in' => [25.4, 2],
      'ft' => [304.8, 2]
    }
    normalize = lambda do |width, minimum, factor, decimals|
      displayed_minimum = ((minimum / factor).round(decimals) * factor * 1000).round / 1000.0
      (width - displayed_minimum).abs <= 0.001 ? minimum : width
    end
    display_units.each do |unit, (factor, decimals)|
      display_value = (800.0 / factor).round(decimals)
      round_tripped_mm = (display_value * factor * 1000).round / 1000.0
      assert_equal 800.0, normalize.call(round_tripped_mm, 800.0, factor, decimals), unit
    end
    assert_operator normalize.call(799.0, 800.0, 1.0, 0), :<, 800.0
  end

  def test_saved_catalog_preview_uses_the_cards_owned_options
    assert_match(
      /_previewSavedCardOpts = c && c\.user && c\.opts && typeof c\.opts === "object"\s*\?\s*normalizedSinkOptions\(c\.opts\)\s*:\s*null/m,
      @app
    )
    assert_match(
      /card === _catalogPreviewCard && _previewSavedCardOpts\s*\? Object\.assign\(\{\}, _previewSavedCardOpts\) : placementOpts\(\)/,
      @app
    )
    assert_includes @app,
                    'opts = Object.assign(opts, _catalogPreviewOptionOverrides);'
    assert_operator @app.scan(/_previewSavedCardOpts = null/).length, :>=, 3
    assert_match(/sink_model:\s*selectedSinkModel\(\)/, @app)
  end

  def test_catalog_custom_and_configurator_menus_share_one_versioned_contract
    assert_equal 'kcs.cabinet_context_menu', @context_menu_contract['schema_id']
    assert_equal 1, @context_menu_contract['version']
    assert_equal %w[door glass_door open_shelf drawers],
                 @context_menu_contract['cabinet_fronts'].map { |item| item['front'] }
    assert_equal [1, 2, 3, 4, 5, 6, 7, 8], @context_menu_contract['drawer_counts']
    assert_equal [0, 1, 2, 3, 4, 5, 6], @context_menu_contract['shelf_counts']
    assert_equal %w[left right], @context_menu_contract['hinge_sides'].map { |item| item['value'] }
    assert_equal %w[auto single double],
                 @context_menu_contract['door_layouts'].map { |item| item['value'] }
    assert_equal %w[apron_ceramic quartz_double_760],
                 @context_menu_contract['sinks'].map { |item| item['model'] }
    assert_equal %w[
      generic_gas_hob_600 generic_gas_hob_780 generic_hob_600 generic_hob_400
    ], @context_menu_contract['cooktops'].map { |item| item['model'] }
    assert_equal %w[generic_oven_600 built_in_combi_microwave_595],
                 @context_menu_contract['ovens'].map { |item| item['model'] }
    assert_equal %w[
      oven_housing built_in_dishwasher_598 under_counter_fridge
      pullout_waste_sorting_600
      under_sink_waste_sorting_600 freestanding_washing_machine_600
      freestanding_cooker_600
    ], @context_menu_contract['base_replacements'].map { |item| item['front'] }
    bar_fridge = @context_menu_contract['base_replacements'].detect do |item|
      item['front'] == 'under_counter_fridge'
    end
    assert_equal true, bar_fridge['operable']
    assert_equal true, bar_fridge['hinge_reversible']
    assert_equal 600, bar_fridge['requirements']['required_width_mm']
    assert_equal 820, bar_fridge['requirements']['min_height_mm']
    assert_equal 599, bar_fridge['requirements']['min_depth_mm']
    assert_equal %w[hood.integrated hood.exterior],
                 @context_menu_contract['wall_hoods'].map { |item| item['id'] }
    actions = @context_menu_contract.fetch('menu_actions')
    action_ids = actions.map { |item| item['id'] }
    assert_equal action_ids.uniq, action_ids,
                 'universal right-click action ids must be unique'
    supported_targets = %w[cabinet kitchen_root island_root island_module]
    assert actions.all? { |item| supported_targets.include?(item['target']) },
           'menu actions must declare a supported semantic target'
    groups = @context_menu_contract.fetch('menu_action_groups')
    actions.each do |action|
      refute_empty action['label'].to_s, "#{action['id']} is missing its shared label"
      refute_empty action['command'].to_s, "#{action['id']} is missing its semantic command"
      assert groups.key?(action['group']), "#{action['id']} uses an unknown action group"
      assert_kind_of Numeric, action['order'], "#{action['id']} is missing a numeric order"
      surfaces = action['surfaces']
      next unless surfaces

      assert_kind_of Array, surfaces, "#{action['id']} surfaces must be an array"
      assert surfaces.all? { |surface| %w[browser native].include?(surface) },
             "#{action['id']} declares an unsupported menu surface"
    end
    assert_includes action_ids, 'cabinet.settings'
    assert_includes action_ids, 'cabinet.notes'
    assert_includes action_ids, 'kitchen.root.open_all'
    assert_includes action_ids, 'island.root.lamps'
    assert_includes action_ids, 'island.module.lamps'
    lamp_actions = actions.select { |item| item['command'] == 'island.toggle_lamps' }
    assert_equal %w[island_module island_root], lamp_actions.map { |item| item['target'] }.sort
    assert lamp_actions.all? { |item| item['enabled_when'] == 'lamp_layout_available' }
    assert lamp_actions.all? { |item| item['label'] == 'Add lamps' && item['checked_label'] == 'Remove lamps' }
    refute actions.any? { |item| item['command'] == 'island.toggle_stools' }
    assert_includes action_ids, 'island.module.sink'
    assert_includes action_ids, 'island.module.open_selected'
    assert_includes action_ids, 'island.module.close_selected'
    assert_includes action_ids, 'island.module.replacements'
    opening_commands = %w[
      cabinet.render_open_close kitchen.open_all kitchen.close_all
      island.open_all island.close_all island.open_selected island.close_selected
    ]
    opening_actions = actions.select do |item|
      opening_commands.include?(item['command'])
    end
    assert_equal opening_commands.sort,
                 opening_actions.map { |item| item['command'] }.sort
    assert opening_actions.all? { |item| item['visible_when'] == 'detailed_interiors' },
           'opening actions must be hidden in Lightweight mode'
    assert_includes @app, 'function dmDetailedInteriorsOn()'
    assert_includes @app, 'function syncOpenAmountControl()'
    assert_equal %w[door drawers oven_housing built_in_dishwasher_598
                    under_counter_fridge pullout_waste_sorting_600
                    under_sink_waste_sorting_600],
                 @context_menu_contract['island_module_types'].map { |item| item['value'] }
    product_families = %w[sinks cooktops ovens base_replacements wall_hoods]
    products = product_families.flat_map do |family|
      @context_menu_contract.fetch(family)
    end
    product_ids = products.map { |item| item['id'] }
    assert_equal product_ids.uniq, product_ids,
                 'shared context-menu product ids must be unique'
    products.each do |product|
      id = product['id']
      refute_empty id.to_s, 'a shared product is missing its stable id'
      refute_empty product['label'].to_s, "#{id} is missing its shared label"
      assert_kind_of Hash, product['requirements'],
                     "#{id} must declare its host requirements"
      refute_empty product['requirements'],
                   "#{id} must declare at least one host requirement"
      assert_includes [true, false], product['toggle'],
                      "#{id} must declare its toggle policy"

      reaction_keys = %w[activate model_reference references forces clears]
      assert reaction_keys.any? { |key|
        value = product[key]
        value.respond_to?(:empty?) ? !value.empty? : !value.nil?
      }, "#{id} must declare its activation/reaction payload"
      next unless product['toggle'] == true

      assert product['restore'] == 'host_snapshot' ||
             product['deactivate'].is_a?(Hash) ||
             product['deactivate_clears'].is_a?(Array),
             "#{id} must declare how the checked action turns itself off"
    end

    assert_includes @app,
                    'function dmShowStandaloneViewportMenu(clientX, clientY, source, returnFocus)'
    assert_includes @app, 'function dmStandaloneActionMutation(action, active)'
    assert_includes @app, 'function dmStandaloneActionActive(action, state)'
    assert_includes @app, 'function dmStandaloneActionEligible(action, state)'
    assert_includes @app,
                    'function dmStandaloneMutationOptionChanges(mutation, changes)'
    assert_includes @app,
                    'function dmConfiguratorApplyActionMutation(entry, action, active)'
    assert_includes @app, 'function dmConfiguratorApplyEntryEffects(entry, action)'
    assert_operator @app.scan('applyProduct: function (action, active)').length, :>=, 3
    assert_includes @native_context, 'def contract_product(collection, model_or_front)'
    assert_includes @native_context, 'def product_active?(entry, product)'
    assert_includes @native_context, 'def product_toggle?(product)'
    assert_includes @native_context,
                    'def product_eligible?(entry, product, document = nil, root_type = nil)'
    assert_includes @native_context,
                    'def apply_contract_product(entry, product, active = true, root_type = nil)'
    assert_includes @native_context, 'def apply_contract_effects(entry, product)'
    assert_includes @native_context, 'def tall_cabinet_replaceable?(entry, root_type = nil)'
    assert_includes @native_context, "'Replace Tall Cabinet…'"
    assert_includes @app, 'function dmCanReplaceTallCabinet(entry)'
    assert_includes @app, '"Replace Tall Cabinet…"'
    assert_match(
      /function dmShowCustomViewportMenu\(clientX, clientY, returnFocus\)\s*\{\s*return dmShowStandaloneViewportMenu\(clientX, clientY, "custom", returnFocus\);\s*\}/m,
      @app
    )
    assert_match(
      /function dmShowCatalogViewportMenu\(clientX, clientY, returnFocus\)\s*\{\s*return dmShowStandaloneViewportMenu\(clientX, clientY, "catalog", returnFocus\);\s*\}/m,
      @app
    )
    assert_includes @app, 'function dmConfiguratorStandaloneAdapter(id)'
    configurator_at = @app.index('function dmShowMenu(clientX, clientY, id, returnFocus)')
    freeform_at = @app.index('function ffActive()', configurator_at || 0)
    refute_nil configurator_at
    refute_nil freeform_at
    configurator_menu = @app[configurator_at...freeform_at]
    assert_match(
      /if \(count === 1 && entry\)\s*\{.*?sharedConfiguratorAdapter\s*=\s*dmConfiguratorStandaloneAdapter\(id\);/m,
      configurator_menu,
      'only a true single-cabinet selection may create the shared-menu adapter'
    )
    assert_match(
      /dmBuildStandaloneCabinetMenu\(menu,\s*(?:sharedConfiguratorAdapter|dmConfiguratorStandaloneAdapter\(id\))\);/m,
      configurator_menu,
      'the Configurator adapter is not rendered by the shared menu builder'
    )
  end

  def test_shared_menu_owns_contract_products_and_configurator_toggle_behavior
    shared_builder = @app[
      /function dmBuildStandaloneCabinetMenuAction\(menu, adapter, command, action\) \{(.*?)\n  function dmShowStandaloneViewportMenu/m,
      1
    ].to_s
    %w[sinks cooktops ovens base_replacements wall_hoods].each do |family|
      assert_includes shared_builder, "contract.#{family}",
                      "the shared menu no longer reads #{family} from its contract"
    end
    assert_includes shared_builder, 'adapter.applyProduct(sink,'
    assert_includes shared_builder, 'adapter.applyProduct(cooktop,'
    assert_includes shared_builder, 'adapter.applyProduct(oven, true)'
    assert_includes shared_builder, 'adapter.applyProduct(replacement,'
    assert_includes shared_builder, 'adapter.applyProduct(hood,'
    assert_operator shared_builder.scan('toggle === true').length, :>=, 4

    configurator_adapter = @app[
      /function dmConfiguratorStandaloneAdapter\(id\) \{(.*?)\n  \}\n\n  function dmStandaloneReplacementEligible/m,
      1
    ].to_s
    refute_empty configurator_adapter,
                 'the Configurator shared-menu adapter is missing'
    assert_includes configurator_adapter, 'source: "configurator"'
    assert_includes configurator_adapter, 'applyProduct: function (action, active)'
    assert_includes configurator_adapter,
                    'dmConfiguratorApplyActionMutation(target, action, active !== false)'

    browser_interpreter = @app[
      /function dmStandaloneActionMutation\(action, active\) \{(.*?)\n  \}\n\n  function dmStandaloneReferenceValue/m,
      1
    ].to_s
    %w[activate deactivate deactivate_clears clears forces references
       model_reference restore].each do |field|
      assert_includes browser_interpreter, "action.#{field}",
                      "the browser interpreter ignores shared #{field} metadata"
    end

    native_interpreter = @native_context[
      /def apply_contract_product\(entry, product, active = true(?:, root_type = nil)?\)(.*?)\n    end\n\n    # Kept as the public compatibility name/m,
      1
    ].to_s
    %w[activate deactivate deactivate_clears clears forces references
       model_reference].each do |field|
      assert_includes native_interpreter, "product['#{field}']",
                      "the native interpreter ignores shared #{field} metadata"
    end

    native_appliance_menu = @native_context[
      /def add_appliance_menu\(menu, context, document, entry\)(.*?)\n    end\n\n    def add_organize_menu/m,
      1
    ].to_s
    refute_empty native_appliance_menu
    refute_includes native_appliance_menu, "'Remove Sink'",
                    'the checked native sink must be its own off-toggle'
    refute_includes native_appliance_menu, "'Remove Stove / Cooktop'",
                    'the checked native cooktop must be its own off-toggle'

    reversible_fronts = %w[
      built_in_dishwasher_598 pullout_waste_sorting_600
      under_sink_waste_sorting_600 freestanding_washing_machine_600
      freestanding_cooker_600
    ]
    assert_empty reversible_fronts -
                 @context_menu_contract['base_replacements'].map { |item| item['front'] }
    assert_equal %w[attachment fixed],
                 @context_menu_contract['wall_hoods'].map { |item| item['mode'] }
  end

  def test_shared_preview_menu_edits_the_catalog_preview_and_next_placement_directly
    assert_match(/var directPreview = c === _catalogPreviewCard && _catalogPreviewDirty;/,
                 @app)
    assert_match(/if \(directPreview && sketchup\.cm_build\)/, @app)
    assert_match(/JSON\.stringify\(_previewSpec\).*JSON\.stringify\(opts\)/m, @app)
    assert_includes @app, 'dmSetCatalogPreviewOptions'
    assert_includes @app, '_catalogPreviewSpecialRestore'
  end

  def test_quartz_double_sink_uses_fixed_product_geometry_and_800_mm_guard
    assert_match(/id="sinkQuartzOption"[^>]*>Double sink<\/option>/, @dialog)
    assert_includes @app,
                    '"Fixed " + formatDimensionsMm([760, 450, 210]) +'
    assert_includes @app,
                    '" · matte-white quartz/acrylic · cabinet " + formatLengthMm(800) + "+"'

    {
      'QUARTZ_DOUBLE_OUTER_W' => '760.0',
      'QUARTZ_DOUBLE_OUTER_D' => '450.0',
      'QUARTZ_DOUBLE_OVERALL_H' => '210.0',
      'QUARTZ_DOUBLE_MIN_CABINET_W' => '800.0'
    }.each do |constant, value|
      assert_match(/#{constant}\s*=\s*#{Regexp.escape(value)}/, @builder_source)
    end

    quartz_builder = @builder_source[
      /def build_quartz_double_sink\b(.*?)\n\s*# One profile for/m, 1
    ].to_s
    assert_match(
      /(?:quartz|acrylic).*?matte white|matte white.*?(?:quartz|acrylic)/mi,
      quartz_builder
    )

    # The minimums are stated in the project's display unit, not raw mm — the
    # dialog's own fields are in that unit. Pin the millimetre inputs and the
    # conversion, so the requirement cannot silently change.
    assert_includes @app,
                    '"Quartz double bowl needs at least a " + dmUnitLabel(800) + " wide × "'
    assert_includes @app, 'dmUnitLabel(570) + " deep cabinet."'
    assert_match(
      /normalizeSinkModel\(model\) === QUARTZ_DOUBLE_SINK_MODEL \? 800 : 600/,
      @app
    )
  end

  def test_sink_activation_builds_the_responsive_ceramic_sink_and_faucet
    assert_match(/<input id="optSink" type="checkbox">\s*Sink<\/label>/, @dialog)
    refute_includes @dialog, 'Add sink + faucet'
    assert_includes @dialog, 'Ceramic apron · responsive'
    assert_match(/build_sink\(model, ents, w, frame_d, sink_deck_z\) if sink/,
                 @builder_source)
    refute_match(/build_cabinet_faucet\(model, ents, w, frame_d, sink_deck_z\) if sink/,
                 @builder_source)

    sink_builder = @builder_source[
      /def build_sink\b(.*?)\n\s*def build_quartz_double_sink\b/m, 1
    ].to_s
    assert_match(/g\.name = 'Sink'/, sink_builder)
    assert_match(/build_apron_sink_body/, sink_builder)
    assert_match(/add_apron_sink_drain/, sink_builder)
    assert_match(/add_apron_overflow_cover/, sink_builder)
    assert_match(/add_sink_waste_trap/, sink_builder)
    assert_match(/add_sink_faucet\(model, ge, faucet_x, faucet_y, ztop\)/,
                 sink_builder)
    refute_match(/add_sink_silicone\(/, sink_builder)
    assert_match(/'sealant', 'sanitary_silicone_concealed_under_rim'/,
                 sink_builder)
    # ONE generic identity for every size. The old code branched and stamped a
    # real manufacturer and article number on the reference footprint, which
    # published a third-party trademark into the customer's model.
    assert_match(/'glazed_ceramic_apron_sink_with_faucet'/, sink_builder)
    assert_match(/'manufacturer', 'Custom'/, sink_builder)
    assert_match(/'parametric_variant', !nominal_size/, sink_builder)
    assert_match(/'White Glazed Ceramic'/, sink_builder)
    refute_match(/'article_number'/, sink_builder,
                 'a real article number must never be written into the model')
    refute_match(/'reference_product'/, sink_builder)
    refute_match(/build_realistic_sink_bowl/, sink_builder)
    refute_match(/build_quartz_monolithic/, sink_builder)

    assert_match(/APRON_OUTER_W\s*=\s*530\.0/, @builder_source)
    assert_match(/APRON_OUTER_D\s*=\s*470\.0/, @builder_source)
    assert_match(/APRON_OVERALL_H\s*=\s*200\.0/, @builder_source)
    assert_match(/APRON_BOWL_W\s*=\s*470\.0/, @builder_source)
    assert_match(/APRON_BOWL_D\s*=\s*400\.0/, @builder_source)
    assert_match(/APRON_BOWL_DEPTH\s*=\s*190\.0/, @builder_source)
    assert_match(/APRON_CUTOUT_W\s*=\s*515\.0/, @builder_source)
    assert_match(/APRON_CUTOUT_D\s*=\s*447\.0/, @builder_source)
    assert_match(/outer_width = width - 2\.0 \* APRON_SIDE_CLEARANCE/,
                 @builder_source)
    assert_match(/bowl_width = outer_width - 2\.0 \* APRON_BOWL_SIDE_RIM/,
                 @builder_source)
    assert_match(/cutout_width = outer_width - 2\.0 \* APRON_CUTOUT_SIDE_LIP/,
                 @builder_source)
    assert_match(/'outer_width', layout\['outer_width'\]/, sink_builder)
    assert_match(/'bowl_width', layout\['bowl_width'\]/, sink_builder)
    assert_match(/'cutout_width', layout\['cutout_width'\]/, sink_builder)
    assert_includes @app, 'sinkCabinetMeetsMinimumWidth(widthMm, sinkModelValue)'
    assert_includes @app,
                    '"Ceramic apron sink needs at least a " + dmUnitLabel(600) + " wide × "'

    countertop_path = @builder_source[
      /if builds_countertop\?\(spec, opts\)(.*?)build_sink\(model, ents/m, 1
    ].to_s
    assert_match(/cabinet_sink_cutout_profiles/, countertop_path)
    assert_match(/cabinet_faucet_mount_profile/, countertop_path)
  end

  def test_faucet_is_one_recolorable_hardware_envelope_in_section_exports
    assert_includes @main, 'FAUCET_FINISH_PART_NAMES'
    assert_match(/scope == 'hardware' && %w\[Faucet Tap\]\.include\?/, @main)
    assert_match(/paint_faucet_finish\(entity, mat\)/, @main)
    assert_match(/hinge\|mounting plate\|handle\|knob\|runner\|bracket\|faucet\|tap/, @exporter)
    assert_includes @exporter, '%w[Hinge Hinge\\ Plate Knob Handle Faucet Tap]'
  end

  def test_faucet_geometry_is_external_only
    gasket_builder = @builder_source[
      /def faucet_add_deck_gasket\b(.*?)\n\s*# Highly detailed external/m, 1
    ].to_s
    faucet_builder = @builder_source[
      /def add_sink_faucet\b(.*?)\n\s*def add_sink_waste_trap/m, 1
    ].to_s

    assert_match(/\[\[ztop, 24\.0\], \[ztop \+ 0\.8, 24\.0\]\]/,
                 gasket_builder)
    refute_match(/ztop\s*-/, gasket_builder)
    assert_match(/faucet_add_deck_gasket\(fe, cx, cy, ztop, dark\)/,
                 faucet_builder)
    assert_match(/'geometry_scope', 'above_worktop_only'/, faucet_builder)
    assert_match(/'mounting_hole_diameter', FAUCET_MOUNT_D/, faucet_builder)

    refute_includes @builder_source, 'def faucet_add_mounting'
    refute_includes @builder_source, 'Threaded Mounting Shank'
    refute_includes @builder_source, 'Mounting Washer'
    refute_includes @builder_source, 'Mounting Nut'
    refute_includes @builder_source, 'Braided Hose'
    refute_includes @builder_source, 'Supply Connector'
    refute_includes @builder_source, 'FAUCET_HOSE_DROP'
    refute_includes @builder_source, "'hose_drop'"
    refute_includes @builder_source, "'maximum_deck_thickness'"
    assert_match(/cabinet_faucet_mount_profile/, @builder_source)
  end

  def test_finish_scope_menu_is_limited_to_the_three_product_modes
    assert_equal %w[fronts_only fronts full], select_values(@dialog, 'matMode')
    assert_match /FINISH_SLOT_ORDER\s*=\s*%w\[full fronts fronts_only\]/, @main
    assert_match /function normalizedFinishScope\(scope\).*?"fronts_only"/m, @app
    assert_match /finish_slots:\s*filteredFinishSlots\(finishSlots\)/, @app
    assert_match /finishSlots\s*=\s*filteredFinishSlots\(/, @app
    assert_match /slots\s*=\s*normalized_finish_slots\(opts\[:finish_slots\]\)/, @main
  end

  def test_export_fields_have_write_and_settings_restore_paths
    ids = html_ids(@export_dialog)
    EXPORT_FIELDS.each do |key, (id, kind)|
      assert_includes ids, id, "missing export ##{id}"
      accessor = kind == :boolean ? 'checked' : 'value'
      assert_match /\b#{key}:\$\("#{id}"\)\.#{accessor}/, @export_app,
                   "#{key} is not emitted from ##{id}"
      restore_map = kind == :boolean ? 'checks' : 'ids'
      assert_match /var #{restore_map}=\{.*\b#{key}:"#{id}"/m, @export_app,
                   "#{key} is absent from export settings restore"
      assert_match /'#{key}'\s*=>/, @exporter, "#{key} has no exporter default"
    end
  end

  def test_export_scope_is_restored_with_project_settings
    assert_includes @export_app, 'var scopeRadio=o.scope==="selected"'
    assert_includes @export_app, '$("scopeAll")'
    assert_includes @export_app, 'scopeRadio.checked=true'
  end

  def test_export_image_format_and_logo_controls_are_wired
    %w[chooseLogoBtn clearLogoBtn].each { |id| assert_includes html_ids(@export_dialog), id }
    assert_match /\$\("imageFormat"\)\.addEventListener\("change"/, @export_app
    assert_match /\$\("imageQuality"\)\.disabled=.*imageFormat.*png/, @export_app
    assert_match /\$\("chooseLogoBtn"\)\.addEventListener.*kcs_export_brand_logo/m, @export_app
    assert_match /\$\("clearLogoBtn"\)\.addEventListener.*setBrandLogo\(""\)/m, @export_app
  end

  def test_fully_integrated_dishwasher_is_native_across_catalog_ui_and_exports
    preset = @main[
      /\{\s*key:\s*'base_600_dishwasher'.*?appliance_model:\s*'generic_dishwasher_598'\s*\}/m
    ]
    refute_nil preset
    assert_match(/category:\s*'Base'/, preset)
    assert_match(/width:\s*600/, preset)
    assert_match(/height:\s*880/, preset)
    assert_match(/depth:\s*619/, preset)
    assert_match(/front:\s*:built_in_dishwasher_598/, preset)
    refute_match(/fixed_dimensions:\s*true/, preset,
                 'the appliance is fixed, but its taller host may vary')

    %w[
      BUILT_IN_DISHWASHER_HOST_W_MM
      BUILT_IN_DISHWASHER_PRODUCT_W_MM
      BUILT_IN_DISHWASHER_PRODUCT_H_MM
      BUILT_IN_DISHWASHER_PRODUCT_D_MM
      BUILT_IN_DISHWASHER_OPENING_H_MM
      BUILT_IN_DISHWASHER_OPENING_D_MM
    ].each { |constant| assert_includes @app, constant }
    assert_includes @app,
                    '{ value: "built_in_dishwasher_598", label: "Fully integrated dishwasher" }'
    assert_includes @app,
                    'built_in_dishwasher_598: "fully integrated dishwasher"'
    assert_includes @app,
                    'entry.appliance_model = { id: "generic_dishwasher_598", version: 1 };'
    assert_includes read_utf8(FREEFORM_SCENE_PATH),
                    'entry.appliance_model = { id: "generic_dishwasher_598", version: 1 };'
    assert_includes @app,
                    'formatDimensionsMm([600, 580, 820]) +'
    assert_includes @app,
                    '" installation opening (W × D × H).";'
    assert_includes @app, 'if (front === "built_in_dishwasher_598") {'

    %w[
      BUILT_IN_DISHWASHER_598_WIDTH_MM
      BUILT_IN_DISHWASHER_598_HEIGHT_MM
      BUILT_IN_DISHWASHER_598_DEPTH_MM
      BUILT_IN_DISHWASHER_OPENING_WIDTH_MM
      BUILT_IN_DISHWASHER_OPENING_HEIGHT_MM
      BUILT_IN_DISHWASHER_OPENING_DEPTH_MM
    ].each { |constant| assert_includes @exporter, constant }
    assert_includes @exporter, 'def built_in_dishwasher_598_front_svg'
    assert_includes @exporter, 'def dxf_built_in_dishwasher_598_elevation'
    assert_includes @exporter, 'electrical + cold-water supply + drainage'
  end

  def test_built_in_bar_fridge_is_native_across_catalog_ui_and_exports
    preset = @main[
      /\{\s*key:\s*'base_600_bar_fridge'.*?capacity_l:\s*125\s*\}/m
    ]
    refute_nil preset
    assert_match(/category:\s*'Base'/, preset)
    assert_match(/catalog_category:\s*'Accessories'/, preset)
    assert_match(/width:\s*600/, preset)
    assert_match(/height:\s*880/, preset)
    assert_match(/depth:\s*619/, preset)
    assert_match(/front:\s*:under_counter_fridge/, preset)
    assert_match(/product_model:\s*'generic_built_in_bar_fridge_600'/, preset)

    %w[
      BAR_FRIDGE_HOST_W_MM
      BAR_FRIDGE_PRODUCT_W_MM
      BAR_FRIDGE_BODY_D_MM
      BAR_FRIDGE_OVERALL_D_MM
      BAR_FRIDGE_MIN_H_MM
      BAR_FRIDGE_MAX_H_MM
      BAR_FRIDGE_OPENING_D_MM
      BAR_FRIDGE_CAPACITY_L
    ].each { |constant| assert_includes @app, constant }
    assert_includes @app,
                    '{ value: "under_counter_fridge", label: "Built-in bar fridge" }'
    assert_includes @app, 'under_counter_fridge: "built-in bar fridge"'
    assert_includes @app, 'function barFridgeFront(front)'
    assert_includes @app,
                    'under_counter_fridge: { kind: "refrigeration", level: "base" }'
    assert_includes read_utf8(FREEFORM_SCENE_PATH),
                    'if (front === "under_counter_fridge")'
    replacement = @context_menu_contract['base_replacements'].find do |item|
      item['id'] == 'replacement.bar_fridge'
    end
    refute_nil replacement
    assert_equal true, replacement['hinge_reversible']
    assert_equal true, replacement['operable']

    %w[
      UNDER_COUNTER_FRIDGE_WIDTH_MM
      UNDER_COUNTER_FRIDGE_BODY_DEPTH_MM
      UNDER_COUNTER_FRIDGE_OVERALL_DEPTH_MM
      UNDER_COUNTER_FRIDGE_MIN_HEIGHT_MM
      UNDER_COUNTER_FRIDGE_MAX_HEIGHT_MM
      UNDER_COUNTER_FRIDGE_OPENING_WIDTH_MM
      UNDER_COUNTER_FRIDGE_OPENING_DEPTH_MM
    ].each { |constant| assert_includes @exporter, constant }
    assert_includes @exporter, 'def under_counter_fridge_front_svg'
    assert_includes @exporter, 'def dxf_under_counter_fridge_elevation'
    assert_includes @exporter, "'APPLIANCE_GLASS'"
    assert_includes @exporter, "'APPLIANCE_VENT'"
  end

  def test_waste_sorting_families_are_native_across_catalog_ui_and_exports
    pullout = @main[
      /\{\s*key:\s*'base_600_pullout_waste'.*?waste_model:\s*'generic_waste_sorting_40l'\s*\}/m
    ]
    under_sink = @main[
      /\{\s*key:\s*'base_600_under_sink_waste'.*?waste_model:\s*'generic_under_sink_waste_20l'\s*\}/m
    ]
    refute_nil pullout
    refute_nil under_sink
    [pullout, under_sink].each do |preset|
      assert_match(/category:\s*'Base'/, preset)
      assert_match(/width:\s*600/, preset)
      assert_match(/height:\s*880/, preset)
      assert_match(/depth:\s*619/, preset)
    end
    assert_match(/front:\s*:pullout_waste_sorting_600/, pullout)
    assert_match(/front:\s*:under_sink_waste_sorting_600/, under_sink)

    %w[
      WASTE_SORTING_HOST_W_MM
      WASTE_SORTING_MIN_TOTAL_H_MM
      UNDER_SINK_WASTE_MIN_TOTAL_H_MM
      UNDER_SINK_WASTE_MIN_BODY_H_MM
      WASTE_SORTING_MIN_CARCASS_D_MM
      WASTE_SORTING_40L_CARRIER_W_MM
      WASTE_SORTING_40L_CARRIER_D_MM
      WASTE_SORTING_20L_CARRIER_W_MM
      WASTE_SORTING_20L_CARRIER_D_MM
    ].each { |constant| assert_includes @app, constant }
    assert_includes @app, 'var WASTE_SORTING_MIN_CARCASS_D_MM = 578;'
    assert_includes @app,
                    '{ value: "waste", label: "Pull-out waste sorting" }'
    assert_includes @app,
                    'module.waste_model = { id: "generic_under_sink_waste_20l", version: 1 };'
    assert_includes @app, 'waste_model: module.waste_model'
    assert_includes @app,
                    'if (swap.waste_model) entry.waste_model = swap.waste_model;'

    scene = read_utf8(FREEFORM_SCENE_PATH)
    assert_includes scene,
                    'entry.waste_model = { id: "generic_waste_sorting_40l", version: 1 };'
    assert_includes scene,
                    'entry.waste_model = { id: "generic_under_sink_waste_20l", version: 1 };'
    assert_includes @exporter, 'def waste_sorting_front_svg'
    assert_includes @exporter, 'def dxf_waste_sorting_elevation'
    assert_includes @exporter, 'UNDER_SINK_WASTE_REAR_SERVICE_MM'
    assert_includes @exporter,
                    'UNDER_SINK_WASTE_SORTING_MIN_HOST_HEIGHT_MM = 710.0'
    assert_includes @exporter,
                    'UNDER_SINK_WASTE_SORTING_MIN_BODY_HEIGHT_MM = 630.0'
    assert_includes @exporter, 'rear service zone clear for supply'
  end

  def test_freestanding_fridge_is_a_fixed_catalog_product
    preset = @main[
      /\{\s*key:\s*'appliance_freestanding_fridge_836'.*?capacity_l:\s*496\s*\}/m
    ]
    refute_nil preset
    assert_match(/category:\s*'Accessories'/, preset)
    assert_match(/width:\s*836/, preset)
    assert_match(/height:\s*1780/, preset)
    assert_match(/depth:\s*702/, preset)
    assert_match(/front:\s*:freestanding_fridge_836/, preset)
    assert_match(/fixed_dimensions:\s*true/, preset)
    # Pinned to the Builder constant so the catalog code and the code stamped
    # into the model cannot drift apart again.
    assert_match(
      /product_model:\s*'#{Regexp.escape(KitchenCrafter::Builder::FREESTANDING_FRIDGE_836_MODEL)}'/,
      preset
    )
    assert_includes @main,
                    "'freestanding_fridge_836' => 'Freestanding refrigerator'"

    assert_includes @app,
                    'freestanding_fridge_836: { w: 836, h: 1780, d: 702, fixed: true }'
    assert_includes @app, 'field.readOnly = fixedProduct;'
    assert_includes @app,
                    'field.setAttribute("aria-readonly", fixedProduct ? "true" : "false");'
    assert_operator @app.scan('spec.width = 836;').length, :>=, 2
    assert_operator @app.scan('spec.height = 1780;').length, :>=, 2
    assert_operator @app.scan('spec.depth = 702;').length, :>=, 2
  end

  def test_top_freezer_700_is_a_fixed_catalog_product
    preset = @main[
      /\{\s*key:\s*'appliance_top_freezer_700'.*?capacity_l:\s*460\s*\}/m
    ]
    refute_nil preset
    assert_match(/width:\s*700/, preset)
    assert_match(/height:\s*1845/, preset)
    assert_match(/depth:\s*725/, preset)
    assert_match(/front:\s*:freestanding_fridge_top_freezer_700/, preset)
    assert_match(/product_model:\s*'460 L Top-Freezer Refrigerator'/, preset)
    refute_match(/capacity_cu_ft|\bLG\b|ThinQ|dispenser/i, preset)
    assert_includes @app,
                    'freestanding_fridge_top_freezer_700: { w: 700, h: 1845, d: 725, fixed: true }'
    assert_includes @app,
                    'cavity.textContent = "460 L · top freezer · " + formatAxesMm([700, 1845, 725], ["W", "H", "D"]);'
    refute_match(/460 L · inverter compressor/, @app)
    assert_includes @exporter, 'freestanding_fridge_top_freezer_700_front_svg'
    assert_includes @exporter, 'dxf_freestanding_fridge_top_freezer_700_elevation'
  end

  def test_freestanding_dual_fuel_cooker_is_native_across_catalog_ui_and_exports
    preset = @main[
      /\{\s*key:\s*'appliance_freestanding_cooker_600'.*?capacity_l:\s*81\s*\}/m
    ]
    refute_nil preset
    assert_match(/category:\s*'Accessories'/, preset)
    assert_match(/width:\s*600/, preset)
    assert_match(/height:\s*900/, preset)
    assert_match(/depth:\s*600/, preset)
    assert_match(/front:\s*:freestanding_cooker_600/, preset)
    assert_match(/fixed_dimensions:\s*true/, preset)
    assert_match(
      /product_model:\s*'#{Regexp.escape(KitchenCrafter::Builder::FREESTANDING_COOKER_600_MODEL)}'/,
      preset
    )
    assert_includes @main,
                    "'freestanding_cooker_600' => 'Freestanding cooker'"

    assert_includes @app,
                    'freestanding_cooker_600: { w: 600, h: 900, d: 600, fixed: true }'
    assert_includes @app,
                    'formatAxesMm([600, 600, 900], ["W", "D", "H"]) + " nominal body · " + formatLengthMm(916) + " highest point"'
    assert_operator @app.scan('spec.width = 600;').length, :>=, 2
    assert_operator @app.scan('spec.height = 900;').length, :>=, 2
    assert_operator @app.scan('spec.depth = 600;').length, :>=, 2
    assert_includes @app,
                    'freestanding_cooker_600: { kind: "oven", level: "base" }'
    scene = read_utf8(FREEFORM_SCENE_PATH)
    assert_includes scene,
                    'freestanding_cooker_600: { kind: "oven", level: "base" }'

    card = @app[
      /if \(front === "freestanding_cooker_600"\) \{(.*?)\n\s*\/\/ Vertical\/horizontal panels/m,
      1
    ].to_s
    assert_includes card, '[92, 158, 442, 508]'
    assert_includes card, 'var screenX = fcx + 204 * fcs'
    assert_includes card, 'var rackLine = 0; rackLine < 5'
    assert_includes card, '[28, 288, 312, 572]'

    %w[
      freestanding_cooker_600_block
      freestanding_cooker_600_front_svg
      freestanding_cooker_600_side_svg
      freestanding_cooker_600_plan_svg
      freestanding_cooker_600_plan_segments
      freestanding_cooker_600_plan_overlay
      dxf_freestanding_cooker_600_elevation
    ].each do |method|
      assert_includes @exporter, "def #{method}"
    end
    assert_includes @exporter, 'FREESTANDING_COOKER_600_RENDERED_HEIGHT_MM = 916.0'
    assert_includes @exporter, 'body_x = x + 58.0 * scale'
    assert_includes @exporter, 'body_x - 42.0 * scale'
    assert_includes @exporter, "'APPLIANCE_COOKTOP'"
    assert_includes @exporter, "'APPLIANCE_HANDLE'"
    assert_includes @exporter, "'APPLIANCE_CONTROLS'"

    refute_match(/\b(?:EVE|ORLY|HomePro|888132600112)\b/i,
                 @builder_source + @main,
                 'third-party identity belongs in README provenance only')
  end

  def test_freestanding_washing_machine_is_catalog_draggable_and_replaceable
    preset = @main[
      /\{\s*key:\s*'appliance_freestanding_washing_machine_600'.*?capacity_l:\s*68\.6\s*\}/m
    ]
    refute_nil preset
    assert_match(/category:\s*'Accessories'/, preset)
    assert_match(/width:\s*600/, preset)
    assert_match(/height:\s*850/, preset)
    assert_match(/depth:\s*659/, preset)
    assert_match(/front:\s*:freestanding_washing_machine_600/, preset)
    assert_match(/fixed_dimensions:\s*true/, preset)
    assert_match(/capacity_kg:\s*10/, preset)
    assert_match(
      /product_model:\s*'#{Regexp.escape(KitchenCrafter::Builder::FREESTANDING_WASHING_MACHINE_600_MODEL)}'/,
      preset
    )
    assert_equal 'generic_washer_600_10kg',
                 KitchenCrafter::Builder::FREESTANDING_WASHING_MACHINE_600_MODEL
    assert_includes @main,
                    "'freestanding_washing_machine_600' => 'Freestanding washing machine'"
    assert_includes @main, "'capacity_kg' => p[:capacity_kg]"

    assert_includes @app,
                    'freestanding_washing_machine_600: { w: 600, h: 850, d: 659, fixed: true }'
    assert_includes @app,
                    'freestanding_washing_machine_600: { kind: "laundry", level: "base" }'
    assert_operator @app.scan('spec.height = 850;').length, :>=, 2
    assert_operator @app.scan('spec.depth = 659;').length, :>=, 2
    assert_includes @app, 'function dmCanReplaceWithFreestandingWashingMachine(entry)'
    assert_includes @app, 'function dmApplyFreestandingWashingMachine(entry)'
    assert_includes @app, 'function dmReplaceWithFreestandingWashingMachine(id)'
    replacement = @context_menu_contract['base_replacements'].detect do |item|
      item['front'] == 'freestanding_washing_machine_600'
    end
    refute_nil replacement
    assert_equal true, replacement['toggle']
    assert_equal 'host_snapshot', replacement['restore']
    assert_equal 600, replacement.dig('requirements', 'required_width_mm')
    assert_equal 850, replacement.dig('activate', 'height_mm')
    assert_equal 659, replacement.dig('activate', 'depth_mm')
    assert_includes @app, '(contract.base_replacements || []).forEach(function (replacement)'
    assert_includes @app, 'adapter.applyProduct(replacement,'

    scene = read_utf8(FREEFORM_SCENE_PATH)
    assert_includes scene,
                    'freestanding_washing_machine_600: { kind: "laundry", level: "base" }'
    assert_includes scene, 'entry.height_mm = 850;'
    assert_includes scene, 'entry.depth_mm = 659;'

    assert @context_menu_contract['base_replacements'].any? { |item|
      item['front'] == 'freestanding_washing_machine_600' &&
        item['label'] == '10 kg washing machine'
    }, 'the shared menu contract lost the washing-machine replacement'
    assert_includes @native_context, "contract_items('base_replacements')"
    assert_includes @native_context,
                    'def can_replace_with_freestanding_washing_machine?'
    assert_includes @native_context, 'def apply_freestanding_washing_machine'

    card = @app[
      /if \(front === "freestanding_washing_machine_600"\) \{(.*?)\n\s*\/\/ Fixed 600 mm freestanding cooker/m,
      1
    ].to_s
    assert_includes card, 'var wmDoorX = wmx + 300 * wms'
    assert_includes card, '166 * wms, 51 * wms'
    assert_includes card, 'wmDoorY = wmy + 375 * wms'
    assert_includes card, 'Math.max(12, 184 * wms)'
    assert_includes card, 'Math.max(10, 158 * wms)'
    assert_includes card, 'wmx + 506 * wms, wmy + 756 * wms'

    %w[manufacturer article_number retailer_sku source_url product_url].each do |key|
      refute_match(/#{key}\s*:/, preset,
                   "washer preset must not expose external identity key #{key}")
    end
  end

  def test_exterior_wall_hood_replaces_a_complete_wall_cabinet_everywhere
    preset = @main[
      /\{\s*key:\s*'wall_mounted_hood_598'.*?chimney_depth:\s*169\s*\}/m
    ]
    refute_nil preset
    assert_match(/category:\s*'Wall'/, preset)
    assert_match(/catalog_category:\s*'Accessories'/, preset)
    assert_match(/width:\s*600/, preset)
    assert_match(/height:\s*630/, preset)
    assert_match(/depth:\s*471/, preset)
    assert_match(/front:\s*:wall_mounted_hood_598/, preset)
    assert_match(/fixed_dimensions:\s*true/, preset)
    assert_match(/appliance_width:\s*598/, preset)
    assert_match(
      /product_model:\s*'#{Regexp.escape(KitchenCrafter::Builder::WALL_MOUNTED_HOOD_598_MODEL)}'/,
      preset
    )
    assert_includes @main,
                    '"#{display_length(598)} stainless wall-mounted extractor hood"'

    assert_includes @app, 'function wallMountedHoodFront(front)'
    assert_includes @app, 'var WALL_APPLIANCE_DEFAULTS = {'
    assert_includes @app,
                    'wall_mounted_hood_598: { w: 600, h: 630, d: 471, fixed: true }'
    assert_includes @app, 'cHLbl.textContent = "Installed hood height";'
    assert_includes @app, '"Overall hood depth"'
    assert_includes @app,
                    '{ value: "wall_mounted_hood_598", label: function () { return "Exterior stainless hood · " + formatLengthMm(598); } }'
    assert_includes @app,
                    '"Exterior hood · exact " + formatAxesMm([598, 471], ["W", "D"]) + " appliance · " + formatRangeMm(630, 995) + " exhaust height · " + formatLengthMm(600) + " planning slot"'
    assert_includes @app,
                    'wall_mounted_hood_598: { kind: "hood", level: "wall" }'
    assert_includes @app, 'var cat = c.build_category || c.category || "Base";'
    assert_includes @app, 'category: c.build_category || c.category,'
    assert_includes @app, 'function dmCanReplaceWithWallMountedHood(entry)'
    assert_includes @app, 'function dmApplyWallMountedHood(entry)'
    assert_includes @app, 'function dmReplaceWithWallMountedHood(id)'
    hood = @context_menu_contract['wall_hoods'].detect do |item|
      item['front'] == 'wall_mounted_hood_598'
    end
    refute_nil hood
    assert_equal true, hood['toggle']
    assert_equal 'host_snapshot', hood['restore']
    assert_equal 600, hood.dig('requirements', 'required_width_mm')
    assert_equal 630, hood.dig('activate', 'height_mm')
    assert_equal 471, hood.dig('activate', 'depth_mm')
    assert_includes @app, '(contract.wall_hoods || []).forEach(function (hood)'
    assert_includes @app, 'adapter.applyProduct(hood,'
    assert_includes @app, 'function ffWallModuleElevation(scene, run, entry)'
    assert_includes @app, 'return Math.max(mount, worktopTop + 650);'

    scene = read_utf8(FREEFORM_SCENE_PATH)
    assert_includes scene,
                    'wall_mounted_hood_598: { kind: "hood", level: "wall" }'
    assert_includes scene, 'entry.height_mm = 630;'
    assert_includes scene, 'entry.depth_mm = 471;'

    card = @app[
      /if \(front === "wall_mounted_hood_598"\) \{(.*?)\n\s*\/\/ Inset sinks/m,
      1
    ].to_s
    assert_includes @app, '167 mm telescopic chimney'
    assert_includes card, 'var whCanopyTop = whBottom - 205 * whs;'
    assert_includes card, '236 * whs'

    %w[
      wall_mounted_hood_598_block
      wall_mounted_hood_598_front_svg
      wall_mounted_hood_598_side_svg
      wall_mounted_hood_598_plan_svg
      wall_mounted_hood_598_plan_segments
      wall_mounted_hood_598_plan_overlay
      dxf_wall_mounted_hood_598_elevation
    ].each do |method|
      assert_includes @exporter, "def #{method}"
    end
    assert_includes @exporter,
                    'WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM = 167.0'
    assert_includes @exporter,
                    'WALL_MOUNTED_HOOD_598_CHIMNEY_DEPTH_MM = 169.0'
    assert_includes @exporter, "'APPLIANCE_CANOPY'"
    assert_includes @exporter, "'APPLIANCE_CHIMNEY'"
    assert_includes @exporter,
                    '220 V / 118 W; use Ø150 exhaust where possible; keep underside 650 mm minimum above gas hob'

    refute_match(/\b(?:IKEA|RYTMISK|50508954)\b/i,
                 @builder_source + @main + @app + @exporter,
                 'third-party identity belongs in README provenance only')
  end

  def test_combi_microwave_is_a_fixed_neutral_product_with_card_art
    preset = @main[
      /\{\s*key:\s*'built_in_combi_microwave_595'.*?capacity_l:\s*44\s*\},/m
    ]
    refute_nil preset
    assert_match(/category:\s*'Accessories'/, preset)
    assert_match(/width:\s*595/, preset)
    assert_match(/height:\s*455/, preset)
    assert_match(/depth:\s*568/, preset)
    assert_match(/front:\s*:built_in_combi_microwave_595/, preset)
    assert_match(/fixed_dimensions:\s*true/, preset)
    refute_match(/product_model:/, preset)
    refute_match(/manufacturer:/, preset)
    refute_match(/product_line:/, preset)
    refute_match(/retailer_sku:/, preset)

    assert_includes @app, 'var COMBI_MICROWAVE_595_W_MM = 595;'
    assert_includes @app, 'var COMBI_MICROWAVE_595_H_MM = 455;'
    assert_includes @app, 'var COMBI_MICROWAVE_595_D_MM = 568;'
    assert_includes @app,
                    'built_in_combi_microwave_595: { w: COMBI_MICROWAVE_595_W_MM, h: COMBI_MICROWAVE_595_H_MM, d: COMBI_MICROWAVE_595_D_MM, fixed: true }'
    assert_operator @app.scan('spec.front === "built_in_combi_microwave_595"').length, :>=, 2
    assert_includes @app, 'field.readOnly = fixedProduct;'

    fallback = @app[
      /if \(front === "built_in_combi_microwave_595"\) \{(.*?)\n\s*\/\/ Vertical\/horizontal panels/m,
      1
    ].to_s
    assert_includes fallback, 'var topCapH = 17 * cms, displayStripH = 26 * cms;'
    assert_includes fallback, 'var controlBandH = 56 * cms, coolingH = 11 * cms;'
    assert_includes fallback, 'var displayW = 99 * cms, displayH = 16 * cms;'
    assert_includes fallback, '[172, 423].forEach(function (knobX) {'
    assert_includes fallback, 'for (var buttonIndex = 0; buttonIndex < 6; buttonIndex++) {'
    assert_includes fallback, 'var combiHandleX = cmx + 68.5 * cms, combiHandleY = cmy + 133 * cms;'
    assert_includes fallback, 'var combiHandleW = 458 * cms;'
    assert_includes fallback, 'var windowX = cmx + 105 * cms;'
    assert_includes fallback, 'var windowY = cmy + 207 * cms;'
    assert_includes fallback, 'var windowW = 385 * cms;'
    assert_includes fallback, 'var windowH = 148 * cms;'
    refute_includes fallback, 'KCS</text>'

    # Scandi is the official shipped style. Smooth and Shaker intentionally
    # remain on the style-aware SVG fallback until the user runs Generate Card
    # Images; generated PNGs are stored outside the extension package.
    assert Dir.exist?(THUMBS_DIR), 'the package should include Scandi card art'
    shipped = Dir.glob(File.join(THUMBS_DIR, '*__*.png'))
    refute_empty shipped
    assert shipped.all? { |path| File.basename(path).end_with?('__scandi.png') },
           'only Scandi card art should ship by default'
  end

  def test_combi_microwave_is_selectable_inside_an_oven_housing
    ids = html_ids(@dialog)
    %w[dmInspApplianceWrap dmInspAppliance].each { |id| assert_includes ids, id }
    assert_includes @dialog, 'value="generic_oven_600">Standard built-in oven'
    assert_includes @dialog,
                    'value="built_in_combi_microwave_595">Built-In 44 L combi microwave'
    assert_includes @app, 'var DM_DEFAULT_OVEN_MODEL = "generic_oven_600";'
    assert_includes @app,
                    'var LEGACY_COMBI_MICROWAVE_595_MODEL_ID = "generic_combi_microwave_595";'
    assert_includes @app,
                    'return value === LEGACY_COMBI_MICROWAVE_595_MODEL_ID ? COMBI_MICROWAVE_595_MODEL_ID : value;'
    assert_includes @app, 'function dmCanSelectOven(entry)'
    assert_includes @app, 'entry.front === "oven_housing"'
    assert_includes @app, '(entry.level === "base" || entry.level === "tall")'
    assert_includes @app, 'target.appliance_model = dmOvenModelReference('
    assert_includes @app, 'product.id, "module_override"'
    assert_includes @app, 'autoMarkManual(false, "local")'
    assert_includes @app, 'var localOnly = scope === "wall" || scope === "local";'
    assert_includes @app, 'if (localOnly) invalidateAutoPlan();'
    assert_includes @app, 'if (localOnly) return;'
    assert_includes @app, 'appliance_model: module.appliance_model'
    combi = @context_menu_contract['ovens'].detect do |item|
      item['model'] == 'built_in_combi_microwave_595'
    end
    refute_nil combi
    assert_equal false, combi['toggle']
    assert_equal %w[base tall], combi.dig('requirements', 'levels')
    assert_equal ['oven_housing'], combi.dig('requirements', 'fronts')
    assert_equal 600, combi.dig('requirements', 'required_width_mm')
    assert_equal 'appliance_model', combi.dig('model_reference', 'field')
    assert_equal 'module_override', combi.dig('model_reference', 'source')
    assert_includes @app, '(contract.ovens || []).forEach(function (oven)'
    assert_includes @app, 'adapter.applyProduct(oven, true)'
    assert_includes @app, 'if (front === "oven_housing") {'
    assert_includes @app, 'else if (front === "oven_micro") {'

    scene = read_utf8(FREEFORM_SCENE_PATH)
    assert_includes scene,
                    'if (front === "oven_housing") entry.appliance_model = ovenModelReference(card && card.appliance_model);'
    refute_includes scene,
                    'if (front === "oven_micro") entry.appliance_model',
                    'the oven/microwave stack must not acquire the single-appliance selector'
  end

  def test_freestanding_refrigerator_facade_contract_matches_ui_svg_and_dxf
    card = @app[
      /if \(front === "freestanding_fridge_836"\) \{(.*?)\n\s*\/\/ Vertical\/horizontal panels/m,
      1
    ].to_s
    front_svg = @exporter[
      /def freestanding_fridge_836_front_svg\b(.*?)\n\s*def freestanding_fridge_836_side_svg/m,
      1
    ].to_s
    dxf = @exporter[
      /def dxf_freestanding_fridge_836_elevation\b(.*?)\n\s*# An Island root/m,
      1
    ].to_s

    assert_includes card, 'var upperY = fy + 12 * fs;'
    assert_includes card, 'var upperH = 936 * fs;'
    assert_includes card, 'var railY = fy + 948 * fs;'
    assert_includes card, 'var lowerY = fy + 980 * fs;'
    assert_includes card, 'var lowerH = 768 * fs;'
    assert_includes card, 'var dispX = fx + 455 * fs;'
    assert_includes card, 'var dispY = fy + 206 * fs;'
    assert_includes card, '44 * fs'
    assert_includes card, '226 * fs'

    %w[
      FREESTANDING_FRIDGE_836_CENTER_GAP_MM
      FREESTANDING_FRIDGE_836_LOWER_DOOR_Z_MM
      FREESTANDING_FRIDGE_836_LOWER_DOOR_HEIGHT_MM
      FREESTANDING_FRIDGE_836_UPPER_DOOR_Z_MM
      FREESTANDING_FRIDGE_836_UPPER_DOOR_HEIGHT_MM
      FREESTANDING_FRIDGE_836_DISPLAY_X_MM
      FREESTANDING_FRIDGE_836_DISPLAY_Z_MM
      FREESTANDING_FRIDGE_836_DISPLAY_WIDTH_MM
      FREESTANDING_FRIDGE_836_DISPLAY_HEIGHT_MM
    ].each do |constant|
      assert_includes front_svg, constant
      assert_includes dxf, constant
    end
    assert_includes dxf, "'APPLIANCE_DOORS'"
    assert_includes dxf, "'APPLIANCE_DISPLAY'"
    assert_includes dxf, "'APPLIANCE_FEET'"
  end

  def test_freestanding_refrigerator_product_data_satisfies_export_qa_notes
    notes = @exporter[
      /def cabinet_has_notes\?\(spec\)(.*?)\n\s*end/m,
      1
    ].to_s

    assert_includes notes, "spec['source_url']"
    assert_includes notes, "spec['product_model']"
    assert_includes @exporter,
                    'Freestanding refrigerator items must remain 836 x 1780 x 702 mm'
  end

  # --- Third-party brand names ----------------------------------------------
  # No third-party identity is permitted in shipped source. This test file lives
  # outside the shipped folder, so the audit vocabulary is safe to keep here.
  # This test file lives outside the shipped folder, so naming prohibited tokens
  # here is safe.
  BRAND_TOKENS = %w[
    IKEA UNDERVERK HAVSEN LILLVIKEN VOXTORP METOD SEKTION MAXIMERA
    MATALSKARE ENERYDA BAGGANAS WESTINGHOUSE WQE4900AA
    HAFELE SAVIO PEMCO ELECTROLUX
    BOONTHAVORN EECO HDW-614BI HH-783GGA MELLOW ORLY
  ] + ['ABI INTERIORS'].freeze
  BRAND_PATTERN = Regexp.new(
    "\\b(?:#{BRAND_TOKENS.map { |token| Regexp.escape(token) }.join('|')})\\b",
    Regexp::IGNORECASE
  ).freeze

  SHIPPED_GLOB = File.join(ROOT, 'kitchen_crafter', '**',
                           '*.{rb,js,html,css,json}').freeze

  def test_no_unapproved_third_party_brand_name_ships_in_the_plugin
    offenders = []
    Dir[SHIPPED_GLOB].each do |path|
      File.readlines(path, encoding: 'UTF-8').each_with_index do |line, index|
        next unless line =~ BRAND_PATTERN

        offenders << "#{path.sub(ROOT + '/', '')}:#{index + 1}: #{line.strip}"
      end
    end

    assert_empty offenders,
                 "third-party brand name in shipped source:\n" + offenders.join("\n")
  end

  def test_no_third_party_product_identity_is_stamped_into_the_model
    refute_nil @builder_source, 'builder source must be loaded for this guard to mean anything'
    refute_match(/'hood_manufacturer'\s*=>/, @builder_source,
                 'a hood manufacturer must not be written into the customer model')
    refute_match(/'hood_product_model'\s*=>/, @builder_source,
                 'a hood product model must not be written into the customer model')
    refute_match(/'hood_article_number'\s*=>/, @builder_source,
                 'a hood article number must not be written into the customer model')
    refute_match(/'hood_source_url'\s*=>/, @builder_source,
                 'a hood source URL must not be written into the customer model')
    microwave_attrs = @builder_source[
      /def built_in_combi_microwave_595_attributes\b(.*?)\n\s*end/m, 1
    ].to_s
    %w[manufacturer product_line article_number retailer_sku product_url
       manufacturer_catalog_url product_model].each do |key|
      refute_match(/'#{key}'\s*=>/, microwave_attrs,
                   "microwave identity key #{key} must stay out of the model")
    end
    refute_match(/(?:Häfele|SAVIO|Pemco|ABI Interiors)/i,
                 @builder_source,
                 'third-party product names must stay out of builder source')
    refute_match(/'product_sku'\s*=>/, @builder_source,
                 'a third-party SKU must not be written into the customer model')
    refute_match(/'gtin'\s*=>/, @builder_source,
                 'a third-party GTIN barcode must not be written into the customer model')
  end

  def test_managed_auto_finish_updates_keep_the_authoritative_recipe
    assert_match(
      /if LayoutBuilder\.managed_root_settings\?\(s\)\s+update_auto_finish_selection/m,
      @main
    )
    assert_includes @main, 'recipe = LayoutBuilder.recipe_from_settings(settings)'
    assert_match(
      /old_definition = LayoutBuilder\.isolate_selected_root_definition\(instance, false\).*?definition = LayoutBuilder\.rebuild_in_place\(\s*model, old_definition/m,
      @main
    )
    update = @main[/def self\.update_settings_selection\b.*?(?=\n    def self\.)/m].to_s
    assert_includes update, 'managed_updated = true'
    assert_includes update, 'load_selection if managed_updated && @dialog'
  end

  def test_custom_update_never_rebuilds_recipe_managed_roots
    update = @main[/def self\.update_selection\b.*?(?=\n    def self\.)/m].to_s
    refute_empty update
    assert_includes update, 'IslandBuilder.island_settings?(settings)'
    assert_includes update, 'LayoutBuilder.managed_root_settings?(settings)'
    assert_includes update, 'FreeformBuilder.managed_root_settings?(settings)'
    managed_check = update.index('managed = IslandBuilder.island_settings?')
    rebuild = update.index('Builder.rebuild(')
    assert_operator managed_check, :<, rebuild
    assert_includes update, 'skipped_managed += 1'
    assert_includes update, 'skipped #{skipped_managed} recipe-managed kitchen(s)'
  end

  def test_direct_managed_updates_isolate_copies_and_reselect_replacements
    auto = @main[/def self\.update_auto_layout\b.*?(?=\n    def self\.)/m].to_s
    freeform = @main[/def self\.update_freeform_scene\b.*?(?=\n    def self\.)/m].to_s
    refute_empty auto
    refute_empty freeform

    [auto, freeform].each do |source|
      assert_includes source,
                      'old_definition = LayoutBuilder.isolate_selected_root_definition(target, false)'
      assert_match(/rebuild_in_place\(.*?old_definition/m, source)
      assert_includes source, 'select_managed_replacement(model, target, defn)'
    end
    selection = @main[/def self\.select_managed_replacement\b.*?(?=\n    def self\.)/m].to_s
    assert_includes selection, 'NativeContextMenu.transfer_host_restores(old_root, replacement)'
    assert_includes selection, 'model.selection.add(replacement)'
  end

  def test_freeform_finish_update_matches_auto_copy_and_as_is_safety
    freeform = @main[
      /def self\.update_freeform_finish_selection\b.*?(?=\n    def self\.)/m
    ].to_s
    refute_empty freeform
    assert_includes freeform, 'finish_options_for_existing('
    assert_includes freeform, 'capture_native_texture_overrides(instance)'
    assert_includes freeform,
                    'restore_native_texture_overrides(replacement, native_textures)'
    assert_includes freeform,
                    'old_definition = LayoutBuilder.isolate_selected_root_definition(instance, false)'
    assert_match(/FreeformBuilder\.rebuild_in_place\(\s*model, old_definition/m,
                 freeform)
    assert_includes freeform,
                    'NativeContextMenu.transfer_host_restores(instance, replacement)'
  end

  def test_definition_edit_callbacks_close_active_context_before_mutation
    %w[update_auto_layout update_freeform_scene update_selection recolor_selection].each do |name|
      body = @main[/def self\.#{name}\b.*?(?=\n    def self\.)/m].to_s
      refute_empty body, "missing #{name}"
      close_at = body.index('close_active_contexts(model)')
      operation_at = body.index('model.start_operation')
      refute_nil close_at, "#{name} leaves a nested edit context open"
      refute_nil operation_at, "#{name} does not start an operation"
      assert_operator close_at, :<, operation_at,
                      "#{name} starts editing before closing the context"
    end
  end

  def test_configurator_custom_rows_round_trip_through_the_custom_editor
    assert_includes @app, 'entry.rows = card.rows.map(function (row) {'
    assert_includes @app, '_rows = entry.rows.map(function (row) {'
    assert_includes @app, 'entry.rows = editedSpec.rows;'
    assert_includes @app, 'rows: module.rows,'
    assert_match(
      /\(spec\.front === "custom" \|\| spec\.front === "display"\).*?_rows\.length > 0/,
      @app
    )
  end

  def test_legacy_manual_run_resize_is_hidden_from_line_based_settings
    assert_includes @app, 'function lockAutoPlanningControls(locked) {'
    assert_includes @app, 'lockAutoPlanningControls(!!_autoState.manual);'
    assert_includes @app, 'function autoManualLengthControl(control) {'
    assert_includes @app, 'function autoApplyManualRunLength(input) {'
    assert_includes @app, 'var resized = dmResizeRun(recipe, run.id, requested);'
    assert_includes @app, 'if (autoManualLengthControl(input)) autoApplyManualRunLength(input);'
    refute_includes @dialog,
                    'Existing run lengths remain resizable; layout topology and recommendation controls stay locked'
    assert_match(/<div class="native-settings-compat"[^>]*>.*?id="autoRunLength".*?<\/div>/m,
                 @dialog)
    assert_includes @dialog, 'Start by selecting room lines'
    assert_includes @dialog, 'Lengths are measured from your selected lines.'
    assert_includes @dialog, 'Up/Down flips the line direction.'
  end

  private

  def html_ids(source)
    source.scan(/\bid\s*=\s*["']([^"']+)["']/).flatten
  end

  def assert_unique_ids(source, label)
    ids = html_ids(source)
    duplicates = ids.group_by(&:itself).select { |_id, entries| entries.length > 1 }.keys
    assert_empty duplicates, "duplicate IDs in #{label}: #{duplicates.join(', ')}"
  end

  def select_values(source, id)
    body = source[/<select\b[^>]*\bid="#{Regexp.escape(id)}"[^>]*>(.*?)<\/select>/m, 1]
    refute_nil body, "missing select ##{id}"
    body.scan(/<option\b[^>]*\bvalue="([^"]+)"/).flatten
  end

  def assert_input_bounds(id, minimum, maximum)
    tag = @dialog[/<input\b[^>]*\bid="#{Regexp.escape(id)}"[^>]*>/]
    refute_nil tag, "missing input ##{id}"
    assert_equal minimum.to_f, tag[/\bmin="([^"]+)"/, 1].to_f, "##{id} minimum"
    assert_equal maximum.to_f, tag[/\bmax="([^"]+)"/, 1].to_f, "##{id} maximum"
  end

  def extended_option_keys
    body = @main[/EXTENDED_OPTION_KEYS\s*=\s*%i\[(.*?)\]\.freeze/m, 1]
    refute_nil body, 'missing EXTENDED_OPTION_KEYS'
    body.scan(/[a-z_]+/)
  end

end

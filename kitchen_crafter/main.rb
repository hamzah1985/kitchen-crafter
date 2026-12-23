# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter — SketchUp Extension.

require 'sketchup'
require 'json'
require 'fileutils'
require 'tmpdir'
require 'digest/sha2'
require 'tempfile'
require 'zlib'
Sketchup.require 'kitchen_crafter/mesh_preview'
Sketchup.require 'kitchen_crafter/line_preview'
# Builder must load BEFORE this file's module body runs: the cabinet catalog
# below references Builder::ME188_PROFILE / ME188_PRODUCT_MODEL at load time.
# (It is required again further down; Sketchup.require is idempotent.)
Sketchup.require 'kitchen_crafter/builder'
Sketchup.require 'kitchen_crafter/user_data'
Sketchup.require 'kitchen_crafter/units'

module KitchenCrafter
  module Main
    DIALOG_TITLE = 'Kitchen Crafter'.freeze
    VIEWER_SIDE_WIDTH = 400
    VIEWER_SIDE_MIN = 280
    CONFIG_FILE_SCHEMA = 'kcs.configurator_config'.freeze
    CONFIG_FILE_VERSION = 1
    MAX_CONFIG_FILE_BYTES = 25 * 1024 * 1024
    FINISH_COLOR_PATTERN = /\A#[0-9a-fA-F]{6}\z/.freeze
    FINISH_TEXTURE_URI_PATTERN = /\Adata:image\/(?:png|jpeg|bmp);base64,[A-Za-z0-9+\/]+={0,2}\z/i.freeze
    EXTERNAL_URL_PATTERN = %r{\Ahttps?://[^\s<>"']+\z}i.freeze
    MAX_FINISH_TEXTURE_URI_LENGTH = 12 * 1024 * 1024
    DEFAULT_DIALOG_FINISH_COLOR = '#F5F2ED'.freeze
    DEFAULT_DIALOG_FINISH_LABEL = 'Matt White'.freeze
    FINISH_MATERIAL_OWNER_ATTRIBUTE = 'finish_material_owner'.freeze
    FINISH_MATERIAL_SOURCE_ATTRIBUTE = 'finish_material_source'.freeze
    FINISH_MATERIAL_OWNER = 'kitchen_crafter'.freeze
    THUMBNAIL_MIN_BYTES = 1_000
    PNG_SIGNATURE = [137, 80, 78, 71, 13, 10, 26, 10].pack('C*').freeze
    MODULE_DIR = File.expand_path(
      __dir__.dup.force_encoding(::Encoding::UTF_8)
    ).freeze
    HTML_DIR   = File.join(MODULE_DIR, 'html').freeze
    HTML_FILE  = File.join(HTML_DIR, 'dialog.html').freeze
    ICONS_DIR  = File.join(MODULE_DIR, 'icons').freeze
    THUMBS_DIR = File.join(MODULE_DIR, 'thumbs').freeze
    CONTEXT_MENU_CONTRACT_FILE = File.join(
      MODULE_DIR, 'context_menu_contract.json'
    ).freeze
    USER_DATA_DIR = UserData.directory.freeze
    # Old versions stored presets under the host Plugins directory, even when
    # the running extension was loaded from another location.
    LEGACY_PLUGINS_DIR = Sketchup.find_support_file('Plugins') # rubocop:disable SketchupSuggestions/SketchupFindSupportFile -- legacy profile lookup
    LEGACY_DATA_DIRS = UserData.legacy_directories(LEGACY_PLUGINS_DIR).freeze
    USER_THUMBS_DIR = File.join(USER_DATA_DIR, 'thumbs').freeze
    # Card images the USER generates ("Generate Card Images") for the styles the
    # package does not ship. They must NOT go in THUMBS_DIR: that lives inside
    # the installed extension folder, which is signed and is replaced wholesale
    # on every update — anything written there is unverifiable and disposable.
    # Keeping them beside the user's presets means the shipped package stays
    # small (Scandi only) while a user can render every style locally and keep
    # them across upgrades.
    GENERATED_THUMBS_DIR = File.join(USER_DATA_DIR, 'thumbs_generated').freeze
    # Uploaded images are copied here once, during the explicit file-picker
    # action. A model-stored Texture#filename is never trusted as a source file.
    USER_TEXTURES_DIR = File.join(USER_DATA_DIR, 'textures').freeze
    TEXTURE_EXTENSIONS = %w[.jpg .jpeg .png .bmp .tif .tiff .tga].freeze
    TEXTURE_MIME = {
      '.jpg' => 'image/jpeg', '.jpeg' => 'image/jpeg',
      '.png' => 'image/png', '.bmp' => 'image/bmp'
    }.freeze
    MAX_TEXTURE_FILE_BYTES = 8_000_000

    VISIBLE_CATEGORIES = %w[Base Wall Tall Corner Accessories].freeze
    CUSTOM_ROW_TYPES = %w[door drawer oven open].freeze

    # Display order for Accessories cards — sort by type name then size.
    ACC_TYPE_ORDER = {
      'countertop' => 'Countertop',
      'open_shelf' => 'Display shelf',
      'filler' => 'Filler strip',
      'plinth_panel' => 'Plinth panel',
      'cooktop_400' => '400 mm two-zone cooktop',
      'cooktop_600' => '600 mm four-zone cooktop',
      'gas_hob_600' => '600 mm three-burner gas hob',
      'gas_hob_780' => '780 mm three-burner gas hob',
      'under_counter_fridge' => 'Built-in bar fridge',
      'built_in_combi_microwave_595' => 'Built-In 44 L combi microwave',
      'integrated_hood_600' => '600 mm integrated hood',
      'wall_mounted_hood_598' => '598 mm wall-mounted extractor hood',
      'sink' => 'Inset sink',
      'freestanding_cooker_600' => 'Freestanding cooker',
      'freestanding_fridge_836' => 'Freestanding refrigerator',
      'freestanding_fridge_top_freezer_700' => '460 L top-freezer refrigerator',
      'freestanding_fridge_bottom_freezer_595' => '330 L grey glass bottom-freezer refrigerator',
      'freestanding_washing_machine_600' => 'Freestanding washing machine'
    }.freeze

    STYLES = [
      { key: 'scandi', label: 'Scandi (J-pull handleless)' },
      { key: 'smooth', label: 'Smooth (flat panel)' },
      { key: 'shaker', label: 'Shaker (frame & panel)' }
    ].freeze

    def self.context_menu_contract
      @context_menu_contract ||= begin
        value = JSON.parse(File.read(CONTEXT_MENU_CONTRACT_FILE, encoding: 'UTF-8'))
        unless value['schema_id'].to_s == 'kcs.cabinet_context_menu' &&
               value['version'].to_i == 1
          raise 'Unsupported cabinet context-menu contract.'
        end
        value
      end
    rescue StandardError => e
      KitchenCrafter.log_error('context_menu_contract', e)
      {
        'schema_id' => 'kcs.cabinet_context_menu', 'version' => 1,
        'drawer_counts' => [1, 2, 3, 4, 5, 6, 7, 8],
        'shelf_counts' => [0, 1, 2, 3, 4, 5, 6]
      }
    end

    @dialog = nil
    @dialog_ready = false
    @pending_preview_configurator = false
    @pending_preview_action = nil
    @pending_managed_module_editor = nil
    @sel_observer = nil

    # HtmlDialog keeps browser focus after a Place/Create click. Hand control
    # back only after the native placement tool, watcher, and status work are
    # ready. Sketchup.focus was added in SketchUp 2021.1.
    def self.focus_model_window
      return false unless Sketchup.respond_to?(:focus)

      Sketchup.focus # rubocop:disable SketchupSuggestions/Compatibility -- guarded optional SketchUp API
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] model focus failed: #{e.class}: #{e.message}"
      false
    end

    # Action callbacks can outlive the model that was active when the dialog
    # opened. Keep the failure actionable instead of letting a later
    # `model.selection` or `model.start_operation` call report an opaque
    # NoMethodError.
    def self.active_model_or_notify(action)
      model = Sketchup.active_model
      return model if model

      message = "Open a SketchUp model before #{action}."
      if defined?(UI) && UI.respond_to?(:messagebox)
        UI.messagebox(message)
      elsif Sketchup.respond_to?(:status_text=)
        Sketchup.status_text = message
      end
      nil
    end

    def self.build_failure_message(subject, builder)
      detail = builder.last_build_error if builder.respond_to?(:last_build_error)
      message = "Could not build #{subject}."
      message += "\n\n#{detail}" unless detail.to_s.empty?
      message
    end

    # Watches the model selection so the Load/Update buttons can enable
    # themselves when a placed cabinet is selected. Without this the buttons
    # would stay permanently dimmed (the only enabler used to be "Load
    # selection" itself, which is dimmed — a deadlock).
    # onSelectionBulkChange + onSelectionCleared are the documented catch-alls,
    # but the deprecated per-entity callbacks are still fired and guarantee we
    # also react to a plain single-click selection on every SketchUp version.
    class SelectionWatcher < Sketchup::SelectionObserver
      attr_accessor :model

      def initialize(model = nil)
        @model = model
      end

      def onSelectionBulkChange(_sel)
        KitchenCrafter::Main.selection_changed(@model)
      end

      def onSelectionCleared(_sel)
        KitchenCrafter::Main.selection_changed(@model)
      end

      def onSelectionAdded(_sel, _entity)
        KitchenCrafter::Main.selection_changed(@model)
      end

      def onSelectionRemoved(_sel, _entity)
        KitchenCrafter::Main.selection_changed(@model)
      end
    end

    # SketchUp for macOS can keep several models open in one process. The panel
    # outlives an active-model switch, while a SelectionObserver belongs to one
    # particular model's Selection object. Rebind whenever another model becomes
    # active so Load/Update state and selected-line planning data cannot remain
    # stuck on the model that originally opened the dialog.
    class DialogAppWatcher < Sketchup::AppObserver
      def onActivateModel(model)
        KitchenCrafter::Main.rebind_dialog_selection(model)
      end
      alias onNewModel onActivateModel
      alias onOpenModel onActivateModel
    end

    def self.install_dialog_app_observer
      return true if @dialog_app_observer_installed

      @dialog_app_observer ||= DialogAppWatcher.new
      unless Sketchup.add_observer(@dialog_app_observer)
        raise 'SketchUp refused the application observer.'
      end
      @dialog_app_observer_installed = true
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] dialog model observer attach failed: #{e.message}"
      false
    end

    def self.rebind_dialog_selection(model = nil, refresh = true)
      return false unless @dialog

      model ||= Sketchup.active_model
      return false unless model && model.respond_to?(:selection)

      invalidate_managed_edit_target(model)

      install_dialog_app_observer
      selection = model.selection
      unless @observed_selection.equal?(selection)
        if @sel_observer && @observed_selection
          begin
            @observed_selection.remove_observer(@sel_observer)
          rescue StandardError => e
            puts "[Kitchen Crafter] old selection observer detach failed: #{e.message}"
          end
        end
        @observed_selection = nil
        @sel_observer ||= SelectionWatcher.new(model)
        @sel_observer.model = model if @sel_observer.respond_to?(:model=)
        selection.remove_observer(@sel_observer)
        unless selection.add_observer(@sel_observer)
          raise 'SketchUp refused the selection observer.'
        end
        @observed_selection = selection
      end

      @last_sel_count = nil
      @last_sel_key = nil
      @last_line_selection_key = nil
      if refresh
        push_selection_state(true)
        push_selected_line_state(true)
      end
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] selection observer rebind failed: #{e.message}"
      false
    end

    def self.detach_dialog_observers
      if @sel_observer && @observed_selection
        begin
          @observed_selection.remove_observer(@sel_observer)
        rescue StandardError => e
          puts "[Kitchen Crafter] selection observer detach failed: #{e.message}"
        end
      end
      @observed_selection = nil

      if @dialog_app_observer_installed && @dialog_app_observer &&
         Sketchup.respond_to?(:remove_observer)
        begin
          Sketchup.remove_observer(@dialog_app_observer)
          @dialog_app_observer_installed = false
        rescue StandardError => e
          puts "[Kitchen Crafter] dialog model observer detach failed: #{e.message}"
        end
      end
      clear_managed_edit_target
      true
    end

    # Nested island modules keep Builder metadata for manufacturing and finish
    # traversal, but they are not independent products. Editing one directly
    # would desynchronise it from the island recipe, so all panel actions target
    # only ordinary cabinet roots or the authoritative Island root.
    def self.product_settings_of(entity)
      settings = Builder.settings_of(entity)
      return nil if settings && %w[panel hardware].include?(settings['part_kind'])
      return nil if IslandBuilder.nested_member_settings?(settings)
      # A managed Auto ROOT is an editable product (milestone 6); the modules
      # inside it are not - editing one would desynchronise it from the recipe.
      if AutoLayoutBuilder.managed_settings?(settings) &&
         !LayoutBuilder.managed_root_settings?(settings)
        return nil
      end
      # A freeform scene root is the editable product. Its cabinet children
      # carry the same scene schema for manufacturing metadata, but they must
      # not become independent products or the selection/edit flow can rebuild
      # one child outside the scene graph.
      if defined?(FreeformBuilder) && FreeformBuilder.managed_settings?(settings) &&
         !FreeformBuilder.managed_root_settings?(settings)
        return nil
      end

      settings
    rescue StandardError => e
      KitchenCrafter.log_error('product_settings_of', e)
      nil
    end

    # A Configurator Update is bound to the exact managed root that was opened,
    # not to whichever same-family root happens to be selected when the browser
    # callback arrives. The opaque token is session-only and deliberately never
    # enters a recipe or SketchUp attribute dictionary.
    def self.managed_edit_root?(entity, family)
      return false unless entity && entity.respond_to?(:definition)
      return false if entity.respond_to?(:valid?) && !entity.valid?

      settings = Builder.settings_of(entity)
      case family.to_s
      when 'auto'
        LayoutBuilder.managed_root_settings?(settings)
      when 'freeform'
        FreeformBuilder.managed_root_settings?(settings)
      else
        false
      end
    rescue StandardError => e
      KitchenCrafter.log_error('main.rb:291', e)
      false
    end

    def self.register_managed_edit_target(model, entity, family)
      unless model && managed_edit_root?(entity, family)
        raise ArgumentError, 'The selected kitchen is not an editable managed root.'
      end

      @managed_edit_serial = @managed_edit_serial.to_i + 1
      token = "managed-#{family}-#{@managed_edit_serial.to_s(36)}-#{entity.object_id.to_s(36)}"
      @managed_edit_target = {
        token: token, model: model, entity: entity, family: family.to_s
      }
      token
    end

    def self.clear_managed_edit_target
      @managed_edit_target = nil
      true
    end

    def self.notify_managed_edit_target_invalidated
      return unless @dialog && @dialog_ready

      @dialog.execute_script(
        'window.CM && CM.invalidateAutoEditTarget && CM.invalidateAutoEditTarget();'
      )
    rescue StandardError => e
      puts "[Kitchen Crafter] managed edit invalidation report failed: #{e.message}"
    end

    def self.notify_auto_build_finished(dispatch_token)
      return false unless @dialog && @dialog_ready

      token = dispatch_token.to_s
      return false if token.empty? || token.length > 64

      @dialog.execute_script(
        "window.CM && CM.autoBuildFinished && CM.autoBuildFinished(#{token.to_json});"
      )
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] Configurator build completion report failed: #{e.message}"
      false
    end

    def self.notify_auto_build_progress(dispatch_token, message)
      return false unless @dialog && @dialog_ready

      token = dispatch_token.to_s
      return false if token.empty? || token.length > 64

      @dialog.execute_script(
        'window.CM && CM.autoBuildProgress && CM.autoBuildProgress(' \
        "#{token.to_json}, #{message.to_s.to_json});"
      )
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] Configurator build progress report failed: #{e.message}"
      false
    end

    def self.invalidate_managed_edit_target(model = nil)
      record = @managed_edit_target
      return false unless record

      same_model = model && record[:model].equal?(model)
      valid_root = same_model && managed_edit_root?(record[:entity], record[:family])
      return false if valid_root

      clear_managed_edit_target
      notify_managed_edit_target_invalidated
      true
    end

    def self.resolve_managed_edit_target(model, family, token = nil)
      value = token.to_s
      if value.empty?
        return model.selection.to_a.find do |entity|
          managed_edit_root?(entity, family)
        end
      end

      record = @managed_edit_target
      valid = record && record[:token].to_s == value &&
              record[:family].to_s == family.to_s &&
              record[:model].equal?(model) &&
              managed_edit_root?(record[:entity], family)
      return record[:entity] if valid

      clear_managed_edit_target
      notify_managed_edit_target_invalidated
      raise ArgumentError,
            'The placed kitchen being edited is no longer available. ' \
            'Reopen it in the Configurator before updating.'
    end

    # Push "how many placed cabinets are selected" to the dialog (0 = none).
    # Memoized: a marquee select fires the per-entity callbacks many times, so we
    # only hit the dialog when the selected products actually change.
    def self.push_selection_state(force = false)
      return unless @dialog && @dialog_ready

      model = @selection_callback_model || Sketchup.active_model
      return unless model
      invalidate_managed_edit_target(model)
      products = model.selection.to_a
                      .select { |e| e.respond_to?(:definition) && product_settings_of(e) }
      count = products.size
      # Whole islands among the selection, so the Island tab can load the one
      # the user just clicked without a separate Load selection step.
      island_ids = products.select do |e|
        IslandBuilder.island_settings?(product_settings_of(e))
      end.map(&:entityID)
      key = [products.map(&:entityID).sort, island_ids.sort]
      return if !force && key == @last_sel_key

      changed = key != @last_sel_key
      @last_sel_key = key
      @last_sel_count = count
      # `changed` lets the dialog auto-load only a genuinely new selection, so
      # a forced refresh never overwrites edits in progress.
      @dialog.execute_script(
        'window.CM && CM.setSelectionAvailable && '         "CM.setSelectionAvailable(#{count}, #{island_ids.length}, #{changed});"
      )
    rescue StandardError => e
      puts "[Kitchen Crafter] push_selection_state failed: #{e.message}"
    end

    # Keep line picks independent from the placed-cabinet count. Two different
    # line selections can have the same count, so a count-only memo would leave
    # the Configurator showing stale dimensions or the native overlay showing
    # the previous kitchen. The payload is the interpreter's pure run graph;
    # the browser may project it immediately, but Load selection or Enter turns
    # it into the editable Configurator recipe used by Generate.
    def self.push_selected_line_state(force = false)
      return unless @dialog && @dialog_ready

      model = @selection_callback_model || Sketchup.active_model
      return unless model
      edges = model.selection.to_a.grep(Sketchup::Edge)
      if edges.empty?
        return if !force && @last_line_selection_key.nil?

        @last_line_selection_key = nil
        @dialog.execute_script('window.CM && CM.setSelectedLineData && CM.setSelectedLineData(null);')
        return
      end

      segments = picked_segments(model)
      key = JSON.generate(segments)
      return if !force && key == @last_line_selection_key

      @last_line_selection_key = key
      interpreted = LayoutPickInterpreter.interpret(segments)
      @dialog.execute_script(
        'window.CM && CM.setSelectedLineData && CM.setSelectedLineData(' \
        "#{JSON.generate(interpreted)});"
      )
    rescue ArgumentError => e
      @last_line_selection_key = "error:#{e.message}"
      @dialog.execute_script(
        'window.CM && CM.setSelectedLineData && CM.setSelectedLineData(' \
        "#{JSON.generate('error' => e.message)});"
      )
    rescue StandardError => e
      puts "[Kitchen Crafter] push_selected_line_state failed: #{e.message}"
    end

    def self.selection_changed(model = nil)
      @selection_callback_model = model
      push_selection_state
      push_selected_line_state
      LinePreview.selection_changed(model || Sketchup.active_model) if defined?(LinePreview)
    ensure
      @selection_callback_model = nil
    end

    # ------------------------------------------------------------------------
    # Preset catalog. Each preset is a parameter set the Builder turns into
    # live geometry - there are no .skp files. Dimensions are TOTAL mm
    # (height includes legs, depth includes the 19 mm front). Normal presets use
    # the selected global style; dedicated glass/display presets define glass
    # explicitly so glass is a cabinet type rather than a whole-catalog style.
    #   :front  => :door | :drawers | :glass_door | :display
    # ------------------------------------------------------------------------
    # Full standard frame matrix dressed in J-pull fronts (scan 2026-06-12):
    # base widths 20-80 cm, wall 20-80 cm at heights 40-100 cm, tall 40/60 cm
    # at 200/220 cm. The J-pull range has NO door taller than 120 cm, so tall door
    # cabinets build as a stacked pair (lower grips up, upper grips down) —
    # the Builder handles that automatically.
    PRESETS = [
      # --- Base cabinets (D 619 = 600 carcass + 19 front; H 880 = 800 + 80 legs)
      # Key intentionally keeps its original name so the existing card image
      # (thumbs/<key>.png) and any saved references keep resolving.
      # A 200 mm bay is too narrow to split three ways — one full-height drawer
      # is what actually gets built at this width. The key names the drawer it
      # builds, matching the other drawer presets; nothing persists a preset key
      # (the model stamp writes spec fields, and user presets carry their own
      # user_* keys), so it is safe to keep this honest.
      { key: 'base_200_1drawer', category: 'Base', width: 200,  height: 880,  depth: 619, front: :drawers, drawers: 1 },
      { key: 'base_300_door',    category: 'Base', width: 300,  height: 880,  depth: 619, front: :door },
      { key: 'base_400_door',    category: 'Base', width: 400,  height: 880,  depth: 619, front: :door },
      { key: 'base_500_door',    category: 'Base', width: 500,  height: 880,  depth: 619, front: :door },
      { key: 'base_600_door',    category: 'Base', width: 600,  height: 880,  depth: 619, front: :door },
      { key: 'base_800_door',    category: 'Base', width: 800,  height: 880,  depth: 619, front: :door },
      # --- Base: built-in oven (one drawer below + fixed 595 mm oven fascia)
      { key: 'base_600_oven',    category: 'Base', width: 600,  height: 880,
        depth: 619, front: :oven_housing, drawers: 1,
        appliance_model: 'generic_oven_600' },
      # Fully integrated floor-standing appliance. The module stays at the
      # standard run height/depth while Builder preserves the purchased
      # 598 x 550 x 815 mm envelope inside its 600 x 580 x 820 mm opening.
      { key: 'base_600_dishwasher', category: 'Base', width: 600, height: 880,
        depth: 619, front: :built_in_dishwasher_598, drawers: 0, shelves: 0,
        appliance_model: 'generic_dishwasher_598' },
      # Front-vented purchased appliance replacing the complete 600 mm base
      # bay. The 595 mm body is floor-standing beneath the run-owned worktop;
      # no cabinet carcass is built around it.
      # The complete appliance is shown with purchased items in the catalog,
      # but its build category remains Base because it occupies one exact
      # 600 mm base bay and owns the floor/plinth opening there.
      { key: 'base_600_bar_fridge', category: 'Base', catalog_category: 'Accessories', width: 600, height: 880,
        depth: 619, front: :under_counter_fridge, drawers: 0, shelves: 0,
        hinge: 'right', product_model: 'generic_built_in_bar_fridge_600',
        capacity_l: 125 },
      # Drawer-mounted waste sorting. The neutral purchased interiors reproduce
      # the 547 x 447 mm four-bin carrier and the compact 265 x 450 mm
      # bottom-mounted pair used in contemporary 600 mm modular kitchens.
      { key: 'base_600_pullout_waste', category: 'Base', width: 600, height: 880,
        depth: 619, front: :pullout_waste_sorting_600, drawers: 2, shelves: 0,
        waste_model: 'generic_waste_sorting_40l' },
      { key: 'base_600_under_sink_waste', category: 'Base', width: 600,
        height: 880, depth: 619, front: :under_sink_waste_sorting_600,
        drawers: 1, shelves: 0, fixture_model: 'apron_ceramic',
        waste_model: 'generic_under_sink_waste_20l' },
      { key: 'base_400_3drawer', category: 'Base', width: 400,  height: 880,  depth: 619, front: :drawers, drawers: 3 },
      { key: 'base_500_2drawer', category: 'Base', width: 500,  height: 880,  depth: 619, front: :drawers, drawers: 2 },
      { key: 'base_500_3drawer', category: 'Base', width: 500,  height: 880,  depth: 619, front: :drawers, drawers: 3 },
      { key: 'base_500_4drawer', category: 'Base', width: 500,  height: 880,  depth: 619, front: :drawers, drawers: 4 },
      { key: 'base_600_2drawer', category: 'Base', width: 600,  height: 880,  depth: 619, front: :drawers, drawers: 2 },
      { key: 'base_600_3drawer', category: 'Base', width: 600,  height: 880,  depth: 619, front: :drawers, drawers: 3 },
      { key: 'base_600_3drawer_25_25_50', category: 'Base', width: 600,
        height: 880, depth: 619, front: :drawers, drawers: 3,
        drawer_profile: Builder::DRAWER_PROFILE_25_25_50 },
      { key: 'base_600_4drawer', category: 'Base', width: 600,  height: 880,  depth: 619, front: :drawers, drawers: 4 },
      { key: 'base_800_2drawer', category: 'Base', width: 800,  height: 880,  depth: 619, front: :drawers, drawers: 2 },
      { key: 'base_800_3drawer', category: 'Base', width: 800,  height: 880,  depth: 619, front: :drawers, drawers: 3 },
      { key: 'base_800_4drawer', category: 'Base', width: 800,  height: 880,  depth: 619, front: :drawers, drawers: 4 },

      # --- Base: original blind corner (600 door + 50 filler + 619 hidden
      # return ≈ 1270). The generic blind-front builder derives the reachable
      # door from this complete envelope and the active base depth; handing is
      # supplied by the configurator or managed-layout recipe.
      { key: 'base_blind_1270', category: 'Base', width: 1270, height: 880,
        depth: 619, front: :blind },

      # Opt-in rectangular blind corners with a shallow access-zone drawer
      # above a reversible lower door. These are two neutral product profiles,
      # not aliases for the planner-owned generic corner or the hidden tester.
      # KCS uses one neutral 1275 x 675 x 800 mm control envelope for the two
      # legitimate interiors. Published finished depth includes the selected
      # front and is documented separately; it is not a second geometry datum.
      { key: 'base_blind_1275_drawer_door_shelf', category: 'Base',
        width: Builder::BASE_BLIND_DRAWER_DOOR_OVERALL_WIDTH,
        height: Builder::BASE_BLIND_DRAWER_DOOR_INSTALLED_HEIGHT,
        depth: Builder::BASE_BLIND_DRAWER_DOOR_RAIL_DEPTH,
        front: :blind, drawers: 1, shelves: 1, fixed_dimensions: true,
        blind_door_width: Builder::BASE_BLIND_DRAWER_DOOR_ACCESS_WIDTH,
        system_depth: Builder::BASE_BLIND_DRAWER_DOOR_SYSTEM_DEPTH,
        body_depth: Builder::BASE_BLIND_DRAWER_DOOR_BODY_DEPTH,
        rail_depth: Builder::BASE_BLIND_DRAWER_DOOR_RAIL_DEPTH,
        clearance_width: Builder::BASE_BLIND_DRAWER_DOOR_CLEARANCE_WIDTH,
        shelf_width: Builder::BASE_BLIND_DRAWER_DOOR_SHELF_WIDTH,
        shelf_depth: Builder::BASE_BLIND_DRAWER_DOOR_SHELF_DEPTH,
        blind_profile: Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE },
      { key: 'base_blind_1275_drawer_door_pullout', category: 'Base',
        width: Builder::BASE_BLIND_DRAWER_DOOR_OVERALL_WIDTH,
        height: Builder::BASE_BLIND_DRAWER_DOOR_INSTALLED_HEIGHT,
        depth: Builder::BASE_BLIND_DRAWER_DOOR_RAIL_DEPTH,
        front: :blind, drawers: 1, shelves: 0, fixed_dimensions: true,
        blind_door_width: Builder::BASE_BLIND_DRAWER_DOOR_ACCESS_WIDTH,
        system_depth: Builder::BASE_BLIND_DRAWER_DOOR_SYSTEM_DEPTH,
        body_depth: Builder::BASE_BLIND_DRAWER_DOOR_BODY_DEPTH,
        rail_depth: Builder::BASE_BLIND_DRAWER_DOOR_RAIL_DEPTH,
        clearance_width: Builder::BASE_BLIND_DRAWER_DOOR_CLEARANCE_WIDTH,
        shelf_width: Builder::BASE_BLIND_DRAWER_DOOR_SHELF_WIDTH,
        shelf_depth: Builder::BASE_BLIND_DRAWER_DOOR_SHELF_DEPTH,
        blind_profile: Builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE },

      # Legacy compatibility for models that were created while the short-lived
      # ME 188 tester card was visible. It is deliberately not a new catalog
      # choice; existing stamped models can still rebuild without data loss.
      { key: 'base_blind_me188_tester', category: 'Base', width: 1275, height: 880,
        depth: 675, front: :blind, shelves: 1, fixed_dimensions: true,
        blind_door_width: 600, system_depth: 600, body_depth: 665,
        rail_depth: 675, clearance_width: 75, shelf_width: 1229,
        shelf_depth: 575, catalog_hidden: true,
        blind_profile: Builder::ME188_PROFILE,
        product_model: Builder::ME188_PRODUCT_MODEL },

      # --- Base: drawer over door (shallow drawer on top, door(s) below) — rows top→bottom, sum to the 800 carcass
      { key: 'base_600_drawer_door', category: 'Base', width: 600, height: 880, depth: 619, front: :custom,
        rows: [{ type: 'drawer', height: 200 }, { type: 'door', height: 600 }] },
      { key: 'base_500_drawer_door', category: 'Base', width: 500, height: 880, depth: 619, front: :custom,
        rows: [{ type: 'drawer', height: 200 }, { type: 'door', height: 600 }] },
      { key: 'base_800_drawer_door', category: 'Base', width: 800, height: 880, depth: 619, front: :custom,
        rows: [{ type: 'drawer', height: 200 }, { type: 'door', height: 600 }] },

      # --- Wall cabinets (D 389 = 370 carcass + 19 front; no legs, grip at bottom)
      # Versioned straight-front blind return, not a diagonal corner box. The
      # ordinary wall-frame datum remains 389 mm deep (370 frame + 19 front),
      # while the installed corner assembly reserves 475 mm on the joined run.
      { key: 'wall_blind_300', category: 'Wall',
        width: Builder::WALL_BLIND_CORNER_CONTROL_SPAN,
        height: Builder::WALL_BLIND_CORNER_FRAME_HEIGHT,
        depth: Builder::WALL_BLIND_CORNER_FINISHED_DEPTH,
        front: :blind, shelves: 3, wall: true, fixed_dimensions: true,
        blind_door_width: Builder::WALL_BLIND_CORNER_NARROW_DOOR_WIDTH,
        system_depth: Builder::WALL_BLIND_CORNER_SYSTEM_DEPTH,
        corner_projection: Builder::WALL_BLIND_CORNER_PROJECTION,
        corner_frame_width: Builder::WALL_BLIND_CORNER_FRAME_WIDTH,
        corner_setback: Builder::WALL_BLIND_CORNER_CORNER_SETBACK,
        cover_panel_stock_width: Builder::WALL_BLIND_CORNER_COVER_STOCK_WIDTH,
        cover_panel_fixed_cut_width:
          Builder::WALL_BLIND_CORNER_NARROW_FIXED_COVER_WIDTH,
        corner_filler_depth: Builder::WALL_BLIND_CORNER_FILLER_DEPTH,
        corner_fitting_clearance: Builder::WALL_BLIND_CORNER_FITTING_CLEARANCE,
        wall_blind_geometry_revision: Builder::WALL_BLIND_CORNER_GEOMETRY_REVISION,
        blind_profile: Builder::WALL_BLIND_CORNER_PROFILE,
        product_model: Builder::WALL_BLIND_CORNER_PRODUCT_MODEL },
      { key: 'wall_me3002', category: 'Wall',
        width: Builder::WALL_BLIND_CORNER_CONTROL_SPAN,
        height: Builder::WALL_BLIND_CORNER_FRAME_HEIGHT,
        depth: Builder::WALL_BLIND_CORNER_FINISHED_DEPTH,
        front: :blind, shelves: 3, wall: true, fixed_dimensions: true,
        blind_door_width: Builder::WALL_BLIND_CORNER_DOOR_WIDTH,
        system_depth: Builder::WALL_BLIND_CORNER_SYSTEM_DEPTH,
        corner_projection: Builder::WALL_BLIND_CORNER_PROJECTION,
        corner_frame_width: Builder::WALL_BLIND_CORNER_FRAME_WIDTH,
        corner_setback: Builder::WALL_BLIND_CORNER_CORNER_SETBACK,
        cover_panel_stock_width: Builder::WALL_BLIND_CORNER_COVER_STOCK_WIDTH,
        cover_panel_fixed_cut_width: Builder::WALL_BLIND_CORNER_FIXED_COVER_WIDTH,
        corner_filler_depth: Builder::WALL_BLIND_CORNER_FILLER_DEPTH,
        corner_fitting_clearance: Builder::WALL_BLIND_CORNER_FITTING_CLEARANCE,
        wall_blind_geometry_revision: Builder::WALL_BLIND_CORNER_GEOMETRY_REVISION,
        blind_profile: Builder::WALL_BLIND_CORNER_PROFILE,
        product_model: Builder::WALL_BLIND_CORNER_PRODUCT_MODEL },
      # Compatibility-only source for a deliberately requested legacy rebuild.
      # Existing unprofiled ME 3002 stamps and user presets remain legacy without
      # being rewritten to this explicit marker.
      { key: 'wall_me3002_legacy', category: 'Wall', width: 880, height: 800,
        depth: 389, front: :blind, shelves: 3, wall: true,
        fixed_dimensions: true, catalog_hidden: true,
        blind_door_width: 400, system_depth: 370,
        blind_profile: Builder::WALL_BLIND_CORNER_LEGACY_PROFILE,
        product_model: Builder::WALL_BLIND_CORNER_LEGACY_PRODUCT_MODEL },
      { key: 'wall_200_800',     category: 'Wall', width: 200,  height: 800,  depth: 389, front: :door },
      { key: 'wall_300_600',     category: 'Wall', width: 300,  height: 600,  depth: 389, front: :door },
      { key: 'wall_300_800',     category: 'Wall', width: 300,  height: 800,  depth: 389, front: :door },
      { key: 'wall_400_400',     category: 'Wall', width: 400,  height: 400,  depth: 389, front: :door },
      { key: 'wall_400_600',     category: 'Wall', width: 400,  height: 600,  depth: 389, front: :door },
      { key: 'wall_400_800',     category: 'Wall', width: 400,  height: 800,  depth: 389, front: :door },
      { key: 'wall_400_1000',    category: 'Wall', width: 400,  height: 1000, depth: 389, front: :door },
      { key: 'wall_500_400',     category: 'Wall', width: 500,  height: 400,  depth: 389, front: :door },
      { key: 'wall_500_600',     category: 'Wall', width: 500,  height: 600,  depth: 389, front: :door },
      { key: 'wall_500_800',     category: 'Wall', width: 500,  height: 800,  depth: 389, front: :door },
      { key: 'wall_500_1000',    category: 'Wall', width: 500,  height: 1000, depth: 389, front: :door },
      { key: 'wall_600_400',     category: 'Wall', width: 600,  height: 400,  depth: 389, front: :door },
      { key: 'wall_600_600',     category: 'Wall', width: 600,  height: 600,  depth: 389, front: :door },
      { key: 'wall_600_800',     category: 'Wall', width: 600,  height: 800,  depth: 389, front: :door },
      { key: 'wall_600_1000',    category: 'Wall', width: 600,  height: 1000, depth: 389, front: :door },
      { key: 'wall_800_400',     category: 'Wall', width: 800,  height: 400,  depth: 389, front: :door },
      { key: 'wall_800_600',     category: 'Wall', width: 800,  height: 600,  depth: 389, front: :door },
      { key: 'wall_800_800',     category: 'Wall', width: 800,  height: 800,  depth: 389, front: :door },
      { key: 'wall_800_1000',    category: 'Wall', width: 800,  height: 1000, depth: 389, front: :door },

      # A hood is no longer a dedicated pair of fixed-size host cards. It is an
      # appliance recessed INTO whichever wall cabinet the user picks, so it
      # travels as a hood_model reference on a normal wall unit. Builder makes
      # the host open-bottom with a duct-notched top. The hood_wall_low/high
      # fronts survive in Builder only to keep older models rebuildable.

      # --- Exterior wall-mounted hood. It is presented with the appliance
      # accessories in the catalog, but remains a true wall-band module when
      # built or dragged into the Configurator. The planning slot remains
      # 600 mm; Builder centres the exact 598 x 471 mm purchased product in it.
      { key: 'wall_mounted_hood_598', category: 'Wall',
        catalog_category: 'Accessories', width: 600, height: 630,
        depth: 471, front: :wall_mounted_hood_598, shelves: 0,
        fixed_dimensions: true, product_model: 'KCS-WH598-PYR',
        appliance_width: 598, chimney_width: 167, chimney_depth: 169 },

      # --- Dedicated glazed Shaker wall cabinets. Glass is a cabinet type,
      # not a global style: base cabinets and drawer fronts always stay solid.
      *[300, 400, 500, 600, 800].product([600, 800, 1000]).map { |width, height|
        { key: "wall_glass_#{width}_#{height}", category: 'Wall', width: width,
          height: height, depth: 389, front: :glass_door }
      },

      # --- Tall cabinets: stacked doors (D 619; H 2080/2280 = 2000/2200 + 80 legs)
      { key: 'tall_400_2080',    category: 'Tall', width: 400,  height: 2080, depth: 619, front: :door },
      { key: 'tall_400_2280',    category: 'Tall', width: 400,  height: 2280, depth: 619, front: :door },
      { key: 'tall_600_2080',    category: 'Tall', width: 600,  height: 2080, depth: 619, front: :door },
      { key: 'tall_600_2280',    category: 'Tall', width: 600,  height: 2280, depth: 619, front: :door },

      # --- Fixed 540 mm integrated 70/30 fridge/freezer in a ventilated host.
      { key: 'tall_600_fridge_freezer_2080', category: 'Tall', width: 600,
        height: 2080, depth: 619, front: :fridge_freezer, drawers: 0, shelves: 0,
        appliance_model: 'integrated_fridge_freezer_540', fixed_appliance: true },
      { key: 'tall_600_fridge_freezer_2280', category: 'Tall', width: 600,
        height: 2280, depth: 619, front: :fridge_freezer, drawers: 0, shelves: 0,
        appliance_model: 'integrated_fridge_freezer_540', fixed_appliance: true },

      # --- Tall cabinets: oven housing (2 drawers below + oven cavity + door above)
      { key: 'tall_600_oven_2080', category: 'Tall', width: 600, height: 2080,
        depth: 619, front: :oven_housing, drawers: 2,
        appliance_model: 'generic_oven_600' },
      { key: 'tall_600_oven_2280', category: 'Tall', width: 600, height: 2280,
        depth: 619, front: :oven_housing, drawers: 2,
        appliance_model: 'generic_oven_600' },

      # --- Tall cabinets: oven + microwave (2 drawers + oven + micro + door)
      { key: 'tall_600_ovenmicro_2080', category: 'Tall', width: 600, height: 2080, depth: 619, front: :oven_micro, drawers: 2 },
      { key: 'tall_600_ovenmicro_2280', category: 'Tall', width: 600, height: 2280, depth: 619, front: :oven_micro, drawers: 2 },

      # --- Tall cabinets: pantry (doors top + drawers bottom)
      { key: 'tall_600_pantry_2080', category: 'Tall', width: 600, height: 2080, depth: 619, front: :pantry, drawers: 3 },
      { key: 'tall_400_pantry_2080', category: 'Tall', width: 400, height: 2080, depth: 619, front: :pantry, drawers: 2 },
      { key: 'tall_600_pantry_2280', category: 'Tall', width: 600, height: 2280, depth: 619, front: :pantry, drawers: 4 },

      # --- Tall cabinets: complete front-attached pull-out larder. The linked
      # two-piece furniture front, six baskets and carrier all travel together.
      *[300, 400, 600].product([2080, 2280]).map { |width, height|
        { key: "tall_#{width}_pantry_pullout_#{height}", category: 'Tall',
          width: width, height: height, depth: 619,
          front: :pantry_pullout, drawers: 0, shelves: 0 }
      },

      # Tall display cabinets: glazed upper door, solid Shaker lower door.
      { key: 'tall_600_display_2080', category: 'Tall', width: 600, height: 2080, depth: 619, front: :display,
        rows: [{ type: 'door', height: 800, style: 'glass', shelves: 2 },
               { type: 'door', height: 1200, style: 'shaker', shelves: 3 }] },
      { key: 'tall_600_display_2280', category: 'Tall', width: 600, height: 2280, depth: 619, front: :display,
        rows: [{ type: 'door', height: 800, style: 'glass', shelves: 2 },
               { type: 'door', height: 1400, style: 'shaker', shelves: 4 }] },

      # --- Accessories: countertop slab (60 cm wide × 63 cm deep × 2 cm thick)
      { key: 'ctop_600', category: 'Accessories', width: 600, height: 630, depth: 20, front: :countertop },

      # --- Accessories: standalone induction cooktops. The 4 mm side margin
      # keeps the fixed appliance centered on the matching nominal cabinet.
      { key: 'cooktop_600', category: 'Accessories', width: 592, height: 520, depth: 45,
        front: :cooktop_600, fixed_dimensions: true, product_model: 'KCS-C600-4Z', zone_count: 4 },
      { key: 'cooktop_400', category: 'Accessories', width: 392, height: 520, depth: 45,
        front: :cooktop_400, fixed_dimensions: true, product_model: 'KCS-C400-2Z', zone_count: 2 },

      # --- Accessories: fixed black-glass gas hobs. The 600 mm surface uses a
      # 555 x 475 mm R15 opening in an exact 600 mm base; the 780 mm surface
      # uses a 700 x 400 mm R20 opening in an exact 800 mm base.
      { key: 'gas_hob_600', category: 'Accessories', width: 600, height: 520, depth: 63,
        front: :gas_hob_600, fixed_dimensions: true, product_model: 'KCS-GH600-3B',
        zone_count: 3 },
      { key: 'gas_hob_780', category: 'Accessories', width: 780, height: 460, depth: 155,
        front: :gas_hob_780, fixed_dimensions: true, product_model: 'KCS-GH780-3B',
        zone_count: 3 },

      # --- Purchased integrated hood appliance, shown separately as a catalog
      # accessory as well as embedded by the dedicated wall hosts above.
      { key: 'integrated_hood_600', category: 'Accessories', width: 599, height: 358, depth: 245,
        front: :integrated_hood_600, fixed_dimensions: true, product_model: 'KCS-H600-INT' },

      # --- Fixed 595 mm built-in 44 L combi microwave. The appliance keeps its
      # fixed envelope when positioned in a cabinet opening; the host remains a
      # separate manufactured item.
      { key: 'built_in_combi_microwave_595', category: 'Accessories', width: 595, height: 455, depth: 568,
        front: :built_in_combi_microwave_595, drawers: 0, fixed_dimensions: true,
        capacity_l: 44 },

      # --- Accessories: open display shelf (60 cm wide × 30 cm deep × 3.8 cm thick)
      { key: 'shelf_600', category: 'Accessories', width: 600, height: 300, depth: 38, front: :open_shelf },

      # --- Accessories: plinth panel (60 cm wide × 8 cm tall × 1.8 cm thick)
      { key: 'plinth_600', category: 'Accessories', width: 600, height: 80, depth: 18, front: :plinth_panel },

      # --- Accessories: filler strips (end-of-run gap fillers; depth = panel thickness 18mm)
      { key: 'filler_50_600',  category: 'Accessories', width: 50, height: 600,  depth: 18, front: :filler },
      { key: 'filler_50_800',  category: 'Accessories', width: 50, height: 800,  depth: 18, front: :filler },
      { key: 'filler_50_880',  category: 'Accessories', width: 50, height: 880,  depth: 18, front: :filler },
      { key: 'filler_50_2080', category: 'Accessories', width: 50, height: 2080, depth: 18, front: :filler },
      { key: 'filler_75_880',  category: 'Accessories', width: 75, height: 880,  depth: 18, front: :filler },

      # --- Fixed freestanding purchased appliance. Every build path is
      # canonicalized to the fixed external envelope.
      { key: 'appliance_freestanding_fridge_836',
        category: 'Accessories',
        width: 836,
        height: 1780,
        depth: 702,
        front: :freestanding_fridge_836,
        drawers: 0,
        fixed_dimensions: true,
        product_model: 'KCS-RF836',
        capacity_l: 496 },

      # --- Fixed generic 460 L top-freezer refrigerator. The neutral product
      # keeps a 700 x 1845 x 725 mm planning envelope and is drawn as a complete
      # purchased appliance, not a cabinet host.
      { key: 'appliance_top_freezer_700',
        category: 'Accessories',
        width: 700,
        height: 1845,
        depth: 725,
        front: :freestanding_fridge_top_freezer_700,
        drawers: 0,
        fixed_dimensions: true,
        product_model: '460 L Top-Freezer Refrigerator',
        capacity_l: 460 },

      # --- Fixed grey glass bottom-freezer purchased appliance.
      { key: 'appliance_bottom_freezer_595', category: 'Accessories',
        width: 595, height: 1900, depth: 650,
        front: :freestanding_fridge_bottom_freezer_595,
        drawers: 0, shelves: 0, fixed_dimensions: true,
        product_model: 'generic_bottom_freezer_595_330l', capacity_l: 330 },

      # --- Fixed 600 mm freestanding dual-fuel cooker. The body retains the
      # published nominal 600 x 600 x 900 mm envelope; detailed grates and rear
      # vent reach the separately published 916 mm highest cooktop point.
      { key: 'appliance_freestanding_cooker_600',
        category: 'Accessories',
        width: 600,
        height: 900,
        depth: 600,
        front: :freestanding_cooker_600,
        drawers: 0,
        shelves: 0,
        fixed_dimensions: true,
        product_model: 'KCS-FC600-4B',
        capacity_l: 81 },

      # --- Fixed 600 mm freestanding front-load washing machine. The catalog,
      # Configurator and Builder all retain the purchased 600 x 659 x 850 mm
      # envelope; this is a complete appliance, not an integrated cabinet host.
      { key: 'appliance_freestanding_washing_machine_600',
        category: 'Accessories',
        width: 600,
        height: 850,
        depth: 659,
        front: :freestanding_washing_machine_600,
        drawers: 0,
        shelves: 0,
        fixed_dimensions: true,
        product_model: 'generic_washer_600_10kg',
        capacity_kg: 10,
        capacity_l: 68.6 }

    ].freeze

    def self.preset(key)
      PRESETS.find { |p| p[:key] == key.to_s }
    end

    # --- User-saved presets (persisted to user_presets.json) -----------------
    LEGACY_USER_PRESETS_FILE = File.join(MODULE_DIR, 'user_presets.json').freeze
    USER_PRESETS_FILE = File.join(USER_DATA_DIR, 'user_presets.json').freeze
    USER_PRESET_KEY_PATTERN = /\Auser_\d+_\d+\z/.freeze
    SAFE_THUMBNAIL_COMPONENT = /\A[A-Za-z0-9_-]+\z/.freeze

    def self.migrate_user_data
      return if @user_data_migrated

      UserData.migrate(LEGACY_PLUGINS_DIR, MODULE_DIR, USER_DATA_DIR)
      @user_data_migrated = true
    rescue StandardError => e
      puts "[Kitchen Crafter] user data migration skipped: #{e.message}"
    end

    def self.user_thumbnail_path(key)
      unless valid_user_preset_key?(key)
        raise ArgumentError, 'Invalid user preset key.'
      end

      migrate_user_data
      root = File.expand_path(USER_THUMBS_DIR)
      path = File.expand_path(File.join(root, "#{key}.png"))
      unless File.dirname(path) == root
        raise ArgumentError, 'User thumbnail path escaped its data directory.'
      end

      path
    end

    def self.valid_user_preset_key?(key)
      key.to_s =~ USER_PRESET_KEY_PATTERN ? true : false
    end

    # Built-in cards place in the CATALOG-WIDE style, so one image per style is
    # needed or switching style drops the whole grid to SVG silhouettes.
    # (User cards are different: place_cabinet ignores the passed style and
    # rebuilds them from their own stored style, so their single image is always
    # valid — see user_thumbnail_path.)
    #
    # This is the WRITE target for "Generate Card Images" and the first place
    # read_catalog looks, so a locally rendered style always wins over whatever
    # the package happened to ship.
    def self.generated_thumbnail_path(key, style)
      key = key.to_s
      style = style.to_s
      unless SAFE_THUMBNAIL_COMPONENT =~ key &&
             SAFE_THUMBNAIL_COMPONENT =~ style
        raise ArgumentError, 'Invalid thumbnail path component.'
      end

      root = File.expand_path(GENERATED_THUMBS_DIR)
      path = File.expand_path(File.join(root, "#{key}__#{style}.png"))
      unless File.dirname(path).casecmp(root).zero?
        raise ArgumentError, 'Thumbnail path escaped the user data directory.'
      end
      path
    end

    # Per-style images shipped inside the package (read-only).
    def self.builtin_thumbnail_path(key, style)
      File.join(THUMBS_DIR, "#{key}__#{style}.png")
    end

    # Images shipped before per-style rendering existed. They are renders of the
    # DEFAULT style, so they stay usable for that one style until regenerated.
    def self.legacy_builtin_thumbnail_path(key)
      File.join(THUMBS_DIR, "#{key}.png")
    end

    # Do not expose a zero-byte, partial, or non-PNG render to the browser. The
    # generator writes atomically, but a previous interrupted run can leave a
    # bad file behind; treating that file as absent lets Missing Only repair it.
    def self.usable_thumbnail_file?(path)
      return false unless File.file?(path)

      stat = File.stat(path)
      file_size = stat.size
      return false unless file_size > THUMBNAIL_MIN_BYTES
      @validated_thumbnails ||= {}
      stamp = [file_size, stat.mtime, stat.ctime]
      return true if @validated_thumbnails[path] == stamp

      File.open(path, 'rb') do |file|
        return false unless file.read(PNG_SIGNATURE.bytesize) == PNG_SIGNATURE

        header = file.read(8)
        return false unless header && header.bytesize == 8
        ihdr_length = header.byteslice(0, 4).unpack('N').first
        return false unless header.byteslice(4, 4) == 'IHDR' && ihdr_length == 13

        ihdr = file.read(13)
        return false unless ihdr && ihdr.bytesize == 13
        width, height = ihdr.byteslice(0, 8).unpack('NN')
        return false unless width.to_i > 0 && height.to_i > 0
        return false unless file.read(4).to_s.bytesize == 4 # IHDR CRC

        compressed = ''.b
        loop do
          chunk = file.read(8)
          return false unless chunk && chunk.bytesize == 8

          length = chunk.byteslice(0, 4).unpack('N').first
          type = chunk.byteslice(4, 4)
          return false if length > file_size

          if type == 'IEND'
            return false unless length == 0

            return false unless file.read(4).to_s.bytesize == 4 && !compressed.empty?
            return false if Zlib::Inflate.inflate(compressed).empty?
            @validated_thumbnails[path] = stamp
            return true
          end

          if type == 'IDAT'
            compressed << file.read(length)
          else
            file.seek(length, IO::SEEK_CUR)
          end
          return false unless file.read(4).to_s.bytesize == 4 # chunk CRC
        end
      end
    rescue StandardError => e
      KitchenCrafter.log_error('main PNG validation', e)
      false
    end

    # A regenerated image can have the same file path as the previous render.
    # Include its size and modification time so an open HtmlDialog does not keep
    # showing a cached bitmap after Regenerate All or a saved-preset update.
    def self.thumbnail_url(path)
      mtime = File.mtime(path)
      "#{file_url(path)}?v=#{File.size(path)}-#{mtime.to_i}-#{mtime.nsec}"
    rescue StandardError
      KitchenCrafter.report_rescue('main.rb:1015')
      file_url(path)
    end

    def self.default_thumb_style
      STYLES.first[:key].to_s
    end

    # style => browser URL, for every style this preset actually has an image
    # for. Locally generated art wins, then art shipped for that style, then the
    # legacy single image (a render of the default style). Anything with no
    # entry here falls back to the panel's SVG silhouette.
    def self.builtin_thumbnail_urls(key)
      STYLES.each_with_object({}) do |entry, urls|
        style = entry[:key].to_s
        generated = generated_thumbnail_path(key, style)
        if usable_thumbnail_file?(generated)
          urls[style] = thumbnail_url(generated)
        elsif usable_thumbnail_file?(builtin_thumbnail_path(key, style))
          urls[style] = "../thumbs/#{key}__#{style}.png"
        elsif style == default_thumb_style &&
              usable_thumbnail_file?(legacy_builtin_thumbnail_path(key))
          urls[style] = "../thumbs/#{key}.png"
        end
      end
    end

    def self.file_url(path)
      normalized = path.to_s.tr('\\', '/')
      safe = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/: '
      encoded = normalized.bytes.map do |byte|
        char = byte.chr
        safe.include?(char) && char != ' ' ? char : "%%%02X" % byte
      end.join
      normalized.start_with?('/') ? "file://#{encoded}" : "file:///#{encoded}"
    end

    # Notes are later emitted as clickable SVG links and QR payloads. Keep the
    # stored value to web URLs only so a model attribute cannot become a
    # javascript:, data:, or other active scheme in a generated document.
    def self.safe_external_url(value)
      candidate = value.to_s.strip
      EXTERNAL_URL_PATTERN =~ candidate ? candidate : ''
    end

    def self.user_presets
      migrate_user_data
      unless File.exist?(USER_PRESETS_FILE)
        @user_presets_load_error = nil
        return []
      end

      data = JSON.parse(File.read(USER_PRESETS_FILE, encoding: 'UTF-8'))
      raise 'The user preset file must contain a JSON array.' unless data.is_a?(Array)

      @user_presets_load_error = nil
      seen = {}
      data.each_with_object([]) do |preset, valid|
        key = preset.is_a?(Hash) ? preset['key'].to_s : ''
        unless preset.is_a?(Hash) && valid_user_preset_key?(key) && !seen[key]
          error = ArgumentError.new(
            seen[key] ? 'Ignored a duplicate user preset key.' :
                        'Ignored a user preset with an invalid key.'
          )
          KitchenCrafter.log_error('user_presets key', error)
          next
        end
        seen[key] = true
        valid << preset
      end
    rescue StandardError => e
      # Keep this state separate from an intentionally empty catalog. Save and
      # delete must not replace a temporarily corrupt file with a new empty one.
      @user_presets_load_error = e
      KitchenCrafter.log_error('user_presets', e)
      []
    end

    def self.edit_user_presets
      migrate_user_data
      FileUtils.mkdir_p(USER_DATA_DIR)
      UserData.with_library_lock(USER_PRESETS_FILE) do
        list = user_presets
        raise 'The existing preset file could not be read.' if @user_presets_load_error
        yield list
        raise 'The preset file could not be written.' unless write_user_presets(list)
      end
    end

    def self.write_user_presets(list)
      migrate_user_data
      FileUtils.mkdir_p(USER_DATA_DIR)
      seen = {}
      valid_list = list.is_a?(Array) && list.all? do |preset|
        key = preset.is_a?(Hash) ? preset['key'].to_s : ''
        valid = preset.is_a?(Hash) && valid_user_preset_key?(key) && !seen[key]
        seen[key] = true if valid
        valid
      end
      unless valid_list
        raise 'Every user preset must have a valid generated key.'
      end
      # Re-read immediately before replacing the live file. The panel may have
      # cached a successful load hours earlier while cloud sync or another
      # process subsequently left a corrupt/partial JSON file on disk.
      user_presets if File.exist?(USER_PRESETS_FILE)
      if @user_presets_load_error && File.exist?(USER_PRESETS_FILE)
        raise 'The existing preset file could not be read; it was left unchanged.'
      end

      payload = JSON.pretty_generate(list)
      temporary = "#{USER_PRESETS_FILE}.tmp-#{Process.pid}-#{Thread.current.object_id}"
      File.open(temporary, 'wb') do |file|
        file.write(payload)
        file.flush
        begin
          file.fsync
        rescue SystemCallError, IOError
          KitchenCrafter.report_rescue('main.rb:738')
          # Some network/cloud filesystems do not expose fsync. The same-folder
          # rename below still prevents a half-written JSON file becoming live.
        end
      end
      replace_file(temporary, USER_PRESETS_FILE)
      @user_presets_load_error = nil
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] could not save user presets: #{e.message}"
      false
    ensure
      if defined?(temporary) && temporary && File.exist?(temporary)
        File.delete(temporary) rescue KitchenCrafter.swallow('main.rb:751')
      end
    end

    def self.user_preset(key)
      return nil unless valid_user_preset_key?(key)

      user_presets.find { |p| p.is_a?(Hash) && p['key'] == key.to_s }
    end

    def self.unique_user_preset_key(existing, timestamp = Time.now.to_i,
                                    nonce = rand(1_000_000_000))
      used = Array(existing).each_with_object({}) do |preset, keys|
        keys[preset['key'].to_s] = true if preset.is_a?(Hash)
      end
      candidate = nonce.to_i.abs
      loop do
        key = "user_#{timestamp.to_i.abs}_#{candidate}"
        return key unless used[key]

        candidate += 1
      end
    end

    # A versioned neutral profile is the durable identity of these two fixed
    # blind-corner products. Saved cards can outlive several dialog versions or
    # be hand-edited/cloud-merged, so never let stale dimensions, counts, or a
    # retailer identity outrank that profile at a catalog/build boundary.
    NEUTRAL_PROFILE_IDENTITY_KEYS =
      Builder::BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS

    def self.saved_base_blind_drawer_door_profile(preset, options = nil)
      return nil unless preset.is_a?(Hash)

      option_hash = options.is_a?(Hash) ? options : {}
      candidates = [
        preset['blind_profile'], preset[:blind_profile],
        option_hash['blind_profile'], option_hash[:blind_profile]
      ]
      candidates.each do |candidate|
        profile = candidate.to_s
        return profile if Builder::BASE_BLIND_DRAWER_DOOR_PROFILES.include?(profile)
      end
      nil
    end

    def self.canonical_saved_base_blind_drawer_door_spec(profile)
      spec = Builder.normalize_base_blind_drawer_door_spec(
        category: 'Base', front: :blind, blind_profile: profile
      )
      spec[:wall] = false
      spec[:rows] = nil
      spec[:shelf_width] = Builder::BASE_BLIND_DRAWER_DOOR_SHELF_WIDTH
      spec[:shelf_depth] = Builder::BASE_BLIND_DRAWER_DOOR_SHELF_DEPTH
      spec
    end

    def self.canonical_saved_base_blind_drawer_door_options(profile, options)
      normalized = options.is_a?(Hash) ? options.dup : {}
      fixed_keys = %w[
        blind_profile blind_door_width blind_door_width_mm
        system_depth system_depth_mm body_depth body_depth_mm
        rail_depth rail_depth_mm clearance_width clearance_width_mm
        shelf_width shelf_width_mm shelf_depth shelf_depth_mm
        drawers shelves plinth
      ]
      (NEUTRAL_PROFILE_IDENTITY_KEYS + fixed_keys).each do |key|
        normalized.delete(key)
        normalized.delete(key.to_sym)
      end

      spec = canonical_saved_base_blind_drawer_door_spec(profile)
      normalized['blind_profile'] = profile
      normalized['blind_door_width'] = spec[:blind_door_width]
      normalized['system_depth_mm'] = spec[:system_depth]
      normalized['body_depth_mm'] = spec[:body_depth]
      normalized['rail_depth_mm'] = spec[:rail_depth]
      normalized['clearance_width_mm'] = spec[:clearance_width]
      normalized['shelf_width_mm'] = spec[:shelf_width]
      normalized['shelf_depth_mm'] = spec[:shelf_depth]
      normalized['drawers'] = spec[:drawers]
      normalized['shelves'] = spec[:shelves]
      normalized['plinth'] = true
      normalized
    end

    # --- Catalog for the panel (built-in presets + user presets) ------------
    def self.read_catalog
      preset_rows = user_presets
      raise @user_presets_load_error if @user_presets_load_error

      factor, unit_label, decimals = display_unit
      conv = lambda { |mm| (mm.to_f / factor).round(decimals) }

      builtin = PRESETS
                .select do |p|
                  !p[:catalog_hidden] &&
                    VISIBLE_CATEGORIES.include?(p[:catalog_category] || p[:category])
                end
                .sort_by { |p|
                  visible_category = p[:catalog_category] || p[:category]
                  cat_idx = VISIBLE_CATEGORIES.index(visible_category)
                  visible_category == 'Accessories' ? [cat_idx, ACC_TYPE_ORDER[p[:front].to_s] || label_for(p), p[:width], p[:height]] : [cat_idx, p[:width], p[:height]]
                }
                .map do |p|
                  visible_category = p[:catalog_category] || p[:category]
                  {
                    'name' => label_for(p),
                    'file' => p[:key],
                    'lib' => 0,
                    # Catalog grouping and build semantics are deliberately
                    # separate for appliances such as the exterior hood.
                    'category' => visible_category,
                    'build_category' => p[:category],
                    # One image per style. The panel picks the one matching the
                    # selected style and only draws an SVG silhouette when this
                    # preset has no image for it. Shipping the real inventory
                    # instead of hardcoding a style in app.js keeps the renderer
                    # and the viewer from drifting apart.
                    'thumbs' => builtin_thumbnail_urls(p[:key]),
                    'thumb' => builtin_thumbnail_urls(p[:key])[default_thumb_style],
                    'unit' => unit_label,
                    'ufactor' => factor,     # mm per one display unit — lets the editor work in any unit
                    'udec' => decimals,      # decimals to show for this unit
                    'front' => (p[:front] || :door).to_s,
                    # Custom builtins (drawer + door) carry their rows so the
                    # card's Edit button seeds the row editor with the REAL
                    # layout, not the door-only fallback.
                    'rows' => (p[:rows] ? p[:rows].map { |r| { 'type' => r[:type].to_s, 'height' => r[:height], 'shelves' => r[:shelves], 'style' => r[:style] } } : nil),
                    'drawers' => p[:drawers] || 3,
                    'drawer_profile' => p[:drawer_profile],
                    'shelves' => p.key?(:shelves) ? p[:shelves] : 1,
                    'hinge' => p[:hinge] || 'left',
                    'doors' => p[:doors] || 'auto',
                    'wall' => (p[:wall] ? true : false),
                    'fixed_dimensions' => (p[:fixed_dimensions] ? true : false),
                    'product_model' => p[:product_model],
                    'blind_profile' => p[:blind_profile],
                    'manufacturer' => p[:manufacturer],
                    'product_line' => p[:product_line],
                    'retailer_sku' => p[:retailer_sku],
                    'blind_door_width' => p[:blind_door_width],
                    'system_depth_mm' => p[:system_depth],
                    'corner_projection_mm' => p[:corner_projection],
                    'corner_frame_width_mm' => p[:corner_frame_width],
                    'corner_setback_mm' => p[:corner_setback],
                    'cover_panel_stock_width_mm' => p[:cover_panel_stock_width],
                    'cover_panel_fixed_cut_width_mm' => p[:cover_panel_fixed_cut_width],
                    'corner_filler_depth_mm' => p[:corner_filler_depth],
                    'corner_fitting_clearance_mm' => p[:corner_fitting_clearance],
                    'wall_blind_geometry_revision' => p[:wall_blind_geometry_revision],
                    'body_depth_mm' => p[:body_depth],
                    'rail_depth_mm' => p[:rail_depth],
                    'clearance_width_mm' => p[:clearance_width],
                    'shelf_width_mm' => p[:shelf_width],
                    'shelf_depth_mm' => p[:shelf_depth],
                    'appliance_model' => p[:appliance_model],
                    'fixture_model' => p[:fixture_model],
                    'waste_model' => p[:waste_model],
                    'capacity_l' => p[:capacity_l],
                    'capacity_kg' => p[:capacity_kg],
                    'wmm' => p[:width],
                    'hmm' => p[:height],
                    'dmm' => p[:depth],
                    'dw' => conv.call(p[:width]),
                    'dh' => conv.call(p[:height]),
                    'dd' => conv.call(p[:depth])
                  }
                end

      saved = preset_rows.each_with_object([]) do |p, catalog_rows|
        begin
          next unless p.is_a?(Hash)
          next if p['key'].to_s.empty?

          preset_options = p['opts'].is_a?(Hash) ? p['opts'] : {}
          saved_profile = saved_base_blind_drawer_door_profile(p, preset_options)
          fixed_spec = saved_profile ?
            canonical_saved_base_blind_drawer_door_spec(saved_profile) : nil

          if fixed_spec
            saved_category = fixed_spec[:category]
            saved_front = fixed_spec[:front].to_s
            width = fixed_spec[:width]
            height = fixed_spec[:height]
            depth = fixed_spec[:depth]
            saved_drawers = fixed_spec[:drawers]
            saved_shelves = fixed_spec[:shelves]
            saved_rows = nil
            preset_options = canonical_saved_base_blind_drawer_door_options(
              saved_profile, preset_options
            )
          else
            next if p['category'].to_s.empty?

            # A saved card is user-controlled JSON. Keep a stale/hand-edited
            # category or front from being exposed as a different build family;
            # user_preset_build_args enforces the same enum at placement time.
            saved_category = canonical_enum_value(
              p['category'], VISIBLE_CATEGORIES, 'Base',
              'Saved preset category'
            )
            saved_front = canonical_enum_value(
              saved_front_name(p['front']), FRONT_KINDS, 'door', 'Saved preset front'
            )
            width = user_preset_dimension(p, 'width')
            height = user_preset_dimension(p, 'height')
            depth = user_preset_dimension(p, 'depth')
            # Validate persisted count fields before exposing a saved card to
            # the browser. The card can be dragged directly into a Free Design
            # document, bypassing place_cabinet.
            saved_drawers = strict_non_negative_integer(
              p['drawers'], 3, Builder::MAX_CABINET_DRAWERS,
              'Saved catalog drawers'
            )
            saved_shelves = preset_options['shelves'].nil? ? nil :
              strict_non_negative_integer(
                preset_options['shelves'], 0, Builder::MAX_CABINET_SHELVES,
                'Saved catalog shelves'
              )
            saved_option_drawers = preset_options['drawers'].nil? ? nil :
              strict_non_negative_integer(
                preset_options['drawers'], 0, Builder::MAX_CABINET_DRAWERS,
                'Saved catalog option drawers'
              )
            saved_rows = p['rows']
            if %w[custom display].include?(saved_front)
              if !saved_rows.nil? && !saved_rows.is_a?(Array)
                raise ArgumentError,
                      'Saved catalog custom rows must be an array.'
              end
              if saved_rows.is_a?(Array)
                raise ArgumentError,
                      'Saved catalog custom rows must not be empty.' if
                  saved_rows.empty?
                raise ArgumentError,
                      'Saved catalog custom rows support at most 32 sections.' if
                  saved_rows.length > 32
              end
              saved_rows.to_a.each do |row|
                unless row.is_a?(Hash)
                  raise ArgumentError,
                        'Saved catalog custom rows must contain objects.'
                end

                custom_row_type!(
                  row['type'] || row[:type], 'Saved catalog custom row'
                )
                next if row['shelves'].nil? && row[:shelves].nil?

                strict_non_negative_integer(
                  row['shelves'] || row[:shelves], 0,
                  Builder::MAX_CABINET_SHELVES,
                  'Saved catalog row shelves'
                )
              end
            end
            # Duplicate so catalog normalization never mutates the persisted
            # preset hash in memory.
            preset_options = preset_options.dup
            preset_options['shelves'] = saved_shelves unless
              saved_shelves.nil?
            preset_options['drawers'] = saved_option_drawers unless
              saved_option_drawers.nil?
          end

          saved_drawer_profile = if fixed_spec
                                   nil
                                 else
                                   raw_profile = p['drawer_profile']
                                   raw_profile = preset_options['drawer_profile'] if
                                     raw_profile.nil?
                                   raw_profile.nil? ? nil :
                                     Builder.drawer_profile_for(
                                       { front: saved_front, drawers: saved_drawers },
                                       { drawer_profile: raw_profile },
                                       saved_drawers
                                     )
                                 end

          user_thumbnail = user_thumbnail_path(p['key'])
          catalog_rows << {
            'name' => p['name'] || "Custom #{saved_category}",
            'file' => p['key'],
            'lib' => 0,
            'category' => saved_category,
            'build_category' => saved_category,
            # A saved card is rebuilt from its OWN stored style and finish —
            # place_cabinet ignores the catalog-wide style for user presets.
            'thumb' => (usable_thumbnail_file?(user_thumbnail) ? thumbnail_url(user_thumbnail) : nil),
            'user' => true,
            'unit' => unit_label,
            'ufactor' => factor,
            'udec' => decimals,
            'front' => saved_front,
            'drawers' => saved_drawers,
            'drawer_profile' => saved_drawer_profile,
            'shelves' => saved_shelves,
            'hinge' => preset_options['hinge'],
            'doors' => preset_options['doors'],
            'opts' => preset_options,
            'appliance_model' => fixed_spec ? nil :
              (p['appliance_model'] || preset_options['appliance_model']),
            'style' => p['style'],
            'ftype' => p['ftype'],
            'fvalue' => p['fvalue'],
            'wall' => fixed_spec ? false : legacy_boolean(p['wall'], false),
            'fixed_dimensions' => fixed_spec ? true :
              legacy_boolean(p['fixed_dimensions'], false),
            'blind_door_width' => fixed_spec ?
              fixed_spec[:blind_door_width] : p['blind_door_width'],
            'system_depth_mm' => fixed_spec ?
              fixed_spec[:system_depth] : p['system_depth_mm'],
            'corner_projection_mm' => fixed_spec ? nil : p['corner_projection_mm'],
            'corner_frame_width_mm' => fixed_spec ? nil : p['corner_frame_width_mm'],
            'corner_setback_mm' => fixed_spec ? nil : p['corner_setback_mm'],
            'cover_panel_stock_width_mm' => fixed_spec ? nil : p['cover_panel_stock_width_mm'],
            'cover_panel_fixed_cut_width_mm' => fixed_spec ? nil : p['cover_panel_fixed_cut_width_mm'],
            'corner_filler_depth_mm' => fixed_spec ? nil : p['corner_filler_depth_mm'],
            'corner_fitting_clearance_mm' => fixed_spec ? nil : p['corner_fitting_clearance_mm'],
            'wall_blind_geometry_revision' => fixed_spec ? nil : p['wall_blind_geometry_revision'],
            'body_depth_mm' => fixed_spec ?
              fixed_spec[:body_depth] : p['body_depth_mm'],
            'rail_depth_mm' => fixed_spec ?
              fixed_spec[:rail_depth] : p['rail_depth_mm'],
            'clearance_width_mm' => fixed_spec ?
              fixed_spec[:clearance_width] : p['clearance_width_mm'],
            'shelf_width_mm' => fixed_spec ?
              fixed_spec[:shelf_width] : p['shelf_width_mm'],
            'shelf_depth_mm' => fixed_spec ?
              fixed_spec[:shelf_depth] : p['shelf_depth_mm'],
            'product_model' => fixed_spec ? nil : p['product_model'],
            'blind_profile' => fixed_spec ? saved_profile : p['blind_profile'],
            'manufacturer' => fixed_spec ? nil : p['manufacturer'],
            'product_line' => fixed_spec ? nil : p['product_line'],
            'retailer_sku' => fixed_spec ? nil : p['retailer_sku'],
            'wmm' => width,
            'hmm' => height,
            'dmm' => depth,
            'dw' => conv.call(width),
            'dh' => conv.call(height),
            'dd' => conv.call(depth),
            'rows' => saved_rows,
            'plinth_h' => fixed_spec ? fixed_spec[:plinth_h] : p['plinth_h']
          }
        rescue StandardError => e
          preset_key = p.is_a?(Hash) ? p['key'].to_s : 'unknown'
          KitchenCrafter.log_error("user_preset_catalog #{preset_key}", e)
        end
      end

      combined = builtin + saved
      # Re-sort Accessories alphabetically across builtin + user presets combined.
      combined.sort_by { |p|
        # Default unknown/out-of-set categories to a finite sentinel so one bad
        # user preset can't make nil <=> Integer crash the whole catalog sort.
        cat_idx = VISIBLE_CATEGORIES.index(p['category']) || VISIBLE_CATEGORIES.size
        p['category'] == 'Accessories' ? [cat_idx, ACC_TYPE_ORDER[p['front'].to_s] || p['name'].to_s, p['wmm'] || 0, p['hmm'] || 0] : [cat_idx, p['wmm'] || 0, p['hmm'] || 0]
      }
    rescue StandardError => e
      puts "[Kitchen Crafter] read_catalog failed: #{e.message}"
      # An empty array is a valid JavaScript payload, so returning one here made
      # the dialog mark a failed catalog as successfully received and disabled
      # its startup retry loop. Let the bridge boundary report the failure
      # explicitly while keeping catalogReceived false.
      raise
    end

    # Persisted JSON can be syntactically valid while one dimension is a word,
    # object, zero, or another value that cannot participate in the catalog's
    # numeric sort. Validate each saved card at the row boundary so one damaged
    # record is skipped without taking every built-in card down with it.
    def self.user_preset_dimension(preset, key)
      finite_positive_dimension(preset[key], "Invalid #{key} in saved preset")
    end

    def self.finite_positive_dimension(value, label)
      number = Float(value)
      raise ArgumentError, "#{label} must be finite and positive." unless
        number.finite? && number > 0.0

      number
    rescue TypeError, ArgumentError, RangeError
      raise ArgumentError, "#{label} must be finite and positive."
    end

    # The open panel, or nil. Exposed so long-running jobs (card image
    # generation) can push live progress into it without reaching into another
    # module's instance variables.
    def self.dialog
      @dialog if @dialog && @dialog.visible?
    rescue StandardError
      # visible? raises once the native window is gone.
      KitchenCrafter.report_rescue('main.rb:1526')
      nil
    end

    # Push the (possibly changed) catalog back to the open panel.
    def self.refresh_catalog
      return unless @dialog && @dialog.visible?

      @dialog.execute_script("window.CM && CM.load(#{JSON.generate(read_catalog)});")
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] catalog refresh failed: #{e.message}"
      report_catalog_failure(e)
      false
    end

    def self.report_catalog_failure(error)
      return false unless @dialog

      notice = "Catalog could not be loaded: #{error.message}"
      @dialog.execute_script(
        "window.CM && CM.catalogError && CM.catalogError(#{notice.to_json});"
      )
      true
    rescue StandardError => report_error
      puts "[Kitchen Crafter] could not report catalog failure: #{report_error.message}"
      false
    end

    def self.label_for(p)
      tall   = p[:category] == 'Tall'
      corner = p[:category] == 'Corner'
      # :wall is the CORNER wall-variant flag in legacy cards; the ME 3002 wall
      # preset also carries it so direct placement and Configurator drops use
      # the wall grip. Keying the height
      # suffix on it alone therefore labelled wall_600_400 through wall_600_1000
      # all as "Wall 600 door", so the rail could not tell a 400 mm cabinet from
      # a 1000 mm one. The Wall category carries four heights at every width, so
      # the height is the card's only distinguishing dimension and must be shown.
      # `label_for` is also called by legacy catalog integrations directly;
      # their JSON-shaped cards may still carry a string boolean. Ruby would
      # treat "false" as truthy and append a wall-height suffix to a base
      # corner card, making the UI describe a different envelope than the
      # one that will be built.
      wall   = p[:category] == 'Wall' || legacy_boolean(p[:wall], false)
      suffix = wall || tall ? " × H #{display_length(p[:height])}" : ''
      base = "#{p[:category]} #{display_length(p[:width])}#{suffix}"
      case p[:front]
      when :drawers
        profile = p[:drawer_profile].to_s
        suffix = if profile.empty? || profile == Builder::DRAWER_PROFILE_EQUAL
                   ''
                 else
                   " · #{profile.tr('_', '/')}"
                 end
        "#{base} #{p[:drawers]}-drawer#{suffix}"
      when :oven_housing then "#{base} oven housing"
      when :built_in_dishwasher_598
        "#{display_length(600)} fully integrated dishwasher"
      when :under_counter_fridge
        "#{display_length(600)} built-in bar fridge · 125 L"
      when :pullout_waste_sorting_600
        "#{display_length(600)} pull-out waste sorting · 40 L"
      when :under_sink_waste_sorting_600
        "#{display_length(600)} under-sink waste sorting · 20 L"
      when :oven_micro   then "#{base} oven + micro"
      when :pantry       then "#{base} pantry"
      when :pantry_pullout then "#{base} full-height pull-out pantry"
      when :fridge_freezer then "#{base} 210/79 L integrated fridge/freezer"
      when :glass_door    then corner ? "#{base} glass L-door" : "#{base} glass door"
      when :display       then "#{base} glass display"
      when :blind
        if p[:blind_profile].to_s ==
           Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE
          "Base blind corner · drawer + door · shelf · " \
            "#{display_dimensions(p[:width], p[:height], p[:depth])}"
        elsif p[:blind_profile].to_s ==
              Builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE
          "Base blind corner · drawer + door · two-shelf pull-out · " \
            "#{display_dimensions(p[:width], p[:height], p[:depth])}"
        elsif p[:product_model].to_s == Builder::ME188_PRODUCT_MODEL ||
           p[:blind_profile].to_s == Builder::ME188_PROFILE
          "ME 188 blind-corner base · tester · #{display_dimensions(p[:width], p[:height], p[:depth])}"
        elsif p[:blind_profile].to_s == Builder::WALL_BLIND_CORNER_PROFILE ||
              p[:product_model].to_s == Builder::WALL_BLIND_CORNER_PRODUCT_MODEL
          "875 mm wall blind-corner assembly · " \
            "#{display_length(p[:blind_door_width] || Builder::WALL_BLIND_CORNER_DOOR_WIDTH)} door · " \
            "#{display_dimensions(p[:width], p[:height], p[:corner_projection] || Builder::WALL_BLIND_CORNER_PROJECTION)}"
        elsif p[:blind_profile].to_s == Builder::WALL_BLIND_CORNER_LEGACY_PROFILE ||
              p[:product_model].to_s == Builder::WALL_BLIND_CORNER_LEGACY_PRODUCT_MODEL
          "ME 3002 blind corner wall cabinet · " \
            "#{display_dimensions(p[:width], p[:height], p[:system_depth] || 370)}"
        else
          "#{base} blind corner"
        end
      when :countertop     then "#{display_length(p[:width])} countertop"
      when :cooktop_600
        "#{display_length(600)} four-zone induction cooktop"
      when :cooktop_400
        "#{display_length(400)} two-zone domino induction cooktop"
      when :gas_hob_600
        "#{display_length(600)} three-burner black-glass gas hob"
      when :gas_hob_780
        "#{display_length(780)} three-burner gas hob for " \
          "#{display_length(800)} cabinet"
      when :built_in_combi_microwave_595
        "Built-In 44 L combi microwave · #{display_length(595)} built-in combi microwave"
      when :integrated_hood_600
        "#{display_length(600)} integrated hood"
      when :wall_mounted_hood_598
        "#{display_length(598)} stainless wall-mounted extractor hood"
      when :hood_wall_low then "#{base} low hood cabinet"
      when :hood_wall_high then "#{base} high hood cabinet"
      when :open_shelf     then "#{display_length(p[:width])} display shelf"
      when :plinth_panel   then "#{display_length(p[:width])} plinth panel"
      when :filler
        "#{display_dimensions(p[:width], p[:height])} filler"
      when :freestanding_fridge_836
        "#{display_length(836)} freestanding refrigerator"
      when :freestanding_fridge_top_freezer_700
        "460 L top-freezer refrigerator · #{display_length(700)} W × " \
          "#{display_length(1845)} H × #{display_length(725)} D"
      when :freestanding_fridge_bottom_freezer_595
        "330 L grey glass bottom-freezer refrigerator · " \
          "#{display_dimensions(595, 1900, 650)} W × H × D"
      when :freestanding_cooker_600
        "#{display_length(600)} graphite freestanding gas cooker with electric oven"
      when :freestanding_washing_machine_600
        "#{display_length(600)} freestanding 10 kg front-load washing machine"
      when :sink
        kind = case p[:drawers].to_i
               when 2 then 'sink, bowl + half'
               when 3 then 'double sink'
               when 4 then 'double sink + drainer'
               when 5 then 'ceramic sink'
               when 6 then 'round prep sink'
               when 7 then 'granite double sink'
               else 'sink'
               end
        "#{display_length(p[:width])} #{kind}"
      when :custom
        r = p[:rows]
        if r.is_a?(Array) && r.size == 2 && r[0][:type].to_s == 'drawer' && r[1][:type].to_s == 'door'
          "#{base} drawer + door"
        else
          "#{base} custom layout"
        end
      else
        corner ? "#{base} L-door" : "#{base} door"
      end
    end

    # Length unit of the active model; sizes are stored in mm.
    def self.display_unit
      Units.display_unit
    rescue StandardError => e
      KitchenCrafter.log_error('display_unit', e)
      [1.0, 'mm', 0]
    end

    # Format UI-facing dimensions in the active model unit. Geometry, recipes,
    # attributes and cache signatures continue to use millimetres exclusively.
    def self.display_number_for_mm(mm)
      factor, _unit_label, decimals = display_unit
      value = (mm.to_f / factor).round(decimals)
      value.to_s.sub(/\.0+\z/, '')
    end

    def self.display_length(mm)
      return Units.format_mm(mm) if Sketchup.respond_to?(:format_length)

      _factor, unit_label, _decimals = display_unit
      "#{display_number_for_mm(mm)} #{unit_label}"
    end

    def self.display_dimensions(*values)
      if Sketchup.respond_to?(:format_length)
        return values.flatten.map { |value| Units.format_mm(value) }.join(' × ')
      end

      _factor, unit_label, _decimals = display_unit
      "#{values.flatten.map { |value| display_number_for_mm(value) }.join(' × ')} #{unit_label}"
    end

    # --- Finish resolution ---------------------------------------------------
    def self.plugin_finish_material?(material)
      return false unless material && material.respond_to?(:get_attribute)

      owner = material.get_attribute(
        Builder.adict_for(material), FINISH_MATERIAL_OWNER_ATTRIBUTE
      )
      owner.to_s == FINISH_MATERIAL_OWNER
    rescue StandardError => e
      KitchenCrafter.log_error('plugin_finish_material?', e)
      false
    end

    def self.mark_plugin_finish_material(material, source)
      return material unless material && material.respond_to?(:set_attribute)

      material.set_attribute(
        Builder::ADICT, FINISH_MATERIAL_OWNER_ATTRIBUTE, FINISH_MATERIAL_OWNER
      )
      material.set_attribute(
        Builder::ADICT, FINISH_MATERIAL_SOURCE_ATTRIBUTE, source.to_s
      )
      material
    rescue StandardError => e
      KitchenCrafter.log_error('mark_plugin_finish_material', e)
      material
    end

    # Allocate only a material Kitchen Crafter owns. A same-named native/user
    # material is never adopted, recolored, resized, or retagged.
    def self.allocate_plugin_finish_material(model, base_name, source)
      materials = model.materials
      candidate = materials[base_name]
      return candidate if plugin_finish_material?(candidate)

      name = base_name.to_s
      suffix = 1
      while (existing = materials[name])
        return existing if plugin_finish_material?(existing) && existing.get_attribute(Builder::ADICT, FINISH_MATERIAL_SOURCE_ATTRIBUTE) == source.to_s
        suffix += 1
        name = "#{base_name} (#{suffix})"
      end
      mark_plugin_finish_material(materials.add(name), source)
    end

    def self.color_material(model, hex)
      h = hex.to_s.delete('#')
      return nil unless h =~ /\A[0-9a-fA-F]{6}\z/

      name = "Kitchen Crafter Finish ##{h.upcase}"
      mat = allocate_plugin_finish_material(model, name, 'color')
      mat.color = Sketchup::Color.new(
        h[0, 2].to_i(16), h[2, 2].to_i(16), h[4, 2].to_i(16)
      )
      mat
    end

    # ftype: 'color' (fvalue = hex) | 'material' (fvalue = material name) | else nil
    def self.resolve_finish(model, ftype, fvalue)
      case ftype.to_s
      when 'color'    then color_material(model, fvalue)
      when 'material'
        material = model.materials[fvalue]
        plugin_finish_material?(material) ? material : nil
      else nil
      end
    end

    # The native context-menu clipboard carries appearance only. Structural
    # design, hardware, and layout dimensions stay on the target cabinet.
    MATERIAL_STYLE_OPTION_KEYS = %w[
      mat_mode finish_scope finish_slots panel_direction texture_direction
      texture_width texture_height texture_rotation texture_offset_x
      texture_offset_y texture_match
    ].freeze

    # Return the complete option bag that owns a product's live finish state.
    # Ordinary cabinets and islands stamp it directly; generated Auto and
    # Freeform roots keep it in their authoritative recipe/scene instead.
    def self.material_style_settings(entity)
      stamp = Builder.settings_of(entity)
      return nil unless stamp.is_a?(Hash)

      if defined?(LayoutBuilder) && LayoutBuilder.managed_root_settings?(stamp)
        recipe = LayoutBuilder.recipe_from_settings(stamp)
        build_settings = recipe.is_a?(Hash) ? recipe['build_settings'] : nil
        options = build_settings.is_a?(Hash) ? build_settings['builder_options'] : nil
        return JSON.parse(JSON.generate(options)) if options.is_a?(Hash)
      end

      if defined?(FreeformBuilder) && FreeformBuilder.managed_root_settings?(stamp)
        scene = FreeformBuilder.scene_from_settings(stamp)
        build_settings = scene.is_a?(Hash) ? scene['build_settings'] : nil
        options = build_settings.is_a?(Hash) ? build_settings['builder_options'] : nil
        return JSON.parse(JSON.generate(options)) if options.is_a?(Hash)
      end

      JSON.parse(JSON.generate(stamp))
    rescue StandardError => e
      puts "[Kitchen Crafter] material style settings read failed: #{e.message}"
      nil
    end

    # Native context-menu clipboard for finish/material appearance. Material
    # names remain model-local, just like the Finish panel's material picker.
    def self.copy_material_style(entity)
      settings = material_style_settings(entity)
      raise ArgumentError, 'The selected product has no readable material style.' unless settings

      finish_type = settings['ftype'].to_s
      finish_type = 'asis' if finish_type.empty?
      finish_value = settings['fvalue'].to_s
      options = {}
      MATERIAL_STYLE_OPTION_KEYS.each do |key|
        value = settings[key]
        next if value.nil?

        value = finish_slots_hash(value) if key == 'finish_slots'
        options[key] = JSON.parse(JSON.generate(value))
      end

      { 'ftype' => finish_type, 'fvalue' => finish_value, 'opts' => options }
    end

    def self.valid_style(style)
      key = style.to_s
      STYLES.any? { |s| s[:key] == key } ? key : 'scandi'
    end

    # --- Options from the panel ---------------------------------------------
    # opts_json: JSON string {shelves, hinge, drawers, open_preview} (or blank).
    def self.normalized_finish_scope(value)
      scope = value.to_s
      FINISH_SLOT_ORDER.include?(scope) ? scope : 'fronts_only'
    end

    def self.normalized_finish_slots(value)
      finish_slots_hash(value).each_with_object({}) do |(scope, finish), memo|
        key = scope.to_s
        memo[key] = finish if FINISH_SLOT_ORDER.include?(key) && finish.is_a?(Hash)
      end
    end

    def self.normalize_finish_option_scopes!(opts)
      scope = normalized_finish_scope(opts[:finish_scope] || opts[:mat_mode])
      opts[:mat_mode] = scope
      opts[:finish_scope] = scope
      opts[:finish_slots] = normalized_finish_slots(opts[:finish_slots])
      opts
    end

    def self.option_value(options, key)
      return nil unless options.respond_to?(:key?)

      text = key.to_s
      return options[text] if options.key?(text)

      symbol = text.to_sym
      options[symbol] if options.key?(symbol)
    end

    def self.dialog_finish_identity(model, identity)
      return nil unless identity.is_a?(Hash)

      type = option_value(identity, 'type').to_s
      value = option_value(identity, 'value').to_s
      case type
      when 'color'
        return nil unless value =~ FINISH_COLOR_PATTERN

        {
          'type' => 'color', 'value' => value.upcase,
          'color' => value.upcase,
          'label' => option_value(identity, 'label').to_s.empty? ?
            value.upcase : option_value(identity, 'label').to_s
        }
      when 'material'
        material = model.materials[value]
        return nil unless plugin_finish_material?(material)

        color = material.respond_to?(:color) ? material.color : nil
        hex = if color
                format('#%02x%02x%02x', color.red, color.green, color.blue)
              end
        {
          'type' => 'material', 'value' => material.name.to_s,
          'color' => hex,
          'label' => option_value(identity, 'label').to_s.empty? ?
            material.name.to_s : option_value(identity, 'label').to_s
        }
      else
        nil
      end
    rescue StandardError => e
      KitchenCrafter.log_error('dialog_finish_identity', e)
      nil
    end

    def self.default_dialog_finish_identity
      {
        'type' => 'color', 'value' => DEFAULT_DIALOG_FINISH_COLOR,
        'color' => DEFAULT_DIALOG_FINISH_COLOR,
        'label' => DEFAULT_DIALOG_FINISH_LABEL
      }
    end

    # A selection payload is a UI view, not the authoritative model stamp.
    # Native/user materials are deliberately omitted. If the active finish was
    # never created by Kitchen Crafter, the panel shows its own Matt White
    # default while preserve_native_finish keeps the model appearance intact.
    def self.dialog_finish_settings(settings, model = Sketchup.active_model)
      source = settings.is_a?(Hash) ? settings : {}
      result = JSON.parse(JSON.generate(source))
      scope = normalized_finish_scope(
        option_value(source, 'finish_scope') || option_value(source, 'mat_mode')
      )
      slots = {}
      normalized_finish_slots(option_value(source, 'finish_slots')).each_pair do |key, identity|
        safe = dialog_finish_identity(model, identity)
        slots[key.to_s] = safe if safe
      end

      active = slots[scope]
      unless active
        active = dialog_finish_identity(
          model,
          'type' => option_value(source, 'ftype'),
          'value' => option_value(source, 'fvalue')
        )
      end
      managed = !active.nil?
      active ||= default_dialog_finish_identity
      slots[scope] = active

      result['ftype'] = active['type']
      result['fvalue'] = active['value']
      result['mat_mode'] = scope
      result['finish_scope'] = scope
      result['finish_slots'] = slots
      result['finish_ui_managed'] = managed
      result['finish_selection_load'] = true

      if active['type'] == 'material'
        material = model.materials[active['value']]
        texture = material && material.respond_to?(:texture) ? material.texture : nil
        result['finish_thumbnail'] = material_texture_data_uri(material) if texture
        if texture
          result['finish_texture_width'] = (texture.width.to_f * 25.4).round(1)
          result['finish_texture_height'] = (texture.height.to_f * 25.4).round(1)
        end
      end
      result
    rescue StandardError => e
      KitchenCrafter.log_error('dialog_finish_settings', e)
      source.dup
    end

    # Keep managed recipes/scenes authoritative. Their dialog-only finish view
    # sits beside the recipe so displaying Matt White cannot silently rewrite a
    # native material into a saved Configurator document.
    def self.attach_dialog_finish_settings(payload, model = Sketchup.active_model)
      return payload unless payload.is_a?(Hash)

      recipe = payload['recipe']
      build_settings = recipe.is_a?(Hash) ? recipe['build_settings'] : nil
      options = build_settings.is_a?(Hash) ? build_settings['builder_options'] : nil
      payload['dialog_builder_options'] = dialog_finish_settings(options, model) if
        options.is_a?(Hash)
      payload
    end

    FINISH_STATE_OPTION_KEYS = %w[
      mat_mode finish_scope finish_slots panel_direction texture_direction
      texture_width texture_height texture_rotation texture_offset_x
      texture_offset_y texture_match
    ].freeze

    def self.finish_options_for_existing(model, existing, incoming, ftype, fvalue)
      result = (incoming || {}).dup
      raw_preserve = if result.key?(:preserve_native_finish)
                       result[:preserve_native_finish]
                     else
                       result['preserve_native_finish']
                     end
      preserve = legacy_boolean(raw_preserve, false)
      # Keep the normalized value on the returned option hash as well as the
      # local branch decision.  Callers may inspect the options before the
      # rebuild path gets a chance to coerce them, so leaving a legacy string
      # such as "false" here would still look truthy to Ruby.
      result[:preserve_native_finish] = preserve
      unless preserve
        result[:ftype] = ftype.to_s
        result[:fvalue] = fvalue.to_s
        result[:active_finish_asis] = false
        return normalize_finish_option_scopes!(result)
      end

      source = existing.is_a?(Hash) ? existing : {}
      FINISH_STATE_OPTION_KEYS.each do |key|
        value = option_value(source, key)
        result[key.to_sym] = value unless value.nil?
      end
      slots = {}
      normalized_finish_slots(option_value(source, 'finish_slots')).each_pair do |scope, identity|
        safe = dialog_finish_identity(model, identity)
        slots[scope.to_s] = {
          'type' => safe['type'], 'value' => safe['value']
        } if safe
      end
      result[:finish_slots] = slots

      identity = dialog_finish_identity(
        model,
        'type' => option_value(source, 'ftype'),
        'value' => option_value(source, 'fvalue')
      )
      result[:ftype] = identity ? identity['type'] : 'asis'
      result[:fvalue] = identity ? identity['value'] : ''
      result[:active_finish_asis] = true
      normalize_finish_option_scopes!(result)
    end

    def self.plugin_finish_state_signature(model, options)
      source = options.is_a?(Hash) ? options : {}
      slots = normalized_finish_slots(option_value(source, 'finish_slots'))
      safe_slots = {}
      slots.keys.sort.each do |scope|
        safe = dialog_finish_identity(model, slots[scope])
        safe_slots[scope] = [safe['type'], safe['value']] if safe
      end
      active = dialog_finish_identity(
        model,
        'type' => option_value(source, 'ftype'),
        'value' => option_value(source, 'fvalue')
      )
      values = FINISH_STATE_OPTION_KEYS.map do |key|
        next safe_slots if key == 'finish_slots'

        option_value(source, key)
      end
      [active ? [active['type'], active['value']] : ['asis', ''], values]
    end

    def self.plugin_finish_state_changed?(model, existing, opts)
      plugin_finish_state_signature(model, existing) !=
        plugin_finish_state_signature(model, opts)
    rescue StandardError => e
      KitchenCrafter.log_error('plugin_finish_state_changed?', e)
      true
    end

    def self.native_texture_material?(material)
      return false unless material && material.respond_to?(:texture)
      return false unless material.texture
      return false if plugin_finish_material?(material)

      if material.respond_to?(:get_attribute)
        dictionary = Builder.adict_for(material)
        return false unless material.get_attribute(
          dictionary, 'hardware_material_owner'
        ).to_s.empty?
        return false if material.get_attribute(dictionary, 'edge_band_material')
      end

      filename = material.texture.respond_to?(:filename) ?
        material.texture.filename.to_s : ''
      unless filename.empty?
        source = File.expand_path(filename).tr('\\', '/').downcase
        plugin_root = MODULE_DIR.tr('\\', '/').downcase
        return false if source == plugin_root || source.start_with?("#{plugin_root}/")
      end
      true
    rescue StandardError => e
      KitchenCrafter.log_error('native_texture_material?', e)
      false
    end

    def self.material_tree_entities(container)
      if container.respond_to?(:definition) && container.definition &&
         container.definition.respond_to?(:entities)
        container.definition.entities.to_a
      elsif container.respond_to?(:entities)
        container.entities.to_a
      else
        []
      end
    rescue StandardError => e
      KitchenCrafter.log_error('material_tree_entities', e)
      []
    end

    def self.material_container_entity?(entity)
      entity.respond_to?(:definition) && entity.definition &&
        entity.definition.respond_to?(:entities)
    rescue StandardError
      KitchenCrafter.report_rescue('main.rb:material_container_entity')
      false
    end

    def self.material_entity_attribute(entity, key)
      return '' unless entity && entity.respond_to?(:get_attribute)

      entity.get_attribute(Builder.adict_for(entity), key).to_s
    rescue StandardError
      KitchenCrafter.report_rescue('main.rb:material_entity_attribute')
      ''
    end

    def self.material_entity_path_key(entity)
      definition = entity.respond_to?(:definition) ? entity.definition : nil
      [
        entity.class.name.to_s,
        entity.respond_to?(:name) ? entity.name.to_s : '',
        material_entity_attribute(definition, 'part_family'),
        material_entity_attribute(definition, 'part_kind'),
        material_entity_attribute(entity, 'finishing_part'),
        material_entity_attribute(entity, 'layout_module_id'),
        material_entity_attribute(entity, 'island_role')
      ].join("\u001f")
    end

    def self.material_face_path_key(face)
      normal = face.normal
      values = [normal.x.to_f, normal.y.to_f, normal.z.to_f]
      axis = 0
      axis = 1 if values[1].abs > values[axis].abs
      axis = 2 if values[2].abs > values[axis].abs
      "#{axis}:#{values[axis] < 0 ? -1 : 1}"
    rescue StandardError
      KitchenCrafter.report_rescue('main.rb:material_face_path_key')
      'unknown'
    end

    # Capture only externally sourced textured assignments. Plugin colors,
    # uploaded plugin copies, hardware, edge stock, and packaged asset textures
    # continue through their normal rebuild paths.
    def self.capture_native_texture_overrides(container, depth = 0)
      return nil unless container
      return nil if depth > 32

      node = {}
      material = container.material if container.respond_to?(:material)
      node[:material] = material if native_texture_material?(material)

      entities = material_tree_entities(container)
      face_counts = Hash.new(0)
      face_records = []
      entities.each do |entity|
        next unless entity.respond_to?(:normal) && entity.respond_to?(:material)

        key = material_face_path_key(entity)
        ordinal = face_counts[key]
        face_counts[key] += 1
        front = entity.material
        back = entity.respond_to?(:back_material) ? entity.back_material : nil
        front = nil unless native_texture_material?(front)
        back = nil unless native_texture_material?(back)
        if front || back
          mappings = [true, false].map do |side|
            next unless (side ? front : back) && entity.respond_to?(:uv_tile_at) && entity.texture_positioned?(side)
            uv = entity.uv_tile_at(entity.vertices.first.position, side)
            projection = entity.get_texture_projection(side) if entity.texture_projected?(side)
            uv && [uv, projection]
          end
          face_records << [key, ordinal, front, back, mappings]
        end
      end
      node[:faces] = face_records unless face_records.empty?

      child_counts = Hash.new(0)
      child_records = []
      entities.each do |entity|
        next unless material_container_entity?(entity)

        key = material_entity_path_key(entity)
        ordinal = child_counts[key]
        child_counts[key] += 1
        child = capture_native_texture_overrides(entity, depth + 1)
        child_records << [key, ordinal, child] if child
      end
      node[:children] = child_records unless child_records.empty?
      node.empty? ? nil : node
    rescue StandardError => e
      KitchenCrafter.log_error('capture_native_texture_overrides', e)
      nil
    end

    def self.native_texture_node_edits_definition?(node)
      node.is_a?(Hash) &&
        (!Array(node[:faces]).empty? || !Array(node[:children]).empty?)
    end

    def self.restore_native_texture_overrides(container, node, depth = 0)
      return 0 unless container && node.is_a?(Hash)
      return 0 if depth > 32

      count = 0
      if node[:material] && container.respond_to?(:material=)
        container.material = node[:material]
        count += 1
      end

      entities = material_tree_entities(container)
      faces = Hash.new { |hash, key| hash[key] = [] }
      entities.each do |entity|
        next unless entity.respond_to?(:normal) && entity.respond_to?(:material=)

        faces[material_face_path_key(entity)] << entity
      end
      Array(node[:faces]).each do |key, ordinal, front, back, mappings|
        face = faces[key][ordinal]
        next unless face

        if front
          face.material = front
          count += 1
        end
        if back && face.respond_to?(:back_material=)
          face.back_material = back
          count += 1
        end
        Array(mappings).each_with_index do |mapping, index|
          next unless mapping
          side = index.zero?
          uv, projection = mapping
          args = [side ? front : back, uv, side]
          args << projection if projection
          face.position_material(*args)
        end
      end

      children = Hash.new { |hash, key| hash[key] = [] }
      entities.each do |entity|
        next unless material_container_entity?(entity)

        children[material_entity_path_key(entity)] << entity
      end
      Array(node[:children]).each do |key, ordinal, child_node|
        child = children[key][ordinal]
        next unless child

        child = Builder.release_shared_part(child) if
          native_texture_node_edits_definition?(child_node)
        count += restore_native_texture_overrides(child, child_node, depth + 1)
      end
      count
    rescue StandardError => e
      KitchenCrafter.log_error('restore_native_texture_overrides', e)
      0
    end

    def self.parse_opts(opts_json, strict = false)
      return {} if opts_json.nil? || opts_json.to_s.strip.empty?

      h = JSON.parse(opts_json)
      finish_slots = normalized_finish_slots(h['finish_slots'])
      finish_scope = normalized_finish_scope(h['finish_scope'] || h['mat_mode'])
      opts = {
        shelves: h['shelves'],
        hinge: h['hinge'],
        drawers: h['drawers'],
        doors: h['doors'],
        mat_mode: finish_scope,
        finish_scope: finish_scope,
        finish_slots: finish_slots,
        finish_modified_in_plugin: legacy_boolean(h['finish_modified_in_plugin'], false),
        preserve_native_finish: legacy_boolean(h['preserve_native_finish'], false),
        panel_direction: h.key?('panel_direction') ?
          legacy_boolean(h['panel_direction'], false) : true,
        texture_direction: h['texture_direction'].to_s == 'horizontal' ? 'horizontal' : 'vertical',
        texture_width: h['texture_width'],
        texture_height: h['texture_height'],
        texture_rotation: h['texture_rotation'],
        texture_offset_x: h['texture_offset_x'],
        texture_offset_y: h['texture_offset_y'],
        texture_match: h['texture_match'].to_s == 'slipmatch' ? 'slip_match' : h['texture_match'],
        handle_style: h['handle_style'],
        handle_size: h['handle_size'],
        handle_color: h['handle_color'],
        handle_length: h['handle_length'],
        handle_diameter: h['handle_diameter'],
        handle_projection: h['handle_projection'],
        handle_orientation: h['handle_orientation'],
        handle_placement: h['handle_placement'],
        handle_inset: h['handle_inset'],
        handle_manufacturer: h['handle_manufacturer'],
        handle_sku: h['handle_sku'],
        panel_thickness: h['panel_thickness'],
        back_thickness: h['back_thickness'],
        front_thickness: h['front_thickness'],
        front_reveal: h['front_reveal'],
        frame_width: h['frame_width'],
        panel_recess: h['panel_recess'],
        edge_radius: h['edge_radius'],
        service_void: h['service_void'],
        cooktop_oven_gap: h['cooktop_oven_gap'],
        hinge_model: h['hinge_model'],
        runner_type: h['runner_type'],
        drawer_box_type: h['drawer_box_type'],
        detail_quality: h['detail_quality'],
        countertop_profile: h['countertop_profile'],
        countertop_thickness: h['countertop_thickness'],
        finish_panel_thickness: h['finish_panel_thickness'],
        upstand_height: h['upstand_height'],
        upstand_thickness: h['upstand_thickness'],
        left_side_panel: Builder.normalized_side_panel_mode(h['left_side_panel']),
        right_side_panel: Builder.normalized_side_panel_mode(h['right_side_panel']),
        upstand: h.key?('upstand') ? legacy_boolean(h['upstand'], false) : nil,
        sink_family: h['sink_family'],
        sink_model: h['sink_model'],
        appliance_model: h['appliance_model'],
        show_appliance_models: h.key?('show_appliance_models') ?
          legacy_boolean(h['show_appliance_models'], true) : nil,
        cooktop_model: h['cooktop_model'],
        hood_model: h['hood_model'],
        moisture_liner: h.key?('moisture_liner') ?
          legacy_boolean(h['moisture_liner'], false) : nil,
        plinth_feet: h.key?('plinth_feet') ?
          legacy_boolean(h['plinth_feet'], false) : nil,
        sink_clips: h.key?('sink_clips') ?
          legacy_boolean(h['sink_clips'], false) : nil,
        sink_silicone: h.key?('sink_silicone') ?
          legacy_boolean(h['sink_silicone'], false) : nil,
        sink_waste: h.key?('sink_waste') ?
          legacy_boolean(h['sink_waste'], false) : nil,
        countertop: legacy_boolean(h['countertop'], false),
        sink: legacy_boolean(h['sink'], false),
        plinth: h.key?('plinth') ? legacy_boolean(h['plinth'], false) : nil,
        feng_shui: h.key?('feng_shui') ?
          legacy_boolean(h['feng_shui'], false) : nil,
        fridge_model: h['fridge_model'],
        sink_selection: h['sink_selection'],
        sink_gap: h['sink_gap'],
        tall_cabinet_policy: h['tall_cabinet_policy'],
        tall_cabinet_type: h['tall_cabinet_type'],
        sink_leg: h['sink_leg'],
        cooking_leg: h['cooking_leg'],
        oven_sink_gap: h['oven_sink_gap'],
        hood_type: h['hood_type'],
        dishwasher_policy: h['dishwasher_policy'],
        layout_priority: h['layout_priority'],
        corner_access: h['corner_access'],
        base_storage_front: h['base_storage_front'],
        planning_profile: h['planning_profile'],
        cooks: h['cooks'],
        open: h['open'],
        hide_interior: legacy_boolean(h['hide_interior'], false),
        base: h['base'],
        open_preview: legacy_boolean(h['open_preview'], false)
      }
      opts.delete(:cooktop_model) unless h.key?('cooktop_model')
      opts
    rescue StandardError => e
      KitchenCrafter.log_error('parse_opts', e)
      raise if strict
      {}
    end

    # Option bags are persisted by older dialog versions and can contain
    # booleans as JSON strings or 0/1 numbers. Ruby's `!!"false"` is true, so
    # normalize the explicit legacy spellings before a Builder sees them. An
    # unrecognised value falls back to the caller's safe default; malformed
    # saved option bags must remain recoverable rather than changing truth
    # value based on arbitrary text.
    def self.legacy_boolean(value, fallback = false)
      return fallback if value.nil?
      return value if value == true || value == false

      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      case value.to_s.strip.downcase
      when 'true', '1', 'yes' then true
      when 'false', '0', 'no' then false
      else fallback
      end
    end

    # Newer realism controls are intentionally stamped outside Builder as well.
    # This keeps older cabinet definitions and any third-party Builder calls
    # compatible while making the metadata available to schedules and exports.
    EXTENDED_OPTION_KEYS = %i[
      finish_scope finish_slots texture_width texture_height texture_rotation
      texture_offset_x texture_offset_y texture_match
      handle_length handle_diameter handle_projection handle_orientation
      handle_placement handle_inset handle_manufacturer handle_sku
      panel_thickness back_thickness front_thickness front_reveal frame_width panel_recess
      edge_radius service_void cooktop_oven_gap hinge_model runner_type drawer_box_type
      detail_quality countertop_profile countertop_thickness sink_family sink_model
      moisture_liner sink_clips sink_silicone sink_waste plinth_feet
      finish_panel_thickness upstand_height upstand_thickness
      left_side_panel right_side_panel upstand show_appliance_models
    ].freeze

    def self.stamp_extended_options(defn, opts)
      return unless defn && opts

      EXTENDED_OPTION_KEYS.each do |key|
        value = opts[key]
        # Builder canonicalizes its own stamp first; do not restore a legacy
        # sink ID when Main applies the extended options afterward.
        if key == :sink_model && !value.nil?
          value = Builder.normalized_base_sink_model(value)
        end
        if %i[left_side_panel right_side_panel].include?(key)
          # Builder stamps the actual applicable mode (for example, an
          # accessory can never own a side panel). Do not restore a raw request
          # over that canonical result.
          existing = defn.get_attribute(Builder.adict_for(defn), key.to_s) if
            defn.respond_to?(:get_attribute)
          next unless existing.nil?
          value = Builder.normalized_side_panel_mode(value)
        elsif key == :upstand
          existing = defn.get_attribute(Builder.adict_for(defn), key.to_s) if
            defn.respond_to?(:get_attribute)
          next unless existing.nil?
          value = legacy_boolean(value, false)
        elsif %i[frame_width panel_recess finish_panel_thickness upstand_height upstand_thickness]
              .include?(key)
          value = Builder.normalize_construction_opts(opts)[key]
        end
        value = JSON.generate(value) if key == :finish_slots && value.is_a?(Hash)
        defn.set_attribute(Builder::ADICT, key.to_s, value) unless value.nil?
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] extended option stamp failed: #{e.message}"
    end

    def self.apply_texture_controls(mat, opts)
      return mat unless mat && opts
      # Texture sizing/rotation metadata belongs only on the private material
      # copy created by this plugin. Never resize a native SketchUp material.
      return mat unless plugin_finish_material?(mat)

      texture = mat.texture

      width_mm = opts[:texture_width].to_f
      height_mm = opts[:texture_height].to_f
      if texture && width_mm > 0 && height_mm > 0
        # SketchUp's Texture#size uses model Length values. Numeric#mm is
        # present in every supported SketchUp Ruby runtime.
        # Compare in MILLIMETRES with a half-millimetre tolerance. The old 0.01
        # INCH tolerance meant an imported texture normalised to 24 in (609.6 mm)
        # never matched the panel's 610 mm default, so a fresh variant material
        # was spun up on literally every build and preview refresh.
        if (texture.width.to_f * 25.4 - width_mm).abs > 0.5 ||
           (texture.height.to_f * 25.4 - height_mm).abs > 0.5
          source = trusted_texture_source_path(texture.filename.to_s)
          if source
            model = Sketchup.active_model
            if model
              variant_name = "#{mat.name} · #{width_mm}x#{height_mm}mm"
              variant = allocate_plugin_finish_material(
                model, variant_name, 'texture_variant'
              )
              variant.texture = source unless variant.texture
              variant.alpha = mat.alpha if variant.respond_to?(:alpha=) && mat.respond_to?(:alpha)
              Builder.copy_opencutlist_type(mat, variant)
              # Copy the colour ONLY when the source is genuinely a colorized
              # texture (materialType 2). Assigning a colour to a plain textured
              # material COLORIZES it — and since Material#color returns a
              # texture's average colour, the variant came back tinted with its
              # own average, which the 3D preview then multiplied into the image.
              # That is why an uploaded wood read far darker and more saturated in
              # the preview than in the model or in the source picture.
              if mat.respond_to?(:materialType) && mat.materialType.to_i == 2 && mat.color
                variant.color = mat.color
              end
              mat = variant
              texture = mat.texture
              texture.size = [width_mm.mm, height_mm.mm]
            end
          end
        end
      end
      if mat.respond_to?(:set_attribute)
        mat.set_attribute(Builder::ADICT, 'texture_width', width_mm) if width_mm > 0
        mat.set_attribute(Builder::ADICT, 'texture_height', height_mm) if height_mm > 0
        mat.set_attribute(Builder::ADICT, 'texture_rotation', opts[:texture_rotation].to_i) unless opts[:texture_rotation].nil?
        mat.set_attribute(Builder::ADICT, 'texture_offset_x', opts[:texture_offset_x].to_f) unless opts[:texture_offset_x].nil?
        mat.set_attribute(Builder::ADICT, 'texture_offset_y', opts[:texture_offset_y].to_f) unless opts[:texture_offset_y].nil?
        mat.set_attribute(Builder::ADICT, 'texture_match', opts[:texture_match].to_s) unless opts[:texture_match].nil?
      end
      mat
    rescue StandardError => e
      puts "[Kitchen Crafter] texture controls skipped: #{e.message}"
      mat
    end

    def self.finish_slots_hash(value)
      return value if value.is_a?(Hash)
      return JSON.parse(value) if value.is_a?(String) && !value.empty?

      {}
    rescue StandardError => e
      KitchenCrafter.log_error('finish_slots_hash', e)
      {}
    end

    def self.front_material_for(model, ftype, fvalue, opts, existing = nil)
      scope = (opts[:finish_scope] || opts[:mat_mode] || 'fronts').to_s
      return resolve_finish(model, ftype, fvalue) if finish_scope_affects_fronts?(scope)

      slots = finish_slots_hash(opts[:finish_slots])
      front_slot = slots['fronts_only'] || slots['fronts'] || slots['fronts_plinth']
      if front_slot.is_a?(Hash)
        return resolve_finish(model, front_slot['type'], front_slot['value'])
      end

      if existing
        old_slots = finish_slots_hash(existing['finish_slots'])
        old_front = old_slots['fronts_only'] || old_slots['fronts'] || old_slots['fronts_plinth']
        if old_front.is_a?(Hash)
          return resolve_finish(model, old_front['type'], old_front['value'])
        end
        return resolve_finish(model, existing['ftype'], existing['fvalue'])
      end

      nil
    end

    # Rebuild an existing cabinet through the same finish pipeline used by the
    # normal Update action. Geometry-only callers such as the stretch tool and
    # smart sink observer used to stop after Builder.rebuild, which restored the
    # basic front material but discarded configured finish zones and texture
    # sizing from the freshly generated carcass.
    def self.rebuild_with_finishes(model, defn, spec, style, existing, opts)
      opts = (opts || {}).dup
      existing ||= {}
      ftype = (opts[:ftype] || existing['ftype']).to_s
      fvalue = (opts[:fvalue] || existing['fvalue']).to_s
      unless opts.key?(:preserve_native_finish)
        opts[:preserve_native_finish] = !plugin_finish_state_changed?(
          model, existing, opts
        )
      end
      opts = finish_options_for_existing(
        model, existing, opts, ftype, fvalue
      )
      ftype = opts[:ftype]
      fvalue = opts[:fvalue]
      target = if defn.respond_to?(:instances) && !defn.instances.empty?
                 defn.instances.to_a.first
               else
                 defn
               end
      native_textures = capture_native_texture_overrides(target) if
        opts[:preserve_native_finish]
      saved_cutouts = if defined?(KitchenCrafter::SmartCutouts) &&
                         KitchenCrafter::SmartCutouts.respond_to?(:saved_cutouts)
                        KitchenCrafter::SmartCutouts.saved_cutouts(defn)
                      else
                        []
                      end

      active_mat = resolve_finish(model, ftype, fvalue)
      active_mat = apply_texture_controls(active_mat, opts)
      front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                    active_mat
                  else
                    front_material_for(model, ftype, fvalue, opts, existing)
                  end

      if IslandBuilder.island_settings?(existing)
        IslandBuilder.rebuild(
          model, defn,
          IslandBuilder.recipe_from_settings(
            existing, Builder.normalize_construction_opts(opts)
          ),
          valid_style(style), front_mat, opts, false
        )
      else
        Builder.rebuild(model, defn, spec, valid_style(style), front_mat, opts)
      end
      apply_configured_finish_slots(defn, model, opts, active_mat)
      stamp_extended_options(defn, opts)
      if !saved_cutouts.empty? &&
         defined?(KitchenCrafter::SmartCutouts) &&
         KitchenCrafter::SmartCutouts.respond_to?(:reapply_saved_cutouts)
        KitchenCrafter::SmartCutouts.reapply_saved_cutouts(
          model, defn, saved_cutouts
        )
      end
      restore_native_texture_overrides(target, native_textures) if native_textures
      # Builder types the materials present immediately after geometry creation.
      # Configured finish slots run afterward, so tag once more against the final
      # material tree for OpenCutList.
      Builder.tag_opencutlist_materials(defn)
      defn
    end

    # Apply broad scopes first so a narrower saved scope can override them.
    # The dialog exposes the same three values, but their paint precedence is
    # full cabinet → fronts + plinth → fronts only.
    FINISH_SLOT_ORDER = %w[full fronts fronts_only].freeze

    def self.paint_front_zone(container, mat, include_plinth = false,
                              panel_direction = true, texture_direction = 'vertical',
                              finish_opts = {}, visited = {}, root_pass = true)
      entities = container.respond_to?(:definition) ? container.definition.entities : container.entities
      count = 0
      entities.each do |entity|
        next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
        next if SKIP_PAINT.include?(entity.name.to_s)

        if PAINT_DOOR.include?(entity.name.to_s) || PAINT_FILLER.include?(entity.name.to_s)
          if entity.is_a?(Sketchup::ComponentInstance)
            entity = Builder.isolate_shared_part(entity, mat)
          elsif entity.respond_to?(:make_unique)
            # Legacy cabinets stored leaves as groups. Groups do not contribute
            # an OpenCutList quantity, but still need isolation before face paint.
            entity.make_unique
          end
          entity.material = mat
          count += 1
          next
        end

        if include_plinth && entity.name.to_s == 'Base'
          front_parts = Builder.sub_parts(entity.definition.entities.to_a)
                               .select { |part| PLINTH_FACE.include?(part.name.to_s) }
          if front_parts.empty?
            entity.material = mat
          else
            front_parts.each do |part|
              part.material = mat
            end
          end
          count += 1
        end

        definition = entity.definition
        key = definition.respond_to?(:entityID) ? definition.entityID : definition.object_id
        next if visited[key]

        visited[key] = true
        count += paint_front_zone(entity, mat, include_plinth, panel_direction,
                                  texture_direction, finish_opts, visited, false)
      end
      if root_pass
        # Collect the complete transformed front tree once, so multi-front
        # finishes receive stable ordering, world transforms, and per-front
        # texture matching (continuous/slip/bookmatch/random).
        Builder.apply_directional_fronts(entities, mat, panel_direction,
                                          texture_direction, {}, finish_opts)
      end
      count
    rescue StandardError => e
      puts "[Kitchen Crafter] front-zone finish failed: #{e.message}"
      0
    end

    # Apply every finish zone the user configured, not only whichever scope is
    # currently selected in the menu when Place/Update is clicked. Fronts are
    # built with their material so directional UVs survive; broad/full and
    # named production zones are layered afterward from broadest to most
    # specific so a sink, edge band, or plinth override wins predictably.
    def self.apply_configured_finish_slots(container, model, opts, active_mat = nil)
      return 0 unless container && model && opts

      slots = normalized_finish_slots(opts[:finish_slots])
      active_scope = normalized_finish_scope(opts[:finish_scope] || opts[:mat_mode])
      if opts[:ftype] && opts[:ftype].to_s != 'asis' && !opts[:active_finish_asis]
        slots[active_scope] = {
          'type' => opts[:ftype].to_s,
          'value' => opts[:fvalue].to_s
        }
      end
      return 0 if slots.empty?

      carc_mat = Builder.sheet_material(
        model, 'Cabinet Carcass', Builder::CARCASS_COLOR
      )
      # The finish pass is also called by the managed Auto/Freeform rebuild
      # paths, where options may have come from an older JSON stamp.  Do not
      # let a legacy string such as "false" turn back into Ruby truthiness
      # after parse_opts has already normalized the dialog payload.
      panel_direction = opts.key?(:panel_direction) ?
        legacy_boolean(opts[:panel_direction], false) : true
      texture_direction = opts[:texture_direction].to_s == 'horizontal' ? 'horizontal' : 'vertical'
      count = 0
      FINISH_SLOT_ORDER.each do |scope|
        identity = slots[scope] || slots[scope.to_sym]
        next unless identity.is_a?(Hash)

        ftype = identity['type'] || identity[:type]
        fvalue = identity['value'] || identity[:value]
        next if ftype.to_s.empty? || ftype.to_s == 'asis'

        mat = if scope == active_scope && active_mat
                active_mat
              else
                resolve_finish(model, ftype, fvalue)
              end
        next unless mat

        # The currently exposed finish scopes all describe manufactured boards.
        # Type the source before directional painting creates visual tone
        # variants, so those variants inherit the same OCL stock category.
        Builder.apply_opencutlist_type(mat, Builder::OCL_TYPE_SHEET_GOOD)
        case scope
        when 'full'
          count += paint_cabinet(container, mat, 'full', carc_mat, panel_direction,
                                 texture_direction, opts)
        when 'fronts'
          count += paint_front_zone(container, mat, true, panel_direction,
                                    texture_direction, opts)
        when 'fronts_only'
          count += paint_front_zone(container, mat, false, panel_direction,
                                    texture_direction, opts)
        else
          count += paint_finish_scope(container, mat, scope, opts)
        end
      end
      count
    rescue StandardError => e
      puts "[Kitchen Crafter] configured finish slots failed: #{e.message}"
      0
    end

    # --- Build + place a spec (a preset or a custom cabinet) -----------------
    # Build one finished cabinet definition inside an operation the caller has
    # already opened. Shared by Place (one drop) and Draw (a run of instances),
    # so both paths stamp, finish and OpenCutList-type a cabinet identically.
    # Returns nil when the builder produced nothing; the caller owns the abort.
    def self.build_cabinet_definition(model, spec, style, ftype, fvalue, opts)
      opts = (opts || {}).merge(ftype: ftype, fvalue: fvalue)   # stamp the finish so Update can restore it
      active_mat = resolve_finish(model, ftype, fvalue)
      active_mat = apply_texture_controls(active_mat, opts)
      front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                    active_mat
                  else
                    front_material_for(model, ftype, fvalue, opts)
                  end
      defn = Builder.build(model, spec, valid_style(style), front_mat, opts)
      return nil unless defn

      apply_configured_finish_slots(defn, model, opts, active_mat)
      stamp_extended_options(defn, opts)
      # Finish slots run after Builder.build, so type the final material tree
      # rather than leaving newly applied stock as OpenCutList "Unknown".
      Builder.tag_opencutlist_materials(defn)
      defn
    end

    def self.place_spec(spec, style, ftype, fvalue, opts)
      if spec && spec[:category].to_s == IslandBuilder::CATEGORY
        raise ArgumentError, 'Island payloads must be built through the island workflow.'
      end

      model = active_model_or_notify('building a cabinet')
      return false unless model

      preview = DrawTool.canonical_spec(spec)
      depth, height = DrawTool.footprint(preview)
      solid = CabinetPlacementTool.box(preview[:width], depth, height)
      CabinetPlacementTool.start(model, 'Place Cabinet', [solid]) do
        defn = build_cabinet_definition(model, spec, style, ftype, fvalue, opts)
        raise build_failure_message('the cabinet', Builder) unless defn
        defn
      end
    rescue StandardError => e
      KitchenCrafter.log_error('start cabinet placement', e)
      UI.messagebox("Could not start cabinet placement: #{e.message}")
      false
    end

    # Convert a stored user (custom) preset hash into Builder.build arguments:
    # [spec, style, ftype, fvalue, opts]. Shared by place_cabinet and the
    # thumbnail generator so custom cards render exactly as they place.
    def self.saved_front_name(value)
      return Builder::COMBI_MICROWAVE_595_FRONT if value.to_s == Builder::LEGACY_COMBI_MICROWAVE_595_FRONT
      return Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT if value.to_s == Builder::LEGACY_FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
      value
    end

    def self.user_preset_build_args(up)
      unless up.is_a?(Hash)
        raise ArgumentError, 'Saved preset must be an object.'
      end

      # `place_cabinet` resolves a preset by key directly from persisted JSON.
      # Recognized fixed profiles are recoverable even when a stale cloud copy
      # carries hostile dimensions/category/count fields: the profile owns the
      # geometry. Ordinary saved cabinets retain the strict validation below.
      o = up['opts'].is_a?(Hash) ? up['opts'] : {}
      saved_profile = saved_base_blind_drawer_door_profile(up, o)
      fixed_spec = saved_profile ?
        canonical_saved_base_blind_drawer_door_spec(saved_profile) : nil

      if fixed_spec
        preset_width = fixed_spec[:width]
        preset_height = fixed_spec[:height]
        preset_depth = fixed_spec[:depth]
        preset_drawers = fixed_spec[:drawers]
        preset_category = fixed_spec[:category]
        preset_front = fixed_spec[:front].to_s
        rows = nil
      else
        preset_width = user_preset_dimension(up, 'width')
        preset_height = user_preset_dimension(up, 'height')
        preset_depth = user_preset_dimension(up, 'depth')
        rows_raw = up.key?('rows') ? up['rows'] : up[:rows]
        preset_drawers = strict_non_negative_integer(
          up['drawers'], 3, Builder::MAX_CABINET_DRAWERS,
          'Saved preset drawers'
        )
        preset_category = canonical_enum_value(
          up['category'] || up[:category], VISIBLE_CATEGORIES, 'Base',
          'Saved preset category'
        )
        preset_front = canonical_enum_value(
          saved_front_name(up.key?('front') ? up['front'] : up[:front]), FRONT_KINDS, 'door',
          'Saved preset front'
        )
        if %w[custom display].include?(preset_front) && !rows_raw.nil? &&
           !rows_raw.is_a?(Array)
          raise ArgumentError, 'Saved custom rows must be an array.'
        end
        rows = if %w[custom display].include?(preset_front) &&
                  rows_raw.is_a?(Array)
                 if rows_raw.empty?
                   raise ArgumentError, 'Saved custom rows must not be empty.'
                 end
                 if rows_raw.length > 32
                   raise ArgumentError,
                         'Saved custom rows support at most 32 sections.'
                 end

                 rows_raw.map { |r|
                   unless r.is_a?(Hash)
                     raise ArgumentError,
                           'Saved custom rows must contain objects.'
                   end

                   t = custom_row_type!(
                     r['type'] || r[:type], 'Saved custom row'
                   )
                   minimum_height = t == 'oven' ?
                     Builder::CUSTOM_APPL_ROW_MIN_H : 50.0
                   raw_height = r.key?('height') ? r['height'] : r[:height]
                   row = {
                     type: t,
                     height: clampn(
                       raw_height, minimum_height, 2400, minimum_height
                     )
                   }
                   raw_shelves = r.key?('shelves') ?
                     r['shelves'] : r[:shelves]
                   unless raw_shelves.nil?
                     row[:shelves] = strict_non_negative_integer(
                       raw_shelves, 0, Builder::MAX_CABINET_SHELVES,
                       'Saved custom row shelves'
                     )
                   end
                   # Preserve a glazed per-section front in saved layouts.
                   raw_style = r.key?('style') ? r['style'] : r[:style]
                   if %w[shaker glass].include?(raw_style.to_s)
                     row[:style] = raw_style.to_s
                   end
                   row
                 }.select { |r| r[:height] >= 50 }
               end
      end
      spec = {
        category: preset_category, width: preset_width, height: preset_height,
        depth: preset_depth,
        front: preset_front.to_sym,
        blind_door_width: up['blind_door_width'],
        product_model: up['product_model'],
        blind_profile: up['blind_profile'],
        system_depth: up['system_depth_mm'],
        corner_projection: up['corner_projection_mm'],
        corner_frame_width: up['corner_frame_width_mm'],
        corner_setback: up['corner_setback_mm'],
        cover_panel_stock_width: up['cover_panel_stock_width_mm'],
        cover_panel_fixed_cut_width: up['cover_panel_fixed_cut_width_mm'],
        corner_filler_depth: up['corner_filler_depth_mm'],
        corner_fitting_clearance: up['corner_fitting_clearance_mm'],
        wall_blind_geometry_revision: up['wall_blind_geometry_revision'],
        body_depth: up['body_depth_mm'],
        rail_depth: up['rail_depth_mm'],
        clearance_width: up['clearance_width_mm'],
        shelf_width: up['shelf_width_mm'],
        shelf_depth: up['shelf_depth_mm'],
        rows: rows,
        drawers: preset_drawers, wall: legacy_boolean(up['wall'], false),
        drawer_profile: up['drawer_profile'],
        plinth_h: up['plinth_h'],
        appliance_model: up['appliance_model'],
        name: up['name']
      }
      spec = fixed_spec.merge(name: up['name']) if fixed_spec
      # `read_catalog` deliberately keeps a malformed saved `opts` value as an
      # empty options hash so the card remains recoverable.  Use that same
      # fail-safe here: a stale/hand-edited preset should rebuild with defaults,
      # not raise `String#[]`/`Array#[]` errors after the user clicks it.
      if fixed_spec
        preset_shelves = fixed_spec[:shelves]
        preset_option_drawers = fixed_spec[:drawers]
      else
        preset_shelves = o['shelves'].nil? ? nil :
          strict_non_negative_integer(
            o['shelves'], 0, Builder::MAX_CABINET_SHELVES,
            'Saved preset shelves'
          )
        preset_option_drawers = o['drawers'].nil? ? nil :
          strict_non_negative_integer(
            o['drawers'], 0, Builder::MAX_CABINET_DRAWERS,
            'Saved preset drawers'
          )
      end
      opts = { shelves: preset_shelves, hinge: o['hinge'], doors: o['doors'],
               drawers: preset_option_drawers, mat_mode: o['mat_mode'],
               appliance_model: up['appliance_model'] || o['appliance_model'],
               panel_direction: o.key?('panel_direction') ?
                 legacy_boolean(o['panel_direction'], false) : true,
               texture_direction: o['texture_direction'].to_s == 'horizontal' ? 'horizontal' : 'vertical',
               handle_style: o['handle_style'], handle_size: o['handle_size'], handle_color: o['handle_color'],
               open_preview: o['open_preview'],
               open: o['open'], hide_interior: legacy_boolean(o['hide_interior'], false),
               base: o['base'],
               countertop: legacy_boolean(o['countertop'], false),
               sink: legacy_boolean(o['sink'], false),
               plinth: o.key?('plinth') ? legacy_boolean(o['plinth'], false) : nil }
      EXTENDED_OPTION_KEYS.each do |key|
        raw = o[key.to_s]
        raw = (JSON.parse(raw) rescue KitchenCrafter.swallow('main.rb:1620', {})) if %i[finish_slots].include?(key) && raw.is_a?(String)
        opts[key] = raw unless raw.nil?
      end
      normalize_finish_option_scopes!(opts)
      if fixed_spec
        opts = Builder.effective_base_blind_drawer_door_options(spec, opts)
      end
      [spec, up['style'], up['ftype'], up['fvalue'], opts]
    end

    # Saved designs own their construction and finish, while explicitly sent
    # session display preferences apply to every placement from the dialog.
    def self.apply_saved_preset_preferences(opts, opts_json)
      return opts if opts_json.nil? || opts_json.to_s.strip.empty?

      current = JSON.parse(opts_json)
      return opts unless current.is_a?(Hash)

      result = opts.dup
      if current.key?('show_appliance_models')
        result[:show_appliance_models] = legacy_boolean(
          current['show_appliance_models'], true
        )
      end
      if current.key?('hide_interior')
        result[:hide_interior] = legacy_boolean(current['hide_interior'], false)
        result[:open] = 0.0 if result[:hide_interior]
      end
      result
    rescue JSON::ParserError => e
      puts "[Kitchen Crafter] saved preset display preferences ignored: #{e.message}"
      opts
    end

    # Place a catalog preset, or a user-saved preset (which carries its own
    # style/finish/options so it reproduces exactly as saved).
    def self.place_cabinet(key, style, ftype, fvalue, opts_json = nil)
      args = resolve_catalog_args(key, style, ftype, fvalue, opts_json)
      return UI.messagebox("Unknown cabinet preset: #{key}") unless args

      place_spec(*args)
    end

    # [spec, style, ftype, fvalue, opts] for a catalog or user-saved preset key,
    # or nil when the key is unknown. Saved presets carry their own
    # style/finish/options so they reproduce exactly as saved.
    def self.resolve_catalog_args(key, style, ftype, fvalue, opts_json = nil)
      up = user_preset(key)
      if up
        spec, u_style, u_ftype, u_fvalue, opts = user_preset_build_args(up)
        opts = apply_saved_preset_preferences(opts, opts_json)
        return [spec, u_style, u_ftype, u_fvalue, opts]
      end
      p = preset(key)
      return nil unless p

      opts = parse_opts(opts_json, true)
      # The drawer count is part of the card's identity ("4-drawer") — don't
      # let the panel's generic Drawers option silently override it.
      opts[:drawers] = p[:drawers] if p[:drawers]
      # A floor-standing dishwasher has no carcass sides, so a placed module
      # gets finished end panels unless the user already chose some.
      if p[:front].to_s == 'built_in_dishwasher_598' &&
         %w[none].include?(opts[:left_side_panel].to_s.empty? ? 'none' : opts[:left_side_panel].to_s) &&
         %w[none].include?(opts[:right_side_panel].to_s.empty? ? 'none' : opts[:right_side_panel].to_s)
        opts[:left_side_panel] = 'end'
        opts[:right_side_panel] = 'end'
      end
      [p.dup, style, ftype, fvalue, opts]
    end

    # Draw workflow: hand the picked cabinet to the draw tool instead of
    # dropping one instance. `spec_json` is set when the dialog is drawing an
    # edited preview rather than a stable catalog key (same rule as Place).
    def self.draw_cabinet(key, spec_json, style, ftype, fvalue, opts_json = nil)
      model = active_model_or_notify('drawing cabinets')
      return false unless model

      if spec_json.to_s.strip.empty?
        args = resolve_catalog_args(key, style, ftype, fvalue, opts_json)
        return UI.messagebox("Unknown cabinet preset: #{key}") unless args
      else
        raw = JSON.parse(spec_json)
        args = [spec_from_json(raw), style, ftype, fvalue, parse_opts(opts_json, true)]
      end
      spec, d_style, d_ftype, d_fvalue, opts = args
      if spec && spec[:category].to_s == IslandBuilder::CATEGORY
        raise ArgumentError, 'Islands are placed, not drawn. Use Place for an island.'
      end

      stop_set_draw
      DrawTool.start(model, spec: spec, style: d_style, ftype: d_ftype,
                            fvalue: d_fvalue, opts: opts)
      focus_model_window
      true
    rescue StandardError => e
      msg = "[Kitchen Crafter] Could not start drawing: #{e.message}"
      puts msg
      UI.messagebox(msg)
      false
    end

    def self.stop_draw
      model = Sketchup.active_model
      DrawTool.stop(model) if model
    end

    def self.custom_kitchen_sets
      library = UserData.read_json('kitchen_sets.json',
        { 'schema_id' => 'kcs.custom_kitchen_sets', 'version' => 1, 'sets' => [] })
      unless library.is_a?(Hash) && library['schema_id'] == 'kcs.custom_kitchen_sets' &&
             library['version'] == 1 && library['sets'].is_a?(Array) && library['sets'].length <= 100
        raise ArgumentError, 'The custom Sets library is invalid; its file has been preserved.'
      end
      items = library['sets'].map { |draft| KitchenSets.custom_catalog_item(draft) }
      ids = items.map { |item| item['id'] }
      unless ids.uniq.length == ids.length && ids.all? { |id| KitchenSets::CUSTOM_ID_PATTERN.match(id) }
        raise ArgumentError, 'The custom Sets library contains invalid or duplicate IDs.'
      end
      items
    end

    def self.notify_set_draw_finished(draft, token, error = nil)
      return unless @dialog && @dialog_ready
      @dialog.execute_script("window.CM && CM.kitchenSetDrawFinished && CM.kitchenSetDrawFinished(#{JSON.generate(draft)},#{token.to_json},#{error.to_json});")
    rescue StandardError => failure
      KitchenCrafter.log_error('set draw notification', failure)
    end

    def self.draw_kitchen_set(payload, style, ftype, fvalue, opts_json, token)
      model = active_model_or_notify('drawing a kitchen set')
      unless model
        notify_set_draw_finished(nil, token, 'Open a model before drawing a set.')
        return false
      end
      draft = JSON.parse(payload.to_s)
      opts = parse_opts(opts_json, true).merge(ftype: ftype, fvalue: fvalue)
      settings = auto_build_settings(style, opts)
      KitchenSets.recipe(draft, settings)
      close_active_contexts(model)
      DrawTool.stop(model)
      LinePreview.stop if defined?(LinePreview) && LinePreview.active?
      commit = lambda do |fitted, recipe, frame|
        place_drawn_kitchen_set(model, recipe, frame, style, ftype, fvalue, opts)
      end
      finished = lambda { |fitted| notify_set_draw_finished(fitted, token) }
      SetDrawTool.start(model, draft, settings, commit, finished)
      Sketchup.status_text = "Kitchen Crafter: #{SetDrawTool.tool.instructions}"
      focus_model_window
      true
    rescue StandardError => error
      KitchenCrafter.log_error('start kitchen set drawing', error)
      notify_set_draw_finished(nil, token, error.message)
      false
    end

    def self.stop_set_draw
      owner = SetDrawTool.tool
      SetDrawTool.stop(owner.model) if owner && owner.active?
    end

    def self.place_drawn_kitchen_set(model, recipe, frame, style, ftype, fvalue, opts)
      if Sketchup.respond_to?(:active_model) && !Sketchup.active_model.equal?(model)
        raise 'The active model changed. Start drawing this set again.'
      end
      operation_open = false
      model.start_operation('Draw Kitchen Set', true)
      operation_open = true
      active_mat = apply_texture_controls(resolve_finish(model, ftype, fvalue), opts)
      front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                    active_mat
                  else
                    front_material_for(model, ftype, fvalue, opts)
                  end
      defn = build_auto_layout_definition(model, recipe, style, front_mat, opts)
      raise 'The drawn kitchen set could not be built.' unless defn
      apply_configured_finish_slots(defn, model, opts, active_mat)
      Builder.tag_opencutlist_materials(defn)
      point = Geom::Point3d.new(frame['origin_mm'].map { |v| v * Builder::MM })
      x_axis = Geom::Vector3d.new(frame['x_axis'][0], frame['x_axis'][1], 0)
      y_axis = Geom::Vector3d.new(frame['y_axis'][0], frame['y_axis'][1], 0)
      transform = Geom::Transformation.axes(point, x_axis, y_axis, Geom::Vector3d.new(0,0,1))
      instance = model.entities.add_instance(defn, transform) # rubocop:disable SketchupSuggestions/ModelEntities -- the picked layout is anchored in model coordinates
      raise 'The drawn kitchen set could not be placed.' unless instance
      model.commit_operation
      operation_open = false
      model.selection.clear
      model.selection.add(instance)
      instance
    rescue StandardError
      model.abort_operation if operation_open
      raise
    end

    def self.kitchen_set_catalog
      @kitchen_sets_library_error = nil
      KitchenSets.catalog + custom_kitchen_sets
    rescue StandardError => error
      KitchenCrafter.log_error('load custom kitchen sets', error)
      @kitchen_sets_library_error = error.message
      KitchenSets.catalog
    end

    def self.save_kitchen_set(payload)
      input = payload.is_a?(String) ? JSON.parse(payload) : LayoutContract.deep_copy(payload)
      UserData.with_library_lock(UserData.json_path('kitchen_sets.json')) do
        existing = custom_kitchen_sets
        key = input['preset_id'].to_s
        if key == 'custom'
          raise ArgumentError, 'The Sets library already has 100 designs.' if existing.length >= 100
          begin
            key = "user_set_#{Time.now.to_i}_#{rand(1_000_000_000)}"
          end while existing.any? { |item| item['id'] == key }
          input['preset_id'] = key
        elsif !existing.any? { |item| item['id'] == key }
          raise ArgumentError, 'That saved set no longer exists. Save a new copy instead.'
        end
        item = KitchenSets.custom_catalog_item(input)
        updated = existing.reject { |saved| saved['id'] == key } + [item]
        UserData.write_json('kitchen_sets.json',
          { 'schema_id' => 'kcs.custom_kitchen_sets', 'version' => 1,
            'sets' => updated.map { |saved| saved['draft'] } })
        item
      end
    end

    # Build a spec hash (mm, symbol keys) from a JSON spec from the panel.
    FRONT_KINDS = %w[door drawers oven_housing built_in_dishwasher_598 under_counter_fridge pullout_waste_sorting_600 under_sink_waste_sorting_600 oven_micro pantry pantry_pullout fridge_freezer blind countertop cooktop_600 cooktop_400 gas_hob_600 gas_hob_780 built_in_combi_microwave_595 integrated_hood_600 wall_mounted_hood_598 hood_wall_low hood_wall_high open_shelf plinth_panel filler freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595 freestanding_cooker_600 freestanding_washing_machine_600 custom glass_door display].freeze

    def self.spec_from_json(h)
      raise ArgumentError, 'Cabinet specification must be an object.' unless h.is_a?(Hash)

      if h.is_a?(Hash) && (h['category'] || h[:category]).to_s == IslandBuilder::CATEGORY
        raise ArgumentError, 'Island payloads must be parsed by IslandBuilder.'
      end

      raw_category = h.key?('category') ? h['category'] : h[:category]
      cat = canonical_enum_value(
        raw_category, VISIBLE_CATEGORIES, 'Base', 'Cabinet category'
      )

      if cat == 'Accessories'
        raw_front = (h.key?('front') ? h['front'] : h[:front]).to_s
        if raw_front == Builder::LEGACY_COMBI_MICROWAVE_595_FRONT
          raw_front = Builder::COMBI_MICROWAVE_595_FRONT
        end
        if raw_front == Builder::LEGACY_FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
          raw_front = Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
        end
        front = canonical_enum_value(
          raw_front, FRONT_KINDS, 'countertop', 'Accessory front'
        ).to_sym
        if [Builder::FREESTANDING_FRIDGE_836_FRONT,
            Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT,
            Builder::FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT].include?(front.to_s)
          return Builder.normalize_fixed_product_spec(
            category: 'Accessories',
            front: front
          )
        end
        if front.to_s == Builder::FREESTANDING_COOKER_600_FRONT
          return Builder.normalize_fixed_product_spec(
            category: 'Accessories',
            front: front
          )
        end
        if front.to_s == Builder::FREESTANDING_WASHING_MACHINE_600_FRONT
          return Builder.normalize_fixed_product_spec(
            category: 'Accessories',
            front: front
          )
        end
        if front.to_s == Builder::COMBI_MICROWAVE_595_FRONT
          return Builder.normalize_fixed_product_spec(
            category: 'Accessories',
            front: front
          )
        end
        if defined?(Builder::UNDER_COUNTER_FRIDGE_FRONT) &&
           front.to_s == Builder::UNDER_COUNTER_FRIDGE_FRONT
          return Builder.normalize_fixed_product_spec(
            category: 'Base',
            front: front,
            width: strict_spec_dimension(h, 'width', 100, 1300, 600, 'Accessory width'),
            height: strict_spec_dimension(h, 'height', 18, 2400, 820, 'Accessory height'),
            depth: strict_spec_dimension(h, 'depth', 6, 1200, 599, 'Accessory depth')
          )
        end
        if Builder::COOKTOP_FRONT_KINDS.include?(front.to_s)
          return Builder.normalize_fixed_product_spec(
            category: 'Accessories',
            front: front
          )
        end
        if front.to_s == Builder::INTEGRATED_HOOD_STANDALONE_FRONT
          return Builder.normalize_fixed_product_spec(
            category: 'Accessories',
            front: front
          )
        end
        return {
          category: 'Accessories',
          width: strict_spec_dimension(h, 'width', 50, 2400, 600, 'Accessory width'),
          height: strict_spec_dimension(h, 'height', 18, 2400, 630, 'Accessory height'),
          depth: strict_spec_dimension(h, 'depth', 6, 1200, 20, 'Accessory depth'),
          front: front,
          drawers: 0,
          wall: false,
          name: "Custom #{front}"
        }
      end

      raw_front = h.key?('front') ? h['front'] : h[:front]
      front = canonical_enum_value(
        raw_front, FRONT_KINDS, 'door', 'Cabinet front'
      ).to_sym
      # Keep the custom JSON boundary compatible with persisted legacy
      # booleans. `"false"` must not opt a corner cabinet into the wall
      # envelope merely because every non-empty Ruby string is truthy.
      wall_corner = (cat == 'Corner') && legacy_boolean(h['wall'], false)
      wall_blind = cat == 'Wall' && front == :blind
      wall_blind_v2 = wall_blind &&
                      h['blind_profile'].to_s == Builder::WALL_BLIND_CORNER_PROFILE
      drawer_door_blind_profile = Builder.base_blind_drawer_door_profile(
        category: cat, front: front, blind_profile: h['blind_profile']
      )
      drawer_door_blind = !drawer_door_blind_profile.nil?
      me188_base = cat == 'Base' && front == :blind &&
                   (h['product_model'].to_s == Builder::ME188_PRODUCT_MODEL ||
                    h['blind_profile'].to_s == Builder::ME188_PROFILE)
      w = if wall_blind_v2
            Builder::WALL_BLIND_CORNER_CONTROL_SPAN
          elsif wall_blind
            # An unprofiled ME 3002 is the shipped legacy 880 mm generic family.
            # Product-model text alone must never opt an existing cabinet into
            # the new 875 mm manufacturing path.
            880.0
          elsif drawer_door_blind
            Builder::BASE_BLIND_DRAWER_DOOR_OVERALL_WIDTH
          elsif me188_base
            Builder::ME188_OVERALL_WIDTH
          else
            strict_spec_dimension(
              h, 'width', 100, 1300,
              cat == 'Corner' ? (wall_corner ? 680 : 880) : 600,
              'Cabinet width'
            )
          end
      if cat == 'Wall' &&
         [Builder::INTEGRATED_HOOD_LOW_FRONT, Builder::INTEGRATED_HOOD_HIGH_FRONT].include?(front.to_s)
        return Builder.normalize_fixed_product_spec(category: 'Wall', front: front)
      end
      if cat == 'Wall' &&
         front.to_s == Builder::WALL_MOUNTED_HOOD_598_FRONT
        return Builder.normalize_fixed_product_spec(
          category: 'Wall', front: front
        )
      end
      rows_raw = h['rows']
      if %i[custom display].include?(front) && !rows_raw.nil? &&
         !rows_raw.is_a?(Array)
        raise ArgumentError, 'Custom cabinet rows must be an array.'
      end
      rows = if %i[custom display].include?(front) && rows_raw.is_a?(Array)
               raise ArgumentError, 'Custom cabinet rows must not be empty.' if rows_raw.empty?
               raise ArgumentError, 'Custom cabinet rows support at most 32 sections.' if rows_raw.length > 32

               rows_raw.map { |r|
                  raise ArgumentError, 'Custom cabinet rows must contain objects.' unless r.is_a?(Hash)

                 t  = custom_row_type!(r['type'] || r[:type], 'Custom row')
                 minimum_height = t == 'oven' ? Builder::CUSTOM_APPL_ROW_MIN_H : 50.0
                  raw_height = r.key?('height') ? r['height'] : r[:height]
                  rh = clampn(raw_height, minimum_height, 2400, minimum_height)
                 row = { type: t, height: rh }
                 raw_shelves = r.key?('shelves') ? r['shelves'] : r[:shelves]
                 row[:shelves] = strict_non_negative_integer(
                   raw_shelves, 0, Builder::MAX_CABINET_SHELVES,
                   'Custom row shelves'
                 ) unless raw_shelves.nil?
                 raw_style = r.key?('style') ? r['style'] : r[:style]
                 row[:style] = raw_style.to_s if %w[shaker glass].include?(raw_style.to_s)
                 row
               }.select { |r| r[:height] >= 50 }
             end
      plinth_h = if cat != 'Wall' && !wall_corner && h['plinth_h']
                   clampn(h['plinth_h'], 40, 200, 80).round
                 end
       blind_door_width = if front == :blind
                            if wall_blind_v2
                              Builder.wall_blind_corner_door_width(
                                h['blind_door_width'] || h['blind_door_width_mm']
                              )
                            elsif wall_blind
                              400.0
                            elsif drawer_door_blind
                              Builder::BASE_BLIND_DRAWER_DOOR_ACCESS_WIDTH
                            elsif me188_base
                              Builder::ME188_DOOR_MODULE_WIDTH
                            else
                              raw = h['blind_door_width']
                              raw.nil? ? nil : clampn(raw, 200, 900, 600)
                            end
                          end
       parsed = {
         category: cat, width: w,
         height: if wall_blind_v2
                   Builder::WALL_BLIND_CORNER_FRAME_HEIGHT
                 elsif wall_blind
                   800.0
                 elsif drawer_door_blind
                   Builder::BASE_BLIND_DRAWER_DOOR_INSTALLED_HEIGHT
                 elsif me188_base
                   Builder::ME188_INSTALLED_HEIGHT
                 else
                   strict_spec_dimension(
                     h, 'height', 150, 4000,
                     (cat == 'Wall' || wall_corner) ? 720 : 880,
                     'Cabinet height'
                   )
                 end,
         depth: if wall_blind_v2
                  Builder::WALL_BLIND_CORNER_FINISHED_DEPTH
                elsif wall_blind
                  389.0
                elsif drawer_door_blind
                  Builder::BASE_BLIND_DRAWER_DOOR_RAIL_DEPTH
                elsif me188_base
                  Builder::ME188_RAIL_DEPTH
                else
                  strict_spec_dimension(
                    h, 'depth', 150, (cat == 'Corner' ? 1300 : 700),
                    cat == 'Corner' ? (wall_corner ? 699 : 899) :
                      (cat == 'Wall' ? 389 : 619),
                    'Cabinet depth'
                  )
                end,
        front: front,
        blind_door_width: blind_door_width,
        product_model: if drawer_door_blind
                         nil
                       elsif me188_base
                         Builder::ME188_PRODUCT_MODEL
                       elsif wall_blind_v2
                         Builder::WALL_BLIND_CORNER_PRODUCT_MODEL
                       else
                         h['product_model']
                       end,
        blind_profile: if drawer_door_blind
                         drawer_door_blind_profile
                       elsif me188_base
                         Builder::ME188_PROFILE
                       elsif wall_blind_v2
                         Builder::WALL_BLIND_CORNER_PROFILE
                       else
                         h['blind_profile']
                       end,
        system_depth: if drawer_door_blind
                        Builder::BASE_BLIND_DRAWER_DOOR_SYSTEM_DEPTH
                      elsif me188_base
                        Builder::ME188_SYSTEM_DEPTH
                      elsif wall_blind_v2
                        Builder::WALL_BLIND_CORNER_SYSTEM_DEPTH
                      else
                        h['system_depth_mm'] || h['system_depth']
                      end,
        corner_projection: wall_blind_v2 ?
          Builder::WALL_BLIND_CORNER_PROJECTION :
          (h['corner_projection_mm'] || h['corner_projection']),
        corner_frame_width: wall_blind_v2 ?
          Builder::WALL_BLIND_CORNER_FRAME_WIDTH : h['corner_frame_width_mm'],
        corner_setback: wall_blind_v2 ?
          Builder::WALL_BLIND_CORNER_CORNER_SETBACK : h['corner_setback_mm'],
        cover_panel_stock_width: wall_blind_v2 ?
          Builder::WALL_BLIND_CORNER_COVER_STOCK_WIDTH :
          h['cover_panel_stock_width_mm'],
        cover_panel_fixed_cut_width: wall_blind_v2 ?
          Builder.wall_blind_corner_fixed_cover_width(blind_door_width) :
          h['cover_panel_fixed_cut_width_mm'],
        corner_filler_depth: wall_blind_v2 ?
          Builder::WALL_BLIND_CORNER_FILLER_DEPTH : h['corner_filler_depth_mm'],
        corner_fitting_clearance: wall_blind_v2 ?
          Builder::WALL_BLIND_CORNER_FITTING_CLEARANCE :
          h['corner_fitting_clearance_mm'],
        wall_blind_geometry_revision: wall_blind_v2 ?
          Builder::WALL_BLIND_CORNER_GEOMETRY_REVISION :
          h['wall_blind_geometry_revision'],
        body_depth: if drawer_door_blind
                      Builder::BASE_BLIND_DRAWER_DOOR_BODY_DEPTH
                    elsif me188_base
                      Builder::ME188_BODY_DEPTH
                    else
                      h['body_depth_mm']
                    end,
        rail_depth: if drawer_door_blind
                      Builder::BASE_BLIND_DRAWER_DOOR_RAIL_DEPTH
                    elsif me188_base
                      Builder::ME188_RAIL_DEPTH
                    else
                      h['rail_depth_mm']
                    end,
        clearance_width: if drawer_door_blind
                           Builder::BASE_BLIND_DRAWER_DOOR_CLEARANCE_WIDTH
                         elsif me188_base
                           Builder::ME188_CLEARANCE_WIDTH
                         else
                           h['clearance_width_mm']
                         end,
        shelf_width: if drawer_door_blind
                       Builder::BASE_BLIND_DRAWER_DOOR_SHELF_WIDTH
                     elsif me188_base
                       Builder::ME188_SHELF_WIDTH
                     else
                       h['shelf_width_mm']
                     end,
        shelf_depth: if drawer_door_blind
                       Builder::BASE_BLIND_DRAWER_DOOR_SHELF_DEPTH
                     elsif me188_base
                       Builder::ME188_SHELF_DEPTH
                     else
                       h['shelf_depth_mm']
                     end,
        rows: rows,
        shelves: if drawer_door_blind
                   drawer_door_blind_profile ==
                     Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE ? 1 : 0
                 elsif h['shelves'].nil?
                   nil
                 else
                   strict_non_negative_integer(
                     h['shelves'], 0, Builder::MAX_CABINET_SHELVES, 'Shelves'
                   )
                 end,
        drawers: if drawer_door_blind
                   1
                 else
                   strict_non_negative_integer(
                     h['drawers'], 3, Builder::MAX_CABINET_DRAWERS, 'Drawers'
                   )
                 end,
        drawer_profile: if h['drawer_profile'].nil? && h[:drawer_profile].nil?
                          nil
                        else
                          Builder.normalized_drawer_profile(
                            h.key?('drawer_profile') ? h['drawer_profile'] : h[:drawer_profile]
                          )
                        end,
        wall: wall_corner || wall_blind,
        plinth_h: plinth_h,
        name: "Custom #{cat} #{display_length(w)}"
      }
      if front == :oven_housing
        parsed[:appliance_model] = Builder.normalized_oven_appliance_model(
          h['appliance_model'] || h[:appliance_model]
        )
      elsif front == :oven_micro
        parsed[:appliance_model] = Builder::STANDARD_OVEN_APPLIANCE_MODEL
      elsif front == :pantry_pullout
        parsed[:category] = 'Tall'
        parsed[:drawers] = 0
        parsed[:shelves] = 0
        parsed[:wall] = false
      end
      if drawer_door_blind
        Builder.normalize_base_blind_drawer_door_spec(parsed)
      elsif front.to_s == Builder::BUILT_IN_DISHWASHER_598_FRONT ||
         (Builder.respond_to?(:waste_sorting_front?) &&
          Builder.waste_sorting_front?(front))
        Builder.normalize_fixed_product_spec(parsed)
      else
        parsed
      end
    end

    # Save the current custom design as a reusable preset card.
    def self.save_preset(spec_json, style, ftype, fvalue, opts_json)
      h = JSON.parse(spec_json)
      s = spec_from_json(h)
      stored_opts = if opts_json.nil? || opts_json.to_s.strip.empty?
                      {}
                    else
                      JSON.parse(opts_json)
                    end
      # A syntactically valid JSON array/scalar is not an options bag. Persist
      # only an object so a saved card cannot appear to succeed while silently
      # losing every finish, hardware, and construction option on reload.
      raise ArgumentError, 'Preset options must be a JSON object.' unless stored_opts.is_a?(Hash)
      saved_profile = saved_base_blind_drawer_door_profile(
        { 'blind_profile' => s[:blind_profile] }, stored_opts
      )
      if saved_profile
        s = canonical_saved_base_blind_drawer_door_spec(saved_profile).merge(
          name: s[:name]
        )
        stored_opts = canonical_saved_base_blind_drawer_door_options(
          saved_profile, stored_opts
        )
      end
      rec = {
        'category' => s[:category], 'width' => s[:width], 'height' => s[:height], 'depth' => s[:depth],
        'front' => s[:front].to_s, 'drawers' => s[:drawers], 'wall' => s[:wall],
        'blind_door_width' => s[:blind_door_width],
        'product_model' => s[:product_model], 'blind_profile' => s[:blind_profile],
        'system_depth_mm' => s[:system_depth], 'body_depth_mm' => s[:body_depth],
        'corner_projection_mm' => s[:corner_projection],
        'corner_frame_width_mm' => s[:corner_frame_width],
        'corner_setback_mm' => s[:corner_setback],
        'cover_panel_stock_width_mm' => s[:cover_panel_stock_width],
        'cover_panel_fixed_cut_width_mm' => s[:cover_panel_fixed_cut_width],
        'corner_filler_depth_mm' => s[:corner_filler_depth],
        'corner_fitting_clearance_mm' => s[:corner_fitting_clearance],
        'wall_blind_geometry_revision' => s[:wall_blind_geometry_revision],
        'rail_depth_mm' => s[:rail_depth], 'clearance_width_mm' => s[:clearance_width],
        'shelf_width_mm' => s[:shelf_width], 'shelf_depth_mm' => s[:shelf_depth],
        'rows' => s[:rows],
        'drawer_profile' => s[:drawer_profile],
        'plinth_h' => s[:plinth_h],
        'appliance_model' => s[:appliance_model],
        'style' => valid_style(style), 'ftype' => ftype, 'fvalue' => fvalue,
        'opts' => stored_opts,
        'name' => (h['name'] && !h['name'].to_s.strip.empty?) ? h['name'].to_s.strip : "#{s[:category]} #{display_dimensions(s[:width], s[:height])} #{valid_style(style)}"
      }
      edit_user_presets do |list|
        rec['key'] = unique_user_preset_key(list)
        list << rec
      end
      # A new card renders its own picture immediately, in its own style and
      # finish (a saved preset always places in those, whatever the catalog-wide
      # style selector says — see place_cabinet).
      rendered = Thumbs.generate_one(
        rec['key'], s, valid_style(style), ftype, fvalue,
        parse_opts(JSON.generate(stored_opts))
      )
      refresh_catalog
      # The preset IS saved either way; only the picture is missing. Say that
      # plainly rather than leaving a silent outline-only card.
      if rendered.nil?
        begin
          notice = 'Preset saved. Its card image could not be rendered, so the card shows a drawn outline — ' \
                   'use Generate Card Images to retry.'
          @dialog.execute_script("window.CM && CM.toast && CM.toast(#{notice.to_json});") if @dialog
        rescue StandardError => notify_error
          puts "[Kitchen Crafter] could not report missing card image: #{notify_error.message}"
        end
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] save_preset failed: #{e.message}"
      error_message = "Preset was not saved: #{e.message}"
      @dialog.execute_script("window.CM && CM.flashError && CM.flashError(#{error_message.to_json});") if @dialog
    end

    # --- Configurator files -------------------------------------------------
    # A Configurator file is deliberately a portable JSON snapshot rather than
    # a SketchUp component. It keeps the authoritative auto/freeform recipe,
    # the visible planning inputs, and the shared finish/construction options
    # together so a reset or regeneration can be undone by loading the file.
    def self.validate_config_file!(payload)
      unless payload.is_a?(Hash) && payload['schema_id'].to_s == CONFIG_FILE_SCHEMA
        raise 'This is not a Kitchen Crafter configuration file.'
      end
      unless payload['version'].is_a?(Numeric) &&
             payload['version'].to_f == CONFIG_FILE_VERSION.to_f
        raise "Unsupported Kitchen Crafter configuration version: #{payload['version']}"
      end

      recipe = payload['recipe']
      unless recipe.is_a?(Hash) &&
             %w[kcs.auto_layout_recipe kcs.freeform_scene].include?(recipe['schema_id'].to_s)
        raise 'The configuration does not contain a supported kitchen layout.'
      end

      is_freeform = recipe['schema_id'].to_s == FreeformScene::SCHEMA_ID
      normalized = if is_freeform
                     FreeformScene.parse(recipe)
                   else
                     migrated = LayoutMigration.migrate_faulty_l_corner(recipe)
                     LayoutRecipe.parse(migrated)
                   end
      payload['recipe'] = normalized

      %w[freeform manual scratch].each do |key|
        next unless payload.key?(key)
        unless payload[key] == true || payload[key] == false
          raise "Configuration field #{key} must be true or false."
        end
      end
      if payload.key?('freeform') && payload['freeform'] != is_freeform
        raise 'The configuration workflow does not match its recipe schema.'
      end
      payload['freeform'] = is_freeform

      if payload.key?('line_room_side_confirmed') &&
         !payload['line_room_side_confirmed'].nil? &&
         payload['line_room_side_confirmed'] != true &&
         payload['line_room_side_confirmed'] != false
        raise 'Configuration field line_room_side_confirmed must be true, false, or null.'
      end
      if payload.key?('request') && !payload['request'].nil? &&
         !payload['request'].is_a?(Hash)
        raise 'The configuration planning request must be an object.'
      end
      request = payload['request'].is_a?(Hash) ? payload['request'] : {}
      maximum_request_length = is_freeform ? FreeformScene::MAX_RUN_LENGTH_MM :
                                             LayoutRecipe::MAX_LAYOUT_LENGTH_MM
      # Validate every supplied non-null field before normalizing it. Geometry
      # is ultimately owned by the exact recipe, but an oversized stale field
      # still makes the file invalid rather than becoming a validation bypass.
      supplied_request = {}
      request.each_pair do |key, value|
        supplied_request[key] = value unless value.nil?
      end
      validate_config_request!(supplied_request, maximum_request_length)
      reconstructed_request = config_request_from_recipe(normalized, is_freeform)
      geometry_keys = %w[
        run_length leg_b_length leg_c_length peninsula_length shape
      ]
      supplied_request.each_pair do |key, value|
        # JSON null is an absent legacy field, not permission to retain the
        # previous Configurator document's visible control value.
        # Room geometry and shape come from the normalized recipe. Trusting a
        # stale request copy made the controls describe a different kitchen
        # from the 2D/3D document that Generate consumed verbatim.
        reconstructed_request[key] = value unless geometry_keys.include?(key)
      end
      # The sink/cooking separation is a hard safety invariant. An older
      # config may still carry the removed adjacent/random value, so do not let
      # the stale request overlay reintroduce it after recipe reconstruction.
      unless is_freeform
        reconstructed_request['oven_sink_gap'] = 'one_cabinet'
      end
      payload['request'] = reconstructed_request
      validate_config_request!(
        payload['request'],
        maximum_request_length
      ) if payload.key?('request')
      if payload.key?('options') && !payload['options'].nil? &&
         !payload['options'].is_a?(Hash)
        raise 'The configuration options must be an object.'
      end
      selected_lines = payload['selected_line_data']
      unless selected_lines.nil?
        if is_freeform || !selected_lines.is_a?(Hash)
          raise 'The configuration contains invalid selected-line geometry.'
        end
        picked_planning_request(selected_lines)
      end
      validate_config_finish!(payload['finish'], 'finish') if payload.key?('finish')
      validate_config_finish_slots!(payload['finish_slots'], 'finish_slots')
      options = payload['options']
      if options.is_a?(Hash)
        validate_config_finish_slots!(options['finish_slots'], 'options.finish_slots')
      end
      true
    end

    def self.config_request_from_recipe(recipe, is_freeform)
      controls = if is_freeform
                   FreeformBuilder.edit_payload(
                     FreeformBuilder::SCENE_ATTRIBUTE => JSON.generate(recipe)
                   )
                 else
                   LayoutBuilder.edit_payload(
                     LayoutBuilder::ADICT_ROLE => 'root',
                     LayoutBuilder::RECIPE_ATTRIBUTE => JSON.generate(recipe)
                   )
                 end
      controls ||= {}
      keys = %w[
        run_length leg_b_length leg_c_length peninsula_length shape seed
        fridge_side fridge_model sink_selection sink_gap tall_cabinet_policy
        tall_cabinet_type sink_leg cooking_leg
        feng_shui oven_sink_gap hood_type dishwasher_policy layout_priority
        corner_access base_storage_front planning_profile cooks
      ]
      request = {}
      keys.each { |key| request[key] = controls[key] if controls.key?(key) }
      request['feng_shui'] = true if request['feng_shui'].nil?
      request['sink_gap'] = 'one_cabinet' if request['sink_gap'].nil?
      request['tall_cabinet_policy'] = 'omit' if request['tall_cabinet_policy'].nil?
      request['tall_cabinet_type'] = 'oven_micro' if request['tall_cabinet_type'].nil?
      # Reconstructing controls from an older payload must never put the removed
      # unsafe choice back into a new planning request.
      request['oven_sink_gap'] = 'one_cabinet'
      request
    end

    def self.validate_config_request!(request, maximum_length = LayoutRecipe::MAX_LAYOUT_LENGTH_MM)
      return true if request.nil?

      unless request.is_a?(Hash)
        raise 'The configuration planning request must be an object.'
      end
      {
        'run_length' => [0.001, maximum_length.to_f],
        'leg_b_length' => [0.0, maximum_length.to_f],
        'leg_c_length' => [0.0, maximum_length.to_f],
        'peninsula_length' => [0.0, maximum_length.to_f]
      }.each_pair do |key, bounds|
        next unless request.key?(key)
        value = request[key]
        unless value.is_a?(Numeric) && value.to_f.finite? &&
               value.to_f >= bounds[0] && value.to_f <= bounds[1]
          raise "Configuration request #{key} is outside the supported range."
        end
      end
      if request.key?('seed')
        seed = request['seed']
        unless seed.is_a?(Numeric) && seed.to_f.finite? &&
               seed.to_i.to_f == seed.to_f && seed.to_i.abs <= 2_147_483_647
          raise 'Configuration request seed must be a bounded whole number.'
        end
      end
      enum_defaults = {
        'shape' => 'straight',
        'fridge_side' => 'right',
        'fridge_model' => 'integrated_fridge_freezer_540',
        'sink_selection' => 'auto',
        'sink_gap' => 'one_cabinet',
        'tall_cabinet_policy' => 'omit',
        'tall_cabinet_type' => 'oven_micro',
        'sink_leg' => 'auto',
        'cooking_leg' => 'auto',
        'oven_sink_gap' => 'one_cabinet',
        'hood_type' => 'integrated',
        'dishwasher_policy' => 'auto',
        'layout_priority' => 'balanced',
        'corner_access' => 'auto',
        'base_storage_front' => 'drawers',
        'planning_profile' => 'nkba_public',
        'cooks' => 'one'
      }
      enum_defaults.each_pair do |key, fallback|
        request[key] = fallback if request.key?(key) && request[key].to_s.empty?
      end
      {
        'shape' => %w[straight l u galley g],
        'fridge_side' => %w[left right random],
        'fridge_model' => %w[
          integrated_fridge_freezer_540 integrated_fridge_freezer_1200
          freestanding_fridge_836 top_freezer_700 bottom_freezer_595
        ],
        'sink_selection' => %w[legacy auto apron_ceramic quartz_double_760],
        'sink_gap' => %w[adjacent one_cabinet random],
        'tall_cabinet_policy' => %w[auto include omit],
        'tall_cabinet_type' => %w[regular oven oven_micro],
        'sink_leg' => %w[auto long short],
        'cooking_leg' => %w[auto long short opposite_sink],
        'oven_sink_gap' => %w[adjacent one_cabinet random],
        'hood_type' => %w[integrated exterior],
        'dishwasher_policy' => %w[legacy auto include omit],
        'layout_priority' => %w[balanced prep storage],
        'corner_access' => %w[auto 300 400],
        'base_storage_front' => %w[drawers doors drawer_door],
        'planning_profile' => %w[nkba_public european_metric],
        'cooks' => %w[one multiple]
      }.each_pair do |key, accepted|
        next unless request.key?(key)
        unless accepted.include?(request[key].to_s)
          raise "Configuration request #{key} is not supported."
        end
      end
      if request.key?('feng_shui') &&
         request['feng_shui'] != true && request['feng_shui'] != false
        raise 'Configuration request feng_shui must be true or false.'
      end
      true
    end

    def self.validate_config_finish!(finish, label = 'finish')
      return if finish.nil?

      unless finish.is_a?(Hash)
        raise "#{label} must be an object."
      end
      type = finish['type'].to_s
      unless %w[asis color material].include?(type)
        raise "#{label} has an unsupported type."
      end

      value = finish['value']
      unless value.nil? || value.is_a?(String)
        raise "#{label}.value must be text."
      end
      if type == 'color' && (value.nil? || value !~ FINISH_COLOR_PATTERN)
        raise "#{label}.value must be a six-digit hex colour."
      end

      color = finish['color']
      unless color.nil? || (color.is_a?(String) && color =~ FINISH_COLOR_PATTERN)
        raise "#{label}.color must be a six-digit hex colour."
      end

      texture = finish['tex']
      unless texture.nil?
        unless texture.is_a?(String)
          raise "#{label}.tex must be text."
        end
        if texture.bytesize > MAX_FINISH_TEXTURE_URI_LENGTH ||
           texture !~ FINISH_TEXTURE_URI_PATTERN
          raise "#{label}.tex must be a bounded PNG, JPEG, or BMP data URI."
        end
      end

      label_value = finish['label']
      unless label_value.nil? || label_value.is_a?(String)
        raise "#{label}.label must be text."
      end
      true
    end

    def self.validate_config_finish_slots!(slots, label)
      return if slots.nil?
      unless slots.is_a?(Hash)
        raise "#{label} must be an object."
      end

      %w[fronts_only fronts full].each do |scope|
        validate_config_finish!(slots[scope], "#{label}.#{scope}") if slots.key?(scope)
      end
      true
    end

    def self.config_error(message)
      return unless @dialog

      @dialog.execute_script(
        "window.CM && CM.flashError && CM.flashError(#{message.to_s.to_json});"
      )
    rescue StandardError => e
      puts "[Kitchen Crafter] could not report configuration error: #{e.message}"
    end

    def self.replace_file(temporary, path)
      File.rename(temporary, path)
    end

    def self.atomic_write_file(path, contents)
      directory = File.dirname(path.to_s)
      basename = File.basename(path.to_s)
      temporary = File.join(
        directory,
        ".#{basename}.tmp-#{Process.pid}-#{Thread.current.object_id}"
      )
      File.open(temporary, 'wb') do |file|
        file.write(contents)
        file.flush
        begin
          file.fsync
        rescue SystemCallError, IOError
          KitchenCrafter.report_rescue('main.rb:1863')
          # Same-directory rename still prevents a partial file becoming live
          # on filesystems that do not expose fsync to SketchUp's Ruby.
        end
      end
      replace_file(temporary, path)
      path
    ensure
      if defined?(temporary) && temporary && File.exist?(temporary)
        File.delete(temporary) rescue KitchenCrafter.swallow('main.rb:1872')
      end
    end

    def self.save_config_file(config_json)
      payload = JSON.parse(config_json.to_s)
      validate_config_file!(payload)
      base = payload['name'].to_s.strip.gsub(/[^0-9A-Za-z._-]+/, '_')
      base = 'kitchen_configuration' if base.empty?
      base = "#{base}.kcsconfig.json" unless base =~ /\.json\z/i
      path = UI.savepanel('Save Kitchen Crafter configuration', '', base)
      return nil unless path && !path.to_s.empty?
      path = "#{path}.kcsconfig.json" unless path.to_s =~ /\.json\z/i

      atomic_write_file(path, JSON.pretty_generate(payload))
      if @dialog
        notice = "Configuration saved: #{File.basename(path)}"
        @dialog.execute_script("window.CM && CM.toast && CM.toast(#{notice.to_json});")
      end
      path
    rescue StandardError => e
      puts "[Kitchen Crafter] save_config_file failed: #{e.message}"
      config_error("Configuration was not saved: #{e.message}")
      nil
    end

    # Read only one byte beyond the accepted limit so an oversized import can
    # be rejected without allocating an unbounded string first.
    def self.read_config_file(path)
      raw = File.open(path, 'rb') do |file|
        file.read(MAX_CONFIG_FILE_BYTES + 1)
      end
      raw.force_encoding(Encoding::UTF_8) if raw.respond_to?(:force_encoding)
      raw
    end

    def self.load_config_file
      path = UI.openpanel(
        'Load Kitchen Crafter configuration', '',
        'Kitchen Crafter configuration|*.kcsconfig.json;*.json||'
      )
      return nil unless path && File.exist?(path)

      raw = read_config_file(path)
      raise 'The configuration file is too large.' if raw.bytesize > MAX_CONFIG_FILE_BYTES

      payload = JSON.parse(raw)
      validate_config_file!(payload)
      if @dialog
        @dialog.execute_script(
          "window.CM && CM.loadConfiguratorConfig && " \
          "CM.loadConfiguratorConfig(#{JSON.generate(payload)});"
        )
      end
      path
    rescue StandardError => e
      puts "[Kitchen Crafter] load_config_file failed: #{e.message}"
      config_error("Configuration could not be loaded: #{e.message}")
      nil
    end

    def self.delete_preset(key)
      key = key.to_s
      raise ArgumentError, 'Invalid user preset key.' unless valid_user_preset_key?(key)

      edit_user_presets do |list|
        list.reject! { |preset| preset.is_a?(Hash) && preset['key'] == key }
      end
      # Remove the auto-generated thumbnail so deleted presets don't leave orphans.
      # The preset is already gone from disk, so a locked thumbnail must not
      # turn that into a reported failure or skip the catalog refresh.
      begin
        thumb = user_thumbnail_path(key)
        File.delete(thumb) if File.exist?(thumb)
      rescue StandardError => e
        KitchenCrafter.log_error('delete_preset thumbnail', e)
      end
      refresh_catalog
      if @dialog && @dialog.visible?
        @dialog.execute_script(
          "window.CM && CM.toast && CM.toast(#{'Preset deleted.'.to_json});"
        )
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] delete_preset failed: #{e.message}"
      config_error("Preset could not be deleted: #{e.message}")
    end

    # Build a fully custom cabinet from the Advanced panel.
    # spec_json: {category, width, height, depth, front('door'|'drawers'), drawers}
    def self.build_custom(spec_json, style, ftype, fvalue, opts_json = nil)
      raw = JSON.parse(spec_json)
      if (raw['category'] || raw[:category]).to_s == IslandBuilder::CATEGORY
        return build_island(spec_json, style, ftype, fvalue, opts_json)
      end

      spec = spec_from_json(raw)
      place_spec(spec, style, ftype, fvalue, parse_opts(opts_json, true))
    rescue StandardError => e
      puts "[Kitchen Crafter] custom build failed: #{e.message}"
      UI.messagebox("Could not build custom cabinet: #{e.message}")
    end

    # Build and place one authoritative island root containing normal Base
    # cabinet modules plus a single continuous worktop.
    def self.build_island(spec_json, style, ftype, fvalue, opts_json = nil)
      model = active_model_or_notify('building a kitchen island')
      return false unless model
      opts = parse_opts(opts_json, true).merge(ftype: ftype, fvalue: fvalue)
      construction = Builder.normalize_construction_opts(opts)
      # Validate the recipe against the same front thickness that the builder
      # will use. Parsing first with IslandBuilder's default made valid thin-
      # front worktops fail before the option-aware build even started.
      recipe = IslandBuilder.parse(spec_json, construction)

      height = recipe['body_height'] + recipe['plinth_h'] + recipe['worktop_thickness']
      width = IslandBuilder.finished_width(recipe, construction)
      depth = recipe['worktop_depth']
      solid = CabinetPlacementTool.box(width, depth, height)
      space = IslandPlacementSpace.new(width.mm, depth.mm)
      CabinetPlacementTool.start(model, 'Place Kitchen Island', [solid], island_space: space) do
        active_mat = resolve_finish(model, ftype, fvalue)
        active_mat = apply_texture_controls(active_mat, opts)
        front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                      active_mat
                    else
                      front_material_for(model, ftype, fvalue, opts)
                    end
        build_style = valid_style(style)
        defn = IslandBuilder.build(model, recipe, build_style, front_mat, opts)
        raise build_failure_message('the kitchen island', IslandBuilder) unless defn

        apply_configured_finish_slots(defn, model, opts, active_mat)
        stamp_extended_options(defn, opts)
        Builder.tag_opencutlist_materials(defn)
        defn
      end
    rescue StandardError => e
      KitchenCrafter.log_error('start island placement', e)
      UI.messagebox("Could not place kitchen island: #{e.message}")
      false
    end

    def self.build_auto_layout(spec_json, style, ftype, fvalue, opts_json = nil,
                               dispatch_token = nil, &placement_finished)
      operation_open = false
      model = active_model_or_notify('building an automatic kitchen')
      return false unless model
      recipe = JSON.parse(spec_json)
      line_anchored = recipe['exact_recipe'] == true &&
                      recipe['selected_line_data'].is_a?(Hash)
      opts = parse_opts(opts_json, true).merge(ftype: ftype, fvalue: fvalue)
      notify_auto_build_progress(dispatch_token, 'Preparing kitchen geometry…')
      if line_anchored && defined?(LinePreview) &&
         LinePreview.respond_to?(:begin_generation)
        LinePreview.begin_generation(model)
      end
      prepared = auto_recipe_from_payload(recipe, style, opts, true)
      validate_auto_recipe!(prepared, opts)
      build = lambda do
        active_mat = apply_texture_controls(resolve_finish(model, ftype, fvalue), opts)
        front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                      active_mat
                    else
                      front_material_for(model, ftype, fvalue, opts)
                    end
        notify_auto_build_progress(dispatch_token, 'Building cabinet geometry…')
        defn = LayoutBuilder.build(model, prepared, front: front_mat)
        raise 'The automatic kitchen could not be built.' if defn.nil?

        notify_auto_build_progress(dispatch_token, 'Applying finishes and details…')
        painted = apply_configured_finish_slots(defn, model, opts, active_mat)
        # Whole-set finishing was silent when it painted nothing, which looks
        # exactly like "the colour was ignored". Say what it actually did.
        scope_used = normalized_finish_scope(opts[:finish_scope] || opts[:mat_mode])
        if KitchenCrafter.debug?
          puts "[Kitchen Crafter] whole-set finish: scope=#{scope_used} " \
               "ftype=#{opts[:ftype].inspect} parts_painted=#{painted}"
        end
        if painted.to_i.zero? && !opts[:ftype].to_s.empty? && opts[:ftype].to_s != 'asis'
          UI.messagebox("Kitchen Crafter could not apply the finish to the generated set.\n\n" \
                        "Scope: #{scope_used}\nFinish: #{opts[:ftype]} #{opts[:fvalue]}\n\n" \
                        "No paintable parts were found in the layout.")
        end
        Builder.tag_opencutlist_materials(defn)
        defn
      end
      unless line_anchored
        notify_auto_build_progress(dispatch_token, 'Click in the model to place the kitchen…')
        solids = CabinetPlacementTool.recipe_solids(prepared)
        return CabinetPlacementTool.start(model, 'Place Automatic Kitchen', solids, placement_finished, &build)
      end

      model.start_operation('Build Automatic Kitchen', true)
      operation_open = true
      defn = build.call
      notify_auto_build_progress(dispatch_token, 'Placing kitchen on selected lines…')
      instance = model.entities.add_instance( # rubocop:disable SketchupSuggestions/ModelEntities -- the picked layout is anchored in model coordinates
        defn, picked_floor_transformation(recipe['selected_line_data'], recipe)
      )
      raise 'The automatic kitchen could not be placed on the selected lines.' unless instance
      model.commit_operation
      operation_open = false
      LinePreview.stop(model, true) if defined?(LinePreview) && LinePreview.active?
      model.active_view.invalidate
      focus_model_window
      false
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('main.rb:2017')
      end
      if line_anchored
        Sketchup.status_text = "Kitchen Crafter — generation failed: #{e.message}."
      end
      puts "[Kitchen Crafter] automatic kitchen build failed: #{e.message}"
      UI.messagebox("Could not build automatic kitchen: #{e.message}")
      false
    ensure
      if line_anchored && defined?(LinePreview) &&
         LinePreview.respond_to?(:finish_generation)
        LinePreview.finish_generation(model)
      end
    end

    # Freeform scratch scenes deliberately bypass LayoutRecipe's exact-band
    # validation. The scene owns positions, so an open area is just open area
    # until the user drops a cabinet there.
    def self.build_freeform_scene(spec_json, style, ftype, fvalue, opts_json = nil,
                                  &placement_finished)
      model = active_model_or_notify('building a freeform kitchen')
      return false unless model
      incoming = JSON.parse(spec_json)
      opts = parse_opts(opts_json, true).merge(ftype: ftype, fvalue: fvalue)
      scene = FreeformScene.assert_buildable!(
        freeform_scene_with_live_options(incoming, style, opts)
      )
      solids = CabinetPlacementTool.recipe_solids(scene)
      CabinetPlacementTool.start(model, 'Place Freeform Kitchen', solids, placement_finished) do
        active_mat = apply_texture_controls(resolve_finish(model, ftype, fvalue), opts)
        front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                      active_mat
                    else
                      front_material_for(model, ftype, fvalue, opts)
                    end
        defn = FreeformBuilder.build(model, scene, { front: front_mat }, false,
                                     false)
        raise 'The freeform kitchen could not be built.' if defn.nil?

        apply_configured_finish_slots(defn, model, opts, active_mat)
        Builder.tag_opencutlist_materials(defn)
        defn
      end
    rescue StandardError => e
      KitchenCrafter.log_error('start freeform kitchen placement', e)
      UI.messagebox("Could not place freeform kitchen: #{e.message}")
      false
    end

    def self.freeform_scene_with_live_options(incoming, style, opts)
      scene = FreeformScene.parse(incoming)
      settings = scene['build_settings'] ||= {}
      live = auto_build_settings(style, opts)
      settings['style_id'] = live['style_id']
      settings['builder_options'] = live['builder_options']
      FreeformScene.parse(scene)
    end

    # Milestone 1 of the automated-layout map: the Auto controls become a
    # PlanningRequest, the planner emits an authoritative recipe v2, and
    # LayoutBuilder consumes that recipe verbatim.
    #
    # This is what fixes the Auto v1 defect. v1's `build` re-ran `generate` from
    # four scalars and threw away the module array it was handed, so editing a
    # lineup did nothing. Generation now happens exactly once, here.
    def self.build_auto_layout_definition(model, incoming, style, front_mat, opts)
      recipe = auto_recipe_from_payload(incoming, style, opts, true)
      validate_auto_recipe!(recipe, opts)
      LayoutBuilder.build(model, recipe, front: front_mat)
    end

    # Build the exact same recipe used by the configurator preview. A scalar
    # payload asks the planner for a recommendation; a recipe payload is already
    # the user's edited cabinet set and must be consumed verbatim.
    def self.auto_recipe_from_payload(incoming, style, opts, require_buildable = false)
      unless incoming.is_a?(Hash)
        raise ArgumentError, 'Automatic layout payload must be an object.'
      end
      scratch_mode = incoming['scratch_mode']
      if incoming.key?('scratch_mode') &&
         !scratch_mode.nil? && scratch_mode != true && scratch_mode != false
        raise ArgumentError, 'scratch_mode must be true or false.'
      end
      manual_runs = incoming['manual_runs']
      if incoming.key?('manual_runs') && !manual_runs.nil? &&
         !manual_runs.is_a?(Array) && !manual_runs.is_a?(Hash)
        raise ArgumentError, 'manual_runs must be an array or object.'
      end
      if incoming['exact_recipe'] == true && incoming['recipe']
        exact = LayoutContract.deep_copy(incoming['recipe'])
        if incoming['selected_line_data'].is_a?(Hash)
          if require_buildable
            PlanningRequest.assert_buildable!(auto_picked_planning_request(incoming))
          end
          room_input = exact['room_input'] ||= {}
          room_input['mode'] = 'picked_run_edges'
          room_input['room_side_confirmed'] = true
        elsif require_buildable
          raise ArgumentError,
                'The exact selected-line recipe is missing its source geometry.'
        end
        return auto_recipe_with_live_options(exact, style, opts)
      end
      if scratch_mode == true && incoming['recipe']
        return auto_recipe_with_live_options(incoming['recipe'], style, opts)
      end
      if manual_runs && incoming['recipe']
        if incoming['selected_line_data'].is_a?(Hash) && require_buildable
          PlanningRequest.assert_buildable!(auto_picked_planning_request(incoming))
          incoming = LayoutContract.deep_copy(incoming)
          room_input = incoming['recipe']['room_input'] ||= {}
          room_input['room_side_confirmed'] = true
        end
        return LayoutPlanner.reflow_manual(
          incoming['recipe'], incoming['manual_runs'], auto_build_settings(style, opts)
        )
      end
      if incoming['selected_line_data'].is_a?(Hash)
        request = auto_picked_planning_request(incoming)
        PlanningRequest.assert_buildable!(request) if require_buildable
        return LayoutPlanner.generate(request, auto_build_settings(style, opts))
      end

      if incoming['schema_id'].to_s == LayoutContract::SCHEMA_ID
        return auto_recipe_with_live_options(incoming, style, opts)
      end

      request = auto_planning_request(incoming, style)
      LayoutPlanner.generate(request, auto_build_settings(style, opts))
    end

    def self.auto_picked_planning_request(incoming)
      picked_planning_request(
        incoming['selected_line_data'],
        seed: incoming['seed'],
        feng_shui: incoming['feng_shui'],
        fridge_side: incoming['fridge_side'],
        fridge_model: incoming['fridge_model'],
        sink_selection: incoming['sink_selection'],
        sink_gap: incoming['sink_gap'],
        tall_cabinet_policy: incoming['tall_cabinet_policy'],
        tall_cabinet_type: incoming['tall_cabinet_type'],
        sink_leg: incoming['sink_leg'],
        cooking_leg: incoming['cooking_leg'],
        oven_sink_gap: incoming['oven_sink_gap'],
        hood_type: incoming['hood_type'],
        dishwasher_policy: incoming['dishwasher_policy'],
        layout_priority: incoming['layout_priority'],
        corner_access: incoming['corner_access'],
        base_storage_front: incoming['base_storage_front']
      )
    end

    # A recipe owns its layout dimensions and module graph, while the current
    # dialog owns finish/hardware controls that may change without a planner
    # round-trip. Overlay the live Builder option bag at the assembly boundary
    # so preview and Generate agree, while preserving the recipe's resolved
    # dimensions until the normal construction-option reflow updates them.
    def self.auto_recipe_with_live_options(incoming, style, opts)
      # A recipe opened from an older dialog may still contain a corner join
      # whose module was demoted to a filler. Repair that graph before the
      # preview/build validation path consumes it.
      migrated = LayoutMigration.migrate_faulty_l_corner(incoming)
      migrated = KitchenSets.align_upper_depths(migrated)
      repaired = LayoutPlanner.repair_structural_corners!(migrated)
      settings = repaired['build_settings'] ||= {}
      if (repaired['provenance'] || {})['kitchen_set_id'] && !settings.key?('seamless_worktop')
        settings['seamless_worktop'] = LayoutBuilder.seamless_worktop?(repaired)
      end
      live = auto_build_settings(style, opts)
      settings['style_id'] = live['style_id']
      settings['builder_options'] = live['builder_options']
      LayoutRecipe.parse(repaired)
    end

    # Returns a normalized recipe to the 2D configurator. Keeping this callback
    # pure with respect to the model is important: changing a width or moving a
    # module in the editor must not create SketchUp geometry until Generate is
    # clicked.
    def self.plan_auto_layout(spec_json, style, opts_json = nil, request_id = nil)
      incoming = JSON.parse(spec_json)
      opts = parse_opts(opts_json, true)
      recipe = auto_recipe_from_payload(incoming, style, opts)
      report = LayoutValidator.validate(recipe, auto_validation_options(opts, recipe))
      manual = if incoming['scratch_mode'] == true && incoming['recipe']
                  true
                else
                  manual_runs = incoming['manual_runs']
                  manual_runs && incoming['recipe'] ? true : false
                end
      if @dialog
        @dialog.execute_script(
          "window.CM && CM.receiveAutoRecipe && CM.receiveAutoRecipe(" \
          "#{JSON.generate(recipe)},#{request_id.to_json},#{JSON.generate(report)},#{manual});"
        )
      end
      recipe
    rescue StandardError => e
      puts "[Kitchen Crafter] auto layout planning failed: #{e.message}"
      if @dialog
        @dialog.execute_script(
          "window.CM && CM.autoRecipeError && CM.autoRecipeError(" \
          "#{e.message.to_s.to_json},#{request_id.to_json});"
        )
      end
      nil
    end

    # Keep every Ruby entry point on the same seed contract as
    # PlanningRequest. Calling to_i here used to turn a malformed value such
    # as 2.5 into seed 2 before the request validator ever saw it, making the
    # preview and build silently diverge from the user's input.
    def self.normalized_planning_seed(value)
      PlanningRequest.seed_of('seed' => (value.nil? ? 1 : value)) || 1
    rescue ArgumentError, TypeError, RangeError
      raise ArgumentError, 'seed must be a whole number.'
    end

    # Typed Auto shape controls arrive from JSON. Unitless numbers are treated
    # as millimetres for backwards compatibility, while SketchUp unit strings
    # such as "1500mm" and "5'" are parsed through String#to_l. Do not use
    # String#to_f: it silently truncates unit-bearing or malformed values.
    def self.auto_length(value, label)
      return 0.0 if value.nil? || value.to_s.strip.empty?

      number = begin
        Float(value)
      rescue TypeError, ArgumentError, RangeError
        unless value.respond_to?(:to_l)
          raise ArgumentError, "#{label} must be numeric or a valid SketchUp length."
        end
        length = value.to_l
        if length.respond_to?(:to_mm)
          length.to_mm.to_f
        else
          length.to_f * 25.4
        end
      end
      raise ArgumentError, "#{label} must be finite." unless number.finite?

      number
    rescue TypeError, ArgumentError, RangeError
      raise ArgumentError, "#{label} must be numeric or a valid SketchUp length."
    end

    # Maps the Auto tab controls onto a PlanningRequest. Straight and L layouts
    # keep their original canonical inputs; typed U and galley layouts supply
    # confirmed geometry so the same planner paths as selected-lines own their
    # corners and parallel walls. G remains accepted for legacy/selected-line
    # payloads even though it is no longer a typed menu choice.
    def self.auto_planning_request(incoming, _style)
      # Read JSON/string and direct Ruby/symbol-key payloads without using `||`.
      # A valid seed of zero and an explicitly malformed false/0 enum are both
      # meaningful inputs; collapsing them to the fallback changes the request
      # before PlanningRequest can validate it.
      value_of = lambda { |key| LayoutContract.value_of(incoming, key) }
      option_or_default = lambda do |key, fallback|
        raw = value_of.call(key)
        raw.nil? ? fallback : raw
      end
      seed = normalized_planning_seed(value_of.call('seed'))
      random = Random.new(seed)

      # Fridge placement is always concrete. Treat the old random value as the
      # new default so saved configurations migrate without seed-dependent
      # repositioning; the request boundary still rejects every other value.
      side = option_or_default.call(
        'fridge_side', LayoutContract::DEFAULT_FRIDGE_SIDE
      ).to_s
      side = LayoutContract::DEFAULT_FRIDGE_SIDE if side.empty? || side == 'random'
      fridge_model = option_or_default.call(
        'fridge_model', LayoutContract::DEFAULT_FRIDGE_MODEL
      ).to_s
      fridge_model = LayoutContract::DEFAULT_FRIDGE_MODEL if fridge_model.empty?
      sink_selection = option_or_default.call('sink_selection', 'auto').to_s
      sink_selection = 'auto' if sink_selection.empty?
      gap = option_or_default.call('sink_gap', 'one_cabinet').to_s
      gap = random.rand(2).zero? ? 'adjacent' : 'one_cabinet' if gap == 'random'
      feng_raw = value_of.call('feng_shui')
      # New Auto layouts default to the advisory preference layer. The hard
      # sink/cooking cabinet rule below is independent of this flag.
      # Keep this direct Auto callback on the same strict boolean contract as
      # PlanningRequest and AutoLayoutBuilder. Treating an unknown value as
      # false makes a malformed preview silently diverge from the saved input.
      feng_shui = PlanningRequest.boolean_value(feng_raw, true, 'feng_shui')
      sink_leg = option_or_default.call('sink_leg', 'auto').to_s
      sink_leg = 'auto' if sink_leg.empty?
      cooking_leg = option_or_default.call('cooking_leg', 'auto').to_s
      cooking_leg = 'auto' if cooking_leg.empty?
      oven_gap = value_of.call('oven_sink_gap')
      oven_gap = 'one_cabinet' if oven_gap.nil? || oven_gap.to_s.empty?
      # Accept the historical adjacent/random spellings at this compatibility
      # boundary, but every regeneration now resolves them to the safe rule.
      if %w[adjacent one_cabinet random].include?(oven_gap.to_s)
        oven_gap = 'one_cabinet'
      end
      hood_type = option_or_default.call('hood_type', 'integrated').to_s
      hood_type = 'integrated' if hood_type.empty?
      dishwasher_policy = option_or_default.call('dishwasher_policy', 'auto').to_s
      # `legacy` is a real compatibility policy, not an invalid value. The
      # planner uses it to preserve pre-policy recipes (notably sink-only
      # cleanup, with no automatic dishwasher). Rewriting it to `auto` here
      # would add an appliance when an old recipe is regenerated.
      dishwasher_policy = 'auto' if dishwasher_policy.empty?
      layout_priority = option_or_default.call('layout_priority', 'balanced').to_s
      layout_priority = 'balanced' if layout_priority.empty?
      corner_access = option_or_default.call('corner_access', 'auto').to_s
      corner_access = 'auto' if corner_access.empty?
      base_storage_front = option_or_default.call(
        'base_storage_front', 'drawers'
      ).to_s
      tall_cabinet_policy = option_or_default.call(
        'tall_cabinet_policy', 'omit'
      ).to_s
      tall_cabinet_policy = 'omit' if tall_cabinet_policy.empty?
      tall_cabinet_type = option_or_default.call(
        'tall_cabinet_type', 'oven_micro'
      ).to_s
      tall_cabinet_type = 'oven_micro' if tall_cabinet_type.empty?

      shape = option_or_default.call('shape', 'straight').to_s
      shape = 'straight' if shape.empty?
      shape = 'straight' if shape == 'linear'
      unless %w[straight l u galley g].include?(shape)
        raise ArgumentError, "Unsupported Auto layout shape #{shape.inspect}."
      end
      topology = {}
      typed_wall = lambda do |id, length, origin, direction, normal|
        { 'id' => id, 'kind' => 'wall', 'clear_length_mm' => length,
          'origin_mm' => origin, 'direction' => direction,
          'room_facing_normal' => normal,
          'room_facing_normal_status' => 'user_confirmed',
          'source_run_id' => id, 'source' => 'manual' }
      end
      if shape == 'g'
        back_length = auto_length(
          value_of.call('run_length'), 'run_length'
        )
        left_length = auto_length(
          value_of.call('leg_b_length'), 'leg_b_length'
        )
        right_length = auto_length(
          value_of.call('leg_c_length'), 'leg_c_length'
        )
        peninsula_length = auto_length(
          value_of.call('peninsula_length'),
          'peninsula_length'
        )
        if back_length <= 0 || left_length <= 0 || right_length <= 0 || peninsula_length <= 0
          raise ArgumentError,
                'A G-shaped kitchen needs a back run, two arms, and a peninsula length.'
        end

        # The back run is B, the left and right arms are A/C, and D is the
        # terminal peninsula. These coordinates form a picked square U with the
        # peninsula attached to the free end of the right arm.
        runs = [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => left_length,
            'origin_mm' => [0.0, 0.0], 'direction' => [0.0, 1.0],
            'room_facing_normal' => [1.0, 0.0],
            'room_facing_normal_status' => 'user_confirmed',
            'source_run_id' => 'A', 'source' => 'manual' },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => back_length,
            'origin_mm' => [back_length, 0.0], 'direction' => [-1.0, 0.0],
            'room_facing_normal' => [0.0, 1.0],
            'room_facing_normal_status' => 'user_confirmed',
            'source_run_id' => 'B', 'source' => 'manual' },
          { 'id' => 'C', 'kind' => 'wall', 'clear_length_mm' => right_length,
            'origin_mm' => [back_length, right_length], 'direction' => [0.0, -1.0],
            'room_facing_normal' => [-1.0, 0.0],
            'room_facing_normal_status' => 'user_confirmed',
            'source_run_id' => 'C', 'source' => 'manual' },
          { 'id' => 'D', 'kind' => 'peninsula', 'clear_length_mm' => peninsula_length,
            'origin_mm' => [back_length - peninsula_length, right_length],
            'direction' => [1.0, 0.0], 'room_facing_normal' => [0.0, -1.0],
            'room_facing_normal_status' => 'user_confirmed',
            'source_run_id' => 'D', 'source' => 'manual',
            'back_treatment' => 'panel', 'exposed_end' => 'finished_panel',
            'seating_overhang_mm' => 0.0 }
        ]
        topology = { 'label' => 'g', 'peninsula_run_id' => 'D',
                     'parent_run_id' => 'C',
                     'peninsula_join_type' => 'peninsula_terminal',
                     'parent_end' => 'start', 'peninsula_end' => 'end' }
      elsif shape == 'u'
        back_length = auto_length(
          value_of.call('run_length'), 'run_length'
        )
        arm_one_length = auto_length(
          value_of.call('leg_b_length'), 'leg_b_length'
        )
        arm_two_length = auto_length(
          value_of.call('leg_c_length'), 'leg_c_length'
        )
        if back_length <= 0 || arm_one_length <= 0 || arm_two_length <= 0
          raise ArgumentError,
                'A U-shaped kitchen needs a back run and two arm lengths.'
        end

        # B is the back wall. A and C meet its two ends, matching the picked U
        # graph so corner ownership and the double-takeoff rule stay shared.
        runs = [
          typed_wall.call('A', arm_one_length, [0.0, 0.0], [0.0, 1.0], [1.0, 0.0]),
          typed_wall.call('B', back_length, [back_length, 0.0], [-1.0, 0.0], [0.0, 1.0]),
          typed_wall.call('C', arm_two_length, [back_length, arm_two_length],
                          [0.0, -1.0], [-1.0, 0.0])
        ]
        topology = { 'label' => 'u' }
      elsif shape == 'galley'
        first_length = auto_length(
          value_of.call('run_length'), 'run_length'
        )
        opposite_length = auto_length(
          value_of.call('leg_b_length'), 'leg_b_length'
        )
        if first_length <= 0 || opposite_length <= 0
          raise ArgumentError, 'A galley kitchen needs two run lengths.'
        end

        # Keep both run frames right-handed and face the two walls into the
        # 1,800 mm typed aisle. The second run is reversed so its room-facing
        # side points back toward the aisle, just like a picked galley pair.
        runs = [
          typed_wall.call('A', first_length, [0.0, 0.0], [1.0, 0.0], [0.0, -1.0]),
          typed_wall.call('B', opposite_length, [opposite_length, -1800.0],
                          [-1.0, 0.0], [0.0, 1.0])
        ]
        topology = { 'label' => 'galley' }
      else
        runs = [{
          'id' => 'A',
          'kind' => 'wall',
          'clear_length_mm' => value_of.call('run_length'),
          # Manually entered runs are confirmed by definition: the user typed
          # the length and the room side is the tab's own convention.
          'room_facing_normal_status' => 'user_confirmed',
          'source' => 'manual'
        }]

        leg_b = auto_length(
          value_of.call('leg_b_length'), 'leg_b_length'
        )
        if leg_b > 0
          runs << { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => leg_b,
                    'room_facing_normal_status' => 'user_confirmed',
                    'source' => 'manual' }
        end
      end

      PlanningRequest.normalize(
        'seed' => seed,
        'acquisition_mode' => 'manual_runs',
        'alignment_policy' => 'mirror_base_seams',
        'layout_preferences' => { 'fridge_side' => side,
                                   'fridge_model' => fridge_model,
                                   'sink_selection' => sink_selection,
                                   'sink_gap' => gap,
                                   'oven_sink_gap' => oven_gap,
                                   'sink_leg' => sink_leg,
                                   'cooking_leg' => cooking_leg,
                                   'hood_type' => hood_type,
                                   'dishwasher_policy' => dishwasher_policy,
                                   'layout_priority' => layout_priority,
                                   'corner_access' => corner_access,
                                   'base_storage_front' => base_storage_front,
                                   'tall_cabinet_policy' => tall_cabinet_policy,
                                   'tall_cabinet_type' => tall_cabinet_type,
                                   'feng_shui' => feng_shui },
        'topology' => topology,
        'runs' => runs
      )
    end

    # --- Cabinets moved with SketchUp's Move tool -------------------------------
    #
    # A managed kitchen is rebuilt from its recipe, so a cabinet the user moved
    # by hand would jump back on the next edit. Instead the order the cabinets
    # now stand in becomes the layout (LayoutPlanner.adopt_live_order) and the
    # original lineup is forgotten. Cabinets are then rebuilt exactly on that
    # lineup, together with the worktop, so nothing is left overlapping.

    # The recipe a native model edit of `root` starts from: its stamped recipe
    # with any hand arrangement adopted. Raises ArgumentError in plain words
    # when the arrangement breaks a rule no re-plan can satisfy.
    def self.recipe_with_live_arrangement(root, stamped)
      live, sync = LayoutBuilder.live_ordered_recipe(root, stamped)
      return stamped unless sync[:changed]

      LayoutPlanner.adopt_live_order(stamped, live)
    rescue ArgumentError => e
      raise ArgumentError, moved_cabinets_message(e)
    end

    def self.moved_cabinets_message(error)
      reason = error.message.to_s.sub(/\A[A-Z_]+:\s*/, '').sub(/\.\z/, '')
      "the cabinets you moved can't be kept in that order (#{reason}). " \
        'Move them into an order the kitchen can use, or Undo the move, then try again.'
    end

    # { "run/level" => module ids } for every run level of `recipe`.
    def self.arrangement_orders(recipe)
      result = {}
      return result unless recipe.is_a?(Hash)

      Array(recipe['runs']).each do |run|
        levels = run.is_a?(Hash) ? run['levels'] : nil
        next unless levels.is_a?(Hash)

        levels.each_pair do |level, body|
          ids = body.is_a?(Hash) ? body['module_ids_start_to_end'] : nil
          result["#{run['id']}/#{level}"] = ids.map(&:to_s) if ids.is_a?(Array)
        end
      end
      result
    end

    # What the panel loads for a placed kitchen: the recipe with any hand
    # arrangement adopted, plus a record of the arrangement it incorporates.
    # Update compares that record with the model to find cabinets moved while
    # the panel was open. When the arrangement cannot be adopted the panel
    # loads the stored recipe and the record says so, so Update tries again
    # and reports the reason instead of silently putting the cabinets back.
    def self.loaded_live_arrangement(root, settings)
      stamped = LayoutBuilder.recipe_from_settings(settings)
      return { recipe: nil } unless stamped

      stored_orders = arrangement_orders(stamped)
      unmoved = { recipe: nil, live: stored_orders, loaded: stored_orders }
      begin
        live, sync = LayoutBuilder.live_ordered_recipe(root, stamped)
        return unmoved unless sync[:changed]

        adopted = LayoutPlanner.adopt_live_order(stamped, live)
        { recipe: adopted, live: arrangement_orders(live), loaded: arrangement_orders(adopted) }
      rescue ArgumentError => e
        puts "[Kitchen Crafter] Loaded the stored layout: #{moved_cabinets_message(e)}"
        unmoved
      rescue StandardError => e
        KitchenCrafter.log_error('reading moved cabinets', e)
        unmoved
      end
    end

    # The panel's Update recipe with cabinets moved since the panel loaded the
    # kitchen adopted into it. A level the panel itself has rearranged since
    # loading keeps the panel's order; every other moved level takes the
    # model's. The panel's recipe cannot say whether it is an edit of the
    # loaded kitchen or a fresh Next layout / Reset recommendation that merely
    # reuses the same positional ids, so the user decides. Without a load
    # record (no panel load of this root) the panel's recipe is used as sent.
    def self.update_recipe_with_live_arrangement(target, recipe)
      record = @managed_edit_target
      arrangement = record && record[:entity].equal?(target) ? record[:arrangement] : nil
      return recipe unless arrangement.is_a?(Hash) && arrangement[:live].is_a?(Hash)

      stamped = LayoutBuilder.recipe_from_settings(Builder.settings_of(target))
      return recipe unless stamped

      live, sync = LayoutBuilder.live_ordered_recipe(target, stamped)
      return recipe unless sync[:changed]

      sent = arrangement_orders(recipe)
      merged = LayoutContract.deep_copy(recipe)
      applied = false
      arrangement_orders(live).each_pair do |key, ids|
        next if arrangement[:live][key] == ids
        next unless sent[key] && sent[key] == arrangement[:loaded][key]
        next unless sent[key].sort == ids.sort

        run_id, level = key.split('/', 2)
        run = Array(merged['runs']).detect { |item| item['id'].to_s == run_id }
        run['levels'][level]['module_ids_start_to_end'] = ids.dup
        applied = true
      end
      return recipe unless applied && keep_moved_cabinets?

      LayoutPlanner.adopt_live_order(recipe, merged)
    rescue ArgumentError => e
      raise ArgumentError, moved_cabinets_message(e)
    end

    def self.keep_moved_cabinets?
      answer = UI.messagebox(
        "Some cabinets were moved in the model after this kitchen was loaded " \
        "into the panel.\n\nYes: keep them where you moved them and apply the " \
        "panel's changes to that arrangement.\nNo: update from the panel as " \
        'shown (the moved cabinets return to the panel layout).',
        MB_YESNO
      )
      answer == IDYES
    end

    # Milestone 6: apply the Auto tab's current controls to the selected managed
    # layout, replacing it in place while its transform survives. This is
    # regeneration at the user's explicit request - the Update button - not a
    # rebuild-time regeneration, which stays forbidden.
    def self.update_auto_layout(spec_json, style, ftype, fvalue, opts_json = nil,
                                edit_target_token = nil)
      operation_open = false
      model = active_model_or_notify('updating an automatic kitchen')
      return false unless model
      target = resolve_managed_edit_target(model, 'auto', edit_target_token)
      unless target
        UI.messagebox('Select the automatic kitchen to update first.')
        return
      end

      incoming = JSON.parse(spec_json)
      existing_finish = material_style_settings(target) || {}
      opts = finish_options_for_existing(
        model, existing_finish, parse_opts(opts_json, true), ftype, fvalue
      )
      close_active_contexts(model)
      model.start_operation('Update Automatic Kitchen', true)
      operation_open = true
      active_mat = apply_texture_controls(
        resolve_finish(model, opts[:ftype], opts[:fvalue]), opts
      )
      front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                    active_mat
                  else
                    front_material_for(
                      model, opts[:ftype], opts[:fvalue], opts, existing_finish
                    )
                  end
      recipe = auto_recipe_from_payload(incoming, style, opts, true)
      # Cabinets moved with the Move tool after the panel loaded this kitchen
      # are not in the panel's recipe yet. Their arrangement becomes the
      # layout rather than being put back to where the panel last saw them.
      recipe = update_recipe_with_live_arrangement(target, recipe)
      validate_auto_recipe!(recipe, opts)
      old_definition = LayoutBuilder.isolate_selected_root_definition(target, false)
      native_textures = capture_native_texture_overrides(target) if
        opts[:preserve_native_finish]
      defn = LayoutBuilder.rebuild_in_place(
        model, old_definition, recipe, { front: front_mat }, false
      )
      raise 'The automatic kitchen could not be rebuilt.' if defn.nil?

      apply_configured_finish_slots(defn, model, opts, active_mat)
      replacement = defn.respond_to?(:instances) ? defn.instances.to_a.first : nil
      restore_native_texture_overrides(replacement, native_textures) if
        replacement && native_textures
      Builder.tag_opencutlist_materials(defn)
      model.commit_operation
      operation_open = false
      select_managed_replacement(model, target, defn)
      model.active_view.invalidate rescue KitchenCrafter.swallow('main.rb:2360')
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('main.rb:2362')
      end
      puts "[Kitchen Crafter] automatic kitchen update failed: #{e.message}"
      UI.messagebox("Could not update automatic kitchen: #{e.message}")
    end

    def self.update_freeform_scene(spec_json, style, ftype, fvalue, opts_json = nil,
                                   edit_target_token = nil)
      operation_open = false
      model = active_model_or_notify('updating a freeform kitchen')
      return false unless model
      target = resolve_managed_edit_target(model, 'freeform', edit_target_token)
      unless target
        UI.messagebox('Select the freeform kitchen to update first.')
        return
      end

      incoming = JSON.parse(spec_json)
      existing_finish = material_style_settings(target) || {}
      opts = finish_options_for_existing(
        model, existing_finish, parse_opts(opts_json, true), ftype, fvalue
      )
      close_active_contexts(model)
      model.start_operation('Update Freeform Kitchen', true)
      operation_open = true
      active_mat = apply_texture_controls(
        resolve_finish(model, opts[:ftype], opts[:fvalue]), opts
      )
      front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                    active_mat
                  else
                    front_material_for(
                      model, opts[:ftype], opts[:fvalue], opts, existing_finish
                    )
                  end
      scene = FreeformScene.assert_buildable!(
        freeform_scene_with_live_options(incoming, style, opts)
      )
      old_definition = LayoutBuilder.isolate_selected_root_definition(target, false)
      native_textures = capture_native_texture_overrides(target) if
        opts[:preserve_native_finish]
      defn = FreeformBuilder.rebuild_in_place(
        model, old_definition, scene, { front: front_mat }, false
      )
      raise 'The freeform kitchen could not be rebuilt.' if defn.nil?

      apply_configured_finish_slots(defn, model, opts, active_mat)
      replacement = defn.respond_to?(:instances) ? defn.instances.to_a.first : nil
      restore_native_texture_overrides(replacement, native_textures) if
        replacement && native_textures
      Builder.tag_opencutlist_materials(defn)
      model.commit_operation
      operation_open = false
      select_managed_replacement(model, target, defn)
      model.active_view.invalidate rescue KitchenCrafter.swallow('main.rb:2400')
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('main.rb:2402')
      end
      puts "[Kitchen Crafter] freeform kitchen update failed: #{e.message}"
      UI.messagebox("Could not update freeform kitchen: #{e.message}")
    end

    # Legacy bridge: build the kitchen from lines selected in the model. The
    # current dialog uses the explicit Configurator Load selection action; this
    # callback remains for older saved dialogs and canonicalizes picked runs to
    # face the room before building.
    def self.build_auto_from_lines(style, ftype, fvalue, opts_json = nil)
      model = active_model_or_notify('building from selected lines')
      return false unless model
      segments = picked_segments(model)
      if segments.empty?
        UI.messagebox('Select the straight lines that mark your kitchen runs first.')
        return
      end

      interpreted = LayoutPickInterpreter.interpret(segments)
      label = interpreted['display_label']
      sides = interpreted['runs'].map do |run|
        "#{run['id']}: #{display_length(run['clear_length_mm'])}"
      end.join(', ')
      answer = UI.messagebox(
        "Detected a #{label.upcase} kitchen (#{sides}).\n\n" \
        'Cabinets will face the inside of the shape (the side the lines ' \
        "enclose).\n\nBuild it on those lines?",
        MB_YESNO
      )
      return unless answer == IDYES

      interpreted['runs'].each { |run| run['room_facing_normal_status'] = 'user_confirmed' }
      opts = parse_opts(opts_json, true).merge(ftype: ftype, fvalue: fvalue)
      build_auto_from_interpreted_lines(
        model, interpreted, style, opts, 'Build Kitchen From Lines'
      )
      model.active_view.invalidate rescue KitchenCrafter.swallow('main.rb:2462')
      focus_model_window
    rescue ArgumentError => e
      UI.messagebox(e.message.sub(/\AREFUSED_[A-Z_]+: /, ''))
    rescue StandardError => e
      puts "[Kitchen Crafter] build from lines failed: #{e.message}"
      UI.messagebox("Could not build from the selected lines: #{e.message}")
    end

    # Native line-preview Enter action. This intentionally bypasses the HTML
    # Configurator and uses an immediate model insertion instead of
    # Model#place_component, which would leave SketchUp waiting for a second
    # click to position the component. The preview has already chosen the
    # layout seed, room side, and model-detail preference, so those values
    # travel directly into the same picked-line planner used by the
    # Configurator.
    def self.build_auto_from_preview(style = 'scandi', seed = 1,
                                     room_side_flipped = false,
                                     model = Sketchup.active_model,
                                     segments = nil,
                                     base_storage_front = 'drawers',
                                     hide_interior = true)
      unless model
        Sketchup.status_text =
          'Kitchen Crafter — no active model is available for generation.'
        return false
      end

      segments = picked_segments(model) if segments.nil?
      if segments.empty?
        Sketchup.status_text =
          'Kitchen Crafter — select one or more straight lines before pressing Enter.'
        model.active_view.invalidate rescue KitchenCrafter.swallow('main.rb:3657')
        return false
      end

      interpreted = LayoutPickInterpreter.interpret(segments)
      if room_side_flipped == true
        interpreted['topology'] ||= {}
        interpreted['topology']['room_side_flipped'] = true
      end
      interpreted['runs'].each do |run|
        run['room_facing_normal_status'] = 'user_confirmed'
      end
      opts = { ftype: nil, fvalue: nil, feng_shui: true,
               seed: normalized_planning_seed(seed),
               base_storage_front: base_storage_front,
               hide_interior: legacy_boolean(hide_interior, true) }
      Sketchup.status_text =
        'Kitchen Crafter — generating the kitchen from the highlighted lines…'
      model.active_view.invalidate rescue KitchenCrafter.swallow('main.rb:3672')
      build_auto_from_interpreted_lines(
        model, interpreted, style, opts, 'Build Kitchen From Preview'
      )
      LinePreview.stop(model, true) if defined?(LinePreview) && LinePreview.active?
      Sketchup.status_text =
        'Kitchen Crafter — kitchen created from the highlighted lines.'
      model.active_view.invalidate rescue KitchenCrafter.swallow('main.rb:3680')
      focus_model_window
      true
    rescue ArgumentError => e
      message = e.message.sub(/\AREFUSED_[A-Z_]+: /, '')
      Sketchup.status_text = "Kitchen Crafter — generation blocked: #{message}."
      if model
        model.active_view.invalidate rescue KitchenCrafter.swallow('main.rb:3685')
      end
      puts "[Kitchen Crafter] preview build refused: #{e.message}"
      UI.messagebox(message)
      false
    rescue StandardError => e
      Sketchup.status_text = "Kitchen Crafter — generation failed: #{e.message}."
      if model
        model.active_view.invalidate rescue KitchenCrafter.swallow('main.rb:3691')
      end
      puts "[Kitchen Crafter] preview build failed: #{e.message}"
      UI.messagebox("Could not create the kitchen from the highlighted lines: #{e.message}")
      false
    end

    # Shared realization for the legacy Configurator callback and native
    # preview Enter. Keeping the recipe/build body here prevents those two
    # entry points from drifting apart as appliance and corner logic evolves.
    def self.build_auto_from_interpreted_lines(model, interpreted, style, opts,
                                               operation_name)
      # Older line-build callers may not send the newer application-wide model
      # detail option. Keep their safe default aligned with the Settings tab;
      # an explicit Detailed value still passes through unchanged.
      opts = (opts || {}).dup
      opts[:hide_interior] = legacy_boolean(opts[:hide_interior], true)
      operation_started = false
      request_preferences = {
        feng_shui: legacy_boolean(opts[:feng_shui], true),
        fridge_side: opts[:fridge_side],
        fridge_model: opts[:fridge_model],
        sink_selection: opts[:sink_selection],
        sink_gap: opts[:sink_gap],
        sink_leg: opts[:sink_leg],
        cooking_leg: opts[:cooking_leg],
        oven_sink_gap: opts[:oven_sink_gap],
        hood_type: opts[:hood_type],
        dishwasher_policy: opts[:dishwasher_policy],
        layout_priority: opts[:layout_priority],
        corner_access: opts[:corner_access],
        base_storage_front: opts[:base_storage_front],
        tall_cabinet_policy: opts[:tall_cabinet_policy],
        tall_cabinet_type: opts[:tall_cabinet_type]
      }
      request_preferences[:seed] = opts[:seed] unless opts[:seed].nil?
      request = picked_planning_request(interpreted, request_preferences)

      close_active_contexts(model)
      model.start_operation(operation_name, true)
      operation_started = true
      active_mat = apply_texture_controls(
        resolve_finish(model, opts[:ftype], opts[:fvalue]), opts
      )
      front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                    active_mat
                  else
                    front_material_for(model, opts[:ftype], opts[:fvalue], opts)
                  end
      recipe = LayoutPlanner.generate(request, auto_build_settings(style, opts))
      validate_auto_recipe!(recipe, opts)
      defn = LayoutBuilder.build(model, recipe, front: front_mat)
      raise 'The kitchen could not be built from the selected lines.' if defn.nil?

      apply_configured_finish_slots(defn, model, opts, active_mat)
      Builder.tag_opencutlist_materials(defn)
      # The recipe carries the world frame derived from the picks, including the
      # fitted depth offsets at connected corners, so no interactive placement
      # or second interpretation step is needed. The picked lines' elevation
      # is the floor datum, so lift the layout root onto it.
      model.entities.add_instance(defn, picked_floor_transformation(interpreted, recipe)) # rubocop:disable SketchupSuggestions/ModelEntities -- the picked layout is anchored in model coordinates
      model.commit_operation
      operation_started = false
      true
    rescue StandardError
      if operation_started && model
        model.abort_operation rescue KitchenCrafter.swallow('main.rb:3738')
      end
      raise
    end

    # Floor datum of a line-anchored kitchen, in mm. The current pick's
    # topology is authoritative; a recipe generated from it carries the same
    # value in room_input for paths that only have the recipe.
    def self.picked_floor_elevation_mm(selected_lines, recipe = nil)
      sources = []
      if selected_lines.is_a?(Hash) && selected_lines['topology'].is_a?(Hash)
        sources << selected_lines['topology']['floor_elevation_mm']
      end
      [recipe, recipe.is_a?(Hash) ? recipe['recipe'] : nil].each do |candidate|
        next unless candidate.is_a?(Hash) && candidate['room_input'].is_a?(Hash)

        sources << candidate['room_input']['floor_elevation_mm']
      end
      sources.each do |raw|
        next if raw.nil?

        value = begin
          Float(raw)
        rescue ArgumentError, TypeError
          puts "[Kitchen Crafter] ignoring invalid floor elevation #{raw.inspect}; using 0 mm."
          nil
        end
        return value if value && value.finite?
      end
      0.0
    end

    def self.picked_floor_transformation(selected_lines, recipe = nil)
      elevation = picked_floor_elevation_mm(selected_lines, recipe)
      Geom::Transformation.translation(
        Geom::Vector3d.new(0, 0, elevation * Builder::MM)
      )
    end

    # Selected straight edges as mm segments in model coordinates. Arcs and
    # circles arrive as curve-bound edges and are refused whole rather than
    # silently welded into a polyline kitchen.
    def self.picked_segments(model)
      edges = model.selection.grep(Sketchup::Edge)
      curved = edges.select { |edge| edge.curve }
      unless curved.empty?
        raise ArgumentError,
              'Curved lines are not supported yet - pick straight lines only.'
      end

      mm = Builder::MM
      edges.map do |edge|
        [edge.start.position, edge.end.position].map do |point|
          [point.x.to_f / mm, point.y.to_f / mm, point.z.to_f / mm]
        end
      end
    end

    def self.picked_planning_request(interpreted, preferences = {})
      interpreted = flipped_picked_interpretation(interpreted) if
        interpreted.is_a?(Hash) && interpreted['topology'].is_a?(Hash) &&
        interpreted['topology']['room_side_flipped'] == true
      value_of = lambda { |key| LayoutContract.value_of(preferences, key) }
      option_or_default = lambda do |key, fallback|
        raw = value_of.call(key)
        raw.nil? ? fallback : raw
      end
      seed = normalized_planning_seed(value_of.call('seed'))
      feng_shui = PlanningRequest.boolean_value(
        value_of.call('feng_shui'), true, 'feng_shui'
      )
      fridge_side = option_or_default.call(
        'fridge_side', LayoutContract::DEFAULT_FRIDGE_SIDE
      ).to_s
      fridge_side = LayoutContract::DEFAULT_FRIDGE_SIDE if fridge_side.empty? || fridge_side == 'random'
      fridge_model = option_or_default.call(
        'fridge_model', LayoutContract::DEFAULT_FRIDGE_MODEL
      ).to_s
      fridge_model = LayoutContract::DEFAULT_FRIDGE_MODEL if fridge_model.empty?
      sink_selection = option_or_default.call('sink_selection', 'auto').to_s
      sink_selection = 'auto' if sink_selection.empty?
      sink_gap = option_or_default.call('sink_gap', '').to_s
      sink_gap = 'one_cabinet' if sink_gap.empty?
      oven_gap = option_or_default.call('oven_sink_gap', '').to_s
      oven_gap = 'one_cabinet' if oven_gap.empty?
      unless %w[adjacent one_cabinet].include?(sink_gap)
        raise ArgumentError, "Unknown sink_gap #{sink_gap.inspect}."
      end
      unless %w[adjacent one_cabinet].include?(oven_gap)
        raise ArgumentError, "Unknown oven_sink_gap #{oven_gap.inspect}."
      end
      # Selected-line regeneration follows the same hard same-run safety rule
      # as typed layouts while still accepting older payload vocabulary.
      oven_gap = 'one_cabinet'
      sink_leg = option_or_default.call('sink_leg', 'auto').to_s
      sink_leg = 'auto' if sink_leg.empty?
      cooking_leg = option_or_default.call('cooking_leg', 'auto').to_s
      cooking_leg = 'auto' if cooking_leg.empty?
      hood_type = option_or_default.call('hood_type', 'integrated').to_s
      hood_type = 'integrated' if hood_type.empty?
      dishwasher_policy = option_or_default.call('dishwasher_policy', '').to_s
      # Preserve the compatibility policy through picked-line regeneration;
      # `legacy` intentionally disables the new automatic dishwasher rule.
      dishwasher_policy = 'auto' if dishwasher_policy.empty?
      layout_priority = option_or_default.call('layout_priority', 'balanced').to_s
      layout_priority = 'balanced' if layout_priority.empty?
      corner_access = option_or_default.call('corner_access', 'auto').to_s
      corner_access = 'auto' if corner_access.empty?
      base_storage_front = option_or_default.call(
        'base_storage_front', 'drawers'
      ).to_s
      tall_cabinet_policy = option_or_default.call(
        'tall_cabinet_policy', 'omit'
      ).to_s
      tall_cabinet_policy = 'omit' if tall_cabinet_policy.empty?
      tall_cabinet_type = option_or_default.call(
        'tall_cabinet_type', 'oven_micro'
      ).to_s
      tall_cabinet_type = 'oven_micro' if tall_cabinet_type.empty?
      topology = interpreted['topology'].is_a?(Hash) ?
        KitchenCrafter::LayoutContract.deep_copy(interpreted['topology']) : {}
      # A model edge selected through the Configurator is a room/wall boundary,
      # not the finished cabinet-front datum used by a normalized recipe. Keep
      # that distinction explicit so the planner can move the front inward by
      # one cabinet depth while preserving the inward-facing door normal.
      topology['line_reference'] = 'wall_boundary'
      label = interpreted['display_label'].to_s
      topology['label'] = label unless label.empty?
      peninsula_id = topology['peninsula_run_id'].to_s
      PlanningRequest.normalize(
        'seed' => seed,
        'acquisition_mode' => 'picked_run_edges',
        'alignment_policy' => 'mirror_base_seams',
        'pick_tolerances' => interpreted['tolerances'],
        'topology' => topology,
        'layout_preferences' => { 'feng_shui' => feng_shui,
                                   'fridge_side' => fridge_side,
                                   'fridge_model' => fridge_model,
                                   'sink_selection' => sink_selection,
                                   'sink_gap' => sink_gap,
                                   'oven_sink_gap' => oven_gap,
                                   'sink_leg' => sink_leg,
                                   'cooking_leg' => cooking_leg,
                                   'hood_type' => hood_type,
                                   'dishwasher_policy' => dishwasher_policy,
                                   'layout_priority' => layout_priority,
                                   'corner_access' => corner_access,
                                   'base_storage_front' => base_storage_front,
                                   'tall_cabinet_policy' => tall_cabinet_policy,
                                   'tall_cabinet_type' => tall_cabinet_type },
        'runs' => interpreted['runs'].map do |run|
          kind = run['id'].to_s == peninsula_id ? 'peninsula' : 'wall'
          { 'id' => run['id'], 'kind' => kind,
            'clear_length_mm' => run['clear_length_mm'],
            'origin_mm' => run['origin_mm'], 'direction' => run['direction'],
            'room_facing_normal' => run['room_facing_normal'],
            # A graph selected from the model is already a room-facing source
            # for the configurator. Keep the old interpreter's inferred status
            # for diagnostics, but canonicalize the planning request so the
            # hidden confirmation checkbox cannot block a normal build.
            'room_facing_normal_status' => 'user_confirmed',
            'source_run_id' => run['id'],
            'back_treatment' => 'panel',
            'exposed_end' => 'finished_panel',
            'seating_overhang_mm' => 0.0,
            'source' => 'picked_edge' }
        end
      )
    end

    # A run direction and its room-facing normal are a right-handed placement
    # pair. Flipping only the normal would force LayoutBuilder to mirror every
    # manufactured part. Reverse the same physical segment from its far end and
    # reverse the normal with it instead. G endpoint metadata is expressed in
    # the source-run frame, so it follows that reversal as well.
    def self.flipped_picked_interpretation(interpreted)
      result = LayoutContract.deep_copy(interpreted)
      runs = Array(result['runs'])
      lengths = {}
      runs.each do |run|
        next unless run.is_a?(Hash)

        length = Float(run['clear_length_mm'])
        origin = Array(run['origin_mm']).map { |value| Float(value) }
        direction = Array(run['direction']).map { |value| Float(value) }
        normal = Array(run['room_facing_normal']).map { |value| Float(value) }
        endpoint = if run['end_mm'].is_a?(Array)
                     Array(run['end_mm']).map { |value| Float(value) }
                   else
                     [origin[0] + (direction[0] * length),
                      origin[1] + (direction[1] * length)]
                   end
        run['origin_mm'] = endpoint
        run['end_mm'] = origin
        run['direction'] = direction.map { |value| -value }
        run['room_facing_normal'] = normal.map { |value| -value }
        lengths[run['id'].to_s] = length
      end

      topology = result['topology'] ||= {}
      %w[parent_end peninsula_end].each do |key|
        topology[key] = opposite_run_end(topology[key])
      end
      if topology['peninsula_join_type'].to_s == 'peninsula_tee' &&
         !topology['attachment_mm'].nil?
        parent_length = lengths[topology['parent_run_id'].to_s]
        if parent_length
          topology['attachment_mm'] =
            parent_length - Float(topology['attachment_mm'])
        end
      end
      result
    rescue ArgumentError, TypeError
      raise ArgumentError, 'The selected-line room side could not be flipped.'
    end

    def self.opposite_run_end(value)
      return 'end' if value.to_s == 'start'
      return 'start' if value.to_s == 'end'

      value
    end

# Milestone 10: every generated kitchen is validated against the active
# planning profile before it builds. Errors abort; warnings and advisories
# are reported, never silently dropped. The feng shui preference layer is
# opt-in and capped at advisory, exactly as the research map requires.
def self.auto_validation_options(opts, recipe = nil)
  options = { 'planning_profile' => (opts[:planning_profile] || 'nkba_public').to_s,
              'cooks' => (opts[:cooks] || 'one').to_s }
  stored_preferences = recipe.is_a?(Hash) ? (recipe['provenance'] || {})['layout_preferences'] || {} : {}
  # The dialog option is the current editor state and therefore wins even when
  # it is false. A loaded configuration can deliberately override an older
  # recipe whose provenance still says true; `false || stored_true` used to
  # re-enable the advisory layer during preview/build validation.
  feng_shui = if opts.key?(:feng_shui) && !opts[:feng_shui].nil?
                legacy_boolean(opts[:feng_shui], false)
              else
                legacy_boolean(stored_preferences['feng_shui'], false)
              end
  if feng_shui
    ruleset = LayoutContract.default_preference_ruleset
    ruleset['enabled'] = true
    options['preference_ruleset'] = ruleset
  end
  options
end

def self.assert_complete_scratch_recipe!(recipe)
  provenance = recipe['provenance'] || {}
  if provenance.key?('scratch_mode') &&
     provenance['scratch_mode'] != true && provenance['scratch_mode'] != false
    raise ArgumentError, 'Scratch recipe mode must be true or false.'
  end
  return true unless provenance['scratch_mode'] == true

  modules = (recipe['modules'] || []).each_with_object({}) do |entry, index|
    index[entry['id']] = entry
  end
  (recipe['runs'] || []).each do |run|
    ids = (((run['levels'] || {})['base'] || {})['module_ids_start_to_end'] || [])
    open_width = ids.inject(0.0) do |sum, id|
      entry = modules[id]
      sum + (entry && entry['front'].to_s == 'open' ? Float(entry['width_mm']) : 0.0)
    end
    next unless open_width > 0.001

    raise ArgumentError,
          "Cannot generate a complete kitchen from scratch: Run #{run['id']} " \
          "still has #{display_length(open_width)} of open space. " \
          'Add cabinets before generating.'
  end
  true
end

def self.validate_auto_recipe!(recipe, opts)
  assert_complete_scratch_recipe!(recipe)
  assert_confirmed_picked_recipe!(recipe)
  options = auto_validation_options(opts, recipe)
  report = LayoutValidator.validate(recipe, options)

  unless report['valid']
    first = report['findings'].detect { |f| f['severity'] == 'error' }
    raise "Layout invalid: #{first ? first['message'] : 'unknown error'}"
  end

  counts = report['counts']
  # Warnings and advisories reach the user through the dialog, which is where
  # they are actionable. The Ruby Console copy is a debugging aid only: every
  # extension shares that console, and the Extension Warehouse rejects builds
  # that print to it on a production path.
  if KitchenCrafter.debug? && (counts['strong_warning'] > 0 || counts['advisory'] > 0)
    puts "[Kitchen Crafter] #{recipe['name']}: " \
         "#{counts['strong_warning']} warning(s), #{counts['advisory']} advisory(ies)"
    report['findings'].each do |f|
      next if f['severity'] == 'information'

      puts "  [#{f['severity']}] #{f['message']}"
    end
  end
  report
end

def self.assert_confirmed_picked_recipe!(recipe)
  room_input = recipe['room_input'] || {}
  return true unless room_input['mode'].to_s == 'picked_run_edges'
  # Missing means a legacy recipe built before confirmation was stamped. Keep
  # those placed roots editable; once the field is present, only the literal
  # boolean true is safe. A tampered JSON value such as "false"/"yes" must not
  # bypass the room-side safety gate through Ruby's truthiness rules.
  has_confirmation = room_input.key?('room_side_confirmed') ||
                     room_input.key?(:room_side_confirmed)
  return true unless has_confirmation
  return true if LayoutContract.value_of(room_input, 'room_side_confirmed') == true

  raise ArgumentError,
        'Confirm which side of the selected lines the room is on before building.'
end

    # Every construction value the recipe must carry, resolved from the live
    # construction options so a rebuild reproduces this kitchen.
    def self.auto_build_settings(style, opts)
      raw = opts || {}
      construction = Builder.normalize_construction_opts(raw)
      hardware = Builder.normalize_hardware_opts(raw)
      # LayoutBuilder is intentionally not allowed to read the live dialog or
      # regenerate options. Keep the complete resolved Builder input in the
      # recipe so Auto preview, Generate, and Update all build the same leaf
      # geometry. The three dimensions below remain the layout contract's
      # canonical dimensional fields; the option bag carries the other
      # construction, hardware, and presentation choices.
      builder_options = {}
      raw.each_pair { |key, value| builder_options[key.to_s] = value }
      construction.each_pair { |key, value| builder_options[key.to_s] = value }
      hardware.each_pair { |key, value| builder_options[key.to_s] = value }
      {
        'style_id' => valid_style(style),
        'builder_options' => builder_options,
        'resolved_dimensions' => {
          'carcass_thickness_mm' => construction[:panel_thickness],
          'front_thickness_mm' => construction[:front_thickness],
          'worktop_thickness_mm' => construction[:countertop_thickness]
        }
      }
    end

    # --- Edit a placed cabinet ----------------------------------------------
    # Read the first selected cabinet's stamped settings into the panel form.
    def self.load_selection(destination = nil)
      model = active_model_or_notify('loading a cabinet selection')
      return false unless model
      sel = model.selection.to_a
      g = sel.find { |e| product_settings_of(e) }
      s = g && product_settings_of(g)
      unless s
        nested_island_part = sel.any? do |entity|
          IslandBuilder.nested_member_settings?(Builder.settings_of(entity))
        end
        message = if nested_island_part
                    'Select the whole island, not a cabinet or worktop inside it.'
                  else
                    'Select a cabinet you placed first.'
                  end
        if @dialog
          @dialog.execute_script(
            "window.CM && CM.flashError && CM.flashError(#{message.to_json});"
          )
        end
        return
      end
      if LayoutBuilder.managed_root_settings?(s)
        arrangement = loaded_live_arrangement(g, s)
        payload = attach_dialog_finish_settings(
          LayoutBuilder.edit_payload(s, arrangement[:recipe]), model
        )
        if payload
          payload['edit_target_token'] = register_managed_edit_target(model, g, 'auto')
          @managed_edit_target[:arrangement] = arrangement if @managed_edit_target
        end
        message = if payload
                    "window.CM && CM.loadAutoForEdit && " \
                    "CM.loadAutoForEdit(#{JSON.generate(payload)});"
                  else
                    # A v1 Auto assembly carries no v2 recipe; regenerating it
                    # from the Auto tab replaces it with an editable layout.
                    'window.CM && CM.flashError && CM.flashError(' \
                    "'This automatic kitchen predates editing. Generate a new " \
                    "one from the Auto tab to replace it.');"
                  end
        @dialog.execute_script(message) if @dialog
        return
      end
      if FreeformBuilder.managed_root_settings?(s)
        payload = attach_dialog_finish_settings(FreeformBuilder.edit_payload(s), model)
        payload['edit_target_token'] = register_managed_edit_target(
          model, g, 'freeform'
        ) if payload
        message = if payload
                    "window.CM && CM.loadAutoForEdit && " \
                    "CM.loadAutoForEdit(#{JSON.generate(payload)});"
                  else
                    "window.CM && CM.flashError && CM.flashError(" \
                    "'This freeform kitchen has no editable scene stamp.');"
                  end
        @dialog.execute_script(message) if @dialog
        return
      end
      if IslandBuilder.island_settings?(s)
        payload = dialog_finish_settings(IslandBuilder.edit_payload(s), model)
        island_count = sel.count do |entity|
          settings = entity.respond_to?(:definition) ? product_settings_of(entity) : nil
          IslandBuilder.island_settings?(settings)
        end
        if @dialog
          @dialog.execute_script(
            "window.CM && CM.loadIslandForEdit && " \
            "CM.loadIslandForEdit(#{JSON.generate(payload)}, #{island_count});"
          )
        end
        return
      end

      s = dialog_finish_settings(s, model)
      s['rows'] = JSON.parse(s['rows']) if s['rows'].is_a?(String)
      # Count selected cabinet instances, including copies sharing a definition.
      sel_count = sel.select { |e| e.respond_to?(:definition) && product_settings_of(e) }
                     .size
      if @dialog
        script = "window.CM && CM.loadForEdit(#{JSON.generate(s)}, #{sel_count});"
        if %w[notes finish preset].include?(destination)
          script += "window.CM && CM.openStandaloneDestination(#{destination.to_json});"
        end
        @dialog.execute_script(script)
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] load_selection failed: #{e.message}"
    end

    # Stamp the Product URL + free-text notes onto every selected placed cabinet.
    # Stored in the SAME attribute dictionary as the spec, so they survive an
    # in-place Update (rebuild only re-stamps known keys) and round-trip back
    # through settings_of / load_selection.
    def self.save_notes(url, text, category = 'general', swing_override = 'auto')
      operation_open = false
      model = active_model_or_notify('saving cabinet notes')
      return false unless model
      instances = model.selection.to_a
                       .select do |e|
                         e.respond_to?(:definition) &&
                           (!e.respond_to?(:valid?) || e.valid?) &&
                           product_settings_of(e)
                       end
      if instances.empty?
        @dialog.execute_script("window.CM && CM.flashError && CM.flashError('Select a cabinet you placed first.');") if @dialog
        return
      end
      model.start_operation('Save Cabinet Notes', true)
      operation_open = true
      instances.each do |instance|
        instance.set_attribute(Builder::ADICT, 'note_url',  safe_external_url(url))
        instance.set_attribute(Builder::ADICT, 'note_text', text.to_s)
        instance.set_attribute(Builder::ADICT, 'note_category', %w[general product installer manufacturing client electrical plumbing].include?(category.to_s) ? category.to_s : 'general')
        instance.set_attribute(Builder::ADICT, 'swing_override', %w[auto latch hinge off].include?(swing_override.to_s) ? swing_override.to_s : 'auto')
      end
      model.commit_operation
      operation_open = false
      if @dialog
        msg = "Notes saved to #{instances.size} cabinet#{instances.size == 1 ? '' : 's'}."
        @dialog.execute_script("window.CM && CM.toast && CM.toast(#{msg.to_json});")
      end
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('main.rb:2740')
      end
      puts "[Kitchen Crafter] save_notes failed: #{e.message}"
    end

    # Rebuild every selected cabinet in place from the panel's current design +
    # style + finish + options. Returns nothing; reports via toast/messagebox.
    def self.update_selection(spec_json, style, ftype, fvalue, opts_json)
      operation_open = false
      raw = JSON.parse(spec_json)
      if (raw['category'] || raw[:category]).to_s == IslandBuilder::CATEGORY
        return update_island_selection(spec_json, style, ftype, fvalue, opts_json)
      end

      model = active_model_or_notify('updating selected cabinets')
      return false unless model
      skipped_managed = 0
      instances = model.selection.to_a.each_with_object([]) do |entity, result|
        next unless entity.respond_to?(:definition)
        next if entity.respond_to?(:valid?) && !entity.valid?

        settings = product_settings_of(entity)
        next unless settings

        managed = IslandBuilder.island_settings?(settings) ||
                  LayoutBuilder.managed_root_settings?(settings) ||
                  (defined?(FreeformBuilder) &&
                   FreeformBuilder.managed_root_settings?(settings))
        if managed
          skipped_managed += 1
        else
          result << entity
        end
      end
      if instances.empty?
        message = if skipped_managed > 0
                    'Generated kitchens were not changed. Edit them in their Configurator or Island workflow.'
                  else
                    'Select one or more cabinets you placed, then click Update selected.'
                  end
        UI.messagebox(message)
        return
      end
      spec      = spec_from_json(raw)
      panel_opts = parse_opts(opts_json, true)
      cleanup_scope = capture_plugin_definition_cleanup_scope(model)
      close_active_contexts(model)
      model.start_operation('Update Cabinet', true)
      operation_open = true
      instances.each do |instance|
        next if instance.respond_to?(:valid?) && !instance.valid?
        old_settings = Builder.settings_of(instance)
        opts = finish_options_for_existing(
          model, old_settings, panel_opts, ftype, fvalue
        )
        active_mat = resolve_finish(model, opts[:ftype], opts[:fvalue])
        active_mat = apply_texture_controls(active_mat, opts)
        front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                      active_mat
                    else
                      front_material_for(
                        model, opts[:ftype], opts[:fvalue], opts, old_settings
                      )
                    end
        saved_cutouts = if defined?(KitchenCrafter::SmartCutouts) &&
                           KitchenCrafter::SmartCutouts.respond_to?(:saved_cutouts)
                          KitchenCrafter::SmartCutouts.saved_cutouts(
                            instance.definition
                          )
                        else
                          []
                        end
        instance = Builder.release_shared_part(instance)
        native_textures = capture_native_texture_overrides(instance) if
          opts[:preserve_native_finish]
        Builder.rebuild(model, instance.definition, spec, valid_style(style), front_mat, opts)
        apply_configured_finish_slots(instance.definition, model, opts, active_mat)
        stamp_extended_options(instance.definition, opts)
        if !saved_cutouts.empty? &&
           defined?(KitchenCrafter::SmartCutouts) &&
           KitchenCrafter::SmartCutouts.respond_to?(:reapply_saved_cutouts)
          KitchenCrafter::SmartCutouts.reapply_saved_cutouts(
            model, instance.definition, saved_cutouts
          )
        end
        restore_native_texture_overrides(instance, native_textures) if native_textures
        Builder.tag_opencutlist_materials(instance.definition)
      end
      purge_plugin_orphans(model, cleanup_scope)
      model.commit_operation
      operation_open = false
      if skipped_managed > 0
        message = "Updated #{instances.length} standalone cabinet(s); " \
                  "skipped #{skipped_managed} recipe-managed kitchen(s)."
        if @dialog
          @dialog.execute_script(
            "window.CM && CM.toast && CM.toast(#{message.to_json});"
          )
        else
          UI.messagebox(message)
        end
      end
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('main.rb:2811')
      end
      puts "[Kitchen Crafter] update failed: #{e.message}"
      UI.messagebox("Update failed: #{e.message}")
    end

    # Rebuild selected island roots from one normalized recipe. Child cabinet
    # definitions are implementation details; the selected root remains the
    # authoritative editable object and retains its placement transform.
    # One island instance rebuilt from a recipe, with the finish pipeline the
    # Island editor applies. Shared with the resizer's bay-width drag so a
    # dragged bay and an edited bay produce byte-identical geometry. The caller
    # owns the surrounding SketchUp operation.
    def self.rebuild_island_instance(model, instance, recipe, style, ftype, fvalue,
                                     opts, active_mat)
      old_settings = Builder.settings_of(instance)
      saved_cutouts = if defined?(KitchenCrafter::SmartCutouts) &&
                         KitchenCrafter::SmartCutouts.respond_to?(:saved_cutouts)
                        KitchenCrafter::SmartCutouts.saved_cutouts(
                          instance.definition
                        )
                      else
                        []
                      end
      native_textures = capture_native_texture_overrides(instance) if
        opts[:preserve_native_finish]
      front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                    active_mat
                  else
                    front_material_for(model, ftype, fvalue, opts, old_settings)
                  end
      instance = Builder.release_shared_part(instance)
      IslandBuilder.rebuild(
        model, instance.definition, recipe, valid_style(style), front_mat, opts,
        false
      )
      apply_configured_finish_slots(instance.definition, model, opts, active_mat)
      stamp_extended_options(instance.definition, opts)
      if !saved_cutouts.empty? &&
         defined?(KitchenCrafter::SmartCutouts) &&
         KitchenCrafter::SmartCutouts.respond_to?(:reapply_saved_cutouts)
        KitchenCrafter::SmartCutouts.reapply_saved_cutouts(
          model, instance.definition, saved_cutouts
        )
      end
      restore_native_texture_overrides(instance, native_textures) if native_textures
      Builder.tag_opencutlist_materials(instance.definition)
      instance
    end

    # The finish inputs an island rebuild needs, resolved from a root's own
    # stamp. Returns [recipe_opts, active_material, ftype, fvalue].
    def self.island_finish_context(model, settings)
      ftype = settings['ftype'].to_s
      fvalue = settings['fvalue'].to_s
      opts = parse_opts(JSON.generate(settings)).merge(ftype: ftype, fvalue: fvalue)
      active_mat = apply_texture_controls(resolve_finish(model, ftype, fvalue), opts)
      [opts, active_mat, ftype, fvalue]
    end

    def self.update_island_selection(spec_json, style, ftype, fvalue, opts_json)
      operation_open = false
      model = active_model_or_notify('updating selected kitchen islands')
      return false unless model
      instances = model.selection.to_a.select do |entity|
        next false unless entity.respond_to?(:definition)

        IslandBuilder.island_settings?(product_settings_of(entity))
      end
      if instances.empty?
        UI.messagebox('Select one or more kitchen islands, then click Update selected.')
        return
      end

      panel_opts = parse_opts(opts_json, true)
      cleanup_scope = capture_plugin_definition_cleanup_scope(model)
      # Resolved from the selection first: leaving the edit context can change
      # what is selected, but the instances themselves stay valid.
      close_active_contexts(model)
      model.start_operation('Update Kitchen Island', true)
      operation_open = true
      instances.each do |instance|
        settings = Builder.settings_of(instance) || {}
        opts = finish_options_for_existing(
          model, settings, panel_opts, ftype, fvalue
        )
        construction = Builder.normalize_construction_opts(opts)
        recipe = IslandBuilder.parse(spec_json, construction)
        active_mat = resolve_finish(model, opts[:ftype], opts[:fvalue])
        active_mat = apply_texture_controls(active_mat, opts)
        rebuild_island_instance(
          model, instance, recipe, style, opts[:ftype], opts[:fvalue], opts,
          active_mat
        )
      end
      purge_plugin_orphans(model, cleanup_scope)
      model.commit_operation
      operation_open = false
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('main.rb:2879')
      end
      puts "[Kitchen Crafter] island update failed: #{e.message}"
      UI.messagebox("Island update failed: #{e.message}")
    end

    # Rebuild each selected cabinet from ITS OWN stamped design, overriding only
    # the finishing controls (Open amount, Hide interior, finish). This is the
    # Finish-menu "Update selected" — it must NOT take the Build-custom form's
    # spec (which would turn every cabinet into a plain door cabinet).
    def self.update_settings_selection(ftype, fvalue, opts_json, batch_target = nil)
      operation_open = false
      model = active_model_or_notify('updating selected cabinets')
      return false unless model
      instances = (batch_target ? [batch_target] : model.selection.to_a)
                       .select { |e| e.respond_to?(:definition) && product_settings_of(e) }
      if instances.empty?
        UI.messagebox('Select one or more cabinets you placed, then click Update selected.')
        return false
      end
      panel = parse_opts(opts_json, true)
      cleanup_scope = capture_plugin_definition_cleanup_scope(model)
      close_active_contexts(model)
      unless batch_target
        model.start_operation('Update Cabinet', true)
        operation_open = true
      end
      managed_updated = false
      instances.each do |instance|
        next if instance.respond_to?(:valid?) && !instance.valid?
        s = Builder.settings_of(instance)
        next unless s

        if LayoutBuilder.managed_root_settings?(s)
          update_auto_finish_selection(model, instance, ftype, fvalue, panel)
          managed_updated = true
          next
        end

        if defined?(FreeformBuilder) && FreeformBuilder.managed_root_settings?(s)
          update_freeform_finish_selection(model, instance, ftype, fvalue, panel)
          managed_updated = true
          next
        end

        island_selection = IslandBuilder.island_settings?(s)
        spec, cstyle, opts = spec_opts_from_stamp(s)
        opts[:open]          = panel[:open]                       # apply the slider
        opts[:hide_interior] = panel[:hide_interior]              # apply the toggle
        opts[:mat_mode]      = panel[:mat_mode] || opts[:mat_mode]
        opts[:panel_direction] = panel[:panel_direction]
        opts[:texture_direction] = panel[:texture_direction]
        opts[:handle_style] = panel[:handle_style]
        opts[:handle_size]  = panel[:handle_size]
        opts[:handle_color] = panel[:handle_color]
        EXTENDED_OPTION_KEYS.each do |key|
          opts[key] = panel[key] unless panel[key].nil?
        end
        opts[:preserve_native_finish] = panel[:preserve_native_finish]
        opts[:finish_modified_in_plugin] = panel[:finish_modified_in_plugin]
        opts = finish_options_for_existing(model, s, opts, ftype, fvalue)
        # The finish/update panel may change construction values. Parse a
        # managed island only after those values are merged so appliance and
        # worktop validation uses the same thicknesses the rebuild will use.
        island_recipe = if island_selection
                          IslandBuilder.recipe_from_settings(
                            s, Builder.normalize_construction_opts(opts)
                          )
                        end
        saved_cutouts = if defined?(KitchenCrafter::SmartCutouts) &&
                           KitchenCrafter::SmartCutouts.respond_to?(:saved_cutouts)
                          KitchenCrafter::SmartCutouts.saved_cutouts(
                            instance.definition
                          )
                        else
                          []
                        end
        active_mat = resolve_finish(model, opts[:ftype], opts[:fvalue])
        active_mat = apply_texture_controls(active_mat, opts)
        front_mat = if finish_scope_affects_fronts?(opts[:finish_scope] || opts[:mat_mode])
                      active_mat
                    else
                      front_material_for(
                        model, opts[:ftype], opts[:fvalue], opts, s
                      )
                    end
        instance = Builder.release_shared_part(instance)
        native_textures = capture_native_texture_overrides(instance) if
          opts[:preserve_native_finish]
        if island_recipe
          IslandBuilder.rebuild(
            model, instance.definition, island_recipe, valid_style(cstyle), front_mat,
            opts, false
          )
        else
          Builder.rebuild(model, instance.definition, spec, valid_style(cstyle), front_mat, opts)
        end
        apply_configured_finish_slots(instance.definition, model, opts, active_mat)
        stamp_extended_options(instance.definition, opts)
        if !saved_cutouts.empty? &&
           defined?(KitchenCrafter::SmartCutouts) &&
           KitchenCrafter::SmartCutouts.respond_to?(:reapply_saved_cutouts)
          KitchenCrafter::SmartCutouts.reapply_saved_cutouts(
            model, instance.definition, saved_cutouts
          )
        end
        restore_native_texture_overrides(instance, native_textures) if native_textures
        Builder.tag_opencutlist_materials(instance.definition)
      end
      purge_plugin_orphans(model, cleanup_scope)
      model.commit_operation unless batch_target
      operation_open = false
      # Managed rebuilds replace their root instance. Refresh the browser from
      # the selected replacement so its opaque Update token never keeps
      # pointing at the erased pre-finish root.
      load_selection if managed_updated && @dialog
      true
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('main.rb:2955')
      end
      puts "[Kitchen Crafter] settings update failed: #{e.message}"
      UI.messagebox("Update failed: #{e.message}")
      false
    end

    # A managed Auto kitchen is one authoritative recipe, not an oversized
    # ordinary cabinet. Rebuild that same recipe with only the live finish and
    # hardware controls overlaid; routing it through Builder.rebuild would read
    # the root stamp as width/height/depth/front and destroy the assembly.
    def self.update_auto_finish_selection(model, instance, ftype, fvalue, panel)
      settings = Builder.settings_of(instance)
      recipe = LayoutBuilder.recipe_from_settings(settings)
      raise 'The selected automatic kitchen has no editable recipe.' if recipe.nil?

      recipe = recipe_with_live_arrangement(instance, recipe)
      build_settings = recipe['build_settings'] || {}
      raw_options = build_settings['builder_options'] || {}
      options = raw_options.each_with_object({}) do |(key, value), result|
        result[key.to_sym] = value
      end
      panel.each_pair { |key, value| options[key.to_sym] = value }
      options = finish_options_for_existing(
        model, raw_options, options, ftype, fvalue
      )
      native_textures = capture_native_texture_overrides(instance) if
        options[:preserve_native_finish]

      recipe = auto_recipe_with_live_options(
        recipe, build_settings['style_id'], options
      )
      active_mat = resolve_finish(model, options[:ftype], options[:fvalue])
      active_mat = apply_texture_controls(active_mat, options)
      front_mat = if finish_scope_affects_fronts?(options[:finish_scope] || options[:mat_mode])
                    active_mat
                  else
                    front_material_for(
                      model, options[:ftype], options[:fvalue], options, settings
                    )
                  end
      # rebuild_in_place deliberately swaps every instance of the definition.
      # Isolate this selected root first so a copied kitchen stays independent;
      # repeating this per selection also handles several selected shared copies.
      old_definition = LayoutBuilder.isolate_selected_root_definition(instance, false)
      definition = LayoutBuilder.rebuild_in_place(
        model, old_definition, recipe, { front: front_mat }, false
      )
      raise 'The automatic kitchen could not be rebuilt.' if definition.nil?

      apply_configured_finish_slots(definition, model, options, active_mat)
      stamp_extended_options(definition, options)
      replacement = definition.respond_to?(:instances) ? definition.instances.to_a.first : nil
      restore_native_texture_overrides(replacement, native_textures) if
        replacement && native_textures
      Builder.tag_opencutlist_materials(definition)
      if replacement && defined?(NativeContextMenu) &&
         NativeContextMenu.respond_to?(:transfer_host_restores)
        NativeContextMenu.transfer_host_restores(instance, replacement)
      end
      model.selection.add(replacement) if replacement
      definition
    end

    # Managed rebuilds replace their selected root instance. Keep the new root
    # selected and carry any native-context-menu host snapshot to it so a later
    # Hide/Show toggle can still restore the exact cabinet configuration.
    def self.select_managed_replacement(model, old_root, definition)
      replacement = if definition.respond_to?(:instances)
                      definition.instances.to_a.first
                    end
      return nil unless replacement

      if defined?(NativeContextMenu) &&
         NativeContextMenu.respond_to?(:transfer_host_restores)
        NativeContextMenu.transfer_host_restores(old_root, replacement)
      end
      model.selection.clear
      model.selection.add(replacement)
      load_selection if respond_to?(:load_selection)
      replacement
    end

    # The finish menu can update a selected freeform root without converting it
    # back into a single ordinary cabinet. Preserve the scene's own construction
    # options, overlay the finish-panel choices, and rebuild the same scene graph
    # in place so positions, runs, joins, and catalog fronts remain authoritative.
    def self.update_freeform_finish_selection(model, instance, ftype, fvalue, panel)
      settings = Builder.settings_of(instance)
      scene = FreeformBuilder.scene_from_settings(settings)
      raise 'The selected freeform kitchen has no editable scene.' if scene.nil?

      raw_options = scene['build_settings']['builder_options'] || {}
      options = raw_options.each_with_object({}) do |(key, value), result|
        result[key.to_sym] = value
      end
      panel.each_pair { |key, value| options[key.to_sym] = value }
      options = finish_options_for_existing(
        model, raw_options, options, ftype, fvalue
      )
      native_textures = capture_native_texture_overrides(instance) if
        options[:preserve_native_finish]

      scene = freeform_scene_with_live_options(
        scene, scene['build_settings']['style_id'], options
      )
      active_mat = resolve_finish(model, options[:ftype], options[:fvalue])
      active_mat = apply_texture_controls(active_mat, options)
      front_mat = if finish_scope_affects_fronts?(options[:finish_scope] || options[:mat_mode])
                    active_mat
                  else
                    front_material_for(
                      model, options[:ftype], options[:fvalue], options, settings
                    )
                  end
      old_definition = LayoutBuilder.isolate_selected_root_definition(instance, false)
      definition = FreeformBuilder.rebuild_in_place(
        model, old_definition, scene, { front: front_mat }, false
      )
      raise 'The freeform kitchen could not be rebuilt.' if definition.nil?

      apply_configured_finish_slots(definition, model, options, active_mat)
      stamp_extended_options(definition, options)
      replacement = definition.respond_to?(:instances) ? definition.instances.to_a.first : nil
      restore_native_texture_overrides(replacement, native_textures) if
        replacement && native_textures
      Builder.tag_opencutlist_materials(definition)
      if replacement && defined?(NativeContextMenu) &&
         NativeContextMenu.respond_to?(:transfer_host_restores)
        NativeContextMenu.transfer_host_restores(instance, replacement)
      end
      model.selection.add(replacement) if replacement
      definition
    end

    # Reconstruct [spec, style, opts] from a cabinet's stamped settings hash so it
    # can be rebuilt in place without the panel form.
    def self.spec_opts_from_stamp(s)
      raise ArgumentError, 'Stored cabinet settings must be an object.' unless s.is_a?(Hash)

      rows = s['rows']
      if rows.is_a?(String)
        begin
          rows = JSON.parse(rows)
        rescue JSON::ParserError, TypeError => e
          raise ArgumentError, "Stored custom rows are invalid JSON: #{e.message}"
        end
      end
      if %w[custom display].include?(s['front'].to_s) && !rows.nil? &&
         !rows.is_a?(Array)
        raise ArgumentError, 'Stored custom rows must be an array.'
      end
      stamped_drawers = strict_non_negative_integer(
        s['drawers'], 3, Builder::MAX_CABINET_DRAWERS, 'Stored cabinet drawers'
      )
      stamped_shelves = s['shelves'].nil? ? nil : strict_non_negative_integer(
        s['shelves'], 0, Builder::MAX_CABINET_SHELVES, 'Stored cabinet shelves'
      )
      if rows.is_a?(Array)
        raise ArgumentError, 'Stored custom rows must not be empty.' if rows.empty?
        raise ArgumentError, 'Stored custom rows support at most 32 sections.' if rows.length > 32

        rows = rows.map { |r|
          raise ArgumentError, 'Stored custom rows must contain objects.' unless r.is_a?(Hash)

          row_type = custom_row_type!(r['type'] || r[:type], 'Stored custom row')
          minimum_height = row_type == 'oven' ? Builder::CUSTOM_APPL_ROW_MIN_H : 50.0
          raw_height = r.key?('height') ? r['height'] : r[:height]
          row = {
            type: row_type,
            height: clampn(raw_height, minimum_height, 2400, minimum_height)
          }
          raw_shelves = r.key?('shelves') ? r['shelves'] : r[:shelves]
          row[:shelves] = strict_non_negative_integer(
            raw_shelves, 0, Builder::MAX_CABINET_SHELVES,
            'Stored custom row shelves'
          ) unless raw_shelves.nil?
          # Carry the per-row front style. build_custom_rows reads row[:style]
          # (builder.rb) — dropping it here turned every rebuild of a glazed
          # display cabinet into solid doors, permanently and silently.
          raw_style = r.key?('style') ? r['style'] : r[:style]
          row[:style] = raw_style.to_s unless raw_style.to_s.empty?
          row
        }
      end
      category = canonical_enum_value(
        s.key?('category') ? s['category'] : s[:category],
        VISIBLE_CATEGORIES, 'Base', 'Stored cabinet category'
      )
      front = canonical_enum_value(
        s.key?('front') ? s['front'] : s[:front], FRONT_KINDS, 'door',
        'Stored cabinet front'
      )
      spec = {
        category: category,
        width: finite_positive_dimension(s['width'], 'Stored cabinet width'),
        height: finite_positive_dimension(s['height'], 'Stored cabinet height'),
        depth: finite_positive_dimension(s['depth'], 'Stored cabinet depth'),
        kind: s['kind'], front: front.to_sym, rows: rows,
        drawers: stamped_drawers,
        wall: legacy_boolean(s['wall'], false), plinth_h: s['plinth_h'],
        blind_door_width: s['blind_door_width'],
        product_model: s['product_model'], blind_profile: s['blind_profile'],
        system_depth: s['system_depth_mm'],
        corner_projection: s['corner_projection_mm'],
        corner_frame_width: s['corner_frame_width_mm'],
        corner_setback: s['corner_setback_mm'],
        cover_panel_stock_width: s['cover_panel_stock_width_mm'],
        cover_panel_fixed_cut_width: s['cover_panel_fixed_cut_width_mm'],
        corner_filler_depth: s['corner_filler_depth_mm'],
        corner_fitting_clearance: s['corner_fitting_clearance_mm'],
        wall_blind_geometry_revision: s['wall_blind_geometry_revision'],
        body_depth: s['body_depth_mm'], rail_depth: s['rail_depth_mm'],
        clearance_width: s['clearance_width_mm'],
        shelf_width: s['shelf_width_mm'], shelf_depth: s['shelf_depth_mm'],
        name: "#{s['category']} #{s['width']}"
      }
      spec[:drawer_profile] = Builder.normalized_drawer_profile(
        s['drawer_profile']
      ) unless s['drawer_profile'].nil?
      opts = {
        shelves: stamped_shelves, hinge: s['hinge'], doors: s['doors'], drawers: stamped_drawers,
        appliance_model: s['appliance_model'],
        show_appliance_models: s.key?('show_appliance_models') ?
          legacy_boolean(s['show_appliance_models'], true) : nil,
        cooktop_model: s['cooktop_model'],
        hood_model: s['hood_model'],
        mat_mode: s['mat_mode'], countertop: legacy_boolean(s['countertop'], false),
        layout_worktop: legacy_boolean(s['layout_worktop'], false),
        panel_direction: s.key?('panel_direction') ?
          legacy_boolean(s['panel_direction'], false) : true,
        texture_direction: s['texture_direction'].to_s == 'horizontal' ? 'horizontal' : 'vertical',
        handle_style: s['handle_style'], handle_size: s['handle_size'], handle_color: s['handle_color'],
        sink: legacy_boolean(s['sink'], false),
        plinth: s.key?('plinth') ? legacy_boolean(s['plinth'], false) : nil,
        open: s['open'], hide_interior: legacy_boolean(s['hide_interior'], false),
        base: s['base'],
        # Carry the finish identity. Builder.stamp re-writes ftype/fvalue on
        # every rebuild, so omitting them made the resizer reset a coloured
        # cabinet to 'asis' — the paint survived one resize and vanished on the next.
        ftype: s['ftype'], fvalue: s['fvalue']
      }
      EXTENDED_OPTION_KEYS.each do |key|
        raw = s[key.to_s]
        raw = (JSON.parse(raw) rescue KitchenCrafter.swallow('main.rb:3128', {})) if %i[finish_slots].include?(key) && raw.is_a?(String)
        opts[key] = raw unless raw.nil?
      end
      normalize_finish_option_scopes!(opts)
      [spec, s['style'].to_s, opts]
    end

    # Rebuilding a definition SketchUp currently has open for editing makes the
    # replaced contents land against the open context's transform, so the model
    # appears to jump. Every rebuild entry point unwinds to the model context
    # first.
    def self.close_active_contexts(model)
      return unless model.respond_to?(:active_path) && model.respond_to?(:close_active)

      32.times do
        break if Array(model.active_path).empty?

        model.close_active
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] could not close the active edit context: #{e.message}"
    end

    # Snapshot only definitions that participate in the current rebuild. An
    # already-unused In Model component is retained even when it originated in
    # KCS: users can keep or customize those assets deliberately. Callers take
    # this scope before mutation and remove only members that became unused.
    def self.capture_plugin_definition_cleanup_scope(model)
      return [] unless model.respond_to?(:definitions) &&
                       model.definitions.respond_to?(:to_a)

      model.definitions.to_a.select do |definition|
        definition.respond_to?(:instances) && !definition.instances.empty? &&
          Builder.definition_owned?(definition)
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] cleanup scope failed: #{e.message}"
      []
    end

    # SketchUp 2017 does not expose DefinitionList#remove. Cancellation remains
    # safe there: commit the empty cleanup operation and leave the unused,
    # explicitly-owned definition for SketchUp rather than raising in the timer.
    def self.remove_unused_plugin_definition(model, definition)
      return false unless model.respond_to?(:definitions) &&
                          model.definitions.respond_to?(:remove)
      return false unless definition.respond_to?(:instances) &&
                          definition.instances.empty?
      return false unless Builder.definition_owned?(definition)

      model.definitions.remove(definition)
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] definition cleanup skipped: #{e.message}"
      false
    end

    def self.purge_plugin_orphans(model, cleanup_scope = nil)
      removed = 0
      pending = Array(cleanup_scope).uniq
      loop do
        removed_this_pass = 0
        pending.delete_if do |definition|
          deleted = remove_unused_plugin_definition(model, definition)
          removed_this_pass += 1 if deleted
          deleted
        end
        removed += removed_this_pass
        # Removing a container definition can orphan nested part definitions,
        # so repeat over the bounded original scope until no new candidate can
        # be removed. Definitions that remain used are never touched.
        break if removed_this_pass.zero?
      end
      removed
    rescue StandardError => e
      puts "[Kitchen Crafter] purge failed: #{e.message}"
      removed || 0
    end

    def self.strict_spec_dimension(source, key, lo, hi, dflt, label)
      raw = if source.key?(key)
              source[key]
            else
              source[key.to_sym]
            end
      return dflt.to_f if raw.nil? || (raw.is_a?(String) && raw.strip.empty?)

      number = begin
        Float(raw)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, "#{label} must be numeric."
      end
      unless number.finite? && number >= lo.to_f && number <= hi.to_f
        raise ArgumentError,
              "#{label} must be between #{lo} and #{hi} mm; got #{raw.inspect}."
      end
      number
    end

    def self.clampn(v, lo, hi, dflt)
      n = if v.nil?
            dflt.to_f
          else
            begin
              Float(v)
            rescue TypeError, ArgumentError, RangeError
              KitchenCrafter.report_rescue('main.rb:6195')
              dflt.to_f
            end
          end
      n = dflt.to_f unless n.finite?
      lower = lo.to_f
      upper = hi.to_f
      n = lower if n < lower
      n = upper if n > upper
      n
    end

    # Unlike the old `to_i` coercions, custom cabinet counts are validated as
    # counts. A fractional JSON value must fail rather than silently selecting a
    # different drawer/shelf layout. Keep nil/default handling explicit because
    # an omitted field and an explicit zero have different meanings in the
    # custom editor.
    def self.strict_non_negative_integer(value, default, maximum, label)
      return default.to_i if value.nil?

      number = Float(value)
      unless number.finite? && number >= 0.0
        raise ArgumentError,
              "#{label} must be a whole number between 0 and #{maximum}."
      end
      rounded = number.round
      unless rounded <= maximum && (number - rounded).abs <= 0.000001
        raise ArgumentError,
              "#{label} must be a whole number between 0 and #{maximum}."
      end
      rounded
    rescue TypeError, ArgumentError, RangeError
      raise ArgumentError,
            "#{label} must be a whole number between 0 and #{maximum}."
    end

    # Custom-row types are part of the manufacturing contract.  Treating an
    # unknown value as a door changes the requested layout while still
    # returning a buildable spec, which is especially dangerous for persisted
    # presets and stamped rebuilds.  Keep the missing/unknown distinction
    # explicit at every Ruby ingress so the browser can report the damaged
    # record instead of silently manufacturing the wrong front.
    def self.custom_row_type!(value, label)
      candidate = value.to_s
      return candidate if CUSTOM_ROW_TYPES.include?(candidate)

      raise ArgumentError, "#{label} has unknown type #{candidate.inspect}."
    end

    # Normalize an enum while keeping omitted legacy fields compatible.  A
    # non-empty unsupported value is not a harmless omission: defaulting it to
    # another front/category changes the manufactured part and hides corrupted
    # persisted data from the caller.
    def self.canonical_enum_value(value, allowed, default, label)
      return default if value.nil? || value.to_s.strip.empty?

      candidate = value.to_s
      return candidate if allowed.include?(candidate)

      raise ArgumentError, "#{label} has unknown value #{candidate.inspect}."
    end

    # --- Recolor selected cabinets' fronts ----------------------------------
    def self.recolor_selection(ftype, fvalue, opts_json = nil)
      operation_open = false
      model = active_model_or_notify('recoloring cabinets')
      return false unless model
      targets = model.selection.to_a.select do |e|
        (e.is_a?(Sketchup::ComponentInstance) || e.is_a?(Sketchup::Group)) &&
          (!e.respond_to?(:valid?) || e.valid?) &&
          product_settings_of(e)
      end
      if targets.empty?
        UI.messagebox('Select one or more placed cabinets first, then click Recolor.')
        return
      end

      finish_opts = begin
        parse_opts(opts_json, true)
      rescue StandardError
        KitchenCrafter.swallow('main.rb:5573', {})
      end
      mat_mode = (finish_opts[:mat_mode] || 'fronts').to_s
      panel_direction = finish_opts.key?(:panel_direction) ?
        finish_opts[:panel_direction] : true
      texture_direction = finish_opts[:texture_direction].to_s == 'horizontal' ?
        'horizontal' : 'vertical'

      # Resolve selection before closing: SketchUp may replace the live
      # selection when it exits a nested component edit context.
      close_active_contexts(model)
      model.start_operation('Recolor Cabinet', true)
      operation_open = true
      # All model mutation (material creation + recolor) lives inside the op so an
      # abort rolls it back and nothing leaks into the materials list.
      mat = resolve_finish(model, ftype, fvalue)
      unless mat
        model.abort_operation
        operation_open = false
        UI.messagebox('Pick a color or upload a material first.')
        return
      end
      mat = apply_texture_controls(mat, finish_opts)
      carc_mat = nil
      if %w[fronts fronts_only].include?(mat_mode)
        carc_mat = Builder.sheet_material(
          model, 'Cabinet Carcass', Builder::CARCASS_COLOR
        )
      end

      targets.map! { |target| isolate_recolor_target(target) }
      painted = Builder.with_finish_isolation_batch do
        targets.reduce(0) do |sum, target|
          count = paint_cabinet(target, mat, mat_mode, carc_mat, panel_direction,
                                texture_direction, finish_opts)
          if count > 0
            target.definition.set_attribute(Builder::ADICT, 'ftype', ftype.to_s)
            target.definition.set_attribute(Builder::ADICT, 'fvalue', fvalue.to_s)
            target.definition.set_attribute(Builder::ADICT, 'mat_mode', mat_mode)
            target.definition.set_attribute(Builder::ADICT, 'panel_direction', panel_direction)
            target.definition.set_attribute(Builder::ADICT, 'texture_direction', texture_direction)
            Builder.tag_opencutlist_materials(target.definition)
          end
          sum + count
        end
      end
      model.commit_operation
      operation_open = false
      UI.messagebox('No cabinet parts found in the selection.') if painted.zero?
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('main.rb:3231')
      end
      puts "[Kitchen Crafter] recolor failed: #{e.message}"
      UI.messagebox("Recolor failed: #{e.message}")
    end

    # Cabinet roots are organizational containers rather than cut-list boards.
    # Component roots use the permanent-edit helper; legacy Group roots are
    # forked only when their backing definition is actually shared.
    def self.isolate_recolor_target(target)
      return target if target.respond_to?(:valid?) && !target.valid?
      return target unless target.respond_to?(:definition) &&
                           target.respond_to?(:make_unique)

      definition = target.definition
      return target unless definition && definition.respond_to?(:instances)

      instances = definition.instances
      target = Builder.release_shared_part(target) if instances.length > 1
      target
    end

    # Paint the visible cabinet. mat_mode controls which parts receive the finish:
    #   'fronts' — doors/drawer fronts + plinth get mat; carcass gets carc_mat
    #   'full'   — everything gets mat
    PAINT_CARC = ['Carcass', 'Shelves', 'Divider', 'Appliance Frame'].freeze
    PAINT_FINISH = %w[Base].freeze   # plinth front board follows finish color
    # Room-facing plinth boards inside a Base group (corner cabinets expose two
    # legs of the L, blind corners a protruding return — all finish-colored).
    PLINTH_FACE = ['Plinth Front', 'Plinth Side Return', 'Plinth Corner Return'].freeze
    PAINT_DOOR = ['Front', 'Leaf', 'Blind Front'].freeze
    # Generated filler strips wrap their room-facing board in a group named
    # 'Carcass' (so carcass-only scopes still find the case), but the board is
    # an exposed front and must follow the front finish like the doors beside it.
    PAINT_FILLER = ['Filler Panel'].freeze
    SKIP_PAINT = %w[Appliances Countertop].freeze

    FINISH_SCOPE_NAMES = {
      'plinth' => ['Base', 'Kick Front', 'Plinth Front', 'Plinth Left Return', 'Plinth Right Return',
                   'Plinth Side Return', 'Plinth Corner Return', 'Adjustable Leg', 'Metal Leg', 'Plinth Clip'],
      'carcass' => ['Carcass', 'Frame Front', 'Corner Filler', 'Corner Filler Return'],
      'interiors' => ['Bottom', 'Top', 'Top Rail Front', 'Top Rail Back', 'Divider'],
      'shelves' => ['Shelves', 'Shelf', 'Carousel', 'Pantry Interior', 'Basket Base'],
      'backs' => ['Back', 'Back Wall'],
      'drawer_boxes' => ['Box', 'Drawer Bottom', 'Drawer Left', 'Drawer Right', 'Drawer Back',
                         'Gallery Rail', 'Glass Side Inserts'],
      'edge_bands' => ['Edge Band'],
      'worktop' => ['Countertop'],
      'sinks' => ['Sink', 'Bowl', 'Belfast Apron', 'Drainboard'],
      'glass' => ['Glass', 'Door Glass', 'Glass Side Inserts'],
      'appliances' => ['Appliances', 'Appliance Frame', 'Appliance Cavity', 'Appliance Handle',
                       'Controls', 'Refrigerator Liner', 'Magnetic Seal', 'Door Seal',
                       'Interior Light', 'Vent Slots'],
      'hardware' => ['Handle', 'Hinge', 'Hinge Plate', 'Hinge Link', 'Slide', 'Runner',
                     'Shelf Pins',
                     'Lift Hardware', 'Lift Hardware Fixed', 'Accessory Mounting',
                     'Blind Mechanism', 'Faucet', 'Tap', 'Sink Clips', 'Drain', 'Overflow',
                     'Waste Trap', 'Strainer Basket', 'Strainer Openings', 'Strainer Screw']
    }.freeze
    FAUCET_FINISH_PART_NAMES = [
      'Faucet', 'Tap', 'Mixer Body', 'Swivel Collar',
      'Swivel Gooseneck Spout', 'Aerator Sleeve', 'Aerator Collar',
      'Mixer Cartridge Housing', 'Mixer End Cap',
      'Lever Boss', 'Mixer Lever', 'Lever Tip'
    ].freeze

    def self.finish_scope_affects_fronts?(scope)
      %w[fronts fronts_only full fronts_plinth].include?(scope.to_s)
    end

    # Paint one production finish zone without flattening every cabinet material
    # into the same colour. Edge bands are OCL-typed materials on panel faces,
    # not separate solids, so that scope has its own definition-aware path.
    def self.paint_finish_scope(container, mat, scope, opts = {}, visited = {})
      return 0 unless container && mat

      scope = scope.to_s
      return Builder.repaint_edge_bands(container, mat) if scope == 'edge_bands'
      # Front/full scopes are already resolved by Builder so its directional UV
      # logic and carcass fallback remain authoritative.
      return 0 if finish_scope_affects_fronts?(scope)
      names = FINISH_SCOPE_NAMES[scope]
      names = ['Left Side', 'Right Side'] if scope == 'exposed_sides'
      return 0 unless names

      entities = container.respond_to?(:definition) ? container.definition.entities : container.entities
      count = 0
      entities.each do |entity|
        next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

        if scope == 'interiors' && %w[Left\ Side Right\ Side].include?(entity.name.to_s)
          paint_side_panel_face(entity, mat, entity.name.to_s == 'Left Side' ? :outside_right : :outside_left)
          count += 1
          next
        end

        if names.include?(entity.name.to_s)
          if scope == 'exposed_sides'
            paint_side_panel_face(entity, mat, entity.name.to_s == 'Left Side' ? :outside_left : :outside_right)
            count += 1
          elsif scope == 'hardware' && %w[Faucet Tap].include?(entity.name.to_s)
            # The faucet is an assembly of explicitly painted stainless/chrome
            # solids. Repainting only its root leaves every visible child on the
            # original finish, so update the metal envelope while preserving the
            # red/blue indices, gasket and aerator mesh.
            count += paint_faucet_finish(entity, mat)
          else
            entity.material = mat
            count += 1
          end
          next
        end

        definition = entity.definition
        key = definition.respond_to?(:entityID) ? definition.entityID : definition.object_id
        next if visited[key]

        visited[key] = true
        count += paint_finish_scope(entity, mat, scope, opts, visited)
      end
      count
    rescue StandardError => e
      puts "[Kitchen Crafter] scoped finish failed: #{e.message}"
      0
    end

    def self.paint_faucet_finish(root, mat)
      stack = [root]
      visited = {}
      count = 0
      until stack.empty?
        entity = stack.pop
        next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

        if FAUCET_FINISH_PART_NAMES.include?(entity.name.to_s)
          entity.material = mat
          count += 1
        end
        definition = entity.definition
        key = definition.respond_to?(:entityID) ? definition.entityID : definition.object_id
        next if visited[key]

        visited[key] = true
        definition.entities.each do |child|
          stack << child if child.is_a?(Sketchup::Group) || child.is_a?(Sketchup::ComponentInstance)
        end
      end
      count
    rescue StandardError => e
      puts "[Kitchen Crafter] faucet finish failed: #{e.message}"
      0
    end

    def self.paint_side_panel_face(group, mat, side)
      # The exposed-side finish is painted onto a face INSIDE the definition, and
      # case sides are shared cut-list boards — without isolating this instance
      # first, finishing one cabinet's end panel would finish every cabinet that
      # happens to use the same side, including ones not yet built.
      group = Builder.release_shared_part(group)
      faces = group.definition.entities.grep(Sketchup::Face)
      wanted = side == :outside_left ? -1.0 : 1.0
      candidates = faces.select { |face| face.normal.x * wanted > 0.92 }
      face = candidates.max_by { |item| item.respond_to?(:area) ? item.area.to_f : 0.0 }
      return unless face

      face.material = mat
      face.back_material = mat if face.respond_to?(:back_material=)
    rescue StandardError => e
      puts "[Kitchen Crafter] exposed-side finish skipped: #{e.message}"
    end

    # True if this container holds (at any depth) a group/instance that paint_cabinet
    # would actually paint. Used to avoid make_unique-ing branches with nothing to paint.
    def self.contains_paintable?(container)
      ents = container.respond_to?(:definition) ? container.definition.entities : container.entities
      ents.any? do |e|
        next false unless e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next false if SKIP_PAINT.include?(e.name)

        # Named parts are matched by NAME, not by entity class: cut-list boards
        # are components (OpenCutList) while their containers stay groups.
        if PAINT_FINISH.include?(e.name) || PAINT_CARC.include?(e.name) || PAINT_DOOR.include?(e.name)
          true
        else
          contains_paintable?(e)
        end
      end
    rescue StandardError => e
      KitchenCrafter.log_error('contains_paintable?', e)
      true   # on any doubt, fall back to the old always-descend behaviour (safe, just not optimal)
    end

    def self.paint_cabinet(container, mat, mat_mode = 'full', carc_mat = nil,
                           panel_direction = true, texture_direction = 'vertical',
                           finish_opts = {}, root_pass = true)
      ents = container.respond_to?(:definition) ? container.definition.entities : container.entities
      count = 0
      ents.each do |e|
        next unless e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if SKIP_PAINT.include?(e.name)

        if PAINT_FINISH.include?(e.name)
          e.make_unique
          # Only the room-facing kick boards take the finish; side returns and
          # feet stay case material (like the cabinet sides above them). Bases
          # with no named front board (metal frame) keep the whole-group paint.
          fronts = Builder.sub_parts(e.entities.to_a).select { |p| PLINTH_FACE.include?(p.name) }
          if mat_mode == 'fronts_only' && carc_mat && !fronts.empty?
            # Fronts only: the whole plinth reverts to case material.
            e.material = carc_mat
            fronts.each { |p| p.material = nil if p.material }
          elsif fronts.empty?
            e.material = mat
          else
            e.material = (mat_mode == 'fronts' && carc_mat) ? carc_mat : mat
            fronts.each do |p|
              p.material = mat
            end
          end
          count += 1
        elsif PAINT_CARC.include?(e.name)
          e.make_unique
          e.material = (%w[fronts fronts_only].include?(mat_mode) && carc_mat) ? carc_mat : mat
          count += 1
          count += paint_filler_boards(e, mat)
        elsif PAINT_DOOR.include?(e.name)
          if e.is_a?(Sketchup::ComponentInstance)
            e = Builder.isolate_shared_part(e, mat)
          elsif e.respond_to?(:make_unique)
            e.make_unique
          end
          e.material = mat
          count += 1
        else
          # Only clone + descend when this container actually holds a paintable leaf,
          # so recoloring one of several identical cabinets doesn't needlessly explode
          # shared definitions for branches that never get painted.
          if e.respond_to?(:make_unique) && contains_paintable?(e)
            e.make_unique
            count += paint_cabinet(e, mat, mat_mode, carc_mat, panel_direction,
                                   texture_direction, finish_opts, false)
          end
        end
      end
      if root_pass
        # Apply directional UVs after all finish scopes have assigned their
        # final materials. The collector supplies each front's real transform,
        # ordinal, and persistent path instead of resetting every leaf to 0.
        Builder.apply_directional_fronts(ents, mat, panel_direction,
                                         texture_direction, {}, finish_opts)
      end
      count
    end

    # The board inside a generated filler's 'Carcass' wrapper carries its own
    # material, so painting the wrapper alone leaves it on the build-time front
    # colour. Every paint mode gives it the finish, matching the doors.
    def self.paint_filler_boards(wrapper, mat)
      return 0 unless wrapper.respond_to?(:definition)

      count = 0
      Builder.sub_parts(wrapper.definition.entities.to_a).each do |part|
        next unless PAINT_FILLER.include?(part.name.to_s)

        part = Builder.isolate_shared_part(part, mat)
        part.material = mat
        count += 1
      end
      count
    end

    # Keep old name as alias for any external callers.
    def self.paint_fronts(container, mat); paint_cabinet(container, mat); end

    # Texture filenames are model data and can be copied from another machine or
    # edited in a shared SKP. Only files inside the extension's package or its
    # user-data texture store are trusted for direct Ruby filesystem reads.
    # Explicit file-picker selections take a separate import path below.
    def self.texture_path_key(path)
      value = File.expand_path(path.to_s).tr('\\', '/').sub(%r{/+\z}, '')
      RUBY_PLATFORM =~ /mswin|mingw|cygwin/i ? value.downcase : value
    end

    def self.texture_path_within?(path, root)
      candidate = texture_path_key(path)
      boundary = texture_path_key(root)
      candidate == boundary || candidate.start_with?("#{boundary}/")
    end

    def self.trusted_texture_source_path(path)
      raw = path.to_s
      return nil if raw.empty? || raw.include?("\0")

      normalized = raw.tr('\\', '/')
      return nil if normalized.start_with?('//')
      return nil if normalized =~ /\A[A-Za-z][A-Za-z0-9+.-]*:\/\//
      return nil if normalized.split('/').include?('..')
      return nil unless normalized.start_with?('/') || raw =~ /\A[A-Za-z]:[\\\/]/

      candidate = File.expand_path(raw)
      # Legacy model stamps may still point to the old installed data store.
      # Rebase lexically to the copied profile file before any filesystem read;
      # the regular canonical-containment checks below still apply.
      LEGACY_DATA_DIRS.each do |legacy_dir|
        legacy_textures = File.join(legacy_dir, 'textures')
        next unless texture_path_within?(candidate, legacy_textures)

        migrate_user_data
        relative = candidate.tr('\\', '/')[File.expand_path(legacy_textures).tr('\\', '/').length..-1]
        candidate = File.join(USER_TEXTURES_DIR, relative.sub(%r{\A/+}, ''))
        break
      end
      root = [MODULE_DIR, USER_TEXTURES_DIR].find do |root_path|
        texture_path_within?(candidate, root_path)
      end
      return nil unless root

      # Resolve after the lexical boundary check so a symlink below a trusted
      # root cannot redirect a model-supplied filename outside that root.
      root_stat = File.lstat(root)
      return nil if root_stat.symlink? || !root_stat.directory?
      candidate_stat = File.lstat(candidate)
      return nil if candidate_stat.symlink? || !candidate_stat.file?
      root_real = File.realpath(root)
      candidate_real = File.realpath(candidate)
      return nil unless texture_path_within?(candidate_real, root_real)
      return nil unless File.file?(candidate_real)

      candidate_real
    rescue Errno::ENOENT
      KitchenCrafter.report_rescue('main.rb:6655')
      nil
    rescue StandardError => e
      KitchenCrafter.log_error('trusted_texture_source_path', e)
      nil
    end

    # A path returned by the explicit image picker may be read once to import a
    # copy. It is validated before any size check or copy, and the model later
    # points only at the content-addressed copy in USER_TEXTURES_DIR.
    def self.local_texture_source(path)
      raw = path.to_s
      return nil if raw.empty? || raw.include?("\0")

      normalized = raw.tr('\\', '/')
      return nil if normalized.start_with?('//')
      return nil if normalized =~ /\A[A-Za-z][A-Za-z0-9+.-]*:\/\//
      return nil if normalized.split('/').include?('..')
      return nil unless normalized.start_with?('/') || raw =~ /\A[A-Za-z]:[\\\/]/

      source = File.expand_path(raw)
      source_stat = File.lstat(source)
      return nil if source_stat.symlink? || !source_stat.file?
      real = File.realpath(source)
      return nil unless File.file?(real)
      return nil if File.size(real) > MAX_TEXTURE_FILE_BYTES

      real
    rescue Errno::ENOENT
      KitchenCrafter.report_rescue('main.rb:6683')
      nil
    rescue StandardError => e
      KitchenCrafter.log_error('local_texture_source', e)
      nil
    end

    def self.copy_texture_to_user_data(path)
      source = local_texture_source(path)
      return nil unless source

      ext = File.extname(source).downcase
      return nil unless TEXTURE_EXTENSIONS.include?(ext)

      FileUtils.mkdir_p(USER_TEXTURES_DIR)
      texture_dir_stat = File.lstat(USER_TEXTURES_DIR)
      raise 'Kitchen Crafter refused a symbolic-link texture directory.' if
        texture_dir_stat.symlink?
      raise 'Kitchen Crafter texture directory is not a regular directory.' unless
        texture_dir_stat.directory?

      root = File.realpath(USER_TEXTURES_DIR)
      digest = Digest::SHA256.file(source).hexdigest
      target = File.join(root, "#{digest}#{ext}")
      if File.exist?(target) || File.symlink?(target)
        target_stat = File.lstat(target)
        raise 'Kitchen Crafter refused a symbolic-link texture file.' if
          target_stat.symlink?
        raise 'Kitchen Crafter texture target is not a regular file.' unless
          target_stat.file?
      end

      unless File.file?(target)
        temporary = "#{target}.tmp-#{Process.pid}-#{Thread.current.object_id}"
        File.open(temporary, 'wbx') do |output|
          File.open(source, 'rb') { |input| IO.copy_stream(input, output) }
        end
        if File.exist?(target) || File.symlink?(target)
          target_stat = File.lstat(target)
          raise 'Kitchen Crafter refused a symbolic-link texture file.' if
            target_stat.symlink?
          raise 'Kitchen Crafter texture target is not a regular file.' unless
            target_stat.file?
        else
          File.rename(temporary, target)
        end
      end
      trusted_texture_source_path(target)
    rescue StandardError => e
      KitchenCrafter.log_error('copy_texture_to_user_data', e)
      nil
    ensure
      begin
        File.delete(temporary) if defined?(temporary) && temporary && File.exist?(temporary)
      rescue StandardError => e
        KitchenCrafter.log_error('copy_texture_to_user_data cleanup', e)
      end
    end

    # --- Upload an image as a front material --------------------------------
    def self.same_texture_file?(candidate, selected)
      left = candidate.to_s
      right = selected.to_s
      return false if left.empty? || right.empty?

      File.identical?(left, right) || File.expand_path(left) == File.expand_path(right)
    rescue StandardError
      KitchenCrafter.report_rescue('main.rb:3472')
      false
    end

    def self.upload_material
      model = active_model_or_notify('uploading a cabinet material')
      return nil unless model
      selected_path = UI.openpanel('Choose an image for the front material', '',
                                   'Images|*.jpg;*.jpeg;*.png;*.bmp;*.tif;*.tga;||')
      return nil unless selected_path

      source = local_texture_source(selected_path)
      raise ArgumentError, 'Choose a local image file on this computer.' unless source
      path = copy_texture_to_user_data(source)
      raise 'Kitchen Crafter could not store the selected image.' unless path

      operation_open = false
      model.start_operation('Upload Cabinet Material', true)
      operation_open = true
      mat = model.materials.find do |m|
        next false unless plugin_finish_material?(m)

        t = m.texture
        existing = t && trusted_texture_source_path(t.filename.to_s)
        existing && same_texture_file?(existing, path)
      end
      unless mat
        base = File.basename(source, '.*')
        name = "Kitchen Crafter Finish - #{base}"
        suffix = 1
        while model.materials[name]
          suffix += 1
          name = "Kitchen Crafter Finish - #{base} (#{suffix})"
        end
        mat = allocate_plugin_finish_material(model, name, 'upload')
        mat.texture = path
      end
      mark_plugin_finish_material(mat, 'upload')
      normalize_texture_size(mat)

      c = mat.color
      hex = c ? format('#%02x%02x%02x', c.red, c.green, c.blue) : '#cccccc'
      tex = mat.texture
      width_mm = tex ? (tex.width.to_f * 25.4).round(1) : 610.0
      height_mm = tex ? (tex.height.to_f * 25.4).round(1) : 610.0
      result = [mat.name, hex, material_texture_data_uri(mat), width_mm, height_mm]
      model.commit_operation
      operation_open = false
      result
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('main.rb:5854')
      end
      puts "[Kitchen Crafter] upload_material failed: #{e.message}"
      UI.messagebox("Could not load that image as a material:\n#{e.message}")
      nil
    end

    # Clamp a texture's real-world size to something cabinet-sane. Images import
    # at their pixel size in inches, so a 4000px photo tiles at ~100 m and a door
    # shows one giant near-uniform corner of it (often reads as solid black).
    TEX_TARGET_W = 24.0   # inches (~61 cm) — roughly one door width per tile
    def self.normalize_texture_size(mat)
      t = mat && mat.texture
      return unless t

      w = t.width.to_f
      h = t.height.to_f
      return if w <= 0 || h <= 0
      return if w.between?(6.0, 96.0)   # already a plausible real-world size

      t.size = [TEX_TARGET_W, TEX_TARGET_W * h / w]
    rescue StandardError => e
      puts "[Kitchen Crafter] normalize_texture_size failed: #{e.message}"
    end

    # Browser-displayable data URI for a material's texture (nil if none).
    # Prefer the original image file only when it is package-owned. Embedded
    # textures with no filename and owned formats that need conversion fall
    # back to a private PNG export; a non-owned legacy filename is discarded.
    def self.material_texture_data_uri(mat)
      tmp = nil
      t = mat && mat.texture
      return nil unless t

      src = t.filename.to_s
      trusted_src = trusted_texture_source_path(src)
      # A non-empty filename came from the model. Do not probe, read, or ask
      # SketchUp to export it when it is outside our owned texture roots.
      return nil if !src.empty? && !trusted_src

      ext = File.extname(trusted_src.to_s).downcase
      mime = TEXTURE_MIME[ext]
      if mime && trusted_src && File.size(trusted_src) <= MAX_TEXTURE_FILE_BYTES
        bytes = File.binread(trusted_src)
        return "data:#{mime};base64,#{[bytes].pack('m0')}" unless bytes.empty?
      end

      temporary = Tempfile.new(['kitchen_crafter_texture_', '.png'])
      tmp = temporary.path
      temporary.close
      return nil unless t.write(tmp) && File.file?(tmp)
      return nil if File.size(tmp) > MAX_TEXTURE_FILE_BYTES

      data = [File.binread(tmp)].pack('m0')
      data.empty? ? nil : "data:image/png;base64,#{data}"
    rescue StandardError => e
      puts "[Kitchen Crafter] material_texture_data_uri failed: #{e.message}"
      nil
    ensure
      begin
        File.delete(tmp) if tmp && File.exist?(tmp)
      rescue StandardError => e
        puts "[Kitchen Crafter] temporary texture cleanup failed: #{e.message}"
      end
    end

    # --- Dialog --------------------------------------------------------------
    # Open a placed Auto/freeform root and, once the HtmlDialog bridge is ready,
    # focus the exact nested cabinet chosen by the native model context menu.
    # execute_script calls are ordered, so load_selection establishes the draft
    # before the second call selects or hands off the requested module.
    def self.open_managed_module_editor(root, module_id = nil, target = 'kitchen')
      raise 'The generated kitchen is no longer available.' if
        root.respond_to?(:valid?) && !root.valid?

      model = active_model_or_notify('opening a cabinet editor')
      return false unless model
      model.selection.clear
      model.selection.add(root)
      @pending_managed_module_editor = {
        module_id: module_id.to_s,
        target: target.to_s
      }

      if @dialog && @dialog_ready
        flush_pending_managed_module_editor
        @dialog.bring_to_front if @dialog.respond_to?(:bring_to_front)
      elsif @dialog
        @dialog.show
      else
        show_dialog
      end
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] could not open generated cabinet editor: #{e.message}"
      UI.messagebox("Could not open that cabinet for editing: #{e.message}")
      false
    end

    def self.flush_pending_managed_module_editor
      pending = @pending_managed_module_editor
      return false unless @dialog && @dialog_ready && pending

      load_selection
      @dialog.execute_script(
        'window.CM && CM.openManagedModuleFromSketchUp && ' \
        "CM.openManagedModuleFromSketchUp(#{pending[:module_id].to_json}, " \
        "#{pending[:target].to_json});"
      )
      @pending_managed_module_editor = nil
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] generated cabinet handoff failed: #{e.message}"
      false
    end

    def self.preview_dialog_ready?
      !!(@dialog && @dialog_ready)
    end

    # Send one preview action directly into the already-open Configurator.
    # The native viewport tool uses this one-way bridge for keyboard actions;
    # routing back through preview_toolbar_action would re-enter the tool and
    # recurse instead of changing the Configurator state.
    def self.preview_dialog_action(action)
      return false unless preview_dialog_ready?

      @dialog.execute_script(
        'window.CM && CM.linePreviewToolbarAction && ' \
        "CM.linePreviewToolbarAction(#{action.to_s.to_json});"
      )
      true
    rescue StandardError => e
      KitchenCrafter.log_error('preview dialog action', e)
      false
    end

    def self.flush_preview_configurator
      return false unless preview_dialog_ready? && @pending_preview_configurator

      action = @pending_preview_action
      @dialog.execute_script(
        'window.CM && CM.openConfiguratorPreview && CM.openConfiguratorPreview();'
      )
      unless action.nil? || action.empty?
        @dialog.execute_script(
          'window.CM && CM.linePreviewToolbarAction && ' \
          "CM.linePreviewToolbarAction(#{action.to_json});"
        )
      end
      @pending_preview_configurator = false
      @pending_preview_action = nil
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] preview Configurator handoff failed: #{e.message}"
      false
    end

    def self.open_configurator_from_preview(action = nil)
      @pending_preview_configurator = true
      @pending_preview_action = action.nil? ? nil : action.to_s
      dialog = show_dialog
      flush_preview_configurator if preview_dialog_ready?
      dialog
    end

    def self.preview_toolbar_action(action)
      action = action.to_s
      return !!open_configurator_from_preview if action == 'open_configurator'

      model = active_model_or_notify('using the line preview')
      return false unless model

      # O selects SketchUp's persistent Orbit tool, so the picker no longer
      # receives arrow-key events even though its overlay remains visible.
      # Clicking the existing preview button while a camera tool owns the
      # viewport is a deliberate, one-click hand-off back to the picker.
      if action == 'toggle' && LinePreview.active? &&
         LinePreview.camera_tool_active?(model)
        return true if LinePreview.reactivate(model)
      end

      if preview_dialog_ready?
        if action == 'toggle'
          action = LinePreview.active? ? 'disable' : 'enable'
        end
        return preview_dialog_action(action)
      end

      case action
      when 'toggle'
        LinePreview.toggle(model)
      when 'previous', 'next', 'flip', 'previous_orientation',
           'next_orientation', 'previous_style', 'next_style', 'load_selection'
        LinePreview.start(model) unless LinePreview.active?
        return false unless LinePreview.active?

        return LinePreview.confirm_selection(model) if action == 'load_selection'

        return LinePreview.cycle_layout(action == 'previous' ? -1 : 1, model) if
          %w[previous next].include?(action)
        return LinePreview.cycle_style(action == 'previous_style' ? -1 : 1, model) if
          %w[previous_style next_style].include?(action)
        return LinePreview.cycle_orientation(
          action == 'previous_orientation' ? -1 : 1, model
        ) if %w[previous_orientation next_orientation].include?(action)

        LinePreview.flip_room_side(model)
      else
        false
      end
    rescue StandardError => e
      KitchenCrafter.log_error('preview toolbar action', e)
      false
    end

    # Keep the compact panel visible while focus moves to SketchUp's model
    # window or a native Measurements field. STYLE_UTILITY is SketchUp's
    # always-on-top HtmlDialog style; retain STYLE_DIALOG for API shims that do
    # not expose the utility constant.
    def self.dialog_window_style
      return UI::HtmlDialog::STYLE_UTILITY if defined?(UI::HtmlDialog::STYLE_UTILITY)

      UI::HtmlDialog::STYLE_DIALOG
    end

    def self.show_dialog
      if @dialog
        begin
          if @dialog.visible?
            rebind_dialog_selection(Sketchup.active_model)
            @dialog.bring_to_front
            return @dialog
          end
        rescue StandardError => e
          puts "[Kitchen Crafter] existing dialog could not be focused: #{e.message}"
        end

        @dialog_ready = false
        detach_dialog_observers
        @dialog.close rescue KitchenCrafter.swallow('main.rb:3629')
        @dialog = nil
      end
      @dialog_ready = false

      @dialog = UI::HtmlDialog.new(
        dialog_title: DIALOG_TITLE,
        preferences_key: 'com.kitchencrafter.panel',
        scrollable: true,
        resizable: true,
        width: 380,
        height: 724,
        min_width: 340,
        min_height: 83,
        style: dialog_window_style
      )
      dialog = @dialog
      # SketchUp 2017/2018 ignore constructor dimensions with preferences_key.
      # Sketchup.version uses API major versions (17/18), not calendar years.
      if Sketchup.respond_to?(:version) && Sketchup.version.to_i < 19
        dialog.set_size(380, 724)
      end
      @viewer_side_open = false

      @dialog.add_action_callback('cm_ready') do |_ctx|
        # A closed dialog can deliver a queued callback after the user has
        # reopened the panel. Never let that stale page bootstrap or mark the
        # replacement dialog as ready.
        next nil unless @dialog.equal?(dialog)
        # Without this rescue a failure here aborted the callback silently: the
        # panel never received CM.load and sat on "Loading cabinets…" forever,
        # with the only trace in the Ruby Console. Report it to the user in the
        # dialog they are actually looking at.
        @dialog_ready = true
        begin
          @dialog.execute_script("window.CM && CM.setStyles(#{JSON.generate(STYLES)});")
          @dialog.execute_script(
            "window.CM && CM.setContextMenuContract && " \
            "CM.setContextMenuContract(#{JSON.generate(context_menu_contract)});"
          )
          @dialog.execute_script("window.CM && CM.load(#{JSON.generate(read_catalog)});")
          set_catalog = kitchen_set_catalog
          @dialog.execute_script("window.CM && CM.loadKitchenSets && CM.loadKitchenSets(#{JSON.generate(set_catalog)},#{@kitchen_sets_library_error.to_json});")
          @dialog.execute_script("window.KCSLengths && KCSLengths.configure(#{JSON.generate(Units.metadata)});")
          push_selection_state(true)   # force initial Load/Update enabled state for the fresh page
          push_selected_line_state(true) # seed the Configurator from existing line picks
        rescue StandardError => e
          puts "[Kitchen Crafter] catalog load failed: #{e.message}\n#{Array(e.backtrace).first(6).join("\n")}"
          report_catalog_failure(e)
        end
        flush_pending_managed_module_editor
        flush_preview_configurator
        nil
      end

      # SketchUp can change the active model's length unit while this dialog is
      # still open. The catalog and all editor values are display-facing, so
      # give the page a small, read-only bridge to re-read the model unit and
      # convert its existing values without rebuilding anything.
      @dialog.add_action_callback('cm_units') do |_ctx|
        next nil unless @dialog.equal?(dialog)
        begin
          factor, unit_label, decimals = display_unit
          @dialog.execute_script(
            "window.CM && CM.setUnits(#{factor.to_f}, #{unit_label.to_json}, #{decimals.to_i});"
          )
          @dialog.execute_script("window.KCSLengths && KCSLengths.configure(#{JSON.generate(Units.metadata)});")
        rescue StandardError => e
          puts "[Kitchen Crafter] unit refresh failed: #{e.message}"
        end
        nil
      end

      @dialog.add_action_callback('cm_lengths') do |_ctx, request_id, entries_json|
        next nil unless @dialog.equal?(dialog)
        begin
          entries = Units.convert_entries(JSON.parse(entries_json.to_s))
          @dialog.execute_script(
            "window.KCSLengths && KCSLengths.receive(#{request_id.to_s.to_json}, #{JSON.generate(entries)});"
          )
        rescue StandardError => e
          KitchenCrafter.log_error('length conversion', e)
          @dialog.execute_script(
            "window.KCSLengths && KCSLengths.fail(#{request_id.to_s.to_json}, #{e.message.to_json});"
          )
        end
        nil
      end

      @dialog.add_action_callback('cm_generate_missing_thumbnails') do |_ctx|
        next nil unless @dialog.equal?(dialog)
        begin
          Thumbs.generate_all(true)
        rescue StandardError => e
          puts "[Kitchen Crafter] missing thumbnail generation failed: #{e.message}"
          UI.messagebox("Card image generation failed:\n\n#{e.class}: #{e.message}")
        end
        nil
      end

      # app.js sends (lib, file, style, ftype, fvalue, optsJson); file = preset key.
      # Each build starts a fresh error report: log_error only prints the first
      # occurrence of a given failure, so the seen-set is cleared here or a
      # problem reported once would stay silent for the rest of the session.
      @dialog.add_action_callback('cm_place') do |_ctx, _lib, key, style, ftype, fvalue, opts_json|
        next nil unless @dialog.equal?(dialog)
        KitchenCrafter.reset_error_log!
        place_cabinet(key, style, ftype, fvalue, opts_json)
        nil
      end

      # Draw mode: app.js sends the card key, or an edited preview spec JSON
      # (empty when the stable key is enough).
      @dialog.add_action_callback('cm_draw') do |_ctx, _lib, key, spec_json, style, ftype, fvalue, opts_json|
        next nil unless @dialog.equal?(dialog)
        KitchenCrafter.reset_error_log!
        draw_cabinet(key, spec_json, style, ftype, fvalue, opts_json)
        nil
      end

      @dialog.add_action_callback('cm_draw_stop') do |_ctx|
        next nil unless @dialog.equal?(dialog)
        stop_draw
        nil
      end

      # Advanced panel: build a custom cabinet from a JSON spec.
      @dialog.add_action_callback('cm_build') do |_ctx, spec_json, style, ftype, fvalue, opts_json|
        next nil unless @dialog.equal?(dialog)
        KitchenCrafter.reset_error_log!
        build_custom(spec_json, style, ftype, fvalue, opts_json)
        nil
      end

      # Island workflow: build one managed assembly from its module recipe.
      @dialog.add_action_callback('cm_build_island') do |_ctx, spec_json, style, ftype, fvalue, opts_json|
        next nil unless @dialog.equal?(dialog)
        KitchenCrafter.reset_error_log!
        build_island(spec_json, style, ftype, fvalue, opts_json)
        nil
      end

      @dialog.add_action_callback('cm_update_auto_layout') do |_ctx, spec_json, style, ftype, fvalue, opts_json, edit_target_token, dispatch_token|
        next nil unless @dialog.equal?(dialog)
        begin
          update_auto_layout(spec_json, style, ftype, fvalue, opts_json, edit_target_token)
        ensure
          notify_auto_build_finished(dispatch_token)
        end
      end
      @dialog.add_action_callback('cm_build_freeform_scene') do |_ctx, spec_json, style, ftype, fvalue, opts_json, dispatch_token|
        next nil unless @dialog.equal?(dialog)
        watching = false
        begin
          KitchenCrafter.reset_error_log!
          watching = build_freeform_scene(spec_json, style, ftype, fvalue, opts_json) do
            notify_auto_build_finished(dispatch_token)
          end
        ensure
          notify_auto_build_finished(dispatch_token) unless watching
        end
        nil
      end
      @dialog.add_action_callback('cm_update_freeform_scene') do |_ctx, spec_json, style, ftype, fvalue, opts_json, edit_target_token, dispatch_token|
        next nil unless @dialog.equal?(dialog)
        begin
          update_freeform_scene(spec_json, style, ftype, fvalue, opts_json, edit_target_token)
        ensure
          notify_auto_build_finished(dispatch_token)
        end
        nil
      end
      @dialog.add_action_callback('cm_build_auto_layout') do |_ctx, spec_json, style, ftype, fvalue, opts_json, dispatch_token|
        next nil unless @dialog.equal?(dialog)
        watching = false
        scheduled = false
        completion_notified = false
        perform_build = lambda do
          begin
            watching = build_auto_layout(spec_json, style, ftype, fvalue, opts_json,
                                         dispatch_token) do
              completion_notified = true
              notify_auto_build_finished(dispatch_token)
            end
            unless watching
              completion_notified = true
              notify_auto_build_finished(dispatch_token)
            end
          rescue StandardError => e
            # A timer callback must still release the browser's pending state if
            # an unexpected Ruby exception escapes the build routine.
            completion_notified = true
            notify_auto_build_finished(dispatch_token)
            puts "[Kitchen Crafter] deferred automatic kitchen build failed: #{e.message}"
          end
        end
        begin
          KitchenCrafter.reset_error_log!
          line_anchored = begin
            payload = JSON.parse(spec_json)
            payload['exact_recipe'] == true && payload['selected_line_data'].is_a?(Hash)
          rescue StandardError => e
            KitchenCrafter.log_error('main spec_json parse', e)
            false
          end
          if line_anchored && defined?(UI) && UI.respond_to?(:start_timer)
            # Turn on the native overlay before yielding to SketchUp's event
            # loop. The short timer gives the viewport a real paint frame for
            # the generation banner before the synchronous definition build.
            if defined?(LinePreview) && LinePreview.respond_to?(:begin_generation)
              LinePreview.begin_generation(Sketchup.active_model)
            end
            begin
              UI.start_timer(0.05, false) { perform_build.call }
              scheduled = true
            rescue StandardError => e
              # Fall back to the synchronous path if this SketchUp version
              # refuses a one-shot timer; the build routine still cleans up
              # the native generation state in its ensure block.
              puts "[Kitchen Crafter] deferred build timer unavailable: #{e.message}"
              perform_build.call
            end
          else
            perform_build.call
          end
        ensure
          notify_auto_build_finished(dispatch_token) unless watching || scheduled || completion_notified
        end
        nil
      end
      @dialog.add_action_callback('cm_plan_kitchen_set') do |_ctx, draft_json, style, opts_json, request_id, lengths_json|
        next nil unless @dialog.equal?(dialog)
        begin
          settings = auto_build_settings(style, parse_opts(opts_json, true))
          if lengths_json && !lengths_json.to_s.empty?
            fitted = KitchenSets.fit_to_lengths(draft_json, JSON.parse(lengths_json))
            recipe = KitchenSets.recipe(fitted, settings)
            @dialog.execute_script("CM.receiveKitchenSetFit(#{JSON.generate(fitted)},#{JSON.generate(recipe)},#{request_id.to_json});")
          else
            recipe = KitchenSets.recipe(draft_json, settings)
            @dialog.execute_script("CM.receiveKitchenSetRecipe(#{JSON.generate(recipe)},#{request_id.to_json});")
          end
        rescue StandardError => e
          KitchenCrafter.log_error('Kitchen set recipe', e)
          @dialog.execute_script("CM.kitchenSetError(#{e.message.to_json},#{request_id.to_json});")
        end
        nil
      end

      @dialog.add_action_callback('cm_save_kitchen_set') do |_ctx, payload, request_id|
        next nil unless @dialog.equal?(dialog)
        begin
          item = save_kitchen_set(payload)
          @dialog.execute_script("CM.kitchenSetSaved(#{JSON.generate(item)},#{JSON.generate(kitchen_set_catalog)},#{request_id.to_json});")
        rescue StandardError => error
          KitchenCrafter.log_error('save kitchen set', error)
          @dialog.execute_script("CM.kitchenSetSaveError(#{error.message.to_json},#{request_id.to_json});")
        end
        nil
      end

      @dialog.add_action_callback('cm_draw_kitchen_set') do |_ctx, payload, style, ftype, fvalue, options, token|
        next nil unless @dialog.equal?(dialog)
        draw_kitchen_set(payload, style, ftype, fvalue, options, token)
        nil
      end
      @dialog.add_action_callback('cm_draw_kitchen_set_stop') do |_ctx|
        next nil unless @dialog.equal?(dialog)
        stop_set_draw
        nil
      end

      @dialog.add_action_callback('cm_plan_auto_layout') do |_ctx, spec_json, style, opts_json, request_id|
        next nil unless @dialog.equal?(dialog)
        plan_auto_layout(spec_json, style, opts_json, request_id)
        nil
      end
      @dialog.add_action_callback('cm_preview_auto_layout') do |_ctx, spec_json, style, ftype, fvalue, opts_json, request_id|
        next nil unless @dialog.equal?(dialog)
        MeshPreview.update(dialog, spec_json, style, ftype, fvalue, opts_json, request_id) if defined?(MeshPreview)
        nil
      end
      @dialog.add_action_callback('cm_set_native_kitchen_style') do |_ctx, style|
        next nil unless @dialog.equal?(dialog)
        LinePreview.remember_style(style)
        nil
      end
      @dialog.add_action_callback('cm_set_native_base_storage_front') do |_ctx, value|
        next nil unless @dialog.equal?(dialog)
        LinePreview.remember_base_storage_front(value)
        nil
      end
      @dialog.add_action_callback('cm_set_native_hide_interior') do |_ctx, value|
        next nil unless @dialog.equal?(dialog)
        LinePreview.remember_hide_interior(value)
        nil
      end
      @dialog.add_action_callback('cm_line_preview_update') do |_ctx, payload_json|
        next nil unless @dialog.equal?(dialog)
        was_active = LinePreview.active?
        begin
          payload = JSON.parse(payload_json.to_s)
          if payload['enabled'] == true &&
             !payload['recipe'].is_a?(Hash) &&
             payload['planning_payload'].is_a?(Hash)
            options_json = JSON.generate(payload['builder_options'] || {})
            options = parse_opts(options_json, true)
            payload['recipe'] = auto_recipe_from_payload(
              payload['planning_payload'], payload['style'].to_s, options
            )
          end
          LinePreview.update_from_configurator(payload, Sketchup.active_model)
          focus_model_window if payload['enabled'] == true && !was_active
        rescue ArgumentError => e
          LinePreview.update_from_configurator(
            { 'enabled' => true, 'error' => e.message }, Sketchup.active_model
          )
        rescue StandardError => e
          KitchenCrafter.log_error('Configurator viewport preview', e)
          LinePreview.update_from_configurator(
            { 'enabled' => true,
              'error' => "The viewport preview failed: #{e.message}" },
            Sketchup.active_model
          )
        end
        nil
      end

      # Advanced panel: save the current design as a reusable preset card.
      @dialog.add_action_callback('cm_save') do |_ctx, spec_json, style, ftype, fvalue, opts_json|
        next nil unless @dialog.equal?(dialog)
        save_preset(spec_json, style, ftype, fvalue, opts_json)
        nil
      end

      # Configurator workflow: save/load the complete recipe and its shared
      # settings as a portable JSON file. Loading is read-only on the model;
      # the browser restores the draft and the user still chooses Generate.
      @dialog.add_action_callback('cm_save_config') do |_ctx, config_json|
        next nil unless @dialog.equal?(dialog)
        save_config_file(config_json)
        nil
      end
      @dialog.add_action_callback('cm_load_config') do |_ctx|
        next nil unless @dialog.equal?(dialog)
        load_config_file
        nil
      end

      # Delete a user-saved preset.
      @dialog.add_action_callback('cm_delete') do |_ctx, key|
        next nil unless @dialog.equal?(dialog)
        delete_preset(key)
        nil
      end

      # Read the selected cabinet's settings into the panel for editing.
      @dialog.add_action_callback('cm_load_selection') do |_ctx|
        next nil unless @dialog.equal?(dialog)
        load_selection
        nil
      end

      # Write the Product URL + free-text notes onto the selected cabinet(s).
      @dialog.add_action_callback('cm_save_notes') do |_ctx, url, text, category, swing_override|
        next nil unless @dialog.equal?(dialog)
        save_notes(url, text, category, swing_override)
        nil
      end

      # Rebuild the selected cabinet(s) in place from the current panel settings.
      @dialog.add_action_callback('cm_update') do |_ctx, spec_json, style, ftype, fvalue, opts_json|
        next nil unless @dialog.equal?(dialog)
        update_selection(spec_json, style, ftype, fvalue, opts_json)
        nil
      end

      @dialog.add_action_callback('cm_update_island') do |_ctx, spec_json, style, ftype, fvalue, opts_json|
        next nil unless @dialog.equal?(dialog)
        update_island_selection(spec_json, style, ftype, fvalue, opts_json)
        nil
      end

      # Finish-menu update: apply Open / Hide-interior / finish to the selection
      # WITHOUT changing each cabinet's design (it keeps its own stamped spec).
      @dialog.add_action_callback('cm_update_settings') do |_ctx, ftype, fvalue, opts_json|
        next nil unless @dialog.equal?(dialog)
        update_settings_selection(ftype, fvalue, opts_json)
        nil
      end

      @dialog.add_action_callback('cm_upload_finish') do |_ctx|
        next nil unless @dialog.equal?(dialog)
        res = upload_material
        if res
          name, hex, tex_uri, width_mm, height_mm = res
          dialog.execute_script(
            "window.CM && CM.finishUploaded(#{name.to_json}, #{hex.to_json}, #{tex_uri.to_json}, #{width_mm.to_f}, #{height_mm.to_f});"
          )
        end
        nil
      end

      # 3D preview pane: build the cabinet mesh and push triangles to WebGL.
      @dialog.add_action_callback('cm_preview_mesh') do |_ctx, spec_json, style, ftype, fvalue, opts_json, request_id|
        next nil unless @dialog.equal?(dialog)
        MeshPreview.update(dialog, spec_json, style, ftype, fvalue, opts_json, request_id) if defined?(MeshPreview)
        nil
      end

      # The compact dialog keeps the shared 3D pane inline, so opening it no
      # longer expands the HtmlDialog over the SketchUp workspace.
      @dialog.add_action_callback('cm_preview_pane') do |_ctx, _show|
        next nil unless @dialog.equal?(dialog)
        # The inline pane must preserve a user's chosen window size.
        nil
      end

      # Match Window Crafter's compact viewer: keep the settings palette at its
      # current width and grow the dialog sideways for a full-height preview.
      @dialog.add_action_callback('cm_viewer_side') do |_ctx, show, settings_width|
        next nil unless @dialog.equal?(dialog) && dialog.respond_to?(:set_size)

        begin
          current = dialog.respond_to?(:get_size) ? dialog.get_size : [380, 724]
          current_w = current && current[0] ? current[0].to_i : 380
          current_h = current && current[1] ? current[1].to_i : 724
          palette_w = settings_width.to_i
          palette_w = 380 unless palette_w >= 300 && palette_w <= 900

          if show.to_s == 'true'
            @viewer_original_width = current_w unless @viewer_side_open
            minimum_width = palette_w + VIEWER_SIDE_MIN
            wanted_width = [@viewer_side_width || palette_w + VIEWER_SIDE_WIDTH,
                            minimum_width].max
            dialog.set_size(wanted_width, current_h) if current_w < minimum_width
            @viewer_side_open = true
          else
            if @viewer_side_open && current_w >= palette_w + VIEWER_SIDE_MIN
              @viewer_side_width = current_w
            end
            @viewer_side_open = false
            restore_width = @viewer_original_width || current_w
            @viewer_original_width = nil
            dialog.set_size(restore_width, current_h) if current_w != restore_width
          end
        rescue StandardError => e
          KitchenCrafter.log_error('viewer side', e)
        end
        nil
      end

      @dialog.add_action_callback('cm_open_export') do |_ctx|
        next nil unless @dialog.equal?(dialog)
        Sketchup.require 'kitchen_crafter/exporter' unless defined?(KitchenCrafter::Export)
        KitchenCrafter::Export.show_export_dialog
      end

      # Attach a selection observer so Load/Update enable when a placed cabinet
      # is selected, and detach it when the dialog closes.
      @last_sel_count = nil   # force the next push (fresh dialog page)
      @last_sel_key = nil
      @last_line_selection_key = nil
      rebind_dialog_selection(Sketchup.active_model, false)
      dialog.set_on_closed do
        # Detach from the EXACT selection we attached to (the active model may have
        # changed since open), and clear dialog state so nothing scripts a closed window.
        # begin/end (not a bare block rescue) — SketchUp 2017's Ruby 2.2 can't
        # parse rescue directly inside a do...end block.
        begin
          # The close event for an old window may arrive after a replacement
          # dialog has already been installed. Its observers and global state
          # belong to the replacement, so ignore the stale event entirely.
          next unless @dialog.equal?(dialog)
          detach_dialog_observers
          @dialog = nil
          @dialog_ready = false
          @viewer_side_open = false
          @pending_preview_configurator = false
          @pending_preview_action = nil
          @pending_managed_module_editor = nil
          @last_sel_count = nil
          @last_sel_key = nil
          @last_line_selection_key = nil
        rescue StandardError => e
          puts "[Kitchen Crafter] dialog close cleanup failed: #{e.message}"
        end
      end

      @dialog.set_file(HTML_FILE)
      @dialog.show
    end

    # Current door-swing convention for the 2D FRONT elevations (persisted).
    # 'latch' = point toward the handle, 'hinge' = point toward the hinge,
    # 'off' = no symbols. Read by the exporter too.
    def self.swing_pref
      v = Sketchup.read_default(
        'KitchenCrafter', 'swing_apex',
        # Pre-rename preferences section, so an existing user keeps their choice.
        Sketchup.read_default('KitchenCabinetStudio', 'swing_apex', 'latch')
      ).to_s
      %w[hinge latch off].include?(v) ? v : 'latch'
    end

    # SketchUp renders SVG command icons on Windows and PDF command icons on
    # macOS. Keep the platform-specific vector choice in one place so the two
    # commands cannot drift back to an SVG-only Mac path. A small raster asset
    # remains as the compatibility fallback for older SketchUp builds or a
    # partially installed asset set.
    def self.toolbar_icon_path(stem, raster_fallback)
      vector_extension = Sketchup.platform == :platform_osx ? 'pdf' : 'svg'
      candidates = [
        File.join(ICONS_DIR, "#{stem}.#{vector_extension}"),
        File.join(ICONS_DIR, raster_fallback)
      ]
      candidates.find { |path| File.file?(path) }
    end

    # --- Menu / toolbar ------------------------------------------------------
    unless defined?(@ui_built) && @ui_built
      menu = UI.menu('Extensions')
      kcs_menu = menu.add_submenu('Kitchen Crafter')
      kcs_menu.add_item('Open Panel') { show_dialog }
      kcs_menu.add_item('Preview Selected Lines') { preview_toolbar_action('toggle') }
      kcs_menu.add_item('Edit Generated Kitchen Cabinets') do
        NativeContextMenu.activate(Sketchup.active_model)
      end
      kcs_menu.add_item('Resize Cabinet (Stretch)') { Resizer.activate_tool }
      kcs_menu.add_item('Export 2D Documentation…') { Export.run }
      kcs_menu.add_item('Export Cabinet Notes…') { Export.run_notes }

      # Thumbnail (card image) generation — covers built-in presets AND
      # user-saved custom cabinets. "Missing" renders only cards with no PNG yet
      # (fast, the usual pick after saving a custom preset); "All" re-renders
      # everything (after a style/geometry change).
      thumb_menu = kcs_menu.add_submenu('Generate Card Images')
      thumb_menu.add_item('Missing Only') { Thumbs.generate_all(true) }
      thumb_menu.add_item('Regenerate All…') do
        if UI.messagebox("Re-render ALL cabinet card images?\nThis replaces every existing thumbnail and can take a minute.", MB_YESNO) == IDYES
          Thumbs.generate_all(false)
        end
      end

      # Door-swing convention shown on the 2D-drawing FRONT elevations. Persisted
      # across sessions; the checkmark tracks the current choice.
      swing_menu = kcs_menu.add_submenu('Door swing on elevations')
      add_swing_opt = lambda do |label, val|
        it = swing_menu.add_item(label) { Sketchup.write_default('KitchenCrafter', 'swing_apex', val) }
        swing_menu.set_validation_proc(it) { swing_pref == val ? MF_CHECKED : MF_UNCHECKED }
      end
      add_swing_opt.call('Point toward handle / latch  (AU: Latch ‹ Hinge)', 'latch')
      add_swing_opt.call('Point toward hinge  (VN: Latch › Hinge)', 'hinge')
      add_swing_opt.call('Off — no swing symbols', 'off')

      # Toolbars are keyed by name: a name shared with a sibling plugin makes
      # UI::Toolbar.new return that plugin's bar and merge the buttons onto it.
      # Own product name keeps this toolbar independent.
      @toolbar = UI::Toolbar.new('Kitchen Crafter')
      @open_command = UI::Command.new('Kitchen Crafter') { show_dialog }
      @open_command.tooltip         = 'Kitchen Crafter'
      @open_command.status_bar_text = 'Open the Kitchen Crafter panel.'
      # Vector toolbar icons are platform specific: SketchUp reads SVG on
      # Windows and PDF on macOS. Handing macOS an .svg draws nothing at all —
      # the button comes up blank — so the platform-specific vector is always
      # preferred and the PNG is only a compatibility fallback.
      #
      # The toolbar_kitchen_crafter.svg/.pdf variants are used here rather than
      # logo.svg because a command icon must not carry a solid background; see
      # the comment in that file.
      small_icon = toolbar_icon_path(
        'toolbar_kitchen_crafter', 'toolbar_kitchen_crafter_24.png'
      )
      large_icon = toolbar_icon_path(
        'toolbar_kitchen_crafter', 'toolbar_kitchen_crafter_48.png'
      )

      @open_command.small_icon = small_icon if small_icon
      @open_command.large_icon = large_icon if large_icon
      @toolbar.add_item(@open_command)

      # Selected-line preview is now launched from the Kitchen Plan page. Keep
      # the Extensions-menu command above as a direct shortcut, but do not add
      # a second toolbar button for the same workflow.

      @toolbar.restore
      @toolbar.show

      @ui_built = true
    end
  end
end

# Load the geometry + thumbnail modules via Sketchup.require (NOT plain `load`):
# it transparently resolves the encrypted `.rbe` files produced by SketchUp
# extension signing/encryption as well as plain `.rb` in development. A hardcoded
# `load File.join(..., 'builder.rb')` raises LoadError on a signed/encrypted
# install, because the file on disk is `builder.rbe`, not `builder.rb`.
Sketchup.require 'kitchen_crafter/builder'
Sketchup.require 'kitchen_crafter/island_builder'
Sketchup.require 'kitchen_crafter/auto_layout_builder'
Sketchup.require 'kitchen_crafter/thumbnailer'
Sketchup.require 'kitchen_crafter/exporter'
Sketchup.require 'kitchen_crafter/resizer'
Sketchup.require 'kitchen_crafter/draw_tool'
Sketchup.require 'kitchen_crafter/island_placement_space'
Sketchup.require 'kitchen_crafter/cabinet_placement_tool'
Sketchup.require 'kitchen_crafter/continuous_worktop'
Sketchup.require 'kitchen_crafter/smart_cutouts'

# Auto Layout recipe v2 contract library (research map milestone 0). These are
# pure data modules with no SketchUp API use and no callbacks: nothing in the
# running plugin calls them yet. They load here so the planner work in milestone
# 1 has them available, and so a load error surfaces at startup rather than at
# first use.
Sketchup.require 'kitchen_crafter/layout_contract'
Sketchup.require 'kitchen_crafter/layout_recipe'
Sketchup.require 'kitchen_crafter/layout_migration'
Sketchup.require 'kitchen_crafter/layout_validator'
Sketchup.require 'kitchen_crafter/layout_openings'
Sketchup.require 'kitchen_crafter/planning_request'
Sketchup.require 'kitchen_crafter/layout_upper_planner'
Sketchup.require 'kitchen_crafter/layout_pick_interpreter'
Sketchup.require 'kitchen_crafter/layout_l_planner'
Sketchup.require 'kitchen_crafter/layout_planner'
Sketchup.require 'kitchen_crafter/kitchen_sets'
Sketchup.require 'kitchen_crafter/worktop_planner'
Sketchup.require 'kitchen_crafter/layout_builder'
Sketchup.require 'kitchen_crafter/set_draw_tool'
Sketchup.require 'kitchen_crafter/freeform_scene'
Sketchup.require 'kitchen_crafter/freeform_builder'
Sketchup.require 'kitchen_crafter/native_context_menu'
KitchenCrafter::SmartCutouts.install
KitchenCrafter::NativeContextMenu.install

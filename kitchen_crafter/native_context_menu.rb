# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

require 'json'

module KitchenCrafter
  # Native model-window editing for cabinets nested inside a generated Auto or
  # Free-design kitchen. A generated kitchen is deliberately one organizational
  # ComponentInstance, so SketchUp's ordinary Select tool can only identify the
  # outer root. Tool#getMenu supplies the cursor coordinates that are required
  # to deep-pick the nested module while preserving that manufacturing hierarchy.
  module NativeContextMenu
    module_function

    MODULE_ID_ATTRIBUTE = LayoutBuilder::MODULE_ID_ATTRIBUTE
    MODULE_RUN_ATTRIBUTE = LayoutBuilder::MODULE_RUN_ATTRIBUTE
    MODULE_LEVEL_ATTRIBUTE = LayoutBuilder::MODULE_LEVEL_ATTRIBUTE
    CONTEXT_MENU_CONTRACT_FILE = File.expand_path(
      'context_menu_contract.json',
      File.dirname(__FILE__.dup.force_encoding(::Encoding::UTF_8))
    ).freeze

    STRUCTURAL_KINDS = %w[corner blind_corner].freeze
    FINISHING_EXCLUDED_KINDS = %w[
      corner blind_corner filler panel plinth hood worktop
    ].freeze
    FIXED_PRODUCT_FRONTS = %w[
      freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595
      freestanding_cooker_600
      freestanding_washing_machine_600 wall_mounted_hood_598
    ].freeze
    STANDALONE_CONTEXT_SCHEMA = 'kcs.native_standalone'.freeze
    # Internal metadata carried only on the transient native-menu document.
    # Island recipes themselves remain unchanged; this lets menu eligibility
    # use the front envelope stamped on the island root instead of assuming
    # the global 19 mm default.
    ISLAND_FRONT_THICKNESS_KEY = '__kcs_front_thickness_mm'.freeze
    QUICK_FRONT_EXCLUDED_KINDS = %w[
      corner blind_corner filler panel plinth hood sink dishwasher waste oven
      refrigeration laundry
    ].freeze
    OPEN_EXCLUDED_KINDS = %w[filler panel plinth worktop hood open_shelf].freeze

    @installed = false unless instance_variable_defined?(:@installed)
    @active_tool = nil unless instance_variable_defined?(:@active_tool)
    @host_restores ||= {}
    @material_style_clipboard = nil unless
      instance_variable_defined?(:@material_style_clipboard)

    class AppWatcher < Sketchup::AppObserver
      def onCloseModel(model) # rubocop:disable SketchupSuggestions/Compatibility -- only SketchUp 2027 and newer dispatch this callback
        KitchenCrafter::NativeContextMenu.clear_host_restores_for_model(model)
      end

      def onQuit
        KitchenCrafter::NativeContextMenu.clear_host_restores
      end
    end

    # Catalog, Custom, Configurator, and this native SketchUp menu all read the
    # same choice registry. Main owns the live-dialog copy; the file fallback
    # keeps this module independently testable and avoids requiring Main merely
    # to deep-pick a generated cabinet.
    def context_menu_contract
      @context_menu_contract ||= begin
        value = if defined?(Main) && Main.respond_to?(:context_menu_contract)
                  Main.context_menu_contract
                else
                  JSON.parse(File.read(CONTEXT_MENU_CONTRACT_FILE, encoding: 'UTF-8'))
                end
        unless value.is_a?(Hash) &&
               value['schema_id'].to_s == 'kcs.cabinet_context_menu' &&
               value['version'].to_i == 1
          raise 'The cabinet context-menu contract is missing or unsupported.'
        end
        value
      end
    end

    def contract_items(key)
      items = context_menu_contract[key.to_s]
      items.is_a?(Array) ? items : []
    end

    def contract_counts(key, fallback)
      values = contract_items(key).map do |value|
        begin
          Integer(value)
        rescue ArgumentError, TypeError
          KitchenCrafter.report_rescue('native_context_menu.rb:71')
          nil
        end
      end.compact.uniq.sort
      values.empty? ? fallback : values
    end

    def contract_label(key, fallback)
      labels = context_menu_contract['labels']
      value = labels.is_a?(Hash) ? labels[key.to_s] : nil
      value.to_s.empty? ? fallback.to_s : value.to_s
    end

    # Semantic menu actions are registered once in the shared JSON contract.
    # Browser and native renderers use these helpers only to select and label
    # actions; their existing callbacks remain surface adapters.
    def menu_action_supports_surface?(action, surface)
      return true if surface.to_s.empty?

      surfaces = action['surfaces']
      !surfaces.is_a?(Array) || surfaces.empty? || surfaces.map(&:to_s).include?(surface.to_s)
    end

    def menu_actions_for(target, surface = nil)
      actions = context_menu_contract['menu_actions']
      return [] unless actions.is_a?(Array)

      actions.select do |item|
        item.is_a?(Hash) && item['target'].to_s == target.to_s &&
          menu_action_supports_surface?(item, surface)
      end
             .sort_by { |item| item['order'].to_i }
    end

    def menu_action_label(action, checked = false, count = nil)
      return '' unless action.is_a?(Hash)

      label = checked && action['checked_label'] ? action['checked_label'] : action['label']
      label.to_s.gsub('{count}', count.nil? ? '' : count.to_i.to_s)
    end

    def menu_action_for(target, command, surface = nil)
      menu_actions_for(target, surface).find do |action|
        action['command'].to_s == command.to_s
      end
    end

    # Lightweight/detailed is persisted differently for each native context:
    # managed Auto/Freeform recipes carry it in builder_options, islands carry
    # it on the root stamp, and standalone cabinets carry it on their product
    # stamp. Missing legacy metadata means detailed, matching Builder's
    # historical default and keeping old cabinets editable.
    def detailed_interiors?(context = nil, document = nil, entry = nil)
      raw = nil
      if document.is_a?(Hash)
        build_settings = document['build_settings']
        if build_settings.is_a?(Hash)
          options = build_settings['builder_options']
          raw = options['hide_interior'] if options.is_a?(Hash) &&
                                             options.key?('hide_interior')
          raw = build_settings['hide_interior'] if raw.nil? &&
                                                    build_settings.key?('hide_interior')
        end
        raw = document['hide_interior'] if raw.nil? && document.key?('hide_interior')
      end
      raw = entry['hide_interior'] if raw.nil? && entry.is_a?(Hash) &&
                                      entry.key?('hide_interior')
      if raw.nil? && context.is_a?(Hash) && context[:root]
        begin
          settings = Builder.settings_of(context[:root])
          raw = settings['hide_interior'] if settings.is_a?(Hash) &&
                                             settings.key?('hide_interior')
        rescue StandardError
          KitchenCrafter.report_rescue('native_context_menu.rb:143')
        end
      end
      !native_boolean_or(raw, 'Cabinet interiors', false)
    end

    def native_detailed_action_visible?(action, context, document = nil, entry = nil)
      action['visible_when'].to_s != 'detailed_interiors' ||
        detailed_interiors?(context, document, entry)
    end

    def native_exit_label
      %w[cabinet kitchen_root island_root island_module].each do |target|
        action = menu_action_for(target, 'exit_native_editing', 'native')
        return menu_action_label(action) if action
      end
      'Exit Kitchen Cabinet Editing'
    end

    def island_module_types
      types = context_menu_contract['island_module_types']
      return types if types.is_a?(Array) && !types.empty?

      [
        { 'value' => 'door', 'label' => 'Door cabinet', 'fixed_width' => false },
        { 'value' => 'drawers', 'label' => 'Drawer cabinet', 'fixed_width' => false },
        { 'value' => 'oven_housing', 'label' => 'Built-in oven', 'fixed_width' => true },
        { 'value' => 'built_in_dishwasher_598', 'label' => 'Integrated dishwasher', 'fixed_width' => true },
        { 'value' => 'under_counter_fridge', 'label' => 'Built-in bar fridge', 'fixed_width' => true },
        { 'value' => 'pullout_waste_sorting_600', 'label' => 'Waste sorter', 'fixed_width' => true },
        { 'value' => 'under_sink_waste_sorting_600', 'label' => 'Under-sink waste', 'fixed_width' => true }
      ]
    end

    # This is an intentionally small native tool: left-click only updates the
    # cabinet under the pointer, while right-click receives SketchUp's real Menu
    # object and the screen coordinates needed by PickHelper. Orbit and pan keep
    # their normal temporary-tool behavior, and Escape returns to Select.
    class CabinetTool
      def activate
        Sketchup.status_text =
          'Right-click a generated Kitchen Crafter cabinet for its settings. Press Esc to exit.'
      rescue StandardError => e
        puts "[Kitchen Crafter] cabinet edit tool activation warning: #{e.message}"
      end

      def deactivate(_view)
        NativeContextMenu.clear_active_tool(self)
        Sketchup.status_text = ''
      rescue StandardError => e
        puts "[Kitchen Crafter] cabinet edit tool cleanup warning: #{e.message}"
      end

      def onLButtonDown(_flags, x, y, view)
        context = NativeContextMenu.context_at(view, x, y)
        return unless context && context[:root]

        NativeContextMenu.select_root(context[:root], context[:model])
        label = context[:entry] ? NativeContextMenu.entry_label(context[:entry]) : 'generated kitchen'
        Sketchup.status_text =
          "#{label} selected. Right-click for Kitchen Crafter settings."
      rescue StandardError => e
        puts "[Kitchen Crafter] cabinet pick failed: #{e.message}"
      end

      def getMenu(menu, _flags = nil, x = nil, y = nil, view = nil)
        model = Sketchup.active_model
        view ||= model && model.active_view
        return nil unless view

        context = x.nil? || y.nil? ? nil : NativeContextMenu.context_at(view, x, y)
        if context && context[:root]
          NativeContextMenu.populate(menu, context)
        else
          menu.add_item(NativeContextMenu.native_exit_label) do
            NativeContextMenu.deactivate(view.model)
          end
        end
        nil
      rescue StandardError => e
        puts "[Kitchen Crafter] native context menu failed: #{e.message}"
        menu.add_item('Kitchen Crafter menu unavailable') {}
        nil
      end

      def onCancel(_reason, view)
        NativeContextMenu.deactivate(view.model)
      rescue StandardError => e
        puts "[Kitchen Crafter] cabinet edit tool cancel warning: #{e.message}"
      end
    end

    def install
      return if @installed
      return false unless defined?(UI) && UI.respond_to?(:add_context_menu_handler)

      UI.add_context_menu_handler do |menu|
        begin
          model = Sketchup.active_model
          # CabinetTool#getMenu owns the active-tool menu. The global handler
          # otherwise adds the same actions a second time.
          next if @active_tool
          context = context_from_selection(model)
          # Selecting several Base cabinets offers one worktop across them,
          # whatever the primary context is (or whether there is one at all).
          worktop_run = continuous_worktop_run(model)
          if context && context[:root]
            # Everything this plugin contributes hangs off ONE named submenu.
            # SketchUp's context menu is shared with every other extension, so
            # appending a dozen items at the top level buries the native
            # commands and collides with the other plugins the user has
            # installed. native_root_menu falls back to the flat menu if a
            # SketchUp build ever refuses the submenu.
            add_continuous_worktop_item(menu, model, worktop_run)
            root = native_root_menu(menu)
            # A generated kitchen is already a valid native context target.
            # Populate its kitchen menu immediately instead of forcing the user
            # to switch into the deep-pick tool before any options appear. If
            # SketchUp selected a nested module, context_from_selection resolves
            # that module and populate emits the full cabinet menu instead.
            populate(root, context)
            next
          end

          target = resizer_target_from_selection(model)
          next unless target || !worktop_run.empty?

          add_continuous_worktop_item(menu, model, worktop_run)
          next unless target

          root = native_root_menu(menu)

          resize_action = menu_action_for('cabinet', 'cabinet.resize', 'native')
          resize_label = resize_action ? menu_action_label(resize_action) : 'Resize cabinet (stretch)'
          root.add_item(resize_label) do
            Resizer.activate_tool
          end
        rescue StandardError => e
          puts "[Kitchen Crafter] global context menu skipped: #{e.message}"
        end
      end
      if Sketchup.respond_to?(:add_observer)
        @app_observer ||= AppWatcher.new
        Sketchup.add_observer(@app_observer)
      end
      @installed = true
    rescue StandardError => e
      puts "[Kitchen Crafter] context menu installation failed: #{e.message}"
      false
    end

    # The single named entry this extension adds to SketchUp's native context
    # menu. Separated from the native commands above it, so the plugin reads as
    # one item rather than a wall of loose entries.
    NATIVE_ROOT_LABEL = 'Kitchen Crafter'.freeze

    def native_root_menu(menu)
      menu.add_separator
      submenu = menu.respond_to?(:add_submenu) ? menu.add_submenu(NATIVE_ROOT_LABEL) : nil
      submenu || menu
    rescue StandardError => e
      puts "[Kitchen Crafter] context submenu unavailable: #{e.message}"
      menu
    end

    def continuous_worktop_run(model)
      return [] unless defined?(ContinuousWorktop)

      run = ContinuousWorktop.candidates(model)
      run.length >= 2 ? run : []
    rescue StandardError => e
      puts "[Kitchen Crafter] continuous worktop check failed: #{e.message}"
      []
    end

    def add_continuous_worktop_item(menu, model, run)
      return false if run.nil? || run.empty?

      menu.add_item("#{ContinuousWorktop::COMMAND_NAME} (#{run.length} Cabinets)") do
        ContinuousWorktop.make(model, run)
      end
      true
    end

    def resizer_target_from_selection(model)
      return nil unless defined?(Resizer)
      return nil unless model && model.respond_to?(:selection)

      model.selection.to_a.find { |entity| Resizer.resizable_entity?(entity) }
    rescue StandardError => e
      puts "[Kitchen Crafter] resizer context-menu check failed: #{e.message}"
      nil
    end

    # Named for its first use; it now also covers a cabinet inside a
    # generated (Auto) kitchen, which the stretch tool resizes through the
    # kitchen recipe. Islands and freeform scenes keep their own editors.
    def standalone_resize_available?(context)
      return false unless context && defined?(Resizer)
      if context[:root_type] == :auto
        return false unless context[:module_instance] && context[:entry]

        return Resizer.resizable_entity?(context[:module_instance])
      end
      return false unless context[:root_type] == :standalone

      Resizer.resizable_entity?(context[:root])
    rescue StandardError => e
      puts "[Kitchen Crafter] standalone resize check failed: #{e.message}"
      false
    end

    def material_style_clipboard?
      @material_style_clipboard.is_a?(Hash)
    end

    # Add finish-only clipboard actions to every Kitchen Crafter product
    # context. Generated kitchen modules use their authoritative root, so a
    # paste cannot desynchronise one child from the saved recipe.
    def add_material_style_actions(menu, context)
      root = context && context[:root]
      return false unless root
      return false unless root.respond_to?(:definition) || root.respond_to?(:attribute_dictionary)
      return false unless Builder.settings_of(root).is_a?(Hash)

      add_menu_item(menu, 'Copy appearance', true) do
        copy_material_style(context)
      end
      if material_style_clipboard?
        add_menu_item(menu, 'Paste appearance', true) do
          paste_material_style(context)
        end
      end
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] material context-menu actions skipped: #{e.message}"
      false
    end

    def copy_material_style(context)
      root = context && context[:root]
      raise ArgumentError, 'Select a Kitchen Crafter product to copy its material style.' unless root

      @material_style_clipboard = Main.copy_material_style(root)
      Sketchup.status_text =
        'Material style copied. Select target cabinet(s) and choose Paste material style.'
      true
    rescue StandardError => e
      @material_style_clipboard = nil
      puts "[Kitchen Crafter] material style copy failed: #{e.message}"
      Sketchup.status_text = "Could not copy material style: #{e.message}"
      false
    end

    def paste_material_style(context)
      return false unless material_style_clipboard?

      model = context[:model] || Sketchup.active_model
      targets = material_style_targets(context, model)
      raise ArgumentError,
            'Select one or more Kitchen Crafter products to paste the material style.' if
        targets.empty?

      style = JSON.parse(JSON.generate(@material_style_clipboard))
      copied_options = style['opts'].is_a?(Hash) ? style['opts'] : {}
      batch = targets.size > 1
      if batch
        Main.close_active_contexts(model)
        model.start_operation('Paste Cabinet Finish', true)
        operation_open = true
      end
      targets.each do |target|
        select_root(target, model) unless batch
        target_settings = Main.material_style_settings(target) || Builder.settings_of(target)
        raise ArgumentError, 'A selected product has no readable settings.' unless target_settings.is_a?(Hash)

        payload = JSON.parse(JSON.generate(target_settings))
        copied_options.each do |key, value|
          payload[key.to_s] = JSON.parse(JSON.generate(value))
        end
        args = [style['ftype'].to_s, style['fvalue'].to_s, JSON.generate(payload)]
        args << target if batch
        updated = Main.update_settings_selection(*args)
        raise 'The selected product could not receive the material style.' unless updated
      end
      model.commit_operation if batch
      operation_open = false
      Sketchup.status_text = 'Material style pasted.'
      true
    rescue StandardError => e
      model.abort_operation if operation_open
      puts "[Kitchen Crafter] material style paste failed: #{e.message}"
      Sketchup.status_text = "Could not paste material style: #{e.message}"
      false
    end

    def material_style_targets(context, model)
      if context[:root_type] == :standalone && model.respond_to?(:selection)
        targets = model.selection.to_a.select do |entity|
          standalone_product_instance?(entity)
        end
        return targets.uniq unless targets.empty?
      end

      root = context[:root]
      root ? [root] : []
    rescue StandardError => e
      puts "[Kitchen Crafter] material paste target lookup failed: #{e.message}"
      []
    end

    def activate(model = nil)
      model ||= Sketchup.active_model
      return false unless model

      close_active_contexts(model)
      tool = CabinetTool.new
      @active_tool = tool
      model.select_tool(tool)
      true
    rescue StandardError => e
      @active_tool = nil
      puts "[Kitchen Crafter] could not activate cabinet editing: #{e.message}"
      UI.messagebox("Could not activate cabinet editing: #{e.message}")
      false
    end

    # A recipe-root rebuild must not erase the definition SketchUp currently has
    # open for component editing. Starting this dedicated tool is an explicit
    # switch back to generated-kitchen editing, so unwind to the model context
    # before any deep pick or menu action can rebuild that root.
    def close_active_contexts(model)
      return unless model.respond_to?(:active_path) && model.respond_to?(:close_active)

      32.times do
        break if Array(model.active_path).empty?

        model.close_active
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] could not close the active edit context: #{e.message}"
    end

    def deactivate(model = nil)
      model ||= Sketchup.active_model
      @active_tool = nil
      return false unless model

      model.select_tool(nil)
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] could not return to Select: #{e.message}"
      false
    end

    def clear_active_tool(tool)
      @active_tool = nil if @active_tool.equal?(tool)
    end

    def managed_root_definition?(definition)
      return false unless definition && definition.respond_to?(:get_attribute)

      auto_role = definition.get_attribute(Builder.adict_for(definition), 'auto_layout_role').to_s
      free_role = definition.get_attribute(Builder.adict_for(definition), 'freeform_scene_role').to_s
      auto_role == 'root' || free_role == 'root'
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:317')
      false
    end

    def managed_root_type(entity)
      return nil unless entity && entity.respond_to?(:definition)

      settings = Builder.settings_of(entity)
      return :island if defined?(IslandBuilder) &&
                        IslandBuilder.island_settings?(settings)
      return :auto if LayoutBuilder.managed_root_settings?(settings)
      return :freeform if FreeformBuilder.managed_root_settings?(settings)

      nil
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:331')
      nil
    end

    def module_instance?(entity)
      return false unless entity && entity.respond_to?(:definition)

      settings = Builder.settings_of(entity)
      return true if defined?(IslandBuilder) &&
                     IslandBuilder.nested_member_settings?(settings) &&
                     settings['island_role'].to_s == 'module'
      LayoutContract.value_of(settings, LayoutBuilder::ADICT_ROLE).to_s == 'module'
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:343')
      false
    end

    # A standalone cabinet is a normal placed ComponentInstance whose
    # definition carries Builder's product stamp but no Auto/Freeform/Island
    # root or module role. It needs the same right-click settings as a managed
    # module; the only difference is that its mutations rebuild that one
    # definition through Main's existing standalone update path.
    # allow_orphan accepts a generated-kitchen module whose root was exploded:
    # it is then an ordinary placed cabinet. Callers only pass it after
    # confirming no managed root exists above the entity.
    def standalone_product_instance?(entity, allow_orphan = false)
      return false unless entity && entity.respond_to?(:definition)

      settings = Builder.settings_of(entity)
      return false unless settings.is_a?(Hash)
      unless allow_orphan
        return false if LayoutBuilder.managed_settings?(settings)
        return false if defined?(FreeformBuilder) &&
                        FreeformBuilder.managed_settings?(settings)
        return false if defined?(IslandBuilder) &&
                        IslandBuilder.nested_member_settings?(settings)
      end

      # Builder stamps purchased accessories with the same dimensional keys as
      # cabinets.  Category is the authoritative distinction for a standalone
      # component: an appliance, worktop, sink, hob, hood, or other accessory
      # must never be offered the cabinet editor (which can otherwise rebuild
      # and replace its purchased definition as if it were a carcass).
      category = settings['category'].to_s
      unless %w[Base Wall Tall Corner].include?(category)
        return false
      end

      front = settings['front'].to_s
      !front.empty? && !standalone_dimensions(settings).nil?
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:378')
      false
    end

    def standalone_level(settings)
      category = settings && settings['category'].to_s.downcase
      wall = settings && settings.key?('wall') ?
        native_boolean(settings['wall'], 'Standalone wall flag') : false
      return 'wall' if wall
      return 'wall' if category == 'wall'
      return 'tall' if category == 'tall'

      'base'
    end

    def standalone_entry(root)
      settings = Builder.settings_of(root)
      return nil unless settings.is_a?(Hash)

      entry = JSON.parse(JSON.generate(settings))
      level = standalone_level(settings)
      front = settings['front'].to_s
      kind = settings['kind'].to_s
      kind = 'sink' if kind.empty? && (settings['fixture_model'] ||
        native_boolean_or(settings['sink'], 'Sink', false))
      kind = 'oven' if kind.empty? && %w[oven_housing oven_micro].include?(front)
      kind = 'refrigeration' if kind.empty? && front == 'fridge_freezer'
      kind = 'storage' if kind.empty?
      dimensions = standalone_dimensions(settings)
      return nil unless dimensions
      entry['id'] = 'standalone'
      entry['run_id'] = 'standalone'
      entry['level'] = level
      entry['kind'] = kind
      entry['front'] = front
      entry['width_mm'] = dimensions['width']
      entry['height_mm'] = dimensions['height']
      entry['depth_mm'] = dimensions['depth']
      # Stamped settings are persisted JSON, not trusted menu values. Do not
      # let Ruby's `to_i` truncate a fractional count before the standalone
      # rebuild reaches Main.spec_opts_from_stamp; rejecting it here keeps the
      # native context-menu path consistent with the other recipe ingress
      # paths.
      entry['drawers'] = standalone_storage_count(
        settings['drawers'], 0, 8, 'Standalone drawers'
      )
      entry['shelves'] = standalone_storage_count(
        settings['shelves'], 0, 6, 'Standalone shelves'
      )
      entry['position_mm'] = 0.0
      entry['wall'] = level == 'wall'
      upstand = settings.key?('upstand') ?
        native_boolean(settings['upstand'], 'Standalone upstand flag') : false
      if settings['finishing_parts'].is_a?(Hash)
        entry['finishing_parts'] = JSON.parse(
          JSON.generate(settings['finishing_parts'])
        )
      elsif settings['left_side_panel'] || settings['right_side_panel'] ||
            upstand
        entry['finishing_parts'] = {
          'left_side' => settings['left_side_panel'] || 'none',
          'right_side' => settings['right_side_panel'] || 'none',
          'upstand' => upstand,
          'panel_thickness_mm' => settings['finish_panel_thickness'],
          'upstand_height_mm' => settings['upstand_height'],
          'upstand_thickness_mm' => settings['upstand_thickness']
        }.reject { |_key, value| value.nil? }
      end
      entry
    rescue StandardError => e
      puts "[Kitchen Crafter] standalone cabinet read failed: #{e.message}"
      nil
    end

    # Stamped settings are persisted model data. Ruby's `to_f` turns a typo
    # such as "wide" into zero and lets NaN/Infinity travel through native
    # menu geometry, so normalize all three cabinet dimensions before a
    # standalone entry can be exposed to actions or the resizer.
    def standalone_dimensions(settings)
      return nil unless settings.is_a?(Hash)

      %w[width height depth].each_with_object({}) do |key, result|
        number = Float(settings[key])
        return nil unless number.finite? && number > 0.0

        result[key] = number
      end
    rescue TypeError, ArgumentError, RangeError
      KitchenCrafter.report_rescue('native_context_menu.rb:637')
      nil
    end

    def standalone_storage_count(value, default, maximum, label)
      return default if value.nil?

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

    def standalone_document(root)
      entry = standalone_entry(root)
      return nil unless entry

      level = entry['level'].to_s
      construction = Builder.normalize_construction_opts(
        Builder.settings_of(root) || {}
      )
      dimensions = {
        'base_height_mm' => level == 'base' ? entry['height_mm'] : 880.0,
        'wall_cabinet_height_mm' => level == 'wall' ? entry['height_mm'] : 800.0,
        'cabinet_depth_mm' => entry['depth_mm'],
        'wall_cabinet_depth_mm' => level == 'wall' ? entry['depth_mm'] : 389.0,
        'front_thickness_mm' => construction[:front]
      }
      {
        'schema_id' => STANDALONE_CONTEXT_SCHEMA,
        'modules' => [entry],
        'runs' => [{
          'id' => 'standalone',
          'clear_length_mm' => entry['width_mm'],
          'levels' => { level => {
            'module_ids_start_to_end' => ['standalone']
          } }
        }],
        'build_settings' => { 'resolved_dimensions' => dimensions }
      }
    end

    def stamp_module_instance(instance, entry)
      LayoutBuilder.stamp_module_instance(instance, entry)
    end

    def module_id_for(instance)
      return nil unless instance

      if instance.respond_to?(:get_attribute)
        island_id = instance.get_attribute(Builder.adict_for(instance), 'island_module_id', nil)
        return island_id.to_s unless island_id.to_s.empty?
        stored = instance.get_attribute(Builder.adict_for(instance), MODULE_ID_ATTRIBUTE, nil)
        return stored.to_s unless stored.to_s.empty?
      end
      name = instance.respond_to?(:name) ? instance.name.to_s : ''
      match = name.match(/\A([^\s]+)/)
      match ? match[1] : nil
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:475')
      nil
    end

    def context_at(view, x, y)
      helper = view.pick_helper
      helper.do_pick(x, y)
      model = view.respond_to?(:model) ? view.model : Sketchup.active_model
      active_path = model.respond_to?(:active_path) ? Array(model.active_path) : []
      root_context = nil
      helper.count.times do |index|
        picked = helper.path_at(index)
        next unless picked

        context = context_from_path(active_path + Array(picked), model)
        next unless context && context[:root]

        return context if context[:entry]
        root_context ||= context
      end
      root_context
    rescue StandardError => e
      puts "[Kitchen Crafter] deep pick failed: #{e.message}"
      nil
    end

    def context_from_selection(model)
      selected = model.selection.to_a
      active_path = model.respond_to?(:active_path) ? Array(model.active_path) : []
      selected.each do |entity|
        context = context_from_path(active_path + [entity], model)
        return context if context && context[:root]

        # Depending on SketchUp's current selection/edit context, a nested
        # module can be selected without its organizational root appearing in
        # active_path. Resolve that stamped module through the model's managed
        # roots so normal right-click still receives the cabinet menu.
        resolved = managed_context_for_selected_module(model, entity)
        return resolved if resolved
      end
      # Nothing resolved to a live kitchen: a module left behind by an
      # exploded kitchen is now just a placed cabinet.
      selected.each do |entity|
        context = context_from_path(active_path + [entity], model, true)
        return context if context && context[:root]
      end
      nil
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:516')
      nil
    end

    def managed_context_for_selected_module(model, target)
      return nil unless model && target && module_instance?(target)
      return nil unless model.respond_to?(:entities)

      model.entities.each do |candidate| # rubocop:disable SketchupSuggestions/ModelEntities -- search all top-level managed assemblies
        root_type = managed_root_type(candidate)
        next unless root_type

        nested_path = nested_instance_path(candidate, target)
        next unless nested_path

        return context_from_path([candidate] + nested_path, model)
      end
      nil
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:534')
      nil
    end

    # Return the instance path below +root_instance+ that reaches +target+.
    # Generated kitchens are acyclic, but definitions can be shared, so keep a
    # visited-definition set and a conservative depth limit for malformed or
    # legacy models.
    def nested_instance_path(root_instance, target, seen = {}, depth = 0)
      return nil if depth > 32
      return [] if root_instance.equal?(target)
      return nil unless root_instance.respond_to?(:definition)

      definition = root_instance.definition
      return nil unless definition && definition.respond_to?(:entities)
      key = definition.object_id
      return nil if seen[key]

      next_seen = seen.merge(key => true)
      definition.entities.each do |entity|
        return [entity] if entity.equal?(target)
        next unless entity.respond_to?(:definition)

        child = nested_instance_path(entity, target, next_seen, depth + 1)
        return [entity] + child if child
      end
      nil
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:561')
      nil
    end

    def context_from_path(path, model = nil, allow_orphan = false)
      root = nil
      root_type = nil
      module_instance = nil
      after_root = false

      Array(path).each do |entity|
        unless root
          type = managed_root_type(entity)
          if type
            root = entity
            root_type = type
            after_root = true
          end
          next
        end
        if after_root && module_instance?(entity)
          module_instance = entity
          break
        end
      end
      unless root
        standalone = Array(path).reverse.detect do |entity|
          standalone_product_instance?(entity, allow_orphan)
        end
        return nil unless standalone

        data = standalone_document(standalone)
        entry = data && entry_for(data, 'standalone')
        return nil unless entry

        return {
          root: standalone,
          root_type: :standalone,
          module_instance: standalone,
          module_id: 'standalone',
          document: data,
          entry: entry,
          model: model
        }
      end

      data = document_for_root(root, root_type)
      module_id = module_instance ? module_id_for(module_instance) : nil
      entry = module_id ? entry_for(data, module_id) : nil
      {
        root: root,
        root_type: root_type,
        module_instance: module_instance,
        module_id: module_id,
        document: data,
        entry: entry,
        model: model
      }
    end

    def document_for_root(root, root_type = nil)
      settings = Builder.settings_of(root)
      root_type ||= managed_root_type(root)
      if root_type == :island
        recipe = IslandBuilder.recipe_from_settings(settings)
        construction = Builder.normalize_construction_opts(settings || {})
        recipe[ISLAND_FRONT_THICKNESS_KEY] = construction[:front_thickness].to_f
        return recipe
      end
      return LayoutBuilder.recipe_from_settings(settings) if root_type == :auto
      return FreeformBuilder.scene_from_settings(settings) if root_type == :freeform
      return standalone_document(root) if root_type == :standalone

      nil
    end

    def entries_of(document)
      return [] unless document.is_a?(Hash)

      return island_entries(document) if defined?(IslandBuilder) &&
                                        document['category'].to_s == IslandBuilder::CATEGORY

      document['schema_id'].to_s == FreeformScene::SCHEMA_ID ?
        Array(document['placements']) : Array(document['modules'])
    end

    def island_entries(document)
      cursor = 0.0
      front_thickness = island_front_thickness(document)
      Array(document['modules']).map do |module_spec|
        entry = JSON.parse(JSON.generate(module_spec))
        front = entry['front'].to_s
        kind = case front
               when 'oven_housing' then 'oven'
               when 'built_in_dishwasher_598' then 'dishwasher'
               when 'pullout_waste_sorting_600', 'under_sink_waste_sorting_600' then 'waste'
               when 'under_counter_fridge' then 'refrigeration'
               else 'storage'
               end
        entry['run_id'] = 'island'
        entry['level'] = 'base'
        entry['kind'] = kind
        entry['front'] = front
        entry['width_mm'] = entry['width'].to_f
        entry['height_mm'] = document['body_height'].to_f
        entry['depth_mm'] = document['cabinet_depth'].to_f + front_thickness
        entry[ISLAND_FRONT_THICKNESS_KEY] = front_thickness
        entry['position_mm'] = cursor
        entry['fixture_model'] = { 'id' => entry['sink_model'] } if entry['sink_model']
        cursor += entry['width_mm']
        entry
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] island context entries failed: #{e.message}"
      []
    end

    def entry_for(document, module_id)
      entries_of(document).detect { |entry| entry['id'].to_s == module_id.to_s }
    end

    def entry_label(entry)
      return 'Cabinet' unless entry

      custom = entry['label'].to_s.strip
      return custom unless custom.empty?

      id = entry['id'].to_s
      kind = entry['kind'].to_s.tr('_', ' ')
      kind = kind.split.map { |word| word.capitalize }.join(' ')
      "#{id} #{kind}".strip
    end

    def editable?(entry, root_type = nil)
      return false unless entry
      return false if entry_locked?(entry)
      return false if STRUCTURAL_KINDS.include?(entry['kind'].to_s)
      return false if root_type == :auto && entry['level'].to_s == 'tall'

      true
    end

    # Auto Tall units remain fixed planning reservations for move/edit/remove,
    # but a replacement keeps the unit in the Tall reservation and is safe to
    # hand off to the Catalog chooser. This is deliberately limited to a real,
    # unlocked Tall module; structural corners and gaps are not cabinets.
    def tall_cabinet_replaceable?(entry, root_type = nil)
      return false unless entry && root_type == :auto
      return false unless entry['level'].to_s == 'tall'
      return false if entry_locked?(entry)
      return false if STRUCTURAL_KINDS.include?(entry['kind'].to_s)
      return false if %w[filler panel plinth].include?(entry['kind'].to_s)

      true
    end

    # The purchased refrigerator keeps its narrower replacement filter, while
    # the broader Tall eligibility above also makes the native menu useful for
    # regular, pantry, and oven Tall cabinets.
    def refrigerator_replaceable?(entry, root_type = nil)
      return false unless entry && root_type == :auto
      return false unless entry['level'].to_s == 'tall'
      return false unless entry['kind'].to_s == 'refrigeration'
      return false unless %w[
        fridge_freezer freestanding_fridge_836
        freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595
      ].include?(
        entry['front'].to_s
      )

      !entry_locked?(entry) && !STRUCTURAL_KINDS.include?(entry['kind'].to_s)
    end

    def replacement_editable?(entry, root_type = nil)
      editable?(entry, root_type) ||
        tall_cabinet_replaceable?(entry, root_type) ||
        refrigerator_replaceable?(entry, root_type)
    end

    def fixed_product?(entry)
      entry && FIXED_PRODUCT_FRONTS.include?(entry['front'].to_s)
    end

    def quick_front_options(entry, root_type = nil)
      return [] unless editable?(entry, root_type)
      return [] if QUICK_FRONT_EXCLUDED_KINDS.include?(entry['kind'].to_s)

      contract_items('cabinet_fronts').select do |choice|
        Array(choice['levels']).map(&:to_s).include?(entry['level'].to_s)
      end.map { |choice| choice['front'].to_s }.reject(&:empty?)
    end

    def interior_shelves?(entry, root_type = nil)
      entry && %w[base wall tall].include?(entry['level'].to_s) &&
        editable?(entry, root_type) &&
        !entry['hood_model'] && entry['kind'].to_s != 'open_shelf' &&
        %w[door glass_door open_shelf].include?(entry['front'].to_s)
    end

    def door_settings?(entry, root_type = nil)
      return false unless editable?(entry, root_type)
      return true if entry['front'].to_s == 'under_counter_fridge'
      return false if fixed_product?(entry)

      %w[door glass_door custom display pantry fridge_freezer]
        .include?(entry['front'].to_s)
    end

    def openable?(entry)
      return false unless entry
      return false if entry['front'].to_s == 'open'
      return false if OPEN_EXCLUDED_KINDS.include?(entry['kind'].to_s)

      !%w[filler open_shelf wall_mounted_hood_598].include?(entry['front'].to_s)
    end

    def finishing_capable?(entry)
      return false unless entry
      return false unless %w[base wall tall].include?(entry['level'].to_s)
      return false if fixed_product?(entry)

      !FINISHING_EXCLUDED_KINDS.include?(entry['kind'].to_s)
    end

    def finishing_parts(document, entry)
      raw = entry && entry['finishing_parts'].is_a?(Hash) ? entry['finishing_parts'] : {}
      dims = document && document['build_settings'] &&
             document['build_settings']['resolved_dimensions'] || {}
      {
        'left_side' => %w[none end cover].include?(raw['left_side'].to_s) ?
          raw['left_side'].to_s : 'none',
        'right_side' => %w[none end cover].include?(raw['right_side'].to_s) ?
          raw['right_side'].to_s : 'none',
        'panel_thickness_mm' => bounded_number(
          raw['panel_thickness_mm'], dims['front_thickness_mm'] || 19.0, 10.0, 40.0
        ),
        'upstand' => raw.key?('upstand') ?
          native_boolean(raw['upstand'], 'Upstand') : false,
        'upstand_height_mm' => bounded_number(
          raw['upstand_height_mm'], 100.0, 30.0, 600.0
        ),
        'upstand_thickness_mm' => bounded_number(
          raw['upstand_thickness_mm'], 20.0, 5.0, 50.0
        )
      }
    end

    def bounded_number(value, fallback, minimum, maximum)
      number = value.nil? ? fallback.to_f : value.to_f
      [[number, minimum].max, maximum].min
    end

    def occupied_levels(entry)
      levels = [entry['level'].to_s]
      levels.concat(Array(entry['occupies_levels']).map(&:to_s))
      levels.uniq
    end

    def share_band?(left, right)
      !(occupied_levels(left) & occupied_levels(right)).empty?
    end

    def side_exposed?(document, entry, side)
      return false unless document && entry && finishing_capable?(entry)

      if document['schema_id'].to_s == FreeformScene::SCHEMA_ID
        position = entry['position_mm'].to_f
        edge = side == :left ? position : position + entry['width_mm'].to_f
        neighbor = entries_of(document).detect do |other|
          next false if other.equal?(entry) || other['id'].to_s == entry['id'].to_s
          next false unless other['run_id'].to_s == entry['run_id'].to_s
          next false if other['front'].to_s == 'open' || !share_band?(entry, other)

          other_left = other['position_mm'].to_f
          other_right = other_left + other['width_mm'].to_f
          touching = side == :left ? other_right : other_left
          (touching - edge).abs <= 0.5
        end
        return neighbor.nil?
      end

      run = Array(document['runs']).detect { |item| item['id'].to_s == entry['run_id'].to_s }
      return false unless run

      band = entry['level'].to_s == 'wall' ? 'wall' : 'base'
      level = (run['levels'] || {})[band] || {}
      ids = Array(level['module_ids_start_to_end']).map(&:to_s)
      index = ids.index(entry['id'].to_s)
      return false if index.nil?

      neighbor_index = index + (side == :left ? -1 : 1)
      return true if neighbor_index < 0 || neighbor_index >= ids.length

      neighbor_id = ids[neighbor_index]
      return true if neighbor_id.nil?

      neighbor = entry_for(document, neighbor_id)
      neighbor.nil? || neighbor['front'].to_s == 'open'
    end

    def populate(menu, context)
      document = context[:document] || document_for_root(context[:root], context[:root_type])
      entry = context[:entry]
      if context[:root_type] == :island
        if entry
          populate_island_module_menu(menu, context, document, entry)
        else
          populate_island_menu(menu, context, document)
        end
        return
      end
      unless document && entry
        populate_kitchen_menu(menu, context, document)
        return
      end

      editable = editable?(entry, context[:root_type])
      add_disabled_item(menu, "#{entry_label(entry)} · #{entry['width_mm'].to_f.round} mm")
      menu.add_separator
      last_group = nil
      menu_actions_for('cabinet', 'native').each do |action|
        next unless native_cabinet_action_visible?(action, context, document, entry)

        group = action['group'].to_s
        menu.add_separator if last_group && last_group != group
        rendered = dispatch_native_cabinet_action(
          menu, action, context, document, entry, editable
        )
        last_group = group if rendered
      end
    end

    def populate_kitchen_menu(menu, context, document)
      add_disabled_item(menu, 'Generated Kitchen')
      menu.add_separator if add_material_style_actions(menu, context)
      last_group = nil
      menu_actions_for('kitchen_root', 'native').each do |action|
        next unless native_kitchen_root_action_visible?(action, document, context)

        group = action['group'].to_s
        menu.add_separator if last_group && last_group != group
        rendered = dispatch_native_kitchen_root_action(menu, action, context, document)
        last_group = group if rendered
      end
    end

    def native_cabinet_action_visible?(action, context, document, entry)
      return false unless native_detailed_action_visible?(action, context, document, entry)
      command = action['command'].to_s
      condition = action['visible_when'].to_s
      return context[:root_type] != :standalone if condition == 'managed_kitchen'
      return standalone_resize_available?(context) if condition == 'standalone_resize_available'
      return context[:root_type] == :auto if condition == 'auto_run_kitchen'

      case command
      when 'cabinet.render_settings'
        !quick_front_options(entry, context[:root_type]).empty? ||
          interior_shelves?(entry, context[:root_type]) ||
          door_settings?(entry, context[:root_type])
      when 'cabinet.render_appliances'
        %w[base wall].include?(entry['level'].to_s) ||
          (entry['kind'].to_s == 'oven' && entry['front'].to_s == 'oven_housing')
      when 'cabinet.render_finishing'
        finishing_capable?(entry)
      else
        true
      end
    end

    def native_cabinet_action_enabled?(action, editable)
      action['enabled_when'].to_s == 'editable' ? editable : true
    end

    def dispatch_native_cabinet_action(menu, action, context, document, entry, editable)
      command = action['command'].to_s
      case command
      when 'cabinet.render_settings'
        add_quick_front_menu(menu, context, document, entry)
      when 'cabinet.render_open_close'
        add_open_menu(menu, context, document, entry)
      when 'cabinet.render_appliances'
        add_appliance_menu(menu, context, document, entry)
      when 'cabinet.render_finishing'
        add_finishing_menu(menu, context, document, entry)
      when 'open_finish'
        add_menu_item(menu, menu_action_label(action), true) do
          open_editor(context, 'finish')
        end
      when 'open_notes'
        add_menu_item(menu, menu_action_label(action), true) do
          open_editor(context, 'notes')
        end
      when 'cabinet.edit'
        add_menu_item(
          menu, menu_action_label(action),
          native_cabinet_action_enabled?(action, editable)
        ) { open_editor(context, 'custom') }
      when 'cabinet.render_appearance'
        add_material_style_actions(menu, context)
      when 'cabinet.render_organize'
        add_organize_menu(menu, context, document, entry)
      when 'cabinet.render_kitchen'
        add_kitchen_menu(menu, context, document)
      when 'cabinet.resize'
        add_menu_item(menu, menu_action_label(action), true) do
          if context[:root_type] == :auto
            Resizer.activate_tool(context[:module_instance], context[:root])
          else
            Resizer.activate_tool
          end
        end
      when 'cabinet.move_left', 'cabinet.move_right'
        delta = command == 'cabinet.move_right' ? 1 : -1
        placement, = run_neighbour(live_arrangement_document(context, document),
                                   entry['id'], delta)
        add_menu_item(menu, menu_action_label(action), !placement.nil?) do
          move_entry(context, delta)
        end
      when 'cabinet.remove'
        add_menu_item(
          menu, menu_action_label(action),
          native_cabinet_action_enabled?(action, editable)
        ) { remove_entry(context) }
      when 'exit_native_editing'
        add_menu_item(menu, menu_action_label(action), true) do
          deactivate(context[:model] || Sketchup.active_model)
        end
      else
        return false
      end
      true
    end

    def native_kitchen_root_action_visible?(action, document, context = nil)
      return false unless native_detailed_action_visible?(action, context, document)
      condition = action['visible_when'].to_s
      return !document.nil? && document['build_settings'].is_a?(Hash) if condition == 'has_build_settings'
      return !@active_tool.nil? if condition == 'active_native_tool'

      command = action['command'].to_s
      return false if document.nil? && %w[
        kitchen.open_all kitchen.close_all kitchen.toggle_seamless_worktop
      ].include?(command)
      true
    end

    def dispatch_native_kitchen_root_action(menu, action, context, document)
      command = action['command'].to_s
      case command
      when 'kitchen.open_configurator'
        add_menu_item(menu, menu_action_label(action), true) do
          open_editor(context, 'kitchen')
        end
      when 'kitchen.open_all'
        add_menu_item(menu, menu_action_label(action), true) { set_all_open(context, 100) }
      when 'kitchen.close_all'
        add_menu_item(menu, menu_action_label(action), true) { set_all_open(context, 0) }
      when 'kitchen.toggle_seamless_worktop'
        raw_checked = document['build_settings']['seamless_worktop']
        checked = raw_checked.nil? ? false : native_boolean_or(
          raw_checked, 'Continuous worktop', false
        )
        add_checked_item(menu, menu_action_label(action), checked, true) do
          toggle_seamless_worktop(context)
        end
      when 'exit_native_editing'
        add_menu_item(menu, menu_action_label(action), true) do
          deactivate(context[:model] || Sketchup.active_model)
        end
      else
        return false
      end
      true
    end

    def populate_island_menu(menu, context, document)
      add_disabled_item(menu, 'Kitchen Island')
      menu.add_separator if add_material_style_actions(menu, context)
      actions = menu_actions_for('island_root', 'native')
      last_group = nil
      actions.each do |action|
        command = action['command'].to_s
        next if document.nil? && command != 'island.open_configurator'
        next unless native_detailed_action_visible?(action, context, document)
        next if action['visible_when'].to_s == 'active_native_tool' && !@active_tool

        menu.add_separator if last_group && last_group != action['group'].to_s
        last_group = action['group'].to_s
        case command
        when 'island.open_configurator'
          add_menu_item(menu, menu_action_label(action), true) { open_editor(context, 'kitchen') }
        when 'island.add_module'
          enabled = Array(document['modules']).length < 12
          add_menu_item(menu, menu_action_label(action), enabled) { island_add_module(context) }
        when 'island.open_all'
          add_menu_item(menu, menu_action_label(action), document['open'].to_f < 99.5) do
            update_island_options(context, open: 100)
          end
        when 'island.close_all'
          add_menu_item(menu, menu_action_label(action), document['open'].to_f > 0.5) do
            update_island_options(context, open: 0)
          end
        when 'island.toggle_interiors'
          hidden = native_boolean_or(
            island_option_value(context, 'hide_interior'), 'Island interiors', false
          )
          add_menu_item(menu, menu_action_label(action, hidden), true) do
            update_island_options(context, hide_interior: !hidden)
          end
        when 'island.toggle_lamps'
          state = island_toggle_action_state(action, document)
          construction = Builder.normalize_construction_opts(
            Builder.settings_of(context[:root]) || {}
          )
          add_menu_item(
            menu, menu_action_label(action, state[:checked], state[:count]),
            island_action_enabled?(action, document, nil, construction, context)
          ) { dispatch_island_menu_action(context, action, nil) }
        when 'island.reset'
          add_menu_item(menu, menu_action_label(action), true) { island_reset(context) }
        when 'open_finish'
          add_menu_item(menu, menu_action_label(action), true) { open_editor(context, 'finish') }
        when 'open_notes'
          add_menu_item(menu, menu_action_label(action), true) { open_editor(context, 'notes') }
        when 'exit_native_editing'
          add_menu_item(menu, menu_action_label(action), true) do
            deactivate(context[:model] || Sketchup.active_model)
          end
        end
      end
    end

    def populate_island_module_menu(menu, context, document, entry)
      add_disabled_item(menu, "Island Module #{entry['id']} · #{entry['width_mm'].to_f.round} mm")
      menu.add_separator if add_material_style_actions(menu, context)
      actions = menu_actions_for('island_module', 'native')
      last_group = nil
      actions.each do |action|
        next unless island_action_visible?(action, entry, context, document)

        menu.add_separator if last_group && last_group != action['group'].to_s
        last_group = action['group'].to_s
        if action['kind'].to_s == 'submenu'
          add_island_action_submenu(menu, action, context, document, entry)
        else
          state = island_toggle_action_state(action, document)
          construction = Builder.normalize_construction_opts(
            Builder.settings_of(context[:root]) || {}
          )
          enabled = island_action_enabled?(action, document, entry, construction, context)
          add_menu_item(
            menu, menu_action_label(action, state[:checked], state[:count]), enabled
          ) do
            dispatch_island_menu_action(context, action, entry)
          end
        end
      end
    end

    def island_action_visible?(action, entry, context = nil, document = nil)
      return false unless native_detailed_action_visible?(action, context, document, entry)
      case action['visible_when'].to_s
      when 'active_native_tool'
        !@active_tool.nil?
      when 'front_drawers'
        entry['front'].to_s == 'drawers'
      when 'front_door'
        entry['front'].to_s == 'door'
      when 'front_hinged'
        %w[door under_counter_fridge].include?(entry['front'].to_s)
      when 'front_oven'
        entry['front'].to_s == 'oven_housing'
      when 'supports_sink'
        %w[door drawers under_sink_waste_sorting_600].include?(entry['front'].to_s)
      when 'supports_cooktop'
        %w[door drawers oven_housing].include?(entry['front'].to_s)
      else
        true
      end
    end

    def island_action_enabled?(action, document, entry, construction = nil, context = nil)
      case action['enabled_when'].to_s
      when 'module_width_editable'
        !island_fixed_width?(entry)
      when 'module_not_first'
        island_module_index(document, entry) > 0
      when 'module_not_last'
        index = island_module_index(document, entry)
        index >= 0 && index < Array(document['modules']).length - 1
      when 'module_removable'
        Array(document['modules']).length > 1
      when 'island_module_can_open'
        detailed_interiors?(context, document, entry) &&
          openable?(entry) && entry['open'].to_f < 99.5
      when 'island_module_can_close'
        detailed_interiors?(context, document, entry) &&
          openable?(entry) && entry['open'].to_f > 0.5
      when 'lamp_layout_available'
        native_boolean_or(document['lamps'], 'Island pendant lamps', false) ||
          island_lamp_layout_available?(document, construction)
      else
        true
      end
    end

    def island_front_thickness(value)
      raw = value.is_a?(Hash) ? value[ISLAND_FRONT_THICKNESS_KEY] : nil
      number = finite_positive_dimension(raw)
      number || Builder::FRONT_T.to_f
    end

    def island_toggle_action_state(action, document)
      case action['command'].to_s
      when 'island.toggle_lamps'
        { checked: document.is_a?(Hash) && native_boolean_or(
            document['lamps'], 'Island pendant lamps', false
          ),
          count: document.is_a?(Hash) ?
            Builder.island_lamp_count(island_finished_width(document)) : 0 }
      else
        { checked: false, count: nil }
      end
    end

    def island_lamp_layout_available?(document, construction = nil)
      return false unless document.is_a?(Hash)
      IslandBuilder.lamp_layout_available?(document, construction)
    rescue StandardError => e
      KitchenCrafter.log_error('native_context_menu lamp layout', e)
      false
    end

    # Menu state must remain renderable when an already-enabled accessory has
    # become invalid after an external dimension edit. Reading the recipe's
    # stored spans directly avoids normalizing (and rejecting) it before the
    # user has a chance to run the Remove action.
    def island_finished_width(document)
      modules = Array(document && document['modules'])
      span = modules.inject(0.0) do |sum, item|
        width = item['width']
        width = item['width_mm'] if width.nil?
        sum + width.to_f
      end
      left = document['left_overhang'].to_f
      right = document['right_overhang'].to_f
      # Waterfall returns are part of the finished worktop envelope. Keep the
      # native menu's adaptive lamp counts in lockstep with
      # IslandBuilder.finished_width and the browser preview; omitting these
      # side bands gives the wrong count at a capacity threshold.
      waterfall = document['waterfall'].to_s
      thickness = document['worktop_thickness'].to_f
      thickness = 0.0 unless thickness.finite? && thickness > 0.0
      waterfall_left = %w[left both].include?(waterfall) ? thickness : 0.0
      waterfall_right = %w[right both].include?(waterfall) ? thickness : 0.0
      left + waterfall_left + span + right + waterfall_right
    end

    def island_action_options(action)
      source = action['source'].to_s
      case source
      when 'island_module_types'
        island_module_types
      when 'island_fronts'
        items = context_menu_contract['island_fronts']
        items.is_a?(Array) && !items.empty? ? items : [
          { 'value' => 'door', 'label' => 'Door' },
          { 'value' => 'drawers', 'label' => 'Drawers' }
        ]
      when 'drawer_counts'
        contract_counts('drawer_counts', [1, 2, 3, 4, 5, 6, 7, 8]).map do |count|
          { 'value' => count, 'label' => "#{count} #{count == 1 ? 'drawer' : 'drawers'}" }
        end
      when 'drawer_layouts'
        contract_counts('drawer_counts', [1, 2, 3, 4, 5]).select do |count|
          count.to_i.between?(1, 5)
        end.map do |count|
          {
            'value' => count,
            'label' => "#{count} #{count == 1 ? 'drawer' : 'drawers'}",
            'profiles' => drawer_profiles_for_count(count)
          }
        end
      when 'door_layouts'
        contract_items('door_layouts').reject { |item| item['value'].to_s == 'auto' }
      when 'hinge_sides'
        contract_items('hinge_sides')
      when 'sinks'
        [{ 'value' => '', 'label' => 'No sink' }] + contract_items('sinks').map do |item|
          { 'value' => item['model'].to_s, 'label' => item['label'].to_s }
        end
      when 'cooktops'
        [{ 'value' => '', 'label' => 'No cooktop' }] + contract_items('cooktops').map do |item|
          { 'value' => item['model'].to_s, 'label' => item['label'].to_s }
        end
      when 'ovens'
        contract_items('ovens').map do |item|
          { 'value' => item['model'].to_s, 'label' => item['label'].to_s }
        end
      when 'base_replacements'
        contract_items('base_replacements').map do |item|
          { 'value' => item['front'].to_s, 'label' => item['label'].to_s }
        end
      else
        []
      end
    end

    def drawer_profiles_for_count(count)
      contract_items('drawer_profiles').select do |profile|
        profile['count'].to_i == count.to_i
      end
    end

    def island_action_checked?(action, entry, value)
      source = action['source'].to_s
      case source
      when 'island_module_types', 'island_fronts'
        entry['front'].to_s == value.to_s
      when 'drawer_counts'
        entry['drawers'].to_i == value.to_i
      when 'drawer_layouts'
        entry['drawers'].to_i == value.to_i
      when 'door_layouts'
        entry['doors'].to_s == value.to_s
      when 'hinge_sides'
        entry['hinge'].to_s == value.to_s
      when 'sinks'
        entry['sink_model'].to_s == value.to_s
      when 'cooktops'
        entry['cooktop_model'].to_s == value.to_s
      when 'ovens'
        entry['appliance_model'].to_s == value.to_s ||
          (entry['appliance_model'].to_s.empty? && value.to_s == Builder::STANDARD_OVEN_APPLIANCE_MODEL)
      when 'base_replacements'
        entry['front'].to_s == value.to_s
      else
        false
      end
    end

    def island_action_option_enabled?(action, entry, option)
      value = option['value'].to_s
      case action['source'].to_s
      when 'island_module_types'
        island_type_available?(entry, value)
      when 'sinks'
        value.empty? || island_sink_available?(entry, value)
      when 'cooktops'
        value.empty? || begin
          product = contract_items('cooktops').find { |item| item['model'].to_s == value }
          product && island_cooktop_available?(entry, product)
        end
      when 'base_replacements'
        product = contract_product('base_replacements', value)
        island_replacement_available?(entry, product)
      else
        true
      end
    end

    def add_island_action_submenu(menu, action, context, document, entry)
      submenu = menu.add_submenu(menu_action_label(action))
      if action['source'].to_s == 'drawer_layouts'
        island_action_options(action).each do |option|
          layouts = submenu.add_submenu(option['label'].to_s)
          profiles = option['profiles'].is_a?(Array) ? option['profiles'] : []
          if profiles.empty?
            profiles = [{ 'id' => 'equal', 'label' => drawer_equal_profile_label(option['value']) }]
          end
          profiles.each do |profile|
            checked = entry['drawers'].to_i == option['value'].to_i &&
                      (entry['drawer_profile'] || 'equal').to_s == profile['id'].to_s
            add_checked_item(layouts, profile['label'].to_s, checked, true) do
              dispatch_island_menu_action(
                context, action, entry,
                { 'count' => option['value'], 'profile' => profile['id'] }
              )
            end
          end
        end
        return
      end
      island_action_options(action).each do |option|
        value = option['value']
        enabled = island_action_option_enabled?(action, entry, option)
        checked = island_action_checked?(action, entry, value)
        add_checked_item(submenu, option['label'].to_s, checked, enabled) do
          dispatch_island_menu_action(context, action, entry, value)
        end
      end
    end

    def dispatch_island_menu_action(context, action, entry, value = nil)
      command = action['command'].to_s
      case command
      when 'island.set_type', 'island.set_front'
        island_set_type(context, value)
      when 'island.set_drawers', 'island.set_doors', 'island.set_hinge'
        island_set_module_option(context, command.sub('island.set_', ''), value)
      when 'island.set_drawer_layout'
        island_set_drawer_layout(context, value)
      when 'island.set_sink'
        island_set_sink(context, value)
      when 'island.set_cooktop'
        island_set_cooktop(context, value)
      when 'island.set_oven'
        island_set_oven(context, value)
      when 'island.open_selected'
        island_set_open(context, 100)
      when 'island.close_selected'
        island_set_open(context, 0)
      when 'island.replace_product'
        island_replace_product(context, value)
      when 'island.edit_width', 'island.focus_module'
        open_editor(context, 'kitchen')
      when 'island.move_left'
        island_move_module(context, -1)
      when 'island.move_right'
        island_move_module(context, 1)
      when 'island.remove_module'
        island_remove_module(context)
      when 'island.toggle_lamps'
        document = island_document_for_context(context)
        island_set_lamps(
          context, !native_boolean_or(document['lamps'], 'Island pendant lamps', false)
        )
      when 'open_finish'
        open_editor(context, 'finish')
      when 'open_notes'
        open_editor(context, 'notes')
      when 'exit_native_editing'
        deactivate(context[:model] || Sketchup.active_model)
      end
    end

    def island_document_for_context(context)
      context[:document] || document_for_root(context[:root], :island) || {}
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:1633')
      context[:document] || {}
    end

    def island_fixed_width?(entry)
      island_module_types.any? do |type|
        type['value'].to_s == entry['front'].to_s && type['fixed_width'] == true
      end
    end

    def island_type_available?(entry, front)
      return false unless valid_entry_dimensions?(entry)
      return true if entry['front'].to_s == front.to_s
      front_thickness = island_front_thickness(entry)
      fixed_fronts = %w[oven_housing built_in_dishwasher_598
                         pullout_waste_sorting_600 under_sink_waste_sorting_600
                         under_counter_fridge]
      return false if fixed_fronts.include?(front.to_s) &&
                      (entry['width_mm'].to_f - 600.0).abs > 0.5

      cabinet_depth = entry['depth_mm'].to_f - front_thickness
      body_height = entry['height_mm'].to_f
      case front.to_s
      when 'oven_housing'
        return false if cabinet_depth + 0.5 < Builder::APPL_MIN_D.to_f
      when 'built_in_dishwasher_598'
        return false if cabinet_depth + 0.5 < Builder::BUILT_IN_DISHWASHER_OPENING_DEPTH
      when 'under_counter_fridge'
        return false if cabinet_depth + 0.5 < Builder::UNDER_COUNTER_FRIDGE_OPENING_DEPTH
      when 'pullout_waste_sorting_600', 'under_sink_waste_sorting_600'
        fit = Builder.waste_sorting_host_fit(
          front, entry['width_mm'], entry['depth_mm'], body_height,
          front_thickness, Builder::BACK_T, 0, Builder::PANEL_T
        )
        return false unless fit[:fits]
      end

      true
    end

    def island_replacement_available?(entry, product)
      return false unless valid_entry_dimensions?(entry) && product.is_a?(Hash)

      front = product['front'].to_s
      return true if entry['front'].to_s == front
      return false unless island_module_types.any? { |type| type['value'].to_s == front }

      requirements = product['requirements'].is_a?(Hash) ? product['requirements'] : {}
      width = entry['width_mm'].to_f
      tolerance = requirements.fetch('width_tolerance_mm', 0.5).to_f
      if requirements['required_width_mm'] &&
         (width - requirements['required_width_mm'].to_f).abs > tolerance
        return false
      end
      if requirements['min_width_mm'] && width + tolerance < requirements['min_width_mm'].to_f
        return false
      end
      island_type_available?(entry, front)
    end

    def island_replace_product(context, value)
      product = contract_product('base_replacements', value)
      raise 'That replacement is not available for this island module.' unless
        island_replacement_available?(context[:entry], product)

      front = product['front'].to_s
      if context[:entry]['front'].to_s == front
        # A native SketchUp context may be reopened after the original host
        # snapshot has gone away. The safe universal fallback is a normal door
        # module, matching the browser adapter's no-snapshot behavior.
        island_set_type(context, 'door')
      else
        island_set_type(context, front)
        reference = product['references'] && product['references']['appliance_model']
        island_set_oven(context, reference['id']) if front == 'oven_housing' && reference.is_a?(Hash)
      end
    end

    def island_sink_available?(entry, model)
      return false unless valid_entry_dimensions?(entry)
      return false if model.to_s.empty? &&
                      entry['front'].to_s == 'under_sink_waste_sorting_600'
      front_thickness = island_front_thickness(entry)
      minimum = model.to_s == Builder::QUARTZ_DOUBLE_SINK_MODEL ? 800.0 : 600.0
      entry['width_mm'].to_f + 0.5 >= minimum &&
        entry['depth_mm'].to_f - front_thickness + 0.5 >=
          Builder.base_sink_minimum_depth(model)
    end

    def island_cooktop_available?(entry, product)
      return false unless valid_entry_dimensions?(entry) && product.is_a?(Hash)
      front_thickness = island_front_thickness(entry)
      requirements = product['requirements'] || {}
      width = entry['width_mm'].to_f
      depth = entry['depth_mm'].to_f - front_thickness
      if requirements['required_width_mm'] &&
         (width - requirements['required_width_mm'].to_f).abs >
           requirements.fetch('width_tolerance_mm', 0.5).to_f
        return false
      end
      if requirements['min_width_mm'] && width + 0.5 < requirements['min_width_mm'].to_f
        return false
      end
      if requirements['min_depth_mm'] && depth + 0.5 < requirements['min_depth_mm'].to_f
        return false
      end
      true
    end

    def island_module_index(document, entry)
      Array(document && document['modules']).index do |item|
        item['id'].to_s == entry['id'].to_s
      end || -1
    end

    def island_option_value(context, key)
      settings = Builder.settings_of(context[:root]) || {}
      settings[key.to_s]
    end

    def update_island_options(context, overrides)
      if overrides.is_a?(Hash) &&
         (overrides.key?(:open) || overrides.key?('open')) &&
         !detailed_interiors?(context, context[:document], context[:entry])
        raise 'Choose Detailed interiors in Settings to open doors or drawers.'
      end
      settings = Builder.settings_of(context[:root]) || {}
      options = settings.dup
      overrides.each { |key, value| options[key.to_s] = value }
      select_root(context[:root], context[:model])
      Main.update_settings_selection(
        settings['ftype'].to_s, settings['fvalue'].to_s, JSON.generate(options)
      )
    rescue StandardError => e
      puts "[Kitchen Crafter] island option update failed: #{e.message}"
      UI.messagebox("Island option update failed: #{e.message}") if defined?(UI)
      false
    end

    def mutate_island(context, operation_name)
      current = document_for_root(context[:root], :island)
      recipe = JSON.parse(JSON.generate(current))
      entry = Array(recipe['modules']).detect do |item|
        item['id'].to_s == context[:module_id].to_s
      end if context[:module_id]
      yield(recipe, entry)
      settings = Builder.settings_of(context[:root]) || {}
      # The root stamp carries the construction profile used to build this
      # island. Validate a menu edit against that profile, rather than the
      # regular 19 mm defaults, so thin fronts and custom panel thicknesses
      # remain editable through the native menu.
      normalized = IslandBuilder.normalize(
        recipe, Builder.normalize_construction_opts(settings)
      )
      select_root(context[:root], context[:model])
      Main.update_island_selection(
        JSON.generate(normalized), settings['style'].to_s,
        settings['ftype'].to_s, settings['fvalue'].to_s,
        JSON.generate(settings)
      )
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] #{operation_name} failed: #{e.message}"
      UI.messagebox("#{operation_name} failed: #{e.message}") if defined?(UI)
      false
    end

    def island_set_type(context, front)
      mutate_island(context, 'Change Island Module Type') do |recipe, entry|
        raise 'That island module is no longer present.' unless entry

        front = island_module_front(front)
        hinge = %w[left right].include?(entry['hinge'].to_s) ?
          entry['hinge'].to_s : 'left'
        entry['front'] = front.to_s
        entry['drawers'] = front.to_s == 'drawers' ? 4 : 0
        if front.to_s == 'drawers'
          entry['drawer_profile'] = Builder::DRAWER_PROFILE_EQUAL
        else
          entry.delete('drawer_profile')
        end
        entry['shelves'] = front.to_s == 'door' ? 1 : 0
        entry['hinge'] = front.to_s == 'door' ? hinge : 'left'
        entry['doors'] = front.to_s == 'door' ? 'single' : 'auto'
        entry['sink_model'] = front.to_s == 'under_sink_waste_sorting_600' ?
          Builder::APRON_CERAMIC_SINK_MODEL : nil
        entry['cooktop_model'] = nil unless
          %w[door drawers oven_housing].include?(front.to_s)
        entry['appliance_model'] = front.to_s == 'oven_housing' ?
          Builder::STANDARD_OVEN_APPLIANCE_MODEL : nil
        if front.to_s == 'oven_housing'
          recipe['body_height'] = [
            recipe['body_height'].to_f,
            IslandBuilder::OVEN_MODULE_MIN_BODY_HEIGHT
          ].max
        elsif %w[built_in_dishwasher_598 under_counter_fridge].include?(front.to_s)
          recipe['body_height'] = [recipe['body_height'].to_f, 820.0].max
        end
      end
    end

    def island_set_module_option(context, key, value)
      allowed = {
        'drawers' => lambda { |item, raw| item['front'].to_s == 'drawers' ?
          island_drawer_count(raw) : item['drawers'] },
        'doors' => lambda { |_item, raw| island_enum_value(raw, %w[single double], 'Island door layout') },
        'hinge' => lambda { |_item, raw| island_enum_value(raw, %w[left right], 'Island hinge side') }
      }
      raise 'Unsupported island module setting.' unless allowed[key.to_s]

      mutate_island(context, "Change Island Module #{key}") do |_recipe, entry|
        raise 'That island module is no longer present.' unless entry

        entry[key.to_s] = allowed[key.to_s].call(entry, value)
        if key.to_s == 'drawers' && entry['front'].to_s == 'drawers'
          begin
            entry['drawer_profile'] = Builder.drawer_profile_for(
              entry, {}, entry['drawers']
            )
          rescue ArgumentError
            KitchenCrafter.report_rescue('native_context_menu.rb:1852')
            entry['drawer_profile'] = Builder::DRAWER_PROFILE_EQUAL
          end
        end
      end
    end

    def island_set_drawer_layout(context, value)
      payload = value.is_a?(Hash) ? value : {}
      raw_count = payload.key?('count') ? payload['count'] : payload[:count]
      count = island_drawer_count(raw_count)
      profile = Builder.normalized_drawer_profile(
        payload.key?('profile') ? payload['profile'] : payload[:profile]
      )
      Builder.drawer_profile_for(
        { front: 'drawers', drawers: count },
        { drawer_profile: profile }, count
      )
      mutate_island(context, 'Change Island Drawer Layout') do |_recipe, entry|
        raise 'That island module is no longer present.' unless entry
        raise 'Island drawer layouts apply only to drawer modules.' unless
          entry['front'].to_s == 'drawers'

        entry['drawers'] = count
        entry['drawer_profile'] = profile
      end
    end

    # Drawer-count menu values are normally integers from the shared contract,
    # but keeping this boundary strict prevents a direct/native caller from
    # truncating 2.5 to 2 or turning arbitrary text into the default one drawer
    # before IslandBuilder validates the recipe.
    def island_drawer_count(value)
      number = Float(value.nil? ? 1 : value)
      raise ArgumentError, 'Island drawer count must be finite.' unless number.finite?

      rounded = number.round
      raise ArgumentError, 'Island drawer count must be a whole number.' if
        (number - rounded).abs > 0.000001
      unless rounded.between?(1, 5)
        raise ArgumentError, 'Island drawer count must be between 1 and 5.'
      end

      rounded
    rescue TypeError, ArgumentError, RangeError => error
      raise error if error.is_a?(ArgumentError) &&
                     error.message.start_with?('Island drawer count')

      raise ArgumentError, 'Island drawer count must be a whole number between 1 and 5.'
    end

    # Native menu callbacks normally receive values from the shared contract,
    # but they are also reachable from a direct bridge/test caller. Do not
    # turn a malformed enum into a different cabinet setting before the recipe
    # parser gets a chance to reject it.
    def island_enum_value(value, allowed, label)
      candidate = value.to_s
      raise ArgumentError, "#{label} must be one of #{allowed.join(', ')}." unless
        allowed.include?(candidate)

      candidate
    end

    def cabinet_drawer_count(value)
      number = Float(value.nil? ? 1 : value)
      raise ArgumentError, 'Cabinet drawer count must be finite.' unless number.finite?

      rounded = number.round
      raise ArgumentError, 'Cabinet drawer count must be a whole number.' if
        (number - rounded).abs > 0.000001
      unless rounded.between?(1, 5)
        raise ArgumentError, 'Cabinet drawer count must be between 1 and 5.'
      end

      rounded
    rescue TypeError, ArgumentError, RangeError => error
      raise error if error.is_a?(ArgumentError) &&
                     error.message.start_with?('Cabinet drawer count')

      raise ArgumentError, 'Cabinet drawer count must be a whole number between 1 and 5.'
    end

    def cabinet_shelf_count(value)
      number = Float(value.nil? ? 0 : value)
      raise ArgumentError, 'Cabinet shelf count must be finite.' unless number.finite?

      rounded = number.round
      raise ArgumentError, 'Cabinet shelf count must be a whole number.' if
        (number - rounded).abs > 0.000001
      unless rounded.between?(0, 6)
        raise ArgumentError, 'Cabinet shelf count must be between 0 and 6.'
      end

      rounded
    rescue TypeError, ArgumentError, RangeError => error
      raise error if error.is_a?(ArgumentError) &&
                     error.message.start_with?('Cabinet shelf count')

      raise ArgumentError, 'Cabinet shelf count must be a whole number between 0 and 6.'
    end

    def island_module_front(value)
      candidate = value.to_s
      allowed = island_module_types.map { |item| item['value'].to_s }
      raise ArgumentError, 'Unsupported island module type.' unless allowed.include?(candidate)

      candidate
    end

    def native_open_state(value)
      number = Float(value)
      raise ArgumentError, 'Cabinet opening amount must be finite.' unless number.finite?

      number >= 100.0
    rescue TypeError, ArgumentError, RangeError => error
      raise error if error.is_a?(ArgumentError) &&
                     error.message.start_with?('Cabinet opening amount')

      raise ArgumentError, 'Cabinet opening amount must be numeric.'
    end

    def native_boolean(value, label)
      return value if value == true || value == false
      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      case value.to_s.strip.downcase
      when 'true', '1', 'yes' then true
      when 'false', '0', 'no' then false
      else raise ArgumentError, "#{label} must be true or false."
      end
    end

    # Lock state is persisted on managed entries and may predate the strict
    # boolean bridge.  A legacy "true"/"false" must still control editability;
    # an unrecognised value fails closed so a damaged stamp cannot be edited
    # accidentally from the native menu.
    def entry_locked?(entry)
      return false unless entry.is_a?(Hash)

      raw = entry['locked']
      return false if raw.nil?

      native_boolean(raw, 'Cabinet lock')
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:1998')
      true
    end

    # Menu state is read from older stamped/JSON records as well as current
    # booleans.  A malformed state should make the item appear disabled rather
    # than making menu construction fail, while direct mutators continue to use
    # native_boolean and reject invalid input.
    def native_boolean_or(value, label, fallback)
      return fallback if value.nil?

      native_boolean(value, label)
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:2010')
      fallback
    end

    def island_set_sink(context, model)
      mutate_island(context, 'Change Island Sink') do |_recipe, entry|
        raise 'That island module is no longer present.' unless entry
        entry['sink_model'] = model.to_s.empty? ? nil : model.to_s
      end
    end

    def island_set_cooktop(context, model)
      mutate_island(context, 'Change Island Cooktop') do |_recipe, entry|
        raise 'That island module is no longer present.' unless entry
        entry['cooktop_model'] = model.to_s.empty? ? nil : model.to_s
      end
    end

    def island_set_oven(context, model)
      mutate_island(context, 'Change Island Oven') do |_recipe, entry|
        raise 'That island module is no longer present.' unless entry
        entry['appliance_model'] = model.to_s
      end
    end

    def island_set_open(context, amount)
      raise 'Choose Detailed interiors in Settings to open doors or drawers.' unless
        detailed_interiors?(context, context[:document], context[:entry])
      open = native_open_state(amount)
      mutate_island(context, open ? 'Open Island Cabinet' : 'Close Island Cabinet') do |_recipe, entry|
        raise 'That island module has no operable front.' unless entry && openable?(entry)

        entry['open'] = open ? 100.0 : 0.0
      end
    end

    def island_set_lamps(context, enabled)
      enabled = native_boolean(enabled, 'Island pendant lamps')
      operation = enabled ? 'Add Island Pendant Lamps' : 'Remove Island Pendant Lamps'
      mutate_island(context, operation) do |recipe, _entry|
        recipe['lamps'] = enabled
      end
    end

    def island_move_module(context, delta)
      mutate_island(context, 'Move Island Module') do |recipe, entry|
        raise 'That island module is no longer present.' unless entry
        modules = Array(recipe['modules'])
        index = modules.index(entry)
        target = index + delta.to_i
        raise 'That module is already at the island edge.' if index.nil? || target < 0 || target >= modules.length

        moved = modules.delete_at(index)
        modules.insert(target, moved)
      end
    end

    def island_remove_module(context)
      mutate_island(context, 'Remove Island Module') do |recipe, entry|
        modules = Array(recipe['modules'])
        raise 'An island needs at least one cabinet module.' if modules.length <= 1
        raise 'That island module is no longer present.' unless entry

        modules.delete(entry)
      end
    end

    def island_add_module(context)
      mutate_island(context, 'Add Island Module') do |recipe, _entry|
        modules = Array(recipe['modules'])
        raise 'An island can contain up to 12 cabinet modules.' if modules.length >= 12

        used = modules.map { |item| item['id'].to_s }
        serial = 1
        serial += 1 while used.include?("M#{serial}")
        modules << {
          'id' => "M#{serial}", 'width' => 600, 'front' => 'door',
          'drawers' => 0, 'shelves' => 1, 'hinge' => 'left', 'doors' => 'single'
        }
      end
    end

    def island_reset(context)
      settings = Builder.settings_of(context[:root]) || {}
      select_root(context[:root], context[:model])
      Main.update_island_selection(
        JSON.generate(IslandBuilder.default_recipe), settings['style'].to_s,
        settings['ftype'].to_s, settings['fvalue'].to_s,
        JSON.generate(settings)
      )
    rescue StandardError => e
      puts "[Kitchen Crafter] reset island failed: #{e.message}"
      UI.messagebox("Reset island failed: #{e.message}") if defined?(UI)
      false
    end

    def add_quick_front_menu(menu, context, _document, entry)
      options = quick_front_options(entry, context[:root_type])
      shelves = interior_shelves?(entry, context[:root_type])
      door_settings = door_settings?(entry, context[:root_type])
      return if options.empty? && !shelves && !door_settings

      quick = options.empty? ? nil : menu.add_submenu(
        contract_label('cabinet_front', 'Cabinet front')
      )
      if options.include?('door')
        choice = contract_items('cabinet_fronts').detect do |item|
          item['front'].to_s == 'door'
        end
        add_checked_item(quick, choice ? choice['label'].to_s : 'Door',
                         entry['front'].to_s == 'door', true) do
          change_front(context, 'door', 0)
        end
      end
      if options.include?('glass_door')
        choice = contract_items('cabinet_fronts').detect do |item|
          item['front'].to_s == 'glass_door'
        end
        add_checked_item(quick, choice ? choice['label'].to_s : 'Glass door',
                         entry['front'].to_s == 'glass_door', true) do
          change_front(context, 'glass_door', 0)
        end
      end
      if options.include?('open_shelf')
        choice = contract_items('cabinet_fronts').detect do |item|
          item['front'].to_s == 'open_shelf'
        end
        add_checked_item(quick, choice ? choice['label'].to_s : 'Open shelf',
                         entry['front'].to_s == 'open_shelf', true) do
          change_front(context, 'open_shelf', 0)
        end
      end
      if options.include?('drawers')
        counts = contract_counts('drawer_counts', [1, 2, 3, 4, 5, 6, 7, 8])
        primary = contract_counts('primary_drawer_counts', [2, 3, 4])
        quick.add_separator
        primary.each do |count|
          add_drawer_layout_choice(quick, context, entry, count) if counts.include?(count)
        end
        more = quick.add_submenu(contract_label('more_drawer_counts', 'More drawer counts'))
        (counts - primary).each { |count| add_drawer_layout_choice(more, context, entry, count) }
      end
      interior = (shelves || door_settings) ? menu.add_submenu(
        contract_label('interior_storage', 'Interior storage')
      ) : nil
      if shelves
        shelf_menu = interior.add_submenu(
          contract_label('interior_shelves', 'Interior shelves')
        )
        contract_counts('shelf_counts', [0, 1, 2, 3, 4, 5, 6]).each do |count|
          label = "#{count} #{count == 1 ? 'shelf' : 'shelves'}"
          add_checked_item(shelf_menu, label, entry['shelves'].to_i == count, true) do
            set_shelves(context, count)
          end
        end
      end
      if door_settings
        hinges = interior.add_submenu(contract_label('hinge_side', 'Hinge side'))
        current_hinge = entry['hinge'].to_s
        current_hinge = 'left' unless %w[left right].include?(current_hinge)
        contract_items('hinge_sides').each do |choice|
          value = choice['value'].to_s
          next unless %w[left right].include?(value)

          add_checked_item(hinges, choice['label'].to_s,
                           current_hinge == value, true) do
            set_door_setting(context, 'hinge', value)
          end
        end

        unless entry['front'].to_s == 'under_counter_fridge'
          layouts = interior.add_submenu(contract_label('door_layout', 'Door layout'))
          current_layout = entry['doors'].to_s
          current_layout = 'auto' unless %w[auto single double].include?(current_layout)
          contract_items('door_layouts').each do |choice|
            value = choice['value'].to_s
            next unless %w[auto single double].include?(value)

            add_checked_item(layouts, choice['label'].to_s,
                             current_layout == value, true) do
              set_door_setting(context, 'doors', value)
            end
          end
        end
      end
    end

    def add_drawer_layout_choice(menu, context, entry, count)
      label = "#{count} #{count == 1 ? 'drawer' : 'drawers'}"
      current = entry['front'].to_s == 'drawers' && entry['drawers'].to_i == count
      profiles = contract_items('drawer_profiles').select { |item| item['count'].to_i == count }
      if profiles.empty?
        profiles = [{ 'id' => 'equal', 'label' => drawer_equal_profile_label(count) }]
      end
      layouts = menu.add_submenu(label)
      profiles.each do |profile|
        checked = current && (entry['drawer_profile'] || 'equal').to_s == profile['id'].to_s
        add_checked_item(layouts, profile['label'].to_s, checked, true) do
          change_front(context, 'drawers', count, profile['id'])
        end
      end
      layouts.add_separator
      add_menu_item(layouts, contract_label('custom_front_layout', 'Custom layout…'),
                    editable?(entry, context[:root_type])) { open_editor(context, 'custom') }
    end

    def drawer_equal_profile_label(count)
      case count.to_i
      when 1 then 'Full-height · 100%'
      when 2 then 'Equal halves · 50 / 50'
      when 3 then 'Equal thirds · 33⅓ / 33⅓ / 33⅓'
      when 4 then 'Equal quarters · 25 / 25 / 25 / 25'
      else "Equal stack · #{count.to_i} fronts"
      end
    end

    def add_open_menu(menu, context, document, entry)
      return unless detailed_interiors?(context, document, entry)

      opening = menu.add_submenu(contract_label('open_close', 'Open / close'))
      add_checked_item(opening, contract_label('open_cabinet', 'Open cabinet'),
                       entry['open'].to_f >= 99.5,
                       openable?(entry)) do
        set_open(context, 100)
      end
      add_checked_item(opening, contract_label('close_cabinet', 'Close cabinet'),
                       entry['open'].to_f <= 0.5,
                       openable?(entry)) do
        set_open(context, 0)
      end
      add_menu_item(opening, contract_label('open_all_cabinets', 'Open all cabinets'),
                    entries_of(document).any? { |item| openable?(item) }) do
        set_all_open(context, 100)
      end
      add_menu_item(opening, contract_label('close_all_cabinets', 'Close all cabinets'),
                    entries_of(document).any? { |item| openable?(item) }) do
        set_all_open(context, 0)
      end
    end

    def add_finishing_menu(menu, context, document, entry)
      return unless finishing_capable?(entry)

      parts = finishing_parts(document, entry)
      finishing = menu.add_submenu('Finishing Parts')
      [[:left, 'Left Side'], [:right, 'Right Side']].each do |side, label|
        side_menu = finishing.add_submenu(label)
        key = "#{side}_side"
        exposed = side_exposed?(document, entry, side)
        %w[none end cover].each do |mode|
          text = mode == 'none' ? 'None' : (mode == 'end' ? 'End Panel' : 'Cover Panel')
          add_checked_item(side_menu, text, parts[key] == mode, mode == 'none' || exposed) do
            set_finishing(context, key, mode)
          end
        end
      end
      add_menu_item(finishing, 'Edit Finishing Sizes…', editable?(entry, context[:root_type])) do
        open_editor(context, 'custom')
      end
    end

    def add_appliance_menu(menu, context, document, entry)
      base = entry['level'].to_s == 'base'
      wall = entry['level'].to_s == 'wall'
      oven = entry['kind'].to_s == 'oven' && entry['front'].to_s == 'oven_housing'
      return unless base || wall || oven

      if base || oven
        appliances = menu.add_submenu(
          contract_label('worktop_appliances', 'Worktop & appliances')
        )
      end
      if base
        # Managed kitchens always have a planned worktop over compatible Base
        # hosts. Show the common setting in its authoritative checked state;
        # the whole-kitchen continuous/seamed policy remains in Kitchen.
        if context[:root_type] == :standalone
          # A standalone cabinet owns its slab, so the user can add or remove
          # it. A sink preparation always needs the slab, so it stays on.
          has_worktop = entry['countertop'] == true || !entry['fixture_model'].to_s.empty? ||
                        entry['sink'] == true || entry['sink'].to_s == 'true' ||
                        !entry['cooktop_model'].to_s.strip.empty?
          # A fitted sink (Custom stamps sink: true, catalog sinks a fixture) or
          # hob needs its slab and cut-out, so the slab cannot be removed.
          sink_forced = !entry['fixture_model'].to_s.empty? ||
                        entry['sink'] == true || entry['sink'].to_s == 'true' ||
                        !entry['cooktop_model'].to_s.strip.empty?
          add_menu_item(menu, has_worktop ? 'Remove Worktop' : 'Add Worktop',
                        editable?(entry, context[:root_type]) && !sink_forced) do
            set_worktop(context, !has_worktop)
          end
        else
          add_checked_item(appliances, contract_label('worktop', 'Worktop'), true, false) {}
        end
        if finishing_capable?(entry)
          parts = finishing_parts(document, entry)
          add_checked_item(appliances,
                           contract_label('upstand', 'Backsplash / upstand'),
                           parts['upstand'], true) do
            set_finishing(context, 'upstand', !parts['upstand'])
          end
        end
      end
      if oven
        oven_menu = appliances.add_submenu(
          contract_label('oven_appliance', 'Oven appliance')
        )
        contract_items('ovens').each do |product|
          model = product['model'].to_s
          next if model.empty?

          active = product_active?(entry, product)
          add_checked_item(oven_menu, product['label'].to_s, active,
                           active || product_eligible?(
                             entry, product, document, context[:root_type]
                           )) do
            set_oven(context, model)
          end
        end
      end

      if base
        sinks = appliances.add_submenu(contract_label('sinks', 'Sinks'))
        contract_items('sinks').each do |product|
          model = product['model'].to_s
          next if model.empty?

          active = product_active?(entry, product)
          add_checked_item(sinks, product['label'].to_s,
                           active,
                           active ? product_toggle?(product) : product_eligible?(
                             entry, product, document, context[:root_type]
                           )) do
            set_sink(context, model)
          end
        end

        cooktops = appliances.add_submenu(contract_label('cooktops', 'Cooktops'))
        contract_items('cooktops').each do |product|
          model = product['model'].to_s
          next if model.empty?

          active = product_active?(entry, product)
          add_checked_item(cooktops, product['label'].to_s,
                           active,
                           active ? product_toggle?(product) : product_eligible?(
                             entry, product, document, context[:root_type]
                           )) do
            set_cooktop(context, model)
          end
        end

        replacements = appliances.add_submenu(
          contract_label('cabinet_replacements', 'Cabinet replacements')
        )
        contract_items('base_replacements').each do |product|
          front = product['front'].to_s
          next if front.empty?

          active = product_active?(entry, product)
          label = active ? product['label'].to_s :
            "Replace with #{product['label']}"
          add_checked_item(replacements, label, active,
                           active ? product_toggle?(product) :
                           can_use_base_replacement?(
                             entry, product, document, context[:root_type]
                           )) do
            set_base_replacement(context, product)
          end
        end
      end

      if wall
        hoods = menu.add_submenu(contract_label('wall_hoods', 'Wall hoods'))
        contract_items('wall_hoods').each do |product|
          if product['mode'].to_s == 'attachment'
            active = product_active?(entry, product)
            add_checked_item(hoods, product['label'].to_s, active,
                             active ? product_toggle?(product) : product_eligible?(
                               entry, product, document, context[:root_type]
                             )) do
              set_integrated_hood(context, product)
            end
          elsif product['mode'].to_s == 'fixed'
            active = product_active?(entry, product)
            label = active ? product['label'].to_s :
              "Replace with #{product['label']}"
            add_checked_item(hoods, label, active,
                             active ? product_toggle?(product) : product_eligible?(
                               entry, product, document, context[:root_type]
                             )) do
              set_exterior_hood(context, product)
            end
          end
        end
      end
    end

    def add_organize_menu(menu, context, _document, entry)
      organize = menu.add_submenu(contract_label('organize', 'Manage cabinet'))
      locked = entry_locked?(entry)
      add_checked_item(organize, 'Lock Cabinet', locked, true) do
        set_locked(context, !locked)
      end
      add_menu_item(organize, 'Rename Cabinet…', editable?(entry, context[:root_type])) do
        rename_entry(context)
      end
      if %i[standalone auto].include?(context[:root_type])
        width_menu = organize.add_submenu('Change Width')
        current_width = entry['width_mm'].to_f.round
        can_edit = editable?(entry, context[:root_type])
        WIDTH_PRESETS_MM.each do |width|
          add_checked_item(width_menu, "#{width} mm", current_width == width, can_edit) do
            set_width(context, width)
          end
        end
        width_menu.add_separator
        add_menu_item(width_menu, 'Custom Width…', can_edit) do
          prompt_width(context, current_width)
        end
      end
      add_menu_item(organize, 'Duplicate Cabinet in Custom…',
                    editable?(entry, context[:root_type])) do
        open_editor(context, 'duplicate')
      end
      replace_label = if refrigerator_replaceable?(entry, context[:root_type])
                        'Replace Refrigerator…'
                      elsif tall_cabinet_replaceable?(entry, context[:root_type])
                        'Replace Tall Cabinet…'
                      else
                        'Replace With…'
                      end
      add_menu_item(organize, replace_label, replacement_editable?(entry, context[:root_type])) do
        open_editor(context, 'replace')
      end
      add_menu_item(organize, 'Save as Catalog Preset…',
                    editable?(entry, context[:root_type])) do
        open_editor(context, 'preset')
      end
    end

    def add_kitchen_menu(menu, context, document)
      kitchen = menu.add_submenu('Kitchen')
      raw_enabled = document['build_settings'] &&
                    document['build_settings']['seamless_worktop']
      enabled = raw_enabled.nil? ? false : native_boolean(
        raw_enabled, 'Continuous worktop'
      )
      add_checked_item(
        kitchen,
        contract_label('continuous_worktop', 'Continuous worktop across seams'),
        enabled, true
      ) do
        toggle_seamless_worktop(context)
      end
      add_menu_item(kitchen, 'Open Complete Kitchen in Settings…', true) do
        open_editor(context, 'kitchen')
      end
    end

    def add_menu_item(menu, label, enabled = true, &block)
      item = menu.add_item(label) { block.call if enabled && block }
      set_validation(menu, item, enabled, false)
      item
    end

    def add_checked_item(menu, label, checked, enabled = true, &block)
      item = menu.add_item(label) { block.call if enabled && block }
      set_validation(menu, item, enabled, checked)
      item
    end

    def add_disabled_item(menu, label)
      item = menu.add_item(label) {}
      set_validation(menu, item, false, false)
      item
    end

    def set_validation(menu, item, enabled, checked)
      return unless menu.respond_to?(:set_validation_proc)

      menu.set_validation_proc(item) do
        if !enabled
          MF_GRAYED
        elsif checked
          MF_CHECKED
        else
          MF_UNCHECKED
        end
      end
    end

    # A root can only be selected - and therefore rebuilt - from the model
    # context. When the user has double-clicked into the root (or into one of
    # its nested modules) SketchUp holds that definition open for editing, and
    # `selection.add` on an entity outside the open context is ignored. Unwind
    # to the model context first so the selection, and the rebuild that follows
    # it, act on the real root instead of the open edit context.
    def select_root(root, model = nil)
      model ||= Sketchup.active_model
      return false unless model
      close_active_contexts(model)
      model.selection.clear
      model.selection.add(root)
      root
    rescue StandardError => e
      puts "[Kitchen Crafter] could not select generated kitchen: #{e.message}"
      root
    end

    def open_editor(context, target)
      if context[:root_type] == :standalone
        model = context[:model] || Sketchup.active_model
        select_root(context[:root], model)
        Main.show_dialog
        if defined?(UI) && UI.respond_to?(:start_timer)
          UI.start_timer(0.25, false) { Main.load_selection(target.to_s) }
        else
          Main.load_selection(target.to_s)
        end
        return true
      end

      Main.open_managed_module_editor(
        context[:root], context[:module_id], target.to_s
      )
    end

    def mutate_entry(context, operation_name)
      mutate_document(context, operation_name) do |document|
        entry = entry_for(document, context[:module_id])
        raise 'That cabinet is no longer in the generated kitchen.' unless entry

        yield(document, entry)
      end
    end

    def mutate_document(context, operation_name)
      root = context[:root]
      raise 'The generated kitchen is no longer available.' if
        root.respond_to?(:valid?) && !root.valid?

      # Erasing and repopulating a definition SketchUp currently has open for
      # editing makes the rebuilt contents land against the open context's
      # transform, so the whole kitchen appears to jump. Close the context
      # before anything reads or rebuilds the root.
      close_active_contexts(context[:model] || Sketchup.active_model)
      root_type = managed_root_type(root) || context[:root_type]
      current = document_for_root(root, root_type)
      raise 'The generated kitchen has no editable recipe.' unless current

      document = JSON.parse(JSON.generate(current))
      if root_type == :auto
        # Cabinets moved with the Move tool: their order becomes the layout,
        # so this edit applies to what the user sees, not the original lineup.
        document = JSON.parse(JSON.generate(
          Main.recipe_with_live_arrangement(root, document)
        ))
      end
      yield(document)
      if root_type == :standalone
        entry = entry_for(document, 'standalone')
        raise 'The standalone cabinet is no longer available.' unless entry

        return rebuild_standalone(root, entry, operation_name)
      end
      normalized = if root_type == :freeform
                     FreeformScene.parse(document)
                   else
                     LayoutRecipe.parse(document)
                   end
      rebuild_document(root, root_type, normalized, operation_name)
    rescue StandardError => e
      puts "[Kitchen Crafter] #{operation_name} failed: #{e.message}"
      UI.messagebox("#{operation_name} failed: #{e.message}")
      false
    end

    # Rebuild one ordinary placed cabinet in place from the same stamped spec
    # path used by Custom's Update selected action. The instance transform and
    # notes remain intact; only a shared definition is made unique first.
    def rebuild_standalone(instance, entry, operation_name)
      operation_open = false
      model = Sketchup.active_model
      raise 'Open a SketchUp model before editing a cabinet.' unless model
      existing = Builder.settings_of(instance) || {}
      settings = standalone_settings_from_entry(existing, entry)
      spec, style, opts = Main.spec_opts_from_stamp(settings)
      close_active_contexts(model)
      cleanup_scope = Main.capture_plugin_definition_cleanup_scope(model)
      model.start_operation(operation_name, true)
      operation_open = true
      if instance.respond_to?(:make_unique) &&
         instance.definition.respond_to?(:instances) &&
         instance.definition.instances.length > 1
        instance.make_unique
      end
      Main.rebuild_with_finishes(
        model, instance.definition, spec, style, settings, opts
      )
      sync_standalone_instance_attributes(instance, settings)
      Main.purge_plugin_orphans(model, cleanup_scope) if
        Main.respond_to?(:purge_plugin_orphans)
      model.commit_operation
      operation_open = false
      select_root(instance, model)
      model.active_view.invalidate if model.respond_to?(:active_view)
      true
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('native_context_menu.rb:1939')
      end
      puts "[Kitchen Crafter] #{operation_name} failed: #{e.message}"
      UI.messagebox("#{operation_name} failed: #{e.message}") if defined?(UI)
      false
    end

    def standalone_settings_from_entry(existing, entry)
      settings = JSON.parse(JSON.generate(existing || {}))
      settings['category'] = entry['category'] ||
                             (entry['level'].to_s == 'wall' ? 'Wall' :
                              entry['level'].to_s == 'tall' ? 'Tall' : 'Base')
      settings['width'] = entry['width_mm'].to_f
      settings['height'] = entry['height_mm'].to_f
      settings['depth'] = entry['depth_mm'].to_f
      settings['wall'] = entry['level'].to_s == 'wall'
      settings.delete('label') unless entry.key?('label')
      %w[label kind front drawers shelves hinge doors open locked countertop].each do |key|
        if entry.key?(key)
          settings[key] = JSON.parse(JSON.generate(entry[key]))
        elsif key == 'locked'
          # Unlocking removes the managed flag. Do not let the old standalone
          # stamp restore it during the in-place rebuild.
          settings.delete(key)
        end
      end
      %w[rows drawer_profile appliance_model fixture_model cooktop_model hood_model waste_model
         occupies_levels mirrors_base_module_id].each do |key|
        if entry.key?(key)
          settings[key] = JSON.parse(JSON.generate(entry[key]))
        else
          settings.delete(key)
        end
      end
      parts = entry['finishing_parts']
      if parts.is_a?(Hash)
        settings['left_side_panel'] = parts['left_side']
        settings['right_side_panel'] = parts['right_side']
        settings['finish_panel_thickness'] = parts['panel_thickness_mm'] if
          parts.key?('panel_thickness_mm')
        settings['upstand'] = parts['upstand'] == true
        settings['upstand_height'] = parts['upstand_height_mm'] if
          parts.key?('upstand_height_mm')
        settings['upstand_thickness'] = parts['upstand_thickness_mm'] if
          parts.key?('upstand_thickness_mm')
      else
        %w[left_side_panel right_side_panel upstand upstand_height
           upstand_thickness].each { |key| settings.delete(key) }
      end
      fixture = entry['fixture_model']
      if fixture.is_a?(Hash) && !fixture['id'].to_s.empty?
        settings['sink'] = true
        settings['sink_model'] = fixture['id'].to_s
      else
        settings['sink'] = entry['kind'].to_s == 'sink' ? true : false
      end
      settings
    end

    def sync_standalone_instance_attributes(instance, settings)
      return instance unless instance.respond_to?(:set_attribute)

      %w[label locked note_url note_text note_category swing_override].each do |key|
        if settings.key?(key)
          instance.set_attribute(Builder::ADICT, key, settings[key])
        elsif instance.respond_to?(:delete_attribute)
          instance.delete_attribute(Builder::ADICT, key)
        end
      end
      instance.name = settings['label'].to_s if settings.key?('label')
      instance
    end

    def rebuild_document(root, root_type, document, operation_name)
      operation_open = false
      model = Sketchup.active_model
      raise 'Open a SketchUp model before editing a kitchen.' unless model
      settings = Builder.settings_of(root) || {}
      raw_options = document['build_settings'] &&
                    document['build_settings']['builder_options'] || {}
      options = {}
      raw_options.each_pair { |key, value| options[key.to_sym] = value }
      ftype = options[:ftype] || settings['ftype'] || 'asis'
      fvalue = options[:fvalue] || settings['fvalue'] || ''

      close_active_contexts(model)
      cleanup_scope = Main.capture_plugin_definition_cleanup_scope(model)
      model.start_operation(operation_name, true)
      operation_open = true
      active_mat = Main.apply_texture_controls(
        Main.resolve_finish(model, ftype, fvalue), options
      )
      front_mat = if Main.finish_scope_affects_fronts?(
                       options[:finish_scope] || options[:mat_mode]
                     )
                    active_mat
                  else
                    Main.front_material_for(model, ftype, fvalue, options, settings)
                  end

      old_definition = LayoutBuilder.isolate_selected_root_definition(root, false)
      definition = if root_type == :freeform
                     FreeformBuilder.rebuild_in_place(
                       model, old_definition, document, { front: front_mat }, false
                     )
                   else
                     LayoutBuilder.rebuild_in_place(
                       model, old_definition, document, { front: front_mat }, false
                     )
                   end
      raise 'The managed kitchen could not be rebuilt.' unless definition

      Main.apply_configured_finish_slots(definition, model, options, active_mat)
      Main.stamp_extended_options(definition, options)
      Builder.tag_opencutlist_materials(definition)
      Main.purge_plugin_orphans(model, cleanup_scope)
      model.commit_operation
      operation_open = false

      replacement = definition.respond_to?(:instances) ? definition.instances.to_a.first : nil
      transfer_host_restores(root, replacement, model) if replacement
      select_root(replacement, model) if replacement
      Main.load_selection if replacement && Main.respond_to?(:load_selection)
      model.active_view.invalidate if model.respond_to?(:active_view)
      true
    rescue StandardError
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('native_context_menu.rb:2049')
      end
      raise
    end

    def transfer_host_restores(old_root, new_root, model = nil)
      return unless old_root && new_root && @host_restores

      old_id = entity_identity(old_root)
      moves = @host_restores.keys.select { |key| key[0] == old_id && key[2].equal?(model) }
      moves.each do |key|
        value = @host_restores.delete(key)
        @host_restores[[entity_identity(new_root), key[1], key[2]]] = value
      end
      true
    end

    def change_front(context, front, drawer_count, profile = nil)
      mutate_entry(context, 'Change Cabinet Front') do |_document, entry|
        apply_front!(entry, front, drawer_count, profile)
      end
    end

    def apply_front!(entry, front, drawer_count = 0, profile = nil)
      front = front.to_s
      unless %w[door drawers open_shelf glass_door].include?(front)
        raise ArgumentError, 'Unsupported cabinet front.'
      end

      case front
      when 'drawers'
        drawer_count = cabinet_drawer_count(drawer_count)
        profile = Builder.normalized_drawer_profile(profile || 'equal')
        Builder.drawer_profile_for(
          { front: 'drawers', drawers: drawer_count },
          { drawer_profile: profile }, drawer_count
        )
        entry['drawer_profile'] = profile
        entry['kind'] = 'storage'
        entry['front'] = 'drawers'
        entry['drawers'] = drawer_count
        entry['shelves'] = 0
      when 'open_shelf'
        # A wall open-shelf front is a doorless cabinet carcass. The separate
        # `kind: open_shelf` family is reserved for the standalone display
        # shelf accessory, which must remain a thin mounted slab.
        entry['kind'] = 'storage'
        entry['front'] = 'open_shelf'
        entry['drawers'] = 0
        entry['shelves'] = [entry['shelves'].to_i, 1].max
      when 'glass_door'
        entry['kind'] = 'storage'
        entry['front'] = 'glass_door'
        entry['drawers'] = 0
        entry['shelves'] = [entry['shelves'].to_i, 1].max
      else
        entry['kind'] = 'storage'
        entry['front'] = 'door'
        entry['drawers'] = 0
        entry['shelves'] = [entry['shelves'].to_i, 1].max
      end
      entry.delete('drawer_profile') unless front == 'drawers'
      %w[
        rows appliance_model fixture_model cooktop_model hood_model waste_model
        mirrors_base_module_id occupies_levels
      ].each { |key| entry.delete(key) }
      entry
    end

    def set_shelves(context, count)
      count = cabinet_shelf_count(count)
      mutate_entry(context, 'Change Interior Shelves') do |_document, entry|
        entry['drawers'] = 0
        entry['shelves'] = count
      end
    end

    def set_door_setting(context, key, value)
      allowed = key.to_s == 'hinge' ? %w[left right] : %w[auto single double]
      raise 'Unsupported cabinet door setting.' unless
        %w[hinge doors].include?(key.to_s) && allowed.include?(value.to_s)

      mutate_entry(context, 'Change Cabinet Door Layout') do |_document, entry|
        raise 'That cabinet does not support door settings.' unless
          door_settings?(entry, context[:root_type])

        entry[key.to_s] = value.to_s
      end
    end

    def set_open(context, amount)
      raise 'Choose Detailed interiors in Settings to open doors or drawers.' unless
        detailed_interiors?(context, context[:document], context[:entry])
      open = native_open_state(amount)
      mutate_entry(context, open ? 'Open Cabinet' : 'Close Cabinet') do |_document, entry|
        raise 'This cabinet has no operable front.' unless openable?(entry)

        entry['open'] = open ? 100.0 : 0.0
      end
    end

    def set_all_open(context, amount)
      raise 'Choose Detailed interiors in Settings to open doors or drawers.' unless
        detailed_interiors?(context, context[:document], context[:entry])
      open = native_open_state(amount)
      mutate_document(context, open ? 'Open All Cabinets' : 'Close All Cabinets') do |document|
        entries_of(document).each do |entry|
          entry['open'] = open ? 100.0 : 0.0 if openable?(entry)
        end
      end
    end

    def set_locked(context, locked)
      locked = native_boolean(locked, 'Cabinet lock')
      mutate_entry(context, locked ? 'Lock Cabinet' : 'Unlock Cabinet') do |_document, entry|
        if locked
          entry['locked'] = true
        else
          entry.delete('locked')
        end
      end
    end

    def rename_entry(context)
      entry = context[:entry]
      result = UI.inputbox(
        ['Cabinet name'], [entry && entry['label'].to_s], 'Rename Kitchen Cabinet'
      )
      return false unless result

      name = result[0].to_s.strip
      raise 'Cabinet names are limited to 80 characters.' if name.length > 80
      mutate_entry(context, 'Rename Cabinet') do |_document, target|
        target['label'] = name
      end
    rescue StandardError => e
      UI.messagebox("Rename Cabinet failed: #{e.message}")
      false
    end

    def toggle_seamless_worktop(context)
      mutate_document(context, 'Toggle Continuous Worktop') do |document|
        document['build_settings'] ||= {}
        raw = document['build_settings']['seamless_worktop']
        current = raw.nil? ? false : native_boolean(raw, 'Continuous worktop')
        document['build_settings']['seamless_worktop'] = !current
      end
    end

    WIDTH_PRESETS_MM = [300, 400, 450, 500, 600, 800, 900, 1000].freeze

    def prompt_width(context, current)
      answer = UI.inputbox(['Width (mm)'], [current.to_s], 'Change Cabinet Width')
      return false unless answer

      width = Float(answer[0].to_s.strip.tr(',', '.'))
      raise 'Width must be between 100 and 2400 mm.' unless width.finite? && width >= 100 && width <= 2400

      set_width(context, width)
    rescue ArgumentError, TypeError
      UI.messagebox('Enter the width as a number of millimetres.')
      false
    rescue StandardError => e
      UI.messagebox("Change Width failed: #{e.message}")
      false
    end

    def set_width(context, width_mm)
      if context[:root_type] == :auto
        # A generated kitchen's run is exactly filled by its modules, so one
        # width cannot change on its own. Hand the delta to the Configurator,
        # which re-fits the run (fillers, wall spans) and updates the kitchen.
        delta = width_mm.to_f - context[:entry]['width_mm'].to_f
        return true if delta.abs < 0.0005

        return Main.open_managed_module_editor(
          context[:root], context[:module_id], "resize:width:#{delta == delta.to_i ? delta.to_i : delta}"
        )
      end
      mutate_entry(context, 'Change Cabinet Width') do |_document, entry|
        entry['width_mm'] = width_mm.to_f
      end
    end

    def set_worktop(context, enabled)
      mutate_entry(context, enabled ? 'Add Worktop' : 'Remove Worktop') do |_document, entry|
        entry['countertop'] = enabled == true
      end
    end

    def set_finishing(context, key, value)
      key = key.to_s
      if %w[left_side right_side].include?(key) &&
         !%w[none end cover].include?(value.to_s)
        raise 'Unsupported finishing side-panel mode.'
      end
      mutate_entry(context, 'Update Finishing Parts') do |document, entry|
        parts = finishing_parts(document, entry)
        if %w[left_side right_side].include?(key)
          side = key == 'left_side' ? :left : :right
          if value.to_s != 'none' && !side_exposed?(document, entry, side)
            raise 'That side touches another cabinet. Add a panel only on an exposed side.'
          end
          parts[key] = value.to_s
        elsif key == 'upstand'
          raise 'An upstand is available on eligible base cabinets only.' unless
            finishing_capable?(entry) && entry['level'].to_s == 'base'
          parts['upstand'] = native_boolean(value, 'Upstand')
        end

        if parts['left_side'] == 'none' && parts['right_side'] == 'none' &&
           parts['upstand'] != true
          entry.delete('finishing_parts')
        else
          entry['finishing_parts'] = parts
        end
      end
    end

    def model_id(reference)
      return reference.to_s if reference.is_a?(String)
      return '' unless reference.is_a?(Hash)

      (reference['id'] || reference[:id]).to_s
    end

    def model_reference(id, source = nil)
      result = { 'id' => id.to_s, 'version' => 1 }
      result['source'] = source.to_s unless source.to_s.empty?
      result
    end

    def contract_product(collection, model_or_front)
      contract_items(collection).detect do |item|
        item['model'].to_s == model_or_front.to_s ||
          item['front'].to_s == model_or_front.to_s
      end
    end

    def product_active?(entry, product)
      return false unless entry && product

      model_spec = product['model_reference']
      if model_spec.is_a?(Hash) && !model_spec['field'].to_s.empty?
        return model_id(entry[model_spec['field'].to_s]) == product['model'].to_s
      end
      activation = product['activate']
      activation.is_a?(Hash) && !activation['front'].to_s.empty? &&
        entry['front'].to_s == activation['front'].to_s
    end

    def product_toggle?(product)
      product && product['toggle'] == true
    end

    def product_eligible?(entry, product, document = nil, root_type = nil)
      return false unless entry && product
      # Match dmStandaloneActionEligible exactly: the contract owns product host
      # capability, while `locked` is the one common state-level veto. Structural,
      # fixed and Auto/Tall restrictions belong in each action's requirements;
      # adding another contract product must not require another Ruby exception.
      return false if entry_locked?(entry)

      requirements = product['requirements']
      requirements = {} unless requirements.is_a?(Hash)
      level = entry['level'].to_s
      kind = entry['kind'].to_s
      front = entry['front'].to_s
      levels = Array(requirements['levels']).map(&:to_s)
      kinds = Array(requirements['kinds']).map(&:to_s)
      excluded_kinds = Array(requirements['excluded_kinds']).map(&:to_s)
      fronts = Array(requirements['fronts']).map(&:to_s)
      excluded_fronts = Array(requirements['excluded_fronts']).map(&:to_s)
      return false if !levels.empty? && !levels.include?(level)
      return false if !kinds.empty? && !kinds.include?(kind)
      return false if excluded_kinds.include?(kind)
      return false if !fronts.empty? && !fronts.include?(front)
      return false if excluded_fronts.include?(front)

      width = finite_positive_dimension(entry['width_mm'])
      height = finite_positive_dimension(entry['height_mm'])
      depth = finite_positive_dimension(entry['depth_mm'])
      return false if width.nil? || height.nil? || depth.nil?

      tolerance = if requirements.key?('width_tolerance_mm')
                    finite_nonnegative_number(requirements['width_tolerance_mm'])
                  else
                    0.5
                  end
      return false if tolerance.nil?

      required_width = optional_nonnegative_requirement(
        requirements, 'required_width_mm'
      )
      minimum_width = optional_nonnegative_requirement(
        requirements, 'min_width_mm'
      )
      minimum_height = optional_nonnegative_requirement(
        requirements, 'min_height_mm'
      )
      minimum_depth = optional_nonnegative_requirement(
        requirements, 'min_depth_mm'
      )
      return false if requirements.key?('required_width_mm') && required_width.nil?
      return false if requirements.key?('min_width_mm') && minimum_width.nil?
      return false if requirements.key?('min_height_mm') && minimum_height.nil?
      return false if requirements.key?('min_depth_mm') && minimum_depth.nil?
      return false if required_width &&
                      (width - required_width).abs > tolerance
      return false if minimum_width && width + tolerance < minimum_width
      return false if minimum_height && height < minimum_height
      return false if minimum_depth && depth < minimum_depth

      minimum_internal = requirements['min_internal_width_mm']
      if minimum_internal
        minimum_internal = finite_nonnegative_number(minimum_internal)
        return false if minimum_internal.nil?
        dims = resolved_dimensions(document)
        panel = (dims['panel_thickness_mm'] ||
                 dims['carcass_thickness_mm'] || 18.0).to_f
        return false if width - (panel * 2.0) < minimum_internal
      end
      true
    end

    def valid_entry_dimensions?(entry)
      return false unless entry.is_a?(Hash)

      %w[width_mm height_mm depth_mm].all? do |key|
        !finite_positive_dimension(entry[key]).nil?
      end
    end

    def finite_positive_dimension(value)
      number = Float(value)
      number.finite? && number > 0.0 ? number : nil
    rescue TypeError, ArgumentError, RangeError
      KitchenCrafter.report_rescue('native_context_menu.rb:3090')
      nil
    end

    def finite_nonnegative_number(value)
      number = Float(value)
      number.finite? && number >= 0.0 ? number : nil
    rescue TypeError, ArgumentError, RangeError
      KitchenCrafter.report_rescue('native_context_menu.rb:3097')
      nil
    end

    def optional_nonnegative_requirement(requirements, key)
      return nil unless requirements.key?(key)

      finite_nonnegative_number(requirements[key])
    end

    def clear_contract_field(entry, key, root_type = nil)
      case key.to_s
      when 'sink'
        entry['kind'] = 'storage' if entry['kind'].to_s == 'sink'
        entry.delete('fixture_model')
        entry.delete('waste_model')
      when 'upstand'
        parts = entry['finishing_parts']
        if parts.is_a?(Hash)
          # The browser configurator writes the explicit false value while side
          # finishing remains, and drops the whole empty record otherwise.
          parts['upstand'] = false
          left = parts['left_side'].to_s
          right = parts['right_side'].to_s
          entry.delete('finishing_parts') if
            (left.empty? || left == 'none') &&
            (right.empty? || right == 'none')
        end
      when 'countertop', 'category'
        # Managed roots own the worktop and browser-only catalog category;
        # standalone cabinets carry both values on their own definition.
        entry.delete(key.to_s) if root_type == :standalone
      else
        entry.delete(key.to_s)
      end
      entry
    end

    def apply_contract_value(entry, key, value, root_type = nil)
      case key.to_s
      when 'countertop', 'category'
        entry[key.to_s] = JSON.parse(JSON.generate(value)) if
          root_type == :standalone
      when 'upstand'
        entry['finishing_parts'] ||= {}
        entry['finishing_parts']['upstand'] = value == true
      else
        entry[key.to_s] = JSON.parse(JSON.generate(value))
      end
      entry
    end

    def contract_reference(value)
      id = value.is_a?(Hash) ? value['id'] : value
      return nil if id.to_s.empty?

      source = value.is_a?(Hash) ? value['source'] : nil
      model_reference(id, source)
    end

    # This is the native implementation of the same declarative mutation the
    # browser adapters consume. It deliberately contains no product/model case
    # statement: changing the shared action payload changes every menu surface.
    def apply_contract_product(entry, product, active = true, root_type = nil)
      payload = active ? product['activate'] : product['deactivate']
      clears = active ? product['clears'] : product['deactivate_clears']
      Array(clears).each { |key| clear_contract_field(entry, key, root_type) }
      if payload.is_a?(Hash)
        payload.each_pair do |key, value|
          apply_contract_value(entry, key, value, root_type)
        end
      end
      if active
        # dmStandaloneActionMutation merges forces over activate. Preserve that
        # precedence here so a changed contract has identical browser/native
        # behavior even when both payloads mention the same field.
        forces = product['forces']
        if forces.is_a?(Hash)
          forces.each_pair do |key, value|
            apply_contract_value(entry, key, value, root_type)
          end
        end
      end
      if active
        references = product['references']
        if references.is_a?(Hash)
          references.each_pair do |key, value|
            reference = contract_reference(value)
            reference ? entry[key.to_s] = reference : entry.delete(key.to_s)
          end
        end
        model_spec = product['model_reference']
        if model_spec.is_a?(Hash) && !model_spec['field'].to_s.empty?
          reference = contract_reference(
            'id' => product['model'], 'source' => model_spec['source']
          )
          reference ? entry[model_spec['field'].to_s] = reference :
            entry.delete(model_spec['field'].to_s)
        end
      end
      entry
    end

    # Kept as the public compatibility name used by focused tests and older
    # integrations; it now executes the complete shared product mutation.
    def apply_contract_effects(entry, product)
      apply_contract_product(entry, product, true)
    end

    def set_oven(context, model)
      product = contract_product('ovens', model)
      mutate_entry(context, 'Change Oven Appliance') do |document, entry|
        raise 'That oven is not registered in the shared cabinet-menu contract.' unless product
        raise 'That oven appliance does not fit this housing.' unless
          product_eligible?(entry, product, document, context[:root_type])

        apply_contract_product(entry, product, true, context[:root_type])
      end
    end

    def can_select_oven?(entry, model, root_type = nil)
      product = contract_product('ovens', model)
      product ? product_eligible?(entry, product, nil, root_type) : false
    end

    def can_add_cooktop?(entry, model, root_type = nil)
      product = contract_product('cooktops', model)
      product ? product_eligible?(entry, product, nil, root_type) : false
    end

    def set_cooktop(context, model)
      product = model ? contract_product('cooktops', model) : nil
      mutate_entry(context, model ? 'Add Stove or Cooktop' : 'Remove Stove or Cooktop') do |document, entry|
        product ||= contract_product('cooktops', model_id(entry['cooktop_model']))
        raise 'That cooktop is not registered in the shared cabinet-menu contract.' unless product

        active = product_active?(entry, product)
        enabling = !(active && product_toggle?(product))
        if enabling
          raise 'That cabinet cannot host the selected cooktop.' unless
            product_eligible?(entry, product, document, context[:root_type])
        end
        apply_contract_product(entry, product, enabling, context[:root_type])
      end
    end

    def can_add_sink?(entry, model_or_minimum, root_type = nil)
      product = contract_product('sinks', model_or_minimum)
      if product.nil?
        product = contract_items('sinks').detect do |item|
          requirements = item['requirements'] || {}
          (requirements['min_width_mm'].to_f - model_or_minimum.to_f).abs <= 0.5
        end
      end
      product ? product_eligible?(entry, product, nil, root_type) : false
    end

    def set_sink(context, model)
      product = model ? contract_product('sinks', model) : nil
      mutate_entry(context, model ? 'Add Sink' : 'Remove Sink') do |document, entry|
        product ||= contract_product('sinks', model_id(entry['fixture_model']))
        raise 'That sink is not registered in the shared cabinet-menu contract.' unless product

        active = product_active?(entry, product)
        enabling = !(active && product_toggle?(product))
        if enabling
          raise 'That cabinet is not large enough for the selected sink.' unless
            product_eligible?(entry, product, document, context[:root_type])
        end
        apply_contract_product(entry, product, enabling, context[:root_type])
      end
    end

    def can_use_special?(entry, type, document, root_type = nil)
      front = case type.to_s
              when 'dishwasher' then 'built_in_dishwasher_598'
              when 'waste' then 'pullout_waste_sorting_600'
              when 'under_sink_waste' then 'under_sink_waste_sorting_600'
              else type.to_s
              end
      product = contract_product('base_replacements', front)
      product ? product_eligible?(entry, product, document, root_type) : false
    end

    def base_replacement_active?(entry, product)
      entry && product && entry['front'].to_s == product['front'].to_s
    end

    def can_use_base_replacement?(entry, product, document, root_type = nil)
      return false unless entry && product
      return true if base_replacement_active?(entry, product)
      another_active = contract_items('base_replacements').any? do |candidate|
        candidate['id'].to_s != product['id'].to_s &&
          product_active?(entry, candidate)
      end
      return false if another_active

      product_eligible?(entry, product, document, root_type)
    end

    def host_restore_key(context)
      root = context && context[:root]
      module_id = context && (context[:module_id] ||
        (context[:entry] && context[:entry]['id']))
      return nil unless root && module_id

      [entity_identity(root), module_id.to_s, context[:model]]
    end

    def entity_identity(entity)
      if entity.respond_to?(:persistent_id)
        persistent_id = entity.persistent_id
        return [:persistent_id, persistent_id.to_i] if persistent_id && persistent_id.to_i > 0
      end
      if entity.respond_to?(:entityID)
        entity_id = entity.entityID
        return [:entity_id, entity_id.to_i] if entity_id && entity_id.to_i > 0
      end
      [:entity, entity]
    rescue StandardError
      KitchenCrafter.report_rescue('native_context_menu.rb:3316')
      [:entity, entity]
    end

    def clear_host_restores_for_model(model)
      return unless @host_restores

      @host_restores.delete_if { |key, _value| key[2].equal?(model) }
    rescue StandardError => e
      KitchenCrafter.log_error('native_context_menu.clear_host_restores_for_model', e)
    end

    def clear_host_restores
      @host_restores.clear if @host_restores
    rescue StandardError => e
      KitchenCrafter.log_error('native_context_menu.clear_host_restores', e)
    end

    def capture_host_restore(context)
      key = host_restore_key(context)
      entry = context && context[:entry]
      return nil unless key && entry

      @host_restores ||= {}
      @host_restores[key] ||= JSON.parse(JSON.generate(entry))
      key
    end

    def host_restore_for(context)
      key = host_restore_key(context)
      @host_restores ||= {}
      key ? @host_restores[key] : nil
    end

    def delete_host_restore(context)
      key = host_restore_key(context)
      @host_restores.delete(key) if key && @host_restores
    end

    def replace_entry_from_snapshot(entry, snapshot)
      entry.keys.each { |key| entry.delete(key) }
      snapshot.each_pair do |key, value|
        entry[key] = JSON.parse(JSON.generate(value))
      end
      entry
    end

    def set_base_replacement(context, product)
      label = product && product['label'].to_s
      current_active = product_active?(context[:entry], product)
      restores_host = product && product['restore'].to_s == 'host_snapshot'
      captured_key = nil
      if !current_active && restores_host
        captured_key = capture_host_restore(context)
      end
      snapshot = current_active && restores_host ? host_restore_for(context) : nil
      changed = mutate_entry(context, "Change #{label.empty? ? 'Base Cabinet' : label}") do |document, entry|
        if product_active?(entry, product)
          if product_toggle?(product)
            if restores_host
              snapshot ? replace_entry_from_snapshot(entry, snapshot) :
                apply_regular_base(entry, document)
            else
              apply_contract_product(entry, product, false)
            end
          end
          next
        end
        raise 'That replacement does not fit this base cabinet.' unless
          can_use_base_replacement?(entry, product, document, context[:root_type])

        apply_base_replacement(entry, product, context[:root_type])
      end
      delete_host_restore(context) if changed && current_active && restores_host
      @host_restores.delete(captured_key) if !changed && captured_key && @host_restores
      changed
    end

    def apply_base_replacement(entry, product, root_type = nil)
      raise 'That base replacement is not registered.' unless product

      apply_contract_product(entry, product, true, root_type)
    end

    def resolved_dimensions(document)
      settings = document && document['build_settings']
      dimensions = settings && settings['resolved_dimensions']
      dimensions.is_a?(Hash) ? dimensions : {}
    end

    def apply_regular_base(entry, document = nil)
      dimensions = resolved_dimensions(document)
      clear_product_fields(entry)
      entry['kind'] = 'storage'
      entry['level'] = 'base'
      entry['front'] = 'door'
      entry['width_mm'] = 600.0
      entry['height_mm'] = (dimensions['base_height_mm'] || 880.0).to_f
      entry['depth_mm'] = (dimensions['cabinet_depth_mm'] || 619.0).to_f
      entry['drawers'] = 0
      entry['shelves'] = 1
      entry['hinge'] = 'left'
      entry['doors'] = 'auto'
      entry.delete('finishing_parts')
      entry.delete('open')
      entry
    end

    def apply_regular_wall(entry, document = nil)
      dimensions = resolved_dimensions(document)
      clear_product_fields(entry)
      entry['kind'] = 'storage'
      entry['level'] = 'wall'
      entry['front'] = 'door'
      entry['width_mm'] = 600.0
      entry['height_mm'] = (dimensions['wall_cabinet_height_mm'] || 800.0).to_f
      entry['depth_mm'] = (dimensions['wall_cabinet_depth_mm'] || 389.0).to_f
      entry['drawers'] = 0
      entry['shelves'] = 2
      entry['hinge'] = 'left'
      entry['doors'] = 'auto'
      entry.delete('finishing_parts')
      entry.delete('open')
      entry
    end

    def restore_regular_wall(context)
      mutate_entry(context, 'Return to Regular Wall Cabinet') do |document, entry|
        raise 'Only the fixed exterior hood can return to a wall cabinet.' unless
          entry['front'].to_s == 'wall_mounted_hood_598'

        apply_regular_wall(entry, document)
      end
    end

    def clear_product_fields(entry)
      %w[
        rows occupies_levels mirrors_base_module_id appliance_model fixture_model
        cooktop_model hood_model waste_model hinge doors
      ].each { |key| entry.delete(key) }
      entry
    end

    def can_add_integrated_hood?(entry, root_type = nil)
      product = contract_items('wall_hoods').detect do |item|
        item['mode'].to_s == 'attachment'
      end
      product ? product_eligible?(entry, product, nil, root_type) : false
    end

    def set_integrated_hood(context, product_or_enabled = nil)
      product = if product_or_enabled.is_a?(Hash)
                  product_or_enabled
                else
                  contract_items('wall_hoods').detect do |item|
                    item['mode'].to_s == 'attachment'
                  end
                end
      mutate_entry(context, 'Change Integrated Hood') do |document, entry|
        raise 'The integrated hood is not registered.' unless product

        active = product_active?(entry, product)
        enabled = product_or_enabled == false ? false :
          !(active && product_toggle?(product))
        if enabled
          raise 'That wall cabinet cannot host the integrated hood.' unless
            product_eligible?(entry, product, document, context[:root_type])
        end
        apply_contract_product(entry, product, enabled, context[:root_type])
      end
    end

    def can_replace_with_exterior_hood?(entry, root_type = nil)
      product = contract_items('wall_hoods').detect do |item|
        item['mode'].to_s == 'fixed'
      end
      product ? product_eligible?(entry, product, nil, root_type) : false
    end

    def set_exterior_hood(context, product = nil)
      product ||= contract_items('wall_hoods').detect do |item|
        item['mode'].to_s == 'fixed'
      end
      current_active = product_active?(context[:entry], product)
      restores_host = product && product['restore'].to_s == 'host_snapshot'
      captured_key = nil
      if !current_active && restores_host
        captured_key = capture_host_restore(context)
      end
      snapshot = current_active && restores_host ? host_restore_for(context) : nil
      changed = mutate_entry(context, 'Replace Cabinet with Exterior Hood') do |document, entry|
        if product_active?(entry, product)
          if product_toggle?(product)
            if restores_host
              snapshot ? replace_entry_from_snapshot(entry, snapshot) :
                apply_regular_wall(entry, document)
            else
              apply_contract_product(entry, product, false)
            end
          end
          next
        end
        raise 'That wall cabinet cannot be replaced with the exterior hood.' unless
          product_eligible?(entry, product, document, context[:root_type])

        apply_contract_product(entry, product, true, context[:root_type])
      end
      delete_host_restore(context) if changed && current_active && restores_host
      @host_restores.delete(captured_key) if !changed && captured_key && @host_restores
      changed
    end

    def can_replace_with_freestanding_washing_machine?(entry, root_type = nil)
      product = contract_product(
        'base_replacements', 'freestanding_washing_machine_600'
      )
      product && !product_active?(entry, product) ?
        product_eligible?(entry, product, nil, root_type) : false
    end

    def can_replace_with_freestanding_cooker?(entry, root_type = nil)
      product = contract_product('base_replacements', 'freestanding_cooker_600')
      product && !product_active?(entry, product) ?
        product_eligible?(entry, product, nil, root_type) : false
    end

    def apply_freestanding_washing_machine(entry, product = nil)
      product ||= contract_product(
        'base_replacements', 'freestanding_washing_machine_600'
      )
      apply_contract_product(entry, product, true)
    end

    def apply_freestanding_cooker(entry, product = nil)
      product ||= contract_product('base_replacements', 'freestanding_cooker_600')
      apply_contract_product(entry, product, true)
    end

    # A run's direction and room-facing normal are a right-handed pair, so a
    # viewer facing the fronts reads every level start-to-end as left-to-right:
    # "right" is the next id in module_ids_start_to_end. Only ordinary cabinets
    # and open gaps trade places. Tall reservations, corners and locked
    # cabinets stay put, and a wall cabinet never jumps across a window or tall
    # gap into another wall span. Returns [placement, nil] or [nil, reason].
    def run_neighbour(document, module_id, delta)
      side = delta.to_i < 0 ? 'left' : 'right'
      unless document.is_a?(Hash) && document['runs'].is_a?(Array)
        return [nil, 'Only cabinets in a generated kitchen run can be switched.']
      end

      modules = {}
      Array(document['modules']).each do |item|
        modules[item['id'].to_s] = item if item.is_a?(Hash)
      end
      entry = modules[module_id.to_s]
      return [nil, 'That cabinet is no longer in the generated kitchen.'] unless entry
      return [nil, "#{entry_label(entry)} is fixed in place."] unless editable?(entry, :auto)

      document['runs'].each do |run|
        levels = run.is_a?(Hash) && run['levels'].is_a?(Hash) ? run['levels'] : {}
        levels.each_pair do |level_name, level|
          next unless level.is_a?(Hash)

          ids = Array(level['module_ids_start_to_end']).map(&:to_s)
          index = ids.index(module_id.to_s)
          next unless index

          target = index + (delta.to_i < 0 ? -1 : 1)
          if target < 0 || target >= ids.length
            return [nil, "#{entry_label(entry)} is already at the #{side} end of its run."]
          end
          neighbour = modules[ids[target]]
          unless neighbour && editable?(neighbour, :auto)
            return [nil, "The cabinet to the #{side} is fixed in place."]
          end
          unless same_level_span?(level, level_name, ids, modules, index, target)
            return [nil, "The space to the #{side} is in a separate wall section."]
          end

          return [{ run: run, level: level, index: index, target: target }, nil]
        end
      end
      [nil, 'That cabinet is not placed in a kitchen run.']
    end

    # Wall levels are packed into spans between windows and tall units, the
    # same way LayoutBuilder places them; both cabinets must share one span.
    def same_level_span?(level, level_name, ids, modules, index, target)
      spans = level['spans_mm']
      return true unless level_name.to_s == 'wall' && spans.is_a?(Array)

      spans = spans.map { |span| [Float(span[0]), Float(span[1])] }
      groups = LayoutBuilder.split_ids_into_spans(ids, modules, spans)
      return false unless groups

      offset = 0
      groups.each do |group|
        range = offset...(offset + group.length)
        return range.include?(target) if range.include?(index)

        offset += group.length
      end
      false
    end

    # Switch the cabinet with its neighbour. The user's explicit switch wins
    # over the generator's sink/cooking separation preference: when the new
    # order puts a sink and a cooking module together, the run records a
    # waiver so the switch goes through and the validator reports a strong
    # warning. Every other layout rule still refuses the switch in plain words.
    def move_entry(context, delta)
      name = delta.to_i < 0 ? 'Switch With Left Cabinet' : 'Switch With Right Cabinet'
      mutate_document(context, name) do |document|
        placement, reason = run_neighbour(document, context[:module_id], delta)
        raise reason unless placement

        level = placement[:level]
        ids = Array(level['module_ids_start_to_end']).dup
        index = placement[:index]
        target = placement[:target]
        ids[index], ids[target] = ids[target], ids[index]
        level['module_ids_start_to_end'] = ids
        waive_sink_cooking_separator_after_switch(document, placement[:run])
        # Swapping unequal cabinets moves the base seams the wall band mirrors.
        LayoutPlanner.restate_wall_alignment!(document)
        begin
          LayoutRecipe.parse(JSON.parse(JSON.generate(document)))
        rescue ArgumentError => e
          raise e.message.sub(/\A[A-Z_]+:\s*/, '')
        end
      end
    end

    # The switch acts on the order the cabinets stand in now, so the menu
    # must judge availability from that order, not the stored one.
    def live_arrangement_document(context, document)
      root = context[:root]
      return document unless context[:root_type] == :auto && root

      JSON.parse(JSON.generate(Main.recipe_with_live_arrangement(root, document)))
    rescue StandardError => e
      puts "[Kitchen Crafter] switch availability uses the stored order: #{e.message}"
      document
    end

    def waive_sink_cooking_separator_after_switch(document, run)
      return unless run.is_a?(Hash)

      key = LayoutContract::SINK_COOKING_SEPARATOR_WAIVER_KEY
      run.delete(key)
      violations = LayoutContract.same_run_sink_cooking_separator_violations(
        [run], Array(document['modules'])
      )
      return if violations.empty?

      run[key] = true
      violation = violations.first
      KitchenCrafter.log_debug("[Kitchen Crafter] Switch kept at your request: run #{violation['run_id']} " \
           "now places sink #{violation['sink_module_id']} beside cooking " \
           "#{violation['cooking_module_id']} with no storage cabinet between them.")
    end

    def remove_entry(context)
      answer = UI.messagebox(
        "Remove #{entry_label(context[:entry])} and leave its space open?",
        MB_YESNO
      )
      return false unless answer == IDYES

      mutate_document(context, 'Remove Cabinet — Leave Gap') do |document|
        entry = entry_for(document, context[:module_id])
        raise 'That cabinet is no longer available.' unless entry
        raise 'That cabinet is locked or structural.' unless
          editable?(entry, context[:root_type])

        if document['schema_id'].to_s == FreeformScene::SCHEMA_ID
          placements = Array(document['placements'])
          manufactured = placements.reject do |item|
            item['front'].to_s == 'open'
          end
          raise 'A generated free-design kitchen must keep at least one cabinet.' if
            manufactured.length <= 1
          document['placements'] = placements.reject do |item|
            item['id'].to_s == context[:module_id].to_s
          end
        else
          wall = entry['level'].to_s == 'wall'
          clear_product_fields(entry)
          entry.delete('finishing_parts')
          entry.delete('open')
          entry['kind'] = 'filler'
          # This command removes the cabinet and reserves its width; it is not
          # the separate planner operation that inserts a real filler strip.
          # `open` is the layout contract's no-geometry sentinel at both levels.
          entry['front'] = 'open'
          entry['drawers'] = 0
          entry['shelves'] = 0
          entry['level'] = 'wall' if wall
        end
      end
    end
  end
end

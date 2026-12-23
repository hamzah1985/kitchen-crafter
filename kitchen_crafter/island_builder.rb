# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

require 'sketchup'
require 'json'

module KitchenCrafter
  # Builds a kitchen island as one authoritative component containing ordinary
  # parametric Base-cabinet modules, one continuous plinth assembly, and one
  # continuous standalone worktop.
  #
  # Coordinates use the finished worktop's front-left corner as the root origin:
  #   X = 0 is the worktop's left edge
  #   Y = 0 is the cabinet/front edge of the worktop
  #   Z = 0 is the finished floor
  #
  # The cabinet row is inset by the configured left/cabinet-side overhang. A
  # selected waterfall also reserves one countertop-thickness side band at the
  # corresponding outside edge, so the stone panel wraps around the cabinet
  # side instead of occupying the cabinet's side-panel volume. Optional lamps
  # are authored above the finished worktop.
  module IslandBuilder
    module_function

    CATEGORY = 'Island'.freeze
    RECIPE_VERSION = 2
    SUPPORTED_RECIPE_VERSIONS = [1, RECIPE_VERSION].freeze
    RECIPE_ATTRIBUTE = 'island_recipe'.freeze
    RECIPE_VERSION_ATTRIBUTE = 'island_recipe_version'.freeze
    WATERFALL_SIDES = %w[none left right both].freeze

    # Island modules use the same Builder front contracts as ordinary Base
    # cabinets. Storage fronts remain the default, while fixed appliances and
    # under-counter service modules can occupy a 600 mm slot without becoming
    # independent products.
    MODULE_FRONTS = %w[
      door drawers oven_housing built_in_dishwasher_598
      pullout_waste_sorting_600 under_sink_waste_sorting_600
      under_counter_fridge
    ].freeze
    STORAGE_MODULE_FRONTS = %w[door drawers].freeze
    SINK_MODULE_FRONTS = %w[door drawers under_sink_waste_sorting_600].freeze
    COOKTOP_MODULE_FRONTS = %w[door drawers oven_housing].freeze
    OVEN_MODULE_MIN_BODY_HEIGHT = 800.0
    EXACT_600_MODULE_FRONTS = %w[
      oven_housing built_in_dishwasher_598 pullout_waste_sorting_600
      under_sink_waste_sorting_600 under_counter_fridge
    ].freeze
    APPLIANCE_MODULE_FRONTS = %w[
      oven_housing built_in_dishwasher_598 pullout_waste_sorting_600
      under_sink_waste_sorting_600 under_counter_fridge
    ].freeze
    HINGE_MODES = %w[left right].freeze
    DOOR_MODES = %w[single double].freeze
    # Keep the legacy stool role excluded from manufacturing traversals so
    # islands saved before stool removal remain structurally safe to inspect.
    NESTED_ROLES = %w[module worktop stool lamp].freeze

    DEFAULT_MODULES = [
      {
        'id' => 'M1', 'width' => 600, 'front' => 'door',
        'drawers' => 0, 'shelves' => 1, 'hinge' => 'left', 'doors' => 'single',
        'sink_model' => nil, 'cooktop_model' => nil, 'appliance_model' => nil
      },
      {
        'id' => 'M2', 'width' => 600, 'front' => 'drawers',
        'drawers' => 4, 'shelves' => 0, 'hinge' => 'left', 'doors' => 'auto',
        'sink_model' => nil, 'cooktop_model' => nil, 'appliance_model' => nil
      },
      {
        'id' => 'M3', 'width' => 600, 'front' => 'drawers',
        'drawers' => 4, 'shelves' => 0, 'hinge' => 'left', 'doors' => 'auto',
        'sink_model' => nil, 'cooktop_model' => nil, 'appliance_model' => nil
      },
      {
        'id' => 'M4', 'width' => 600, 'front' => 'door',
        'drawers' => 0, 'shelves' => 1, 'hinge' => 'right', 'doors' => 'single',
        'sink_model' => nil, 'cooktop_model' => nil, 'appliance_model' => nil
      }
    ].freeze

    DEFAULTS = {
      'recipe_version' => RECIPE_VERSION,
      'category' => CATEGORY,
      'name' => 'Kitchen Island',
      'body_height' => 800,
      'plinth_h' => 80,
      'cabinet_depth' => 600,
      'worktop_depth' => 900,
      'worktop_thickness' => 20,
      'waterfall' => 'both',
      'waterfall_height' => 880,
      'front_overhang' => 20,
      'left_overhang' => 0,
      'right_overhang' => 0,
      'lamps' => false
    }.freeze

    def default_recipe
      recipe = DEFAULTS.dup
      recipe['modules'] = DEFAULT_MODULES.map(&:dup)
      recipe
    end

    # Parse JSON (or accept a Hash) and return a fully populated, string-keyed
    # recipe. Invalid values are rejected rather than silently turned into a
    # different island.
    def parse(payload, front_thickness = Builder::FRONT_T)
      raw = payload.is_a?(String) ? JSON.parse(payload) : payload
      normalize(raw, front_thickness)
    rescue JSON::ParserError => e
      raise ArgumentError, "Island payload is not valid JSON: #{e.message}"
    end

    # `construction` is optional for callers that only need recipe validation.
    # When a build supplies the complete normalized option bag, carry the
    # selected panel/back thicknesses into appliance-host validation as well;
    # otherwise a recipe can pass on the defaults and fail after geometry starts.
    def normalize(raw, front_thickness = Builder::FRONT_T, construction = nil)
      raise ArgumentError, 'Island payload must be a JSON object.' unless raw.is_a?(Hash)

      if front_thickness.is_a?(Hash) && construction.nil?
        construction = front_thickness
      elsif construction.nil?
        construction = { front_thickness: front_thickness }
      end
      construction = Builder.normalize_construction_opts(construction)
      front_thickness = construction[:front_thickness].to_f
      front_thickness = Builder::FRONT_T if front_thickness <= 0
      panel_thickness = construction[:panel_thickness].to_f
      panel_thickness = Builder::PANEL_T if panel_thickness <= 0
      back_thickness = construction[:back_thickness].to_f
      back_thickness = Builder::BACK_T if back_thickness <= 0

      category = fetch_value(raw, 'category')
      category = CATEGORY if category.nil? || category.to_s.empty?
      raise ArgumentError, "Expected category #{CATEGORY}, got #{category}." unless category.to_s == CATEGORY

      version = integer_value(fetch_value(raw, 'recipe_version'), 1,
                              RECIPE_VERSION, RECIPE_VERSION, 'recipe_version')
      unless SUPPORTED_RECIPE_VERSIONS.include?(version)
        raise ArgumentError, "Unsupported island recipe version #{version}."
      end
      # Version 1 islands did not have their own worktop controls. Normalize
      # them into the current recipe so old saved islands gain the safe defaults
      # without borrowing the regular kitchen countertop settings.
      version = RECIPE_VERSION

      name = fetch_value(raw, 'name').to_s.strip
      name = DEFAULTS['name'] if name.empty?
      raise ArgumentError, 'Island name is too long (maximum 60 characters).' if name.length > 60

      body_height = dimension_value(fetch_value(raw, 'body_height'), 300, 2400,
                                    DEFAULTS['body_height'], 'body_height')
      plinth_h = dimension_value(fetch_value(raw, 'plinth_h'), 0, 300,
                                 DEFAULTS['plinth_h'], 'plinth_h')
      cabinet_depth = dimension_value(fetch_value(raw, 'cabinet_depth'), 300, 900,
                                      DEFAULTS['cabinet_depth'], 'cabinet_depth')
      worktop_depth = dimension_value(fetch_value(raw, 'worktop_depth'), 400, 1500,
                                      DEFAULTS['worktop_depth'], 'worktop_depth')
      worktop_thickness = dimension_value(
        fetch_value(raw, 'worktop_thickness'), 10, 100,
        DEFAULTS['worktop_thickness'], 'worktop_thickness'
      )
      waterfall = normalize_waterfall(fetch_value(raw, 'waterfall'))
      waterfall_height = dimension_value(
        fetch_value(raw, 'waterfall_height'), 1, 2700,
        body_height + plinth_h, 'waterfall_height'
      )
      if waterfall != 'none' && waterfall_height > body_height + plinth_h + 0.5
        raise ArgumentError,
              'waterfall_height must not exceed the island body plus plinth height.'
      end
      front_overhang = dimension_value(fetch_value(raw, 'front_overhang'), 0, 300,
                                       DEFAULTS['front_overhang'], 'front_overhang')
      left_overhang = dimension_value(fetch_value(raw, 'left_overhang'), 0, 300,
                                      DEFAULTS['left_overhang'], 'left_overhang')
      right_overhang = dimension_value(fetch_value(raw, 'right_overhang'), 0, 300,
                                       DEFAULTS['right_overhang'], 'right_overhang')
      lamps = boolean_value(fetch_value(raw, 'lamps'), DEFAULTS['lamps'])
      minimum = front_overhang + cabinet_depth + front_thickness
      if worktop_depth < minimum
        raise ArgumentError,
              'worktop_depth must cover the cabinet-side overhang, cabinet depth, ' \
              'and front thickness.'
      end

      # An omitted modules key is the legacy/default recipe shape. An explicit
      # null is malformed input and must not silently turn into four fresh
      # cabinets; the browser validator and the build path need to reject the
      # same damaged payload instead of manufacturing a different island.
      has_modules = raw.key?('modules') || raw.key?(:modules)
      raw_modules = fetch_value(raw, 'modules')
      raw_modules = DEFAULT_MODULES if raw_modules.nil? && !has_modules
      unless raw_modules.is_a?(Array) && raw_modules.length.between?(1, 12)
        raise ArgumentError, 'Island modules must contain between 1 and 12 cabinets.'
      end

      ids = {}
      modules = raw_modules.each_with_index.map do |item, index|
        normalize_module(item, index, ids)
      end

      minimum_appliance_height = modules.map do |item|
        required_body_height_for(item['front']) - (Builder.island_floor_appliance?(item['front']) ? plinth_h : 0)
      end.max.to_f
      if body_height + 0.5 < minimum_appliance_height
        raise ArgumentError,
              "body_height must be at least #{format_number(minimum_appliance_height)} mm " \
              'for the selected island appliance module.'
      end
      modules.each do |item|
        next unless item['sink_model']

        minimum_depth = Builder.base_sink_minimum_depth(item['sink_model'])
        if cabinet_depth + 0.5 < minimum_depth.to_f
          raise ArgumentError,
                "cabinet_depth must be at least #{format_number(minimum_depth)} mm " \
                "for the sink in module #{item['id']}."
        end
      end
      modules.each do |item|
        opening_height = body_height + (Builder.island_floor_appliance?(item['front']) ? plinth_h : 0)
        validate_module_host!(item, cabinet_depth, opening_height,
                              front_thickness, back_thickness, panel_thickness)
      end
      waterfall_left = waterfall_side_band(waterfall, worktop_thickness, :left)
      waterfall_right = waterfall_side_band(waterfall, worktop_thickness, :right)
      finished_width = dishwasher_ends(modules, waterfall, construction).inject(:+) + left_overhang + waterfall_left +
                       modules.inject(0.0) { |sum, item| sum + item['width'].to_f } +
                       right_overhang + waterfall_right
      # A shade cannot fit on a finished span below its 330 mm diameter. Keep
      # the recipe coherent if a user drags an already lamp-enabled island all
      # the way below that final threshold; wider edits retain one or two lamps
      # automatically through Builder.island_lamp_count.
      lamps = false if lamps && Builder.island_lamp_count(finished_width) <= 0
      Builder.island_lamp_vertical_layout(body_height + plinth_h + worktop_thickness) if lamps
      {
        'recipe_version' => version,
        'category' => CATEGORY,
        'name' => name,
        'body_height' => body_height,
        'plinth_h' => plinth_h,
        'cabinet_depth' => cabinet_depth,
        'worktop_depth' => worktop_depth,
        'worktop_thickness' => worktop_thickness,
        'waterfall' => waterfall,
        'waterfall_height' => waterfall_height,
        'front_overhang' => front_overhang,
        'left_overhang' => left_overhang,
        'right_overhang' => right_overhang,
        'lamps' => lamps,
        'modules' => modules
      }
    end

    def island_settings?(settings)
      settings.is_a?(Hash) && fetch_value(settings, 'category').to_s == CATEGORY
    end

    def nested_member_settings?(settings)
      settings.is_a?(Hash) &&
        NESTED_ROLES.include?(fetch_value(settings, 'island_role').to_s)
    end

    def recipe_from_settings(settings, construction = nil)
      raise ArgumentError, 'Selected entity is not a kitchen island.' unless island_settings?(settings)

      stored = fetch_value(settings, RECIPE_ATTRIBUTE)
      raise ArgumentError, 'The selected island has no editable recipe.' if stored.nil?

      # The recipe's worktop/front envelope is validated against the same
      # construction values stamped on the root. Re-reading a thin-front island
      # with the default 19 mm front could reject a perfectly valid saved bay
      # before the caller has a chance to rebuild it with its own settings.
      construction ||= Builder.normalize_construction_opts(settings)
      parse(stored, construction)
    end

    # Payload consumed by CM.loadIslandForEdit. The normalized recipe stays
    # authoritative while the root stamp supplies style, finish and construction
    # controls shared with the normal cabinet editor.
    def edit_payload(settings)
      recipe = recipe_from_settings(settings)
      payload = {}
      settings.each_pair do |key, value|
        text_key = key.to_s
        next if text_key == RECIPE_ATTRIBUTE

        payload[text_key] = value
      end
      recipe.each_pair { |key, value| payload[key] = value }
      payload
    end

    def cabinet_span(recipe)
      normalize(recipe)['modules'].inject(0.0) { |sum, item| sum + item['width'].to_f }
    end

    # Waterfall panels are full-depth side returns. Their thickness is a real
    # part of the finished worktop envelope, not an overlap hidden inside the
    # first/last cabinet. Keep this pure helper shared by recipe normalization,
    # sizing, and island realization so the UI and model use the same datum.
    def waterfall_side_band(waterfall, thickness, side)
      value = waterfall.to_s
      return 0.0 unless value == 'both' || value == side.to_s

      band = thickness.to_f
      band > 0.0 ? band : 0.0
    end

    # Keep the full appliance opening. A stone return already covers that end.
    def dishwasher_ends(modules, waterfall, options)
      opts = options.is_a?(Hash) ? options : {}
      t = Builder.normalize_construction_opts(opts)[:finish_panel_thickness].to_f
      exposed = [:left, :right].map { |side| waterfall_side_band(waterfall, 1, side).zero? }
      needs_pair = [modules.first, modules.last].each_with_index.any? do |item, i|
        exposed[i] && item && item['front'].to_s == 'built_in_dishwasher_598'
      end
      exposed.map { |open_side| needs_pair && open_side ? t : 0.0 }
    end

    def finished_width(recipe, construction = Builder::FRONT_T)
      normalized = normalize(recipe, construction)
      dishwasher_ends(normalized['modules'], normalized['waterfall'], construction).inject(:+) +
      normalized['left_overhang'].to_f +
        waterfall_side_band(normalized['waterfall'], normalized['worktop_thickness'], :left) +
        normalized['modules'].inject(0.0) { |sum, item| sum + item['width'].to_f } +
        normalized['right_overhang'].to_f +
        waterfall_side_band(normalized['waterfall'], normalized['worktop_thickness'], :right)
    end

    # Context menus need a non-raising feasibility probe even when an older or
    # subsequently edited recipe still has lamps enabled at a difficult size.
    # Keep normalization readable so that an active set can be resized and
    # reduced; only the fixed 3000 mm vertical envelope remains a hard geometry
    # boundary.
    def lamp_layout_available?(recipe, front_thickness = Builder::FRONT_T)
      normalized = normalize(recipe, front_thickness)
      width = normalized['left_overhang'].to_f +
              waterfall_side_band(normalized['waterfall'], normalized['worktop_thickness'], :left) +
              normalized['modules'].inject(0.0) do |sum, item|
                sum + item['width'].to_f
              end + normalized['right_overhang'].to_f +
              waterfall_side_band(normalized['waterfall'], normalized['worktop_thickness'], :right)
      return false unless Builder.island_lamp_count(width) > 0

      countertop_top = normalized['body_height'].to_f +
                        normalized['plinth_h'].to_f +
                        normalized['worktop_thickness'].to_f
      Builder.island_lamp_vertical_layout(countertop_top)
      true
    rescue StandardError => e
      KitchenCrafter.log_error('island_builder lamp_layout_available?', e)
      false
    end

    def build(model, recipe, style = 'scandi', front_override = nil, opts = {})
      @last_build_error = nil
      construction = Builder.normalize_construction_opts(opts || {})
      normalized = normalize(recipe, construction)
      root = nil
      created_definitions = []
      root = Builder.add_definition(model, normalized['name'])
      populate(model, root, normalized, style, front_override, opts, created_definitions)
      root
    rescue StandardError => e
      @last_build_error = "#{e.class}: #{e.message}"
      puts "[Kitchen Crafter] island build failed: #{e.message}\n#{Array(e.backtrace).first(6).join("\n")}"
      cleanup_failed_build(model, root, created_definitions)
      nil
    end

    # Why the most recent island build returned nil, or nil when it succeeded.
    def last_build_error
      @last_build_error
    end

    # Rebuild an existing island definition in place. As with Builder.rebuild,
    # failures are re-raised so the caller can abort the surrounding SketchUp
    # operation and restore the original definition.
    def rebuild(model, definition, recipe, style = 'scandi', front_override = nil,
                opts = {}, manage_operation = true)
      construction = Builder.normalize_construction_opts(opts || {})
      normalized = normalize(recipe, construction)
      raise ArgumentError, 'Island definition is unavailable.' unless
        valid_definition?(definition)
      ensure_rebuild_target_isolated!(definition)
      operation_open = false
      staging = nil
      created_definitions = []
      if manage_operation
        raise 'No active SketchUp model.' unless model

        model.start_operation('Rebuild Kitchen Island', true)
        operation_open = true
      end
      old_children = direct_child_definitions(definition)
      # Build the replacement in a fresh definition first. Apart from keeping a
      # failed rebuild from wiping the old island, this makes the destructive
      # part of the update a short commit step after all child geometry exists.
      staging = Builder.add_definition(model, rebuild_definition_name(definition))
      populate(model, staging, normalized, style, front_override, opts,
               created_definitions)
      replace_definition_contents(definition, staging)

      # Re-stamp the original definition because the staged root's attributes
      # do not travel through an exploded component instance. Smart sink
      # openings are derived geometry; the rebuilt root is pristine, so clear
      # the old overlap signature only after the new geometry is in place.
      begin
        definition.delete_attribute(Builder::ADICT, 'smart_cutouts')
      rescue StandardError
        KitchenCrafter.report_rescue('island_builder.rb:293')
        nil
      end
      stamp_rebuilt_root(definition, normalized, style, opts)
      Builder.tag_opencutlist_materials(definition)
      remove_orphan_definitions(model, old_children)
      remove_orphan_definitions(model, [staging])
      staging = nil
      if operation_open
        model.commit_operation
        operation_open = false
      end
      definition
    rescue StandardError => e
      cleanup_failed_build(model, staging, created_definitions) if staging
      model.abort_operation if operation_open && model.respond_to?(:abort_operation)
      puts "[Kitchen Crafter] island rebuild failed: #{e.message}"
      raise
    end

    # The island's own base vocabulary: the same styles the cabinet form
    # offers, but an absent or unrecognised value resolves to `island_base`
    # instead of Builder's cabinet-side `plinth` fallback.
    # The island worktop reads as a marble slab, so its edge defaults to the
    # bevel profile rather than Builder's cabinet-side bullnose. An explicit
    # choice from the dialog still wins.
    ISLAND_WORKTOP_PROFILE = 'bevel'.freeze
    WORKTOP_PROFILES = %w[square half_bullnose bullnose bevel ogee].freeze

    def normalized_island_worktop_profile(value)
      candidate = value.to_s
      return candidate if WORKTOP_PROFILES.include?(candidate)

      ISLAND_WORKTOP_PROFILE
    end

    def normalized_island_base_style(value)
      candidate = value.to_s
      return candidate if Builder::BASE_STYLES.include?(candidate)

      'island_base'
    end

    def populate(model, root, recipe, style, front_override, opts, created_definitions)
      raise ArgumentError, 'Island definition is unavailable.' unless valid_definition?(root)

      build_opts = symbolize_keys(opts || {})
      # Islands own one continuous base and default to the dedicated island
      # base rather than the cabinet-side recessed plinth. An explicit style is
      # still preserved, so an existing plinth island rebuilds as a plinth --
      # only a missing or invalid value falls through to the island default.
      build_opts[:base] = normalized_island_base_style(build_opts[:base])
      # The island recipe owns its countertop independently of the regular
      # kitchen countertop controls. Modules receive this thickness too so
      # sink/cooktop datum calculations land on the island worktop correctly.
      build_opts[:countertop_profile] =
        normalized_island_worktop_profile(build_opts[:countertop_profile])
      island_build_opts = build_opts.merge(
        countertop_thickness: recipe['worktop_thickness'],
        island_worktop_thickness: recipe['worktop_thickness'],
        island_waterfall: recipe['waterfall'],
        island_waterfall_height: recipe['waterfall_height']
      )
      construction = Builder.normalize_construction_opts(island_build_opts)
      front_thickness = construction[:front_thickness].to_f
      countertop_thickness = recipe['worktop_thickness'].to_f
      minimum_worktop_depth = recipe['front_overhang'].to_f +
                              recipe['cabinet_depth'].to_f + front_thickness
      if recipe['worktop_depth'].to_f < minimum_worktop_depth
        raise ArgumentError,
              "worktop_depth must be at least #{format_number(minimum_worktop_depth)} mm " \
              'for the selected cabinet depth and front thickness.'
      end

      span = recipe['modules'].inject(0.0) { |sum, item| sum + item['width'].to_f }
      waterfall_left = waterfall_side_band(
        recipe['waterfall'], countertop_thickness, :left
      )
      waterfall_right = waterfall_side_band(
        recipe['waterfall'], countertop_thickness, :right
      )
      end_l, end_r = dishwasher_ends(recipe['modules'], recipe['waterfall'], opts)
      worktop_width = end_l + end_r + recipe['left_overhang'].to_f + waterfall_left + span +
                      recipe['right_overhang'].to_f + waterfall_right
      cabinet_total_height = recipe['body_height'].to_f + recipe['plinth_h'].to_f
      module_x = recipe['left_overhang'].to_f + waterfall_left + end_l
      [['Left', module_x - end_l, end_l], ['Right', module_x + span, end_r]].each do |side, x, t|
        next unless t > 0
        panel = Builder.add_panel(root.entities, "#{side} island end panel",
          x, recipe['front_overhang'].to_f, 0, t,
          recipe['cabinet_depth'].to_f + front_thickness, cabinet_total_height)
        raise 'Could not create dishwasher end panel' unless panel
        color = Builder::DEFAULT_FRONT
        panel.material = front_override || Builder.sheet_material(model, "Cabinet Front #{color}", color)
        panel.set_attribute(Builder::ADICT, 'island_role', 'island_end_panel')
        created_definitions << panel.definition
      end
      cutout_profiles = []

      if recipe['plinth_h'].to_f > 0
        plinth = Builder.build_island_plinth(
          model, root.entities,
          recipe['modules'],
          recipe['cabinet_depth'], recipe['plinth_h'],
          front_override, island_build_opts
        )
        raise 'Could not build the island plinth.' unless plinth

        plinth.transform!(
          Geom::Transformation.translation(
            [module_x * Builder::MM,
             recipe['front_overhang'].to_f * Builder::MM, 0]
          )
        )
        if plinth.respond_to?(:definition)
          created_definitions << plinth.definition
        end
      end

      recipe['modules'].each_with_index do |item, index|
        floor_replacement = Builder.island_floor_appliance?(item['front'])
        module_height = recipe['body_height'].to_f
        module_height += recipe['plinth_h'].to_f if floor_replacement
        module_spec = {
          category: 'Base',
          width: item['width'],
          height: module_height,
          depth: recipe['cabinet_depth'].to_f + front_thickness,
          front: item['front'].to_s.to_sym,
          drawers: item['drawers'],
          wall: false,
          plinth_h: 0,
          name: "#{recipe['name']} Module #{index + 1}"
        }
        module_opts = island_build_opts.merge(
          shelves: item['shelves'],
          hinge: item['hinge'],
          doors: item['doors'],
          drawers: item['drawers'],
          drawer_profile: item['drawer_profile'],
          open: item['open'].nil? ? island_build_opts[:open] : item['open'],
          plinth: false,
          countertop: false,
          external_worktop: true,
          sink: !item['sink_model'].to_s.empty?,
          sink_model: item['sink_model'],
          appliance_model: item['appliance_model'],
          cooktop_model: item['cooktop_model']
        )
        child = build_definition(model, module_spec, style, front_override, module_opts)
        raise "Could not build island module #{index + 1}." unless valid_definition?(child)

        if item['sink_model']
          sink_profiles = Builder.fitted_sink_cutout_profiles(
            item['width'], recipe['cabinet_depth'], item['sink_model'],
            module_opts
          )
          sink_profiles.each do |profile|
            shifted = profile.dup
            shifted['x'] = shifted['x'].to_f + module_x
            shifted['y'] = shifted['y'].to_f + recipe['front_overhang'].to_f
            cutout_profiles << shifted
          end
        end
        if item['cooktop_model']
          product = Builder.cooktop_product_for_model(item['cooktop_model'])
          profile = Builder.cooktop_cutout_profile(
            item['width'], recipe['cabinet_depth'].to_f + front_thickness,
            product
          )
          if profile
            shifted = profile.dup
            shifted['x'] = shifted['x'].to_f + module_x
            shifted['y'] = shifted['y'].to_f + recipe['front_overhang'].to_f
            cutout_profiles << shifted
          end
        end

        created_definitions << child
        child.set_attribute(Builder::ADICT, 'island_role', 'module')
        child.set_attribute(Builder::ADICT, 'island_module_id', item['id'])
        child.set_attribute(Builder::ADICT, 'island_module_index', index)
        instance = root.entities.add_instance(
          child,
          Geom::Transformation.translation(
            [module_x * Builder::MM,
             recipe['front_overhang'].to_f * Builder::MM,
             (floor_replacement ? 0.0 : recipe['plinth_h'].to_f) * Builder::MM]
          )
        )
        raise "Could not place island module #{index + 1}." unless instance

        instance.name = "Island Module #{index + 1}" if instance.respond_to?(:name=)
        stamp_module_instance(instance, item, index)
        module_x += item['width'].to_f
      end

      worktop_spec = {
        category: 'Accessories',
        width: worktop_width,
        height: recipe['worktop_depth'],
        depth: countertop_thickness,
        front: :island_countertop,
        drawers: 0,
        wall: false,
        name: "#{recipe['name']} Worktop"
      }
      worktop_opts = island_build_opts.merge(
        countertop: false, sink: false, plinth: false,
        cutout_profiles: cutout_profiles,
        countertop_profile: build_opts[:countertop_profile],
        island_worktop_thickness: countertop_thickness,
        island_waterfall: recipe['waterfall'],
        island_waterfall_height: recipe['waterfall_height']
      )
      # The worktop deliberately keeps its stone material. Configured board
      # finishes are applied to the cabinet modules by the normal finish pipeline.
      worktop = build_definition(model, worktop_spec, style, nil, worktop_opts)
      raise 'Could not build island worktop.' unless valid_definition?(worktop)

      created_definitions << worktop
      worktop.set_attribute(Builder::ADICT, 'island_role', 'worktop')
      worktop_instance = root.entities.add_instance(
        worktop,
        Geom::Transformation.translation([0, 0, cabinet_total_height * Builder::MM])
      )
      raise 'Could not place island worktop.' unless worktop_instance

      worktop_instance.name = 'Island Countertop' if worktop_instance.respond_to?(:name=)
      if worktop_instance.respond_to?(:set_attribute)
        worktop_instance.set_attribute(Builder::ADICT, 'island_role', 'worktop')
      end

      lamps = Builder.build_island_lamps(
        model, root.entities, worktop_width, recipe['worktop_depth'],
        cabinet_total_height + countertop_thickness,
        recipe['lamps'], island_build_opts
      )
      lamps.each do |instance|
        created_definitions << instance.definition if instance.respond_to?(:definition)
      end

      stamp_root(root, recipe, style, build_opts, span, worktop_width,
                 cabinet_total_height + countertop_thickness)
      Builder.tag_opencutlist_materials(root)
      root
    end

    def stamp_root(root, recipe, style, opts, span, worktop_width, total_height)
      root_spec = {
        category: CATEGORY,
        width: worktop_width,
        height: total_height,
        depth: recipe['worktop_depth'],
        front: :island,
        drawers: 0,
        wall: false,
        plinth_h: recipe['plinth_h'],
        name: recipe['name']
      }
      Builder.stamp(root, root_spec, style, opts)
      dict = Builder::ADICT
      root.set_attribute(dict, 'category', CATEGORY)
      root.set_attribute(dict, 'name', recipe['name'])
      root.set_attribute(dict, 'front', 'island')
      root.set_attribute(dict, 'width', worktop_width.round(2))
      root.set_attribute(dict, 'height', total_height.round(2))
      root.set_attribute(dict, 'depth', recipe['worktop_depth'])
      root.set_attribute(dict, 'countertop', true)
      root.set_attribute(dict, 'body_height', recipe['body_height'])
      root.set_attribute(dict, 'plinth_h', recipe['plinth_h'])
      root.set_attribute(dict, 'cabinet_depth', recipe['cabinet_depth'])
      root.set_attribute(dict, 'worktop_depth', recipe['worktop_depth'])
      root.set_attribute(dict, 'island_worktop_thickness', recipe['worktop_thickness'])
      root.set_attribute(dict, 'island_waterfall', recipe['waterfall'])
      root.set_attribute(dict, 'island_waterfall_height', recipe['waterfall_height'])
      root.set_attribute(dict, 'island_countertop_width', worktop_width.round(2))
      root.set_attribute(dict, 'island_countertop_depth', recipe['worktop_depth'])
      root.set_attribute(
        dict, 'island_waterfall_left_band_mm',
        waterfall_side_band(recipe['waterfall'], recipe['worktop_thickness'], :left).round(2)
      )
      root.set_attribute(
        dict, 'island_waterfall_right_band_mm',
        waterfall_side_band(recipe['waterfall'], recipe['worktop_thickness'], :right).round(2)
      )
      root.set_attribute(dict, 'front_overhang', recipe['front_overhang'])
      root.set_attribute(dict, 'left_overhang', recipe['left_overhang'])
      root.set_attribute(dict, 'right_overhang', recipe['right_overhang'])
      lamp_count = recipe['lamps'] ? Builder.island_lamp_count(worktop_width) : 0
      root.set_attribute(dict, 'island_lamps', lamp_count > 0)
      root.set_attribute(
        dict, 'island_lamp_count',
        lamp_count
      )
      root.set_attribute(
        dict, 'island_lamp_room_height_mm', Builder::ISLAND_LAMP_ROOM_HEIGHT_MM
      )
      root.set_attribute(dict, 'cabinet_span', span.round(2))
      root.set_attribute(dict, 'module_count', recipe['modules'].length)
      root.set_attribute(dict, 'island_shared_plinth', recipe['plinth_h'].to_f > 0)
      root.set_attribute(dict, 'island_shared_base', recipe['plinth_h'].to_f > 0)
      root.set_attribute(
        dict, 'island_base_style', normalized_island_base_style(opts[:base])
      )
      root.set_attribute(dict, RECIPE_VERSION_ATTRIBUTE, RECIPE_VERSION)
      root.set_attribute(dict, RECIPE_ATTRIBUTE, JSON.generate(recipe))
      root
    end

    def stamp_module_instance(instance, item, index)
      return unless instance.respond_to?(:set_attribute)

      dict = Builder::ADICT
      instance.set_attribute(dict, 'island_role', 'module')
      instance.set_attribute(dict, 'island_module_id', item['id'])
      instance.set_attribute(dict, 'island_module_index', index)
      instance.set_attribute(dict, 'island_module_width', item['width'])
      instance.set_attribute(
        dict, 'island_floor_replacement',
        Builder.island_floor_appliance?(item['front'])
      )
    end

    def build_definition(model, spec, style, front_override, opts)
      Builder.build(model, spec, style.to_s, front_override, opts)
    end

    def ensure_rebuild_target_isolated!(definition)
      return unless definition.respond_to?(:instances)

      instances = definition.instances
      count = if instances.respond_to?(:length)
                instances.length.to_i
              elsif instances.respond_to?(:to_a)
                instances.to_a.length
              else
                0
              end
      return unless count > 1

      raise ArgumentError,
            'Cannot rebuild a shared island definition; call ' \
            'Builder.release_shared_part on the island instance first.'
    end

    def rebuild_definition_name(definition)
      name = definition.respond_to?(:name) ? definition.name.to_s : ''
      name = 'Kitchen Island' if name.empty?
      "#{name} (rebuild)"
    end

    def replace_definition_contents(definition, replacement)
      entities = definition.entities
      old_entities = entities.to_a
      instance = entities.add_instance(replacement, Geom::Transformation.new)
      raise 'Could not stage the rebuilt island definition.' unless instance
      raise 'Could not commit the rebuilt island definition.' unless
        instance.respond_to?(:explode)

      instance.explode
      if instance.respond_to?(:valid?) && instance.valid?
        raise 'Could not commit the rebuilt island definition.'
      end

      old_entities.each do |entity|
        next if entity.respond_to?(:valid?) && !entity.valid?
        raise 'Could not remove the previous island geometry.' unless
          entity.respond_to?(:erase!)

        entity.erase!
      end
      definition
    end

    def stamp_rebuilt_root(definition, recipe, style, opts)
      span = recipe['modules'].inject(0.0) do |sum, item|
        sum + item['width'].to_f
      end
      waterfall_left = waterfall_side_band(
        recipe['waterfall'], recipe['worktop_thickness'], :left
      )
      waterfall_right = waterfall_side_band(
        recipe['waterfall'], recipe['worktop_thickness'], :right
      )
      end_l, end_r = dishwasher_ends(recipe['modules'], recipe['waterfall'], opts)
      worktop_width = end_l + end_r + recipe['left_overhang'].to_f + waterfall_left + span +
                      recipe['right_overhang'].to_f + waterfall_right
      total_height = recipe['body_height'].to_f + recipe['plinth_h'].to_f +
                     recipe['worktop_thickness'].to_f
      stamp_root(definition, recipe, style, symbolize_keys(opts || {}), span,
                 worktop_width, total_height)
    end

    def normalize_module(raw, index, seen_ids)
      raise ArgumentError, "Island module #{index + 1} must be an object." unless raw.is_a?(Hash)

      id = fetch_value(raw, 'id').to_s.strip
      id = "M#{index + 1}" if id.empty?
      raise ArgumentError, "Island module #{index + 1} has an invalid id." unless
        id =~ /\A[A-Za-z0-9_-]{1,64}\z/
      raise ArgumentError, "Island module id #{id} is duplicated." if seen_ids[id]

      seen_ids[id] = true
      front = fetch_value(raw, 'front').to_s
      front = 'door' if front.empty?
      front = 'under_counter_fridge' if front == 'mini_fridge'
      raise ArgumentError, "Island module #{id} has unsupported front #{front}." unless
        MODULE_FRONTS.include?(front)

      width = dimension_value(fetch_value(raw, 'width'), 200, 1200, 600,
                              "modules[#{index}].width")
      if EXACT_600_MODULE_FRONTS.include?(front) &&
         (width.to_f - 600.0).abs > 0.5
        raise ArgumentError,
              "Island module #{id} requires an exact 600 mm module width."
      end

      if front == 'drawers'
        drawers = integer_value(fetch_value(raw, 'drawers'), 1, 5, 4,
                                "modules[#{index}].drawers")
        drawer_profile = Builder.drawer_profile_for(
          { front: front, drawers: drawers },
          { drawer_profile: fetch_value(raw, 'drawer_profile') }, drawers
        )
        shelves = 0
        hinge = 'left'
        doors = 'auto'
      else
        drawers = case front
                  when 'oven_housing' then fetch_value(raw, 'drawers').to_s == '2' ? 2 : 1
                  when 'pullout_waste_sorting_600' then 2
                  when 'under_sink_waste_sorting_600' then 1
                  else 0
                  end
        shelves = front == 'door' ? integer_value(fetch_value(raw, 'shelves'), 0, 6, 1,
                                "modules[#{index}].shelves") : 0
        hinge = fetch_value(raw, 'hinge').to_s
        hinge = 'left' if hinge.empty?
        raise ArgumentError, "Island module #{id} has unsupported hinge #{hinge}." unless
          HINGE_MODES.include?(hinge)

        doors = fetch_value(raw, 'doors').to_s
        # Older dialog payloads, and appliance/service module payloads from the
        # shared cabinet menu, may carry the ordinary cabinet shorthand
        # `doors: auto`. Islands store an explicit door layout: resolve that
        # shorthand using the same width rule as Builder for a real door, and
        # use one canonical value for fronts that do not have a door layout.
        if doors.empty? || doors == 'auto'
          doors = front == 'door' && width.to_f > 600.0 ? 'double' : 'single'
        end
        raise ArgumentError, "Island module #{id} has unsupported doors mode #{doors}." unless
          DOOR_MODES.include?(doors)
      end

      sink_model = optional_sink_model(raw, id)
      if front == 'under_sink_waste_sorting_600'
        sink_model ||= Builder::APRON_CERAMIC_SINK_MODEL
      end
      if sink_model && !SINK_MODULE_FRONTS.include?(front)
        raise ArgumentError,
              "Island module #{id} cannot carry a fitted sink with a #{front} front."
      end
      if sink_model
        minimum_width = Builder.base_sink_minimum_width(sink_model)
        if width.to_f + 0.5 < minimum_width.to_f
          raise ArgumentError,
                "Island module #{id} needs at least #{minimum_width.round} mm " \
                'for the selected sink.'
        end
      end

      cooktop_model = optional_cooktop_model(raw, id)
      if sink_model && cooktop_model
        raise ArgumentError, "Place the sink and cooktop in separate island modules (module #{id})."
      end
      if cooktop_model && !COOKTOP_MODULE_FRONTS.include?(front)
        raise ArgumentError,
              "Island module #{id} cannot carry a cooktop with a #{front} front."
      end

      appliance_model = nil
      if front == 'oven_housing'
        appliance_model = Builder.normalized_oven_appliance_model(
          fetch_value(raw, 'appliance_model')
        )
      end

      open = fetch_value(raw, 'open')
      unless open.nil? || open.to_s.strip.empty?
        begin
          open = Float(open)
        rescue ArgumentError, TypeError, RangeError
          raise ArgumentError, "Island module #{id} has an invalid open amount."
        end
        if open.nan? || open.infinite? || open < 0.0 || open > 100.0
          raise ArgumentError,
                "Island module #{id} open amount must be between 0 and 100."
        end
      else
        open = nil
      end

      result = {
        'id' => id,
        'width' => width,
        'front' => front,
        'drawers' => drawers,
        'shelves' => shelves,
        'hinge' => hinge,
        'doors' => doors
      }
      result['drawer_profile'] = drawer_profile if front == 'drawers'
      result['sink_model'] = sink_model if sink_model
      result['cooktop_model'] = cooktop_model if cooktop_model
      result['appliance_model'] = appliance_model if appliance_model
      result['open'] = open unless open.nil?
      result
    end

    def required_body_height_for(front)
      case front.to_s
      when 'oven_housing'
        OVEN_MODULE_MIN_BODY_HEIGHT
      when 'built_in_dishwasher_598'
        Builder::BUILT_IN_DISHWASHER_OPENING_HEIGHT.to_f
      when 'under_counter_fridge'
        Builder::UNDER_COUNTER_FRIDGE_OPENING_HEIGHT.to_f
      else
        0.0
      end
    end

    def validate_module_host!(item, cabinet_depth, opening_height,
                              front_thickness = Builder::FRONT_T,
                              back_thickness = Builder::BACK_T,
                              panel_thickness = Builder::PANEL_T)
      front = item['front'].to_s
      width = item['width'].to_f
      overall_depth = cabinet_depth.to_f + front_thickness.to_f
      fit = case front
            when 'built_in_dishwasher_598'
              Builder.built_in_dishwasher_host_fit(
                width, overall_depth, opening_height, front_thickness
              )
            when 'under_counter_fridge'
              Builder.under_counter_fridge_host_fit(
                width, overall_depth, opening_height, front_thickness
              )
            when 'pullout_waste_sorting_600', 'under_sink_waste_sorting_600'
              Builder.waste_sorting_host_fit(
                front, width, overall_depth, opening_height,
                front_thickness, back_thickness, 0, panel_thickness
              )
            end
      if fit && !fit[:fits]
        raise ArgumentError,
              "Island module #{item['id']}: #{fit[:reason]}"
      end

      if front == 'oven_housing'
        unless width.between?(Builder::APPL_MIN_W, Builder::APPL_MAX_W)
          raise ArgumentError,
                "Island module #{item['id']} needs an exact 600 mm oven host."
        end
        if cabinet_depth.to_f + 0.5 < Builder::APPL_MIN_D.to_f
          raise ArgumentError,
                "Island module #{item['id']} needs at least " \
                "#{Builder::APPL_MIN_D.round} mm cabinet depth for the oven."
        end
        if Builder.built_in_combi_microwave_595_host_model?(
           item['appliance_model']
          ) && cabinet_depth.to_f + 0.5 <
           Builder.built_in_combi_microwave_595_min_carcass_depth(
             front_thickness
           ).to_f
          raise ArgumentError,
                "Island module #{item['id']} is not deep enough for the combi oven."
        end
      end

      return unless item['cooktop_model']

      product = Builder.cooktop_product_for_model(item['cooktop_model'])
      begin
        Builder.validate_cooktop_host!(
          product, width, overall_depth, panel_thickness
        )
      rescue ArgumentError => e
        raise ArgumentError, "Island module #{item['id']}: #{e.message}"
      end
    end

    def optional_sink_model(raw, id)
      value = fetch_value(raw, 'sink_model')
      return nil if value.nil? || value.to_s.strip.empty?

      model = value.is_a?(Hash) ?
        fetch_value(value, 'id').to_s : value.to_s
      unless Builder::BASE_SINK_MODELS.include?(model)
        raise ArgumentError, "Island module #{id} has unsupported sink #{model}."
      end
      model
    end

    def optional_cooktop_model(raw, id)
      value = fetch_value(raw, 'cooktop_model')
      return nil if value.nil? || value.to_s.strip.empty?

      model = value.is_a?(Hash) ?
        fetch_value(value, 'id').to_s : value.to_s
      product = Builder.cooktop_product_for_model(model)
      raise ArgumentError, "Island module #{id} has unsupported cooktop #{model}." unless
        product
      model
    end

    def fetch_value(hash, key)
      return hash[key] if hash.key?(key)

      symbol = key.to_sym
      hash[symbol] if hash.key?(symbol)
    end

    def dimension_value(value, minimum, maximum, fallback, label)
      number = numeric_value(value, fallback, label)
      unless number >= minimum && number <= maximum
        raise ArgumentError, "#{label} must be between #{minimum} and #{maximum} mm."
      end

      compact_number(number)
    end

    def normalize_waterfall(value)
      return DEFAULTS['waterfall'] if value.nil? || value.to_s.strip.empty?

      candidate = value.to_s
      return candidate if WATERFALL_SIDES.include?(candidate)

      raise ArgumentError,
            "Unknown island waterfall side #{candidate.inspect}; expected " \
            'none, left, right, or both.'
    end

    def boolean_value(value, fallback)
      return fallback if value.nil?
      return value if value == true || value == false

      # JSON has no distinction between 1 and 1.0. Treat both numeric legacy
      # spellings the same way the browser does instead of rejecting a payload
      # merely because a serializer emitted a floating-point zero/one.
      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      candidate = value.to_s.strip.downcase
      return true if %w[true 1 yes].include?(candidate)
      return false if %w[false 0 no].include?(candidate)

      raise ArgumentError,
            "Island boolean must be true or false, got #{value.inspect}."
    end

    def integer_value(value, minimum, maximum, fallback, label)
      number = numeric_value(value, fallback, label)
      rounded = number.round
      raise ArgumentError, "#{label} must be a whole number." if (number - rounded).abs > 0.0001
      unless rounded >= minimum && rounded <= maximum
        raise ArgumentError, "#{label} must be between #{minimum} and #{maximum}."
      end

      rounded
    end

    def numeric_value(value, fallback, label)
      value = fallback if value.nil?
      begin
        number = Float(value)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, "#{label} must be numeric."
      end
      raise ArgumentError, "#{label} must be finite." unless number.finite?

      number
    end

    def compact_number(number)
      rounded = number.round
      return rounded if (number - rounded).abs < 0.0001

      number.round(3)
    end

    def format_number(number)
      compact_number(number).to_s
    end

    def symbolize_keys(hash)
      result = {}
      hash.each_pair do |key, value|
        symbol = key.respond_to?(:to_sym) ? key.to_sym : key
        result[symbol] = value
      end
      result
    end

    def valid_definition?(definition)
      definition && (!definition.respond_to?(:valid?) || definition.valid?)
    end

    def direct_child_definitions(definition)
      return [] unless definition && definition.respond_to?(:entities)

      definition.entities.to_a.each_with_object([]) do |entity, result|
        next unless entity.respond_to?(:definition)

        child = entity.definition
        result << child unless result.include?(child)
      end
    rescue StandardError => e
      KitchenCrafter.log_error('direct_child_definitions', e)
      []
    end

    def remove_orphan_definitions(model, definitions)
      return unless model && model.respond_to?(:definitions) &&
                    model.definitions.respond_to?(:remove)

      Array(definitions).each do |definition|
        next unless valid_definition?(definition)
        next unless definition.respond_to?(:instances) && definition.instances.empty?

        model.definitions.remove(definition)
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] island orphan cleanup skipped: #{e.message}"
    end

    def cleanup_failed_build(model, root, created_definitions)
      definitions = []
      definitions << root if root
      definitions.concat(Array(created_definitions))
      definitions.each do |definition|
        next unless valid_definition?(definition)
        next if definition.respond_to?(:instances) && !definition.instances.empty?
        next unless model && model.respond_to?(:definitions) &&
                    model.definitions.respond_to?(:remove)

        begin
          model.definitions.remove(definition)
        rescue StandardError
          KitchenCrafter.report_rescue('island_builder.rb:901')
          nil
        end
      end
    rescue StandardError => e
      KitchenCrafter.log_error('cleanup_failed_build', e)
      nil
    end
  end
end

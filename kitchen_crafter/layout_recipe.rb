# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

require 'json'

# No sibling `require` here on purpose. A signed release ships these files as
# encrypted .rbe, which plain `require` cannot load - only `Sketchup.require`
# resolves them. Load order is owned by main.rb, exactly as every other module
# in this extension does it; tests require their dependencies explicitly.

module KitchenCrafter
  # Strict parser and normalizer for the Auto Layout recipe v2 described in
  # AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md (map revision 5, section 10).
  #
  # Milestone 0, stage 2. No SketchUp API and no geometry.
  #
  # This module enforces every rule the map classifies as an *error* in section
  # 13. Warnings and advisories belong to the validator, not here, because a
  # recipe that trips one of these rules is not a poor plan - it is not a recipe.
  #
  # Family and version dispatch happens before normalization (map 10.5), and an
  # unknown value is always refused rather than defaulted.
  module LayoutRecipe
    module_function

    C = LayoutContract

    LEGACY_V1_CATEGORY = 'Auto Kitchen'.freeze
    LEGACY_V1_KEYS = %w[run_length seed fridge_side sink_gap modules].freeze

    # The Island family is composed, not absorbed (map 10.9.2).
    ISLAND_SCHEMA_ID = 'kcs.island_recipe'.freeze

    # Runs that are not physically attached to a wall carry no wall band,
    # because there is nothing to mount to (map 10.9.3, 5.10.3).
    WALL_BAND_FORBIDDEN_RUN_KINDS = %w[island peninsula].freeze

    REQUIRED_DIMENSIONS = %w[
      base_height_mm tall_height_mm cabinet_depth_mm plinth_height_mm
      carcass_thickness_mm front_thickness_mm worktop_thickness_mm
    ].freeze

    EPSILON = 0.001
    MAX_LAYOUT_LENGTH_MM = 12_000.0
    # Recipe coordinates are root-local. Keep a generous 1,000 km envelope so
    # geolocated source models remain usable while hostile finite values cannot
    # overflow transform, preview, or SketchUp geometry calculations.
    MAX_COORDINATE_MM = 1_000_000_000.0
    MAX_RUNS = 16
    MAX_MODULES = 2_000
    MAX_JOINS = 32
    MAX_ROWS_PER_MODULE = 32
    MAX_STORAGE_COUNT = 50
    MAX_CABINET_DRAWERS = C::MAX_CABINET_DRAWERS
    MAX_CABINET_SHELVES = C::MAX_CABINET_SHELVES
    MAX_METADATA_ENTRIES = 2_000
    DRAWER_PROFILE_EQUAL = 'equal'.freeze
    DRAWER_PROFILE_30_70 = '30_70'.freeze
    DRAWER_PROFILE_25_25_50 = '25_25_50'.freeze
    DRAWER_PROFILE_20_20_30_30 = '20_20_30_30'.freeze
    DRAWER_PROFILES = [
      DRAWER_PROFILE_EQUAL,
      DRAWER_PROFILE_30_70,
      DRAWER_PROFILE_25_25_50,
      DRAWER_PROFILE_20_20_30_30
    ].freeze
    DRAWER_PROFILE_COUNTS = {
      DRAWER_PROFILE_EQUAL => nil,
      DRAWER_PROFILE_30_70 => 2,
      DRAWER_PROFILE_25_25_50 => 3,
      DRAWER_PROFILE_20_20_30_30 => 4
    }.freeze
    # Bottom-up ratios mirror Builder's geometry order while the menu labels
    # continue to describe the visible stack from top to bottom.
    DRAWER_PROFILE_RATIOS = {
      DRAWER_PROFILE_30_70 => [0.70, 0.30].freeze,
      DRAWER_PROFILE_25_25_50 => [0.50, 0.25, 0.25].freeze,
      DRAWER_PROFILE_20_20_30_30 => [0.30, 0.30, 0.20, 0.20].freeze
    }.freeze

    # Optional module-level profile versioning keeps corrected wall-corner
    # geometry independent of the outer recipe schema. An explicit profile is
    # a fixed product contract: canonicalize it before any width totals,
    # collision checks, or placement math so Builder cannot manufacture one
    # envelope while the recipe positions another.
    WALL_BLIND_CORNER_PROFILE = 'wall_blind_corner_875_v2'.freeze
    WALL_BLIND_CORNER_LEGACY_PROFILE = 'wall_blind_corner_880_legacy'.freeze
    WALL_BLIND_CORNER_PRODUCT_MODEL =
      '875 mm Wall Blind-Corner Assembly'.freeze
    WALL_BLIND_CORNER_LEGACY_PRODUCT_MODEL = 'ME 3002'.freeze
    WALL_BLIND_CORNER_DEFAULT_DOOR_WIDTH_MM = 400.0
    WALL_BLIND_CORNER_SUPPORTED_DOOR_WIDTHS_MM = [300.0, 400.0].freeze
    WALL_BLIND_CORNER_FRAME_WIDTH_MM = 800.0
    WALL_BLIND_CORNER_REVEAL_MM = 2.0

    # Neutral fixed products for the rectangular base blind corner with one
    # 200 mm drawer row over one 600 mm door row. Keep this contract local to
    # the recipe parser: production load order cannot require Builder here.
    BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE =
      'base_blind_drawer_door_shelf_1275_v1'.freeze
    BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE =
      'base_blind_drawer_door_pullout_1275_v1'.freeze
    BASE_BLIND_DRAWER_DOOR_PROFILES = [
      BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE,
      BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE
    ].freeze
    BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS = %w[
      product_model manufacturer product_line retailer retailer_sku
      article article_number product_article sku product_sku brand model
      model_number source_url product_url retailer_url catalog_url
      manufacturer_catalog_url source_product_url
    ].freeze

    # =========================================================================
    # Entry points
    # =========================================================================

    # Accepts a JSON string or a Hash. Returns a normalized v2 recipe.
    def parse(payload)
      raw = payload.is_a?(String) ? JSON.parse(payload) : payload
      dispatch!(raw)
      normalize(raw)
    rescue JSON::ParserError => e
      raise ArgumentError, "Auto layout recipe is not valid JSON: #{e.message}"
    end

    # True for the legacy Auto v1 shape. Detected only inside the Auto family:
    # a missing schema_id, version 1, and the known v1 key set (map 10.5).
    # Migration itself is a separate concern.
    def legacy_v1?(raw)
      return false unless raw.is_a?(Hash)
      return false unless C.value_of(raw, 'schema_id').nil?

      version = C.value_of(raw, 'recipe_version')
      return false unless version.to_s == '1'
      return false unless C.value_of(raw, 'category').to_s == LEGACY_V1_CATEGORY

      LEGACY_V1_KEYS.all? { |key| !C.value_of(raw, key).nil? }
    end

    # Refuses anything that is not a v2 Auto recipe, with a message that says
    # which rule refused it.
    def dispatch!(raw)
      raise ArgumentError, 'Auto layout recipe must be a JSON object.' unless raw.is_a?(Hash)

      if legacy_v1?(raw)
        raise ArgumentError,
              'This is a legacy Auto v1 recipe and must be migrated to v2 before use.'
      end

      schema = C.value_of(raw, 'schema_id')
      if schema.nil? || schema.to_s.empty?
        raise ArgumentError,
              'Auto layout recipe is missing schema_id; it cannot be dispatched.'
      end
      unless schema.to_s == C::SCHEMA_ID
        raise ArgumentError,
              "Unknown recipe family #{schema.inspect}; expected #{C::SCHEMA_ID}."
      end

      version = C.value_of(raw, 'recipe_version')
      unless version.to_s == C::RECIPE_VERSION.to_s
        raise ArgumentError,
              "Unsupported #{C::SCHEMA_ID} version #{version.inspect}; " \
              "this build supports version #{C::RECIPE_VERSION}."
      end

      true
    end

    # =========================================================================
    # Normalization
    # =========================================================================

    def normalize(raw)
      dispatch!(raw)

      dims = normalize_dimensions(raw)
      build_settings = normalize_build_settings(raw, dims)
      modules = normalize_modules(raw, dims, build_settings)
      runs = normalize_runs(raw)
      joins = normalize_joins(raw, runs)

      assign_modules_to_runs!(runs, modules)
      verify_sink_cooking_separators!(runs, modules)
      verify_run_level_rules!(runs)
      verify_peninsula_joins!(runs, joins)
      takeoffs = index_takeoffs(joins, runs)

      verify_worktop_thickness_agrees!(raw, dims)

      runs.each_value do |run|
        # An island publishes no bands, so there is nothing here to consume.
        next if run['kind'] == 'island'

        verify_double_takeoff!(run, takeoffs)
        verify_base_band!(run, modules, takeoffs)
        verify_wall_band!(run, modules, takeoffs, dims)
      end
      verify_physical_module_collisions!(runs, modules, takeoffs, dims, joins)

      provenance = normalize_metadata_hash(raw, 'provenance')
      %w[layout_preferences requested_layout_preferences].each do |key|
        nested = C.value_of(provenance, key)
        next if nested.nil? || nested.is_a?(Hash)

        raise ArgumentError, "provenance.#{key} must be an object."
      end

      {
        'schema_id' => C::SCHEMA_ID,
        'recipe_version' => C::RECIPE_VERSION,
        'category' => C.value_of(raw, 'category').to_s,
        'name' => normalize_name(raw),
        'display_label' => C.value_of(raw, 'display_label').to_s,
        'provenance' => provenance,
        'coordinate_frame' => normalize_coordinate_frame(raw),
        'orientation' => normalize_orientation(raw),
        'rulesets' => normalize_metadata_hash(raw, 'rulesets'),
        'room_input' => normalize_metadata_hash(raw, 'room_input'),
        'input_audit' => normalize_input_audit(raw),
        'build_settings' => build_settings,
        'runs' => runs.values,
        'joins' => joins,
        'modules' => modules.values,
        'work_centers' => normalize_metadata_hash(raw, 'work_centers'),
        'surfaces' => normalize_metadata_hash(raw, 'surfaces'),
        'assumptions' => normalize_assumptions(raw)
      }
    end

    # =========================================================================
    # Top-level pieces
    # =========================================================================

    def normalize_name(raw)
      name = C.value_of(raw, 'name').to_s.strip
      raise ArgumentError, 'Auto layout recipe needs a name.' if name.empty?
      raise ArgumentError, 'Auto layout recipe name is too long (maximum 120 characters).' if name.length > 120

      name
    end

    def normalize_coordinate_frame(raw)
      frame = C.value_of(raw, 'coordinate_frame')
      raise ArgumentError, 'Recipe is missing coordinate_frame.' unless frame.is_a?(Hash)

      units = C.value_of(frame, 'units').to_s
      raise ArgumentError, "coordinate_frame units must be mm, got #{units.inspect}." unless units == 'mm'
      unless C.value_of(frame, 'transforms_resolved') == true
        raise ArgumentError,
              'coordinate_frame.transforms_resolved must be true; the planner resolves ' \
              'rotation and mirroring before persistence.'
      end

      C.deep_copy(frame)
    end

    def normalize_orientation(raw)
      orientation = C.value_of(raw, 'orientation')
      if orientation.nil?
        return { 'requested_rotation_deg' => 0, 'requested_mirror' => false,
                 'builder_must_reapply' => false }
      end

      raise ArgumentError, 'orientation must be an object.' unless orientation.is_a?(Hash)

      raw_reapply = C.value_of(orientation, 'builder_must_reapply')
      unless raw_reapply.nil? || raw_reapply == true || raw_reapply == false
        raise ArgumentError, 'orientation.builder_must_reapply must be true or false.'
      end

      if raw_reapply == true
        raise ArgumentError,
              'orientation.builder_must_reapply must be false once transforms are ' \
              'resolved; applying them twice would mirror the layout again.'
      end

      raw_rotation = C.value_of(orientation, 'requested_rotation_deg')
      rotation = if raw_rotation.nil?
                   0.0
                 else
                   begin
                     Float(raw_rotation)
                   rescue TypeError, ArgumentError, RangeError
                     raise ArgumentError,
                           'orientation.requested_rotation_deg must be numeric.'
                   end
                 end
      unless rotation.finite?
        raise ArgumentError,
              'orientation.requested_rotation_deg must be finite.'
      end

      raw_mirror = C.value_of(orientation, 'requested_mirror')
      unless raw_mirror.nil? || raw_mirror == true || raw_mirror == false
        raise ArgumentError, 'orientation.requested_mirror must be true or false.'
      end

      normalized = C.deep_copy(orientation)
      normalized['requested_rotation_deg'] = rotation
      normalized['requested_mirror'] = false if raw_mirror.nil?
      normalized
    end

    def normalize_dimensions(raw)
      settings = C.value_of(raw, 'build_settings')
      raise ArgumentError, 'Recipe is missing build_settings.' unless settings.is_a?(Hash)

      dims = C.value_of(settings, 'resolved_dimensions')
      raise ArgumentError, 'build_settings is missing resolved_dimensions.' unless dims.is_a?(Hash)

      normalized = C.deep_copy(dims)
      normalized.each_pair do |key, value|
        next unless key.to_s.end_with?('_mm')
        next if value.to_s == 'unknown'

        begin
          number = Float(value)
        rescue TypeError, ArgumentError, RangeError
          raise ArgumentError, "#{key} must be numeric."
        end
        unless number.finite? && number >= 0.0 && number <= MAX_LAYOUT_LENGTH_MM
          raise ArgumentError,
                "#{key} must be finite and between 0 and #{MAX_LAYOUT_LENGTH_MM.round} mm."
        end
        normalized[key] = value.is_a?(Numeric) ? value : number
      end
      REQUIRED_DIMENSIONS.each do |key|
        number = C.required_number(normalized, key)
        next if key == 'plinth_height_mm' ? number >= 0.0 : number > 0.0

        raise ArgumentError, "#{key} must be greater than zero."
      end
      normalized
    end

    def normalize_build_settings(raw, dims)
      settings = C.deep_copy(C.value_of(raw, 'build_settings'))
      options = C.value_of(settings, 'builder_options')
      unless options.nil? || options.is_a?(Hash)
        raise ArgumentError, 'build_settings.builder_options must be an object.'
      end
      settings.delete(:builder_options)
      settings['builder_options'] = C.deep_copy(options || {})
      settings['resolved_dimensions'] = dims
      settings
    end

    def normalize_metadata_hash(raw, key)
      value = C.value_of(raw, key)
      return {} if value.nil?

      raise ArgumentError, "#{key} must be an object." unless value.is_a?(Hash)
      if value.length > MAX_METADATA_ENTRIES
        raise ArgumentError,
              "#{key} supports at most #{MAX_METADATA_ENTRIES} entries."
      end

      C.deep_copy(value)
    end

    def normalize_assumptions(raw)
      value = C.value_of(raw, 'assumptions')
      return [] if value.nil?

      raise ArgumentError, 'assumptions must be an array.' unless value.is_a?(Array)
      if value.length > MAX_METADATA_ENTRIES
        raise ArgumentError,
              "assumptions supports at most #{MAX_METADATA_ENTRIES} entries."
      end
      value.each_with_index do |entry, index|
        next if entry.is_a?(Hash) || entry.is_a?(String)

        raise ArgumentError,
              "assumptions[#{index}] must be an object or string."
      end

      C.deep_copy(value)
    end

    def normalize_input_audit(raw)
      audit = C.value_of(raw, 'input_audit')
      return [] if audit.nil?

      raise ArgumentError, 'input_audit must be an array.' unless audit.is_a?(Array)
      if audit.length > MAX_METADATA_ENTRIES
        raise ArgumentError,
              "input_audit supports at most #{MAX_METADATA_ENTRIES} entries."
      end

      audit.each_with_index.map do |entry, index|
        raise ArgumentError, "input_audit[#{index}] must be an object." unless entry.is_a?(Hash)

        source = C.value_of(entry, 'source').to_s
        unless C::AUDIT_SOURCES.include?(source)
          raise ArgumentError, "input_audit[#{index}] has unknown source #{source.inspect}."
        end

        C.deep_copy(entry)
      end
    end

    # =========================================================================
    # Modules
    # =========================================================================

    # LayoutBuilder overrides the three geometry thicknesses from
    # resolved_dimensions, while Builder reads the remaining construction
    # values from builder_options. Resolve that same effective bag here so a
    # Configurator recipe cannot pass preflight with one cavity and build with
    # another. The bounds mirror Builder.normalize_construction_opts.
    def bounded_builder_option(build_settings, key, fallback, low, high,
                               allow_zero = false)
      settings = build_settings.is_a?(Hash) ? build_settings : {}
      options = C.value_of(settings, 'builder_options')
      options = {} unless options.is_a?(Hash)
      raw = C.value_of(options, key)
      begin
        number = raw.nil? || raw.to_s.strip.empty? ? fallback.to_f : Float(raw)
      rescue ArgumentError, TypeError, RangeError
        warn "[Kitchen Crafter] layout_recipe.rb:421: " + $!.message
        number = fallback.to_f
      end
      # Match Builder.normalize_construction_opts: non-finite values are
      # invalid and must fall back before the lower/upper clamps. Treating
      # Infinity as merely "above the maximum" used to normalize a recipe to
      # the maximum here while Builder rebuilt it with its default thickness,
      # so preview and manufacturing could disagree about carcass clearances.
      valid = number.finite? && (allow_zero ? number >= 0.0 : number > 0.0)
      number = fallback.to_f unless valid
      number = low.to_f if number < low.to_f
      number = high.to_f if number > high.to_f
      number
    end

    def module_construction(dimensions = nil, build_settings = nil)
      dims = dimensions.is_a?(Hash) ? dimensions : {}
      settings = build_settings.is_a?(Hash) ? build_settings : {}
      options = C.value_of(settings, 'builder_options')
      options = {} unless options.is_a?(Hash)
      {
        panel: Float(C.value_of(dims, 'carcass_thickness_mm') || 18.0),
        front: Float(C.value_of(dims, 'front_thickness_mm') || 19.0),
        plinth: Float(C.value_of(dims, 'plinth_height_mm') || 80.0),
        worktop: Float(C.value_of(dims, 'worktop_thickness_mm') || 20.0),
        back: bounded_builder_option(build_settings, 'back_thickness', 16.0,
                                     3.0, 20.0),
        reveal: bounded_builder_option(build_settings, 'front_reveal', 2.0,
                                       1.0, 8.0),
        cooktop_gap: bounded_builder_option(
          build_settings, 'cooktop_oven_gap', 10.0, 0.0, 50.0, true
        ),
        base: (C.value_of(options, 'base') || 'plinth').to_s
      }
    rescue ArgumentError, TypeError, RangeError
      # normalize_dimensions reports malformed resolved dimensions on the full
      # recipe path. Direct normalize_module callers retain the Builder defaults.
      warn "[Kitchen Crafter] layout_recipe.rb:455: " + $!.message
      { panel: 18.0, front: 19.0, plinth: 80.0, worktop: 20.0,
        back: 16.0, reveal: 2.0, cooktop_gap: 10.0, base: 'plinth' }
    end

    def effective_module_source(raw, build_settings = nil)
      return raw unless raw.is_a?(Hash)

      source = C.deep_copy(raw)
      front = C.value_of(source, 'front').to_s
      implicit = case front
                 when 'fridge_freezer'
                   ['appliance_model', 'integrated_fridge_freezer_540']
                 when 'oven_housing'
                   ['appliance_model', 'generic_oven_600']
                 when 'built_in_dishwasher_598'
                   ['appliance_model', 'generic_dishwasher_598']
                 when 'hood_wall_low'
                   ['hood_model', 'generic_hood_wall_low']
                 when 'hood_wall_high'
                   ['hood_model', 'generic_hood_wall_high']
                 when 'pullout_waste_sorting_600'
                   ['waste_model', 'generic_waste_sorting_40l']
                 when 'under_sink_waste_sorting_600'
                   ['waste_model', 'generic_under_sink_waste_20l']
                 end
      if implicit && C.value_of(source, implicit[0]).nil?
        source[implicit[0]] = {
          'id' => implicit[1], 'version' => 1,
          'source' => 'implicit_builder_product'
        }
      end
      return source unless C.value_of(source, 'kind').to_s == 'sink'

      settings = build_settings.is_a?(Hash) ? build_settings : {}
      options = C.value_of(settings, 'builder_options')
      options = {} unless options.is_a?(Hash)
      selected = C.value_of(options, 'sink_model')
      fixture = C.value_of(source, 'fixture_model')
      fixture_source = C.value_of(fixture, 'source') if fixture.is_a?(Hash)
      return source if fixture_source.to_s == 'module_override'

      selected = nil if selected.nil? || selected.to_s.empty?
      # Builder intentionally treats a legacy sink=true record with no model as
      # the original apron sink. Materialize that fallback before validation so
      # a narrow/shallow imported host cannot pass the recipe contract and then
      # silently lose its fixture during geometry generation.
      if selected.nil?
        return source unless fixture.nil?

        selected = 'apron_ceramic'
      end

      registered = C.assert_model!(selected)
      unless registered['role'].to_s == 'sink'
        raise ArgumentError,
              "Builder sink_model #{selected.inspect} does not reference a sink."
      end
      source['fixture_model'] = {
        'id' => registered['id'], 'version' => registered['version'] || 1
      }
      source['fixture_model']['source'] = 'build_settings_default' unless
        C.value_of(options, 'sink_model').nil? ||
        C.value_of(options, 'sink_model').to_s.empty?
      source
    end

    def normalize_modules(raw, dimensions = nil, build_settings = nil)
      list = C.value_of(raw, 'modules')
      unless list.is_a?(Array) && !list.empty?
        raise ArgumentError,
              'Recipe modules must be a non-empty array; an empty placeholder is never valid.'
      end
      if list.length > MAX_MODULES
        raise ArgumentError, "Recipe supports at most #{MAX_MODULES} modules."
      end

      result = {}
      list.each_with_index do |item, index|
        entry = normalize_module(item, index, dimensions, build_settings)
        id = entry['id']
        raise ArgumentError, "Duplicate module id #{id.inspect}." if result.key?(id)

        result[id] = entry
      end

      verify_mirror_references!(result)
      result
    end

    def canonical_wall_blind_corner_door_width(raw, index)
      value = C.value_of(raw, 'blind_door_width_mm')
      value = C.value_of(raw, 'blind_door_width') if value.nil?
      return WALL_BLIND_CORNER_DEFAULT_DOOR_WIDTH_MM if value.nil?

      begin
        requested = Float(value)
      rescue ArgumentError, TypeError, RangeError
        raise ArgumentError,
              "Module #{C.value_of(raw, 'id') || index + 1} has an invalid " \
              'wall blind-corner door width.'
      end
      supported = WALL_BLIND_CORNER_SUPPORTED_DOOR_WIDTHS_MM.detect do |width|
        (requested - width).abs <= EPSILON
      end
      return supported unless supported.nil?

      raise ArgumentError,
            "Module #{C.value_of(raw, 'id') || index + 1} wall blind-corner " \
            "door width must be 300 or 400 mm, not #{requested}."
    end

    def base_blind_drawer_door_profile(raw)
      profile = C.value_of(raw, 'blind_profile').to_s
      BASE_BLIND_DRAWER_DOOR_PROFILES.include?(profile) ? profile : nil
    end

    # An explicit profile is the fixed-product identity boundary. Canonicalize
    # it before any width totals, collisions, worktop spans, or persistence so
    # recipe geometry cannot disagree with Builder's realized definition.
    def canonical_base_blind_drawer_door_source(raw, _index = nil)
      profile = base_blind_drawer_door_profile(raw)
      return raw if profile.nil?

      source = C.deep_copy(raw)
      canonical = {
        'level' => 'base',
        'kind' => 'blind_corner',
        'front' => 'blind',
        'width_mm' => 1275.0,
        'height_mm' => 880.0,
        'depth_mm' => 675.0,
        'drawers' => 1,
        'shelves' => profile == BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE ? 1 : 0,
        'blind_profile' => profile,
        'blind_door_width_mm' => 600.0,
        'system_depth_mm' => 600.0,
        'body_depth_mm' => 665.0,
        'rail_depth_mm' => 675.0,
        'clearance_width_mm' => 75.0,
        'shelf_width_mm' => 1229.0,
        'shelf_depth_mm' => 575.0
      }
      canonical.each_pair do |key, value|
        source.delete(key.to_sym)
        source[key] = value
      end
      # A neutral reference profile cannot inherit a retailer/model identity or
      # incompatible custom-row/tall-band state from a hand-edited recipe.
      (BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS + %w[rows occupies_levels]).each do |key|
        source.delete(key)
        source.delete(key.to_sym)
      end
      source
    end

    def canonical_wall_blind_corner_source(raw, index)
      profile = C.value_of(raw, 'blind_profile').to_s
      role_is_wall_blind = C.value_of(raw, 'level').to_s == 'wall' &&
                           C.value_of(raw, 'kind').to_s == 'blind_corner' &&
                           C.value_of(raw, 'front').to_s == 'blind'
      known = [WALL_BLIND_CORNER_PROFILE, WALL_BLIND_CORNER_LEGACY_PROFILE]
      if !profile.empty? && !known.include?(profile)
        if role_is_wall_blind
          raise ArgumentError,
                "Module #{C.value_of(raw, 'id') || index + 1} uses unsupported " \
                "wall blind-corner profile #{profile.inspect}."
        end
        return raw
      end
      return raw if profile.empty?

      unless role_is_wall_blind
        raise ArgumentError,
              "Module #{C.value_of(raw, 'id') || index + 1} profile " \
              "#{profile.inspect} requires a Wall blind_corner module with a blind front."
      end

      source = C.deep_copy(raw)
                  canonical = if profile == WALL_BLIND_CORNER_PROFILE
                    door_width = canonical_wall_blind_corner_door_width(
                      raw, index
                    )
                    raw_span = Float(C.value_of(raw, 'width_mm') || 875.0)
                    raw_projection = Float(
                      C.value_of(raw, 'corner_projection_mm') || 475.0
                    )
                    raw_frame = Float(
                      C.value_of(raw, 'frame_width_mm') || 800.0
                    )
                    aligned_footprint = raw_span >= 875.0 &&
                                        raw_projection >= 475.0 &&
                                        (raw_frame - (raw_span - 75.0)).abs <= 0.001
                    control_span = aligned_footprint ? raw_span : 875.0
                    projection = aligned_footprint ? raw_projection : 475.0
                    unless control_span.finite? && control_span >= 875.0
                      raise ArgumentError,
                            "Module #{C.value_of(raw, 'id') || index + 1} wall blind-corner width must be at least 875 mm."
                    end
                    unless projection.finite? && projection >= 475.0 &&
                           projection < control_span
                      raise ArgumentError,
                            "Module #{C.value_of(raw, 'id') || index + 1} wall blind-corner projection must be at least 475 mm and smaller than its width."
                    end
                    frame_width = control_span - 75.0
                    fixed_cover_width = frame_width -
                                        door_width -
                                        WALL_BLIND_CORNER_REVEAL_MM
                    {
                      'width_mm' => control_span,
                      'height_mm' => 800.0,
                      'depth_mm' => 389.0,
                      'drawers' => 0,
                      'shelves' => 3,
                      'product_model' => WALL_BLIND_CORNER_PRODUCT_MODEL,
                      'blind_profile' => WALL_BLIND_CORNER_PROFILE,
                      'blind_door_width_mm' => door_width,
                      'system_depth_mm' => 370.0,
                      'corner_projection_mm' => projection,
                      'frame_width_mm' => frame_width,
                      'corner_setback_mm' => 75.0,
                      'cover_panel_stock_width_mm' => 620.0,
                      'cover_panel_fixed_width_mm' => fixed_cover_width,
                      'filler_depth_mm' => 85.0 + (projection - 475.0),
                      'fitting_clearance_mm' => 1.0
                    }
                  else
                    {
                      'width_mm' => 880.0,
                      'height_mm' => 800.0,
                      'depth_mm' => 389.0,
                      'drawers' => 0,
                      'shelves' => 3,
                      'product_model' => WALL_BLIND_CORNER_LEGACY_PRODUCT_MODEL,
                      'blind_profile' => WALL_BLIND_CORNER_LEGACY_PROFILE,
                      'blind_door_width_mm' => 400.0,
                      'system_depth_mm' => 370.0,
                      'corner_projection_mm' => 389.0
                    }
                  end
      canonical.each_pair { |key, value| source[key] = value }
      if profile == WALL_BLIND_CORNER_LEGACY_PROFILE
        %w[frame_width_mm corner_setback_mm cover_panel_stock_width_mm
           cover_panel_fixed_width_mm filler_depth_mm fitting_clearance_mm].each do |key|
          source.delete(key)
          source.delete(key.to_sym)
        end
      end
      source
    end

    def normalize_module(raw, index, dimensions = nil, build_settings = nil)
      raise ArgumentError, "modules[#{index}] must be an object." unless raw.is_a?(Hash)

      raw = effective_module_source(raw, build_settings)
      raw = canonical_base_blind_drawer_door_source(raw, index)
      raw = canonical_wall_blind_corner_source(raw, index)
      construction = module_construction(dimensions, build_settings)

      id = C.value_of(raw, 'id').to_s
      raise ArgumentError, "modules[#{index}] is missing an id." if id.empty?

      kind = C.assert_kind!(C.value_of(raw, 'kind'))
      front = C.assert_front!(C.value_of(raw, 'front'))
      fixed_fridge = %w[
        freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595
      ].include?(front)
      fixed_fridge_spec = C.fixed_fridge_spec_for_front(front)
      fixed_cooker = front == 'freestanding_cooker_600'
      fixed_washing_machine =
        front == 'freestanding_washing_machine_600'
      fixed_wall_hood = front == 'wall_mounted_hood_598'
      fixed_bar_fridge = front == 'under_counter_fridge'
      if fixed_fridge && kind != 'refrigeration'
        raise ArgumentError,
              "Module #{id} uses #{front} but has kind #{kind}; " \
              'the fixed refrigerator must use kind refrigeration.'
      end
      if fixed_cooker && kind != 'oven'
        raise ArgumentError,
              "Module #{id} uses freestanding_cooker_600 but has kind #{kind}; " \
              'the fixed cooker must use kind oven.'
      end
      if fixed_washing_machine && kind != 'laundry'
        raise ArgumentError,
              "Module #{id} uses freestanding_washing_machine_600 but has kind #{kind}; " \
              'the fixed washing machine must use kind laundry.'
      end
      if fixed_wall_hood && kind != 'hood'
        raise ArgumentError,
              "Module #{id} uses wall_mounted_hood_598 but has kind #{kind}; " \
              'the fixed wall appliance must use kind hood.'
      end
      if fixed_bar_fridge && kind != 'refrigeration'
        raise ArgumentError,
              "Module #{id} uses under_counter_fridge but has kind #{kind}; " \
              'the built-in bar fridge must use kind refrigeration.'
      end
      # The freestanding product stands on the floor even if an old or hand-
      # authored payload labels it base. Canonicalizing before run assignment
      # makes it reserve the wall band at every LayoutRecipe ingress.
      requested_level = if fixed_fridge
                          'tall'
                        elsif fixed_cooker
                          'base'
                        elsif fixed_washing_machine
                          'base'
                        elsif fixed_wall_hood
                          'wall'
                        elsif fixed_bar_fridge
                          'base'
                        else
                          C.value_of(raw, 'level')
                        end
      level = C.assert_module_level!(kind, requested_level)
      C.assert_front_compatibility!(front, kind, level, "Module #{id}")

      entry = {
        'id' => id,
        'run_id' => require_string(raw, 'run_id', "module #{id}"),
        'level' => level,
        'kind' => kind,
        'front' => front,
        # PLANNING width, not appliance width: either freestanding fridge
        # reserves C::FRIDGE_AIR_GAP_MM of ventilation clearance on each side
        # and the builder centres the physical appliance inside that slot.
        'width_mm' => (fixed_fridge ?
                       (fixed_fridge_spec['appliance_width_mm'].to_f +
                        2.0 * C::FRIDGE_AIR_GAP_MM) :
                       (fixed_cooker || fixed_washing_machine ||
                       fixed_bar_fridge ||
                       fixed_wall_hood) ? 600.0 :
          positive_number(raw, 'width_mm', "module #{id}")),
        'height_mm' => fixed_fridge ? fixed_fridge_spec['height_mm'] :
          (fixed_wall_hood ? 630.0 :
          (fixed_cooker ? 900.0 : (fixed_washing_machine ? 850.0 :
           (fixed_bar_fridge ?
             [positive_number(raw, 'height_mm', "module #{id}"), 820.0].max :
             positive_number(raw, 'height_mm', "module #{id}"))))),
        'depth_mm' => fixed_fridge ? fixed_fridge_spec['depth_mm'] :
          (fixed_wall_hood ? 471.0 :
          (fixed_cooker ? 600.0 : (fixed_washing_machine ? 659.0 :
           (fixed_bar_fridge ?
             [positive_number(raw, 'depth_mm', "module #{id}"),
              580.0 + construction[:front]].max :
             positive_number(raw, 'depth_mm', "module #{id}"))))),
        'drawers' => (fixed_fridge || fixed_cooker || fixed_washing_machine ||
                      fixed_wall_hood || fixed_bar_fridge) ? 0 :
          (C.value_of(raw, 'drawers').nil? ?
            (%w[drawers pantry].include?(front) ? 3 :
              (%w[oven_housing oven_micro].include?(front) ? 2 : 0)) :
            non_negative_integer(raw, 'drawers', "module #{id}")),
        'shelves' => (fixed_fridge || fixed_cooker || fixed_washing_machine ||
                      fixed_wall_hood || fixed_bar_fridge) ? 0 :
        non_negative_integer(raw, 'shelves', "module #{id}")
      }

      raw_drawer_profile = C.value_of(raw, 'drawer_profile')
      # A dialog can change a drawer card into a door/display card while
      # leaving the old metadata on the module. Drawer proportions have no
      # meaning for those fronts, so discard that stale field at the recipe
      # boundary instead of rejecting an otherwise valid edit.
      if !raw_drawer_profile.nil? && %w[drawers pantry].include?(front)
        drawer_profile = raw_drawer_profile.to_s.strip
        drawer_profile = DRAWER_PROFILE_25_25_50 if
          %w[25/25/50 25-25-50].include?(drawer_profile)
        unless DRAWER_PROFILES.include?(drawer_profile)
          raise ArgumentError,
                "Module #{id} has an unknown drawer profile #{drawer_profile.inspect}."
        end
        required_count = DRAWER_PROFILE_COUNTS[drawer_profile]
        if required_count &&
           (front != 'drawers' || entry['drawers'] != required_count)
          count_label = required_count == 3 ? 'three' : required_count.to_s
          raise ArgumentError,
                "Module #{id} #{drawer_profile_label(drawer_profile)} drawer profile " \
                "requires exactly #{count_label} drawer fronts."
        end
        entry['drawer_profile'] = drawer_profile
      end

      canonicalize_fixed_storage_counts!(entry)
      validate_builder_storage_counts!(entry)
      validate_drawer_front_geometry!(entry, construction)
      validate_basic_carcass_envelope!(entry, construction)

      profile = C.value_of(raw, 'corner_profile')
      unless profile.nil?
        side = profile.to_s == 'square_wall_600_v1' ? 600.0 : 900.0
        correct_level = profile.to_s == 'square_wall_600_v1' ? 'wall' : 'base'
        unless %w[square_wall_600_v1 square_base_900_v1].include?(profile.to_s) &&
               level == correct_level && kind == 'corner' &&
               (entry['width_mm'] - side).abs <= EPSILON &&
               (entry['depth_mm'] - side - construction[:front]).abs <= EPSILON
          raise ArgumentError, "Module #{id} has an invalid shared square-corner profile."
        end
        entry['corner_profile'] = profile.to_s
      end
      overhead = C.value_of(raw, 'overhead_storage')
      unless overhead.nil?
        unless overhead.is_a?(Hash) && level == 'tall' && %w[refrigeration pantry storage].include?(kind)
          raise ArgumentError, "Module #{id} overhead storage requires a tall cabinet."
        end
        overhead_height = positive_number(overhead, 'height_mm', "module #{id} overhead")
        overhead_depth = positive_number(overhead, 'depth_mm', "module #{id} overhead")
        rear_clearance = C.value_of(overhead, 'rear_clearance_mm')
        rear_clearance = rear_clearance.nil? ? 0.0 : Float(rear_clearance)
        unless overhead_height >= 3.0 * construction[:panel] && overhead_height <= 900.0 &&
               rear_clearance.finite? && rear_clearance >= 0.0 &&
               overhead_depth > 2.0 * construction[:front] && overhead_depth + rear_clearance <= entry['depth_mm'] &&
               entry['height_mm'] + overhead_height <= MAX_LAYOUT_LENGTH_MM
          raise ArgumentError, "Module #{id} overhead storage does not fit its tall cabinet."
        end
        if kind == 'refrigeration' &&
           (front != 'fridge_freezer' || (entry['width_mm'] - 2.0 * construction[:panel]) * rear_clearance < 20_000.0)
          raise ArgumentError, "Module #{id} refrigerator overhead must retain at least 200 cm2 of rear ventilation above an integrated housing."
        end
        entry['overhead_storage'] = { 'height_mm' => overhead_height, 'depth_mm' => overhead_depth,
                                      'rear_clearance_mm' => rear_clearance }
      end

      if front == 'blind'
        minimum_width = entry['depth_mm'] + C::BLIND_FILLER_SPACE_MM +
                        C::BLIND_MIN_DOOR_WIDTH_MM
        if entry['width_mm'] + EPSILON < minimum_width
          raise ArgumentError,
                "Module #{id} blind-corner envelope needs at least " \
                "#{minimum_width.round(2)} mm width at this cabinet depth."
        end
      end

      if front == 'pantry'
        if entry['width_mm'] + EPSILON < C::PANTRY_FRONT_MIN_WIDTH_MM
          raise ArgumentError,
                "Module #{id} pantry front needs a cabinet at least " \
                "#{C::PANTRY_FRONT_MIN_WIDTH_MM.round} mm wide."
        end
        body_height = entry['height_mm'] - construction[:plinth]
        if body_height + EPSILON < C::PANTRY_FRONT_MIN_BODY_HEIGHT_MM
          raise ArgumentError,
                "Module #{id} pantry front leaves #{body_height} mm of carcass " \
                'body; it needs at least 900 mm.'
        end
      end

      if front == 'pantry_pullout'
        unless level == 'tall' && %w[storage pantry].include?(kind)
          raise ArgumentError,
                "Module #{id} may use pantry_pullout only as a tall storage cabinet."
        end
        unless entry['width_mm'] >= 150.0 - EPSILON &&
               entry['width_mm'] <= 600.0 + EPSILON
          raise ArgumentError,
                "Module #{id} full-height pull-out pantry needs a 150-600 mm host width."
        end
        body_height = entry['height_mm'] - construction[:plinth]
        unless body_height >= 900.0 - EPSILON && body_height <= 2300.0 + EPSILON
          raise ArgumentError,
                "Module #{id} full-height pull-out pantry leaves #{body_height} mm " \
                'of carcass body; it needs 900-2300 mm.'
        end
        clear_depth = entry['depth_mm'] - (2.0 * construction[:front]) -
                      construction[:back]
        if clear_depth + EPSILON < 500.0
          raise ArgumentError,
                "Module #{id} full-height pull-out pantry leaves #{clear_depth} mm " \
                'of clear internal depth; it needs at least 500 mm.'
        end
        clear_width = entry['width_mm'] - 2.0 * construction[:panel]
        if clear_width <= 80.0 + EPSILON
          raise ArgumentError,
                "Module #{id} side panels leave too little clear width for the " \
                'pull-out pantry carrier.'
        end
      end

      if front == 'oven_micro'
        unless level == 'tall' && kind == 'oven'
          raise ArgumentError,
                "Module #{id} may use oven_micro only as a tall oven housing."
        end
        unless entry['width_mm'] >= 596.0 - EPSILON &&
               entry['width_mm'] <= 604.0 + EPSILON
          raise ArgumentError,
                "Module #{id} oven/microwave stack needs a nominal 600 mm cabinet."
        end
        frame_depth = entry['depth_mm'] - construction[:front]
        if frame_depth + EPSILON < 570.0
          raise ArgumentError,
                "Module #{id} oven/microwave stack leaves #{frame_depth} mm of " \
                'carcass depth; it needs at least 570 mm.'
        end
        clear_width = entry['width_mm'] - 2.0 * construction[:panel]
        if clear_width + EPSILON < 557.0
          raise ArgumentError,
                "Module #{id} oven/microwave stack leaves #{clear_width} mm of " \
                'clear opening width; it needs at least 557 mm.'
        end
        frame_height = entry['height_mm'] - construction[:plinth]
        if frame_height + EPSILON < 1747.0
          raise ArgumentError,
                "Module #{id} oven/microwave stack leaves #{frame_height} mm of " \
                'carcass body height; it needs at least 1747 mm.'
        end
      end

      # Standalone and native right-click menus share the same cabinet
      # settings. Keep explicit per-module hinge and door-layout overrides in
      # the managed recipe so choosing them does not disappear at normalize or
      # reflow boundaries. Builder still supplies its normal defaults when a
      # key is absent.
      unless fixed_fridge || fixed_cooker || fixed_washing_machine ||
             fixed_wall_hood
        hinge = C.value_of(raw, 'hinge')
        unless hinge.nil?
          hinge = hinge.to_s
          unless %w[left right].include?(hinge)
            raise ArgumentError,
                  "Module #{id} hinge must be left or right."
          end
          entry['hinge'] = hinge
        end
        unless fixed_bar_fridge
          doors = C.value_of(raw, 'doors')
          unless doors.nil?
            doors = doors.to_s
            unless %w[auto single double].include?(doors)
              raise ArgumentError,
                    "Module #{id} doors must be auto, single or double."
            end
            entry['doors'] = doors
          end
        end
      end

      # Automatic multi-run planning may absorb an otherwise interior scribe
      # into a storage cabinet. Keep only the custom tail above the widest
      # supported base size as a bounded reserve: a later construction-depth
      # change may consume it before asking the user to resize real cabinets.
      residual_buffer = C.value_of(raw, 'planner_residual_buffer_mm')
      unless residual_buffer.nil?
        residual_buffer = positive_number(
          raw, 'planner_residual_buffer_mm', "module #{id}"
        )
        unless level == 'base' && kind == 'storage'
          raise ArgumentError,
                "Module #{id} planner_residual_buffer_mm belongs only to base storage."
        end
        minimum_base = Float(C::SMALLEST_WIDTH_BY_LEVEL['base'])
        if residual_buffer > entry['width_mm'] - minimum_base + EPSILON
          raise ArgumentError,
                "Module #{id} planner_residual_buffer_mm must leave at least " \
                "#{minimum_base.round} mm of base cabinet width."
        end
        entry['planner_residual_buffer_mm'] = residual_buffer
      end

      # Viewer organization metadata has no geometric effect, but it belongs in
      # the normalized recipe so rename/lock/hide survive Configurator saves and
      # undo. False flags are intentionally omitted; absence is the canonical
      # unlocked/visible state and keeps older recipes byte-for-byte familiar.
      label = C.value_of(raw, 'label')
      unless label.nil?
        label = label.to_s.strip
        raise ArgumentError, "Module #{id} label is too long (maximum 80 characters)." if label.length > 80
        entry['label'] = label unless label.empty?
      end
      %w[locked hidden].each do |key|
        value = C.value_of(raw, key)
        next if value.nil? || value == false
        unless value == true
          raise ArgumentError, "Module #{id} #{key} must be true or false."
        end
        entry[key] = true
      end

      # The viewer may override the shared Finish-panel opening amount for one
      # cabinet. Keep explicit zeroes: `Close selected` must win even when the
      # kitchen-wide opening slider is nonzero.
      opening = C.value_of(raw, 'open')
      unless opening.nil?
        begin
          opening = Float(opening)
        rescue TypeError, ArgumentError, RangeError
          raise ArgumentError, "Module #{id} open must be numeric."
        end
        unless opening >= 0.0 && opening <= 100.0
          raise ArgumentError, "Module #{id} open must be between 0 and 100."
        end
        entry['open'] = opening
      end

      finishing = C.value_of(raw, 'finishing_parts')
      unless finishing.nil?
        entry['finishing_parts'] = normalize_finishing_parts(
          finishing, entry, dimensions, "module #{id}"
        )
      end

      rows = C.value_of(raw, 'rows')
      unless rows.nil?
        unless %w[custom display].include?(front)
          raise ArgumentError,
                "Module #{id} may carry rows only with a custom or display front."
        end
        raise ArgumentError, "Module #{id} rows must be an array." unless rows.is_a?(Array)
        if rows.empty?
          raise ArgumentError, "Module #{id} rows must contain at least one section."
        end
        if rows.length > MAX_ROWS_PER_MODULE
          raise ArgumentError,
                "Module #{id} supports at most #{MAX_ROWS_PER_MODULE} custom rows."
        end

        entry['rows'] = rows.each_with_index.map do |row, row_index|
          unless row.is_a?(Hash)
            raise ArgumentError, "Module #{id} row #{row_index + 1} must be an object."
          end
          row_type = C.value_of(row, 'type').to_s
          unless %w[door drawer open oven].include?(row_type)
            raise ArgumentError,
                  "Module #{id} row #{row_index + 1} has unknown type #{row_type.inspect}."
          end
          begin
            height = Float(C.value_of(row, 'height'))
          rescue ArgumentError, TypeError, RangeError
            raise ArgumentError,
                  "Module #{id} row #{row_index + 1} needs a numeric height."
          end
          minimum_height = row_type == 'oven' ? 180.0 : 50.0
          if !height.finite? || height < minimum_height ||
             height > MAX_LAYOUT_LENGTH_MM
            raise ArgumentError,
                  "Module #{id} row #{row_index + 1} must be between " \
                  "#{minimum_height.round} and " \
                  "#{MAX_LAYOUT_LENGTH_MM.round} mm high."
          end
          normalized_row = { 'type' => row_type, 'height' => height }
          shelves = C.value_of(row, 'shelves')
          unless shelves.nil?
            shelves = bounded_non_negative_integer(
              shelves, "Module #{id} row #{row_index + 1} shelves"
            )
            if shelves > MAX_CABINET_SHELVES
              raise ArgumentError,
                    "Module #{id} row #{row_index + 1} supports at most " \
                    "#{MAX_CABINET_SHELVES} shelves; Builder would otherwise clamp it."
            end
            normalized_row['shelves'] = shelves
          end
          style = C.value_of(row, 'style').to_s
          if style.length > 80
            raise ArgumentError,
                  "Module #{id} row #{row_index + 1} style is too long (maximum 80 characters)."
          end
          normalized_row['style'] = style unless style.empty?
          normalized_row
        end
        if dimensions.is_a?(Hash)
          plinth = level == 'wall' ? 0.0 :
            (C.value_of(dimensions, 'plinth_height_mm') || 0.0).to_f
          expected = entry['height_mm'] - plinth
          total = entry['rows'].inject(0.0) { |sum, row| sum + row['height'] }
          if expected <= 0.0 || (total - expected).abs > EPSILON
            raise ArgumentError,
                  "Module #{id} custom rows total #{total} mm but its front body is " \
                  "#{expected} mm high."
          end
        end
      end

      if level == 'tall'
        occupies = C.value_of(raw, 'occupies_levels')
        if fixed_fridge
          occupies = C.tall_occupies_levels.dup
        elsif !(occupies.is_a?(Array) &&
                occupies.map(&:to_s).sort == C.tall_occupies_levels.sort)
          raise ArgumentError,
                "Tall module #{id} must declare occupies_levels " \
                "#{C.tall_occupies_levels.inspect}; it consumes the base band and " \
                'reserves the wall band.'
        end
        entry['occupies_levels'] = occupies.map(&:to_s)
      end

      %w[handedness mirrors_base_module_id].each do |key|
        value = C.value_of(raw, key)
        entry[key] = value.nil? ? nil : value.to_s
      end

      # Preserve explicit blind-corner product profiles through JSON
      # normalization. This includes the wall family's separate body-depth and
      # perpendicular-projection datums; collapsing those fields recreates the
      # corner misalignment during save/load or reflow.
      if kind == 'blind_corner'
        %w[product_model blind_profile].each do |key|
          value = C.value_of(raw, key)
          entry[key] = value.to_s unless value.nil? || value.to_s.empty?
        end
        %w[blind_door_width_mm system_depth_mm body_depth_mm rail_depth_mm
           clearance_width_mm shelf_width_mm shelf_depth_mm
           corner_projection_mm frame_width_mm corner_setback_mm
           cover_panel_stock_width_mm cover_panel_fixed_width_mm
           filler_depth_mm fitting_clearance_mm].each do |key|
          value = C.value_of(raw, key)
          next if value.nil?

          begin
            value = Float(value)
          rescue ArgumentError, TypeError, RangeError
            raise ArgumentError, "Module #{id} #{key} must be numeric."
          end
          unless value.finite? && value > 0.0 && value <= MAX_LAYOUT_LENGTH_MM
            raise ArgumentError,
                  "Module #{id} #{key} must be positive and no more than " \
                  "#{MAX_LAYOUT_LENGTH_MM.round} mm."
          end

          entry[key] = value
        end
      end

      %w[appliance_model fixture_model cooktop_model hood_model waste_model].each do |key|
        reference = C.value_of(raw, key)
        next if reference.nil?
        next if fixed_bar_fridge
        next if fixed_wall_hood
        next if fixed_washing_machine
        if fixed_cooker &&
           %w[appliance_model fixture_model hood_model waste_model].include?(key)
          next
        end

        if fixed_cooker && key == 'cooktop_model'
          raise ArgumentError,
                "Module #{id} is a complete freestanding cooker and cannot carry a cooktop_model."
        end

        model_id = C.value_of(reference, 'id')
        registered = C.assert_model!(model_id)
        role = registered['role'].to_s
        expected_role = if key == 'cooktop_model'
                          'hob'
                        elsif key == 'hood_model'
                          'hood'
                        elsif key == 'waste_model'
                          'waste'
                        else
                          kind
                        end
        if !role.empty? && role != expected_role
          raise ArgumentError,
                "Module #{id} is kind #{kind} but references model #{model_id} " \
                "whose role is #{role}."
        end
        if key == 'fixture_model'
          unless level == 'base' && kind == 'sink' &&
                 %w[door drawers custom under_sink_waste_sorting_600].include?(entry['front'])
            raise ArgumentError,
                  "Module #{id} may carry a fixture_model only on an eligible sink base."
          end

          requirement = registered['cabinet_requirement_mm'] || {}
          minimum_width = requirement['min_width']
          minimum_depth = requirement['min_depth']
          if minimum_width && entry['width_mm'] + EPSILON < Float(minimum_width)
            raise ArgumentError,
                  "Module #{id} is #{entry['width_mm']} mm wide but sink #{model_id} " \
                  "requires at least #{minimum_width} mm."
          end
          if minimum_depth && entry['depth_mm'] + EPSILON < Float(minimum_depth)
            raise ArgumentError,
                  "Module #{id} is #{entry['depth_mm']} mm deep but sink #{model_id} " \
                  "requires at least #{minimum_depth} mm overall."
          end
        elsif key == 'cooktop_model'
          unless level == 'base' && !%w[corner blind_corner filler panel plinth].include?(kind)
            raise ArgumentError,
                  "Module #{id} may carry a cooktop_model only on an eligible base cabinet."
          end

          requirement = registered['cabinet_requirement_mm'] || {}
          required_width = requirement['required_width']
          minimum_width = requirement['min_width']
          width_tolerance = Float(requirement['width_tolerance'] || EPSILON)
          minimum_depth = requirement['min_depth']
          if required_width &&
             (entry['width_mm'] - Float(required_width)).abs > width_tolerance
            raise ArgumentError,
                  "Module #{id} is #{entry['width_mm']} mm wide but cooktop #{model_id} " \
                  "requires exactly #{required_width} mm."
          end
          if minimum_width &&
             entry['width_mm'] + width_tolerance < Float(minimum_width)
            raise ArgumentError,
                  "Module #{id} is #{entry['width_mm']} mm wide but cooktop #{model_id} " \
                  "requires at least #{minimum_width} mm."
          end
          if minimum_depth &&
             entry['depth_mm'] + EPSILON < Float(minimum_depth)
            raise ArgumentError,
                  "Module #{id} is #{entry['depth_mm']} mm deep but cooktop #{model_id} " \
                  "requires at least #{minimum_depth} mm overall."
          end
          minimum_clear_width = requirement['min_clear_width']
          if minimum_clear_width
            clear_width = entry['width_mm'] - 2.0 * construction[:panel]
            clear_tolerance =
              Float(requirement['clear_width_tolerance'] || EPSILON)
            if clear_width + clear_tolerance < Float(minimum_clear_width)
              raise ArgumentError,
                    "Module #{id} leaves only #{clear_width} mm below the worktop, " \
                    "but cooktop #{model_id} needs at least " \
                    "#{minimum_clear_width} mm of clear width."
            end
          end
        elsif key == 'hood_model'
          unless level == 'wall' && %w[storage pantry open_shelf wine].include?(kind)
            raise ArgumentError,
                  "Module #{id} may carry a hood_model only on an eligible wall cabinet."
          end

          requirement = registered['cabinet_requirement_mm'] || {}
          required_width = requirement['required_width']
          minimum_width = requirement['min_width']
          width_tolerance = Float(requirement['width_tolerance'] || EPSILON)
          minimum_height = requirement['min_height']
          minimum_depth = requirement['min_depth']
          if required_width &&
             (entry['width_mm'] - Float(required_width)).abs > width_tolerance
            raise ArgumentError,
                  "Module #{id} is #{entry['width_mm']} mm wide but hood #{model_id} " \
                  "requires exactly #{required_width} mm."
          end
          if minimum_width &&
             entry['width_mm'] + width_tolerance < Float(minimum_width)
            raise ArgumentError,
                  "Module #{id} is #{entry['width_mm']} mm wide but hood #{model_id} " \
                  "requires at least #{minimum_width} mm."
          end
          if minimum_height && entry['height_mm'] < Float(minimum_height)
            raise ArgumentError,
                  "Module #{id} is #{entry['height_mm']} mm high but hood #{model_id} " \
                  "requires at least #{minimum_height} mm."
          end
          if minimum_depth && entry['depth_mm'] < Float(minimum_depth)
            raise ArgumentError,
                  "Module #{id} is #{entry['depth_mm']} mm deep but hood #{model_id} " \
                  "requires at least #{minimum_depth} mm."
          end
          clear_width = entry['width_mm'] - 2.0 * construction[:panel]
          minimum_clear_width = requirement['min_clear_width']
          if minimum_clear_width &&
             clear_width + EPSILON < Float(minimum_clear_width)
            raise ArgumentError,
                  "Module #{id} leaves only #{clear_width} mm inside its side panels, " \
                  "but hood #{model_id} needs #{minimum_clear_width} mm of clear body width."
          end
          frame_depth = entry['depth_mm'] - construction[:front]
          required_frame_depth = requirement['frame_depth']
          if required_frame_depth &&
             frame_depth + EPSILON < Float(required_frame_depth)
            raise ArgumentError,
                  "Module #{id} leaves only #{frame_depth} mm of hood carcass depth, " \
                  "but #{model_id} needs at least #{required_frame_depth} mm."
          end
          clear_depth = frame_depth - construction[:back]
          minimum_clear_depth = requirement['min_clear_depth']
          if minimum_clear_depth &&
             clear_depth + EPSILON < Float(minimum_clear_depth)
            raise ArgumentError,
                  "Module #{id} leaves only #{clear_depth} mm inside its back panel, " \
                  "but hood #{model_id} needs #{minimum_clear_depth} mm of clear housing depth."
          end
          body_before_top = requirement['body_height_before_top_panel']
          if body_before_top
            physical_height = Float(body_before_top) + construction[:panel]
            if entry['height_mm'] + EPSILON < physical_height
              raise ArgumentError,
                    "Module #{id} is #{entry['height_mm']} mm high but its configured " \
                    "top panel makes hood #{model_id} require at least " \
                    "#{physical_height} mm."
            end
          end
          required_height = requirement['required_height']
          if required_height && (entry['height_mm'] - Float(required_height)).abs > EPSILON
            raise ArgumentError,
                  "Module #{id} must be #{required_height} mm high for hood #{model_id}."
          end
        elsif key == 'appliance_model' && role == 'refrigeration'
          unless level == 'tall' && kind == 'refrigeration' &&
                 entry['front'] == 'fridge_freezer'
            raise ArgumentError,
                  "Module #{id} may carry refrigerator #{model_id} only in " \
                  'a tall fridge/freezer housing.'
          end

          requirement = registered['cabinet_requirement_mm'] || {}
          required_width = requirement['required_width']
          minimum_width = requirement['min_width']
          width_tolerance = Float(requirement['width_tolerance'] || EPSILON)
          minimum_height = requirement['min_height']
          minimum_depth = requirement['min_depth']
          if required_width &&
             (entry['width_mm'] - Float(required_width)).abs > width_tolerance
            raise ArgumentError,
                  "Module #{id} must be #{required_width} mm wide for " \
                  "refrigerator #{model_id}."
          end
          if minimum_width &&
             entry['width_mm'] + width_tolerance < Float(minimum_width)
            raise ArgumentError,
                  "Module #{id} is #{entry['width_mm']} mm wide but " \
                  "refrigerator #{model_id} needs at least #{minimum_width} mm."
          end
          if minimum_height && entry['height_mm'] < Float(minimum_height)
            raise ArgumentError,
                  "Module #{id} is #{entry['height_mm']} mm high but " \
                  "refrigerator #{model_id} needs at least #{minimum_height} mm."
          end
          if minimum_depth && entry['depth_mm'] < Float(minimum_depth)
            raise ArgumentError,
                  "Module #{id} is #{entry['depth_mm']} mm deep but " \
                  "refrigerator #{model_id} needs at least #{minimum_depth} mm overall."
          end
          dims = dimensions.is_a?(Hash) ? dimensions : {}
          carcass_thickness = Float(C.value_of(dims, 'carcass_thickness_mm') || 18.0)
          front_thickness = Float(C.value_of(dims, 'front_thickness_mm') || 19.0)
          plinth_height = Float(C.value_of(dims, 'plinth_height_mm') || 80.0)
          frame_depth = requirement['frame_depth']
          if frame_depth &&
             entry['depth_mm'] - front_thickness + EPSILON < Float(frame_depth)
            raise ArgumentError,
                  "Module #{id} leaves only " \
                  "#{entry['depth_mm'] - front_thickness} mm of carcass depth, but " \
                  "refrigerator #{model_id} needs at least #{frame_depth} mm."
          end
          minimum_cavity = requirement['min_cavity_height']
          support_shelf = Float(requirement['support_shelf_height'] || 0.0)
          cavity_height = entry['height_mm'] - plinth_height -
                          carcass_thickness - support_shelf
          if minimum_cavity && cavity_height + EPSILON < Float(minimum_cavity)
            raise ArgumentError,
                  "Module #{id} leaves only #{cavity_height} mm of clear refrigerator " \
                  "cavity, but #{model_id} needs at least #{minimum_cavity} mm."
          end
          minimum_side = requirement['min_side_clearance']
          appliance = registered['appliance_envelope_mm'] || {}
          appliance_width = appliance['width']
          if minimum_side && appliance_width
            clear_width = entry['width_mm'] - (2.0 * carcass_thickness)
            side_clearance = (clear_width - Float(appliance_width)) / 2.0
            if side_clearance + EPSILON < Float(minimum_side)
              raise ArgumentError,
                    "Module #{id} leaves only #{side_clearance} mm beside refrigerator " \
                    "#{model_id}, which needs at least #{minimum_side} mm per side."
            end
          end
          minimum_shelf_width = requirement['min_ventilated_shelf_width']
          if minimum_shelf_width
            clear_width = entry['width_mm'] - (2.0 * carcass_thickness)
            if clear_width + EPSILON < Float(minimum_shelf_width)
              raise ArgumentError,
                    "Module #{id} leaves only #{clear_width} mm for the refrigerator's " \
                    "ventilated support shelf, but #{model_id} needs at least " \
                    "#{minimum_shelf_width} mm."
            end
          end
          minimum_vented_plinth = requirement['min_vented_plinth_height']
          open_base = %w[legs metal island_base].include?(construction[:base])
          if minimum_vented_plinth && !open_base &&
             plinth_height + EPSILON < Float(minimum_vented_plinth)
            raise ArgumentError,
                  "Module #{id} has a #{plinth_height} mm solid plinth, but " \
                  "refrigerator #{model_id} needs at least " \
                  "#{minimum_vented_plinth} mm for its intake grille."
          end
        elsif key == 'appliance_model' && role == 'oven'
          allowed_fronts = if registered['id'] == 'built_in_combi_microwave_595'
                             %w[oven_housing]
                           else
                             %w[oven_housing oven_micro]
                           end
          unless %w[base tall].include?(level) && kind == 'oven' &&
                 allowed_fronts.include?(entry['front'])
            raise ArgumentError,
                  "Module #{id} may carry oven appliance #{model_id} only in " \
                  'a compatible base or tall oven housing.'
          end

          requirement = registered['cabinet_requirement_mm'] || {}
          required_width = requirement['required_width']
          minimum_width = requirement['min_width']
          width_tolerance = Float(requirement['width_tolerance'] || EPSILON)
          minimum_height = requirement['min_height']
          minimum_depth = requirement['min_depth']
          if required_width &&
             (entry['width_mm'] - Float(required_width)).abs > width_tolerance
            raise ArgumentError,
                  "Module #{id} must be exactly #{required_width} mm wide for " \
                  "oven appliance #{model_id}."
          end
          if minimum_width &&
             entry['width_mm'] + width_tolerance < Float(minimum_width)
            raise ArgumentError,
                  "Module #{id} is #{entry['width_mm']} mm wide but oven appliance " \
                  "#{model_id} needs at least #{minimum_width} mm."
          end
          if minimum_height && entry['height_mm'] < Float(minimum_height)
            raise ArgumentError,
                  "Module #{id} is #{entry['height_mm']} mm high but oven appliance " \
                  "#{model_id} needs at least #{minimum_height} mm."
          end
          if minimum_depth && entry['depth_mm'] < Float(minimum_depth)
            raise ArgumentError,
                  "Module #{id} is #{entry['depth_mm']} mm deep but oven appliance " \
                  "#{model_id} needs at least #{minimum_depth} mm overall."
          end
          frame_depth = entry['depth_mm'] - construction[:front]
          required_frame_depth = requirement['frame_depth']
          if required_frame_depth &&
             frame_depth + EPSILON < Float(required_frame_depth)
            raise ArgumentError,
                  "Module #{id} leaves only #{frame_depth} mm of oven carcass depth, " \
                  "but #{model_id} needs at least #{required_frame_depth} mm."
          end
          clear_width = entry['width_mm'] - 2.0 * construction[:panel]
          minimum_clear_width = requirement['min_clear_width']
          if minimum_clear_width &&
             clear_width + EPSILON < Float(minimum_clear_width)
            raise ArgumentError,
                  "Module #{id} leaves only #{clear_width} mm of oven opening width, " \
                  "but #{model_id} needs at least #{minimum_clear_width} mm."
          end

          frame_thickness = construction[:reveal] * 2.0
          frame_thickness = 2.0 if frame_thickness < 2.0
          frame_thickness = 8.0 if frame_thickness > 8.0
          frame_height = entry['height_mm'] - construction[:plinth]
          cooktop = C.value_of(raw, 'cooktop_model')
          cooktop_id = C.value_of(cooktop, 'id') if cooktop.is_a?(Hash)
          cooktop_product = cooktop_id.nil? ? nil : C.resolve_model(cooktop_id)
          cooktop_requirement = cooktop_product &&
                                cooktop_product['cabinet_requirement_mm']
          mounting_plane = cooktop_requirement &&
                           cooktop_requirement['mounting_plane_height']
          cooktop_drop = 0.0
          if mounting_plane
            cooktop_drop = Float(mounting_plane) - construction[:worktop] - 0.1
            cooktop_drop = 0.0 if cooktop_drop < 0.0
            cooktop_drop += construction[:cooktop_gap]
          end
          if level == 'base'
            if requirement['tall_clear_height']
              minimum_frame_height = 120.0 +
                                     Float(requirement['base_face_height']) +
                                     frame_thickness + cooktop_drop
              if frame_height + EPSILON < minimum_frame_height
                raise ArgumentError,
                      "Module #{id} leaves only #{frame_height} mm of oven body height, " \
                      "but #{model_id} needs at least #{minimum_frame_height} mm with " \
                      'the selected cooktop clearance.'
              end
            else
              drawer_height = 200.0 - cooktop_drop
              if drawer_height + EPSILON < 120.0
                raise ArgumentError,
                      "Module #{id} leaves only #{drawer_height} mm for the drawer below " \
                      "#{model_id}; the selected cooktop needs too much clearance."
              end
              minimum_frame_height = 200.0 + frame_thickness +
                                     Float(requirement['base_face_height'] || 595.0)
              if frame_height + EPSILON < minimum_frame_height
                raise ArgumentError,
                      "Module #{id} leaves only #{frame_height} mm of oven body height, " \
                      "but #{model_id} needs at least #{minimum_frame_height} mm."
              end
            end
          else
            minimum_frame_height = if requirement['tall_clear_height']
                                     600.0 +
                                       Float(requirement['tall_clear_height']) +
                                       frame_thickness + 150.0
                                   else
                                     600.0 +
                                       Float(requirement['tall_cavity_height'] || 599.0) +
                                       150.0
                                   end
            if frame_height + EPSILON < minimum_frame_height
              raise ArgumentError,
                    "Module #{id} leaves only #{frame_height} mm of tall oven body " \
                    "height, but #{model_id} needs at least #{minimum_frame_height} mm."
            end
          end
        elsif key == 'appliance_model' && role == 'dishwasher'
          unless level == 'base' && kind == 'dishwasher' &&
                 entry['front'] == 'built_in_dishwasher_598'
            raise ArgumentError,
                  "Module #{id} may carry dishwasher #{model_id} only as the " \
                  'fully integrated base-module front.'
          end

          requirement = registered['cabinet_requirement_mm'] || {}
          required_width = requirement['required_width']
          width_tolerance = Float(requirement['width_tolerance'] || EPSILON)
          minimum_height = requirement['min_height']
          minimum_depth = requirement['min_depth']
          if required_width &&
             (entry['width_mm'] - Float(required_width)).abs > width_tolerance
            raise ArgumentError,
                  "Module #{id} must be exactly #{required_width} mm wide for " \
                  "dishwasher #{model_id}."
          end
          if minimum_height && entry['height_mm'] < Float(minimum_height)
            raise ArgumentError,
                  "Module #{id} is #{entry['height_mm']} mm high but dishwasher " \
                  "#{model_id} needs at least #{minimum_height} mm."
          end
          if minimum_depth && entry['depth_mm'] < Float(minimum_depth)
            raise ArgumentError,
                  "Module #{id} is #{entry['depth_mm']} mm deep but dishwasher " \
                  "#{model_id} needs at least #{minimum_depth} mm overall."
          end
          required_frame_depth = requirement['frame_depth']
          frame_depth = entry['depth_mm'] - construction[:front]
          frame_tolerance =
            Float(requirement['frame_depth_tolerance'] || EPSILON)
          if required_frame_depth &&
             frame_depth + frame_tolerance < Float(required_frame_depth)
            raise ArgumentError,
                  "Module #{id} leaves only #{frame_depth} mm of dishwasher opening " \
                  "depth, but #{model_id} needs at least #{required_frame_depth} mm."
          end
        elsif key == 'waste_model'
          valid_host = if model_id.to_s == 'generic_under_sink_waste_20l'
                         level == 'base' && kind == 'sink' &&
                           entry['front'] == 'under_sink_waste_sorting_600'
                       else
                         level == 'base' && kind == 'waste' &&
                           entry['front'] == 'pullout_waste_sorting_600'
                       end
          unless valid_host
            raise ArgumentError,
                  "Module #{id} may carry waste system #{model_id} only on its " \
                  'matching 600 mm base-module front.'
          end

          requirement = registered['cabinet_requirement_mm'] || {}
          required_width = requirement['required_width']
          width_tolerance = Float(requirement['width_tolerance'] || EPSILON)
          minimum_height = requirement['min_height']
          minimum_body_height = requirement['min_body_height']
          minimum_depth = requirement['min_depth']
          if required_width &&
             (entry['width_mm'] - Float(required_width)).abs > width_tolerance
            raise ArgumentError,
                  "Module #{id} must be exactly #{required_width} mm wide for " \
                  "waste system #{model_id}."
          end
          if minimum_height && entry['height_mm'] < Float(minimum_height)
            raise ArgumentError,
                  "Module #{id} is #{entry['height_mm']} mm high but waste " \
                  "system #{model_id} needs at least #{minimum_height} mm."
          end
          if minimum_body_height
            dims = dimensions.is_a?(Hash) ? dimensions : {}
            plinth_height = C.value_of(dims, 'plinth_height_mm')
            plinth_height = 80.0 if plinth_height.nil?
            body_height = entry['height_mm'] - Float(plinth_height)
            if body_height < Float(minimum_body_height)
              raise ArgumentError,
                    "Module #{id} leaves #{body_height} mm above its plinth but " \
                    "waste system #{model_id} needs at least " \
                    "#{minimum_body_height} mm of cabinet body."
            end
          end
          if minimum_depth && entry['depth_mm'] < Float(minimum_depth)
            raise ArgumentError,
                  "Module #{id} is #{entry['depth_mm']} mm deep but waste " \
                  "system #{model_id} needs at least #{minimum_depth} mm overall."
          end
          minimum_clear_depth = requirement['min_clear_depth']
          clear_depth = entry['depth_mm'] - construction[:front] -
                        construction[:back]
          clear_depth_tolerance =
            Float(requirement['clear_depth_tolerance'] || EPSILON)
          if minimum_clear_depth &&
             clear_depth + clear_depth_tolerance < Float(minimum_clear_depth)
            raise ArgumentError,
                  "Module #{id} leaves only #{clear_depth} mm of clear depth for waste " \
                  "system #{model_id}; it needs at least #{minimum_clear_depth} mm."
          end
          minimum_clear_width = requirement['min_clear_width']
          clear_width = entry['width_mm'] - 2.0 * construction[:panel]
          if minimum_clear_width &&
             clear_width + EPSILON < Float(minimum_clear_width)
            raise ArgumentError,
                  "Module #{id} leaves only #{clear_width} mm of clear width for waste " \
                  "system #{model_id}; it needs at least #{minimum_clear_width} mm."
          end
        end
        normalized_reference = C.deep_copy(reference)
        if normalized_reference.is_a?(Hash) && registered['id'] != model_id.to_s
          if normalized_reference.key?('id')
            normalized_reference['id'] = registered['id']
          elsif normalized_reference.key?(:id)
            normalized_reference[:id] = registered['id']
          else
            normalized_reference['id'] = registered['id']
          end
        end
        entry[key] = normalized_reference
      end

      entry
    end

    # Builder deliberately caps the generated storage hardware. Refuse a
    # declarative count outside those exact capacities instead of accepting one
    # number in Configurator and silently manufacturing a different number.
    def validate_builder_storage_counts!(entry)
      id = entry['id'].to_s
      drawers = entry['drawers'].to_i
      shelves = entry['shelves'].to_i
      if drawers > MAX_CABINET_DRAWERS
        raise ArgumentError,
              "Module #{id} supports at most #{MAX_CABINET_DRAWERS} drawers; " \
              'Builder would otherwise clamp the count.'
      end
      if shelves > MAX_CABINET_SHELVES
        raise ArgumentError,
              "Module #{id} supports at most #{MAX_CABINET_SHELVES} shelves; " \
              'Builder would otherwise clamp the count.'
      end

      front = entry['front'].to_s
      level = entry['level'].to_s
      if %w[drawers pantry].include?(front) && drawers < 1
        raise ArgumentError,
              "Module #{id} front #{front} needs at least one drawer."
      end
      if %w[oven_housing oven_micro].include?(front)
        maximum = level == 'base' ? 2 : 3
        unless drawers >= 1 && drawers <= maximum
          raise ArgumentError,
                "Module #{id} #{level} oven supports 1-#{maximum} lower drawers."
        end
      end

      true
    end

    def canonicalize_fixed_storage_counts!(entry)
      counts = case entry['front'].to_s
               when 'fridge_freezer', 'pantry_pullout',
                    'built_in_dishwasher_598'
                 [0, 0]
               when 'pullout_waste_sorting_600'
                 [2, 0]
               when 'under_sink_waste_sorting_600'
                 [1, 0]
               end
      return entry unless counts

      entry['drawers'], entry['shelves'] = counts
      entry
    end

    def validate_drawer_front_geometry!(entry, construction)
      front = entry['front'].to_s
      return true unless %w[drawers pantry].include?(front)

      count = entry['drawers'].to_i
      body_height = entry['height_mm'].to_f
      body_height -= construction[:plinth].to_f unless entry['level'].to_s == 'wall'
      drawer_zone = front == 'pantry' ? (body_height * 0.35).round.to_f : body_height
      available = drawer_zone - (count + 1) * construction[:reveal].to_f
      profile = entry['drawer_profile'].to_s
      required_count = DRAWER_PROFILE_COUNTS[profile]
      if required_count && count != required_count
        raise ArgumentError,
              "Module #{entry['id']} #{drawer_profile_label(profile)} drawer profile " \
              "requires exactly #{required_count} drawer fronts."
      end
      ratios = DRAWER_PROFILE_RATIOS[profile] ||
               Array.new(count, 1.0 / count.to_f)
      heights = ratios.map { |ratio| available * ratio.to_f }
      if heights.any? { |height| height + EPSILON < C::MIN_DRAWER_FRONT_HEIGHT_MM }
        face_height = heights.min
        raise ArgumentError,
              "Module #{entry['id']} leaves only #{face_height.round(2)} mm per " \
              "drawer front; Builder needs at least " \
              "#{C::MIN_DRAWER_FRONT_HEIGHT_MM.round} mm."
      end

      true
    end

    def drawer_profile_label(profile)
      case profile.to_s
      when DRAWER_PROFILE_30_70 then '30/70'
      when DRAWER_PROFILE_25_25_50 then '25/25/50'
      when DRAWER_PROFILE_20_20_30_30 then '20/20/30/30'
      else profile.to_s
      end
    end

    # A wall module may only mirror a base module on its own run (map 10.6.6).
    def verify_mirror_references!(modules)
      modules.each_value do |entry|
        target_id = entry['mirrors_base_module_id']
        next if target_id.nil? || target_id.empty?

        unless entry['level'] == 'wall'
          raise ArgumentError,
                "Module #{entry['id']} is not a wall module and cannot mirror a base module."
        end

        target = modules[target_id]
        if target.nil?
          raise ArgumentError,
                "Module #{entry['id']} mirrors unknown module #{target_id.inspect}."
        end
        unless target['level'] == 'base'
          raise ArgumentError,
                "Module #{entry['id']} mirrors #{target_id}, which is not a base module."
        end
        unless target['run_id'] == entry['run_id']
          raise ArgumentError,
                "Module #{entry['id']} mirrors #{target_id} on a different run."
        end
      end
    end

    # =========================================================================
    # Runs
    # =========================================================================

    def normalize_runs(raw)
      list = C.value_of(raw, 'runs')
      raise ArgumentError, 'Recipe runs must be a non-empty array.' unless list.is_a?(Array) && !list.empty?
      if list.length > MAX_RUNS
        raise ArgumentError, "Recipe supports at most #{MAX_RUNS} runs."
      end

      result = {}
      list.each_with_index do |item, index|
        run = normalize_run(item, index)
        raise ArgumentError, "Duplicate run id #{run['id'].inspect}." if result.key?(run['id'])

        result[run['id']] = run
      end
      result
    end

    def normalize_run(raw, index)
      raise ArgumentError, "runs[#{index}] must be an object." unless raw.is_a?(Hash)

      id = C.value_of(raw, 'id').to_s
      raise ArgumentError, "runs[#{index}] is missing an id." if id.empty?

      kind = C.value_of(raw, 'kind').to_s
      raise ArgumentError, "Run #{id} has unknown kind #{kind.inspect}." unless C.run_kind?(kind)

      origin = finite_point2(C.value_of(raw, 'origin_mm'), [0.0, 0.0], "run #{id} origin_mm")
      if origin.any? { |coordinate| coordinate.abs > MAX_COORDINATE_MM }
        raise ArgumentError,
              "run #{id} origin_mm coordinates must be no more than " \
              "#{MAX_COORDINATE_MM.round} mm from the layout root."
      end
      direction = finite_unit_vector2(
        C.value_of(raw, 'direction'), [1.0, 0.0], "run #{id} direction"
      )
      normal = C.value_of(raw, 'room_facing_normal')
      if kind == 'island'
        unless normal.nil?
          raise ArgumentError,
                "Island run #{id} must not declare a room_facing_normal; it faces several ways."
        end
        normalized_normal = nil
      else
        normalized_normal = finite_unit_vector2(
          normal, C.normal_for_direction(direction), "run #{id} room_facing_normal"
        )
        C.assert_right_handed_placement!(id, direction, normalized_normal)
      end

      run = {
        'id' => id,
        'kind' => kind,
        'origin_mm' => origin,
        'direction' => direction,
        'room_facing_normal' => normalized_normal,
        'clear_length_mm' => positive_number(raw, 'clear_length_mm', "run #{id}"),
        'levels' => normalize_levels(C.value_of(raw, 'levels'), id, kind)
      }

      source_run_id = C.value_of(raw, 'source_run_id')
      source_run_id = C.value_of(raw, 'input_run_id') if source_run_id.nil?
      run['source_run_id'] = source_run_id.to_s unless source_run_id.nil?
      if C.sink_cooking_separator_waived?(raw)
        run[C::SINK_COOKING_SEPARATOR_WAIVER_KEY] = true
      end

      if kind == 'peninsula'
        raw_back_treatment = C.value_of(raw, 'back_treatment')
        back_treatment = if raw_back_treatment.nil? || raw_back_treatment.to_s.empty?
                           'panel'
                         else
                           raw_back_treatment.to_s
                         end
        unless C::PENINSULA_BACK_TREATMENTS.include?(back_treatment)
          raise ArgumentError,
                "Peninsula run #{id} has unknown back_treatment #{back_treatment.inspect}."
        end

        raw_exposed_end = C.value_of(raw, 'exposed_end')
        exposed_end = if raw_exposed_end.nil? || raw_exposed_end.to_s.empty?
                        'finished_panel'
                      else
                        raw_exposed_end.to_s
                      end
        unless C::PENINSULA_EXPOSED_ENDS.include?(exposed_end)
          raise ArgumentError,
                "Peninsula run #{id} has unknown exposed_end #{exposed_end.inspect}."
        end

        overhang = C.value_of(raw, 'seating_overhang_mm')
        overhang = 0.0 if overhang.nil?
        overhang = Float(overhang)
        unless overhang.finite? && overhang >= 0.0 && overhang <= MAX_LAYOUT_LENGTH_MM
          raise ArgumentError,
                "Peninsula run #{id} seating_overhang_mm must be between 0 and " \
                "#{MAX_LAYOUT_LENGTH_MM.round} mm."
        end

        run['back_treatment'] = back_treatment
        run['exposed_end'] = exposed_end
        run['seating_overhang_mm'] = overhang
      end

      %w[embedded_recipe footprint_mm clearance_envelope_mm].each do |key|
        value = C.value_of(raw, key)
        run[key] = C.deep_copy(value) unless value.nil?
      end

      run
    end

    def normalize_levels(raw, run_id, kind)
      # An island's cabinets belong to its embedded Island recipe, so the Auto
      # run publishes only a footprint and a clearance envelope (map 10.9.3).
      if kind == 'island'
        return {} if raw.nil? || (raw.is_a?(Hash) && raw.empty?)

        raise ArgumentError,
              "Island run #{run_id} must not declare levels; its cabinets belong to " \
              'the embedded Island recipe, and the Auto validator may read only its ' \
              'footprint and clearance envelope.'
      end

      raise ArgumentError, "Run #{run_id} must declare at least one level." unless raw.is_a?(Hash) && !raw.empty?

      result = {}
      raw.each_pair do |name, body|
        level = name.to_s
        unless C.run_level?(level)
          raise ArgumentError,
                "Run #{run_id} declares unknown level #{level.inspect}; " \
                "run levels are #{C::RUN_LEVELS.join(' and ')}."
        end
        result[level] = normalize_level(body, run_id, level)
      end

      raise ArgumentError, "Run #{run_id} must declare a base level." unless result.key?('base')

      result
    end

    def normalize_level(raw, run_id, level)
      raise ArgumentError, "Run #{run_id} level #{level} must be an object." unless raw.is_a?(Hash)

      ids = C.value_of(raw, 'module_ids_start_to_end')
      unless ids.is_a?(Array)
        raise ArgumentError,
              "Run #{run_id} level #{level} is missing module_ids_start_to_end."
      end
      if ids.length > MAX_MODULES
        raise ArgumentError,
              "Run #{run_id} level #{level} supports at most #{MAX_MODULES} module references."
      end

      body = {
        'cabinet_depth_mm' => positive_number(raw, 'cabinet_depth_mm',
                                              "run #{run_id} level #{level}"),
        'module_ids_start_to_end' => ids.map(&:to_s)
      }

      return body unless level == 'wall'

      body['mount_height_mm'] = positive_number(raw, 'mount_height_mm',
                                                "run #{run_id} wall level")
      body['reservations'] = normalize_reservations(C.value_of(raw, 'reservations'), run_id)
      body['spans_mm'] = normalize_spans(C.value_of(raw, 'spans_mm'), run_id)
      body['alignment'] = normalize_alignment(C.value_of(raw, 'alignment'), run_id)
      body
    end

    def normalize_reservations(raw, run_id)
      return [] if raw.nil?

      raise ArgumentError, "Run #{run_id} reservations must be an array." unless raw.is_a?(Array)
      if raw.length > MAX_METADATA_ENTRIES
        raise ArgumentError,
              "Run #{run_id} supports at most #{MAX_METADATA_ENTRIES} reservations."
      end

      raw.map do |item|
        raise ArgumentError, "Run #{run_id} has a non-object reservation." unless item.is_a?(Hash)

        code = C.value_of(item, 'code').to_s
        unless C::RESERVATION_CODES.include?(code)
          raise ArgumentError, "Run #{run_id} has unknown reservation code #{code.inspect}."
        end

        interval = interval_of(C.value_of(item, 'interval_mm'),
                               "run #{run_id} reservation #{code}")
        entry = { 'code' => code, 'interval_mm' => interval }
        over = C.value_of(item, 'over_module_id')
        entry['over_module_id'] = over.to_s unless over.nil?
        entry
      end
    end

    def normalize_spans(raw, run_id)
      raise ArgumentError, "Run #{run_id} wall level is missing spans_mm." unless raw.is_a?(Array)
      if raw.length > MAX_METADATA_ENTRIES
        raise ArgumentError,
              "Run #{run_id} supports at most #{MAX_METADATA_ENTRIES} wall spans."
      end

      spans = raw.map { |item| interval_of(item, "run #{run_id} span") }

      spans.each_with_index do |span, index|
        next if index.zero?

        previous = spans[index - 1]
        next unless span[0] < previous[1] - EPSILON

        raise ArgumentError,
              "Run #{run_id} spans must be ascending and disjoint; " \
              "#{previous.inspect} overlaps #{span.inspect}."
      end

      spans
    end

    def normalize_alignment(raw, run_id)
      raise ArgumentError, "Run #{run_id} wall level is missing alignment." unless raw.is_a?(Hash)

      policy = C.value_of(raw, 'policy').to_s
      unless C.alignment_policy?(policy)
        raise ArgumentError, "Run #{run_id} has unknown alignment policy #{policy.inspect}."
      end

      achieved = C.value_of(raw, 'achieved').to_s
      unless C::ALIGNMENT_ACHIEVED.include?(achieved)
        raise ArgumentError, "Run #{run_id} has unknown alignment achieved #{achieved.inspect}."
      end

      exceptions = C.value_of(raw, 'exceptions')
      exceptions = [] if exceptions.nil?
      raise ArgumentError, "Run #{run_id} alignment exceptions must be an array." unless exceptions.is_a?(Array)
      if exceptions.length > MAX_METADATA_ENTRIES
        raise ArgumentError,
              "Run #{run_id} supports at most #{MAX_METADATA_ENTRIES} alignment exceptions."
      end

      normalized = exceptions.map do |item|
        code = C.value_of(item, 'code').to_s
        unless C::ALIGNMENT_EXCEPTION_CODES.include?(code)
          raise ArgumentError, "Run #{run_id} has unknown alignment exception #{code.inspect}."
        end

        resolution = C.value_of(item, 'resolution')
        unless resolution.nil? || C::ALIGNMENT_RESOLUTIONS.include?(resolution.to_s)
          raise ArgumentError,
                "Run #{run_id} exception #{code} has unknown resolution #{resolution.inspect}."
        end
        C.deep_copy(item)
      end

      { 'policy' => policy, 'achieved' => achieved, 'exceptions' => normalized }
    end

    # =========================================================================
    # Joins
    # =========================================================================

    def normalize_joins(raw, runs)
      list = C.value_of(raw, 'joins')
      return [] if list.nil?

      raise ArgumentError, 'Recipe joins must be an array.' unless list.is_a?(Array)
      if list.length > MAX_JOINS
        raise ArgumentError, "Recipe supports at most #{MAX_JOINS} joins."
      end

      seen = {}
      list.each_with_index.map do |item, index|
        join = normalize_join(item, index, runs)
        raise ArgumentError, "Duplicate join id #{join['id'].inspect}." if seen.key?(join['id'])

        seen[join['id']] = true
        join
      end
    end

    def normalize_join(raw, index, runs)
      raise ArgumentError, "joins[#{index}] must be an object." unless raw.is_a?(Hash)

      id = C.value_of(raw, 'id').to_s
      raise ArgumentError, "joins[#{index}] is missing an id." if id.empty?

      type = C.value_of(raw, 'type').to_s
      raise ArgumentError, "Join #{id} has unknown type #{type.inspect}." unless C.join_type?(type)

      run_ids = C.value_of(raw, 'run_ids')
      unless run_ids.is_a?(Array) && run_ids.length == 2
        raise ArgumentError, "Join #{id} must reference exactly two runs."
      end

      run_ids = run_ids.map(&:to_s)
      if run_ids.uniq.length != run_ids.length
        raise ArgumentError, "Join #{id} must reference two different runs."
      end
      run_ids.each do |run_id|
        raise ArgumentError, "Join #{id} references unknown run #{run_id.inspect}." unless runs.key?(run_id)
        if runs[run_id]['kind'] == 'island'
          raise ArgumentError,
                "Join #{id} references island run #{run_id}; an island participates in no join."
        end
      end

      peninsula_ids = run_ids.select { |run_id| runs[run_id]['kind'] == 'peninsula' }
      if type.start_with?('peninsula_')
        unless peninsula_ids.length == 1 && run_ids.any? { |run_id| runs[run_id]['kind'] == 'wall' }
          raise ArgumentError,
                "Join #{id} of type #{type} must connect one peninsula run to one wall run."
        end
      end

      run_ends = C.value_of(raw, 'run_ends')
      raise ArgumentError, "Join #{id} is missing run_ends." unless run_ends.is_a?(Hash)

      ends = {}
      run_ids.each do |run_id|
        value = C.value_of(run_ends, run_id).to_s
        allowed = if type == 'peninsula_tee' && runs[run_id]['kind'] == 'wall'
                    %w[start end middle]
                  else
                    %w[start end]
                  end
        unless allowed.include?(value)
          raise ArgumentError,
                "Join #{id} run_ends[#{run_id}] must be #{allowed.join(' or ')}, got #{value.inspect}."
        end
        ends[run_id] = value
      end

      result = {
        'id' => id,
        'type' => type,
        'run_ids' => run_ids,
        'run_ends' => ends,
        'handedness' => C.value_of(raw, 'handedness').to_s,
        'measured_angle_deg' => C.value_of(raw, 'measured_angle_deg'),
        'levels' => normalize_join_levels(
          C.value_of(raw, 'levels'), id, run_ids, runs
        )
      }

      if type == 'peninsula_tee'
        parent_id = run_ids.detect { |run_id| runs[run_id]['kind'] == 'wall' }
        attachment = C.value_of(raw, 'attachment_mm')
        value = attachment.is_a?(Hash) ? C.value_of(attachment, parent_id) : attachment
        raise ArgumentError, "Join #{id} peninsula_tee is missing attachment_mm." if value.nil?

        value = Float(value)
        length = runs[parent_id]['clear_length_mm']
        unless value > 0.0 && value < length
          raise ArgumentError,
                "Join #{id} attachment_mm must lie inside wall run #{parent_id} (0..#{length})."
        end
        result['attachment_mm'] = { parent_id => value }
      end

      result
    end

    def normalize_join_levels(raw, join_id, run_ids, runs = nil)
      raise ArgumentError, "Join #{join_id} must declare at least one level." unless raw.is_a?(Hash) && !raw.empty?

      result = {}
      raw.each_pair do |name, body|
        level = name.to_s
        raise ArgumentError, "Join #{join_id} declares unknown level #{level.inspect}." unless C.run_level?(level)
        raise ArgumentError, "Join #{join_id} level #{level} must be an object." unless body.is_a?(Hash)

        takeoff = C.value_of(body, 'takeoff_mm')
        raise ArgumentError, "Join #{join_id} level #{level} is missing takeoff_mm." unless takeoff.is_a?(Hash)

        takeoffs = {}
        run_ids.each do |run_id|
          if runs.is_a?(Hash) && !runs[run_id]['levels'].key?(level)
            raise ArgumentError,
                  "Join #{join_id} declares #{level} on run #{run_id}, " \
                  'which cannot host that level.'
          end
          value = C.value_of(takeoff, run_id)
          if value.nil?
            raise ArgumentError,
                  "Join #{join_id} level #{level} has no takeoff for run #{run_id}."
          end
          number = Float(value)
          unless number.finite? && number >= 0.0 && number <= MAX_LAYOUT_LENGTH_MM
            raise ArgumentError,
                  "Join #{join_id} takeoff for run #{run_id} must be between 0 and " \
                  "#{MAX_LAYOUT_LENGTH_MM.round} mm."
          end

          takeoffs[run_id] = number
        end

        entry = C.deep_copy(body)
        entry['takeoff_mm'] = takeoffs
        unless C.value_of(body, 'planning_depth_mm').nil?
          planning_depth = Float(C.value_of(body, 'planning_depth_mm'))
          unless planning_depth.finite? && planning_depth > 0 && planning_depth <= MAX_LAYOUT_LENGTH_MM &&
                 level == 'base' && C.value_of(body, 'solution').to_s == 'dead_corner'
            raise ArgumentError, "Join #{join_id} planning depth requires a finite, positive open-corner base depth."
          end
          entry['planning_depth_mm'] = planning_depth
        end
        result[level] = entry
      end

      raise ArgumentError, "Join #{join_id} must declare a base level." unless result.key?('base')

      result
    end

    # =========================================================================
    # Cross-checks
    # =========================================================================

    def verify_peninsula_joins!(runs, joins)
      runs.each_value do |run|
        next unless run['kind'] == 'peninsula'

        related = joins.select { |join| join['run_ids'].include?(run['id']) }
        if related.empty?
          raise ArgumentError, "Peninsula run #{run['id']} must participate in a peninsula join."
        end
        if related.length != 1
          raise ArgumentError,
                "Peninsula run #{run['id']} must participate in exactly one peninsula join."
        end
        unless related.all? { |join| join['type'].start_with?('peninsula_') }
          raise ArgumentError, "Peninsula run #{run['id']} may only participate in peninsula joins."
        end
      end

      joins.each do |join|
        next unless join['type'].start_with?('peninsula_')

        count = join['run_ids'].count { |run_id| runs[run_id]['kind'] == 'peninsula' }
        unless count == 1
          raise ArgumentError,
                "Peninsula join #{join['id']} must reference exactly one peninsula run."
        end
      end
    end

    def assign_modules_to_runs!(runs, modules)
      claimed = {}

      runs.each_value do |run|
        run['levels'].each_pair do |level, body|
          body['module_ids_start_to_end'].each do |module_id|
            entry = modules[module_id]
            if entry.nil?
              raise ArgumentError,
                    "Run #{run['id']} level #{level} lists unknown module #{module_id.inspect}."
            end
            if claimed.key?(module_id)
              raise ArgumentError,
                    "Module #{module_id} is listed by more than one run level."
            end
            claimed[module_id] = true

            unless entry['run_id'] == run['id']
              raise ArgumentError,
                    "Module #{module_id} declares run #{entry['run_id']} " \
                    "but is listed by run #{run['id']}."
            end

            band = C.band_for_module_level(entry['level'])
            next if band == level

            raise ArgumentError,
                  "Module #{module_id} has level #{entry['level']}, which belongs to the " \
                  "#{band} band, but it is listed in the #{level} band."
          end
        end
      end

      modules.each_value do |entry|
        unless claimed.key?(entry['id'])
          raise ArgumentError,
                "Module #{entry['id']} is not listed by any run level and would never be built."
        end
      end
    end

    def verify_sink_cooking_separators!(runs, modules)
      violations = C.same_run_sink_cooking_separator_violations(runs, modules)
      return true if violations.empty?

      violation = violations.first
      raise ArgumentError,
            "SINK_COOKING_SEPARATOR_REQUIRED: Run #{violation['run_id']} places " \
            "sink module #{violation['sink_module_id']} and cooking module " \
            "#{violation['cooking_module_id']} without an intervening base " \
            'storage cabinet.'
    end

    def verify_run_level_rules!(runs)
      runs.each_value do |run|
        kind = run['kind']

        if WALL_BAND_FORBIDDEN_RUN_KINDS.include?(kind) && run['levels'].key?('wall')
          raise ArgumentError,
                "Run #{run['id']} is #{kind} and cannot declare a wall level; " \
                'there is nothing to mount to.'
        end

        next unless kind == 'island'

        normal = run['room_facing_normal']
        unless normal.nil?
          raise ArgumentError,
                "Island run #{run['id']} must not declare a room_facing_normal; it faces several ways."
        end

        verify_island_interface!(run)
      end
    end

    # Map 10.9.3. An island is reached by composition: the Auto recipe carries an
    # embedded Island recipe plus the narrow interface the Auto validator is
    # allowed to read. Everything inside the island belongs to the Island family
    # and its own validator.
    def verify_island_interface!(run)
      embedded = run['embedded_recipe']
      unless embedded.is_a?(Hash)
        raise ArgumentError,
              "Island run #{run['id']} must carry an embedded_recipe; the Auto family " \
              'composes the Island family rather than absorbing it.'
      end

      schema = C.value_of(embedded, 'schema_id').to_s
      unless schema == ISLAND_SCHEMA_ID
        raise ArgumentError,
              "Island run #{run['id']} embeds #{schema.inspect}; expected #{ISLAND_SCHEMA_ID}."
      end

      footprint = run['footprint_mm']
      unless footprint.is_a?(Hash)
        raise ArgumentError,
              "Island run #{run['id']} must publish a footprint_mm with width and depth; " \
              'it is the only geometry the Auto validator may read.'
      end
      run['footprint_mm'] = normalized_island_interface_values(
        footprint, %w[width depth], run['id'], 'footprint', :positive
      )

      envelope = run['clearance_envelope_mm']
      unless envelope.is_a?(Hash)
        raise ArgumentError,
              "Island run #{run['id']} must publish a clearance_envelope_mm."
      end
      run['clearance_envelope_mm'] = normalized_island_interface_values(
        envelope, %w[front back left right], run['id'], 'clearance envelope', :non_negative
      )
    end

    # The Auto family may inspect an island's interface, but it must never let
    # malformed values cross that boundary. Keep this intentionally separate
    # from IslandBuilder's own recipe validator: the parent only needs the
    # published footprint/envelope, and those values still need finite,
    # bounded numbers before any aisle or collision arithmetic can use them.
    def normalized_island_interface_values(raw, keys, run_id, label, mode)
      result = {}
      keys.each do |key|
        value = C.value_of(raw, key)
        if value.nil?
          raise ArgumentError,
                "Island run #{run_id} #{label} is missing #{key}."
        end

        begin
          number = Float(value)
        rescue TypeError, ArgumentError, RangeError
          raise ArgumentError,
                "Island run #{run_id} #{label} #{key} must be numeric."
        end

        valid = number.finite? && number <= MAX_LAYOUT_LENGTH_MM
        valid &&= mode == :positive ? number > 0.0 : number >= 0.0
        unless valid
          bound = mode == :positive ? 'positive' : 'non-negative'
          raise ArgumentError,
                "Island run #{run_id} #{label} #{key} must be finite, #{bound}, " \
                "and no more than #{MAX_LAYOUT_LENGTH_MM.round} mm."
        end
        result[key] = number
      end
      result
    end

    # run_id => { level => { 'start' => mm, 'end' => mm } }
    def index_takeoffs(joins, runs)
      result = {}
      seen = {}
      runs.each_key do |run_id|
        result[run_id] = {}
        C::RUN_LEVELS.each { |level| result[run_id][level] = { 'start' => 0.0, 'end' => 0.0 } }
      end

      joins.each do |join|
        join['levels'].each_pair do |level, body|
          body['takeoff_mm'].each_pair do |run_id, value|
            which = join['run_ends'][run_id]
            next unless %w[start end].include?(which)
            identity = [run_id, level, which]
            if seen[identity]
              raise ArgumentError,
                    "Run #{run_id} has more than one #{level} takeoff at its #{which} end."
            end
            seen[identity] = true
            result[run_id][level][which] = value
          end
        end
      end

      result
    end

    # Map 5.9.2. A run may carry a join at both ends; both takeoffs come out of
    # the same clear length, and the levels are checked independently.
    def verify_double_takeoff!(run, takeoffs)
      run['levels'].each_key do |level|
        ends = takeoffs[run['id']][level]
        usable = C.usable_run_length(run['clear_length_mm'], ends['start'], ends['end'])
        next unless usable < -EPSILON

        raise ArgumentError,
              "CORNER_TAKEOFF_COLLISION: run #{run['id']} #{level} level has " \
              "#{ends['start']} + #{ends['end']} mm of takeoff in a " \
              "#{run['clear_length_mm']} mm run, leaving #{usable} mm."
      end
    end

    # Map 10.3: base modules plus base takeoffs consume the run exactly.
    def verify_base_band!(run, modules, takeoffs)
      body = run['levels']['base']
      ends = takeoffs[run['id']]['base']
      total = body['module_ids_start_to_end'].inject(0.0) do |sum, id|
        sum + modules[id]['width_mm']
      end

      expected = run['clear_length_mm'] - ends['start'] - ends['end']
      return if (total - expected).abs <= EPSILON

      raise ArgumentError,
            "Run #{run['id']} base modules total #{total} mm but the run leaves " \
            "#{expected} mm between its takeoffs."
    end

    # Map 10.6: wall modules consume each declared span exactly, spans lie
    # inside the band, and no span overlaps a reservation.
    def verify_wall_band!(run, modules, takeoffs, dims)
      body = run['levels']['wall']
      return if body.nil?

      ends = takeoffs[run['id']]['wall']
      band_start = ends['start']
      band_end = run['clear_length_mm'] - ends['end']

      # Reservations are persisted planner output, but a malformed older recipe
      # may omit one. Geometry remains authoritative: no declared wall span may
      # occupy the interval of a tall module, including a fixed freestanding
      # refrigerator canonicalized from a stale base-level payload above.
      cursor = takeoffs[run['id']]['base']['start']
      tall_intervals = []
      run['levels']['base']['module_ids_start_to_end'].each do |id|
        entry = modules[id]
        width = entry['width_mm']
        tall_intervals << [cursor, cursor + width, id] if entry['level'] == 'tall'
        cursor += width
      end

      body['spans_mm'].each do |span|
        if span[0] < band_start - EPSILON || span[1] > band_end + EPSILON
          raise ArgumentError,
                "Run #{run['id']} span #{span.inspect} falls outside its wall band " \
                "[#{band_start}, #{band_end}]."
        end

        body['reservations'].each do |reservation|
          interval = reservation['interval_mm']
          overlap = [span[1], interval[1]].min - [span[0], interval[0]].max
          next unless overlap > EPSILON

          raise ArgumentError,
                "Run #{run['id']} span #{span.inspect} overlaps reservation " \
                "#{reservation['code']} #{interval.inspect}."
        end
        tall_intervals.each do |first, last, module_id|
          overlap = [span[1], last].min - [span[0], first].max
          next unless overlap > EPSILON

          raise ArgumentError,
                "Run #{run['id']} wall span #{span.inspect} overlaps tall module " \
                "#{module_id} [#{first}, #{last}]; tall units occupy both base and wall bands."
        end
      end

      boundaries = walk_wall_spans!(run, modules, body)
      verify_alignment_achieved!(run, modules, takeoffs, body, boundaries)
      verify_mount_height!(run, body, dims)
    end

    # Lays the wall modules into the spans in order and returns every boundary
    # they produce, which is what the subset guarantee is measured against.
    def walk_wall_spans!(run, modules, body)
      ids = body['module_ids_start_to_end']
      boundaries = []
      cursor = 0

      body['spans_mm'].each do |span|
        position = span[0]
        boundaries << position
        while cursor < ids.length && position < span[1] - EPSILON
          position += modules[ids[cursor]]['width_mm']
          boundaries << position
          cursor += 1
        end

        next if (position - span[1]).abs <= EPSILON

        raise ArgumentError,
              "Run #{run['id']} wall span #{span.inspect} is not consumed exactly; " \
              "its modules reach #{position}."
      end

      if cursor < ids.length
        raise ArgumentError,
              "Run #{run['id']} has #{ids.length - cursor} wall module(s) that fit in no span."
      end

      boundaries
    end

    # Map 10.6.3. `achieved` is a factual measurement, so a recorded value that
    # disagrees with the geometry is an invalid record.
    def verify_alignment_achieved!(run, modules, takeoffs, body, boundaries)
      alignment = body['alignment']
      ids = body['module_ids_start_to_end']

      if ids.empty?
        return if alignment['achieved'] == 'none'

        raise ArgumentError,
              "Run #{run['id']} has no wall modules, so alignment achieved must be none."
      end

      seams = base_seams(run, modules, takeoffs)
      span_bounds = {}
      body['spans_mm'].each do |span|
        span_bounds[round_key(span[0])] = true
        span_bounds[round_key(span[1])] = true
      end

      stray = boundaries.reject do |value|
        key = round_key(value)
        seams.key?(key) || span_bounds.key?(key)
      end

      computed = stray.empty? ? 'full' : 'partial'
      return if alignment['achieved'] == computed

      raise ArgumentError,
            "Run #{run['id']} records alignment achieved #{alignment['achieved'].inspect} " \
            "but its wall boundaries compute to #{computed.inspect}."
    end

    def base_seams(run, modules, takeoffs)
      ends = takeoffs[run['id']]['base']
      position = ends['start']
      seams = { round_key(position) => true }
      run['levels']['base']['module_ids_start_to_end'].each do |id|
        position += modules[id]['width_mm']
        seams[round_key(position)] = true
      end
      seams
    end

    # Map 10.6.5: surfaces restates the resolved worktop thickness, so the two
    # must agree. A recipe where they disagree cannot derive one mounting height.
    def verify_worktop_thickness_agrees!(raw, dims)
      surfaces = C.value_of(raw, 'surfaces')
      return unless surfaces.is_a?(Hash)

      worktop = C.value_of(surfaces, 'worktop')
      return unless worktop.is_a?(Hash)

      stated = C.value_of(worktop, 'thickness_mm')
      return if stated.nil?

      stated = C.required_number(worktop, 'thickness_mm')
      resolved = C.required_number(dims, 'worktop_thickness_mm')
      return if (stated - resolved).abs <= EPSILON

      raise ArgumentError,
            "surfaces.worktop.thickness_mm (#{stated}) disagrees with " \
            "resolved_dimensions.worktop_thickness_mm (#{resolved})."
    end

    def verify_mount_height!(run, body, dims)
      minimum = C.value_of(dims, 'min_wall_mount_clearance_above_worktop_mm')
      return if minimum.nil?

      minimum = C.required_number(
        dims, 'min_wall_mount_clearance_above_worktop_mm'
      )
      clearance = C.wall_mount_clearance(dims, body['mount_height_mm'])
      return if clearance >= minimum - EPSILON

      raise ArgumentError,
            "Run #{run['id']} mounts its wall band #{clearance} mm above the worktop, " \
            "below the #{minimum.round} mm minimum."
    end

    # Logical base/wall bands normally permit one lower and one upper cabinet
    # at the same run coordinate. Custom editing can change their real heights,
    # depths, side panels, or upstands, though, so the normalized recipe must
    # also refuse actual 3D intersections before LayoutBuilder creates solids.
    # This check includes perpendicular runs rather than assuming corner
    # takeoffs still protect geometry after a user makes one cabinet deeper.
    def verify_physical_module_collisions!(runs, modules, takeoffs, dims, joins)
      records = physical_module_records(runs, modules, takeoffs)
      records.each_with_index do |left, index|
        records[(index + 1)..-1].to_a.each do |right|
          left_entry = left[:entry]
          right_entry = right[:entry]
          next if left_entry['front'].to_s == 'open' ||
                  right_entry['front'].to_s == 'open'

          shared_bands = module_occupied_bands(left_entry) &
                         module_occupied_bands(right_entry)
          left_footprints = module_collision_footprints(left, dims)
          right_footprints = module_collision_footprints(right, dims)
          structural_wall_blind_pair =
            structural_wall_blind_pair?(left, right, joins)
          overlap = if shared_bands.empty?
                      left_solids = module_collision_solids(left, dims)
                      right_solids = module_collision_solids(right, dims)
                      left_solids.any? do |left_solid|
                        right_solids.any? do |right_solid|
                          module_vertical_intervals_overlap?(
                            left_solid[:vertical], right_solid[:vertical]
                          ) && module_footprints_overlap?(
                            left_solid[:footprint], right_solid[:footprint]
                          )
                        end
                      end
                    else
                      left_footprints.each_with_index.any? do |left_footprint, left_index|
                        right_footprints.each_with_index.any? do |right_footprint, right_index|
                          # A planner-owned blind return can occupy the same
                          # gross body rectangle as the first ordinary wall
                          # cabinet on the joined leg. Its separate declared
                          # projection still has to match the join. Extra
                          # finishing-panel footprints collide, as do edited
                          # depths, positions, or undeclared blind cabinets.
                          next false if structural_wall_blind_pair &&
                                        left_index.zero? && right_index.zero?

                          module_footprints_overlap?(
                            left_footprint, right_footprint
                          )
                        end
                      end
                    end
          next unless overlap

          location = if left[:run]['id'].to_s == right[:run]['id'].to_s
                       "on run #{left[:run]['id']}"
                     else
                       "between runs #{left[:run]['id']} and #{right[:run]['id']}"
                     end
          envelope = if shared_bands.empty?
                       'with overlapping vertical envelopes'
                     else
                       "in occupied #{shared_bands.join(' and ')} band"
                     end
          raise ArgumentError,
                "Modules #{left_entry['id']} and #{right_entry['id']} overlap " \
                "physically #{location} #{envelope}."
        end
      end

      verify_island_run_collisions!(runs, records, dims)
    end

    # Island runs are composed roots, so their cabinets do not appear in the
    # ordinary module records above.  Check the published island footprint in
    # the same root-local XY frame as wall and peninsula module footprints
    # before LayoutBuilder can place the composed child definition.
    def verify_island_run_collisions!(runs, records, dims)
      islands = runs.values.select { |run| run['kind'].to_s == 'island' }
      return if islands.empty?

      islands.each do |island|
        footprint = island_collision_footprint(island)
        records.each do |record|
          entry = record[:entry]
          next if entry['front'].to_s == 'open'

          collision = module_collision_footprints(record, dims).any? do |other|
            module_footprints_overlap?(footprint, other)
          end
          next unless collision

          raise ArgumentError,
                "Island run #{island['id']} and module #{entry['id']} overlap " \
                "physically between runs #{island['id']} and #{record[:run]['id']}."
        end
      end

      islands.each_with_index do |left, index|
        right_islands = islands[(index + 1)..-1].to_a
        right_islands.each do |right|
          # Island clearances are part of the published interface. Comparing
          # their expanded root-coordinate envelopes keeps two composed islands
          # from being placed in each other's required circulation space.
          left_envelope = island_clearance_footprint(left)
          right_envelope = island_clearance_footprint(right)
          next unless module_footprints_overlap?(left_envelope, right_envelope)

          raise ArgumentError,
                "Island runs #{left['id']} and #{right['id']} overlap physically " \
                'including their clearance envelopes.'
        end
      end
    end

    def island_collision_footprint(run)
      footprint = run['footprint_mm']
      direction = run['direction'].map(&:to_f)
      away = [-direction[1], direction[0]]
      module_rectangle(
        run['origin_mm'], direction, away, 0.0,
        footprint['width'].to_f, 0.0, footprint['depth'].to_f
      )
    end

    def island_clearance_footprint(run)
      footprint = run['footprint_mm']
      envelope = run['clearance_envelope_mm']
      direction = run['direction'].map(&:to_f)
      away = [-direction[1], direction[0]]
      module_rectangle(
        run['origin_mm'], direction, away, -envelope['left'].to_f,
        footprint['width'].to_f + envelope['left'].to_f + envelope['right'].to_f,
        -envelope['front'].to_f,
        footprint['depth'].to_f + envelope['front'].to_f + envelope['back'].to_f
      )
    end

    def structural_wall_blind_pair?(left, right, joins)
      planner_wall_blind_neighbor?(left, right, joins) ||
        planner_wall_blind_neighbor?(right, left, joins)
    end

    def planner_wall_blind_neighbor?(corner, neighbor, joins)
      corner_entry = corner[:entry]
      neighbor_entry = neighbor[:entry]
      return false unless corner_entry['level'].to_s == 'wall' &&
                          corner_entry['kind'].to_s == 'blind_corner' &&
                          corner_entry['front'].to_s == 'blind'
      return false unless neighbor_entry['level'].to_s == 'wall'

      corner_run_id = corner[:run]['id'].to_s
      neighbor_run_id = neighbor[:run]['id'].to_s
      return false if corner_run_id == neighbor_run_id

      (joins || []).any? do |join|
        levels = join['levels'].is_a?(Hash) ? join['levels'] : {}
        wall = levels['wall'].is_a?(Hash) ? levels['wall'] : {}
        run_ids = join['run_ids'].is_a?(Array) ?
                    join['run_ids'].map(&:to_s) : []
        next false unless join['type'].to_s == 'inside_corner' &&
                          wall['solution'].to_s == 'blind_corner' &&
                          run_ids.length == 2 &&
                          run_ids.include?(corner_run_id) &&
                          run_ids.include?(neighbor_run_id) &&
                          wall['owner_run_id'].to_s == corner_run_id &&
                          wall['module_id'].to_s == corner_entry['id'].to_s

        side = wall['corner_side_mm'].to_f
        takeoffs = wall['takeoff_mm'].is_a?(Hash) ? wall['takeoff_mm'] : {}
        projection = takeoffs[neighbor_run_id].to_f
        declared_projection = corner_entry['corner_projection_mm']
        # Legacy recipes predate the separate datum, so their stored depth is
        # also their projection. Current profiles must carry the explicit field.
        declared_projection = corner_entry['depth_mm'] if declared_projection.nil?
        next false unless side > 0.0 && projection > 0.0 &&
                          (corner_entry['width_mm'].to_f - side).abs <= EPSILON &&
                          (declared_projection.to_f - projection).abs <= EPSILON &&
                          corner_entry['depth_mm'].to_f <= projection + EPSILON &&
                          neighbor_entry['depth_mm'].to_f <= projection + EPSILON

        ends = join['run_ends'].is_a?(Hash) ? join['run_ends'] : {}
        corner_touches = module_touches_join_boundary?(
          corner, ends[corner_run_id], 0.0
        )
        neighbor_touches = module_touches_join_boundary?(
          neighbor, ends[neighbor_run_id], projection
        )
        # A blind-corner fitting strip sits between the fixed return and the
        # first ordinary cabinet. The strip consumes the wall span separately,
        # so that cabinet no longer touches the raw projection boundary even
        # though it is still the structural neighbour whose gross rectangular
        # collision proxy overlaps the blind void.
        neighbor_touches ||= module_ends_at_corner_fitting_strip?(
          neighbor, ends[neighbor_run_id], projection
        )
        corner_touches && neighbor_touches
      end
    end

    def module_ends_at_corner_fitting_strip?(record, ending, reservation)
      position = record[:position].to_f
      width = record[:entry]['width_mm'].to_f
      length = record[:run]['clear_length_mm'].to_f
      gap = if ending.to_s == 'start'
              position - reservation.to_f
            elsif ending.to_s == 'end'
              (length - reservation.to_f) - (position + width)
            end
      return false if gap.nil?

      gap >= LayoutUpperPlanner::MIN_FILLER_MM - EPSILON &&
        gap <= LayoutUpperPlanner::MAX_UPPER_FILLER_MM + EPSILON
    end

    def module_touches_join_boundary?(record, ending, reservation)
      position = record[:position].to_f
      width = record[:entry]['width_mm'].to_f
      length = record[:run]['clear_length_mm'].to_f
      if ending.to_s == 'start'
        (position - reservation.to_f).abs <= EPSILON
      elsif ending.to_s == 'end'
        (position + width - (length - reservation.to_f)).abs <= EPSILON
      else
        false
      end
    end

    def physical_module_records(runs, modules, takeoffs)
      records = []
      runs.each_value do |run|
        next if run['kind'].to_s == 'island'

        base = run['levels']['base']
        position = takeoffs[run['id']]['base']['start'].to_f
        base['module_ids_start_to_end'].each do |id|
          entry = modules[id]
          records << { entry: entry, run: run, position: position }
          position += entry['width_mm'].to_f
        end

        wall = run['levels']['wall']
        next unless wall

        cursor = 0
        wall['spans_mm'].each do |span|
          position = span[0].to_f
          while cursor < wall['module_ids_start_to_end'].length &&
                position < span[1].to_f - EPSILON
            id = wall['module_ids_start_to_end'][cursor]
            entry = modules[id]
            records << { entry: entry, run: run, position: position }
            position += entry['width_mm'].to_f
            cursor += 1
          end
        end
      end
      records
    end

    def module_occupied_bands(entry)
      bands = []
      level = entry['level'].to_s
      bands << level if %w[base wall].include?(level)
      bands.concat(%w[base wall]) if level == 'tall'
      occupies = entry['occupies_levels']
      bands.concat(occupies.map(&:to_s)) if occupies.is_a?(Array)
      bands.select { |band| %w[base wall].include?(band) }.uniq
    end

    def module_collision_footprints(record, dims)
      entry = record[:entry]
      run = record[:run]
      direction = run['direction'].map(&:to_f)
      normal = run['room_facing_normal'].map(&:to_f)
      away = [-normal[0], -normal[1]]
      depth = entry['depth_mm'].to_f
      depth = 600.0 if entry['corner_profile'].to_s == 'square_wall_600_v1'
      depth = 900.0 if entry['corner_profile'].to_s == 'square_base_900_v1'
      offset = 0.0
      if entry['corner_profile'].to_s == 'square_base_900_v1'
        offset = record[:run]['levels']['base']['cabinet_depth_mm'].to_f - depth
      end
      if entry['level'].to_s == 'wall'
        base_depth = run['levels']['base']['cabinet_depth_mm']
        base_depth = C.value_of(dims, 'cabinet_depth_mm') if base_depth.nil?
        offset = base_depth.to_f - depth
      end
      footprints = [module_rectangle(
        run['origin_mm'], direction, away, record[:position],
        entry['width_mm'].to_f, offset, depth
      )]

      finishing = entry['finishing_parts']
      if finishing.is_a?(Hash)
        thickness = finishing['panel_thickness_mm'].to_f
        front_depth = (C.value_of(dims, 'front_thickness_mm') || 19.0).to_f
        %w[left right].each do |side|
          mode = finishing["#{side}_side"].to_s
          next unless %w[end cover].include?(mode)

          panel_start = mode == 'cover' ? 0.0 : [front_depth, depth].min
          panel_depth = depth - panel_start
          next unless thickness > 0.0 && panel_depth > 0.0

          panel_position = side == 'left' ?
                             record[:position].to_f - thickness :
                             record[:position].to_f + entry['width_mm'].to_f
          footprints << module_rectangle(
            run['origin_mm'], direction, away, panel_position, thickness,
            offset + panel_start, panel_depth
          )
        end
      end
      footprints
    end

    def module_vertical_interval(record, dims)
      entry = record[:entry]
      bottom = 0.0
      if entry['level'].to_s == 'wall'
        wall = record[:run]['levels']['wall'] || {}
        bottom = wall['mount_height_mm'].to_f
        if entry['front'].to_s == 'wall_mounted_hood_598'
          worktop_top = C.required_number(dims, 'base_height_mm') +
                        C.required_number(dims, 'worktop_thickness_mm')
          bottom = [bottom, worktop_top + 650.0].max
        end
      end
      overhead = entry['overhead_storage']
      extra = overhead.is_a?(Hash) ? overhead['height_mm'].to_f : 0.0
      [bottom, bottom + entry['height_mm'].to_f + extra]
    end

    def module_collision_solids(record, dims)
      vertical = module_vertical_interval(record, dims)
      solids = module_collision_footprints(record, dims).map do |footprint|
        { footprint: footprint, vertical: vertical }
      end
      entry = record[:entry]
      finishing = entry['finishing_parts']
      return solids unless finishing.is_a?(Hash) && finishing['upstand'] == true

      run = record[:run]
      direction = run['direction'].map(&:to_f)
      normal = run['room_facing_normal'].map(&:to_f)
      away = [-normal[0], -normal[1]]
      depth = entry['depth_mm'].to_f
      thickness = [finishing['upstand_thickness_mm'].to_f, depth].min
      return solids unless thickness > 0.0

      footprint = module_rectangle(
        run['origin_mm'], direction, away, record[:position],
        entry['width_mm'].to_f, [depth - thickness, 0.0].max, thickness
      )
      bottom = entry['height_mm'].to_f +
               C.required_number(dims, 'worktop_thickness_mm')
      solids << {
        footprint: footprint,
        vertical: [bottom, bottom + finishing['upstand_height_mm'].to_f]
      }
      solids
    end

    def module_rectangle(origin, direction, away, along, width, offset, depth)
      start = [origin[0].to_f + direction[0] * along.to_f + away[0] * offset.to_f,
               origin[1].to_f + direction[1] * along.to_f + away[1] * offset.to_f]
      along_vector = [direction[0] * width, direction[1] * width]
      depth_vector = [away[0] * depth, away[1] * depth]
      [
        start,
        [start[0] + along_vector[0], start[1] + along_vector[1]],
        [start[0] + along_vector[0] + depth_vector[0],
         start[1] + along_vector[1] + depth_vector[1]],
        [start[0] + depth_vector[0], start[1] + depth_vector[1]]
      ]
    end

    def module_footprints_overlap?(left, right)
      axes = [left, right].flat_map do |points|
        (0..1).map do |index|
          edge = [points[index + 1][0] - points[index][0],
                  points[index + 1][1] - points[index][1]]
          length = Math.hypot(edge[0], edge[1])
          next if length <= 0.000001

          [-edge[1] / length, edge[0] / length]
        end
      end.compact
      axes.all? do |axis|
        left_values = left.map { |point| point[0] * axis[0] + point[1] * axis[1] }
        right_values = right.map { |point| point[0] * axis[0] + point[1] * axis[1] }
        left_values.max > right_values.min + EPSILON &&
          right_values.max > left_values.min + EPSILON
      end
    end

    def module_vertical_intervals_overlap?(left, right)
      left[1] > right[0] + EPSILON && right[1] > left[0] + EPSILON
    end

    # =========================================================================
    # Small helpers
    # =========================================================================

    def require_string(raw, key, label)
      value = C.value_of(raw, key).to_s
      raise ArgumentError, "#{label} is missing #{key}." if value.empty?

      value
    end

    def basic_carcass_module?(entry)
      front = entry['front'].to_s
      return false if %w[
        open filler plinth_panel countertop
        freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595
        freestanding_cooker_600 freestanding_washing_machine_600
        wall_mounted_hood_598
      ].include?(front)
      return false if front == 'open_shelf' && entry['kind'].to_s == 'open_shelf'

      true
    end

    def validate_basic_carcass_envelope!(entry, construction)
      return true unless basic_carcass_module?(entry)

      minimum_width = 2.0 * construction[:panel] + C::MIN_CARCASS_INTERNAL_SPAN_MM
      body_height = entry['height_mm'] -
                    (entry['level'].to_s == 'wall' ? 0.0 : construction[:plinth])
      minimum_body = 2.0 * construction[:panel] + C::MIN_CARCASS_INTERNAL_SPAN_MM
      frame_depth = entry['depth_mm'] - construction[:front]
      minimum_depth = construction[:back] + C::MIN_CARCASS_INTERNAL_SPAN_MM
      if entry['width_mm'] + EPSILON < minimum_width
        raise ArgumentError,
              "Module #{entry['id']} is too narrow for its two carcass sides; " \
              "it needs at least #{minimum_width.round(2)} mm."
      end
      if body_height + EPSILON < minimum_body
        raise ArgumentError,
              "Module #{entry['id']} leaves too little carcass body height; " \
              "it needs at least #{minimum_body.round(2)} mm."
      end
      if frame_depth + EPSILON < minimum_depth
        raise ArgumentError,
              "Module #{entry['id']} leaves too little carcass depth behind its front; " \
              "it needs at least #{minimum_depth.round(2)} mm."
      end

      true
    end

    def positive_number(raw, key, label)
      value = C.value_of(raw, key)
      raise ArgumentError, "#{label} is missing #{key}." if value.nil?

      begin
        number = Float(value)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, "#{label} #{key} must be numeric."
      end
      unless number.finite? && number > 0.0 && number <= MAX_LAYOUT_LENGTH_MM
        raise ArgumentError,
              "#{label} #{key} must be greater than zero and no more than " \
              "#{MAX_LAYOUT_LENGTH_MM.round} mm."
      end

      number
    end

    def non_negative_integer(raw, key, label)
      value = C.value_of(raw, key)
      return 0 if value.nil?

      begin
        number = Float(value)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, "#{label} #{key} must be numeric."
      end
      unless number.finite?
        raise ArgumentError, "#{label} #{key} must be a bounded whole number."
      end
      rounded = number.round
      unless (number - rounded).abs <= EPSILON && rounded >= 0 &&
             rounded <= MAX_STORAGE_COUNT
        raise ArgumentError,
              "#{label} #{key} must be a whole number between 0 and #{MAX_STORAGE_COUNT}."
      end

      rounded
    end

    def bounded_non_negative_integer(value, label)
      number = Float(value)
      unless number.finite?
        raise ArgumentError,
              "#{label} must be a whole number between 0 and #{MAX_STORAGE_COUNT}."
      end
      rounded = number.round
      unless (number - rounded).abs <= EPSILON && rounded >= 0 &&
             rounded <= MAX_STORAGE_COUNT
        raise ArgumentError,
              "#{label} must be a whole number between 0 and #{MAX_STORAGE_COUNT}."
      end
      rounded
    rescue TypeError, ArgumentError, RangeError
      raise ArgumentError,
            "#{label} must be a whole number between 0 and #{MAX_STORAGE_COUNT}."
    end

    def finite_point2(value, fallback, label)
      candidate = value.nil? ? fallback : value
      unless candidate.is_a?(Array) && candidate.length >= 2
        raise ArgumentError, "#{label} must be a two-number point."
      end
      point = [Float(candidate[0]), Float(candidate[1])]
      unless point.all?(&:finite?)
        raise ArgumentError, "#{label} must contain finite numbers."
      end
      point
    rescue TypeError, ArgumentError, RangeError => error
      raise error if error.is_a?(ArgumentError) && error.message.start_with?(label)

      raise ArgumentError, "#{label} must be a two-number point."
    end

    def finite_unit_vector2(value, fallback, label)
      point = finite_point2(value, fallback, label)
      length = Math.sqrt((point[0] * point[0]) + (point[1] * point[1]))
      unless length.finite? && length > EPSILON
        raise ArgumentError, "#{label} must be a nonzero finite vector."
      end
      [point[0] / length, point[1] / length]
    end

    def normalize_finishing_parts(raw, entry, dimensions, label)
      raise ArgumentError, "#{label} finishing_parts must be an object." unless raw.is_a?(Hash)

      left = C.value_of(raw, 'left_side').to_s
      right = C.value_of(raw, 'right_side').to_s
      left = 'none' if left.empty?
      right = 'none' if right.empty?
      [left, right].each do |mode|
        next if C::SIDE_PANEL_MODES.include?(mode)

        raise ArgumentError,
              "#{label} has unknown side-panel mode #{mode.inspect}."
      end

      upstand = C.value_of(raw, 'upstand')
      upstand = false if upstand.nil?
      unless upstand == true || upstand == false
        raise ArgumentError, "#{label} finishing_parts.upstand must be true or false."
      end

      fixed_shell = %w[
        under_counter_fridge freestanding_fridge_836
        freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595 freestanding_cooker_600
        freestanding_washing_machine_600 wall_mounted_hood_598
      ]
                    .include?(entry['front'].to_s)
      structural = %w[corner blind_corner filler panel plinth hood worktop]
                   .include?(entry['kind'].to_s)
      if (left != 'none' || right != 'none') && (fixed_shell || structural)
        raise ArgumentError,
              "#{label} cannot carry end or cover panels on its fixed/structural envelope."
      end
      if upstand && (entry['level'].to_s != 'base' || fixed_shell || structural)
        raise ArgumentError,
              "#{label} may carry an upstand only on an eligible base cabinet."
      end

      dims = dimensions.is_a?(Hash) ? dimensions : {}
      panel_default = C.value_of(dims, 'front_thickness_mm')
      panel_default = 19.0 if panel_default.nil?
      {
        'left_side' => left,
        'right_side' => right,
        'panel_thickness_mm' => bounded_finishing_dimension(
          C.value_of(raw, 'panel_thickness_mm'), panel_default,
          10.0, 40.0, "#{label} finishing panel thickness"
        ),
        'upstand' => upstand,
        'upstand_height_mm' => bounded_finishing_dimension(
          C.value_of(raw, 'upstand_height_mm'), 100.0,
          30.0, 600.0, "#{label} upstand height"
        ),
        'upstand_thickness_mm' => bounded_finishing_dimension(
          C.value_of(raw, 'upstand_thickness_mm'), 20.0,
          5.0, 50.0, "#{label} upstand thickness"
        )
      }
    end

    def bounded_finishing_dimension(value, fallback, minimum, maximum, label)
      value = fallback if value.nil?
      number = Float(value)
      unless number >= minimum && number <= maximum
        raise ArgumentError,
              "#{label} must be between #{minimum.round} and #{maximum.round} mm."
      end
      number
    rescue TypeError, ArgumentError, RangeError => error
      raise error if error.is_a?(ArgumentError) && error.message.start_with?(label)

      raise ArgumentError, "#{label} must be numeric."
    end

    def interval_of(raw, label)
      raise ArgumentError, "#{label} must be a two-element interval." unless raw.is_a?(Array) && raw.length == 2

      begin
        start_mm = Float(raw[0])
        end_mm = Float(raw[1])
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, "#{label} must contain numbers."
      end
      unless start_mm.finite? && end_mm.finite? && start_mm >= 0.0 &&
             end_mm > start_mm && end_mm <= MAX_LAYOUT_LENGTH_MM
        raise ArgumentError,
              "#{label} must be an ascending interval inside 0.." \
              "#{MAX_LAYOUT_LENGTH_MM.round} mm, got #{raw.inspect}."
      end

      [start_mm, end_mm]
    end

    def round_key(value)
      (Float(value) * 1000).round
    end
  end
end

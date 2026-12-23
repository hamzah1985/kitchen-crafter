# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

require 'json'

module KitchenCrafter
  # The data contract for the reconstructed Configurator scratch workflow.
  #
  # A layout recipe describes an exact manufacturing lineup. A freeform scene
  # describes a room topology plus cabinets placed at coordinates inside that
  # topology. Those are deliberately different models: an empty space is not a
  # manufactured filler, and placing one more cabinet does not require the
  # entire run to be re-partitioned first.
  module FreeformScene
    module_function

    C = LayoutContract

    SCHEMA_ID = 'kcs.freeform_scene'.freeze
    SCENE_VERSION = 1
    CATEGORY = 'Freeform Kitchen'.freeze
    MAX_RUN_LENGTH_MM = 60_000.0
    MAX_COORDINATE_MM = 1_000_000_000.0
    MAX_RUNS = 16
    MAX_PLACEMENTS = 2_000
    MAX_OPEN_REGIONS = 2_000
    MAX_JOINS = 32
    MAX_METADATA_ENTRIES = 2_000
    MAX_CABINET_DRAWERS = C::MAX_CABINET_DRAWERS
    MAX_CABINET_SHELVES = C::MAX_CABINET_SHELVES
    MAX_ROWS_PER_PLACEMENT = 32
    MODEL_REFERENCE_KEYS = %w[
      appliance_model fixture_model cooktop_model hood_model waste_model
    ].freeze
    BLIND_PROFILE_KEYS = %w[
      product_model blind_profile blind_door_width_mm system_depth_mm
      body_depth_mm rail_depth_mm clearance_width_mm shelf_width_mm
      shelf_depth_mm corner_projection_mm frame_width_mm corner_setback_mm
      cover_panel_stock_width_mm cover_panel_fixed_width_mm filler_depth_mm
      fitting_clearance_mm
    ].freeze
    BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS =
      LayoutRecipe::BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS
    SHAPES = %w[straight l u galley g].freeze
    LEVELS = %w[base wall tall].freeze
    RUN_KINDS = %w[wall peninsula].freeze
    OCCUPIED_BANDS = %w[base wall].freeze
    SIDE_PANEL_MODES = %w[none end cover].freeze
    COLLISION_EPSILON_MM = 0.1
    JOIN_POINT_EPSILON_MM = 1.0

    DEFAULT_DIMENSIONS = {
      'base_height_mm' => 880.0,
      'cabinet_depth_mm' => 619.0,
      'carcass_thickness_mm' => 18.0,
      'wall_cabinet_height_mm' => 800.0,
      'wall_cabinet_depth_mm' => 389.0,
      'wall_mount_height_mm' => 1500.0,
      'min_wall_mount_clearance_above_worktop_mm' => 500.0,
      'worktop_thickness_mm' => 38.0,
      'front_thickness_mm' => 19.0,
      'plinth_height_mm' => 80.0,
      'tall_height_mm' => 2100.0
    }.freeze

    # Parse and normalize once at every Ruby boundary. Keeping this method
    # side-effect free makes the UI preview, real build, persistence, and tests
    # consume the same scene shape.
    def parse(raw)
      value = raw.is_a?(String) ? JSON.parse(raw) : raw
      raise ArgumentError, 'Freeform scene must be an object.' unless value.is_a?(Hash)

      normalize(value)
    end

    def normalize(raw)
      source = deep_copy(raw)
      schema = C.value_of(source, 'schema_id')
      unless schema.nil? || schema.to_s == SCHEMA_ID
        raise ArgumentError, "Unsupported freeform scene schema #{schema.inspect}."
      end
      version = C.value_of(source, 'scene_version')
      if !version.nil? &&
         (!version.is_a?(Numeric) || version.to_f != SCENE_VERSION.to_f)
        raise ArgumentError, "Unsupported freeform scene version #{version.inspect}."
      end

      settings = normalize_settings(source['build_settings'])
      dimensions = settings['resolved_dimensions']
      runs = normalize_runs(source['runs'], dimensions)
      raise ArgumentError, 'A freeform scene needs at least one run.' if runs.empty?

      run_ids = runs.each_with_object({}) { |run, result| result[run['id']] = true }
      joins = normalize_joins(source['joins'], runs)
      placements = normalize_placements(
        source['placements'], runs, run_ids, dimensions, joins, settings
      )
      open_regions = normalize_open_regions(
        source['open_regions'], runs, run_ids, placements
      )

      name = string_or(source['name'] || source[:name], 'Freeform Kitchen')
      if name.length > 120
        raise ArgumentError, 'Freeform scene name is too long (maximum 120 characters).'
      end
      room_input = normalize_metadata_hash(source, 'room_input')
      provenance = normalize_metadata_hash(source, 'provenance')
      %w[layout_preferences requested_layout_preferences].each do |key|
        nested = C.value_of(provenance, key)
        next if nested.nil? || nested.is_a?(Hash)

        raise ArgumentError, "Freeform provenance.#{key} must be an object."
      end
      scene = {
        'schema_id' => SCHEMA_ID,
        'scene_version' => SCENE_VERSION,
        'category' => CATEGORY,
        'name' => name,
        'shape' => normalize_shape(C.value_of(source, 'shape')),
        'build_settings' => settings,
        'runs' => runs,
        'placements' => placements,
        # Guides are derived display state. Never trust or retain an imported
        # guide array; stale/hostile records can disagree with the authoritative
        # runs and placements and can make the browser render unbounded data.
        'guides' => [],
        'open_regions' => open_regions,
        'joins' => joins,
        'room_input' => room_input,
        'provenance' => provenance
      }
      scene['freeform_scene_role'] = string_or(
        C.value_of(source, 'freeform_scene_role'), 'scene'
      )
      scene['guides'] = guides_for_normalized(scene)
      scene
    end

    def normalize_shape(value)
      shape = value.nil? ? 'straight' : value.to_s.strip.downcase
      shape = 'straight' if shape == 'linear'
      return shape if SHAPES.include?(shape)

      raise ArgumentError, "Unsupported freeform scene shape #{shape.inspect}."
    end

    def normalize_metadata_hash(source, key)
      value = C.value_of(source, key)
      return {} if value.nil?

      unless value.is_a?(Hash)
        raise ArgumentError, "Freeform #{key} must be an object."
      end
      if value.length > MAX_METADATA_ENTRIES
        raise ArgumentError,
              "Freeform #{key} supports at most #{MAX_METADATA_ENTRIES} entries."
      end

      deep_copy(value)
    end

    def assert_buildable!(scene)
      normalized = parse(scene)
      room_input = normalized['room_input'] || {}
      confirmation_present = room_input.key?('room_side_confirmed') ||
                             room_input.key?(:room_side_confirmed)
      if room_input['mode'].to_s == 'picked_run_edges' &&
         confirmation_present &&
         C.value_of(room_input, 'room_side_confirmed') != true
        raise ArgumentError,
              'Confirm which side of the selected lines the room is on before building.'
      end
      manufactured = normalized['placements'].reject do |entry|
        entry['front'].to_s == 'open'
      end
      if manufactured.empty?
        raise ArgumentError, 'Place at least one cabinet before generating the kitchen.'
      end

      unconfirmed = normalized['runs'].reject do |run|
        run['room_facing_normal_status'] == 'user_confirmed'
      end
      unless unconfirmed.empty?
        ids = unconfirmed.map { |run| run['id'] }.join(', ')
        raise ArgumentError,
              "Runs #{ids} still carry an inferred room-facing normal. Confirm which " \
              'side of each line the room is on before building; an unconfirmed ' \
              'normal would face the cabinets the wrong way.'
      end

      normalized
    end

    def buildable?(scene)
      !!assert_buildable!(scene)
    rescue StandardError
      KitchenCrafter.report_rescue('freeform_scene.rb:106')
      false
    end

    def placement_map(scene)
      parse(scene)['placements'].each_with_object({}) do |entry, result|
        result[entry['id']] = entry
      end
    end

    # Generate non-manufacturing drop guides. The browser may replace these as
    # the scene changes, but Ruby can also produce a complete preview for a
    # scene loaded from an older file or from a direct API call.
    def guides_for(scene)
      guides_for_normalized(parse(scene))
    end

    def band_clearance(run, level, ending)
      base = run["#{ending}_clearance_mm"].to_f
      wall = run["wall_#{ending}_clearance_mm"]
      return base if wall.nil? || level == 'base'
      level == 'tall' ? [base, wall.to_f].max : wall.to_f
    end

    def guides_for_normalized(normalized)
      dims = normalized['build_settings']['resolved_dimensions']
      normalized['runs'].each_with_object([]) do |run, result|
        start_mm = [run['start_clearance_mm'].to_f, 0.0].max
        finish_mm = [run['clear_length_mm'].to_f - run['end_clearance_mm'].to_f, start_mm].max
        bounded_scene_extent(start_mm, "Freeform run #{run['id']} start clearance")
        bounded_scene_extent(finish_mm, "Freeform run #{run['id']} guide extent")
        levels = run['kind'].to_s == 'wall' ? %w[base wall] : %w[base]
        levels.each do |level|
          start_mm = band_clearance(run, level, 'start')
          finish_mm = run['clear_length_mm'].to_f - band_clearance(run, level, 'end')
          # Browser placement snaps to 25 mm. Publish the first guide at the
          # same upward-safe grid point so accepting it never rounds backwards
          # into a structural corner clearance.
          cursor = ((start_mm - 0.000001) / 25.0).ceil * 25.0
          while cursor < finish_mm - 0.1
            width = [600.0, finish_mm - cursor].min
            result << guide_record(
              "Z#{result.length + 1}", run, level, cursor, width, dims
            )
            cursor += width
          end
        end
      end
    end

    def guide_record(id, run, level, position, width, dims)
      wall = level.to_s == 'wall'
      role = width.to_f < 599.9 ? 'remainder' : 'standard'
      # Older recommendation recipes may carry the former 600 mm wall default.
      # Freeform recommendations use the taller standard wall box by default;
      # an explicitly accepted catalog height can still be shorter or taller.
      wall_height = [dims['wall_cabinet_height_mm'].to_f, 800.0].max
      {
        'id' => id,
        'run_id' => run['id'],
        'level' => level,
        'position_mm' => position.to_f,
        'width_mm' => width.to_f,
        'height_mm' => wall ? wall_height : dims['base_height_mm'],
        'depth_mm' => wall ? dims['wall_cabinet_depth_mm'] : run['levels']['base']['cabinet_depth_mm'],
        'guide_role' => role,
        'recommended_kind' => role == 'remainder' ? 'filler' : 'cabinet'
      }
    end

    def normalize_settings(raw)
      unless raw.nil? || raw.is_a?(Hash)
        raise ArgumentError, 'Freeform build_settings must be an object.'
      end
      settings = raw.is_a?(Hash) ? deep_copy(raw) : {}
      raw_dimensions = settings['resolved_dimensions']
      unless raw_dimensions.nil? || raw_dimensions.is_a?(Hash)
        raise ArgumentError, 'Freeform resolved_dimensions must be an object.'
      end
      raw_dimensions ||= {}
      dimensions = DEFAULT_DIMENSIONS.merge(
        raw_dimensions.each_with_object({}) do |(key, value), result|
          result[key.to_s] = value
        end
      )
      DEFAULT_DIMENSIONS.each_pair do |key, fallback|
        begin
          value = dimensions[key]
          number = Float(value)
          minimum_ok = key == 'plinth_height_mm' ? number >= 0.0 : number > 0.0
          unless number.finite? && minimum_ok && number <= MAX_RUN_LENGTH_MM
            qualifier = key == 'plinth_height_mm' ? 'zero or more' : 'positive'
            raise ArgumentError,
                  "Freeform #{key} must be #{qualifier} and no more than " \
                  "#{MAX_RUN_LENGTH_MM.round} mm."
          end
        dimensions[key] = value.is_a?(Numeric) ? value : number
        rescue TypeError, ArgumentError, RangeError => error
          raise error if error.is_a?(ArgumentError) && error.message.start_with?('Freeform ')

          raise ArgumentError, "Freeform #{key} must be numeric."
        end
      end
      settings['resolved_dimensions'] = dimensions
      settings['style_id'] = string_or(settings['style_id'] || settings[:style_id], 'scandi')
      builder_options = settings['builder_options']
      unless builder_options.nil? || builder_options.is_a?(Hash)
        raise ArgumentError, 'Freeform builder_options must be an object.'
      end
      settings['builder_options'] = builder_options ? deep_copy(builder_options) : {}
      settings
    end

    def normalize_runs(raw_runs, dimensions)
      unless raw_runs.nil? || raw_runs.is_a?(Array)
        raise ArgumentError, 'Freeform runs must be an array.'
      end
      list = raw_runs || []
      if list.length > MAX_RUNS
        raise ArgumentError,
              "A freeform scene supports at most #{MAX_RUNS} runs."
      end
      used = {}
      list.each_with_index.map do |raw, index|
        unless raw.is_a?(Hash)
          raise ArgumentError, "Freeform run #{index + 1} must be an object."
        end
        source = raw
        id = normalized_id(C.value_of(source, 'id'), "R#{index + 1}")
        if used[id]
          raise ArgumentError, "Duplicate freeform run id #{id}."
        end
        used[id] = true
        direction = vector2(
          source['direction'], [1.0, 0.0],
          "Freeform run #{id} direction"
        )
        normal = vector2(
          source['room_facing_normal'],
          [direction[1], -direction[0]],
          "Freeform run #{id} room-facing normal"
        )
        C.assert_right_handed_placement!(id, direction, normal)
        raw_kind = C.value_of(source, 'kind')
        kind = raw_kind.nil? ? 'wall' : raw_kind.to_s.strip
        unless RUN_KINDS.include?(kind)
          raise ArgumentError,
                "Freeform run #{id} has unknown kind #{kind.inspect}."
        end
        length = bounded_scene_extent(
          positive(source['clear_length_mm'], 3000.0),
          "Freeform run #{id} length", true
        )
        start_clearance = bounded_scene_extent(
          nonnegative(source['start_clearance_mm'], 0.0),
          "Freeform run #{id} start clearance"
        )
        end_clearance = bounded_scene_extent(
          nonnegative(source['end_clearance_mm'], 0.0),
          "Freeform run #{id} end clearance"
        )
        if start_clearance + end_clearance > length + COLLISION_EPSILON_MM
          raise ArgumentError,
                "Freeform run #{id} structural clearances exceed its run length."
        end
        raw_normal_status = C.value_of(source, 'room_facing_normal_status')
        normal_status = if raw_normal_status.nil?
                          'inferred'
                        else
                          raw_normal_status.to_s.strip
                        end
        unless C::AUDIT_STATUSES.include?(normal_status)
          raise ArgumentError,
                "Freeform run #{id} has unknown room_facing_normal_status " \
                "#{normal_status.inspect}."
        end
        raw_levels = source['levels']
        unless raw_levels.nil? || raw_levels.is_a?(Hash)
          raise ArgumentError, "Freeform run #{id} levels must be an object."
        end
        levels = raw_levels ? deep_copy(raw_levels) : {}
        unless levels['base'].nil? || levels['base'].is_a?(Hash)
          raise ArgumentError, "Freeform run #{id} base level must be an object."
        end
        unless levels['wall'].nil? || levels['wall'].is_a?(Hash)
          raise ArgumentError, "Freeform run #{id} wall level must be an object."
        end
        base = levels['base'] || {}
        wall = levels['wall']
        if kind == 'peninsula' && !wall.nil?
          raise ArgumentError,
                "Freeform run #{id} is peninsula and cannot declare a wall level."
        end
        base['cabinet_depth_mm'] = bounded_scene_extent(
          positive(base['cabinet_depth_mm'], dimensions['cabinet_depth_mm']),
          "Freeform run #{id} base depth", true
        )
        base['module_ids_start_to_end'] = []
        base['spans_mm'] = []
        normalized = {
          'id' => id,
          'kind' => kind,
          'clear_length_mm' => length,
          'origin_mm' => point2(
            source['origin_mm'], [0.0, 0.0],
            "Freeform run #{id} origin"
          ),
          'direction' => direction,
          'room_facing_normal' => normal,
          'room_facing_normal_status' => normal_status,
          'source_run_id' => (C.value_of(source, 'source_run_id').nil? ? id : C.value_of(source, 'source_run_id')),
          'source' => (C.value_of(source, 'source').nil? ? 'freeform' : C.value_of(source, 'source')),
          'start_clearance_mm' => start_clearance,
          'end_clearance_mm' => end_clearance,
          'levels' => { 'base' => base }
        }
        if kind == 'wall' || wall
          wall ||= {}
          wall['mount_height_mm'] = bounded_scene_extent(
            positive(wall['mount_height_mm'], dimensions['wall_mount_height_mm']),
            "Freeform run #{id} wall mount height", true
          )
          clearance = C.wall_mount_clearance(dimensions, wall['mount_height_mm'])
          minimum = dimensions['min_wall_mount_clearance_above_worktop_mm'].to_f
          if clearance < minimum - COLLISION_EPSILON_MM
            raise ArgumentError,
                  "Freeform run #{id} mounts its wall band #{clearance} mm " \
                  "above the worktop, below the #{minimum} mm minimum."
          end
          wall['module_ids_start_to_end'] = []
          wall['spans_mm'] = []
          normalized['levels']['wall'] = wall
        end
        if kind == 'peninsula'
          raw_back_treatment = C.value_of(source, 'back_treatment')
          back_treatment = if raw_back_treatment.nil? || raw_back_treatment.to_s.strip.empty?
                             'panel'
                           else
                             raw_back_treatment.to_s.strip
                           end
          unless C::PENINSULA_BACK_TREATMENTS.include?(back_treatment)
            raise ArgumentError,
                  "Freeform peninsula run #{id} has unknown back_treatment " \
                  "#{back_treatment.inspect}."
          end

          raw_exposed_end = C.value_of(source, 'exposed_end')
          exposed_end = if raw_exposed_end.nil? || raw_exposed_end.to_s.strip.empty?
                          'finished_panel'
                        else
                          raw_exposed_end.to_s.strip
                        end
          unless C::PENINSULA_EXPOSED_ENDS.include?(exposed_end)
            raise ArgumentError,
                  "Freeform peninsula run #{id} has unknown exposed_end " \
                  "#{exposed_end.inspect}."
          end

          overhang = C.value_of(source, 'seating_overhang_mm')
          overhang = 0.0 if overhang.nil?
          overhang = bounded_scene_extent(
            overhang,
            "Freeform peninsula run #{id} seating overhang"
          )
          normalized['back_treatment'] = back_treatment
          normalized['exposed_end'] = exposed_end
          normalized['seating_overhang_mm'] = overhang
        else
          normalized['back_treatment'] = source['back_treatment'] if source.key?('back_treatment')
          normalized['exposed_end'] = source['exposed_end'] if source.key?('exposed_end')
          if source.key?('seating_overhang_mm')
            normalized['seating_overhang_mm'] = bounded_scene_extent(
              nonnegative(source['seating_overhang_mm'], 0.0),
              "Freeform run #{id} seating overhang"
            )
          end
        end
        normalized
      end
    end

    def normalize_placements(raw_placements, runs, run_ids, dimensions, joins = nil,
                             build_settings = nil)
      unless raw_placements.nil? || raw_placements.is_a?(Array)
        raise ArgumentError, 'Freeform placements must be an array.'
      end
      list = raw_placements || []
      if list.length > MAX_PLACEMENTS
        raise ArgumentError,
              "A freeform scene supports at most #{MAX_PLACEMENTS} placements."
      end
      used = {}
      run_map = runs.each_with_object({}) { |run, result| result[run['id'].to_s] = run }
      normalized = list.each_with_index.map do |raw, index|
        unless raw.is_a?(Hash)
          raise ArgumentError, "Freeform placement #{index + 1} must be an object."
        end
        source = deep_copy(raw)
        # Fixed blind-corner profiles own their complete footprint. Apply the
        # shared recipe canonicalizer before Free Design validates level, role,
        # dimensions, counts and collisions.
        source = LayoutRecipe.canonical_base_blind_drawer_door_source(
          source, index
        )
        if LayoutRecipe.base_blind_drawer_door_profile(source)
          BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS.each do |key|
            source.delete(key)
            source.delete(key.to_sym)
          end
        end
        id = unique_id(C.value_of(source, 'id'), used, "F#{index + 1}")
        used[id] = true
        run_id = (source['run_id'] || source[:run_id]).to_s.strip
        raise ArgumentError, "Freeform placement #{id} is missing run_id." if run_id.empty?
        unless run_ids[run_id]
          raise ArgumentError,
                "Freeform placement #{id} references unknown run #{run_id.inspect}."
        end
        raw_front = C.value_of(source, 'front')
        front = C.assert_front!(raw_front.nil? ? 'door' : raw_front.to_s.strip)
        fixed_fridge = %w[
          freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595
        ].include?(front)
        fixed_fridge_spec = C.fixed_fridge_spec_for_front(front)
        fixed_cooker = front == 'freestanding_cooker_600'
        fixed_washing_machine =
          front == 'freestanding_washing_machine_600'
        fixed_wall_hood = front == 'wall_mounted_hood_598'
        fixed_bar_fridge = front == 'under_counter_fridge'
        fixed_pullout_waste = front == 'pullout_waste_sorting_600'
        fixed_under_sink_waste =
          front == 'under_sink_waste_sorting_600'
        fixed_waste = fixed_pullout_waste || fixed_under_sink_waste
        pullout_pantry = front == 'pantry_pullout'
        level = if fixed_fridge || pullout_pantry
                  'tall'
                elsif fixed_cooker
                  'base'
                elsif fixed_washing_machine
                  'base'
                elsif fixed_wall_hood
                  'wall'
                elsif fixed_bar_fridge
                  'base'
                elsif fixed_waste
                  'base'
                elsif source['level'].nil?
                  'base'
                elsif LEVELS.include?(source['level'].to_s)
                  source['level'].to_s
                else
                  raise ArgumentError,
                        "Freeform placement #{id} has unknown level " \
                        "#{source['level'].inspect}."
                end
        if level == 'wall' && !run_map[run_id]['levels']['wall'].is_a?(Hash)
          raise ArgumentError,
                "Freeform placement #{id} requests the wall level on run #{run_id.inspect}, " \
                'but that run cannot host wall cabinets.'
        end
        width = if fixed_fridge
                  fixed_fridge_spec['appliance_width_mm'].to_f +
                    2.0 * C::FRIDGE_AIR_GAP_MM
                elsif (fixed_waste || fixed_cooker || fixed_washing_machine ||
                       fixed_bar_fridge || fixed_wall_hood)
                  600.0
                else
                  positive(source['width_mm'], 600.0)
                end
        height_default = level == 'wall' ? dimensions['wall_cabinet_height_mm'] :
                         (level == 'tall' ? dimensions['tall_height_mm'] : dimensions['base_height_mm'])
        depth_default = level == 'wall' ? dimensions['wall_cabinet_depth_mm'] : run_map[run_id]['levels']['base']['cabinet_depth_mm']
        width = bounded_scene_extent(
          width, "Freeform placement #{id} width", true
        )
        position = bounded_scene_extent(
          nonnegative(source['position_mm'], 0.0),
          "Freeform placement #{id} position"
        )
        run_start = band_clearance(run_map[run_id], level, 'start')
        if position < run_start - COLLISION_EPSILON_MM
          raise ArgumentError,
                "Freeform placement #{id} starts before run #{run_id}'s " \
                "#{run_start.round(3)} mm structural clearance."
        end
        source['id'] = id
        source['run_id'] = run_id
        source['kind'] = if fixed_fridge
                           'refrigeration'
                         elsif pullout_pantry
                           'storage'
                         elsif fixed_cooker
                           'oven'
                         elsif fixed_washing_machine
                           'laundry'
                         elsif fixed_wall_hood
                           'hood'
                         elsif fixed_bar_fridge
                           'refrigeration'
                         elsif fixed_pullout_waste
                           'waste'
                         elsif fixed_under_sink_waste
                           'sink'
                         else
                           string_or(C.value_of(source, 'kind'), 'storage')
                         end
        source['kind'] = C.assert_kind!(source['kind'])
        source['level'] = C.assert_module_level!(source['kind'], level)
        source['front'] = front
        source['width_mm'] = width
        source['height_mm'] = if fixed_fridge
                                fixed_fridge_spec['height_mm'].to_f
                              elsif fixed_wall_hood
                                630.0
                              elsif fixed_cooker
                                900.0
                              elsif fixed_washing_machine
                                850.0
                              elsif fixed_bar_fridge
                                [positive(source['height_mm'], height_default),
                                 820.0].max
                              else
                                positive(source['height_mm'], height_default)
                              end
        source['depth_mm'] = if fixed_fridge
                               fixed_fridge_spec['depth_mm'].to_f
                             elsif fixed_wall_hood
                               471.0
                             elsif fixed_cooker
                               600.0
                             elsif fixed_washing_machine
                               659.0
                             elsif fixed_bar_fridge
                               [positive(source['depth_mm'], depth_default),
                                580.0 + dimensions['front_thickness_mm'].to_f].max
                             else
                               positive(source['depth_mm'], depth_default)
                             end
        source['height_mm'] = bounded_scene_extent(
          source['height_mm'], "Freeform placement #{id} height", true
        )
        source['depth_mm'] = bounded_scene_extent(
          source['depth_mm'], "Freeform placement #{id} depth", true
        )
        if fixed_waste
          minimum_height = if fixed_under_sink_waste
                             [710.0,
                              dimensions['plinth_height_mm'].to_f + 630.0].max
                           else
                             650.0
                           end
          source['height_mm'] = [source['height_mm'], minimum_height].max
          source['depth_mm'] = [source['depth_mm'], 597.0].max
          # The fixed-product envelope is derived after the initial scene
          # bounds check. Re-apply the bound here so a corrupted but otherwise
          # accepted setting (for example, an extremely tall plinth) cannot
          # manufacture a placement beyond the scene safety limit.
          source['height_mm'] = bounded_scene_extent(
            source['height_mm'], "Freeform placement #{id} height", true
          )
          source['depth_mm'] = bounded_scene_extent(
            source['depth_mm'], "Freeform placement #{id} depth", true
          )
        end
        rows = source.key?('rows') ? source['rows'] : source[:rows]
        unless rows.nil?
          unless %w[custom display].include?(front)
            raise ArgumentError,
                  "Freeform placement #{id} may carry rows only with a custom or display front."
          end
          unless rows.is_a?(Array) && !rows.empty?
            raise ArgumentError,
                  "Freeform placement #{id} rows must be a non-empty array."
          end
          if rows.length > MAX_ROWS_PER_PLACEMENT
            raise ArgumentError,
                  "Freeform placement #{id} supports at most " \
                  "#{MAX_ROWS_PER_PLACEMENT} custom rows."
          end
          source['rows'] = rows.each_with_index.map do |row, row_index|
            unless row.is_a?(Hash)
              raise ArgumentError,
                    "Freeform placement #{id} row #{row_index + 1} must be an object."
            end
            row_type = (row['type'] || row[:type]).to_s
            unless %w[door drawer open oven].include?(row_type)
              raise ArgumentError,
                    "Freeform placement #{id} row #{row_index + 1} has unknown type " \
                    "#{row_type.inspect}."
            end
            height = bounded_scene_extent(
              row['height'] || row[:height],
              "Freeform placement #{id} row #{row_index + 1} height", true
            )
            minimum_height = row_type == 'oven' ? 180.0 : 50.0
            if height < minimum_height
              raise ArgumentError,
                    "Freeform placement #{id} row #{row_index + 1} must be at " \
                    "least #{minimum_height.round} mm high."
            end
            normalized_row = { 'type' => row_type, 'height' => height }
            shelves = row.key?('shelves') ? row['shelves'] : row[:shelves]
            unless shelves.nil?
              shelves = integer(shelves, -1)
              if shelves < 0 || shelves > MAX_CABINET_SHELVES
                raise ArgumentError,
                      "Freeform placement #{id} row #{row_index + 1} supports at most " \
                      "#{MAX_CABINET_SHELVES} shelves."
              end
              normalized_row['shelves'] = shelves
            end
            row_style = (row['style'] || row[:style]).to_s
            if row_style.length > 80
              raise ArgumentError,
                    "Freeform placement #{id} row #{row_index + 1} style is too long."
            end
            normalized_row['style'] = row_style unless row_style.empty?
            normalized_row
          end
          source.delete(:rows)
          plinth = source['level'] == 'wall' ? 0.0 : dimensions['plinth_height_mm'].to_f
          body_height = source['height_mm'].to_f - plinth
          row_total = source['rows'].inject(0.0) { |sum, row| sum + row['height'] }
          if body_height <= 0.0 || (row_total - body_height).abs > 0.001
            raise ArgumentError,
                  "Freeform placement #{id} custom rows total #{row_total} mm but its " \
                  "front body is #{body_height} mm high."
          end
        end
        source['position_mm'] = position
        label = source['label']
        unless label.nil?
          label = label.to_s.strip
          raise ArgumentError,
                "Freeform placement #{id} label is too long (maximum 80 characters)." if label.length > 80
          if label.empty?
            source.delete('label')
          else
            source['label'] = label
          end
        end
        %w[locked hidden].each do |key|
          next unless source.key?(key)
          value = source[key]
          unless value == true || value == false
            raise ArgumentError, "Freeform placement #{id} #{key} must be true or false."
          end
          source.delete(key) unless value
        end
        opening = source.key?('open') ? source['open'] : source[:open]
        unless opening.nil?
          begin
            opening = Float(opening)
          rescue TypeError, ArgumentError, RangeError
            raise ArgumentError,
                  "Freeform placement #{id} open must be numeric."
          end
          unless opening >= 0.0 && opening <= 100.0
            raise ArgumentError,
                  "Freeform placement #{id} open must be between 0 and 100."
          end
          source['open'] = opening
          source.delete(:open)
        end
        source['drawers'] = if pullout_pantry
                              0
                            elsif fixed_pullout_waste
                              2
                            elsif fixed_under_sink_waste
                              1
                            elsif fixed_fridge || fixed_cooker || fixed_washing_machine ||
                                  fixed_bar_fridge ||
                                  fixed_wall_hood
                              0
                            else
                              drawer_default = if %w[drawers pantry].include?(front)
                                                 3
                                               elsif %w[oven_housing oven_micro].include?(front)
                                                 2
                                               else
                                                 0
                                               end
                              integer(source['drawers'], drawer_default)
                            end
        source['shelves'] = (pullout_pantry || fixed_fridge || fixed_waste || fixed_cooker ||
                             fixed_bar_fridge ||
                             fixed_washing_machine || fixed_wall_hood) ? 0 :
          integer(source['shelves'], 1)
        if source['drawers'] < 0 || source['shelves'] < 0 ||
           source['drawers'] > MAX_CABINET_DRAWERS ||
           source['shelves'] > MAX_CABINET_SHELVES
          raise ArgumentError,
                "Freeform placement #{id} supports at most " \
                "#{MAX_CABINET_DRAWERS} drawers and #{MAX_CABINET_SHELVES} shelves, " \
                'and counts cannot be negative.'
        end
        if pullout_pantry || fixed_fridge || fixed_cooker ||
           fixed_washing_machine || fixed_wall_hood
          %w[hinge doors].each do |key|
            source.delete(key)
            source.delete(key.to_sym)
          end
        else
          hinge = source.key?('hinge') ? source['hinge'] : source[:hinge]
          unless hinge.nil?
            hinge = hinge.to_s
            unless %w[left right].include?(hinge)
              raise ArgumentError,
                    "Freeform placement #{id} hinge must be left or right."
            end
            source['hinge'] = hinge
            source.delete(:hinge)
          end
          if fixed_bar_fridge
            source.delete('doors')
            source.delete(:doors)
          else
            doors = source.key?('doors') ? source['doors'] : source[:doors]
            unless doors.nil?
              doors = doors.to_s
              unless %w[auto single double].include?(doors)
                raise ArgumentError,
                      "Freeform placement #{id} doors must be auto, single or double."
              end
              source['doors'] = doors
              source.delete(:doors)
            end
          end
        end
        if fixed_fridge || fixed_cooker || fixed_washing_machine || fixed_wall_hood ||
           fixed_bar_fridge
          %w[appliance_model fixture_model cooktop_model hood_model waste_model]
            .each do |key|
              source.delete(key)
              source.delete(key.to_sym)
            end
        end
        if fixed_pullout_waste
          source['waste_model'] = {
            'id' => 'generic_waste_sorting_40l', 'version' => 1
          }
        elsif fixed_under_sink_waste
          if !source.key?('fixture_model') || source['fixture_model'].nil?
            source['fixture_model'] = {
              'id' => 'apron_ceramic', 'version' => 1
            }
          end
          source['waste_model'] = {
            'id' => 'generic_under_sink_waste_20l', 'version' => 1
          }
        end
        raw_occupies = C.value_of(source, 'occupies_levels')
        unless fixed_fridge || raw_occupies.nil? || raw_occupies.is_a?(Array)
          raise ArgumentError,
                "Freeform placement #{id} occupies_levels must be an array."
        end
        occupies = fixed_fridge ? OCCUPIED_BANDS.dup : (raw_occupies || []).map(&:to_s).uniq
        unknown_bands = occupies.reject { |band| OCCUPIED_BANDS.include?(band) }
        unless unknown_bands.empty?
          raise ArgumentError,
                "Freeform placement #{id} has unknown occupied band " \
                "#{unknown_bands.first.inspect}."
        end
        occupies = (occupies + OCCUPIED_BANDS).uniq if level == 'tall'
        source['occupies_levels'] = occupies unless raw_occupies.nil? && occupies.empty?
        finishing = C.value_of(source, 'finishing_parts')
        unless finishing.nil?
          source['finishing_parts'] = normalize_finishing_parts(
            finishing, source, dimensions, "Freeform placement #{id}"
          )
          source.delete(:finishing_parts)
        end

        # Product references carry the same role and host-envelope contract in
        # Auto and Free Design. Reuse LayoutRecipe's authoritative module
        # normalizer after the free-placement fields have been canonicalized,
        # then copy back only the references: position and physical freeform
        # width remain owned by this scene contract.
        checked = LayoutRecipe.normalize_module(
          source, index, dimensions, build_settings
        )
        if checked['blind_profile'] == LayoutRecipe::WALL_BLIND_CORNER_PROFILE
          %w[width_mm height_mm depth_mm].each { |key| source[key] = checked[key] }
        end
        source['drawers'] = checked['drawers']
        source['shelves'] = checked['shelves']
        if checked.key?('drawer_profile')
          source['drawer_profile'] = checked['drawer_profile']
        else
          source.delete('drawer_profile')
          source.delete(:drawer_profile)
        end
        MODEL_REFERENCE_KEYS.each do |key|
          if checked.key?(key)
            source[key] = checked[key]
          else
            source.delete(key)
            source.delete(key.to_sym)
          end
        end
        BLIND_PROFILE_KEYS.each do |key|
          if checked.key?(key)
            source[key] = checked[key]
          else
            source.delete(key)
            source.delete(key.to_sym)
          end
        end
        source
      end

      assert_no_occupied_band_collisions!(normalized, runs, dimensions)

      # There is no hard unit count or planner maximum here. A cabinet beyond a
      # FREE run terminal grows that run to contain it. A joined end is
      # different: extending only its number leaves the connected wall or
      # peninsula at the old endpoint and lets geometry pass through it. Such a
      # topology change must go through the shape editor, which moves the whole
      # graph together.
      run_map = runs.each_with_object({}) { |run, result| result[run['id']] = run }
      normalized.each do |entry|
        run = run_map[entry['run_id']]
        next unless run

        finishing = entry['finishing_parts'] || {}
        thickness = finishing['panel_thickness_mm'].to_f
        left = %w[end cover].include?(finishing['left_side']) ? thickness : 0.0
        right = %w[end cover].include?(finishing['right_side']) ? thickness : 0.0
        if left > 0 && entry['position_mm'].to_f - left < band_clearance(run, entry['level'], 'start') - COLLISION_EPSILON_MM
          raise ArgumentError, "Freeform placement #{entry['id']} left panel extends outside the available run."
        end
        finish = entry['position_mm'].to_f + entry['width_mm'].to_f + right + band_clearance(run, entry['level'], 'end')
        bounded_scene_extent(
          finish, "Freeform placement #{entry['id']} run extent", true
        )
        if finish > run['clear_length_mm'].to_f + COLLISION_EPSILON_MM &&
           run_end_attached?(joins, run['id'])
          raise ArgumentError,
                "Freeform placement #{entry['id']} would extend joined end of run " \
                "#{run['id']}; resize the complete shape instead."
        end
        run['clear_length_mm'] = finish if finish > run['clear_length_mm'].to_f
      end
      normalized.sort_by { |entry| [entry['run_id'].to_s, entry['level'].to_s, entry['position_mm'].to_f, entry['id'].to_s] }
    end

    def assert_no_occupied_band_collisions!(placements, runs, dimensions)
      run_map = runs.each_with_object({}) { |run, result| result[run['id'].to_s] = run }
      placements.each_with_index do |left, index|
        placements[(index + 1)..-1].to_a.each do |right|
          shared_bands = occupied_bands(left) & occupied_bands(right)
          next if left['front'].to_s == 'open' || right['front'].to_s == 'open'

          left_boxes = placement_footprints(
            left, run_map[left['run_id'].to_s], dimensions
          )
          right_boxes = placement_footprints(
            right, run_map[right['run_id'].to_s], dimensions
          )
          overlap = if shared_bands.empty?
                      left_solids = placement_collision_solids(
                        left, run_map[left['run_id'].to_s], dimensions
                      )
                      right_solids = placement_collision_solids(
                        right, run_map[right['run_id'].to_s], dimensions
                      )
                      left_solids.any? do |left_solid|
                        right_solids.any? do |right_solid|
                          vertical_intervals_overlap?(
                            left_solid[:vertical], right_solid[:vertical]
                          ) && footprints_overlap?(
                            left_solid[:footprint], right_solid[:footprint]
                          )
                        end
                      end
                    else
                      left_boxes.any? do |left_box|
                        right_boxes.any? do |right_box|
                          footprints_overlap?(left_box, right_box)
                        end
                      end
                    end
          next unless overlap

          location = if left['run_id'].to_s == right['run_id'].to_s
                       "on run #{left['run_id']}"
                     else
                       "between runs #{left['run_id']} and #{right['run_id']}"
                     end
          envelope = if shared_bands.empty?
                       'with an overlapping vertical envelope'
                     else
                       "in occupied #{shared_bands.join(' and ')} band"
                     end
          raise ArgumentError,
                "Freeform placements #{left['id']} and #{right['id']} overlap " \
                "#{location} #{envelope}."
        end
      end
    end
    private_class_method :guides_for_normalized

    def placement_vertical_interval(entry, run, dimensions)
      bottom = 0.0
      if entry['level'].to_s == 'wall'
        wall = ((run || {})['levels'] || {})['wall'] || {}
        bottom = wall['mount_height_mm'] || dimensions['wall_mount_height_mm']
        bottom = bottom.to_f
        if entry['front'].to_s == 'wall_mounted_hood_598'
          worktop_top = dimensions['base_height_mm'].to_f +
                        dimensions['worktop_thickness_mm'].to_f
          bottom = [bottom, worktop_top + 650.0].max
        end
      end
      top = bottom + entry['height_mm'].to_f
      if entry['level'] == 'base' && !%w[open freestanding_cooker_600 freestanding_washing_machine_600].include?(entry['front'])
        top += dimensions['worktop_thickness_mm'].to_f
      end
      [bottom, top]
    end

    def vertical_intervals_overlap?(left, right)
      left[1] > right[0] + COLLISION_EPSILON_MM &&
        right[1] > left[0] + COLLISION_EPSILON_MM
    end

    def placement_collision_solids(entry, run, dimensions)
      vertical = placement_vertical_interval(entry, run, dimensions)
      solids = placement_footprints(entry, run, dimensions).map do |footprint|
        { footprint: footprint, vertical: vertical }
      end

      finishing = entry['finishing_parts']
      return solids unless finishing.is_a?(Hash) && finishing['upstand'] == true

      direction = run['direction'].map(&:to_f)
      normal = run['room_facing_normal'].map(&:to_f)
      away = [-normal[0], -normal[1]]
      depth = entry['depth_mm'].to_f
      thickness = [finishing['upstand_thickness_mm'].to_f, depth].min
      return solids unless thickness > 0.0

      footprint = placement_rectangle(
        run['origin_mm'].map(&:to_f), direction, away,
        entry['position_mm'].to_f, entry['width_mm'].to_f,
        [depth - thickness, 0.0].max, thickness
      )
      bottom = entry['height_mm'].to_f +
               dimensions['worktop_thickness_mm'].to_f
      solids << {
        footprint: footprint,
        vertical: [bottom, bottom + finishing['upstand_height_mm'].to_f]
      }
      solids
    end

    def placement_footprints(entry, run, dimensions)
      direction = run['direction'].map(&:to_f)
      normal = run['room_facing_normal'].map(&:to_f)
      away = [-normal[0], -normal[1]]
      along = entry['position_mm'].to_f
      width = entry['width_mm'].to_f
      depth = entry['depth_mm'].to_f
      offset = 0.0
      if entry['level'].to_s == 'wall'
        base_depth = ((run['levels'] || {})['base'] || {})['cabinet_depth_mm']
        base_depth = DEFAULT_DIMENSIONS['cabinet_depth_mm'] if base_depth.nil?
        offset = base_depth.to_f - depth
      end
      origin = run['origin_mm'].map(&:to_f)
      footprints = [placement_rectangle(
        origin, direction, away, along, width, offset, depth
      )]

      # The current wall blind-corner is not an oversized rectangle. Its
      # 389 mm body shares the ordinary wall datum and a narrow 85 mm return
      # reaches toward the 475 mm perpendicular interface. Model that return as
      # a second footprint so free-placement collision checks match Builder.
      if entry['level'].to_s == 'wall' &&
         entry['kind'].to_s == 'blind_corner' &&
         entry['blind_profile'].to_s == 'wall_blind_corner_875_v2'
        cover_thickness = 16.0
        filler_depth = (entry['filler_depth_mm'] || 85.0).to_f
        neighbor_depth = (dimensions['wall_cabinet_depth_mm'] || depth).to_f
        return_along = if entry['handedness'].to_s == 'right'
                         neighbor_depth - cover_thickness
                       else
                         width - neighbor_depth
                       end
        footprints << placement_rectangle(
          origin, direction, away, along + return_along, cover_thickness,
          offset - filler_depth, filler_depth
        )
      end

      finishing = entry['finishing_parts']
      if finishing.is_a?(Hash)
        thickness = finishing['panel_thickness_mm'].to_f
        front_depth = (dimensions['front_thickness_mm'] || 19.0).to_f
        %w[left right].each do |side|
          mode = finishing["#{side}_side"].to_s
          next unless %w[end cover].include?(mode)

          panel_start = mode == 'cover' ? 0.0 : [front_depth, depth].min
          panel_depth = depth - panel_start
          next unless thickness > 0.0 && panel_depth > 0.0

          panel_along = side == 'left' ? along - thickness : along + width
          footprints << placement_rectangle(
            origin, direction, away, panel_along, thickness,
            offset + panel_start, panel_depth
          )
        end
      end
      footprints
    end

    def placement_rectangle(origin, direction, away, along, width, depth_offset, depth)
      start = [origin[0] + direction[0] * along + away[0] * depth_offset,
               origin[1] + direction[1] * along + away[1] * depth_offset]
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

    def footprints_overlap?(left, right)
      axes = [left, right].flat_map do |points|
        (0..1).map do |index|
          edge = [points[index + 1][0] - points[index][0],
                  points[index + 1][1] - points[index][1]]
          length = Math.hypot(edge[0], edge[1])
          next if !length.finite? || length <= 0.000001

          [-edge[1] / length, edge[0] / length]
        end
      end.compact
      axes.all? do |axis|
        left_values = left.map { |point| point[0] * axis[0] + point[1] * axis[1] }
        right_values = right.map { |point| point[0] * axis[0] + point[1] * axis[1] }
        left_values.max > right_values.min + COLLISION_EPSILON_MM &&
          right_values.max > left_values.min + COLLISION_EPSILON_MM
      end
    end

    # Dismissed recommendation fragments are room-design state, not
    # manufacturing parts. They are deliberately narrow records so an older
    # scene can omit them and still receive the normal guide set.
    def normalize_open_regions(raw_regions, runs, run_ids, placements = [])
      unless raw_regions.nil? || raw_regions.is_a?(Array)
        raise ArgumentError, 'Freeform open_regions must be an array.'
      end
      list = raw_regions || []
      if list.length > MAX_OPEN_REGIONS
        raise ArgumentError,
              "A freeform scene supports at most #{MAX_OPEN_REGIONS} open regions."
      end
      run_map = runs.each_with_object({}) { |run, result| result[run['id']] = run }
      normalized = list.each_with_index.map do |raw, index|
        unless raw.is_a?(Hash)
          raise ArgumentError,
                "Freeform open region #{index + 1} must be an object."
        end
        source = deep_copy(raw)
        run_id = (source['run_id'] || source[:run_id]).to_s.strip
        raise ArgumentError, "Freeform open region #{index + 1} is missing run_id." if run_id.empty?
        unless run_ids[run_id]
          raise ArgumentError,
                "Freeform open region #{index + 1} references unknown run #{run_id.inspect}."
        end

        level = string_or(C.value_of(source, 'level'), 'base')
        unless %w[base wall].include?(level)
          raise ArgumentError,
                "Freeform open region #{index + 1} has unknown level #{level.inspect}."
        end
        if level == 'wall' && !run_map[run_id]['levels'].key?('wall')
          raise ArgumentError,
                "Freeform open region #{index + 1} needs a wall-capable run."
        end

        position = bounded_scene_extent(
          nonnegative(source['position_mm'], 0.0),
          "Freeform open region #{index + 1} position"
        )
        run_start = band_clearance(run_map[run_id], level, 'start')
        if position < run_start - COLLISION_EPSILON_MM
          raise ArgumentError,
                "Freeform open region #{index + 1} starts before run #{run_id}'s " \
                "#{run_start.round(3)} mm structural clearance."
        end
        width = bounded_scene_extent(
          positive(source['width_mm'], 0.0),
          "Freeform open region #{index + 1} width"
        )
        raise ArgumentError, "Freeform open region #{index + 1} needs a positive width." if width <= 0.0
        bounded_scene_extent(
          position + width,
          "Freeform open region #{index + 1} extent", true
        )
        run_finish = run_map[run_id]['clear_length_mm'].to_f -
                     band_clearance(run_map[run_id], level, 'end')
        if position + width > run_finish + COLLISION_EPSILON_MM
          raise ArgumentError,
                "Freeform open region #{index + 1} extends beyond run #{run_id}'s " \
                'editable guide extent.'
        end
        region = {
          'run_id' => run_id,
          'level' => level,
          'position_mm' => position,
          'width_mm' => width
        }
        source_guide_id = source['source_guide_id'] || source[:source_guide_id]
        region['source_guide_id'] = source_guide_id.to_s unless source_guide_id.nil?
        region
      end
      canonicalize_open_regions(normalized, placements)
    end

    # A dismissed recommendation is meaningful only while that interval is
    # physically empty. Merge duplicate/overlapping dismissal records, then
    # split them around real placements. Otherwise removing a cabinet later can
    # leave a permanent invisible hole where its guide should return.
    def canonicalize_open_regions(regions, placements)
      merged = []
      regions.sort_by do |region|
        [region['run_id'], region['level'], region['position_mm']]
      end.each do |region|
        previous = merged.last
        start = region['position_mm'].to_f
        finish = start + region['width_mm'].to_f
        if previous && previous['run_id'] == region['run_id'] &&
           previous['level'] == region['level'] &&
           start <= previous['position_mm'].to_f +
                    previous['width_mm'].to_f + COLLISION_EPSILON_MM
          previous_finish = previous['position_mm'].to_f +
                            previous['width_mm'].to_f
          previous['width_mm'] = [previous_finish, finish].max -
                                 previous['position_mm'].to_f
          if previous['source_guide_id'].to_s != region['source_guide_id'].to_s
            previous.delete('source_guide_id')
          end
        else
          merged << deep_copy(region)
        end
      end

      Array(placements).each do |placement|
        next if placement['front'].to_s == 'open'

        levels = ([placement['level']] + Array(placement['occupies_levels']))
                 .map(&:to_s).uniq
        cut_start = placement['position_mm'].to_f
        cut_finish = cut_start + placement['width_mm'].to_f
        merged = merged.each_with_object([]) do |region, result|
          unless region['run_id'].to_s == placement['run_id'].to_s &&
                 levels.include?(region['level'].to_s)
            result << region
            next
          end

          start = region['position_mm'].to_f
          finish = start + region['width_mm'].to_f
          if cut_finish <= start + COLLISION_EPSILON_MM ||
             cut_start >= finish - COLLISION_EPSILON_MM
            result << region
            next
          end
          if cut_start > start + COLLISION_EPSILON_MM
            left = deep_copy(region)
            left['width_mm'] = cut_start - start
            result << left
          end
          if cut_finish < finish - COLLISION_EPSILON_MM
            right = deep_copy(region)
            right['position_mm'] = cut_finish
            right['width_mm'] = finish - cut_finish
            result << right
          end
        end
      end
      if merged.length > MAX_OPEN_REGIONS
        raise ArgumentError,
              "A freeform scene supports at most #{MAX_OPEN_REGIONS} open regions."
      end
      merged
    end

    def normalize_joins(raw_joins, runs)
      unless raw_joins.nil? || raw_joins.is_a?(Array)
        raise ArgumentError, 'Freeform joins must be an array.'
      end
      list = raw_joins || []
      if list.length > MAX_JOINS
        raise ArgumentError,
              "A freeform scene supports at most #{MAX_JOINS} joins."
      end
      run_map = runs.each_with_object({}) { |run, result| result[run['id'].to_s] = run }
      seen = {}
      normalized = list.each_with_index.map do |raw, index|
        unless raw.is_a?(Hash)
          raise ArgumentError, "Freeform join #{index + 1} must be an object."
        end

        join = deep_copy(raw)
        id = (join['id'] || join[:id]).to_s.strip
        raise ArgumentError, "Freeform join #{index + 1} is missing an id." if id.empty?
        raise ArgumentError, "Duplicate freeform join id #{id.inspect}." if seen[id]
        seen[id] = true

        type = (join['type'] || join[:type]).to_s
        unless C.join_type?(type)
          raise ArgumentError, "Freeform join #{id} has unknown type #{type.inspect}."
        end

        referenced = join['run_ids'] || join[:run_ids]
        unless referenced.is_a?(Array) && referenced.length == 2
          raise ArgumentError,
                "Freeform join #{id} must reference exactly two runs."
        end
        referenced = referenced.map(&:to_s)
        if referenced.uniq.length != referenced.length
          raise ArgumentError, "Freeform join #{id} must reference two different runs."
        end
        unknown = referenced.reject { |run_id| run_map[run_id] }
        unless unknown.empty?
          raise ArgumentError,
                "Freeform join #{id} references unknown run #{unknown.first.inspect}."
        end

        peninsula_ids = referenced.select do |run_id|
          run_map[run_id]['kind'].to_s == 'peninsula'
        end
        if type.start_with?('peninsula_')
          unless peninsula_ids.length == 1 && referenced.length == 2
            raise ArgumentError,
                  "Freeform join #{id} must connect one wall run to one peninsula run."
          end
          wall_id = (referenced - peninsula_ids).first
          unless run_map[wall_id]['kind'].to_s == 'wall'
            raise ArgumentError,
                  "Freeform join #{id} must connect one wall run to one peninsula run."
          end
        elsif peninsula_ids.any?
          raise ArgumentError,
                "Freeform inside-corner join #{id} may connect only wall runs."
        end

        raw_ends = join['run_ends'] || join[:run_ends]
        unless raw_ends.is_a?(Hash)
          raise ArgumentError, "Freeform join #{id} is missing run_ends."
        end
        ends = {}
        referenced.each do |run_id|
          ending = (raw_ends[run_id] || raw_ends[run_id.to_sym]).to_s
          allowed = if type == 'peninsula_tee' &&
                       run_map[run_id]['kind'].to_s == 'wall'
                      %w[middle]
                    else
                      %w[start end]
                    end
          unless allowed.include?(ending)
            raise ArgumentError,
                  "Freeform join #{id} run_ends[#{run_id}] must be " \
                  "#{allowed.join(' or ')}."
          end
          ends[run_id] = ending
        end

        if type == 'peninsula_tee'
          parent_id = referenced.detect { |run_id| run_map[run_id]['kind'].to_s == 'wall' }
          raw_attachment = join['attachment_mm'] || join[:attachment_mm]
          value = raw_attachment.is_a?(Hash) ?
                    (raw_attachment[parent_id] || raw_attachment[parent_id.to_sym]) :
                    raw_attachment
          begin
            attachment = Float(value)
          rescue ArgumentError, TypeError
            raise ArgumentError, "Freeform join #{id} needs a numeric attachment_mm."
          end
          unless attachment.finite? && attachment > 0.0 &&
                 attachment < run_map[parent_id]['clear_length_mm'].to_f
            raise ArgumentError,
                  "Freeform join #{id} attachment_mm must lie inside run #{parent_id}."
          end
          join['attachment_mm'] = { parent_id => attachment }
        end

        levels = normalize_join_levels(
          join['levels'] || join[:levels], id, referenced, ends, run_map
        )
        join['id'] = id
        join['type'] = type
        join['run_ids'] = referenced
        join['run_ends'] = ends
        join['levels'] = levels
        if type == 'inside_corner'
          first, second = referenced.map { |rid| run_end_point(run_map[rid], ends[rid]) }
          distance = Math.hypot(first[0] - second[0], first[1] - second[1])
          if distance > JOIN_POINT_EPSILON_MM
            raise ArgumentError, "Freeform inside corner #{id} has disconnected endpoints #{distance.round(3)} mm apart."
          end
        end
        validate_peninsula_join_point!(join, run_map) if type.start_with?('peninsula_')
        join
      end
      validate_join_graph!(normalized, runs)
    end

    def normalize_join_levels(raw, join_id, run_ids, ends, run_map)
      unless raw.is_a?(Hash) && !raw.empty?
        raise ArgumentError, "Freeform join #{join_id} must declare at least one level."
      end

      normalized = {}
      raw.each_pair do |raw_level, raw_body|
        level = raw_level.to_s
        unless %w[base wall].include?(level)
          raise ArgumentError,
                "Freeform join #{join_id} declares unknown level #{level.inspect}."
        end
        unless raw_body.is_a?(Hash)
          raise ArgumentError,
                "Freeform join #{join_id} level #{level} must be an object."
        end
        takeoff = raw_body['takeoff_mm'] || raw_body[:takeoff_mm]
        unless takeoff.is_a?(Hash)
          raise ArgumentError,
                "Freeform join #{join_id} level #{level} is missing takeoff_mm."
        end

        normalized_takeoffs = {}
        run_ids.each do |run_id|
          unless run_map[run_id]['levels'].key?(level)
            raise ArgumentError,
                  "Freeform join #{join_id} declares #{level} on run #{run_id}, " \
                  'which cannot host that level.'
          end
          value = takeoff[run_id] || takeoff[run_id.to_sym]
          if value.nil?
            raise ArgumentError,
                  "Freeform join #{join_id} level #{level} has no takeoff for run #{run_id}."
          end
          amount = bounded_scene_extent(
            value, "Freeform join #{join_id} #{level} takeoff for run #{run_id}"
          )
          normalized_takeoffs[run_id] = amount

          # Base takeoffs define the non-editable corner interval. Promote an
          # older scene's explicit run clearance to at least that amount before
          # placements normalize, so guides and final worktop geometry cannot
          # disagree about the same join.
          ending = ends[run_id]
          if level == 'wall' && %w[start end].include?(ending)
            run_map[run_id]["wall_#{ending}_clearance_mm"] = amount
          end
          if level == 'base' && %w[start end].include?(ending)
            key = ending == 'start' ? 'start_clearance_mm' : 'end_clearance_mm'
            run_map[run_id][key] = [run_map[run_id][key].to_f, amount].max
          end
        end
        body = deep_copy(raw_body)
        body['takeoff_mm'] = normalized_takeoffs
        normalized[level] = body
      end
      unless normalized.key?('base')
        raise ArgumentError, "Freeform join #{join_id} must declare a base level."
      end

      run_ids.each do |run_id|
        run = run_map[run_id]
        reserved = run['start_clearance_mm'].to_f + run['end_clearance_mm'].to_f
        next if reserved <= run['clear_length_mm'].to_f + COLLISION_EPSILON_MM

        raise ArgumentError,
              "Freeform join #{join_id} leaves no usable extent on run #{run_id}; " \
              'its structural clearances exceed the run length.'
      end
      normalized
    end

    def validate_join_graph!(joins, runs)
      used_endpoints = {}
      joins.each do |join|
        join['levels'].each_key do |level|
          join['run_ids'].each do |run_id|
            ending = join['run_ends'][run_id]
            next unless %w[start end].include?(ending)

            key = [run_id, level, ending]
            if used_endpoints[key]
              raise ArgumentError,
                    "Freeform run #{run_id} has more than one #{level} join at its #{ending} end."
            end
            used_endpoints[key] = join['id']
          end
        end
      end

      runs.each do |run|
        next unless run['kind'].to_s == 'peninsula'

        related = joins.select do |join|
          join['type'].to_s.start_with?('peninsula_') &&
            join['run_ids'].include?(run['id'])
        end
        unless related.length == 1
          raise ArgumentError,
                "Freeform peninsula run #{run['id']} must have exactly one build join."
        end
      end
      joins
    end

    def validate_peninsula_join_point!(join, run_map)
      wall_id = join['run_ids'].detect do |run_id|
        run_map[run_id]['kind'].to_s == 'wall'
      end
      peninsula_id = (join['run_ids'] - [wall_id]).first
      wall = run_map[wall_id]
      peninsula = run_map[peninsula_id]
      wall_end = join['run_ends'][wall_id]
      peninsula_end = join['run_ends'][peninsula_id]
      wall_point = if wall_end == 'middle'
                     distance = join['attachment_mm'][wall_id].to_f
                     point_along_run(wall, distance)
                   else
                     run_end_point(wall, wall_end)
                   end
      peninsula_point = run_end_point(peninsula, peninsula_end)
      distance = Math.hypot(
        wall_point[0] - peninsula_point[0], wall_point[1] - peninsula_point[1]
      )
      return if distance <= JOIN_POINT_EPSILON_MM

      raise ArgumentError,
            "Freeform join #{join['id']} declares endpoints #{distance.round(3)} mm " \
            'apart; the peninsula attachment is disconnected.'
    end

    def run_end_point(run, ending)
      ending.to_s == 'start' ? run['origin_mm'].map(&:to_f) :
        point_along_run(run, run['clear_length_mm'].to_f)
    end

    def point_along_run(run, distance)
      origin = run['origin_mm'].map(&:to_f)
      direction = run['direction'].map(&:to_f)
      [origin[0] + direction[0] * distance,
       origin[1] + direction[1] * distance]
    end

    def run_end_attached?(joins, run_id)
      (joins || []).any? do |join|
        ending = (join['run_ends'] || {})[run_id.to_s].to_s
        ending == 'end' || ending == 'both'
      end
    end

    def occupied_bands(entry)
      bands = []
      level = entry['level'].to_s
      bands << level if OCCUPIED_BANDS.include?(level)
      bands.concat(OCCUPIED_BANDS) if level == 'tall'
      occupies = entry['occupies_levels']
      bands.concat(occupies.map(&:to_s)) if occupies.is_a?(Array)
      bands.select { |band| OCCUPIED_BANDS.include?(band) }.uniq
    end

    # Optional finish boards use the same compact module-local contract as the
    # exact-width Configurator recipe. Keeping the validation here means a
    # scratch scene cannot reach Builder with a panel on a filler/fixed product
    # or an upstand floating above a wall cabinet.
    def normalize_finishing_parts(raw, entry, dimensions, label)
      raise ArgumentError, "#{label} finishing_parts must be an object." unless raw.is_a?(Hash)

      left = string_or(C.value_of(raw, 'left_side'), 'none')
      right = string_or(C.value_of(raw, 'right_side'), 'none')
      [left, right].each do |mode|
        next if SIDE_PANEL_MODES.include?(mode)

        raise ArgumentError,
              "#{label} has unknown side-panel mode #{mode.inspect}."
      end

      upstand = raw.key?('upstand') ? raw['upstand'] : raw[:upstand]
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

    def bounded_scene_extent(value, label, positive_only = false)
      number = Float(value)
      minimum_ok = positive_only ? number > 0.0 : number >= 0.0
      unless number.finite? && minimum_ok && number <= MAX_RUN_LENGTH_MM
        qualifier = positive_only ? 'positive and ' : ''
        raise ArgumentError,
              "#{label} must be #{qualifier}no more than #{MAX_RUN_LENGTH_MM.round} mm."
      end
      number
    rescue TypeError, ArgumentError, RangeError => error
      raise error if error.is_a?(ArgumentError) && error.message.start_with?(label)

      raise ArgumentError, "#{label} must be numeric."
    end

    def deep_copy(value)
      JSON.parse(JSON.generate(value))
    end

    def string_or(value, fallback)
      text = value.to_s.strip
      text.empty? ? fallback : text
    end

    def unique_id(value, used, fallback)
      base = normalized_id(value, fallback)
      base = fallback if base.empty?
      candidate = base
      suffix = 2
      while used[candidate]
        candidate = "#{base}_#{suffix}"
        suffix += 1
      end
      candidate
    end

    def normalized_id(value, fallback)
      string_or(value, fallback).gsub(/[^A-Za-z0-9_]/, '')
    end

    def positive(value, fallback)
      return fallback.to_f if value.nil?

      number = Float(value)
      unless number.finite? && number > 0.0
        raise ArgumentError, 'Freeform numeric value must be finite and positive.'
      end
      number
    rescue TypeError, ArgumentError, RangeError
      raise ArgumentError, 'Freeform numeric value must be finite and positive.'
    end

    def nonnegative(value, fallback)
      return fallback.to_f if value.nil?

      number = Float(value)
      unless number.finite? && number >= 0.0
        raise ArgumentError, 'Freeform numeric value must be finite and nonnegative.'
      end
      number
    rescue TypeError, ArgumentError, RangeError
      raise ArgumentError, 'Freeform numeric value must be finite and nonnegative.'
    end

    def integer(value, fallback)
      return fallback.to_i if value.nil?

      # `Integer(1.9)` truncates toward zero, which silently changes a custom
      # cabinet's geometry. Counts are a schema value, not a coercion point:
      # accept integer-looking numerics/strings only and reject fractions,
      # infinities, and negative values before they reach Builder.
      number = Float(value)
      unless number.finite? && number >= 0.0
        raise ArgumentError, 'Freeform count must be a nonnegative whole number.'
      end
      rounded = number.round
      unless (number - rounded).abs <= 0.000001
        raise ArgumentError, 'Freeform count must be a nonnegative whole number.'
      end
      rounded
    rescue TypeError, ArgumentError, RangeError
      raise ArgumentError, 'Freeform count must be a nonnegative whole number.'
    end

    def vector2(value, fallback, label = 'Freeform vector')
      candidate = value.nil? ? fallback : value
      unless candidate.is_a?(Array) && candidate.length >= 2
        raise ArgumentError, "#{label} must contain two numbers."
      end
      x = Float(candidate[0])
      y = Float(candidate[1])
      length = Math.sqrt((x * x) + (y * y))
      unless x.finite? && y.finite? && length.finite? && length > 0.000001
        raise ArgumentError, "#{label} must be a nonzero finite vector."
      end
      [x / length, y / length]
    rescue TypeError, ArgumentError, RangeError => error
      raise error if error.is_a?(ArgumentError) && error.message.start_with?(label)

      raise ArgumentError, "#{label} must contain two numbers."
    end

    def point2(value, fallback, label = 'Freeform point')
      candidate = value.nil? ? fallback : value
      unless candidate.is_a?(Array) && candidate.length >= 2
        raise ArgumentError, "#{label} must contain two numbers."
      end
      point = [Float(candidate[0]), Float(candidate[1])]
      unless point.all?(&:finite?)
        raise ArgumentError, "#{label} must contain finite numbers."
      end
      if point.any? { |coordinate| coordinate.abs > MAX_COORDINATE_MM }
        raise ArgumentError,
              "#{label} coordinates must be no more than " \
              "#{MAX_COORDINATE_MM.round} mm from the layout root."
      end
      point
    rescue TypeError, ArgumentError, RangeError => error
      raise error if error.is_a?(ArgumentError) && error.message.start_with?(label)

      raise ArgumentError, "#{label} must contain two numbers."
    end
  end
end

# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
require 'json'

module KitchenCrafter
  # Catalog starters are exact managed recipes, never planner recommendations.
  # This module owns data and arithmetic only; LayoutBuilder owns all geometry.
  module KitchenSets
    module_function

    C = LayoutContract
    DIMENSIONS = {
      'base_height_mm' => 880.0, 'plinth_height_mm' => 80.0,
      'cabinet_depth_mm' => 619.0, 'tall_height_mm' => 2280.0,
      'carcass_thickness_mm' => 18.0, 'front_thickness_mm' => 19.0,
      'worktop_thickness_mm' => 20.0, 'wall_cabinet_height_mm' => 800.0,
      'wall_cabinet_depth_mm' => 389.0, 'wall_mount_height_mm' => 1480.0,
      'min_wall_mount_clearance_above_worktop_mm' => 550.0
    }.freeze
    # Native base_blind_1270 / wall_me3002 connections replace the former
    # nominal square corners. Rows on L returns read from the corner outward.
    PRESETS = [
      ['linear_compact', 'Compact linear', 'straight',
       [['fridge',600],['storage',300],['sink',600],['prep',600],['hob',600],['storage',300]]],
      ['linear_family', 'Family linear', 'straight',
       [['fridge',600],['oven_tower',600],['storage',300],['sink',600],['prep',600],['cooktop',600],['storage',300]]],
      ['linear_large', 'Large linear', 'straight',
       [['fridge',600],['oven_micro',600],['storage',600],['sink',600],['prep',900],['cooktop',600],['storage',300]]],
      ['l_standard', 'Standard L', 'l',
       [['sink',600],['prep',530],['fridge',600]],
       [['storage',431],['hob',600],['storage',400]]],
      ['l_large', 'Large L', 'l',
       [['storage',530],['sink',600],['prep',600],['pantry',600]],
       [['storage',231],['cooktop',600],['storage',300],['oven_micro',600]]],
      ['l_split', 'Split-zone L', 'l',
       [['storage',230],['hob',600],['storage',300],['fridge',600]],
       [['storage',431],['sink',600],['storage',400]]],
      ['linear_medium_compact', 'Medium Compact', 'straight',
       [['fridge',600],['storage',450],['sink',600],['prep',750],['hob',600],['storage',300]]],
      ['linear_spacious_standard', 'Spacious Standard', 'straight',
       [['fridge',600],['oven_tower',600],['storage',300],['sink',600],['prep',900],['cooktop',600],['storage',300]]],
      ['linear_luxury', 'Luxury Linear', 'straight',
       [['fridge',600],['oven_micro',600],['pantry',600],['dishwasher',600],['sink',600],['prep',900],['cooktop',600],['storage',300]]],
      ['l_small_family', 'Small Family L', 'l',
       [['sink',600],['prep',830]],
       [['storage',431],['hob',600],['storage',400]]],
      ['l_extended_family', 'Extended Family L', 'l',
       [['sink',600],['prep',830],['fridge',600]],
       [['storage',231],['cooktop',600],['storage',300],['oven_micro',600]]],
      ['l_premium_large', 'Premium Large L', 'l',
       [['sink',600],['dishwasher',600],['prep',530],['cooktop',600],['storage',300]],
       [['storage',431],['oven_micro',600],['pantry',400],['fridge',600]]]
    ].freeze
    DESIGNS = {
      'linear_compact' => ['scandi', 'Compact essentials', 'closed'],
      'linear_family' => ['smooth', 'Eye-level oven with a compact working run', 'closed'],
      'linear_large' => ['shaker', 'Fridge and oven/combi tower with glazed storage', 'glass'],
      'l_standard' => ['scandi', 'Compact L with integrated fridge and undercounter oven', 'closed'],
      'l_large' => ['smooth', 'Pantry and oven/combi at opposite ends; separate refrigerator', 'closed'],
      'l_split' => ['smooth', 'Cooking and washing on separate wings', 'glass'],
      'linear_medium_compact' => ['scandi', 'Scandinavian work zone with full-height upper cabinets', 'closed'],
      'linear_spacious_standard' => ['shaker', 'Eye-level oven and wide preparation drawers', 'glass'],
      'linear_luxury' => ['smooth', 'Three-tower appliance bank and integrated dishwasher', 'glass'],
      'l_small_family' => ['scandi', 'Small L with wide prep drawers; separate refrigerator', 'closed'],
      'l_extended_family' => ['smooth', 'Appliance towers at the two outer terminals', 'closed'],
      'l_premium_large' => ['shaker', 'Oven/combi, pull-out pantry and fridge bank', 'glass']
    }.freeze
    ROLES = %w[fridge storage sink prep hob cooktop oven_tower oven_micro drawers pantry dishwasher].freeze
    FIXED_WIDTH_ROLES = %w[fridge sink hob cooktop oven_tower oven_micro dishwasher].freeze
    CUSTOM_ID_PATTERN = /\Auser_set_[0-9]+_[0-9]+\z/.freeze
    FRONT_STYLES = %w[scandi smooth shaker].freeze

    def custom_identity?(id)
      id.to_s == 'custom' || CUSTOM_ID_PATTERN.match(id.to_s) != nil
    end

    def definition_for(input)
      source = PRESETS.detect { |item| item[0] == input['preset_id'].to_s }
      return [source, DESIGNS[source[0]], false] if source && input['custom'] != true
      unless input['custom'] == true && custom_identity?(input['preset_id'])
        raise ArgumentError, 'Unknown kitchen set.'
      end
      name = input['name'].to_s.strip
      unless name.length.between?(1, 80) && name !~ /[\x00-\x1f\x7f]/
        raise ArgumentError, 'Give the set a name of 1 to 80 characters.'
      end
      shape = input['shape'].to_s
      raise ArgumentError, 'Choose a straight or L-shaped set.' unless %w[straight l].include?(shape)
      style = input['style_id'].to_s
      style = 'scandi' if style.empty?
      raise ArgumentError, 'Unknown set front style.' unless FRONT_STYLES.include?(style)
      upper = input['upper_design'].to_s
      upper = 'closed' if upper.empty?
      raise ArgumentError, 'Choose closed or glazed upper cabinets.' unless %w[closed glass].include?(upper)
      [[input['preset_id'].to_s, name, shape], [style, 'Your saved kitchen design', upper], true]
    end

    # Only composition and front style are persisted. All construction and
    # finish realization continues through the ordinary managed recipe path.
    def custom_catalog_item(payload)
      input = payload.is_a?(String) ? JSON.parse(payload) : payload
      raise ArgumentError, 'Custom set must be an object.' unless input.is_a?(Hash)
      source, design, custom = definition_for(input)
      raise ArgumentError, 'Only custom sets can be saved to the user library.' unless custom
      recipe(input)
      normalized = {
        'preset_id' => source[0], 'custom' => true, 'name' => source[1],
        'shape' => source[2], 'style_id' => design[0], 'upper_design' => design[2],
        'corner' => 'blind', 'rotation' => input['rotation'], 'uppers' => true,
        'rows' => input['rows'].map { |run| run.map { |row|
          { 'role' => row['role'], 'width_mm' => Float(row['width_mm']) }
        } }
      }
      { 'id' => source[0], 'name' => source[1], 'shape' => source[2], 'custom' => true,
        'style_id' => design[0], 'upper_design' => design[2],
        'description' => 'Your saved kitchen design',
        'separate_fridge' => normalized['rows'].flatten.none? { |row| row['role'] == 'fridge' },
        'draft' => normalized }
    end

    # Fit only configurable cabinets. Appliance hosts and native corner
    # takeoffs keep their published widths; a lineup that cannot fit is refused.
    def fit_to_lengths(payload, lengths)
      input = payload.is_a?(String) ? JSON.parse(payload) : C.deep_copy(payload)
      # Validate the cabinet records before fitting, but let the requested
      # lengths repair an oversized draft. The final recipe still passes the
      # complete layout/geometry contract below.
      validated_draft(input)
      unless lengths.is_a?(Array) && lengths.length == input['rows'].length
        raise ArgumentError, 'Supply one length for each kitchen run.'
      end
      input['rows'].each_with_index do |rows, index|
        target = Float(lengths[index])
        unless target.finite? && target > 0 && target <= LayoutRecipe::MAX_LAYOUT_LENGTH_MM
          raise ArgumentError, 'The drawn run length is outside the supported range.'
        end
        takeoff = input['rows'].length == 2 ? (index == 0 ? 1270.0 : corner_projection) : 0.0
        flexible = rows.select { |row| !FIXED_WIDTH_ROLES.include?(row['role']) }
        fixed = rows.reject { |row| flexible.include?(row) }.inject(takeoff) { |sum, row| sum + Float(row['width_mm']) }
        available = target - fixed
        unless available >= flexible.length * 200.0 - 0.001 && available <= flexible.length * 1200.0 + 0.001
          raise ArgumentError, "Run #{index + 1} cannot fit that length. Add or remove storage cabinets, or choose a different length."
        end
        if flexible.empty?
          raise ArgumentError, 'This run has no adjustable storage cabinets.' if available.abs > 0.001
          next
        end
        active = flexible.dup
        delta = available - flexible.inject(0.0) { |sum, row| sum + Float(row['width_mm']) }
        while delta.abs > 0.000001 && !active.empty?
          share = delta / active.length
          active.each do |row|
            previous = Float(row['width_mm'])
            row['width_mm'] = [[previous + share, 200.0].max, 1200.0].min
            delta -= row['width_mm'] - previous
          end
          active = active.select { |row| delta > 0 ? row['width_mm'] < 1200.0 : row['width_mm'] > 200.0 }
        end
      end
      recipe(input)
      input
    end

    def separate_fridge_preset?(source)
      [source[3], source[4]].compact.all? do |rows|
        rows.none? { |row| row[0] == 'fridge' }
      end
    end

    def catalog
      PRESETS.map do |entry|
        { 'id' => entry[0], 'name' => entry[1], 'shape' => entry[2],
          'separate_fridge' => separate_fridge_preset?(entry),
          'style_id' => DESIGNS[entry[0]][0], 'upper_design' => DESIGNS[entry[0]][2], 'description' => DESIGNS[entry[0]][1],
          'draft' => draft(entry[0]) }
      end
    end

    def draft(id, corner = 'blind')
      source = PRESETS.detect { |item| item[0] == id.to_s }
      raise ArgumentError, 'Unknown kitchen set.' unless source
      raise ArgumentError, 'Kitchen sets use the native catalog blind corner.' unless corner == 'blind'
      rows = [source[3], source[4]].compact.map do |run|
        run.map { |row| { 'role' => row[0], 'width_mm' => row[1].to_f } }
      end
      { 'preset_id' => id.to_s, 'corner' => 'blind', 'rows' => rows,
        'rotation' => 0, 'uppers' => true }
    end

    def corner_projection
      DIMENSIONS['cabinet_depth_mm'] + LayoutLPlanner::CORNER_CLEARANCE_MM
    end

    # Upgrade only this catalog family on rebuild, retaining all widths and
    # positions while aligning legacy upper depths, closing short shelf
    # accents, and applying the set-specific upper door arrangement.
    def align_upper_depths(payload)
      source = payload.is_a?(String) ? JSON.parse(payload) : payload
      return payload unless source.is_a?(Hash) && source['schema_id'] == C::SCHEMA_ID
      provenance = source['provenance']
      id = provenance.is_a?(Hash) ? provenance['kitchen_set_id'] : nil
      return payload unless PRESETS.any? { |entry| entry[0] == id } ||
                            (provenance.is_a?(Hash) && provenance['kitchen_set_custom'] == true && custom_identity?(id))
      result = C.deep_copy(source)
      settings = result['build_settings'] || {}
      dims = settings['resolved_dimensions'] || {}
      modules = result['modules']
      return result unless modules.is_a?(Array)
      # Set recipes created before the closed-upper revision used short open
      # shelves. Preserve their horizontal positions and widths while upgrading
      # those set-only accents to the same full-height cabinets as new recipes.
      modules.each do |entry|
        next unless entry.is_a?(Hash) && entry['level'] == 'wall'

        if entry['front'] == 'open_shelf'
          entry['kind'] = 'storage'
          entry['front'] = 'door'
          entry['height_mm'] = DIMENSIONS['wall_cabinet_height_mm']
          entry['shelves'] = 2
        end
        if entry['kind'] == 'storage' && %w[door glass_door].include?(entry['front'])
          entry['doors'] = upper_door_mode(entry['width_mm'])
        end
      end
      uppers = modules.select { |entry| entry.is_a?(Hash) && entry['level'] == 'wall' && entry['kind'] != 'corner' }
      declared = dims['wall_cabinet_depth_mm']
      depths = [DIMENSIONS['wall_cabinet_depth_mm']]
      depths << Float(declared) unless declared.nil?
      uppers.each { |entry| depths << Float(entry['depth_mm']) }
      unless depths.all? { |depth| depth.finite? && depth > 0.0 && depth <= LayoutRecipe::MAX_LAYOUT_LENGTH_MM }
        raise ArgumentError, 'Kitchen set upper depths must be finite and positive.'
      end
      common_depth = depths.max
      dims['wall_cabinet_depth_mm'] = common_depth
      uppers.each { |entry| entry['depth_mm'] = common_depth }
      Array(result['runs']).each do |run|
        wall = (run['levels'] || {})['wall']
        wall['cabinet_depth_mm'] = common_depth if wall.is_a?(Hash)
      end
      result
    end

    def validated_draft(payload)
      input = payload.is_a?(String) ? JSON.parse(payload) : payload
      raise ArgumentError, 'Kitchen set must be an object.' unless input.is_a?(Hash)
      source, design, custom = definition_for(input)
      corner = input['corner'].to_s
      raise ArgumentError, 'Kitchen sets use the native catalog blind corner.' unless corner == 'blind'
      rows = input['rows']
      count = source[2] == 'l' ? 2 : 1
      unless rows.is_a?(Array) && rows.length == count && rows.all? { |run| run.is_a?(Array) && run.length.between?(1, 16) }
        raise ArgumentError, 'Each kitchen run needs 1 to 16 cabinets.'
      end
      roles = []
      rows = rows.map do |run|
        run.map do |row|
          raise ArgumentError, 'Invalid cabinet record.' unless row.is_a?(Hash) && ROLES.include?(row['role'])
          role = row['role']
          width = Float(row['width_mm'])
          unless width.finite? && width.between?(200.0, 1200.0)
            raise ArgumentError, 'Cabinet widths must be between 200 and 1200 mm.'
          end
          if FIXED_WIDTH_ROLES.include?(role) && (width - 600.0).abs > 0.001
            raise ArgumentError, 'Appliance modules must stay 600 mm wide.'
          end
          roles << role
          { 'role' => role, 'width_mm' => width }
        end
      end
      fridge_count = roles.count('fridge')
      valid_fridge = custom || (separate_fridge_preset?(source) ? fridge_count <= 1 : fridge_count == 1)
      unless custom || (roles.count('sink') == 1 && (roles.count('hob') + roles.count('cooktop')) == 1 &&
             (roles.count('hob') + roles.count('oven_tower') + roles.count('oven_micro')) == 1 && valid_fridge
             )
        raise ArgumentError, 'A set needs one sink, one cooktop, one oven, and a fridge unless the preset allows a separate refrigerator.'
      end
      unless [0, 180].include?(input['rotation'])
        raise ArgumentError, 'Invalid set orientation.'
      end
      [input, source, design, custom, rows]
    end

    def recipe(payload, build_settings = nil)
      input, source, design, custom, rows = validated_draft(payload)
      corner = input['corner'].to_s
      count = rows.length
      fridge_count = rows.flatten.count { |row| row['role'] == 'fridge' }
      settings = C.deep_copy(build_settings || {})
      dims = C.deep_copy(DIMENSIONS)
      supplied_dims = settings['resolved_dimensions'] || {}
      %w[carcass_thickness_mm front_thickness_mm].each do |key|
        dims[key] = supplied_dims[key] if supplied_dims[key]
      end
      settings['style_id'] ||= design[0]
      settings['resolved_dimensions'] = dims
      settings['builder_options'] ||= {}
      settings['builder_options']['countertop_thickness'] = dims['worktop_thickness_mm']
      settings['builder_options']['sink_model'] = 'apron_ceramic'
      settings['seamless_worktop'] = true
      raw = {
        'schema_id' => C::SCHEMA_ID, 'recipe_version' => C::RECIPE_VERSION,
        'category' => 'Auto Kitchen Layout', 'name' => source[1], 'display_label' => source[2],
        'coordinate_frame' => { 'units' => 'mm', 'origin' => 'layout_root_local', 'transforms_resolved' => true },
        'build_settings' => settings, 'runs' => [], 'modules' => [], 'joins' => [],
        'provenance' => { 'kitchen_set_id' => source[0], 'kitchen_set_corner' => corner,
                          'kitchen_set_custom' => custom, 'kitchen_set_upper_design' => design[2],
                          'kitchen_set_separate_fridge' => fridge_count == 0,
                          'kitchen_set_design' => design[1], 'kitchen_set_upper_rows' => {} },
        'room_input' => { 'mode' => 'manual', 'room_side_confirmed' => true }
      }
      l_shape = count == 2
      owner_width = l_shape ? LayoutLPlanner.blind_corner_width(dims) : 0.0
      take_b = corner_projection
      lengths = rows.each_with_index.map do |run, index|
        run.inject(0.0) { |sum, row| sum + row['width_mm'] } + (l_shape ? (index == 0 ? owner_width : take_b) : 0)
      end
      rows.each_with_index do |run_rows, index|
        id = index == 0 ? 'A' : 'B'
        run = {
          'id' => id, 'kind' => 'wall', 'clear_length_mm' => lengths[index],
          'origin_mm' => index == 0 ? [0, 0] : [dims['cabinet_depth_mm'], dims['cabinet_depth_mm'] - lengths[index]],
          'direction' => index == 0 ? [1, 0] : [0, 1],
          'room_facing_normal' => index == 0 ? [0, -1] : [1, 0],
          'levels' => { 'base' => { 'cabinet_depth_mm' => dims['cabinet_depth_mm'], 'module_ids_start_to_end' => [] } }
        }
        entries = []
        if index == 0 && l_shape
          corner_entry = module_entry('CORNER', id, 'blind_corner', 'blind', owner_width, dims).merge('handedness' => 'right')
          entries << corner_entry
        end
        ordered = index == 1 ? run_rows.reverse : run_rows
        ordered.each_with_index do |row, n|
          role = row['role']
          kind = { 'fridge' => 'refrigeration', 'sink' => 'sink', 'hob' => 'oven',
                   'oven_tower' => 'oven', 'oven_micro' => 'oven', 'pantry' => 'pantry', 'dishwasher' => 'dishwasher' }[role] || 'storage'
          front = { 'fridge' => 'fridge_freezer', 'hob' => 'oven_housing',
                    'oven_tower' => 'oven_housing', 'oven_micro' => 'oven_micro', 'cooktop' => 'drawers',
                    'pantry' => (row['width_mm'] <= 400 ? 'pantry_pullout' : 'pantry'),
                    'dishwasher' => 'built_in_dishwasher_598' }[role] || (%w[prep drawers].include?(role) ? 'drawers' : 'door')
          entry = module_entry("#{id}#{n + 1}", id, kind, front, row['width_mm'], dims)
          entry['drawers'] = front == 'drawers' ? 3 : 0
          entry['drawers'] = 1 if role == 'hob'
          entry['drawers'] = 2 if %w[oven_tower oven_micro].include?(role)
          entry['drawers'] = 3 if role == 'pantry' && entry['front'] == 'pantry'
          entry['cooktop_model'] = { 'id' => 'generic_hob_600', 'version' => 1 } if %w[hob cooktop].include?(role)
          if %w[fridge pantry oven_tower oven_micro].include?(role)
            entry.merge!('level' => 'tall', 'height_mm' => dims['tall_height_mm'], 'occupies_levels' => %w[base wall])
            entry['shelves'] = 0
            entry['appliance_model'] = { 'id' => 'generic_oven_600', 'version' => 1 } if %w[oven_tower oven_micro].include?(role)
          elsif role == 'sink'
            entry['fixture_model'] = { 'id' => 'apron_ceramic', 'version' => 1 }
          elsif role == 'dishwasher'
            entry['appliance_model'] = { 'id' => 'generic_dishwasher_598', 'version' => 1 }
            entry['shelves'] = 0
          end
          entries << entry
        end
        run['levels']['base']['module_ids_start_to_end'] = entries.map { |entry| entry['id'] }
        raw['modules'].concat(entries)
        raw['runs'] << run
        start_mm = 0.0
        add_uppers(raw, run, entries, start_mm, dims, l_shape, owner_width, take_b)
      end
      if l_shape
        raw['joins'] << {
          'id' => 'C1', 'type' => 'inside_corner', 'run_ids' => %w[A B],
          'run_ends' => { 'A' => 'start', 'B' => 'end' }, 'handedness' => 'right', 'measured_angle_deg' => 90.0,
          'levels' => { 'base' => {
            'solution' => 'blind_corner',
            'takeoff_mm' => { 'A' => 0.0, 'B' => take_b },
            'owner_run_id' => 'A', 'module_id' => 'CORNER',
            'corner_body_depth_mm' => dims['cabinet_depth_mm'], 'corner_projection_mm' => take_b,
            'corner_clearance_mm' => 50.0,
            'worktop_strategy' => 'corner_piece_plus_slabs'
          } }
        }
        raw['joins'][0]['levels']['wall'] = {
          'solution' => 'blind_corner', 'owner_run_id' => 'A',
          'module_id' => 'AW_CORNER', 'corner_side_mm' => 875.0,
          'corner_projection_mm' => 475.0,
          'takeoff_mm' => { 'A' => 0.0, 'B' => 475.0 }
        }
      end
      if input['rotation'] == 180
        raw['runs'].each do |run|
          %w[origin_mm direction room_facing_normal].each { |key| run[key] = run[key].map { |v| -v } }
        end
      end
      raw['provenance']['kitchen_set_planning_notes'] = planning_notes(rows, dims)
      LayoutRecipe.parse(raw)
    end

    def module_entry(id, run, kind, front, width, dims)
      { 'id' => id, 'run_id' => run, 'level' => 'base', 'kind' => kind, 'front' => front,
        'width_mm' => width, 'height_mm' => dims['base_height_mm'], 'depth_mm' => dims['cabinet_depth_mm'],
        'drawers' => 0, 'shelves' => 1 }
    end

    def upper_widths(width)
      return [450.0, 300.0] if (width - 750.0).abs < 0.001
      return [width / 2.0, width / 2.0] if width > 600.0
      [width]
    end

    def upper_door_mode(width)
      width.to_f >= 800.0 ? 'double' : 'single'
    end

    def add_uppers(raw, run, entries, start_mm, dims, l_shape, owner_width, take_b)
      records = []
      manifest = []
      reservations = []
      seams = [start_mm]
      cursor = start_mm
      serial = 0
      append = lambda do |role, width, position, base_entry|
        upper_widths(width).each do |part_width|
          serial += 1
          filler = part_width < 200.0
          hood = role == 'hood'
          entry = {
            'id' => "#{run['id']}W#{serial}", 'run_id' => run['id'], 'level' => 'wall',
            'kind' => filler ? 'filler' : 'storage', 'front' => filler ? 'filler' : 'door',
            'width_mm' => part_width, 'height_mm' => dims['wall_cabinet_height_mm'],
            'depth_mm' => dims['wall_cabinet_depth_mm'],
            'drawers' => 0, 'shelves' => filler || hood ? 0 : 2,
            'doors' => upper_door_mode(part_width)
          }
          entry['hood_model'] = { 'id' => 'generic_hood_wall_low', 'version' => 1 } if hood
          design = raw['provenance']['kitchen_set_upper_design']
          if !hood && !filler && base_entry && base_entry['kind'] == 'storage'
            entry['front'] = 'glass_door' if design == 'glass'
          end
          entry['mirrors_base_module_id'] = base_entry['id'] if base_entry && (part_width - width).abs < 0.001
          records << { 'entry' => entry, 'start' => position, 'end' => position + part_width }
          manifest << { 'role' => filler ? 'filler' : role, 'width_mm' => part_width }
          position += part_width
        end
      end
      if l_shape && run['id'] == 'A'
        corner_entry = {
          'id' => 'AW_CORNER', 'run_id' => 'A', 'level' => 'wall',
          'kind' => 'blind_corner', 'front' => 'blind', 'width_mm' => 875.0,
          'height_mm' => 800.0, 'depth_mm' => 389.0,
          'drawers' => 0, 'shelves' => 3, 'handedness' => 'right'
        }
        LayoutPlanner.stamp_wall_blind_corner_profile!(corner_entry, LayoutPlanner::WALL_BLIND_CORNER_PROFILE, 475.0, 400.0)
        records << { 'entry' => corner_entry, 'start' => 0.0, 'end' => 875.0 }
        manifest << { 'role' => 'corner', 'width_mm' => 875.0 }
        append.call('wall', owner_width - 875.0, 875.0, nil)
      end
      entries.each do |entry|
        ending = cursor + entry['width_mm']
        seams << ending
        if %w[blind_corner corner].include?(entry['kind'])
          cursor = ending
          next
        elsif entry['level'] == 'tall'
          reservations << { 'code' => 'TALL_UNIT', 'interval_mm' => [cursor, ending], 'over_module_id' => entry['id'] }
          manifest << { 'role' => entry['kind'] == 'refrigeration' ? 'fridge_top' : (entry['kind'] == 'oven' ? 'oven_top' : 'pantry_top'), 'width_mm' => entry['width_mm'] }
        else
          role = C.base_cooking_module?(entry) ? 'hood' : (entry['kind'] == 'sink' ? 'sink_top' : 'wall')
          append.call(role, entry['width_mm'], cursor, entry)
        end
        cursor = ending
      end
      if l_shape && run['id'] == 'B'
        append.call('wall', take_b - 475.0, cursor, nil)
        manifest << { 'role' => 'corner', 'width_mm' => 475.0 }
      end
      spans = []
      records.each do |record|
        if !spans.empty? && !(l_shape && run['id'] == 'A' && spans[-1] == [0.0, 875.0]) &&
           (spans[-1][1] - record['start']).abs < 0.001
          spans[-1][1] = record['end']
        else
          spans << [record['start'], record['end']]
        end
      end
      bounds = records.map { |record| record['end'] } + records.map { |record| record['start'] }
      allowed = seams + spans.flatten
      full = bounds.all? { |bound| allowed.any? { |seam| (seam - bound).abs < 0.001 } }
      run['levels']['wall'] = {
        'cabinet_depth_mm' => dims['wall_cabinet_depth_mm'], 'mount_height_mm' => dims['wall_mount_height_mm'],
        'reservations' => reservations, 'spans_mm' => spans,
        'module_ids_start_to_end' => records.map { |record| record['entry']['id'] },
        'alignment' => { 'policy' => 'align_where_possible', 'achieved' => full ? 'full' : 'partial', 'exceptions' => [] }
      }
      raw['modules'].concat(records.map { |record| record['entry'] })
      # Return leg manufacturing walks toward the corner; the user-facing list
      # walks from the shared corner out, matching the supplied configurations.
      raw['provenance']['kitchen_set_upper_rows'][run['id']] = run['id'] == 'B' ? manifest.reverse : manifest
    end

    def planning_notes(rows, dims)
      notes = []
      longest_prep = 0.0
      rows.each do |run|
        prep = 0.0
        run.each do |row|
          prep = %w[prep drawers storage dishwasher].include?(row['role']) ? prep + row['width_mm'] : 0.0
          longest_prep = [longest_prep, prep].max
        end
      end
      if longest_prep < 900.0
        notes << "Compact preparation zone: #{longest_prep.round} mm; 900 mm or more is preferred."
      end
      rows.each_with_index do |run, run_index|
        run.each_with_index do |row, index|
          next unless %w[sink hob cooktop].include?(row['role'])
          landings = [-1, 1].map do |step|
            total = 0.0
            at = index + step
            while at >= 0 && at < run.length && %w[storage prep drawers dishwasher].include?(run[at]['role'])
              total += run[at]['width_mm']
              at += step
            end
            total += 600.0 if rows.length == 2 && at < 0
            total
          end
          minimum = row['role'] == 'sink' ? [610.0, 460.0] : [380.0, 300.0]
          if landings.max < minimum[0] || landings.min < minimum[1]
            notes << "#{row['role'] == 'sink' ? 'Sink' : 'Cooking'} landing on #{run_index == 0 ? 'main' : 'return'} run is #{landings[0].round}/#{landings[1].round} mm; prefer #{minimum[0].round}/#{minimum[1].round} mm."
          end
        end
      end
      notes << 'Refrigerator is separate; provide its own nearby landing surface.' unless rows.flatten.any? { |row| row['role'] == 'fridge' }
      notes << 'Allow site-specific end fillers, wall scribes, door swings and clear working aisles before fabrication.'
      notes
    end
  end
end

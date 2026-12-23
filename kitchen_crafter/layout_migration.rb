# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

require 'json'
# No sibling `require` here on purpose. A signed release ships these files as
# encrypted .rbe, which plain `require` cannot load - only `Sketchup.require`
# resolves them. Load order is owned by main.rb, exactly as every other module
# in this extension does it; tests require their dependencies explicitly.

module KitchenCrafter
  # Auto v1 to v2 migration, per AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md section
  # 10.5. Milestone 0, stage 3. No SketchUp API and no geometry.
  #
  # The single most important rule here is that migration NEVER regenerates.
  # Auto v1's defect was that `build` re-ran `generate` from four scalars and
  # discarded the module array it was handed; a migration that repeated that
  # would silently rewrite a user's kitchen. This module reads the stored module
  # array verbatim and never calls the v1 planner.
  #
  # Migration is also not stamping. It returns a v2 recipe and writes nothing.
  # Section 10.5 step 10 requires the caller to stamp upgraded JSON only after a
  # successful transactional rebuild, so a failed rebuild must leave the original
  # recipe and the existing geometry untouched.
  module LayoutMigration
    module_function

    C = LayoutContract

    LEGACY_KINDS = %w[fridge sink drawers door oven filler].freeze
    FAULTY_L_CORNER_MIGRATION = 'legacy_square_l_corner_to_catalog_blind'.freeze
    FAULTY_L_CORNER_MIGRATION_VERSION = 1

    # Construction values Auto v1 never persisted. They must be resolved from
    # the existing managed child definitions or confirmed by the user; when
    # neither is possible the migration refuses rather than guessing, because a
    # guessed carcass thickness silently changes every panel in the cut list.
    REQUIRED_RESOLVED_DIMENSIONS = %w[
      carcass_thickness_mm front_thickness_mm worktop_thickness_mm
    ].freeze

    # Dimensions Auto v1 hard-coded in its build path, verified against
    # AutoLayoutBuilder#build. These are recovered rather than resolved.
    LEGACY_BASE_HEIGHT_MM = 880
    LEGACY_TALL_HEIGHT_MM = 2080
    LEGACY_DEPTH_MM = 619
    LEGACY_PLINTH_MM = 80
    LEGACY_SINK_MODEL = 'apron_ceramic'.freeze

    # Everything Auto v1 had no concept of. Recorded so the validation report
    # can state what was not checked rather than implying it passed.
    LEGACY_ASSUMPTIONS = %w[
      NO_UPPER_BAND_IN_LEGACY
      ROOM_BOUNDARY_UNKNOWN
      OPENINGS_NOT_CHECKED
      SERVICES_UNKNOWN
      COOKING_CENTER_ABSENT
      PER_MODULE_WORKTOP_IN_LEGACY
    ].freeze

    # =========================================================================
    # Entry points
    # =========================================================================

    def migratable?(raw)
      LayoutRecipe.legacy_v1?(raw)
    end

    # `resolved_settings` supplies what v1 failed to persist. It is data, not a
    # model: reading it out of the managed definitions is the caller's job, which
    # keeps this module free of the SketchUp API.
    #
    # Returns a normalized v2 recipe, having run it through the stage 2 parser,
    # so a successful migration is guaranteed to satisfy the full v2 contract.
    def migrate(payload, resolved_settings = nil)
      raw = payload.is_a?(String) ? JSON.parse(payload) : payload

      unless migratable?(raw)
        raise ArgumentError,
              'This is not a legacy Auto v1 recipe; migration does not apply.'
      end

      settings = validate_resolved_settings(resolved_settings)
      legacy = validate_legacy!(raw)

      LayoutRecipe.normalize(build_v2(legacy, settings))
    rescue JSON::ParserError => e
      raise ArgumentError, "Legacy Auto recipe is not valid JSON: #{e.message}"
    end

    # A short-lived Auto v2 L planner emitted a square `corner_cabinet` carousel
    # instead of the catalog Base blind corner. This is a semantic recipe defect,
    # not a catalog-card migration: standalone Corner cards have no Auto recipe
    # and never enter this method.
    #
    # The conversion preserves the run graph and every protected work-centre
    # module. The wider catalog blind base first consumes filler and then the
    # nearest storage width (never the fridge, sink, oven, or another structural
    # module); the perpendicular leg gains a filler in the space released by its
    # smaller takeoff. Upper bands are derived again from the resulting base seams
    # so their spans and mirror records cannot retain square-corner arithmetic.
    def migrate_faulty_l_corner(payload)
      recipe = payload.is_a?(String) ? JSON.parse(payload) : C.deep_copy(payload)
      return recipe unless faulty_l_corner?(recipe)

      dims = C.value_of(C.value_of(recipe, 'build_settings') || {}, 'resolved_dimensions')
      raise ArgumentError, 'The saved L kitchen has no resolved dimensions for corner migration.' unless dims.is_a?(Hash)

      runs = C.value_of(recipe, 'runs') || []
      modules = C.value_of(recipe, 'modules') || []
      joins = C.value_of(recipe, 'joins') || []
      module_index = index_by_id(modules)
      affected_runs = {}

      joins.each do |join|
        next unless faulty_l_corner_join?(join)
        next if explicit_catalog_square_corner?(recipe, join)

        levels = C.value_of(join, 'levels') || {}
        base = C.value_of(levels, 'base') || {}
        run_ids = C.value_of(join, 'run_ids') || []
        owner_id = (C.value_of(base, 'owner_run_id') || run_ids.first).to_s
        module_id = C.value_of(base, 'module_id').to_s
        entry = module_index[module_id]
        if owner_id.empty? || module_id.empty? || entry.nil?
          raise ArgumentError,
                'The saved square L corner is missing its owner run or cabinet module and cannot be migrated.'
        end

        projection = LayoutLPlanner.corner_takeoff(dims)
        base['solution'] = 'blind_corner'
        base['owner_run_id'] = owner_id
        base['takeoff_mm'] = {}
        run_ids.each do |run_id|
          id = run_id.to_s
          base['takeoff_mm'][id] = id == owner_id ? 0.0 : projection
          affected_runs[id] = join
        end
        base['corner_body_depth_mm'] = LayoutLPlanner.corner_spec_depth(dims)
        base['corner_projection_mm'] = projection
        base['corner_clearance_mm'] = LayoutLPlanner::CORNER_CLEARANCE_MM

        wall = C.value_of(levels, 'wall')
        wall = levels['wall'] = {} unless wall.is_a?(Hash)
        wall['takeoff_mm'] = {}
        wall['solution'] = 'blind_corner'
        wall['owner_run_id'] = owner_id
        wall['module_id'] = "#{C.value_of(join, 'id')}W"
        # This migration predates the versioned 875 mm assembly. Preserve its
        # established 880 x 389 wall-corner result instead of silently moving a
        # saved kitchen onto the new profile during load.
        wall['corner_side_mm'] = LayoutPlanner::WALL_BLIND_CORNER_LEGACY_WIDTH_MM
        wall['corner_projection_mm'] =
          LayoutPlanner::WALL_BLIND_CORNER_LEGACY_DEPTH_MM
        run_ids.each do |run_id|
          id = run_id.to_s
          wall['takeoff_mm'][id] =
            id == owner_id ? 0.0 :
              LayoutPlanner::WALL_BLIND_CORNER_LEGACY_DEPTH_MM
        end
        join['levels'] = levels

        owner_end = (C.value_of(join, 'run_ends') || {})[owner_id].to_s
        entry['run_id'] = owner_id
        entry['level'] = 'base'
        entry['kind'] = 'blind_corner'
        entry['front'] = 'blind'
        entry['width_mm'] = LayoutLPlanner.blind_corner_width(dims)
        entry['height_mm'] = C.value_of(dims, 'base_height_mm')
        entry['depth_mm'] = LayoutLPlanner.corner_spec_depth(dims)
        entry['drawers'] = 0
        entry['shelves'] = 0
        %w[blind_door_width_mm product_model blind_profile system_depth_mm body_depth_mm
           rail_depth_mm clearance_width_mm shelf_width_mm shelf_depth_mm].each do |key|
          entry.delete(key)
        end
        entry['handedness'] = LayoutLPlanner.corner_hinge(owner_end)
        entry.delete('occupies_levels')

        runs.each do |run|
          level = C.value_of(C.value_of(run, 'levels') || {}, 'base')
          next unless level.is_a?(Hash)

          ids = (C.value_of(level, 'module_ids_start_to_end') || []).map(&:to_s)
          ids = ids.reject { |id| id == module_id }
          if C.value_of(run, 'id').to_s == owner_id
            ids = owner_end == 'start' ? [module_id] + ids : ids + [module_id]
          end
          level['module_ids_start_to_end'] = ids
        end
      end

      affected_runs.each_key do |run_id|
        run = runs.detect { |candidate| C.value_of(candidate, 'id').to_s == run_id }
        rebalance_faulty_l_run!(recipe, run, affected_runs[run_id], dims, module_index) unless run.nil?
      end
      rebuild_faulty_l_wall_bands!(recipe, affected_runs.keys, dims)
      stamp_faulty_l_corner_migration!(recipe, affected_runs.keys)
      normalized = LayoutRecipe.normalize(recipe)
      # LayoutMigration loads before LayoutPlanner in SketchUp, so keep this
      # guarded for early standalone callers. Once the full recipe stack is
      # loaded, finish the migration through the planner's corner-wall repair
      # so a saved square-corner recipe is immediately buildable, including
      # its dedicated wall-corner module and span.
      if defined?(LayoutPlanner) && LayoutPlanner.respond_to?(:repair_structural_corners!)
        normalized = LayoutRecipe.normalize(LayoutPlanner.repair_structural_corners!(normalized))
      end
      normalized
    rescue JSON::ParserError => e
      raise ArgumentError, "Saved Auto recipe is not valid JSON: #{e.message}"
    end

    def faulty_l_corner?(raw)
      return false unless raw.is_a?(Hash)
      return false unless C.value_of(raw, 'schema_id').to_s == C::SCHEMA_ID
      return false unless C.value_of(raw, 'display_label').to_s == 'l'

      (C.value_of(raw, 'joins') || []).any? do |join|
        faulty_l_corner_join?(join) && !explicit_catalog_square_corner?(raw, join)
      end
    end

    def explicit_catalog_square_corner?(recipe, join)
      base = C.value_of(C.value_of(join, 'levels') || {}, 'base') || {}
      id = C.value_of(base, 'module_id').to_s
      (C.value_of(recipe, 'modules') || []).any? do |entry|
        C.value_of(entry, 'id').to_s == id &&
          C.value_of(entry, 'corner_profile').to_s == 'square_base_900_v1'
      end
    end

    def faulty_l_corner_join?(join)
      return false unless join.is_a?(Hash)
      return false unless C.value_of(join, 'type').to_s == 'inside_corner'

      levels = C.value_of(join, 'levels') || {}
      base = C.value_of(levels, 'base') || {}
      C.value_of(base, 'solution').to_s == 'corner_cabinet'
    end

    def index_by_id(modules)
      (modules || []).each_with_object({}) do |entry, index|
        index[C.value_of(entry, 'id').to_s] = entry if entry.is_a?(Hash)
      end
    end

    def migration_takeoffs(recipe, run_id, level_name)
      start_mm = 0.0
      end_mm = 0.0
      (C.value_of(recipe, 'joins') || []).each do |join|
        body = C.value_of(C.value_of(join, 'levels') || {}, level_name)
        next unless body.is_a?(Hash)

        value = C.value_of(C.value_of(body, 'takeoff_mm') || {}, run_id)
        next if value.nil?

        amount = Float(value)
        case C.value_of(C.value_of(join, 'run_ends') || {}, run_id).to_s
        when 'start' then start_mm = [start_mm, amount].max
        when 'end' then end_mm = [end_mm, amount].max
        end
      end
      [start_mm, end_mm]
    end

    def rebalance_faulty_l_run!(recipe, run, join, dims, module_index)
      level = C.value_of(C.value_of(run, 'levels') || {}, 'base')
      return unless level.is_a?(Hash)

      run_id = C.value_of(run, 'id').to_s
      ids = (C.value_of(level, 'module_ids_start_to_end') || []).map(&:to_s)
      start_mm, end_mm = migration_takeoffs(recipe, run_id, 'base')
      expected = Float(C.value_of(run, 'clear_length_mm')) - start_mm - end_mm
      actual = ids.inject(0.0) { |sum, id| sum + Float(C.value_of(module_index[id], 'width_mm')) }
      delta = expected - actual
      return if delta.abs <= 0.001

      corner_end = C.value_of(C.value_of(join, 'run_ends') || {}, run_id).to_s
      if delta > 0.0
        filler = migration_filler(recipe, run, delta, dims, module_index)
        at = corner_end == 'start' ? 0 : ids.length
        ids.insert(at, filler['id'])
        level['module_ids_start_to_end'] = ids
        return
      end

      needed = -delta
      toward_corner = corner_end == 'start' ? ids : ids.reverse
      fillers = toward_corner.select do |id|
        entry = module_index[id]
        entry && C.value_of(entry, 'kind').to_s == 'filler'
      end
      storage = toward_corner.select do |id|
        entry = module_index[id]
        entry && C.value_of(entry, 'kind').to_s == 'storage'
      end
      (fillers + storage).each do |id|
        break if needed <= 0.001

        entry = module_index[id]
        width = Float(C.value_of(entry, 'width_mm'))
        minimum = C.value_of(entry, 'kind').to_s == 'filler' ? 0.0 : 200.0
        available = [width - minimum, 0.0].max
        consumed = [available, needed].min
        entry['width_mm'] = width - consumed
        needed -= consumed
      end
      if needed > 0.001
        raise ArgumentError,
              "The saved L kitchen needs #{needed.round} mm more room for the 1270 mm catalog " \
              'blind corner. Lengthen the owning run or regenerate the recommendation.'
      end

      removed = {}
      ids.each do |id|
        entry = module_index[id]
        next unless entry && C.value_of(entry, 'kind').to_s == 'filler'
        removed[id] = true if Float(C.value_of(entry, 'width_mm')) <= 0.001
      end
      unless removed.empty?
        level['module_ids_start_to_end'] = ids.reject { |id| removed[id] }
        recipe['modules'] = (C.value_of(recipe, 'modules') || []).reject do |entry|
          removed[C.value_of(entry, 'id').to_s]
        end
        removed.each_key { |id| module_index.delete(id) }
      end
    end

    def migration_filler(recipe, run, width, dims, module_index)
      run_id = C.value_of(run, 'id').to_s
      serial = 1
      serial += 1 while module_index.key?("#{run_id}LCM#{serial}")
      level = C.value_of(C.value_of(run, 'levels') || {}, 'base') || {}
      entry = {
        'id' => "#{run_id}LCM#{serial}", 'run_id' => run_id,
        'level' => 'base', 'kind' => 'filler', 'front' => 'filler',
        'width_mm' => width, 'height_mm' => C.value_of(dims, 'base_height_mm'),
        'depth_mm' => C.value_of(level, 'cabinet_depth_mm') || C.value_of(dims, 'cabinet_depth_mm'),
        'drawers' => 0, 'shelves' => 0,
        'mirrors_base_module_id' => nil
      }
      recipe['modules'] << entry
      module_index[entry['id']] = entry
      entry
    end

    def rebuild_faulty_l_wall_bands!(recipe, run_ids, dims)
      modules = C.value_of(recipe, 'modules') || []
      selected = {}
      run_ids.each { |id| selected[id.to_s] = true }
      old_wall_ids = {}
      old_policies = {}

      (C.value_of(recipe, 'runs') || []).each do |run|
        run_id = C.value_of(run, 'id').to_s
        next unless selected[run_id]

        wall = C.value_of(C.value_of(run, 'levels') || {}, 'wall')
        next unless wall.is_a?(Hash)

        (C.value_of(wall, 'module_ids_start_to_end') || []).each { |id| old_wall_ids[id.to_s] = true }
        alignment = C.value_of(wall, 'alignment') || {}
        old_policies[run_id] = C.value_of(alignment, 'policy').to_s
      end
      modules = modules.reject { |entry| old_wall_ids[C.value_of(entry, 'id').to_s] }
      recipe['modules'] = modules
      index = index_by_id(modules)

      (C.value_of(recipe, 'runs') || []).each do |run|
        run_id = C.value_of(run, 'id').to_s
        next unless selected[run_id]

        levels = C.value_of(run, 'levels') || {}
        base = C.value_of(levels, 'base') || {}
        ids = C.value_of(base, 'module_ids_start_to_end') || []
        base_modules = ids.map { |id| index[id.to_s] }.compact
        start_mm, _end_mm = migration_takeoffs(recipe, run_id, 'base')
        cursor = start_mm
        positions = {}
        base_modules.each do |entry|
          width = Float(C.value_of(entry, 'width_mm'))
          positions[C.value_of(entry, 'id').to_s] = { 'start' => cursor, 'end' => cursor + width }
          cursor += width
        end
        reservations = base_modules.each_with_object([]) do |entry, output|
          next unless C.value_of(entry, 'level').to_s == 'tall'

          position = positions[C.value_of(entry, 'id').to_s]
          output << { 'code' => 'TALL_UNIT',
                      'interval_mm' => [position['start'], position['end']],
                      'over_module_id' => C.value_of(entry, 'id').to_s }
        end
        wall_start, wall_end_takeoff = migration_takeoffs(recipe, run_id, 'wall')
        wall_end = Float(C.value_of(run, 'clear_length_mm')) - wall_end_takeoff
        policy = old_policies[run_id]
        policy = 'mirror_base_seams' unless C::ALIGNMENT_POLICIES.include?(policy)
        wall_level, wall_modules = LayoutUpperPlanner.plan(
          run, base_modules, positions, reservations, dims, policy, "#{run_id}W",
          wall_start, wall_end
        )
        levels.delete('wall')
        levels['wall'] = wall_level unless wall_level.nil?
        run['levels'] = levels
        recipe['modules'].concat(wall_modules)
      end
    end

    def stamp_faulty_l_corner_migration!(recipe, affected_run_ids = [])
      provenance = C.value_of(recipe, 'provenance')
      provenance = recipe['provenance'] = {} unless provenance.is_a?(Hash)
      history = C.value_of(provenance, 'recipe_migrations')
      history = [] unless history.is_a?(Array)
      unless history.any? { |item| C.value_of(item, 'id').to_s == FAULTY_L_CORNER_MIGRATION }
        history << { 'id' => FAULTY_L_CORNER_MIGRATION,
                     'version' => FAULTY_L_CORNER_MIGRATION_VERSION }
      end
      provenance['recipe_migrations'] = history

      affected = Array(affected_run_ids).map(&:to_s).uniq
      if provenance.key?('wall_manual_run_ids') || provenance.key?(:wall_manual_run_ids)
        existing = C.value_of(provenance, 'wall_manual_run_ids')
        existing = [] unless existing.is_a?(Array)
        provenance['wall_manual_run_ids'] = existing.map(&:to_s).reject do |run_id|
          affected.include?(run_id)
        end
      end

      assumptions = C.value_of(recipe, 'assumptions')
      assumptions = recipe['assumptions'] = [] unless assumptions.is_a?(Array)
      unless assumptions.any? do |item|
               C.value_of(item, 'code').to_s == 'MIGRATED_WALL_MANUAL_BANDS_REPLANNED'
             end
        assumptions << {
          'code' => 'MIGRATED_WALL_MANUAL_BANDS_REPLANNED',
          'source' => 'layout_migration',
          'run_ids' => affected
        }
      end
    end

    # =========================================================================
    # Validation of the legacy record (map 10.5 step 1)
    # =========================================================================

    def validate_legacy!(raw)
      run_length = C.value_of(raw, 'run_length')
      length = positive_number(run_length, 'run_length')

      modules = C.value_of(raw, 'modules')
      unless modules.is_a?(Array) && !modules.empty?
        raise ArgumentError, 'Legacy Auto recipe has no modules to migrate.'
      end

      seen = {}
      entries = modules.each_with_index.map do |item, index|
        entry = validate_legacy_module!(item, index)
        raise ArgumentError, "Legacy Auto recipe repeats module id #{entry['id'].inspect}." if seen.key?(entry['id'])

        seen[entry['id']] = true
        entry
      end

      total = entries.inject(0.0) { |sum, entry| sum + entry['width'] }
      unless (total - length).abs <= 0.001
        raise ArgumentError,
              "Legacy Auto recipe modules total #{total} mm but declare a " \
              "#{length} mm run; the stored record is inconsistent and is not migrated."
      end

      {
        'name' => legacy_name(raw, length),
        'run_length' => length,
        'seed' => C.value_of(raw, 'seed'),
        'fridge_side' => C.value_of(raw, 'fridge_side').to_s,
        'sink_gap' => C.value_of(raw, 'sink_gap').to_s,
        'modules' => entries
      }
    end

    def validate_legacy_module!(raw, index)
      raise ArgumentError, "Legacy module #{index} is not an object." unless raw.is_a?(Hash)

      id = C.value_of(raw, 'id').to_s
      raise ArgumentError, "Legacy module #{index} has no id." if id.empty?

      kind = C.value_of(raw, 'kind').to_s
      unless LEGACY_KINDS.include?(kind)
        raise ArgumentError,
              "Legacy module #{id} has unknown kind #{kind.inspect}; " \
              "known Auto v1 kinds are #{LEGACY_KINDS.join(', ')}."
      end

      {
        'id' => id,
        'kind' => kind,
        'width' => positive_number(C.value_of(raw, 'width'), "module #{id} width"),
        'drawers' => drawer_count(C.value_of(raw, 'drawers'), id)
      }
    end

    def legacy_name(raw, length)
      name = C.value_of(raw, 'name').to_s.strip
      name.empty? ? "Auto Kitchen #{length.round} mm" : name
    end

    # =========================================================================
    # Resolved settings (map 10.5 step 5)
    # =========================================================================

    def validate_resolved_settings(raw)
      if raw.nil?
        raise ArgumentError,
              'Auto v1 never persisted its construction settings. Migration needs ' \
              'resolved_settings recovered from the managed child definitions or ' \
              'confirmed by the user; without them the existing geometry is left ' \
              'unchanged and no upgrade is stamped.'
      end
      raise ArgumentError, 'resolved_settings must be an object.' unless raw.is_a?(Hash)

      style = C.value_of(raw, 'style_id').to_s
      raise ArgumentError, 'resolved_settings is missing style_id.' if style.empty?

      dims = C.value_of(raw, 'resolved_dimensions')
      raise ArgumentError, 'resolved_settings is missing resolved_dimensions.' unless dims.is_a?(Hash)

      REQUIRED_RESOLVED_DIMENSIONS.each do |key|
        next unless C.value_of(dims, key).nil?

        raise ArgumentError,
              "resolved_settings.resolved_dimensions is missing #{key}, which " \
              'Auto v1 never persisted and migration must not guess.'
      end

      settings = C.deep_copy(raw)
      settings['style_id'] = style
      settings
    end

    # =========================================================================
    # Construction of the v2 record
    # =========================================================================

    def build_v2(legacy, settings)
      modules = legacy['modules'].map { |entry| migrate_module(entry) }
      dims = merged_dimensions(settings)

      {
        'schema_id' => C::SCHEMA_ID,
        'recipe_version' => C::RECIPE_VERSION,
        'category' => 'Auto Kitchen Layout',
        'name' => legacy['name'],
        'display_label' => 'linear',
        'provenance' => provenance(legacy),
        'coordinate_frame' => {
          'units' => 'mm', 'origin' => 'layout_root_local', 'floor_plane' => 'XY',
          'up_axis' => [0, 0, 1], 'transforms_resolved' => true
        },
        'orientation' => {
          'requested_rotation_deg' => 0, 'requested_mirror' => false,
          'builder_must_reapply' => false
        },
        'room_input' => { 'mode' => 'manual_runs', 'boundary' => nil,
                          'obstacles' => [], 'traffic_routes' => [] },
        'input_audit' => input_audit(legacy),
        'build_settings' => build_settings(settings, dims),
        'runs' => [legacy_run(legacy, modules)],
        'joins' => [],
        'modules' => modules,
        'work_centers' => work_centers(modules),
        'surfaces' => surfaces(dims, settings),
        'assumptions' => LEGACY_ASSUMPTIONS.map do |code|
          { 'code' => code,
            'source' => 'auto_v1_migration' }
        end
      }
    end

    # Map 10.5 step 3: IDs, order, kinds, widths, and drawer counts survive
    # verbatim. The kind translation below is a vocabulary change only - v1
    # conflated planning roles and manufactured fronts in one field, and section
    # 10.7 splits them - so no module changes size, position, or identity.
    def migrate_module(entry)
      kind = entry['kind']
      fridge = kind == 'fridge'

      result = {
        'id' => entry['id'],
        'run_id' => 'A',
        'level' => fridge ? 'tall' : 'base',
        'kind' => v2_kind(kind),
        'front' => v2_front(kind),
        'width_mm' => entry['width'],
        'height_mm' => fridge ? LEGACY_TALL_HEIGHT_MM : LEGACY_BASE_HEIGHT_MM,
        'depth_mm' => LEGACY_DEPTH_MM,
        'drawers' => entry['drawers'],
        'shelves' => fridge ? 0 : 1
      }

      result['occupies_levels'] = C.tall_occupies_levels.dup if fridge
      result['fixture_model'] = { 'id' => LEGACY_SINK_MODEL, 'version' => 1 } if kind == 'sink'
      result
    end

    def v2_kind(legacy_kind)
      case legacy_kind
      when 'fridge' then 'refrigeration'
      when 'sink'   then 'sink'
      when 'oven'   then 'oven'
      when 'filler' then 'filler'
      else 'storage'
      end
    end

    def v2_front(legacy_kind)
      case legacy_kind
      when 'fridge'  then 'fridge_freezer'
      when 'drawers' then 'drawers'
      when 'oven'    then 'oven_housing'
      when 'filler'  then 'filler'
      else 'door'
      end
    end

    # Map 10.5 step 4: one wall run, zero joins, a resolved positive direction,
    # and an explicit room-facing normal. Base level only, per section 10.6.7.
    def legacy_run(legacy, modules)
      {
        'id' => 'A',
        'kind' => 'wall',
        'origin_mm' => [0, 0],
        'direction' => [1, 0],
        # v1 never carried a placement frame. The migrated run points along
        # local +X, so room-facing must be local -Y to keep the manufactured
        # cabinet transforms right-handed (normal x direction = +Z).
        'room_facing_normal' => [0, -1],
        'clear_length_mm' => legacy['run_length'],
        'levels' => {
          'base' => {
            'cabinet_depth_mm' => LEGACY_DEPTH_MM,
            'module_ids_start_to_end' => modules.map { |entry| entry['id'] }
          }
        }
      }
    end

    # Map 10.5 step 6: the seed and the original controls are provenance only.
    # Nothing downstream may re-run them.
    def provenance(legacy)
      {
        'planner_version' => 1,
        'request_seed' => legacy['seed'],
        'migrated_from' => {
          'family' => 'auto_kitchen_v1',
          'recipe_version' => 1,
          'run_length' => legacy['run_length'],
          'seed' => legacy['seed'],
          'fridge_side' => legacy['fridge_side'],
          'sink_gap' => legacy['sink_gap']
        }
      }
    end

    def input_audit(legacy)
      [{
        'path' => 'runs/A/clear_length_mm',
        'value' => legacy['run_length'],
        'source' => 'manual',
        'status' => 'assumed',
        'note' => 'recovered from the Auto v1 run_length control'
      }]
    end

    def merged_dimensions(settings)
      dims = C.deep_copy(C.value_of(settings, 'resolved_dimensions'))
      dims['base_height_mm'] = LEGACY_BASE_HEIGHT_MM
      dims['tall_height_mm'] = LEGACY_TALL_HEIGHT_MM
      dims['cabinet_depth_mm'] = LEGACY_DEPTH_MM
      dims['plinth_height_mm'] = LEGACY_PLINTH_MM
      dims
    end

    def build_settings(settings, dims)
      result = C.deep_copy(settings)
      result['builder_contract_version'] = 1
      result['resolved_dimensions'] = dims
      result
    end

    # Auto v1 generated no cooking center at all, which is why
    # COOKING_CENTER_ABSENT is an explicit assumption rather than a silent gap.
    def work_centers(modules)
      centers = {}
      modules.each do |entry|
        case entry['kind']
        when 'refrigeration' then centers['refrigeration'] = { 'module_id' => entry['id'] }
        when 'sink' then centers['cleanup'] = { 'module_id' => entry['id'],
                                                'dishwasher_module_id' => nil }
        end
      end
      centers['cooking'] = nil
      centers
    end

    # Auto v1 asked Builder for a per-module countertop. v2 gives the worktop to
    # the managed root, so the ownership genuinely changes; that is recorded as
    # PER_MODULE_WORKTOP_IN_LEGACY rather than passed off as equivalent.
    def surfaces(dims, settings)
      {
        'worktop' => {
          'owner' => 'layout_root',
          'strategy' => 'single_slab',
          'thickness_mm' => C.required_number(dims, 'worktop_thickness_mm'),
          'seams' => [],
          'cutouts' => []
        },
        'plinth' => {
          'owner' => 'layout_root',
          'strategy' => 'topology_continuous',
          'height_mm' => LEGACY_PLINTH_MM,
          'setback_mm' => C.value_of(settings, 'plinth_setback_mm') || 50
        }
      }
    end

    # =========================================================================
    # Helpers
    # =========================================================================

    def positive_number(value, label)
      raise ArgumentError, "Legacy Auto recipe is missing #{label}." if value.nil?

      number = Float(value)
      raise ArgumentError, "#{label} must be greater than zero." unless number > 0

      number
    rescue TypeError
      raise ArgumentError, "#{label} must be numeric."
    end

    def drawer_count(value, id)
      return 0 if value.nil?

      number = Float(value)
      rounded = number.round
      unless (number - rounded).abs <= 0.001 && rounded >= 0
        raise ArgumentError, "Legacy module #{id} has an invalid drawer count."
      end

      rounded
    rescue TypeError
      raise ArgumentError, "Legacy module #{id} has a non-numeric drawer count."
    end
  end
end

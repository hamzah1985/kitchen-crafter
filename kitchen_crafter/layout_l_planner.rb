# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

# No sibling `require` here on purpose. A signed release ships these files as
# encrypted .rbe, which plain `require` cannot load - only `Sketchup.require`
# resolves them. Load order is owned by main.rb, exactly as every other module
# in this extension does it; tests require their dependencies explicitly.

module KitchenCrafter
  # The L planning graph: milestone 3 of AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md,
  # sections 5.1 to 5.3. Pure arithmetic - no SketchUp API and no geometry.
  #
  # Two perpendicular wall runs and one corner join. The base corner is
  # represented exactly once, as section 5.3 requires. The wall corner is a
  # second, elevated structural blind-return module owned by that same leg. The
  # current profile keeps its 875 mm owner span and 475 mm neighbouring
  # projection separate so it closes the shallow-upper void without becoming a
  # diagonal/L-shaped wall box.
  #
  # L layouts use the same blind-corner base that ships in the catalog. The
  # planner changes only its return length when construction depth changes; it
  # does not invent a second, configurator-only corner cabinet.
  module LayoutLPlanner
    module_function

    C = LayoutContract

    # The original catalog blind corner is the product authority. Its nominal
    # envelope is 1270 mm at the default 619 mm planning depth; changing
    # construction depth changes only the hidden return by the same delta. The
    # return hides behind the perpendicular run, so only one run owns a module.
    # The other run projects past its ordinary cabinet depth by the catalog's
    # 50 mm door-clearance zone. This is the base equivalent of the wall
    # blind-corner profile's separate body-depth and projection datums.
    CORNER_FAMILY = 'blind_corner'.freeze
    CORNER_DOOR_WIDTH_MM = 600.0
    CORNER_FILLER_MM = 50.0
    CORNER_CLEARANCE_MM = CORNER_FILLER_MM
    CORNER_CATALOG_WIDTH_MM = 1270.0
    CORNER_CATALOG_DEPTH_MM = 619.0
    # Kept only to rebuild recipes saved by the short-lived square-carousel L
    # implementation. New recommendations never use this family.
    CORNER_DOOR_STRIP_MM = 280.0

    # Section 5.7 `L_SPLIT_LONG_WET`, the map's general default: refrigerator at
    # the long leg's exterior terminal, sink on the long leg, cooking on the
    # short one.
    ASSIGNMENT = 'L_SPLIT_LONG_WET'.freeze

    FRIDGE_WIDTH_MM = 600
    SINK_WIDTH_MM = 600
    OVEN_WIDTH_MM = 600
    # Public NKBA landing guidance gives a sink 18 in (457 mm) on its shorter
    # side and a cooking surface 12 in (305 mm) on its shorter side. The
    # preferred L recommendation goes further at the inside corner: one normal
    # storage cabinet separates each work centre from the neighbouring cold or
    # corner zone, while these minima make sure the other side is usable too.
    SINK_LEGS = %w[auto long short].freeze
    COOKING_LEGS = %w[auto long short opposite_sink].freeze
    SINK_SECONDARY_LANDING_MIN_MM = 457.0
    COOKING_OUTER_LANDING_MIN_MM = 305.0
    # A refrigerator/sink one-cabinet relationship is a module-count rule with
    # a fixed catalog preference: 600 mm first, then 400, then 300, with the
    # shipped 200 mm one-drawer base used only as the final real-cabinet
    # fallback. Seed variants and L-layout priority may vary other storage, but
    # must not demote this cold/wet separator while a preferred width fits.
    FRIDGE_SINK_SEPARATOR_WIDTHS = [600, 400, 300, 200].freeze
    COMPACT_SEPARATOR_WIDTHS = [400, 300, 200].freeze
    # L arrows rotate through work-zone relationships, not only cabinet widths.
    # Two modes exchange the work-centre wings, while two modes keep sink and
    # cooking together on the perpendicular wing. A same-wing wet/hot variant
    # is offered only when a real storage cabinet remains between the centres.
    L_WORK_CENTER_SWAP_MODES = [1, 4].freeze
    L_WET_HOT_MODES = [0, 3].freeze
    # Keep the wet+hot option for Ls whose perpendicular wing is substantial
    # enough to carry both centres. A very short return should stay split even
    # if compact spacing could technically squeeze both appliances onto it.
    L_WET_HOT_MIN_SHORT_RATIO = 0.8
    # Kept as an alias for older callers that still name the cooking centre a
    # hob; generated recipes now use the actual oven-base module kind.
    HOB_WIDTH_MM = OVEN_WIDTH_MM

    # =========================================================================
    # Entry point
    # =========================================================================

    # `runs` is a two-element array of normalized PlanningRequest runs. Returns
    # {runs:, joins:, modules:, work_centers:} in recipe shape.
    #
    # Manual requests carry lengths only, so the legs take the canonical frame:
    # A along +X, B down -Y from A's end. Picked requests carry real origins and
    # directions (milestone 7); directions and the primary frame are preserved,
    # while the secondary front line is fitted around the shared depth square.
    # The corner end of each leg is derived from which picked endpoints coincide.
    # The blind unit is a module on leg A, so leg A's clear length is consumed
    # by its own modules and its base takeoff at the join is zero. Leg B gives
    # up the base blind-corner projection: one cabinet depth plus the 50 mm
    # door-clearance zone. Wall bands use their own versioned 875/475 control
    # datums.
    def plan(runs, dims, seed, policy, preferences = {})
      long, short = order_legs(runs)
      depth = Float(dims['cabinet_depth_mm'])
      corner_width = blind_corner_width(dims)
      corner_projection = corner_takeoff(dims)

      verify_picked_corner!(long, short) if picked?(long) && picked?(short)
      verify_leg!(long, corner_width, 'long')
      verify_leg!(short, corner_projection, 'short')

      # Typed L requests have no picked world frame, so the recommendation can
      # mirror the whole frame to honor the refrigerator-side preference. A
      # picked request keeps its surveyed origin/directions exactly as drawn.
      fridge_side = (preferences.is_a?(Hash) && preferences['fridge_side']) ||
                    C::DEFAULT_FRIDGE_SIDE
      # Frame the two cabinet bodies around the shared D x D corner square.
      # The neighbour's additional 50 mm is a front/door connection projection
      # and belongs in its base takeoff, not in the run origin or body frame.
      geometry = leg_geometry(long, short, depth, fridge_side)
      effective_preferences, preference_fallbacks = resolve_preferences(
        long, short, dims, policy, preferences, seed
      )

      random = Random.new(Integer(seed))
      long_modules = plan_long_leg(long, corner_width, dims, random, policy,
                                   geometry[:a_corner_end], effective_preferences)
      short_modules = plan_short_leg(short, corner_projection, dims, random, policy,
                                     geometry[:b_corner_end], effective_preferences)
      LayoutPlanner.promote_optional_tall_in_groups!(
        [long_modules, short_modules],
        Float(long['clear_length_mm']) + Float(short['clear_length_mm']),
        dims, effective_preferences,
        [
          { 'run_id' => 'A', 'corner_end' => geometry[:a_corner_end],
            'usable_mm' => Float(long['clear_length_mm']) - corner_width },
          { 'run_id' => 'B', 'corner_end' => geometry[:b_corner_end],
            'usable_mm' => Float(short['clear_length_mm']) - corner_projection }
        ]
      )
      corner_module = long_modules.detect { |entry| entry['kind'] == 'blind_corner' }

      {
        'runs' => [
          # Leg A owns the corner cabinet (see corner_join), so ITS wall band stops
          # short by the cabinet's full width and the corner span is appended
          # there. Leg B only has to clear the wall assembly's explicit
          # perpendicular projection.
          leg_run('A', long, LayoutPlanner::WALL_CORNER_WIDTH_MM, dims, long_modules,
                  geometry[:a_direction], geometry[:a_origin], geometry[:a_corner_end]),
          leg_run('B', short, wall_corner_projection(dims), dims, short_modules,
                  geometry[:b_direction], geometry[:b_origin], geometry[:b_corner_end])
        ],
        'joins' => [corner_join(corner_projection, geometry, corner_module,
                                wall_corner_projection(dims),
                                corner_spec_depth(dims))],
        'modules' => long_modules + short_modules,
        'work_centers' => work_centers(long_modules, short_modules),
        'effective_preferences' => effective_preferences,
        'preference_fallbacks' => preference_fallbacks
      }
    end

    # Resolve requested work-zone relationships before either leg is built.
    # Sink/cooking separation is a hard same-run rule: a seeded assignment may
    # compact its other landing preferences, but it may never relax the storage
    # cabinet between wet and hot centres on one wing. If that cabinet does not
    # fit, the planner tries another assignment and ultimately refuses.
    def resolve_preferences(long, short, dims, policy, preferences, seed = nil)
      effective = C.deep_copy(preferences.is_a?(Hash) ? preferences : {})
      raw_oven_gap = effective['oven_sink_gap']
      unless raw_oven_gap.nil? || raw_oven_gap.to_s.empty? ||
             %w[adjacent one_cabinet].include?(raw_oven_gap.to_s)
        raise ArgumentError,
              "Unknown oven_sink_gap #{raw_oven_gap.to_s.inspect}."
      end
      effective['oven_sink_gap'] = 'one_cabinet'
      fallbacks = []

      long_usable = Float(long['clear_length_mm']) - blind_corner_width(dims)
      short_usable = Float(short['clear_length_mm']) - corner_takeoff(dims)
      requested_leg = sink_leg(effective)
      requested_cooking = requested_cooking_leg(effective)
      variant_mode = Integer(seed || 0).abs % 6
      baseline_sink = case requested_leg
                      when 'long', 'short'
                        requested_leg
                      else
                        requested_cooking == 'long' ? 'short' : 'long'
                      end
      baseline_cooking = case requested_cooking
                         when 'long', 'short'
                           requested_cooking
                         when 'opposite_sink'
                           opposite_leg(baseline_sink)
                         else
                           'short'
                         end

      desired = [baseline_sink, baseline_cooking]
      variant = nil
      if requested_leg == 'auto' && requested_cooking == 'auto'
        if L_WORK_CENTER_SWAP_MODES.include?(variant_mode)
          desired = %w[short long]
          variant = 'swap'
        elsif L_WET_HOT_MODES.include?(variant_mode) &&
              (one_cabinet?(effective, 'sink_gap') ||
               one_cabinet?(effective, 'oven_sink_gap')) &&
              short_leg_ratio(long, short) >= L_WET_HOT_MIN_SHORT_RATIO
          desired = %w[short short]
          variant = 'wet_hot'
        end
      end

      candidates = [desired]
      if requested_leg == 'auto' && requested_cooking == 'auto'
        alternatives = case variant
                       when 'wet_hot'
                         [%w[long short], %w[short long]]
                       when 'swap'
                         [%w[long short], %w[short short]]
                       else
                         [%w[short long], %w[short short]]
                       end
        candidates.concat(alternatives)
      elsif requested_cooking == 'opposite_sink'
        alternate_sink = opposite_leg(desired[0])
        candidates << [alternate_sink, opposite_leg(alternate_sink)]
      else
        candidates << [opposite_leg(desired[0]), desired[1]]
        candidates << [desired[0], opposite_leg(desired[1])]
        candidates << [opposite_leg(desired[0]), opposite_leg(desired[1])]
      end
      candidates = candidates.uniq

      selected = nil
      resolution = nil
      candidates.each do |assignment|
        candidate_resolution = assignment_resolution(
          long_usable, short_usable, effective, policy,
          assignment[0], assignment[1]
        )
        next if candidate_resolution.nil?

        selected = assignment
        resolution = candidate_resolution
        break
      end

      # If no assignment is physically viable, retain the requested relationship
      # and let the leg planner raise its more specific length requirement.
      selected ||= desired
      resolution ||= { 'preferences' => C.deep_copy(effective),
                        'relaxed_keys' => [] }
      effective = resolution['preferences']
      chosen_leg = selected[0]
      chosen_cooking = selected[1]
      effective['sink_leg'] = chosen_leg
      effective['cooking_leg'] = chosen_cooking

      relaxed_keys = resolution['relaxed_keys'] || []
      explicit_relationship = requested_leg != 'auto' || requested_cooking != 'auto'
      if chosen_leg == 'short' && chosen_cooking == 'long' && !relaxed_keys.empty?
        fallbacks << {
          'code' => 'L_COMPACT_WORK_CENTER_SWAP',
          'source' => 'l_planner_v2',
          'requested' => 'one_cabinet_landings',
          'effective' => 'adjacent_with_residual_preparation',
          'reason' => 'the exchanged work-centre wings fit only after relaxing their optional separators'
        }
      elsif chosen_leg == 'long' && chosen_cooking == 'short'
        if relaxed_keys.include?('sink_gap')
          fallbacks << {
            'code' => explicit_relationship ?
              'L_REQUESTED_COLD_WET_COMPACT_SPACING' :
              'L_SINK_SPACING_COMPACT_FALLBACK',
            'source' => 'l_planner_v2',
            'requested' => 'one_cabinet',
            'effective' => 'adjacent',
            'reason' => 'the refrigerator/sink wing cannot retain both the separator and its secondary landing'
          }
        end
        if relaxed_keys.include?('oven_sink_gap')
          fallbacks << {
            'code' => 'L_OVEN_SPACING_COMPACT_FALLBACK',
            'source' => 'l_planner_v2',
            'requested' => 'one_cabinet',
            'effective' => 'adjacent',
            'reason' => 'the cooking wing cannot retain both the separator and its exterior landing'
          }
        end
      elsif chosen_leg == 'long' && chosen_cooking == 'long'
        if relaxed_keys.include?('sink_gap')
          fallbacks << {
            'code' => explicit_relationship ?
              'L_REQUESTED_COLD_WET_COMPACT_SPACING' :
              'L_SINK_SPACING_COMPACT_FALLBACK',
            'source' => 'l_planner_v2',
            'requested' => 'one_cabinet',
            'effective' => 'adjacent',
            'reason' => 'the shared long wing cannot retain the refrigerator/sink separator'
          }
        end
      end

      baseline_full = work_center_assignment_fits?(
        long_usable, short_usable, preferences, policy,
        baseline_sink, baseline_cooking
      )
      baseline_fixed = fixed_assignment_fits?(
        long_usable, short_usable, preferences, policy,
        baseline_sink, baseline_cooking
      )
      if chosen_leg != baseline_sink && chosen_cooking == 'short'
        if requested_leg != 'auto' || !baseline_fixed
          fallbacks << {
            'code' => 'L_SINK_LEG_UNAVAILABLE',
            'source' => 'l_planner_v2',
            'requested' => requested_leg == 'auto' ? baseline_sink : requested_leg,
            'effective' => chosen_leg,
            'reason' => "the #{baseline_sink} leg is too short to hold the requested sink lineup"
          }
        elsif !baseline_full
          fallbacks << {
            'code' => 'L_SINK_RELOCATED_TO_SHORT_LEG',
            'source' => 'l_planner_v2',
            'requested' => requested_leg,
            'effective' => chosen_leg,
            'reason' => 'the long leg cannot separate refrigerator and sink, so the sink moved to the cooking leg'
          }
        end
      end

      if explicit_relationship && selected != desired
        if selected[0] != desired[0] &&
           !fallbacks.any? { |entry| entry['code'] == 'L_SINK_LEG_UNAVAILABLE' }
          fallbacks << {
            'code' => 'L_SINK_LEG_ADJUSTED_FOR_COOKING',
            'source' => 'l_planner_v2',
            'requested' => desired[0],
            'effective' => selected[0],
            'reason' => 'the requested work-centre assignment does not fit the selected legs'
          }
        end
        if selected[1] != desired[1]
          fallbacks << {
            'code' => 'L_COOKING_LEG_UNAVAILABLE',
            'source' => 'l_planner_v2',
            'requested' => desired[1],
            'effective' => selected[1],
            'reason' => 'the requested cooking wing cannot hold a safe work-centre lineup'
          }
        end
      end

      if chosen_leg == 'short' && chosen_cooking == 'long' && relaxed_keys.empty? &&
         requested_leg == 'auto' && requested_cooking == 'auto'
        fallbacks << {
          'code' => 'L_WORK_CENTER_SWAP',
          'source' => 'l_planner_v2',
          'requested' => 'default',
          'effective' => 'sink_on_short_cooking_on_long',
          'reason' => 'this layout variant exchanges the sink and oven wings'
        }
      elsif chosen_leg == 'short' && chosen_cooking == 'short' &&
            variant == 'wet_hot'
        fallbacks << {
          'code' => 'L_WET_HOT_VARIANT',
          'source' => 'l_planner_v2',
          'requested' => 'default_work_zone_assignment',
          'effective' => 'sink_and_cooking_on_short_wing',
          'reason' => 'this layout variant keeps the sink and cooking centre together on the opposite wing'
        }
      end

      [effective, fallbacks]
    end

    # Which end of each leg owns the corner, plus the fitted frame the legs live in.
    #
    # A run's origin/direction is the FRONT line of its cabinets, not the wall
    # behind them - LayoutBuilder places each carcass with its door face on that
    # line and grows it away from the room. So leg B's front line does not start
    # at leg A's endpoint: it starts one carcass depth back along A (that is the
    # corner A gave up) and one carcass depth away from the room, which is where
    # the wall behind B actually stands. Putting B's origin on A's endpoint slid
    # the whole leg diagonally by one depth in each axis: the two carcass bands
    # then shared no space at all, so the inside corner the takeoffs exist to
    # resolve never formed, both legs still surrendered a cabinet to it, and the
    # corner worktop covered bare floor between two detached runs.
    def leg_geometry(long, short, takeoff = 0.0, fridge_side = C::DEFAULT_FRIDGE_SIDE)
      unless picked?(long) && picked?(short)
        depth = Float(takeoff)
        length = Float(long['clear_length_mm'])
        right = fridge_side.to_s == 'right'
        # Keep the corner on A's end so the structural takeoffs and wall-band
        # clipping remain unchanged. The right-hand variant is a 180-degree
        # rotation of the complete left-hand frame. Reversing only A used to
        # leave B in the old quadrant, where both cabinet depth bands overlapped.
        return { a_origin: right ? [length, 0] : [0, 0],
                 a_direction: right ? [-1, 0] : [1, 0], a_corner_end: 'end',
                 b_origin: right ? [depth, -depth] : [length - depth, depth],
                 b_direction: right ? [0, 1] : [0, -1], b_corner_end: 'start' }
      end

      fitted = fitted_inside_corner(long, short, takeoff)

      { a_origin: long['origin_mm'].map { |v| Float(v) },
        a_direction: long['direction'].map { |v| Float(v) },
        a_corner_end: fitted[:primary_corner_end],
        b_origin: fitted[:secondary_origin],
        b_direction: short['direction'].map { |v| Float(v) },
        b_corner_end: fitted[:secondary_corner_end] }
    end

    # Two selected lines meet at a mathematical point, but cabinet FRONT lines
    # cannot both use that point as their corner origin. Each carcass grows away
    # from the room, so doing that makes the two depth bands touch at zero area.
    # Reframe the secondary line around the primary line's depth square: its
    # corner-adjacent depth then occupies exactly the same square as the primary
    # corner, matching the canonical typed-L frame and leaving no detached leg.
    #
    # This helper is also used by U/G planning, once per arm, so every selected
    # inside corner follows one geometry rule rather than three sign conventions.
    def fitted_inside_corner(primary, secondary, depth)
      p0 = primary['origin_mm'].map { |value| Float(value) }
      p1 = endpoint(primary)
      s0 = secondary['origin_mm'].map { |value| Float(value) }
      s1 = endpoint(secondary)
      pairs = [[p0, s0, 'start', 'start'], [p0, s1, 'start', 'end'],
               [p1, s0, 'end', 'start'], [p1, s1, 'end', 'end']]
      closest = pairs.min_by do |p, q, _primary_end, _secondary_end|
        Math.hypot(q[0] - p[0], q[1] - p[1])
      end

      primary_end = closest[2]
      secondary_end = closest[3]
      primary_direction = primary['direction'].map { |value| Float(value) }
      secondary_direction = secondary['direction'].map { |value| Float(value) }
      primary_normal = (primary['room_facing_normal'] ||
                        C.normal_for_direction(primary_direction)).map { |value| Float(value) }
      secondary_normal = (secondary['room_facing_normal'] ||
                          C.normal_for_direction(secondary_direction)).map { |value| Float(value) }
      C.assert_right_handed_placement!(primary['id'], primary_direction, primary_normal)
      C.assert_right_handed_placement!(secondary['id'], secondary_direction, secondary_normal)

      primary_into = primary_end == 'start' ? primary_direction : negate_2d(primary_direction)
      primary_away = negate_2d(primary_normal)
      secondary_into = secondary_end == 'start' ? secondary_direction : negate_2d(secondary_direction)
      secondary_away = negate_2d(secondary_normal)
      amount = Float(depth)
      anchor = closest[0].dup

      [primary_into, primary_away].each do |axis|
        alignment = [dot_2d(secondary_into, axis), dot_2d(secondary_away, axis)]
                    .max_by { |value| value.abs }
        next unless alignment < 0

        anchor[0] += axis[0] * amount
        anchor[1] += axis[1] * amount
      end

      secondary_origin = if secondary_end == 'start'
                           anchor
                         else
                           length = Float(secondary['clear_length_mm'])
                           [anchor[0] - (secondary_direction[0] * length),
                            anchor[1] - (secondary_direction[1] * length)]
                         end
      { primary_corner_end: primary_end, secondary_corner_end: secondary_end,
        secondary_origin: secondary_origin, fitted_corner_mm: anchor }
    end

    def negate_2d(vector)
      [-Float(vector[0]), -Float(vector[1])]
    end

    def dot_2d(a, b)
      (Float(a[0]) * Float(b[0])) + (Float(a[1]) * Float(b[1]))
    end

    def picked?(run)
      source = run['source']
      unless source.nil?
        return true if %w[picked_edge derived_from_picks selected_face].include?(source.to_s)
        return run['_geometry_explicit'] unless source.to_s == 'manual'
        return run['_geometry_explicit'] if run.key?('_geometry_explicit')
      end

      run['origin_mm'].is_a?(Array) && run['direction'].is_a?(Array)
    end

    def endpoint(run)
      origin = run['origin_mm'].map { |v| Float(v) }
      direction = run['direction'].map { |v| Float(v) }
      length = Float(run['clear_length_mm'])
      [origin[0] + (direction[0] * length), origin[1] + (direction[1] * length)]
    end

    # The longer clear length becomes leg A. Section 5.1 treats leg swap as a
    # transform of one algorithm, not a second algorithm. Equal-length legs
    # still need a geometry-derived tie-break: selection order is not semantic
    # and must not decide which wall receives the sink/cooking assignments.
    def order_legs(runs)
      sorted = runs.sort_by do |run|
        # Legacy/typed L requests intentionally have no world frame. Preserve
        # their established input order; only picked geometry gets the spatial
        # tie-break that makes selection order irrelevant.
        next [-Float(run['clear_length_mm'])] unless picked?(run)

        origin = Array(run['origin_mm']).map { |value| Float(value) }
        finish = endpoint(run)
        first, last = [origin, finish].sort_by { |point| [point[0], point[1]] }
        [-Float(run['clear_length_mm']), first[0], first[1], last[0], last[1]]
      end
      [sorted[0], sorted[1]]
    end

    # The non-owning run stops one complete cabinet depth plus the catalog's
    # 50 mm door-clearance zone from the join. The owner module remains a normal
    # D-deep rectangular base; only the neighbour's connection projection grows.
    def corner_takeoff(dims)
      Float(dims['cabinet_depth_mm']) + CORNER_CLEARANCE_MM
    end

    # The WALL band stops short by the installed corner assembly's explicit
    # perpendicular projection. For the current 875 mm family that is 475 mm,
    # distinct from both its 370 mm frame and 389 mm finished body. The BASE
    # band uses corner_takeoff instead because its blind corner returns a full
    # base depth plus the explicit door-clearance zone.
    def wall_corner_projection(dims = nil)
      LayoutPlanner.corner_wall_projection_mm(dims)
    end

    def corner_run_depth(dims)
      Float(dims['cabinet_depth_mm']) - Float(dims['front_thickness_mm'])
    end

    # The catalog blind corner uses the ordinary base depth. Builder derives its
    # carcass depth by subtracting the current front thickness.
    def corner_spec_depth(dims)
      Float(dims['cabinet_depth_mm'])
    end

    def blind_corner_width(dims)
      # Width follows the product's hidden return/body depth, not the extra
      # neighbour projection. At the default 619 mm depth this stays 1270 mm;
      # the 50 mm clearance must never make the corner cabinet itself wider.
      CORNER_CATALOG_WIDTH_MM + corner_spec_depth(dims) - CORNER_CATALOG_DEPTH_MM
    end

    def legacy_corner_side(dims)
      corner_run_depth(dims) + CORNER_DOOR_STRIP_MM
    end

    def legacy_corner_spec_depth(dims)
      legacy_corner_side(dims) + Float(dims['front_thickness_mm'])
    end

    # Keep the accessible door at the exterior side and the blind return at the
    # join. Builder's left hand puts the door at local start; right puts it at
    # local end.
    def corner_hinge(corner_end)
      corner_end.to_s == 'start' ? 'right' : 'left'
    end

    def verify_leg!(run, takeoff, label)
      length = Float(run['clear_length_mm'])
      unless length.finite? && length <= LayoutPlanner::MAX_RUN_MM
        raise ArgumentError,
              "The #{label} leg must be no more than #{LayoutPlanner::MAX_RUN_MM} mm."
      end

      usable = length - takeoff
      return if usable >= smallest_width

      raise ArgumentError,
            "The #{label} leg is #{length.round} mm; the " \
            "#{takeoff.round} mm corner unit leaves only #{usable.round} mm, " \
            "which is under the #{smallest_width} mm minimum cabinet."
    end

    def smallest_width
      C::SMALLEST_WIDTH_BY_LEVEL['base']
    end

    # =========================================================================
    # Leg lineups
    # =========================================================================

    # Long leg: refrigerator anchors the EXTERIOR terminal (map 5.7). The
    # preferred recommendation inserts a real landing/preparation cabinet
    # before the sink, then preserves landing space on the sink's other side.
    # A requested one-cabinet relationship remains a real module even when the
    # run is tight; the compact width is selected before the planner refuses.
    def plan_long_leg(run, takeoff, dims, random, policy, corner_end, preferences)
      usable = Float(run['clear_length_mm']) - takeoff
      fridge_width = Float(LayoutPlanner.fridge_spec(preferences)['width_mm'])
      # The long leg normally carries the sink. A seeded work-centre swap keeps
      # the refrigerator here but moves the oven into the sink's old position,
      # so the two roles must be budgeted independently rather than assuming
      # every L cooks on the short leg.
      sink_here = sink_on_long_leg?(preferences)
      oven_here = cooking_on_long_leg?(preferences)
      cleanup = LayoutPlanner.cleanup_slots(preferences, true)
      reserved = fridge_width
      reserved += LayoutPlanner.cleanup_width(preferences) if sink_here
      reserved += OVEN_WIDTH_MM if oven_here

      if usable < reserved
        needed = if sink_here && oven_here
                   "refrigerator, a #{LayoutPlanner.cleanup_width(preferences).round} mm " \
                   "cleanup package, and a #{OVEN_WIDTH_MM} mm oven"
                 elsif sink_here
                   "refrigerator and a #{LayoutPlanner.cleanup_width(preferences).round} mm " \
                   'cleanup package'
                 elsif oven_here
                   "refrigerator and a #{OVEN_WIDTH_MM} mm oven"
                 else
                   'refrigerator'
                 end
        raise ArgumentError,
              "The long leg is #{Float(run['clear_length_mm']).round} mm. A " \
              "#{takeoff.round} mm corner unit plus a #{fridge_width.round} mm " \
              "#{needed} need " \
              "#{(takeoff + reserved).round} mm - lengthen this run to at least " \
              "#{(takeoff + reserved).round} mm."
      end

      anchored = LayoutPlanner.fridge_slots(preferences)
      sink_landing = nil
      oven_landing = nil
      if sink_here && oven_here
        landings = preferred_long_work_center_separators(
          usable, reserved, random, policy, preferences
        )
        if landings.nil?
          sink_separator = one_cabinet?(preferences, 'sink_gap') ?
            FRIDGE_SINK_SEPARATOR_WIDTHS.min : 0
          oven_separator = LayoutPlanner::WET_HOT_SEPARATOR_WIDTHS.min
          far_landing = [SINK_SECONDARY_LANDING_MIN_MM,
                         COOKING_OUTER_LANDING_MIN_MM].max
          need = takeoff + reserved + sink_separator + oven_separator + far_landing
          raise ArgumentError,
                "The long L leg needs separate landing cabinets for its requested " \
                "work-centre relationships; lengthen this run to at least " \
                "#{need.ceil} mm or choose another work-zone arrangement."
        end
        sink_landing = landings[0]
        oven_landing = landings[1]
        reserved += [sink_landing, oven_landing].compact.inject(0) do |sum, width|
          sum + width
        end
      elsif sink_here && one_cabinet?(preferences, 'sink_gap')
        sink_landing = preferred_landing_width(usable, reserved,
                                               SINK_SECONDARY_LANDING_MIN_MM,
                                               random, policy, preferences, true)
        if sink_landing.nil?
          need = takeoff + reserved + COMPACT_SEPARATOR_WIDTHS.min
          raise ArgumentError,
                "The long L leg needs a landing cabinet between refrigerator and " \
                "sink; lengthen this run to at least #{need.ceil} mm or choose " \
                'adjacent sink spacing.'
        end
        reserved += sink_landing
      elsif oven_here && long_oven_spacing_requested?(preferences)
        oven_landing = preferred_landing_width(usable, reserved,
                                               COOKING_OUTER_LANDING_MIN_MM,
                                               random, policy, preferences)
        if oven_landing.nil?
          need = takeoff + reserved + LayoutPlanner::WET_HOT_SEPARATOR_WIDTHS.min +
                 COOKING_OUTER_LANDING_MIN_MM
          raise ArgumentError,
                "The long L leg needs a preparation cabinet before the oven; " \
                "lengthen this run to at least #{need.ceil} mm or choose " \
                'another work-zone arrangement.'
        end
        reserved += oven_landing
      end
      anchored << spacing_storage_slot(sink_landing) unless sink_landing.nil?
      anchored.concat(cleanup) if sink_here
      anchored << spacing_storage_slot(oven_landing) unless oven_landing.nil?
      anchored << LayoutPlanner.oven_slot if oven_here
      # This residual is on the refrigerator-bearing exterior leg. Preserve a
      # 200 mm one-drawer base when the remainder is 200-299 mm; any smaller
      # tail remains installation scribe beyond the fridge rather than turning
      # the fridge-side end into a filler-only gap.
      storage = residual_slots_for_l(usable - reserved, random, policy, true)
      # With compact swapped work centres, the residual is the useful
      # preparation cabinet between cold and hot - never a cabinet marooned
      # beyond the oven. The blind-corner worktop remains the landing on the
      # oven's corner side. Generated fillers are still normalized to the
      # refrigerator terminal by finish_multi.
      if oven_here && !sink_here && !long_oven_spacing_requested?(preferences) &&
         !storage.empty?
        oven = anchored.pop
        anchored.concat(storage)
        anchored << oven
        storage = []
      end
      # Leg A carries the corner unit, at whichever end the join owns, so the
      # refrigerator still anchors the exterior terminal.
      corner = [corner_slot(dims, corner_end)]
      slots = if corner_end == 'end'
                anchored + storage + corner
              else
                corner + storage + anchored.reverse
              end
      LayoutPlanner.assign_mirrored_integrated_fridge_hinges!(slots)
      build_modules(slots, 'A', dims)
    end

    # This is the catalog blind-corner recipe: one standard door, one fixed
    # distance zone and a hidden return behind the perpendicular cabinet line.
    def corner_slot(dims, corner_end = 'end')
      { 'kind' => 'blind_corner', 'width' => blind_corner_width(dims),
         'depth' => corner_spec_depth(dims),
         'handedness' => corner_hinge(corner_end) }
    end

    # Short leg carries cooking on the perpendicular wall. In the preferred
    # arrangement a preparation cabinet stands between the inside corner and
    # the oven, while usable landing remains on the exterior side. This keeps
    # heat away from the congested corner and produces a practical L workflow.
    def plan_short_leg(run, takeoff, dims, random, policy, corner_end, preferences)
      usable = Float(run['clear_length_mm']) - takeoff
      cleanup = LayoutPlanner.cleanup_slots(preferences, false)
      sink_here = sink_on_short_leg?(preferences)
      oven_here = cooking_on_short_leg?(preferences)

      minimum = 0
      minimum += OVEN_WIDTH_MM if oven_here
      minimum += LayoutPlanner.cleanup_width(preferences) if sink_here
      if usable < minimum
        raise ArgumentError,
              "The short leg leaves #{usable.round} mm after the corner, which cannot " \
              "hold the #{minimum} mm of fixed work centers it must carry."
      end

      # `oven_sink_gap` is the COOKING separation, independent of where the sink
      # ended up. With the sink on the far leg it buys a preparation cabinet
      # between the congested corner and the oven; with the sink on this leg it
      # buys the cabinet between sink and oven, which is the relationship the
      # cook actually stands in.
      reserved = 0
      reserved += OVEN_WIDTH_MM if oven_here
      reserved += LayoutPlanner.cleanup_width(preferences) if sink_here
      separator = []
      separator_requested = if sink_here && oven_here
                              true
                            elsif sink_here
                              short_sink_spacing_requested?(preferences)
                            else
                              oven_here && one_cabinet?(preferences, 'oven_sink_gap')
                            end
      if separator_requested
        landing_min = sink_here && !oven_here ?
          SINK_SECONDARY_LANDING_MIN_MM : COOKING_OUTER_LANDING_MIN_MM
        landing = preferred_landing_width(usable, reserved,
                                          landing_min,
                                          random, policy, preferences)
        if landing.nil?
          landing_min = sink_here && !oven_here ?
            SINK_SECONDARY_LANDING_MIN_MM : COOKING_OUTER_LANDING_MIN_MM
          need = takeoff + reserved + LayoutPlanner::WET_HOT_SEPARATOR_WIDTHS.min + landing_min
          between = if sink_here && oven_here
                      'sink and oven'
                    elsif sink_here
                      'the corner and sink'
                    else
                      'the corner and oven'
                    end
          raise ArgumentError,
                "The short L leg needs a preparation cabinet between #{between}; " \
                "lengthen this run to at least #{need.ceil} mm or choose another " \
                'work-zone arrangement.'
        end
        separator << spacing_storage_slot(landing)
        reserved += landing
      end

      oven = LayoutPlanner.oven_slot
      # Corner-side first. When the work-centre variant moves the oven away,
      # the sink occupies the same short-leg slot the oven normally owns. This
      # keeps the arrow variant visually comparable instead of merely adding a
      # second sink somewhere in the residual storage.
      inner = if sink_here && oven_here
                cleanup + separator + [oven]
              elsif sink_here
                separator + cleanup
              elsif oven_here
                separator + [oven]
              else
                []
              end
      storage = residual_slots_for_l(usable - reserved, random, policy, false)
      slots = if corner_end == 'start'
                inner + storage
              else
                storage + inner.reverse
              end
      build_modules(slots, 'B', dims)
    end

    def one_cabinet?(preferences, key)
      preferences.is_a?(Hash) && preferences[key].to_s == 'one_cabinet'
    end

    def short_leg_ratio(long, short)
      length = Float(long['clear_length_mm'])
      return 0.0 if length <= 0.0

      Float(short['clear_length_mm']) / length
    end

    # 'auto' until resolve_preferences pins it to a real leg.
    def sink_leg(preferences)
      value = preferences.is_a?(Hash) ? preferences['sink_leg'].to_s : ''
      SINK_LEGS.include?(value) ? value : 'auto'
    end

    def sink_on_short_leg?(preferences)
      sink_leg(preferences) == 'short'
    end

    def sink_on_long_leg?(preferences)
      sink_leg(preferences) == 'long'
    end

    def requested_cooking_leg(preferences)
      value = preferences.is_a?(Hash) ? preferences['cooking_leg'].to_s : ''
      COOKING_LEGS.include?(value) ? value : 'auto'
    end

    def opposite_leg(value)
      value.to_s == 'long' ? 'short' : 'long'
    end

    # After resolve_preferences this is always a concrete leg. Old recipes and
    # requests still default to the established short-leg cooking position.
    def cooking_leg(preferences)
      value = preferences.is_a?(Hash) ? preferences['cooking_leg'].to_s : ''
      %w[long short].include?(value) ? value : 'short'
    end

    def cooking_on_long_leg?(preferences)
      cooking_leg(preferences) == 'long'
    end

    def cooking_on_short_leg?(preferences)
      cooking_leg(preferences) == 'short'
    end

    # In a swapped L the requested gap is no longer literally sink-to-oven on
    # one run. Keep the same useful design intent by giving each relocated
    # work centre a preparation/landing cabinet on its own wing.
    def long_oven_spacing_requested?(preferences)
      one_cabinet?(preferences, 'oven_sink_gap') ||
        one_cabinet?(preferences, 'sink_gap')
    end

    def short_sink_spacing_requested?(preferences)
      one_cabinet?(preferences, 'sink_gap') ||
        one_cabinet?(preferences, 'oven_sink_gap')
    end

    # Can the cooking leg take the sink as well as the oven while retaining the
    # mandatory cabinet between them and the landing beyond them?
    def short_leg_carries_sink?(short_usable, preferences, policy)
      fixed = OVEN_WIDTH_MM + LayoutPlanner.cleanup_width(preferences)
      !preferred_landing_candidates(
        short_usable, fixed, COOKING_OUTER_LANDING_MIN_MM, policy
      ).empty?
    end

    # Return the closest buildable effective preference set for one concrete
    # sink/cooking assignment. Compact candidates may relax cold/wet or
    # split-wing landing preferences, but never the cabinet between a same-run
    # sink and cooking module.
    def assignment_resolution(long_usable, short_usable, preferences, policy,
                              sink_value, cooking_value)
      if work_center_assignment_fits?(
        long_usable, short_usable, preferences, policy,
        sink_value, cooking_value
      )
        return { 'preferences' => C.deep_copy(preferences),
                 'relaxed_keys' => [] }
      end

      keys = compact_gap_keys_for_assignment(
        preferences, sink_value, cooking_value
      )
      if keys.empty?
        # No optional relationship remains to relax. Preserve the assignment
        # only when its fixed centres and supported terminal residuals fit.
        # A same-run pair that failed above must try another assignment instead
        # of bypassing its mandatory wet/hot separator.
        return nil if sink_value == cooking_value

        if fixed_assignment_fits?(
          long_usable, short_usable, preferences, policy,
          sink_value, cooking_value
        )
          return { 'preferences' => C.deep_copy(preferences),
                   'relaxed_keys' => [] }
        end
        return nil
      end

      key_sets = if sink_value == 'long' && keys.length > 1
                   [[keys[0]], [keys[1]], keys]
                 else
                   [keys]
                 end
      # A same-wing sink/cooking pair may relax the cold/wet preference, but its
      # own separator is never a compactable key.
      key_sets = key_sets.reject do |relaxed|
        sink_value == cooking_value && relaxed.include?('oven_sink_gap')
      end
      key_sets.each do |relaxed|
        compact = C.deep_copy(preferences)
        relaxed.each { |key| compact[key] = 'adjacent' }
        fits = if sink_value == 'short' && cooking_value == 'long' &&
                  relaxed.sort == keys.sort
                 compact_work_center_swap_fits?(
                   long_usable, short_usable, preferences, policy
                 )
               elsif sink_value == 'long' && cooking_value == 'short' &&
                     relaxed == ['sink_gap']
                 compact_default_work_center_split_fits?(
                   long_usable, short_usable, preferences, policy
                 )
               else
                 work_center_assignment_fits?(
                   long_usable, short_usable, compact, policy,
                   sink_value, cooking_value
                 )
               end
        next unless fits

        return { 'preferences' => compact, 'relaxed_keys' => relaxed }
      end
      nil
    end

    def compact_gap_keys_for_assignment(preferences, sink_value, cooking_value)
      requested = []
      if sink_value == 'long' && cooking_value == 'short'
        requested << 'sink_gap' if one_cabinet?(preferences, 'sink_gap')
        requested << 'oven_sink_gap' if one_cabinet?(preferences, 'oven_sink_gap')
      elsif sink_value == 'short' && cooking_value == 'long'
        if one_cabinet?(preferences, 'sink_gap') ||
           one_cabinet?(preferences, 'oven_sink_gap')
          requested << 'sink_gap' if one_cabinet?(preferences, 'sink_gap')
          requested << 'oven_sink_gap' if one_cabinet?(preferences, 'oven_sink_gap')
        end
      elsif sink_value == 'long' && cooking_value == 'long'
        requested << 'sink_gap' if one_cabinet?(preferences, 'sink_gap')
      end
      requested
    end

    # Physical envelope check used only after the explicit separator choices
    # have been exhausted. It mirrors the fixed widths each leg planner reserves
    # and also verifies that both residuals can be closed by supported storage or
    # a terminal scribe.
    def fixed_assignment_fits?(long_usable, short_usable, preferences, policy,
                               sink_value, cooking_value)
      long_fixed = Float(LayoutPlanner.fridge_spec(preferences)['width_mm'])
      long_fixed += LayoutPlanner.cleanup_width(preferences) if sink_value == 'long'
      long_fixed += OVEN_WIDTH_MM if cooking_value == 'long'
      short_fixed = 0.0
      short_fixed += LayoutPlanner.cleanup_width(preferences) if sink_value == 'short'
      short_fixed += OVEN_WIDTH_MM if cooking_value == 'short'
      long_remainder = long_usable - long_fixed
      short_remainder = short_usable - short_fixed
      long_remainder >= -0.001 && short_remainder >= -0.001 &&
        compact_residual_fillable?(long_remainder, policy) &&
        compact_residual_fillable?(short_remainder, policy)
    end

    # Test the actual alternate lineup before selecting it. A layout is only a
    # useful arrow variant when the long wing can hold fridge+oven and the short
    # wing can hold the sink with its remaining landing; otherwise the normal
    # planner/fallback path remains authoritative.
    def work_center_swap_fits?(long_usable, short_usable, preferences, policy)
      fridge_width = Float(LayoutPlanner.fridge_spec(preferences)['width_mm'])
      long_fixed = fridge_width + OVEN_WIDTH_MM
      long_ok = if long_oven_spacing_requested?(preferences)
                  !preferred_landing_candidates(
                    long_usable, long_fixed,
                    COOKING_OUTER_LANDING_MIN_MM, policy
                  ).empty?
                else
                  remainder = long_usable - long_fixed
                  remainder >= COOKING_OUTER_LANDING_MIN_MM &&
                    LayoutPlanner.fillable?(remainder, policy)
                end

      short_fixed = LayoutPlanner.cleanup_width(preferences)
      short_ok = if short_sink_spacing_requested?(preferences)
                   !preferred_landing_candidates(
                     short_usable, short_fixed,
                     SINK_SECONDARY_LANDING_MIN_MM, policy
                   ).empty?
                 else
                   remainder = short_usable - short_fixed
                   remainder >= SINK_SECONDARY_LANDING_MIN_MM &&
                     LayoutPlanner.fillable?(remainder, policy)
                 end

      long_ok && short_ok
    end

    # A constrained L may not hold the full requested separator on each
    # relocated wing, but it can still provide a useful and safe swap. The
    # residual long-wing cabinet becomes preparation space between refrigerator
    # and oven, while the blind-corner worktop supplies the oven's other landing.
    def compact_work_center_swap_fits?(long_usable, short_usable, preferences,
                                       policy)
      compact = C.deep_copy(preferences)
      compact['sink_gap'] = 'adjacent'
      compact['oven_sink_gap'] = 'adjacent'
      work_center_swap_fits?(long_usable, short_usable, compact, policy)
    end

    def default_work_center_split_fits?(long_usable, short_usable, preferences,
                                        policy)
      fridge_width = Float(LayoutPlanner.fridge_spec(preferences)['width_mm'])
      long_fixed = fridge_width + LayoutPlanner.cleanup_width(preferences)
      long_ok = if one_cabinet?(preferences, 'sink_gap')
                  !preferred_landing_candidates(
                    long_usable, long_fixed,
                    SINK_SECONDARY_LANDING_MIN_MM, policy, true
                  ).empty?
                else
                  remainder = long_usable - long_fixed
                  remainder >= SINK_SECONDARY_LANDING_MIN_MM &&
                    LayoutPlanner.fillable?(remainder, policy)
                end
      short_fixed = OVEN_WIDTH_MM
      short_ok = if one_cabinet?(preferences, 'oven_sink_gap')
                   !preferred_landing_candidates(
                     short_usable, short_fixed,
                     COOKING_OUTER_LANDING_MIN_MM, policy
                   ).empty?
                 else
                   remainder = short_usable - short_fixed
                   remainder >= COOKING_OUTER_LANDING_MIN_MM &&
                     LayoutPlanner.fillable?(remainder, policy)
                 end
      long_ok && short_ok
    end

    # The cold+wet L variant deliberately relaxes only the requested full
    # cabinet between refrigerator and sink. Test that exact compact
    # arrangement before offering it; the normal cooking landing and all
    # partition/filler constraints remain mandatory.
    def compact_default_work_center_split_fits?(long_usable, short_usable,
                                                preferences, policy)
      compact = C.deep_copy(preferences)
      compact['sink_gap'] = 'adjacent'
      default_work_center_split_fits?(
        long_usable, short_usable, compact, policy
      )
    end

    def work_center_assignment_fits?(long_usable, short_usable, preferences,
                                     policy, sink_value, cooking_value)
      if sink_value == 'short' && cooking_value == 'long'
        return work_center_swap_fits?(
          long_usable, short_usable, preferences, policy
        )
      end
      if sink_value == 'long' && cooking_value == 'short'
        return default_work_center_split_fits?(
          long_usable, short_usable, preferences, policy
        )
      end
      if sink_value == 'short' && cooking_value == 'short'
        return short_leg_carries_sink?(short_usable, preferences, policy)
      end

      long_leg_carries_both_work_centers?(
        long_usable, preferences, policy
      )
    end

    # A same-wing lineup has one optional cold/wet relationship and one hard
    # wet/hot separator. Enumerate their widths as a pair so accepting the
    # first can never consume the room required by the second. The mandatory
    # cooking-side member uses the 600/400/300/200 preparation-width family.
    def long_work_center_separator_candidates(usable, fixed_width, preferences,
                                              policy)
      sink_widths = if one_cabinet?(preferences, 'sink_gap')
                      FRIDGE_SINK_SEPARATOR_WIDTHS
                    else
                      [nil]
                    end
      oven_widths = LayoutPlanner::WET_HOT_SEPARATOR_WIDTHS
      far_landing = [SINK_SECONDARY_LANDING_MIN_MM,
                     COOKING_OUTER_LANDING_MIN_MM].max
      candidates = []
      sink_widths.each do |sink_width|
        oven_widths.each do |oven_width|
          used = (sink_width || 0) + (oven_width || 0)
          remainder = usable - fixed_width - used
          next unless remainder >= far_landing
          next unless LayoutPlanner.fillable?(remainder, policy)

          candidates << [sink_width, oven_width]
        end
      end
      candidates
    end

    def long_leg_carries_both_work_centers?(usable, preferences, policy)
      fixed = Float(LayoutPlanner.fridge_spec(preferences)['width_mm']) +
              LayoutPlanner.cleanup_width(preferences) + OVEN_WIDTH_MM
      !long_work_center_separator_candidates(
        usable, fixed, preferences, policy
      ).empty?
    end

    def preferred_long_work_center_separators(usable, fixed_width, random,
                                               policy, preferences)
      candidates = long_work_center_separator_candidates(
        usable, fixed_width, preferences, policy
      )
      return nil if candidates.empty?

      if one_cabinet?(preferences, 'sink_gap')
        preferred_sink_width = FRIDGE_SINK_SEPARATOR_WIDTHS.detect do |width|
          candidates.any? { |pair| pair[0] == width }
        end
        candidates = candidates.select { |pair| pair[0] == preferred_sink_width }
      end

      priority = preferences.is_a?(Hash) ? preferences['layout_priority'].to_s : ''
      scored = candidates.map do |pair|
        widths = pair.compact
        mirror_penalty = if policy == 'mirror_base_seams'
                           widths.count { |width| !C.mirrorable_width?(width) }
                         else
                           0
                         end
        total = widths.inject(0) { |sum, width| sum + width }
        target_penalty = widths.inject(0) do |sum, width|
          sum + (600 - width).abs
        end
        priority_score = case priority
                         when 'prep' then -total
                         when 'storage' then total
                         else target_penalty
                         end
        [[mirror_penalty, priority_score, target_penalty, -total,
          pair.map { |width| width || 0 }], pair]
      end
      minimum_mirror_penalty = scored.map { |score, _pair| score[0] }.min
      ranked = scored.select do |score, _pair|
        score[0] == minimum_mirror_penalty
      end.sort_by(&:first)
      if %w[prep storage].include?(priority)
        return ranked.first[1]
      end

      limit = [LayoutPlanner::LAYOUT_VARIANT_POOL_SIZE, ranked.length].min
      ranked.first(limit)[random.rand(limit)][1]
    end

    # Choose the highest-ranked real separator whose residual can still be
    # built. Normal preparation widths win; the shipped 400/300/200 mm compact
    # bases are the last safe rung before the assignment is refused.
    def preferred_landing_candidates(usable, fixed_width, far_landing, policy,
                                     allow_compact = false)
      if allow_compact
        return fridge_sink_landing_candidates(
          usable, fixed_width, policy
        )
      end

      normal = full_landing_candidates(
        usable, fixed_width, far_landing, policy
      )
      return normal unless normal.empty?

      compact_landing_candidates(usable, fixed_width, far_landing, policy)
    end

    def fridge_sink_landing_candidates(usable, fixed_width, policy)
      FRIDGE_SINK_SEPARATOR_WIDTHS.select do |width|
        remainder = usable - fixed_width - width
        remainder >= -0.001 &&
          compact_residual_fillable?(remainder, policy)
      end
    end

    def full_landing_candidates(usable, fixed_width, far_landing, policy)
      LayoutPlanner::SPACER_WIDTHS.select do |width|
        remainder = usable - fixed_width - width
        remainder >= far_landing && LayoutPlanner.fillable?(remainder, policy)
      end
    end

    def compact_landing_candidates(usable, fixed_width, far_landing, policy)
      COMPACT_SEPARATOR_WIDTHS.select do |width|
        remainder = usable - fixed_width - width
        remainder >= far_landing &&
          compact_residual_fillable?(remainder, policy)
      end
    end

    def preferred_landing_width(usable, fixed_width, far_landing, random, policy,
                                preferences = nil, allow_compact = false)
      candidates = preferred_landing_candidates(
        usable, fixed_width, far_landing, policy, allow_compact
      )
      return nil if candidates.empty?
      return candidates.first if allow_compact

      priority = preferences.is_a?(Hash) ? preferences['layout_priority'].to_s : ''
      if %w[prep storage].include?(priority)
        mirrorable = if policy == 'mirror_base_seams'
                       candidates.select { |width| C.mirrorable_width?(width) }
                     else
                       candidates
                     end
        mirrorable = candidates if mirrorable.empty?
        return priority == 'prep' ? mirrorable.max : mirrorable.min
      end

      LayoutPlanner.variant_width(candidates, random, policy)
    end

    # A compact separator is still a catalog cabinet. If the separator leaves
    # an awkward residual (for example 330 mm), close that residual with a
    # supported compact cabinet plus a terminal scribe rather than manufacturing
    # a filler in the middle of a work zone.
    def compact_residual_fillable?(amount, policy)
      return false if amount < -0.001
      return true if amount <= LayoutPlanner::MAX_SCRIBE_FILLER_MM + 0.001
      return true if LayoutPlanner.fillable?(amount, policy)

      !compact_residual_width(amount).nil?
    end

    def compact_residual_width(amount)
      COMPACT_SEPARATOR_WIDTHS.select do |width|
        remainder = amount - width
        remainder >= -0.001 &&
          remainder <= LayoutPlanner::MAX_SCRIBE_FILLER_MM + 0.001
      end.max
    end

    def spacing_storage_slot(width)
      slot = { 'kind' => 'storage', 'width' => width }
      if (Float(width) - LayoutPlanner::COMPACT_TERMINAL_WIDTH_MM).abs <= 0.001
        slot['drawers'] = 1
        slot['shelves'] = 0
        slot['compact_one_drawer'] = true
      end
      slot
    end

    def residual_slots_for_l(amount, random, policy, refrigerator_terminal)
      return [] if amount <= 0.001

      # Preserve the shipped 200 mm one-drawer product whenever a compact
      # terminal remainder is available on the perpendicular leg as well.
      if amount >= LayoutPlanner::COMPACT_TERMINAL_WIDTH_MM && amount < 300
        remainder = amount - LayoutPlanner::COMPACT_TERMINAL_WIDTH_MM
        if remainder < 20.0
          return [spacing_storage_slot(amount).merge(
            'drawers' => 1, 'shelves' => 0, 'compact_one_drawer' => true,
            'terminal_compact' => true
          )]
        end
        return [spacing_storage_slot(LayoutPlanner::COMPACT_TERMINAL_WIDTH_MM).merge(
          'terminal_compact' => true
        ), LayoutPlanner.filler_slot(remainder)].
          reject { |slot| slot['kind'] == 'filler' && slot['width'] <= 0.001 }
      end

      begin
        return if refrigerator_terminal && amount <= 0.001

        return refrigerator_terminal ?
          LayoutPlanner.refrigerator_terminal_slots(amount, random, policy) :
          LayoutPlanner.partition_slots(amount, random, policy)
      rescue ArgumentError => error
        compact_width = compact_residual_width(amount)
        raise error if compact_width.nil?

        remainder = amount - compact_width
        slots = [spacing_storage_slot(compact_width)]
        slots << LayoutPlanner.filler_slot(remainder) if remainder > 0.001
        slots
      end
    end

    def build_modules(slots, run_id, dims)
      slots.each_with_index.map do |slot, index|
        entry = LayoutPlanner.build_module("#{run_id}#{index + 1}", slot, dims)
        entry['run_id'] = run_id
        entry
      end
    end

    # =========================================================================
    # Runs and the join
    # =========================================================================

    def leg_run(id, run, takeoff, dims, modules, direction, origin, takeoff_end)
      # Typed runs receive a canonical direction/origin during request
      # normalization, but their frame is still chosen by the L planner (for
      # example when the refrigerator side rotates the recommendation). Their
      # input normal therefore cannot be carried across that transform. Picked
      # geometry, on the other hand, must preserve the surveyed room-facing
      # normal alongside its surveyed direction.
      normal = picked?(run) ?
               (run['room_facing_normal'] || C.normal_for_direction(direction)) :
               C.normal_for_direction(direction)
      normal = normal.map { |v| Float(v) }
      C.assert_right_handed_placement!(id, direction, normal)
      {
        'id' => id,
        'kind' => 'wall',
        'source_run_id' => run['id'],
        'origin_mm' => origin,
        'direction' => direction,
        'room_facing_normal' => normal,
        'clear_length_mm' => Float(run['clear_length_mm']),
        'levels' => {
          'base' => {
            'cabinet_depth_mm' => dims['cabinet_depth_mm'],
            'module_ids_start_to_end' => modules.map { |entry| entry['id'] }
          }
        },
        # Not part of the recipe contract; the caller strips this after using it
        # to position the wall band. Kept here so the takeoff is computed once.
        '_takeoff_start_mm' => (takeoff_end == 'start' ? takeoff : 0.0),
        '_takeoff_end_mm' => (takeoff_end == 'end' ? takeoff : 0.0)
      }
    end

    def verify_picked_corner!(long, short)
      a = long['direction'].map { |value| Float(value) }
      b = short['direction'].map { |value| Float(value) }
      dot = (a[0] * b[0]) + (a[1] * b[1])
      angle = Math.acos([[dot.abs, 1.0].min, -1.0].max) * 180.0 / Math::PI
      tolerance = C.default_pick_tolerances['corner_square_tolerance_deg']
      return if (angle - 90.0).abs <= tolerance

      raise ArgumentError,
            "NON_SQUARE_CORNER_UNSUPPORTED: picked L legs meet at #{angle.round(2)} degrees; " \
            'the current corner cabinet and worktop require a square 90 degree join.'
    end

    # Section 5.3: the corner is owned once, by the join. The unit itself is a
    # module on leg A, so A's base takeoff is zero - its own lineup already
    # accounts for the cabinet - while B gives up the blind return projection.
    # Keep body depth, projection, and clearance explicit just as the wall
    # blind-corner profile does; builders can then connect the two fronts without
    # guessing whether a stored takeoff is a carcass depth or an assembly span.
    def corner_join(corner_projection, geometry, corner_module, wall_projection,
                    corner_body_depth = nil)
      wall_owner = corner_module && corner_module['run_id'] || 'A'
      body_depth = corner_body_depth.nil? ? corner_projection.to_f - CORNER_CLEARANCE_MM :
                    Float(corner_body_depth)
      {
        'id' => 'C1',
        'type' => 'inside_corner',
        'run_ids' => %w[A B],
        'run_ends' => { 'A' => geometry[:a_corner_end], 'B' => geometry[:b_corner_end] },
        'handedness' => 'right',
        'measured_angle_deg' => 90.0,
        'levels' => {
          'base' => {
          'solution' => CORNER_FAMILY,
            'takeoff_mm' => { 'A' => 0.0, 'B' => corner_projection },
            'corner_body_depth_mm' => body_depth,
            'corner_projection_mm' => corner_projection,
            'corner_clearance_mm' => corner_projection.to_f - body_depth,
            # Named so the builder places and tops the unit without re-deriving
            # which module in A's lineup is the corner.
            'module_id' => corner_module.nil? ? nil : corner_module['id'],
            'owner_run_id' => 'A',
            'worktop_strategy' => 'corner_piece_plus_slabs'
          },
          # The owning leg carries the structural blind wall assembly. Its wall
          # takeoff is therefore zero at the owned end; the other leg gives up
          # the assembly's explicit projection so the return closes correctly.
          # LayoutPlanner fills the structural module and its special span after
          # the ordinary wall spans are partitioned.
          'wall' => {
            'solution' => 'blind_corner',
            'owner_run_id' => wall_owner,
            'takeoff_mm' => {
              'A' => wall_owner == 'A' ? 0.0 : wall_projection,
              'B' => wall_owner == 'B' ? 0.0 : wall_projection
            }
          }
        }
      }
    end

    def work_centers(long_modules, short_modules)
      centers = {}
      # Both work centres are looked for across both legs: a seeded L variant
      # may put the sink on the normal cooking wall, or the oven on the normal
      # sink/refrigerator wall.
      (long_modules + short_modules).each do |entry|
        case entry['kind']
        when 'refrigeration'
          if centers['refrigeration'].nil?
            centers['refrigeration'] = { 'module_id' => entry['id'] }
          else
            centers['refrigeration']['module_ids'] ||= [centers['refrigeration']['module_id']]
            centers['refrigeration']['module_ids'] << entry['id']
          end
        when 'sink'
          dishwasher_id = centers['cleanup'] &&
                          centers['cleanup']['dishwasher_module_id']
          centers['cleanup'] = { 'module_id' => entry['id'],
                                 'dishwasher_module_id' => dishwasher_id }
        when 'dishwasher'
          centers['cleanup'] ||= { 'module_id' => nil,
                                   'dishwasher_module_id' => nil }
          centers['cleanup']['dishwasher_module_id'] = entry['id']
        end
      end
      oven = (long_modules + short_modules).detect do |entry|
        # A tall oven is an added full-height appliance. The work-centre
        # record must continue to point at the base oven/hob that owns the
        # countertop cooking surface and hood relationship.
        C.base_cooking_module?(entry)
      end
      centers['cooking'] = oven.nil? ? nil : { 'module_id' => oven['id'] }
      centers
    end

    def assumptions(preference_fallbacks = [])
      [
        { 'code' => 'ROOM_BOUNDARY_UNKNOWN', 'source' => 'l_planner_v2' },
        { 'code' => 'OPENINGS_NOT_CHECKED', 'source' => 'l_planner_v2' },
        # Only work-centre relationships can be evaluated without a surveyed
        # entrance, windows and north vector; sector/door claims stay explicit
        # unknowns rather than being advertised as satisfied.
        { 'code' => 'FENG_SHUI_TIER1_ONLY', 'source' => 'l_planner_v2' },
        # The blind return follows the base construction depth and adds the
        # catalog's fixed 50 mm door-clearance zone; both legs still share the
        # same base construction depth.
        { 'code' => 'CORNER_UNIT_ASSUMES_EQUAL_RUN_DEPTHS', 'source' => 'l_planner_v2' }
      ] + C.deep_copy(preference_fallbacks || [])
    end
  end
end

# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.
# No sibling `require` here on purpose. A signed release ships these files as
# encrypted .rbe, which plain `require` cannot load - only `Sketchup.require`
# resolves them. Load order is owned by main.rb, exactly as every other module
# in this extension does it; tests require their dependencies explicitly.

module KitchenCrafter
  # Opening records and the band-blocking derivation of
  # AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md section 9.4. Milestone 0, stage 5.
  # No SketchUp API and no geometry.
  #
  # This is what phase 5 subtracts from the wall band. Sill and head heights are
  # mandatory rather than decorative: without them a window is indistinguishable
  # from a door, and a planner would either interrupt the base run under every
  # window or hang cabinets across every one of them.
  module LayoutOpenings
    module_function

    C = LayoutContract

    EPSILON = 0.001

    # =========================================================================
    # Normalization
    # =========================================================================

    def normalize(list)
      return [] if list.nil?

      raise ArgumentError, 'openings must be an array.' unless list.is_a?(Array)

      seen = {}
      list.each_with_index.map do |item, index|
        opening = normalize_opening(item, index)
        raise ArgumentError, "Duplicate opening id #{opening['id'].inspect}." if seen.key?(opening['id'])

        seen[opening['id']] = true
        opening
      end
    end

    def normalize_opening(raw, index)
      raise ArgumentError, "openings[#{index}] must be an object." unless raw.is_a?(Hash)

      id = C.value_of(raw, 'id').to_s
      raise ArgumentError, "openings[#{index}] is missing an id." if id.empty?

      kind = C.value_of(raw, 'kind').to_s
      raise ArgumentError, "Opening #{id} has unknown kind #{kind.inspect}." unless C.opening_kind?(kind)

      status_raw = C.value_of(raw, 'status')
      status = status_raw.nil? ? nil : status_raw.to_s
      unless status_raw.nil? || C::AUDIT_STATUSES.include?(status)
        raise ArgumentError, "Opening #{id} has unknown status #{status.inspect}."
      end

      opening = {
        'id' => id,
        'kind' => kind,
        'run_id' => optional_string(raw, 'run_id'),
        'sill_height_mm' => optional_number(raw, 'sill_height_mm', "opening #{id}"),
        'head_height_mm' => optional_number(raw, 'head_height_mm', "opening #{id}"),
        'operable' => boolean_value(
          C.value_of(raw, 'operable'), false, "opening #{id} operable"
        ),
        'source' => audit_source(raw, id),
        'status' => status
      }

      interval = span_of(raw, id)
      opening['start_mm'] = interval[0]
      opening['end_mm'] = interval[1]

      sill = opening['sill_height_mm']
      head = opening['head_height_mm']
      if sill && sill < 0.0
        raise ArgumentError, "Opening #{id} sill_height_mm must be non-negative."
      end
      if head && head < 0.0
        raise ArgumentError, "Opening #{id} head_height_mm must be non-negative."
      end
      if !sill.nil? && !head.nil? && head <= sill
        raise ArgumentError, "Opening #{id} must have its head above its sill."
      end

      opening.merge!(swing_fields(raw, id))
      opening
    end

    def swing_fields(raw, id)
      direction = C.value_of(raw, 'swing_direction')
      return {} if direction.nil?

      value = direction.to_s
      unless C::SWING_DIRECTIONS.include?(value)
        raise ArgumentError, "Opening #{id} has unknown swing_direction #{value.inspect}."
      end

      hinge = C.value_of(raw, 'hinge_side')
      hinge_value = hinge.nil? ? 'start' : hinge.to_s
      unless C::HINGE_SIDES.include?(hinge_value)
        raise ArgumentError, "Opening #{id} has unknown hinge_side #{hinge_value.inspect}."
      end

      angle = optional_number(raw, 'swing_angle_deg', "opening #{id}") || 90.0
      unless angle > 0.0 && angle <= 180.0
        raise ArgumentError,
              "Opening #{id} swing_angle_deg must be greater than 0 and no more than 180 degrees."
      end
      leaf_width = optional_number(raw, 'leaf_width_mm', "opening #{id}")
      unless leaf_width.nil? || leaf_width > 0.0
        raise ArgumentError,
              "Opening #{id} leaf_width_mm must be greater than zero."
      end

      { 'swing_direction' => value,
        'hinge_side' => hinge_value,
        'swing_angle_deg' => angle,
        'leaf_width_mm' => leaf_width }
    end

    # =========================================================================
    # Band blocking (map 9.4.2)
    # =========================================================================

    # `mount_height_mm` may be nil when the run carries no wall band; only base
    # blocking is then computable.
    def classify(opening, dims, mount_height_mm)
      worktop_top = C.worktop_top(dims)

      return base_only_class(opening, worktop_top) if mount_height_mm.nil?

      band_bottom = Float(mount_height_mm)
      band_top = band_bottom + C.required_number(dims, 'wall_cabinet_height_mm')

      C.opening_obstacle_class_with_unknowns(
        opening['sill_height_mm'], opening['head_height_mm'],
        worktop_top, band_bottom, band_top
      )
    end

    def base_only_class(opening, worktop_top)
      sill = opening['sill_height_mm']
      return 'hard_blocker' if sill.nil?

      sill < worktop_top ? 'base_blocker' : nil
    end

    def blocks_wall_band?(obstacle_class)
      %w[hard_blocker upper_blocker].include?(obstacle_class.to_s)
    end

    def blocks_base_band?(obstacle_class)
      %w[hard_blocker base_blocker].include?(obstacle_class.to_s)
    end

    # =========================================================================
    # Reservations for phase 5
    # =========================================================================

    # Wall-band reservations for one run, in the shape section 10.6.2 expects.
    # An opening classed base_blocker reserves nothing here, which is exactly the
    # case revision 3 could not express.
    #
    # `side_clearance_mm` widens each reserved interval symmetrically.
    def reservations_for_run(openings, run, dims, side_clearance_mm = 0)
      mount = mount_height_of(run)
      begin
        clearance = Float(side_clearance_mm)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, 'opening side clearance must be numeric.'
      end
      unless clearance.finite? && clearance >= 0.0
        raise ArgumentError,
              'opening side clearance must be finite and non-negative.'
      end

      assigned_to_run(openings, run).each_with_object([]) do |opening, result|
        obstacle = classify(opening, dims, mount)
        next unless blocks_wall_band?(obstacle)

        start_mm = opening['start_mm'] - clearance
        end_mm = opening['end_mm'] + clearance
        start_mm = 0.0 if start_mm < 0
        limit = Float(run['clear_length_mm'])
        end_mm = limit if end_mm > limit

        result << { 'code' => 'OPENING', 'interval_mm' => [start_mm, end_mm],
                    'over_opening_id' => opening['id'],
                    'obstacle_class' => obstacle }
      end
    end

    def assigned_to_run(openings, run)
      run_id = run['id']
      openings.select { |opening| opening['run_id'] == run_id }
    end

    # Openings recorded but attached to no run. They take no part in band
    # arithmetic and must be reported rather than dropped, because silently
    # discarding one lets a plan claim it was considered when it was not.
    def unassigned(openings)
      openings.select { |opening| opening['run_id'].nil? || opening['run_id'].empty? }
    end

    def mount_height_of(run)
      wall = (run['levels'] || {})['wall'] || {}
      wall['mount_height_mm']
    end

    # An opening assigned to a run must lie inside that run's clear length.
    def assert_within_run!(opening, run)
      limit = Float(run['clear_length_mm'])
      return true if opening['start_mm'] >= -EPSILON && opening['end_mm'] <= limit + EPSILON

      raise ArgumentError,
            "Opening #{opening['id']} spans #{opening['start_mm']}..#{opening['end_mm']} mm " \
            "but run #{run['id']} is only #{limit} mm long."
    end

    # =========================================================================
    # Door swings (map 9.4.3)
    # =========================================================================

    # Only an into_room swing sweeps floor area. Sliding and folding leaves
    # reserve nothing and must not be treated as if they did.
    def swing_footprint(opening)
      direction = opening['swing_direction']
      return nil if direction.nil?
      return nil unless C.swing_sweeps_floor?(direction)

      width = opening['leaf_width_mm']
      width = opening['end_mm'] - opening['start_mm'] if width.nil?
      hinge_at = opening['hinge_side'] == 'end' ? opening['end_mm'] : opening['start_mm']

      { 'opening_id' => opening['id'],
        'hinge_at_mm' => hinge_at,
        'radius_mm' => Float(width),
        'sweep_deg' => opening['swing_angle_deg'] || 90.0,
        'obstacle_class' => 'hard_blocker' }
    end

    # Every door is a traffic portal whether or not it swings inward.
    def traffic_portal?(opening)
      %w[door archway pass_through].include?(opening['kind'].to_s)
    end

    # =========================================================================
    # Helpers
    # =========================================================================

    def span_of(raw, id)
      start_mm = C.value_of(raw, 'start_mm')
      end_mm = C.value_of(raw, 'end_mm')
      raise ArgumentError, "Opening #{id} needs start_mm and end_mm." if start_mm.nil? || end_mm.nil?

      begin
        first = Float(start_mm)
        second = Float(end_mm)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, "Opening #{id} has a non-numeric span."
      end
      unless first.finite? && second.finite?
        raise ArgumentError, "Opening #{id} span must contain finite numbers."
      end
      raise ArgumentError, "Opening #{id} must start at or after the run origin." if first < 0.0
      raise ArgumentError, "Opening #{id} must end after it starts." unless second > first

      [first, second]
    end

    def optional_number(raw, key, label)
      value = C.value_of(raw, key)
      return nil if value.nil?

      begin
        number = Float(value)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, "#{label} #{key} must be numeric."
      end
      raise ArgumentError, "#{label} #{key} must be finite." unless number.finite?

      number
    end

    # Opening flags cross JSON boundaries from both real controls and older
    # saved payloads. Accept explicit legacy spellings, but never turn an
    # unknown value into false: that would allow a typo to disable the
    # operable-window safety rule.
    def boolean_value(value, fallback, label)
      return fallback if value.nil?
      return value if value == true || value == false

      # A JSON number can arrive as Integer or Float depending on the producer;
      # both 0/0.0 and 1/1.0 are the same explicit legacy flag.
      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      candidate = value.to_s.strip.downcase
      return true if %w[true 1 yes].include?(candidate)
      return false if %w[false 0 no].include?(candidate)

      raise ArgumentError, "#{label} must be true or false."
    end

    def optional_string(raw, key)
      value = C.value_of(raw, key)
      return nil if value.nil?

      text = value.to_s
      text.empty? ? nil : text
    end

    def audit_source(raw, id)
      value = C.value_of(raw, 'source')
      return 'manual' if value.nil?

      text = value.to_s
      raise ArgumentError, "Opening #{id} has unknown source #{text.inspect}." unless C::AUDIT_SOURCES.include?(text)

      text
    end
  end
end

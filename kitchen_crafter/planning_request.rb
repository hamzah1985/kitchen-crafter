# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

require 'json'
# No sibling `require` here on purpose. A signed release ships these files as
# encrypted .rbe, which plain `require` cannot load - only `Sketchup.require`
# resolves them. Load order is owned by main.rb, exactly as every other module
# in this extension does it; tests require their dependencies explicitly.

module KitchenCrafter
  # The PlanningRequest artifact of AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md section
  # 10.2. Milestone 0, stage 5. No SketchUp API and no geometry.
  #
  # A PlanningRequest owns user and room inputs plus regeneration intent. It is
  # the *input* to candidate generation and is never the manufacturing source of
  # truth - that is the LayoutRecipe. Keeping them separate is what stops a
  # rebuild from quietly re-running the planner.
  #
  # The build gate lives here too. Section 9.3.5 requires every
  # `room_facing_normal` to be user-confirmed before a build, because an inferred
  # normal silently faces the cabinets the wrong way.
  module PlanningRequest
    module_function

    C = LayoutContract
    O = LayoutOpenings

    SCHEMA_ID = 'kcs.planning_request'.freeze
    REQUEST_VERSION = 1

    ACQUISITION_MODES = %w[manual_runs picked_run_edges selected_room_face hybrid].freeze

    # Modes that read geometry from the model must carry the tolerance record
    # that decided the interpretation, because re-interpreting the same picks
    # under different tolerances can legitimately produce a different graph.
    PICKED_MODES = %w[picked_run_edges selected_room_face hybrid].freeze

    # =========================================================================
    # Entry points
    # =========================================================================

    def parse(payload)
      raw = payload.is_a?(String) ? JSON.parse(payload) : payload
      normalize(raw)
    rescue JSON::ParserError => e
      raise ArgumentError, "Planning request is not valid JSON: #{e.message}"
    end

    def normalize(raw)
      raise ArgumentError, 'Planning request must be a JSON object.' unless raw.is_a?(Hash)

      dispatch!(raw)

      mode = acquisition_mode(raw)
      room = C.value_of(raw, 'room')
      unless room.nil? || room.is_a?(Hash)
        raise ArgumentError, 'Planning request room must be an object.'
      end
      room = {}
      raw_room = C.value_of(raw, 'room')
      room = raw_room if raw_room.is_a?(Hash)
      obstacles = C.value_of(room, 'obstacles')
      traffic_routes = C.value_of(room, 'traffic_routes')
      unless obstacles.nil? || obstacles.is_a?(Array)
        raise ArgumentError, 'Planning request room obstacles must be an array.'
      end
      unless traffic_routes.nil? || traffic_routes.is_a?(Array)
        raise ArgumentError, 'Planning request room traffic_routes must be an array.'
      end
      runs = normalize_runs(raw, mode)
      openings = O.normalize(C.value_of(room, 'openings'))
      verify_openings_fit_runs!(openings, runs)
      topology = C.value_of(raw, 'topology')
      unless topology.nil? || topology.is_a?(Hash)
        raise ArgumentError, 'Planning request topology must be an object.'
      end

      {
        'schema_id' => SCHEMA_ID,
        'request_version' => REQUEST_VERSION,
        'seed' => seed_of(raw),
        'acquisition_mode' => mode,
        'pick_tolerances' => pick_tolerances(raw, mode),
        'alignment_policy' => alignment_policy(raw),
        'runs' => runs,
        'room' => {
          'boundary' => C.deep_copy(C.value_of(room, 'boundary')),
          'openings' => openings,
          'obstacles' => C.deep_copy(obstacles || []),
          'traffic_routes' => C.deep_copy(traffic_routes || [])
        },
        'profiles' => profiles(raw),
        'layout_preferences' => layout_preferences(raw),
        'input_audit' => normalize_input_audit(raw),
        'topology' => C.deep_copy(topology || {})
      }
    end

    FRIDGE_SIDES = %w[left right].freeze
    FRIDGE_MODELS = C::FRIDGE_MODEL_IDS.freeze
    # `legacy` preserves recipes/clients created before the Configurator owned
    # a sink recommendation control: their recipe-wide Builder sink remains
    # authoritative. New Configurator and native-preview requests send `auto`,
    # while the two model ids are deliberate fixed choices.
    SINK_SELECTIONS = %w[legacy auto apron_ceramic quartz_double_760].freeze
    SINK_GAPS = %w[adjacent one_cabinet].freeze
    # `adjacent` is retained as an accepted legacy input, then canonicalized to
    # the hard one-cabinet rule below. This lets old saved configuration payloads
    # regenerate safely instead of becoming unreadable.
    OVEN_SINK_GAPS = %w[adjacent one_cabinet].freeze
    # Optional floor-to-ceiling storage is a planning preference. `auto` adds
    # one when the combined wall-run length exceeds 3.9 m, `include` requests
    # one at any supported length, and `omit` keeps the existing base/tall
    # refrigerator arrangement unchanged. The refrigerator itself is never
    # removed by this preference.
    TALL_CABINET_POLICIES = %w[auto include omit].freeze
    TALL_CABINET_TYPES = %w[regular oven oven_micro].freeze
    TALL_CABINET_AUTO_THRESHOLD_MM = 3900.0
    # Which L leg carries the sink. `auto` lets the planner move the sink to the
    # short leg when the long leg cannot honour the requested fridge/sink
    # separation, instead of silently collapsing that separation.
    SINK_LEGS = %w[auto long short].freeze
    COOKING_LEGS = %w[auto long short opposite_sink].freeze
    HOOD_TYPES = %w[integrated exterior].freeze
    DISHWASHER_POLICIES = %w[legacy auto include omit].freeze
    LAYOUT_PRIORITIES = %w[balanced prep storage].freeze
    CORNER_ACCESS_OPTIONS = %w[auto 300 400].freeze
    BASE_STORAGE_FRONTS = %w[drawers doors drawer_door].freeze

    # Work-center placement wishes. Most may be honoured or overridden, but
    # oven_sink_gap is canonicalized to the hard same-run separator rule before
    # planning. These values remain planning input, not manufacturing records.
    def layout_preferences(raw)
      given = C.value_of(raw, 'layout_preferences')
      unless given.nil? || given.is_a?(Hash)
        raise ArgumentError, 'Planning request layout_preferences must be an object.'
      end
      given = {} if given.nil?

      raw_side = C.value_of(given, 'fridge_side')
      side = (raw_side.nil? ? C::DEFAULT_FRIDGE_SIDE : raw_side).to_s
      raise ArgumentError, "Unknown fridge_side #{side.inspect}." unless FRIDGE_SIDES.include?(side)

      raw_fridge_model = C.value_of(given, 'fridge_model')
      fridge_model = (raw_fridge_model.nil? ? C::DEFAULT_FRIDGE_MODEL :
                      raw_fridge_model).to_s
      unless FRIDGE_MODELS.include?(fridge_model)
        raise ArgumentError, "Unknown fridge_model #{fridge_model.inspect}."
      end

      raw_sink_selection = C.value_of(given, 'sink_selection')
      sink_selection = (raw_sink_selection.nil? ? 'legacy' : raw_sink_selection).to_s
      unless SINK_SELECTIONS.include?(sink_selection)
        raise ArgumentError,
              "Unknown sink_selection #{sink_selection.inspect}."
      end

      raw_gap = C.value_of(given, 'sink_gap')
      # A new request starts with a real cabinet between the refrigerator and
      # sink.  Keep the historical adjacent spelling valid for explicitly
      # restored legacy payloads, but never let an omitted setting recreate
      # that compact arrangement.
      gap = (raw_gap.nil? ? 'one_cabinet' : raw_gap).to_s
      raise ArgumentError, "Unknown sink_gap #{gap.inspect}." unless SINK_GAPS.include?(gap)

      raw_oven_gap = C.value_of(given, 'oven_sink_gap')
      oven_gap = (raw_oven_gap.nil? ? 'one_cabinet' : raw_oven_gap).to_s
      raise ArgumentError, "Unknown oven_sink_gap #{oven_gap.inspect}." unless OVEN_SINK_GAPS.include?(oven_gap)
      oven_gap = 'one_cabinet'

      raw_tall_policy = C.value_of(given, 'tall_cabinet_policy')
      # A short-lived boolean spelling was used by an internal preview build;
      # accept it at the request boundary so those saved files remain usable.
      if raw_tall_policy.nil? && given.key?('tall_cabinets')
        raw_tall_policy = C.value_of(given, 'tall_cabinets')
        raw_tall_policy = if raw_tall_policy == true || raw_tall_policy.to_s == 'true'
                            'include'
                          elsif raw_tall_policy == false || raw_tall_policy.to_s == 'false'
                            'omit'
                          else
                            raw_tall_policy
                          end
      end
      tall_policy = (raw_tall_policy.nil? ? 'omit' : raw_tall_policy).to_s
      unless TALL_CABINET_POLICIES.include?(tall_policy)
        raise ArgumentError,
              "Unknown tall_cabinet_policy #{tall_policy.inspect}."
      end

      raw_tall_type = C.value_of(given, 'tall_cabinet_type')
      tall_type = (raw_tall_type.nil? ? 'oven_micro' : raw_tall_type).to_s
      unless TALL_CABINET_TYPES.include?(tall_type)
        raise ArgumentError,
              "Unknown tall_cabinet_type #{tall_type.inspect}."
      end

      raw_sink_leg = C.value_of(given, 'sink_leg')
      sink_leg = (raw_sink_leg.nil? ? 'auto' : raw_sink_leg).to_s
      raise ArgumentError, "Unknown sink_leg #{sink_leg.inspect}." unless SINK_LEGS.include?(sink_leg)

      raw_cooking_leg = C.value_of(given, 'cooking_leg')
      cooking_leg = (raw_cooking_leg.nil? ? 'auto' : raw_cooking_leg).to_s
      unless COOKING_LEGS.include?(cooking_leg)
        raise ArgumentError, "Unknown cooking_leg #{cooking_leg.inspect}."
      end

      raw_hood_type = C.value_of(given, 'hood_type')
      hood_type = (raw_hood_type.nil? ? 'integrated' : raw_hood_type).to_s
      unless HOOD_TYPES.include?(hood_type)
        raise ArgumentError, "Unknown hood_type #{hood_type.inspect}."
      end

      dishwasher_policy = C.value_of(given, 'dishwasher_policy')
      dishwasher_policy = sink_selection == 'legacy' ? 'legacy' : 'auto' if
        dishwasher_policy.nil? || dishwasher_policy.to_s.empty?
      dishwasher_policy = dishwasher_policy.to_s
      unless DISHWASHER_POLICIES.include?(dishwasher_policy)
        raise ArgumentError,
              "Unknown dishwasher_policy #{dishwasher_policy.inspect}."
      end

      raw_layout_priority = C.value_of(given, 'layout_priority')
      layout_priority = (raw_layout_priority.nil? ? 'balanced' : raw_layout_priority).to_s
      unless LAYOUT_PRIORITIES.include?(layout_priority)
        raise ArgumentError, "Unknown layout_priority #{layout_priority.inspect}."
      end

      raw_corner_access = C.value_of(given, 'corner_access')
      corner_access = (raw_corner_access.nil? ? 'auto' : raw_corner_access).to_s
      unless CORNER_ACCESS_OPTIONS.include?(corner_access)
        raise ArgumentError, "Unknown corner_access #{corner_access.inspect}."
      end

      raw_base_storage_front = C.value_of(given, 'base_storage_front')
      base_storage_front = (raw_base_storage_front.nil? ? 'drawers' :
                            raw_base_storage_front).to_s
      unless BASE_STORAGE_FRONTS.include?(base_storage_front)
        raise ArgumentError,
              "Unknown base_storage_front #{base_storage_front.inspect}."
      end

      feng_shui = boolean_value(C.value_of(given, 'feng_shui'), false, 'feng_shui')

      { 'fridge_side' => side, 'fridge_model' => fridge_model,
        'sink_selection' => sink_selection, 'sink_gap' => gap,
        'oven_sink_gap' => oven_gap, 'sink_leg' => sink_leg,
        'cooking_leg' => cooking_leg, 'hood_type' => hood_type,
        'tall_cabinet_policy' => tall_policy,
        'tall_cabinet_type' => tall_type,
        'dishwasher_policy' => dishwasher_policy,
        'layout_priority' => layout_priority,
        'corner_access' => corner_access,
        'base_storage_front' => base_storage_front,
        'feng_shui' => feng_shui }
    end

    def dispatch!(raw)
      schema = C.value_of(raw, 'schema_id')
      unless schema.nil? || schema.to_s == SCHEMA_ID
        raise ArgumentError,
              "Unknown planning request family #{schema.inspect}; expected #{SCHEMA_ID}."
      end

      version = C.value_of(raw, 'request_version')
      unless version.nil? || version.to_s == REQUEST_VERSION.to_s
        raise ArgumentError,
              "Unsupported planning request version #{version.inspect}; " \
              "this build supports version #{REQUEST_VERSION}."
      end

      true
    end

    # =========================================================================
    # The build gate (map 9.3.5)
    # =========================================================================

    # True when every acquired run geometry has been confirmed by the user.
    def buildable?(request)
      unconfirmed_runs(request).empty?
    end

    def unconfirmed_runs(request)
      (C.value_of(request, 'runs') || []).reject do |run|
        run['room_facing_normal_status'] == 'user_confirmed'
      end
    end

    # A build must not proceed on an inferred normal. Preview may.
    def assert_buildable!(request)
      pending = unconfirmed_runs(request)
      return true if pending.empty?

      ids = pending.map { |run| run['id'] }.join(', ')
      raise ArgumentError,
            "Runs #{ids} still carry an inferred room-facing normal. Confirm which " \
            'side of each line the room is on before building; an unconfirmed ' \
            'normal would face the cabinets the wrong way.'
    end

    # =========================================================================
    # Pieces
    # =========================================================================

    def acquisition_mode(raw)
      value = C.value_of(raw, 'acquisition_mode')
      mode = value.nil? ? 'manual_runs' : value.to_s
      raise ArgumentError, "Unknown acquisition_mode #{mode.inspect}." unless ACQUISITION_MODES.include?(mode)

      mode
    end

    def pick_tolerances(raw, mode)
      given = C.value_of(raw, 'pick_tolerances')

      if PICKED_MODES.include?(mode)
        if given.nil?
          raise ArgumentError,
                "acquisition_mode #{mode} reads geometry from the model and must carry " \
                'the pick tolerance record that decided the interpretation.'
        end
        return C.normalize_pick_tolerances(given)
      end

      given.nil? ? nil : C.normalize_pick_tolerances(given)
    end

    def alignment_policy(raw)
      value = C.value_of(raw, 'alignment_policy')
      policy = value.nil? ? 'mirror_base_seams' : value.to_s
      raise ArgumentError, "Unknown alignment_policy #{policy.inspect}." unless C.alignment_policy?(policy)

      policy
    end

    def seed_of(raw)
      value = C.value_of(raw, 'seed')
      return nil if value.nil?

      begin
        number = Float(value)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, 'seed must be numeric.'
      end
      raise ArgumentError, 'seed must be finite.' unless number.finite?
      rounded = number.round
      raise ArgumentError, 'seed must be a whole number.' if (number - rounded).abs > 0.0001

      rounded
    end

    def normalize_runs(raw, mode = acquisition_mode(raw))
      list = C.value_of(raw, 'runs')
      raise ArgumentError, 'Planning request needs at least one run.' unless list.is_a?(Array) && !list.empty?

      seen = {}
      list.each_with_index.map do |item, index|
        run = normalize_run(item, index, mode)
        raise ArgumentError, "Duplicate run id #{run['id'].inspect}." if seen.key?(run['id'])

        seen[run['id']] = true
        run
      end
    end

    def normalize_run(raw, index, mode = nil)
      raise ArgumentError, "runs[#{index}] must be an object." unless raw.is_a?(Hash)

      id = C.value_of(raw, 'id').to_s
      raise ArgumentError, "runs[#{index}] is missing an id." if id.empty?

      kind = C.value_of(raw, 'kind')
      kind_value = kind.nil? ? 'wall' : kind.to_s
      raise ArgumentError, "Run #{id} has unknown kind #{kind_value.inspect}." unless C.run_kind?(kind_value)

      length = C.value_of(raw, 'clear_length_mm')
      raise ArgumentError, "Run #{id} is missing clear_length_mm." if length.nil?

      begin
        clear_length = Float(length)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, "Run #{id} has a non-numeric clear_length_mm."
      end
      unless clear_length.finite? && clear_length > 0
        raise ArgumentError,
              "Run #{id} clear_length_mm must be finite and positive."
      end

      direction = normalize_unit_pair(
        C.value_of(raw, 'direction'), [1.0, 0.0], id, 'direction'
      )
      explicit_geometry_flag = C.value_of(raw, '_geometry_explicit')
      geometry_explicit = if explicit_geometry_flag.nil?
                            C.value_of(raw, 'origin_mm').is_a?(Array) &&
                              C.value_of(raw, 'direction').is_a?(Array)
                          else
                            explicit_geometry_flag == true
                          end
      origin = normalize_finite_pair(
        C.value_of(raw, 'origin_mm'), [0.0, 0.0], id, 'origin_mm'
      )
      normal = if kind_value == 'island'
                 nil
               else
                 normalize_unit_pair(
                   C.value_of(raw, 'room_facing_normal'),
                   C.normal_for_direction(direction), id,
                   'room_facing_normal'
                 )
               end

      {
        'id' => id,
        'kind' => kind_value,
        'clear_length_mm' => clear_length,
        'origin_mm' => origin,
        'direction' => direction,
        'room_facing_normal' => normal,
        'room_facing_normal_status' => normal_status(raw, id, kind_value),
        'source' => run_source(raw, id, mode),
        '_geometry_explicit' => geometry_explicit
      }.tap do |run|
        source_run_id = C.value_of(raw, 'source_run_id')
        source_run_id = C.value_of(raw, 'input_run_id') if source_run_id.nil?
        run['source_run_id'] = source_run_id.to_s unless source_run_id.nil?
        if kind_value == 'peninsula'
          raw_back_treatment = C.value_of(raw, 'back_treatment')
          back_treatment = if raw_back_treatment.nil? || raw_back_treatment.to_s.empty?
                             'panel'
                           else
                             raw_back_treatment.to_s
                           end
          unless C::PENINSULA_BACK_TREATMENTS.include?(back_treatment)
            raise ArgumentError,
                  "Run #{id} has unknown peninsula back_treatment #{back_treatment.inspect}."
          end
          raw_exposed_end = C.value_of(raw, 'exposed_end')
          exposed_end = if raw_exposed_end.nil? || raw_exposed_end.to_s.empty?
                          'finished_panel'
                        else
                          raw_exposed_end.to_s
                        end
          unless C::PENINSULA_EXPOSED_ENDS.include?(exposed_end)
            raise ArgumentError,
                  "Run #{id} has unknown peninsula exposed_end #{exposed_end.inspect}."
          end
          run['back_treatment'] = back_treatment
          run['exposed_end'] = exposed_end
          overhang = C.value_of(raw, 'seating_overhang_mm')
          unless overhang.nil?
            begin
              overhang = Float(overhang)
            rescue TypeError, ArgumentError, RangeError
              raise ArgumentError,
                    "Run #{id} seating_overhang_mm must be numeric."
            end
          end
          overhang = 0.0 if overhang.nil?
          unless overhang.finite? && overhang >= 0
            raise ArgumentError,
                  "Run #{id} seating_overhang_mm must be finite and non-negative."
          end

          run['seating_overhang_mm'] = overhang
        end
      end
    end

    def normalize_finite_pair(value, fallback, id, label)
      pair = value.nil? ? fallback : value
      unless pair.is_a?(Array) && pair.length == 2
        raise ArgumentError, "Run #{id} #{label} must contain two numbers."
      end

      numbers = begin
        pair.map { |item| Float(item) }
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, "Run #{id} #{label} must contain two finite numbers."
      end
      unless numbers.all?(&:finite?)
        raise ArgumentError, "Run #{id} #{label} must be finite."
      end
      numbers
    end

    def normalize_unit_pair(value, fallback, id, label)
      pair = normalize_finite_pair(value, fallback, id, label)
      length = Math.sqrt((pair[0] * pair[0]) + (pair[1] * pair[1]))
      unless length.finite? && (length - 1.0).abs <= 0.001
        raise ArgumentError, "Run #{id} #{label} must be a unit vector."
      end
      pair
    end

    # An island faces several ways, so it carries no normal and needs no
    # confirmation (map 10.9.3).
    def normal_status(raw, id, kind)
      return 'user_confirmed' if kind == 'island'

      value = C.value_of(raw, 'room_facing_normal_status')
      status = value.nil? ? 'inferred' : value.to_s
      unless C::AUDIT_STATUSES.include?(status)
        raise ArgumentError, "Run #{id} has unknown room_facing_normal_status #{status.inspect}."
      end

      status
    end

    def run_source(raw, id, mode = nil)
      value = C.value_of(raw, 'source')
      source = value.nil? ? default_run_source(raw, mode) : value.to_s
      raise ArgumentError, "Run #{id} has unknown source #{source.inspect}." unless C::AUDIT_SOURCES.include?(source)

      source
    end

    def default_run_source(raw, mode)
      origin = C.value_of(raw, 'origin_mm')
      direction = C.value_of(raw, 'direction')
      if origin.is_a?(Array) && direction.is_a?(Array)
        return mode.to_s == 'selected_room_face' ? 'selected_face' : 'picked_edge'
      end

      case mode.to_s
      when 'picked_run_edges'
        'picked_edge'
      when 'selected_room_face'
        'selected_face'
      when 'hybrid'
        'manual'
      else
        'manual'
      end
    end

    def profiles(raw)
      given = C.value_of(raw, 'profiles')
      unless given.nil? || given.is_a?(Hash)
        raise ArgumentError, 'Planning request profiles must be an object.'
      end
      result = given.nil? ? {} : C.deep_copy(given)
      result['planning'] = 'nkba_public' if result['planning'].nil?
      result['preference'] = C.default_preference_ruleset if result['preference'].nil?
      result
    end

    # Boolean controls cross JSON/UI boundaries as both real booleans and the
    # legacy string/number spellings. Accept those explicit forms, but refuse
    # arbitrary text: treating a typo such as "tru" as false silently disables
    # the user's planning preference.
    def boolean_value(value, fallback, label)
      return fallback if value.nil?
      return value if value == true || value == false

      # JSON serializers may emit a legacy flag as either 1 or 1.0. Preserve
      # that explicit numeric representation rather than treating the float's
      # "1.0" string form as an unknown boolean.
      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      candidate = value.to_s.strip.downcase
      return true if %w[true 1 yes].include?(candidate)
      return false if %w[false 0 no].include?(candidate)

      raise ArgumentError, "Planning request #{label} must be true or false."
    end

    def normalize_input_audit(raw)
      audit = C.value_of(raw, 'input_audit')
      return [] if audit.nil?

      raise ArgumentError, 'input_audit must be an array.' unless audit.is_a?(Array)

      audit.each_with_index.map do |entry, index|
        raise ArgumentError, "input_audit[#{index}] must be an object." unless entry.is_a?(Hash)

        source = C.value_of(entry, 'source').to_s
        unless C::AUDIT_SOURCES.include?(source)
          raise ArgumentError, "input_audit[#{index}] has unknown source #{source.inspect}."
        end

        C.deep_copy(entry)
      end
    end

    def verify_openings_fit_runs!(openings, runs)
      index = {}
      runs.each { |run| index[run['id']] = run }

      openings.each do |opening|
        run_id = opening['run_id']
        next if run_id.nil?

        run = index[run_id]
        if run.nil?
          raise ArgumentError,
                "Opening #{opening['id']} references unknown run #{run_id.inspect}."
        end

        O.assert_within_run!(opening, run)
      end
    end
  end
end

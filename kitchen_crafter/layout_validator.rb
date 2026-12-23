# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

# No sibling `require` here on purpose. A signed release ships these files as
# encrypted .rbe, which plain `require` cannot load - only `Sketchup.require`
# resolves them. Load order is owned by main.rb, exactly as every other module
# in this extension does it; tests require their dependencies explicitly.

module KitchenCrafter
  # Produces a ValidationReport from one normalized recipe plus named ruleset
  # versions, per AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md sections 8.5, 10.2, and
  # 13. Milestone 0, stage 4. No SketchUp API and no geometry.
  #
  # Division of labour with the parser: LayoutRecipe raises on everything that is
  # structurally impossible, so a recipe reaching this module is already a
  # recipe. What is left here is judgement against a *profile* - the same
  # geometry passes under one planning ruleset and fails under another - plus
  # every advisory and information finding.
  #
  # Two rules from the map shape the whole design:
  #
  #   * A rule whose inputs are unknown reports `not_evaluated` and names the
  #     missing input. It never reports as passed. Most of the room-dependent
  #     rules land there until the room graph exists.
  #   * The report is derived, never authoritative. It is recomputed on every
  #     parse, migration, and edit, and must never be stamped into the recipe;
  #     section 10.2 warns explicitly that cached warnings go stale.
  module LayoutValidator
    module_function

    C = LayoutContract

    REPORT_SCHEMA_ID = 'kcs.validation_report'.freeze
    REPORT_VERSION = 1

    # Values stated in map sections 6.2 and Research Appendix B. Nothing here is
    # invented; a profile that needs a figure the map does not state omits it,
    # and the rules depending on it report `not_evaluated`.
    PLANNING_PROFILES = {
      'nkba_public' => {
        'id' => 'nkba_public',
        'version' => 'kcs-1',
        'work_aisle_one_cook_mm' => 1067,
        'work_aisle_multi_cook_mm' => 1219,
        'walkway_mm' => 914,
        'accessible_u_clearance_mm' => 1524,
        'prep_interval_min_width_mm' => 914
      }.freeze,
      'european_metric' => {
        'id' => 'european_metric',
        'version' => 'kcs-1',
        'work_aisle_one_cook_mm' => 1200,
        'work_aisle_multi_cook_mm' => 1200,
        'walkway_mm' => 1200
      }.freeze
    }.freeze

    DEFAULT_PROFILE_ID = 'nkba_public'.freeze

    # Run relationships resolve to exact 0, 90, or 180 degree values, but the
    # configured preference arrives from JSON, so the comparison is toleranced.
    ANGLE_EPSILON_DEG = 0.001

    # Preference rules that restate a planning-ruleset rule. Map 8.5 requires the
    # finding to be reported once, attributed to the planning ruleset, with the
    # preference recorded as also satisfied. Duplicate reporting of one
    # geometric fact is a defect.
    PREFERENCE_OVERLAPS = {
      'avoid_hot_under_operable_window' => 'HOB_UNDER_OPERABLE_WINDOW'
    }.freeze

    # =========================================================================
    # Entry point
    # =========================================================================

    # `options` accepts:
    #   'planning_profile'  - a key of PLANNING_PROFILES, or a profile hash
    #   'preference_ruleset'- a section 8.3 ruleset; disabled by default
    #   'cooks'             - 'one' or 'multiple'; selects the work aisle target
    def validate(recipe, options = nil)
      unless recipe.is_a?(Hash)
        raise ArgumentError, 'Auto layout recipe must be a JSON object.'
      end
      unless options.nil? || options.is_a?(Hash)
        raise ArgumentError, 'Validation options must be a JSON object.'
      end

      opts = options.nil? ? {} : options
      profile = resolve_profile(C.value_of(opts, 'planning_profile'))
      preference = resolve_preference(C.value_of(opts, 'preference_ruleset'))
      cooks = C.value_of(opts, 'cooks').to_s == 'multiple' ? 'multiple' : 'one'

      context = build_context(recipe, profile, cooks)
      findings = []

      findings.concat(alignment_findings(recipe))
      findings.concat(run_findings(recipe, context))
      findings.concat(opening_conflicts(recipe, context))
      findings.concat(sink_cooking_separator_findings(recipe))
      findings.concat(topology_findings(recipe, context))
      findings.concat(model_findings(recipe))
      findings.concat(assumption_findings(recipe))
      findings.concat(surface_findings(recipe))

      preference_outcomes = evaluate_preferences(recipe, context, preference, findings)
      findings.concat(preference_findings(preference_outcomes, preference))

      report(recipe, profile, preference, findings, preference_outcomes)
    end

    # =========================================================================
    # Report assembly
    # =========================================================================

    def report(recipe, profile, preference, findings, preference_outcomes)
      counts = {}
      C::SEVERITIES.each { |severity| counts[severity] = 0 }
      findings.each { |finding| counts[finding['severity']] += 1 }

      {
        'schema_id' => REPORT_SCHEMA_ID,
        'report_version' => REPORT_VERSION,
        'recipe_name' => C.value_of(recipe, 'name').to_s,
        'rulesets' => {
          'planning' => { 'id' => profile['id'], 'version' => profile['version'] },
          'preference' => { 'id' => preference['id'], 'version' => preference['version'],
                            'enabled' => preference['enabled'] == true }
        },
        'findings' => findings,
        'preferences' => preference_outcomes,
        'counts' => counts,
        'valid' => counts['error'].zero?
      }
    end

    def finding(severity, code, message, extra = nil)
      entry = { 'severity' => severity, 'code' => code, 'message' => message }
      entry.merge!(extra) unless extra.nil?
      entry
    end

    def resolve_profile(requested)
      if requested.is_a?(Hash)
        profile = C.deep_copy(requested)
        id = C.value_of(profile, 'id').to_s.strip
        version = C.value_of(profile, 'version').to_s.strip
        ceiling = C.value_of(profile, 'enforcement_ceiling').to_s
        raise ArgumentError, 'planning_profile id must be non-empty.' if id.empty?
        raise ArgumentError, 'planning_profile version must be non-empty.' if version.empty?
        unless C::SEVERITIES.include?(ceiling)
          raise ArgumentError,
                "planning_profile enforcement_ceiling must be one of #{C::SEVERITIES.join(', ')}."
        end
        profile['id'] = id
        profile['version'] = version
        profile['enforcement_ceiling'] = ceiling
        return profile
      end

      key = requested.nil? ? DEFAULT_PROFILE_ID : requested.to_s
      profile = PLANNING_PROFILES[key]
      raise ArgumentError, "Unknown planning profile #{key.inspect}." if profile.nil?

      C.deep_copy(profile)
    end

    def resolve_preference(requested)
      return C.default_preference_ruleset if requested.nil?
      raise ArgumentError, 'preference_ruleset must be an object.' unless requested.is_a?(Hash)

      preference = C.deep_copy(requested)
      id = C.value_of(preference, 'id').to_s.strip
      version = C.value_of(preference, 'version').to_s.strip
      ceiling = C.value_of(preference, 'enforcement_ceiling').to_s
      raise ArgumentError, 'preference_ruleset id must be non-empty.' if id.empty?
      raise ArgumentError, 'preference_ruleset version must be non-empty.' if version.empty?
      unless C::SEVERITIES.include?(ceiling)
        raise ArgumentError,
              "preference_ruleset enforcement_ceiling must be one of #{C::SEVERITIES.join(', ')}."
      end
      preference['id'] = id
      preference['version'] = version
      preference['enforcement_ceiling'] = ceiling
      preference
    end

    # =========================================================================
    # Geometry context
    # =========================================================================

    # Precomputes module positions, takeoffs, and the run graph so every rule
    # below reads facts rather than recomputing them.
    def build_context(recipe, profile, cooks)
      runs = {}
      (C.value_of(recipe, 'runs') || []).each { |run| runs[run['id']] = run }

      modules = {}
      (C.value_of(recipe, 'modules') || []).each { |entry| modules[entry['id']] = entry }

      joins = C.value_of(recipe, 'joins') || []
      takeoffs = index_takeoffs(joins, runs)

      {
        'runs' => runs,
        'modules' => modules,
        'joins' => joins,
        'takeoffs' => takeoffs,
        'positions' => index_positions(runs, modules, takeoffs),
        'joins_by_run' => index_joins_by_run(joins),
        'profile' => profile,
        'cooks' => cooks
      }
    end

    def index_takeoffs(joins, runs)
      result = {}
      runs.each_key do |run_id|
        result[run_id] = {}
        C::RUN_LEVELS.each { |level| result[run_id][level] = { 'start' => 0.0, 'end' => 0.0 } }
      end

      joins.each do |join|
        (join['levels'] || {}).each_pair do |level, body|
          (body['takeoff_mm'] || {}).each_pair do |run_id, value|
            next unless result.key?(run_id)

            which = (join['run_ends'] || {})[run_id]
            next unless %w[start end].include?(which)

            result[run_id][level][which] = Float(value)
          end
        end
      end
      result
    end

    # module_id => { 'run_id', 'level', 'start', 'end' }
    def index_positions(runs, modules, takeoffs)
      result = {}
      runs.each_value do |run|
        (run['levels'] || {}).each_pair do |level, body|
          cursor = takeoffs[run['id']][level]['start']
          spans = level == 'wall' ? Array(body['spans_mm']).dup : []
          span = spans.shift
          cursor = span.first if span
          (body['module_ids_start_to_end'] || []).each do |module_id|
            entry = modules[module_id]
            next if entry.nil?

            if span && cursor >= span.last - 0.001 && !spans.empty?
              span = spans.shift
              cursor = span.first
            end
            width = Float(entry['width_mm'])
            result[module_id] = { 'run_id' => run['id'], 'level' => level,
                                  'start' => cursor, 'end' => cursor + width }
            cursor += width
          end
        end
      end
      result
    end

    def opening_conflicts(recipe, context)
      findings = []
      Array((recipe['room_input'] || {})['openings']).each do |opening|
        next unless opening.is_a?(Hash) && opening['status'] == 'user_confirmed' && !opening['run_id'].to_s.empty?
        run = context['runs'].values.find { |candidate| candidate['source_run_id'] == opening['run_id'] } ||
              context['runs'][opening['run_id']]
        next unless run
        context['positions'].each do |id, pos|
          next unless pos['run_id'] == run['id']
          next unless pos['start'] < opening['end_mm'].to_f && pos['end'] > opening['start_mm'].to_f
          entry = context['modules'][id]
          next if entry['kind'] == 'filler' && entry['front'] == 'open'
          bottom = pos['level'] == 'wall' ? run['levels']['wall']['mount_height_mm'].to_f : 0.0
          dims = recipe['build_settings']['resolved_dimensions']
          if pos['level'] == 'wall' && entry['front'] == 'wall_mounted_hood_598'
            bottom = [bottom, C.worktop_top(dims) + 650.0].max
          end
          top = bottom + entry['height_mm'].to_f
          overhead = entry['overhead_storage']
          top += overhead['height_mm'].to_f if overhead.is_a?(Hash)
          next if opening['head_height_mm'] && bottom >= opening['head_height_mm'].to_f
          next if opening['sill_height_mm'] && top <= opening['sill_height_mm'].to_f
          findings << finding('error', 'MODULE_INTERSECTS_OPENING',
                              "Cabinet #{id} crosses opening #{opening['id']} on run #{run['id']}.",
                              'module_id' => id, 'opening_id' => opening['id'])
        end
      end
      findings
    end

    def index_joins_by_run(joins)
      result = {}
      joins.each do |join|
        (join['run_ids'] || []).each do |run_id|
          result[run_id] ||= []
          result[run_id] << join
        end
      end
      result
    end

    # =========================================================================
    # Alignment findings (map 10.6.3, 13)
    # =========================================================================

    def alignment_findings(recipe)
      findings = []

      (C.value_of(recipe, 'runs') || []).each do |run|
        wall = (run['levels'] || {})['wall']

        if wall.nil?
          base = (run['levels'] || {})['base']
          next if base.nil? || (base['module_ids_start_to_end'] || []).empty?

          findings << finding('advisory', 'NO_WALL_BAND',
                              "Run #{run['id']} carries base cabinets and no wall band.",
                              'run_id' => run['id'])
          next
        end

        alignment = wall['alignment'] || {}

        if alignment['policy'] == 'mirror_base_seams' && alignment['achieved'] == 'none'
          findings << finding('strong_warning', 'MIRROR_ALIGNMENT_NONE',
                              "Run #{run['id']} asked for mirrored seams but achieved none.",
                              'run_id' => run['id'])
        end

        if alignment['achieved'] == 'full'
          findings << finding('information', 'ALIGNMENT_FULL',
                              "Run #{run['id']} wall seams all land on base seams.",
                              'run_id' => run['id'])
        end

        (alignment['exceptions'] || []).each do |exception|
          findings << finding('advisory', 'ALIGNMENT_EXCEPTION',
                              "Run #{run['id']} alignment exception #{exception['code']}.",
                              'run_id' => run['id'], 'exception_code' => exception['code'],
                              'resolution' => exception['resolution'])
        end
      end

      findings
    end

    # =========================================================================
    # Per-run findings (map 5.9.2)
    # =========================================================================

    def run_findings(recipe, context)
      findings = []

      (C.value_of(recipe, 'runs') || []).each do |run|
        (run['levels'] || {}).each_key do |level|
          ends = context['takeoffs'][run['id']][level]
          smallest = C.smallest_width_for(level)
          next if smallest.nil?

          severity, code, usable = C.double_takeoff_verdict(
            run['clear_length_mm'], ends['start'], ends['end'], smallest
          )
          next if severity.nil?

          # A collision is structural and the parser already refused it; if one
          # reaches here the recipe was assembled by hand.
          findings << finding(severity, code,
                              "Run #{run['id']} #{level} level leaves #{usable.round} mm " \
                              'between its takeoffs.',
                              'run_id' => run['id'], 'level' => level,
                              'usable_mm' => usable)
        end
      end

      findings
    end

    def sink_cooking_separator_findings(recipe)
      runs = C.value_of(recipe, 'runs') || []
      modules = C.value_of(recipe, 'modules') || []
      C.same_run_sink_cooking_separator_violations(runs, modules, true).map do |violation|
        # A pair the user explicitly switched together stays a strong warning.
        finding(
          violation['waived'] ? 'strong_warning' : 'error',
          'SINK_COOKING_SEPARATOR_REQUIRED',
          "Run #{violation['run_id']} places sink module " \
          "#{violation['sink_module_id']} and cooking module " \
          "#{violation['cooking_module_id']} without an intervening base " \
          'storage cabinet.',
          violation
        )
      end
    end

    # =========================================================================
    # Topology findings (map 5.9.3, 5.10.4, 10.4)
    # =========================================================================

    def topology_findings(recipe, context)
      findings = []
      label = derive_topology(recipe, context)

      declared = C.value_of(recipe, 'display_label').to_s
      declared = 'linear' if declared == 'straight'
      if !declared.empty? && !label.nil? && declared != label
        findings << finding('advisory', 'DISPLAY_LABEL_MISMATCH',
                            "Recipe is labelled #{declared.inspect} but its run graph " \
                            "derives #{label.inspect}.",
                            'declared' => declared, 'derived' => label)
      end

      unless label.nil?
        findings << finding('information', 'TOPOLOGY_LABEL_DERIVED',
                            "Run graph derives the #{label} topology.",
                            'derived' => label)
      end

      findings.concat(u_clearance_findings(recipe, context)) if %w[u g].include?(label)
      if label == 'galley'
        first, second = context['runs'].values.select { |run| run['kind'] == 'wall' }
        normal = first['room_facing_normal']
        delta = second['origin_mm'].zip(first['origin_mm']).map { |a,b| a - b }
        clearance = delta.zip(normal).inject(0.0) { |sum, pair| sum + pair[0] * pair[1] }
        opposed = normal.zip(second['room_facing_normal']).inject(0.0) { |sum, pair| sum + pair[0] * pair[1] } < -0.99
        target = aisle_target(context)
        if opposed && target && clearance < target
          findings << finding('strong_warning', 'GALLEY_CLEARANCE_BELOW_AISLE',
                              "Galley frontages leave #{clearance.round} mm against a #{target.round} mm aisle target.",
                              'clearance_mm' => clearance, 'target_mm' => target)
        end
      end
      findings.concat(g_entry_findings(recipe, context)) if label == 'g'
      findings
    end

    # Map 10.4's canonical run graph table.
    def derive_topology(recipe, _context)
      runs = C.value_of(recipe, 'runs') || []
      wall_runs = runs.select { |run| run['kind'] == 'wall' }
      peninsulas = runs.select { |run| run['kind'] == 'peninsula' }
      joins = C.value_of(recipe, 'joins') || []
      corner_joins = joins.select { |join| join['type'] == 'inside_corner' }
      peninsula_joins = joins.select do |join|
        join['type'].to_s.start_with?('peninsula_') &&
          join['run_ids'].count { |run_id| runs.detect { |run| run['id'] == run_id && run['kind'] == 'peninsula' } } == 1
      end

      return 'linear' if wall_runs.length == 1 && joins.empty?
      return 'galley' if wall_runs.length == 2 && joins.empty?
      return 'l' if wall_runs.length == 2 && corner_joins.length == 1
      if wall_runs.length == 3 && corner_joins.length == 2
        return 'g' if peninsulas.length == 1 && peninsula_joins.length == 1
        return 'u' if peninsulas.empty?
      end
      return 'island' if wall_runs.empty? && runs.any? { |run| run['kind'] == 'island' }

      nil
    end

    # Map 5.9.3: measured between opposing counter frontages, not walls.
    def u_clearance_findings(recipe, context)
      back, arms = u_back_and_arms(recipe, context)
      return [] if back.nil? || arms.length != 2

      depths = arms.map { |run| Float(((run['levels'] || {})['base'] || {})['cabinet_depth_mm']) }
      clearance = C.inner_clearance(back['clear_length_mm'], depths[0], depths[1])
      target = aisle_target(context)
      return [] if target.nil?

      return [] if clearance >= target

      [finding('strong_warning', 'U_INNER_CLEARANCE_BELOW_AISLE',
               "The U leaves #{clearance.round} mm between counter frontages, below the " \
               "#{target.round} mm work aisle for #{context['cooks']} cook(s).",
               'clearance_mm' => clearance, 'target_mm' => target)]
    end

    # The back run is the one carrying a corner at both ends.
    def u_back_and_arms(recipe, context)
      wall_runs = (C.value_of(recipe, 'runs') || []).select { |run| run['kind'] == 'wall' }
      back = wall_runs.detect do |run|
        # A G layout adds another join to one arm. Identify the back by its two
        # inside corners, not total graph degree, so run ordering cannot make
        # the peninsula-connected arm look like the back.
        (context['joins_by_run'][run['id']] || []).count do |join|
          join['type'] == 'inside_corner'
        end == 2
      end
      return [nil, []] if back.nil?

      [back, wall_runs.reject { |run| run['id'] == back['id'] }]
    end

    # Map 5.10.4.
    def g_entry_findings(recipe, context)
      back, arms = u_back_and_arms(recipe, context)
      return [] if back.nil? || arms.length != 2

      peninsula = (C.value_of(recipe, 'runs') || []).detect { |run| run['kind'] == 'peninsula' }
      return [] if peninsula.nil?

      depths = arms.map { |run| Float(((run['levels'] || {})['base'] || {})['cabinet_depth_mm']) }
      clearance = C.inner_clearance(back['clear_length_mm'], depths[0], depths[1])
      gap = C.entry_gap(clearance, peninsula['clear_length_mm'])

      walkway = context['profile']['walkway_mm']
      aisle = aisle_target(context)
      return [] if walkway.nil? || aisle.nil?

      severity = C.entry_gap_severity(gap, walkway, aisle)
      return [] if severity.nil?

      code = severity == 'error' ? 'G_ENTRY_GAP_BELOW_WALKWAY' : 'G_ENTRY_GAP_BELOW_AISLE'
      [finding(severity, code,
               "The peninsula leaves a #{gap.round} mm entry gap.",
               'gap_mm' => gap, 'walkway_mm' => walkway, 'aisle_mm' => aisle)]
    end

    def aisle_target(context)
      key = context['cooks'] == 'multiple' ? 'work_aisle_multi_cook_mm' : 'work_aisle_one_cook_mm'
      value = context['profile'][key]
      value.nil? ? nil : Float(value)
    end

    # =========================================================================
    # Model and assumption findings
    # =========================================================================

    def model_findings(recipe)
      findings = []

      (C.value_of(recipe, 'modules') || []).each do |entry|
        %w[appliance_model fixture_model cooktop_model hood_model].each do |key|
          reference = entry[key]
          next if reference.nil?

          model_id = reference['id'].to_s
          registered = C.resolve_model(model_id)
          next if registered.nil?

          if C.model_alias?(model_id)
            findings << finding('information', 'MODEL_ALIAS_NORMALIZED',
                                "Module #{entry['id']} references superseded model " \
                                "#{model_id}, normalized to #{registered['id']}.",
                                'module_id' => entry['id'], 'from' => model_id,
                                'to' => registered['id'])
          end

          next if C.clearance_claim_allowed?(registered)

          findings << finding('advisory', 'GENERIC_MODEL_ENVELOPE',
                              "Module #{entry['id']} uses the generic envelope for " \
                              "#{registered['id']}; manufacturer clearances are unverified.",
                              'module_id' => entry['id'], 'model_id' => registered['id'])
        end
      end

      findings
    end

    def assumption_findings(recipe)
      (C.value_of(recipe, 'assumptions') || []).map do |assumption|
        code = assumption.is_a?(Hash) ? assumption['code'].to_s : assumption.to_s
        severity = code == 'NO_UPPER_BAND_IN_LEGACY' ? 'information' : 'advisory'
        finding(severity, code,
                "Recorded assumption #{code}.",
                'source' => assumption.is_a?(Hash) ? assumption['source'] : nil)
      end
    end

    def surface_findings(recipe)
      surfaces = C.value_of(recipe, 'surfaces')
      return [] unless surfaces.is_a?(Hash)

      worktop = surfaces['worktop']
      return [] unless worktop.is_a?(Hash)

      strategy = worktop['strategy'].to_s
      return [] if strategy.empty?

      [finding('information', 'WORKTOP_SEAM_STRATEGY',
               "Worktop strategy is #{strategy}.", 'strategy' => strategy)]
    end

    # =========================================================================
    # Preference layer (map 8.2, 8.5)
    # =========================================================================

    def evaluate_preferences(recipe, context, preference, findings)
      return [] unless preference['enabled'] == true

      outcomes = []
      outcomes.concat(tier1_outcomes(recipe, context, preference))
      outcomes.concat(tier2_outcomes(preference, findings, recipe))
      outcomes.concat(tier3_outcomes(preference))
      outcomes
    end

    def preference_outcome(rule, outcome, reason = nil, extra = nil)
      entry = { 'rule' => rule, 'outcome' => outcome }
      entry['reason'] = reason unless reason.nil?
      entry.merge!(extra) unless extra.nil?
      entry
    end

    # Tier 1 is decidable from runs, joins, and modules alone.
    def tier1_outcomes(recipe, context, preference)
      rules = preference['tier1_run_graph'] || {}
      outcomes = []

      wet = module_of_kind(recipe, 'sink')
      # Auto layouts use a real oven base as the cooking centre. Keep hob as a
      # compatibility fallback for older saved recipes.
      hot = (C.value_of(recipe, 'modules') || []).detect do |entry|
        entry.is_a?(Hash) && entry['cooktop_model'].is_a?(Hash)
      end
      hot ||= module_of_kind(recipe, 'hob') || module_of_kind(recipe, 'oven')
      cold = module_of_kind(recipe, 'refrigeration')

      outcomes.concat(pair_outcomes('wet_hot', wet, hot, context, rules,
                                    'min_wet_hot_worktop_interval_mm',
                                    'avoid_wet_hot_same_run_adjacent'))
      outcomes.concat(pair_outcomes('cold_hot', cold, hot, context, rules,
                                    'min_cold_hot_worktop_interval_mm',
                                    'avoid_cold_hot_adjacent'))
      outcomes << angle_outcome(wet, hot, context, rules)
      outcomes << solid_wall_outcome(hot, context, rules, recipe)
      outcomes.compact
    end

    def pair_outcomes(_label, first, second, context, rules, interval_key, adjacency_key)
      outcomes = []

      if first.nil? || second.nil?
        missing = first.nil? ? 'the first' : 'the second'
        outcomes << preference_outcome(adjacency_key, 'not_evaluated',
                                       "#{missing} work center is absent from this layout")
        outcomes << preference_outcome(interval_key, 'not_evaluated',
                                       "#{missing} work center is absent from this layout")
        return outcomes
      end

      interval = worktop_interval(first, second, context)

      if interval.nil?
        outcomes << preference_outcome(adjacency_key, 'not_evaluated',
                                       'the two work centers are not on one run')
        outcomes << preference_outcome(interval_key, 'not_evaluated',
                                       'the two work centers are not on one run')
        return outcomes
      end

      if rules[adjacency_key] == true
        outcomes << preference_outcome(adjacency_key,
                                       interval > 0 ? 'satisfied' : 'missed',
                                       nil, 'interval_mm' => interval)
      end

      minimum = rules[interval_key]
      unless minimum.nil?
        outcomes << preference_outcome(interval_key,
                                       interval >= Float(minimum) ? 'satisfied' : 'missed',
                                       nil, 'interval_mm' => interval,
                                            'minimum_mm' => Float(minimum))
      end

      outcomes
    end

    # Clear worktop between two modules on the same run, or nil when they are
    # not comparable along one run.
    def worktop_interval(first, second, context)
      a = context['positions'][first['id']]
      b = context['positions'][second['id']]
      return nil if a.nil? || b.nil?
      return nil unless a['run_id'] == b['run_id']

      left, right = [a, b].sort_by { |pos| pos['start'] }
      length = right['start'] - left['end']
      context['positions'].each do |id, pos|
        next unless pos['run_id'] == a['run_id'] && pos['level'] == 'base'
        entry = context['modules'][id]
        next unless entry['level'] == 'tall' || (entry['front'] == 'open' && entry['kind'] == 'filler')
        overlap = [pos['end'], right['start']].min - [pos['start'], left['end']].max
        length -= overlap if overlap > 0
      end
      length
    end

    # Same run is 0 degrees, runs meeting at a corner are 90, parallel opposed
    # runs are 180 (map 8.2 tier 1).
    def angle_outcome(wet, hot, context, rules)
      preferred = rules['preferred_wet_hot_angle_deg']
      return nil if preferred.nil?
      if wet.nil? || hot.nil?
        return preference_outcome('preferred_wet_hot_angle_deg', 'not_evaluated',
                                  'a wet or hot center is absent from this layout')
      end

      angle = wet_hot_angle(wet, hot, context)
      if angle.nil?
        return preference_outcome('preferred_wet_hot_angle_deg', 'not_evaluated',
                                  'the run relationship is not one of same-run, ' \
                                  'cornered, or parallel-opposed')
      end

      matched = (angle - Float(preferred)).abs < ANGLE_EPSILON_DEG
      preference_outcome('preferred_wet_hot_angle_deg',
                         matched ? 'satisfied' : 'missed',
                         nil, 'angle_deg' => angle)
    end

    def wet_hot_angle(wet, hot, context)
      wet_run = wet['run_id']
      hot_run = hot['run_id']
      return 0.0 if wet_run == hot_run

      shared = (context['joins_by_run'][wet_run] || []).detect do |join|
        (join['run_ids'] || []).include?(hot_run)
      end
      return 90.0 unless shared.nil?

      return 180.0 if parallel_runs?(context['runs'][wet_run], context['runs'][hot_run])

      nil
    end

    def parallel_runs?(first, second)
      return false if first.nil? || second.nil?

      a = first['direction']
      b = second['direction']
      return false unless a.is_a?(Array) && b.is_a?(Array) && a.length >= 2 && b.length >= 2

      cross = (Float(a[0]) * Float(b[1])) - (Float(a[1]) * Float(b[0]))
      cross.abs < 0.001
    end

    # A hob on a wall run has a carcass behind it; on an island or peninsula it
    # does not.
    def solid_wall_outcome(hot, context, rules, recipe)
      return nil unless rules['prefer_hot_against_solid_wall'] == true
      if hot.nil?
        return preference_outcome('prefer_hot_against_solid_wall', 'not_evaluated',
                                  'this layout has no cooking center')
      end

      run = context['runs'][hot['run_id']]
      return nil if run.nil?

      position = context['positions'][hot['id']]
      opening = Array((recipe['room_input'] || {})['openings']).any? do |item|
        item['status'] == 'user_confirmed' && item['run_id'] == (run['source_run_id'] || run['id']) &&
          position && position['start'] < item['end_mm'].to_f && position['end'] > item['start_mm'].to_f &&
          (item['head_height_mm'].nil? || item['head_height_mm'].to_f > hot['height_mm'].to_f)
      end
      preference_outcome('prefer_hot_against_solid_wall',
                         run['kind'] == 'wall' && !opening ? 'satisfied' : 'missed',
                         nil, 'run_kind' => run['kind'])
    end

    # Tier 2 needs the room graph, which milestone 0 does not have. Every rule
    # therefore reports not_evaluated and names the missing input, rather than
    # quietly passing.
    def tier2_outcomes(preference, findings, recipe)
      rules = preference['tier2_room_graph'] || {}
      reported = findings.map { |item| item['code'] }

      rules.keys.map do |rule|
        overlap = PREFERENCE_OVERLAPS[rule]
        if overlap && reported.include?(overlap)
          # Map 8.5: reported once, attributed to the planning ruleset.
          next preference_outcome(rule, 'missed',
                                  'reported by the planning ruleset; not duplicated here',
                                  'deduplicated' => true)
        end

        reason = if Array((recipe['room_input'] || {})['openings']).empty?
                   'the room graph carries no openings or portals yet'
                 else
                   'this room-graph preference has no automatic evaluation'
                 end
        preference_outcome(rule, 'not_evaluated', reason)
      end
    end

    def tier3_outcomes(preference)
      rules = preference['tier3_declared_only'] || {}
      school = preference['school'].to_s

      %w[preferred_hot_sectors avoided_hot_sectors
         preferred_wet_sectors avoided_wet_sectors].map do |rule|
        sectors = rules[rule] || []
        reason = if school.empty? || school == 'unspecified'
                   'no feng shui school is selected'
                 elsif sectors.empty?
                   'the sector list is empty for the selected school'
                 else
                   'no north vector is declared'
                 end
        preference_outcome(rule, 'not_evaluated', reason)
      end
    end

    # Preference misses become advisories, capped so no rule in this layer can
    # reach error severity (map 8.5).
    def preference_findings(outcomes, preference)
      return [] unless preference['enabled'] == true

      ceiling = preference['enforcement_ceiling'].to_s
      ceiling = 'advisory' unless C.severity?(ceiling)
      severity = C.clamp_preference_severity(ceiling)

      outcomes.select { |outcome| outcome['outcome'] == 'missed' }
              .reject { |outcome| outcome['deduplicated'] == true }
              .map do |outcome|
        finding(severity, 'PREFERENCE_MISSED',
                "Preference #{outcome['rule']} was not achieved.",
                'rule' => outcome['rule'], 'ruleset' => preference['id'])
      end
    end

    # =========================================================================
    # Helpers
    # =========================================================================

    def module_of_kind(recipe, kind)
      (C.value_of(recipe, 'modules') || []).detect { |entry| entry['kind'] == kind }
    end

    def module_of_kinds(recipe, kinds)
      wanted = kinds.map(&:to_s)
      (C.value_of(recipe, 'modules') || []).detect { |entry| wanted.include?(entry['kind'].to_s) }
    end
  end
end

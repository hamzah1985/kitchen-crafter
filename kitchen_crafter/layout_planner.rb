# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

require 'json'

# No sibling `require` here on purpose. A signed release ships these files as
# encrypted .rbe, which plain `require` cannot load - only `Sketchup.require`
# resolves them. Load order is owned by main.rb, exactly as every other module
# in this extension does it; tests require their dependencies explicitly.

module KitchenCrafter
  # Turns a PlanningRequest into a populated Auto Layout recipe v2, per
  # AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md milestone 1. No SketchUp API and no
  # geometry.
  #
  # Generation creates recipes; building consumes them. This module is the only
  # thing allowed to invent a module lineup, and `LayoutBuilder` is forbidden
  # from calling it - that separation is the whole point of milestone 1, and the
  # defect Auto v1 shipped.
  #
  # Determinism: the same request and seed always produce the same recipe.
  # Changing the seed produces a different candidate; it never changes how an
  # existing recipe rebuilds.
  module LayoutPlanner
    # Self-contained rescue reporting. This file is loaded by the test suite
    # WITHOUT builder.rb, so it cannot reach KitchenCrafter.log_error.
    # A swallowed exception is never allowed to be silent (Extension Warehouse
    # review rule), but it must also not flood the shared Ruby Console, so each
    # distinct context+error is reported once per session.
    def self.report_rescue(context, error)
      @reported ||= {}
      key = "#{context}|#{error.class}|#{error.message}"
      return nil if @reported.key?(key)

      @reported[key] = true
      puts "[Kitchen Crafter] #{context}: #{error.class}: #{error.message}"
      nil
    end

    def self.swallow(context, value = nil)
      error = $!
      report_rescue(context, error) if error.is_a?(Exception)
      value
    end

    module_function

    C = LayoutContract

    CATEGORY = 'Auto Kitchen Layout'.freeze

    MIN_RUN_MM = 1800
    MAX_RUN_MM = 12_000

    FRIDGE_WIDTH_MM = 600
    SINK_WIDTH_MM = 600
    OVEN_WIDTH_MM = 600
    DISHWASHER_WIDTH_MM = 600
    DEFAULT_COOKTOP_MODEL = 'generic_hob_600'.freeze
    DEFAULT_SINK_MODEL = 'apron_ceramic'.freeze
    LARGE_SINK_MODEL = 'quartz_double_760'.freeze

    # Automatic fixture sizing follows the run that actually carries cleanup,
    # not the sum of every cabinet wall. These thresholds also leave room for
    # the dishwasher's worktop to serve as one sink landing and for ordinary
    # landing/storage on the other side. A fixed Single/Double choice still
    # wins for bowl size; only `sink_selection: auto` uses the second threshold.
    # The first threshold independently adds the adjacent dishwasher for every
    # new Configurator choice. `legacy` alone preserves pre-control recipes
    # exactly, including their sink-only cleanup centre.
    AUTO_CLEANUP_THRESHOLDS_MM = {
      'linear' => { 'dishwasher' => 3600.0, 'double_sink' => 4200.0 }.freeze,
      'l' => { 'dishwasher' => 4000.0, 'double_sink' => 4200.0 }.freeze,
      'galley' => { 'dishwasher' => 3000.0, 'double_sink' => 3600.0 }.freeze,
      'u' => { 'dishwasher' => 3000.0, 'double_sink' => 3400.0 }.freeze,
      'g' => { 'dishwasher' => 3000.0, 'double_sink' => 3400.0 }.freeze
    }.freeze

    # Widths the residual partitioner may use. This is a preference order, not
    # the order used to enumerate mathematical partitions: 600 mm is the
    # standard module, 800 mm is the wider alternative, and the smaller sizes
    # are reserved for the last part of a run that cannot be tiled cleanly.
    CABINET_WIDTHS = [600, 800, 500, 450, 400, 300].freeze

    # Generic preparation-spacer widths used outside the dedicated
    # refrigerator/sink relationship.
    SPACER_WIDTHS = [600, 800, 500, 450, 400].freeze
    # Wet and hot centres may never touch on one run. Prefer the normal prep
    # widths above, but keep the shipped 300 and 200 mm base cabinets as real
    # last-resort separators before refusing a short layout. A filler, open
    # slot, or appliance never satisfies this module-count rule.
    WET_HOT_SEPARATOR_WIDTHS = (SPACER_WIDTHS + [300, 200]).freeze
    # The refrigerator-to-sink relationship has a stricter catalog preference
    # than generic storage or the sink-to-oven preparation zone. Use the
    # standard 600 mm cabinet whenever its remainder is buildable, then step
    # down through 400 and 300 mm; the shipped 200 mm one-drawer base is the
    # final real-cabinet fallback before adjacency.
    FRIDGE_SINK_SEPARATOR_WIDTHS = [600, 400, 300, 200].freeze
    COMPACT_TERMINAL_WIDTH_MM = 200
    # Tall storage is a preference-controlled promotion of one ordinary base
    # storage bay. Promoting an existing bay keeps every run's exact span and
    # wall seam contract intact while making the tall unit reserve the wall
    # band through its normal `level: tall` recipe semantics.
    TALL_CABINET_POLICIES = %w[auto include omit].freeze
    TALL_CABINET_TYPES = %w[regular oven oven_micro].freeze
    TALL_CABINET_AUTO_THRESHOLD_MM = 3900.0
    TALL_CABINET_WIDTHS_MM = { 'regular' => [600.0, 400.0].freeze,
                               'oven' => [600.0].freeze,
                               'oven_micro' => [600.0].freeze }.freeze
    # Arrow-key variants should offer several visibly different, but still
    # buildable, work-zone arrangements. Keep the pool bounded so a seed never
    # wanders into a mathematically valid but impractical tail of the search.
    LAYOUT_VARIANT_POOL_SIZE = 8

    # `tall_height_mm` and `wall_cabinet_height_mm` are a COUPLED PAIR, not two
    # independent preferences. The shipped alignment is `tall_unit_top`, and
    # C.resolve_wall_mount_height returns tall_height_mm - wall_cabinet_height_mm
    # for that mode, so the wall band's underside is defined by their difference.
    # Raising both by 200 mm (2080 -> 2280, 600 -> 800) is what keeps the mount
    # height at 1480 and the splashback clearance at 580 mm while the band itself
    # grows downward-free and taller; the tops still line up with the tall units.
    # Move only one of them and the difference shifts: drop tall_height_mm alone
    # and the clearance falls under `min_wall_mount_clearance_above_worktop_mm`,
    # which surfaces as an opaque "mounts its wall band N mm above the worktop"
    # refusal from LayoutRecipe rather than as the height edit that caused it.
    DEFAULT_DIMENSIONS = {
      'base_height_mm' => 880,
      'tall_height_mm' => 2280,
      'cabinet_depth_mm' => 619,
      'plinth_height_mm' => 80,
      'carcass_thickness_mm' => 18,
      'front_thickness_mm' => 18,
      'worktop_thickness_mm' => 20,
      'wall_cabinet_depth_mm' => 389,
      'wall_cabinet_height_mm' => 800,
      'wall_top_alignment' => 'tall_unit_top',
      'min_wall_mount_clearance_above_worktop_mm' => 500
    }.freeze
    RESOLVED_DIMENSION_KEYS =
      (DEFAULT_DIMENSIONS.keys + ['wall_mount_height_mm']).freeze

    MAX_PARTITIONS = 64

    def fridge_spec(preferences = {})
      requested = C.value_of(preferences, 'fridge_model') if preferences.is_a?(Hash)
      requested = C::DEFAULT_FRIDGE_MODEL if requested.nil? || requested.to_s.empty?
      spec = C.fridge_model_spec(requested)
      return spec unless spec.nil?

      raise ArgumentError, "Unknown fridge_model #{requested.inspect}."
    end

    def fridge_slots(preferences = {})
      spec = fridge_spec(preferences)
      width = spec['module_width_mm'] || spec['width_mm']
      model = spec['module_model'] || spec['id']
      count = (spec['module_count'] || 1).to_i
      Array.new(count) do
        { 'kind' => 'refrigeration', 'width' => width,
          'fridge_model' => model, 'fridge_group_model' => spec['id'] }
      end
    end

    # A 1,200 mm integrated selection is a pair of real 600 mm appliances,
    # not one wide door. Once the final physical order of a run is known, put
    # the hinges on the two outside edges: the left unit hinges on the left
    # and the right unit hinges on the right. This keeps the doors opening away
    # from the centre join, as a real mirrored pair does.
    #
    # The planner slots retain `fridge_group_model`, while manual reflow slots
    # are normalized recipe modules and therefore only retain their public
    # kind/front/width fields. The fallback shape check covers both paths.
    def assign_mirrored_integrated_fridge_hinges!(slots)
      return slots unless slots.is_a?(Array)

      index = 0
      while index < slots.length
        unless integrated_fridge_slot?(slots[index])
          index += 1
          next
        end

        finish = index
        finish += 1 while finish < slots.length && integrated_fridge_slot?(slots[finish])
        group = slots[index...finish]
        if group.length == 2
          group[0]['hinge'] = 'left'
          group[1]['hinge'] = 'right'
        end
        index = finish
      end
      slots
    end

    def integrated_fridge_slot?(slot)
      return false unless slot.is_a?(Hash)
      return true if slot['fridge_group_model'].to_s == 'integrated_fridge_freezer_1200'

      return false unless slot['kind'].to_s == 'refrigeration'
      front = slot['front'].to_s
      return true if front == 'fridge_freezer'

      slot['fridge_model'].to_s == 'integrated_fridge_freezer_540'
    end

    def fridge_slot(preferences = {})
      fridge_slots(preferences).first
    end

    def sink_spec(preferences = {})
      requested = C.value_of(preferences, 'sink_model') if preferences.is_a?(Hash)
      requested = DEFAULT_SINK_MODEL if requested.nil? || requested.to_s.empty?
      registered = C.resolve_model(requested)
      unless registered && registered['role'].to_s == 'sink'
        raise ArgumentError, "Unknown sink_model #{requested.inspect}."
      end
      requirement = registered['cabinet_requirement_mm'] || {}
      width = requirement['min_width'] || SINK_WIDTH_MM
      { 'id' => registered['id'], 'width_mm' => Float(width) }
    end

    def sink_width(preferences = {})
      sink_spec(preferences)['width_mm']
    end

    def sink_slot(preferences = {})
      spec = sink_spec(preferences)
      { 'kind' => 'sink', 'width' => spec['width_mm'],
        'sink_model' => spec['id'] }
    end

    def dishwasher_slot
      { 'kind' => 'dishwasher', 'width' => DISHWASHER_WIDTH_MM }
    end

    def dishwasher_selected?(preferences = {})
      return false unless preferences.is_a?(Hash)

      value = if preferences.key?('dishwasher')
                 preferences['dishwasher']
               elsif preferences.key?(:dishwasher)
                 preferences[:dishwasher]
               end
      planner_boolean(value, false, 'dishwasher')
    end

    def cleanup_width(preferences = {})
      sink_width(preferences) +
        (dishwasher_selected?(preferences) ? DISHWASHER_WIDTH_MM : 0.0)
    end

    # Callers choose the physical order because a dishwasher should remain on
    # the side away from an inside corner where that relationship is known.
    # Either order is one contiguous cleanup package and keeps the appliance
    # directly beside the sink.
    def cleanup_slots(preferences = {}, dishwasher_first = true)
      sink = sink_slot(preferences)
      return [sink] unless dishwasher_selected?(preferences)

      dishwasher = dishwasher_slot
      dishwasher_first ? [dishwasher, sink] : [sink, dishwasher]
    end

    def automatic_cleanup_profile(request)
      runs = Array(C.value_of(request, 'runs')).select do |run|
        run.is_a?(Hash) && run['kind'].to_s == 'wall'
      end
      return ['linear', 0.0] if runs.empty?

      topology = C.value_of(request, 'topology') || {}
      label = C.value_of(topology, 'label').to_s.downcase
      if runs.length == 1
        ['linear', Float(runs[0]['clear_length_mm'])]
      elsif runs.length == 2
        galley = label == 'galley' || disjoint?(runs, request)
        raise ArgumentError,
              'Picked galley runs must be parallel.' if galley &&
              !picked_runs_parallel?(runs, request)
        key = galley ? 'galley' : 'l'
        [key, runs.map { |run| Float(run['clear_length_mm']) }.max]
      else
        back, = u_back_and_arms(runs)
        cleanup = back || runs.max_by { |run| Float(run['clear_length_mm']) }
        key = label == 'g' ? 'g' : 'u'
        [key, Float(cleanup['clear_length_mm'])]
      end
    end

    def automatic_dishwasher_dimensions_fit?(settings)
      dims = C.value_of(settings, 'resolved_dimensions') if settings.is_a?(Hash)
      dims = {} unless dims.is_a?(Hash)
      model = C.resolve_model('generic_dishwasher_598') || {}
      requirement = model['cabinet_requirement_mm'] || {}
      minimum_height = Float(C.value_of(requirement, 'min_height') || 820.0)
      minimum_depth = Float(C.value_of(requirement, 'min_depth') || 599.0)
      base_height = Float(C.value_of(dims, 'base_height_mm') || 0.0)
      cabinet_depth = Float(C.value_of(dims, 'cabinet_depth_mm') || 0.0)
      return false unless base_height >= minimum_height && cabinet_depth >= minimum_depth

      # `min_depth` is the outside cabinet envelope. The appliance also needs a
      # clear carcass opening after the furniture front is taken off; the strict
      # recipe validator checks this as `frame_depth`. The planner used to stop
      # at the envelope check, so a thick configured front could recommend a
      # dishwasher that the recipe immediately rejected on its final pass.
      required_frame_depth = C.value_of(requirement, 'frame_depth')
      return true if required_frame_depth.nil?

      front_thickness = Float(C.value_of(dims, 'front_thickness_mm') || 19.0)
      frame_tolerance = Float(
        C.value_of(requirement, 'frame_depth_tolerance') || 0.001
      )
      cabinet_depth - front_thickness + frame_tolerance >=
        Float(required_frame_depth)
    rescue ArgumentError, TypeError, RangeError
      LayoutPlanner.report_rescue('layout_planner.rb:314', $!)
      false
    end

    def automatic_sink_and_cleanup(request, settings)
      key, cleanup_run = automatic_cleanup_profile(request)
      thresholds = AUTO_CLEANUP_THRESHOLDS_MM[key] ||
                   AUTO_CLEANUP_THRESHOLDS_MM['linear']
      sink_model = cleanup_run >= thresholds['double_sink'] ?
        LARGE_SINK_MODEL : DEFAULT_SINK_MODEL
      dishwasher = cleanup_run >= thresholds['dishwasher'] &&
                   automatic_dishwasher_dimensions_fit?(settings)
      [sink_model, dishwasher]
    end

    def planning_preferences(request, settings)
      preferences = C.deep_copy(C.value_of(request, 'layout_preferences') || {})
      # This is a Kitchen Crafter planning invariant, not the optional
      # feng-shui interval advisory. Keep accepting old request payloads at the
      # parsing boundary, but every new recommendation is planned with a real
      # storage cabinet between same-run sink and cooking centres.
      raw_oven_gap = C.value_of(preferences, 'oven_sink_gap')
      unless raw_oven_gap.nil? || raw_oven_gap.to_s.empty? ||
             %w[adjacent one_cabinet].include?(raw_oven_gap.to_s)
        raise ArgumentError,
              "Unknown oven_sink_gap #{raw_oven_gap.to_s.inspect}."
      end
      preferences['oven_sink_gap'] = 'one_cabinet'
      raw_tall_policy = C.value_of(preferences, 'tall_cabinet_policy')
      tall_policy = raw_tall_policy.nil? || raw_tall_policy.to_s.empty? ?
        'omit' : raw_tall_policy.to_s
      unless TALL_CABINET_POLICIES.include?(tall_policy)
        raise ArgumentError,
              "Unknown tall_cabinet_policy #{tall_policy.inspect}."
      end
      raw_tall_type = C.value_of(preferences, 'tall_cabinet_type')
      tall_type = raw_tall_type.nil? || raw_tall_type.to_s.empty? ?
        'oven_micro' : raw_tall_type.to_s
      unless TALL_CABINET_TYPES.include?(tall_type)
        raise ArgumentError,
              "Unknown tall_cabinet_type #{tall_type.inspect}."
      end
      preferences['tall_cabinet_policy'] = tall_policy
      preferences['tall_cabinet_type'] = tall_type
      options = C.value_of(settings, 'builder_options')
      options = {} unless options.is_a?(Hash)
      selection = preferences['sink_selection'].to_s
      selection = 'legacy' if selection.empty?
      dishwasher_policy = preferences['dishwasher_policy'].to_s
      dishwasher_policy = selection == 'legacy' ? 'legacy' : 'auto' if
        dishwasher_policy.empty?
      unless %w[legacy auto include omit].include?(dishwasher_policy)
        raise ArgumentError,
              "Unknown dishwasher_policy #{dishwasher_policy.inspect}."
      end
      automatic_sink, automatic_dishwasher =
        automatic_sink_and_cleanup(request, settings)
      selected = if selection == 'legacy'
                   C.value_of(options, 'sink_model') ||
                     preferences['sink_model'] || DEFAULT_SINK_MODEL
                 elsif selection == 'auto'
                   automatic_sink
                 else
                   selection
                 end
      dishwasher = case dishwasher_policy
                   when 'legacy', 'omit'
                     false
                   when 'include'
                     unless automatic_dishwasher_dimensions_fit?(settings)
                       raise ArgumentError,
                             'The selected construction is too shallow or too low ' \
                             'for the automatic 600 mm dishwasher.'
                     end
                     true
                   else
                     automatic_dishwasher
                   end
      preferences['sink_model'] = sink_spec('sink_model' => selected)['id']
      preferences['dishwasher'] = dishwasher == true
      preferences['dishwasher_policy'] = dishwasher_policy
      # The recipe-wide model is the Builder fallback for planner-authored sink
      # modules. Synchronize it now so native preview, detailed 3D, Generate,
      # save/load and rebuild cannot reinterpret an automatic double sink as the
      # stale global Custom-workflow default.
      settings['builder_options'] ||= {}
      settings['builder_options']['sink_model'] = preferences['sink_model']
      preferences
    end

    # =========================================================================
    # Entry point
    # =========================================================================

    # `request` is a normalized PlanningRequest. `build_settings` supplies the
    # resolved construction values; the recipe must carry every build input, so
    # nothing may be passed separately to the builder later.
    def generate(request, build_settings = nil)
      raise ArgumentError, 'Auto layout request must be an object.' unless request.is_a?(Hash)

      raw_runs = C.value_of(request, 'runs')
      raise ArgumentError, 'Auto layout request runs must be an array.' unless raw_runs.is_a?(Array)
      raw_runs.each_with_index do |run, index|
        unless run.is_a?(Hash)
          raise ArgumentError,
                "Auto layout request run #{index + 1} must be an object."
        end
      end

      planner_seed(C.value_of(request, 'seed'))
      raw_policy = C.value_of(request, 'alignment_policy')
      policy = raw_policy.nil? ? 'mirror_base_seams' : raw_policy.to_s
      unless C.alignment_policy?(policy)
        raise ArgumentError, "Unknown alignment_policy #{policy.inspect}."
      end

      runs = raw_runs
      ensure_supported_picked_corners!(request)
      if g_request?(runs)
        return generate_g(request, runs, build_settings)
      end
      raise ArgumentError, 'Auto layouts plan wall runs only.' unless runs.all? { |item| item['kind'] == 'wall' }

      if runs.length == 2
        picked_geometry = runs.all? { |run| LayoutLPlanner.picked?(run) }
        label = picked_topology_label(request)
        if label == 'galley'
          unless !picked_geometry || picked_runs_parallel?(runs, request)
            raise ArgumentError,
                  'REFUSED_GALLEY_NONPARALLEL: picked galley runs must be parallel.'
          end
          return generate_galley(request, runs, build_settings)
        elsif label == 'l'
          unless !picked_geometry || runs_touch?(runs[0], runs[1])
            raise ArgumentError,
                  'REFUSED_L_DISCONNECTED: two nonparallel picked runs must meet at a corner.'
          end
          return generate_l(request, runs, build_settings)
        end

        unless !picked_geometry || picked_runs_parallel?(runs, request) ||
               runs_touch?(runs[0], runs[1])
          raise ArgumentError,
                'REFUSED_LAYOUT_TOPOLOGY: two picked runs must be parallel and disjoint, or meet at a corner.'
        end
        return disjoint?(runs, request) ? generate_galley(request, runs,
                                                 build_settings) : generate_l(request, runs, build_settings)
      end
      return generate_u(request, runs, build_settings) if runs.length == 3

      unless runs.length == 1
        raise ArgumentError,
              "Auto layouts plan one to three runs; this request has #{runs.length}."
      end

      settings = resolved_settings(build_settings)
      run = picked_wall_front_runs(request, runs,
                                   settings['resolved_dimensions'])[0]
      length = validated_length(run['clear_length_mm'])
      seed = planner_seed(C.value_of(request, 'seed'))
      preferences = planning_preferences(request, settings)

      openings = Array((request['room'] || {})['openings']).select do |op|
        op['run_id'] == run['id'] && op['status'] == 'user_confirmed'
      end
      dims = settings['resolved_dimensions']
      blocked = openings.select do |op|
        LayoutOpenings.blocks_base_band?(LayoutOpenings.classify(op, dims, dims['wall_mount_height_mm']))
      end
      unless blocked.empty?
        slots = linear_opening_slots(length, blocked, preferences, seed, policy)
        return assemble(request, run, slots, length, seed, settings, policy, preferences)
      end

      lineup_result = plan_lineup_result(length, seed, preferences, policy)
      assemble(request, run, lineup_result['slots'], length, seed, settings, policy,
               lineup_result['effective_preferences'],
               lineup_result['preference_fallbacks'])
    end

    # Pack intact appliance groups from the requested fridge end. Empty slots
    # span doorways; ordinary storage consumes only uninterrupted wall space.
    def linear_opening_slots(length, openings, preferences, seed, policy)
      right = preferences['fridge_side'] == 'right'
      intervals = openings.map do |op|
        a, b = op.values_at('start_mm', 'end_mm')
        right ? [length - b, length - a] : [a, b]
      end.sort
      merged = []
      intervals.each do |a, b|
        if !merged.empty? && a <= merged.last[1]
          merged.last[1] = [merged.last[1], b].max
        else
          merged << [a, b]
        end
      end
      groups = [fridge_slots(preferences), cleanup_slots(preferences, true) + [storage_slot(200)], [oven_slot]]
      random = Random.new(seed)
      result = []
      cursor = 0.0
      (merged + [[length, length]]).each do |a, b|
        room = a - cursor
        bay = []
        while !groups.empty?
          group = groups.first
          width = group.inject(0.0) { |sum, slot| sum + slot['width'] }
          break if width > room
          bay.concat(groups.shift)
          room -= width
        end
        result.concat(bay)
        if room > 0.001
          if room < CABINET_WIDTHS.min
            result << (room <= MAX_SCRIBE_FILLER_MM ? filler_slot(room) : filler_slot(room).merge('front' => 'open'))
          else
            result.concat(partition_slots(room, random, policy))
          end
        end
        result << filler_slot(b - a).merge('front' => 'open') if b > a
        cursor = b
      end
      unless groups.empty?
        raise ArgumentError, 'The uninterrupted wall sections beside the opening cannot fit the selected appliance lineup.'
      end
      promote_optional_tall_in_groups!([result], length, DEFAULT_DIMENSIONS, preferences)
      result.reverse! if right
      assign_mirrored_integrated_fridge_hinges!(result)
      result
    end

    # Re-plan the wall bands after a person edits the recommended base lineup.
    # The configurator sends the edited base module records, while this method
    # keeps the room graph, corner takeoffs, and construction settings from the
    # existing recipe. Wall cabinets are then planned again from the new base
    # seams, so the 2D editor and the generated wall band cannot drift apart.
    #
    # This is deliberately separate from generate: clicking "Use
    # recommendation" is the only path that invents a new lineup. Manual edits
    # are a reflow of the chosen recipe, not a silent seed-based regeneration.
    def reflow_manual(recipe, manual_runs, build_settings = nil)
      # Older dialog builds treated the structural corner row like an ordinary
      # cabinet. A stale client can therefore send the corner's id with kind
      # `filler`, or omit the module from the payload altogether. Repair the
      # graph before the strict parser walks the run ids, then repair the
      # normalized copy as well so no later edit can demote the corner again.
      raw_recipe = recipe.is_a?(Hash) ? C.deep_copy(recipe) : recipe
      migrating_square_corner = raw_recipe.is_a?(Hash) &&
                                LayoutMigration.faulty_l_corner?(raw_recipe)
      # Recipes saved by the short-lived square-carousel L implementation need
      # their structural family changed before either repair or strict parsing:
      # repair_structural_corners! deliberately preserves the family named by
      # the join, while LayoutRecipe quite correctly accepts that old graph.
      raw_recipe = LayoutMigration.migrate_faulty_l_corner(raw_recipe)
      if raw_recipe.is_a?(Hash)
        repair_structural_corners!(raw_recipe)
        repair_wall_band_levels!(raw_recipe)
      end
      current = LayoutRecipe.parse(raw_recipe)
      repair_structural_corners!(current)
      repair_wall_band_levels!(current)
      # The recovery dialog derives manual_runs from the same stale square
      # recipe. Applying those widths after migration would undo the two run
      # rebalances and make the strict band check fail. The authoritative recipe
      # already contains every edit, so ignore that redundant snapshot once.
      overrides = migrating_square_corner ? {} : manual_run_overrides(manual_runs)
      previous_depth = Float(current['build_settings']['resolved_dimensions']['cabinet_depth_mm'])
      settings = resolved_settings(manual_settings(build_settings, current['build_settings']))
      dims = settings['resolved_dimensions']
      preferences = (current['provenance'] || {})['layout_preferences'] || {}
      corner_depth_changed = (Float(dims['cabinet_depth_mm']) - previous_depth).abs > 0.001
      # The blind return and the non-owner projection are construction-depth
      # inputs, not user edits. Canonicalize the body-depth/projection pair from
      # the newly resolved settings before copying slots into the rebuilt runs.
      repair_structural_corners!(current, settings)
      corner_wall_records = prepare_corner_wall_modules!(
        current['runs'], current['joins'], current['modules'], dims, false, nil,
        preferences
      )
      policy = (current['provenance'] || {})['alignment_policy'] ||
                C.value_of(current, 'alignment_policy') || 'mirror_base_seams'
      policy = 'mirror_base_seams' unless C::ALIGNMENT_POLICIES.include?(policy.to_s)

      old_modules = current['modules'].each_with_object({}) do |entry, index|
        index[entry['id']] = entry
      end
      manual_wall_runs = manual_wall_run_ids(current)
      used_ids = {}
      # Reserved before a single base id is handed out: manual_module_id renames
      # base modules into whatever is free, and a preserved wall cabinet must
      # never lose its id to one of them.
      reserve_manual_wall_ids!(current, manual_wall_runs, used_ids)
      wall_notes = []
      rebuilt_modules = []
      rebuilt_runs = C.deep_copy(current['runs'])

      rebuilt_runs.each do |run|
        base = (run['levels'] || {})['base']
        raise ArgumentError, "Run #{run['id']} has no editable base level." if base.nil?

        original_ids = base['module_ids_start_to_end'] || []
        original_slots = original_ids.map { |id| old_modules[id] }.compact
        slots = overrides.key?(run['id']) ? overrides[run['id']] : original_slots
        slots = preserve_planner_residual_buffers(slots, original_slots)
        slots = preserve_structural_corner_slots(
          slots, original_slots, structural_corner_modules(current, run['id'])
        )
        raise ArgumentError, "Run #{run['id']} needs at least one cabinet module." if slots.empty?
        assign_mirrored_integrated_fridge_hinges!(slots)

        start_takeoff, end_takeoff = manual_takeoffs(current, run['id'])
        expected_span = Float(run['clear_length_mm']) - start_takeoff - end_takeoff
        slots = rebalance_corner_depth_slots(slots, expected_span) if corner_depth_changed
        base_modules = slots.each_with_index.map do |slot, index|
          id = manual_module_id(slot, run['id'], index, used_ids)
          manual_base_module(slot, id, run['id'], dims)
        end
        actual_span = base_modules.inject(0.0) { |sum, entry| sum + Float(entry['width_mm']) }
        unless (actual_span - expected_span).abs <= 0.001
          raise ArgumentError,
                "Manual lineup on run #{run['id']} must total #{expected_span.round} mm; " \
                "it currently totals #{actual_span.round} mm."
        end

        # manual_module_id may assign fresh ids while a user reorders or
        # inserts a cabinet. The records are already in run order here, so do
        # not ask leg_positions to rediscover them through the old id list.
        positions = leg_positions(run, base_modules, start_takeoff, true)
        reservations = wall_reservations(base_modules, positions)
        evidence = Array((current['room_input'] || {})['openings']).select { |op| op['status'] == 'user_confirmed' }
        input_run = run.merge('id' => run['source_run_id'] || run['id'])
        reservations.concat(LayoutOpenings.reservations_for_run(evidence, input_run, dims))
        wall_start_takeoff, wall_end_takeoff = manual_takeoffs(current, run['id'], 'wall')
        band_start, band_end = corner_wall_planning_band(
          run, current['joins'], wall_start_takeoff,
          Float(run['clear_length_mm']) - wall_end_takeoff, dims
        )
        wall_level = nil
        wall_modules = []
        if run['kind'] == 'wall'
          previous_wall = (run['levels'] || {})['wall'] || {}
          run_policy = (previous_wall['alignment'] || {})['policy'] || policy
          replan_reason = nil
          preserved = manual_wall_runs[run['id'].to_s]
          if preserved
            wall_level, wall_modules, replan_reason = rebase_manual_wall_band(
              run, old_modules, positions, reservations, dims, run_policy,
              band_start, band_end, used_ids
            )
          end
          if preserved && replan_reason.nil?
            wall_notes << "Run #{run['id']} wall band was hand-edited; it was kept and " \
                          'rebased onto the new base seams.'
          else
            wall_level, wall_modules = plan_corner_aware_wall_level(
              run, base_modules, positions, reservations, dims, run_policy, "#{run['id']}W",
              band_start, band_end, corner_wall_records[run['id'].to_s], preferences
            )
            wall_notes << if replan_reason.nil?
                            "Run #{run['id']} wall band reflowed from the new base seams."
                          else
                            "Run #{run['id']} wall band had to be re-planned from the new " \
                            "base seams: #{replan_reason}."
                          end
          end
          wall_modules.each { |entry| used_ids[entry['id']] = true }
        end

        run['levels'] = { 'base' => {
          'cabinet_depth_mm' => dims['cabinet_depth_mm'],
          'module_ids_start_to_end' => base_modules.map { |entry| entry['id'] }
        } }
        run['levels']['wall'] = wall_level unless wall_level.nil?
        rebuilt_modules.concat(base_modules, wall_modules)
      end

      provenance = C.deep_copy(current['provenance'] || {})
      provenance['manual_edit'] = true
      provenance['manual_edit_version'] = 1
      result = C.deep_copy(current)
      result['name'] = manual_name(current)
      result['build_settings'] = settings
      # The surface record repeats this dimension deliberately so downstream
      # worktop consumers can read one self-contained specification. Keep the
      # duplicate synchronized when live construction settings change;
      # LayoutRecipe correctly refuses a recipe whose two thickness claims
      # disagree, which made every manual countertop-thickness edit fail here.
      surfaces = result['surfaces']
      if surfaces.is_a?(Hash) && surfaces['worktop'].is_a?(Hash)
        surfaces['worktop']['thickness_mm'] = dims['worktop_thickness_mm']
      end
      result['provenance'] = provenance
      result['runs'] = rebuilt_runs
      result['modules'] = rebuilt_modules
      result['work_centers'] = work_centers(rebuilt_modules)
      # One blanket sentence used to claim every wall band had been reflowed.
      # That is now false for a run whose band the user owns, and an assumption
      # that misreports what was rebuilt is worse than none: it is the line a
      # person reads to decide whether their wall edits survived.
      result['assumptions'] = ((current['assumptions'] || []) +
                               ['Base lineup manually edited.'] + wall_notes).uniq
      LayoutRecipe.normalize(result)
    end

    # =========================================================================
    # Hand-arranged lineups
    # =========================================================================

    # Cabinets the person rearranged with SketchUp's Move tool, made into a
    # valid recipe. `base` is a valid recipe; `live` is the same recipe with
    # one or more levels reordered to where the cabinets now stand
    # (LayoutBuilder.live_ordered_recipe). The hand arrangement replaces the
    # base lineup — it is never reverted to the old order, and no cabinet is
    # left offset from the lineup it is rebuilt into. The first of these that
    # validates wins:
    #
    #   1. the live order exactly as it stands;
    #   2. the same order with the facts it changed restated — wall-to-base
    #      seam alignment is a measurement, not a choice — and, exactly like
    #      Switch With Left/Right Cabinet, a sink the person put beside a
    #      cooking centre recorded as a waiver instead of refused;
    #   3. the base lineup reflowed through reflow_manual, which re-plans the
    #      wall band around the new base seams (a tall unit moved along the
    #      run). A wall band the person also rearranged is kept and rebased
    #      where it still fits.
    #
    # Raises ArgumentError naming the rule when none of them can hold the
    # arrangement, so the caller refuses the edit rather than rebuilding
    # either the old layout or a corrupt mix of the two.
    def adopt_live_order(base, live)
      begin
        return LayoutRecipe.parse(C.deep_copy(live))
      rescue ArgumentError => e
        LayoutPlanner.report_rescue('layout_planner.rb:678', $!)
        reason = e.message
      end

      changed = changed_level_run_ids(base, live, 'base')
      restated = C.deep_copy(live)
      waived = waive_hand_sink_cooking_separators!(restated, changed)
      restate_wall_alignment!(restated)
      begin
        return LayoutRecipe.parse(restated)
      rescue ArgumentError => e
        LayoutPlanner.report_rescue('layout_planner.rb:688', $!)
        reason = e.message
      end
      raise ArgumentError, reason if changed.empty?

      hand_reflow(base, live, changed, waived)
    end

    # Ids of the runs whose `level` lineup differs between the two recipes.
    def changed_level_run_ids(before, after, level)
      old_orders = level_orders(before, level)
      level_orders(after, level).each_with_object([]) do |(run_id, ids), result|
        result << run_id if old_orders.key?(run_id) && old_orders[run_id] != ids
      end
    end

    def level_orders(recipe, level)
      Array(C.value_of(recipe, 'runs')).each_with_object({}) do |run, result|
        levels = run.is_a?(Hash) ? C.value_of(run, 'levels') : nil
        body = levels.is_a?(Hash) ? levels[level] : nil
        ids = body.is_a?(Hash) ? body['module_ids_start_to_end'] : nil
        result[C.value_of(run, 'id').to_s] = ids.map(&:to_s) if ids.is_a?(Array)
      end
    end

    # The person's own arrangement outranks the generator's sink/cooking
    # separation preference, the same rule Switch With Left/Right Cabinet
    # applies. Returns the ids of the runs that needed the waiver.
    def waive_hand_sink_cooking_separators!(recipe, run_ids)
      key = C::SINK_COOKING_SEPARATOR_WAIVER_KEY
      Array(recipe['runs']).each_with_object([]) do |run, waived|
        next unless run.is_a?(Hash) && run_ids.include?(run['id'].to_s)

        violations = C.same_run_sink_cooking_separator_violations(
          [run], Array(recipe['modules'])
        )
        next if violations.empty?

        run[key] = true
        waived << run['id'].to_s
        violation = violations.first
        if KitchenCrafter.respond_to?(:debug?) && KitchenCrafter.debug?
          puts "[Kitchen Crafter] Cabinet order kept as you arranged it: run " \
               "#{violation['run_id']} places sink #{violation['sink_module_id']} beside " \
               "cooking #{violation['cooking_module_id']} with no storage cabinet between them."
        end
      end
    end

    # Re-measure every wall band's seam alignment against the base lineup it
    # now sits over. LayoutRecipe refuses a recorded value the geometry does
    # not produce, and reordering unequal base cabinets moves the seams.
    def restate_wall_alignment!(recipe)
      modules = {}
      Array(recipe['modules']).each do |entry|
        modules[entry['id'].to_s] = entry if entry.is_a?(Hash)
      end
      Array(recipe['runs']).each do |run|
        levels = run.is_a?(Hash) ? run['levels'] : nil
        next unless levels.is_a?(Hash)

        wall = levels['wall']
        base = levels['base']
        next unless wall.is_a?(Hash) && base.is_a?(Hash) && wall['alignment'].is_a?(Hash)

        ids = Array(wall['module_ids_start_to_end']).map(&:to_s)
        next if ids.empty?

        achieved = measured_wall_alignment(recipe, run, modules, base, wall, ids)
        wall['alignment']['achieved'] = achieved if achieved
      end
      recipe
    end

    # 'full' when every wall boundary lands on a base seam or a span end,
    # otherwise 'partial'; nil when the widths do not walk the spans cleanly
    # (the parser then reports the real problem).
    def measured_wall_alignment(recipe, run, modules, base, wall, ids)
      start_takeoff, = manual_takeoffs(recipe, run['id'])
      position = Float(start_takeoff)
      marks = { LayoutRecipe.round_key(position) => true }
      Array(base['module_ids_start_to_end']).each do |id|
        entry = modules[id.to_s]
        return nil unless entry

        position += Float(entry['width_mm'])
        marks[LayoutRecipe.round_key(position)] = true
      end

      boundaries = []
      remaining = ids.dup
      Array(wall['spans_mm']).each do |span|
        finish = Float(span[1])
        position = Float(span[0])
        marks[LayoutRecipe.round_key(position)] = true
        marks[LayoutRecipe.round_key(finish)] = true
        boundaries << position
        while !remaining.empty? && position < finish - 0.001
          entry = modules[remaining.shift]
          return nil unless entry

          position += Float(entry['width_mm'])
          boundaries << position
        end
      end
      return nil unless remaining.empty?

      stray = boundaries.reject { |value| marks[LayoutRecipe.round_key(value)] }
      stray.empty? ? 'full' : 'partial'
    rescue ArgumentError, TypeError
      LayoutPlanner.report_rescue('layout_planner.rb:795', $!)
      nil
    end

    # Step 3 of adopt_live_order: hand the live base lineups to reflow_manual
    # as a manual edit of `base`. A wall band the person rearranged by hand is
    # claimed as theirs, so the reflow rebases it instead of re-planning it.
    def hand_reflow(base, live, changed, waived)
      seed = C.deep_copy(base)
      modules = {}
      Array(seed['modules']).each { |entry| modules[entry['id'].to_s] = entry }
      live_bases = level_orders(live, 'base')
      overrides = {}
      changed.each do |run_id|
        overrides[run_id] = live_bases[run_id].map do |id|
          entry = modules[id]
          raise ArgumentError, "Run #{run_id} lost cabinet #{id} while it was moved." unless entry

          C.deep_copy(entry)
        end
      end
      key = C::SINK_COOKING_SEPARATOR_WAIVER_KEY
      Array(seed['runs']).each do |run|
        run[key] = true if waived.include?(run['id'].to_s)
      end
      claim_hand_wall_orders!(seed, live)
      reflow_manual(seed, overrides, nil)
    end

    # Copy each wall order the person changed by hand into `seed` and mark the
    # band as theirs, but only where the seed still validates with it.
    def claim_hand_wall_orders!(seed, live)
      live_walls = level_orders(live, 'wall')
      changed_level_run_ids(seed, live, 'wall').each do |run_id|
        trial = C.deep_copy(seed)
        run = Array(trial['runs']).detect { |item| item['id'].to_s == run_id }
        next unless run

        run['levels']['wall']['module_ids_start_to_end'] = live_walls[run_id]
        provenance = trial['provenance'] ||= {}
        claimed = Array(provenance['wall_manual_run_ids']).map(&:to_s)
        provenance['wall_manual_run_ids'] = (claimed + [run_id]).uniq
        restate_wall_alignment!(trial)
        begin
          LayoutRecipe.parse(C.deep_copy(trial))
        rescue ArgumentError
          LayoutPlanner.report_rescue('layout_planner.rb:840', $!)
          next
        end
        seed.replace(trial)
      end
      seed
    end

    # =========================================================================
    # User-owned wall bands
    # =========================================================================

    # Which runs' wall bands the person has taken ownership of, as a set.
    #
    # The marker lives on `provenance` and nowhere else. LayoutRecipe.normalize
    # copies provenance through verbatim, while normalize_level rebuilds a wall
    # level body from a fixed key set - a flag parked on the wall level would be
    # silently dropped on the first round trip, and the band would go back to
    # being reflowed without anyone noticing the ownership was lost.
    def manual_wall_run_ids(recipe)
      provenance = C.value_of(recipe, 'provenance') || {}
      raw = provenance['wall_manual_run_ids']
      raw = Array(raw) + recipe['runs'].map { |run| run['id'] } if provenance['kitchen_set_id']
      return {} unless raw.is_a?(Array)

      raw.each_with_object({}) { |id, result| result[id.to_s] = true }
    end

    def reserve_manual_wall_ids!(recipe, manual_wall_runs, used_ids)
      return used_ids if manual_wall_runs.empty?

      (C.value_of(recipe, 'runs') || []).each do |run|
        next unless manual_wall_runs[C.value_of(run, 'id').to_s]

        level = (C.value_of(run, 'levels') || {})['wall']
        next unless level.is_a?(Hash)

        (C.value_of(level, 'module_ids_start_to_end') || []).each do |id|
          used_ids[id.to_s] = true
        end
      end
      used_ids
    end

    # Rebase a hand-edited wall band onto the re-planned base lineup, rather
    # than throwing it away and planning a new one.
    #
    # Returns [wall_level, wall_modules, replan_reason]. A nil reason means the
    # band was preserved; a non-nil one means the caller must plan the band
    # afresh and say so in the assumptions. This never raises: an edit the
    # geometry cannot carry is still an edit the person can fix, and refusing
    # the whole reflow would take their base edits down with it.
    def rebase_manual_wall_band(run, old_modules, positions, reservations, dims, policy,
                                band_start, band_end, used_ids)
      incoming = (run['levels'] || {})['wall']
      # A run with no wall band is a legitimate hand-edited state - the person
      # removed the last wall cabinet. There is nothing to rebase, and planning
      # one here would put back exactly what they deleted.
      return [nil, [], nil] unless incoming.is_a?(Hash)

      ids = (incoming['module_ids_start_to_end'] || []).map(&:to_s)
      preserved = ids.map { |id| old_modules[id] }.compact.map { |entry| C.deep_copy(entry) }
      unless preserved.length == ids.length
        return [nil, [], "run #{run['id']} lists a wall module that is no longer in the recipe"]
      end

      preserved.each { |entry| adopt_preserved_wall_module!(entry, run['id']) }

      merged, spans, dropped = LayoutUpperPlanner.band_spans(reservations, band_start, band_end)
      if spans.empty?
        return [nil, [],
                "the new base lineup leaves run #{run['id']} no wall band to mount cabinets to"]
      end

      ordered, placed = fit_preserved_wall_band(preserved, spans, run, dims, used_ids)
      if ordered.nil?
        return [nil, [],
                "the preserved wall cabinets on run #{run['id']} no longer fit the spans the " \
                'new base lineup leaves']
      end

      [preserved_wall_level(incoming, dims, policy, merged, spans, dropped, ordered, placed,
                            positions),
       ordered, nil]
    end

    # A preserved module keeps the person's width, height, front, and shelves;
    # everything that ties it to the OLD base lineup is dropped.
    def adopt_preserved_wall_module!(entry, run_id)
      entry['run_id'] = run_id
      # A removed wall cabinet reaches us as level `base` - the dialog's filler
      # conversion sets that - and a base module listed in the wall band is a
      # hard refusal. It is listed in the wall band, so it is a wall module.
      entry['level'] = 'wall'
      entry.delete('occupies_levels')
      # manual_module_id renames base modules on every reflow, so a preserved
      # mirror pointer names an id that will not exist a moment from now.
      # The pointer is optional metadata; a dangling one is a refusal.
      entry['mirrors_base_module_id'] = nil
      entry
    end

    # Lays the preserved cabinets into the new spans exactly the way
    # LayoutRecipe.walk_wall_spans! will, and absorbs the difference in
    # `front: 'open'` gap modules - the house convention for wall-band space
    # that builds nothing. Returns [ordered_modules, placements] or nil when the
    # difference cannot be absorbed at all.
    def fit_preserved_wall_band(preserved, spans, run, dims, used_ids)
      epsilon = LayoutUpperPlanner::EPSILON
      room = spans.inject(0.0) { |sum, span| sum + (Float(span[1]) - Float(span[0])) }
      total = preserved.inject(0.0) { |sum, entry| sum + Float(entry['width_mm']) }
      remaining = total - room > epsilon ? shrink_wall_gaps(preserved, total - room) : preserved
      return [nil, nil] if remaining.nil?

      ordered = []
      cursor = 0
      spans.each do |span|
        last = Float(span[1])
        position = Float(span[0])
        taken = []
        while cursor < remaining.length
          width = Float(remaining[cursor]['width_mm'])
          break if position + width > last + epsilon

          taken << remaining[cursor]
          position += width
          cursor += 1
        end

        surplus = last - position
        if surplus > epsilon
          trailing = taken.reverse.detect { |entry| wall_gap?(entry) }
          if trailing.nil?
            taken << wall_gap_module(run, surplus, dims, used_ids)
          else
            trailing['width_mm'] = Float(trailing['width_mm']) + surplus
          end
        end
        ordered.concat(taken)
      end

      # Anything the spans could not swallow would be a module in no span, which
      # LayoutRecipe refuses outright.
      return [nil, nil] if cursor < remaining.length

      [ordered, walk_preserved_placements(ordered, spans)]
    end

    # A wall gap is space, not a part: kind `filler` with front `open`, which
    # LayoutBuilder skips. A `filler` front would hang a bare panel in mid-air.
    def wall_gap?(entry)
      entry['kind'] == 'filler' && entry['front'] == 'open'
    end

    def wall_gap_module(run, width, dims, used_ids)
      serial = 1
      serial += 1 while used_ids["#{run['id']}WG#{serial}"]
      id = "#{run['id']}WG#{serial}"
      used_ids[id] = true
      {
        'id' => id, 'run_id' => run['id'], 'level' => 'wall', 'kind' => 'filler',
        'front' => 'open', 'width_mm' => width,
        'height_mm' => dims['wall_cabinet_height_mm'],
        'depth_mm' => dims['wall_cabinet_depth_mm'],
        'drawers' => 0, 'shelves' => 0, 'mirrors_base_module_id' => nil
      }
    end

    # The band is now wider than the space left for it. Take the difference out
    # of the gaps, widest first, so one big hole closes before several small
    # ones are nibbled away, and drop any gap eaten to nothing. A real cabinet
    # is never trimmed here - silently narrowing a part the person placed is the
    # kind of change that only shows up in the cut list.
    def shrink_wall_gaps(preserved, needed)
      epsilon = LayoutUpperPlanner::EPSILON
      preserved.select { |entry| wall_gap?(entry) }
               .sort_by { |entry| -Float(entry['width_mm']) }
               .each do |entry|
        break if needed <= epsilon

        take = [Float(entry['width_mm']), needed].min
        entry['width_mm'] = Float(entry['width_mm']) - take
        needed -= take
      end
      return nil if needed > epsilon

      preserved.reject { |entry| wall_gap?(entry) && Float(entry['width_mm']) <= epsilon }
    end

    # Where each module actually lands once the widths are settled. This is the
    # same walk LayoutRecipe uses to measure `alignment.achieved`, so the value
    # this band records and the value the parser recomputes cannot disagree.
    def walk_preserved_placements(ordered, spans)
      epsilon = LayoutUpperPlanner::EPSILON
      placed = []
      cursor = 0
      spans.each do |span|
        position = Float(span[0])
        last = Float(span[1])
        while cursor < ordered.length && position < last - epsilon
          width = Float(ordered[cursor]['width_mm'])
          placed << [ordered[cursor], { 'interval_mm' => [position, position + width] }]
          position += width
          cursor += 1
        end
      end
      placed
    end

    def preserved_wall_level(incoming, dims, policy, merged, spans, dropped, ordered, placed,
                             positions)
      exceptions = dropped.map do |span|
        { 'code' => 'MIN_UPPER_WIDTH', 'interval_mm' => span, 'resolution' => 'left_open' }
      end
      merged.each { |item| exceptions.concat(LayoutUpperPlanner.reservation_exceptions(item)) }
      placed.each do |entry, cut|
        next if wall_gap?(entry) || LayoutUpperPlanner.supported_wall_width?(Float(entry['width_mm']))

        exceptions << { 'code' => 'NO_CATALOG_WIDTH', 'interval_mm' => cut['interval_mm'],
                        'resolution' => 'custom_width' }
      end

      {
        'cabinet_depth_mm' => incoming['cabinet_depth_mm'] || dims['wall_cabinet_depth_mm'],
        'mount_height_mm' => incoming['mount_height_mm'] || dims['wall_mount_height_mm'],
        'reservations' => merged,
        'spans_mm' => spans,
        'module_ids_start_to_end' => ordered.map { |entry| entry['id'] },
        'alignment' => {
          'policy' => policy,
          # A hand-edited band is legitimately `partial` or `none`. `achieved`
          # is a measurement, not an intention, and LayoutRecipe recomputes it -
          # so it is restated from the geometry that was actually produced.
          'achieved' => LayoutUpperPlanner.achieved_for(
            placed, LayoutUpperPlanner.seam_positions(positions), spans
          ),
          'exceptions' => exceptions
        }
      }
    end

    # Un-brick a recipe whose wall band contains a module the dialog demoted.
    # Removing a wall cabinet used to convert it to a base-level filler while
    # leaving it listed in the wall band, which LayoutRecipe refuses twice over:
    # once for the mirror pointer it still carried, once for the band it no
    # longer belongs to. That recipe is saved in the model, so the refusal is
    # sticky - every replan re-sends the same broken module. Repair the input
    # before the gate; the gate itself stays strict.
    def repair_wall_band_levels!(recipe)
      return recipe unless recipe.is_a?(Hash)

      modules = C.value_of(recipe, 'modules')
      return recipe unless modules.is_a?(Array)

      module_index = {}
      modules.each { |entry| module_index[C.value_of(entry, 'id').to_s] = entry if entry.is_a?(Hash) }

      (C.value_of(recipe, 'runs') || []).each do |run|
        level = (C.value_of(run, 'levels') || {})['wall']
        next unless level.is_a?(Hash)

        (C.value_of(level, 'module_ids_start_to_end') || []).each do |id|
          entry = module_index[id.to_s]
          next if entry.nil? || C.value_of(entry, 'level').to_s == 'wall'

          entry['level'] = 'wall'
          # The pointer belonged to the module's previous life; a base module's
          # mirror target is meaningless and a stale one dangles.
          entry['mirrors_base_module_id'] = nil
          entry.delete('occupies_levels')
        end
      end

      recipe
    end

    # A corner join owns a real Corner module. That relationship is stronger
    # than the editable cabinet list: the row can be renamed or removed by an
    # old dialog, but the physical join must still have its catalog blind base
    # (or the legacy square carousel for a saved older recipe) and matching
    # takeoff. This repair is intentionally applied before and after
    # LayoutRecipe.parse so it also handles a stale payload whose module id is
    # still listed by a run but missing from `modules`.
    def repair_structural_corners!(recipe, build_settings = nil)
      return recipe unless recipe.is_a?(Hash)

      source_settings = build_settings || C.value_of(recipe, 'build_settings')
      settings = resolved_settings(source_settings)
      dims = settings['resolved_dimensions']
      modules = C.value_of(recipe, 'modules')
      return recipe unless modules.is_a?(Array)

      module_index = {}
      modules.each { |entry| module_index[C.value_of(entry, 'id').to_s] = entry if entry.is_a?(Hash) }
      runs = C.value_of(recipe, 'runs') || []
      joins = C.value_of(recipe, 'joins') || []

      joins.each do |join|
        next unless C.value_of(join, 'type').to_s == 'inside_corner'

        base = C.value_of(C.value_of(join, 'levels') || {}, 'base') || {}
        solution = C.value_of(base, 'solution').to_s
        next unless %w[blind_corner corner_cabinet].include?(solution)

        module_id = C.value_of(base, 'module_id').to_s
        owner_run_id = (C.value_of(base, 'owner_run_id') ||
                        (C.value_of(join, 'run_ids') || []).first).to_s
        next if module_id.empty? || owner_run_id.empty?

        base['module_id'] = module_id
        base['owner_run_id'] = owner_run_id

        owner_end = (C.value_of(join, 'run_ends') || {})[owner_run_id].to_s
        blind = solution == 'blind_corner'
        square_entry = module_index[module_id]
        explicit_square = square_entry && C.value_of(square_entry, 'corner_profile').to_s == 'square_base_900_v1'
        # Explicit catalog square profiles are authored assemblies, not the
        # unprofiled historical automatic-corner defect repaired below.
        next if explicit_square
        width = if blind
                  LayoutLPlanner.blind_corner_width(dims)
                else
                  LayoutLPlanner.legacy_corner_side(dims)
                end
        depth = if blind
                  LayoutLPlanner.corner_spec_depth(dims)
                else
                  LayoutLPlanner.legacy_corner_spec_depth(dims)
                end
        kind = blind ? 'blind_corner' : 'corner'
        front = blind ? 'blind' : 'door'
        handedness = blind ? LayoutLPlanner.corner_hinge(owner_end) : nil

        if blind
          takeoffs = C.value_of(base, 'takeoff_mm')
          takeoffs = base['takeoff_mm'] = {} unless takeoffs.is_a?(Hash)
          (C.value_of(join, 'run_ids') || []).each do |run_id|
            takeoffs[run_id.to_s] = run_id.to_s == owner_run_id ? 0.0 : LayoutLPlanner.corner_takeoff(dims)
          end
          base['corner_body_depth_mm'] = LayoutLPlanner.corner_spec_depth(dims)
          base['corner_projection_mm'] = LayoutLPlanner.corner_takeoff(dims)
          base['corner_clearance_mm'] = LayoutLPlanner::CORNER_CLEARANCE_MM
        end
        wall_level = C.value_of(C.value_of(join, 'levels') || {}, 'wall')
        wall_level = join['levels']['wall'] = {} unless wall_level.is_a?(Hash)
        shared_wall = module_index[C.value_of(wall_level, 'module_id').to_s]
        unless shared_wall && C.value_of(shared_wall, 'corner_profile').to_s == 'square_wall_600_v1'
          wall_takeoffs = C.value_of(wall_level, 'takeoff_mm')
          wall_takeoffs = wall_level['takeoff_mm'] = {} unless wall_takeoffs.is_a?(Hash)
          wall_level['solution'] = 'blind_corner'
          wall_level['owner_run_id'] = owner_run_id
          wall_level['module_id'] = "#{join['id']}W" if C.value_of(wall_level, 'module_id').to_s.empty?
          wall_module_id = C.value_of(wall_level, 'module_id').to_s
          wall_entry = module_index[wall_module_id]
          wall_profile = wall_blind_corner_profile(wall_entry, false)
          wall_side = corner_wall_side_mm(dims, join, wall_profile, wall_entry)
          projection = corner_wall_projection_mm(dims, wall_profile, wall_entry)
          # Owner span and perpendicular projection are separate product datums.
          wall_level['corner_side_mm'] = wall_side
          wall_level['corner_projection_mm'] = projection
          (C.value_of(join, 'run_ids') || []).each do |run_id|
            wall_takeoffs[run_id.to_s] = run_id.to_s == owner_run_id ? 0.0 : projection
          end
        end
        entry = module_index[module_id]
        if entry.nil?
          entry = {
            'id' => module_id,
            'run_id' => owner_run_id,
            'level' => 'base',
            'kind' => kind,
            'front' => front,
            'width_mm' => width,
            'height_mm' => dims['base_height_mm'],
            'depth_mm' => depth,
            'drawers' => 0,
            'shelves' => 0,
            'handedness' => handedness,
            'mirrors_base_module_id' => nil
          }
          modules << entry
          module_index[module_id] = entry
        end

        entry['run_id'] = owner_run_id
        entry['level'] = 'base'
        entry['kind'] = kind
        entry['front'] = front
        entry['width_mm'] = width
        entry['height_mm'] = dims['base_height_mm']
        entry['depth_mm'] = depth
        entry['drawers'] = 0
        entry['shelves'] = blind ? 1 : 0
        entry['handedness'] = handedness
        entry.delete('occupies_levels')

        runs.each do |run|
          level = (C.value_of(run, 'levels') || {})['base']
          next unless level.is_a?(Hash)

          ids = C.value_of(level, 'module_ids_start_to_end') || []
          level['module_ids_start_to_end'] = ids.reject do |candidate|
            candidate.to_s == module_id && C.value_of(run, 'id').to_s != owner_run_id
          end
        end

        owner_run = runs.detect { |run| C.value_of(run, 'id').to_s == owner_run_id }
        next if owner_run.nil?

        owner_level = (C.value_of(owner_run, 'levels') || {})['base']
        next unless owner_level.is_a?(Hash)

        owner_ids = (C.value_of(owner_level, 'module_ids_start_to_end') || []).reject do |candidate|
          candidate.to_s == module_id
        end
        owner_level['module_ids_start_to_end'] = if owner_end == 'start'
                                                   [module_id] + owner_ids
                                                 else
                                                   owner_ids + [module_id]
                                                 end
      end

      corner_wall_records = prepare_corner_wall_modules!(runs, joins, modules, dims, false)
      rebuild_stale_corner_wall_levels!(runs, joins, modules, dims, corner_wall_records)
      recipe
    end

    # Rebuild only legacy wall levels whose old spans cross a structural corner
    # square. A normal current recipe is left untouched, including any manual
    # wall-band ownership; this path is for pre-corner recipes that cannot be
    # made valid by simply appending the new span.
    def rebuild_stale_corner_wall_levels!(runs, joins, modules, dims, records)
      records.each do |run_id, run_records|
        next unless run_records.any? { |record| record['needs_replan'] }

        run = runs.detect { |entry| entry['id'].to_s == run_id.to_s }
        next if run.nil?

        wall = ((run['levels'] || {})['wall'] || {})
        old_ids = Array(wall['module_ids_start_to_end']).map(&:to_s)
        modules.delete_if do |entry|
          entry['level'].to_s == 'wall' && old_ids.include?(entry['id'].to_s)
        end

        start_takeoff, end_takeoff = corner_wall_takeoff_bounds(run, joins)
        base_takeoff = base_takeoff_for(run, joins)
        positions = leg_positions(run, modules, base_takeoff)
        reservations = wall_reservations(modules, positions)
        policy = C.value_of((wall['alignment'] || {}), 'policy').to_s
        policy = 'mirror_base_seams' unless C::ALIGNMENT_POLICIES.include?(policy)
        band_start, band_end = corner_wall_planning_band(
          run, joins, start_takeoff, Float(run['clear_length_mm']) - end_takeoff, dims
        )
        level, new_modules = plan_corner_aware_wall_level(
          run, modules, positions, reservations, dims, policy, "#{run['id']}W",
          band_start, band_end, run_records
        )
        next if level.nil?

        run['levels'] ||= {}
        run['levels']['wall'] = level
        append_unique_modules!(modules, new_modules)
      end
      records
    end

    def corner_wall_takeoff_bounds(run, joins)
      start_takeoff = 0.0
      end_takeoff = 0.0
      (joins || []).each do |join|
        next unless (join['run_ids'] || []).map(&:to_s).include?(run['id'].to_s)

        wall = ((join['levels'] || {})['wall'] || {})
        value = (wall['takeoff_mm'] || {})[run['id'].to_s]
        next if value.nil?

        amount = Float(value)
        case (join['run_ends'] || {})[run['id'].to_s].to_s
        when 'start' then start_takeoff = [start_takeoff, amount].max
        when 'end' then end_takeoff = [end_takeoff, amount].max
        when 'both'
          start_takeoff = [start_takeoff, amount].max
          end_takeoff = [end_takeoff, amount].max
        end
      end
      [start_takeoff, end_takeoff]
    end

    def structural_corner_modules(recipe, run_id)
      modules = {}
      module_index = {}
      (C.value_of(recipe, 'modules') || []).each do |entry|
        module_index[C.value_of(entry, 'id').to_s] = entry if entry.is_a?(Hash)
      end

      (C.value_of(recipe, 'joins') || []).each do |join|
        next unless C.value_of(join, 'type').to_s == 'inside_corner'

        base = C.value_of(C.value_of(join, 'levels') || {}, 'base') || {}
        next unless %w[blind_corner corner_cabinet].include?(C.value_of(base, 'solution').to_s)
        next unless C.value_of(base, 'owner_run_id').to_s == run_id.to_s

        id = C.value_of(base, 'module_id').to_s
        modules[id] = module_index[id] unless id.empty? || module_index[id].nil?
      end
      modules
    end

    # Keep a structural corner at the same end of its run even if an old
    # client moved it or dropped it from `manual_runs`. Other cabinets retain
    # the user's order and edits.
    def preserve_structural_corner_slots(slots, original_slots, structural)
      return slots unless structural.is_a?(Hash) && !structural.empty?

      result = (slots || []).reject do |slot|
        structural.key?(C.value_of(slot, 'id').to_s)
      end
      structural.to_a.sort_by do |id, _entry|
        index = original_slots.index { |slot| C.value_of(slot, 'id').to_s == id }
        index.nil? ? original_slots.length : index
      end.each do |id, entry|
        original_index = original_slots.index { |slot| C.value_of(slot, 'id').to_s == id }
        # An old numeric slot stops describing the corner's endpoint when a
        # manual edit inserts or removes ordinary modules. Keep structural
        # corners pinned to the same end of the run, so an appended cabinet
        # cannot be placed beyond a blind corner and move the join anchor.
        insertion = if original_index == 0
                      0
                    elsif !original_index.nil? && original_index == original_slots.length - 1
                      result.length
                    elsif original_index.nil?
                      result.length
                    else
                      [original_index, result.length].min
                    end
        result.insert(insertion, C.deep_copy(entry))
      end
      result
    end

    # Dialog builds predating planner_residual_buffer_mm send an explicit
    # manual_runs snapshot without that new metadata. Restore it from the
    # authoritative recipe only while the same storage module keeps the same
    # width; a real resize intentionally invalidates the automatic reserve.
    def preserve_planner_residual_buffers(slots, original_slots)
      originals = Array(original_slots).each_with_object({}) do |slot, index|
        index[C.value_of(slot, 'id').to_s] = slot
      end
      Array(slots).map do |slot|
        copy = C.deep_copy(slot)
        next copy unless C.value_of(copy, 'planner_residual_buffer_mm').nil?

        original = originals[C.value_of(copy, 'id').to_s]
        next copy if original.nil?
        reserve = C.value_of(original, 'planner_residual_buffer_mm')
        next copy if reserve.nil?
        next copy unless C.value_of(copy, 'kind').to_s == 'storage'

        current_width = Float(C.value_of(copy, 'width_mm') || C.value_of(copy, 'width'))
        original_width = Float(C.value_of(original, 'width_mm') || C.value_of(original, 'width'))
        copy['planner_residual_buffer_mm'] = reserve if
          (current_width - original_width).abs <= 0.001
        copy
      end
    end

    def manual_run_overrides(raw)
      return {} if raw.nil?

      if raw.is_a?(Hash)
        result = {}
        raw.each_pair do |run_id, slots|
          id = run_id.to_s
          raise ArgumentError, 'Manual Auto lineup has a run with no id.' if id.empty?
          if result.key?(id)
            raise ArgumentError, "Manual Auto lineup has duplicate run #{id.inspect}."
          end
          unless slots.is_a?(Array)
            raise ArgumentError,
                  "Manual Auto lineup for run #{id} must contain an array of modules."
          end
          validate_manual_slots!(slots, id)
          result[id] = slots
        end
        return result
      end

      unless raw.is_a?(Array)
        raise ArgumentError, 'Manual Auto lineup must contain an array of runs.'
      end

      raw.each_with_index.each_with_object({}) do |(entry, index), result|
        unless entry.is_a?(Hash)
          raise ArgumentError,
                "Manual Auto lineup run #{index + 1} must be an object."
        end
        run_id = C.value_of(entry, 'id') || C.value_of(entry, 'run_id')
        run_id = run_id.to_s
        if run_id.empty?
          raise ArgumentError,
                "Manual Auto lineup run #{index + 1} is missing an id."
        end
        if result.key?(run_id)
          raise ArgumentError, "Manual Auto lineup has duplicate run #{run_id.inspect}."
        end

        has_modules = entry.key?('modules') || entry.key?(:modules)
        has_base_modules = entry.key?('base_modules') || entry.key?(:base_modules)
        unless has_modules || has_base_modules
          raise ArgumentError,
                "Manual Auto lineup run #{run_id.inspect} is missing modules."
        end
        slots = has_modules ? C.value_of(entry, 'modules') : C.value_of(entry, 'base_modules')
        unless slots.is_a?(Array)
          raise ArgumentError,
                "Manual Auto lineup for run #{run_id} must contain an array of modules."
        end
        validate_manual_slots!(slots, run_id)
        result[run_id] = slots
      end
    end

    def validate_manual_slots!(slots, run_id)
      slots.each_with_index do |slot, index|
        next if slot.is_a?(Hash)

        raise ArgumentError,
              "Manual Auto lineup run #{run_id} module #{index + 1} must be an object."
      end
      slots
    end

    # A blind base has asymmetric BASE takeoffs but symmetric WALL exclusions:
    # no upper may occupy the return hidden behind the perpendicular run. Older
    # recipes have no wall record, so they fall back to their base takeoff.
    def manual_takeoffs(recipe, run_id, level_name = 'base')
      start_takeoff = 0.0
      end_takeoff = 0.0
      (recipe['joins'] || []).each do |join|
        levels = join['levels'] || {}
        level = levels[level_name]
        level = levels['base'] if level.nil? && level_name.to_s == 'wall'
        next if level.nil?

        takeoff = (level['takeoff_mm'] || {})[run_id]
        next if takeoff.nil?

        case (join['run_ends'] || {})[run_id]
        when 'start' then start_takeoff = [start_takeoff, Float(takeoff)].max
        when 'end' then end_takeoff = [end_takeoff, Float(takeoff)].max
        when 'both'
          value = Float(takeoff)
          start_takeoff = [start_takeoff, value].max
          end_takeoff = [end_takeoff, value].max
        end
      end
      [start_takeoff, end_takeoff]
    end

    # A construction-depth change alters the blind module width on its owner
    # run and the available length on the other. Generated recipes keep either
    # a terminal filler or a planner_residual_buffer_mm on a widened storage
    # cabinet for those residuals, so consume/grow that material first rather
    # than resizing the catalog corner. Keep the historical one-mm rounding
    # allowance and otherwise surface an actionable strict-span error.
    def rebalance_corner_depth_slots(slots, expected_span)
      result = C.deep_copy(slots || [])
      total = result.inject(0.0) do |sum, slot|
        sum + Float(C.value_of(slot, 'width_mm') || C.value_of(slot, 'width'))
      end
      delta = Float(expected_span) - total
      return result if delta.abs <= 0.001

      fillers = result.select { |slot| C.value_of(slot, 'kind').to_s == 'filler' }
      if delta > 0.0
        if fillers.empty?
          corner_at = result.index do |slot|
            %w[corner blind_corner].include?(C.value_of(slot, 'kind').to_s)
          end
          insertion = corner_at.nil? ? result.length : corner_at
          result.insert(insertion, { 'kind' => 'filler', 'front' => 'filler',
                                     'width_mm' => delta, 'drawers' => 0, 'shelves' => 0 })
        else
          filler = fillers.max_by { |slot| Float(C.value_of(slot, 'width_mm') || 0) }
          filler['width_mm'] = Float(C.value_of(filler, 'width_mm') || 0) + delta
        end
        return result
      end

      needed = -delta
      fillers.sort_by { |slot| -Float(C.value_of(slot, 'width_mm') || 0) }.each do |filler|
        width = Float(C.value_of(filler, 'width_mm') || 0)
        consumed = [width, needed].min
        filler['width_mm'] = width - consumed
        needed -= consumed
        break if needed <= 0.001
      end
      if needed > 0.001
        buffers = result.select do |slot|
          Float(C.value_of(slot, 'planner_residual_buffer_mm') || 0.0) > 0.001
        end
        buffers.sort_by do |slot|
          -Float(C.value_of(slot, 'planner_residual_buffer_mm') || 0.0)
        end.each do |slot|
          reserve = Float(C.value_of(slot, 'planner_residual_buffer_mm') || 0.0)
          consumed = [reserve, needed].min
          slot['width_mm'] = Float(C.value_of(slot, 'width_mm')) - consumed
          reserve -= consumed
          needed -= consumed
          if reserve <= 0.001
            slot.delete('planner_residual_buffer_mm')
          else
            slot['planner_residual_buffer_mm'] = reserve
          end
          break if needed <= 0.001
        end
      end
      if needed <= 1.001 && needed > 0.001
        # The historical one-millimetre allowance belongs only to flexible
        # storage. Fixed work-centre envelopes must never be shaved merely
        # because an appliance happens to be nearest the changed corner.
        neighbour = result.reverse.detect do |slot|
          kind = C.value_of(slot, 'kind').to_s
          kind == 'storage' &&
            Float(C.value_of(slot, 'width_mm') || 0) - needed >= 50.0
        end
        unless neighbour.nil?
          neighbour['width_mm'] = Float(C.value_of(neighbour, 'width_mm')) - needed
          needed = 0.0
        end
      end
      result.reject { |slot| C.value_of(slot, 'kind').to_s == 'filler' &&
                             Float(C.value_of(slot, 'width_mm') || 0) <= 0.001 }
    end

    def manual_module_id(slot, run_id, index, used_ids)
      proposed = C.value_of(slot, 'id').to_s.strip
      proposed = "#{run_id}M#{index + 1}" if proposed.empty?
      proposed = "#{run_id}M#{index + 1}" if proposed.start_with?("#{run_id}W")
      id = proposed
      suffix = 2
      while used_ids[id]
        id = "#{proposed}-#{suffix}"
        suffix += 1
      end
      used_ids[id] = true
      id
    end

    # Copy a manual slot's own height and depth onto the rebuilt module. Absent
    # or non-positive values leave the band default in place, so an older client
    # that omits them keeps working exactly as before.
    def manual_size(entry, slot)
      %w[height_mm depth_mm].each do |field|
        value = C.value_of(slot, field)
        next if value.nil?
        if value.is_a?(String)
          next if value.strip.empty?
        elsif !value.is_a?(Numeric)
          raise ArgumentError,
                "Manual module #{entry['id']} #{field} must be numeric."
        end

        begin
          number = Float(value)
        rescue ArgumentError, TypeError, RangeError
          raise ArgumentError,
                "Manual module #{entry['id']} #{field} must be numeric."
        end
        raise ArgumentError,
              "Manual module #{entry['id']} #{field} must be finite." unless number.finite?
        if number <= 0
          raise ArgumentError,
                "Manual module #{entry['id']} #{field} must be positive."
        end
        entry[field] = number
      end
      entry
    end

    def manual_base_module(slot, id, run_id, dims)
      front = C.value_of(slot, 'front').to_s
      fixed_fridge = %w[
        freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595
      ].include?(front)
      fixed_fridge_spec = C.fixed_fridge_spec_for_front(front)
      fixed_cooker = front == 'freestanding_cooker_600'
      fixed_washing_machine =
        front == 'freestanding_washing_machine_600'
      fixed_wall_hood = front == 'wall_mounted_hood_598'
      fixed_bar_fridge = front == 'under_counter_fridge'
      fixed_waste = front == 'pullout_waste_sorting_600'
      fixed_under_sink_waste = front == 'under_sink_waste_sorting_600'
      # Context-menu/card payloads from older dialogs could retain the replaced
      # cabinet's base/storage metadata. The product front is unambiguous, so
      # canonicalize its planning role before validating kind and level.
      kind = if fixed_fridge
               'refrigeration'
             elsif fixed_cooker
               'oven'
             elsif fixed_washing_machine
               'laundry'
             elsif fixed_wall_hood
               'hood'
             elsif fixed_bar_fridge
               'refrigeration'
             elsif fixed_waste
               'waste'
             elsif fixed_under_sink_waste
               'sink'
             else
               C.value_of(slot, 'kind').to_s
             end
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
                        elsif fixed_waste || fixed_under_sink_waste
                          'base'
                        else
                          C.value_of(slot, 'level').to_s
                        end
      # Integrated refrigeration is a tall housing even when an older dialog
      # omitted (or accidentally demoted) the level field.  build_module also
      # derives this from the refrigerator catalog, but the explicit level
      # assignment below must not overwrite that invariant with the generic
      # base fallback.
      requested_level = 'tall' if kind == 'refrigeration' && !fixed_bar_fridge
      requested_level = 'base' unless %w[base tall].include?(requested_level)
      raise ArgumentError, "Unknown manual module kind #{kind.inspect}." unless kind.empty? || C::KINDS.include?(kind)
      raise ArgumentError, "Unknown manual module front #{front.inspect}." unless front.empty? || C::FRONTS.include?(front)
      kind = 'storage' unless C::KINDS.include?(kind) &&
                              C::LEVELS_BY_KIND[kind].include?(requested_level)
      width = C.value_of(slot, 'width_mm') || C.value_of(slot, 'width')
      begin
        width = Float(width)
      rescue ArgumentError, TypeError, RangeError
        raise ArgumentError,
              "Manual module #{id} needs a finite positive width."
      end
      raise ArgumentError,
            "Manual module #{id} needs a finite positive width." unless
        width.finite? && width > 0
      width = 600.0 if fixed_waste || fixed_under_sink_waste ||
                       fixed_cooker || fixed_washing_machine ||
                       fixed_wall_hood || fixed_bar_fridge

      entry = build_module(id, { 'kind' => kind, 'width' => width }, dims)
      entry['run_id'] = run_id
      %w[blind_profile product_model].each do |key|
        value = C.value_of(slot, key)
        entry[key] = value unless value.nil?
      end
      overhead = C.value_of(slot, 'overhead_storage')
      entry['overhead_storage'] = C.deep_copy(overhead) if overhead.is_a?(Hash)
      # Rename/lock/hide are organization metadata, not planner inputs, but a
      # manual reflow still rebuilds every base module. Copy the canonical
      # values here so that changing a run length or a neighbouring cabinet
      # does not silently undo a viewer command.
      label = C.value_of(slot, 'label')
      unless label.nil?
        label = label.to_s.strip
        if label.length > 80
          raise ArgumentError,
                "Manual module #{id} label is too long (maximum 80 characters)."
        end
        entry['label'] = label unless label.empty?
      end
      %w[locked hidden].each do |key|
        value = C.value_of(slot, key)
        unless value.nil? || value == true || value == false
          raise ArgumentError, "Manual module #{id} #{key} must be true or false."
        end
        entry[key] = true if value == true
      end
      # build_module derives a refrigeration entry's level from its catalog
      # model, which is `tall` even for a base-mounted under-counter fridge.
      # The manual slot's canonical level must win before positions and wall
      # reservations are calculated, or a bar fridge would reserve the wall
      # band as if it were a full-height unit.
      entry['level'] = requested_level
      if requested_level == 'tall'
        entry['height_mm'] = dims['tall_height_mm']
        entry['occupies_levels'] = C.tall_occupies_levels.dup
      else
        entry.delete('occupies_levels')
      end
      # A slot states its OWN height and depth. build_module above only knows
      # the band defaults, so without this every manual reflow rebuilt the
      # cabinet at the standard size and a Custom edit to height or depth
      # reverted the moment the planner answered — the viewer showed the edit
      # for one frame and then snapped back.
      manual_size(entry, slot)
      if fixed_fridge
        # Planning width, not appliance width: the fridge is centred in this
        # slot so C::FRIDGE_AIR_GAP_MM of ventilation clearance survives on
        # each side, whether the module arrived from the planner or from a
        # manual swap in the viewer.
        gap = C::FRIDGE_AIR_GAP_MM.to_f
        entry['width_mm'] = fixed_fridge_spec['appliance_width_mm'].to_f + 2.0 * gap
        entry['height_mm'] = fixed_fridge_spec['height_mm'].to_f
        entry['depth_mm'] = fixed_fridge_spec['depth_mm'].to_f
        entry['drawers'] = 0
        entry['shelves'] = 0
        %w[appliance_model fixture_model cooktop_model hood_model waste_model]
          .each { |key| entry.delete(key) }
      end
      if fixed_cooker
        entry['width_mm'] = 600.0
        entry['height_mm'] = 900.0
        entry['depth_mm'] = 600.0
        entry['drawers'] = 0
        entry['shelves'] = 0
        %w[appliance_model fixture_model cooktop_model hood_model waste_model]
          .each { |key| entry.delete(key) }
      end
      if fixed_washing_machine
        entry['width_mm'] = 600.0
        entry['height_mm'] = 850.0
        entry['depth_mm'] = 659.0
        entry['drawers'] = 0
        entry['shelves'] = 0
        %w[appliance_model fixture_model cooktop_model hood_model waste_model]
          .each { |key| entry.delete(key) }
      end
      if fixed_waste || fixed_under_sink_waste
        minimum_height = if fixed_under_sink_waste
                           [710.0,
                            dims['plinth_height_mm'].to_f + 630.0].max
                         else
                           650.0
                         end
        entry['height_mm'] = [entry['height_mm'].to_f, minimum_height].max
        entry['depth_mm'] = [entry['depth_mm'].to_f, 597.0].max
      end
      if C::FRONTS.include?(front)
        entry['front'] = front
      end
      rows = C.value_of(slot, 'rows')
      if %w[custom display].include?(entry['front'].to_s) && rows.is_a?(Array)
        entry['rows'] = C.deep_copy(rows)
      end
      if kind == 'refrigeration'
        entry['front'] = 'fridge_freezer' unless fixed_fridge || fixed_bar_fridge
      elsif kind == 'oven'
        # `oven_micro` is the Tall family's deliberate two-appliance stack, not
        # an alias for a single oven housing. Manual reflow used to overwrite it
        # with `oven_housing`, so the first resize/move after a Custom edit
        # silently changed the cabinet design. Keep that exact front; invalid or
        # absent oven fronts still fall back to the normal oven housing.
        entry['front'] = 'oven_housing' unless fixed_cooker || front == 'oven_micro'
      elsif kind == 'dishwasher'
        entry['front'] = 'built_in_dishwasher_598'
      elsif kind == 'waste'
        entry['front'] = 'pullout_waste_sorting_600'
      elsif kind == 'sink'
        # A sink base with drawer fronts is a real cabinet, not a mistake:
        # Builder turns the fronts that reach into the bowl zone into fixed
        # false fronts and still builds shallow working boxes below them
        # (SINK_MIN_BOX_H / SINK_BOX_CLEAR). Forcing a door here discarded the
        # lineup the user had already chosen every time the manual set was
        # reflowed — the dialog preserved the drawers and this handed them back.
        entry['front'] = 'door' unless
          %w[door drawers custom under_sink_waste_sorting_600].include?(front)
      elsif kind == 'filler'
        # A filler slot is either a real strip of material or the empty space a
        # removed cabinet left behind. Both are kind `filler`, so the FRONT is
        # what tells them apart - forcing it back to `filler` here rebuilt the
        # panel the user had just deleted.
        entry['front'] = 'filler' unless front == 'open'
      elsif kind == 'blind_corner'
        entry['front'] = 'blind'
      end

      handedness = C.value_of(slot, 'handedness').to_s
      entry['handedness'] = handedness if %w[left right].include?(handedness)
      hinge = C.value_of(slot, 'hinge').to_s
      entry['hinge'] = hinge if %w[left right].include?(hinge)
      doors = C.value_of(slot, 'doors').to_s
      entry['doors'] = doors if %w[auto single double].include?(doors)
      residual_buffer = C.value_of(slot, 'planner_residual_buffer_mm')
      unless residual_buffer.nil?
        residual_buffer = Float(residual_buffer)
        entry['planner_residual_buffer_mm'] = residual_buffer if residual_buffer > 0.001
      end

      drawers = C.value_of(slot, 'drawers')
      shelves = C.value_of(slot, 'shelves')
      opening = C.value_of(slot, 'open')
      unless fixed_fridge || fixed_cooker || fixed_washing_machine ||
             fixed_wall_hood || fixed_bar_fridge || fixed_waste ||
             fixed_under_sink_waste
        entry['drawers'] = strict_storage_count(
          drawers, C::MAX_CABINET_DRAWERS, "Manual module #{id} drawers"
        ) unless drawers.nil?
        entry['shelves'] = strict_storage_count(
          shelves, C::MAX_CABINET_SHELVES, "Manual module #{id} shelves"
        ) unless shelves.nil?
      end
      entry['open'] = opening unless opening.nil?
      entry['drawers'] = 0 unless
        %w[drawers pantry].include?(entry['front'].to_s) || kind == 'oven' ||
        waste_sorting_front_for_planner?(entry['front'])
      entry['drawers'] = 2 if entry['front'] == 'pullout_waste_sorting_600'
      entry['drawers'] = 1 if entry['front'] == 'under_sink_waste_sorting_600' ||
                               entry['blind_profile'] == LayoutRecipe::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE
      entry['shelves'] = 0 if %w[refrigeration oven dishwasher laundry waste filler].include?(kind) ||
                                entry['front'] == 'under_sink_waste_sorting_600'

      # Drawer proportions are part of the cabinet's manufacturing contract,
      # so keep the profile when a manual reflow rebuilds the module. Older
      # recipes omitted it; their ordinary three-drawer storage now receives
      # the current planner default while an explicit equal stack remains
      # unchanged.
      if entry['front'].to_s == 'drawers' && entry['drawers'].to_i == 3
        raw_profile = C.value_of(slot, 'drawer_profile')
        profile = raw_profile.nil? ? LayoutRecipe::DRAWER_PROFILE_25_25_50 :
                                     raw_profile.to_s.strip
        profile = LayoutRecipe::DRAWER_PROFILE_25_25_50 if
          %w[25/25/50 25-25-50].include?(profile)
        unless LayoutRecipe::DRAWER_PROFILES.include?(profile)
          raise ArgumentError,
                "Manual module #{id} has an unknown drawer profile #{profile.inspect}."
        end
        entry['drawer_profile'] = profile
      else
        entry.delete('drawer_profile')
      end
      if kind == 'sink'
        # Keep the bowl the user actually chose. Restating the default here
        # turned every reflow of a double-quartz sink back into the ceramic
        # apron, the same way the front above was turned back into a door.
        fixture = C.value_of(slot, 'fixture_model')
        entry['fixture_model'] = fixture.is_a?(Hash) ? C.deep_copy(fixture)
                                                     : { 'id' => 'apron_ceramic', 'version' => 1 }
      end
      if kind == 'oven' && !fixed_cooker
        if entry['front'] == 'oven_micro'
          # The stack builds its oven and microwave as part of the cabinet
          # family. An appliance_model selects ONE product for oven_housing and
          # is intentionally incompatible with this two-cavity front.
          entry.delete('appliance_model')
        else
          appliance = C.value_of(slot, 'appliance_model')
          entry['appliance_model'] = if appliance.is_a?(Hash)
                                       C.deep_copy(appliance)
                                     else
                                       { 'id' => 'generic_oven_600', 'version' => 1 }
                                     end
        end
      end
      if kind == 'dishwasher'
        entry['appliance_model'] = {
          'id' => 'generic_dishwasher_598', 'version' => 1
        }
      end
      if waste_sorting_front_for_planner?(entry['front'])
        requested_waste = C.value_of(slot, 'waste_model')
        entry['waste_model'] = if requested_waste.is_a?(Hash)
                                 C.deep_copy(requested_waste)
                               elsif entry['front'] == 'under_sink_waste_sorting_600'
                                 { 'id' => 'generic_under_sink_waste_20l', 'version' => 1 }
                               else
                                 { 'id' => 'generic_waste_sorting_40l', 'version' => 1 }
                               end
      end
      cooktop = C.value_of(slot, 'cooktop_model')
      if cooktop.is_a?(Hash) && !fixed_cooker && !fixed_washing_machine
        entry['cooktop_model'] = C.deep_copy(cooktop)
      end
      finishing = C.value_of(slot, 'finishing_parts')
      entry['finishing_parts'] = C.deep_copy(finishing) if finishing.is_a?(Hash)
      entry
    end

    def manual_name(recipe)
      label = (recipe['display_label'] || 'linear').to_s
      case label
      when 'l' then 'Manual L Kitchen'
      when 'galley' then 'Manual Galley Kitchen'
      when 'u' then 'Manual U Kitchen'
      when 'g' then 'Manual G Kitchen'
      else 'Manual Kitchen Layout'
      end
    end

    def waste_sorting_front_for_planner?(front)
      %w[pullout_waste_sorting_600 under_sink_waste_sorting_600]
        .include?(front.to_s)
    end

    def g_request?(runs)
      runs.length == 4 && runs.count { |run| run['kind'] == 'wall' } == 3 &&
        runs.count { |run| run['kind'] == 'peninsula' } == 1
    end

    # The picker can describe a small amount of non-square variation, but the
    # current BASE manufacturing family still uses a square body-depth frame
    # and a square worktop connection. Its neighbour's takeoff is the separate
    # body-depth-plus-clearance projection, just as the wall family keeps body
    # depth and projection separate. Wall corners use the rectangular blind
    # return family, but it still requires a square room corner for placement.
    # Refuse non-square variation at the planning boundary so it can never be
    # silently built as a 90-degree corner.
    def ensure_supported_picked_corners!(request)
      topology = C.value_of(request, 'topology')
      return true unless topology.is_a?(Hash)

      corners = C.value_of(topology, 'corners')
      return true unless corners.is_a?(Array)

      corner = corners.detect { |entry| C.value_of(entry, 'strategy').to_s != 'square' }
      return true if corner.nil?

      angle = C.value_of(corner, 'angle_deg')
      raise ArgumentError,
            "NON_SQUARE_CORNER_UNSUPPORTED: picked corner measures #{angle} degrees; " \
            'the current L/U/G builder supports square corners only.'
    end

    # Milestone 3: two perpendicular wall runs and one corner join. The L
    # planner owns the graph; assembly below is shared with the linear path.
    def generate_l(request, runs, build_settings)
      settings = resolved_settings(build_settings)
      dims = settings['resolved_dimensions']
      runs = picked_wall_front_runs(request, runs, dims)
      seed = C.value_of(request, 'seed') || 1
      policy = C.value_of(request, 'alignment_policy') || 'mirror_base_seams'
      requested_preferences = C.deep_copy(
        C.value_of(request, 'layout_preferences') || {}
      )
      planned_preferences = planning_preferences(request, settings)

      graph = LayoutLPlanner.plan(runs, dims, seed, policy, planned_preferences)
      modules = graph['modules']
      effective_preferences = graph['effective_preferences'] || planned_preferences
      preference_fallbacks = graph['preference_fallbacks'] || []
      provenance = { 'planner_version' => 2, 'request_seed' => seed,
                     'layout_preferences' => C.deep_copy(effective_preferences),
                     'requested_layout_preferences' => C.deep_copy(requested_preferences),
                     'migrated_from' => nil }

      # Keep L on the same multi-run wall-band path as U/G. In addition to
      # avoiding three subtly different upper planners, this is what gives an
      # L the structural L-shaped wall cabinet at its owned corner.
      result = finish_multi(request, settings, dims, policy, graph['runs'], graph['joins'], modules,
                            l_name(graph['runs']), 'l', effective_preferences)
      result['provenance'] = provenance
      result['assumptions'] = LayoutLPlanner.assumptions(preference_fallbacks)
      LayoutRecipe.normalize(result)
    end

    # Two picked runs that never meet are a galley, not an L.
    def disjoint?(runs, request = nil)
      return false unless runs.all? { |run| LayoutLPlanner.picked?(run) }
      return false unless picked_runs_parallel?(runs, request)

      a = [runs[0]['origin_mm'].map { |v| Float(v) }, LayoutLPlanner.endpoint(runs[0])]
      b = [runs[1]['origin_mm'].map { |v| Float(v) }, LayoutLPlanner.endpoint(runs[1])]
      a.product(b).all? do |p, q|
        Math.hypot(q[0] - p[0], q[1] - p[1]) > 150
      end
    end

    def picked_runs_parallel?(runs, request = nil)
      return false unless runs.is_a?(Array) && runs.length == 2

      first = Array(runs[0]['direction']).map { |value| Float(value) }
      second = Array(runs[1]['direction']).map { |value| Float(value) }
      first_len = Math.hypot(first[0], first[1])
      second_len = Math.hypot(second[0], second[1])
      return false if first_len < 0.000001 || second_len < 0.000001

      cosine = ((first[0] * second[0]) + (first[1] * second[1])).abs /
               (first_len * second_len)
      angle = Math.acos([[cosine, 1.0].min, -1.0].max) * 180.0 / Math::PI
      raw = request.is_a?(Hash) ? C.value_of(request, 'pick_tolerances') : nil
      tolerance = C.normalize_pick_tolerances(raw)['parallel_tolerance_deg'].to_f
      angle <= tolerance
    rescue StandardError => e
      KitchenCrafter.log_error('layout_planner parallel check', e)
      false
    end

    # Milestone 9: galley - two disjoint parallel runs, no joins. The wet wall
    # takes the refrigerator and sink, the hot wall the cooking center
    # (map GAL_WET_HOT_SPLIT).
    def generate_galley(request, runs, build_settings)
      settings = resolved_settings(build_settings)
      dims = settings['resolved_dimensions']
      runs = picked_wall_front_runs(request, runs, dims)
      seed = C.value_of(request, 'seed') || 1
      policy = C.value_of(request, 'alignment_policy') || 'mirror_base_seams'
      random = Random.new(Integer(seed))
      preferences = planning_preferences(request, settings)
      fridge_width = Float(fridge_spec(preferences)['width_mm'])
      cleanup = cleanup_slots(preferences, true)

      # Ruby does not promise a stable sort. Keep equal-length picked walls
      # attached to their source ids, then deliberately offer a second wet/hot
      # assignment only when both assignments are physically buildable.
      wet, hot = galley_run_roles(runs, preferences, seed, policy)
      wet_usable = Float(wet['clear_length_mm']) - fridge_width -
                   cleanup_width(preferences)
      if wet_usable < 0
        raise ArgumentError,
              'The selected galley cleanup wall cannot hold the refrigerator ' \
              'and complete sink/dishwasher package.'
      end

      requested_sink_gap = preferences['sink_gap'].to_s == 'one_cabinet'
      sink_spacer = if requested_sink_gap
                      preferred_fridge_sink_separator(wet_usable, policy)
                    end
      # The requested gap is one semantic cabinet, not part of the residual
      # storage partition. Once its highest-ranked buildable width is fixed,
      # only the terminal storage may vary with the seed.
      terminal_width = wet_usable - (sink_spacer || 0)
      terminal_slots = refrigerator_terminal_slots(
        terminal_width, random, policy
      )

      wet_slots = fridge_slots(preferences)
      wet_slots << storage_slot(sink_spacer) unless sink_spacer.nil?
      wet_slots.concat(cleanup)
      wet_slots.concat(terminal_slots)
      wet_slots.reverse! if preferences['fridge_side'] == 'right'
      assign_mirrored_integrated_fridge_hinges!(wet_slots)
      hot_slots = [oven_slot]
      hot_usable = Float(hot['clear_length_mm']) - OVEN_WIDTH_MM
      raise ArgumentError, 'The shorter galley wall cannot hold a cooking center.' if hot_usable < 0

      hot_slots.concat(partition_slots(hot_usable, random, policy))
      total_wall_length = [wet, hot].inject(0.0) do |sum, run|
        sum + Float(run['clear_length_mm'])
      end
      promote_optional_tall_in_groups!([wet_slots, hot_slots], total_wall_length,
                                        dims, preferences)

      graph_runs = [galley_run('A', wet, wet_slots, dims),
                    galley_run('B', hot, hot_slots, dims)]
      modules = graph_runs.flat_map { |run| run.delete('_modules') }

      effective_preferences = C.deep_copy(preferences)
      preference_fallbacks = []
      if requested_sink_gap && sink_spacer.nil?
        effective_preferences['sink_gap'] = 'adjacent'
        preference_fallbacks << galley_spacing_fallback
      end

      finish_multi(request, settings, dims, policy, graph_runs, [], modules,
                   "Galley Kitchen #{wet['clear_length_mm'].round} + #{hot['clear_length_mm'].round}",
                   'galley', effective_preferences, preference_fallbacks)
    end

    def galley_run_roles(runs, preferences, seed, policy)
      ordered = runs.sort_by { |run| [-Float(run['clear_length_mm']), run['id'].to_s] }
      return ordered unless ordered.length == 2
      return ordered unless Integer(seed).abs % 3 == 1

      wet, hot = ordered
      fridge_width = Float(fridge_spec(preferences)['width_mm'])
      cleanup_width = Float(self.cleanup_width(preferences))
      alternate_wet_usable = Float(hot['clear_length_mm']) - fridge_width - cleanup_width
      alternate_hot_usable = Float(wet['clear_length_mm']) - OVEN_WIDTH_MM
      # A seeded role exchange must not turn a satisfiable spacing request into
      # a compact fallback merely because the alternate wet wall holds the bare
      # refrigerator and cleanup fixtures.
      return ordered unless alternate_wet_usable >= 0 &&
                            fillable?(alternate_wet_usable, policy) &&
                            alternate_hot_usable >= 0 &&
                            fillable?(alternate_hot_usable, policy)

      if preferences['sink_gap'].to_s == 'one_cabinet'
        current_width = galley_sink_gap_width(wet, preferences, policy)
        alternate_width = galley_sink_gap_width(hot, preferences, policy)
        return ordered if alternate_width.nil?

        current_rank = FRIDGE_SINK_SEPARATOR_WIDTHS.index(current_width)
        alternate_rank = FRIDGE_SINK_SEPARATOR_WIDTHS.index(alternate_width)
        return ordered if !current_rank.nil? && alternate_rank > current_rank
      end

      [hot, wet]
    end

    def galley_sink_gap_width(run, preferences, policy)
      return nil unless preferences['sink_gap'].to_s == 'one_cabinet'

      usable = Float(run['clear_length_mm']) -
               Float(fridge_spec(preferences)['width_mm']) -
               Float(cleanup_width(preferences))
      return nil if usable < 0

      preferred_fridge_sink_separator(usable, policy)
    end

    def preferred_fridge_sink_separator(amount, policy)
      FRIDGE_SINK_SEPARATOR_WIDTHS.each do |width|
        terminal = Float(amount) - width
        next if terminal < -0.001
        next unless compact_terminal_fillable?(terminal, policy, true)

        return width
      end
      nil
    end

    def galley_run(id, run, slots, dims)
      modules = slots.each_with_index.map do |slot, index|
        entry = build_module("#{id}#{index + 1}", slot, dims)
        entry['run_id'] = id
        entry
      end
      {
        'id' => id, 'kind' => 'wall', 'source_run_id' => run['id'],
        'origin_mm' => run['origin_mm'].map { |v| Float(v) },
        'direction' => run['direction'].map { |v| Float(v) },
        'room_facing_normal' => run['room_facing_normal'].map { |v| Float(v) },
        'clear_length_mm' => Float(run['clear_length_mm']),
        'levels' => { 'base' => { 'cabinet_depth_mm' => dims['cabinet_depth_mm'],
                                  'module_ids_start_to_end' => modules.map { |e| e['id'] } } },
        '_takeoff_start_mm' => 0.0, '_takeoff_end_mm' => 0.0,
        '_modules' => modules
      }
    end

    # Milestone 9: U - three connected runs, two corner joins. The back run
    # carries a corner at BOTH ends, which is the double-takeoff constraint of
    # map 5.9.2; a back too short for both corners is refused, not shrunk.
    def generate_u(request, runs, build_settings, allow_role_variants = true,
                   enforce_work_zone_spacing = true)
      unless runs.all? { |run| LayoutLPlanner.picked?(run) }
        raise ArgumentError,
              'A U-shaped kitchen needs three picked lines; draw the three walls and select them.'
      end

      settings = resolved_settings(build_settings)
      dims = settings['resolved_dimensions']
      seed = C.value_of(request, 'seed') || 1
      policy = C.value_of(request, 'alignment_policy') || 'mirror_base_seams'
      random = Random.new(Integer(seed))
      # Fitting the selected arm around the shared physical square still uses
      # the ordinary cabinet depth. The back run's declared takeoff is the
      # separate blind-corner projection, which includes the 50 mm door zone.
      fit_depth = Float(dims['cabinet_depth_mm'])
      takeoff = LayoutLPlanner.corner_takeoff(dims)

      source_back, source_arms = u_back_and_arms(runs)
      if source_back.nil?
        raise ArgumentError,
              'These three lines do not form a U; the middle wall must touch both others.'
      end
      verify_picked_u_corners!(source_back, source_arms) if
        runs.all? { |run| LayoutLPlanner.picked?(run) }

      front_runs = picked_wall_front_runs(request, runs, dims)
      fronts = front_runs.each_with_object({}) do |run, index|
        index[run['id'].to_s] = run
      end
      back = fronts[source_back['id'].to_s]
      arms = source_arms.map { |arm| fronts[arm['id'].to_s] }
      arms = arms.map do |arm|
        fitted = LayoutLPlanner.fitted_inside_corner(back, arm, fit_depth)
        adjusted = C.deep_copy(arm)
        adjusted['origin_mm'] = fitted[:secondary_origin]
        adjusted['_corner_end'] = fitted[:secondary_corner_end]
        adjusted
      end

      back_usable = Float(back['clear_length_mm']) - (2 * takeoff)
      severity, code, = C.double_takeoff_verdict(back['clear_length_mm'], takeoff, takeoff,
                                                 C::SMALLEST_WIDTH_BY_LEVEL['base'])
      if severity == 'error'
        raise ArgumentError,
              "#{code}: the middle wall is #{back['clear_length_mm'].round} mm, but two " \
              "#{takeoff.round} mm blind-corner projections leave #{back_usable.round} mm - " \
              'nothing fits between them.'
      end

      # U_ONE_CENTER_PER_LEG: cold on one arm, wet on the back, hot on the other.
      # Equal-length arms need a deterministic tie-breaker. The source id is
      # also what picked G/tee topology refers to, so losing it here can move a
      # peninsula attachment to the other arm.
      preferences = planning_preferences(request, settings)
      cold_arm, hot_arm = if allow_role_variants
                            u_variant_arm_roles(arms, dims, preferences, seed, policy,
                                                enforce_work_zone_spacing)
                          else
                            arms.sort_by { |run| [-Float(run['clear_length_mm']), run['id'].to_s] }
                          end
      cold_arm['_corner_end'] ||= detect_corner_end(cold_arm, back)
      hot_arm['_corner_end'] ||= detect_corner_end(hot_arm, back)
      cold_slots = u_arm_slots(cold_arm, dims, random, policy,
                               fridge_slots(preferences), enforce_work_zone_spacing)
      assign_mirrored_integrated_fridge_hinges!(cold_slots)
      hot_slots = u_arm_slots(hot_arm, dims, random, policy, [oven_slot],
                              enforce_work_zone_spacing)
      cleanup = cleanup_slots(preferences, false)
      sink_usable = back_usable - cleanup_width(preferences)
      if sink_usable < 0
        raise ArgumentError,
              "The U-shaped back wall is #{back['clear_length_mm'].round} mm; " \
              "two #{takeoff.round} mm blind-corner projections leave #{back_usable.round} mm, " \
              "which is too short for the #{cleanup_width(preferences).round} mm " \
              'sink cleanup package.'
      end
      back_slots = if enforce_work_zone_spacing
                     u_work_zone_storage_slots(sink_usable, random, policy)
                   else
                     partition_slots(sink_usable, random, policy)
                   end
      unless !enforce_work_zone_spacing || u_real_base_storage?(back_slots)
        raise ArgumentError,
              'U_SINK_COOKING_SEPARATOR_REQUIRED: the U-shaped back wall needs ' \
              'at least one real 200 mm base storage cabinet between the sink and ' \
              'the cooking corner.'
      end
      hot_back_end = u_back_end_for_arm(back, hot_arm)
      back_slots.insert(u_sink_index(back_slots, seed, hot_back_end), *cleanup)

      total_wall_length = [back, cold_arm, hot_arm].inject(0.0) do |sum, run|
        sum + Float(run['clear_length_mm'])
      end
      promote_optional_tall_in_groups!([cold_slots, back_slots, hot_slots],
                                        total_wall_length, dims, preferences,
                                        [
                                          { 'run_id' => 'A',
                                            'corner_end' => cold_arm['_corner_end'] },
                                          { 'run_id' => 'B', 'corner_end' => 'both' },
                                          { 'run_id' => 'C',
                                            'corner_end' => hot_arm['_corner_end'] }
                                        ])
      assert_u_work_zone_spacing!(back_slots, hot_slots, hot_back_end) if
        enforce_work_zone_spacing

      # The two arms OWN their wall corner cabinets, so their wall bands stop
      # short by the cabinet's width. The back run is the neighbour at both
      # ends and gives up the base blind-corner projection at each end.
      graph_runs = [
        u_run('A', cold_arm, cold_slots, dims, back, WALL_CORNER_WIDTH_MM),
        u_run('B', back, back_slots, dims, nil, WALL_CORNER_PROJECTION_MM, both_ends: true),
        u_run('C', hot_arm, hot_slots, dims, back, WALL_CORNER_WIDTH_MM)
      ]
      joins = u_joins(graph_runs, takeoff, dims)
      modules = graph_runs.flat_map { |run| run.delete('_modules') }

      finish_multi(request, settings, dims, policy, graph_runs, joins, modules,
                   "U Kitchen #{back['clear_length_mm'].round} back", 'u',
                   preferences)
    end

    # A G is the picked U graph plus one native peninsula run. The U planner is
    # reused for the three wall runs so corner ownership, wall bands, and upper
    # reservations remain identical to a normal U. The peninsula is then added
    # as a fourth base-only run with its own join and finished exposed surfaces.
    def generate_g(request, runs, build_settings)
      settings = resolved_settings(build_settings)
      dims = settings['resolved_dimensions']
      policy = C.value_of(request, 'alignment_policy') || 'mirror_base_seams'
      seed = C.value_of(request, 'seed') || 1
      walls = runs.select { |run| run['kind'] == 'wall' }
      peninsula_input = runs.detect { |run| run['kind'] == 'peninsula' }
      raise ArgumentError, 'A G-shaped kitchen needs three wall runs and one peninsula run.' if peninsula_input.nil?
      unless runs.all? { |run| LayoutLPlanner.picked?(run) }
        raise ArgumentError,
              'A G-shaped kitchen needs picked geometry for all three walls and the peninsula.'
      end

      u_request = C.deep_copy(request)
      u_request['runs'] = C.deep_copy(walls)
      # G attachment metadata names the source arm explicitly. Keep the U
      # role-to-run ids stable here; U by itself may still cycle appliance arms.
      # Build the U core first so a tee that reaches an occupied arm reports
      # its more specific room-fit refusal before the cross-corner work-zone
      # guard. The completed G is checked immediately before normalization.
      u_recipe = generate_u(u_request, u_request['runs'], build_settings, false, false)
      peninsula = build_peninsula_run(peninsula_input, dims, seed, policy)
      attachment = peninsula_attachment(u_recipe['runs'], u_recipe['joins'], peninsula_input,
                                        C.value_of(request, 'topology') || {}, walls)
      anchor_peninsula_to_attachment!(peninsula, attachment)
      reserve_peninsula_tee_opening!(u_recipe, peninsula, attachment, dims)

      peninsula['source_run_id'] = peninsula_input['id']
      u_recipe['display_label'] = 'g'
      u_recipe['name'] = "G Kitchen #{u_recipe['name'].sub(/\AU Kitchen /, '')}"
      u_recipe['runs'] << peninsula
      u_recipe['modules'].concat(peninsula.delete('_modules'))
      u_recipe['joins'] << peninsula_join(attachment)
      u_recipe['surfaces'] = multi_surfaces(dims, u_recipe['joins'])
      u_recipe['assumptions'] = (u_recipe['assumptions'] || []) + [
        { 'code' => 'PENINSULA_DEFAULT_BACK_PANEL', 'source' => 'g_planner_v1' },
        { 'code' => 'PENINSULA_FINISHED_END_PANEL', 'source' => 'g_planner_v1' }
      ]
      begin
        normalized = LayoutRecipe.normalize(u_recipe)
        assert_u_recipe_work_zone_spacing!(
          normalized, attachment['type'].to_s != 'peninsula_tee'
        )
        normalized
      rescue ArgumentError => error
        # Reserving the parent opening prevents the tee from passing through
        # that run, but an over-long peninsula can still reach the opposite U
        # arm. The strict recipe collision check is the authoritative guard;
        # translate that expected room-fit refusal into a useful Configurator
        # instruction instead of exposing internal module ids to the user.
        if attachment['type'].to_s == 'peninsula_tee' &&
           error.message.to_s =~ /Modules .*\bP\d+\b.* overlap physically between runs/
          raise ArgumentError,
                'PENINSULA_TEE_BLOCKED: the peninsula reaches another occupied run; ' \
                'shorten it or move the tee to a clear location.'
        end
        raise
      end
    end

    def build_peninsula_run(input, dims, seed, policy)
      length = Float(input['clear_length_mm'])
      minimum = C::SMALLEST_WIDTH_BY_LEVEL['base']
      unless length >= minimum && length <= MAX_RUN_MM
        raise ArgumentError,
              "Peninsula length must be between #{minimum} and #{MAX_RUN_MM} mm; got #{length.round}."
      end

      random = Random.new(Integer(seed))
      slots = partition_slots(length, random, policy)
      modules = slots.each_with_index.map do |slot, index|
        build_module("P#{index + 1}", slot, dims, 'P')
      end
      {
        'id' => 'P',
        'kind' => 'peninsula',
        'origin_mm' => C.deep_copy(input['origin_mm']),
        'direction' => C.deep_copy(input['direction']),
        'room_facing_normal' => C.deep_copy(input['room_facing_normal']) ||
                                C.normal_for_direction(input['direction'] || [1, 0]),
        'clear_length_mm' => length,
        'back_treatment' => (input['back_treatment'] || 'panel').to_s,
        'exposed_end' => (input['exposed_end'] || 'finished_panel').to_s,
        'seating_overhang_mm' => input['seating_overhang_mm'].nil? ? 0.0 : input['seating_overhang_mm'],
        'levels' => { 'base' => { 'cabinet_depth_mm' => dims['cabinet_depth_mm'],
                                  'module_ids_start_to_end' => modules.map { |entry| entry['id'] } } },
        '_modules' => modules
      }
    end

    def peninsula_attachment(u_runs, u_joins, input, topology, source_runs = nil)
      type = (topology['peninsula_join_type'] || 'peninsula_terminal').to_s
      if type == 'peninsula_tee'
        parent = u_runs.detect { |run| run['source_run_id'].to_s == topology['parent_run_id'].to_s }
        raise ArgumentError, 'The peninsula tee parent is not one of the U wall runs.' if parent.nil?

        attachment = topology['attachment_mm']
        attachment = attachment.values.first if attachment.is_a?(Hash)
        verify_terminal_peninsula_angle!(parent, input)

        begin
          attachment = Float(attachment)
        rescue ArgumentError, TypeError, RangeError
          raise ArgumentError, 'Peninsula tee attachment_mm must be numeric.'
        end
        unless attachment.finite? && attachment >= 0.0
          raise ArgumentError,
                'Peninsula tee attachment_mm must be finite and non-negative.'
        end

        return { 'type' => type, 'parent' => parent, 'parent_end' => 'middle',
                 'peninsula_end' => topology['peninsula_end'].to_s,
                 'attachment_mm' => attachment }
      end

      p0 = input['origin_mm'].map { |v| Float(v) }
      p1 = endpoint_for(input)
      source_candidates = source_runs || u_runs
      parent_hint = topology['parent_run_id'].to_s
      source_candidates = source_candidates.select do |run|
        source_id = (run['source_run_id'] || run['id']).to_s
        parent_hint.empty? || source_id == parent_hint
      end
      raise ArgumentError, 'The peninsula parent is not one of the U wall runs.' if source_candidates.empty?

      parent_end_hint = topology['parent_end'].to_s
      peninsula_end_hint = topology['peninsula_end'].to_s
      pairs = source_candidates.flat_map do |run|
        run_points = [['start', run['origin_mm']], ['end', endpoint_for(run)]]
        run_points = run_points.select { |which, _point| which == parent_end_hint } if
          %w[start end].include?(parent_end_hint)
        peninsula_points = [['start', p0], ['end', p1]]
        peninsula_points = peninsula_points.select { |which, _point| which == peninsula_end_hint } if
          %w[start end].include?(peninsula_end_hint)
        run_points.product(peninsula_points).map do |run_point, peninsula_point|
          [run, run_point[0], run_point[1], peninsula_point[0], peninsula_point[1]]
        end
      end
      source_parent, parent_end, _source_point, p_end, = pairs.min_by do |_run, _parent_end,
                                                                        parent_point, _p_end,
                                                                        peninsula_point|
        distance_between(parent_point, peninsula_point)
      end
      parent_source_id = (source_parent['source_run_id'] || source_parent['id']).to_s
      parent = u_runs.detect do |run|
        (run['source_run_id'] || run['id']).to_s == parent_source_id
      end
      raise ArgumentError, 'The peninsula must attach to a free U arm terminal.' if parent.nil?

      already_corner = u_joins.any? do |join|
        join['run_ids'].include?(parent['id']) && join['run_ends'][parent['id']] == parent_end
      end
      raise ArgumentError, 'The peninsula must attach to a free U arm terminal.' if already_corner

      verify_terminal_peninsula_angle!(parent, input)
      { 'type' => 'peninsula_terminal', 'parent' => parent, 'parent_end' => parent_end,
        'peninsula_end' => p_end }
    end

    # A middle-attached peninsula cannot pass through the parent's existing
    # base cabinets. The recipe map describes a tee as splitting the parent
    # into two physical spans; the current base-band representation expresses
    # that split with one `front: open` gap module, which LayoutBuilder and the
    # worktop planner both treat as real empty space. Ordinary storage/filler
    # may be repartitioned around the opening. A corner, appliance, sink, hob,
    # or other functional module is never silently deleted to make room.
    def reserve_peninsula_tee_opening!(recipe, peninsula, attachment, dims)
      return recipe unless attachment['type'].to_s == 'peninsula_tee'

      parent = attachment['parent']
      parent_id = parent['id'].to_s
      base = (parent['levels'] || {})['base']
      raise ArgumentError, "Peninsula tee parent #{parent_id} has no base band." unless base

      verify_terminal_peninsula_angle!(parent, peninsula)
      normal = (peninsula['room_facing_normal'] || []).map { |value| Float(value) }
      parent_direction = parent['direction'].map { |value| Float(value) }
      away = [-normal[0], -normal[1]]
      side = (away[0] * parent_direction[0]) + (away[1] * parent_direction[1])
      if (side.abs - 1.0).abs > 0.001
        raise ArgumentError,
              'PENINSULA_TEE_NON_SQUARE: the peninsula depth is not aligned ' \
              'with its parent run.'
      end

      attached_modules = peninsula['_modules'] || []
      attached = attachment['peninsula_end'].to_s == 'end' ?
                   attached_modules.last : attached_modules.first
      raise ArgumentError, 'Peninsula tee has no attached base cabinet.' if attached.nil?

      attachment_mm = Float(attachment['attachment_mm'])
      depth = Float(attached['depth_mm'] || dims['cabinet_depth_mm'])
      projected_end = attachment_mm + (side * depth)
      opening = [[attachment_mm, projected_end].min,
                 [attachment_mm, projected_end].max]
      start_takeoff, end_takeoff = manual_takeoffs(recipe, parent_id)
      band_start = start_takeoff
      band_end = Float(parent['clear_length_mm']) - end_takeoff
      if opening[0] < band_start - 0.001 || opening[1] > band_end + 0.001
        raise ArgumentError,
              "PENINSULA_TEE_OUTSIDE_PARENT: the #{opening[0].round}.." \
              "#{opening[1].round} mm opening falls outside run #{parent_id}'s " \
              'usable base band.'
      end

      modules = recipe['modules'] || []
      module_index = modules.each_with_object({}) do |entry, index|
        index[entry['id'].to_s] = entry
      end
      used_ids = {}
      (modules + attached_modules).each { |entry| used_ids[entry['id'].to_s] = true }
      removed_ids = {}
      additions = []
      new_ids = []
      cursor = band_start
      gap_added = false
      add_gap = lambda do
        next if gap_added

        id = peninsula_tee_module_id(parent_id, 'OPEN', used_ids)
        gap = build_module(
          id, { 'kind' => 'filler', 'width' => opening[1] - opening[0] },
          dims, parent_id
        )
        gap['front'] = 'open'
        gap['drawers'] = 0
        gap['shelves'] = 0
        additions << gap
        new_ids << id
        gap_added = true
      end

      (base['module_ids_start_to_end'] || []).each do |id|
        entry = module_index[id.to_s]
        raise ArgumentError, "Run #{parent_id} lists missing module #{id}." if entry.nil?

        first = cursor
        last = cursor + Float(entry['width_mm'])
        cursor = last
        overlap = [last, opening[1]].min - [first, opening[0]].max
        if overlap <= 0.001
          add_gap.call if !gap_added && first >= opening[1] - 0.001
          new_ids << entry['id']
          next
        end

        unless peninsula_tee_replaceable?(entry)
          raise ArgumentError,
                "PENINSULA_TEE_BLOCKED: the requested attachment crosses " \
                "#{entry['id']} (#{entry['kind']}); move the tee to ordinary storage space."
        end

        removed_ids[entry['id'].to_s] = true
        left_width = [opening[0] - first, 0.0].max
        if left_width > 0.001
          fragment = peninsula_tee_fragment(
            entry, left_width, parent_id, dims, used_ids
          )
          additions << fragment
          new_ids << fragment['id']
        end
        add_gap.call
        right_width = [last - opening[1], 0.0].max
        if right_width > 0.001
          fragment = peninsula_tee_fragment(
            entry, right_width, parent_id, dims, used_ids
          )
          additions << fragment
          new_ids << fragment['id']
        end
      end
      add_gap.call

      recipe['modules'] = modules.reject do |entry|
        removed_ids[entry['id'].to_s]
      end + additions
      base['module_ids_start_to_end'] = new_ids
      recipe['modules'].each do |entry|
        mirror = entry['mirrors_base_module_id'].to_s
        entry['mirrors_base_module_id'] = nil if removed_ids[mirror]
      end
      restate_wall_alignment_after_tee!(recipe, parent)
      attachment['parent_opening_mm'] = opening
      recipe
    end

    def peninsula_tee_replaceable?(entry)
      return false unless entry['level'].to_s == 'base'
      return false unless %w[storage filler].include?(entry['kind'].to_s)

      %w[appliance_model fixture_model cooktop_model hood_model waste_model].none? do |key|
        entry[key].is_a?(Hash)
      end
    end

    def peninsula_tee_module_id(run_id, role, used_ids)
      serial = 1
      serial += 1 while used_ids["#{run_id}T#{role}#{serial}"]
      id = "#{run_id}T#{role}#{serial}"
      used_ids[id] = true
      id
    end

    def peninsula_tee_fragment(entry, width, run_id, dims, used_ids)
      id = peninsula_tee_module_id(run_id, 'F', used_ids)
      if entry['kind'].to_s == 'storage' &&
         width >= C::SMALLEST_WIDTH_BY_LEVEL['base'] - 0.001
        fragment = C.deep_copy(entry)
        fragment['id'] = id
        fragment['run_id'] = run_id
        fragment['width_mm'] = width
        fragment.delete('mirrors_base_module_id')
        fragment
      else
        # A narrow remainder is a real scribe filler, not a tiny door/drawer
        # cabinet whose hardware cannot fit.
        build_module(id, { 'kind' => 'filler', 'width' => width }, dims, run_id)
      end
    end

    def restate_wall_alignment_after_tee!(recipe, run)
      wall = (run['levels'] || {})['wall']
      return if wall.nil?

      ids = wall['module_ids_start_to_end'] || []
      alignment = wall['alignment'] ||= {
        'policy' => 'mirror_base_seams', 'exceptions' => []
      }
      if ids.empty?
        alignment['achieved'] = 'none'
        return
      end

      module_index = (recipe['modules'] || []).each_with_object({}) do |entry, index|
        index[entry['id'].to_s] = entry
      end
      start_takeoff, = manual_takeoffs(recipe, run['id'], 'base')
      seams = { start_takeoff.round(3) => true }
      cursor = start_takeoff
      run['levels']['base']['module_ids_start_to_end'].each do |id|
        entry = module_index[id.to_s]
        raise ArgumentError,
              "Tee alignment references missing base module #{id.inspect}." if entry.nil?

        cursor += Float(entry['width_mm'])
        seams[cursor.round(3)] = true
      end

      span_bounds = {}
      boundaries = []
      wall_cursor = 0
      (wall['spans_mm'] || []).each do |span|
        position = Float(span[0])
        finish = Float(span[1])
        span_bounds[position.round(3)] = true
        span_bounds[finish.round(3)] = true
        boundaries << position
        while wall_cursor < ids.length && position < finish - 0.001
          entry = module_index[ids[wall_cursor].to_s]
          raise ArgumentError,
                "Tee alignment references missing wall module #{ids[wall_cursor].inspect}." if entry.nil?

          position += Float(entry['width_mm'])
          boundaries << position
          wall_cursor += 1
        end
      end
      full = boundaries.all? do |value|
        seams[value.round(3)] || span_bounds[value.round(3)]
      end
      alignment['achieved'] = full ? 'full' : 'partial'
    end

    # U arm fitting moves a selected arm's cabinet-front frame by one carcass
    # depth. A G peninsula must follow that fitted frame, not the raw picked
    # endpoint, or the fourth run is left behind and the result reads as only a
    # double L/U. Translation preserves its selected direction and dimensions.
    def anchor_peninsula_to_attachment!(peninsula, attachment)
      parent = attachment['parent']
      target = if attachment['parent_end'] == 'middle'
                 distance = Float(attachment['attachment_mm'])
                 origin = parent['origin_mm'].map { |value| Float(value) }
                 direction = parent['direction'].map { |value| Float(value) }
                 [origin[0] + (direction[0] * distance),
                  origin[1] + (direction[1] * distance)]
               else
                 attachment['parent_end'] == 'start' ?
                   parent['origin_mm'].map { |value| Float(value) } : endpoint_for(parent)
               end
      direction = peninsula['direction'].map { |value| Float(value) }
      if attachment['peninsula_end'] == 'start'
        peninsula['origin_mm'] = target
      else
        length = Float(peninsula['clear_length_mm'])
        peninsula['origin_mm'] = [target[0] - (direction[0] * length),
                                  target[1] - (direction[1] * length)]
      end
      peninsula
    end

    def verify_picked_u_corners!(back, arms)
      tolerance = C.default_pick_tolerances['corner_square_tolerance_deg']
      arms.each do |arm|
        a = back['direction'].map { |value| Float(value) }
        b = arm['direction'].map { |value| Float(value) }
        angle = Math.acos([[((a[0] * b[0]) + (a[1] * b[1])).abs, 1.0].min, -1.0].max) *
                180.0 / Math::PI
        next if (angle - 90.0).abs <= tolerance

        raise ArgumentError,
              "NON_SQUARE_CORNER_UNSUPPORTED: picked U corner measures #{angle.round(2)} " \
              'degrees; the current U/G builder requires square corners.'
      end
    end

    def verify_terminal_peninsula_angle!(parent, peninsula)
      a = parent['direction'].map { |value| Float(value) }
      b = peninsula['direction'].map { |value| Float(value) }
      angle = Math.acos([[((a[0] * b[0]) + (a[1] * b[1])).abs, 1.0].min, -1.0].max) *
              180.0 / Math::PI
      return if (angle - 90.0).abs <= C.default_pick_tolerances['corner_square_tolerance_deg']

      raise ArgumentError,
            "NON_SQUARE_CORNER_UNSUPPORTED: peninsula terminal measures #{angle.round(2)} " \
            'degrees to its parent run; the current G builder requires a square join.'
    end

    def endpoint_for(run)
      origin = run['origin_mm'].map { |v| Float(v) }
      direction = run['direction'].map { |v| Float(v) }
      length = Float(run['clear_length_mm'])
      [origin[0] + (direction[0] * length), origin[1] + (direction[1] * length)]
    end

    def distance_between(a, b)
      Math.hypot(Float(a[0]) - Float(b[0]), Float(a[1]) - Float(b[1]))
    end

    def peninsula_join(attachment)
      parent = attachment['parent']
      run_ends = { parent['id'] => attachment['parent_end'], 'P' => attachment['peninsula_end'] }
      result = {
        'id' => 'P1',
        'type' => attachment['type'],
        'run_ids' => [parent['id'], 'P'],
        'run_ends' => run_ends,
        'handedness' => 'right',
        'levels' => { 'base' => { 'takeoff_mm' => { parent['id'] => 0.0, 'P' => 0.0 },
                                  'worktop_strategy' => 'terminal_panel_plus_slab' } }
      }
      if attachment['type'] == 'peninsula_tee'
        result['attachment_mm'] = { parent['id'] => attachment['attachment_mm'] }
        opening = attachment['parent_opening_mm']
        unless opening.nil?
          result['levels']['base']['parent_opening_mm'] = {
            parent['id'] => C.deep_copy(opening)
          }
        end
      end
      result
    end

    def u_back_and_arms(runs)
      back = runs.detect do |candidate|
        others = runs - [candidate]
        others.all? { |other| runs_touch?(candidate, other) }
      end
      return [nil, []] if back.nil?

      [back, runs - [back]]
    end

    # Selected edges loaded through Main are wall boundaries. Recipe run origins
    # are cabinet FRONT datums, so move wall runs one base depth toward the room
    # and let LayoutBuilder grow their bodies back to the selected boundary.
    # Direct/legacy planner requests omit this marker and retain their historical
    # front-line semantics. Peninsula edges are freestanding and are therefore
    # never offset here.
    def picked_wall_front_runs(request, runs, dims)
      return runs unless picked_wall_boundary?(request)

      depth = Float(C.value_of(dims, 'cabinet_depth_mm'))
      Array(runs).map do |run|
        adjusted = C.deep_copy(run)
        next adjusted unless C.value_of(adjusted, 'kind').to_s == 'wall'

        origin = C.value_of(adjusted, 'origin_mm') || [0, 0]
        normal = C.value_of(adjusted, 'room_facing_normal') ||
                 C.normal_for_direction(C.value_of(adjusted, 'direction') || [1, 0])
        adjusted['origin_mm'] = [
          Float(origin[0]) + (Float(normal[0]) * depth),
          Float(origin[1]) + (Float(normal[1]) * depth)
        ]
        adjusted
      end
    end

    def picked_wall_boundary?(request)
      return false unless C.value_of(request, 'acquisition_mode').to_s == 'picked_run_edges'

      topology = C.value_of(request, 'topology')
      topology.is_a?(Hash) &&
        C.value_of(topology, 'line_reference').to_s == 'wall_boundary'
    end

    def picked_topology_label(request)
      topology = C.value_of(request, 'topology')
      return '' unless topology.is_a?(Hash)

      C.value_of(topology, 'label').to_s
    end

    def runs_touch?(a, b)
      ea = [a['origin_mm'].map { |v| Float(v) }, LayoutLPlanner.endpoint(a)]
      eb = [b['origin_mm'].map { |v| Float(v) }, LayoutLPlanner.endpoint(b)]
      ea.product(eb).any? { |p, q| Math.hypot(q[0] - p[0], q[1] - p[1]) <= 150 }
    end

    # U variants may exchange the cold and cooking arms only when the two
    # anchored products fit on both arms. This keeps the same three-wall graph
    # and corner ownership while giving left/right cycling a meaningful second
    # appliance arrangement.
    def u_variant_arm_roles(arms, dims, preferences, seed, policy,
                            enforce_work_zone_spacing = true)
      ordered = arms.sort_by { |run| [-Float(run['clear_length_mm']), run['id'].to_s] }
      return ordered unless ordered.length == 2

      fridge_width = fridge_slots(preferences).inject(0) do |sum, slot|
        sum + Float(slot['width'])
      end
      oven_width = OVEN_WIDTH_MM
      normal_fits = u_arm_can_carry?(ordered[0], fridge_width, dims, policy) &&
                    u_arm_can_carry?(ordered[1], oven_width, dims, policy,
                                     enforce_work_zone_spacing)
      swapped_fits = u_arm_can_carry?(ordered[1], fridge_width, dims, policy) &&
                     u_arm_can_carry?(ordered[0], oven_width, dims, policy,
                                      enforce_work_zone_spacing)

      # The longer arm is normally the cold arm, but it cannot be allowed to
      # leave the oven directly against its blind corner when only the shorter
      # arm can carry a real landing cabinet. Prefer the only safe assignment
      # before considering the seeded visual variant.
      return [ordered[1], ordered[0]] if !normal_fits && swapped_fits
      return ordered unless Integer(seed).abs % 3 == 1
      return ordered unless swapped_fits

      [ordered[1], ordered[0]]
    end

    def u_arm_can_carry?(arm, anchored_width, dims, policy, require_real_storage = false)
      usable = Float(arm['clear_length_mm']) -
               LayoutLPlanner.blind_corner_width(dims) - Float(anchored_width)
      return false if require_real_storage && !u_real_storage_can_fit?(usable, policy)

      usable >= 0 && fillable?(usable, policy)
    end

    # A U's back wall is a work-zone bridge, not a generic residual run. The
    # smallest supported real landing is the catalog 200 mm one-drawer base;
    # use it for a 200-299 mm residual instead of turning the entire bridge into
    # a filler. This keeps the cross-corner sink-to-oven relationship buildable
    # when the normal partitioner has no standard-width solution.
    def u_work_zone_storage_slots(amount, random, policy)
      numeric = Float(amount)
      if numeric >= COMPACT_TERMINAL_WIDTH_MM && numeric < 300.0
        return compact_terminal_slots(numeric, random, policy, true)
      end

      partition_slots(numeric, random, policy)
    rescue ArgumentError => error
      # A residual such as 310 mm is too irregular for the generic partitioner
      # but still has a safe, manufacturable answer: the smallest real landing
      # followed by a scribed tail. Keep this fallback local to U work zones so
      # ordinary storage partitions do not start inventing compact cabinets.
      remainder = numeric - COMPACT_TERMINAL_WIDTH_MM
      if numeric >= COMPACT_TERMINAL_WIDTH_MM && remainder >= 20.0 &&
         remainder <= MAX_SCRIBE_FILLER_MM
        return [storage_slot(COMPACT_TERMINAL_WIDTH_MM), filler_slot(remainder)]
      end

      raise error
    end

    def u_real_base_storage?(slots)
      Array(slots).any? do |slot|
        slot.is_a?(Hash) && slot['kind'].to_s == 'storage' &&
          !%w[tall wall].include?(slot['level'].to_s)
      end
    end

    def u_real_storage_can_fit?(amount, policy)
      numeric = Float(amount)
      return false if numeric < COMPACT_TERMINAL_WIDTH_MM

      slots = u_work_zone_storage_slots(numeric, Random.new(0), policy)
      u_real_base_storage?(slots)
    rescue ArgumentError, TypeError, RangeError
      LayoutPlanner.report_rescue('layout_planner.rb:2886', $!)
      false
    end

    # Keep the back-wall sink on the cold side of the hot corner while offering
    # seeded positions when both sides retain real storage. A filler never
    # qualifies: the selected index must leave a real base storage cabinet on
    # the hot-corner side of the complete sink/ dishwasher cleanup package.
    def u_sink_index(storage_or_count, seed, hot_side = nil)
      storage_slots = storage_or_count.is_a?(Array) ? storage_or_count : nil
      storage_count = storage_slots.nil? ? Integer(storage_or_count) : storage_slots.length
      return 0 if storage_count <= 0

      return 0 if storage_slots.nil? && storage_count <= 1

      choices = [storage_count / 3, storage_count / 2,
                 (storage_count * 2) / 3].uniq.select do |index|
        index > 0 && index < storage_count
      end

      unless storage_slots.nil? || !%w[start end].include?(hot_side.to_s)
        boundary = hot_side.to_s == 'start' ? storage_count : 0
        choices = (choices + [boundary]).uniq.select do |index|
          u_real_base_storage?(hot_side.to_s == 'start' ?
                               storage_slots[0...index] :
                               (storage_slots[index..-1] || []))
        end
      end

      choices = [storage_count / 2] if choices.empty?
      choices[Integer(seed).abs % choices.length]
    end

    def u_arm_slots(arm, dims, random, policy, anchored,
                    enforce_work_zone_spacing = true)
      # Each U arm owns the blind cabinet at its junction with the back run.
      # The arm therefore consumes its complete clear length, just like the
      # owning leg of an L. The back run gives up the blind-corner projection
      # (ordinary depth plus the 50 mm door zone) at that junction; keeping that
      # asymmetric takeoff in the join hides the return without deleting the
      # arm's visible cabinet.
      corner_end = u_corner_end(arm)
      corner = LayoutLPlanner.corner_slot(dims, corner_end)
      corner_width = Float(corner['width'])
      anchored_width = anchored.inject(0) { |sum, slot| sum + Float(slot['width']) }
      usable = Float(arm['clear_length_mm']) - corner_width - anchored_width
      if usable < 0
        raise ArgumentError,
              "A #{arm['clear_length_mm'].round} mm U arm is too short after its corner."
      end

      storage = if anchored.any? { |slot| slot['kind'].to_s == 'refrigeration' }
                  refrigerator_terminal_slots(usable, random, policy)
                elsif anchored.any? { |slot| slot['kind'].to_s == 'oven' } &&
                      enforce_work_zone_spacing
                  begin
                    slots = u_work_zone_storage_slots(usable, random, policy)
                    unless u_real_base_storage?(slots)
                      raise ArgumentError
                    end
                    slots
                  rescue ArgumentError, TypeError, RangeError
                    raise ArgumentError,
                          'U_OVEN_LANDING_REQUIRED: the cooking arm needs at least ' \
                          'one real 200 mm base storage cabinet between the oven and ' \
                          'its inside corner.'
                  end
                else
                  partition_slots(usable, random, policy)
                end
      corner_end == 'end' ? anchored + storage + [corner] : [corner] + storage + anchored.reverse
    end

    # Return the back-run end occupied by an arm's blind corner. Keeping this
    # calculation in one place makes the sink's cross-corner landing rule use
    # the same geometry as the join builder, including fitted wall-boundary
    # runs whose origins were moved inside the selected walls.
    def u_back_end_for_arm(back, arm, corner_end = nil)
      resolved_end = corner_end || arm['_corner_end'] ||
                     arm['_corner_end_resolved'] || 'end'
      back_points = { 'start' => back['origin_mm'],
                      'end' => LayoutLPlanner.endpoint(back) }
      arm_point = resolved_end.to_s == 'start' ? arm['origin_mm'] :
                  LayoutLPlanner.endpoint(arm)
      back_points.min_by do |_which, point|
        Math.hypot(Float(point[0]) - Float(arm_point[0]),
                   Float(point[1]) - Float(arm_point[1]))
      end[0]
    end

    def assert_u_work_zone_spacing!(back_slots, hot_slots, hot_back_end,
                                    require_oven_landing = true)
      sink_index = Array(back_slots).index do |slot|
        slot.is_a?(Hash) && slot['kind'].to_s == 'sink'
      end
      unless sink_index && %w[start end].include?(hot_back_end.to_s)
        raise ArgumentError,
              'U_SINK_COOKING_SEPARATOR_REQUIRED: the U-shaped back wall needs ' \
              'at least one real base storage cabinet between the sink and the ' \
              'cooking corner.'
      end
      sink_side = if hot_back_end.to_s == 'start'
                    Array(back_slots)[0...sink_index]
                  else
                    Array(back_slots)[(sink_index + 1)..-1] || []
                  end
      unless u_real_base_storage?(sink_side)
        raise ArgumentError,
              'U_SINK_COOKING_SEPARATOR_REQUIRED: the U-shaped back wall needs ' \
              'at least one real base storage cabinet between the sink and the ' \
              'cooking corner.'
      end

      return true unless require_oven_landing

      oven_index = Array(hot_slots).index do |slot|
        slot.is_a?(Hash) && slot['kind'].to_s == 'oven'
      end
      corner_index = Array(hot_slots).index do |slot|
        slot.is_a?(Hash) && slot['kind'].to_s == 'blind_corner'
      end
      low, high = [oven_index, corner_index].compact.minmax
      oven_side = low.nil? || high.nil? ? [] : Array(hot_slots)[(low + 1)...high]
      unless oven_index && corner_index && u_real_base_storage?(oven_side)
        raise ArgumentError,
              'U_OVEN_LANDING_REQUIRED: the cooking arm needs at least one real ' \
              '200 mm base storage cabinet between the oven and its inside corner.'
      end
    end

    def assert_u_recipe_work_zone_spacing!(recipe, require_oven_landing = true)
      runs = Array(recipe['runs'])
      back = runs.detect { |run| run['id'].to_s == 'B' }
      hot = runs.detect { |run| run['id'].to_s == 'C' }
      modules = Array(recipe['modules']).each_with_object({}) do |entry, index|
        index[entry['id'].to_s] = entry
      end
      back_base = back.is_a?(Hash) ? ((back['levels'] || {})['base'] || {}) : {}
      hot_base = hot.is_a?(Hash) ? ((hot['levels'] || {})['base'] || {}) : {}
      back_slots = Array(back_base['module_ids_start_to_end']).map do |id|
        modules[id.to_s]
      end
      hot_slots = Array(hot_base['module_ids_start_to_end']).map do |id|
        modules[id.to_s]
      end
      join = Array(recipe['joins']).detect do |candidate|
        Array(candidate['run_ids']).map(&:to_s).sort == %w[B C]
      end
      hot_back_end = join && (join['run_ends'] || {})['B']
      assert_u_work_zone_spacing!(back_slots, hot_slots, hot_back_end,
                                  require_oven_landing)
    end

    # An arm's corner is whichever of its ends touches the back run.
    def u_corner_end(arm)
      arm['_corner_end'] || 'end'
    end

    def u_run(id, run, slots, dims, _back, takeoff, both_ends: false)
      corner_end = both_ends ? 'both' : (run['_corner_end'] || 'end')

      modules = slots.each_with_index.map do |slot, index|
        entry = build_module("#{id}#{index + 1}", slot, dims)
        entry['run_id'] = id
        entry
      end
      {
        'id' => id, 'kind' => 'wall', 'source_run_id' => run['id'],
        'origin_mm' => run['origin_mm'].map { |v| Float(v) },
        'direction' => run['direction'].map { |v| Float(v) },
        'room_facing_normal' => run['room_facing_normal'].map { |v| Float(v) },
        'clear_length_mm' => Float(run['clear_length_mm']),
        'levels' => { 'base' => { 'cabinet_depth_mm' => dims['cabinet_depth_mm'],
                                  'module_ids_start_to_end' => modules.map { |e| e['id'] } } },
        '_takeoff_start_mm' => %w[start both].include?(corner_end) ? takeoff : 0.0,
        '_takeoff_end_mm' => %w[end both].include?(corner_end) ? takeoff : 0.0,
        '_corner_end_resolved' => corner_end,
        '_modules' => modules
      }
    end

    def detect_corner_end(run, back)
      return 'end' if back.nil?

      finish = LayoutLPlanner.endpoint(run)
      touches_at_end = [back['origin_mm'].map { |v| Float(v) },
                        LayoutLPlanner.endpoint(back)].any? do |point|
        Math.hypot(point[0] - finish[0], point[1] - finish[1]) <= 150
      end
      touches_at_end ? 'end' : 'start'
    end

    def u_joins(graph_runs, takeoff, dims)
      back = graph_runs[1]
      [0, 2].each_with_index.map do |arm_index, join_index|
        arm = graph_runs[arm_index]
        arm_end = arm['_corner_end_resolved']
        # Which back end this arm touches:
        back_end = u_back_end_for_arm(back, arm, arm_end)
        corner = Array(arm['_modules']).detect { |entry| entry['kind'].to_s == 'blind_corner' }
        if corner.nil?
          raise ArgumentError,
                "U arm #{arm['id']} is missing its blind corner cabinet."
        end

        {
          'id' => "C#{join_index + 1}",
          'type' => 'inside_corner',
          'run_ids' => [arm['id'], 'B'],
          'run_ends' => { arm['id'] => arm_end, 'B' => back_end },
          'handedness' => 'right',
          'measured_angle_deg' => 90.0,
          'levels' => { 'base' => { 'solution' => 'blind_corner',
                                    'module_id' => corner['id'],
                                    'owner_run_id' => arm['id'],
                                    # The arm owns the physical blind unit and
                                    # therefore keeps its full clear length.
                                    # The back run gives up the blind-corner
                                    # projection, including its 50 mm door zone.
                                    'takeoff_mm' => { arm['id'] => 0.0, 'B' => takeoff },
                                    'corner_body_depth_mm' => LayoutLPlanner.corner_spec_depth(dims),
                                    'corner_projection_mm' => takeoff,
                                    'corner_clearance_mm' => takeoff - LayoutLPlanner.corner_spec_depth(dims),
                                    'worktop_strategy' => 'corner_piece_plus_slabs' },
                       # The arm owns the wall-corner cabinet as well. The
                       # back run still gives up the wall assembly's projection
                       # at this end, so the two wall bands meet without
                       # overlapping.
                       'wall' => { 'solution' => 'blind_corner',
                                   'owner_run_id' => arm['id'],
                                    'takeoff_mm' => {
                                      arm['id'] => 0.0,
                                      'B' => corner_wall_projection_mm(dims)
                                    } }
        }
        }
      end
    end

    # Reserve confirmed floor openings before deriving the upper-band seams.
    # Keep structural corners at their takeoffs and give appliance hosts their
    # full widths. Only the remaining storage is partitioned around them.
    def fit_base_openings!(run, joins, modules, openings, dims, policy, seed)
      ids = run['levels']['base']['module_ids_start_to_end']
      positions = leg_positions(run, modules, base_takeoff_for(run, joins))
      return if positions.empty?
      low = positions.values.map { |pos| pos['start'] }.min
      high = positions.values.map { |pos| pos['end'] }.max
      gaps = []
      openings.select { |op|
        op['run_id'] == (run['source_run_id'] || run['id']) &&
          LayoutOpenings.blocks_base_band?(LayoutOpenings.classify(op, dims, nil))
      }.sort_by { |op| op['start_mm'] }.each do |op|
        left = [low, op['start_mm']].max
        right = [high, op['end_mm']].min
        next unless left < right
        if !gaps.empty? && gaps.last[1] >= left
          gaps.last[1] = [right, gaps.last[1]].max
        else
          gaps << [left, right]
        end
      end
      return if gaps.empty?

      original = ids.map { |id| modules.detect { |m| m['id'] == id } }
      serial = 0
      new_module = lambda do |slot|
        serial += 1
        build_module("#{run['id']}OP#{serial}", slot, dims, run['id'])
      end
      occupied = gaps.map do |left, right|
        [left, right, new_module.call(filler_slot(right - left).merge('front' => 'open'))]
      end
      fixed, movable = original.reject { |entry|
        entry['level'] == 'base' && %w[storage filler].include?(entry['kind']) &&
          !entry['cooktop_model'] && !entry['fixture_model'] && !entry['appliance_model']
      }.partition { |entry| %w[corner blind_corner].include?(entry['kind']) }
      fixed.each do |entry|
        pos = positions[entry['id']]
        if occupied.any? { |a, b, _| a < pos['end'] && b > pos['start'] }
          raise ArgumentError, "Confirmed opening overlaps the structural corner on run #{run['id']}."
        end
        occupied << [pos['start'], pos['end'], entry]
      end
      spaces = lambda do
        edges = [[low, low]] + occupied.sort_by(&:first) + [[high, high]]
        edges.each_cons(2).map { |a, b| [a[1], b[0]] }
      end
      movable.each do |entry|
        width = entry['width_mm']
        old = positions[entry['id']]['start']
        starts = spaces.call.map { |a, b| [[old, a].max, b - width].min if b - a >= width }.compact
        start = starts.min_by { |x| (x - old).abs }
        raise ArgumentError, "Opening leaves no space for #{entry['id']} on run #{run['id']}." unless start
        occupied << [start, start + width, entry]
      end
      spaces.call.each do |a, b|
        width = b - a
        next if width <= 0.001
        slots = if width < CABINET_WIDTHS.min
                  [filler_slot(width).merge('front' => width > MAX_SCRIBE_FILLER_MM ? 'open' : 'filler')]
                else
                  partition_slots(width, Random.new(seed), policy)
                end
        slots.each do |slot|
          occupied << [a, a + slot['width'], new_module.call(slot)]
          a += slot['width']
        end
      end
      ordered = occupied.sort_by(&:first).map(&:last)
      modules.reject! { |entry| ids.include?(entry['id']) }
      modules.concat(ordered)
      ids.replace(ordered.map { |entry| entry['id'] })
    end

    # Shared tail for every multi-run topology: wall bands, envelope, normalize.
    def finish_multi(request, settings, dims, policy, graph_runs, joins, modules,
                     name, label, effective_preferences = nil,
                     preference_fallbacks = nil)
      seed = C.value_of(request, 'seed') || 1
      # Residual partitioning deliberately creates a real scribe when stock
      # widths cannot consume a run exactly. Work-centre and corner insertion
      # can subsequently strand that scribe between cabinets, even though it
      # began as the tail of a storage partition. Move generated fillers to the
      # run terminal before positions and wall seams are calculated. When a
      # refrigerator owns that terminal, it must be first from the exposed end
      # an optional tall follows it, and the filler follows the tall inward.
      # When the residual can promote its
      # neighbouring storage box to the next supported base width, do that
      # first; leave the smaller custom tail as terminal trim. Never widen a
      # catalog cabinet by a residual: that makes one-to-one catalog uppers
      # impossible. Fixed appliances retain their relative order.
      terminalize_generated_base_fillers!(graph_runs, joins, modules)
      openings = Array((request['room'] || {})['openings']).select { |op| op['status'] == 'user_confirmed' }
      graph_runs.each { |run| fit_base_openings!(run, joins, modules, openings, dims, policy, seed) } unless openings.empty?
      apply_base_storage_fronts!(
        modules, dims,
        effective_preferences || C.value_of(request, 'layout_preferences') || {}
      )

      # A real corner wall cabinet is planned as a structural module on the
      # same leg that owns the base corner. Ordinary wall modules still plan in
      # the old clear band; the corner module is appended as its own owner-span
      # record, which keeps the two perpendicular wall fronts from overlapping.
      corner_wall_records = prepare_corner_wall_modules!(
        graph_runs, joins, modules, dims, true, seed, effective_preferences
      )
      graph_runs.each do |run|
        run.delete('_corner_end_resolved')
        takeoff = run.delete('_takeoff_start_mm') || 0.0
        tail = run.delete('_takeoff_end_mm') || 0.0
        Array(joins).each do |join|
          wall = ((join['levels'] || {})['wall'] || {})
          value = C.value_of(wall['takeoff_mm'] || {}, run['id'])
          next if value.nil?
          case C.value_of(join['run_ends'] || {}, run['id']).to_s
          when 'start' then takeoff = Float(value)
          when 'end' then tail = Float(value)
          end
        end
        band_end = Float(run['clear_length_mm']) - tail
        takeoff, band_end = corner_wall_planning_band(
          run, joins, takeoff, band_end, dims
        )
        # Wall-band clipping and physical base placement are different
        # quantities for a blind corner: the wall band stops one depth short,
        # but the arm that owns the corner cabinet starts at its normal origin.
        # Derive seam/reservation positions from the base join takeoff rather
        # than the wall-only clipping offset.
        positions = leg_positions(run, modules, base_takeoff_for(run, joins))
        reservations = wall_reservations(modules, positions)
        openings = Array((request['room'] || {})['openings']).select { |op| op['status'] == 'user_confirmed' }
        source_wall = run.merge('id' => run['source_run_id'] || run['id'],
                                'levels' => { 'wall' => { 'mount_height_mm' => dims['wall_mount_height_mm'] } })
        reservations.concat(LayoutOpenings.reservations_for_run(openings, source_wall, dims))
        wall_level, wall_modules = plan_corner_aware_wall_level(
          run, modules, positions, reservations, dims, policy, "#{run['id']}W",
          takeoff, band_end, corner_wall_records[run['id'].to_s],
          effective_preferences
        )
        next if wall_level.nil?

        run['levels']['wall'] = wall_level
        append_unique_modules!(modules, wall_modules)
      end

      LayoutRecipe.normalize(
        envelope(request, settings, dims).merge(
          'name' => name,
          'display_label' => label,
          'provenance' => { 'planner_version' => 1, 'request_seed' => seed,
                            'layout_preferences' => C.deep_copy(
                              effective_preferences ||
                              C.value_of(request, 'layout_preferences') || {}
                            ),
                            'requested_layout_preferences' => C.deep_copy(
                              C.value_of(request, 'layout_preferences') || {}
                            ),
                            'migrated_from' => nil },
          'runs' => graph_runs,
          'joins' => joins,
          'modules' => modules,
          'work_centers' => multi_work_centers(modules),
          'surfaces' => multi_surfaces(dims, joins),
          'assumptions' => LayoutLPlanner.assumptions(preference_fallbacks)
        )
      )
    end

    # A generated physical filler is installation trim, not an ordinary module
    # that may divide a cabinet row. An internal filler first promotes an
    # nearby storage cabinet to the widest supported base width that fits, then
    # absorbs the smaller custom tail. If no storage in that contiguous flexible
    # partition can accept it, joined runs prefer the exposed end opposite their
    # corner. A refrigerator-bearing terminal is the explicit exception: from
    # the exposed end inward it reads `fridge -> filler`; when an optional tall
      # unit is present, the same bank reads `fridge -> tall -> filler`. At a
    # non-refrigerator terminal the order is `tall -> filler`, keeping trim
    # on the working-counter side of the full-height unit. A run joined at both ends (the
    # back of a U) uses whichever terminal requires the least movement; outside
    # that refrigerator exception it still never leaves the filler or optional
    # tall unit in the middle. Manual reflow does not call this helper, so
    # authored openings and deliberate filler positions remain untouched.
    def terminalize_generated_base_fillers!(runs, joins, modules)
      module_index = {}
      Array(modules).each do |entry|
        module_index[entry['id'].to_s] = entry if entry.is_a?(Hash)
      end

      Array(runs).each do |run|
        base = ((run['levels'] || {})['base'] || {})
        ids = Array(base['module_ids_start_to_end']).map(&:to_s)
        next if ids.empty?

        filler_ids = ids.select do |id|
          entry = module_index[id]
          entry && entry['level'].to_s == 'base' && entry['kind'].to_s == 'filler'
        end
        tall_ids = generated_optional_tall_ids(ids, module_index)
        next if filler_ids.empty? && tall_ids.empty?

        unless filler_ids.empty?
          ids = absorb_internal_generated_fillers!(
            ids, filler_ids, module_index, modules
          )
        end
        filler_ids = ids.select do |id|
          entry = module_index[id]
          entry && entry['level'].to_s == 'base' && entry['kind'].to_s == 'filler'
        end
        tall_ids = generated_optional_tall_ids(ids, module_index)

        real_ids = ids.reject do |id|
          filler_ids.include?(id) || tall_ids.include?(id)
        end
        refrigerator_terminal = refrigerator_terminal_end(ids, module_index)
        anchor_ids = filler_ids.empty? ? tall_ids : filler_ids
        terminal = preferred_generated_filler_end(
          run['id'], ids, anchor_ids, joins, module_index
        )
        reordered = reorder_generated_terminal_sequence(
          real_ids, filler_ids, tall_ids, module_index, terminal,
          refrigerator_terminal
        )
        base['module_ids_start_to_end'] = reordered
      end
      runs
    end

    # The straight planner has no recipe graph or module ids yet, so apply the
    # terminal rule directly to its generated slots. From the exposed end
      # inward, a refrigerator-bearing run reads `fridge -> tall -> filler` when
    # an optional tall bank is present. Manual reflow never calls the generated
    # planner path and must preserve authored order.
    def terminalize_linear_generated_fillers!(slots)
      filler_slots = Array(slots).select do |slot|
        slot.is_a?(Hash) && slot['kind'].to_s == 'filler'
      end
      tall_slots = Array(slots).select do |slot|
        slot.is_a?(Hash) && slot['level'].to_s == 'tall' &&
          slot['kind'].to_s != 'refrigeration'
      end
      return slots if filler_slots.empty? && tall_slots.empty?

      real_slots = Array(slots).reject do |slot|
        slot.is_a?(Hash) &&
          (slot['kind'].to_s == 'filler' ||
           (slot['level'].to_s == 'tall' && slot['kind'].to_s != 'refrigeration'))
      end
      refrigerator_at_start = !real_slots.empty? &&
                              real_slots.first['kind'].to_s == 'refrigeration'
      refrigerator_at_end = !real_slots.empty? &&
                            real_slots.last['kind'].to_s == 'refrigeration'
      unless refrigerator_at_start ^ refrigerator_at_end
        # Linear generation normally always has a refrigerator. Keep this
        # fallback deterministic for low-level callers that provide only an
        # optional tall unit: the exposed terminal is the end of the lineup.
        slots.replace(real_slots + filler_slots + tall_slots) unless tall_slots.empty?
        return slots
      end

      if refrigerator_at_start
        fridge_count = real_slots.take_while do |slot|
          slot['kind'].to_s == 'refrigeration'
        end.length
        prefix = real_slots[0, fridge_count]
        suffix = real_slots[fridge_count..-1] || []
      else
        fridge_count = real_slots.reverse.take_while do |slot|
          slot['kind'].to_s == 'refrigeration'
        end.length
        split = real_slots.length - fridge_count
        prefix = real_slots[0, split] || []
        suffix = real_slots[split, fridge_count] || []
      end
      reordered = if refrigerator_at_start
                    prefix + tall_slots + filler_slots + suffix
                  else
                    prefix + filler_slots + tall_slots + suffix
                  end
      slots.replace(reordered)
    end

    def generated_optional_tall_ids(ids, module_index)
      Array(ids).select do |id|
        entry = module_index[id]
        entry && entry['level'].to_s == 'tall' &&
          entry['kind'].to_s != 'refrigeration'
      end
    end

    # Rebuild one generated run while keeping the run's start-to-end
    # orientation. `terminal` is the exposed side in that orientation. The
    # refrigerator branch intentionally inserts the optional tall before the
    # filler from the exposed side; the ordinary terminal branch likewise keeps
    # the tall unit outermost and places filler on its working-counter side.
    def reorder_generated_terminal_sequence(real_ids, filler_ids, tall_ids,
                                             module_index, terminal,
                                             refrigerator_terminal)
      if refrigerator_terminal == terminal
        if terminal == 'start'
          fridge_count = real_ids.take_while do |id|
            entry = module_index[id]
            entry && entry['kind'].to_s == 'refrigeration'
          end.length
          return real_ids if fridge_count.zero?

          prefix = real_ids[0, fridge_count]
          suffix = real_ids[fridge_count..-1] || []
          return prefix + tall_ids + filler_ids + suffix
        end

        fridge_count = real_ids.reverse.take_while do |id|
          entry = module_index[id]
          entry && entry['kind'].to_s == 'refrigeration'
        end.length
        return real_ids if fridge_count.zero?

        split = real_ids.length - fridge_count
        prefix = real_ids[0, split] || []
        suffix = real_ids[split, fridge_count] || []
        return prefix + filler_ids + tall_ids + suffix
      end

      if terminal == 'start'
        tall_ids + filler_ids + real_ids
      else
        real_ids + filler_ids + tall_ids
      end
    end

    # Place a surviving filler immediately inside the refrigerator group at
    # the selected exposed terminal. The run ids remain geometric
    # start-to-end ids; only the terminal sequence changes.
    def place_generated_fillers_after_refrigerator(real_ids, filler_ids,
                                                   module_index, terminal)
      if terminal == 'start'
        fridge_count = real_ids.take_while do |id|
          entry = module_index[id]
          entry && entry['kind'].to_s == 'refrigeration'
        end.length
        return real_ids if fridge_count.zero?

        prefix = real_ids[0, fridge_count]
        suffix = real_ids[fridge_count..-1] || []
      else
        fridge_count = real_ids.reverse.take_while do |id|
          entry = module_index[id]
          entry && entry['kind'].to_s == 'refrigeration'
        end.length
        return real_ids if fridge_count.zero?

        split = real_ids.length - fridge_count
        prefix = real_ids[0, split] || []
        suffix = real_ids[split, fridge_count] || []
      end
      prefix + filler_ids + suffix
    end

    def absorb_internal_generated_fillers!(ids, filler_ids, module_index, modules)
      filler_ids.each do |filler_id|
        position = ids.index(filler_id)
        next if position.nil? || position.zero? || position == ids.length - 1

        filler = module_index[filler_id]
        next if filler.nil?

        neighbour_id = generated_filler_storage_neighbour(
          ids, position, filler, module_index
        )
        next if neighbour_id.nil?

        neighbour = module_index[neighbour_id]
        current = Float(neighbour['width_mm'])
        combined = current + Float(filler['width_mm'])
        promoted = (CABINET_WIDTHS & C::WALL_CATALOG_WIDTHS).select do |width|
          width >= current - 0.001 && width <= combined + 0.001
        end.max || current
        custom_tail = combined - Float(promoted)

        neighbour['width_mm'] = Float(promoted)
        if custom_tail > 0.001
          filler['width_mm'] = custom_tail
          next
        end
        ids.delete_at(position)
        modules.delete(filler)
        module_index.delete(filler_id)
      end
      ids
    end

    # Search only through the contiguous storage partition that contains the
    # filler. Crossing an appliance to absorb trim would move that work centre,
    # defeating the reason for absorbing the filler in the first place.
    def generated_filler_storage_neighbour(ids, position, filler, module_index)
      candidates = []
      [-1, 1].each do |direction|
        distance = 1
        loop do
          candidate_position = position + (direction * distance)
          break if candidate_position < 0 || candidate_position >= ids.length

          entry = module_index[ids[candidate_position]]
          break if entry.nil?
          kind = entry['kind'].to_s
          break unless %w[storage filler].include?(kind)
          if kind == 'storage' && entry['level'].to_s == 'base' &&
             entry['terminal_compact'] != true &&
             entry['compact_one_drawer'] != true
            combined = Float(entry['width_mm']) + Float(filler['width_mm'])
            if combined <= 800.0 + 0.001
              candidates << [distance, direction == -1 ? 0 : 1, entry['id'].to_s]
            end
          end
          distance += 1
        end
      end
      choice = candidates.min
      choice.nil? ? nil : choice[2]
    end

    def preferred_generated_filler_end(run_id, ids, filler_ids, joins,
                                       module_index = nil)
      # A generated refrigerator is itself an exterior anchor. If a residual
      # filler survives the flexible-storage absorption pass, keep it directly
      # inside that refrigerator. This matters for a galley (which has no
      # corner join) and makes the L rule explicit instead of relying only on
      # the join's opposite-corner calculation.
      refrigerator_terminal = refrigerator_terminal_end(ids, module_index)
      return refrigerator_terminal unless refrigerator_terminal.nil?

      joined = []
      Array(joins).each do |join|
        ends = join['run_ends'].is_a?(Hash) ? join['run_ends'] : {}
        value = ends[run_id.to_s].to_s
        case value
        when 'start', 'end'
          joined << value
        when 'both'
          joined.concat(%w[start end])
        end
      end
      joined.uniq!

      return 'end' if joined.include?('start') && !joined.include?('end')
      return 'start' if joined.include?('end') && !joined.include?('start')

      indexes = filler_ids.map { |id| ids.index(id) }.compact
      return 'end' if indexes.empty?

      distance_to_start = indexes.min
      distance_to_end = ids.length - 1 - indexes.max
      distance_to_start <= distance_to_end ? 'start' : 'end'
    end

    def refrigerator_terminal_end(ids, module_index)
      return nil unless module_index.is_a?(Hash)

      real_ids = ids.reject do |id|
        entry = module_index[id]
        entry.nil? || entry['kind'].to_s == 'filler' ||
          (entry['level'].to_s == 'tall' && entry['kind'].to_s != 'refrigeration')
      end
      fridge_indexes = real_ids.each_index.select do |index|
        entry = module_index[real_ids[index]]
        entry && entry['kind'].to_s == 'refrigeration'
      end
      return nil if fridge_indexes.empty?

      return 'start' if fridge_indexes.first.zero?
      return 'end' if fridge_indexes.last == real_ids.length - 1

      nil
    end

    # =========================================================================
    # Corner wall cabinets
    # =========================================================================

    # A normal wall cabinet is still planned against the base seams, but an
    # inside corner is a two-dimensional condition: a row of shallow boxes
    # cannot close the void left by the two perpendicular wall bands. The
    # automatic family is a versioned straight blind-return wall assembly. Its
    # current profile reserves 875 mm on the owner, keeps a 389 mm finished body
    # on the normal rear datum, and reserves 475 mm on the neighbouring run for
    # the shaped return. It is not a diagonal or carousel corner. Unprofiled
    # saved 880 x 389 cabinets remain on their legacy rectangular contract.
    #
    # `for_generation` leaves the ordinary wall-band takeoffs in place while
    # LayoutUpperPlanner partitions the non-corner wall space. The special span
    # is then appended and the owner's final wall takeoff is opened to zero.
    # Reflow and load repair call this with false because their saved recipe
    # already carries the final zero owner takeoff and corner span.
    def prepare_corner_wall_modules!(runs, joins, modules, dims, for_generation,
                                     variant_seed = nil, preferences = nil)
      records = Hash.new { |hash, key| hash[key] = [] }
      return records unless runs.is_a?(Array) && joins.is_a?(Array) && modules.is_a?(Array)

      module_index = {}
      modules.each do |entry|
        module_index[entry['id'].to_s] = entry if entry.is_a?(Hash)
      end

      joins.each do |join|
        next unless join['type'].to_s == 'inside_corner'

        levels = join['levels'].is_a?(Hash) ? join['levels'] : {}
        authored_wall = levels['wall'].is_a?(Hash) ? levels['wall'] : {}
        authored_corner = module_index[authored_wall['module_id'].to_s]
        next if authored_corner && authored_corner['corner_profile'].to_s == 'square_wall_600_v1'
        base = levels['base'].is_a?(Hash) ? levels['base'] : {}
        next unless %w[blind_corner corner_cabinet].include?(base['solution'].to_s)

        run_ids = Array(join['run_ids']).map(&:to_s)
        next if run_ids.empty?
        owner = (base['owner_run_id'] || run_ids.first).to_s
        next unless run_ids.include?(owner)

        wall = levels['wall'] = (levels['wall'].is_a?(Hash) ? levels['wall'] : {})
        wall['solution'] = 'blind_corner'
        wall['owner_run_id'] = owner
        takeoffs = wall['takeoff_mm'] = (wall['takeoff_mm'].is_a?(Hash) ? wall['takeoff_mm'] : {})
        module_id = wall['module_id'].to_s
        module_id = "#{join['id']}W" if module_id.empty?
        if module_index[module_id] && module_index[module_id]['level'].to_s != 'wall'
          module_id = "#{join['id']}WALL"
        end
        entry = module_index[module_id]
        profile = wall_blind_corner_profile(entry, for_generation)
        door_width = if current_wall_blind_corner_profile?(profile)
                       wall_blind_corner_door_width(
                         entry, variant_seed,
                         preferences.is_a?(Hash) ? preferences['corner_access'] : nil
                       )
                     else
                       WALL_BLIND_CORNER_DOOR_WIDTH_MM
                     end
        side = corner_wall_side_mm(dims, join, profile, entry)
        body_depth = corner_wall_body_depth_mm(dims, profile, entry)
        projection = corner_wall_projection_mm(dims, profile, entry)
        # The wall blind-corner assembly is a fixed catalog product. Its owner
        # span and perpendicular return must never be stretched to inherit a
        # base-corner footprint; the ordinary cabinet beside it absorbs the
        # differing base seam through a stock width plus a fitting strip.
        height = if current_wall_blind_corner_profile?(profile)
                   WALL_BLIND_CORNER_HEIGHT_MM
                 else
                   Float((entry && entry['height_mm']) || dims['wall_cabinet_height_mm'])
                 end
        run_ids.each do |run_id|
          takeoffs[run_id] = if current_wall_blind_corner_profile?(profile)
                               run_id == owner ? 0.0 : projection
                             else
                               projection
                             end
        end

        owner_run = runs.detect { |run| run['id'].to_s == owner }
        next if owner_run.nil?

        owner_end = (join['run_ends'] || {})[owner].to_s
        interval = if owner_end == 'start'
                     [0.0, side]
                   else
                     [Float(owner_run['clear_length_mm']) - side,
                      Float(owner_run['clear_length_mm'])]
                   end
        if interval[0] < -0.001 || interval[1] > Float(owner_run['clear_length_mm']) + 0.001 ||
           corner_wall_overlaps_tall?(owner_run, joins, modules, interval)
          wall['solution'] = 'open_corner'
          wall.delete('owner_run_id')
          wall.delete('module_id')
          remove_corner_wall_module!(owner_run, modules, module_index, module_id)
          next
        end

        wall['module_id'] = module_id
        wall['corner_side_mm'] = side
        wall['corner_projection_mm'] = projection
        takeoffs[owner] = 0.0 unless for_generation

        if entry.nil?
          entry = {
            'id' => module_id, 'run_id' => owner, 'level' => 'wall',
            'kind' => 'blind_corner', 'front' => 'blind', 'width_mm' => side,
            'height_mm' => height,
            'depth_mm' => body_depth,
            'drawers' => 0, 'shelves' => 3,
            'handedness' => LayoutLPlanner.corner_hinge(owner_end),
            'mirrors_base_module_id' => nil
          }
          modules << entry
          module_index[module_id] = entry
        else
          entry['run_id'] = owner
          entry['level'] = 'wall'
          entry['kind'] = 'blind_corner'
          entry['front'] = 'blind'
          entry['width_mm'] = side
          entry['height_mm'] = height
          entry['depth_mm'] = body_depth
          entry['drawers'] = 0
          entry['shelves'] = 3
          entry['handedness'] = LayoutLPlanner.corner_hinge(owner_end)
          entry['mirrors_base_module_id'] = nil
          entry.delete('occupies_levels')
        end
        stamp_wall_blind_corner_profile!(
          entry, profile, projection, door_width
        )

        stale_wall = !for_generation && corner_wall_span_conflict?(owner_run, interval)
        record = { 'join' => join, 'owner_run_id' => owner,
                   'owner_end' => owner_end, 'module' => entry,
                   'interval_mm' => interval, 'side_mm' => side,
                   'projection_mm' => projection, 'profile' => profile,
                   'needs_replan' => stale_wall }
        records[owner] << record

        # A saved recipe may have the module record but not the special span
        # (for example a build created before this rule shipped). Bring the
        # existing band up to the same structural contract before reflow.
        attach_corner_wall_segment!(owner_run, record) unless for_generation || stale_wall
      end

      records
    end

    # Older L/U recipes can have one ordinary wall span running through the
    # square that the new corner module owns. Do not splice a second span into
    # that invalid geometry: the parser quite correctly rejects overlapping
    # spans. Mark the run for a clean re-plan from its current base seams.
    def corner_wall_span_conflict?(run, interval)
      level = ((run['levels'] || {})['wall'] || {})
      spans = level['spans_mm']
      return true unless spans.is_a?(Array) && !spans.empty?

      spans.any? do |span|
        first = Float(span[0])
        last = Float(span[1])
        exact = (first - interval[0]).abs <= 0.001 &&
                (last - interval[1]).abs <= 0.001
        overlap = [last, interval[1]].min - [first, interval[0]].max
        overlap > 0.001 && !exact
      end
    end

    # Versioned wall blind-corner contract. The current assembly reserves
    # 875 mm along its owning wall and projects 475 mm along the perpendicular
    # wall, but its ordinary rear-placement depth remains 389 mm. Keeping those
    # datums separate is essential: using 475 as depth_mm moves the 370 mm frame
    # away from the wall, while using 389 as the takeoff makes the return collide
    # with the neighbouring cabinet.
    WALL_BLIND_CORNER_PROFILE = 'wall_blind_corner_875_v2'.freeze
    WALL_BLIND_CORNER_PRODUCT_MODEL = '875 mm Wall Blind-Corner Assembly'.freeze
    WALL_BLIND_CORNER_WIDTH_MM = 875.0
    WALL_BLIND_CORNER_FRAME_WIDTH_MM = 800.0
    WALL_BLIND_CORNER_SETBACK_MM = 75.0
    WALL_BLIND_CORNER_SYSTEM_DEPTH_MM = 370.0
    WALL_BLIND_CORNER_DEPTH_MM = 389.0
    WALL_BLIND_CORNER_PROJECTION_MM = 475.0
    WALL_BLIND_CORNER_HEIGHT_MM = 800.0
    WALL_BLIND_CORNER_NARROW_DOOR_WIDTH_MM = 300.0
    WALL_BLIND_CORNER_DOOR_WIDTH_MM = 400.0
    WALL_BLIND_CORNER_SUPPORTED_DOOR_WIDTHS_MM = [
      WALL_BLIND_CORNER_NARROW_DOOR_WIDTH_MM,
      WALL_BLIND_CORNER_DOOR_WIDTH_MM
    ].freeze
    WALL_BLIND_CORNER_COVER_STOCK_WIDTH_MM = 620.0
    WALL_BLIND_CORNER_REVEAL_MM = 2.0
    WALL_BLIND_CORNER_NARROW_FIXED_COVER_WIDTH_MM = 498.0
    WALL_BLIND_CORNER_FIXED_COVER_WIDTH_MM = 398.0
    WALL_BLIND_CORNER_FILLER_DEPTH_MM = 85.0
    WALL_BLIND_CORNER_FITTING_CLEARANCE_MM = 1.0

    # Existing saved cabinets retain their former rectangular 880 x 389
    # behavior. An explicit profile makes the compatibility boundary durable
    # after the repaired recipe has been saved again.
    WALL_BLIND_CORNER_LEGACY_PROFILE = 'wall_blind_corner_880_legacy'.freeze
    WALL_BLIND_CORNER_LEGACY_PRODUCT_MODEL = 'ME 3002'.freeze
    WALL_BLIND_CORNER_LEGACY_WIDTH_MM = 880.0
    WALL_BLIND_CORNER_LEGACY_DEPTH_MM = 389.0

    # Compatibility names retained for current callers. They describe the
    # current product's owner span and ordinary finished body depth; callers
    # needing the perpendicular reservation must use WALL_CORNER_PROJECTION_MM.
    WALL_CORNER_WIDTH_MM = WALL_BLIND_CORNER_WIDTH_MM
    WALL_CORNER_DEPTH_MM = WALL_BLIND_CORNER_DEPTH_MM
    WALL_CORNER_PROJECTION_MM = WALL_BLIND_CORNER_PROJECTION_MM

    def wall_blind_corner_profile(entry, for_generation)
      profile = entry.is_a?(Hash) ? entry['blind_profile'].to_s : ''
      return WALL_BLIND_CORNER_PROFILE if profile == WALL_BLIND_CORNER_PROFILE
      return WALL_BLIND_CORNER_LEGACY_PROFILE if profile == WALL_BLIND_CORNER_LEGACY_PROFILE
      unless profile.empty?
        raise ArgumentError,
              "Unsupported wall blind-corner profile #{profile.inspect}."
      end

      product = entry.is_a?(Hash) ? entry['product_model'].to_s : ''
      return WALL_BLIND_CORNER_LEGACY_PROFILE if product == WALL_BLIND_CORNER_LEGACY_PRODUCT_MODEL

      for_generation ? WALL_BLIND_CORNER_PROFILE : WALL_BLIND_CORNER_LEGACY_PROFILE
    end

    def current_wall_blind_corner_profile?(profile)
      profile.to_s == WALL_BLIND_CORNER_PROFILE
    end

    def wall_blind_corner_door_width(entry = nil, variant_seed = nil,
                                     corner_access = nil)
      value = entry.is_a?(Hash) ? entry['blind_door_width_mm'] : nil
      if value.nil? && %w[300 400].include?(corner_access.to_s)
        value = corner_access.to_f
      end
      requested = if value.nil?
                    variant_seed.to_i.odd? ?
                      WALL_BLIND_CORNER_NARROW_DOOR_WIDTH_MM :
                      WALL_BLIND_CORNER_DOOR_WIDTH_MM
                  else
                    begin
                      Float(value)
                    rescue ArgumentError, TypeError
                      raise ArgumentError,
                            'Wall blind-corner door width must be numeric.'
                    end
                  end
      supported = WALL_BLIND_CORNER_SUPPORTED_DOOR_WIDTHS_MM.detect do |width|
        (requested - width).abs <= 0.001
      end
      return supported unless supported.nil?

      raise ArgumentError,
            "Wall blind-corner door width must be 300 or 400 mm, not #{requested}."
    end

    def wall_blind_corner_fixed_cover_width(door_width)
      WALL_BLIND_CORNER_FRAME_WIDTH_MM - door_width.to_f -
        WALL_BLIND_CORNER_REVEAL_MM
    end

    # How far the corner assembly reaches along the NEIGHBOURING run.
    def corner_wall_projection_mm(dims = nil, profile = WALL_BLIND_CORNER_PROFILE, entry = nil)
      if current_wall_blind_corner_profile?(profile)
        value = entry && entry['corner_projection_mm']
        value.nil? ? WALL_BLIND_CORNER_PROJECTION_MM : Float(value)
      else
        WALL_BLIND_CORNER_LEGACY_DEPTH_MM
      end
    end

    # Ordinary finished body depth used by rear-placement code.
    def corner_wall_body_depth_mm(dims = nil, profile = WALL_BLIND_CORNER_PROFILE, entry = nil)
      return WALL_BLIND_CORNER_DEPTH_MM if current_wall_blind_corner_profile?(profile)
      WALL_BLIND_CORNER_LEGACY_DEPTH_MM
    end

    # How much wall the corner cabinet consumes along its OWN run.
    def corner_wall_side_mm(dims = nil, join = nil, profile = WALL_BLIND_CORNER_PROFILE, entry = nil)
      if current_wall_blind_corner_profile?(profile)
        value = entry && entry['width_mm']
        value.nil? ? WALL_BLIND_CORNER_WIDTH_MM : Float(value)
      else
        WALL_BLIND_CORNER_LEGACY_WIDTH_MM
      end
    end

    def stamp_wall_blind_corner_profile!(entry, profile, projection,
                                         door_width = nil)
      entry['blind_profile'] = profile
      resolved_door_width = current_wall_blind_corner_profile?(profile) ?
                              wall_blind_corner_door_width(
                                'blind_door_width_mm' => door_width
                              ) : WALL_BLIND_CORNER_DOOR_WIDTH_MM
      entry['blind_door_width_mm'] = resolved_door_width
      entry['system_depth_mm'] = WALL_BLIND_CORNER_SYSTEM_DEPTH_MM
      entry['corner_projection_mm'] = projection
      if current_wall_blind_corner_profile?(profile)
        control_span = Float(entry['width_mm'] || WALL_BLIND_CORNER_WIDTH_MM)
        frame_width = control_span - WALL_BLIND_CORNER_SETBACK_MM
        entry['product_model'] = WALL_BLIND_CORNER_PRODUCT_MODEL
        entry['frame_width_mm'] = frame_width
        entry['corner_setback_mm'] = WALL_BLIND_CORNER_SETBACK_MM
        entry['cover_panel_stock_width_mm'] = WALL_BLIND_CORNER_COVER_STOCK_WIDTH_MM
        entry['cover_panel_fixed_width_mm'] =
          frame_width - resolved_door_width - WALL_BLIND_CORNER_REVEAL_MM
        entry['filler_depth_mm'] = WALL_BLIND_CORNER_FILLER_DEPTH_MM +
                                   (Float(projection) - WALL_BLIND_CORNER_PROJECTION_MM)
        entry['fitting_clearance_mm'] = WALL_BLIND_CORNER_FITTING_CLEARANCE_MM
      else
        entry['product_model'] = WALL_BLIND_CORNER_LEGACY_PRODUCT_MODEL
        %w[frame_width_mm corner_setback_mm cover_panel_stock_width_mm
           cover_panel_fixed_width_mm filler_depth_mm fitting_clearance_mm].each do |key|
          entry.delete(key)
        end
      end
      entry
    end

    def corner_wall_overlaps_tall?(run, joins, modules, interval)
      base = (run['levels'] || {})['base'] || {}
      ids = base['module_ids_start_to_end'] || []
      cursor = base_takeoff_for(run, joins)
      ids.any? do |id|
        entry = modules.detect { |item| item['id'].to_s == id.to_s }
        next false if entry.nil?

        first = cursor
        last = cursor + Float(entry['width_mm'])
        cursor = last
        entry['level'].to_s == 'tall' &&
          [interval[1], last].min - [interval[0], first].max > 0.001
      end
    end

    def remove_corner_wall_module!(run, modules, module_index, module_id)
      ids = ((run['levels'] || {})['wall'] || {})['module_ids_start_to_end']
      if module_id && ids.is_a?(Array)
        ids.delete(module_id.to_s)
      end
      return if module_id.nil?

      modules.delete_if do |entry|
        entry['id'].to_s == module_id.to_s && entry['level'].to_s == 'wall'
      end
      module_index.delete(module_id.to_s)
    end

    # Wall planner's ordinary band excludes the corner square even after the
    # final recipe opens the owner's takeoff to zero for the special module.
    def corner_wall_planning_band(run, joins, default_start, default_end, dims)
      start_mm = Float(default_start)
      end_mm = Float(default_end)
      (joins || []).each do |join|
        next unless join['type'].to_s == 'inside_corner'

        wall = ((join['levels'] || {})['wall'] || {})
        next unless %w[blind_corner corner_cabinet open_corner].include?(wall['solution'].to_s)
        next unless (join['run_ids'] || []).map(&:to_s).include?(run['id'].to_s)

        # Only the run that OWNS the corner cabinet has to hold its full width
        # clear -- that is where the corner span is appended. The neighbouring
        # run merely clears the cabinet's projection into the room, which is
        # already in default_start/default_end from the wall takeoff.
        next unless wall['owner_run_id'].to_s == run['id'].to_s

        side = Float(wall['corner_side_mm'] || corner_wall_side_mm(dims, join))
        case (join['run_ends'] || {})[run['id'].to_s].to_s
        when 'start' then start_mm = [start_mm, side].max
        when 'end' then end_mm = [end_mm, Float(run['clear_length_mm']) - side].min
        when 'both'
          start_mm = [start_mm, side].max
          end_mm = [end_mm, Float(run['clear_length_mm']) - side].min
        end
      end
      [start_mm, end_mm]
    end

    # Plan the ordinary wall spans first, then add each structural square as a
    # separate span. The special span is deliberately not a reservation: the
    # corner module consumes it, while reservations are only for space where a
    # wall cabinet may not be built.
    def plan_corner_aware_wall_level(run, modules, positions, reservations, dims,
                                     policy, id_prefix, band_start, band_end, records,
                                     preferences = nil)
      records = Array(records)
      level, ordinary = LayoutUpperPlanner.plan(
        run, modules, positions, reservations, dims, policy, id_prefix,
        band_start, band_end, preferences
      )

      if level.nil? && records.empty?
        return [nil, []]
      end

      if level.nil?
        level = {
          'cabinet_depth_mm' => dims['wall_cabinet_depth_mm'],
          'mount_height_mm' => dims['wall_mount_height_mm'],
          'reservations' => C.deep_copy(reservations),
          'spans_mm' => [], 'module_ids_start_to_end' => [],
          'alignment' => { 'policy' => policy, 'achieved' => 'none', 'exceptions' => [] }
        }
      end

      normal_spans = Array(level['spans_mm']).map { |span| span.map { |value| Float(value) } }
      normal_ids = Array(level['module_ids_start_to_end'])
      # Partition the ordinary module ids before adding structural corner
      # spans.  Walking one shared cursor after sorting the spans is fragile:
      # a corner at either end changes the span order, while the ordinary
      # planner's ids still describe each original span independently.
      normal_segment_ids = []
      normal_index = 0
      planned_entries = Array(ordinary) + Array(modules)
      normal_spans.each do |span|
        expected = span[1] - span[0]
        consumed = 0.0
        segment_ids = []
        while normal_index < normal_ids.length && consumed < expected - 0.001
          id = normal_ids[normal_index]
          entry = planned_entries.detect { |item| item['id'].to_s == id.to_s }
          break if entry.nil?

          segment_ids << id
          consumed += Float(entry['width_mm'])
          normal_index += 1
        end
        unless (consumed - expected).abs <= 0.001
          raise ArgumentError,
                "Run #{run['id']} wall span #{span.inspect} " \
                'could not be reassembled before adding its corner cabinet.'
        end
        normal_segment_ids << segment_ids
      end

      unless normal_index == normal_ids.length
        raise ArgumentError,
              "Run #{run['id']} has wall modules outside its ordinary planned spans."
      end

      segments = normal_spans.each_with_index.map do |span, index|
        { 'span' => span, 'record' => nil, 'module_ids' => normal_segment_ids[index] }
      end
      records.each do |record|
        segments << { 'span' => record['interval_mm'].map { |value| Float(value) },
                      'record' => record, 'module_ids' => [] }
      end
      segments.sort_by! { |segment| segment['span'][0] }

      ids = []
      segments.each do |segment|
        record = segment['record']
        if record
          ids << record['module']['id']
          record['join']['levels']['wall']['takeoff_mm'][record['owner_run_id']] = 0.0
          next
        end
        ids.concat(segment['module_ids'])
      end

      level['spans_mm'] = segments.map { |segment| segment['span'] }
      level['module_ids_start_to_end'] = ids
      [level, ordinary + records.map { |record| record['module'] }]
    end

    # Append a newly generated module to a recipe without duplicating an entry
    # already present in the graph (the load/reflow repair path has one).
    def append_unique_modules!(target, additions)
      known = target.each_with_object({}) { |entry, index| index[entry['id'].to_s] = true }
      additions.each do |entry|
        next if known[entry['id'].to_s]

        target << entry
        known[entry['id'].to_s] = true
      end
      target
    end

    def attach_corner_wall_segment!(run, record)
      level = (run['levels'] || {})['wall']
      return unless level.is_a?(Hash)
      return unless level['spans_mm'].is_a?(Array) && level['module_ids_start_to_end'].is_a?(Array)

      interval = record['interval_mm'].map { |value| Float(value) }
      spans = level['spans_mm']
      already = spans.any? do |span|
        (Float(span[0]) - interval[0]).abs <= 0.001 &&
          (Float(span[1]) - interval[1]).abs <= 0.001
      end
      spans.unshift(interval) unless already || record['owner_end'].to_s != 'start'
      spans << interval unless already || record['owner_end'].to_s == 'start'

      ids = level['module_ids_start_to_end']
      ids.delete(record['module']['id'])
      if record['owner_end'].to_s == 'start'
        ids.unshift(record['module']['id'])
      else
        ids << record['module']['id']
      end
    end

    def base_takeoff_for(run, joins)
      run_id = run['id'].to_s
      (joins || []).each do |join|
        next unless (join['run_ids'] || []).map(&:to_s).include?(run_id)

        base = ((join['levels'] || {})['base'] || {})
        takeoffs = base['takeoff_mm']
        next unless takeoffs.is_a?(Hash) && takeoffs.key?(run_id)

        # This helper is the start cursor for base positions. An end takeoff
        # shortens the usable length but does not shift the first cabinet;
        # returning it here made picked L corners at the opposite end report
        # full alignment as partial after the recipe parser recomputed seams.
        end_name = (join['run_ends'] || {})[run_id].to_s
        return Float(takeoffs[run_id]) if end_name == 'start'
      end
      0.0
    end

    def multi_surfaces(dims, joins)
      result = surfaces(dims)
      return result if joins.empty?

      result['worktop']['strategy'] = 'corner_piece_plus_slabs'
      result['worktop']['seams'] = joins.map { |j| { 'join_id' => j['id'], 'type' => 'butt' } }
      result
    end

    def multi_work_centers(modules)
      centers = { 'cooking' => nil }
      modules.each do |entry|
        case entry['kind']
        when 'refrigeration' then centers['refrigeration'] = { 'module_id' => entry['id'] }
        when 'sink'
          dishwasher_id = centers['cleanup'] &&
                          centers['cleanup']['dishwasher_module_id']
          centers['cleanup'] = { 'module_id' => entry['id'],
                                 'dishwasher_module_id' => dishwasher_id }
        when 'dishwasher'
          centers['cleanup'] ||= { 'module_id' => nil,
                                   'dishwasher_module_id' => nil }
          centers['cleanup']['dishwasher_module_id'] = entry['id']
        when 'oven', 'hob'
          # A tall oven is an additional full-height appliance, not the
          # countertop cooking centre. Keep the base oven/hob authoritative
          # for worktop cut-outs and sink/cooking separation metadata.
          centers['cooking'] = { 'module_id' => entry['id'] } if
            C.base_cooking_module?(entry)
        end
      end
      if centers['cooking'].nil?
        attached = modules.detect do |entry|
          C.base_cooking_module?(entry) && entry['cooktop_model'].is_a?(Hash)
        end
        centers['cooking'] = { 'module_id' => attached['id'] } unless attached.nil?
      end
      centers
    end

    # Module positions along one leg, offset by that leg's corner takeoff.
    def leg_positions(run, modules, takeoff, modules_are_ordered = false)
      cursor = Float(takeoff)
      result = {}
      ordered = if modules_are_ordered
                  modules
                else
                  run['levels']['base']['module_ids_start_to_end'].map do |id|
                    modules.detect { |item| item['id'] == id }
                  end.compact
                end
      ordered.each do |entry|

        width = Float(entry['width_mm'])
        result[entry['id']] = { 'start' => cursor, 'end' => cursor + width }
        cursor += width
      end
      result
    end

    def l_surfaces(dims)
      result = surfaces(dims)
      result['worktop']['strategy'] = 'corner_piece_plus_slabs'
      result['worktop']['seams'] = [{ 'join_id' => 'C1', 'type' => 'butt' }]
      result
    end

    def l_name(runs)
      long = runs[0]['clear_length_mm'].round
      short = runs[1]['clear_length_mm'].round
      "L Kitchen #{long} x #{short}"
    end

    # Recipe fields shared by the linear and L paths.
    def envelope(request, settings, _dims)
      {
        'schema_id' => C::SCHEMA_ID,
        'recipe_version' => C::RECIPE_VERSION,
        'category' => CATEGORY,
        'coordinate_frame' => {
          'units' => 'mm', 'origin' => 'layout_root_local', 'floor_plane' => 'XY',
          'up_axis' => [0, 0, 1], 'transforms_resolved' => true
        },
        'orientation' => {
          'requested_rotation_deg' => 0, 'requested_mirror' => false,
          'builder_must_reapply' => false
        },
        'rulesets' => C.value_of(request, 'profiles') || {},
        'room_input' => room_input_from_request(request),
        'input_audit' => C.value_of(request, 'input_audit') || [],
        'build_settings' => settings
      }
    end

    def room_input_from_request(request)
      runs = C.value_of(request, 'runs') || []
      room = C.value_of(request, 'room')
      room = {} unless room.is_a?(Hash)
      result = {
        'mode' => C.value_of(request, 'acquisition_mode'),
        'room_side_confirmed' => runs.all? do |run|
          C.value_of(run, 'room_facing_normal_status').to_s == 'user_confirmed'
        end,
        # Keep the normalized room evidence on the authoritative recipe. The
        # planner may not yet use every obstacle/route for path finding, but
        # dropping it here makes a save/load round trip falsely claim those
        # constraints were never supplied.
        'boundary' => C.deep_copy(C.value_of(room, 'boundary')),
        'openings' => C.deep_copy(C.value_of(room, 'openings') || []),
        'obstacles' => C.deep_copy(C.value_of(room, 'obstacles') || []),
        'traffic_routes' => C.deep_copy(
          C.value_of(room, 'traffic_routes') || []
        )
      }
      topology = C.value_of(request, 'topology')
      reference = topology.is_a?(Hash) ? C.value_of(topology, 'line_reference') : nil
      result['line_reference'] = reference.to_s unless reference.nil? || reference.to_s.empty?
      elevation = floor_elevation_from_topology(topology)
      result['floor_elevation_mm'] = elevation unless elevation.nil?
      result
    end

    # Picked lines may sit above model Z = 0 (a slab, a raised floor, another
    # storey). The recipe stays in layout-root-local coordinates; this datum
    # says where that root's floor plane sits in the model.
    def floor_elevation_from_topology(topology)
      return nil unless topology.is_a?(Hash)

      raw = C.value_of(topology, 'floor_elevation_mm')
      return nil if raw.nil?

      value = Float(raw)
      value.finite? ? value : nil
    rescue ArgumentError, TypeError
      puts "[Kitchen Crafter] ignoring invalid floor elevation in the picked lines."
      nil
    end

    def validated_length(value)
      raise ArgumentError, 'The run needs a length.' if value.nil?

      begin
        number = Float(value)
      rescue ArgumentError, TypeError, RangeError
        raise ArgumentError, 'run length must be numeric.'
      end
      raise ArgumentError, 'run length must be finite.' unless number.finite?

      length = number.round
      unless length >= MIN_RUN_MM && length <= MAX_RUN_MM
        raise ArgumentError,
              "run length must be between #{MIN_RUN_MM} and #{MAX_RUN_MM} mm."
      end

      length
    end

    # An existing kitchen owns the dimensions it was cut from.
    #
    # The dialog publishes only the three live construction thicknesses, and
    # resolved_settings fills every key it is NOT given from DEFAULT_DIMENSIONS.
    # Handing it the dialog's hash alone therefore re-stamped a stored recipe
    # with whatever this build's defaults happen to be: while the shipped
    # numbers matched what old recipes carried this was invisible, but raising
    # the wall and tall heights turned it into a silent rewrite - nudging one
    # base cabinet's width grew every tall and wall unit in the model by 200 mm,
    # with the cut list following. Start from what the recipe already carries and
    # let the live thicknesses overlay it.
    def manual_settings(given, stored)
      return stored unless given.is_a?(Hash)

      stored_dims = stored.is_a?(Hash) ? stored['resolved_dimensions'] : nil
      return given unless stored_dims.is_a?(Hash)

      merged = C.deep_copy(given)
      dims = C.deep_copy(stored_dims)
      incoming = merged['resolved_dimensions']
      incoming.each_pair { |key, value| dims[key] = value } if incoming.is_a?(Hash)
      merged['resolved_dimensions'] = dims
      merged
    end

    def resolved_settings(build_settings)
      given = build_settings.is_a?(Hash) ? C.deep_copy(build_settings) : {}
      dims = C.value_of(given, 'resolved_dimensions')
      dims = {} unless dims.is_a?(Hash)
      merged = C.deep_copy(DEFAULT_DIMENSIONS)
      normalize_dimension_overrides(dims).each_pair do |key, value|
        merged[key] = value
      end

      merged['wall_mount_height_mm'] ||=
        C.resolve_wall_mount_height(merged['wall_top_alignment'], merged)
      given['resolved_dimensions'] = merged
      given['style_id'] = (given['style_id'] || 'scandi').to_s
      given['builder_contract_version'] = 1
      given
    end

    def normalize_dimension_overrides(raw)
      raw.each_with_object({}) do |(key, value), normalized|
        name = key.to_s
        unless RESOLVED_DIMENSION_KEYS.include?(name)
          raise ArgumentError, "Unknown resolved dimension #{name.inspect}."
        end

        if name.end_with?('_mm')
          begin
            value = Float(value)
          rescue ArgumentError, TypeError, RangeError
            raise ArgumentError, "Resolved dimension #{name} must be numeric."
          end
          unless value.finite? && value > 0.0 && value <= MAX_RUN_MM
            raise ArgumentError,
                  "Resolved dimension #{name} must be finite, positive, and no more than #{MAX_RUN_MM} mm."
          end
        end
        normalized[name] = value
      end
    end

    # =========================================================================
    # Milestone 8: candidate generation
    # =========================================================================

    # Several distinct candidates from one request, ordered best-first by their
    # validation reports: fewest errors, then strong warnings, then advisories.
    # Seeded diversity never bypasses a constraint - every candidate passed the
    # same pipeline - and duplicates (different seeds, same lineup) are folded.
    def candidates(request, build_settings = nil, count = 4)
      base_seed = candidate_seed(request)
      seen = {}
      results = []

      (count * 3).times do |offset|
        break if results.length >= count

        attempt = C.deep_copy(request)
        attempt['seed'] = base_seed + offset
        begin
          recipe = generate(attempt, build_settings)
        rescue ArgumentError => e
          # A seed variant that cannot be planned is expected during the search,
          # but it is still reported once so a systematic failure is visible.
          report_rescue('layout_planner.rb:variant_search', e)
          next
        end
        key = recipe['modules'].map do |m|
          [m['run_id'], m['kind'], m['width_mm'], m['front'], m['fixture_model'],
           m['cooktop_model'], m['drawer_profile']]
        end.inspect
        next if seen.key?(key)

        seen[key] = true
        report = LayoutValidator.validate(recipe)
        results << { 'recipe' => recipe, 'report' => report,
                     'seed' => attempt['seed'] }
      end

      results.sort_by do |entry|
        counts = entry['report']['counts']
        [counts['error'], counts['strong_warning'], counts['advisory']]
      end
    end

    # `candidates` is also used by native callers that already have a request
    # hash but have not gone through PlanningRequest.normalize. Do not let a
    # fractional, non-finite, or junk seed silently become a different integer
    # variant through `to_i`.
    def candidate_seed(request)
      raw = C.value_of(request, 'seed')
      return 1 if raw.nil?

      begin
        number = Float(raw)
      rescue ArgumentError, TypeError, RangeError
        raise ArgumentError, 'seed must be numeric.'
      end
      raise ArgumentError, 'seed must be finite.' unless number.finite?

      rounded = number.round
      raise ArgumentError, 'seed must be a whole number.' if
        (number - rounded).abs > 0.0001

      rounded
    end

    # =========================================================================
    # Lineup planning
    # =========================================================================

    # Returns an ordered array of {kind, width} work slots. Keep this public
    # wrapper for callers that inspect seeded lineup variants without assembling
    # a complete recipe; generate() uses the richer result so any unavailable
    # requested relationship reaches effective provenance.
    def plan_lineup(length, seed, preferences, policy)
      plan_lineup_result(length, seed, preferences, policy)['slots']
    end

    def plan_lineup_result(length, seed, preferences, policy)
      preferences = {} unless preferences.is_a?(Hash)
      length = validated_length(length)
      random = Random.new(planner_seed(seed))
      policy = policy.nil? ? 'mirror_base_seams' : policy.to_s
      unless C.alignment_policy?(policy)
        raise ArgumentError, "Unknown alignment_policy #{policy.inspect}."
      end
      raw_side = value_of(preferences, 'fridge_side')
      side = (raw_side.nil? || raw_side.to_s.empty? ? C::DEFAULT_FRIDGE_SIDE : raw_side).to_s
      unless %w[left right].include?(side)
        raise ArgumentError, "Unknown fridge_side #{side.inspect}."
      end
      raw_gap = value_of(preferences, 'sink_gap')
      gap = (raw_gap.nil? || raw_gap.to_s.empty? ? 'one_cabinet' : raw_gap).to_s
      unless %w[adjacent one_cabinet].include?(gap)
        raise ArgumentError, "Unknown sink_gap #{gap.inspect}."
      end
      fridge = fridge_spec(preferences)
      fridge_width = Float(fridge['width_mm'])
      cleanup = cleanup_slots(preferences, true)
      sink = cleanup.detect { |slot| slot['kind'] == 'sink' }

      planner_boolean(value_of(preferences, 'feng_shui'), false, 'feng_shui')
      raw_oven_gap = value_of(preferences, 'oven_sink_gap')
      oven_gap = raw_oven_gap.nil? || raw_oven_gap.to_s.empty? ?
        'one_cabinet' : raw_oven_gap.to_s
      unless %w[adjacent one_cabinet].include?(oven_gap)
        raise ArgumentError, "Unknown oven_sink_gap #{oven_gap.inspect}."
      end
      oven_gap = 'one_cabinet'

      reserved = fridge_width + cleanup_width(preferences) + OVEN_WIDTH_MM
      requested_gaps = []
      # The sink-to-oven cabinet is mandatory and therefore has priority when a
      # short run cannot fit every requested gap. The refrigerator/sink cabinet
      # remains a preference and may be the relationship that is compacted.
      requested_gaps << 'oven'
      requested_gaps << 'sink' if gap == 'one_cabinet'
      available = length - reserved
      if available < 0
        cleanup_description = "a #{sink['width']} mm sink"
        if dishwasher_selected?(preferences)
          cleanup_description += " and a #{DISHWASHER_WIDTH_MM} mm dishwasher"
        end
        raise ArgumentError,
              "A #{length} mm run cannot hold a #{fridge_width.round} mm refrigerator, " \
              "#{cleanup_description}, and a #{OVEN_WIDTH_MM} mm oven base."
      end

      allocation = functional_zone_allocation(
        available, requested_gaps, random, policy, ['oven']
      )
      spacers = allocation['spacers']
      residual_slots = allocation['terminal_slots']
      residual = allocation['terminal_width']
      if residual < 0
        cleanup_description = "a #{sink['width']} mm sink"
        if dishwasher_selected?(preferences)
          cleanup_description += " and a #{DISHWASHER_WIDTH_MM} mm dishwasher"
        end
        raise ArgumentError,
              "A #{length} mm run cannot hold a #{fridge_width.round} mm refrigerator, " \
              "#{cleanup_description}, and a #{OVEN_WIDTH_MM} mm oven base."
      end

      slots = []
      slots.concat(fridge_slots(preferences))
      slots << storage_slot(spacers['sink']) if spacers['sink']
      slots.concat(cleanup)
      slots << storage_slot(spacers['oven']) if spacers['oven']
      slots << oven_slot
      slots.concat(residual_slots)
      promote_optional_tall_in_groups!([slots], length, DEFAULT_DIMENSIONS,
                                        preferences)
      slots.reverse! if side == 'right'
      # A generated straight-run scribe belongs immediately inside the
      # refrigerator terminal when the run has one. Read from the exposed end
      # inward, the terminal sequence must therefore be `fridge -> filler`, or
      # `fridge -> tall -> filler` when the optional tall bank is present.
      # Multi-run recipes apply the equivalent rule in finish_multi; keeping it
      # here also makes the public low-level lineup agree with generate.
      terminalize_linear_generated_fillers!(slots)
      assign_mirrored_integrated_fridge_hinges!(slots)

      effective_preferences = C.deep_copy(preferences)
      effective_preferences['oven_sink_gap'] = 'one_cabinet'
      preference_fallbacks = []
      if requested_gaps.include?('sink') && spacers['sink'].nil?
        effective_preferences['sink_gap'] = 'adjacent'
        preference_fallbacks << linear_spacing_fallback('sink')
      end
      {
        'slots' => slots,
        'effective_preferences' => effective_preferences,
        'preference_fallbacks' => preference_fallbacks
      }
    end

    # `plan_lineup` is also a public low-level entry point used by native
    # callers and older integrations, so it may receive the same JSON-shaped
    # booleans as the full PlanningRequest path. A strict `== true` check here
    # silently changed a saved "true" preference into adjacent spacing.
    def legacy_boolean(value, fallback = false)
      return value if value == true || value == false
      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      case value.to_s.strip.downcase
      when 'true', '1', 'yes' then true
      when 'false', '0', 'no' then false
      else fallback
      end
    end
    private_class_method :legacy_boolean

    def planner_boolean(value, fallback, label)
      return fallback if value.nil?
      return value if value == true || value == false
      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      case value.to_s.strip.downcase
      when 'true', '1', 'yes' then true
      when 'false', '0', 'no' then false
      else
        raise ArgumentError, "#{label} must be true or false."
      end
    end
    private_class_method :planner_boolean

    def value_of(hash, key)
      return nil unless hash.is_a?(Hash)
      return hash[key] if hash.key?(key)

      symbol = key.to_sym
      hash.key?(symbol) ? hash[symbol] : nil
    end
    private_class_method :value_of

    def planner_seed(value)
      return 1 if value.nil?

      number = Float(value)
      raise ArgumentError, 'seed must be finite.' unless number.finite?

      rounded = number.round
      raise ArgumentError, 'seed must be a whole number.' if
        (number - rounded).abs > 0.0001

      rounded
    rescue TypeError, ArgumentError, RangeError => error
      raise error if error.is_a?(ArgumentError) &&
                     %w[seed must be finite. seed must be a whole number.].include?(error.message)

      raise ArgumentError, 'seed must be numeric.'
    end
    private_class_method :planner_seed

    def linear_spacing_fallback(kind)
      raise ArgumentError, 'Only the refrigerator/sink preference may relax.' unless
        kind == 'sink'

      {
        'code' => 'LINEAR_SINK_SPACING_COMPACT_FALLBACK',
        'source' => 'planner_v1',
        'requested' => 'one_cabinet',
        'effective' => 'adjacent',
        'reason' => 'the run cannot retain a supported cabinet between refrigerator and sink'
      }
    end

    def galley_spacing_fallback
      {
        'code' => 'GALLEY_SINK_SPACING_COMPACT_FALLBACK',
        'source' => 'planner_v1',
        'requested' => 'one_cabinet',
        'effective' => 'adjacent',
        'reason' => 'the galley wet wall cannot retain a supported cabinet between refrigerator and sink'
      }
    end

    # Divide the room left after the selected refrigerator footprint and the
    # selected cleanup package/oven centres into semantic zones. Optional gaps
    # are kept whenever possible; required gaps never receive a nil candidate.
    # The sink-to-oven preparation zone targets 600 mm but may use a real 300 or
    # 200 mm base before refusing. The refrigerator-to-sink zone uses its fixed
    # 600/400/300/200 preference before terminal storage is scored.
    def functional_zone_allocation(amount, requested_gaps, random, policy,
                                   required_gaps = [])
      choices = requested_gaps.map do |kind|
        widths = kind == 'sink' ? FRIDGE_SINK_SEPARATOR_WIDTHS :
          WET_HOT_SEPARATOR_WIDTHS
        required_gaps.include?(kind) ? widths : [nil] + widths
      end
      combinations = [[]]
      choices.each do |widths|
        next_combinations = []
        combinations.each do |items|
          widths.each { |width| next_combinations << (items + [width]) }
        end
        combinations = next_combinations
      end

      candidates = []
      combinations.each do |widths|
        used = widths.inject(0) { |sum, width| sum + (width || 0) }
        terminal = amount - used
        missing = widths.count { |width| width.nil? }
        next unless compact_terminal_fillable?(terminal, policy, missing.zero?)

        spacers = {}
        requested_gaps.each_with_index do |kind, index|
          width = widths[index]
          spacers[kind] = width unless width.nil?
        end
        candidates << [functional_zone_score(spacers, terminal, requested_gaps, policy),
                       spacers, terminal, missing.zero?]
      end

      if candidates.empty?
        if required_gaps.include?('oven')
          raise ArgumentError,
                'SINK_COOKING_SEPARATOR_REQUIRED: this run cannot fit one real ' \
                'base storage cabinet between the sink and cooking centre.'
        end
        raise ArgumentError,
              "The #{amount.round} mm available around the work centres cannot be " \
              'filled with supported cabinet widths.'
      end

      # Once a complete candidate can keep every requested gap at the normal
      # minimum, exclude any incomplete alternative from the seeded variant
      # neighbourhood. Compact 300/200 mm refrigerator/sink separators remain
      # eligible only when no 400/600 mm candidate can keep the same number of
      # requested relationships.
      minimum_missing = candidates.map do |_score, spacers, _terminal, _complete|
        requested_gaps.count { |kind| spacers[kind].nil? }
      end.min
      normal_gap_candidate_exists = candidates.any? do |_score, spacers, _terminal, _complete|
        requested_gaps.count { |kind| spacers[kind].nil? } == minimum_missing &&
          requested_gaps.all? do |kind|
            width = spacers[kind]
            width.nil? || width >= SPACER_WIDTHS.min
          end
      end
      eligible_candidates = candidates.select do |_score, spacers, _terminal, _complete|
        missing = requested_gaps.count { |kind| spacers[kind].nil? }
        normal_gaps = requested_gaps.all? do |kind|
          width = spacers[kind]
          width.nil? || width >= SPACER_WIDTHS.min
        end
        missing == minimum_missing &&
          (!normal_gap_candidate_exists || normal_gaps)
      end
      best_score = eligible_candidates.map(&:first).min
      # Preserve the strongest hard choices first: complete requested gaps, the
      # best cooking separation, and the exact refrigerator/sink width rank.
      # Seeded variation is confined to terminal storage and equivalent oven
      # choices; it may never demote the cold/wet separator.
      pool = eligible_candidates.select do |score, _spacers, _terminal, _complete|
        # Mirrorability is a hard tier under mirror_base_seams. A 450/500 mm
        # preparation separator must not enter the seed pool while an equivalent
        # mirrorable option can satisfy the same work-zone request. Within that
        # tier, the sink-to-oven preparation gap remains the first functional
        # priority and the cold/wet rank remains fixed.
        score[1] == best_score[1] &&
          score[2] == best_score[2] &&
          score[3] == best_score[3] &&
          score[4] <= best_score[4] + 300
      end
      if pool.empty?
        pool = eligible_candidates.select do |score, _spacers, _terminal, _complete|
          score == best_score
        end
      end
      # With both requested relationships, keep the neighbourhood bounded; any
      # surviving variation must retain the exact same cold/wet width rank.
      pool_limit = requested_gaps.length > 1 ? 3 : LAYOUT_VARIANT_POOL_SIZE
      # A wider (never shorter) cooking landing may join the pool only when it
      # does not change that refrigerator/sink choice.
      if policy == 'mirror_base_seams' && requested_gaps.length > 1 &&
         pool.length < pool_limit &&
         requested_gaps.include?('oven')
        wider = eligible_candidates.select do |score, spacers, _terminal, _complete|
          oven_width = spacers['oven']
          !oven_width.nil? && oven_width >= 600 &&
            score[1] == best_score[1] &&
            score[2] <= best_score[2] + 200 &&
            score[3] == best_score[3]
        end
        pool = (pool + wider).uniq
      end
      pool = pool.sort_by(&:first).first(pool_limit)
      chosen = pool[random.rand(pool.length)]
      terminal = chosen[2]
      {
        'spacers' => chosen[1],
        'terminal_width' => terminal,
        'terminal_slots' => compact_terminal_slots(terminal, random, policy, chosen[3])
      }
    end

    def functional_zone_score(spacers, terminal, requested_gaps, policy)
      missing = requested_gaps.count { |kind| spacers[kind].nil? }
      oven_width = spacers['oven'] || 0
      sink_width = spacers['sink'] || 0
      # 600 mm is the preparation target, not merely a lower bound. An 800 mm
      # separator is valid when the room needs it to close exactly, but it should
      # not displace a standard 600 + 600 split when that cleaner lineup fits.
      oven_shortfall = requested_gaps.include?('oven') ? (600 - oven_width).abs : 0
      sink_rank = if requested_gaps.include?('sink')
                    FRIDGE_SINK_SEPARATOR_WIDTHS.index(sink_width) ||
                      FRIDGE_SINK_SEPARATOR_WIDTHS.length
                  else
                    0
                  end
      terminal_shortfall = [400 - terminal, 0].max
      unmirrorable = if policy == 'mirror_base_seams'
                       spacers.values.count { |width| !C.mirrorable_width?(width) }
                     else
                       0
                     end
      [missing, unmirrorable, oven_shortfall, sink_rank,
       terminal_shortfall, -terminal]
    end

    def compact_terminal_fillable?(amount, policy, allow_compact)
      return false if amount < 0
      return true if allow_compact && amount >= COMPACT_TERMINAL_WIDTH_MM && amount < 300

      fillable?(amount, policy)
    end

    def compact_terminal_slots(amount, random, policy, allow_compact)
      if allow_compact && amount >= COMPACT_TERMINAL_WIDTH_MM && amount < 300
        remainder = amount - COMPACT_TERMINAL_WIDTH_MM
        if remainder < 20.0
          return [storage_slot(amount).merge(
            'drawers' => 1, 'shelves' => 0, 'compact_one_drawer' => true
          )]
        end
        slots = [storage_slot(COMPACT_TERMINAL_WIDTH_MM)]
        slots << filler_slot(remainder) if remainder > 0.001
        return slots
      end

      partition_slots(amount, random, policy)
    end

    # The refrigerator-bearing L leg has a stronger terminal rule than an
    # ordinary residual partition: a 200-299 mm remainder becomes the shipped
    # 200 mm one-drawer base, and only the tail beyond that cabinet is a scribe.
    # The marker is intentionally transient. It prevents finish_multi from
    # absorbing that tail back into the 200 mm cabinet; LayoutRecipe.normalize
    # drops it before the public recipe is stored.
    def refrigerator_terminal_slots(amount, random, policy)
      slots = compact_terminal_slots(amount, random, policy, true)
      if amount >= COMPACT_TERMINAL_WIDTH_MM && amount < 300 &&
         slots.first.is_a?(Hash) && slots.first['kind'].to_s == 'storage'
        slots.first['terminal_compact'] = true
      end
      slots
    end

    # Choose as many requested one-cabinet gaps as the run can actually carry,
    # while preserving the 600 mm-first policy. Returning fewer spacers is an
    # intentional, reportable relaxation on very short runs; it is safer than
    # shrinking an appliance or manufacturing a negative residual.
    def gap_spacer_widths(length, reserved, requested_count, random, policy)
      return [] if requested_count <= 0

      available = length - reserved
      requested_count.downto(1) do |count|
        options = spacer_options(available, count, policy)
        next if options.empty?

        scored = options.map { |items| [partition_score(items, policy), items] }
        best_score = scored.map(&:first).min
        pool = scored.select { |score, _items| score == best_score }.map(&:last)
        return pool[random.rand(pool.length)].dup
      end
      []
    end

    # Enumerates only the tiny fixed-width spacer problem (at most two gaps in
    # the current planner), then asks the normal residual rules whether the
    # remaining run is buildable. Small widths can therefore close a genuine
    # residual but never win while a clean 600/800 solution exists.
    def spacer_options(amount, count, policy)
      return fillable?(amount, policy) ? [[]] : [] if count.zero?
      return [] if count < 0 || amount < 0

      results = []
      SPACER_WIDTHS.each do |width|
        rest = amount - width
        next if rest < 0

        spacer_options(rest, count - 1, policy).each do |tail|
          results << [width] + tail
        end
      end
      results
    end

    # Under mirror_base_seams the base partition must prefer widths that have a
    # wall counterpart, because a width with none can never be mirrored later
    # (map 10.6.4). This is the phase-4 feedback the map requires.
    def widths_for(policy)
      return CABINET_WIDTHS unless policy == 'mirror_base_seams'

      preferred = CABINET_WIDTHS & C::PREFERRED_BASE_WIDTHS_FOR_MIRRORING
      preferred.empty? ? CABINET_WIDTHS : preferred
    end

    def fillable?(amount, policy)
      return false if amount < 0
      return true if amount.zero?

      return true if amount >= 20.0 && amount < CABINET_WIDTHS.min &&
                     amount <= MAX_SCRIBE_FILLER_MM

      width_sets_for(policy).any? do |widths|
        next true unless partition_options(amount, widths).empty?

        partition_filler_candidates(amount, widths).any? do |filler|
          rest = amount - filler
          next false if rest < widths.min

          !partition_options(rest, widths).empty?
        end
      end
    end

    # Any generic residual below the smallest standard cabinet is a filler panel,
    # not a miniature cabinet. The only exception is the explicit compact
    # terminal path above, which uses the shipped 200 mm one-drawer product;
    # ordinary residuals still allow a scribe up to 300 mm.
    MAX_SCRIBE_FILLER_MM = 300

    # Map 11 phase 4's residual order, as slots rather than bare widths:
    #
    #   1. exact standard-width solution
    #   4. standard widths plus one explicit scribed filler
    #   5. reject
    #
    # A corner projection follows the cabinet depth plus its fixed access zone,
    # not a round number, so an L leg's residual is rarely divisible by stock
    # widths. Without the filler rung an ordinary room would simply be refused.
    # Order matters. Trying the mirrorable width set *with* a scribe before
    # falling back to all widths is what keeps `mirror_base_seams` achievable:
    # a 450 admitted here can never be mirrored later (map 10.6.4), whereas a
    # scribe filler costs nothing but a trim.
    def partition_slots(amount, random, policy)
      return [] if amount <= 0.001

      if amount < CABINET_WIDTHS.min
        return [filler_slot(amount)] if amount >= 20.0 &&
                                        amount <= MAX_SCRIBE_FILLER_MM

        raise ArgumentError,
              "A #{amount.round} mm residual is too small for a cabinet and too wide " \
              'for a scribe filler.'
      end

      sets = width_sets_for(policy)

      sets.each do |widths|
        exact = pick_partition(amount, widths, random, policy)
        return storage_slots(exact) unless exact.nil?

        partition_filler_candidates(amount, widths).each do |filler|
          rest = amount - filler
          next if rest < widths.min

          found = pick_partition(rest, widths, random, policy)
          next if found.nil?

          return storage_slots(found) + [filler_slot(filler)]
        end
      end

      raise ArgumentError,
            "The #{amount.round} mm remaining space cannot be filled with supported " \
            "cabinet widths, even with a scribe filler up to #{MAX_SCRIBE_FILLER_MM} mm."
    end

    def width_sets_for(policy)
      preferred = widths_for(policy)
      return [preferred] if preferred == CABINET_WIDTHS

      [preferred, CABINET_WIDTHS]
    end

    # Keep the chosen width family stable while still letting the seed vary the
    # order of equally good storage modules. A random pick from the old top-
    # eight solutions was the source of the 300 + 300 + 300 result on a 3 m run:
    # a mathematically valid but visibly poor five-module partition could beat a
    # clean row of 600 mm units purely by chance.
    def pick_partition(amount, widths, random, policy = nil)
      options = partition_options(amount, widths)
      return nil if options.empty?

      scores = options.map { |item| [partition_score(item, policy), item] }
      best_score = scores.map(&:first).min
      pool = scores.select { |score, _item| score == best_score }.map(&:last)
      shuffle(pool[random.rand(pool.length)].dup, random)
    end

    # Lexicographic policy for a base partition:
    #   1. keep every module mirrorable when that is possible;
    #   2. use <600 mm modules only when the residual requires them;
    #   3. preserve as many 600 mm modules as possible;
    #   4. use the fewest remaining modules, with 800 mm ahead of other ties.
    #
    # This makes a 1,800 mm residual resolve to 600 + 600 + 600, while a
    # 1,600 mm residual resolves to 800 + 800 instead of introducing a 400 mm
    # cabinet just to preserve a nominal 600 mm preference.
    def partition_score(item, policy = nil)
      unmirrorable = if policy == 'mirror_base_seams'
                       item.count { |width| !C.mirrorable_width?(width) }
                     else
                       0
                     end
      small = item.count { |width| width < 600 }
      six_hundreds = item.count { |width| width == 600 }
      eight_hundreds = item.count { |width| width == 800 }
      [unmirrorable, small, -six_hundreds, item.length, -eight_hundreds,
       -item.inject(0) { |sum, width| sum + (width * width) }]
    end

    def preferred_width(candidates, random, policy = nil)
      scores = candidates.map do |width|
        mirror_penalty = if policy == 'mirror_base_seams' && !C.mirrorable_width?(width)
                           1
                         else
                           0
                         end
        small_penalty = width < 600 ? 1 : 0
        six_penalty = width == 600 ? 0 : 1
        eight_penalty = width == 800 ? 0 : 1
        [[mirror_penalty, small_penalty, six_penalty, eight_penalty, -width], width]
      end
      best_score = scores.map(&:first).min
      pool = scores.select { |score, _width| score == best_score }.map(&:last)
      pool[random.rand(pool.length)]
    end

    # Pick a bounded ranked neighbourhood for a visible layout variant. The
    # mirrorability tier is still hard: an L variant must not introduce a base
    # seam that its opposite wall band cannot reproduce. Within that tier the
    # seed may choose a different valid landing width, which moves the sink or
    # oven without changing the requested work-centre relationship.
    def variant_width(candidates, random, policy = nil)
      scores = candidates.map do |width|
        mirror_penalty = if policy == 'mirror_base_seams' && !C.mirrorable_width?(width)
                           1
                         else
                           0
                         end
        small_penalty = width < 600 ? 1 : 0
        six_penalty = width == 600 ? 0 : 1
        eight_penalty = width == 800 ? 0 : 1
        [[mirror_penalty, small_penalty, six_penalty, eight_penalty, -width], width]
      end
      minimum_mirror_penalty = scores.map { |score, _width| score[0] }.min
      ranked = scores.select { |score, _width| score[0] == minimum_mirror_penalty }
                       .sort_by(&:first)
      pool = ranked.first([LAYOUT_VARIANT_POOL_SIZE, ranked.length].min)
      pool[random.rand(pool.length)][1]
    end

    def storage_slots(widths)
      widths.map { |width| storage_slot(width) }
    end

    def storage_slot(width)
      slot = { 'kind' => 'storage', 'width' => width }
      if (Float(width) - COMPACT_TERMINAL_WIDTH_MM).abs <= 0.001
        slot['drawers'] = 1
        slot['shelves'] = 0
        slot['compact_one_drawer'] = true
      end
      slot
    end

    # -------------------------------------------------------------------------
    # Optional tall-cabinet policy
    # -------------------------------------------------------------------------

    def tall_cabinet_policy(preferences = {})
      value = C.value_of(preferences || {}, 'tall_cabinet_policy').to_s
      TALL_CABINET_POLICIES.include?(value) ? value : 'omit'
    end

    def tall_cabinet_type(preferences = {})
      value = C.value_of(preferences || {}, 'tall_cabinet_type').to_s
      TALL_CABINET_TYPES.include?(value) ? value : 'oven_micro'
    end

    def optional_tall_required?(total_length_mm, preferences = {})
      policy = tall_cabinet_policy(preferences)
      return true if policy == 'include'
      return false if policy == 'omit'

      Float(total_length_mm) > TALL_CABINET_AUTO_THRESHOLD_MM
    rescue ArgumentError, TypeError, RangeError
      LayoutPlanner.report_rescue('layout_planner.rb:4953', $!)
      false
    end

    def tall_cabinet_slot(preferences = {})
      type = tall_cabinet_type(preferences)
      slot = { 'kind' => type == 'regular' ? 'storage' : 'oven',
               'width' => TALL_CABINET_WIDTHS_MM[type].first,
               'level' => 'tall',
               'occupies_levels' => C.tall_occupies_levels.dup,
               'shelves' => type == 'regular' ? 4 : 0,
               'drawers' => type == 'regular' ? 0 : 2 }
      if type == 'regular'
        slot['front'] = 'door'
      elsif type == 'oven'
        slot['front'] = 'oven_housing'
        slot['appliance_model'] = { 'id' => 'generic_oven_600', 'version' => 1 }
      else
        slot['front'] = 'oven_micro'
      end
      slot
    end

    # Promote one ordinary storage bay after a lineup has been partitioned.
    # Exact-width bays are promoted in place; a wider stock bay is split only
    # when its remainder can become a real base cabinet or bounded filler.
    # Either path preserves the run span, corner takeoffs, and mirrorable seam
    # positions while making the tall reservation visible to the normal
    # upper-band planner and validator. Candidate grouping prefers a
    # refrigerator bank or a run with an exposed end, while the final ordering
    # pass relocates the promoted record to that terminal. Tall units are a
    # bank/end condition, not a countertop work-zone separator.
    def promote_optional_tall_in_groups!(groups, total_length_mm, dims,
                                         preferences = {}, group_contexts = nil)
      return false unless optional_tall_required?(total_length_mm, preferences)

      type = tall_cabinet_type(preferences)
      widths = TALL_CABINET_WIDTHS_MM[type] || [600.0]
      candidates = []
      Array(groups).each_with_index do |group, group_index|
        next unless group.is_a?(Array)

        context = if group_contexts.is_a?(Array)
                    group_contexts[group_index]
                  else
                    nil
                  end
        functional_indices = group.each_with_index.each_with_object([]) do |(record, index), list|
          next unless record.is_a?(Hash)

          kind = C.value_of(record, 'kind').to_s
          list << [index, kind] if %w[refrigeration sink oven hob].include?(kind) ||
                                   C.value_of(record, 'cooktop_model').is_a?(Hash)
        end
        group.each_with_index do |record, record_index|
          candidate_width = tall_promotion_width(record, widths)
          next if candidate_width.nil?
          # A tall unit is not a countertop separator. Never consume the
          # storage cabinet that currently sits between sink/cooking work
          # centres; doing so would make a valid lineup fail the hard same-run
          # safety validator after promotion.
          next if tall_candidate_blocked?(record_index, functional_indices,
                                          context, group,
                                          candidate_width)

          width = Float(C.value_of(record, 'width_mm') ||
                        C.value_of(record, 'width'))
          # Prefer a refrigerator-only bank, then an exposed-side run, and
          # finally a refrigerator/sink run. Within that tier, exact catalog
          # widths remain preferred; the anchor distance then prevents a
          # perfect 600 mm bay in the middle from being the final home.
          rank = [tall_candidate_group_rank(group, context),
                  (width - candidate_width).abs <= 0.001 ? 0 : 1,
                  tall_candidate_anchor_distance(group, record_index),
                  widths.index { |candidate| (candidate_width - candidate).abs <= 0.001 } || widths.length,
                  -width, group_index, record_index]
          candidates << [rank, record, candidate_width]
        end
      end

      if candidates.empty?
        raise ArgumentError,
              'TALL_CABINET_REQUIRED: the selected lengths need an additional tall cabinet, ' \
              'but no eligible storage bay can provide a supported 400/600 mm tall unit.'
      end

      selected = candidates.min_by(&:first)
      record = selected[1]
      candidate_width = selected[2]
      # A 600 mm optional tall always uses the catalog's complete oven and
      # microwave stack. Narrow 400 mm promotions remain storage because no
      # microwave tall exists at that width.
      type = 'oven_micro' if (Float(candidate_width) - 600.0).abs <= 0.001
      original_width = Float(C.value_of(record, 'width_mm') ||
                             C.value_of(record, 'width'))
      if (original_width - candidate_width).abs > 0.001
        split_tall_record!(groups, record, candidate_width, dims)
      end
      promote_tall_record!(record, type, dims)
      true
    end

    # A refrigerator-only group is the best tall-bank home. A group without a
    # refrigerator is the next choice because its exposed terminal can hold a
    # side/end bank. A refrigerator-plus-sink group is later: its optional tall
    # unit should use another run's side when possible so it does not turn the
    # cold/wet relationship into a full-height obstruction. A U back is last
    # because both of its ends are structural corners rather than exposed
    # sides.
    def tall_candidate_group_rank(group, context = nil)
      return 3 if context.is_a?(Hash) && context['corner_end'].to_s == 'both'

      has_fridge = group.any? do |record|
        record.is_a?(Hash) && C.value_of(record, 'kind').to_s == 'refrigeration'
      end
      has_sink = group.any? do |record|
        record.is_a?(Hash) && C.value_of(record, 'kind').to_s == 'sink'
      end
      return 0 if has_fridge && !has_sink
      return 1 unless has_fridge

      2
    end

    # Return true when promoting this record would remove the real separator
    # between two same-run sink/cooking work centres. That spacing is always
    # mandatory for generated recipes; a full-height unit is never a
    # countertop separator.
    def tall_candidate_blocked?(record_index, functional_indices, context = nil,
                                group = nil,
                                candidate_width = nil)
      if context.is_a?(Hash) && !candidate_width.nil? &&
         context['usable_mm'] &&
         Float(context['usable_mm']) < Float(candidate_width) +
                                    C::SMALLEST_WIDTH_BY_LEVEL['wall'] - 0.001
        return true
      end

      sinks = functional_indices.select { |_index, kind| kind == 'sink' }
      cooking = functional_indices.select do |_index, kind|
        %w[oven hob].include?(kind)
      end
      return true if functional_index_between?(record_index, sinks, cooking)

      # In a joined leg, the storage between the inside corner and the first
      # work centre is a landing zone. Leave it in place when a tall bank is
      # promoted; the optional tall belongs at the outside end of that leg.
      corner_end = context.is_a?(Hash) ? context['corner_end'].to_s : ''
      return false unless %w[start end].include?(corner_end)
      centers = functional_indices.map(&:first)
      return false if centers.empty?

      landing_indexes = if corner_end == 'start'
                          (0...centers.min).to_a
                        else
                          length = group.is_a?(Array) ? group.length : centers.max + 1
                          ((centers.max + 1)...length).to_a
                        end
      return false unless landing_indexes.include?(record_index)

      # Keep at least one ordinary storage bay for the corner-side landing.
      storage_count = landing_indexes.count do |index|
        entry = group.is_a?(Array) ? group[index] : nil
        next false unless entry.is_a?(Hash)

        level = C.value_of(entry, 'level').to_s
        C.value_of(entry, 'kind').to_s == 'storage' &&
          (level.empty? || level == 'base')
      end
      storage_count <= 1
    end

    def functional_index_between?(record_index, first_group, second_group)
      first_group.any? do |first_index, _first_kind|
        second_group.any? do |second_index, _second_kind|
          low, high = [first_index, second_index].minmax
          record_index > low && record_index < high
        end
      end
    end

    # Distance from a desirable tall-bank anchor. A refrigerator-only group is
    # the strongest anchor. If the same group carries a sink, rank its
    # candidates toward the opposite terminal so another run can win first and
    # the fallback remains away from the active cold/wet sequence. A blind
    # corner otherwise defines the opposite exposed end of an L arm. A run
    # with no anchor may use either terminal, so the nearest end wins. This
    # ranking is intentionally independent of final orientation: the finish
    # pass applies the terminal rule after a picked run has been framed and
    # handed.
    def tall_candidate_anchor_distance(group, record_index)
      fridge_indices = group.each_with_index.select do |record, _index|
        record.is_a?(Hash) && C.value_of(record, 'kind').to_s == 'refrigeration'
      end.map(&:last)
      unless fridge_indices.empty?
        sink_indices = group.each_with_index.select do |record, _index|
          record.is_a?(Hash) && C.value_of(record, 'kind').to_s == 'sink'
        end.map(&:last)
        unless sink_indices.empty?
          fridge_at_start = fridge_indices.min.zero?
          fridge_at_end = fridge_indices.max == group.length - 1
          if fridge_at_start ^ fridge_at_end
            terminal = fridge_at_start ? group.length - 1 : 0
            return (record_index - terminal).abs
          end
        end

        return fridge_indices.map { |index| (record_index - index).abs }.min
      end

      corner_indices = group.each_with_index.select do |record, _index|
        record.is_a?(Hash) && C.value_of(record, 'kind').to_s == 'blind_corner'
      end.map(&:last)
      unless corner_indices.empty?
        terminal = if corner_indices.include?(group.length - 1)
                     0
                   elsif corner_indices.include?(0)
                     group.length - 1
                   else
                     nil
                   end
        return (record_index - terminal).abs unless terminal.nil?
      end

      [record_index, group.length - 1 - record_index].min
    end

    def ordinary_tall_candidate?(record, widths)
      !tall_promotion_width(record, widths).nil?
    end

    # Return the supported tall width that can use this ordinary storage bay.
    # Exact catalog widths win. If a wider stock bay is the only available
    # choice, split it into a supported tall width plus a real 200 mm storage
    # tail (or a small scribe filler) so Auto still honours the >3.9 m rule
    # without inventing an unregistered tall product width.
    def tall_promotion_width(record, widths)
      return nil unless record.is_a?(Hash)
      return nil unless C.value_of(record, 'kind').to_s == 'storage'
      level = C.value_of(record, 'level').to_s
      return nil unless level.empty? || level == 'base'
      return nil if C.value_of(record, 'terminal_compact') == true ||
                    C.value_of(record, 'compact_one_drawer') == true
      return nil unless C.value_of(record, 'planner_residual_buffer_mm').nil?

      front = C.value_of(record, 'front').to_s
      return nil unless front.empty? || C::BASE_STORAGE_SEPARATOR_FRONTS.include?(front)

      width = Float(C.value_of(record, 'width_mm') || C.value_of(record, 'width'))
      exact = widths.detect { |candidate| (width - Float(candidate)).abs <= 0.001 }
      return exact unless exact.nil?

      # The shipped tall families are 400 and 600 mm wide. A wider ordinary
      # bay can be split without changing the run span; the remainder becomes
      # a real base cabinet or a bounded installation scribe.
      widths.sort.reverse_each do |candidate|
        tall_width = Float(candidate)
        remainder = width - tall_width
        next if remainder <= 0.001
        return tall_width if remainder >= 50.0 && remainder <= 300.0
      end
      nil
    rescue ArgumentError, TypeError, RangeError
      LayoutPlanner.report_rescue('layout_planner.rb:5215', $!)
      nil
    end

    def split_tall_record!(groups, record, tall_width, dims)
      group = Array(groups).detect do |candidate_group|
        candidate_group.is_a?(Array) && candidate_group.any? { |entry| entry.equal?(record) }
      end
      raise ArgumentError, 'TALL_CABINET_REQUIRED: the selected storage bay could not be split.' if group.nil?

      index = group.index { |entry| entry.equal?(record) }
      width_key = record.key?('width_mm') ? 'width_mm' : 'width'
      original_width = Float(C.value_of(record, width_key))
      remainder = original_width - Float(tall_width)
      raise ArgumentError, 'TALL_CABINET_REQUIRED: the selected storage bay has no usable remainder.' if
        remainder < 0.001

      if width_key == 'width'
        tail = if remainder >= COMPACT_TERMINAL_WIDTH_MM - 0.001
                 storage_slot(remainder)
               else
                 filler_slot(remainder)
               end
      elsif remainder >= COMPACT_TERMINAL_WIDTH_MM - 0.001
        tail = C.deep_copy(record)
        tail['kind'] = 'storage'
        tail['level'] = 'base'
        tail['width_mm'] = remainder
        tail['front'] = 'drawers'
        tail['drawers'] = remainder <= COMPACT_TERMINAL_WIDTH_MM + 0.001 ? 1 : 3
        tail['shelves'] = remainder <= COMPACT_TERMINAL_WIDTH_MM + 0.001 ? 0 : 1
        tail['compact_one_drawer'] = true if remainder <= COMPACT_TERMINAL_WIDTH_MM + 0.001
        tail.delete('occupies_levels')
        %w[appliance_model fixture_model cooktop_model hood_model waste_model].each do |key|
          tail.delete(key)
        end
      else
        tail = {
          'kind' => 'filler', 'level' => 'base', 'front' => 'filler',
          'width_mm' => remainder, 'height_mm' => Float(C.value_of(dims || {}, 'base_height_mm') ||
                                                         DEFAULT_DIMENSIONS['base_height_mm']),
          'depth_mm' => Float(C.value_of(dims || {}, 'cabinet_depth_mm') ||
                                                       DEFAULT_DIMENSIONS['cabinet_depth_mm']),
          'drawers' => 0, 'shelves' => 0
        }
      end

      if width_key == 'width_mm'
        used_ids = Array(groups).flat_map { |candidate_group| Array(candidate_group) }.
          map { |entry| C.value_of(entry, 'id').to_s }
        base_id = "#{C.value_of(record, 'id')}_T_REMAINDER"
        id = base_id
        serial = 2
        while used_ids.include?(id)
          id = "#{base_id}_#{serial}"
          serial += 1
        end
        tail['id'] = id
        tail['run_id'] = C.value_of(record, 'run_id')
      end
      record[width_key] = Float(tall_width)
      group.insert(index + 1, tail)
      record
    end

    def promote_tall_record!(record, type, dims)
      width_key = record.key?('width_mm') ? 'width_mm' : 'width'
      record['level'] = 'tall'
      record['occupies_levels'] = C.tall_occupies_levels.dup
      record['height_mm'] = Float(C.value_of(dims || {}, 'tall_height_mm') ||
                                  DEFAULT_DIMENSIONS['tall_height_mm']) if width_key == 'width_mm'
      record['depth_mm'] = Float(C.value_of(dims || {}, 'cabinet_depth_mm') ||
                                 DEFAULT_DIMENSIONS['cabinet_depth_mm']) if width_key == 'width_mm'
      record.delete('terminal_compact')
      record.delete('compact_one_drawer')
      record.delete('planner_residual_buffer_mm')
      record.delete('fixture_model')
      record.delete('waste_model')
      record.delete('hood_model')
      record.delete('cooktop_model')

      if type == 'regular'
        record['kind'] = 'storage'
        record['front'] = 'door'
        record['drawers'] = 0
        record['shelves'] = 4
        record.delete('appliance_model')
      elsif type == 'oven'
        record['kind'] = 'oven'
        record['front'] = 'oven_housing'
        record['drawers'] = 2
        record['shelves'] = 0
        record['appliance_model'] = { 'id' => 'generic_oven_600', 'version' => 1 }
      else
        record['kind'] = 'oven'
        record['front'] = 'oven_micro'
        record['drawers'] = 2
        record['shelves'] = 0
        record.delete('appliance_model')
      end
      record
    rescue ArgumentError, TypeError, RangeError
      raise ArgumentError,
            'TALL_CABINET_REQUIRED: the selected construction has invalid tall-cabinet dimensions.'
    end

    def filler_slot(width)
      { 'kind' => 'filler', 'width' => width }
    end

    def partition_options(amount, widths)
      numeric_amount = Float(amount)
      usable_widths = widths.select { |width| width.to_f > 0 }
      return [] if numeric_amount < 0 || usable_widths.empty?

      # Every standard width is an integer multiple of this step. Recursing
      # through millions of combinations when the amount is not on that grid
      # can exhaust the embedded Ruby VM before finding the obvious answer:
      # there is no exact partition. Picked SketchUp edges may also end on a
      # fractional millimetre, so the scribe search below supplies that precise
      # remainder rather than trying only whole-millimetre fillers.
      step = partition_width_step(usable_widths)
      units = numeric_amount / step
      return [] unless (units - units.round).abs <= 0.000001

      results = []
      find_partitions(numeric_amount, 0, [], results, usable_widths)
      results
    end

    def partition_width_step(widths)
      widths.map { |width| Integer(width) }.inject do |step, width|
        step.gcd(width)
      end.to_f
    end

    def partition_filler_candidates(amount, widths)
      step = partition_width_step(widths)
      remainder = Float(amount) % step
      remainder = 0.0 if remainder.abs <= 0.000001 ||
                         (step - remainder).abs <= 0.000001
      filler = remainder.zero? ? step : remainder
      candidates = []
      while filler <= MAX_SCRIBE_FILLER_MM + 0.000001
        candidates << filler if filler >= 20.0 - 0.000001
        filler += step
      end
      candidates
    end

    def find_partitions(remaining, start_index, current, results, widths)
      if remaining.abs <= 0.000001
        results << current.dup
        return
      end
      return if results.length >= MAX_PARTITIONS

      widths.each_with_index do |width, index|
        next if index < start_index || width > remaining + 0.000001

        current << width
        find_partitions(remaining - width, index, current, results, widths)
        current.pop
      end
    end

    def shuffle(items, random)
      (items.length - 1).downto(1) do |index|
        other = random.rand(index + 1)
        items[index], items[other] = items[other], items[index]
      end
      items
    end

    # =========================================================================
    # Recipe assembly
    # =========================================================================

    def assemble(request, run, lineup, length, seed, settings, policy,
                 effective_preferences = nil, preference_fallbacks = nil)
      dims = settings['resolved_dimensions']
      modules = lineup.each_with_index.map do |slot, index|
        build_module("A#{index + 1}", slot, dims)
      end
      apply_base_storage_fronts!(
        modules, dims,
        effective_preferences || C.value_of(request, 'layout_preferences') || {}
      )

      # Milestone 2: the wall band. Reservations are resolved before the band is
      # partitioned, per section 11 phase 5.
      positions = base_positions(modules)
      confirmed_openings = Array((request['room'] || {})['openings']).select { |op| op['status'] == 'user_confirmed' }
      wall_run = run.merge('levels' => { 'wall' => { 'mount_height_mm' => dims['wall_mount_height_mm'] } })
      reservations = wall_reservations(modules, positions) +
                     LayoutOpenings.reservations_for_run(confirmed_openings, wall_run, dims)
      wall_level, wall_modules = LayoutUpperPlanner.plan(
        { 'id' => 'A', 'clear_length_mm' => length },
        modules, positions, reservations, dims, policy, 'W',
        0.0, nil, effective_preferences
      )
      modules += wall_modules

      recipe = {
        'schema_id' => C::SCHEMA_ID,
        'recipe_version' => C::RECIPE_VERSION,
        'category' => CATEGORY,
        'name' => "Auto Kitchen #{length} mm",
        'display_label' => 'linear',
        'provenance' => {
          'planner_version' => 1,
          'request_seed' => seed,
          'layout_preferences' => C.deep_copy(
            effective_preferences || C.value_of(request, 'layout_preferences') || {}
          ),
          'requested_layout_preferences' => C.deep_copy(
            C.value_of(request, 'layout_preferences') || {}
          ),
          'migrated_from' => nil
        },
        'coordinate_frame' => {
          'units' => 'mm', 'origin' => 'layout_root_local', 'floor_plane' => 'XY',
          'up_axis' => [0, 0, 1], 'transforms_resolved' => true
        },
        'orientation' => {
          'requested_rotation_deg' => 0, 'requested_mirror' => false,
          'builder_must_reapply' => false
        },
        'rulesets' => C.value_of(request, 'profiles') || {},
        'room_input' => room_input_from_request(request),
        'input_audit' => C.value_of(request, 'input_audit') || [],
        'build_settings' => settings,
        'runs' => [{
          'id' => 'A', 'source_run_id' => run['id'],
          'kind' => 'wall',
          'origin_mm' => run['origin_mm'] || [0, 0],
          'direction' => run['direction'] || [1, 0],
          'room_facing_normal' => C.normal_for_direction(run['direction'] || [1, 0]),
          'clear_length_mm' => length,
          'levels' => levels_for(dims, positions, wall_level)
        }],
        'joins' => [],
        'modules' => modules,
        'work_centers' => work_centers(modules),
        'surfaces' => surfaces(dims, settings['seamless_worktop']),
        'assumptions' => assumptions(policy) +
                         C.deep_copy(preference_fallbacks || [])
      }

      LayoutRecipe.normalize(recipe)
    end

    # Base module positions along the run, which the wall band mirrors against.
    def base_positions(modules)
      cursor = 0.0
      result = {}
      modules.each do |entry|
        next unless C.band_for_module_level(entry['level']) == 'base'

        width = Float(entry['width_mm'])
        result[entry['id']] = { 'start' => cursor, 'end' => cursor + width }
        cursor += width
      end
      result
    end

    # A tall unit consumes the base band and reserves the wall band across its
    # width (map 10.6.2). Openings and extraction join this list in later
    # milestones; a linear run with no room graph has neither.
    def wall_reservations(modules, positions)
      modules.each_with_object([]) do |entry, list|
        next unless entry['level'] == 'tall'

        position = positions[entry['id']]
        next if position.nil?

        list << { 'code' => 'TALL_UNIT',
                  'interval_mm' => [position['start'], position['end']],
                  'over_module_id' => entry['id'] }
      end
    end

    def levels_for(dims, positions, wall_level)
      base = {
        'cabinet_depth_mm' => dims['cabinet_depth_mm'],
        'module_ids_start_to_end' => positions.keys
      }
      levels = { 'base' => base }
      levels['wall'] = wall_level unless wall_level.nil?
      levels
    end

    def build_module(id, slot, dims, run_id = 'A')
      kind = slot['kind']
      fridge = kind == 'refrigeration'
      fridge_definition = fridge ? C.fridge_model_spec(
        slot['fridge_model'] || C::DEFAULT_FRIDGE_MODEL
      ) : nil
      if fridge && fridge_definition.nil?
        raise ArgumentError,
              "Unknown fridge_model #{slot['fridge_model'].inspect}."
      end
      fixed_fridge = fridge && fridge_definition['fixed']
      oven = kind == 'oven'
      dishwasher = kind == 'dishwasher'
      waste = kind == 'waste'
      requested_level = slot['level'].to_s
      requested_level = 'base' unless %w[base tall wall].include?(requested_level)
      requested_front = slot['front'].to_s
      requested_front = nil if requested_front.empty?

      entry = {
        'id' => id,
        'run_id' => run_id,
        'level' => fridge ? fridge_definition['level'] : requested_level,
        'kind' => kind,
        'front' => fridge ? fridge_definition['front'] :
                   (requested_front || front_for(kind, false)),
        'width_mm' => slot['width'] || fridge_definition['width_mm'],
        'height_mm' => if fridge && fixed_fridge
                        fridge_definition['height_mm']
                      elsif fridge
                        dims['tall_height_mm']
                      elsif requested_level == 'tall'
                        slot['height'] || dims['tall_height_mm']
                      elsif requested_level == 'wall'
                        slot['height'] || dims['wall_cabinet_height_mm']
                      else
                        slot['height'] || dims['base_height_mm']
                      end,
        # Structural corner families may carry a depth distinct from the band.
        'depth_mm' => slot['depth'] ||
                     (fridge && fixed_fridge ? fridge_definition['depth_mm'] :
                      (requested_level == 'wall' ? dims['wall_cabinet_depth_mm'] :
                       dims['cabinet_depth_mm'])),
        'drawers' => if slot.key?('drawers')
                       strict_storage_count(
                         slot['drawers'], C::MAX_CABINET_DRAWERS,
                         "Module #{id} drawers"
                       )
                     else
                       oven ? 1 : (waste ? 2 : (kind == 'storage' && !fridge ? 3 : 0))
                     end,
        'shelves' => if slot.key?('shelves')
                       strict_storage_count(
                         slot['shelves'], C::MAX_CABINET_SHELVES,
                         "Module #{id} shelves"
                       )
                     else
                       fridge || oven || dishwasher || waste || kind == 'sink' ||
                         %w[filler corner blind_corner].include?(kind) ? 0 : 1
                     end
      }

      if kind == 'blind_corner'
        blind_door_width = slot['blind_door_width'] || slot['blind_door_width_mm']
        entry['blind_door_width_mm'] = blind_door_width unless blind_door_width.nil?

        {
          'product_model' => 'product_model',
          'blind_profile' => 'blind_profile',
          'system_depth_mm' => 'system_depth_mm',
          'corner_projection_mm' => 'corner_projection_mm',
          'frame_width_mm' => 'frame_width_mm',
          'corner_setback_mm' => 'corner_setback_mm',
          'cover_panel_stock_width_mm' => 'cover_panel_stock_width_mm',
          'cover_panel_fixed_width_mm' => 'cover_panel_fixed_width_mm',
          'filler_depth_mm' => 'filler_depth_mm',
          'fitting_clearance_mm' => 'fitting_clearance_mm',
          'body_depth_mm' => 'body_depth_mm',
          'rail_depth_mm' => 'rail_depth_mm',
          'clearance_width_mm' => 'clearance_width_mm',
          'shelf_width_mm' => 'shelf_width_mm',
          'shelf_depth_mm' => 'shelf_depth_mm'
        }.each_pair do |target, source|
          value = slot[source]
          entry[target] = value unless value.nil?
        end
      end

      # Internal planning metadata only. The marker is consumed by the
      # multi-run terminalization pass and is not part of the normalized
      # recipe contract.
      entry['terminal_compact'] = true if slot['terminal_compact'] == true
      entry['compact_one_drawer'] = true if slot['compact_one_drawer'] == true

      handedness = slot['handedness'].to_s
      entry['handedness'] = handedness if %w[left right].include?(handedness)
      hinge = slot['hinge'].to_s
      entry['hinge'] = hinge if %w[left right].include?(hinge)
      entry['occupies_levels'] = C.tall_occupies_levels.dup if entry['level'] == 'tall'
      if kind == 'sink'
        entry['fixture_model'] = {
          'id' => slot['sink_model'] || 'apron_ceramic', 'version' => 1
        }
      end
      if fridge && !fixed_fridge
        entry['appliance_model'] = {
          'id' => 'integrated_fridge_freezer_540', 'version' => 1
        }
      end
      if oven && entry['front'].to_s != 'oven_micro'
        appliance = C.value_of(slot, 'appliance_model')
        entry['appliance_model'] = appliance.is_a?(Hash) ? C.deep_copy(appliance) :
                                   { 'id' => 'generic_oven_600', 'version' => 1 }
      end
      if dishwasher
        entry['appliance_model'] = {
          'id' => 'generic_dishwasher_598', 'version' => 1
        }
      end
      if waste
        entry['waste_model'] = {
          'id' => 'generic_waste_sorting_40l', 'version' => 1
        }
      end
      cooktop = C.value_of(slot, 'cooktop_model')
      entry['cooktop_model'] = C.deep_copy(cooktop) if cooktop.is_a?(Hash)
      entry
    end

    # Apply the Settings choice to planner-authored base storage and to the
    # fitted sink base's visible front. Work centres other than the sink,
    # appliances, structural corners, fillers and wall/tall bands keep their
    # dedicated fronts. The dedicated under-sink waste sorter is also left
    # intact because it is a product-specific front, not ordinary sink storage.
    # The sink has a deliberate two-drawer variant: its
    # upper front becomes the false front around the bowl while the lower
    # drawer remains a usable shallow drawer. Every planner-authored 200 mm
    # cabinet is the deliberate one-drawer catalog product, rather than a
    # generic storage bay.
    # The transient marker covers the build pass; the width check is a second
    # guard for normalized recipes or lifecycle paths that no longer carry it.
    def apply_base_storage_fronts!(modules, dims, preferences)
      value = C.value_of(preferences || {}, 'base_storage_front')
      layout = value.nil? ? 'drawers' : value.to_s
      unless %w[drawers doors drawer_door].include?(layout)
        raise ArgumentError, "Unknown base_storage_front #{layout.inspect}."
      end

      Array(modules).each do |entry|
        next unless entry.is_a?(Hash)
        next unless entry['level'].to_s == 'base'

        if entry['kind'].to_s == 'sink'
          next if entry['front'].to_s == 'under_sink_waste_sorting_600'

          if layout == 'drawers'
            entry['front'] = 'drawers'
            entry['drawers'] = 2
            entry['shelves'] = 0
            entry.delete('drawer_profile')
            entry.delete('rows')
          else
            # Doors and drawer-over-door keep the sink's established dedicated
            # door treatment. Only the explicit Drawers choice opts into the
            # two-front sink variant requested by the Settings control.
            entry['front'] = 'door'
            entry['drawers'] = 0
            entry['shelves'] = 0
            entry.delete('drawer_profile')
            entry.delete('rows')
          end
          next
        end

        next unless entry['kind'].to_s == 'storage'
        next if entry['terminal_compact'] == true ||
                entry['compact_one_drawer'] == true ||
                (Float(entry['width_mm']) - COMPACT_TERMINAL_WIDTH_MM).abs <= 0.001

        case layout
        when 'drawers'
          entry['front'] = 'drawers'
          entry['drawers'] = 3
          entry['shelves'] = 1
          entry['drawer_profile'] = LayoutRecipe::DRAWER_PROFILE_25_25_50
          entry.delete('rows')
        when 'doors'
          entry['front'] = 'door'
          entry['drawers'] = 0
          entry['shelves'] = 1
          entry.delete('drawer_profile')
          entry.delete('rows')
        else
          plinth = Float(C.value_of(dims || {}, 'plinth_height_mm') || 0.0)
          body_height = Float(entry['height_mm']) - plinth
          drawer_height = [200.0, body_height - 50.0].min
          if drawer_height < 50.0 || body_height - drawer_height < 50.0
            raise ArgumentError,
                  'The selected construction is too short for a drawer-over-door base front.'
          end
          entry['front'] = 'custom'
          entry['drawers'] = 1
          entry['shelves'] = 1
          entry.delete('drawer_profile')
          entry['rows'] = [
            { 'type' => 'drawer', 'height' => drawer_height },
            { 'type' => 'door', 'height' => body_height - drawer_height,
              'shelves' => 1 }
          ]
        end
      end
      modules
    rescue ArgumentError, TypeError, RangeError => e
      raise e if e.is_a?(ArgumentError) &&
                 (e.message.start_with?('Unknown base_storage_front') ||
                  e.message.start_with?('The selected construction'))

      raise ArgumentError,
            'The selected construction cannot resolve its base-front heights.'
    end

    # Manual reflow is a JSON boundary. Do not let Integer/to_i truncation
    # turn a fractional drawer or shelf request into a different cabinet.
    # Fixed-product slots are canonicalized before this helper is called, so
    # their published zero counts remain deliberate rather than user input.
    def strict_storage_count(value, maximum, label)
      number = Float(value)
      rounded = number.round
      unless number.finite? && number >= 0.0 && rounded <= maximum &&
             (number - rounded).abs <= 0.000001
        raise ArgumentError,
              "#{label} must be a whole number between 0 and #{maximum}."
      end
      rounded
    rescue TypeError, ArgumentError, RangeError
      raise ArgumentError,
            "#{label} must be a whole number between 0 and #{maximum}."
    end

    # The automatic cooking centre is an oven host plus a separate purchased
    # worktop hob. Keep that relationship in the recipe itself so the
    # Configurator, native preview, and LayoutBuilder all show/build the same
    # complete cooking centre. Freestanding cookers are separate fixed-product
    # slots and deliberately do not use this helper.
    def oven_slot(width = OVEN_WIDTH_MM)
      { 'kind' => 'oven', 'width' => width,
        'cooktop_model' => { 'id' => DEFAULT_COOKTOP_MODEL, 'version' => 1 } }
    end

    def front_for(kind, fridge)
      return 'fridge_freezer' if fridge
      return 'filler' if kind == 'filler'
      return 'door' if kind == 'sink'
      return 'blind' if kind == 'blind_corner'
      # The corner unit's two-leaf joined door is built by Builder.build_corner
      # from the Corner category; `door` just keeps it off the drawer path.
      return 'door' if kind == 'corner'
      return 'oven_housing' if kind == 'oven'
      return 'built_in_dishwasher_598' if kind == 'dishwasher'
      return 'pullout_waste_sorting_600' if kind == 'waste'

      'drawers'
    end

    def work_centers(modules)
      centers = {}
      modules.each do |entry|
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
        when 'oven', 'hob'
          # Tall oven housings reserve the wall band but do not own the
          # countertop cooking work centre. The base cooktop/oven remains the
          # authoritative centre for hood and worktop planning.
          centers['cooking'] = { 'module_id' => entry['id'] } if
            C.base_cooking_module?(entry)
        end
      end
      if !centers.key?('cooking')
        attached = modules.detect do |entry|
          C.base_cooking_module?(entry) && entry['cooktop_model'].is_a?(Hash)
        end
        centers['cooking'] = { 'module_id' => attached['id'] } unless attached.nil?
      end
      centers['cooking'] = nil unless centers.key?('cooking')
      centers
    end

    def surfaces(dims, seamless = true)
      {
        'worktop' => {
          'owner' => seamless ? 'layout_root' : 'module',
          'strategy' => seamless ? 'continuous_spans' : 'individual_slabs',
          'thickness_mm' => dims['worktop_thickness_mm'],
          'seams' => [],
          'cutouts' => []
        },
        'plinth' => {
          'owner' => 'layout_root',
          'strategy' => 'topology_continuous',
          'height_mm' => dims['plinth_height_mm'],
          'setback_mm' => 50
        }
      }
    end

    # Milestone 2 plans both bands. What is still unknown is room-level: no
    # boundary and no openings. The cooking centre is an explicit 600 mm oven
    # base, so the builder and the validator see the same work centre.
    def assumptions(policy)
      list = [
        { 'code' => 'ROOM_BOUNDARY_UNKNOWN', 'source' => 'planner_v1' },
        { 'code' => 'OPENINGS_NOT_CHECKED', 'source' => 'planner_v1' },
        { 'code' => 'OVEN_BASE_INCLUDED', 'source' => 'planner_v1' }
      ]
      if policy == 'mirror_base_seams'
        list << { 'code' => 'BASE_WIDTHS_BIASED_FOR_MIRRORING', 'source' => 'planner_v1' }
      end
      list
    end
  end
end

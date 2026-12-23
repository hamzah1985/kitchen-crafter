# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

module KitchenCrafter
  # Realizes a FreeformScene. Empty space is represented only by preview guide
  # groups; final output contains the same ComponentInstance leaf path used by
  # LayoutBuilder, so OpenCutList still sees manufactured cabinets and hardware.
  module FreeformBuilder
    module_function

    ADICT_ROLE = 'freeform_scene_role'.freeze
    SCHEMA_ATTRIBUTE = 'freeform_scene_schema'.freeze
    VERSION_ATTRIBUTE = 'freeform_scene_version'.freeze
    SCENE_ATTRIBUTE = 'freeform_scene'.freeze
    NESTED_ROLES = %w[root module].freeze

    # `manage_operation` defaults to true so direct callers receive one atomic
    # SketchUp undo step. Higher-level callbacks that already opened a named
    # operation pass false; nested SketchUp operations would otherwise merge
    # unpredictably with the caller's transaction.
    def build(model, scene, materials = nil, preview_guides = false,
              manage_operation = true)
      root = nil
      created = []
      operation_open = false
      normalized = FreeformScene.parse(scene)
      if manage_operation
        raise 'No active SketchUp model.' unless model

        model.start_operation('Build Freeform Kitchen', true)
        operation_open = true
      end
      root = Builder.add_definition(model, normalized['name'])
      Builder.add_definition_anchor(root) if preview_guides
      payload = layout_payload(normalized)
      dims = normalized['build_settings']['resolved_dimensions']
      style = normalized['build_settings']['style_id'].to_s
      runs = normalized['runs'].each_with_object({}) { |run, result| result[run['id']] = run }

      normalized['placements'].each do |entry|
        next if entry['front'].to_s == 'open'

        run = runs[entry['run_id']]
        raise ArgumentError, "Freeform placement #{entry['id']} references no run." unless run

        child = LayoutBuilder.build_module(model, entry, payload, dims, style, materials)
        raise "Could not build freeform module #{entry['id']}." unless child

        created << child
        LayoutBuilder.attach_cooktop(model, child, entry, payload, dims, created)
        child.set_attribute(Builder::ADICT, LayoutBuilder::ADICT_ROLE, 'module')

        elevation = if entry['level'].to_s == 'wall'
                      LayoutBuilder.wall_module_elevation(
                        entry, run['levels']['wall']['mount_height_mm'], dims
                      )
                    else
                      0.0
                    end
        transform = if LayoutBuilder.wall_blind_corner_unit?(entry)
                      spot = LayoutBuilder.wall_blind_corner_unit_placement(
                        entry, entry['position_mm'].to_f, run, dims
                      )
                      LayoutBuilder.axes_transform(
                        spot[:point], spot[:x_axis], spot[:y_axis], elevation
                      )
                    else
                      LayoutBuilder.run_transform(
                        run, entry['position_mm'].to_f, elevation,
                        LayoutBuilder.depth_offset_mm(entry, run)
                      )
                    end
        instance = root.entities.add_instance(child, transform)
        instance.name = "#{entry['id']} #{entry['kind']}" if instance.respond_to?(:name=)
        LayoutBuilder.stamp_module_instance(instance, entry)
      end

      # The UI exposes the same seamless-worktop switch in Free design as in
      # exact Auto layouts. Realize it from coordinate-authoritative placement
      # intervals so empty space and tall appliances split the slab, while sink
      # and hob openings are cut once in the root-owned worktop.
      LayoutBuilder.place_freeform_worktops(
        model, root, payload, dims, created
      )

      if normalized['joins'].is_a?(Array) &&
         normalized['runs'].any? { |run| run['kind'].to_s == 'peninsula' }
        LayoutBuilder.build_peninsula_details(model, root, payload, materials)
      end
      add_preview_guides(model, root, normalized) if preview_guides
      stamp(root, normalized)
      Builder.tag_opencutlist_materials(root)
      if operation_open
        model.commit_operation
        operation_open = false
      end
      root
    rescue StandardError => e
      puts "[Kitchen Crafter] freeform build failed: #{e.message}\n" \
           "#{Array(e.backtrace).first(6).join("\n")}"
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('freeform_builder.rb:105')
      end
      cleanup(model, root, created)
      nil
    end

    # As with build, a direct in-place rebuild owns its undo operation. Existing
    # command callbacks pass false because they wrap the entire workflow in a
    # more descriptive operation that also covers finish application and
    # orphan cleanup.
    def rebuild_in_place(model, old_definition, scene, materials = nil,
                         manage_operation = true)
      operation_open = false
      if manage_operation
        raise 'No active SketchUp model.' unless model

        model.start_operation('Rebuild Freeform Kitchen', true)
        operation_open = true
      end
      replacement = build(model, scene, materials, false, false)
      unless replacement
        if operation_open
          model.abort_operation rescue KitchenCrafter.swallow('freeform_builder.rb:124')
          operation_open = false
        end
        return nil
      end

      LayoutBuilder.swap_instances(model, old_definition, replacement)
      LayoutBuilder.remove_definition(model, old_definition)
      if operation_open
        model.commit_operation
        operation_open = false
      end
      replacement
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('freeform_builder.rb:139')
      end
      puts "[Kitchen Crafter] freeform rebuild failed: #{e.message}"
      nil
    end

    def layout_payload(scene)
      payload = FreeformScene.deep_copy(scene)
      payload['modules'] = FreeformScene.deep_copy(scene['placements'])
      payload['recipe_version'] = 0
      payload
    end

    def add_preview_guides(model, root, scene)
      standard_material = Builder.material(
        model, 'Kitchen Crafter Freeform Standard Guide', '#70A6D8', 0.28
      )
      remainder_material = Builder.material(
        model, 'Kitchen Crafter Freeform Remainder Guide', '#64C58A', 0.32
      )
      runs = scene['runs'].each_with_object({}) { |run, result| result[run['id']] = run }

      guide_fragments(scene).each do |guide|
        run = runs[guide['run_id']]
        next unless run

        wall = guide['level'].to_s == 'wall'
        width = guide['width_mm'].to_f
        depth = guide['depth_mm'].to_f
        height = guide['height_mm'].to_f
        next if width <= 0 || depth <= 0 || height <= 0

        group = root.entities.add_group
        Builder.add_box(group.entities, 0.0, 0.0, 0.0, width, depth, height)
        remainder = guide['guide_role'].to_s == 'remainder'
        group.material = remainder ? remainder_material : standard_material if group.respond_to?(:material=)
        group.name = "#{guide['id']} #{remainder ? 'filler' : 'guide'}" if group.respond_to?(:name=)
        if group.respond_to?(:set_attribute)
          group.set_attribute(Builder::ADICT, 'freeform_guide_role', guide['guide_role'].to_s)
          group.set_attribute(Builder::ADICT, 'freeform_recommended_kind', guide['recommended_kind'].to_s)
          group.set_attribute(Builder::ADICT, 'freeform_source_guide_id', guide['source_guide_id'].to_s)
        end
        elevation = wall ? run['levels']['wall']['mount_height_mm'].to_f : 0.0
        group.transform!(
          LayoutBuilder.run_transform(
            run, guide['position_mm'].to_f, elevation,
            wall ? LayoutBuilder.depth_offset_mm(
              { 'level' => 'wall', 'depth_mm' => depth }, run
            ) : 0.0
          )
        ) if group.respond_to?(:transform!)
      end
    end

    # Split every open guide around manufactured placements instead of hiding
    # the complete 600 mm recommendation as soon as a narrower cabinet lands
    # in it. A 400 mm cabinet at the start of a 600 mm guide therefore leaves a
    # 200 mm green remainder guide. These records are preview/drop geometry
    # only; they never enter the final manufactured scene.
    def guide_fragments(scene)
      # A schema tag is not proof that the hash has passed the scene contract.
      # Always normalize before turning records into preview geometry; otherwise
      # a direct caller could smuggle malformed extents through the `to_f`
      # calculations below and get a misleading/partial guide set.
      normalized = FreeformScene.parse(scene)
      source_guides = normalized['guides'].is_a?(Array) && !normalized['guides'].empty? ?
                      normalized['guides'] : FreeformScene.guides_for(normalized)
      placements = normalized['placements'].is_a?(Array) ? normalized['placements'] : []
      used_ids = {}
      remainder_index = 0

      source_guides.each_with_object([]) do |guide, result|
        guide_start = guide['position_mm'].to_f
        guide_width = guide['width_mm'].to_f
        guide_end = guide_start + guide_width
        next if guide_width <= 0.0

        intervals = [[guide_start, guide_end]]
        (normalized['open_regions'].is_a?(Array) ? normalized['open_regions'] : []).each do |region|
          next unless region['run_id'].to_s == guide['run_id'].to_s
          next unless region['level'].to_s == guide['level'].to_s

          region_start = region['position_mm'].to_f
          region_finish = region_start + region['width_mm'].to_f
          intervals = subtract_interval(intervals, region_start, region_finish)
          break if intervals.empty?
        end
        placements.each do |entry|
          next unless guide_compatible_with_placement?(guide, entry)

          placement_start = entry['position_mm'].to_f
          placement_end = placement_start + entry['width_mm'].to_f
          parts = entry['finishing_parts'] || {}
          thickness = parts['panel_thickness_mm'].to_f
          placement_start -= thickness if %w[end cover].include?(parts['left_side'])
          placement_end += thickness if %w[end cover].include?(parts['right_side'])
          intervals = subtract_interval(intervals, placement_start, placement_end)
          break if intervals.empty?
        end

        intervals.each do |position, finish|
          width = finish - position
          next if width <= 0.1

          source_remainder = guide['guide_role'].to_s == 'remainder' || guide_width < 599.9
          untouched = (position - guide_start).abs <= 0.1 &&
                      (width - guide_width).abs <= 0.1
          remainder = source_remainder || !untouched
          remainder_index += 1 if remainder
          preferred_id = remainder ? "ZR#{remainder_index}" : guide['id'].to_s
          fallback_id = remainder ? "ZR#{remainder_index}" : "Z#{result.length + 1}"
          fragment_id = unique_guide_id(preferred_id, used_ids, fallback_id)

          fragment = FreeformScene.deep_copy(guide)
          fragment['id'] = fragment_id
          fragment['source_guide_id'] = guide['id'].to_s
          fragment['position_mm'] = position
          fragment['width_mm'] = width
          fragment['guide_role'] = remainder ? 'remainder' : 'standard'
          fragment['recommended_kind'] = remainder ? 'filler' : 'cabinet'
          result << fragment
        end
      end
    end

    def guide_compatible_with_placement?(guide, entry)
      return false unless entry['front'].to_s != 'open'
      return false unless entry['run_id'].to_s == guide['run_id'].to_s

      levels = [entry['level'].to_s]
      levels.concat(Array(entry['occupies_levels']).map(&:to_s))
      levels.include?(guide['level'].to_s)
    end

    def subtract_interval(intervals, cut_start, cut_end)
      return intervals if cut_end <= cut_start + 0.1

      intervals.each_with_object([]) do |(start, finish), result|
        if cut_end <= start + 0.1 || cut_start >= finish - 0.1
          result << [start, finish]
          next
        end

        left_end = [cut_start, finish].min
        result << [start, left_end] if left_end - start > 0.1

        right_start = [cut_end, start].max
        result << [right_start, finish] if finish - right_start > 0.1
      end
    end

    def unique_guide_id(preferred, used, fallback)
      base = preferred.to_s =~ /\A[A-Z]+\d+\z/ ? preferred.to_s : fallback.to_s
      candidate = base
      suffix = 2
      while used[candidate]
        candidate = "#{base}#{suffix}"
        suffix += 1
      end
      used[candidate] = true
      candidate
    end

    def stamp(root, scene)
      root.set_attribute(Builder::ADICT, 'category', scene['category'])
      root.set_attribute(Builder::ADICT, ADICT_ROLE, 'root')
      root.set_attribute(Builder::ADICT, SCHEMA_ATTRIBUTE, FreeformScene::SCHEMA_ID)
      root.set_attribute(Builder::ADICT, VERSION_ATTRIBUTE, FreeformScene::SCENE_VERSION)
      root.set_attribute(Builder::ADICT, SCENE_ATTRIBUTE, JSON.generate(scene))
      root.set_attribute(Builder::ADICT, 'width', total_width(scene))
      root.set_attribute(Builder::ADICT, 'name', scene['name'])
    end

    def total_width(scene)
      scene['runs'].map { |run| run['clear_length_mm'].to_f }.max.to_f
    end

    def managed_settings?(settings)
      return false unless settings.is_a?(Hash)

      FreeformScene::SCHEMA_ID ==
        LayoutContract.value_of(settings, SCHEMA_ATTRIBUTE).to_s &&
        NESTED_ROLES.include?(LayoutContract.value_of(settings, ADICT_ROLE).to_s)
    end

    def managed_root_settings?(settings)
      managed_settings?(settings) &&
        LayoutContract.value_of(settings, ADICT_ROLE).to_s == 'root'
    end

    def scene_from_settings(settings)
      return nil unless settings.is_a?(Hash)

      raw = LayoutContract.value_of(settings, SCENE_ATTRIBUTE)
      FreeformScene.parse(raw) if raw
    rescue StandardError => e
      puts "[Kitchen Crafter] freeform scene stamp parse failed: #{e.message}"
      nil
    end

    def edit_payload(settings)
      scene = scene_from_settings(settings)
      return nil unless scene

      runs = scene['runs'] || []
      run_by_id = runs.each_with_object({}) { |run, result| result[run['id'].to_s] = run }
      source_run = lambda do |source, fallback|
        runs.detect do |run|
          (run['source_run_id'] || run['input_run_id'] || run['id']).to_s == source
        end || run_by_id[source] || fallback
      end
      shape = scene['shape'].to_s
      if %w[u g].include?(shape)
        run_length = source_run.call('B', runs[1])
        leg_b = source_run.call('A', runs[0])
        leg_c = source_run.call('C', runs[2])
        peninsula = shape == 'g' ? source_run.call('D', runs[3]) : nil
        peninsula ||= runs.detect { |run| run['kind'].to_s == 'peninsula' } if shape == 'g'
      else
        run_length = source_run.call('A', runs[0])
        leg_b = %w[l galley].include?(shape) ? source_run.call('B', runs[1]) : nil
        leg_c = nil
        peninsula = nil
      end
      provenance = scene['provenance'].is_a?(Hash) ? scene['provenance'] : {}
      preferences = provenance['layout_preferences'].is_a?(Hash) ?
        provenance['layout_preferences'] : {}
      requested = provenance['requested_layout_preferences'].is_a?(Hash) ?
        provenance['requested_layout_preferences'] : {}
      build_settings = scene['build_settings']
      build_settings = {} unless build_settings.is_a?(Hash)
      builder_options = build_settings['builder_options']
      builder_options = {} unless builder_options.is_a?(Hash)
      sink_leg = requested['sink_leg'].to_s
      sink_leg = 'auto' unless %w[auto short long].include?(sink_leg)
      fridge_model = preferences['fridge_model'].to_s
      refrigerators = (scene['placements'] || []).select do |entry|
        entry['kind'].to_s == 'refrigeration'
      end
      fixed_fridge = refrigerators.detect do |entry|
        %w[freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595]
          .include?(entry['front'].to_s)
      end
      integrated_fridges = refrigerators.select do |entry|
        entry['front'].to_s == 'fridge_freezer'
      end
      fridge_model = if fixed_fridge
                       LayoutContract.fixed_fridge_spec_for_front(fixed_fridge['front'])['module_model']
                     elsif integrated_fridges.combination(2).any? { |a, b|
                       left, right = [a, b].sort_by { |item| item['position_mm'].to_f }
                       left['run_id'] == right['run_id'] &&
                         (left['position_mm'].to_f + left['width_mm'].to_f - right['position_mm'].to_f).abs <= 0.5
                     }
                       'integrated_fridge_freezer_1200'
                     elsif !integrated_fridges.empty?
                       LayoutContract::DEFAULT_FRIDGE_MODEL
                     elsif LayoutContract.fridge_model?(fridge_model)
                       fridge_model
                     else
                       LayoutContract::DEFAULT_FRIDGE_MODEL
                     end

      {
        'freeform' => true,
        'scene' => scene,
        'recipe' => scene,
        'name' => scene['name'],
        'display_label' => shape,
        'shape' => shape,
        'run_length' => run_length.nil? ? 0 : run_length['clear_length_mm'],
        'leg_b_length' => leg_b.nil? ? 0 : leg_b['clear_length_mm'],
        'leg_c_length' => leg_c.nil? ? 0 : leg_c['clear_length_mm'],
        'peninsula_length' => peninsula.nil? ? 0 : peninsula['clear_length_mm'],
        'seed' => provenance.key?('request_seed') ? provenance['request_seed'] : 1,
        'planning_profile' => LayoutContract.value_of(builder_options, 'planning_profile') || 'nkba_public',
        'cooks' => LayoutContract.value_of(builder_options, 'cooks') || 'one',
        'fridge_side' => preferences['fridge_side'] || LayoutContract::DEFAULT_FRIDGE_SIDE,
        'fridge_model' => fridge_model,
        'sink_selection' => requested['sink_selection'] ||
                            preferences['sink_selection'] || 'auto',
        'sink_gap' => preferences['sink_gap'] || 'adjacent',
        'sink_leg' => sink_leg,
        'cooking_leg' => requested['cooking_leg'] ||
                         preferences['cooking_leg'] || 'auto',
        'feng_shui' => preferences['feng_shui'],
        'oven_sink_gap' => 'one_cabinet',
        'hood_type' => requested['hood_type'] ||
                       preferences['hood_type'] || 'integrated',
        'dishwasher_policy' => requested['dishwasher_policy'] ||
                               preferences['dishwasher_policy'] || 'auto',
        'layout_priority' => requested['layout_priority'] ||
                             preferences['layout_priority'] || 'balanced',
        'corner_access' => requested['corner_access'] ||
                           preferences['corner_access'] || 'auto'
      }
    end

    def cleanup(model, root, created)
      definitions = model.respond_to?(:definitions) ? model.definitions : nil
      return unless definitions && definitions.respond_to?(:remove)

      ([root] + created).compact.uniq.each do |definition|
        begin
          valid = definition.respond_to?(:valid?) ? definition.valid? : true
          shared = definition.respond_to?(:instances) && !definition.instances.empty?
          definitions.remove(definition) if valid && !shared
        rescue StandardError
          KitchenCrafter.report_rescue('freeform_builder.rb:299')
          nil
        end
      end
    end
  end
end

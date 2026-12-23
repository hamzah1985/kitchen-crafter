require 'minitest/autorun'
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_recipe'
require 'kitchen_crafter/layout_openings'
require 'kitchen_crafter/planning_request'
require 'kitchen_crafter/layout_upper_planner'
require 'kitchen_crafter/layout_l_planner'
require 'kitchen_crafter/layout_planner'
require 'kitchen_crafter/layout_validator'

# Milestone 3: the L planning graph (map sections 5.1 to 5.3, 5.7).
class LayoutLPlannerTest < Minitest::Test
  Planner = KitchenCrafter::LayoutPlanner
  L = KitchenCrafter::LayoutLPlanner
  P = KitchenCrafter::PlanningRequest
  C = KitchenCrafter::LayoutContract

  def request(long = 3600, short = 2400, seed = 42, preferences = nil)
    raw = {
      'seed' => seed,
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => long,
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => short,
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    }
    raw['layout_preferences'] = preferences unless preferences.nil?
    P.normalize(raw)
  end

  def one_cabinet_preferences
    { 'fridge_side' => 'left', 'sink_gap' => 'one_cabinet',
      'oven_sink_gap' => 'one_cabinet', 'feng_shui' => true }
  end

  def test_complete_generated_rows_preserve_catalog_base_footprints
    [2800, 3000, 3131, 3600].each do |length|
      %w[left right].each do |side|
        [1, 7, 42].each do |seed|
          recipe = Planner.generate(request(length, 3000, seed,
            one_cabinet_preferences.merge('fridge_side' => side)))
          idx = index(recipe)
          recipe['runs'].each do |run|
            positions = Planner.leg_positions(run, recipe['modules'],
              Planner.base_takeoff_for(run, recipe['joins']))
            wall = run['levels']['wall']
            next unless wall
            wall_entries = wall['module_ids_start_to_end'].map { |id| idx[id] }
            corner_join = recipe['joins'].detect do |join|
              join['type'] == 'inside_corner' &&
                Array(join['run_ids']).map(&:to_s).include?(run['id'].to_s)
            end
            corner_adjacent_id = nil
            if corner_join
              ordered_base = base_modules(recipe, run['id'])
              if corner_join['run_ends'][run['id']] == 'end'
                ordered_base = ordered_base.reverse
              end
              adjacent = ordered_base.detect do |entry|
                entry['level'] != 'tall' &&
                  !%w[corner blind_corner filler].include?(entry['kind'])
              end
              corner_adjacent_id = adjacent && adjacent['id']
            end
            visible_fillers = wall_entries.select do |entry|
              entry['kind'] == 'filler' && entry['front'] == 'filler'
            end.map { |entry| entry['width_mm'] }.sort
            base_fillers = base_modules(recipe, run['id']).select do |entry|
              entry['kind'] == 'filler' && entry['front'] == 'filler'
            end.map { |entry| entry['width_mm'] }.sort
            remaining_fillers = visible_fillers.dup
            base_fillers.each do |width|
              match = remaining_fillers.index { |item| (Float(item) - Float(width)).abs <= 0.001 }
              refute_nil match,
                         "#{length}/#{side}/#{seed}: wall side filler must mirror its base filler"
              remaining_fillers.delete_at(match)
            end
            bounded_corner_fillers = remaining_fillers.all? do |width|
              Float(width) <= KitchenCrafter::LayoutUpperPlanner::MAX_UPPER_FILLER_MM
            end
            assert bounded_corner_fillers,
                   "#{length}/#{side}/#{seed}: corner fitting strips must stay bounded"
            base_modules(recipe, run['id']).each do |base|
              next if base['level'] == 'tall' || %w[corner blind_corner filler].include?(base['kind'])
              assert_includes C::WALL_CATALOG_WIDTHS, base['width_mm'], "#{length}/#{side}/#{seed}"
              pos = positions[base['id']]
              # Only complete footprints outside the structural corner span
              # require a one-to-one upper; clipped corner cells are exceptions.
              corner = wall_entries.select { |entry| %w[corner blind_corner].include?(entry['kind']) }
              covered = wall['spans_mm'].any? do |span|
                pos['start'] >= span[0] - 0.001 && pos['end'] <= span[1] + 0.001 &&
                  !corner.any? { |entry| (entry['width_mm'] - (span[1] - span[0])).abs < 0.001 }
              end
              next unless covered
              upper = wall_entries.detect { |entry| entry['mirrors_base_module_id'] == base['id'] }
              next if upper.nil? && base['id'] == corner_adjacent_id
              refute_nil upper, "#{length}/#{side}/#{seed}/#{base['id']}"
              assert_equal base['width_mm'], upper['width_mm']
            end
          end
        end
      end
    end
  end

  def index(recipe)
    result = {}
    recipe['modules'].each { |m| result[m['id']] = m }
    result
  end

  def base_ids(recipe, run_id)
    run = recipe['runs'].detect { |r| r['id'] == run_id }
    run['levels']['base']['module_ids_start_to_end']
  end

  def base_modules(recipe, run_id)
    idx = index(recipe)
    base_ids(recipe, run_id).map { |id| idx[id] }
  end

  def base_modules_from_corner(recipe, run_id)
    modules = base_modules(recipe, run_id)
    corner_end = recipe['joins'][0]['run_ends'][run_id]
    corner_end == 'start' ? modules : modules.reverse
  end

  def width_of(modules)
    modules.inject(0.0) { |sum, entry| sum + Float(entry['width_mm']) }
  end

  def assert_concealed_hood_over_cooking_center(recipe, label = nil)
    idx = index(recipe)
    cooking = recipe['modules'].select { |entry| entry['cooktop_model'].is_a?(Hash) }
    refute_empty cooking, label

    cooking.each do |base|
      run = recipe['runs'].detect { |entry| entry['id'] == base['run_id'] }
      wall = run && (run['levels'] || {})['wall']
      refute_nil wall, "#{label} #{base['id']} has no wall band for its extractor"
      host = wall['module_ids_start_to_end'].map { |id| idx[id] }.detect do |entry|
        entry['mirrors_base_module_id'] == base['id']
      end

      refute_nil host, "#{label} #{base['id']} has no aligned wall-cabinet host"
      assert_equal ['wall', 600.0, 'generic_hood_wall_low'],
                   [host['level'], Float(host['width_mm']), host['hood_model']['id']], label
    end
  end

  # --- the graph ------------------------------------------------------------

  def test_two_runs_and_one_corner_join
    recipe = Planner.generate(request)

    assert_equal 'l', recipe['display_label']
    assert_equal 2, recipe['runs'].length
    assert_equal 1, recipe['joins'].length
    assert_equal 'inside_corner', recipe['joins'][0]['type']
    assert_equal %w[A B], recipe['joins'][0]['run_ids']
  end

  def test_the_legs_are_perpendicular
    recipe = Planner.generate(request)
    a = recipe['runs'].detect { |r| r['id'] == 'A' }
    b = recipe['runs'].detect { |r| r['id'] == 'B' }

    dot = (a['direction'][0] * b['direction'][0]) +
          (a['direction'][1] * b['direction'][1])
    assert_in_delta 0.0, dot, 0.001, 'the legs must meet at a right angle'
    assert_in_delta 90.0, recipe['joins'][0]['measured_angle_deg'], 0.001
  end

  def test_a_corner_inside_the_square_tolerance_is_still_plannable
    angle = 88.5 * Math::PI / 180.0
    picked = P.normalize(
      'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => C.default_pick_tolerances,
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
          'origin_mm' => [0, 0], 'direction' => [1, 0], 'room_facing_normal' => [0, -1],
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
          'origin_mm' => [3600, 0], 'direction' => [Math.cos(angle), Math.sin(angle)],
          'room_facing_normal' => [Math.sin(angle), -Math.cos(angle)],
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    )

    assert_equal 'l', Planner.generate(picked)['display_label']
  end

  def test_wall_blind_corner_keeps_its_fixed_catalog_projection_without_an_open_gap
    angle = 88.5 * Math::PI / 180.0
    picked = P.normalize(
      'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => C.default_pick_tolerances,
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
          'origin_mm' => [0, 0], 'direction' => [1, 0],
          'room_facing_normal' => [0, -1],
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
          'origin_mm' => [3600, 0],
          'direction' => [Math.cos(angle), Math.sin(angle)],
          'room_facing_normal' => [Math.sin(angle), -Math.cos(angle)],
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    )
    recipe = Planner.generate(picked)
    join = recipe['joins'].first
    wall = join['levels']['wall']
    owner_id = wall['owner_run_id']
    neighbor_id = (join['run_ids'] - [owner_id]).first
    neighbor = recipe['runs'].detect { |run| run['id'] == neighbor_id }
    neighbor_ids = neighbor['levels']['wall']['module_ids_start_to_end']
    ordered_ids = join['run_ends'][neighbor_id] == 'start' ? neighbor_ids : neighbor_ids.reverse
    adjacent = ordered_ids.map do |id|
      recipe['modules'].detect { |entry| entry['id'] == id }
    end.detect { |entry| entry && entry['kind'].to_s == 'storage' }
    refute ordered_ids.map { |id| recipe['modules'].detect { |entry| entry['id'] == id } }.
      any? { |entry| entry && entry['front'].to_s == 'open' }
    assert_in_delta Planner::WALL_BLIND_CORNER_PROJECTION_MM,
                    wall['corner_projection_mm'], 0.001
    refute_nil adjacent
    refute_nil KitchenCrafter::LayoutRecipe.normalize(recipe)
  end

  def test_the_longer_leg_becomes_leg_a
    recipe = Planner.generate(request(2400, 3600))
    a = recipe['runs'].detect { |r| r['id'] == 'A' }
    b = recipe['runs'].detect { |r| r['id'] == 'B' }

    assert_operator a['clear_length_mm'], :>=, b['clear_length_mm']
  end

  # --- corner ownership (map 5.3) ------------------------------------------

  # The corner unit is a module on leg A, so A's own lineup accounts for the
  # square and its takeoff is zero. Leg B, which contributes no module there,
  # gives up the blind-corner projection, including the door-clearance zone.
  def test_the_corner_is_owned_once_by_the_join
    recipe = Planner.generate(request)
    base = recipe['joins'][0]['levels']['base']
    takeoff = base['takeoff_mm']

    assert_equal %w[A B], takeoff.keys.sort
    assert_in_delta 0.0, takeoff['A'], 0.001
    assert_operator takeoff['B'], :>, 0
    assert_equal 'A', base['owner_run_id']
  end

  def test_the_corner_is_a_real_cabinet_not_a_void
    recipe = Planner.generate(request)
    idx = index(recipe)
    base = recipe['joins'][0]['levels']['base']
    dims = recipe['build_settings']['resolved_dimensions']

    assert_equal 'blind_corner', base['solution']
    entry = idx[base['module_id']]
    refute_nil entry, 'the join must name the corner module it owns'
    assert_equal 'blind_corner', entry['kind']
    assert_equal 'blind', entry['front']
    assert_equal 'base', entry['level']
    assert_equal 'A', entry['run_id']

    # Exact catalog footprint at the default depth. A construction-depth change
    # changes the hidden return and therefore the total width by the same delta.
    assert_in_delta L::CORNER_CATALOG_WIDTH_MM, entry['width_mm'], 0.001
    assert_in_delta dims['cabinet_depth_mm'], entry['depth_mm'], 0.001
    assert_in_delta dims['cabinet_depth_mm'] + L::CORNER_CLEARANCE_MM,
                    takeoff_side(recipe), 0.001
    assert_in_delta dims['cabinet_depth_mm'], base['corner_body_depth_mm'], 0.001
    assert_in_delta dims['cabinet_depth_mm'] + L::CORNER_CLEARANCE_MM,
                    base['corner_projection_mm'], 0.001
    assert_in_delta L::CORNER_CLEARANCE_MM, base['corner_clearance_mm'], 0.001
    assert_equal 'left', entry['handedness'], 'the blind return must sit at the owned end'
    refute entry.key?('product_model')
    refute entry.key?('blind_profile')
    refute entry.key?('blind_door_width_mm')
    refute entry.key?('clearance_width_mm')
    assert_equal 0, entry['shelves']

    # It sits at the end of leg A that the join owns.
    ids = base_ids(recipe, 'A')
    owned_end = recipe['joins'][0]['run_ends']['A']
    assert_equal entry['id'], (owned_end == 'start' ? ids.first : ids.last)
    assert_in_delta L::CORNER_CATALOG_WIDTH_MM, entry['width_mm'], 0.001
  end

  def takeoff_side(recipe)
    recipe['joins'][0]['levels']['base']['takeoff_mm']['B']
  end

  # Map 10.3: modules plus takeoffs consume each leg exactly, corner included.
  def test_each_leg_consumes_its_length_exactly
    recipe = Planner.generate(request)
    idx = index(recipe)
    takeoff = recipe['joins'][0]['levels']['base']['takeoff_mm']

    %w[A B].each do |run_id|
      total = base_ids(recipe, run_id).inject(0.0) { |sum, id| sum + idx[id]['width_mm'] }
      run = recipe['runs'].detect { |r| r['id'] == run_id }
      assert_in_delta run['clear_length_mm'] - takeoff[run_id], total, 0.001,
                      "leg #{run_id} does not consume its usable length exactly"
    end
  end

  # --- work centers (map 5.7 L_SPLIT_LONG_WET) -----------------------------

  def test_the_l_has_all_three_work_centers
    recipe = Planner.generate(request)
    centers = recipe['work_centers']

    refute_nil centers['refrigeration']
    refute_nil centers['cleanup']
    refute_nil centers['cooking'], 'an L gains the cooking center a linear run lacks'
  end

  def test_the_refrigerator_sits_at_the_long_legs_exterior_terminal
    recipe = Planner.generate(request)
    fridge = recipe['work_centers']['refrigeration']['module_id']

    assert_equal 'A', index(recipe)[fridge]['run_id']
    # The corner still owns leg A's END; the refrigerator is the first usable
    # cabinet at the opposite terminal. An unavoidable filler follows the
    # refrigerator inward, never before it at the room boundary.
    exterior_to_corner = base_modules_from_corner(recipe, 'A').reverse
    first_cabinet = exterior_to_corner.detect { |entry| entry['kind'] != 'filler' }
    assert_equal fridge, first_cabinet['id'],
                 'the fridge anchors the usable end furthest from the corner'
    run = recipe['runs'].detect { |entry| entry['id'] == 'A' }
    assert_equal [-1, 0], run['direction']
    assert_equal 3600, run['origin_mm'][0]
  end

  def test_pictured_compact_l_keeps_a_real_cabinet_between_sink_and_cooking
    recipe = Planner.generate(request(3000, 2400, 3, one_cabinet_preferences))
    sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }
    oven = recipe['modules'].detect { |entry| entry['kind'] == 'oven' }

    assert_equal sink['run_id'], oven['run_id']
    run = base_modules(recipe, sink['run_id'])
    sink_index = run.index(sink)
    oven_index = run.index(oven)
    left, right = [sink_index, oven_index].sort
    between = run[(left + 1)...right]

    assert_equal ['storage'], between.map { |entry| entry['kind'] }
    assert_equal 200.0, between.first['width_mm']
    assert_equal ['drawers', 1, 0],
                 [between.first['front'], between.first['drawers'],
                  between.first['shelves']]
    assert_equal 'one_cabinet',
                 recipe.dig('provenance', 'layout_preferences', 'oven_sink_gap')
    refute between.first.key?('terminal_compact'),
           'transient compact metadata must not leak into the recipe'
  end

  def test_generated_residual_fillers_are_only_at_exposed_leg_terminals
    recipe = Planner.generate(request)
    idx = index(recipe)
    join = recipe['joins'].first
    filler_count = 0

    recipe['runs'].each do |run|
      entries = base_ids(recipe, run['id']).map { |id| idx[id] }
      indexes = entries.each_index.select do |position|
        entries[position]['kind'] == 'filler'
      end
      filler_count += indexes.length
      next if indexes.empty?

      if join['run_ends'][run['id']] == 'start'
        bank_count = entries.reverse.take_while { |entry| entry['level'] == 'tall' }.length
        edge = entries.length - bank_count
        expected = ((edge - indexes.length)...edge).to_a
        assert_equal expected, indexes,
                     "leg #{run['id']} filler must sit at its exposed end"
      else
        bank_count = entries.take_while { |entry| entry['level'] == 'tall' }.length
        assert_equal (bank_count...(bank_count + indexes.length)).to_a, indexes,
                     "leg #{run['id']} filler must sit at its exposed end"
      end
    end

    assert_operator filler_count, :>, 0, 'the regression fixture needs a real residual filler'
    buffered = recipe['modules'].select do |entry|
      Float(entry['planner_residual_buffer_mm'] || 0.0) > 0.001
    end
    assert_empty buffered, 'generated leftovers must stay fillers, not custom cabinet widths'
  end

  def test_main_fridge_choices_survive_l_planning
    %w[integrated_fridge_freezer_540 integrated_fridge_freezer_1200
       freestanding_fridge_836 top_freezer_700].each do |model|
      recipe = Planner.generate(
        request(4200, 3000, 42,
                'fridge_model' => model, 'sink_gap' => 'adjacent')
      )
      fridges = recipe['modules'].select { |entry| entry['kind'] == 'refrigeration' }
      expected_count = model == 'integrated_fridge_freezer_1200' ? 2 : 1
      # Freestanding fridges reserve an air gap on each side; the integrated
      # ones sit in a normal 600 mm carcass opening.
      expected_width = if model == 'freestanding_fridge_836'
                         836.0 + 2 * C::FRIDGE_AIR_GAP_MM
                       elsif model == 'top_freezer_700'
                         700.0 + 2 * C::FRIDGE_AIR_GAP_MM
                       else
                         600.0
                       end

      assert_equal expected_count, fridges.length
      assert_equal [expected_width] * expected_count,
                   fridges.map { |entry| entry['width_mm'] }
      if model == 'integrated_fridge_freezer_1200'
        assert_equal %w[left right], fridges.map { |entry| entry['hinge'] }
      end
      assert_equal model, recipe['provenance']['layout_preferences']['fridge_model']
    end
  end

  def test_the_sink_is_on_the_long_leg_and_cooking_on_the_short_one
    recipe = Planner.generate(request)
    idx = index(recipe)

    assert_equal 'A', idx[recipe['work_centers']['cleanup']['module_id']]['run_id']
    assert_equal 'B', idx[recipe['work_centers']['cooking']['module_id']]['run_id']
  end

  def test_the_recipe_wide_quartz_sink_reserves_its_full_l_cabinet
    recipe = Planner.generate(
      request(4200, 3000),
      'builder_options' => { 'sink_model' => 'quartz_double_760' }
    )
    sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }

    refute_nil sink
    assert_equal 800.0, sink['width_mm']
    assert_equal 'quartz_double_760', sink['fixture_model']['id']
    assert_equal 'quartz_double_760',
                 recipe['build_settings']['builder_options']['sink_model']

    recipe['runs'].each do |run|
      next unless run['levels']['base']

      modules = base_modules(recipe, run['id'])
      takeoff = recipe['joins'].first['levels']['base']['takeoff_mm'][run['id']]
      assert_in_delta run['clear_length_mm'] - takeoff,
                      width_of(modules), 0.001
    end
  end

  def test_a_large_auto_l_uses_a_double_sink_and_keeps_the_dishwasher_outward
    preferences = one_cabinet_preferences.merge(
      'sink_selection' => 'auto', 'sink_gap' => 'adjacent',
      'oven_sink_gap' => 'adjacent'
    )
    recipe = Planner.generate(request(4200, 3000, 42, preferences))
    sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }
    dishwasher = recipe['modules'].detect { |entry| entry['kind'] == 'dishwasher' }

    refute_nil sink
    refute_nil dishwasher
    assert_equal ['quartz_double_760', 800.0],
                 [sink['fixture_model']['id'], sink['width_mm']]
    assert_equal sink['run_id'], dishwasher['run_id']
    from_corner = base_modules_from_corner(recipe, sink['run_id'])
    sink_index = from_corner.index { |entry| entry['id'] == sink['id'] }
    dishwasher_index = from_corner.index { |entry| entry['id'] == dishwasher['id'] }
    assert_equal 1, (dishwasher_index - sink_index).abs,
                 'the cleanup appliances must stay directly adjacent'
    assert_operator dishwasher_index, :>, sink_index,
                    'the dishwasher door must be farther from the inside corner than the sink'
    assert_equal dishwasher['id'],
                 recipe['work_centers']['cleanup']['dishwasher_module_id']
  end

  def test_one_cabinet_preferences_create_real_l_work_zones
    recipe = Planner.generate(request(3600, 2400, 42,
                                      one_cabinet_preferences))

    # Read leg A from the exterior refrigerator toward its owned corner.
    long = base_modules_from_corner(recipe, 'A').reverse
    fridge_index = long.index { |entry| entry['kind'] == 'refrigeration' }
    sink_index = long.index { |entry| entry['kind'] == 'sink' }
    corner_index = long.index { |entry| entry['kind'] == 'blind_corner' }

    refute_nil fridge_index
    refute_nil sink_index
    refute_nil corner_index
    assert_operator sink_index, :>, fridge_index
    fridge_to_sink = long[(fridge_index + 1)...sink_index]
                   .reject { |entry| entry['kind'] == 'filler' }
    assert_equal 1, fridge_to_sink.length,
                 'one_cabinet must insert one real module between fridge and sink'
    assert_equal 'storage', fridge_to_sink.first['kind']
    assert_equal 600.0, fridge_to_sink.first['width_mm'],
                 'the refrigerator/sink separator must use 600 mm when it fits'

    sink_to_corner = long[(sink_index + 1)...corner_index]
    refute_empty sink_to_corner,
                 'the sink needs worktop-supporting landing toward the corner'
    assert sink_to_corner.all? { |entry| %w[storage filler].include?(entry['kind']) }
    assert_equal 500.0, width_of(sink_to_corner),
                  'the compact secondary landing must remain catalog-sized; residual belongs at the bank'

    # Read leg B from the inside corner toward its exterior terminal.
    short = base_modules_from_corner(recipe, 'B')
    oven_index = short.index { |entry| entry['kind'] == 'oven' }
    refute_nil oven_index
    assert_operator oven_index, :>, 0,
                    'the oven must not be the first cabinet beside the corner'
    corner_to_oven = short[0...oven_index]
    assert_equal 1, corner_to_oven.length,
                 'one_cabinet must insert one real module between corner and oven'
    assert_equal 'storage', corner_to_oven.first['kind']

    outer_landing = short[(oven_index + 1)..-1]
    refute_empty outer_landing,
                 'the oven needs a worktop-supporting landing on its outer side'
    assert outer_landing.all? { |entry| %w[storage filler].include?(entry['kind']) }
    assert_operator width_of(outer_landing), :>=,
                    L::COOKING_OUTER_LANDING_MIN_MM
  end

  def test_optional_tall_unit_is_on_a_refrigerator_bank_or_exposed_leg_end
    recipe = Planner.generate(
      request(3600, 2400, 42, one_cabinet_preferences.merge(
        'tall_cabinet_policy' => 'include'
      ))
    )
    tall = recipe['modules'].detect do |entry|
      entry['level'] == 'tall' && entry['kind'] != 'refrigeration'
    end
    refute_nil tall

    entries = base_modules(recipe, tall['run_id'])
    tall_index = entries.index(tall)
    fridge_index = entries.index { |entry| entry['kind'] == 'refrigeration' }
    join_end = recipe['joins'].first['run_ends'][tall['run_id']]

    if fridge_index && [0, entries.length - 1].include?(fridge_index)
      between = if fridge_index.zero?
                  entries[1...tall_index]
                else
                  entries[(tall_index + 1)...fridge_index]
                end
      assert between.all? { |entry| entry['kind'] == 'filler' },
             'a refrigerator tall bank may only have terminal fillers between it and the fridge'
    else
      exposed_index = join_end.to_s == 'start' ? entries.length - 1 : 0
      between = if exposed_index.zero?
                  entries[0...tall_index]
                else
                  entries[(tall_index + 1)..-1]
                end
      assert between.all? { |entry| entry['kind'] == 'filler' },
             'a non-refrigerator tall unit must be at the exposed leg end'
      terminal = exposed_index.zero? ? entries : entries.reverse
      assert_equal tall['id'], terminal.first['id'],
                   'the non-refrigerator terminal must start with its tall cabinet'
      assert_equal 'filler', terminal[1]['kind'],
                   'the filler must be inside the tall cabinet on the counter side'
    end
  end

  def test_picked_l_with_the_opposite_corner_ends_keeps_the_same_work_zones
    picked = P.normalize(
      'seed' => 42,
      'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => C.default_pick_tolerances,
      'layout_preferences' => one_cabinet_preferences,
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
          'origin_mm' => [3600, 0], 'direction' => [-1, 0],
          'room_facing_normal' => [0, 1],
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
          'origin_mm' => [0, -2400], 'direction' => [0, 1],
          'room_facing_normal' => [1, 0],
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    )
    recipe = Planner.generate(picked)

    assert_equal({ 'A' => 'end', 'B' => 'end' },
                 recipe['joins'][0]['run_ends'])

    long = base_modules_from_corner(recipe, 'A').reverse
    fridge = long.index { |entry| entry['kind'] == 'refrigeration' }
    sink = long.index { |entry| entry['kind'] == 'sink' }
    assert_equal ['storage'],
                 long[(fridge + 1)...sink]
                   .reject { |entry| entry['kind'] == 'filler' }
                   .map { |entry| entry['kind'] }

    short = base_modules_from_corner(recipe, 'B')
    oven = short.index { |entry| entry['kind'] == 'oven' }
    assert_operator oven, :>, 0
    assert_equal ['storage'], short[0...oven].map { |entry| entry['kind'] }

    depth = Float(recipe['build_settings']['resolved_dimensions']['cabinet_depth_mm'])
    a = recipe['runs'].detect { |run| run['id'] == 'A' }
    b = recipe['runs'].detect { |run| run['id'] == 'B' }
    shared = overlap(band(a, 0.0, a['clear_length_mm'], depth),
                     band(b, 0.0, b['clear_length_mm'], depth))
    assert_in_delta depth, shared[0], 0.001
    assert_in_delta depth, shared[1], 0.001
  end

  def test_no_work_center_sits_inside_a_corner_takeoff
    recipe = Planner.generate(request)
    idx = index(recipe)
    takeoff = recipe['joins'][0]['levels']['base']['takeoff_mm']

    %w[refrigeration cleanup cooking].each do |center|
      entry = recipe['work_centers'][center]
      next if entry.nil?

      run_id = idx[entry['module_id']]['run_id']
      offset = takeoff[run_id]
      ids = base_ids(recipe, run_id)
      cursor = offset
      ids.each do |id|
        break if id == entry['module_id']

        cursor += idx[id]['width_mm']
      end
      assert_operator cursor, :>=, offset - 0.001,
                      "#{center} starts inside the corner takeoff"
    end
  end

  # --- both legs get a mirrored wall band ----------------------------------

  def test_each_leg_carries_a_wall_band
    recipe = Planner.generate(request)

    recipe['runs'].each do |run|
      refute_nil run['levels']['wall'], "leg #{run['id']} has no wall band"
      assert_includes %w[full partial], run['levels']['wall']['alignment']['achieved']
    end
  end

  def test_recommended_l_splits_each_wall_band_into_realistic_modules
    recipe = Planner.generate(request(3600, 2400, 42,
                                      one_cabinet_preferences))
    idx = index(recipe)

    recipe['runs'].each do |run|
      ids = run['levels']['wall']['module_ids_start_to_end']
      assert_operator ids.length, :>, 1,
                      "leg #{run['id']} became one oversized wall cabinet"
      ids.each do |id|
        # The current wall blind corner is a fixed 875 mm owner-span product;
        # ordinary wall modules still use the recommended maximum.
        next if idx[id]['level'] == 'wall' && idx[id]['kind'] == 'blind_corner'

        assert_operator idx[id]['width_mm'], :<=, 800,
                        "#{id} exceeds the recommended 800 mm wall width"
      end
    end
  end

  def test_l_adds_a_structural_wall_corner_and_keeps_the_other_leg_clear
    recipe = Planner.generate(request)
    join = recipe['joins'].first
    wall = join['levels']['wall']
    owner_id = wall['owner_run_id']
    owner = recipe['runs'].detect { |run| run['id'] == owner_id }
    corner = recipe['modules'].detect { |entry| entry['id'] == wall['module_id'] }

    assert_equal 'blind_corner', wall['solution']
    assert_equal 'wall', corner['level']
    assert_equal 'blind_corner', corner['kind']
    assert_equal 'blind', corner['front']
    base_corner = recipe['modules'].detect { |entry| entry['id'] == join['levels']['base']['module_id'] }
    neighbor_id = (join['run_ids'] - [owner_id]).first
    base_projection = join['levels']['base']['takeoff_mm'][neighbor_id]
    # The wall corner is a fixed catalog product; ordinary adjacent wall
    # cabinets and a fitting strip resolve any difference from the base seam.
    assert_in_delta KitchenCrafter::LayoutPlanner::WALL_BLIND_CORNER_WIDTH_MM,
                    corner['width_mm'], 0.001
    assert_in_delta KitchenCrafter::LayoutPlanner::WALL_CORNER_DEPTH_MM, corner['depth_mm'], 0.001
    assert_in_delta KitchenCrafter::LayoutPlanner::WALL_BLIND_CORNER_WIDTH_MM,
                    wall['corner_side_mm'], 0.001
    assert_equal 'wall_blind_corner_875_v2', corner['blind_profile']
    assert_in_delta KitchenCrafter::LayoutPlanner::WALL_BLIND_CORNER_WIDTH_MM,
                    corner['width_mm'], 0.001
    assert_in_delta 389.0, corner['depth_mm'], 0.001
    assert_in_delta KitchenCrafter::LayoutPlanner::WALL_BLIND_CORNER_PROJECTION_MM,
                    corner['corner_projection_mm'], 0.001
    assert_in_delta KitchenCrafter::LayoutPlanner::WALL_BLIND_CORNER_PROJECTION_MM,
                    wall['corner_projection_mm'], 0.001
    assert_in_delta corner['width_mm'] - 75.0, corner['frame_width_mm'], 0.001
    assert_in_delta 75.0, corner['corner_setback_mm'], 0.001
    assert_in_delta 370.0, corner['system_depth_mm'], 0.001
    assert_in_delta 400.0, corner['blind_door_width_mm'], 0.001
    assert_in_delta 620.0, corner['cover_panel_stock_width_mm'], 0.001
    assert_in_delta corner['frame_width_mm'] - 402.0, corner['cover_panel_fixed_width_mm'], 0.001
    assert_in_delta 85.0, corner['filler_depth_mm'], 0.001
    assert_in_delta 1.0, corner['fitting_clearance_mm'], 0.001
    assert_in_delta 86.0, corner['filler_depth_mm'] + 1.0, 0.001
    assert_in_delta 0.0, wall['takeoff_mm'][owner_id], 0.001
    assert_in_delta KitchenCrafter::LayoutPlanner::WALL_BLIND_CORNER_PROJECTION_MM,
                    wall['takeoff_mm'][neighbor_id], 0.001

    corner_end = join['run_ends'][owner_id]
    # The reserved span is the corner unit's width along its OWN wall.
    side = KitchenCrafter::LayoutPlanner::WALL_BLIND_CORNER_WIDTH_MM
    interval = corner_end == 'start' ? [0.0, side] :
      [Float(owner['clear_length_mm']) - side, Float(owner['clear_length_mm'])]
    assert(owner['levels']['wall']['spans_mm'].any? do |span|
      (Float(span[0]) - interval[0]).abs <= 0.001 &&
        (Float(span[1]) - interval[1]).abs <= 0.001
    end, 'the owner leg must reserve a dedicated wall-corner span')
    other = recipe['runs'].detect { |run| run['id'] != owner_id }
    refute_includes other['levels']['wall']['module_ids_start_to_end'], corner['id'],
                    'the corner wall cabinet must belong to one leg only'
    assert KitchenCrafter::LayoutValidator.validate(recipe)['valid']
  end

  def test_l_arrow_seed_cycles_the_300_mm_wall_blind_access_variant
    recipe = Planner.generate(request(3600, 2400, 43))
    join = recipe['joins'].first
    wall = join['levels']['wall']
    corner = recipe['modules'].detect { |entry| entry['id'] == wall['module_id'] }

    assert_equal 'wall_blind_corner_875_v2', corner['blind_profile']
    assert_in_delta 300.0, corner['blind_door_width_mm'], 0.001
    assert_in_delta corner['frame_width_mm'] - 302.0, corner['cover_panel_fixed_width_mm'], 0.001
    assert_operator corner['width_mm'], :>=, 875.0
    assert_operator corner['corner_projection_mm'], :>=, 475.0

    normalized = KitchenCrafter::LayoutRecipe.normalize(recipe)
    fixed = normalized['modules'].detect { |entry| entry['id'] == corner['id'] }
    assert_in_delta 300.0, fixed['blind_door_width_mm'], 0.001
    assert_in_delta corner['cover_panel_fixed_width_mm'], fixed['cover_panel_fixed_width_mm'], 0.001
  end

  def test_the_neighboring_wall_cabinet_uses_a_catalog_width_at_the_corner
    # Keep the cooking centre on the other leg: a fixed 600 mm extractor host
    # is the deliberate exception tested immediately below. The wall catalog
    # is authoritative here, so the small corner-datum difference remains a
    # structural reveal rather than becoming a custom-width wall cabinet.
    recipe = Planner.generate(request(3600, 3000, 1, one_cabinet_preferences))
    idx = index(recipe)
    join = recipe['joins'].first
    wall = join['levels']['wall']
    owner_id = wall['owner_run_id']
    neighbor_id = (join['run_ids'] - [owner_id]).first
    neighbor = recipe['runs'].detect { |run| run['id'] == neighbor_id }
    corner_end = join['run_ends'][neighbor_id]
    wall_ids = neighbor['levels']['wall']['module_ids_start_to_end']
    base_ids_for_neighbor = neighbor['levels']['base']['module_ids_start_to_end']
    ordered_wall_ids = corner_end == 'start' ? wall_ids : wall_ids.reverse
    adjacent_wall_id = ordered_wall_ids.detect do |id|
      idx[id]['kind'] != 'filler'
    end
    adjacent_base_id = corner_end == 'start' ? base_ids_for_neighbor.first :
      base_ids_for_neighbor.last
    adjacent_wall = idx[adjacent_wall_id]
    adjacent_base = idx[adjacent_base_id]

    assert_includes C::WALL_CATALOG_WIDTHS, adjacent_wall['width_mm']
    corner_filler = wall_ids.map { |id| idx[id] }.detect do |entry|
      entry['kind'] == 'filler' && Float(entry['width_mm']) <= 100.0
    end
    refute_nil corner_filler,
               'the ordinary corner-adjacent host should resize to leave only a fitting strip'
  end

  def test_a_corner_adjacent_cooktop_keeps_an_exact_concealed_hood_host
    # This fixture isolates the corner-adjacent hood contract. Keep the
    # optional-length tall policy out of it so the assertion remains about the
    # wall-corner filler, not a second full-height storage reservation.
    recipe = Planner.generate(
      request(3600, 2400, 42,
              'tall_cabinet_policy' => 'omit', 'sink_gap' => 'adjacent')
    )
    idx = index(recipe)
    oven = recipe['modules'].detect { |entry| entry['cooktop_model'].is_a?(Hash) }
    run = recipe['runs'].detect { |entry| entry['id'] == oven['run_id'] }
    wall_ids = run['levels']['wall']['module_ids_start_to_end']
    host = wall_ids.map { |id| idx[id] }.detect do |entry|
      entry['mirrors_base_module_id'] == oven['id']
    end

    refute_nil host
    assert_equal 600.0, host['width_mm']
    assert_equal 'generic_hood_wall_low', host['hood_model']['id']
    corner_filler = wall_ids.map { |id| idx[id] }.detect do |entry|
      entry['kind'] == 'filler' && Float(entry['width_mm']) > 100.0
    end
    assert_nil corner_filler,
               'the structural corner fitting, not a wall filler, owns the corner projection difference'
  end

  def test_loading_an_unprofiled_wall_blind_corner_preserves_the_880_legacy_contract
    recipe = Planner.generate(request)
    join = recipe['joins'].first
    wall = join['levels']['wall']
    corner = recipe['modules'].detect { |entry| entry['id'] == wall['module_id'] }
    dims = recipe['build_settings']['resolved_dimensions']

    # Model a recipe saved by the previous release. Absence of a profile is the
    # compatibility signal; load repair may stamp that branch explicitly, but
    # must never reinterpret its installed 880 x 389 geometry as the v2 product.
    corner['width_mm'] = 880.0
    corner['depth_mm'] = 389.0
    %w[blind_profile product_model corner_projection_mm frame_width_mm
       corner_setback_mm cover_panel_stock_width_mm cover_panel_fixed_width_mm
       filler_depth_mm fitting_clearance_mm].each { |key| corner.delete(key) }

    Planner.prepare_corner_wall_modules!(
      recipe['runs'], recipe['joins'], recipe['modules'], dims, false
    )

    owner_id = wall['owner_run_id']
    neighbor_id = (join['run_ids'] - [owner_id]).first
    assert_equal 'wall_blind_corner_880_legacy', corner['blind_profile']
    assert_in_delta 880.0, corner['width_mm'], 0.001
    assert_in_delta 389.0, corner['depth_mm'], 0.001
    assert_in_delta 389.0, corner['corner_projection_mm'], 0.001
    assert_in_delta 880.0, wall['corner_side_mm'], 0.001
    assert_in_delta 389.0, wall['corner_projection_mm'], 0.001
    assert_in_delta 0.0, wall['takeoff_mm'][owner_id], 0.001
    assert_in_delta 389.0, wall['takeoff_mm'][neighbor_id], 0.001
    %w[frame_width_mm corner_setback_mm cover_panel_stock_width_mm
       cover_panel_fixed_width_mm filler_depth_mm fitting_clearance_mm].each do |key|
      refute corner.key?(key), "legacy load unexpectedly gained v2-only #{key}"
    end

    # Once load repair stamps the compatibility marker, subsequent repairs use
    # the explicit legacy branch and remain idempotent.
    first = JSON.generate([wall, corner])
    Planner.prepare_corner_wall_modules!(
      recipe['runs'], recipe['joins'], recipe['modules'], dims, false
    )
    assert_equal first, JSON.generate([wall, corner])
  end

  def test_explicit_v2_wall_blind_corner_is_canonicalized_to_the_fixed_catalog_product
    recipe = Planner.generate(request)
    join = recipe['joins'].first
    wall = join['levels']['wall']
    corner = recipe['modules'].detect { |entry| entry['id'] == wall['module_id'] }

    # Simulate a stale or hand-edited recipe whose profile marker is current
    # but whose cached dimensions still describe the old square approximation.
    corner['width_mm'] = 880.0
    corner['height_mm'] = 700.0
    corner['depth_mm'] = 475.0
    corner['corner_projection_mm'] = 389.0
    corner['frame_width_mm'] = 790.0
    corner['system_depth_mm'] = 360.0
    corner['cover_panel_fixed_width_mm'] = 390.0
    corner['filler_depth_mm'] = 70.0
    corner['fitting_clearance_mm'] = 0.0

    normalized = KitchenCrafter::LayoutRecipe.normalize(recipe)
    repaired = normalized['modules'].detect { |entry| entry['id'] == corner['id'] }
    assert_in_delta Planner::WALL_BLIND_CORNER_WIDTH_MM, repaired['width_mm'], 0.001
    assert_in_delta Planner::WALL_BLIND_CORNER_HEIGHT_MM, repaired['height_mm'], 0.001
    assert_in_delta Planner::WALL_BLIND_CORNER_DEPTH_MM, repaired['depth_mm'], 0.001
    assert_in_delta Planner::WALL_BLIND_CORNER_PROJECTION_MM,
                    repaired['corner_projection_mm'], 0.001
  end

  def test_unknown_wall_blind_corner_profile_is_refused_without_rewriting
    recipe = Planner.generate(request)
    join = recipe['joins'].first
    wall = join['levels']['wall']
    corner = recipe['modules'].detect { |entry| entry['id'] == wall['module_id'] }
    corner['blind_profile'] = 'wall_blind_corner_900_v3'

    error = assert_raises(ArgumentError) do
      KitchenCrafter::LayoutRecipe.normalize(recipe)
    end

    assert_match(/unsupported wall blind-corner profile/, error.message)
    assert_equal 'wall_blind_corner_900_v3', corner['blind_profile']
  end

  def test_unsupported_wall_blind_corner_door_width_is_refused
    recipe = Planner.generate(request)
    wall = recipe['joins'].first['levels']['wall']
    corner = recipe['modules'].detect { |entry| entry['id'] == wall['module_id'] }
    corner['blind_door_width_mm'] = 350.0

    error = assert_raises(ArgumentError) do
      KitchenCrafter::LayoutRecipe.normalize(recipe)
    end

    assert_match(/door width must be 300 or 400 mm/, error.message)
  end

  # The corner sits at leg A's far end and leg B's start, so each leg keeps its
  # takeoff clear at a different end. Hanging cabinets over the void is the
  # failure this guards.
  def test_neither_wall_band_reaches_into_the_corner_void
    recipe = Planner.generate(request)
    join = recipe['joins'][0]
    # The wall band only has to clear how far the corner WALL cabinet projects
    # into the room. The base takeoff is the blind BASE corner's dead zone.
    takeoff = join['levels']['wall']['takeoff_mm']

    recipe['runs'].each do |run|
      spans = run['levels']['wall']['spans_mm']
      clear = run['clear_length_mm']

      if join['run_ends'][run['id']] == 'start'
        assert_operator spans.first[0], :>=, takeoff[run['id']] - 0.001,
                        "leg #{run['id']} hangs cabinets over the corner void"
      else
        assert_operator spans.last[1], :<=, clear - takeoff[run['id']] + 0.001,
                        "leg #{run['id']} hangs cabinets over the corner void"
      end
    end
  end

  def test_generated_uppers_mirror_their_base_widths
    recipe = Planner.generate(request)
    idx = index(recipe)

    recipe['runs'].each do |run|
      run['levels']['wall']['module_ids_start_to_end'].each do |id|
        target = idx[id]['mirrors_base_module_id']
        next if target.nil?

        assert_equal idx[target]['width_mm'], idx[id]['width_mm'],
                     "#{id} does not match #{target}"
      end
    end
  end

  def test_the_fridge_has_nothing_above_it
    recipe = Planner.generate(request)
    fridge = recipe['work_centers']['refrigeration']['module_id']
    wall = recipe['runs'].detect { |r| r['id'] == 'A' }['levels']['wall']
    reserved = wall['reservations'].detect { |r| r['over_module_id'] == fridge }

    refute_nil reserved
    wall['spans_mm'].each do |span|
      overlap = [span[1], reserved['interval_mm'][1]].min -
                [span[0], reserved['interval_mm'][0]].max
      assert_operator overlap, :<=, 0.001
    end
  end

  # --- guardrails -----------------------------------------------------------

  def test_a_leg_too_short_for_the_corner_is_refused
    error = assert_raises(ArgumentError) { Planner.generate(request(3600, 700)) }
    assert_match(/short leg/, error.message)
  end

  def test_a_long_leg_that_cannot_hold_fridge_and_sink_is_refused
    error = assert_raises(ArgumentError) { Planner.generate(request(1700, 1700)) }
    assert_match(/leg/, error.message)
  end

  # A relocation is not viable when it would put wet and hot together without
  # even the shipped 200 mm cabinet. Refuse instead of silently using adjacency.
  def test_l_refuses_when_relocation_would_put_sink_beside_oven
    error = assert_raises(ArgumentError) do
      Planner.generate(request(2500, 2000, 0, one_cabinet_preferences))
    end

    assert_match(/preparation cabinet between sink and oven/, error.message)
  end

  # Even when the full 457 mm secondary landing cannot coexist with the chosen
  # separator, keep the highest-ranked physically buildable cold/wet cabinet
  # before considering adjacency.
  def test_compact_sink_spacing_uses_a_real_separator_when_one_fits
    recipe = Planner.generate(request(3000, 1800, 42, one_cabinet_preferences))
    preferences = recipe['provenance']['layout_preferences']

    assert_equal 'long', preferences['sink_leg']
    assert_equal 'one_cabinet', preferences['sink_gap']
    assert_equal 'one_cabinet',
                 recipe['provenance']['requested_layout_preferences']['sink_gap']
    fallback = recipe['assumptions'].detect do |entry|
      entry.is_a?(Hash) && entry['code'] == 'L_SINK_SPACING_COMPACT_FALLBACK'
    end
    assert_nil fallback

    exterior_to_corner = base_modules_from_corner(recipe, 'A').reverse
    fridge = exterior_to_corner.index { |entry| entry['kind'] == 'refrigeration' }
    sink = exterior_to_corner.index { |entry| entry['kind'] == 'sink' }
    separator = exterior_to_corner[(fridge + 1)...sink]
                 .reject { |entry| entry['kind'] == 'filler' }
    assert_equal ['storage'], separator.map { |entry| entry['kind'] }
    assert_operator separator.first['width_mm'], :>=, 200
  end

  def test_pictured_l_uses_600_before_preserving_the_smaller_far_side_cabinet
    preferences = one_cabinet_preferences.merge(
      'sink_leg' => 'long', 'cooking_leg' => 'short'
    )
    recipe = Planner.generate(request(3200, 1800, 42, preferences))
    exterior_to_corner = base_modules_from_corner(recipe, 'A').reverse
    fridge = exterior_to_corner.index { |entry| entry['kind'] == 'refrigeration' }
    sink = exterior_to_corner.index { |entry| entry['kind'] == 'sink' }
    separator = exterior_to_corner[(fridge + 1)...sink]
                 .reject { |entry| entry['kind'] == 'filler' }

    assert_equal ['storage'], separator.map { |entry| entry['kind'] }
    assert_equal 600.0, separator.first['width_mm']
    assert_equal 'one_cabinet',
                 recipe.dig('provenance', 'layout_preferences', 'sink_gap')
  end

  # An explicit leg choice is obeyed without any relocation notice.
  def test_an_explicit_sink_leg_is_honoured
    preferences = one_cabinet_preferences.merge('sink_leg' => 'short')
    recipe = Planner.generate(request(3600, 2600, 42, preferences))

    assert_equal 'short', recipe['provenance']['layout_preferences']['sink_leg']
    assert_equal 'B', recipe['modules'].detect { |e| e['kind'] == 'sink' }['run_id']
    relocation = recipe['assumptions'].detect do |entry|
      entry.is_a?(Hash) && entry['code'] == 'L_SINK_RELOCATED_TO_SHORT_LEG'
    end
    assert_nil relocation, 'an explicit choice is not a planner fallback'
  end

  def test_short_l_uses_a_compact_real_cooking_landing
    recipe = Planner.generate(request(3600, 1800, 42, one_cabinet_preferences))
    preferences = recipe['provenance']['layout_preferences']

    assert_equal 'one_cabinet', preferences['sink_gap']
    assert_equal 'one_cabinet', preferences['oven_sink_gap']
    assert_equal 'one_cabinet',
                 recipe['provenance']['requested_layout_preferences']['oven_sink_gap']
    fallback = recipe['assumptions'].detect do |entry|
      entry.is_a?(Hash) && entry['code'] == 'L_OVEN_SPACING_COMPACT_FALLBACK'
    end
    assert_nil fallback
    from_corner = base_modules_from_corner(recipe, 'B')
    assert_equal %w[storage oven], from_corner.first(2).map { |entry| entry['kind'] }
    assert_equal 200.0, from_corner.first['width_mm']
  end

  # --- determinism and validity --------------------------------------------

  def test_the_same_seed_reproduces_the_same_l
    assert_equal JSON.generate(Planner.generate(request(3600, 2400, 7))),
                 JSON.generate(Planner.generate(request(3600, 2400, 7)))
  end

  def test_seeded_l_variants_can_move_the_sink_to_the_other_wing
    first = Planner.generate(request(3600, 3000, 1, one_cabinet_preferences))
    second = Planner.generate(request(3600, 3000, 2, one_cabinet_preferences))

    assert_equal 'B', first['modules'].detect { |entry| entry['kind'] == 'sink' }['run_id']
    assert_equal 'A', second['modules'].detect { |entry| entry['kind'] == 'sink' }['run_id']
    assert_equal 'A', first['modules'].detect { |entry| entry['kind'] == 'oven' }['run_id'],
                 'the richer L variant should move the oven to the sink wing'
    assert_equal 'B', second['modules'].detect { |entry| entry['kind'] == 'oven' }['run_id']
    assert_equal 'long', first['provenance']['layout_preferences']['cooking_leg']
    assert_equal 'short', second['provenance']['layout_preferences']['cooking_leg']
    assert_equal 'generic_hob_600',
                 first['modules'].detect { |entry| entry['kind'] == 'oven' }['cooktop_model']['id']
    assert first['assumptions'].any? { |entry| entry['code'] == 'L_WORK_CENTER_SWAP' }
    [first, second].each do |recipe|
      assert_equal 'oven', recipe['modules'].detect { |entry| entry['kind'] == 'oven' }['kind']
      assert_equal 'l', recipe['display_label']
      assert KitchenCrafter::LayoutValidator.validate(recipe)['valid']
      assert_concealed_hood_over_cooking_center(recipe)
    end
  end

  def test_feasible_l_family_arrow_cycle_has_three_meaningful_work_zone_plans
    expected = [%w[A B], %w[B A], %w[B B]].sort
    rooms = [[3000, 2600], [3000, 2800], [3000, 3000], [3100, 2900],
             [3200, 2800], [3200, 3000], [3400, 3000], [3600, 3200]]

    rooms.each do |long, short|
      recipes = (0..5).map do |seed|
        Planner.generate(request(long, short, seed, one_cabinet_preferences))
      end
      assignments = recipes.map do |recipe|
        sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }
        oven = recipe['modules'].detect { |entry| entry['kind'] == 'oven' }
        [sink['run_id'], oven['run_id']]
      end

      assert_equal expected, assignments.uniq.sort,
                   "#{long}x#{short} must cycle cold+wet, cold+hot, and wet+hot relationships"
      recipes.each do |recipe|
        refrigerator = recipe['modules'].detect do |entry|
          entry['kind'] == 'refrigeration'
        end
        assert_equal 'A', refrigerator['run_id'], "#{long}x#{short}"
        assert KitchenCrafter::LayoutValidator.validate(recipe)['valid'],
               "#{long}x#{short}"
        assert_concealed_hood_over_cooking_center(recipe, "#{long}x#{short} arrow cycle")
      end
    end
  end

  def test_constrained_3000_square_swap_keeps_real_preparation_space
    recipes = (42..44).map do |seed|
      Planner.generate(request(3000, 3000, seed, one_cabinet_preferences))
    end
    assignments = recipes.map do |recipe|
      sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }
      oven = recipe['modules'].detect { |entry| entry['kind'] == 'oven' }
      [sink['run_id'], oven['run_id']]
    end

    assert_equal [%w[B B], %w[B A], %w[A B]], assignments,
                 'successive arrows must cycle wet+hot, cold+hot, and cold+wet wings'

    swapped = recipes[1]
    exterior_to_corner = base_modules_from_corner(swapped, 'A').reverse
    real_kinds = exterior_to_corner.reject { |entry| entry['kind'] == 'filler' }
                                    .map { |entry| entry['kind'] }
    assert_equal %w[refrigeration storage oven], real_kinds.first(3),
                 'compact swap needs real preparation space between fridge and oven'
    assert_equal 'blind_corner', real_kinds.last
    preparation = exterior_to_corner.detect { |entry| entry['kind'] == 'storage' }
    assert_operator preparation['width_mm'].to_f, :>=, 200
    assert swapped['assumptions'].any? { |entry|
      entry['code'] == 'L_WORK_CENTER_SWAP'
    }
  end

  def test_explicit_work_zone_relationships_apply_across_similar_l_kitchens
    relationships = {
      'cold_wet' => ['long', 'short', 'A', 'B'],
      'cold_hot' => ['short', 'long', 'B', 'A'],
      'wet_hot' => ['short', 'short', 'B', 'B']
    }
    rooms = [[3000, 2600], [3000, 3000], [3200, 3000], [3400, 3000]]

    rooms.each do |long, short|
      relationships.each do |name, values|
        sink_leg, cooking_leg, sink_run, oven_run = values
        preferences = one_cabinet_preferences.merge(
          'sink_leg' => sink_leg, 'cooking_leg' => cooking_leg
        )
        recipe = Planner.generate(request(long, short, 0, preferences))
        sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }
        oven = recipe['modules'].detect { |entry| entry['kind'] == 'oven' }

        assert_equal sink_run, sink['run_id'], "#{long}x#{short} #{name} sink"
        assert_equal oven_run, oven['run_id'], "#{long}x#{short} #{name} cooking"
        assert KitchenCrafter::LayoutValidator.validate(recipe)['valid'],
               "#{long}x#{short} #{name}"
      end
    end

    compact = Planner.generate(
      request(3200, 3000, 0, one_cabinet_preferences.merge(
                'sink_leg' => 'long', 'cooking_leg' => 'short'
              ))
    )
    assert_equal 'one_cabinet', compact['provenance']['layout_preferences']['sink_gap']
    assert_equal 'one_cabinet',
                 compact['provenance']['requested_layout_preferences']['sink_gap']
    refute compact['assumptions'].any? { |entry|
      entry['code'] == 'L_REQUESTED_COLD_WET_COMPACT_SPACING'
    }

    exterior_to_corner = base_modules_from_corner(compact, 'A').reverse
    fridge = exterior_to_corner.index { |entry| entry['kind'] == 'refrigeration' }
    sink = exterior_to_corner.index { |entry| entry['kind'] == 'sink' }
    assert_equal ['storage'],
                 exterior_to_corner[(fridge + 1)...sink]
                   .reject { |entry| entry['kind'] == 'filler' }
                   .map { |entry| entry['kind'] }
  end

  def test_explicit_long_long_assignment_keeps_both_requested_separators
    preferences = one_cabinet_preferences.merge(
      'sink_leg' => 'long', 'cooking_leg' => 'long'
    )
    (0..7).each do |seed|
      recipe = Planner.generate(request(5000, 2400, seed, preferences))
      exterior_to_corner = base_modules_from_corner(recipe, 'A').reverse
      fridge_index = exterior_to_corner.index do |entry|
        entry['kind'] == 'refrigeration'
      end
      sink_index = exterior_to_corner.index { |entry| entry['kind'] == 'sink' }
      oven_index = exterior_to_corner.index { |entry| entry['kind'] == 'oven' }
      cold_wet = exterior_to_corner[(fridge_index + 1)...sink_index]
                 .reject { |entry| entry['kind'] == 'filler' }
      wet_hot = exterior_to_corner[(sink_index + 1)...oven_index]

      assert_equal ['storage'], cold_wet.map { |entry| entry['kind'] }
      assert_equal ['storage'], wet_hot.map { |entry| entry['kind'] }
      assert_equal 600.0, cold_wet.first['width_mm'],
                   "seed #{seed} demoted the refrigerator/sink separator"
      assert_operator wet_hot.first['width_mm'], :>=, 200
      assert_equal 'one_cabinet',
                   recipe['provenance']['layout_preferences']['sink_gap']
      assert_equal 'one_cabinet',
                   recipe['provenance']['layout_preferences']['oven_sink_gap']
      assert KitchenCrafter::LayoutValidator.validate(recipe)['valid']
    end
  end

  def test_explicit_relocation_records_sink_and_cooking_leg_fallbacks
    preferences = one_cabinet_preferences.merge(
      'sink_leg' => 'short', 'cooking_leg' => 'short',
      'sink_gap' => 'adjacent', 'oven_sink_gap' => 'adjacent'
    )
    recipe = Planner.generate(request(5000, 1100, 0, preferences))
    effective = recipe['provenance']['layout_preferences']
    requested = recipe['provenance']['requested_layout_preferences']
    codes = recipe['assumptions'].map { |entry| entry['code'] }

    assert_equal %w[long long],
                 [effective['sink_leg'], effective['cooking_leg']]
    assert_equal %w[short short],
                 [requested['sink_leg'], requested['cooking_leg']]
    assert_includes codes, 'L_SINK_LEG_ADJUSTED_FOR_COOKING'
    assert_includes codes, 'L_COOKING_LEG_UNAVAILABLE'
  end

  def test_tighter_l_uses_a_compact_cold_wet_separator_when_it_fits
    recipes = (0..5).map do |seed|
      Planner.generate(request(2800, 2800, seed, one_cabinet_preferences))
    end
    assignments = recipes.map do |recipe|
      sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }
      oven = recipe['modules'].detect { |entry| entry['kind'] == 'oven' }
      [sink['run_id'], oven['run_id']]
    end

    assert_equal [%w[A B], %w[B A], %w[B B]].sort, assignments.uniq.sort
    recipes.each do |recipe|
      assert KitchenCrafter::LayoutValidator.validate(recipe)['valid']
    end

    cold_wet = recipes.detect do |recipe|
      sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }
      oven = recipe['modules'].detect { |entry| entry['kind'] == 'oven' }
      sink['run_id'] == 'A' && oven['run_id'] == 'B'
    end
    exterior_to_corner = base_modules_from_corner(cold_wet, 'A').reverse
    fridge = exterior_to_corner.index { |entry| entry['kind'] == 'refrigeration' }
    sink = exterior_to_corner.index { |entry| entry['kind'] == 'sink' }
    separator = exterior_to_corner[(fridge + 1)...sink]
                 .reject { |entry| entry['kind'] == 'filler' }
    assert_equal ['storage'], separator.map { |entry| entry['kind'] }
    assert_equal 300.0, separator.first['width_mm']
  end

  def test_refrigerator_sink_separator_uses_600_400_300_200_priority
    expected = {
      2400.0 => 600,
      1800.0 => 600,
      1799.0 => 400,
      1599.0 => 300,
      1499.0 => 200
    }

    expected.each do |usable, width|
      (0..4).each do |seed|
        actual = L.preferred_landing_width(
          usable, 1200.0, L::SINK_SECONDARY_LANDING_MIN_MM,
          Random.new(seed), 'mirror_base_seams',
          { 'layout_priority' => %w[balanced prep storage][seed % 3] }, true
        )
        assert_equal width, actual,
                     "#{usable.round} mm usable, seed #{seed}"
      end
    end
  end

  def test_explicit_cooking_location_creates_distinct_realistic_work_zones
    long_cooking = Planner.generate(
      request(3600, 3000, 2,
              one_cabinet_preferences.merge('cooking_leg' => 'long'))
    )
    short_cooking = Planner.generate(
      request(3600, 3000, 2,
              one_cabinet_preferences.merge('cooking_leg' => 'short'))
    )

    assert_equal 'A', long_cooking['modules'].detect { |entry| entry['kind'] == 'oven' }['run_id']
    assert_equal 'B', long_cooking['modules'].detect { |entry| entry['kind'] == 'sink' }['run_id']
    assert_equal 'B', short_cooking['modules'].detect { |entry| entry['kind'] == 'oven' }['run_id']
    assert_equal 'A', short_cooking['modules'].detect { |entry| entry['kind'] == 'sink' }['run_id']
    assert_equal 'long', long_cooking['provenance']['layout_preferences']['cooking_leg']
    assert_equal 'short', short_cooking['provenance']['layout_preferences']['cooking_leg']
  end

  def test_blind_wall_corner_access_can_be_fixed_to_300_or_400_mm
    %w[300 400].each do |door|
      recipe = Planner.generate(
        request(3600, 3000, 2,
                one_cabinet_preferences.merge('corner_access' => door))
      )
      corner = recipe['modules'].detect do |entry|
        entry['level'] == 'wall' && entry['blind_profile']
      end

      refute_nil corner
      assert_equal door.to_f, corner['blind_door_width_mm']
      assert_equal door,
                   recipe['provenance']['layout_preferences']['corner_access']
    end
  end

  def test_l_layout_priority_changes_the_landing_width_choice
    prep = L.preferred_landing_width(
      2600.0, 1200.0, 305.0, Random.new(1), 'mirror_base_seams',
      'layout_priority' => 'prep'
    )
    storage = L.preferred_landing_width(
      2600.0, 1200.0, 305.0, Random.new(1), 'mirror_base_seams',
      'layout_priority' => 'storage'
    )

    assert_operator prep, :>, storage
  end

  def test_noncompact_l_landing_refusals_include_far_landing_space
    dims = Planner::DEFAULT_DIMENSIONS
    long_preferences = {
      'fridge_side' => 'left', 'sink_gap' => 'adjacent',
      'oven_sink_gap' => 'one_cabinet', 'sink_leg' => 'short',
      'cooking_leg' => 'long', 'fridge_model' => 'top_freezer_700'
    }
    corner_width = L.blind_corner_width(dims)
    error = assert_raises(ArgumentError) do
      L.plan_long_leg(
        { 'clear_length_mm' => 3000 }, corner_width, dims,
        Random.new(1), 'mirror_base_seams', 'end', long_preferences
      )
    end
    assert_match(/at least 3175 mm/, error.message)
    assert_kind_of Array, L.plan_long_leg(
      { 'clear_length_mm' => 3175 }, corner_width, dims,
      Random.new(1), 'mirror_base_seams', 'end', long_preferences
    )

    short_preferences = {
      'sink_gap' => 'one_cabinet', 'oven_sink_gap' => 'adjacent',
      'sink_leg' => 'short', 'cooking_leg' => 'long'
    }
    takeoff = L.corner_takeoff(dims)
    error = assert_raises(ArgumentError) do
      L.plan_short_leg(
        { 'clear_length_mm' => 1925 }, takeoff, dims,
        Random.new(1), 'mirror_base_seams', 'end', short_preferences
      )
    end
    assert_match(/at least 1926 mm/, error.message)
    assert_kind_of Array, L.plan_short_leg(
      { 'clear_length_mm' => 1926 }, takeoff, dims,
      Random.new(1), 'mirror_base_seams', 'end', short_preferences
    )
  end

  def test_a_range_of_l_kitchens_all_satisfy_the_v2_contract
    [[3000, 2400], [3600, 2400], [4200, 3000], [5000, 3600], [3600, 1800]].each do |long, short|
      recipe = Planner.generate(request(long, short))
      assert_equal 'l', recipe['display_label'], "#{long}x#{short}"
      assert_equal 2, recipe['runs'].length
      assert_concealed_hood_over_cooking_center(recipe, "#{long}x#{short}")
    end
  end

  def test_the_corner_unit_records_its_equal_depth_assumption
    recipe = Planner.generate(request)
    codes = recipe['assumptions'].map { |a| a['code'] }
    assert_equal 2, recipe['provenance']['planner_version']
    assert_includes codes, 'CORNER_UNIT_ASSUMES_EQUAL_RUN_DEPTHS'
    assert_includes codes, 'FENG_SHUI_TIER1_ONLY'
    # The corner is filled now, so the old waste warning must not linger.
    refute_includes codes, 'DEAD_CORNER_WASTES_CORNER_VOLUME'
  end

  # A leg too short for the corner unit plus its work centers is refused with a
  # length the user can act on, rather than quietly dropping back to a void.
  # This is the case where NEITHER leg can hold the sink, so relocating it
  # cannot rescue the request and the actionable error is the right answer.
  def test_a_leg_too_short_for_the_corner_unit_says_how_long_it_must_be
    error = assert_raises(ArgumentError) { Planner.generate(request(1800, 1800)) }
    assert_match(/corner unit/, error.message)
    assert_match(/lengthen this run to at least (\d+) mm/, error.message)
    needed = error.message[/at least (\d+) mm/, 1].to_i
    assert_operator needed, :>, 1800
    # Lengthening only that leg still must not bypass the wet/hot cabinet rule
    # on the other constrained leg. A viable pair of lengths does build.
    assert_raises(ArgumentError) { Planner.generate(request(needed, 1800)) }
    assert_equal 'l', Planner.generate(request(3000, 2400))['display_label']
  end

  # A small L is not rescued by moving the sink beside the oven.
  def test_a_long_leg_with_no_room_for_the_sink_is_safely_refused
    error = assert_raises(ArgumentError) do
      Planner.generate(request(2000, 2000, 42, one_cabinet_preferences))
    end

    assert_match(/preparation cabinet between sink and oven/, error.message)
  end

  # An explicit impossible leg cannot be relaxed into an unsafe same-wing pair.
  def test_an_impossible_explicit_sink_leg_is_safely_refused
    preferences = one_cabinet_preferences.merge('sink_leg' => 'long')
    error = assert_raises(ArgumentError) do
      Planner.generate(request(2000, 2000, 42, preferences))
    end

    assert_match(/lengthen this run|preparation cabinet/, error.message)
  end

  # --- the frame the legs live in ------------------------------------------

  # A run's origin/direction is the FRONT line of its cabinets and LayoutBuilder
  # grows each carcass away from the room, so the wall behind a run stands one
  # depth beyond its origin line. Leg B therefore does NOT begin at leg A's
  # endpoint. It once did, which slid B diagonally by one depth on each axis:
  # the legs' carcass bands then overlapped nowhere, the inside corner never
  # formed, and the corner worktop covered bare floor between two runs that had
  # each still surrendered a cabinet to a takeoff resolving nothing.
  #
  # Bands are computed here exactly as LayoutBuilder.run_transform places them:
  # local +X onto the direction, local +Y onto -normal (away from the room).
  # `across` shifts the band away from the room, which is how a corner unit that
  # is deeper than its run stands proud of the run's front line.
  def band(run, from, length, depth, across = 0.0)
    d = run['direction'].map { |v| Float(v) }
    n = run['room_facing_normal'].map { |v| Float(v) }
    o = run['origin_mm'].map { |v| Float(v) }
    near = across
    far = across + depth
    corners = [[from, near], [from + length, near], [from + length, far], [from, far]]
    points = corners.map do |lx, ly|
      [o[0] + (d[0] * lx) - (n[0] * ly), o[1] + (d[1] * lx) - (n[1] * ly)]
    end
    { x: [points.map(&:first).min, points.map(&:first).max],
      y: [points.map(&:last).min, points.map(&:last).max] }
  end

  def overlap(a, b)
    x = [a[:x][1], b[:x][1]].min - [a[:x][0], b[:x][0]].max
    y = [a[:y][1], b[:y][1]].min - [a[:y][0], b[:y][0]].max
    [[x, 0].max, [y, 0].max]
  end

  def interval_gap(left, right, axis)
    values = [left[axis][0] - right[axis][1],
              right[axis][0] - left[axis][1]]
    [values.max, 0.0].max
  end

  def test_the_two_legs_share_exactly_one_corner_square
    recipe = Planner.generate(request(3600, 2400))
    depth = recipe['build_settings']['resolved_dimensions']['cabinet_depth_mm']
    a = recipe['runs'].detect { |r| r['id'] == 'A' }
    b = recipe['runs'].detect { |r| r['id'] == 'B' }

    # The full wall bands, corner takeoffs included.
    band_a = band(a, 0.0, Float(a['clear_length_mm']), depth)
    band_b = band(b, 0.0, Float(b['clear_length_mm']), depth)
    shared = overlap(band_a, band_b)

    # An L whose legs touch nowhere is two detached runs, not a kitchen.
    assert_in_delta depth, shared[0], 0.001,
                    "the legs' bands must overlap by one carcass depth in X"
    assert_in_delta depth, shared[1], 0.001,
                    "the legs' bands must overlap by one carcass depth in Y"
  end

  # Connected picked edges describe the same fitted corner as typed lengths.
  # Treating their shared endpoint as both cabinet-front origins leaves the two
  # carcass bands touching at only one point, which is the visible "jumped out"
  # second leg reported from SketchUp.
  def test_picked_l_lines_are_reframed_into_one_continuous_corner_square
    picked = P.normalize(
      'seed' => 42,
      'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => C.default_pick_tolerances,
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
          'origin_mm' => [0, 0], 'direction' => [1, 0],
          'room_facing_normal' => [0, -1],
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
          'origin_mm' => [3600, 0], 'direction' => [0, -1],
          'room_facing_normal' => [-1, 0],
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    )
    recipe = Planner.generate(picked)
    depth = recipe['build_settings']['resolved_dimensions']['cabinet_depth_mm']
    a = recipe['runs'].detect { |run| run['source_run_id'] == 'A' }
    b = recipe['runs'].detect { |run| run['source_run_id'] == 'B' }
    shared = overlap(
      band(a, 0.0, Float(a['clear_length_mm']), depth),
      band(b, 0.0, Float(b['clear_length_mm']), depth)
    )

    assert_in_delta depth, shared[0], 0.001
    assert_in_delta depth, shared[1], 0.001
    assert_equal({ 'A' => 'end', 'B' => 'start' },
                 recipe['joins'][0]['run_ends'])
  end

  # Every base cabinet in the whole L, placed the way LayoutBuilder places it -
  # the corner unit on its own square, everything else on its band - and no two
  # solids may share space.
  def base_boxes(recipe)
    idx = index(recipe)
    depth = recipe['build_settings']['resolved_dimensions']['cabinet_depth_mm']
    takeoff = recipe['joins'][0]['levels']['base']['takeoff_mm']
    ends = recipe['joins'][0]['run_ends']
    boxes = {}

    %w[A B].each do |run_id|
      run = recipe['runs'].detect { |r| r['id'] == run_id }
      cursor = ends[run_id] == 'start' ? Float(takeoff[run_id]) : 0.0
      boxes[run_id] = base_ids(recipe, run_id).map do |id|
        entry = idx[id]
        width = Float(entry['width_mm'])
        box = if entry['kind'] == 'corner'
                # Square, standing proud of the band by its extra depth, at the
                # end the join owns.
                side = width
                along = ends[run_id] == 'start' ? 0.0 : cursor
                band(run, along, side, side, depth - side)
              else
                band(run, cursor, width, depth)
              end
        cursor += width
        [id, box]
      end
    end
    boxes
  end

  def test_no_cabinet_on_one_leg_intersects_a_cabinet_on_the_other
    boxes = base_boxes(Planner.generate(request(3600, 2400)))

    boxes['A'].each do |a_id, a_box|
      boxes['B'].each do |b_id, b_box|
        gap = overlap(a_box, b_box)
        refute (gap[0] > 0.001 && gap[1] > 0.001),
               "#{a_id} and #{b_id} occupy the same space (#{gap.inspect} mm)"
      end
    end
  end

  def test_explicit_right_hand_l_has_no_cross_leg_intersections
    preferences = one_cabinet_preferences.merge('fridge_side' => 'right')
    boxes = base_boxes(Planner.generate(request(3600, 2400, 42, preferences)))

    boxes['A'].each do |a_id, a_box|
      boxes['B'].each do |b_id, b_box|
        gap = overlap(a_box, b_box)
        refute (gap[0] > 0.001 && gap[1] > 0.001),
               "#{a_id} and #{b_id} occupy the same space (#{gap.inspect} mm)"
      end
    end
  end

  def test_the_non_owner_starts_50_mm_clear_of_the_blind_return_in_both_hands
    %w[left right].each do |side|
      preferences = { 'fridge_side' => side, 'sink_gap' => 'adjacent',
                       'oven_sink_gap' => 'adjacent' }
      recipe = Planner.generate(request(3600, 2400, 42, preferences))
      boxes = base_boxes(recipe)
      corner_id = recipe['joins'][0]['levels']['base']['module_id']
      corner_box = boxes['A'].detect { |id, _box| id == corner_id }[1]
      neighbour_box = boxes['B'].first[1]
      gaps = %i[x y].map { |axis| interval_gap(corner_box, neighbour_box, axis) }

      assert_in_delta L::CORNER_CLEARANCE_MM, gaps.max, 0.001, side
      assert_operator gaps.min, :<=, 0.001, side
    end
  end

  # The corner unit is what closes the L: it must touch the last cabinet on its
  # own leg and the first on the other, leaving no strip of bare floor between
  # the two runs.
  def test_the_corner_unit_closes_both_legs
    recipe = Planner.generate(request(3600, 2400))
    idx = index(recipe)
    boxes = base_boxes(recipe)
    corner_id = recipe['joins'][0]['levels']['base']['module_id']
    corner_box = (boxes['A'] + boxes['B']).detect { |id, _b| id == corner_id }[1]

    neighbours = { 'A' => base_ids(recipe, 'A').reject { |id| id == corner_id }.last,
                   'B' => base_ids(recipe, 'B').first }

    neighbours.each_pair do |run_id, id|
      box = (boxes[run_id].detect { |bid, _b| bid == id })[1]
      gap = overlap(corner_box, box)
      # Touching means overlapping fully across one axis and exactly zero along
      # the other: flush, no interpenetration and no gap.
      assert_operator gap.max, :>, 0.001, "#{id} does not reach the corner unit"
      assert_in_delta 0.0, gap.min, 0.001, "#{id} overlaps the corner unit"
    end

    # And the unit really is the original catalog blind base: 1270 along its owner run,
    # ordinary cabinet depth toward the wall.
    entry = idx[corner_id]
    assert_in_delta corner_box[:x][1] - corner_box[:x][0], entry['width_mm'], 0.001
    depth = recipe['build_settings']['resolved_dimensions']['cabinet_depth_mm']
    assert_in_delta corner_box[:y][1] - corner_box[:y][0], depth, 0.001
  end
end

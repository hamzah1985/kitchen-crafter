require 'minitest/autorun'
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_recipe'
require 'kitchen_crafter/layout_openings'
require 'kitchen_crafter/planning_request'
require 'kitchen_crafter/layout_migration'
require 'kitchen_crafter/layout_validator'
require 'kitchen_crafter/layout_upper_planner'
require 'kitchen_crafter/layout_l_planner'
require 'kitchen_crafter/layout_planner'

# Milestone 1: the Auto controls become a PlanningRequest, and the planner emits
# a populated one-run v2 recipe.
class LayoutPlannerTest < Minitest::Test
  def generated_linear_with_base_storage_front(value = nil, run_length = 4800)
    preferences = {}
    preferences['base_storage_front'] = value unless value.nil?
    request = KitchenCrafter::PlanningRequest.normalize(
      'seed' => 11,
      'layout_preferences' => preferences,
      'runs' => [{ 'id' => 'A', 'kind' => 'wall',
                   'clear_length_mm' => run_length,
                   'room_facing_normal_status' => 'user_confirmed' }]
    )
    KitchenCrafter::LayoutPlanner.generate(request)
  end

  def base_storage_modules(recipe)
    recipe['modules'].select do |entry|
      entry['level'] == 'base' && entry['kind'] == 'storage'
    end
  end

  def test_generated_base_storage_uses_the_25_25_50_drawer_default
    recipe = generated_linear_with_base_storage_front
    storage = base_storage_modules(recipe)

    refute_empty storage
    assert storage.all? { |entry| entry['front'] == 'drawers' }
    assert storage.all? { |entry| entry['drawers'] == 3 }
    assert storage.all? do |entry|
      entry['drawer_profile'] == KitchenCrafter::LayoutRecipe::DRAWER_PROFILE_25_25_50
    end
    assert_equal 'drawers',
                 recipe['provenance']['layout_preferences']['base_storage_front']
  end

  def test_generated_sink_uses_two_drawers_when_drawers_are_selected
    recipe = generated_linear_with_base_storage_front('drawers')
    sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }

    refute_nil sink
    assert_equal ['drawers', 2, 0],
                 [sink['front'], sink['drawers'], sink['shelves']]
    assert_nil sink['rows']
    assert_nil sink['drawer_profile'],
               'the two-drawer sink variant does not use the three-drawer profile'
  end

  def test_generated_sink_returns_to_its_dedicated_door_when_drawers_are_not_selected
    %w[doors drawer_door].each do |front_choice|
      recipe = generated_linear_with_base_storage_front(front_choice)
      sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }

      refute_nil sink
      assert_equal ['door', 0, 0],
                   [sink['front'], sink['drawers'], sink['shelves']],
                 "unexpected sink front for #{front_choice}"
    end
  end

  def test_drawer_preference_does_not_replace_under_sink_waste_sorter
    sink = {
      'kind' => 'sink', 'level' => 'base',
      'front' => 'under_sink_waste_sorting_600',
      'drawers' => 1, 'shelves' => 0
    }

    KitchenCrafter::LayoutPlanner.apply_base_storage_fronts!(
      [sink], {}, 'base_storage_front' => 'drawers'
    )

    assert_equal ['under_sink_waste_sorting_600', 1, 0],
                 [sink['front'], sink['drawers'], sink['shelves']]
  end

  def test_generated_base_storage_can_use_doors_without_changing_work_centres
    recipe = generated_linear_with_base_storage_front('doors')
    storage = base_storage_modules(recipe)

    refute_empty storage
    assert storage.all? { |entry| entry['front'] == 'door' }
    assert storage.all? { |entry| entry['drawers'].zero? && entry['shelves'] == 1 }
    recipe['modules'].reject { |entry| storage.include?(entry) }.each do |entry|
      refute_equal 'custom', entry['front'],
                   "#{entry['kind']} was incorrectly converted into storage fronts"
    end
  end

  def test_generated_base_storage_can_use_one_top_drawer_over_doors
    recipe = generated_linear_with_base_storage_front('drawer_door')
    storage = base_storage_modules(recipe)
    plinth = recipe['build_settings']['resolved_dimensions']['plinth_height_mm']

    refute_empty storage
    storage.each do |entry|
      assert_equal ['custom', 1, 1],
                   [entry['front'], entry['drawers'], entry['shelves']]
      assert_equal %w[drawer door], entry['rows'].map { |row| row['type'] }
      assert_in_delta 200.0, entry['rows'][0]['height'], 0.001
      assert_equal 1, entry['rows'][1]['shelves']
      total = entry['rows'].inject(0.0) { |sum, row| sum + row['height'] }
      assert_in_delta entry['height_mm'] - plinth, total, 0.001
    end
    assert_equal 'drawer_door',
                 recipe['provenance']['requested_layout_preferences']['base_storage_front']
  end

  def test_compact_200_separator_keeps_the_catalog_one_drawer_front
    %w[drawers doors drawer_door].each do |front_choice|
      recipe = generated_linear_with_base_storage_front(front_choice, 2000)
      compact = base_storage_modules(recipe).detect do |entry|
        entry['width_mm'].to_f == 200.0
      end

      refute_nil compact, "#{front_choice} plan lost its 200 mm separator"
      assert_equal ['drawers', 1, 0],
                   [compact['front'], compact['drawers'], compact['shelves']]
      assert compact['rows'].nil? || compact['rows'].empty?,
             'the compact catalog product must not inherit a generic row layout'
    end
  end

  def test_normalized_compact_separator_is_not_rewritten_by_front_updates
    recipe = generated_linear_with_base_storage_front('doors', 2000)
    compact = base_storage_modules(recipe).detect do |entry|
      entry['width_mm'].to_f == 200.0
    end
    refute_nil compact
    compact.delete('terminal_compact')
    compact.delete('compact_one_drawer')

    KitchenCrafter::LayoutPlanner.apply_base_storage_fronts!(
      recipe['modules'], recipe['build_settings']['resolved_dimensions'],
      'base_storage_front' => 'doors'
    )

    assert_equal ['drawers', 1, 0],
                 [compact['front'], compact['drawers'], compact['shelves']]
  end

  # --- manual reflow: removed cabinets must stay removed --------------------
  #
  # The dialog marks a removed cabinet as kind `filler` with front `open`:
  # reserved space with nothing in it. reflow_manual used to force every filler
  # back to front `filler`, which is a real board — so the panel the user had
  # just deleted reappeared in the model on the very next reflow.
  def reflow_request(front)
    planner = KitchenCrafter::LayoutPlanner
    recipe = planner.generate(
      KitchenCrafter::PlanningRequest.normalize(
        'seed' => 3,
        'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
                     'room_facing_normal_status' => 'user_confirmed' }]
      )
    )
    run = recipe['runs'][0]
    ids = run['levels']['base']['module_ids_start_to_end']
    index = {}
    recipe['modules'].each { |m| index[m['id']] = m }
    slots = ids.map do |id|
      entry = index[id]
      { 'id' => id, 'kind' => entry['kind'], 'width_mm' => entry['width_mm'],
        'front' => entry['front'], 'drawers' => entry['drawers'], 'shelves' => entry['shelves'] }
    end
    # Turn the first cabinet into the empty space a removal leaves behind.
    slots[0] = slots[0].merge('kind' => 'filler', 'front' => front,
                              'drawers' => 0, 'shelves' => 0)
    [recipe, [{ 'id' => 'A', 'modules' => slots }]]
  end

  def test_a_removed_cabinet_stays_empty_through_a_manual_reflow
    recipe, manual = reflow_request('open')
    out = KitchenCrafter::LayoutPlanner.reflow_manual(recipe, manual)
    first = out['modules'].detect { |m| m['id'] == out['runs'][0]['levels']['base']['module_ids_start_to_end'][0] }

    assert_equal 'filler', first['kind']
    assert_equal 'open', first['front'],
                 'reserved space must not be rebuilt as a filler board'
  end

  # Builds the same single-run recipe as reflow_request, but hands the caller
  # the raw slot list so a test can state exactly what the dialog sent.
  def manual_reflow(&block)
    planner = KitchenCrafter::LayoutPlanner
    recipe = planner.generate(
      KitchenCrafter::PlanningRequest.normalize(
        'seed' => 3,
        # These tests exercise the legacy manual-reflow round trip. Keep the
        # historical compact refrigerator/sink relationship explicit so the
        # fixture does not accidentally test the new Settings default.
        'layout_preferences' => { 'sink_gap' => 'adjacent' },
        'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
                     'room_facing_normal_status' => 'user_confirmed' }]
      )
    )
    ids = recipe['runs'][0]['levels']['base']['module_ids_start_to_end']
    index = {}
    recipe['modules'].each { |m| index[m['id']] = m }
    slots = ids.map do |id|
      entry = index[id]
      { 'id' => id, 'kind' => entry['kind'], 'width_mm' => entry['width_mm'],
        'front' => entry['front'], 'drawers' => entry['drawers'],
        'shelves' => entry['shelves'] }
    end
    block.call(slots)
    out = planner.reflow_manual(recipe, [{ 'id' => 'A', 'modules' => slots }])
    map = {}
    out['modules'].each { |m| map[m['id']] = m }
    [out, map]
  end

  # Builder builds a sink base with drawer fronts for real — the fronts that
  # reach the bowl become false fronts and shallow boxes go in below. The reflow
  # used to force every sink back to a door, so adding a sink to a drawer
  # cabinet silently threw the drawers away on the next planner round trip.
  def test_a_sink_base_keeps_the_drawer_fronts_it_was_given
    _out, map = manual_reflow do |slots|
      sink = slots.detect { |entry| entry['kind'] == 'sink' }
      refute_nil sink
      sink.merge!('front' => 'drawers', 'drawers' => 3)
    end
    first = map[map.keys.first]
    sink = map.values.detect { |m| m['kind'] == 'sink' }

    refute_nil sink, 'the sink slot survived the reflow'
    assert_equal 'drawers', sink['front'],
                 'a sink base must keep drawer fronts instead of reverting to a door'
    assert_equal 3, sink['drawers'], 'the drawer count must survive with the front'
    refute_nil first
  end

  def test_manual_reflow_keeps_an_explicit_equal_drawer_profile
    _out, map = manual_reflow do |slots|
      storage = slots.detect do |entry|
        entry['kind'] == 'storage' && entry['front'] == 'drawers' &&
          entry['drawers'].to_i == 3
      end
      refute_nil storage
      storage['drawer_profile'] = KitchenCrafter::LayoutRecipe::DRAWER_PROFILE_EQUAL
    end

    storage = map.values.detect do |entry|
      entry['kind'] == 'storage' && entry['front'] == 'drawers'
    end
    refute_nil storage
    assert_equal KitchenCrafter::LayoutRecipe::DRAWER_PROFILE_EQUAL,
                 storage['drawer_profile']
  end

  def test_a_manual_pantry_keeps_its_lower_drawer_count_through_reflow
    _out, map = manual_reflow do |slots|
      slot = slots.detect { |entry| entry['width_mm'].to_f == 600.0 }
      refute_nil slot, 'the reference run needs one 600 mm slot'
      slot.merge!(
        'kind' => 'storage', 'level' => 'tall', 'front' => 'pantry',
        'height_mm' => 2080, 'depth_mm' => 619,
        'drawers' => 4, 'shelves' => 0,
        'occupies_levels' => %w[base wall]
      )
    end
    pantry = map.values.detect { |entry| entry['front'] == 'pantry' }

    refute_nil pantry, 'manual reflow changed the pantry family'
    assert_equal ['storage', 'tall', 4, %w[base wall]],
                 [pantry['kind'], pantry['level'], pantry['drawers'],
                  pantry['occupies_levels']]
  end

  def test_manual_reflow_preserves_module_open_overrides
    _out, map = manual_reflow do |slots|
      slots[0] = slots[0].merge('open' => 100)
      slots[1] = slots[1].merge('open' => 0)
    end

    assert map.values.any? { |entry| entry['open'] == 100.0 },
           'the fully open cabinet lost its local override'
    assert map.values.any? { |entry| entry.key?('open') && entry['open'] == 0.0 },
           'the explicit closed override was treated as absent'
  end

  def test_manual_reflow_preserves_viewer_organization_metadata
    _out, map = manual_reflow do |slots|
      slots[0] = slots[0].merge(
        'label' => 'Breakfast drawers', 'locked' => true, 'hidden' => true
      )
    end

    edited = map.values.detect { |entry| entry['label'] == 'Breakfast drawers' }
    refute_nil edited, 'the renamed module disappeared during reflow'
    assert_equal true, edited['locked']
    assert_equal true, edited['hidden']
  end

  def test_manual_reflow_preserves_handing_hinge_and_door_layout
    _out, map = manual_reflow do |slots|
      slots[0] = slots[0].merge(
        'handedness' => 'right', 'hinge' => 'right', 'doors' => 'double'
      )
    end

    edited = map.values.detect { |entry| entry['doors'] == 'double' }
    refute_nil edited, 'the cabinet with an explicit leaf layout disappeared'
    assert_equal 'right', edited['handedness']
    assert_equal 'right', edited['hinge']
    assert_equal 'double', edited['doors']
  end

  def test_manual_reflow_preserves_a_custom_section_sink_front
    _out, map = manual_reflow do |slots|
      sink = slots.detect { |entry| entry['kind'] == 'sink' }
      refute_nil sink
      sink.merge!(
        'front' => 'custom', 'drawers' => 0, 'shelves' => 0,
        'rows' => [
          { 'type' => 'door', 'height' => 300, 'shelves' => 0 },
          { 'type' => 'drawer', 'height' => 500 }
        ],
        'fixture_model' => {
          'id' => 'apron_ceramic', 'version' => 1,
          'source' => 'module_override'
        }
      )
    end

    sink = map.values.detect { |entry| entry['kind'] == 'sink' }
    refute_nil sink
    assert_equal 'custom', sink['front']
    assert_equal %w[door drawer], sink['rows'].map { |row| row['type'] }
    assert_equal 'apron_ceramic', sink['fixture_model']['id']
  end

  def test_a_sink_base_with_no_usable_front_still_falls_back_to_a_door
    _out, map = manual_reflow do |slots|
      sink = slots.detect { |entry| entry['kind'] == 'sink' }
      refute_nil sink
      sink['front'] = 'oven_housing'
    end
    sink = map.values.detect { |m| m['kind'] == 'sink' }

    assert_equal 'door', sink['front'],
                 'a front that cannot carry a bowl must still fall back to a door'
  end

  def test_a_manual_dishwasher_keeps_its_front_model_and_cleanup_role
    out, map = manual_reflow do |slots|
      slot = slots.detect { |entry| entry['width_mm'].to_f == 600.0 }
      refute_nil slot, 'the reference run needs one 600 mm slot'
      slot.merge!(
        'kind' => 'dishwasher',
        'front' => 'built_in_dishwasher_598',
        'drawers' => 0,
        'shelves' => 0,
        'appliance_model' => {
          'id' => 'generic_dishwasher_598', 'version' => 1
        }
      )
    end
    dishwasher = map.values.detect { |entry| entry['kind'] == 'dishwasher' }

    refute_nil dishwasher
    assert_equal 'built_in_dishwasher_598', dishwasher['front']
    assert_equal 'base', dishwasher['level']
    assert_equal 0, dishwasher['drawers']
    assert_equal 0, dishwasher['shelves']
    assert_equal 'generic_dishwasher_598',
                 dishwasher['appliance_model']['id']
    assert_equal dishwasher['id'],
                 out['work_centers']['cleanup']['dishwasher_module_id']
  end

  def test_a_manual_pullout_waste_sorter_survives_reflow
    _out, map = manual_reflow do |slots|
      slot = slots.detect { |entry| entry['width_mm'].to_f == 600.0 }
      refute_nil slot, 'the reference run needs one 600 mm slot'
      slot.merge!(
        'kind' => 'waste', 'front' => 'pullout_waste_sorting_600',
        'drawers' => 2, 'shelves' => 0,
        'waste_model' => {
          'id' => 'generic_waste_sorting_40l', 'version' => 1
        }
      )
    end
    waste = map.values.detect { |entry| entry['kind'] == 'waste' }

    refute_nil waste
    assert_equal 'pullout_waste_sorting_600', waste['front']
    assert_equal 'base', waste['level']
    assert_equal [2, 0], [waste['drawers'], waste['shelves']]
    assert_equal 'generic_waste_sorting_40l', waste['waste_model']['id']
  end

  def test_a_manual_under_sink_waste_sorter_survives_reflow
    _out, map = manual_reflow do |slots|
      slot = slots.detect { |entry| entry['kind'] == 'sink' }
      refute_nil slot, 'the reference run needs one 600 mm slot'
      slot.merge!(
        'kind' => 'sink', 'front' => 'under_sink_waste_sorting_600',
        'level' => 'wall', 'width_mm' => 400,
        'height_mm' => 500, 'depth_mm' => 500,
        'drawers' => 1, 'shelves' => 0,
        'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 },
        'waste_model' => {
          'id' => 'generic_under_sink_waste_20l', 'version' => 1
        }
      )
    end
    waste = map.values.detect do |entry|
      entry['front'] == 'under_sink_waste_sorting_600'
    end

    refute_nil waste
    assert_equal ['sink', 'base', 600.0, 710.0, 597.0, 1, 0],
                 [waste['kind'], waste['level'], waste['width_mm'],
                  waste['height_mm'], waste['depth_mm'], waste['drawers'],
                  waste['shelves']]
    assert_equal 'apron_ceramic', waste['fixture_model']['id']
    assert_equal 'generic_under_sink_waste_20l',
                 waste['waste_model']['id']
  end

  def test_a_manual_oven_keeps_the_selected_combi_through_reflow
    _out, map = manual_reflow do |slots|
      slot = slots.detect { |entry| entry['width_mm'].to_f == 600.0 }
      refute_nil slot, 'the reference run needs one 600 mm slot'
      slot.merge!(
        'kind' => 'oven', 'front' => 'oven_housing',
        'drawers' => 1, 'shelves' => 0,
        'appliance_model' => {
          'id' => 'built_in_combi_microwave_595', 'version' => 1,
          'source' => 'module_override'
        }
      )
    end
    oven = map.values.detect { |entry| entry['kind'] == 'oven' }

    refute_nil oven
    assert_equal 'oven_housing', oven['front']
    assert_equal 'built_in_combi_microwave_595',
                 oven['appliance_model']['id']
    assert_equal 'module_override', oven['appliance_model']['source']
  end

  def test_a_manual_tall_oven_and_microwave_stack_survives_reflow
    _out, map = manual_reflow do |slots|
      slot = slots.detect { |entry| entry['width_mm'].to_f == 600.0 }
      refute_nil slot, 'the reference run needs one 600 mm slot'
      slot.merge!(
        'kind' => 'oven', 'level' => 'tall', 'front' => 'oven_micro',
        'height_mm' => 2080, 'depth_mm' => 619,
        'drawers' => 2, 'shelves' => 0,
        'occupies_levels' => %w[base wall],
        # A stale single-oven selector must not leak into the two-cavity stack.
        'appliance_model' => {
          'id' => 'generic_oven_600', 'version' => 1,
          'source' => 'module_override'
        }
      )
    end
    stack = map.values.detect { |entry| entry['front'] == 'oven_micro' }

    refute_nil stack, 'manual reflow changed the oven/microwave stack family'
    assert_equal ['oven', 'tall', %w[base wall]],
                 [stack['kind'], stack['level'], stack['occupies_levels']]
    assert_equal [2080.0, 619.0, 2, 0],
                 [stack['height_mm'], stack['depth_mm'],
                  stack['drawers'], stack['shelves']]
    refute stack.key?('appliance_model'),
           'the two-cavity stack acquired the single-oven product selector'
  end

  def test_manual_reflow_preserves_and_canonicalizes_the_freestanding_cooker
    _out, map = manual_reflow do |slots|
      slot = slots.detect { |entry| entry['width_mm'].to_f == 600.0 }
      refute_nil slot, 'the reference run needs one 600 mm slot'
      slot.merge!(
        'kind' => 'storage', 'level' => 'tall',
        'front' => 'freestanding_cooker_600',
        'width_mm' => 800, 'height_mm' => 2280, 'depth_mm' => 750,
        'drawers' => 4, 'shelves' => 5,
        'appliance_model' => {
          'id' => 'generic_oven_600', 'version' => 1
        },
        'cooktop_model' => {
          'id' => 'generic_gas_hob_600', 'version' => 1
        },
        'fixture_model' => {
          'id' => 'apron_ceramic', 'version' => 1
        },
        'waste_model' => {
          'id' => 'generic_waste_sorting_40l', 'version' => 1
        }
      )
    end
    cooker = map.values.detect do |entry|
      entry['front'] == 'freestanding_cooker_600'
    end

    refute_nil cooker
    assert_equal 'oven', cooker['kind']
    assert_equal 'base', cooker['level']
    assert_equal [600.0, 900.0, 600.0],
                 %w[width_mm height_mm depth_mm].map { |key| cooker[key] }
    assert_equal 0, cooker['drawers']
    assert_equal 0, cooker['shelves']
    refute cooker.key?('appliance_model')
    refute cooker.key?('cooktop_model')
    refute cooker.key?('fixture_model')
    refute cooker.key?('waste_model')
  end


  def test_manual_reflow_preserves_and_canonicalizes_the_washing_machine
    _out, map = manual_reflow do |slots|
      slot = slots.detect { |entry| entry['width_mm'].to_f == 600.0 }
      refute_nil slot, 'the reference run needs one 600 mm slot'
      slot.merge!(
        'kind' => 'storage', 'level' => 'tall',
        'front' => 'freestanding_washing_machine_600',
        'width_mm' => 800, 'height_mm' => 2280, 'depth_mm' => 750,
        'drawers' => 4, 'shelves' => 5,
        'appliance_model' => {
          'id' => 'generic_oven_600', 'version' => 1
        },
        'cooktop_model' => {
          'id' => 'generic_gas_hob_600', 'version' => 1
        },
        'fixture_model' => {
          'id' => 'apron_ceramic', 'version' => 1
        },
        'waste_model' => {
          'id' => 'generic_waste_sorting_40l', 'version' => 1
        }
      )
    end
    washer = map.values.detect do |entry|
      entry['front'] == 'freestanding_washing_machine_600'
    end

    refute_nil washer
    assert_equal 'laundry', washer['kind']
    assert_equal 'base', washer['level']
    assert_equal [600.0, 850.0, 659.0],
                 %w[width_mm height_mm depth_mm].map { |key| washer[key] }
    assert_equal 0, washer['drawers']
    assert_equal 0, washer['shelves']
    %w[appliance_model cooktop_model fixture_model waste_model].each do |key|
      refute washer.key?(key)
    end
  end

  # The Custom editor writes the module's own height and depth. The reflow
  # rebuilt every manual module at the band default, so pressing "Update … in
  # kitchen set" appeared to do nothing: the edit reverted as soon as the
  # planner answered.
  def test_a_manual_slot_keeps_its_own_height_and_depth_through_a_reflow
    _out, map = manual_reflow do |slots|
      storage = slots.detect { |slot| slot['kind'] == 'storage' }
      refute_nil storage, 'the reference run needs a regular storage cabinet'
      storage.merge!('height_mm' => 700.0, 'depth_mm' => 500.0)
    end
    edited = map.values.detect { |m| (m['height_mm'] - 700.0).abs < 0.001 }

    refute_nil edited, 'the edited height must survive the planner round trip'
    assert_in_delta 500.0, edited['depth_mm'], 0.001,
                    'the edited depth must survive the planner round trip'
  end

  def test_a_manual_slot_keeps_finishing_parts_through_a_reflow
    finishing = {
      'left_side' => 'end', 'right_side' => 'none',
      'panel_thickness_mm' => 19.0,
      'upstand' => true, 'upstand_height_mm' => 110.0,
      'upstand_thickness_mm' => 20.0
    }
    _out, map = manual_reflow do |slots|
      storage = slots.detect { |slot| slot['kind'] == 'storage' }
      storage['finishing_parts'] = finishing
    end
    edited = map.values.detect { |entry| entry['finishing_parts'] }

    refute_nil edited
    assert_equal finishing, edited['finishing_parts']
  end

  def test_a_manual_custom_front_keeps_its_section_rows_through_a_reflow
    rows = [
      { 'type' => 'drawer', 'height' => 200.0 },
      { 'type' => 'door', 'height' => 600.0, 'shelves' => 2, 'style' => 'glass' }
    ]
    _out, map = manual_reflow do |slots|
      storage = slots.detect { |slot| slot['kind'] == 'storage' }
      storage['front'] = 'custom'
      storage['drawers'] = 0
      storage['rows'] = rows
    end
    custom = map.values.detect { |entry| entry['front'] == 'custom' }

    refute_nil custom
    assert_equal rows, custom['rows']
  end

  def test_a_manual_display_preset_keeps_exact_rows_and_height_through_reflow
    rows = [
      { 'type' => 'door', 'height' => 800.0, 'shelves' => 2, 'style' => 'glass' },
      { 'type' => 'door', 'height' => 1200.0, 'shelves' => 3, 'style' => 'shaker' }
    ]
    _out, map = manual_reflow do |slots|
      storage = slots.detect { |slot| slot['kind'] == 'storage' }
      storage['level'] = 'tall'
      storage['front'] = 'display'
      storage['height_mm'] = 2080.0
      storage['depth_mm'] = 619.0
      storage['drawers'] = 0
      storage['rows'] = rows
    end
    display = map.values.detect { |entry| entry['front'] == 'display' }

    refute_nil display
    assert_equal 'tall', display['level']
    assert_equal %w[base wall], display['occupies_levels']
    assert_equal 2080.0, display['height_mm']
    assert_equal rows, display['rows']
  end

  # An older dialog omits the two fields entirely; those modules must keep
  # rebuilding at the band default rather than collapsing to zero.
  def test_a_slot_without_a_stated_size_still_uses_the_band_default
    out, map = manual_reflow { |_slots| }
    dims = out['build_settings']['resolved_dimensions']
    base = map.values.detect { |m| m['level'] == 'base' }

    assert_in_delta Float(dims['base_height_mm']), base['height_mm'], 0.001
    assert_in_delta Float(dims['cabinet_depth_mm']), base['depth_mm'], 0.001
  end

  def test_a_real_filler_strip_is_still_a_filler_after_a_reflow
    recipe, manual = reflow_request('filler')
    out = KitchenCrafter::LayoutPlanner.reflow_manual(recipe, manual)
    first = out['modules'].detect { |m| m['id'] == out['runs'][0]['levels']['base']['module_ids_start_to_end'][0] }

    assert_equal 'filler', first['front'],
                 'a residual strip is real material and must stay one'
  end

  # A filler with no front stated at all still defaults to a real strip.
  def test_a_filler_slot_with_no_front_defaults_to_material
    recipe, manual = reflow_request('filler')
    manual[0]['modules'][0].delete('front')
    out = KitchenCrafter::LayoutPlanner.reflow_manual(recipe, manual)
    first = out['modules'].detect { |m| m['id'] == out['runs'][0]['levels']['base']['module_ids_start_to_end'][0] }

    assert_equal 'filler', first['front']
  end

  # The corner cabinet is a graph anchor, not an editable cabinet. This is a
  # regression for the old Auto dialog, which could send the corner id as an
  # open filler while leaving the inside-corner join pointing at that id.
  def test_manual_l_reflow_restores_a_corner_that_an_old_dialog_demoted
    planner = KitchenCrafter::LayoutPlanner
    recipe = planner.generate(
      KitchenCrafter::PlanningRequest.normalize(
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
            'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
            'room_facing_normal_status' => 'user_confirmed' }
        ]
      )
    )
    join = recipe['joins'].detect { |entry| entry['type'] == 'inside_corner' }
    corner_id = join['levels']['base']['module_id']
    index = {}
    recipe['modules'].each { |entry| index[entry['id']] = entry }

    manual_runs = recipe['runs'].map do |run|
      slots = run['levels']['base']['module_ids_start_to_end'].map do |id|
        entry = index[id]
        slot = { 'id' => id, 'kind' => entry['kind'], 'width_mm' => entry['width_mm'],
                 'front' => entry['front'], 'drawers' => entry['drawers'],
                 'shelves' => entry['shelves'] }
        next slot unless id == corner_id

        slot.merge('kind' => 'filler', 'front' => 'open', 'drawers' => 0, 'shelves' => 0)
      end
      { 'id' => run['id'], 'modules' => slots }
    end

    out = planner.reflow_manual(recipe, manual_runs)
    corner = out['modules'].detect { |entry| entry['id'] == corner_id }

    assert_equal 'blind_corner', corner['kind']
    assert_equal 'blind', corner['front']
    assert_equal corner_id, out['joins'][0]['levels']['base']['module_id']
    assert_equal corner_id, out['runs'].first['levels']['base']['module_ids_start_to_end'].last
  end

  def test_manual_l_reflow_keeps_an_end_blind_corner_after_an_appended_module
    planner = KitchenCrafter::LayoutPlanner
    recipe = planner.generate(
      KitchenCrafter::PlanningRequest.normalize(
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
            'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
            'room_facing_normal_status' => 'user_confirmed' }
        ]
      )
    )
    join = recipe['joins'].detect { |entry| entry['type'] == 'inside_corner' }
    corner_id = join['levels']['base']['module_id']
    owner_id = join['levels']['base']['owner_run_id']
    run = recipe['runs'].detect { |entry| entry['id'] == owner_id }
    index = recipe['modules'].each_with_object({}) { |entry, memo| memo[entry['id']] = entry }
    slots = run['levels']['base']['module_ids_start_to_end'].reject do |id|
      id == corner_id
    end.map do |id|
      entry = index[id]
      { 'id' => id, 'kind' => entry['kind'], 'level' => entry['level'],
        'width_mm' => entry['width_mm'], 'front' => entry['front'],
        'drawers' => entry['drawers'], 'shelves' => entry['shelves'] }
    end
    donor = slots.detect { |slot| slot['kind'] == 'storage' && slot['width_mm'] > 100 }
    refute_nil donor
    donor['width_mm'] -= 100
    slots << { 'id' => 'added-storage', 'kind' => 'storage', 'level' => 'base',
               'width_mm' => 100, 'front' => 'door', 'drawers' => 0, 'shelves' => 1 }

    out = planner.reflow_manual(recipe, [{ 'id' => owner_id, 'modules' => slots }])
    rebuilt_run = out['runs'].detect { |entry| entry['id'] == owner_id }
    rebuilt_join = out['joins'].detect { |entry| entry['type'] == 'inside_corner' }

    assert_equal corner_id, rebuilt_run['levels']['base']['module_ids_start_to_end'].last
    assert_equal corner_id, rebuilt_join['levels']['base']['module_id']
  end

  def test_stale_l_recipe_repair_recreates_a_missing_corner_before_build
    planner = KitchenCrafter::LayoutPlanner
    recipe = planner.generate(
      KitchenCrafter::PlanningRequest.normalize(
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600 },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400 }
        ]
      )
    )
    corner_id = recipe['joins'][0]['levels']['base']['module_id']
    recipe['modules'].reject! { |entry| entry['id'] == corner_id }

    repaired = KitchenCrafter::LayoutRecipe.parse(
      planner.repair_structural_corners!(recipe)
    )
    corner = repaired['modules'].detect { |entry| entry['id'] == corner_id }

    assert_equal 'blind_corner', corner['kind']
    assert_equal 'blind', corner['front']
    assert_includes repaired['runs'].first['levels']['base']['module_ids_start_to_end'], corner_id
  end

  def test_no_op_l_reflow_preserves_both_wall_corner_exclusions
    planner = KitchenCrafter::LayoutPlanner
    recipe = planner.generate(
      KitchenCrafter::PlanningRequest.normalize(
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600 },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400 }
        ]
      )
    )
    index = recipe['modules'].each_with_object({}) { |entry, out| out[entry['id']] = entry }
    manual = recipe['runs'].map do |run|
      { 'id' => run['id'],
        'modules' => run['levels']['base']['module_ids_start_to_end'].map { |id| index[id] } }
    end

    reflowed = planner.reflow_manual(recipe, manual)
    expected = recipe['runs'].map { |run| [run['id'], run['levels']['wall']['spans_mm']] }.to_h
    actual = reflowed['runs'].map { |run| [run['id'], run['levels']['wall']['spans_mm']] }.to_h

    assert_equal expected, actual
    # The wall assembly keeps its fixed catalog owner span and return instead
    # of inheriting the independently configurable base-corner footprint.
    assert_equal({ 'A' => 0.0, 'B' => 475.0 },
                 reflowed['joins'][0]['levels']['wall']['takeoff_mm'])
    wall = reflowed['joins'][0]['levels']['wall']
    wall_corner = reflowed['modules'].detect { |entry| entry['id'] == wall['module_id'] }
    assert_equal 'wall_blind_corner_875_v2', wall_corner['blind_profile']
    base_corner = reflowed['modules'].detect do |entry|
      entry['id'] == reflowed['joins'][0]['levels']['base']['module_id']
    end
    assert_equal [875.0, 389.0, 475.0, 800.0, 75.0],
                   wall_corner.values_at('width_mm', 'depth_mm',
                                        'corner_projection_mm', 'frame_width_mm',
                                        'corner_setback_mm')
  end

  def test_l_reflow_adjusts_the_catalog_blind_return_to_new_construction_depth
    planner = KitchenCrafter::LayoutPlanner
    recipe = planner.generate(
      KitchenCrafter::PlanningRequest.normalize(
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600 },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400 }
        ]
      )
    )
    index = recipe['modules'].each_with_object({}) { |entry, out| out[entry['id']] = entry }
    manual = recipe['runs'].map do |run|
      { 'id' => run['id'],
        # Model an older open dialog whose explicit manual snapshot predates
        # planner_residual_buffer_mm. Ruby must recover the reserve from the
        # authoritative recipe while module ids and widths are unchanged.
        'modules' => run['levels']['base']['module_ids_start_to_end'].map do |id|
          copy = KitchenCrafter::LayoutContract.deep_copy(index[id])
          copy.delete('planner_residual_buffer_mm')
          copy
        end }
    end

    reflowed = planner.reflow_manual(
      recipe, manual, 'resolved_dimensions' => { 'cabinet_depth_mm' => 650 }
    )
    corner = reflowed['modules'].detect { |entry| entry['kind'] == 'blind_corner' }
    base = reflowed['joins'][0]['levels']['base']

    assert_in_delta 1301.0, corner['width_mm'], 0.001
    assert_in_delta 650.0, corner['depth_mm'], 0.001
    assert_equal({ 'A' => 0.0, 'B' => 700.0 }, base['takeoff_mm'])
    # Deepening the base carcass changes only the base corner. The wall product
    # remains its fixed catalog assembly and return.
    assert_equal({ 'A' => 0.0, 'B' => 475.0 },
                 reflowed['joins'][0]['levels']['wall']['takeoff_mm'])
    wall = reflowed['joins'][0]['levels']['wall']
    wall_corner = reflowed['modules'].detect { |entry| entry['id'] == wall['module_id'] }
    assert_equal 'wall_blind_corner_875_v2', wall_corner['blind_profile']
    assert_equal [875.0, 389.0, 475.0, 370.0],
                  wall_corner.values_at('width_mm', 'depth_mm',
                                       'corner_projection_mm', 'system_depth_mm')
    reflowed['runs'].each do |run|
      ids = run['levels']['base']['module_ids_start_to_end']
      total = ids.inject(0.0) do |sum, id|
        sum + reflowed['modules'].detect { |entry| entry['id'] == id }['width_mm']
      end
      expected = run['clear_length_mm'] - base['takeoff_mm'][run['id']]
      assert_in_delta expected, total, 0.001, run['id']
    end
  end

  P = KitchenCrafter::PlanningRequest
  Planner = KitchenCrafter::LayoutPlanner
  C = KitchenCrafter::LayoutContract

  def request(length = 3000, seed = 42, prefs = {}, policy = 'mirror_base_seams')
    P.normalize(
      'seed' => seed,
      'alignment_policy' => policy,
      'layout_preferences' => { 'fridge_side' => 'left',
                                'sink_gap' => 'adjacent' }.merge(prefs),
      'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => length,
                   'direction' => [1, 0], 'room_facing_normal' => [0, 1],
                   'room_facing_normal_status' => 'user_confirmed' }]
    )
  end

  def test_linear_planner_preserves_confirmed_door_as_an_open_gap
    plan = request(3600, 42, 'dishwasher_policy' => 'omit')
    plan['room']['openings'] = [{ 'id'=>'D1', 'run_id'=>'A', 'kind'=>'door',
      'status'=>'user_confirmed', 'start_mm'=>1000, 'end_mm'=>1900,
      'sill_height_mm'=>0, 'head_height_mm'=>2100 }]
    recipe = Planner.generate(plan)
    gap = recipe['modules'].find { |entry| entry['front'] == 'open' && entry['level'] == 'base' }
    assert gap
    assert_equal 900.0, gap['width_mm']
    report = KitchenCrafter::LayoutValidator.validate(recipe)
    refute report['findings'].any? { |f| f['code'] == 'MODULE_INTERSECTS_OPENING' }
  end

  def widths(recipe)
    ids = recipe['runs'][0]['levels']['base']['module_ids_start_to_end']
    index = {}
    recipe['modules'].each { |m| index[m['id']] = m }
    ids.map { |id| index[id]['width_mm'] }
  end

  def kinds(recipe)
    ids = recipe['runs'][0]['levels']['base']['module_ids_start_to_end']
    index = {}
    recipe['modules'].each { |m| index[m['id']] = m }
    ids.map { |id| index[id]['kind'] }
  end

  def base_entries(recipe)
    ids = recipe['runs'][0]['levels']['base']['module_ids_start_to_end']
    index = {}
    recipe['modules'].each { |m| index[m['id']] = m }
    ids.map { |id| index[id] }
  end

  # The run ids are stored in geometric start-to-end order. For the terminal
  # rule, read a straight run from the exposed end toward the kitchen.
  def linear_exterior_to_interior(recipe)
    entries = base_entries(recipe)
    side = recipe['provenance']['layout_preferences']['fridge_side']
    side == 'left' ? entries : entries.reverse
  end

  def wall_entries(recipe)
    ids = recipe['runs'][0]['levels']['wall']['module_ids_start_to_end']
    index = {}
    recipe['modules'].each { |m| index[m['id']] = m }
    ids.map { |id| index[id] }
  end

  def assert_concealed_hood_over_cooking_center(recipe)
    index = {}
    recipe['modules'].each { |entry| index[entry['id']] = entry }
    cooking = recipe['modules'].select { |entry| entry['cooktop_model'].is_a?(Hash) }
    refute_empty cooking

    cooking.each do |base|
      run = recipe['runs'].detect { |entry| entry['id'] == base['run_id'] }
      refute_nil run, base['id']
      wall = (run['levels'] || {})['wall']
      refute_nil wall, "#{base['id']} has no wall band for its extractor"
      host = wall['module_ids_start_to_end'].map { |id| index[id] }.detect do |entry|
        entry['mirrors_base_module_id'] == base['id']
      end

      refute_nil host, "#{base['id']} has no aligned wall-cabinet host"
      assert_equal ['wall', 600.0, 'generic_hood_wall_low'],
                   [host['level'], Float(host['width_mm']), host.dig('hood_model', 'id')]
    end
  end

  # --- the output is a real v2 recipe --------------------------------------

  def test_the_planner_emits_a_recipe_that_satisfies_the_full_v2_contract
    # generate() runs its result through the stage 2 parser, so reaching these
    # assertions at all means every v2 invariant held.
    recipe = Planner.generate(request)

    assert_equal 'kcs.auto_layout_recipe', recipe['schema_id']
    assert_equal 2, recipe['recipe_version']
    assert_equal 'linear', recipe['display_label']
    assert_equal 1, recipe['runs'].length
    assert_empty recipe['joins']
  end

  def test_generated_recipe_retains_normalized_room_evidence
    request = P.normalize(
      'seed' => 42,
      'room' => {
        'boundary' => { 'kind' => 'rectangle', 'width_mm' => 4200 },
        'obstacles' => [{ 'id' => 'radiator', 'kind' => 'service_anchor' }],
        'traffic_routes' => [{ 'id' => 'entry', 'width_mm' => 900 }]
      },
      'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
                   'direction' => [1, 0], 'room_facing_normal' => [0, 1],
                   'room_facing_normal_status' => 'user_confirmed' }]
    )

    recipe = Planner.generate(request)
    assert_equal request['room']['boundary'], recipe['room_input']['boundary']
    assert_equal request['room']['obstacles'], recipe['room_input']['obstacles']
    assert_equal request['room']['traffic_routes'], recipe['room_input']['traffic_routes']
  end

  def test_modules_consume_the_run_exactly
    [2000, 2400, 3000, 3600, 4200, 5000].each do |length|
      recipe = Planner.generate(request(length))
      total = widths(recipe).inject(0.0) { |sum, w| sum + w }
      assert_in_delta length, total, 0.001, "run #{length} was not consumed exactly"
    end
  end

  def test_every_run_carries_a_fridge_and_a_sink
    recipe = Planner.generate(request)

    assert_equal 1, kinds(recipe).count { |k| k == 'refrigeration' }
    assert_equal 1, kinds(recipe).count { |k| k == 'sink' }
  end

  def test_main_fridge_choice_changes_the_planned_footprint
    single = Planner.generate(request(3600, 42,
                                      'fridge_model' => 'integrated_fridge_freezer_540'))
    double = Planner.generate(request(3600, 42,
                                      'fridge_model' => 'integrated_fridge_freezer_1200'))
    freestanding = Planner.generate(request(3600, 42,
                                             'fridge_model' => 'freestanding_fridge_836'))
    lg = Planner.generate(request(3600, 42,
                                  'fridge_model' => 'top_freezer_700'))

    single_fridges = single['modules'].select { |entry| entry['kind'] == 'refrigeration' }
    double_fridges = double['modules'].select { |entry| entry['kind'] == 'refrigeration' }
    freestanding_fridges = freestanding['modules'].select do |entry|
      entry['kind'] == 'refrigeration'
    end
    lg_fridges = lg['modules'].select { |entry| entry['kind'] == 'refrigeration' }

    assert_equal 1, single_fridges.length
    assert_equal ['fridge_freezer'], single_fridges.map { |entry| entry['front'] }
    assert_equal [600.0], single_fridges.map { |entry| entry['width_mm'] }

    assert_equal 2, double_fridges.length
    assert_equal [600.0, 600.0], double_fridges.map { |entry| entry['width_mm'] }
    assert_equal %w[fridge_freezer fridge_freezer],
                 double_fridges.map { |entry| entry['front'] }
    assert_equal %w[integrated_fridge_freezer_540 integrated_fridge_freezer_540],
                 double_fridges.map { |entry| entry['appliance_model']['id'] }
    assert_equal %w[left right], double_fridges.map { |entry| entry['hinge'] },
                 'the double integrated doors must hinge on the two outside edges'
    assert_equal double_fridges.map { |entry| entry['id'] },
                 double['work_centers']['refrigeration']['module_ids']
    assert_equal 'integrated_fridge_freezer_1200',
                 double['provenance']['layout_preferences']['fridge_model']

    assert_equal 1, freestanding_fridges.length
    assert_equal ['freestanding_fridge_836'],
                 freestanding_fridges.map { |entry| entry['front'] }
    assert_equal [936.0, 1780.0, 702.0],
                 %w[width_mm height_mm depth_mm].map { |key| freestanding_fridges.first[key] }
    assert_nil freestanding_fridges.first['appliance_model']

    assert_equal 1, lg_fridges.length
    assert_equal ['freestanding_fridge_top_freezer_700'],
                 lg_fridges.map { |entry| entry['front'] }
    assert_equal [800.0, 1845.0, 725.0],
                 %w[width_mm height_mm depth_mm].map { |key| lg_fridges.first[key] }
    assert_nil lg_fridges.first['appliance_model']
  end

  def test_fractional_residual_uses_an_exact_scribe_without_runaway_search
    slots = Planner.partition_slots(
      1809.5, Random.new(5), 'mirror_base_seams'
    )

    assert_in_delta 1809.5,
                    slots.inject(0.0) { |sum, entry| sum + Float(entry['width']) },
                    0.001
    assert slots.any? { |entry| entry['kind'] == 'filler' &&
      (Float(entry['width']) % 1.0).abs > 0.001 },
      'the exact fractional remainder should become a fractional scribe'
  end

  def test_unaligned_partition_is_rejected_before_recursive_enumeration
    assert_empty Planner.partition_options(11_999.5, Planner::CABINET_WIDTHS)
  end

  def test_double_integrated_hinges_follow_physical_order_on_both_fridge_sides
    %w[left right].each do |side|
      recipe = Planner.generate(
        request(3600, 42, 'fridge_side' => side,
                         'fridge_model' => 'integrated_fridge_freezer_1200')
      )
      fridges = base_entries(recipe).select { |entry| entry['kind'] == 'refrigeration' }

      assert_equal %w[left right], fridges.map { |entry| entry['hinge'] }, side
    end
  end

  def test_manual_reflow_reapplies_mirrored_hinges_to_a_double_integrated_fridge
    recipe = Planner.generate(
      request(3600, 42, 'fridge_model' => 'integrated_fridge_freezer_1200')
    )
    index = recipe['modules'].each_with_object({}) { |entry, memo| memo[entry['id']] = entry }
    run = recipe['runs'].first
    slots = run['levels']['base']['module_ids_start_to_end'].map do |id|
      entry = index[id]
      { 'id' => id, 'kind' => entry['kind'], 'width_mm' => entry['width_mm'],
        'front' => entry['front'], 'hinge' => 'right', 'drawers' => entry['drawers'],
        'shelves' => entry['shelves'] }
    end

    reflowed = Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => slots }])
    rebuilt = reflowed['runs'].first['levels']['base']['module_ids_start_to_end'].map do |id|
      reflowed['modules'].detect { |entry| entry['id'] == id }
    end
    fridges = rebuilt.select { |entry| entry['kind'] == 'refrigeration' }

    assert_equal %w[left right], fridges.map { |entry| entry['hinge'] }
  end

  def test_the_fridge_is_a_tall_module_that_reserves_the_wall_band
    recipe = Planner.generate(request)
    fridge = recipe['modules'].detect { |m| m['kind'] == 'refrigeration' }

    assert_equal 'tall', fridge['level']
    assert_equal %w[base wall], fridge['occupies_levels']
    assert_equal 'fridge_freezer', fridge['front']
    # request() supplies no build settings, so this is the SHIPPED default:
    # DEFAULT_DIMENSIONS['tall_height_mm']. It is pinned as a literal on purpose
    # — reading the constant back would assert nothing about what we ship.
    assert_equal 2280, fridge['height_mm']
  end

  def test_default_tall_policy_keeps_additional_tall_cabinets_off
    at_threshold = Planner.generate(
      P.normalize(
        'seed' => 1,
        'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3900,
                     'room_facing_normal_status' => 'user_confirmed' }]
      )
    )
    over_threshold = Planner.generate(
      P.normalize(
        'seed' => 1,
        'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3901,
                     'room_facing_normal_status' => 'user_confirmed' }]
      )
    )

    extra = lambda do |recipe|
      recipe['modules'].select do |entry|
        entry['level'] == 'tall' && entry['kind'] != 'refrigeration'
      end
    end

    assert_empty extra.call(at_threshold)
    assert_empty extra.call(over_threshold)
    assert_equal 'omit',
                 over_threshold['provenance']['layout_preferences']['tall_cabinet_policy']
  end

  def test_tall_policy_can_omit_or_force_the_additional_unit
    omitted = Planner.generate(
      request(5000, 1, 'tall_cabinet_policy' => 'omit')
    )
    forced = Planner.generate(
      request(3000, 1, 'tall_cabinet_policy' => 'include')
    )

    omitted_extra = omitted['modules'].select do |entry|
      entry['level'] == 'tall' && entry['kind'] != 'refrigeration'
    end
    forced_extra = forced['modules'].select do |entry|
      entry['level'] == 'tall' && entry['kind'] != 'refrigeration'
    end
    assert_empty omitted_extra
    assert_equal 1, forced_extra.length
    assert_equal 'include',
                 forced['provenance']['requested_layout_preferences']['tall_cabinet_policy']
  end

  def test_generated_tall_banks_keep_the_tall_unit_before_terminal_fillers
    %w[left right].each do |side|
      recipe = Planner.generate(
        request(3901, 11, 'fridge_side' => side,
                         'tall_cabinet_policy' => 'include')
      )
      terminal = linear_exterior_to_interior(recipe)
      tall_index = terminal.index do |entry|
        entry['level'] == 'tall' && entry['kind'] != 'refrigeration'
      end

      refute_nil tall_index, side
      assert_equal %w[refrigeration oven],
                   terminal[0..tall_index].map { |entry| entry['kind'] }, side
      assert_equal 'tall', terminal[tall_index]['level'], side
      filler_index = terminal.index { |entry| entry['kind'] == 'filler' }
      refute_nil filler_index, side
      assert_equal tall_index + 1, filler_index, side
    end
  end

  def test_generated_terminal_trim_is_inside_tall_banks_in_both_orientations
    index = { 'R' => { 'kind' => 'refrigeration' }, 'B' => { 'kind' => 'storage' } }
    %w[start end].each do |side|
      expected = side == 'start' ? %w[T F B] : %w[B F T]
      assert_equal expected, Planner.reorder_generated_terminal_sequence(
        ['B'], ['F'], ['T'], index, side, nil)
      real = side == 'start' ? %w[R B] : %w[B R]
      expected = side == 'start' ? %w[R T F B] : %w[B F T R]
      assert_equal expected, Planner.reorder_generated_terminal_sequence(
        real, ['F'], ['T'], index, side, side)
    end
    slots = [{ 'kind' => 'storage' }, { 'kind' => 'storage', 'level' => 'tall' },
             { 'kind' => 'filler' }]
    Planner.terminalize_linear_generated_fillers!(slots)
    assert_equal 'tall', slots.last['level']
    assert_equal 'filler', slots[-2]['kind']
  end

  def test_every_generated_600_mm_tall_uses_the_microwave_stack
    %w[regular oven oven_micro].each do |type|
      recipe = Planner.generate(
        request(3000, 1, 'tall_cabinet_policy' => 'include',
                         'tall_cabinet_type' => type)
      )
      tall = recipe['modules'].detect do |entry|
        entry['level'] == 'tall' && entry['kind'] == 'oven'
      end

      refute_nil tall, "#{type} should promote one 600 mm storage bay"
      assert_equal ['tall', 'oven_micro', 600.0, %w[base wall], 2, 0],
                   tall.values_at('level', 'front', 'width_mm',
                                  'occupies_levels', 'drawers', 'shelves')
      refute tall.key?('appliance_model')

      cooking_id = recipe['work_centers']['cooking']['module_id']
      cooking = recipe['modules'].detect { |entry| entry['id'] == cooking_id }
      assert_equal 'base', cooking['level']
      assert cooking['cooktop_model'].is_a?(Hash)
    end
  end

  def test_manual_reflow_preserves_a_tall_catalog_drop
    recipe = Planner.generate(request(3600))
    run = recipe['runs'].first
    index = recipe['modules'].each_with_object({}) { |entry, memo| memo[entry['id']] = entry }
    slots = run['levels']['base']['module_ids_start_to_end'].map do |id|
      entry = index[id]
      { 'id' => id, 'kind' => entry['kind'], 'level' => entry['level'],
        'width_mm' => entry['width_mm'], 'front' => entry['front'],
        'drawers' => entry['drawers'], 'shelves' => entry['shelves'] }
    end
    dropped = slots.find { |slot| slot['kind'] != 'refrigeration' }
    dropped['kind'] = 'storage'
    dropped['level'] = 'tall'
    dropped['front'] = 'door'
    dropped['drawers'] = 0
    dropped['shelves'] = 1

    out = Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => slots }])
    tall = out['modules'].detect { |entry| entry['id'] == dropped['id'] }

    assert_equal 'tall', tall['level']
    assert_equal %w[base wall], tall['occupies_levels']
    # Shipped DEFAULT_DIMENSIONS['tall_height_mm']; see the fridge test above.
    assert_equal 2280, tall['height_mm']
    assert_equal run['id'], tall['run_id']
  end

  def test_manual_reflow_repositions_newly_named_compact_modules_before_wall_planning
    recipe = Planner.generate(
      request(3000, 7, 'sink_gap' => 'one_cabinet',
                    'feng_shui' => true, 'oven_sink_gap' => 'one_cabinet')
    )
    run = recipe['runs'].first
    slots = base_entries(recipe).each_with_index.map do |entry, index|
      slot = entry.dup
      slot['id'] = "Manual#{index + 1}"
      slot
    end

    out = Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => slots }])
    base = base_entries(out)
    fridge = base.detect { |entry| entry['kind'] == 'refrigeration' }
    reservation = out['runs'][0]['levels']['wall']['reservations'].detect do |item|
      item['code'] == 'TALL_UNIT' && item['over_module_id'] == fridge['id']
    end

    refute_nil reservation
    assert_equal [0.0, 600.0], reservation['interval_mm']
    assert KitchenCrafter::LayoutValidator.validate(out)['valid']
  end

  def test_manual_reflow_preserves_the_fixed_freestanding_refrigerator
    recipe = Planner.generate(request(3600))
    run = recipe['runs'].first
    index = recipe['modules'].each_with_object({}) { |entry, memo| memo[entry['id']] = entry }
    slots = run['levels']['base']['module_ids_start_to_end'].map do |id|
      entry = index[id]
      { 'id' => id, 'kind' => entry['kind'], 'level' => entry['level'],
        'width_mm' => entry['width_mm'], 'height_mm' => entry['height_mm'],
        'depth_mm' => entry['depth_mm'], 'front' => entry['front'],
        'drawers' => entry['drawers'], 'shelves' => entry['shelves'] }
    end
    fridge = slots.detect { |slot| slot['kind'] == 'refrigeration' }
    neighbor = slots.detect do |slot|
      slot['id'] != fridge['id'] && slot['kind'] == 'storage' &&
        slot['width_mm'] > 336
    end
    fridge.merge!(
      # Simulate the faulty ingress: the product front arrived while the
      # replaced cabinet's storage/base metadata survived.
      'kind' => 'storage', 'level' => 'base', 'front' => 'freestanding_fridge_836',
      'width_mm' => 836, 'height_mm' => 1780, 'depth_mm' => 702,
      'drawers' => 0, 'shelves' => 0
    )
    fridge.delete('occupies_levels')
    neighbor['width_mm'] -= 336

    out = Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => slots }])
    rebuilt = out['modules'].detect { |entry| entry['id'] == fridge['id'] }

    assert_equal 'freestanding_fridge_836', rebuilt['front']
    assert_equal 'refrigeration', rebuilt['kind']
    assert_equal 'tall', rebuilt['level']
    assert_equal %w[base wall], rebuilt['occupies_levels']
    # 836 mm appliance + 2 x 50 mm ventilation gap = 936 mm planning width.
    assert_equal [936.0, 1780.0, 702.0],
                 %w[width_mm height_mm depth_mm].map { |key| rebuilt[key] }
    reservation = out['runs'][0]['levels']['wall']['reservations'].detect do |item|
      item['code'] == 'TALL_UNIT' && item['over_module_id'] == rebuilt['id']
    end
    refute_nil reservation
    out['runs'][0]['levels']['wall']['spans_mm'].each do |span|
      overlap = [span[1], reservation['interval_mm'][1]].min -
                [span[0], reservation['interval_mm'][0]].max
      assert_operator overlap, :<=, 0.001
    end
  end

  def test_manual_reflow_rejects_fractional_storage_counts
    recipe = Planner.generate(request(3000))
    run = recipe['runs'].first
    slots = base_entries(recipe).map(&:dup)
    storage = slots.detect { |slot| slot['kind'] == 'storage' }
    refute_nil storage, 'the generated run needs a storage slot for this boundary test'
    storage['front'] = 'drawers'
    storage['drawers'] = 1.5

    error = assert_raises(ArgumentError) do
      Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => slots }])
    end
    assert_match(/whole number/, error.message)
  end

  def test_manual_reflow_rejects_malformed_dimensions_instead_of_using_band_defaults
    recipe = Planner.generate(request(3000))
    run = recipe['runs'].first
    slots = base_entries(recipe).map(&:dup)
    storage = slots.detect { |slot| slot['kind'] == 'storage' }
    refute_nil storage, 'the generated run needs a storage slot for this boundary test'

    storage['height_mm'] = 'not-a-number'
    error = assert_raises(ArgumentError) do
      Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => slots }])
    end
    assert_match(/height_mm must be numeric/, error.message)

    storage['height_mm'] = Float::INFINITY
    error = assert_raises(ArgumentError) do
      Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => slots }])
    end
    assert_match(/height_mm must be finite/, error.message)

    storage['height_mm'] = 880
    storage['width_mm'] = Float::INFINITY
    error = assert_raises(ArgumentError) do
      Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => slots }])
    end
    assert_match(/needs a finite positive width/, error.message)
  end

  def test_manual_reflow_rejects_malformed_run_payloads
    recipe = Planner.generate(request(3000))
    run = recipe['runs'].first
    slots = base_entries(recipe).map(&:dup)

    error = assert_raises(ArgumentError) do
      Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => 'not-an-array' }])
    end
    assert_match(/must contain an array of modules/, error.message)

    error = assert_raises(ArgumentError) do
      Planner.reflow_manual(recipe, [{ 'modules' => slots }])
    end
    assert_match(/missing an id/, error.message)

    error = assert_raises(ArgumentError) do
      Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => [nil] }])
    end
    assert_match(/module 1 must be an object/, error.message)
  end

  def test_manual_reflow_keeps_an_under_counter_fridge_in_the_base_band
    recipe = Planner.generate(request(3600))
    run = recipe['runs'].first
    slots = base_entries(recipe).map(&:dup)
    # Preserve the storage cabinet between sink and cooking; use an exterior
    # storage slot for this unrelated appliance-round-trip test.
    slot = slots.reverse.detect { |entry| entry['kind'] == 'storage' }
    refute_nil slot, 'the generated run needs a storage slot for the bar-fridge test'
    slot.merge!('kind' => 'refrigeration', 'level' => 'base',
                'front' => 'under_counter_fridge', 'width_mm' => 600,
                'height_mm' => 820, 'depth_mm' => 599,
                'drawers' => 4, 'shelves' => 3)

    out = Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => slots }])
    rebuilt = out['modules'].detect { |entry| entry['id'] == slot['id'] }

    assert_equal ['under_counter_fridge', 'refrigeration', 'base'],
                 rebuilt.values_at('front', 'kind', 'level')
    reservations = out['runs'].first['levels']['wall']['reservations']
    refute reservations.any? { |item| item['over_module_id'] == rebuilt['id'] },
           'a base-mounted bar fridge must not reserve the wall band'
  end

  def test_the_sink_carries_a_registered_fixture_model
    recipe = Planner.generate(request)
    sink = recipe['modules'].detect { |m| m['kind'] == 'sink' }

    assert_equal 'apron_ceramic', sink['fixture_model']['id']
    refute_nil C.resolve_model(sink['fixture_model']['id'])
  end

  def test_the_selected_quartz_sink_reserves_its_800_mm_host
    recipe = Planner.generate(
      request(3000),
      'builder_options' => { 'sink_model' => 'quartz_double_760' }
    )
    sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }

    assert_equal 800.0, sink['width_mm']
    assert_equal 'quartz_double_760', sink['fixture_model']['id']
    assert_equal 3000.0,
                 base_entries(recipe).inject(0.0) { |sum, entry| sum + entry['width_mm'] }
  end

  def test_auto_sink_scales_up_and_records_one_adjacent_cleanup_package
    compact = Planner.generate(
      request(3000, 42, 'sink_selection' => 'auto')
    )
    large = Planner.generate(
      request(4200, 42, 'sink_selection' => 'auto')
    )

    compact_sink = compact['modules'].detect { |entry| entry['kind'] == 'sink' }
    large_base = base_entries(large)
    large_sink = large_base.detect { |entry| entry['kind'] == 'sink' }
    dishwasher = large_base.detect { |entry| entry['kind'] == 'dishwasher' }
    sink_index = large_base.index(large_sink)
    dishwasher_index = large_base.index(dishwasher)

    assert_equal ['apron_ceramic', 600.0],
                 [compact_sink['fixture_model']['id'], compact_sink['width_mm']]
    refute compact['modules'].any? { |entry| entry['kind'] == 'dishwasher' }
    assert_equal ['quartz_double_760', 800.0],
                 [large_sink['fixture_model']['id'], large_sink['width_mm']]
    assert_equal 0, large_sink['shelves'],
                 'the automatic recipe must match Builder\'s plumbing-clear sink interior'
    assert_equal 1, (sink_index - dishwasher_index).abs,
                 'the dishwasher must remain directly beside the sink'
    assert_equal large_sink['id'], large['work_centers']['cleanup']['module_id']
    assert_equal dishwasher['id'],
                 large['work_centers']['cleanup']['dishwasher_module_id']
    assert_equal 'quartz_double_760',
                 large['build_settings']['builder_options']['sink_model']
    assert_equal 'auto',
                 large['provenance']['requested_layout_preferences']['sink_selection']
    assert_equal true,
                 large['provenance']['layout_preferences']['dishwasher']
  end

  def test_auto_dishwasher_threshold_and_product_envelope_are_enforced
    below = Planner.generate(
      request(3599, 42, 'sink_selection' => 'auto')
    )
    at_threshold = Planner.generate(
      request(3600, 42, 'sink_selection' => 'auto')
    )
    refute below['modules'].any? { |entry| entry['kind'] == 'dishwasher' }
    assert at_threshold['modules'].any? { |entry| entry['kind'] == 'dishwasher' }
    assert Planner.automatic_dishwasher_dimensions_fit?(
      'resolved_dimensions' => { 'base_height_mm' => 880,
                                 'cabinet_depth_mm' => 619 }
    )
    refute Planner.automatic_dishwasher_dimensions_fit?(
      'resolved_dimensions' => { 'base_height_mm' => 880,
                                 'cabinet_depth_mm' => 598 }
    ), 'an automatic appliance cannot be offered below its product envelope'
  end

  def test_auto_dishwasher_fit_includes_the_configured_front_clearance
    dimensions = Planner::DEFAULT_DIMENSIONS.merge(
      'front_thickness_mm' => 40
    )
    settings = { 'resolved_dimensions' => dimensions }

    refute Planner.automatic_dishwasher_dimensions_fit?(settings),
           'a thick front can consume the dishwasher opening clearance'

    error = assert_raises(ArgumentError) do
      Planner.generate(
        request(3000, 42,
                'sink_selection' => 'auto', 'dishwasher_policy' => 'include'),
        settings
      )
    end
    assert_match(/too shallow or too low/, error.message)

  end

  def test_dishwasher_policy_can_force_or_omit_the_cleanup_appliance
    forced = Planner.generate(
      request(3000, 42,
              'sink_selection' => 'auto', 'dishwasher_policy' => 'include')
    )
    omitted = Planner.generate(
      request(4200, 42,
              'sink_selection' => 'auto', 'dishwasher_policy' => 'omit')
    )

    assert forced['modules'].any? { |entry| entry['kind'] == 'dishwasher' }
    refute omitted['modules'].any? { |entry| entry['kind'] == 'dishwasher' }
    assert_equal 'include',
                 forced['provenance']['layout_preferences']['dishwasher_policy']
    assert_equal 'omit',
                 omitted['provenance']['layout_preferences']['dishwasher_policy']
  end

  def test_exterior_hood_setting_replaces_only_the_aligned_cooking_upper
    recipe = Planner.generate(
      request(3600, 42,
              'sink_selection' => 'auto', 'hood_type' => 'exterior')
    )
    exterior = recipe['modules'].select do |entry|
      entry['front'] == 'wall_mounted_hood_598'
    end

    assert_equal 1, exterior.length
    hood = exterior.first
    assert_equal ['hood', 'wall', 600.0, 630.0, 471.0],
                 [hood['kind'], hood['level'], hood['width_mm'],
                  hood['height_mm'], hood['depth_mm']]
    refute hood.key?('hood_model')
    assert KitchenCrafter::LayoutValidator.validate(recipe)['valid']
  end

  def test_a_fixed_sink_choice_changes_only_the_bowl_not_large_kitchen_cleanup
    single = Planner.generate(
      request(4200, 42, 'sink_selection' => 'apron_ceramic')
    )
    sink = single['modules'].detect { |entry| entry['kind'] == 'sink' }

    assert_equal ['apron_ceramic', 600.0],
                 [sink['fixture_model']['id'], sink['width_mm']]
    assert single['modules'].any? { |entry| entry['kind'] == 'dishwasher' },
           'choosing the bowl must not silently remove the recommended dishwasher'
  end

  # --- work-center preferences ---------------------------------------------

  def test_the_recommendation_defaults_the_fridge_to_the_right_hand_end
    raw = P.normalize(
      'seed' => 42,
      'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
                   'room_facing_normal_status' => 'user_confirmed' }]
    )
    recipe = Planner.generate(raw)

    assert_equal 'right', recipe['provenance']['layout_preferences']['fridge_side']
    assert_equal 'refrigeration', kinds(recipe).last
  end

  def test_fridge_side_left_puts_the_fridge_first
    recipe = Planner.generate(request(3000, 42, 'fridge_side' => 'left'))
    assert_equal 'refrigeration', kinds(recipe).first
  end

  def test_generated_oven_host_carries_the_default_cooktop
    recipe = Planner.generate(request(3000, 42))
    oven = base_entries(recipe).detect { |entry| entry['kind'] == 'oven' }

    refute_nil oven
    assert_equal 'generic_hob_600', oven['cooktop_model']['id']
    assert_concealed_hood_over_cooking_center(recipe)
  end

  def test_fridge_side_right_puts_the_fridge_last
    recipe = Planner.generate(request(3000, 42, 'fridge_side' => 'right'))
    assert_equal 'refrigeration', kinds(recipe).last
    assert_equal 'sink', kinds(recipe)[-2]
  end

  def test_adjacent_gap_puts_the_sink_next_to_the_fridge
    recipe = Planner.generate(request(3000, 42, 'sink_gap' => 'adjacent'))
    assert_equal %w[refrigeration sink], kinds(recipe)[0, 2]
  end

  def test_one_cabinet_gap_puts_storage_between_them
    recipe = Planner.generate(request(3000, 3, 'sink_gap' => 'one_cabinet'))
    list = kinds(recipe)

    assert_equal 'refrigeration', list[0]
    assert_equal 'storage', list[1]
    assert_equal 'sink', list[2]
    assert_equal 600.0, widths(recipe)[1]
  end

  def test_linear_wet_hot_separator_uses_normal_then_compact_cabinets
    expected = { 2400 => 600, 2399 => 500, 2199 => 300, 2099 => 200 }

    expected.each do |length, width|
      (0..5).each do |seed|
        recipe = Planner.generate(
          request(length, seed, 'sink_gap' => 'adjacent',
                                'oven_sink_gap' => 'adjacent')
        )
        base = base_entries(recipe)
        sink_index = base.index { |entry| entry['kind'] == 'sink' }
        oven_index = base.index { |entry| entry['kind'] == 'oven' }
        left, right = [sink_index, oven_index].sort
        between = base[(left + 1)...right]
                 .reject { |entry| entry['kind'] == 'filler' }

        assert_equal ['storage'], between.map { |entry| entry['kind'] }
        assert_equal width.to_f, between.first['width_mm'],
                     "#{length} mm straight run, seed #{seed}"
      end
    end
  end

  def test_linear_run_is_refused_below_the_200_wet_hot_cabinet
    error = assert_raises(ArgumentError) do
      Planner.generate(
        request(1999, 3, 'sink_gap' => 'one_cabinet',
                         'oven_sink_gap' => 'adjacent')
      )
    end

    assert_match(/SINK_COOKING_SEPARATOR_REQUIRED/, error.message)
  end

  def test_linear_gap_keeps_wet_hot_and_compacts_cold_wet_first
    recipe = Planner.generate(
      request(2050, 7, 'sink_gap' => 'one_cabinet',
                       'feng_shui' => true, 'oven_sink_gap' => 'one_cabinet')
    )
    effective = recipe['provenance']['layout_preferences']
    requested = recipe['provenance']['requested_layout_preferences']
    codes = recipe['assumptions'].map { |entry| entry['code'] }

    assert_equal 'adjacent', effective['sink_gap']
    assert_equal 'one_cabinet', effective['oven_sink_gap']
    assert_equal 'one_cabinet', requested['sink_gap']
    assert_equal 'one_cabinet', requested['oven_sink_gap']
    refute_includes codes, 'LINEAR_OVEN_SPACING_COMPACT_FALLBACK'
    assert_includes codes, 'LINEAR_SINK_SPACING_COMPACT_FALLBACK'
    assert_equal %w[refrigeration filler sink storage oven], kinds(recipe)
    assert_equal 200.0,
                 base_entries(recipe).detect { |entry| entry['kind'] == 'storage' }['width_mm']
  end

  def test_linear_residual_filler_follows_the_refrigerator_at_the_exposed_end
    %w[left right].each do |side|
      recipe = Planner.generate(
        request(2050, 7, 'fridge_side' => side, 'sink_gap' => 'adjacent',
                       'feng_shui' => false, 'oven_sink_gap' => 'adjacent')
      )
      terminal = linear_exterior_to_interior(recipe)

      assert_equal %w[refrigeration filler],
                   terminal.first(2).map { |entry| entry['kind'] }, side
      assert_equal 50.0, terminal[1]['width_mm'], side
    end
  end

  def test_linear_run_uses_two_real_compact_separators_before_fallback
    recipe = Planner.generate(
      request(2400, 7, 'sink_gap' => 'one_cabinet',
                       'feng_shui' => true, 'oven_sink_gap' => 'one_cabinet')
    )
    effective = recipe['provenance']['layout_preferences']
    codes = recipe['assumptions'].map { |entry| entry['code'] }

    assert_equal 'one_cabinet', effective['sink_gap']
    assert_equal 'one_cabinet', effective['oven_sink_gap']
    refute_includes codes, 'LINEAR_SINK_SPACING_COMPACT_FALLBACK'
    refute_includes codes, 'LINEAR_OVEN_SPACING_COMPACT_FALLBACK'
    assert_equal [600.0, 200.0, 600.0, 400.0, 600.0], widths(recipe)
  end

  def test_three_meter_default_keeps_both_preferred_separators
    recipe = Planner.generate(
      request(3000, 7, 'sink_gap' => 'one_cabinet',
                    'feng_shui' => true, 'oven_sink_gap' => 'one_cabinet')
    )
    base = base_entries(recipe)

    assert_equal 3000.0, base.inject(0.0) { |sum, entry| sum + entry['width_mm'] }
    assert_equal %w[refrigeration storage sink storage oven],
                 base.reject { |entry| entry['kind'] == 'filler' }
                   .map { |entry| entry['kind'] }[0, 5]
    fridge_index = base.index { |entry| entry['kind'] == 'refrigeration' }
    sink_index = base.index { |entry| entry['kind'] == 'sink' }
    oven_index = base.index { |entry| entry['kind'] == 'oven' }
    assert_equal 1, sink_index - fridge_index - 1
    assert_equal 1, oven_index - sink_index - 1
    assert_equal 600.0, base[fridge_index + 1]['width_mm']
    assert_equal 600.0, base[sink_index + 1]['width_mm']
    filler_indexes = base.each_index.select { |index| base[index]['kind'] == 'filler' }
    assert filler_indexes.all? { |index| index >= base.length - filler_indexes.length },
           'variant fillers must remain at the exterior terminal'
  end

  def test_compact_three_meter_default_mirrors_with_fridge_on_the_right
    recipe = Planner.generate(
      request(3000, 7, 'fridge_side' => 'right',
                    'sink_gap' => 'one_cabinet', 'feng_shui' => true,
                    'oven_sink_gap' => 'one_cabinet')
    )
    base = base_entries(recipe)

    assert_equal 3000.0, base.inject(0.0) { |sum, entry| sum + entry['width_mm'] }
    assert_equal 'refrigeration', base.last['kind']
    sink_index = base.index { |entry| entry['kind'] == 'sink' }
    oven_index = base.index { |entry| entry['kind'] == 'oven' }
    assert_equal 1, sink_index - oven_index - 1
    assert_equal 3000, base.inject(0) { |sum, entry| sum + entry['width_mm'] }
  end

  def test_compact_boundaries_keep_refrigerators_before_fillers_at_the_exterior
    expected = [2800, 2900, 3000, 3025, 3200]

    expected.each do |length|
      recipe = Planner.generate(
        request(length, 7, 'sink_gap' => 'one_cabinet',
                         'feng_shui' => true, 'oven_sink_gap' => 'one_cabinet')
      )
      terminal = linear_exterior_to_interior(recipe)
      assert_equal length, terminal.inject(0.0) { |sum, entry| sum + entry['width_mm'] }, "#{length} mm"
      filler_indexes = terminal.each_index.select { |index| terminal[index]['kind'] == 'filler' }
      next if filler_indexes.empty?

      fridge_count = terminal.take_while { |entry| entry['kind'] == 'refrigeration' }.length
      expected = (fridge_count...(fridge_count + filler_indexes.length)).to_a
      assert_equal expected, filler_indexes, "#{length} mm"
    end
  end

  def test_three_meter_strict_separator_priority_is_seed_stable
    signatures = (1..20).map do |seed|
      Planner.plan_lineup(
        3000, seed,
        { 'fridge_side' => 'left', 'sink_gap' => 'one_cabinet',
          'feng_shui' => true, 'oven_sink_gap' => 'one_cabinet' },
        'mirror_base_seams'
      ).map { |entry| [entry['kind'], entry['width']] }
    end

    assert_equal 1, signatures.uniq.length,
                 'a seed must not demote either requested separator'
    assert_equal [
      ['refrigeration', 600], ['storage', 600], ['sink', 600],
      ['storage', 600], ['oven', 600]
    ], signatures.first

    offsets = (1..20).map do |seed|
      entries = base_entries(Planner.generate(
        request(3000, seed, 'sink_gap' => 'one_cabinet',
                          'feng_shui' => true, 'oven_sink_gap' => 'one_cabinet')
      ))
      cursor = 0.0
      entries.each_with_object({}) do |entry, result|
        result[entry['kind']] = cursor if %w[sink oven].include?(entry['kind'])
        cursor += entry['width_mm']
      end
    end
    assert_equal 1, offsets.uniq.length,
                 'strict separator widths keep the work-centre offsets fixed'
  end

  def test_compact_mirror_seed_never_prefers_an_unmirrorable_gap
    slots = Planner.plan_lineup(
      3000, 1,
      { 'fridge_side' => 'left', 'sink_gap' => 'one_cabinet',
        'feng_shui' => true, 'oven_sink_gap' => 'one_cabinet' },
      'mirror_base_seams'
    )
    fridge_index = slots.index { |entry| entry['kind'] == 'refrigeration' }
    sink_index = slots.index { |entry| entry['kind'] == 'sink' }
    oven_index = slots.index { |entry| entry['kind'] == 'oven' }
    intentional_gaps = slots[(fridge_index + 1)...sink_index] +
                       slots[(sink_index + 1)...oven_index]

    assert_equal 2, intentional_gaps.length
    intentional_gaps.each do |entry|
      assert_equal 'storage', entry['kind']
      assert C.mirrorable_width?(entry['width']),
             "seed 1 selected unmirrorable #{entry['width']} mm gap"
    end
  end

  def test_low_level_lineup_accepts_legacy_boolean_preferences
    planner = KitchenCrafter::LayoutPlanner
    options = {
      'fridge_side' => 'left', 'sink_gap' => 'adjacent',
      'feng_shui' => 'true', 'dishwasher' => 'yes'
    }

    assert planner.dishwasher_selected?(options)
    assert_operator planner.cleanup_width(options), :>, planner.sink_width(options)
    slots = planner.plan_lineup(4200, 2, options, 'mirror_base_seams')
    sink_index = slots.index { |entry| entry['kind'] == 'sink' }
    oven_index = slots.index { |entry| entry['kind'] == 'oven' }
    assert_equal 1, oven_index - sink_index - 1,
                 'string feng_shui=true must retain the one-cabinet oven gap'
  end

  def test_an_unknown_preference_is_refused_at_the_request_boundary
    assert_raises(ArgumentError) do
      P.normalize('runs' => [{ 'id' => 'A', 'clear_length_mm' => 3000 }],
                  'layout_preferences' => { 'fridge_side' => 'ceiling' })
    end
  end

  def test_low_level_model_specs_do_not_treat_false_as_missing
    error = assert_raises(ArgumentError) { Planner.fridge_spec('fridge_model' => false) }
    assert_match(/Unknown fridge_model false/, error.message)

    error = assert_raises(ArgumentError) { Planner.sink_spec('sink_model' => false) }
    assert_match(/Unknown sink_model false/, error.message)
  end

  def test_low_level_lineup_does_not_replace_an_invalid_oven_gap
    error = assert_raises(ArgumentError) do
      Planner.plan_lineup(3000, 1, { 'oven_sink_gap' => false }, 'mirror_base_seams')
    end
    assert_match(/Unknown oven_sink_gap "false"/, error.message)
  end

  def test_low_level_lineup_does_not_replace_invalid_side_or_sink_gap
    error = assert_raises(ArgumentError) do
      Planner.plan_lineup(3000, 1, { 'fridge_side' => false }, 'mirror_base_seams')
    end
    assert_match(/Unknown fridge_side "false"/, error.message)

    error = assert_raises(ArgumentError) do
      Planner.plan_lineup(3000, 1, { 'sink_gap' => false }, 'mirror_base_seams')
    end
    assert_match(/Unknown sink_gap "false"/, error.message)
  end

  def test_low_level_lineup_reports_fixed_work_center_overflow
    error = assert_raises(ArgumentError) do
      Planner.plan_lineup(
        1800, 1,
        { 'fridge_model' => 'top_freezer_700', 'dishwasher' => true },
        'mirror_base_seams'
      )
    end

    assert_match(/cannot hold a 800 mm refrigerator/, error.message)
    refute_match(/available around the work centres/, error.message)
  end

  def test_direct_generate_rejects_malformed_seed_and_alignment_policy
    error = assert_raises(ArgumentError) do
      Planner.generate(
        'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000 }],
        'seed' => false
      )
    end
    assert_match(/seed must be numeric/, error.message)

    error = assert_raises(ArgumentError) do
      Planner.generate(
        'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000 }],
        'alignment_policy' => false
      )
    end
    assert_match(/Unknown alignment_policy "false"/, error.message)

    error = assert_raises(ArgumentError) do
      Planner.plan_lineup(3000, 1, {}, false)
    end
    assert_match(/Unknown alignment_policy "false"/, error.message)

    error = assert_raises(ArgumentError) do
      Planner.plan_lineup('3000mm', 1, {}, 'mirror_base_seams')
    end
    assert_match(/run length must be numeric/, error.message)

    error = assert_raises(ArgumentError) do
      Planner.generate(
        'runs' => [nil], 'seed' => 1
      )
    end
    assert_match(/run 1 must be an object/, error.message)
  end

  def test_low_level_lineup_rejects_malformed_feng_shui_values
    error = assert_raises(ArgumentError) do
      Planner.plan_lineup(
        3000, 1, { 'feng_shui' => 'tru' }, 'mirror_base_seams'
      )
    end
    assert_match(/feng_shui must be true or false/, error.message)
  end

  def test_low_level_lineup_rejects_malformed_dishwasher_values
    error = assert_raises(ArgumentError) do
      Planner.plan_lineup(
        3000, 1, { 'dishwasher' => 'tru' }, 'mirror_base_seams'
      )
    end
    assert_match(/dishwasher must be true or false/, error.message)
  end

  def test_planning_preferences_does_not_treat_invalid_dishwasher_policy_as_auto
    settings = {
      'resolved_dimensions' => Planner::DEFAULT_DIMENSIONS.dup,
      'builder_options' => {}
    }
    request = P.normalize(
      'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
                   'room_facing_normal_status' => 'user_confirmed' }],
      'layout_preferences' => { 'sink_selection' => 'auto' }
    )
    request['layout_preferences']['dishwasher_policy'] = false

    error = assert_raises(ArgumentError) do
      Planner.send(:planning_preferences, request, settings)
    end
    assert_match(/Unknown dishwasher_policy "false"/, error.message)
  end

  # --- determinism (map 10.2, scenario 31) ---------------------------------

  def test_the_same_seed_reproduces_the_same_recipe
    first = Planner.generate(request(3000, 99))
    again = Planner.generate(request(3000, 99))

    assert_equal JSON.generate(first), JSON.generate(again)
  end

  def test_a_different_seed_can_produce_a_different_candidate
    seeds = (1..40).map { |seed| widths(Planner.generate(request(5000, seed))) }
    assert_operator seeds.uniq.length, :>, 1,
                    'the seed must diversify candidates'
  end

  def test_the_seed_is_recorded_as_provenance
    recipe = Planner.generate(request(3000, 7))
    assert_equal 7, recipe['provenance']['request_seed']
    assert_equal 1, recipe['provenance']['planner_version']
  end

  # --- the mirroring feedback into phase 4 (map 10.6.4) --------------------

  def test_mirror_policy_biases_base_widths_toward_mirrorable_ones
    20.times do |seed|
      recipe = Planner.generate(request(3600, seed + 1, {}, 'mirror_base_seams'))
      storage = widths(recipe).drop(2) # after fridge and sink
      storage.each do |width|
        assert C.mirrorable_width?(width),
               "width #{width} has no wall counterpart under mirror_base_seams"
      end
    end
  end

  def test_mirror_policy_records_the_bias_as_an_assumption
    recipe = Planner.generate(request(3000, 1, {}, 'mirror_base_seams'))
    codes = recipe['assumptions'].map { |a| a['code'] }
    assert_includes codes, 'BASE_WIDTHS_BIASED_FOR_MIRRORING'
  end

  def test_independent_policy_does_not_record_the_bias
    recipe = Planner.generate(request(3000, 1, {}, 'independent'))
    codes = recipe['assumptions'].map { |a| a['code'] }
    refute_includes codes, 'BASE_WIDTHS_BIASED_FOR_MIRRORING'
  end

  # A run only fillable with a non-mirrorable width must still build.
  def test_mirroring_falls_back_rather_than_refusing_a_buildable_run
    # 2000 = 600 fridge + 600 sink + 200 separator + 600 oven.
    assert Planner.generate(request(2000, 1))
    # 2150 leaves 950, which needs a 450 or 500: not mirrorable, still valid.
    recipe = Planner.generate(request(2150, 1))
    assert_in_delta 2150, widths(recipe).inject(0.0) { |s, w| s + w }, 0.001
  end

  # --- guardrails -----------------------------------------------------------

  def test_a_run_too_short_for_a_fridge_and_sink_is_refused
    error = assert_raises(ArgumentError) { Planner.generate(request(1700)) }
    assert_match(/between 1800 and 12000 mm/, error.message)
  end

  def test_a_two_run_request_plans_an_l
    multi = P.normalize(
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    )
    recipe = Planner.generate(multi)

    assert_equal 'l', recipe['display_label']
    assert_equal 2, recipe['runs'].length
    assert_equal 1, recipe['joins'].length
  end

  def test_l_planning_keeps_the_configurator_source_run_identity_when_legs_are_sorted
    multi = P.normalize(
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 2400,
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 3600,
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    )
    recipe = Planner.generate(multi)

    assert_equal({ 'A' => 'B', 'B' => 'A' },
                 recipe['runs'].each_with_object({}) { |run, result| result[run['id']] = run['source_run_id'] })
  end

  def test_non_square_picked_corner_is_refused_before_square_l_geometry_is_built
    angle = 100.0 * Math::PI / 180.0
    request = P.normalize(
      'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => C.default_pick_tolerances,
      'topology' => { 'corners' => [{ 'strategy' => 'scribe', 'angle_deg' => 80.0 }] },
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
          'origin_mm' => [0, 0], 'direction' => [1, 0], 'room_facing_normal' => [0, 1],
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
          'origin_mm' => [3600, 0], 'direction' => [Math.cos(angle), Math.sin(angle)],
          'room_facing_normal' => [Math.sin(angle), -Math.cos(angle)],
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    )

    error = assert_raises(ArgumentError) { Planner.generate(request) }
    assert_match(/NON_SQUARE_CORNER_UNSUPPORTED/, error.message)
  end

  def test_an_island_request_is_refused_in_milestone_1
    islands = P.normalize(
      'runs' => [{ 'id' => 'I1', 'kind' => 'island', 'clear_length_mm' => 2400 }]
    )
    error = assert_raises(ArgumentError) { Planner.generate(islands) }
    assert_match(/wall run/, error.message)
  end

  # --- build settings travel with the recipe (map 10.2) --------------------

  def test_resolved_dimensions_are_carried_in_the_recipe
    recipe = Planner.generate(request)
    dims = recipe['build_settings']['resolved_dimensions']

    %w[base_height_mm tall_height_mm cabinet_depth_mm plinth_height_mm
       carcass_thickness_mm front_thickness_mm worktop_thickness_mm].each do |key|
      refute_nil dims[key], "#{key} missing from the recipe"
    end
  end

  def test_supplied_build_settings_override_the_defaults
    recipe = Planner.generate(
      request,
      'style_id' => 'smooth',
      'resolved_dimensions' => { 'carcass_thickness_mm' => 16 }
    )

    assert_equal 'smooth', recipe['build_settings']['style_id']
    assert_equal 16, recipe['build_settings']['resolved_dimensions']['carcass_thickness_mm']
    assert_equal 880, recipe['build_settings']['resolved_dimensions']['base_height_mm']
  end

  def test_manual_construction_reflow_keeps_surface_and_worktop_thickness_in_sync
    recipe, manual = reflow_request('open')
    live = {
      'style_id' => 'smooth',
      'builder_options' => {
        'panel_thickness' => 21, 'front_thickness' => 22,
        'countertop_thickness' => 38
      },
      'resolved_dimensions' => {
        'carcass_thickness_mm' => 21,
        'front_thickness_mm' => 22,
        'worktop_thickness_mm' => 38,
        # Keep the integrated refrigerator's real 600 mm frame behind the
        # thicker front while this test exercises construction-state reflow.
        'cabinet_depth_mm' => 622
      }
    }

    out = Planner.reflow_manual(recipe, manual, live)

    assert_equal 38, out['build_settings']['resolved_dimensions']['worktop_thickness_mm']
    assert_equal 38, out['surfaces']['worktop']['thickness_mm']
    assert_equal 21, out['build_settings']['resolved_dimensions']['carcass_thickness_mm']
    assert_equal 22, out['build_settings']['resolved_dimensions']['front_thickness_mm']
    assert_equal 622, out['build_settings']['resolved_dimensions']['cabinet_depth_mm']
    assert_equal 'smooth', out['build_settings']['style_id']
  end

  def test_milestone_2_plans_both_bands
    recipe = Planner.generate(request)
    codes = recipe['assumptions'].map { |a| a['code'] }

    assert recipe['runs'][0]['levels'].key?('wall'),
           'milestone 2 plans a wall band'
    assert_includes codes, 'OVEN_BASE_INCLUDED'
    assert_includes codes, 'OPENINGS_NOT_CHECKED'
  end

  # --- the SHIPPED defaults, not a fixture ---------------------------------
  #
  # Almost every other dimension test hands the planner its own DIMS literal,
  # which is right for testing that the planner honours what it is given — and
  # is exactly why a bad DEFAULT_DIMENSIONS can ship untested. These tests take
  # no build settings at all, so they fail if and only if the constant we
  # actually ship stops producing a buildable kitchen.

  def test_the_shipped_default_dimensions_produce_a_recipe_that_parses
    # generate() already runs its output through LayoutRecipe.parse, so a set of
    # defaults that violates any v2 invariant raises here rather than reaching a
    # person's model. Re-parsing makes that dependency explicit.
    recipe = Planner.generate(request(3600))
    assert_equal recipe['modules'].length,
                 KitchenCrafter::LayoutRecipe.parse(recipe)['modules'].length

    report = KitchenCrafter::LayoutValidator.validate(recipe)
    assert report['valid'], "shipped defaults must validate: #{report['findings'].inspect}"
  end

  def test_the_shipped_default_wall_band_clears_the_worktop
    # `tall_height_mm` and `wall_cabinet_height_mm` are one coupled quantity
    # under the shipped `tall_unit_top` alignment: their DIFFERENCE is where the
    # band's underside lands. Moving one alone drops the clearance below the
    # minimum, and the only symptom is an opaque mount-height refusal. Pin all
    # four numbers together so the pair can only be moved deliberately.
    dims = Planner.generate(request)['build_settings']['resolved_dimensions']

    assert_equal 2280, dims['tall_height_mm']
    assert_equal 800, dims['wall_cabinet_height_mm']
    assert_equal 'tall_unit_top', dims['wall_top_alignment']

    mount = C.resolve_wall_mount_height(dims['wall_top_alignment'], dims)
    assert_in_delta 1480.0, mount, 0.001
    assert_in_delta 900.0, C.worktop_top(dims), 0.001
    assert_in_delta 580.0, C.wall_mount_clearance(dims, mount), 0.001
    assert_operator C.wall_mount_clearance(dims, mount), :>=,
                    dims['min_wall_mount_clearance_above_worktop_mm']
  end

  def test_the_shipped_defaults_hang_the_wall_band_at_the_taller_height
    recipe = Planner.generate(request(3600))
    run = recipe['runs'][0]
    wall = run['levels']['wall']['module_ids_start_to_end'].map do |id|
      recipe['modules'].detect { |entry| entry['id'] == id }
    end

    refute_empty wall
    assert_in_delta 1480.0, run['levels']['wall']['mount_height_mm'], 0.001
    assert_equal [800.0], wall.map { |entry| entry['height_mm'] }.uniq
    # The band's top and the tall units' tops are the same line; that is the
    # whole point of `tall_unit_top`, and it is what the +200 mm move preserved.
    assert_in_delta 2280.0, run['levels']['wall']['mount_height_mm'] + 800.0, 0.001
  end

  # --- a demoted wall module is repaired, not refused -----------------------
  #
  # Removing a wall cabinet used to convert it to a base-level filler while
  # leaving it listed in the wall band. LayoutRecipe refuses that twice over —
  # once for the mirror pointer it still carried ("is not a wall module and
  # cannot mirror a base module"), once for the band it no longer belongs to —
  # and the broken recipe is saved in the model, so the refusal is sticky: every
  # later replan re-sends the same module. The gate stays strict; the input is
  # repaired before it.

  def demoted_wall_recipe(length = 3000)
    recipe = Planner.generate(request(length))
    run = recipe['runs'][0]
    wall_id = run['levels']['wall']['module_ids_start_to_end'][0]
    victim = recipe['modules'].detect { |entry| entry['id'] == wall_id }
    victim['level'] = 'base'
    victim['kind'] = 'filler'
    victim['front'] = 'open'
    victim['drawers'] = 0
    victim['shelves'] = 0
    [recipe, run, wall_id]
  end

  def test_the_strict_parser_still_refuses_a_demoted_wall_module
    recipe, = demoted_wall_recipe
    error = assert_raises(ArgumentError) { KitchenCrafter::LayoutRecipe.parse(recipe) }
    assert_match(/wall band|wall module/, error.message)
  end

  def test_a_manual_reflow_repairs_a_demoted_wall_module_instead_of_raising
    recipe, run, = demoted_wall_recipe
    index = recipe['modules'].each_with_object({}) { |entry, memo| memo[entry['id']] = entry }
    slots = run['levels']['base']['module_ids_start_to_end'].map do |id|
      entry = index[id]
      { 'id' => id, 'kind' => entry['kind'], 'level' => entry['level'],
        'width_mm' => entry['width_mm'], 'front' => entry['front'],
        'drawers' => entry['drawers'], 'shelves' => entry['shelves'] }
    end

    out = Planner.reflow_manual(recipe, [{ 'id' => run['id'], 'modules' => slots }])
    wall_ids = out['runs'][0]['levels']['wall']['module_ids_start_to_end']
    band = out['modules'].select { |entry| wall_ids.include?(entry['id']) }

    refute_empty band
    assert_equal ['wall'], band.map { |entry| entry['level'] }.uniq,
                 'nothing listed in the wall band may carry a base level'
    assert KitchenCrafter::LayoutValidator.validate(out)['valid']
    # This run's band is not user-owned, so the repair only had to get the
    # recipe past the gate; the band itself is then planned again as usual.
    assert_includes out['assumptions'], 'Run A wall band reflowed from the new base seams.'
  end

  def test_the_repair_is_available_on_its_own_for_a_saved_broken_recipe
    recipe, _run, wall_id = demoted_wall_recipe
    repaired = KitchenCrafter::LayoutRecipe.parse(
      Planner.repair_wall_band_levels!(recipe)
    )
    victim = repaired['modules'].detect { |entry| entry['id'] == wall_id }

    assert_equal 'wall', victim['level']
    assert_nil victim['mirrors_base_module_id'],
               'the pointer described the module\'s previous life and would dangle'
    # A removal is still a removal: the repair restores the level, it does not
    # put the cabinet the person deleted back.
    assert_equal 'filler', victim['kind']
    assert_equal 'open', victim['front']
  end
end

# Milestones 8 and 9, appended: candidates and the multi-run topologies.
class LayoutPlannerMilestone89Test < Minitest::Test
  P = KitchenCrafter::PlanningRequest
  Planner = KitchenCrafter::LayoutPlanner

  def picked_run(id, origin, direction, length)
    { 'id' => id, 'kind' => 'wall', 'clear_length_mm' => length,
      'origin_mm' => origin, 'direction' => direction,
      'room_facing_normal' => [direction[1], -direction[0]],
      'room_facing_normal_status' => 'user_confirmed', 'source' => 'picked_edge' }
  end

  def tolerances
    KitchenCrafter::LayoutContract.default_pick_tolerances
  end

  def galley_request(length_a, length_b, seed, preferences)
    P.normalize(
      'seed' => seed, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'topology' => { 'label' => 'galley', 'line_reference' => 'wall_boundary' },
      'layout_preferences' => preferences,
      'runs' => [picked_run('A', [0, 0], [1, 0], length_a),
                 picked_run('B', [length_b, -2200], [-1, 0], length_b)]
    )
  end

  def base_modules_on_run(recipe, run_id)
    index = recipe['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end
    run = recipe['runs'].detect { |entry| entry['id'] == run_id }
    run['levels']['base']['module_ids_start_to_end'].map { |id| index[id] }
  end

  def test_confirmed_doorway_survives_generation_and_blocks_overlapping_modules
    request = galley_request(3600, 3600, 2, {})
    request['room']['openings'] = [{ 'id' => 'Door1', 'run_id' => 'A', 'kind' => 'door',
      'status' => 'user_confirmed', 'start_mm' => 1000, 'end_mm' => 1900,
      'sill_height_mm' => 0, 'head_height_mm' => 2100 }]
    recipe = Planner.generate(request)
    assert_equal 'Door1', recipe['room_input']['openings'].first['id']
    report = KitchenCrafter::LayoutValidator.validate(recipe)
    assert report['valid'], report['findings'].inspect
    gap = base_modules_on_run(recipe, 'A').find { |m| m['kind'] == 'filler' && m['front'] == 'open' }
    assert gap
    assert_equal 900, gap['width_mm']
    gap['front'] = 'door'
    report = KitchenCrafter::LayoutValidator.validate(recipe)
    assert report['findings'].any? { |f| f['code'] == 'MODULE_INTERSECTS_OPENING' && f['module_id'] == gap['id'] }
  end

  def test_galley_warns_about_262_mm_frontage_clearance
    request = galley_request(3600, 3600, 2, {})
    request['runs'][1]['origin_mm'][1] = -1500
    report = KitchenCrafter::LayoutValidator.validate(Planner.generate(request))
    issue = report['findings'].find { |f| f['code'] == 'GALLEY_CLEARANCE_BELOW_AISLE' }
    assert issue
    assert_match(/262 mm/, issue['message'])
  end

  def test_picked_floor_elevation_reaches_the_recipe_room_input
    request = galley_request(3600, 3600, 7, {})
    request['topology']['floor_elevation_mm'] = 450.0
    recipe = Planner.generate(request)

    assert_in_delta 450.0, recipe['room_input']['floor_elevation_mm'], 0.001
    typed = Planner.generate(galley_request(3600, 3600, 7, {}))
    refute typed['room_input'].key?('floor_elevation_mm')
  end

  def test_multi_run_storage_uses_the_same_base_front_preference
    recipe = Planner.generate(
      galley_request(3600, 3600, 7, 'base_storage_front' => 'drawer_door')
    )
    storage = recipe['modules'].select do |entry|
      entry['level'] == 'base' && entry['kind'] == 'storage'
    end

    refute_empty storage
    assert storage.all? { |entry| entry['front'] == 'custom' }
    assert(storage.all? do |entry|
      entry['rows'].map { |row| row['type'] } == %w[drawer door]
    end)
    assert_equal 'drawer_door',
                 recipe['provenance']['layout_preferences']['base_storage_front']
  end

  def assert_concealed_hood_over_cooking_center(recipe)
    index = {}
    recipe['modules'].each { |entry| index[entry['id']] = entry }
    cooking = recipe['modules'].select { |entry| entry['cooktop_model'].is_a?(Hash) }
    refute_empty cooking

    cooking.each do |base|
      run = recipe['runs'].detect { |entry| entry['id'] == base['run_id'] }
      refute_nil run, base['id']
      wall = (run['levels'] || {})['wall']
      refute_nil wall, "#{base['id']} has no wall band for its extractor"
      host = wall['module_ids_start_to_end'].map { |id| index[id] }.detect do |entry|
        entry['mirrors_base_module_id'] == base['id']
      end

      refute_nil host, "#{base['id']} has no aligned wall-cabinet host"
      assert_equal ['wall', 600.0, 'generic_hood_wall_low'],
                   [host['level'], Float(host['width_mm']), host.dig('hood_model', 'id')]
    end
  end

  def run_band(run, depth)
    origin = run['origin_mm'].map { |value| Float(value) }
    direction = run['direction'].map { |value| Float(value) }
    normal = run['room_facing_normal'].map { |value| Float(value) }
    length = Float(run['clear_length_mm'])
    points = [[0.0, 0.0], [length, 0.0], [length, depth], [0.0, depth]].map do |along, away|
      [origin[0] + (direction[0] * along) - (normal[0] * away),
       origin[1] + (direction[1] * along) - (normal[1] * away)]
    end
    { x: [points.map(&:first).min, points.map(&:first).max],
      y: [points.map(&:last).min, points.map(&:last).max] }
  end

  def band_overlap(a, b)
    [[([a[:x][1], b[:x][1]].min - [a[:x][0], b[:x][0]].max), 0.0].max,
     [([a[:y][1], b[:y][1]].min - [a[:y][0], b[:y][0]].max), 0.0].max]
  end

  def run_end_point(run, which)
    return run['origin_mm'].map { |value| Float(value) } if which == 'start'

    origin = run['origin_mm'].map { |value| Float(value) }
    direction = run['direction'].map { |value| Float(value) }
    length = Float(run['clear_length_mm'])
    [origin[0] + (direction[0] * length),
     origin[1] + (direction[1] * length)]
  end

  def test_candidates_are_distinct_ordered_and_capped
    request = P.normalize(
      'seed' => 1,
      'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 5000,
                   'room_facing_normal_status' => 'user_confirmed' }]
    )
    results = Planner.candidates(request, nil, 3)

    assert_operator results.length, :>=, 2
    assert_operator results.length, :<=, 3
    keys = results.map { |r| r['recipe']['modules'].map { |m| m['width_mm'] } }
    assert_equal keys.uniq.length, keys.length, 'candidates must be distinct'
    results.each { |r| assert r['report']['valid'], 'every candidate passed validation' }
    errors = results.map { |r| r['report']['counts']['error'] }
    assert_equal errors.sort, errors, 'ordered best-first'
  end

  def test_candidates_reject_malformed_seeds_instead_of_truncating_them
    request = P.normalize(
      'seed' => 1,
      'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 5000,
                   'room_facing_normal_status' => 'user_confirmed' }]
    )
    [1.5, Float::NAN, Float::INFINITY, 'not-a-number'].each do |seed|
      malformed = request.merge('seed' => seed)
      error = assert_raises(ArgumentError) { Planner.candidates(malformed, nil, 1) }
      assert_match(/seed must be (a whole number|finite|numeric)/, error.message)
    end
  end

  def test_a_picked_galley_plans_wet_and_hot_walls
    request = P.normalize(
      'seed' => 2, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'runs' => [picked_run('A', [0, 0], [1, 0], 3600),
                 picked_run('B', [0, -2200], [-1, 0].map { |v| v }, 3600)
                   .merge('origin_mm' => [3600, -2200], 'direction' => [-1, 0],
                          'room_facing_normal' => [0, 1])]
    )
    recipe = Planner.generate(request)

    assert_equal 'galley', recipe['display_label']
    assert_empty recipe['joins']
    assert_equal({ 'A' => 'A', 'B' => 'B' },
                 recipe['runs'].each_with_object({}) { |run, result| result[run['id']] = run['source_run_id'] })
    refute_nil recipe['work_centers']['cooking']
    refute_nil recipe['work_centers']['refrigeration']
    assert_concealed_hood_over_cooking_center(recipe)
  end

  def test_galley_one_cabinet_gap_uses_600_400_300_200_priority
    expected = {
      2400 => 600,
      1800 => 600,
      1799 => 400,
      1599 => 300,
      1499 => 200
    }

    expected.each do |length, width|
      (0..5).each do |seed|
        recipe = Planner.generate(galley_request(
          length, length, seed,
          'sink_selection' => 'apron_ceramic', 'dishwasher_policy' => 'omit',
          'sink_gap' => 'one_cabinet'
        ))
        fridge = recipe['modules'].detect do |entry|
          entry['kind'] == 'refrigeration'
        end
        modules = base_modules_on_run(recipe, fridge['run_id'])
        fridge_index = modules.index(fridge)
        sink_index = modules.index { |entry| entry['kind'] == 'sink' }
        lo, hi = [fridge_index, sink_index].sort
        between = modules[(lo + 1)...hi]
                 .reject { |entry| entry['kind'] == 'filler' }

        assert_equal ['storage'], between.map { |entry| entry['kind'] }
        assert_equal width.to_f, between[0]['width_mm'],
                     "#{length} mm galley, seed #{seed}"
        assert_equal 'one_cabinet',
                     recipe.dig('provenance', 'requested_layout_preferences', 'sink_gap')
        assert_equal 'one_cabinet',
                     recipe.dig('provenance', 'layout_preferences', 'sink_gap')
        refute_includes recipe['assumptions'].map { |entry| entry['code'] },
                        'GALLEY_SINK_SPACING_COMPACT_FALLBACK'
      end
    end
  end

  def test_galley_adjacent_gap_does_not_insert_a_separator
    recipe = Planner.generate(galley_request(
      3600, 3600, 2,
      'sink_selection' => 'apron_ceramic', 'dishwasher_policy' => 'omit',
      'sink_gap' => 'adjacent'
    ))
    fridge = recipe['modules'].detect { |entry| entry['kind'] == 'refrigeration' }
    modules = base_modules_on_run(recipe, fridge['run_id'])
    fridge_index = modules.index(fridge)
    sink_index = modules.index { |entry| entry['kind'] == 'sink' }

    assert_equal 1, (sink_index - fridge_index).abs
    assert_equal 'adjacent', recipe.dig('provenance', 'requested_layout_preferences', 'sink_gap')
    assert_equal 'adjacent', recipe.dig('provenance', 'layout_preferences', 'sink_gap')
  end

  def test_galley_compact_gap_fallback_is_explicit_in_provenance
    recipe = Planner.generate(galley_request(
      1399, 1399, 2,
      'sink_selection' => 'apron_ceramic', 'dishwasher_policy' => 'omit',
      'sink_gap' => 'one_cabinet'
    ))
    fridge = recipe['modules'].detect { |entry| entry['kind'] == 'refrigeration' }
    modules = base_modules_on_run(recipe, fridge['run_id'])
    fridge_index = modules.index(fridge)
    sink_index = modules.index { |entry| entry['kind'] == 'sink' }
    codes = recipe['assumptions'].map { |entry| entry['code'] }

    lo, hi = [fridge_index, sink_index].sort
    assert_equal ['filler'],
                 modules[(lo + 1)...hi]
                   .map { |entry| entry['kind'] }
    assert_equal 'one_cabinet', recipe.dig('provenance', 'requested_layout_preferences', 'sink_gap')
    assert_equal 'adjacent', recipe.dig('provenance', 'layout_preferences', 'sink_gap')
    assert_equal 1, codes.count { |code| code == 'GALLEY_SINK_SPACING_COMPACT_FALLBACK' }
  end

  def test_galley_role_variant_keeps_the_wall_that_can_hold_the_requested_gap
    preferences = {
      'sink_selection' => 'apron_ceramic', 'dishwasher_policy' => 'omit',
      'sink_gap' => 'one_cabinet'
    }
    spaced = Planner.generate(galley_request(1800, 1500, 1, preferences))
    adjacent = Planner.generate(galley_request(
      1800, 1500, 1, preferences.merge('sink_gap' => 'adjacent')
    ))
    source_for_fridge = lambda do |recipe|
      fridge = recipe['modules'].detect { |entry| entry['kind'] == 'refrigeration' }
      recipe['runs'].detect { |run| run['id'] == fridge['run_id'] }['source_run_id']
    end

    assert_equal 'A', source_for_fridge.call(spaced)
    assert_equal 'B', source_for_fridge.call(adjacent)
  end

  def test_a_picked_u_plans_three_runs_and_two_corners
    request = P.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'runs' => [picked_run('A', [0, 0], [0, -1], 2800),
                 picked_run('B', [0, -2800], [1, 0], 3400),
                 picked_run('C', [3400, -2800], [0, 1], 2800)]
    )
    recipe = Planner.generate(request)

    assert_equal 'u', recipe['display_label']
    assert_equal 3, recipe['runs'].length
    assert_equal 2, recipe['joins'].length
    assert_equal %w[cleanup cooking refrigeration],
                 recipe['work_centers'].reject { |_k, v| v.nil? }.keys.sort
    assert_concealed_hood_over_cooking_center(recipe)
  end

  def test_large_multi_run_auto_layouts_share_the_same_complete_cleanup_contract
    galley_runs = [picked_run('A', [0, 0], [1, 0], 3600),
                   picked_run('B', [3600, -2200], [-1, 0], 3600)
                     .merge('room_facing_normal' => [0, 1])]
    u_runs = [picked_run('A', [0, 0], [0, -1], 2800),
              picked_run('B', [0, -2800], [1, 0], 3400),
              picked_run('C', [3400, -2800], [0, 1], 2800)]
    recipes = {
      'galley' => Planner.generate(P.normalize(
        'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
        'pick_tolerances' => tolerances,
        'topology' => { 'label' => 'galley', 'line_reference' => 'wall_boundary' },
        'layout_preferences' => { 'sink_selection' => 'auto' },
        'runs' => galley_runs
      )),
      'u' => Planner.generate(P.normalize(
        'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
        'pick_tolerances' => tolerances,
        'topology' => { 'label' => 'u', 'line_reference' => 'wall_boundary' },
        'layout_preferences' => { 'sink_selection' => 'auto' },
        'runs' => u_runs
      ))
    }

    recipes.each_pair do |shape, recipe|
      sink = recipe['modules'].detect { |entry| entry['kind'] == 'sink' }
      dishwasher = recipe['modules'].detect { |entry| entry['kind'] == 'dishwasher' }
      refute_nil sink, shape
      refute_nil dishwasher, shape
      assert_equal ['quartz_double_760', 800.0],
                   [sink['fixture_model']['id'], sink['width_mm']], shape
      assert_equal sink['run_id'], dishwasher['run_id'], shape
      run = recipe['runs'].detect { |entry| entry['id'] == sink['run_id'] }
      ids = run['levels']['base']['module_ids_start_to_end']
      assert_equal 1, (ids.index(sink['id']) - ids.index(dishwasher['id'])).abs,
                   "#{shape} separated the sink and dishwasher"
    end
  end

  def test_u_seed_variants_can_exchange_the_cold_and_cooking_walls
    runs = [picked_run('A', [0, 0], [0, 1], 2600),
            picked_run('B', [2800, 0], [-1, 0], 2800),
            picked_run('C', [2800, 2600], [0, -1], 2600)]
    recipe_for = lambda do |seed|
      Planner.generate(P.normalize(
        'seed' => seed, 'acquisition_mode' => 'picked_run_edges',
        'pick_tolerances' => tolerances,
        'topology' => { 'label' => 'u', 'line_reference' => 'wall_boundary' },
        'runs' => runs
      ))
    end
    first = recipe_for.call(1)
    second = recipe_for.call(2)

    source_for = lambda do |recipe, kind|
      module_entry = recipe['modules'].detect { |entry| entry['kind'] == kind }
      recipe['runs'].detect { |run| run['id'] == module_entry['run_id'] }['source_run_id']
    end
    first_pair = [source_for.call(first, 'refrigeration'), source_for.call(first, 'oven')]
    second_pair = [source_for.call(second, 'refrigeration'), source_for.call(second, 'oven')]
    refute_equal first_pair, second_pair
  end

  def test_compact_u_keeps_real_storage_between_sink_and_cooking_corner
    request = P.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'topology' => { 'label' => 'u', 'line_reference' => 'wall_boundary' },
      'layout_preferences' => { 'dishwasher_policy' => 'omit',
                                'tall_cabinet_policy' => 'omit' },
      'runs' => [picked_run('A', [0, 0], [0, -1], 2200),
                 picked_run('B', [0, -2200], [1, 0], 2200),
                 picked_run('C', [2200, -2200], [0, 1], 2200)]
    )
    recipe = Planner.generate(request)
    back = base_modules_on_run(recipe, 'B')
    hot = base_modules_on_run(recipe, 'C')
    sink_index = back.index { |entry| entry['kind'] == 'sink' }
    hot_join = recipe['joins'].detect do |join|
      Array(join['run_ids']).sort == %w[B C]
    end
    hot_side = hot_join['run_ends']['B']
    between_sink_and_hot_corner = if hot_side == 'start'
                                    back[0...sink_index]
                                  else
                                    back[(sink_index + 1)..-1] || []
                                  end

    separator = between_sink_and_hot_corner.detect do |entry|
      entry['level'] == 'base' && entry['kind'] == 'storage'
    end
    refute_nil separator,
               'the sink must keep a real base cabinet before the hot corner'
    assert_equal 200.0, separator['width_mm'],
                 'the compact U should use the supported 200 mm landing'

    oven_index = hot.index { |entry| entry['kind'] == 'oven' }
    corner_index = hot.index { |entry| entry['kind'] == 'blind_corner' }
    between_oven_and_corner = hot[[oven_index, corner_index].min + 1...
                                  [oven_index, corner_index].max]
    assert(
      between_oven_and_corner.any? do |entry|
        entry['level'] == 'base' && entry['kind'] == 'storage'
      end,
      'the oven must keep a real base landing before its inside corner'
    )
  end

  def test_u_refuses_when_the_back_cannot_hold_a_sink_cooking_separator
    request = P.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'topology' => { 'label' => 'u', 'line_reference' => 'wall_boundary' },
      'layout_preferences' => { 'dishwasher_policy' => 'omit',
                                'tall_cabinet_policy' => 'omit' },
      'runs' => [picked_run('A', [0, 0], [0, -1], 2200),
                 picked_run('B', [0, -2100], [1, 0], 2100),
                 picked_run('C', [2100, -2100], [0, 1], 2200)]
    )

    error = assert_raises(ArgumentError) { Planner.generate(request) }
    assert_match(/U_SINK_COOKING_SEPARATOR_REQUIRED/, error.message)
  end

  def test_galley_seed_variants_can_exchange_wet_and_hot_walls
    runs = [picked_run('A', [0, 0], [1, 0], 3600),
            picked_run('B', [0, -2200], [-1, 0], 3600)
              .merge('origin_mm' => [3600, -2200], 'direction' => [-1, 0],
                     'room_facing_normal' => [0, 1])]
    recipe_for = lambda do |seed|
      Planner.generate(P.normalize(
        'seed' => seed, 'acquisition_mode' => 'picked_run_edges',
        'pick_tolerances' => tolerances,
        'topology' => { 'label' => 'galley', 'line_reference' => 'wall_boundary' },
        'runs' => runs
      ))
    end
    first = recipe_for.call(1)
    second = recipe_for.call(2)
    source_for = lambda do |recipe, kind|
      module_entry = recipe['modules'].detect { |entry| entry['kind'] == kind }
      recipe['runs'].detect { |run| run['id'] == module_entry['run_id'] }['source_run_id']
    end

    assert_equal ['B', 'A'], [source_for.call(first, 'refrigeration'),
                              source_for.call(first, 'oven')]
    assert_equal ['A', 'B'], [source_for.call(second, 'refrigeration'),
                              source_for.call(second, 'oven')]
    refute_equal first['runs'].map { |run| run['source_run_id'] },
                 second['runs'].map { |run| run['source_run_id'] }
  end

  def test_wall_boundary_l_offsets_both_fronts_inside_without_flipping_them
    request = P.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'topology' => { 'label' => 'l', 'line_reference' => 'wall_boundary' },
      'runs' => [
        picked_run('A', [0, 0], [0, 1], 3000),
        picked_run('B', [4000, 0], [-1, 0], 4000)
      ]
    )
    recipe = Planner.generate(request)
    by_source = recipe['runs'].each_with_object({}) do |run, index|
      index[run['source_run_id']] = run
    end

    assert_equal [619.0, 0.0], by_source['A']['origin_mm']
    assert_equal [1.0, 0.0], by_source['A']['room_facing_normal']
    assert_equal [4000.0, 619.0], by_source['B']['origin_mm']
    assert_equal [0.0, 1.0], by_source['B']['room_facing_normal']
    assert_equal 'wall_boundary', recipe['room_input']['line_reference']
  end

  def test_wall_boundary_u_offsets_all_three_fronts_into_the_enclosure
    request = P.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'topology' => { 'label' => 'u', 'line_reference' => 'wall_boundary' },
      'runs' => [
        picked_run('A', [0, 0], [0, 1], 2600),
        picked_run('B', [2800, 0], [-1, 0], 2800),
        picked_run('C', [2800, 2600], [0, -1], 2600)
      ]
    )
    recipe = Planner.generate(request)
    by_source = recipe['runs'].each_with_object({}) do |run, index|
      index[run['source_run_id']] = run
    end

    assert_in_delta 619.0, by_source['A']['origin_mm'][0], 0.001
    assert_in_delta 619.0, by_source['B']['origin_mm'][1], 0.001
    assert_in_delta 2181.0, by_source['C']['origin_mm'][0], 0.001
    assert_equal 2, recipe['joins'].length
  end

  def test_a_picked_u_places_one_blind_corner_cabinet_on_each_arm
    request = P.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'runs' => [picked_run('A', [0, 0], [0, -1], 2800),
                 picked_run('B', [0, -2800], [1, 0], 3400),
                 picked_run('C', [3400, -2800], [0, 1], 2800)]
    )
    recipe = Planner.generate(request)
    modules = recipe['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end
    corners = recipe['modules'].select do |entry|
      entry['level'] == 'base' && entry['kind'] == 'blind_corner'
    end

    assert_equal 2, corners.length,
                 'a U has one real blind-corner base on each arm'
    assert_equal %w[A C], corners.map { |entry| entry['run_id'] }.sort
    owners = recipe['joins'].map do |join|
      base = join['levels']['base']
      corner = modules[base['module_id']]
      assert_equal 'blind_corner', base['solution']
      assert_equal base['owner_run_id'], corner['run_id']
      assert_equal 'blind_corner', corner['kind']
      assert_equal 'blind', corner['front']
      assert_in_delta 0.0, base['takeoff_mm'][base['owner_run_id']], 0.001
      assert_in_delta recipe['build_settings']['resolved_dimensions']['cabinet_depth_mm'] +
                      KitchenCrafter::LayoutLPlanner::CORNER_CLEARANCE_MM,
                      base['takeoff_mm']['B'], 0.001
      assert_in_delta recipe['build_settings']['resolved_dimensions']['cabinet_depth_mm'],
                      base['corner_body_depth_mm'], 0.001
      assert_in_delta KitchenCrafter::LayoutLPlanner::CORNER_CLEARANCE_MM,
                      base['corner_clearance_mm'], 0.001
      base['owner_run_id']
    end
    assert_equal %w[A C], owners.sort
  end

  def test_a_picked_u_places_wall_corner_cabinets_on_the_two_arms
    request = P.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'runs' => [picked_run('A', [0, 0], [0, -1], 2800),
                 picked_run('B', [0, -2800], [1, 0], 3400),
                 picked_run('C', [3400, -2800], [0, 1], 2800)]
    )
    recipe = Planner.generate(request)
    depth = Float(recipe['build_settings']['resolved_dimensions']['cabinet_depth_mm'])
    index = recipe['modules'].each_with_object({}) { |entry, result| result[entry['id']] = entry }
    corners = recipe['modules'].select do |entry|
      entry['level'] == 'wall' && entry['kind'] == 'blind_corner'
    end

    assert_equal %w[A C], corners.map { |entry| entry['run_id'] }.sort
    catalog_widths = KitchenCrafter::LayoutContract::WALL_CATALOG_WIDTHS
    recipe['modules'].select do |entry|
      entry['level'] == 'wall' && entry['kind'] == 'storage'
    end.each do |entry|
      assert_includes catalog_widths, entry['width_mm'],
                      "generated wall cabinet #{entry['id']} is not a catalog width"
    end
    recipe['joins'].each do |join|
      wall = join['levels']['wall']
      owner = wall['owner_run_id']
      corner = index[wall['module_id']]

      assert_equal owner, corner['run_id']
      assert_equal 'blind', corner['front']
      assert_equal 'wall_blind_corner_875_v2', corner['blind_profile']
      assert_in_delta KitchenCrafter::LayoutPlanner::WALL_BLIND_CORNER_WIDTH_MM,
                      corner['width_mm'], 0.001
      assert_in_delta KitchenCrafter::LayoutPlanner::WALL_CORNER_DEPTH_MM, corner['depth_mm'], 0.001
      assert_in_delta corner['width_mm'] - 75.0, corner['frame_width_mm'], 0.001
      assert_in_delta 75.0, corner['corner_setback_mm'], 0.001
      assert_in_delta KitchenCrafter::LayoutPlanner::WALL_BLIND_CORNER_PROJECTION_MM,
                      corner['corner_projection_mm'], 0.001
      assert_in_delta 0.0, wall['takeoff_mm'][owner], 0.001
      neighbor = (join['run_ids'] - [owner]).first
      assert_in_delta KitchenCrafter::LayoutPlanner::WALL_BLIND_CORNER_PROJECTION_MM,
                      wall['takeoff_mm'][neighbor], 0.001
    end

    back = recipe['runs'].detect { |run| run['id'] == 'B' }
    refute(back['levels']['wall']['module_ids_start_to_end'].any? do |id|
      index[id]['level'] == 'wall' && index[id]['kind'] == 'blind_corner'
    end, 'the back run contributes the two clearances but owns neither corner')
  end

  def test_a_picked_u_reframes_both_arms_into_the_back_corner_squares
    request = P.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'runs' => [
        picked_run('A', [0, 0], [0, 1], 2600),
        picked_run('B', [2400, 0], [-1, 0], 2400),
        picked_run('C', [2400, 2600], [0, -1], 2600)
      ]
    )
    recipe = Planner.generate(request)
    depth = Float(recipe['build_settings']['resolved_dimensions']['cabinet_depth_mm'])
    back = recipe['runs'].detect { |run| run['source_run_id'] == 'B' }
    arms = %w[A C].map do |source|
      recipe['runs'].detect { |run| run['source_run_id'] == source }
    end

    arms.each do |arm|
      shared = band_overlap(run_band(back, depth), run_band(arm, depth))
      assert_in_delta depth, shared[0], 0.001,
                      "#{arm['source_run_id']} must share one corner depth in X"
      assert_in_delta depth, shared[1], 0.001,
                      "#{arm['source_run_id']} must share one corner depth in Y"
    end
  end

  def test_a_picked_terminal_g_generates_a_peninsula_recipe
    request = P.normalize(
      'seed' => 4, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'topology' => { 'label' => 'g', 'peninsula_run_id' => 'D',
                      'parent_run_id' => 'C', 'peninsula_join_type' => 'peninsula_terminal' },
      'runs' => [picked_run('A', [0, 0], [0, 1], 2600),
                 picked_run('B', [2800, 0], [-1, 0], 2800),
                 picked_run('C', [2800, 2600], [0, -1], 2600),
                 picked_run('D', [1800, 2600], [1, 0], 1000).merge('kind' => 'peninsula')]
    )
    recipe = Planner.generate(request)

    assert_equal 'g', recipe['display_label']
    assert_equal 1, recipe['runs'].count { |run| run['kind'] == 'peninsula' }
    join = recipe['joins'].last
    assert_equal 'peninsula_terminal', join['type']
    peninsula = recipe['runs'].detect { |run| run['kind'] == 'peninsula' }
    parent_id = (join['run_ids'] - [peninsula['id']]).first
    parent = recipe['runs'].detect { |run| run['id'] == parent_id }
    assert_equal run_end_point(parent, join['run_ends'][parent_id]),
                 run_end_point(peninsula, join['run_ends'][peninsula['id']]),
                 'the peninsula front line must remain attached after fitting the U arms'
    assert_concealed_hood_over_cooking_center(recipe)
  end

  def test_a_picked_tee_g_preserves_the_middle_attachment
    request = P.normalize(
      'seed' => 4, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'topology' => { 'label' => 'g', 'peninsula_run_id' => 'D',
                      'parent_run_id' => 'C', 'peninsula_join_type' => 'peninsula_tee',
                      'peninsula_end' => 'start', 'attachment_mm' => 1970 },
      'runs' => [picked_run('A', [0, 0], [0, 1], 2600),
                 picked_run('B', [2800, 0], [-1, 0], 2800),
                 picked_run('C', [2800, 0], [0, 1], 2600),
                 picked_run('D', [2800, 1970], [-1, 0], 1000).merge('kind' => 'peninsula')]
    )
    recipe = Planner.generate(request)

    join = recipe['joins'].last
    assert_equal 'peninsula_tee', join['type']
    assert_equal 'middle', join['run_ends']['C']
    assert_in_delta 1970.0, join['attachment_mm']['C'], 0.001
    assert_equal [1351.0, 1970.0], join['levels']['base']['parent_opening_mm']['C']
    peninsula = recipe['runs'].detect { |run| run['kind'] == 'peninsula' }
    parent = recipe['runs'].detect { |run| run['id'] == 'C' }
    parent_target = [
      Float(parent['origin_mm'][0]) + (Float(parent['direction'][0]) * 1970.0),
      Float(parent['origin_mm'][1]) + (Float(parent['direction'][1]) * 1970.0)
    ]
    assert_equal parent_target,
                 run_end_point(peninsula, join['run_ends'][peninsula['id']])

    modules = recipe['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end
    cursor = 0.0
    gap = nil
    parent['levels']['base']['module_ids_start_to_end'].each do |id|
      entry = modules[id]
      finish = cursor + Float(entry['width_mm'])
      gap = [cursor, finish, entry] if entry['front'] == 'open'
      cursor = finish
    end
    refute_nil gap
    assert_equal [1351.0, 1970.0], gap[0, 2]
    assert_equal 'filler', gap[2]['kind']
  end

  def test_a_picked_tee_cannot_delete_a_structural_corner_to_make_its_opening
    request = P.normalize(
      'seed' => 4, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'topology' => { 'label' => 'g', 'peninsula_run_id' => 'D',
                      'parent_run_id' => 'C', 'peninsula_join_type' => 'peninsula_tee',
                      'peninsula_end' => 'start', 'attachment_mm' => 1300 },
      'runs' => [picked_run('A', [0, 0], [0, 1], 2600),
                 picked_run('B', [2800, 0], [-1, 0], 2800),
                 picked_run('C', [2800, 0], [0, 1], 2600),
                 picked_run('D', [2800, 1300], [-1, 0], 1000).merge('kind' => 'peninsula')]
    )

    error = assert_raises(ArgumentError) { Planner.generate(request) }
    assert_match(/PENINSULA_TEE_BLOCKED.*C1.*blind_corner/, error.message)
  end

  def test_a_picked_tee_that_reaches_the_opposite_arm_has_a_room_fit_refusal
    request = P.normalize(
      'seed' => 71_979, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'topology' => { 'label' => 'g', 'peninsula_run_id' => 'D',
                      'parent_run_id' => 'C', 'peninsula_join_type' => 'peninsula_tee',
                      'peninsula_end' => 'start', 'attachment_mm' => 2604 },
      'runs' => [picked_run('A', [0, 0], [0, 1], 4095),
                 picked_run('B', [2025, 0], [-1, 0], 2025),
                 picked_run('C', [2025, 0], [0, 1], 4629),
                 picked_run('D', [2025, 2604], [-1, 0], 2029)
                   .merge('kind' => 'peninsula')]
    )

    error = assert_raises(ArgumentError) { Planner.generate(request) }
    assert_match(/PENINSULA_TEE_BLOCKED/, error.message)
    assert_match(/shorten it or move the tee/, error.message)
    refute_match(/Modules \w+ and \w+/, error.message,
                 'the Configurator should not expose an internal collision diagnostic')
  end

  def test_a_u_back_too_short_for_two_corners_is_refused
    request = P.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => tolerances,
      'runs' => [picked_run('A', [0, 0], [0, -1], 2800),
                 picked_run('B', [0, -2800], [1, 0], 1200),
                 picked_run('C', [1200, -2800], [0, 1], 2800)]
    )
    error = assert_raises(ArgumentError) { Planner.generate(request) }
    assert_match(/CORNER_TAKEOFF_COLLISION/, error.message)
  end
end

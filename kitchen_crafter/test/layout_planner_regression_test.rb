# Copyright (c) 2026 Bogdan Demchenko. GPL-3.0-only

require 'minitest/autorun'

PLUGIN_ROOT = File.expand_path('..', __dir__)
$LOAD_PATH.unshift(PLUGIN_ROOT) unless $LOAD_PATH.include?(PLUGIN_ROOT)

require 'layout_contract'
require 'layout_openings'
require 'layout_recipe'
require 'layout_migration'
require 'layout_upper_planner'
require 'layout_validator'
require 'planning_request'
require 'layout_l_planner'
require 'layout_planner'

class LayoutPlannerRegressionTest < Minitest::Test
  C = KitchenCrafter::LayoutContract
  P = KitchenCrafter::PlanningRequest
  L = KitchenCrafter::LayoutPlanner

  def request(length, preferences = {})
    P.normalize(
      'seed' => 7,
      'acquisition_mode' => 'manual_runs',
      'alignment_policy' => 'mirror_base_seams',
      'layout_preferences' => {
        'fridge_side' => 'left',
        'sink_gap' => 'adjacent',
        'feng_shui' => true,
        'oven_sink_gap' => 'one_cabinet'
      }.merge(preferences),
      'runs' => [{ 'id' => 'A', 'kind' => 'wall',
                   'clear_length_mm' => length,
                   'room_facing_normal_status' => 'user_confirmed' }]
    )
  end

  def test_three_meter_run_prefers_standard_widths_and_includes_oven_base
    recipe = L.generate(request(3000), {})
    base = recipe['modules'].select { |entry| %w[base tall].include?(entry['level']) }
    wall = recipe['modules'].select { |entry| entry['level'] == 'wall' }

    assert_equal [600, 600, 600, 600, 600], base.map { |entry| entry['width_mm'] }
    assert_equal %w[refrigeration sink storage oven storage], base.map { |entry| entry['kind'] }
    assert_equal [600, 600, 600, 600], wall.map { |entry| entry['width_mm'] }
    assert_equal 'oven_housing', base.find { |entry| entry['kind'] == 'oven' }['front']
    assert_equal 'generic_oven_600', base.find { |entry| entry['kind'] == 'oven' }['appliance_model']['id']
  end

  def test_small_residual_keeps_a_real_wet_hot_cabinet_and_scribes_the_tail
    recipe = L.generate(request(2050), {})
    base = recipe['modules'].select { |entry| %w[base tall].include?(entry['level']) }

    assert_equal [600.0, 50.0, 600.0, 200.0, 600.0],
                 base.map { |entry| entry['width_mm'] }
    assert_equal %w[refrigeration filler sink storage oven],
                 base.map { |entry| entry['kind'] }
  end

  def test_feng_shui_spacing_is_reported_as_satisfied
    recipe = L.generate(request(3000), {})
    ruleset = C.default_preference_ruleset.merge('enabled' => true)
    report = KitchenCrafter::LayoutValidator.validate(
      recipe, 'preference_ruleset' => ruleset
    )

    interval = report['preferences'].find do |outcome|
      outcome['rule'] == 'min_wet_hot_worktop_interval_mm'
    end
    assert_equal 'satisfied', interval['outcome']
    assert_equal 'A4', recipe['work_centers']['cooking']['module_id']
  end

  # The base edit both reflow tests below share: widen the middle cabinet by
  # 200 mm and take the 200 mm back off the last one, so the run still totals
  # 3000 mm but every seam after the third module moves.
  def edited_base(recipe)
    base_ids = recipe['runs'].first['levels']['base']['module_ids_start_to_end']
    modules = recipe['modules'].each_with_object({}) { |entry, index| index[entry['id']] = entry }
    edited = base_ids.map { |id| modules[id].dup }
    edited[2] = edited[2].merge('width_mm' => 800, 'front' => 'drawers', 'drawers' => 3)
    edited[4] = edited[4].merge('width_mm' => 400, 'front' => 'door', 'drawers' => 0)
    edited
  end

  # An UNOWNED wall band still follows the base seams. This is the original
  # behaviour and it is still the right one until the person touches the band:
  # a recommended wall lineup that stopped mirroring its own base lineup would
  # simply look broken.
  def test_manual_reflow_keeps_the_edited_base_set_and_rebuilds_an_unowned_wall_band
    recipe = L.generate(request(3000), {})
    refute recipe['provenance'].key?('wall_manual_run_ids'),
           'a freshly recommended layout has no user-owned wall band'

    result = L.reflow_manual(recipe, [{ 'id' => 'A', 'modules' => edited_base(recipe) }], {})
    base = result['modules'].select { |entry| %w[base tall].include?(entry['level']) }
    wall = result['modules'].select { |entry| entry['level'] == 'wall' }

    assert_equal [600, 600, 800, 600, 400], base.map { |entry| entry['width_mm'] }
    assert_equal 3000, base.inject(0) { |sum, entry| sum + entry['width_mm'] }
    assert_equal [600, 800, 600, 400], wall.map { |entry| entry['width_mm'] }
    assert_includes result['assumptions'], 'Run A wall band reflowed from the new base seams.'
    assert KitchenCrafter::LayoutValidator.validate(result)['valid']
  end

  # Once the person edits the wall band the dialog stamps the run id into
  # `provenance.wall_manual_run_ids`, and from then on the band is theirs: it is
  # rebased onto the new base seams, not planned again. Re-planning it is what
  # used to make every wall edit vanish on the next base edit.
  def test_manual_reflow_preserves_a_wall_band_the_user_owns
    recipe = L.generate(request(3000), {})
    wall_ids = recipe['runs'].first['levels']['wall']['module_ids_start_to_end']
    index = recipe['modules'].each_with_object({}) { |entry, memo| memo[entry['id']] = entry }
    # The two edits the dialog can make without moving a boundary: a removal,
    # which leaves a same-width `filler`/`open` gap that builds nothing, and a
    # front swap on the neighbour.
    index[wall_ids[1]].merge!('kind' => 'filler', 'front' => 'open', 'shelves' => 0)
    index[wall_ids[2]]['front'] = 'open_shelf'
    recipe['provenance']['wall_manual_run_ids'] = ['A']

    result = L.reflow_manual(recipe, [{ 'id' => 'A', 'modules' => edited_base(recipe) }], {})
    base = result['modules'].select { |entry| %w[base tall].include?(entry['level']) }
    wall = result['modules'].select { |entry| entry['level'] == 'wall' }

    assert_equal [600, 600, 800, 600, 400], base.map { |entry| entry['width_mm'] }
    assert_equal wall_ids, wall.map { |entry| entry['id'] },
                 'the person\'s wall cabinets must keep their identity across a reflow'
    assert_equal %w[door open open_shelf door], wall.map { |entry| entry['front'] },
                 'the removed cabinet stays removed and the open shelf stays open'
    assert_equal [600, 600, 600, 600], wall.map { |entry| entry['width_mm'] }
    # The mirror pointer named a base module that manual_module_id may rename on
    # any reflow, so a preserved band drops it rather than dangling.
    assert wall.all? { |entry| entry['mirrors_base_module_id'].nil? }
    assert_includes result['assumptions'],
                    'Run A wall band was hand-edited; it was kept and rebased onto the new base seams.'
    assert KitchenCrafter::LayoutValidator.validate(result)['valid']
  end
end

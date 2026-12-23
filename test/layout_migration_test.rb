require 'minitest/autorun'
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/auto_layout_builder'
require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_recipe'
require 'kitchen_crafter/layout_openings'
require 'kitchen_crafter/planning_request'
require 'kitchen_crafter/layout_upper_planner'
require 'kitchen_crafter/layout_l_planner'
require 'kitchen_crafter/layout_migration'
require 'kitchen_crafter/layout_planner'

# Milestone 0, stage 3: Auto v1 to v2 migration (map section 10.5).
class LayoutMigrationTest < Minitest::Test
  M = KitchenCrafter::LayoutMigration
  V1 = KitchenCrafter::AutoLayoutBuilder
  Planner = KitchenCrafter::LayoutPlanner
  P = KitchenCrafter::PlanningRequest

  # What the caller recovers from the managed child definitions, or confirms.
  def resolved_settings
    {
      'style_id' => 'scandi',
      'resolved_dimensions' => {
        'carcass_thickness_mm' => 18,
        'front_thickness_mm' => 18,
        'worktop_thickness_mm' => 38
      }
    }
  end

  # A real Auto v1 recipe, produced by the shipped v1 planner.
  def legacy(run_length = 3000, seed = 42, side = 'left', gap = 'adjacent')
    V1.generate(run_length, seed, side, gap)
  end

  # Invert the current blind-corner graph into the exact square Auto-L graph
  # emitted by the faulty release. Starting from a normalized planner result
  # keeps this fixture honest as the recipe contract grows.
  def faulty_square_l
    recipe = Planner.generate(
      P.normalize(
        'seed' => 3,
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600 },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 3000 }
        ]
      )
    )
    dims = recipe['build_settings']['resolved_dimensions']
    recipe = KitchenCrafter::LayoutRecipe.normalize(recipe)
    join = recipe['joins'][0]
    base = join['levels']['base']
    owner_id = base['owner_run_id']
    other_id = (join['run_ids'] - [owner_id])[0]
    corner = recipe['modules'].detect { |entry| entry['id'] == base['module_id'] }
    old_side = KitchenCrafter::LayoutLPlanner.legacy_corner_side(dims)
    new_width = KitchenCrafter::LayoutLPlanner.blind_corner_width(dims)
    new_projection = KitchenCrafter::LayoutLPlanner.corner_takeoff(dims)

    # Wall modules were different under the square exclusion. Normalize the
    # current graph before removing the bands, then keep the deliberately stale
    # legacy payload raw: the strict v2 parser must reject a join level that no
    # referenced run can host, while the migration entry point accepts and
    # repairs this exact historical shape before parsing its result.
    recipe['runs'].each { |run| run['levels'].delete('wall') }
    recipe['modules'].reject! { |entry| entry['level'] == 'wall' }

    base['solution'] = 'corner_cabinet'
    base['takeoff_mm'] = { owner_id => 0.0, other_id => old_side }
    join['levels']['wall']['takeoff_mm'] = join['run_ids'].each_with_object({}) do |id, out|
      out[id] = old_side
    end
    corner['kind'] = 'corner'
    corner['front'] = 'door'
    corner['width_mm'] = old_side
    corner['depth_mm'] = KitchenCrafter::LayoutLPlanner.legacy_corner_spec_depth(dims)
    corner['handedness'] = nil

    owner_storage = recipe['modules'].reverse.detect do |entry|
      entry['run_id'] == owner_id && entry['kind'] == 'storage'
    end
    owner_storage['width_mm'] += new_width - old_side
    other_storage = recipe['modules'].detect do |entry|
      entry['run_id'] == other_id && entry['kind'] == 'storage' &&
        entry['width_mm'] - (old_side - new_projection) >= 200
    end
    other_storage['width_mm'] -= old_side - new_projection
    recipe
  end

  # --- the core guarantee: no regeneration --------------------------------

  # The definitive test. This legacy record's module array deliberately differs
  # from what generate(3000, 42, ...) would produce. If migration re-ran the
  # planner, these widths would be replaced.
  def test_migration_reads_the_stored_modules_and_never_regenerates
    handmade = {
      'recipe_version' => 1, 'category' => 'Auto Kitchen',
      'name' => 'Auto Kitchen 3000 mm',
      'run_length' => 3000, 'seed' => 42,
      'fridge_side' => 'left', 'sink_gap' => 'adjacent',
      'modules' => [
        { 'id' => 'A1', 'kind' => 'fridge',  'width' => 600, 'drawers' => 0 },
        { 'id' => 'A2', 'kind' => 'sink',    'width' => 600, 'drawers' => 0 },
        { 'id' => 'A3', 'kind' => 'drawers', 'width' => 450, 'drawers' => 3 },
        { 'id' => 'A4', 'kind' => 'door',    'width' => 450, 'drawers' => 0 },
        { 'id' => 'A5', 'kind' => 'door',    'width' => 900, 'drawers' => 0 }
      ]
    }
    regenerated = V1.generate(3000, 42, 'left', 'adjacent')
    refute_equal regenerated['modules'].map { |m| m['width'] },
                 handmade['modules'].map { |m| m['width'] },
                 'fixture must differ from the planner output or it proves nothing'

    result = M.migrate(handmade, resolved_settings)

    assert_equal %w[A1 A2 A3 A4 A5], result['modules'].map { |m| m['id'] }
    assert_equal [600, 600, 450, 450, 900], result['modules'].map { |m| m['width_mm'] }
  end

  def test_scenario_31_the_seed_alone_does_not_alter_the_migrated_geometry
    base = legacy
    other_seed = base.merge('seed' => 4321)

    first = M.migrate(base, resolved_settings)
    second = M.migrate(other_seed, resolved_settings)

    assert_equal first['runs'], second['runs']
    assert_equal first['modules'], second['modules']
    refute_equal first['provenance']['request_seed'], second['provenance']['request_seed']
  end

  # --- scenario 32: one wall run, lineup preserved -------------------------

  def test_scenario_32_migrates_to_one_wall_run_with_no_joins
    source = legacy
    result = M.migrate(source, resolved_settings)

    assert_equal 1, result['runs'].length
    assert_equal 'wall', result['runs'][0]['kind']
    assert_empty result['joins']
    assert_equal 'linear', result['display_label']
    assert_equal source['run_length'], result['runs'][0]['clear_length_mm']
    assert KitchenCrafter::LayoutContract.right_handed_placement?(
      result['runs'][0]['direction'], result['runs'][0]['room_facing_normal']
    )
  end

  def test_scenario_32_preserves_ids_order_widths_and_drawer_counts
    source = legacy
    result = M.migrate(source, resolved_settings)

    assert_equal source['modules'].map { |m| m['id'] },
                 result['modules'].map { |m| m['id'] }
    assert_equal source['modules'].map { |m| m['width'].to_f },
                 result['modules'].map { |m| m['width_mm'] }
    assert_equal source['modules'].map { |m| m['drawers'] },
                 result['modules'].map { |m| m['drawers'] }
    assert_equal result['modules'].map { |m| m['id'] },
                 result['runs'][0]['levels']['base']['module_ids_start_to_end']
  end

  def test_scenario_47_kind_and_front_are_split_without_changing_identity
    source = {
      'recipe_version' => 1, 'category' => 'Auto Kitchen', 'run_length' => 2200,
      'seed' => 1, 'fridge_side' => 'left', 'sink_gap' => 'adjacent',
      'modules' => [
        { 'id' => 'A1', 'kind' => 'fridge',  'width' => 600, 'drawers' => 0 },
        { 'id' => 'A2', 'kind' => 'sink',    'width' => 600, 'drawers' => 0 },
        { 'id' => 'A3', 'kind' => 'drawers', 'width' => 600, 'drawers' => 3 },
        { 'id' => 'A4', 'kind' => 'door',    'width' => 400, 'drawers' => 0 }
      ]
    }
    modules = M.migrate(source, resolved_settings)['modules']

    assert_equal %w[refrigeration sink storage storage], modules.map { |m| m['kind'] }
    assert_equal %w[fridge_freezer door drawers door], modules.map { |m| m['front'] }
    assert_equal %w[tall base base base], modules.map { |m| m['level'] }
  end

  def test_legacy_hard_coded_dimensions_are_recovered_verbatim
    modules = M.migrate(legacy, resolved_settings)['modules']
    fridge = modules.detect { |m| m['kind'] == 'refrigeration' }
    sink = modules.detect { |m| m['kind'] == 'sink' }

    assert_equal 2080, fridge['height_mm']
    assert_equal 0, fridge['shelves']
    assert_equal %w[base wall], fridge['occupies_levels']
    assert_equal 880, sink['height_mm']
    assert_equal 619, sink['depth_mm']
    assert_equal 1, sink['shelves']
    assert_equal 'apron_ceramic', sink['fixture_model']['id']
  end

  # --- scenario 69: base level only ----------------------------------------

  def test_scenario_69_produces_a_base_level_only
    run = M.migrate(legacy, resolved_settings)['runs'][0]

    assert run['levels'].key?('base')
    refute run['levels'].key?('wall'), 'Auto v1 had no wall cabinets to migrate'
  end

  def test_scenario_69_records_the_legacy_assumptions
    codes = M.migrate(legacy, resolved_settings)['assumptions'].map { |a| a['code'] }

    assert_includes codes, 'NO_UPPER_BAND_IN_LEGACY'
    assert_includes codes, 'ROOM_BOUNDARY_UNKNOWN'
    assert_includes codes, 'OPENINGS_NOT_CHECKED'
    assert_includes codes, 'COOKING_CENTER_ABSENT'
    assert_includes codes, 'PER_MODULE_WORKTOP_IN_LEGACY'
  end

  def test_auto_v1_had_no_cooking_center_and_the_migration_says_so
    centers = M.migrate(legacy, resolved_settings)['work_centers']

    assert_nil centers['cooking']
    refute_nil centers['refrigeration']
    refute_nil centers['cleanup']
  end

  # --- scenario 47 and 35: unresolved settings block the upgrade -----------

  def test_scenario_47_missing_resolved_settings_blocks_the_upgrade
    error = assert_raises(ArgumentError) { M.migrate(legacy, nil) }

    assert_match(/never persisted its construction settings/, error.message)
    assert_match(/existing geometry is left/, error.message)
    assert_match(/no upgrade is stamped/, error.message)
  end

  def test_a_missing_construction_thickness_blocks_the_upgrade
    incomplete = resolved_settings
    incomplete['resolved_dimensions'].delete('carcass_thickness_mm')

    error = assert_raises(ArgumentError) { M.migrate(legacy, incomplete) }
    assert_match(/carcass_thickness_mm/, error.message)
    assert_match(/must not guess/, error.message)
  end

  def test_missing_style_blocks_the_upgrade
    settings = resolved_settings
    settings.delete('style_id')

    error = assert_raises(ArgumentError) { M.migrate(legacy, settings) }
    assert_match(/missing style_id/, error.message)
  end

  # --- scenario 35: refusal leaves nothing behind --------------------------

  def test_scenario_35_a_refused_migration_returns_nothing_and_stamps_nothing
    source = legacy
    before = JSON.generate(source)

    assert_raises(ArgumentError) { M.migrate(source, nil) }
    assert_equal before, JSON.generate(source),
                 'a refused migration must not touch the legacy record'
  end

  def test_migration_does_not_mutate_a_successful_input_either
    source = legacy
    before = JSON.generate(source)
    M.migrate(source, resolved_settings)
    assert_equal before, JSON.generate(source)
  end

  # --- legacy record validation (map 10.5 step 1) --------------------------

  def test_inconsistent_widths_are_refused
    broken = legacy
    broken['modules'][0]['width'] = broken['modules'][0]['width'] + 50

    error = assert_raises(ArgumentError) { M.migrate(broken, resolved_settings) }
    assert_match(/stored record is inconsistent/, error.message)
  end

  def test_unknown_legacy_kind_is_refused
    broken = legacy
    broken['modules'][0]['kind'] = 'wine_fridge'

    error = assert_raises(ArgumentError) { M.migrate(broken, resolved_settings) }
    assert_match(/unknown kind/, error.message)
  end

  def test_empty_legacy_module_array_is_refused
    broken = legacy
    broken['modules'] = []

    error = assert_raises(ArgumentError) { M.migrate(broken, resolved_settings) }
    assert_match(/no modules to migrate/, error.message)
  end

  def test_duplicate_legacy_ids_are_refused
    broken = legacy
    broken['modules'][1]['id'] = broken['modules'][0]['id']

    error = assert_raises(ArgumentError) { M.migrate(broken, resolved_settings) }
    assert_match(/repeats module id/, error.message)
  end

  # --- dispatch ------------------------------------------------------------

  def test_a_v2_recipe_is_not_migratable
    v2 = M.migrate(legacy, resolved_settings)

    refute M.migratable?(v2)
    error = assert_raises(ArgumentError) { M.migrate(v2, resolved_settings) }
    assert_match(/not a legacy Auto v1 recipe/, error.message)
  end

  def test_migratable_recognises_a_real_v1_record
    assert M.migratable?(legacy)
  end

  def test_migrate_accepts_a_json_string
    result = M.migrate(JSON.generate(legacy), resolved_settings)
    assert_equal 2, result['recipe_version']
  end

  # --- provenance (map 10.5 step 6) ----------------------------------------

  def test_scenario_47_original_controls_survive_as_provenance_only
    source = legacy(3000, 7, 'right', 'one_cabinet')
    provenance = M.migrate(source, resolved_settings)['provenance']

    assert_equal 1, provenance['planner_version']
    assert_equal 7, provenance['request_seed']
    assert_equal 'auto_kitchen_v1', provenance['migrated_from']['family']
    assert_equal 'right', provenance['migrated_from']['fridge_side']
    assert_equal source['sink_gap'], provenance['migrated_from']['sink_gap']
  end

  # --- the output is a genuine v2 recipe -----------------------------------

  def test_the_migration_output_satisfies_the_full_v2_contract
    # migrate() runs its result through the stage 2 parser, so reaching this
    # assertion at all means every v2 invariant held.
    result = M.migrate(legacy, resolved_settings)

    assert_equal 'kcs.auto_layout_recipe', result['schema_id']
    assert_equal 2, result['recipe_version']
    assert_equal true, result['coordinate_frame']['transforms_resolved']
    assert_equal false, result['orientation']['builder_must_reapply']
  end

  def test_migrated_widths_consume_the_run_exactly
    source = legacy
    result = M.migrate(source, resolved_settings)
    total = result['modules'].inject(0.0) { |sum, m| sum + m['width_mm'] }

    assert_in_delta result['runs'][0]['clear_length_mm'], total, 0.001
  end

  def test_a_range_of_real_v1_recipes_all_migrate
    [[2000, 1], [2400, 7], [3000, 42], [3600, 99], [4200, 3]].each do |length, seed|
      source = V1.generate(length, seed, 'random', 'random')
      result = M.migrate(source, resolved_settings)

      assert_equal length, result['runs'][0]['clear_length_mm'],
                   "run #{length} seed #{seed} lost its length"
      assert_equal source['modules'].length, result['modules'].length,
                   "run #{length} seed #{seed} lost or gained a module"
    end
  end

  def test_v1_compatibility_generation_refuses_an_unsafe_wet_hot_run
    error = assert_raises(ArgumentError) do
      V1.generate(1999, 1, 'random', 'random')
    end

    assert_match(/SINK_COOKING_SEPARATOR_REQUIRED/, error.message)
  end

  # --- faulty Auto-L corner family ----------------------------------------

  def test_faulty_square_auto_l_is_upgraded_to_the_catalog_blind_corner
    source = faulty_square_l
    before = JSON.generate(source)
    result = M.migrate_faulty_l_corner(source)
    join = result['joins'][0]
    base = join['levels']['base']
    corner = result['modules'].detect { |entry| entry['id'] == base['module_id'] }

    assert_equal 'blind_corner', base['solution']
    assert_equal({ 'A' => 0.0, 'B' => 669.0 }, base['takeoff_mm'])
    assert_equal 619.0, base['corner_body_depth_mm']
    assert_equal 669.0, base['corner_projection_mm']
    assert_equal 50.0, base['corner_clearance_mm']
    # The ME 3002 wall corner is a blind return, so the neighbour clears its
    # finished 389 mm depth rather than a square corner side.
    assert_equal({ 'A' => 0.0, 'B' => 389.0 }, join['levels']['wall']['takeoff_mm'])
    assert_equal ['base', 'blind_corner', 'blind'],
                 [corner['level'], corner['kind'], corner['front']]
    assert_in_delta 1270.0, corner['width_mm'], 0.001
    assert_in_delta 619.0, corner['depth_mm'], 0.001
    refute corner.key?('product_model')
    refute corner.key?('blind_profile')
    refute corner.key?('blind_door_width_mm')
    refute corner.key?('clearance_width_mm')
    assert_equal 'left', corner['handedness']
    marker = result['provenance']['recipe_migrations'].last
    assert_equal M::FAULTY_L_CORNER_MIGRATION, marker['id']
    assert_equal M::FAULTY_L_CORNER_MIGRATION_VERSION, marker['version']
    assert_equal before, JSON.generate(source), 'migration must not mutate the stored source'

    result['runs'].each do |run|
      base_level = run['levels']['base']
      ids = base_level['module_ids_start_to_end']
      width = result['modules'].select { |entry| ids.include?(entry['id']) }
                               .inject(0.0) { |sum, entry| sum + entry['width_mm'] }
      taken = base['takeoff_mm'][run['id']]
      assert_in_delta run['clear_length_mm'] - taken, width, 0.001, run['id']
      refute_nil run['levels']['wall'], "#{run['id']} wall band was not rebuilt"
    end
  end

  def test_faulty_square_auto_l_migration_is_idempotent
    first = M.migrate_faulty_l_corner(faulty_square_l)
    second = M.migrate_faulty_l_corner(first)
    assert_equal JSON.generate(first), JSON.generate(second)
  end

  def test_manual_recovery_migrates_before_applying_the_stale_corner_snapshot
    source = faulty_square_l
    modules = source['modules'].each_with_object({}) { |entry, out| out[entry['id']] = entry }
    manual = source['runs'].map do |run|
      ids = run['levels']['base']['module_ids_start_to_end']
      { 'id' => run['id'], 'modules' => ids.map { |id| modules[id] } }
    end

    result = Planner.reflow_manual(source, manual)
    assert_equal 'blind_corner', result['joins'][0]['levels']['base']['solution']
    assert_equal M::FAULTY_L_CORNER_MIGRATION,
                 result['provenance']['recipe_migrations'].last['id']
  end

  def test_non_auto_catalog_corner_data_is_never_migrated
    card = { 'category' => 'Corner', 'front' => 'door', 'width' => 900 }
    assert_equal card, M.migrate_faulty_l_corner(card)
    refute M.faulty_l_corner?(card)
  end
end

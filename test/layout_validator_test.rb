require 'minitest/autorun'
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/auto_layout_builder'
require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_recipe'
require 'kitchen_crafter/layout_migration'
require 'kitchen_crafter/layout_validator'

# Milestone 0, stage 4: the ValidationReport (map sections 8.5, 10.2, 13).
class LayoutValidatorTest < Minitest::Test
  V = KitchenCrafter::LayoutValidator
  M = KitchenCrafter::LayoutMigration
  V1 = KitchenCrafter::AutoLayoutBuilder
  C = KitchenCrafter::LayoutContract

  def resolved_settings
    { 'style_id' => 'scandi',
      'resolved_dimensions' => { 'carcass_thickness_mm' => 18, 'front_thickness_mm' => 18,
                                 'worktop_thickness_mm' => 38 } }
  end

  # A real migrated v1 kitchen: linear, fridge + sink + storage, no hob.
  def linear_recipe(run_length = 3000, seed = 42)
    M.migrate(V1.generate(run_length, seed, 'left', 'adjacent'), resolved_settings)
  end

  def codes(report, severity = nil)
    items = report['findings']
    items = items.select { |f| f['severity'] == severity } if severity
    items.map { |f| f['code'] }
  end

  def outcome_for(report, rule)
    report['preferences'].detect { |o| o['rule'] == rule }
  end

  def enabled_preference(overrides = {})
    ruleset = C.default_preference_ruleset
    ruleset['enabled'] = true
    overrides.each_pair { |key, value| ruleset[key] = value }
    ruleset
  end

  def sink_cooking_recipe(separator_kind = 'storage', separator_front = 'door')
    recipe = linear_recipe
    separator = recipe['modules'].detect { |entry| entry['id'] == 'A3' }
    separator['kind'] = separator_kind
    separator['front'] = separator_front
    recipe
  end

  # --- report shape (map 10.2) ---------------------------------------------

  def test_report_shape_and_ruleset_attribution
    report = V.validate(linear_recipe)

    assert_equal 'kcs.validation_report', report['schema_id']
    assert_equal 1, report['report_version']
    assert_equal 'nkba_public', report['rulesets']['planning']['id']
    assert_equal 'kcs-1', report['rulesets']['planning']['version']
    assert_equal false, report['rulesets']['preference']['enabled']
    assert report['counts'].key?('error')
    assert_equal true, report['valid']
  end

  def test_a_clean_recipe_produces_no_errors
    report = V.validate(linear_recipe)
    assert_equal 0, report['counts']['error']
    assert_empty codes(report, 'error')
  end

  def test_same_run_sink_and_cooking_with_storage_between_remain_valid
    report = V.validate(sink_cooking_recipe)

    refute_includes codes(report, 'error'), 'SINK_COOKING_SEPARATOR_REQUIRED'
    assert report['valid']
  end

  def test_same_run_sink_and_cooking_direct_adjacency_is_an_error
    recipe = sink_cooking_recipe
    recipe['runs'][0]['levels']['base']['module_ids_start_to_end'] =
      %w[A1 A2 A4 A3 A5]

    report = V.validate(recipe)
    finding = report['findings'].detect do |entry|
      entry['code'] == 'SINK_COOKING_SEPARATOR_REQUIRED'
    end
    refute_nil finding
    assert_equal 'error', finding['severity']
    assert_equal 'A', finding['run_id']
    assert_equal 'A2', finding['sink_module_id']
    assert_equal 'A4', finding['cooking_module_id']
    assert_equal false, report['valid']
  end

  def test_user_switched_sink_cooking_pair_is_a_strong_warning
    recipe = sink_cooking_recipe
    recipe['runs'][0]['levels']['base']['module_ids_start_to_end'] =
      %w[A1 A2 A4 A3 A5]
    recipe['runs'][0]['sink_cooking_separator_waived'] = true

    report = V.validate(recipe)
    refute_includes codes(report, 'error'), 'SINK_COOKING_SEPARATOR_REQUIRED'
    assert_includes codes(report, 'strong_warning'), 'SINK_COOKING_SEPARATOR_REQUIRED'
  end

  def test_filler_open_and_dishwasher_do_not_satisfy_the_separator_rule
    [
      ['filler', 'filler'],
      ['filler', 'open'],
      ['dishwasher', 'built_in_dishwasher_598'],
      # A malformed payload must not smuggle a reserved/appliance front past
      # the separator predicate merely by labelling its kind as storage.
      ['storage', 'filler'],
      ['storage', 'open'],
      ['storage', 'open_shelf'],
      ['storage', 'built_in_dishwasher_598']
    ].each do |kind, front|
      report = V.validate(sink_cooking_recipe(kind, front))

      assert_includes codes(report, 'error'), 'SINK_COOKING_SEPARATOR_REQUIRED',
                      "#{kind}/#{front} was treated as a separator"
      assert_equal false, report['valid']
    end
  end

  def test_sink_and_cooking_on_different_runs_do_not_trigger_the_separator_rule
    recipe = linear_recipe
    cooking = recipe['modules'].detect { |entry| entry['id'] == 'A4' }
    cooking['run_id'] = 'B'
    recipe['runs'][0]['levels']['base']['module_ids_start_to_end'].delete('A4')
    recipe['runs'] << {
      'id' => 'B', 'kind' => 'wall', 'origin_mm' => [0, 2000],
      'direction' => [1, 0], 'room_facing_normal' => [0, -1],
      'clear_length_mm' => 600,
      'levels' => {
        'base' => { 'cabinet_depth_mm' => 619,
                    'module_ids_start_to_end' => ['A4'] }
      }
    }

    report = V.validate(recipe)
    refute_includes codes(report, 'error'), 'SINK_COOKING_SEPARATOR_REQUIRED'
    assert report['valid']
  end

  def test_scenario_34_validation_is_recomputed_not_read_from_the_recipe
    recipe = linear_recipe
    recipe['stale_validation'] = [{ 'severity' => 'error', 'code' => 'NONSENSE' }]

    report = V.validate(recipe)
    refute_includes codes(report), 'NONSENSE'
    assert_equal true, report['valid']
  end

  def test_validate_does_not_mutate_or_stamp_the_recipe
    recipe = linear_recipe
    before = JSON.generate(recipe)
    V.validate(recipe)
    assert_equal before, JSON.generate(recipe)
  end

  def test_unknown_planning_profile_is_refused
    error = assert_raises(ArgumentError) do
      V.validate(linear_recipe, 'planning_profile' => 'astrology')
    end
    assert_match(/Unknown planning profile/, error.message)
  end

  def test_non_object_recipe_is_refused_before_validation_context_is_built
    [nil, [], 'recipe'].each do |recipe|
      error = assert_raises(ArgumentError) do
        V.validate(recipe)
      end
      assert_match(/Auto layout recipe must be a JSON object/, error.message)
    end
  end

  def test_non_object_validation_options_are_refused_instead_of_ignored
    error = assert_raises(ArgumentError) do
      V.validate(linear_recipe, [])
    end
    assert_match(/Validation options must be a JSON object/, error.message)
  end

  # --- migrated legacy findings --------------------------------------------

  def test_scenario_69_migrated_legacy_reports_its_assumptions
    report = V.validate(linear_recipe)

    assert_includes codes(report), 'NO_UPPER_BAND_IN_LEGACY'
    assert_includes codes(report), 'ROOM_BOUNDARY_UNKNOWN'
    assert_includes codes(report), 'COOKING_CENTER_ABSENT'
  end

  def test_a_run_with_no_wall_band_is_an_advisory
    report = V.validate(linear_recipe)
    assert_includes codes(report, 'advisory'), 'NO_WALL_BAND'
  end

  def test_topology_is_derived_and_matches_the_declared_label
    report = V.validate(linear_recipe)

    assert_includes codes(report), 'TOPOLOGY_LABEL_DERIVED'
    refute_includes codes(report), 'DISPLAY_LABEL_MISMATCH'
  end

  def test_a_wrong_display_label_is_reported
    recipe = linear_recipe
    recipe['display_label'] = 'u'

    report = V.validate(recipe)
    assert_includes codes(report, 'advisory'), 'DISPLAY_LABEL_MISMATCH'
  end

  def test_scenario_104_generic_envelopes_make_no_manufacturer_claim
    report = V.validate(linear_recipe)
    assert_includes codes(report, 'advisory'), 'GENERIC_MODEL_ENVELOPE'
  end

  def test_scenario_103_a_superseded_model_is_reported_as_normalized
    recipe = linear_recipe
    sink = recipe['modules'].detect { |m| m['kind'] == 'sink' }
    sink['fixture_model'] = { 'id' => 'quartz_double_926', 'version' => 1 }

    report = V.validate(recipe)
    assert_includes codes(report, 'information'), 'MODEL_ALIAS_NORMALIZED'
  end

  # --- alignment (map 10.6.3) ----------------------------------------------

  def wall_recipe
    recipe = linear_recipe(2400, 7)
    run = recipe['runs'][0]
    base_ids = run['levels']['base']['module_ids_start_to_end']
    first = recipe['modules'].detect { |m| m['id'] == base_ids.first }

    run['levels']['wall'] = {
      'cabinet_depth_mm' => 389, 'mount_height_mm' => 1480,
      'reservations' => [], 'spans_mm' => [[0, first['width_mm']]],
      'module_ids_start_to_end' => ['W1'],
      'alignment' => { 'policy' => 'mirror_base_seams', 'achieved' => 'full',
                       'exceptions' => [] }
    }
    recipe['modules'] << {
      'id' => 'W1', 'run_id' => run['id'], 'level' => 'wall', 'kind' => 'storage',
      'front' => 'door', 'width_mm' => first['width_mm'], 'height_mm' => 600,
      'depth_mm' => 389, 'drawers' => 0, 'shelves' => 2,
      'mirrors_base_module_id' => first['id']
    }
    recipe
  end

  def test_full_alignment_is_information
    report = V.validate(wall_recipe)
    assert_includes codes(report, 'information'), 'ALIGNMENT_FULL'
    refute_includes codes(report), 'NO_WALL_BAND'
  end

  def test_mirror_policy_achieving_none_is_a_strong_warning
    recipe = wall_recipe
    wall = recipe['runs'][0]['levels']['wall']
    wall['module_ids_start_to_end'] = []
    wall['spans_mm'] = []
    wall['alignment']['achieved'] = 'none'
    recipe['modules'].reject! { |m| m['id'] == 'W1' }

    report = V.validate(recipe)
    assert_includes codes(report, 'strong_warning'), 'MIRROR_ALIGNMENT_NONE'
  end

  def test_every_alignment_exception_is_an_advisory
    recipe = wall_recipe
    recipe['runs'][0]['levels']['wall']['alignment']['exceptions'] = [
      { 'code' => 'NO_CATALOG_WIDTH', 'resolution' => 'grouped' },
      { 'code' => 'HOOD_RESERVATION', 'resolution' => 'span_split' }
    ]

    report = V.validate(recipe)
    exceptions = report['findings'].select { |f| f['code'] == 'ALIGNMENT_EXCEPTION' }
    assert_equal 2, exceptions.length
    assert(exceptions.all? { |f| f['severity'] == 'advisory' })
    assert_equal %w[NO_CATALOG_WIDTH HOOD_RESERVATION],
                 exceptions.map { |f| f['exception_code'] }
  end

  # --- catalog width parity (map 10.6.4) -----------------------------------

  def test_scenario_52_the_widths_without_a_wall_counterpart_are_known
    refute C.mirrorable_width?(450)
    assert C.mirrorable_width?(500)
    assert C.mirrorable_width?(600)
    assert_equal [300, 400, 500, 600, 800], C::PREFERRED_BASE_WIDTHS_FOR_MIRRORING
  end

  def test_catalog_and_handedness_predicates_fail_closed_for_bad_metadata
    refute C.mirrorable_width?(nil)
    refute C.mirrorable_width?('not-a-width')
    refute C.mirrorable_width?(Float::NAN)
    refute C.mirrorable_width?(Float::INFINITY)

    refute C.right_handed_placement?([0, Float::NAN], [0, -1])
    refute C.right_handed_placement?([0, 0], [0, -1])
    # A scaled pair has a +1 cross-product but is not an orthonormal
    # placement and would produce a non-unit run transform.
    refute C.right_handed_placement?([2, 0], [0, -0.5])
    assert C.right_handed_placement?([1, 0], [0, -1])
  end

  def test_handedness_assertion_keeps_a_useful_error_for_malformed_direction
    error = assert_raises(ArgumentError) do
      C.assert_right_handed_placement!('A', ['bad'], [0, -1])
    end

    assert_match(/Run A pairs direction \["bad"\]/, error.message)
    assert_match(/unavailable for malformed direction/, error.message)
  end

  def test_smallest_supported_widths_per_level
    assert_equal 300, C.smallest_width_for('base')
    assert_equal 200, C.smallest_width_for('wall')
  end

  # --- U and G (map 5.9.3, 5.10.4) ----------------------------------------

  # A U built directly, since the v1 planner only makes linear runs.
  def u_recipe(back_length = 2400, arm_depth = 619)
    {
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'direction' => [0, 1], 'clear_length_mm' => 2600,
          'levels' => { 'base' => { 'cabinet_depth_mm' => arm_depth,
                                    'module_ids_start_to_end' => [] } } },
        { 'id' => 'B', 'kind' => 'wall', 'direction' => [1, 0],
          'clear_length_mm' => back_length,
          'levels' => { 'base' => { 'cabinet_depth_mm' => 619,
                                    'module_ids_start_to_end' => [] } } },
        { 'id' => 'C', 'kind' => 'wall', 'direction' => [0, 1], 'clear_length_mm' => 2600,
          'levels' => { 'base' => { 'cabinet_depth_mm' => arm_depth,
                                    'module_ids_start_to_end' => [] } } }
      ],
      'joins' => [
        { 'id' => 'C1', 'type' => 'inside_corner', 'run_ids' => %w[A B],
          'run_ends' => { 'A' => 'start', 'B' => 'start' },
          'levels' => { 'base' => { 'takeoff_mm' => { 'A' => 880, 'B' => 880 } } } },
        { 'id' => 'C2', 'type' => 'inside_corner', 'run_ids' => %w[B C],
          'run_ends' => { 'B' => 'end', 'C' => 'start' },
          'levels' => { 'base' => { 'takeoff_mm' => { 'B' => 880, 'C' => 880 } } } }
      ],
      'modules' => [], 'display_label' => 'u', 'name' => 'U test'
    }
  end

  def test_scenario_127_a_u_graph_derives_the_u_label
    report = V.validate(u_recipe(2800))
    assert_includes codes(report), 'TOPOLOGY_LABEL_DERIVED'
    refute_includes codes(report), 'DISPLAY_LABEL_MISMATCH'
  end

  def test_scenario_133_and_134_inner_clearance_against_the_profile
    # 2400 - 619 - 619 = 1162: passes one cook, fails multiple.
    one = V.validate(u_recipe(2400), 'cooks' => 'one')
    refute_includes codes(one), 'U_INNER_CLEARANCE_BELOW_AISLE'

    many = V.validate(u_recipe(2400), 'cooks' => 'multiple')
    assert_includes codes(many, 'strong_warning'), 'U_INNER_CLEARANCE_BELOW_AISLE'
  end

  def test_scenario_134_the_verdict_follows_the_profile_not_the_geometry
    metric = V.validate(u_recipe(2400), 'planning_profile' => 'european_metric',
                                        'cooks' => 'one')
    assert_includes codes(metric, 'strong_warning'), 'U_INNER_CLEARANCE_BELOW_AISLE'
  end

  def test_a_roomy_u_passes_every_aisle_target
    report = V.validate(u_recipe(2800), 'cooks' => 'multiple')
    refute_includes codes(report), 'U_INNER_CLEARANCE_BELOW_AISLE'
  end

  def test_scenario_130_corner_to_corner_run_is_a_strong_warning
    recipe = u_recipe(1800)
    report = V.validate(recipe)

    warning = report['findings'].detect { |f| f['code'] == 'CORNER_TO_CORNER_RUN' }
    refute_nil warning
    assert_equal 'strong_warning', warning['severity']
    assert_in_delta 40.0, warning['usable_mm'], 0.001
  end

  def g_recipe(back_length, peninsula_length)
    recipe = u_recipe(back_length)
    recipe['display_label'] = 'g'
    recipe['runs'] << {
      'id' => 'P', 'kind' => 'peninsula', 'direction' => [1, 0],
      'clear_length_mm' => peninsula_length,
      'levels' => { 'base' => { 'cabinet_depth_mm' => 619,
                                'module_ids_start_to_end' => [] } }
    }
    recipe['joins'] << {
      'id' => 'P1', 'type' => 'peninsula_terminal', 'run_ids' => %w[C P],
      'run_ends' => { 'C' => 'end', 'P' => 'start' },
      'levels' => { 'base' => { 'takeoff_mm' => { 'C' => 0, 'P' => 0 } } }
    }
    recipe
  end

  def test_scenario_145_a_u_plus_peninsula_derives_the_g_label
    report = V.validate(g_recipe(2800, 1200))
    refute_includes codes(report), 'DISPLAY_LABEL_MISMATCH'
  end

  def test_an_unattached_peninsula_does_not_derive_a_g_topology
    recipe = g_recipe(2800, 1200)
    recipe['joins'].delete_if { |join| join['type'].to_s.start_with?('peninsula_') }
    report = V.validate(recipe)

    refute_includes codes(report), 'TOPOLOGY_LABEL_DERIVED'
  end

  def test_scenario_153_a_sealed_g_entry_is_an_error
    # inner clearance 1162, peninsula 900 -> 262 mm gap.
    report = V.validate(g_recipe(2400, 900))

    error = report['findings'].detect { |f| f['code'] == 'G_ENTRY_GAP_BELOW_WALKWAY' }
    refute_nil error
    assert_equal 'error', error['severity']
    assert_in_delta 262.0, error['gap_mm'], 0.001
    assert_equal false, report['valid']
  end

  def test_g_entry_uses_the_two_inside_corner_back_when_the_peninsula_arm_is_listed_first
    recipe = g_recipe(2400, 900)
    by_id = recipe['runs'].each_with_object({}) { |run, memo| memo[run['id']] = run }
    # C is the peninsula-connected arm. Both C and the actual back B have two
    # total joins, but only B carries the two inside-corner joins.
    recipe['runs'] = %w[C A B P].map { |id| by_id[id] }

    error = V.validate(recipe)['findings'].detect do |finding|
      finding['code'] == 'G_ENTRY_GAP_BELOW_WALKWAY'
    end

    refute_nil error
    assert_in_delta 262.0, error['gap_mm'], 0.001
  end

  def test_scenario_153_a_roomy_g_entry_passes
    # 2800 - 1238 = 1562 clearance, minus a 400 peninsula -> 1162 gap.
    report = V.validate(g_recipe(2800, 400))
    refute_includes codes(report), 'G_ENTRY_GAP_BELOW_WALKWAY'
    refute_includes codes(report), 'G_ENTRY_GAP_BELOW_AISLE'
  end

  def test_a_middling_g_entry_is_a_strong_warning
    # 1562 clearance, 600 peninsula -> 962 gap: over 914 walkway, under 1067 aisle.
    report = V.validate(g_recipe(2800, 600))
    assert_includes codes(report, 'strong_warning'), 'G_ENTRY_GAP_BELOW_AISLE'
  end

  # --- preference layer (map 8.5) -----------------------------------------

  def test_scenario_88_the_layer_is_inert_when_disabled
    report = V.validate(linear_recipe)

    assert_empty report['preferences']
    refute_includes codes(report), 'PREFERENCE_MISSED'
  end

  def test_scenario_93_tier2_rules_report_not_evaluated_with_a_reason
    report = V.validate(linear_recipe, 'preference_ruleset' => enabled_preference)

    outcome = outcome_for(report, 'avoid_hot_under_operable_window')
    assert_equal 'not_evaluated', outcome['outcome']
    assert_match(/room graph/, outcome['reason'])
  end

  def test_scenario_94_tier3_sector_rules_are_not_evaluated_without_a_school
    report = V.validate(linear_recipe, 'preference_ruleset' => enabled_preference)

    outcome = outcome_for(report, 'preferred_hot_sectors')
    assert_equal 'not_evaluated', outcome['outcome']
    assert_match(/no feng shui school is selected/, outcome['reason'])
  end

  def test_a_layout_without_a_hot_center_reports_wet_hot_rules_as_not_evaluated
    # Every generated kitchen now carries an oven, so the hot-less case is
    # constructed by demoting it to storage before validation.
    recipe = linear_recipe
    recipe['modules'].each do |m|
      next unless %w[oven hob].include?(m['kind'])

      m['kind'] = 'storage'
      m['front'] = 'drawers'
      m.delete('appliance_model')
    end
    recipe['work_centers']['cooking'] = nil
    report = V.validate(recipe, 'preference_ruleset' => enabled_preference)

    outcome = outcome_for(report, 'min_wet_hot_worktop_interval_mm')
    assert_equal 'not_evaluated', outcome['outcome']
    assert_match(/absent from this layout/, outcome['reason'])
  end

  # A linear run carrying sink and hob, so tier 1 becomes computable.
  def wet_hot_recipe(gap_width)
    recipe = linear_recipe(3000, 42)
    run = recipe['runs'][0]
    modules = [
      { 'id' => 'S1', 'run_id' => 'A', 'level' => 'base', 'kind' => 'sink',
        'front' => 'door', 'width_mm' => 600, 'height_mm' => 880, 'depth_mm' => 619,
        'drawers' => 0, 'shelves' => 1 }
    ]
    module_ids = ['S1']
    if gap_width > 0
      modules << {
        'id' => 'G1', 'run_id' => 'A', 'level' => 'base', 'kind' => 'storage',
        'front' => 'drawers', 'width_mm' => gap_width, 'height_mm' => 880,
        'depth_mm' => 619, 'drawers' => 3, 'shelves' => 1
      }
      module_ids << 'G1'
    end
    modules << {
      'id' => 'H1', 'run_id' => 'A', 'level' => 'base', 'kind' => 'hob',
      'front' => 'door', 'width_mm' => 600, 'height_mm' => 880, 'depth_mm' => 619,
      'drawers' => 0, 'shelves' => 1
    }
    module_ids << 'H1'
    recipe['modules'] = modules
    run['clear_length_mm'] = 1200 + gap_width
    run['levels']['base']['module_ids_start_to_end'] = module_ids
    recipe['work_centers'] = {}
    recipe
  end

  def test_tier1_wet_hot_interval_is_computed_from_the_run
    report = V.validate(wet_hot_recipe(800),
                        'preference_ruleset' => enabled_preference)

    outcome = outcome_for(report, 'min_wet_hot_worktop_interval_mm')
    assert_equal 'satisfied', outcome['outcome']
    assert_in_delta 800.0, outcome['interval_mm'], 0.001
  end

  def test_scenario_96_the_interval_threshold_is_configurable
    tight = wet_hot_recipe(500)

    strict = V.validate(tight, 'preference_ruleset' => enabled_preference)
    assert_equal 'missed', outcome_for(strict, 'min_wet_hot_worktop_interval_mm')['outcome']

    relaxed_rules = C.default_preference_ruleset
    relaxed_rules['enabled'] = true
    relaxed_rules['tier1_run_graph']['min_wet_hot_worktop_interval_mm'] = 450
    relaxed = V.validate(tight, 'preference_ruleset' => relaxed_rules)
    assert_equal 'satisfied', outcome_for(relaxed, 'min_wet_hot_worktop_interval_mm')['outcome']
  end

  def test_scenario_90_same_run_wet_and_hot_is_zero_degrees_and_misses_the_preference
    report = V.validate(wet_hot_recipe(800),
                        'preference_ruleset' => enabled_preference)

    outcome = outcome_for(report, 'preferred_wet_hot_angle_deg')
    assert_equal 'missed', outcome['outcome']
    assert_in_delta 0.0, outcome['angle_deg'], 0.001
  end

  def test_scenario_91_a_hob_on_a_wall_run_satisfies_the_solid_wall_rule
    report = V.validate(wet_hot_recipe(800),
                        'preference_ruleset' => enabled_preference)

    outcome = outcome_for(report, 'prefer_hot_against_solid_wall')
    assert_equal 'satisfied', outcome['outcome']
  end

  def test_scenario_91_a_hob_on_a_peninsula_misses_the_solid_wall_rule
    recipe = wet_hot_recipe(800)
    recipe['runs'][0]['kind'] = 'peninsula'

    report = V.validate(recipe, 'preference_ruleset' => enabled_preference)
    outcome = outcome_for(report, 'prefer_hot_against_solid_wall')
    assert_equal 'missed', outcome['outcome']
  end

  def test_a_missed_preference_remains_advisory_beside_the_hard_separator_error
    report = V.validate(wet_hot_recipe(0),
                        'preference_ruleset' => enabled_preference)

    misses = report['findings'].select { |f| f['code'] == 'PREFERENCE_MISSED' }
    refute_empty misses
    assert(misses.all? { |f| f['severity'] == 'advisory' })
    assert_includes codes(report, 'error'), 'SINK_COOKING_SEPARATOR_REQUIRED'
  end

  def test_scenario_95_an_error_ceiling_is_clamped_to_strong_warning
    ruleset = enabled_preference('enforcement_ceiling' => 'error')
    report = V.validate(wet_hot_recipe(500), 'preference_ruleset' => ruleset)

    misses = report['findings'].select { |f| f['code'] == 'PREFERENCE_MISSED' }
    refute_empty misses
    assert(misses.all? { |f| f['severity'] == 'strong_warning' })
    assert_equal 0, report['counts']['error']
  end

  def test_adjacent_wet_and_hot_misses_the_adjacency_rule
    report = V.validate(wet_hot_recipe(0),
                        'preference_ruleset' => enabled_preference)

    outcome = outcome_for(report, 'avoid_wet_hot_same_run_adjacent')
    assert_equal 'missed', outcome['outcome']
    assert_includes codes(report, 'error'), 'SINK_COOKING_SEPARATOR_REQUIRED'
  end

  def test_every_preference_outcome_uses_a_known_vocabulary
    report = V.validate(wet_hot_recipe(800),
                        'preference_ruleset' => enabled_preference)

    refute_empty report['preferences']
    report['preferences'].each do |outcome|
      assert_includes C::PREFERENCE_RULE_OUTCOMES, outcome['outcome']
    end
  end

  def test_every_finding_uses_a_known_severity
    report = V.validate(g_recipe(2400, 900),
                        'preference_ruleset' => enabled_preference)

    report['findings'].each do |item|
      assert_includes C::SEVERITIES, item['severity'], item.inspect
    end
  end
end

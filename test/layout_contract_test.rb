require 'minitest/autorun'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/layout_contract'

# Milestone 0, stage 1: the frozen vocabularies and pure derivations.
# Scenario numbers refer to AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md section 15.
class LayoutContractTest < Minitest::Test
  C = KitchenCrafter::LayoutContract

  # --- vocabularies (map 10.7) ---------------------------------------------

  def test_scenario_97_unknown_kind_and_front_are_refused
    assert_raises(ArgumentError) { C.assert_kind!('sideboard') }
    assert_raises(ArgumentError) { C.assert_front!('shoji') }
    refute C.kind?('sideboard')
    refute C.front?('shoji')
  end

  def test_scenario_98_hob_is_base_only_and_hood_is_wall_only
    assert_equal 'base', C.assert_module_level!('hob', 'base')
    assert_raises(ArgumentError) { C.assert_module_level!('hob', 'wall') }

    assert_equal 'wall', C.assert_module_level!('hood', 'wall')
    assert_raises(ArgumentError) { C.assert_module_level!('hood', 'base') }
  end

  def test_worktop_is_root_owned_and_never_occupies_a_run_level
    assert C.root_owned_kind?('worktop')
    refute C.root_owned_kind?('storage')
    error = assert_raises(ArgumentError) { C.assert_module_level!('worktop', 'base') }
    assert_match(/owned by the layout root/, error.message)
  end

  def test_every_kind_has_a_declared_level_list
    C::KINDS.each do |kind|
      refute_nil C::LEVELS_BY_KIND[kind], "#{kind} has no declared levels"
    end
    assert_equal C::KINDS.sort, C::LEVELS_BY_KIND.keys.sort
  end

  def test_declared_levels_are_all_valid_module_levels
    C::LEVELS_BY_KIND.each_pair do |kind, levels|
      levels.each do |level|
        assert C.module_level?(level), "#{kind} declares unknown level #{level}"
      end
    end
  end

  def test_tall_modules_live_in_the_base_band_not_a_band_of_their_own
    assert_equal 'base', C.band_for_module_level('tall')
    assert_equal 'base', C.band_for_module_level('base')
    assert_equal 'wall', C.band_for_module_level('wall')
    assert_equal %w[base wall], C::RUN_LEVELS
    assert_equal %w[base wall], C.tall_occupies_levels
  end

  def test_front_vocabulary_excludes_brand_names_and_the_absent_panel_front
    C::FRONTS.each do |front|
      refute_match(/westinghouse/i, front, 'brand name leaked into the front vocabulary')
    end
    refute_includes C::FRONTS, 'panel',
                    'panel is an add_shaped_part part kind, not a cabinet front'
    assert_includes C::FRONTS, 'plinth_panel'
    assert_includes C::FRONTS, 'freestanding_fridge_836'
    assert_includes C::FRONTS, 'freestanding_fridge_top_freezer_700'
    assert_includes C::FRONTS, 'freestanding_cooker_600'
    assert_includes C::FRONTS, 'freestanding_washing_machine_600'
    assert_includes C::FRONTS, 'wall_mounted_hood_598'
    assert_includes C::FRONTS, 'pantry_pullout'
    assert_includes C::KINDS, 'laundry'
    assert_equal %w[base], C::LEVELS_BY_KIND['laundry']
    assert_equal [8, 6, 20.0],
                 [C::MAX_CABINET_DRAWERS, C::MAX_CABINET_SHELVES,
                  C::MIN_DRAWER_FRONT_HEIGHT_MM]
  end

  def test_sink_cooking_separator_requires_a_closed_storage_front
    qualifying = {
      'level' => 'base', 'kind' => 'storage', 'front' => 'drawers'
    }
    assert C.sink_cooking_separator_module?(qualifying)
    assert C.sink_cooking_separator_module?(qualifying.merge('front' => 'display'))

    %w[filler open open_shelf built_in_dishwasher_598 oven_housing].each do |front|
      refute C.sink_cooking_separator_module?(qualifying.merge('front' => front)),
             "#{front} must not count as a real cabinet separator"
    end
    refute C.sink_cooking_separator_module?(qualifying.merge(
      'front' => 'door', 'cooktop_model' => { 'id' => 'hob' }
    ))
  end

  def test_structural_fronts_keep_their_kind_and_level_contracts
    assert C.assert_front_compatibility!('blind', 'blind_corner', 'base', 'B1')
    assert C.assert_front_compatibility!('pantry', 'storage', 'tall', 'P1')
    assert_raises(ArgumentError) do
      C.assert_front_compatibility!('blind', 'storage', 'base', 'B2')
    end
    assert_raises(ArgumentError) do
      C.assert_front_compatibility!('door', 'blind_corner', 'base', 'B3')
    end
    assert_raises(ArgumentError) do
      C.assert_front_compatibility!('pantry', 'pantry', 'base', 'P2')
    end
    assert C.assert_front_compatibility!('filler', 'filler', 'wall', 'F1')
    assert C.assert_front_compatibility!('open', 'filler', 'base', 'F2')
    assert C.assert_front_compatibility!('plinth_panel', 'plinth', 'base', 'K1')
    assert C.assert_front_compatibility!('open_shelf', 'storage', 'wall', 'S1')
    assert C.assert_front_compatibility!('open_shelf', 'open_shelf', 'wall', 'S2')
    assert_raises(ArgumentError) do
      C.assert_front_compatibility!('door', 'filler', 'base', 'F3')
    end
    assert_raises(ArgumentError) do
      C.assert_front_compatibility!('open', 'storage', 'base', 'F4')
    end
    assert_raises(ArgumentError) do
      C.assert_front_compatibility!('door', 'plinth', 'base', 'K2')
    end
    assert_raises(ArgumentError) do
      C.assert_front_compatibility!('plinth_panel', 'storage', 'base', 'K3')
    end
    assert_raises(ArgumentError) do
      C.assert_front_compatibility!('door', 'open_shelf', 'wall', 'S3')
    end
    assert_raises(ArgumentError) do
      C.assert_front_compatibility!('open_shelf', 'pantry', 'wall', 'S4')
    end
  end

  def test_top_freezer_700_contract_is_a_fixed_700_mm_main_fridge
    spec = C.fridge_model_spec('top_freezer_700')
    assert_equal 'freestanding_fridge_top_freezer_700', spec['front']
    # The appliance is 700 mm; the planning width it reserves is that plus a
    # ventilation gap on each side, so it can never abut a cabinet.
    assert_equal 700, spec['appliance_width_mm']
    assert_equal 50, spec['air_gap_mm']
    assert_equal [800, 1845, 725],
                 %w[width_mm height_mm depth_mm].map { |key| spec[key] }
    assert_equal 800, spec['module_width_mm']
    assert spec['fixed']
  end

  def test_both_freestanding_fridges_reserve_a_ventilation_gap_each_side
    C::FRIDGE_MODEL_SPECS.each_value do |spec|
      next unless spec['fixed']

      assert_equal spec['appliance_width_mm'] + 2 * C::FRIDGE_AIR_GAP_MM,
                   spec['width_mm'],
                   "#{spec['id']} must reserve an air gap on each side"
      assert_equal spec['width_mm'], spec['module_width_mm']
    end
  end

  def test_scenario_101_adding_a_kind_does_not_invalidate_existing_values
    extended = C::KINDS + %w[appliance_garage]
    assert_equal C::KINDS, extended[0, C::KINDS.length]
    assert C.kind?('storage')
  end

  # --- openings (map 9.4.2) ------------------------------------------------

  # Dimensions from the map's section 10.3 example.
  WORKTOP_TOP = 918.0
  BAND_BOTTOM = 1480.0
  BAND_TOP = 2080.0

  def obstacle(sill, head)
    C.opening_obstacle_class(sill, head, WORKTOP_TOP, BAND_BOTTOM, BAND_TOP)
  end

  def test_scenario_116_typical_window_is_an_upper_blocker
    assert_equal 'upper_blocker', obstacle(1000, 2100)
  end

  def test_scenario_117_full_height_window_is_a_hard_blocker
    assert_equal 'hard_blocker', obstacle(0, 2100)
  end

  def test_scenario_118_entry_door_is_a_hard_blocker
    assert_equal 'hard_blocker', obstacle(0, 2040)
  end

  def test_scenario_119_low_vent_is_a_base_blocker_only
    assert_equal 'base_blocker', obstacle(300, 700)
  end

  def test_high_pass_through_is_an_upper_blocker
    assert_equal 'upper_blocker', obstacle(1100, 2000)
  end

  def test_opening_entirely_between_the_bands_reserves_nothing
    assert_nil obstacle(1000, 1400)
  end

  # A clerestory window sits entirely above the wall cabinets. Its head is above
  # the band bottom, so the band-bottom test alone would wrongly reserve the
  # whole wall band; the sill-below-band-top term is what excludes it.
  def test_a_clerestory_above_the_wall_band_reserves_nothing
    assert_nil obstacle(2200, 2600)
  end

  def test_an_opening_reaching_into_the_band_from_above_is_an_upper_blocker
    assert_equal 'upper_blocker', obstacle(2000, 2600)
  end

  def test_scenario_120_unknown_sill_or_head_defaults_to_hard_blocker
    assert_equal 'hard_blocker',
                 C.opening_obstacle_class_with_unknowns(nil, 2100, WORKTOP_TOP,
                                                        BAND_BOTTOM, BAND_TOP)
    assert_equal 'hard_blocker',
                 C.opening_obstacle_class_with_unknowns(1000, nil, WORKTOP_TOP,
                                                        BAND_BOTTOM, BAND_TOP)
  end

  def test_inverted_opening_is_refused
    assert_raises(ArgumentError) { obstacle(2100, 1000) }
  end

  def test_opening_geometry_rejects_negative_and_non_finite_heights
    assert_raises(ArgumentError) { obstacle(-1, 1000) }
    assert_raises(ArgumentError) { obstacle(0, Float::INFINITY) }
    assert_raises(ArgumentError) do
      C.required_number({ 'height_mm' => Float::INFINITY }, 'height_mm')
    end
  end

  def test_scenario_124_and_125_only_into_room_swings_sweep_floor
    assert C.swing_sweeps_floor?('into_room')
    refute C.swing_sweeps_floor?('out_of_room')
    refute C.swing_sweeps_floor?('sliding')
    refute C.swing_sweeps_floor?('folding')
  end

  # --- wall mounting (map 10.6.5) ------------------------------------------

  DIMS = {
    'base_height_mm' => 880,
    'tall_height_mm' => 2080,
    'worktop_thickness_mm' => 38,
    'wall_cabinet_height_mm' => 600,
    'wall_mount_clearance_above_worktop_mm' => 500,
    'min_wall_mount_clearance_above_worktop_mm' => 500
  }.freeze

  def test_scenario_62_tall_unit_top_derivation_and_clearance
    mount = C.resolve_wall_mount_height('tall_unit_top', DIMS)
    assert_in_delta 1480.0, mount, 0.001
    assert_in_delta 918.0, C.worktop_top(DIMS), 0.001
    assert_in_delta 562.0, C.wall_mount_clearance(DIMS, mount), 0.001
    assert_operator C.wall_mount_clearance(DIMS, mount), :>=,
                    DIMS['min_wall_mount_clearance_above_worktop_mm']
  end

  def test_fixed_clearance_derivation
    assert_in_delta 1418.0, C.resolve_wall_mount_height('fixed_clearance', DIMS), 0.001
  end

  def test_scenario_63_ceiling_offset_is_refused_when_ceiling_is_unknown
    error = assert_raises(ArgumentError) do
      C.resolve_wall_mount_height('ceiling_offset', DIMS)
    end
    assert_match(/refused, not guessed/, error.message)

    known = DIMS.merge('ceiling_height_mm' => 2400, 'ceiling_offset_mm' => 100)
    assert_in_delta 1700.0, C.resolve_wall_mount_height('ceiling_offset', known), 0.001
  end

  def test_unknown_wall_top_alignment_is_refused
    assert_raises(ArgumentError) { C.resolve_wall_mount_height('eyeball', DIMS) }
  end

  # --- double takeoff (map 5.9.2) ------------------------------------------

  SMALLEST_BASE = 300
  SMALLEST_WALL = 200

  def test_scenario_128_usable_length_is_clear_length_minus_both_takeoffs
    assert_in_delta 0.0, C.usable_run_length(1760, 880, 880), 0.001
    assert_in_delta 640.0, C.usable_run_length(2400, 880, 880), 0.001
  end

  def test_scenario_129_overlapping_corners_are_refused
    severity, code, usable = C.double_takeoff_verdict(1700, 880, 880, SMALLEST_BASE)
    assert_equal 'error', severity
    assert_equal 'CORNER_TAKEOFF_COLLISION', code
    assert_in_delta(-60.0, usable, 0.001)
  end

  def test_scenario_130_corner_to_corner_run_is_a_strong_warning
    severity, code, usable = C.double_takeoff_verdict(1800, 880, 880, SMALLEST_BASE)
    assert_equal 'strong_warning', severity
    assert_equal 'CORNER_TO_CORNER_RUN', code
    assert_in_delta 40.0, usable, 0.001
  end

  def test_scenario_131_ordinary_residual_passes
    severity, code, usable = C.double_takeoff_verdict(2400, 880, 880, SMALLEST_BASE)
    assert_nil severity
    assert_nil code
    assert_in_delta 640.0, usable, 0.001
  end

  def test_scenario_132_levels_reach_verdicts_independently
    base = C.double_takeoff_verdict(1500, 880, 880, SMALLEST_BASE)
    wall = C.double_takeoff_verdict(1500, 680, 680, SMALLEST_WALL)

    assert_equal 'error', base[0]
    assert_equal 'CORNER_TAKEOFF_COLLISION', base[1]

    assert_equal 'strong_warning', wall[0], 'a 140 mm residual is filler-only, not storage'
    assert_in_delta 140.0, wall[2], 0.001
  end

  # --- U clearance and G entry (map 5.9.3, 5.10.4) -------------------------

  ONE_COOK = 1067
  MULTI_COOK = 1219
  ACCESSIBLE = 1524
  WALKWAY = 914

  def test_scenario_133_inner_clearance_is_between_frontages_not_walls
    assert_in_delta 1162.0, C.inner_clearance(2400, 619, 619), 0.001
    assert_in_delta 1362.0, C.inner_clearance(2600, 619, 619), 0.001
    assert_in_delta 1562.0, C.inner_clearance(2800, 619, 619), 0.001
  end

  def test_scenario_134_the_same_clearance_passes_one_profile_and_fails_another
    clearance = C.inner_clearance(2400, 619, 619)
    assert_operator clearance, :>=, ONE_COOK
    assert_operator clearance, :<, MULTI_COOK
    assert_operator clearance, :<, ACCESSIBLE
  end

  def test_scenario_153_entry_gap_thresholds
    tight = C.entry_gap(C.inner_clearance(2400, 619, 619), 900)
    assert_in_delta 262.0, tight, 0.001
    assert_equal 'error', C.entry_gap_severity(tight, WALKWAY, ONE_COOK)

    roomy = C.entry_gap(2400, 1200)
    assert_in_delta 1200.0, roomy, 0.001
    assert_nil C.entry_gap_severity(roomy, WALKWAY, ONE_COOK)

    middling = C.entry_gap(2000, 1000)
    assert_equal 'strong_warning', C.entry_gap_severity(middling, WALKWAY, ONE_COOK)
  end

  # --- model registry (map 10.8) -------------------------------------------

  def test_scenario_102_unknown_model_is_refused_not_defaulted
    assert_nil C.resolve_model('generic_fridge_9000')
    error = assert_raises(ArgumentError) { C.assert_model!('generic_fridge_9000') }
    assert_match(/not a registered ID or alias/, error.message)
  end

  def test_scenario_103_superseded_id_normalizes_through_an_alias
    entry = C.assert_model!('quartz_double_926')
    assert_equal 'quartz_double_760', entry['id']
    assert C.model_alias?('quartz_double_926')
    refute C.model_alias?('quartz_double_760')
  end

  def test_scenario_104_generic_provenance_supports_no_clearance_claim
    refute C.clearance_claim_allowed?(C.assert_model!('apron_ceramic'))
    manufactured = { 'id' => 'x', 'provenance' => 'manufacturer' }
    assert C.clearance_claim_allowed?(manufactured)
  end

  def test_integrated_fridge_and_oven_models_publish_builder_host_envelopes
    fridge = C.assert_model!('integrated_fridge_freezer_540')
    fridge_requirement = fridge['cabinet_requirement_mm']
    assert_equal 600, fridge_requirement['required_width']
    assert_equal 4, fridge_requirement['width_tolerance']
    assert_equal 2080, fridge_requirement['min_height']
    assert_equal 619, fridge_requirement['min_depth']
    assert_equal 600, fridge_requirement['frame_depth']
    assert_equal 1856, fridge_requirement['min_cavity_height']
    assert_equal 20, fridge_requirement['support_shelf_height']
    assert_equal 540, fridge['appliance_envelope_mm']['width']
    assert_equal 2, fridge_requirement['min_side_clearance']
    assert_equal 65, fridge_requirement['min_vented_plinth_height']
    assert_equal 551, fridge_requirement['min_ventilated_shelf_width']

    oven_requirement =
      C.assert_model!('generic_oven_600')['cabinet_requirement_mm']
    assert_equal 600, oven_requirement['required_width']
    assert_equal 4, oven_requirement['width_tolerance']
    assert_equal 570, oven_requirement['frame_depth']
    assert_equal 557, oven_requirement['min_clear_width']
    assert_equal 595, oven_requirement['base_face_height']
    assert_equal 599, oven_requirement['tall_cavity_height']

    gas_requirement =
      C.assert_model!('generic_gas_hob_600')['cabinet_requirement_mm']
    assert_equal 555, gas_requirement['min_clear_width']
    assert_equal 0.5, gas_requirement['clear_width_tolerance']
    assert_equal 55, gas_requirement['mounting_plane_height']
  end

  # Height can grow above the appliance, but width cannot: without adapter
  # rails the 563 mm housing mounts only in the 564 mm cavity of a 600 mm case.
  def test_integrated_hood_models_require_exact_width_and_no_fixed_height
    low = C.assert_model!('generic_hood_wall_low')
    high = C.assert_model!('generic_hood_wall_high')

    assert_equal 'hood', low['role']
    assert_equal 'hood', high['role']
    [low, high].each do |model|
      requirement = model['cabinet_requirement_mm']
      assert_nil requirement['required_height'],
                 'a recessed hood must not pin its host to one height'
      assert_equal 600, requirement['required_width']
      assert_equal 260, requirement['min_height']
      assert_equal 600, requirement['min_width']
      assert_equal 0.5, requirement['width_tolerance']
      assert_equal 389, requirement['min_depth']
      assert_equal 563, requirement['min_clear_width']
      assert_equal 358, requirement['frame_depth']
      assert_equal 346, requirement['min_clear_depth']
      assert_equal 233, requirement['body_height_before_top_panel']
    end
    assert_equal %w[electrical ventilation], low['services']
  end

  def test_exterior_wall_hood_model_separates_product_and_planning_envelopes
    model = C.assert_model!('generic_wall_mounted_hood_598')

    assert_equal 'hood', model['role']
    assert_equal({
                   'width' => 598, 'depth' => 471,
                   'height_min_exhaust' => 630,
                   'height_min_recirculation' => 715,
                   'height_max' => 995
                 }, model['appliance_envelope_mm'])
    assert_equal({ 'width' => 600 }, model['planning_slot_mm'])
    assert_equal({ 'width' => 167, 'depth' => 169 },
                 model['chimney_envelope_mm'])
    assert_equal({ 'electric' => 500, 'gas' => 650 },
                 model['minimum_hob_clearance_mm'])
    assert_equal %w[electrical ventilation], model['services']
    assert C.clearance_claim_allowed?(model)
  end

  def test_dishwasher_model_carries_exact_product_and_opening_envelopes
    model = C.assert_model!('generic_dishwasher_598')

    assert_equal 'dishwasher', model['role']
    assert_equal({ 'width' => 598, 'height' => 815, 'depth' => 550 },
                 model['appliance_envelope_mm'])
    assert_equal({ 'width' => 600, 'height' => 820, 'depth' => 580 },
                 model['installation_opening_mm'])
    requirement = model['cabinet_requirement_mm']
    assert_equal 600, requirement['required_width']
    assert_equal 820, requirement['min_height']
    assert_equal 599, requirement['min_depth']
    assert_equal 580, requirement['frame_depth']
    assert_equal 0.5, requirement['frame_depth_tolerance']
    assert_equal %w[electrical water_supply drainage], model['services']
    assert C.clearance_claim_allowed?(model)
    assert_includes C::FRONTS, 'built_in_dishwasher_598'
  end

  def test_waste_models_carry_exact_organizer_envelopes_and_host_rules
    pullout = C.assert_model!('generic_waste_sorting_40l')
    under_sink = C.assert_model!('generic_under_sink_waste_20l')

    assert_equal 'waste', pullout['role']
    assert_equal({ 'width' => 547, 'height' => 326, 'depth' => 447 },
                 pullout['organizer_envelope_mm'])
    assert_equal [40, 4], [pullout['capacity_l'], pullout['bin_count']]
    assert_equal({ 'width' => 265, 'height' => 326, 'depth' => 450 },
                 under_sink['organizer_envelope_mm'])
    assert_equal [20, 2, 100],
                 [under_sink['capacity_l'], under_sink['bin_count'],
                  under_sink['rear_service_clearance_mm']]
    [pullout, under_sink].each do |model|
      requirement = model['cabinet_requirement_mm']
      assert_equal 600, requirement['required_width']
      assert_equal 597, requirement['min_depth']
      assert_equal 0.5, requirement['width_tolerance']
      assert C.clearance_claim_allowed?(model)
    end
    assert_equal 650, pullout['cabinet_requirement_mm']['min_height']
    assert_equal 484, pullout['cabinet_requirement_mm']['min_clear_depth']
    assert_equal 549, pullout['cabinet_requirement_mm']['min_clear_width']
    assert_equal 710, under_sink['cabinet_requirement_mm']['min_height']
    assert_equal 630, under_sink['cabinet_requirement_mm']['min_body_height']
    assert_equal 562, under_sink['cabinet_requirement_mm']['min_clear_depth']
    [pullout, under_sink].each do |model|
      assert_equal 0.5,
                   model['cabinet_requirement_mm']['clear_depth_tolerance']
    end
    assert_includes C::FRONTS, 'pullout_waste_sorting_600'
    assert_includes C::FRONTS, 'under_sink_waste_sorting_600'
  end

  def test_combi_microwave_model_carries_the_fixed_envelope_and_installation_niche
    model = C.assert_model!('built_in_combi_microwave_595')

    assert_equal 'oven', model['role']
    refute model.key?('manufacturer')
    refute model.key?('product_line')
    refute model.key?('article_number')
    refute model.key?('retailer_sku')
    assert_equal({ 'width' => 595, 'height' => 455, 'depth' => 568 },
                 model['appliance_envelope_mm'])
    opening = model['installation_opening_mm']
    assert_equal 560, opening['width_min']
    assert_equal 568, opening['width_max']
    assert_equal 450, opening['height']
    assert_equal 445, opening['linked_reference_drawing_height']
    assert_equal 550, opening['depth_min']
    requirement = model['cabinet_requirement_mm']
    assert_equal 600, requirement['required_width']
    assert_equal 569, requirement['min_depth']
    assert_equal 570, requirement['frame_depth']
    assert_equal 560, requirement['min_clear_width']
    assert_equal 455, requirement['base_face_height']
    assert_equal 450, requirement['tall_clear_height']
    assert_equal %w[electrical ventilation], model['services']
    refute C.clearance_claim_allowed?(model)

    legacy = C.assert_model!('generic_combi_microwave_595')
    assert_same model, legacy
    assert_equal 'built_in_combi_microwave_595', legacy['id']
  end

  def test_scenario_105_registry_ids_carry_no_brand_names
    C::MODEL_REGISTRY.each_pair do |id, entry|
      refute_match(/westinghouse/i, id)
      assert_includes C::MODEL_PROVENANCE, entry['provenance']
    end
  end

  # --- pick tolerances (map 9.3.3) -----------------------------------------

  def test_defaults_are_within_their_own_bounds
    defaults = C.default_pick_tolerances
    C::PICK_TOLERANCE_BOUNDS.each_pair do |key, bounds|
      default, minimum, maximum = bounds
      assert_equal default, defaults[key]
      assert_operator default, :>=, minimum
      assert_operator default, :<=, maximum
    end
    assert_equal C::PICK_TOLERANCE_RECORD_ID, defaults['record_id']
  end

  def test_normalize_fills_defaults_and_keeps_overrides
    result = C.normalize_pick_tolerances('endpoint_weld_mm' => 10)
    assert_in_delta 10.0, result['endpoint_weld_mm'], 0.001
    assert_in_delta 150.0, result['endpoint_confirm_mm'], 0.001
  end

  def test_out_of_range_tolerance_is_refused
    error = assert_raises(ArgumentError) do
      C.normalize_pick_tolerances('endpoint_weld_mm' => 5000)
    end
    assert_match(/endpoint_weld_mm/, error.message)
  end

  def test_confirm_band_must_sit_above_the_weld_band
    error = assert_raises(ArgumentError) do
      C.normalize_pick_tolerances('endpoint_weld_mm' => 100, 'endpoint_confirm_mm' => 50)
    end
    assert_match(/at least endpoint_weld_mm/, error.message)
  end

  def test_non_square_limit_must_not_undercut_the_square_tolerance
    assert_raises(ArgumentError) do
      C.normalize_pick_tolerances('corner_square_tolerance_deg' => 5,
                                  'non_square_corner_limit_deg' => 1)
    end
  end

  def test_non_numeric_tolerance_is_refused
    assert_raises(ArgumentError) { C.normalize_pick_tolerances('endpoint_weld_mm' => 'wide') }
  end

  # --- preference ruleset (map 8.5) ----------------------------------------

  def test_scenario_88_preference_layer_ships_disabled
    ruleset = C.default_preference_ruleset
    assert_equal false, ruleset['enabled']
    assert_equal 'advisory', ruleset['enforcement_ceiling']
    assert_equal 'unspecified', ruleset['school']
  end

  def test_scenario_94_sector_lists_ship_empty
    tier3 = C.default_preference_ruleset['tier3_declared_only']
    assert_empty tier3['preferred_hot_sectors']
    assert_empty tier3['avoided_hot_sectors']
    assert_equal 'unknown', tier3['north_vector']
  end

  def test_scenario_95_no_preference_rule_can_reach_error
    assert_equal 'strong_warning', C.clamp_preference_severity('error')
    assert_equal 'advisory', C.clamp_preference_severity('advisory')
    assert_raises(ArgumentError) { C.clamp_preference_severity('fatal') }
  end

  def test_scenario_96_the_wet_hot_interval_is_configurable_not_compiled_in
    ruleset = C.default_preference_ruleset
    assert_equal 600, ruleset['tier1_run_graph']['min_wet_hot_worktop_interval_mm']

    ruleset['tier1_run_graph']['min_wet_hot_worktop_interval_mm'] = 450
    assert_equal 450, ruleset['tier1_run_graph']['min_wet_hot_worktop_interval_mm']
    assert_equal 600,
                 C.default_preference_ruleset['tier1_run_graph']['min_wet_hot_worktop_interval_mm'],
                 'the frozen default must not be mutated by a caller edit'
  end

  # --- structural guarantees -----------------------------------------------

  def test_vocabularies_are_frozen
    [C::KINDS, C::FRONTS, C::RUN_KINDS, C::JOIN_TYPES, C::SEVERITIES,
     C::ALIGNMENT_POLICIES, C::ALIGNMENT_EXCEPTION_CODES,
     C::OPENING_KINDS, C::OBSTACLE_CLASSES].each do |vocabulary|
      assert vocabulary.frozen?, "#{vocabulary.inspect} must be frozen"
    end
  end

  def test_alignment_and_join_vocabularies_match_the_map
    assert_equal %w[mirror_base_seams align_where_possible independent],
                 C::ALIGNMENT_POLICIES
    assert_equal %w[full partial none], C::ALIGNMENT_ACHIEVED
    assert_equal %w[inside_corner peninsula_terminal peninsula_tee], C::JOIN_TYPES
    assert_equal 6, C::ALIGNMENT_EXCEPTION_CODES.length
  end

  def test_audit_sources_include_the_picked_geometry_kinds
    assert_includes C::AUDIT_SOURCES, 'picked_edge'
    assert_includes C::AUDIT_SOURCES, 'derived_from_picks'
  end

  def test_schema_identity
    assert_equal 'kcs.auto_layout_recipe', C::SCHEMA_ID
    assert_equal 2, C::RECIPE_VERSION
  end
end

require 'minitest/autorun'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_openings'

# Milestone 0, stage 5: opening records and band blocking (map section 9.4).
class LayoutOpeningsTest < Minitest::Test
  O = KitchenCrafter::LayoutOpenings

  DIMS = {
    'base_height_mm' => 880, 'worktop_thickness_mm' => 38,
    'wall_cabinet_height_mm' => 600
  }.freeze

  MOUNT = 1480.0

  def opening(overrides = {})
    { 'id' => 'W1', 'kind' => 'window', 'run_id' => 'A',
      'start_mm' => 1280, 'end_mm' => 1880,
      'sill_height_mm' => 1000, 'head_height_mm' => 2100 }.merge(overrides)
  end

  def wall_run(overrides = {})
    { 'id' => 'A', 'clear_length_mm' => 3080,
      'levels' => { 'base' => { 'cabinet_depth_mm' => 619 },
                    'wall' => { 'mount_height_mm' => MOUNT } } }.merge(overrides)
  end

  def classify(overrides = {})
    O.classify(O.normalize_opening(opening(overrides), 0), DIMS, MOUNT)
  end

  # --- band blocking (map 9.4.2) -------------------------------------------

  def test_scenario_116_typical_window_is_an_upper_blocker
    assert_equal 'upper_blocker', classify
  end

  def test_scenario_117_full_height_window_is_a_hard_blocker
    assert_equal 'hard_blocker', classify('sill_height_mm' => 0)
  end

  def test_scenario_118_entry_door_is_a_hard_blocker
    assert_equal 'hard_blocker',
                 classify('kind' => 'door', 'sill_height_mm' => 0, 'head_height_mm' => 2040)
  end

  def test_scenario_119_low_vent_is_a_base_blocker
    assert_equal 'base_blocker',
                 classify('sill_height_mm' => 300, 'head_height_mm' => 700)
  end

  def test_high_pass_through_is_an_upper_blocker
    assert_equal 'upper_blocker',
                 classify('kind' => 'pass_through', 'sill_height_mm' => 1100,
                          'head_height_mm' => 2000)
  end

  # A clerestory sits entirely above the wall cabinets and blocks nothing. The
  # head-above-band-bottom test alone would wrongly reserve the whole band.
  def test_a_clerestory_above_the_wall_band_reserves_nothing
    assert_nil classify('sill_height_mm' => 2200, 'head_height_mm' => 2600)

    openings = O.normalize([opening('sill_height_mm' => 2200, 'head_height_mm' => 2600)])
    assert_empty O.reservations_for_run(openings, wall_run, DIMS)
  end

  def test_scenario_120_unknown_sill_or_head_defaults_to_hard_blocker
    assert_equal 'hard_blocker', classify('sill_height_mm' => nil)
    assert_equal 'hard_blocker', classify('head_height_mm' => nil)
  end

  def test_band_helpers_agree_with_the_classification
    assert O.blocks_wall_band?('upper_blocker')
    assert O.blocks_wall_band?('hard_blocker')
    refute O.blocks_wall_band?('base_blocker')

    assert O.blocks_base_band?('base_blocker')
    assert O.blocks_base_band?('hard_blocker')
    refute O.blocks_base_band?('upper_blocker')
  end

  def test_a_run_without_a_wall_band_classifies_base_blocking_only
    entry = O.normalize_opening(opening, 0)
    assert_nil O.classify(entry, DIMS, nil)

    low = O.normalize_opening(opening('sill_height_mm' => 300, 'head_height_mm' => 700), 0)
    assert_equal 'base_blocker', O.classify(low, DIMS, nil)
  end

  # --- reservations for phase 5 --------------------------------------------

  def test_scenario_55_a_window_reserves_the_wall_band_only
    openings = O.normalize([opening])
    reservations = O.reservations_for_run(openings, wall_run, DIMS)

    assert_equal 1, reservations.length
    assert_equal 'OPENING', reservations[0]['code']
    assert_equal [1280.0, 1880.0], reservations[0]['interval_mm']
    assert_equal 'upper_blocker', reservations[0]['obstacle_class']
  end

  def test_a_base_blocker_reserves_nothing_in_the_wall_band
    openings = O.normalize([opening('sill_height_mm' => 300, 'head_height_mm' => 700)])
    assert_empty O.reservations_for_run(openings, wall_run, DIMS)
  end

  def test_scenario_123_side_clearance_widens_the_reservation_symmetrically
    openings = O.normalize([opening])
    reservations = O.reservations_for_run(openings, wall_run, DIMS, 50)

    assert_equal [1230.0, 1930.0], reservations[0]['interval_mm']
  end

  def test_side_clearance_is_clamped_to_the_run
    openings = O.normalize([opening('start_mm' => 10, 'end_mm' => 3070)])
    reservations = O.reservations_for_run(openings, wall_run, DIMS, 100)

    assert_equal [0.0, 3080.0], reservations[0]['interval_mm']
  end

  def test_openings_on_another_run_are_ignored
    openings = O.normalize([opening('run_id' => 'B')])
    assert_empty O.reservations_for_run(openings, wall_run, DIMS)
  end

  # --- assignment and bounds -----------------------------------------------

  def test_scenario_121_an_opening_outside_its_run_is_refused
    entry = O.normalize_opening(opening('start_mm' => 2800, 'end_mm' => 3400), 0)
    error = assert_raises(ArgumentError) { O.assert_within_run!(entry, wall_run) }
    assert_match(/but run A is only 3080.0 mm long/, error.message)
  end

  def test_an_opening_exactly_filling_its_run_is_accepted
    entry = O.normalize_opening(opening('start_mm' => 0, 'end_mm' => 3080), 0)
    assert O.assert_within_run!(entry, wall_run)
  end

  def test_scenario_122_an_unassigned_opening_is_recorded_not_dropped
    openings = O.normalize([opening('run_id' => nil), opening('id' => 'W2')])

    assert_equal 2, openings.length
    unassigned = O.unassigned(openings)
    assert_equal 1, unassigned.length
    assert_equal 'W1', unassigned[0]['id']
  end

  # --- swings (map 9.4.3) --------------------------------------------------

  def door(overrides = {})
    O.normalize_opening(
      opening({ 'kind' => 'door', 'sill_height_mm' => 0, 'head_height_mm' => 2040,
                'swing_direction' => 'into_room', 'hinge_side' => 'start' }.merge(overrides)),
      0
    )
  end

  def test_scenario_125_only_an_into_room_swing_sweeps_floor
    footprint = O.swing_footprint(door)
    refute_nil footprint
    assert_equal 'hard_blocker', footprint['obstacle_class']
    assert_in_delta 1280.0, footprint['hinge_at_mm'], 0.001
    assert_in_delta 600.0, footprint['radius_mm'], 0.001
    assert_in_delta 90.0, footprint['sweep_deg'], 0.001
  end

  def test_scenario_124_sliding_and_folding_leaves_reserve_no_floor
    assert_nil O.swing_footprint(door('swing_direction' => 'sliding'))
    assert_nil O.swing_footprint(door('swing_direction' => 'folding'))
    assert_nil O.swing_footprint(door('swing_direction' => 'out_of_room'))
  end

  def test_a_window_without_a_swing_sweeps_nothing
    assert_nil O.swing_footprint(O.normalize_opening(opening, 0))
  end

  def test_hinge_side_end_moves_the_hinge
    footprint = O.swing_footprint(door('hinge_side' => 'end'))
    assert_in_delta 1880.0, footprint['hinge_at_mm'], 0.001
  end

  def test_scenario_118_every_door_is_a_traffic_portal
    assert O.traffic_portal?(door('swing_direction' => 'sliding'))
    refute O.traffic_portal?(O.normalize_opening(opening, 0))
  end

  # --- normalization -------------------------------------------------------

  def test_unknown_opening_kind_is_refused
    error = assert_raises(ArgumentError) { O.normalize([opening('kind' => 'porthole')]) }
    assert_match(/unknown kind/, error.message)
  end

  def test_unknown_swing_direction_is_refused
    error = assert_raises(ArgumentError) do
      O.normalize([opening('swing_direction' => 'revolving')])
    end
    assert_match(/unknown swing_direction/, error.message)
  end

  def test_inverted_head_and_sill_is_refused
    error = assert_raises(ArgumentError) do
      O.normalize([opening('sill_height_mm' => 2100, 'head_height_mm' => 1000)])
    end
    assert_match(/head above its sill/, error.message)
  end

  def test_missing_span_is_refused
    error = assert_raises(ArgumentError) { O.normalize([opening('end_mm' => nil)]) }
    assert_match(/needs start_mm and end_mm/, error.message)
  end

  def test_negative_opening_positions_and_heights_are_refused
    error = assert_raises(ArgumentError) do
      O.normalize([opening('start_mm' => -1)])
    end
    assert_match(/start at or after the run origin/, error.message)

    error = assert_raises(ArgumentError) do
      O.normalize([opening('sill_height_mm' => -1)])
    end
    assert_match(/sill_height_mm must be non-negative/, error.message)

    error = assert_raises(ArgumentError) do
      O.normalize([opening('head_height_mm' => -1)])
    end
    assert_match(/head_height_mm must be non-negative/, error.message)
  end

  def test_non_finite_opening_numbers_are_refused
    [Float::NAN, Float::INFINITY, -Float::INFINITY].each do |value|
      error = assert_raises(ArgumentError) do
        O.normalize([opening('start_mm' => value)])
      end
      assert_match(/span must contain finite numbers/, error.message)

      error = assert_raises(ArgumentError) do
        O.normalize([opening('sill_height_mm' => value)])
      end
      assert_match(/sill_height_mm must be finite/, error.message)
    end
  end

  def test_door_swing_geometry_and_side_clearance_are_bounded
    assert_raises(ArgumentError) do
      O.normalize([opening('kind' => 'door', 'swing_direction' => 'into_room',
                           'swing_angle_deg' => 0)])
    end
    assert_raises(ArgumentError) do
      O.normalize([opening('kind' => 'door', 'swing_direction' => 'into_room',
                           'swing_angle_deg' => 181)])
    end
    assert_raises(ArgumentError) do
      O.normalize([opening('kind' => 'door', 'swing_direction' => 'into_room',
                           'leaf_width_mm' => 0)])
    end
    assert_raises(ArgumentError) do
      O.normalize([opening('kind' => 'door', 'swing_direction' => 'into_room',
                           'leaf_width_mm' => -1)])
    end

    openings = O.normalize([opening])
    assert_raises(ArgumentError) do
      O.reservations_for_run(openings, wall_run, DIMS, -1)
    end
    assert_raises(ArgumentError) do
      O.reservations_for_run(openings, wall_run, DIMS, Float::INFINITY)
    end
  end

  def test_duplicate_opening_ids_are_refused
    error = assert_raises(ArgumentError) { O.normalize([opening, opening]) }
    assert_match(/Duplicate opening id/, error.message)
  end

  def test_unknown_source_is_refused
    error = assert_raises(ArgumentError) { O.normalize([opening('source' => 'vibes')]) }
    assert_match(/unknown source/, error.message)
  end

  def test_operable_flag_and_status_do_not_silently_accept_unknown_values
    assert_equal true,
                 O.normalize([opening('operable' => 'YES')])[0]['operable']
    assert_equal false,
                 O.normalize([opening('operable' => 0)])[0]['operable']

    error = assert_raises(ArgumentError) do
      O.normalize([opening('operable' => 'maybe')])
    end
    assert_match(/operable must be true or false/, error.message)

    error = assert_raises(ArgumentError) do
      O.normalize([opening('status' => 'maybe')])
    end
    assert_match(/unknown status/, error.message)
  end

  def test_operable_numeric_float_spellings_match_integer_flags
    [1, 1.0].each do |value|
      assert_equal true,
                   O.normalize([opening('operable' => value)])[0]['operable']
    end
    [0, 0.0].each do |value|
      assert_equal false,
                   O.normalize([opening('operable' => value)])[0]['operable']
    end
  end

  def test_picked_sources_are_accepted
    openings = O.normalize([opening('source' => 'picked_edge')])
    assert_equal 'picked_edge', openings[0]['source']
  end

  def test_scenario_126_no_openings_means_no_reservations
    assert_empty O.normalize(nil)
    assert_empty O.reservations_for_run([], wall_run, DIMS)
  end
end

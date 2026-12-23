require 'minitest/autorun'
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_pick_interpreter'

# Milestone 7: picked lines become a run graph (map section 9.3).
class LayoutPickInterpreterTest < Minitest::Test
  PI = KitchenCrafter::LayoutPickInterpreter

  def seg(x1, y1, x2, y2, z1 = 0, z2 = 0)
    [[x1, y1, z1], [x2, y2, z2]]
  end

  def test_zero_length_unit_vector_is_refused
    error = assert_raises(ArgumentError) { PI.unit(seg(0, 0, 0, 0)) }

    assert_match(/REFUSED_DEGENERATE/, error.message)
  end

  # --- single runs and chains (scenarios 70-72) ----------------------------

  def test_one_line_is_a_linear_run
    result = PI.interpret([seg(0, 0, 3000, 0)])

    assert_equal 'linear', result['display_label']
    assert_equal 1, result['runs'].length
    assert_in_delta 3000.0, result['runs'][0]['clear_length_mm'], 0.1
    assert_equal 'picked_edge', result['runs'][0]['source']
  end

  def test_picked_line_elevation_is_the_floor_datum
    raised = PI.interpret([seg(0, 0, 3000, 0, 450, 452)])
    flat = PI.interpret([seg(0, 0, 3000, 0)])

    assert_in_delta 450.0, raised['topology']['floor_elevation_mm'], 0.001
    assert_in_delta 0.0, flat['topology']['floor_elevation_mm'], 0.001
    # Plan geometry itself stays 2D.
    assert_equal 2, raised['runs'][0]['origin_mm'].length
  end

  def test_scenario_70_three_connected_edges_resolve_to_a_u
    result = PI.interpret([seg(0, 2600, 0, 0), seg(0, 0, 2400, 0),
                           seg(2400, 0, 2400, 2600)])

    assert_equal 'u', result['display_label']
    assert_equal 3, result['runs'].length
  end

  def test_scenario_71_pick_order_does_not_change_the_graph
    a = [seg(0, 2600, 0, 0), seg(0, 0, 2400, 0), seg(2400, 0, 2400, 2600)]
    first = PI.interpret(a)
    second = PI.interpret(a.reverse)

    assert_equal first['display_label'], second['display_label']
    assert_equal first['runs'].map { |r| r['clear_length_mm'] }.sort,
                 second['runs'].map { |r| r['clear_length_mm'] }.sort
    assert_equal first['runs'].map { |r| [r['id'], r['origin_mm'], r['end_mm']] },
                 second['runs'].map { |r| [r['id'], r['origin_mm'], r['end_mm']] }
  end

  def test_scenario_72_removing_the_connector_leaves_a_galley
    result = PI.interpret([seg(0, 0, 3000, 0), seg(0, 2400, 3000, 2400)])
    assert_equal 'galley', result['display_label']
  end

  def test_disconnected_perpendicular_runs_are_refused_as_a_galley
    error = assert_raises(ArgumentError) do
      PI.interpret([seg(0, 0, 3000, 0), seg(5000, 0, 5000, 3000)])
    end

    assert_match(/REFUSED_GALLEY_NONPARALLEL/, error.message)
  end

  def test_two_edges_meeting_at_a_corner_are_an_l
    result = PI.interpret([seg(0, 0, 3600, 0), seg(3600, 0, 3600, -2400)])
    assert_equal 'l', result['display_label']
    assert_equal 2, result['runs'].length
  end

  def test_a_small_corner_deviation_is_reported_instead_of_being_silently_squared
    angle = 100.0 * Math::PI / 180.0
    result = PI.interpret([seg(0, 0, 3600, 0), seg(3600, 0, 3600 + 2400 * Math.cos(angle),
                                                         2400 * Math.sin(angle))])
    corner = result['corners'].first

    assert_equal 'l', result['display_label']
    assert_equal 'scribe', corner['strategy']
    assert(result['findings'].any? { |finding| finding['code'] == 'NON_SQUARE_CORNER' })
  end

  def test_a_corner_deviation_beyond_the_supported_limit_is_refused
    error = assert_raises(ArgumentError) do
      PI.interpret([seg(0, 0, 3600, 0),
                    seg(3600, 0, 3600 + 2400 * Math.cos(Math::PI / 4),
                        2400 * Math.sin(Math::PI / 4))])
    end

    assert_match(/REFUSED_CORNER_ANGLE/, error.message)
  end

  def test_a_welded_offset_corner_uses_the_far_endpoint_for_each_ray
    result = PI.interpret([
      seg(0, 0, 3600, 0),
      seg(3610, 10, 3610, 2410)
    ])

    assert_equal 'l', result['display_label']
    assert_in_delta 90.0, result['corners'].first['angle_deg'], 0.5
  end

  def test_a_terminal_peninsula_chain_is_a_g
    result = PI.interpret([
      seg(0, 2600, 0, 0), seg(0, 0, 2800, 0),
      seg(2800, 0, 2800, 2600), seg(2800, 2600, 1800, 2600)
    ])

    assert_equal 'g', result['display_label']
    assert_equal 'D', result['topology']['peninsula_run_id']
    assert_equal 'peninsula_terminal', result['topology']['peninsula_join_type']
  end

  def test_a_terminal_g_with_no_unique_shortest_run_is_refused
    error = assert_raises(ArgumentError) do
      PI.interpret([
        seg(0, 1800, 0, 0), seg(0, 0, 2800, 0),
        seg(2800, 0, 2800, 1800), seg(2800, 1800, 400, 1800)
      ])
    end

    assert_match(/REFUSED_TERMINAL_G_AMBIGUOUS/, error.message)
  end

  def test_a_perpendicular_tee_branch_is_a_g_when_the_other_lines_form_a_u
    result = PI.interpret([
      seg(0, 2600, 0, 0), seg(0, 0, 2800, 0),
      seg(2800, 0, 2800, 2600), seg(2800, 1300, 1800, 1300)
    ])

    assert_equal 'g', result['display_label']
    assert_equal 'peninsula_tee', result['topology']['peninsula_join_type']
    assert_in_delta 1300.0, result['topology']['attachment_mm'], 0.001
  end

  def test_a_diagonal_tee_branch_is_refused_instead_of_being_built_as_square
    error = assert_raises(ArgumentError) do
      PI.interpret([
        seg(0, 2600, 0, 0), seg(0, 0, 2800, 0),
        seg(2800, 0, 2800, 2600), seg(2800, 1300, 1800, 1600)
      ])
    end

    assert_match(/REFUSED_TEE_ANGLE/, error.message)
  end

  # --- welding and the confirm band (scenario 78) --------------------------

  def test_endpoints_within_the_weld_distance_join_silently
    result = PI.interpret([seg(0, 0, 3600, 0), seg(3600, 10, 3600, -2400)])
    assert_equal 'l', result['display_label']
  end

  def test_scenario_78_a_gap_in_the_confirm_band_is_refused_by_name
    error = assert_raises(ArgumentError) do
      PI.interpret([seg(0, 0, 3600, 0), seg(3600, 100, 3600, -2400)])
    end
    assert_match(/REFUSED_CONFIRM_GAP/, error.message)
    assert_match(/100 mm/, error.message)
  end

  def test_a_gap_beyond_the_confirm_band_stays_separate
    result = PI.interpret([seg(0, 0, 3000, 0), seg(0, 400, 3000, 400)])
    assert_equal 'galley', result['display_label']
  end

  # --- refusals (scenarios 75, 80, 81) --------------------------------------

  def test_scenario_80_three_lines_at_one_point_are_refused
    error = assert_raises(ArgumentError) do
      PI.interpret([seg(0, 0, 1000, 0), seg(0, 0, 0, 1000), seg(0, 0, -800, -800)])
    end
    assert_match(/REFUSED_AMBIGUOUS_NODE/, error.message)
  end

  # Two opposite collinear picks merge into one straight wall, which turns the
  # third line into a tee against its middle - still three runs at one point.
  def test_a_tee_against_a_merged_wall_is_refused
    error = assert_raises(ArgumentError) do
      PI.interpret([seg(0, 0, 1000, 0), seg(0, 0, 0, 1000), seg(0, 0, -1000, 0)])
    end
    assert_match(/REFUSED_TEE/, error.message)
  end

  def test_scenario_81_endpoints_on_two_storeys_are_refused
    error = assert_raises(ArgumentError) do
      PI.interpret([seg(0, 0, 3000, 0, 0, 0), seg(3000, 0, 3000, 2400, 2700, 2700)])
    end
    assert_match(/REFUSED_OUT_OF_PLANE/, error.message)
  end

  def test_crossing_lines_are_refused
    error = assert_raises(ArgumentError) do
      PI.interpret([seg(0, 0, 2000, 0), seg(1000, -1000, 1000, 1000)])
    end
    assert_match(/REFUSED_SELF_INTERSECTION/, error.message)
  end

  def test_an_empty_pick_is_refused
    assert_raises(ArgumentError) { PI.interpret([]) }
  end

  def test_malformed_or_non_finite_picks_are_refused_before_geometry_math
    [
      [seg(Float::INFINITY, 0, 3000, 0)],
      [seg(Float::NAN, 0, 3000, 0)],
      [nil],
      [[[0, 0], [3000]]]
    ].each do |segments|
      error = assert_raises(ArgumentError) { PI.interpret(segments) }
      assert_match(/REFUSED_INVALID_PICK/, error.message)
    end
  end

  # --- merging and dropping (scenarios 79, 84) ------------------------------

  def test_scenario_79_overlapping_duplicates_merge_into_one_wall
    result = PI.interpret([seg(0, 0, 2000, 0), seg(1500, 0, 3000, 0)])

    assert_equal 'linear', result['display_label']
    assert_in_delta 3000.0, result['runs'][0]['clear_length_mm'], 0.1
    assert(result['findings'].any? { |f| f['code'] == 'COLLINEAR_MERGED' })
  end

  def test_scenario_84_a_short_scrap_is_dropped_with_an_advisory
    result = PI.interpret([seg(0, 0, 3000, 0), seg(5000, 5000, 5100, 5000)])

    assert_equal 'linear', result['display_label']
    assert(result['findings'].any? { |f| f['code'] == 'SEGMENT_DROPPED_SHORT' })
  end

  # --- normals (scenarios 82-83) --------------------------------------------

  def test_scenario_82_a_u_resolves_normals_toward_the_centroid
    result = PI.interpret([seg(0, 2600, 0, 0), seg(0, 0, 2400, 0),
                           seg(2400, 0, 2400, 2600)])

    result['runs'].each do |run|
      assert_equal 'inferred', run['room_facing_normal_status']
      assert_equal 'graph_centroid', run['derivation']
      mid = [(run['origin_mm'][0] + run['end_mm'][0]) / 2.0,
             (run['origin_mm'][1] + run['end_mm'][1]) / 2.0]
      to_inside = [1200 - mid[0], 1300 - mid[1]]
      n = run['room_facing_normal']
      assert_operator (n[0] * to_inside[0]) + (n[1] * to_inside[1]), :>, 0,
                      "#{run['id']} faces away from the room"
    end
  end

  def test_scenario_83_every_normal_is_inferred_and_flagged
    result = PI.interpret([seg(0, 0, 3000, 0)])

    assert_equal 'inferred', result['runs'][0]['room_facing_normal_status']
    assert(result['findings'].any? { |f| f['code'] == 'NORMALS_INFERRED' })
  end

  def test_normals_stay_right_handed_after_centroid_flips
    contract = KitchenCrafter::LayoutContract
    result = PI.interpret([seg(0, 2600, 0, 0), seg(0, 0, 2400, 0),
                           seg(2400, 0, 2400, 2600)])
    result['runs'].each do |run|
      assert contract.right_handed_placement?(run['direction'],
                                              run['room_facing_normal']),
             "#{run['id']} would place by mirroring"
    end
  end

  # --- determinism and tolerance record --------------------------------------

  def test_the_tolerance_record_travels_with_the_result
    result = PI.interpret([seg(0, 0, 3000, 0)])
    assert_equal 'pick_tolerances@kcs-1', result['tolerances']['record_id']
  end

  def test_scenario_87_a_different_tolerance_record_may_change_the_graph
    lines = [seg(0, 0, 3600, 0), seg(3600, 60, 3600, -2400)]

    error = assert_raises(ArgumentError) { PI.interpret(lines) }
    assert_match(/REFUSED_CONFIRM_GAP/, error.message)

    wide = PI.interpret(lines, 'endpoint_weld_mm' => 80)
    assert_equal 'l', wide['display_label']
  end
end

require 'minitest/autorun'
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_openings'
require 'kitchen_crafter/planning_request'

# Milestone 0, stage 5: the PlanningRequest artifact (map section 10.2) and the
# build gate on inferred room-facing normals (map section 9.3.5).
class PlanningRequestTest < Minitest::Test
  P = KitchenCrafter::PlanningRequest
  C = KitchenCrafter::LayoutContract

  def request(overrides = {})
    { 'acquisition_mode' => 'manual_runs',
      'seed' => 42,
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3080,
          'direction' => [1, 0], 'room_facing_normal' => [0, 1],
          'room_facing_normal_status' => 'user_confirmed' }
      ] }.merge(overrides)
  end

  # --- shape ---------------------------------------------------------------

  def test_normalizes_a_manual_request
    result = P.normalize(request)

    assert_equal 'kcs.planning_request', result['schema_id']
    assert_equal 1, result['request_version']
    assert_equal 'manual_runs', result['acquisition_mode']
    assert_equal 42, result['seed']
    assert_equal 1, result['runs'].length
  end

  def test_seed_and_run_geometry_must_be_finite
    [Float::NAN, Float::INFINITY, -Float::INFINITY].each do |value|
      error = assert_raises(ArgumentError) do
        P.normalize(request('seed' => value))
      end
      assert_match(/seed must be finite/, error.message)

      error = assert_raises(ArgumentError) do
        P.normalize(request('runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => value }
        ]))
      end
      assert_match(/clear_length_mm must be finite and positive/, error.message)
    end

    error = assert_raises(ArgumentError) { P.normalize(request('seed' => 'not-a-number')) }
    assert_match(/seed must be numeric/, error.message)

    error = assert_raises(ArgumentError) do
      P.normalize(request('runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 'not-a-number' }
      ]))
    end
    assert_match(/non-numeric clear_length_mm/, error.message)
  end

  def test_run_frame_rejects_non_finite_coordinates_and_non_unit_axes
    error = assert_raises(ArgumentError) do
      P.normalize(request('runs' => [
                            { 'id' => 'A', 'kind' => 'wall',
                              'clear_length_mm' => 3080,
                              'origin_mm' => [Float::NAN, 0],
                              'direction' => [1, 0],
                              'room_facing_normal' => [0, 1] }
                          ]))
    end
    assert_match(/origin_mm must be finite/, error.message)

    error = assert_raises(ArgumentError) do
      P.normalize(request('runs' => [
                            { 'id' => 'A', 'kind' => 'wall',
                              'clear_length_mm' => 3080,
                              'direction' => [2, 0],
                              'room_facing_normal' => [0, 1] }
                          ]))
    end
    assert_match(/direction must be a unit vector/, error.message)

    error = assert_raises(ArgumentError) do
      P.normalize(request('runs' => [
                            { 'id' => 'A', 'kind' => 'wall',
                              'clear_length_mm' => 3080,
                              'direction' => [1, 0],
                              'room_facing_normal' => [Float::INFINITY, 0] }
                          ]))
    end
    assert_match(/room_facing_normal must be finite/, error.message)
  end

  def test_peninsula_seating_overhang_must_be_finite_and_non_negative
    [Float::NAN, Float::INFINITY, -Float::INFINITY, -1].each do |value|
      error = assert_raises(ArgumentError) do
        P.normalize(request('runs' => [
          { 'id' => 'P', 'kind' => 'peninsula', 'clear_length_mm' => 1200,
            'seating_overhang_mm' => value }
        ]))
      end
      assert_match(/seating_overhang_mm must be finite and non-negative/, error.message)
    end

    error = assert_raises(ArgumentError) do
      P.normalize(request('runs' => [
        { 'id' => 'P', 'kind' => 'peninsula', 'clear_length_mm' => 1200,
          'seating_overhang_mm' => 'not-a-number' }
      ]))
    end
    assert_match(/seating_overhang_mm must be numeric/, error.message)
  end

  def test_parse_accepts_json
    result = P.parse(JSON.generate(request))
    assert_equal 'manual_runs', result['acquisition_mode']
  end

  def test_json_round_trip_preserves_implicit_manual_run_geometry
    normalized = P.normalize(
      'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3080 }]
    )
    round_trip = P.normalize(JSON.parse(JSON.generate(normalized)))

    assert_equal false, normalized['runs'].first['_geometry_explicit']
    assert_equal false, round_trip['runs'].first['_geometry_explicit']
    assert_equal 'manual', round_trip['runs'].first['source']
  end

  def test_defaults_are_applied
    result = P.normalize('runs' => request['runs'])

    assert_equal 'manual_runs', result['acquisition_mode']
    assert_equal 'mirror_base_seams', result['alignment_policy']
    assert_equal 'nkba_public', result['profiles']['planning']
    assert_equal C::DEFAULT_FRIDGE_MODEL,
                 result['layout_preferences']['fridge_model']
    assert_equal 'legacy', result['layout_preferences']['sink_selection']
    assert_equal 'one_cabinet', result['layout_preferences']['sink_gap']
    assert_equal 'one_cabinet', result['layout_preferences']['oven_sink_gap']
    assert_equal 'omit', result['layout_preferences']['tall_cabinet_policy']
    assert_equal 'oven_micro', result['layout_preferences']['tall_cabinet_type']
    assert_equal 'drawers', result['layout_preferences']['base_storage_front']
    assert_nil result['pick_tolerances']
  end

  def test_room_collections_and_optional_objects_are_validated_and_preserved
    room = {
      'boundary' => { 'kind' => 'rectangle', 'width_mm' => 4200 },
      'obstacles' => [{ 'id' => 'radiator', 'kind' => 'service_anchor' }],
      'traffic_routes' => [{ 'id' => 'entry', 'width_mm' => 900 }]
    }
    normalized = P.normalize(
      request('room' => room,
              'layout_preferences' => { 'fridge_side' => 'left' },
              'profiles' => { 'planning' => 'nkba_public' })
    )

    assert_equal room['boundary'], normalized['room']['boundary']
    assert_equal room['obstacles'], normalized['room']['obstacles']
    assert_equal room['traffic_routes'], normalized['room']['traffic_routes']
    assert_equal 'left', normalized['layout_preferences']['fridge_side']
    assert_equal 'nkba_public', normalized['profiles']['planning']

    {
      'room' => 'not-an-object',
      'layout_preferences' => [],
      'profiles' => []
    }.each_pair do |key, value|
      error = assert_raises(ArgumentError) { P.normalize(request(key => value)) }
      assert_match(/must be an object/, error.message)
    end

    {
      'obstacles' => {}, 'traffic_routes' => 'not-an-array'
    }.each_pair do |key, value|
      error = assert_raises(ArgumentError) do
        P.normalize(request('room' => { key => value }))
      end
      assert_match(/room #{key} must be an array/, error.message)
    end
  end

  def test_main_fridge_choices_are_normalized_and_unknown_choices_are_refused
    %w[integrated_fridge_freezer_540 integrated_fridge_freezer_1200
       freestanding_fridge_836 top_freezer_700].each do |model|
      result = P.normalize(
        request('layout_preferences' => { 'fridge_model' => model })
      )
      assert_equal model, result['layout_preferences']['fridge_model']
    end

    error = assert_raises(ArgumentError) do
      P.normalize(request('layout_preferences' => { 'fridge_model' => 'under_counter_fridge' }))
    end
    assert_match(/Unknown fridge_model/, error.message)
  end

  def test_main_sink_choices_are_normalized_and_unknown_choices_are_refused
    %w[legacy auto apron_ceramic quartz_double_760].each do |selection|
      result = P.normalize(
        request('layout_preferences' => { 'sink_selection' => selection })
      )
      assert_equal selection, result['layout_preferences']['sink_selection']
    end

    error = assert_raises(ArgumentError) do
      P.normalize(
        request('layout_preferences' => { 'sink_selection' => 'mystery_bowl' })
      )
    end
    assert_match(/Unknown sink_selection/, error.message)
  end

  def test_native_kitchen_settings_are_normalized_and_invalid_values_are_refused
    preferences = {
      'sink_selection' => 'auto',
      'cooking_leg' => 'opposite_sink',
      'hood_type' => 'exterior',
      'dishwasher_policy' => 'include',
      'layout_priority' => 'prep',
      'corner_access' => '300',
      'base_storage_front' => 'drawer_door'
    }
    result = P.normalize(request('layout_preferences' => preferences))
    normalized = result['layout_preferences']

    assert_equal 'opposite_sink', normalized['cooking_leg']
    assert_equal 'exterior', normalized['hood_type']
    assert_equal 'include', normalized['dishwasher_policy']
    assert_equal 'prep', normalized['layout_priority']
    assert_equal '300', normalized['corner_access']
    assert_equal 'drawer_door', normalized['base_storage_front']

    {
      'cooking_leg' => 'ceiling',
      'hood_type' => 'none',
      'dishwasher_policy' => 'sometimes',
      'layout_priority' => 'pretty',
      'corner_access' => '350',
      'base_storage_front' => 'curtains'
    }.each_pair do |key, value|
      error = assert_raises(ArgumentError) do
        P.normalize(request('layout_preferences' => { key => value }))
      end
      assert_match(/Unknown #{key}/, error.message)
    end
  end

  def test_falsey_enum_values_are_not_treated_as_missing_defaults
    {
      'fridge_side' => false,
      'fridge_model' => false,
      'sink_selection' => false,
      'sink_gap' => false,
      'oven_sink_gap' => false,
      'tall_cabinet_policy' => false,
      'tall_cabinet_type' => false,
      'sink_leg' => false,
      'cooking_leg' => false,
      'hood_type' => false,
      'dishwasher_policy' => false,
      'layout_priority' => false,
      'corner_access' => false,
      'base_storage_front' => false
    }.each_pair do |key, value|
      error = assert_raises(ArgumentError) do
        P.normalize(request('layout_preferences' => { key => value }))
      end
      assert_match(/Unknown #{key}/, error.message,
                   "#{key} false was silently replaced by its default")
    end

    error = assert_raises(ArgumentError) do
      P.normalize(request('layout_preferences' => { 'fridge_side' => 0 }))
    end
    assert_match(/Unknown fridge_side/, error.message)
  end

  def test_legacy_adjacent_cooking_gap_is_canonicalized_to_the_hard_rule
    defaulted = P.normalize(request)
    legacy = P.normalize(
      request('layout_preferences' => { 'oven_sink_gap' => 'adjacent' })
    )

    assert_equal 'one_cabinet',
                 defaulted['layout_preferences']['oven_sink_gap']
    assert_equal 'one_cabinet',
                 legacy['layout_preferences']['oven_sink_gap']
  end

  def test_base_storage_front_accepts_every_public_choice
    %w[drawers doors drawer_door].each do |front|
      result = P.normalize(
        request('layout_preferences' => { 'base_storage_front' => front })
      )
      assert_equal front, result['layout_preferences']['base_storage_front']
    end
  end

  def test_falsey_peninsula_finish_values_are_not_treated_as_missing_defaults
    %w[back_treatment exposed_end].each do |key|
      error = assert_raises(ArgumentError) do
        P.normalize(request('runs' => [
          { 'id' => 'P', 'kind' => 'peninsula', 'clear_length_mm' => 1200,
            key => false }
        ]))
      end
      assert_match(/unknown peninsula #{key}/, error.message)
    end
  end

  def test_feng_shui_boolean_accepts_legacy_spellings_but_rejects_unknown_text
    assert_equal true,
                 P.normalize(request('layout_preferences' => { 'feng_shui' => 'YES' }))[
                   'layout_preferences']['feng_shui']
    assert_equal false,
                 P.normalize(request('layout_preferences' => { 'feng_shui' => 0 }))[
                   'layout_preferences']['feng_shui']

    error = assert_raises(ArgumentError) do
      P.normalize(request('layout_preferences' => { 'feng_shui' => 'sometimes' }))
    end
    assert_match(/feng_shui must be true or false/, error.message)
  end

  def test_feng_shui_numeric_float_spellings_match_integer_flags
    [1, 1.0].each do |value|
      assert_equal true,
                   P.normalize(request('layout_preferences' => { 'feng_shui' => value }))[
                     'layout_preferences']['feng_shui']
    end
    [0, 0.0].each do |value|
      assert_equal false,
                   P.normalize(request('layout_preferences' => { 'feng_shui' => value }))[
                     'layout_preferences']['feng_shui']
    end
  end

  def test_legacy_requests_keep_dishwasher_off_while_new_sink_requests_default_to_auto
    legacy = P.normalize(request)
    modern = P.normalize(
      request('layout_preferences' => { 'sink_selection' => 'auto' })
    )

    assert_equal 'legacy', legacy['layout_preferences']['dishwasher_policy']
    assert_equal 'auto', modern['layout_preferences']['dishwasher_policy']
  end

  def test_the_preference_ruleset_defaults_in_disabled
    result = P.normalize(request)
    assert_equal false, result['profiles']['preference']['enabled']
  end

  def test_unknown_family_or_version_is_refused
    error = assert_raises(ArgumentError) do
      P.normalize(request('schema_id' => 'kcs.something_else'))
    end
    assert_match(/Unknown planning request family/, error.message)

    error = assert_raises(ArgumentError) { P.normalize(request('request_version' => 9)) }
    assert_match(/Unsupported planning request version/, error.message)
  end

  def test_unknown_acquisition_mode_is_refused
    error = assert_raises(ArgumentError) do
      P.normalize(request('acquisition_mode' => 'telepathy'))
    end
    assert_match(/Unknown acquisition_mode/, error.message)
  end

  def test_a_request_needs_at_least_one_run
    error = assert_raises(ArgumentError) { P.normalize(request('runs' => [])) }
    assert_match(/at least one run/, error.message)
  end

  def test_duplicate_run_ids_are_refused
    doubled = request['runs'] + request['runs']
    error = assert_raises(ArgumentError) { P.normalize(request('runs' => doubled)) }
    assert_match(/Duplicate run id/, error.message)
  end

  # --- picked modes carry their tolerance record (map 9.3.3) ---------------

  def test_scenario_87_a_picked_mode_must_carry_its_tolerance_record
    error = assert_raises(ArgumentError) do
      P.normalize(request('acquisition_mode' => 'picked_run_edges'))
    end
    assert_match(/must carry/, error.message)
    assert_match(/tolerance record/, error.message)
  end

  def test_a_picked_mode_with_tolerances_normalizes
    result = P.normalize(request('acquisition_mode' => 'picked_run_edges',
                                 'pick_tolerances' => { 'endpoint_weld_mm' => 10 }))

    assert_in_delta 10.0, result['pick_tolerances']['endpoint_weld_mm'], 0.001
    assert_equal C::PICK_TOLERANCE_RECORD_ID, result['pick_tolerances']['record_id']
  end

  def test_out_of_range_tolerances_are_refused
    assert_raises(ArgumentError) do
      P.normalize(request('acquisition_mode' => 'picked_run_edges',
                          'pick_tolerances' => { 'endpoint_weld_mm' => 9000 }))
    end
  end

  def test_manual_mode_may_still_carry_tolerances
    result = P.normalize(request('pick_tolerances' => {}))
    assert_in_delta 25.0, result['pick_tolerances']['endpoint_weld_mm'], 0.001
  end

  # --- the build gate (map 9.3.5) ------------------------------------------

  def inferred_request
    request('runs' => [
              { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3080,
                'direction' => [1, 0], 'room_facing_normal' => [0, 1] }
            ])
  end

  def test_a_normal_defaults_to_inferred
    result = P.normalize(inferred_request)
    assert_equal 'inferred', result['runs'][0]['room_facing_normal_status']
  end

  def test_scenario_83_a_build_is_blocked_while_a_normal_is_inferred
    result = P.normalize(inferred_request)

    refute P.buildable?(result)
    assert_equal 1, P.unconfirmed_runs(result).length

    error = assert_raises(ArgumentError) { P.assert_buildable!(result) }
    assert_match(/inferred room-facing normal/, error.message)
    assert_match(/face the cabinets the wrong way/, error.message)
  end

  def test_scenario_83_a_build_proceeds_once_confirmed
    result = P.normalize(request)

    assert P.buildable?(result)
    assert_empty P.unconfirmed_runs(result)
    assert P.assert_buildable!(result)
  end

  def test_scenario_82_an_island_needs_no_normal_confirmation
    islands = request('runs' => [
                        { 'id' => 'I1', 'kind' => 'island', 'clear_length_mm' => 2400 }
                      ])
    result = P.normalize(islands)

    assert_equal 'user_confirmed', result['runs'][0]['room_facing_normal_status']
    assert P.buildable?(result)
  end

  def test_a_mixed_request_blocks_on_the_unconfirmed_run_only
    mixed = request('runs' => [
                      { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3080,
                        'room_facing_normal_status' => 'user_confirmed' },
                      { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2680 }
                    ])
    result = P.normalize(mixed)

    refute P.buildable?(result)
    assert_equal %w[B], P.unconfirmed_runs(result).map { |run| run['id'] }
  end

  def test_unknown_normal_status_is_refused
    error = assert_raises(ArgumentError) do
      P.normalize(request('runs' => [
                            { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3080,
                              'room_facing_normal_status' => 'probably' }
                          ]))
    end
    assert_match(/unknown room_facing_normal_status/, error.message)
  end

  # --- provenance ----------------------------------------------------------

  def test_scenario_85_picked_sources_are_accepted_on_runs
    result = P.normalize(request('runs' => [
                                   { 'id' => 'A', 'kind' => 'wall',
                                     'clear_length_mm' => 3080,
                                     'source' => 'picked_edge',
                                     'room_facing_normal_status' => 'user_confirmed' }
                                 ]))
    assert_equal 'picked_edge', result['runs'][0]['source']
  end

  def test_unknown_run_source_is_refused
    error = assert_raises(ArgumentError) do
      P.normalize(request('runs' => [
                            { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3080,
                              'source' => 'guesswork' }
                          ]))
    end
    assert_match(/unknown source/, error.message)
  end

  def test_input_audit_sources_are_validated
    good = P.normalize(request('input_audit' => [
                                 { 'path' => 'runs/A/clear_length_mm', 'value' => 3080,
                                   'source' => 'derived_from_picks',
                                   'derivation' => 'graph_centroid' }
                               ]))
    assert_equal 1, good['input_audit'].length

    assert_raises(ArgumentError) do
      P.normalize(request('input_audit' => [{ 'source' => 'vibes' }]))
    end
  end

  # --- openings (map 9.4) --------------------------------------------------

  def test_openings_are_normalized_into_the_room
    result = P.normalize(request('room' => {
                                   'openings' => [
                                     { 'id' => 'W1', 'kind' => 'window', 'run_id' => 'A',
                                       'start_mm' => 1280, 'end_mm' => 1880,
                                       'sill_height_mm' => 1000, 'head_height_mm' => 2100 }
                                   ]
                                 }))

    assert_equal 1, result['room']['openings'].length
    assert_equal 'window', result['room']['openings'][0]['kind']
  end

  def test_scenario_121_an_opening_beyond_its_run_is_refused
    error = assert_raises(ArgumentError) do
      P.normalize(request('room' => {
                            'openings' => [
                              { 'id' => 'W1', 'kind' => 'window', 'run_id' => 'A',
                                'start_mm' => 2800, 'end_mm' => 3400,
                                'sill_height_mm' => 1000, 'head_height_mm' => 2100 }
                            ]
                          }))
    end
    assert_match(/but run A is only/, error.message)
  end

  def test_an_opening_on_an_unknown_run_is_refused
    error = assert_raises(ArgumentError) do
      P.normalize(request('room' => {
                            'openings' => [
                              { 'id' => 'W1', 'kind' => 'window', 'run_id' => 'ZZ',
                                'start_mm' => 100, 'end_mm' => 800 }
                            ]
                          }))
    end
    assert_match(/references unknown run/, error.message)
  end

  def test_scenario_122_an_unassigned_opening_survives_normalization
    result = P.normalize(request('room' => {
                                   'openings' => [
                                     { 'id' => 'W1', 'kind' => 'window',
                                       'start_mm' => 100, 'end_mm' => 800 }
                                   ]
                                 }))
    assert_equal 1, result['room']['openings'].length
    assert_nil result['room']['openings'][0]['run_id']
  end

  def test_a_request_is_input_only_and_carries_no_modules
    result = P.normalize(request)
    refute result.key?('modules'),
           'a PlanningRequest is input to generation, never a manufacturing record'
  end

  def test_normalize_does_not_mutate_its_input
    source = request
    before = JSON.generate(source)
    P.normalize(source)
    assert_equal before, JSON.generate(source)
  end
end

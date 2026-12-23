require 'minitest/autorun'
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_recipe'

# Milestone 0, stage 2: strict dispatch, normalization, and every rule the map
# classifies as an error in section 13. Warnings and advisories belong to the
# validator, not here.
class LayoutRecipeTest < Minitest::Test
  R = KitchenCrafter::LayoutRecipe

  MAP_PATH = File.expand_path('../AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md', __dir__)

  # The section 10.3 example, expressed so individual pieces can be broken
  # without rewriting the whole document.
  def dimensions
    {
      'base_height_mm' => 880, 'tall_height_mm' => 2080, 'cabinet_depth_mm' => 619,
      'plinth_height_mm' => 80, 'carcass_thickness_mm' => 18, 'front_thickness_mm' => 18,
      'worktop_thickness_mm' => 38, 'wall_cabinet_depth_mm' => 389,
      'wall_cabinet_height_mm' => 600, 'wall_top_alignment' => 'tall_unit_top',
      'wall_mount_height_mm' => 1480, 'min_wall_mount_clearance_above_worktop_mm' => 500
    }
  end

  def base_module(id, run, kind, front, width, extra = {})
    { 'id' => id, 'run_id' => run, 'level' => 'base', 'kind' => kind, 'front' => front,
      'width_mm' => width, 'height_mm' => 880, 'depth_mm' => 619,
      'drawers' => 0, 'shelves' => 1 }.merge(extra)
  end

  def wall_module(id, run, kind, front, width, mirrors)
    { 'id' => id, 'run_id' => run, 'level' => 'wall', 'kind' => kind, 'front' => front,
      'width_mm' => width, 'height_mm' => 600, 'depth_mm' => 389,
      'drawers' => 0, 'shelves' => 2, 'mirrors_base_module_id' => mirrors }
  end

  def recipe
    {
      'schema_id' => 'kcs.auto_layout_recipe',
      'recipe_version' => 2,
      'category' => 'Auto Kitchen Layout',
      'name' => 'L Kitchen 3080 x 2680',
      'display_label' => 'l',
      'coordinate_frame' => { 'units' => 'mm', 'origin' => 'layout_root_local',
                              'floor_plane' => 'XY', 'up_axis' => [0, 0, 1],
                              'transforms_resolved' => true },
      'orientation' => { 'requested_rotation_deg' => 0, 'requested_mirror' => false,
                         'builder_must_reapply' => false },
      'build_settings' => { 'builder_contract_version' => 1, 'style_id' => 'scandi',
                            'resolved_dimensions' => dimensions },
      'input_audit' => [
        { 'path' => 'runs/A/clear_length_mm', 'value' => 3080,
          'source' => 'manual', 'status' => 'user_confirmed' }
      ],
      'runs' => [
        {
          'id' => 'A', 'kind' => 'wall', 'origin_mm' => [0, 0], 'direction' => [1, 0],
          'room_facing_normal' => [0, -1], 'clear_length_mm' => 3080,
          'levels' => {
            'base' => { 'cabinet_depth_mm' => 619,
                        'module_ids_start_to_end' => %w[A4 A3 A2 A1] },
            'wall' => {
              'cabinet_depth_mm' => 389, 'mount_height_mm' => 1480,
              'reservations' => [{ 'code' => 'TALL_UNIT', 'interval_mm' => [2480, 3080],
                                   'over_module_id' => 'A1' }],
              'spans_mm' => [[680, 2480]],
              'module_ids_start_to_end' => %w[A8 A5 A6 A7],
              'alignment' => {
                'policy' => 'mirror_base_seams', 'achieved' => 'full',
                'exceptions' => [
                  { 'code' => 'CORNER_FOOTPRINT_DIFFERS', 'interval_mm' => [680, 880],
                    'resolution' => 'upper_filler' },
                  { 'code' => 'TALL_OCCUPIES_WALL_BAND', 'interval_mm' => [2480, 3080],
                    'resolution' => 'band_shortened' }
                ]
              }
            }
          }
        },
        {
          'id' => 'B', 'kind' => 'wall', 'origin_mm' => [0, 0], 'direction' => [0, 1],
          'room_facing_normal' => [1, 0], 'clear_length_mm' => 2680,
          'levels' => {
            'base' => { 'cabinet_depth_mm' => 619,
                        'module_ids_start_to_end' => %w[B3 B2 B1] },
            'wall' => {
              'cabinet_depth_mm' => 389, 'mount_height_mm' => 1480,
              'reservations' => [{ 'code' => 'HOOD', 'interval_mm' => [1480, 2080],
                                   'over_module_id' => 'B2' }],
              'spans_mm' => [[680, 1480], [2080, 2680]],
              'module_ids_start_to_end' => %w[B6 B4 B5],
              'alignment' => { 'policy' => 'mirror_base_seams', 'achieved' => 'full',
                               'exceptions' => [] }
            }
          }
        }
      ],
      'joins' => [
        {
          'id' => 'C1', 'type' => 'inside_corner', 'run_ids' => %w[A B],
          'run_ends' => { 'A' => 'start', 'B' => 'start' },
          'handedness' => 'right', 'measured_angle_deg' => 90.0,
          'levels' => {
            'base' => { 'solution' => 'functional_l_corner',
                        'takeoff_mm' => { 'A' => 880, 'B' => 880 },
                        'worktop_strategy' => 'two_slabs_seamed' },
            'wall' => { 'solution' => 'functional_l_corner',
                        'takeoff_mm' => { 'A' => 680, 'B' => 680 } }
          }
        }
      ],
      'modules' => [
        base_module('A1', 'A', 'refrigeration', 'fridge_freezer', 600,
                    'level' => 'tall', 'height_mm' => 2080, 'shelves' => 0,
                    'occupies_levels' => %w[base wall],
                    'appliance_model' => { 'id' => 'generic_fridge_600', 'version' => 1 }),
        base_module('A2', 'A', 'storage', 'drawers', 600, 'drawers' => 3),
        base_module('A3', 'A', 'sink', 'door', 600,
                    'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 }),
        base_module('A4', 'A', 'storage', 'drawers', 400, 'drawers' => 3),
        wall_module('A5', 'A', 'storage', 'door', 400, 'A4'),
        wall_module('A6', 'A', 'storage', 'door', 600, 'A3'),
        wall_module('A7', 'A', 'storage', 'glass_door', 600, 'A2'),
        wall_module('A8', 'A', 'filler', 'filler', 200, nil),
        base_module('B1', 'B', 'storage', 'door', 600),
        base_module('B2', 'B', 'hob', 'door', 600),
        base_module('B3', 'B', 'storage', 'drawers', 600, 'drawers' => 3),
        wall_module('B4', 'B', 'storage', 'door', 600, 'B3'),
        wall_module('B5', 'B', 'storage', 'door', 600, 'B1'),
        wall_module('B6', 'B', 'filler', 'filler', 200, nil)
      ],
      'surfaces' => { 'worktop' => { 'owner' => 'layout_root', 'thickness_mm' => 38 } }
    }
  end

  # Applies a mutation to a fresh copy and returns the raised message.
  def refusal(&block)
    doc = recipe
    block.call(doc)
    error = assert_raises(ArgumentError) { R.normalize(doc) }
    error.message
  end

  def find_module(doc, id)
    doc['modules'].detect { |m| m['id'] == id }
  end

  def find_run(doc, id)
    doc['runs'].detect { |r| r['id'] == id }
  end

  def build_settings(dims = dimensions, options = {})
    { 'resolved_dimensions' => dims, 'builder_options' => options }
  end

  def same_run_sink_cooking_recipe(separator_kind = 'storage', separator_front = 'door')
    doc = recipe

    old_sink = find_module(doc, 'A3')
    old_sink['kind'] = 'storage'
    old_sink.delete('fixture_model')

    sink = find_module(doc, 'B3')
    sink['kind'] = 'sink'
    sink['front'] = 'door'
    sink['drawers'] = 0
    sink['shelves'] = 1

    separator = find_module(doc, 'B1')
    separator['kind'] = separator_kind
    separator['front'] = separator_front
    find_run(doc, 'B')['levels']['base']['module_ids_start_to_end'] = %w[B3 B1 B2]
    doc
  end

  # --- happy path ----------------------------------------------------------

  def test_the_reference_recipe_normalizes
    result = R.normalize(recipe)
    assert_equal 'kcs.auto_layout_recipe', result['schema_id']
    assert_equal 2, result['recipe_version']
    assert_equal 14, result['modules'].length
    assert_equal 2, result['runs'].length
    assert_equal 1, result['joins'].length
  end

  def test_same_run_sink_and_cooking_accept_a_real_base_storage_separator
    result = R.normalize(same_run_sink_cooking_recipe)
    run = find_run(result, 'B')

    assert_equal %w[B3 B1 B2], run['levels']['base']['module_ids_start_to_end']
  end

  def test_same_run_sink_and_cooking_direct_adjacency_is_refused
    doc = same_run_sink_cooking_recipe
    find_run(doc, 'B')['levels']['base']['module_ids_start_to_end'] = %w[B3 B2 B1]

    error = assert_raises(ArgumentError) { R.normalize(doc) }
    assert_match(/SINK_COOKING_SEPARATOR_REQUIRED/, error.message)
    assert_match(/Run B/, error.message)
    assert_match(/sink module B3/, error.message)
    assert_match(/cooking module B2/, error.message)
  end

  def test_user_switch_waiver_keeps_a_direct_sink_cooking_pair
    doc = same_run_sink_cooking_recipe
    run = find_run(doc, 'B')
    run['levels']['base']['module_ids_start_to_end'] = %w[B3 B2 B1]
    run['sink_cooking_separator_waived'] = true

    result = R.normalize(doc)
    normalized = find_run(result, 'B')
    assert_equal %w[B3 B2 B1], normalized['levels']['base']['module_ids_start_to_end']
    assert_equal true, normalized['sink_cooking_separator_waived']
  end

  def test_same_run_sink_and_cooking_do_not_treat_a_filler_as_a_separator
    doc = same_run_sink_cooking_recipe('filler', 'filler')

    error = assert_raises(ArgumentError) { R.normalize(doc) }
    assert_match(/SINK_COOKING_SEPARATOR_REQUIRED/, error.message)
  end

  def test_same_run_sink_and_cooking_do_not_treat_an_open_slot_as_a_separator
    doc = same_run_sink_cooking_recipe('filler', 'open')

    error = assert_raises(ArgumentError) { R.normalize(doc) }
    assert_match(/SINK_COOKING_SEPARATOR_REQUIRED/, error.message)
  end

  def test_same_run_sink_and_cooking_do_not_treat_a_dishwasher_as_a_separator
    doc = same_run_sink_cooking_recipe('dishwasher', 'built_in_dishwasher_598')

    error = assert_raises(ArgumentError) { R.normalize(doc) }
    assert_match(/SINK_COOKING_SEPARATOR_REQUIRED/, error.message)
  end

  def test_sink_and_cooking_on_different_runs_do_not_require_a_separator
    result = R.normalize(recipe)

    assert_equal 'A', find_module(result, 'A3')['run_id']
    assert_equal 'B', find_module(result, 'B2')['run_id']
  end

  def test_drawer_door_blind_profiles_canonicalize_before_recipe_geometry
    {
      R::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE => 1,
      R::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE => 0
    }.each do |profile, shelves|
      source = {
        'id' => 'BC1', 'run_id' => 'A', 'level' => 'wall',
        'kind' => 'storage', 'front' => 'door',
        'width_mm' => 1000, 'height_mm' => 900, 'depth_mm' => 600,
        'drawers' => 5, 'shelves' => 4, 'blind_profile' => profile,
        'rows' => [{ 'type' => 'door', 'height' => 900 }],
        'occupies_levels' => %w[base wall],
        'blind_door_width_mm' => 300, 'system_depth_mm' => 400,
        'body_depth_mm' => 500, 'rail_depth_mm' => 600,
        'clearance_width_mm' => 25, 'shelf_width_mm' => 600,
        'shelf_depth_mm' => 300
      }
      R::BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS.each_with_index do |key, identity_index|
        identity_key = identity_index.even? ? key : key.to_sym
        source[identity_key] = "retailer identity #{identity_index}"
      end
      normalized = R.normalize_module(source, 0, dimensions)

      assert_equal ['base', 'blind_corner', 'blind', 1275.0, 880.0, 675.0,
                    1, shelves, profile],
                   normalized.values_at(
                     'level', 'kind', 'front', 'width_mm', 'height_mm',
                     'depth_mm', 'drawers', 'shelves', 'blind_profile'
                   )
      assert_equal [600.0, 600.0, 665.0, 675.0, 75.0, 1229.0, 575.0],
                   normalized.values_at(
                     'blind_door_width_mm', 'system_depth_mm', 'body_depth_mm',
                     'rail_depth_mm', 'clearance_width_mm', 'shelf_width_mm',
                     'shelf_depth_mm'
                   )
      R::BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS.each do |key|
        refute normalized.key?(key), "#{key} must not survive neutral profile normalization"
        refute normalized.key?(key.to_sym),
               "symbol #{key} must not survive neutral profile normalization"
      end
      refute normalized.key?('rows')
      refute normalized.key?('occupies_levels')
    end
  end

  def test_non_finite_builder_options_use_builder_defaults_for_recipe_checks
    options = {
      'back_thickness' => Float::INFINITY,
      'front_reveal' => Float::NAN,
      'cooktop_oven_gap' => Float::INFINITY
    }
    construction = R.module_construction(
      dimensions, 'builder_options' => options
    )

    assert_equal 16.0, construction[:back]
    assert_equal 2.0, construction[:reveal]
    assert_equal 10.0, construction[:cooktop_gap]
  end

  def test_configurator_metadata_sections_keep_their_schema_shapes
    {
      'provenance' => [], 'rulesets' => [], 'room_input' => [],
      'work_centers' => [], 'surfaces' => []
    }.each_pair do |key, invalid|
      message = refusal { |doc| doc[key] = invalid }
      assert_match(/#{Regexp.escape(key)} must be an object/, message)
    end

    message = refusal { |doc| doc['assumptions'] = {} }
    assert_match(/assumptions must be an array/, message)
    message = refusal { |doc| doc['assumptions'] = [false] }
    assert_match(/must be an object or string/, message)
  end

  def test_configurator_build_options_and_nested_preferences_must_be_objects
    message = refusal do |doc|
      doc['build_settings']['builder_options'] = []
    end
    assert_match(/builder_options must be an object/, message)

    message = refusal do |doc|
      doc['provenance'] = { 'layout_preferences' => 'right' }
    end
    assert_match(/provenance\.layout_preferences must be an object/, message)
  end

  def test_viewer_labels_and_visibility_metadata_round_trip
    doc = recipe
    find_module(doc, 'A2').merge!(
      'label' => '  Prep drawers  ', 'locked' => true, 'hidden' => true
    )
    find_module(doc, 'A3').merge('locked' => false, 'hidden' => false)

    normalized = R.normalize(doc)
    named = find_module(normalized, 'A2')
    plain = find_module(normalized, 'A3')
    assert_equal 'Prep drawers', named['label']
    assert_equal true, named['locked']
    assert_equal true, named['hidden']
    refute plain.key?('locked')
    refute plain.key?('hidden')
  end

  def test_built_in_bar_fridge_normalizes_as_an_operable_base_replacement
    doc = recipe
    find_module(doc, 'B1').merge!(
      'kind' => 'refrigeration', 'front' => 'under_counter_fridge',
      'width_mm' => 550, 'height_mm' => 700, 'depth_mm' => 500,
      'drawers' => 4, 'shelves' => 3, 'hinge' => 'right',
      'doors' => 'double', 'open' => 75,
      'appliance_model' => { 'id' => 'generic_fridge_600', 'version' => 1 }
    )

    normalized = find_module(R.normalize(doc), 'B1')

    assert_equal ['base', 'refrigeration', 'under_counter_fridge'],
                 [normalized['level'], normalized['kind'], normalized['front']]
    assert_equal [600.0, 820.0, 598.0, 0, 0],
                 %w[width_mm height_mm depth_mm drawers shelves].map { |key|
                   normalized[key]
                 }
    assert_equal 'right', normalized['hinge']
    assert_equal 75.0, normalized['open']
    refute normalized.key?('doors')
    refute normalized.key?('appliance_model')
  end

  def test_per_module_hinge_and_door_layout_round_trip
    doc = recipe
    cabinet = find_module(doc, 'A6')
    cabinet['hinge'] = 'right'
    cabinet['doors'] = 'double'

    normalized = find_module(R.normalize(doc), 'A6')
    assert_equal 'right', normalized['hinge']
    assert_equal 'double', normalized['doors']

    error = assert_raises(ArgumentError) do
      R.normalize_module(
        base_module('A2', 'A', 'storage', 'door', 600,
                    'hinge' => 'middle'), 0
      )
    end
    assert_match(/hinge must be left or right/, error.message)
  end

  def test_planner_residual_buffer_round_trips_only_on_base_storage
    doc = recipe
    cabinet = find_module(doc, 'A4')
    cabinet['planner_residual_buffer_mm'] = 30

    normalized = find_module(R.normalize(doc), 'A4')
    assert_equal 30.0, normalized['planner_residual_buffer_mm']

    error = assert_raises(ArgumentError) do
      R.normalize_module(
        base_module('A2', 'A', 'sink', 'door', 600,
                    'planner_residual_buffer_mm' => 30), 0
      )
    end
    assert_match(/belongs only to base storage/, error.message)

    error = assert_raises(ArgumentError) do
      R.normalize_module(
        base_module('A2', 'A', 'storage', 'door', 400,
                    'planner_residual_buffer_mm' => 101), 0
      )
    end
    assert_match(/must leave at least 300 mm/, error.message)
  end

  def test_viewer_metadata_rejects_invalid_values
    error = assert_raises(ArgumentError) do
      R.normalize_module(base_module('A2', 'A', 'storage', 'door', 600, 'locked' => 'yes'), 0)
    end
    assert_match(/locked must be true or false/, error.message)

    error = assert_raises(ArgumentError) do
      R.normalize_module(base_module('A2', 'A', 'storage', 'door', 600, 'label' => 'x' * 81), 0)
    end
    assert_match(/label is too long/, error.message)
  end

  def test_parse_accepts_a_json_string
    result = R.parse(JSON.generate(recipe))
    assert_equal 'L Kitchen 3080 x 2680', result['name']
  end

  def test_parse_refuses_malformed_json
    error = assert_raises(ArgumentError) { R.parse('{ not json') }
    assert_match(/not valid JSON/, error.message)
  end

  def test_an_integrated_hood_host_model_is_preserved_on_a_wall_module
    doc = recipe
    host = find_module(doc, 'A6')
    host['height_mm'] = 400
    host['hood_model'] = { 'id' => 'generic_hood_wall_low', 'version' => 1 }

    normalized = R.normalize(doc)
    assert_equal 'generic_hood_wall_low',
                 find_module(normalized, 'A6')['hood_model']['id']
  end

  # A recessed hood no longer dictates its host's height: any wall cabinet tall
  # enough for the body to clear the carcass will take one.
  def test_an_integrated_hood_host_may_be_any_height_that_clears_the_body
    doc = recipe
    host = find_module(doc, 'A6')
    host['hood_model'] = { 'id' => 'generic_hood_wall_low', 'version' => 1 }
    host['height_mm'] = 600

    normalized = R.normalize(doc)
    assert_equal 'generic_hood_wall_low',
                 find_module(normalized, 'A6')['hood_model']['id']
  end

  def test_an_integrated_hood_host_too_short_for_the_body_is_refused
    message = refusal do |doc|
      host = find_module(doc, 'A6')
      host['hood_model'] = { 'id' => 'generic_hood_wall_low', 'version' => 1 }
      host['height_mm'] = 200
    end
    assert_match(/requires at least 260 mm/, message)
  end

  def test_an_integrated_hood_host_wider_than_600_without_adapter_rails_is_refused
    message = refusal do |doc|
      host = find_module(doc, 'A6')
      host['hood_model'] = { 'id' => 'generic_hood_wall_low', 'version' => 1 }
      host['width_mm'] = 800
    end
    assert_match(/requires exactly 600 mm/, message)
  end

  def test_integrated_hood_width_rounding_tolerance_matches_ui_and_builder
    doc = recipe
    host = find_module(doc, 'A6')
    host['hood_model'] = { 'id' => 'generic_hood_wall_low', 'version' => 1 }
    host['width_mm'] = 599.6
    find_module(doc, 'A7')['width_mm'] = 600.4
    find_run(doc, 'A')['levels']['wall']['alignment']['achieved'] = 'partial'
    assert_equal 599.6, find_module(R.normalize(doc), 'A6')['width_mm']

    message = refusal do |invalid|
      invalid_host = find_module(invalid, 'A6')
      invalid_host['hood_model'] = { 'id' => 'generic_hood_wall_low', 'version' => 1 }
      invalid_host['width_mm'] = 599.4
      find_module(invalid, 'A7')['width_mm'] = 600.6
    end
    assert_match(/requires exactly 600 mm/, message)
  end

  def test_exterior_wall_hood_canonicalizes_a_stale_wall_cabinet_payload
    normalized = R.normalize_module(
      {
        'id' => 'WH1', 'run_id' => 'A', 'level' => 'base',
        'kind' => 'hood', 'front' => 'wall_mounted_hood_598',
        'width_mm' => 800, 'height_mm' => 900, 'depth_mm' => 619,
        'drawers' => 4, 'shelves' => 3,
        'appliance_model' => {
          'id' => 'generic_wall_mounted_hood_598', 'version' => 1
        },
        'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 },
        'cooktop_model' => { 'id' => 'generic_gas_hob_600', 'version' => 1 },
        'hood_model' => { 'id' => 'generic_hood_wall_low', 'version' => 1 },
        'waste_model' => {
          'id' => 'generic_waste_sorting_40l', 'version' => 1
        }
      },
      0
    )

    assert_equal ['hood', 'wall', 'wall_mounted_hood_598'],
                 %w[kind level front].map { |key| normalized[key] }
    assert_equal [600.0, 630.0, 471.0],
                 %w[width_mm height_mm depth_mm].map { |key| normalized[key] }
    assert_equal [0, 0], [normalized['drawers'], normalized['shelves']]
    %w[appliance_model fixture_model cooktop_model hood_model waste_model].each do |key|
      refute normalized.key?(key), "#{key} survived fixed hood normalization"
    end
  end

  def test_exterior_wall_hood_rejects_a_non_hood_role
    error = assert_raises(ArgumentError) do
      R.normalize_module(
        {
          'id' => 'WH1', 'run_id' => 'A', 'level' => 'wall',
          'kind' => 'storage', 'front' => 'wall_mounted_hood_598',
          'width_mm' => 600, 'height_mm' => 630, 'depth_mm' => 471,
          'drawers' => 0, 'shelves' => 0
        },
        0
      )
    end

    assert_match(/fixed wall appliance must use kind hood/, error.message)
  end

  def test_600_gas_hob_requires_an_exact_600_mm_base_host
    entry = base_module(
      'GH600', 'A', 'hob', 'door', 600.4,
      'cooktop_model' => { 'id' => 'generic_gas_hob_600', 'version' => 1 }
    )

    normalized = R.normalize_module(entry, 0)
    assert_equal 'generic_gas_hob_600', normalized['cooktop_model']['id']
    assert_equal 600.4, normalized['width_mm']

    entry['width_mm'] = 600.6
    error = assert_raises(ArgumentError) { R.normalize_module(entry, 0) }
    assert_match(/requires exactly 600 mm/, error.message)

    entry['width_mm'] = 800
    error = assert_raises(ArgumentError) { R.normalize_module(entry, 0) }
    assert_match(/requires exactly 600 mm/, error.message)
  end

  def test_780_gas_hob_requires_an_exact_800_mm_deep_base_host
    entry = base_module(
      'GH780', 'A', 'hob', 'door', 800,
      'cooktop_model' => { 'id' => 'generic_gas_hob_780', 'version' => 1 }
    )

    normalized = R.normalize_module(entry, 0)
    assert_equal 'generic_gas_hob_780', normalized['cooktop_model']['id']
    assert_equal 800.0, normalized['width_mm']
    assert_equal 619.0, normalized['depth_mm']

    entry['width_mm'] = 600
    error = assert_raises(ArgumentError) { R.normalize_module(entry, 0) }
    assert_match(/requires exactly 800 mm/, error.message)

    entry['width_mm'] = 800
    entry['depth_mm'] = 569
    error = assert_raises(ArgumentError) { R.normalize_module(entry, 0) }
    assert_match(/requires at least 570 mm overall/, error.message)
  end

  def test_gas_hob_registry_keeps_official_xy_data_separate_from_inferred_height
    registry = KitchenCrafter::LayoutContract::MODEL_REGISTRY
    compact = registry['generic_gas_hob_600']
    wide = registry['generic_gas_hob_780']

    assert_equal({ 'width' => 600, 'depth' => 520, 'body_height' => 63 },
                 compact['appliance_envelope_mm'])
    assert_equal({ 'width' => 555, 'depth' => 475, 'corner_radius' => 15 },
                 compact['installation_cutout_mm'])
    assert_equal({ 'width' => 780, 'depth' => 460 },
                 wide['appliance_envelope_mm'])
    refute wide['appliance_envelope_mm'].key?('height')
    assert_equal({ 'width' => 700, 'depth' => 400, 'corner_radius' => 20 },
                 wide['installation_cutout_mm'])
  end

  def test_fully_integrated_dishwasher_model_round_trips_on_its_base_front
    entry = base_module(
      'DW1', 'A', 'dishwasher', 'built_in_dishwasher_598', 600,
      'shelves' => 0,
      'appliance_model' => {
        'id' => 'generic_dishwasher_598', 'version' => 1
      }
    )

    normalized = R.normalize_module(entry, 0)
    assert_equal 'dishwasher', normalized['kind']
    assert_equal 'built_in_dishwasher_598', normalized['front']
    assert_equal 'generic_dishwasher_598',
                 normalized['appliance_model']['id']
  end

  def test_fully_integrated_dishwasher_rejects_wrong_host_envelopes
    base = base_module(
      'DW1', 'A', 'dishwasher', 'built_in_dishwasher_598', 600,
      'shelves' => 0,
      'appliance_model' => {
        'id' => 'generic_dishwasher_598', 'version' => 1
      }
    )

    width_error = assert_raises(ArgumentError) do
      R.normalize_module(base.merge('width_mm' => 800), 0)
    end
    assert_match(/exactly 600 mm wide/, width_error.message)

    height_error = assert_raises(ArgumentError) do
      R.normalize_module(base.merge('height_mm' => 819), 0)
    end
    assert_match(/at least 820 mm/, height_error.message)

    depth_error = assert_raises(ArgumentError) do
      R.normalize_module(base.merge('depth_mm' => 598), 0)
    end
    assert_match(/at least 599 mm/, depth_error.message)
  end

  def test_dishwasher_model_cannot_be_attached_to_a_plain_storage_front
    entry = base_module(
      'DW1', 'A', 'storage', 'door', 600,
      'appliance_model' => {
        'id' => 'generic_dishwasher_598', 'version' => 1
      }
    )

    error = assert_raises(ArgumentError) { R.normalize_module(entry, 0) }
    assert_match(/kind storage.*role is dishwasher/, error.message)
  end

  def test_both_waste_sorting_models_round_trip_on_matching_base_fronts
    pullout = base_module(
      'W1', 'A', 'waste', 'pullout_waste_sorting_600', 600,
      'drawers' => 2, 'shelves' => 0,
      'waste_model' => {
        'id' => 'generic_waste_sorting_40l', 'version' => 1
      }
    )
    under_sink = base_module(
      'W2', 'A', 'sink', 'under_sink_waste_sorting_600', 600,
      'drawers' => 1, 'shelves' => 0,
      'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 },
      'waste_model' => {
        'id' => 'generic_under_sink_waste_20l', 'version' => 1
      }
    )

    normalized_pullout = R.normalize_module(pullout, 0)
    normalized_under_sink = R.normalize_module(under_sink, 1)
    assert_equal ['waste', 'pullout_waste_sorting_600',
                  'generic_waste_sorting_40l'],
                 [normalized_pullout['kind'], normalized_pullout['front'],
                  normalized_pullout['waste_model']['id']]
    assert_equal ['sink', 'under_sink_waste_sorting_600',
                  'generic_under_sink_waste_20l'],
                 [normalized_under_sink['kind'],
                  normalized_under_sink['front'],
                  normalized_under_sink['waste_model']['id']]
  end

  def test_waste_sorting_models_reject_wrong_hosts_and_pairings
    base = base_module(
      'W1', 'A', 'waste', 'pullout_waste_sorting_600', 600,
      'drawers' => 2, 'shelves' => 0,
      'waste_model' => {
        'id' => 'generic_waste_sorting_40l', 'version' => 1
      }
    )

    width_error = assert_raises(ArgumentError) do
      R.normalize_module(base.merge('width_mm' => 800), 0)
    end
    assert_match(/exactly 600 mm wide/, width_error.message)
    depth_error = assert_raises(ArgumentError) do
      R.normalize_module(base.merge('depth_mm' => 596), 0)
    end
    assert_match(/at least 597 mm/, depth_error.message)
    height_error = assert_raises(ArgumentError) do
      R.normalize_module(base.merge('height_mm' => 649), 0)
    end
    assert_match(/at least 650 mm/, height_error.message)

    wrong_model = Marshal.load(Marshal.dump(base))
    wrong_model['waste_model'] = {
      'id' => 'generic_under_sink_waste_20l', 'version' => 1
    }
    pairing_error = assert_raises(ArgumentError) do
      R.normalize_module(wrong_model, 0)
    end
    assert_match(/only on its matching 600 mm base-module front/,
                 pairing_error.message)
  end

  def test_under_sink_waste_model_preserves_body_height_above_tall_plinth
    under_sink = base_module(
      'W2', 'A', 'sink', 'under_sink_waste_sorting_600', 600,
      'height_mm' => 710, 'drawers' => 1, 'shelves' => 0,
      'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 },
      'waste_model' => {
        'id' => 'generic_under_sink_waste_20l', 'version' => 1
      }
    )
    tall_plinth_dimensions = dimensions.merge('plinth_height_mm' => 100)

    error = assert_raises(ArgumentError) do
      R.normalize_module(under_sink, 0, tall_plinth_dimensions)
    end

    assert_match(/610\.0 mm above its plinth/, error.message)
    assert_match(/at least 630 mm of cabinet body/, error.message)
  end

  def test_exact_combi_reference_round_trips_on_the_existing_oven_housing
    entry = base_module(
      'OV1', 'A', 'oven', 'oven_housing', 600,
      'drawers' => 1, 'shelves' => 0,
      'appliance_model' => {
        'id' => 'built_in_combi_microwave_595', 'version' => 1,
        'source' => 'module_override'
      }
    )

    normalized = R.normalize_module(entry, 0)

    assert_equal 'oven', normalized['kind']
    assert_equal 'oven_housing', normalized['front']
    assert_equal 'built_in_combi_microwave_595',
                 normalized['appliance_model']['id']
    assert_equal 'module_override', normalized['appliance_model']['source']
  end

  def test_exact_combi_reference_rejects_the_wrong_oven_host
    base = base_module(
      'OV1', 'A', 'oven', 'oven_housing', 600,
      'drawers' => 1, 'shelves' => 0,
      'appliance_model' => {
        'id' => 'built_in_combi_microwave_595', 'version' => 1
      }
    )

    width_error = assert_raises(ArgumentError) do
      R.normalize_module(base.merge('width_mm' => 599), 0)
    end
    assert_match(/exactly 600 mm wide/, width_error.message)

    depth_error = assert_raises(ArgumentError) do
      R.normalize_module(base.merge('depth_mm' => 568), 0)
    end
    assert_match(/at least 569 mm overall/, depth_error.message)

    stack_error = assert_raises(ArgumentError) do
      R.normalize_module(base.merge('front' => 'oven_micro'), 0)
    end
    assert_match(/only as a tall oven housing/, stack_error.message)
  end

  def test_legacy_generic_refrigerator_matches_the_builders_nominal_width_range
    entry = base_module(
      'RF1', 'A', 'refrigeration', 'fridge_freezer', 595,
      'level' => 'tall', 'height_mm' => 2080, 'depth_mm' => 619,
      'drawers' => 0, 'shelves' => 0,
      'occupies_levels' => %w[base wall],
      'appliance_model' => { 'id' => 'generic_fridge_600', 'version' => 1 }
    )

    error = assert_raises(ArgumentError) do
      R.normalize_module(entry, 0)
    end

    assert_match(/must be 600 mm wide/, error.message)
    entry['width_mm'] = 596
    assert_equal 596.0, R.normalize_module(entry, 0)['width_mm']
  end

  def test_integrated_refrigerator_checks_the_real_configured_host_cavity
    entry = base_module(
      'RF1', 'A', 'refrigeration', 'fridge_freezer', 600,
      'level' => 'tall', 'height_mm' => 2080, 'depth_mm' => 619,
      'drawers' => 0, 'shelves' => 0,
      'occupies_levels' => %w[base wall],
      'appliance_model' => {
        'id' => 'integrated_fridge_freezer_540', 'version' => 1
      }
    )

    assert_equal 'integrated_fridge_freezer_540',
                 R.normalize_module(entry, 0, dimensions)['appliance_model']['id']

    tall_plinth = dimensions.merge('plinth_height_mm' => 207)
    cavity_error = assert_raises(ArgumentError) do
      R.normalize_module(entry, 0, tall_plinth)
    end
    assert_match(/clear refrigerator cavity/, cavity_error.message)

    thick_front = dimensions.merge('front_thickness_mm' => 30)
    depth_error = assert_raises(ArgumentError) do
      R.normalize_module(entry, 0, thick_front)
    end
    assert_match(/carcass depth/, depth_error.message)

    thick_carcass = dimensions.merge('carcass_thickness_mm' => 30)
    side_error = assert_raises(ArgumentError) do
      R.normalize_module(entry, 0, thick_carcass)
    end
    assert_match(/needs at least 2 mm per side/, side_error.message)
  end

  def test_builder_owned_product_fronts_materialize_missing_model_references
    entries = [
      [base_module('RF1', 'A', 'refrigeration', 'fridge_freezer', 600,
                   'level' => 'tall', 'height_mm' => 2080,
                   'occupies_levels' => %w[base wall], 'shelves' => 0),
       'appliance_model', 'integrated_fridge_freezer_540'],
      [base_module('OV1', 'A', 'oven', 'oven_housing', 600,
                   'drawers' => 1, 'shelves' => 0),
       'appliance_model', 'generic_oven_600'],
      [base_module('DW1', 'A', 'dishwasher', 'built_in_dishwasher_598', 600,
                   'shelves' => 0),
       'appliance_model', 'generic_dishwasher_598'],
      [wall_module('H1', 'A', 'storage', 'hood_wall_low', 600, nil),
       'hood_model', 'generic_hood_wall_low'],
      [base_module('W1', 'A', 'waste', 'pullout_waste_sorting_600', 600,
                   'drawers' => 2, 'shelves' => 0),
       'waste_model', 'generic_waste_sorting_40l'],
      [base_module('SW1', 'A', 'sink', 'under_sink_waste_sorting_600', 600,
                   'drawers' => 1, 'shelves' => 0),
       'waste_model', 'generic_under_sink_waste_20l']
    ]

    entries.each_with_index do |(entry, key, expected), index|
      normalized = R.normalize_module(
        entry, index, dimensions, build_settings
      )
      assert_equal expected, normalized[key]['id']
      assert_equal 'implicit_builder_product', normalized[key]['source']
    end
  end

  def test_fixed_product_storage_counts_are_canonicalized_to_built_geometry
    fridge = base_module(
      'RF1', 'A', 'refrigeration', 'fridge_freezer', 600,
      'level' => 'tall', 'height_mm' => 2080,
      'drawers' => 8, 'shelves' => 6,
      'occupies_levels' => %w[base wall]
    )
    normalized = R.normalize_module(fridge, 0, dimensions, build_settings)
    assert_equal [0, 0], normalized.values_at('drawers', 'shelves')

    waste = base_module(
      'W1', 'A', 'waste', 'pullout_waste_sorting_600', 600,
      'drawers' => 8, 'shelves' => 6
    )
    normalized = R.normalize_module(waste, 0, dimensions, build_settings)
    assert_equal [2, 0], normalized.values_at('drawers', 'shelves')
  end

  def test_integrated_refrigerator_requires_real_shelf_and_plinth_ventilation
    entry = base_module(
      'RF1', 'A', 'refrigeration', 'fridge_freezer', 600,
      'level' => 'tall', 'height_mm' => 2080, 'depth_mm' => 619,
      'drawers' => 0, 'shelves' => 0,
      'occupies_levels' => %w[base wall]
    )

    thick_sides = dimensions.merge('carcass_thickness_mm' => 25)
    shelf_error = assert_raises(ArgumentError) do
      R.normalize_module(entry, 0, thick_sides, build_settings(thick_sides))
    end
    assert_match(/ventilated support shelf/, shelf_error.message)

    low_plinth = dimensions.merge('plinth_height_mm' => 64)
    plinth_error = assert_raises(ArgumentError) do
      R.normalize_module(entry, 0, low_plinth, build_settings(low_plinth))
    end
    assert_match(/intake grille/, plinth_error.message)

    normalized = R.normalize_module(
      entry, 0, low_plinth, build_settings(low_plinth, 'base' => 'legs')
    )
    assert_equal 'integrated_fridge_freezer_540',
                 normalized['appliance_model']['id']
  end

  def test_cooktop_and_integrated_hood_fit_use_configured_panel_and_back_thickness
    hob = base_module(
      'HB1', 'A', 'hob', 'door', 600,
      'cooktop_model' => { 'id' => 'generic_gas_hob_600', 'version' => 1 }
    )
    thick_hob_sides = dimensions.merge('carcass_thickness_mm' => 23)
    hob_error = assert_raises(ArgumentError) do
      R.normalize_module(
        hob, 0, thick_hob_sides, build_settings(thick_hob_sides)
      )
    end
    assert_match(/clear width/, hob_error.message)

    hood = wall_module('H1', 'A', 'storage', 'hood_wall_low', 600, nil)
    hood['hood_model'] = { 'id' => 'generic_hood_wall_low', 'version' => 1 }
    thick_hood_sides = dimensions.merge('carcass_thickness_mm' => 19)
    side_error = assert_raises(ArgumentError) do
      R.normalize_module(
        hood, 0, thick_hood_sides, build_settings(thick_hood_sides)
      )
    end
    assert_match(/clear body width/, side_error.message)

    deep_front = dimensions.merge('front_thickness_mm' => 30)
    back_error = assert_raises(ArgumentError) do
      R.normalize_module(
        hood, 0, deep_front,
        build_settings(deep_front, 'back_thickness' => 20)
      )
    end
    assert_match(/clear housing depth/, back_error.message)
  end

  def test_oven_contract_matches_builder_width_depth_opening_and_height_rules
    oven = base_module(
      'OV1', 'A', 'oven', 'oven_housing', 600,
      'drawers' => 1, 'shelves' => 0
    )
    width_error = assert_raises(ArgumentError) do
      R.normalize_module(oven.merge('width_mm' => 605), 0, dimensions,
                         build_settings)
    end
    assert_match(/exactly 600 mm wide/, width_error.message)

    thick_sides = dimensions.merge('carcass_thickness_mm' => 22)
    opening_error = assert_raises(ArgumentError) do
      R.normalize_module(oven, 0, thick_sides, build_settings(thick_sides))
    end
    assert_match(/oven opening width/, opening_error.message)

    thick_front = dimensions.merge('front_thickness_mm' => 30)
    depth_error = assert_raises(ArgumentError) do
      R.normalize_module(
        oven.merge('depth_mm' => 599), 0, thick_front,
        build_settings(thick_front)
      )
    end
    assert_match(/oven carcass depth/, depth_error.message)

    tall = oven.merge(
      'level' => 'tall', 'height_mm' => 1428,
      'occupies_levels' => %w[base wall]
    )
    height_error = assert_raises(ArgumentError) do
      R.normalize_module(tall, 0, dimensions, build_settings)
    end
    assert_match(/tall oven body height/, height_error.message)

    tight_cooktop = oven.merge(
      'cooktop_model' => { 'id' => 'generic_gas_hob_600', 'version' => 1 }
    )
    thin_worktop = dimensions.merge('worktop_thickness_mm' => 10)
    drawer_error = assert_raises(ArgumentError) do
      R.normalize_module(
        tight_cooktop, 0, thin_worktop,
        build_settings(thin_worktop, 'cooktop_oven_gap' => 50)
      )
    end
    assert_match(/drawer below/, drawer_error.message)
  end

  def test_dishwasher_waste_and_bar_fridge_use_effective_construction_clearances
    dishwasher = base_module(
      'DW1', 'A', 'dishwasher', 'built_in_dishwasher_598', 600,
      'drawers' => 0, 'shelves' => 0
    )
    thick_front = dimensions.merge('front_thickness_mm' => 30)
    dishwasher_error = assert_raises(ArgumentError) do
      R.normalize_module(
        dishwasher.merge('depth_mm' => 599), 0, thick_front,
        build_settings(thick_front)
      )
    end
    assert_match(/dishwasher opening depth/, dishwasher_error.message)

    under_sink = base_module(
      'SW1', 'A', 'sink', 'under_sink_waste_sorting_600', 600,
      'drawers' => 1, 'shelves' => 0
    )
    waste_error = assert_raises(ArgumentError) do
      R.normalize_module(
        under_sink.merge('depth_mm' => 597), 0, thick_front,
        build_settings(thick_front, 'back_thickness' => 20)
      )
    end
    assert_match(/clear depth for waste/, waste_error.message)

    pullout = base_module(
      'W1', 'A', 'waste', 'pullout_waste_sorting_600', 600,
      'drawers' => 2, 'shelves' => 0
    )
    thick_sides = dimensions.merge('carcass_thickness_mm' => 26)
    width_error = assert_raises(ArgumentError) do
      R.normalize_module(
        pullout, 0, thick_sides, build_settings(thick_sides)
      )
    end
    assert_match(/clear width for waste/, width_error.message)

    bar = base_module(
      'BF1', 'A', 'refrigeration', 'under_counter_fridge', 500,
      'height_mm' => 700, 'depth_mm' => 500
    )
    normalized = R.normalize_module(
      bar, 0, thick_front, build_settings(thick_front)
    )
    assert_equal 610.0, normalized['depth_mm']
  end

  def test_pullout_pantry_contract_rejects_builder_invalid_custom_hosts
    pantry = base_module(
      'P1', 'A', 'storage', 'pantry_pullout', 400,
      'level' => 'tall', 'height_mm' => 2080, 'depth_mm' => 619,
      'drawers' => 0, 'shelves' => 0,
      'occupies_levels' => %w[base wall]
    )
    assert_equal 'pantry_pullout',
                 R.normalize_module(pantry, 0, dimensions, build_settings)['front']

    depth_error = assert_raises(ArgumentError) do
      R.normalize_module(
        pantry.merge('depth_mm' => 551), 0, dimensions, build_settings
      )
    end
    assert_match(/clear internal depth/, depth_error.message)

    height_error = assert_raises(ArgumentError) do
      R.normalize_module(
        pantry.merge('height_mm' => 2381), 0, dimensions, build_settings
      )
    end
    assert_match(/900-2300 mm/, height_error.message)
  end

  def test_structural_front_identity_and_envelopes_are_rejected_before_build
    blind = base_module('BC1', 'A', 'blind_corner', 'blind', 1270)
    assert_equal 'blind_corner',
                 R.normalize_module(blind, 0, dimensions, build_settings)['kind']

    wrong_kind = assert_raises(ArgumentError) do
      R.normalize_module(
        blind.merge('kind' => 'storage'), 0, dimensions, build_settings
      )
    end
    assert_match(/blind geometry must use kind blind_corner/, wrong_kind.message)

    wrong_front = assert_raises(ArgumentError) do
      R.normalize_module(
        blind.merge('front' => 'door'), 0, dimensions, build_settings
      )
    end
    assert_match(/must use the blind front/, wrong_front.message)

    narrow = assert_raises(ArgumentError) do
      R.normalize_module(
        blind.merge('width_mm' => 868), 0, dimensions, build_settings
      )
    end
    assert_match(/blind-corner envelope needs at least 869/, narrow.message)
  end

  def test_plain_pantry_front_is_tall_storage_with_a_buildable_body
    pantry = base_module(
      'P1', 'A', 'storage', 'pantry', 400,
      'level' => 'tall', 'height_mm' => 2080,
      'drawers' => 2,
      'occupies_levels' => %w[base wall]
    )
    assert_equal 'pantry',
                 R.normalize_module(pantry, 0, dimensions, build_settings)['front']

    base_error = assert_raises(ArgumentError) do
      R.normalize_module(
        pantry.merge('level' => 'base', 'occupies_levels' => nil),
        0, dimensions, build_settings
      )
    end
    assert_match(/pantry front only as tall storage/, base_error.message)

    short_error = assert_raises(ArgumentError) do
      R.normalize_module(
        pantry.merge('height_mm' => 979), 0, dimensions, build_settings
      )
    end
    assert_match(/needs at least 900 mm/, short_error.message)

    width_error = assert_raises(ArgumentError) do
      R.normalize_module(
        pantry.merge('width_mm' => 149), 0, dimensions, build_settings
      )
    end
    assert_match(/at least 150 mm wide/, width_error.message)
  end

  def test_generic_carcass_envelope_cannot_collapse_around_construction_parts
    cabinet = base_module('N1', 'A', 'storage', 'door', 600)

    width_error = assert_raises(ArgumentError) do
      R.normalize_module(
        cabinet.merge('width_mm' => 55), 0, dimensions, build_settings
      )
    end
    assert_match(/too narrow for its two carcass sides/, width_error.message)

    height_error = assert_raises(ArgumentError) do
      R.normalize_module(
        cabinet.merge('height_mm' => 135), 0, dimensions, build_settings
      )
    end
    assert_match(/too little carcass body height/, height_error.message)

    depth_error = assert_raises(ArgumentError) do
      R.normalize_module(
        cabinet.merge('depth_mm' => 53), 0, dimensions, build_settings
      )
    end
    assert_match(/too little carcass depth/, depth_error.message)

    open_gap = cabinet.merge(
      'kind' => 'filler', 'front' => 'open', 'width_mm' => 1,
      'height_mm' => 1, 'depth_mm' => 1
    )
    assert_equal 'open',
                 R.normalize_module(open_gap, 0, dimensions, build_settings)['front']
  end

  def test_retired_combi_reference_migrates_to_the_combi_microwave_article
    entry = base_module(
      'OV1', 'A', 'oven', 'oven_housing', 600,
      'drawers' => 1, 'shelves' => 0,
      'appliance_model' => {
        'id' => 'generic_combi_microwave_595', 'version' => 1,
        'source' => 'saved_configuration'
      }
    )

    normalized = R.normalize_module(entry, 0)

    assert_equal 'built_in_combi_microwave_595',
                 normalized['appliance_model']['id']
    assert_equal 'saved_configuration',
                 normalized['appliance_model']['source']
  end

  # The map's own example must satisfy the parser built from the map. If this
  # fails, the document and the implementation have drifted.
  def test_the_maps_published_example_parses
    skip 'research map not present' unless File.exist?(MAP_PATH)

    blocks = File.read(MAP_PATH, encoding: 'UTF-8').scan(/```json\n(.*?)\n```/m).map(&:first)
    published = blocks.detect { |b| b.include?('"schema_id"') }
    refute_nil published, 'section 10.3 example not found in the map'

    result = R.parse(published)
    assert_equal 2, result['recipe_version']
    assert_equal 14, result['modules'].length
  end

  # --- dispatch (map 10.5) -------------------------------------------------

  def test_scenario_33_unknown_future_version_is_refused
    message = refusal { |doc| doc['recipe_version'] = 3 }
    assert_match(/Unsupported/, message)
    assert_match(/version 2/, message)
  end

  def test_unknown_family_is_refused
    message = refusal { |doc| doc['schema_id'] = 'kcs.island_recipe' }
    assert_match(/Unknown recipe family/, message)
  end

  def test_missing_schema_id_is_refused
    message = refusal { |doc| doc.delete('schema_id') }
    assert_match(/missing schema_id/, message)
  end

  def test_legacy_v1_is_detected_and_deferred_to_migration
    legacy = { 'recipe_version' => 1, 'category' => 'Auto Kitchen', 'run_length' => 3000,
               'seed' => 42, 'fridge_side' => 'left', 'sink_gap' => 'adjacent',
               'modules' => [{ 'id' => 'A1' }] }
    assert R.legacy_v1?(legacy)

    error = assert_raises(ArgumentError) { R.parse(legacy) }
    assert_match(/legacy Auto v1/, error.message)
    assert_match(/migrated/, error.message)
  end

  def test_a_v2_recipe_is_not_mistaken_for_legacy
    refute R.legacy_v1?(recipe)
  end

  def test_version_1_without_the_v1_shape_is_not_legacy
    refute R.legacy_v1?('recipe_version' => 1, 'category' => 'Auto Kitchen')
  end

  # --- frame and orientation ----------------------------------------------

  def test_unresolved_transforms_are_refused
    message = refusal { |doc| doc['coordinate_frame']['transforms_resolved'] = false }
    assert_match(/transforms_resolved must be true/, message)
  end

  def test_scenario_46_builder_must_not_reapply_a_resolved_transform
    message = refusal { |doc| doc['orientation']['builder_must_reapply'] = true }
    assert_match(/mirror the layout again/, message)
  end

  def test_orientation_reapply_flag_must_be_a_boolean
    message = refusal { |doc| doc['orientation']['builder_must_reapply'] = 'true' }
    assert_match(/orientation.builder_must_reapply must be true or false/, message)
  end

  def test_orientation_rotation_and_mirror_values_are_typed_and_finite
    message = refusal { |doc| doc['orientation']['requested_rotation_deg'] = false }
    assert_match(/requested_rotation_deg must be numeric/, message)

    message = refusal { |doc| doc['orientation']['requested_rotation_deg'] = '  ' }
    assert_match(/requested_rotation_deg must be numeric/, message)

    message = refusal { |doc| doc['orientation']['requested_rotation_deg'] = Float::NAN }
    assert_match(/requested_rotation_deg must be finite/, message)

    message = refusal { |doc| doc['orientation']['requested_mirror'] = 'false' }
    assert_match(/requested_mirror must be true or false/, message)

    doc = recipe
    doc['orientation']['requested_rotation_deg'] = '90'
    normalized = R.parse(doc)
    assert_equal 90.0, normalized['orientation']['requested_rotation_deg']
  end

  def test_non_millimetre_units_are_refused
    message = refusal { |doc| doc['coordinate_frame']['units'] = 'in' }
    assert_match(/units must be mm/, message)
  end

  # --- modules -------------------------------------------------------------

  def test_empty_module_array_is_refused
    message = refusal { |doc| doc['modules'] = [] }
    assert_match(/non-empty/, message)
  end

  def test_scenario_97_unknown_kind_is_refused
    message = refusal { |doc| find_module(doc, 'A2')['kind'] = 'sideboard' }
    assert_match(/Unknown module kind/, message)
  end

  def test_scenario_97_unknown_front_is_refused
    message = refusal { |doc| find_module(doc, 'A2')['front'] = 'shoji' }
    assert_match(/Unknown front/, message)
  end

  def test_scenario_98_hob_at_wall_level_is_refused
    message = refusal do |doc|
      find_module(doc, 'B2')['level'] = 'wall'
    end
    assert_match(/cannot occupy level wall/, message)
  end

  def test_duplicate_module_ids_are_refused
    message = refusal { |doc| find_module(doc, 'A2')['id'] = 'A3' }
    assert_match(/Duplicate module id/, message)
  end

  def test_tall_module_must_declare_occupies_levels
    message = refusal { |doc| find_module(doc, 'A1').delete('occupies_levels') }
    assert_match(/must declare occupies_levels/, message)
  end

  def test_tall_module_with_wrong_occupies_levels_is_refused
    message = refusal { |doc| find_module(doc, 'A1')['occupies_levels'] = ['base'] }
    assert_match(/must declare occupies_levels/, message)
  end

  def test_fixed_freestanding_fridge_front_round_trips_as_a_tall_module
    module_entry = {
      'id' => 'RF1', 'run_id' => 'A', 'level' => 'tall',
      'kind' => 'refrigeration', 'front' => 'freestanding_fridge_836',
      'width_mm' => 836, 'height_mm' => 1780, 'depth_mm' => 702,
      'drawers' => 0, 'shelves' => 0,
      'occupies_levels' => %w[base wall]
    }

    normalized = R.normalize_module(module_entry, 0)
    assert_equal 'freestanding_fridge_836', normalized['front']
    assert_equal 'tall', normalized['level']
    assert_equal %w[base wall], normalized['occupies_levels']
    # 836 mm appliance + 2 x 50 mm ventilation gap = 936 mm planning width.
    assert_equal [936.0, 1780.0, 702.0],
                 %w[width_mm height_mm depth_mm].map { |key| normalized[key] }
  end

  def test_fixed_freestanding_fridge_canonicalizes_a_stale_base_payload
    normalized = R.normalize_module(
      {
        'id' => 'RF1', 'run_id' => 'A', 'level' => 'base',
        'kind' => 'refrigeration', 'front' => 'freestanding_fridge_836',
        'width_mm' => 836, 'height_mm' => 1780, 'depth_mm' => 702,
        'drawers' => 0, 'shelves' => 0
      },
      0
    )

    assert_equal 'tall', normalized['level']
    assert_equal %w[base wall], normalized['occupies_levels']
  end

  def test_fixed_836_freestanding_fridge_canonicalizes_a_stale_product_envelope
    normalized = R.normalize_module(
      {
        'id' => 'RF1', 'run_id' => 'A', 'level' => 'base',
        'kind' => 'refrigeration', 'front' => 'freestanding_fridge_836',
        # A hand-authored or old payload must not change the purchased
        # appliance's physical envelope while the planning slot is rebuilt.
        'width_mm' => 1200, 'height_mm' => 2280, 'depth_mm' => 900,
        'drawers' => 4, 'shelves' => 2
      },
      0
    )

    assert_equal [936.0, 1780, 702],
                 %w[width_mm height_mm depth_mm].map { |key| normalized[key] }
    assert_equal 0, normalized['drawers']
    assert_equal 0, normalized['shelves']
  end

  def test_bottom_freezer_reserves_both_bands_and_the_real_air_gaps
    normalized = R.normalize_module({
      'id' => 'BF1', 'run_id' => 'A', 'level' => 'base', 'kind' => 'refrigeration',
      'front' => 'freestanding_fridge_bottom_freezer_595',
      'width_mm' => 600, 'height_mm' => 2280, 'depth_mm' => 619,
      'drawers' => 4, 'shelves' => 2
    }, 0)
    assert_equal 'tall', normalized['level']
    assert_equal [695.0, 1900.0, 650.0], normalized.values_at('width_mm', 'height_mm', 'depth_mm')
    assert_equal %w[base wall], normalized['occupies_levels']
    assert_equal [0, 0], normalized.values_at('drawers', 'shelves')
    product = KitchenCrafter::LayoutContract.fixed_fridge_spec_for_front(normalized['front'])
    assert_equal 'bottom_freezer_595', product['module_model']
    assert_equal 595, product['appliance_width_mm']
  end

  def test_top_freezer_700_canonicalizes_its_exact_product_envelope
    normalized = R.normalize_module(
      {
        'id' => 'LG1', 'run_id' => 'A', 'level' => 'base',
        'kind' => 'refrigeration',
        'front' => 'freestanding_fridge_top_freezer_700',
        'width_mm' => 600, 'height_mm' => 2280, 'depth_mm' => 619,
        'drawers' => 4, 'shelves' => 2
      },
      0
    )

    assert_equal 'tall', normalized['level']
    # 700 mm appliance + 2 x 50 mm ventilation gap = 800 mm planning width.
    assert_equal [800.0, 1845.0, 725.0],
                 %w[width_mm height_mm depth_mm].map { |key| normalized[key] }
    assert_equal %w[base wall], normalized['occupies_levels']
    assert_equal 0, normalized['drawers']
    assert_equal 0, normalized['shelves']
  end

  def test_fixed_freestanding_cooker_canonicalizes_its_exact_floor_product
    normalized = R.normalize_module(
      {
        'id' => 'FC1', 'run_id' => 'A', 'level' => 'tall',
        'kind' => 'oven', 'front' => 'freestanding_cooker_600',
        'width_mm' => 800, 'height_mm' => 2280, 'depth_mm' => 750,
        'drawers' => 5, 'shelves' => 7,
        'appliance_model' => { 'id' => 'generic_oven_600', 'version' => 1 },
        'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 },
        'waste_model' => { 'id' => 'generic_waste_sorting_40l', 'version' => 1 }
      },
      0
    )

    assert_equal 'freestanding_cooker_600', normalized['front']
    assert_equal 'oven', normalized['kind']
    assert_equal 'base', normalized['level']
    assert_equal [600.0, 900.0, 600.0],
                 %w[width_mm height_mm depth_mm].map { |key| normalized[key] }
    assert_equal 0, normalized['drawers']
    assert_equal 0, normalized['shelves']
    refute normalized.key?('appliance_model')
    refute normalized.key?('fixture_model')
    refute normalized.key?('waste_model')
  end

  def test_fixed_freestanding_cooker_rejects_a_non_oven_role
    error = assert_raises(ArgumentError) do
      R.normalize_module(
        {
          'id' => 'FC1', 'run_id' => 'A', 'level' => 'base',
          'kind' => 'storage', 'front' => 'freestanding_cooker_600',
          'width_mm' => 600, 'height_mm' => 900, 'depth_mm' => 600,
          'drawers' => 0, 'shelves' => 0
        },
        0
      )
    end

    assert_match(/fixed cooker must use kind oven/, error.message)
  end

  def test_fixed_washing_machine_canonicalizes_its_exact_floor_product
    normalized = R.normalize_module(
      {
        'id' => 'WM1', 'run_id' => 'A', 'level' => 'tall',
        'kind' => 'laundry', 'front' => 'freestanding_washing_machine_600',
        'width_mm' => 800, 'height_mm' => 2280, 'depth_mm' => 750,
        'drawers' => 5, 'shelves' => 7,
        'appliance_model' => { 'id' => 'generic_oven_600', 'version' => 1 },
        'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 },
        'cooktop_model' => { 'id' => 'generic_gas_hob_600', 'version' => 1 },
        'waste_model' => { 'id' => 'generic_waste_sorting_40l', 'version' => 1 }
      },
      0
    )

    assert_equal 'freestanding_washing_machine_600', normalized['front']
    assert_equal 'laundry', normalized['kind']
    assert_equal 'base', normalized['level']
    assert_equal [600.0, 850.0, 659.0],
                 %w[width_mm height_mm depth_mm].map { |key| normalized[key] }
    assert_equal 0, normalized['drawers']
    assert_equal 0, normalized['shelves']
    %w[appliance_model fixture_model cooktop_model waste_model].each do |key|
      refute normalized.key?(key)
    end
  end

  def test_fixed_washing_machine_rejects_a_non_laundry_role
    error = assert_raises(ArgumentError) do
      R.normalize_module(
        {
          'id' => 'WM1', 'run_id' => 'A', 'level' => 'base',
          'kind' => 'storage', 'front' => 'freestanding_washing_machine_600',
          'width_mm' => 600, 'height_mm' => 850, 'depth_mm' => 659,
          'drawers' => 0, 'shelves' => 0
        },
        0
      )
    end

    assert_match(/fixed washing machine must use kind laundry/, error.message)
  end

  def test_fixed_freestanding_cooker_rejects_a_second_cooktop
    error = assert_raises(ArgumentError) do
      R.normalize_module(
        {
          'id' => 'FC1', 'run_id' => 'A', 'level' => 'base',
          'kind' => 'oven', 'front' => 'freestanding_cooker_600',
          'width_mm' => 600, 'height_mm' => 900, 'depth_mm' => 600,
          'drawers' => 0, 'shelves' => 0,
          'cooktop_model' => { 'id' => 'generic_gas_hob_600', 'version' => 1 }
        },
        0
      )
    end

    assert_match(/complete freestanding cooker/, error.message)
  end

  def test_wall_span_over_a_base_labeled_freestanding_fridge_is_refused
    message = refusal do |doc|
      entry = find_module(doc, 'A2')
      entry['kind'] = 'refrigeration'
      entry['front'] = 'freestanding_fridge_836'
      entry['level'] = 'base'
      entry.delete('occupies_levels')
      # A7 used to mirror A2 as an ordinary base cabinet. Remove that stale
      # alignment pointer so this regression reaches the physical span check.
      find_module(doc, 'A7')['mirrors_base_module_id'] = nil
      # The fixed refrigerator reserves a 936 mm planning slot. Widen the
      # owning base band just enough to keep this fixture valid so the test
      # reaches the intended wall-band overlap assertion below.
      find_run(doc, 'A')['clear_length_mm'] = 3416
      find_run(doc, 'A')['levels']['wall']['spans_mm'] = [[680, 2480], [2480, 3416]]
      find_run(doc, 'A')['levels']['wall']['reservations'] = [
        { 'code' => 'TALL_UNIT', 'interval_mm' => [2816, 3416], 'over_module_id' => 'A2' }
      ]
    end

    assert_match(/overlaps tall module A2/, message)
    assert_match(/occupy both base and wall bands/, message)
  end

  def test_a_tall_module_is_listed_in_the_base_band
    result = R.normalize(recipe)
    run = result['runs'].detect { |r| r['id'] == 'A' }
    assert_includes run['levels']['base']['module_ids_start_to_end'], 'A1'
    refute_includes run['levels']['wall']['module_ids_start_to_end'], 'A1'
  end

  def test_module_listed_in_the_wrong_band_is_refused
    message = refusal do |doc|
      run = find_run(doc, 'A')
      run['levels']['base']['module_ids_start_to_end'] = %w[A4 A3 A2 A1 A5]
    end
    assert_match(/belongs to the wall band/, message)
  end

  def test_module_listed_by_no_run_is_refused
    message = refusal do |doc|
      run = find_run(doc, 'B')
      run['levels']['wall']['module_ids_start_to_end'] = %w[B6 B4]
      run['levels']['wall']['spans_mm'] = [[680, 1480]]
    end
    assert_match(/not listed by any run level/, message)
  end

  def test_module_listed_twice_is_refused
    message = refusal do |doc|
      find_run(doc, 'B')['levels']['base']['module_ids_start_to_end'] = %w[B3 B2 B1 A2]
    end
    assert_match(/more than one run level/, message)
  end

  def test_unknown_module_id_in_a_level_is_refused
    message = refusal do |doc|
      find_run(doc, 'B')['levels']['base']['module_ids_start_to_end'] = %w[B3 B2 ZZ]
    end
    assert_match(/unknown module/, message)
  end

  # --- mirrors_base_module_id (map 10.6.6) ---------------------------------

  def test_mirror_pointing_at_a_wall_module_is_refused
    message = refusal { |doc| find_module(doc, 'A5')['mirrors_base_module_id'] = 'A6' }
    assert_match(/not a base module/, message)
  end

  def test_mirror_pointing_at_another_run_is_refused
    message = refusal { |doc| find_module(doc, 'A5')['mirrors_base_module_id'] = 'B3' }
    assert_match(/different run/, message)
  end

  def test_mirror_pointing_at_nothing_is_refused
    message = refusal { |doc| find_module(doc, 'A5')['mirrors_base_module_id'] = 'ZZ' }
    assert_match(/mirrors unknown module/, message)
  end

  def test_a_base_module_cannot_mirror
    message = refusal { |doc| find_module(doc, 'A2')['mirrors_base_module_id'] = 'A3' }
    assert_match(/not a wall module/, message)
  end

  # --- band consumption ----------------------------------------------------

  def test_base_band_must_consume_the_run_exactly
    message = refusal { |doc| find_module(doc, 'A4')['width_mm'] = 500 }
    assert_match(/base modules total/, message)
  end

  def test_wall_span_must_be_consumed_exactly
    message = refusal { |doc| find_module(doc, 'A5')['width_mm'] = 500 }
    assert_match(/not consumed exactly/, message)
  end

  def test_custom_base_and_upstand_cannot_intersect_the_wall_band
    tall_base = recipe
    find_module(tall_base, 'A4')['height_mm'] = 1_600
    error = assert_raises(ArgumentError) { R.parse(tall_base) }
    assert_match(/A4 and A5 overlap physically.*overlapping vertical envelopes/,
                 error.message)

    tall_upstand = recipe
    find_module(tall_upstand, 'A4')['finishing_parts'] = {
      'left_side' => 'none', 'right_side' => 'none',
      'panel_thickness_mm' => 19, 'upstand' => true,
      'upstand_height_mm' => 600, 'upstand_thickness_mm' => 20
    }
    error = assert_raises(ArgumentError) { R.parse(tall_upstand) }
    assert_match(/A4 and A5 overlap physically.*overlapping vertical envelopes/,
                 error.message)
  end

  def test_wall_module_that_fits_in_no_span_is_refused
    message = refusal do |doc|
      run = find_run(doc, 'B')
      run['levels']['wall']['spans_mm'] = [[680, 1480]]
      run['levels']['wall']['module_ids_start_to_end'] = %w[B6 B4 B5]
    end
    assert_match(/fit in no span/, message)
  end

  def test_span_outside_the_wall_band_is_refused
    message = refusal do |doc|
      find_run(doc, 'A')['levels']['wall']['spans_mm'] = [[400, 2480]]
    end
    assert_match(/outside its wall band/, message)
  end

  def test_span_overlapping_a_reservation_is_refused
    message = refusal do |doc|
      run = find_run(doc, 'A')
      run['levels']['wall']['spans_mm'] = [[680, 2600]]
    end
    assert_match(/overlaps reservation TALL_UNIT/, message)
  end

  def test_overlapping_spans_are_refused
    message = refusal do |doc|
      find_run(doc, 'B')['levels']['wall']['spans_mm'] = [[680, 1480], [1000, 2680]]
    end
    assert_match(/ascending and disjoint/, message)
  end

  # --- alignment (map 10.6.3) ----------------------------------------------

  def test_recorded_achieved_must_match_the_geometry
    message = refusal do |doc|
      find_run(doc, 'A')['levels']['wall']['alignment']['achieved'] = 'partial'
    end
    assert_match(/records alignment achieved/, message)
    assert_match(/compute to "full"/, message)
  end

  def test_a_wall_boundary_off_the_base_seams_computes_to_partial
    doc = recipe
    run = find_run(doc, 'A')
    # Re-cut the band so a seam lands at 980, which is no base seam.
    run['levels']['wall']['module_ids_start_to_end'] = %w[A8 A5 A6 A7]
    find_module(doc, 'A8')['width_mm'] = 300
    find_module(doc, 'A5')['width_mm'] = 300
    run['levels']['wall']['alignment']['achieved'] = 'partial'

    result = R.normalize(doc)
    normalized = result['runs'].detect { |r| r['id'] == 'A' }
    assert_equal 'partial', normalized['levels']['wall']['alignment']['achieved']
  end

  def test_unknown_alignment_policy_is_refused
    message = refusal do |doc|
      find_run(doc, 'A')['levels']['wall']['alignment']['policy'] = 'vibes'
    end
    assert_match(/unknown alignment policy/, message)
  end

  def test_unknown_exception_code_is_refused
    message = refusal do |doc|
      find_run(doc, 'A')['levels']['wall']['alignment']['exceptions'] =
        [{ 'code' => 'BECAUSE', 'resolution' => 'upper_filler' }]
    end
    assert_match(/unknown alignment exception/, message)
  end

  def test_alignment_exceptions_must_be_an_array_when_present
    message = refusal do |doc|
      find_run(doc, 'A')['levels']['wall']['alignment']['exceptions'] = false
    end
    assert_match(/alignment exceptions must be an array/, message)
  end

  def test_unknown_reservation_code_is_refused
    message = refusal do |doc|
      find_run(doc, 'A')['levels']['wall']['reservations'] =
        [{ 'code' => 'MAGIC', 'interval_mm' => [2480, 3080] }]
    end
    assert_match(/unknown reservation code/, message)
  end

  # --- takeoffs (map 5.9.2) ------------------------------------------------

  def test_scenario_129_corner_takeoff_collision_is_refused
    message = refusal do |doc|
      run = find_run(doc, 'B')
      run['clear_length_mm'] = 1700
      doc['joins'][0]['levels']['base']['takeoff_mm']['B'] = 880
      doc['joins'] << {
        'id' => 'C2', 'type' => 'inside_corner', 'run_ids' => %w[B A],
        'run_ends' => { 'B' => 'end', 'A' => 'end' },
        'levels' => { 'base' => { 'takeoff_mm' => { 'B' => 880, 'A' => 0 } } }
      }
    end
    assert_match(/CORNER_TAKEOFF_COLLISION/, message)
  end

  def test_two_takeoffs_at_the_same_end_are_refused
    message = refusal do |doc|
      doc['joins'][0]['levels']['base']['takeoff_mm']['A'] = 0
      doc['joins'] << {
        'id' => 'C2', 'type' => 'inside_corner', 'run_ids' => %w[A B],
        'run_ends' => { 'A' => 'start', 'B' => 'end' },
        'levels' => { 'base' => { 'takeoff_mm' => { 'A' => 100, 'B' => 0 } } }
      }
    end
    assert_match(/more than one base takeoff at its start end/, message)
  end

  def test_join_referencing_an_unknown_run_is_refused
    message = refusal { |doc| doc['joins'][0]['run_ids'] = %w[A Z] }
    assert_match(/unknown run/, message)
  end

  def test_join_cannot_reference_the_same_run_twice
    message = refusal { |doc| doc['joins'][0]['run_ids'] = %w[A A] }
    assert_match(/must reference two different runs/, message)
  end

  def test_unknown_join_type_is_refused
    message = refusal { |doc| doc['joins'][0]['type'] = 'welded' }
    assert_match(/unknown type/, message)
  end

  def test_join_types_include_the_peninsula_family
    assert_equal %w[inside_corner peninsula_terminal peninsula_tee],
                 KitchenCrafter::LayoutContract::JOIN_TYPES
  end

  # --- island and peninsula rules (map 10.9.3) -----------------------------

  # The wall-level prohibition of revision 3 is now subsumed by the stricter
  # rule that an island declares no levels at all; see
  # test_scenario_111_an_island_run_declares_no_levels below. The wall-level
  # rule itself still governs peninsulas, covered by scenario 149.

  def test_scenario_110_island_run_may_not_declare_a_room_facing_normal
    message = refusal do |doc|
      doc['runs'] << island_run('room_facing_normal' => [0, 1])
    end
    assert_match(/must not declare a room_facing_normal/, message)
  end

  def test_scenario_110_island_run_may_not_participate_in_a_join
    message = refusal do |doc|
      doc['runs'] << island_run
      doc['joins'] << {
        'id' => 'C2', 'type' => 'inside_corner', 'run_ids' => %w[I1 B],
        'run_ends' => { 'I1' => 'start', 'B' => 'end' },
        'levels' => { 'base' => { 'takeoff_mm' => { 'I1' => 0, 'B' => 0 } } }
      }
    end
    assert_match(/island run I1; an island participates in no join/, message)
  end

  # A well-formed island run: composed, not absorbed (map 10.9.3).
  def island_run(overrides = {})
    { 'id' => 'I1', 'kind' => 'island', 'origin_mm' => [1800, 1400],
      'direction' => [1, 0], 'room_facing_normal' => nil, 'clear_length_mm' => 2400,
      'embedded_recipe' => { 'schema_id' => 'kcs.island_recipe', 'recipe_version' => 1 },
      'footprint_mm' => { 'width' => 2400, 'depth' => 900 },
      'clearance_envelope_mm' => { 'front' => 1000, 'back' => 1000,
                                   'left' => 1000, 'right' => 1000 } }.merge(overrides)
  end

  def test_scenario_111_an_island_run_declares_no_levels
    doc = recipe
    doc['runs'] << island_run('levels' => { 'base' => { 'cabinet_depth_mm' => 600,
                                                        'module_ids_start_to_end' => [] } })
    error = assert_raises(ArgumentError) { R.normalize(doc) }
    assert_match(/must not declare levels/, error.message)
    assert_match(/belong to the embedded Island recipe/, error.message)
  end

  def test_a_well_formed_island_run_is_accepted
    doc = recipe
    doc['runs'] << island_run
    result = R.normalize(doc)

    island = result['runs'].detect { |r| r['id'] == 'I1' }
    assert_equal 'island', island['kind']
    assert_equal 'kcs.island_recipe', island['embedded_recipe']['schema_id']
  end

  def test_an_island_run_overlapping_a_wall_footprint_is_refused
    doc = recipe
    doc['runs'] << island_run('origin_mm' => [1000, 100])

    error = assert_raises(ArgumentError) { R.normalize(doc) }
    assert_match(/Island run I1 and module A4 overlap physically/, error.message)
  end

  def test_a_separated_island_run_remains_valid
    doc = recipe
    doc['runs'] << island_run('origin_mm' => [1800, 4000])

    result = R.normalize(doc)
    assert_equal 'island', result['runs'].detect { |run| run['id'] == 'I1' }['kind']
  end

  def test_an_island_run_must_embed_an_island_recipe
    message = refusal { |doc| doc['runs'] << island_run('embedded_recipe' => nil) }
    assert_match(/must carry an embedded_recipe/, message)
    assert_match(/composes the Island family rather than absorbing it/, message)
  end

  def test_an_island_run_may_not_embed_a_foreign_family
    message = refusal do |doc|
      doc['runs'] << island_run('embedded_recipe' => { 'schema_id' => 'kcs.auto_layout_recipe' })
    end
    assert_match(/expected kcs.island_recipe/, message)
  end

  def test_scenario_111_an_island_run_must_publish_a_footprint
    message = refusal { |doc| doc['runs'] << island_run('footprint_mm' => nil) }
    assert_match(/must publish a footprint_mm/, message)
    assert_match(/only geometry the Auto validator may read/, message)
  end

  def test_scenario_111_an_island_run_must_publish_a_clearance_envelope
    message = refusal { |doc| doc['runs'] << island_run('clearance_envelope_mm' => nil) }
    assert_match(/must publish a clearance_envelope_mm/, message)
  end

  def test_island_interface_dimensions_are_finite_bounded_and_complete
    [Float::NAN, Float::INFINITY, -1, R::MAX_LAYOUT_LENGTH_MM + 1, 'wide'].each do |value|
      message = refusal do |doc|
        doc['runs'] << island_run(
          'footprint_mm' => { 'width' => value, 'depth' => 900 }
        )
      end
      assert_match(/Island run I1 footprint width/, message)
    end

    message = refusal do |doc|
      doc['runs'] << island_run(
        'clearance_envelope_mm' => {
          'front' => 1000, 'back' => 1000, 'left' => 1000
        }
      )
    end
    assert_match(/clearance envelope is missing right/, message)

    message = refusal do |doc|
      doc['runs'] << island_run(
        'clearance_envelope_mm' => {
          'front' => Float::NAN, 'back' => 1000, 'left' => 1000, 'right' => 1000
        }
      )
    end
    assert_match(/clearance envelope front must be finite/, message)
  end

  def test_island_interface_dimensions_are_canonicalized
    doc = recipe
    doc['runs'] << island_run(
      'footprint_mm' => { 'width' => '2400.5', 'depth' => '900' },
      'clearance_envelope_mm' => {
        'front' => '1000', 'back' => 1000.25, 'left' => 1000, 'right' => 0
      }
    )
    result = R.normalize(doc)
    island = result['runs'].detect { |run| run['id'] == 'I1' }
    assert_equal({ 'width' => 2400.5, 'depth' => 900.0 }, island['footprint_mm'])
    assert_equal({ 'front' => 1000.0, 'back' => 1000.25,
                   'left' => 1000.0, 'right' => 0.0 },
                 island['clearance_envelope_mm'])
  end

  def test_scenario_149_peninsula_run_may_not_declare_a_wall_level
    message = refusal do |doc|
      run = find_run(doc, 'B')
      run['kind'] = 'peninsula'
    end
    assert_match(/is peninsula and cannot declare a wall level/, message)
  end

  def test_join_level_must_exist_on_every_referenced_run
    message = refusal do |doc|
      find_run(doc, 'B')['levels'].delete('wall')
      doc['joins'][0]['levels']['wall']['takeoff_mm']['B'] = 0
    end
    assert_match(/declares wall on run B, which cannot host that level/, message)
  end

  def test_a_peninsula_without_a_peninsula_join_is_refused
    doc = recipe
    run = find_run(doc, 'B')
    run['kind'] = 'peninsula'
    run['levels'].delete('wall')
    doc['modules'].delete_if { |entry| %w[B4 B5 B6].include?(entry['id']) }
    doc['joins'] = []

    error = assert_raises(ArgumentError) { R.normalize(doc) }
    assert_match(/must participate in a peninsula join/, error.message)
  end

  def test_a_peninsula_with_multiple_peninsula_joins_is_refused
    doc = recipe
    run = find_run(doc, 'B')
    run['kind'] = 'peninsula'
    run['levels'].delete('wall')
    doc['modules'].delete_if { |entry| %w[B4 B5 B6].include?(entry['id']) }
    doc['joins'] = [
      {
        'id' => 'P1', 'type' => 'peninsula_terminal', 'run_ids' => %w[A B],
        'run_ends' => { 'A' => 'start', 'B' => 'start' },
        'levels' => {
          'base' => { 'solution' => 'peninsula_terminal',
                      'takeoff_mm' => { 'A' => 880, 'B' => 0 },
                      'worktop_strategy' => 'single_slab' }
        }
      },
      {
        'id' => 'P2', 'type' => 'peninsula_terminal', 'run_ids' => %w[A B],
        'run_ends' => { 'A' => 'end', 'B' => 'end' },
        'levels' => {
          'base' => { 'solution' => 'peninsula_terminal',
                      'takeoff_mm' => { 'A' => 0, 'B' => 2680 },
                      'worktop_strategy' => 'single_slab' }
        }
      }
    ]

    error = assert_raises(ArgumentError) { R.normalize(doc) }
    assert_match(/must participate in exactly one peninsula join/, error.message)
  end

  # --- dimensions and mounting --------------------------------------------

  def test_missing_resolved_dimension_is_refused
    message = refusal { |doc| doc['build_settings']['resolved_dimensions'].delete('tall_height_mm') }
    assert_match(/Missing required dimension tall_height_mm/, message)
  end

  def test_worktop_thickness_must_agree_between_surfaces_and_dimensions
    message = refusal { |doc| doc['surfaces']['worktop']['thickness_mm'] = 40 }
    assert_match(/disagrees with/, message)
  end

  def test_malformed_surface_worktop_thickness_keeps_the_argument_error_contract
    [{}, [], true, '38mm'].each do |value|
      doc = recipe
      doc['surfaces']['worktop']['thickness_mm'] = value
      error = assert_raises(ArgumentError) { R.normalize(doc) }
      assert_match(/thickness_mm must be numeric/, error.message)
    end
  end

  def test_mount_clearance_below_the_minimum_is_refused
    message = refusal do |doc|
      find_run(doc, 'A')['levels']['wall']['mount_height_mm'] = 1000
    end
    assert_match(/below the 500 mm minimum/, message)
  end

  def test_custom_rows_survive_recipe_normalization
    doc = recipe
    custom = find_module(doc, 'A2')
    custom['front'] = 'custom'
    custom['drawers'] = 0
    custom['rows'] = [
      { 'type' => 'drawer', 'height' => 200 },
      { 'type' => 'door', 'height' => 600, 'shelves' => 2, 'style' => 'glass' }
    ]

    normalized = R.normalize(doc)
    rows = find_module(normalized, 'A2')['rows']
    assert_equal %w[drawer door], rows.map { |row| row['type'] }
    assert_equal [200.0, 600.0], rows.map { |row| row['height'] }
    assert_equal 2, rows[1]['shelves']
    assert_equal 'glass', rows[1]['style']
  end

  def test_recipe_geometry_rejects_non_finite_or_oversized_lengths
    message = refusal do |doc|
      find_run(doc, 'A')['clear_length_mm'] = Float::INFINITY
    end
    assert_match(/no more than 12000 mm/, message)

    message = refusal do |doc|
      find_module(doc, 'A2')['width_mm'] = R::MAX_LAYOUT_LENGTH_MM + 1
    end
    assert_match(/no more than 12000 mm/, message)

    message = refusal do |doc|
      doc['build_settings']['resolved_dimensions']['cabinet_depth_mm'] = Float::INFINITY
    end
    assert_match(/finite and between 0 and 12000 mm/, message)
  end

  def test_recipe_collection_sizes_are_bounded_before_iteration
    doc = recipe
    doc['runs'] = Array.new(R::MAX_RUNS + 1) { doc['runs'].first }
    assert_match(/at most 16 runs/, assert_raises(ArgumentError) { R.normalize(doc) }.message)

    doc = recipe
    doc['modules'] = Array.new(R::MAX_MODULES + 1) { doc['modules'].first }
    assert_match(/at most 2000 modules/, assert_raises(ArgumentError) { R.normalize(doc) }.message)

    doc = recipe
    doc['joins'] = Array.new(R::MAX_JOINS + 1) { doc['joins'].first }
    assert_match(/at most 32 joins/, assert_raises(ArgumentError) { R.normalize(doc) }.message)
  end

  def test_storage_and_custom_row_counts_have_safety_limits
    message = refusal { |doc| find_module(doc, 'A2')['drawers'] = R::MAX_STORAGE_COUNT + 1 }
    assert_match(/between 0 and 50/, message)

    message = refusal { |doc| find_module(doc, 'A2')['drawers'] = 9 }
    assert_match(/at most 8 drawers/, message)

    message = refusal { |doc| find_module(doc, 'A5')['shelves'] = 7 }
    assert_match(/at most 6 shelves/, message)

    message = refusal { |doc| find_module(doc, 'A2')['drawers'] = 0 }
    assert_match(/needs at least one drawer/, message)

    oven = base_module('OV1', 'A', 'oven', 'oven_housing', 600,
                       'drawers' => 3, 'shelves' => 0)
    oven_error = assert_raises(ArgumentError) do
      R.normalize_module(oven, 0, dimensions, build_settings)
    end
    assert_match(/base oven supports 1-2 lower drawers/, oven_error.message)

    message = refusal do |doc|
      custom = find_module(doc, 'A2')
      custom['front'] = 'custom'
      custom['rows'] = Array.new(R::MAX_ROWS_PER_MODULE + 1) do
        { 'type' => 'door', 'height' => 50 }
      end
    end
    assert_match(/at most 32 custom rows/, message)

    message = refusal do |doc|
      custom = find_module(doc, 'A2')
      custom['front'] = 'custom'
      custom['drawers'] = 0
      custom['rows'] = [{ 'type' => 'door', 'height' => 800, 'shelves' => 7 }]
    end
    assert_match(/row 1 supports at most 6 shelves/, message)
  end

  def test_drawer_count_must_fit_buildable_fronts_in_the_cabinet_body
    tiny = base_module('D1', 'A', 'storage', 'drawers', 300,
                       'height_mm' => 136, 'drawers' => 3, 'shelves' => 0)
    error = assert_raises(ArgumentError) do
      R.normalize_module(tiny, 0, dimensions, build_settings)
    end
    assert_match(/only 16\.0 mm per drawer front/, error.message)

    tiny['drawers'] = 2
    assert_equal 2,
                 R.normalize_module(tiny, 0, dimensions, build_settings)['drawers']
  end

  def test_25_25_50_profile_is_normalized_and_requires_three_drawers
    profiled = base_module(
      'D2', 'A', 'storage', 'drawers', 600,
      'drawers' => 3, 'shelves' => 0, 'drawer_profile' => '25/25/50'
    )
    normalized = R.normalize_module(profiled, 0, dimensions, build_settings)
    assert_equal R::DRAWER_PROFILE_25_25_50, normalized['drawer_profile']

    invalid_count = profiled.merge('drawers' => 2)
    error = assert_raises(ArgumentError) do
      R.normalize_module(invalid_count, 0, dimensions, build_settings)
    end
    assert_match(/requires exactly three drawer fronts/, error.message)

    stale = profiled.merge('front' => 'door', 'drawers' => 0)
    cleaned = R.normalize_module(stale, 0, dimensions, build_settings)
    refute cleaned.key?('drawer_profile'),
           'changing a drawer card to a door must clear stale profile metadata'
  end

  def test_two_and_four_drawer_profiles_are_normalized_with_their_counts
    two = base_module(
      'D3', 'A', 'storage', 'drawers', 600,
      'drawers' => 2, 'shelves' => 0, 'drawer_profile' => '30_70'
    )
    assert_equal R::DRAWER_PROFILE_30_70,
                 R.normalize_module(two, 0, dimensions, build_settings)['drawer_profile']

    four = base_module(
      'D4', 'A', 'storage', 'drawers', 600,
      'drawers' => 4, 'shelves' => 0, 'drawer_profile' => '20_20_30_30'
    )
    assert_equal R::DRAWER_PROFILE_20_20_30_30,
                 R.normalize_module(four, 0, dimensions, build_settings)['drawer_profile']

    invalid = two.merge('drawers' => 4)
    error = assert_raises(ArgumentError) do
      R.normalize_module(invalid, 0, dimensions, build_settings)
    end
    assert_match(/requires exactly 2 drawer fronts/, error.message)
  end

  def test_structural_run_members_cannot_build_unrelated_carcasses
    message = refusal { |doc| find_module(doc, 'A8')['front'] = 'door' }
    assert_match(/kind filler but uses front door/, message)

    message = refusal do |doc|
      find_module(doc, 'A5').merge!('kind' => 'plinth', 'front' => 'door')
    end
    assert_match(/kind plinth but uses front door/, message)

    message = refusal do |doc|
      find_module(doc, 'A5').merge!('kind' => 'open_shelf', 'front' => 'door')
    end
    assert_match(/kind open_shelf but uses front door/, message)
  end

  def test_custom_rows_must_fill_the_front_body_exactly
    message = refusal do |doc|
      custom = find_module(doc, 'A2')
      custom['front'] = 'custom'
      custom['rows'] = [{ 'type' => 'door', 'height' => 700 }]
    end
    assert_match(/custom rows total 700\.0 mm.*front body is 800\.0 mm/, message)
  end

  def test_custom_oven_rows_cannot_be_too_short_to_build
    message = refusal do |doc|
      custom = find_module(doc, 'A2')
      custom['front'] = 'custom'
      custom['rows'] = [
        { 'type' => 'oven', 'height' => 100 },
        { 'type' => 'door', 'height' => 700 }
      ]
    end
    assert_match(/row 1 must be between 180 and/, message)
  end

  def test_run_frame_is_finite_and_right_handed_at_parse_time
    message = refusal do |doc|
      find_run(doc, 'A')['room_facing_normal'] = [0, 1]
    end
    assert_match(/forbids negative-scaled manufactured parts/, message)

    message = refusal do |doc|
      find_run(doc, 'A')['origin_mm'] = [Float::INFINITY, 0]
    end
    assert_match(/origin_mm must contain finite numbers/, message)

    message = refusal do |doc|
      find_run(doc, 'A')['origin_mm'] = [R::MAX_COORDINATE_MM + 1, 0]
    end
    assert_match(/coordinates must be no more than 1000000000 mm/, message)
  end

  def test_module_open_amount_preserves_explicit_open_and_closed_overrides
    doc = recipe
    find_module(doc, 'A4')['open'] = 100
    find_module(doc, 'A5')['open'] = 0

    normalized = R.normalize(doc)
    assert_equal 100.0, find_module(normalized, 'A4')['open']
    assert_equal 0.0, find_module(normalized, 'A5')['open']
  end

  def test_module_open_amount_is_bounded_to_a_percentage
    [-1, 101, 'wide'].each do |value|
      message = refusal { |doc| find_module(doc, 'A4')['open'] = value }
      assert_match(/open must (?:be numeric|be between 0 and 100)/, message)
    end
  end

  def test_rows_on_a_non_custom_front_are_refused
    message = refusal do |doc|
      find_module(doc, 'A2')['rows'] = [{ 'type' => 'door', 'height' => 800 }]
    end
    assert_match(/rows only with a custom or display front/, message)
  end

  def test_module_finishing_parts_are_normalized_and_preserved
    doc = recipe
    find_module(doc, 'A4')['finishing_parts'] = {
      'left_side' => 'end', 'right_side' => 'none',
      'panel_thickness_mm' => 21,
      'upstand' => true, 'upstand_height_mm' => 120,
      'upstand_thickness_mm' => 18
    }
    find_module(doc, 'B1')['finishing_parts'] = {
      'left_side' => 'none', 'right_side' => 'cover',
      'panel_thickness_mm' => 21, 'upstand' => false
    }

    parsed = R.normalize(doc)
    finishing = find_module(parsed, 'A4')['finishing_parts']
    assert_equal 'end', finishing['left_side']
    assert_equal 'none', finishing['right_side']
    assert_equal 21.0, finishing['panel_thickness_mm']
    assert_equal true, finishing['upstand']
    assert_equal 120.0, finishing['upstand_height_mm']
    assert_equal 18.0, finishing['upstand_thickness_mm']
    assert_equal 'cover',
                 find_module(parsed, 'B1')['finishing_parts']['right_side']
  end

  def test_finishing_parts_receive_stable_defaults
    doc = recipe
    find_module(doc, 'A4')['finishing_parts'] = { 'left_side' => 'end' }

    finishing = find_module(R.normalize(doc), 'A4')['finishing_parts']
    assert_equal 'none', finishing['right_side']
    assert_equal 18.0, finishing['panel_thickness_mm']
    assert_equal false, finishing['upstand']
    assert_equal 100.0, finishing['upstand_height_mm']
    assert_equal 20.0, finishing['upstand_thickness_mm']
  end

  def test_unknown_side_panel_mode_is_refused
    message = refusal do |doc|
      find_module(doc, 'A4')['finishing_parts'] = { 'left_side' => 'waterfall' }
    end
    assert_match(/unknown side-panel mode/, message)
  end

  def test_upstand_on_a_wall_cabinet_is_refused
    message = refusal do |doc|
      find_module(doc, 'A5')['finishing_parts'] = { 'upstand' => true }
    end
    assert_match(/upstand only on an eligible base cabinet/, message)
  end

  def test_structural_filler_cannot_carry_a_side_finishing_panel
    message = refusal do |doc|
      find_module(doc, 'A8')['finishing_parts'] = { 'right_side' => 'cover' }
    end
    assert_match(/cannot carry end or cover panels/, message)
  end

  def test_finishing_dimensions_are_range_checked
    message = refusal do |doc|
      find_module(doc, 'A4')['finishing_parts'] = {
        'left_side' => 'end', 'panel_thickness_mm' => 45
      }
    end
    assert_match(/between 10 and 40 mm/, message)
  end

  # --- models and audit ----------------------------------------------------

  def test_scenario_102_unknown_model_reference_is_refused
    message = refusal do |doc|
      find_module(doc, 'A3')['fixture_model'] = { 'id' => 'farmhouse_9000', 'version' => 1 }
    end
    assert_match(/Unknown appliance or fixture model/, message)
  end

  def test_a_model_whose_role_contradicts_the_module_kind_is_refused
    message = refusal do |doc|
      find_module(doc, 'A3')['fixture_model'] = { 'id' => 'generic_hob_600', 'version' => 1 }
    end
    assert_match(/is kind sink but references model generic_hob_600 whose role is hob/,
                 message)
  end

  def test_scenario_103_a_superseded_model_id_still_parses
    entry = base_module(
      'S1', 'A', 'sink', 'door', 800,
      'fixture_model' => { 'id' => 'quartz_double_926', 'version' => 1 }
    )
    result = R.normalize_module(entry, 0)
    assert_equal 'quartz_double_760', result['fixture_model']['id']
  end

  def test_sink_models_reject_hosts_builder_cannot_fit
    apron = base_module(
      'S1', 'A', 'sink', 'door', 599,
      'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 }
    )
    width_error = assert_raises(ArgumentError) { R.normalize_module(apron, 0) }
    assert_match(/requires at least 600 mm/, width_error.message)

    quartz = base_module(
      'S2', 'A', 'sink', 'door', 800,
      'depth_mm' => 569,
      'fixture_model' => { 'id' => 'quartz_double_760', 'version' => 1 }
    )
    depth_error = assert_raises(ArgumentError) { R.normalize_module(quartz, 0) }
    assert_match(/requires at least 570 mm overall/, depth_error.message)
  end

  def test_build_settings_sink_default_is_validated_on_non_overridden_hosts
    source = base_module(
      'S1', 'A', 'sink', 'door', 600,
      'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 }
    )
    settings = {
      'builder_options' => { 'sink_model' => 'quartz_double_760' }
    }
    effective = R.effective_module_source(source, settings)
    assert_equal 'quartz_double_760', effective['fixture_model']['id']
    assert_equal 'build_settings_default', effective['fixture_model']['source']
    error = assert_raises(ArgumentError) { R.normalize_module(effective, 0) }
    assert_match(/requires at least 800 mm/, error.message)

    source['fixture_model']['source'] = 'module_override'
    override = R.effective_module_source(source, settings)
    assert_equal 'apron_ceramic', override['fixture_model']['id']
  end

  def test_a_legacy_sink_without_a_fixture_uses_and_validates_the_apron_default
    source = base_module('S1', 'A', 'sink', 'door', 599)
    effective = R.effective_module_source(source)

    assert_equal({ 'id' => 'apron_ceramic', 'version' => 1 },
                 effective['fixture_model'])
    error = assert_raises(ArgumentError) { R.normalize_module(effective, 0) }
    assert_match(/requires at least 600 mm/, error.message)

    source['width_mm'] = 600
    normalized = R.normalize(
      recipe.merge(
        'modules' => recipe['modules'].map do |entry|
          entry['id'] == 'A3' ? source.merge('id' => 'A3') : entry
        end
      )
    )
    assert_equal 'apron_ceramic', find_module(normalized, 'A3')['fixture_model']['id']
  end

  def test_unknown_audit_source_is_refused
    message = refusal { |doc| doc['input_audit'][0]['source'] = 'vibes' }
    assert_match(/unknown source/, message)
  end

  def test_scenario_85_picked_geometry_audit_sources_are_accepted
    doc = recipe
    doc['input_audit'] = [
      { 'path' => 'runs/A/clear_length_mm', 'value' => 3080, 'source' => 'picked_edge',
        'status' => 'user_confirmed', 'picked_from' => [{ 'persistent_id' => 4821 }] },
      { 'path' => 'runs/A/room_facing_normal', 'value' => [0, 1],
        'source' => 'derived_from_picks', 'status' => 'user_confirmed',
        'derivation' => 'graph_centroid' }
    ]
    result = R.normalize(doc)
    assert_equal 2, result['input_audit'].length
  end

  # --- structural hygiene --------------------------------------------------

  def test_run_must_declare_a_base_level
    message = refusal { |doc| find_run(doc, 'A')['levels'].delete('base') }
    assert_match(/must declare a base level/, message)
  end

  def test_unknown_run_level_is_refused
    message = refusal do |doc|
      find_run(doc, 'A')['levels']['mezzanine'] = { 'cabinet_depth_mm' => 300,
                                                    'module_ids_start_to_end' => [] }
    end
    assert_match(/unknown level/, message)
  end

  def test_unknown_run_kind_is_refused
    message = refusal { |doc| find_run(doc, 'A')['kind'] = 'floating' }
    assert_match(/unknown kind/, message)
  end

  def test_duplicate_run_ids_are_refused
    message = refusal { |doc| doc['runs'][1]['id'] = 'A' }
    assert_match(/Duplicate run id/, message)
  end

  def test_negative_width_is_refused
    message = refusal { |doc| find_module(doc, 'A2')['width_mm'] = -600 }
    assert_match(/must be greater than zero/, message)
  end

  def test_missing_name_is_refused
    message = refusal { |doc| doc['name'] = '  ' }
    assert_match(/needs a name/, message)
  end

  def test_normalize_does_not_mutate_its_input
    doc = recipe
    before = JSON.generate(doc)
    R.normalize(doc)
    assert_equal before, JSON.generate(doc)
  end
end

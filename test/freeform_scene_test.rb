require 'minitest/autorun'
require 'minitest/mock'
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_recipe'
require 'kitchen_crafter/freeform_scene'
require 'kitchen_crafter/worktop_planner'
require 'kitchen_crafter/layout_builder'
require 'kitchen_crafter/freeform_builder'

class FreeformSceneTest < Minitest::Test
  Scene = KitchenCrafter::FreeformScene
  Builder = KitchenCrafter::FreeformBuilder
  CabinetBuilder = KitchenCrafter::Builder
  LayoutBuilder = KitchenCrafter::LayoutBuilder

  class FakeEntities
    attr_reader :instances

    def initialize
      @instances = []
    end

    def add_instance(definition, transformation)
      instance = FakeInstance.new(definition, transformation)
      @instances << instance
      instance
    end
  end

  class FakeInstance
    attr_reader :definition, :transformation
    attr_accessor :name

    def initialize(definition, transformation)
      @definition = definition
      @transformation = transformation
      @attributes = {}
    end

    def set_attribute(dict, key, value)
      (@attributes[dict] ||= {})[key] = value
    end

    def get_attribute(dict, key, fallback = nil)
      (@attributes[dict] || {}).fetch(key, fallback)
    end
  end

  class FakeDefinition
    attr_reader :name, :entities

    def initialize(name)
      @name = name
      @entities = FakeEntities.new
      @attributes = {}
    end

    def set_attribute(dict, key, value)
      (@attributes[dict] ||= {})[key] = value
    end

    def get_attribute(dict, key, fallback = nil)
      (@attributes[dict] || {}).fetch(key, fallback)
    end
  end

  class FakeDefinitions
    def remove(_definition); end
  end

  class FakeModel
    attr_reader :definitions, :operations

    def initialize
      @definitions = FakeDefinitions.new
      @operations = []
    end

    def start_operation(name, *_args)
      @operations << [:start, name]
    end

    def commit_operation
      @operations << [:commit]
    end

    def abort_operation
      @operations << [:abort]
    end
  end

  def run_record(id = 'A', length = 2400)
    {
      'id' => id,
      'kind' => 'wall',
      'clear_length_mm' => length,
      'origin_mm' => [0, 0],
      'direction' => [1, 0],
      'room_facing_normal' => [0, -1],
      'levels' => {
        'base' => { 'cabinet_depth_mm' => 619, 'module_ids_start_to_end' => [] },
        'wall' => { 'mount_height_mm' => 1500, 'module_ids_start_to_end' => [] }
      }
    }
  end

  def test_empty_scene_has_guides_but_no_manufactured_placements
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record]
    )

    assert_equal Scene::SCHEMA_ID, scene['schema_id']
    assert_empty scene['placements']
    assert_operator scene['guides'].length, :>, 0
    assert scene['guides'].all? { |guide| guide['id'].start_with?('Z') }
  end

  def test_fixed_product_counts_are_canonicalized_in_free_design
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'placements' => [{
        'id' => 'RF1', 'run_id' => 'A', 'position_mm' => 0,
        'level' => 'tall', 'kind' => 'refrigeration',
        'front' => 'fridge_freezer', 'width_mm' => 600,
        'height_mm' => 2080, 'depth_mm' => 619,
        'drawers' => 8, 'shelves' => 6,
        'occupies_levels' => %w[base wall]
      }]
    )

    assert_equal [0, 0],
                 scene['placements'].first.values_at('drawers', 'shelves')
  end

  def test_scene_shape_is_canonical_and_unknown_shapes_are_refused
    linear = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID, 'shape' => 'linear',
      'runs' => [run_record]
    )
    assert_equal 'straight', linear['shape']

    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID, 'shape' => 'octagon',
        'runs' => [run_record]
      )
    end
    assert_match(/Unsupported freeform scene shape/, error.message)
  end

  def test_falsey_scene_enums_are_not_treated_as_missing_defaults
    {
      'shape' => false,
      'schema_id' => false
    }.each_pair do |key, value|
      error = assert_raises(ArgumentError) do
        Scene.parse('schema_id' => Scene::SCHEMA_ID,
                    key => value, 'runs' => [run_record])
      end
      assert_match(/Unsupported freeform scene shape|Unsupported freeform scene schema/, error.message)
    end

    bad_run = run_record
    bad_run['kind'] = false
    error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [bad_run])
    end
    assert_match(/unknown kind/, error.message)

    blank_shape = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'shape' => '  ',
                  'runs' => [run_record])
    end
    assert_match(/Unsupported freeform scene shape/, blank_shape.message)

    blank_kind_run = run_record
    blank_kind_run['kind'] = '  '
    blank_kind = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [blank_kind_run])
    end
    assert_match(/unknown kind/, blank_kind.message)

    bad_placement = {
      'id' => 'F1', 'run_id' => 'A', 'position_mm' => 0,
      'level' => 'base', 'kind' => 'storage', 'front' => false,
      'width_mm' => 600, 'height_mm' => 880, 'depth_mm' => 619
    }
    error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [run_record],
                  'placements' => [bad_placement])
    end
    assert_match(/Unknown front|unknown front/, error.message)

    blank_front = bad_placement.merge('front' => '  ')
    front_error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [run_record],
                  'placements' => [blank_front])
    end
    assert_match(/Unknown front|unknown front/, front_error.message)

    bad_region = {
      'run_id' => 'A', 'level' => false, 'position_mm' => 0, 'width_mm' => 100
    }
    error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [run_record],
                  'open_regions' => [bad_region])
    end
    assert_match(/unknown level/, error.message)

    bad_finishing = Marshal.load(Marshal.dump(bad_placement))
    bad_finishing['front'] = 'door'
    bad_finishing['finishing_parts'] = { 'left_side' => false }
    error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [run_record],
                  'placements' => [bad_finishing])
    end
    assert_match(/unknown side-panel mode/, error.message)
  end

  def test_scene_metadata_is_rejected_before_configurator_code_can_treat_it_as_an_object
    %w[room_input provenance].each do |key|
      error = assert_raises(ArgumentError) do
        Scene.parse(
          'schema_id' => Scene::SCHEMA_ID, key => [], 'runs' => [run_record]
        )
      end
      assert_match(/#{key} must be an object/, error.message)
    end

    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'provenance' => { 'layout_preferences' => 'left' },
        'runs' => [run_record]
      )
    end
    assert_match(/provenance\.layout_preferences must be an object/, error.message)
  end

  def test_structural_front_identity_is_strict_at_freeform_ingress
    blind = {
      'id' => 'BC1', 'run_id' => 'A', 'position_mm' => 0,
      'level' => 'base', 'kind' => 'blind_corner', 'front' => 'blind',
      'width_mm' => 1270, 'height_mm' => 880, 'depth_mm' => 619,
      'drawers' => 0, 'shelves' => 1
    }
    parsed = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID, 'runs' => [run_record],
      'placements' => [blind]
    )
    assert_equal 'blind_corner', parsed['placements'].first['kind']

    wrong_kind = Marshal.load(Marshal.dump(blind))
    wrong_kind['kind'] = 'storage'
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID, 'runs' => [run_record],
        'placements' => [wrong_kind]
      )
    end
    assert_match(/blind geometry must use kind blind_corner/, error.message)

    wrong_front = Marshal.load(Marshal.dump(blind))
    wrong_front['front'] = 'door'
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID, 'runs' => [run_record],
        'placements' => [wrong_front]
      )
    end
    assert_match(/must use the blind front/, error.message)
  end

  def test_profiled_drawer_door_blind_owns_its_freeform_footprint
    placement = {
      'id' => 'BC1', 'run_id' => 'A', 'position_mm' => 100,
      'level' => 'wall', 'kind' => 'storage', 'front' => 'door',
      'width_mm' => 1000, 'height_mm' => 910, 'depth_mm' => 710,
      'drawers' => 5, 'shelves' => 4,
      'blind_profile' =>
        KitchenCrafter::LayoutRecipe::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE,
      'blind_door_width_mm' => 300, 'system_depth_mm' => 400,
      'body_depth_mm' => 500, 'rail_depth_mm' => 600,
      'clearance_width_mm' => 25, 'shelf_width_mm' => 600,
      'shelf_depth_mm' => 300
    }
    KitchenCrafter::LayoutRecipe::BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS
      .each_with_index do |key, identity_index|
        identity_key = identity_index.even? ? key : key.to_sym
        placement[identity_key] = "retailer identity #{identity_index}"
      end
    parsed = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'build_settings' => {
        'resolved_dimensions' => {
          'base_height_mm' => 910, 'cabinet_depth_mm' => 710
        }
      },
      'runs' => [run_record('A', 1100)],
      'placements' => [placement]
    )
    result = parsed['placements'].first

    assert_equal ['base', 'blind_corner', 'blind', 1275.0, 880.0, 675.0,
                  1, 0],
                 result.values_at('level', 'kind', 'front', 'width_mm',
                                  'height_mm', 'depth_mm', 'drawers', 'shelves')
    assert_equal [600.0, 600.0, 665.0, 675.0, 75.0, 1229.0, 575.0],
                 result.values_at(
                   'blind_door_width_mm', 'system_depth_mm', 'body_depth_mm',
                   'rail_depth_mm', 'clearance_width_mm', 'shelf_width_mm',
                   'shelf_depth_mm'
                 )
    KitchenCrafter::LayoutRecipe::BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS.each do |key|
      refute result.key?(key), "#{key} must not survive Free Design normalization"
      refute result.key?(key.to_sym),
             "symbol #{key} must not survive Free Design normalization"
    end
    assert_equal 1375.0, parsed['runs'].first['clear_length_mm'],
                 'the free run must grow to the canonical 100 + 1275 mm footprint'
  end

  def test_structural_clearances_cannot_exceed_the_run_length
    run = run_record('A', 1_000)
    run['start_clearance_mm'] = 600
    run['end_clearance_mm'] = 500

    error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [run])
    end
    assert_match(/structural clearances exceed its run length/, error.message)
  end

  def test_duplicate_normalized_run_ids_are_refused_before_references_are_resolved
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record('A'), run_record(' A ')]
      )
    end
    assert_match(/Duplicate freeform run id A/, error.message)
  end

  def test_picked_freeform_scene_requires_room_side_confirmation
    source = {
      'schema_id' => Scene::SCHEMA_ID,
      'room_input' => {
        'mode' => 'picked_run_edges',
        'room_side_confirmed' => false,
        'source_run_ids' => ['picked-A']
      },
      'runs' => [run_record],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 0, 'width_mm' => 600, 'front' => 'door' }
      ]
    }

    normalized = Scene.parse(source)
    assert_equal source['room_input'], normalized['room_input']
    refute Scene.buildable?(source)
    error = assert_raises(ArgumentError) { Scene.assert_buildable!(source) }
    assert_match(/Confirm which side of the selected lines/, error.message)

    source['room_input']['room_side_confirmed'] = true
    refute Scene.buildable?(source)
    error = assert_raises(ArgumentError) { Scene.assert_buildable!(source) }
    assert_match(/inferred room-facing normal/, error.message)

    source['runs'].first['room_facing_normal_status'] = 'user_confirmed'
    assert Scene.buildable?(source)
    assert_equal true,
                 Scene.assert_buildable!(source)['room_input']['room_side_confirmed']

    source['room_input'].delete('room_side_confirmed')
    source['runs'].first.delete('room_facing_normal_status')
    refute Scene.buildable?(source),
           'a scene without an explicit normal status must remain preview-only'

    source['room_input']['room_side_confirmed'] = 'false'
    refute Scene.buildable?(source)
    error = assert_raises(ArgumentError) { Scene.assert_buildable!(source) }
    assert_match(/Confirm which side of the selected lines/, error.message)
  end

  def test_freeform_build_rejects_an_inferred_run_normal_even_when_room_input_is_confirmed
    source = {
      'schema_id' => Scene::SCHEMA_ID,
      'room_input' => {
        'mode' => 'picked_run_edges',
        'room_side_confirmed' => true
      },
      'runs' => [run_record.merge('room_facing_normal_status' => 'inferred')],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 0, 'width_mm' => 600, 'front' => 'door' }
      ]
    }

    assert_equal 'inferred', Scene.parse(source)['runs'].first['room_facing_normal_status']
    refute Scene.buildable?(source)
    error = assert_raises(ArgumentError) { Scene.assert_buildable!(source) }
    assert_match(/inferred room-facing normal/, error.message)

    source['runs'].first['room_facing_normal_status'] = 'user_confirmed'
    assert Scene.buildable?(source)
  end

  def test_freeform_run_rejects_an_unknown_normal_status
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record.merge('room_facing_normal_status' => 'probably')]
      )
    end
    assert_match(/unknown room_facing_normal_status/, error.message)
  end

  def test_freeform_run_rejects_an_explicit_blank_normal_status
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record.merge('room_facing_normal_status' => '   ')]
      )
    end
    assert_match(/unknown room_facing_normal_status/, error.message)
  end

  def test_product_references_use_the_same_host_contract_as_auto_layout
    source = {
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'placements' => [{
        'id' => 'OV1', 'run_id' => 'A', 'level' => 'base',
        'position_mm' => 0, 'kind' => 'oven', 'front' => 'oven_housing',
        'width_mm' => 600, 'height_mm' => 880, 'depth_mm' => 619,
        'drawers' => 1, 'shelves' => 0,
        'appliance_model' => {
          'id' => 'generic_combi_microwave_595', 'version' => 1,
          'source' => 'saved_configuration'
        }
      }]
    }

    normalized = Scene.parse(source)
    assert_equal 'built_in_combi_microwave_595',
                 normalized['placements'].first['appliance_model']['id']
    assert_equal 'saved_configuration',
                 normalized['placements'].first['appliance_model']['source']

    too_wide = Marshal.load(Marshal.dump(source))
    too_wide['placements'].first['width_mm'] = 601
    width_error = assert_raises(ArgumentError) { Scene.parse(too_wide) }
    assert_match(/exactly 600 mm wide/, width_error.message)

    too_shallow = Marshal.load(Marshal.dump(source))
    too_shallow['placements'].first['depth_mm'] = 568
    depth_error = assert_raises(ArgumentError) { Scene.parse(too_shallow) }
    assert_match(/at least 569 mm overall/, depth_error.message)

    unknown = Marshal.load(Marshal.dump(source))
    unknown['placements'].first['appliance_model']['id'] = 'unknown_oven'
    model_error = assert_raises(ArgumentError) { Scene.parse(unknown) }
    assert_match(/Unknown appliance or fixture model/, model_error.message)
  end

  def test_freeform_sink_validation_uses_the_effective_recipe_wide_model
    source = {
      'schema_id' => Scene::SCHEMA_ID,
      'build_settings' => {
        'builder_options' => { 'sink_model' => 'quartz_double_760' }
      },
      'runs' => [run_record],
      'placements' => [{
        'id' => 'S1', 'run_id' => 'A', 'level' => 'base',
        'position_mm' => 0, 'kind' => 'sink', 'front' => 'door',
        'width_mm' => 600, 'height_mm' => 880, 'depth_mm' => 619,
        'drawers' => 0, 'shelves' => 0
      }]
    }

    global_error = assert_raises(ArgumentError) { Scene.parse(source) }
    assert_match(/requires at least 800 mm/, global_error.message)

    source['placements'].first['fixture_model'] = {
      'id' => 'apron_ceramic', 'version' => 1, 'source' => 'module_override'
    }
    normalized = Scene.parse(source)
    assert_equal 'apron_ceramic',
                 normalized['placements'].first['fixture_model']['id']

    legacy = Marshal.load(Marshal.dump(source))
    legacy.delete('build_settings')
    legacy['placements'].first.delete('fixture_model')
    legacy['placements'].first['width_mm'] = 599
    legacy_error = assert_raises(ArgumentError) { Scene.parse(legacy) }
    assert_match(/requires at least 600 mm/, legacy_error.message)
  end

  def test_viewer_labels_and_visibility_metadata_survive_scene_normalization
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 0, 'width_mm' => 600, 'front' => 'door',
          'label' => '  Sink wall  ', 'locked' => true, 'hidden' => true },
        { 'id' => 'F2', 'run_id' => 'A', 'level' => 'wall',
          'position_mm' => 0, 'width_mm' => 600, 'front' => 'door',
          'locked' => false, 'hidden' => false }
      ]
    )

    first, second = scene['placements']
    assert_equal 'Sink wall', first['label']
    assert_equal true, first['locked']
    assert_equal true, first['hidden']
    refute second.key?('locked')
    refute second.key?('hidden')
  end

  def test_wall_placement_on_a_peninsula_is_rejected_before_build
    wall = run_record('A', 2400)
    peninsula = run_record('P', 2400)
    peninsula['kind'] = 'peninsula'
    peninsula['origin_mm'] = [2400, 0]
    peninsula['direction'] = [0, 1]
    peninsula['room_facing_normal'] = [1, 0]
    peninsula['levels'].delete('wall')
    join = {
      'id' => 'P1', 'type' => 'peninsula_terminal', 'run_ids' => %w[A P],
      'run_ends' => { 'A' => 'end', 'P' => 'start' },
      'levels' => { 'base' => { 'takeoff_mm' => { 'A' => 0, 'P' => 0 } } }
    }

    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [wall, peninsula], 'joins' => [join],
        'placements' => [
          { 'id' => 'W1', 'run_id' => 'P', 'level' => 'wall',
            'position_mm' => 0, 'width_mm' => 600, 'front' => 'door' }
        ]
      )
    end

    assert_match(/cannot host wall cabinets/, error.message)
  end

  def test_peninsula_run_cannot_declare_a_wall_level
    peninsula = run_record('P', 2_400)
    peninsula['kind'] = 'peninsula'
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [peninsula]
      )
    end
    assert_match(/is peninsula and cannot declare a wall level/, error.message)
  end

  def test_peninsula_finish_contract_is_canonical_and_strict
    wall = run_record('A', 2_400)
    peninsula = run_record('P', 2_400)
    peninsula['kind'] = 'peninsula'
    peninsula['origin_mm'] = [2_400, 0]
    peninsula['direction'] = [0, 1]
    peninsula['room_facing_normal'] = [1, 0]
    peninsula['levels'].delete('wall')
    peninsula['back_treatment'] = '  panel '
    peninsula['exposed_end'] = ' finished_panel '
    peninsula['seating_overhang_mm'] = nil

    normalized = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID, 'runs' => [wall, peninsula],
      'joins' => [{
        'id' => 'P1', 'type' => 'peninsula_terminal', 'run_ids' => %w[A P],
        'run_ends' => { 'A' => 'end', 'P' => 'start' },
        'levels' => { 'base' => { 'takeoff_mm' => { 'A' => 0, 'P' => 0 } } }
      }]
    )['runs'].detect { |run| run['id'] == 'P' }
    assert_equal 'panel', normalized['back_treatment']
    assert_equal 'finished_panel', normalized['exposed_end']
    assert_equal 0.0, normalized['seating_overhang_mm']

    {
      'back_treatment' => 'banana',
      'exposed_end' => 'painted'
    }.each_pair do |key, value|
      invalid = Marshal.load(Marshal.dump(peninsula))
      invalid[key] = value
      error = assert_raises(ArgumentError) do
        Scene.parse(
          'schema_id' => Scene::SCHEMA_ID, 'runs' => [wall, invalid],
          'joins' => [{
            'id' => 'P1', 'type' => 'peninsula_terminal', 'run_ids' => %w[A P],
            'run_ends' => { 'A' => 'end', 'P' => 'start' },
            'levels' => { 'base' => { 'takeoff_mm' => { 'A' => 0, 'P' => 0 } } }
          }]
        )
      end
      assert_match(/unknown #{key}/, error.message)
    end

    ['NaN', 'Infinity', -1, Scene::MAX_RUN_LENGTH_MM + 1].each do |value|
      invalid = Marshal.load(Marshal.dump(peninsula))
      invalid['seating_overhang_mm'] = value
      error = assert_raises(ArgumentError) do
        Scene.parse(
          'schema_id' => Scene::SCHEMA_ID, 'runs' => [wall, invalid],
          'joins' => [{
            'id' => 'P1', 'type' => 'peninsula_terminal', 'run_ids' => %w[A P],
            'run_ends' => { 'A' => 'end', 'P' => 'start' },
            'levels' => { 'base' => { 'takeoff_mm' => { 'A' => 0, 'P' => 0 } } }
          }]
        )
      end
      assert_match(/seating overhang/, error.message)
    end
  end

  def test_an_open_space_record_does_not_make_a_scene_buildable
    error = assert_raises(ArgumentError) do
      Scene.assert_buildable!(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record('A', 1_200)],
        'placements' => [{
          'id' => 'OPEN1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 0, 'width_mm' => 600,
          'kind' => 'filler', 'front' => 'open'
        }]
      )
    end
    assert_match(/Place at least one cabinet/, error.message)
  end

  def test_hinge_and_door_layout_survive_freeform_normalization
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 0, 'width_mm' => 600, 'front' => 'door',
          'hinge' => 'right', 'doors' => 'double' }
      ]
    )

    assert_equal 'right', scene['placements'].first['hinge']
    assert_equal 'double', scene['placements'].first['doors']

    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'F1', 'run_id' => 'A', 'position_mm' => 0,
            'front' => 'door', 'doors' => 'triple' }
        ]
      )
    end
    assert_match(/doors must be auto, single or double/, error.message)
  end

  def test_built_in_bar_fridge_is_a_reversible_empty_base_replacement
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'wall',
          'kind' => 'storage', 'position_mm' => 0, 'width_mm' => 450,
          'height_mm' => 700, 'depth_mm' => 500,
          'front' => 'under_counter_fridge', 'drawers' => 4, 'shelves' => 5,
          'hinge' => 'right', 'doors' => 'double', 'open' => 60,
          'appliance_model' => { 'id' => 'generic_fridge_600', 'version' => 1 } }
      ]
    )

    fridge = scene['placements'].first
    assert_equal ['base', 'refrigeration', 'under_counter_fridge'],
                 [fridge['level'], fridge['kind'], fridge['front']]
    assert_equal [600.0, 820.0, 599.0, 0, 0],
                 %w[width_mm height_mm depth_mm drawers shelves].map { |key|
                   fridge[key]
                 }
    assert_equal 'right', fridge['hinge']
    assert_equal 60.0, fridge['open']
    refute fridge.key?('doors')
    refute fridge.key?('appliance_model')
  end

  def test_built_in_bar_fridge_depth_tracks_a_thick_front
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'build_settings' => {
        'resolved_dimensions' => { 'front_thickness_mm' => 30 }
      },
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'position_mm' => 0,
          'front' => 'under_counter_fridge', 'depth_mm' => 599 }
      ]
    )

    assert_equal 610.0, scene['placements'].first['depth_mm']
  end

  def test_freeform_viewer_metadata_rejects_invalid_values
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'F1', 'run_id' => 'A', 'position_mm' => 0,
            'locked' => 'yes' }
        ]
      )
    end
    assert_match(/locked must be true or false/, error.message)
  end

  def test_preview_guides_leave_green_remainder_for_narrower_cabinet
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record('A', 1200)],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 0, 'width_mm' => 400, 'front' => 'door' }
      ]
    )

    base_fragments = Builder.guide_fragments(scene).select { |guide| guide['level'] == 'base' }
    remainder = base_fragments.find do |guide|
      guide['position_mm'] == 400.0 && guide['width_mm'] == 200.0
    end
    standard = base_fragments.find do |guide|
      guide['position_mm'] == 600.0 && guide['width_mm'] == 600.0
    end

    refute_nil remainder
    assert_equal 'remainder', remainder['guide_role']
    assert_equal 'filler', remainder['recommended_kind']
    assert_match(/\A[A-Z]+\d+\z/, remainder['id'])
    refute_nil standard
    assert_equal 'standard', standard['guide_role']
    assert_equal 'cabinet', standard['recommended_kind']
    refute base_fragments.any? { |guide| guide['position_mm'] == 0.0 }
  end

  def test_dismissed_open_region_is_preserved_and_removed_from_preview_guides
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record('A', 1200)],
      'open_regions' => [
        { 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 0, 'width_mm' => 600, 'source_guide_id' => 'Z1' }
      ]
    )

    assert_equal 1, scene['open_regions'].length
    refute(Builder.guide_fragments(scene).any? do |guide|
      guide['level'] == 'base' && guide['position_mm'] == 0.0 && guide['width_mm'] == 600.0
    end)
    assert(Builder.guide_fragments(scene).any? do |guide|
      guide['level'] == 'base' && guide['position_mm'] == 600.0 && guide['width_mm'] == 600.0
    end)
  end

  def test_open_regions_merge_and_split_around_real_cabinets
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record('A', 1200)],
      'open_regions' => [
        { 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 0, 'width_mm' => 900, 'source_guide_id' => 'Z1' },
        { 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 600, 'width_mm' => 600, 'source_guide_id' => 'Z2' }
      ],
      'placements' => [{
        'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
        'position_mm' => 400, 'width_mm' => 400, 'front' => 'door'
      }]
    )

    intervals = scene['open_regions'].map do |region|
      region.values_at('position_mm', 'width_mm')
    end
    assert_equal [[0.0, 400.0], [800.0, 400.0]], intervals
    without_cabinet = Marshal.load(Marshal.dump(scene))
    without_cabinet['placements'] = []
    visible = Builder.guide_fragments(without_cabinet).select do |guide|
      guide['level'] == 'base'
    end
    assert visible.any? do |guide|
      guide['position_mm'] == 400.0 && guide['width_mm'] == 400.0
    end
  end

  def test_wall_recommendation_guide_uses_taller_default_for_old_short_recipe
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'build_settings' => { 'resolved_dimensions' => { 'wall_cabinet_height_mm' => 600 } },
      'runs' => [run_record('A', 600)]
    )

    wall = scene['guides'].find { |guide| guide['level'] == 'wall' }
    assert_equal 800.0, wall['height_mm']
  end

  def test_positions_are_authoritative_and_run_grows_without_exact_slot_reflow
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record('A', 1000)],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 1250, 'width_mm' => 700, 'front' => 'door' }
      ]
    )

    placement = scene['placements'].first
    assert_equal 1250.0, placement['position_mm']
    assert_equal 700.0, placement['width_mm']
    assert_operator scene['runs'].first['clear_length_mm'], :>=, 1950.0
    refute scene.key?('modules')
  end

  def test_placements_and_open_regions_cannot_enter_structural_start_clearance
    cleared_run = run_record('A', 3_000)
    cleared_run['start_clearance_mm'] = 300

    placement_error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [cleared_run],
        'placements' => [{
          'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 100, 'width_mm' => 600, 'front' => 'door'
        }]
      )
    end
    assert_match(/starts before run A.*structural clearance/, placement_error.message)

    region_error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [cleared_run],
        'open_regions' => [{
          'run_id' => 'A', 'level' => 'base',
          'position_mm' => 100, 'width_mm' => 200
        }]
      )
    end
    assert_match(/open region 1 starts before run A.*structural clearance/,
                 region_error.message)

    odd_clearance = run_record('B', 3_000)
    odd_clearance['start_clearance_mm'] = 610
    normalized = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID, 'runs' => [odd_clearance]
    )
    assert_equal 625.0,
                 normalized['guides'].detect { |guide| guide['level'] == 'base' }['position_mm']
  end

  def test_joined_run_end_cannot_grow_through_its_connected_corner
    first = run_record('A', 3_000)
    second = run_record('B', 2_600)
    second['origin_mm'] = [3_000, 0]
    second['direction'] = [0, 1]
    second['room_facing_normal'] = [1, 0]
    second['start_clearance_mm'] = 619
    join = {
      'id' => 'C1', 'type' => 'inside_corner', 'run_ids' => %w[A B],
      'run_ends' => { 'A' => 'end', 'B' => 'start' },
      'levels' => { 'base' => { 'takeoff_mm' => { 'A' => 0, 'B' => 619 } } }
    }

    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'shape' => 'l', 'runs' => [first, second], 'joins' => [join],
        'placements' => [{
          'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 2_800, 'width_mm' => 600, 'front' => 'door'
        }]
      )
    end
    assert_match(/extend joined end of run A/, error.message)

    free_terminal = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'shape' => 'l', 'runs' => [first, second], 'joins' => [join],
      'placements' => [{
        'id' => 'F2', 'run_id' => 'B', 'level' => 'base',
        'position_mm' => 2_600, 'width_mm' => 600, 'front' => 'door'
      }]
    )
    assert_equal 3_200.0,
                 free_terminal['runs'].detect { |run| run['id'] == 'B' }['clear_length_mm']
  end

  def test_perpendicular_run_placements_use_real_footprints_for_collision
    first = run_record('A', 3_000)
    second = run_record('B', 2_600)
    second['origin_mm'] = [3_000, 0]
    second['direction'] = [0, 1]
    second['room_facing_normal'] = [1, 0]
    second['start_clearance_mm'] = 619
    join = {
      'id' => 'C1', 'type' => 'inside_corner', 'run_ids' => %w[A B],
      'run_ends' => { 'A' => 'end', 'B' => 'start' },
      'levels' => { 'base' => { 'solution' => 'open_corner',
                                'takeoff_mm' => { 'A' => 0, 'B' => 619 } } }
    }
    placements = [
      { 'id' => 'A1', 'run_id' => 'A', 'level' => 'base',
        'position_mm' => 2_400, 'width_mm' => 600, 'depth_mm' => 619,
        'front' => 'door' },
      { 'id' => 'B1', 'run_id' => 'B', 'level' => 'base',
        'position_mm' => 625, 'width_mm' => 600, 'depth_mm' => 619,
        'front' => 'door' }
    ]

    parsed = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'shape' => 'l', 'runs' => [first, second], 'joins' => [join],
      'placements' => placements
    )
    assert_equal 2, parsed['placements'].length

    panel_crossing = Marshal.load(Marshal.dump(placements))
    panel_crossing.last['finishing_parts'] = {
      'left_side' => 'end', 'right_side' => 'none',
      'panel_thickness_mm' => 19, 'upstand' => false
    }
    panel_error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'shape' => 'l', 'runs' => [first, second], 'joins' => [join],
        'placements' => panel_crossing
      )
    end
    assert_match(/overlap between runs A and B/, panel_error.message)

    crossing = Marshal.load(Marshal.dump(placements))
    crossing.first['depth_mm'] = 700
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'shape' => 'l', 'runs' => [first, second], 'joins' => [join],
        'placements' => crossing
      )
    end
    assert_match(/overlap between runs A and B/, error.message)
  end

  def test_peninsula_join_must_name_the_physically_connected_endpoint
    wall = run_record('C', 2_600)
    wall['origin_mm'] = [3_000, 2_600]
    wall['direction'] = [0, -1]
    wall['room_facing_normal'] = [-1, 0]
    peninsula = run_record('D', 1_000)
    peninsula['kind'] = 'peninsula'
    peninsula['origin_mm'] = [2_000, 2_600]
    peninsula['direction'] = [1, 0]
    peninsula['room_facing_normal'] = [0, -1]
    peninsula['levels'].delete('wall')
    join = {
      'id' => 'P1', 'type' => 'peninsula_terminal', 'run_ids' => %w[C D],
      'run_ends' => { 'C' => 'start', 'D' => 'end' },
      'levels' => { 'base' => { 'takeoff_mm' => { 'C' => 0, 'D' => 0 } } }
    }

    parsed = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'shape' => 'g', 'runs' => [wall, peninsula], 'joins' => [join]
    )
    assert_equal 'end', parsed['joins'].first['run_ends']['D']

    disconnected = Marshal.load(Marshal.dump(join))
    disconnected['run_ends']['D'] = 'start'
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'shape' => 'g', 'runs' => [wall, peninsula], 'joins' => [disconnected]
      )
    end
    assert_match(/endpoints 1000.*apart.*disconnected/, error.message)

    missing_ends = Marshal.load(Marshal.dump(join))
    missing_ends.delete('run_ends')
    assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'shape' => 'g', 'runs' => [wall, peninsula], 'joins' => [missing_ends]
      )
    end
  end

  def test_join_takeoffs_are_bounded_and_promote_structural_clearance
    first = run_record('A', 3_000)
    second = run_record('B', 2_600)
    second['origin_mm'] = [3_000, 0]
    second['direction'] = [0, 1]
    second['room_facing_normal'] = [1, 0]
    join = {
      'id' => 'C1', 'type' => 'inside_corner', 'run_ids' => %w[A B],
      'run_ends' => { 'A' => 'end', 'B' => 'start' },
      'levels' => { 'base' => { 'solution' => 'open_corner',
                                'takeoff_mm' => { 'A' => 0, 'B' => 619 } } }
    }

    parsed = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'shape' => 'l', 'runs' => [first, second], 'joins' => [join]
    )
    assert_equal 619.0,
                 parsed['runs'].detect { |run| run['id'] == 'B' }['start_clearance_mm']
    assert_equal 619.0, parsed['joins'].first['levels']['base']['takeoff_mm']['B']

    missing_takeoffs = Marshal.load(Marshal.dump(join))
    missing_takeoffs['levels']['base'].delete('takeoff_mm')
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'shape' => 'l', 'runs' => [first, second], 'joins' => [missing_takeoffs]
      )
    end
    assert_match(/missing takeoff_mm/, error.message)

    unbounded = Marshal.load(Marshal.dump(join))
    unbounded['levels']['base']['takeoff_mm']['B'] = 60_001
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'shape' => 'l', 'runs' => [first, second], 'joins' => [unbounded]
      )
    end
    assert_match(/takeoff.*no more than 60000 mm/, error.message)
  end

  def test_peninsula_run_requires_one_unambiguous_build_join
    peninsula = run_record('P', 1_000)
    peninsula['kind'] = 'peninsula'
    peninsula['levels'].delete('wall')
    error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [peninsula])
    end
    assert_match(/exactly one build join/, error.message)
  end

  def test_dismissed_region_must_remain_inside_its_run_guide_extent
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record('A', 3_000)],
        'open_regions' => [{
          'run_id' => 'A', 'level' => 'base',
          'position_mm' => 2_900, 'width_mm' => 200
        }]
      )
    end
    assert_match(/extends beyond run A.*editable guide extent/, error.message)
  end

  def test_scene_extents_are_bounded_before_guides_or_geometry_are_generated
    too_long = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'scene_version' => Scene::SCENE_VERSION,
        'runs' => [run_record('A', Scene::MAX_RUN_LENGTH_MM + 1)]
      )
    end
    assert_match(/no more than 60000 mm/, too_long.message)

    oversized_placement = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'scene_version' => Scene::SCENE_VERSION,
        'runs' => [run_record('A', 3_000)],
        'placements' => [{
          'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 59_700, 'width_mm' => 600, 'front' => 'door'
        }]
      )
    end
    assert_match(/run extent/, oversized_placement.message)

    assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'scene_version' => 1.5,
        'runs' => [run_record]
      )
    end
  end

  def test_explicit_negative_scene_numbers_are_rejected_instead_of_defaulted
    bad_run = run_record
    bad_run['clear_length_mm'] = -1
    run_error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [bad_run])
    end
    assert_match(/finite and positive/, run_error.message)

    {
      'position_mm' => -1,
      'width_mm' => -1,
      'height_mm' => -1,
      'depth_mm' => -1,
      'drawers' => -1,
      'shelves' => -1
    }.each_pair do |key, value|
      placement = {
        'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
        'position_mm' => 0, 'width_mm' => 600, 'height_mm' => 880,
        'depth_mm' => 619, 'drawers' => 0, 'shelves' => 1
      }
      placement[key] = value
      assert_raises(ArgumentError, "negative #{key} was silently defaulted") do
        Scene.parse(
          'schema_id' => Scene::SCHEMA_ID,
          'runs' => [run_record], 'placements' => [placement]
        )
      end
    end
  end

  def test_malformed_freeform_numeric_values_raise_schema_errors
    bad_run = run_record('A', 1200)
    bad_run['clear_length_mm'] = '1200mm'
    error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [bad_run])
    end
    assert_match(/finite and positive/, error.message)

    bad_finishing = {
      'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
      'kind' => 'storage', 'front' => 'door',
      'position_mm' => 0, 'width_mm' => 600,
      'finishing_parts' => { 'panel_thickness_mm' => false }
    }
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record('A', 1200)],
        'placements' => [bad_finishing]
      )
    end
    assert_match(/finishing panel thickness must be numeric/, error.message)
  end

  def test_malformed_scene_collections_and_run_records_are_not_silently_rebuilt
    malformed_values = [
      [{ 'runs' => [nil] }, /run 1 must be an object/],
      [{ 'runs' => [run_record], 'placements' => {} }, /placements must be an array/],
      [{ 'runs' => [run_record], 'joins' => {} }, /joins must be an array/],
      [{ 'runs' => [run_record], 'open_regions' => {} }, /open_regions must be an array/],
      [{ 'runs' => [run_record], 'build_settings' => 'bad' }, /build_settings must be an object/]
    ]
    malformed_values.each do |fields, message|
      error = assert_raises(ArgumentError) do
        Scene.parse({ 'schema_id' => Scene::SCHEMA_ID }.merge(fields))
      end
      assert_match message, error.message
    end

    %w[kind levels direction room_facing_normal origin_mm].each do |key|
      run = run_record
      run[key] = key == 'kind' ? 'ceiling' : 'bad'
      error = assert_raises(ArgumentError) do
        Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [run])
      end
      assert_match(/unknown kind|must be an object|must contain two numbers/,
                   error.message)
    end
  end

  def test_scene_dimensions_and_run_frames_must_be_finite_and_buildable
    bad_dimensions = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'build_settings' => {
          'resolved_dimensions' => { 'cabinet_depth_mm' => '1e309' }
        },
        'runs' => [run_record]
      )
    end
    assert_match(/cabinet_depth_mm.*no more than 60000 mm/, bad_dimensions.message)

    mirrored = run_record
    mirrored['room_facing_normal'] = [0, 1]
    mirror_error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [mirrored])
    end
    assert_match(/forbids negative-scaled manufactured parts/, mirror_error.message)

    non_finite_origin = run_record
    non_finite_origin['origin_mm'] = ['1e309', 0]
    origin_error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [non_finite_origin])
    end
    assert_match(/origin must contain finite numbers/, origin_error.message)

    remote_origin = run_record
    remote_origin['origin_mm'] = [Scene::MAX_COORDINATE_MM + 1, 0]
    range_error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [remote_origin])
    end
    assert_match(/coordinates must be no more than 1000000000 mm/,
                 range_error.message)
  end

  def test_freeform_custom_rows_are_normalized_and_fill_the_front_body
    source = {
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'placements' => [{
        'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
        'position_mm' => 0, 'width_mm' => 600, 'height_mm' => 880,
        'front' => 'custom', 'rows' => [
          { 'type' => 'door', 'height' => 300, 'shelves' => 2 },
          { 'type' => 'drawer', 'height' => 500 }
        ]
      }]
    }
    rows = Scene.parse(source)['placements'].first['rows']
    assert_equal [300.0, 500.0], rows.map { |row| row['height'] }
    assert_equal 2, rows.first['shelves']

    source['placements'].first['rows'].first['height'] = 200
    mismatch = assert_raises(ArgumentError) { Scene.parse(source) }
    assert_match(/custom rows total 700\.0 mm.*front body is 800\.0 mm/, mismatch.message)

    source['placements'].first['rows'] = [
      { 'type' => 'oven', 'height' => 100 },
      { 'type' => 'door', 'height' => 700 }
    ]
    short_oven = assert_raises(ArgumentError) { Scene.parse(source) }
    assert_match(/row 1 must be at least 180 mm high/, short_oven.message)
  end

  def test_freeform_custom_row_and_storage_counts_are_bounded
    placement = {
      'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
      'position_mm' => 0, 'width_mm' => 600, 'height_mm' => 880,
      'front' => 'custom',
      'rows' => Array.new(Scene::MAX_ROWS_PER_PLACEMENT + 1) do
        { 'type' => 'door', 'height' => 50 }
      end
    }
    rows_error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID,
                  'runs' => [run_record], 'placements' => [placement])
    end
    assert_match(/at most 32 custom rows/, rows_error.message)

    placement.delete('rows')
    placement['front'] = 'door'
    placement['shelves'] = Scene::MAX_CABINET_SHELVES + 1
    storage_error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID,
                  'runs' => [run_record], 'placements' => [placement])
    end
    assert_match(/at most 8 drawers and 6 shelves/, storage_error.message)
  end

  def test_freeform_fractional_counts_are_rejected_instead_of_truncated
    fractional_storage = {
      'id' => 'F-fractional', 'run_id' => 'A', 'level' => 'base',
      'position_mm' => 0, 'width_mm' => 600, 'height_mm' => 880,
      'front' => 'door', 'drawers' => 1.9, 'shelves' => 1
    }
    drawer_error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID,
                  'runs' => [run_record], 'placements' => [fractional_storage])
    end
    assert_match(/nonnegative whole number/, drawer_error.message)

    fractional_row = Marshal.load(Marshal.dump(fractional_storage))
    fractional_row['front'] = 'custom'
    fractional_row.delete('drawers')
    fractional_row['rows'] = [{ 'type' => 'door', 'height' => 800,
                                'shelves' => 1.5 }]
    row_error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID,
                  'runs' => [run_record], 'placements' => [fractional_row])
    end
    assert_match(/nonnegative whole number/, row_error.message)
  end

  def test_imported_guides_are_rebuilt_from_authoritative_runs
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'scene_version' => Scene::SCENE_VERSION,
      'runs' => [run_record('A', 1_200)],
      'guides' => [{
        'id' => 'HOSTILE', 'run_id' => 'missing',
        'position_mm' => 1e308, 'width_mm' => 1e308
      }]
    )

    refute scene['guides'].any? { |guide| guide['id'] == 'HOSTILE' }
    assert_equal %w[Z1 Z2 Z3 Z4], scene['guides'].map { |guide| guide['id'] }
  end

  def test_guides_for_normalizes_a_schema_tagged_raw_scene_before_calculating
    source = {
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record.merge('clear_length_mm' => 'not-a-length')]
    }

    error = assert_raises(ArgumentError) { Scene.guides_for(source) }
    assert_match(/numeric|length/, error.message)
  end

  def test_duplicate_ids_are_made_unique_without_losing_placements
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'position_mm' => 0 },
        { 'id' => 'F1', 'run_id' => 'A', 'position_mm' => 700 }
      ]
    )

    assert_equal %w[F1 F1_2], scene['placements'].map { |entry| entry['id'] }
  end

  def test_placement_must_name_a_known_run
    missing = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [{ 'id' => 'F1', 'position_mm' => 0 }]
      )
    end
    assert_match(/missing run_id/, missing.message)

    unknown = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'F1', 'run_id' => 'missing', 'position_mm' => 0 }
        ]
      )
    end
    assert_match(/unknown run/, unknown.message)
  end

  def test_overlapping_placements_in_the_same_occupied_band_are_refused
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
            'position_mm' => 0, 'width_mm' => 600 },
          { 'id' => 'F2', 'run_id' => 'A', 'level' => 'base',
            'position_mm' => 599, 'width_mm' => 600 }
        ]
      )
    end

    assert_match(/F1 and F2 overlap/, error.message)
    assert_match(/base band/, error.message)
  end

  def test_degenerate_footprint_edges_do_not_poison_sat_axes
    degenerate = [[0.0, 0.0], [0.0, 0.0], [0.0, 0.0], [0.0, 0.0]]
    distant = [[100.0, 100.0], [200.0, 100.0],
               [200.0, 200.0], [100.0, 200.0]]

    refute Scene.send(:footprints_overlap?, degenerate, distant)
  end

  def test_base_and_wall_may_share_a_position_but_a_tall_unit_reserves_both
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 0, 'width_mm' => 600 },
        { 'id' => 'F2', 'run_id' => 'A', 'level' => 'wall',
          'position_mm' => 0, 'width_mm' => 600 }
      ]
    )
    assert_equal 2, scene['placements'].length

    vertical_error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'B1', 'run_id' => 'A', 'level' => 'base',
            'position_mm' => 0, 'width_mm' => 600, 'height_mm' => 1_600 },
          { 'id' => 'W1', 'run_id' => 'A', 'level' => 'wall',
            'position_mm' => 0, 'width_mm' => 600 }
        ]
      )
    end
    assert_match(/overlapping vertical envelope/, vertical_error.message)

    upstand_error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'B2', 'run_id' => 'A', 'level' => 'base',
            'position_mm' => 0, 'width_mm' => 600,
            'finishing_parts' => {
              'upstand' => true, 'upstand_height_mm' => 600
            } },
          { 'id' => 'W2', 'run_id' => 'A', 'level' => 'wall',
            'position_mm' => 0, 'width_mm' => 600 }
        ]
      )
    end
    assert_match(/overlapping vertical envelope/, upstand_error.message)

    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'RF1', 'run_id' => 'A', 'level' => 'tall',
            'kind' => 'refrigeration', 'front' => 'freestanding_fridge_836',
            'position_mm' => 0, 'width_mm' => 836 },
          { 'id' => 'W1', 'run_id' => 'A', 'level' => 'wall',
            'position_mm' => 200, 'width_mm' => 600 }
        ]
      )
    end
    assert_match(/wall band/, error.message)
  end

  def test_wall_run_must_clear_the_finished_worktop
    low_run = run_record
    low_run['levels']['wall']['mount_height_mm'] = 1_300
    error = assert_raises(ArgumentError) do
      Scene.parse('schema_id' => Scene::SCHEMA_ID, 'runs' => [low_run])
    end

    assert_match(/mounts its wall band 382\.0 mm above the worktop/, error.message)
    assert_match(/below the 500\.0 mm minimum/, error.message)
  end

  def test_freestanding_fridge_reserves_its_ventilation_slot
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'placements' => [
        { 'id' => 'RF1', 'run_id' => 'A', 'level' => 'tall',
          'kind' => 'refrigeration', 'front' => 'freestanding_fridge_836',
          'position_mm' => 0, 'width_mm' => 836 },
        { 'id' => 'F2', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 936, 'width_mm' => 600 }
      ]
    )

    fridge = scene['placements'].detect { |entry| entry['id'] == 'RF1' }
    assert_equal 936.0, fridge['width_mm']
    assert_equal %w[base wall], fridge['occupies_levels']

    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'RF1', 'run_id' => 'A', 'level' => 'tall',
            'kind' => 'refrigeration', 'front' => 'freestanding_fridge_836',
            'position_mm' => 0, 'width_mm' => 836 },
          { 'id' => 'F2', 'run_id' => 'A', 'level' => 'base',
            'position_mm' => 836, 'width_mm' => 600 }
        ]
      )
    end
    assert_match(/RF1 and F2 overlap/, error.message)
  end

  def test_freestanding_fridge_canonicalizes_stale_freeform_role_and_level
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record],
      'placements' => [
        { 'id' => 'RF1', 'run_id' => 'A', 'level' => 'base',
          'kind' => 'storage', 'front' => 'freestanding_fridge_836',
          'position_mm' => 0, 'width_mm' => 836 }
      ]
    )

    fridge = scene['placements'][0]
    assert_equal 'refrigeration', fridge['kind']
    assert_equal 'tall', fridge['level']
    assert_equal %w[base wall], fridge['occupies_levels']
  end

  def test_freestanding_cooker_canonicalizes_stale_freeform_product_data
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record('A', 1200)],
      'placements' => [
        {
          'id' => 'FC1', 'run_id' => 'A', 'level' => 'tall',
          'kind' => 'storage', 'front' => 'freestanding_cooker_600',
          'position_mm' => 0, 'width_mm' => 800,
          'height_mm' => 2280, 'depth_mm' => 750,
          'drawers' => 4, 'shelves' => 6,
          'appliance_model' => { 'id' => 'generic_oven_600', 'version' => 1 },
          'cooktop_model' => { 'id' => 'generic_gas_hob_600', 'version' => 1 },
          'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 },
          'waste_model' => { 'id' => 'generic_waste_sorting_40l', 'version' => 1 }
        }
      ]
    )

    cooker = scene['placements'][0]
    assert_equal 'freestanding_cooker_600', cooker['front']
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

  def test_exterior_wall_hood_canonicalizes_stale_freeform_cabinet_data
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record('A', 1200)],
      'placements' => [
        {
          'id' => 'WH1', 'run_id' => 'A', 'level' => 'base',
          'kind' => 'storage', 'front' => 'wall_mounted_hood_598',
          'position_mm' => 300, 'width_mm' => 800,
          'height_mm' => 900, 'depth_mm' => 619,
          'drawers' => 4, 'shelves' => 6,
          'appliance_model' => {
            'id' => 'generic_wall_mounted_hood_598', 'version' => 1
          },
          'cooktop_model' => {
            'id' => 'generic_gas_hob_600', 'version' => 1
          },
          'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 },
          'hood_model' => { 'id' => 'generic_hood_wall_low', 'version' => 1 },
          'waste_model' => {
            'id' => 'generic_waste_sorting_40l', 'version' => 1
          }
        }
      ]
    )

    hood = scene['placements'][0]
    assert_equal ['wall_mounted_hood_598', 'hood', 'wall'],
                 %w[front kind level].map { |key| hood[key] }
    assert_equal [600.0, 630.0, 471.0, 300.0],
                 %w[width_mm height_mm depth_mm position_mm].map { |key|
                   hood[key]
                 }
    assert_equal [0, 0], [hood['drawers'], hood['shelves']]
    %w[appliance_model fixture_model cooktop_model hood_model waste_model].each do |key|
      refute hood.key?(key), "#{key} survived fixed hood normalization"
    end
  end


  def test_freestanding_washing_machine_canonicalizes_stale_freeform_data
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record('A', 1200)],
      'placements' => [
        {
          'id' => 'WM1', 'run_id' => 'A', 'level' => 'tall',
          'kind' => 'storage', 'front' => 'freestanding_washing_machine_600',
          'position_mm' => 0, 'width_mm' => 800,
          'height_mm' => 2280, 'depth_mm' => 750,
          'drawers' => 4, 'shelves' => 6,
          'appliance_model' => { 'id' => 'generic_oven_600', 'version' => 1 },
          'cooktop_model' => { 'id' => 'generic_gas_hob_600', 'version' => 1 },
          'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 },
          'waste_model' => { 'id' => 'generic_waste_sorting_40l', 'version' => 1 }
        }
      ]
    )

    washer = scene['placements'][0]
    assert_equal 'freestanding_washing_machine_600', washer['front']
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

  def test_base_labeled_freestanding_fridge_rejects_overlapping_wall_placement
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'RF1', 'run_id' => 'A', 'level' => 'base',
            'kind' => 'storage', 'front' => 'freestanding_fridge_836',
            'position_mm' => 0, 'width_mm' => 836 },
          { 'id' => 'W1', 'run_id' => 'A', 'level' => 'wall',
            'position_mm' => 200, 'width_mm' => 600 }
        ]
      )
    end

    assert_match(/RF1 and W1 overlap/, error.message)
    assert_match(/wall band/, error.message)
  end

  def test_waste_sorting_placements_canonicalize_stale_freeform_payloads
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record('A', 1200)],
      'placements' => [
        { 'id' => 'W1', 'run_id' => 'A', 'level' => 'wall',
          'kind' => 'storage', 'front' => 'pullout_waste_sorting_600',
          'position_mm' => 0, 'width_mm' => 800,
          'height_mm' => 500, 'depth_mm' => 500,
          'drawers' => 5, 'shelves' => 4 },
        { 'id' => 'W2', 'run_id' => 'A', 'level' => 'tall',
          'kind' => 'storage', 'front' => 'under_sink_waste_sorting_600',
          'position_mm' => 600, 'width_mm' => 400,
          'height_mm' => 500, 'depth_mm' => 500,
          'drawers' => 5, 'shelves' => 4 }
      ]
    )
    pullout, under_sink = scene['placements']

    assert_equal ['base', 'waste', 600.0, 650.0, 597.0, 2, 0],
                 [pullout['level'], pullout['kind'], pullout['width_mm'],
                  pullout['height_mm'], pullout['depth_mm'],
                  pullout['drawers'], pullout['shelves']]
    assert_equal 'generic_waste_sorting_40l',
                 pullout['waste_model']['id']
    assert_equal ['base', 'sink', 600.0, 710.0, 597.0, 1, 0],
                 [under_sink['level'], under_sink['kind'],
                  under_sink['width_mm'], under_sink['height_mm'],
                  under_sink['depth_mm'], under_sink['drawers'],
                  under_sink['shelves']]
    assert_equal 'apron_ceramic', under_sink['fixture_model']['id']
    assert_equal 'generic_under_sink_waste_20l',
                 under_sink['waste_model']['id']
  end

  def test_under_sink_waste_does_not_hide_an_invalid_explicit_fixture
    invalid = {
      'id' => 'W1', 'run_id' => 'A', 'level' => 'base',
      'kind' => 'storage', 'front' => 'under_sink_waste_sorting_600',
      'position_mm' => 0, 'fixture_model' => false
    }
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID, 'runs' => [run_record],
        'placements' => [invalid]
      )
    end
    assert_match(/Unknown appliance or fixture model|fixture_model/, error.message)
  end

  def test_under_sink_waste_height_tracks_a_taller_plinth
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'build_settings' => {
        'resolved_dimensions' => { 'plinth_height_mm' => 100 }
      },
      'runs' => [run_record('A', 600)],
      'placements' => [
        { 'id' => 'W1', 'run_id' => 'A', 'level' => 'base',
          'position_mm' => 0, 'width_mm' => 600, 'height_mm' => 710,
          'front' => 'under_sink_waste_sorting_600' }
      ]
    )

    assert_equal 730.0, scene['placements'].first['height_mm']
  end

  def test_fixed_waste_envelope_cannot_escape_scene_extent_after_plinth_adjustment
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'build_settings' => {
          'resolved_dimensions' => {
            'plinth_height_mm' => Scene::MAX_RUN_LENGTH_MM
          }
        },
        'runs' => [run_record('A', 600)],
        'placements' => [{
          'id' => 'W1', 'run_id' => 'A', 'level' => 'base',
          'front' => 'under_sink_waste_sorting_600', 'position_mm' => 0
        }]
      )
    end

    assert_match(/Freeform placement W1 height.*no more than 60000 mm/, error.message)
  end

  def test_freeform_finishing_parts_are_normalized_without_losing_position
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'build_settings' => {
        'resolved_dimensions' => { 'front_thickness_mm' => 21 }
      },
      'runs' => [run_record('A', 1200)],
      'placements' => [
        {
          'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'kind' => 'storage', 'front' => 'door',
          'position_mm' => 125, 'width_mm' => 600,
          'finishing_parts' => {
            'left_side' => 'end', 'right_side' => 'cover',
            'upstand' => true, 'upstand_height_mm' => 140
          }
        }
      ]
    )

    placement = scene['placements'].first
    finishing = placement['finishing_parts']
    assert_equal 125.0, placement['position_mm']
    assert_equal ['end', 'cover'],
                 [finishing['left_side'], finishing['right_side']]
    assert_equal 21.0, finishing['panel_thickness_mm']
    assert_equal true, finishing['upstand']
    assert_equal 140.0, finishing['upstand_height_mm']
    assert_equal 20.0, finishing['upstand_thickness_mm']
  end

  def test_freeform_placement_preserves_a_bounded_open_amount
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record('A', 1200)],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
          'kind' => 'storage', 'front' => 'door',
          'position_mm' => 0, 'width_mm' => 600, 'open' => 100 },
        { 'id' => 'F2', 'run_id' => 'A', 'level' => 'wall',
          'kind' => 'storage', 'front' => 'door',
          'position_mm' => 600, 'width_mm' => 600, 'open' => 0 }
      ]
    )

    assert_equal [100.0, 0.0], scene['placements'].map { |entry| entry['open'] }
  end

  def test_freeform_placement_rejects_an_invalid_open_amount
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
            'kind' => 'storage', 'front' => 'door',
            'position_mm' => 0, 'width_mm' => 600, 'open' => 101 }
        ]
      )
    end
    assert_match(/open must be between 0 and 100/, error.message)
  end

  def test_freeform_wall_placement_cannot_carry_an_upstand
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'W1', 'run_id' => 'A', 'level' => 'wall',
            'kind' => 'storage', 'front' => 'door',
            'position_mm' => 0, 'width_mm' => 600,
            'finishing_parts' => { 'upstand' => true } }
        ]
      )
    end
    assert_match(/upstand only on an eligible base cabinet/, error.message)
  end

  def test_freeform_fixed_product_cannot_carry_a_cover_panel
    error = assert_raises(ArgumentError) do
      Scene.parse(
        'schema_id' => Scene::SCHEMA_ID,
        'runs' => [run_record],
        'placements' => [
          { 'id' => 'FC1', 'run_id' => 'A',
            'front' => 'freestanding_cooker_600', 'position_mm' => 0,
            'finishing_parts' => { 'right_side' => 'cover' } }
        ]
      )
    end
    assert_match(/cannot carry end or cover panels/, error.message)
  end

  def test_l_and_g_runs_keep_topology_and_room_facing_handedness
    runs = [
      run_record('A', 2600),
      run_record('B', 2100).merge(
        'origin_mm' => [2600, 0],
        'direction' => [0, 1],
        'room_facing_normal' => [1, 0]
      ),
      run_record('P', 1200).merge(
        'kind' => 'peninsula',
        'origin_mm' => [2600, 2100],
        'direction' => [-1, 0],
        'room_facing_normal' => [0, 1],
        'levels' => { 'base' => { 'cabinet_depth_mm' => 619 } }
      )
    ]
    join = {
      'id' => 'P1', 'type' => 'peninsula_terminal', 'run_ids' => %w[B P],
      'run_ends' => { 'B' => 'end', 'P' => 'start' },
      'levels' => { 'base' => { 'takeoff_mm' => { 'B' => 0, 'P' => 0 } } }
    }
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID, 'runs' => runs, 'joins' => [join]
    )

    assert_equal %w[A B P], scene['runs'].map { |run| run['id'] }
    scene['runs'].each do |run|
      assert KitchenCrafter::LayoutContract.right_handed_placement?(
        run['direction'], run['room_facing_normal']
      )
    end
    assert_equal 1, scene['runs'].count { |run| run['kind'] == 'peninsula' }
  end

  def test_builder_metadata_identifies_only_freeform_roots_and_modules
    root = { 'freeform_scene_schema' => Scene::SCHEMA_ID,
             'freeform_scene_role' => 'root' }
    module_settings = { 'freeform_scene_schema' => Scene::SCHEMA_ID,
                        'freeform_scene_role' => 'module' }

    assert Builder.managed_root_settings?(root)
    refute Builder.managed_root_settings?(module_settings)
    assert Builder.managed_settings?(module_settings)
  end

  def test_freeform_edit_payload_restores_u_room_and_planning_controls
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'shape' => 'u',
      'build_settings' => {
        'builder_options' => {
          'planning_profile' => 'european_metric', 'cooks' => 'multiple'
        }
      },
      'provenance' => {
        'request_seed' => 0,
        'layout_preferences' => {
          'fridge_side' => 'left', 'fridge_model' => 'top_freezer_700',
          'sink_gap' => 'adjacent', 'oven_sink_gap' => 'adjacent'
        },
        'requested_layout_preferences' => { 'sink_leg' => 'short' }
      },
      'runs' => [
        run_record('A', 2500).merge(
          'direction' => [0, 1], 'room_facing_normal' => [1, 0]
        ),
        run_record('B', 3200).merge(
          'origin_mm' => [3200, 0], 'direction' => [-1, 0],
          'room_facing_normal' => [0, 1]
        ),
        run_record('C', 2700).merge(
          'origin_mm' => [3200, 2700], 'direction' => [0, -1],
          'room_facing_normal' => [-1, 0]
        )
      ]
    )
    payload = Builder.edit_payload(
      Builder::SCENE_ATTRIBUTE => JSON.generate(scene)
    )

    assert_equal 'u', payload['shape']
    assert_equal [3200.0, 2500.0, 2700.0],
                 [payload['run_length'], payload['leg_b_length'], payload['leg_c_length']]
    assert_equal 0, payload['seed']
    assert_equal 'european_metric', payload['planning_profile']
    assert_equal 'multiple', payload['cooks']
    assert_equal 'left', payload['fridge_side']
    assert_equal 'top_freezer_700', payload['fridge_model']
    assert_equal 'adjacent', payload['sink_gap']
    assert_equal 'short', payload['sink_leg']
    assert_equal 'one_cabinet', payload['oven_sink_gap']
  end

  def test_freeform_edit_payload_reconstructs_missing_preferences_from_scene
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'runs' => [run_record('A', 3000)],
      'placements' => [
        { 'id' => 'RF1', 'run_id' => 'A', 'level' => 'tall',
          'kind' => 'refrigeration', 'front' => 'freestanding_fridge_836',
          'position_mm' => 0, 'width_mm' => 836 }
      ]
    )
    payload = Builder.edit_payload(
      Builder::SCENE_ATTRIBUTE => JSON.generate(scene)
    )

    assert_equal 'freestanding_fridge_836', payload['fridge_model']
    assert_equal 'adjacent', payload['sink_gap']
    assert_equal 'one_cabinet', payload['oven_sink_gap']
  end

  def test_freeform_edit_payload_prefers_actual_refrigerators_over_stale_provenance
    fixed_scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'provenance' => {
        'layout_preferences' => {
          'fridge_model' => 'integrated_fridge_freezer_540'
        }
      },
      'runs' => [run_record('A', 3000)],
      'placements' => [
        { 'id' => 'RF1', 'run_id' => 'A', 'level' => 'tall',
          'kind' => 'refrigeration', 'front' => 'freestanding_fridge_836',
          'position_mm' => 0, 'width_mm' => 836 }
      ]
    )
    fixed_payload = Builder.edit_payload(
      Builder::SCENE_ATTRIBUTE => JSON.generate(fixed_scene)
    )
    assert_equal 'freestanding_fridge_836', fixed_payload['fridge_model']

    double_scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'provenance' => {
        'layout_preferences' => { 'fridge_model' => 'freestanding_fridge_836' }
      },
      'runs' => [run_record('A', 3000)],
      'placements' => [
        { 'id' => 'RF1', 'run_id' => 'A', 'level' => 'tall',
          'kind' => 'refrigeration', 'front' => 'fridge_freezer',
          'position_mm' => 0, 'width_mm' => 600 },
        { 'id' => 'RF2', 'run_id' => 'A', 'level' => 'tall',
          'kind' => 'refrigeration', 'front' => 'fridge_freezer',
          'position_mm' => 600, 'width_mm' => 600 }
      ]
    )
    double_payload = Builder.edit_payload(
      Builder::SCENE_ATTRIBUTE => JSON.generate(double_scene)
    )
    assert_equal 'integrated_fridge_freezer_1200', double_payload['fridge_model']
  end

  def test_freeform_seamless_worktop_excludes_tall_fridge_and_cuts_sink_faucet_and_hob
    scene = Scene.parse(
      'schema_id' => Scene::SCHEMA_ID,
      'name' => 'Freeform Worktop Regression',
      'build_settings' => {
        'style_id' => 'shaker',
        'seamless_worktop' => true,
        'resolved_dimensions' => {
          'base_height_mm' => 880, 'cabinet_depth_mm' => 619,
          'wall_cabinet_height_mm' => 800, 'wall_cabinet_depth_mm' => 389,
          'wall_mount_height_mm' => 1500, 'worktop_thickness_mm' => 38,
          'front_thickness_mm' => 19, 'carcass_thickness_mm' => 18,
          'plinth_height_mm' => 80, 'tall_height_mm' => 2280
        }
      },
      'runs' => [run_record('A', 3000)],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'tall',
          'kind' => 'refrigeration', 'front' => 'fridge_freezer',
          'position_mm' => 0, 'width_mm' => 600,
          'height_mm' => 2280, 'depth_mm' => 619,
          'occupies_levels' => %w[base wall], 'drawers' => 0, 'shelves' => 0 },
        { 'id' => 'F2', 'run_id' => 'A', 'level' => 'base',
          'kind' => 'sink', 'front' => 'door',
          'position_mm' => 600, 'width_mm' => 600,
          'height_mm' => 880, 'depth_mm' => 619,
          'fixture_model' => { 'id' => 'apron_ceramic', 'version' => 1 },
          'drawers' => 0, 'shelves' => 1 },
        { 'id' => 'F3', 'run_id' => 'A', 'level' => 'base',
          'kind' => 'oven', 'front' => 'oven_housing',
          'position_mm' => 1200, 'width_mm' => 600,
          'height_mm' => 880, 'depth_mm' => 619,
          'cooktop_model' => { 'id' => 'generic_hob_600', 'version' => 1 },
          'drawers' => 1, 'shelves' => 0 },
        { 'id' => 'F4', 'run_id' => 'A', 'level' => 'base',
          'kind' => 'storage', 'front' => 'drawers',
          'position_mm' => 1800, 'width_mm' => 600,
          'height_mm' => 880, 'depth_mm' => 619,
          'drawers' => 3, 'shelves' => 1 }
      ]
    )
    model = FakeModel.new
    slabs = []
    root = nil

    CabinetBuilder.stub(:add_definition, ->(_model, name) { FakeDefinition.new(name) }) do
      CabinetBuilder.stub(:build,
                          ->(_model, spec, _style, _front, _opts) {
                            FakeDefinition.new(spec[:name])
                          }) do
        CabinetBuilder.stub(:build_external_worktop,
                            lambda { |_model, _entities, width, depth, height,
                                     profiles, thickness, _opts, _standalone = false,
                                     _hidden_edges = nil|
                              slabs << [width, depth, height, profiles, thickness]
                            }) do
          CabinetBuilder.stub(:tag_opencutlist_materials, ->(_definition) { nil }) do
            root = Builder.build(model, scene)
          end
        end
      end
    end

    refute_nil root
    assert_equal [[:start, 'Build Freeform Kitchen'], [:commit]], model.operations
    assert_equal 1, slabs.length,
                 'adjacent freeform base placements must share one root-owned slab'
    width, depth, height, profiles, thickness = slabs.first
    assert_in_delta 1800.0, width, 0.001
    assert_in_delta 600.0, depth, 0.001
    assert_in_delta 880.0, height, 0.001
    assert_in_delta 38.0, thickness, 0.001
    assert_equal 3, profiles.length,
                 'the freeform slab needs one sink, one faucet, and one hob opening'
    assert profiles.any? { |profile| profile['width'].to_f == 515.0 }
    assert profiles.any? { |profile| profile['width'].to_f == 35.5 }
    hob = profiles.detect { |profile| profile['width'].to_f == 592.0 }
    refute_nil hob
    assert_in_delta 604.0, hob['x'].to_f, 0.001

    worktop = root.entities.instances.detect { |instance| instance.name == 'A worktop' }
    refute_nil worktop
    origin_x = worktop.transformation.origin[0].to_f / CabinetBuilder::MM
    assert_in_delta 600.0, origin_x, 0.001,
                    'the freeform slab must start after the tall fridge'
    assert_equal 'worktop', worktop.definition.get_attribute(
      CabinetBuilder::ADICT, LayoutBuilder::ADICT_ROLE
    )
    assert_equal 'Accessories', worktop.definition.get_attribute(
      CabinetBuilder::ADICT, 'category'
    )
    assert_equal 'worktop', worktop.definition.get_attribute(
      CabinetBuilder::ADICT, 'front'
    )
    assert_in_delta 1800.0, worktop.definition.get_attribute(
      CabinetBuilder::ADICT, 'width'
    ), 0.001
    assert_in_delta 38.0, worktop.definition.get_attribute(
      CabinetBuilder::ADICT, 'depth'
    ), 0.001
    assert_equal 'F2,F3,F4', worktop.definition.get_attribute(
      CabinetBuilder::ADICT, 'worktop_source_module_ids'
    )

    module_instances = root.entities.instances.select do |instance|
      instance.get_attribute(
        CabinetBuilder::ADICT, LayoutBuilder::ADICT_ROLE
      ) == 'module'
    end
    stamped_ids = module_instances.map do |instance|
      instance.get_attribute(
        CabinetBuilder::ADICT, LayoutBuilder::MODULE_ID_ATTRIBUTE
      )
    end
    assert_equal %w[F1 F2 F3 F4], stamped_ids.sort
    module_instances.each do |instance|
      assert_equal 'A', instance.get_attribute(
        CabinetBuilder::ADICT, LayoutBuilder::MODULE_RUN_ATTRIBUTE
      )
    end
  end
end

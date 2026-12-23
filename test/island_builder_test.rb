require 'minitest/autorun'
require 'minitest/mock'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/island_builder'

class IslandBuilderTest < Minitest::Test
  Builder = KitchenCrafter::Builder
  IslandBuilder = KitchenCrafter::IslandBuilder

  class RebuildEntities
    attr_reader :contents

    def initialize(contents = [])
      @contents = contents
    end

    def to_a
      @contents.dup
    end

    def add_instance(definition, _transformation)
      RebuildInstance.new(definition, self)
    end
  end

  class RebuildInstance
    def initialize(definition, parent)
      @definition = definition
      @parent = parent
      @valid = true
    end

    def explode
      @valid = false
    end

    def valid?
      @valid
    end
  end

  class RebuildDefinition
    attr_reader :entities, :instances
    attr_accessor :name

    def initialize(name, instances = [], contents = [])
      @name = name
      @instances = instances
      @entities = RebuildEntities.new(contents)
    end

    def valid?
      true
    end

    def delete_attribute(_dictionary, _key)
      nil
    end
  end

  class RebuildDefinitions
    attr_reader :removed

    def initialize
      @removed = []
    end

    def remove(definition)
      @removed << definition
    end
  end

  class RebuildModel
    attr_reader :definitions, :operations

    def initialize
      @definitions = RebuildDefinitions.new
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

  def test_default_recipe_is_four_600_mm_cabinets
    recipe = IslandBuilder.default_recipe

    assert_equal 'Island', recipe['category']
    assert_equal 2, recipe['recipe_version']
    assert_equal [600, 600, 600, 600], recipe['modules'].map { |item| item['width'] }
    assert_equal %w[door drawers drawers door],
                 recipe['modules'].map { |item| item['front'] }
    assert_equal [0, 4, 4, 0], recipe['modules'].map { |item| item['drawers'] }
    assert_equal 2400, IslandBuilder.cabinet_span(recipe)
    assert_equal 2440, IslandBuilder.finished_width(recipe)
    assert_equal 900, recipe['worktop_depth']
    assert_equal 20, recipe['worktop_thickness']
    assert_equal 'both', recipe['waterfall']
    assert_equal 880, recipe['waterfall_height']
    refute recipe.key?('stools')
    refute recipe['lamps']
  end

  def test_drawer_layout_profiles_round_trip_on_island_modules
    recipe = IslandBuilder.default_recipe
    recipe['modules'][1]['drawers'] = 2
    recipe['modules'][1]['drawer_profile'] = Builder::DRAWER_PROFILE_30_70
    recipe['modules'][2]['drawers'] = 4
    recipe['modules'][2]['drawer_profile'] = Builder::DRAWER_PROFILE_20_20_30_30

    normalized = IslandBuilder.normalize(recipe)
    assert_equal Builder::DRAWER_PROFILE_30_70,
                 normalized['modules'][1]['drawer_profile']
    assert_equal Builder::DRAWER_PROFILE_20_20_30_30,
                 normalized['modules'][2]['drawer_profile']

    invalid = recipe.dup
    invalid['modules'] = recipe['modules'].map(&:dup)
    invalid['modules'][1]['drawers'] = 3
    error = assert_raises(ArgumentError) { IslandBuilder.normalize(invalid) }
    assert_match(/requires exactly 2 drawer fronts/, error.message)
  end

  def test_rebuild_refuses_to_mutate_a_shared_island_definition
    shared = RebuildDefinition.new('Shared Island', [Object.new, Object.new], [Object.new])
    model = RebuildModel.new

    error = assert_raises(ArgumentError) do
      IslandBuilder.rebuild(model, shared, IslandBuilder.default_recipe)
    end

    assert_match(/shared island definition/, error.message)
    assert_equal 1, shared.entities.contents.length
    assert_empty model.operations
  end

  def test_failed_rebuild_keeps_the_existing_definition_geometry
    old_entity = Object.new
    existing = RebuildDefinition.new('Existing Island', [Object.new], [old_entity])
    staging = RebuildDefinition.new('Existing Island (rebuild)')
    model = RebuildModel.new
    recipe = IslandBuilder.default_recipe

    Builder.stub(:add_definition, staging) do
      IslandBuilder.stub(:populate, proc { raise 'staged island failure' }) do
        assert_raises(RuntimeError) do
          IslandBuilder.rebuild(model, existing, recipe)
        end
      end
    end

    assert_equal [old_entity], existing.entities.contents
    assert_equal [[:start, 'Rebuild Kitchen Island'], [:abort]], model.operations
  end

  def test_three_lamp_centres_honor_spacing_and_end_margins
    assert_equal [550.0, 1150.0, 1750.0],
                 Builder.island_lamp_centers(2300)
    assert_equal [575.0, 1200.0, 1825.0],
                 Builder.island_lamp_centers(2400)
    assert_equal [600.0, 1250.0, 1900.0],
                 Builder.island_lamp_centers(2500)
    assert_equal 3, Builder.island_lamp_count(2400)
    assert_equal [775.0, 1425.0], Builder.island_lamp_centers(2200)
    assert_equal [575.0, 1225.0], Builder.island_lamp_centers(1800)
    assert_equal [800.0], Builder.island_lamp_centers(1600)
    assert_equal 1, Builder.island_lamp_count(1600)
    assert_equal 0, Builder.island_lamp_count(329.9)
    assert_equal 3, Builder.island_lamp_count(2500.1)
  end

  def test_lamp_vertical_run_closes_exactly_at_the_three_metre_ceiling
    layout = Builder.island_lamp_vertical_layout(900)

    assert_equal 1700.0, layout[:shade_bottom]
    assert_equal 2000.0, layout[:shade_top]
    assert_equal 2970.0, layout[:canopy_bottom]
    assert_equal 970.0, layout[:cord_length]
    assert_equal 30.0, layout[:canopy_height]
    assert_equal 1300.0, layout[:total_drop]
    assert_equal 3000.0,
                 layout[:shade_bottom] + layout[:shade_height] +
                 layout[:cord_length] + layout[:canopy_height]
  end

  def test_woven_shade_inputs_stay_inside_the_330_by_300_mm_envelope
    outer_radius = Builder::ISLAND_LAMP_SHADE_DIAMETER_MM / 2.0
    assert_in_delta outer_radius,
                    Builder::ISLAND_LAMP_RIM_CENTER_RADIUS_MM +
                    Builder::ISLAND_LAMP_RIM_TUBE_RADIUS_MM, 0.001
    assert_in_delta 0.0,
                    Builder::ISLAND_LAMP_RIM_CENTER_Z_MM -
                    Builder::ISLAND_LAMP_RIM_TUBE_RADIUS_MM, 0.001
    weave_radius = Builder::ISLAND_LAMP_WEAVE_PROFILE.map(&:last).max +
                   0.9 + Builder::ISLAND_LAMP_WEAVE_STRAND_RADIUS_MM
    assert_operator weave_radius, :<=, outer_radius
    assert_equal 300.0, Builder::ISLAND_LAMP_SHADE_HEIGHT_MM
  end

  def test_lamp_vertical_run_requires_one_hundred_twenty_mm_above_the_shade
    assert Builder.island_lamp_vertical_layout(1780)
    error = assert_raises(ArgumentError) do
      Builder.island_lamp_vertical_layout(1780.1)
    end
    assert_match(/at least 120 mm/, error.message)
  end

  def test_lamps_are_additive_recipe_state_and_adapt_to_width
    recipe = IslandBuilder.default_recipe
    recipe['lamps'] = 'true'

    normalized = IslandBuilder.normalize(recipe)
    assert_equal true, normalized['lamps']
    assert_equal 2, normalized['recipe_version']

    too_narrow = recipe.dup
    too_narrow['modules'] = recipe['modules'].map(&:dup)
    too_narrow['modules'][1]['width'] = 400
    recovered = IslandBuilder.normalize(too_narrow)
    assert_equal true, recovered['lamps'],
                 'an invalid active layout must remain readable so it can be removed'
    assert_equal 2240, IslandBuilder.finished_width(recovered)
    assert IslandBuilder.lamp_layout_available?(recovered)
    layout = Builder.island_lamp_layout(2240, recovered['worktop_depth'], 900)
    assert_equal 2, layout[:count]
  end

  def test_lamps_reject_an_island_too_tall_for_the_fixed_ceiling
    recipe = IslandBuilder.default_recipe
    recipe['lamps'] = true
    recipe['body_height'] = 1700

    error = assert_raises(ArgumentError) { IslandBuilder.normalize(recipe) }
    assert_match(/at least 120 mm/, error.message)
  end

  def test_lamp_layout_availability_checks_width_and_vertical_run
    recipe = IslandBuilder.default_recipe
    assert IslandBuilder.lamp_layout_available?(recipe)

    too_wide = IslandBuilder.default_recipe
    too_wide['modules'][0]['width'] = 800
    assert IslandBuilder.lamp_layout_available?(too_wide)
    assert_equal 3, Builder.island_lamp_count(IslandBuilder.finished_width(too_wide))

    too_tall = IslandBuilder.default_recipe
    too_tall['body_height'] = 2400
    refute IslandBuilder.lamp_layout_available?(too_tall)
  end

  def test_island_base_is_a_distinct_white_metal_style
    builder = KitchenCrafter::Builder

    assert_includes builder::BASE_STYLES, 'island_base'
    assert_equal 'island_base', builder.normalized_base_style('island_base')
    assert_equal 'plinth', builder.normalized_base_style('not-a-base')
    assert_equal '#f4f4f1', builder::ISLAND_BASE_COLOR

    recipe = IslandBuilder.default_recipe
    settings = {
      'category' => 'Island',
      'base' => 'island_base',
      IslandBuilder::RECIPE_ATTRIBUTE => JSON.generate(recipe)
    }
    assert_equal 'island_base', IslandBuilder.edit_payload(settings)['base']
  end

  def test_island_base_defaults_to_the_island_base_style
    # The cabinet form keeps its recessed-plinth fallback; only the island
    # resolves a missing or unrecognised value to the dedicated island base.
    assert_equal 'island_base', IslandBuilder.normalized_island_base_style(nil)
    assert_equal 'island_base', IslandBuilder.normalized_island_base_style('')
    assert_equal 'island_base', IslandBuilder.normalized_island_base_style('not-a-base')
    assert_equal 'plinth', Builder.normalized_base_style(nil)

    # An explicit choice still wins, so an existing plinth island rebuilds
    # as a plinth.
    assert_equal 'plinth', IslandBuilder.normalized_island_base_style('plinth')
    assert_equal 'legs', IslandBuilder.normalized_island_base_style('legs')
    assert_equal 'builtin', IslandBuilder.normalized_island_base_style('builtin')
  end

  def test_island_worktop_edge_defaults_to_the_marble_bevel_profile
    assert_equal 'bevel', IslandBuilder::ISLAND_WORKTOP_PROFILE
    assert_equal 'bevel', IslandBuilder.normalized_island_worktop_profile(nil)
    assert_equal 'bevel', IslandBuilder.normalized_island_worktop_profile('')
    assert_equal 'bevel', IslandBuilder.normalized_island_worktop_profile('not-a-profile')

    # Every profile the dialog offers survives an explicit pick.
    IslandBuilder::WORKTOP_PROFILES.each do |profile|
      assert_equal profile, IslandBuilder.normalized_island_worktop_profile(profile)
    end

    # The cabinet-side default stays bullnose.
    assert_equal 'bullnose',
                 Builder.normalize_construction_opts({})[:countertop_profile]
    # ...and the bevel profile the island asks for is a real cross-section.
    section = Builder.countertop_front_profile('bevel', 0.0, 0.0, 20.0)
    assert_operator section.length, :>=, 4
  end

  def test_island_worktop_build_uses_the_selected_edge_profile
    source = File.read(File.expand_path('../kitchen_crafter/island_builder.rb', __dir__)).gsub("\r\n", "\n")
    populate = source[/def populate\(.*?^    end$/m].to_s

    assert_match(/countertop_profile:\s*build_opts\[:countertop_profile\]/,
                 populate)
    refute_match(/countertop_profile:\s*['"]square['"]/, populate)
  end

  def test_island_countertop_controls_are_independent_and_migrate_old_recipes
    recipe = IslandBuilder.default_recipe
    recipe['recipe_version'] = 1
    recipe.delete('worktop_thickness')
    recipe.delete('waterfall')
    recipe.delete('lamps')
    recipe['countertop_thickness'] = 80

    migrated = IslandBuilder.normalize(recipe)

    assert_equal 2, migrated['recipe_version']
    assert_equal 20, migrated['worktop_thickness']
    assert_equal 'both', migrated['waterfall']
    assert_equal false, migrated['lamps']

    migrated['worktop_thickness'] = 38
    migrated['waterfall'] = 'both'
    configured = IslandBuilder.normalize(migrated)
    assert_equal 38, configured['worktop_thickness']
    assert_equal 'both', configured['waterfall']

    configured['waterfall'] = 'none'
    assert_equal 'none', IslandBuilder.normalize(configured)['waterfall']
  end

  def test_unknown_waterfall_and_boolean_values_are_refused
    recipe = IslandBuilder.default_recipe
    recipe['waterfall'] = 'front'
    error = assert_raises(ArgumentError) { IslandBuilder.normalize(recipe) }
    assert_match(/Unknown island waterfall side/, error.message)

    recipe = IslandBuilder.default_recipe
    recipe['lamps'] = 'perhaps'
    error = assert_raises(ArgumentError) { IslandBuilder.normalize(recipe) }
    assert_match(/Island boolean must be true or false/, error.message)
  end

  def test_nonfinite_island_dimensions_are_reported_as_nonfinite
    recipe = IslandBuilder.default_recipe.merge('body_height' => Float::INFINITY)
    error = assert_raises(ArgumentError) { IslandBuilder.normalize(recipe) }
    assert_match(/body_height must be finite/, error.message)
  end

  def test_legacy_numeric_lamp_flags_round_trip_as_integer_or_float
    [1, 1.0].each do |value|
      recipe = IslandBuilder.default_recipe.merge('lamps' => value)
      normalized = IslandBuilder.normalize(recipe)
      assert_equal true, normalized['lamps']
    end

    [0, 0.0].each do |value|
      recipe = IslandBuilder.default_recipe.merge('lamps' => value)
      normalized = IslandBuilder.normalize(recipe)
      assert_equal false, normalized['lamps']
    end
  end

  def test_legacy_stool_flag_is_ignored_at_the_recipe_boundary
    recipe = IslandBuilder.default_recipe.merge('stools' => true)
    normalized = IslandBuilder.normalize(recipe)

    refute normalized.key?('stools')
    assert_equal 900, normalized['worktop_depth']
  end

  def test_module_widths_are_authoritative_for_a_smaller_island
    recipe = IslandBuilder.default_recipe
    recipe['modules'].each_with_index do |item, index|
      item['width'] = [600, 400, 400, 600][index]
    end
    recipe['left_overhang'] = 15
    recipe['right_overhang'] = 25

    normalized = IslandBuilder.normalize(recipe)

    assert_equal [600, 400, 400, 600],
                 normalized['modules'].map { |item| item['width'] }
    assert_equal 2000, IslandBuilder.cabinet_span(normalized)
    assert_equal 2080, IslandBuilder.finished_width(normalized)
  end

  def test_waterfalls_reserve_outer_side_bands_around_the_cabinet_row
    recipe = IslandBuilder.default_recipe
    recipe['waterfall'] = 'both'

    normalized = IslandBuilder.normalize(recipe)

    assert_equal 20.0,
                 IslandBuilder.waterfall_side_band(
                   normalized['waterfall'], normalized['worktop_thickness'], :left
                 )
    assert_equal 20.0,
                 IslandBuilder.waterfall_side_band(
                   normalized['waterfall'], normalized['worktop_thickness'], :right
                 )
    assert_equal 2440, IslandBuilder.finished_width(normalized)

    left_only = recipe.merge('waterfall' => 'left')
    assert_equal 2420, IslandBuilder.finished_width(left_only)
    assert_equal 0.0,
                 IslandBuilder.waterfall_side_band('left', 20, :right)
  end

  def test_waterfall_height_is_configurable_and_legacy_recipes_follow_island_height
    recipe = IslandBuilder.default_recipe
    recipe.delete('waterfall_height')
    recipe['waterfall'] = 'both'

    migrated = IslandBuilder.normalize(recipe)

    assert_equal 880, migrated['waterfall_height']

    recipe['waterfall_height'] = 700
    configured = IslandBuilder.normalize(recipe)
    assert_equal 700, configured['waterfall_height']

    recipe['waterfall_height'] = 881
    assert_raises(ArgumentError) { IslandBuilder.normalize(recipe) }
  end

  def test_recipe_parser_accepts_zero_plinth_and_decimal_dimensions
    recipe = IslandBuilder.default_recipe
    recipe['plinth_h'] = 0
    recipe.delete('waterfall_height')
    recipe['modules'][1]['width'] = 412.5

    normalized = IslandBuilder.parse(JSON.generate(recipe))

    assert_equal 0, normalized['plinth_h']
    assert_equal 412.5, normalized['modules'][1]['width']
    assert_equal 800, normalized['waterfall_height']
  end

  def test_island_resolves_legacy_auto_door_modes_at_the_recipe_boundary
    recipe = IslandBuilder.default_recipe
    recipe['body_height'] = 820
    recipe['modules'] = [
      { 'id' => 'M1', 'width' => 600, 'front' => 'door',
        'doors' => 'auto', 'hinge' => 'left' },
      { 'id' => 'M2', 'width' => 800, 'front' => 'door',
        'doors' => 'auto', 'hinge' => 'right' },
      { 'id' => 'M3', 'width' => 600, 'front' => 'built_in_dishwasher_598',
        'doors' => 'auto' }
    ]

    normalized = IslandBuilder.normalize(recipe)

    assert_equal %w[single double single],
                 normalized['modules'].map { |item| item['doors'] }
  end

  def test_module_open_amount_is_optional_and_survives_normalization
    recipe = IslandBuilder.default_recipe
    recipe['modules'][0]['open'] = 100
    recipe['modules'][1]['open'] = '0'

    normalized = IslandBuilder.normalize(recipe)

    assert_equal 100.0, normalized['modules'][0]['open']
    assert_equal 0.0, normalized['modules'][1]['open']
    refute normalized['modules'][2].key?('open')

    recipe['modules'][0]['open'] = 101
    assert_raises(ArgumentError) { IslandBuilder.normalize(recipe) }
  end

  def test_invalid_module_configuration_is_rejected
    duplicate = IslandBuilder.default_recipe
    duplicate['modules'][1]['id'] = duplicate['modules'][0]['id']
    assert_raises(ArgumentError) { IslandBuilder.normalize(duplicate) }

    unsupported = IslandBuilder.default_recipe
    unsupported['modules'][0]['front'] = 'oven'
    assert_raises(ArgumentError) { IslandBuilder.normalize(unsupported) }

    too_narrow = IslandBuilder.default_recipe
    too_narrow['modules'][0]['width'] = 199
    assert_raises(ArgumentError) { IslandBuilder.normalize(too_narrow) }
  end

  def test_explicit_null_modules_are_not_replaced_with_default_cabinets
    malformed = IslandBuilder.default_recipe
    malformed['modules'] = nil

    error = assert_raises(ArgumentError) { IslandBuilder.normalize(malformed) }
    assert_match(/Island modules must contain between 1 and 12 cabinets/, error.message)
  end

  def test_island_recipe_accepts_appliance_and_service_modules
    recipe = IslandBuilder.default_recipe
    recipe['body_height'] = 820
    recipe['modules'] = [
      {
        'id' => 'M1', 'width' => 600, 'front' => 'door',
        'sink_model' => 'apron_ceramic', 'shelves' => 1,
        'hinge' => 'left', 'doors' => 'single'
      },
      {
        'id' => 'M2', 'width' => 600, 'front' => 'drawers',
        'drawers' => 4, 'cooktop_model' => 'generic_gas_hob_600'
      },
      {
        'id' => 'M3', 'width' => 600, 'front' => 'oven_housing',
        'appliance_model' => 'built_in_combi_microwave_595'
      },
      { 'id' => 'M4', 'width' => 600, 'front' => 'built_in_dishwasher_598' },
      { 'id' => 'M5', 'width' => 600, 'front' => 'pullout_waste_sorting_600' },
      { 'id' => 'M6', 'width' => 600, 'front' => 'under_sink_waste_sorting_600' },
      { 'id' => 'M7', 'width' => 600, 'front' => 'mini_fridge' }
    ]

    normalized = IslandBuilder.normalize(recipe)

    assert_equal [
      'door', 'drawers', 'oven_housing', 'built_in_dishwasher_598',
      'pullout_waste_sorting_600', 'under_sink_waste_sorting_600',
      'under_counter_fridge'
    ], normalized['modules'].map { |item| item['front'] }
    assert_equal 'apron_ceramic', normalized['modules'][0]['sink_model']
    assert_equal 'generic_gas_hob_600', normalized['modules'][1]['cooktop_model']
    assert_equal 'built_in_combi_microwave_595',
                 normalized['modules'][2]['appliance_model']
    assert_equal 'apron_ceramic', normalized['modules'][5]['sink_model']
    assert_equal 820, normalized['body_height']
    assert_equal 4200, IslandBuilder.cabinet_span(normalized)
  end

  def test_appliance_modules_reject_hosts_that_cannot_fit_the_product
    recipe = IslandBuilder.default_recipe
    recipe['modules'][0]['front'] = 'under_counter_fridge'
    recipe['body_height'] = 820
    recipe['cabinet_depth'] = 579
    error = assert_raises(ArgumentError) { IslandBuilder.normalize(recipe) }
    assert_match(/580 mm clear opening depth/, error.message)

    recipe = IslandBuilder.default_recipe
    recipe['modules'][0]['front'] = 'under_counter_fridge'
    recipe['body_height'] = 820
    recipe['modules'][0]['width'] = 599
    error = assert_raises(ArgumentError) { IslandBuilder.normalize(recipe) }
    assert_match(/exact 600 mm/, error.message)
  end

  def test_island_appliance_options_meet_the_leaf_builder_contract
    recipe = IslandBuilder.default_recipe
    recipe['body_height'] = 900
    fronts = %w[oven_housing pullout_waste_sorting_600 under_sink_waste_sorting_600 built_in_dishwasher_598]
    recipe['modules'] = fronts.each_with_index.map do |front, index|
      { 'id' => "M#{index}", 'front' => front, 'width' => 600 }
    end
    modules = IslandBuilder.normalize(recipe)['modules']
    assert_equal [1, 2, 1, 0], modules.map { |m| m['drawers'] }
    modules.each do |m|
      assert Builder.validate_storage_counts!(
        { category: 'Base', front: m['front'], drawers: m['drawers'] },
        { shelves: m['shelves'], drawers: m['drawers'] }
      )
    end
  end

  def test_floor_appliances_use_body_plus_plinth_for_the_opening
    recipe = IslandBuilder.default_recipe
    recipe['body_height'] = 800
    recipe['plinth_h'] = 80
    %w[under_counter_fridge built_in_dishwasher_598].each do |front|
      recipe['modules'] = [{ 'id' => 'M1', 'front' => front, 'width' => 600 }]
      modules = IslandBuilder.normalize(recipe)['modules']
      assert_empty Builder.island_plinth_segments(modules)
    end
  end

  def test_bar_fridge_cuts_a_floor_opening_through_the_shared_island_base
    modules = [
      { 'width' => 600, 'front' => 'door' },
      { 'width' => 600, 'front' => 'under_counter_fridge' },
      { 'width' => 400, 'front' => 'drawers' },
      { 'width' => 600, 'front' => 'under_counter_fridge' },
      { 'width' => 300, 'front' => 'door' }
    ]

    segments = Builder.island_plinth_segments(modules)

    assert_equal [[0.0, 600.0], [1200.0, 400.0], [2200.0, 300.0]],
                 segments.map { |segment| [segment[:offset], segment[:width]] }
    assert_equal [[0], [2], [4]],
                 segments.map { |segment| segment[:module_indexes] }
    assert_equal [{ offset: 0.0, width: 2000.0,
                    module_indexes: [0, 1, 2, 3] }],
                 Builder.island_plinth_segments([600, 400, 400, 600])
  end

  def test_worktop_must_cover_the_configured_cabinet_envelope
    recipe = IslandBuilder.default_recipe
    recipe['cabinet_depth'] = 600
    recipe['front_overhang'] = 20
    recipe['worktop_depth'] = 619

    error = assert_raises(ArgumentError) { IslandBuilder.normalize(recipe) }
    assert_match(/worktop_depth/, error.message)
    assert_match(/front thickness/, error.message)
  end

  def test_recipe_validation_uses_the_selected_front_thickness
    recipe = IslandBuilder.default_recipe
    recipe['cabinet_depth'] = 600
    recipe['front_overhang'] = 20
    recipe['worktop_depth'] = 635

    assert_raises(ArgumentError) { IslandBuilder.normalize(recipe) }

    construction = Builder.normalize_construction_opts(front_thickness: 15)
    normalized = IslandBuilder.normalize(recipe, construction)
    assert_equal 635, normalized['worktop_depth']

    settings = {
      'category' => 'Island',
      'front_thickness' => 15,
      IslandBuilder::RECIPE_ATTRIBUTE => JSON.generate(recipe)
    }
    restored = IslandBuilder.recipe_from_settings(settings)
    assert_equal 635, restored['worktop_depth']
  end

  def test_waste_sorter_validation_uses_the_selected_panel_thickness
    recipe = IslandBuilder.default_recipe
    recipe['modules'] = [
      { 'id' => 'M1', 'width' => 600,
        'front' => 'pullout_waste_sorting_600' }
    ]

    assert IslandBuilder.normalize(recipe)

    construction = Builder.normalize_construction_opts(panel_thickness: 30)
    error = assert_raises(ArgumentError) do
      IslandBuilder.normalize(recipe, construction)
    end
    assert_match(/side clearance/, error.message)
  end

  def test_cooktop_validation_uses_the_selected_panel_thickness
    recipe = IslandBuilder.default_recipe
    recipe['modules'] = [
      { 'id' => 'M1', 'width' => 600, 'front' => 'drawers', 'drawers' => 4,
        'cooktop_model' => 'generic_gas_hob_600' }
    ]

    assert IslandBuilder.normalize(recipe)

    construction = Builder.normalize_construction_opts(panel_thickness: 30)
    error = assert_raises(ArgumentError) do
      IslandBuilder.normalize(recipe, construction)
    end
    assert_match(/clear width/, error.message)
  end

  def test_edit_payload_round_trips_recipe_and_root_settings
    recipe = IslandBuilder.default_recipe
    recipe['modules'][1]['width'] = 400
    settings = {
      'category' => 'Island',
      'style' => 'shaker',
      'ftype' => 'color',
      'fvalue' => '#123456',
      'base' => 'island_base',
      IslandBuilder::RECIPE_ATTRIBUTE => JSON.generate(recipe)
    }

    payload = IslandBuilder.edit_payload(settings)

    assert_equal 'Island', payload['category']
    assert_equal 'shaker', payload['style']
    assert_equal '#123456', payload['fvalue']
    assert_equal 'island_base', payload['base']
    assert_equal 400, payload['modules'][1]['width']
    refute payload.key?(IslandBuilder::RECIPE_ATTRIBUTE)
  end

  def test_nested_island_members_are_not_independent_products
    assert IslandBuilder.nested_member_settings?('island_role' => 'module')
    assert IslandBuilder.nested_member_settings?('island_role' => 'worktop')
    assert IslandBuilder.nested_member_settings?('island_role' => 'stool')
    assert IslandBuilder.nested_member_settings?('island_role' => 'lamp')
    refute IslandBuilder.nested_member_settings?('category' => 'Island')
    refute IslandBuilder.nested_member_settings?('category' => 'Base')
  end
end

class IslandBuilderTest
  def test_matching_dishwasher_ends
    dw = { 'front' => 'built_in_dishwasher_598' }
    base = { 'front' => 'door' }
    opts = { finish_panel_thickness: 21 }
    assert_equal [21, 21], IslandBuilder.dishwasher_ends([dw, base], 'none', opts)
    assert_equal [21, 21], IslandBuilder.dishwasher_ends([base, dw], 'none', opts)
    assert_equal [0, 0], IslandBuilder.dishwasher_ends([base, dw, base], 'none', opts)
    assert_equal [0, 0], IslandBuilder.dishwasher_ends([dw, base], 'left', opts)
    assert_equal [21, 0], IslandBuilder.dishwasher_ends([dw, base], 'right', opts)
    assert_equal [0, 0], IslandBuilder.dishwasher_ends([dw], 'both', opts)
  end
end

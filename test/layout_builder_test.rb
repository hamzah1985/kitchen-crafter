require 'minitest/autorun'
require 'minitest/mock' # Object#stub; Minitest 6 moved it to the minitest-mock gem
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_recipe'
require 'kitchen_crafter/layout_openings'
require 'kitchen_crafter/planning_request'
require 'kitchen_crafter/layout_upper_planner'
require 'kitchen_crafter/layout_l_planner'
require 'kitchen_crafter/layout_migration'
require 'kitchen_crafter/layout_planner'
require 'kitchen_crafter/worktop_planner'
require 'kitchen_crafter/island_builder'
require 'kitchen_crafter/layout_builder'
require 'kitchen_crafter/kitchen_sets'

# Milestone 1: the builder consumes a recipe verbatim and never regenerates.
class LayoutBuilderTest < Minitest::Test
  LB = KitchenCrafter::LayoutBuilder
  Planner = KitchenCrafter::LayoutPlanner
  P = KitchenCrafter::PlanningRequest
  Builder = KitchenCrafter::Builder

  # --- minimal doubles ------------------------------------------------------

  class FakeEntities
    attr_reader :instances

    def initialize
      @instances = []
    end

    def add_instance(definition, transformation)
      instance = FakeInstance.new(definition, transformation, self)
      @instances << instance
      if definition.respond_to?(:instances) &&
         !definition.instances.include?(instance)
        definition.instances << instance
      end
      instance
    end
  end

  class FakeInstance
    attr_reader :definition, :transformation, :parent
    attr_accessor :name, :layer, :material
    attr_writer :hidden, :locked, :casts_shadows, :receives_shadows

    def initialize(definition, transformation, parent = nil)
      @definition = definition
      @transformation = transformation
      @parent = parent
      @attributes = {}
      @hidden = false
      @locked = false
      @casts_shadows = true
      @receives_shadows = true
      @erased = false
    end

    def get_attribute(dict, key, fallback = nil)
      (@attributes[dict] || {}).fetch(key, fallback)
    end

    def set_attribute(dict, key, value)
      (@attributes[dict] ||= {})[key] = value
    end

    def hidden?
      @hidden
    end

    def locked?
      @locked
    end

    def casts_shadows?
      @casts_shadows
    end

    def receives_shadows?
      @receives_shadows
    end

    def erase!
      raise 'cannot erase a locked instance' if locked?

      @erased = true
      @definition.instances.delete(self) if @definition.respond_to?(:instances)
    end

    def erased?
      @erased
    end
  end

  class FakeDefinition
    attr_reader :name, :entities, :attributes

    def initialize(name)
      @name = name
      @entities = FakeEntities.new
      @attributes = {}
    end

    def set_attribute(dict, key, value)
      (@attributes[dict] ||= {})[key] = value
    end

    def get_attribute(dict, key)
      (@attributes[dict] || {})[key]
    end
  end

  class FakeDefinitions
    attr_reader :removed

    def initialize
      @removed = []
    end

    def remove(definition)
      @removed << definition
    end
  end

  class SharedRootDefinition
    attr_reader :instances

    def initialize
      @instances = []
    end
  end

  class SharedRootInstance
    attr_reader :definition, :make_unique_calls

    def initialize(definition)
      @definition = definition
      @definition.instances << self
      @make_unique_calls = 0
    end

    def make_unique
      @make_unique_calls += 1
      @definition.instances.delete(self)
      @definition = SharedRootDefinition.new
      @definition.instances << self
      self
    end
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

  def recipe(length = 3000, seed = 42)
    Planner.generate(
      P.normalize(
        'seed' => seed,
        'layout_preferences' => { 'fridge_side' => 'left', 'sink_gap' => 'adjacent' },
        'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => length,
                     'room_facing_normal_status' => 'user_confirmed' }]
      )
    )
  end

  def quartz_sink_recipe
    Planner.generate(
      P.normalize(
        'seed' => 42,
        'layout_preferences' => {
          'fridge_side' => 'left', 'sink_gap' => 'adjacent'
        },
        'runs' => [{
          'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
          'room_facing_normal_status' => 'user_confirmed'
        }]
      ),
      'builder_options' => { 'sink_model' => 'quartz_double_760' }
    )
  end

  def wide_gas_hob_recipe(seamless = false)
    doc = recipe(3000, 42)
    host = doc['modules'].detect { |entry| entry['kind'] == 'oven' }
    donor = doc['modules'].detect do |entry|
      entry['level'] == 'base' && entry['kind'] == 'storage' &&
        entry['width_mm'].to_f >= 600.0
    end
    raise 'The test recipe needs a base slot and one 600 mm storage donor.' unless host && donor

    host['width_mm'] = 800.0
    host['kind'] = 'storage'
    host['front'] = 'door'
    host['drawers'] = 0
    host['shelves'] = 1
    host.delete('appliance_model')
    host['cooktop_model'] = { 'id' => 'generic_gas_hob_780', 'version' => 1 }
    donor['width_mm'] = donor['width_mm'].to_f - 200.0
    doc['build_settings']['seamless_worktop'] = seamless
    # The generated upper band mirrors the original 600 mm base seams. This
    # fixture is about the edited base host, so remove that independent band.
    doc['runs'].each { |run| run['levels'].delete('wall') }
    doc['modules'] = doc['modules'].reject { |entry| entry['level'] == 'wall' }
    KitchenCrafter::LayoutRecipe.normalize(doc)
  end

  # Runs a build with Builder stubbed, returning [root, specs, opts_list].
  def run_build(doc)
    model = FakeModel.new
    specs = []
    opts_list = []
    root = nil

    Builder.stub(:add_definition, ->(_m, name) { root = FakeDefinition.new(name) }) do
      Builder.stub(:build, lambda { |_m, spec, _style, _override, opts|
        specs << spec
        opts_list << opts
        FakeDefinition.new(spec[:name])
      }) do
        Builder.stub(:tag_opencutlist_materials, ->(_root) { nil }) do
          # FakeEntities has no add_face; a real countertop build would now
          # (correctly) abort instead of silently dropping the worktop.
          Builder.stub(:build_countertop, ->(*_args) { nil }) do
            root = LB.build(model, doc)
          end
        end
      end
    end

    [root, specs, opts_list]
  end

  def test_exterior_wall_hood_alone_lifts_to_the_gas_clearance_datum
    dims = {
      'base_height_mm' => 880,
      'worktop_thickness_mm' => 38
    }
    ordinary = { 'front' => 'door' }
    hood = { 'front' => Builder::WALL_MOUNTED_HOOD_598_FRONT }

    assert_equal 1480.0, LB.wall_module_elevation(ordinary, 1480, dims)
    assert_equal 1568.0, LB.wall_module_elevation(hood, 1480, dims)
    assert_equal 1600.0, LB.wall_module_elevation(hood, 1600, dims)
    assert_equal 1568.0, LB.wall_module_elevation(hood, 1480, {})
  end

  # --- the core guarantee: verbatim consumption ----------------------------

  # The definitive test. This recipe's widths are hand-edited away from anything
  # the planner would produce for its seed. If the builder regenerated, these
  # widths would be replaced.
  def test_the_builder_consumes_the_recipe_and_never_regenerates
    doc = recipe(3000, 42)
    index = {}
    doc['modules'].each { |m| index[m['id']] = m }
    ids = doc['runs'][0]['levels']['base']['module_ids_start_to_end']

    # Re-cut the storage modules to a lineup the planner would not emit.
    storage = ids.select { |module_id| index[module_id]['kind'] == 'storage' }
    assert_operator storage.length, :>=, 1
    total = storage.inject(0.0) { |sum, id| sum + index[id]['width_mm'] }
    index[storage.first]['width_mm'] = total - (300 * (storage.length - 1))
    storage.drop(1).each { |id| index[id]['width_mm'] = 300 }

    # Re-cutting base widths invalidates the mirrored wall band, which is a
    # separate concern; this test is about verbatim base consumption.
    doc['runs'][0]['levels'].delete('wall')
    doc['modules'] = doc['modules'].reject { |m| m['level'] == 'wall' }
    edited = KitchenCrafter::LayoutRecipe.normalize(doc)
    expected = ids.map { |id| index[id]['width_mm'] }

    _root, specs, = run_build(edited)
    cabinet_specs = specs.reject { |spec| spec[:category].to_s == 'Accessories' }

    assert_equal expected, cabinet_specs.map { |s| s[:width] },
                 'the builder must build the widths it was handed'
  end

  # Comments are stripped first: the module's own docs explain *why* it must not
  # call the planner, and prose saying so is not a violation. Executable code is.
  def test_the_builder_code_never_references_the_planner
    source = File.read(
      File.expand_path('../kitchen_crafter/layout_builder.rb', __dir__),
      encoding: 'UTF-8'
    )
    code = source.lines.reject { |line| line =~ /\A\s*#/ }.join

    refute_match(/LayoutPlanner/, code,
                 'LayoutBuilder must never call the planner (map 10.2)')

    # JSON.generate is serialization for the stamp, not lineup generation.
    generation_calls = code.scan(/[\w:.]*generate\(/).reject do |call|
      call == 'JSON.generate('
    end
    assert_empty generation_calls,
                 'LayoutBuilder must never generate a lineup'
  end

  def test_one_leaf_build_per_module_in_start_to_end_order
    doc = recipe
    ids = doc['runs'][0]['levels']['base']['module_ids_start_to_end']

    wall = doc['runs'][0]['levels']['wall']
    wall_ids = wall.nil? ? [] : wall['module_ids_start_to_end']

    _root, specs, = run_build(doc)
    cabinet_specs = specs.reject { |spec| spec[:category].to_s == 'Accessories' }

    assert_equal ids.length + wall_ids.length, cabinet_specs.length
    assert_equal ids + wall_ids, cabinet_specs.map { |s| s[:name] }
  end

  def test_modules_are_placed_end_to_end_from_the_run_start
    doc = recipe
    index = {}
    doc['modules'].each { |m| index[m['id']] = m }
    ids = doc['runs'][0]['levels']['base']['module_ids_start_to_end']

    root, = run_build(doc)

    cursor = 0.0
    ids.each_with_index do |module_id, position|
      instance = root.entities.instances[position]
      assert_in_delta cursor * Builder::MM, instance.transformation.origin[0], 0.001
      assert_in_delta 0.0, instance.transformation.origin[2], 0.001,
                      'base cabinets sit on the floor'
      cursor += index[module_id]['width_mm']
    end
  end

  def test_composed_island_runs_delegate_to_island_builder_and_use_run_transform
    doc = recipe
    doc['runs'] << {
      'id' => 'I1', 'kind' => 'island', 'origin_mm' => [1800, 1400],
      'direction' => [0, 1], 'room_facing_normal' => nil, 'clear_length_mm' => 2400,
      'embedded_recipe' => { 'schema_id' => 'kcs.island_recipe', 'recipe_version' => 1 },
      'footprint_mm' => { 'width' => 2400, 'depth' => 900 },
      'clearance_envelope_mm' => { 'front' => 1000, 'back' => 1000,
                                   'left' => 1000, 'right' => 1000 }
    }
    normalized = KitchenCrafter::LayoutRecipe.normalize(doc)
    model = FakeModel.new
    root = nil
    island_definition = FakeDefinition.new('I1 island')
    island_calls = []

    Builder.stub(:add_definition, ->(_m, name) { root = FakeDefinition.new(name) }) do
      Builder.stub(:build, lambda { |_m, spec, _style, _override, _opts|
        FakeDefinition.new(spec[:name])
      }) do
        Builder.stub(:tag_opencutlist_materials, ->(_root) { nil }) do
          KitchenCrafter::IslandBuilder.stub(:build, lambda { |*args|
            island_calls << args
            island_definition
          }) do
            root = LB.build(model, normalized)
          end
        end
      end
    end

    refute_nil root
    assert_equal 1, island_calls.length
    island_instance = root.entities.instances.detect { |item| item.name == 'I1 island' }
    refute_nil island_instance
    assert_equal [1800.0 * Builder::MM, 1400.0 * Builder::MM, 0.0],
                 island_instance.transformation.origin
    assert_equal [0.0, 1.0, 0.0], island_instance.transformation.xaxis.to_a
    assert_equal [-1.0, 0.0, 0.0], island_instance.transformation.yaxis.to_a
    assert_equal 'island', island_instance.get_attribute(Builder::ADICT, LB::ADICT_ROLE)
  end

  # --- spec derivation ------------------------------------------------------

  def test_category_is_derived_from_level_and_kind
    assert_equal 'Tall', LB.category_for('level' => 'tall', 'kind' => 'refrigeration')
    assert_equal 'Wall', LB.category_for('level' => 'wall', 'kind' => 'storage')
    assert_equal 'Wall', LB.category_for('level' => 'wall', 'kind' => 'blind_corner')
    assert_equal 'Corner', LB.category_for('level' => 'wall', 'kind' => 'corner')
    assert_equal 'Base', LB.category_for('level' => 'base', 'kind' => 'sink')
    assert_equal 'Corner', LB.category_for('level' => 'base', 'kind' => 'corner')
    assert_equal 'Base', LB.category_for('level' => 'base', 'kind' => 'blind_corner')
  end

  def test_the_spec_mirrors_the_module_record
    entry = { 'id' => 'A2', 'level' => 'base', 'kind' => 'storage', 'front' => 'drawers',
              'width_mm' => 600, 'height_mm' => 880, 'depth_mm' => 619,
              'drawers' => 3, 'shelves' => 1 }
    spec = LB.spec_for(entry, 'plinth_height_mm' => 80)

    assert_equal 600, spec[:width]
    assert_equal 880, spec[:height]
    assert_equal 619, spec[:depth]
    assert_equal 'storage', spec[:kind]
    assert_equal :drawers, spec[:front]
    assert_equal 3, spec[:drawers]
    assert_equal false, spec[:wall]
    assert_equal 80, spec[:plinth_h]
  end

  def test_custom_rows_reach_the_leaf_builder_spec
    rows = [{ 'type' => 'drawer', 'height' => 200 },
            { 'type' => 'door', 'height' => 600 }]
    entry = { 'id' => 'A2', 'level' => 'base', 'kind' => 'storage', 'front' => 'custom',
              'width_mm' => 600, 'height_mm' => 880, 'depth_mm' => 619,
              'drawers' => 0, 'shelves' => 0, 'rows' => rows }

    assert_same rows, LB.spec_for(entry, 'plinth_height_mm' => 80)[:rows]
  end

  def test_catalog_blind_corner_reaches_the_base_leaf_builder_spec
    entry = {
      'id' => 'A2', 'level' => 'base', 'kind' => 'blind_corner',
      'front' => 'blind', 'width_mm' => 1270, 'height_mm' => 880,
      'depth_mm' => 619, 'drawers' => 0, 'shelves' => 0
    }
    spec = LB.spec_for(entry, 'plinth_height_mm' => 80)

    assert_equal 'Base', LB.category_for(entry)
    assert_equal :blind, spec[:front]
    assert_equal [1270, 619], spec.values_at(:width, :depth)
    assert_nil spec[:product_model]
    assert_nil spec[:blind_profile]
    assert_nil spec[:blind_door_width]
  end

  def test_versioned_wall_blind_corner_keeps_control_and_projection_datums_in_the_builder_spec
    entry = wall_blind_corner_entry
    spec = LB.spec_for(entry, 'plinth_height_mm' => 80)

    assert_equal 'Wall', spec[:category]
    assert_equal :blind, spec[:front]
    assert_equal true, spec[:wall]
    assert_equal [875.0, 800.0, 389.0],
                 spec.values_at(:width, :height, :depth)
    assert_equal 'wall_blind_corner_875_v2', spec[:blind_profile]
    assert_equal '875 mm Wall Blind-Corner Assembly', spec[:product_model]
    assert_in_delta 400.0, spec[:blind_door_width], 0.001
    assert_in_delta 370.0, spec[:system_depth], 0.001
    assert_in_delta 475.0, spec[:corner_projection], 0.001
  end

  def test_profiled_base_blind_reaches_builder_with_the_recipe_footprint
    dims = recipe['build_settings']['resolved_dimensions']
    entry = KitchenCrafter::LayoutRecipe.normalize_module(
      {
        'id' => 'BC1', 'run_id' => 'A', 'level' => 'base',
        'kind' => 'storage', 'front' => 'door',
        'width_mm' => 1000, 'height_mm' => 910, 'depth_mm' => 710,
        'drawers' => 5, 'shelves' => 4,
        'blind_profile' =>
          KitchenCrafter::LayoutRecipe::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE,
        'product_model' => 'retailer identity'
      },
      0,
      dims
    )
    spec = LB.spec_for(entry, dims)
    opts = LB.opts_for(entry, recipe, dims)

    assert_equal ['Base', 'blind_corner', :blind, 1275.0, 880.0, 675.0,
                  1],
                 spec.values_at(:category, :kind, :front, :width, :height,
                                :depth, :drawers)
    assert_equal [1, 1], opts.values_at(:drawers, :shelves)
    assert_equal [600.0, 600.0, 665.0, 675.0, 75.0, 1229.0, 575.0],
                 spec.values_at(:blind_door_width, :system_depth, :body_depth,
                                :rail_depth, :clearance_width, :shelf_width,
                                :shelf_depth)
    assert_nil spec[:product_model]
  end

  def test_300_wall_blind_corner_variant_reaches_the_leaf_builder_spec
    entry = wall_blind_corner_entry.merge(
      'blind_door_width_mm' => 300.0,
      'cover_panel_fixed_width_mm' => 498.0
    )
    spec = LB.spec_for(entry, 'plinth_height_mm' => 80)

    assert_in_delta 300.0, spec[:blind_door_width], 0.001
    assert_in_delta 498.0, spec[:cover_panel_fixed_width], 0.001
  end

  def test_display_rows_survive_recipe_normalization_and_the_real_build_dispatch
    doc = recipe
    display = doc['modules'].detect do |entry|
      entry['id'] == 'A5' && entry['kind'] == 'storage' && entry['level'] == 'base'
    end
    display['front'] = 'display'
    display['drawers'] = 0
    display['rows'] = [
      { 'type' => 'door', 'height' => 300, 'shelves' => 1, 'style' => 'glass' },
      { 'type' => 'door', 'height' => 500, 'shelves' => 2, 'style' => 'shaker' }
    ]
    normalized = KitchenCrafter::LayoutRecipe.normalize(doc)
    expected = normalized['modules'].detect { |entry| entry['id'] == display['id'] }

    _root, specs, _opts = run_build(normalized)
    built = specs.detect { |spec| spec[:name] == display['id'] }

    refute_nil built
    assert_equal :display, built[:front]
    assert_equal expected['rows'], built[:rows]
  end

  def test_a_wall_module_builds_as_a_wall_cabinet_without_a_plinth
    entry = { 'id' => 'A5', 'level' => 'wall', 'kind' => 'storage', 'front' => 'door',
              'width_mm' => 400, 'height_mm' => 600, 'depth_mm' => 389,
              'drawers' => 0, 'shelves' => 2 }
    spec = LB.spec_for(entry, 'plinth_height_mm' => 80)

    assert_equal true, spec[:wall]
    assert_equal 0, spec[:plinth_h]
    assert_equal 'Wall', LB.category_for(entry)
  end

  def test_the_sink_model_is_resolved_through_the_registry
    doc = quartz_sink_recipe
    sink = doc['modules'].detect { |m| m['kind'] == 'sink' }
    sink['fixture_model'] = {
      'id' => 'quartz_double_926', 'version' => 1,
      'source' => 'module_override'
    }

    _root, specs, opts = run_build(KitchenCrafter::LayoutRecipe.normalize(doc))
    position = specs.index { |s| s[:name] == sink['id'] }

    assert opts[position][:sink]
    assert_equal 'quartz_double_760', opts[position][:sink_model],
                 'a superseded model ID must normalize before it reaches Builder'
  end

  def test_an_explicit_module_fixture_overrides_the_recipe_sink_default
    doc = quartz_sink_recipe
    sink = doc['modules'].detect { |m| m['kind'] == 'sink' }
    sink['fixture_model'] = {
      'id' => 'quartz_double_926', 'version' => 1, 'source' => 'module_override'
    }
    doc['build_settings']['builder_options'] = {
      'sink_model' => 'apron_ceramic'
    }
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)

    _root, specs, opts = run_build(doc)
    position = specs.index { |s| s[:name] == sink['id'] }

    assert_equal 'quartz_double_760', opts[position][:sink_model]
  end

  def test_the_recipe_sink_default_beats_the_planner_stamped_fixture
    doc = quartz_sink_recipe
    sink = doc['modules'].detect { |m| m['kind'] == 'sink' }
    sink['fixture_model'] = { 'id' => 'apron_ceramic', 'version' => 1 }
    assert_equal 'apron_ceramic', sink['fixture_model']['id']
    refute_equal 'module_override', sink['fixture_model']['source']
    doc['build_settings']['builder_options'] = {
      'sink_model' => 'quartz_double_760'
    }
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)

    _root, specs, opts = run_build(doc)
    position = specs.index { |s| s[:name] == sink['id'] }

    assert_equal 'quartz_double_760', opts[position][:sink_model]
  end

  def test_the_hood_model_reaches_builder_as_an_attachment_reference
    doc = recipe
    host = doc['modules'].detect do |m|
      m['level'] == 'wall' && m['kind'] == 'storage'
    end
    host['height_mm'] = 400
    host['hood_model'] = { 'id' => 'generic_hood_wall_low', 'version' => 1 }
    normalized = KitchenCrafter::LayoutRecipe.normalize(doc)

    _root, specs, opts = run_build(normalized)
    position = specs.index { |s| s[:name] == host['id'] }

    assert_equal :door, specs[position][:front]
    assert_equal 'generic_hood_wall_low', opts[position][:hood_model]
  end

  def test_an_induction_cooktop_seats_its_mounting_plane_on_the_worktop
    doc = recipe
    oven = doc['modules'].detect { |entry| entry['kind'] == 'oven' }
    refute_nil oven, 'the generated recipe should include its oven base'
    oven['cooktop_model'] = { 'id' => 'generic_hob_600', 'version' => 1 }
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)

    root, specs, opts = run_build(doc)
    position = specs.index { |spec| spec[:name] == oven['id'] }
    assert_equal 'generic_hob_600', opts[position][:cooktop_model]
    assert_equal true, opts[position][:defer_cooktop_hardware]

    child = root.entities.instances.detect do |instance|
      instance.definition.name == oven['id']
    end.definition
    cooktops = child.entities.instances.select do |instance|
      instance.definition.name == 'Kitchen Crafter 600 mm Four-Zone Induction Cooktop'
    end
    assert_equal 1, cooktops.length,
                 'the managed attachment path must not duplicate Builder hardware'
    cooktop = cooktops.first
    refute_nil cooktop
    product = Builder.cooktop_product_for_model('generic_hob_600')
    mounting_plane = Builder.cooktop_mounting_plane_height(product)
    assert_equal 43.0, mounting_plane
    worktop_top = oven['height_mm'] +
                  doc['build_settings']['resolved_dimensions']['worktop_thickness_mm']
    installed_plane = worktop_top + Builder::COOKTOP_INSTALL_CLEARANCE
    assert_in_delta (installed_plane - mounting_plane) * Builder::MM,
                    cooktop.transformation.origin[2], 0.001
    assert_in_delta installed_plane * Builder::MM,
                    cooktop.transformation.origin[2] + mounting_plane * Builder::MM,
                    0.001
  end

  def test_the_780_gas_hob_reaches_an_800_mm_host_and_seats_its_glass_underside
    doc = wide_gas_hob_recipe
    host = doc['modules'].detect do |entry|
      reference = entry['cooktop_model']
      reference.is_a?(Hash) && reference['id'] == 'generic_gas_hob_780'
    end
    refute_nil host
    assert_equal 'storage', host['kind']
    assert_equal 'door', host['front']

    root, specs, opts = run_build(doc)
    position = specs.index { |spec| spec[:name] == host['id'] }
    assert_equal 'generic_gas_hob_780', opts[position][:cooktop_model]
    assert_equal true, opts[position][:defer_cooktop_hardware]

    child = root.entities.instances.detect do |instance|
      instance.definition.name == host['id']
    end.definition
    hobs = child.entities.instances.select do |instance|
      instance.definition.name == '780 mm Three-Burner Black-Glass Gas Hob'
    end
    assert_equal 1, hobs.length,
                 'the managed attachment path must own exactly one gas hob'
    hob = hobs.first
    refute_nil hob
    assert_in_delta 10.0 * Builder::MM,
                    hob.transformation.origin[0], 0.001
    assert_in_delta 69.5 * Builder::MM,
                    hob.transformation.origin[1], 0.001
    product = Builder.cooktop_product_for_model('generic_gas_hob_780')
    mounting_plane = Builder.cooktop_mounting_plane_height(product)
    assert_equal 100.0, mounting_plane
    worktop_top = host['height_mm'] +
                  doc['build_settings']['resolved_dimensions']['worktop_thickness_mm']
    installed_plane = worktop_top + Builder::COOKTOP_INSTALL_CLEARANCE
    expected_z = installed_plane - mounting_plane
    assert_in_delta expected_z * Builder::MM,
                    hob.transformation.origin[2], 0.001
    assert_in_delta installed_plane * Builder::MM,
                    hob.transformation.origin[2] + mounting_plane * Builder::MM,
                    0.001
  end

  def test_selected_combi_reaches_builder_without_changing_the_oven_front
    doc = recipe
    oven = doc['modules'].detect { |entry| entry['kind'] == 'oven' }
    refute_nil oven, 'the generated recipe should include its oven base'
    oven['appliance_model'] = {
      'id' => 'built_in_combi_microwave_595', 'version' => 1,
      'source' => 'module_override'
    }
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)

    _root, specs, opts = run_build(doc)
    position = specs.index { |spec| spec[:name] == oven['id'] }

    assert_equal :oven_housing, specs[position][:front]
    assert_equal 'built_in_combi_microwave_595',
                 opts[position][:appliance_model]
  end

  def test_construction_thicknesses_come_from_the_recipe
    doc = Planner.generate(
      P.normalize('runs' => [{ 'id' => 'A', 'kind' => 'wall',
                               'clear_length_mm' => 3000,
                               'room_facing_normal_status' => 'user_confirmed' }]),
      'resolved_dimensions' => { 'carcass_thickness_mm' => 16,
                                 'front_thickness_mm' => 20,
                                 'cabinet_depth_mm' => 620 }
    )
    _root, specs, opts = run_build(doc)
    cabinet_opts = specs.zip(opts).reject do |spec, _opts|
      spec[:category].to_s == 'Accessories'
    end.map { |_spec, build_opts| build_opts }

    assert(cabinet_opts.all? { |o| o[:panel_thickness] == 16 })
    assert(cabinet_opts.all? { |o| o[:front_thickness] == 20 })
  end

  def test_attached_cooktop_validates_against_the_real_carcass_side_thickness
    source = File.read(
      File.expand_path('../kitchen_crafter/layout_builder.rb', __dir__),
      encoding: 'UTF-8'
    ).gsub("\r\n", "\n")
    method = source[/def attach_cooktop.*?^    end$/m].to_s

    assert_includes method, "dims['carcass_thickness_mm']"
    refute_includes method, "dims['panel_thickness_mm']"
  end

  def test_module_finishing_parts_reach_builder_as_local_options
    doc = recipe
    base = doc['modules'].detect { |candidate| candidate['id'] == 'A5' }
    base['finishing_parts'] = {
      'left_side' => 'none', 'right_side' => 'cover',
      'panel_thickness_mm' => 21,
      'upstand' => true, 'upstand_height_mm' => 125,
      'upstand_thickness_mm' => 18
    }
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)
    base = doc['modules'].detect { |candidate| candidate['id'] == 'A5' }
    dims = doc['build_settings']['resolved_dimensions']

    opts = LB.opts_for(base, doc, dims)
    assert_equal 'none', opts[:left_side_panel]
    assert_equal 'cover', opts[:right_side_panel]
    assert_equal 21.0, opts[:finish_panel_thickness]
    assert_equal true, opts[:upstand]
    assert_equal 125.0, opts[:upstand_height]
    assert_equal 18.0, opts[:upstand_thickness]
    assert_equal true, opts[:layout_worktop]

    # The default fixture has a tall refrigerator at its left end, so a wall
    # end panel there would be an internal collision. Use the mirrored valid
    # layout to exercise the left-side builder option at a genuinely exposed
    # terminal.
    wall_doc = Planner.generate(
      P.normalize(
        'seed' => 42,
        'layout_preferences' => {
          'fridge_side' => 'right', 'sink_gap' => 'adjacent'
        },
        'runs' => [{
          'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
          'room_facing_normal_status' => 'user_confirmed'
        }]
      )
    )
    wall = wall_doc['modules'].detect { |candidate| candidate['id'] == 'W1' }
    wall['finishing_parts'] = {
      'left_side' => 'end', 'right_side' => 'none',
      'panel_thickness_mm' => 21, 'upstand' => false
    }
    wall_doc = KitchenCrafter::LayoutRecipe.normalize(wall_doc)
    wall = wall_doc['modules'].detect { |candidate| candidate['id'] == 'W1' }
    wall_dims = wall_doc['build_settings']['resolved_dimensions']
    wall_opts = LB.opts_for(wall, wall_doc, wall_dims)
    assert_equal 'end', wall_opts[:left_side_panel]
    assert_equal 'none', wall_opts[:right_side_panel]
    assert_equal false, wall_opts[:layout_worktop]
  end

  def test_resolved_builder_options_reach_every_auto_leaf
    doc = recipe
    doc['build_settings']['builder_options'] = {
      'back_thickness' => 12,
      'detail_quality' => 'draft',
      'handle_style' => 'knob',
      'base' => 'legs',
      'plinth_feet' => true
    }
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)

    _root, _specs, opts = run_build(doc)

    assert(opts.all? { |o| o[:back_thickness] == 12 })
    assert(opts.all? { |o| o[:detail_quality] == 'draft' })
    assert(opts.all? { |o| o[:handle_style] == 'knob' })
    assert(opts.all? { |o| o[:base] == 'legs' })
    assert(opts.all? { |o| o[:plinth_feet] })
  end

  def test_module_drawer_profile_overrides_shared_builder_options
    doc = recipe
    doc['build_settings']['builder_options'] ||= {}
    doc['build_settings']['builder_options']['drawer_profile'] = '25_25_50'
    entry = doc['modules'].detect { |item| item['level'] == 'base' }
    entry = entry.merge('front' => 'drawers', 'drawers' => 3, 'drawer_profile' => 'equal')
    dims = doc['build_settings']['resolved_dimensions']
    assert_equal 'equal', LB.opts_for(entry, doc, dims)[:drawer_profile]
    entry['drawer_profile'] = '25_25_50'
    assert_equal '25_25_50', LB.opts_for(entry, doc, dims)[:drawer_profile]
  end

  def test_module_open_amount_overrides_the_shared_builder_option
    doc = recipe
    doc['build_settings']['builder_options'] ||= {}
    doc['build_settings']['builder_options']['open'] = 35
    opened = doc['modules'].detect { |entry| entry['level'] == 'base' }
    closed = doc['modules'].detect do |entry|
      entry['level'] == 'wall' && entry['kind'] == 'storage'
    end
    opened['open'] = 100
    closed['open'] = 0
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)
    dims = doc['build_settings']['resolved_dimensions']
    opened = doc['modules'].detect { |entry| entry['id'] == opened['id'] }
    closed = doc['modules'].detect { |entry| entry['id'] == closed['id'] }

    assert_equal 100.0, LB.opts_for(opened, doc, dims)[:open]
    assert_equal 0.0, LB.opts_for(closed, doc, dims)[:open]
    inherited = doc['modules'].detect do |entry|
      entry['id'] != opened['id'] && entry['id'] != closed['id']
    end
    assert_equal 35, LB.opts_for(inherited, doc, dims)[:open]
  end

  def test_module_hinge_and_door_layout_override_shared_builder_options
    doc = recipe
    doc['build_settings']['builder_options'] ||= {}
    doc['build_settings']['builder_options']['hinge'] = 'left'
    doc['build_settings']['builder_options']['doors'] = 'auto'
    cabinet = doc['modules'].detect do |entry|
      entry['level'] == 'wall' && entry['kind'] == 'storage'
    end
    cabinet['hinge'] = 'right'
    cabinet['doors'] = 'double'
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)
    cabinet = doc['modules'].detect { |entry| entry['id'] == cabinet['id'] }
    opts = LB.opts_for(cabinet, doc, doc['build_settings']['resolved_dimensions'])

    assert_equal 'right', opts[:hinge]
    assert_equal 'double', opts[:doors]
  end

  def test_the_style_comes_from_the_recipe_not_an_argument
    doc = Planner.generate(
      P.normalize('runs' => [{ 'id' => 'A', 'kind' => 'wall',
                               'clear_length_mm' => 3000,
                               'room_facing_normal_status' => 'user_confirmed' }]),
      'style_id' => 'smooth'
    )
    seen = []
    model = FakeModel.new

    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, lambda { |_m, spec, style, _o, _opts|
        seen << style
        FakeDefinition.new(spec[:name])
      }) do
        Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
          LB.build(model, doc)
        end
      end
    end

    refute_empty seen
    assert(seen.all? { |style| style == 'smooth' })
  end

  # `materials` realizes a finish the recipe already names by ID; a resolved
  # Sketchup::Material cannot live in JSON. No style, front_override, or opts
  # argument may return.
  def test_build_takes_no_out_of_band_style_or_options
    assert_equal [%i[req model], %i[req recipe], %i[opt materials]],
                 LB.method(:build).parameters
  end

  def test_auto_rebuild_metadata_copy_preserves_instance_notes
    source = FakeInstance.new(FakeDefinition.new('old'), nil)
    target = FakeInstance.new(FakeDefinition.new('new'), nil)
    source.set_attribute(Builder::ADICT, 'note_text', 'Keep plumbing access.')
    source.set_attribute(Builder::ADICT, 'swing_override', 'hinge')

    LB.copy_instance_metadata(source, target)

    assert_equal 'Keep plumbing access.',
                 target.get_attribute(Builder::ADICT, 'note_text')
    assert_equal 'hinge', target.get_attribute(Builder::ADICT, 'swing_override')
  end

  def test_swap_preserves_normal_sketchup_instance_state_and_kcs_metadata
    holder = FakeEntities.new
    old_definition = SharedRootDefinition.new
    source = holder.add_instance(old_definition, :placed_transform)
    replacement = FakeDefinition.new('replacement')
    tag = Object.new
    material = Object.new
    source.name = 'Client kitchen'
    source.layer = tag
    source.material = material
    source.hidden = true
    source.locked = true
    source.casts_shadows = false
    source.receives_shadows = false
    source.set_attribute(Builder::ADICT, 'note_text', 'Keep plumbing access.')
    source.set_attribute(Builder::ADICT, 'swing_override', 'hinge')

    LB.swap_instances(FakeModel.new, old_definition, replacement)

    target = holder.instances.last
    assert_same replacement, target.definition
    assert_equal :placed_transform, target.transformation
    assert_equal 'Client kitchen', target.name
    assert_same tag, target.layer
    assert_same material, target.material
    assert target.hidden?
    assert target.locked?
    refute target.casts_shadows?
    refute target.receives_shadows?
    assert_equal 'Keep plumbing access.',
                 target.get_attribute(Builder::ADICT, 'note_text')
    assert_equal 'hinge',
                 target.get_attribute(Builder::ADICT, 'swing_override')
    assert source.erased?
  end

  def test_materials_cannot_change_what_gets_built
    doc = recipe
    _root, plain_specs, = run_build(doc)

    model = FakeModel.new
    painted = []
    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, lambda { |_m, spec, _s, _o, _opts|
        painted << spec
        FakeDefinition.new(spec[:name])
      }) do
        Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
          LB.build(model, doc, front: :some_material)
        end
      end
    end

    assert_equal plain_specs, painted,
                 'a material must not alter any dimension, front, or module'
  end

  def test_the_front_material_reaches_the_leaf_builder
    doc = recipe
    seen = []
    model = FakeModel.new

    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, lambda { |_m, spec, _s, override, _opts|
        seen << [spec, override]
        FakeDefinition.new(spec[:name])
      }) do
        Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
          LB.build(model, doc, front: :walnut)
        end
      end
    end

    cabinet_overrides = seen.reject do |spec, _override|
      spec[:category].to_s == 'Accessories'
    end.map { |_spec, override| override }
    refute_empty cabinet_overrides
    assert(cabinet_overrides.all? { |override| override == :walnut })
  end

  # --- persistence and round-trip ------------------------------------------

  def test_the_recipe_is_stamped_verbatim_and_reads_back
    doc = recipe
    root, = run_build(doc)
    settings = root.attributes[Builder::ADICT]

    assert_equal 'root', settings['auto_layout_role']
    assert_equal 'kcs.auto_layout_recipe', settings['auto_layout_recipe_schema']
    assert_equal 2, settings['auto_layout_recipe_version']

    restored = LB.recipe_from_settings(settings)
    assert_equal JSON.generate(doc), JSON.generate(restored),
                 'the stored recipe must round-trip unchanged'
  end

  def test_profiled_base_blind_is_canonical_before_cursor_worktop_and_stamp
    doc = recipe(3600, 42)
    run = doc['runs'].first
    modules = doc['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end
    ids = run['levels']['base']['module_ids_start_to_end']
    target_index = ids.each_index.detect do |index|
      next false unless index < ids.length - 1 &&
                        modules[ids[index]]['kind'] == 'storage'

      ids[0...index].any? do |id|
        KitchenCrafter::LayoutContract.base_cooking_module?(modules[id])
      end
    end
    refute_nil target_index,
               'the fixture needs post-cooking storage followed by another base module'

    target = modules[ids[target_index]]
    downstream = modules[ids[target_index + 1]]
    target.merge!(
      'level' => 'wall', 'kind' => 'storage', 'front' => 'door',
      'width_mm' => 1000.0, 'height_mm' => 910.0, 'depth_mm' => 710.0,
      'drawers' => 5, 'shelves' => 4,
      'rows' => [{ 'type' => 'door', 'height' => 800.0 }],
      'occupies_levels' => %w[base wall],
      'blind_profile' =>
        KitchenCrafter::LayoutRecipe::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE,
      'product_model' => 'RETAILER SKU 123',
      'retailer' => 'Hostile Retailer',
      'source_url' => 'https://retailer.invalid/item/123'
    )

    canonical_width = 1275.0
    expected_target_origin = ids[0...target_index].inject(0.0) do |sum, id|
      sum + modules[id]['width_mm'].to_f
    end
    expected_downstream_origin = expected_target_origin + canonical_width
    expected_run_length = ids.inject(0.0) do |sum, id|
      sum + (id == target['id'] ? canonical_width : modules[id]['width_mm'].to_f)
    end
    run['clear_length_mm'] = expected_run_length
    run['levels'].delete('wall')
    doc['modules'] = doc['modules'].reject { |entry| entry['level'] == 'wall' && entry != target }
    doc['build_settings']['seamless_worktop'] = true

    built_specs = []
    model = FakeModel.new
    root = nil
    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, lambda { |_m, spec, _style, _override, _opts|
        built_specs << spec
        FakeDefinition.new(spec[:name])
      }) do
        Builder.stub(:build_countertop,
                     ->(_m, _e, _w, _d, _h, _cuts, _standalone, _thickness) { nil }) do
          Builder.stub(:tag_opencutlist_materials, ->(_root) { nil }) do
            root = LB.build(model, doc)
          end
        end
      end
    end

    refute_nil root
    built_target = built_specs.detect { |spec| spec[:name] == target['id'] }
    refute_nil built_target
    assert_equal ['Base', 'blind_corner', :blind, 1275.0],
                 built_target.values_at(:category, :kind, :front, :width)

    downstream_instance = root.entities.instances.detect do |instance|
      instance.name == "#{downstream['id']} #{downstream['kind']}"
    end
    refute_nil downstream_instance
    assert_in_delta expected_downstream_origin,
                    downstream_instance.transformation.origin[0].to_f / Builder::MM,
                    0.001,
                    'the downstream cursor must advance by the canonical 1275 mm width'

    downstream_worktop = root.entities.instances.detect do |instance|
      next false unless
        instance.definition.get_attribute(Builder::ADICT, LB::ADICT_ROLE) == 'worktop'

      origin = instance.transformation.origin[0].to_f / Builder::MM
      (origin - expected_downstream_origin).abs <= 0.001
    end
    refute_nil downstream_worktop,
               'the downstream worktop must start after the canonical blind footprint'
    assert_in_delta downstream['width_mm'].to_f,
                    downstream_worktop.definition.get_attribute(Builder::ADICT, 'width'),
                    0.001

    stored_json = root.attributes[Builder::ADICT][LB::RECIPE_ATTRIBUTE]
    stored = JSON.parse(stored_json)
    stored_target = stored['modules'].detect { |entry| entry['id'] == target['id'] }
    assert_equal [1275.0, 880.0, 675.0, 'base', 'blind_corner', 'blind'],
                 stored_target.values_at('width_mm', 'height_mm', 'depth_mm',
                                         'level', 'kind', 'front')
    assert_in_delta expected_run_length, stored['runs'].first['clear_length_mm'], 0.001
    refute stored_target.key?('product_model')
    refute stored_target.key?('retailer')
    refute stored_target.key?('source_url')
    refute_match(/RETAILER|SKU|Hostile Retailer|retailer\.invalid/i, stored_json)
  end

  def test_reading_a_managed_root_runs_the_saved_recipe_migration
    doc = recipe
    stored = JSON.generate(doc)
    settings = { LB::ADICT_ROLE => 'root', LB::RECIPE_ATTRIBUTE => stored }
    seen = nil
    migrated = nil

    KitchenCrafter::LayoutMigration.stub(
      :migrate_faulty_l_corner,
      lambda { |payload| seen = payload; doc }
    ) do
      migrated = LB.recipe_from_settings(settings)
    end

    assert_equal stored, seen
    assert_equal JSON.generate(doc), JSON.generate(migrated)
  end

  def test_the_validation_report_is_never_stamped
    doc = recipe
    root, = run_build(doc)
    settings = root.attributes[Builder::ADICT]

    keys = settings.keys.join(' ')
    refute_match(/validation|report|findings/i, keys,
                 'map 10.2: the report is recomputed, never cached on the model')
  end

  def test_root_width_uses_the_longest_run_for_a_corner_layout
    assert_equal 3000.0, LB.total_width(
      'runs' => [
        { 'clear_length_mm' => 3000 },
        { 'clear_length_mm' => 2400 }
      ]
    )
  end

  def test_peninsula_panel_geometry_defaults_a_missing_room_normal
    run = {
      'clear_length_mm' => 1200,
      'direction' => [1, 0],
      'levels' => { 'base' => { 'cabinet_depth_mm' => 619 } }
    }
    dims = { 'carcass_thickness_mm' => 18, 'base_height_mm' => 880,
             'cabinet_depth_mm' => 619 }

    back = LB.peninsula_back_panel_geometry(run, dims)
    ending = LB.peninsula_end_panel_geometry(run, dims, 'end')

    assert_equal [-1.0, 0.0], back[:y_axis]
    assert_equal [-1.0, 0.0], ending[:y_axis]
    assert_equal 619.0, back[:point][1]
    assert_equal [1200.0, 0.0], ending[:point]
    assert_equal [-18.0, 0.0], LB.peninsula_end_panel_geometry(run, dims, 'start')[:point]
    assert_equal back[:point][1], ending[:depth]
  end

  def test_managed_settings_recognises_roots_and_modules
    assert LB.managed_settings?('auto_layout_role' => 'root')
    assert LB.managed_settings?('auto_layout_role' => 'module')
    assert LB.managed_settings?('auto_layout_role' => 'island')
    refute LB.managed_settings?({})

    assert LB.managed_root_settings?('auto_layout_role' => 'root')
    refute LB.managed_root_settings?('auto_layout_role' => 'module')
  end

  def test_child_definitions_are_marked_as_managed_modules
    doc = recipe
    root, = run_build(doc)
    entries = doc['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end

    root.entities.instances.each do |instance|
      assert_equal 'module',
                   instance.definition.get_attribute(Builder::ADICT, 'auto_layout_role')
      module_id = instance.name.to_s.split.first
      entry = entries[module_id]
      refute_nil entry
      assert_equal module_id,
                   instance.get_attribute(Builder::ADICT, LB::MODULE_ID_ATTRIBUTE)
      assert_equal entry['run_id'],
                   instance.get_attribute(Builder::ADICT, LB::MODULE_RUN_ATTRIBUTE)
      assert_equal entry['level'],
                   instance.get_attribute(Builder::ADICT, LB::MODULE_LEVEL_ATTRIBUTE)
    end
  end

  def test_selected_root_is_isolated_before_a_definition_wide_rebuild
    shared = SharedRootDefinition.new
    selected = SharedRootInstance.new(shared)
    untouched_copy = SharedRootInstance.new(shared)

    isolated = LB.isolate_selected_root_definition(selected)

    refute_same shared, isolated
    assert_same isolated, selected.definition
    assert_same shared, untouched_copy.definition
    assert_equal [selected], isolated.instances
    assert_equal [untouched_copy], shared.instances
    assert_equal 1, selected.make_unique_calls
    assert_equal 0, untouched_copy.make_unique_calls
  end

  def test_each_selected_copy_is_safely_isolated_from_an_unselected_copy
    shared = SharedRootDefinition.new
    first = SharedRootInstance.new(shared)
    second = SharedRootInstance.new(shared)
    untouched_copy = SharedRootInstance.new(shared)

    isolated = [first, second].map do |instance|
      LB.isolate_selected_root_definition(instance)
    end

    refute_same isolated[0], isolated[1]
    assert_same isolated[0], first.definition
    assert_same isolated[1], second.definition
    assert_same shared, untouched_copy.definition
    assert_equal [untouched_copy], shared.instances
    assert_equal [1, 1], [first.make_unique_calls, second.make_unique_calls]
    assert_equal 0, untouched_copy.make_unique_calls
  end

  # --- failure handling -----------------------------------------------------

  def test_a_failed_leaf_build_rolls_back_and_returns_nil
    doc = recipe
    model = FakeModel.new
    calls = 0

    result = nil
    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, lambda { |_m, spec, _s, _o, _opts|
        calls += 1
        calls > 1 ? nil : FakeDefinition.new(spec[:name])
      }) do
        Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
          result = LB.build(model, doc)
        end
      end
    end

    assert_nil result, 'a failed module build must not return a partial assembly'
    refute_empty model.definitions.removed, 'the partial assembly must be cleaned up'
  end

  def test_an_invalid_recipe_is_refused_before_any_geometry
    built = false
    model = FakeModel.new

    Builder.stub(:add_definition, ->(_m, _n) { built = true; FakeDefinition.new('x') }) do
      result = LB.build(model, 'schema_id' => 'kcs.auto_layout_recipe',
                               'recipe_version' => 99)
      assert_nil result
    end

    refute built, 'dispatch must refuse before a definition is created'
  end

  # --- rebuild --------------------------------------------------------------

  def test_rebuild_reproduces_the_same_lineup
    doc = recipe
    _root, first, = run_build(doc)

    model = FakeModel.new
    second = []
    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, lambda { |_m, spec, _s, _o, _opts|
        second << spec
        FakeDefinition.new(spec[:name])
      }) do
        Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
          LB.rebuild(model, nil, doc)
        end
      end
    end

    assert_equal first.map { |s| [s[:name], s[:width]] },
                 second.map { |s| [s[:name], s[:width]] }
  end

  def test_build_does_not_mutate_the_recipe_it_was_given
    doc = recipe
    before = JSON.generate(doc)
    run_build(doc)
    assert_equal before, JSON.generate(doc)
  end

  # --- corner units ---------------------------------------------------------
  #
  # Builder builds the corner carousel for ONE hand: carcass backing onto local
  # +X/+Y, both door strips meeting at a convex corner at local (0,0). Placed on
  # a run's own axes that only works when the join owns the run's FAR end. These
  # cover both hands and assert the result is a pure rotation, because section
  # 5.1 forbids reaching the other hand by mirroring a manufactured part.

  CORNER_SIDE = 881.0
  BAND_DEPTH = 619.0

  def corner_entry
    { 'id' => 'A9', 'kind' => 'corner', 'level' => 'base',
      'width_mm' => CORNER_SIDE, 'depth_mm' => CORNER_SIDE + 18.0 }
  end

  # Leg A: origin (0,0) along +X, room at -Y, wall behind at y = BAND_DEPTH.
  # A1 fills the run up to the corner unit, so A's lineup consumes its clear
  # length exactly and the corner's cursor lands where the join owns it.
  def corner_run(length = 3600.0)
    { 'id' => 'A', 'direction' => [1, 0], 'room_facing_normal' => [0, -1],
      'origin_mm' => [0, 0], 'clear_length_mm' => length,
      'levels' => { 'base' => { 'cabinet_depth_mm' => BAND_DEPTH,
                                'module_ids_start_to_end' => %w[A1 A9] } } }
  end

  def corner_run_modules(length = 3600.0)
    { 'A1' => { 'id' => 'A1', 'kind' => 'storage', 'level' => 'base',
                'width_mm' => length - CORNER_SIDE, 'depth_mm' => BAND_DEPTH },
      'A9' => corner_entry }
  end

  def corner_recipe(which_end)
    { 'joins' => [{ 'id' => 'C1', 'type' => 'inside_corner', 'run_ids' => %w[A B],
                    'run_ends' => { 'A' => which_end, 'B' => 'start' },
                    'levels' => { 'base' => { 'takeoff_mm' => { 'A' => 0.0 } } } }] }
  end

  def corner_box(spot)
    side = spot[:side]
    points = [[0, 0], [side, 0], [side, side], [0, side]].map do |lx, ly|
      [spot[:point][0] + (spot[:x_axis][0] * lx) + (spot[:y_axis][0] * ly),
       spot[:point][1] + (spot[:x_axis][1] * lx) + (spot[:y_axis][1] * ly)]
    end
    { x: [points.map(&:first).min, points.map(&:first).max],
      y: [points.map(&:last).min, points.map(&:last).max] }
  end

  def cross(spot)
    (spot[:x_axis][0] * spot[:y_axis][1]) - (spot[:x_axis][1] * spot[:y_axis][0])
  end

  def wall_corner_entry
    { 'id' => 'C1W', 'kind' => 'corner', 'level' => 'wall',
      'front' => 'door', 'width_mm' => 680.0, 'height_mm' => 800.0,
      'depth_mm' => 699.0,
      'drawers' => 0, 'shelves' => 3 }
  end

  def wall_corner_recipe(which_end)
    { 'joins' => [{ 'id' => 'C1', 'type' => 'inside_corner',
                    'run_ids' => %w[A B],
                    'run_ends' => { 'A' => which_end, 'B' => 'start' },
                    'levels' => { 'wall' => {} } }] }
  end

  def wall_blind_corner_entry
    { 'id' => 'C1W', 'kind' => 'blind_corner', 'level' => 'wall',
      'front' => 'blind', 'width_mm' => 875.0, 'height_mm' => 800.0,
      'depth_mm' => 389.0, 'blind_door_width_mm' => 400.0,
      'blind_profile' => 'wall_blind_corner_875_v2',
      'product_model' => '875 mm Wall Blind-Corner Assembly',
      'corner_projection_mm' => 475.0, 'frame_width_mm' => 800.0,
      'corner_setback_mm' => 75.0, 'system_depth_mm' => 370.0,
      'cover_panel_stock_width_mm' => 620.0,
      'cover_panel_fixed_width_mm' => 398.0,
      'filler_depth_mm' => 85.0, 'fitting_clearance_mm' => 1.0,
      'drawers' => 0, 'shelves' => 3 }
  end

  def legacy_wall_blind_corner_entry
    { 'id' => 'C1W', 'kind' => 'blind_corner', 'level' => 'wall',
      'front' => 'blind', 'width_mm' => 880.0, 'height_mm' => 800.0,
      'depth_mm' => 389.0, 'blind_door_width_mm' => 400.0,
      'blind_profile' => 'wall_blind_corner_880_legacy',
      'product_model' => 'ME 3002', 'corner_projection_mm' => 389.0,
      'system_depth_mm' => 370.0, 'drawers' => 0, 'shelves' => 3 }
  end

  def rectangular_box(spot)
    width = spot[:width]
    depth = spot[:depth]
    points = [[0, 0], [width, 0], [width, depth], [0, depth]].map do |lx, ly|
      [spot[:point][0] + (spot[:x_axis][0] * lx) + (spot[:y_axis][0] * ly),
       spot[:point][1] + (spot[:x_axis][1] * lx) + (spot[:y_axis][1] * ly)]
    end
    { x: [points.map(&:first).min, points.map(&:first).max],
      y: [points.map(&:last).min, points.map(&:last).max] }
  end

  def test_a_wall_corner_keeps_its_catalog_width_and_reaches_the_rear_datum
    run = corner_run
    dims = { 'cabinet_depth_mm' => BAND_DEPTH, 'front_thickness_mm' => 18.0 }
    spot = LB.wall_corner_unit_placement(
      wall_corner_entry, 3600.0 - 680.0, run,
      wall_corner_recipe('end'), dims
    )
    box = rectangular_box(spot)

    # The layout record is a 680 mm owner span with a 699 mm finished return;
    # Builder's corner frame is 18 mm shallower because its front is separate.
    assert_in_delta 680.0, spot[:width], 0.001
    assert_in_delta 699.0, spot[:envelope_depth], 0.001
    assert_in_delta 681.0, spot[:depth], 0.001
    assert_in_delta 2920.0, box[:x][0], 0.001
    assert_in_delta 3600.0, box[:x][1], 0.001
    assert_in_delta(-62.0, box[:y][0], 0.001)
    assert_in_delta BAND_DEPTH, box[:y][1], 0.001
    assert_operator cross(spot), :>, 0, 'placement must be a rotation, not a mirror'
  end

  def test_a_wall_corner_at_the_near_end_keeps_width_on_its_own_run
    run = corner_run
    dims = { 'cabinet_depth_mm' => BAND_DEPTH, 'front_thickness_mm' => 18.0 }
    spot = LB.wall_corner_unit_placement(
      wall_corner_entry, 0.0, run, wall_corner_recipe('start'), dims
    )
    box = rectangular_box(spot)

    assert_in_delta 0.0, box[:x][0], 0.001
    assert_in_delta 680.0, box[:x][1], 0.001
    assert_in_delta(-62.0, box[:y][0], 0.001)
    assert_in_delta BAND_DEPTH, box[:y][1], 0.001
    assert_equal [1.0, 0.0], spot[:x_axis]
    assert_equal [0.0, 1.0], spot[:y_axis]
  end

  def test_v2_wall_blind_corner_keeps_its_875_control_span_and_389_rear_datum
    run = corner_run
    dims = { 'cabinet_depth_mm' => BAND_DEPTH, 'front_thickness_mm' => 19.0 }
    entry = wall_blind_corner_entry
    spot = LB.wall_blind_corner_unit_placement(
      entry, 3600.0 - 875.0, run, dims
    )

    assert_in_delta 875.0, spot[:width], 0.001
    assert_in_delta 389.0, spot[:envelope_depth], 0.001
    assert_in_delta 370.0, spot[:depth], 0.001
    assert_in_delta 2725.0, spot[:point][0], 0.001
    assert_in_delta 230.0, spot[:point][1], 0.001
    assert_equal [1.0, 0.0], spot[:x_axis]
    assert_equal [0.0, 1.0], spot[:y_axis]
    assert_in_delta BAND_DEPTH, spot[:point][1] + dims['front_thickness_mm'] + spot[:depth], 0.001
    assert_operator cross(spot), :>, 0, 'placement must remain a rotation, not a mirror'
  end

  def test_explicit_legacy_wall_blind_corner_keeps_its_880_by_389_placement
    run = corner_run
    dims = { 'cabinet_depth_mm' => BAND_DEPTH, 'front_thickness_mm' => 19.0 }
    spot = LB.wall_blind_corner_unit_placement(
      legacy_wall_blind_corner_entry, 3600.0 - 880.0, run, dims
    )

    assert_in_delta 880.0, spot[:width], 0.001
    assert_in_delta 389.0, spot[:envelope_depth], 0.001
    assert_in_delta 370.0, spot[:depth], 0.001
    assert_in_delta 2720.0, spot[:point][0], 0.001
    assert_in_delta 230.0, spot[:point][1], 0.001
  end

  def test_populate_wall_uses_the_structural_wall_corner_placement
    dims = { 'cabinet_depth_mm' => BAND_DEPTH, 'front_thickness_mm' => 18.0,
             'base_height_mm' => 880.0, 'worktop_thickness_mm' => 20.0 }
    entry = wall_corner_entry
    run = corner_run
    run['levels']['wall'] = {
      'mount_height_mm' => 1480.0,
      'spans_mm' => [[2920.0, 3600.0]],
      'module_ids_start_to_end' => [entry['id']]
    }
    recipe = wall_corner_recipe('end').merge(
      'build_settings' => { 'resolved_dimensions' => dims, 'style_id' => 'scandi' }
    )
    root = FakeDefinition.new('root')
    modules = { entry['id'] => entry }
    created = []

    LB.stub(:build_leaf, FakeDefinition.new(entry['id'])) do
      LB.populate_wall(nil, root, recipe, run, modules, dims, 'scandi', nil, created)
    end

    instance = root.entities.instances.first
    refute_nil instance
    assert_in_delta 2920.0 * Builder::MM, instance.transformation.origin[0], 0.001
    assert_in_delta(-62.0 * Builder::MM, instance.transformation.origin[1], 0.001)
    assert_in_delta 1480.0 * Builder::MM, instance.transformation.origin[2], 0.001
    assert_equal [1.0, 0.0, 0.0], instance.transformation.xaxis.to_a
    assert_equal [0.0, 1.0, 0.0], instance.transformation.yaxis.to_a
  end

  def test_a_corner_unit_at_the_far_end_of_a_run_backs_onto_both_walls
    run = corner_run
    spot = LB.corner_unit_placement(corner_entry, 3600.0 - CORNER_SIDE, run,
                                    corner_recipe('end'), {})
    box = corner_box(spot)

    # Square, ending on run A's far end and on run A's wall.
    assert_in_delta 3600.0, box[:x][1], 0.001, 'must back onto the perpendicular wall'
    assert_in_delta 3600.0 - CORNER_SIDE, box[:x][0], 0.001
    assert_in_delta BAND_DEPTH, box[:y][1], 0.001, "must back onto run A's wall"
    # Deeper than the band, so it stands proud of the run's front line.
    assert_in_delta BAND_DEPTH - CORNER_SIDE, box[:y][0], 0.001

    # Exposed faces are local -X and -Y; they must point into the room.
    assert_equal [-1.0, 0.0], spot[:x_axis].map { |v| -v.to_f }
    assert_equal [0.0, -1.0], spot[:y_axis].map { |v| -v.to_f }
    assert_operator cross(spot), :>, 0, 'placement must be a rotation, not a mirror'
  end

  def test_a_corner_unit_at_the_near_end_of_a_run_is_turned_not_mirrored
    run = corner_run
    spot = LB.corner_unit_placement(corner_entry, 0.0, run, corner_recipe('start'), {})
    box = corner_box(spot)

    # Same square, now at the run's near end, still backing onto both walls.
    assert_in_delta 0.0, box[:x][0], 0.001, 'must back onto the perpendicular wall'
    assert_in_delta CORNER_SIDE, box[:x][1], 0.001
    assert_in_delta BAND_DEPTH, box[:y][1], 0.001, "must back onto run A's wall"
    assert_in_delta BAND_DEPTH - CORNER_SIDE, box[:y][0], 0.001

    # The exposed faces now point -Y (run A's room side) and +X (the other
    # leg's room side, which is the opposite of the far-end case).
    assert_equal [0.0, -1.0], spot[:x_axis].map { |v| -v.to_f }
    assert_equal [1.0, 0.0], spot[:y_axis].map { |v| -v.to_f }

    # The whole point: a quarter turn, never a reflection.
    assert_operator cross(spot), :>, 0, 'placement must be a rotation, not a mirror'
  end

  # --- corner worktops ------------------------------------------------------
  #
  # Builder returns early for the Corner category, before the fitted-worktop
  # step, so a corner unit ships with no top of its own and the root has to
  # supply one. U and G corners have no unit at all and still need the void
  # patched - the two families take different slabs and both must be produced.

  def patch_box(spot)
    points = [[0, 0], [spot[:width], 0], [spot[:width], spot[:depth]], [0, spot[:depth]]]
    world = points.map do |lx, ly|
      [spot[:point][0] + (spot[:x_axis][0] * lx) + (spot[:y_axis][0] * ly),
       spot[:point][1] + (spot[:x_axis][1] * lx) + (spot[:y_axis][1] * ly)]
    end
    { x: [world.map(&:first).min, world.map(&:first).max],
      y: [world.map(&:last).min, world.map(&:last).max] }
  end

  def test_a_corner_unit_gets_a_worktop_covering_it_plus_the_lip
    run = corner_run
    cursor = 3600.0 - CORNER_SIDE
    entry = corner_entry
    recipe = corner_recipe('end')
    join = recipe['joins'][0]
    base = join['levels']['base'].merge('module_id' => 'A9', 'owner_run_id' => 'A',
                                        'solution' => 'corner_cabinet')

    spot = LB.corner_worktop_patch(recipe, join, base, { 'A' => run },
                                   corner_run_modules, { 'cabinet_depth_mm' => BAND_DEPTH })
    refute_nil spot, 'a corner unit must still be topped'

    lip = Builder::CTOP_OH_F.to_f
    box = patch_box(spot)
    unit = corner_box(LB.corner_unit_placement(entry, cursor, run, recipe, {}))

    # Square, covering the unit and overhanging only the two exposed faces.
    assert_in_delta CORNER_SIDE + lip, spot[:width], 0.001
    assert_in_delta CORNER_SIDE + lip, spot[:depth], 0.001
    assert_in_delta unit[:x][1], box[:x][1], 0.001, 'must not overhang the wall side'
    assert_in_delta unit[:y][1], box[:y][1], 0.001, 'must not overhang the wall side'
    assert_in_delta unit[:x][0] - lip, box[:x][0], 0.001, 'must overhang the exposed face'
    assert_in_delta unit[:y][0] - lip, box[:y][0], 0.001, 'must overhang the exposed face'
  end

  def test_the_catalog_blind_corner_is_regular_base_geometry_with_one_front_lip
    recipe = Planner.generate(
      P.normalize(
        'layout_preferences' => { 'fridge_side' => 'left', 'sink_gap' => 'adjacent' },
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600 },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400 }
        ]
      )
    )
    join = recipe['joins'][0]
    base = join['levels']['base']
    runs = recipe['runs'].each_with_object({}) { |run, out| out[run['id']] = run }
    modules = recipe['modules'].each_with_object({}) { |entry, out| out[entry['id']] = entry }
    corner = modules[base['module_id']]
    dims = recipe['build_settings']['resolved_dimensions']

    assert_equal 'Base', LB.category_for(corner)
    assert_equal :blind, LB.spec_for(corner, dims)[:front]
    assert_equal 'left', LB.opts_for(corner, recipe, dims)[:hinge]

    spot = LB.corner_worktop_patch(recipe, join, base, runs, modules, dims)
    refute_nil spot
    box = patch_box(spot)
    lip = Builder::CTOP_OH_F.to_f
    assert_in_delta 1270.0, spot[:width], 0.001
    assert_in_delta 619.0 + lip, spot[:depth], 0.001
    assert_in_delta 3600.0 - 1270.0, box[:x][0], 0.001
    assert_in_delta 3600.0, box[:x][1], 0.001
    assert_in_delta(-lip, box[:y][0], 0.001)
    assert_in_delta 619.0, box[:y][1], 0.001
  end

  def test_the_base_blind_corner_connects_the_neighbour_with_a_50_mm_clearance_zone
    recipe = Planner.generate(
      P.normalize(
        'layout_preferences' => { 'fridge_side' => 'left', 'sink_gap' => 'adjacent' },
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600 },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400 }
        ]
      )
    )
    join = recipe['joins'][0]
    runs = recipe['runs'].each_with_object({}) { |run, out| out[run['id']] = run }
    dims = recipe['build_settings']['resolved_dimensions']
    connection = LB.blind_corner_worktop_connection(join, runs['B'], dims)

    refute_nil connection
    assert_equal 'start', connection[:endpoint]
    assert_in_delta 669.0, connection[:takeoff_mm], 0.001
    assert_in_delta 50.0, connection[:clearance_mm], 0.001
    assert_in_delta 40.0,
                    LB.corner_worktop_bridge_width(recipe, dims, connection), 0.001,
                    'the bullnose joint begins at its rearmost profile point'
    recipe['build_settings']['seamless_worktop'] = true
    assert_equal [629.0, 2400.0],
                 LB.seamless_corner_span(recipe, runs['B'], dims, 669.0, 2400.0)

    calls = []
    root = FakeDefinition.new('root')
    Builder.stub(:add_definition, ->(_model, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build_countertop, ->(*args) { calls << args; nil }) do
        LB.place_blind_corner_worktop_bridge(
          nil, root, recipe, join, runs, dims, []
        )
      end
    end

    assert_equal 1, calls.length
    assert_in_delta 40.0, calls[0][2], 0.001
    assert_in_delta 601.0, calls[0][3], 0.001
    assert_equal [:start], calls[0][8],
                 'the buried bridge end must be profile-scribed, not rectangular'
    instance = root.entities.instances.last
    assert_equal 'Corner worktop C1 bridge', instance.name
    assert_in_delta(-10.0, instance.transformation.origin[1] / Builder::MM, 0.001)
  end

  def test_a_picked_u_builds_two_arm_owned_blind_corner_leaves
    doc = Planner.generate(
      P.normalize(
        'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
        'pick_tolerances' => KitchenCrafter::LayoutContract.default_pick_tolerances,
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 2800,
            'origin_mm' => [0, 0], 'direction' => [0, -1],
            'room_facing_normal' => [-1, 0], 'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 3400,
            'origin_mm' => [0, -2800], 'direction' => [1, 0],
            'room_facing_normal' => [0, -1], 'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'C', 'kind' => 'wall', 'clear_length_mm' => 2800,
            'origin_mm' => [3400, -2800], 'direction' => [0, 1],
            'room_facing_normal' => [1, 0], 'room_facing_normal_status' => 'user_confirmed' }
        ]
      )
    )

    _root, specs, opts = run_build(doc)
    blind = specs.each_with_index.select do |spec, _index|
      spec[:front] == :blind && !spec[:wall]
    end
    wall_corners = specs.select do |spec|
      spec[:wall] && spec[:front] == :blind
    end

    assert_equal 2, blind.length
    assert_equal %w[left right], blind.map { |_spec, index| opts[index][:hinge] }.sort
    assert_equal 2, wall_corners.length
    # Each arm receives the fixed versioned catalog assembly; base-corner
    # footprint differences are resolved by the neighboring wall lineup.
    assert wall_corners.all? { |spec|
      spec[:category] == 'Wall' && spec[:width] == 875.0 &&
        spec[:depth] == 389.0 &&
        spec[:blind_profile] == 'wall_blind_corner_875_v2' &&
        spec[:corner_projection] == 475.0
    }, wall_corners.map { |spec|
      [spec[:width], spec[:depth], spec[:blind_profile], spec[:corner_projection]]
    }.inspect
  end

  def test_a_seamless_run_does_not_duplicate_the_blind_corner_worktop
    recipe = Planner.generate(
      P.normalize(
        'layout_preferences' => { 'fridge_side' => 'left', 'sink_gap' => 'adjacent' },
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600 },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400 }
        ]
      )
    )
    recipe['build_settings']['seamless_worktop'] = true
    join = recipe['joins'][0]
    base = join['levels']['base']
    runs = recipe['runs'].each_with_object({}) { |run, out| out[run['id']] = run }
    modules = recipe['modules'].each_with_object({}) { |entry, out| out[entry['id']] = entry }
    dims = recipe['build_settings']['resolved_dimensions']

    assert_nil LB.corner_worktop_patch(recipe, join, base, runs, modules, dims)
  end

  # Legacy/manual recipes may still describe a dead corner with no unit; the
  # void must be covered or the two runs' worktops stop short of each other.
  def test_a_dead_corner_still_gets_its_void_patched
    run = corner_run
    join = { 'id' => 'C1', 'type' => 'inside_corner', 'run_ids' => %w[A B],
             'run_ends' => { 'A' => 'end', 'B' => 'start' },
             'levels' => { 'base' => { 'takeoff_mm' => { 'A' => BAND_DEPTH } } } }
    base = join['levels']['base'].merge('solution' => 'dead_corner')

    spot = LB.corner_worktop_patch({ 'joins' => [join] }, join, base, { 'A' => run },
                                   {}, { 'cabinet_depth_mm' => BAND_DEPTH })
    refute_nil spot, 'a dead corner must still be topped'

    box = patch_box(spot)
    # Exactly the surrendered length, one carcass deep, ending on both walls.
    assert_in_delta BAND_DEPTH, spot[:width], 0.001
    assert_in_delta BAND_DEPTH, spot[:depth], 0.001
    assert_in_delta 3600.0, box[:x][1], 0.001
    assert_in_delta 3600.0 - BAND_DEPTH, box[:x][0], 0.001
    assert_in_delta BAND_DEPTH, box[:y][1], 0.001
    assert_in_delta 0.0, box[:y][0], 0.001
  end

  def test_a_nominal_open_corner_covers_both_900_mm_takeoffs_without_a_gap
    run = corner_run.merge('origin_mm' => [0, 0], 'direction' => [1, 0],
                           'room_facing_normal' => [0, -1])
    base = { 'solution' => 'dead_corner', 'takeoff_mm' => { 'A' => 900, 'B' => 900 },
             'planning_depth_mm' => 900 }
    join = { 'run_ids' => %w[A B], 'run_ends' => { 'A' => 'start', 'B' => 'end' } }
    spot = LB.dead_corner_patch(join, base, { 'A' => run }, {})
    assert_in_delta 900, spot[:width], 0.001
    assert_in_delta 900, spot[:depth], 0.001
    assert_in_delta 0, spot[:point][0], 0.001
    assert_in_delta BAND_DEPTH - 900, spot[:point][1], 0.001
    [Float::NAN, Float::INFINITY, -1, 12001, BAND_DEPTH - 1].each do |bad|
      assert_raises(ArgumentError) { LB.dead_corner_patch(join, base.merge('planning_depth_mm' => bad), { 'A' => run }, {}) }
    end
  end

  def test_tall_overhead_is_nested_at_the_existing_host_top_with_a_real_rear_ventilation_gap
    doc = KitchenCrafter::KitchenSets.recipe(KitchenCrafter::KitchenSets.draft('linear_family'))
    entry = doc['modules'].detect { |m| m['kind'] == 'refrigeration' }
    entry['height_mm'] = 2100.0
    entry['overhead_storage'] = { 'height_mm'=>150.0, 'depth_mm'=>569.0, 'rear_clearance_mm'=>50.0 }
    dims = doc['build_settings']['resolved_dimensions']
    host = FakeDefinition.new('Tall Host')
    top = FakeDefinition.new('Overhead')
    calls = []
    tagged = []
    Builder.stub(:build, lambda { |_m, spec, _style, _front, opts|
      calls << [spec, opts]
      calls.length == 1 ? host : top
    }) do
      Builder.stub(:tag_opencutlist_materials, lambda { |definition| tagged << definition }) do
        assert_equal host, LB.build_module(FakeModel.new, entry, doc, dims, 'scandi')
      end
    end
    assert_equal ['Wall', 150.0, 569.0, 600.0], calls[1][0].values_at(:category, :height, :depth, :width)
    assert_equal false, calls[1][1][:countertop]
    assert_equal 1, host.entities.instances.length
    assert_equal [0, 0, 2100.0 * Builder::MM], host.entities.instances[0].transformation.origin
    assert_equal [host], tagged
    assert_equal 'overhead_storage', top.get_attribute(Builder::ADICT, LB::ADICT_ROLE)
  end

  def test_sets_use_the_native_wall_blind_corner_on_the_straight_upper_datum
    doc = KitchenCrafter::KitchenSets.recipe(KitchenCrafter::KitchenSets.draft('l_standard'))
    entry = doc['modules'].detect { |m| m['blind_profile'] == 'wall_blind_corner_875_v2' }
    run = doc['runs'].first
    spot = LB.wall_blind_corner_unit_placement(entry, 0, run, doc['build_settings']['resolved_dimensions'])
    assert_equal [0.0,230.0],spot[:point]
    assert_equal [[1.0,0.0],[0.0,1.0]],[spot[:x_axis],spot[:y_axis]]
  end

  def test_saved_set_upper_door_policy_reaches_the_real_door_leaf_builder
    %w[linear_compact linear_large].each do |id|
      [600.0, 800.0].each do |width|
        doc = KitchenCrafter::KitchenSets.recipe(KitchenCrafter::KitchenSets.draft(id))
        entry = doc['modules'].detect do |item|
          item['level'] == 'wall' && item['kind'] == 'storage' &&
            item['width_mm'] == 600.0 && !item['hood_model'] &&
            item['front'] == (id == 'linear_large' ? 'glass_door' : 'door')
        end
        refute_nil entry
        entry['width_mm'] = width
        entry['doors'] = width == 600.0 ? 'double' : 'single'
        normalized = KitchenCrafter::KitchenSets.align_upper_depths(doc)
        upper = normalized['modules'].detect { |item| item['id'] == entry['id'] }
        options = LB.opts_for(upper, normalized, normalized['build_settings']['resolved_dimensions'])
        leaves = []
        Builder.stub(:add_door, lambda { |*args| leaves << args }) do
          Builder.door_row(nil, nil, width, 0, 800, 'left', :bottom,
                           normalized['build_settings']['style_id'], nil, 0, options[:doors])
        end
        assert_equal(width == 600.0 ? 1 : 2, leaves.length, "#{id} #{width} mm")
        expected_width = width == 600.0 ? width - 2 * Builder.reveal : (width - 3 * Builder.reveal) / 2.0
        assert leaves.all? { |leaf| (leaf[4] - expected_width).abs < 0.001 }
      end
    end
  end

  def test_all_twelve_set_hoods_share_the_front_and_back_datums_of_the_upper_row
    KitchenCrafter::KitchenSets.catalog.each do |item|
      [0, 180].each do |rotation|
        doc = KitchenCrafter::KitchenSets.recipe(item['draft'].merge('rotation' => rotation))
        doc['runs'].each do |run|
          upper_ids = run['levels']['wall']['module_ids_start_to_end']
          entries = doc['modules'].select { |entry| upper_ids.include?(entry['id']) && entry['kind'] != 'corner' }
          next if entries.empty?
          fronts = entries.map { |entry| LB.depth_offset_mm(entry, run) }
          backs = entries.map { |entry| LB.depth_offset_mm(entry, run) + entry['depth_mm'] }
          assert_equal [230.0], fronts.uniq, "#{item['id']} #{run['id']} fronts must align"
          assert_equal [619.0], backs.uniq, "#{item['id']} #{run['id']} backs must stay on the wall"
          assert entries.all? { |entry| [300.0,800.0].include?(entry['height_mm']) }
        end
      end
    end
  end

  def test_reopening_an_old_set_for_edit_upgrades_its_mixed_upper_depths
    old = KitchenCrafter::KitchenSets.recipe(KitchenCrafter::KitchenSets.draft('linear_family'))
    old['build_settings']['resolved_dimensions']['wall_cabinet_depth_mm'] = 350.0
    old['runs'][0]['levels']['wall']['cabinet_depth_mm'] = 350.0
    old['modules'].each { |entry| entry['depth_mm'] = 350.0 if entry['level'] == 'wall' && !entry['hood_model'] }
    settings = { LB::ADICT_ROLE => 'root', LB::RECIPE_ATTRIBUTE => JSON.generate(old) }
    loaded = LB.recipe_from_settings(settings)
    assert_equal [389.0], loaded['modules'].select { |entry| entry['level'] == 'wall' }.map { |entry| entry['depth_mm'] }.uniq
  end

  def test_both_corner_hands_occupy_a_square_of_the_units_own_side
    %w[start end].each do |which|
      cursor = which == 'start' ? 0.0 : 3600.0 - CORNER_SIDE
      spot = LB.corner_unit_placement(corner_entry, cursor, corner_run,
                                      corner_recipe(which), {})
      box = corner_box(spot)
      assert_in_delta CORNER_SIDE, box[:x][1] - box[:x][0], 0.001, which
      assert_in_delta CORNER_SIDE, box[:y][1] - box[:y][0], 0.001, which
      assert_in_delta CORNER_SIDE, spot[:side], 0.001,
                      'the footprint side is width_mm, not the spec depth'
    end
  end

  def test_a_peninsula_gets_componentized_rear_and_finished_end_panels
    recipe = {
      'build_settings' => { 'resolved_dimensions' => {
        'base_height_mm' => 880, 'cabinet_depth_mm' => 619,
        'carcass_thickness_mm' => 18
      } },
      'runs' => [{ 'id' => 'P', 'kind' => 'peninsula', 'origin_mm' => [100, 200],
                   'direction' => [1, 0], 'room_facing_normal' => [0, -1],
                   'clear_length_mm' => 2000,
                   'levels' => { 'base' => { 'cabinet_depth_mm' => 619,
                                             'module_ids_start_to_end' => [] } },
                   'back_treatment' => 'panel', 'exposed_end' => 'finished_panel' }],
      'joins' => [{ 'id' => 'P1', 'type' => 'peninsula_terminal',
                    'run_ids' => %w[C P], 'run_ends' => { 'C' => 'end', 'P' => 'start' } }]
    }
    root = FakeDefinition.new('root')
    Builder.stub(:add_shaped_part,
                 lambda { |entities, name, _signature, _dims, _kind, transformation|
                   entities.add_instance(FakeDefinition.new(name), transformation)
                 }) do
      LB.build_peninsula_details(nil, root, recipe)
    end

    assert_equal ['Peninsula Back Panel P', 'Peninsula Finished End Panel P'],
                 root.entities.instances.map(&:name)
  end

  # --- seamless worktop -----------------------------------------------------
  #
  # By default every base module grows its own countertop, which is what draws a
  # seam across the finished counter at each cabinet boundary. `seamless_worktop`
  # takes the slab off the modules and lays one across the whole run instead.

  def seamless_doc(on)
    doc = recipe(3000, 42)
    doc['build_settings']['seamless_worktop'] = on
    KitchenCrafter::LayoutRecipe.normalize(doc)
  end

  def test_by_default_every_base_module_carries_its_own_countertop
    _root, specs, opts = run_build(seamless_doc(false))
    base = specs.each_index.select { |i| !specs[i][:wall] }
    refute_empty base
    assert base.any? { |i| opts[i][:countertop] },
           'the per-module worktop is the v1 behaviour and must be kept'
  end

  def test_the_seamless_worktop_takes_the_slab_off_every_module
    _root, specs, opts = run_build(seamless_doc(true))
    base = specs.each_index.select { |i| !specs[i][:wall] }
    refute_empty base
    assert base.none? { |i| opts[i][:countertop] },
           'no module may grow its own slab, or the seams come back'
    assert base.none? { |i| Builder.builds_countertop?(specs[i], opts[i]) },
           'sink preparation must also use the run-owned slab, not force a duplicate'
  end

  def test_the_seamless_worktop_starts_after_the_tall_fridge_and_covers_the_base_run
    widths = []
    model = FakeModel.new
    root = nil

    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, ->(_m, spec, _s, _o, _opts) { FakeDefinition.new(spec[:name]) }) do
        Builder.stub(:build_countertop,
                     lambda { |_m, _e, width, _depth, _height, _sink, _flag, _thick|
                       widths << width
                       nil
                     }) do
          Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
            root = LB.build(model, seamless_doc(true))
          end
        end
      end
    end

    refute_nil root
    assert_equal 1, widths.length, 'exactly one slab, not one per cabinet'
    assert_in_delta 2400.0, widths.first, 0.001,
                    'the slab must cover only the four eligible base modules'
    worktop = root.entities.instances.detect { |instance| instance.name == 'A worktop' }
    refute_nil worktop
    worktop_settings = worktop.definition.attributes[Builder::ADICT]
    assert_equal 'Accessories', worktop_settings['category']
    assert_equal 'worktop', worktop_settings['front']
    assert_in_delta 2400.0, worktop_settings['width'], 0.001
    assert_operator worktop_settings['height'], :>, 600.0
    assert_in_delta 20.0, worktop_settings['depth'], 0.001
    assert_in_delta 880.0, worktop_settings['worktop_install_height'], 0.001
    origin_x = worktop.transformation.origin[0].to_f / Builder::MM
    assert_in_delta 600.0, origin_x, 0.001,
                    'the slab must begin after the 600 mm tall fridge'
  end

  def test_a_freestanding_cooker_splits_the_seamless_worktop_at_counter_height
    doc = recipe(3000, 42)
    run = doc['runs'].first
    index = doc['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end
    ids = run['levels']['base']['module_ids_start_to_end']
    cooker = ids.map { |id| index[id] }.detect do |entry|
      entry['width_mm'].to_f == 600.0 && entry['level'] == 'base'
    end
    refute_nil cooker, 'the reference run needs one 600 mm base slot'
    cooker.merge!(
      'kind' => 'oven', 'front' => 'freestanding_cooker_600',
      'width_mm' => 600.0, 'height_mm' => 900.0, 'depth_mm' => 600.0,
      'drawers' => 0, 'shelves' => 0
    )
    %w[appliance_model fixture_model cooktop_model hood_model waste_model]
      .each { |key| cooker.delete(key) }
    ids.delete(cooker['id'])
    ids.insert(ids.length / 2, cooker['id'])
    doc['build_settings']['seamless_worktop'] = true
    run['levels'].delete('wall')
    doc['modules'] = doc['modules'].reject { |entry| entry['level'] == 'wall' }
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)

    slabs = []
    model = FakeModel.new
    root = nil
    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, ->(_m, spec, _s, _o, _opts) { FakeDefinition.new(spec[:name]) }) do
        Builder.stub(:build_countertop,
                     lambda { |_m, _e, width, _depth, height, _sink, _flag, _thick|
                       slabs << [width, height]
                     }) do
          Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
            root = LB.build(model, doc)
          end
        end
      end
    end

    refute_nil root
    assert_equal 2, slabs.length,
                 'stone must end at one side of the cooker and restart after it'
    assert_in_delta 1800.0, slabs.map(&:first).inject(0.0, :+), 0.001,
                    'the cooker and tall fridge both interrupt eligible counter space'
    slabs.each do |_width, height|
      assert_in_delta 880.0, height, 0.001,
                      'the 900 mm cooker must not lift neighboring worktops'
    end
    assert_includes root.entities.instances.map(&:name), 'A worktop 1'
    assert_includes root.entities.instances.map(&:name), 'A worktop 2'
  end

  def freestanding_fridge_recipe_at(insertion)
    doc = recipe(3000, 42)
    run = doc['runs'].first
    index = doc['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end
    ids = run['levels']['base']['module_ids_start_to_end']
    fridge = ids.map { |id| index[id] }.detect do |entry|
      entry['front'].to_s == 'fridge_freezer'
    end
    refute_nil fridge, 'the reference run needs a built-in refrigerator slot'

    ids.delete(fridge['id'])
    ids.insert([insertion, ids.length].min, fridge['id'])
    fridge.merge!(
      'kind' => 'refrigeration',
      'front' => Builder::FREESTANDING_FRIDGE_836_FRONT,
      # The recipe stores the installed planning envelope, not the physical
      # appliance width. Builder receives the latter after normalization and
      # centres it inside this 936 mm slot.
      'width_mm' => 936.0,
      'height_mm' => 1780.0,
      'depth_mm' => 702.0,
      'drawers' => 0,
      'shelves' => 0
    )
    %w[appliance_model fixture_model cooktop_model hood_model waste_model]
      .each { |key| fridge.delete(key) }
    run['clear_length_mm'] = ids.inject(0.0) { |sum, id| sum + index[id]['width_mm'].to_f }
    run['levels'].delete('wall')
    doc['modules'] = doc['modules'].reject { |entry| entry['level'] == 'wall' }
    doc['build_settings']['seamless_worktop'] = true
    [KitchenCrafter::LayoutRecipe.normalize(doc), fridge]
  end

  def test_confirmed_doorway_splits_both_worktop_modes
    opening = { 'id' => 'D', 'kind' => 'door', 'run_id' => 'A',
                'start_mm' => 3000, 'end_mm' => 3900, 'sill_height_mm' => 0,
                'head_height_mm' => 2100, 'status' => 'user_confirmed', 'source' => 'manual' }
    doc = Planner.generate(P.normalize(
      'seed' => 1, 'room' => { 'openings' => [opening] },
      'runs' => [{ 'id' => 'A', 'clear_length_mm' => 6000,
                   'room_facing_normal_status' => 'user_confirmed' }]
    ))
    [false, true].each do |continuous|
      doc['build_settings']['seamless_worktop'] = continuous
      gap_builder = LB.method(:build_gap_worktop)
      capture = lambda do |model, entry, dims, created|
        refute_equal 'open', entry['front'], 'worktop built inside doorway'
        gap_builder.call(model, entry, dims, created)
      end
      root, widths = LB.stub(:build_gap_worktop, capture) do
        build_with_captured_worktops(doc)
      end
      refute_nil root
      if continuous
        assert_operator widths.length, :>=, 2
        root.entities.instances.select { |i| i.name.to_s.include?('worktop') }.each do |i|
          x = i.transformation.origin[0].to_f / Builder::MM
          width = i.definition.attributes[Builder::ADICT]['width']
          assert x >= 3899.99 || x + width <= 3000.01
        end
      end
    end
  end

  def build_with_captured_worktops(doc)
    worktop_widths = []
    model = FakeModel.new
    root = nil
    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, ->(_m, spec, _s, _o, _opts) { FakeDefinition.new(spec[:name]) }) do
        Builder.stub(:build_countertop,
                     lambda { |_m, _e, width, _depth, _height, _sink, _flag, _thick|
                       worktop_widths << width
                     }) do
          Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
            root = LB.build(model, doc)
          end
        end
      end
    end
    [root, worktop_widths]
  end

  def assert_realized_base_positions_match_recipe(doc, root)
    modules = doc['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end
    run = doc['runs'].first
    cursor = 0.0
    run['levels']['base']['module_ids_start_to_end'].each do |id|
      instance = root.entities.instances.detect do |candidate|
        candidate.name.to_s.start_with?("#{id} ")
      end
      refute_nil instance, "missing realized module #{id}"
      origin_x = instance.transformation.origin[0].to_f / Builder::MM
      assert_in_delta cursor, origin_x, 0.001,
                      "#{id} diverged from its recipe interval"
      cursor += modules[id]['width_mm'].to_f
      assert_operator cursor, :<=, run['clear_length_mm'].to_f + 0.001
    end
    assert_in_delta run['clear_length_mm'].to_f, cursor, 0.001
  end

  def test_a_terminal_freestanding_fridge_stays_inside_the_declared_run
    doc, fridge = freestanding_fridge_recipe_at(1000)
    root, worktop_widths = build_with_captured_worktops(doc)

    refute_nil root
    assert_realized_base_positions_match_recipe(doc, root)
    ids = doc['runs'].first['levels']['base']['module_ids_start_to_end']
    modules = doc['modules'].each_with_object({}) { |entry, map| map[entry['id']] = entry }
    prior_counter_width = ids[0...-1].inject(0.0) do |sum, id|
      sum + modules[id]['width_mm'].to_f
    end
    fridge_instance = root.entities.instances.detect do |instance|
      instance.name == "#{fridge['id']} refrigeration"
    end
    refute_nil fridge_instance
    assert_in_delta prior_counter_width,
                    fridge_instance.transformation.origin[0].to_f / Builder::MM,
                    0.001,
                    'the builder must not invent an unplanned terminal interval'
    assert_equal 1, worktop_widths.length
    assert_in_delta prior_counter_width, worktop_widths.first, 0.001,
                    'the fitted counter must stop at the declared fridge boundary'
  end

  def test_a_sandwiched_freestanding_fridge_does_not_insert_hidden_gaps
    doc, fridge = freestanding_fridge_recipe_at(1)
    root, worktop_widths = build_with_captured_worktops(doc)

    refute_nil root
    assert_realized_base_positions_match_recipe(doc, root)
    fridge_instance = root.entities.instances.detect do |instance|
      instance.name == "#{fridge['id']} refrigeration"
    end
    refute_nil fridge_instance
    first_id = doc['runs'].first['levels']['base']['module_ids_start_to_end'].first
    first = doc['modules'].detect { |entry| entry['id'] == first_id }
    assert_in_delta first['width_mm'].to_f,
                    fridge_instance.transformation.origin[0].to_f / Builder::MM,
                    0.001
    assert_equal 2, worktop_widths.length,
                 'the fridge may split the counter but may not lengthen the run'
  end

  def test_a_seamless_worktop_carries_the_attached_cooktop_opening
    doc = seamless_doc(true)
    oven = doc['modules'].detect { |entry| entry['kind'] == 'oven' }
    refute_nil oven
    oven['cooktop_model'] = { 'id' => 'generic_hob_600', 'version' => 1 }
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)

    profiles = []
    model = FakeModel.new
    root = nil
    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, ->(_m, spec, _s, _o, _opts) { FakeDefinition.new(spec[:name]) }) do
        Builder.stub(:build_countertop,
                     lambda { |_m, _e, _width, _depth, _height, cutouts, _flag, _thick|
                       profiles.concat(Array(cutouts))
                     }) do
          Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
            root = LB.build(model, doc)
          end
        end
      end
    end

    refute_nil root
    refute_empty profiles
    assert profiles.any? { |profile| profile['width'] == 592.0 && profile['depth'] == 520.0 }
  end

  def test_the_run_owned_worktop_carries_sink_faucet_and_hob_through_openings
    doc = seamless_doc(true)
    oven = doc['modules'].detect { |entry| entry['kind'] == 'oven' }
    refute_nil oven
    oven['cooktop_model'] = { 'id' => 'generic_hob_600', 'version' => 1 }
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)

    profiles = []
    model = FakeModel.new
    root = nil
    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, ->(_m, spec, _s, _o, _opts) { FakeDefinition.new(spec[:name]) }) do
        Builder.stub(:build_countertop,
                     lambda { |_m, _e, _width, _depth, _height, cutouts, _flag, _thick|
                       profiles.concat(Array(cutouts))
                     }) do
          Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
            root = LB.build(model, doc)
          end
        end
      end
    end

    refute_nil root
    assert_equal 3, profiles.length,
                 'one run slab needs the sink aperture, faucet bore, and hob aperture'
    sink = profiles.detect do |profile|
      profile['width'].to_f == 515.0 && profile['depth'].to_f == 447.0
    end
    faucet = profiles.detect do |profile|
      profile['width'].to_f == 35.5 && profile['depth'].to_f == 35.5
    end
    hob = profiles.detect do |profile|
      profile['width'].to_f == 592.0 && profile['depth'].to_f == 520.0
    end
    refute_nil sink, 'the apron-sink opening was not transferred to the run slab'
    refute_nil faucet, 'the deck-mounted faucet bore was not transferred to the run slab'
    refute_nil hob, 'the attached hob opening was not transferred to the run slab'
    assert_in_delta 42.5, sink['x'].to_f, 0.001
    assert_in_delta 282.25, faucet['x'].to_f, 0.001
    modules = doc['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end
    ids = doc['runs'].first['levels']['base']['module_ids_start_to_end']
    sink_index = ids.index { |id| modules[id]['kind'] == 'sink' }
    oven_index = ids.index { |id| modules[id]['kind'] == 'oven' }
    slab_start = ids[0...sink_index].inject(0.0) do |sum, id|
      sum + modules[id]['width_mm'].to_f
    end
    oven_start = ids[0...oven_index].inject(0.0) do |sum, id|
      sum + modules[id]['width_mm'].to_f
    end
    expected_hob_x = oven_start - slab_start +
                     (modules[ids[oven_index]]['width_mm'].to_f - 592.0) / 2.0
    assert_in_delta expected_hob_x, hob['x'].to_f, 0.001,
                    'the hob opening must be offset from the run slab start, not the room origin'
  end

  def test_a_seamless_worktop_uses_the_780_gas_hob_installation_cutout
    doc = wide_gas_hob_recipe(true)
    profiles = []
    model = FakeModel.new
    root = nil

    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, ->(_m, spec, _s, _o, _opts) { FakeDefinition.new(spec[:name]) }) do
        Builder.stub(:build_countertop,
                     lambda { |_m, _e, _width, _depth, _height, cutouts, _flag, _thick|
                       profiles.concat(Array(cutouts))
                     }) do
          Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
            root = LB.build(model, doc)
          end
        end
      end
    end

    refute_nil root
    profile = profiles.detect do |candidate|
      candidate['width'] == 700.0 && candidate['depth'] == 400.0
    end
    refute_nil profile
    assert_equal 20.0, profile['radius']
  end

  def test_the_seamless_l_worktop_keeps_one_slab_per_leg_across_the_blind_corner
    doc = Planner.generate(
      P.normalize(
        'layout_preferences' => { 'tall_cabinet_policy' => 'omit' },
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
            'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
            'room_facing_normal_status' => 'user_confirmed' }
        ]
      )
    )
    doc['build_settings']['seamless_worktop'] = true
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)
    worktops = []
    model = FakeModel.new
    root = nil

    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, ->(_m, spec, _s, _o, _opts) { FakeDefinition.new(spec[:name]) }) do
        Builder.stub(:build_countertop,
                     lambda { |_m, _e, width, _depth, _height, _sink, _flag, _thick,
                                      hidden_edges = nil|
                       worktops << [width, hidden_edges || []]
                     }) do
          Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
            root = LB.build(model, doc)
          end
        end
      end
    end

    refute_nil root
    # The catalog blind base is rectangular and lies in run A's ordinary band,
    # so it belongs under A's single slab. Run B gets the other slab; a separate
    # root patch would duplicate the stone and reintroduce a seam.
    assert_equal 2, worktops.length
    assert_in_delta 3000.0, worktops[0][0], 0.001,
                    'run A must not carry stone under its 600 mm tall fridge'
    assert_in_delta 2400.0 - 669.0 +
                    LB.corner_worktop_bridge_width(
                      doc, doc['build_settings']['resolved_dimensions'],
                      LB.blind_corner_worktop_connections(
                        doc, doc['runs'][1], doc['build_settings']['resolved_dimensions']
                      ).first
                    ),
                    worktops[1][0], 0.001
    assert_equal [], worktops[0][1]
    assert_equal [:start], worktops[1][1],
                 'only the buried non-owning corner edge may be hidden'
  end

  def test_the_profile_scribed_l_slab_keeps_sink_openings_over_their_host
    doc = Planner.generate(
      P.normalize(
        'seed' => 42,
        'layout_preferences' => {
          'fridge_side' => 'left', 'sink_gap' => 'adjacent'
        },
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
            'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
            'room_facing_normal_status' => 'user_confirmed' }
        ]
      )
    )
    doc['build_settings']['seamless_worktop'] = true
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)
    dims = doc['build_settings']['resolved_dimensions']
    modules = doc['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end
    run = doc['runs'].detect do |candidate|
      candidate['levels']['base']['module_ids_start_to_end'].any? do |id|
        modules[id]['kind'] == 'sink'
      end
    end
    refute_nil run
    cursor = LB.takeoff_at_start(doc, run, 'base')
    positioned = run['levels']['base']['module_ids_start_to_end'].map do |id|
      entry = modules[id]
      member = entry.merge('position_mm' => cursor)
      cursor += entry['width_mm'].to_f
      member
    end
    span = KitchenCrafter::WorktopPlanner.plan(
      positioned,
      'front_thickness_mm' => dims['front_thickness_mm'],
      'bridge_open' => true
    ).detect do |candidate|
      candidate['members'].any? { |member| member['entry']['kind'] == 'sink' }
    end
    refute_nil span
    start_mm, = LB.seamless_corner_span(
      doc, run, dims, span['start_mm'], span['end_mm']
    )
    profiles = LB.worktop_cutout_profiles(span['members'], doc, dims, start_mm)
    sink_member = span['members'].detect { |member| member['entry']['kind'] == 'sink' }
    sink_profile = profiles.detect do |profile|
      profile['width'].to_f > 500.0 && profile['depth'].to_f > 400.0
    end
    faucet_profile = profiles.detect do |profile|
      (profile['width'].to_f - 35.5).abs <= 0.01 &&
        (profile['depth'].to_f - 35.5).abs <= 0.01
    end
    refute_nil sink_profile
    refute_nil faucet_profile
    expected_center = sink_member['position_mm'].to_f +
                      sink_member['entry']['width_mm'].to_f / 2.0
    assert_in_delta expected_center,
                    start_mm + sink_profile['x'].to_f +
                    sink_profile['width'].to_f / 2.0, 0.001
    assert_in_delta expected_center,
                    start_mm + faucet_profile['x'].to_f +
                    faucet_profile['width'].to_f / 2.0, 0.001
  end

  def test_a_seamless_u_back_run_scribes_both_blind_corner_ends
    doc = Planner.generate(
      P.normalize(
        'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
        'pick_tolerances' => KitchenCrafter::LayoutContract.default_pick_tolerances,
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 2800,
            'origin_mm' => [0, 0], 'direction' => [0, -1],
            'room_facing_normal' => [-1, 0],
            'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 3400,
            'origin_mm' => [0, -2800], 'direction' => [1, 0],
            'room_facing_normal' => [0, -1],
            'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'C', 'kind' => 'wall', 'clear_length_mm' => 2800,
            'origin_mm' => [3400, -2800], 'direction' => [0, 1],
            'room_facing_normal' => [1, 0],
            'room_facing_normal_status' => 'user_confirmed' }
        ]
      )
    )
    doc['build_settings']['seamless_worktop'] = true
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)
    dims = doc['build_settings']['resolved_dimensions']
    back = doc['runs'].detect do |run|
      LB.blind_corner_worktop_connections(doc, run, dims).length == 2
    end
    refute_nil back, 'the U back run must be the non-owning leg at both corners'

    connections = LB.blind_corner_worktop_connections(doc, back, dims)
    start_connection = connections.detect { |connection| connection[:endpoint] == 'start' }
    end_connection = connections.detect { |connection| connection[:endpoint] == 'end' }
    refute_nil start_connection
    refute_nil end_connection
    raw_start = start_connection[:takeoff_mm]
    raw_end = back['clear_length_mm'].to_f - end_connection[:takeoff_mm]
    start_bridge = LB.corner_worktop_bridge_width(doc, dims, start_connection)
    end_bridge = LB.corner_worktop_bridge_width(doc, dims, end_connection)

    assert_equal [raw_start - start_bridge, raw_end + end_bridge],
                 LB.seamless_corner_span(doc, back, dims, raw_start, raw_end)
    assert_equal %i[end start],
                 LB.seamless_corner_edges(doc, back, raw_start, raw_end).sort,
                 'both buried ends need the same profile-matched scribe'
  end

  def test_the_run_worktop_is_named_for_its_run
    model = FakeModel.new
    root = nil
    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, ->(_m, spec, _s, _o, _opts) { FakeDefinition.new(spec[:name]) }) do
        Builder.stub(:build_countertop, ->(*_args) { nil }) do
          Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
            root = LB.build(model, seamless_doc(true))
          end
        end
      end
    end

    names = root.entities.instances.map(&:name)
    assert_includes names, 'A worktop'
  end

  def test_edit_payload_maps_l_controls_by_source_run_id
    doc = Planner.generate(
      P.normalize(
        'layout_preferences' => {
          'fridge_side' => 'right', 'sink_gap' => 'one_cabinet',
          'sink_leg' => 'short', 'base_storage_front' => 'drawer_door'
        },
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 2400,
            'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 3600,
            'room_facing_normal_status' => 'user_confirmed' }
        ]
      ),
      'builder_options' => {
        'planning_profile' => 'european_metric', 'cooks' => 'multiple'
      }
    )
    settings = { LB::ADICT_ROLE => 'root', LB::RECIPE_ATTRIBUTE => JSON.generate(doc) }
    payload = LB.edit_payload(settings)

    assert_in_delta 2400.0, payload['run_length'], 0.001
    assert_in_delta 3600.0, payload['leg_b_length'], 0.001
    assert_equal 'european_metric', payload['planning_profile']
    assert_equal 'multiple', payload['cooks']
    assert_equal 'right', payload['fridge_side']
    assert_equal KitchenCrafter::LayoutContract::DEFAULT_FRIDGE_MODEL,
                 payload['fridge_model']
    assert_equal 'one_cabinet', payload['sink_gap']
    assert_equal 'short', payload['sink_leg'],
                 'edit mode must restore the requested leg, not the effective fallback'
    assert_equal 'drawer_door', payload['base_storage_front']

    legacy = Marshal.load(Marshal.dump(doc))
    legacy['provenance']['layout_preferences'].delete('base_storage_front')
    legacy['provenance']['requested_layout_preferences'].delete('base_storage_front')
    legacy_payload = LB.edit_payload(
      LB::ADICT_ROLE => 'root', LB::RECIPE_ATTRIBUTE => JSON.generate(legacy)
    )
    assert_equal 'drawers', legacy_payload['base_storage_front']
  end

  def test_edit_payload_uses_the_refrigerators_in_the_edited_recipe
    build_recipe = lambda do |fridge_model|
      Planner.generate(
        P.normalize(
          'layout_preferences' => { 'fridge_model' => fridge_model },
          'runs' => [
            { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 4200,
              'room_facing_normal_status' => 'user_confirmed' }
          ]
        )
      )
    end

    fixed = build_recipe.call('freestanding_fridge_836')
    fixed['provenance']['layout_preferences']['fridge_model'] =
      'integrated_fridge_freezer_540'
    fixed_payload = LB.edit_payload(
      LB::ADICT_ROLE => 'root', LB::RECIPE_ATTRIBUTE => JSON.generate(fixed)
    )
    assert_equal 'freestanding_fridge_836', fixed_payload['fridge_model']

    double = build_recipe.call('integrated_fridge_freezer_1200')
    double['provenance']['layout_preferences']['fridge_model'] =
      'freestanding_fridge_836'
    double_payload = LB.edit_payload(
      LB::ADICT_ROLE => 'root', LB::RECIPE_ATTRIBUTE => JSON.generate(double)
    )
    assert_equal 'integrated_fridge_freezer_1200', double_payload['fridge_model']
  end

  def test_edit_payload_maps_typed_g_controls_by_source_run_id
    doc = Planner.generate(
      P.normalize(
        'topology' => { 'label' => 'g', 'peninsula_run_id' => 'D',
                        'parent_run_id' => 'C',
                        'peninsula_join_type' => 'peninsula_terminal' },
        'runs' => [
          { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 2400,
            'origin_mm' => [0, 0], 'direction' => [0, 1],
            'room_facing_normal' => [1, 0],
            'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 3000,
            'origin_mm' => [3000, 0], 'direction' => [-1, 0],
            'room_facing_normal' => [0, 1],
            'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'C', 'kind' => 'wall', 'clear_length_mm' => 2600,
            'origin_mm' => [3000, 2600], 'direction' => [0, -1],
            'room_facing_normal' => [-1, 0],
            'room_facing_normal_status' => 'user_confirmed' },
          { 'id' => 'D', 'kind' => 'peninsula', 'clear_length_mm' => 1000,
            'origin_mm' => [2000, 2600], 'direction' => [1, 0],
            'room_facing_normal' => [0, -1],
            'room_facing_normal_status' => 'user_confirmed' }
        ]
      )
    )
    settings = { LB::ADICT_ROLE => 'root', LB::RECIPE_ATTRIBUTE => JSON.generate(doc) }
    payload = LB.edit_payload(settings)

    assert_equal 'g', payload['shape']
    assert_in_delta 3000.0, payload['run_length'], 0.001
    assert_in_delta 2400.0, payload['leg_b_length'], 0.001
    assert_in_delta 2600.0, payload['leg_c_length'], 0.001
    assert_in_delta 1000.0, payload['peninsula_length'], 0.001

    picked_doc = Marshal.load(Marshal.dump(doc))
    picked_doc['room_input']['mode'] = 'picked_run_edges'
    picked_settings = {
      LB::ADICT_ROLE => 'root', LB::RECIPE_ATTRIBUTE => JSON.generate(picked_doc)
    }
    picked_payload = LB.edit_payload(picked_settings)
    assert_in_delta 2600.0, picked_payload['leg_b_length'], 0.001,
                    'picked G Arm 1 must follow output run A, not typed source A'
    assert_in_delta 2400.0, picked_payload['leg_c_length'], 0.001,
                    'picked G Arm 2 must follow output run C, not typed source C'
  end

  def test_edit_payload_restores_u_back_and_arm_lengths
    picked = lambda do |id, origin, direction, length, normal|
      { 'id' => id, 'kind' => 'wall', 'clear_length_mm' => length,
        'origin_mm' => origin, 'direction' => direction,
        'room_facing_normal' => normal,
        'room_facing_normal_status' => 'user_confirmed' }
    end
    doc = Planner.generate(
      P.normalize(
        'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
        'pick_tolerances' => KitchenCrafter::LayoutContract.default_pick_tolerances,
        'runs' => [
          picked.call('A', [0, 0], [0, -1], 2800, [-1, 0]),
          picked.call('B', [0, -2800], [1, 0], 3400, [0, -1]),
          picked.call('C', [3400, -2800], [0, 1], 2600, [1, 0])
        ]
      )
    )
    settings = { LB::ADICT_ROLE => 'root', LB::RECIPE_ATTRIBUTE => JSON.generate(doc) }
    payload = LB.edit_payload(settings)

    assert_equal 'u', payload['shape']
    assert_in_delta 3400.0, payload['run_length'], 0.001
    assert_in_delta 2800.0, payload['leg_b_length'], 0.001
    assert_in_delta 2600.0, payload['leg_c_length'], 0.001
  end

  def test_edit_payload_restores_both_galley_lengths
    request = P.normalize(
      'seed' => 2, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => KitchenCrafter::LayoutContract.default_pick_tolerances,
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
          'origin_mm' => [0, 0], 'direction' => [1, 0],
          'room_facing_normal' => [0, -1],
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 3200,
          'origin_mm' => [3200, -2200], 'direction' => [-1, 0],
          'room_facing_normal' => [0, 1],
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    )
    doc = Planner.generate(request)
    settings = { LB::ADICT_ROLE => 'root', LB::RECIPE_ATTRIBUTE => JSON.generate(doc) }
    payload = LB.edit_payload(settings)

    assert_equal 'galley', payload['shape']
    assert_in_delta 3600.0, payload['run_length'], 0.001
    assert_in_delta 3200.0, payload['leg_b_length'], 0.001
  end
  # --- live-position sync (moved cabinets become the layout) ---------------

  LiveRoot = Struct.new(:definition)

  class LiveEntities
    def initialize(instances)
      @instances = instances
    end

    def each(&block)
      @instances.each(&block)
    end
  end

  LiveDefinition = Struct.new(:entities)

  def live_root_for(built_root)
    LiveRoot.new(LiveDefinition.new(LiveEntities.new(built_root.entities.instances)))
  end

  def swappable_base_pair(doc)
    index = {}
    doc['modules'].each { |m| index[m['id']] = m }
    ids = doc['runs'][0]['levels']['base']['module_ids_start_to_end']
    position = (0...(ids.length - 1)).detect do |i|
      a = index[ids[i]]
      b = index[ids[i + 1]]
      next false unless [a, b].all? { |m| m['kind'] != 'corner' && m['level'] == 'base' }

      trial = JSON.parse(JSON.generate(doc))
      order = trial['runs'][0]['levels']['base']['module_ids_start_to_end']
      order[i], order[i + 1] = order[i + 1], order[i]
      begin
        KitchenCrafter::LayoutRecipe.parse(trial)
        true
      rescue StandardError
        false
      end
    end
    raise 'The test recipe needs two adjacent ordinary base cabinets.' unless position
    [ids, position]
  end

  def test_cabinets_swapped_with_move_tool_are_adopted_before_a_rebuild
    doc = recipe
    ids, position = swappable_base_pair(doc)
    moved = JSON.parse(JSON.generate(doc))
    moved_ids = moved['runs'][0]['levels']['base']['module_ids_start_to_end']
    moved_ids[position], moved_ids[position + 1] = moved_ids[position + 1], moved_ids[position]
    live, = run_build(moved)

    stored = JSON.parse(JSON.generate(doc))
    result = LB.sync_module_order_from_instances(live_root_for(live), stored)

    assert result[:changed], 'the live left-to-right order must replace the stored one'
    assert_equal moved_ids, stored['runs'][0]['levels']['base']['module_ids_start_to_end']
    refute_equal ids, moved_ids
    assert_empty result[:drifted], 'a clean swap is fully representable'
  end

  def test_unmoved_kitchen_is_left_untouched
    doc = recipe
    built, = run_build(doc)
    stored = JSON.parse(JSON.generate(doc))

    result = LB.sync_module_order_from_instances(live_root_for(built), stored)

    refute result[:changed]
    assert_empty result[:drifted]
    assert_equal doc['runs'], stored['runs']
  end

  def base_ids_of(doc)
    doc['runs'][0]['levels']['base']['module_ids_start_to_end']
  end

  def with_base_order(doc, ids)
    copy = JSON.parse(JSON.generate(doc))
    copy['runs'][0]['levels']['base']['module_ids_start_to_end'] = ids.dup
    copy
  end

  def module_of(doc, id)
    doc['modules'].detect { |entry| entry['id'] == id }
  end

  def cabinet_instances(built)
    found = {}
    built.entities.instances.each do |instance|
      id = instance.get_attribute(Builder::ADICT, LB::MODULE_ID_ATTRIBUTE)
      next if id.nil? || LB.live_worktop_piece?(instance)

      found[id] ||= instance
    end
    found
  end

  # SketchUp's Move tool: stand the run-A cabinets in `order`, end to end from
  # the run origin, each nudged along the run by `nudge` (mm) and pulled off
  # the wall line by `pull` (mm).
  def move_cabinets(built, doc, order, nudge = {}, pull = {})
    by_id = cabinet_instances(built)
    cursor = 0.0
    order.each do |id|
      instance = by_id[id]
      origin = instance.transformation.origin.to_a
      moved = Geom::Transformation.axes(
        [(cursor + (nudge[id] || 0.0)) * Builder::MM,
         origin[1] + ((pull[id] || 0.0) * Builder::MM), origin[2]],
        instance.transformation.xaxis, instance.transformation.yaxis,
        instance.transformation.zaxis
      )
      instance.instance_variable_set(:@transformation, moved)
      cursor += Float(module_of(doc, id)['width_mm'])
    end
  end

  def adopted_hand_order(built, doc)
    live, sync = LB.live_ordered_recipe(live_root_for(built), doc)
    [Planner.adopt_live_order(doc, live), sync]
  end

  # Every base cabinet of run A stands exactly on its lineup slot.
  def assert_cabinets_on_lineup(built, doc)
    by_id = cabinet_instances(built)
    cursor = 0.0
    base_ids_of(doc).each do |id|
      left = by_id[id].transformation.origin.to_a[0].to_f / Builder::MM
      assert_in_delta cursor, left, 0.001, "#{id} must stand on its slot, not at a kept offset"
      cursor += Float(module_of(doc, id)['width_mm'])
    end
  end

  def worktop_profiles_for(doc)
    profiles = []
    Builder.stub(:add_definition, ->(_m, name) { FakeDefinition.new(name) }) do
      Builder.stub(:build, ->(_m, spec, _s, _o, _opts) { FakeDefinition.new(spec[:name]) }) do
        Builder.stub(:build_countertop,
                     lambda { |_m, _e, _width, _depth, _height, cutouts, _flag, _thick|
                       profiles.concat(Array(cutouts))
                     }) do
          Builder.stub(:tag_opencutlist_materials, ->(_r) { nil }) do
            refute_nil LB.build(FakeModel.new, doc)
          end
        end
      end
    end
    profiles
  end

  # Reported case: cabinets are rearranged by hand so the sink stands straight
  # beside the hob, then Continuous worktop is switched on. The old rebuild
  # kept the stored order and re-offset each cabinet, so the worktop, its
  # cut-outs, and every later edit disagreed with the cabinets. The hand order
  # is now the layout — waived exactly like Switch With Right Cabinet — and
  # cabinets and worktop are built from that one lineup.
  def test_native_blind_corner_cannot_be_reordered_into_the_base_run
    sets = KitchenCrafter::KitchenSets
    doc = sets.recipe(sets.catalog.find { |item| item['shape'] == 'l' }['draft'])
    built, = run_build(doc)
    ids = base_ids_of(doc)
    assert_equal 'blind_corner', module_of(doc, ids.first)['kind']
    move_cabinets(built, doc, [ids[1], ids[2], ids[0]] + ids.drop(3))
    adopted, = adopted_hand_order(built, doc)
    assert_equal ids.first, base_ids_of(adopted).first
  end

  def test_a_sink_moved_beside_the_hob_becomes_the_layout_and_the_worktop_follows
    doc = seamless_doc(false)
    ids = base_ids_of(doc)
    # tall fridge, sink, storage, oven + hob, storage
    assert_equal %w[refrigeration sink storage oven storage],
                 ids.map { |id| module_of(doc, id)['kind'] }
    built, = run_build(doc)
    live_ids = [ids[0], ids[1], ids[3], ids[4], ids[2]]
    move_cabinets(built, doc, live_ids)

    adopted, sync = adopted_hand_order(built, doc)

    assert sync[:changed]
    assert_equal live_ids, base_ids_of(adopted), 'the original lineup must be forgotten'
    assert_equal true,
                 adopted['runs'][0][KitchenCrafter::LayoutContract::SINK_COOKING_SEPARATOR_WAIVER_KEY]
    adopted['build_settings']['seamless_worktop'] = true
    toggled = KitchenCrafter::LayoutRecipe.parse(adopted)
    rebuilt, = run_build(toggled)
    assert_cabinets_on_lineup(rebuilt, toggled)
    hob = worktop_profiles_for(toggled).detect do |profile|
      profile['width'] == 592.0 && profile['depth'] == 520.0
    end
    # The slab starts after the 600 mm fridge; the moved oven stands at 1200.
    assert_in_delta 604.0, hob['x'], 0.001, 'the hob opening must follow the moved oven'

    again, resync = adopted_hand_order(rebuilt, toggled)
    refute resync[:changed], 'the next edit starts from the adopted lineup'
    assert_equal live_ids, base_ids_of(again)
  end

  # A hand order the recipe cannot hold as it stands is re-planned, never
  # thrown away: a tall unit moved to the other end takes its wall-band
  # reservation with it.
  def test_a_tall_unit_moved_to_the_other_end_replans_the_wall_band
    doc = recipe
    ids = base_ids_of(doc)
    assert_equal 'tall', module_of(doc, ids[0])['level']
    built, = run_build(doc)
    live_ids = ids[1..-1] + [ids[0]]
    move_cabinets(built, doc, live_ids)

    live, = LB.live_ordered_recipe(live_root_for(built), doc)
    assert_equal live_ids, base_ids_of(live)
    assert_raises(ArgumentError) { KitchenCrafter::LayoutRecipe.parse(live) }
    adopted = Planner.adopt_live_order(doc, live)

    assert_equal live_ids, base_ids_of(adopted)
    tall_start = 3000.0 - Float(module_of(doc, ids[0])['width_mm'])
    adopted['runs'][0]['levels']['wall']['spans_mm'].each do |span|
      assert_operator span[1], :<=, tall_start + 0.001, 'no wall cabinet may hang over the tall unit'
    end
    rebuilt, = run_build(adopted)
    assert_cabinets_on_lineup(rebuilt, adopted)
  end

  # Move-tool placement is never exact. The rebuild snaps every cabinet onto
  # the adopted lineup instead of carrying the hand offsets into the new
  # kitchen, where they collided with cabinets whose slots had moved.
  def test_sloppy_hand_placement_is_rebuilt_exactly_on_the_lineup
    doc = recipe
    ids = base_ids_of(doc)
    built, = run_build(doc)
    live_ids = [ids[0], ids[1], ids[3], ids[4], ids[2]]
    move_cabinets(built, doc, live_ids, { ids[3] => 14.0, ids[4] => -22.0, ids[2] => 9.0 },
                  ids[4] => -60.0)

    adopted, sync = adopted_hand_order(built, doc)

    assert_equal live_ids, base_ids_of(adopted)
    assert_equal [ids[4]], sync[:drifted], 'only the pulled-out cabinet is off the line'
    refute LB.respond_to?(:reapply_manual_deltas),
           'a rebuild must never re-offset cabinets away from the recipe'
    rebuilt, = run_build(adopted)
    assert_cabinets_on_lineup(rebuilt, adopted)
  end

  # An open gap has no cabinet to drag. Moving a cabinet into the gap's slot
  # must hand the gap the slot the cabinet left, not snap the cabinet back.
  def test_a_cabinet_dragged_into_an_open_gap_swaps_places_with_the_gap
    doc = seamless_doc(true)
    ids = base_ids_of(doc)
    gap = module_of(doc, ids[4])
    gap.merge!('kind' => 'filler', 'front' => 'open', 'drawers' => 0, 'shelves' => 0)
    gap.delete('rows')
    gap.delete('drawer_profile')
    doc = KitchenCrafter::LayoutRecipe.normalize(doc)
    live_ids = [ids[0], ids[1], ids[2], ids[4], ids[3]]
    live, = run_build(with_base_order(doc, live_ids))

    adopted, sync = adopted_hand_order(live, doc)

    assert_equal live_ids, base_ids_of(adopted)
    assert_empty sync[:drifted]
  end

  def test_a_hand_order_no_replan_can_hold_is_refused
    doc = recipe
    live = JSON.parse(JSON.generate(doc))
    base_ids_of(live)[0] = 'missing'

    error = assert_raises(ArgumentError) { Planner.adopt_live_order(doc, live) }

    assert_match(/missing/, error.message)
  end

  def test_reading_the_live_order_leaves_the_stored_recipe_untouched
    doc = recipe
    ids = base_ids_of(doc).dup
    built, = run_build(doc)
    move_cabinets(built, doc, [ids[0], ids[1], ids[3], ids[4], ids[2]])

    LB.live_ordered_recipe(live_root_for(built), doc)

    assert_equal ids, base_ids_of(doc)
  end

  def test_a_cabinet_pulled_off_the_layout_line_is_reported_as_drift
    doc = recipe
    built, = run_build(doc)
    ids = doc['runs'][0]['levels']['base']['module_ids_start_to_end']
    target = built.entities.instances.detect do |instance|
      instance.get_attribute(Builder::ADICT, LB::MODULE_ID_ATTRIBUTE) == ids[1]
    end
    origin = target.transformation.origin.to_a
    pulled = [origin[0], origin[1] + (80.0 * Builder::MM), origin[2]]
    target.instance_variable_set(:@transformation, Geom::Transformation.new(pulled))
    stored = JSON.parse(JSON.generate(doc))

    result = LB.sync_module_order_from_instances(live_root_for(built), stored)

    assert_includes result[:drifted], ids[1].to_s
    refute result[:changed]
  end
end

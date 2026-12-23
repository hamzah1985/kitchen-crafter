require 'minitest/autorun'
require 'minitest/mock'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'

# OpenCutList compatibility contract for the part factory.
#
# OpenCutList lists a board when a COMPONENT has non-flat descendant face
# bounds, and it aggregates quantity per component DEFINITION. KCS additionally
# keeps ordinary manufactured boards manifold. These properties are invisible
# in a screenshot and cost nothing to break, so they are pinned here.
class PartComponentsTest < Minitest::Test
  Builder = KitchenCrafter::Builder

  # --- Minimal SketchUp doubles -------------------------------------------
  Normal = Struct.new(:x, :y, :z)

  class FakeFace < Sketchup::Face
    attr_reader :points, :pushpull_distance

    def initialize(points)
      @points = points
    end

    def normal
      Normal.new(0.0, 0.0, 1.0)
    end

    def pushpull(distance)
      @pushpull_distance = distance
    end

    def reverse!
      self
    end
  end

  Point = Struct.new(:x, :y, :z)
  Bounds = Struct.new(:center)

  class FakeEdgeFace < Sketchup::Face
    attr_accessor :material

    def initialize(x, y, z, normal)
      @bounds = Bounds.new(Point.new(x, y, z))
      @normal = normal
    end

    attr_reader :bounds, :normal
  end

  class FakeEntities
    attr_reader :faces, :instances

    def initialize
      @faces = []
      @instances = []
    end

    def add_face(*points)
      face = FakeFace.new(points)
      @faces << face
      face
    end

    def add_instance(definition, transformation)
      FakeInstance.new(definition, transformation).tap { |i| @instances << i }
    end

    def grep(klass)
      to_a.select { |e| e.is_a?(klass) }
    end

    def to_a
      @faces + @instances
    end

    # The door builder translates the complete moving half after assembling
    # its nested leaf/hardware instances. These tests only need the translation
    # case, so compose origins the same way SketchUp does for that operation.
    def transform_entities(transformation, entities)
      delta = transformation.origin
      delta = delta.to_a if delta.respond_to?(:to_a)
      entities.each do |entity|
        next unless entity.respond_to?(:transformation) && entity.respond_to?(:transform!)

        origin = entity.transformation.origin
        origin = origin.to_a if origin.respond_to?(:to_a)
        entity.transform!(Geom::Transformation.translation([
                                                               origin[0] + delta[0],
                                                               origin[1] + delta[1],
                                                               origin[2] + delta[2]
                                                             ]))
      end
    end
  end

  # Lightweight nested containers for inspecting decorative purchased-product
  # geometry calls without pretending those details are OpenCutList parts.
  class FakeVisualEntities
    attr_reader :groups

    def initialize
      @groups = []
    end

    def add_group
      group = FakeVisualGroup.new
      @groups << group
      group
    end
  end

  class FakeVisualGroup
    attr_accessor :name, :material
    attr_reader :entities

    def initialize
      @entities = FakeVisualEntities.new
    end
  end

  class FakeDefinition
    attr_reader :name, :entities, :instances

    def initialize(name)
      @name = name
      @entities = FakeEntities.new
      @instances = []
      @attributes = {}
    end

    def bounds
      @entities.faces.flat_map(&:points).each_with_object(Geom::BoundingBox.new) do |pt, box|
        box.add(pt)
      end
    end

    def valid?
      true
    end

    def get_attribute(dict, key, default = nil)
      @attributes.fetch([dict, key], default)
    end

    def set_attribute(dict, key, value)
      @attributes[[dict, key]] = value
    end

    def delete_attribute(dict, key)
      @attributes.delete([dict, key])
    end

    def attribute_dictionary(dict)
      values = {}
      @attributes.each_pair do |(dictionary, key), value|
        values[key] = value if dictionary == dict
      end
      values.empty? ? nil : values
    end
  end

  def test_neutral_drawer_door_blind_stamp_purges_legacy_identity_and_pins_shelf
    profile = Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE
    hostile = {
      category: 'Wall', front: :door, blind_profile: profile,
      width: 900, height: 900, depth: 500, drawers: 6, shelves: 4,
      shelf_width: 600, shelf_depth: 300
    }
    Builder::BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each_with_index do |key, index|
      hostile[index.even? ? key : key.to_sym] = "identity #{index}"
    end
    normalized = Builder.normalize_base_blind_drawer_door_spec(hostile)

    assert_equal ['Base', :blind, 1275.0, 880.0, 675.0, 1229.0, 575.0],
                 normalized.values_at(:category, :front, :width, :height,
                                      :depth, :shelf_width, :shelf_depth)
    Builder::BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each do |key|
      refute normalized.key?(key)
      refute normalized.key?(key.to_sym)
    end

    definition = FakeDefinition.new('Neutral blind corner')
    Builder::BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each do |key|
      definition.set_attribute(Builder::ADICT, key, 'current identity')
      definition.set_attribute(Builder::LEGACY_ADICT, key, 'legacy identity')
    end
    Builder.stamp(definition, hostile, 'smooth', drawers: 8, shelves: 6)

    Builder::BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each do |key|
      assert_nil definition.get_attribute(Builder::ADICT, key), key
      assert_nil definition.get_attribute(Builder::LEGACY_ADICT, key),
                 "legacy #{key}"
    end
    assert_equal 1229.0,
                 definition.get_attribute(Builder::ADICT, 'shelf_width_mm')
    assert_equal 575.0,
                 definition.get_attribute(Builder::ADICT, 'shelf_depth_mm')
    settings = Builder.settings_of(definition)
    assert_equal [1275.0, 880.0, 675.0, 1229.0, 575.0],
                 settings.values_at('width', 'height', 'depth',
                                    'shelf_width_mm', 'shelf_depth_mm')
  end

  class FakeInstance < Sketchup::ComponentInstance
    attr_reader :definition, :transformation
    attr_accessor :name, :material

    def initialize(definition, transformation)
      @definition = definition
      @transformation = transformation
      @attributes = {}
      definition.instances << self
    end

    # A board with geometry is a solid; an empty definition is not.
    def manifold?
      !@definition.entities.faces.empty?
    end

    # Fork this instance onto its own copy of the definition, as SketchUp does.
    def make_unique
      return self if @definition.instances.length <= 1

      @definition.instances.delete(self)
      forked = FakeDefinition.new("#{@definition.name}#1")
      @definition.entities.faces.each { |face| forked.entities.faces << face }
      @definition = forked
      forked.instances << self
      self
    end

    def definition=(definition)
      @definition.instances.delete(self)
      @definition = definition
      definition.instances << self
      definition
    end

    def get_attribute(dict, key, default = nil)
      @attributes.fetch([dict, key], default)
    end

    def set_attribute(dict, key, value)
      @attributes[[dict, key]] = value
    end

    def transform!(transformation)
      @transformation = transformation
      self
    end
  end

  class FakeLegacyGroup < Sketchup::Group
    attr_reader :definition

    def initialize(definition)
      @definition = definition
      definition.instances << self
    end

    def make_unique
      return self if @definition.instances.length <= 1

      @definition.instances.delete(self)
      @definition = FakeDefinition.new("#{@definition.name}#group1")
      @definition.instances << self
      self
    end
  end

  class FakeDefinitions
    def initialize
      @by_name = {}
    end

    def add(name)
      @by_name[name] = FakeDefinition.new(name)
    end

    def [](name)
      @by_name[name]
    end

    def remove(definition)
      @by_name.delete(definition.name)
    end

    def count
      @by_name.size
    end

    def each(&block)
      @by_name.values.each(&block)
    end

    def names
      @by_name.keys
    end
  end

  FakeModel = Struct.new(:definitions)

  def setup
    @model = FakeModel.new(FakeDefinitions.new)
    @entities = FakeEntities.new
    Builder.instance_variable_set(:@build_model, @model)
    Builder.instance_variable_set(:@construction_opts, Builder::CONSTRUCTION_DEFAULTS)
    # unique_name keeps a session-wide counter; reset it so definition names are
    # deterministic per test.
    Builder.instance_variable_set(:@definition_name_counters, nil)
    Builder.instance_variable_set(:@part_cache_model, nil)
    Builder.instance_variable_set(:@part_definitions, nil)
    Builder.instance_variable_set(:@part_finish_cache_token, nil)
    Builder.instance_variable_set(:@part_finish_all_panels, nil)
  end

  def teardown
    Builder.instance_variable_set(:@build_model, nil)
    Builder.instance_variable_set(:@construction_opts, nil)
    Builder.instance_variable_set(:@part_cache_model, nil)
    Builder.instance_variable_set(:@part_definitions, nil)
    Builder.instance_variable_set(:@part_finish_cache_token, nil)
    Builder.instance_variable_set(:@part_finish_all_panels, nil)
  end

  # --- The contract --------------------------------------------------------

  def test_hide_interior_strips_appliance_interiors_too
    # Regression: the integrated fridge kept its compartments under
    # "Hide interior parts" because STRIP_NAMES only knew the plain-cabinet
    # part names. Every interior assembly a NON-fixed product builds has to be
    # listed, or it survives the strip.
    strip = Builder::STRIP_NAMES

    [
      '210 L Refrigerator Compartment',
      '79 L Three-Drawer Freezer Compartment',
      'Refrigerator Liner',
      'Glass Shelf',
      'Freezer Drawer',
      'Adjustable Upper and Foldable Lower Racks',
      'Dual Spray Arms, Filter and Salt Reservoir'
    ].each { |name| assert_includes strip, name }

    # ...and never anything visible from outside the closed cabinet.
    [
      '540 x 545 x 1850 mm Insulated Appliance Shell',
      'Stainless Steel Wash Tub',
      'Integrated Fridge Plinth Ventilation Grille',
      'Appliance Frame'
    ].each do |name|
      refute_includes strip, name, "#{name} is visible from outside; it must not be stripped"
    end
  end

  def test_every_stripped_name_is_a_real_group_name_in_the_builder
    # A typo in STRIP_NAMES fails silently -- the part simply never disappears.
    source = File.read(File.expand_path('../kitchen_crafter/builder.rb', __dir__), encoding: 'UTF-8')
    dynamic = [Builder::PANTRY_PULLOUT_HARDWARE_NAME]
    Builder::STRIP_NAMES.each do |name|
      next if dynamic.include?(name)

      assert_includes source, "'#{name}'",
                      "STRIP_NAMES lists #{name.inspect} but nothing builds a group with that name"
    end
  end

  def test_dishwasher_product_and_opening_envelopes_are_exact_and_brand_neutral
    attrs = Builder.built_in_dishwasher_598_attributes

    assert_equal [598.0, 550.0, 815.0],
                 [attrs['overall_width_mm'], attrs['overall_depth_mm'],
                  attrs['overall_height_mm']]
    assert_equal [600.0, 580.0, 820.0],
                 [attrs['opening_width_mm'], attrs['opening_depth_mm'],
                  attrs['opening_height_mm']]
    assert_equal [15, 6, 12, 49, 1760],
                 [attrs['place_settings'], attrs['program_count'],
                  attrs['water_l_per_cycle'], attrs['sound_level_dba'],
                  attrs['rated_power_w']]
    assert_equal 2, attrs['basket_count']
    assert attrs['adjustable_upper_basket']
    assert attrs['foldable_lower_rack']
    assert_empty attrs.keys.grep(/manufacturer|sku|article|gtin|source|url/i)
  end

  def test_exterior_wall_hood_is_an_exact_brand_neutral_fixed_product
    attrs = Builder.wall_mounted_hood_598_attributes

    assert Builder.fixed_product_front?(Builder::WALL_MOUNTED_HOOD_598_FRONT)
    assert_equal [600.0, 598.0, 471.0, 630.0, 995.0, 715.0],
                 [attrs['wall_hood_planning_slot_width_mm'],
                  attrs['wall_hood_overall_width_mm'],
                  attrs['wall_hood_overall_depth_mm'],
                  attrs['wall_hood_exhaust_height_min_mm'],
                  attrs['wall_hood_overall_height_max_mm'],
                  attrs['wall_hood_recirculation_height_min_mm']]
    assert_equal [167.0, 169.0, 150.0, '120,125,150'],
                 [attrs['wall_hood_chimney_width_mm'],
                  attrs['wall_hood_chimney_depth_mm'],
                  attrs['wall_hood_outlet_diameter_mm'],
                  attrs['wall_hood_supported_duct_diameters_mm']]
    assert_equal [3, 110, 118, 2, 4, 1090.0],
                 [attrs['wall_hood_speed_count'],
                  attrs['wall_hood_motor_power_w'],
                  attrs['wall_hood_total_power_w'],
                  attrs['wall_hood_light_count'],
                  attrs['wall_hood_light_watts_each'],
                  attrs['wall_hood_power_cord_length_mm']]
    assert_equal [400, 66, 190, 71, 500, 650],
                 [attrs['wall_hood_exhaust_airflow_max_m3h'],
                  attrs['wall_hood_exhaust_noise_max_dba'],
                  attrs['wall_hood_recirculation_airflow_max_m3h'],
                  attrs['wall_hood_recirculation_noise_max_dba'],
                  attrs['wall_hood_min_clearance_electric_hob_mm'],
                  attrs['wall_hood_min_clearance_gas_hob_mm']]
    assert_equal [6.4, 9.0, 8.2, true],
                 [attrs['wall_hood_technical_net_weight_kg'],
                  attrs['wall_hood_catalog_listed_weight_kg'],
                  attrs['wall_hood_package_weight_kg'],
                  attrs['wall_hood_weight_sources_disagree']]
    assert_empty attrs.keys.grep(
      /manufacturer|brand|sku|article|gtin|source_url|product_url/i
    )
    identity = [Builder::WALL_MOUNTED_HOOD_598_MODEL,
                Builder::WALL_MOUNTED_HOOD_598_NAME,
                attrs.values].flatten.join(' ')
    refute_match(/\b(?:ikea|rytmisk|50508954)\b/i, identity)
  end

  def test_exterior_wall_hood_normalization_and_metadata_lifecycle_are_fixed
    normalized = Builder.normalize_fixed_product_spec(
      category: 'Base', width: 800, height: 900, depth: 619,
      front: Builder::WALL_MOUNTED_HOOD_598_FRONT.to_sym,
      drawers: 4, shelves: 3, wall: false
    )

    assert_equal ['Wall', 600.0, 630.0, 471.0, true, 0, 0],
                 [normalized[:category], normalized[:width],
                  normalized[:height], normalized[:depth],
                  normalized[:wall], normalized[:drawers],
                  normalized[:shelves]]
    assert_equal Builder.wall_mounted_hood_598_geometry_signature,
                 Builder.wall_mounted_hood_598_geometry_signature

    definition = FakeDefinition.new('Edited wall appliance')
    Builder.stamp(
      definition, normalized, 'shaker', drawers: 9, shelves: 8,
      countertop: true, sink: true
    )
    assert_equal 0, definition.get_attribute(Builder::ADICT, 'drawers')
    assert_equal 0, definition.get_attribute(Builder::ADICT, 'shelves')
    assert_equal false,
                 definition.get_attribute(Builder::ADICT, 'countertop')
    assert_equal false, definition.get_attribute(Builder::ADICT, 'sink')
    Builder.stamp_wall_mounted_hood_598(definition)
    assert_equal Builder::WALL_MOUNTED_HOOD_598_MODEL,
                 definition.get_attribute(
                   Builder::ADICT, 'wall_hood_product_model'
                 )
    assert_equal true,
                 definition.get_attribute(
                   Builder::ADICT, 'wall_hood_fixed_dimensions'
                 )
    Builder.clear_wall_mounted_hood_598_attributes(definition)
    Builder.wall_mounted_hood_598_attributes.each_key do |key|
      assert_nil definition.get_attribute(Builder::ADICT, key),
                 "#{key} remained after changing product family"
    end
  end

  def test_dishwasher_host_fit_preserves_the_published_opening
    standard = Builder.built_in_dishwasher_host_fit(600, 619, 880, 19)
    minimum = Builder.built_in_dishwasher_host_fit(600, 599, 820, 19)

    assert standard[:fits], standard[:reason]
    assert minimum[:fits], minimum[:reason]
    assert_equal [600.0, 580.0, 820.0],
                 [minimum[:opening_width], minimum[:opening_depth],
                  minimum[:opening_height]]
    refute Builder.built_in_dishwasher_host_fit(800, 619, 880, 19)[:fits]
    refute Builder.built_in_dishwasher_host_fit(600, 598, 880, 19)[:fits]
    refute Builder.built_in_dishwasher_host_fit(600, 619, 819, 19)[:fits]
    assert_raises(ArgumentError) do
      Builder.validate_built_in_dishwasher_host!(600, 598, 880, 19)
    end
  end

  def test_under_counter_fridge_product_and_host_envelopes_are_exact
    attrs = Builder.under_counter_fridge_attributes

    assert_equal [595.0, 615.0, 870.0],
                 [attrs['overall_width_mm'], attrs['overall_depth_mm'],
                  attrs['overall_height_mm']]
    assert_equal 570.0, attrs['cabinet_depth_excluding_handle_mm']
    assert_equal 45.0, attrs['handle_projection_mm']
    assert_equal [820.0, 890.0],
                 [attrs['height_adjustment_min_mm'],
                  attrs['height_adjustment_max_mm']]
    assert_equal [600.0, 580.0, 820.0],
                 [attrs['opening_width_mm'], attrs['opening_depth_mm'],
                  attrs['opening_height_mm']]
    assert_equal 125, attrs['capacity_l']
    assert_equal 3, attrs['shelf_count']
    assert_equal 'empty', attrs['presentation_contents']
    assert_match(/Triple UV-protected smoked toughened glass/,
                 attrs['door_glazing'])
    assert_empty attrs.keys.grep(/manufacturer|brand|sku|article|gtin|source|url/i)

    fit = Builder.under_counter_fridge_host_fit(600, 599, 820, 19)
    assert fit[:fits], fit[:reason]
    assert_equal 820.0, fit[:installed_height]
    assert_equal 870.0,
                 Builder.under_counter_fridge_host_fit(600, 619, 880, 19)[:installed_height]
    refute Builder.under_counter_fridge_host_fit(599, 619, 820, 19)[:fits]
    refute Builder.under_counter_fridge_host_fit(600, 598, 820, 19)[:fits]
    refute Builder.under_counter_fridge_host_fit(600, 619, 819, 19)[:fits]

    normalized = Builder.normalize_fixed_product_spec(
      category: 'Base', width: 450, height: 800, depth: 300,
      front: Builder::UNDER_COUNTER_FRIDGE_FRONT.to_sym,
      drawers: 4, shelves: 3, wall: false
    )
    assert_equal ['Base', 600.0, 820.0, 599.0, 0, 0],
                 [normalized[:category], normalized[:width],
                  normalized[:height], normalized[:depth],
                  normalized[:drawers], normalized[:shelves]]

    right = Builder.under_counter_fridge_layout(880, 'right')
    left = Builder.under_counter_fridge_layout(900, 'left')
    assert_equal ['right', 595.0, 43.0, 870.0, 3],
                 [right[:hinge], right[:hinge_x], right[:handle_x],
                  right[:installed_height], right[:shelf_zs].length]
    assert_equal ['left', 0.0, 552.0, 890.0, 3],
                 [left[:hinge], left[:hinge_x], left[:handle_x],
                  left[:installed_height], left[:shelf_zs].length]
  end

  def test_under_counter_fridge_host_and_product_metadata_use_separate_namespaces
    product_definition = FakeDefinition.new('Bar fridge product')

    Builder.stamp_under_counter_fridge_product(product_definition)
    assert_equal Builder::UNDER_COUNTER_FRIDGE_MODEL,
                 product_definition.get_attribute(Builder::ADICT, 'product_model')
    assert_equal true,
                 product_definition.get_attribute(Builder::ADICT, 'fixed_dimensions')

    host_definition = FakeDefinition.new('Bar fridge host')
    Builder.stamp_under_counter_fridge_module(host_definition)
    assert_equal Builder::UNDER_COUNTER_FRIDGE_MODEL,
                 host_definition.get_attribute(
                   Builder::ADICT, 'fridge_product_model'
                 )
    assert_nil host_definition.get_attribute(Builder::ADICT, 'fixed_dimensions')

    Builder.clear_under_counter_fridge_product_attributes(product_definition)
    Builder.under_counter_fridge_attributes.each_key do |key|
      assert_nil product_definition.get_attribute(Builder::ADICT, key),
                 "#{key} remained after product metadata was cleared"
    end
    Builder.clear_under_counter_fridge_module_attributes(host_definition)
    Builder.under_counter_fridge_attributes.each_key do |key|
      assert_nil host_definition.get_attribute(Builder::ADICT, "fridge_#{key}"),
                 "fridge_#{key} remained after changing the module family"
    end
  end

  def test_waste_sorting_products_keep_exact_brand_neutral_envelopes
    pullout = Builder.waste_sorting_product_attributes(
      Builder::PULLOUT_WASTE_SORTING_600_FRONT
    )
    under_sink = Builder.waste_sorting_product_attributes(
      Builder::UNDER_SINK_WASTE_SORTING_600_FRONT
    )

    assert_equal [547.0, 447.0, 326.0, 40, 4],
                 [pullout['overall_width_mm'], pullout['overall_depth_mm'],
                  pullout['overall_height_mm'], pullout['capacity_l'],
                  pullout['bin_count']]
    assert_equal [265.0, 450.0, 326.0, 20, 2, 100.0],
                 [under_sink['overall_width_mm'],
                  under_sink['overall_depth_mm'],
                  under_sink['overall_height_mm'], under_sink['capacity_l'],
                  under_sink['bin_count'],
                  under_sink['rear_service_clearance_mm']]
    [pullout, under_sink].each do |attrs|
      assert_equal [263.0, 212.0, 201.0, 147.0, 10],
                   [attrs['bin_top_width_mm'], attrs['bin_top_depth_mm'],
                    attrs['bin_bottom_width_mm'],
                    attrs['bin_bottom_depth_mm'], attrs['bin_capacity_l']]
      assert attrs['removable_lids']
      assert attrs['folding_handles']
      assert attrs['organic_bin_ventilated']
      assert_empty attrs.keys.grep(
        /manufacturer|brand|sku|article|gtin|source|url/i
      )
    end
  end

  def test_waste_sorting_bins_have_real_gaps_inside_fixed_product_envelopes
    products = [
      [Builder::PULLOUT_WASTE_SORTING_600_FRONT, 547.0, 447.0, 4,
       7.0, 23.0 / 3.0],
      [Builder::UNDER_SINK_WASTE_SORTING_600_FRONT, 265.0, 450.0, 2,
       1.0, 26.0 / 3.0]
    ]

    products.each do |front, width, depth, count, gap_x, gap_y|
      attrs = Builder.waste_sorting_product_attributes(front)
      positions = Builder.waste_sorting_bin_positions(width, depth, count)

      assert_equal [width, depth, 326.0],
                   [attrs['overall_width_mm'], attrs['overall_depth_mm'],
                    attrs['overall_height_mm']]
      assert_equal count, positions.length
      positions.each do |position|
        assert_in_delta gap_x, position[:gap_x], 0.001
        assert_in_delta gap_y, position[:gap_y], 0.001
        assert_operator position[:x], :>, 0.0
        assert_operator position[:y], :>, 0.0
        assert_operator position[:x] + Builder::WASTE_SORTING_BIN_10L_TOP_W,
                        :<, width
        assert_operator position[:y] + Builder::WASTE_SORTING_BIN_10L_TOP_D,
                        :<, depth
      end

      positions.combination(2) do |left, right|
        separated_x = left[:x] + Builder::WASTE_SORTING_BIN_10L_TOP_W <
                      right[:x] ||
                      right[:x] + Builder::WASTE_SORTING_BIN_10L_TOP_W <
                      left[:x]
        separated_y = left[:y] + Builder::WASTE_SORTING_BIN_10L_TOP_D <
                      right[:y] ||
                      right[:y] + Builder::WASTE_SORTING_BIN_10L_TOP_D <
                      left[:y]
        assert separated_x || separated_y,
               "#{front} has touching or overlapping bin top faces"
      end
    end
  end

  def test_waste_sorting_bin_layers_have_non_coplanar_vertical_strata
    layout = Builder::WASTE_SORTING_BIN_VERTICAL_LAYOUT
    body_top = layout[:body_z] + layout[:body_height]
    rim_top = layout[:rim_z] + layout[:rim_height]
    lid_top = layout[:lid_z] + layout[:lid_height]
    marker_top = layout[:detail_z] + layout[:marker_height]
    handle_top = layout[:detail_z] + layout[:handle_height]

    assert_equal 0.0, layout[:body_z]
    assert_operator layout[:rim_z], :>, body_top
    assert_operator layout[:lid_z], :>, rim_top
    assert_operator layout[:detail_z], :>, lid_top
    assert_operator marker_top, :<=, Builder::WASTE_SORTING_BIN_10L_H
    assert_in_delta Builder::WASTE_SORTING_BIN_10L_H, handle_top, 0.001
  end

  def test_waste_sorting_carrier_is_skeletal_and_uses_revised_cache_schema
    assert_equal 2, Builder::WASTE_SORTING_GEOMETRY_REVISION
    product_source = builder_method_source('build_waste_sorting_product')
    assert_includes product_source, 'WASTE_SORTING_GEOMETRY_REVISION'

    [Builder::PULLOUT_WASTE_SORTING_600_FRONT,
     Builder::UNDER_SINK_WASTE_SORTING_600_FRONT].each do |front|
      attrs = Builder.waste_sorting_product_attributes(front)
      capture = capture_waste_sorting_geometry(front)
      width = attrs['overall_width_mm']
      depth = attrs['overall_depth_mm']
      frame_boxes = capture[:boxes].select do |box|
        box[:entities].equal?(capture[:frame].entities)
      end
      runner_boxes = capture[:boxes].select do |box|
        box[:entities].equal?(capture[:runners].entities)
      end

      assert_equal 5, frame_boxes.length
      refute frame_boxes.any? { |box| box[:dx] > width / 2.0 && box[:dy] > depth / 2.0 },
             "#{front} regressed to a face-bearing full carrier plate"
      assert_equal 6, runner_boxes.length
      runner_boxes.each_slice(3) do |outer, middle, end_section|
        assert_operator middle[:z], :>, outer[:z] + outer[:dz]
        assert_operator end_section[:z], :>, middle[:z] + middle[:dz]
      end
      assert_equal attrs['bin_count'], capture[:bins].length
    end
  end

  def test_waste_sorting_mounts_clear_base_panel_and_under_sink_liner
    drawer_source = builder_method_source('add_waste_sorting_drawer')
    compact_drawer = drawer_source.gsub(/\s+/, ' ')
    assert_includes drawer_source, 'UNDER_SINK_WASTE_LINER_CLEARANCE_X'
    assert_includes drawer_source, 'UNDER_SINK_WASTE_LINER_CLEARANCE_Z'
    assert_includes drawer_source, 'WASTE_SORTING_INSTALL_CLEARANCE'
    assert_includes compact_drawer,
                    'panel_t + UNDER_SINK_WASTE_LINER_CLEARANCE_X - rv : ' \
                    '(fw - product_width) / 2.0'
    assert_includes compact_drawer,
                    'UNDER_SINK_WASTE_LINER_CLEARANCE_Z : ' \
                    'WASTE_SORTING_INSTALL_CLEARANCE) - rv'
    assert_includes compact_drawer,
                    'Geom::Transformation.translation([rv * MM, 0, ' \
                    'z0.to_f * MM])'

    liner_source = builder_method_source('build_moisture_liner').gsub(/\s+/, ' ')
    assert_includes liner_source,
                    "'Moisture Liner Sheet', pt + 3.0, front_t + 9.0, " \
                    'z0 + pt + 0.6, w - 2 * pt - 6.0, depth, 1.2'
    assert_includes liner_source,
                    'upstand_z = z0 + pt + 2.3'
    assert_includes liner_source,
                    "'Moisture Liner Upstand L', pt + 3.0, front_t + 9.0, " \
                    'upstand_z, 5.0, depth, 18.0'

    reveal = Builder.reveal
    panel = Builder.panel_t
    leg = Builder::LEG_H.to_f
    front_width = 600.0 - 2.0 * reveal

    pullout_local_x = (front_width - Builder::WASTE_SORTING_40L_WIDTH) / 2.0
    pullout_absolute_x = reveal + pullout_local_x
    pullout_absolute_z = leg + reveal + panel +
                         Builder::WASTE_SORTING_INSTALL_CLEARANCE - reveal
    assert_in_delta 8.5, pullout_absolute_x - panel, 0.001
    assert_in_delta Builder::WASTE_SORTING_INSTALL_CLEARANCE,
                    pullout_absolute_z - (leg + panel), 0.001

    under_sink_local_x = panel +
                         Builder::UNDER_SINK_WASTE_LINER_CLEARANCE_X - reveal
    under_sink_absolute_x = reveal + under_sink_local_x
    liner_upstand_right = panel + 8.0
    assert_in_delta 1.0, under_sink_absolute_x - liner_upstand_right, 0.001

    under_sink_absolute_z = leg + reveal + panel +
                            Builder::UNDER_SINK_WASTE_LINER_CLEARANCE_Z - reveal
    liner_sheet_top = leg + panel + 0.6 + 1.2
    assert_operator under_sink_absolute_z, :>, liner_sheet_top
    assert_in_delta 1.2, under_sink_absolute_z - liner_sheet_top, 0.001
  end

  def test_40_litre_waste_sorter_rejects_side_thickness_without_clearance
    limit = Builder.waste_sorting_host_fit(
      Builder::PULLOUT_WASTE_SORTING_600_FRONT,
      600, 597, 650, 19, 16, 80, 25.5
    )
    too_thick = Builder.waste_sorting_host_fit(
      Builder::PULLOUT_WASTE_SORTING_600_FRONT,
      600, 597, 650, 19, 16, 80, 25.6
    )

    assert limit[:fits], limit[:reason]
    assert_in_delta 1.0, limit[:side_clearance], 0.001
    refute too_thick[:fits]
    assert_in_delta 0.9, too_thick[:side_clearance], 0.001
    assert_match(/at least 1 mm side clearance/i, too_thick[:reason])
    assert_raises(ArgumentError) do
      Builder.validate_waste_sorting_host!(
        Builder::PULLOUT_WASTE_SORTING_600_FRONT,
        600, 597, 650, 19, 16, 80, 25.6
      )
    end
  end

  def test_waste_sorting_host_fit_protects_product_and_plumbing_space
    pullout = Builder.waste_sorting_host_fit(
      Builder::PULLOUT_WASTE_SORTING_600_FRONT, 600, 597, 650, 19, 16
    )
    under_sink = Builder.waste_sorting_host_fit(
      Builder::UNDER_SINK_WASTE_SORTING_600_FRONT,
      600, 597, 710, 19, 16
    )

    assert pullout[:fits], pullout[:reason]
    assert under_sink[:fits], under_sink[:reason]
    assert_equal 103.0, pullout[:rear_clearance]
    assert_equal 100.0, under_sink[:rear_clearance]
    refute Builder.waste_sorting_host_fit(
      Builder::UNDER_SINK_WASTE_SORTING_600_FRONT,
      600, 596, 710, 19, 16
    )[:fits]
    refute Builder.waste_sorting_host_fit(
      Builder::UNDER_SINK_WASTE_SORTING_600_FRONT,
      600, 597, 709, 19, 16
    )[:fits]
    refute Builder.waste_sorting_host_fit(
      Builder::PULLOUT_WASTE_SORTING_600_FRONT,
      800, 619, 880, 19, 16
    )[:fits]
    assert_raises(ArgumentError) do
      Builder.validate_waste_sorting_host!(
        Builder::UNDER_SINK_WASTE_SORTING_600_FRONT,
        600, 596, 710, 19, 16
      )
    end
  end

  def test_waste_sorting_cabinet_is_not_one_fixed_bom_part
    [Builder::PULLOUT_WASTE_SORTING_600_FRONT,
     Builder::UNDER_SINK_WASTE_SORTING_600_FRONT].each do |front|
      refute Builder.fixed_product_front?(front),
             'the host includes manufactured fronts and carcass parts'
      definition = FakeDefinition.new("#{front} host")
      Builder.stamp_waste_sorting_module(definition, front)
      assert_equal Builder.waste_sorting_product_attributes(front)[
        'product_model'
      ], definition.get_attribute(Builder::ADICT, 'waste_product_model')
      assert_nil definition.get_attribute(Builder::ADICT, 'fixed_dimensions')
      Builder.clear_waste_sorting_module_attributes(definition)
      assert_nil definition.get_attribute(
        Builder::ADICT, 'waste_product_model'
      )
    end
  end

  def test_dishwasher_module_is_not_mistaken_for_one_fixed_bom_part
    refute Builder.fixed_product_front?(Builder::BUILT_IN_DISHWASHER_598_FRONT),
           'the host also contains manufactured furniture parts'

    definition = FakeDefinition.new('Dishwasher host')
    Builder.stamp_built_in_dishwasher_module(definition)
    assert_equal Builder::BUILT_IN_DISHWASHER_598_MODEL,
                 definition.get_attribute(Builder::ADICT,
                                          'dishwasher_product_model')
    assert_nil definition.get_attribute(Builder::ADICT, 'fixed_dimensions')
    Builder.clear_built_in_dishwasher_module_attributes(definition)
    Builder.built_in_dishwasher_598_attributes.each_key do |key|
      assert_nil definition.get_attribute(Builder::ADICT, "dishwasher_#{key}")
    end
  end

  def test_gas_hobs_are_fixed_purchased_products_with_neutral_identity
    compact = Builder.cooktop_product(Builder::GAS_HOB_600_FRONT)
    wide = Builder.cooktop_product(Builder::GAS_HOB_780_FRONT)

    [compact, wide].each do |product|
      assert Builder.fixed_product_front?(product[:front])
      assert_equal 'LPG', product[:fuel]
      assert_equal 3, product[:burner_count]
      assert_empty product.keys.grep(/manufacturer|brand|sku|article|source|url/i)
    end

    compact_spec = Builder.normalize_fixed_product_spec(
      category: 'Tall', width: 300, height: 2280, depth: 389,
      front: Builder::GAS_HOB_600_FRONT.to_sym, drawers: 5, wall: true
    )
    wide_spec = Builder.normalize_fixed_product_spec(
      category: 'Base', width: 1200, height: 880, depth: 750,
      front: Builder::GAS_HOB_780_FRONT.to_sym, drawers: 4, wall: true
    )

    assert_equal ['Accessories', 600.0, 520.0, 63.0, false, 0],
                 [compact_spec[:category], compact_spec[:width],
                  compact_spec[:height], compact_spec[:depth],
                  compact_spec[:wall], compact_spec[:drawers]]
    assert_equal ['Accessories', 780.0, 460.0, 155.0, false, 0],
                 [wide_spec[:category], wide_spec[:width], wide_spec[:height],
                  wide_spec[:depth], wide_spec[:wall], wide_spec[:drawers]]
  end

  def test_integrated_hood_products_keep_the_appliance_envelope_separate_from_hosts
    standalone = Builder.integrated_hood_product(Builder::INTEGRATED_HOOD_STANDALONE_FRONT)
    low = Builder.integrated_hood_product(Builder::INTEGRATED_HOOD_LOW_FRONT)
    high = Builder.integrated_hood_product(Builder::INTEGRATED_HOOD_HIGH_FRONT)

    assert_nil standalone[:article_number],
               'a third-party article number must not ship in the product table'
    assert_nil standalone[:source_url],
               'a third-party product URL must not ship in the product table'
    assert_equal [599.0, 358.0, 245.0],
                 [standalone[:width], standalone[:depth], standalone[:height]]
    assert_equal 563.0, standalone[:body_width]
    assert_equal [150.0, 120.0, [120.0, 125.0, 150.0]],
                 [standalone[:outlet_diameter], standalone[:duct_min_diameter],
                  standalone[:supported_duct_diameters]]
    assert_equal [508.0, 242.5, 8.0],
                 [standalone[:filter_width], standalone[:filter_depth],
                  standalone[:filter_thickness]]
    assert_equal [2, 200.0, 3.0],
                 [standalone[:led_count], standalone[:led_length],
                  standalone[:led_watts_each]]
    assert_equal [35.0, 15.0, 200.0],
                 [standalone[:control_diameter], standalone[:control_projection],
                  standalone[:top_service_opening]]
    assert_equal [600.0, 400.0, 389.0],
                 [low[:host_width], low[:host_height], low[:host_depth]]
    assert_equal [600.0, 600.0, 389.0],
                 [high[:host_width], high[:host_height], high[:host_depth]]
    assert_equal [standalone[:width], standalone[:depth], standalone[:height]],
                 [low[:width], low[:depth], low[:height]]
    assert_equal [low[:width], low[:depth], low[:height]],
                 [high[:width], high[:depth], high[:height]]
  end

  def test_integrated_hood_host_specs_normalize_to_style_driven_wall_families
    low = Builder.normalize_fixed_product_spec(
      category: 'Wall', width: 800, height: 900, depth: 420,
      front: Builder::INTEGRATED_HOOD_LOW_FRONT.to_sym, drawers: 3
    )
    high = Builder.normalize_fixed_product_spec(
      category: 'Wall', width: 800, height: 900, depth: 420,
      front: Builder::INTEGRATED_HOOD_HIGH_FRONT.to_sym, drawers: 3
    )

    assert_equal ['Wall', 600.0, 400.0, 389.0, true, 0],
                 [low[:category], low[:width], low[:height], low[:depth],
                  low[:wall], low[:drawers]]
    assert_equal ['Wall', 600.0, 600.0, 389.0, true, 0],
                 [high[:category], high[:width], high[:height], high[:depth],
                  high[:wall], high[:drawers]]
  end

  def test_combi_microwave_dimensions_and_visible_product_details_are_fixed
    attrs = Builder.built_in_combi_microwave_595_attributes

    assert Builder.fixed_product_front?(Builder::COMBI_MICROWAVE_595_FRONT)
    assert_equal [595.0, 568.0, 455.0],
                 [attrs['overall_width_mm'], attrs['overall_depth_mm'],
                  attrs['overall_height_mm']]
    assert_equal [560.0, 548.0, 445.0, 20.0],
                 [attrs['concealed_body_width_mm'],
                  attrs['concealed_body_depth_mm'],
                  attrs['concealed_body_height_mm'], attrs['front_pack_mm']]
    assert_equal [420.0, 420.0, 250.0, 44],
                 [attrs['modeled_cavity_width_mm'],
                  attrs['modeled_cavity_depth_mm'],
                  attrs['modeled_cavity_height_mm'], attrs['capacity_l']]
    assert_equal [110.0, 458.0, 39.0, 607.0],
                 [attrs['control_fascia_height_mm'], attrs['handle_width_mm'],
                  attrs['handle_projection_mm'],
                  attrs['closed_depth_including_handle_mm']]
    assert_equal [360.0, 3, 1, 1, 2],
                 [attrs['modeled_turntable_diameter_mm'],
                  attrs['modeled_door_glass_layers'],
                  attrs['included_enamel_turntable_count'],
                  attrs['included_glass_tray_count'],
                  attrs['included_wire_rack_count']]
    assert_equal [560.0, 568.0, 550.0, 450.0, 445.0],
                 [attrs['niche_width_min_mm'], attrs['niche_width_max_mm'],
                  attrs['niche_depth_min_mm'], attrs['niche_height_mm'],
                  attrs['linked_reference_drawing_niche_height_mm']]
    %w[manufacturer product_line article_number retailer_sku product_url
       manufacturer_catalog_url].each do |key|
      refute attrs.key?(key), "third-party identity leaked as #{key}"
    end
    assert_equal [2, 6, 13, 5, 3300, 900, 1750],
                 [attrs['control_knob_count'], attrs['control_button_count'],
                  attrs['automatic_programs'], attrs['microwave_power_levels'],
                  attrs['electrical_connection_rating_w'],
                  attrs['microwave_output_w'], attrs['grill_input_w']]
    assert_empty attrs.keys & Builder::COMBI_MICROWAVE_595_LEGACY_ATTRIBUTE_KEYS
  end

  def test_integrated_hood_body_fits_the_standard_host_and_aliases_share_geometry
    standalone = Builder.integrated_hood_product(Builder::INTEGRATED_HOOD_STANDALONE_FRONT)
    low = Builder.integrated_hood_product(Builder::INTEGRATED_HOOD_LOW_FRONT)
    high = Builder.integrated_hood_product(Builder::INTEGRATED_HOOD_HIGH_FRONT)

    fit = Builder.integrated_hood_host_fit(low, 600.0, 370.0, 400.0)
    assert fit[:fits], fit[:reason]
    minimum_fit = Builder.integrated_hood_host_fit(low, 600.0, 370.0, 260.0)
    assert minimum_fit[:fits], minimum_fit[:reason]
    assert_in_delta 564.0, fit[:cavity_width], 0.001
    assert_in_delta 0.5, (fit[:cavity_width] - low[:body_width]) / 2.0, 0.001

    place = Builder.integrated_hood_placement(low, 600.0, 370.0)
    assert_equal [0.5, 19.0, -12.0], [place[:x], place[:y], place[:z]]
    assert_equal [18.5, 35.0, 0.0],
                 [place[:body_x], place[:body_y], place[:body_z]]
    assert_in_delta 581.5, place[:body_x] + place[:body_width], 0.001

    opening = Builder.integrated_hood_service_opening(low, 600.0, 370.0)
    assert_equal({ x: 200.0, y: 189.0, width: 200.0, depth: 200.0 }, opening)
    path = Builder.integrated_hood_service_path(low, 600.0, 370.0)
    assert path[:fits], 'the complete Ø150 outlet must sit inside the 200 mm rear notch'
    assert_equal({ x0: 225.0, x1: 375.0, y0: 203.0, y1: 353.0 }, path[:outlet])
    assert_equal({ x: 200.0, y: 168.0, width: 200.0, depth: 200.0 },
                 path[:shelf_opening])

    # A deeper eligible host rear-anchors both appliance and opening instead of
    # leaving the outlet under the uncut middle of its top panel.
    deep_place = Builder.integrated_hood_placement(low, 600.0, 431.0)
    assert_equal [0.5, 80.0, -12.0],
                 [deep_place[:x], deep_place[:y], deep_place[:z]]
    deep_path = Builder.integrated_hood_service_path(low, 600.0, 431.0)
    assert deep_path[:fits]
    assert_equal({ x: 200.0, y: 250.0, width: 200.0, depth: 200.0 },
                 deep_path[:opening])
    assert_equal({ x: 200.0, y: 229.0, width: 200.0, depth: 200.0 },
                 deep_path[:shelf_opening])
    assert_equal({ x0: 225.0, x1: 375.0, y0: 264.0, y1: 414.0 },
                 deep_path[:outlet])

    assert_equal Builder.integrated_hood_geometry_signature(standalone),
                 Builder.integrated_hood_geometry_signature(low)
    assert_equal Builder.integrated_hood_geometry_signature(low),
                 Builder.integrated_hood_geometry_signature(high)
  end

  def test_integrated_hood_host_fit_rejects_each_invalid_envelope
    product = Builder.integrated_hood_product(Builder::INTEGRATED_HOOD_LOW_FRONT)

    assert Builder.integrated_hood_host_fit(product, 599.6, 370.0, 400.0)[:fits],
           'the shared 0.5 mm nominal-width tolerance must accept rounded input'
    refute Builder.integrated_hood_host_fit(product, 599.4, 370.0, 400.0)[:fits]
    refute Builder.integrated_hood_host_fit(product, 599.0, 370.0, 400.0)[:fits]
    wide = Builder.integrated_hood_host_fit(product, 800.0, 370.0, 400.0)
    refute wide[:fits], 'a wider cabinet needs real adapter rails, which KCS does not model'
    assert_match(/exact 600 mm cabinet width/, wide[:reason])
    refute Builder.integrated_hood_host_fit(product, 600.0, 351.0, 400.0)[:fits]
    refute Builder.integrated_hood_host_fit(product, 600.0, 370.0, 200.0)[:fits]
    error = assert_raises(ArgumentError) do
      Builder.validate_integrated_hood_host!(product, 600.0, 351.0, 400.0)
    end
    assert_match(/389 mm cabinet depth/, error.message)

    error = assert_raises(ArgumentError) do
      Builder.validate_integrated_hood_host!(product, 800.0, 370.0, 400.0)
    end
    assert_match(/exact 600 mm cabinet width/, error.message)
  end

  def test_a_board_is_a_component_instance_not_a_group
    panel = Builder.add_panel(@entities, 'Left Side', 0, 19, 80, 18, 560, 720)

    assert_kind_of Sketchup::ComponentInstance, panel
    refute_kind_of Sketchup::Group, panel
    assert_equal 1, @entities.instances.length
  end

  # The single most fragile property: geometry built at absolute coordinates
  # inside the definition can never be shared, which pins every OpenCutList
  # quantity at 1.
  def test_geometry_sits_at_the_definition_origin_and_the_instance_carries_position
    panel = Builder.add_panel(@entities, 'Bottom', 18, 19, 80, 564, 560, 18)

    face = panel.definition.entities.faces.first
    assert_equal [0.0, 0.0, 0.0], face.points.first.map(&:to_f)
    assert_in_delta 564 * Builder::MM, face.points.max_by { |p| p[0] }[0], 1e-9
    assert_in_delta 560 * Builder::MM, face.points.max_by { |p| p[1] }[1], 1e-9
    assert_in_delta 18 * Builder::MM, face.pushpull_distance, 1e-9

    assert_equal [18 * Builder::MM, 19 * Builder::MM, 80 * Builder::MM],
                 panel.transformation.origin
  end

  def test_builtin_side_kick_transition_meets_the_front_kick_board
    captured = nil
    part_entities = Object.new
    part_entities.define_singleton_method(:add_face) do |*points|
      captured = points.length == 1 && points.first.is_a?(Array) ?
                 points.first : points
      FakeFace.new(points)
    end

    shaped_part = proc do |*_args, &block|
      block.call(part_entities)
      :side_panel
    end
    no_edge_band = proc { |_panel, *_args| nil }

    Builder.stub(:add_shaped_part, shaped_part) do
      Builder.stub(:add_panel_edge_band, no_edge_band) do
        Builder.build_side_to_floor(
          @entities, 'Left Side', 0, 21.0, 80.0, 800.0, 644.0
        )
      end
    end

    ys = captured.map { |point| point.y.to_f / Builder::MM }
    kick_local_y = Builder::PLINTH_SET + Builder::PLINTH_T - 21.0
    assert_includes ys, 0.0
    assert_includes ys, kick_local_y
    assert_includes ys, 644.0
    # The instance translation restores the cabinet datum: the side foot begins
    # exactly where the 55 mm recessed, 18 mm thick Kick Front ends.
    assert_in_delta 73.0, 21.0 + kick_local_y, 0.001
    refute_includes ys, Builder::PLINTH_SET + Builder::PLINTH_T
  end

  def test_identical_boards_share_one_definition
    left  = Builder.add_panel(@entities, 'Left Side',  0,   19, 80, 18, 560, 720)
    right = Builder.add_panel(@entities, 'Right Side', 582, 19, 80, 18, 560, 720)
    # Same family, same size, different position → one definition, two instances.
    twin  = Builder.add_panel(@entities, 'Left Side',  600, 19, 80, 18, 560, 720)

    assert_same left.definition, twin.definition
    assert_equal 2, left.definition.instances.length
    # A differently NAMED board is a different part even at the same size.
    refute_same left.definition, right.definition
  end

  # "Shelf 1/2/3" are one board cut three times. If the ordinal reaches the
  # definition name, OpenCutList reports three rows of qty 1 instead of qty 3.
  def test_ordinals_are_stripped_from_the_definition_but_kept_on_the_instance
    shelves = (1..3).map do |i|
      Builder.add_panel(@entities, "Shelf #{i}", 18, 44, 100 * i, 564, 500, 18)
    end

    assert_equal 1, shelves.map { |s| s.definition.object_id }.uniq.length
    assert_equal 3, shelves.first.definition.instances.length
    assert_equal %w[Shelf\ 1 Shelf\ 2 Shelf\ 3], shelves.map(&:name)
    refute_match(/\d\z/, Builder.part_family('Shelf 3'))
  end

  def test_different_sizes_get_different_definitions
    a = Builder.add_panel(@entities, 'Shelf 1', 18, 44, 200, 564, 500, 18)
    b = Builder.add_panel(@entities, 'Shelf 2', 18, 44, 400, 364, 500, 18)

    refute_same a.definition, b.definition
    assert_equal 2, @model.definitions.count
  end

  # OpenCutList shows the definition name as the part name, so it has to be
  # readable rather than unique_name's "Left Side 2", "Left Side 3".
  def test_definition_names_carry_the_cut_size_longest_dimension_first
    panel = Builder.add_panel(@entities, 'Left Side', 0, 19, 80, 18, 560, 720)

    assert_equal 'Left Side 720x560x18', panel.definition.name
  end

  def test_every_part_definition_is_verified_solid
    panel = Builder.add_panel(@entities, 'Back', 18, 560, 98, 564, 16, 684)

    assert_equal true, panel.definition.get_attribute(Builder::ADICT, 'ocl_part')
    assert_equal true, panel.definition.get_attribute(Builder::ADICT, 'part')
  end

  def test_degenerate_boards_are_dropped_rather_than_cached_as_phantom_parts
    assert_nil Builder.add_panel(@entities, 'Sliver', 0, 0, 0, 0, 560, 720)
    assert_nil Builder.add_panel(@entities, 'Sliver', 0, 0, 0, 18, -1, 720)

    assert_equal 0, @model.definitions.count
    assert_empty @entities.instances
  end

  def test_the_cut_size_is_still_recorded_on_the_instance_for_the_plugins_own_schedules
    panel = Builder.add_panel(@entities, 'Top', 18, 19, 764, 564, 560, 18)

    assert_equal 564.0, panel.get_attribute(Builder::ADICT, 'part_width')
    assert_equal 560.0, panel.get_attribute(Builder::ADICT, 'part_depth')
    assert_equal 18.0,  panel.get_attribute(Builder::ADICT, 'part_height')
    assert_equal 'confirmat', panel.get_attribute(Builder::ADICT, 'joinery')
  end

  # A definition created inside an aborted preview operation can answer valid?
  # while no longer being registered on the model. Reusing it would attach the
  # cabinet to a dead definition.
  def test_a_tombstoned_cached_definition_is_not_reused
    first = Builder.add_panel(@entities, 'Left Side', 0, 19, 80, 18, 560, 720)
    @model.definitions.remove(first.definition)   # simulate the aborted operation

    second = Builder.add_panel(@entities, 'Left Side', 0, 19, 80, 18, 560, 720)

    refute_same first.definition, second.definition
    assert_same second.definition, @model.definitions[second.definition.name]
  end

  def test_the_cache_does_not_leak_definitions_across_models
    first = Builder.add_panel(@entities, 'Left Side', 0, 19, 80, 18, 560, 720)

    other_model = FakeModel.new(FakeDefinitions.new)
    Builder.instance_variable_set(:@build_model, other_model)
    second = Builder.add_panel(FakeEntities.new, 'Left Side', 0, 19, 80, 18, 560, 720)

    refute_same first.definition, second.definition
    assert_equal 1, other_model.definitions.count
  end

  def test_definition_cache_rehydrates_from_the_saved_model
    first = Builder.add_panel(@entities, 'Left Side', 0, 19, 80, 18, 560, 720)
    refute_nil first.definition.get_attribute(Builder::ADICT,
                                              Builder::PART_CACHE_ATTRIBUTE)

    # Simulate restarting the extension while the SKP and its definitions stay
    # open. The next part must resolve to the saved definition, not a duplicate.
    Builder.instance_variable_set(:@part_cache_model, nil)
    Builder.instance_variable_set(:@part_definitions, nil)
    second = Builder.add_panel(FakeEntities.new, 'Left Side',
                               600, 19, 80, 18, 560, 720)

    assert_same first.definition, second.definition
    assert_equal 1, @model.definitions.count
  end

  def test_permanently_edited_cache_master_loses_its_saved_cache_key
    panel = Builder.add_panel(@entities, 'Countertop', 0, 0, 0, 600, 620, 20)

    Builder.release_shared_part(panel)

    assert_nil panel.definition.get_attribute(Builder::ADICT,
                                              Builder::PART_CACHE_ATTRIBUTE)
  end

  def test_containers_and_boards_are_both_found_by_name_walks
    board = Builder.add_panel(@entities, 'Plinth Front', 0, 55, 0, 600, 18, 80)

    found = Builder.sub_parts(@entities.to_a)
    assert_includes found, board
  end

  # --- Shaped parts (profiled fronts, notched sides, worktops) -------------

  def test_a_shaped_part_is_a_component_built_by_its_block
    leaf = Builder.add_shaped_part(@entities, 'Leaf', [:smooth, 'top', 0.0, 400, 720],
                                   [720, 400, 19]) do |ents|
      Builder.add_box(ents, 0, 0, 0, 400, 19, 720)
    end

    assert_kind_of Sketchup::ComponentInstance, leaf
    assert_equal 'Leaf', leaf.name
    assert_equal 'Leaf 720x400x19', leaf.definition.name
    refute_empty leaf.definition.entities.faces
  end

  def test_island_countertop_keeps_waterfalls_in_one_manufactured_part
    entities = FakeEntities.new
    material = Object.new

    Builder.stub(:material, material) do
      countertop = Builder.build_island_countertop(
        @model, entities, 2400, 900, 0, [], 32,
        island_waterfall: 'both', island_waterfall_height: 880
      )

      assert_equal 'Island Countertop', countertop.name
      assert_equal true,
                   countertop.get_attribute(Builder::ADICT, 'island_countertop')
      assert_equal 32.0,
                   countertop.get_attribute(Builder::ADICT, 'island_worktop_thickness')
      assert_equal 2400.0,
                   countertop.get_attribute(Builder::ADICT, 'island_countertop_width')
      assert_equal 900.0,
                   countertop.get_attribute(Builder::ADICT, 'island_countertop_depth')
      assert_equal 2,
                   countertop.get_attribute(Builder::ADICT, 'island_waterfall_side_count')
      assert_equal 1,
                   countertop.get_attribute(Builder::ADICT, 'island_waterfall_piece_count')
      assert_equal 880.0,
                   countertop.get_attribute(Builder::ADICT, 'island_waterfall_height')
      assert_equal 912.0,
                   countertop.get_attribute(Builder::ADICT, 'island_countertop_overall_height')
      assert_equal 1, entities.instances.length
      refute(entities.instances.any? { |instance|
        instance.name.to_s.start_with?('Island Waterfall')
      })

      z_values = countertop.definition.entities.faces.flat_map do |face|
        points = face.points.flatten
        if points.all? { |point| point.is_a?(Numeric) }
          points.each_slice(3).map { |_x, _y, z| z }
        else
          points.select { |point| point.respond_to?(:z) }.map(&:z)
        end
      end
      assert_in_delta(-880 * Builder::MM, z_values.min, 1.0e-9)
      assert_operator z_values.max, :>=, 32 * Builder::MM

      faces = countertop.definition.entities.faces.map { |face| face.points.flatten }
      top = faces.select { |points| points.all? { |point| (point.z - 32 * Builder::MM).abs < 1.0e-9 } }
      assert_equal 1, top.length
      assert_operator top.first.map(&:y).min, :>, 0
      assert_in_delta 0.0, faces.flatten.map(&:y).min, 1.0e-9
      assert_equal 3, faces.count { |points| points.all? { |point| point.z <= 1.0e-9 } &&
                                   points.map(&:z).uniq.length == 1 }
      edge_counts = Hash.new(0)
      faces.each do |points|
        keys = points.map { |point| [point.x, point.y, point.z].map { |n| n.round(8) } }
        keys.each_with_index do |key, index|
          edge_counts[[key, keys[(index + 1) % keys.length]].sort] += 1
        end
      end
      assert_equal [2], edge_counts.values.uniq
    end
  end

  def test_waterfall_edge_profiles_produce_distinct_geometry
    Builder.stub(:material, Object.new) do
      counts = %w[bevel ogee].map do |profile|
        Builder.instance_variable_set(:@construction_opts,
                                      Builder.normalize_construction_opts(countertop_profile: profile))
        counter = Builder.build_island_countertop(
          @model, FakeEntities.new, 2400, 900, 0, [], 20,
          island_waterfall: 'both', island_waterfall_height: 880
        )
        counter.definition.entities.faces.size
      end
      assert_operator counts.last, :>, counts.first
    end
  end

  def test_island_waterfall_geometry_isolated_from_plain_countertop_cache
    entities = FakeEntities.new
    material = Object.new

    Builder.stub(:material, material) do
      with_waterfall = Builder.build_island_countertop(
        @model, entities, 1200, 900, 0, [], 20,
        island_waterfall: 'left', island_waterfall_height: 880
      )
      without_waterfall = Builder.build_island_countertop(
        @model, entities, 1200, 900, 0, [], 20,
        island_waterfall: 'none', island_waterfall_height: 880
      )

      refute_same with_waterfall.definition, without_waterfall.definition
      assert_equal 1,
                   with_waterfall.get_attribute(Builder::ADICT,
                                                'island_waterfall_piece_count')
      assert_equal 0,
                   without_waterfall.get_attribute(Builder::ADICT,
                                                   'island_waterfall_piece_count')
    end
  end

  def test_countertop_definition_is_local_and_reused_across_installation_heights
    material = Object.new
    low = nil
    high = nil

    Builder.stub(:material, material) do
      low = Builder.build_countertop(@model, @entities, 600, 560, 720, [], false, 20)
      high = Builder.build_countertop(@model, @entities, 600, 560, 900, [], false, 20)
    end

    assert_same low.definition, high.definition
    assert_equal 2, low.definition.instances.length
    assert_equal [0.0, 0.0, 720 * Builder::MM], low.transformation.origin
    assert_equal [0.0, 0.0, 900 * Builder::MM], high.transformation.origin

    z_values = low.definition.entities.faces.flat_map do |face|
      face.points.flatten.map(&:z)
    end
    assert_in_delta 0.0, z_values.min, 1.0e-9
    assert_in_delta 20 * Builder::MM, z_values.max, 1.0e-9
  end

  def test_fitted_corner_scribe_matches_every_supported_front_profile_vertex
    takeoff = 669.0
    clearance = 50.0
    body_depth = takeoff - clearance

    %w[square half_bullnose bullnose bevel ogee].each do |profile|
      opts = Builder.normalize_construction_opts(
        countertop_profile: profile, countertop_thickness: 20.0,
        edge_radius: 0.8, detail_quality: 'standard'
      )
      Builder.instance_variable_set(:@construction_opts, opts)
      cross = Builder.fitted_countertop_front_profile(profile, 0.0, 20.0)
      offsets = Builder.countertop_corner_join_offsets(cross)
      bridge = Builder.fitted_worktop_corner_bridge_width(clearance, 20.0, opts)

      assert_operator bridge, :>, 0.0, profile
      assert_operator bridge, :<, clearance, profile
      cross.each_with_index do |(front_y, _z), index|
        neighbour_boundary = takeoff - bridge + offsets[index]
        owner_boundary = body_depth - front_y.to_f
        assert_in_delta owner_boundary, neighbour_boundary, 0.001,
                        "#{profile} profile vertex #{index} must neither gap nor overlap"
      end
    end
  end

  def test_a_buried_countertop_end_is_a_profile_scribe_not_a_rectangular_face
    material = Object.new
    worktop = nil
    Builder.stub(:material, material) do
      worktop = Builder.build_countertop(
        @model, @entities, 600, 560, 880, [], false, 20, [:start]
      )
    end

    refute_nil worktop
    back_y = (Builder::FRONT_T + 560.0) * Builder::MM
    endpoint_faces = worktop.definition.entities.faces.select do |face|
      points = face.points.flatten
      next false unless points.any? { |point| (point.y.to_f - back_y).abs < 1.0e-8 }
      next false unless points.any? { |point| point.y.to_f < 0.0 }

      xs = points.map { |point| point.x.to_f }
      xs.max <= 20.0 * Builder::MM && xs.max - xs.min > 0.01 * Builder::MM
    end

    assert_operator endpoint_faces.length, :>, 1,
                    'the joined end must follow the rounded section in multiple faces'
    x_values = endpoint_faces.flat_map { |face| face.points.flatten.map(&:x) }
    assert_in_delta 0.0, x_values.min, 1.0e-9
    assert_operator x_values.max, :>, 5.0 * Builder::MM,
                    'the scribe must retreat where the bullnose projects forward'
    assert_operator x_values.max, :<, Builder::CTOP_OH_F * Builder::MM
  end

  def test_shaped_parts_with_the_same_signature_share_a_definition
    a = shaped_leaf(400, 720)
    b = shaped_leaf(400, 720)
    c = shaped_leaf(500, 720)

    assert_same a.definition, b.definition
    assert_equal 2, a.definition.instances.length
    refute_same a.definition, c.definition
  end

  # The construction option set is folded into the key automatically, so a
  # changed panel thickness or reveal cannot silently reuse the old geometry.
  def test_changing_construction_options_forces_a_fresh_definition
    before = shaped_leaf(400, 720)

    Builder.instance_variable_set(:@construction_opts,
                                  Builder::CONSTRUCTION_DEFAULTS.merge(front_thickness: 22.0))
    after = shaped_leaf(400, 720)

    refute_same before.definition, after.definition
  end

  def test_a_shaped_part_whose_block_builds_nothing_is_dropped
    part = Builder.add_shaped_part(@entities, 'Leaf', [:empty], [10, 10, 10]) { |_ents| nil }

    assert_nil part
    assert_equal 0, @model.definitions.count
    assert_empty @entities.instances
  end

  # A door leaf, a corner leaf and a drawer front that come out geometrically
  # identical must land on one definition — and therefore one cut-list row.
  def test_identical_fronts_from_different_builders_share_a_signature
    door  = Builder.front_signature('smooth', :top, 0.0, 400, 720)
    corner = Builder.front_signature('smooth', :top, 0.0, 400, 720)
    right_hung = Builder.front_signature('smooth', :top, -400.0, 400, 720)

    assert_equal door, corner
    assert_equal door, right_hung
  end

  def test_left_and_right_door_leaves_share_local_geometry_and_keep_their_hand
    hardware = Builder.normalize_hardware_opts(handle_style: 'none')
    front_material = Object.new
    left = nil
    right = nil

    Builder.stub(:add_hinges, ->(*_args) { nil }) do
      left = Builder.add_door(
        @model, @entities, 100, 0, 400, 720, :left, :top,
        'smooth', front_material, 0.0, hardware
      )
      right = Builder.add_door(
        @model, @entities, 900, 0, 400, 720, :right, :top,
        'smooth', front_material, 0.0, hardware
      )
    end

    left_leaf = left.definition.entities.instances.find { |part| part.name == 'Leaf' }
    right_leaf = right.definition.entities.instances.find { |part| part.name == 'Leaf' }
    assert_same left_leaf.definition, right_leaf.definition

    face = left_leaf.definition.entities.faces.first
    local_xs = face.points.map { |point| point[0] / Builder::MM }
    assert_equal [0.0, 400.0], [local_xs.min, local_xs.max]
    assert_in_delta 0.0, left_leaf.transformation.origin[0], 1.0e-9
    assert_in_delta(-400 * Builder::MM,
                    right_leaf.transformation.origin[0], 1.0e-9)

    left_span = installed_x_span(left, left_leaf, local_xs)
    right_span = installed_x_span(right, right_leaf, local_xs)
    assert_equal [100.0, 500.0], left_span
    assert_equal [500.0, 900.0], right_span
  end

  # --- Sharing vs painting -------------------------------------------------

  FakeMaterial = Struct.new(:name, :texture)

  # Face materials live in the DEFINITION, so a textured board has to be forked
  # before painting: its UVs are positioned from the instance's world transform.
  def test_a_textured_finish_forks_a_shared_board_before_painting_it
    first = Builder.add_panel(@entities, 'Left Side', 0, 19, 80, 18, 560, 720)
    second = Builder.add_panel(@entities, 'Left Side', 600, 19, 80, 18, 560, 720)
    assert_same first.definition, second.definition

    Builder.isolate_shared_part(second, FakeMaterial.new('Oak', :texture_object))

    refute_same first.definition, second.definition
  end

  # Re-applying the SAME plain colour paints every copy identically, so forking
  # would spend the cut-list quantity to preserve a difference nobody can see.
  def test_repainting_the_same_plain_colour_leaves_a_shared_board_shared
    white = FakeMaterial.new('White', nil)
    first = Builder.add_panel(@entities, 'Left Side', 0, 19, 80, 18, 560, 720)
    second = Builder.add_panel(@entities, 'Left Side', 600, 19, 80, 18, 560, 720)
    first.definition.set_attribute(Builder::ADICT, 'painted_with', 'White')

    Builder.isolate_shared_part(second, white)

    assert_same first.definition, second.definition
  end

  # Regression: face materials live in the DEFINITION, so painting a second
  # cabinet a different colour through a shared board would repaint the first.
  def test_a_different_plain_colour_still_forks_a_shared_board
    first = Builder.add_panel(@entities, 'Leaf', 0, 0, 0, 400, 19, 720)
    second = Builder.add_panel(@entities, 'Leaf', 400, 0, 0, 400, 19, 720)
    first.definition.set_attribute(Builder::ADICT, 'painted_with', 'White')

    Builder.isolate_shared_part(second, FakeMaterial.new('Forest Green', nil))

    refute_same first.definition, second.definition
  end

  # Two selected cabinets recolored together must share the one new finish
  # definition while unselected copies remain on the old finish definition.
  # The face-finish pass is included because it used to fork the consolidated
  # definition again immediately after isolate_shared_part reused it.
  def test_plain_colour_batch_reuses_one_fork_for_all_selected_boards
    first = Builder.add_panel(@entities, 'Leaf', 0, 0, 0, 400, 19, 720)
    second = Builder.add_panel(@entities, 'Leaf', 400, 0, 0, 400, 19, 720)
    unselected = Builder.add_panel(@entities, 'Leaf', 800, 0, 0, 400, 19, 720)
    original = first.definition
    green = FakeMaterial.new('Forest Green', nil)

    Builder.with_finish_isolation_batch do
      first = Builder.isolate_shared_part(first, green)
      first = Builder.isolate_for_face_finish(first, green)
      Builder.record_painted_with(first, green, true)
      second = Builder.isolate_shared_part(second, green)
      second = Builder.isolate_for_face_finish(second, green)
    end

    assert_same first.definition, second.definition
    refute_same original, first.definition
    assert_same original, unselected.definition
    assert_equal 2, first.definition.instances.length
    assert_equal 1, original.instances.length
  end

  # Regression: an unshared board is still the cache's master. Editing it in
  # place would hand the edit to every cabinet built afterwards — the sink hole
  # that turns up in the next worktop.
  def test_editing_an_unshared_board_retires_it_from_the_cache
    first = Builder.add_panel(@entities, 'Countertop', 0, 0, 900, 600, 620, 20)
    assert_equal 1, first.definition.instances.length

    Builder.release_shared_part(first)
    later = Builder.add_panel(@entities, 'Countertop', 0, 0, 900, 600, 620, 20)

    refute_same first.definition, later.definition
  end

  # ...but when the edit DID fork, the cache's master was never touched, so it
  # must stay available and keep aggregating.
  def test_editing_a_shared_board_keeps_the_cache_master
    first = Builder.add_panel(@entities, 'Top', 18, 19, 764, 564, 560, 18)
    second = Builder.add_panel(@entities, 'Top', 618, 19, 764, 564, 560, 18)
    master = first.definition

    Builder.release_shared_part(second)
    later = Builder.add_panel(@entities, 'Top', 1218, 19, 764, 564, 560, 18)

    assert_same master, later.definition
  end

  # Geometry edits (a sink opening, an exposed-side face) pass no material and
  # must always isolate — those genuinely differ per cabinet.
  def test_geometry_edits_always_isolate
    first = Builder.add_panel(@entities, 'Top', 18, 19, 764, 564, 560, 18)
    second = Builder.add_panel(@entities, 'Top', 618, 19, 764, 564, 560, 18)

    Builder.isolate_shared_part(second)

    refute_same first.definition, second.definition
  end

  def test_geometry_edits_isolate_shared_legacy_groups
    definition = FakeDefinition.new('Legacy Leaf')
    first = FakeLegacyGroup.new(definition)
    second = FakeLegacyGroup.new(definition)

    Builder.release_shared_part(second)

    assert_same definition, first.definition
    refute_same first.definition, second.definition
  end

  def test_edge_band_faces_choose_the_outermost_matching_plane
    definition = FakeDefinition.new('Built-in Left Side')
    exposed = FakeEdgeFace.new(0, 19 * Builder::MM, 200, Normal.new(0, -1, 0))
    exposed_fragment = FakeEdgeFace.new(0, 19 * Builder::MM, 500, Normal.new(0, -1, 0))
    concealed_toe_return = FakeEdgeFace.new(0, 73 * Builder::MM, 40, Normal.new(0, -1, 0))
    definition.entities.faces.concat([concealed_toe_return, exposed, exposed_fragment])

    selected = Builder.edge_band_faces(definition, :front)

    assert_equal [exposed, exposed_fragment], selected
  end

  def test_finish_sensitive_fronts_use_finish_specific_cache_keys
    Builder.instance_variable_set(:@part_finish_cache_token, 'white-finish')
    first = Builder.add_panel(@entities, 'Leaf', 0, 0, 0, 400, 19, 720)
    same = Builder.add_panel(@entities, 'Leaf', 400, 0, 0, 400, 19, 720)
    Builder.instance_variable_set(:@part_finish_cache_token, 'green-finish')
    different = Builder.add_panel(@entities, 'Leaf', 800, 0, 0, 400, 19, 720)

    assert_same first.definition, same.definition
    refute_same first.definition, different.definition
    assert_equal 'white-finish',
                 first.definition.get_attribute(Builder::ADICT,
                                                Builder::PART_FINISH_CACHE_ATTRIBUTE)
  end

  def test_same_token_plain_finish_preserves_shared_quantity
    white = FakeMaterial.new('White', nil)
    opts = { ftype: 'color', fvalue: '#ffffff', panel_direction: true }
    token = Builder.finish_cache_token_for(white, opts)
    Builder.instance_variable_set(:@part_finish_cache_token, token)
    first = Builder.add_panel(@entities, 'Leaf', 0, 0, 0, 400, 19, 720)
    second = Builder.add_panel(@entities, 'Leaf', 400, 0, 0, 400, 19, 720)

    Builder.isolate_for_face_finish(first, white, opts)

    assert_same first.definition, second.definition
  end

  def test_finish_cache_key_normalizes_legacy_panel_direction_strings
    white = FakeMaterial.new('White', nil)
    string_false = Builder.finish_cache_token_for(
      white, ftype: 'color', fvalue: '#ffffff', panel_direction: 'false'
    )
    actual_false = Builder.finish_cache_token_for(
      white, ftype: 'color', fvalue: '#ffffff', panel_direction: false
    )
    string_true = Builder.finish_cache_token_for(
      white, ftype: 'color', fvalue: '#ffffff', panel_direction: 'true'
    )
    actual_true = Builder.finish_cache_token_for(
      white, ftype: 'color', fvalue: '#ffffff', panel_direction: true
    )

    assert_equal actual_false, string_false
    assert_equal actual_true, string_true
    refute_equal actual_false, actual_true
  end

  def test_finish_cache_signature_does_not_persist_an_external_texture_filename
    texture_path = File.join(Dir.tmpdir, 'kcs-external-finish.png')
    material = FakeMaterial.new('External oak', FakeTexture.new(texture_path))

    token = Builder.finish_cache_token_for(
      material, ftype: 'texture', fvalue: 'oak'
    )

    refute_includes token, texture_path
    assert_includes token, 'untrusted:'
  end

  def test_front_finish_does_not_fragment_unpainted_carcass_boards
    Builder.instance_variable_set(:@part_finish_cache_token, 'white-front')
    first = Builder.add_panel(@entities, 'Left Side', 0, 0, 0, 18, 560, 720)
    Builder.instance_variable_set(:@part_finish_cache_token, 'green-front')
    second = Builder.add_panel(@entities, 'Left Side', 600, 0, 0, 18, 560, 720)

    assert_same first.definition, second.definition
  end

  def test_full_textured_finish_separates_all_panel_cache_masters
    Builder.instance_variable_set(:@part_finish_all_panels, true)
    Builder.instance_variable_set(:@part_finish_cache_token, 'oak-a')
    first = Builder.add_panel(@entities, 'Left Side', 0, 0, 0, 18, 560, 720)
    Builder.instance_variable_set(:@part_finish_cache_token, 'oak-b')
    second = Builder.add_panel(@entities, 'Left Side', 600, 0, 0, 18, 560, 720)

    refute_same first.definition, second.definition
  end

  def test_old_geometry_only_finish_master_is_retired_before_face_paint
    first = Builder.add_panel(@entities, 'Leaf', 0, 0, 0, 400, 19, 720)
    white = FakeMaterial.new('White', nil)

    Builder.isolate_for_face_finish(first, white, ftype: 'color', fvalue: '#ffffff')
    later = Builder.add_panel(@entities, 'Leaf', 400, 0, 0, 400, 19, 720)

    refute_same first.definition, later.definition
  end

  def test_keyless_shared_finish_with_changed_options_still_forks
    first = Builder.add_panel(@entities, 'Leaf', 0, 0, 0, 400, 19, 720)
    second = Builder.add_panel(@entities, 'Leaf', 400, 0, 0, 400, 19, 720)
    definition = first.definition
    white = FakeMaterial.new('White', nil)
    old_token = Builder.finish_cache_token_for(
      white, ftype: 'color', fvalue: '#ffffff', panel_direction: true
    )
    definition.set_attribute(Builder::ADICT,
                             Builder::PART_FINISH_CACHE_ATTRIBUTE, old_token)
    definition.set_attribute(Builder::ADICT, 'painted_with', 'White')
    Builder.clear_part_cache_registration(definition)

    Builder.isolate_for_face_finish(
      second, white,
      ftype: 'color', fvalue: '#ffffff', panel_direction: false
    )

    refute_same first.definition, second.definition
  end

  def test_keyless_shared_finish_with_matching_old_token_still_forks
    white = FakeMaterial.new('White', nil)
    opts = { ftype: 'color', fvalue: '#ffffff', panel_direction: true }
    token = Builder.finish_cache_token_for(white, opts)
    Builder.instance_variable_set(:@part_finish_cache_token, token)
    first = Builder.add_panel(@entities, 'Leaf', 0, 0, 0, 400, 19, 720)
    second = Builder.add_panel(@entities, 'Leaf', 400, 0, 0, 400, 19, 720)
    definition = first.definition
    definition.set_attribute(Builder::ADICT, 'painted_with', 'White')
    Builder.clear_part_cache_registration(definition)

    Builder.isolate_for_face_finish(second, white, opts)

    refute_same first.definition, second.definition
  end

  # --- OpenCutList material typing -----------------------------------------

  class FakeTypedMaterial
    attr_reader :name
    attr_accessor :color, :alpha, :material_type
    attr_reader :texture

    def initialize(name)
      @name = name
      @attributes = {}
    end

    def texture=(value)
      @texture = if value.nil? || value.respond_to?(:filename)
                   value
                 else
                   FakeTexture.new(value.to_s)
                 end
    end

    def materialType
      return @material_type unless @material_type.nil?

      @texture ? 1 : 0
    end

    def get_attribute(dict, key, default = nil)
      @attributes.fetch([dict, key], default)
    end

    def set_attribute(dict, key, value)
      @attributes[[dict, key]] = value
    end
  end

  class FakeTexture
    attr_reader :filename
    attr_accessor :width, :height, :size

    def initialize(filename, width = 10.0, height = 20.0)
      @filename = filename
      @width = width
      @height = height
    end
  end

  class FakeMaterialCollection
    def initialize
      @materials = {}
    end

    def [](name)
      @materials[name]
    end

    def add(name)
      @materials[name] = FakeTypedMaterial.new(name)
    end
  end

  # OCL reads the part type off the MATERIAL. Without this every part reads as
  # Unknown and the user has to classify each one by hand.
  def test_boards_are_typed_sheet_good_and_hardware_is_typed_hardware
    carcass = FakeTypedMaterial.new('Cabinet Carcass')
    nickel = FakeTypedMaterial.new('Hinge Nickel')

    board = Builder.add_panel(@entities, 'Left Side', 0, 19, 80, 18, 560, 720)
    board.material = carcass
    hinge = Builder.add_hardware_part(@entities, 'Hinge', [1, 120.0]) do |ents|
      Builder.add_box(ents, 0, 0, 0, 35, 12, 12)
    end
    hinge.material = nickel

    Builder.tag_opencutlist_materials(FakeDefinition.new('Cabinet').tap do |d|
      @entities.instances.each { |i| d.entities.instances << i }
    end)

    assert_equal Builder::OCL_TYPE_SHEET_GOOD, carcass.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal Builder::OCL_TYPE_HARDWARE, nickel.get_attribute(Builder::OCL_DICT, 'type')
  end

  def test_fridge_metadata_is_removed_when_definition_changes_product
    definition = FakeDefinition.new('Edited appliance')

    Builder.stamp_freestanding_fridge_836(definition)
    assert_equal Builder::FREESTANDING_FRIDGE_836_MODEL,
                 definition.get_attribute(Builder::ADICT, 'product_model')
    refute_match(/westinghouse/i, Builder::FREESTANDING_FRIDGE_836_MODEL,
                 'the product model code must not carry a third-party brand')
    assert_equal true,
                 definition.get_attribute(Builder::ADICT, 'fixed_dimensions')
    assert_equal Builder::FREESTANDING_FRIDGE_836_GEOMETRY_REVISION,
                 definition.get_attribute(
                   Builder::ADICT, 'geometry_revision'
                 )
    assert_operator Builder::FREESTANDING_FRIDGE_836_GEOMETRY_REVISION,
                    :>=, 3
    assert_equal Builder::REFRIGERATION_GRILLE_GEOMETRY_REVISION,
                 definition.get_attribute(
                   Builder::ADICT, 'bottom_intake_geometry_revision'
                 )
    intake_layout = Builder.freestanding_refrigeration_grille_layout
    assert_equal intake_layout[:gross_free_area_cm2],
                 definition.get_attribute(
                   Builder::ADICT, 'bottom_intake_gross_free_area_cm2'
                 )
    assert_equal intake_layout[:clip_obstruction_area_cm2],
                 definition.get_attribute(
                   Builder::ADICT,
                   'bottom_intake_clip_obstruction_area_cm2'
                 )
    assert_equal intake_layout[:free_area_cm2],
                 definition.get_attribute(
                   Builder::ADICT, 'bottom_intake_free_area_cm2'
                 )

    Builder.clear_freestanding_fridge_836_attributes(definition)

    Builder.freestanding_fridge_836_attributes.each_key do |key|
      assert_nil definition.get_attribute(Builder::ADICT, key),
                 "#{key} remained after changing product family"
    end
  end

  def test_bottom_freezer_metadata_and_glass_preserve_user_materials
    definition = FakeDefinition.new('Edited appliance')
    Builder.stamp_freestanding_fridge_bottom_freezer_595(definition)
    values = Builder.freestanding_fridge_bottom_freezer_595_attributes
    assert_equal [595.0, 650.0, 1900.0], values.values_at('overall_width_mm', 'overall_depth_mm', 'overall_height_mm')
    assert_equal [330, 'bottom', false, false], values.values_at('capacity_l', 'freezer_position', 'digital_display', 'interior_modeled')
    assert_equal [50.0, 50.0, 50.0, 200.0], values.values_at('clearance_left_mm', 'clearance_right_mm', 'clearance_rear_mm', 'clearance_top_mm')
    refute_match(/hitachi|rbgx|homepro|1178862/i, values.values.join(' '))
    materials = FakeMaterialCollection.new
    user = materials.add('Bottom-Freezer Glass Tone 11161c')
    user.set_attribute(Builder::OCL_DICT, 'type', 2)
    model = Struct.new(:materials).new(materials)
    glass = Builder.bottom_freezer_595_glass_material(model, '#11161c')
    refute_same user, glass
    assert_equal 2, user.get_attribute(Builder::OCL_DICT, 'type')
    assert_same glass, Builder.bottom_freezer_595_glass_material(model, '#11161c')
    Builder.clear_freestanding_fridge_bottom_freezer_595_attributes(definition)
    values.each_key { |key| assert_nil definition.get_attribute(Builder::ADICT, key) }
  end

  def test_top_freezer_700_metadata_is_exact_and_clears_with_product_change
    definition = FakeDefinition.new('Edited appliance')

    Builder.stamp_freestanding_fridge_top_freezer_700(definition)
    # The appliance carries no real manufacturer or model name.
    assert_equal 'Generic',
                 definition.get_attribute(Builder::ADICT, 'manufacturer')
    assert_equal Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_MODEL,
                 definition.get_attribute(Builder::ADICT, 'product_model')
    assert_equal 700.0,
                 definition.get_attribute(Builder::ADICT, 'overall_width_mm')
    assert_equal 1845.0,
                 definition.get_attribute(Builder::ADICT, 'overall_height_mm')
    assert_equal 725.0,
                 definition.get_attribute(Builder::ADICT, 'overall_depth_mm')
    assert_equal 460,
                 definition.get_attribute(Builder::ADICT, 'capacity_l')
    assert_nil definition.get_attribute(Builder::ADICT, 'capacity_cu_ft')
    assert_equal 'Matte black',
                 definition.get_attribute(Builder::ADICT, 'finish')
    assert_equal 'External temperature display',
                 definition.get_attribute(Builder::ADICT, 'controls')
    assert_equal 'Top-freezer configuration; external temperature display',
                 definition.get_attribute(Builder::ADICT, 'features')
    assert_equal true,
                 definition.get_attribute(Builder::ADICT, 'fixed_dimensions')
    identity = %w[manufacturer product_model controls features].map do |key|
      definition.get_attribute(Builder::ADICT, key).to_s
    end.join(' ')
    refute_match(
      /\b(?:lg|thinq|dispenser|inverter|automatic ice|smart controls)\b/i,
      identity
    )

    Builder.clear_freestanding_fridge_top_freezer_700_attributes(definition)

    Builder.freestanding_fridge_top_freezer_700_attributes.each_key do |key|
      assert_nil definition.get_attribute(Builder::ADICT, key),
                 "#{key} remained after changing product family"
    end
  end

  def test_freestanding_cooker_metadata_is_neutral_and_clears_with_product_change
    definition = FakeDefinition.new('Edited appliance')

    Builder.stamp_freestanding_cooker_600(definition)
    assert_equal Builder::FREESTANDING_COOKER_600_MODEL,
                 definition.get_attribute(Builder::ADICT, 'product_model')
    assert_equal true,
                 definition.get_attribute(Builder::ADICT, 'fixed_dimensions')
    identity = [
      Builder::FREESTANDING_COOKER_600_MODEL,
      Builder::FREESTANDING_COOKER_600_NAME,
      Builder.freestanding_cooker_600_attributes.values
    ].flatten.join(' ')
    refute_match(/\b(?:eve|orly|homepro|888132600112)\b/i, identity,
                 'retailer and third-party identity must stay out of customer models')

    Builder.clear_freestanding_cooker_600_attributes(definition)

    Builder.freestanding_cooker_600_attributes.each_key do |key|
      assert_nil definition.get_attribute(Builder::ADICT, key),
                 "#{key} remained after changing product family"
    end
  end


  def test_washing_machine_metadata_is_neutral_and_clears_with_product_change
    definition = FakeDefinition.new('Edited appliance')

    Builder.stamp_freestanding_washing_machine_600(definition)
    assert_equal Builder::FREESTANDING_WASHING_MACHINE_600_MODEL,
                 definition.get_attribute(
                   Builder::ADICT, 'washing_machine_model'
                 )
    assert_equal 'generic_washer_600_10kg',
                 Builder::FREESTANDING_WASHING_MACHINE_600_MODEL
    assert_equal 'Generic 600 mm White 10 kg Front-Load Washer',
                 Builder::FREESTANDING_WASHING_MACHINE_600_NAME
    assert_equal true,
                 definition.get_attribute(
                   Builder::ADICT, 'washing_machine_fixed_dimensions'
                 )
    identity = [
      Builder::FREESTANDING_WASHING_MACHINE_600_MODEL,
      Builder::FREESTANDING_WASHING_MACHINE_600_NAME,
      Builder.freestanding_washing_machine_600_attributes.values
    ].flatten.join(' ')
    refute_match(/(?:manufacturer|article_number|retailer_sku|source_url)/i,
                 identity,
                 'external identity metadata must stay out of customer models')

    Builder.clear_freestanding_washing_machine_600_attributes(definition)
    Builder.freestanding_washing_machine_600_attributes.each_key do |key|
      assert_nil definition.get_attribute(Builder::ADICT, key),
                 "#{key} remained after changing product family"
    end
  end

  # OCL checks an edge-banded panel's explicitly painted child face before its
  # inherited container material. Tagging therefore owns the inherited sheet
  # stock on the panel instance and keeps that managed ownership in sync when
  # the parent is recolored.
  def test_an_inherited_panel_owns_and_tracks_its_sheet_material
    carcass = FakeTypedMaterial.new('Cabinet Carcass')
    blue = FakeTypedMaterial.new('Blue Cabinet')
    board = Builder.add_panel(@entities, 'Bottom', 18, 19, 80, 564, 560, 18)
    container = FakeDefinition.new('Cabinet')
    @entities.instances.each { |i| container.entities.instances << i }

    assert_nil board.material
    Builder.tag_opencutlist_materials(container, carcass)

    assert_same carcass, board.material
    assert_equal 'Cabinet Carcass',
                 board.get_attribute(
                   Builder::ADICT, Builder::OCL_INHERITED_MATERIAL_ATTRIBUTE
                 )
    assert_equal Builder::OCL_TYPE_SHEET_GOOD, carcass.get_attribute(Builder::OCL_DICT, 'type')

    Builder.tag_opencutlist_materials(container, blue)

    assert_same blue, board.material
    assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                 blue.get_attribute(Builder::OCL_DICT, 'type')
  end

  def test_island_container_levels_preserve_leaf_typing_and_aggregation
    carcass = FakeTypedMaterial.new('Cabinet Carcass')
    fronts = FakeTypedMaterial.new('Cabinet Front')
    stone = FakeTypedMaterial.new('Countertop Marble')
    island = FakeDefinition.new('Kitchen Island')
    bottoms = []

    4.times do |index|
      cabinet = FakeDefinition.new("Kitchen Island Module #{index + 1}")
      bottom = Builder.add_panel(
        cabinet.entities, 'Bottom', 18, 19, 80, 564, 560, 18
      )
      bottom.material = carcass
      bottoms << bottom
      island.entities.add_instance(cabinet, Geom::Transformation.new)
    end

    plinth = FakeDefinition.new('Kitchen Island Base')
    plinth_front = Builder.add_panel(
      plinth.entities, 'Plinth Front', 0, 60, 0, 2400, 16, 80
    )
    plinth_front.material = fronts
    left_return = Builder.add_panel(
      plinth.entities, 'Plinth Left Return', 0, 76, 0, 16, 543, 80
    )
    right_return = Builder.add_panel(
      plinth.entities, 'Plinth Right Return', 2384, 76, 0, 16, 543, 80
    )
    left_return.material = carcass
    right_return.material = carcass
    island.entities.add_instance(plinth, Geom::Transformation.new)

    worktop = FakeDefinition.new('Kitchen Island Worktop')
    countertop = Builder.add_panel(
      worktop.entities, 'Countertop', 0, 0, 0, 2400, 900, 20
    )
    countertop.material = stone
    island.entities.add_instance(worktop, Geom::Transformation.new)

    Builder.tag_opencutlist_materials(island)

    assert_equal 1, bottoms.map { |part| part.definition.object_id }.uniq.length
    assert_equal 4, bottoms.first.definition.instances.length
    assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                 carcass.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                 fronts.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                 stone.get_attribute(Builder::OCL_DICT, 'type')
    assert_nil island.get_attribute(Builder::ADICT, 'part')
    island.entities.instances.each do |container|
      assert_nil container.definition.get_attribute(Builder::ADICT, 'part')
    end
    assert_equal 3, plinth.entities.instances.length
    plinth.entities.instances.each do |part|
      assert_equal true, part.definition.get_attribute(Builder::ADICT, 'part')
    end
    assert_equal true,
                 countertop.definition.get_attribute(Builder::ADICT, 'part')
  end

  def test_a_directional_pass_preowned_panel_still_tracks_its_parent_stock
    red = FakeTypedMaterial.new('Red Cabinet')
    green = FakeTypedMaterial.new('Green Cabinet')
    board = Builder.add_panel(@entities, 'Left Side', 0, 19, 80, 18, 560, 720)
    board.material = red
    container = FakeDefinition.new('Cabinet')
    @entities.instances.each { |instance| container.entities.instances << instance }

    Builder.tag_opencutlist_materials(container, red)
    Builder.tag_opencutlist_materials(container, green)

    assert_same green, board.material
    assert_equal 'Green Cabinet',
                 board.get_attribute(
                   Builder::ADICT, Builder::OCL_INHERITED_MATERIAL_ATTRIBUTE
                 )
  end

  # The user's own OpenCutList setup must never be clobbered.
  def test_a_material_the_user_already_typed_is_left_alone
    oak = FakeTypedMaterial.new('Oak')
    oak.set_attribute(Builder::OCL_DICT, 'type', 1)   # they chose Solid Wood

    Builder.apply_opencutlist_type(oak, Builder::OCL_TYPE_SHEET_GOOD)

    assert_equal 1, oak.get_attribute(Builder::OCL_DICT, 'type')
  end

  def test_sheet_material_name_collision_never_reuses_hardware_stock
    materials = FakeMaterialCollection.new
    collision = materials.add('Cabinet Carcass')
    collision.set_attribute(Builder::OCL_DICT, 'type', Builder::OCL_TYPE_HARDWARE)
    model = Struct.new(:materials).new(materials)

    carcass = Builder.sheet_material(model, 'Cabinet Carcass', '#d7d7d4')
    reused = Builder.sheet_material(model, 'Cabinet Carcass', '#d7d7d4')

    refute_same collision, carcass
    assert_same carcass, reused
    assert_equal Builder::OCL_TYPE_HARDWARE,
                 collision.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                 carcass.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal Builder::SHEET_MATERIAL_OWNER_VALUE,
                 carcass.get_attribute(
                   Builder::ADICT, Builder::SHEET_MATERIAL_OWNER_ATTRIBUTE
                 )
  end

  def test_sheet_material_does_not_override_a_retyped_owned_material
    materials = FakeMaterialCollection.new
    retyped = materials.add('Cabinet Carcass')
    retyped.set_attribute(Builder::OCL_DICT, 'type', Builder::OCL_TYPE_HARDWARE)
    retyped.set_attribute(
      Builder::ADICT, Builder::SHEET_MATERIAL_OWNER_ATTRIBUTE,
      Builder::SHEET_MATERIAL_OWNER_VALUE
    )
    model = Struct.new(:materials).new(materials)

    carcass = Builder.sheet_material(model, 'Cabinet Carcass', '#d7d7d4')

    refute_same retyped, carcass
    assert_equal Builder::OCL_TYPE_HARDWARE,
                 retyped.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                 carcass.get_attribute(Builder::OCL_DICT, 'type')
  end

  def test_edge_material_name_collision_never_retypes_the_users_material
    materials = FakeMaterialCollection.new
    oak = materials.add('Oak')
    oak.color = :oak
    oak.alpha = 0.9
    oak.set_attribute(Builder::OCL_DICT, 'type', Builder::OCL_TYPE_SHEET_GOOD)
    collision = materials.add('Kitchen Crafter Edge Band 0.6 mm · Oak')
    collision.set_attribute(Builder::OCL_DICT, 'type', Builder::OCL_TYPE_SHEET_GOOD)
    model = Struct.new(:materials).new(materials)

    edge = Builder.opencutlist_edge_material(model, 0.6, oak)
    reused = Builder.opencutlist_edge_material(model, 0.6, oak)

    refute_same collision, edge
    assert_same edge, reused
    assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                 collision.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                 oak.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal Builder::OCL_TYPE_EDGE,
                 edge.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal true, edge.get_attribute(Builder::ADICT, 'edge_band_material')
    assert_in_delta 0.6,
                    edge.get_attribute(Builder::ADICT, 'edge_band_thickness_mm'),
                    0.001
  end

  def test_hardware_material_name_collision_never_retypes_the_users_material
    materials = FakeMaterialCollection.new
    collision = materials.add('Sink Matte White Quartz Acrylic Composite')
    collision.set_attribute(
      Builder::OCL_DICT, 'type', Builder::OCL_TYPE_SHEET_GOOD
    )
    model = Struct.new(:materials).new(materials)

    sink = Builder.opencutlist_hardware_material(
      model, 'Sink Matte White Quartz Acrylic Composite', '#f4f3ef',
      'quartz_double_760_sink'
    )
    reused = Builder.opencutlist_hardware_material(
      model, 'Sink Matte White Quartz Acrylic Composite', '#f4f3ef',
      'quartz_double_760_sink'
    )

    refute_same collision, sink
    assert_same sink, reused
    assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                 collision.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal Builder::OCL_TYPE_HARDWARE,
                 sink.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal 'quartz_double_760_sink',
                 sink.get_attribute(
                   Builder::ADICT, 'hardware_material_owner'
                 )
    assert_equal [244, 243, 239],
                 [sink.color.red, sink.color.green, sink.color.blue]
  end

  def test_purchased_fixture_material_collisions_allocate_owned_hardware
    materials = FakeMaterialCollection.new
    model = Struct.new(:materials).new(materials)
    fixtures = [
      ['Kitchen Crafter Hardware - Glazed Ceramic Apron Sink', '#f4f1e8',
       'glazed_ceramic_apron_sink'],
      ['Kitchen Crafter Hardware - Belfast Ceramic Sink', '#f2f0e8',
       'sink_accessory_belfast'],
      ['Kitchen Crafter Hardware - Quartz White Sink', '#f2f1ec',
       'sink_accessory_quartz_white'],
      ['Kitchen Crafter Hardware - Composite Sink', '#595b58',
       'sink_accessory_composite'],
      ['Kitchen Crafter Hardware - Stainless Sink', '#b8bdc1',
       'sink_accessory_stainless'],
      ['Kitchen Crafter Hardware - Woven Rattan Pendant Lamp', '#c48a4a',
       'island_woven_pendant_lamp'],
      ['Carousel Hardware', '#b8bdc1', 'corner_cabinet_carousel'],
      ['Corner Mechanism Steel', '#a8adb2',
       'blind_corner_pullout_mechanism'],
      ['Wire Basket Steel', '#b8bdc1', 'wire_basket'],
      ['Built-in Appliance Hardware', '#777d81', 'built_in_appliance']
    ]

    fixtures.each do |name, color, owner|
      collision = materials.add(name)
      collision.set_attribute(
        Builder::OCL_DICT, 'type', Builder::OCL_TYPE_SHEET_GOOD
      )

      owned = Builder.opencutlist_hardware_material(
        model, name, color, owner
      )
      reused = Builder.opencutlist_hardware_material(
        model, name, color, owner
      )

      refute_same collision, owned, "#{name} reused the user's stock material"
      assert_same owned, reused, "#{name} did not reuse its owned material"
      assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                   collision.get_attribute(Builder::OCL_DICT, 'type')
      assert_equal Builder::OCL_TYPE_HARDWARE,
                   owned.get_attribute(Builder::OCL_DICT, 'type')
      assert_equal owner,
                   owned.get_attribute(
                     Builder::ADICT, 'hardware_material_owner'
                   )
    end
  end

  def test_common_bom_hardware_families_use_owned_hardware_materials
    %i[
      build_metal_base build_adjustable_feet add_shelf_support_pins
      build_accessory_mounting handle_palette add_lift_up_hardware add_hinges
      build_sink build_sink_accessory build_island_lamps build_corner
      build_blind_corner_mechanism add_wire_basket appliance_face
    ].each do |method_name|
      source = builder_method_source(method_name)
      assert_includes source, 'opencutlist_hardware_material',
                      "#{method_name} can still inherit or reuse a user stock material"
    end
  end

  def test_purchased_fixture_boundaries_use_their_owned_material_keys
    expected = {
      build_sink: %w[glazed_ceramic_apron_sink],
      build_sink_accessory: %w[
        sink_accessory_belfast sink_accessory_quartz_white
        sink_accessory_composite sink_accessory_stainless
      ],
      build_island_lamps: %w[island_woven_pendant_lamp],
      build_corner: %w[corner_cabinet_carousel],
      build_blind_corner_mechanism: %w[blind_corner_pullout_mechanism],
      add_wire_basket: %w[wire_basket],
      appliance_face: %w[built_in_appliance]
    }

    expected.each do |method_name, owner_keys|
      source = builder_method_source(method_name)
      owner_keys.each do |owner_key|
        assert_includes source, "'#{owner_key}'",
                        "#{method_name} lost its #{owner_key} ownership key"
      end
    end

  end

  def test_handle_palette_avoids_a_same_named_user_sheet_material
    materials = FakeMaterialCollection.new
    collision = materials.add('Cabinet Handle 202225')
    collision.set_attribute(
      Builder::OCL_DICT, 'type', Builder::OCL_TYPE_SHEET_GOOD
    )
    model = Struct.new(:materials).new(materials)

    palette = Builder.handle_palette(model, '#202225')
    reused = Builder.handle_palette(model, '#202225')

    refute_same collision, palette[:main]
    assert_same palette[:main], reused[:main]
    assert_equal Builder::OCL_TYPE_SHEET_GOOD,
                 collision.get_attribute(Builder::OCL_DICT, 'type')
    assert_equal Builder::OCL_TYPE_HARDWARE,
                 palette[:main].get_attribute(Builder::OCL_DICT, 'type')
    assert_equal 'cabinet_handle_202225',
                 palette[:main].get_attribute(
                   Builder::ADICT, 'hardware_material_owner'
                 )
  end

  def test_plain_textured_edge_finish_is_not_colorized
    materials = FakeMaterialCollection.new
    oak = materials.add('Oak Texture')
    oak.color = :average_texture_color
    oak.texture = FakeTexture.new('/tmp/oak.jpg', 30.0, 60.0)
    oak.material_type = 1
    model = Struct.new(:materials).new(materials)

    edge = Builder.opencutlist_edge_material(model, 0.8, oak)

    assert_nil edge.color
    assert_equal '/tmp/oak.jpg', edge.texture.filename
    assert_equal [30.0, 60.0], edge.texture.size
  end

  # --- Hardware ------------------------------------------------------------

  # OpenCutList tallies hardware by instance and does not require one manifold
  # shell, so hardware must never be rejected for failing the manufacturing
  # solid rule that applies to boards (it still contains real face geometry).
  def test_hardware_is_a_component_and_is_exempt_from_the_solid_rule
    hinge = Builder.add_hardware_part(@entities, 'Hinge', [1, 120.0]) do |ents|
      Builder.add_box(ents, 0, 0, 0, 35, 12, 12)
    end

    assert_kind_of Sketchup::ComponentInstance, hinge
    assert_equal 'Hinge', hinge.name
    assert_equal 'hardware', hinge.definition.get_attribute(Builder::ADICT, 'part_kind')
    # The solid check never ran, so it left no verdict behind.
    assert_nil hinge.definition.get_attribute(Builder::ADICT, 'ocl_part')
  end

  # Mounting coordinates belong to the instance, so the same handle product
  # collapses to one row even when its fronts put it in different places.
  def test_identical_hardware_shares_one_definition
    first  = hardware_handle(200.0, 700.0)
    second = hardware_handle(200.0, 700.0)
    moved  = hardware_handle(260.0, 700.0)

    assert_same first.definition, second.definition
    assert_same first.definition, moved.definition
    assert_equal 3, first.definition.instances.length
    positions = [first, second, moved].map do |handle|
      handle.transformation.origin.values_at(0, 2).map do |value|
        (value / Builder::MM).round
      end
    end
    assert_equal [[200, 700], [200, 700], [260, 700]], positions
  end

  def test_square_handle_end_caps_and_overall_length_must_fit_the_drawer
    box = Geom::BoundingBox.new
    collect = lambda do |_ents, x, y, z, dx, dy, dz, _material|
      box.add([x, y, z].map { |v| v * Builder::MM },
              [x + dx, y + dy, z + dz].map { |v| v * Builder::MM })
    end
    Builder.stub(:hardware_box, collect) do
      Builder.add_square_bar_handle(nil, 0, 0, :h, 128, {}, { overall_length: 400 })
    end
    assert_in_delta 401.6, (box.max.x - box.min.x) / Builder::MM, 0.001
    definition = Struct.new(:bounds).new(box)
    handle = Struct.new(:definition, :transformation, :erased) do
      def erase!
        self.erased = true
      end
    end.new(definition)
    assert_raises(ArgumentError) { Builder.fit_handle_to_front(handle, 'square_bar', 150, 60, 0, 300, 120) }
    assert handle.erased
    handle.erased = false
    Builder.fit_handle_to_front(handle, 'square_bar', 45, 60, 0, 500, 120)
    assert_in_delta 200.8, handle.transformation.origin[0] / Builder::MM, 0.001
    refute handle.erased
  end

  def test_door_and_drawer_handles_share_origin_geometry_across_front_sizes
    config = Builder.normalize_hardware_opts(
      handle_style: 'round_bar', handle_size: 128,
      handle_orientation: 'horizontal', handle_placement: 'center',
      handle_color: '#202225'
    )
    palette = { main: Object.new }
    local_centres = []
    build_handle = lambda do |entities, cx, cz, *_args|
      local_centres << [cx, cz]
      Builder.add_box(entities, cx - 64.0, -12.0, cz - 6.0, 128.0, 12.0, 12.0)
    end
    door_definition = Builder.add_definition(@model, 'Door Handle Probe')
    drawer_definition = Builder.add_definition(@model, 'Drawer Handle Probe')
    door_handle = nil
    drawer_handle = nil

    Builder.stub(:handle_palette, palette) do
      Builder.stub(:add_selected_handle, build_handle) do
        door_handle = Builder.add_door_hardware(
          @model, door_definition, :left, :top, 0.0, 400.0, 720.0,
          'smooth', config
        )
        drawer_handle = Builder.add_drawer_hardware(
          @model, drawer_definition.entities, 600.0, 180.0, 'smooth', config
        )
      end
    end

    assert_same door_handle.definition, drawer_handle.definition
    assert_equal 2, door_handle.definition.instances.length
    assert_equal [[0.0, 0.0]], local_centres,
                 'the shared definition should be built once at local x/z = 0'
    assert_equal [200 * Builder::MM, 0.0, 360 * Builder::MM],
                 door_handle.transformation.origin
    assert_equal [300 * Builder::MM, 0.0, 90 * Builder::MM],
                 drawer_handle.transformation.origin
  end

  # Hardware built at the origin is keyed on WHAT IT IS, not where it sits, so
  # four legs at four corners are one definition with a quantity of four — the
  # whole point of a hardware list.
  def test_hardware_placed_by_transform_aggregates_across_positions
    legs = [[65, 80], [535, 80], [65, 520], [535, 520]].map do |cx, cy|
      Builder.add_hardware_part(@entities, 'Adjustable Leg', [80.0],
                                Builder.part_at(cx, cy, 0)) do |ents|
        Builder.add_box(ents, -27, -24, 73, 54, 48, 7)
      end
    end

    assert_equal 1, legs.map { |l| l.definition.object_id }.uniq.length
    assert_equal 4, legs.first.definition.instances.length
    assert_equal 1, @model.definitions.count
    # ...and each one still lands at its own corner.
    assert_equal [[65, 80], [535, 80], [65, 520], [535, 520]],
                 legs.map { |l| l.transformation.origin[0, 2].map { |v| (v / Builder::MM).round } }
  end

  def test_hardware_and_panel_families_never_collide_in_the_cache
    panel = Builder.add_panel(@entities, 'Divider', 0, 0, 0, 500, 500, 18)
    hardware = Builder.add_hardware_part(@entities, 'Divider', [:hw]) do |ents|
      Builder.add_box(ents, 0, 0, 0, 500, 500, 18)
    end

    refute_same panel.definition, hardware.definition
  end

  def test_island_lamps_are_one_purchased_boundary_with_grouped_visual_detail
    build = builder_method_source(:build_island_lamps)
    geometry = builder_method_source(:build_island_lamp_geometry)
    signature = builder_method_source(:island_lamp_signature)

    assert_includes build, 'componentize_group_part'
    assert_match(/:hardware,\s*\{\}/m, build)
    refute_includes build, 'add_hardware_part'
    assert_includes build, "'Woven Rattan Pendant Lamp'"
    assert_includes geometry, "'Woven Rattan Shade'"
    assert_includes geometry, "'Clockwise Rattan Weave'"
    assert_includes geometry, "'Counter-clockwise Rattan Weave'"
    assert_includes geometry, "'Open Bottom Rim'"
    assert_includes geometry, "'Black Suspension Cord'"
    assert_includes geometry, "'Ceiling Canopy'"
    assert_includes geometry, "'Lamp Socket'"
    assert_includes geometry, "'Warm Bulb'"
    assert_includes signature, 'cord_length'
    refute_match(/center_[xyz]|shade_bottom/, signature)
  end

  private

  def builder_method_source(name)
    path, = Builder.method(name).source_location
    source = File.read(path, encoding: 'UTF-8')
    header = source.match(
      /^([ \t]*)def (?:self\.)?#{Regexp.escape(name)}(?=[(\s]).*$/
    )
    body = ''
    if header
      tail = source[header.end(0)..-1]
      peer = tail.match(/^#{Regexp.escape(header[1])}def (?:self\.)?/)
      finish = peer ? header.end(0) + peer.begin(0) : source.length
      body = source[header.begin(0)...finish]
    end
    refute_empty body, "could not locate #{name}"
    body
  end

  def capture_waste_sorting_geometry(front)
    root = FakeVisualEntities.new
    boxes = []
    bins = []
    box_builder = lambda do |entities, x, y, z, dx, dy, dz, _bevel = 0.8|
      boxes << {
        entities: entities, x: x, y: y, z: z,
        dx: dx, dy: dy, dz: dz
      }
    end
    bin_builder = lambda do |_entities, x, y, z, index, *_materials|
      bins << { x: x, y: y, z: z, index: index }
    end
    material_builder = lambda { |_model, name, *_rest| name }

    frame = nil
    Builder.stub(:material, material_builder) do
      Builder.stub(:add_microbeveled_box, box_builder) do
        Builder.stub(:build_waste_sorting_bin, bin_builder) do
          frame = Builder.build_waste_sorting_product_geometry(nil, root, front)
        end
      end
    end
    {
      frame: frame,
      runners: frame.entities.groups.first,
      boxes: boxes,
      bins: bins
    }
  end

  def hardware_handle(hx, hz)
    signature = Builder.handle_signature('bar', :h, hx, hz, 128, 'black',
                                         Builder.normalize_hardware_opts({}))
    Builder.add_hardware_part(@entities, 'Handle', signature,
                              Builder.part_at(hx, 0, hz)) do |ents|
      Builder.add_box(ents, -64, 0, -6, 128, 12, 12)
    end
  end

  def installed_x_span(wrapper, leaf, local_xs)
    wrapper_x = wrapper.transformation.origin[0] / Builder::MM
    leaf_x = leaf.transformation.origin[0] / Builder::MM
    [wrapper_x + leaf_x + local_xs.min,
     wrapper_x + leaf_x + local_xs.max]
  end

  def shaped_leaf(width, height)
    Builder.add_shaped_part(@entities, 'Leaf',
                            Builder.front_signature('smooth', :top, 0.0, width, height),
                            [height, width, 19]) do |ents|
      Builder.add_box(ents, 0, 0, 0, width, 19, height)
    end
  end
end

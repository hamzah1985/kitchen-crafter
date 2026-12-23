require 'minitest/autorun'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/layout_contract'

module Sketchup
  def self.find_support_file(_name); end
  def self.require(path); Kernel.require(path); end
  def self.add_observer(_observer); end
  def self.active_model; end
end

module KitchenCrafter
  module Main
    @ui_built = true
  end
end

require 'kitchen_crafter/main'

class PantryPulloutGeometryTest < Minitest::Test
  Builder = KitchenCrafter::Builder
  Contract = KitchenCrafter::LayoutContract
  Main = KitchenCrafter::Main
  Freeform = KitchenCrafter::FreeformScene
  ROOT = File.expand_path('..', __dir__).freeze
  BUILDER_PATH = File.join(
    ROOT, 'kitchen_crafter', 'builder.rb'
  ).freeze
  MAIN_PATH = File.join(ROOT, 'kitchen_crafter', 'main.rb').freeze
  APP_PATH = File.join(
    ROOT, 'kitchen_crafter', 'html', 'app.js'
  ).freeze
  FREEFORM_JS_PATH = File.join(
    ROOT, 'kitchen_crafter', 'html', 'freeform_scene.js'
  ).freeze

  def test_standard_catalog_envelopes_fit_the_full_height_system
    [300.0, 400.0, 600.0].product([2000.0, 2200.0]).each do |width, body_height|
      layout = Builder.pantry_pullout_layout(
        width, 600.0, body_height, 80.0, 18.0, 19.0, 16.0, 2.0, 0.0
      )

      assert layout[:valid], layout[:errors].join(' ')
      assert_equal Builder::PANTRY_PULLOUT_TRAY_COUNT, layout[:tray_count]
      assert_equal 6, layout[:tray_levels].length
      assert_operator layout[:mechanism_width], :<, layout[:clear_width]
      assert_operator layout[:mechanism_depth], :<=,
                      Builder::PANTRY_PULLOUT_REFERENCE_DEPTH
      assert_operator layout[:travel], :>, 500.0
      assert_operator layout[:travel], :<, layout[:clear_depth]
      assert_equal 'left_and_right', layout[:access_sides]
      assert_equal true, layout[:full_extension]
      assert_equal true, layout[:soft_close]

      panels = layout[:front_panels]
      assert_equal 2, panels.length
      assert_operator panels.first[:height], :<=, Builder::TALL_LOWER_MAX
      assert_in_delta body_height - 2.0 * 2.0,
                      panels.inject(0.0) { |sum, panel| sum + panel[:height] } + 2.0,
                      0.001
    end
  end

  def test_open_preview_moves_the_complete_carrier_outward_on_negative_y
    closed = Builder.pantry_pullout_layout(400, 600, 2000, 80, 18, 19, 16, 2, 0)
    partial = Builder.pantry_pullout_layout(400, 600, 2000, 80, 18, 19, 16, 2, 0.6)
    open = Builder.pantry_pullout_layout(400, 600, 2000, 80, 18, 19, 16, 2, 1)

    assert_in_delta 0.0, closed[:extension], 0.001
    assert_in_delta open[:travel] * 0.6, partial[:extension], 0.001
    assert_in_delta open[:travel], open[:extension], 0.001
  end

  def test_host_validation_rejects_out_of_range_width_height_and_depth
    invalid = [
      Builder.pantry_pullout_layout(149, 600, 2000),
      Builder.pantry_pullout_layout(601, 600, 2000),
      Builder.pantry_pullout_layout(300, 600, 899),
      Builder.pantry_pullout_layout(300, 600, 2301),
      Builder.pantry_pullout_layout(300, 534, 2000)
    ]

    invalid.each do |layout|
      refute layout[:valid]
      assert_raises(ArgumentError) do
        Builder.validate_pantry_pullout_host!(layout)
      end
    end
  end

  def test_capacity_and_product_metadata_match_the_generic_larder_contract
    layout = Builder.pantry_pullout_layout
    attrs = Builder.pantry_pullout_product_attributes(layout)

    assert_equal Builder::PANTRY_PULLOUT_MODEL_ID, attrs['product_model']
    assert_equal Builder::PANTRY_PULLOUT_GEOMETRY_REVISION,
                 attrs['geometry_revision']
    assert_equal 6, attrs['tray_count']
    assert_equal 18.0, attrs['tray_capacity_kg']
    assert_equal 100.0, attrs['total_capacity_kg']
    assert_equal true, attrs['front_attached']
  end

  def test_geometry_keeps_fronts_as_panels_and_system_as_one_hardware_part
    source = File.read(BUILDER_PATH, encoding: 'UTF-8')
    build = method_source(source, 'build_pantry_pullout_tall')
    product = method_source(source, 'build_pantry_pullout_product')
    visuals = method_source(source, 'build_pantry_pullout_product_geometry')

    assert_includes build, 'add_shaped_part('
    assert_includes build, 'build_pantry_pullout_product('
    assert_match(/ANIMATE\(\\"Y\\",0,/, build)
    refute_includes build, 'add_wire_basket'
    assert_equal 1, product.scan(/\bcomponentize_group_part\b/).length
    assert_includes product, ':hardware, {}'
    Builder::PANTRY_PULLOUT_INTERNAL_NAMES.first(4).each do |name|
      assert_includes visuals, "'#{name}'"
    end
    assert_includes visuals,
                    'basket.name = "Adjustable Wire Basket #{index + 1}"'
    refute_match(/\b(?:add_panel|add_shaped_part|add_hardware_part)\b/, visuals)
  end

  def test_catalog_editor_and_free_design_share_the_new_front_family
    main = File.read(MAIN_PATH, encoding: 'UTF-8')
    app = File.read(APP_PATH, encoding: 'UTF-8')
    freeform = File.read(FREEFORM_JS_PATH, encoding: 'UTF-8')

    cards = Main::PRESETS.select { |preset| preset[:front] == :pantry_pullout }
    assert_equal 6, cards.length
    assert_equal [300, 400, 600], cards.map { |card| card[:width] }.uniq.sort
    assert_equal [2080, 2280], cards.map { |card| card[:height] }.uniq.sort
    assert cards.all? { |card| card[:category] == 'Tall' && card[:depth] == 619 }
    parsed = Main.spec_from_json(
      'category' => 'Base', 'front' => 'pantry_pullout',
      'width' => 400, 'height' => 2080, 'depth' => 619,
      'drawers' => 5, 'shelves' => 6
    )
    assert_equal ['Tall', :pantry_pullout, 0, 0],
                 [parsed[:category], parsed[:front], parsed[:drawers],
                  parsed[:shelves]]
    assert_includes main, 'when :pantry_pullout'
    assert_includes app, 'case "pantry_pullout": return "Full-height pull-out pantry";'
    assert_includes app, '{ value: "pantry_pullout", label: "Full-height pull-out pantry" }'
    assert_includes app, 'pantry_pullout: 1'
    assert_includes freeform, 'front === "pantry_pullout"'
    assert_includes Contract::FRONTS, Builder::PANTRY_PULLOUT_FRONT
  end

  def test_free_design_normalizes_pullout_pantry_as_tall_storage
    scene = Freeform.parse(
      'schema_id' => Freeform::SCHEMA_ID,
      'runs' => [{
        'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 2400,
        'origin_mm' => [0, 0], 'direction' => [1, 0],
        'room_facing_normal' => [0, -1],
        'levels' => { 'base' => {}, 'wall' => {} }
      }],
      'placements' => [{
        'id' => 'P1', 'run_id' => 'A', 'level' => 'base',
        'kind' => 'pantry', 'front' => 'pantry_pullout',
        'position_mm' => 0, 'width_mm' => 400,
        'height_mm' => 2280, 'depth_mm' => 619,
        'drawers' => 5, 'shelves' => 6,
        'hinge' => 'right', 'doors' => 'double'
      }]
    )
    placement = scene['placements'].first

    assert_equal ['tall', 'storage', 0, 0],
                 [placement['level'], placement['kind'],
                  placement['drawers'], placement['shelves']]
    assert_equal %w[base wall], placement['occupies_levels']
    refute placement.key?('hinge')
    refute placement.key?('doors')
  end

  private

  def method_source(source, name)
    source = source.to_s.gsub("\r\n", "\n")
    source[/^    def #{Regexp.escape(name)}\b.*?^    end$/m].to_s
  end
end

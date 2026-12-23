require 'minitest/autorun'
require 'minitest/mock'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'

# Numeric regression coverage for ordinary drawer boxes and their purchased
# runner pair. The live SketchUp/OpenCutList harness covers the realized
# hierarchy; these tests pin the layout math without depending on screenshots.
class DrawerRunnerGeometryTest < Minitest::Test
  Builder = KitchenCrafter::Builder

  def setup
    Builder.instance_variable_set(
      :@construction_opts, Builder::CONSTRUCTION_DEFAULTS
    )
  end

  def teardown
    Builder.instance_variable_set(:@construction_opts, nil)
  end

  def test_drawer_box_family_boundaries_are_stable
    assert_equal :shallow, Builder.drawer_box_family(179.999)
    assert_equal :medium, Builder.drawer_box_family(180.0)
    assert_equal :medium, Builder.drawer_box_family(299.999)
    assert_equal :deep, Builder.drawer_box_family(300.0)
  end

  def test_shallow_medium_and_deep_boxes_have_non_overlapping_joinery
    {
      shallow: 150.0,
      medium: 240.0,
      deep: 360.0
    }.each do |family, drawer_height|
      panels = capture_drawer_box_panels(drawer_height)

      assert_equal family, Builder.drawer_box_family(drawer_height)
      assert_equal %w[Back Bottom Left\ Side Right\ Side],
                   panels.map { |panel| panel[:name] }.sort
      panels.combination(2) do |left, right|
        refute positive_volume_overlap?(left, right),
               "#{family} drawer box overlaps #{left[:name]} with #{right[:name]}"
      end
    end
  end

  def test_drawer_box_walls_clear_the_cabinet_bottom
    panels = capture_drawer_box_panels(150.0)
    wall_names = ['Left Side', 'Right Side', 'Back']
    wall_panels = panels.select { |panel| wall_names.include?(panel[:name]) }
    bottom_panel = panels.find { |panel| panel[:name] == 'Bottom' }
    case_bottom_z = Builder.panel_t - Builder.reveal

    assert_equal wall_names.sort, wall_panels.map { |panel| panel[:name] }.sort
    wall_panels.each do |wall|
      assert_in_delta case_bottom_z, wall[:z0], 0.001,
                      "#{wall[:name]} must start above the cabinet bottom"
    end
    assert_operator bottom_panel[:z0] + Builder.reveal, :>, Builder.panel_t,
                    'the tray floor must clear the cabinet bottom'
  end

  def test_runner_layout_covers_every_box_family_with_one_paired_system
    assert_operator Builder::DRAWER_SLIDE_GEOMETRY_REVISION, :>=, 1

    {
      shallow: 150.0,
      medium: 240.0,
      deep: 360.0
    }.each do |family, drawer_height|
      layout = Builder.drawer_slide_layout(596.0, 500.0, drawer_height, 0.0)

      assert_equal family, Builder.drawer_box_family(drawer_height)
      assert_equal family, layout[:drawer_family]
      assert_equal Builder::DRAWER_SLIDE_GEOMETRY_REVISION,
                   layout[:revision]
      assert_operator layout[:nominal_length], :>, 0.0
      assert_operator layout[:travel], :>, 0.0
      assert_operator layout[:travel], :<=, layout[:nominal_length]
      assert_operator layout[:working_clearance], :>, 0.0
      assert_operator layout[:spacer_thickness], :>, 0.0
      assert_operator layout[:left_x], :>=, layout[:case_left]
      assert_in_delta layout[:box_left] - layout[:working_clearance],
                      layout[:left_x] + layout[:rail_thickness], 0.001
      assert_in_delta layout[:box_right] + layout[:working_clearance],
                      layout[:right_x], 0.001
      assert_operator layout[:right_x] + layout[:rail_thickness],
                      :<=, layout[:case_left] + layout[:case_width]
      assert_operator layout[:rail_z], :>=, 0.0
      assert_operator layout[:rail_z] + layout[:rail_height],
                      :<=, drawer_height
      assert_non_overlapping_stage_bands(layout)
    end
  end

  def test_runner_stages_follow_the_same_extension_without_coplanar_layers
    [0.0, 0.6, 1.0].each do |amount|
      layout = Builder.drawer_slide_layout(596.0, 500.0, 240.0, amount)
      extension = layout[:travel] * amount

      assert_in_delta extension, layout[:extension], 0.001
      assert_in_delta layout[:rail_y], layout[:fixed_y], 0.001
      assert_in_delta layout[:rail_y] - extension / 2.0,
                      layout[:intermediate_y], 0.001
      assert_in_delta layout[:rail_y] - extension,
                      layout[:moving_y], 0.001
      assert_operator layout[:outer_middle_overlap], :>=, 45.0
      assert_operator layout[:middle_moving_overlap], :>=, 45.0
    end
  end

  def test_shortest_operational_drawer_keeps_safe_full_open_engagement
    layout = Builder.drawer_slide_layout(146.0, 120.0, 60.0, 1.0)

    refute_nil layout
    assert_in_delta 120.0, layout[:travel], 0.001
    assert_operator layout[:outer_middle_overlap], :>=, 45.0
    assert_operator layout[:middle_moving_overlap], :>=, 45.0
    assert_non_overlapping_stage_bands(layout)
  end

  private

  def capture_drawer_box_panels(drawer_height)
    panels = []
    recorder = lambda do |_entities, name, x, y, z, dx, dy, dz, *_rest|
      panels << {
        name: name.to_s,
        x0: x.to_f, x1: x.to_f + dx.to_f,
        y0: y.to_f, y1: y.to_f + dy.to_f,
        z0: z.to_f, z1: z.to_f + dz.to_f
      }
      Object.new
    end

    Builder.stub(:add_panel, recorder) do
      Builder.build_drawer_box(
        Object.new, 596.0, 500.0, drawer_height,
        nil, 'timber', nil, nil
      )
    end
    panels
  end

  def positive_volume_overlap?(left, right)
    overlap_length(left[:x0], left[:x1], right[:x0], right[:x1]) > 0.001 &&
      overlap_length(left[:y0], left[:y1], right[:y0], right[:y1]) > 0.001 &&
      overlap_length(left[:z0], left[:z1], right[:z0], right[:z1]) > 0.001
  end

  def overlap_length(a0, a1, b0, b1)
    [a1, b1].min - [a0, b0].max
  end

  def assert_non_overlapping_stage_bands(layout)
    stages = layout[:stage_ranges]
    races = layout[:race_ranges]

    assert_equal 3, stages.length
    assert_equal 2, races.length
    assert_in_delta 0.0, stages.first[0], 0.001
    assert_in_delta layout[:rail_thickness], stages.last[1], 0.001
    stages.each do |range|
      assert_operator range[1] - range[0], :>, 0.0
    end
    stages.each_cons(2).with_index do |pair, index|
      gap = pair[1][0] - pair[0][1]
      assert_in_delta layout[:stage_gap], gap, 0.001
      assert_operator gap, :>, 0.0
      assert_in_delta pair[0][1], races[index][0], 0.001
      assert_in_delta pair[1][0], races[index][1], 0.001
    end
  end
end

require 'minitest/autorun'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/draw_tool'

class DrawToolTest < Minitest::Test
  DT = KitchenCrafter::DrawTool

  # Stand-in for String#to_l in model millimetres.
  MM = lambda do |raw|
    case raw
    when /\A([\d.]+)\s*cm\z/ then Regexp.last_match(1).to_f * 10
    when /\A([\d.]+)\s*m\z/ then Regexp.last_match(1).to_f * 1000
    else raw.to_f
    end
  end

  def test_parse_input_reads_lengths_and_counts
    assert_equal [:length, 2400.0], DT.parse_input('2400', MM)
    assert_equal [:length, 2400.0], DT.parse_input(' 240cm ', MM)
    assert_equal [:length, 2400.0], DT.parse_input('2.4m', MM)
    assert_equal [:count, 4], DT.parse_input('4x', MM)
    assert_equal [:count, 3], DT.parse_input('3 *', MM)
  end

  def test_parse_input_rejects_garbage_zero_and_failures
    assert_nil DT.parse_input('', MM)
    assert_nil DT.parse_input('abc', MM)
    assert_nil DT.parse_input('-5', MM)
    assert_nil DT.parse_input('0', MM)
    assert_nil DT.parse_input('0x', MM)
    assert_nil DT.parse_input('12', ->(_raw) { raise ArgumentError })
  end

  def test_plan_run_splits_length_into_equal_modules_near_nominal
    assert_equal [600.0] * 4, DT.plan_run(2400, 600)
    assert_equal [625.0] * 4, DT.plan_run(2500, 600)
    assert_equal [500.0] * 2, DT.plan_run(1000, 600)
  end

  def test_plan_run_short_length_is_one_resized_cabinet
    assert_equal [450.0], DT.plan_run(450, 600)
    assert_equal [800.0], DT.plan_run(800, 600)
    assert_equal [DT::MIN_MODULE_MM], DT.plan_run(40, 600)
  end

  def test_plan_run_never_exceeds_the_module_limit
    widths = DT.plan_run(3000, 1300)
    assert widths.all? { |w| w <= DT::MAX_MODULE_MM }
    assert_in_delta 3000.0, widths.inject(0.0) { |a, b| a + b }, 0.05
  end

  def test_plan_run_keeps_fixed_products_at_their_own_width
    assert_equal [595.0] * 2, DT.plan_run(1250, 595, true)
    assert_equal [595.0], DT.plan_run(100, 595, true)
  end

  def test_plan_run_count_uses_nominal_width_and_is_capped
    assert_equal [600.0] * 3, DT.plan_run(nil, 600, false, 3)
    assert_equal 60, DT.plan_run(nil, 600, false, 60).length
    assert_raises(ArgumentError) { DT.plan_run(nil, 600, false, 80) }
  end

  def test_tool_keeps_fixed_cabinet_hosts_at_their_built_width
    %w[built_in_dishwasher_598 pullout_waste_sorting_600
       under_sink_waste_sorting_600 under_counter_fridge
       hood_wall_low hood_wall_high].each do |front|
      tool = run_tool(front: front.to_sym, width: 575)
      widths = tool.send(:plan_for, 2300, nil)
      assert_equal [600.0] * 4, widths, front
      widths.each do |width|
        built = KitchenCrafter::Builder.normalize_fixed_product_spec(
          category: 'Base', front: front.to_sym, width: width,
          height: 880, depth: 619
        )
        assert_equal built[:width], width, front
      end
    end
  end

  def test_tool_uses_profile_width_instead_of_resizing_a_fixed_blind_corner
    KitchenCrafter::Builder::BASE_BLIND_DRAWER_DOOR_PROFILES.each do |profile|
      tool = run_tool(front: :blind, width: 1000, blind_profile: profile)
      assert_equal [1275.0, 1275.0], tool.send(:plan_for, 2500, nil)
      assert_equal [1275.0] * 3, tool.send(:plan_for, nil, 3)
    end
  end

  def test_slab_accessories_swap_height_and_depth_for_their_footprint
    top = { category: 'Accessories', front: :countertop, width: 600, height: 630, depth: 20 }
    assert_equal [630.0, 20.0], KitchenCrafter::DrawTool.footprint(top)
    shelf = { category: 'Accessories', front: :open_shelf, width: 600, height: 300, depth: 38 }
    assert_equal [300.0, 38.0], KitchenCrafter::DrawTool.footprint(shelf)
    base = { category: 'Base', front: :door, width: 600, height: 880, depth: 619 }
    assert_equal [619.0, 880.0], KitchenCrafter::DrawTool.footprint(base)
    wall_shelf = { category: 'Wall', front: :open_shelf, width: 600, height: 720, depth: 320 }
    assert_equal [320.0, 720.0], KitchenCrafter::DrawTool.footprint(wall_shelf)
  end

  def test_tool_normalizes_appliance_dimensions_before_planning_and_preview
    source = { category: 'Accessories', front: :freestanding_fridge_bottom_freezer_595,
               width: 695, height: 2100, depth: 700 }
    tool = run_tool(source)
    # The fridge keeps its 50 mm ventilation gap each side, as in a planned kitchen.
    assert_equal [695.0] * 3, tool.send(:plan_for, 2300, nil)
    spec = tool.instance_variable_get(:@spec)
    assert_equal [595.0, 1900.0, 650.0], spec.values_at(:width, :height, :depth)
    assert_equal 695, source[:width], 'the selected catalog spec must not be mutated'
  end

  class StopModel
    attr_reader :tool_changes
    def initialize; @tool_changes = []; end
    def select_tool(tool); @tool_changes << tool; end
  end

  class ActiveDrawTool
    attr_reader :model
    def initialize(model); @model = model; end
    def active?; true; end
  end

  def test_stop_does_not_cancel_a_tool_in_another_model
    owner = StopModel.new
    other = StopModel.new
    previous = DT.tool
    DT.tool = ActiveDrawTool.new(owner)
    refute DT.stop(other)
    assert_empty other.tool_changes
    assert_empty owner.tool_changes
    assert DT.stop(owner)
    assert_equal [nil], owner.tool_changes
  ensure
    DT.tool = previous
  end

  def test_tool_keeps_ordinary_cabinets_flexible
    tool = run_tool(front: :door, width: 600)
    assert_equal [575.0] * 4, tool.send(:plan_for, 2300, nil)
  end

  def run_tool(overrides)
    spec = { category: 'Base', front: :door, width: 600,
             height: 880, depth: 619 }.merge(overrides)
    DT::Tool.new(nil, spec: spec, style: 'scandi', opts: {})
  end

  # The drawn line is the back of the run: unflipped cabinets stand on the
  # right of travel with their local front (y = 0) one depth away from it.
  def test_module_frame_puts_the_back_on_the_drawn_line
    frame = DT.module_frame([10.0, 20.0], [1.0, 0.0], 600.0, 600.0, false, 560.0)
    assert_equal [610.0, -540.0], frame[:origin]
    assert_equal [1.0, 0.0], frame[:x]
    assert_equal [0.0, 1.0], frame[:y]
    back_y = frame[:origin][1] + frame[:y][1] * 560.0
    assert_in_delta 20.0, back_y, 1e-9
  end

  def test_module_frame_flip_stands_the_run_on_the_other_side_without_mirroring
    frame = DT.module_frame([0.0, 0.0], [1.0, 0.0], 0.0, 600.0, true, 560.0)
    assert_equal [600.0, 560.0], frame[:origin]
    assert_equal [-1.0, 0.0], frame[:x]
    assert_equal [0.0, -1.0], frame[:y]
    back_y = frame[:origin][1] + frame[:y][1] * 560.0
    assert_in_delta 0.0, back_y, 1e-9
    # Right-handed: x cross y points up, so the component is not mirrored.
    cross = frame[:x][0] * frame[:y][1] - frame[:x][1] * frame[:y][0]
    assert_operator cross, :>, 0
  end

  def test_module_frame_without_depth_keeps_the_front_corner_on_the_line
    frame = DT.module_frame([0.0, 0.0], [1.0, 0.0], 0.0, 600.0, false)
    assert_equal [0.0, 0.0], frame[:origin]
  end

  def test_module_frame_follows_a_diagonal_run
    s = Math.sqrt(0.5)
    frame = DT.module_frame([0.0, 0.0], [s, s], 100.0, 600.0, false, 500.0)
    assert_in_delta 100 * s + 500 * s, frame[:origin][0], 1e-9
    assert_in_delta 100 * s - 500 * s, frame[:origin][1], 1e-9
    assert_in_delta(-s, frame[:y][0], 1e-9)
    assert_in_delta s, frame[:y][1], 1e-9
  end

  def test_hinge_helpers_toggle_and_default_to_left
    assert_equal 'left', DT.normalize_hinge(nil)
    assert_equal 'left', DT.normalize_hinge('bogus')
    assert_equal 'right', DT.normalize_hinge('right')
    assert_equal 'right', DT.other_hinge('left')
    assert_equal 'left', DT.other_hinge('right')
    assert_equal 'right', DT.other_hinge(nil)
  end

  def test_hinged_fronts_are_doors_not_drawers
    assert DT.hinged_front?('door')
    assert DT.hinged_front?(:glass_door)
    refute DT.hinged_front?('drawers')
    refute DT.hinged_front?('oven_housing')
  end

  def test_swing_mark_points_at_the_hinge_side
    left = DT.swing_segments(600, 720, 'left')
    right = DT.swing_segments(600, 720, 'right')
    assert_equal 2, left.length
    # The apex (shared point) sits on the hinge side.
    assert_operator left[0][1][0], :<, 300
    assert_operator right[0][1][0], :>, 300
    assert_in_delta 360.0, left[0][1][1], 1e-9
  end

  def test_swing_mark_for_two_doors_hinges_on_the_outer_sides
    segs = DT.swing_segments(800, 720, 'right', 2)
    assert_equal 4, segs.length
    assert_operator segs[0][1][0], :<, 200
    assert_operator segs[2][1][0], :>, 600
    assert_equal [], DT.swing_segments(0, 720, 'left')
  end

  def test_arrow_keys_have_fallback_codes
    assert_equal 37, DT::KEY_LEFT unless defined?(VK_LEFT)
    assert_equal 40, DT::KEY_DOWN unless defined?(VK_DOWN)
    refute_equal DT::KEY_UP, DT::KEY_LEFT
  end
end

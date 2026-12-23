require 'minitest/autorun'
require 'minitest/mock' # Object#stub; Minitest 6 moved it to the minitest-mock gem

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/line_preview'
require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_recipe'
require 'kitchen_crafter/layout_openings'
require 'kitchen_crafter/planning_request'
require 'kitchen_crafter/layout_upper_planner'
require 'kitchen_crafter/layout_l_planner'
require 'kitchen_crafter/layout_migration'
require 'kitchen_crafter/layout_validator'
require 'kitchen_crafter/layout_planner'
require 'kitchen_crafter/worktop_planner'
require 'kitchen_crafter/layout_builder'

class LinePreviewTest < Minitest::Test
  Projection = KitchenCrafter::LinePreview::RecipeProjection

  class FakeSelection
    def initialize(entities = [])
      @entities = entities.dup
    end

    def to_a
      @entities.dup
    end

    def clear
      @entities.clear
    end

    def add(entity)
      @entities << entity unless @entities.include?(entity)
    end

    def remove(entity)
      @entities.delete(entity)
    end
  end

  class FakeModel
    attr_reader :selection, :bounds, :tools, :selected_tools

    def initialize(selection, active_tool_id = nil, active_tool_name = nil)
      @selection = selection
      @bounds = Geom::BoundingBox.new
      @tools = FakeTools.new(active_tool_id, active_tool_name)
      @selected_tools = []
    end

    def select_tool(tool)
      @selected_tools << tool
      tool
    end
  end

  class FakeView
    def invalidate
      true
    end
  end

  class FakeTools
    attr_accessor :active_tool_id, :active_tool_name

    def initialize(active_tool_id = nil, active_tool_name = nil)
      @active_tool_id = active_tool_id
      @active_tool_name = active_tool_name
    end
  end

  class FakeOverlayState
    attr_accessor :enabled

    def initialize(enabled = true)
      @enabled = enabled
    end

    def enabled?
      @enabled
    end
  end

  class DrawView
    attr_reader :draw_calls, :draw2d_calls, :text_calls

    def initialize
      @draw_calls = []
      @draw2d_calls = []
      @text_calls = []
    end

    def vpwidth
      1000
    end

    def vpheight
      700
    end

    def drawing_color=(_color)
      true
    end

    def line_width=(_width)
      true
    end

    def draw(primitive, points)
      @draw_calls << [primitive, points]
    end

    def draw2d(primitive, points)
      @draw2d_calls << [primitive, points]
    end

    def draw_text(point, text, options = {})
      @text_calls << [point, text, options]
    end
  end

  class FakeEdge < Sketchup::Edge
    attr_accessor :parent
  end

  class FakePickHelper
    def initialize(edge)
      @edge = edge
    end

    def do_pick(_x, _y)
      true
    end

    def count
      1
    end

    def leaf_at(_index)
      @edge
    end
  end

  class PickView
    def initialize(edge)
      @helper = FakePickHelper.new(edge)
    end

    def pick_helper
      @helper
    end
  end

  def recipe
    {
      'build_settings' => {
        'resolved_dimensions' => {
          'base_height_mm' => 880,
          'worktop_thickness_mm' => 20,
          'cabinet_depth_mm' => 619
        }
      },
      'runs' => [{
        'id' => 'A', 'origin_mm' => [100, 200], 'direction' => [1, 0],
        'room_facing_normal' => [0, -1], 'clear_length_mm' => 1800,
        'levels' => {
          'base' => {
            'cabinet_depth_mm' => 619,
            'module_ids_start_to_end' => %w[A1 A2 A3]
          },
          'wall' => {
            'mount_height_mm' => 1480,
            'spans_mm' => [[0, 1200]],
            'module_ids_start_to_end' => ['W1']
          }
        }
      }],
      'modules' => [
        { 'id' => 'A1', 'level' => 'base', 'kind' => 'storage',
          'front' => 'door', 'width_mm' => 600, 'height_mm' => 880,
          'depth_mm' => 619, 'drawers' => 0 },
        { 'id' => 'A2', 'level' => 'tall', 'kind' => 'tall',
          'front' => 'pantry', 'width_mm' => 600, 'height_mm' => 2080,
          'depth_mm' => 619, 'drawers' => 0 },
        { 'id' => 'A3', 'level' => 'base', 'kind' => 'storage',
          'front' => 'drawers', 'width_mm' => 600, 'height_mm' => 880,
          'depth_mm' => 619, 'drawers' => 3 },
        { 'id' => 'W1', 'level' => 'wall', 'kind' => 'storage',
          'front' => 'door', 'width_mm' => 1200, 'height_mm' => 600,
          'depth_mm' => 389, 'drawers' => 0 }
      ]
    }
  end

  def test_projection_places_base_and_wall_envelopes_on_run_axes
    projected = Projection.build(recipe)
    a1 = projected[:cabinets].find { |entry| entry[:id] == 'A1' }
    a3 = projected[:cabinets].find { |entry| entry[:id] == 'A3' }
    wall = projected[:cabinets].find { |entry| entry[:id] == 'W1' }

    assert_equal [100.0, 200.0, 0.0], a1[:box][:faces].first.first
    assert_equal [1300.0, 200.0, 0.0], a3[:box][:faces].first.first
    # Wall cabinets move away from the room by base depth - wall depth.
    assert_equal [100.0, 430.0, 1480.0], wall[:box][:faces].first.first
    assert_equal 4, a1[:box][:faces].first.length
    assert_equal 12, a1[:box][:edges].length
  end

  def test_custom_rows_survive_projection_and_draw_plinth_adjusted_seams
    source = Marshal.load(Marshal.dump(recipe))
    source['build_settings']['resolved_dimensions']['plinth_height_mm'] = 80
    cabinet_source = source['modules'].detect { |entry| entry['id'] == 'A1' }
    cabinet_source['front'] = 'custom'
    cabinet_source['rows'] = [
      { 'type' => 'drawer', 'height' => 200 },
      { 'type' => 'door', 'height' => 600, 'shelves' => 1 }
    ]

    cabinet = Projection.build(source)[:cabinets].detect { |entry| entry[:id] == 'A1' }
    assert_equal [{ type: 'drawer', height: 200.0 },
                  { type: 'door', height: 600.0, shelves: 1 }],
                 cabinet[:rows]
    assert_in_delta 80.0, cabinet[:plinth_height_mm], 0.001
    assert_equal [680.0 / 880.0],
                 KitchenCrafter::LinePreview.front_row_seam_fractions(cabinet)

    view = DrawView.new
    KitchenCrafter::LinePreview.draw_front_details(view, cabinet)
    points = view.draw_calls.last[1]
    seam = points.each_slice(2).detect do |left, right|
      (left.z - (680.0 * KitchenCrafter::Builder::MM)).abs < 0.0001 &&
        (right.z - left.z).abs < 0.0001
    end
    refute_nil seam, 'drawer/door seam was drawn from the cabinet floor instead of the plinth'
  end

  def test_tall_modules_break_non_seamless_worktop_preview
    projected = Projection.build(recipe)

    assert_equal 2, projected[:surfaces].length
    assert_equal [100.0, 180.0, 880.0],
                 projected[:surfaces].first[:box][:faces].first.first
    assert_equal [1300.0, 180.0, 880.0],
                 projected[:surfaces].last[:box][:faces].first.first
  end

  def test_seamless_worktop_breaks_at_freestanding_appliances
    source = recipe
    source['build_settings']['seamless_worktop'] = true
    source['runs'][0]['levels']['base']['module_ids_start_to_end'] =
      %w[A1 A2 A3]
    source['modules'] = [
      { 'id' => 'A1', 'level' => 'base', 'kind' => 'storage',
        'front' => 'door', 'width_mm' => 600, 'height_mm' => 880,
        'depth_mm' => 619 },
      { 'id' => 'A2', 'level' => 'base', 'kind' => 'oven',
        'front' => 'freestanding_cooker_600', 'width_mm' => 600,
        'height_mm' => 900, 'depth_mm' => 600 },
      { 'id' => 'A3', 'level' => 'base', 'kind' => 'storage',
        'front' => 'door', 'width_mm' => 600, 'height_mm' => 880,
        'depth_mm' => 619 }
    ]

    projected = Projection.build(source)
    spans = projected[:surfaces].map do |surface|
      xs = surface[:box][:faces].flatten(1).map(&:first)
      [xs.min, xs.max]
    end

    assert_equal [[100.0, 700.0], [1300.0, 1900.0]], spans
  end

  def test_open_entries_are_visual_gaps_and_do_not_create_cabinet_envelopes
    source = recipe
    source['modules'][0]['kind'] = 'open'
    source['modules'][0]['front'] = 'open'
    projected = Projection.build(source)

    refute projected[:cabinets].any? { |entry| entry[:id] == 'A1' }
    # The cursor still advances, so the next real cabinet stays in its recipe
    # position instead of sliding into the deliberate opening.
    a3 = projected[:cabinets].find { |entry| entry[:id] == 'A3' }
    assert_equal [1300.0, 200.0, 0.0], a3[:box][:faces].first.first
  end

  def test_projection_does_not_mutate_the_recipe
    source = Marshal.load(Marshal.dump(recipe))
    Projection.build(source)

    assert_equal recipe, source
  end

  def test_sink_and_cooktop_are_visible_in_the_projection
    source = recipe
    source['modules'][0]['kind'] = 'sink'
    source['modules'][0]['fixture_model'] = {
      'id' => KitchenCrafter::Builder::APRON_CERAMIC_SINK_MODEL,
      'source' => 'module_override'
    }
    source['modules'][2]['level'] = 'base'
    source['modules'][2]['kind'] = 'oven'
    source['modules'][2]['height_mm'] = 880
    source['modules'][2]['cooktop_model'] = { 'id' => 'generic_hob_600' }

    projected = Projection.build(source)

    assert_equal %w[cooktop oven sink], projected[:fixtures].map { |item| item[:kind] }.sort
    assert projected[:fixtures].all? { |item| item[:polygon].length == 4 }
    assert projected[:fixtures].all? { |item| !item[:lines].empty? }
  end

  def test_double_sink_projection_shows_two_rounded_bowls_and_drains
    source = recipe
    source['modules'][0]['kind'] = 'sink'
    source['modules'][0]['width_mm'] = 800
    source['modules'][0]['fixture_model'] = {
      'id' => KitchenCrafter::Builder::QUARTZ_DOUBLE_SINK_MODEL,
      'source' => 'module_override'
    }

    projected = Projection.build(source)
    sink = projected[:fixtures].find { |item| item[:kind] == 'sink' }

    refute_nil sink
    assert_equal 2, sink[:bowl_outlines].length
    assert sink[:bowl_outlines].all? { |outline| outline.length >= 48 }
    # Each rounded outline contributes its own drain circle in addition to the
    # continuous cutout and the faucet detail.
    assert_operator sink[:lines].length, :>=, 160
  end

  def test_large_auto_cleanup_is_complete_in_the_native_projection
    request = KitchenCrafter::PlanningRequest.normalize(
      'seed' => 42,
      'layout_preferences' => { 'sink_selection' => 'auto' },
      'runs' => [{ 'id' => 'A', 'kind' => 'wall',
                   'clear_length_mm' => 4200,
                   'room_facing_normal_status' => 'user_confirmed' }]
    )
    projected = Projection.build(KitchenCrafter::LayoutPlanner.generate(request))
    kinds = projected[:fixtures].map { |item| item[:kind] }
    sink = projected[:fixtures].detect { |item| item[:kind] == 'sink' }

    assert_includes kinds, 'dishwasher'
    assert_includes kinds, 'sink'
    assert_includes kinds, 'cooktop'
    assert_includes kinds, 'oven'
    assert_operator sink[:lines].length, :>=, 14,
                    'the double-bowl divider and faucet must be visible in native preview'
  end

  def test_fixed_appliances_are_visible_in_the_projection
    source = recipe
    source['runs'][0]['clear_length_mm'] = 6000
    source['runs'][0]['levels']['base']['module_ids_start_to_end'] =
      %w[O1 D1 R1 L1 C1 F1]
    source['modules'] = [
      { 'id' => 'O1', 'level' => 'base', 'kind' => 'oven',
        'front' => 'oven_housing', 'width_mm' => 600, 'height_mm' => 880,
        'depth_mm' => 619,
        'appliance_model' => { 'id' => 'generic_oven_600' } },
      { 'id' => 'D1', 'level' => 'base', 'kind' => 'dishwasher',
        'front' => 'built_in_dishwasher_598', 'width_mm' => 600,
        'height_mm' => 900, 'depth_mm' => 619 },
      { 'id' => 'R1', 'level' => 'base', 'kind' => 'refrigeration',
        'front' => 'under_counter_fridge', 'width_mm' => 600,
        'height_mm' => 880, 'depth_mm' => 619 },
      { 'id' => 'L1', 'level' => 'base', 'kind' => 'laundry',
        'front' => 'freestanding_washing_machine_600', 'width_mm' => 600,
        'height_mm' => 850, 'depth_mm' => 659 },
      { 'id' => 'C1', 'level' => 'base', 'kind' => 'oven',
        'front' => 'freestanding_cooker_600', 'width_mm' => 600,
        'height_mm' => 900, 'depth_mm' => 600 },
      { 'id' => 'F1', 'level' => 'base', 'kind' => 'refrigeration',
        'front' => 'freestanding_fridge_836', 'width_mm' => 936,
        'height_mm' => 1780, 'depth_mm' => 702 },
      { 'id' => 'W1', 'level' => 'wall', 'kind' => 'hood',
        'front' => 'wall_mounted_hood_598', 'width_mm' => 600,
        'height_mm' => 630, 'depth_mm' => 471 }
    ]
    source['runs'][0]['levels']['wall']['module_ids_start_to_end'] = ['W1']
    source['runs'][0]['levels']['wall']['spans_mm'] = [[0, 1200]]

    projected = Projection.build(source)
    kinds = projected[:fixtures].map { |item| item[:kind] }

    assert_equal 2, kinds.count { |kind| kind == 'oven' }
    assert_equal 1, kinds.count { |kind| kind == 'cooktop' },
                 'a built-in oven host should show its attached stove'
    assert_includes kinds, 'dishwasher'
    assert_includes kinds, 'refrigeration'
    assert_includes kinds, 'laundry'
    assert_includes kinds, 'hood'
    appliance_fixtures = projected[:fixtures].reject do |item|
      %w[sink cooktop].include?(item[:kind])
    end
    assert appliance_fixtures.all? { |item| item[:polygon].length == 4 }
    assert appliance_fixtures.all? { |item| !item[:outline].empty? }
    assert appliance_fixtures.all? { |item| !item[:lines].empty? }
  end

  def test_integrated_fridge_native_preview_keeps_fixed_door_datums_at_both_catalog_heights
    [2080, 2280].product([80, 120]).each do |height, plinth|
      source = recipe
      source['build_settings']['resolved_dimensions']['plinth_height_mm'] = plinth
      entry = source['modules'][1]
      entry.merge!('kind' => 'refrigeration', 'front' => 'fridge_freezer',
                   'height_mm' => height,
                   'appliance_model' => { 'id' => 'integrated_fridge_freezer_540' })
      fixture = Projection.build(source)[:fixtures].find { |item| item[:module_id] == 'A2' }
      assert_equal 'integrated_refrigeration', fixture[:detail_kind]
      assert_equal 'integrated_fridge_freezer_540', fixture[:model]
      assert_equal [600].map { |offset| offset + plinth },
                   fixture[:lines].each_slice(2).map { |line| line.first[2] }
      assert fixture[:lines].each_slice(2).all? { |line| line.first[2] == line.last[2] },
             'A single integrated fridge must not get a double-door centre seam'
    end
  end

  def test_integrated_hood_projection_sits_in_lower_section_of_wall_host
    source = recipe
    source['runs'][0]['levels']['wall']['spans_mm'] = [[0, 600]]
    wall = source['modules'].detect { |entry| entry['id'] == 'W1' }
    wall['kind'] = 'hood'
    wall['front'] = 'integrated_hood_600'
    wall['width_mm'] = 600
    wall['height_mm'] = 800
    wall['hood_model'] = { 'id' => 'generic_hood_wall_low' }

    projected = Projection.build(source)
    hood = projected[:fixtures].detect { |entry| entry[:kind] == 'hood' }

    refute_nil hood
    elevations = hood[:polygon].map { |point| point[2] }
    assert_in_delta 1482.0, elevations.min, 0.001
    assert_in_delta 1727.0, elevations.max, 0.001
    assert_operator elevations.max, :<, 1880.0,
                    'the integrated extractor belongs below the host midpoint'
  end

  def test_arrow_keys_route_layout_and_line_orientation_cycles
    tool = KitchenCrafter::LinePreview::Tool.new(FakeModel.new(FakeSelection.new))
    calls = []
    layout = lambda do |delta, _model|
      calls << [:layout, delta]
      true
    end
    orientation = lambda do |delta, _model|
      calls << [:orientation, delta]
      true
    end
    confirm = lambda do |_model|
      calls << [:confirm]
      true
    end

    KitchenCrafter::LinePreview.stub(:cycle_layout, layout) do
      KitchenCrafter::LinePreview.stub(:cycle_orientation, orientation) do
        KitchenCrafter::LinePreview.stub(:confirm_selection, confirm) do
          tool.onKeyDown(KitchenCrafter::LinePreview::KEY_LEFT, 0, 0, FakeView.new)
          tool.onKeyDown(KitchenCrafter::LinePreview::KEY_RIGHT, 0, 0, FakeView.new)
          tool.onKeyDown(KitchenCrafter::LinePreview::KEY_UP, 0, 0, FakeView.new)
          tool.onKeyDown(KitchenCrafter::LinePreview::KEY_DOWN, 0, 0, FakeView.new)
          tool.onKeyDown(KitchenCrafter::LinePreview::KEY_RETURN, 0, 0, FakeView.new)
        end
      end
    end

    assert_equal [[:layout, -1], [:layout, 1], [:orientation, -1],
                  [:orientation, 1],
                  [:confirm]], calls
  end

  def test_camera_tool_deactivation_keeps_preview_state_for_orbit
    preview = KitchenCrafter::LinePreview
    model = FakeModel.new(
      FakeSelection.new,
      KitchenCrafter::LinePreview::CAMERA_TOOL_IDS.first
    )
    tool = KitchenCrafter::LinePreview::Tool.new(model)
    plan = { cabinets: [{ id: 'preview' }] }
    saved = {}
    %i[@active @model @tool @plan @overlay @overlay_model].each do |name|
      saved[name] = preview.instance_variable_get(name)
    end
    preview.instance_variable_set(:@active, true)
    preview.instance_variable_set(:@model, model)
    preview.instance_variable_set(:@tool, tool)
    preview.instance_variable_set(:@plan, plan)
    preview.instance_variable_set(:@overlay, nil)
    preview.instance_variable_set(:@overlay_model, nil)

    assert tool.deactivate(FakeView.new)
    assert preview.active?, 'orbit must not turn off the line preview'
    assert_same tool, preview.instance_variable_get(:@tool)
    assert_same plan, preview.instance_variable_get(:@plan)
  ensure
    if saved
      saved.each do |name, value|
        preview.instance_variable_set(name, value)
      end
    end
  end

  def test_reactivate_returns_arrow_keys_to_picker_after_persistent_orbit
    preview = KitchenCrafter::LinePreview
    model = FakeModel.new(
      FakeSelection.new,
      KitchenCrafter::LinePreview::CAMERA_TOOL_IDS.first
    )
    tool = KitchenCrafter::LinePreview::Tool.new(model)
    saved = {}
    %i[@active @model @tool].each do |name|
      saved[name] = preview.instance_variable_get(name)
    end
    preview.instance_variable_set(:@active, true)
    preview.instance_variable_set(:@model, model)
    preview.instance_variable_set(:@tool, tool)

    assert preview.reactivate(model)
    assert_equal [tool], model.selected_tools
  ensure
    if saved
      saved.each do |name, value|
        preview.instance_variable_set(name, value)
      end
    end
  end

  def test_disabled_viewport_overlay_falls_back_to_tool_drawing
    preview = KitchenCrafter::LinePreview
    saved = preview.instance_variable_get(:@overlay)
    overlay = FakeOverlayState.new(false)
    preview.instance_variable_set(:@overlay, overlay)

    refute preview.overlay_drawing?, 'new overlays start disabled in SketchUp'
    assert preview.enable_viewport_overlay(overlay)
    assert preview.overlay_drawing?
    overlay.enabled = false
    refute preview.overlay_drawing?
  ensure
    preview.instance_variable_set(:@overlay, saved) if preview
  end

  def test_enter_uses_native_generation_without_opening_configurator
    preview = KitchenCrafter::LinePreview
    model = FakeModel.new(FakeSelection.new)
    calls = []
    had_main = KitchenCrafter.const_defined?(:Main, false)
    old_main = KitchenCrafter.const_get(:Main) if had_main
    had_status_writer = Sketchup.respond_to?(:status_text=)
    unless had_status_writer
      Sketchup.define_singleton_method(:status_text=) { |_value| true }
    end

    fake_main = Module.new
    fake_main.define_singleton_method(:preview_dialog_ready?) { false }
    fake_main.define_singleton_method(:build_auto_from_preview) do |*args|
      calls << args
      true
    end
    fake_main.define_singleton_method(:open_configurator_from_preview) do |_action|
      raise 'native Enter must not open the Configurator'
    end
    KitchenCrafter.send(:remove_const, :Main) if had_main
    KitchenCrafter.const_set(:Main, fake_main)

    saved = {}
    %i[@active @external_controlled @model @seed @style_index @base_storage_front
       @hide_interior @room_side_flipped].each do |name|
      saved[name] = preview.instance_variable_get(name)
    end
    preview.instance_variable_set(:@active, true)
    preview.instance_variable_set(:@external_controlled, false)
    preview.instance_variable_set(:@model, model)
    preview.instance_variable_set(:@seed, 7)
    preview.instance_variable_set(:@style_index, 1)
    preview.instance_variable_set(:@base_storage_front, 'drawer_door')
    preview.instance_variable_set(:@hide_interior, true)
    preview.instance_variable_set(:@room_side_flipped, true)

    confirmed = if Sketchup.respond_to?(:active_model)
                  Sketchup.stub(:active_model, model) do
                    preview.confirm_selection(model)
                  end
                else
                  preview.confirm_selection(model)
                end
    assert confirmed
    assert_equal 1, calls.length
    assert_equal ['smooth', 7, true, model, nil, 'drawer_door', true], calls.first
  ensure
    if saved
      saved.each do |name, value|
        preview.instance_variable_set(name, value)
      end
    end
    if had_main
      KitchenCrafter.send(:remove_const, :Main)
      KitchenCrafter.const_set(:Main, old_main)
    elsif KitchenCrafter.const_defined?(:Main, false)
      KitchenCrafter.send(:remove_const, :Main)
    end
    unless had_status_writer
      Sketchup.singleton_class.send(:remove_method, :status_text=)
    end
  end

  def test_delayed_generation_is_discarded_after_the_preview_session_changes
    preview = KitchenCrafter::LinePreview
    model = FakeModel.new(FakeSelection.new)
    replacement_model = FakeModel.new(FakeSelection.new)
    calls = []
    timers = []
    had_ui = Object.const_defined?(:UI, false)
    ui = had_ui ? UI : Object.const_set(:UI, Module.new)
    old_timer = ui.method(:start_timer) if ui.respond_to?(:start_timer)

    had_main = KitchenCrafter.const_defined?(:Main, false)
    old_main = KitchenCrafter.const_get(:Main) if had_main
    fake_main = Module.new
    fake_main.define_singleton_method(:preview_dialog_ready?) { false }
    fake_main.define_singleton_method(:build_auto_from_preview) do |*args|
      calls << args
      true
    end
    KitchenCrafter.send(:remove_const, :Main) if had_main
    KitchenCrafter.const_set(:Main, fake_main)
    ui.define_singleton_method(:start_timer) do |_delay, _repeat, &block|
      timers << block
      timers.length
    end

    had_status_writer = Sketchup.respond_to?(:status_text=)
    unless had_status_writer
      Sketchup.define_singleton_method(:status_text=) { |_value| true }
    end

    saved = {}
    %i[@active @external_controlled @model @seed @style_index
       @base_storage_front @hide_interior @room_side_flipped
       @session_generation @generation_in_progress].each do |name|
      saved[name] = preview.instance_variable_get(name)
    end
    preview.instance_variable_set(:@active, true)
    preview.instance_variable_set(:@external_controlled, false)
    preview.instance_variable_set(:@model, model)
    preview.instance_variable_set(:@seed, 1)
    preview.instance_variable_set(:@style_index, 0)
    preview.instance_variable_set(:@base_storage_front, 'drawers')
    preview.instance_variable_set(:@hide_interior, true)
    preview.instance_variable_set(:@room_side_flipped, false)
    preview.instance_variable_set(:@session_generation, 10)
    preview.instance_variable_set(:@generation_in_progress, false)

    confirmed = if Sketchup.respond_to?(:active_model)
                  Sketchup.stub(:active_model, model) do
                    preview.confirm_selection(model)
                  end
                else
                  preview.confirm_selection(model)
                end
    assert confirmed
    assert_equal 1, timers.length

    # A new model/session supersedes the queued callback and is already
    # showing its own generation state. The stale callback must not build into
    # the new model or clear that new state.
    preview.instance_variable_set(:@model, replacement_model)
    preview.instance_variable_set(:@session_generation, 11)
    preview.instance_variable_set(:@generation_in_progress, true)
    refute timers.shift.call
    assert_empty calls
    assert preview.instance_variable_get(:@generation_in_progress)
  ensure
    if saved
      saved.each { |name, value| preview.instance_variable_set(name, value) }
    end
    if old_timer
      ui.define_singleton_method(:start_timer) { |*args, &block| old_timer.call(*args, &block) }
    elsif ui && ui.respond_to?(:start_timer)
      (class << ui; self; end).send(:remove_method, :start_timer)
    end
    Object.send(:remove_const, :UI) if !had_ui && Object.const_defined?(:UI, false)
    if had_main
      KitchenCrafter.send(:remove_const, :Main)
      KitchenCrafter.const_set(:Main, old_main)
    elsif KitchenCrafter.const_defined?(:Main, false)
      KitchenCrafter.send(:remove_const, :Main)
    end
    unless had_status_writer
      (class << Sketchup; self; end).send(:remove_method, :status_text=)
    end
  end

  def test_delayed_generation_clears_busy_state_when_active_model_changes
    preview = KitchenCrafter::LinePreview
    model = FakeModel.new(FakeSelection.new)
    calls = []
    timers = []
    had_ui = Object.const_defined?(:UI, false)
    ui = had_ui ? UI : Object.const_set(:UI, Module.new)
    old_timer = ui.method(:start_timer) if ui.respond_to?(:start_timer)

    had_main = KitchenCrafter.const_defined?(:Main, false)
    old_main = KitchenCrafter.const_get(:Main) if had_main
    fake_main = Module.new
    fake_main.define_singleton_method(:preview_dialog_ready?) { false }
    fake_main.define_singleton_method(:build_auto_from_preview) do |*args|
      calls << args
      true
    end
    KitchenCrafter.send(:remove_const, :Main) if had_main
    KitchenCrafter.const_set(:Main, fake_main)
    ui.define_singleton_method(:start_timer) do |_delay, _repeat, &block|
      timers << block
      timers.length
    end

    had_status_writer = Sketchup.respond_to?(:status_text=)
    Sketchup.define_singleton_method(:status_text=) { |_value| true } unless had_status_writer
    had_active_model = Sketchup.respond_to?(:active_model)
    old_active_model = Sketchup.method(:active_model) if had_active_model
    active_model_value = model
    Sketchup.define_singleton_method(:active_model) { active_model_value }

    saved = {}
    %i[@active @external_controlled @model @seed @style_index
       @base_storage_front @hide_interior @room_side_flipped
       @session_generation @generation_in_progress].each do |name|
      saved[name] = preview.instance_variable_get(name)
    end
    preview.instance_variable_set(:@active, true)
    preview.instance_variable_set(:@external_controlled, false)
    preview.instance_variable_set(:@model, model)
    preview.instance_variable_set(:@seed, 1)
    preview.instance_variable_set(:@style_index, 0)
    preview.instance_variable_set(:@base_storage_front, 'drawers')
    preview.instance_variable_set(:@hide_interior, true)
    preview.instance_variable_set(:@room_side_flipped, false)
    preview.instance_variable_set(:@session_generation, 12)
    preview.instance_variable_set(:@generation_in_progress, false)

    assert preview.confirm_selection(model)
    assert_equal 1, timers.length
    # The callback still belongs to this session, but the active document no
    # longer matches the model that owns it. It must be discarded and release
    # its own busy flag so the session can be used again after returning.
    other_model = FakeModel.new(FakeSelection.new)
    Sketchup.stub(:active_model, other_model) do
      refute timers.shift.call
    end
    assert_empty calls
    refute preview.instance_variable_get(:@generation_in_progress)
  ensure
    if saved
      saved.each { |name, value| preview.instance_variable_set(name, value) }
    end
    if old_timer
      ui.define_singleton_method(:start_timer) { |*args, &block| old_timer.call(*args, &block) }
    elsif ui && ui.respond_to?(:start_timer)
      (class << ui; self; end).send(:remove_method, :start_timer)
    end
    Object.send(:remove_const, :UI) if !had_ui && Object.const_defined?(:UI, false)
    if had_main
      KitchenCrafter.send(:remove_const, :Main)
      KitchenCrafter.const_set(:Main, old_main)
    elsif KitchenCrafter.const_defined?(:Main, false)
      KitchenCrafter.send(:remove_const, :Main)
    end
    (class << Sketchup; self; end).send(:remove_method, :status_text=) unless had_status_writer
    if had_active_model
      Sketchup.define_singleton_method(:active_model) { old_active_model.call }
    else
      (class << Sketchup; self; end).send(:remove_method, :active_model)
    end
  end

  def test_configurator_layers_and_opacity_are_normalized_for_the_overlay
    preview = KitchenCrafter::LinePreview
    layers = preview.normalized_layers(
      'base' => false, 'wall' => true, 'worktops' => false,
      'fixtures' => true
    )
    preview.instance_variable_set(:@layers, layers)
    preview.instance_variable_set(:@opacity, preview.normalized_opacity(0.5))

    refute preview.cabinet_visible?({ level: 'base' })
    assert preview.cabinet_visible?({ level: 'wall' })
    refute preview.layer_visible?(:worktops)
    assert preview.layer_visible?(:fixtures)
    assert_equal 19, preview.viewport_color(preview::GHOST_FILL).alpha
    assert_equal 255,
                 preview.viewport_color(preview::SELECTED_LINE, false).alpha
    assert_equal 0.1, preview.normalized_opacity(0)
    assert_equal 1.0, preview.normalized_opacity(4)
  ensure
    preview.instance_variable_set(:@layers, preview::DEFAULT_LAYERS.dup)
    preview.instance_variable_set(:@opacity, preview::DEFAULT_OPACITY)
  end

  def test_configurator_layer_string_booleans_keep_legacy_visibility
    preview = KitchenCrafter::LinePreview
    layers = preview.normalized_layers(
      'base' => 'false', 'wall' => 'true', 'worktops' => '0',
      'fixtures' => 'yes'
    )

    assert_equal({ base: false, wall: true, worktops: false, fixtures: true }, layers)
  end

  def test_configurator_seed_bridge_rejects_fractional_and_non_finite_values
    preview = KitchenCrafter::LinePreview
    assert_equal 7, preview.normalized_seed('7')
    assert_equal 7, preview.normalized_seed(7.0)
    [2.5, Float::NAN, Float::INFINITY, -Float::INFINITY].each do |value|
      assert_raises(ArgumentError) { preview.normalized_seed(value) }
    end
  end

  def test_base_storage_front_preference_uses_sketchup_defaults
    preview = KitchenCrafter::LinePreview
    stored = 'doors'
    writes = []
    old_read = Sketchup.method(:read_default) if Sketchup.respond_to?(:read_default)
    old_write = Sketchup.method(:write_default) if Sketchup.respond_to?(:write_default)
    saved_preferred = preview.instance_variable_get(:@preferred_base_storage_front)
    saved_current = preview.instance_variable_get(:@base_storage_front)
    Sketchup.define_singleton_method(:read_default) do |_section, _key, _fallback|
      stored
    end
    Sketchup.define_singleton_method(:write_default) do |section, key, value|
      writes << [section, key, value]
    end
    preview.instance_variable_set(:@preferred_base_storage_front, nil)
    preview.instance_variable_set(:@base_storage_front, nil)

    assert_equal 'doors', preview.preferred_base_storage_front
    assert preview.remember_base_storage_front('drawer_door')
    assert_equal [['KitchenCrafter', 'native_base_storage_front', 'drawer_door']], writes
    assert_equal 'drawer_door', preview.current_base_storage_front
    refute preview.remember_base_storage_front('curtains')

    stored = 'curtains'
    preview.instance_variable_set(:@preferred_base_storage_front, nil)
    preview.instance_variable_set(:@base_storage_front, nil)
    assert_equal 'drawers', preview.preferred_base_storage_front
  ensure
    preview.instance_variable_set(:@preferred_base_storage_front, saved_preferred) if preview
    preview.instance_variable_set(:@base_storage_front, saved_current) if preview
    singleton = class << Sketchup; self; end
    if old_read
      Sketchup.define_singleton_method(:read_default) { |*args| old_read.call(*args) }
    elsif Sketchup.respond_to?(:read_default)
      singleton.send(:remove_method, :read_default)
    end
    if old_write
      Sketchup.define_singleton_method(:write_default) { |*args| old_write.call(*args) }
    elsif Sketchup.respond_to?(:write_default)
      singleton.send(:remove_method, :write_default)
    end
  end

  def test_model_detail_preference_uses_sketchup_defaults
    preview = KitchenCrafter::LinePreview
    stored = '0'
    writes = []
    old_read = Sketchup.method(:read_default) if Sketchup.respond_to?(:read_default)
    old_write = Sketchup.method(:write_default) if Sketchup.respond_to?(:write_default)
    saved_preferred = preview.instance_variable_get(:@preferred_hide_interior)
    saved_current = preview.instance_variable_get(:@hide_interior)
    Sketchup.define_singleton_method(:read_default) do |_section, _key, _fallback|
      stored
    end
    Sketchup.define_singleton_method(:write_default) do |section, key, value|
      writes << [section, key, value]
    end
    preview.instance_variable_set(:@preferred_hide_interior, nil)
    preview.instance_variable_set(:@hide_interior, nil)

    refute preview.preferred_hide_interior
    assert preview.remember_hide_interior(true)
    assert_equal [['KitchenCrafter', 'native_hide_interior', true]], writes
    assert preview.current_hide_interior

    stored = 'unexpected'
    preview.instance_variable_set(:@preferred_hide_interior, nil)
    preview.instance_variable_set(:@hide_interior, nil)
    assert_equal true, preview.preferred_hide_interior
  ensure
    preview.instance_variable_set(:@preferred_hide_interior, saved_preferred) if preview
    preview.instance_variable_set(:@hide_interior, saved_current) if preview
    singleton = class << Sketchup; self; end
    if old_read
      Sketchup.define_singleton_method(:read_default) { |*args| old_read.call(*args) }
    elsif Sketchup.respond_to?(:read_default)
      singleton.send(:remove_method, :read_default)
    end
    if old_write
      Sketchup.define_singleton_method(:write_default) { |*args| old_write.call(*args) }
    elsif Sketchup.respond_to?(:write_default)
      singleton.send(:remove_method, :write_default)
    end
  end

  def test_rectangular_overlay_faces_use_quads_without_internal_diagonals
    preview = KitchenCrafter::LinePreview
    box = Projection.box([0.0, 0.0], [1.0, 0.0], [0.0, 1.0],
                         600.0, 619.0, 0.0, 880.0)
    view = DrawView.new

    preview.draw_box(view, box, preview::GHOST_FILL,
                     preview::GHOST_EDGE, preview::GHOST_FRONT)

    primitives = view.draw_calls.map(&:first)
    assert_equal 2, primitives.count { |primitive| primitive == GL_QUADS }
    refute_includes primitives, GL_TRIANGLES
  end

  def test_tool_extents_include_preview_depth_and_height_outside_picked_line
    preview = KitchenCrafter::LinePreview
    model = FakeModel.new(FakeSelection.new)
    mm = KitchenCrafter::Builder::MM
    model.bounds.add(Geom::Point3d.new(100 * mm, 200 * mm, 0),
                     Geom::Point3d.new(1900 * mm, 200 * mm, 0))
    projected = Projection.build(recipe)
    saved = {}
    %i[@plan @extents_plan @plan_extents].each do |name|
      saved[name] = preview.instance_variable_get(name)
    end
    preview.instance_variable_set(:@plan, projected)
    preview.instance_variable_set(:@extents_plan, nil)
    preview.instance_variable_set(:@plan_extents, nil)

    bounds = KitchenCrafter::LinePreview::Tool.new(model).getExtents

    assert bounds.valid?
    assert_in_delta 180 * mm, bounds.min.y, 0.0001
    assert_in_delta 819 * mm, bounds.max.y, 0.0001
    assert_in_delta 2080 * mm, bounds.max.z, 0.0001
  ensure
    if saved
      saved.each do |name, value|
        preview.instance_variable_set(name, value)
      end
    end
  end

  def test_preview_draws_above_the_picked_line_elevation
    preview = KitchenCrafter::LinePreview
    mm = KitchenCrafter::Builder::MM
    source = Marshal.load(Marshal.dump(recipe))
    source['room_input'] = { 'mode' => 'picked_run_edges',
                             'floor_elevation_mm' => 450.0 }
    projected = Projection.build(source)
    a1 = projected[:cabinets].find { |entry| entry[:id] == 'A1' }

    # Projection geometry stays root-local like the built definition ...
    assert_equal 0.0, a1[:box][:faces].first.first[2]
    assert_in_delta 450.0, projected[:floor_elevation_mm], 0.001
    # ... and the drawn preview is lifted onto the line, like the instance.
    bounds = preview.send(:build_plan_extents, projected)
    assert_in_delta 450 * mm, bounds.min.z, 0.0001
    assert_in_delta 2530 * mm, bounds.max.z, 0.0001
  end

  def test_generation_overlay_is_visible_in_screen_space
    preview = KitchenCrafter::LinePreview
    saved = {}
    %i[@active @generation_in_progress @plan @selected_edges @hover_edge].each do |name|
      saved[name] = preview.instance_variable_get(name)
    end
    preview.instance_variable_set(:@active, true)
    preview.instance_variable_set(:@generation_in_progress, true)
    preview.instance_variable_set(:@plan, nil)
    preview.instance_variable_set(:@selected_edges, [])
    preview.instance_variable_set(:@hover_edge, nil)

    view = DrawView.new
    preview.draw(view)

    assert_equal 2, view.draw2d_calls.length
    assert view.draw2d_calls.all? { |primitive, _points| primitive == GL_QUADS }
    assert_equal ['Generating kitchen...',
                  'Creating the layout from highlighted lines'],
                 view.text_calls.map { |_point, text, _options| text }
    assert_equal [305.0, 68.0, 0], view.text_calls.first.first
  ensure
    if saved
      saved.each do |name, value|
        preview.instance_variable_set(name, value)
      end
    end
  end

  def test_line_orientation_notice_names_the_room_side_and_expires
    preview = KitchenCrafter::LinePreview
    model = FakeModel.new(FakeSelection.new)
    saved = {}
    %i[@active @plan @selected_edges @hover_edge @room_side_flipped
       @orientation_index @orientation_notice_label @orientation_notice_until
       @generation_in_progress].each do |name|
      saved[name] = preview.instance_variable_get(name)
    end
    preview.instance_variable_set(:@active, true)
    preview.instance_variable_set(:@plan, nil)
    preview.instance_variable_set(:@selected_edges, [])
    preview.instance_variable_set(:@hover_edge, nil)
    preview.instance_variable_set(:@room_side_flipped, false)
    preview.instance_variable_set(:@orientation_index, 0)
    preview.instance_variable_set(:@generation_in_progress, false)

    KitchenCrafter::LinePreview.stub(:refresh, true) do
      assert preview.cycle_orientation(1, model)
    end
    assert_equal 'direction 2/2 · opposite room side',
                 preview.instance_variable_get(:@orientation_notice_label)

    view = DrawView.new
    preview.draw(view)
    assert_equal ['Line direction 2/2 · opposite room side',
                  '↑/↓ to change line direction'],
                  view.text_calls.map { |_point, text, _options| text }

    preview.instance_variable_set(:@orientation_notice_until, Time.now.to_f - 1.0)
    expired_view = DrawView.new
    preview.draw(expired_view)
    assert_empty expired_view.text_calls
  ensure
    if saved
      saved.each do |name, value|
        preview.instance_variable_set(name, value)
      end
    end
  end

  def test_real_u_projection_keeps_corners_and_cabinets_inside_wall_boundaries
    picked = lambda do |id, origin, direction, length|
      { 'id' => id, 'kind' => 'wall', 'clear_length_mm' => length,
        'origin_mm' => origin, 'direction' => direction,
        'room_facing_normal' => [direction[1], -direction[0]],
        'room_facing_normal_status' => 'user_confirmed',
        'source' => 'picked_edge' }
    end
    request = KitchenCrafter::PlanningRequest.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => KitchenCrafter::LayoutContract.default_pick_tolerances,
      'topology' => { 'label' => 'u', 'line_reference' => 'wall_boundary' },
      'runs' => [picked.call('A', [0, 0], [0, 1], 2600),
                 picked.call('B', [2800, 0], [-1, 0], 2800),
                 picked.call('C', [2800, 2600], [0, -1], 2600)]
    )
    projected = Projection.build(KitchenCrafter::LayoutPlanner.generate(request))

    projected[:cabinets].each do |cabinet|
      points = cabinet[:box][:faces].flatten(1)
      assert points.all? { |point| point[0] >= -0.001 && point[0] <= 2800.001 },
             "#{cabinet[:id]} crossed a selected side wall"
      assert points.all? { |point| point[1] >= -0.001 },
             "#{cabinet[:id]} crossed the selected back wall"
    end
    assert_equal 2, projected[:cabinets].count { |entry|
      entry[:level] == 'base' && entry[:kind] == 'blind_corner'
    }
    assert_equal 2, projected[:cabinets].count { |entry|
      entry[:level] == 'wall' && entry[:kind] == 'blind_corner'
    }
    assert_equal 2, projected[:surfaces].count { |surface|
      surface[:kind] == 'corner_worktop_bridge'
    }
    assert_equal 2, projected[:corner_closures].count { |entry|
      entry[:level] == 'base'
    }
    assert_equal 2, projected[:corner_closures].count { |entry|
      entry[:level] == 'wall'
    }
    assert_includes projected[:fixtures].map { |fixture| fixture[:kind] }, 'sink'
  end

  def test_seamless_u_projection_extends_one_back_slab_into_both_corner_joins
    picked = lambda do |id, origin, direction, length|
      { 'id' => id, 'kind' => 'wall', 'clear_length_mm' => length,
        'origin_mm' => origin, 'direction' => direction,
        'room_facing_normal' => [direction[1], -direction[0]],
        'room_facing_normal_status' => 'user_confirmed',
        'source' => 'picked_edge' }
    end
    request = KitchenCrafter::PlanningRequest.normalize(
      'seed' => 3, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => KitchenCrafter::LayoutContract.default_pick_tolerances,
      'topology' => { 'label' => 'u', 'line_reference' => 'wall_boundary' },
      'runs' => [picked.call('A', [0, 0], [0, 1], 2600),
                 picked.call('B', [2800, 0], [-1, 0], 2800),
                 picked.call('C', [2800, 2600], [0, -1], 2600)]
    )
    document = KitchenCrafter::LayoutPlanner.generate(request)
    document['build_settings']['seamless_worktop'] = true
    document = KitchenCrafter::LayoutRecipe.normalize(document)
    dims = document['build_settings']['resolved_dimensions']
    back = document['runs'].detect do |run|
      KitchenCrafter::LayoutBuilder
        .blind_corner_worktop_connections(document, run, dims).length == 2
    end
    refute_nil back
    connections = KitchenCrafter::LayoutBuilder
                  .blind_corner_worktop_connections(document, back, dims)
    start_connection = connections.detect { |connection| connection[:endpoint] == 'start' }
    end_connection = connections.detect { |connection| connection[:endpoint] == 'end' }
    raw_start = start_connection[:takeoff_mm]
    raw_end = back['clear_length_mm'].to_f - end_connection[:takeoff_mm]
    expected_width = raw_end - raw_start +
                     KitchenCrafter::LayoutBuilder.corner_worktop_bridge_width(
                       document, dims, start_connection
                     ) +
                     KitchenCrafter::LayoutBuilder.corner_worktop_bridge_width(
                       document, dims, end_connection
                     )

    projected = Projection.build(document)
    surface = projected[:surfaces].detect do |entry|
      entry[:kind] == 'worktop' && entry[:run_id] == back['id']
    end
    refute_nil surface
    top = surface[:box][:faces][4]
    projected_width = Math.sqrt(
      ((top[1][0] - top[0][0])**2) + ((top[1][1] - top[0][1])**2)
    )
    assert_in_delta expected_width, projected_width, 0.001
    refute projected[:surfaces].any? { |entry| entry[:kind] == 'corner_worktop_bridge' },
           'seamless mode must fold both corner bridges into the run slab'
  end

  def test_plain_click_keeps_one_selected_edge_and_replaces_other_edges
    first = FakeEdge.new
    second = FakeEdge.new
    selection = FakeSelection.new([first, second])
    model = FakeModel.new(selection)
    tool = KitchenCrafter::LinePreview::Tool.new(model)

    KitchenCrafter::LinePreview.stub(:edge_under, first) do
      tool.onLButtonDown(0, 0, 0, FakeView.new)
    end
    assert_equal [first], selection.to_a

    KitchenCrafter::LinePreview.stub(:edge_under, second) do
      tool.onLButtonDown(0, 0, 0, FakeView.new)
    end
    assert_equal [second], selection.to_a
  end

  def test_edge_picker_compares_the_edge_parent_to_active_entities_parent
    active_parent = Object.new
    edge = FakeEdge.new
    edge.parent = active_parent
    active_entities = Struct.new(:parent).new(active_parent)
    model = Struct.new(:active_entities).new(active_entities)

    assert_same edge, KitchenCrafter::LinePreview.edge_under(
      PickView.new(edge), 20, 30, model
    )
  end

  def test_edge_picker_rejects_edges_outside_the_active_entities_context
    edge = FakeEdge.new
    edge.parent = Object.new
    active_entities = Struct.new(:parent).new(Object.new)
    model = Struct.new(:active_entities).new(active_entities)

    assert_nil KitchenCrafter::LinePreview.edge_under(
      PickView.new(edge), 20, 30, model
    )
  end
end

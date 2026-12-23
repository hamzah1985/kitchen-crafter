require 'minitest/autorun'
require 'minitest/mock' # Object#stub; Minitest 6 moved it to the minitest-mock gem

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/smart_cutouts'

module KitchenCrafter
  module Main
  end
end

class SmartCutoutsTest < Minitest::Test
  CutoutPoint = Struct.new(:x, :y, :z)
  CutoutVertex = Struct.new(:position)
  CutoutBounds = Struct.new(:min, :max)
  CutoutNormal = Struct.new(:x, :y, :z)

  class CutoutFace < Sketchup::Face
    attr_reader :edges, :vertices, :bounds, :normal

    def initialize(vertices, bounds, normal = nil)
      @vertices = vertices
      @bounds = bounds
      @normal = normal
      @edges = []
    end
  end

  EXPECTED_PROFILE_COUNTS = {
    1 => 1,
    2 => 2,
    3 => 2,
    4 => 2,
    5 => 1,
    6 => 1,
    7 => 2
  }.freeze

  PRESET_DIMENSIONS = {
    1 => [560, 500, 200],
    2 => [760, 500, 200],
    3 => [960, 500, 200],
    4 => [1160, 500, 200],
    5 => [560, 500, 220],
    6 => [430, 440, 200],
    7 => [960, 500, 200]
  }.freeze

  def test_schedule_remembers_a_model_change_during_reconcile
    smart = KitchenCrafter::SmartCutouts
    model = Object.new
    old_processing = smart.instance_variable_get(:@processing)
    old_pending = smart.instance_variable_get(:@reschedule_requested)
    old_failed = smart.instance_variable_get(:@failed_reconcile_states)

    smart.instance_variable_set(:@processing, true)
    smart.instance_variable_set(:@reschedule_requested, {})
    smart.instance_variable_set(:@failed_reconcile_states, { model => :failed_state })
    smart.schedule(model)

    assert_equal true, smart.instance_variable_get(:@reschedule_requested)[model]
    assert_equal :failed_state, smart.instance_variable_get(:@failed_reconcile_states)[model],
                 'a callback during our operation must retain the retry-loop guard'
  ensure
    smart.instance_variable_set(:@processing, old_processing)
    smart.instance_variable_set(:@reschedule_requested, old_pending || {})
    smart.instance_variable_set(:@failed_reconcile_states, old_failed || {})
  end

  def test_every_sink_layout_has_valid_cutout_profiles
    EXPECTED_PROFILE_COUNTS.each do |layout, count|
      width, depth, height = PRESET_DIMENSIONS.fetch(layout)
      profiles = KitchenCrafter::Builder.sink_cutout_profiles(
        width, depth, height, layout
      )

      assert_equal count, profiles.length, "layout #{layout}"
      profiles.each do |profile|
        assert_operator profile['width'], :>, 0
        assert_operator profile['depth'], :>, 0
        assert_operator profile['radius'], :>, 0
        assert_operator profile['bowl_depth'], :>, 0
        assert_operator profile['x'], :>=, 0
        assert_operator profile['y'], :>=, 0
        assert_operator profile['x'] + profile['width'], :<=, width
        assert_operator profile['y'] + profile['depth'], :<=, depth
      end
    end
  end

  def test_round_sink_profile_produces_a_closed_circle_approximation
    profile = KitchenCrafter::Builder.sink_cutout_profiles(430, 440, 200, 6).first
    points = KitchenCrafter::SmartCutouts.rounded_profile_points(profile)

    assert_operator points.length, :>=, 24
    assert_operator KitchenCrafter::SmartCutouts.polygon_area(points).abs, :>, 50_000
  end

  def test_realistic_sink_loops_are_smooth_and_keep_the_full_opening_covered
    curved = KitchenCrafter::Builder.sink_superellipse_loop(200, 150, 170, 120, 4.0)
    opening = KitchenCrafter::Builder.sink_rectangular_loop(200, 150, 180, 130)

    assert_equal 32, curved.length
    assert_equal curved.length, opening.length
    assert_in_delta 30.0, curved.map(&:first).min, 0.001
    assert_in_delta 370.0, curved.map(&:first).max, 0.001
    assert_in_delta 20.0, opening.map(&:last).min, 0.001
    assert_in_delta 280.0, opening.map(&:last).max, 0.001
  end

  def test_round_bowl_loop_is_circular
    points = KitchenCrafter::Builder.sink_superellipse_loop(100, 80, 50, 50, 2.0)

    points.each do |x, y|
      assert_in_delta 50.0, Math.hypot(x - 100, y - 80), 0.001
    end
  end

  def test_apron_true_rounded_rim_covers_the_cutout_at_every_sample
    builder = KitchenCrafter::Builder
    cx = 300.0
    cy = 265.0
    outer = builder.sink_rounded_rect_loop(cx, cy, 265.0, 235.0, 34.0, 48)
    cutout = builder.sink_rounded_rect_loop(cx, cy, 257.5, 223.5, 24.0, 48)

    assert_equal 48, outer.length
    assert_equal outer.length, cutout.length
    assert_in_delta 35.0, outer.map(&:first).min, 0.001
    assert_in_delta 565.0, outer.map(&:first).max, 0.001
    assert_in_delta 30.0, outer.map(&:last).min, 0.001
    assert_in_delta 500.0, outer.map(&:last).max, 0.001
    outer.zip(cutout).each do |rim_point, opening_point|
      rim_radius = Math.hypot(rim_point[0] - cx, rim_point[1] - cy)
      opening_radius = Math.hypot(opening_point[0] - cx, opening_point[1] - cy)
      assert_operator rim_radius, :>, opening_radius
    end
  end

  def test_built_in_apron_layout_and_cutout_match_the_published_dimensions
    builder = KitchenCrafter::Builder
    layout = builder.apron_sink_layout(600, 600)
    profile = builder.cabinet_sink_cutout_profile(600, 600)

    refute_nil layout
    assert_in_delta 35.0, layout['outer_x'], 0.001
    assert_in_delta 30.0, layout['outer_y'], 0.001
    assert_in_delta 530.0, layout['outer_width'], 0.001
    assert_in_delta 470.0, layout['outer_depth'], 0.001
    assert_in_delta 65.0, layout['bowl_x'], 0.001
    assert_in_delta 65.0, layout['bowl_y'], 0.001
    assert_in_delta 470.0, layout['bowl_width'], 0.001
    assert_in_delta 400.0, layout['bowl_depth'], 0.001
    assert_in_delta 42.5, profile['x'], 0.001
    assert_in_delta 41.5, profile['y'], 0.001
    assert_in_delta 515.0, profile['width'], 0.001
    assert_in_delta 447.0, profile['depth'], 0.001
    assert_in_delta 24.0, profile['radius'], 0.001
    assert_nil builder.cabinet_sink_cutout_profile(599, 600)
    assert_nil builder.cabinet_sink_cutout_profile(600, 550)
    refute_nil builder.cabinet_sink_cutout_profile(600, 551)
  end

  def test_apron_width_follows_600_700_and_800_mm_cabinets
    builder = KitchenCrafter::Builder
    expected = {
      600 => [530.0, 470.0, 515.0],
      700 => [630.0, 570.0, 615.0],
      800 => [730.0, 670.0, 715.0]
    }

    expected.each do |cabinet_width, (outer_width, bowl_width, cutout_width)|
      layout = builder.apron_sink_layout(cabinet_width, 600)
      profile = builder.cabinet_sink_cutout_profile(cabinet_width, 600)

      refute_nil layout
      refute_nil profile
      assert_in_delta outer_width, layout['outer_width'], 0.001
      assert_in_delta bowl_width, layout['bowl_width'], 0.001
      assert_in_delta cutout_width, layout['cutout_width'], 0.001
      assert_in_delta 35.0, layout['outer_x'], 0.001
      assert_in_delta 65.0, layout['bowl_x'], 0.001
      assert_in_delta 42.5, layout['cutout_x'], 0.001
      assert_in_delta 35.0,
                      cabinet_width - layout['outer_x'] - layout['outer_width'],
                      0.001
      assert_in_delta cabinet_width / 2.0,
                      layout['outer_x'] + layout['outer_width'] / 2.0, 0.001
      assert_in_delta cabinet_width / 2.0,
                      layout['bowl_x'] + layout['bowl_width'] / 2.0, 0.001
      assert_in_delta cabinet_width / 2.0,
                      profile['x'] + profile['width'] / 2.0, 0.001
      assert_in_delta cutout_width, profile['width'], 0.001
      assert_in_delta 470.0, layout['outer_depth'], 0.001
      assert_in_delta 400.0, layout['bowl_depth'], 0.001
      assert_in_delta 447.0, layout['cutout_depth'], 0.001
      assert_in_delta 24.0, profile['radius'], 0.001
    end
  end

  def test_responsive_apron_rim_covers_each_matching_cutout
    builder = KitchenCrafter::Builder

    [600, 700, 800].each do |cabinet_width|
      layout = builder.apron_sink_layout(cabinet_width, 600)
      cx = cabinet_width / 2.0
      cy = layout['outer_y'] + layout['outer_depth'] / 2.0
      outer = builder.sink_rounded_rect_loop(
        cx, cy, layout['outer_width'] / 2.0, layout['outer_depth'] / 2.0,
        builder::APRON_OUTER_RADIUS, 48
      )
      cutout = builder.sink_rounded_rect_loop(
        cx, cy, layout['cutout_width'] / 2.0, layout['cutout_depth'] / 2.0,
        builder::APRON_CUTOUT_RADIUS, 48
      )

      outer.zip(cutout).each do |rim_point, opening_point|
        rim_radius = Math.hypot(rim_point[0] - cx, rim_point[1] - cy)
        opening_radius = Math.hypot(opening_point[0] - cx, opening_point[1] - cy)
        assert_operator rim_radius, :>, opening_radius
      end
    end
  end

  def test_fixed_quartz_double_layout_matches_the_supplied_dimensions
    builder = KitchenCrafter::Builder
    model = builder::QUARTZ_DOUBLE_SINK_MODEL
    layout = builder.base_sink_layout(800, 600, model)
    profiles = builder.cabinet_sink_cutout_profiles(800, 600, model)

    refute_nil layout
    assert_in_delta 20.0, layout['outer_x'], 0.001
    assert_in_delta 30.0, layout['outer_y'], 0.001
    assert_in_delta 760.0, layout['outer_width'], 0.001
    assert_in_delta 450.0, layout['outer_depth'], 0.001
    assert_equal 2, layout['bowls'].length
    assert_equal 1, profiles.length

    left, right = layout['bowls']
    assert_equal 'primary', left['role']
    assert_equal 'secondary', right['role']
    assert_in_delta 390.0, left['width'], 0.001
    assert_in_delta 400.0, left['depth'], 0.001
    assert_in_delta 295.0, right['width'], 0.001
    assert_in_delta 400.0, right['depth'], 0.001
    assert_in_delta 18.0, left['capacity_l'], 0.001
    assert_in_delta 13.2, right['capacity_l'], 0.001
    assert_in_delta 25.0, left['x'] - layout['outer_x'], 0.001
    assert_in_delta 25.0, right['x'] - left['x'] - left['width'], 0.001
    assert_in_delta 25.0,
                    layout['outer_x'] + layout['outer_width'] -
                      right['x'] - right['width'],
                    0.001
    assert_in_delta 25.0, left['y'] - layout['outer_y'], 0.001
  end

  def test_quartz_double_is_rejected_below_800_and_stays_fixed_above_it
    builder = KitchenCrafter::Builder
    model = builder::QUARTZ_DOUBLE_SINK_MODEL

    assert_nil builder.base_sink_layout(799, 600, model)
    assert_empty builder.cabinet_sink_cutout_profiles(799, 600, model)

    at_minimum = builder.base_sink_layout(800, 600, model)
    wider = builder.base_sink_layout(1000, 600, model)
    assert_in_delta 760.0, at_minimum['outer_width'], 0.001
    assert_in_delta 760.0, wider['outer_width'], 0.001
    assert_in_delta 100.0, wider['outer_x'] - at_minimum['outer_x'], 0.001
    assert_in_delta 500.0,
                    wider['outer_x'] + wider['outer_width'] / 2.0, 0.001
  end

  def test_quartz_double_emits_the_official_continuous_cutout_and_a_safe_faucet_bore
    builder = KitchenCrafter::Builder
    model = builder::QUARTZ_DOUBLE_SINK_MODEL
    layout = builder.base_sink_layout(800, 600, model)
    profiles = builder.cabinet_sink_cutout_profiles(800, 600, model)
    bore = builder.cabinet_faucet_mount_profile(800, 600, model)

    assert_equal 1, profiles.length
    profile = profiles.first
    # Top-mount template, centred under the flange with an 11 mm overlap.
    assert_in_delta layout['outer_x'] + 11.0, profile['x'], 0.001
    assert_in_delta layout['outer_y'] + 11.0, profile['y'], 0.001
    assert_in_delta 738.0, profile['width'], 0.001
    assert_in_delta 428.0, profile['depth'], 0.001
    assert_in_delta 10.0, profile['radius'], 0.001
    layout['bowls'].each do |bowl|
      # The 9 mm bowl skin must pass through the opening.
      assert_operator bowl['x'] - 9.0, :>, profile['x']
      assert_operator bowl['x'] + bowl['width'] + 9.0, :<, profile['x'] + profile['width']
      assert_operator bowl['y'] - 9.0, :>, profile['y']
      assert_operator bowl['y'] + bowl['depth'] + 9.0, :<, profile['y'] + profile['depth']
    end
    assert_operator profile['x'], :>, layout['outer_x']
    assert_operator profile['y'], :>, layout['outer_y']
    assert_operator profile['x'] + profile['width'],
                    :<, layout['outer_x'] + layout['outer_width']
    assert_operator profile['y'] + profile['depth'],
                    :<, layout['outer_y'] + layout['outer_depth']

    refute_nil bore
    assert_in_delta 400.0, bore['x'] + bore['width'] / 2.0, 0.001
    sink_back = layout['outer_y'] + layout['outer_depth']
    bore_centre = bore['y'] + bore['depth'] / 2.0
    assert_operator bore_centre - builder::FAUCET_BODY_R, :>, sink_back
    assert_operator bore_centre + builder::FAUCET_BODY_R,
                    :<, layout['worktop_back']
  end

  def test_quartz_double_is_top_mounted_on_the_worktop_surface
    builder = KitchenCrafter::Builder
    worktop_top = 900.0
    sink_top = builder.quartz_double_sink_top_z(worktop_top)

    # The flange rests on the worktop, like the ceramic sink's rim.
    assert_in_delta worktop_top + builder::QUARTZ_DOUBLE_MATERIAL_T, sink_top, 0.001
    assert_in_delta 699.0,
                    sink_top - builder::QUARTZ_DOUBLE_OVERALL_H, 0.001
    assert_in_delta 20.0, builder.quartz_double_worktop_thickness(20.0), 0.001

    source = File.read(
      File.expand_path('../kitchen_crafter/builder.rb', __dir__),
      encoding: 'UTF-8'
    )
    quartz_builder = source[
      /def build_quartz_double_sink\b(.*?)\n\s*# One profile for/m, 1
    ].to_s
    assert_match(/installed_sink_top_z = quartz_double_sink_top_z\(ztop\)/,
                 quartz_builder)
    assert_match(/sink_top_z = 0\.0/, quartz_builder)
    assert_includes quartz_builder, 'build_quartz_double_body(fe, local_bowls, sink_top_z)'
    assert_match(
      /add_quartz_double_mounting_clips\(.*?sink_top_z, worktop_t/m,
      quartz_builder
    )
    assert_match(/clip_worktop_t:/, quartz_builder)
    assert_match(/g\.transform!\(sink_transform\)/, quartz_builder)
    assert_match(/'mounting', 'top_mount'/, quartz_builder)
    assert_match(/'mounting_capability', 'top_mount_or_undermount'/,
                 quartz_builder)
  end

  def test_quartz_double_uses_radiused_mouths_and_a_visible_floor_taper
    builder = KitchenCrafter::Builder
    left, right = builder.quartz_double_sink_layout(800, 600)['bowls']

    assert_equal 36.0, builder::QUARTZ_DOUBLE_BOWL_CORNER_RADIUS
    assert_equal 42.0, builder::QUARTZ_DOUBLE_BOWL_FLOOR_INSET_X
    assert_equal 48.0, builder::QUARTZ_DOUBLE_BOWL_FLOOR_INSET_Y

    mouth = builder.sink_rounded_rect_loop(
      left['x'] + left['width'] / 2.0,
      left['y'] + left['depth'] / 2.0,
      left['width'] / 2.0,
      left['depth'] / 2.0,
      builder::QUARTZ_DOUBLE_BOWL_CORNER_RADIUS,
      48
    )
    corner = mouth.min_by { |x, y| x + y }
    assert_operator corner[0], :>, left['x']
    assert_operator corner[1], :>, left['y']

    # The narrower bowl receives the same real corner treatment; it must not
    # fall back to the old pane-like superellipse at its smaller width.
    narrow = builder.sink_rounded_rect_loop(
      right['x'] + right['width'] / 2.0,
      right['y'] + right['depth'] / 2.0,
      right['width'] / 2.0,
      right['depth'] / 2.0,
      builder::QUARTZ_DOUBLE_BOWL_CORNER_RADIUS,
      48
    )
    narrow_corner = narrow.min_by { |x, y| x + y }
    assert_operator narrow_corner[0], :>, right['x']
    assert_operator narrow_corner[1], :>, right['y']

    source = File.read(
      File.expand_path('../kitchen_crafter/builder.rb', __dir__),
      encoding: 'UTF-8'
    )
    quartz_builder = source[
      /def build_quartz_double_sink\b(.*?)\n\s*# One profile for/m, 1
    ].to_s
    assert_includes quartz_builder, 'build_quartz_double_body(fe, local_bowls, sink_top_z)'
    assert_match(
      /\[:quartz_double_760,\s*QUARTZ_DOUBLE_GEOMETRY_REVISION,\s*
        QUARTZ_DOUBLE_BOWL_CORNER_RADIUS,\s*
        QUARTZ_DOUBLE_BOWL_FLOOR_INSET_X,\s*
        QUARTZ_DOUBLE_BOWL_FLOOR_INSET_Y,\s*
        QUARTZ_DOUBLE_OUTER_CORNER_RADIUS,\s*
        QUARTZ_DOUBLE_SEAM_CORNER_RUN\]/mx,
      quartz_builder
    )
  end

  def test_quartz_double_moulding_has_rounded_shoulders_and_floor_coves
    builder = KitchenCrafter::Builder
    assert_equal 6, builder::QUARTZ_DOUBLE_GEOMETRY_REVISION
    assert_equal 2.0, builder::QUARTZ_DOUBLE_OUTER_CORNER_RADIUS
    assert_equal 10.0, builder::QUARTZ_DOUBLE_SEAM_CORNER_RUN
    [4, 8].each do |steps|
      sections = builder.quartz_double_bowl_sections(steps)
      assert_equal [0.0, 0.0, 0.0, 36.0], sections.first
      assert_in_delta(-201.0, sections.last[2], 0.001)
      assert_in_delta 49.0, sections.last[0], 0.001
      assert_in_delta 55.0, sections.last[1], 0.001
      sections.each_cons(2) do |a, b|
        assert_operator b[2], :<, a[2]
        assert_operator b[0], :>=, a[0]
        assert_operator b[1], :>=, a[1]
      end
      # A horizontal rim tangent and horizontal floor tangent, rather than
      # the former two-band lip and a vertical step onto the flat floor.
      first, second = sections[0, 2]
      assert_operator (second[2] - first[2]).abs / (second[0] - first[0]), :<, 0.25
      last = sections.last
      previous = sections[-2]
      assert_operator (last[2] - previous[2]).abs / (last[0] - previous[0]), :<, 0.25
    end
    builder.quartz_double_sink_layout(800, 600)['bowls'].each do |bowl|
      wall = builder.quartz_double_overflow_wall_y(bowl, -48.0)
      assert_operator wall, :<, bowl['y'] + bowl['depth'] - 12.0
      assert_operator wall, :>, bowl['y'] + bowl['depth'] - 27.0
      floor_width = bowl['width'] - 2 * 49.0
      assert_operator floor_width, :>, 90.0 # basket waste still fits
    end
  end

  def test_quartz_double_records_official_product_data_and_derived_bowls
    builder = KitchenCrafter::Builder
    assert_equal [760.0, 450.0, 210.0],
                 [builder::QUARTZ_DOUBLE_OUTER_W,
                  builder::QUARTZ_DOUBLE_OUTER_D,
                  builder::QUARTZ_DOUBLE_OVERALL_H]
    assert_equal 9.0, builder::QUARTZ_DOUBLE_MATERIAL_T
    assert_equal [710.0, 400.0, 10.0],
                 [builder::QUARTZ_DOUBLE_CUTOUT_W,
                  builder::QUARTZ_DOUBLE_CUTOUT_D,
                  builder::QUARTZ_DOUBLE_CUT_RADIUS]
    assert_equal [738.0, 428.0],
                 [builder::QUARTZ_DOUBLE_TOP_CUTOUT_W,
                  builder::QUARTZ_DOUBLE_TOP_CUTOUT_D]

    source = File.read(
      File.expand_path('../kitchen_crafter/builder.rb', __dir__),
      encoding: 'UTF-8'
    )
    quartz_builder = source[
      /def build_quartz_double_sink\b(.*?)\n\s*# One profile for/m, 1
    ].to_s
    assert_match(/'bowl_dimensions_source', 'derived_from_reference_proportions'/,
                 quartz_builder)
    assert_match(/'primary_bowl_capacity_l', 18\.0/, quartz_builder)
    assert_match(/'secondary_bowl_capacity_l', 13\.2/, quartz_builder)
    assert_match(/'composition', '80_percent_quartz_20_percent_acrylic'/,
                 quartz_builder)
    assert_match(/'finish', 'matte_white'/, quartz_builder)
    assert_match(/'basket_waste_included', false/, quartz_builder)
    assert_match(/'basket_wastes_included', false/, quartz_builder)
    assert_match(/'drain_visualization', 'generic_not_product_included'/,
                 quartz_builder)
    assert_match(/local_bowls\.each do \|bowl\|.*?add_overflow_cover/m,
                 quartz_builder)
    assert_match(/'overflow_count', 2/, quartz_builder)
    assert_match(/'overflow_connection', 'shared'/, quartz_builder)
    assert_match(/'cutout_count', 1/, quartz_builder)
  end

  def test_quartz_double_uses_nine_sink_specific_mounting_clips
    builder = KitchenCrafter::Builder
    positions = builder.quartz_double_clip_positions

    assert_equal builder::QUARTZ_DOUBLE_CLIP_COUNT, positions.length
    assert_equal 9, positions.uniq.length
    positions.each do |x, y|
      assert_operator x, :>, 0.0
      assert_operator x, :<, builder::QUARTZ_DOUBLE_OUTER_W
      assert_operator y, :>, 0.0
      assert_operator y, :<, builder::QUARTZ_DOUBLE_OUTER_D
    end
    assert_equal 3, positions.count { |_x, y| y == 13.5 }
    assert_equal(
      2,
      positions.count { |_x, y| y == builder::QUARTZ_DOUBLE_OUTER_D - 13.5 }
    )
    assert_equal 2, positions.count { |x, _y| x == 13.5 }
    assert_equal(
      2,
      positions.count { |x, _y| x == builder::QUARTZ_DOUBLE_OUTER_W - 13.5 }
    )

    source = File.read(
      File.expand_path('../kitchen_crafter/builder.rb', __dir__),
      encoding: 'UTF-8'
    )
    quartz_builder = source[
      /def build_quartz_double_sink\b(.*?)\n\s*# One profile for/m, 1
    ].to_s
    clip_builder = source[
      /def add_quartz_double_mounting_clips\b(.*?)\n\s*def add_sink_mounting_clips/m,
      1
    ].to_s
    assert_match(/add_quartz_double_mounting_clips/, quartz_builder)
    refute_match(/add_sink_mounting_clips/, quartz_builder)
    assert_match(/'clip_count', QUARTZ_DOUBLE_CLIP_COUNT/, clip_builder)
    assert_match(/'required_clip_count', QUARTZ_DOUBLE_CLIP_COUNT/,
                 quartz_builder)
  end

  def test_quartz_double_waste_joins_both_drains_into_one_central_trap
    builder = KitchenCrafter::Builder
    model = builder::QUARTZ_DOUBLE_SINK_MODEL
    layout = builder.base_sink_layout(800, 600, model)
    drains = layout['bowls'].map do |bowl|
      [
        bowl['x'] - layout['outer_x'] + bowl['width'] / 2.0,
        bowl['y'] - layout['outer_y'] + bowl['depth'] / 2.0
      ]
    end
    waste = builder.quartz_double_waste_layout(drains, 700.0)

    refute_nil waste
    assert_equal 2, waste['drains'].length
    assert_in_delta 220.0, waste['collector_x0'], 0.001
    assert_in_delta 587.5, waste['collector_x1'], 0.001
    assert_in_delta 403.75, waste['trap_x'], 0.001
    assert_in_delta 225.0, waste['collector_y'], 0.001
    assert_in_delta 652.0, waste['manifold_z'], 0.001
    assert_in_delta waste['manifold_z'] + 4.0,
                    waste['trap_floor_z'], 0.001

    source = File.read(
      File.expand_path('../kitchen_crafter/builder.rb', __dir__),
      encoding: 'UTF-8'
    )
    quartz_builder = source[
      /def build_quartz_double_sink\b(.*?)\n\s*# One profile for/m, 1
    ].to_s
    manifold_builder = source[
      /def add_quartz_double_waste_manifold\b(.*?)\n\s*def add_sink_waste_trap/m,
      1
    ].to_s
    assert_equal 1,
                 quartz_builder.scan(/add_quartz_double_waste_manifold/).length
    refute_match(/add_sink_waste_trap/, quartz_builder)
    assert_equal 1, manifold_builder.scan(/add_sink_waste_trap/).length
    assert_match(/shared_double_bowl_manifold_and_p_trap/, manifold_builder)
  end

  def test_faucet_spout_matches_supplied_product_dimensions
    builder = KitchenCrafter::Builder
    mounting_y = 560.0
    curve = builder.faucet_spout_curve(mounting_y, 48)
    outlet = curve.last
    before_outlet = curve[-2]

    assert_in_delta 267.0, curve.map(&:first).max + builder::FAUCET_SPOUT_R, 0.001
    assert_in_delta 175.0, outlet[0], 0.001
    assert_in_delta 150.0, mounting_y - outlet[1], 0.001
    assert_in_delta 46.0, builder::FAUCET_BODY_D, 0.001
    assert_in_delta 110.0, builder::FAUCET_BODY_R + builder::FAUCET_CONTROL_X, 0.001

    dy = (outlet[1] - before_outlet[1]).abs
    dz = (outlet[0] - before_outlet[0]).abs
    terminal_angle = Math.atan2(dy, dz) * 180.0 / Math::PI
    assert_in_delta builder::FAUCET_OUTLET_ANGLE, terminal_angle, 0.6
  end

  def test_faucet_mounting_bore_is_centred_on_the_rear_land_at_every_sink_width
    builder = KitchenCrafter::Builder
    [600, 700, 800].each do |cabinet_width|
      layout = builder.apron_sink_layout(cabinet_width, 600)
      bore = builder.cabinet_faucet_mount_profile(cabinet_width, 600)

      refute_nil bore
      assert_in_delta 35.5, bore['width'], 0.001
      assert_in_delta 35.5, bore['depth'], 0.001
      assert_in_delta cabinet_width / 2.0,
                      bore['x'] + bore['width'] / 2.0, 0.001

      sink_back = layout['outer_y'] + layout['outer_depth']
      worktop_back = builder.front_t + 600.0
      bore_centre = bore['y'] + bore['depth'] / 2.0
      assert_in_delta (sink_back + worktop_back) / 2.0, bore_centre, 0.001
      assert_operator bore_centre - builder::FAUCET_BODY_R, :>, sink_back
      assert_operator bore_centre + builder::FAUCET_BODY_R, :<, worktop_back
    end
  end

  def test_polygon_clips_across_adjacent_cabinet_modules
    polygon = [[-100.0, 100.0], [700.0, 100.0], [700.0, 400.0], [-100.0, 400.0]]

    left = KitchenCrafter::SmartCutouts.clip_polygon(polygon, 0, 600, 0, 600)
    right = KitchenCrafter::SmartCutouts.clip_polygon(polygon, 600, 1200, 0, 600)

    assert_in_delta 180_000, KitchenCrafter::SmartCutouts.polygon_area(left).abs, 0.001
    assert_in_delta 30_000, KitchenCrafter::SmartCutouts.polygon_area(right).abs, 0.001
  end

  def test_canonical_state_ignores_sink_iteration_order
    first = [
      { 'sink_pid' => 20, 'profile' => 0, 'points' => [[1, 2], [3, 4]] },
      { 'sink_pid' => 10, 'profile' => 0, 'points' => [[5, 6], [7, 8]] }
    ]
    second = first.reverse

    assert_equal KitchenCrafter::SmartCutouts.canonical_state(first),
                 KitchenCrafter::SmartCutouts.canonical_state(second)
  end

  def test_saved_cutouts_can_be_reapplied_after_a_definition_rebuild
    smart = KitchenCrafter::SmartCutouts
    attributes = {
      smart::STATE_KEY => JSON.generate([
        { 'sink_pid' => 7, 'profile' => 0,
          'points' => [[10.0, 10.0], [20.0, 10.0], [20.0, 20.0]] }
      ])
    }
    definition = Object.new
    definition.define_singleton_method(:get_attribute) do |_dictionary, key, default|
      attributes.fetch(key, default)
    end
    definition.define_singleton_method(:set_attribute) do |_dictionary, key, value|
      attributes[key] = value
    end
    model = Object.new
    events = []
    cutouts = smart.saved_cutouts(definition)
    surface = { min_x: 0.0, max_x: 100.0, min_y: 0.0, max_y: 100.0 }

    smart.stub(:cuttable_surfaces, [surface]) do
      smart.stub(:apply_cutouts, lambda { |_rebuilt, value|
        events << [:cutouts, value]
        1
      }) do
        KitchenCrafter::Builder.stub(:tag_opencutlist_materials, lambda { |_value|
          events << :tag
        }) do
          assert_equal 1,
                       smart.reapply_saved_cutouts(model, definition, cutouts)
        end
      end
    end

    assert_equal [[:cutouts, cutouts], :tag], events
    assert_equal cutouts, JSON.parse(attributes[smart::STATE_KEY])
  end

  def test_cutout_status_requires_every_intersecting_surface
    smart = KitchenCrafter::SmartCutouts
    cutout = {
      'sink_pid' => 7, 'profile' => 0,
      'points' => [[10.0, 10.0], [20.0, 10.0], [20.0, 20.0]]
    }
    surfaces = [
      { min_x: 0.0, max_x: 100.0, min_y: 0.0, max_y: 100.0 },
      { min_x: 0.0, max_x: 100.0, min_y: 0.0, max_y: 100.0 }
    ]
    calls = 0
    smart.stub(:cuttable_surfaces, surfaces) do
      smart.stub(:apply_cutouts, lambda { |_definition, _cutouts|
        calls += 1
        1
      }) do
        applied, complete = smart.apply_cutouts_with_status(Object.new, [cutout])
        assert_equal 1, applied
        refute complete
      end
    end
    assert_equal 1, calls
  end

  def test_reapply_saved_cutouts_raises_on_a_partial_batch
    smart = KitchenCrafter::SmartCutouts
    cutout = {
      'sink_pid' => 7, 'profile' => 0,
      'points' => [[10.0, 10.0], [20.0, 10.0], [20.0, 20.0]]
    }
    surfaces = [
      { min_x: 0.0, max_x: 100.0, min_y: 0.0, max_y: 100.0 },
      { min_x: 0.0, max_x: 100.0, min_y: 0.0, max_y: 100.0 }
    ]
    smart.stub(:cuttable_surfaces, surfaces) do
      smart.stub(:apply_cutouts, 1) do
        assert_raises(RuntimeError) do
          smart.reapply_saved_cutouts(Object.new, Object.new, [cutout])
        end
      end
    end
  end

  def test_root_entities_are_not_reprocessed_when_the_edit_path_is_empty
    model = Struct.new(:entities, :active_entities, :active_path).new(
      Object.new, Object.new, []
    )

    refute KitchenCrafter::SmartCutouts.active_edit_context?(
      model, model.active_entities
    )
    model.active_path << Object.new
    assert KitchenCrafter::SmartCutouts.active_edit_context?(
      model, model.active_entities
    )
  end

  def test_failed_transparent_reconcile_commits_without_aborting_user_edit
    smart = KitchenCrafter::SmartCutouts
    main = KitchenCrafter::Main
    unless main.respond_to?(:capture_plugin_definition_cleanup_scope)
      main.define_singleton_method(:capture_plugin_definition_cleanup_scope) { |_model| [] }
    end
    target = Object.new
    events = []
    model = Struct.new(:entities, :active_entities, :active_path).new(
      [], [], []
    )
    model.define_singleton_method(:start_operation) do |*args|
      events << [:start, args]
    end
    model.define_singleton_method(:commit_operation) do
      events << :commit
    end
    model.define_singleton_method(:abort_operation) do
      events << :abort
    end

    old_processing = smart.instance_variable_get(:@processing)
    old_pending = smart.instance_variable_get(:@reschedule_requested)
    old_failed = smart.instance_variable_get(:@failed_reconcile_states)
    smart.instance_variable_set(:@processing, false)
    smart.instance_variable_set(:@reschedule_requested, {})
    smart.instance_variable_set(:@failed_reconcile_states, {})
    rebuilds = 0

    smart.stub(:sinks_and_targets, [[], [target]]) do
      smart.stub(:current_state, [
        { 'sink_pid' => 1, 'profile' => 0,
          'points' => [[0.0, 0.0], [1.0, 0.0], [1.0, 1.0]] }
      ]) do
        smart.stub(:rebuild_target, lambda { |_model, _target, _cutouts|
          rebuilds += 1
          raise 'simulated transparent reconciliation failure'
        }) do
          main.stub(:capture_plugin_definition_cleanup_scope, []) do
            assert_raises(RuntimeError) { smart.reconcile(model, true) }
            assert_empty events, 'the placement click must own rollback of its cutout changes'
            assert_equal 1, rebuilds
            rebuilds = 0
            assert_nil smart.reconcile(model)
            # The observer's commit callback can schedule the same model while
            # the failed transparent operation is unwinding. That unchanged
            # state must be suppressed until a later user edit changes it.
            assert_nil smart.reconcile(model)
          end
        end
      end
    end

    assert_equal [
      [:start, ['Update Sink Cutouts', true, false, true]],
      :commit
    ], events
    refute_includes events, :abort
    assert_equal 1, rebuilds
  ensure
    smart.instance_variable_set(:@processing, old_processing)
    smart.instance_variable_set(:@reschedule_requested, old_pending || {})
    smart.instance_variable_set(:@failed_reconcile_states, old_failed || {})
  end

  def test_a_later_user_transaction_retries_a_failed_cutout_after_target_rebuild
    smart = KitchenCrafter::SmartCutouts
    main = KitchenCrafter::Main
    unless main.respond_to?(:capture_plugin_definition_cleanup_scope)
      main.define_singleton_method(:capture_plugin_definition_cleanup_scope) { |_model| [] }
    end
    unless main.respond_to?(:purge_plugin_orphans)
      main.define_singleton_method(:purge_plugin_orphans) { |_model, _scope| nil }
    end
    ui = defined?(UI) ? UI : Object.const_set(:UI, Module.new)
    added_timer_method = !ui.respond_to?(:start_timer)
    ui.define_singleton_method(:start_timer) { |*_args| nil } if added_timer_method
    target = Struct.new(:definition).new(:narrow_worktop)
    model = Struct.new(:entities, :active_entities, :active_path).new([], [], [])
    model.define_singleton_method(:start_operation) { |*_args| nil }
    model.define_singleton_method(:commit_operation) { nil }
    model.define_singleton_method(:active_view) { Struct.new(:invalidate).new }
    old_processing = smart.instance_variable_get(:@processing)
    old_pending = smart.instance_variable_get(:@reschedule_requested)
    old_failed = smart.instance_variable_get(:@failed_reconcile_states)
    old_scheduled = smart.instance_variable_get(:@scheduled)
    smart.instance_variable_set(:@processing, false)
    smart.instance_variable_set(:@reschedule_requested, {})
    smart.instance_variable_set(:@failed_reconcile_states, {})
    smart.instance_variable_set(:@scheduled, {})
    rebuilds = 0
    timer = nil
    previous_cutout = [
      { 'sink_pid' => 1, 'profile' => 0,
        'points' => [[10.0, 10.0], [20.0, 10.0], [20.0, 20.0]] }
    ]

    smart.stub(:sinks_and_targets, [[], [target]]) do
      smart.stub(:current_state, previous_cutout) do
        smart.stub(:rebuild_target, lambda { |_model, _target, _cutouts|
          rebuilds += 1
          raise 'simulated narrow-worktop cut failure' if rebuilds == 1
        }) do
          main.stub(:capture_plugin_definition_cleanup_scope, []) do
            main.stub(:purge_plugin_orphans, nil) do
              capture_io { smart.reconcile(model) }
              smart.reconcile(model)
              assert_equal 1, rebuilds, 'an unchanged immediate retry stays suppressed'
              # A resize can repair an uncuttable edge sliver without moving the
              # sink or changing its saved/desired cutout coordinates.
              target.definition = :wider_rebuilt_worktop
              ui.stub(:start_timer, lambda { |_delay, _repeat, &callback|
                timer = callback
                41
              }) do
                smart.schedule(model)
              end
              refute_nil timer
              timer.call
            end
          end
        end
      end
    end

    assert_equal 2, rebuilds, 'a later user transaction must retry repaired geometry'
  ensure
    smart.instance_variable_set(:@processing, old_processing)
    smart.instance_variable_set(:@reschedule_requested, old_pending || {})
    smart.instance_variable_set(:@failed_reconcile_states, old_failed || {})
    smart.instance_variable_set(:@scheduled, old_scheduled || {})
    ui.singleton_class.send(:remove_method, :start_timer) if added_timer_method
  end

  def test_failed_legacy_reconcile_aborts_its_own_operation
    smart = KitchenCrafter::SmartCutouts
    main = KitchenCrafter::Main
    unless main.respond_to?(:capture_plugin_definition_cleanup_scope)
      main.define_singleton_method(:capture_plugin_definition_cleanup_scope) { |_model| [] }
    end
    target = Object.new
    events = []
    model = Struct.new(:entities, :active_entities, :active_path).new(
      [], [], []
    )
    model.define_singleton_method(:start_operation) do |*args|
      events << [:start, args]
      raise ArgumentError if args.length == 4
    end
    model.define_singleton_method(:commit_operation) do
      events << :commit
    end
    model.define_singleton_method(:abort_operation) do
      events << :abort
    end

    old_processing = smart.instance_variable_get(:@processing)
    old_pending = smart.instance_variable_get(:@reschedule_requested)
    smart.instance_variable_set(:@processing, false)
    smart.instance_variable_set(:@reschedule_requested, {})

    smart.stub(:sinks_and_targets, [[], [target]]) do
      smart.stub(:current_state, [
        { 'sink_pid' => 1, 'profile' => 0,
          'points' => [[0.0, 0.0], [1.0, 0.0], [1.0, 1.0]] }
      ]) do
        smart.stub(:rebuild_target, lambda { |_model, _target, _cutouts|
          raise 'simulated legacy reconciliation failure'
        }) do
          main.stub(:capture_plugin_definition_cleanup_scope, []) do
            assert_nil smart.reconcile(model)
          end
        end
      end
    end

    assert_equal [
      [:start, ['Update Sink Cutouts', true, false, true]],
      [:start, ['Update Sink Cutouts', true]],
      :abort
    ], events
    refute_includes events, :commit
  ensure
    smart.instance_variable_set(:@processing, old_processing)
    smart.instance_variable_set(:@reschedule_requested, old_pending || {})
  end

  def test_cut_depth_uses_the_slab_bottom_from_adjacent_faces
    point = Struct.new(:z)
    vertex = Struct.new(:position)
    face = Struct.new(:edges, :vertices, :bounds, :normal)
    edge = Struct.new(:faces)
    top = face.new([], [vertex.new(point.new(100.0))], nil, nil)
    side = face.new([], [vertex.new(point.new(100.0)), vertex.new(point.new(80.0))], nil, nil)
    shared_edge = edge.new([top, side])
    top.edges << shared_edge

    assert_in_delta 20.0,
                    KitchenCrafter::SmartCutouts.cut_depth_for(top, [], 100.0),
                    0.001
  end

  def test_profiled_worktop_cut_depth_reaches_the_actual_underside
    bounds = CutoutBounds.new(
      CutoutPoint.new(0, 0, 0), CutoutPoint.new(600, 600, 40)
    )
    top = CutoutFace.new(
      [CutoutVertex.new(CutoutPoint.new(100, 100, 40))], bounds,
      CutoutNormal.new(0, 0, 1)
    )
    profile = CutoutFace.new(
      [CutoutVertex.new(CutoutPoint.new(100, 0, 40)),
       CutoutVertex.new(CutoutPoint.new(100, 0, 39)),
       CutoutVertex.new(CutoutPoint.new(100, 0, 30))], bounds
    )
    underside = CutoutFace.new(
      [CutoutVertex.new(CutoutPoint.new(0, 0, 0)),
       CutoutVertex.new(CutoutPoint.new(600, 600, 0))], bounds,
      CutoutNormal.new(0, 0, -1)
    )
    top.edges << Struct.new(:faces).new([top, profile])

    depth = KitchenCrafter::SmartCutouts.cut_depth_for(
      top, [top, profile, underside], 40.0
    )

    assert_in_delta 40.0, depth, 0.001,
                    'the profile skin must not become the opening depth datum'
  end

  def test_rebuild_target_retags_after_cutout_geometry_changes
    smart_cutouts = KitchenCrafter::SmartCutouts
    builder = KitchenCrafter::Builder
    main = KitchenCrafter::Main
    unless main.respond_to?(:spec_opts_from_stamp)
      main.define_singleton_method(:spec_opts_from_stamp) { |_settings| nil }
    end
    unless main.respond_to?(:rebuild_with_finishes)
      main.define_singleton_method(:rebuild_with_finishes) { |_model, *_args| nil }
    end
    unless main.respond_to?(:capture_native_texture_overrides)
      main.define_singleton_method(:capture_native_texture_overrides) { |_target| nil }
    end
    unless main.respond_to?(:restore_native_texture_overrides)
      main.define_singleton_method(:restore_native_texture_overrides) { |_target, _node| 0 }
    end
    attributes = {}
    original = Object.new
    replacement = Object.new
    replacement.define_singleton_method(:instances) { [] }
    replacement.define_singleton_method(:set_attribute) do |_dict, key, value|
      attributes[key] = value
    end
    target = Object.new
    target.define_singleton_method(:valid?) { true }
    target.instance_variable_set(:@definition, original)
    target.define_singleton_method(:definition) { @definition }
    target.define_singleton_method(:definition=) { |value| @definition = value }
    cutouts = [
      { 'sink_pid' => 17, 'profile' => 0,
        'points' => [[10.0, 10.0], [20.0, 10.0], [20.0, 20.0]] }
    ]
    events = []
    tagged_definition = nil
    surface = { min_x: 0.0, max_x: 100.0, min_y: 0.0, max_y: 100.0 }

    builder.stub(:settings_of, { 'category' => 'Base' }) do
      main.stub(:spec_opts_from_stamp, [{ width: 800 }, 'smooth', {}]) do
        smart_cutouts.stub(:build_replacement_with_finishes, lambda { |_model, *_args|
          events << :rebuild
          replacement
        }) do
          smart_cutouts.stub(:cuttable_surfaces, [surface]) do
            smart_cutouts.stub(:apply_cutouts, lambda { |_definition, _cutouts|
              events << :cutout
              1
            }) do
              builder.stub(:tag_opencutlist_materials, lambda { |value|
                events << :tag
                tagged_definition = value
              }) do
                main.stub(:capture_native_texture_overrides, lambda { |_value|
                  events << :capture
                  :native
                }) do
                  main.stub(:restore_native_texture_overrides, lambda { |_value, node|
                    events << [:restore, node]
                  }) do
                    assert_equal 1,
                                 smart_cutouts.rebuild_target(Object.new, target, cutouts)
                  end
                end
              end
            end
          end
        end
      end
    end

    assert_equal [:capture, :rebuild, :cutout, :tag, [:restore, :native]], events
    assert_same replacement, tagged_definition
    assert_same replacement, target.definition
    assert_equal cutouts, JSON.parse(attributes[smart_cutouts::STATE_KEY])
  end

  def test_failed_cutout_application_keeps_live_geometry_and_state_unchanged
    smart_cutouts = KitchenCrafter::SmartCutouts
    builder = KitchenCrafter::Builder
    main = KitchenCrafter::Main
    unless main.respond_to?(:spec_opts_from_stamp)
      main.define_singleton_method(:spec_opts_from_stamp) { |_settings| nil }
    end
    original = Object.new
    replacement = Object.new
    replacement.define_singleton_method(:instances) { [] }
    attributes = {}
    replacement.define_singleton_method(:set_attribute) do |_dict, key, value|
      attributes[key] = value
    end
    target = Object.new
    target.define_singleton_method(:valid?) { true }
    target.instance_variable_set(:@definition, original)
    target.define_singleton_method(:definition) { @definition }
    target.define_singleton_method(:definition=) { |value| @definition = value }
    removed = []
    definitions = Object.new
    definitions.define_singleton_method(:remove) { |definition| removed << definition }
    model = Object.new
    model.define_singleton_method(:definitions) { definitions }
    cutouts = [
      { 'sink_pid' => 19, 'profile' => 0,
        'points' => [[10.0, 10.0], [20.0, 10.0], [20.0, 20.0]] }
    ]

    builder.stub(:settings_of, { 'category' => 'Base' }) do
      main.stub(:spec_opts_from_stamp, [{ width: 800 }, 'smooth', {}]) do
        smart_cutouts.stub(:build_replacement_with_finishes, replacement) do
          smart_cutouts.stub(:cuttable_surfaces, [
            { min_x: 0.0, max_x: 100.0, min_y: 0.0, max_y: 100.0 }
          ]) do
            smart_cutouts.stub(:apply_cutouts, 0) do
              assert_raises(RuntimeError) do
                smart_cutouts.rebuild_target(model, target, cutouts)
              end
            end
          end
        end
      end
    end

    assert_same original, target.definition
    assert_empty attributes
    assert_equal [replacement], removed
  end

  def test_finishing_failure_removes_unreturned_replacement_definition
    smart_cutouts = KitchenCrafter::SmartCutouts
    builder = KitchenCrafter::Builder
    main = KitchenCrafter::Main
    unless main.respond_to?(:resolve_finish)
      main.define_singleton_method(:resolve_finish) { |_model, _type, _value| :finish }
    end
    unless main.respond_to?(:apply_texture_controls)
      main.define_singleton_method(:apply_texture_controls) do |material, _options|
        material
      end
    end
    unless main.respond_to?(:finish_scope_affects_fronts?)
      main.define_singleton_method(:finish_scope_affects_fronts?) { |_scope| true }
    end
    unless main.respond_to?(:valid_style)
      main.define_singleton_method(:valid_style) { |style| style }
    end
    unless main.respond_to?(:apply_configured_finish_slots)
      main.define_singleton_method(:apply_configured_finish_slots) do |*_args|
        nil
      end
    end
    unless defined?(KitchenCrafter::IslandBuilder)
      KitchenCrafter.const_set(:IslandBuilder, Module.new)
    end
    island_builder = KitchenCrafter::IslandBuilder
    unless island_builder.respond_to?(:island_settings?)
      island_builder.define_singleton_method(:island_settings?) { |_settings| false }
    end
    replacement = Object.new
    replacement.define_singleton_method(:instances) { [] }
    removed = []
    definitions = Object.new
    definitions.define_singleton_method(:remove) { |definition| removed << definition }
    model = Object.new
    model.define_singleton_method(:definitions) { definitions }

    builder.stub(:build, replacement) do
      main.stub(:resolve_finish, :finish) do
        main.stub(:apply_texture_controls, :finish) do
          main.stub(:finish_scope_affects_fronts?, true) do
            main.stub(:valid_style, 'smooth') do
              main.stub(:apply_configured_finish_slots, lambda { |_definition, *_args|
                raise 'simulated finishing failure'
              }) do
                assert_raises(RuntimeError) do
                  smart_cutouts.build_replacement_with_finishes(
                    model, { width: 800 }, 'smooth', { 'category' => 'Base' }, {}
                  )
                end
              end
            end
          end
        end
      end
    end

    assert_equal [replacement], removed
  end

  def test_failed_cutout_build_never_replaces_live_geometry
    smart_cutouts = KitchenCrafter::SmartCutouts
    builder = KitchenCrafter::Builder
    main = KitchenCrafter::Main
    unless main.respond_to?(:spec_opts_from_stamp)
      main.define_singleton_method(:spec_opts_from_stamp) { |_settings| nil }
    end
    original = Object.new
    replacement = Object.new
    replacement.define_singleton_method(:instances) { [] }
    target = Object.new
    target.define_singleton_method(:valid?) { true }
    target.instance_variable_set(:@definition, original)
    target.define_singleton_method(:definition) { @definition }
    target.define_singleton_method(:definition=) { |value| @definition = value }
    removed = []
    definitions = Object.new
    definitions.define_singleton_method(:remove) { |definition| removed << definition }
    model = Object.new
    model.define_singleton_method(:definitions) { definitions }

    builder.stub(:settings_of, { 'category' => 'Base' }) do
      main.stub(:spec_opts_from_stamp, [{ width: 800 }, 'smooth', {}]) do
        smart_cutouts.stub(:build_replacement_with_finishes, replacement) do
          smart_cutouts.stub(:apply_cutouts, lambda { |_definition, _cutouts|
            raise 'simulated cutout failure'
          }) do
            assert_raises(RuntimeError) do
              smart_cutouts.rebuild_target(model, target, [])
            end
          end
        end
      end
    end

    assert_same original, target.definition
    assert_equal [replacement], removed
  end
end

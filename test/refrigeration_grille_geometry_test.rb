require 'minitest/autorun'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'

# Numeric regression coverage for the open refrigeration-intake families.
# The SketchUp/OpenCutList acceptance harness separately proves that these
# intervals are realized as the expected nested geometry and BOM hierarchy.
class RefrigerationGrilleGeometryTest < Minitest::Test
  Builder = KitchenCrafter::Builder
  MIN_VISUAL_GAP = 0.30
  TOLERANCE = 0.001

  def test_integrated_grille_has_fixed_open_envelope_and_required_free_area
    layout = Builder.refrigeration_grille_layout(
      Builder::PLINTH_VENT_W,
      Builder::PLINTH_VENT_H,
      Builder::PLINTH_VENT_APERTURE_W,
      Builder::PLINTH_VENT_APERTURE_H,
      :ultra
    )

    assert_equal 1, Builder::REFRIGERATION_GRILLE_GEOMETRY_REVISION
    assert_equal Builder::REFRIGERATION_GRILLE_GEOMETRY_REVISION,
                 layout[:revision]
    assert_equal :integrated, layout[:kind]
    assert_equal [570.0, 57.0, 540.0, 51.0],
                 [layout[:width], layout[:height],
                  layout[:aperture_width], layout[:aperture_height]]
    assert_in_delta 15.0, layout[:border_x], TOLERANCE
    assert_in_delta 3.0, layout[:border_z], TOLERANCE
    refute_in_delta layout[:border_x], layout[:border_z], TOLERANCE,
                    'X and Z frame borders must be derived separately'
    assert_equal 7, layout[:blade_ranges].length
    assert_equal 8, layout[:slot_ranges].length
    assert_in_delta 222.98, layout[:free_area_cm2], 0.01
    assert_operator layout[:free_area_cm2], :>=, 200.0

    assert_open_layout(layout)
    assert_integrated_fastener_clearance(layout)
  end

  def test_integrated_grille_geometry_is_independent_of_preview_detail
    draft = Builder.refrigeration_grille_layout(
      570.0, 57.0, 540.0, 51.0, :draft
    )
    ultra = Builder.refrigeration_grille_layout(
      570.0, 57.0, 540.0, 51.0, :ultra
    )

    assert_equal draft, ultra
  end

  def test_integrated_grille_and_aperture_preserve_the_600_by_80_kick_envelope
    layout = Builder.refrigeration_grille_layout
    kick_width = 600.0
    kick_height = 80.0
    grille_x = (kick_width - layout[:width]) / 2.0
    grille_z = (kick_height - layout[:height]) / 2.0
    aperture_x = (kick_width - layout[:aperture_width]) / 2.0
    aperture_z = (kick_height - layout[:aperture_height]) / 2.0

    assert_in_delta 15.0, grille_x, TOLERANCE
    assert_in_delta kick_width,
                    grille_x + layout[:width] + grille_x, TOLERANCE
    assert_in_delta kick_height,
                    grille_z + layout[:height] + grille_z, TOLERANCE
    assert_in_delta aperture_x,
                    grille_x + layout[:border_x], TOLERANCE
    assert_in_delta aperture_z,
                    grille_z + layout[:border_z], TOLERANCE
    assert_in_delta aperture_x + layout[:aperture_width],
                    grille_x + layout[:width] - layout[:border_x], TOLERANCE
    assert_in_delta aperture_z + layout[:aperture_height],
                    grille_z + layout[:height] - layout[:border_z], TOLERANCE

    # The visible frame is forward of the plinth face. Keep a real air gap so
    # its back face cannot z-fight with the manufactured kick board.
    assert_gap_at_least(-layout[:frame_y][1],
                        'integrated frame to plinth face')
  end

  def test_freestanding_bottom_intake_is_open_and_clears_body_doors_and_feet
    layout = Builder.freestanding_refrigeration_grille_layout
    attributes = Builder.freestanding_fridge_836_attributes

    assert_operator Builder::FREESTANDING_FRIDGE_836_GEOMETRY_REVISION,
                    :>=, 3
    assert_equal Builder::REFRIGERATION_GRILLE_GEOMETRY_REVISION,
                 layout[:revision]
    assert_equal :freestanding, layout[:kind]
    assert_equal [760.0, 22.0, 744.0, 15.0],
                 [layout[:width], layout[:height],
                  layout[:aperture_width], layout[:aperture_height]]
    assert_equal 4, layout[:blade_ranges].length
    assert_equal 5, layout[:slot_ranges].length
    assert_equal 4, layout[:clips].length
    assert_in_delta 73.50, layout[:gross_free_area_cm2], 0.01
    assert_in_delta 2.11, layout[:clip_obstruction_area_cm2], 0.01
    assert_in_delta 71.39, layout[:free_area_cm2], 0.01
    assert_in_delta layout[:gross_free_area_cm2] -
                    layout[:clip_obstruction_area_cm2],
                    layout[:free_area_cm2], 0.01
    assert_equal layout[:revision],
                 attributes['bottom_intake_geometry_revision']
    assert_equal layout[:gross_free_area_cm2],
                 attributes['bottom_intake_gross_free_area_cm2']
    assert_equal layout[:clip_obstruction_area_cm2],
                 attributes['bottom_intake_clip_obstruction_area_cm2']
    assert_equal layout[:free_area_cm2],
                 attributes['bottom_intake_free_area_cm2']

    assert_open_layout(layout)
    assert_freestanding_clip_clearance(layout)

    origin = [38.0, 4.0, 5.0]
    grille_min = [origin[0], origin[1] + layout_min_y(layout), origin[2]]
    grille_max = [origin[0] + layout[:width],
                   origin[1] + layout_max_y(layout),
                   origin[2] + layout[:height]]
    product_max = [Builder::FREESTANDING_FRIDGE_836_WIDTH,
                   Builder::FREESTANDING_FRIDGE_836_DEPTH,
                   Builder::FREESTANDING_FRIDGE_836_HEIGHT]
    grille_min.each { |value| assert_operator value, :>=, 0.0 }
    grille_max.zip(product_max).each do |actual, maximum|
      assert_operator actual, :<=, maximum
    end

    door_gap = Builder::FREESTANDING_FRIDGE_836_LOWER_DOOR_Z - grille_max[2]
    assert_gap_at_least(door_gap, 'bottom intake to lower freezer doors')

    body_front_y = Builder::FREESTANDING_FRIDGE_836_DEPTH -
                   Builder::FREESTANDING_FRIDGE_836_CABINET_DEPTH
    assert_gap_at_least(body_front_y - grille_max[1],
                        'bottom intake to refrigerator body')

    front_foot_centre_y = 118.0
    largest_foot_radius = 15.0
    assert_gap_at_least(
      front_foot_centre_y - largest_foot_radius - grille_max[1],
      'bottom intake to front levelling feet'
    )
  end

  def test_projected_rectangle_union_handles_blade_bridge_and_clip_overlaps
    rectangles = [
      [[0.0, 4.0], [0.0, 3.0]],
      [[2.0, 6.0], [1.0, 4.0]],
      [[3.0, 5.0], [2.0, 5.0]]
    ]

    assert_in_delta 22.0,
                    Builder.refrigeration_projected_rectangle_union_area(
                      rectangles
                    ),
                    TOLERANCE
    assert_in_delta 0.0,
                    Builder.refrigeration_projected_rectangle_union_area([]),
                    TOLERANCE
  end

  def test_bar_fridge_front_intake_is_open_at_both_adjustment_extremes
    minimum_product = Builder.under_counter_fridge_layout(830.0)
    maximum_product = Builder.under_counter_fridge_layout(900.0)
    minimum = Builder.under_counter_fridge_front_grille_layout(
      minimum_product[:grille_height]
    )
    maximum = Builder.under_counter_fridge_front_grille_layout(
      maximum_product[:grille_height]
    )

    assert_operator Builder::UNDER_COUNTER_FRIDGE_GEOMETRY_REVISION, :>=, 3
    [minimum, maximum].zip([minimum_product, maximum_product]).each do |layout, product|
      assert_equal Builder::REFRIGERATION_GRILLE_GEOMETRY_REVISION,
                   layout[:revision]
      assert_equal :under_counter, layout[:kind]
      assert_in_delta Builder::UNDER_COUNTER_FRIDGE_WIDTH - 10.0,
                      layout[:width], TOLERANCE
      assert_in_delta product[:grille_height] - 10.0,
                      layout[:height], TOLERANCE
      assert_equal layout[:blade_ranges].length + 1,
                   layout[:slot_ranges].length
      assert_operator layout[:free_area_cm2], :>, 0.0
      assert_open_layout(layout)

      origin = [5.0, 0.0, 5.0]
      grille_max_x = origin[0] + layout[:width]
      grille_max_z = origin[2] + layout[:height]
      assert_in_delta 5.0, origin[0], TOLERANCE
      assert_in_delta Builder::UNDER_COUNTER_FRIDGE_WIDTH - 5.0,
                      grille_max_x, TOLERANCE
      assert_gap_at_least(
        product[:door_bottom] - grille_max_z,
        'bar-fridge intake to smoked-glass door'
      )
      assert_gap_at_least(
        product[:grille_height] - grille_max_z,
        'bar-fridge intake to compressor-deck floor'
      )
    end

    assert_equal 8, minimum[:blade_ranges].length
    assert_equal 19, maximum[:blade_ranges].length
    assert_operator maximum[:free_area_cm2], :>, minimum[:free_area_cm2]
    [minimum, maximum].each do |layout|
      assert_equal 2, layout[:control_obstructions].length
      assert_in_delta 23.53, layout[:control_obstruction_area_cm2], 0.01
      assert_in_delta layout[:gross_free_area_cm2] -
                      layout[:control_obstruction_area_cm2],
                      layout[:free_area_cm2], 0.01
      assert_control_obstructions_inside_aperture(layout)
    end

    minimum_attributes = Builder.under_counter_fridge_attributes(
      minimum_product[:installed_height]
    )
    maximum_attributes = Builder.under_counter_fridge_attributes(
      maximum_product[:installed_height]
    )
    assert_equal minimum[:revision],
                 minimum_attributes['front_intake_geometry_revision']
    assert_equal minimum[:gross_free_area_cm2],
                 minimum_attributes['front_intake_gross_free_area_cm2']
    assert_equal minimum[:control_obstruction_area_cm2],
                 minimum_attributes[
                   'front_intake_control_obstruction_area_cm2'
                 ]
    assert_equal minimum[:free_area_cm2],
                 minimum_attributes['front_intake_free_area_cm2']
    assert_equal maximum[:revision],
                 maximum_attributes['front_intake_geometry_revision']
    assert_equal maximum[:gross_free_area_cm2],
                 maximum_attributes['front_intake_gross_free_area_cm2']
    assert_equal maximum[:control_obstruction_area_cm2],
                 maximum_attributes[
                   'front_intake_control_obstruction_area_cm2'
                 ]
    assert_equal maximum[:free_area_cm2],
                 maximum_attributes['front_intake_free_area_cm2']
  end

  def test_top_freezer_bottom_intake_is_open_and_reports_computed_free_area
    layout = Builder.top_freezer_700_refrigeration_grille_layout
    attributes = Builder.freestanding_fridge_top_freezer_700_attributes

    assert_operator Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_GEOMETRY_REVISION,
                    :>=, 2
    assert_equal Builder::REFRIGERATION_GRILLE_GEOMETRY_REVISION,
                 layout[:revision]
    assert_equal :top_freezer, layout[:kind]
    assert_equal [636.0, 20.0, 620.0, 13.6],
                 [layout[:width], layout[:height],
                  layout[:aperture_width], layout[:aperture_height]]
    assert_equal 4, layout[:blade_ranges].length
    assert_equal 5, layout[:slot_ranges].length
    assert_in_delta 55.16, layout[:free_area_cm2], 0.01
    assert_equal layout[:revision],
                 attributes['bottom_intake_geometry_revision']
    assert_equal layout[:free_area_cm2],
                 attributes['bottom_intake_free_area_cm2']
    assert_open_layout(layout)

    origin = [32.0, 4.0, 4.0]
    grille_min = [origin[0], origin[1] + layout_min_y(layout), origin[2]]
    grille_max = [origin[0] + layout[:width],
                   origin[1] + layout_max_y(layout),
                   origin[2] + layout[:height]]
    product_max = [Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH,
                   Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH,
                   Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT]
    grille_min.each { |value| assert_operator value, :>=, 0.0 }
    grille_max.zip(product_max).each do |actual, maximum|
      assert_operator actual, :<=, maximum
    end
    assert_gap_at_least(
      Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_FRIDGE_DOOR_Z -
      grille_max[2],
      'top-freezer intake to lower refrigerator door'
    )
    body_front_y = Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH -
                   Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_CABINET_DEPTH
    assert_gap_at_least(body_front_y - grille_max[1],
                        'top-freezer intake to refrigerator body')
    assert_gap_at_least(100.0 - 18.0 - grille_max[1],
                        'top-freezer intake to front levelling feet')
  end

  private

  def assert_open_layout(layout)
    assert_operator layout[:width], :>, 0.0
    assert_operator layout[:height], :>, 0.0
    assert_in_delta layout[:width] - 2.0 * layout[:border_x],
                    layout[:aperture_width], TOLERANCE
    assert_in_delta layout[:height] - 2.0 * layout[:border_z],
                    layout[:aperture_height], TOLERANCE
    assert_operator layout[:sleeve_clearance], :>=, MIN_VISUAL_GAP
    assert_operator layout[:side_clearance], :>=, MIN_VISUAL_GAP

    assert_range(layout[:frame_y], 'frame Y')
    assert_range(layout[:sleeve_y], 'sleeve Y')
    assert_range(layout[:sleeve_outer_x], 'sleeve outer X')
    assert_range(layout[:sleeve_outer_z], 'sleeve outer Z')
    assert_range(layout[:sleeve_inner_x], 'sleeve inner X')
    assert_range(layout[:sleeve_inner_z], 'sleeve inner Z')
    assert_range(layout[:blade_x], 'blade X')
    assert_range(layout[:bridge_z], 'bridge Z')
    assert_range(layout[:bridge_y], 'bridge Y')

    assert_in_delta layout[:border_x] + layout[:sleeve_clearance],
                    layout[:sleeve_outer_x][0], TOLERANCE
    assert_in_delta layout[:width] - layout[:border_x] -
                    layout[:sleeve_clearance],
                    layout[:sleeve_outer_x][1], TOLERANCE
    assert_in_delta layout[:border_z] + layout[:sleeve_clearance],
                    layout[:sleeve_outer_z][0], TOLERANCE
    assert_in_delta layout[:height] - layout[:border_z] -
                    layout[:sleeve_clearance],
                    layout[:sleeve_outer_z][1], TOLERANCE
    assert_in_delta layout[:sleeve_wall],
                    layout[:sleeve_inner_x][0] -
                    layout[:sleeve_outer_x][0], TOLERANCE
    assert_in_delta layout[:sleeve_wall],
                    layout[:sleeve_outer_x][1] -
                    layout[:sleeve_inner_x][1], TOLERANCE
    assert_in_delta layout[:sleeve_wall],
                    layout[:sleeve_inner_z][0] -
                    layout[:sleeve_outer_z][0], TOLERANCE
    assert_in_delta layout[:sleeve_wall],
                    layout[:sleeve_outer_z][1] -
                    layout[:sleeve_inner_z][1], TOLERANCE

    left_blade_gap = layout[:blade_x][0] - layout[:sleeve_inner_x][0]
    right_blade_gap = layout[:sleeve_inner_x][1] - layout[:blade_x][1]
    assert_gap_at_least(left_blade_gap, 'left louvre end clearance')
    assert_gap_at_least(right_blade_gap, 'right louvre end clearance')
    assert_in_delta layout[:side_clearance], left_blade_gap, TOLERANCE
    assert_in_delta layout[:side_clearance], right_blade_gap, TOLERANCE

    assert_open_slot_partition(layout)
    layout[:bridge_ranges].each do |range|
      assert_range(range, 'bridge X')
      assert_operator range[0], :>, layout[:sleeve_inner_x][0]
      assert_operator range[1], :<, layout[:sleeve_inner_x][1]
    end
    layout[:bridge_ranges].each_cons(2) do |left, right|
      assert_gap_at_least(right[0] - left[1], 'adjacent rear bridges')
    end
    assert_operator layout[:bridge_z][0], :>, layout[:sleeve_inner_z][0]
    assert_operator layout[:bridge_z][1], :<, layout[:sleeve_inner_z][1]

    assert_gap_at_least(layout[:sleeve_y][0] - layout[:frame_y][1],
                        'frame to insertion sleeve')
    blade_rear_y = layout[:blade_profile].map { |point| point[0] }.max
    assert_gap_at_least(layout[:bridge_y][0] - blade_rear_y,
                        'louvres to rear bridges')

    blade_profile_height = layout[:blade_profile].map { |point| point[1] }.max -
                           layout[:blade_profile].map { |point| point[1] }.min
    layout[:blade_ranges].each do |range|
      assert_in_delta blade_profile_height, range[1] - range[0], TOLERANCE
    end
  end

  def assert_open_slot_partition(layout)
    blades = layout[:blade_ranges]
    slots = layout[:slot_ranges]
    assert_equal blades.length + 1, slots.length
    blades.each { |range| assert_range(range, 'louvre blade Z') }
    slots.each do |range|
      assert_range(range, 'open slot Z')
      assert_gap_at_least(range[1] - range[0], 'open slot band')
      blades.each do |blade|
        overlap = [range[1], blade[1]].min - [range[0], blade[0]].max
        assert_operator overlap, :<=, TOLERANCE,
                        "open slot #{range.inspect} overlaps blade #{blade.inspect}"
      end
    end

    segments = (blades.map { |range| [:blade, range] } +
                slots.map { |range| [:slot, range] }).sort_by do |entry|
      entry[1][0]
    end
    assert_in_delta layout[:sleeve_inner_z][0],
                    segments.first[1][0], TOLERANCE
    assert_in_delta layout[:sleeve_inner_z][1],
                    segments.last[1][1], TOLERANCE
    segments.each_cons(2) do |left, right|
      assert_in_delta left[1][1], right[1][0], TOLERANCE
      refute_equal left[0], right[0],
                   'slots and metal blades must alternate across the aperture'
    end
  end

  def assert_integrated_fastener_clearance(layout)
    assert_range(layout[:fastener_y], 'fastener Y')
    assert_operator layout[:fastener_radius], :>, 0.0
    assert_gap_at_least(layout[:frame_y][0] - layout[:fastener_y][1],
                        'mounting heads to perimeter frame')
    layout[:fasteners].each do |x, z|
      radius = layout[:fastener_radius]
      assert_operator x - radius, :>=, 0.0
      assert_operator x + radius, :<=, layout[:width]
      assert_operator z - radius, :>=, 0.0
      assert_operator z + radius, :<=, layout[:height]
      on_side_border = x + radius <= layout[:border_x] + TOLERANCE ||
                       x - radius >= layout[:width] -
                       layout[:border_x] - TOLERANCE
      assert on_side_border, "fastener at #{[x, z].inspect} crosses the aperture"
    end
  end

  def assert_freestanding_clip_clearance(layout)
    assert_range(layout[:clip_y], 'clip Y')
    assert_range(layout[:clip_z], 'clip Z')
    assert_gap_at_least(layout[:clip_y][0] - layout[:sleeve_y][1],
                        'insertion sleeve to rear retaining clips')
    layout[:clips].each do |range|
      assert_range(range, 'retaining clip X')
      assert_operator range[0], :>=, 0.0
      assert_operator range[1], :<=, layout[:width]
    end
    layout[:clips].each_cons(2) do |left, right|
      assert_gap_at_least(right[0] - left[1], 'adjacent retaining clips')
    end
    assert_operator layout[:clip_z][0], :>=, 0.0
    assert_operator layout[:clip_z][1], :<=, layout[:height]
  end

  def assert_control_obstructions_inside_aperture(layout)
    rectangle, circle = layout[:control_obstructions]
    assert_equal :rectangle, rectangle[:kind]
    assert_operator rectangle[:x][0], :>=, layout[:sleeve_inner_x][0]
    assert_operator rectangle[:x][1], :<=, layout[:sleeve_inner_x][1]
    assert_operator rectangle[:z][0], :>=, layout[:sleeve_inner_z][0]
    assert_operator rectangle[:z][1], :<=, layout[:sleeve_inner_z][1]

    assert_equal :circle, circle[:kind]
    assert_operator circle[:center][0] - circle[:radius],
                    :>=, layout[:sleeve_inner_x][0]
    assert_operator circle[:center][0] + circle[:radius],
                    :<=, layout[:sleeve_inner_x][1]
    assert_operator circle[:center][1] - circle[:radius],
                    :>=, layout[:sleeve_inner_z][0]
    assert_operator circle[:center][1] + circle[:radius],
                    :<=, layout[:sleeve_inner_z][1]
  end

  def layout_min_y(layout)
    ranges = [layout[:frame_y], layout[:sleeve_y], layout[:bridge_y]]
    ranges << layout[:fastener_y] if layout[:fastener_y]
    ranges << layout[:clip_y] if layout[:clip_y]
    ranges.map { |range| range[0] }.min
  end

  def layout_max_y(layout)
    ranges = [layout[:frame_y], layout[:sleeve_y], layout[:bridge_y]]
    ranges << layout[:fastener_y] if layout[:fastener_y]
    ranges << layout[:clip_y] if layout[:clip_y]
    profile_max = layout[:blade_profile].map { |point| point[0] }.max
    [ranges.map { |range| range[1] }.max, profile_max].max
  end

  def assert_range(range, label)
    assert_equal 2, range.length, "#{label} must have two endpoints"
    assert_operator range[1], :>, range[0], "#{label} has no positive extent"
  end

  def assert_gap_at_least(gap, label)
    assert_operator gap + TOLERANCE, :>=, MIN_VISUAL_GAP,
                    "#{label} is only #{gap.round(3)} mm"
  end
end

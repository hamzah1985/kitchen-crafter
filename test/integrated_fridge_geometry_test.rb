require 'minitest/autorun'
require 'minitest/mock'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'

class IntegratedFridgeGeometryTest < Minitest::Test
  Builder = KitchenCrafter::Builder
  TOLERANCE = 0.001

  def test_published_reference_product_and_door_zones_are_exact
    assert_equal 'integrated_fridge_freezer_540',
                 Builder::INTEGRATED_FRIDGE_540_MODEL_ID
    assert_equal [540.0, 545.0, 1850.0],
                 [Builder::INTEGRATED_FRIDGE_540_WIDTH, Builder::INTEGRATED_FRIDGE_540_DEPTH,
                  Builder::INTEGRATED_FRIDGE_540_HEIGHT]
    assert_equal [210, 79],
                 [Builder::INTEGRATED_FRIDGE_540_FRIDGE_CAPACITY_L,
                  Builder::INTEGRATED_FRIDGE_540_FREEZER_CAPACITY_L]
    assert_in_delta Builder::INTEGRATED_FRIDGE_540_HEIGHT,
                    Builder::INTEGRATED_FRIDGE_540_DOOR_BOTTOM_OFFSET +
                    Builder::INTEGRATED_FRIDGE_540_FREEZER_DOOR_HEIGHT +
                    Builder::INTEGRATED_FRIDGE_540_DOOR_CENTRE_OFFSET +
                    Builder::INTEGRATED_FRIDGE_540_FRIDGE_DOOR_HEIGHT +
                    Builder::INTEGRATED_FRIDGE_540_DOOR_TOP_OFFSET,
                    TOLERANCE
    assert_in_delta 95.0, Builder::INTEGRATED_FRIDGE_540_DOOR_OPEN_DEG, TOLERANCE
  end

  def test_reference_host_centres_product_and_preserves_air_paths
    layout = Builder.integrated_fridge_540_layout

    assert layout[:valid], layout[:errors].join(' ')
    assert_equal [], layout[:errors]
    assert_in_delta 564.0, layout[:clear_width], TOLERANCE
    assert_in_delta 12.0, layout[:side_clearance], TOLERANCE
    assert_in_delta 30.0, layout[:appliance_x], TOLERANCE
    assert_in_delta 21.0, layout[:appliance_y], TOLERANCE
    assert_in_delta 100.0, layout[:appliance_z], TOLERANCE
    assert_in_delta 37.0, layout[:rear_air_channel], TOLERANCE
    assert_in_delta 112.0, layout[:top_clearance], TOLERANCE
    assert_in_delta 1962.0, layout[:cavity_height], TOLERANCE
    assert_in_delta 282.0, layout[:top_free_area_cm2], TOLERANCE
    assert_operator layout[:top_free_area_cm2], :>=,
                    Builder::INTEGRATED_FRIDGE_540_VENT_AREA_MIN_CM2
  end

  def test_build270_housing_has_two_full_width_doors_without_an_upper_infill
    [2000, 2200].product(%w[left right]).each do |frame_height, hinge|
      doors = []
      Builder.stub(:door_row, lambda { |*args| doors << args }) do
        Builder.build_fridge_freezer_housing(nil, nil, 600, 600, frame_height,
          80, hinge, 'smooth', nil, nil, 100.0, nil, nil, false)
      end
      assert_equal 2, doors.length
      assert_equal [82.0, 682.0], doors.map { |args| args[3] }
      assert_equal [596.0, frame_height - 604.0], doors.map { |args| args[4] }
      assert_equal [:top, :bottom], doors.map { |args| args[6] }
      assert doors.all? { |args| args[5] == hinge && args[10] == 'single' }
      assert doors.all? { |args| args[11][:hinge_model] == 'integrated_95' }
      assert_equal [0.0, 0.0], doors.map { |args| args[9] }
    end
  end

  def test_compartment_liners_leave_the_front_open_and_close_at_the_rear
    layout = Builder.integrated_fridge_540_interior_liner_layout

    assert_equal 4, Builder::INTEGRATED_FRIDGE_540_GEOMETRY_REVISION
    assert_in_delta 42.0, layout[:side_y], TOLERANCE
    assert_in_delta 503.0, layout[:back_y], TOLERANCE
    assert_in_delta 461.0, layout[:side_depth], TOLERANCE
    assert_in_delta 8.0, layout[:back_thickness], TOLERANCE
    assert_in_delta layout[:back_y], layout[:side_y] + layout[:side_depth],
                    TOLERANCE
    assert_operator layout[:back_y], :>, Builder::INTEGRATED_FRIDGE_540_DEPTH * 0.9
    assert_operator layout[:back_y] + layout[:back_thickness], :<,
                    Builder::INTEGRATED_FRIDGE_540_DEPTH
  end

  def test_installation_fixing_blocks_are_not_preview_geometry
    source = File.read(File.expand_path('../kitchen_crafter/builder.rb', __dir__),
                       encoding: 'UTF-8').gsub("\r\n", "\n")
    body = source[/def build_integrated_fridge_540_installation_hardware.*?^    end$/m].to_s

    assert_includes body, 'emitting no geometry'
    refute_match(/\badd_(?:box|microbeveled_box|hardware_part)\b/, body)
  end

  def test_ventilated_support_shelf_has_twenty_real_open_slots
    layout = Builder.integrated_fridge_540_ventilated_shelf_layout

    assert_equal Builder::INTEGRATED_FRIDGE_540_SUPPORT_SHELF_GEOMETRY_REVISION,
                 layout[:revision]
    assert_equal 20, layout[:slot_count]
    assert_equal 20, layout[:slot_ranges].length
    assert_in_delta 23.4, layout[:slot_width], TOLERANCE
    assert_in_delta 44.0, layout[:slot_depth], TOLERANCE
    assert_in_delta 205.92, layout[:free_area_cm2], 0.01
    assert_operator layout[:free_area_cm2], :>=,
                    Builder::INTEGRATED_FRIDGE_540_VENT_AREA_MIN_CM2

    layout[:slot_ranges].each_cons(2) do |left, right|
      assert_in_delta layout[:rib_width], right[0] - left[1], TOLERANCE
    end
    assert_in_delta layout[:slot_depth],
                    layout[:slot_y][1] - layout[:slot_y][0], TOLERANCE
  end

  def test_invalid_hosts_fail_for_width_depth_height_and_vent_area
    refute Builder.integrated_fridge_540_layout(595, 600, 2000)[:valid]
    refute Builder.integrated_fridge_540_layout(600, 599, 2000)[:valid]
    refute Builder.integrated_fridge_540_layout(600, 600, 1893)[:valid]

    thick_side = Builder.integrated_fridge_540_layout(
      600, 600, 2000, 80, 25, 19, 16
    )
    refute thick_side[:valid]
    assert_operator thick_side[:support_shelf][:free_area_cm2], :<,
                    Builder::INTEGRATED_FRIDGE_540_VENT_AREA_MIN_CM2
  end

  def test_solid_plinth_needs_the_intake_grille_but_open_legs_do_not
    solid = Builder.integrated_fridge_540_layout(
      600, 600, 2000, 64, 18, 19, 16, 'plinth'
    )
    refute solid[:valid]
    assert_match(/65 mm plinth/, solid[:errors].join(' '))
    refute solid[:open_base]

    open = Builder.integrated_fridge_540_layout(
      600, 600, 2000, 64, 18, 19, 16, 'legs'
    )
    assert open[:valid], open[:errors].join(' ')
    assert open[:open_base]
    assert_equal 'legs', open[:base_style]
  end

  def test_build270_housing_metadata_and_absent_interior
    [2000, 2200].each do |height|
      host = Builder.integrated_fridge_540_layout(600, 600, height)
      attributes = Builder.integrated_fridge_540_appliance_attributes(host, 'right', 1.0)
      assert_equal 600, attributes['furniture_front_lower_nominal_mm']
      assert_equal height - 600, attributes['furniture_front_upper_nominal_mm']
      assert_equal 'sliding_linked_furniture_fronts', attributes['door_coupling']
      assert_equal 0.0, attributes['door_open_fraction']
      assert_equal false, attributes['interior_modeled']
      assert_equal 270, attributes['housing_reference_build']
      %w[adjustable_glass_shelves bottle_shelves crisper_drawers freezer_drawers door_balconies].each do |key|
        assert_equal 0, attributes[key]
      end
    end
    source = File.read(File.expand_path('../kitchen_crafter/builder.rb', __dir__))
    product = source[/def build_integrated_fridge_540_product.*?^    end$/m]
    refute_includes product, 'build_integrated_fridge_540_fridge_compartment('
    refute_includes product, 'build_integrated_fridge_540_freezer_compartment('
    inner = source[/def build_integrated_fridge_540_inner_door.*?^    end$/m]
    refute_includes inner, 'build_integrated_fridge_540_door_balcony('
    refute_includes inner, 'Ribbed Freezer Inner Door'
  end
end

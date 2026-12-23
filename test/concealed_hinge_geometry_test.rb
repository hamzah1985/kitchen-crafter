require 'minitest/autorun'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'

# Numeric regression coverage for the standard concealed-cup hinge. The live
# SketchUp/OpenCutList harness verifies the realized component hierarchy; these
# tests pin the handed placement and no-exterior-block envelope independently
# of rendering.
class ConcealedHingeGeometryTest < Minitest::Test
  Builder = KitchenCrafter::Builder

  def setup
    Builder.instance_variable_set(
      :@construction_opts, Builder::CONSTRUCTION_DEFAULTS
    )
  end

  def teardown
    Builder.instance_variable_set(:@construction_opts, nil)
  end

  def test_default_left_and_right_mounts_stay_on_cabinet_interior_side
    left = Builder.standard_concealed_hinge_layout(1, 0.0, 'clip_110')
    right = Builder.standard_concealed_hinge_layout(-1, 0.0, 'clip_110')

    assert_equal Builder::HINGE_GEOMETRY_REVISION,
                 left[:geometry_revision]
    assert_in_delta 16.0, left[:mount_inset_mm], 0.001
    assert_equal [16.0, 27.0], left[:fixed_x_range_mm]
    assert_equal [-27.0, -16.0], right[:fixed_x_range_mm]
    assert_operator left[:fixed_x_range_mm].first, :>=, 0.0
    assert_operator right[:fixed_x_range_mm].last, :<=, 0.0
    assert_in_delta 5.0, left[:cup_edge_clearance_mm], 0.001
    assert_in_delta 1.2, left[:arm_channel_wall_mm], 0.001
  end

  def test_preview_compensation_exactly_cancels_signed_door_rotation
    [1, -1].each do |dir|
      [0.0, 37.5, 110.0, 155.0].each do |angle|
        layout = Builder.standard_concealed_hinge_layout(
          dir, angle, 'clip_155'
        )

        assert_in_delta 0.0,
                        layout[:door_rotation_deg] +
                          layout[:fixed_inverse_rotation_deg],
                        0.0001
      end
    end
  end

  def test_155_degree_hinge_uses_long_arm_without_moving_mounting_plane
    normal = Builder.standard_concealed_hinge_layout(1, 110.0, 'clip_110')
    wide = Builder.standard_concealed_hinge_layout(1, 155.0, 'clip_155')

    assert_in_delta 62.0, normal[:arm_length_mm], 0.001
    assert_in_delta 78.0, wide[:arm_length_mm], 0.001
    assert_equal normal[:fixed_x_range_mm], wide[:fixed_x_range_mm]
    assert_equal normal[:mount_inset_mm], wide[:mount_inset_mm]
  end

  def test_configurable_panel_and_reveal_drive_the_real_inner_mounting_face
    Builder.instance_variable_set(
      :@construction_opts,
      Builder::CONSTRUCTION_DEFAULTS.merge(
        panel_thickness: 22.0,
        front_reveal: 3.0
      )
    )

    left = Builder.standard_concealed_hinge_layout(1)
    right = Builder.standard_concealed_hinge_layout(-1)

    assert_in_delta 19.0, left[:mount_inset_mm], 0.001
    assert_equal [19.0, 30.0], left[:fixed_x_range_mm]
    assert_equal [-30.0, -19.0], right[:fixed_x_range_mm]
    assert_operator left[:fixed_outer_anchor_x_mm],
                    :>, left[:mount_inset_mm]
    assert_operator right[:fixed_x_range_mm].last, :<=, 0.0
  end
end

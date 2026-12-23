require 'minitest/autorun'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'

# Regression contracts for purchased-appliance presentation geometry. These
# checks deliberately leave the outer Hardware component hierarchy alone: the
# fixes are internal clearance changes, so cache revisions must change while
# OpenCutList continues to see one purchased item per product.
class AccessoryGeometryRegressionTest < Minitest::Test
  Builder = KitchenCrafter::Builder
  ROOT = File.expand_path('..', __dir__).freeze
  BUILDER_PATH = File.join(ROOT, 'kitchen_crafter', 'builder.rb').freeze
  LAYOUT_BUILDER_PATH =
    File.join(ROOT, 'kitchen_crafter', 'layout_builder.rb').freeze

  class PresentationEntities
    attr_reader :faces

    def initialize
      @faces = []
    end

    def add_group
      PresentationGroup.new
    end

    def add_face(*points)
      points = points.first if points.length == 1 && points.first.is_a?(Array)
      @faces << points
      true
    end

    def grep(_klass)
      []
    end
  end

  class PresentationGroup
    attr_accessor :material, :name
    attr_reader :entities

    def initialize
      @entities = PresentationEntities.new
    end
  end

  def setup
    @builder = File.read(BUILDER_PATH, encoding: 'UTF-8')
    @layout_builder = File.read(LAYOUT_BUILDER_PATH, encoding: 'UTF-8')
  end

  def test_every_cooktop_publishes_the_plane_that_bears_on_the_worktop
    expected = {
      Builder::COOKTOP_600_FRONT => [43.0, 45.0],
      Builder::COOKTOP_400_FRONT => [43.0, 45.0],
      Builder::GAS_HOB_600_FRONT => [55.0, 63.0],
      Builder::GAS_HOB_780_FRONT => [100.0, 108.0]
    }

    expected.each do |front, (mounting_plane, surface_plane)|
      product = Builder.cooktop_product(front)

      assert_equal mounting_plane, product[:mounting_plane_height], front
      assert_equal mounting_plane,
                   Builder.cooktop_mounting_plane_height(product), front
      assert_equal surface_plane, Builder.cooktop_surface_height(product), front
      assert_operator surface_plane, :>, mounting_plane, front
      assert_operator product[:geometry_revision], :>=, 2,
                      "#{front} changed geometry must invalidate cached definitions"
    end

    electric = Builder.cooktop_product(Builder::COOKTOP_600_FRONT)
    assert_equal 2.0, Builder::ELECTRIC_COOKTOP_GLASS_THICKNESS
    assert_equal 2.0,
                 Builder.cooktop_surface_height(electric) -
                 Builder.cooktop_mounting_plane_height(electric)
  end

  def test_layout_placement_uses_the_mounting_plane_not_the_visible_top
    source = method_source(@layout_builder, 'attach_cooktop')

    assert_equal 0.1, Builder::COOKTOP_INSTALL_CLEARANCE
    assert_includes source, 'Builder.cooktop_mounting_plane_height(product)'
    assert_includes source, 'Builder::COOKTOP_INSTALL_CLEARANCE'
    refute_includes source, 'Builder.cooktop_surface_height(product)'
  end

  def test_gas_hob_gasket_and_underbody_stop_short_of_the_glass
    visual = method_source(@builder, 'build_gas_cooktop_visual')
    underbody = method_source(@builder, 'add_gas_hob_underbody')

    assert_equal 0.1, Builder::COOKTOP_LAYER_GAP
    assert_equal 8.0, Builder::GAS_HOB_GLASS_THICKNESS
    assert_includes visual, 'glass_t = GAS_HOB_GLASS_THICKNESS'
    assert_match(/1\.0 - COOKTOP_LAYER_GAP/m, visual)
    assert_match(
      /gasket_z = surface_z - GAS_HOB_GLASS_THICKNESS - 1\.0/m,
      underbody
    )
    assert_includes underbody,
                    'body_top = gasket_z - COOKTOP_LAYER_GAP'
    assert_match(/body_h = \[body_top - body_z, 18\.0\]\.max/m, underbody)
    assert_includes underbody,
                    "bottom_air = product[:air_injection].to_s == 'bottom'"
    assert_includes underbody, 'cover_z = bottom_air ? vent_height + COOKTOP_LAYER_GAP : 0.0'
    assert_includes underbody, 'cover_top = body_z - COOKTOP_LAYER_GAP * 2.0'
    assert_includes underbody, 'cover_h = cover_top - cover_z'
    assert_match(/body_y \+ 28\.0, cover_z,\s*\n?\s*body_w - 68\.0, body_d - 56\.0, cover_h/m,
                 underbody)
    assert_match(/body_d \* 0\.18, vent_height, 1\.0/m, underbody)
  end

  def test_gas_hob_glass_has_all_four_edge_highlights_and_a_new_cache_revision
    visual = method_source(@builder, 'build_gas_cooktop_visual')

    [Builder::GAS_HOB_600_FRONT, Builder::GAS_HOB_780_FRONT].each do |front|
      assert_equal 3, Builder.cooktop_product(front)[:geometry_revision], front
    end
    assert_includes visual, "highlights.name = 'Four Bevelled Glass Edge Highlights'"
    assert_equal 4,
                 visual.scan(/add_microbeveled_box\(highlights\.entities/).length
    assert_includes visual, '7.0, depth - 5.0'
    assert_includes visual, 'width - 5.0, 7.0'
    assert_includes visual, 'highlights.material = palette[:glass_highlight]'
  end

  def test_washer_safety_glass_has_a_real_shallow_convex_profile
    profile = Builder.washing_machine_convex_glass_profile
    helper = method_source(@builder, 'add_washing_machine_convex_glass')
    door = method_source(
      @builder, 'build_freestanding_washing_machine_600_door'
    )

    assert_equal 3, Builder::FREESTANDING_WASHING_MACHINE_600_GEOMETRY_REVISION
    assert_equal [0.0, 14.0], profile.first
    assert_equal [158.0, 20.0], profile.last
    assert_equal 6, profile.length
    profile.each_cons(2) do |inner, outer|
      assert_operator outer[0], :>, inner[0]
      assert_operator outer[1], :>, inner[1]
    end
    assert_operator Builder::FREESTANDING_WASHING_MACHINE_600_GLASS_REAR_Y,
                    :>, profile.last[1]
    assert_includes helper, 'front_rings.each_cons(2)'
    assert_includes helper, 'ge.add_face(rear_ring.reverse)'
    refute_match(/\bcomponentize_group_part\s*\(/, helper)
    assert_includes door, 'add_washing_machine_convex_glass'
    refute_match(/glass\s*=\s*cyl\(/, door)

    glass = Builder.add_washing_machine_convex_glass(
      PresentationEntities.new, 300.0, 475.0, :smoked_glass
    )
    assert_equal :smoked_glass, glass.material
    assert_equal 289, glass.entities.faces.length
    front = glass.entities.faces.first
    front_normal = (front[1] - front[0]).cross(front[2] - front[0])
    assert_operator front_normal.y, :<, 0.0,
                    'the convex face must point toward the room'
    rear = glass.entities.faces.last
    assert rear.all? do |point|
      (point.y / Builder::MM -
       Builder::FREESTANDING_WASHING_MACHINE_600_GLASS_REAR_Y).abs < 0.001
    end
  end

  def test_washer_fake_mesh_is_closed_and_consistently_wound
    glass = Builder.add_washing_machine_convex_glass(
      PresentationEntities.new, 300.0, 475.0, :smoked_glass
    )
    directions = presentation_mesh_edge_directions(glass.entities.faces)

    assert directions.values.all? { |uses| uses.length == 2 },
           'every edge in the complete fake mesh must have two incident faces'
    consistently_wound = directions.values.all? do |uses|
      uses.length == 2 && uses[0] == uses[1].reverse
    end
    assert consistently_wound,
           'adjacent fake-mesh faces must traverse their shared edge oppositely'

    missing_cap = glass.entities.faces[0...-1]
    open_directions = presentation_mesh_edge_directions(missing_cap)
    assert open_directions.values.any? { |uses| uses.length == 1 },
           'removing the rear cap must expose boundary edges'

    duplicated_face = glass.entities.faces + [glass.entities.faces.first]
    non_manifold_directions = presentation_mesh_edge_directions(duplicated_face)
    assert non_manifold_directions.values.any? { |uses| uses.length == 3 },
           'duplicating a face must produce non-manifold edge incidence'
  end

  def test_induction_face_is_full_footprint_and_has_no_false_perimeter_layers
    source = method_source(@builder, 'build_induction_cooktop_visual')

    assert_operator Builder::COOKTOP_LAYER_GAP, :>, 0.0
    assert_includes source, 'mounting_z = cooktop_mounting_plane_height(product)'
    assert_includes source, 'chassis_h = mounting_z - COOKTOP_LAYER_GAP'
    assert_includes source,
                    'ELECTRIC_COOKTOP_GLASS_THICKNESS - COOKTOP_LAYER_GAP'
    assert_match(
      /add_microbeveled_box\(glass\.entities, 0\.0, 0\.0, mounting_z,/m,
      source
    )
    assert_includes source, 'width, depth, glass_t'
    refute_includes source, 'Stainless Steel Perimeter Trim'
    refute_includes source, 'width - 10.0'
  end

  def test_changed_hood_and_cooker_geometry_invalidate_cached_definitions
    assert_operator Builder::FREESTANDING_COOKER_600_GEOMETRY_REVISION, :>=, 2
    assert_operator Builder::INTEGRATED_HOOD_GEOMETRY_REVISION, :>=, 4
    assert_operator Builder::WALL_MOUNTED_HOOD_598_GEOMETRY_REVISION, :>=, 2

    cooker = method_source(@builder, 'build_freestanding_cooker_600')
    integrated = method_source(@builder, 'integrated_hood_geometry_signature')
    wall = method_source(@builder, 'wall_mounted_hood_598_geometry_signature')
    assert_includes cooker, 'FREESTANDING_COOKER_600_GEOMETRY_REVISION'
    assert_includes integrated, 'INTEGRATED_HOOD_GEOMETRY_REVISION'
    assert_includes wall, 'WALL_MOUNTED_HOOD_598_GEOMETRY_REVISION'
  end

  def test_combi_mounting_ears_are_recessed_behind_the_decorative_fascia
    chassis = method_source(@builder, 'build_combi_microwave_chassis')

    assert_equal 2, Builder::COMBI_MICROWAVE_595_GEOMETRY_REVISION
    assert_includes chassis, 'mounting_ear_y = COMBI_MICROWAVE_595_FRONT_PACK'
    assert_match(
      /add_box\(folds\.entities,\s*4\.0,\s*mounting_ear_y,\s*21\.0/m,
      chassis
    )
    assert_match(
      /COMBI_MICROWAVE_595_WIDTH - 17\.5,\s*\n?\s*mounting_ear_y,\s*21\.0/m,
      chassis
    )
    refute_match(
      /add_box\(folds\.entities,\s*4\.0,\s*0\.0,\s*21\.0/m,
      chassis
    )
  end

  def test_freestanding_cooker_chassis_no_longer_occupies_the_deck_volume
    chassis = method_source(@builder, 'build_freestanding_cooker_600_chassis')
    burner = method_source(@builder, 'add_freestanding_cooker_600_burner')

    refute_match(/24\.0,\s*592\.0,\s*882\.0/m, chassis)
    refute_match(/552\.0,\s*16\.0,\s*882\.0/m, chassis)
    refute_match(/552\.0,\s*40\.0,\s*185\.0/m, chassis)
    refute_match(/\[cx,\s*cy,\s*900\.0\],\s*\[cx,\s*cy,\s*902\.0\]/m,
                 burner)
  end

  def test_integrated_hood_fold_and_filter_contracts_remove_known_overlaps
    hood = method_source(@builder, 'build_integrated_hood_accessory')
    filter = method_source(@builder, 'build_integrated_hood_filter')

    # The old full-width channel folds occupied the same 2 mm corner volumes as
    # the outer wall and the top/bottom folds.
    refute_match(
      /box_solid\(channels\.entities,\s*channel_x,\s*channel_y,\s*channel_z,\s*fold_w,\s*shell_t,\s*channel_height\)/m,
      hood
    )
    refute_match(
      /box_solid\(channels\.entities,\s*channel_x,\s*channel_y,\s*channel_z,\s*fold_w,\s*channel_depth,\s*shell_t\)/m,
      hood
    )

    # Both old mesh directions ended at -1.90 mm and occupied the same patches
    # at every crossing; the base also extended beneath the perimeter frame.
    refute_match(/-2\.35,\s*\n?\s*0\.9,\s*inner_depth,\s*0\.45/m, filter)
    refute_match(/-2\.4,\s*\n?\s*inner_width,\s*0\.9,\s*0\.5/m, filter)

    assert_equal 5, Builder::INTEGRATED_HOOD_GEOMETRY_REVISION
    assert_equal 0.6, Builder::HOOD_FILTER_MESH_FRAME_CLEARANCE
    assert_equal 0.6, Builder::HOOD_FILTER_MESH_CROSS_CLEARANCE
    assert_includes filter, 'mesh_frame_clearance = HOOD_FILTER_MESH_FRAME_CLEARANCE'
    assert_includes filter, 'mesh_cross_clearance = HOOD_FILTER_MESH_CROSS_CLEARANCE'
    assert_includes filter,
                    'horizontal_z = vertical_z + mesh_bar_height + mesh_cross_clearance'
  end

  def test_wall_hood_no_longer_stacks_filter_dial_and_mounting_rail_on_host_faces
    filter = method_source(
      @builder, 'build_wall_mounted_hood_598_filter_and_controls'
    )
    internals = method_source(@builder, 'build_wall_mounted_hood_598_internals')

    refute_match(
      /add_box\(underside\.entities,\s*18\.0,\s*20\.0,\s*11\.5,\s*width\s*-\s*36\.0,\s*depth\s*-\s*38\.0,\s*2\.5\)/m,
      filter
    )
    refute_match(
      /add_box\(filter\.entities,\s*filter_x,\s*filter_y,\s*8\.5,\s*filter_width,\s*filter_depth,\s*3\.0\)/m,
      filter
    )
    refute_match(
      /add_microbeveled_box\(mounting\.entities,\s*104\.0,\s*depth\s*-\s*5\.0,\s*148\.0,\s*width\s*-\s*208\.0,\s*5\.0,\s*22\.0/m,
      internals
    )

    assert_equal 3, Builder::WALL_MOUNTED_HOOD_598_GEOMETRY_REVISION
    assert_includes filter,
                    'mesh_frame_clearance = HOOD_FILTER_MESH_FRAME_CLEARANCE'
    assert_includes filter,
                    'mesh_cross_clearance = HOOD_FILTER_MESH_CROSS_CLEARANCE'
    assert_includes filter,
                    'horizontal_z = vertical_z + mesh_bar_height + mesh_cross_clearance'
    assert_match(
      /filter_y - 10\.0,\s*5\.0,\s*42\.0,\s*17\.0,\s*2\.0,\s*2\.0/m,
      filter
    )
  end

  def test_refrigerator_intakes_use_open_grilles_and_derived_metadata
    bar = method_source(
      @builder, 'build_under_counter_fridge_compressor_base'
    )
    bar_product = method_source(
      @builder, 'build_under_counter_fridge_product'
    )
    bar_attributes = method_source(
      @builder, 'under_counter_fridge_attributes'
    )
    top = method_source(@builder, 'build_top_freezer_700_feet_and_rear')
    top_product = method_source(
      @builder, 'build_freestanding_fridge_top_freezer_700'
    )
    top_attributes = method_source(
      @builder, 'freestanding_fridge_top_freezer_700_attributes'
    )

    assert_includes bar, 'under_counter_fridge_front_grille_layout'
    assert_includes bar, 'build_open_refrigeration_grille'
    assert_includes bar, "intake.name = 'Open Front Compressor Intake Grille'"
    assert_includes bar, 'grille_layout[:control_obstructions]'
    assert_includes bar, 'display_obstruction[:x][0]'
    assert_includes bar, 'button_obstruction[:center]'
    refute_match(
      /hardware_box\(base\.entities,\s*0\.0,\s*0\.0,\s*0\.0,\s*\n?\s*UNDER_COUNTER_FRIDGE_WIDTH/m,
      bar
    )
    assert_includes bar_product, 'REFRIGERATION_GRILLE_GEOMETRY_REVISION'
    assert_includes bar_attributes,
                    "'front_intake_free_area_cm2' => intake_layout[:free_area_cm2]"
    assert_includes bar_attributes,
                    "'front_intake_geometry_revision' => intake_layout[:revision]"
    assert_includes bar_attributes,
                    "'front_intake_gross_free_area_cm2' =>"
    assert_includes bar_attributes,
                    "'front_intake_control_obstruction_area_cm2' =>"

    assert_includes top, 'top_freezer_700_refrigeration_grille_layout'
    assert_includes top, 'build_open_refrigeration_grille'
    assert_includes top, "intake.name = 'Bottom Air Intake Grille'"
    assert_includes top, 'intake_layout[:free_area_cm2]'
    assert_includes top, 'intake_layout[:revision]'
    refute_includes top, '210.0'
    assert_includes top_product, 'REFRIGERATION_GRILLE_GEOMETRY_REVISION'
    assert_includes top_attributes,
                    "'bottom_intake_free_area_cm2' => intake_layout[:free_area_cm2]"
    assert_includes top_attributes,
                    "'bottom_intake_geometry_revision' => intake_layout[:revision]"
  end

  private

  def presentation_mesh_edge_directions(faces)
    faces.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |face, map|
      face.each_with_index do |point, index|
        following = face[(index + 1) % face.length]
        first_key = presentation_point_key(point)
        following_key = presentation_point_key(following)
        edge_key = [first_key, following_key].sort
        map[edge_key] << [first_key, following_key]
      end
    end
  end

  def presentation_point_key(point)
    [point.x.to_f.round(8), point.y.to_f.round(8), point.z.to_f.round(8)]
  end

  def method_source(source, name)
    header = source.match(
      /^([ \t]*)def (?:self\.)?#{Regexp.escape(name)}(?=[(\s]).*$/
    )
    body = ''
    if header
      tail = source[header.end(0)..]
      peer = tail.match(/^#{Regexp.escape(header[1])}def (?:self\.)?/)
      finish = peer ? header.end(0) + peer.begin(0) : source.length
      body = source[header.begin(0)...finish]
    end
    refute_empty body, "could not locate #{name}"
    body
  end
end

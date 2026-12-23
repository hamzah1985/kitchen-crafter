require 'minitest/autorun'
require 'minitest/mock'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'

# This test exercises the real Shaker builder and directional-finish pass without
# loading SketchUp. The shared support stub deliberately stays tiny, so the
# geometry needed by this regression lives here rather than broadening every
# geometry-independent unit test.
module Geom
  unless const_defined?(:Point3d)
    class Point3d
      attr_reader :x, :y, :z

      def initialize(x = 0, y = nil, z = nil)
        x, y, z = x if y.nil? && z.nil? && x.respond_to?(:to_ary)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
      end

      def -(other)
        Vector3d.new(x - other.x, y - other.y, z - other.z)
      end
    end
  end

  unless const_defined?(:Vector3d)
    class Vector3d
      attr_reader :x, :y, :z

      def initialize(x, y, z)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
      end

      def dot(other)
        x * other.x + y * other.y + z * other.z
      end

      def length
        Math.sqrt(dot(self))
      end

      def normalize
        magnitude = length
        return self if magnitude.zero?

        self.class.new(x / magnitude, y / magnitude, z / magnitude)
      end
    end
  end

  class Transformation
    def *(other)
      offset = origin.respond_to?(:to_ary) ? origin.to_ary : [origin.x, origin.y, origin.z]
      if other.is_a?(Transformation)
        child = other.origin.respond_to?(:to_ary) ? other.origin.to_ary : [other.origin.x, other.origin.y, other.origin.z]
        return self.class.new([offset[0].to_f + child[0].to_f,
                               offset[1].to_f + child[1].to_f,
                               offset[2].to_f + child[2].to_f])
      end
      return other unless other.is_a?(Point3d)

      Point3d.new(other.x + offset[0].to_f,
                  other.y + offset[1].to_f,
                  other.z + offset[2].to_f)
    end
  end
end

module Sketchup
  unless const_defined?(:Color)
    class Color
      attr_reader :red, :green, :blue

      def initialize(red, green, blue)
        @red = red
        @green = green
        @blue = blue
      end
    end
  end

  class << self
    attr_accessor :test_active_model

    def active_model
      test_active_model
    end
  end
end

class ShakerDirectionTest < Minitest::Test
  Builder = KitchenCrafter::Builder
  EPSILON = 1.0e-7

  Vertex = Struct.new(:position)

  class Bounds
    attr_reader :min, :max, :center

    def initialize(points)
      xs = points.map(&:x)
      ys = points.map(&:y)
      zs = points.map(&:z)
      @min = Geom::Point3d.new(xs.min, ys.min, zs.min)
      @max = Geom::Point3d.new(xs.max, ys.max, zs.max)
      @center = Geom::Point3d.new((min.x + max.x) / 2.0,
                                  (min.y + max.y) / 2.0,
                                  (min.z + max.z) / 2.0)
    end
  end

  class Face < Sketchup::Face
    attr_accessor :material
    attr_reader :positioned_material, :pushpull_distance

    def initialize(points)
      @points = points
      @attributes = {}
    end

    def vertices
      @points.map { |point| Vertex.new(point) }
    end

    def bounds
      Bounds.new(@points)
    end

    def normal
      a = @points[1] - @points[0]
      b = @points[2] - @points[0]
      Geom::Vector3d.new(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
      ).normalize
    end

    def reverse!
      @points.reverse!
      self
    end

    def valid?
      true
    end

    def get_attribute(dictionary, key, default = nil)
      @attributes.fetch([dictionary, key], default)
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end

    def position_material(material, mapping, front)
      @positioned_material = [material, mapping, front]
    end

    def pushpull(distance)
      @pushpull_distance = distance
    end
  end

  class Entities
    attr_reader :faces

    def initialize(faces = [])
      @faces = faces
    end

    def add_face(*points)
      points = points.first if points.length == 1 && points.first.is_a?(Array)
      points = points.map do |point|
        point.is_a?(Geom::Point3d) ? point : Geom::Point3d.new(point)
      end
      Face.new(points).tap { |face| @faces << face }
    end

    def grep(klass)
      @faces.grep(klass)
    end

    def to_a
      @faces.dup
    end
  end

  class Material
    attr_accessor :color, :alpha, :texture
    attr_reader :name

    def initialize(name, color, texture = nil)
      @name = name
      @color = color
      @texture = texture
      @alpha = 1.0
      @attributes = {}
    end

    def get_attribute(dictionary, key, default = nil)
      @attributes.fetch([dictionary, key], default)
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end
  end

  class DirectionalDefinition
    attr_reader :entities, :bounds

    def initialize(entities = [], center = [0, 0, 0])
      @entities = entities
      @bounds = Struct.new(:center).new(Geom::Point3d.new(center))
    end
  end

  class DirectionalGroup < Sketchup::Group
    attr_reader :definition, :transformation, :persistent_id
    attr_accessor :name, :material

    def initialize(name, material, persistent_id, origin, children = [])
      @name = name
      @material = material
      @persistent_id = persistent_id
      @transformation = Geom::Transformation.new(origin)
      @definition = DirectionalDefinition.new(children)
    end
  end

  class Materials
    def initialize
      @materials = {}
    end

    def [](name)
      @materials[name]
    end

    def add(name)
      @materials[name] = Material.new(name, nil)
    end
  end

  Texture = Struct.new(:width, :height)
  Model = Struct.new(:materials)

  def setup
    Sketchup.test_active_model = Model.new(Materials.new)
  end

  def teardown
    Sketchup.test_active_model = nil
  end

  def test_top_stile_corners_keep_vertical_tone_while_only_the_rail_varies
    top_faces = top_flat_frame_faces
    navy = Material.new('Navy', Sketchup::Color.new(24, 56, 89))

    Builder.apply_panel_direction_entities(
      Entities.new(top_faces), navy, true, 'vertical'
    )

    stiles, rails = partition_top_members(top_faces)
    assert_equal 2, stiles.length
    assert_equal 3, rails.length
    assert stiles.all? { |face| face.material.equal?(navy) },
           'full-height stile corners must retain the vertical/base tone'
    assert rails.all? { |face| !face.material.equal?(navy) },
           'only the top rail between the stiles should receive the horizontal tone'
  end

  def test_directional_finish_never_overwrites_an_edge_typed_front_plane
    points = [
      Geom::Point3d.new(0, 0, 0),
      Geom::Point3d.new(10, 0, 0),
      Geom::Point3d.new(10, 0, 10),
      Geom::Point3d.new(0, 0, 10)
    ]
    edge_face = Face.new(points)
    ordinary_face = Face.new(points.map do |point|
      Geom::Point3d.new(point.x + 20, point.y, point.z)
    end)
    owned_edge_face = Face.new(points.map do |point|
      Geom::Point3d.new(point.x + 40, point.y, point.z)
    end)
    edge = Material.new('Edge Band', Sketchup::Color.new(90, 90, 90))
    edge.set_attribute(Builder::OCL_DICT, 'type', Builder::OCL_TYPE_EDGE)
    edge_face.material = edge
    owned_edge = Material.new('KCS Edge Band', Sketchup::Color.new(80, 80, 80))
    owned_edge.set_attribute(Builder::ADICT, 'edge_band_material', true)
    owned_edge_face.material = owned_edge
    navy = Material.new('Navy', Sketchup::Color.new(24, 56, 89))
    entities = Entities.new([edge_face, ordinary_face, owned_edge_face])

    Builder.apply_panel_direction_entities(
      entities, navy, true, 'vertical'
    )

    assert_same edge, edge_face.material
    assert_same owned_edge, owned_edge_face.material
    assert_same navy, ordinary_face.material

    Builder.apply_panel_direction_entities(
      entities, navy, false, 'vertical'
    )

    assert_same edge, edge_face.material,
                'turning direction off must not clear manufacturing edge stock'
    assert_same owned_edge, owned_edge_face.material
    assert_nil ordinary_face.material
  end

  def test_directional_front_collection_keeps_nested_transforms_and_ordinals
    oak = Material.new('Oak', Sketchup::Color.new(180, 140, 95),
                       Texture.new(12.0, 24.0))
    upper = DirectionalGroup.new('Front', oak, 11, [0, 0, 720])
    lower = DirectionalGroup.new('Front', oak, 12, [300, 0, 0])
    cabinet = DirectionalGroup.new('Cabinet', nil, 1, [100, 0, 0], [upper, lower])
    calls = []

    Builder.stub(:apply_panel_direction, lambda { |group, material, enabled,
                                                   texture_direction, transform,
                                                   index, _opts, path|
      calls << [group, material, enabled, texture_direction,
                transform.origin, index, path]
    }) do
      Builder.apply_directional_fronts([cabinet], oak, true, 'vertical')
    end

    assert_equal [upper, lower], calls.map(&:first)
    assert_equal [[100.0, 0.0, 720.0], [400.0, 0.0, 0.0]],
                 calls.map { |call| call[4] }
    assert_equal [0, 1], calls.map { |call| call[5] }
    assert_equal [[1, 11], [1, 12]], calls.map { |call| call[6] }
  end

  def test_all_four_flat_corner_faces_belong_to_the_full_height_stiles
    faces = built_faces
    bottom_end = Builder::SHAKER_RAIL_B * Builder::MM
    top_start = (720 - Builder::SHAKER_RAIL) * Builder::MM
    flat_faces = faces.select do |face|
      face.vertices.all? { |vertex| vertex.position.y.abs < EPSILON }
    end
    bottom_faces = flat_faces.select { |face| face.bounds.max.z <= bottom_end + EPSILON }
    top_faces = flat_faces.select { |face| face.bounds.min.z >= top_start - EPSILON }

    top_stiles, top_rails = partition_top_members(top_faces)
    bottom_stiles, bottom_rails = partition_top_members(bottom_faces)

    assert_equal %w[left_stile right_stile], top_stiles.map { |face| grain_member(face) }.sort
    assert_equal %w[left_stile right_stile], bottom_stiles.map { |face| grain_member(face) }.sort
    assert_equal ['top_rail'], top_rails.map { |face| grain_member(face) }.uniq
    assert_equal ['bottom_rail'], bottom_rails.map { |face| grain_member(face) }.uniq
  end

  def test_smooth_front_uses_the_configured_front_thickness
    with_construction(front_thickness: 25.0) do
      entities = Entities.new
      Builder.add_front(entities, 0, 600, 0, 720, :top, 'smooth')

      y_values = entities.faces.flat_map do |face|
        face.vertices.map { |vertex| vertex.position.y }
      end
      assert_in_delta 25.0 * Builder::MM, y_values.max, EPSILON
    end
  end

  def test_shaker_and_glass_frames_use_the_configured_front_thickness
    with_construction(front_thickness: 25.0) do
      %w[shaker glass].each do |style|
        entities = Entities.new
        assert Builder.build_shaker_front(
          entities, 0, 600, 0, 720, glass: style == 'glass'
        )
        y_values = entities.faces.flat_map do |face|
          face.vertices.map { |vertex| vertex.position.y }
        end
        assert_in_delta 25.0 * Builder::MM, y_values.max, EPSILON, style
      end
    end
  end

  def test_shaker_frame_width_and_panel_recess_are_geometry_inputs
    with_construction(frame_width: 90.0, panel_recess: 12.0) do
      entities = Entities.new
      assert Builder.build_shaker_front(entities, 0, 600, 0, 720)

      panel = entities.faces.find do |face|
        grain_member(face) == 'center_panel'
      end
      refute_nil panel
      assert panel.vertices.all? do |vertex|
        (vertex.position.y - 12.0 * Builder::MM).abs <= EPSILON
      end
      assert_in_delta (90.0 + Builder::SHAKER_BEVEL) * Builder::MM,
                      panel.bounds.min.x, EPSILON
    end
  end

  def test_refined_shaker_has_a_narrow_chamfer_and_shallow_joinery
    faces = built_faces
    panel = faces.find { |face| grain_member(face) == 'center_panel' }
    assert_in_delta (Builder::SHAKER_STILE + 4.0) * Builder::MM,
                    panel.bounds.min.x, EPSILON
    assert_in_delta 8.0 * Builder::MM, panel.bounds.min.y, EPSILON
    seam_floors = faces.select do |face|
      face.vertices.all? { |v| (v.position.y - 0.6 * Builder::MM).abs < EPSILON }
    end
    assert_equal 4, seam_floors.size
    seam_floors.each do |face|
      assert_in_delta 0.3 * Builder::MM,
                      face.bounds.max.x - face.bounds.min.x, EPSILON
    end
  end

  def test_top_stile_corners_keep_vertical_uv_axes_while_the_rail_rotates
    top_faces = top_flat_frame_faces
    oak = Material.new('Oak', Sketchup::Color.new(180, 140, 95),
                       Texture.new(12.0, 24.0))

    Builder.apply_panel_direction_entities(
      Entities.new(top_faces), oak, true, 'vertical',
      Geom::Transformation.new, 0, { texture_match: 'continuous' }, [101]
    )

    stiles, rails = partition_top_members(top_faces)
    stiles.each do |face|
      u_axis, v_axis = positioned_axes(face)
      assert_operator u_axis.x.abs, :>, u_axis.z.abs
      assert_operator v_axis.z.abs, :>, v_axis.x.abs
    end
    rails.each do |face|
      u_axis, v_axis = positioned_axes(face)
      assert_operator u_axis.z.abs, :>, u_axis.x.abs
      assert_operator v_axis.x.abs, :>, v_axis.z.abs
    end
  end

  def test_split_horizontal_rail_faces_share_the_rotated_world_uv_projection
    top_faces = top_flat_frame_faces
    oak = Material.new('Oak', Sketchup::Color.new(180, 140, 95),
                       Texture.new(12.0, 24.0))

    Builder.apply_panel_direction_entities(
      Entities.new(top_faces), oak, true, 'vertical',
      Geom::Transformation.new, 0, { texture_match: 'continuous' }, [101]
    )

    _stiles, rails = partition_top_members(top_faces)
    rails.each do |face|
      mapping = face.positioned_material[1]
      physical_origin = mapping[0]
      uv_origin = mapping[1]
      # A 90-degree rail mapping has U along +Z and V along -X. These
      # projections must hold for every grid fragment or the image restarts at
      # each softened edge.
      assert_in_delta physical_origin.z / oak.texture.width, uv_origin.x, 1.0e-7
      assert_in_delta(-physical_origin.x / oak.texture.height, uv_origin.y, 1.0e-7)
    end
  end

  def test_canonical_fronts_cannot_reuse_coordinate_baked_legacy_cache_entries
    legacy_smooth = [:front, 'smooth', 'top', 0.0, 600.0, 720.0]
    legacy_shaker = [:front, 'shaker', 'top', 0.0, 600.0, 720.0]
    legacy_glass = [:front, 'glass', 'top', 0.0, 600.0, 720.0]

    # The marker remains definition geometry for Shaker/glass. All families now
    # also drop installation x from their identity because the leaf is built at
    # local x=0; persisted coordinate-baked definitions must not alias it.
    canonical_smooth = Builder.front_signature('smooth', :top, 0, 600, 720)
    assert_equal [:front, 'smooth', 'top', 600.0, 720.0], canonical_smooth
    refute_equal legacy_smooth, canonical_smooth
    refute_equal legacy_shaker,
                 Builder.front_signature('shaker', :top, 0, 600, 720)
    refute_equal legacy_glass,
                 Builder.front_signature('glass', :top, 0, 600, 720)
  end

  private

  def built_faces
    entities = Entities.new
    assert Builder.build_shaker_front(entities, 0, 600, 0, 720)
    entities.faces
  end

  def top_flat_frame_faces
    top_start = (720 - Builder::SHAKER_RAIL) * Builder::MM
    built_faces.select do |face|
      points = face.vertices.map(&:position)
      points.all? { |point| point.y.abs < EPSILON } &&
        face.bounds.min.z >= top_start - EPSILON
    end
  end

  def partition_top_members(faces)
    stile_width = Builder::SHAKER_STILE * Builder::MM
    door_width = 600 * Builder::MM
    faces.partition do |face|
      face.bounds.center.x < stile_width ||
        face.bounds.center.x > door_width - stile_width
    end
  end

  def positioned_axes(face)
    refute_nil face.positioned_material
    mapping = face.positioned_material[1]
    [mapping[2] - mapping[0], mapping[4] - mapping[0]]
  end

  def grain_member(face)
    face.get_attribute(Builder::ADICT, Builder::FACE_GRAIN_MEMBER_ATTRIBUTE)
  end

  def with_construction(overrides)
    previous = Builder.instance_variable_get(:@construction_opts)
    Builder.instance_variable_set(
      :@construction_opts,
      Builder::CONSTRUCTION_DEFAULTS.merge(overrides)
    )
    yield
  ensure
    Builder.instance_variable_set(:@construction_opts, previous)
  end
end

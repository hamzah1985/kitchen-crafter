require 'minitest/autorun'
require 'minitest/mock'
$LOAD_PATH.unshift(File.expand_path('support', __dir__))
require_relative '../kitchen_crafter/builder'

class QuartzDoubleGeometryTest < Minitest::Test
  Point = Struct.new(:x, :y, :z) do
    def distance(other)
      Math.sqrt((x - other.x)**2 + (y - other.y)**2 + (z - other.z)**2)
    end
    def to_a; [x, y, z]; end
  end
  class Mesh
    attr_reader :polygons
    def initialize; @polygons = []; end
    def add_polygon(*points)
      points = points.first if points.length == 1
      @polygons << points.map { |point| point.to_a.map { |v| v.round(7) } }
    end
  end
  class Entities
    attr_reader :mesh
    def add_group; Body.new(self); end
    def add_faces_from_mesh(mesh, flags); @mesh = mesh; end
  end
  class Body
    attr_accessor :name
    attr_reader :entities
    def initialize(entities); @entities = entities; end
    def set_attribute(*args); end
  end

  def test_outer_halves_share_a_tolerance_safe_centre_seam
    builder = KitchenCrafter::Builder
    split = 427.5
    left = builder.quartz_double_outer_loop(0.0, split, :right, 64)
    right = builder.quartz_double_outer_loop(
      split, builder::QUARTZ_DOUBLE_OUTER_W, :left, 64
    )

    assert_equal 68, left.length
    assert_equal left.length, right.length
    [left, right].each do |loop|
      loop.each_index do |index|
        point = loop[index]
        following = loop[(index + 1) % loop.length]
        assert_operator Point.new(point[0], point[1], 0.0).distance(
          Point.new(following[0], following[1], 0.0)
        ), :>, 0.0254
      end
    end

    seam_edges = lambda do |loop|
      loop.each_index.map do |index|
        [loop[index], loop[(index + 1) % loop.length]]
      end.select do |a, b|
        (a[0] - split).abs < 0.001 && (b[0] - split).abs < 0.001
      end.map { |a, b| [a, b].sort }.sort
    end
    assert_equal seam_edges.call(left), seam_edges.call(right)
    assert_operator builder::QUARTZ_DOUBLE_OUTER_CORNER_RADIUS, :>, 0.1
  end

  def test_body_is_closed_with_consistent_winding_and_no_duplicate_faces
    builder = KitchenCrafter::Builder
    created = !Geom.const_defined?(:PolygonMesh)
    Geom.const_set(:PolygonMesh, Class.new) if created
    %w[draft standard ultra].each do |quality|
      mesh = Mesh.new
      entities = Entities.new
      bowls = builder.quartz_double_sink_layout(800, 600)
      local = bowls['bowls'].map do |b|
        b.merge('x' => b['x'] - bowls['outer_x'], 'y' => b['y'] - bowls['outer_y'])
      end
      Geom::PolygonMesh.stub(:new, mesh) do
        Geom::Point3d.stub(:new, lambda { |x, y, z| Point.new(x, y, z) }) do
          builder.stub(:detail_quality, quality) do
            builder.build_quartz_double_body(entities, local, 0.0)
          end
        end
      end
      # Cast a horizontal ray through each bowl: the underside must stay
      # outside the intended cavity, especially along the long wall band.
      local.each do |bowl|
        [-48.0, -100.0, -170.0].each do |height|
          x = (bowl['x'] + bowl['width'] / 2.0) * builder::MM
          z = height * builder::MM
          hits = []
          mesh.polygons.each do |polygon|
            (1...polygon.length - 1).each do |i|
              a, b, c = [polygon[0], polygon[i], polygon[i + 1]]
              den = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
              next if den.abs < 1.0e-9
              u = ((b[2] - c[2]) * (x - c[0]) + (c[0] - b[0]) * (z - c[2])) / den
              v = ((c[2] - a[2]) * (x - c[0]) + (a[0] - c[0]) * (z - c[2])) / den
              next if u < -1.0e-6 || v < -1.0e-6 || u + v > 1.000001
              hits << (u * a[1] + v * b[1] + (1 - u - v) * c[1]) / builder::MM
            end
          end
          hits = hits.map { |y| y.round(3) }.uniq.sort
          assert_equal 4, hits.length
          expected = builder.quartz_double_overflow_wall_y(bowl, height)
          assert_in_delta expected, hits[-2], 0.01
          assert_operator hits[-1] - hits[-2], :>, 5.0
        end
      end
      edges = Hash.new { |hash, key| hash[key] = [] }
      faces = {}
      mesh.polygons.each do |polygon|
        signature = polygon.sort
        refute faces[signature], "duplicate polygon (#{quality})"
        faces[signature] = true
        polygon.each_with_index do |a, i|
          b = polygon[(i + 1) % polygon.length]
          refute_equal a, b
          edges[[a, b].sort] << [a, b]
        end
      end
      bad = edges.select { |_edge, uses| uses.length != 2 }
      assert_empty bad, "open/nonmanifold mesh (#{quality}): #{bad.first(3)}"
      inconsistent = edges.select { |_edge, uses| uses[0] != uses[1].reverse }
      assert_empty inconsistent, "inconsistent winding (#{quality}): #{inconsistent.first(3)}"
    end
  ensure
    Geom.send(:remove_const, :PolygonMesh) if created
  end
end

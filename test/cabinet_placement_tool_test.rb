require 'minitest/autorun'
require 'minitest/mock'
require_relative 'support/sketchup'
require_relative '../kitchen_crafter/cabinet_placement_tool'
require_relative '../kitchen_crafter/island_placement_space'

class CabinetPlacementToolTest < Minitest::Test
  # Fail after definition construction, at insertion. Aborting the same
  # operation must discard both the definition and any materials it created.
  def test_failed_insertion_aborts_the_placement_operation
    model = Minitest::Mock.new
    definition = Object.new
    transform = Geom::Transformation.new
    entities = Minitest::Mock.new
    entities.expect(:add_instance, nil, [definition, transform])
    model.expect(:start_operation, true, ['Place Cabinet', true])
    model.expect(:active_entities, entities)
    model.expect(:abort_operation, true)
    error = assert_raises(RuntimeError) do
      KitchenCrafter::CabinetPlacementTool.place(model, 'Place Cabinet', transform) { definition }
    end
    assert_match(/could not insert/, error.message)
    entities.verify
    model.verify
  end
end

class IslandPlacementSpaceTest < Minitest::Test
  Point = Struct.new(:x, :y, :z) do
    def transform(transformation)
      transformation.call(self)
    end

    def distance(other)
      Math.hypot(x - other.x, y - other.y)
    end
  end
  Vertex = Struct.new(:position, :edges)
  Edge = Struct.new(:start, :end, :faces) do
    def other_vertex(vertex)
      vertex.equal?(start) ? self.end : start
    end
  end
  Ring = Struct.new(:vertices)
  Face = Struct.new(:outer_loop, :loops)
  Pick = Struct.new(:position, :transformation, :face, :edge)
  IDENTITY = lambda { |point| point }

  def setup
    @space = KitchenCrafter::IslandPlacementSpace.new(10, 6)
  end

  def test_fits_rotated_face_in_model_space_and_reports_nearest_clearance
    room = face([[0, 0], [30, 0], [30, 20], [0, 20]])
    angle = Math::PI / 4
    transform = lambda do |point|
      Point.new(70 + point.x * Math.cos(angle) - point.y * Math.sin(angle),
                80 + point.x * Math.sin(angle) + point.y * Math.cos(angle), 3)
    end
    origin = transform.call(Point.new(10, 4, 0))

    result = preview(origin, room, nil, transform)

    assert result[:fits]
    assert_in_delta 4.0, result[:clearance]
    assert_in_delta Math.cos(angle), result[:transform].xaxis.x
    assert_in_delta Math.sin(angle), result[:transform].xaxis.y
    assert_equal origin.to_a, result[:transform].origin
  end

  def test_boundary_contact_counts_as_fit
    room = face([[0, 0], [10, 0], [10, 6], [0, 6]])
    result = preview(Point.new(0, 0, 0), room)

    assert result[:fits]
    assert_equal 0.0, result[:clearance]
  end

  def test_concave_notch_crossing_the_footprint_is_detected
    room = face([[0, 0], [24, 0], [24, 12], [6, 12], [6, 6], [5, 6], [5, 12], [0, 12]])
    result = preview(Point.new(4, 2, 0), room)

    refute result[:fits]
  end

  def test_hole_entirely_inside_the_footprint_is_detected
    room = face([[0, 0], [24, 0], [24, 16], [0, 16]], [[5, 5], [6, 5], [6, 6], [5, 6]])
    result = preview(Point.new(3, 3, 0), room)

    refute result[:fits]
  end

  def test_open_edge_sets_direction_without_guessing_depth
    entry = Edge.new(vertex(0, 0), vertex(12, 12), [])
    entry.start.edges << entry
    entry.end.edges << entry
    result = preview(Point.new(3, 3, 0), nil, entry)

    refute result.key?(:fits)
    assert_in_delta Math.hypot(12, 12), result[:edge_length]
    assert_in_delta Math.sqrt(0.5), result[:transform].xaxis.y
    assert_equal [3, 3, 0], result[:transform].origin
  end

  def test_closed_outline_checks_fit_on_the_interior_side_of_the_picked_edge
    vertices = [[0, 0], [25, 0], [25, -15], [0, -15]].map { |x, y| vertex(x, y) }
    edges = vertices.each_with_index.map do |first, i|
      last = vertices[(i + 1) % vertices.length]
      Edge.new(first, last, []).tap do |edge|
        first.edges << edge
        last.edges << edge
      end
    end
    result = preview(Point.new(17, 0, 0), nil, edges.first)

    assert result[:fits]
    assert_equal 0.0, result[:clearance]
    assert_equal 8, result[:lines].length
    assert_equal [-1.0, 0.0, 0.0], result[:transform].xaxis.to_a
  end

  def test_face_with_a_different_elevation_from_the_inferred_point_is_ignored
    room = face([[0, 0], [24, 0], [24, 16], [0, 16]])

    assert_nil preview(Point.new(3, 3, 10), room)
  end

  private

  def vertex(x, y)
    Vertex.new(Point.new(x, y, 0), [])
  end

  def face(*rings)
    loops = rings.map { |ring| Ring.new(ring.map { |x, y| vertex(x, y) }) }
    Face.new(loops.first, loops)
  end

  def preview(position, room = nil, edge = nil, transform = IDENTITY)
    @space.preview(Pick.new(position, transform, room, edge))
  end
end

# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only

module KitchenCrafter
  # Reads the hovered geometry in model space. Distances here are in SketchUp
  # internal inches, and the footprint uses the finished worktop dimensions.
  class IslandPlacementSpace
    TOLERANCE = 0.001

    def initialize(width, depth)
      @width = width
      @depth = depth
    end

    def preview(point)
      origin = point.position
      transform = point.transformation
      edge = point.edge
      ends = edge && [edge.start, edge.end].map { |vertex| vertex.position.transform(transform) }
      ends = nil unless ends && horizontal?(ends, origin.z)
      # The inferred edge and a face behind it can belong to different
      # instances. Only adjacent faces share the picked edge's transformation.
      loops = if ends
                edge.faces.lazy.map { |face| face_loops(face, transform, origin.z) }.find { |item| item } ||
                  outline_loops(edge, transform, origin.z)
              else
                face_loops(point.face, transform, origin.z)
              end
      return unless loops || ends

      reference = ends || segments(loops.first).max_by { |a, b| a.distance(b) }
      x, y = alignment(reference, ends && loops)
      xaxis = Geom::Vector3d.new(x, y, 0)
      yaxis = Geom::Vector3d.new(-y, x, 0)
      result = {
        :transform => Geom::Transformation.axes(origin, xaxis, yaxis, xaxis.cross(yaxis)),
        :lines => loops ? loops.flat_map { |ring| segments(ring).flatten(1) } : ends,
        :edge_length => ends && ends[0].distance(ends[1])
      }
      if loops
        clearance = clearance_at(loops, origin, x, y)
        result[:fits] = !clearance.nil?
        result[:clearance] = clearance
      end
      result
    end

    private

    def horizontal?(points, z)
      points.all? { |position| (position.z - z).abs <= TOLERANCE }
    end

    def face_loops(face, transform, z)
      return unless face

      ordered = [face.outer_loop] + (face.loops - [face.outer_loop])
      loops = ordered.map do |ring|
        ring.vertices.map { |vertex| vertex.position.transform(transform) }
      end
      loops if loops.all? { |ring| horizontal?(ring, z) }
    end

    # A loose line only bounds space when its connected edges form a single
    # closed loop. Branching sketches and open chains are alignment references.
    def outline_loops(edge, transform, z)
      first = edge.start
      return unless first.edges.length == 2

      points = [first.position.transform(transform)]
      vertex = edge.end
      visited = { edge => true }
      until vertex == first
        return unless vertex.edges.length == 2

        points << vertex.position.transform(transform)
        next_edge = vertex.edges.find { |item| item != edge }
        return if visited[next_edge]

        visited[next_edge] = true
        vertex = next_edge.other_vertex(vertex)
        edge = next_edge
      end
      [points] if points.length >= 3 && horizontal?(points, z)
    end

    def segments(points)
      points.each_index.map { |i| [points[i], points[(i + 1) % points.length]] }
    end

    def alignment(reference, loops)
      a, b = reference
      dx = b.x - a.x
      dy = b.y - a.y
      length = Math.hypot(dx, dy)
      return [1.0, 0.0] if length <= TOLERANCE

      x = dx / length
      y = dy / length
      x, y = -x, -y if x < -1e-9 || (x.abs <= 1e-9 && y < 0)
      if loops
        rings = loops.map { |ring| ring.map { |point| [point.x, point.y] } }
        mx = (a.x + b.x) / 2.0
        my = (a.y + b.y) / 2.0
        offset = TOLERANCE * 2.0
        if !inside?(rings, mx - y * offset, my + x * offset) &&
           inside?(rings, mx + y * offset, my - x * offset)
          x, y = -x, -y
        end
      end
      [x, y]
    end

    # Even/odd containment includes holes and avoids relying on face winding.
    def inside?(rings, x, y)
      contained = false
      rings.each do |ring|
        segments(ring).each do |a, b|
          next unless (a[1] > y) != (b[1] > y)

          at_x = a[0] + (y - a[1]) * (b[0] - a[0]) / (b[1] - a[1])
          contained = !contained if x < at_x
        end
      end
      contained
    end

    def clearance_at(loops, origin, x, y)
      rings = loops.map do |ring|
        ring.map do |point|
          dx = point.x - origin.x
          dy = point.y - origin.y
          [dx * x + dy * y, -dx * y + dy * x]
        end
      end
      return unless inside?(rings, @width / 2.0, @depth / 2.0)

      # If the centre is inside and no boundary enters the open rectangle,
      # the entire footprint fits, including when its perimeter touches a wall.
      nearest = Float::INFINITY
      corners = [[0, 0], [@width, 0], [@width, @depth], [0, @depth]]
      rings.each do |ring|
        segments(ring).each do |a, b|
          return if crosses_interior?(a, b)

          nearest = [nearest, rectangle_distance(a), rectangle_distance(b)].min
          corners.each { |corner| nearest = [nearest, segment_distance(corner, a, b)].min }
        end
      end
      nearest <= TOLERANCE ? 0.0 : nearest
    end

    # Clip a segment to the footprint, inset by the modelling tolerance so
    # coincident edges and a corner touching the boundary count as a fit.
    def crosses_interior?(a, b)
      enter = 0.0
      leave = 1.0
      [@width, @depth].each_with_index do |size, axis|
        minimum = TOLERANCE
        maximum = size - TOLERANCE
        delta = b[axis] - a[axis]
        if delta.abs <= 1e-9
          return false if a[axis] <= minimum || a[axis] >= maximum

          next
        end
        t0, t1 = [(minimum - a[axis]) / delta, (maximum - a[axis]) / delta].minmax
        enter = [enter, t0].max
        leave = [leave, t1].min
        return false if enter > leave
      end
      true
    end

    def rectangle_distance(point)
      x, y = point
      Math.hypot([0, -x, x - @width].max, [0, -y, y - @depth].max)
    end

    def segment_distance(point, a, b)
      dx = b[0] - a[0]
      dy = b[1] - a[1]
      squared = dx * dx + dy * dy
      return Math.hypot(point[0] - a[0], point[1] - a[1]) if squared.zero?

      fraction = ((point[0] - a[0]) * dx + (point[1] - a[1]) * dy) / squared
      fraction = [[fraction, 0.0].max, 1.0].min
      Math.hypot(point[0] - a[0] - fraction * dx, point[1] - a[1] - fraction * dy)
    end
  end
end

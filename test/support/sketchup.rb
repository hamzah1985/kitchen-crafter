# Minimal SketchUp API surface for loading geometry-independent unit tests.
module Sketchup
  class ModelObserver; end
  class AppObserver; end
  class SelectionObserver; end
  class Face; end
  class Edge; end
  class Group; end
  class ComponentInstance; end

  class Color
    attr_reader :red, :green, :blue, :alpha

    def initialize(red, green, blue, alpha = 255)
      @red = red
      @green = green
      @blue = blue
      @alpha = alpha
    end
  end
end

# Primitive names used by Sketchup::View#draw in the native overlay tests.
GL_LINES = :lines unless defined?(GL_LINES)
GL_TRIANGLES = :triangles unless defined?(GL_TRIANGLES)
GL_QUADS = :quads unless defined?(GL_QUADS)

# Enough of Geom for the part factory, which places each board with a
# translation while the geometry itself sits at the definition origin.
module Geom
  # Superset of every interface the test files need: shaker_direction_test
  # guards its own definitions with const_defined?, so whatever loads first
  # must satisfy all consumers.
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

    def to_a
      [@x, @y, @z]
    end
  end

  class Vector3d
    attr_reader :x, :y, :z

    def initialize(x = 0, y = 0, z = 0)
      @x = x.to_f
      @y = y.to_f
      @z = z.to_f
    end

    def dot(other)
      (x * other.x) + (y * other.y) + (z * other.z)
    end

    def cross(other)
      Vector3d.new((y * other.z) - (z * other.y),
                   (z * other.x) - (x * other.z),
                   (x * other.y) - (y * other.x))
    end

    def length
      Math.sqrt(dot(self))
    end

    def normalize
      len = length
      len.zero? ? self : Vector3d.new(x / len, y / len, z / len)
    end

    def to_a
      [@x, @y, @z]
    end
  end

  class BoundingBox
    attr_reader :min, :max

    def initialize
      @min = nil
      @max = nil
    end

    def add(*items)
      items.each do |item|
        if item.is_a?(BoundingBox)
          add(item.min, item.max) if item.valid?
          next
        end

        point = item.is_a?(Point3d) ? item : Point3d.new(item)
        if @min.nil?
          @min = Point3d.new(point.to_a)
          @max = Point3d.new(point.to_a)
        else
          @min = Point3d.new([[@min.x, point.x].min,
                              [@min.y, point.y].min,
                              [@min.z, point.z].min])
          @max = Point3d.new([[@max.x, point.x].max,
                              [@max.y, point.y].max,
                              [@max.z, point.z].max])
        end
      end
      self
    end

    def valid?
      !@min.nil?
    end

    def empty?
      !valid?
    end
  end

  class Transformation
    attr_reader :origin, :xaxis, :yaxis, :zaxis

    def initialize(origin = [0, 0, 0])
      @origin = origin
    end

    def self.translation(origin)
      new(origin)
    end

    # Mirrors the real API's shape: an origin point plus three axis vectors.
    # Tests read the axes back to check rotation and handedness.
    def self.axes(point, x_axis, y_axis, z_axis)
      result = new(point.respond_to?(:to_a) ? point.to_a : point)
      result.instance_variable_set(:@xaxis, x_axis)
      result.instance_variable_set(:@yaxis, y_axis)
      result.instance_variable_set(:@zaxis, z_axis)
      result
    end
  end
end

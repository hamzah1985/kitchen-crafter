require 'minitest/autorun'
$LOAD_PATH.unshift(File.expand_path('support', __dir__))
require_relative '../kitchen_crafter/builder'

class BottomFreezerGeometryTest < Minitest::Test
  def test_glass_meshes_are_closed_planar_and_consistently_wound
    builder = KitchenCrafter::Builder
    [[32.0, 805.0, 64], [853.0, 1039.0, 128]].each do |z, height, bands|
      polygons = builder.bottom_freezer_595_glass_polygons(z, height, bands)
      uses = Hash.new { |hash, key| hash[key] = [] }
      seen = {}
      polygons.each do |polygon|
        signature = polygon.sort
        refute seen[signature], 'Glass mesh contains a duplicate face.'
        seen[signature] = true
        a, b, c = polygon.first(3)
        ab = 3.times.map { |i| b[i] - a[i] }
        ac = 3.times.map { |i| c[i] - a[i] }
        normal = [ab[1] * ac[2] - ab[2] * ac[1],
                  ab[2] * ac[0] - ab[0] * ac[2],
                  ab[0] * ac[1] - ab[1] * ac[0]]
        assert_operator normal.inject(0) { |sum, v| sum + v * v }, :>, 0.000001
        polygon.each do |point|
          distance = 3.times.inject(0) { |sum, i| sum + normal[i] * (point[i] - a[i]) }
          assert_in_delta 0.0, distance, 0.00001, 'Glass mesh has a nonplanar face.'
        end
        polygon.each_with_index do |point, index|
          other = polygon[(index + 1) % polygon.length]
          refute_equal point, other
          uses[[point, other].sort] << [point, other]
        end
      end
      assert_empty uses.select { |_edge, faces| faces.length != 2 }, 'Glass mesh has an open edge or T-junction.'
      assert_empty uses.select { |_edge, faces| faces[0] != faces[1].reverse }, 'Glass face winding is inconsistent.'
    end
  end
end

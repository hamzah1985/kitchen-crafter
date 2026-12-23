require 'minitest/autorun'
require 'open3'
require 'rbconfig'

class UnitsTest < Minitest::Test
  def test_native_api_delegation_preserves_fractional_localized_and_exact_values
    program = <<-'RUBY'
      class NativeLength
        def initialize(mm); @mm = mm; end
        def to_mm; @mm; end
        def to_s; "~ 2' 6 1/2\""; end
      end
      class Numeric
        def mm; NativeLength.new(self); end
        def inch; NativeLength.new(25.4 * self); end
        def feet; NativeLength.new(304.8 * self); end
        def cm; NativeLength.new(10.0 * self); end
        def m; NativeLength.new(1000.0 * self); end
        def yard; NativeLength.new(914.4 * self); end
      end
      class String
        def to_l
          values = { "2' 6 1/2\"" => 774.7, '1,5m' => 1500.0, '600mm' => 600.0 }
          raise ArgumentError, 'Invalid length' unless values.key?(self)
          NativeLength.new(values.fetch(self))
        end
      end
      module Sketchup
        def self.active_model
          Struct.new(:options).new({ 'UnitsOptions' => {
            'LengthUnit' => 5, 'LengthFormat' => 1, 'LengthPrecision' => 4
          } })
        end
      end
      require ARGV.fetch(0)
      units = KitchenCrafter::Units
      raise 'unit scale must come from Numeric#yard' unless units.display_unit == [914.4, 'yd', 4]
      rows = units.convert_entries([
        { 'id' => 'a', 'text' => "2' 6 1/2\"" },
        { 'id' => 'b', 'text' => '1,5m' },
        { 'id' => 'c', 'mm' => 599.9997 },
        { 'id' => 'd', 'text' => 'bad' }
      ])
      raise 'fractional input was not passed to String#to_l' unless rows[0]['mm'] == 774.7
      raise 'locale input was not passed unchanged' unless rows[1]['mm'] == 1500.0
      raise 'display rounding leaked into serialized length' unless rows[2]['mm'] == 599.9997
      raise 'native formatting was bypassed' unless rows[2]['text'] == "~ 2' 6 1/2\""
      raise 'invalid input must be surfaced' unless rows[3]['error'] == 'Invalid length'
      begin
        units.convert_entries(Array.new(257) { {} })
        raise 'oversized request accepted'
      rescue ArgumentError
      end
    RUBY
    output, error, status = Open3.capture3(
      RbConfig.ruby, '-', File.expand_path('../kitchen_crafter/units.rb', __dir__), stdin_data: program
    )
    assert status.success?, "Native Length delegation failed: #{output}\n#{error}"
  end
end

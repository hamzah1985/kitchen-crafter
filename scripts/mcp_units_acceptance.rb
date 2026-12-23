# Native API acceptance. Run only in a disposable unsaved, empty SketchUp model.
require 'json'

model = Sketchup.active_model
raise 'Use a new unsaved empty model.' unless model && model.path.to_s.empty? && model.entities.length.zero?

load File.expand_path('../kitchen_crafter/units.rb', __dir__)
units = model.options['UnitsOptions']
keys = %w[LengthFormat LengthUnit LengthPrecision SuppressUnitsDisplay]
original = keys.map { |key| [key, units[key]] }
checks = []
operation = false
begin
  model.start_operation('Verify Kitchen Crafter Units', true)
  operation = true
  units['LengthFormat'] = 1
  units['LengthUnit'] = 0
  units['LengthPrecision'] = 4
  native = KitchenCrafter::Units
  [["2' 6 1/2\"", 774.7], ['1500mm', 1500.0], ['1.5m', 1500.0], ['30', 762.0]].each do |text, expected|
    actual = native.parse_mm(text)
    checks << { 'input' => text, 'mm' => actual, 'pass' => (actual - expected).abs < 0.00001 }
  end
  checks << { 'architectural' => native.format_mm(774.7),
              'pass' => native.format_mm(774.7) == 774.7.mm.to_s }
  units['LengthFormat'] = 3
  checks << { 'fractional' => native.format_mm(774.7),
              'pass' => native.format_mm(774.7) == 774.7.mm.to_s }
  units['LengthFormat'] = 0
  units['LengthUnit'] = 3
  checks << { 'centimetres' => native.display_unit, 'pass' => native.display_unit[0] == 1.cm.to_mm }
  units['LengthUnit'] = 4
  checks << { 'metres' => native.display_unit, 'pass' => native.display_unit[0] == 1.m.to_mm }
  if Sketchup.version.to_i >= 20
    units['LengthUnit'] = 5
    checks << { 'yards' => native.display_unit, 'pass' => native.display_unit[0] == 1.yard.to_mm }
  end
ensure
  model.abort_operation if operation
  original.each { |key, value| units[key] = value unless units[key] == value }
end
{ 'pass' => checks.all? { |check| check['pass'] } && original.all? { |key, value| units[key] == value },
  'sketchup' => Sketchup.version, 'checks' => checks,
  'unit_options_restored' => original.all? { |key, value| units[key] == value },
  'entities' => model.entities.length }

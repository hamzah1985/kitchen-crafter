# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
module KitchenCrafter
  # Recipes and manufacture remain in millimetres. Human input and presentation
  # go through SketchUp's Length parser/formatter, including fractional formats.
  module Units
    def self.display_unit
      model = Sketchup.active_model
      return [1.0, 'mm', 0] unless model

      options = model.options['UnitsOptions']
      unit = options['LengthUnit'].to_i
      methods = [:inch, :feet, :mm, :cm, :m, :yard]
      labels = %w[in ft mm cm m yd]
      index = unit >= 0 && unit < methods.length ? unit : 2
      factor = 1.public_send(methods[index]).to_mm.to_f
      precision = [[options['LengthPrecision'].to_i, 0].max, 6].min
      [factor, labels[index], precision]
    end

    def self.metadata
      factor, label, precision = display_unit
      model = Sketchup.active_model
      options = model && model.options['UnitsOptions']
      signature = options && %w[LengthUnit LengthFormat LengthPrecision SuppressUnitsDisplay].map do |key|
        options[key]
      end
      { 'factor' => factor, 'unit' => label, 'decimals' => precision,
        'signature' => signature }
    end

    def self.format_mm(value)
      number = Float(value)
      raise ArgumentError, 'Length must be finite.' unless number.finite?

      number.mm.to_s
    end

    def self.parse_mm(text)
      value = text.to_s.strip
      raise ArgumentError, 'Enter a length, for example 600mm or 2\' 6".' if value.empty? || value.length > 160

      length = value.to_l
      mm = length.to_mm.to_f
      raise ArgumentError, 'Length must be finite.' unless mm.finite?

      mm
    end

    def self.convert_entries(entries)
      raise ArgumentError, 'Expected a list of lengths.' unless entries.is_a?(Array) && entries.length <= 256

      entries.map do |entry|
        raise ArgumentError, 'Invalid length request.' unless entry.is_a?(Hash)

        begin
          mm = entry.key?('text') ? parse_mm(entry['text']) : Float(entry['mm'])
          { 'id' => entry['id'], 'mm' => mm, 'text' => format_mm(mm) }
        rescue ArgumentError => e
          # Invalid typing is a user validation result, surfaced beside the
          # control rather than logged for every unfinished keystroke.
          { 'id' => entry['id'], 'error' => e.message }
        end
      end
    end
  end
end

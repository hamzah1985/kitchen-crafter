# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

module KitchenCrafter
  # Pure interval planner for continuous run-owned worktops. It deliberately
  # knows nothing about SketchUp geometry: callers supply already-positioned
  # run members and receive the supported rectangular spans that may be built.
  module WorktopPlanner
    module_function

    EPSILON_MM = 0.1
    FLOAT_EPSILON = 1.0e-9
    BREAK_FRONTS = %w[
      freestanding_cooker_600 freestanding_fridge_836
      freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595
      freestanding_washing_machine_600
    ].freeze

    # entries contain position_mm, width_mm, level, occupies_levels, kind,
    # front, height_mm and depth_mm. The returned hashes remain string-keyed so
    # Auto Layout recipes and Freeform scenes can consume the same contract.
    def plan(entries, options = {})
      front_thickness = option_number(options, 'front_thickness_mm', 0.0)
      raise ArgumentError, 'front_thickness_mm cannot be negative.' if front_thickness < 0.0

      bridge_open = truthy?(fetch_value(options, 'bridge_open'))
      records = Array(entries).each_with_index.map do |entry, index|
        record_for(entry, index, bridge_open, front_thickness)
      end.compact
      records.sort_by! { |record| [record[:start], record[:index]] }

      spans = []
      current = nil
      pending_bridges = []

      records.each do |record|
        case record[:policy]
        when :break
          append_span(spans, current)
          current = nil
          pending_bridges = []
        when :bridge
          expected_start = if pending_bridges.empty?
                             current && current['end_mm']
                           else
                             pending_bridges.last[:finish]
                           end
          if current && contiguous?(expected_start, record[:start])
            pending_bridges << record
          else
            append_span(spans, current)
            current = nil
            pending_bridges = []
          end
        when :support
          if current.nil?
            current = start_span(record)
            pending_bridges = []
          elsif pending_bridges.empty?
            if contiguous?(current['end_mm'], record[:start]) &&
               same_section?(current, record)
              append_member(current, record)
            else
              append_span(spans, current)
              current = start_span(record)
            end
          elsif contiguous?(pending_bridges.last[:finish], record[:start]) &&
                same_section?(current, record)
            pending_bridges.each { |bridge| append_member(current, bridge) }
            append_member(current, record)
            pending_bridges = []
          else
            # An open interval is unsupported unless it joins compatible
            # cabinets on both sides. Do not let it lengthen either slab.
            append_span(spans, current)
            current = start_span(record)
            pending_bridges = []
          end
        end
      end

      # Pending open members are intentionally discarded here. A worktop may
      # cross an explicit opening only when another support closes the bridge.
      append_span(spans, current)
      spans
    end

    # Public for focused tests and future callers that need to explain why a
    # run member did or did not participate in a planned worktop.
    def member_policy(entry, bridge_open = false)
      level = fetch_value(entry, 'level').to_s
      kind = fetch_value(entry, 'kind').to_s
      front = fetch_value(entry, 'front').to_s
      occupied = Array(fetch_value(entry, 'occupies_levels')).map { |value| value.to_s }

      return :break if truthy?(fetch_value(entry, 'blocked_opening'))
      return :break if level == 'tall'
      return :break if BREAK_FRONTS.include?(front)
      return :break if level != 'base' && occupied.include?('base')
      return :ignore if level == 'wall'
      return :ignore unless level == 'base'
      return :break if kind == 'corner'
      return truthy?(bridge_open) ? :bridge : :break if front == 'open'

      :support
    end

    def record_for(entry, index, bridge_open, front_thickness)
      unless entry.is_a?(Hash)
        raise ArgumentError, "Worktop entry #{index + 1} must be an object."
      end

      policy = member_policy(entry, bridge_open)
      return nil if policy == :ignore

      start = required_number(entry, 'position_mm', index)
      width = required_number(entry, 'width_mm', index)
      raise ArgumentError, "Worktop entry #{index + 1} width_mm must be positive." if width <= 0.0

      record = {
        entry: entry,
        index: index,
        policy: policy,
        start: start,
        finish: start + width
      }
      return record unless policy == :support

      height = required_number(entry, 'height_mm', index)
      depth = required_number(entry, 'depth_mm', index)
      frame_depth = depth - front_thickness
      if height <= 0.0
        raise ArgumentError, "Worktop entry #{index + 1} height_mm must be positive."
      end
      if frame_depth <= 0.0
        raise ArgumentError,
              "Worktop entry #{index + 1} depth_mm must exceed front_thickness_mm."
      end
      record[:height] = height
      record[:frame_depth] = frame_depth
      record
    end
    private_class_method :record_for

    def start_span(record)
      {
        'start_mm' => record[:start],
        'end_mm' => record[:finish],
        'height_mm' => record[:height],
        'frame_depth_mm' => record[:frame_depth],
        'members' => [member_record(record)]
      }
    end
    private_class_method :start_span

    def append_member(span, record)
      span['members'] << member_record(record)
      span['end_mm'] = [span['end_mm'], record[:finish]].max
    end
    private_class_method :append_member

    def member_record(record)
      { 'entry' => record[:entry], 'position_mm' => record[:start] }
    end
    private_class_method :member_record

    def append_span(spans, span)
      spans << span unless span.nil?
    end
    private_class_method :append_span

    def same_section?(span, record)
      (span['height_mm'] - record[:height]).abs <= EPSILON_MM + FLOAT_EPSILON &&
        (span['frame_depth_mm'] - record[:frame_depth]).abs <= EPSILON_MM + FLOAT_EPSILON
    end
    private_class_method :same_section?

    def contiguous?(first, second)
      !first.nil? && (first - second).abs <= EPSILON_MM + FLOAT_EPSILON
    end
    private_class_method :contiguous?

    def option_number(options, key, fallback)
      value = fetch_value(options, key)
      return fallback if value.nil?

      number = Float(value)
      raise ArgumentError, "#{key} must be finite." unless number.finite?

      number
    rescue ArgumentError, TypeError, RangeError
      raise ArgumentError, "#{key} must be numeric."
    end
    private_class_method :option_number

    def required_number(entry, key, index)
      number = Float(fetch_value(entry, key))
      unless number.finite?
        raise ArgumentError, "Worktop entry #{index + 1} #{key} must be finite."
      end

      number
    rescue ArgumentError, TypeError, RangeError
      raise ArgumentError, "Worktop entry #{index + 1} #{key} must be numeric."
    end
    private_class_method :required_number

    def fetch_value(hash, key)
      return nil unless hash.is_a?(Hash)
      return hash[key] if hash.key?(key)

      hash[key.to_sym]
    end
    private_class_method :fetch_value

    def truthy?(value)
      return value if value == true || value == false
      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      case value.to_s.strip.downcase
      when 'true', '1', 'yes' then true
      when 'false', '0', 'no' then false
      else false
      end
    end
    private_class_method :truthy?
  end
end

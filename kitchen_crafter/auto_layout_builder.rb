# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

require 'sketchup'
require 'json'

module KitchenCrafter
  # Generates and builds a fitted straight kitchen from a run length and seed.
  # The generated recipe is intentionally deterministic: the same length, side,
  # sink spacing and seed always produce the same lineup.
  module AutoLayoutBuilder
    module_function

    CATEGORY = 'Auto Kitchen'.freeze
    RECIPE_VERSION = 1
    MIN_RUN = 1800
    MAX_RUN = 12000
    FRIDGE_WIDTH = 600
    SINK_WIDTH = 600
    OVEN_WIDTH = 600
    # Keep the legacy generator on the same sizing policy as the recipe-v2
    # planner: 600 mm first, 800 mm as the wider alternative, and smaller
    # modules only when they are needed to close the residual.
    CABINET_WIDTHS = [600, 800, 500, 450, 400, 300].freeze
    # The 300 and 200 mm base cabinets are compact but physical separators.
    # They are preferable to ever placing the legacy sink and cooker together.
    SPACER_WIDTHS = [600, 800, 500, 450, 400, 300, 200].freeze
    MAX_SCRIBE_FILLER = 300
    SIDES = %w[left right].freeze
    DEFAULT_FRIDGE_SIDE = 'right'.freeze
    GAPS = %w[adjacent one_cabinet random].freeze
    OVEN_GAPS = %w[adjacent one_cabinet].freeze

    def generate(run_length, seed = 1, fridge_side = DEFAULT_FRIDGE_SIDE, sink_gap = 'one_cabinet',
                 feng_shui = true, oven_sink_gap = nil)
      length = integer_dimension(run_length, MIN_RUN, MAX_RUN, 'run_length')
      seed_value = integer_seed(seed)
      side = normalized_fridge_side(fridge_side)
      gap = sink_gap.to_s
      raise ArgumentError, 'fridge_side must be left or right.' unless SIDES.include?(side)
      raise ArgumentError, 'sink_gap must be adjacent, one_cabinet, or random.' unless GAPS.include?(gap)

      random = Random.new(seed_value)
      gap = random.rand(2).zero? ? 'adjacent' : 'one_cabinet' if gap == 'random'
      feng = boolean_value(feng_shui, true, 'feng_shui')
      oven_gap = if oven_sink_gap.nil? || oven_sink_gap.to_s.empty?
                    feng ? 'one_cabinet' : 'adjacent'
                  else
                    oven_sink_gap.to_s
                  end
      unless OVEN_GAPS.include?(oven_gap)
        raise ArgumentError, 'oven_sink_gap must be adjacent or one_cabinet.'
      end
      # `adjacent` remains accepted so old payloads can be read, but generating
      # or rebuilding a legacy Auto Kitchen always applies the current hard
      # wet/hot separation rule.
      oven_gap = 'one_cabinet'

      reserved = FRIDGE_WIDTH + SINK_WIDTH + OVEN_WIDTH
      requested = []
      requested << 'oven'
      requested << 'sink' if gap == 'one_cabinet'
      spacer_widths = gap_spacer_widths(length, reserved, requested.length, random)
      # A short legacy run may fit only one of the requested separators. Keep
      # that physical spacer on the oven side and downgrade the sink gap in the
      # returned state so the UI cannot claim a separator that was not built.
      gap = 'adjacent' if requested.length > spacer_widths.length
      spacers = {}
      requested.each_with_index { |kind, index| spacers[kind] = spacer_widths[index] unless spacer_widths[index].nil? }
      if spacers['oven'].nil?
        raise ArgumentError,
              "SINK_COOKING_SEPARATOR_REQUIRED: a #{length} mm run cannot fit one " \
              'real base storage cabinet between the sink and cooking centre.'
      end
      reserved += spacer_widths.inject(0) { |sum, width| sum + width.to_f }

      storage_widths = random_partition(length - reserved, random)
      modules = []
      modules << module_hash('fridge', FRIDGE_WIDTH)
      modules << module_hash('door', spacers['sink']) if spacers['sink']
      modules << module_hash('sink', SINK_WIDTH)
      modules << module_hash('door', spacers['oven']) if spacers['oven']
      modules << module_hash('oven', OVEN_WIDTH)
      storage_widths.each do |width|
        kind = width < CABINET_WIDTHS.last ? 'filler' : (random.rand(100) < 45 ? 'drawers' : 'door')
        modules << module_hash(kind, width)
      end
      modules.reverse! if side == 'right'
      # A generated filler is installation trim. When a refrigerator is the
      # selected exterior anchor, keep the filler immediately inside it so the
      # exposed terminal reads `fridge -> filler` from the exposed end inward.
      terminalize_generated_fillers!(modules)
      modules.each_with_index { |item, index| item['id'] = "A#{index + 1}" }

      {
        'recipe_version' => RECIPE_VERSION,
        'category' => CATEGORY,
        'name' => "Auto Kitchen #{length} mm",
        'run_length' => length,
        'seed' => seed_value,
        'fridge_side' => side,
        'sink_gap' => gap,
        'feng_shui' => feng,
        'oven_sink_gap' => oven_gap,
        'modules' => modules
      }
    rescue ArgumentError => e
      raise e
    end

    # `random` was exposed by the old configurator. Keep old recipe payloads
    # buildable, but never choose a side from the seed anymore.
    def normalized_fridge_side(value)
      side = value.nil? ? DEFAULT_FRIDGE_SIDE : value.to_s
      side = DEFAULT_FRIDGE_SIDE if side.empty? || side == 'random'
      side
    end

    def fillable?(amount)
      return true if amount == 0
      return true if amount > 0 && amount < CABINET_WIDTHS.last && amount <= MAX_SCRIBE_FILLER
      return false if amount < CABINET_WIDTHS.last

      !partition_options(amount).empty?
    end

    def gap_spacer_widths(length, reserved, requested_count, random)
      return [] if requested_count <= 0

      available = length - reserved
      requested_count.downto(1) do |count|
        options = spacer_options(available, count)
        next if options.empty?

        scores = options.map { |items| [partition_score(items), items] }
        best_score = scores.map(&:first).min
        pool = scores.select { |score, _items| score == best_score }.map(&:last)
        return pool[random.rand(pool.length)].dup
      end
      []
    end

    def spacer_options(amount, count)
      return fillable?(amount) ? [[]] : [] if count.zero?
      return [] if count < 0 || amount < 0

      result = []
      SPACER_WIDTHS.each do |width|
        spacer_options(amount - width, count - 1).each do |tail|
          result << [width] + tail
        end
      end
      result
    end

    def random_partition(amount, random)
      return [] if amount == 0
      return [amount] if amount > 0 && amount < CABINET_WIDTHS.last && amount <= MAX_SCRIBE_FILLER

      options = partition_options(amount)
      if options.empty?
        raise ArgumentError,
              "The #{amount} mm remaining space cannot be filled with supported cabinet widths."
      end
      # Prefer the 600 mm standard, then 800 mm, and use smaller sizes only as
      # fill pieces. The old top-eight sampler could choose a long run of 300s
      # even when an equally exact row of 600s existed.
      scores = options.map { |items| [partition_score(items), items] }
      best_score = scores.map(&:first).min
      pool = scores.select { |score, _items| score == best_score }.map(&:last)
      selected = pool[random.rand(pool.length)].dup
      shuffle(selected, random)
    end

    def partition_options(amount)
      results = []
      find_partitions(amount, 0, [], results)
      results
    end

    def find_partitions(remaining, start_index, current, results)
      if remaining == 0
        results << current.dup
        return
      end
      return if results.length >= 64

      CABINET_WIDTHS.each_with_index do |width, index|
        next if index < start_index || width > remaining

        current << width
        find_partitions(remaining - width, index, current, results)
        current.pop
      end
    end

    def shuffle(items, random)
      (items.length - 1).downto(1) do |index|
        other = random.rand(index + 1)
        items[index], items[other] = items[other], items[index]
      end
      items
    end

    def partition_score(items)
      small = items.count { |width| width < 600 }
      six_hundreds = items.count { |width| width == 600 }
      eight_hundreds = items.count { |width| width == 800 }
      [small, -six_hundreds, items.length, -eight_hundreds,
       -items.inject(0) { |sum, width| sum + (width * width) }]
    end

    def preferred_width(candidates, random)
      scores = candidates.map do |width|
        small_penalty = width < 600 ? 1 : 0
        six_penalty = width == 600 ? 0 : 1
        eight_penalty = width == 800 ? 0 : 1
        [[small_penalty, six_penalty, eight_penalty, -width], width]
      end
      best_score = scores.map(&:first).min
      pool = scores.select { |score, _width| score == best_score }.map(&:last)
      pool[random.rand(pool.length)]
    end

    def module_hash(kind, width)
      # The compatibility planner may use the catalog's 200 mm separator at the
      # hard wet/hot minimum. That product is one drawer, not an unsupported
      # 200 mm hinged-door or three-drawer cabinet.
      kind = 'drawers' if kind == 'door' && width.to_f == 200.0
      drawer_count = if kind == 'oven'
                       1
                     elsif kind == 'drawers'
                       width.to_f == 200.0 ? 1 : 3
                     else
                       0
                     end
      {
        'id' => nil,
        'kind' => kind,
        'width' => width,
        'drawers' => drawer_count
      }
    end

    def terminalize_generated_fillers!(modules)
      filler_modules = Array(modules).select do |item|
        item.is_a?(Hash) && item['kind'].to_s == 'filler'
      end
      return modules if filler_modules.empty?

      real_modules = Array(modules).reject do |item|
        item.is_a?(Hash) && item['kind'].to_s == 'filler'
      end
      refrigerator_at_start = !real_modules.empty? &&
                              real_modules.first['kind'].to_s == 'fridge'
      refrigerator_at_end = !real_modules.empty? &&
                            real_modules.last['kind'].to_s == 'fridge'
      return modules unless refrigerator_at_start ^ refrigerator_at_end

      if refrigerator_at_start
        fridge_count = real_modules.take_while do |item|
          item['kind'].to_s == 'fridge'
        end.length
        prefix = real_modules[0, fridge_count]
        suffix = real_modules[fridge_count..-1] || []
      else
        fridge_count = real_modules.reverse.take_while do |item|
          item['kind'].to_s == 'fridge'
        end.length
        split = real_modules.length - fridge_count
        prefix = real_modules[0, split] || []
        suffix = real_modules[split, fridge_count] || []
      end
      reordered = prefix + filler_modules + suffix
      modules.replace(reordered)
    end

    def build(model, recipe, style = 'scandi', front_override = nil, opts = {})
      raise ArgumentError, 'Auto layout recipe must be an object.' unless recipe.is_a?(Hash)

      normalized = generate(
        value_of(recipe, 'run_length'),
        value_of(recipe, 'seed'),
        value_of(recipe, 'fridge_side').nil? ? DEFAULT_FRIDGE_SIDE :
          value_of(recipe, 'fridge_side'),
        value_of(recipe, 'sink_gap').nil? ? 'one_cabinet' :
          value_of(recipe, 'sink_gap'),
        if recipe.key?('feng_shui')
          recipe['feng_shui']
        elsif recipe.key?(:feng_shui)
          recipe[:feng_shui]
        else
          true
        end,
        value_of(recipe, 'oven_sink_gap')
      )
      root = Builder.add_definition(model, normalized['name'])
      x = 0.0
      build_opts = symbolize_keys(opts || {})
      normalized['modules'].each_with_index do |item, index|
        kind = item['kind']
        fridge = kind == 'fridge'
        oven = kind == 'oven'
        sink = kind == 'sink'
        compact_one_drawer = kind == 'drawers' && item['width'].to_f == 200.0
        spec = {
          category: fridge ? 'Tall' : 'Base',
          width: item['width'],
          height: fridge ? 2080 : 880,
          depth: 619,
          front: fridge ? :fridge_freezer : (oven ? :oven_housing : (kind == 'filler' ? :filler : (kind == 'drawers' ? :drawers : :door))),
          drawers: item['drawers'],
          wall: false,
          plinth_h: 80,
          name: "#{normalized['name']} #{item['id']}"
        }
        module_opts = build_opts.merge(
          shelves: fridge || compact_one_drawer ? 0 : 1,
          drawers: item['drawers'],
          countertop: !fridge && kind != 'filler',
          sink: sink,
          sink_model: 'apron_ceramic'
        )
        child = Builder.build(model, spec, style.to_s, front_override, module_opts)
        child ||= Builder.build(model, spec, style.to_s, front_override, module_opts)
        raise "Could not build auto-layout module #{index + 1}." unless child

        child.set_attribute(Builder::ADICT, 'auto_layout_role', 'module')
        instance = root.entities.add_instance(
          child, Geom::Transformation.translation([x * Builder::MM, 0, 0])
        )
        instance.name = "#{item['id']} #{kind.capitalize}" if instance.respond_to?(:name=)
        x += item['width'].to_f
      end
      root.set_attribute(Builder::ADICT, 'category', CATEGORY)
      root.set_attribute(Builder::ADICT, 'auto_layout_role', 'root')
      root.set_attribute(Builder::ADICT, 'auto_layout_recipe', JSON.generate(normalized))
      root.set_attribute(Builder::ADICT, 'width', normalized['run_length'])
      root.set_attribute(Builder::ADICT, 'name', normalized['name'])
      Builder.tag_opencutlist_materials(root)
      root
    end

    def managed_settings?(settings)
      settings.is_a?(Hash) &&
        %w[root module].include?((settings['auto_layout_role'] ||
                                 settings[:auto_layout_role]).to_s)
    end

    def integer_dimension(value, minimum, maximum, label)
      number = Float(value)
      raise ArgumentError, "#{label} must be finite." unless number.finite?
      rounded = number.round
      raise ArgumentError, "#{label} must be a whole number of millimetres." if (number - rounded).abs > 0.0001
      unless rounded >= minimum && rounded <= maximum
        raise ArgumentError, "#{label} must be between #{minimum} and #{maximum} mm."
      end
      rounded
    rescue TypeError, ArgumentError, RangeError => e
      raise e if e.message.index(label)
      raise ArgumentError, "#{label} must be numeric."
    end

    def integer_seed(value)
      number = Float(value.nil? ? 1 : value)
      raise ArgumentError, 'seed must be finite.' unless number.finite?

      rounded = number.round
      unless (number - rounded).abs <= 0.0001
        raise ArgumentError, 'seed must be a whole number.'
      end
      rounded
    rescue TypeError, ArgumentError, RangeError => e
      raise e if e.is_a?(ArgumentError) && e.message.start_with?('seed must be')

      raise ArgumentError, 'seed must be numeric.'
    end

    # Planning flags cross JSON/UI boundaries as real booleans and as a few
    # explicit legacy spellings. Do not let a typo such as "tru" silently
    # disable the spacing preference; nil means the historical default.
    def boolean_value(value, fallback, label)
      return fallback if value.nil?
      return value if value == true || value == false

      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      candidate = value.to_s.strip.downcase
      return true if %w[true 1 yes].include?(candidate)
      return false if %w[false 0 no].include?(candidate)

      raise ArgumentError, "#{label} must be true or false."
    end

    def symbolize_keys(hash)
      result = {}
      hash.each_pair { |key, value| result[key.respond_to?(:to_sym) ? key.to_sym : key] = value }
      result
    end

    # Preserve explicit false/zero values when reading JSON-shaped recipes.
    # The builder is also called directly by legacy integrations, so a plain
    # `||` fallback here would turn a malformed present value into a valid
    # default and let the generator build a different recipe than requested.
    def value_of(hash, key)
      return nil unless hash.is_a?(Hash)
      return hash[key] if hash.key?(key)

      symbol = key.to_sym
      hash.key?(symbol) ? hash[symbol] : nil
    end
  end
end

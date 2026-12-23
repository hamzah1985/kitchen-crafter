# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

# No sibling `require` here on purpose. A signed release ships these files as
# encrypted .rbe, which plain `require` cannot load - only `Sketchup.require`
# resolves them. Load order is owned by main.rb, exactly as every other module
# in this extension does it; tests require their dependencies explicitly.

module KitchenCrafter
  # Plans the wall band of a run: section 11 phase 5 and the alignment fallback
  # ladder of section 10.6.3 in AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md.
  # Milestone 2. Pure arithmetic - no SketchUp API and no geometry.
  #
  # The ordering rule from phase 5 is load-bearing: reservations are resolved
  # BEFORE partitioning, never after. A partitioner that fills the band first and
  # removes conflicts afterwards produces seams that depend on removal order,
  # which breaks determinism and the mirror_base_seams guarantee at once.
  module LayoutUpperPlanner
    module_function

    C = LayoutContract

    EPSILON = 0.001

    # Residual below this is not worth a part; the band is simply left open.
    MIN_FILLER_MM = 20

    # Keep the upper residual rule in step with base scribe fillers. A 250 mm
    # trim is still a filler, not a made-up wall cabinet, and is sometimes
    # required at a structural corner so the last catalog cabinet does not
    # project into the corner return.
    MAX_UPPER_FILLER_MM = 300

    # Generated wall cabinets are catalog products only. The catalog widths are
    # therefore both the supported product list and the maximum cabinet size;
    # unmatched span is resolved as another catalog cabinet plus a filler/open
    # remainder, never as a custom-width wall box.
    MAX_RECOMMENDED_WALL_WIDTH_MM = C::WALL_CATALOG_WIDTHS.max

    # Automatic cooking centres use the concealed, cabinet-mounted extractor
    # from the catalog.  It is a fixed 600 mm product: the planner may attach it
    # only to the one-to-one 600 mm wall host above the cooktop, never to a
    # grouped/widened upper or to an exposed decorative hood.
    INTEGRATED_HOOD_MODEL = 'generic_hood_wall_low'.freeze
    INTEGRATED_HOOD_HOST_WIDTH_MM = 600.0
    EXTERIOR_HOOD_FRONT = 'wall_mounted_hood_598'.freeze
    EXTERIOR_HOOD_HEIGHT_MM = 630.0
    EXTERIOR_HOOD_DEPTH_MM = 471.0

    # =========================================================================
    # Entry point
    # =========================================================================

    # Returns [wall_level_hash, wall_modules] or [nil, []] when the run gets no
    # wall band at all.
    #
    #   base_positions: module_id => {'start','end'} along the run
    #   reservations:   [{'code','interval_mm', 'over_module_id'}]
    def plan(run, base_modules, base_positions, reservations, dims, policy, id_prefix,
             band_start = 0.0, band_end = nil, preferences = nil)
      band_end = band_end.nil? ? Float(run['clear_length_mm']) : Float(band_end)
      band_start = Float(band_start)
      merged, spans, dropped = band_spans(reservations, band_start, band_end)

      return [nil, []] if spans.empty?

      seams = seam_positions(base_positions)
      counter = Counter.new(id_prefix)
      exceptions = []
      modules = []
      placed = []
      base_index = Array(base_modules).each_with_object({}) do |entry, result|
        result[entry['id'].to_s] = entry if entry.is_a?(Hash) && entry['id']
      end
      hood_hosts = concealed_hood_hosts(base_modules, base_positions)

      run_start = 0.0
      run_end = Float(run['clear_length_mm'])
      spans.each do |span|
        # Full-height banks terminate the working row just like an exposed
        # run end. Preserve its side scribe and the catalog base seams instead
        # of treating that scribe as an internal gap and repartitioning uppers.
        trim_start = run_start
        trim_end = run_end
        Array(base_modules).each do |base|
          next unless base['level'].to_s == 'tall'
          position = base_positions[base['id']]
          next unless position
          trim_start = span[0] if (Float(position['end']) - span[0]).abs <= EPSILON
          trim_end = span[1] if (Float(position['start']) - span[1]).abs <= EPSILON
        end
        hosts = hood_hosts
        if policy == 'mirror_base_seams'
          # Lock complete catalog base footprints before resolving corner
          # fragments. The first ordinary host beside a structural corner is
          # deliberately released: that local cell may use a different stock
          # width so a large residual becomes a small fitting strip. The corner
          # product itself is outside this ordinary band and is never changed.
          hosts = aligned_base_hosts(span, base_modules, base_positions, hood_hosts)
          hosts = release_corner_adjacent_host(
            hosts, span, band_start, band_end, run_start, run_end, base_index
          )
        end
        cuts = cover_span_with_hood_hosts(
          span, hosts, seams, base_positions, policy, exceptions,
          trim_start, trim_end
        )
        cuts.each do |cut|
          next if cut['kind'] == 'open'

          entry = wall_module(
            counter.next_id, run['id'], cut, dims, base_positions, base_index,
            preferences
          )
          modules << entry
          placed << [entry, cut]
        end
      end

      dropped.each do |span|
        exceptions << { 'code' => 'MIN_UPPER_WIDTH',
                        'interval_mm' => span, 'resolution' => 'left_open' }
      end
      merged.each { |item| exceptions.concat(reservation_exceptions(item)) }

      level = {
        'cabinet_depth_mm' => dims['wall_cabinet_depth_mm'],
        'mount_height_mm' => dims['wall_mount_height_mm'],
        'reservations' => merged,
        'spans_mm' => spans,
        'module_ids_start_to_end' => modules.map { |entry| entry['id'] },
        'alignment' => {
          'policy' => policy,
          'achieved' => achieved_for(placed, seams, spans),
          'exceptions' => exceptions
        }
      }

      [level, modules]
    end

    def release_corner_adjacent_host(hosts, span, band_start, band_end,
                                     run_start, run_end, base_index)
      result = Array(hosts).dup
      structural_start = band_start > run_start + EPSILON &&
                         (Float(span[0]) - band_start).abs <= EPSILON
      structural_end = band_end < run_end - EPSILON &&
                       (Float(span[1]) - band_end).abs <= EPSILON
      candidates = result.reject do |host|
        base = base_index[host['base_module_id'].to_s]
        host['kind'].to_s == 'filler' ||
          (base && base['cooktop_model'].is_a?(Hash))
      end
      unless candidates.empty?
        target = if structural_start
                   candidates.min_by { |host| Float(host['interval_mm'][0]) }
                 elsif structural_end
                   candidates.max_by { |host| Float(host['interval_mm'][1]) }
                 end
        result.delete(target) unless target.nil?
      end
      result
    end

    # A tiny sequential id source, so ids stay stable for a given plan.
    class Counter
      def initialize(prefix)
        @prefix = prefix
        @index = 0
      end

      def next_id
        @index += 1
        "#{@prefix}#{@index}"
      end
    end

    # =========================================================================
    # Band, reservations, spans
    # =========================================================================

    def smallest_wall_width
      C::WALL_CATALOG_WIDTHS.min
    end

    # Where a wall band may hold cabinets at all: the merged reservations, the
    # spans left between them, and the spans too narrow to be worth a part.
    # Returns [merged_reservations, spans, dropped_spans].
    #
    # Public and shared on purpose. LayoutPlanner has to recompute a band's
    # spans when it rebases a hand-edited wall band onto a re-planned base
    # lineup, and a second copy of this arithmetic would be free to drift from
    # the planner's - producing a band whose spans_mm no longer match the ones
    # the modules were laid into, which LayoutRecipe rejects as "not consumed
    # exactly" rather than as the drift it really is.
    def band_spans(reservations, band_start, band_end)
      band_start = Float(band_start)
      band_end = Float(band_end)
      merged = merge_reservations(reservations, band_start, band_end)
      spans = spans_from(band_start, band_end, merged)

      dropped = spans.select { |span| span_width(span) < smallest_wall_width }
      [merged, spans - dropped, dropped]
    end

    # Overlapping reservations are merged so a span can never be produced inside
    # one of them.
    def merge_reservations(reservations, band_start, band_end)
      clipped = (reservations || []).map do |item|
        first, last = item['interval_mm']
        [[Float(first), band_start].max, [Float(last), band_end].min,
         item['code'], item['over_module_id']]
      end
      clipped = clipped.select { |first, last, _c, _o| last - first > EPSILON }
      clipped = clipped.sort_by { |first, _l, _c, _o| first }

      merged = []
      clipped.each do |first, last, code, over|
        previous = merged.last
        if previous && first <= previous['interval_mm'][1] + EPSILON
          previous['interval_mm'][1] = [previous['interval_mm'][1], last].max
          previous['codes'] << code unless previous['codes'].include?(code)
          next
        end
        merged << { 'code' => code, 'codes' => [code], 'interval_mm' => [first, last],
                    'over_module_id' => over }
      end
      merged
    end

    def spans_from(band_start, band_end, reservations)
      spans = []
      cursor = band_start

      reservations.each do |item|
        first, last = item['interval_mm']
        spans << [cursor, first] if first - cursor > EPSILON
        cursor = [cursor, last].max
      end
      spans << [cursor, band_end] if band_end - cursor > EPSILON
      spans
    end

    def span_width(span)
      span[1] - span[0]
    end

    def reservation_exceptions(item)
      item['codes'].map do |code|
        mapped = case code
                 when 'TALL_UNIT' then %w[TALL_OCCUPIES_WALL_BAND band_shortened]
                 when 'HOOD' then %w[HOOD_RESERVATION span_split]
                 when 'OPENING' then %w[OPENING_ABOVE span_split]
                 else %w[OPENING_ABOVE span_split]
                 end
        { 'code' => mapped[0], 'interval_mm' => item['interval_mm'],
          'resolution' => mapped[1] }
      end
    end

    # =========================================================================
    # Covering one span (map 10.6.3 fallback ladder)
    # =========================================================================

    # A concealed extractor is a fixed product inside an exact 600 mm wall
    # cabinet.  Treat that host as a mandatory cut before applying the ordinary
    # seam/fallback policy to the space on either side.  This matters on a
    # corner return, where the wall band and base band begin at different
    # offsets, and under the independent policy, which otherwise has no reason
    # to preserve the cooking module's two seams.
    def cover_span_with_hood_hosts(span, hosts, seams, base_positions, policy,
                                   exceptions, run_start, run_end)
      inside = Array(hosts).select do |host|
        interval = host['interval_mm']
        interval[0] >= span[0] - EPSILON && interval[1] <= span[1] + EPSILON
      end.sort_by { |host| host['interval_mm'][0] }
      if inside.empty?
        return orient_structural_terminal_filler(
          cover_span(span, seams, base_positions, policy, exceptions,
                     run_start, run_end),
          span, run_start, run_end
        )
      end

      cuts = []
      cursor = Float(span[0])
      inside.each do |host|
        first, last = host['interval_mm'].map { |value| Float(value) }
        # Overlapping cooking hosts would describe physically overlapping base
        # modules. The base-band contract rejects that graph elsewhere; ignore
        # the duplicate here so this pure partitioner remains deterministic.
        next if first < cursor - EPSILON

        cuts.concat(
          forced_host_side_cuts(
            [cursor, first], seams, base_positions, policy, exceptions,
            run_start, run_end
          )
        ) if first - cursor > EPSILON
        cuts << { 'kind' => host['kind'] || 'cabinet', 'interval_mm' => [first, last],
                  'mirrors' => host['base_module_id'] }
        cursor = last
      end
      cuts.concat(
        forced_host_side_cuts(
          [cursor, Float(span[1])], seams, base_positions, policy, exceptions,
          run_start, run_end
        )
      ) if Float(span[1]) - cursor > EPSILON
      orient_structural_terminal_filler(cuts, span, run_start, run_end)
    end

    # A fitting strip belongs directly against the fixed corner return. The
    # arithmetic partitioner naturally emits residuals at the high end, so a
    # corner at the low end needs the same cuts reordered and re-datumed.
    def orient_structural_terminal_filler(cuts, span, run_start, run_end)
      corner_at_start = Float(span[0]) > Float(run_start) + EPSILON
      corner_at_end = Float(span[1]) < Float(run_end) - EPSILON
      return cuts unless corner_at_start && !corner_at_end

      movable, = Array(cuts).partition do |cut|
        residual = %w[filler open gap].include?(cut['kind'].to_s)
        residual && Float(cut['interval_mm'][1]) < Float(run_end) - EPSILON
      end
      return cuts if movable.empty?

      cursor = Float(span[0])
      ordered = movable + Array(cuts).reject { |cut| movable.include?(cut) }
      ordered.map do |cut|
        width = span_width(cut['interval_mm'])
        moved = cut.merge('interval_mm' => [cursor, cursor + width])
        cursor += width
        moved
      end
    end

    # An exact appliance host can leave a sub-20 mm arithmetic remainder beside
    # it. Keep that remainder in the recipe as an open wall gap so the declared
    # span is still consumed exactly; LayoutBuilder deliberately builds no part
    # for kind filler/front open.
    def forced_host_side_cuts(span, seams, base_positions, policy, exceptions,
                              run_start, run_end)
      cover_span(
        span, seams, base_positions, policy, exceptions, run_start, run_end
      ).map do |cut|
        next cut unless cut['kind'] == 'open'

        exceptions << { 'code' => 'MIN_UPPER_WIDTH',
                        'interval_mm' => cut['interval_mm'],
                        'resolution' => 'left_open' }
        cut.merge('kind' => 'gap')
      end
    end

    def concealed_hood_hosts(base_modules, base_positions)
      Array(base_modules).each_with_object([]) do |entry, result|
        next unless entry.is_a?(Hash) && entry['cooktop_model'].is_a?(Hash)

        position = base_positions[entry['id']]
        next if position.nil?
        interval = [Float(position['start']), Float(position['end'])]
        next unless (span_width(interval) - INTEGRATED_HOOD_HOST_WIDTH_MM).abs <= EPSILON

        result << { 'base_module_id' => entry['id'], 'interval_mm' => interval }
      end
    end

    def aligned_base_hosts(span, base_modules, positions, hood_hosts)
      contained = Array(base_modules).select do |entry|
        pos = positions[entry['id']]
        pos && pos['start'] >= span[0] - EPSILON && pos['end'] <= span[1] + EPSILON
      end.sort_by { |entry| positions[entry['id']]['start'] }
      # Legacy/manual rows with internal fillers still use the compatibility
      # partitioner. Generated rows terminalize their residuals before this call.
      working = contained.reject { |entry| entry['level'].to_s == 'tall' }
      internal_filler = working.each_with_index.any? do |entry, i|
        entry['kind'] == 'filler' && i > 0 && i < working.length - 1
      end
      return hood_hosts if internal_filler
      return hood_hosts if contained.any? do |entry|
        pos = positions[entry['id']]
        !%w[filler corner blind_corner].include?(entry['kind'].to_s) &&
          entry['level'].to_s != 'tall' &&
          !supported_wall_width?(pos['end'] - pos['start'])
      end

      hosts = hood_hosts.dup
      contained.each do |entry|
        if entry['kind'].to_s == 'filler'
          pos = positions[entry['id']]
          hosts << { 'kind' => 'filler', 'base_module_id' => nil,
                     'interval_mm' => [pos['start'], pos['end']] }
          next
        end
        next if %w[filler corner blind_corner].include?(entry['kind'].to_s)
        next if entry['level'].to_s == 'tall'
        pos = positions[entry['id']]
        next unless supported_wall_width?(pos['end'] - pos['start'])
        next if hosts.any? { |host| host['base_module_id'] == entry['id'] }
        hosts << { 'base_module_id' => entry['id'],
                   'interval_mm' => [pos['start'], pos['end']] }
      end
      hosts
    end

    def remove_unmatched_wall_fillers(cuts, base_modules, positions, exceptions)
      Array(cuts).map do |cut|
        next cut unless cut['kind'].to_s == 'filler'

        interval = cut['interval_mm'].map { |value| Float(value) }
        matched = Array(base_modules).any? do |entry|
          next false unless entry['kind'].to_s == 'filler'
          position = positions[entry['id']]
          position && (Float(position['start']) - interval[0]).abs <= EPSILON &&
            (Float(position['end']) - interval[1]).abs <= EPSILON
        end
        next cut if matched

        raise ArgumentError,
              "Automatic wall filler #{(interval[1] - interval[0]).round} mm at " \
              "#{interval.inspect} " \
              'does not mirror a base side filler; adjust the corner footprint.'
      end
    end

    def seam_positions(base_positions)
      seams = {}
      base_positions.each_value do |position|
        seams[round_key(position['start'])] = position['start']
        seams[round_key(position['end'])] = position['end']
      end
      seams
    end

    # Covers the span with cuts whose boundaries all land on base seams, which is
    # the mirror_base_seams guarantee of section 10.6.3.
    #
    # This is a shortest-path walk over the seam positions rather than a greedy
    # merge. A greedy pass cannot backtrack: on a leg whose first cell is 450 it
    # merges forward forever, never finds a supported width, and swallows the
    # whole band into one filler. The search below considers every grouping and
    # first preserves as many base seams as possible, then minimizes fillers and
    # part count, so one-to-one mirroring wins whenever it is available at all.
    # A scribe is the one exception: it may remain only at a true exposed end of
    # the complete run. A base residual beside a corner, tall unit, opening, or
    # another cabinet is repartitioned into catalog wall boxes and a bounded
    # filler/open remainder instead of becoming a custom wall box.
    def cover_span(span, seams, base_positions, policy, exceptions,
                   run_start = nil, run_end = nil)
      allow_start_filler = !run_start.nil? &&
                           (Float(span[0]) - Float(run_start)).abs <= EPSILON
      allow_end_filler = !run_end.nil? &&
                         (Float(span[1]) - Float(run_end)).abs <= EPSILON
      prefer_terminal_filler = !allow_end_filler && !allow_start_filler
      return free_cuts(span, exceptions, prefer_terminal_filler) if policy == 'independent'

      cells = cells_in(span, seams)
      return free_cuts(span, exceptions, prefer_terminal_filler) if cells.empty?

      points = [cells.first[0]] + cells.map { |cell| cell[1] }
      best = shortest_cover(points, allow_start_filler, allow_end_filler)
      return free_cuts(span, exceptions, prefer_terminal_filler) if best.nil?
      # It is possible for two 800 mm base cabinets to surround a residual that
      # neither neighbour can absorb while staying under the recommendation
      # ceiling. In that rare case, give up one seam and repartition the span;
      # an interior trim strip is never the fallback.
      if unsafe_filler_path?(best, points, allow_start_filler, allow_end_filler)
        return free_cuts(span, exceptions, prefer_terminal_filler)
      end

      best.map { |from, to| cut_for(points, from, to, base_positions, exceptions) }
    end

    # dp[i] = [cost, previous_index] for covering points[0..i].
    # Cost is [unsafe_fillers, swallowed_seams, fillers, cuts], compared
    # lexicographically. Base seam correspondence remains the named policy, but
    # it cannot justify a filler between real cabinets or against a structural
    # corner. A true exposed-end scribe still outranks swallowing useful seams.
    def shortest_cover(points, allow_start_filler = true, allow_end_filler = true)
      best = Array.new(points.length)
      best[0] = [[0, 0, 0, 0], nil]

      (1...points.length).each do |index|
        (0...index).each do |from|
          previous = best[from]
          next if previous.nil?

          width = points[index] - points[from]
          kind = cut_kind(width)
          next if kind.nil?

          swallowed = index - from - 1
          unsafe_filler = kind == 'filler' &&
                          !safe_terminal_filler?(from, index, points.length,
                                                 allow_start_filler,
                                                 allow_end_filler)
          cost = [previous[0][0] + (unsafe_filler ? 1 : 0),
                  previous[0][1] + (kind == 'filler' ? 0 : swallowed),
                  previous[0][2] + (kind == 'filler' ? 1 : 0),
                  previous[0][3] + 1]
          best[index] = [cost, from] if best[index].nil? || (cost <=> best[index][0]) < 0
        end
      end

      return nil if best.last.nil?

      path = []
      index = points.length - 1
      while index > 0
        from = best[index][1]
        path.unshift([from, index])
        index = from
      end
      path
    end

    def safe_terminal_filler?(from, to, point_count,
                              allow_start_filler, allow_end_filler)
      (from.zero? && allow_start_filler) ||
        (to == point_count - 1 && allow_end_filler)
    end

    def unsafe_filler_path?(path, points, allow_start_filler, allow_end_filler)
      path.any? do |from, to|
        width = points[to] - points[from]
        cut_kind(width) == 'filler' &&
          !safe_terminal_filler?(from, to, points.length,
                                 allow_start_filler, allow_end_filler)
      end
    end

    def cut_kind(width)
      return 'cabinet' if supported_wall_width?(width)
      return 'filler' if width >= MIN_FILLER_MM && width <= MAX_UPPER_FILLER_MM

      nil
    end

    def cut_for(points, from, to, base_positions, exceptions)
      first = points[from]
      last = points[to]
      width = last - first
      grouped = to - from > 1

      unless supported_wall_width?(width)
        if cut_kind(width) == 'filler'
          exceptions << { 'code' => 'NO_CATALOG_WIDTH', 'interval_mm' => [first, last],
                          'resolution' => 'upper_filler' }
          return { 'kind' => 'filler', 'interval_mm' => [first, last], 'mirrors' => nil }
        end

        raise ArgumentError,
              "Automatic wall span #{width.round} mm has no catalog cabinet or " \
              'bounded filler resolution.'
      end

      if grouped
        exceptions << { 'code' => 'NO_CATALOG_WIDTH', 'interval_mm' => [first, last],
                        'resolution' => 'grouped' }
      end

      { 'kind' => 'cabinet', 'interval_mm' => [first, last],
        'mirrors' => grouped ? nil : owner_of([first, last], base_positions) }
    end

    # A span with no usable base seams is partitioned independently, but never
    # into an implausible multi-metre cabinet. Take catalog pieces from the
    # shipped width set and finish with one catalog piece plus a bounded filler
    # or open remainder when the final span is not itself a catalog width. At
    # a non-exposed terminal, prefer the largest valid catalog cabinet so the
    # structural return receives the smallest bounded fitting strip.
    def free_cuts(span, exceptions = nil, prefer_small_terminal_filler = false)
      first = Float(span[0])
      remaining = span_width(span)
      cuts = []

      while remaining > MAX_RECOMMENDED_WALL_WIDTH_MM + EPSILON
        width = free_leading_width(remaining, prefer_small_terminal_filler)
        cuts << free_cut_record(first, first + width, exceptions)
        first += width
        remaining -= width
      end

      cuts.concat(
        free_remainder_cuts(
          first, remaining, exceptions, prefer_small_terminal_filler
        )
      )
      cuts
    end

    def free_leading_width(remaining, prefer_small_terminal_filler = false)
      candidates = C::WALL_CATALOG_WIDTHS.select do |width|
        width <= remaining + EPSILON
      end
      candidate = if prefer_small_terminal_filler
                    terminal_candidates = candidates.select do |width|
                      tail = remaining - width
                      tail >= MIN_FILLER_MM - EPSILON &&
                        tail <= MAX_UPPER_FILLER_MM + EPSILON
                    end
                    terminal_candidates.max || candidates.max
                  else
                    candidates.max
                  end
      return candidate.to_f unless candidate.nil?

      # This is reachable only with a pathological non-integer width below the
      # smallest catalog size. The caller will resolve it as filler or open.
      remaining.to_f
    end

    # Resolve the final free span without inventing a wall-cabinet width. The
    # largest catalog product that fits is normally kept, and the tail becomes
    # a filler or a sub-minimum open gap. A structural terminal may request the
    # largest catalog product whose tail is a bounded fitting strip; this is
    # the same product-plus-residual rule the base planner uses for non-stock
    # tails, with corner clearance treated as part of the constraint.
    def free_remainder_cuts(first, remaining, exceptions = nil,
                            prefer_small_terminal_filler = false)
      return [] if remaining <= EPSILON
      return [free_cut_record(first, first + remaining, exceptions)] if
        supported_wall_width?(remaining) || remaining <= MAX_UPPER_FILLER_MM

      cabinet_width = free_leading_width(
        remaining, prefer_small_terminal_filler
      )
      cabinet_end = first + cabinet_width
      cuts = [free_cut_record(first, cabinet_end, exceptions)]
      tail = remaining - cabinet_width
      cuts << free_cut_record(cabinet_end, first + remaining, exceptions) if
        tail > EPSILON
      cuts
    end

    def free_cut_record(first, last, exceptions = nil)
      width = last - first
      interval = [first, last]
      if width < MIN_FILLER_MM
        return { 'kind' => 'open', 'interval_mm' => interval, 'mirrors' => nil }
      end
      return { 'kind' => 'cabinet', 'interval_mm' => interval, 'mirrors' => nil } if
        supported_wall_width?(width)

      if width <= MAX_UPPER_FILLER_MM + EPSILON
        unless exceptions.nil?
          exceptions << { 'code' => 'NO_CATALOG_WIDTH', 'interval_mm' => interval,
                          'resolution' => 'upper_filler' }
        end
        return { 'kind' => 'filler', 'interval_mm' => interval, 'mirrors' => nil }
      end

      raise ArgumentError,
            "Automatic wall span #{width.round} mm has no catalog cabinet or " \
            'bounded filler resolution.'
    end

    def filler_or_open(first, last, exceptions)
      width = last - first
      if width < MIN_FILLER_MM
        exceptions << { 'code' => 'MIN_UPPER_WIDTH', 'interval_mm' => [first, last],
                        'resolution' => 'left_open' }
        return { 'kind' => 'open', 'interval_mm' => [first, last], 'mirrors' => nil }
      end

      exceptions << { 'code' => 'NO_CATALOG_WIDTH', 'interval_mm' => [first, last],
                      'resolution' => 'upper_filler' }
      { 'kind' => 'filler', 'interval_mm' => [first, last], 'mirrors' => nil }
    end

    # Base seam intervals lying inside the span, clipped to it.
    def cells_in(span, seams)
      inside = seams.values.select do |value|
        value >= span[0] - EPSILON && value <= span[1] + EPSILON
      end
      inside << span[0]
      inside << span[1]
      inside = inside.uniq { |value| round_key(value) }.sort

      cells = []
      inside.each_cons(2) do |first, last|
        cells << [first, last] if last - first > EPSILON
      end
      cells
    end

    def supported_wall_width?(width)
      C::WALL_CATALOG_WIDTHS.any? { |candidate| (candidate - width).abs <= EPSILON }
    end

    def owner_of(cell, base_positions)
      base_positions.each_pair do |module_id, position|
        next unless (position['start'] - cell[0]).abs <= EPSILON
        next unless (position['end'] - cell[1]).abs <= EPSILON

        return module_id
      end
      nil
    end

    # =========================================================================
    # Module records
    # =========================================================================

    def wall_module(id, run_id, cut, dims, base_positions, base_index = {},
                    preferences = nil)
      width = span_width(cut['interval_mm'])
      gap = cut['kind'] == 'gap'
      filler = cut['kind'] == 'filler' || gap
      mirror = mirror_target(cut, base_positions)

      entry = {
        'id' => id,
        'run_id' => run_id,
        'level' => 'wall',
        'kind' => filler ? 'filler' : 'storage',
        'front' => gap ? 'open' : (filler ? 'filler' : 'door'),
        'width_mm' => width,
        'height_mm' => dims['wall_cabinet_height_mm'],
        'depth_mm' => dims['wall_cabinet_depth_mm'],
        'drawers' => 0,
        # Three shelves, not two. The old count was calibrated for a 600 mm wall
        # carcass, where two shelves give three bays of roughly 190 mm. The
        # shipped height is now 800 mm, and keeping two shelves would stretch
        # those bays past 250 mm - a taller box with the same number of parts
        # reads as a forgotten shelf in the cut list, not as a design choice.
        'shelves' => filler ? 0 : 3,
        'mirrors_base_module_id' => mirror
      }
      # Builder's automatic threshold is also written into the recipe so a
      # widened corner-adjacent cabinet remains an intentional two-leaf unit
      # through save/reload and future rebuilds.
      entry['doors'] = 'double' if !filler && width > 600.0 + EPSILON
      if concealed_hood_host?(entry, base_index[mirror.to_s])
        if hood_type(preferences) == 'exterior'
          entry['kind'] = 'hood'
          entry['front'] = EXTERIOR_HOOD_FRONT
          entry['height_mm'] = EXTERIOR_HOOD_HEIGHT_MM
          entry['depth_mm'] = EXTERIOR_HOOD_DEPTH_MM
          entry['drawers'] = 0
          entry['shelves'] = 0
          entry.delete('doors')
        else
          entry['hood_model'] = { 'id' => INTEGRATED_HOOD_MODEL, 'version' => 1 }
        end
      end
      entry
    end

    def hood_type(preferences)
      value = preferences.is_a?(Hash) ? preferences['hood_type'].to_s : ''
      value == 'exterior' ? 'exterior' : 'integrated'
    end

    # Extraction follows the cooking surface, not merely an oven cavity.  A
    # tall built-in oven without a hob therefore remains an ordinary cabinet,
    # while an under-counter oven carrying cooktop_model receives the concealed
    # cabinet-integrated hood in its aligned upper.
    def concealed_hood_host?(wall_entry, base_entry)
      return false unless wall_entry.is_a?(Hash) && base_entry.is_a?(Hash)
      return false unless base_entry['cooktop_model'].is_a?(Hash)
      return false unless wall_entry['level'] == 'wall' && wall_entry['kind'] == 'storage'

      (Float(wall_entry['width_mm']) - INTEGRATED_HOOD_HOST_WIDTH_MM).abs <= EPSILON
    end

    # Only a one-to-one cut mirrors a base module. A grouped or filler cut
    # records null, which is what section 10.6.3 requires.
    def mirror_target(cut, base_positions)
      return nil unless cut['kind'] == 'cabinet'

      target = cut['mirrors']
      return nil if target.nil?
      return nil unless base_positions.key?(target)

      target
    end

    # =========================================================================
    # Achieved (map 10.6.3)
    # =========================================================================

    # `full` when every wall boundary is a base seam or a span boundary.
    def achieved_for(placed, seams, spans)
      return 'none' if placed.empty?

      bounds = {}
      spans.each do |span|
        bounds[round_key(span[0])] = true
        bounds[round_key(span[1])] = true
      end

      stray = placed.reject do |(_entry, cut)|
        cut['interval_mm'].all? do |value|
          key = round_key(value)
          seams.key?(key) || bounds.key?(key)
        end
      end

      stray.empty? ? 'full' : 'partial'
    end

    def round_key(value)
      (Float(value) * 1000).round
    end
  end
end

# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

# No sibling `require` here on purpose. A signed release ships these files as
# encrypted .rbe, which plain `require` cannot load - only `Sketchup.require`
# resolves them. Load order is owned by main.rb, exactly as every other module
# in this extension does it; tests require their dependencies explicitly.

module KitchenCrafter
  # PickInterpreter: picked line segments become a run graph, per
  # AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md section 9.3. Milestone 7.
  #
  # Pure and deterministic: segments in, run graph or typed refusal out. It
  # creates no geometry, mutates no model, and makes no planning decision. The
  # SketchUp-facing adapter in main.rb resolves entity transforms and curve
  # membership BEFORE calling in; everything here is millimetre arithmetic.
  #
  # Pick order must not change the result: the graph derives from geometry, so
  # segments are normalized and sorted before anything reads them.
  module LayoutPickInterpreter
    module_function

    C = LayoutContract

    EPSILON = 0.001
    # SketchUp's model precision becomes unreliable far beyond a kilometre
    # scale, and allowing an enormous finite coordinate can overflow the
    # vector arithmetic below into NaN. Keep the picked graph in the same
    # practical envelope used by the Free Design scene contract.
    MAX_COORDINATE_MM = 1_000_000_000.0

    # segments: [ [[x1,y1,z1],[x2,y2,z2]], ... ] in mm, already resolved to one
    # coordinate frame. Returns {'runs','display_label','findings'} or raises
    # ArgumentError naming the rule that refused.
    def interpret(segments, tolerances = nil)
      tol = C.normalize_pick_tolerances(tolerances)
      findings = []

      flat = project_to_floor(segments, tol)
      flat = drop_degenerate(flat, findings)
      raise ArgumentError, 'REFUSED_EMPTY: no usable picked segments remain.' if flat.empty?

      # Selection order is not part of the geometry contract. Canonicalize the
      # endpoint orientation and segment order before any pairwise merge or
      # graph walk so equal geometry always receives the same run ids.
      flat = canonicalize_segments(flat)

      merged = merge_collinear(flat, tol, findings)
      merged = drop_short(merged, tol, findings)
      raise ArgumentError, 'REFUSED_EMPTY: every picked segment fell below the minimum run length.' if merged.empty?
      merged = canonicalize_segments(merged)
      merged = order_connected_segments(merged, tol)

      tees = verify_no_tees!(merged, tol)
      nodes, links = weld_graph(merged, tol)
      verify_no_crossings!(merged, links)
      chain = order_chain(nodes, links)

      runs = build_runs(merged, chain, nodes)
      corners, corner_findings = corner_records(merged, nodes, links, tol)
      findings.concat(corner_findings)
      resolve_normals(runs, nodes, findings)
      topology = topology_metadata(merged, runs, nodes, links, corners, tees, tol)
      # The picked lines are level (project_to_floor refuses otherwise), and
      # their shared Z is the kitchen's floor datum: cabinet, worktop and
      # wall-unit heights are measured above it, not above model Z = 0.
      topology['floor_elevation_mm'] = floor_elevation(segments)
      label = topology_label(runs, chain, nodes, topology, tol)

      { 'runs' => runs, 'display_label' => label,
        'findings' => findings, 'tolerances' => tol, 'corners' => corners,
        'topology' => topology }
    end

    # =========================================================================
    # Normalization (map 9.3.2)
    # =========================================================================

    # Step 4: endpoints must sit in one floor plane; picks from a wall top edge
    # or another storey must refuse, never silently flatten.
    def project_to_floor(segments, tol)
      unless segments.is_a?(Array)
        raise ArgumentError, 'REFUSED_INVALID_PICK: picked segments must be an array.'
      end

      normalized = segments.each_with_index.map do |segment, index|
        unless segment.is_a?(Array) && segment.length == 2
          raise ArgumentError,
                "REFUSED_INVALID_PICK: picked segment #{index + 1} must have two endpoints."
        end

        segment.each_with_index.map do |point, point_index|
          unless point.is_a?(Array) && point.length >= 2
            raise ArgumentError,
                  "REFUSED_INVALID_PICK: endpoint #{index + 1}.#{point_index + 1} " \
                  'must contain at least two coordinates.'
          end

          begin
            values = [Float(point[0]), Float(point[1]),
                      point.length > 2 ? Float(point[2]) : 0.0]
          rescue TypeError, ArgumentError, RangeError
            raise ArgumentError,
                  "REFUSED_INVALID_PICK: endpoint #{index + 1}.#{point_index + 1} " \
                  'contains a non-numeric coordinate.'
          end
          unless values.all?(&:finite?) &&
                 values.all? { |value| value.abs <= MAX_COORDINATE_MM }
            raise ArgumentError,
                  "REFUSED_INVALID_PICK: endpoint #{index + 1}.#{point_index + 1} " \
                  "must contain finite coordinates no more than #{MAX_COORDINATE_MM.round} mm from the origin."
          end
          values
        end
      end

      limit = tol['floor_plane_offset_tolerance_mm']
      zs = normalized.flat_map { |s| [s[0][2], s[1][2]] }
      return [] if zs.empty?

      base = zs.min
      bad = zs.detect { |z| (z - base).abs > limit }
      unless bad.nil?
        raise ArgumentError,
              "REFUSED_OUT_OF_PLANE: picked endpoints span #{(bad - base).round} mm " \
              "vertically; the limit is #{limit.round} mm. Pick lines from one floor."
      end

      normalized.map { |s| [[s[0][0], s[0][1]], [s[1][0], s[1][1]]] }
    end

    def z_of(point)
      point.length > 2 ? Float(point[2]) : 0.0
    end

    # Lowest picked endpoint, matching the base project_to_floor measures the
    # out-of-plane tolerance from. Call only after project_to_floor accepted
    # the same segments.
    def floor_elevation(segments)
      zs = segments.flat_map { |segment| segment.map { |point| z_of(point) } }
      return 0.0 if zs.empty?

      zs.min.round(3)
    end

    def drop_degenerate(segments, _findings)
      segments.reject { |a, b| distance(a, b) < EPSILON }.uniq do |a, b|
        [a, b].sort_by { |p| [p[0].round(3), p[1].round(3)] }.flatten.map { |v| v.round(3) }
      end
    end

    # Step 6: collinear touching/overlapping segments merge into maximal ones.
    # Duplicates of one wall are normal when picking from imported plans.
    def merge_collinear(segments, tol, findings)
      angle_tol = tol['collinear_merge_angle_deg'] * Math::PI / 180.0
      offset_tol = tol['collinear_merge_offset_mm']
      pool = segments.map { |s| s }
      changed = true

      while changed
        changed = false
        pool.combination(2).each do |p, q|
          merged = try_merge(p, q, angle_tol, offset_tol)
          next if merged.nil?

          pool = pool - [p, q] + [merged]
          findings << { 'severity' => 'information', 'code' => 'COLLINEAR_MERGED' }
          changed = true
          break
        end
      end
      pool
    end

    def try_merge(p, q, angle_tol, offset_tol)
      u = unit(p)
      v = unit(q)
      cross = (u[0] * v[1]) - (u[1] * v[0])
      return nil if Math.asin([[cross.abs, 1.0].min, -1.0].max) > angle_tol

      # q's endpoints must lie on p's line within the lateral offset.
      return nil if [q[0], q[1]].any? { |point| lateral_offset(p, point) > offset_tol }

      # Project all four endpoints on p's axis; merge only if the intervals
      # touch or overlap - separate collinear walls stay separate.
      points = [p[0], p[1], q[0], q[1]]
      ts = points.map { |point| dot(sub(point, p[0]), u) }
      p_range = [ts[0], ts[1]].minmax
      q_range = [ts[2], ts[3]].minmax
      return nil if q_range[0] > p_range[1] + offset_tol || p_range[0] > q_range[1] + offset_tol

      lo, hi = ts.minmax
      [[p[0][0] + (u[0] * lo), p[0][1] + (u[1] * lo)],
       [p[0][0] + (u[0] * hi), p[0][1] + (u[1] * hi)]]
    end

    def drop_short(segments, tol, findings)
      minimum = tol['min_run_length_mm']
      segments.select do |a, b|
        keep = distance(a, b) >= minimum
        unless keep
          findings << { 'severity' => 'advisory', 'code' => 'SEGMENT_DROPPED_SHORT',
                        'length_mm' => distance(a, b).round }
        end
        keep
      end
    end

    # Normalize an undirected segment to a stable lexicographic endpoint
    # orientation, then sort the collection by both endpoints. Coordinates are
    # already in millimetres; rounding only the sort key avoids tiny transform
    # noise changing persisted run ids while retaining the original precision
    # in the geometry itself.
    def canonicalize_segments(segments)
      normalized = Array(segments).map do |segment|
        a, b = segment
        first, last = [a, b].sort_by { |point| [point[0].to_f.round(3), point[1].to_f.round(3)] }
        [first, last]
      end
      normalized.sort_by do |segment|
        a, b = segment
        [a[0].to_f.round(3), a[1].to_f.round(3),
         b[0].to_f.round(3), b[1].to_f.round(3)]
      end
    end

    # Give a connected chain a stable start-to-end order after the spatial sort.
    # The first terminal is chosen by its coordinate, not by selection order;
    # this preserves the historical A/B/C/D path ids while making reversed
    # picks produce the same graph. Disconnected galley runs keep the canonical
    # spatial order because there is no single chain to traverse.
    def order_connected_segments(segments, tol)
      nodes, links = weld_graph(segments, tol)
      degree = Hash.new(0)
      links.each_pair { |node, ids| degree[node] = ids.uniq.length }
      return segments unless degree.values.any? { |value| value == 1 }
      return segments unless degree.values.all? { |value| value <= 2 }

      terminals = degree.keys.select { |node| degree[node] == 1 }
      return segments unless terminals.length == 2
      start_node = terminals.min_by { |node| [nodes[node][0].to_f, nodes[node][1].to_f] }
      current_node = start_node
      current_segment = links[start_node].uniq.first
      ordered_ids = []

      loop do
        ordered_ids << current_segment
        next_node = links.each_pair.detect do |_node, ids|
          ids.uniq.include?(current_segment) && _node != current_node
        end
        break if next_node.nil?

        next_node = next_node[0]
        next_segment = links[next_node].uniq.detect do |segment_id|
          segment_id != current_segment
        end
        break if next_segment.nil?

        current_node = next_node
        current_segment = next_segment
        break if ordered_ids.include?(current_segment)
      end

      return segments unless ordered_ids.sort == (0...segments.length).to_a

      ordered_ids.map { |index| segments[index] }
    rescue StandardError
      warn "[Kitchen Crafter] layout_pick_interpreter.rb:267: " + $!.message
      segments
    end

    # =========================================================================
    # Graph (map 9.3.4)
    # =========================================================================

    # Weld endpoints into shared nodes. The confirm band between weld and
    # confirm distances is a genuine ambiguity the user must resolve; refusing
    # with a named gap beats guessing either way.
    def weld_graph(segments, tol)
      weld = tol['endpoint_weld_mm']
      confirm = tol['endpoint_confirm_mm']
      nodes = []
      links = Hash.new { |h, k| h[k] = [] }

      segments.each_with_index do |(a, b), index|
        [a, b].each do |point|
          node = nodes.index { |n| distance(n, point) <= weld }
          if node.nil?
            near = nodes.detect { |n| distance(n, point) <= confirm }
            unless near.nil?
              raise ArgumentError,
                    "REFUSED_CONFIRM_GAP: two picked endpoints are #{distance(near, point).round} mm " \
                    'apart - too far to join automatically, too close to be separate runs. ' \
                    'Snap them together or move them apart.'
            end
            nodes << point
            node = nodes.length - 1
          end
          links[node] << index
        end
      end

      links.each_pair do |node, segs|
        next if segs.uniq.length <= 2

        raise ArgumentError,
              "REFUSED_AMBIGUOUS_NODE: #{segs.uniq.length} picked lines meet at one point " \
              "(#{nodes[node].map(&:round).inspect}); a kitchen run graph joins at most two."
      end

      [nodes, links]
    end

    # A segment endpoint landing on another segment's interior is a T-junction.
    # One such junction is a valid peninsula tee when the other three picks form
    # a U; all other tees remain refused as ambiguous kitchen graphs.
    def verify_no_tees!(segments, tol)
      tees = detect_tees(segments, tol)
      return tees if tees.length <= 1

      raise ArgumentError,
            "REFUSED_TEE: #{tees.length} picked lines end against run interiors; " \
            'only one peninsula tee can be interpreted at a time.'
    end

    def detect_tees(segments, tol)
      weld = tol['endpoint_weld_mm']
      # Anything within the confirm distance of the other segment's END is an
      # endpoint-gap question for weld_graph, not a tee against the interior.
      margin = tol['endpoint_confirm_mm']
      found = []
      segments.each_with_index do |seg, index|
        segments.each_with_index do |other, other_index|
          next if index == other_index

          [seg[0], seg[1]].each do |point|
            next if lateral_offset(other, point) > weld

            u = unit(other)
            t = dot(sub(point, other[0]), u)
            length = distance(other[0], other[1])
            next if t < margin || t > length - margin

            found << { 'branch_index' => index, 'parent_index' => other_index,
                       'point' => point, 'offset_mm' => t }
          end
        end
      end
      found.uniq { |item| [item['branch_index'], item['parent_index'], item['point']] }
    end

    def verify_no_crossings!(segments, links)
      (0...segments.size).to_a.combination(2).each do |i, j|
        next if links.values.any? { |edges| edges.include?(i) && edges.include?(j) }
        next unless proper_crossing?(segments[i], segments[j])

        raise ArgumentError,
              'REFUSED_SELF_INTERSECTION: two picked lines cross without meeting at ' \
              'an endpoint. Runs join end to end.'
      end
    end

    def proper_crossing?(p, q)
      d1 = orient(q[0], q[1], p[0])
      d2 = orient(q[0], q[1], p[1])
      d3 = orient(p[0], p[1], q[0])
      d4 = orient(p[0], p[1], q[1])
      (d1 * d2) < 0 && (d3 * d4) < 0
    end

    def orient(a, b, c)
      ((b[0] - a[0]) * (c[1] - a[1])) - ((b[1] - a[1]) * (c[0] - a[0]))
    end

    # Orders segments into a start-to-end chain (or accepts disjoint parallels
    # for a galley). Chain = list of segment indices with shared-node adjacency.
    def order_chain(_nodes, links)
      degree = Hash.new(0)
      links.each_pair { |node, segs| degree[node] = segs.uniq.length }
      terminals = degree.keys.select { |n| degree[n] == 1 }

      { 'terminals' => terminals, 'degree' => degree }
    end

    # =========================================================================
    # Runs, corners, normals (map 9.3.4 - 9.3.6)
    # =========================================================================

    def build_runs(segments, chain, nodes)
      chain['degree']

      # Corner angle check at every degree-2 node.
      node_segments = Hash.new { |h, k| h[k] = [] }
      segments.each_with_index do |seg, index|
        [seg[0], seg[1]].each do |point|
          node = nodes.index { |n| distance(n, point) <= EPSILON } ||
                 nodes.index { |n| distance(n, point) <= 1000 }
          node_segments[node] << [index, seg] unless node.nil?
        end
      end

      segments.each_with_index.map do |(a, b), index|
        {
          'id' => ('A'.ord + index).chr,
          'kind' => 'wall',
          'origin_mm' => a,
          'end_mm' => b,
          'direction' => unit([a, b]),
          'clear_length_mm' => distance(a, b).round(1),
          'source' => 'picked_edge'
        }
      end
    end

    # Map 9.3.5: a line has two sides, so the room side is resolved from the
    # graph centroid for a connected chain and left for confirmation otherwise.
    # Either way the result is INFERRED - the build gate demands confirmation.
    def resolve_normals(runs, nodes, findings)
      centroid = if nodes.length > 2
                   [nodes.inject(0.0) { |sum, n| sum + n[0] } / nodes.length.to_f,
                    nodes.inject(0.0) { |sum, n| sum + n[1] } / nodes.length.to_f]
                 end

      runs.each do |run|
        candidate = C.normal_for_direction(run['direction'])
        if centroid
          mid = [(run['origin_mm'][0] + run['end_mm'][0]) / 2.0,
                 (run['origin_mm'][1] + run['end_mm'][1]) / 2.0]
          to_centroid = [centroid[0] - mid[0], centroid[1] - mid[1]]
          # Room is where the centroid is; flip the run direction (not the
          # normal) if needed so the pairing stays right-handed.
          if dot(candidate, to_centroid) < 0
            run['origin_mm'], run['end_mm'] = run['end_mm'], run['origin_mm']
            run['direction'] = run['direction'].map(&:-@)
            candidate = C.normal_for_direction(run['direction'])
          end
          run['derivation'] = 'graph_centroid'
        else
          run['derivation'] = 'single_run_convention'
        end
        run['room_facing_normal'] = candidate
        run['room_facing_normal_status'] = 'inferred'
      end

      findings << { 'severity' => 'advisory', 'code' => 'NORMALS_INFERRED',
                    'message' => 'Confirm which side of the lines the room is on before building.' }
      runs
    end

    # Map 10.4 lookup. A terminal four-segment chain or one valid tee branch is
    # the picked representation of a U plus peninsula (G).
    def topology_label(runs, chain, _nodes, topology = {}, tolerances = nil)
      return 'g' if topology['label'] == 'g'

      corners = chain['degree'].values.count { |d| d >= 2 }
      case [runs.length, corners]
      when [1, 0] then 'linear'
      when [2, 0]
        unless parallel_runs?(runs, tolerances)
          raise ArgumentError,
                'REFUSED_GALLEY_NONPARALLEL: two disconnected picked runs must be parallel.'
        end
        direction = runs.first['direction']
        origin = runs.first['origin_mm']
        along = runs.last.values_at('origin_mm', 'end_mm').map do |point|
          dot([point[0] - origin[0], point[1] - origin[1]], direction)
        end
        if along.max <= 0 || along.min >= runs.first['clear_length_mm'].to_f
          raise ArgumentError, 'REFUSED_GALLEY_NO_OVERLAP: the picked runs have no opposing frontage.'
        end
        'galley'
      when [2, 1] then 'l'
      when [3, 2]
        back = runs[1]
        origin = back['origin_mm']
        normal = back['room_facing_normal']
        sides = [runs.first, runs.last].map do |arm|
          arm.values_at('origin_mm', 'end_mm').map do |point|
            dot([point[0] - origin[0], point[1] - origin[1]], normal)
          end.max_by(&:abs)
        end
        sides.first * sides.last > 0 ? 'u' : 'broken'
      else 'broken'
      end
    end

    def parallel_runs?(runs, tolerances = nil)
      return false unless runs.is_a?(Array) && runs.length == 2

      first = runs[0]['direction'] || [0, 0]
      second = runs[1]['direction'] || [0, 0]
      angle = Math.acos(clamp(dot(first, second).abs, -1.0, 1.0)) * 180.0 / Math::PI
      limit = if tolerances.is_a?(Hash)
                tolerances['parallel_tolerance_deg'].to_f
              else
                2.0
              end
      angle <= limit
    rescue StandardError => e
      KitchenCrafter.log_error('layout_pick_interpreter parallel check', e)
      false
    end

    def corner_records(segments, nodes, links, tol)
      corners = []
      findings = []
      square_limit = tol['corner_square_tolerance_deg']
      non_square_limit = tol['non_square_corner_limit_deg']

      links.each_pair do |node_id, segment_ids|
        ids = segment_ids.uniq
        next unless ids.length == 2

        node = nodes[node_id]
        rays = ids.map { |segment_id| ray_from_node(segments[segment_id], node) }
        angle = Math.acos(clamp(dot(rays[0], rays[1]), -1.0, 1.0)) * 180.0 / Math::PI
        deviation = (angle - 90.0).abs
        strategy = if deviation <= square_limit
                     'square'
                   elsif deviation <= non_square_limit
                     'scribe'
                   else
                     raise ArgumentError,
                           "REFUSED_CORNER_ANGLE: picked corner at #{node.map(&:round).inspect} " \
                           "measures #{angle.round(2)} degrees; the supported limit is " \
                           "90 +/- #{non_square_limit.round(2)} degrees."
                   end

        record = { 'node_mm' => node, 'run_ids' => ids.map { |id| run_id_for_index(id) },
                   'angle_deg' => angle.round(2), 'deviation_deg' => deviation.round(2),
                   'strategy' => strategy }
        corners << record
        if strategy == 'scribe'
          findings << { 'severity' => 'advisory', 'code' => 'NON_SQUARE_CORNER',
                        'angle_deg' => record['angle_deg'], 'deviation_deg' => record['deviation_deg'],
                        'node_mm' => node }
        end
      end

      [corners, findings]
    end

    def topology_metadata(segments, runs, nodes, links, corners, tees, tol)
      result = { 'label' => nil, 'corners' => corners }
      candidate = if tees.empty?
                    terminal_g_candidate(segments, runs, nodes, links, corners)
                  else
                    tee_g_candidate(segments, runs, nodes, links, corners, tees.first, tol)
                  end
      if candidate
        result.merge!(candidate)
      elsif !tees.empty?
        raise ArgumentError,
              'REFUSED_TEE: a picked line ends against the middle of another, but the ' \
              'remaining lines do not form a U-shaped peninsula graph.'
      end
      result
    end

    def terminal_g_candidate(segments, runs, nodes, links, corners)
      return nil unless runs.length == 4 && corners.length == 3

      path, node_path = segment_path(segments.length, nodes, links)
      return nil unless path && path.length == 4 && node_path.length == 5
      return nil unless same_turn_direction?(node_path, nodes)

      terminal_lengths = {
        path[0] => distance(segments[path[0]][0], segments[path[0]][1]),
        path[3] => distance(segments[path[3]][0], segments[path[3]][1])
      }
      peninsula_index, peninsula_length = terminal_lengths.min_by { |_index, length| length }
      # A terminal chain has no semantic marker saying which free end the user
      # intended as the peninsula. The old shortest-terminal guess silently
      # rebuilt a long, real peninsula as a wall arm. Auto-detect only when the
      # candidate is a unique shortest run; otherwise refuse and let the user
      # confirm the run explicitly in the persisted G recipe.
      other_lengths = runs.each_with_index.map { |run, index|
        [index, Float(run['clear_length_mm'])]
      }.reject { |index, _length| index == peninsula_index }
      unless other_lengths.all? { |_index, length| peninsula_length < (length - EPSILON) }
        raise ArgumentError,
              'REFUSED_TERMINAL_G_AMBIGUOUS: a terminal G needs one uniquely shortest ' \
              'run to identify the peninsula; confirm the peninsula explicitly.'
      end
      parent_index = peninsula_index == path[0] ? path[1] : path[2]
      attachment_node = peninsula_index == path[0] ? node_path[1] : node_path[3]

      { 'label' => 'g', 'peninsula_run_id' => run_id_for_index(peninsula_index),
        'parent_run_id' => run_id_for_index(parent_index),
        'peninsula_join_type' => 'peninsula_terminal',
        'parent_end' => endpoint_label(runs[parent_index], nodes[attachment_node]),
        'peninsula_end' => endpoint_label(runs[peninsula_index], nodes[attachment_node]) }
    end

    def tee_g_candidate(segments, runs, nodes, links, corners, tee, tol)
      return nil unless runs.length == 4

      wall_indices = (0...runs.length).to_a - [tee['branch_index']]
      return nil unless corners.length == 2

      path, node_path = segment_path(segments.length, nodes, links, wall_indices)
      return nil unless path && path.length == 3 && node_path.length == 4
      return nil unless same_turn_direction?(node_path, nodes)
      return nil unless [path[0], path[2]].include?(tee['parent_index'])

      branch = unit(segments[tee['branch_index']])
      parent = unit(segments[tee['parent_index']])
      angle = Math.acos(clamp(dot(branch, parent).abs, -1.0, 1.0)) * 180.0 / Math::PI
      if (angle - 90.0).abs > tol['corner_square_tolerance_deg']
        raise ArgumentError,
              "REFUSED_TEE_ANGLE: peninsula tee measures #{angle.round(2)} degrees to " \
              'the wall; the current G builder requires a square tee.'
      end

      { 'label' => 'g', 'peninsula_run_id' => run_id_for_index(tee['branch_index']),
        'parent_run_id' => run_id_for_index(tee['parent_index']),
        'peninsula_join_type' => 'peninsula_tee',
        'parent_end' => 'middle',
        'peninsula_end' => endpoint_label(runs[tee['branch_index']], tee['point']),
        'attachment_mm' => tee['offset_mm'] }
    end

    def segment_path(segment_count, nodes, links, allowed = nil)
      allowed_ids = allowed || (0...segment_count).to_a
      segment_nodes = Hash.new { |h, k| h[k] = [] }
      node_degree = Hash.new(0)
      links.each_pair do |node_id, segment_ids|
        ids = segment_ids.uniq & allowed_ids
        next if ids.empty?

        node_degree[node_id] = ids.length
        ids.each { |segment_id| segment_nodes[segment_id] << node_id }
      end

      start_segment = allowed_ids.detect do |segment_id|
        segment_nodes[segment_id].any? { |node_id| node_degree[node_id] == 1 }
      end
      return [nil, nil] if start_segment.nil?

      start_node = segment_nodes[start_segment].detect { |node_id| node_degree[node_id] == 1 }
      path = []
      node_path = [start_node]
      current_segment = start_segment
      current_node = start_node

      loop do
        path << current_segment
        next_node = segment_nodes[current_segment].detect { |node_id| node_id != current_node }
        return [nil, nil] if next_node.nil?

        node_path << next_node
        next_segment = links[next_node].uniq.map(&:to_i).detect do |segment_id|
          allowed_ids.include?(segment_id) && segment_id != current_segment
        end
        break if next_segment.nil?

        current_node = next_node
        current_segment = next_segment
        return [nil, nil] if path.include?(current_segment)
      end

      return [nil, nil] unless path.sort == allowed_ids.sort

      [path, node_path]
    end

    def same_turn_direction?(node_path, nodes)
      signs = node_path.each_cons(3).map do |a_id, b_id, c_id|
        a = nodes[a_id]
        b = nodes[b_id]
        c = nodes[c_id]
        incoming = [b[0] - a[0], b[1] - a[1]]
        outgoing = [c[0] - b[0], c[1] - b[1]]
        cross = (incoming[0] * outgoing[1]) - (incoming[1] * outgoing[0])
        cross <=> 0.0
      end
      signs.length > 0 && signs.all? { |sign| sign != 0 && sign == signs.first }
    end

    def endpoint_label(run, point)
      distance(run['origin_mm'], point) <= distance(run['end_mm'], point) ? 'start' : 'end'
    end

    def ray_from_node(segment, node)
      # weld_graph deliberately represents a node by the first endpoint that
      # falls within the weld tolerance.  The node therefore need not be
      # exactly coincident with either endpoint; choose the farther endpoint
      # instead of using the much smaller numeric EPSILON as the match test.
      other = distance(segment[0], node) <= distance(segment[1], node) ?
              segment[1] : segment[0]
      unit([node, other])
    end

    def run_id_for_index(index)
      ('A'.ord + index).chr
    end

    def clamp(value, minimum, maximum)
      [[value, minimum].max, maximum].min
    end

    # =========================================================================
    # Vector helpers
    # =========================================================================

    def distance(a, b)
      Math.hypot(b[0] - a[0], b[1] - a[1])
    end

    def sub(a, b)
      [a[0] - b[0], a[1] - b[1]]
    end

    def dot(a, b)
      (a[0] * b[0]) + (a[1] * b[1])
    end

    def unit(segment)
      a, b = segment
      len = distance(a, b)
      raise ArgumentError, 'REFUSED_DEGENERATE: a picked segment has zero length.' if len < EPSILON

      [(b[0] - a[0]) / len, (b[1] - a[1]) / len]
    end

    def lateral_offset(segment, point)
      u = unit(segment)
      d = sub(point, segment[0])
      ((u[0] * d[1]) - (u[1] * d[0])).abs
    end
  end
end

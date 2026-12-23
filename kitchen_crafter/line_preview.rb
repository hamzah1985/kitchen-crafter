# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter — SketchUp Extension.

require 'sketchup'

module KitchenCrafter
  # Viewport-first preview for the selected-line workflow. This deliberately
  # draws an overlay instead of building a temporary SketchUp definition: the
  # preview cannot leak into OpenCutList, the undo stack, or the user's model.
  module LinePreview
    extend self

    TOOLBAR_NAME = 'Kitchen Crafter'.freeze
    COMMAND_NAME = 'Preview Selected Lines'.freeze
    DEFAULT_STYLE = 'scandi'.freeze
    DEFAULT_BASE_STORAGE_FRONT = 'drawers'.freeze
    BASE_STORAGE_FRONTS = %w[drawers doors drawer_door].freeze
    EPSILON_MM = 0.001
    DEFAULT_BASE_DEPTH_MM = 619.0
    DEFAULT_WORKTOP_OVERHANG_MM = 20.0
    DEFAULT_OPACITY = 1.0
    GENERATION_TIMER_DELAY_SECONDS = 0.20
    DEFAULT_LAYERS = {
      base: true, wall: true, worktops: true, fixtures: true
    }.freeze

    # Alpha is intentional. SketchUp's viewport overlay honours the alpha byte
    # on Sketchup::Color, which gives the same drafting-ghost read as Roofing
    # Studio while leaving the selected source lines visible underneath.
    GHOST_FILL = [52, 145, 214, 38].freeze
    GHOST_FRONT = [247, 201, 83, 66].freeze
    GHOST_EDGE = [22, 105, 165, 190].freeze
    WORKTOP_FILL = [216, 164, 69, 58].freeze
    WORKTOP_EDGE = [157, 101, 30, 205].freeze
    SINK_FILL = [83, 173, 196, 135].freeze
    SINK_EDGE = [23, 104, 128, 235].freeze
    COOKTOP_FILL = [43, 48, 55, 155].freeze
    COOKTOP_EDGE = [19, 23, 28, 240].freeze
    # Fixed appliances are still a lightweight overlay, not Builder geometry.
    # Their darker face and pale detail lines make an oven, dishwasher, fridge,
    # washer, or hood readable through the transparent cabinet envelope.
    APPLIANCE_FILL = [61, 67, 73, 178].freeze
    APPLIANCE_EDGE = [26, 31, 36, 245].freeze
    APPLIANCE_DETAIL = [220, 226, 229, 225].freeze
    CORNER_CLOSURE_FILL = [52, 145, 214, 30].freeze
    CORNER_CLOSURE_FRONT = [247, 201, 83, 48].freeze
    GENERATION_OVERLAY_FILL = [28, 32, 38, 232].freeze
    GENERATION_OVERLAY_ACCENT = [255, 183, 42, 255].freeze
    GENERATION_OVERLAY_TITLE = [248, 250, 252].freeze
    GENERATION_OVERLAY_SUBTITLE = [207, 214, 221].freeze
    DEFAULT_PREVIEW_COOKTOP_MODEL = 'generic_hob_600'.freeze
    ORIENTATION_NOTICE_SECONDS = 1.8
    ORIENTATION_VARIANTS = [false, true].freeze
    PREFERENCES_SECTION = 'KitchenCrafter'.freeze
    PREFERRED_STYLE_KEY = 'native_kitchen_style'.freeze
    PREFERRED_BASE_STORAGE_FRONT_KEY = 'native_base_storage_front'.freeze
    PREFERRED_HIDE_INTERIOR_KEY = 'native_hide_interior'.freeze
    DEFAULT_HIDE_INTERIOR = true
    SELECTED_LINE = [255, 183, 42, 255].freeze
    HOVER_LINE = [35, 203, 222, 255].freeze
    KEY_LEFT = defined?(VK_LEFT) ? VK_LEFT : 37
    KEY_UP = defined?(VK_UP) ? VK_UP : 38
    KEY_RIGHT = defined?(VK_RIGHT) ? VK_RIGHT : 39
    KEY_DOWN = defined?(VK_DOWN) ? VK_DOWN : 40
    KEY_RETURN = defined?(VK_RETURN) ? VK_RETURN : 13
    # SketchUp's camera tools temporarily take over the active Tool when the
    # user presses O or uses the middle mouse button. Keep the list local so
    # line_preview.rb remains loadable before main.rb defines its placement
    # constants, while still matching Main::CAMERA_TOOL_IDS at runtime.
    CAMERA_TOOL_IDS = [10508, 10509, 10520, 10523, 10525, 10526].freeze
    PREVIEW_OVERLAY_ID = 'kitchen_crafter.line_preview'.freeze
    PREVIEW_OVERLAY_NAME = 'Kitchen Crafter Line Preview'.freeze
    PREVIEW_OVERLAY_DESCRIPTION =
      'Non-model kitchen layout preview for selected SketchUp lines.'.freeze

    # Pure recipe-to-envelope projection. It shares the planner's run/module
    # records but never calls Builder, so a line preview remains a visual aid,
    # not a manufacturing realization.
    module RecipeProjection
      module_function

      def build(recipe)
        recipe = recipe.is_a?(Hash) ? recipe : {}
        dims = resolved_dimensions(recipe)
        modules = {}
        Array(recipe['modules']).each do |entry|
          next unless entry.is_a?(Hash)

          modules[entry['id'].to_s] = entry
        end

        result = { cabinets: [], surfaces: [], fixtures: [],
                   corner_closures: [], runs: [],
                   floor_elevation_mm: floor_elevation(recipe) }
        Array(recipe['runs']).each do |run|
          next unless run.is_a?(Hash)

          result[:runs] << run_summary(run)
          levels = run['levels'].is_a?(Hash) ? run['levels'] : {}
          add_base_level(result, recipe, run, levels['base'], modules, dims)
          add_wall_level(result, recipe, run, levels['wall'], modules, dims)
          add_worktops(result, recipe, run, levels['base'], modules, dims)
        end
        add_corner_surfaces(result, recipe, modules, dims)
        add_corner_closures(result, recipe, modules, dims)
        result
      end

      # Projection geometry stays layout-root-local (floor at Z = 0), exactly
      # like the built definition; the picked lines' elevation is applied when
      # drawing, as the built instance's transformation applies it.
      def floor_elevation(recipe)
        room = recipe['room_input']
        return 0.0 unless room.is_a?(Hash)

        number(room['floor_elevation_mm'], 0.0)
      end

      def resolved_dimensions(recipe)
        settings = recipe['build_settings']
        settings = {} unless settings.is_a?(Hash)
        dims = settings['resolved_dimensions']
        dims.is_a?(Hash) ? dims : {}
      end

      def run_summary(run)
        { id: run['id'].to_s, origin: point(run['origin_mm']),
          direction: unit(run['direction'], [1.0, 0.0]),
          normal: room_normal(run) }
      end

      def add_base_level(result, recipe, run, level, modules, dims)
        return unless level.is_a?(Hash)

        cursor = takeoff_at_start(recipe, run, 'base')
        ids = Array(level['module_ids_start_to_end'])
        ids.each do |module_id|
          entry = modules[module_id.to_s]
          next unless entry.is_a?(Hash)

          add_cabinet(result, recipe, run, entry, cursor, 0.0, modules, dims)
          cursor += number(entry['width_mm'], 0.0)
        end
      end

      def add_wall_level(result, recipe, run, level, modules, dims)
        return unless level.is_a?(Hash)

        ids = Array(level['module_ids_start_to_end'])
        entries = ids.map { |module_id| modules[module_id.to_s] }
        index = 0
        spans = Array(level['spans_mm'])
        spans = [[0.0, number(run['clear_length_mm'], 0.0)]] if
          spans.empty? && !entries.empty?

        spans.each do |span|
          next unless span.is_a?(Array) && span.length >= 2

          cursor = number(span[0], 0.0)
          finish = number(span[1], cursor)
          while index < entries.length && cursor < finish - EPSILON_MM
            entry = entries[index]
            index += 1
            next unless entry.is_a?(Hash)

            add_cabinet(result, recipe, run, entry, cursor,
                        wall_elevation(entry, level, dims), modules, dims)
            cursor += number(entry['width_mm'], 0.0)
          end
        end
      end

      def add_cabinet(result, recipe, run, entry, cursor, elevation, _modules, dims)
        return if open_gap?(entry)

        width = number(entry['width_mm'], 0.0)
        height = number(entry['height_mm'], 0.0)
        depth = number(entry['depth_mm'], 0.0)
        return if width <= EPSILON_MM || height <= EPSILON_MM || depth <= EPSILON_MM

        placement = cabinet_placement(recipe, run, entry, cursor, dims,
                                        width, depth)
        width = placement[:width]
        depth = placement[:depth]
        rows = preview_rows(entry)
        plinth_height = preview_plinth_height(entry, dims, height, rows)

        result[:cabinets] << {
          id: entry['id'].to_s,
          run_id: run['id'].to_s,
          level: entry['level'].to_s,
          kind: entry['kind'].to_s,
          front: entry['front'].to_s,
          drawers: entry['drawers'].to_i,
          drawer_profile: entry['drawer_profile'].to_s,
          rows: rows,
          height_mm: height,
          plinth_height_mm: plinth_height,
          box: box(placement[:origin], placement[:direction], placement[:away],
                   width, depth, elevation, height)
        }
        add_fixture(result, recipe, entry, placement, elevation, height, dims)
      end

      def preview_rows(entry)
        Array(entry['rows']).each_with_object([]) do |row, result|
          next unless row.is_a?(Hash)

          normalized = {
            type: (row['type'] || row[:type]).to_s,
            height: number(row['height'] || row[:height], 0.0)
          }
          shelves = row.key?('shelves') ? row['shelves'] : row[:shelves]
          normalized[:shelves] = shelves unless shelves.nil?
          style = row['style'] || row[:style]
          normalized[:style] = style.to_s unless style.nil? || style.to_s.empty?
          result << normalized
        end
      end

      def preview_plinth_height(entry, dims, height, rows)
        return 0.0 if entry['level'].to_s == 'wall'

        configured = number(dims['plinth_height_mm'], 0.0)
        return configured if rows.empty?

        row_total = rows.inject(0.0) { |sum, row| sum + number(row[:height], 0.0) }
        inferred = height - row_total
        inferred >= -EPSILON_MM ? [inferred, 0.0].max : configured
      end

      # Match the realization transforms for the product families whose
      # footprint is not an ordinary width-by-depth run rectangle. This is the
      # critical difference between a useful preview and a row of loose boxes:
      # the structural corner occupies the same fitted square/return that the
      # generated LayoutBuilder instance will occupy.
      def cabinet_placement(recipe, run, entry, cursor, dims, width, depth)
        level = entry['level'].to_s
        kind = entry['kind'].to_s
        spot = nil
        if defined?(LayoutBuilder)
          if level == 'base' && %w[corner blind_corner].include?(kind)
            spot = LayoutBuilder.corner_unit_placement(entry, cursor, run, recipe, dims)
          elsif level == 'wall' && kind == 'blind_corner'
            spot = LayoutBuilder.wall_blind_corner_unit_placement(entry, cursor, run, dims)
          elsif level == 'wall' && kind == 'corner'
            spot = LayoutBuilder.wall_corner_unit_placement(entry, cursor, run, recipe, dims)
          end
        end

        unless spot.nil?
          return {
            origin: point(spot[:point]),
            direction: unit(spot[:x_axis], [1.0, 0.0]),
            away: unit(spot[:y_axis], [0.0, 1.0]),
            width: number(spot[:side] || spot[:width], width),
            depth: number(spot[:envelope_depth] || spot[:depth] || spot[:side], depth)
          }
        end

        base_depth = base_depth_for(run, dims)
        depth_offset = level == 'wall' ? base_depth - depth : 0.0
        direction = unit(run['direction'], [1.0, 0.0])
        away = away_vector(room_normal(run))
        origin = add(run_origin(run), scale(direction, cursor))
        origin = add(origin, scale(away, depth_offset))
        { origin: origin, direction: direction, away: away,
          width: width, depth: depth }
      end

      def add_worktops(result, recipe, run, level, modules, dims)
        return unless level.is_a?(Hash)

        ids = Array(level['module_ids_start_to_end'])
        cursor = takeoff_at_start(recipe, run, 'base')
        base_depth = base_depth_for(run, dims)
        base_height = number(dims['base_height_mm'], 880.0)
        thickness = number(dims['worktop_thickness_mm'], 20.0)
        overhang = worktop_overhang
        seamless = recipe['build_settings'].is_a?(Hash) &&
                   legacy_boolean(
                     recipe['build_settings']['seamless_worktop'], false
                   )
        intervals = []
        open_interval = nil

        ids.each do |module_id|
          entry = modules[module_id.to_s]
          next unless entry.is_a?(Hash)

          width = number(entry['width_mm'], 0.0)
          if worktop_break_entry?(entry, seamless)
            intervals << open_interval unless open_interval.nil?
            open_interval = nil
            cursor += width
            next
          end

          is_tall = entry['level'].to_s == 'tall' || entry['kind'].to_s == 'tall'
          is_open = open_gap?(entry)
          if is_tall
            intervals << open_interval unless open_interval.nil?
            open_interval = nil
          elsif seamless
            open_interval ||= [cursor, cursor]
            open_interval[1] = cursor + width
          elsif !is_open
            intervals << [cursor, cursor + width]
          end
          cursor += width
        end
        intervals << open_interval unless open_interval.nil?

        direction = unit(run['direction'], [1.0, 0.0])
        away = away_vector(room_normal(run))
        origin = run_origin(run)
        intervals.each do |interval|
          raw_start_mm = number(interval[0], 0.0)
          raw_finish_mm = number(interval[1], raw_start_mm)
          if seamless && defined?(LayoutBuilder)
            adjusted = LayoutBuilder.seamless_corner_span(
              recipe, run, dims, raw_start_mm, raw_finish_mm
            )
            start_mm = number(adjusted[0], raw_start_mm)
            finish_mm = number(adjusted[1], raw_finish_mm)
          else
            start_mm = raw_start_mm
            finish_mm = raw_finish_mm
          end
          width = finish_mm - start_mm
          next if width <= EPSILON_MM

          point = add(origin, scale(direction, start_mm))
          point = add(point, scale(away, -overhang))
          result[:surfaces] << {
            run_id: run['id'].to_s,
            box: box(point, direction, away, width, base_depth + overhang,
                     base_height, thickness),
            kind: 'worktop'
          }
        end
      end

      def add_corner_surfaces(result, recipe, modules, dims)
        return unless defined?(LayoutBuilder)

        runs = {}
        Array(recipe['runs']).each { |run| runs[run['id'].to_s] = run }
        height = number(dims['base_height_mm'], 880.0)
        thickness = number(dims['worktop_thickness_mm'], 20.0)
        Array(recipe['joins']).each do |join|
          next unless join.is_a?(Hash) && join['type'].to_s == 'inside_corner'

          levels = join['levels'].is_a?(Hash) ? join['levels'] : {}
          base = levels['base']
          next unless base.is_a?(Hash)

          spot = LayoutBuilder.corner_worktop_patch(
            recipe, join, base, runs, modules, dims
          )
          unless spot.nil?
            result[:surfaces] << {
              run_id: Array(join['run_ids']).join('+'), kind: 'corner_worktop',
              box: box(point(spot[:point]), unit(spot[:x_axis], [1.0, 0.0]),
                       unit(spot[:y_axis], [0.0, 1.0]),
                       number(spot[:width], 0.0), number(spot[:depth], 0.0),
                       height, thickness)
            }
          end
          add_blind_corner_bridge(result, recipe, join, base, runs, dims,
                                  height, thickness)
        end
      rescue ArgumentError, TypeError => e
        KitchenCrafter.log_error('line_preview corner surfaces', e)
      end

      def add_blind_corner_bridge(result, recipe, join, base, runs, dims,
                                  height, thickness)
        return if seamless_worktop?(recipe)

        run_ids = Array(join['run_ids']).map(&:to_s)
        owner = (base['owner_run_id'] || run_ids.first).to_s
        neighbor_id = run_ids.detect { |id| id != owner }
        neighbor = runs[neighbor_id]
        return if neighbor.nil?

        connection = LayoutBuilder.blind_corner_worktop_connection(join, neighbor, dims)
        return if connection.nil?

        bridge_width = number(
          LayoutBuilder.corner_worktop_bridge_width(recipe, dims, connection), 0.0
        )
        return if bridge_width <= EPSILON_MM

        start_mm = if connection[:endpoint].to_s == 'start'
                     number(connection[:takeoff_mm], 0.0) - bridge_width
                   else
                     number(neighbor['clear_length_mm'], 0.0) -
                       number(connection[:takeoff_mm], 0.0)
                   end
        direction = unit(neighbor['direction'], [1.0, 0.0])
        away = away_vector(room_normal(neighbor))
        overhang = worktop_overhang
        front_thickness = number(dims['front_thickness_mm'], 19.0)
        frame_depth = base_depth_for(neighbor, dims) - front_thickness
        return if frame_depth <= EPSILON_MM

        origin = add(run_origin(neighbor), scale(direction, start_mm))
        origin = add(origin, scale(away, -overhang))
        result[:surfaces] << {
          run_id: neighbor_id, kind: 'corner_worktop_bridge',
          box: box(origin, direction, away, bridge_width,
                   frame_depth + front_thickness + overhang, height, thickness)
        }
      end

      # The planner intentionally reserves a small clearance between a blind
      # corner assembly and the perpendicular run so doors cannot collide. The
      # detailed builder closes that reservation with the corner return/cover;
      # the native overlay needs a visual closure too or the room reads as a
      # disconnected row of boxes. This is preview-only envelope geometry and
      # stays inside the selected run's boundary.
      def add_corner_closures(result, recipe, modules, dims)
        runs = {}
        Array(recipe['runs']).each { |run| runs[run['id'].to_s] = run }
        Array(recipe['joins']).each do |join|
          next unless join.is_a?(Hash) && join['type'].to_s == 'inside_corner'

          levels = join['levels'].is_a?(Hash) ? join['levels'] : {}
          run_ids = Array(join['run_ids']).map(&:to_s)
          next if run_ids.length < 2

          %w[base wall].each do |level|
            body = levels[level]
            next unless body.is_a?(Hash) && body['solution'].to_s == 'blind_corner'

            owner = (body['owner_run_id'] || run_ids.first).to_s
            neighbor_id = run_ids.detect { |id| id != owner }
            neighbor = runs[neighbor_id]
            next if neighbor.nil?

            takeoffs = body['takeoff_mm'].is_a?(Hash) ? body['takeoff_mm'] : {}
            takeoff = number(value_at(takeoffs, neighbor_id), 0.0)
            next if takeoff <= EPSILON_MM

            band = neighbor['levels'].is_a?(Hash) ? neighbor['levels'][level] : nil
            band = {} unless band.is_a?(Hash)
            depth = level == 'wall' ?
              number(value_at(band, 'cabinet_depth_mm'),
                    number(dims['wall_cabinet_depth_mm'], 389.0)) :
              base_depth_for(neighbor, dims)
            explicit = value_at(body, 'corner_clearance_mm')
            clearance = number(explicit, takeoff - depth)
            next if clearance <= EPSILON_MM

            length = number(neighbor['clear_length_mm'], 0.0)
            endpoint = value_at(join['run_ends'], neighbor_id).to_s
            start_mm = endpoint == 'start' ? takeoff - clearance : length - takeoff
            start_mm = [[start_mm, 0.0].max, length].min
            finish_mm = [[start_mm + clearance, 0.0].max, length].min
            width = finish_mm - start_mm
            next if width <= EPSILON_MM

            direction = unit(neighbor['direction'], [1.0, 0.0])
            away = away_vector(room_normal(neighbor))
            origin = add(run_origin(neighbor), scale(direction, start_mm))
            if level == 'wall'
              depth_offset = base_depth_for(neighbor, dims) - depth
              origin = add(origin, scale(away, depth_offset))
            end

            module_id = value_at(band, 'module_id').to_s
            module_entry = modules[module_id]
            height = level == 'wall' ?
              number(module_entry && module_entry['height_mm'],
                    number(dims['wall_cabinet_height_mm'], 800.0)) :
              number(dims['base_height_mm'], 880.0)
            elevation = level == 'wall' ?
              number(value_at(band, 'mount_height_mm'), 1480.0) : 0.0
            result[:corner_closures] << {
              id: "#{join['id']}:#{level}", run_id: neighbor_id,
              level: level, kind: 'corner_closure',
              box: box(origin, direction, away, width, depth,
                       elevation, height)
            }
          end
        end
      rescue ArgumentError, TypeError => e
        KitchenCrafter.log_error('line_preview corner closures', e)
      end

      def worktop_break_entry?(entry, seamless)
        kind = entry['kind'].to_s
        front = entry['front'].to_s
        return true if kind == 'corner'
        return true if !seamless && kind == 'blind_corner'

        %w[
          freestanding_cooker_600 freestanding_fridge_836
          freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595 freestanding_washing_machine_600
        ].include?(front)
      end

      def add_fixture(result, recipe, entry, placement, elevation, height, dims)
        if entry['level'].to_s == 'base'
          worktop_z = elevation + height +
                      number(dims['worktop_thickness_mm'], 20.0) + 1.0
          if entry['kind'].to_s == 'sink'
            add_sink_fixture(result, recipe, entry, placement, worktop_z, dims)
          end
          cooktop_model = cooktop_preview_model(entry)
          add_cooktop_fixture(result, entry, placement, worktop_z, cooktop_model) unless
            cooktop_model.nil?
        end
        add_appliance_fixture(result, entry, placement, elevation, height, dims)
      end

      # Older recommendations may predate the attached-hob recipe field. Keep
      # their native preview complete as well, while respecting an explicit
      # nil/removed cooktop and never adding a second surface to a freestanding
      # cooker.
      def cooktop_preview_model(entry)
        if entry.key?('cooktop_model') || entry.key?(:cooktop_model)
          return entry['cooktop_model'] || entry[:cooktop_model]
        end
        return nil unless entry['level'].to_s == 'base'
        return nil unless entry['kind'].to_s == 'oven'
        return nil if entry['front'].to_s == 'freestanding_cooker_600'

        { 'id' => DEFAULT_PREVIEW_COOKTOP_MODEL, 'version' => 1 }
      end

      def add_sink_fixture(result, recipe, entry, placement, z, dims)
        front_thickness = number(dims['front_thickness_mm'], 19.0)
        frame_depth = number(entry['depth_mm'], placement[:depth]) - front_thickness
        model = if defined?(LayoutBuilder)
                  LayoutBuilder.sink_model_for(entry, recipe)
                elsif entry['fixture_model'].is_a?(Hash)
                  entry['fixture_model']['id']
                end
        options = recipe_builder_options(recipe)
        options[:front_thickness] = front_thickness
        options[:countertop_thickness] = number(dims['worktop_thickness_mm'], 20.0)
        profiles = Builder.fitted_sink_cutout_profiles(
          placement[:width], frame_depth, model, options
        )
        bowl = profiles[0]
        return unless bowl.is_a?(Hash)

        polygon = plane_rectangle(placement, bowl, z)
        lines = polygon_edges(polygon)
        bowl_outlines = []
        if model.to_s.include?('double')
          double_layout = Builder.quartz_double_sink_layout(
            placement[:width], frame_depth
          ) if Builder.respond_to?(:quartz_double_sink_layout)
          if double_layout
            bowl_radius = if Builder.const_defined?(:QUARTZ_DOUBLE_BOWL_CORNER_RADIUS)
                            Builder::QUARTZ_DOUBLE_BOWL_CORNER_RADIUS
                          else
                            36.0
                          end
            double_layout['bowls'].each do |double_bowl|
              # LayoutBuilder's placement is already the cabinet origin; the
              # layout bowl coordinates are cabinet-local (the same coordinates
              # returned by cabinet_sink_cutout_profiles), so do not subtract
              # the sink fixture envelope a second time here.
              x = number(double_bowl['x'], 0.0)
              y = number(double_bowl['y'], 0.0)
              width = number(double_bowl['width'], 0.0)
              depth = number(double_bowl['depth'], 0.0)
              points = if Builder.respond_to?(:sink_rounded_rect_loop)
                         Builder.sink_rounded_rect_loop(
                           x + width / 2.0, y + depth / 2.0,
                           width / 2.0, depth / 2.0, bowl_radius, 24
                         )
                       end
              next if points.nil? || points.length < 4

              outline = polygon_edges(
                points.map { |px, py| local_point(placement, px, py, z + 1.0) }
              )
              bowl_outlines << outline
              lines.concat(outline)
              lines.concat(circle_lines(
                placement, x + width / 2.0, y + depth / 2.0,
                [[width, depth].min * 0.075, 22.0].max, z + 2.0, 16
              ))
            end
          else
            x = number(bowl['x'], 0.0) + (number(bowl['width'], 0.0) / 2.0)
            y0 = number(bowl['y'], 0.0)
            y1 = y0 + number(bowl['depth'], 0.0)
            lines << local_point(placement, x, y0, z + 1.0)
            lines << local_point(placement, x, y1, z + 1.0)
          end
        end

        faucet = profiles[1]
        if faucet.is_a?(Hash)
          fx = number(faucet['x'], 0.0) + (number(faucet['width'], 0.0) / 2.0)
          fy = number(faucet['y'], 0.0) + (number(faucet['depth'], 0.0) / 2.0)
          stem_bottom = local_point(placement, fx, fy, z)
          stem_top = local_point(placement, fx, fy, z + 145.0)
          spout = local_point(placement, fx, fy - 105.0, z + 145.0)
          lines.concat([stem_bottom, stem_top, stem_top, spout])
        end
        result[:fixtures] << {
          kind: 'sink', polygon: polygon, lines: lines,
          bowl_outlines: bowl_outlines
        }
      rescue ArgumentError, TypeError => e
        KitchenCrafter.log_error("line_preview sink #{entry['id']}", e)
      end

      def add_cooktop_fixture(result, entry, placement, z, model = nil)
        model = entry['cooktop_model'] if model.nil?
        product = Builder.cooktop_product_for_model(model)
        return if product.nil?

        width = number(product[:width], 0.0)
        depth = number(product[:depth], 0.0)
        x = (placement[:width] - width) / 2.0
        y = (-worktop_overhang + placement[:depth] - depth) / 2.0
        profile = { 'x' => x, 'y' => y, 'width' => width, 'depth' => depth }
        polygon = plane_rectangle(placement, profile, z + 1.0)
        lines = polygon_edges(polygon)
        radius = [[width, depth].min * 0.13, 55.0].max
        [[x + (width * 0.28), y + (depth * 0.30)],
         [x + (width * 0.72), y + (depth * 0.30)],
         [x + (width * 0.28), y + (depth * 0.70)],
         [x + (width * 0.72), y + (depth * 0.70)]].each do |center|
          lines.concat(circle_lines(placement, center[0], center[1], radius, z + 2.0))
        end
        result[:fixtures] << { kind: 'cooktop', polygon: polygon, lines: lines }
      rescue ArgumentError, TypeError => e
        KitchenCrafter.log_error("line_preview cooktop #{entry['id']}", e)
      end

      # The detailed viewer builds fixed appliances inside their host modules,
      # but the native preview intentionally has no temporary SketchUp
      # geometry. Project the recognizable front of every appliance onto the
      # same host placement so the lightweight view still communicates the
      # complete kitchen: oven, microwave, refrigeration, dishwasher, laundry
      # and hood as well as the sink and cooktop.
      def appliance_preview_kind(entry)
        kind = entry['kind'].to_s
        front = entry['front'].to_s
        return 'oven' if kind == 'oven' ||
          %w[oven_housing oven_micro freestanding_cooker_600
             built_in_combi_microwave_595].include?(front)
        return 'refrigeration' if kind == 'refrigeration' ||
          %w[fridge_freezer under_counter_fridge
             integrated_fridge_freezer_540 integrated_fridge_freezer_1200
             freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595]
            .include?(front)
        return 'dishwasher' if kind == 'dishwasher' ||
          front == 'built_in_dishwasher_598'
        return 'laundry' if kind == 'laundry' ||
          front == 'freestanding_washing_machine_600'
        return 'hood' if kind == 'hood' ||
          %w[wall_mounted_hood_598 integrated_hood_600
             hood_wall_low hood_wall_high].include?(front) ||
          entry['hood_model'].is_a?(Hash)

        nil
      end

      def add_appliance_fixture(result, entry, placement, elevation, height, dims)
        kind = appliance_preview_kind(entry)
        return if kind.nil?

        case kind
        when 'oven'
          add_oven_preview_fixture(result, entry, placement, elevation, height)
        when 'refrigeration'
          add_refrigeration_preview_fixture(
            result, entry, placement, elevation, height, dims
          )
        when 'dishwasher'
          add_dishwasher_preview_fixture(
            result, entry, placement, elevation, height
          )
        when 'laundry'
          add_laundry_preview_fixture(result, entry, placement, elevation, height)
        when 'hood'
          add_hood_preview_fixture(result, entry, placement, elevation, height, dims)
        end
      rescue ArgumentError, TypeError => e
        KitchenCrafter.log_error("line_preview #{kind} #{entry['id']}", e)
      end

      def add_oven_preview_fixture(result, entry, placement, elevation, height)
        front = entry['front'].to_s
        if front == 'freestanding_cooker_600'
          add_appliance_face(
            result, entry, placement, elevation, height,
            appliance_constant('FREESTANDING_COOKER_600_WIDTH', 600.0),
            appliance_constant('FREESTANDING_COOKER_600_BODY_HEIGHT', 900.0),
            'cooker', elevation
          )
          return
        end

        if front == 'built_in_combi_microwave_595'
          add_appliance_face(
            result, entry, placement, elevation, height,
            appliance_constant('COMBI_MICROWAVE_595_WIDTH', 595.0),
            appliance_constant('COMBI_MICROWAVE_595_HEIGHT', 455.0),
            'microwave', elevation
          )
          return
        end

        combi = if defined?(Builder) &&
                   Builder.respond_to?(:built_in_combi_microwave_595_host_model?)
                  Builder.built_in_combi_microwave_595_host_model?(
                    entry['appliance_model']
                  )
                else
                  false
                end
        frame_t = appliance_frame_thickness
        face_w = appliance_constant('APPL_TRIM_W', 595.0)
        oven_h = combi ? appliance_constant('COMBI_MICROWAVE_595_HEIGHT', 455.0) :
          appliance_constant('APPL_OVEN_TRIM_H', 595.0)
        plinth = appliance_constant('LEG_H', 80.0)
        drawer_zone = if front == 'oven_micro' || tall_appliance?(entry, height)
                        appliance_constant('APPL_DRW_ZONE', 600.0)
                      elsif combi
                        [height.to_f - oven_h - frame_t, 0.0].max
                      else
                        appliance_constant('BASE_OVEN_DRAWER_H', 200.0)
                      end
        cavity_z = elevation.to_f + plinth + drawer_zone
        cavity_top = elevation.to_f + height.to_f

        if front == 'oven_micro'
          add_appliance_cavity_face(
            result, entry, placement, elevation, height, cavity_z,
            face_w, appliance_constant('APPL_OVEN_TRIM_H', 595.0),
            appliance_constant('OVEN_CAV_H', 599.0), 'oven'
          )
          first_height = appliance_constant('OVEN_CAV_H', 599.0)
          add_appliance_cavity_face(
            result, entry, placement, elevation, height,
            cavity_z + first_height, face_w,
            appliance_constant('APPL_MICRO_TRIM_H', 394.0),
            appliance_constant('MICRO_CAV_H', 398.0), 'microwave'
          )
        else
          cavity_height = cavity_top - cavity_z - frame_t
          face_z = cavity_z + (cavity_height - oven_h) / 2.0
          add_appliance_face(
            result, entry, placement, face_z, height,
            face_w, oven_h, combi ? 'microwave' : 'oven', elevation
          )
        end
      end

      def add_appliance_cavity_face(result, entry, placement, elevation,
                                    host_height, cavity_z, width, face_height,
                                    cavity_height, detail_kind)
        frame_t = appliance_frame_thickness
        available_height = [cavity_height.to_f - frame_t, 1.0].max
        face_z = cavity_z.to_f + (available_height - face_height.to_f) / 2.0
        add_appliance_face(
          result, entry, placement, face_z, host_height,
          width, face_height, detail_kind, elevation
        )
      end

      def add_refrigeration_preview_fixture(result, entry, placement, elevation, height, dims = {})
        front = entry['front'].to_s
        if front == 'freestanding_fridge_836'
          add_appliance_face(
            result, entry, placement, elevation, height,
            appliance_constant('FREESTANDING_FRIDGE_836_WIDTH', 836.0),
            appliance_constant('FREESTANDING_FRIDGE_836_HEIGHT', 1780.0),
            'refrigeration_836', elevation
          )
          return
        end
        if front == 'freestanding_fridge_top_freezer_700'
          add_appliance_face(
            result, entry, placement, elevation, height,
            appliance_constant('FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH', 700.0),
            appliance_constant('FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT', 1845.0),
            'refrigeration_top_freezer', elevation
          )
          return
        end
        if front == 'freestanding_fridge_bottom_freezer_595'
          add_appliance_face(
            result, entry, placement, elevation, height,
            appliance_constant('FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_WIDTH', 595.0),
            appliance_constant('FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_HEIGHT', 1900.0),
            'refrigeration_bottom_freezer', elevation
          )
          return
        end

        if front == 'under_counter_fridge'
          layout = if defined?(Builder) &&
                     Builder.respond_to?(:under_counter_fridge_layout)
                     Builder.under_counter_fridge_layout(
                       height, entry['hinge'] || entry['handedness']
                     )
                   else
                     { 'door_bottom' => 86.0, 'door_top' => height.to_f - 6.0 }
                   end
          door_bottom = number(value_at(layout, 'door_bottom'), 86.0)
          door_top = number(value_at(layout, 'door_top'), height.to_f - 6.0)
          add_appliance_face(
            result, entry, placement, elevation.to_f + door_bottom, height,
            appliance_constant('UNDER_COUNTER_FRIDGE_WIDTH', 595.0),
            door_top - door_bottom, 'under_counter_fridge', elevation
          )
          return
        end

        # Keep the native front seams on the build 270 housing split: a
        # 600 mm freezer front and a full remaining-height refrigerator front.
        plinth = number(dims['plinth_height_mm'], appliance_constant('LEG_H', 80.0))
        add_appliance_face(
          result, entry, placement, elevation.to_f + plinth, height,
          placement[:width].to_f - 4.0, height.to_f - plinth - 4.0,
          'integrated_refrigeration', elevation
        )
      end

      def add_dishwasher_preview_fixture(result, entry, placement, elevation, height)
        plinth = appliance_constant('LEG_H', 80.0)
        add_appliance_face(
          result, entry, placement, elevation.to_f + plinth, height,
          appliance_constant('BUILT_IN_DISHWASHER_598_WIDTH', 598.0),
          height.to_f - plinth - 4.0, 'dishwasher', elevation
        )
      end

      def add_laundry_preview_fixture(result, entry, placement, elevation, height)
        add_appliance_face(
          result, entry, placement, elevation, height,
          appliance_constant('FREESTANDING_WASHING_MACHINE_600_WIDTH', 600.0),
          appliance_constant('FREESTANDING_WASHING_MACHINE_600_HEIGHT', 850.0),
          'laundry', elevation
        )
      end

      def add_hood_preview_fixture(result, entry, placement, elevation, height, dims)
        front = entry['front'].to_s
        if front == 'wall_mounted_hood_598'
          hood_h = appliance_constant('WALL_MOUNTED_HOOD_598_CANOPY_HEIGHT', 205.0)
          add_appliance_face(
            result, entry, placement, elevation, height,
            appliance_constant('WALL_MOUNTED_HOOD_598_WIDTH', 598.0),
            hood_h, 'hood', elevation
          )
          return
        end

        # Integrated hoods live in a wall cabinet. Their product face belongs
        # near the lower part of the host so it remains visible in an oblique
        # preview instead of being hidden behind the cabinet envelope.
        hood_h = 245.0
        hood_h = [hood_h, height.to_f - 4.0].min
        hood_z = elevation.to_f + (height.to_f > 4.0 ? 2.0 : 0.0)
        add_appliance_face(
          result, entry, placement, hood_z, height,
          [placement[:width].to_f - 4.0, 599.0].min,
          hood_h, 'hood', elevation
        )
        dims # Keep the call contract explicit for wall-dimension overrides.
      end

      def add_appliance_face(result, entry, placement, z, host_height,
                             desired_width, desired_height, detail_kind,
                             host_elevation = nil)
        host_elevation = host_elevation.nil? ?
          number(entry['preview_elevation_mm'], 0.0) : host_elevation.to_f
        host_height = host_height.to_f
        host_width = placement[:width].to_f
        available_width = [host_width - 4.0, host_width].min
        width = number(desired_width, available_width)
        width = [[width, available_width].min, 1.0].max
        x = (host_width - width) / 2.0

        available_height = [host_height - 4.0, host_height].min
        height = number(desired_height, available_height)
        height = [[height, available_height].min, 1.0].max
        min_z = host_elevation + (host_height > 4.0 ? 2.0 : 0.0)
        max_z = host_elevation + host_height - height -
                (host_height > 4.0 ? 2.0 : 0.0)
        z = number(z, min_z)
        z = [[z, min_z].max, [max_z, min_z].max].min

        y = -2.0
        polygon = front_rectangle(placement, x, y, z, width, height)
        result[:fixtures] << {
          kind: appliance_preview_kind(entry),
          module_id: entry['id'].to_s,
          level: entry['level'].to_s,
          model: appliance_model_id(entry),
          detail_kind: detail_kind.to_s,
          polygon: polygon,
          outline: polygon_edges(polygon),
          lines: appliance_detail_lines(
            placement, detail_kind, x, y - 0.5, z, width, height
          ),
          fill_palette: APPLIANCE_FILL,
          edge_palette: APPLIANCE_EDGE,
          line_palette: APPLIANCE_DETAIL
        }
      end

      def appliance_detail_lines(placement, detail_kind, x, y, z, width, height)
        kind = detail_kind.to_s
        lines = []
        case kind
        when 'oven', 'cooker'
          controls_z = z + height * 0.86
          handle_z = z + height * 0.72
          lines << front_segment(placement, x + width * 0.12,
                                 x + width * 0.88, y, controls_z)
          lines << front_segment(placement, x + width * 0.20,
                                 x + width * 0.80, y, handle_z)
          lines << front_segment(placement, x + width * 0.08,
                                 x + width * 0.92, y, z + height * 0.10)
        when 'microwave'
          lines << front_segment(placement, x + width * 0.08,
                                 x + width * 0.92, y, z + height * 0.84)
          lines << front_segment(placement, x + width * 0.08,
                                 x + width * 0.68, y, z + height * 0.16)
          lines << front_vertical_segment(placement, x + width * 0.74,
                                          y, z + height * 0.16,
                                          z + height * 0.84)
        when 'refrigeration_836'
          lines << front_segment(placement, x + width * 0.02,
                                 x + width * 0.98, y, z + height * 0.46)
          lines << front_vertical_segment(placement, x + width * 0.50, y,
                                          z + height * 0.02,
                                          z + height * 0.98)
        when 'refrigeration_top_freezer'
          seam = z + height * 0.66
          lines << front_segment(placement, x + width * 0.02,
                                 x + width * 0.98, y, seam)
          lines << front_segment(placement, x + width * 0.02,
                                 x + width * 0.98, y, z + height * 0.04)
        when 'refrigeration_bottom_freezer'
          seam = z + appliance_constant('FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_SEAM_Z', 842.0)
          lines << front_segment(placement, x + width * 0.02,
                                 x + width * 0.98, y, seam)
          [1507.0, 1557.0, 1613.0, 1670.0].each do |control_z|
            lines << front_segment(placement, x + width * 0.477,
                                   x + width * 0.523, y, z + control_z)
          end
        when 'under_counter_fridge'
          lines << front_segment(placement, x + width * 0.08,
                                 x + width * 0.92, y, z + height * 0.12)
          lines << front_segment(placement, x + width * 0.14,
                                 x + width * 0.86, y, z + height * 0.84)
        when 'integrated_refrigeration'
          split = z + appliance_constant('INTEGRATED_FRIDGE_540_FURNITURE_FREEZER_ZONE', 600.0)
          lines << front_segment(placement, x, x + width, y, split) if split < z + height
        when 'refrigeration'
          split = z + height * 0.30
          lines << front_segment(placement, x + width * 0.02,
                                 x + width * 0.98, y, split)
          lines << front_vertical_segment(placement, x + width * 0.50, y,
                                          z + height * 0.02,
                                          z + height * 0.98)
        when 'dishwasher'
          lines << front_segment(placement, x + width * 0.04,
                                 x + width * 0.96, y, z + height * 0.90)
          lines << front_segment(placement, x + width * 0.18,
                                 x + width * 0.22, y, z + height * 0.94)
          lines << front_segment(placement, x + width * 0.28,
                                 x + width * 0.32, y, z + height * 0.94)
        when 'laundry'
          lines << front_segment(placement, x + width * 0.08,
                                 x + width * 0.92, y, z + height * 0.86)
          radius = [width, height].min * 0.27
          lines.concat(front_circle_lines(
            placement, x + width * 0.50, y, z + height * 0.46, radius
          ))
        when 'hood'
          lines << front_segment(placement, x + width * 0.04,
                                 x + width * 0.96, y, z + height * 0.18)
          lines << front_segment(placement, x + width * 0.18,
                                 x + width * 0.82, y, z + height * 0.76)
        end
        lines.flatten(1)
      end

      def front_rectangle(placement, x, y, z, width, height)
        [local_point(placement, x, y, z),
         local_point(placement, x + width, y, z),
         local_point(placement, x + width, y, z + height),
         local_point(placement, x, y, z + height)]
      end

      def front_segment(placement, x0, x1, y, z)
        [local_point(placement, x0, y, z), local_point(placement, x1, y, z)]
      end

      def front_vertical_segment(placement, x, y, z0, z1)
        [local_point(placement, x, y, z0), local_point(placement, x, y, z1)]
      end

      def front_circle_lines(placement, cx, y, cz, radius, segments = 20)
        points = (0...segments).map do |index|
          angle = (Math::PI * 2.0 * index.to_f) / segments.to_f
          local_point(placement, cx + Math.cos(angle) * radius, y,
                      cz + Math.sin(angle) * radius)
        end
        polygon_edges(points)
      end

      def appliance_model_id(entry)
        value = entry['appliance_model']
        if value.is_a?(Hash)
          return value['id'].to_s unless value['id'].nil?
          return value[:id].to_s unless value[:id].nil?
        end
        return value.to_s unless value.nil? || value.to_s.empty?

        entry['front'].to_s
      end

      def appliance_frame_thickness
        value = appliance_constant('REVEAL', 2.0) * 2.0
        [[value, 2.0].max, 8.0].min
      end

      def appliance_constant(name, fallback)
        return fallback unless defined?(Builder) && Builder.const_defined?(name)

        value = Builder.const_get(name)
        number(value, fallback)
      rescue NameError, TypeError
        KitchenCrafter.report_rescue('line_preview.rb:1042')
        fallback
      end

      def tall_appliance?(entry, height)
        entry['level'].to_s == 'tall' || entry['kind'].to_s == 'tall' ||
          height.to_f > 1200.0
      end

      def value_at(hash, key)
        return nil unless hash.is_a?(Hash)

        candidates = [key, key.to_s]
        candidates << key.to_sym if key.respond_to?(:to_sym)
        candidates.uniq.each do |candidate|
          return hash[candidate] if hash.key?(candidate)
        end
        nil
      end

      def recipe_builder_options(recipe)
        settings = recipe['build_settings'].is_a?(Hash) ? recipe['build_settings'] : {}
        raw = settings['builder_options']
        return {} unless raw.is_a?(Hash)

        raw.each_with_object({}) { |(key, value), result| result[key.to_s.to_sym] = value }
      end

      def seamless_worktop?(recipe)
        settings = recipe['build_settings'].is_a?(Hash) ? recipe['build_settings'] : {}
        value = settings['seamless_worktop']
        legacy_boolean(value, false)
      end

      def legacy_boolean(value, fallback = false)
        return value if value == true || value == false
        if value.is_a?(Numeric)
          return true if value == 1
          return false if value == 0
        end

        case value.to_s.strip.downcase
        when 'true', '1', 'yes' then true
        when 'false', '0', 'no' then false
        else fallback
        end
      end

      def plane_rectangle(placement, profile, z)
        x = number(profile['x'], 0.0)
        y = number(profile['y'], 0.0)
        width = number(profile['width'], 0.0)
        depth = number(profile['depth'], 0.0)
        [local_point(placement, x, y, z),
         local_point(placement, x + width, y, z),
         local_point(placement, x + width, y + depth, z),
         local_point(placement, x, y + depth, z)]
      end

      def local_point(placement, x, y, z)
        origin = placement[:origin]
        direction = placement[:direction]
        away = placement[:away]
        [origin[0] + (direction[0] * x) + (away[0] * y),
         origin[1] + (direction[1] * x) + (away[1] * y), z]
      end

      def polygon_edges(polygon)
        points = Array(polygon)
        return [] if points.length < 2

        points.each_with_index.flat_map do |point, index|
          [point, points[(index + 1) % points.length]]
        end
      end

      def circle_lines(placement, cx, cy, radius, z, segments = 16)
        points = (0...segments).map do |index|
          angle = (Math::PI * 2.0 * index.to_f) / segments.to_f
          local_point(placement, cx + (Math.cos(angle) * radius),
                      cy + (Math.sin(angle) * radius), z)
        end
        polygon_edges(points)
      end

      def takeoff_at_start(recipe, run, level)
        Array(recipe['joins']).each do |join|
          next unless join.is_a?(Hash)

          levels = join['levels'].is_a?(Hash) ? join['levels'] : {}
          body = levels[level]
          next unless body.is_a?(Hash)
          ends = join['run_ends'].is_a?(Hash) ? join['run_ends'] : {}
          next unless ends[run['id']].to_s == 'start'

          takeoffs = body['takeoff_mm'].is_a?(Hash) ? body['takeoff_mm'] : {}
          value = takeoffs[run['id']]
          return number(value, 0.0) unless value.nil?
        end
        0.0
      end

      def wall_elevation(entry, level, dims)
        mount = number(level['mount_height_mm'], 1480.0)
        return mount unless entry['front'].to_s == 'wall_mounted_hood_598'

        base_top = number(dims['base_height_mm'], 880.0) +
                   number(dims['worktop_thickness_mm'], 20.0)
        [mount, base_top + 650.0].max
      end

      def base_depth_for(run, dims)
        levels = run['levels'].is_a?(Hash) ? run['levels'] : {}
        base = levels['base'].is_a?(Hash) ? levels['base'] : {}
        number(base['cabinet_depth_mm'], number(dims['cabinet_depth_mm'],
                                                  DEFAULT_BASE_DEPTH_MM))
      end

      def worktop_overhang
        if defined?(Builder) && Builder.const_defined?(:CTOP_OH_F)
          Builder::CTOP_OH_F.to_f
        else
          DEFAULT_WORKTOP_OVERHANG_MM
        end
      end

      def open_gap?(entry)
        entry['kind'].to_s == 'open' || entry['front'].to_s == 'open'
      end

      def box(origin, direction, away, width, depth, z, height)
        p = lambda do |along, deep, vertical|
          [origin[0] + (direction[0] * along) + (away[0] * deep),
           origin[1] + (direction[1] * along) + (away[1] * deep),
           vertical]
        end
        bottom = [p.call(0.0, 0.0, z), p.call(width, 0.0, z),
                  p.call(width, depth, z), p.call(0.0, depth, z)]
        top = bottom.map { |point| [point[0], point[1], z + height] }
        faces = [
          [bottom[0], bottom[1], top[1], top[0]],
          [bottom[1], bottom[2], top[2], top[1]],
          [bottom[2], bottom[3], top[3], top[2]],
          [bottom[3], bottom[0], top[0], top[3]],
          [top[0], top[1], top[2], top[3]],
          [bottom[3], bottom[2], bottom[1], bottom[0]]
        ]
        edges = [[bottom[0], bottom[1]], [bottom[1], bottom[2]],
                 [bottom[2], bottom[3]], [bottom[3], bottom[0]],
                 [top[0], top[1]], [top[1], top[2]],
                 [top[2], top[3]], [top[3], top[0]],
                 [bottom[0], top[0]], [bottom[1], top[1]],
                 [bottom[2], top[2]], [bottom[3], top[3]]]
        { faces: faces, edges: edges }
      end

      def run_origin(run)
        point(run['origin_mm'])
      end

      def room_normal(run)
        value = run['room_facing_normal']
        return unit(value, normal_for_direction(run['direction']))
      end

      def normal_for_direction(direction)
        axis = unit(direction, [1.0, 0.0])
        [axis[1], -axis[0]]
      end

      def away_vector(normal)
        [-normal[0], -normal[1]]
      end

      def point(value)
        value = Array(value)
        [number(value[0], 0.0), number(value[1], 0.0)]
      end

      def unit(value, fallback)
        values = Array(value)
        x = number(values[0], fallback[0])
        y = number(values[1], fallback[1])
        length = Math.hypot(x, y)
        return fallback if length <= EPSILON_MM

        [x / length, y / length]
      end

      def scale(vector, amount)
        [vector[0] * amount, vector[1] * amount]
      end

      def add(a, b)
        [a[0] + b[0], a[1] + b[1]]
      end

      def number(value, fallback)
        result = Float(value)
        result.finite? ? result : fallback
      rescue StandardError
        KitchenCrafter.report_rescue('line_preview.rb:1242')
        fallback
      end
    end

    class SelectionObserver < Sketchup::SelectionObserver
      def onSelectionBulkChange(_selection)
        LinePreview.selection_changed
      end

      def onSelectionCleared(_selection)
        LinePreview.selection_changed
      end

      def onSelectionAdded(_selection, _entity)
        LinePreview.selection_changed
      end

      def onSelectionRemoved(_selection, _entity)
        LinePreview.selection_changed
      end
    end

    # SketchUp 2023 introduced persistent viewport overlays. A Tool#draw
    # callback is suspended while Orbit/Pan/Zoom owns the camera, which made
    # the native preview blink or disappear when the user navigated. Drawing
    # the same cached plan through an Overlay keeps it independent of the
    # active navigation tool. The class is conditional so older SketchUp
    # versions continue to use the original Tool drawing path.
    if defined?(Sketchup::Overlay) # rubocop:disable SketchupSuggestions/Compatibility -- guarded optional SketchUp API
      class ViewportOverlay < Sketchup::Overlay
        def initialize(model)
          super(PREVIEW_OVERLAY_ID, PREVIEW_OVERLAY_NAME,
                description: PREVIEW_OVERLAY_DESCRIPTION)
          @model = model
        end

        def start
          nil
        end

        def stop(*_args)
          nil
        end

        def draw(view)
          LinePreview.draw(view, LinePreview.hover_edge)
        end

        def getExtents
          LinePreview.drawing_extents(@model, LinePreview.hover_edge)
        end

        # The line-picker remains the active Tool. These callbacks are
        # deliberately no-ops so an Overlay never competes with it for input.
        def onMouseEnter(*_args)
          nil
        end

        def onMouseLeave(*_args)
          nil
        end

        def onMouseMove(*_args)
          nil
        end
      end
    end

    class Tool
      def initialize(model)
        @model = model
        @hover_edge = nil
      end

      def activate
        if LinePreview.external_controlled?
          LinePreview.invalidate(@model)
        else
          LinePreview.refresh(@model)
        end
      end

      def deactivate(view)
        LinePreview.tool_deactivated(self, view)
        view.invalidate if view
      end

      def suspend(view)
        view.invalidate if view
      end

      def resume(view)
        view.invalidate if view
      end

      # SketchUp clips Tool#draw geometry to the active tool extents. A picked
      # wall edge is normally flat at floor level while this preview reaches a
      # full cabinet depth into the room and more than two metres upward, so
      # the model bounds alone are not large enough for the ghost geometry.
      def getExtents
        LinePreview.drawing_extents(@model, @hover_edge)
      end

      def onCancel(_reason, view)
        LinePreview.stop(@model, true)
        view.invalidate if view
      end

      def onMouseMove(_flags, x, y, view)
        edge = LinePreview.edge_under(view, x, y, @model)
        return if edge.equal?(@hover_edge)

        @hover_edge = edge
        LinePreview.hover_edge_changed(edge)
        view.invalidate if view
      end

      # The preview tool is also a small line picker. A plain click replaces
      # the current edge set; Shift adds/removes an edge, matching SketchUp's
      # normal multi-selection convention.
      def onLButtonDown(flags, x, y, view)
        edge = LinePreview.edge_under(view, x, y, @model)
        selection = @model.selection
        if edge
          current_edges = selection.to_a.grep(Sketchup::Edge)
          if current_edges.include?(edge)
            if LinePreview.multi_select?(flags)
              selection.remove(edge)
            else
              selection.clear
              selection.add(edge)
            end
          elsif LinePreview.multi_select?(flags)
            selection.add(edge)
          else
            selection.clear
            selection.add(edge)
          end
        elsif !selection.to_a.grep(Sketchup::Edge).empty?
          selection.clear
        end
        LinePreview.selection_changed(@model)
        view.invalidate if view
        true
      rescue StandardError => e
        KitchenCrafter.log_error('line_preview onLButtonDown', e)
        false
      end

      def onKeyDown(key, _repeat, _flags, view)
        handled = case key
                  when KEY_LEFT
                    LinePreview.cycle_layout(-1, @model)
                  when KEY_RIGHT
                    LinePreview.cycle_layout(1, @model)
                  when KEY_UP
                    LinePreview.cycle_orientation(-1, @model)
                  when KEY_DOWN
                    LinePreview.cycle_orientation(1, @model)
                  when KEY_RETURN, 10
                    LinePreview.confirm_selection(@model)
                  else
                    false
                  end
        view.invalidate if handled && view
        handled
      rescue StandardError => e
        KitchenCrafter.log_error('line_preview onKeyDown', e)
        false
      end

      def getMenu(menu)
        menu.add_item('Hide Line Preview') { LinePreview.stop(@model, true) }
        menu.add_item('Clear Selected Lines') do
          @model.selection.clear
          LinePreview.selection_changed(@model)
        end
      end

      def draw(view)
        # When the persistent overlay is registered it owns drawing for both
        # the active picker and any camera tool. Keep this fallback for older
        # SketchUp versions and for a user-disabled overlay.
        return if LinePreview.overlay_drawing?

        LinePreview.draw(view, @hover_edge)
      end

      def onSetCursor
        false
      end
    end

    def active?
      !!@active
    end

    # A queued generation belongs to the model that owned the preview when
    # Enter was pressed. SketchUp can switch the active document without
    # deactivating the tool, so checking only @model would still let a delayed
    # callback build into the background document.
    def active_model_matches?(model)
      return false unless model
      return true unless Sketchup.respond_to?(:active_model)

      active_model = Sketchup.active_model
      # A nil active model means the document was closed or the application is
      # between documents. Treat that as supersession too; building into the
      # queued background model would be unsafe.
      active_model && active_model.equal?(model)
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview active model guard', e)
      false
    end

    # The dialog's Generate action shares the same selected-line overlay as the
    # native Enter action. Keep the in-canvas generation notice alive while Ruby
    # builds the real definition, even though the request originated in HTML.
    def begin_generation(model = @model)
      return false unless active? && model && model.equal?(@model) &&
                          active_model_matches?(model)

      @generation_in_progress = true
      Sketchup.status_text =
        'Kitchen Crafter — generating the kitchen from the highlighted lines…'
      invalidate(model)
      true
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview begin generation', e)
      false
    end

    def finish_generation(model = @model)
      @generation_in_progress = false
      invalidate(model) if model
      true
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview finish generation', e)
      false
    end

    def external_controlled?
      !!@external_controlled
    end

    def hover_edge
      @hover_edge
    end

    # True when a registered SketchUp overlay is currently responsible for
    # drawing the preview. If the user disables it in SketchUp's Overlays
    # panel, the active Tool resumes drawing as a graceful fallback.
    def overlay_drawing?
      overlay = @overlay
      return false unless overlay
      return true unless overlay.respond_to?(:enabled?)

      overlay.enabled?
    rescue StandardError
      # A transiently invalid overlay should never blank the preview.
      KitchenCrafter.report_rescue('line_preview.rb:1500')
      false
    end

    def toggle(model = Sketchup.active_model)
      active? ? stop(@model, true) : start(model)
    end

    # Re-select the native picker after a persistent SketchUp camera command
    # such as the O (Orbit) shortcut. The persistent overlay intentionally
    # keeps drawing while Orbit owns the active tool, but SketchUp routes
    # keyboard events only to that active tool; selecting the picker again is
    # therefore the explicit hand-off that restores Left/Right/Up/Down.
    def reactivate(model = @model)
      return false unless active? && @tool && model && model.equal?(@model)
      return false unless model.respond_to?(:select_tool)

      model.select_tool(@tool)
      invalidate(model)
      true
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview reactivate', e)
      false
    end

    def start(model = Sketchup.active_model, options = {})
      return false unless model

      stop(@model, false) if active?
      @session_generation = @session_generation.to_i + 1
      @model = model
      @active = true
      @plan = nil
      @selected_edges = []
      @error = nil
      @selection_key = nil
      @extents_plan = nil
      @plan_extents = nil
      @generation_in_progress = false
      @external_controlled = options[:external] == true
      @seed = 1
      @room_side_flipped = false
      @orientation_index = 0
      @layers = DEFAULT_LAYERS.dup
      @opacity = DEFAULT_OPACITY
      @orientation_notice_label = nil
      @orientation_notice_until = nil
      @style_index = style_keys.index(preferred_style) || 0
      @base_storage_front = preferred_base_storage_front
      @hide_interior = preferred_hide_interior
      @tool = Tool.new(model)
      attach_viewport_overlay(model)
      attach_selection_observer(model)
      model.select_tool(@tool)
      refresh(model) unless external_controlled?
      true
    rescue StandardError => e
      @active = false
      detach_selection_observer
      detach_viewport_overlay
      KitchenCrafter.log_error('line_preview start', e)
      Sketchup.status_text = "Kitchen Crafter preview could not start: #{e.message}."
      false
    end

    def stop(model = @model, return_to_select = false)
      was_active = active?
      @active = false
      @session_generation = @session_generation.to_i + 1
      @generation_in_progress = false
      @plan = nil
      @selected_edges = []
      @hover_edge = nil
      @error = nil
      @selection_key = nil
      # A nil plan is a valid empty-preview state. Clear the companion cache
      # explicitly so a later session cannot reuse the previous plan's bounds
      # when SketchUp asks the persistent overlay for extents during Orbit.
      @extents_plan = nil
      @plan_extents = nil
      @external_controlled = false
      @room_side_flipped = false
      @orientation_index = 0
      @layers = DEFAULT_LAYERS.dup
      @opacity = DEFAULT_OPACITY
      @orientation_notice_label = nil
      @orientation_notice_until = nil
      detach_selection_observer
      detach_viewport_overlay(model)
      Sketchup.status_text = ''
      view = model && model.respond_to?(:active_view) ? model.active_view : nil
      view.invalidate if view
      model.select_tool(nil) if return_to_select && was_active && model &&
                               model.respond_to?(:select_tool)
      true
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview stop', e)
      false
    end

    def tool_deactivated(tool, view = nil)
      return false unless @tool.equal?(tool)

      # Selecting Orbit with O invokes deactivate on some SketchUp versions;
      # middle-button orbit normally invokes suspend/resume. In either case
      # preserve the preview state while a camera tool owns the viewport. The
      # persistent overlay keeps drawing during the handoff, and the picker
      # object remains available if SketchUp resumes it afterward.
      if camera_tool_active?(@model)
        return true
      end

      @tool = nil
      stop(@model, false)
      true
    end

    def selection_changed(model = Sketchup.active_model)
      return false unless active? && model.equal?(@model)

      if external_controlled?
        @selected_edges = model.selection.to_a.grep(Sketchup::Edge)
        invalidate(model)
        return true
      end
      refresh(model)
      true
    end

    def hover_edge_changed(edge)
      @hover_edge = edge
      true
    end

    def cycle_layout(delta, model = @model)
      return false unless active?

      if external_controlled? && dialog_action_available?
        return Main.preview_dialog_action(delta.to_i < 0 ? 'previous' : 'next')
      end

      @seed = (@seed || 1) + delta.to_i
      @plan = nil
      refresh(model)
    end

    def cycle_style(delta, model = @model)
      return false unless active?

      if external_controlled? && dialog_action_available?
        action = delta.to_i < 0 ? 'previous_style' : 'next_style'
        return Main.preview_dialog_action(action)
      end

      keys = style_keys
      return false if keys.empty?

      @style_index = ((@style_index || 0) + delta.to_i) % keys.length
      remember_style(current_style)
      @plan = nil
      refresh(model)
    end

    # A connected picked-line graph has two coherent room-facing orientations:
    # the interpreter's inferred side and the exact opposite side. Reversing
    # arbitrary individual runs would detach L/U/G corners or make a galley face
    # inconsistently, so Up/Down cycles only these complete graph frames. Keep
    # this as a variant list so additional topology-safe frames can be added
    # later without changing the keyboard contract.
    def cycle_orientation(delta, model = @model)
      return false unless active?

      if external_controlled? && dialog_action_available?
        action = delta.to_i < 0 ? 'previous_orientation' : 'next_orientation'
        return Main.preview_dialog_action(action)
      end

      variants = ORIENTATION_VARIANTS
      current = variants.index(@room_side_flipped == true) || 0
      step = delta.to_i < 0 ? -1 : 1
      @orientation_index = (current + step) % variants.length
      @room_side_flipped = variants[@orientation_index]
      show_orientation_notice(model)
      @plan = nil
      refresh(model)
    end

    def flip_room_side(model = @model)
      cycle_orientation(1, model)
    end

    # Enter accepts the currently highlighted SketchUp line graph and creates
    # it directly through Main's authoritative planner/build path. The native
    # overlay remains non-manufacturing; it only hands the chosen seed, style,
    # storage-front and model-detail preferences, and room side to Main.
    def confirm_selection(model = @model)
      return false unless active?
      return false if @generation_in_progress
      return false unless model && model.equal?(@model) &&
                          active_model_matches?(model)

      # An overlay explicitly controlled by the open Configurator must keep
      # using its recipe/finish/update transaction. The standalone native tool,
      # however, must never open or navigate to the Configurator just because
      # Enter was pressed.
      if external_controlled? && dialog_action_available?
        return Main.preview_dialog_action('generate_selection')
      end

      if defined?(Main) && Main.respond_to?(:build_auto_from_preview)
        style = current_style
        seed = @seed || 1
        room_side_flipped = @room_side_flipped == true
        session_generation = @session_generation.to_i
        selected_segments = if Main.respond_to?(:picked_segments)
                              Main.picked_segments(model)
                            end
        begin_generation(model)
        generate = lambda do
          valid_session = active? && model.equal?(@model) &&
                 active_model_matches?(model) &&
                 session_generation == @session_generation.to_i
          unless valid_session
            # A document switch can invalidate the queued callback without
            # calling stop. Clear only this callback's busy state; a newer
            # preview session must keep its own generation notice intact.
            if model.equal?(@model) &&
               session_generation == @session_generation.to_i
              @generation_in_progress = false
            end
            next false
          end

          begin
            Main.build_auto_from_preview(
              style, seed, room_side_flipped, model, selected_segments,
              current_base_storage_front, current_hide_interior
            )
          ensure
            finish_generation(model)
          end
        end
        if defined?(UI) && UI.respond_to?(:start_timer)
          # Leave one visible viewport frame for the in-canvas generation
          # notice. A zero-delay callback can otherwise build the model before
          # SketchUp paints the state the user just triggered.
          UI.start_timer(GENERATION_TIMER_DELAY_SECONDS, false) { generate.call }
          return true
        end
        return generate.call
      end

      Sketchup.status_text =
        'Kitchen Crafter — native generation is unavailable; reload the extension.'
      invalidate(model)
      false
    end

    # The Configurator supplies either its exact normalized recipe or a pending
    # selected-line recommendation generated by Main. This keeps the native
    # overlay on the same document as the dialog without asking Builder for a
    # mesh or creating temporary model entities.
    def update_from_configurator(payload, model = Sketchup.active_model)
      payload = {} unless payload.is_a?(Hash)
      unless payload['enabled'] == true
        return stop(@model || model, true) if active?

        return true
      end
      return false unless model

      start(model, external: true) unless active? && model.equal?(@model)
      @external_controlled = true
      @selected_edges = model.selection.to_a.grep(Sketchup::Edge)
      @layers = normalized_layers(payload['layers'])
      @opacity = normalized_opacity(payload['opacity'])
      style = payload['style'].to_s
      remember_style(style) unless style.empty?
      @style_index = style_keys.index(style) || @style_index || 0
      unless payload['base_storage_front'].nil?
        remember_base_storage_front(payload['base_storage_front'])
      end
      unless payload['hide_interior'].nil?
        remember_hide_interior(payload['hide_interior'])
      end
      @seed = normalized_seed(payload['seed']) unless payload['seed'].nil?
      previous_orientation = @room_side_flipped == true
      @room_side_flipped = payload['room_side_flipped'] == true
      @orientation_index = ORIENTATION_VARIANTS.index(@room_side_flipped) || 0
      show_orientation_notice(model) if previous_orientation != @room_side_flipped

      recipe = payload['recipe']
      if recipe.is_a?(Hash) && recipe['schema_id'].to_s == 'kcs.auto_layout_recipe'
        @plan = RecipeProjection.build(recipe)
        @plan[:style] = current_style
        @error = nil
        count = @plan[:cabinets].length
        Sketchup.status_text =
          "Kitchen Crafter viewport preview — #{count} cabinets · " \
          "#{current_style_label} · #{orientation_status_label} · " \
          '←/→ layout · ↑/↓ line direction · Enter creates kitchen.'
      else
        @plan = nil
        @error = payload['error'].to_s
        message = @error.empty? ? 'No automatic-layout recipe is ready.' : @error
        Sketchup.status_text = "Kitchen Crafter viewport preview — #{message}"
      end
      invalidate(model)
      true
    rescue ArgumentError => e
      @plan = nil
      @error = e.message
      Sketchup.status_text = "Kitchen Crafter viewport preview — #{preview_error(e.message)}."
      invalidate(model)
      false
    rescue StandardError => e
      @plan = nil
      @error = e.message
      KitchenCrafter.log_error('line_preview configurator update', e)
      Sketchup.status_text = "Kitchen Crafter viewport preview failed: #{e.message}."
      invalidate(model)
      false
    end

    def normalized_layers(value)
      source = value.is_a?(Hash) ? value : {}
      DEFAULT_LAYERS.each_with_object({}) do |(key, default), result|
        raw = source[key.to_s]
        raw = source[key] if raw.nil?
        result[key] = raw.nil? ? default : legacy_boolean(raw, default)
      end
    end

    # Layer toggles are persisted in the dialog payload and older versions
    # wrote JSON strings such as "false". Treat those spellings exactly like
    # the recipe projection does; `raw == true` would otherwise hide every
    # layer restored from a string-valued payload.
    def legacy_boolean(value, fallback = false)
      return value if value == true || value == false
      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      case value.to_s.strip.downcase
      when 'true', '1', 'yes' then true
      when 'false', '0', 'no' then false
      else fallback
      end
    end

    def normalized_opacity(value)
      opacity = Float(value)
      [[opacity, 0.1].max, 1.0].min
    rescue ArgumentError, TypeError
      KitchenCrafter.report_rescue('line_preview.rb:1857')
      DEFAULT_OPACITY
    end

    # The browser bridge already validates planning seeds, but this callback is
    # also callable by native SketchUp code and must not turn malformed input
    # into a different seed through `to_i`. Keep the same finite whole-number
    # contract as PlanningRequest while accepting integral numeric strings from
    # older dialog payloads.
    def normalized_seed(value)
      return 1 if value.nil?

      begin
        number = Float(value)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, 'seed must be a whole number.'
      end
      raise ArgumentError, 'seed must be finite.' unless number.finite?

      rounded = number.round
      raise ArgumentError, 'seed must be a whole number.' if
        (number - rounded).abs > 0.0001

      rounded
    end

    def dialog_action_available?
      defined?(Main) && Main.respond_to?(:preview_dialog_ready?) &&
        Main.preview_dialog_ready?
    end

    def style_keys
      if defined?(Main) && Main.const_defined?(:STYLES)
        Main::STYLES.map { |entry| entry[:key].to_s }
      else
        %w[scandi smooth shaker]
      end
    end

    # The Settings page is authoritative for native-preview style. Keep the
    # choice in SketchUp preferences as well as this process so launching the
    # native tool before reopening the dialog still uses the user's selection.
    def preferred_style
      stored = @preferred_style
      if stored.to_s.empty? && Sketchup.respond_to?(:read_default)
        stored = Sketchup.read_default(
          PREFERENCES_SECTION, PREFERRED_STYLE_KEY, DEFAULT_STYLE
        )
      end
      stored = stored.to_s
      stored = DEFAULT_STYLE unless style_keys.include?(stored)
      @preferred_style = stored
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview preferred style', e)
      @preferred_style = DEFAULT_STYLE
    end

    def remember_style(value)
      style = value.to_s
      return false unless style_keys.include?(style)
      return true if @preferred_style == style

      @preferred_style = style
      if Sketchup.respond_to?(:write_default)
        Sketchup.write_default(PREFERENCES_SECTION, PREFERRED_STYLE_KEY, style)
      end
      true
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview remember style', e)
      false
    end

    # Base-storage fronts share the native style's global preference lifetime:
    # the Settings selector updates SketchUp defaults, and the Kitchen Plan or
    # Extensions-menu preview can use the choice before the panel is reopened.
    def preferred_base_storage_front
      stored = @preferred_base_storage_front
      if stored.to_s.empty? && Sketchup.respond_to?(:read_default)
        stored = Sketchup.read_default(
          PREFERENCES_SECTION, PREFERRED_BASE_STORAGE_FRONT_KEY,
          DEFAULT_BASE_STORAGE_FRONT
        )
      end
      stored = stored.to_s
      stored = DEFAULT_BASE_STORAGE_FRONT unless BASE_STORAGE_FRONTS.include?(stored)
      @preferred_base_storage_front = stored
      @base_storage_front = stored if @base_storage_front.to_s.empty?
      stored
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview preferred base storage front', e)
      @preferred_base_storage_front = DEFAULT_BASE_STORAGE_FRONT
      @base_storage_front = DEFAULT_BASE_STORAGE_FRONT
    end

    def remember_base_storage_front(value)
      front = value.to_s
      return false unless BASE_STORAGE_FRONTS.include?(front)

      @base_storage_front = front
      return true if @preferred_base_storage_front == front

      @preferred_base_storage_front = front
      if Sketchup.respond_to?(:write_default)
        Sketchup.write_default(
          PREFERENCES_SECTION, PREFERRED_BASE_STORAGE_FRONT_KEY, front
        )
      end
      true
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview remember base storage front', e)
      false
    end

    def current_base_storage_front
      front = @base_storage_front.to_s
      return front if BASE_STORAGE_FRONTS.include?(front)

      preferred_base_storage_front
    end

    # Model detail is an application-wide preference in the dialog. Persist a
    # copy in SketchUp defaults as well so the standalone native line tool can
    # build with the same lightweight/detailed choice even when the dialog is
    # not the active controller.
    def preferred_hide_interior
      stored = @preferred_hide_interior
      if stored.nil? && Sketchup.respond_to?(:read_default)
        stored = Sketchup.read_default(
          PREFERENCES_SECTION, PREFERRED_HIDE_INTERIOR_KEY,
          DEFAULT_HIDE_INTERIOR
        )
      end
      @preferred_hide_interior = legacy_boolean(stored, DEFAULT_HIDE_INTERIOR)
      @hide_interior = @preferred_hide_interior if
        @hide_interior != true && @hide_interior != false
      @preferred_hide_interior
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview preferred model detail', e)
      @preferred_hide_interior = DEFAULT_HIDE_INTERIOR
      @hide_interior = DEFAULT_HIDE_INTERIOR
    end

    def remember_hide_interior(value)
      hidden = legacy_boolean(value, DEFAULT_HIDE_INTERIOR)
      @hide_interior = hidden
      return true if @preferred_hide_interior == hidden

      @preferred_hide_interior = hidden
      if Sketchup.respond_to?(:write_default)
        Sketchup.write_default(
          PREFERENCES_SECTION, PREFERRED_HIDE_INTERIOR_KEY, hidden
        )
      end
      true
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview remember model detail', e)
      false
    end

    def current_hide_interior
      return @hide_interior if @hide_interior == true || @hide_interior == false

      preferred_hide_interior
    end

    def current_style
      keys = style_keys
      keys[(@style_index || 0) % keys.length] || DEFAULT_STYLE
    end

    def current_style_label
      if defined?(Main) && Main.const_defined?(:STYLES)
        entry = Main::STYLES.detect { |item| item[:key].to_s == current_style }
        return entry[:label].to_s.sub(/\s*\(.+\)\z/, '') if entry
      end
      current_style.capitalize
    end

    def orientation_status_label
      index = ORIENTATION_VARIANTS.index(@room_side_flipped == true) || 0
      side = @room_side_flipped == true ? 'opposite room side' : 'inferred room side'
      "direction #{index + 1}/#{ORIENTATION_VARIANTS.length} · #{side}"
    end

    def show_orientation_notice(model = @model)
      @orientation_notice_label = orientation_status_label
      @orientation_notice_until = Time.now.to_f + ORIENTATION_NOTICE_SECONDS
      schedule_orientation_notice_expiry(model)
      true
    end

    def refresh(model = @model)
      return false unless active? && model

      edges = model.selection.to_a.grep(Sketchup::Edge)
      key = [edges.map { |edge| edge.object_id }.sort, @seed || 1,
             current_style, current_base_storage_front,
             @room_side_flipped == true]
      return true if key == @selection_key && @plan

      @selection_key = key
      @selected_edges = edges
      if edges.empty?
        @plan = nil
        @error = nil
        Sketchup.status_text = 'Kitchen Crafter preview — click straight lines to select them; Esc exits.'
        invalidate(model)
        return true
      end

      segments = Main.picked_segments(model)
      interpreted = LayoutPickInterpreter.interpret(segments)
      if @room_side_flipped
        interpreted['topology'] ||= {}
        interpreted['topology']['room_side_flipped'] = true
      end
      request = Main.picked_planning_request(
        interpreted, seed: @seed || 1,
        base_storage_front: current_base_storage_front
      )
      settings = Main.auto_build_settings(
        current_style, hide_interior: current_hide_interior
      )
      recipe = LayoutPlanner.generate(request, settings)
      @plan = RecipeProjection.build(recipe)
      @plan[:style] = current_style
      @error = nil
      label = interpreted['display_label'].to_s.upcase
      count = @plan[:cabinets].length
      Sketchup.status_text =
        "Kitchen Crafter preview — #{label} · seed #{@seed || 1} · " \
        "#{current_style_label} · #{count} cabinets · " \
        "#{orientation_status_label} · " \
        '←/→ layout · ↑/↓ line direction · Enter creates kitchen.'
      invalidate(model)
      true
    rescue ArgumentError => e
      @plan = nil
      @error = e.message
      Sketchup.status_text = "Kitchen Crafter preview — #{preview_error(e.message)}."
      invalidate(model)
      false
    rescue StandardError => e
      @plan = nil
      @error = e.message
      KitchenCrafter.log_error('line_preview refresh', e)
      Sketchup.status_text = "Kitchen Crafter preview failed: #{e.message}."
      invalidate(model)
      false
    end

    def edge_under(view, x, y, model)
      helper = view.pick_helper
      helper.do_pick(x, y)
      count = helper.count.to_i
      active_parent = model.active_entities.parent
      (0...count).each do |index|
        edge = helper.leaf_at(index)
        next unless edge.is_a?(Sketchup::Edge)
        # Entity#parent returns the containing Model/ComponentDefinition (or
        # other drawing element), while active_entities is the collection.
        # Compare their common parent so direct edges in the current edit
        # context remain pickable.
        next unless edge.parent == active_parent

        return edge
      end
      nil
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview active edge', e)
      nil
    end

    def multi_select?(flags)
      return false unless defined?(CONSTRAIN_MODIFIER_KEY)

      (flags.to_i & CONSTRAIN_MODIFIER_KEY.to_i) != 0
    end

    def draw(view, hover_edge = nil)
      return unless active?

      plan = @plan
      unless plan
        draw_source_lines(view, @selected_edges, SELECTED_LINE)
        draw_source_lines(view, hover_edge ? [hover_edge] : [], HOVER_LINE)
      else
        if layer_visible?(:worktops)
          Array(plan[:surfaces]).each do |surface|
            draw_box(view, surface[:box], WORKTOP_FILL, WORKTOP_EDGE)
          end
        end
        Array(plan[:corner_closures]).each do |closure|
          next unless corner_closure_visible?(closure)

          draw_box(view, closure[:box], CORNER_CLOSURE_FILL,
                   GHOST_EDGE, CORNER_CLOSURE_FRONT)
        end
        Array(plan[:cabinets]).each do |cabinet|
          next unless cabinet_visible?(cabinet)

          draw_box(view, cabinet[:box], GHOST_FILL, GHOST_EDGE, GHOST_FRONT)
          draw_front_details(view, cabinet)
        end
        if layer_visible?(:fixtures)
          Array(plan[:fixtures]).each do |fixture|
            next unless fixture_visible?(fixture)

            draw_fixture(view, fixture)
          end
        end
        draw_source_lines(view, @selected_edges, SELECTED_LINE)
        draw_source_lines(view, hover_edge ? [hover_edge] : [], HOVER_LINE)
      end
      draw_generation_overlay(view) if @generation_in_progress
      draw_orientation_notice(view) unless @generation_in_progress
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview draw', e)
    ensure
      begin
        view.line_width = 1
      rescue StandardError
        KitchenCrafter.report_rescue('line_preview.rb:527')
      end
    end

    def attach_selection_observer(model)
      selection = model.selection
      @selection_observer ||= SelectionObserver.new
      selection.remove_observer(@selection_observer)
      unless selection.add_observer(@selection_observer)
        raise 'SketchUp refused the line-preview selection observer.'
      end
      @observed_selection = selection
    end

    def detach_selection_observer
      return unless @observed_selection && @selection_observer

      @observed_selection.remove_observer(@selection_observer)
      @observed_selection = nil
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview observer detach', e)
      @observed_selection = nil
    end

    def overlay_supported?(model = @model)
      defined?(Sketchup::Overlay) && model && model.respond_to?(:overlays) # rubocop:disable SketchupSuggestions/Compatibility -- guarded optional SketchUp API
    end

    # Register one fresh overlay for each model/session. SketchUp invalidates
    # an Overlay after it is removed, so an instance must never be reused by a
    # later preview or a different model.
    def attach_viewport_overlay(model)
      return false unless overlay_supported?(model)

      manager = model.overlays
      # A live reload can leave the previous extension instance registered.
      # Remove only our own id before adding the new class instance; a manager
      # rejects duplicate ids and would otherwise silently force the fragile
      # Tool#draw fallback.
      existing = nil
      manager.each do |candidate|
        next unless candidate.respond_to?(:overlay_id)
        next unless candidate.overlay_id.to_s == PREVIEW_OVERLAY_ID

        existing = candidate
        break
      end
      manager.remove(existing) if existing

      overlay = ViewportOverlay.new(model)
      added = manager.add(overlay)
      return false unless added

      # SketchUp creates new overlays disabled. This preview is opt-in through
      # Kitchen Plan or the Extensions-menu shortcut, so enabling the instance
      # here is what makes it continue drawing while Orbit/Pan/Zoom owns the
      # active Tool.
      unless enable_viewport_overlay(overlay)
        manager.remove(overlay) rescue KitchenCrafter.swallow('line_preview overlay cleanup')
        return false
      end

      @overlay = overlay
      @overlay_model = model
      true
    rescue StandardError => e
      if overlay && added && manager
        manager.remove(overlay) rescue KitchenCrafter.swallow('line_preview overlay cleanup')
      end
      @overlay = nil
      @overlay_model = nil
      KitchenCrafter.log_error('line_preview overlay attach', e)
      false
    end

    def enable_viewport_overlay(overlay)
      return true unless overlay && overlay.respond_to?(:enabled=)

      overlay.enabled = true
      true
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview overlay enable', e)
      false
    end

    def detach_viewport_overlay(model = @overlay_model || @model)
      overlay = @overlay
      @overlay = nil
      @overlay_model = nil
      return true unless overlay

      manager = model && model.respond_to?(:overlays) ? model.overlays : nil
      if manager
        manager.remove(overlay)
      end
      true
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview overlay detach', e)
      false
    end

    # SketchUp's documented ids are stable across the camera tools used by the
    # extension. The name check covers a future id change and third-party
    # navigation wrappers without treating ordinary modeling tools as camera
    # handoffs.
    def camera_tool_active?(model)
      return false unless model && model.respond_to?(:tools)

      tools = model.tools
      ids = CAMERA_TOOL_IDS
      if defined?(Main) && Main.const_defined?(:CAMERA_TOOL_IDS, false)
        configured_ids = Array(Main::CAMERA_TOOL_IDS)
        ids = configured_ids unless configured_ids.empty?
      end
      active_id = tools.active_tool_id if tools.respond_to?(:active_tool_id)
      return true if ids.include?(active_id.to_i)

      return false unless tools.respond_to?(:active_tool_name)

      name = tools.active_tool_name.to_s.downcase
      name.include?('orbit') || name.include?('pan') || name.include?('zoom')
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview navigation tool check', e)
      false
    end

    def invalidate(model)
      view = model && model.respond_to?(:active_view) ? model.active_view : nil
      view.invalidate if view
    end

    # Return the complete model-space bounds advertised through both
    # Tool#getExtents and ViewportOverlay#getExtents. The projected recipe is
    # cached by object identity because SketchUp calls getExtents frequently
    # while orbiting; a new preview plan invalidates the cache automatically.
    def drawing_extents(model = @model, hover_edge = nil)
      bounds = Geom::BoundingBox.new
      if model && model.respond_to?(:bounds)
        model_bounds = model.bounds
        bounds.add(model_bounds) if model_bounds &&
                                    (!model_bounds.respond_to?(:valid?) ||
                                     model_bounds.valid?)
      end

      plan_bounds = cached_plan_extents
      bounds.add(plan_bounds) if plan_bounds &&
                                  (!plan_bounds.respond_to?(:valid?) ||
                                   plan_bounds.valid?)
      add_edge_to_extents(bounds, hover_edge)
      bounds
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview.rb:1696', e)
      return model.bounds if model && model.respond_to?(:bounds)

      Geom::BoundingBox.new
    end

    def cached_plan_extents
      plan = @plan
      unless @extents_plan.equal?(plan)
        @extents_plan = plan
        @plan_extents = build_plan_extents(plan)
      end
      @plan_extents
    end

    def build_plan_extents(plan)
      return nil unless plan.is_a?(Hash)

      points = []
      %i[cabinets surfaces corner_closures].each do |key|
        Array(plan[key]).each do |entry|
          next unless entry.is_a?(Hash) && entry[:box].is_a?(Hash)

          box = entry[:box]
          points.concat(Array(box[:faces]).flatten(1))
          points.concat(Array(box[:edges]).flatten(1))
        end
      end
      Array(plan[:fixtures]).each do |fixture|
        next unless fixture.is_a?(Hash)

        %i[polygon outline lines].each do |key|
          points.concat(Array(fixture[key]))
        end
      end
      points.select! { |point| point.is_a?(Array) && point.length >= 3 }
      return nil if points.empty?

      bounds = Geom::BoundingBox.new
      mm_points(points, plan).each { |point| bounds.add(point) }
      bounds
    end

    def add_edge_to_extents(bounds, edge)
      return bounds unless edge
      return bounds if edge.respond_to?(:valid?) && !edge.valid?
      return bounds unless edge.respond_to?(:start) && edge.respond_to?(:end)

      bounds.add(edge.start.position)
      bounds.add(edge.end.position)
      bounds
    end

    def layer_visible?(key)
      layers = @layers || DEFAULT_LAYERS
      layers[key] != false
    end

    def cabinet_visible?(cabinet)
      cabinet[:level].to_s == 'wall' ? layer_visible?(:wall) : layer_visible?(:base)
    end

    def corner_closure_visible?(closure)
      closure[:level].to_s == 'wall' ? layer_visible?(:wall) : layer_visible?(:base)
    end

    def fixture_visible?(fixture)
      fixture[:level].to_s == 'wall' ? layer_visible?(:wall) : layer_visible?(:base)
    end

    def draw_box(view, box, fill, outline, front = nil)
      faces = Array(box[:faces])
      draw_faces(view, faces[1..-1], fill)
      unless front.nil? || faces.empty?
        draw_faces(view, [faces[0]], front)
      end
      view.line_width = 1
      view.drawing_color = viewport_color(outline)
      view.draw(GL_LINES, mm_points(Array(box[:edges]).flatten(1)))
    end

    # Custom rows are stored top-to-bottom, while their geometry rises from the
    # top of the plinth. Return bottom-up fractions of the complete cabinet
    # envelope so the viewport seam agrees with Builder's realized front.
    def front_row_seam_fractions(cabinet)
      rows = Array(cabinet[:rows])
      return [] if rows.length < 2

      height = cabinet[:height_mm].to_f
      return [] if height <= EPSILON_MM

      cursor = cabinet[:plinth_height_mm].to_f
      rows.reverse[0...-1].each_with_object([]) do |row, result|
        cursor += row[:height].to_f
        fraction = cursor / height
        result << fraction if fraction > 0.0 && fraction < 1.0
      end
    end

    def draw_front_details(view, cabinet)
      front = cabinet[:box][:faces].first
      return unless front && front.length == 4

      drawers = cabinet[:drawers].to_i
      p0, p1, p2, p3 = front
      lines = []
      row_seams = front_row_seam_fractions(cabinet)
      if !row_seams.empty?
        row_seams.each do |fraction|
          left = interpolate(p0, p3, fraction)
          right = interpolate(p1, p2, fraction)
          lines << left << right
        end
      elsif drawers > 1 &&
            (profile = Builder.normalized_drawer_profile(cabinet[:drawer_profile] || 'equal'))
        ratios = Builder::DRAWER_PROFILE_RATIOS[profile]
        fractions = if ratios && ratios.length == drawers
                      ratios[0...-1].inject([]) do |result, ratio|
                        result << (result.last || 0.0) + ratio.to_f
                      end
                    else
                      (1...drawers).map { |index| index.to_f / drawers.to_f }
                    end
        height = cabinet[:height_mm].to_f
        plinth = cabinet[:plinth_height_mm].to_f
        fractions.each do |fraction|
          fraction = (plinth + fraction * (height - plinth)) / height if height > EPSILON_MM
          left = interpolate(p0, p3, fraction)
          right = interpolate(p1, p2, fraction)
          lines << left << right
        end
      else
        (1...drawers).each do |index|
          fraction = index.to_f / drawers.to_f
          left = interpolate(p0, p3, fraction)
          right = interpolate(p1, p2, fraction)
          lines << left << right
        end if drawers > 1
      end

      case current_style
      when 'shaker'
        inset = [face_point(front, 0.10, 0.12), face_point(front, 0.90, 0.12),
                 face_point(front, 0.90, 0.88), face_point(front, 0.10, 0.88)]
        lines.concat(polygon_line_points(inset))
      when 'smooth'
        lines << face_point(front, 0.83, 0.44)
        lines << face_point(front, 0.83, 0.62)
      else
        # A shallow line below the upper edge reads as the Scandi J-pull
        # channel without pretending to manufacture its detailed profile.
        lines << face_point(front, 0.08, 0.88)
        lines << face_point(front, 0.92, 0.88)
      end
      view.line_width = 1
      view.drawing_color = viewport_color(GHOST_EDGE)
      view.draw(GL_LINES, mm_points(lines)) unless lines.empty?
    end

    def draw_fixture(view, fixture)
      polygon = Array(fixture[:polygon])
      return if polygon.length < 3

      kind = fixture[:kind].to_s
      if kind == 'sink'
        fill = SINK_FILL
        edge = SINK_EDGE
        line_palette = SINK_EDGE
      elsif kind == 'cooktop'
        fill = COOKTOP_FILL
        edge = COOKTOP_EDGE
        line_palette = COOKTOP_EDGE
      else
        fill = fixture[:fill_palette] || APPLIANCE_FILL
        edge = fixture[:edge_palette] || APPLIANCE_EDGE
        line_palette = fixture[:line_palette] || APPLIANCE_DETAIL
      end
      draw_faces(view, [polygon], fill)
      view.line_width = 2
      view.drawing_color = viewport_color(edge)
      outline = Array(fixture[:outline])
      view.draw(GL_LINES, mm_points(outline)) unless outline.empty?
      details = Array(fixture[:lines])
      view.drawing_color = viewport_color(line_palette)
      view.draw(GL_LINES, mm_points(details)) unless details.empty?
    end

    # SketchUp can render a transparent quad as two separately blended
    # triangles with an obvious diagonal seam; on some versions one half of a
    # face can even appear as a large wedge. Cabinet boxes and the fixture
    # footprints are rectangles, so send those as GL_QUADS and only triangulate
    # an irregular polygon when one is ever added to the preview contract.
    def draw_faces(view, faces, palette)
      quads = []
      triangles = []
      Array(faces).each do |face|
        points = Array(face)
        if points.length == 4
          quads.concat(points)
        else
          triangles.concat(face_triangles(points))
        end
      end
      view.drawing_color = viewport_color(palette)
      view.draw(GL_QUADS, mm_points(quads)) unless quads.empty?
      view.draw(GL_TRIANGLES, mm_points(triangles)) unless triangles.empty?
    end

    def draw_source_lines(view, edges, palette)
      points = []
      Array(edges).each do |edge|
        next unless edge && edge.respond_to?(:valid?) && edge.valid?

        points << edge.start.position << edge.end.position
      end
      return if points.empty?

      view.line_width = palette == HOVER_LINE ? 4 : 3
      view.drawing_color = viewport_color(palette, false)
      view.draw(GL_LINES, points)
    end

    # Draw this in screen space so the user sees a confirmation immediately,
    # regardless of the selected line's camera position. The banner is still
    # only an Overlay drawing: it creates no model entities and disappears as
    # soon as the native generation transaction finishes.
    def draw_generation_overlay(view)
      has_2d = view.respond_to?(:draw2d)
      has_text = view.respond_to?(:draw_text)
      return unless has_2d || has_text

      viewport_width = view.respond_to?(:vpwidth) ? view.vpwidth.to_f : 0.0
      viewport_height = view.respond_to?(:vpheight) ? view.vpheight.to_f : 0.0
      width = viewport_width > 32.0 ?
              [430.0, viewport_width - 32.0].min : 430.0
      height = 70.0
      x = viewport_width > 0.0 ? (viewport_width - width) / 2.0 : 24.0
      y = viewport_height > 0.0 ? [24.0, viewport_height * 0.08].max : 24.0

      if has_2d && defined?(GL_QUADS)
        view.drawing_color = viewport_color(GENERATION_OVERLAY_FILL, false)
        view.draw2d(GL_QUADS, screen_quad(x, y, x + width, y + height))
        view.drawing_color = viewport_color(GENERATION_OVERLAY_ACCENT, false)
        view.draw2d(GL_QUADS, screen_quad(x, y, x + 5.0, y + height))
      end

      return unless has_text

      view.draw_text([x + 20.0, y + 12.0, 0], 'Generating kitchen...',
                     size: 16, bold: true, color: GENERATION_OVERLAY_TITLE)
      view.draw_text([x + 20.0, y + 39.0, 0],
                     'Creating the layout from highlighted lines',
                     size: 11, color: GENERATION_OVERLAY_SUBTITLE)
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview generation overlay', e)
    end

    # A standalone native preview has no HtmlDialog toast to identify the line
    # orientation selected with Up/Down. Keep this notice short-lived and in
    # screen space so the model itself remains untouched.
    def draw_orientation_notice(view)
      return unless @orientation_notice_label && @orientation_notice_until
      return if Time.now.to_f >= @orientation_notice_until.to_f

      has_2d = view.respond_to?(:draw2d)
      has_text = view.respond_to?(:draw_text)
      return unless has_2d || has_text

      viewport_width = view.respond_to?(:vpwidth) ? view.vpwidth.to_f : 0.0
      viewport_height = view.respond_to?(:vpheight) ? view.vpheight.to_f : 0.0
      width = viewport_width > 32.0 ?
              [430.0, viewport_width - 32.0].min : 430.0
      height = 50.0
      x = viewport_width > 0.0 ? (viewport_width - width) / 2.0 : 24.0
      y = viewport_height > 0.0 ? [24.0, viewport_height * 0.08].max : 24.0

      if has_2d && defined?(GL_QUADS)
        view.drawing_color = viewport_color(GENERATION_OVERLAY_FILL, false)
        view.draw2d(GL_QUADS, screen_quad(x, y, x + width, y + height))
        view.drawing_color = viewport_color(GENERATION_OVERLAY_ACCENT, false)
        view.draw2d(GL_QUADS, screen_quad(x, y, x + 5.0, y + height))
      end

      return unless has_text

      view.draw_text([x + 20.0, y + 15.0, 0],
                     "Line #{@orientation_notice_label}",
                     size: 15, bold: true, color: GENERATION_OVERLAY_TITLE)
      view.draw_text([x + 20.0, y + 35.0, 0],
                     '↑/↓ to change line direction',
                     size: 10, color: GENERATION_OVERLAY_SUBTITLE)
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview orientation notice', e)
    end

    def schedule_orientation_notice_expiry(model)
      return unless defined?(UI) && UI.respond_to?(:start_timer)

      UI.start_timer(ORIENTATION_NOTICE_SECONDS + 0.05, false) do
        if @orientation_notice_until &&
           Time.now.to_f >= @orientation_notice_until.to_f
          @orientation_notice_label = nil
          @orientation_notice_until = nil
        end
        invalidate(model) if active?
      end
    rescue StandardError => e
      KitchenCrafter.log_error('line_preview orientation notice timer', e)
    end

    def screen_quad(x0, y0, x1, y1)
      [Geom::Point3d.new(x0, y0, 0), Geom::Point3d.new(x1, y0, 0),
       Geom::Point3d.new(x1, y1, 0), Geom::Point3d.new(x0, y1, 0)]
    end

    def face_triangles(face)
      return [] unless face && face.length >= 3

      [face[0], face[1], face[2], face[0], face[2], face[3]]
    end

    def interpolate(a, b, fraction)
      [a[0] + ((b[0] - a[0]) * fraction),
       a[1] + ((b[1] - a[1]) * fraction),
       a[2] + ((b[2] - a[2]) * fraction)]
    end

    def face_point(face, horizontal, vertical)
      bottom = interpolate(face[0], face[1], horizontal)
      top = interpolate(face[3], face[2], horizontal)
      interpolate(bottom, top, vertical)
    end

    def polygon_line_points(points)
      Array(points).each_with_index.flat_map do |point, index|
        [point, points[(index + 1) % points.length]]
      end
    end

    def mm_points(points, plan = @plan)
      mm = Builder::MM
      floor = plan.is_a?(Hash) ? plan[:floor_elevation_mm].to_f : 0.0
      Array(points).map do |point|
        Geom::Point3d.new(point[0] * mm, point[1] * mm, (point[2] + floor) * mm)
      end
    end

    def viewport_color(palette, scale_opacity = true)
      alpha = palette[3]
      alpha = (alpha.to_f * (@opacity || DEFAULT_OPACITY)).round if scale_opacity
      Sketchup::Color.new(palette[0], palette[1], palette[2], alpha)
    end

    def preview_error(message)
      message.to_s.sub(/\AREFUSED_[A-Z_]+:\s*/, '')
    end
  end
end

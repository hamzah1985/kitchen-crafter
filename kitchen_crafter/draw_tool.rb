# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter — draw tool.
#
# Pick a cabinet in the dialog, then draw a run of it along a wall, the way
# CAD Drawer draws walls and openings: a ghost of the cabinet follows the
# cursor from the moment the tool starts, a click sets the start of the run on
# the wall line, and the ghost run stretches to the cursor until a click, an
# Enter or a typed length builds it. The next run continues from where the
# last one ended, so a kitchen is "pick, type, Enter; pick, type, Enter".
#
# The line you draw is the BACK of the cabinets (the wall line). The cabinets
# stand on one side of it and their fronts face away from it.
#
#   - Click            sets the start; a second click builds to the cursor.
#   - Type + Enter     builds exactly that length ("2400", "240cm", "2.4m").
#   - "4x" + Enter     builds four cabinets at their own width.
#   - Enter            builds to the cursor.
#   - Double-click     builds and ends the chain (next click starts afresh).
#   - Up / Down        flips the side of the line the cabinets stand on
#                      (Tab does the same).
#   - Left / Right     flips the door hinge side.
#   - Esc              ends the chain; Esc again leaves the tool.
#
# Ruby 2.2 compatible: no `&.`, no squiggly heredocs.

require 'sketchup'

module KitchenCrafter
  module DrawTool
    MIN_RUN_MM = 100.0
    MIN_MODULE_MM = 100.0
    MAX_MODULE_MM = 1200.0
    MAX_MODULES = 60
    AXIS_SNAP_DEGREES = 2.0
    DIRECTION_DEADZONE_MM = 20.0
    VK_TAB = 9
    KEY_LEFT = defined?(VK_LEFT) ? VK_LEFT : 37
    KEY_UP = defined?(VK_UP) ? VK_UP : 38
    KEY_RIGHT = defined?(VK_RIGHT) ? VK_RIGHT : 39
    KEY_DOWN = defined?(VK_DOWN) ? VK_DOWN : 40
    HINGES = %w[left right].freeze
    # Fronts that hang on hinges, so the ghost shows a door-swing mark and
    # Left/Right has a visible effect. Drawer, appliance and open fronts keep
    # the stored hinge but show no mark.
    HINGED_FRONTS = %w[door glass_door display pantry blind fridge_freezer
                       under_counter_fridge].freeze

    # Ghost colours. Alpha is honoured by the viewport overlay, so the model
    # stays readable through the preview.
    GHOST_FILL = [52, 145, 214, 46].freeze
    GHOST_FRONT = [247, 201, 83, 110].freeze
    GHOST_EDGE = [22, 105, 165, 220].freeze
    SWING_LINE = [150, 96, 20, 235].freeze
    WALL_LINE = [255, 140, 0, 255].freeze
    LABEL_FILL = [28, 30, 34, 235].freeze
    LABEL_ACCENT = [255, 183, 42, 255].freeze
    LABEL_TEXT = [244, 244, 246].freeze

    # --- Pure helpers (no SketchUp objects; unit-tested) ---------------------

    # Typed VCB text → [:count, n] for "4x" / "4*", [:length, mm] otherwise, or
    # nil when it is not a usable number. `to_mm` converts a length string to
    # millimetres and may raise or return nil/0 for garbage.
    def self.parse_input(text, to_mm)
      raw = text.to_s.strip
      return nil if raw.empty?

      match = /\A(\d+)\s*[x*]\z/i.match(raw)
      if match
        count = match[1].to_i
        return count >= 1 ? [:count, count] : nil
      end
      return nil unless raw =~ /\A(?:\d|\.)/

      mm = begin
        to_mm.call(raw)
      rescue StandardError => e
        KitchenCrafter.log_error('draw_tool length parse', e)
        nil
      end
      mm = mm.to_f
      mm > 0.0 ? [:length, mm] : nil
    end

    # Module widths (mm) that fill `length_mm`. A fixed-size product (fridge,
    # cooker, ...) is never resized: it is repeated at its own width. Anything
    # else is split into equal modules as close to its nominal width as the
    # length allows, so 2400 of a 600 cabinet is four 600s and 2500 is four 625s.
    def self.plan_run(length_mm, nominal_mm, fixed = false, count = nil)
      nominal = nominal_mm.to_f
      return [] if nominal <= 0.0

      if count
        n = count.to_i
        n = 1 if n < 1
        raise ArgumentError, "Enter at most #{MAX_MODULES} cabinets per run." if n > MAX_MODULES
        return Array.new(n, nominal)
      end

      length = length_mm.to_f
      n = (length / nominal).round
      n = 1 if n < 1
      n = MAX_MODULES if n > MAX_MODULES
      return Array.new(n, nominal) if fixed

      n += 1 while length / n > MAX_MODULE_MM && n < MAX_MODULES
      width = (length / n).round(2)
      width = MIN_MODULE_MM if width < MIN_MODULE_MM
      Array.new(n, width)
    end

    # Match Builder's product normalization before the preview, repeat count,
    # and placement offsets read any dimensions. A recipe slot or stale saved
    # width is not necessarily the manufactured product's width.
    def self.canonical_spec(spec)
      normalized = Builder.normalize_fixed_product_spec(spec)
      normalized = Builder.normalize_base_blind_drawer_door_spec(normalized)
      normalized = Builder.normalize_me188_spec(normalized)
      Builder.normalize_wall_blind_corner_spec(normalized)
    end

    # These hosts contain manufactured panels, so Builder.fixed_product_front?
    # deliberately excludes them from its purchased-hardware-only post passes.
    # Draw still has to respect their fixed installation widths.
    def self.fixed_width_spec?(spec)
      Builder.fixed_product_front?(spec[:front]) ||
        Builder.base_blind_drawer_door?(spec) ||
        Builder.wall_blind_corner_v2?(spec) ||
        !Builder.integrated_hood_product(spec[:front]).nil? ||
        %w[built_in_dishwasher_598 pullout_waste_sorting_600
           under_sink_waste_sorting_600].include?(spec[:front].to_s)
    end

    # [Y depth, Z height] of the footprint in mm. Standalone slabs are authored
    # flat: the Countertop and Open Shelf accessories store the slab depth in
    # `height` and its thickness in `depth`, unlike every other product.
    def self.footprint(spec)
      if spec[:category].to_s == 'Accessories' &&
         (%w[countertop open_shelf integrated_hood_600].include?(spec[:front].to_s) ||
          Builder::COOKTOP_FRONT_KINDS.include?(spec[:front].to_s))
        [spec[:height].to_f, spec[:depth].to_f]
      else
        [spec[:depth].to_f, spec[:height].to_f]
      end
    end

    # Ventilation clearance (both sides) a freestanding fridge keeps in a
    # planned kitchen: Builder centres the appliance in an appliance + 2 x gap
    # slot, so drawn fridges must be spaced the same way.
    def self.side_clearance(spec)
      front = spec[:front].to_s
      slotted = [Builder::FREESTANDING_FRIDGE_836_FRONT,
                 Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT,
                 Builder::FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT].include?(front)
      slotted ? 2.0 * Builder::FREESTANDING_FRIDGE_AIR_GAP : 0.0
    end

    # Frame of one module in the run, in plain millimetres. `dir` is the unit
    # run direction in the XY plane and the drawn line is the BACK of the run.
    # The cabinet's local front is y = 0 facing -Y and its back is y = depth.
    #
    # Unflipped, the cabinets stand on the RIGHT of travel: drawing
    # left-to-right along a wall that is above you in plan puts the cabinets
    # below the wall with their fronts toward you. `flip` stands them on the
    # left instead by turning each module half a turn about the line, never by
    # mirroring the component (x cross y always points up).
    def self.module_frame(start, dir, offset_mm, width_mm, flip, depth_mm = 0.0)
      perp = [-dir[1], dir[0]]
      depth = depth_mm.to_f
      if flip
        reach = offset_mm + width_mm
        { origin: [start[0] + dir[0] * reach + perp[0] * depth,
                   start[1] + dir[1] * reach + perp[1] * depth],
          x: [-dir[0], -dir[1]], y: [-perp[0], -perp[1]] }
      else
        { origin: [start[0] + dir[0] * offset_mm - perp[0] * depth,
                   start[1] + dir[1] * offset_mm - perp[1] * depth],
          x: [dir[0], dir[1]], y: perp }
      end
    end

    def self.normalize_hinge(value)
      HINGES.include?(value.to_s) ? value.to_s : 'left'
    end

    def self.other_hinge(value)
      normalize_hinge(value) == 'left' ? 'right' : 'left'
    end

    def self.hinged_front?(front)
      HINGED_FRONTS.include?(front.to_s)
    end

    # Door-swing mark on the front face in local (x, z) millimetres: two lines
    # from the handle-side corners meeting at the middle of the hinge side, the
    # usual elevation symbol. `hinge` is as seen from the front ('left' is the
    # local x = 0 side). Two doors get a mark each, hinged on the outer sides.
    def self.swing_segments(width_mm, height_mm, hinge, doors = 1)
      w = width_mm.to_f
      h = height_mm.to_f
      return [] if w <= 0.0 || h <= 0.0

      leaves = if doors.to_i >= 2
                 [[0.0, w / 2.0, 'left'], [w / 2.0, w, 'right']]
               else
                 [[0.0, w, normalize_hinge(hinge)]]
               end
      z0 = h * 0.12
      z1 = h * 0.88
      segments = []
      leaves.each do |x0, x1, side|
        inset = (x1 - x0) * 0.08
        a = x0 + inset
        b = x1 - inset
        hinge_x, handle_x = side == 'left' ? [a, b] : [b, a]
        apex = [hinge_x, (z0 + z1) / 2.0]
        segments << [[handle_x, z1], apex] << [apex, [handle_x, z0]]
      end
      segments
    end

    # --- Session state shared with the dialog callbacks ----------------------

    class << self
      attr_accessor :tool
    end

    # Hand a cabinet to the running tool, or start one. Called by the dialog.
    def self.start(model, args)
      if tool && tool.active? && tool.model.equal?(model)
        tool.set_cabinet(args)
      else
        self.tool = Tool.new(model, args)
        model.select_tool(tool)
      end
      true
    end

    def self.stop(model)
      return false unless tool && tool.active? && tool.model.equal?(model)

      model.select_tool(nil)
      true
    end

    # ------------------------------------------------------------------------
    class Tool
      attr_reader :model

      # args: :spec, :style, :ftype, :fvalue, :opts (mm spec, symbol keys).
      def initialize(model, args)
        @model = model
        @active = false
        @flip = false
        @anchor = nil
        @dir = nil
        @cursor_run_mm = nil
        @hover = nil
        @mouse = nil
        @preview = []
        set_args(args)
        @hinge = DrawTool.normalize_hinge(@opts[:hinge])
      end

      def active?
        @active
      end

      def set_cabinet(args)
        set_args(args)
        @hinge = DrawTool.normalize_hinge(@opts[:hinge])
        refresh_preview
        update_status
        @model.active_view.invalidate if @model.active_view
      end

      def activate
        @active = true
        @ip = Sketchup::InputPoint.new
        @ref_ip = nil
        update_status
        @model.active_view.invalidate if @model.active_view
      end

      def deactivate(view)
        @active = false
        Sketchup.vcb_label = ''
        Sketchup.vcb_value = ''
        view.invalidate if view
      end

      # Orbit / pan hand-offs keep the run and the ghost exactly as they were.
      def suspend(view)
        view.invalidate if view
      end

      def resume(view)
        update_status
        view.invalidate if view
      end

      def enableVCB?
        true
      end

      # reason 0 = Esc, 1 = tool re-selected, 2 = Undo. An undo may have just
      # removed the cabinets the chain continues from, so it ends the chain.
      def onCancel(reason, view)
        if reason.to_i != 0
          end_chain
        elsif @anchor
          end_chain
        else
          @model.select_tool(nil)
        end
        update_status
        view.invalidate if view
      end

      def onMouseMove(_flags, x, y, view)
        @mouse = [x, y]
        pick(view, x, y)
        view.tooltip = @ip.tooltip if @ip.valid?
        if @anchor && @ip.valid?
          follow_cursor
        elsif @ip.valid?
          @hover = @ip.position
          refresh_preview
        end
        view.invalidate
      end

      def onLButtonDown(_flags, x, y, view)
        pick(view, x, y)
        return unless @ip.valid?

        if @anchor.nil?
          set_anchor(@ip.position)
        else
          follow_cursor
          commit(@cursor_run_mm, nil) if @cursor_run_mm
        end
        view.invalidate
      end

      # The click that precedes the double-click already built the run (the
      # second press lands on the new end and is ignored as a zero-length run),
      # so a double-click only has to end the chain.
      def onLButtonDoubleClick(_flags, _x, _y, view)
        end_chain
        update_status
        view.invalidate
      end

      def onReturn(view)
        return UI.beep unless @anchor && @dir

        if @cursor_run_mm
          commit(@cursor_run_mm, nil)
        else
          UI.beep
        end
        view.invalidate
      end

      def onUserText(text, view)
        unless @anchor && @dir
          UI.beep
          Sketchup.status_text = 'Kitchen Crafter: click the start of the run first, then type a length.'
          return
        end

        parsed = DrawTool.parse_input(text, lambda do |raw|
          raw.to_l.to_f / Builder::MM
        end)
        unless parsed
          UI.beep
          Sketchup.status_text = 'Kitchen Crafter: type a length such as 2400, 240cm or 2.4m, or a count such as 4x.'
          return
        end

        if parsed[0] == :count
          if parsed[1] > MAX_MODULES
            UI.beep
            Sketchup.status_text = "Kitchen Crafter: enter at most #{MAX_MODULES} cabinets per run."
            return
          end
          commit(nil, parsed[1])
        else
          commit(parsed[1], nil)
        end
        view.invalidate
      end

      # Up/Down (and Tab) flip the side, Left/Right flip the hinge — the same
      # split as CAD Drawer's opening tool. Holding a key does not keep
      # toggling it.
      def onKeyDown(key, repeat, _flags, view)
        action = case key
                 when KEY_UP, KEY_DOWN, VK_TAB then :side
                 when KEY_LEFT, KEY_RIGHT then :hinge
                 end
        return false unless action
        return true if repeat.to_i > 1

        action == :side ? flip_side(view) : flip_hinge(view)
        true
      rescue StandardError => e
        KitchenCrafter.log_error('draw_tool onKeyDown', e)
        false
      end

      def getMenu(menu)
        menu.add_item('Flip Cabinet Side (Up/Down)') { flip_side(@model.active_view) }
        menu.add_item('Flip Door Hinge (Left/Right)') { flip_hinge(@model.active_view) }
        menu.add_item('End This Run') do
          end_chain
          update_status
          @model.active_view.invalidate
        end
        menu.add_item('Exit Draw') { @model.select_tool(nil) }
      end

      def draw(view)
        @ip.draw(view) if @ip && @ip.valid? && @ip.display?
        draw_wall_line(view)
        draw_ghost(view) unless @preview.empty?
        draw_label(view)
      rescue StandardError => e
        KitchenCrafter.log_error('draw_tool draw', e)
      end

      def getExtents
        bounds = Geom::BoundingBox.new
        bounds.add(@anchor) if @anchor
        @preview.each do |box|
          box[:corners].each { |point| bounds.add(point) }
        end
        bounds
      end

      private

      def set_args(args)
        @spec = DrawTool.canonical_spec(args[:spec])
        @style = args[:style]
        @ftype = args[:ftype]
        @fvalue = args[:fvalue]
        @opts = args[:opts] || {}
      end

      def fixed_product?
        DrawTool.fixed_width_spec?(@spec)
      end

      def nominal_mm
        @spec[:width].to_f + DrawTool.side_clearance(@spec)
      end

      def pick(view, x, y)
        if @anchor
          @ref_ip ||= Sketchup::InputPoint.new(@anchor)
          @ip.pick(view, x, y, @ref_ip)
        else
          @ip.pick(view, x, y)
        end
      end

      def set_anchor(point)
        @anchor = Geom::Point3d.new(point.x, point.y, point.z)
        @ref_ip = Sketchup::InputPoint.new(@anchor)
        @cursor_run_mm = nil
        @hover = nil
        refresh_preview
        update_status
      end

      def end_chain
        @anchor = nil
        @ref_ip = nil
        @cursor_run_mm = nil
        refresh_preview
      end

      def flip_side(view)
        @flip = !@flip
        refresh_preview
        update_status
        view.invalidate if view
      end

      def flip_hinge(view)
        @hinge = DrawTool.other_hinge(@hinge)
        refresh_preview
        update_status
        unless DrawTool.hinged_front?(@spec[:front])
          Sketchup.status_text = "Kitchen Crafter · Draw: hinge set to #{@hinge} " \
                                 '(it only shows on door fronts).'
        end
        view.invalidate if view
      end

      # Aim the run at the cursor. Inside the dead zone the previous direction
      # stands, which is what keeps a chain pointing on after a typed length
      # (the cursor is then still sitting on the old end of the run).
      def follow_cursor
        pos = @ip.position
        vec = Geom::Vector3d.new(pos.x - @anchor.x, pos.y - @anchor.y, 0)
        if vec.length < DIRECTION_DEADZONE_MM * Builder::MM
          @cursor_run_mm = nil
          refresh_preview
          return
        end

        dir = snap_to_axis(vec.normalize)
        @dir = dir
        @cursor_run_mm = (vec.dot(dir) / Builder::MM).round
        @cursor_run_mm = nil if @cursor_run_mm < MIN_RUN_MM
        refresh_preview
      end

      def snap_to_axis(dir)
        limit = AXIS_SNAP_DEGREES.degrees
        [Geom::Vector3d.new(1, 0, 0), Geom::Vector3d.new(-1, 0, 0),
         Geom::Vector3d.new(0, 1, 0), Geom::Vector3d.new(0, -1, 0)].each do |axis|
          return axis if dir.angle_between(axis) < limit
        end
        dir
      end

      def plan_for(length_mm, count)
        DrawTool.plan_run(length_mm, nominal_mm, fixed_product?, count)
      end

      def run_dir
        @dir || Geom::Vector3d.new(1, 0, 0)
      end

      # What the ghost shows: the run to the cursor once a start is set, or
      # (before the first click, and while the cursor is back on the start of
      # a chain) a single cabinet standing where the next run would begin.
      def refresh_preview
        @preview = []
        if @anchor && @dir && @cursor_run_mm
          @preview = ghost_boxes(@anchor, @dir, plan_for(@cursor_run_mm, nil))
          Sketchup.vcb_label = 'Length'
          Sketchup.vcb_value = Sketchup.format_length(@cursor_run_mm * Builder::MM)
        elsif @anchor
          @preview = ghost_boxes(@anchor, run_dir, [nominal_mm])
        elsif @hover
          @preview = ghost_boxes(@hover, run_dir, [nominal_mm])
        end
      end

      def run_summary
        widths = plan_for(@cursor_run_mm, nil)
        "#{Sketchup.format_length(widths.inject(0.0) { |a, b| a + b } * Builder::MM)}" \
          "  ·  #{widths.length} × #{Sketchup.format_length(widths.first * Builder::MM)}"
      end

      def ghost_boxes(start_point, dir_vector, widths)
        depth, height = DrawTool.footprint(@spec)
        dir = [dir_vector.x, dir_vector.y]
        start = [start_point.x / Builder::MM, start_point.y / Builder::MM]
        z = start_point.z
        hinged = DrawTool.hinged_front?(@spec[:front])
        doors = @opts[:doors].to_i
        offset = 0.0
        widths.map do |width|
          frame = DrawTool.module_frame(start, dir, offset, width, @flip, depth)
          offset += width
          corner = lambda do |lx, ly, lz|
            Geom::Point3d.new(
              (frame[:origin][0] + frame[:x][0] * lx + frame[:y][0] * ly) * Builder::MM,
              (frame[:origin][1] + frame[:x][1] * lx + frame[:y][1] * ly) * Builder::MM,
              z + lz * Builder::MM
            )
          end
          b = [corner.call(0, 0, 0), corner.call(width, 0, 0),
               corner.call(width, depth, 0), corner.call(0, depth, 0)]
          t = [corner.call(0, 0, height), corner.call(width, 0, height),
               corner.call(width, depth, height), corner.call(0, depth, height)]
          edges = []
          4.times do |i|
            j = (i + 1) % 4
            edges << b[i] << b[j] << t[i] << t[j] << b[i] << t[i]
          end
          swing = []
          if hinged
            DrawTool.swing_segments(width, height, @hinge, doors).each do |p, q|
              swing << corner.call(p[0], 0, p[1]) << corner.call(q[0], 0, q[1])
            end
          end
          { corners: b + t,
            front: [b[0], b[1], t[1], t[0]],
            faces: [b[1], b[2], t[2], t[1], # right side
                    b[2], b[3], t[3], t[2], # back
                    b[3], b[0], t[0], t[3], # left side
                    t[0], t[1], t[2], t[3]], # top
            edges: edges, swing: swing }
        end
      end

      def draw_ghost(view)
        view.line_stipple = ''
        view.drawing_color = Sketchup::Color.new(*GHOST_FILL)
        @preview.each { |box| view.draw(GL_QUADS, box[:faces]) }
        view.drawing_color = Sketchup::Color.new(*GHOST_FRONT)
        @preview.each { |box| view.draw(GL_QUADS, box[:front]) }
        view.line_width = 1
        view.drawing_color = Sketchup::Color.new(*GHOST_EDGE)
        @preview.each { |box| view.draw(GL_LINES, box[:edges]) }
        swing = []
        @preview.each { |box| swing.concat(box[:swing]) }
        return if swing.empty?

        view.line_width = 2
        view.drawing_color = Sketchup::Color.new(*SWING_LINE)
        view.draw(GL_LINES, swing)
      end

      # The wall line being drawn: from the start of the run to its end.
      def draw_wall_line(view)
        return unless @anchor

        view.line_stipple = ''
        view.line_width = 3
        view.drawing_color = Sketchup::Color.new(*WALL_LINE)
        if @dir && @cursor_run_mm
          total = plan_for(@cursor_run_mm, nil).inject(0.0) { |a, b| a + b }
          view.draw(GL_LINES, [@anchor, @anchor.offset(@dir, total * Builder::MM)])
        end
        view.draw_points([@anchor], 9, 2, Sketchup::Color.new(*WALL_LINE))
      end

      # Live dimension label beside the cursor, styled like the resizers'.
      def draw_label(view)
        return unless @mouse && !@preview.empty?

        text = if @anchor && @dir && @cursor_run_mm
                 run_summary
               else
                 "#{Sketchup.format_length(nominal_mm * Builder::MM)}  ·  " \
                   "hinge #{@hinge}"
               end
        scale = pixel_scale
        x = @mouse[0] + 20 * scale
        y = @mouse[1] + 14 * scale
        width = (18 + text.length * 7) * scale
        height = 22 * scale
        quad = [Geom::Point3d.new(x, y, 0), Geom::Point3d.new(x + width, y, 0),
                Geom::Point3d.new(x + width, y + height, 0), Geom::Point3d.new(x, y + height, 0)]
        view.drawing_color = Sketchup::Color.new(*LABEL_FILL)
        view.draw2d(GL_QUADS, quad)
        accent = quad.map { |point| Geom::Point3d.new([point.x, x + 3 * scale].min, point.y, 0) }
        view.drawing_color = Sketchup::Color.new(*LABEL_ACCENT)
        view.draw2d(GL_QUADS, accent)
        view.draw_text(Geom::Point3d.new(x + 10 * scale, y + 4 * scale, 0), text,
                       size: 12, bold: true, color: LABEL_TEXT)
      end

      # Before SketchUp 2025, Tool mouse coordinates are physical pixels while
      # draw2d is not DPI-scaled; from 2025 both are logical pixels.
      def pixel_scale
        version = Sketchup.respond_to?(:version) ? Sketchup.version.to_i : 25
        return 1.0 if version >= 25
        return 1.0 unless UI.respond_to?(:scale_factor)

        [UI.scale_factor.to_f, 1.0].max
      rescue StandardError => e
        KitchenCrafter.log_error('draw_tool pixel scale', e)
        1.0
      end

      # Build the run in ONE operation, so a single Undo removes it.
      def commit(length_mm, count)
        return false unless @anchor && @dir

        widths = plan_for(length_mm, count)
        return false if widths.empty?

        total = widths.inject(0.0) { |a, b| a + b }
        depth = DrawTool.footprint(@spec)[0]
        operation_open = false
        @model.start_operation('Draw Cabinets', true)
        operation_open = true
        definitions = {}
        instances = []
        start = [@anchor.x / Builder::MM, @anchor.y / Builder::MM]
        dir = [@dir.x, @dir.y]
        offset = 0.0
        widths.each do |width|
          key = width.round(2)
          definitions[key] ||= build_definition(width)
          frame = DrawTool.module_frame(start, dir, offset, width, @flip, depth)
          offset += width
          origin = Geom::Point3d.new(frame[:origin][0] * Builder::MM,
                                     frame[:origin][1] * Builder::MM, @anchor.z)
          transform = Geom::Transformation.new(
            origin,
            Geom::Vector3d.new(frame[:x][0], frame[:x][1], 0),
            Geom::Vector3d.new(frame[:y][0], frame[:y][1], 0)
          )
          instances << @model.active_entities.add_instance(definitions[key], transform)
        end
        @model.commit_operation
        operation_open = false

        @model.selection.clear
        instances.each { |instance| @model.selection.add(instance) }
        continue_from(total)
        true
      rescue StandardError => e
        @model.abort_operation if operation_open
        message = "[Kitchen Crafter] Could not draw cabinets: #{e.message}"
        puts message
        UI.messagebox(message)
        false
      end

      # The hinge chosen with Left/Right is part of the build options, so it
      # reaches the stamp and a later Update/Resize keeps it.
      def build_definition(width)
        clearance = DrawTool.side_clearance(@spec)
        opts = @opts.merge(hinge: @hinge)
        if clearance > 0.0
          # The module is the whole ventilation slot; Builder keeps the
          # appliance at its own width and centres it inside.
          spec = @spec.dup
          opts[:fixed_slot_width_mm] = width
        else
          spec = @spec.merge(width: width)
        end
        defn = KitchenCrafter::Main.build_cabinet_definition(
          @model, spec, @style, @ftype, @fvalue, opts
        )
        raise KitchenCrafter::Main.build_failure_message('the cabinet', Builder) unless defn

        defn
      end

      # The next run starts where this one ended and carries straight on until
      # the cursor says otherwise.
      def continue_from(total_mm)
        @anchor = @anchor.offset(@dir, total_mm * Builder::MM)
        @ref_ip = Sketchup::InputPoint.new(@anchor)
        @cursor_run_mm = nil
        refresh_preview
        update_status
        @model.active_view.invalidate if @model.active_view
      end

      def update_status
        side = @flip ? 'left' : 'right'
        keys = "Up/Down flips the side (now #{side} of the line), " \
               "Left/Right flips the hinge (now #{@hinge})."
        text = if @anchor
                 'Type a length and press Enter, or click the end point; ' \
                   "double-click or Esc ends the run. #{keys}"
               else
                 "Click the wall line where the run starts. #{keys}"
               end
        Sketchup.status_text = "Kitchen Crafter · Draw: #{text}"
        Sketchup.vcb_label = 'Length'
      end
    end
  end
end

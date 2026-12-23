# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
require 'sketchup'

module KitchenCrafter
  # Draws an exact managed set along wall backs. Hover creates no model
  # entities; the supplied commit callback owns the one undoable build.
  module SetDrawTool
    OVERLAY_ID = 'bogdan.kitchen_crafter.set_draw'.freeze
    BOX_EDGES = [[0,1],[1,2],[2,3],[3,0],[4,5],[5,6],[6,7],[7,4],
                 [0,4],[1,5],[2,6],[3,7]].freeze
    class << self
      attr_accessor :tool
    end

    def self.plan(draft, start_point, end_point, return_point = nil, flip = false, settings = nil)
      input = LayoutContract.deep_copy(draft)
      input['rotation'] = 0 # The picks define the new world orientation.
      start = start_point.map { |v| Float(v) }
      ending = end_point.map { |v| Float(v) }
      raise ArgumentError, 'Pick finite model points.' unless (start + ending).all?(&:finite?)
      dx, dy = ending[0] - start[0], ending[1] - start[1]
      length = Math.sqrt(dx * dx + dy * dy)
      raise ArgumentError, 'Move along the main wall to set its length.' unless length >= 200.0
      along = [dx / length, dy / length]
      right = [along[1], -along[0]]
      lengths = [length]
      if input['rows'].length == 2
        raise ArgumentError, 'For an L set, draw the main wall from the inside corner.' if flip
        if return_point
          point = return_point.map { |v| Float(v) }
          raise ArgumentError, 'Pick finite model points.' unless point.all?(&:finite?)
          return_length = (point[0] - start[0]) * right[0] + (point[1] - start[1]) * right[1]
          raise ArgumentError, 'Draw the return from the corner along the highlighted side.' unless return_length > 0.0
          lengths << return_length
        else
          lengths << KitchenSets.recipe(input)['runs'][1]['clear_length_mm']
        end
      end
      fitted = KitchenSets.fit_to_lengths(input, lengths)
      recipe = KitchenSets.recipe(fitted, settings)
      axis = flip ? along.map { |v| -v } : along
      away = [-axis[1], axis[0]]
      anchor = flip ? ending : start
      depth = recipe['build_settings']['resolved_dimensions']['cabinet_depth_mm']
      frame = { 'origin_mm' => [anchor[0] - away[0] * depth, anchor[1] - away[1] * depth, start[2] || 0.0],
                'x_axis' => axis, 'y_axis' => away }
      { :draft => fitted, :recipe => recipe, :frame => frame, :lengths => lengths }
    end

    def self.world_point(frame, x, y, z)
      origin, axis, away = frame.values_at('origin_mm', 'x_axis', 'y_axis')
      [origin[0] + axis[0] * x + away[0] * y,
       origin[1] + axis[1] * x + away[1] * y, origin[2] + z]
    end

    def self.outline(plan)
      recipe, frame = plan.values_at(:recipe, :frame)
      entries = recipe['modules'].each_with_object({}) { |entry, index| index[entry['id']] = entry }
      lines = []
      recipe['runs'].each do |run|
        %w[base wall].each do |level|
          band = run['levels'][level]
          next unless band
          spans = level == 'wall' ? band['spans_mm'] : [[LayoutBuilder.takeoff_at_start(recipe, run, level), nil]]
          groups = LayoutBuilder.split_ids_into_spans(band['module_ids_start_to_end'], entries, spans)
          raise ArgumentError, 'The set preview modules do not fit their declared spans.' unless groups
          axis = run['direction']; away = run['room_facing_normal'].map { |v| -v }
          groups.each_with_index do |ids, index|
            cursor = spans[index][0]
            ids.each do |id|
              entry = entries[id]
              width, depth, height = entry.values_at('width_mm','depth_mm','height_mm').map(&:to_f)
              offset = LayoutBuilder.depth_offset_mm(entry, run)
              x = run['origin_mm'][0] + axis[0] * cursor + away[0] * offset
              y = run['origin_mm'][1] + axis[1] * cursor + away[1] * offset
              z = level == 'wall' ? band['mount_height_mm'].to_f : 0.0
              corners = [[0,0,0],[width,0,0],[width,depth,0],[0,depth,0],
                         [0,0,height],[width,0,height],[width,depth,height],[0,depth,height]].map do |p|
                world_point(frame, x + axis[0] * p[0] + away[0] * p[1],
                            y + axis[1] * p[0] + away[1] * p[1], z + p[2])
              end
              BOX_EDGES.each { |edge| lines << corners[edge[0]] << corners[edge[1]] }
              cursor += width
            end
          end
        end
      end
      lines
    end

    if defined?(Sketchup::Overlay) # rubocop:disable SketchupSuggestions/Compatibility -- guarded optional SketchUp API
      class PreviewOverlay < Sketchup::Overlay
        def initialize(owner)
          super(OVERLAY_ID, 'Kitchen Set Drawing', description: 'Kitchen set pencil preview')
          @owner = owner
        end
        def draw(view); @owner.render(view); end
        def getExtents; @owner.getExtents; end
      end
    end

    def self.start(model, draft, settings, on_commit, on_finished)
      tool.finish(nil) if tool && tool.active?
      self.tool = Tool.new(model, draft, settings, on_commit, on_finished)
      tool.attach_overlay
      model.select_tool(tool)
      true
    rescue StandardError
      tool.finish(nil, false) if tool && tool.active?
      raise
    end

    def self.stop(model)
      return false unless tool && tool.active? && tool.model.equal?(model)
      tool.finish(nil)
      true
    end

    class Tool
      attr_reader :model
      def initialize(model, draft, settings, commit, finished)
        @model, @draft, @settings, @commit, @finished = model, LayoutContract.deep_copy(draft), settings, commit, finished
        @active, @flip, @lines = true, false, []
        @input_active = false
        @anchor = @main_end = @hover = @plan = @error = nil
      end
      def active?; @active; end
      def l_shape?; @draft['rows'].length == 2; end
      def activate
        @input_active = true
        @ip = Sketchup::InputPoint.new
        update_status
      end
      # The overlay and picks remain owned by this model during tool handoffs.
      def deactivate(view); @input_active = false; maintain_overlay; view.invalidate if view; end
      def suspend(view); @input_active = false; view.invalidate if view; end
      def resume(view)
        return @model.select_tool(nil) unless @active
        @input_active = true
        maintain_overlay; update_status; view.invalidate if view
      end
      def enableVCB?; true; end

      def attach_overlay
        return unless defined?(PreviewOverlay) && @model.respond_to?(:overlays)
        manager = @model.overlays
        manager.each { |item| manager.remove(item) if item.respond_to?(:overlay_id) && item.overlay_id == OVERLAY_ID }
        overlay = PreviewOverlay.new(self)
        if manager.add(overlay)
          @overlay = overlay
          @overlay.enabled = true
        else
          raise 'The set drawing overlay could not be registered.'
        end
      rescue StandardError => error
        KitchenCrafter.log_error('set draw overlay', error)
      end

      def maintain_overlay
        return unless @active && @overlay
        overlay = @overlay
        overlay.enabled = true
        if defined?(UI) && UI.respond_to?(:start_timer)
          UI.start_timer(0, false) { overlay.enabled = true if @active && @overlay.equal?(overlay) }
        end
      rescue StandardError => error
        KitchenCrafter.log_error('set draw overlay handoff', error)
      end

      def finish(fitted, notify = true)
        return unless @active
        @active = false
        begin
          @model.overlays.remove(@overlay) if @overlay && @model.respond_to?(:overlays)
        rescue StandardError => error
          KitchenCrafter.log_error('set draw overlay removal', error)
        end
        @overlay = nil
        begin
          current = !Sketchup.respond_to?(:active_model) || Sketchup.active_model.equal?(@model)
          if current && @input_active
            Sketchup.vcb_label = '' if Sketchup.respond_to?(:vcb_label=)
            Sketchup.vcb_value = '' if Sketchup.respond_to?(:vcb_value=)
            @model.select_tool(nil)
          end
        rescue StandardError => error
          KitchenCrafter.log_error('set draw tool reset', error)
        end
        @finished.call(fitted) if @finished && notify
        @model.active_view.invalidate
      rescue StandardError => error
        KitchenCrafter.log_error('set draw finish', error)
      end

      def onCancel(reason, view)
        if @anchor && reason.to_i == 0
          @anchor = @main_end = @plan = @error = nil; @lines = []; update_status
        else
          finish(nil)
        end
        view.invalidate
      end

      def pick(view, x, y)
        @ip.pick(view, x, y)
        return nil unless @ip.valid?
        p = @ip.position
        [p.x / Builder::MM, p.y / Builder::MM, p.z / Builder::MM]
      end

      def onMouseMove(_flags, x, y, view)
        @hover = pick(view, x, y)
        refresh(@hover) if @anchor && @hover
        view.tooltip = @ip.tooltip if @ip.valid?
        view.invalidate
      end

      def refresh(point)
        @plan = SetDrawTool.plan(@draft, @anchor, @main_end || point,
                                 @main_end ? point : nil, @flip, @settings)
        @lines = SetDrawTool.outline(@plan).map { |p| Geom::Point3d.new(p.map { |v| v * Builder::MM }) }
        @error = nil
        length = @plan[:lengths][@main_end ? 1 : 0]
        Sketchup.vcb_value = if defined?(KitchenCrafter::Main) && KitchenCrafter::Main.respond_to?(:display_length)
                               KitchenCrafter::Main.display_length(length)
                             else
                               "#{length.round} mm"
                             end
      rescue StandardError => error
        @plan = nil; @lines = []; @error = error.message
      end

      def onLButtonDown(_flags, x, y, view)
        point = pick(view, x, y)
        return unless point
        if !@anchor
          @anchor = point; update_status
        else
          accept(point)
        end
        view.invalidate
      end

      def accept(point)
        refresh(point)
        return reject unless @plan
        if l_shape? && !@main_end
          @main_end = point; @plan = nil; @lines = []; @error = nil; update_status
        else
          raise 'The active model changed. Start drawing this set again.' if Sketchup.respond_to?(:active_model) && !Sketchup.active_model.equal?(@model)
          @commit.call(@plan[:draft], @plan[:recipe], @plan[:frame])
          finish(@plan[:draft].merge('rotation' => @draft['rotation'] || 0))
        end
      rescue StandardError => error
        KitchenCrafter.log_error('draw kitchen set', error)
        @error = error.message; reject
      end

      def reject
        UI.beep if UI.respond_to?(:beep)
        Sketchup.status_text = "Kitchen Crafter: #{@error}"
        false
      end

      def onReturn(view)
        accept(@hover) if @anchor && @hover
        view.invalidate
      end

      def onUserText(text, view)
        return reject unless @anchor && (@main_end || @hover)
        parsed = DrawTool.parse_input(text, lambda { |raw| raw.to_l.to_f / Builder::MM })
        unless parsed && parsed[0] == :length
          @error = 'Enter a wall length, for example 300cm or 3m.'; return reject
        end
        point = @main_end || @hover
        dx, dy = point[0] - @anchor[0], point[1] - @anchor[1]
        size = Math.sqrt(dx * dx + dy * dy)
        return reject unless size > 0
        axis = @main_end ? [dy / size, -dx / size] : [dx / size, dy / size]
        accept([@anchor[0] + axis[0] * parsed[1], @anchor[1] + axis[1] * parsed[1], @anchor[2]])
        view.invalidate
      end

      def onKeyDown(key, repeat, _flags, view)
        return false unless [38,40,9].include?(key)
        return true if repeat.to_i > 1
        if l_shape?
          @error = 'For an L set, draw from the inside corner along the main wall, then the highlighted return.'
          reject
        else
          @flip = !@flip; refresh(@hover) if @anchor && @hover
        end
        view.invalidate; true
      end

      def draw(view)
        return if @overlay && (!@overlay.respond_to?(:enabled?) || @overlay.enabled?)
        render(view)
      end
      def render(view)
        return unless @active
        @ip.draw(view) if @ip && @ip.valid? && @ip.display?
        view.drawing_color = Sketchup::Color.new(40,120,175)
        view.line_width = 1.5
        view.draw(GL_LINES, @lines) unless @lines.empty?
        if @anchor && @hover
          a = Geom::Point3d.new(@anchor.map { |v| v * Builder::MM })
          b = @main_end || @hover
          b = Geom::Point3d.new(b.map { |v| v * Builder::MM })
          view.drawing_color = Sketchup::Color.new(@error ? 190 : 40, @error ? 60 : 145, 70)
          view.draw(GL_LINES,[a,b])
          if @main_end
            dx,dy=@main_end[0]-@anchor[0],@main_end[1]-@anchor[1];length=Math.sqrt(dx*dx+dy*dy)
            hint=Geom::Point3d.new((@anchor[0]+dy/length*2000)*Builder::MM,(@anchor[1]-dx/length*2000)*Builder::MM,@anchor[2]*Builder::MM)
            view.draw(GL_LINES,[a,hint])
          end
        end
        view.draw_text(Geom::Point3d.new(15,25,0), @error || instructions,
                       :color => Sketchup::Color.new(35,65,45), :size => 12)
      rescue StandardError => error
        KitchenCrafter.log_error('set draw render', error)
      end
      def getExtents
        bounds=Geom::BoundingBox.new
        @lines.each { |p| bounds.add(p) }
        bounds
      end
      def instructions
        return l_shape? ? 'Click the inside wall corner to start the L set.' : 'Click the start of the kitchen wall.' unless @anchor
        return 'Click the perpendicular return endpoint, or type its length. Esc cancels.' if @main_end
        'Click the main wall endpoint, or type its length. Up/Down changes the side for straight sets.'
      end
      def update_status
        Sketchup.status_text = "Kitchen Crafter: #{instructions}"
        Sketchup.vcb_label = @main_end ? 'Return length' : 'Main length'
      end
    end
  end
end

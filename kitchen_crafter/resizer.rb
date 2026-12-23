# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter — parametric stretch tool.
#
# FredoScale-style box stretching for PLACED CABINETS ONLY: grab a face grip on
# the cabinet's bounding box and drag (or type a length). Instead of scaling
# geometry — which fattens the 18 mm boards and the plinth into nonsense — the
# tool edits ONE dimension in the cabinet's stamped recipe and rebuilds it in
# place, so panels/plinth/reveals stay true and the doors, drawers and shelves
# recompute to fit.
#
# Interaction:
#   - Activate, click a stamped cabinet (or pre-select one) → 6 face grips.
#   - Drag a grip along its axis; a ghost box + live dimension follows.
#   - Release to rebuild. The face OPPOSITE the grip stays anchored.
#   - Hover/drag a grip, then type a value (e.g. "80cm", 750mm") for that
#     dimension exactly. Esc backs out; Esc again exits to Select.

require 'sketchup'
require 'json'

module KitchenCrafter
  module Resizer
    # Grip axis → stamped spec field. Colour is revealed only on hover/drag (the
    # idle handle is neutral); width=red, height=green, depth=blue per the legend.
    # Only a lower bound on size (a board can't be thinner than its parts).
    AXES = {
      0 => { key: 'width',  label: 'Width',  min: 100, color: [216, 64, 52], cursor: 'cursor_resize_h.png' },
      1 => { key: 'depth',  label: 'Depth',  min: 100, color: [40, 110, 220], cursor: 'cursor_resize_d.png' },
      2 => { key: 'height', label: 'Height', min: 150, color: [58, 150, 74], cursor: 'cursor_resize_v.png' }
    }.freeze

    # Progressive-disclosure handle radii (px): small & faint idle → grows on
    # hover → grows again while dragging.
    R_IDLE  = 3.2
    R_HOVER = 7.0
    R_DRAG  = 8.0
    HIT_PX  = 13         # pick radius around a handle, px
    # Mirrors the island recipe's own module width bounds, so a drag can never
    # produce a width IslandBuilder.normalize would reject.
    ISLAND_MODULE_MIN_WIDTH = 200
    ISLAND_MODULE_MAX_WIDTH = 1200
    WHITE   = [255, 255, 255].freeze
    TRANSFORM_TOLERANCE = 1.0e-4
    # LayoutBuilder::MODULE_ID_ATTRIBUTE, spelled out so the resizer's
    # eligibility checks do not depend on the layout builder being loaded.
    AUTO_MODULE_ID_KEY = 'layout_module_id'.freeze

    def self.cursor_id(filename)
      @cursor_ids ||= {}
      directory = File.join(File.dirname(__FILE__.dup.force_encoding(::Encoding::UTF_8)), 'icons')
      vector = Sketchup.platform == :platform_osx ? '.pdf' : '.svg'
      names = [filename.sub(/\.png\z/, vector), filename]
      names.each do |name|
        path = File.join(directory, name)
        next unless File.file?(path)
        return @cursor_ids[path] if @cursor_ids.key?(path)

        begin
          id = UI.create_cursor(path, 16, 16)
          if id && id != 0
            @cursor_ids[path] = id
            return id
          end
        rescue StandardError => e
          KitchenCrafter.log_error('resize cursor', e)
        end
      end
      nil
    end

    # `target`/`root` let the native context menu hand over the exact cabinet
    # it was opened on. A cabinet nested in a generated kitchen is not in the
    # selection (the kitchen is), so the tool could not adopt it otherwise.
    def self.activate_tool(target = nil, root = nil)
      model = Sketchup.active_model
      unless model
        UI.messagebox('Open a SketchUp model before resizing a cabinet.') if defined?(UI)
        return false
      end

      model.select_tool(StretchTool.new(target, root))
      true
    end

    # Used by the native SketchUp context-menu hook to decide whether the
    # selected entity can safely enter the scalar stretch workflow. Managed
    # islands keep their authoritative module widths in an island recipe and
    # must continue through the Island editor instead.
    def self.resizable_entity?(entity)
      StretchTool.resizable_entity?(entity)
    end

    # ------------------------------------------------------------------------
    class StretchTool
      def self.managed_island_settings?(settings)
        return false unless settings

        settings['category'].to_s == 'Island' ||
          IslandBuilder.nested_member_settings?(settings)
      end

      # A nested island bay IS resizable, but only through its island recipe:
      # the drag edits the recipe's module width and the whole island rebuilds,
      # so the neighbouring bays, the plinth and the one continuous worktop stay
      # in step. Fixed-slot appliance bays keep their exact width and stay out.
      def self.island_module_settings?(settings)
        return false unless settings
        return false unless settings['island_role'].to_s == 'module'
        return false if settings['category'].to_s == 'Island'

        !IslandBuilder::EXACT_600_MODULE_FRONTS.include?(settings['front'].to_s)
      end

      # A cabinet inside a generated (Auto) kitchen is resized through the
      # kitchen recipe as well: the drag is measured here and handed to the
      # Configurator, which re-fits the run with its filler and wall-band rules
      # and then updates the placed kitchen.
      def self.auto_module_settings?(settings)
        return false unless settings

        settings['auto_layout_role'].to_s == 'module' &&
          !settings[AUTO_MODULE_ID_KEY].to_s.empty?
      end

      # Everything the recipe owns except a resizable bay stays out of the
      # scalar workflow.
      def self.blocking_recipe_settings?(settings)
        return false if island_module_settings?(settings)
        return false if auto_module_settings?(settings)

        managed_recipe_settings?(settings)
      end

      def self.managed_layout_settings?(settings)
        return false unless settings

        %w[root module worktop cooktop].include?(settings['auto_layout_role'].to_s) ||
          %w[root module].include?(settings['freeform_scene_role'].to_s)
      end

      def self.managed_recipe_settings?(settings)
        managed_island_settings?(settings) || managed_layout_settings?(settings)
      end

      # Scalar rebuilds operate in the definition's unscaled millimetres. A
      # scaled or sheared instance would keep that transform after rebuilding,
      # multiplying the requested delta and breaking opposite-face anchoring.
      # Rotations and unit mirrors are rigid and remain safe.
      def self.unit_rigid_transform?(transformation)
        return false unless transformation

        axes = [transformation.xaxis, transformation.yaxis,
                transformation.zaxis]
        return false if axes.any?(&:nil?)
        return false unless axes.all? do |axis|
          (axis.length.to_f - 1.0).abs <= TRANSFORM_TOLERANCE
        end

        pairs = [[axes[0], axes[1]], [axes[0], axes[2]], [axes[1], axes[2]]]
        pairs.all? do |left, right|
          left.dot(right).to_f.abs <= TRANSFORM_TOLERANCE
        end
      rescue StandardError => e
        puts "[Kitchen Crafter] transform safety check failed: #{e.message}"
        false
      end

      def self.resizable_entity?(entity)
        return false unless entity.is_a?(Sketchup::ComponentInstance) ||
                            entity.is_a?(Sketchup::Group)

        settings = Builder.settings_of(entity)
        return false unless settings
        return false unless valid_stamp_dimensions?(settings)

        !blocking_recipe_settings?(settings) &&
          unit_rigid_transform?(entity.transformation)
      rescue StandardError => e
        puts "[Kitchen Crafter] resizer target check failed: #{e.message}"
        false
      end

      def activate
        model = Sketchup.active_model
        return unless model

        @inst = nil
        @ip = Sketchup::InputPoint.new   # inference engine for drag snapping
        @mx = @my = 0
        load_cursors
        reset_drag
        # A cabinet handed over by the context menu wins; otherwise a
        # pre-selected cabinet is adopted immediately.
        if @preset_target && @preset_target.valid? && stamped?(@preset_target)
          attach(@preset_target, @preset_root)
        else
          sel = model.selection.to_a.find { |e| stamped?(e) }
          attach(sel) if sel
        end
        @preset_target = nil
        @preset_root = nil
        update_status
        model.active_view.invalidate if model.active_view
      end

      # Axis-specific resize cursors (↔ / ↕ / ⤢). Missing files degrade to the
      # default arrow — the on-model axis line still communicates the direction.
      def load_cursors
        @cursors = {}
        AXES.each do |axis, a|
          begin
            @cursors[axis] = Resizer.cursor_id(a[:cursor])
          rescue StandardError => e
            puts "[Kitchen Crafter] resize cursor failed for axis #{axis}: #{e.message}"
            @cursors[axis] = nil
          end
        end
      end

      # SketchUp asks what cursor to show; give the grabbed/hovered axis its
      # resize cursor so the mouse itself signals what the drag will do.
      def onSetCursor
        g   = @dragging ? @drag_grip : @hover_grip
        cid = g && @cursors && @cursors[g[:axis]]
        UI.set_cursor(cid) if cid
        true
      end

      def deactivate(view)
        view.invalidate if view
      end

      def resume(view)
        update_status
        view.invalidate if view
      end

      def suspend(view)
        view.invalidate if view
      end

      def enableVCB?
        active_attachment?
      end

      def onCancel(_reason, view)
        if @dragging
          reset_drag
        elsif @inst
          clear_attachment
        else
          model = Sketchup.active_model
          model.select_tool(nil) if model
        end
        update_status
        view.invalidate if view
      end

      def onMouseMove(_flags, x, y, view)
        @mx = x; @my = y   # tracked for the near-cursor dimension tooltip
        if @dragging
          update_drag(x, y, view)
        else
          prev = @hover_grip
          @hover_grip = pick_grip(x, y, view)
          update_status unless same_face?(prev, @hover_grip)
        end
        view.invalidate
      end

      # Click-move-click, like the native Move tool: first click on a grip arms
      # the stretch (no button held — the model stays fully visible while the
      # face follows the mouse), second click commits. Hold-and-drag still
      # works: a release after real movement commits too.
      def onLButtonDown(_flags, x, y, view)
        if @dragging
          commit_drag
        elsif @inst && @hover_grip
          start_drag(@hover_grip, x, y, view)
        else
          try_pick_cabinet(x, y, view)
        end
        update_status
        view.invalidate
      end

      def onLButtonUp(_flags, x, y, view)
        return unless @dragging

        # Same-spot release = the first click of click-move-click: stay armed.
        # A release after real movement = classic drag: commit.
        moved = (x - @down_x).abs > 4 || (y - @down_y).abs > 4
        commit_drag if moved
        update_status
        view.invalidate
      end

      def commit_drag
        return unless @drag_grip && @drag_new_mm

        new_mm = @drag_new_mm
        axis   = @drag_grip[:axis]
        anchor_max = @drag_grip[:dir] < 0   # stretched the min face → keep max face put
        reset_drag
        apply_resize(axis, new_mm, anchor_max) if new_mm
      end

      # Typed length: RELATIVE, like the native Move tool — the amount to
      # stretch by, not the final size. "65" grows the grabbed dimension by 65
      # model units; "-20" shrinks it. Applies to the grip being stretched,
      # else the hovered grip.
      def onUserText(text, view)
        grip = @drag_grip || @hover_grip
        return unless active_attachment? && grip

        # Parse the sign ourselves: "-2cm".to_l is fine, but keep it explicit
        # so a stray minus can't slip through as absolute. SketchUp's String#to_l
        # returns zero for non-numeric garbage, so reject that before it becomes
        # a seemingly valid zero offset.
        raw = text.to_s.strip
        neg = raw.start_with?('-')
        raw = raw.sub(/\A[+-]/, '').strip
        if raw.empty? || raw !~ /\A(?:\d|\.)/
          KitchenCrafter.report_rescue('resizer.rb:261')
          UI.beep
          return
        end
        len = begin
          raw.to_l
        rescue StandardError
          KitchenCrafter.report_rescue('resizer.rb:261')
          UI.beep
          return
        end
        delta_mm = len.to_f / Builder::MM
        delta_mm = -delta_mm if neg
        axis = grip[:axis]
        base_mm = @stamp[axis_info(axis)[:key]].to_f
        anchor_max = grip[:dir] < 0
        reset_drag
        apply_resize(axis, base_mm + delta_mm, anchor_max)
        update_status
        view.invalidate
      end

      #   idle  → all six handles, small & faint (one per direction)
      #   hover → the handle under the cursor brightens & grows + guide line + cursor
      #   drag  → lighter ghost box + dimension by the cursor (no guide line — the
      #           ghost box already shows the result, and the line poked out the
      #           anchored side, which read as a stray line "on the other side")
      def draw(view)
        return unless active_attachment?

        if @dragging
          col = axis_info(@drag_grip[:axis])[:color]
          draw_wire_box(view, box_corners(current_box), toward_white(col, 0.45), 2)   # lighter = cabinet stays the focus
          draw_grip(view, view.screen_coords(@drag_grip[:pt]), @drag_grip[:axis], :drag)
          @ip.draw(view) if @ip.valid? && @ip.display?
          draw_dim_tooltip(view)
          return
        end

        draw_axis_line(view, @hover_grip) if @hover_grip
        grips.each do |g|
          state = same_face?(g, @hover_grip) ? :hover : :idle
          draw_grip(view, view.screen_coords(g[:pt]), g[:axis], state)
        end
      end

      def getExtents
        bb = Geom::BoundingBox.new
        box_corners(current_box).each { |p| bb.add(p) } if active_attachment?
        bb
      end

      private

      def stamped?(e)
        return false unless e.is_a?(Sketchup::ComponentInstance) || e.is_a?(Sketchup::Group)

        settings = Builder.settings_of(e)
        !settings.nil? && self.class.valid_stamp_dimensions?(settings) &&
          !self.class.blocking_recipe_settings?(settings) &&
          self.class.unit_rigid_transform?(e.transformation)
      end

      # Resizing is driven by the persisted stamp rather than by the visible
      # component bounds.  Do not expose grips for an incomplete/corrupt stamp:
      # `to_f` would otherwise turn a missing value into a zero-size box and a
      # later rebuild could replace the cabinet with unrelated defaults.
      def self.valid_stamp_dimensions?(settings)
        return false unless settings.is_a?(Hash)

        %w[width height depth].all? do |key|
          begin
            raw = if settings.key?(key)
                    settings[key]
                  elsif settings.key?(key.to_sym)
                    settings[key.to_sym]
                  end
            number = Float(raw)
            number.finite? && number > 0.0
          rescue TypeError, ArgumentError, RangeError
            KitchenCrafter.report_rescue('resizer.rb:403')
            false
          end
        end
      end

      # An island's module widths are governed by its versioned recipe. Sending
      # either the root or one nested bay through the legacy scalar resizer
      # would replace that recipe with one ordinary cabinet, so islands resize
      # through the Island editor instead.
      def managed_island_settings?(settings)
        self.class.managed_island_settings?(settings)
      end

      def managed_recipe_settings?(settings)
        self.class.managed_recipe_settings?(settings)
      end

      def island_module_settings?(settings)
        self.class.island_module_settings?(settings)
      end

      def auto_module_settings?(settings)
        self.class.auto_module_settings?(settings)
      end

      def initialize(target = nil, root = nil)
        @preset_target = target
        @preset_root = root
      end

      # World placement of the attached cabinet. A kitchen module's own
      # transformation is relative to its kitchen root, so grips and drag lines
      # need the root's placement (or the open edit context's) on top.
      def inst_transform
        tr = @inst.transformation
        parent = auto_parent_transform || island_parent_transform
        return parent * tr if parent

        # Entities immediately inside the open edit context already expose
        # model-space transforms. When the rebuild closes that context, use
        # the original containing occurrence to keep the grips on the cabinet.
        return tr unless @cabinet_parents && !@cabinet_parents.empty?

        active = Array(Sketchup.active_model.active_path)
        common = @cabinet_parents.zip(active).take_while { |left, right| left == right }.length
        @cabinet_parents.drop(common).reverse_each.reduce(tr) do |transform, container|
          container.transformation * transform
        end
      end

      def auto_parent_transform
        return nil unless @auto_root && @auto_root.valid?

        model = Sketchup.active_model
        if model && Array(model.active_path).include?(@auto_root) &&
           model.respond_to?(:edit_transform)
          return model.edit_transform
        end
        @auto_root.transformation
      rescue StandardError => e
        puts "[Kitchen Crafter] kitchen placement lookup failed: #{e.message}"
        nil
      end

      # Keep the owning island occurrence, including after the edit path has
      # been closed for a rebuild. Copied islands can share the same nested bay
      # definition, so looking up its first root instance would move the grips
      # to the wrong copy. Match the Auto path's active-context convention.
      def island_parent_transform
        return nil unless @island_root && @island_root.valid?

        model = Sketchup.active_model
        if model && Array(model.active_path).include?(@island_root) &&
           model.respond_to?(:edit_transform)
          return model.edit_transform
        end
        @island_root.transformation
      rescue StandardError => e
        puts "[Kitchen Crafter] island placement lookup failed: #{e.message}"
        nil
      end

      # The generated kitchen root owning `instance`, preferring the kitchen in
      # the open edit path (a copied kitchen shares its root definition).
      def auto_root_for(instance)
        model = Sketchup.active_model
        Array(model && model.active_path).reverse_each do |candidate|
          return candidate if LayoutBuilder.managed_root_settings?(Builder.settings_of(candidate))
        end
        holder = instance.respond_to?(:parent) ? instance.parent : nil
        return nil unless holder.respond_to?(:instances)

        holder.instances.to_a.detect do |candidate|
          LayoutBuilder.managed_root_settings?(Builder.settings_of(candidate))
        end
      rescue StandardError => e
        puts "[Kitchen Crafter] kitchen root lookup failed: #{e.message}"
        nil
      end

      # Pick through a generated kitchen to the cabinet under the cursor.
      def auto_module_from_pick(ph)
        ph.count.times do |index|
          path = Array(ph.path_at(index))
          root_index = path.index do |entity|
            LayoutBuilder.managed_root_settings?(Builder.settings_of(entity))
          end
          next unless root_index

          cabinet = path[(root_index + 1)..-1].detect do |entity|
            auto_module_settings?(Builder.settings_of(entity))
          end
          return [cabinet, path[root_index]] if cabinet && stamped?(cabinet)
        end
        nil
      rescue StandardError => e
        puts "[Kitchen Crafter] kitchen cabinet pick failed: #{e.message}"
        nil
      end

      def blocking_recipe_settings?(settings)
        self.class.blocking_recipe_settings?(settings)
      end

      def attach(inst, root = nil)
        @inst  = inst
        @stamp = Builder.settings_of(inst)
        @auto_root = auto_module_settings?(@stamp) ? (root || auto_root_for(inst)) : nil
        @island_root = island_module_settings?(@stamp) ? (root || island_root_for(inst)) : nil
        model = Sketchup.active_model
        @cabinet_parents = if model && !@auto_root && !@island_root &&
                              inst.respond_to?(:parent) && inst.parent != model
                             Array(model.active_path).take_while { |container| container != inst }
                           end
        @hover_grip = nil
      end

      def active_attachment?
        return false unless @inst && @stamp.is_a?(Hash)
        return false if @inst.respond_to?(:valid?) && !@inst.valid?

        # Undo/redo can replace the instance's definition while the tool is
        # still active. Refresh the persisted stamp before a new drag or VCB
        # entry uses its dimensions; otherwise the opposite-face anchor is
        # calculated from the pre-undo size and the cabinet jumps on commit.
        current = Builder.settings_of(@inst)
        @stamp = current if current.is_a?(Hash) &&
                            self.class.valid_stamp_dimensions?(current)
        self.class.valid_stamp_dimensions?(@stamp)
      rescue StandardError => e
        puts "[Kitchen Crafter] resize stamp refresh failed: #{e.message}"
        false
      end

      def clear_attachment
        @inst = nil
        @stamp = nil
        @auto_root = nil
        @island_root = nil
        @cabinet_parents = nil
        reset_drag
      end

      def reset_drag
        @dragging    = false
        @drag_grip   = nil
        @drag_new_mm = nil
        @hover_grip  = nil
        @ip.clear if @ip
      end

      def try_pick_cabinet(x, y, view)
        ph = view.pick_helper
        ph.do_pick(x, y)
        e = ph.best_picked
        cabinet, kitchen = auto_module_from_pick(ph)
        if cabinet
          attach(cabinet, kitchen)
          view.model.selection.clear
          view.model.selection.add(kitchen)
        elsif e && stamped?(e)
          attach(e)
          view.model.selection.clear
          view.model.selection.add(e)
        elsif e && managed_recipe_settings?(Builder.settings_of(e))
          view.tooltip = 'Edit generated kitchen dimensions in its Configurator tab'
        elsif e && e.respond_to?(:transformation) &&
              !self.class.unit_rigid_transform?(e.transformation)
          view.tooltip = 'Reset component scaling before parametric resize'
        elsif e
          view.tooltip = 'Not a Kitchen Crafter cabinet'
        end
      end

      # --- Box / grips --------------------------------------------------------
      # The stretch box comes from the STAMP, not geometry bounds — open doors
      # would otherwise bloat the box and misplace the grips.
      def spec_sizes_in
        return [0.0, 0.0, 0.0] unless active_attachment?

        3.times.map { |axis| @stamp[axis_info(axis)[:key]].to_f * Builder::MM }
      end

      # Most cabinets map X/Y/Z to width/depth/height. Flat accessories map
      # X/Y/Z to width/height/depth; fillers and plinth panels retain cabinet
      # axes. Per-type limits prevent thin boards from jumping to cabinet minima.
      def axis_info(axis)
        base = AXES[axis]
        return base unless @stamp

        # An island bay owns only its own width. Depth and height belong to the
        # island recipe as a whole - a single deeper or taller bay would break
        # the continuous plinth and worktop - so those two axes are pinned to
        # their current value and their grips become inert.
        if island_module_settings?(@stamp)
          return base.merge(min: ISLAND_MODULE_MIN_WIDTH,
                            max: ISLAND_MODULE_MAX_WIDTH,
                            label: 'Bay width') if axis.zero?

          current = @stamp[base[:key]].to_f.round
          return base.merge(min: current, max: current)
        end

        front = @stamp['front'].to_s
        if front == Builder::LEGACY_COMBI_MICROWAVE_595_FRONT
          front = Builder::COMBI_MICROWAVE_595_FRONT
        end
        if front == Builder::LEGACY_FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
          front = Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
        end
        if Builder.respond_to?(:base_blind_drawer_door?) &&
           Builder.base_blind_drawer_door?(@stamp)
          keys = %w[width depth height]
          labels = %w[Width Depth Height]
          fixed = [
            Builder::BASE_BLIND_DRAWER_DOOR_OVERALL_WIDTH,
            Builder::BASE_BLIND_DRAWER_DOOR_RAIL_DEPTH,
            Builder::BASE_BLIND_DRAWER_DOOR_INSTALLED_HEIGHT
          ]
          return AXES[axis].merge(
            key: keys[axis], min: fixed[axis], max: fixed[axis],
            label: labels[axis]
          )
        end
        standalone_shelf = front == 'open_shelf' &&
                           (@stamp['category'].to_s == 'Accessories' ||
                            @stamp['kind'].to_s == 'open_shelf')
        if front == Builder::WALL_MOUNTED_HOOD_598_FRONT
          keys = %w[width depth height]
          labels = %w[Planning\ width Depth Installed\ height]
          fixed = [
            Builder::WALL_MOUNTED_HOOD_598_SLOT_WIDTH,
            Builder::WALL_MOUNTED_HOOD_598_DEPTH,
            Builder::WALL_MOUNTED_HOOD_598_MIN_EXHAUST_HEIGHT
          ]
          return AXES[axis].merge(
            key: keys[axis],
            min: fixed[axis],
            max: fixed[axis],
            label: labels[axis]
          )
        end
        # These catalog products are rebuilt at their fixed dimensions.
        # Lock their grips before a resize can translate the instance.
        cooktop = Builder.cooktop_product(front)
        hood = Builder.integrated_hood_product(front)
        if cooktop || hood
          product = cooktop || hood
          host = hood && Builder.integrated_hood_host_product?(hood)
          dimension = %i[width depth height][axis]
          size_key = host ? ("host_" + dimension.to_s).to_sym : dimension
          keys = host ? %w[width depth height] : %w[width height depth]
          return base.merge(key: keys[axis], min: product[size_key],
                            max: product[size_key])
        end

        if defined?(Builder::UNDER_COUNTER_FRIDGE_FRONT) &&
           front == Builder::UNDER_COUNTER_FRIDGE_FRONT && axis.zero?
          return AXES[axis].merge(
            key: 'width',
            min: Builder::UNDER_COUNTER_FRIDGE_HOST_WIDTH,
            max: Builder::UNDER_COUNTER_FRIDGE_HOST_WIDTH,
            label: 'Width'
          )
        end

        unless @stamp['category'].to_s == 'Accessories' || standalone_shelf
          key = base[:key]
          limits = { min: cabinet_dimension_minimum(key, base[:min]) }
          ceiling = cabinet_dimension_maximum(key)
          limits[:max] = ceiling if ceiling
          return base.merge(limits)
        end

        if [Builder::FREESTANDING_FRIDGE_836_FRONT,
            Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT,
            Builder::FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT].include?(front)
          keys = %w[width depth height]
          labels = %w[Width Depth Height]
          fixed = if front == Builder::FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT
                    [595.0, 650.0, 1900.0]
                  elsif front == Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
                    [Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH,
                     Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH,
                     Builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT]
                  else
                    [Builder::FREESTANDING_FRIDGE_836_WIDTH,
                     Builder::FREESTANDING_FRIDGE_836_DEPTH,
                     Builder::FREESTANDING_FRIDGE_836_HEIGHT]
                  end
          return AXES[axis].merge(
            key: keys[axis],
            min: fixed[axis],
            max: fixed[axis],
            label: labels[axis]
          )
        end
        if front == Builder::FREESTANDING_COOKER_600_FRONT
          keys = %w[width depth height]
          labels = %w[Width Depth Height]
          fixed = [
            Builder::FREESTANDING_COOKER_600_WIDTH,
            Builder::FREESTANDING_COOKER_600_BODY_DEPTH,
            Builder::FREESTANDING_COOKER_600_BODY_HEIGHT
          ]
          return AXES[axis].merge(
            key: keys[axis],
            min: fixed[axis],
            max: fixed[axis],
            label: labels[axis]
          )
        end
        if front == Builder::FREESTANDING_WASHING_MACHINE_600_FRONT
          keys = %w[width depth height]
          labels = %w[Width Depth Height]
          fixed = [
            Builder::FREESTANDING_WASHING_MACHINE_600_WIDTH,
            Builder::FREESTANDING_WASHING_MACHINE_600_DEPTH,
            Builder::FREESTANDING_WASHING_MACHINE_600_HEIGHT
          ]
          return AXES[axis].merge(
            key: keys[axis],
            min: fixed[axis],
            max: fixed[axis],
            label: labels[axis]
          )
        end
        if front == Builder::COMBI_MICROWAVE_595_FRONT
          keys = %w[width depth height]
          labels = %w[Width Depth Height]
          fixed = [
            Builder::COMBI_MICROWAVE_595_WIDTH,
            Builder::COMBI_MICROWAVE_595_DEPTH,
            Builder::COMBI_MICROWAVE_595_HEIGHT
          ]
          return AXES[axis].merge(
            key: keys[axis],
            min: fixed[axis],
            max: fixed[axis],
            label: labels[axis]
          )
        end
        if front == 'countertop' || standalone_shelf
          keys = %w[width height depth]
          minimums = [50, 50, 5]
          labels = %w[Width Depth Thickness]
        else
          keys = %w[width depth height]
          minimums = [20, 5, 20]
          labels = %w[Width Depth Height]
        end
        AXES[axis].merge(key: keys[axis], min: minimums[axis], label: labels[axis])
      end

      # Product-aware guards prevent a resize from silently deleting appliance
      # zones or producing negative sink bowls. They are minimum envelopes, not
      # module snapping, so bespoke but constructible sizes remain possible.
      # Upper bounds exist only where a real product forces one — a built-in
      # oven fascia is a fixed 595 mm, so its cabinet cannot be widened.
      def cabinet_dimension_maximum(key)
        return nil unless @stamp

        front = @stamp['front'].to_s
        return Builder::BUILT_IN_DISHWASHER_HOST_WIDTH if
          key.to_s == 'width' &&
          front == Builder::BUILT_IN_DISHWASHER_598_FRONT
        if key.to_s == 'width' && Builder.respond_to?(:waste_sorting_front?) &&
           Builder.waste_sorting_front?(front)
          return Builder::WASTE_SORTING_HOST_WIDTH
        end
        return 604.0 if key.to_s == 'width' && front == 'fridge_freezer'
        return Builder::APPL_MAX_W if key.to_s == 'width' &&
                                      %w[oven_housing oven_micro].include?(front)

        nil
      end

      def cabinet_dimension_minimum(key, fallback)
        front = @stamp['front'].to_s
        sink = legacy_boolean(@stamp['sink'], false)
        plinth = @stamp['plinth_h'].to_f
        plinth = Builder::LEG_H if plinth <= 0 && @stamp['category'].to_s != 'Wall'
        panel = stamped_mm('panel_thickness', Builder::PANEL_T, 12.0, 30.0)
        back = stamped_mm('back_thickness', Builder::BACK_T, 3.0, 20.0)
        front_t = stamped_mm('front_thickness', Builder::FRONT_T, 15.0, 30.0)
        reveal = stamped_mm('front_reveal', Builder::REVEAL, 1.0, 8.0)
        service = stamped_mm('service_void', 50.0, 0.0, 150.0)
        case key.to_s
        when 'width'
          if front == Builder::BUILT_IN_DISHWASHER_598_FRONT
            return Builder::BUILT_IN_DISHWASHER_HOST_WIDTH
          end
          if Builder.respond_to?(:waste_sorting_front?) &&
             Builder.waste_sorting_front?(front)
            return Builder::WASTE_SORTING_HOST_WIDTH
          end
          # Never let a sink-stamped cabinet cross the builder's valid envelope:
          # doing so would make rebuild omit the sink and silently clear its
          # stamped option. Wider values remain continuously adjustable.
          if sink
            sink_minimum = Builder.base_sink_minimum_width(@stamp['sink_model'])
            return [sink_minimum, 2 * panel + 80.0].max
          end

          # Built-in ovens exist only for a 600 mm cabinet; the builder refuses
          # anything else, so the grips must not be draggable past it or the
          # rebuild silently drops every front (see Builder::APPL_MIN_W).
          if %w[oven_housing oven_micro].include?(front)
            # Preserve both the product's fixed outer-module envelope and the
            # 557 mm concealed body opening when non-default side panels are
            # stamped on an otherwise valid appliance cabinet.
            return [Builder::APPL_MIN_W,
                    2 * panel + Builder::APPLIANCE_OVEN_BODY_W].max
          end
          return [596.0, 2 * panel + Builder::INTEGRATED_FRIDGE_540_WIDTH + 4.0].max if front == 'fridge_freezer'
          if front == 'blind'
            return 875.0 if @stamp['blind_profile'].to_s == 'wall_blind_corner_875_v2'
            depth = @stamp['depth'].to_f
            return [depth + front_t + Builder::BLIND_FILLER + 200.0, 900.0].max
          end
          return [200.0, 2 * panel + 2 * Builder::BOX_CLEAR + 80.0].max if front == 'drawers'
          return [fallback, 2 * panel + 80.0].max
        when 'depth'
          if front == Builder::BUILT_IN_DISHWASHER_598_FRONT
            return Builder::BUILT_IN_DISHWASHER_OPENING_DEPTH + front_t
          end
          if Builder.respond_to?(:waste_sorting_front?) &&
             Builder.waste_sorting_front?(front)
            product = Builder.waste_sorting_product_attributes(front)
            rear = front == Builder::UNDER_SINK_WASTE_SORTING_600_FRONT ?
                     Builder::WASTE_SORTING_REAR_SERVICE_MIN : 25.0
            fitted = front_t + back +
                     Builder::WASTE_SORTING_CARRIER_MOUNT_Y +
                     product['overall_depth_mm'].to_f + rear
            return [Builder::WASTE_SORTING_MIN_HOST_DEPTH, fitted].max
          end
          if sink
            sink_minimum = Builder.base_sink_minimum_depth(@stamp['sink_model'])
            return [sink_minimum,
                    front_t + back + service + 180.0].max
          end

          if %w[oven_housing oven_micro].include?(front)
            # The resize grip edits the stamped OVERALL depth, whereas
            # Builder::APPL_MIN_D is the carcass depth after the front is
            # removed in Builder.populate.
            appliance_depth = if front == 'oven_housing' &&
                                 Builder.built_in_combi_microwave_595_host_model?(
                                   @stamp['appliance_model']
                                 )
                                Builder::COMBI_MICROWAVE_595_NICHE_DEPTH_MIN + front_t
                              else
                                Builder::APPL_MIN_D + front_t
                              end
            return [appliance_depth,
                    front_t + back + service + 350.0].max
          end
          if front == 'fridge_freezer'
            return front_t + [Builder::INTEGRATED_FRIDGE_540_HOST_FRAME_DEPTH, back + Builder::INTEGRATED_FRIDGE_540_DEPTH + 2.0].max
          end
          if @stamp['category'].to_s == 'Base' && front != 'blind'
            return [300.0, front_t + back + service + 180.0].max
          end
          return [fallback, front_t + back + service + 80.0].max
        when 'height'
          case front
          when Builder::BUILT_IN_DISHWASHER_598_FRONT
            return Builder::BUILT_IN_DISHWASHER_OPENING_HEIGHT
          when Builder::PULLOUT_WASTE_SORTING_600_FRONT,
               Builder::UNDER_SINK_WASTE_SORTING_600_FRONT
            if front == Builder::UNDER_SINK_WASTE_SORTING_600_FRONT
              return [Builder::UNDER_SINK_WASTE_SORTING_MIN_HOST_HEIGHT,
                      plinth +
                        Builder::UNDER_SINK_WASTE_SORTING_MIN_BODY_HEIGHT].max
            end
            return Builder::WASTE_SORTING_MIN_HOST_HEIGHT
          when 'oven_housing'
            if @stamp['category'].to_s == 'Base'
              frame = [[2 * reveal, 2.0].max, 8.0].min
              if Builder.built_in_combi_microwave_595_host_model?(@stamp['appliance_model'])
                product = Builder.cooktop_product_for_model(@stamp['cooktop_model'])
                drop = Builder.cooktop_oven_fit_drop(product)
                return plinth + frame + drop + Builder::BASE_OVEN_DRAWER_MIN_H + Builder::COMBI_MICROWAVE_595_HEIGHT
              end
              return plinth + frame + Builder::BASE_OVEN_DRAWER_H + Builder::APPL_OVEN_TRIM_H
            end
            return plinth + Builder::APPL_DRW_ZONE + Builder::OVEN_CAV_H + 150.0
          when 'oven_micro'
            return plinth + Builder::APPL_DRW_ZONE + Builder::OVEN_CAV_H +
                   Builder::MICRO_CAV_H + 150.0
          when 'fridge_freezer'
            return plinth + Builder::INTEGRATED_FRIDGE_540_SUPPORT_SHELF_HEIGHT + Builder::INTEGRATED_FRIDGE_540_MIN_CAVITY_HEIGHT + panel
          when 'custom'
            return [minimum_custom_height(plinth), fallback].max
          end
          return [fallback, plinth + 2 * panel + 2 * reveal + 40.0].max
        end
        fallback
      end

      # Stamps from older releases may contain JSON strings or 0/1 values.
      # A raw `== true` check would make a legacy "1" sink lose its larger
      # minimum width/depth during a resize, allowing the rebuild to discard
      # the fixture at the new size.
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

      def stamped_mm(key, fallback, minimum, maximum)
        value = @stamp[key]
        return fallback.to_f if value.nil? || value.to_s.empty?

        number = begin
          Float(value)
        rescue TypeError, ArgumentError, RangeError
          KitchenCrafter.report_rescue('resizer.rb:906')
          fallback.to_f
        end
        number = fallback.to_f unless number.finite?
        [[number, minimum].max, maximum].min
      end

      def minimum_custom_height(plinth)
        raw = @stamp['rows']
        rows = if raw.is_a?(String)
                 begin
                   JSON.parse(raw)
                 rescue JSON::ParserError, TypeError => error
                   KitchenCrafter.report_rescue('resizer.rb:752', error)
                   []
                 end
               else
                 raw
               end
        return plinth + 150.0 unless rows.is_a?(Array) && !rows.empty?

        old_body = @stamp['height'].to_f - plinth
        minimum_body = rows.map do |row|
          next 0.0 unless row.is_a?(Hash)
          height = (row['height'] || row[:height]).to_f
          next 0.0 unless height > 0.0
          minimum = (row['type'] || row[:type]).to_s == 'oven' ? Builder::CUSTOM_APPL_ROW_MIN_H : 50.0
          old_body * minimum / height
        end.max
        plinth + minimum_body
      end

      # Current box in local coords [sx, sy, sz, ox, oy, oz] (origin offset for
      # the drag ghost when the min face moves).
      def current_box
        sizes  = spec_sizes_in
        offset = [0.0, 0.0, 0.0]
        if @dragging && @drag_new_mm
          a = @drag_grip[:axis]
          new_in = @drag_new_mm * Builder::MM
          offset[a] = sizes[a] - new_in if @drag_grip[:dir] < 0
          sizes[a] = new_in
        end
        [sizes, offset]
      end

      def box_corners(box)
        sizes, off = box
        tr = inst_transform
        pts = []
        [0, 1].each do |zi|
          [[0, 0], [1, 0], [1, 1], [0, 1]].each do |xi, yi|
            pts << Geom::Point3d.new(off[0] + sizes[0] * xi,
                                     off[1] + sizes[1] * yi,
                                     off[2] + sizes[2] * zi).transform(tr)
          end
        end
        pts
      end

      # 6 face-centre grips: {axis:, dir:, pt:} in model space.
      def grips
        return [] unless active_attachment?

        sizes, off = current_box
        tr = inst_transform
        cx = off[0] + sizes[0] / 2.0
        cy = off[1] + sizes[1] / 2.0
        cz = off[2] + sizes[2] / 2.0
        [
          { axis: 0, dir: -1, pt: Geom::Point3d.new(off[0],            cy, cz) },
          { axis: 0, dir:  1, pt: Geom::Point3d.new(off[0] + sizes[0], cy, cz) },
          { axis: 1, dir: -1, pt: Geom::Point3d.new(cx, off[1],            cz) },
          { axis: 1, dir:  1, pt: Geom::Point3d.new(cx, off[1] + sizes[1], cz) },
          { axis: 2, dir: -1, pt: Geom::Point3d.new(cx, cy, off[2]) },
          { axis: 2, dir:  1, pt: Geom::Point3d.new(cx, cy, off[2] + sizes[2]) }
        ].each { |g| g[:pt] = g[:pt].transform(tr) }
      end

      def same_face?(a, b)
        return a.nil? == b.nil? if a.nil? || b.nil?

        a[:axis] == b[:axis] && a[:dir] == b[:dir]
      end

      # Nearest handle DOT within the hit radius. All six are pickable — incl.
      # the ones drawn over hidden faces — so you can resize from any side.
      def pick_grip(x, y, view)
        return nil unless active_attachment?

        best = grips.min_by { |g| sp = view.screen_coords(g[:pt]); (sp.x - x)**2 + (sp.y - y)**2 }
        return nil unless best

        sp = view.screen_coords(best[:pt])
        ((sp.x - x)**2 + (sp.y - y)**2 <= HIT_PX**2) ? best : nil
      end

      # --- Dragging -----------------------------------------------------------
      def start_drag(grip, x, y, view)
        return unless active_attachment?

        @dragging  = true
        @drag_grip = grip
        @down_x = x
        @down_y = y
        axis_vec = local_axis_vector(grip[:axis])
        @drag_line  = [grip[:pt], axis_vec]
        @drag_orig_mm = @stamp[axis_info(grip[:axis])[:key]].to_f
        @drag_new_mm  = @drag_orig_mm
      end

      def update_drag(x, y, view)
        # Inference first: when the cursor finds a vertex/edge/face, project
        # that snapped point onto the drag axis so the face lands EXACTLY level
        # with it (native Move-tool feel). Free space falls back to the closest
        # point on the axis to the pick ray.
        @ip.pick(view, x, y)
        cur = if @ip.valid? && @ip.degrees_of_freedom < 3
                @ip.position.project_to_line(@drag_line)
              else
                closest_on_line(x, y, view)
              end
        return unless cur

        view.tooltip = @ip.tooltip if @ip.valid?
        # Outward = away from the box along the grabbed face's normal; moving
        # outward grows the cabinet, inward shrinks it.
        outward = local_axis_vector(@drag_grip[:axis])
        outward.reverse! if @drag_grip[:dir] < 0
        # Measure the new size from the ANCHORED opposite face to the cursor —
        # NOT from where the mouse first clicked. Clicking a hair off the grip
        # dot otherwise biased every measurement and left a gap at the snap
        # point. Anchor = grip minus one cabinet-size back along `outward`.
        old_in = @drag_orig_mm * Builder::MM
        g      = @drag_line[0]
        anchor = Geom::Point3d.new(g.x - outward.x * old_in,
                                   g.y - outward.y * old_in,
                                   g.z - outward.z * old_in)
        ext_in = anchor.vector_to(cur) % outward
        ax = axis_info(@drag_grip[:axis])
        @drag_new_mm = [ext_in / Builder::MM, ax[:min]].max
        @drag_new_mm = [@drag_new_mm, ax[:max]].min if ax[:max]
        # VCB shows the offset (what you'd type), signed; the on-screen label
        # shows the absolute old → new sizes.
        d = @drag_new_mm - @drag_orig_mm
        Sketchup.vcb_value = "#{d > 0 ? '+' : ''}#{format_len(d)}"
      end

      # Unit vector of a local axis in model space.
      def local_axis_vector(axis)
        tr = inst_transform
        v = [Geom::Vector3d.new(1, 0, 0), Geom::Vector3d.new(0, 1, 0), Geom::Vector3d.new(0, 0, 1)][axis]
        transformed = v.transform(tr)
        return v unless transformed && transformed.length.to_f > 1.0e-9

        transformed.normalize
      end

      def closest_on_line(x, y, view)
        ray = view.pickray(x, y)
        pts = Geom.closest_points(@drag_line, ray)
        pts && pts[0]
      end

      # --- Commit -------------------------------------------------------------
      def apply_resize(axis, new_mm, anchor_max)
        operation_open = false
        unless active_attachment?
          reset_drag
          return
        end
        if island_module_settings?(@stamp)
          return apply_island_module_resize(axis, new_mm, anchor_max)
        end

        model = Sketchup.active_model
        unless model
          reset_drag
          return
        end
        if auto_module_settings?(@stamp)
          root = @auto_root && @auto_root.valid? ? @auto_root : auto_root_for(@inst)
          return apply_auto_module_resize(axis, new_mm, root) if root
        end

        if managed_recipe_settings?(@stamp) && !detached_auto_module?(model)
          UI.messagebox('Edit generated kitchen dimensions in its Configurator or Island workflow.')
          return
        end
        unless self.class.unit_rigid_transform?(inst_transform)
          UI.messagebox(
            'Parametric resize needs an unscaled cabinet instance. ' \
            'Reset component scaling first; rotations and mirrored unit instances are supported.'
          )
          return
        end

        ax = axis_info(axis)
        new_mm = [new_mm.to_f, ax[:min]].max
        new_mm = [new_mm, ax[:max]].min if ax[:max]
        old_mm = @stamp[ax[:key]].to_f
        return if (new_mm - old_mm).abs < 0.001

        Main.close_active_contexts(model)
        cleanup_scope = Main.capture_plugin_definition_cleanup_scope(model)
        model.start_operation('Resize Cabinet', true)
        operation_open = true
        # Definitions are shared: resizing one instance must not resize its
        # siblings, so split this instance onto its own definition first.
        @inst = Builder.release_shared_part(@inst)
        defn = @inst.definition

        spec, style, opts = Main.spec_opts_from_stamp(@stamp)
        spec[ax[:key].to_sym] = new_mm
        rescale_rows(spec, old_mm, new_mm) if ax[:key] == 'height' && @stamp['category'].to_s != 'Accessories'
        Main.rebuild_with_finishes(model, defn, spec, style, @stamp, opts)
        Main.purge_plugin_orphans(model, cleanup_scope)

        # Keep the opposite face anchored when the min face was dragged.
        # NB: build the shift by scaling components — Vector3d#length= raises
        # on negative values, and growth from a min face makes the delta negative.
        shift_mm = if anchor_max
                     rebuilt = Builder.settings_of(defn) || {}
                     old_mm - Float(rebuilt.fetch(ax[:key], new_mm))
                   else
                     0
                   end
        unless shift_mm.zero?
          d_in = shift_mm * Builder::MM
          # After closing the edit context, transform! takes a shift in
          # the cabinet's parent coordinates, even when grips are in world space.
          local = @inst.transformation
          av = [local.xaxis, local.yaxis, local.zaxis][axis].normalize
          shift = Geom::Vector3d.new(av.x * d_in, av.y * d_in, av.z * d_in)
          @inst.transform!(Geom::Transformation.translation(shift))
        end
        model.commit_operation
        operation_open = false
        @stamp = Builder.settings_of(@inst)   # re-read: rebuild re-stamped it
      rescue StandardError => e
        if operation_open && model
          model.abort_operation rescue KitchenCrafter.swallow('resizer.rb:848')
        end
        puts "[Kitchen Crafter] resize failed: #{e.message}"
        UI.messagebox("Resize failed: #{e.message}")
      end

      # --- Generated kitchen cabinet resize ------------------------------------

      # A cabinet detached from its generated kitchen still carries the Auto
      # module stamp. Treat it as standalone only when it is in the model or
      # the open, unmanaged edit context. Freeform cabinets also carry the
      # Auto module stamp, so ownership must be checked separately.
      def detached_auto_module?(model)
        return false unless auto_module_settings?(@stamp)
        return false unless @inst.respond_to?(:parent)
        return false if managed_island_settings?(@stamp) ||
                        %w[root module].include?(@stamp['freeform_scene_role'].to_s)

        parent = @inst.parent
        return true if parent == model

        containers = Array(@cabinet_parents)
        container = containers.last
        container && container.definition == parent && containers.none? do |ancestor|
          managed_recipe_settings?(Builder.settings_of(ancestor))
        end
      end

      # The kitchen recipe owns this cabinet's size and every neighbour's
      # position, so the drag is only a measurement: pass the change to the
      # Configurator's inspector, which re-fits the run (fillers, wall spans,
      # validation) exactly as a typed size would and then updates the placed
      # kitchen. The delta is in the recipe's own terms, so plinth and front
      # thickness conventions stay the Configurator's business.
      def apply_auto_module_resize(axis, new_mm, root)
        ax = axis_info(axis)
        key = ax[:key].to_s
        unless %w[width height depth].include?(key)
          reset_drag
          return
        end
        new_mm = [new_mm.round, ax[:min]].max
        new_mm = [new_mm, ax[:max]].min if ax[:max]
        delta = new_mm - @stamp[key].to_f
        if delta.abs < 1
          reset_drag
          return
        end

        module_id = @stamp[AUTO_MODULE_ID_KEY].to_s

        # The rebuild replaces this instance; drop it before the handoff.
        clear_attachment
        Main.open_managed_module_editor(root, module_id, "resize:#{key}:#{delta.round}")
      rescue StandardError => e
        puts "[Kitchen Crafter] kitchen cabinet resize failed: #{e.message}"
        UI.messagebox("Resize failed: #{e.message}") if defined?(UI)
      end

      # --- Island bay resize ---------------------------------------------------

      # Resizing one bay is a recipe edit, not a definition edit: write the new
      # width into the island's own recipe and rebuild the whole island, so the
      # bays after it reflow, the plinth follows and the continuous worktop is
      # re-cut. Only the width axis reaches here (axis_info pins the other two).
      def apply_island_module_resize(axis, new_mm, anchor_max)
        operation_open = false
        unless active_attachment?
          reset_drag
          return
        end
        unless axis.zero?
          UI.messagebox('An island bay can only be resized across its width. ' \
                        'Change island depth and height in the Island editor.')
          return
        end

        root = @island_root && @island_root.valid? ? @island_root : island_root_for(@inst)
        unless root
          UI.messagebox('This bay is no longer part of a kitchen island.')
          return
        end

        model = Sketchup.active_model
        unless model
          reset_drag
          return
        end
        cleanup_scope = Main.capture_plugin_definition_cleanup_scope(model)
        settings = Builder.settings_of(root)
        recipe = IslandBuilder.recipe_from_settings(settings)
        module_id = @stamp['island_module_id'].to_s
        entry = Array(recipe['modules']).detect { |item| item['id'].to_s == module_id }
        unless entry
          UI.messagebox('That bay is no longer in the island recipe.')
          return
        end

        new_mm = [[new_mm.round, ISLAND_MODULE_MIN_WIDTH].max, ISLAND_MODULE_MAX_WIDTH].min
        old_mm = entry['width'].to_f
        return if (new_mm - old_mm).abs < 1

        # Resolve the owning copy before leaving its edit context; rebuilding
        # an open definition can displace its newly generated contents.
        Main.close_active_contexts(model)
        model.start_operation('Resize Island Bay', true)
        operation_open = true
        # Definition isolation is a model mutation, so keep it inside the same
        # Undo operation as the recipe rebuild. A no-op drag must not fork a
        # shared island or leave an un-undoable definition change behind.
        root = Builder.release_shared_part(root)
        entry['width'] = new_mm
        opts, active_mat, ftype, fvalue = Main.island_finish_context(model, settings)
        normalized = IslandBuilder.normalize(
          recipe, Builder.normalize_construction_opts(opts)
        )
        Main.rebuild_island_instance(
          model, root, normalized, settings['style'].to_s, ftype, fvalue,
          opts, active_mat
        )
        Main.purge_plugin_orphans(model, cleanup_scope)

        # A bay grows to its right because the recipe lays the row out from the
        # island's left edge. Dragging the LEFT face means the user asked that
        # face to move, so slide the island back by the delta to keep it under
        # the cursor - the same opposite-face anchoring the cabinet path uses.
        if anchor_max
          shift = (old_mm - new_mm) * Builder::MM
          axis_vec = root.transformation.xaxis
          root.transform!(
            Geom::Transformation.translation(
              Geom::Vector3d.new(axis_vec.x * shift, axis_vec.y * shift,
                                 axis_vec.z * shift)
            )
          )
        end
        model.commit_operation
        operation_open = false
        # The rebuild replaced every nested bay, so the old instance is gone.
        reattach_island_module(root, module_id)
      rescue StandardError => e
        if operation_open && model
          model.abort_operation rescue KitchenCrafter.swallow('resizer.rb:914')
        end
        puts "[Kitchen Crafter] island bay resize failed: #{e.message}"
        UI.messagebox("Island bay resize failed: #{e.message}") if defined?(UI)
      end

      # Walk out of the bay to the island root instance that owns it.
      def island_root_for(instance)
        return nil unless instance.respond_to?(:parent)

        holder = instance.parent
        # A nested bay definition is shared by every copied island. While the
        # user edits one occurrence, SketchUp exposes that occurrence through
        # active_path; prefer the nearest stamped island there instead of
        # arbitrarily selecting the first definition instance.
        begin
          model = Sketchup.active_model
          active_path = model && model.active_path
          Array(active_path).reverse_each do |candidate|
            next unless IslandBuilder.island_settings?(Builder.settings_of(candidate))

            return candidate
          end
        rescue StandardError => e
          puts "[Kitchen Crafter] active island path lookup failed: #{e.message}"
        end

        return nil unless holder.respond_to?(:instances)

        holder.instances.to_a.detect do |candidate|
          IslandBuilder.island_settings?(Builder.settings_of(candidate))
        end
      rescue StandardError => e
        puts "[Kitchen Crafter] island root lookup failed: #{e.message}"
        nil
      end

      # Re-adopt the rebuilt bay so the grips stay on screen after the drag.
      def reattach_island_module(root, module_id)
        replacement = root.definition.entities.grep(Sketchup::ComponentInstance).detect do |entity|
          entity.get_attribute(Builder.adict_for(entity), 'island_module_id', nil).to_s == module_id
        end
        if replacement
          attach(replacement, root)
          model = Sketchup.active_model
          if model
            model.selection.clear
            model.selection.add(replacement)
          end
        else
          clear_attachment
        end
      rescue StandardError => e
        puts "[Kitchen Crafter] island bay reattach failed: #{e.message}"
        clear_attachment
      end

      # A height stretch keeps the plinth constant, so only the BODY grows:
      # custom row sections scale proportionally within the new body height.
      def rescale_rows(spec, old_mm, new_mm)
        rows = spec[:rows]
        return unless rows.is_a?(Array) && !rows.empty?

        plinth = (spec[:plinth_h] || 0).to_f
        old_body = old_mm - plinth
        new_body = new_mm - plinth
        return if old_body <= 0 || new_body <= 0

        k = new_body / old_body
        rows.each { |r| r[:height] = r[:height].to_f * k }
      end

      # --- Drawing ------------------------------------------------------------
      def draw_wire_box(view, c, color, width)
        view.drawing_color = color
        view.line_width = width
        view.line_stipple = '-'
        edges = [[0, 1], [1, 2], [2, 3], [3, 0],           # bottom loop
                 [4, 5], [5, 6], [6, 7], [7, 4],           # top loop
                 [0, 4], [1, 5], [2, 6], [3, 7]]           # verticals
        edges.each { |a, b| view.draw(GL_LINES, [c[a], c[b]]) }
        view.line_stipple = ''
      end

      # Thin axis-colour guide line through the box along the focused axis —
      # dotted on hover, solid while dragging. Never shown idle.
      def draw_axis_line(view, focus)
        col = axis_info(focus[:axis])[:color]
        ends = grips.select { |g| g[:axis] == focus[:axis] }.map { |g| g[:pt] }
        return unless ends.length == 2

        v = ends[0].vector_to(ends[1])
        return if v.length < 1e-6

        ext = v.clone; ext.length = v.length * 0.15   # small overshoot each end
        p1 = ends[0].offset(ext.reverse)
        p2 = ends[1].offset(ext)
        view.drawing_color = col
        view.line_width = @dragging ? 2 : 1
        view.line_stipple = @dragging ? '' : '.'
        view.draw(GL_LINES, [p1, p2])
        view.line_stipple = ''
      end

      # One handle. state = :idle (small, faint axis tint), :hover (grows + soft
      # axis glow), :drag (grows more + stronger glow). The faint idle tint uses
      # pale opaque colour (no alpha) so it stays subtle regardless of how
      # SketchUp handles 2D transparency; the glow layers do use alpha.
      def draw_grip(view, sp, axis, state)
        col = axis_info(axis)[:color]
        if state == :idle
          view.drawing_color = toward_white(col, 0.72)
          view.draw2d(GL_POLYGON, circle2d(sp.x, sp.y, R_IDLE))
          view.line_width = 1
          view.drawing_color = col
          view.draw2d(GL_LINE_LOOP, circle2d(sp.x, sp.y, R_IDLE))
        else
          r = (state == :drag) ? R_DRAG : R_HOVER
          view.drawing_color = Sketchup::Color.new(col[0], col[1], col[2], 55)
          view.draw2d(GL_POLYGON, circle2d(sp.x, sp.y, r * 2.7))
          view.drawing_color = Sketchup::Color.new(col[0], col[1], col[2], 100)
          view.draw2d(GL_POLYGON, circle2d(sp.x, sp.y, r * 1.7))
          view.drawing_color = WHITE
          view.draw2d(GL_POLYGON, circle2d(sp.x, sp.y, r))
          view.line_width = 2
          view.drawing_color = col
          view.draw2d(GL_LINE_LOOP, circle2d(sp.x, sp.y, r))
        end
      end

      def circle2d(cx, cy, r, seg = 28)
        (0...seg).map do |i|
          a = 2 * Math::PI * i / seg
          Geom::Point3d.new(cx + r * Math.cos(a), cy + r * Math.sin(a), 0)
        end
      end

      # Blend a colour toward white. t=0 → colour, t=1 → white. Used for the
      # faint idle handle tint so it needs no alpha to read as subtle.
      def toward_white(col, t)
        col.map { |c| (c + (255 - c) * t).round }
      end

      # Floating dimension by the cursor while dragging — a dark pill with an
      # axis-colour accent, showing the axis + its new size in the model unit.
      def draw_dim_tooltip(view)
        return unless @drag_grip && @drag_new_mm

        ax  = axis_info(@drag_grip[:axis])
        txt = "#{ax[:label][0]} #{format_len(@drag_new_mm)}"   # W / H / D + size, SketchUp-native brevity
        x = @mx + 20; y = @my + 14
        w = 14 + txt.length * 7; h = 22
        quad = lambda do |x0, y0, x1, y1|
          [Geom::Point3d.new(x0, y0, 0), Geom::Point3d.new(x1, y0, 0),
           Geom::Point3d.new(x1, y1, 0), Geom::Point3d.new(x0, y1, 0)]
        end
        view.drawing_color = Sketchup::Color.new(28, 30, 34, 235)
        view.draw2d(GL_QUADS, quad.call(x, y, x + w, y + h))
        view.drawing_color = ax[:color]                       # accent bar
        view.draw2d(GL_QUADS, quad.call(x, y, x + 3, y + h))
        view.draw_text([x + 10, y + 4, 0], txt, size: 12, bold: true, color: [244, 244, 246])
      end

      # mm → the model's display unit, matching the panel's formatting.
      def format_len(mm)
        factor, label, dec = Main.display_unit
        v = (mm.to_f / factor).round(dec)
        v = v.to_i if dec.zero? || v == v.to_i
        "#{v} #{label}"
      end

      def update_status
        Sketchup.status_text =
          if @dragging
            'Move the mouse, then click to commit — or type an offset + Enter (65 grows, -20 shrinks). Esc cancels.'
          elsif @inst && @hover_grip
            "Click to resize #{axis_info(@hover_grip[:axis])[:label].downcase} — or type an offset (65 grows, -20 shrinks)."
          elsif @inst
            'Hover a handle to resize. Esc to pick another cabinet.'
          else
            'Click a Kitchen Crafter cabinet to resize it.'
          end
        Sketchup.vcb_label = 'Offset'
      end
    end
  end
end

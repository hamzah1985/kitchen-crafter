# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only

module KitchenCrafter
  class CabinetPlacementTool
    FIT_EDGE = [15, 135, 91, 255].freeze
    OVERLAP_EDGE = [202, 61, 37, 255].freeze

    def self.box(width, depth, height)
      { :footprint => [[0, 0], [width, 0], [width, depth], [0, depth]],
        :vertical => [0, height] }
    end

    def self.recipe_solids(recipe)
      runs = recipe['runs'].each_with_object({}) { |run, map| map[run['id']] = run }
      dims = recipe['build_settings']['resolved_dimensions']
      if recipe['placements']
        return recipe['placements'].reject { |entry| entry['front'] == 'open' }.flat_map do |entry|
          FreeformScene.placement_collision_solids(entry, runs.fetch(entry['run_id']), dims)
        end
      end

      modules = LayoutBuilder.index_modules(recipe)
      takeoffs = LayoutRecipe.index_takeoffs(recipe['joins'], runs)
      records = LayoutRecipe.physical_module_records(runs, modules, takeoffs)
      solids = records.reject { |item| item[:entry]['front'] == 'open' }.flat_map do |item|
        LayoutRecipe.module_collision_solids(item, dims)
      end
      runs.each_value do |run|
        next unless run['kind'] == 'island'
        solids << { :footprint => LayoutRecipe.island_collision_footprint(run),
                    :vertical => [0, dims['base_height_mm']] }
      end
      solids
    end

    def self.start(model, name, solids, finished = nil, island_space: nil, &build_definition)
      tool = new(model, name, solids, finished, island_space, &build_definition)
      model.select_tool(tool)
      Main.focus_model_window
      true
    end

    def initialize(model, name, solids, finished, island_space = nil, &build_definition)
      @model = model
      @name = name
      @finished = finished
      @build_definition = build_definition
      @island_space = island_space
      @point = Sketchup::InputPoint.new
      @edges = []
      @preview_edges = []
      solids.each do |solid|
        bottom, top = solid[:vertical].map do |z|
          solid[:footprint].map { |x, y| Geom::Point3d.new(x.to_f.mm, y.to_f.mm, z.to_f.mm) }
        end
        bottom.each_index do |i|
          j = (i + 1) % bottom.length
          @edges.concat([bottom[i], bottom[j], top[i], top[j], bottom[i], top[i]])
        end
      end
    end

    def activate
      hint = @island_space ? 'Hover over a floor face or edge to check the space. ' : ''
      Sketchup.status_text = "#{@name} — #{hint}Click to place. Press Esc to cancel."
    end

    def suspend(view)
      view.invalidate
    end

    def resume(view)
      activate
      view.invalidate
    end

    def deactivate(view)
      finished = @finished
      @finished = nil
      finished.call if finished
      view.invalidate
    end

    def onCancel(_reason, _view)
      @model.select_tool(nil)
    end

    def onMouseMove(_flags, x, y, view)
      pick_position(view, x, y)
      view.tooltip = @transform ? placement_tooltip : ''
      view.invalidate
    end

    def getExtents
      bounds = Geom::BoundingBox.new
      bounds.add(@preview_edges) unless @preview_edges.empty?
      bounds.add(@space_preview[:lines]) if @space_preview
      bounds
    end

    def draw(view)
      return unless @transform

      view.drawing_color = Sketchup::Color.new(*DrawTool::GHOST_EDGE)
      if @space_preview
        view.line_width = 2
        view.draw(GL_LINES, @space_preview[:lines])
        if @space_preview.key?(:fits)
          color = @space_preview[:fits] ? FIT_EDGE : OVERLAP_EDGE
          view.drawing_color = Sketchup::Color.new(*color)
        end
      end
      view.draw(GL_LINES, @preview_edges) unless @preview_edges.empty?
      @point.draw(view) if @point.display?
    end

    def onLButtonDown(_flags, x, y, view)
      pick_position(view, x, y)
      return unless @transform

      instance = CabinetPlacementTool.place(@model, @name, @transform, &@build_definition)
      @model.selection.clear
      @model.selection.add(instance)
      @model.select_tool(nil)
    rescue StandardError => error
      KitchenCrafter.log_error(@name, error)
      @model.select_tool(nil)
      UI.messagebox("#{@name} failed: #{error.message}")
    end

    def self.place(model, name, transform)
      model.start_operation(name, true)
      operation_open = true
      definition = yield
      instance = model.active_entities.add_instance(definition, transform)
      raise 'SketchUp could not insert the component.' unless instance
      SmartCutouts.reconcile(model, true)
      model.commit_operation
      instance
    rescue StandardError
      model.abort_operation if operation_open
      raise
    end

    private

    def pick_position(view, x, y)
      @point.pick(view, x, y)
      @space_preview = nil
      @transform = nil
      @preview_edges = []
      return unless @point.valid?

      @space_preview = @island_space && @island_space.preview(@point)
      @transform = @space_preview ? @space_preview[:transform] : Geom::Transformation.new(@point.position)
      @preview_edges = @edges.map { |point| point.transform(@transform) }
    end

    def placement_tooltip
      return @point.tooltip unless @space_preview

      if @space_preview.key?(:fits)
        return 'Island extends outside the highlighted area' unless @space_preview[:fits]

        clearance = Units.format_mm(@space_preview[:clearance].to_mm)
        return "Island fits · Nearest boundary: #{clearance}"
      end

      length = Units.format_mm(@space_preview[:edge_length].to_mm)
      "Aligned to edge · Length: #{length}"
    end
  end
end

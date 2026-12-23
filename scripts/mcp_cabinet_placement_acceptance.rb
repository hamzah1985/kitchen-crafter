# In a fresh, unsaved SketchUp 2026/2027 model, call
# KitchenCabinetPlacementAcceptance.run { |result| puts result.inspect }.
module KitchenCabinetPlacementAcceptance
  def self.inventory(model)
    [model.entities.map(&:persistent_id).sort,
     model.definitions.map(&:name).sort, model.materials.map(&:name).sort]
  end

  def self.check_island_space(model, start)
    view = model.active_view
    camera = view.camera
    original = inventory(model)
    model.start_operation('Island Space Test', true)
    open = true
    room = model.entities.add_group
    room.entities.add_face([0, 0, 0], [6000.mm, 0, 0], [6000.mm, 4000.mm, 0], [0, 4000.mm, 0])
    angle = 30.degrees
    frame = Geom::Transformation.rotation(ORIGIN, Z_AXIS, angle)
    room.transformation = frame
    centre = Geom::Point3d.new(3000.mm, 2000.mm, 0).transform(frame)
    eye = Geom::Point3d.new(centre.x, centre.y, 6000.mm)
    view.camera = Sketchup::Camera.new(eye, centre, Y_AXIS, false)
    view.zoom(room)
    baseline = inventory(model)
    start.call
    tool = model.tools.active_tool
    [[:fits, 1000, 1000], [:outside, 5500, 1000], [:edge, 1000, 0]].each do |state, x, y|
      pixel = view.screen_coords(Geom::Point3d.new(x.mm, y.mm, 0).transform(frame))
      tool.onMouseMove(0, pixel.x, pixel.y, view)
      preview = tool.instance_variable_get(:@space_preview)
      raise "Island did not highlight the #{state} reference." unless preview && tool.getExtents.valid?
      raise 'Island did not align with the rotated room.' unless preview[:transform].xaxis.parallel?(frame.xaxis)
      if state == :outside
        raise 'Island did not report a boundary overlap.' unless preview[:fits] == false
      else
        raise 'Island did not recognize the available footprint.' unless preview[:fits]
      end
      raise 'Island did not detect the hovered edge.' if state == :edge && !preview[:edge_length]
    end
    tool.onCancel(0, view)
    tool = nil
    raise 'Island space preview changed the model.' unless inventory(model) == baseline

    model.abort_operation
    open = false
    raise 'Island space test left temporary geometry.' unless inventory(model) == original
  ensure
    tool.onCancel(0, view) if tool.is_a?(KitchenCrafter::CabinetPlacementTool)
    model.abort_operation if open
    view.camera = camera if camera
  end

  def self.run(&finished)
    model = Sketchup.active_model
    raise 'Use a fresh, unsaved model.' unless model && model.path.empty? &&
      !model.modified? && model.active_path.nil?

    view = model.active_view
    original = inventory(model)
    model.start_operation('Placement Test Marker', true)
    marker = model.entities.add_line([0, 0, 0], [137.mm, 137.mm, 0])
    model.commit_operation
    baseline = inventory(model)
    main = KitchenCrafter::Main
    style = ['scandi', 'asis', '', '{}']
    sets = KitchenCrafter::KitchenSets
    set = sets.recipe(sets.draft('linear_compact'))
    scene = {
      'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 2400,
                   'origin_mm' => [0, 0], 'direction' => [1, 0],
                   'room_facing_normal' => [0, -1], 'room_facing_normal_status' => 'user_confirmed' }],
      'placements' => [{ 'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
                         'position_mm' => 0, 'width_mm' => 600, 'front' => 'door' }]
    }
    actions = {
      'catalog cabinet' => lambda { main.place_cabinet('base_600_door', *style) },
      'island' => lambda { main.build_island('{}', *style) },
      'automatic kitchen' => lambda { main.build_auto_layout(set.to_json, *style) },
      'freeform kitchen' => lambda { main.build_freeform_scene(scene.to_json, *style) }
    }
    midpoint = Geom.linear_combination(0.5, marker.start.position, 0.5, marker.end.position)
    pixel = view.screen_coords(midpoint)
    placed = nil
    current = nil
    steps = []
    actions.each do |label, start|
      steps.concat([
        lambda do
          current = label
          start.call
          tool = model.tools.active_tool
          raise 'Placement did not start.' unless tool.is_a?(KitchenCrafter::CabinetPlacementTool)
          tool.onMouseMove(0, pixel.x, pixel.y, view)
          raise 'Missing viewport outline.' unless tool.getExtents.valid?
          tool.onCancel(0, view)
          raise 'Hover or cancel changed the model.' unless inventory(model) == baseline
          start.call
          tool = model.tools.active_tool
          tool.onMouseMove(0, pixel.x, pixel.y, view)
          if label == 'island'
            preview = tool.instance_variable_get(:@space_preview)
            raise 'Island did not snap to the open edge.' unless preview && preview[:edge_length]

            expected = preview[:transform]
          end
          tool.onLButtonDown(0, pixel.x, pixel.y, view)
          placed = inventory(model)
          raise 'Expected one placed component.' unless placed.first.size == baseline.first.size + 1
          if expected
            actual = model.selection.first.transformation
            same_transform = actual.to_a.zip(expected.to_a).all? { |a, b| (a - b).abs < 1e-6 }
            raise 'Placed island did not match its preview.' unless same_transform
          end
        end,
        lambda { Sketchup.undo },
        lambda { raise 'One Undo did not restore the prior state.' unless inventory(model) == baseline
                 Sketchup.undo },
        lambda { raise 'Found an extra undo entry.' unless inventory(model) == original
                 Sketchup.redo },
        lambda { raise 'First Redo did not restore the marker.' unless inventory(model) == baseline
                 Sketchup.redo },
        lambda { raise 'One Redo did not restore the component.' unless inventory(model) == placed
                 Sketchup.undo }
      ])
    end
    steps << lambda { Sketchup.undo }
    steps << lambda { raise 'Final state differs from the original.' unless inventory(model) == original }
    steps << lambda { current = 'island space recognition'
                     check_island_space(model, actions.fetch('island')) }
    cabinet = nil
    original_width = nil
    steps.concat([
      lambda do
        current = 'detached line cabinet resize'
        lines = [[[0, 0, 0], [4300, 0, 0]]]
        raise 'Line-based kitchen generation failed.' unless main.build_auto_from_preview('scandi', 1, false, model, lines)

        root = model.entities.grep(Sketchup::ComponentInstance).find do |instance|
          KitchenCrafter::LayoutBuilder.managed_root_settings?(KitchenCrafter::Builder.settings_of(instance))
        end
        raise 'Line generation did not place a kitchen root.' unless root

        model.start_operation('Detach Line Cabinets', true)
        begin
          cabinet = Array(root.explode).grep(Sketchup::ComponentInstance).find do |instance|
            stamp = KitchenCrafter::Builder.settings_of(instance)
            stamp && stamp['auto_layout_role'] == 'module' && stamp['front'] == 'drawers'
          end
          raise 'Exploding the kitchen did not leave a drawer cabinet.' unless cabinet

          model.commit_operation
        rescue StandardError
          model.abort_operation
          raise
        end
      end,
      lambda do
        original_width = KitchenCrafter::Builder.settings_of(cabinet).fetch('width').to_f
        tool = KitchenCrafter::Resizer::StretchTool.new
        tool.send(:attach, cabinet)
        tool.send(:apply_resize, 0, original_width + 64, true)
        width = KitchenCrafter::Builder.settings_of(cabinet).fetch('width').to_f
        raise 'The detached cabinet was not resized.' unless (width - original_width - 64).abs < 0.001
      end,
      lambda { Sketchup.undo },
      lambda do
        width = KitchenCrafter::Builder.settings_of(cabinet).fetch('width').to_f
        raise 'One Undo did not restore the detached cabinet width.' unless (width - original_width).abs < 0.001

        Sketchup.undo
      end,
      lambda { Sketchup.undo },
      lambda { raise 'The detached resize probe left fixture geometry.' unless inventory(model) == original }
    ])
    # Give SketchUp and the smart-cutout transaction observer a UI turn after
    # each action, just as they get between individual keyboard shortcuts.
    timer = UI.start_timer(0.4, true) do
      begin
        steps.shift.call
        if steps.empty?
          UI.stop_timer(timer)
          finished.call({ :pass => true, :workflows => actions.keys })
        end
      rescue StandardError => error
        UI.stop_timer(timer)
        finished.call({ :pass => false, :workflow => current, :error => error.message, :where => error.backtrace.first })
      end
    end
  end
end

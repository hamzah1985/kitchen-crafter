# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter — SketchUp Extension.

require 'sketchup'
require 'json'

module KitchenCrafter
  # Keeps sink openings synchronized with plugin-generated countertops and
  # base-cabinet top panels. Observer callbacks only schedule work; all model
  # cursor placement reconciles inside its own operation. For native edits a
  # one-shot timer reconciles after the move or deletion.
  module SmartCutouts
    STATE_KEY = 'smart_cutouts'.freeze
    TOP_TOLERANCE_MM = 8.0
    BOTTOM_TOLERANCE_MM = 5.0
    PARALLEL_DOT = 0.995
    CLIP_EPSILON_MM = 0.01

    @model_observers ||= {}
    @scheduled ||= {}
    @processing = false unless instance_variable_defined?(:@processing)
    @reschedule_requested ||= {}
    @failed_reconcile_states ||= {}
    @app_observer_installed = false unless
      instance_variable_defined?(:@app_observer_installed)

    class ModelWatcher < Sketchup::ModelObserver
      def onPlaceComponent(instance)
        KitchenCrafter::SmartCutouts.schedule(instance.model)
      end

      def onTransactionCommit(model)
        KitchenCrafter::SmartCutouts.schedule(model)
      end

      def onTransactionUndo(model)
        KitchenCrafter::SmartCutouts.schedule(model)
      end

      def onTransactionRedo(model)
        KitchenCrafter::SmartCutouts.schedule(model)
      end
    end

    class AppWatcher < Sketchup::AppObserver
      def expectsStartupModelNotifications
        true
      end

      # These only attach the observer — they never schedule a reconcile. The
      # Warehouse forbids changing a model the user has not touched: doing it on
      # open/activate adds an undo entry and makes SketchUp prompt to save a file
      # the user only looked at. Stale cutouts are picked up by the ModelWatcher
      # callbacks above as soon as the user actually edits something.
      def onNewModel(model)
        KitchenCrafter::SmartCutouts.attach(model)
      end

      def onOpenModel(model)
        KitchenCrafter::SmartCutouts.attach(model)
      end

      def onActivateModel(model)
        KitchenCrafter::SmartCutouts.attach(model)
      end

      def onCloseModel(model) # rubocop:disable SketchupSuggestions/Compatibility -- only SketchUp 2027 and newer dispatch this callback
        KitchenCrafter::SmartCutouts.detach(model)
      end

      def onQuit
        KitchenCrafter::SmartCutouts.clear_observers
      end
    end

    module_function

    def install
      @app_observer ||= AppWatcher.new
      unless @app_observer_installed
        Sketchup.add_observer(@app_observer)
        @app_observer_installed = true
      end
      model = Sketchup.active_model
      # Attach only. Reconciling here would edit the open model at extension
      # load time, which the Warehouse rejects as a change the user did not ask
      # for; the observers handle it on the user's next edit instead.
      attach(model) if model
    rescue StandardError => e
      puts "[Kitchen Crafter] smart cutout install failed: #{e.message}"
    end

    def attach(model)
      return unless model

      key = model
      return if @model_observers[key]

      observer = ModelWatcher.new
      model.add_observer(observer)
      @model_observers[key] = observer
    rescue StandardError => e
      puts "[Kitchen Crafter] smart cutout observer attach failed: #{e.message}"
    end

    def schedule(model)
      return unless model
      if @processing
        @reschedule_requested[model] = true
        return
      end

      # Only a later external transaction may retry a failed state. Target
      # geometry can have changed while the sink coordinates stayed identical
      # (for example after widening a worktop). Keep callbacks raised by our
      # own in-flight commit above from clearing the immediate-loop guard.
      @failed_reconcile_states.delete(model)

      key = model
      return if @scheduled[key]

      @scheduled[key] = UI.start_timer(0.05, false) do
        @scheduled.delete(key)
        reconcile(model)
      end
    rescue StandardError => e
      @scheduled.delete(key) if key
      puts "[Kitchen Crafter] smart cutout schedule failed: #{e.message}"
    end

    def reconcile(model, placement_operation = false)
      return unless model
      return if @processing

      reconcile_failed = false

      # Reconcile both the model root and the currently open edit context. The
      # latter keeps a kitchen working after its cabinets have been collected
      # into a group and the user opens that group to move a sink.
      contexts = [model.entities] # rubocop:disable SketchupSuggestions/ModelEntities -- distinguish the model root from nested editing contexts
      active_entities = model.active_entities
      contexts << active_entities if active_edit_context?(model, active_entities)

      targets = []
      desired = {}
      contexts.each do |entities|
        sinks, context_targets = sinks_and_targets(entities)
        targets.concat(context_targets)
        context_targets.each { |target| desired[target] ||= [] }

        sinks.each do |sink|
          settings = Builder.settings_of(sink)
          next unless settings

          arguments = settings.values_at('width', 'height', 'depth', 'drawers')
          arguments << settings['sink_family'] if settings['sink_family']
          profiles = Builder.sink_cutout_profiles(*arguments)
          rim_z = if settings.key?('sink_rim_z')
                    settings['sink_rim_z'].to_f
                  else
                    settings['depth'].to_f
                  end
          context_targets.each do |target|
            add_sink_profiles_for_target(desired[target], sink, target, profiles, rim_z)
          end
        end
      end
      targets.uniq!

      state_pairs = targets.map do |target|
        [target, canonical_state(current_state(target)),
         canonical_state(desired[target])]
      end
      state_signature = state_pairs.map do |target, current, wanted|
        [target.object_id, current, wanted]
      end
      return if @failed_reconcile_states[model] == state_signature

      changes = state_pairs.reject { |_target, current, wanted| current == wanted }
                            .map(&:first)
      if changes.empty?
        @failed_reconcile_states.delete(model)
        return
      end

      cleanup_scope = Main.capture_plugin_definition_cleanup_scope(model)
      @processing = true
      if placement_operation
        apply_cutout_changes(model, changes, desired, cleanup_scope)
        return
      end
      operation_open = false
      operation_transparent = false
      begin
        # Transparent observer operations are preferred where supported so the
        # reconciliation remains part of the user's triggering edit. SketchUp
        # 2017 rejects the four-argument signature, so fall back to a normal
        # operation on that host instead of losing cutout updates entirely.
        model.start_operation('Update Sink Cutouts', true, false, true)
        operation_transparent = true
      rescue ArgumentError, TypeError
        KitchenCrafter.report_rescue('smart_cutouts.rb:199')
        model.start_operation('Update Sink Cutouts', true)
      end
      operation_open = true
      apply_cutout_changes(model, changes, desired, cleanup_scope)
      model.commit_operation
      operation_open = false
      begin
        model.active_view.invalidate
      rescue StandardError
        KitchenCrafter.report_rescue('smart_cutouts.rb:173')
        nil
      end
    rescue StandardError => e
      # The placement tool owns the entire edit and rolls it back on failure.
      raise if placement_operation
      reconcile_failed = true
      @failed_reconcile_states[model] = state_signature if state_signature
      KitchenCrafter.log_error('smart_cutouts.rb:177', e)
      # The four-argument form is transparent on newer hosts, while the
      # compatibility fallback is an ordinary operation. A transparent
      # operation must be committed on failure: aborting it would also abort
      # the user's triggering move/place/delete operation. The replacement
      # path cleans up any temporary definition before this point, so committing
      # preserves the user edit without exposing a partially swapped target.
      if operation_open
        begin
          if operation_transparent
            model.commit_operation
          else
            model.abort_operation
          end
          operation_open = false
        rescue StandardError
          KitchenCrafter.report_rescue('smart_cutouts.rb:185')
          nil
        end
      end
      puts "[Kitchen Crafter] smart cutout update failed: #{e.message}\n#{Array(e.backtrace).first(8).join("\n")}"
    ensure
      @processing = false
      pending_models = @reschedule_requested.keys
      @reschedule_requested.clear
      pending_models.each do |pending_model|
        # A failed transparent commit can itself fire onTransactionCommit while
        # this observer is still processing. Retrying that unchanged geometry
        # immediately creates a permanent timer/transaction loop. A later
        # user transaction will schedule a fresh attempt normally.
        next if reconcile_failed && pending_model.equal?(model)

        schedule(pending_model)
      end
    end

    def apply_cutout_changes(model, changes, desired, cleanup_scope)
      changes.each { |target| rebuild_target(model, target, desired[target]) }
      Main.purge_plugin_orphans(model, cleanup_scope)
    end

    def active_edit_context?(model, active_entities)
      return false unless active_entities

      if model.respond_to?(:active_path)
        !Array(model.active_path).empty?
      else
        !active_entities.equal?(model.entities) # rubocop:disable SketchupSuggestions/ModelEntities -- distinguish the model root from nested editing contexts
      end
    end

    def detach(model)
      return unless model

      observer = @model_observers.delete(model)
      if observer && model.respond_to?(:remove_observer)
        model.remove_observer(observer)
      end
      timer = @scheduled.delete(model)
      UI.stop_timer(timer) if timer && UI.respond_to?(:stop_timer)
      @reschedule_requested.delete(model)
      @failed_reconcile_states.delete(model)
    rescue StandardError => e
      KitchenCrafter.log_error('smart_cutouts.detach', e)
    end

    def clear_observers
      @model_observers.keys.each { |model| detach(model) }
      @scheduled.keys.each { |model| detach(model) }
      @model_observers.clear
      @scheduled.clear
      @reschedule_requested.clear
      @failed_reconcile_states.clear
      if @app_observer_installed && @app_observer && Sketchup.respond_to?(:remove_observer)
        Sketchup.remove_observer(@app_observer)
        @app_observer_installed = false
      end
    rescue StandardError => e
      KitchenCrafter.log_error('smart_cutouts.clear_observers', e)
      @model_observers = {}
      @scheduled = {}
    end

    def sinks_and_targets(entities)
      sinks = []
      targets = []
      entities.each do |entity|
        next unless entity.respond_to?(:definition) && entity.respond_to?(:transformation)
        next if entity.respond_to?(:valid?) && !entity.valid?

        settings = Builder.settings_of(entity)
        next unless settings

        if sink_settings?(settings)
          sinks << entity
        elsif target_settings?(settings)
          targets << entity
        end
      end
      [sinks, targets]
    end

    def sink_settings?(settings)
      settings['category'].to_s == 'Accessories' && settings['front'].to_s == 'sink'
    end

    def target_settings?(settings)
      return false if %w[module worktop cooktop].include?(
        settings['auto_layout_role'].to_s
      )
      return false if settings['freeform_scene_role'].to_s == 'module'
      return false if %w[module worktop stool lamp].include?(
        settings['island_role'].to_s
      )

      return true if settings['category'].to_s == 'Accessories' && settings['front'].to_s == 'countertop'
      return true if settings['category'].to_s == 'Island'

      %w[Base Corner].include?(settings['category'].to_s) && !truthy?(settings['wall'])
    end

    def truthy?(value)
      return value if value == true || value == false
      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      %w[true 1 yes].include?(value.to_s.strip.downcase)
    end

    def add_sink_profiles_for_target(output, sink, target, profiles, sink_rim_z)
      return unless target.respond_to?(:definition)
      return if target.respond_to?(:valid?) && !target.valid?

      relative = target.transformation.inverse * sink.transformation
      zaxis = Z_AXIS.transform(relative)
      return if zaxis.length < 1.0e-9

      vertical_scale = zaxis.dot(Z_AXIS)
      zaxis.normalize!
      return if zaxis.dot(Z_AXIS) < PARALLEL_DOT

      top_z, xy_bounds = target_surface_info(target.definition)
      return unless top_z && xy_bounds

      rim_origin = relative * Geom::Point3d.new(0, 0, sink_rim_z.to_f * Builder::MM)
      rim_z_mm = rim_origin.z / Builder::MM
      return if top_z > rim_z_mm + TOP_TOLERANCE_MM

      sink_pid = sink.respond_to?(:persistent_id) ? sink.persistent_id : sink.entityID
      profiles.each_with_index do |profile, index|
        next if top_z < rim_z_mm - profile['bowl_depth'].to_f * vertical_scale - BOTTOM_TOLERANCE_MM
        points = rounded_profile_points(profile).map do |x, y|
          point = relative * Geom::Point3d.new(x * Builder::MM, y * Builder::MM,
                                               sink_rim_z.to_f * Builder::MM)
          [point.x / Builder::MM, point.y / Builder::MM]
        end
        next unless polygon_intersects_bounds?(points, xy_bounds)

        output << {
          'sink_pid' => sink_pid,
          'profile' => index,
          'points' => points.map { |point| [point[0].round(3), point[1].round(3)] }
        }
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] sink/target cutout check failed: #{e.message}"
    end

    def rounded_profile_points(profile)
      remove_duplicate_points(Builder.rounded_profile_polygon(profile))
    end

    def target_surface_info(definition)
      surfaces = cuttable_surfaces(definition)
      return [nil, nil] if surfaces.empty?

      top_z = surfaces.map { |surface| surface[:max_z] }.max / Builder::MM
      min_x = surfaces.map { |surface| surface[:min_x] }.min / Builder::MM
      max_x = surfaces.map { |surface| surface[:max_x] }.max / Builder::MM
      min_y = surfaces.map { |surface| surface[:min_y] }.min / Builder::MM
      max_y = surfaces.map { |surface| surface[:max_y] }.max / Builder::MM
      [top_z, [min_x, max_x, min_y, max_y]]
    end

    def cuttable_surfaces(definition)
      surfaces = []
      collect_cuttable_surfaces(definition.entities, Geom::Transformation.new, surfaces)
      surfaces
    end

    def collect_cuttable_surfaces(entities, parent_transform, output, inside_worktop = false)
      entities.each do |entity|
        next unless entity.respond_to?(:definition) && entity.respond_to?(:transformation)

        transform = parent_transform * entity.transformation
        name = entity.name.to_s
        sub = entity.definition.entities
        island_worktop = entity.respond_to?(:get_attribute) &&
                         entity.get_attribute(Builder.adict_for(entity), 'island_role').to_s == 'worktop'
        worktop_container = inside_worktop || %w[Countertop Top Island Countertop].include?(name) ||
                            island_worktop
        direct_faces = sub.grep(Sketchup::Face)
        if worktop_container && !direct_faces.empty?
          bounds = transformed_bounds(entity.definition.bounds, transform)
          output << bounds.merge(entity: entity, transform: transform)
        end
        # Accessory worktops and island worktops wrap the actual manufactured
        # slab component in one or more face-less "Countertop" containers.
        # Descend until the solid part is reached instead of trying to punch the
        # empty wrapper. Carcass traversal preserves legacy Base/Corner tops.
        children = sub.select do |child|
          child.respond_to?(:definition) && child.respond_to?(:transformation)
        end
        if !children.empty? && (worktop_container || name == 'Carcass')
          collect_cuttable_surfaces(children, transform, output, worktop_container)
        end
      end
    end

    def transformed_bounds(bounds, transform)
      points = (0..7).map { |index| transform * bounds.corner(index) }
      {
        min_x: points.map(&:x).min, max_x: points.map(&:x).max,
        min_y: points.map(&:y).min, max_y: points.map(&:y).max,
        min_z: points.map(&:z).min, max_z: points.map(&:z).max
      }
    end

    def polygon_intersects_bounds?(points, bounds)
      min_x, max_x, min_y, max_y = bounds
      poly_min_x = points.map { |point| point[0] }.min
      poly_max_x = points.map { |point| point[0] }.max
      poly_min_y = points.map { |point| point[1] }.min
      poly_max_y = points.map { |point| point[1] }.max
      return false unless poly_max_x > min_x && poly_min_x < max_x && poly_max_y > min_y && poly_min_y < max_y
      clipped = clip_polygon(points, min_x, max_x, min_y, max_y)
      clipped.length >= 3 && polygon_area(clipped).abs > 1.0e-8
    end

    def current_state(target)
      return [] if target.respond_to?(:valid?) && !target.valid?
      definition = target.respond_to?(:definition) ? target.definition : nil
      return [] unless definition && definition.respond_to?(:get_attribute)

      raw = definition.get_attribute(Builder.adict_for(definition), STATE_KEY, '[]').to_s
      state = JSON.parse(raw)
      state.is_a?(Array) ? state : []
    rescue StandardError
      KitchenCrafter.report_rescue('smart_cutouts.rb:331')
      []
    end

    # Rebuild helpers clear and recreate a target definition. Keep the last
    # successful cutout payload available so a synchronous resize/update can
    # restore its holes before the observer's deferred reconciliation runs.
    # The observer still owns removal or relocation reconciliation when the
    # sink has moved or disappeared.
    def saved_cutouts(definition)
      return [] unless definition && definition.respond_to?(:get_attribute)

      raw = definition.get_attribute(
        Builder.adict_for(definition), STATE_KEY, '[]'
      ).to_s
      state = JSON.parse(raw)
      state.is_a?(Array) ? state : []
    rescue StandardError => error
      KitchenCrafter.log_error('smart_cutouts.saved_cutouts', error)
      []
    end

    def reapply_saved_cutouts(model, definition, cutouts)
      return 0 unless model && definition && !Array(cutouts).empty?

      applied, complete = apply_cutouts_with_status(definition, cutouts)
      raise 'Could not reapply all sink cutouts to rebuilt geometry.' unless complete

      if complete
        definition.set_attribute(Builder::ADICT, STATE_KEY, JSON.generate(cutouts))
        Builder.tag_opencutlist_materials(definition)
      end
      applied
    rescue StandardError => error
      KitchenCrafter.log_error('smart_cutouts.reapply_saved_cutouts', error)
      # A rebuild caller must be able to abort its surrounding operation. A
      # partial restore is not a usable cabinet, and returning zero here would
      # let it commit a pristine, hole-less replacement while the old live
      # definition has already been released.
      raise
    end

    def canonical_state(state)
      Array(state).sort_by do |item|
        [item['sink_pid'].to_i, item['profile'].to_i, JSON.generate(item['points'])]
      end
    end

    def rebuild_target(model, target, cutouts)
      return if target.respond_to?(:valid?) && !target.valid?

      settings = Builder.settings_of(target)
      return unless settings

      if IslandBuilder.island_settings?(settings)
        spec = nil
        style = settings['style']
        opts = settings.each_with_object({}) { |(key, value), result| result[key.to_sym] = value }
      else
        spec, style, opts = Main.spec_opts_from_stamp(settings)
      end
      native_textures = if Main.respond_to?(:capture_native_texture_overrides)
                          Main.capture_native_texture_overrides(target)
                        end
      replacement = build_replacement_with_finishes(
        model, spec, style, settings, opts
      )
      raise 'Could not build safe replacement geometry for sink cutouts.' unless replacement

      applied, complete = apply_cutouts_with_status(replacement, cutouts)
      unless cutouts.empty? || complete
        raise 'Could not apply all sink cutouts to rebuilt geometry.'
      end
      # Cutouts permanently edit manufactured panel definitions after the
      # shared rebuild helper's tag pass, so retype the final geometry tree.
      Builder.tag_opencutlist_materials(replacement)
      if cutouts.empty?
        begin
          replacement.delete_attribute(Builder::ADICT, STATE_KEY)
        rescue StandardError
          KitchenCrafter.report_rescue('smart_cutouts.rb:360')
          nil
        end
      else
        # A requested profile reaches this branch only after its cut succeeded;
        # persist that exact payload so later reconciliation can skip it.
        replacement.set_attribute(Builder::ADICT, STATE_KEY, JSON.generate(cutouts))
      end
      replace_target_definition(target, replacement)
      if native_textures && Main.respond_to?(:restore_native_texture_overrides)
        Main.restore_native_texture_overrides(target, native_textures)
      end
      replacement = nil
      applied
    rescue StandardError
      remove_unused_definition(model, replacement) if replacement
      raise
    end

    # A transparent observer operation cannot safely abort: doing so would also
    # undo the user's triggering move/place operation. Build and finish a fresh
    # definition first, cut only that unplaced definition, and swap the target
    # after every fallible geometry step succeeds. A failure removes the
    # unreturned temporary definition before it reaches the caller.
    def build_replacement_with_finishes(model, spec, style, existing, opts)
      options = (opts || {}).dup
      existing ||= {}
      ftype = (options[:ftype] || existing['ftype']).to_s
      fvalue = (options[:fvalue] || existing['fvalue']).to_s
      options[:ftype] = ftype
      options[:fvalue] = fvalue
      active_mat = Main.resolve_finish(model, ftype, fvalue)
      active_mat = Main.apply_texture_controls(active_mat, options)
      front_mat = if Main.finish_scope_affects_fronts?(
                       options[:finish_scope] || options[:mat_mode]
                     )
                    active_mat
                  else
                    Main.front_material_for(
                      model, ftype, fvalue, options, existing
                    )
                  end

      definition = nil
      begin
        definition = if IslandBuilder.island_settings?(existing)
                       IslandBuilder.build(
                         model, IslandBuilder.recipe_from_settings(existing),
                         Main.valid_style(style), front_mat, options
                       )
                     else
                       Builder.build(
                         model, spec, Main.valid_style(style), front_mat, options
                       )
                     end
        return nil unless definition

        Main.apply_configured_finish_slots(
          definition, model, options, active_mat
        )
        Main.stamp_extended_options(definition, options)
        Builder.tag_opencutlist_materials(definition)
        definition
      rescue StandardError
        remove_unused_definition(model, definition) if definition
        raise
      end
    end

    def replace_target_definition(target, replacement)
      if target.respond_to?(:definition=)
        target.definition = replacement
        return target
      end
      if target.respond_to?(:to_component)
        instance = target.to_component
        if instance && instance.respond_to?(:definition=)
          instance.definition = replacement
          return instance
        end
      end

      raise 'The cutout target cannot accept replacement component geometry.'
    end

    def remove_unused_definition(model, definition)
      return unless definition
      return if definition.respond_to?(:instances) && !definition.instances.empty?

      definitions = model.respond_to?(:definitions) ? model.definitions : nil
      definitions.remove(definition) if definitions.respond_to?(:remove)
    rescue StandardError => e
      puts "[Kitchen Crafter] temporary cutout definition cleanup skipped: #{e.message}"
    end

    def apply_cutouts(definition, cutouts)
      return 0 if cutouts.empty?

      surfaces = cuttable_surfaces(definition)
      count = 0
      surfaces.each do |surface|
        cutouts.each do |cutout|
          points = cutout['points']
          next unless polygon_intersects_surface_bounds?(points, surface)

          count += 1 if cut_surface(surface, points)
        end
      end
      count
    end

    # A cutout request can contain several profiles, while one profile can
    # span more than one manufactured surface. Apply one request at a time so
    # a partial batch cannot be stamped as a complete saved state. The integer
    # count remains the public result used by existing callers.
    def apply_cutouts_with_status(definition, cutouts)
      if cutouts.empty?
        return [apply_cutouts(definition, cutouts), true]
      end

      applied = 0
      complete = true
      cutouts.each do |cutout|
        surfaces = cuttable_surfaces(definition)
        candidates = surfaces.select do |surface|
          polygon_intersects_surface_bounds?(cutout['points'], surface)
        end
        # A sink profile can legitimately be outside every manufactured slab
        # (for example while a sink is being dragged across a gap). Persisting
        # that no-op state avoids treating it as a failed cut and retrying it
        # forever; a later sink transaction will change the desired points.
        next if candidates.empty?

        result = apply_cutouts(definition, [cutout])
        count = result.respond_to?(:to_i) ? result.to_i : 0
        applied += count
        complete = false if count < candidates.length
      end
      [applied, complete]
    end

    def polygon_intersects_surface_bounds?(points, surface)
      polygon_intersects_bounds?(
        points,
        [surface[:min_x].to_f / Builder::MM,
         surface[:max_x].to_f / Builder::MM,
         surface[:min_y].to_f / Builder::MM,
         surface[:max_y].to_f / Builder::MM]
      )
    end

    def cut_surface(surface, root_points_mm)
      entity = surface[:entity]
      return false unless entity.valid?

      # Cut-list boards are shared component definitions, so a worktop opening
      # would otherwise be punched through every identical board in the model —
      # and, if this board is still the cache's master, through every worktop
      # built after it. release_shared_part isolates AND retires the definition.
      # make_unique leaves the instance transformation alone, so the surface
      # transform stays valid.
      inverse = surface[:transform].inverse
      local_xy = root_points_mm.map do |x, y|
        point = inverse * Geom::Point3d.new(x.to_f * Builder::MM, y.to_f * Builder::MM, 0)
        [point.x, point.y]
      end
      entities = entity.definition.entities
      top_faces = entities.grep(Sketchup::Face).select { |face| face.normal.z > 0.99 }
      return false if top_faces.empty?

      top_z = top_faces.map { |face| face.vertices.map { |vertex| vertex.position.z }.max }.max
      top_face = top_faces.find do |face|
        face.vertices.all? { |vertex| (vertex.position.z - top_z).abs < 1.0e-6 }
      end
      return false unless top_face

      bounds = top_face.bounds
      epsilon = CLIP_EPSILON_MM * Builder::MM
      clipped = clip_polygon(local_xy, bounds.min.x + epsilon, bounds.max.x - epsilon,
                             bounds.min.y + epsilon, bounds.max.y - epsilon)
      return false if clipped.length < 3 || polygon_area(clipped).abs < 1.0e-8

      thickness = cut_depth_for(top_face, entities, top_z)
      return false unless thickness
      return false if thickness <= 1.0e-6

      # Do not fork a shared worktop for a cutout that was rejected by the
      # cheap geometry checks above. The depth is invariant across the copied
      # definition, so the last shared-part mutation can happen immediately
      # before the first write.
      entity = Builder.release_shared_part(entity)
      entities = entity.definition.entities
      face = entities.add_face(clipped.map { |x, y| Geom::Point3d.new(x, y, top_z) })
      return false unless face.is_a?(Sketchup::Face)

      face.reverse! if face.normal.z < 0

      face.pushpull(-thickness)
      true
    rescue StandardError => e
      puts "[Kitchen Crafter] could not cut #{entity && entity.name}: #{e.message}"
      false
    end

    def cut_depth_for(top_face, entities, top_z)
      # A profiled perimeter shares edges with the top face. Those adjacent
      # sweep faces contain many vertices just below `top_z`, so taking their
      # highest vertex cuts only a few millimetres into the slab. Prefer the
      # actual downward-facing underside when it overlaps the top opening.
      top_bounds = top_face.bounds
      bottom_z = nil
      entities.grep(Sketchup::Face).each do |face|
        next if face.equal?(top_face)

        normal = face.normal if face.respond_to?(:normal)
        next unless normal && normal.z < -0.99
        next unless top_bounds && bounds_overlap_xy?(face.bounds, top_bounds)

        z = face.vertices.map { |vertex| vertex.position.z }.max
        bottom_z = z if z < top_z - 1.0e-6 && (bottom_z.nil? || z > bottom_z)
      end

      # Retain the adjacent-face fallback for valid solids without an explicit
      # horizontal underside, such as older hand-built worktops.
      if bottom_z.nil?
        candidate_zs = []
        top_face.edges.each do |edge|
          edge.faces.each do |face|
            next if face.equal?(top_face)

            face.vertices.each do |vertex|
              z = vertex.position.z
              candidate_zs << z if z < top_z - 1.0e-6
            end
          end
        end
        bottom_z = candidate_zs.max
      end

      return nil if bottom_z.nil?

      top_z - bottom_z
    end

    def bounds_overlap_xy?(first, second)
      first.max.x >= second.min.x && first.min.x <= second.max.x &&
        first.max.y >= second.min.y && first.min.y <= second.max.y
    end

    # Sutherland-Hodgman clipping against an axis-aligned rectangle. It lets a
    # wide sink cut adjacent countertop/cabinet modules without requiring the
    # complete bowl outline to fit inside each individual slab.
    def clip_polygon(points, min_x, max_x, min_y, max_y)
      output = remove_duplicate_points(points)
      output = clip_edge(output, 0, min_x, true)
      output = clip_edge(output, 0, max_x, false)
      output = clip_edge(output, 1, min_y, true)
      output = clip_edge(output, 1, max_y, false)
      remove_duplicate_points(output)
    end

    def clip_edge(points, axis, limit, keep_greater)
      return [] if points.empty?

      output = []
      previous = points[-1]
      previous_inside = inside_edge?(previous, axis, limit, keep_greater)
      points.each do |current|
        current_inside = inside_edge?(current, axis, limit, keep_greater)
        if current_inside
          output << edge_intersection(previous, current, axis, limit) unless previous_inside
          output << current
        elsif previous_inside
          output << edge_intersection(previous, current, axis, limit)
        end
        previous = current
        previous_inside = current_inside
      end
      output
    end

    def inside_edge?(point, axis, limit, keep_greater)
      keep_greater ? point[axis] >= limit : point[axis] <= limit
    end

    def edge_intersection(a, b, axis, limit)
      delta = b[axis] - a[axis]
      return a.dup if delta.abs < 1.0e-12

      t = (limit - a[axis]) / delta
      [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]
    end

    def remove_duplicate_points(points)
      output = []
      Array(points).each do |point|
        next if output.any? && point_distance_squared(output[-1], point) < 1.0e-12

        output << point
      end
      output.pop if output.length > 1 && point_distance_squared(output[0], output[-1]) < 1.0e-12
      output
    end

    def point_distance_squared(a, b)
      (a[0] - b[0])**2 + (a[1] - b[1])**2
    end

    def polygon_area(points)
      area = 0.0
      points.each_with_index do |point, index|
        following = points[(index + 1) % points.length]
        area += point[0] * following[1] - following[0] * point[1]
      end
      area / 2.0
    end
  end
end

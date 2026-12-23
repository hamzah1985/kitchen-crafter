# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter — continuous worktop for standalone cabinets.
#
# Select a straight run of placed (standalone) Base cabinets, right-click,
# Kitchen Crafter > Make Continuous Worktop. Each cabinet's own slab is
# switched off through the same stamped rebuild the "Remove Worktop" item
# uses, and one standalone Countertop accessory spanning the whole run is
# built in its place, matching the existing slab's height, depth, thickness,
# edge profile and material. Everything happens in ONE operation, so a single
# Undo restores the separate slabs.
#
# The new slab is an ordinary Accessories > Countertop component, so the
# resizer, smart cut-outs and OpenCutList treat it like any other worktop.
#
# Ruby 2.2 compatible: no `&.`, no squiggly heredocs.

require 'sketchup'
require 'json'

module KitchenCrafter
  module ContinuousWorktop
    TOLERANCE_MM = 1.0
    MAX_GAP_MM = 3.0
    AXIS_TOLERANCE = 1.0e-4
    COMMAND_NAME = 'Make Continuous Worktop'.freeze
    # Cabinet build options that describe the cabinet itself, not a worktop.
    # They must not leak into the stamp of the new Countertop accessory.
    CABINET_ONLY_OPTS = [:countertop, :layout_worktop, :upstand, :upstand_height, :upstand_thickness,
                         :left_side_panel, :right_side_panel, :sink, :fixture_model,
                         :cutout_profiles, :cooktop_model, :hinge, :drawers,
                         :shelves, :doors, :rows, :drawer_profile].freeze

    # --- Pure helpers (no SketchUp objects; unit-tested) ---------------------

    # cabinets: [{ x0:, width:, y:, z:, height:, depth: }] in millimetres in the
    # run frame (x along the run, y = front-to-back offset of the cabinet
    # origin, z = origin elevation). Returns [x_start, x_end] of the slab or
    # raises ArgumentError with a message for the user.
    def self.plan_run(cabinets)
      list = Array(cabinets)
      raise ArgumentError, 'Select at least two Base cabinets.' if list.length < 2

      ref = list.first
      list.each do |cab|
        if (cab[:y].to_f - ref[:y].to_f).abs > TOLERANCE_MM
          raise ArgumentError, 'The cabinet fronts are not in one line. ' \
                               'Line them up before making one worktop.'
        end
        if (cab[:z].to_f - ref[:z].to_f).abs > TOLERANCE_MM ||
           (cab[:height].to_f - ref[:height].to_f).abs > TOLERANCE_MM
          raise ArgumentError, 'The cabinets are not the same height, so one flat ' \
                               'worktop cannot sit on all of them.'
        end
        if (cab[:depth].to_f - ref[:depth].to_f).abs > TOLERANCE_MM
          raise ArgumentError, 'The cabinets are not the same depth.'
        end
      end

      sorted = list.sort_by { |cab| cab[:x0].to_f }
      sorted.each_cons(2) do |left, right|
        gap = right[:x0].to_f - (left[:x0].to_f + left[:width].to_f)
        if gap > MAX_GAP_MM
          raise ArgumentError, "There is a #{gap.round} mm gap in the run. " \
                               'Close it or select each side separately.'
        end
        if gap < -TOLERANCE_MM
          raise ArgumentError, 'Two of the selected cabinets overlap.'
        end
      end
      [sorted.first[:x0].to_f,
       sorted.map { |cab| cab[:x0].to_f + cab[:width].to_f }.max]
    end

    # The slab as a standalone Countertop spec (mm). A standalone countertop is
    # x = 0..width, its foremost edge at y = 0, back at y = height (the slab
    # depth) and top at z = depth (the thickness).
    def self.slab_spec(x_start, x_end, template)
      { category: 'Accessories', front: :countertop,
        width: (x_end - x_start).round(1),
        height: (template[:back_y] - template[:front_y]).round(1),
        depth: (template[:top_z] - template[:bottom_z]).round(1) }
    end

    def self.slab_opts(opts)
      clean = {}
      (opts || {}).each do |key, value|
        next if CABINET_ONLY_OPTS.include?(key.to_s.to_sym)

        clean[key] = value
      end
      clean
    end

    # The standalone slab has no linked appliance/cutout owner. Refuse these
    # hosts before starting an operation instead of deleting their fitted slab
    # and rebuilding the appliance at the bare carcass datum.
    def self.validate_worktop_conversion!(stamp)
      if Builder.boolean_option(stamp, :sink, false) ||
         !(stamp['fixture_model'] || stamp[:fixture_model]).to_s.empty?
        raise ArgumentError, 'A sink cabinet keeps its own worktop with its cut-out. ' \
                             'Leave it out of the selection.'
      end
      unless (stamp['cooktop_model'] || stamp[:cooktop_model]).to_s.strip.empty?
        raise ArgumentError, 'A cabinet with a fitted hob keeps its own worktop ' \
                             'with its cut-out. Leave it out of the selection.'
      end
      true
    end

    # --- SketchUp side -------------------------------------------------------

    # Selected standalone Base cabinets (corners, walls and talls excluded).
    def self.candidates(model)
      return [] unless model && model.respond_to?(:selection)

      model.selection.to_a.select do |entity|
        next false unless entity.is_a?(Sketchup::ComponentInstance)
        next false unless NativeContextMenu.standalone_product_instance?(entity, true)

        settings = Builder.settings_of(entity)
        settings['category'].to_s == 'Base' &&
          NativeContextMenu.standalone_level(settings) == 'base'
      end
    rescue StandardError => e
      KitchenCrafter.log_error('continuous worktop candidates', e)
      []
    end

    def self.make(model = Sketchup.active_model, cabinets = nil)
      raise 'Open a SketchUp model first.' unless model

      cabinets ||= candidates(model)
      raise ArgumentError, 'Select at least two Base cabinets.' if cabinets.length < 2

      settings = {}
      cabinets.each do |cab|
        stamp = JSON.parse(JSON.generate(Builder.settings_of(cab) || {}))
        validate_worktop_conversion!(stamp)
        settings[cab] = stamp
      end
      frame = cabinets.first.transformation
      check_orientation!(cabinets, frame)
      inverse = frame.inverse

      span = plan_run(cabinets.map { |cab| run_record(cab, settings[cab], inverse) })
      template_cab = cabinets.detect { |cab| worktop_part(cab) }
      unless template_cab
        raise ArgumentError, 'None of the selected cabinets has a worktop yet. Add a ' \
                             'worktop to one of them first; the continuous worktop ' \
                             'copies its height, edge and material.'
      end
      template = measure_worktop(template_cab, inverse)

      operation_open = false
      cleanup_scope = Main.capture_plugin_definition_cleanup_scope(model)
      model.start_operation(COMMAND_NAME, true)
      operation_open = true
      remove_cabinet_worktops(model, cabinets.select { |cab| worktop_part(cab) }, settings)
      slab = build_slab(model, span, template, settings[template_cab], frame)
      Main.purge_plugin_orphans(model, cleanup_scope) if
        Main.respond_to?(:purge_plugin_orphans)
      model.commit_operation
      operation_open = false

      model.selection.clear
      model.selection.add(slab)
      Sketchup.status_text = "Kitchen Crafter: one #{Sketchup.format_length(
        (span[1] - span[0]) * Builder::MM)} worktop now covers #{cabinets.length} cabinets."
      model.active_view.invalidate if model.respond_to?(:active_view)
      slab
    rescue StandardError => e
      model.abort_operation if operation_open && model
      puts "[Kitchen Crafter] #{COMMAND_NAME} failed: #{e.message}"
      UI.messagebox("#{COMMAND_NAME}: #{e.message}") if defined?(UI)
      nil
    end

    # Every cabinet must face the same way and be unscaled, so one rectangle
    # in the first cabinet's frame covers them all.
    def self.check_orientation!(cabinets, frame)
      cabinets.each do |cab|
        tr = cab.transformation
        unless Resizer::StretchTool.unit_rigid_transform?(tr) &&
               tr.xaxis.dot(frame.xaxis) > 1.0 - AXIS_TOLERANCE &&
               tr.yaxis.dot(frame.yaxis) > 1.0 - AXIS_TOLERANCE &&
               tr.zaxis.dot(frame.zaxis) > 1.0 - AXIS_TOLERANCE
          raise ArgumentError, 'Select cabinets in one straight run that all face ' \
                               'the same way (corners and turned cabinets need ' \
                               'their own worktop).'
        end
      end
    end

    def self.run_record(cab, stamp, inverse)
      origin = (inverse * cab.transformation).origin
      { x0: origin.x / Builder::MM, y: origin.y / Builder::MM, z: origin.z / Builder::MM,
        width: stamp['width'].to_f, height: stamp['height'].to_f,
        depth: stamp['depth'].to_f }
    end

    # The cabinet's own Countertop part (searched a few levels deep) with the
    # transformation from the cabinet definition to it, or nil.
    def self.worktop_part(cab, entities = nil, transform = nil, depth = 0)
      entities ||= cab.definition.entities
      transform ||= Geom::Transformation.new
      entities.each do |entity|
        next unless entity.is_a?(Sketchup::ComponentInstance) || entity.is_a?(Sketchup::Group)

        local = transform * entity.transformation
        return [entity, local] if entity.name.to_s == 'Countertop'
        next if depth >= 2

        children = entity.respond_to?(:definition) ? entity.definition.entities : entity.entities
        found = worktop_part(cab, children, local, depth + 1)
        return found if found
      end
      nil
    end

    def self.measure_worktop(cab, inverse)
      part, local = worktop_part(cab)
      to_run = inverse * cab.transformation * local
      bounds = part.respond_to?(:definition) ? part.definition.bounds : part.entities.parent.bounds
      xs = []
      ys = []
      zs = []
      8.times do |i|
        point = bounds.corner(i).transform(to_run)
        xs << point.x / Builder::MM
        ys << point.y / Builder::MM
        zs << point.z / Builder::MM
      end
      { front_y: ys.min, back_y: ys.max, bottom_z: zs.min, top_z: zs.max,
        material: part.material }
    end

    # Rebuild each cabinet with countertop off, exactly as "Remove Worktop"
    # does, but inside this command's operation. A definition shared with
    # cabinets outside the selection is split off first; selected cabinets that
    # share one definition are rebuilt once.
    def self.remove_cabinet_worktops(model, cabinets, settings)
      groups = {}
      cabinets.each { |cab| (groups[cab.definition] ||= []) << cab }
      groups.each do |definition, members|
        if definition.instances.length > members.length
          Builder.release_shared_part(members.first)
          members[1..-1].each { |cab| cab.definition = members.first.definition }
        end
        stamp = settings[members.first].merge('countertop' => false)
        spec, style, opts = Main.spec_opts_from_stamp(stamp)
        # The new standalone slab supports the existing cabinet-owned
        # upstands, just as a managed run slab does. Persist that support so
        # subsequent updates and resizes do not discard them.
        opts[:layout_worktop] = true
        Main.rebuild_with_finishes(model, members.first.definition, spec, style, stamp, opts)
        members.each do |cab|
          NativeContextMenu.sync_standalone_instance_attributes(cab, settings[cab])
        end
      end
    end

    def self.build_slab(model, span, template, stamp, frame)
      _spec, style, opts = Main.spec_opts_from_stamp(stamp)
      spec = slab_spec(span[0], span[1], template)
      defn = Main.build_cabinet_definition(
        model, spec, style, stamp['ftype'].to_s, stamp['fvalue'].to_s, slab_opts(opts)
      )
      raise Main.build_failure_message('the worktop', Builder) unless defn

      if template[:material]
        defn.entities.each do |entity|
          next unless entity.respond_to?(:name) && entity.name.to_s == 'Countertop'

          entity.material = template[:material]
        end
        Builder.tag_opencutlist_materials(defn)
      end
      offset = Geom::Transformation.translation(
        Geom::Vector3d.new(span[0] * Builder::MM, template[:front_y] * Builder::MM,
                           template[:bottom_z] * Builder::MM)
      )
      slab = model.active_entities.add_instance(defn, frame * offset)
      slab.set_attribute(Builder::ADICT, 'continuous_worktop', true)
      slab
    end
  end
end

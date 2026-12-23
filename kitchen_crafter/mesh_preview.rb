# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter — SketchUp Extension.

require 'sketchup'
require 'json'
require 'digest/sha1'

module KitchenCrafter
  # In-dialog 3D preview: on each (debounced) form change the dialog asks Ruby
  # to build the cabinet in a throwaway group, harvest its triangles + colours,
  # and push them back as JSON for the WebGL pane to render. Because the mesh
  # comes from the REAL builder the preview can never drift from what Create
  # produces. Fully self-contained — the only hooks elsewhere are a guarded
  # require and two action callbacks in main.rb, plus the viewer pane in dialog.html.
  module MeshPreview
    extend self

    DEFAULT_COLOR = [245, 245, 245, 255].freeze  # neutral near-white (#f5f5f5), matches the carcass
    MESH_CACHE_MAX_ENTRIES = 6
    MESH_CACHE_MAX_BYTES = 32 * 1024 * 1024
    PREVIEW_DEFINITION_NAME_OFFSET = 1_000_000
    # Bump whenever style-sensitive preview generation changes. This also clears
    # meshes produced before Smooth/Shaker were reliably tied to the UI request.
    # Bump whenever the mesh JSON SHAPE changes, not just its contents: a cached
    # payload from a previous shape would be handed to a viewer that no longer
    # understands it. 2b21 introduced per-module parts and grouped outlines.
    MESH_CACHE_VERSION = '2b27-layered-finishes'.freeze

    def update(dialog, spec_json, style, ftype, fvalue, opts_json = nil, request_id = nil)
      model = Sketchup.active_model
      request_text = request_id.to_s
      request_token = (request_text =~ /\A\d+\z/) ? request_text.to_i : nil
      unless model
        deliver_error(dialog, 'No active SketchUp model.', request_token)
        return
      end

      opts = Main.parse_opts(opts_json)

      island_payload = false
      auto_layout_payload = false
      freeform_payload = false
      spec_error = nil
      spec = begin
        h = JSON.parse(spec_json)
        auto_layout_payload = h['schema_id'].to_s == LayoutContract::SCHEMA_ID
        freeform_payload = h['schema_id'].to_s == FreeformScene::SCHEMA_ID
        island_payload = (h['category'] || h[:category]).to_s == IslandBuilder::CATEGORY
        if freeform_payload
          Main.freeform_scene_with_live_options(h, style, opts)
        elsif auto_layout_payload
          # Preview receives the recipe directly, without the manual reflow
          # callback. Repair old corner rows and overlay the current hardware /
          # finish options so the preview changes immediately even when those
          # controls do not need a new layout graph.
          Main.auto_recipe_with_live_options(h, style, opts)
        elsif island_payload
          # Preview and the eventual island build must validate the same
          # construction profile. Using the default 19 mm front here can
          # reject a valid thin-front worktop before the real build sees it.
          IslandBuilder.normalize(
            h, Builder.normalize_construction_opts(opts)
          )
        else
          Main.spec_from_json(h)
        end
      rescue StandardError => e
        puts "[Kitchen Crafter] MeshPreview spec parse failed: #{e.message}"
        spec_error = e.message
        nil
      end
      unless spec
        begin
          # The REASON is what the user needs — the raw spec on its own is a
          # wall of JSON that says nothing about which rule refused it. The
          # Ruby Console is not a diagnostic channel a real user has open.
          deliver_error(dialog, spec_error.to_s.empty? ? 'Invalid spec.' : spec_error,
                        request_token)
        rescue StandardError
          KitchenCrafter.report_rescue('mesh_preview.rb:73')
          nil
        end
        return
      end

      # Appliance talls (oven/oven+micro) have preset-driven drawer counts —
      # lock those so the slider can't override them. All other front types
      # (pantry, drawers cabinet, etc.) should reflect the slider value.
      if !island_payload && %w[oven_housing oven_micro].include?(spec[:front].to_s)
        opts[:drawers] = spec[:drawers] if spec[:drawers]
      end

      cache_key = mesh_cache_key(model, spec_json, style, ftype, fvalue, opts_json, opts)
      cached = mesh_cache_fetch(cache_key)
      if cached
        deliver_mesh(dialog, cached, request_token)
        return nil
      end

      # NOT transparent: a transparent op merges with the user's PREVIOUS operation
      # (e.g. a move), so aborting it also rolled that move back — the cabinet
      # "jumped to an older position" whenever the preview refreshed.
      operation_open = false
      model.start_operation('Cabinet 3D Preview', true)
      operation_open = true
      begin
        # Resolve/create the preview finish inside the throwaway operation so
        # temporary materials are rolled back with the preview geometry.
        opts[:ftype] = ftype.to_s
        opts[:fvalue] = fvalue.to_s
        active_finish = Main.resolve_finish(model, ftype, fvalue)
        if active_finish && Main.respond_to?(:apply_texture_controls)
          active_finish = Main.apply_texture_controls(active_finish, opts) || active_finish
        end
        finish_scope = opts[:finish_scope] || opts[:mat_mode]
        front_override = if Main.finish_scope_affects_fronts?(finish_scope)
                           active_finish
                         else
                           Main.front_material_for(model, ftype, fvalue, opts)
                         end
        apply_preview_material_properties(active_finish, opts)
        grp = model.active_entities.add_group
        defn = with_preview_definition_names do
          if freeform_payload
            FreeformBuilder.build(
              model, spec, { front: front_override }, true, false
            )
          elsif auto_layout_payload
            LayoutBuilder.build(model, spec, front: front_override)
          elsif island_payload
            IslandBuilder.build(model, spec, style.to_s, front_override, opts)
          else
            Builder.build(model, spec, style.to_s, front_override, opts)
          end
        end
        # A failed builder used to be serialized and cached as a valid empty
        # mesh, leaving the pane blank on every retry with no useful error.
        unless defn && defn.valid?
          detail = nil
          if auto_layout_payload && LayoutBuilder.respond_to?(:last_build_error)
            detail = LayoutBuilder.last_build_error
          elsif !freeform_payload && !island_payload &&
                Builder.respond_to?(:last_build_error)
            detail = Builder.last_build_error
          end
          raise(detail && !detail.to_s.empty? ?
                "Cabinet builder returned no preview definition - #{detail}" :
                'Cabinet builder returned no preview definition')
        end

        Main.apply_configured_finish_slots(defn, model, opts, active_finish)
        Builder.tag_opencutlist_materials(defn)

        buckets = {}
        # Keyed by module id (nil = layout-root geometry), so outlines travel
        # with the cabinet the viewer is dragging.
        edges = {}
        soft = {}
        if defn
          grp.entities.add_instance(defn, Geom::Transformation.new)
          collect(grp.entities, Geom::Transformation.new, nil, buckets, edges, soft)
        end
        mesh_json = to_mesh_json(buckets, edges, soft, opts)
        # The mesh has been copied into plain Ruby arrays. Abort the operation to
        # remove every temporary group, definition and material in one step and
        # avoid adding a no-op preview entry to the user's undo stack.
        model.abort_operation
        operation_open = false
        mesh_cache_store(cache_key, mesh_json)
        deliver_mesh(dialog, mesh_json, request_token)
      rescue StandardError => e
        if operation_open && model
          model.abort_operation rescue KitchenCrafter.swallow('mesh_preview.rb:138')
        end
        KitchenCrafter.log_error('mesh_preview update', e)
        begin
          deliver_error(dialog, e.message.to_s, request_token)
        rescue StandardError => deliver_error_failure
          # If delivering the error also fails the user sees nothing at all, so
          # this is the one path that must never be silent.
          KitchenCrafter.log_error('mesh_preview deliver_error', deliver_error_failure)
        end
      end
      nil
    end

    private

    # Send the already-serialized payload directly into JavaScript. Keeping the
    # request token out of the JSON payload lets cached meshes be reused while
    # the browser can still reject an older, slower response.
    def dialog_live?(dialog)
      return false unless dialog
      return false if dialog.respond_to?(:visible?) && !dialog.visible?

      if defined?(KitchenCrafter::Main) &&
         KitchenCrafter::Main.respond_to?(:dialog)
        current = KitchenCrafter::Main.dialog
        return false if current && !current.equal?(dialog)
      end
      true
    rescue StandardError => e
      KitchenCrafter.log_error('mesh_preview dialog check', e)
      false
    end

    def deliver_mesh(dialog, mesh_json, request_token)
      return false unless dialog_live?(dialog)

      dialog.execute_script("setPreviewMesh(#{mesh_json}, #{request_token.to_json})")
      true
    end

    def deliver_error(dialog, message, request_token)
      return false unless dialog_live?(dialog)

      dialog.execute_script(
        "previewMeshError(#{message.to_s.to_json}, #{request_token.to_json})"
      )
      true
    end

    def mesh_cache_key(model, spec_json, style, ftype, fvalue, opts_json, opts = nil)
      digest = Digest::SHA1.new
      [MESH_CACHE_VERSION, model.object_id, spec_json, style, ftype, fvalue, opts_json,
       finish_signature(model, ftype, fvalue),
       finish_slots_signature(model, opts)].each do |part|
        value = part.to_s
        digest << value.bytesize.to_s << ':' << value << '|'
      end
      digest.hexdigest
    end

    def finish_slots_signature(model, opts)
      return '' unless opts.is_a?(Hash)

      slots = opts[:finish_slots] || opts['finish_slots']
      if defined?(Main) && Main.respond_to?(:finish_slots_hash)
        slots = Main.finish_slots_hash(slots)
      end
      slots = JSON.parse(slots) if slots.is_a?(String) && !slots.empty?
      return '' unless slots.is_a?(Hash)

      slots.keys.map(&:to_s).sort.map do |scope|
        identity = slots[scope] || slots[scope.to_sym]
        next unless identity.is_a?(Hash)

        type = identity['type'] || identity[:type]
        value = identity['value'] || identity[:value]
        "#{scope}=#{finish_signature(model, type, value)}"
      end.compact.join(';')
    rescue StandardError => e
      KitchenCrafter.log_error('finish_slots_signature', e)
      ''
    end

    def finish_signature(model, ftype, fvalue)
      return '' unless ftype.to_s == 'material' && model.respond_to?(:materials)

      material = model.materials[fvalue.to_s]
      return 'missing' unless material

      color = material.respond_to?(:color) ? material.color : nil
      rgba = if color
               [color.red, color.green, color.blue, material_alpha_byte(material)].join(',')
             else
               material_alpha_byte(material).to_s
             end
      texture = material.respond_to?(:texture) ? material.texture : nil
      controls = []
      if material.respond_to?(:get_attribute) && defined?(Builder::ADICT)
        dict = Builder::ADICT
        %w[texture_rotation texture_offset_x texture_offset_y texture_match].each do |key|
          controls << "#{key}=#{material.get_attribute(dict, key)}"
        end
      end
      [material.name.to_s, rgba, (texture ? texture_identity(material) : 'solid'), controls.join(';')].join('|')
    rescue StandardError => e
      KitchenCrafter.log_error('finish_signature', e)
      [ftype, fvalue].join('|')
    end

    def mesh_cache_fetch(key)
      return nil unless @mesh_cache && (entry = @mesh_cache[key])

      @mesh_cache_clock = @mesh_cache_clock.to_i + 1
      entry[:used] = @mesh_cache_clock
      entry[:json]
    end

    def mesh_cache_store(key, mesh_json)
      bytes = mesh_json.to_s.bytesize
      return mesh_json if bytes <= 0 || bytes > MESH_CACHE_MAX_BYTES

      @mesh_cache ||= {}
      @mesh_cache_clock = @mesh_cache_clock.to_i + 1
      @mesh_cache[key] = { json: mesh_json, bytes: bytes, used: @mesh_cache_clock }
      while @mesh_cache.length > MESH_CACHE_MAX_ENTRIES || mesh_cache_bytes > MESH_CACHE_MAX_BYTES
        oldest_key, = @mesh_cache.min_by { |_cache_key, entry| entry[:used] }
        @mesh_cache.delete(oldest_key)
      end
      mesh_json
    end

    def mesh_cache_bytes
      return 0 unless @mesh_cache

      @mesh_cache.values.inject(0) { |total, entry| total + entry[:bytes].to_i }
    end

    # Builder's definition-name counters are Ruby session state, so aborting the
    # SketchUp preview operation cannot roll them back. Keep throwaway names in a
    # separate high-number namespace and restore the real-build counters
    # afterward. The preview counter persists so SketchUp 2026 tombstones are not
    # retried on every refresh.
    def with_preview_definition_names
      real_counters = Builder.instance_variable_get(:@definition_name_counters)
      @preview_definition_name_counters ||= Hash.new(PREVIEW_DEFINITION_NAME_OFFSET)
      Builder.instance_variable_set(:@definition_name_counters,
                                    @preview_definition_name_counters)
      yield
    ensure
      @preview_definition_name_counters =
        Builder.instance_variable_get(:@definition_name_counters)
      Builder.instance_variable_set(:@definition_name_counters, real_counters)
    end

    # `part` is the id of the top-level module the geometry belongs to, or nil
    # for anything the layout root owns directly (the corner worktop, island
    # plinth, or island worktop). It is what lets the viewer pick, highlight and
    # drag one cabinet out of a mesh that is otherwise merged by material.
    # LayoutBuilder names each module instance "<id> <kind>" (e.g. "A2 sink");
    # IslandBuilder stamps the stable `island_module_id` attribute because its
    # display name is intentionally human-readable ("Island Module 1"). Only
    # the OUTERMOST named instance claims a part - nested carcass/door groups
    # inherit it, so a door never becomes a draggable thing of its own.
    def collect(entities, xform, inherited_mat, buckets, edges, soft, part = nil)
      entities.each do |e|
        case e
        when Sketchup::Face
          next if e.hidden?

          mat = e.material || inherited_mat
          # Keep material identity even for untextured finishes. The previous
          # colour-only key merged (for example) similarly coloured paint and
          # metal into one bucket, which made material-aware shading impossible.
          # Face-painted textures carry explicit UVs; inherited group textures
          # retain the viewer's world projection.
          mapped = !!(mat && mat.texture && e.material)
          key = [mat, mapped, part]
          bucket = (buckets[key] ||= { positions: [], normals: [], uvs: (mapped ? [] : nil) })
          # Face#mesh flags: 1 = front UVQ, 4 = smooth vertex normals.
          pm = e.mesh(4 | (mapped ? 1 : 0))
          pm.polygons.each do |poly|
            indices = poly.map(&:abs)
            pts = indices.map { |i|
              pt = pm.point_at(i.abs)
              pt ? pt.transform(xform) : nil
            }
            next if pts.any?(&:nil?)

            # PolygonMesh polygons are already wound consistently with the source face;
            # a negative index only flags the edge starting there as soft/smooth, NOT
            # winding. The old conditional swap flipped normals on every soft-edged
            # triangle (common on rounded fronts), so it is removed.
            pts.each { |pt| bucket[:positions] << pt.x.to_f.round(4) << pt.y.to_f.round(4) << pt.z.to_f.round(4) }
            indices.each do |i|
              n = pm.normal_at(i) || e.normal
              n = n.transform(xform)
              begin
                n.normalize!
              rescue StandardError
                KitchenCrafter.report_rescue('mesh_preview.rb:291')
                n = e.normal
              end
              bucket[:normals] << n.x.to_f.round(5) << n.y.to_f.round(5) << n.z.to_f.round(5)
            end
            if mapped
              indices.each do |i|
                uvq = pm.uv_at(i, true)
                q = uvq && uvq.z.to_f
                q = 1.0 if !q || q.abs < 1.0e-9
                bucket[:uvs] << (uvq ? uvq.x.to_f / q : 0.0).round(6)
                bucket[:uvs] << (uvq ? uvq.y.to_f / q : 0.0).round(6)
              end
            end
          end
        when Sketchup::Edge
          # Model lines for the outline overlay. Hard edges draw always; soft
          # (smoothed) edges — the facets of curved surfaces like J-pull grooves
          # and hinge cups — are sent with their two face normals so the viewer
          # can draw just the SILHOUETTE ones for the current camera.
          next if e.hidden?

          a = e.start.position.transform(xform)
          b = e.end.position.transform(xform)
          if e.soft?
            fs = e.faces
            next unless fs.length == 2

            n1 = fs[0].normal.transform(xform)
            n2 = fs[1].normal.transform(xform)
            begin
              n1.normalize!
              n2.normalize!
            rescue StandardError
              KitchenCrafter.report_rescue('mesh_preview.rb:324')
              next   # degenerate face normal — nothing worth outlining
            end
            if n1.dot(n2) < 0.82   # crease sharper than ~35° reads as a real edge
              hard_edges = (edges[part] ||= [])
              hard_edges << a.x.to_f.round(4) << a.y.to_f.round(4) << a.z.to_f.round(4)
              hard_edges << b.x.to_f.round(4) << b.y.to_f.round(4) << b.z.to_f.round(4)
            else
              soft_edges = (soft[part] ||= [])
              soft_edges << a.x.to_f.round(4) << a.y.to_f.round(4) << a.z.to_f.round(4)
              soft_edges << b.x.to_f.round(4) << b.y.to_f.round(4) << b.z.to_f.round(4)
              soft_edges << n1.x.to_f.round(4) << n1.y.to_f.round(4) << n1.z.to_f.round(4)
              soft_edges << n2.x.to_f.round(4) << n2.y.to_f.round(4) << n2.z.to_f.round(4)
            end
          else
            hard_edges = (edges[part] ||= [])
            hard_edges << a.x.to_f.round(4) << a.y.to_f.round(4) << a.z.to_f.round(4)
            hard_edges << b.x.to_f.round(4) << b.y.to_f.round(4) << b.z.to_f.round(4)
          end
        when Sketchup::Group, Sketchup::ComponentInstance
          next if e.hidden?

          collect(e.definition.entities, xform * e.transformation,
                  e.material || inherited_mat, buckets, edges, soft,
                  part || part_id_of(e))
        end
      end
    end

    # LayoutBuilder names every placed module instance "<id> <kind>", where kind
    # is a single lowercase token (sink, storage, blind_corner...). Requiring
    # EXACTLY one such token is what separates a module from the root's own
    # "<join id> corner worktop": that is two words, carries a join id rather
    # than a module id, and must stay background the viewer cannot drag.
    PART_NAME = /\A([A-Z]+\d+) [a-z][a-z_]*\z/.freeze

    def part_id_of(instance)
      if instance.respond_to?(:get_attribute) && defined?(Builder::ADICT)
        dict = Builder.adict_for(instance)
        module_id = instance.get_attribute(dict, 'layout_module_id', nil)
        return module_id.to_s unless module_id.to_s.empty?
        island_id = instance.get_attribute(dict, 'island_module_id', nil)
        return island_id.to_s unless island_id.to_s.empty?
      end

      name = instance.respond_to?(:name) ? instance.name.to_s : ''
      match = PART_NAME.match(name)
      match && match[1]
    end

    def to_mesh_json(buckets, edges, soft, opts = nil)
      materials = {}
      material_tokens = {}
      textures = {}
      texture_tokens = {}
      groups = buckets.map do |(material, mapped, part), bucket|
        mat_key = material ? material.object_id : :default
        mat_token = material_tokens[mat_key] ||= "m#{material_tokens.length}"
        unless materials[mat_token]
          props = material_properties(material)
          materials[mat_token] = props
        end

        c = material ? material.color : nil
        a = material_alpha_byte(material)
        color = c ? [c.red, c.green, c.blue, a] : DEFAULT_COLOR
        compact = compact_bucket(bucket)
        g = {
          'color' => color,
          'mat' => mat_token,
          'vertices' => compact[:vertices],
          'indices' => compact[:indices],
          'stride' => compact[:stride]
        }
        # The module this geometry belongs to, so the viewer can pick and move
        # one cabinet. Absent = static background owned by the layout root.
        g['part'] = part if part

        t = material && material.texture
        uri = t ? tex_uri_cached(material) : nil
        if t && uri
          identity = texture_identity(material)
          tex_token = texture_tokens[identity] ||= "t#{texture_tokens.length}"
          textures[tex_token] ||= {
            'key' => identity,
            'uri' => uri,
            # One texture tile's real-world dimensions in inches (mesh units).
            'tw' => t.width.to_f,
            'th' => t.height.to_f,
            'iw' => t.image_width.to_i,
            'ih' => t.image_height.to_i
          }
          if material.respond_to?(:get_attribute) && defined?(Builder::ADICT)
            dict = Builder::ADICT
            textures[tex_token]['rotation'] = material.get_attribute(dict, 'texture_rotation', 0).to_f
            textures[tex_token]['offset_x'] = material.get_attribute(dict, 'texture_offset_x', 0).to_f
            textures[tex_token]['offset_y'] = material.get_attribute(dict, 'texture_offset_y', 0).to_f
            textures[tex_token]['match'] = material.get_attribute(dict, 'texture_match', 'independent').to_s
          end
          g['tex'] = tex_token
          g['mapped'] = true if mapped
          # Face-painted front surfaces already carry explicit SketchUp UVs.
          # Inherited texture faces (notably the exposed door edges) need the
          # source image's grain direction so the viewer can project them in
          # the same panel direction instead of turning the grain sideways.
          unless mapped
            direction = if opts.is_a?(Hash)
                          opts.key?(:texture_direction) ?
                            opts[:texture_direction] : opts['texture_direction']
                        end.to_s
            g['panel_texture_direction'] = direction == 'horizontal' ? 'horizontal' : 'vertical'
            raw_panel_direction = if opts.is_a?(Hash)
                                    opts.key?(:panel_direction) ?
                                      opts[:panel_direction] : opts['panel_direction']
                                  end
            g['match_panel_direction'] = opts.nil? ||
                                         legacy_boolean(raw_panel_direction, true)
          end
        end
        g
      end
      # Outlines are grouped by module for the same reason the triangles are: a
      # cabinet the user drags has to take its own edges with it. Anything with
      # no module (the corner worktop) lands in the nil bucket, which serializes
      # as a group with no `part`.
      #
      # soft: 12 floats per edge — a(3), b(3), face normal 1 (3), face normal 2 (3);
      # the viewer draws only the view-dependent silhouette subset each frame.
      JSON.generate(
        'groups' => groups,
        'materials' => materials,
        'textures' => textures,
        'edge_groups' => segment_groups(edges, 6),
        'soft_groups' => segment_groups(soft, 12),
        'parts' => part_index(buckets)
      )
    end

    # [{ 'part' => 'A2'|nil, 'positions' => [...] }, ...]
    def segment_groups(by_part, span)
      result = by_part.map do |part, list|
        entry = { 'positions' => dedupe_segments(list, span) }
        entry['part'] = part if part
        entry
      end
      result.reject { |entry| entry['positions'].empty? }
    end

    def legacy_boolean(value, fallback = false)
      return fallback if value.nil?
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

    # Axis-aligned world bounds per module. The viewer hit-tests against these
    # rather than every triangle, and uses them to work out which run a module
    # sits on and where its neighbours are.
    def part_index(buckets)
      bounds = {}
      buckets.each do |(_material, _mapped, part), bucket|
        next if part.nil?

        box = (bounds[part] ||= [1.0e9, 1.0e9, 1.0e9, -1.0e9, -1.0e9, -1.0e9])
        positions = bucket[:positions]
        index = 0
        while index < positions.length
          3.times do |axis|
            value = positions[index + axis]
            box[axis] = value if value < box[axis]
            box[axis + 3] = value if value > box[axis + 3]
          end
          index += 3
        end
      end

      bounds.map do |part, box|
        { 'id' => part, 'min' => box[0, 3], 'max' => box[3, 3] }
      end
    end

    # Compact an exploded triangle stream into shared interleaved vertices plus
    # indices. This reduces bridge JSON substantially while keeping a simple,
    # backwards-compatible expansion path in the viewer.
    def compact_bucket(bucket)
      positions = bucket[:positions]
      normals = bucket[:normals]
      uvs = bucket[:uvs]
      has_uv = uvs && uvs.length == (positions.length / 3) * 2
      stride = has_uv ? 8 : 6
      vertices = []
      indices = []
      lookup = {}
      (positions.length / 3).times do |i|
        pi = i * 3
        attrs = positions.slice(pi, 3) + normals.slice(pi, 3)
        attrs += uvs.slice(i * 2, 2) if has_uv
        idx = lookup[attrs]
        unless idx
          idx = vertices.length / stride
          lookup[attrs] = idx
          vertices.concat(attrs)
        end
        indices << idx
      end

      # Exact duplicate triangles can arise where nested instances occupy the
      # same definition path. Remove only identical winding/material/UV triples.
      seen = {}
      unique_indices = []
      indices.each_slice(3) do |tri|
        next unless tri.length == 3
        next if seen[tri]

        seen[tri] = true
        unique_indices.concat(tri)
      end
      { vertices: vertices, indices: unique_indices, stride: stride }
    end

    def material_alpha_byte(material)
      return DEFAULT_COLOR[3] unless material

      a = material.respond_to?(:alpha) ? (material.alpha.to_f * 255).round : 255
      a.between?(0, 255) ? a : 255
    end

    # Lightweight semantic material defaults. They deliberately remain generic:
    # custom uploads still render correctly, while known Builder materials gain
    # believable metal/glass/stone responses without external dependencies.
    def material_properties(material)
      name = material ? material.name.to_s : 'Default cabinet surface'
      key = name.downcase
      alpha = material_alpha_byte(material) / 255.0
      props = {
        'name' => name,
        'kind' => 'paint',
        'roughness' => 0.42,
        'metalness' => 0.0,
        'transmission' => 0.0,
        'ior' => 1.5,
        'clearcoat' => 0.08,
        'opacity' => alpha
      }
      case key
      # Door masks and display covers are glossy ceramic-printed glass, not
      # transparent window panes. Test them before the broad /glass/ rule.
      when /black printed glass|display black glass|black ceramic (?:print|glass)|led display glass/
        props.update('kind' => 'coated_glass', 'roughness' => 0.055,
                     'metalness' => 0.04, 'transmission' => 0.015,
                     'clearcoat' => 1.0, 'opacity' => 1.0)
      when /window glass|turntable glass|smoked viewing glass/
        props.update('kind' => 'glass', 'roughness' => 0.075, 'transmission' => 0.84,
                     'clearcoat' => 1.0, 'opacity' => alpha)
      when /glass/
        props.update('kind' => 'glass', 'roughness' => 0.08, 'transmission' => 0.92,
                     'clearcoat' => 1.0, 'opacity' => alpha)
      when /chrome/
        props.update('kind' => 'metal', 'roughness' => 0.08, 'metalness' => 1.0,
                     'clearcoat' => 0.35)
      when /galvanized chassis/
        props.update('kind' => 'metal', 'roughness' => 0.48, 'metalness' => 0.86,
                     'clearcoat' => 0.05)
      when /handle|hinge|nickel|stainless|metal base|machined knob|knob face/
        props.update('kind' => 'metal', 'roughness' => 0.25, 'metalness' => 0.92,
                     'clearcoat' => 0.22)
      when /display digits|led readout|warm interior light|warm perforated screen|thermostat indicator/
        props.update('kind' => 'display', 'roughness' => 0.16,
                     'metalness' => 0.0, 'clearcoat' => 0.35)
      when /door seal/
        props.update('kind' => 'rubber', 'roughness' => 0.86,
                     'metalness' => 0.0, 'clearcoat' => 0.0)
      when /control markings|vent shadow|perforated screen/
        props.update('kind' => 'matte_detail', 'roughness' => 0.78,
                     'metalness' => 0.0, 'clearcoat' => 0.0)
      when /enamel cavity|enamelled turntable/
        props.update('kind' => 'enamel', 'roughness' => 0.31,
                     'metalness' => 0.0, 'clearcoat' => 0.24)
      when /knob shadow ring/
        props.update('kind' => 'metal', 'roughness' => 0.38,
                     'metalness' => 0.9, 'clearcoat' => 0.1)
      when /marble|stone|countertop/
        props.update('kind' => 'stone', 'roughness' => 0.28, 'clearcoat' => 0.18)
      when /ceramic/
        props.update('kind' => 'ceramic', 'roughness' => 0.18, 'clearcoat' => 0.5)
      when /composite/
        props.update('kind' => 'composite', 'roughness' => 0.62, 'clearcoat' => 0.02)
      when /oak|veneer|wood/
        props.update('kind' => 'wood', 'roughness' => 0.48, 'clearcoat' => 0.12)
      when /appliance/
        props.update('kind' => 'appliance', 'roughness' => 0.16, 'metalness' => 0.52,
                     'clearcoat' => 0.65)
      when /carcass|frame/
        props.update('kind' => 'melamine', 'roughness' => 0.5, 'clearcoat' => 0.06)
      end
      if material && material.texture
        props['kind'] = 'textured' if props['kind'] == 'paint'
        props['roughness'] = 0.46 if props['kind'] == 'textured'
        # SketchUp materialType 2 is a colorized texture; ordinary textured
        # materials must remain white-tinted in the shader.
        props['colorized'] = material.respond_to?(:materialType) && material.materialType.to_i == 2
      end
      if material && material.respond_to?(:get_attribute) && defined?(Builder::ADICT)
        dict = Builder::ADICT
        %w[texture_rotation texture_offset_x texture_offset_y texture_match map_tw map_th].each do |control_key|
          control_value = material.get_attribute(dict, control_key)
          props[control_key] = control_value unless control_value.nil?
        end
      end
      props
    end

    # Store physical texture tile dimensions on the throwaway preview material,
    # including solid colours that have no SketchUp texture and therefore bypass
    # Main.apply_texture_controls.
    def apply_preview_material_properties(material, opts)
      return unless material && opts && material.respond_to?(:set_attribute) && defined?(Builder::ADICT)

      dict = Builder::ADICT
      width_mm = opts[:texture_width].to_f
      height_mm = opts[:texture_height].to_f
      material.set_attribute(dict, 'map_tw', width_mm / 25.4) if width_mm > 0
      material.set_attribute(dict, 'map_th', height_mm / 25.4) if height_mm > 0
    rescue StandardError => e
      puts "[Kitchen Crafter] preview material properties skipped: #{e.message}"
    end

    def texture_identity(mat)
      t = mat.texture
      src = t.filename.to_s
      owned_src = if defined?(Main) && Main.respond_to?(:trusted_texture_source_path)
                    Main.trusted_texture_source_path(src)
                  end
      stamp = if owned_src
                "#{File.size(owned_src)}:#{File.mtime(owned_src).to_i}"
              else
                'embedded'
              end
      # Do not put a model-supplied external filename into the cache key. Apart
      # from leaking a local path to diagnostics, it would make later code
      # tempting to treat that value as a readable asset. Object identity is
      # sufficient for the unavailable/embedded case during this preview.
      source_key = owned_src || "#{src.empty? ? 'embedded' : 'untrusted'}:#{mat.object_id}:#{t.object_id}"
      [mat.name, source_key, t.image_width, t.image_height, t.width.to_f.round(5),
       t.height.to_f.round(5), stamp].join('|')
    rescue StandardError => e
      KitchenCrafter.log_error('texture_identity', e)
      [mat.name, "texture:#{t.object_id}", t.image_width, t.image_height].join('|')
    end

    def dedupe_segments(values, stride)
      return values unless values && values.length >= stride

      seen = {}
      out = []
      values.each_slice(stride) do |segment|
        next unless segment.length == stride

        # Endpoint order is irrelevant. For soft edges retain the associated
        # normals in the key, merely sorting the two face normals.
        a = segment.slice(0, 3)
        b = segment.slice(3, 3)
        ends = [a, b].sort
        key = ends.flatten
        if stride == 12
          key += [segment.slice(6, 3), segment.slice(9, 3)].sort.flatten
        end
        next if seen[key]

        seen[key] = true
        out.concat(segment)
      end
      out
    end

    # Base64-encoding a texture on every debounced preview refresh would be
    # wasteful — cache by material name + texture identity.
    def tex_uri_cached(mat)
      t = mat.texture
      return nil unless t

      @tex_cache ||= {}
      key = texture_identity(mat)
      return @tex_cache[key] if @tex_cache.key?(key)

      @tex_cache.clear if @tex_cache.size > 8
      @tex_cache[key] = Main.material_texture_data_uri(mat)
    end
  end
end

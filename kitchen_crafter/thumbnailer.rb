# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter — SketchUp Extension.

require 'sketchup'
require 'fileutils'

module KitchenCrafter
  # Optional thumbnail generator. Builds each preset parametrically into a
  # temporary instance, frames it with a clean iso camera, writes generated
  # per-style images into KitchenCrafterData, then aborts the operation so the
  # user's model is untouched. Run from Extensions > Kitchen Crafter: Generate
  # Card Images.
  module Thumbs
    SIZE = 512

    # --- The studio look, in one place ---------------------------------------
    # These values reproduce the flat, pale catalogue look of the original
    # shipped art. Two settings do almost all of the work; see STUDIO_SHADOW.
    #
    # Key names are the ones SketchUp actually exposes. 'DrawProfiles' and
    # 'ProfileWidth' are NOT rendering options — the pair is DrawSilhouettes /
    # SilhouetteWidth, and the old names were being rejected with ArgumentError
    # on every run, so the outline weight silently never applied.
    STUDIO_RENDER = {
      'Texture' => true,
      'EdgeDisplayMode' => 1,
      'BackgroundColor' => Sketchup::Color.new(246, 244, 239),
      'ForegroundColor' => Sketchup::Color.new(55, 61, 69),
      'DrawGround' => false, 'DrawHorizon' => false, 'DrawSky' => false,
      'DrawHidden' => false, 'DrawBackEdges' => false,
      'DrawSilhouettes' => true, 'SilhouetteWidth' => 1,
      'DisplayDims' => false, 'DisplayText' => false,
      'DisplaySectionPlanes' => false, 'DisplaySketchAxes' => false
    }.freeze

    # The whole reason the newer renders looked harsh next to the shipped ones.
    #
    #   UseSunForAllShading = true lights faces from the sun instead of the
    #   camera, so the sun-facing side clips to pure white (255) while the front
    #   falls to mid grey (126) — a 129-level spread. The original art, which
    #   set no shading options at all, spans only 175..226. Turning sun shading
    #   off restores that soft, even, catalogue-flat look; turning cast shadows
    #   off stops the J-pull grooves and plinth reveals filling in with black.
    #
    # Light/Dark are inert while UseSunForAllShading is false, but are kept at
    # low-contrast values so flipping that one flag back to true gives a
    # softened version of the dramatic look rather than the clipped one.
    STUDIO_SHADOW = {
      'DisplayShadows' => false,
      'UseSunForAllShading' => false,
      'Light' => 80,
      'Dark' => 45,
      'ShadowTime' => Time.local(2026, 6, 21, 10, 30, 0)
    }.freeze

    # Parallel projection, matching the shipped art: verticals stay vertical and
    # every cabinet reads at the same angle regardless of size. Perspective with
    # a 35 degree FOV made small cards visibly diverge from large ones.
    CAM_DIRECTION   = [1.0, -1.0, 0.6].freeze
    CAM_PERSPECTIVE = false
    CAM_FOV         = 35.0   # only consulted when CAM_PERSPECTIVE is true
    CAM_DISTANCE    = 1.8    # multiples of the bounding-box diagonal
    CAM_ZOOM        = 0.8    # <1 leaves margin around the cabinet

    # Derived so the capture/restore pair can never drift from what gets applied
    # — a key that is set but not captured is a setting left changed in the
    # user's model after a render run.
    RENDER_KEYS = STUDIO_RENDER.keys.freeze
    SHADOW_KEYS = STUDIO_SHADOW.keys.freeze

    # NOTE: there is deliberately no single "catalog style" any more. Built-ins
    # are rendered in EVERY style (see generate_all) and read_catalog ships the
    # real per-style inventory, so the renderer and the panel can no longer
    # disagree about which style the stored art depicts.

    def self.capture_options(options, keys)
      keys.each_with_object({}) do |key, saved|
        begin
          saved[key] = options[key]
        rescue StandardError
          KitchenCrafter.report_rescue('thumbnailer.rb:81')
          # An option this SketchUp build does not expose simply is not captured,
          # so restore_options will not try to put it back either.
          nil
        end
      end
    end

    # Same rescue-modifier trap as apply_studio_options, with an extra one:
    # `options[key] = value unless value.nil? rescue nil` parses as
    # `options[key] = value unless (value.nil? rescue nil)` — the guard applied
    # to the CONDITION, leaving the assignment bare.
    def self.restore_options(options, saved)
      return unless options && saved

      saved.each do |key, value|
        next if value.nil?

        begin
          options[key] = value
        rescue StandardError => e
          puts "[Kitchen Crafter] could not restore option #{key}: #{e.message}"
        end
      end
    end

    # Thumbnail rendering temporarily hides top-level model entities. The
    # operation normally rolls those flags back, but a renderer exception or a
    # host shutdown can interrupt that rollback. Keep an explicit snapshot so a
    # catalogue run can never leave the user's model hidden.
    def self.capture_visibility(model)
      return {} unless model && model.respond_to?(:entities)

      model.entities.to_a.each_with_object({}) do |entity, saved| # rubocop:disable SketchupSuggestions/ModelEntities -- the temporary thumbnail scene uses the whole model
        next unless entity.respond_to?(:hidden?) && entity.respond_to?(:hidden=)
        saved[entity] = entity.hidden?
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] visibility snapshot failed: #{e.message}"
      {}
    end

    def self.restore_visibility(snapshot)
      snapshot.to_a.each do |entity, hidden|
        next if entity.respond_to?(:valid?) && !entity.valid?
        entity.hidden = hidden if entity.respond_to?(:hidden=)
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] visibility restore failed: #{e.message}"
    end

    def self.apply_studio_options(model)
      # `options[key] = value rescue nil` does NOT protect this: Ruby parses it
      # as `options[key] = (value rescue nil)`, so the rescue guards the VALUE
      # and the []= call is left bare. A SketchUp version that rejects one key
      # then threw ArgumentError straight out of the generator — which is why
      # "Generate Card Images" silently produced nothing at all.
      set_option(model.rendering_options, STUDIO_RENDER, 'rendering')
      set_option(model.shadow_info, STUDIO_SHADOW, 'shadow')
    end

    # Apply each key independently so one unsupported option cannot abort the
    # rest — and say which key was refused instead of failing mutely.
    def self.set_option(target, values, label)
      return unless target

      values.each do |key, value|
        begin
          target[key] = value
        rescue StandardError => e
          log_line("skipped #{label} option #{key}: #{e.class}: #{e.message}")
          puts "[Kitchen Crafter] #{label} option #{key} not applied: #{e.message}"
        end
      end
    end

    # --- Live progress --------------------------------------------------------
    # The render loop blocks SketchUp's main thread for the whole run (a few
    # minutes at ~200 items), so the only sign of life used to be the status bar
    # — which is easy to miss and gone the moment the panel has focus. These push
    # the same counter into the panel as a real bar.
    #
    # Every call is fully guarded: progress reporting must never be able to take
    # down a render run that is otherwise working.
    def self.report_progress(done, total, label)
      Sketchup.status_text = "Kitchen Crafter: rendering #{done}/#{total} - #{label}"
      dlg = Main.dialog
      return unless dlg

      dlg.execute_script(
        "window.CM && CM.thumbProgress && CM.thumbProgress(#{done.to_i}, #{total.to_i}, " \
        "#{label.to_s.to_json});"
      )
    rescue StandardError => e
      puts "[Kitchen Crafter] progress update skipped: #{e.message}"
    end

    # ok/bad/skipped so the panel can close the bar with a real summary rather
    # than just vanishing.
    def self.report_progress_done(ok, bad, skipped)
      dlg = Main.dialog
      return unless dlg

      dlg.execute_script(
        "window.CM && CM.thumbProgressEnd && CM.thumbProgressEnd(#{ok.to_i}, #{bad.to_i}, #{skipped.to_i});"
      )
    rescue StandardError => e
      puts "[Kitchen Crafter] progress close skipped: #{e.message}"
    end

    def self.valid_thumbnail?(path)
      Main.usable_thumbnail_file?(path)
    rescue StandardError
      KitchenCrafter.report_rescue('thumbnailer.rb:168')
      false
    end

    # Write to a sibling temporary file and replace the catalog image only
    # after validation. The opaque retry covers GPU/driver combinations that
    # cannot export antialiased transparency; if both attempts fail the catalog
    # keeps its built-in CSS silhouette rather than showing a broken-image icon.
    def self.write_thumbnail(view, output)
      temp = output.sub(/\.png\z/i, '.rendering.png')
      File.delete(temp) if File.exist?(temp)
      attempts = [
        { antialias: true, transparent: true },
        { antialias: true, transparent: false }
      ]
      success = attempts.any? do |attempt|
        begin
          File.delete(temp) if File.exist?(temp)
          begin
            view.refresh
          rescue StandardError => refresh_error
            puts "[Kitchen Crafter] thumbnail view refresh failed: #{refresh_error.message}"
          end
          ok = write_view_image(
            view, temp, SIZE, SIZE, attempt[:antialias], attempt[:transparent]
          )
          ok && valid_thumbnail?(temp)
        rescue StandardError => e
          puts "[Kitchen Crafter] thumbnail render attempt failed: #{e.message}"
          false
        end
      end
      return false unless success

      FileUtils.mv(temp, output, :force => true)
      valid_thumbnail?(output)
    ensure
      File.delete(temp) if temp && File.exist?(temp)
    end

    # SketchUp 2017 exposes the positional View#write_image signature. Newer
    # versions also accept an options hash, but using that form unconditionally
    # makes card rendering fail on the oldest supported host.
    def self.write_view_image(view, filename, width, height, antialias, transparent,
                              compression = nil)
      begin
        return view.write_image(filename, width, height, antialias, transparent)
      rescue ArgumentError, TypeError
        KitchenCrafter.report_rescue('thumbnailer.rb:243')
        options = {
          :filename => filename, :width => width, :height => height,
          :antialias => antialias, :transparent => transparent
        }
        options[:compression] = compression unless compression.nil?
        view.write_image(options)
      end
    end

    # Per-run log beside the generated images. Render failures previously went
    # only to the Ruby Console, which almost nobody has open — so a run that
    # produced nothing was indistinguishable from a menu item that did nothing.
    def self.log_path
      File.join(Main::GENERATED_THUMBS_DIR, 'generation.log')
    end

    def self.log_reset(header)
      FileUtils.mkdir_p(Main::GENERATED_THUMBS_DIR)
      File.open(log_path, 'w') { |f| f.puts(header) }
    rescue StandardError => e
      puts "[Kitchen Crafter] could not start the generation log: #{e.message}"
    end

    def self.log_line(text)
      File.open(log_path, 'a') { |f| f.puts(text) }
    rescue StandardError
      # The log is diagnostics, never a reason to abort a render run. The
      # console line below keeps the information reachable either way.
      puts "[Kitchen Crafter] #{text}"
    end

    # True when the package already ships usable art for this preset+style, so
    # "Missing Only" can leave it alone.
    def self.already_shipped?(item)
      return false if item[:user]

      valid_thumbnail?(Main.builtin_thumbnail_path(item[:key], item[:style])) ||
        (item[:style].to_s == Main.default_thumb_style &&
         valid_thumbnail?(Main.legacy_builtin_thumbnail_path(item[:key])))
    rescue StandardError => e
      puts "[Kitchen Crafter] shipped-image check failed for #{item[:key]}: #{e.message}"
      false
    end

    # Thumbnail renders use the same saved finish slots as a normal build. The
    # active finish is assigned by the selected scope; all configured slots are
    # then layered over the new geometry before it is framed and captured.
    def self.build_with_finishes(model, spec, style, ftype, fvalue, opts = {})
      build_opts = (opts || {}).dup
      build_opts[:ftype] = ftype.to_s
      build_opts[:fvalue] = fvalue.to_s

      active_finish = Main.resolve_finish(model, ftype, fvalue)
      if active_finish && Main.respond_to?(:apply_texture_controls)
        active_finish = Main.apply_texture_controls(active_finish, build_opts) || active_finish
      end
      scope = build_opts[:finish_scope] || build_opts[:mat_mode]
      front_finish = if Main.finish_scope_affects_fronts?(scope)
                       active_finish
                     else
                       Main.front_material_for(model, ftype, fvalue, build_opts)
                     end

      definition = Builder.build(model, spec, style, front_finish, build_opts)
      return nil unless definition

      Main.apply_configured_finish_slots(definition, model, build_opts, active_finish)
      Builder.tag_opencutlist_materials(definition)
      definition
    end

    def self.generate_all(only_missing = false)
      # The log is opened FIRST, before anything that can fail. Setup used to sit
      # outside the begin/rescue below, so a failure there escaped the method
      # entirely — no images, no dialog, no log, nothing. From the menu it looked
      # exactly like the command had done nothing at all.
      log_reset("Kitchen Crafter card images — only_missing=#{only_missing}")

      model = view = nil
      saved_camera = ropts = shadow = saved_render = saved_shadow = nil
      visibility_snapshot = {}
      ok = bad = skipped = 0
      missing = []
      first_error = nil

      begin
      model = Sketchup.active_model
      raise 'no active model' unless model

      view = model.active_view
      raise 'no active view' unless view
      visibility_snapshot = capture_visibility(model)

      log_line("target: #{Main::GENERATED_THUMBS_DIR}")
      log_line("styles: #{Main::STYLES.map { |s| s[:key] }.join(', ')}")

      # Generated art goes beside the user's presets, never into the signed
      # extension folder (which is read-only in spirit and replaced on update).
      FileUtils.mkdir_p(Main::GENERATED_THUMBS_DIR)
      FileUtils.mkdir_p(Main::USER_THUMBS_DIR)
      log_line('step: output folders ready')

      saved_camera = view.camera.clone rescue KitchenCrafter.swallow('thumbnailer.rb:camera_clone', view.camera)
      ropts = model.rendering_options
      shadow = model.shadow_info
      saved_render = capture_options(ropts, RENDER_KEYS)
      saved_shadow = capture_options(shadow, SHADOW_KEYS)
      log_line('step: render options captured')
      apply_studio_options(model)
      log_line('step: studio options applied')
      # Built-in presets + user-saved custom presets, so custom cards get real
      # thumbnails too. Each item: key, spec (builder-ready), style, opts.
      # EVERY built-in in EVERY style. A card places in whatever style the panel
      # has selected, so a single-style set left the grid falling back to SVG
      # silhouettes the moment the user switched style.
      items = []
      Main::STYLES.each do |style_entry|
        style_key = style_entry[:key].to_s
        Main::PRESETS.each do |p|
          items << { key: p[:key], spec: p, style: style_key, opts: {},
                     user: false, ftype: 'asis', fvalue: '' }
        end
      end
      Main.user_presets.each do |up|
        # begin/end (not a bare block rescue) — SketchUp 2017's Ruby 2.2 can't
        # parse rescue directly inside a do...end block.
        begin
          spec, u_style, ft, fv, opts = Main.user_preset_build_args(up)
          items << { key: up['key'], spec: spec, style: u_style || Main::STYLES.first[:key], opts: opts || {}, user: true, ftype: ft, fvalue: fv }
        rescue StandardError => e
          puts "[Kitchen Crafter] Thumbnail: skipping bad user preset #{up['key']}: #{e.message}"
        end
      end
      total = items.size
      log_line("step: #{total} items queued")
      report_progress(0, total, 'starting…')

      items.each_with_index do |item, i|
        out = if item[:user]
                Main.user_thumbnail_path(item[:key])
              else
                Main.generated_thumbnail_path(item[:key], item[:style])
              end
        label = item[:user] ? item[:key] : "#{item[:key]} (#{item[:style]})"
        # Reported BEFORE the render, so the bar names the item currently being
        # worked on rather than the one that just finished. Skipped items still
        # advance the counter — otherwise a "Missing Only" run looks stalled.
        report_progress(i + 1, total, label)

        # "Missing Only" means missing FROM THE CATALOG, not just from the
        # generated folder — a style the package already ships doesn't need
        # re-rendering.
        if only_missing && (valid_thumbnail?(out) || already_shipped?(item))
          skipped += 1
          next
        end

        begin
          operation_open = false
          model.start_operation('Cabinet Thumbnail', true)
          operation_open = true
          model.entities.to_a.each { |e| e.hidden = true if e.respond_to?(:hidden=) && !e.hidden? } # rubocop:disable SketchupSuggestions/ModelEntities -- the temporary thumbnail scene uses the whole model

          defn = build_with_finishes(
            model, item[:spec], item[:style], item[:ftype], item[:fvalue], item[:opts]
          )
          raise 'build returned nil' unless defn

          instance = model.entities.add_instance(defn, Geom::Transformation.new) # rubocop:disable SketchupSuggestions/ModelEntities -- the temporary thumbnail scene uses the whole model

          frame_instance(view, instance)
          raise 'image writer returned no valid PNG' unless write_thumbnail(view, out)

          restore_visibility(visibility_snapshot)
          model.abort_operation
          operation_open = false
          ok += 1
        rescue StandardError => e
          if operation_open && model
            restore_visibility(visibility_snapshot)
            model.abort_operation rescue KitchenCrafter.swallow('thumbnailer.rb:341')
          else
            restore_visibility(visibility_snapshot)
          end
          puts "[Kitchen Crafter] Thumbnail failed for #{item[:key]}: #{e.message}"
          first_error ||= "#{label}: #{e.class}: #{e.message}"
          log_line("FAIL #{label} -> #{out}")
          log_line("     #{e.class}: #{e.message}")
          log_line("     #{Array(e.backtrace).first(4).join("\n     ")}") unless Array(e.backtrace).empty?
          bad += 1
          missing << label
        end
      end
      log_line("\ncreated=#{ok} skipped=#{skipped} failed=#{bad}")
      report_progress_done(ok, bad, skipped)

      # Push the new images into the open panel. A failure here means the user
      # sees no change and concludes "generate doesn't work", so say so.
      begin
        Main.refresh_catalog
      rescue StandardError => e
        puts "[Kitchen Crafter] catalog refresh after generate failed: #{e.message}"
        UI.messagebox("Card images were written, but the panel could not be refreshed:\n" \
                      "#{e.message}\n\nClose and reopen the Kitchen Crafter window.")
      end
      styles = Main::STYLES.map { |s| s[:key] }.join(', ')
      # When nothing rendered, the ONLY useful thing is the reason — show it
      # here rather than making the user find the Ruby Console.
      reason = first_error ? "\nFirst failure:\n#{first_error}\n\nFull log:\n#{log_path}\n" : ''
      UI.messagebox(
        "Card images generated (styles: #{styles}).\n\nCreated: #{ok}\nSkipped (already present): #{skipped}\n" \
        "Failed: #{bad}\n#{reason}" \
        "#{missing.empty? ? '' : "Still using the SVG fallback: #{missing.first(8).join(', ')}#{missing.size > 8 ? '…' : ''}\n"}" \
        "Saved to:\n#{Main::GENERATED_THUMBS_DIR}"
      )
      rescue StandardError => e
        # Without this the whole run could die into the Ruby Console — which
        # nobody has open — and the menu item looked like it simply did nothing.
        puts "[Kitchen Crafter] card image generation failed: #{e.message}\n#{Array(e.backtrace).first(6).join("\n")}"
        log_line("ABORTED: #{e.class}: #{e.message}")
        log_line("     #{Array(e.backtrace).first(6).join("\n     ")}") unless Array(e.backtrace).empty?
        UI.messagebox("Card image generation failed:\n\n#{e.class}: #{e.message}\n\n" \
                      "Log:\n#{log_path}")
      ensure
        # Every restore is individually guarded: setup may have failed before
        # these were ever captured.
        (view.camera = saved_camera) rescue KitchenCrafter.swallow('thumbnailer.rb:384')
        restore_options(ropts, saved_render || {}) rescue KitchenCrafter.swallow('thumbnailer.rb:385')
        restore_options(shadow, saved_shadow || {}) rescue KitchenCrafter.swallow('thumbnailer.rb:386')
        restore_visibility(visibility_snapshot)
        view.invalidate rescue KitchenCrafter.swallow('thumbnailer.rb:387')
        (Sketchup.status_text = '') rescue KitchenCrafter.swallow('thumbnailer.rb:388')
      end
    end

    # Generate a single thumbnail for a user-saved preset.
    # spec must be a hash with symbol keys matching the PRESETS format.
    def self.generate_one(key, spec, style = nil, ftype = 'asis', fvalue = '', opts = {})
      operation_open = false
      model = Sketchup.active_model
      raise 'no active model' unless model

      view = model.active_view
      raise 'no active view' unless view
      visibility_snapshot = capture_visibility(model)
      FileUtils.mkdir_p(Main::USER_THUMBS_DIR)
      out = Main.user_thumbnail_path(key)

      saved_camera = view.camera.clone rescue KitchenCrafter.swallow('thumbnailer.rb:camera_clone', view.camera)
      ropts = model.rendering_options
      shadow = model.shadow_info
      saved_render = capture_options(ropts, RENDER_KEYS)
      saved_shadow = capture_options(shadow, SHADOW_KEYS)
      apply_studio_options(model)

      model.start_operation('Cabinet Thumbnail', true)
      operation_open = true
      model.entities.to_a.each { |e| e.hidden = true if e.respond_to?(:hidden=) && !e.hidden? } # rubocop:disable SketchupSuggestions/ModelEntities -- the temporary thumbnail scene uses the whole model

      defn = build_with_finishes(
        model, spec, style || Main::STYLES.first[:key], ftype, fvalue, opts || {}
      )
      raise 'build returned nil' unless defn

      instance = model.entities.add_instance(defn, Geom::Transformation.new) # rubocop:disable SketchupSuggestions/ModelEntities -- the temporary thumbnail scene uses the whole model

      frame_instance(view, instance)
      raise 'image writer returned no valid PNG' unless write_thumbnail(view, out)
      restore_visibility(visibility_snapshot)
      model.abort_operation
      operation_open = false
      out
    rescue StandardError => e
      if operation_open && model
        restore_visibility(visibility_snapshot)
        model.abort_operation rescue KitchenCrafter.swallow('thumbnailer.rb:421')
      else
        restore_visibility(visibility_snapshot)
      end
      puts "[Kitchen Crafter] Thumbnail failed for #{key}: #{e.message}"
    ensure
      (view.camera = saved_camera) rescue KitchenCrafter.swallow('thumbnailer.rb:424')
      restore_options(ropts, saved_render || {}) rescue KitchenCrafter.swallow('thumbnailer.rb:425')
      restore_options(shadow, saved_shadow || {}) rescue KitchenCrafter.swallow('thumbnailer.rb:426')
      restore_visibility(visibility_snapshot)
      view.invalidate rescue KitchenCrafter.swallow('thumbnailer.rb:427')
    end

    def self.frame_instance(view, instance)
      bb     = instance.bounds
      center = bb.center
      dir    = Geom::Vector3d.new(*CAM_DIRECTION)
      dir.normalize!
      diag   = bb.diagonal
      diag   = 1000.0 if diag <= 0
      eye    = center.offset(dir, diag * CAM_DISTANCE)

      cam = Sketchup::Camera.new(eye, center, Z_AXIS)
      cam.perspective = CAM_PERSPECTIVE
      # fov= raises on a parallel-projection camera, so only touch it when the
      # camera is actually perspective.
      (cam.fov = CAM_FOV) rescue KitchenCrafter.swallow('thumbnailer.rb:443') if CAM_PERSPECTIVE
      view.camera = cam
      if CAM_PERSPECTIVE
        view.zoom(instance)
        view.zoom(CAM_ZOOM)
      elsif cam.respond_to?(:height=)
        cam.height = diag / CAM_ZOOM
        view.camera = cam
      else
        view.zoom(instance)
        view.zoom(CAM_ZOOM)
      end
    end
  end
end

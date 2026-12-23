# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

require 'json'

# No sibling `require` here on purpose. A signed release ships these files as
# encrypted .rbe, which plain `require` cannot load - only `Sketchup.require`
# resolves them. Load order is owned by main.rb, exactly as every other module
# in this extension does it; tests require their dependencies explicitly.

module KitchenCrafter
  # Builds a managed Auto Layout assembly from an authoritative recipe v2.
  # Milestone 1 of AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md.
  #
  # The contract this module exists to honour, from map section 10.2:
  #
  #   "LayoutBuilder.build and rebuild consume the normalized module and join
  #    records and their resolved build payloads verbatim. They must never call
  #    Planner.generate."
  #
  # Auto v1's defect was exactly that - `build` re-ran `generate` from four
  # scalars and discarded the module array it was handed, so editing a lineup
  # did nothing and the seed was the only handle. `LayoutPlanner` is deliberately
  # not referenced anywhere below.
  #
  # There is also no out-of-band style, front_override, or opts argument. Every
  # build input comes from the recipe, which is what makes a rebuild reproduce
  # the same kitchen.
  module LayoutBuilder
    module_function

    C = LayoutContract

    ADICT_ROLE = 'auto_layout_role'.freeze
    RECIPE_ATTRIBUTE = 'auto_layout_recipe'.freeze
    SCHEMA_ATTRIBUTE = 'auto_layout_recipe_schema'.freeze
    VERSION_ATTRIBUTE = 'auto_layout_recipe_version'.freeze
    MODULE_ID_ATTRIBUTE = 'layout_module_id'.freeze
    MODULE_RUN_ATTRIBUTE = 'layout_module_run_id'.freeze
    MODULE_LEVEL_ATTRIBUTE = 'layout_module_level'.freeze
    # A composed island is an assembly child, not an Auto cabinet module. The
    # marker keeps exporters and selection tools from stopping at the Island
    # root; its own nested module instances remain the manufacturable parts.
    COMPOSED_ISLAND_ROLE = 'island'.freeze

    NESTED_ROLES = %w[root module island].freeze
    INSTANCE_METADATA_KEYS = %w[note_url note_text note_category swing_override].freeze
    INSTANCE_STATE_PROPERTIES = [
      [:name, :name=], [:layer, :layer=], [:material, :material=],
      [:hidden?, :hidden=],
      [:casts_shadows?, :casts_shadows=],
      [:receives_shadows?, :receives_shadows=]
    ].freeze

    # =========================================================================
    # Build
    # =========================================================================

    # Returns the managed root definition, or nil when the build failed and was
    # rolled back.
    #
    # `materials` is the *realization* of finish decisions the recipe already
    # records by ID - a resolved `Sketchup::Material` cannot live in JSON. It is
    # not a second authority: it may not change any dimension, front, or module,
    # and a rebuild resolves it from the same recipe. Accepted key: :front.
    def build(model, recipe, materials = nil)
      # Initialised before anything that can raise, so the rescue below always
      # has real values to clean up with - parsing a bad recipe raises first.
      root = nil
      created = []
      @last_build_error = nil

      incoming = defined?(KitchenSets) ? KitchenSets.align_upper_depths(recipe) : recipe
      normalized = LayoutRecipe.parse(incoming)
      root = Builder.add_definition(model, normalized['name'])
      populate(model, root, normalized, created, materials)
      build_corner_surfaces(model, root, normalized, created)
      build_peninsula_details(model, root, normalized, materials)
      stamp(root, normalized)
      Builder.tag_opencutlist_materials(root)
      root
    rescue StandardError => e
      # Keep the real reason. The caller only receives nil, so the preview
      # pane would otherwise report a generic "no preview definition" that
      # tells the user nothing about WHY their layout could not be built.
      @last_build_error = "#{e.class}: #{e.message}"
      puts "[Kitchen Crafter] auto layout build failed: #{e.message}\n" \
           "#{e.backtrace ? e.backtrace.first(6).join("\n") : ''}"
      cleanup(model, root, created)
      nil
    end

    # Why the most recent build returned nil, or nil when it succeeded.
    def last_build_error
      @last_build_error
    end

    def populate(model, root, recipe, created, materials = nil)
      modules = index_modules(recipe)
      dims = recipe['build_settings']['resolved_dimensions']
      style = recipe['build_settings']['style_id'].to_s

      recipe['runs'].each do |run|
        if run['kind'] == 'island'
          populate_island(model, root, recipe, run, style, materials, created)
          next
        end
        populate_base(model, root, recipe, run, modules, dims, style, materials, created)
        populate_wall(model, root, recipe, run, modules, dims, style, materials, created)
      end
    end

    # Auto owns the placement transform while IslandBuilder owns the complete
    # nested island assembly. Keeping this dispatch here means an exact Auto
    # recipe containing an island is realised instead of falling through to
    # the base-band walker, which has no levels to read on a composed island.
    def populate_island(model, root, recipe, run, style, materials, created)
      unless defined?(IslandBuilder) && IslandBuilder.respond_to?(:build)
        raise 'IslandBuilder is unavailable for a composed island run.'
      end

      front = if materials.is_a?(Hash)
                materials[:front] || materials['front']
              end
      options = recipe_builder_options(recipe)
      child = IslandBuilder.build(
        model, run['embedded_recipe'], style, front, options
      )
      raise "Could not build island run #{run['id']}." unless child

      created << child
      instance = root.entities.add_instance(child, island_transform(run))
      raise "Could not place island run #{run['id']}." unless instance

      if instance.respond_to?(:set_attribute)
        instance.set_attribute(Builder::ADICT, ADICT_ROLE, COMPOSED_ISLAND_ROLE)
        instance.set_attribute(Builder::ADICT, 'layout_island_run_id', run['id'].to_s)
      end
      instance.name = "#{run['id']} island" if instance.respond_to?(:name=)
      instance
    end

    def populate_base(model, root, recipe, run, modules, dims, style, materials, created)
      cursor = takeoff_at_start(recipe, run, 'base')
      seamless = seamless_worktop?(recipe)
      positioned_entries = []
      openings = Array((recipe['room_input'] || {})['openings']).select do |opening|
        opening['status'] == 'user_confirmed' &&
          opening['run_id'] == (run['source_run_id'] || run['id']) &&
          LayoutOpenings.blocks_base_band?(LayoutOpenings.classify(opening, dims, nil))
      end
      levels = run['levels']
      base = levels.is_a?(Hash) ? levels['base'] : nil
      raise ArgumentError, "Run #{run['id']} is missing a base level." unless base.is_a?(Hash)

      module_ids = base['module_ids_start_to_end']
      unless module_ids.is_a?(Array)
        raise ArgumentError, "Run #{run['id']} base module ids must be an array."
      end
      entries = module_ids.map do |module_id|
        entry = modules[module_id] || modules[module_id.to_s]
        raise ArgumentError,
              "Run #{run['id']} references missing base module #{module_id.inspect}." if entry.nil?

        entry
      end

      entries.each do |entry|
        # Positions come only from the authoritative recipe. A product clearance
        # must be represented by an explicit module interval during planning;
        # silently inserting space here makes realized geometry overrun the run
        # and diverge from the Configurator preview. Cabinets moved by hand are
        # no exception: their order is adopted into the recipe before a
        # rebuild (live_ordered_recipe), so cabinets and worktop share it.
        blocked_gap = open_gap?(entry) && openings.any? do |opening|
          cursor < opening['end_mm'].to_f && cursor + entry['width_mm'] > opening['start_mm'].to_f
        end
        positioned_entries << entry.merge('position_mm' => cursor, 'blocked_opening' => blocked_gap)
        if open_gap?(entry)
          # Nothing to build but the surface that crosses it — and not even that
          # when one slab spans the run.
          place(root, build_gap_worktop(model, entry, dims, created), entry, cursor, 0.0, run) unless seamless || blocked_gap
        else
          child = build_leaf(model, entry, recipe, dims, style, materials, created)
          if corner_unit?(entry)
            place_corner_unit(root, child, entry, cursor, run, recipe, dims)
          else
            place(root, child, entry, cursor, 0.0, run)
            # Builder treats a filler as a standalone accessory panel and returns
            # before its worktop step, so a strip between two cabinets left a
            # notch in the counter. The run owns one continuous surface.
            place_filler_worktop(model, root, entry, cursor, run, dims, created) unless seamless
          end
        end
        cursor += entry['width_mm']
      end

      if seamless
        spans = WorktopPlanner.plan(
          positioned_entries,
          'front_thickness_mm' => dims['front_thickness_mm'],
          # Exact-width Auto `open` records are deliberate counter bridges.
          # Freeform has no such implicit bridge and plans only physical spans.
          'bridge_open' => true
        )
        spans.each_with_index do |span, index|
          suffix = spans.length > 1 ? " #{index + 1}" : ''
          place_run_worktop(
            model, root, recipe, run, dims, created, span, suffix
          )
        end
      end
    end

    # One slab for this planned, compatible support span instead of one slab
    # per cabinet.
    #
    # Every base module grows its own countertop by default, so the finished run
    # carries a seam at each module boundary — visible edges across what is meant
    # to read as a single fitted surface. With `seamless_worktop` set the modules
    # build no worktop at all and the run gets one slab spanning its whole base
    # band. Tall/floor-standing modules, real gaps, and incompatible support
    # heights/depths split that band before this method is called.
    def seamless_worktop?(recipe)
      settings = recipe['build_settings'] || {}
      value = if settings.key?('seamless_worktop')
                settings['seamless_worktop']
              elsif settings.key?(:seamless_worktop)
                settings[:seamless_worktop]
              elsif (recipe['provenance'] || {})['kitchen_set_id']
                (settings['builder_options'] || {})['seamless_worktop']
              end
      return value if value == true || value == false
      if value.is_a?(Numeric)
        return true if value == 1
        return false if value == 0
      end

      %w[true 1 yes].include?(value.to_s.strip.downcase)
    end

    def place_run_worktop(model, root, recipe, run, dims, created, span,
                          suffix = '')
      raw_start_mm = Float(span['start_mm'])
      raw_end_mm = Float(span['end_mm'])
      start_mm, end_mm = seamless_corner_span(
        recipe, run, dims, raw_start_mm, raw_end_mm
      )
      span_width = Float(end_mm) - Float(start_mm)
      return if span_width <= 0.001

      height = Float(span['height_mm'])
      depth = Float(span['frame_depth_mm'])
      if run['kind'].to_s == 'peninsula'
        depth += Float(run['seating_overhang_mm'] || 0.0)
      end
      profiles = worktop_cutout_profiles(span['members'], recipe, dims, start_mm)
      validate_worktop_cutout_profiles!(
        profiles, span_width, depth, Float(dims['front_thickness_mm'] || 0.0)
      )
      family = recipe['schema_id'].to_s == 'kcs.freeform_scene' ?
        'Freeform Worktop' : 'Auto Layout Worktop'
      defn = Builder.add_definition(model, "#{family} #{run['id']}#{suffix}")
      created << defn
      worktop_opts = recipe_builder_options(recipe).merge(
        front_thickness: dims['front_thickness_mm'],
        countertop_thickness: dims['worktop_thickness_mm']
      )
      # Edge hiding is keyed to the buried end of this slab, not to the raw
      # cabinet span. A 50 mm corner connection can extend the slab before the
      # neighbour's declared takeoff, while that new end is still concealed by
      # the owning corner worktop.
      hidden_edges = seamless_corner_edges(recipe, run, raw_start_mm, raw_end_mm)
      Builder.build_external_worktop(
        model, defn.entities, span_width, depth, height, profiles,
        dims['worktop_thickness_mm'], worktop_opts, false, hidden_edges
      )
      defn.set_attribute(Builder::ADICT, ADICT_ROLE, 'worktop')
      stamp_exportable_worktop(
        defn, "#{family} #{run['id']}#{suffix}", span_width,
        depth + Float(dims['front_thickness_mm'] || 0.0) + Builder::CTOP_OH_F.to_f,
        dims['worktop_thickness_mm'], height
      )
      defn.set_attribute(Builder::ADICT, 'worktop_owner', 'layout_root')
      defn.set_attribute(
        Builder::ADICT, 'worktop_source_module_ids',
        Array(span['members']).map { |member| member['entry']['id'].to_s }.join(',')
      )

      instance = root.entities.add_instance(defn, run_transform(run, Float(start_mm), 0.0))
      instance.name = "#{run['id']} worktop#{suffix}" if instance.respond_to?(:name=)
    end

    # A blind base's neighbour starts after its ordinary cabinet depth plus the
    # catalog's 50 mm door-clearance zone. In a seamless layout the neighbour's
    # leg slab owns the short connection strip, so extend that same slab rather
    # than creating a third piece of stone. The raw WorktopPlanner span remains
    # authoritative for cabinet support and cutout positions; only the exposed
    # endpoint is extended into the already-covered corner zone.
    def seamless_corner_span(recipe, run, dims, start_mm, end_mm)
      return [start_mm, end_mm] unless seamless_worktop?(recipe)

      start = Float(start_mm)
      finish = Float(end_mm)
      blind_corner_worktop_connections(recipe, run, dims).each do |connection|
        bridge = corner_worktop_bridge_width(recipe, dims, connection)
        next if bridge <= 0.001

        case connection[:endpoint]
        when 'start'
          next unless (start - connection[:takeoff_mm]).abs <= 0.001

          start -= bridge
        when 'end'
          target = Float(run['clear_length_mm']) - connection[:takeoff_mm]
          next unless (finish - target).abs <= 0.001

          finish += bridge
        end
      end
      [start, finish]
    rescue ArgumentError, TypeError
      KitchenCrafter.report_rescue('layout_builder.rb:238')
      [start_mm, end_mm]
    end

    # Returns the connection datum for every blind-corner join where `run` is
    # the non-owning base leg. The join's declared takeoff is the assembly
    # projection; the run's base depth is the physical cabinet body. Keeping the
    # two separate mirrors the versioned wall blind-corner contract and also
    # lets old D-only recipes continue to build without inventing a bridge.
    def blind_corner_worktop_connections(recipe, run, dims)
      Array(recipe['joins']).each_with_object([]) do |join, result|
        connection = blind_corner_worktop_connection(join, run, dims)
        result << connection unless connection.nil?
      end
    end

    def blind_corner_worktop_connection(join, run, dims)
      return nil unless join.is_a?(Hash) && run.is_a?(Hash)
      return nil unless join['type'].to_s == 'inside_corner'

      levels = join['levels']
      base = levels.is_a?(Hash) ? levels['base'] : nil
      return nil unless base.is_a?(Hash) && base['solution'].to_s == 'blind_corner'

      run_id = run['id'].to_s
      run_ids = Array(join['run_ids']).map(&:to_s)
      return nil unless run_ids.include?(run_id)

      owner = (base['owner_run_id'] || run_ids.first).to_s
      return nil if owner.empty? || owner == run_id

      takeoffs = base['takeoff_mm']
      return nil unless takeoffs.is_a?(Hash)

      raw_takeoff = takeoffs[run_id]
      return nil if raw_takeoff.nil?

      takeoff = Float(raw_takeoff)
      return nil unless takeoff > 0.001

      run_ends = join['run_ends']
      endpoint = run_ends.is_a?(Hash) ? run_ends[run_id].to_s : ''
      return nil unless %w[start end].include?(endpoint)

      explicit_clearance = base['corner_clearance_mm']
      clearance = begin
        value = explicit_clearance.nil? ? nil : Float(explicit_clearance)
        value && value > 0.001 ? value : nil
      rescue ArgumentError, TypeError
        KitchenCrafter.report_rescue('layout_builder.rb:357')
        nil
      end
      clearance ||= takeoff - base_depth_of(run, dims)
      return nil unless clearance > 0.001

      { join: join, base: base, endpoint: endpoint,
        takeoff_mm: takeoff, clearance_mm: clearance }
    rescue ArgumentError, TypeError
      KitchenCrafter.report_rescue('layout_builder.rb:238')
      nil
    end

    # A rounded/eased worktop does not have one constant front coordinate over
    # its thickness. Resolve the bridge from the active profile's rearmost
    # point, then let Builder scribe the buried end forward to every remaining
    # profile vertex. This keeps placement and manufactured geometry identical.
    def corner_worktop_bridge_width(recipe, dims, connection)
      worktop_opts = recipe_builder_options(recipe).merge(
        front_thickness: dims['front_thickness_mm'],
        countertop_thickness: dims['worktop_thickness_mm']
      )
      Builder.fitted_worktop_corner_bridge_width(
        connection[:clearance_mm], dims['worktop_thickness_mm'], worktop_opts
      )
    end

    # The non-owning leg of an inside corner starts/ends after its takeoff, so
    # its slab perimeter is buried inside the other leg's overhang. A blind base
    # may extend that slab backward by the short connection bridge; the raw span
    # still identifies the same buried corner boundary. Keeping that edge hard
    # made the technical viewer draw a false seam across the otherwise
    # continuous countertop. Tall/appliance breaks remain visible because their
    # spans do not start or end at this coordinate.
    def seamless_corner_edges(recipe, run, start_mm, end_mm)
      return [] unless seamless_worktop?(recipe)

      edges = []
      Array(recipe['joins']).each do |join|
        next unless join['type'].to_s == 'inside_corner'

        levels = join['levels']
        base = levels.is_a?(Hash) ? levels['base'] : nil
        next unless base.is_a?(Hash)

        takeoffs = base['takeoff_mm']
        run_id = run['id'].to_s
        takeoff = if takeoffs.is_a?(Hash)
                    takeoffs[run_id] || takeoffs[run['id']]
                  end
        next if takeoff.nil? || Float(takeoff).abs <= 0.001

        run_ends = join['run_ends']
        endpoint = run_ends.is_a?(Hash) ? run_ends[run_id] || run_ends[run['id']] : nil
        case endpoint.to_s
        when 'start'
          edges << :start if (Float(start_mm) - Float(takeoff)).abs <= 0.001
        when 'end'
          target = Float(run['clear_length_mm']) - Float(takeoff)
          edges << :end if (Float(end_mm) - target).abs <= 0.001
        end
      end
      edges.uniq
    rescue ArgumentError, TypeError
      KitchenCrafter.report_rescue('layout_builder.rb:238')
      []
    end

    # Freeform placements are coordinate-authoritative rather than a packed
    # module-id row. Plan the same root-owned worktops from their physical
    # intervals, but never infer stone across an unoccupied coordinate gap.
    # Tall/floor-standing products remain explicit breakers through the shared
    # WorktopPlanner policy.
    def place_freeform_worktops(model, root, scene, dims, created)
      return unless seamless_worktop?(scene)

      placements = Array(scene['placements'])
      Array(scene['runs']).each do |run|
        entries = placements.select do |entry|
          entry['run_id'].to_s == run['id'].to_s
        end
        spans = WorktopPlanner.plan(
          entries,
          'front_thickness_mm' => dims['front_thickness_mm'],
          'bridge_open' => false
        )
        spans.each_with_index do |span, index|
          suffix = spans.length > 1 ? " #{index + 1}" : ''
          place_run_worktop(
            model, root, scene, run, dims, created, span, suffix
          )
        end
      end
    end

    # Build every opening in the root-owned slab's local XY frame. Sink and
    # faucet profiles share the exact model-precedence helper used by the nested
    # fixture; cooktops retain their published installation cutout. The stable
    # ordering makes equivalent physical slabs reuse definitions and aggregate
    # in OpenCutList regardless of module iteration details.
    def worktop_cutout_profiles(members, recipe, dims, span_start_mm)
      front_thickness = Float(dims['front_thickness_mm'] || 0.0)
      context = recipe_builder_options(recipe).merge(
        front_thickness: front_thickness,
        countertop_thickness: dims['worktop_thickness_mm']
      )
      profiles = []
      Array(members).each do |member|
        entry = member['entry']
        next unless entry.is_a?(Hash)

        cursor = Float(member['position_mm'])
        x_offset = cursor - Float(span_start_mm)
        if entry['kind'].to_s == 'sink'
          frame_depth = Float(entry['depth_mm']) - front_thickness
          sink_model = sink_model_for(entry, recipe)
          Builder.fitted_sink_cutout_profiles(
            Float(entry['width_mm']), frame_depth, sink_model, context
          ).each do |profile|
            profiles << offset_worktop_profile(profile, x_offset)
          end
        end

        reference = entry['cooktop_model']
        next unless reference.is_a?(Hash)

        product = Builder.cooktop_product_for_model(reference)
        next unless product

        profile = Builder.cooktop_cutout_profile(
          Float(entry['width_mm']), Float(entry['depth_mm']), product, x_offset
        )
        profiles << profile if profile
      end
      profiles.sort_by do |profile|
        [profile['x'].to_f, profile['y'].to_f, profile['width'].to_f,
         profile['depth'].to_f, profile['radius'].to_f]
      end
    end

    def offset_worktop_profile(profile, x_offset)
      result = profile.each_with_object({}) { |(key, value), copy| copy[key] = value }
      result['x'] = result['x'].to_f + x_offset.to_f
      result
    end

    def validate_worktop_cutout_profiles!(profiles, width, frame_depth,
                                           front_thickness)
      epsilon = 0.1
      front = -Builder::CTOP_OH_F.to_f
      back = front_thickness.to_f + frame_depth.to_f
      Array(profiles).each_with_index do |profile, index|
        x0 = Float(profile['x'])
        y0 = Float(profile['y'])
        x1 = x0 + Float(profile['width'])
        y1 = y0 + Float(profile['depth'])
        unless x1 > x0 && y1 > y0 && x0 >= -epsilon &&
               x1 <= width.to_f + epsilon && y0 >= front - epsilon &&
               y1 <= back + epsilon
          raise ArgumentError,
                "Worktop cutout #{index + 1} lies outside its planned slab."
        end
      end
      Array(profiles).each_with_index do |first, first_index|
        Array(profiles)[(first_index + 1)..-1].to_a.each_with_index do |second, offset|
          next unless worktop_profiles_overlap?(first, second, epsilon)

          raise ArgumentError,
                "Worktop cutouts #{first_index + 1} and " \
                "#{first_index + offset + 2} overlap."
        end
      end
      true
    end

    def worktop_profiles_overlap?(first, second, epsilon = 0.1)
      ax0 = first['x'].to_f
      ay0 = first['y'].to_f
      ax1 = ax0 + first['width'].to_f
      ay1 = ay0 + first['depth'].to_f
      bx0 = second['x'].to_f
      by0 = second['y'].to_f
      bx1 = bx0 + second['width'].to_f
      by1 = by0 + second['depth'].to_f
      ax0 < bx1 - epsilon && ax1 > bx0 + epsilon &&
        ay0 < by1 - epsilon && ay1 > by0 + epsilon
    end

    # The slab sits on the carcass tops, so it takes the height the run's own
    # base modules are built to rather than the recipe-wide default.
    #
    # `level` is what makes a module a carcass the worktop rests on. A TALL unit
    # - a fridge housing or a pantry - is listed in the base band too, because it
    # consumes base-band width, but it runs floor to ceiling and carries no
    # counter. Taking its height here lifted the whole seamless slab to the top
    # of the tall unit: the run then had no worktop at counter height at all and
    # one slab floating a metre and a half up. It was invisible only while the
    # tall default happened to be close to nothing anyone measured.
    def base_height_for(run, modules, dims)
      ids = run['levels']['base']['module_ids_start_to_end']
      heights = ids.map { |id| modules[id] }.compact
                   .reject { |entry| open_gap?(entry) }
                   .reject { |entry| fixed_freestanding_floor_appliance?(entry) }
                   .select { |entry| entry['level'].to_s == 'base' }
                   .map { |entry| Float(entry['height_mm']) }
      heights.empty? ? Float(dims['base_height_mm']) : heights.max
    end

    def corner_unit?(entry)
      entry['kind'].to_s == 'corner' && entry['level'].to_s == 'base'
    end

    def wall_corner_unit?(entry)
      entry['kind'].to_s == 'corner' && entry['level'].to_s == 'wall'
    end

    def wall_blind_corner_unit?(entry)
      entry['kind'].to_s == 'blind_corner' && entry['level'].to_s == 'wall'
    end

    def fixed_freestanding_floor_appliance?(entry)
      %w[
        freestanding_cooker_600 freestanding_washing_machine_600
      ].include?(entry['front'].to_s)
    end

    def blind_corner_unit?(entry)
      entry['kind'].to_s == 'blind_corner' && entry['level'].to_s == 'base'
    end

    def structural_corner_unit?(entry)
      corner_unit?(entry) || blind_corner_unit?(entry)
    end

    # Reserved empty space. The run still counts its width, but there is no
    # cabinet: building a filler PANEL there put a board where the user had just
    # asked for a gap. At base level the worktop still has to cross it, or the
    # counter would gain a hole; at wall level there is nothing above to carry.
    OPEN_FRONT = 'open'.freeze

    def open_gap?(entry)
      entry['front'].to_s == OPEN_FRONT
    end

    # A real strip of material closing a residual, as opposed to reserved space.
    def filler_strip?(entry)
      entry['kind'].to_s == 'filler' && entry['front'].to_s == 'filler' &&
        entry['level'].to_s == 'base'
    end

    def place_filler_worktop(model, root, entry, cursor, run, dims, created)
      return unless filler_strip?(entry)

      place(root, build_gap_worktop(model, entry, dims, created), entry, cursor, 0.0, run)
    end

    # A worktop with no carcass under it, built exactly the way a base cabinet
    # builds its own so the run reads as one continuous surface.
    def build_gap_worktop(model, entry, dims, created)
      defn = Builder.add_definition(model, "Auto Layout Gap #{entry['id']}")
      created << defn
      front_thickness = Float(dims['front_thickness_mm'] || 0)
      Builder.build_countertop(model, defn.entities,
                               Float(entry['width_mm']),
                               Float(entry['depth_mm']) - front_thickness,
                               Float(entry['height_mm']),
                               nil, false, dims['worktop_thickness_mm'])
      defn.set_attribute(Builder::ADICT, ADICT_ROLE, 'worktop')
      stamp_exportable_worktop(
        defn, "Auto Layout Gap #{entry['id']}", Float(entry['width_mm']),
        Float(entry['depth_mm']) + Builder::CTOP_OH_F.to_f,
        dims['worktop_thickness_mm'], Float(entry['height_mm'])
      )
      defn.set_attribute(Builder::ADICT, 'worktop_owner', 'layout_root')
      defn
    end

    # Root-owned worktops are real export products as well as manufactured
    # parts. Give the exporter the same axis convention as the standalone
    # countertop catalog item: width x plan-depth x slab-thickness. Without this
    # product stamp a managed root produced a zero-size pseudo cabinet and its
    # seamless slab disappeared from countertop drawings.
    def stamp_exportable_worktop(defn, name, width, plan_depth, thickness,
                                 installed_height)
      values = {
        'category' => 'Accessories', 'front' => 'worktop', 'name' => name.to_s,
        'width' => Float(width), 'height' => Float(plan_depth),
        'depth' => Float(thickness), 'countertop' => true,
        'worktop_install_height' => Float(installed_height)
      }
      values.each_pair do |key, value|
        defn.set_attribute(Builder::ADICT, key, value)
      end
      defn
    end

    # Wall modules follow the declared spans rather than one continuous cursor,
    # because the band is interrupted by tall units, openings, and extraction.
    # They are lifted to the resolved mounting height.
    def populate_wall(model, root, recipe, run, modules, dims, style, materials, created)
      levels = run['levels']
      raise ArgumentError, "Run #{run['id']} levels must be an object." unless levels.is_a?(Hash)

      level = levels['wall']
      return if level.nil?

      height = Float(level['mount_height_mm'])
      ids = level['module_ids_start_to_end']
      spans = level['spans_mm']
      raise ArgumentError, "Run #{run['id']} wall module ids must be an array." unless ids.is_a?(Array)
      raise ArgumentError, "Run #{run['id']} wall spans must be an array." unless spans.is_a?(Array)
      ids = ids.dup

      spans.each do |span|
        cursor = span[0]
        while cursor < span[1] - 0.001 && !ids.empty?
          module_id = ids.shift
          entry = modules[module_id] || modules[module_id.to_s]
          raise ArgumentError,
                "Run #{run['id']} references missing wall module #{module_id.inspect}." if entry.nil?

          # A wall gap carries nothing at all — no worktop runs up there.
          unless open_gap?(entry)
            child = build_leaf(model, entry, recipe, dims, style, materials, created)
            elevation = wall_module_elevation(entry, height, dims)
            if wall_blind_corner_unit?(entry)
              place_wall_blind_corner_unit(root, child, entry, cursor, elevation,
                                           run, dims)
            elsif wall_corner_unit?(entry)
              place_wall_corner_unit(root, child, entry, cursor, elevation,
                                     run, recipe, dims)
            else
              place(root, child, entry, cursor, elevation, run)
            end
          end
          cursor += entry['width_mm']
        end
      end
    end

    # A wall cabinet uses the run's shared mounting datum. The fixed exterior
    # hood is different: its bottom is the safety datum, so it alone lifts when
    # necessary to keep 650 mm above the finished gas-hob/worktop surface.
    # This preserves adjacent cabinet alignment without silently violating the
    # published gas-clearance rule.
    def wall_module_elevation(entry, run_mount_height, dims)
      return run_mount_height.to_f unless
        entry['front'].to_s == Builder::WALL_MOUNTED_HOOD_598_FRONT

      worktop_top = Float(dims['base_height_mm']) +
                    Float(dims['worktop_thickness_mm'])
      [run_mount_height.to_f, worktop_top + 650.0].max
    rescue ArgumentError, TypeError
      KitchenCrafter.report_rescue('layout_builder.rb:516')
      [run_mount_height.to_f, 1568.0].max
    end

    def build_leaf(model, entry, recipe, dims, style, materials, created)
      child = build_module(model, entry, recipe, dims, style, materials)
      unless child
        # Builder.build swallows its exception and returns nil, so without this
        # the user only learns THAT module A4 failed, never why. Chain the real
        # reason through (front type, dimensions, missing product, ...).
        why = Builder.respond_to?(:last_build_error) ? Builder.last_build_error : nil
        raise "Could not build module #{entry['id']} (front=#{entry['front']}, " \
              "#{entry['width_mm']}x#{entry['height_mm']}mm)" +
              (why && !why.to_s.empty? ? ": #{why}" : ".")
      end

      created << child
      attach_cooktop(model, child, entry, recipe, dims, created)
      child.set_attribute(Builder::ADICT, ADICT_ROLE, 'module')
      child
    end

    # A cooktop is a purchased countertop accessory, not a replacement cabinet
    # front. Keep it nested in the owning base module so a right-click placement
    # follows that cabinet through a reflow, while the accessory itself remains
    # an origin-authored, reusable hardware definition.
    def attach_cooktop(model, child, entry, recipe, dims, created)
      reference = entry['cooktop_model']
      return child unless reference.is_a?(Hash)

      front = Builder.cooktop_front_for_model(reference['id'])
      product = Builder.cooktop_product(front)
      raise "Unknown cooktop model #{reference['id'].inspect}." if front.nil? || product.nil?
      unless entry['level'].to_s == 'base'
        raise "Cooktop #{reference['id']} may only be attached to a base cabinet."
      end
      Builder.validate_cooktop_host!(
        product, Float(entry['width_mm']), Float(entry['depth_mm']),
        Float(dims['carcass_thickness_mm'] || 18.0)
      )

      accessory_opts = recipe_builder_options(recipe).merge(
        countertop: false,
        sink: false,
        plinth: false,
        hide_interior: false
      )
      spec = {
        category: 'Accessories',
        width: product[:width],
        height: product[:depth],
        depth: product[:height],
        front: front.to_sym,
        drawers: 0,
        wall: false,
        name: product[:name]
      }
      accessory = Builder.build(model, spec, recipe['build_settings']['style_id'].to_s,
                                nil, accessory_opts)
      raise "Could not build cooktop #{reference['id']}." unless accessory

      created << accessory
      counter_depth = Float(entry['depth_mm'])
      x = (Float(entry['width_mm']) - Float(product[:width])) / 2.0
      y = (-Builder::CTOP_OH_F + counter_depth - Float(product[:depth])) / 2.0
      # Seat the appliance mounting plane just above the finished worktop.
      # The 0.1 mm installation clearance prevents the glass underside and
      # worktop top from becoming coincident faces while keeping the product
      # visually seated over the real cut-out.
      z = Float(entry['height_mm']) + Float(dims['worktop_thickness_mm']) -
          Builder.cooktop_mounting_plane_height(product) +
          Builder::COOKTOP_INSTALL_CLEARANCE
      instance = child.entities.add_instance(
        accessory,
        Geom::Transformation.translation([x * Builder::MM, y * Builder::MM, z * Builder::MM])
      )
      if instance.respond_to?(:name=)
        instance.name = "#{entry['id']} #{product[:name]}"
      end
      instance.set_attribute(Builder::ADICT, ADICT_ROLE, 'cooktop') if instance.respond_to?(:set_attribute)
      child
    end

    def place(root, child, entry, cursor, elevation, run)
      transform = run_transform(run, cursor, elevation, depth_offset_mm(entry, run))
      instance = root.entities.add_instance(child, transform)
      stamp_module_instance(instance, entry)
      instance.name = "#{entry['id']} #{entry['kind']}" if instance.respond_to?(:name=)
      instance
    end

    # The definition role identifies a manufactured module family; these
    # instance fields identify the exact recipe record occupying this position.
    # Equivalent cabinets deliberately share definitions for cut-list quantity
    # aggregation, so the recipe id belongs on the instance, not the definition.
    def stamp_module_instance(instance, entry)
      return instance unless instance && instance.respond_to?(:set_attribute)

      instance.set_attribute(Builder::ADICT, ADICT_ROLE, 'module')
      instance.set_attribute(Builder::ADICT, MODULE_ID_ATTRIBUTE, entry['id'].to_s)
      instance.set_attribute(Builder::ADICT, MODULE_RUN_ATTRIBUTE, entry['run_id'].to_s)
      instance.set_attribute(Builder::ADICT, MODULE_LEVEL_ATTRIBUTE, entry['level'].to_s)
      instance
    end

    # =========================================================================
    # Corner units
    # =========================================================================

    # The catalog blind corner is a normal rectangular base along its owning
    # run. The legacy carousel needs the rotated square placement described
    # below; both remain supported so kitchens saved by the earlier planner can
    # still rebuild.
    #
    # Builder builds the corner carousel for ONE hand: its carcass backs onto
    # local +X and +Y, and the two exposed door strips meet at a convex corner
    # at local (0,0), facing local -X and -Y. Placed on a run's own axes, the
    # -Y strip always faces that run's room side, but the -X strip faces back
    # along the run - which is only the other leg's room side when the join owns
    # the run's FAR end. When the join owns the NEAR end the unit needs a quarter
    # turn instead; mirroring is not an option, because section 5.1 forbids
    # negative-scaling a manufactured part.
    #
    #   join at run end   local +X       local +Y      convex corner sits at
    #   ---------------   ------------   -----------   ---------------------
    #   'end'             run direction  away from room   cursor
    #   'start'           away from room -run direction   cursor + side
    #
    # Both pairs are right-handed, so both are pure rotations.
    def corner_unit_placement(entry, cursor, run, recipe, dims)
      direction = (run['direction'] || [1, 0]).map { |v| Float(v) }
      normal = (run['room_facing_normal'] || C.normal_for_direction(direction)).map { |v| Float(v) }
      C.assert_right_handed_placement!(run['id'], direction, normal)
      away = [-normal[0], -normal[1]]

      if blind_corner_unit?(entry)
        point = [run_origin(run)[0] + (direction[0] * cursor),
                 run_origin(run)[1] + (direction[1] * cursor)]
        return { point: point, x_axis: direction, y_axis: away,
                 width: Float(entry['width_mm']), depth: base_depth_of(run, dims) }
      end

      # Square FOOTPRINT. `depth_mm` is the spec depth, which carries the front
      # thickness on top of the carcass; `width_mm` is the side that actually
      # sits on the floor, and it is the one the corner is laid out on.
      side = Float(entry['width_mm'])
      away = [-normal[0], -normal[1]]
      # The unit is deeper than the band, so it stands proud of the run's front
      # line by exactly the door-strip width. Its back still lands on the wall.
      proud = base_depth_of(run, dims) - side

      if join_end_for(recipe, run, 'base') == 'start'
        along = cursor + side
        axes = [away, [-direction[0], -direction[1]]]
      else
        along = cursor
        axes = [direction, away]
      end

      point = [run_origin(run)[0] + (direction[0] * along) + (away[0] * proud),
               run_origin(run)[1] + (direction[1] * along) + (away[1] * proud)]
      { point: point, x_axis: axes[0], y_axis: axes[1], side: side }
    end

    def place_corner_unit(root, child, entry, cursor, run, recipe, dims)
      spot = corner_unit_placement(entry, cursor, run, recipe, dims)
      instance = root.entities.add_instance(child, axes_transform(spot[:point], spot[:x_axis], spot[:y_axis], 0.0))
      stamp_module_instance(instance, entry)
      instance.name = "#{entry['id']} #{entry['kind']}" if instance.respond_to?(:name=)
      instance
    end

    # Legacy managed wall corners are a different product from a straight wall
    # cabinet. Their definition is authored as an L-corner with the owner's
    # width on local +X and the return on local +Y. Keep this helper for saved
    # recipes that still carry the retired `kind: corner` family. New automatic
    # wall corners use wall_blind_corner_unit_placement below.
    #
    # This is deliberately separate from `corner_unit_placement`. That helper
    # preserves the legacy carousel's quarter-turn for a BASE square corner;
    # applying that turn to the rectangular wall product swaps its owner span
    # with its return and makes the cabinet read as an ordinary square corner
    # box in the L layout.
    def wall_corner_unit_placement(entry, cursor, run, recipe, dims)
      if entry['corner_profile'].to_s == 'square_wall_600_v1'
        return corner_unit_placement(entry, cursor, run, recipe, dims)
      end
      direction = (run['direction'] || [1, 0]).map { |v| Float(v) }
      normal = (run['room_facing_normal'] || C.normal_for_direction(direction)).map { |v| Float(v) }
      C.assert_right_handed_placement!(run['id'], direction, normal)
      away = [-normal[0], -normal[1]]

      width = Float(entry['width_mm'])
      envelope_depth = Float(entry['depth_mm'])
      front_thickness = Float((dims || {})['front_thickness_mm'] || 0.0)
      frame_depth = envelope_depth - front_thickness
      raise ArgumentError, "Wall corner #{entry['id']} has no usable depth." if frame_depth <= 0.0

      # Keep local +X on the owner's direction so width_mm always remains the
      # owner's span, including for picked/reversed L runs.
      rear_offset = base_depth_of(run, dims) - frame_depth
      point = [run_origin(run)[0] + (direction[0] * Float(cursor)) +
               (away[0] * rear_offset),
               run_origin(run)[1] + (direction[1] * Float(cursor)) +
               (away[1] * rear_offset)]
      {
        point: point, x_axis: direction, y_axis: away,
        width: width, depth: frame_depth, envelope_depth: envelope_depth,
        end: join_end_for(recipe, run, 'wall')
      }
    end

    def place_wall_corner_unit(root, child, entry, cursor, elevation, run, recipe, dims)
      spot = wall_corner_unit_placement(entry, cursor, run, recipe, dims)
      instance = root.entities.add_instance(
        child, axes_transform(spot[:point], spot[:x_axis], spot[:y_axis], elevation)
      )
      stamp_module_instance(instance, entry)
      instance.name = "#{entry['id']} #{entry['kind']}" if instance.respond_to?(:name=)
      instance
    end

    # Wall blind corners stay on the owning run's axes. The versioned 875 mm
    # family carries a shaped return, but its ordinary 389 mm finished body
    # still shares the same rear datum as adjacent wall cabinets. Its separate
    # 475 mm perpendicular reservation is join geometry and must not enter this
    # rear-placement calculation.
    def wall_blind_corner_unit_placement(entry, cursor, run, dims)
      direction = (run['direction'] || [1, 0]).map { |v| Float(v) }
      normal = (run['room_facing_normal'] || C.normal_for_direction(direction)).map { |v| Float(v) }
      C.assert_right_handed_placement!(run['id'], direction, normal)
      away = [-normal[0], -normal[1]]

      width = Float(entry['width_mm'])
      envelope_depth = Float(entry['depth_mm'])
      front_thickness = Float((dims || {})['front_thickness_mm'] || 0.0)
      frame_depth = envelope_depth - front_thickness
      raise ArgumentError, "Wall blind corner #{entry['id']} has no usable depth." if frame_depth <= 0.0

      rear_offset = base_depth_of(run, dims) - envelope_depth
      point = [run_origin(run)[0] + (direction[0] * Float(cursor)) +
               (away[0] * rear_offset),
               run_origin(run)[1] + (direction[1] * Float(cursor)) +
               (away[1] * rear_offset)]
      { point: point, x_axis: direction, y_axis: away,
        width: width, depth: frame_depth, envelope_depth: envelope_depth }
    end

    def place_wall_blind_corner_unit(root, child, entry, cursor, elevation, run, dims)
      spot = wall_blind_corner_unit_placement(entry, cursor, run, dims)
      instance = root.entities.add_instance(
        child, axes_transform(spot[:point], spot[:x_axis], spot[:y_axis], elevation)
      )
      stamp_module_instance(instance, entry)
      instance.name = "#{entry['id']} #{entry['kind']}" if instance.respond_to?(:name=)
      instance
    end

    def run_origin(run)
      origin = run['origin_mm'] || [0, 0]
      [Float(origin[0]), Float(origin[1])]
    end

    # Which end of this run the base join owns, or nil when it carries none.
    def join_end_for(recipe, run, level)
      (recipe['joins'] || []).each do |join|
        next if join['levels'][level].nil?

        value = join['run_ends'][run['id']]
        return value.to_s unless value.nil?
      end
      nil
    end

    def axes_transform(point_mm, x_axis, y_axis, elevation_mm)
      mm = Builder::MM
      Geom::Transformation.axes(
        Geom::Point3d.new(point_mm[0] * mm, point_mm[1] * mm, Float(elevation_mm) * mm),
        Geom::Vector3d.new(x_axis[0], x_axis[1], 0),
        Geom::Vector3d.new(y_axis[0], y_axis[1], 0),
        Geom::Vector3d.new(0, 0, 1)
      )
    end

    # Island runs deliberately have no room-facing normal. Use the positive
    # perpendicular to their direction as the island's local +Y seating axis;
    # this is a pure right-handed rotation and keeps the embedded island's
    # front-left origin at the published run origin.
    def island_transform(run)
      direction = run['direction'] || [1.0, 0.0]
      x_axis = [Float(direction[0]), Float(direction[1])]
      y_axis = [-x_axis[1], x_axis[0]]
      axes_transform(run_origin(run), x_axis, y_axis, 0.0)
    end

    # The run's placement line is the front reference shared by the base band.
    # Wall carcasses are shallower, so their front must move away from the room
    # by the depth difference for their backs to land on the same wall line as
    # the base/tall carcasses. Without this offset an automatic wall band floats
    # 230 mm in front of the wall when the default depths are 619 and 389 mm.
    def depth_offset_mm(entry, run)
      return 0.0 unless entry['level'].to_s == 'wall'

      base = (run['levels'] || {})['base'] || {}
      base_depth = base['cabinet_depth_mm']
      return 0.0 if base_depth.nil?

      Float(base_depth) - Float(entry['depth_mm'])
    end

    # Maps a cabinet built at the origin (width +X, depth +Y, front at y=0,
    # facing -Y) onto the run: local +X onto the run direction, local -Y onto
    # the room-facing normal. The handedness guard makes this a pure rotation -
    # a mirroring direction/normal pair was already refused at parse time, and
    # section 5.1 forbids negative-scaling manufactured parts.
    # `depth_offset` translates a shallower wall cabinet along local +Y (away
    # from the room) so its back aligns with the base band's back line.
    def run_transform(run, cursor, elevation, depth_offset = 0.0)
      direction = run['direction'] || [1, 0]
      normal = run['room_facing_normal'] || C.normal_for_direction(direction)
      C.assert_right_handed_placement!(run['id'], direction, normal)

      origin = run['origin_mm'] || [0, 0]
      dx = Float(direction[0])
      dy = Float(direction[1])
      mm = Builder::MM
      away_x = -Float(normal[0])
      away_y = -Float(normal[1])

      point = Geom::Point3d.new(
        (Float(origin[0]) + (dx * cursor) + (away_x * Float(depth_offset))) * mm,
        (Float(origin[1]) + (dy * cursor) + (away_y * Float(depth_offset))) * mm,
        Float(elevation) * mm
      )
      x_axis = Geom::Vector3d.new(dx, dy, 0)
      y_axis = Geom::Vector3d.new(-Float(normal[0]), -Float(normal[1]), 0)
      Geom::Transformation.axes(point, x_axis, y_axis, Geom::Vector3d.new(0, 0, 1))
    end

    # =========================================================================
    # Corner surfaces (map 5.4 mode corner_piece_plus_slabs, milestone 5)
    # =========================================================================

    # Builder returns early for the Corner category, before the fitted-worktop
    # step, so the corner unit ships without a top of its own. The root supplies
    # it: one square slab on the unit's own footprint, overhanging the two
    # exposed faces by the same lip the flanking fitted worktops use, so the
    # three meet flush instead of stepping at the corner.
    #
    # Every other slab stays per-module (the sink's carries its cutout); the
    # root contributes only the piece no module owns.
    def build_corner_surfaces(model, root, recipe, created)
      runs = {}
      recipe['runs'].each { |run| runs[run['id']] = run }
      modules = index_modules(recipe)
      dims = recipe['build_settings']['resolved_dimensions']

      recipe['joins'].each do |join|
        next unless join['type'] == 'inside_corner'

        base = join['levels']['base']
        next if base.nil?

        place_corner_worktop(model, root, recipe, join, base, runs, modules, dims, created)
      end
    end

    # A peninsula has two faces that an ordinary wall run does not: its rear
    # needs a finished treatment and its free terminal needs an exposed end.
    # These are manufacturing parts owned by the managed root, not face-bearing
    # groups, so OpenCutList sees them as real component instances and equivalent
    # panels can share definitions.
    def build_peninsula_details(model, root, recipe, materials = nil)
      dims = recipe['build_settings']['resolved_dimensions']
      recipe['runs'].select { |run| run['kind'] == 'peninsula' }.each do |run|
        join = recipe['joins'].detect do |candidate|
          candidate['type'].to_s.start_with?('peninsula_') &&
            candidate['run_ids'].include?(run['id'])
        end
        raise ArgumentError, "Peninsula #{run['id']} has no build join." if join.nil?

        treatment = (run['back_treatment'] || 'panel').to_s
        if treatment == 'cabinets'
          raise ArgumentError,
                "PENINSULA_BACK_TREATMENT_UNSUPPORTED: peninsula #{run['id']} " \
                'does not yet have a double-sided cabinet recipe.'
        end

        if %w[panel seating_overhang].include?(treatment)
          add_peninsula_panel(root, 'Peninsula Back Panel', run, dims,
                              peninsula_back_panel_geometry(run, dims), treatment,
                              model, materials)
        end

        next unless (run['exposed_end'] || 'finished_panel').to_s == 'finished_panel'

        attached_end = join['run_ends'][run['id']]
        free_end = attached_end.to_s == 'start' ? 'end' : 'start'
        add_peninsula_panel(root, 'Peninsula Finished End Panel', run, dims,
                            peninsula_end_panel_geometry(run, dims, free_end), free_end,
                            model, materials)
      end
    end

    def peninsula_back_panel_geometry(run, dims)
      thickness = Float(dims['carcass_thickness_mm'])
      depth = base_depth_of(run, dims)
      height = Float(dims['base_height_mm'])
      normal = run['room_facing_normal'] || [1.0, 0.0]
      { width: Float(run['clear_length_mm']), depth: thickness, height: height,
        point: [0.0, depth], x_axis: run['direction'],
        y_axis: [-Float(normal[0]), -Float(normal[1])] }
    end

    def peninsula_end_panel_geometry(run, dims, free_end)
      thickness = Float(dims['carcass_thickness_mm'])
      depth = base_depth_of(run, dims)
      height = Float(dims['base_height_mm'])
      normal = run['room_facing_normal'] || [1.0, 0.0]
      x = free_end == 'start' ? -thickness : Float(run['clear_length_mm'])
      { width: thickness, depth: depth, height: height,
        point: [x, 0.0], x_axis: run['direction'],
        y_axis: [-Float(normal[0]), -Float(normal[1])] }
    end

    def add_peninsula_panel(root, name, run, dims, geometry, variant, model, materials)
      width = geometry[:width]
      depth = geometry[:depth]
      height = geometry[:height]
      signature = ['peninsula_panel_v1', variant.to_s,
                   width.round(2), depth.round(2), height.round(2)]
      transformation = axes_transform(
        [Float(run['origin_mm'][0]) + (Float(geometry[:x_axis][0]) * geometry[:point][0]) +
         (Float(geometry[:y_axis][0]) * geometry[:point][1]),
         Float(run['origin_mm'][1]) + (Float(geometry[:x_axis][1]) * geometry[:point][0]) +
         (Float(geometry[:y_axis][1]) * geometry[:point][1])],
        geometry[:x_axis], geometry[:y_axis], 0.0
      )
      instance = Builder.add_shaped_part(root.entities, name, signature,
                                         [width, depth, height], :panel,
                                         transformation) do |entities|
        Builder.add_box(entities, 0.0, 0.0, 0.0, width, depth, height)
      end
      raise "Could not build #{name.downcase}." if instance.nil?

      finish = if materials.is_a?(Hash)
                 materials[:front] || materials['front']
               end
      finish ||= Builder.sheet_material(
        model, 'Cabinet Carcass', Builder::CARCASS_COLOR
      ) if model
      instance.material = finish if finish && instance.respond_to?(:material=)
      instance.name = "#{name} #{run['id']}" if instance.respond_to?(:name=)
      instance
    end

    # Three corner realizations need topping, and they need different slabs.
    #
    #   corner_cabinet  a real base unit stands in the corner. Its own square,
    #                   grown by the worktop lip on the two exposed faces, so
    #                   it meets both neighbours' overhanging slabs flush.
    #   blind_corner    the catalog rectangular blind base along the owning run;
    #                   its slab gets the ordinary room-facing overhang and the
    #                   root adds the short 50 mm connection bridge on the
    #                   neighbouring leg in per-module mode.
    #   dead_corner     nothing stands there. The slab is the length run A gave
    #                   up, one carcass deep, butting the fitted slabs either
    #                   side. (U and G corners still work this way.)
    def place_corner_worktop(model, root, recipe, join, base, runs, modules, dims, created)
      spot = corner_worktop_patch(recipe, join, base, runs, modules, dims)
      place_corner_worktop_patch(model, root, recipe, join, spot, dims, created) unless spot.nil?
      place_blind_corner_worktop_bridge(
        model, root, recipe, join, runs, dims, created
      ) unless seamless_worktop?(recipe)
    end

    def place_corner_worktop_patch(model, root, recipe, join, spot, dims, created)
      defn = Builder.add_definition(model, 'Auto Layout Corner Worktop')
      created << defn
      worktop_opts = recipe_builder_options(recipe).merge(
        front_thickness: dims['front_thickness_mm'],
        countertop_thickness: dims['worktop_thickness_mm']
      )
      Builder.build_external_worktop(
        model, defn.entities, spot[:width], spot[:depth],
        Float(dims['base_height_mm']), nil, dims['worktop_thickness_mm'],
        worktop_opts, true
      )
      defn.set_attribute(Builder::ADICT, ADICT_ROLE, 'worktop')
      stamp_exportable_worktop(
        defn, 'Auto Layout Corner Worktop', spot[:width],
        spot[:depth],
        dims['worktop_thickness_mm'], Float(dims['base_height_mm'])
      )
      defn.set_attribute(Builder::ADICT, 'worktop_owner', 'layout_root')

      instance = root.entities.add_instance(
        defn, axes_transform(spot[:point], spot[:x_axis], spot[:y_axis], 0.0)
      )
      # Leading word first, so this can never be read as "<module id> <kind>" by
      # the preview harvester — the root owns this slab, it is not a cabinet.
      instance.name = "Corner worktop #{join['id']}" if instance.respond_to?(:name=)
    end

    # Per-module worktops begin at the neighbour's 50 mm-clearance front. This
    # small root-owned fitted slab reaches the owning worktop and receives the
    # same profile-matched scribe as a seamless leg slab. In seamless mode the
    # interval is folded into the neighbour's slab by `seamless_corner_span`,
    # so no duplicate piece is created.
    def place_blind_corner_worktop_bridge(model, root, recipe, join, runs, dims, created)
      run_ids = Array(join['run_ids']).map(&:to_s)
      base = (join['levels'] || {})['base'] || {}
      owner = (base['owner_run_id'] || run_ids.first).to_s
      neighbor_id = run_ids.detect { |id| id != owner }
      neighbor = runs[neighbor_id]
      return if neighbor.nil?

      connection = blind_corner_worktop_connection(join, neighbor, dims)
      return if connection.nil?

      bridge_width = corner_worktop_bridge_width(recipe, dims, connection)
      front_thickness = Float(dims['front_thickness_mm'] || 0.0)
      frame_depth = base_depth_of(neighbor, dims) - front_thickness
      return if frame_depth <= 0.001

      start_mm = if connection[:endpoint] == 'start'
                   connection[:takeoff_mm] - bridge_width
                 else
                   Float(neighbor['clear_length_mm']) - connection[:takeoff_mm]
                 end
      height = Float(dims['base_height_mm'])
      name = "Auto Layout Corner Worktop #{join['id']} bridge"
      defn = Builder.add_definition(model, name)
      created << defn
      worktop_opts = recipe_builder_options(recipe).merge(
        front_thickness: dims['front_thickness_mm'],
        countertop_thickness: dims['worktop_thickness_mm']
      )
      Builder.build_external_worktop(
        model, defn.entities, bridge_width, frame_depth, height, nil,
        dims['worktop_thickness_mm'], worktop_opts, false,
        [connection[:endpoint].to_sym]
      )
      defn.set_attribute(Builder::ADICT, ADICT_ROLE, 'worktop')
      stamp_exportable_worktop(
        defn, name, bridge_width,
        frame_depth + front_thickness + Builder::CTOP_OH_F.to_f,
        dims['worktop_thickness_mm'], height
      )
      defn.set_attribute(Builder::ADICT, 'worktop_owner', 'layout_root')
      defn.set_attribute(
        Builder::ADICT, 'worktop_source_module_ids',
        [base['module_id'], neighbor_id].compact.map(&:to_s).join(',')
      )

      instance = root.entities.add_instance(
        defn, run_transform(neighbor, start_mm, 0.0)
      )
      instance.name = "Corner worktop #{join['id']} bridge" if instance.respond_to?(:name=)
    end

    def corner_worktop_patch(recipe, join, base, runs, modules, dims)
      unit = corner_unit_patch(recipe, join, base, runs, modules, dims)
      return unit unless unit.nil?

      dead_corner_patch(join, base, runs, dims)
    end

    def corner_unit_patch(recipe, join, base, runs, modules, dims)
      owner = runs[base['owner_run_id']] || runs[join['run_ids'][0]]
      entry = modules[base['module_id']]
      return nil if owner.nil? || entry.nil? || !structural_corner_unit?(entry)
      # The rectangular blind base participates in the owning run's one-piece
      # worktop. Adding a second root patch would put a duplicate slab on top and
      # reintroduce the seam seamless mode exists to remove.
      return nil if blind_corner_unit?(entry) && seamless_worktop?(recipe)

      cursor = corner_unit_cursor(recipe, owner, entry['id'], modules)
      return nil if cursor.nil?

      spot = corner_unit_placement(entry, cursor, owner, recipe, dims)
      lip = Builder::CTOP_OH_F.to_f
      if blind_corner_unit?(entry)
        point = [spot[:point][0] - (spot[:y_axis][0] * lip),
                 spot[:point][1] - (spot[:y_axis][1] * lip)]
        return { point: point, x_axis: spot[:x_axis], y_axis: spot[:y_axis],
                 width: spot[:width], depth: spot[:depth] + lip }
      end

      # Back off along both exposed faces so the lip lands outside the doors.
      point = [spot[:point][0] - (spot[:x_axis][0] * lip) - (spot[:y_axis][0] * lip),
               spot[:point][1] - (spot[:x_axis][1] * lip) - (spot[:y_axis][1] * lip)]
      { point: point, x_axis: spot[:x_axis], y_axis: spot[:y_axis],
        width: spot[:side] + lip, depth: spot[:side] + lip }
    end

    def dead_corner_patch(join, base, runs, dims)
      a_id = join['run_ids'][0]
      run_a = runs[a_id]
      return nil if run_a.nil?

      take_a = Float(base['takeoff_mm'][a_id] || 0)
      return nil if take_a <= 0

      corner = corner_point(run_a, join['run_ends'][a_id])
      u = run_a['direction'].map { |v| Float(v) }
      w_axis = run_a['room_facing_normal'].map { |v| -Float(v) }

      # `corner` sits on run A's FRONT line, so the patch starts at w = 0 and
      # grows one carcass depth away from the room, matching A's own worktops.
      # When the join owns A's far end the surrendered length lies behind it.
      back = join['run_ends'][a_id] == 'start' ? 0.0 : take_a
      depth = base_depth_of(run_a, dims)
      planning_depth = Float(base['planning_depth_mm'] || depth)
      unless planning_depth.finite? && planning_depth >= depth && planning_depth <= LayoutRecipe::MAX_LAYOUT_LENGTH_MM
        raise ArgumentError, 'The open corner planning depth is outside its supported range.'
      end
      proud = planning_depth - depth
      { point: [corner[0] - (u[0] * back) - (w_axis[0] * proud),
                corner[1] - (u[1] * back) - (w_axis[1] * proud)],
        x_axis: u, y_axis: w_axis,
        width: take_a, depth: planning_depth }
    end

    # Where the corner unit starts along its owning run, walked the same way
    # populate_base walks it so the two can never drift apart.
    def corner_unit_cursor(recipe, run, module_id, modules)
      cursor = takeoff_at_start(recipe, run, 'base')
      run['levels']['base']['module_ids_start_to_end'].each do |id|
        return cursor if id == module_id

        cursor += Float(modules[id]['width_mm'])
      end
      nil
    end

    # The carcass depth the run's own base band was built at, which is what its
    # fitted worktops span. Falls back to the recipe-wide dimension.
    def base_depth_of(run, dims)
      base = (run['levels'] || {})['base'] || {}
      value = base['cabinet_depth_mm']
      value = (dims || {})['cabinet_depth_mm'] if value.nil?
      Float(value || 0)
    end

    # World position of a run's start or end point.
    def corner_point(run, which)
      origin = run['origin_mm'] || [0, 0]
      return [Float(origin[0]), Float(origin[1])] if which == 'start'

      direction = run['direction'] || [1, 0]
      length = Float(run['clear_length_mm'])
      [Float(origin[0]) + (Float(direction[0]) * length),
       Float(origin[1]) + (Float(direction[1]) * length)]
    end

    # Every leaf input is derived from the recipe. Nothing is passed in.
    def build_module(model, entry, recipe, dims, style, materials = nil)
      spec = spec_for(entry, dims)
      opts = opts_for(entry, recipe, dims)
      front = materials.is_a?(Hash) ? (materials[:front] || materials['front']) : nil
      child = Builder.build(model, spec, style, front, opts)
      overhead = entry['overhead_storage']
      if child && overhead.is_a?(Hash)
        top_spec = {
          category: 'Wall', width: entry['width_mm'], height: overhead['height_mm'],
          depth: overhead['depth_mm'], front: :door, drawers: 0, plinth_h: 0,
          name: "#{entry['id']} Overhead Storage"
        }
        top_opts = opts.merge(shelves: 0, drawers: 0, countertop: false, sink: false,
                              plinth: false, layout_worktop: false, external_worktop: false,
                              doors: entry['width_mm'].to_f > 450.0 ? 'double' : 'single')
        top = Builder.build(model, top_spec, style, front, top_opts)
        raise "Could not build overhead storage for #{entry['id']}." unless top
        top.set_attribute(Builder::ADICT, ADICT_ROLE, 'overhead_storage')
        offset = entry['depth_mm'].to_f - overhead['depth_mm'].to_f - overhead['rear_clearance_mm'].to_f
        instance = child.entities.add_instance(top, Geom::Transformation.translation(
          [0, offset * Builder::MM, entry['height_mm'].to_f * Builder::MM]
        ))
        instance.name = 'Overhead Storage' if instance.respond_to?(:name=)
        child.set_attribute(Builder::ADICT, 'overhead_storage', JSON.generate(overhead))
        Builder.tag_opencutlist_materials(child)
      end
      child
    end

    def spec_for(entry, dims)
      {
        category: category_for(entry),
        kind: entry['kind'],
        width: entry['width_mm'],
        height: entry['height_mm'],
        depth: entry['depth_mm'],
        front: entry['front'].to_sym,
        blind_door_width: if entry['front'].to_s == 'blind'
                            entry['blind_door_width_mm'] ||
                              (entry['level'].to_s == 'wall' ? 400.0 : nil)
                          end,
        product_model: entry['product_model'],
        blind_profile: entry['blind_profile'],
        system_depth: entry['system_depth_mm'],
        corner_projection: entry['corner_projection_mm'],
        frame_width: entry['frame_width_mm'],
        corner_setback: entry['corner_setback_mm'],
        cover_panel_stock_width: entry['cover_panel_stock_width_mm'],
        cover_panel_fixed_width: entry['cover_panel_fixed_width_mm'],
        filler_depth: entry['filler_depth_mm'],
        fitting_clearance: entry['fitting_clearance_mm'],
        body_depth: entry['body_depth_mm'],
        rail_depth: entry['rail_depth_mm'],
        clearance_width: entry['clearance_width_mm'],
        shelf_width: entry['shelf_width_mm'],
        shelf_depth: entry['shelf_depth_mm'],
        rows: entry['rows'],
        drawers: entry['drawers'],
        drawer_profile: entry['drawer_profile'],
        wall: entry['level'] == 'wall',
        plinth_h: entry['level'] == 'wall' ? 0 : dims['plinth_height_mm'],
        name: entry['id']
      }
    end

    # Map 10.7: `kind` is the planning role and `category` is the manufacturing
    # family. The recipe carries the role, so the family is derived here rather
    # than stored twice.
    def category_for(entry)
      case entry['level']
      when 'tall' then 'Tall'
      when 'wall'
        # The legacy `corner` kind is the retired L/carousel family. The
        # automatic wall blind corner is a normal Wall cabinet whose `blind`
        # front dispatches Builder's blind-return family.
        entry['kind'] == 'corner' ? 'Corner' : 'Wall'
      else
        entry['kind'] == 'corner' ? 'Corner' : 'Base'
      end
    end

    # The recipe owns the complete resolved Builder option bag. JSON object
    # keys are strings, while Builder's hot path uses symbol keys, so convert
    # only this shallow option map at the assembly boundary. Nested finish
    # slot hashes remain untouched and are still accepted by the finish code.
    def recipe_builder_options(recipe)
      settings = recipe.is_a?(Hash) ? (recipe['build_settings'] || {}) : {}
      raw = settings['builder_options'] || settings[:builder_options]
      return {} unless raw.is_a?(Hash)

      raw.each_with_object({}) do |(key, value), result|
        result[key.to_s.to_sym] = value
      end
    end

    def opts_for(entry, recipe, dims)
      sink = entry['kind'] == 'sink'
      tall = entry['level'] == 'tall'

      opts = recipe_builder_options(recipe).merge(
        shelves: entry['shelves'],
        drawers: entry['drawers'],
        countertop: countertop?(entry, recipe),
        # A seamless Auto/freeform root owns the physical slab. Keep this
        # separate from layout_worktop: the latter is also true for legacy
        # per-module layouts because it supplies the upstand datum.
        external_worktop: entry['level'] == 'base' &&
                          seamless_worktop?(recipe),
        # Even in seamless mode the base band has a run-owned worktop. Builder
        # needs that fact only to seat an optional upstand at the correct datum;
        # it must not grow a second per-module slab.
        layout_worktop: entry['level'] == 'base',
        sink: sink,
        panel_thickness: dims['carcass_thickness_mm'],
        front_thickness: dims['front_thickness_mm'],
        # Module worktops and the root corner slab must share one thickness, so
        # both read it from the recipe rather than the live construction opts.
        countertop_thickness: dims['worktop_thickness_mm']
      )
      # Explicit cabinet menu profiles override a kitchen-wide option.
      opts[:drawer_profile] = entry['drawer_profile'] unless entry['drawer_profile'].nil?
      opts[:hinge] = entry['hinge'] unless entry['hinge'].nil?
      opts[:doors] = entry['doors'] unless entry['doors'].nil?
      opts[:corner_run_depth] = dims['wall_cabinet_depth_mm'] if entry['corner_profile'].to_s == 'square_wall_600_v1'

      # A right-click Open/Close command is cabinet-local. Explicit zero is a
      # real override, so test nil rather than truthiness here.
      opts[:open] = entry['open'] unless entry['open'].nil?

      finishing = entry['finishing_parts']
      if finishing.is_a?(Hash)
        opts[:left_side_panel] = finishing['left_side']
        opts[:right_side_panel] = finishing['right_side']
        opts[:finish_panel_thickness] = finishing['panel_thickness_mm']
        opts[:upstand] = finishing['upstand']
        opts[:upstand_height] = finishing['upstand_height_mm']
        opts[:upstand_thickness] = finishing['upstand_thickness_mm']
      end

      opts.delete(:cooktop_model)
      opts.delete('cooktop_model')
      cooktop = entry['cooktop_model']
      if cooktop.is_a?(Hash) && cooktop['id']
        opts[:cooktop_model] = cooktop['id']
        # LayoutBuilder attaches the purchased product after the leaf is built
        # so it follows the managed module through reflow. Builder still owns
        # the worktop opening and oven clearance, but must not add a second hob.
        opts[:defer_cooktop_hardware] = true
      end

      # A hood host is still built by Builder as a normal Wall cabinet so the
      # selected finish/front style stays authoritative. The registered model
      # travels only as an attachment reference and causes Builder to nest the
      # purchased Hood Hardware component at the correct host position.
      hood = entry['hood_model']
      opts[:hood_model] = hood['id'] if hood.is_a?(Hash) && hood['id']

      # Appliance housings remain cabinets; appliance_model chooses which fixed
      # purchased product Builder nests in the opening. Resolve aliases at this
      # boundary so the stamped leaf always carries the canonical ID.
      appliance = entry['appliance_model']
      if %w[oven refrigeration].include?(entry['kind']) &&
         appliance.is_a?(Hash) && appliance['id']
        resolved = C.resolve_model(appliance['id'])
        opts[:appliance_model] = resolved.nil? ? appliance['id'] : resolved['id']
      end

      if sink
        opts[:sink_model] = sink_model_for(entry, recipe)
      end

      # A corner unit's exposed door strip is its own size minus the CARCASS
      # depth of the runs beside it. Those runs are this layout's, not the
      # catalog's assumed 600, so the real band depth has to travel with it.
      if entry['kind'] == 'corner'
        opts[:corner_run_depth] =
          Float(entry['level'].to_s == 'wall' ? dims['wall_cabinet_depth_mm'] :
                dims['cabinet_depth_mm']) - Float(dims['front_thickness_mm'])
      end

      if entry['kind'] == 'blind_corner' && %w[left right].include?(entry['handedness'].to_s)
        opts[:hinge] = entry['handedness'].to_s
      end
      if wall_blind_corner_unit?(entry) &&
         entry['blind_profile'].to_s == Builder::WALL_BLIND_CORNER_PROFILE
        opts[:wall_corner_neighbor_depth] =
          Float(dims['wall_cabinet_depth_mm'] || entry['depth_mm'])
      end

      opts[:plinth] = false if tall == false && entry['level'] == 'wall'
      if %w[freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595]
         .include?(entry['front'].to_s)
        # The recipe width is the installed planning slot (appliance plus
        # ventilation gaps). Builder keeps the physical product definition at
        # its published width and centres its instance inside this envelope.
        opts[:fixed_slot_width_mm] = entry['width_mm']
      end
      opts
    end

    # Resolve a sink once for both the nested fixture and the root-owned slab.
    # Planner-created entries carry apron_ceramic as a portable fallback, while
    # the context-menu action marks a deliberate module override. Duplicating
    # this precedence in the cutout path previously let a quartz fixture and a
    # ceramic opening disagree after a global sink change.
    def sink_model_for(entry, recipe)
      fixture = entry.is_a?(Hash) ? entry['fixture_model'] : nil
      fixture_id = fixture['id'] if fixture.is_a?(Hash)
      explicit = fixture.is_a?(Hash) &&
                 fixture['source'].to_s == 'module_override'
      global_id = recipe_builder_options(recipe)[:sink_model]
      model_id = if explicit
                   fixture_id.nil? || fixture_id.to_s.empty? ? global_id : fixture_id
                 elsif global_id.nil? || global_id.to_s.empty?
                   fixture_id
                 else
                   global_id
                 end
      resolved = model_id.nil? ? nil : C.resolve_model(model_id)
      resolved.nil? ? model_id : resolved['id']
    end

    # The managed root owns the worktop (map 5.5), so modules do not each grow
    # their own. Milestone 1 keeps the v1 behaviour of a per-module countertop
    # for base cabinets until the root-owned worktop lands with the topology
    # surfaces in milestone 5; the recipe already records the intended owner.
    #
    # `seamless_worktop` opts into the root-owned form: modules build no local
    # slab and WorktopPlanner emits one physical slab per compatible supported
    # span, removing cabinet-boundary seams without crossing tall appliances.
    def countertop?(entry, recipe = nil)
      entry['level'] == 'base' && !seamless_worktop?(recipe || {})
    end

    def takeoff_at_start(recipe, run, level)
      recipe['joins'].each do |join|
        body = join['levels'][level]
        next if body.nil?

        value = body['takeoff_mm'][run['id']]
        next if value.nil?
        next unless join['run_ends'][run['id']] == 'start'

        return value
      end
      0.0
    end

    def index_modules(recipe)
      result = {}
      recipe['modules'].each { |entry| result[entry['id']] = entry }
      result
    end

    # =========================================================================
    # Live-position sync
    # =========================================================================

    # The recipe packs every level's modules end to end in
    # module_ids_start_to_end order, so a rebuild puts each cabinet back where
    # the recipe says. A user who rearranged cabinets with SketchUp's Move tool
    # would lose that work on the next managed edit. Before rebuilding, read
    # the live module instances under `root` and reorder each level (each wall
    # span separately, since spans are filled independently) to match where
    # the cabinets now stand along the run.
    #
    # Returns { changed: Boolean, drifted: [module ids], offsets_mm: {} }.
    # `drifted` lists cabinets that will not land where they stand even after
    # reordering — slid off the packed line, pulled out from the wall, lifted,
    # or moved to another run. The rebuild snaps them into the lineup.
    # `recipe` is mutated in place.
    def sync_module_order_from_instances(root, recipe)
      result = { changed: false, drifted: [], offsets_mm: {} }
      return result unless root && root.respond_to?(:definition) &&
                           recipe.is_a?(Hash) && recipe['runs'].is_a?(Array) &&
                           recipe['modules'].is_a?(Array)

      modules = index_modules(recipe)
      live = live_module_instances(root)
      return result if live.empty?

      recipe['runs'].each do |run|
        levels = run['levels']
        next unless levels.is_a?(Hash)

        base = levels['base']
        if base.is_a?(Hash) && base['module_ids_start_to_end'].is_a?(Array)
          start = takeoff_at_start(recipe, run, 'base')
          sync_level_group(recipe, run, modules, live, base, [[start, nil]], 0.0, result)
        end
        wall = levels['wall']
        next unless wall.is_a?(Hash) && wall['module_ids_start_to_end'].is_a?(Array) &&
                    wall['spans_mm'].is_a?(Array)

        spans = wall['spans_mm'].map { |span| [Float(span[0]), Float(span[1])] }
        sync_level_group(recipe, run, modules, live, wall, spans,
                         Float(wall['mount_height_mm']), result)
      end
      result
    end

    # A deep copy of `recipe` whose levels follow the order the cabinets now
    # stand in under `root`. The hand arrangement replaces the stored lineup
    # outright: nothing of the old order survives into the rebuild, and no
    # cabinet is re-offset afterwards, so the cabinets and the run-owned
    # worktop are both built from this one recipe.
    #
    # The copy is NOT validated. A hand order can break a rule that the
    # planner has to re-plan around (LayoutPlanner.adopt_live_order); this
    # module never calls the planner (map 10.2), so callers do that step.
    # Returns [recipe copy, sync result].
    def live_ordered_recipe(root, recipe)
      synced = JSON.parse(JSON.generate(recipe))
      sync = sync_module_order_from_instances(root, synced)
      offsets = sync[:offsets_mm] || {}
      unless offsets.empty?
        detail = offsets.map { |id, mm| "#{id} #{mm.round} mm" }.join(', ')
        KitchenCrafter.log_debug("[Kitchen Crafter] cabinets snapped back into the kitchen line: #{detail}")
      end
      [synced, sync]
    end

    # Module id => the cabinet instance carrying it. A filler strip's separate
    # worktop piece is stamped with the same id; the cabinet itself wins.
    def live_module_instances(root)
      found = {}
      root.definition.entities.each do |entity|
        next unless entity.respond_to?(:get_attribute) && entity.respond_to?(:transformation)

        id = entity.get_attribute(Builder::ADICT, MODULE_ID_ATTRIBUTE)
        next if id.nil? || id.to_s.empty?

        current = found[id.to_s]
        found[id.to_s] = entity if current.nil? || live_worktop_piece?(current)
      end
      found
    end

    def live_worktop_piece?(entity)
      definition = entity.respond_to?(:definition) ? entity.definition : nil
      definition && definition.respond_to?(:get_attribute) &&
        definition.get_attribute(Builder::ADICT, ADICT_ROLE).to_s == 'worktop'
    end

    # Walk one level exactly as populate_base/populate_wall do. `spans` is a
    # list of [start, end] cursors; the base level is one open-ended span.
    def sync_level_group(recipe, run, modules, live, level, spans, elevation, result)
      ids = level['module_ids_start_to_end']
      groups = split_ids_into_spans(ids, modules, spans)
      return if groups.nil?

      reordered = []
      groups.each_with_index do |group, index|
        start = spans[index][0]
        ordered = live_packed_order(group, modules, live, run, start)
        # Corner units are fixed to the run ends; never let a sort move one.
        corner_moved = ordered.each_with_index.any? do |id, position|
          entry = modules[id] || modules[id.to_s]
          entry && run_corner_entry?(entry) && group[position] != id
        end
        ordered = group if corner_moved
        reordered.concat(ordered)
        record_drift(recipe, run, modules, live, ordered, start, elevation, result)
      end
      return if reordered == ids

      level['module_ids_start_to_end'] = reordered
      result[:changed] = true
    end

    # The left-to-right order the user has actually built. Cabinets stand where
    # they were moved; an open gap has no cabinet of its own (at most an
    # unmoved worktop piece), so it cannot be dragged. It fills whichever
    # free interval the moved cabinets left behind instead: drag a cabinet
    # into a gap and the gap takes the slot the cabinet vacated. An unmoved
    # layout packs back to exactly its stored order.
    def live_packed_order(group, modules, live, run, start)
      slots = slot_positions(group, modules, start)
      anchored = []
      floating = []
      group.each_with_index do |id, position|
        entry = modules[id] || modules[id.to_s]
        instance = live[id.to_s]
        if entry && open_gap?(entry)
          floating << id
        elsif instance && entry && !run_corner_entry?(entry)
          anchored << [live_along_mm(run, instance), position, id]
        else
          width = entry ? Float(entry['width_mm']) : 0.0
          anchored << [slots[position] - (width / 2.0), position, id]
        end
      end
      anchored.sort_by! { |left, position, _id| [left, position] }

      width_of = lambda do |id|
        entry = modules[id] || modules[id.to_s]
        entry ? Float(entry['width_mm']) : 0.0
      end
      order = []
      cursor = Float(start)
      anchored.each do |left, _position, id|
        loop do
          free = left - cursor
          fit = floating.index do |gap|
            width_of.call(gap) <= free + LIVE_DRIFT_TOLERANCE_MM
          end
          break if fit.nil?

          gap = floating.delete_at(fit)
          order << gap
          cursor += width_of.call(gap)
        end
        order << id
        cursor = [cursor, left].max + width_of.call(id)
      end
      order.concat(floating)
    end

    # Group the ids by the span populate_wall would fill with them. Returns nil
    # when the recipe's widths do not walk cleanly, so an unusual layout is
    # left exactly as stored.
    def split_ids_into_spans(ids, modules, spans)
      return [ids.dup] if spans.length == 1 && spans[0][1].nil?

      remaining = ids.dup
      groups = spans.map do |span|
        cursor = span[0]
        group = []
        while cursor < span[1] - 0.001 && !remaining.empty?
          entry = modules[remaining.first] || modules[remaining.first.to_s]
          return nil unless entry

          group << remaining.shift
          cursor += Float(entry['width_mm'])
        end
        group
      end
      remaining.empty? ? groups : nil
    end

    # Left edge of each module along the run when packed in `ids` order.
    def slot_positions(ids, modules, start)
      cursor = Float(start)
      ids.map do |id|
        entry = modules[id] || modules[id.to_s]
        left = cursor
        cursor += Float(entry['width_mm']) if entry
        left + (entry ? Float(entry['width_mm']) / 2.0 : 0.0)
      end
    end

    # The distance of an instance's insertion point along its run, in mm.
    def live_along_mm(run, instance)
      origin = run['origin_mm'] || [0, 0]
      direction = run['direction'] || [1, 0]
      point = instance.transformation.origin.to_a
      mm = Builder::MM
      ((point[0].to_f / mm) - Float(origin[0])) * Float(direction[0]) +
        ((point[1].to_f / mm) - Float(origin[1])) * Float(direction[1])
    end

    # Hand placement with SketchUp's Move tool is rarely exact, and a rebuild
    # snapping a cabinet a few millimetres back into line is what the user
    # wants. It is also how far an open gap may overhang the space it fills.
    LIVE_DRIFT_TOLERANCE_MM = 30.0

    # After reordering, every ordinary cabinet should sit where the rebuild
    # will put it. Anything further than the tolerance away was moved in a way
    # the lineup cannot represent, and will be snapped into the line.
    def record_drift(recipe, run, modules, live, ids, start, elevation, result)
      dims = (recipe['build_settings'] || {})['resolved_dimensions'] || {}
      cursor = Float(start)
      ids.each do |id|
        entry = modules[id] || modules[id.to_s]
        next unless entry

        instance = live[id.to_s]
        if instance && !run_corner_entry?(entry) && !open_gap?(entry)
          level_elevation = entry['level'].to_s == 'wall' ?
            wall_module_elevation(entry, elevation, dims) : elevation
          slot = run_transform(run, cursor, level_elevation, depth_offset_mm(entry, run))
          expected = slot.origin.to_a
          actual = instance.transformation.origin.to_a
          gap = Math.sqrt((0..2).inject(0.0) do |sum, axis|
            sum + ((expected[axis].to_f - actual[axis].to_f)**2)
          end)
          gap_mm = gap / Builder::MM
          if gap_mm > LIVE_DRIFT_TOLERANCE_MM
            result[:drifted] << id.to_s
            result[:offsets_mm][id.to_s] = gap_mm
          end
        end
        cursor += Float(entry['width_mm'])
      end
    end

    def run_corner_entry?(entry)
      corner_unit?(entry) || blind_corner_unit?(entry) ||
        wall_corner_unit?(entry) || wall_blind_corner_unit?(entry)
    end

    # =========================================================================
    # Persistence
    # =========================================================================

    # The recipe is the authoritative record, so it is stamped verbatim. The
    # validation report is deliberately NOT stamped: map 10.2 requires it to be
    # recomputed, and warns that cached warnings go stale.
    def stamp(root, recipe)
      root.set_attribute(Builder::ADICT, 'category', recipe['category'])
      root.set_attribute(Builder::ADICT, ADICT_ROLE, 'root')
      root.set_attribute(Builder::ADICT, SCHEMA_ATTRIBUTE, recipe['schema_id'])
      root.set_attribute(Builder::ADICT, VERSION_ATTRIBUTE, recipe['recipe_version'])
      root.set_attribute(Builder::ADICT, RECIPE_ATTRIBUTE, JSON.generate(recipe))
      root.set_attribute(Builder::ADICT, 'width', total_width(recipe))
      root.set_attribute(Builder::ADICT, 'name', recipe['name'])
    end

    def total_width(recipe)
      recipe['runs'].map { |run| run['clear_length_mm'].to_f }.max.to_f
    end

    # Reads the stored recipe back off a managed root. Returns nil when the
    # settings are not a managed Auto layout.
    def recipe_from_settings(settings)
      return nil unless managed_settings?(settings)

      stored = C.value_of(settings, RECIPE_ATTRIBUTE)
      return nil if stored.nil?

      # Loading a placed managed root for edit is also an upgrade boundary. The
      # migration is intentionally recipe-scoped, so a standalone catalog
      # Corner component can never be converted here.
      migrated = LayoutMigration.migrate_faulty_l_corner(stored)
      migrated = KitchenSets.align_upper_depths(migrated) if defined?(KitchenSets)
      LayoutRecipe.parse(migrated)
    end

    def managed_settings?(settings)
      return false unless settings.is_a?(Hash)

      role = C.value_of(settings, ADICT_ROLE).to_s
      NESTED_ROLES.include?(role)
    end

    def managed_root_settings?(settings)
      settings.is_a?(Hash) && C.value_of(settings, ADICT_ROLE).to_s == 'root'
    end

    # =========================================================================
    # Rebuild
    # =========================================================================

    # Rebuilds from a recipe without ever regenerating it. A failed rebuild
    # leaves the existing definition untouched (map 10.5 step 10).
    def rebuild(model, _existing, recipe, materials = nil)
      normalized = LayoutRecipe.parse(recipe)
      replacement = build(model, normalized, materials)
      return nil if replacement.nil?

      replacement
    end

    # A definition-wide rebuild is correct only after the selected root has been
    # isolated from copies the user did not select. Returning the live definition
    # after make_unique is important because SketchUp changes it on the instance.
    def isolate_selected_root_definition(instance, manage_operation = true)
      definition = instance.definition
      instances = definition.respond_to?(:instances) ? definition.instances : []
      needs_isolation = instances.respond_to?(:length) && instances.length > 1 &&
                        instance.respond_to?(:make_unique)
      return definition unless needs_isolation

      model = if instance.respond_to?(:model)
                instance.model
              elsif defined?(Sketchup) && Sketchup.respond_to?(:active_model)
                Sketchup.active_model
              end
      operation_open = false
      if manage_operation && model && model.respond_to?(:start_operation)
        model.start_operation('Isolate Kitchen Layout', true)
        operation_open = true
      end
      instance.make_unique
      model.commit_operation if operation_open
      instance.definition
    rescue StandardError
      model.abort_operation if operation_open && model.respond_to?(:abort_operation)
      raise
    end

    # Milestone 6: replace a placed layout with a rebuild while every instance
    # keeps its transform. The order is transactional in effect: the recipe is
    # parsed first (raising before anything exists), the replacement is built
    # completely, and only then are the old instances swapped and the old root
    # removed. A failure at any earlier point leaves the placed layout as it
    # was.
    #
    # Child module definitions are deliberately NOT purged: Builder shares
    # definitions across equivalent parts by cache signature, so a module
    # definition may be serving other assemblies. Direct callers get one atomic
    # undo step by default; command callbacks already inside a larger operation
    # pass false to keep ownership explicit and avoid nested operations.
    def rebuild_in_place(model, old_definition, recipe, materials = nil,
                         manage_operation = true)
      operation_open = false
      if manage_operation
        raise 'No active SketchUp model.' unless model

        model.start_operation('Rebuild Kitchen Layout', true)
        operation_open = true
      end
      replacement = rebuild(model, old_definition, recipe, materials)
      unless replacement
        if operation_open
          model.abort_operation rescue KitchenCrafter.swallow('layout_builder.rb:1651')
          operation_open = false
        end
        return nil
      end

      swap_instances(model, old_definition, replacement)
      remove_definition(model, old_definition)
      if operation_open
        model.commit_operation
        operation_open = false
      end
      replacement
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('layout_builder.rb:1666')
      end
      puts "[Kitchen Crafter] auto layout rebuild failed: #{e.message}"
      nil
    end

    def swap_instances(model, old_definition, replacement)
      instances = old_definition.respond_to?(:instances) ? old_definition.instances.to_a : []
      instances.each do |instance|
        # The old instance's own parent is authoritative - the replacement must
        # land exactly where the original lived, not in whatever context the
        # user happens to have open for editing.
        holder = instance.respond_to?(:parent) ? instance.parent : nil
        entities = if holder.respond_to?(:add_instance)
                     holder
                   elsif holder.respond_to?(:entities)
                     holder.entities
                   else
                     model.active_entities
                   end
        replacement_instance = entities.add_instance(replacement, instance.transformation)
        copy_instance_metadata(instance, replacement_instance)
        # A locked source cannot be erased through every supported SketchUp
        # version. Its replacement already owns the original locked state, so
        # unlock only the obsolete occurrence immediately before removing it.
        if instance.respond_to?(:locked?) && instance.locked? &&
           instance.respond_to?(:locked=)
          instance.locked = false
        end
        instance.erase! if instance.respond_to?(:erase!)
      end
    end

    # A managed rebuild replaces the ComponentInstance as well as its definition.
    # Preserve ordinary SketchUp instance state (tag/layer, visibility, lock,
    # material and shadow behavior) together with the deliberately instance-owned
    # Kitchen Crafter notes and swing override.
    def copy_instance_metadata(source, target)
      INSTANCE_STATE_PROPERTIES.each do |reader, writer|
        copy_instance_property(source, target, reader, writer)
      end
      if source.respond_to?(:get_attribute) && target.respond_to?(:set_attribute)
        INSTANCE_METADATA_KEYS.each do |key|
          begin
            value = source.get_attribute(Builder.adict_for(source), key, nil)
            target.set_attribute(Builder::ADICT, key, value) unless value.nil?
          rescue StandardError
            KitchenCrafter.report_rescue('layout_builder.rb:1419')
            nil
          end
        end
      end
      if source.respond_to?(:attribute_dictionaries) && source.attribute_dictionaries
        source.attribute_dictionaries.each do |dict|
          next if [Builder::ADICT, Builder::LEGACY_ADICT, 'SU_InstanceSet', 'SU_DefinitionSet'].include?(dict.name)
          dict.each_pair { |key, value| target.set_attribute(dict.name, key, value) }
        end
      end
      # Lock last: some SketchUp releases reject other property writes to an
      # already locked Drawingelement.
      copy_instance_property(source, target, :locked?, :locked=)
      target
    end

    def copy_instance_property(source, target, reader, writer)
      return unless source.respond_to?(reader) && target.respond_to?(writer)

      target.public_send(writer, source.public_send(reader))
    rescue StandardError
      KitchenCrafter.report_rescue('layout_builder.rb:1435')
      nil
    end

    def remove_definition(model, definition)
      definitions = model.respond_to?(:definitions) ? model.definitions : nil
      return unless definitions.respond_to?(:remove)

      definitions.remove(definition)
    rescue StandardError
      KitchenCrafter.report_rescue('layout_builder.rb:1445')
      nil
    end

    # The Auto tab's edit payload: the controls that produced a stored recipe,
    # recovered from provenance so the dialog can show what the user chose.
    # `live_recipe`, when given, replaces the stamped recipe: it is the placed
    # kitchen with the cabinets the user rearranged with the Move tool
    # already adopted (Main.recipe_with_live_arrangement), so the
    # Configurator and its Update start from what is in the model.
    def edit_payload(settings, live_recipe = nil)
      recipe = live_recipe.is_a?(Hash) ? live_recipe : recipe_from_settings(settings)
      return nil if recipe.nil?

      runs = recipe['runs'] || []
      source_run = lambda do |source, fallback|
        runs.detect do |run|
          (run['source_run_id'] || run['input_run_id'] || run['id']).to_s == source
        end || fallback
      end
      label = recipe['display_label'].to_s
      g_shape = label == 'g'
      u_shape = label == 'u'
      galley_shape = label == 'galley'
      picked_geometry = (recipe['room_input'] || {})['mode'].to_s == 'picked_run_edges'
      output_run = lambda { |id| runs.detect { |run| run['id'].to_s == id.to_s } }
      run_a = source_run.call('A', runs[0])
      run_b = source_run.call('B', runs[1])
      run_c = source_run.call('C', runs[2])
      run_d = source_run.call('D', runs[3])
      if g_shape && !picked_geometry
        # Typed G inputs have stable source roles even when U planning assigns
        # output A/C by work-center role and swaps their order.
        run_length = run_b
        leg_b = run_a
        leg_c = run_c
        peninsula = run_d
      elsif u_shape || g_shape
        # Picked U/G output ids are semantic even when source ids arrived in a
        # different order: B is the back, A/C are the two arms, and P is G's
        # peninsula.
        run_length = output_run.call('B') || run_b
        leg_b = output_run.call('A') || run_a
        leg_c = output_run.call('C') || run_c
        peninsula = g_shape ? (output_run.call('P') || run_d) : nil
      else
        run_length = run_a
        leg_b = run_b
        leg_c = nil
        peninsula = nil
      end
      if galley_shape
        run_length = output_run.call('A') || runs[0]
        leg_b = output_run.call('B') || runs[1]
      end
      provenance = recipe['provenance'] || {}
      preferences = provenance['layout_preferences'] || {}
      requested_preferences = provenance['requested_layout_preferences']
      requested_preferences = {} unless requested_preferences.is_a?(Hash)
      sink_leg = requested_preferences['sink_leg'].to_s
      sink_leg = 'auto' unless %w[auto short long].include?(sink_leg)
      base_storage_front = requested_preferences['base_storage_front']
      base_storage_front = preferences['base_storage_front'] if base_storage_front.nil?
      base_storage_front = base_storage_front.to_s
      base_storage_front = 'drawers' unless
        %w[drawers doors drawer_door].include?(base_storage_front)
      tall_policy_present = requested_preferences.key?('tall_cabinet_policy') ||
                            preferences.key?('tall_cabinet_policy')
      tall_type_present = requested_preferences.key?('tall_cabinet_type') ||
                          preferences.key?('tall_cabinet_type')
      tall_cabinet_policy = requested_preferences['tall_cabinet_policy'] ||
                            preferences['tall_cabinet_policy']
      tall_cabinet_type = requested_preferences['tall_cabinet_type'] ||
                          preferences['tall_cabinet_type']
      tall_cabinet_policy = tall_cabinet_policy.to_s
      tall_cabinet_type = tall_cabinet_type.to_s
      tall_cabinet_policy = 'omit' unless %w[auto include omit].include?(tall_cabinet_policy)
      tall_cabinet_type = 'oven_micro' unless %w[regular oven oven_micro].include?(tall_cabinet_type)
      unless tall_policy_present && tall_type_present
        authored_tall = (recipe['modules'] || []).detect do |entry|
          entry['level'].to_s == 'tall' && entry['kind'].to_s != 'refrigeration'
        end
        unless authored_tall.nil?
          tall_cabinet_policy = 'include' unless tall_policy_present
          if !tall_type_present
            tall_cabinet_type = if authored_tall['front'].to_s == 'oven_micro'
                                  'oven_micro'
                                elsif authored_tall['front'].to_s == 'oven_housing' ||
                                      authored_tall['kind'].to_s == 'oven'
                                  'oven'
                                else
                                  'regular'
                                end
          end
        end
      end
      build_settings = recipe['build_settings'] || {}
      builder_options = build_settings['builder_options'] || {}
      fridge_model = preferences['fridge_model'].to_s
      refrigerators = (recipe['modules'] || []).select do |entry|
        entry['kind'].to_s == 'refrigeration'
      end
      fixed_fridge = refrigerators.detect do |entry|
        %w[freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595]
          .include?(entry['front'].to_s)
      end
      integrated_fridges = refrigerators.select do |entry|
        entry['front'].to_s == 'fridge_freezer'
      end
      # The exact module list owns an edited Configurator document. A manual
      # refrigerator replacement may intentionally differ from the older
      # recommendation provenance, so edit/save controls must describe the
      # product that is actually present.
      fridge_model = if fixed_fridge
                       C.fixed_fridge_spec_for_front(fixed_fridge['front'])['module_model']
                     elsif integrated_fridges.length > 1
                       'integrated_fridge_freezer_1200'
                     elsif integrated_fridges.length == 1
                       LayoutContract::DEFAULT_FRIDGE_MODEL
                     elsif C.fridge_model?(fridge_model)
                       fridge_model
                     else
                       LayoutContract::DEFAULT_FRIDGE_MODEL
                     end

      {
        'workflow' => 'auto',
        'name' => recipe['name'],
        'display_label' => recipe['display_label'],
        'recipe' => recipe,
        'shape' => %w[l g u galley].include?(label) ? label : 'straight',
        'run_length' => run_length.nil? ? 0 : run_length['clear_length_mm'],
        'leg_b_length' => leg_b.nil? ? 0 : leg_b['clear_length_mm'],
        'leg_c_length' => leg_c.nil? ? 0 : leg_c['clear_length_mm'],
        'peninsula_length' => peninsula.nil? ? 0 : peninsula['clear_length_mm'],
        'seed' => provenance['request_seed'] || 1,
        'planning_profile' => C.value_of(builder_options, 'planning_profile') || 'nkba_public',
        'cooks' => C.value_of(builder_options, 'cooks') || 'one',
        'fridge_side' => preferences['fridge_side'] || LayoutContract::DEFAULT_FRIDGE_SIDE,
        'fridge_model' => fridge_model,
        'sink_selection' => requested_preferences['sink_selection'] ||
                            preferences['sink_selection'] || 'auto',
        'sink_gap' => preferences['sink_gap'] || 'one_cabinet',
        'tall_cabinet_policy' => tall_cabinet_policy,
        'tall_cabinet_type' => tall_cabinet_type,
        'sink_leg' => sink_leg,
        'cooking_leg' => requested_preferences['cooking_leg'] ||
                         preferences['cooking_leg'] || 'auto',
        'feng_shui' => preferences['feng_shui'],
        'oven_sink_gap' => 'one_cabinet',
        'hood_type' => requested_preferences['hood_type'] ||
                       preferences['hood_type'] || 'integrated',
        'dishwasher_policy' => requested_preferences['dishwasher_policy'] ||
                               preferences['dishwasher_policy'] || 'auto',
        'layout_priority' => requested_preferences['layout_priority'] ||
                             preferences['layout_priority'] || 'balanced',
        'corner_access' => requested_preferences['corner_access'] ||
                           preferences['corner_access'] || 'auto',
        'base_storage_front' => base_storage_front
      }
    end

    # =========================================================================
    # Failure handling
    # =========================================================================

    def cleanup(model, root, created)
      entities = []
      entities << root unless root.nil?
      entities.concat(created)
      return if entities.empty?

      definitions = model.respond_to?(:definitions) ? model.definitions : nil
      return if definitions.nil? || !definitions.respond_to?(:remove)

      # begin/end inside the block is required: a bare `rescue` in a block body
      # is Ruby 2.6 syntax, and SketchUp 2017 parses this file as Ruby 2.2.
      entities.each do |definition|
        begin
          definitions.remove(definition)
        rescue StandardError
          KitchenCrafter.report_rescue('layout_builder.rb:1559')
          next
        end
      end
    end
  end
end

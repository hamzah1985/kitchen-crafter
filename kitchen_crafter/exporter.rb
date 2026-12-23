# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter — SketchUp Extension.

require 'sketchup'
require 'digest/sha2'
require 'json'   # rows parsing in cabinet_block — don't lean on main.rb's require
require 'csv'
require 'rexml/document'
require 'base64'
require 'zlib'
require 'tempfile'

module KitchenCrafter
  # 2D dimensioned-drawing export (kitchen-planner style).
  #
  # PHASE 0/1 spike: read the placed cabinets, cluster them into wall runs from
  # their instance transforms, and write a self-contained SVG (plan + one
  # elevation per run + a parts schedule) straight to disk. SVG is the cheap,
  # forgiving serializer that validates the clustering/projection/dimension math
  # visually — no HtmlDialog round-trip, no Pro/LayOut dependency, no model
  # mutation (read-only harvest). DXF/PDF are later phases off the SAME scene.
  #
  # Data sources (all already in the model):
  #   - Builder.settings_of(inst)  → full mm spec stamped on each cabinet
  #   - inst.transformation        → world placement / orientation / mirror
  #   - inst.definition.bounds     → true geometry footprint (transformed)
  module Export
    extend self

    IN2MM = 25.4              # SketchUp internal length is inches; spec is mm
    BACKLINE_SPLIT = 700.0    # same facing but >700mm apart in depth = separate run
    CARDINAL_TOL   = 0.5      # |normal| component below this = ambiguous facing
    EXPORT_DIALOG  = File.join(
      File.dirname(__FILE__.dup.force_encoding(::Encoding::UTF_8)),
      'html', 'export_dialog.html'
    ).freeze
    JPEG_SIGNATURE = [0xff, 0xd8].pack('C*').freeze
    PNG_SIGNATURE = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a].pack('C*').freeze
    BRAND_LOGO_MAX_BYTES = 4 * 1024 * 1024
    FREESTANDING_FRIDGE_836_FRONT = 'freestanding_fridge_836'.freeze
    FREESTANDING_FRIDGE_836_WIDTH_MM = 836.0
    FREESTANDING_FRIDGE_836_HEIGHT_MM = 1780.0
    FREESTANDING_FRIDGE_836_DEPTH_MM = 702.0
    FREESTANDING_FRIDGE_836_DOOR_PACK_MM = 92.0
    FREESTANDING_FRIDGE_836_CENTER_GAP_MM = 5.0
    FREESTANDING_FRIDGE_836_LOWER_DOOR_Z_MM = 32.0
    FREESTANDING_FRIDGE_836_LOWER_DOOR_HEIGHT_MM = 768.0
    FREESTANDING_FRIDGE_836_RAIL_HEIGHT_MM = 32.0
    FREESTANDING_FRIDGE_836_UPPER_DOOR_Z_MM = 832.0
    FREESTANDING_FRIDGE_836_UPPER_DOOR_HEIGHT_MM = 936.0
    FREESTANDING_FRIDGE_836_DISPLAY_X_MM = 455.0
    FREESTANDING_FRIDGE_836_DISPLAY_Z_MM = 1348.0
    FREESTANDING_FRIDGE_836_DISPLAY_WIDTH_MM = 44.0
    FREESTANDING_FRIDGE_836_DISPLAY_HEIGHT_MM = 226.0
    FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT =
      'freestanding_fridge_top_freezer_700'.freeze
    FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT =
      'freestanding_fridge_bottom_freezer_595'.freeze
    FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH_MM = 700.0
    FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT_MM = 1845.0
    FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH_MM = 725.0
    FREESTANDING_FRIDGE_TOP_FREEZER_700_SEAM_Z_MM = 1208.0
    FREESTANDING_FRIDGE_TOP_FREEZER_700_FREEZER_Z_MM = 1220.0
    FREESTANDING_FRIDGE_TOP_FREEZER_700_FREEZER_HEIGHT_MM = 590.0
    FREESTANDING_FRIDGE_TOP_FREEZER_700_FRIDGE_Z_MM = 28.0
    FREESTANDING_FRIDGE_TOP_FREEZER_700_FRIDGE_HEIGHT_MM = 1172.0
    FREESTANDING_COOKER_600_FRONT = 'freestanding_cooker_600'.freeze
    FREESTANDING_COOKER_600_WIDTH_MM = 600.0
    FREESTANDING_COOKER_600_HEIGHT_MM = 900.0
    FREESTANDING_COOKER_600_DEPTH_MM = 600.0
    FREESTANDING_COOKER_600_RENDERED_HEIGHT_MM = 916.0
    FREESTANDING_COOKER_600_CONTROL_Z_MM = 716.0
    FREESTANDING_COOKER_600_CONTROL_HEIGHT_MM = 106.0
    FREESTANDING_COOKER_600_DOOR_Z_MM = 250.0
    FREESTANDING_COOKER_600_DOOR_HEIGHT_MM = 470.0
    FREESTANDING_COOKER_600_DRAWER_Z_MM = 64.0
    FREESTANDING_COOKER_600_DRAWER_HEIGHT_MM = 172.0
    FREESTANDING_WASHING_MACHINE_600_FRONT =
      'freestanding_washing_machine_600'.freeze
    FREESTANDING_WASHING_MACHINE_600_WIDTH_MM = 600.0
    FREESTANDING_WASHING_MACHINE_600_HEIGHT_MM = 850.0
    FREESTANDING_WASHING_MACHINE_600_DEPTH_MM = 659.0
    FREESTANDING_WASHING_MACHINE_600_CABINET_DEPTH_MM = 575.0
    FREESTANDING_WASHING_MACHINE_600_DOOR_OPEN_DEGREES = 150.0
    FREESTANDING_WASHING_MACHINE_600_REAR_CLEARANCE_MM = 30.0
    FREESTANDING_WASHING_MACHINE_600_SIDE_CLEARANCE_MM = 20.0
    FREESTANDING_WASHING_MACHINE_600_TOP_CLEARANCE_MM = 20.0
    # The following facade coordinates are presentation geometry inferred from
    # the published product views. They describe the neutral Kitchen Crafter drawing, not
    # manufacturer-certified connection points.
    FREESTANDING_WASHING_MACHINE_600_CONTROL_Z_MM = 710.0
    FREESTANDING_WASHING_MACHINE_600_CONTROL_HEIGHT_MM = 125.0
    FREESTANDING_WASHING_MACHINE_600_DOOR_CENTER_X_MM = 300.0
    FREESTANDING_WASHING_MACHINE_600_DOOR_CENTER_Z_MM = 475.0
    FREESTANDING_WASHING_MACHINE_600_DOOR_OUTER_RADIUS_MM = 245.0
    FREESTANDING_WASHING_MACHINE_600_DOOR_GLASS_RADIUS_MM = 158.0
    FREESTANDING_WASHING_MACHINE_600_DOOR_HINGE_X_MM = 100.0
    FREESTANDING_WASHING_MACHINE_600_DOOR_LEAF_MM = 490.0
    # Manufacturer drawings publish the maximum planning envelope rather than
    # dimensioned rear utility outlet coordinates.
    FREESTANDING_WASHING_MACHINE_600_OPEN_LEFT_MM = 330.0
    FREESTANDING_WASHING_MACHINE_600_OPEN_FRONT_MM = 443.0
    WALL_MOUNTED_HOOD_598_FRONT = 'wall_mounted_hood_598'.freeze
    WALL_MOUNTED_HOOD_598_SLOT_WIDTH_MM = 600.0
    WALL_MOUNTED_HOOD_598_WIDTH_MM = 598.0
    WALL_MOUNTED_HOOD_598_HEIGHT_MM = 630.0
    WALL_MOUNTED_HOOD_598_DEPTH_MM = 471.0
    WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM = 167.0
    WALL_MOUNTED_HOOD_598_CHIMNEY_DEPTH_MM = 169.0
    WALL_MOUNTED_HOOD_598_CANOPY_HEIGHT_MM = 205.0
    WALL_MOUNTED_HOOD_598_FASCIA_HEIGHT_MM = 34.0
    BUILT_IN_DISHWASHER_598_FRONT = 'built_in_dishwasher_598'.freeze
    BUILT_IN_DISHWASHER_598_WIDTH_MM = 598.0
    BUILT_IN_DISHWASHER_598_HEIGHT_MM = 815.0
    BUILT_IN_DISHWASHER_598_DEPTH_MM = 550.0
    BUILT_IN_DISHWASHER_OPENING_WIDTH_MM = 600.0
    BUILT_IN_DISHWASHER_OPENING_HEIGHT_MM = 820.0
    BUILT_IN_DISHWASHER_OPENING_DEPTH_MM = 580.0
    UNDER_COUNTER_FRIDGE_FRONT = 'under_counter_fridge'.freeze
    UNDER_COUNTER_FRIDGE_WIDTH_MM = 595.0
    UNDER_COUNTER_FRIDGE_BODY_DEPTH_MM = 570.0
    UNDER_COUNTER_FRIDGE_OVERALL_DEPTH_MM = 615.0
    UNDER_COUNTER_FRIDGE_MIN_HEIGHT_MM = 820.0
    UNDER_COUNTER_FRIDGE_MAX_HEIGHT_MM = 890.0
    UNDER_COUNTER_FRIDGE_OPENING_WIDTH_MM = 600.0
    UNDER_COUNTER_FRIDGE_OPENING_DEPTH_MM = 580.0
    PULLOUT_WASTE_SORTING_600_FRONT =
      'pullout_waste_sorting_600'.freeze
    UNDER_SINK_WASTE_SORTING_600_FRONT =
      'under_sink_waste_sorting_600'.freeze
    WASTE_SORTING_FRONTS = [
      PULLOUT_WASTE_SORTING_600_FRONT,
      UNDER_SINK_WASTE_SORTING_600_FRONT
    ].freeze
    WASTE_SORTING_HOST_WIDTH_MM = 600.0
    WASTE_SORTING_MIN_HOST_HEIGHT_MM = 650.0
    UNDER_SINK_WASTE_SORTING_MIN_HOST_HEIGHT_MM = 710.0
    UNDER_SINK_WASTE_SORTING_MIN_BODY_HEIGHT_MM = 630.0
    WASTE_SORTING_MIN_HOST_DEPTH_MM = 597.0
    WASTE_SORTING_UTILITY_FRONT_HEIGHT_MM = 200.0
    WASTE_SORTING_BIN_HEIGHT_MM = 326.0
    WASTE_SORTING_40L_WIDTH_MM = 547.0
    WASTE_SORTING_40L_DEPTH_MM = 447.0
    WASTE_SORTING_20L_WIDTH_MM = 265.0
    WASTE_SORTING_20L_DEPTH_MM = 450.0
    UNDER_SINK_WASTE_REAR_SERVICE_MM = 100.0
    CARCASS_DEPTH_CATEGORIES = %w[Base Wall Tall Corner].freeze
    EXTERNAL_URL_PATTERN = %r{\Ahttps?://[^\s<>"']+\z}i.freeze

    class HarvestValidationError < StandardError
    end

    # A cabinet nested in a group/component has a local instance transform, while
    # drawings need its composed world transform. This lightweight occurrence
    # delegates metadata/definition access to the real entity and supplies world
    # bounds without modifying the model hierarchy.
    class CabinetOccurrence
      attr_reader :entity, :transformation, :occurrence_key

      def initialize(entity, transformation, occurrence_key)
        @entity = entity
        @transformation = transformation
        @occurrence_key = occurrence_key
      end

      def definition; @entity.definition; end
      def get_attribute(*args); @entity.get_attribute(*args); end
      def set_attribute(*args); @entity.set_attribute(*args); end
      def attribute_dictionary(*args); @entity.attribute_dictionary(*args); end
      def valid?; @entity.valid?; end
      def visible?; @entity.visible?; end
      def layer; @entity.layer; end
      def name; @entity.name; end
      def material; @entity.material; end

      def bounds
        source = definition.bounds
        world = Geom::BoundingBox.new
        8.times { |index| world.add(@transformation * source.corner(index)) }
        world
      end
    end

    def active_model_or_raise(action)
      model = Sketchup.active_model
      return model if model

      message = "Open a SketchUp model before #{action}."
      dialog_notice(message) if @export_dialog
      raise message
    end

    # ------------------------------------------------------------------------
    # Public entry — harvest the selection (or whole model), build the SVG,
    # ask where to save, write it, and report what was detected.
    # ------------------------------------------------------------------------
    def run
      show_export_dialog
    rescue StandardError => e
      puts "[Kitchen Crafter] export failed: #{e.message}\n#{Array(e.backtrace).first(8).join("\n")}"
      UI.messagebox("Export failed: #{e.message}")
    end

    def show_export_dialog
      if @export_dialog && @export_dialog.visible?
        @export_dialog.bring_to_front
        return
      end
      @export_dialog = UI::HtmlDialog.new(
        dialog_title: 'Export 2D Documentation', preferences_key: 'com.kitchencrafter.export',
        scrollable: false, resizable: true, width: 1120, height: 760,
        min_width: 820, min_height: 560, style: UI::HtmlDialog::STYLE_DIALOG
      )
      @export_dialog.add_action_callback('kcs_export_ready') do |_ctx|
        model = Sketchup.active_model
        unless model
          @export_dialog.execute_script(
            "window.KCSExport && KCSExport.error(#{'No active SketchUp model is available for export.'.to_json});"
          )
          next
        end
        selected = collect_cabinets(model, 'selected', true).size
        all = collect_cabinets(model, 'all', true).size
        project = if model && !model.path.to_s.empty?
                    File.basename(model.path, '.*')
                  else
                    ''
                  end
        @export_dialog.execute_script("window.KCSExport && KCSExport.init(#{JSON.generate(selected: selected, all: all, project: project, settings: load_project_settings)});")
      end
      @export_dialog.add_action_callback('kcs_export_preview') do |_ctx, options_json|
        begin
          records, runs, unit, opts, warnings = prepare_export(options_json, false)
          pages = build_print_pages(runs, records, unit, opts, warnings, true)
          html = build_print_html(pages, opts)
          path = write_print_preview(html)
          url = file_url(path)
          summary = "#{records.size} cabinet(s) · #{runs.size} wall run(s) · #{pages.size} page(s)"
          @export_dialog.execute_script("window.KCSExport && KCSExport.showPreview(#{url.to_json}, #{summary.to_json}, #{JSON.generate(warnings)});")
        rescue StandardError => e
          puts "[Kitchen Crafter] preview failed: #{e.message}\n#{Array(e.backtrace).first(8).join("\n")}"
          @export_dialog.execute_script("window.KCSExport && KCSExport.error(#{("Preview failed: #{e.message}").to_json});")
        end
      end
      @export_dialog.add_action_callback('kcs_export_svg') do |_ctx, options_json|
        export_svg(options_json)
      end
      @export_dialog.add_action_callback('kcs_export_pdf') do |_ctx, options_json|
        export_pdf(options_json)
      end
      @export_dialog.add_action_callback('kcs_export_bundle') do |_ctx, options_json|
        export_bundle(options_json)
      end
      @export_dialog.add_action_callback('kcs_export_dxf') { |_ctx, options_json| export_dxf(options_json) }
      @export_dialog.add_action_callback('kcs_export_batch') { |_ctx, options_json| export_batch(options_json) }
      @export_dialog.add_action_callback('kcs_export_save_settings') do |_ctx, options_json|
        save_project_settings(options_json)
        dialog_notice('Project export settings saved in the model.')
      end
      @export_dialog.add_action_callback('kcs_export_load_settings') do |_ctx|
        settings = load_project_settings
        @export_dialog.execute_script("window.KCSExport && KCSExport.applySettings(#{JSON.generate(settings)});") if settings
      end
      @export_dialog.add_action_callback('kcs_export_revision_baseline') do |_ctx, options_json|
        baseline_opts = parse_export_options(options_json)
        # A revision baseline is project-wide even when the preview is currently
        # showing selected cabinets. It also never needs expensive design images.
        baseline_opts['scope'] = 'all'
        baseline_opts['respect_visibility'] = false
        baseline_opts['include_images'] = false
        # A baseline must retain the cabinet references it snapshots. Ordinary
        # exports remain read-only, but this explicit baseline action is already
        # a model mutation and is the one place where stable refs are required.
        records, _runs, _unit, _opts, _warnings = prepare_export(
          JSON.generate(baseline_opts), true
        )
        save_revision_snapshot(records)
        dialog_notice("Revision baseline saved for #{records.size} cabinet(s).")
      end
      @export_dialog.add_action_callback('kcs_export_brand_logo') do |_ctx|
        path = UI.openpanel('Choose a company logo (SVG, PNG or JPEG)', '', 'Logo images|*.svg;*.png;*.jpg;*.jpeg||')
        approved = approve_brand_logo_path(path)
        if approved
          @export_dialog.execute_script("window.KCSExport && KCSExport.setBrandLogo(#{approved.to_json});")
        end
      end
      @export_dialog.set_on_closed { @export_dialog = nil }
      @export_dialog.set_file(EXPORT_DIALOG)
      @export_dialog.show
    end

    def parse_export_options(json)
      defaults = {
        'scope' => 'all', 'include_plan' => true, 'include_elevations' => true,
        'include_cover' => true, 'include_images' => true, 'include_sections' => true, 'include_details' => true,
        'include_countertops' => true, 'include_services' => true, 'include_installation' => true,
        'include_exploded' => false, 'include_fronts' => false, 'include_history' => false,
        'include_finishes' => true, 'include_cutlist' => false, 'include_hardware' => false,
        'include_notes' => true, 'show_context' => true, 'show_hatches' => true, 'respect_visibility' => true,
        'show_install_dims' => true, 'show_swings' => true, 'show_note_markers' => true, 'show_shelves' => true,
        'paper' => 'A4', 'orientation' => 'landscape', 'scale' => 'fit', 'units' => 'model',
        'template' => 'installer', 'drawing_style' => 'technical', 'dimension_standard' => 'installation',
        'image_source' => 'automatic', 'image_style' => 'textured', 'image_background' => 'white',
        'camera_behavior' => 'auto_perspective', 'image_resolution' => '1800',
        'image_format' => 'jpeg', 'image_quality' => '0.94', 'print_dpi' => '300', 'image_refs' => true,
        'image_clean' => true, 'image_shadows' => true,
        'issue_status' => 'For Construction', 'datum' => 'left', 'tolerance' => '±2 mm',
        'border_style' => 'standard', 'base_font_size' => '9', 'font_family' => 'Helvetica,Arial,sans-serif',
        'revision' => 'A', 'revision_description' => 'Issued for review',
        'drawing_number' => 'KC-01', 'brand_name' => 'Kitchen Crafter',
        'brand_mark' => 'KC', 'brand_logo' => '', 'brand_color' => '#0e7490'
      }
      raw = json.to_s.strip
      payload = raw.empty? ? {} : JSON.parse(raw)
      unless payload.is_a?(Hash)
        raise ArgumentError, 'Export options must be a JSON object.'
      end
      normalized = normalize_export_boolean_options(defaults.merge(payload), defaults)
      normalized['project_url'] = safe_external_url(normalized['project_url'])
      # A model can carry arbitrary attribute dictionaries, so a persisted
      # absolute path is never trusted merely because it has an image suffix.
      # Logo paths are approved only by the live Choose button in this session.
      normalized['brand_logo'] = approved_brand_logo_path(normalized['brand_logo'])
      normalized
    rescue JSON::ParserError => e
      KitchenCrafter.log_error('parse_export_options', e)
      raise ArgumentError, "Export options must be valid JSON: #{e.message}"
    end

    # Export options arrive from both the live HtmlDialog and persisted project
    # settings.  The live form sends real booleans, but older settings files and
    # hand-edited JSON commonly contain strings such as "false".  Ruby treats
    # every non-empty string as truthy, so a stale value could silently add every
    # page (or hide every page) despite the checkbox the user sees.  Normalize
    # the complete checkbox surface once at the bridge boundary.
    EXPORT_BOOLEAN_KEYS = %w[
      include_cover include_images include_plan include_elevations
      include_sections include_details include_countertops include_services
      include_installation include_exploded include_fronts include_finishes
      include_cutlist include_hardware include_notes include_history
      show_context show_hatches respect_visibility show_install_dims
      show_swings show_note_markers show_shelves image_refs image_clean
      image_shadows
    ].freeze

    def normalize_export_boolean_options(options, defaults = {})
      normalized = options.is_a?(Hash) ? options.dup : {}
      EXPORT_BOOLEAN_KEYS.each do |key|
        next unless normalized.key?(key)

        fallback = defaults.key?(key) ? defaults[key] == true : false
        normalized[key] = export_boolean(normalized[key], fallback)
      end
      normalized
    end

    def export_boolean(value, fallback = false)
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

    def safe_external_url(value)
      if defined?(KitchenCrafter::Main) &&
         KitchenCrafter::Main.respond_to?(:safe_external_url)
        return KitchenCrafter::Main.safe_external_url(value)
      end

      candidate = value.to_s.strip
      EXTERNAL_URL_PATTERN =~ candidate ? candidate : ''
    end

    def approve_brand_logo_path(path)
      candidate = path.to_s.strip
      return nil if candidate.empty?

      realpath = File.realpath(candidate)
      return nil unless File.file?(realpath)
      return nil if File.size(realpath) > BRAND_LOGO_MAX_BYTES
      return nil unless %w[.jpg .jpeg .png .svg].include?(File.extname(realpath).downcase)

      model = Sketchup.active_model
      return nil unless model

      @approved_brand_logo_paths ||= {}
      entry = (@approved_brand_logo_paths[model.object_id] ||= { model: model, paths: {} })
      entry[:paths][realpath] = File.mtime(realpath).to_f
      realpath
    rescue StandardError => e
      KitchenCrafter.log_error('approve_brand_logo_path', e)
      nil
    end

    def approved_brand_logo_path(path)
      candidate = path.to_s.strip
      return '' if candidate.empty?

      realpath = File.realpath(candidate)
      model = Sketchup.active_model
      entry = @approved_brand_logo_paths && model &&
              @approved_brand_logo_paths[model.object_id]
      return '' unless entry && entry[:model].equal?(model) &&
                       entry[:paths].key?(realpath)
      return '' unless File.file?(realpath)
      return '' if File.size(realpath) > BRAND_LOGO_MAX_BYTES

      realpath
    rescue StandardError => e
      KitchenCrafter.log_error('approved_brand_logo_path', e)
      ''
    end

    # Ordinary drawing/export harvesting is read-only with respect to the
    # model. Existing references are still read and reused, while newly
    # assigned session references remain in the export payload unless a caller
    # explicitly asks assign_stable_references to persist them.
    def prepare_export(options_json, persist_references = false)
      opts = parse_export_options(options_json)
      model = Sketchup.active_model
      raise 'No active SketchUp model is available for export.' unless model
      cabinets = collect_cabinets(
        model, opts['scope'], export_boolean(opts['respect_visibility'], true)
      )
      raise 'No Kitchen Crafter cabinets in the chosen scope.' if cabinets.empty?

      records = cabinets.map { |inst| harvest(inst) }.compact
      raise 'The selected cabinets could not be read.' if records.empty?

      runs = cluster_runs(records)
      assign_stable_references(records, runs, persist_references)
      opts['_context'] = collect_drawing_context(model, export_boolean(opts['respect_visibility'], true)) if opts['show_context']
      if opts['include_images']
        supplied=Array(opts['_design_images']).select{|image|image_payload_available?(image)}
        images, image_warnings = supplied.empty? ? capture_design_images(cabinets,opts) : [supplied,[]]
        opts['_design_images'] = images
      else
        image_warnings = []
      end
      opts['_changed_refs'] = revision_changed_refs(records)
      opts['_removed_refs'] = opts['scope'].to_s == 'all' ? revision_removed_refs(model) : []
      opts['_export_history'] = export_history
      unit_choice = opts['dimension_standard'].to_s == 'imperial' ? 'in' : (opts['dimension_standard'].to_s == 'manufacturing' ? 'mm' : opts['units'])
      unit = export_unit(unit_choice)
      # Manufacturing output must retain sub-millimetre construction values.
      # The ordinary installation preset is intentionally whole-mm, but using
      # that precision for a cut list silently changes valid fractional stock
      # and can make two distinct boards aggregate into one row.
      if opts['dimension_standard'].to_s == 'manufacturing' && unit[1].to_s == 'mm'
        unit = [unit[0], unit[1], [unit[2].to_i, 3].max]
      end
      warnings = export_warnings(records, runs, cabinets.size - records.size, opts)
      warnings.concat(image_warnings)
      report(runs)
      [records, runs, unit, opts, warnings]
    end

    def export_unit(choice)
      case choice.to_s
      when 'mm' then [1.0, 'mm', 0]
      when 'cm' then [10.0, 'cm', 1]
      when 'in' then [25.4, 'in', 2]
      else Main.display_unit
      end
    end

    def export_svg(options_json)
      records, runs, unit, opts, warnings = prepare_export(options_json)
      pages = build_print_pages(runs, records, unit, opts, warnings)
      svg = pages_to_svg(pages)
      path = UI.savepanel('Save 2D Drawing as SVG', default_export_dir, "#{default_basename}_drawings.svg")
      return unless path
      path += '.svg' unless path.downcase.end_with?('.svg')
      atomic_write(path, svg)
      record_export('SVG', path, opts, pages.size)
      UI.openURL(file_url(path)) if UI.messagebox("SVG saved to:\n#{path}\n\nOpen it now?", MB_YESNO) == IDYES
    rescue StandardError => e
      UI.messagebox("SVG export failed: #{e.message}")
    end

    def export_pdf(options_json)
      records, runs, unit, opts, warnings = prepare_export(options_json)
      pages = build_print_pages(runs, records, unit, opts, warnings)
      path = UI.savepanel('Export 2D Documentation as PDF', default_export_dir, "#{default_basename}_documentation.pdf")
      return unless path
      path += '.pdf' unless path.downcase.end_with?('.pdf')
      write_vector_pdf(pages, path, opts)
      record_export('PDF', path, opts, pages.size)
      UI.openURL(file_url(path)) if UI.messagebox("PDF saved to:\n#{path}\n\nOpen it now?", MB_YESNO) == IDYES
    rescue StandardError => e
      puts "[Kitchen Crafter] PDF export failed: #{e.message}\n#{Array(e.backtrace).first(8).join("\n")}"
      UI.messagebox("PDF export failed: #{e.message}")
    end

    def export_bundle(options_json)
      records, runs, unit, opts, warnings = prepare_export(options_json)
      select_opts = { title: 'Choose folder for 2D documentation bundle' }
      start_dir = default_export_dir
      select_opts[:directory] = start_dir if start_dir
      dir = UI.select_directory(select_opts)
      return unless dir
      bundle = create_unique_output_directory(
        dir, "#{default_basename}_documentation"
      )
      pages = build_print_pages(runs, records, unit, opts, warnings)
      atomic_write(File.join(bundle, "#{default_basename}_drawings.svg"), pages_to_svg(pages))
      atomic_write(File.join(bundle, "#{default_basename}_print.html"), build_print_html(pages, opts))
      write_vector_pdf(pages, File.join(bundle, "#{default_basename}_documentation.pdf"), opts)
      atomic_write(File.join(bundle, "#{default_basename}_notes.txt"), build_notes_text(runs, records.size, unit, opts))
      atomic_write(File.join(bundle, "#{default_basename}_cutlist.csv"), build_cutlist_csv(records, unit))
      atomic_write(File.join(bundle, "#{default_basename}_plan.dxf"), build_dxf(runs, records, opts))
      record_export('Bundle', bundle, opts, pages.size)
      UI.openURL(file_url(bundle)) if UI.messagebox("Documentation bundle saved to:\n#{bundle}\n\nOpen the folder now?", MB_YESNO) == IDYES
    rescue StandardError => e
      puts "[Kitchen Crafter] bundle export failed: #{e.message}"
      UI.messagebox("Bundle export failed: #{e.message}")
    end

    def export_dxf(options_json)
      records, runs, _unit, opts, _warnings = prepare_export(options_json)
      path = UI.savepanel('Save 2D CAD Drawing as DXF', default_export_dir, "#{default_basename}_documentation.dxf")
      return unless path
      path += '.dxf' unless path.downcase.end_with?('.dxf')
      atomic_write(path, build_dxf(runs, records, opts))
      record_export('DXF', path, opts, 1)
      UI.openURL(file_url(path)) if UI.messagebox("DXF saved to:\n#{path}\n\nOpen it now?", MB_YESNO) == IDYES
    rescue StandardError => e
      puts "[Kitchen Crafter] DXF export failed: #{e.message}"
      UI.messagebox("DXF export failed: #{e.message}")
    end

    def export_batch(options_json)
      base_opts = parse_export_options(options_json)
      select_opts = { title: 'Choose folder for batch drawing sets' }
      select_opts[:directory] = default_export_dir if default_export_dir
      dir = UI.select_directory(select_opts)
      return unless dir
      root = create_unique_output_directory(
        dir, "#{default_basename}_batch_#{Time.now.strftime('%Y%m%d_%H%M')}"
      )
      profiles = {
        'client' => { 'template'=>'client', 'drawing_style'=>'presentation', 'include_sections'=>false, 'include_details'=>false, 'include_cutlist'=>false, 'include_hardware'=>false, 'include_exploded'=>false },
        'installer' => { 'template'=>'installer', 'drawing_style'=>'technical', 'include_sections'=>true, 'include_details'=>true, 'include_services'=>true, 'include_installation'=>true },
        'manufacturing' => { 'template'=>'manufacturing', 'dimension_standard'=>'manufacturing', 'drawing_style'=>'technical', 'include_sections'=>true, 'include_details'=>true, 'include_cutlist'=>true, 'include_hardware'=>true, 'include_exploded'=>true, 'include_fronts'=>true }
      }
      shared_images=nil
      profiles.each do |name, overrides|
        base_opts['_design_images']=shared_images if shared_images
        json = JSON.generate(base_opts.merge(overrides).merge('sheet_state'=>nil))
        records, runs, unit, opts, warnings = prepare_export(json)
        shared_images=opts['_design_images'] if shared_images.nil?
        pages = build_print_pages(runs, records, unit, opts, warnings)
        write_vector_pdf(pages, File.join(root, "#{default_basename}_#{name}.pdf"), opts)
        atomic_write(File.join(root, "#{default_basename}_#{name}.svg"), pages_to_svg(pages))
        atomic_write(File.join(root, "#{default_basename}_#{name}.dxf"), build_dxf(runs, records, opts))
      end
      model = active_model_or_raise('exporting batch drawings')
      scenes = model.pages.to_a
      if scenes.size > 1
        scene_dir = File.join(root, 'scenes'); Dir.mkdir(scene_dir) unless File.directory?(scene_dir)
        previous = model.pages.selected_page
        view = model.active_view if model.respond_to?(:active_view)
        page_options, saved_transition = suspend_scene_transitions(model)
        used_scene_names = {}
        begin
          scenes.each do |scene|
            safe_name = unique_sanitized_basename(
              scene.name, used_scene_names, 'scene'
            )
            begin
              model.pages.selected_page = scene
              view.refresh if view && view.respond_to?(:refresh)
              scene_project = [base_opts['project'].to_s.strip, scene.name.to_s.strip].reject(&:empty?).join(' - ')
              scene_json = JSON.generate(base_opts.reject{|key,_value|key=='_design_images'}.merge('scope'=>'all', 'respect_visibility'=>true, 'sheet_state'=>nil,
                                                           'project'=>scene_project))
              records, runs, unit, opts, warnings = prepare_export(scene_json)
              pages = build_print_pages(runs, records, unit, opts, warnings)
              write_vector_pdf(pages, File.join(scene_dir, "#{safe_name}.pdf"), opts)
            rescue StandardError => scene_error
              puts "[Kitchen Crafter] scene export failed for #{scene.name}: #{scene_error.message}"
              atomic_write(File.join(scene_dir, "#{safe_name}_error.txt"), scene_error.message)
            end
          end
        ensure
          model.pages.selected_page = previous
          view.refresh if view && view.respond_to?(:refresh)
          restore_scene_transitions(page_options, saved_transition)
        end
      end
      record_export('Batch', root, base_opts, 3)
      UI.openURL(file_url(root)) if UI.messagebox("Three drawing sets saved to:\n#{root}\n\nOpen the folder now?", MB_YESNO) == IDYES
    rescue StandardError => e
      puts "[Kitchen Crafter] batch export failed: #{e.message}"
      UI.messagebox("Batch export failed: #{e.message}")
    end

    # Publish a completed file in one rename so a cancelled or interrupted
    # export never leaves a truncated document at the user's chosen path.
    def atomic_write(path, content, binary = false)
      target = path.to_s
      directory = File.dirname(target)
      temporary = File.join(
        directory,
        ".#{File.basename(target)}.tmp-#{Process.pid}-#{Thread.current.object_id}"
      )
      begin
        File.open(temporary, binary ? 'wb' : 'w') do |file|
          file.write(content)
          file.flush
          file.fsync
        end
        File.rename(temporary, target)
      ensure
        File.delete(temporary) if File.file?(temporary)
      end
      target
    end

    # Atomically reserve a fresh output folder. A same-minute batch, an existing
    # documentation bundle, or two concurrent exports must never reuse a folder
    # and silently replace files from an earlier issue.
    def create_unique_output_directory(parent, requested_name)
      base = sanitized_output_basename(requested_name, 'export')
      suffix = 1
      loop do
        name = suffix == 1 ? base : "#{base}_#{suffix}"
        candidate = File.join(parent.to_s, name)
        begin
          Dir.mkdir(candidate)
          return candidate
        rescue Errno::EEXIST
          # Normal collision handling: the suffix is the expected recovery
          # path, not an export failure that should pollute the rescue log.
          KitchenCrafter.report_rescue('exporter.rb:640')
          suffix += 1
        end
      end
    end

    def sanitized_output_basename(value, fallback = 'output')
      safe = value.to_s.gsub(/[^\w-]+/, '_').gsub(/\A_+|_+\z/, '')
      safe.empty? ? fallback.to_s : safe
    end

    # Sanitization is many-to-one (for example, A/B and A:B both become A_B).
    # Reserve names case-insensitively as well, matching common macOS/Windows
    # filesystems, and suffix later collisions deterministically.
    def unique_sanitized_basename(value, used, fallback = 'output')
      base = sanitized_output_basename(value, fallback)
      suffix = 1
      loop do
        candidate = suffix == 1 ? base : "#{base}_#{suffix}"
        key = candidate.downcase
        unless used[key]
          used[key] = true
          return candidate
        end
        suffix += 1
      end
    end

    # Public entry — write a plain-text notes file: every placed cabinet in the
    # SAME reading-order numbering as the 2D drawing, with the Product URL +
    # free-text notes stamped on it. Cabinets with no notes still list, so the
    # schedule is complete.
    def run_notes
      model = active_model_or_raise('exporting cabinet notes')
      cabinets = collect_cabinets(model)
      if cabinets.empty?
        UI.messagebox('No Kitchen Crafter cabinets found. Place some cabinets (or select them), then try again.')
        return
      end

      records = cabinets.map { |inst| harvest(inst) }.compact
      runs    = cluster_runs(records)
      path = UI.savepanel('Export Cabinet Notes', default_export_dir, "#{default_basename}_notes.txt")
      return unless path

      # Use the same persisted C001-style references as drawing exports so a
      # notes file can be cross-referenced against plans and elevations.
      assign_stable_references(records, runs, true)

      text = build_notes_text(runs, records.size, Main.display_unit)

      path += '.txt' unless path.downcase.end_with?('.txt')
      atomic_write(path, text)
      UI.messagebox("Saved notes for #{records.size} cabinet(s) to:\n#{path}")
    rescue StandardError => e
      puts "[Kitchen Crafter] notes export failed: #{e.message}\n#{Array(e.backtrace).first(8).join("\n")}"
      UI.messagebox("Notes export failed: #{e.message}")
    end

    # Render placed cabinets (grouped by wall run, in reading order) as readable
    # text. Each block: number, type + dimensions, then URL / Notes lines.
    def build_notes_text(runs, total, unit, opts = {})
      factor, ulabel, dec = unit
      conv = lambda { |mm| (mm.to_f / factor).round(dec) }
      # Cabinet dims the way fabricators spec them: W × H(installed) × D(carcass),
      # door-front thickness called out separately. Overall depth includes the
      # front, whose configured thickness is stamped on each cabinet.
      dims = lambda do |r|
        if CARCASS_DEPTH_CATEGORIES.include?(r[:category].to_s)
          ft_mm = front_thickness_for(r[:spec])
          carcass_depth = [r[:d].to_f - ft_mm, 0].max
          "#{conv.call(r[:w])} × #{conv.call(r[:h])} × #{conv.call(carcass_depth)} #{ulabel}" \
          " (+#{conv.call(ft_mm)} #{ulabel} door front)"
        else
          "#{conv.call(r[:w])} × #{conv.call(r[:h])} × #{conv.call(r[:d])} #{ulabel}"
        end
      end

      model = Sketchup.active_model
      title = !model || model.path.to_s.empty? ? '(unsaved model)' : File.basename(model.path)

      out = []
      out << 'KITCHEN CRAFTER — CABINET NOTES'.freeze
      out << title
      out << "#{total} cabinet(s) in #{runs.size} wall run(s)   |   generated #{Time.now.strftime('%Y-%m-%d %H:%M')}"
      out << ('=' * 60)

      runs.each do |run|
        run_w = run[:items].map { |r| r[:s].to_f + r[:w].to_f / 2 }.max -
                run[:items].map { |r| r[:s].to_f - r[:w].to_f / 2 }.min
        heading = "#{wall_name(run, opts)} — run approximately #{conv.call(run_w)} #{ulabel}"
        out << ''
        out << heading
        out << ('-' * heading.length)
        run[:items].each do |r|
          spec  = r[:spec] || {}
          label = [r[:category], r[:front]].reject { |x| x.to_s.empty? }.join(' ')
          out << format('%-4s %s   %s', "#{r[:num]}.", label, dims.call(r))
          # Spec line — the "function / specification of parts" a fabricator needs.
          fkind = r[:front].to_s
          bits  = []
          bits << "hinge #{spec['hinge']}" if %w[left right].include?(spec['hinge'].to_s) &&
                                                   !%w[drawers pantry_pullout].include?(fkind)
          sh = bounded_shelf_count(spec['shelves'], 1)
          bits << "#{sh} #{sh == 1 ? 'shelf' : 'shelves'}" if sh > 0 && %w[door pantry blind custom].include?(fkind)
          bits << "#{bounded_drawer_count(spec['drawers'], 3)} drawers" if fkind == 'drawers'
          if fkind == 'pantry_pullout'
            trays = spec['pantry_pullout_tray_count'].to_i
            trays = Builder::PANTRY_PULLOUT_TRAY_COUNT if trays <= 0
            bits << "#{trays}-basket full-extension soft-close pull-out"
          end
          bits << "style #{spec['style']}" unless spec['style'].to_s.empty?
          bits << "finish #{spec['fvalue']}" if %w[color material].include?(spec['ftype'].to_s) && !spec['fvalue'].to_s.empty?
          out << "    Spec:  #{bits.join(' · ')}" unless bits.empty?
          url  = safe_external_url(spec['note_url'])
          note = spec['note_text'].to_s.strip
          out << "    Category: #{spec['note_category']}" unless spec['note_category'].to_s.empty?
          out << "    Swing override: #{spec['swing_override']}" if %w[latch hinge off].include?(spec['swing_override'].to_s)
          out << "    URL:   #{url}" unless url.empty?
          unless note.empty?
            lines = note.split(/\r?\n/)
            out << "    Notes: #{lines.first}"
            lines.drop(1).each { |ln| out << "           #{ln}" }
          end
          out << '    (no notes)' if url.empty? && note.empty?
        end
      end
      out << ''
      out.join("\n")
    end

    # Write the SVG into a minimal HTML wrapper in the temp dir and return its
    # path. Wrapping in HTML guarantees the browser RENDERS it (a bare .svg can
    # open in a code editor / Preview instead) and lets us frame it cleanly.
    def write_preview(svg)
      body = svg.sub(/\A<\?xml[^>]*\?>\s*/, '')
      html = "<!DOCTYPE html><html><head><meta charset='utf-8'>" \
             '<title>Kitchen Crafter — 2D Preview</title>' \
             '<style>body{margin:0;background:#e9ecef;text-align:center;font-family:Helvetica,Arial,sans-serif}' \
             'svg{background:#fff;margin:24px;box-shadow:0 2px 14px rgba(0,0,0,.18)}' \
             '.printbtn{position:fixed;top:14px;right:16px;font:14px Helvetica,Arial,sans-serif;padding:8px 18px;' \
             'border-radius:8px;border:1px solid #bbb;background:#fff;cursor:pointer;box-shadow:0 1px 4px rgba(0,0,0,.15)}' \
             '@media print{.printbtn{display:none}body{background:#fff}svg{box-shadow:none;margin:0}}</style>' \
             "</head><body><button class='printbtn' onclick='window.print()'>Print…</button>#{body}</body></html>"
      path = File.join(Sketchup.temp_dir, 'kcs_2d_preview.html')
      atomic_write(path, html)
      path
    rescue StandardError => e
      puts "[Kitchen Crafter] preview failed: #{e.message}"
      nil
    end

    PAPER_SIZES_MM = {
      'A4' => [210.0, 297.0], 'A3' => [297.0, 420.0],
      'A2' => [420.0, 594.0], 'A1' => [594.0, 841.0],
      'Letter' => [215.9, 279.4]
    }.freeze
    SCREEN_PX_PER_MM = 96.0 / 25.4
    EXPORT_MAX_PX_PER_MM = 0.30

    def paper_geometry(opts)
      mm = PAPER_SIZES_MM[opts['paper'].to_s] || PAPER_SIZES_MM['A4']
      pw, ph = opts['orientation'].to_s == 'portrait' ? mm : mm.reverse
      [pw, ph, (pw * SCREEN_PX_PER_MM).round, (ph * SCREEN_PX_PER_MM).round]
    end

    def build_print_pages(runs, records, unit, opts, warnings = [], preview = false)
      @dimension_standard = opts['dimension_standard'].to_s
      _pwm, _phm, page_w, page_h = paper_geometry(opts)
      pages = []
      if opts['include_images'] && !Array(opts['_design_images']).empty?
        pages.concat(build_design_overview_pages(Array(opts['_design_images']),records,opts,page_w,page_h))
      end
      pages << build_plan_page(runs, records, unit, opts, page_w, page_h, warnings) if opts['include_plan']
      if opts['include_elevations']
        runs.each { |run| pages << build_wall_elevation_page(run, unit, opts, page_w, page_h) }
      end
      if opts['include_sections']
        records.sort_by { |r| stable_ref_sort(r[:num]) }.each_slice(2) do |slice|
          pages << build_section_page(slice, unit, opts, page_w, page_h)
        end
      end
      if opts['include_details']
        records.sort_by { |r| stable_ref_sort(r[:num]) }.each_slice(2) do |slice|
          pages << build_detail_page(slice, unit, opts, page_w, page_h)
        end
      end
      pages << build_countertop_page(runs, records, unit, opts, page_w, page_h) if opts['include_countertops'] && records.any? { |r| worktop_record?(r) }
      pages.concat(build_services_pages(runs, records, unit, opts, page_w, page_h)) if opts['include_services']
      if opts['include_installation']
        runs.each { |run| pages << build_installation_page(run, unit, opts, page_w, page_h) }
      end
      if opts['include_exploded']
        records.sort_by { |r| stable_ref_sort(r[:num]) }.each_slice(2) { |slice| pages << build_exploded_page(slice, unit, opts, page_w, page_h) }
      end
      if opts['include_fronts']
        front_schedule_rows(records).each_slice(22).with_index { |rows, idx| pages << build_front_schedule_page(rows, unit, opts, page_w, page_h, idx) }
      end
      if opts['include_finishes']
        finish_schedule_rows(records).each_slice(22).with_index do |rows, idx|
          pages << build_finish_schedule_page(rows, opts, page_w, page_h, idx)
        end
      end
      schedules = (opts['include_cutlist'] || opts['include_hardware']) ? part_schedules(records) : { panels: [], hardware: [] }
      if opts['include_cutlist']
        schedules[:panels].each_slice(24).with_index do |rows, idx|
          pages << build_schedule_page('Panel cut list', rows, unit, opts, page_w, page_h, idx, schedules[:panels].size, false)
        end
      end
      if opts['include_hardware'] && !schedules[:hardware].empty?
        schedules[:hardware].each_slice(24).with_index do |rows, idx|
          pages << build_schedule_page('Hardware schedule', rows, unit, opts, page_w, page_h, idx, schedules[:hardware].size, true)
        end
      end
      if opts['include_notes']
        note_rows = export_note_rows(records, runs, opts, unit)
        note_rows.each_slice(6).with_index do |rows, idx|
          pages << build_notes_page(rows, opts, page_w, page_h, idx, note_rows.size)
        end unless note_rows.empty?
      end
      if opts['include_history'] && !Array(opts['_export_history']).empty?
        Array(opts['_export_history']).last(24).reverse.each_slice(24).with_index do |rows, idx|
          pages << build_export_history_page(rows, opts, page_w, page_h, idx)
        end
      end
      pages << blank_sheet('No pages selected', '<text x="40" y="90" font-size="16">Choose at least one page type.</text>', opts, page_w, page_h) if pages.empty?
      preflight_page_output(pages, warnings)
      # Preflight discovers clipping/font issues only after pages exist. Always
      # add a dedicated warning sheet afterward so those late findings are part
      # of the exported document, regardless of whether a plan page is present.
      pages.unshift(*build_warning_pages(warnings, opts, page_w, page_h)) unless warnings.empty?
      assign_unique_sheet_keys(pages)
      if opts['include_cover']
        cover = build_cover_page([], records, runs, opts, page_w, page_h, warnings)
        cover[:cover] = true
        pages.unshift(cover)
      end
      pages = apply_sheet_state(pages, opts['sheet_state'], preview)
      pages.each do |page|
        next unless page[:cover]
        # Preserve any note appended by the navigator after the original body.
        note_svg = page[:body][cover[:body].length..-1].to_s
        indexed = build_cover_page(pages, records, runs, opts, page_w, page_h, warnings)
        page[:body] = indexed[:body] + note_svg
      end
      assign_unique_sheet_keys(pages)
      total = pages.size
      pages.each_with_index { |page, idx| page[:svg] = finish_sheet(page, opts, idx + 1, total) }
      pages
    end

    def preflight_page_output(pages, warnings)
      warnings << "The drawing set contains #{pages.size} sheets; confirm index pagination and issue scope." if pages.size > 30
      pages.each { |page| check_printable_bounds(page, warnings) }
      warnings.uniq!
    end

    def check_printable_bounds(page, warnings)
      root = REXML::Document.new("<svg>#{page[:body]}</svg>").root
      clipped = false
      small = false
      walk = lambda do |node, parent, inherited_size|
        transform = combine_svg_transform(parent, node.attributes['transform'])
        attr = node.attributes
        font = attr['font-size'] ? attr['font-size'].to_f : inherited_size
        small ||= node.name == 'text' && font && font * transform[1].abs * 0.75 < 6
        points = case node.name
                 when 'rect', 'image'
                   x = attr['x'].to_f
                   y = attr['y'].to_f
                   [[x, y], [x + attr['width'].to_f, y + attr['height'].to_f]]
                 when 'circle', 'ellipse'
                   x = attr['cx'].to_f
                   y = attr['cy'].to_f
                   rx = (attr['r'] || attr['rx']).to_f
                   ry = (attr['r'] || attr['ry']).to_f
                   [[x - rx, y - ry], [x + rx, y + ry]]
                 when 'line' then [[attr['x1'], attr['y1']], [attr['x2'], attr['y2']]]
                 when 'polyline', 'polygon' then attr['points'].to_s.split(/[ ,]+/).each_slice(2)
                 when 'text' then [[attr['x'], attr['y']]]
                 else []
                 end
        clipped ||= points.any? do |px, py|
          x, y = svg_point(px, py, transform)
          x < -0.01 || x > page[:w] + 0.01 || y < -0.01 || y > page[:h] + 0.01
        end
        node.elements.each { |child| walk.call(child, transform, font) }
      end
      walk.call(root, [1, 1, 0, 0], nil)
      warnings << "#{page[:title]} contains content outside the printable sheet bounds." if clipped
      warnings << "#{page[:title]} contains text below the 6 pt accessibility threshold." if small
    rescue REXML::ParseException => e
      KitchenCrafter.log_error('drawing preflight', e)
      warnings << "#{page[:title]} could not be checked for printable bounds."
    end

    def build_plan_page(runs, records, unit, opts, page_w, page_h, warnings)
      factor, ulabel, dec = unit
      fmt = lambda { |mm| "#{(mm / factor).round(dec)} #{ulabel}" }
      body_w = page_w - 90
      body_h = page_h - 150 - (warnings.empty? ? 0 : 105)
      legend_w = [LEGEND_W, body_w * 0.28].min
      pt = plan_transform_for_export(records, body_w - legend_w - 28, body_h - 55, opts)
      plan = build_plan(runs, records, pt, fmt, opts)
      legend = build_legend(records, fmt, pt[:pxw] + 22, 0)
      body = []
      body << %(<g transform="translate(38,66)">#{plan}#{legend[:svg]}</g>)
      body << scale_bar(38, 66 + [pt[:pxh], legend[:h]].max + 18, pt[:ps], factor, ulabel, dec)
      body << warning_banner_svg(warnings, page_w, page_h) unless warnings.empty?
      blank_sheet('Kitchen plan - top view', body.join("\n"), opts, page_w, page_h, scale_label(opts, pt[:ps]))
    end

    def warning_banner_svg(warnings, page_w, page_h)
      shown = warnings.first(4)
      box_h = 28 + shown.size * 14
      box_y = page_h - 65 - box_h
      out = []
      out << %(<rect x="38" y="#{box_y}" width="#{page_w - 76}" height="#{box_h}" rx="5" fill="#fff7ed" stroke="#e7a94f"/>)
      out << %(<text x="50" y="#{box_y + 20}" font-size="10" font-weight="bold" fill="#9a5b0b">EXPORT WARNINGS</text>)
      shown.each_with_index { |w, i| out << %(<text x="50" y="#{box_y + 36 + i * 13}" font-size="9" fill="#7c4a08">#{esc('- ' + truncate(w, 150))}</text>) }
      out.join("\n")
    end

    def build_warning_pages(warnings, opts, page_w, page_h)
      lines = warnings.each_with_index.flat_map do |warning, index|
        wrap_text("#{index + 1}. #{warning}", 120)
      end
      capacity = [((page_h - 200) / 17).floor, 1].max
      lines.each_slice(capacity).with_index.map do |slice, i|
        out = [%(<text x="42" y="82" font-size="11">Review these conditions before issuing the drawings.</text>)]
        slice.each_with_index do |line, row|
          out << %(<text x="50" y="#{112 + row * 17}" font-size="10" fill="#7c4a08">#{esc(line)}</text>)
        end
        title = i.zero? ? 'Export warnings' : "Export warnings (continued #{i + 1})"
        blank_sheet(title, out.join("\n"), opts, page_w, page_h, 'Review before issue')
      end
    end

    def build_cover_page(pages, records, runs, opts, page_w, page_h, warnings)
      accent = safe_color(opts['brand_color'])
      project = opts['project'].to_s.empty? ? default_basename.tr('_', ' ') : opts['project'].to_s
      out = []
      out << %(<rect x="0" y="0" width="#{page_w}" height="12" fill="#{accent}"/>)
      logo = brand_image_payload(opts['brand_logo'], 'Company logo')
      if logo
        out << brand_image_svg(logo, 42, 72, 82, 82)
      else
        out << %(<rect x="42" y="72" width="82" height="82" rx="8" fill="#{accent}"/>)
        out << %(<text x="83" y="124" font-size="22" font-weight="bold" fill="#fff" text-anchor="middle">#{esc(truncate(opts['brand_mark'].to_s, 8))}</text>)
      end
      out << %(<text x="148" y="96" font-size="25" font-weight="bold" fill="#20252b">#{esc(truncate(project, 48))}</text>)
      out << %(<text x="148" y="122" font-size="12" fill="#58616b">2D cabinetry documentation</text>)
      out << %(<text x="148" y="145" font-size="10" fill="#58616b">#{records.size} cabinets - #{runs.size} wall runs - #{esc(opts['template'].to_s.capitalize)} set</text>)
      hero=Array(opts['_design_images']).first
      out << design_image_svg(hero,page_w-470,68,300,108) if hero
      out << %(<text x="42" y="196" font-size="12" font-weight="bold" fill="#{accent}">DRAWING INDEX</text>)
      index_row = 0
      pages.each_with_index do |page, idx|
        next if page[:cover]
        y = 220 + index_row * 17
        index_row += 1
        break if y > page_h - 220
        out << %(<text class="cover-index-number" x="48" y="#{y}" font-size="9" font-weight="bold">#{format('%02d', idx + 1)}</text>)
        out << %(<text class="cover-index-title" x="82" y="#{y}" font-size="9">#{esc(page[:title])}</text>)
        out << %(<line x1="82" y1="#{y + 4}" x2="#{page_w - 48}" y2="#{y + 4}" stroke="#e4e7eb" stroke-width="0.6"/>)
      end
      out << %(<text x="82" y="#{page_h-202}" font-size="8" fill="#59616a">Additional sheets are available through PDF bookmarks.</text>) if pages.size > 21
      revs = parse_revision_history(opts)
      y0 = page_h - 180
      out << %(<text x="42" y="#{y0}" font-size="12" font-weight="bold" fill="#{accent}">REVISION HISTORY</text>)
      out << table_header_svg(['Rev', 'Date', 'Description', 'By'], [42, 92, 190, page_w - 92], y0 + 22, page_w)
      revs.first(5).each_with_index do |row, idx|
        y = y0 + 44 + idx * 19
        [row[0], row[1], row[2], row[3]].each_with_index do |v, col|
          xs = [42, 92, 190, page_w - 92]
          out << %(<text x="#{xs[col]}" y="#{y}" font-size="8">#{esc(truncate(v, col == 2 ? 64 : 18))}</text>)
        end
      end
      unless warnings.empty?
        out << %(<text x="#{page_w - 230}" y="196" font-size="10" font-weight="bold" fill="#9a5b0b">PREFLIGHT: #{warnings.size} item(s) to review</text>)
      end
      unless opts['project_url'].to_s.empty?
        out << qr_svg(opts['project_url'].to_s, page_w - 132, 72, 78)
        out << %(<text x="#{page_w - 93}" y="160" font-size="7" text-anchor="middle" fill="#58616b">PROJECT LINK</text>)
      end
      blank_sheet('Drawing set cover and index', out.join("\n"), opts, page_w, page_h, opts['revision_description'].to_s)
    end

    def build_design_overview_pages(images,records,opts,page_w,page_h)
      references=records.sort_by{|r|stable_ref_sort(r[:num])}.map{|r|"#{r[:num]} #{r[:category]} #{r[:front]}"}
      images.each_slice(4).with_index.map do |slice,page_index|
        out=[]
        if slice.size==1
          out << design_image_svg(slice[0],48,72,page_w-96,page_h-190)
          out << %(<text x="48" y="62" font-size="10" font-weight="bold">#{esc(image_value(slice[0],:title))}</text>)
        else
          tile_w=(page_w-120)/2.0;tile_h=(page_h-220)/2.0
          slice.each_with_index do |image,index|
            col=index%2;row=index/2;x=48+col*(tile_w+24);y=78+row*(tile_h+34)
            out << %(<text x="#{x}" y="#{y-8}" font-size="9" font-weight="bold">#{esc(image_value(image,:title))}</text>)
            out << design_image_svg(image,x,y,tile_w,tile_h)
          end
        end
        if opts['image_refs']
          ref_y=page_h-88
          out << %(<text x="48" y="#{ref_y}" font-size="8" font-weight="bold" fill="#{LINE}">CABINET REFERENCES</text>)
          references.first(10).each_with_index{|text,index|out << %(<text x="#{165+(index%5)*170}" y="#{ref_y+(index/5)*11}" font-size="7">#{esc(truncate(text,25))}</text>)}
          out << %(<text x="#{page_w-150}" y="#{ref_y+11}" font-size="7" text-anchor="end">+#{references.size-10} more in schedules</text>) if references.size>10
        end
        blank_sheet("Kitchen design overview - #{page_index+1}",out.join("\n"),opts,page_w,page_h,'Presentation views captured from the SketchUp model')
      end
    end

    def design_image_svg(image,x,y,w,h)
      format = image_value(image, :format).to_s
      path = image_value(image, :path).to_s
      format = File.extname(path).delete('.').downcase if format.empty?
      mime = format == 'png' ? 'image/png' : 'image/jpeg'
      encoded = image_value(image, :data)
      data = if image_value(image, :data_base64) == true
               encoded.to_s
             elsif encoded.is_a?(String) && !encoded.empty?
               Base64.strict_encode64(encoded)
             else
               Base64.strict_encode64(File.binread(image_value(image,:path)))
             end
      %(<g><rect x="#{x}" y="#{y}" width="#{w}" height="#{h}" fill="#f4f5f6" stroke="#b9c0c7"/><image x="#{x+1}" y="#{y+1}" width="#{w-2}" height="#{h-2}" preserveAspectRatio="xMidYMid meet" data-pixel-width="#{image_value(image,:pixel_width)}" data-pixel-height="#{image_value(image,:pixel_height)}" data-image-format="#{format}" href="data:#{mime};base64,#{data}"/></g>)
    rescue StandardError => e
      # The placeholder tells the user the image is missing, but not why — the
      # read/encode failure itself only becomes diagnosable in the console.
      KitchenCrafter.log_error('design_image_svg', e)
      %(<rect x="#{x}" y="#{y}" width="#{w}" height="#{h}" fill="#f4f5f6" stroke="#c2413b"/><text x="#{x+12}" y="#{y+24}" font-size="9" fill="#c2413b">Image unavailable: #{esc(e.message)}</text>)
    end

    # The vector-PDF writer can embed JPEG streams directly. Read the dimensions
    # from a SOF marker so non-square company marks preserve their real aspect.
    def jpeg_image_payload(path, title = '')
      source = path.to_s
      return nil unless File.file?(source) && source =~ /\.jpe?g\z/i
      return nil if File.size(source) > BRAND_LOGO_MAX_BYTES

      data = File.binread(source)
      dimensions = jpeg_frame(data)
      return nil unless dimensions
      { title: title.to_s, path: source, pixel_width: dimensions[0], pixel_height: dimensions[1], format: 'jpeg' }
    rescue StandardError => e
      KitchenCrafter.log_error('jpeg_image_payload', e)
      nil
    end

    def jpeg_frame(data)
      return nil unless data.byteslice(0, 2) == JPEG_SIGNATURE

      offset = 2
      width = height = components = nil
      while offset + 8 < data.bytesize
        offset += 1 while offset < data.bytesize && data.getbyte(offset) != 0xff
        offset += 1 while offset < data.bytesize && data.getbyte(offset) == 0xff
        marker = data.getbyte(offset)
        offset += 1
        next if marker.nil? || marker == 0x01 || marker.between?(0xd0, 0xd9)

        length = data.byteslice(offset, 2).unpack('n').first rescue KitchenCrafter.swallow('exporter.rb:1053', 0)
        break if length < 2 || offset + length > data.bytesize
        if [0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf].include?(marker)
          height, width = data.byteslice(offset + 3, 4).unpack('nn')
          components = data.getbyte(offset + 7)
          break
        end
        offset += length
      end
      return nil unless width.to_i > 0 && height.to_i > 0

      [width, height, components]
    end

    def png_image_payload(path, title = '')
      source = path.to_s
      return nil unless File.file?(source) && source =~ /\.png\z/i
      return nil if File.size(source) > BRAND_LOGO_MAX_BYTES

      data = File.binread(source)
      return nil unless data.byteslice(0, 8) == PNG_SIGNATURE
      width, height = data.byteslice(16, 8).unpack('NN')
      return nil unless width.to_i > 0 && height.to_i > 0

      { title: title.to_s, path: source, pixel_width: width, pixel_height: height, format: 'png' }
    rescue StandardError => e
      KitchenCrafter.log_error('png_image_payload', e)
      nil
    end

    def svg_image_payload(path, title = '')
      source = path.to_s
      return nil unless File.file?(source) && source =~ /\.svg\z/i
      return nil if File.size(source) > BRAND_LOGO_MAX_BYTES

      xml = File.read(source, :encoding => 'UTF-8')
      doc = REXML::Document.new(xml)
      root = doc.root
      return nil unless root && root.name.to_s.split(':').last == 'svg'

      view_box = root.attributes['viewBox'].to_s.scan(/-?\d+(?:\.\d+)?/).map(&:to_f)
      if view_box.size == 4 && view_box[2] > 0 && view_box[3] > 0
        min_x, min_y, width, height = view_box
      else
        min_x = min_y = 0.0
        width = root.attributes['width'].to_s[/\d+(?:\.\d+)?/].to_f
        height = root.attributes['height'].to_s[/\d+(?:\.\d+)?/].to_f
      end
      return nil unless width.to_f > 0 && height.to_f > 0

      { title: title.to_s, path: source, pixel_width: width, pixel_height: height,
        min_x: min_x, min_y: min_y, format: 'svg', xml: xml }
    rescue StandardError => e
      KitchenCrafter.log_error('svg_image_payload', e)
      nil
    end

    def brand_image_payload(path, title = '')
      source = path.to_s
      case File.extname(source).downcase
      when '.jpg', '.jpeg' then jpeg_image_payload(source, title)
      when '.png' then png_image_payload(source, title)
      when '.svg' then svg_image_payload(source, title)
      end
    end

    def brand_image_svg(image, x, y, width, height)
      return design_image_svg(image, x, y, width, height) unless image_value(image, :format).to_s == 'svg'

      inline_svg_logo(image, x, y, width, height)
    rescue StandardError => e
      KitchenCrafter.log_error('exporter.rb:928', e)
      %(<rect x="#{x}" y="#{y}" width="#{width}" height="#{height}" fill="#f4f5f6" stroke="#c2413b"/><text x="#{x + 6}" y="#{y + 18}" font-size="7" fill="#c2413b">Logo unavailable: #{esc(e.message)}</text>)
    end

    def inline_svg_logo(image, x, y, width, height)
      doc = REXML::Document.new(image_value(image, :xml).to_s)
      root = doc.root
      source_w = image_value(image, :pixel_width).to_f
      source_h = image_value(image, :pixel_height).to_f
      min_x = image_value(image, :min_x).to_f
      min_y = image_value(image, :min_y).to_f
      raise 'SVG image has no usable dimensions' if
        source_w <= 0.0 || source_h <= 0.0 || width.to_f <= 0.0 || height.to_f <= 0.0

      scale = [width.to_f / source_w, height.to_f / source_h].min
      draw_w = source_w * scale; draw_h = source_h * scale
      offset_x = x.to_f + (width.to_f - draw_w) / 2.0
      offset_y = y.to_f + (height.to_f - draw_h) / 2.0
      children = root.elements.to_a.map { |child| sanitized_svg_node(child, {}) }.compact.join
      raise 'SVG contains no supported vector artwork' if children.empty?

      %(<g><rect x="#{x}" y="#{y}" width="#{width}" height="#{height}" fill="#ffffff" stroke="#b9c0c7"/><g transform="translate(#{offset_x.round(4)},#{offset_y.round(4)}) scale(#{scale.round(7)}) translate(#{(-min_x).round(4)},#{(-min_y).round(4)})">#{children}</g></g>)
    end

    def sanitized_svg_node(node, inherited)
      name = node.name.to_s.split(':').last
      allowed_containers = %w[g svg]
      allowed_shapes = %w[path rect line polygon polyline circle ellipse text]
      return nil unless allowed_containers.include?(name) || allowed_shapes.include?(name)

      styles = inherited.dup
      node.attributes.each_attribute do |attribute|
        key = attribute.name.to_s.split(':').last
        styles[key] = attribute.value.to_s if %w[fill stroke stroke-width fill-rule stroke-linecap stroke-linejoin opacity font-size font-weight text-anchor].include?(key)
      end
      node.attributes['style'].to_s.split(';').each do |entry|
        key, value = entry.split(':', 2).map { |part| part.to_s.strip }
        styles[key] = value if %w[fill stroke stroke-width fill-rule stroke-linecap stroke-linejoin opacity font-size font-weight text-anchor].include?(key)
      end
      attrs = {}
      %w[x y x1 y1 x2 y2 width height cx cy r rx ry points d transform].each do |key|
        value = node.attributes[key].to_s
        next if value.empty? || value =~ /url\s*\(|javascript:/i
        attrs[key] = value
      end
      styles.each do |key, value|
        next if value.to_s.empty? || value.to_s =~ /url\s*\(|javascript:/i
        attrs[key] = value
      end
      attr_text = attrs.map { |key, value| %(#{key}="#{esc_attr(value)}") }.join(' ')
      attr_text = " #{attr_text}" unless attr_text.empty?
      if name == 'text'
        return %(<text#{attr_text}>#{esc(node.texts.map(&:value).join)}</text>)
      end
      children = node.elements.to_a.map { |child| sanitized_svg_node(child, styles) }.compact.join
      return %(<#{name}#{attr_text}>#{children}</#{name}>) if allowed_containers.include?(name)

      %(<#{name}#{attr_text}/>)
    rescue StandardError => e
      KitchenCrafter.log_error('sanitized_svg_node', e)
      nil
    end

    def image_value(image,key)
      image[key] || image[key.to_s]
    end

    def image_payload_available?(image)
      data = image_value(image, :data)
      return true if data.is_a?(String) && !data.empty?

      path = image_value(image, :path).to_s
      File.file?(path)
    end

    # QR Model 2, version 4-L (up to 78 byte-mode characters), mask 0.
    def qr_svg(value, x, y, width)
      raw_bytes = value.to_s.encode('UTF-8').bytes
      return %(<a href="#{esc_attr(value)}"><rect x="#{x}" y="#{y}" width="#{width}" height="32" fill="#f4f7f9" stroke="#0e7490"/><text x="#{x+6}" y="#{y+20}" font-size="7" fill="#0e7490">OPEN PROJECT LINK</text></a>) if raw_bytes.length > 78
      bytes = raw_bytes; bits = [0, 1, 0, 0]
      8.times { |i| bits << ((bytes.length >> (7 - i)) & 1) }
      bytes.each { |byte| 8.times { |i| bits << ((byte >> (7 - i)) & 1) } }
      [4, 640 - bits.length].min.times { bits << 0 }; bits << 0 until bits.length % 8 == 0
      data = bits.each_slice(8).map { |a| a.reduce(0) { |n, b| (n << 1) | b } }
      pads = [0xec, 0x11]
      pad_index = 0
      while data.length < 80
        data << pads[pad_index % pads.length]
        pad_index += 1
      end
      code = data + qr_ecc(data, 20); size = 33
      modules = Array.new(size) { Array.new(size) }; reserved = Array.new(size) { Array.new(size, false) }
      finder = lambda do |row, col|
        (-1..7).each do |dy|
          (-1..7).each do |dx|
            yy = row + dy; xx = col + dx
            next if yy < 0 || xx < 0 || yy >= size || xx >= size
            reserved[yy][xx] = true
            modules[yy][xx] = dx >= 0 && dx <= 6 && dy >= 0 && dy <= 6 &&
              (dx == 0 || dx == 6 || dy == 0 || dy == 6 || (dx.between?(2, 4) && dy.between?(2, 4)))
          end
        end
      end
      finder.call(0, 0); finder.call(0, size - 7); finder.call(size - 7, 0)
      (8...size - 8).each { |i| reserved[6][i] = reserved[i][6] = true; modules[6][i] = modules[i][6] = i.even? }
      center = 26
      (-2..2).each { |dy| (-2..2).each { |dx| reserved[center + dy][center + dx] = true; modules[center + dy][center + dx] = dx.abs == 2 || dy.abs == 2 || (dx == 0 && dy == 0) } }
      15.times do |i|
        vr = i < 6 ? i : (i < 8 ? i + 1 : size - 15 + i); hr = i < 8 ? size - i - 1 : (i < 9 ? 15 - i : 14 - i)
        reserved[vr][8] = reserved[8][hr] = true; modules[vr][8] = modules[8][hr] = false
      end
      reserved[size - 8][8] = true; modules[size - 8][8] = true
      stream = code.flat_map { |byte| (0..7).map { |i| (byte >> (7 - i)) & 1 } }; bit_index = 0; row = size - 1; upward = true; col = size - 1
      while col > 0
        col -= 1 if col == 6
        loop do
          2.times do |j|
            cc = col - j
            unless reserved[row][cc]
              value_bit = bit_index < stream.length ? stream[bit_index] == 1 : false; bit_index += 1
              value_bit = !value_bit if (row + cc).even?; modules[row][cc] = value_bit
            end
          end
          break if upward ? row == 0 : row == size - 1
          row += upward ? -1 : 1
        end
        upward = !upward; col -= 2
      end
      format_bits = 0x77c4
      15.times do |i|
        bit = ((format_bits >> i) & 1) == 1; vr = i < 6 ? i : (i < 8 ? i + 1 : size - 15 + i); hr = i < 8 ? size - i - 1 : (i < 9 ? 15 - i : 14 - i)
        modules[vr][8] = modules[8][hr] = bit
      end
      cell = width.to_f / (size + 8); out = [%(<a href="#{esc_attr(value)}"><rect x="#{x}" y="#{y}" width="#{width}" height="#{width}" fill="#fff" stroke="#d5d9dd"/>)]
      size.times { |yy| size.times { |xx| out << %(<rect x="#{(x + (xx + 4) * cell).round(2)}" y="#{(y + (yy + 4) * cell).round(2)}" width="#{cell.round(2)}" height="#{cell.round(2)}" fill="#111"/>) if modules[yy][xx] } }
      out << '</a>'; out.join("\n")
    rescue StandardError => e
      KitchenCrafter.log_error('qr_svg', e)
      %(<text x="#{x}" y="#{y + 12}" font-size="8" fill="#0e7490">#{esc(truncate(value, 40))}</text>)
    end

    def qr_ecc(data, degree)
      exp = Array.new(512); log = Array.new(256, 0); value = 1
      255.times { |i| exp[i] = value; log[value] = i; value <<= 1; value ^= 0x11d if value & 0x100 != 0 }
      (255...512).each { |i| exp[i] = exp[i - 255] }
      multiply = lambda { |a, b| a == 0 || b == 0 ? 0 : exp[log[a] + log[b]] }; generator = [1]
      degree.times do |i|
        next_gen = Array.new(generator.length + 1, 0)
        generator.each_with_index { |v, j| next_gen[j] ^= v; next_gen[j + 1] ^= multiply.call(v, exp[i]) }; generator = next_gen
      end
      remainder = data + Array.new(degree, 0)
      data.length.times do |i|
        coefficient = remainder[i]; next if coefficient == 0
        generator.each_with_index { |g, j| remainder[i + j] ^= multiply.call(g, coefficient) }
      end
      remainder.last(degree)
    end

    def section_projection_parts(instance)
      parts = []
      walk_section_projection(instance.definition.entities, [], parts, Geom::Transformation.new, instance.material)
      unique = {}
      parts.each do |part|
        key = [part[:kind], part[:y0].round(2), part[:y1].round(2), part[:z0].round(2), part[:z1].round(2)]
        unique[key] ||= part
      end
      unique.values
    rescue StandardError => e
      puts "[Kitchen Crafter] section geometry harvest failed: #{e.message}"
      []
    end

    LEGACY_HARDWARE_PART_NAMES =
      %w[Hinge Hinge\ Plate Knob Handle Faucet Tap].freeze

    # New production hardware is identified by Builder metadata, not its display
    # name. Keep the legacy list for older cabinets created before part_kind was
    # stamped on definitions.
    def hardware_part?(entity, name = nil)
      return true if part_attribute_value(entity, 'part_kind').to_s.downcase == 'hardware'

      LEGACY_HARDWARE_PART_NAMES.include?((name || entity.name).to_s)
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:1094')
      LEGACY_HARDWARE_PART_NAMES.include?(name.to_s)
    end

    def section_kind_for_label(label, entity = nil, inherited_kind = nil)
      return inherited_kind if inherited_kind
      return 'hardware' if entity && hardware_part?(entity)

      low = label.to_s.downcase
      return 'glass' if low.include?('glass')
      return 'worktop' if low =~ /countertop|worktop/
      return 'hardware' if low =~ /hinge|mounting plate|handle|knob|runner|bracket|faucet|tap/
      return 'front' if low =~ /leaf|drawer front|blind front|frame front|door front/
      return 'base' if low =~ /plinth|toe kick|leg/
      return 'shelf' if low.include?('shelf')
      return 'back' if low.include?('back')

      'carcass'
    end

    def walk_section_projection(entities, path, parts, parent_transform, inherited_material = nil)
      entities.each do |entity|
        next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

        name = entity.name.to_s.strip
        next_path = name.empty? ? path : path + [name]
        transform = parent_transform * entity.transformation
        current_material = entity.material || inherited_material
        label = next_path.join(' › ')
        if hardware_part?(entity, name)
          bounds = transformed_projection_bounds(entity.definition.bounds, transform)
          parts << bounds.merge(label: label, kind: 'hardware', material: material_name(current_material)) if bounds
          next
        end

        sub = sub_entities(entity)
        faces = sub.grep(Sketchup::Face)
        unless faces.empty?
          points = faces.flat_map { |face| face.vertices.map { |vertex| vertex.position.transform(transform) } }
          bounds = projection_bounds_from_points(points)
          if bounds
            kind = section_kind_for_label(label, entity)
            material = panel_base_material(faces, current_material)
            parts << bounds.merge(label: label, kind: kind, material: material_name(material))
          end
        end
        children = sub.select { |child| child.is_a?(Sketchup::Group) || child.is_a?(Sketchup::ComponentInstance) }
        walk_section_projection(children, next_path, parts, transform, current_material) unless children.empty?
      end
    end

    def transformed_projection_bounds(bounds, transform)
      projection_bounds_from_points((0..7).map { |index| bounds.corner(index).transform(transform) })
    end

    def projection_bounds_from_points(points)
      return nil if points.empty?

      ys = points.map { |point| point.y.to_f * IN2MM }
      zs = points.map { |point| point.z.to_f * IN2MM }
      { y0: ys.min, y1: ys.max, z0: zs.min, z1: zs.max }
    end

    def section_part_fill(part, record, opts)
      case part[:kind]
      when 'front' then opts['show_hatches'] ? material_fill_for(record, opts) : '#efe6d5'
      when 'glass' then '#eaf5fa'
      when 'worktop' then '#b8aa91'
      when 'hardware' then '#69727d'
      when 'base' then '#c4cbd3'
      when 'back' then '#edf0f3'
      else '#d8dee6'
      end
    end

    # Intersect the actual cabinet faces with a cabinet-local X plane.  Unlike
    # the legacy Y-Z bounding-box projection this preserves toe-kick notches,
    # worktop profiles, shelves, face-frame rebates and any custom geometry.
    def section_cut_profiles(instance, cut_x_mm)
      profiles = []
      walk_section_cut(instance.definition.entities, [], profiles, Geom::Transformation.new,
                       instance.material, cut_x_mm.to_f, nil)
      profiles
    rescue StandardError => e
      puts "[Kitchen Crafter] true section cut failed: #{e.message}"
      []
    end

    def walk_section_cut(entities, path, profiles, parent_transform, inherited_material,
                         cut_x_mm, inherited_kind = nil)
      entities.each do |entity|
        next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

        name = entity.name.to_s.strip
        next_path = name.empty? ? path : path + [name]
        transform = parent_transform * entity.transformation
        current_material = entity.material || inherited_material
        current_kind = hardware_part?(entity, name) ? 'hardware' : inherited_kind
        sub = sub_entities(entity)
        faces = sub.grep(Sketchup::Face)
        unless faces.empty?
          segments = faces.flat_map do |face|
            loops = face.loops.map do |loop|
              loop.vertices.map do |vertex|
                point = vertex.position.transform(transform)
                [point.x.to_f * IN2MM, point.y.to_f * IN2MM, point.z.to_f * IN2MM]
              end
            end
            section_face_loops_segments(loops, cut_x_mm)
          end
          material = panel_base_material(faces, current_material)
          label = next_path.join(' › ')
          section_loops_from_segments(segments).each do |polygon|
            profiles << { polygon: polygon, label: label,
                          kind: section_kind_for_label(label, entity, current_kind),
                          material: material_name(material), area: polygon_area_2d(polygon).abs }
          end
        end
        children = sub.select { |child| child.is_a?(Sketchup::Group) || child.is_a?(Sketchup::ComponentInstance) }
        unless children.empty?
          walk_section_cut(children, next_path, profiles, transform, current_material,
                           cut_x_mm, current_kind)
        end
      end
    end

    def section_face_loops_segments(loops, cut_x_mm)
      segments = loops.flat_map { |points| section_face_cut_segments(points, cut_x_mm) }
      return segments if loops.size <= 1 || segments.empty?
      # A coplanar face contributes its complete outer and inner boundaries.
      return segments if loops.flatten(1).all? { |point| (point[0] - cut_x_mm).abs <= 0.05 }

      # All intersections of this face lie on one line. Every boundary
      # crossing toggles inside/outside, including crossings of interior holes.
      points = segments.flatten(1)
      axis = [0, 1].max_by { |i| values = points.map { |p| p[i] }; values.max - values.min }
      points.sort_by { |p| p[axis] }.each_slice(2).select do |left, right|
        right && (right[axis] - left[axis]).abs > 0.05
      end
    end

    def section_face_cut_segments(points, cut_x_mm, tolerance = 0.05)
      return [] if points.size < 2

      coplanar = []
      hits = []
      points.each_with_index do |a, index|
        b = points[(index + 1) % points.size]
        da = a[0] - cut_x_mm
        db = b[0] - cut_x_mm
        if da.abs <= tolerance && db.abs <= tolerance
          coplanar << [[a[1], a[2]], [b[1], b[2]]]
        elsif da.abs <= tolerance
          hits << [a[1], a[2]]
        elsif db.abs <= tolerance
          hits << [b[1], b[2]]
        elsif (da < 0 && db > 0) || (da > 0 && db < 0)
          ratio = da / (da - db)
          hits << [a[1] + (b[1] - a[1]) * ratio, a[2] + (b[2] - a[2]) * ratio]
        end
      end
      return coplanar unless coplanar.empty?

      unique = hits.each_with_object([]) do |point, out|
        out << point unless out.any? { |other| (other[0] - point[0]).abs <= tolerance && (other[1] - point[1]).abs <= tolerance }
      end
      return [] if unique.size < 2
      # A SketchUp face is normally convex, but pairing ordered intersections
      # also produces sensible segments for imported concave face loops.
      axis = (unique.map { |p| p[0] }.max - unique.map { |p| p[0] }.min).abs >=
             (unique.map { |p| p[1] }.max - unique.map { |p| p[1] }.min).abs ? 0 : 1
      unique.sort_by! { |point| point[axis] }
      unique.each_slice(2).select { |pair| pair.size == 2 }
    end

    def section_point_key(point, tolerance = 0.20)
      "#{(point[0].to_f / tolerance).round}:#{(point[1].to_f / tolerance).round}"
    end

    def section_loops_from_segments(segments)
      nodes = {}
      edges = []
      seen = {}
      segments.each do |segment|
        next unless segment && segment.size == 2
        a, b = segment
        ka = section_point_key(a); kb = section_point_key(b)
        next if ka == kb
        key = [ka, kb].sort.join('|')
        next if seen[key]
        seen[key] = true
        [[ka, a], [kb, b]].each do |node_key, point|
          row = (nodes[node_key] ||= [0.0, 0.0, 0])
          row[0] += point[0].to_f; row[1] += point[1].to_f; row[2] += 1
        end
        edges << [ka, kb]
      end
      points = nodes.each_with_object({}) { |(key, row), out| out[key] = [row[0] / row[2], row[1] / row[2]] }
      adjacency = Hash.new { |hash, key| hash[key] = [] }
      edges.each_with_index do |(a, b), index|
        adjacency[a] << [index, b]
        adjacency[b] << [index, a]
      end
      used = {}
      loops = []
      edges.each_with_index do |(start, first), edge_index|
        next if used[edge_index]
        polygon = [points[start]]
        previous = start
        current = first
        next_edge = edge_index
        closed = false
        (edges.size + 2).times do
          used[next_edge] = true
          polygon << points[current]
          if current == start
            closed = true
            break
          end
          choices = adjacency[current].reject { |candidate_index, _other| used[candidate_index] }
          break if choices.empty?
          choice = choices.find { |_candidate_index, other| other != previous } || choices.first
          previous = current
          next_edge, current = choice
        end
        polygon.pop if closed && polygon.last == polygon.first
        loops << polygon if closed && polygon.size >= 3 && polygon_area_2d(polygon).abs > 0.5
      end
      loops
    end

    def polygon_area_2d(points)
      return 0.0 if points.size < 3
      points.each_with_index.reduce(0.0) do |sum, (point, index)|
        following = points[(index + 1) % points.size]
        sum + point[0] * following[1] - following[0] * point[1]
      end / 2.0
    end

    def polygon_centroid_2d(points)
      area6 = polygon_area_2d(points) * 6.0
      return [points.map { |p| p[0] }.reduce(0.0, :+) / points.size.to_f,
              points.map { |p| p[1] }.reduce(0.0, :+) / points.size.to_f] if area6.abs < 0.001
      cx = 0.0; cy = 0.0
      points.each_with_index do |point, index|
        following = points[(index + 1) % points.size]
        cross = point[0] * following[1] - following[0] * point[1]
        cx += (point[0] + following[0]) * cross
        cy += (point[1] + following[1]) * cross
      end
      [cx / area6, cy / area6]
    end

    def section_hatch_svg(points, spacing = 7.0)
      return '' if points.size < 3
      sums = points.map { |point| point[0] + point[1] }
      first = (sums.min / spacing).floor * spacing
      lines = []
      value = first
      while value <= sums.max + spacing
        hits = []
        points.each_with_index do |a, index|
          b = points[(index + 1) % points.size]
          da = a[0] + a[1] - value; db = b[0] + b[1] - value
          next if da * db > 0 || (da - db).abs < 0.0001
          ratio = da / (da - db)
          next if ratio < -0.0001 || ratio > 1.0001
          hits << [a[0] + (b[0] - a[0]) * ratio, a[1] + (b[1] - a[1]) * ratio]
        end
        hits.sort_by! { |point| point[0] }
        hits.each_slice(2) do |pair|
          next unless pair.size == 2
          lines << %(<line x1="#{pair[0][0].round(2)}" y1="#{pair[0][1].round(2)}" x2="#{pair[1][0].round(2)}" y2="#{pair[1][1].round(2)}" stroke="#66717c" stroke-width="0.38" opacity="0.48"/>)
        end
        value += spacing
      end
      lines.join("\n")
    end

    def build_section_page(records, unit, opts, page_w, page_h)
      factor, ulabel, dec = unit
      fmt = lambda { |mm| "#{(mm.to_f / factor).round(dec)} #{ulabel}" }
      out = []
      col_w = (page_w - 90) / [records.size, 1].max
      records.each_with_index do |record, index|
        record = installed_dimensions(record)
        spec = record[:spec] || {}
        bounds = record[:inst].definition.bounds
        local_min_x = bounds.min.x.to_f * IN2MM
        local_max_x = bounds.max.x.to_f * IN2MM
        requested_cut = spec['section_x_mm'] || spec['section_cut_x_mm'] || spec['section_cut_x']
        cut_x = if requested_cut.to_s.strip.empty?
                  (local_min_x + local_max_x) / 2.0
                else
                  local_min_x + requested_cut.to_f
                end
        cut_x = [[cut_x, local_min_x + 0.05].max, local_max_x - 0.05].min
        profiles = section_cut_profiles(record[:inst], cut_x)
        true_cut = !profiles.empty?
        if profiles.empty?
          profiles = section_projection_parts(record[:inst]).map do |part|
            part.merge(polygon: [[part[:y0], part[:z0]], [part[:y1], part[:z0]],
                                 [part[:y1], part[:z1]], [part[:y0], part[:z1]]],
                       area: (part[:y1] - part[:y0]).abs * (part[:z1] - part[:z0]).abs)
          end
        end
        if profiles.empty?
          profiles = [{ polygon: [[0.0, 0.0], [record[:d].to_f, 0.0], [record[:d].to_f, record[:h].to_f], [0.0, record[:h].to_f]],
                        label: 'Legacy cabinet envelope', kind: 'carcass', material: '', area: record[:d].to_f * record[:h].to_f }]
        end
        all_points = profiles.flat_map { |profile| profile[:polygon] }
        min_depth = [all_points.map { |point| point[0] }.min, 0.0].min
        max_depth = [all_points.map { |point| point[0] }.max, record[:d].to_f].max
        overall_depth = [max_depth - min_depth, 1.0].max
        install_z = record[:zmin].to_f
        geometry_top = all_points.map { |point| point[1] + install_z }.max
        overall_top = [geometry_top, install_z + record[:h].to_f].max
        available_h = page_h - 205
        scale = [col_w * 0.55 / overall_depth, available_h / [overall_top, 1.0].max, 0.50].min
        x0 = records.size == 1 ? page_w * 0.24 : 48 + index * col_w
        top_y = 88
        floor_y = top_y + overall_top * scale
        depth_px = overall_depth * scale
        out << %(<text x="#{x0}" y="#{top_y - 20}" font-size="11" font-weight="bold">SECTION S-#{esc(record[:num])}</text>)
        method_label = true_cut ? "TRUE CUT @ X #{fmt.call(cut_x - local_min_x)}" : 'FALLBACK Y–Z PROJECTION'
        out << %(<text x="#{x0}" y="#{top_y - 7}" font-size="7" fill="#59616a">#{esc(method_label)} · #{profiles.size} intersected profile#{profiles.size == 1 ? '' : 's'}</text>)
        # Large envelopes first and small/high-value details last, so shelves,
        # fronts and hardware remain legible instead of disappearing underneath.
        ordered = profiles.sort_by { |profile| -profile[:area].to_f }
        ordered.each do |profile|
          page_polygon = profile[:polygon].map do |depth, z|
            [x0 + (depth - min_depth) * scale, floor_y - (z + install_z) * scale]
          end
          dash = profile[:kind] == 'hardware' ? ' stroke-dasharray="2 2"' : ''
          out << %(<polygon points="#{page_polygon.map { |p| "#{p[0].round(2)},#{p[1].round(2)}" }.join(' ')}" fill="#{section_part_fill(profile, record, opts)}" fill-opacity="#{profile[:kind] == 'hardware' ? '0.72' : '0.92'}" stroke="#{LINE}" stroke-width="#{profile[:kind] == 'front' ? '1.1' : '0.65'}"#{dash}/>)
          out << section_hatch_svg(page_polygon) if opts['show_hatches'] && profile[:kind] != 'hardware' && true_cut
        end
        callouts = profiles.reject { |profile| profile[:kind] == 'carcass' && profile[:area].to_f > record[:d].to_f * record[:h].to_f * 0.35 }
                           .sort_by { |profile| [profile[:kind] == 'hardware' ? 0 : 1, -profile[:area].to_f] }
                           .uniq { |profile| [profile[:label], profile[:kind]] }.first(6)
        label_x = x0 + depth_px + 16
        callouts.each_with_index do |profile, callout_index|
          centroid = polygon_centroid_2d(profile[:polygon])
          from_x = x0 + (centroid[0] - min_depth) * scale
          from_y = floor_y - (centroid[1] + install_z) * scale
          to_y = top_y + 22 + callout_index * 17
          text = [profile[:label].to_s.split(' › ').last, profile[:material]].reject { |value| value.to_s.empty? }.join(' · ')
          out << %(<path d="M #{from_x.round(1)} #{from_y.round(1)} L #{(label_x - 5).round(1)} #{to_y.round(1)} L #{label_x.round(1)} #{to_y.round(1)}" fill="none" stroke="#59616a" stroke-width="0.55"/>)
          out << %(<circle cx="#{from_x.round(1)}" cy="#{from_y.round(1)}" r="1.8" fill="#59616a"/>)
          out << %(<text x="#{label_x.round(1)}" y="#{(to_y + 3).round(1)}" font-size="6.5" fill="#3f4851">#{esc(truncate(text, records.size == 1 ? 42 : 23))}</text>)
        end
        service_mm = (spec['service_void_mm'] || spec['service_void'] || spec['service_gap']).to_f
        if service_mm > 0
          service_x = x0 + depth_px
          out << %(<rect x="#{service_x.round(1)}" y="#{(floor_y - record[:h].to_f * scale - install_z * scale).round(1)}" width="#{(service_mm * scale).round(1)}" height="#{(record[:h].to_f * scale).round(1)}" fill="none" stroke="#5b7fa3" stroke-dasharray="4 3"/>)
          out << %(<text x="#{(service_x + service_mm * scale + 4).round(1)}" y="#{(floor_y - (record[:h].to_f + install_z) * scale + 10).round(1)}" font-size="7" fill="#466987">Stamped service void #{esc(fmt.call(service_mm))}</text>)
        end
        out << %(<line x1="#{x0 - 18}" y1="#{floor_y.round(1)}" x2="#{(x0 + depth_px + [service_mm * scale, 0].max + 28).round(1)}" y2="#{floor_y.round(1)}" stroke="#555" stroke-width="1.5"/>)
        cabinet_top = floor_y - (record[:h].to_f + install_z) * scale
        cabinet_bottom = floor_y - install_z * scale
        out << dim_v(x0 - 16, cabinet_top, cabinet_bottom, fmt.call(record[:h]))
        out << dim_v(x0 - 30, top_y, floor_y, "AFF #{fmt.call(overall_top)}") if install_z > 1
        out << dim_h(x0, x0 + depth_px, floor_y + 24, "overall #{fmt.call(overall_depth)}")
        key_parts = profiles.reject { |part| part[:kind] == 'carcass' }.map { |part| part[:kind] }.uniq
        legend = key_parts.empty? ? 'carcass envelope' : key_parts.join(' · ')
        out << %(<text x="#{x0}" y="#{floor_y + 47}" font-size="8" fill="#59616a">#{true_cut ? 'Cut through actual model faces' : 'Projected from model geometry'}: #{esc(legend)}. Verify services, fixings and appliance clearances on site.</text>)
      end
      blank_sheet("Cabinet sections - #{records.map { |record| record[:num] }.join(', ')}", out.join("\n"), opts, page_w, page_h, 'Geometry-derived sections linked from plan and elevations')
    end

    def actual_handle_choices(instance)
      found = []
      scan = lambda do |entities|
        entities.each do |entity|
          next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

          if entity.name.to_s == 'Handle'
            style = entity.get_attribute(Builder.adict_for(entity), 'handle_style').to_s
            next if style.empty?

            found << {
              style: style,
              size: entity.get_attribute(Builder.adict_for(entity), 'handle_size').to_i,
              color: entity.get_attribute(Builder.adict_for(entity), 'handle_color').to_s,
              overall: entity.get_attribute(Builder.adict_for(entity), 'handle_overall_length'),
              cc: entity.get_attribute(Builder.adict_for(entity), 'handle_cc'),
              diameter: entity.get_attribute(Builder.adict_for(entity), 'handle_diameter'),
              profile: entity.get_attribute(Builder.adict_for(entity), 'handle_profile'),
              projection: entity.get_attribute(Builder.adict_for(entity), 'handle_projection'),
              placement: entity.get_attribute(Builder.adict_for(entity), 'handle_placement'),
              orientation: entity.get_attribute(Builder.adict_for(entity), 'handle_orientation'),
              manufacturer: entity.get_attribute(Builder.adict_for(entity), 'handle_manufacturer'),
              sku: entity.get_attribute(Builder.adict_for(entity), 'handle_sku')
            }
          else
            scan.call(sub_entities(entity))
          end
        end
      end
      scan.call(instance.definition.entities)
      found.uniq
    rescue StandardError => e
      puts "[Kitchen Crafter] handle export scan failed: #{e.message}"
      []
    end

    def one_handle_description(style, size, color, metadata = nil)
      labels = {
        'round_bar' => 'Round bar', 'square_bar' => 'Square bar',
        't_bar' => 'T-bar', 'arch' => 'Arch pull', 'bow' => 'Bow pull',
        'knob' => 'Round knob', 'edge' => 'Edge pull', 'cup_pull' => 'Cup pull',
        'ring_pull' => 'Ring pull', 'leather_tab' => 'Leather tab',
        'recessed_pull' => 'Recessed pull'
      }
      tone = color.to_s =~ /\A#[0-9a-fA-F]{6}\z/ ? color.upcase : '#9FA4AA'
      label = labels[style] || 'Round bar'
      detail = if style == 'knob'
                 ''
               elsif %w[round_bar square_bar arch bow cup_pull ring_pull leather_tab recessed_pull].include?(style)
                 " · #{size.to_i} mm c/c"
               else
                 " · #{size.to_i} mm selection"
               end
      meta = metadata || {}
      extras = []
      overall = meta[:overall] || meta['handle_overall_length'] || meta['handle_length']
      cc = meta[:cc] || meta['handle_cc']
      diameter = meta[:diameter] || meta['handle_diameter']
      projection = meta[:projection] || meta['handle_projection']
      profile = meta[:profile] || meta['handle_profile']
      placement = meta[:placement] || meta['handle_placement']
      orientation = meta[:orientation] || meta['handle_orientation']
      manufacturer = meta[:manufacturer] || meta['handle_manufacturer']
      sku = meta[:sku] || meta['handle_sku']
      extras << "#{overall.to_f.round} mm overall" if overall.to_f > 0
      extras << "#{cc.to_f.round} mm c/c" if cc.to_f > 0 && !detail.include?("#{cc.to_i} mm c/c")
      extras << "Ø#{diameter.to_f.round(1)} mm" if diameter.to_f > 0
      extras << "#{projection.to_f.round(1)} mm projection" if projection.to_f > 0
      extras << profile.to_s unless profile.to_s.empty?
      extras << [placement, orientation].map(&:to_s).reject(&:empty?).join(' / ') unless placement.to_s.empty? && orientation.to_s.empty?
      extras << [manufacturer, sku].map(&:to_s).reject(&:empty?).join(' ') unless manufacturer.to_s.empty? && sku.to_s.empty?
      ["#{label}#{detail} · #{tone}", extras.join(' · ')].reject(&:empty?).join(' · ')
    end

    def handle_description(spec, instance = nil)
      actual = instance ? actual_handle_choices(instance) : []
      return actual.map { |h| one_handle_description(h[:style], h[:size], h[:color], h) }.join(' / ') unless actual.empty?

      style = spec['handle_style'].to_s
      style = 'auto' if style.empty?
      return 'Integrated J-pull' if spec['style'].to_s == 'scandi'
      return 'No handles' if style == 'none' || (style == 'auto' && spec['style'].to_s == 'smooth')

      size = spec['handle_size'].to_i
      size = 128 unless [96, 128, 192, 320].include?(size)
      color = spec['handle_color'].to_s
      color = '#9fa4aa' unless color =~ /\A#[0-9a-fA-F]{6}\z/

      if style == 'auto'
        if spec['category'].to_s == 'Wall' || export_boolean(spec['wall'], false)
          style = 'knob'
        elsif spec['category'].to_s == 'Tall'
          # Tall units may contain both top-grip and bottom-grip leaves.
          return [one_handle_description('round_bar', size, color, spec),
                  one_handle_description('knob', 0, color, spec)].join(' / ')
        else
          style = 'round_bar'
        end
      end
      one_handle_description(style, size, color, spec)
    end

    def metadata_hash(value)
      parsed = value.is_a?(String) ? (JSON.parse(value) rescue KitchenCrafter.swallow('exporter.rb:1552', {})) : value
      parsed.is_a?(Hash) ? parsed : {}
    end

    def metadata_array(value)
      parsed = value.is_a?(String) ? (JSON.parse(value) rescue KitchenCrafter.swallow('exporter.rb:1772', [])) : value
      return parsed if parsed.is_a?(Array)
      return [] unless parsed.is_a?(Hash)

      parsed.map do |key, row|
        row.is_a?(Hash) ? { 'path' => key.to_s }.merge(row) : { 'path' => key.to_s, 'value' => row }
      end
    end

    def finish_slots(spec)
      metadata_hash(spec['finish_slots'] || spec[:finish_slots])
    end

    def finish_slot_label(slots, keys, fallback = '')
      key = Array(keys).find { |candidate| slots.key?(candidate) || slots.key?(candidate.to_sym) }
      value = key ? (slots[key] || slots[key.to_sym]) : nil
      if value.is_a?(Hash)
        value = value['label'] || value[:label] || value['name'] || value[:name] || value['value'] || value[:value]
      end
      value.to_s.strip.empty? ? fallback.to_s : value.to_s
    end

    def front_finish_label(spec, slots = finish_slots(spec))
      fallback = %w[color material].include?(spec['ftype'].to_s) ? spec['fvalue'].to_s : spec['style'].to_s
      finish_slot_label(slots, %w[front fronts door doors], fallback.empty? ? 'Not specified' : fallback)
    end

    def texture_metadata_label(spec)
      width = (spec['texture_width_mm'] || spec['texture_physical_width'] || spec['texture_width']).to_f
      height = (spec['texture_height_mm'] || spec['texture_physical_height'] || spec['texture_height']).to_f
      rotation = (spec['texture_rotation'] || spec['texture_rotation_deg']).to_f
      scale = spec['texture_scale'] || spec['texture_scale_x']
      scale_y = spec['texture_scale_y']
      offset_x = spec['texture_offset_x'] || spec['texture_u_offset']
      offset_y = spec['texture_offset_y'] || spec['texture_v_offset']
      parts = []
      parts << "#{width.round}×#{height.round} mm tile" if width > 0 && height > 0
      if scale && scale.to_f > 0
        scale_text = scale_y && scale_y.to_f > 0 && (scale_y.to_f - scale.to_f).abs > 0.001 ? "#{scale.to_f.round(3)}×#{scale_y.to_f.round(3)} scale" : "#{scale.to_f.round(3)}× scale"
        parts << scale_text
      end
      parts << "#{rotation.round(1)}°" unless rotation.abs < 0.01
      parts << "offset #{offset_x.to_f.round(2)},#{offset_y.to_f.round(2)}" if offset_x || offset_y
      parts.join(' · ')
    end

    def finish_schedule_rows(records)
      records.sort_by { |r| stable_ref_sort(r[:num]) }.map do |r|
        s = r[:spec] || {}
        slots = finish_slots(s)
        finish = front_finish_label(s, slots)
        carcass = finish_slot_label(slots, %w[carcass case], s['carcass_finish'])
        interior = finish_slot_label(slots, %w[interior shelves shelf], s['interior_finish'])
        plinth = finish_slot_label(slots, %w[plinth toe_kick base], s['plinth_finish'])
        worktop = finish_slot_label(slots, %w[worktop countertop counter], s['worktop_finish'])
        edge = finish_slot_label(slots, %w[edge edges edge_band edge_bands], s['edge_bands'] || s['edge'])
        front_hex = [finish, s['fvalue']].map { |value| value.to_s[/#[0-9a-fA-F]{6}/] }.compact.first
        { ref: r[:num], item: "#{r[:category]} #{r[:front]}", door: s['style'].to_s,
          finish: finish, finish_color: front_hex,
          texture: texture_metadata_label(s),
          handle: handle_description(s, r[:inst]),
          carcass: [carcass, interior].reject { |v| v.to_s.empty? }.join(' / '),
          worktop: [plinth, worktop].reject { |v| v.to_s.empty? }.join(' / '),
          edge: edge.to_s }
      end
    end

    def fabrication_metadata_label(spec)
      labels = {
        'shelf_pin_mode' => 'Shelf pins', 'joinery' => 'Joinery'
      }
      labels.map do |key, label|
        value = spec[key]
        next if value.nil? || value.to_s.strip.empty? ||
                !export_boolean(value, true) &&
                %w[false 0 no].include?(value.to_s.strip.downcase)
        value = 'included' if export_boolean(value, false)
        "#{label}: #{value.to_s.tr('_', ' ')}"
      end.compact.join(' · ')
    end

    def build_finish_schedule_page(rows, opts, page_w, page_h, page_index)
      headers = ['Ref', 'Cabinet', 'Door style', 'Front finish', 'Carcass / interior', 'Plinth / worktop', 'Edges', 'Handle']
      inner = page_w - 84.0
      xs = [0.0, 0.055, 0.215, 0.33, 0.49, 0.64, 0.77, 0.875].map { |fraction| 42 + inner * fraction }
      out = [table_header_svg(headers, xs, 78, page_w)]
      rows.each_with_index do |row, idx|
        y = 105 + idx * 24
        finish_text = [row[:finish], row[:texture]].reject { |v| v.to_s.empty? }.join(' · ')
        vals = [row[:ref], row[:item], row[:door], finish_text, row[:carcass], row[:worktop], row[:edge], row[:handle]]
        vals.each_with_index do |v, i|
          x = xs[i]
          if i == 3 && row[:finish_color]
            out << %(<rect x="#{x}" y="#{y - 10}" width="10" height="10" rx="2" fill="#{row[:finish_color]}" stroke="#777" stroke-width="0.5"/>)
            x += 14
          end
          limit = i == 1 ? 21 : (i == 7 ? (page_w < 900 ? 19 : 28) : 18)
          out << %(<text x="#{x}" y="#{y}" font-size="8">#{esc(truncate(v.to_s.empty? ? '-' : v, limit))}</text>)
        end
        out << %(<line x1="42" y1="#{y + 7}" x2="#{page_w - 42}" y2="#{y + 7}" stroke="#e4e7eb" stroke-width="0.6"/>)
      end
      blank_sheet("Finish schedule - #{page_index + 1}", out.join("\n"), opts, page_w, page_h, 'Client selections and fabrication finishes')
    end

    def worktop_record?(record)
      spec = record[:spec] || {}
      return true if export_boolean(spec['countertop'], false)

      record[:category].to_s == 'Accessories' && %w[countertop worktop].include?(record[:front].to_s)
    end

    # Return real top-face loops in world millimetres.  The outer loop is the
    # slab perimeter and inner loops are manufactured openings produced by the
    # smart-cutout system.  Imported/custom non-rectangular tops therefore flow
    # through the plan, fabrication sheet and DXF without being boxed in.
    def worktop_slabs(record)
      return record[:_worktop_slabs] if record.key?(:_worktop_slabs)

      slabs = []
      walk_worktop_geometry(record[:inst].definition.entities, record[:inst].transformation,
                            slabs, [], record[:inst].material)
      record[:_worktop_slabs] = slabs
    rescue StandardError => e
      puts "[Kitchen Crafter] worktop geometry harvest failed: #{e.message}"
      record[:_worktop_slabs] = []
    end

    def walk_worktop_geometry(entities, parent_transform, slabs, path, inherited_material)
      entities.each do |entity|
        next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

        name = entity.name.to_s.strip
        next_path = name.empty? ? path : path + [name]
        transform = parent_transform * entity.transformation
        material = entity.material || inherited_material
        sub = sub_entities(entity)
        if next_path.join(' ').to_s =~ /countertop|worktop/i
          slab_count_before = slabs.size
          faces = sub.grep(Sketchup::Face)
          top_faces = faces.select do |face|
            normal = face.normal.transform(transform)
            normal.z.to_f > 0.70
          end
          unless top_faces.empty?
            highest = top_faces.map do |face|
              face.vertices.map { |vertex| vertex.position.transform(transform).z.to_f * IN2MM }.max
            end.max
            top_faces.each do |face|
              face_z = face.vertices.map { |vertex| vertex.position.transform(transform).z.to_f * IN2MM }.max
              next if (highest - face_z).abs > 0.5
              loops = face.loops.map do |loop|
                loop.vertices.map do |vertex|
                  point = vertex.position.transform(transform)
                  [point.x.to_f * IN2MM, point.y.to_f * IN2MM]
                end
              end
              next if loops.empty?
              outer = if face.respond_to?(:outer_loop)
                        outer_index = face.loops.index(face.outer_loop)
                        loops.delete_at(outer_index || 0)
                      else
                        loops.delete_at(loops.each_index.max_by { |index| polygon_area_2d(loops[index]).abs })
                      end
              next if outer.nil? || outer.size < 3
              slabs << { perimeter: outer, cutouts: loops.select { |loop| loop.size >= 3 },
                         z: face_z, label: next_path.join(' › '), material: material_name(material) }
            end
            next if slabs.size > slab_count_before
          end
        end
        children = sub.select { |child| child.is_a?(Sketchup::Group) || child.is_a?(Sketchup::ComponentInstance) }
        walk_worktop_geometry(children, transform, slabs, next_path, material) unless children.empty?
      end
    end

    def worktop_edge_code_map(record, opts = nil)
      spec = record[:spec] || {}
      explicit = metadata_hash(spec['worktop_edge_codes'] || spec['countertop_edge_codes'] || spec['edge_codes'])
      selected = opts && opts['worktop_edge'].to_s
      selected = spec['worktop_edge'].to_s if selected.to_s.empty?
      selected = 'E1' if selected.to_s.empty?
      {
        'front' => (explicit['front'] || explicit[:front] || selected).to_s,
        'back' => (explicit['back'] || explicit[:back] || 'W').to_s,
        'left' => (explicit['left'] || explicit[:left] || 'E2').to_s,
        'right' => (explicit['right'] || explicit[:right] || 'E2').to_s
      }
    end

    def worktop_edge_side(record, a, b)
      lateral = record[:local_width_axis] || record[:lateral]
      facing = record[:local_depth_axis] || record[:facing]
      dx = b[0].to_f - a[0].to_f; dy = b[1].to_f - a[1].to_f
      midpoint = [(a[0].to_f + b[0].to_f) / 2.0 - record[:center][0].to_f,
                  (a[1].to_f + b[1].to_f) / 2.0 - record[:center][1].to_f]
      along_lateral = (dx * lateral[0] + dy * lateral[1]).abs
      along_facing = (dx * facing[0] + dy * facing[1]).abs
      if along_lateral >= along_facing
        midpoint[0] * facing[0] + midpoint[1] * facing[1] < 0 ? 'front' : 'back'
      else
        midpoint[0] * lateral[0] + midpoint[1] * lateral[1] < 0 ? 'left' : 'right'
      end
    end

    def worktop_cutout_description(record, perimeter, cutout, fmt)
      lateral = record[:local_width_axis] || record[:lateral]
      facing = record[:local_depth_axis] || record[:facing]
      project = lambda { |point, axis| point[0].to_f * axis[0] + point[1].to_f * axis[1] }
      slab_x = perimeter.map { |point| project.call(point, lateral) }
      slab_y = perimeter.map { |point| project.call(point, facing) }
      cut_x = cutout.map { |point| project.call(point, lateral) }
      cut_y = cutout.map { |point| project.call(point, facing) }
      width = cut_x.max - cut_x.min; depth = cut_y.max - cut_y.min
      from_left = cut_x.min - slab_x.min
      from_front = cut_y.min - slab_y.min
      "CUT-OUT #{fmt.call(width)} × #{fmt.call(depth)} · X #{fmt.call(from_left)} · Y #{fmt.call(from_front)}"
    end

    def worktop_footprint(record)
      actual = worktop_slabs(record).first
      return actual[:perimeter].map(&:dup) if actual && actual[:perimeter].size >= 3

      foot = Array(record[:foot]).map(&:dup)
      return foot unless foot.size == 4
      # Island footprints are already the finished worktop envelope. Applying
      # the ordinary base-cabinet fallback overhang again would enlarge the slab
      # a second time whenever actual top-face harvesting is unavailable.
      return foot if %w[Accessories Island].include?(record[:category].to_s)

      spec = record[:spec] || {}
      overhang = (spec['worktop_front_overhang'] || spec['countertop_overhang'] || OVERHANG_MM).to_f
      overhang = OVERHANG_MM if overhang < 0
      facing_x, facing_y = record[:facing]
      foot[0] = [foot[0][0] - overhang * facing_x, foot[0][1] - overhang * facing_y]
      foot[1] = [foot[1][0] - overhang * facing_x, foot[1][1] - overhang * facing_y]
      foot
    end

    def build_countertop_page(runs, records, unit, opts, page_w, page_h)
      factor, ulabel, dec = unit
      fmt = lambda { |mm| "#{(mm.to_f / factor).round(dec)} #{ulabel}" }
      tops = records.select { |r| worktop_record?(r) }
      slab_rows = tops.flat_map do |record|
        actual = worktop_slabs(record)
        actual.empty? ? [{ perimeter: worktop_footprint(record), cutouts: [], record: record, actual: false }] :
                         actual.map { |slab| slab.merge(record: record, actual: true) }
      end
      pts = slab_rows.flat_map { |slab| slab[:perimeter] }
      minx=pts.map{|p|p[0]}.min; maxx=pts.map{|p|p[0]}.max; miny=pts.map{|p|p[1]}.min; maxy=pts.map{|p|p[1]}.max
      ps = [[(page_w-120)/[maxx-minx,1].max,(page_h-230)/[maxy-miny,1].max].min,0.35].min
      tx=lambda{|x,y|[60+(x-minx)*ps,80+(maxy-y)*ps]}
      out=[]
      edge_legend = {}
      slab_rows.each do |slab|
        r = slab[:record]
        spec = r[:spec] || {}
        footprint = slab[:perimeter]
        out << %(<polygon points="#{ptlist(footprint,tx)}" fill="#eee7d8" stroke="#{LINE}" stroke-width="1.8"/>)
        c=tx.call(r[:center][0],r[:center][1]); out << plan_tag(r[:num],c[0],c[1])
        slots = finish_slots(spec)
        finish = finish_slot_label(slots, %w[worktop countertop counter], spec['worktop_finish'])
        unless finish.to_s.empty?
          out << %(<text x="#{c[0]}" y="#{c[1] + 23}" font-size="7" text-anchor="middle" fill="#59616a">#{esc(truncate(finish, 28))}</text>)
        end
        codes = worktop_edge_code_map(r, opts)
        footprint.each_with_index do |a_world, edge_index|
          b_world = footprint[(edge_index + 1) % footprint.size]
          side = worktop_edge_side(r, a_world, b_world)
          code = codes[side]
          edge_legend[code] ||= side
          a = tx.call(a_world[0], a_world[1]); b = tx.call(b_world[0], b_world[1])
          color = side == 'front' ? '#9a5b0b' : '#65717d'
          out << %(<line x1="#{a[0]}" y1="#{a[1]}" x2="#{b[0]}" y2="#{b[1]}" stroke="#{color}" stroke-width="#{side == 'front' ? '2.6' : '1.15'}"/>)
          out << %(<text x="#{((a[0] + b[0]) / 2.0).round(1)}" y="#{((a[1] + b[1]) / 2.0 - 3).round(1)}" font-size="6.5" text-anchor="middle" fill="#{color}">#{esc(code)}</text>) unless code.empty?
        end
        slab[:cutouts].each_with_index do |cutout, cutout_index|
          out << %(<polygon points="#{ptlist(cutout, tx)}" fill="#fff" stroke="#c2413b" stroke-width="1.4" stroke-dasharray="5 3"/>)
          centroid = polygon_centroid_2d(cutout)
          point = tx.call(centroid[0], centroid[1])
          label_y = [point[1] - 10 - cutout_index * 12, 76].max
          description = worktop_cutout_description(r, footprint, cutout, fmt)
          out << %(<line x1="#{point[0].round(1)}" y1="#{point[1].round(1)}" x2="#{(point[0] + 18).round(1)}" y2="#{label_y.round(1)}" stroke="#9f302b" stroke-width="0.7"/>)
          out << %(<text x="#{(point[0] + 21).round(1)}" y="#{(label_y + 3).round(1)}" font-size="7" fill="#9f302b">#{esc(description)}</text>)
        end
      end
      runs.each do |run|
        bases=run[:items].select{|r|tops.include?(r)}.sort_by{|r|r[:s]}
        bases.each_cons(2) do |a,b|
          ar=a[:s]+a[:w]/2.0; bl=b[:s]-b[:w]/2.0; next if (bl-ar).abs>80
          fraction = (ar + bl - 2 * a[:s]) / (2.0 * (b[:s] - a[:s]))
          x = a[:center][0] + fraction * (b[:center][0] - a[:center][0])
          y = a[:center][1] + fraction * (b[:center][1] - a[:center][1])
          p = tx.call(x,y)
          out << %(<circle cx="#{p[0]}" cy="#{p[1]}" r="7" fill="#fff" stroke="#9a5b0b"/><text x="#{p[0]+10}" y="#{p[1]+3}" font-size="8" fill="#9a5b0b">JOINT</text>)
        end
      end
      Array(opts['_context']).select{|c|c['name'].to_s=~/sink|cooktop|hob/i}.each do |c|
        p1=tx.call(c['minx'],c['miny']);p2=tx.call(c['maxx'],c['maxy']);x=[p1[0],p2[0]].min;y=[p1[1],p2[1]].min
        out << %(<rect x="#{x}" y="#{y}" width="#{(p2[0]-p1[0]).abs}" height="#{(p2[1]-p1[1]).abs}" fill="none" stroke="#c2413b" stroke-dasharray="5 3"/><text x="#{x}" y="#{y-4}" font-size="8">CUT-OUT: #{esc(c['name'])}</text>)
      end
      out << scale_bar(60, page_h-115, ps, factor, ulabel, dec)
      geometry_note = slab_rows.all? { |slab| slab[:actual] } ? 'Perimeters and openings are harvested from actual top faces.' : 'Actual geometry used where available; unstamped tops use cabinet envelopes.'
      out << %(<text x="60" y="#{page_h-88}" font-size="8">Overall extents #{esc(fmt.call(maxx-minx))} x #{esc(fmt.call(maxy-miny))}. #{esc(geometry_note)} Confirm slab direction, joints, cut-outs and site template.</text>)
      # Only print the fields the user actually filled in — an untouched dialog
      # used to emit a bare "Edge:  | Slab:  | Splashback: " onto the fabricator's sheet.
      specs = [['Edge', opts['worktop_edge']], ['Slab', opts['slab_direction']],
               ['Splashback', opts['splashback']]]
              .reject { |_, value| value.to_s.strip.empty? }
              .map { |label, value| "#{label}: #{value}" }
      out << %(<text x="60" y="#{page_h-72}" font-size="8">#{esc(specs.join(' | '))}</text>) unless specs.empty?
      unless edge_legend.empty?
        legend = edge_legend.map { |code, side| "#{code}=#{side}" }.join(' · ')
        out << %(<text x="#{page_w - 60}" y="#{page_h-72}" font-size="8" text-anchor="end" fill="#59616a">EDGE CODES: #{esc(legend)}</text>)
      end
      blank_sheet('Countertop fabrication plan',out.join("\n"),opts,page_w,page_h,'Joints, cut-outs, overhangs and slab verification')
    end

    def build_services_pages(runs, records, unit, opts, page_w, page_h)
      factor, ulabel, dec=unit; fmt=lambda{|mm|"#{(mm.to_f/factor).round(dec)} #{ulabel}"}
      body_w=page_w-100;body_h=page_h-190;pt=plan_transform_for_export(records,body_w,body_h,opts)
      out=[%(<g transform="translate(45,65)">#{build_plan(runs,records,pt,fmt,opts)}</g>)]
      service_kinds = %w[plumbing electrical appliance gas ventilation heating data lighting service]
      services=Array(opts['_context']).select{|c|service_kinds.include?(c['kind'])}
      floors = Array(opts['_context']).select { |item| item['kind'] == 'floor' }
      callouts = []
      services.each do |c|
        cx=(c['minx'].to_f+c['maxx'].to_f)/2;cy=(c['miny'].to_f+c['maxy'].to_f)/2;p=pt[:w2p].call(cx,cy)
        floor = floors.select do |item|
          cx.between?(item['minx'].to_f, item['maxx'].to_f) &&
            cy.between?(item['miny'].to_f, item['maxy'].to_f) && item['maxz'].to_f <= c['minz'].to_f
        end.max_by { |item| item['maxz'].to_f }
        elevation = floor ? "AFF #{fmt.call(c['minz'].to_f - floor['maxz'].to_f)}" : "model Z #{fmt.call(c['minz'])}"
        metadata = metadata_hash(c['metadata'])
        detail_keys = %w[service_type reference voltage load diameter connection flow_rate model tag]
        details = detail_keys.map { |key| metadata[key].to_s.empty? ? nil : "#{key.tr('_', ' ')} #{metadata[key]}" }.compact.first(3)
        text = "#{c['name']} [#{c['kind'].upcase}] - X #{fmt.call(cx)}, Y #{fmt.call(cy)}, #{elevation}"
        text += " · #{details.join(' · ')}" unless details.empty?
        callouts << [text, p]
      end
      dishwasher_records = records.select do |record|
        record[:front].to_s == BUILT_IN_DISHWASHER_598_FRONT
      end
      dishwasher_records.each do |record|
        text = "#{record[:num]} FULLY INTEGRATED DISHWASHER - electrical + cold-water supply + drainage; coordinate final connections behind adjacent unit"
        callouts << [text, nil]
      end
      washing_machine_records = records.select do |record|
        record[:front].to_s == FREESTANDING_WASHING_MACHINE_600_FRONT
      end
      washing_machine_records.each do |record|
        text = "#{record[:num]} WASHING MACHINE - electrical + cold-water inlet + drain; exact outlets unpublished; verify on site"
        callouts << [text, nil]
      end
      wall_hood_records = records.select do |record|
        record[:front].to_s == WALL_MOUNTED_HOOD_598_FRONT
      end
      wall_hood_records.each do |record|
        text = "#{record[:num]} EXTERIOR HOOD - 220 V / 118 W; use Ø150 exhaust where possible; keep underside 650 mm minimum above gas hob"
        callouts << [text, nil]
      end
      under_sink_waste_records = records.select do |record|
        record[:front].to_s == UNDER_SINK_WASTE_SORTING_600_FRONT
      end
      under_sink_waste_records.each do |record|
        text = "#{record[:num]} UNDER-SINK WASTE PULL-OUT - keep #{UNDER_SINK_WASTE_REAR_SERVICE_MM.to_i} mm rear service zone clear for supply, trap and drainage"
        callouts << [text, nil]
      end
      out << %(<text x="45" y="#{page_h-90}" font-size="8" fill="#9a5b0b">Coordinate locations are model-derived. Verify final appliance, electrical and plumbing requirements on site.</text>)
      capacity = [((page_h - 190) / 16).floor, 1].max
      batches = callouts.empty? ? [[]] : callouts.each_slice(capacity).to_a
      batches.each_with_index.map do |rows, page_index|
        body = out.dup
        rows.each_with_index do |(text, point), index|
          y = 80 + index * 16
          if point
            body << %(<line x1="#{45+point[0]}" y1="#{65+point[1]}" x2="#{page_w-260}" y2="#{y}" stroke="#777" stroke-width="0.7"/>)
          end
          body << %(<text x="#{page_w-250}" y="#{y+3}" font-size="8">#{esc(truncate(text, 94))}</text>)
        end
        title = 'Electrical and plumbing services plan'
        title += " (#{page_index + 1}/#{batches.size})" if batches.size > 1
        blank_sheet(title, body.join("\n"), opts, page_w, page_h, 'Connection positions, heights and clearance coordination')
      end
    end

    def build_services_page(runs, records, unit, opts, page_w, page_h)
      build_services_pages(runs, records, unit, opts, page_w, page_h).first
    end

    def build_installation_page(run, unit, opts, page_w, page_h)
      factor,ulabel,dec=unit;fmt=lambda{|mm|"#{(mm.to_f/factor).round(dec)} #{ulabel}"};items=run[:items].sort_by{|r|r[:s]}
      left=items.map{|r|r[:s]-r[:w]/2}.min;right=items.map{|r|r[:s]+r[:w]/2}.max;ps=[(page_w-130)/[right-left,1].max,0.38].min;ox=65;datum=opts['datum'].to_s
      out=[];base_y=180
      out << %(<line x1="#{ox}" y1="#{base_y}" x2="#{ox+(right-left)*ps}" y2="#{base_y}" stroke="#{LINE}" stroke-width="2"/>)
      cursor=datum=='right' ? right : (datum=='center' ? (left+right)/2.0 : left)
      dx=ox+(cursor-left)*ps;out << %(<line x1="#{dx}" y1="70" x2="#{dx}" y2="#{base_y+90}" stroke="#c2413b" stroke-width="1.4" stroke-dasharray="6 3"/><text x="#{dx+5}" y="80" font-size="9" fill="#c2413b">SETTING-OUT DATUM</text>)
      sequence=0
      vertical_run_bands(items).each_with_index do |band,band_index|
        band = band.reverse if datum == 'right'
        band = band.sort_by { |r| [(r[:s] - cursor).abs, r[:s]] } if datum == 'center'
        band.each do |r|
          sequence+=1;x1=ox+(r[:s]-r[:w]/2-left)*ps;x2=x1+r[:w]*ps;rect_y=base_y-45-band_index*68
          out << %(<rect x="#{x1}" y="#{rect_y}" width="#{x2-x1}" height="45" fill="#f1f4f7" stroke="#{LINE}"/>)
          out << %(<text x="#{(x1+x2)/2}" y="#{rect_y+25}" font-size="8" text-anchor="middle">#{sequence}. #{esc(r[:num])}</text>)
          edge = datum == 'right' ? x2 : x1
          off=(edge-dx).abs/ps;out << dim_h(dx,edge,base_y+28+(sequence-1)%3*18,"SET #{fmt.call(off)}") unless (dx-edge).abs<2
        end
      end
      notes=["Install in numbered sequence from the selected datum unless site conditions require otherwise.","Tolerance: #{opts['tolerance']}","Datum: #{datum.capitalize}","Fixing centres and wall construction to be verified by installer.","Do not manufacture from scaled measurements.",opts['general_note'].to_s].reject(&:empty?)
      install_context = Array(opts['_context']).select { |context| %w[installation datum wall opening column beam].include?(context['kind']) }
      install_context.first(4).each do |context|
        metadata = metadata_hash(context['metadata'])
        reference = metadata['reference'] || metadata['fixing_type'] || metadata['tag']
        note = "MODEL #{context['kind'].upcase}: #{context['name']}"
        note += " — #{reference}" unless reference.to_s.empty?
        notes << note
      end
      notes.each_with_index{|n,i|out << %(<text x="65" y="#{330+i*18}" font-size="9">#{i+1}. #{esc(n)}</text>)}
      blank_sheet("#{wall_name(run,opts)} - installation set-out",out.join("\n"),opts,page_w,page_h,'Datum-based set-out and installation tolerances')
    end

    def build_exploded_page(records, unit, opts, page_w, page_h)
      factor,ulabel,dec=unit;fmt=lambda{|mm|"#{(mm.to_f/factor).round(dec)} #{ulabel}"};out=[];col=(page_w-90)/[records.size,1].max
      records.each_with_index do |r,ri|
        parts=harvest_parts(r[:inst]).reject{|p|p[:kind]=='hardware'}.first(12);x0=48+ri*col;y0=90
        out << %(<text x="#{x0}" y="70" font-size="11" font-weight="bold">#{esc(r[:num])} GEOMETRY-DERIVED ASSEMBLY</text>)
        parts.each_with_index do |p,i|
          w=[p[:l]*0.12,210].min;h=[p[:w]*0.05,28].max;x=x0+i%3*18;y=y0+i*34
          out << %(<polygon points="#{x},#{y} #{x+w},#{y-8} #{x+w},#{y+h-8} #{x},#{y+h}" fill="#eef2f6" stroke="#{LINE}"/>)
          out << %(<text x="#{x+w+6}" y="#{y+10}" font-size="7">#{esc(truncate(p[:label],28))} - #{esc(fmt.call(p[:l]))} x #{esc(fmt.call(p[:w]))} x #{esc(fmt.call(p[:t]))}</text>)
        end
      end
      blank_sheet("Exploded assembly - #{records.map{|r|r[:num]}.join(', ')}",out.join("\n"),opts,page_w,page_h,'Parts harvested from actual cabinet geometry')
    end

    # Whitelist the furniture leaves authored by Builder, rather than matching
    # every panel with "Front" in its name (rails and plinths are not doors).
    # Pull-out, fixed and appliance-mounted panels have no concealed hinge cups.
    def front_schedule_part_kind(part)
      return nil if part[:kind] == 'hardware'

      label = part[:label].to_s
      leaf = label.split(' › ').last.to_s
      code = part[:part_code].to_s
      leaf = leaf.sub(/\A#{Regexp.escape(code)} — /, '') unless code.empty?
      case leaf.downcase
      when 'leaf' then label =~ /Drawer/i ? 'drawer' : 'door'
      when 'front' then 'drawer'
      when 'dishwasher furniture front' then 'appliance door'
      when 'under-sink false front' then 'false front'
      when 'pull-out pantry front lower', 'pull-out pantry front upper' then 'pullout'
      end
    end

    def front_schedule_rows(records)
      records.sort_by { |r| stable_ref_sort(r[:num]) }.flat_map do |r|
        spec = r[:spec] || {}
        actual = harvest_parts(r[:inst]).select do |part|
          !front_schedule_part_kind(part).nil?
        end
        unless actual.empty?
          actual.sort_by { |part| [part[:label].to_s, part[:z].to_f, part[:x].to_f] }.each_with_index.map do |part, index|
            label = part[:label].to_s
            type = front_schedule_part_kind(part)
            hand = if type == 'door' && spec['hinge_model'] == 'lift_up'
                     'lift'
                   elsif type != 'door'
                     '-'
                   elsif label =~ /Door R/i
                     'RH'
                   elsif label =~ /Door L/i
                     'LH'
                   else
                     spec['hinge'].to_s == 'right' ? 'RH' : 'LH'
                   end
            { ref: r[:num], piece: index + 1, type: type, w: part[:x].to_f, h: part[:z].to_f,
              style: part[:front_style] || (['drawer', 'false front'].include?(type) && spec['style'].to_s == 'glass' ? 'shaker' : spec['style'].to_s),
              material: part[:material].to_s, grain: part[:grain].to_s,
              edges: part[:edges].to_s, hinge: spec['hinge'].to_s, hand: hand,
              swing: spec['swing_override'].to_s, handle: handle_description(spec, r[:inst]),
              source: 'geometry' }
          end
        else
          # Backward-compatible fallback for legacy cabinets whose front solids
          # predate named Leaf/Front groups. It deliberately reports inferred
          # values instead of pretending every texture has vertical grain.
          slots = finish_slots(spec)
          inferred_front_schedule_parts(r).each_with_index.map do |part, index|
            { ref: r[:num], piece: index + 1, type: part[:type], w: part[:w], h: part[:h],
              style: part[:style] || spec['style'].to_s,
              material: front_finish_label(spec, slots),
              grain: spec['grain'].to_s.empty? ? 'Not stamped' : spec['grain'].to_s,
              edges: finish_slot_label(slots, %w[edge edges edge_band], spec['edge']),
              hinge: spec['hinge'].to_s, hand: (part[:type] == 'door' && spec['hinge_model'] == 'lift_up' ? 'lift' : part[:hand]), swing: spec['swing_override'].to_s,
              handle: handle_description(spec, r[:inst]), source: 'inferred' }
          end
        end
      end
    end

    # Missing named front solids only justify inference for known furniture
    # fronts. An open cabinet, standalone slab or purchased appliance has no
    # furniture leaf to manufacture, so it must not gain a phantom door/cup row.
    # Custom rows retain their real kinds; open and appliance bays add no front.
    def inferred_front_schedule_parts(record)
      spec = record[:spec] || {}
      front = record[:front].to_s
      return [] if record[:category].to_s == 'Accessories'

      hood = Builder.integrated_hood_product(front)
      hood_host = Builder.integrated_hood_host_product?(hood)
      ordinary = %w[door glass_door].include?(front) || hood_host
      return [] if ordinary && door_mode_for(spec) == 'open'

      body_h = record[:h].to_f -
               (record[:category].to_s == 'Wall' ? 0 : plinth_height_for(spec))
      sections = if %w[custom display].include?(front)
                   rows = parse_rows(spec, front)
                   if rows.nil? || rows.empty?
                     [{ type: 'door', height: body_h }]
                   else
                     rows.map do |row|
                       raise ArgumentError, 'Stored custom row must be an object.' unless row.is_a?(Hash)

                       kind = (row['type'] || row[:type]).to_s
                       next unless %w[door drawer].include?(kind)

                       { type: kind, height: (row['height'] || row[:height]).to_f,
                         style: row['style'] || row[:style] }
                     end.compact
                   end
                 elsif front == 'drawers'
                   count = bounded_drawer_count(spec['drawers'], 3)
                   Builder.drawer_front_heights(body_h, count, spec['drawer_profile'], front,
                                               front_reveal_for(spec)).map do |height|
                     { type: front, cut_height: height }
                   end
                 elsif ordinary || %w[pantry blind].include?(front)
                   [{ type: front, height: body_h }]
                 else
                   []
                 end
      sections.flat_map do |section|
        drawer = %w[drawer drawers].include?(section[:type])
        count = !drawer && double_door?(spec, record[:w]) ? 2 : 1
        Array.new(count) do |index|
          hand = drawer ? '-' : (count > 1 ? (index.zero? ? 'LH' : 'RH') :
                                             (spec['hinge'].to_s == 'right' ? 'RH' : 'LH'))
          { type: section[:type], w: (record[:w].to_f - (count + 1) * front_reveal_for(spec)) / count,
            h: section[:cut_height] || section[:height] - 2 * front_reveal_for(spec), style: section[:style], hand: hand }
        end
      end
    end

    def build_front_schedule_page(rows, unit, opts, page_w, page_h, page_index)
      factor,ulabel,dec=unit;fmt=lambda{|mm|"#{(mm.to_f/factor).round(dec)} #{ulabel}"};inner=page_w-84.0;xs=[0.0,0.045,0.09,0.16,0.23,0.30,0.37,0.51,0.61,0.70,0.82].map{|fraction|42+inner*fraction};heads=['Ref','Piece','Type','Width','Height','Style','Finish / material','Grain','Edges','Hand / drilling','Handle']
      out=[table_header_svg(heads,xs,78,page_w)]
      rows.each_with_index do |r,i|y=105+i*24;drill = case r[:hand]
        when 'lift' then 'Top lift'
        when '-' then '-'
        else "#{r[:hand]} / 35 cup"
        end;drill += " / #{r[:swing]}" if %w[latch hinge off].include?(r[:swing]);drill += ' / inferred' if r[:source]=='inferred';vals=[r[:ref],r[:piece],r[:type],fmt.call(r[:w]),fmt.call(r[:h]),r[:style],r[:material].to_s.empty? ? 'Unspecified' : r[:material],r[:grain].to_s.empty? ? 'Not specified' : r[:grain],r[:edges].to_s.empty? ? 'Not specified' : r[:edges],drill,r[:handle].empty? ? 'Not specified' : r[:handle]];vals.each_with_index{|v,j|limit=(j==10 ? 28 : (j==6 ? 18 : 14));out << %(<text x="#{xs[j]}" y="#{y}" font-size="7.5">#{esc(truncate(v,limit))}</text>)};out << %(<line x1="42" y1="#{y+7}" x2="#{page_w-42}" y2="#{y+7}" stroke="#e4e7eb"/>) end
      out << %(<text x="42" y="#{page_h-85}" font-size="8" fill="#9a5b0b">Rows marked inferred came from legacy cabinet dimensions. Verify hinge cups, handle centres, grain and edge machining before fabrication.</text>)
      blank_sheet("Door and drawer-front schedule - #{page_index+1}",out.join("\n"),opts,page_w,page_h,'Front sizes, drilling and hardware coordination')
    end

    def build_export_history_page(rows, opts, page_w, page_h, page_index)
      xs=[42,160,230,310,390,520,650];heads=['Date','Format','Rev','Status','Designer','Pages','Location'];out=[table_header_svg(heads,xs,78,page_w)]
      rows.each_with_index do |r,i|y=105+i*24;vals=[r['date'],r['format'],r['revision'],r['status'],r['designer'],r['pages'],File.basename(r['path'].to_s)];vals.each_with_index{|v,j|out << %(<text x="#{xs[j]}" y="#{y}" font-size="8">#{esc(truncate(v,j==6 ? 38 : 18))}</text>)} end
      blank_sheet("Export and issue history - #{page_index+1}",out.join("\n"),opts,page_w,page_h,'Recorded in this SketchUp model')
    end

    def table_header_svg(headers, xs, y, page_w)
      out = []
      out << %(<rect x="38" y="#{y - 15}" width="#{page_w - 76}" height="23" fill="#eef1f4"/>)
      headers.each_with_index { |h, i| out << %(<text x="#{xs[i]}" y="#{y}" font-size="8" font-weight="bold">#{esc(h)}</text>) }
      out.join("\n")
    end

    def apply_sheet_state(pages, state, preview = false)
      return pages unless state.is_a?(Array) && !state.empty?
      by_key = {}
      pages.each_with_index { |page, idx| by_key[page[:key] || "sheet-#{idx + 1}"] = page }
      result = []
      seen_keys = {}
      state.each do |entry|
        next unless entry.is_a?(Hash)
        source = by_key[entry['key'].to_s]
        next unless source
        seen_keys[entry['key'].to_s] = true
        visible = export_boolean(entry['visible'], true)
        next unless preview || visible
        copies = [[entry['copies'].to_i, 1].max, 5].min
        (preview ? 1 : copies).times do
          page = source.dup
          page[:visible] = visible
          page[:copies] = preview ? copies : 1
          page[:title] = entry['title'].to_s unless entry['title'].to_s.strip.empty?
          page[:sheet_note] = entry['note'].to_s.strip
          unless entry['note'].to_s.strip.empty?
            note = truncate(entry['note'].to_s.strip, 150)
            page[:body] = page[:body].to_s + %(<g class="sheet-override"><rect x="38" y="#{page[:h]-82}" width="#{page[:w]-76}" height="18" fill="#fff7ed" stroke="#e7a94f"/><text x="48" y="#{page[:h]-70}" font-size="8" fill="#7c4a08">SHEET OVERRIDE: #{esc(note)}</text></g>)
          end
          result << page
        end
      end
      # The live print preview may have been opened before the user enabled
      # additional sheet types. Their keys are absent from the older state, so
      # append those newly generated sheets in source order with default state.
      pages.each_with_index do |page, idx|
        key = page[:key] || "sheet-#{idx + 1}"
        result << page unless seen_keys[key]
      end
      seen_keys.empty? ? pages : result
    end

    def assign_unique_sheet_keys(pages)
      counts = Hash.new(0)
      pages.each_with_index do |page, index|
        base = page[:key].to_s
        base = "sheet-#{index + 1}" if base.empty?
        counts[base] += 1
        page[:key] = counts[base] == 1 ? base : "#{base}-#{counts[base]}"
      end
      pages
    end

    # Include the published full-open door and installation-clearance envelope
    # in plan fitting. The nominal cabinet footprint remains authoritative for
    # run clustering; these extra points only prevent technical overlays from
    # being clipped at the edge of a drawing sheet.
    def plan_drawing_bounds_points(records)
      points = records.flat_map { |record| Array(record[:foot]) }
      records.each do |record|
        next unless record[:front].to_s ==
                    FREESTANDING_WASHING_MACHINE_600_FRONT

        width = FREESTANDING_WASHING_MACHINE_600_WIDTH_MM
        depth = FREESTANDING_WASHING_MACHINE_600_DEPTH_MM
        side = FREESTANDING_WASHING_MACHINE_600_SIDE_CLEARANCE_MM
        rear = FREESTANDING_WASHING_MACHINE_600_REAR_CLEARANCE_MM
        left = -FREESTANDING_WASHING_MACHINE_600_OPEN_LEFT_MM
        front = -FREESTANDING_WASHING_MACHINE_600_OPEN_FRONT_MM
        [[left, front], [width + side, front],
         [width + side, depth + rear], [left, depth + rear]].each do |x, y|
          points << island_local_to_world(record, x, y)
        end
      end
      points.compact
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:2101')
      records.flat_map { |record| Array(record[:foot]) }
    end

    def plan_transform_for_export(records, target_w, target_h, opts)
      pts = plan_drawing_bounds_points(records)
      Array(opts['_context']).each do |c|
        pts.concat([[c['minx'], c['miny']], [c['maxx'], c['maxy']]])
      end
      minx = pts.map { |p| p[0] }.min - ROOM_PAD_MM
      maxx = pts.map { |p| p[0] }.max + ROOM_PAD_MM
      miny = pts.map { |p| p[1] }.min - ROOM_PAD_MM
      maxy = pts.map { |p| p[1] }.max + ROOM_PAD_MM
      bw = [maxx - minx, 1.0].max
      bh = [maxy - miny, 1.0].max
      fit = [target_w / bw, target_h / bh, EXPORT_MAX_PX_PER_MM].min
      fixed = opts['scale'].to_s == 'fit' ? fit : SCREEN_PX_PER_MM / [opts['scale'].to_f, 1.0].max
      ps = fixed
      w2p = lambda { |wx, wy| [PLAN_PAD + (wx - minx) * ps, PLAN_PAD + (maxy - wy) * ps] }
      { w2p: w2p, ps: ps, bbox: [minx, miny, maxx, maxy],
        pxw: bw * ps + 2 * PLAN_PAD, pxh: bh * ps + 2 * PLAN_PAD }
    end

    def installed_dimensions(record)
      if record[:category] == 'Accessories' && %w[countertop worktop open_shelf].include?(record[:front].to_s)
        record.merge(h: record[:d], d: record[:h])
      else
        record
      end
    end

    def elevation_items(run)
      run[:items].sort_by { |r| r[:s] }.map { |r| installed_dimensions(r) }
    end

    def build_wall_elevation_page(run, unit, opts, page_w, page_h)
      factor, ulabel, dec = unit
      fmt = lambda { |mm| "#{(mm / factor).round(dec)} #{ulabel}" }
      items = elevation_items(run)
      left = items.map { |r| r[:s] - r[:w] / 2.0 }.min
      right = items.map { |r| r[:s] + r[:w] / 2.0 }.max
      max_z = items.map { |r| r[:zmin].to_f + r[:h].to_f }.max
      body_w, body_h = page_w - 100, page_h - 240
      fit = [body_w / [right - left, 1].max, body_h / [max_z, 1].max, EXPORT_MAX_PX_PER_MM].min
      ps = opts['scale'].to_s == 'fit' ? fit : SCREEN_PX_PER_MM / [opts['scale'].to_f, 1.0].max
      ox = 50
      floor_y = 65 + max_z * ps
      out = []
      out << %(<line x1="#{ox}" y1="#{floor_y.round(1)}" x2="#{(ox + (right-left)*ps).round(1)}" y2="#{floor_y.round(1)}" stroke="#555" stroke-width="1.3"/>)
      out << %(<text x="#{ox}" y="#{(floor_y + 14).round(1)}" font-size="9" fill="#666">Finished floor datum</text>)
      out.concat(elevation_context_svg(run, opts, left, ps, ox, floor_y)) if opts['show_context']
      tag_slots = []
      items.each_with_index do |r, item_idx|
        x = ox + (r[:s] - r[:w] / 2.0 - left) * ps
        y = floor_y - (r[:zmin].to_f + r[:h].to_f) * ps
        spec = r[:spec] || {}
        legh = (r[:category] == 'Wall' || r[:category] == 'Accessories') ? 0.0 : plinth_height_for(spec)
        base = (spec['base'] || 'plinth').to_s
        worktop = export_boolean(spec['countertop'], false)
        hinge = %w[left right].include?(spec['hinge'].to_s) ? spec['hinge'].to_s : 'left'
        dbl = double_door?(spec, r[:w])
        swings = swing_for(spec, opts)
        swing = (swings != 'off' && SWING_FRONTS.include?(r[:front])) ? swings : nil
        shelves = opts['show_shelves'] ? bounded_shelf_count(spec['shelves'], 1) : 0
        rows = parse_rows(spec, r[:front])
        handle_info = handle_visual_spec(spec, r[:inst], r[:category])
        grip = r[:category] == 'Wall' ? :bottom : (r[:category] == 'Tall' ? :mixed : :top)
        if opts['show_hatches'] &&
           r[:front].to_s != WALL_MOUNTED_HOOD_598_FRONT
          body_h = (r[:h] - legh) * ps
          out << %(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{(r[:w] * ps).round(1)}" height="#{body_h.round(1)}" fill="#{material_fill_for(r, opts)}" stroke="none"/>)
          out.concat(hatch_rect(x, y, r[:w] * ps, body_h)) if opts['drawing_style'].to_s == 'technical'
        end
        if r[:category].to_s == 'Accessories' && %w[countertop worktop open_shelf].include?(r[:front].to_s)
          out << rectline(x, y, r[:w] * ps, r[:h] * ps)
        elsif r[:category].to_s == 'Island'
          out.concat(
            draw_island_front(
              x, y, r[:w], r[:h], ps, spec, r[:inst], opts
            )
          )
        elsif r[:front].to_s == FREESTANDING_FRIDGE_836_FRONT
          out.concat(freestanding_fridge_836_front_svg(x, y, ps))
        elsif r[:front].to_s == FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
          out.concat(freestanding_fridge_top_freezer_700_front_svg(x, y, ps))
        elsif r[:front].to_s == FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT
          out.concat(freestanding_fridge_bottom_freezer_595_front_svg(x, y, ps))
        elsif r[:front].to_s == FREESTANDING_COOKER_600_FRONT
          out.concat(freestanding_cooker_600_front_svg(x, y, ps))
        elsif r[:front].to_s == FREESTANDING_WASHING_MACHINE_600_FRONT
          out.concat(freestanding_washing_machine_600_front_svg(x, y, ps))
        elsif r[:front].to_s == WALL_MOUNTED_HOOD_598_FRONT
          out.concat(wall_mounted_hood_598_front_svg(x, y, ps))
        else
          out.concat(draw_front(x, y, r[:w], r[:h], legh, r[:front], bounded_drawer_count(spec['drawers'], 3),
                                dbl, ps, worktop, hinge, swing, shelves, rows, base, spec['style'], handle_info, grip,
                                front_reveal_for(spec), frame_width_for(spec), spec))
        end
        tag_point = collision_free_label([x + 14, y + 14 + (item_idx % 2) * 29], tag_slots)
        out << plan_tag(r[:num], tag_point[0], tag_point[1])
        out << note_marker(r[:num], tag_point[0] + 17, tag_point[1] - 14) if opts['show_note_markers'] && cabinet_has_notes?(spec)
        override = drawing_override(r[:num], opts)
        out << %(<text x="#{tag_point[0]+15}" y="#{tag_point[1]+3}" font-size="7" fill="#7c4a08">#{esc(truncate(override,32))}</text>) unless override.empty?
        out << %(<circle cx="#{(x + r[:w] * ps - 13).round(1)}" cy="#{(y + 13).round(1)}" r="9" fill="#fff" stroke="#59616a"/><text x="#{(x + r[:w] * ps - 13).round(1)}" y="#{(y + 16).round(1)}" font-size="6.5" text-anchor="middle">S</text>)
        flag = [r[:ambiguous] ? '!' : nil, r[:mirror] ? 'M' : nil].compact.join
        out << %(<text x="#{x + 23}" y="#{y + 14}" font-size="8" font-weight="bold" fill="#b91c1c">#{flag}</text>) unless flag.empty?
        upper = r[:zmin].to_f > 1000 || r[:category] == 'Wall'
        out << dim_h(x, x + r[:w] * ps, floor_y + (upper ? 45 : 25), fmt.call(r[:w]))
        if revision_refs(opts).include?(r[:num].to_s)
          out << revision_cloud_rect(x - 7, y - 7, r[:w] * ps + 14, r[:h] * ps + 14, opts)
        end
      end
      out << dim_h(ox, ox + (right - left) * ps, floor_y + 65, fmt.call(right - left))
      if opts['show_install_dims']
        out << install_dim_v(ox - 24, floor_y - max_z * ps, floor_y, "INSTALL #{fmt.call(max_z)}")
        uppers = items.select { |r| r[:category] == 'Wall' || r[:zmin].to_f > 1000 }
        unless uppers.empty?
          lowest = uppers.map { |r| r[:zmin].to_f }.min
          out << install_dim_v(ox - 43, floor_y - lowest * ps, floor_y, "AFF #{fmt.call(lowest)}")
        end
      end
      # Explicitly call out gaps and overlaps between adjacent cabinet extents.
      vertical_run_bands(items).each_with_index do |band, band_idx|
        band.each_cons(2) do |a, b|
          ar = a[:s] + a[:w] / 2.0
          bl = b[:s] - b[:w] / 2.0
          delta = bl - ar
          next if delta.abs < 2
          x1 = ox + (ar - left) * ps; x2 = ox + (bl - left) * ps
          out << dim_h(x1, x2, floor_y + 85 + band_idx * 18, "#{delta > 0 ? 'gap' : 'overlap'} #{fmt.call(delta.abs)}")
          if delta > 8 && delta <= 150
            out << %(<text x="#{((x1 + x2) / 2).round(1)}" y="#{(floor_y - 8).round(1)}" font-size="7" text-anchor="middle" fill="#9a5b0b">VERIFY FILLER / SCRIBE</text>)
          end
        end
      end
      bases = items.select { |r| worktop_record?(r) && r[:category] != 'Wall' }.sort_by { |r| r[:s] }
      bases.each_cons(2) do |a, b|
        next if ((b[:s] - b[:w] / 2.0) - (a[:s] + a[:w] / 2.0)).abs > 2.0
        joint = (a[:s] + a[:w] / 2.0 + b[:s] - b[:w] / 2.0) / 2.0
        jx = ox + (joint - left) * ps
        top = floor_y - [a[:h] + a[:zmin].to_f, b[:h] + b[:zmin].to_f].max * ps - 7
        out << %(<line x1="#{jx.round(1)}" y1="#{top.round(1)}" x2="#{jx.round(1)}" y2="#{(top + 13).round(1)}" stroke="#9a5b0b" stroke-width="1.2"/><text x="#{(jx + 4).round(1)}" y="#{(top - 2).round(1)}" font-size="7" fill="#9a5b0b">WT JOINT</text>)
      end
      out << %(<text x="#{ox}" y="#{[floor_y - max_z * ps - 4, 58].max.round(1)}" font-size="7" fill="#9a5b0b">VERIFY LEFT END PANEL / SCRIBE</text>)
      out << %(<text x="#{(ox + (right - left) * ps).round(1)}" y="#{[floor_y - max_z * ps + 8, 70].max.round(1)}" font-size="7" text-anchor="end" fill="#9a5b0b">VERIFY RIGHT END PANEL / SCRIBE</text>)
      name = wall_name(run, opts)
      wall_override = drawing_override("Wall #{run[:label]}", opts)
      out << %(<text x="50" y="58" font-size="8" fill="#7c4a08">WALL OVERRIDE: #{esc(truncate(wall_override,100))}</text>) unless wall_override.empty?
      if opts['show_swings']
        out << %(<line x1="50" y1="#{page_h-88}" x2="76" y2="#{page_h-88}" stroke="#{SWING}" stroke-width="1" stroke-dasharray="5 3"/><circle cx="50" cy="#{page_h-88}" r="2.2" fill="#{SWING}"/><text x="84" y="#{page_h-85}" font-size="7.5" fill="#59616a">DOOR SWING: dashed lines; dot = hinge. Handing is listed as LH / RH / PAIR in the front schedule.</text>)
      end
      blank_sheet("#{name} - continuous elevation", out.join("\n"), opts, page_w, page_h, scale_label(opts, ps))
    end

    def build_detail_page(records, unit, opts, page_w, page_h)
      factor, ulabel, dec = unit
      fmt = lambda { |mm| "#{(mm / factor).round(dec)} #{ulabel}" }
      out = []
      col_w = (page_w - 90) / [records.size, 1].max
      records.each_with_index do |r, idx|
        block = cabinet_block(r[:spec] || {}, r, fmt, opts)
        scale = [col_w / block[:w], (page_h - 170) / block[:h], 1.5].min
        x = records.size == 1 ? (page_w - block[:w] * scale) / 2.0 : 42 + idx * col_w
        out << %(<g transform="translate(#{x.round(2)},72) scale(#{scale.round(4)})">#{block[:svg]}</g>)
        spec = r[:spec] || {}
        fabrication = fabrication_metadata_label(spec)
        unless fabrication.empty?
          fy = opts['include_notes'] && cabinet_has_notes?(spec) ? page_h - 143 : page_h - 88
          out << %(<text x="#{42 + idx * col_w}" y="#{fy}" font-size="7" fill="#59616a">FABRICATION: #{esc(truncate(fabrication, records.size == 1 ? 118 : 48))}</text>)
        end
        if opts['include_notes'] && cabinet_has_notes?(spec)
          nx = 42 + idx * col_w; ny = page_h - 128; nw = col_w - 12
          out << %(<rect x="#{nx}" y="#{ny}" width="#{nw}" height="58" rx="3" fill="#fffaf3" stroke="#d98a3a"/>)
          out << note_marker(r[:num], nx + 18, ny + 15)
          category = spec['note_category'].to_s.empty? ? 'general' : spec['note_category'].to_s
          out << %(<text x="#{nx+38}" y="#{ny+12}" font-size="7.5" font-weight="bold">#{esc(category.upcase)} NOTE</text>)
          wrap_text(spec['note_text'].to_s, records.size == 1 ? 100 : 48).first(2).each_with_index do |line, li|
            out << %(<text x="#{nx+38}" y="#{ny+25+li*10}" font-size="7.5">#{esc(line)}</text>)
          end
          note_url = safe_external_url(spec['note_url'])
          unless note_url.empty?
            link = %(<text x="#{nx+38}" y="#{ny+50}" font-size="7" fill="#0e7490">#{esc(truncate(note_url, records.size == 1 ? 72 : 34))}</text>)
            out << %(<a href="#{esc_attr(note_url)}" target="_blank">#{link}</a>)
          end
        end
      end
      blank_sheet('Cabinet details - front / side / plan', out.join("\n"), opts, page_w, page_h, 'Dimensioned views')
    end

    def build_schedule_page(title, rows, unit, opts, page_w, page_h, page_index, total_rows, hardware)
      factor, ulabel, dec = unit
      fmt = lambda { |mm| "#{(mm.to_f / factor).round(dec)} #{ulabel}" }
      out = []
      headers = hardware ? ['Refs', 'Hardware', 'Envelope', 'Qty'] : ['Refs', 'Part', 'Long', 'Short', 'Thick', 'Material', 'Grain / edges', 'Qty']
      inner = page_w - 84.0
      xs = if hardware
             [0.0, 0.11, 0.75, 0.96].map { |fraction| 42 + inner * fraction }
           else
             [0.0, 0.07, 0.36, 0.50, 0.62, 0.72, 0.83, 0.96].map { |fraction| 42 + inner * fraction }
           end
      headers.each_with_index { |h, i| out << %(<text x="#{xs[i]}" y="76" font-size="10" font-weight="bold">#{esc(h)}</text>) }
      out << %(<line x1="42" y1="84" x2="#{page_w - 42}" y2="84" stroke="#999"/>)
      rows.each_with_index do |row, idx|
        y = 105 + idx * 24
        vals = if hardware
                 envelope = row[:l].to_f > 0 ? "#{fmt.call(row[:l])} x #{fmt.call(row[:w])} x #{fmt.call(row[:t])}" : 'Selected system'
                 [row[:refs].join(','), truncate(row[:label], 72), envelope, row[:qty].to_s]
               else
                 grain_edges = [row[:grain], row[:edges]].reject { |value| value.to_s.empty? }.join(' / ')
                 [row[:refs].join(','), truncate(row[:label], 36), fmt.call(row[:l]), fmt.call(row[:w]), fmt.call(row[:t]),
                  truncate(row[:material], 16), grain_edges.empty? ? 'Not specified' : grain_edges, row[:qty].to_s]
               end
        vals.each_with_index do |value, column|
          limit = if hardware
                    column == 1 ? (page_w < 900 ? 62 : 82) : 30
                  elsif column == 1
                    36
                  elsif column == 5
                    18
                  elsif column == 6
                    page_w < 900 ? 20 : 28
                  else
                    24
                  end
          out << %(<text x="#{xs[column]}" y="#{y}" font-size="9">#{esc(truncate(value, limit))}</text>)
        end
        out << %(<line x1="42" y1="#{y + 7}" x2="#{page_w - 42}" y2="#{y + 7}" stroke="#ececec"/>)
      end
      unless hardware
        out << %(<text x="42" y="#{page_h - 85}" font-size="8" fill="#9a5b0b">“Derived” grain/edges come from mapped material and named part geometry; confirm exposed edges and machining before release.</text>)
      end
      per_page = 24
      blank_sheet("#{title} - rows #{page_index * per_page + 1}-#{[page_index * per_page + rows.size, total_rows].min}", out.join("\n"), opts, page_w, page_h, hardware ? 'Hardware separated from panels' : 'Fabrication panel schedule')
    end

    def export_note_rows(records, runs = [], opts = {}, unit = [1.0, 'mm', 0])
      factor, label, precision = unit
      length = lambda { |mm| (mm.to_f / factor).round(precision) }
      walls = {}
      runs.each { |run| run[:items].each { |item| walls[item[:num]] = wall_name(run, opts) } }
      records.sort_by { |r| stable_ref_sort(r[:num]) }.each_with_object([]) do |r, rows|
        spec = r[:spec] || {}
        url = safe_external_url(spec['note_url'])
        text = spec['note_text'].to_s.strip
        next if url.empty? && text.empty?
        category = spec['note_category'].to_s
        category = 'general' unless %w[general product installer manufacturing client electrical plumbing].include?(category)
        rows << { ref: r[:num], category: category, item: "#{r[:category]} #{r[:front]}",
                  dims: "W #{length.call(r[:w])} × H #{length.call(r[:h])} × D #{length.call(r[:d])} #{label}",
                  wall: walls[r[:num]].to_s, url: url, text: text }
      end
    end

    def build_notes_page(rows, opts, page_w, page_h, page_index, total_rows)
      out = []
      rows.each_with_index do |row, idx|
        y = 72 + idx * 72
        out << %(<rect x="38" y="#{y-14}" width="#{page_w-76}" height="64" rx="3" fill="#fbfcfd" stroke="#d9dde2"/>)
        out << note_marker(row[:ref], 55, y + 5)
        out << %(<text x="76" y="#{y}" font-size="10" font-weight="bold">#{esc(row[:item])}</text>)
        out << %(<text x="76" y="#{y+13}" font-size="7.5" fill="#59616a">#{esc(row[:dims])} · #{esc(row[:wall])}</text>)
        out << %(<rect x="#{page_w-205}" y="#{y-9}" width="82" height="16" rx="8" fill="#e8f1f5"/><text x="#{page_w-164}" y="#{y+2}" font-size="7" text-anchor="middle" fill="#0e6078">#{esc(row[:category].to_s.upcase)}</text>)
        note_lines = row[:text].to_s.split(/\r?\n/).flat_map { |line| wrap_text(line, 82) }.first(3)
        note_lines.each_with_index { |line, li| out << %(<text x="76" y="#{y+27+li*10}" font-size="8" fill="#333">#{esc(line)}</text>) }
        if row[:text].to_s.split(/\s+/).join(' ').length > note_lines.join(' ').length
          out << %(<text x="#{page_w-220}" y="#{y+40}" font-size="7" fill="#9a5b0b">Note continues in cabinet metadata</text>)
        end
        unless row[:url].to_s.empty?
          link_text = %(<text x="#{page_w-360}" y="#{y+27}" font-size="7.5" fill="#0e7490">#{esc(truncate(row[:url], 42))}</text>)
          out << %(<a href="#{esc_attr(row[:url])}" target="_blank">#{link_text}</a>)
          out << qr_svg(row[:url], page_w - 108, y - 7, 46)
        end
      end
      blank_sheet("Cabinet notes - items #{page_index * 6 + 1}-#{[page_index * 6 + rows.size, total_rows].min}", out.join("\n"), opts, page_w, page_h, 'Categorised notes, clickable product links and QR codes')
    end

    def blank_sheet(title, body, opts, page_w, page_h, subtitle = nil)
      { title: title, body: body, subtitle: subtitle, w: page_w, h: page_h,
        key: title.to_s.downcase.gsub(/[^a-z0-9]+/, '-').sub(/^-/, '').sub(/-$/, '') }
    end

    def finish_sheet(page, opts, page_num, total)
      w = page[:w]; h = page[:h]
      project = opts['project'].to_s.empty? ? default_basename.tr('_', ' ') : opts['project'].to_s
      info = [opts['client'], opts['address']].map(&:to_s).reject(&:empty?).join(' - ')
      accent = safe_color(opts['brand_color'])
      base_font = [[opts['base_font_size'].to_f, 7].max, 12].min
      font_family = safe_font_family(opts['font_family'])
      title_y = 28
      footer_y = h - 55
      out = []
      out << %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 #{w} #{h}" width="#{w}" height="#{h}" font-family="#{esc_attr(font_family)}">)
      out << %(<rect x="0" y="0" width="#{w}" height="#{h}" fill="#fff"/>)
      out << %(<rect x="18" y="12" width="#{w-36}" height="#{h-24}" fill="none" stroke="#5c6268" stroke-width="#{opts['border_style']=='boxed' ? 1.4 : 0.5}"/>) unless opts['border_style'].to_s == 'minimal'
      status = opts['issue_status'].to_s
      if %w[Draft Client\ Review As\ Built].include?(status)
        out << %(<text x="#{w/2}" y="#{h/2}" font-size="54" font-weight="bold" text-anchor="middle" fill="#edf0f2">#{esc(status.upcase)}</text>)
      end
      out << %(<rect x="30" y="14" width="4" height="32" fill="#{accent}"/>)
      out << %(<text class="sheet-heading" x="38" y="#{title_y}" font-size="17" font-weight="bold">#{esc(page[:title])}</text>)
      out << %(<text x="38" y="44" font-size="9" fill="#666">#{esc(page[:subtitle].to_s)}</text>) unless page[:subtitle].to_s.empty?
      out << page[:body]
      out << %(<text x="38" y="#{footer_y-7}" font-size="#{base_font}" fill="#59616a">#{esc(truncate(opts['general_note'],145))}</text>) unless opts['general_note'].to_s.empty?
      out << %(<rect x="30" y="#{footer_y}" width="#{w - 60}" height="40" fill="#fff" stroke="#555" stroke-width="1.2"/>)
      out << %(<rect x="30" y="#{footer_y}" width="7" height="40" fill="#{accent}"/>)
      out << %(<text x="44" y="#{footer_y + 14}" font-size="10" font-weight="bold">#{esc(truncate(project, 52))}</text>)
      out << %(<text x="40" y="#{footer_y + 29}" font-size="8" fill="#555">#{esc(truncate(info, 85))}</text>) unless info.empty?
      title_logo = brand_image_payload(opts['brand_logo'], 'Company logo')
      if title_logo
        out << brand_image_svg(title_logo, w - 424, footer_y + 4, 28, 31)
      else
        out << %(<rect x="#{w - 424}" y="#{footer_y + 5}" width="27" height="29" rx="3" fill="#{accent}"/>)
        out << %(<text x="#{w - 410.5}" y="#{footer_y + 23}" font-size="7" font-weight="bold" fill="#fff" text-anchor="middle">#{esc(truncate(opts['brand_mark'], 5))}</text>)
      end
      out << %(<text x="#{w - 390}" y="#{footer_y + 14}" font-size="#{base_font}" font-weight="bold">#{esc(truncate(opts['brand_name'], 28))}</text>)
      out << %(<text x="#{w - 390}" y="#{footer_y + 28}" font-size="#{[base_font-1,7].max}" fill="#555">#{esc(truncate(opts['brand_contact'], 42))}</text>)
      out << %(<text x="#{w - 275}" y="#{footer_y + 12}" font-size="7">Drawn: #{esc(opts['designer'])}  Checked: #{esc(opts['checked_by'])}</text>)
      out << %(<text x="#{w - 275}" y="#{footer_y + 23}" font-size="7">Approved: #{esc(opts['approved_by'])}</text>)
      out << %(<text x="#{w - 275}" y="#{footer_y + 34}" font-size="7">#{esc(opts['drawing_number'])}  Rev #{esc(opts['revision'])}  #{Time.now.strftime('%Y-%m-%d')}</text>)
      out << %(<text class="sheet-folio" x="#{w - 50}" y="#{footer_y + 24}" font-size="11" font-weight="bold" text-anchor="end">#{page_num} / #{total}</text>)
      out << %(<text x="#{w-50}" y="44" font-size="8" font-weight="bold" text-anchor="end" fill="#{accent}">#{esc(status.upcase)}</text>) unless status.empty?
      out << '</svg>'
      out.join("\n")
    end

    def sheet_edit_script
      <<-'JS'
function updateSheet(sheet, state) {
  sheet.classList.toggle('hidden', !state.visible);
  var svg = sheet.querySelector('svg');
  if (!svg) return;
  var heading = svg.querySelector('.sheet-heading');
  if (heading) heading.textContent = state.title;
  var note = svg.querySelector('.sheet-override');
  if (!state.note) {
    if (note) note.parentNode.removeChild(note);
    return;
  }
  if (!note) {
    var ns = 'http://www.w3.org/2000/svg';
    var width = svg.viewBox.baseVal.width, height = svg.viewBox.baseVal.height;
    note = document.createElementNS(ns, 'g');
    note.setAttribute('class', 'sheet-override');
    var bg = document.createElementNS(ns, 'rect');
    bg.setAttribute('x', 38); bg.setAttribute('y', height - 82);
    bg.setAttribute('width', width - 76); bg.setAttribute('height', 18);
    bg.setAttribute('fill', '#fff7ed'); bg.setAttribute('stroke', '#e7a94f');
    note.appendChild(bg);
    var label = document.createElementNS(ns, 'text');
    label.setAttribute('x', 48); label.setAttribute('y', height - 70);
    label.setAttribute('font-size', 8); label.setAttribute('fill', '#7c4a08');
    note.appendChild(label);
    svg.appendChild(note);
  }
  note.querySelector('text').textContent = 'SHEET OVERRIDE: ' + state.note.slice(0,150);
}
      JS
    end

    def build_print_html(pages, opts)
      pw, ph, _pxw, _pxh = paper_geometry(opts)
      css_page = "#{opts['paper']} #{opts['orientation']}"
      sheets = pages.each_with_index.map { |p, i| %(<section class="sheet" id="page-#{i + 1}" data-key="#{esc_attr(p[:key])}" data-title="#{esc_attr(p[:title])}">#{p[:svg]}</section>) }.join("\n")
      metadata = pages.map { |p| { key: p[:key], title: p[:title], note: p[:sheet_note].to_s, cover: !!p[:cover], visible: p.fetch(:visible, true), copies: p.fetch(:copies, 1) } }
      safe_metadata_json = JSON.generate(metadata).gsub('<') { '\\u003c' }
      html = ("<!DOCTYPE html><html><head><meta charset='utf-8'><title>#{esc(opts['project'].to_s)} - 2D Documentation</title>" \
        "<style>@page{size:#{css_page};margin:0}*{box-sizing:border-box}html,body{margin:0;background:#cfd3d8;font-family:#{esc(safe_font_family(opts['font_family']))}}" \
        "body{padding-left:182px}.sheet{width:#{pw}mm;height:#{ph}mm;margin:16px auto;background:#fff;box-shadow:0 2px 14px rgba(0,0,0,.22);page-break-after:always;overflow:hidden}" \
        ".sheet svg{display:block;width:100%;height:100%}.preview-tools{position:fixed;z-index:10;top:10px;right:16px;display:flex;gap:6px;align-items:center;padding:6px;background:rgba(255,255,255,.94);border:1px solid #bbb;border-radius:8px;box-shadow:0 2px 8px rgba(0,0,0,.15)}" \
        ".preview-tools button,.preview-tools select{font:12px Helvetica,Arial,sans-serif;padding:5px 8px;border:1px solid #bbb;border-radius:5px;background:#fff}.page-count{font-size:11px;color:#555}" \
        ".navigator{position:fixed;left:0;top:0;bottom:0;width:174px;padding:12px 10px;overflow:auto;background:#f8f9fa;border-right:1px solid #b9bec5;z-index:11}.navigator h2{font-size:11px;letter-spacing:.06em;text-transform:uppercase;color:#65707a;margin:2px 3px 10px}.thumb{padding:6px;margin-bottom:8px;border:1px solid #cbd0d6;border-radius:7px;background:#fff;cursor:pointer}.thumb.active{border-color:#{safe_color(opts['brand_color'])};box-shadow:0 0 0 1px #{safe_color(opts['brand_color'])}}.thumb.off{opacity:.45}.mini{height:82px;overflow:hidden;background:#fff;border:1px solid #e5e7eb}.mini svg{width:100%;height:100%;display:block}.thumb-title{font-size:10px;font-weight:bold;margin:5px 0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.thumb-note{font-size:9px;color:#9a5b0b;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.thumb-tools{display:grid;grid-template-columns:repeat(5,1fr);gap:3px}.thumb-tools button{padding:3px;border:1px solid #d5d8dc;border-radius:4px;background:#fff;font-size:10px}.hint{font-size:9px;line-height:1.35;color:#727980;margin:8px 3px}" \
        "@media print{html,body{background:#fff;padding:0}.preview-tools,.navigator{display:none}.sheet{zoom:1!important;margin:0;box-shadow:none;break-after:page}.sheet.hidden{display:none}}</style></head><body>" \
        "<nav class='navigator'><h2>Sheets</h2><div id='thumbs'></div><p class='hint'>Reorder, hide or duplicate sheets here. Export actions keep this arrangement.</p></nav>" \
        "<div class='preview-tools'><button onclick='go(-1)' aria-label='Previous page'>&lt;</button><span class='page-count' id='pc'>1 / #{pages.size}</span><button onclick='go(1)' aria-label='Next page'>&gt;</button>" \
        "<select id='zoom' onchange='zoomTo(this.value)' aria-label='Preview zoom'><option value='fit'>Fit page</option><option value='0.75'>75%</option><option value='1'>100%</option><option value='1.25'>125%</option></select><button onclick='window.print()'>Print</button></div>#{sheets}" \
        "<script>var model=#{safe_metadata_json},p=0;function sheets(){return Array.prototype.slice.call(document.querySelectorAll('.sheet'))}function state(){return model.map(function(m){return{key:m.key,title:m.title,note:m.note,visible:m.visible,copies:m.copies}})}function addButton(host,title,text){var button=document.createElement('button');button.title=title;button.textContent=text;host.appendChild(button);return button}function numberSheets(){var visible=model.filter(function(m){return m.visible});var body=visible.filter(function(m){return !m.cover});var ss=sheets();model.forEach(function(m,i){var sheet=ss[i],folio=sheet.querySelector('.sheet-folio');if(folio)folio.textContent=(visible.indexOf(m)+1)+' / '+visible.length;if(!m.cover)return;var titles=sheet.querySelectorAll('.cover-index-title'),nums=sheet.querySelectorAll('.cover-index-number');for(var j=0;j<titles.length;j++){titles[j].textContent=body[j]?body[j].title:'';nums[j].textContent=body[j]?('0'+(visible.indexOf(body[j])+1)).slice(-2):''}})}#{sheet_edit_script}function renderNav(){numberSheets();var host=document.getElementById('thumbs');host.innerHTML='';model.forEach(function(m,i){var s=sheets()[i],d=document.createElement('div');updateSheet(s,m);d.className='thumb'+(i===p?' active':'')+(m.visible?'':' off');var mini=document.createElement('div');mini.className='mini';var source=s.querySelector('svg');if(source)mini.appendChild(source.cloneNode(true));d.appendChild(mini);var title=document.createElement('div');title.className='thumb-title';title.textContent=(i+1)+'. '+m.title;d.appendChild(title);if(m.note){var note=document.createElement('div');note.className='thumb-note';note.textContent=m.note;d.appendChild(note)}var tools=document.createElement('div');tools.className='thumb-tools';var b=[addButton(tools,'Move up','↑'),addButton(tools,'Move down','↓'),addButton(tools,'Show or hide',m.visible?'◉':'○'),addButton(tools,'Duplicate for export','+'+m.copies),addButton(tools,'Edit title / note','✎')];d.appendChild(tools);d.onclick=function(e){if(e.target.tagName!=='BUTTON'){p=i;show()}};b[0].onclick=function(){move(i,-1)};b[1].onclick=function(){move(i,1)};b[2].onclick=function(){if(m.visible&&model.filter(function(x){return x.visible}).length<=1)return;m.visible=!m.visible;s.classList.toggle('hidden',!m.visible);renderNav()};b[3].onclick=function(){m.copies=m.copies%5+1;renderNav()};b[4].onclick=function(){var t=prompt('Sheet title',m.title);if(t!==null&&t.trim())m.title=t.trim();var n=prompt('Sheet note / override',m.note||'');if(n!==null)m.note=n.trim();renderNav()};host.appendChild(d)});notify()}function notify(){try{parent.postMessage({type:'kcs-sheet-state',state:state()},'*')}catch(e){}}function move(i,d){var j=i+d;if(j<0||j>=model.length)return;var ss=sheets(),node=ss[i],other=ss[j],parent=node.parentNode;if(d<0)parent.insertBefore(node,other);else parent.insertBefore(node,other.nextSibling);var m=model.splice(i,1)[0];model.splice(j,0,m);p=j;renderNav()}function show(){var ss=sheets();p=Math.max(0,Math.min(ss.length-1,p));document.getElementById('pc').textContent=(p+1)+' / '+ss.length;ss[p].scrollIntoView({behavior:'smooth',block:'start'});renderNav()}function go(d){p+=d;show()}function zoomTo(v){var z=v==='fit'?Math.min(1,(innerWidth-220)/document.querySelector('.sheet').offsetWidth):parseFloat(v);sheets().forEach(function(s){s.style.zoom=z})}window.KCSSheets={state:state};renderNav()</script></body></html>")
      html
    end

    def write_print_preview(html)
      file = Tempfile.create(['kcs_2d_print_preview_', '.html'], Sketchup.temp_dir)
      begin
        file.binmode
        file.write(html)
        file.close
        file.path
      rescue StandardError
        file.close unless file.closed?
        File.delete(file.path) if File.file?(file.path)
        raise
      end
    end

    def file_url(path)
      normalized = path.to_s.tr('\\', '/').sub(%r{\A/+}, '')
      safe = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/: '
      encoded = normalized.bytes.map do |byte|
        char = byte.chr
        safe.include?(char) && char != ' ' ? char : "%%%02X" % byte
      end.join
      (path.to_s.tr('\\', '/').start_with?('//') ? 'file://' : 'file:///') + encoded
    end

    def pages_to_svg(pages)
      gap = 24
      width = pages.map { |p| p[:w] }.max
      height = pages.reduce(0) { |sum, p| sum + p[:h] + gap }
      body = pages.each_with_index.map do |p, i|
        y = pages[0...i].reduce(0) { |sum, prior| sum + prior[:h] + gap }
        %(<g transform="translate(0,#{y})">#{p[:svg]}</g>)
      end.join("\n")
      %(<?xml version="1.0" encoding="UTF-8"?>\n<svg xmlns="http://www.w3.org/2000/svg" width="#{width}" height="#{height}" viewBox="0 0 #{width} #{height}">#{body}</svg>)
    end

    # Minimal vector PDF serializer for the SVG primitives emitted by this
    # exporter. It avoids external gems and produces real multi-page PDF files
    # directly inside SketchUp (lines and text remain sharp when zoomed).
    def write_vector_pdf(pages, path, opts)
      pw_mm, ph_mm, _pxw, _pxh = paper_geometry(opts)
      media_w = pw_mm * 72.0 / 25.4
      media_h = ph_mm * 72.0 / 25.4
      objects = Array.new(5)
      objects[1] = '<< /Type /Catalog /Pages 2 0 R >>'
      objects[3] = '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>'
      objects[4] = '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>'
      kids = []; page_ids = []
      shared_images = {}
      pages.each do |page|
        image_resources={}
        extract_svg_images(page[:svg]).each_with_index do |image,index|
          name="Im#{index+1}"
          cached = shared_images[image[:href]]
          if cached
            image_id = cached[:id]
          else
            image_id=objects.length
            filter = image[:format] == 'png' ? '/FlateDecode' : '/DCTDecode'
            color_space = image[:color_space] || '/DeviceRGB'
            objects << ("<< /Type /XObject /Subtype /Image /Width #{image[:pixel_width]} /Height #{image[:pixel_height]} " \
                        "/ColorSpace #{color_space} /BitsPerComponent 8 /Filter #{filter} /Length #{image[:data].bytesize} >>\nstream\n".b + image[:data] + "\nendstream".b)
            shared_images[image[:href]] = { id: image_id }
          end
          image_resources[image[:href]]={name:name,id:image_id,pixel_width:image[:pixel_width],pixel_height:image[:pixel_height]}
        end
        content = svg_page_to_pdf(page[:svg], media_w, media_h, page[:w], page[:h],image_resources)
        content_id = objects.length
        objects << "<< /Length #{content.bytesize} >>\nstream\n#{content}\nendstream"
        page_id = objects.length
        kids << "#{page_id} 0 R"
        page_ids << page_id
        xobjects=image_resources.values.map{|image|"/#{image[:name]} #{image[:id]} 0 R"}.join(' ')
        xresource=xobjects.empty? ? '' : "/XObject << #{xobjects} >> "
        objects << "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 #{media_w.round(3)} #{media_h.round(3)}] " \
                   "/Resources << /Font << /F1 3 0 R /F2 4 0 R >> #{xresource}>> /Contents #{content_id} 0 R >>"
      end
      objects[2] = "<< /Type /Pages /Count #{kids.size} /Kids [#{kids.join(' ')}] >>"

      # PDF outline bookmarks plus clickable cover index and external SVG links.
      outline_root = objects.length; objects << nil; outline_items = []
      pages.each_with_index do |page, idx|
        item_id = objects.length; outline_items << item_id; objects << nil
      end
      outline_items.each_with_index do |item_id, idx|
        prev_ref = idx > 0 ? "/Prev #{outline_items[idx-1]} 0 R " : ''
        next_ref = idx < outline_items.length-1 ? "/Next #{outline_items[idx+1]} 0 R " : ''
        objects[item_id] = "<< /Title (#{pdf_escape(pdf_ascii(pages[idx][:title]))}) /Parent #{outline_root} 0 R #{prev_ref}#{next_ref}/Dest [#{page_ids[idx]} 0 R /Fit] >>"
      end
      objects[outline_root] = "<< /Type /Outlines /First #{outline_items.first} 0 R /Last #{outline_items.last} 0 R /Count #{outline_items.size} >>"
      annotations = Array.new(pages.size) { [] }
      pages.each_with_index do |cover, cover_index|
        next unless cover[:cover]
        row = 0
        pages.each_with_index do |target, index|
          next if target[:cover]
          y = 220 + row * 17
          break if y > cover[:h] - 220
          annotations[cover_index] << pdf_link_annotation(
            objects, 42, y - 11, cover[:w] - 84, 15,
            media_w, media_h, cover[:w], cover[:h], "/Dest [#{page_ids[index]} 0 R /Fit]"
          )
          row += 1
        end
      end
      pages.each_with_index do |page, idx|
        svg_link_regions(page[:svg]).each do |link|
          action = "/A << /S /URI /URI (#{pdf_escape(pdf_ascii(link[:href]))}) >>"
          annotations[idx] << pdf_link_annotation(objects, link[:x], link[:y], link[:w], link[:h],
                                                    media_w, media_h, page[:w], page[:h], action)
        end
      end
      page_ids.each_with_index do |page_id, idx|
        next if annotations[idx].empty?
        refs = annotations[idx].map { |annotation_id| "#{annotation_id} 0 R" }.join(' ')
        objects[page_id] = objects[page_id].sub(/ >>\z/, " /Annots [#{refs}] >>")
      end
      objects[1] = "<< /Type /Catalog /Pages 2 0 R /Outlines #{outline_root} 0 R /PageMode /UseOutlines >>"

      pdf = "%PDF-1.4\n%KCS\n".b
      offsets = Array.new(objects.length, 0)
      (1...objects.length).each do |i|
        offsets[i] = pdf.bytesize
        pdf << "#{i} 0 obj\n#{objects[i]}\nendobj\n".b
      end
      xref = pdf.bytesize
      pdf << "xref\n0 #{objects.length}\n0000000000 65535 f \n"
      (1...objects.length).each { |i| pdf << format('%010d 00000 n ', offsets[i]) << "\n" }
      pdf << "trailer\n<< /Size #{objects.length} /Root 1 0 R >>\nstartxref\n#{xref}\n%%EOF\n"
      atomic_write(path, pdf, true)
    end

    def pdf_link_annotation(objects, x, y, w, h, media_w, media_h, svg_w, svg_h, destination)
      sx=media_w/svg_w.to_f;sy=media_h/svg_h.to_f;x1=x.to_f*sx;x2=(x.to_f+w.to_f)*sx;y1=media_h-(y.to_f+h.to_f)*sy;y2=media_h-y.to_f*sy
      id=objects.length;objects << "<< /Type /Annot /Subtype /Link /Rect [#{x1.round(2)} #{y1.round(2)} #{x2.round(2)} #{y2.round(2)}] /Border [0 0 0] #{destination} >>";id
    end

    def svg_link_regions(svg)
      doc=REXML::Document.new(svg);regions=[]
      REXML::XPath.each(doc,'//*[local-name()="a"]') do |node|
        href=node.attributes['href'].to_s;next if href.empty?;rect=node.elements.to_a.find{|e|e.name.to_s.split(':').last=='rect'}
        if rect
          regions << {href:href,x:rect.attributes['x'].to_f,y:rect.attributes['y'].to_f,w:rect.attributes['width'].to_f,h:rect.attributes['height'].to_f}
        else
          text=node.elements.to_a.find{|e|e.name.to_s.split(':').last=='text'}
          regions << {href:href,x:text.attributes['x'].to_f,y:text.attributes['y'].to_f-10,w:[text.text.to_s.length*5,40].max,h:14} if text
        end
      end
      regions
    rescue StandardError => e
      KitchenCrafter.log_error('svg_link_regions', e)
      []
    end

    def extract_svg_images(svg)
      doc=REXML::Document.new(svg);images=[]
      REXML::XPath.each(doc,'//*[local-name()="image"]') do |node|
        href=node.attributes['href'].to_s
        next unless href =~ /\Adata:image\/(jpeg|png);base64,/

        format = Regexp.last_match(1)
        raw = Base64.decode64(href.split(',',2)[1])
        if format == 'png'
          decoded = pdf_png_stream(raw)
          images << decoded.merge(href: href, format: 'png') if decoded
        else
          frame = jpeg_frame(raw)
          next unless frame
          space = { 1 => '/DeviceGray', 3 => '/DeviceRGB', 4 => '/DeviceCMYK' }[frame[2]]
          next unless space
          images << { href: href, data: raw, pixel_width: frame[0], pixel_height: frame[1],
                      format: 'jpeg', color_space: space }
        end
      end
      images.select{|image|image[:pixel_width]>0&&image[:pixel_height]>0&&!image[:data].empty?}
    rescue StandardError => e
      KitchenCrafter.log_error('extract_svg_images', e)
      []
    end

    def pdf_png_stream(data)
      return nil unless data.byteslice(0, 8) == PNG_SIGNATURE

      offset = 8; idat = ''.b; palette = nil; transparency = nil; header = nil
      while offset + 12 <= data.bytesize
        length = data.byteslice(offset, 4).unpack('N').first
        type = data.byteslice(offset + 4, 4)
        chunk = data.byteslice(offset + 8, length)
        case type
        when 'IHDR' then header = chunk.unpack('NNCCCCC')
        when 'PLTE' then palette = chunk.bytes.each_slice(3).to_a
        when 'tRNS' then transparency = chunk.bytes
        when 'IDAT' then idat << chunk
        when 'IEND' then break
        end
        offset += length + 12
      end
      return nil unless header

      width, height, bit_depth, color_type, compression, filter_method, interlace = header
      return nil unless width > 0 && height > 0 && compression == 0 && filter_method == 0
      channels = { 0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4 }[color_type]
      depths = { 0 => [1, 2, 4, 8, 16], 2 => [8, 16], 3 => [1, 2, 4, 8], 4 => [8, 16], 6 => [8, 16] }
      return nil unless channels && depths[color_type].include?(bit_depth) && [0, 1].include?(interlace)

      passes = interlace.zero? ? [[0, 0, 1, 1]] :
        [[0,0,8,8], [4,0,8,8], [0,4,4,8], [2,0,4,4], [0,2,2,4], [1,0,2,2], [0,1,1,2]]
      inflated = Zlib::Inflate.inflate(idat)
      pixel_bytes = [(channels * bit_depth + 7) / 8, 1].max
      transparent = transparency && transparency.pack('C*').unpack('n*')
      maximum = (1 << bit_depth) - 1
      cursor = 0
      # Verify the decompressed size before allocating the output image.
      expected = passes.inject(0) do |sum, pass|
        x, y, dx, dy = pass
        next sum if x >= width || y >= height
        columns = (width - x + dx - 1) / dx
        rows = (height - y + dy - 1) / dy
        sum + rows * (1 + (columns * channels * bit_depth + 7) / 8)
      end
      return nil unless inflated.bytesize == expected
      rgb = "\0".b * (width * height * 3)
      passes.each do |x, y, dx, dy|
        next if x >= width || y >= height
        columns = (width - x + dx - 1) / dx
        row_bytes = (columns * channels * bit_depth + 7) / 8
        previous = Array.new(row_bytes, 0)
        y.step(height - 1, dy) do |py|
          filter = inflated.getbyte(cursor)
          row = inflated.byteslice(cursor + 1, row_bytes).bytes
          cursor += row_bytes + 1
          row.each_index do |i|
            left = i >= pixel_bytes ? row[i - pixel_bytes] : 0
            above = previous[i]
            prediction = case filter
                         when 0 then 0
                         when 1 then left
                         when 2 then above
                         when 3 then (left + above) / 2
                         when 4 then png_paeth(left, above, i >= pixel_bytes ? previous[i - pixel_bytes] : 0)
                         else return nil
                         end
            row[i] = (row[i] + prediction) & 255
          end
          previous = row
          samples = if bit_depth == 16
                      row.pack('C*').unpack('n*')
                    elsif bit_depth < 8
                      unpack_png_palette_indices(row, bit_depth, columns)
                    else
                      row
                    end
          samples.each_slice(channels).with_index do |sample, i|
            if color_type == 3
              color = palette && palette[sample.first]
              return nil unless color
              alpha = (transparency && transparency[sample.first]) || 255
            else
              alpha = [4, 6].include?(color_type) ? sample.pop * 255 / maximum : 255
              alpha = 0 if sample == transparent
              color = sample.map { |value| value * 255 / maximum }
              color *= 3 if color.length == 1
            end
            offset = (py * width + x + i * dx) * 3
            color.each_with_index { |v, c| rgb.setbyte(offset + c, composite_on_white(v, alpha)) }
          end
        end
      end
      { data: Zlib::Deflate.deflate(rgb), pixel_width: width, pixel_height: height,
        color_space: '/DeviceRGB' }
    rescue StandardError => e
      puts "[Kitchen Crafter] PNG PDF embedding failed: #{e.message}"
      nil
    end

    def png_paeth(a, b, c)
      p = a + b - c
      pa = (p - a).abs; pb = (p - b).abs; pc = (p - c).abs
      pa <= pb && pa <= pc ? a : (pb <= pc ? b : c)
    end

    def unpack_png_palette_indices(row, bit_depth, width)
      return row.first(width) if bit_depth == 8

      mask = (1 << bit_depth) - 1
      Array.new(width) do |index|
        bit = index * bit_depth
        shift = 8 - bit_depth - (bit % 8)
        (row[bit / 8] >> shift) & mask
      end
    end

    def composite_on_white(component, alpha)
      ((component.to_i * alpha.to_i + 255 * (255 - alpha.to_i)) / 255.0).round
    end

    def svg_page_to_pdf(svg, media_w, media_h, svg_w, svg_h, image_resources = {})
      doc = REXML::Document.new(svg)
      sx = media_w / svg_w.to_f
      sy = media_h / svg_h.to_f
      commands = ["1 J 1 j"]
      svg_pdf_walk(doc.root, commands, [1.0, 1.0, 0.0, 0.0], sx, sy, media_h,image_resources)
      commands.join("\n")
    end

    def svg_pdf_walk(element, out, transform, page_sx, page_sy, page_h, image_resources = {})
      return unless element
      local = combine_svg_transform(transform, element.attributes['transform'])
      name = element.name.to_s.split(':').last
      case name
      when 'svg', 'g', 'a'
        element.elements.each { |child| svg_pdf_walk(child, out, local, page_sx, page_sy, page_h,image_resources) }
      when 'rect'
        x, y = svg_point(element.attributes['x'], element.attributes['y'], local)
        w = element.attributes['width'].to_f * local[0]
        h = element.attributes['height'].to_f * local[1]
        gradient = element.attributes['fill'].to_s[/\Aurl\(#([\w-]+)\)\z/, 1]
        if gradient
          definition = REXML::XPath.first(element.document, "//*[local-name()='linearGradient' and @id='#{gradient}']")
          stops = definition && definition.elements.to_a.map do |stop|
            [stop.attributes['offset'].to_f, pdf_color(stop.attributes['stop-color'])]
          end
          if stops && stops.size >= 2
            stops.each_cons(2) do |start, finish|
              steps = [(64 * (finish[0] - start[0])).ceil, 1].max
              steps.times do |step|
                fraction = (step + 0.5) / steps
                color = start[1].zip(finish[1]).map { |lo, hi| lo + fraction * (hi - lo) }
                band = h * (finish[0] - start[0]) / steps
                top = y + h * start[0] + band * step
                out << format('%.4f %.4f %.4f rg %.3f %.3f %.3f %.3f re f',
                              *color, x * page_sx, page_h - (top + band) * page_sy,
                              w * page_sx, band * page_sy)
              end
            end
            element.attributes['fill'] = 'none'
          end
        end
        pdf_paint_style(element, out, page_sx, page_sy)
        out << format('%.3f %.3f %.3f %.3f re %s', x * page_sx, page_h - (y + h) * page_sy,
                      w * page_sx, h * page_sy, pdf_paint_operator(element))
      when 'line'
        x1, y1 = svg_point(element.attributes['x1'], element.attributes['y1'], local)
        x2, y2 = svg_point(element.attributes['x2'], element.attributes['y2'], local)
        pdf_paint_style(element, out, page_sx, page_sy)
        out << format('%.3f %.3f m %.3f %.3f l S', x1 * page_sx, page_h - y1 * page_sy, x2 * page_sx, page_h - y2 * page_sy)
      when 'polygon', 'polyline'
        pts = element.attributes['points'].to_s.scan(/-?\d+(?:\.\d+)?/).map(&:to_f).each_slice(2).map { |x, y| svg_point(x, y, local) }
        unless pts.empty?
          pdf_paint_style(element, out, page_sx, page_sy)
          path = [format('%.3f %.3f m', pts[0][0] * page_sx, page_h - pts[0][1] * page_sy)]
          pts.drop(1).each { |p| path << format('%.3f %.3f l', p[0] * page_sx, page_h - p[1] * page_sy) }
          path << 'h' if name == 'polygon'
          path << pdf_paint_operator(element)
          out << path.join(' ')
        end
      when 'circle', 'ellipse'
        cx, cy = svg_point(element.attributes['cx'], element.attributes['cy'], local)
        raw_rx = name == 'circle' ? element.attributes['r'].to_f : element.attributes['rx'].to_f
        raw_ry = name == 'circle' ? element.attributes['r'].to_f : element.attributes['ry'].to_f
        rx = raw_rx * local[0] * page_sx
        ry = raw_ry * local[1] * page_sy
        cx *= page_sx; cy = page_h - cy * page_sy
        k = 0.5522847498
        pdf_paint_style(element, out, page_sx, page_sy)
        out << format('%.3f %.3f m %.3f %.3f %.3f %.3f %.3f %.3f c %.3f %.3f %.3f %.3f %.3f %.3f c %.3f %.3f %.3f %.3f %.3f %.3f c %.3f %.3f %.3f %.3f %.3f %.3f c %s',
                      cx + rx, cy, cx + rx, cy + k*ry, cx + k*rx, cy + ry, cx, cy + ry,
                      cx - k*rx, cy + ry, cx - rx, cy + k*ry, cx - rx, cy,
                      cx - rx, cy - k*ry, cx - k*rx, cy - ry, cx, cy - ry,
                      cx + k*rx, cy - ry, cx + rx, cy - k*ry, cx + rx, cy, pdf_paint_operator(element))
      when 'path'
        path_commands = svg_path_pdf_commands(element.attributes['d'].to_s, local, page_sx, page_sy, page_h)
        unless path_commands.empty?
          pdf_paint_style(element, out, page_sx, page_sy)
          out << "#{path_commands.join(' ')} #{pdf_path_paint_operator(element)}"
        end
      when 'text'
        text = pdf_ascii(element.texts.map(&:value).join)
        return if text.empty?
        x, y = svg_point(element.attributes['x'], element.attributes['y'], local)
        fs_svg = (element.attributes['font-size'] || 10).to_f * local[1]
        fs = [fs_svg * page_sy, 4.0].max
        anchor = element.attributes['text-anchor'].to_s
        approx = text.length * fs_svg * 0.48
        x -= approx / 2.0 if anchor == 'middle'
        x -= approx if anchor == 'end'
        font = element.attributes['font-weight'].to_s == 'bold' ? 'F2' : 'F1'
        color = pdf_color(element.attributes['fill'] || '#000000')
        out << "#{color.join(' ')} rg"
        if element.attributes['transform'].to_s.include?('rotate(-90')
          out << format('BT /%s %.3f Tf 0 1 -1 0 %.3f %.3f Tm (%s) Tj ET', font, fs, x * page_sx, page_h - y * page_sy, pdf_escape(text))
        else
          out << format('BT /%s %.3f Tf %.3f %.3f Td (%s) Tj ET', font, fs, x * page_sx, page_h - y * page_sy, pdf_escape(text))
        end
      when 'image'
        resource=image_resources[element.attributes['href'].to_s]
        return unless resource
        x,y=svg_point(element.attributes['x'],element.attributes['y'],local);w=element.attributes['width'].to_f*local[0];h=element.attributes['height'].to_f*local[1]
        image_aspect=resource[:pixel_width].to_f/[resource[:pixel_height],1].max;box_aspect=w/[h,0.001].max
        if image_aspect>box_aspect
          fitted_h=w/image_aspect;y+=(h-fitted_h)/2.0;h=fitted_h
        else
          fitted_w=h*image_aspect;x+=(w-fitted_w)/2.0;w=fitted_w
        end
        out << format('q %.3f 0 0 %.3f %.3f %.3f cm /%s Do Q',w*page_sx,h*page_sy,x*page_sx,page_h-(y+h)*page_sy,resource[:name])
      end
    end

    def combine_svg_transform(parent, attr)
      sx, sy, tx, ty = parent
      attr.to_s.scan(/(translate|scale|matrix)\s*\(([^)]*)\)/).each do |kind, values|
        nums = values.split(/[ ,]+/).map(&:to_f)
        if kind == 'translate'
          tx += (nums[0] || 0) * sx
          ty += (nums[1] || 0) * sy
        elsif kind == 'scale'
          sx *= nums[0] || 1
          sy *= nums[1] || nums[0] || 1
        elsif nums.size >= 6 && nums[1].abs < 0.000001 && nums[2].abs < 0.000001
          # Most branded SVGs use matrices only for scale/translation. Keep
          # those vector logos sharp in the direct PDF path; rotated/sheared
          # artwork remains fully supported in SVG/print-preview exports.
          tx += nums[4] * sx
          ty += nums[5] * sy
          sx *= nums[0]
          sy *= nums[3]
        end
      end
      [sx, sy, tx, ty]
    end

    def svg_path_pdf_commands(data, transform, page_sx, page_sy, page_h)
      tokens = data.to_s.scan(/[A-Za-z]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?/)
      return [] if tokens.empty?

      output = []; index = 0; command = nil; current = [0.0, 0.0]; start = current.dup
      last_cubic = nil; last_quadratic = nil
      param_counts = { 'M'=>2,'L'=>2,'H'=>1,'V'=>1,'C'=>6,'S'=>4,'Q'=>4,'T'=>2,'A'=>7,'Z'=>0 }
      while index < tokens.size
        if tokens[index] =~ /\A[A-Za-z]\z/
          command = tokens[index]
          index += 1
          if command.upcase == 'Z'
            output << 'h'; current = start.dup; last_cubic = last_quadratic = nil
            next
          end
        end
        break unless command

        upper = command.upcase; count = param_counts[upper]
        break unless count && index + count <= tokens.size
        break if tokens[index] =~ /\A[A-Za-z]\z/
        values = tokens[index, count].map(&:to_f); index += count
        relative = command == command.downcase
        case upper
        when 'M', 'L'
          point = [values[0] + (relative ? current[0] : 0), values[1] + (relative ? current[1] : 0)]
          output << pdf_path_point(point, transform, page_sx, page_sy, page_h, upper == 'M' ? 'm' : 'l')
          current = point; start = point.dup if upper == 'M'
          command = relative ? 'l' : 'L' if upper == 'M'
          last_cubic = last_quadratic = nil
        when 'H'
          point = [values[0] + (relative ? current[0] : 0), current[1]]
          output << pdf_path_point(point, transform, page_sx, page_sy, page_h, 'l'); current = point
          last_cubic = last_quadratic = nil
        when 'V'
          point = [current[0], values[0] + (relative ? current[1] : 0)]
          output << pdf_path_point(point, transform, page_sx, page_sy, page_h, 'l'); current = point
          last_cubic = last_quadratic = nil
        when 'C'
          points = values.each_slice(2).map { |px, py| [px + (relative ? current[0] : 0), py + (relative ? current[1] : 0)] }
          output << pdf_cubic_command(points[0], points[1], points[2], transform, page_sx, page_sy, page_h)
          last_cubic = points[1]; current = points[2]; last_quadratic = nil
        when 'S'
          c1 = last_cubic ? [2 * current[0] - last_cubic[0], 2 * current[1] - last_cubic[1]] : current.dup
          c2 = [values[0] + (relative ? current[0] : 0), values[1] + (relative ? current[1] : 0)]
          point = [values[2] + (relative ? current[0] : 0), values[3] + (relative ? current[1] : 0)]
          output << pdf_cubic_command(c1, c2, point, transform, page_sx, page_sy, page_h)
          last_cubic = c2; current = point; last_quadratic = nil
        when 'Q', 'T'
          control = if upper == 'Q'
                      [values[0] + (relative ? current[0] : 0), values[1] + (relative ? current[1] : 0)]
                    elsif last_quadratic
                      [2 * current[0] - last_quadratic[0], 2 * current[1] - last_quadratic[1]]
                    else
                      current.dup
                    end
          pair = upper == 'Q' ? values[2, 2] : values[0, 2]
          point = [pair[0] + (relative ? current[0] : 0), pair[1] + (relative ? current[1] : 0)]
          c1 = [current[0] + (control[0] - current[0]) * 2.0 / 3.0, current[1] + (control[1] - current[1]) * 2.0 / 3.0]
          c2 = [point[0] + (control[0] - point[0]) * 2.0 / 3.0, point[1] + (control[1] - point[1]) * 2.0 / 3.0]
          output << pdf_cubic_command(c1, c2, point, transform, page_sx, page_sy, page_h)
          last_quadratic = control; current = point; last_cubic = nil
        when 'A'
          point = [values[5] + (relative ? current[0] : 0), values[6] + (relative ? current[1] : 0)]
          svg_arc_points(current, values[0], values[1], values[2], values[3].to_i != 0, values[4].to_i != 0, point).each do |arc_point|
            output << pdf_path_point(arc_point, transform, page_sx, page_sy, page_h, 'l')
          end
          current = point; last_cubic = last_quadratic = nil
        end
      end
      output
    rescue StandardError => e
      KitchenCrafter.log_error('svg_path_pdf_commands', e)
      []
    end

    def pdf_path_point(point, transform, page_sx, page_sy, page_h, operator)
      x, y = svg_point(point[0], point[1], transform)
      format('%.3f %.3f %s', x * page_sx, page_h - y * page_sy, operator)
    end

    def pdf_cubic_command(c1, c2, point, transform, page_sx, page_sy, page_h)
      points = [c1, c2, point].map { |p| svg_point(p[0], p[1], transform) }
      format('%.3f %.3f %.3f %.3f %.3f %.3f c',
             points[0][0] * page_sx, page_h - points[0][1] * page_sy,
             points[1][0] * page_sx, page_h - points[1][1] * page_sy,
             points[2][0] * page_sx, page_h - points[2][1] * page_sy)
    end

    def svg_arc_points(start, radius_x, radius_y, rotation, large_arc, sweep, finish)
      rx = radius_x.to_f.abs; ry = radius_y.to_f.abs
      return [finish] if rx <= 0 || ry <= 0 || start == finish
      phi = rotation.to_f * Math::PI / 180.0
      cos_phi = Math.cos(phi); sin_phi = Math.sin(phi)
      dx = (start[0] - finish[0]) / 2.0; dy = (start[1] - finish[1]) / 2.0
      x1 = cos_phi * dx + sin_phi * dy; y1 = -sin_phi * dx + cos_phi * dy
      scale = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
      if scale > 1
        factor = Math.sqrt(scale); rx *= factor; ry *= factor
      end
      numerator = [rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1, 0.0].max
      denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
      coefficient = denominator <= 0 ? 0.0 : Math.sqrt(numerator / denominator)
      coefficient *= -1 if large_arc == sweep
      cx1 = coefficient * (rx * y1 / ry); cy1 = coefficient * (-ry * x1 / rx)
      cx = cos_phi * cx1 - sin_phi * cy1 + (start[0] + finish[0]) / 2.0
      cy = sin_phi * cx1 + cos_phi * cy1 + (start[1] + finish[1]) / 2.0
      angle = lambda do |ux, uy, vx, vy|
        dot = ux * vx + uy * vy
        length = Math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
        value = length <= 0 ? 1.0 : [[dot / length, -1.0].max, 1.0].min
        result = Math.acos(value)
        (ux * vy - uy * vx) < 0 ? -result : result
      end
      ux = (x1 - cx1) / rx; uy = (y1 - cy1) / ry
      vx = (-x1 - cx1) / rx; vy = (-y1 - cy1) / ry
      start_angle = angle.call(1, 0, ux, uy)
      delta = angle.call(ux, uy, vx, vy)
      delta -= 2 * Math::PI if !sweep && delta > 0
      delta += 2 * Math::PI if sweep && delta < 0
      segments = [[(delta.abs / (Math::PI / 8.0)).ceil, 2].max, 32].min
      (1..segments).map do |index|
        theta = start_angle + delta * index.to_f / segments
        [cx + cos_phi * rx * Math.cos(theta) - sin_phi * ry * Math.sin(theta),
         cy + sin_phi * rx * Math.cos(theta) + cos_phi * ry * Math.sin(theta)]
      end
    rescue StandardError => e
      KitchenCrafter.log_error('svg_arc_points', e)
      [finish]
    end

    def pdf_path_paint_operator(element)
      base = pdf_paint_operator(element)
      element.attributes['fill-rule'].to_s == 'evenodd' && %w[f B].include?(base) ? "#{base}*" : base
    end

    def svg_point(x, y, transform)
      sx, sy, tx, ty = transform
      [x.to_f * sx + tx, y.to_f * sy + ty]
    end

    def pdf_paint_style(element, out, page_sx, page_sy)
      stroke = element.attributes['stroke'].to_s
      fill = element.attributes['fill'].to_s
      out << "#{pdf_color(stroke).join(' ')} RG" unless stroke.empty? || stroke == 'none'
      out << "#{pdf_color(fill.empty? ? '#000000' : fill).join(' ')} rg" unless fill == 'none'
      width = (element.attributes['stroke-width'] || 1).to_f * (page_sx + page_sy) / 2.0
      out << format('%.3f w', [width, 0.2].max)
      dash = element.attributes['stroke-dasharray'].to_s
      if dash.empty?
        out << '[] 0 d'
      else
        nums = dash.split(/[ ,]+/).map { |n| n.to_f * (page_sx + page_sy) / 2.0 }
        out << "[#{nums.map { |n| n.round(3) }.join(' ')}] 0 d"
      end
    end

    def pdf_paint_operator(element)
      fill = element.attributes['fill'].to_s
      stroke = element.attributes['stroke'].to_s
      has_fill = fill != 'none'
      has_stroke = !stroke.empty? && stroke != 'none'
      return 'B' if has_fill && has_stroke
      return 'f' if has_fill
      has_stroke ? 'S' : 'n'
    end

    def pdf_color(value)
      raw = value.to_s
      if raw =~ /#([0-9a-fA-F]{3})(?:\b|$)/
        raw = '#' + Regexp.last_match(1).chars.map { |c| c * 2 }.join
      end
      hex = raw[/#[0-9a-fA-F]{6}/]
      return [0, 0, 0] unless hex
      [hex[1,2], hex[3,2], hex[5,2]].map { |v| (v.to_i(16) / 255.0).round(4) }
    end

    def pdf_ascii(text)
      text.to_s.gsub('×', 'x').gsub('›', '>').gsub('•', '-').gsub('±', '+/-').gsub('–', '-').gsub('—', '-')
          .encode('Windows-1252', invalid: :replace, undef: :replace, replace: '?')
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:2993')
      text.to_s.gsub(/[^\x20-\x7e]/, '?')
    end

    def pdf_escape(text)
      text.to_s.gsub(/[\\()]/) { |character| '\\' + character }
    end

    def wall_name(run, opts = nil)
      if opts && !opts['wall_names'].to_s.strip.empty?
        pairs = opts['wall_names'].to_s.split(/[;,]/).map { |p| p.split('=', 2).map { |s| s.to_s.strip } }.select { |pair| pair.length == 2 && !pair.first.empty? }.to_h
        return pairs[run[:label]] unless pairs[run[:label]].to_s.empty?
      end
      if run[:island] || Array(run[:items]).all? { |record| record[:category].to_s == 'Island' }
        name = Array(run[:items]).first
        name = name && name[:spec] && name[:spec]['name'].to_s
        name = 'Kitchen island' if name.to_s.empty?
        return "#{name} #{run[:label]} - front elevation"
      end
      direction = { '+Y' => 'North', '-X' => 'West', '-Y' => 'South', '+X' => 'East' }[run[:face_key]] || 'Unassigned'
      "Wall #{run[:label]} - #{direction} elevation"
    end

    def scale_label(opts, px_per_mm)
      return "Scale 1:#{opts['scale']}" unless opts['scale'].to_s == 'fit'
      n = px_per_mm.to_f > 0 ? (SCREEN_PX_PER_MM / px_per_mm).round : 0
      "Fit to sheet (approximately 1:#{n})"
    end

    def parse_rows(spec, front)
      return nil unless %w[custom display].include?(front.to_s)
      rows = spec['rows']
      if rows.is_a?(String)
        begin
          rows = JSON.parse(rows)
        rescue JSON::ParserError, TypeError => e
          KitchenCrafter.log_error('parse_rows', e)
          raise ArgumentError, "Stored custom rows are invalid JSON: #{e.message}"
        end
      end
      return nil if rows.nil?
      raise ArgumentError, 'Stored custom rows must be an array.' unless rows.is_a?(Array)

      rows
    end

    def plinth_height_for(spec)
      if spec.is_a?(Hash)
        enabled = spec.key?('plinth') ? spec['plinth'] : spec[:plinth]
        return 0.0 unless export_boolean(enabled, true)
      end
      value = spec.is_a?(Hash) ? (spec['plinth_h'] || spec[:plinth_h]) : nil
      return 80.0 if value.nil? || value.to_s.strip.empty?

      value.to_f
    end

    def truncate(text, max)
      s = text.to_s
      s.length > max ? s[0, max - 1] + '...' : s
    end

    def wrap_text(text, max)
      words = text.to_s.split(/\s+/)
      lines = ['']
      words.each do |word|
        if !lines.last.empty? && (lines.last.length + word.length + 1) > max
          lines << word
        else
          lines[-1] = [lines.last, word].reject(&:empty?).join(' ')
        end
      end
      lines
    end

    def safe_color(value)
      value.to_s =~ /\A#[0-9a-fA-F]{6}\z/ ? value.to_s : '#0e7490'
    end

    def safe_font_family(value)
      allowed = ["Helvetica,Arial,sans-serif", "system-ui,'Noto Sans','Noto Sans Thai',Arial,sans-serif",
                 "Arial,'Noto Sans',sans-serif", 'system-ui,sans-serif']
      allowed.include?(value.to_s) ? value.to_s : allowed.first
    end

    def stable_ref_sort(ref)
      [ref.to_s[/\d+/].to_i, ref.to_s]
    end

    def parse_revision_history(opts)
      rows = opts['revision_history'].to_s.split(/\r?\n/).map { |line| line.split('|', 4).map { |v| v.to_s.strip } }
      if rows.empty?
        rows << [opts['revision'].to_s, Time.now.strftime('%Y-%m-%d'), opts['revision_description'].to_s, opts['designer'].to_s]
      end
      rows
    end

    # Derive a human-readable drawing reference for each cabinet. Persistence is
    # opt-in because ordinary exports must not dirty the model or add an undo
    # entry; once explicitly assigned, inserting or moving other cabinets no
    # longer renumbers existing drawings.
    def assign_stable_references(records, runs, persist = false)
      operation_open = false
      dict = 'KitchenCrafter'
      key = 'export_ref'
      model = active_model_or_raise('assigning export references')
      occurrence_refs = begin
        raw_refs = model.get_attribute(PROJECT_DICT, 'occurrence_refs').to_s
        raw_refs.empty? ? {} : JSON.parse(raw_refs)
      rescue StandardError => e
        KitchenCrafter.log_error('assign_stable_references', e)
        {}
      end
      all_occurrences = collect_cabinets(model, 'all')
      identity_groups = []
      all_occurrences.each do |instance|
        entity = instance.respond_to?(:entity) ? instance.entity : instance
        group = identity_groups.find do |candidate|
          candidate[:entity].equal?(entity) || candidate[:entity] == entity
        end
        if group
          group[:count] += 1
        else
          identity_groups << { entity: entity, count: 1, first: instance }
        end
      end
      identity_group = lambda do |instance|
        entity = instance.respond_to?(:entity) ? instance.entity : instance
        identity_groups.find do |candidate|
          candidate[:entity].equal?(entity) || candidate[:entity] == entity
        end
      end
      stored_reference = lambda do |instance|
        occurrence_key = instance.occurrence_key.to_s
        ref = occurrence_refs[occurrence_key].to_s
        next ref unless ref.empty?

        group = identity_group.call(instance)
        if group && group[:count] > 1 && group[:first].occurrence_key.to_s != occurrence_key
          next ''
        end

        instance.get_attribute(dict, key).to_s
      end
      used = all_occurrences.map(&stored_reference)
      used.concat(occurrence_refs.values.map(&:to_s))
      used.concat(revision_reference_ids(model))
      next_num = used.map { |value| value[/\d+/].to_i }.max.to_i + 1

      # A copied cabinet can carry the original cabinet's stored reference.
      # Resolve collisions across the model before applying the export scope.
      seen = {}
      duplicate_refs = {}
      reserved = used.each_with_object({}) { |ref, result| result[ref] = true }
      first_available = 1
      all_occurrences.each do |instance|
        ref = stored_reference.call(instance)
        if ref.empty?
          first_available += 1 while reserved[format('C%03d', first_available)]
          allocated = format('C%03d', first_available)
          duplicate_refs[instance.occurrence_key] = allocated
          reserved[allocated] = true
          next_num = [next_num, first_available + 1].max
        elsif seen[ref]
          reserved[format('C%03d', next_num)] = true
          duplicate_refs[instance.occurrence_key] = format('C%03d', next_num)
          next_num += 1
        end
        seen[ref] = true
      end
      missing = []
      occurrence_updates = {}
      assigned = {}
      runs.each do |run|
        run[:items].sort_by { |r| r[:s] }.each do |r|
          instance = r[:inst]
          group = identity_group.call(instance)
          repeated = group && group[:count] > 1
          occurrence_key = instance.occurrence_key.to_s
          stored_ref = stored_reference.call(instance)
          ref = duplicate_refs.fetch(occurrence_key, stored_ref)
          if ref.empty? || assigned[ref]
            ref = format('C%03d', next_num)
            next_num += 1
          end
          if ref != stored_ref
            if repeated || occurrence_refs.key?(occurrence_key)
              occurrence_updates[occurrence_key] = ref
            else
              missing << [instance, ref]
            end
          end
          assigned[ref] = true
          r[:num] = ref
        end
      end
      return unless persist
      return if missing.empty? && occurrence_updates.empty?
      model.start_operation('Assign Cabinet References', true)
      operation_open = true
      missing.each { |inst, ref| inst.set_attribute(dict, key, ref) }
      unless occurrence_updates.empty?
        occurrence_refs.merge!(occurrence_updates)
        model.set_attribute(PROJECT_DICT, 'occurrence_refs', JSON.generate(occurrence_refs))
      end
      model.commit_operation
      operation_open = false
    rescue StandardError => e
      KitchenCrafter.log_error('exporter.rb:3168', e)
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('exporter.rb:3170')
      end
      # A revision baseline is meaningful only when its references were
      # persisted. Do not silently snapshot the read-only fallback numbering
      # after an explicit persistence failure; that would mislabel later
      # changed/removed cabinets. Ordinary exports may still derive ephemeral
      # references because they do not write model state.
      raise if persist
      # A read-only model still exports; derive deterministic session references.
      runs.each_with_index do |run, ri|
        run[:items].sort_by { |r| r[:s] }.each_with_index { |r, ii| r[:num] ||= format('C%02d%02d', ri + 1, ii + 1) }
      end
      puts "[Kitchen Crafter] stable reference assignment skipped: #{e.message}"
    end

    # Context is deliberately opt-in and includes clearly named objects at any
    # nesting depth, plus large vertical loose faces as automatically detected
    # wall planes.
    def collect_drawing_context(model, visible_only = false)
      patterns = {
        'opening' => /opening|rough opening|r\.o\./i,
        'window' => /window/i, 'door' => /door/i,
        'wall' => /wall/i, 'room' => /room|space|zone/i,
        'floor' => /floor|slab/i, 'ceiling' => /ceiling|soffit/i,
        'column' => /column|pillar/i, 'beam' => /beam|lintel/i,
        'appliance' => /appliance|fridge|oven|dishwasher|cooktop|hood/i,
        'plumbing' => /plumb|sink|tap|water|drain/i,
        'electrical' => /electrical|socket|outlet|switch|power/i,
        'gas' => /gas|lpg/i, 'ventilation' => /vent|duct|extract/i,
        'heating' => /radiator|heating|heat pump/i, 'data' => /data|ethernet|network/i,
        'lighting' => /light|led|luminaire/i,
        'installation' => /installation|fixing|blocking|noggin|anchor/i,
        'datum' => /datum|setting.?out|benchmark/i,
        'service' => /service|connection|supply/i
      }
      rows = []
      collect_context_entities(model.entities, Geom::Transformation.new, rows, patterns, [], true, visible_only) # rubocop:disable SketchupSuggestions/ModelEntities -- drawings traverse the whole model in world coordinates
      rows
    rescue StandardError => e
      puts "[Kitchen Crafter] drawing context skipped: #{e.message}"
      []
    end

    def collect_context_entities(entities, parent_transform, rows, patterns, stack, automatic_faces = true, visible_only = false)
      entities.each do |entity|
        next if visible_only && entity.respond_to?(:visible?) && !entity.visible?
        next if visible_only && entity.respond_to?(:layer) && entity.layer && !entity.layer.visible?
        next if ours?(entity)
        if entity.is_a?(Sketchup::Face)
          next unless automatic_faces
          normal = entity.normal.transform(parent_transform)
          area = (entity.area(parent_transform) rescue KitchenCrafter.swallow('exporter.rb:3172', entity.area)) * IN2MM * IN2MM
          next unless normal.z.abs < 0.2 && area > 1_000_000

          bb = Geom::BoundingBox.new
          entity.vertices.each { |vertex| bb.add(parent_transform * vertex.position) }
          footprint = entity.vertices.map do |vertex|
            point = parent_transform * vertex.position
            [point.x.to_f * IN2MM, point.y.to_f * IN2MM]
          end.uniq
          rows << context_bounds_row('wall', 'Detected wall plane', bb, true, footprint)
          next
        end
        next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

        transform = parent_transform * entity.transformation
        definition = entity.respond_to?(:definition) ? entity.definition : nil
        child_entities = if definition && definition.respond_to?(:entities)
                           definition.entities
                         elsif entity.respond_to?(:entities)
                           entity.entities
                         end
        next unless child_entities

        name = [entity.name,
                (definition.name if definition && definition.respond_to?(:name))]
               .map(&:to_s).reject(&:empty?).join(' ')
        kind = patterns.find { |_key, regex| name =~ regex }
        if !kind && entity.is_a?(Sketchup::ComponentInstance) &&
           definition && definition.respond_to?(:behavior) &&
           (definition.behavior.cuts_opening? rescue KitchenCrafter.swallow('exporter.rb:3189', false))
          local = definition.bounds
          detected = local.height > local.width * 1.45 ? 'door' : 'window'
          kind = [detected, nil]
          name = "Detected #{detected} opening"
        end
        if kind
          bb = Geom::BoundingBox.new
          source = if definition && definition.respond_to?(:bounds)
                     definition.bounds
                   elsif entity.respond_to?(:bounds)
                     entity.bounds
                   end
          next unless source
          8.times { |index| bb.add(transform * source.corner(index)) }
          footprint = [0, 1, 3, 2].map do |index|
            point = transform * source.corner(index)
            [point.x.to_f * IN2MM, point.y.to_f * IN2MM]
          end
          rows << context_bounds_row(kind[0], name, bb, false, footprint, context_entity_metadata(entity))
        end

        definition_id = definition ? definition.object_id : entity.object_id
        next if stack.include?(definition_id)
        collect_context_entities(child_entities, transform, rows, patterns,
                                 stack + [definition_id], automatic_faces && !kind, visible_only)
      end
    end

    def context_entity_metadata(entity)
      metadata = {}
      sources = [entity]
      sources << entity.definition if entity.respond_to?(:definition)
      sources.each do |source|
        dictionaries = source.attribute_dictionaries rescue KitchenCrafter.swallow('exporter.rb:3218')
        next unless dictionaries
        dictionaries.each do |dictionary|
          dictionary.each_pair do |key, value|
            next unless value.is_a?(String) || value.is_a?(Numeric) || value == true || value == false
            next if value.to_s.length > 120 || metadata.size >= 16
            metadata[key.to_s] ||= value
          end
        end
      end
      layer = entity.layer.name.to_s rescue KitchenCrafter.swallow('exporter.rb:3582', '')
      metadata['tag'] = layer unless layer.empty? || layer == 'Layer0' || layer == 'Untagged'
      metadata
    rescue StandardError => e
      KitchenCrafter.log_error('context_entity_metadata', e)
      {}
    end

    def context_bounds_row(kind, name, bb, automatic, footprint = nil, metadata = nil)
      row = { 'kind'=>kind, 'name'=>name, 'minx'=>bb.min.x*IN2MM, 'miny'=>bb.min.y*IN2MM,
              'maxx'=>bb.max.x*IN2MM, 'maxy'=>bb.max.y*IN2MM,
              'minz'=>bb.min.z*IN2MM, 'maxz'=>bb.max.z*IN2MM }
      row['automatic'] = true if automatic
      row['foot'] = footprint if footprint && footprint.size >= 2
      row['metadata'] = metadata if metadata && !metadata.empty?
      row
    end

    PROJECT_DICT = 'KitchenCrafterExport'.freeze
    # Pre-rename name of the same dictionary, still present in saved models.
    LEGACY_PROJECT_DICT = 'KitchenCabinetStudioExport'.freeze

    def save_project_settings(options_json)
      operation_open = false
      opts = parse_export_options(options_json)
      clean = opts.reject { |k, _v| k.to_s.start_with?('_') }
      # Never persist a filesystem path from a SketchUp model. The chooser's
      # approval is session-scoped; users can reselect the logo when reopening.
      clean['brand_logo'] = ''
      model = active_model_or_raise('saving export settings')
      model.start_operation('Save 2D Export Settings', true)
      operation_open = true
      model.set_attribute(PROJECT_DICT, 'settings', JSON.generate(clean))
      model.commit_operation
      operation_open = false
    rescue StandardError
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('exporter.rb:3256')
      end
      raise
    end

    def load_project_settings
      model = active_model_or_raise('loading export settings')
      raw = model.get_attribute(PROJECT_DICT, 'settings').to_s
      return nil if raw.empty?

      settings = JSON.parse(raw)
      settings['brand_logo'] = '' if settings.is_a?(Hash)
      settings
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:3263')
      nil
    end

    def cabinet_revision_signature(record)
      spec = record[:spec] || {}
      # The Builder stamp is the build contract. A hand-maintained allowlist
      # repeatedly missed real geometry inputs (sink/appliance models, panel and
      # front thicknesses, service voids, and whole Auto/freeform recipes), so a
      # revision baseline now fingerprints the complete canonicalized stamp.
      signature = { 'settings' => canonical_revision_value(spec) }
      # Placement changes alter plans/elevations even when cabinet construction
      # is unchanged, so include the composed transform at stable precision.
      signature['transformation'] = record[:inst].transformation.to_a.map { |value| value.to_f.round(6) }
      instance = record[:inst]
      if instance.respond_to?(:definition) && instance.definition.respond_to?(:entities)
        signature['parts'] = Digest::SHA256.hexdigest(JSON.generate(canonical_revision_value(harvest_parts(instance))))
        signature['definition_revision'] = instance.definition.guid if instance.definition.respond_to?(:guid)
        signature['material'] = material_name(instance.material) if instance.respond_to?(:material)
      end
      JSON.generate(signature)
    end

    def canonical_revision_value(value)
      case value
      when Hash
        value.keys.sort_by { |key| key.to_s }.each_with_object({}) do |key, result|
          result[key.to_s] = canonical_revision_value(value[key])
        end
      when Array
        value.map { |entry| canonical_revision_value(entry) }
      when Numeric
        value.to_f.round(6)
      when String, TrueClass, FalseClass, NilClass
        value
      else
        value.respond_to?(:to_a) ? canonical_revision_value(value.to_a) : value.to_s
      end
    end

    def save_revision_snapshot(records)
      operation_open = false
      snapshot = {}
      records.each { |r| snapshot[r[:num].to_s] = cabinet_revision_signature(r) }
      model = active_model_or_raise('saving a revision baseline')
      model.start_operation('Save 2D Revision Baseline', true)
      operation_open = true
      model.set_attribute(PROJECT_DICT, 'revision_snapshot', JSON.generate(snapshot))
      model.commit_operation
      operation_open = false
    rescue StandardError
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('exporter.rb:3305')
      end
      raise
    end

    def revision_changed_refs(records)
      model = active_model_or_raise('reading the revision baseline')
      raw = model.get_attribute(PROJECT_DICT, 'revision_snapshot').to_s
      return [] if raw.empty?
      old = JSON.parse(raw)
      records.select { |r| old[r[:num].to_s] != cabinet_revision_signature(r) }.map { |r| r[:num].to_s }
    rescue StandardError => e
      KitchenCrafter.log_error('revision_changed_refs', e)
      []
    end

    def revision_reference_ids(model)
      raw = model.get_attribute(PROJECT_DICT, 'revision_snapshot').to_s
      raw.empty? ? [] : JSON.parse(raw).keys
    rescue StandardError => error
      KitchenCrafter.log_error('reading revision references', error)
      []
    end

    def revision_removed_refs(model)
      previous = revision_reference_ids(model)
      return [] if previous.empty?

      records = collect_cabinets(model, 'all').map { |instance| { inst: instance, s: 0.0 } }
      assign_stable_references(records, [{ items: records }])
      previous - records.map { |record| record[:num] }
    end

    def export_history
      model = active_model_or_raise('reading export history')
      raw = model.get_attribute(PROJECT_DICT, 'history').to_s
      raw.empty? ? [] : JSON.parse(raw)
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:3330')
      []
    end

    def record_export(format, path, opts, pages)
      operation_open = false
      rows = export_history
      rows << { 'date'=>Time.now.strftime('%Y-%m-%d %H:%M'), 'format'=>format, 'path'=>path.to_s,
                'revision'=>opts['revision'].to_s, 'status'=>opts['issue_status'].to_s,
                'designer'=>opts['designer'].to_s, 'pages'=>pages.to_i }
      model = active_model_or_raise('recording export history')
      model.start_operation('Record 2D Export History', true)
      operation_open = true
      model.set_attribute(PROJECT_DICT, 'history', JSON.generate(rows.last(50)))
      model.commit_operation
      operation_open = false
    rescue StandardError => e
      if operation_open && model
        model.abort_operation rescue KitchenCrafter.swallow('exporter.rb:3344')
      end
      puts "[Kitchen Crafter] export history was not recorded: #{e.message}"
    end

    def dialog_notice(message)
      @export_dialog.execute_script("window.KCSExport && KCSExport.notice(#{message.to_json});") if @export_dialog
    end

    def capture_design_images(cabinets, opts)
      return [[], ['No cabinets were available for the design overview images.']] if cabinets.empty?
      model = Sketchup.active_model
      view = model && model.active_view
      unless model && view
        return [[], ['No active SketchUp model/view was available for design overview images.']]
      end
      selection = model.selection
      saved_selection = selection.to_a
      original_camera=view.camera;original_scene=model.pages.selected_page
      page_options,saved_transition=suspend_scene_transitions(model)
      warnings=[]
      if opts['image_resolution'].to_s == 'auto'
        paper_mm = paper_geometry(opts)[0]
        dpi = [[opts['print_dpi'].to_i, 96].max, 600].min
        requested_resolution = (paper_mm.to_f / 25.4 * dpi).round
        resolution = requested_resolution
      else
        resolution = opts['image_resolution'].to_i
      end
      resolution=[[resolution,800].max,8000].min
      if requested_resolution && requested_resolution > resolution
        effective_dpi = (resolution * 25.4 / paper_mm.to_f).round
        warnings << "Requested #{dpi} dpi overview exceeded the safe 8000 px capture limit; images use approximately #{effective_dpi} dpi."
      end
      height=(resolution*0.66).round
      quality = [[opts['image_quality'].to_f, 0.80].max, 1.0].min
      image_format = opts['image_format'].to_s == 'png' ? 'png' : 'jpeg'
      render_keys=%w[Texture EdgeDisplayMode FaceColorMode BackgroundColor DrawGround DrawHorizon DrawSky DisplayDims DisplayText DisplaySectionPlanes DisplaySketchAxes DisplayShadows]
      render_options=model.rendering_options;saved_render={};render_keys.each{|key|saved_render[key]=render_options[key] rescue KitchenCrafter.swallow('exporter.rb:3375')}
      shadow_info=model.shadow_info;saved_shadow=shadow_info['DisplayShadows'] rescue KitchenCrafter.swallow('exporter.rb:3376')
      images=[];selection.clear if opts['image_clean']
      apply_image_rendering_options(render_options,opts,shadow_info)
      source=opts['image_source'].to_s
      if source=='scenes'
        requested=opts['image_scenes'].to_s.split(/[,;]/).map{|n|n.strip.downcase}.reject(&:empty?)
        scenes=model.pages.to_a.select{|scene|requested.empty?||requested.include?(scene.name.to_s.downcase)}
        warnings << 'No SketchUp scenes matched the requested image scene names.' if scenes.empty?
        warnings << "Only the first 8 SketchUp scenes were included in the image overview." if scenes.size>8
        scenes.first(8).each_with_index do |scene,index|
          model.pages.selected_page=scene;view.refresh
          apply_image_rendering_options(render_options,opts,shadow_info)
          image=capture_view_image(view,scene.name.to_s.empty? ? "Scene #{index+1}" : scene.name,resolution,height,index,quality,image_format)
          images << image if image
        end
      elsif source=='current'
        image=capture_view_image(view,'Current design view',resolution,height,0,quality,image_format);images << image if image
      else
        if opts['camera_behavior'].to_s == 'preserve'
          image=capture_view_image(view,'Manual camera view',resolution,height,0,quality,image_format);images << image if image
        else
          bounds=kitchen_bounds(cabinets);center=bounds.center;distance=[bounds.diagonal,100.0].max
          perspective = opts['camera_behavior'].to_s != 'auto_orthographic'
          automatic_kitchen_views(cabinets,center,distance).each_with_index do |(title,eye),index|
            camera=Sketchup::Camera.new(eye,center,Geom::Vector3d.new(0,0,1),perspective);camera.fov=35.0 if perspective && camera.respond_to?(:fov=)
            view.camera=camera
            begin view.zoom(bounds); rescue StandardError; KitchenCrafter.report_rescue('exporter.rb:3793'); view.zoom_extents; end
            view.refresh
            image=capture_view_image(view,title,resolution,height,index,quality,image_format);images << image if image
          end
        end
      end
      warnings << 'Kitchen images could not be captured; the technical drawing pages will still export.' if images.empty?
      [images,warnings]
    rescue StandardError => e
      # The warning reaches the user; the backtrace only reaches the console,
      # and this is the one place that explains a whole export losing its images.
      KitchenCrafter.log_error('capture_design_images', e)
      [[],["Kitchen image capture failed: #{e.message}"]]
    ensure
      begin model.pages.selected_page=original_scene if model; rescue StandardError; KitchenCrafter.report_rescue('exporter.rb:3807'); end
      begin view.camera=original_camera if view && original_camera; rescue StandardError; KitchenCrafter.report_rescue('exporter.rb:3808'); end
      begin saved_render.each{|key,value|render_options[key]=value unless value.nil?}; rescue StandardError; KitchenCrafter.report_rescue('exporter.rb:3809'); end
      begin shadow_info['DisplayShadows']=saved_shadow unless saved_shadow.nil?; rescue StandardError; KitchenCrafter.report_rescue('exporter.rb:3810'); end
      begin restore_scene_transitions(page_options,saved_transition); rescue StandardError; KitchenCrafter.report_rescue('exporter.rb:3811'); end
      begin selection.clear; saved_selection.each{|entity|selection.add(entity) if entity.valid?}; rescue StandardError; KitchenCrafter.report_rescue('exporter.rb:3812'); end
      begin view.refresh if view; rescue StandardError; KitchenCrafter.report_rescue('exporter.rb:3813'); end
    end

    def suspend_scene_transitions(model)
      options = model.options['PageOptions']
      saved = options['ShowTransition']
      options['ShowTransition'] = false
      [options, saved]
    rescue StandardError => e
      KitchenCrafter.log_error('suspend_scene_transitions', e)
      [nil, nil]
    end

    def restore_scene_transitions(options, saved)
      options['ShowTransition'] = saved unless options.nil? || saved.nil?
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:3437')
      nil
    end

    def automatic_kitchen_views(cabinets,center,distance)
      lateral = dominant_kitchen_axis(cabinets)
      perpendicular = [-lateral[1], lateral[0]]
      front = representative_kitchen_front(cabinets, lateral, perpendicular)
      make=lambda do |front_amount,lateral_amount,z_amount|
        Geom::Point3d.new(center.x+(front[0]*front_amount+lateral[0]*lateral_amount)*distance,
                          center.y+(front[1]*front_amount+lateral[1]*lateral_amount)*distance,center.z+z_amount*distance)
      end
      [['Front-left perspective',make.call(1.35,-0.78,0.78)],['Front-right perspective',make.call(1.35,0.78,0.78)],
       ['Top perspective',make.call(0.72,0.18,1.62)],['Eye-level overview',make.call(1.78,0.0,0.38)]]
    rescue StandardError => e
      # Silent until now: the user just got subtly different camera angles with
      # no indication the computed ones failed.
      KitchenCrafter.log_error('automatic_kitchen_views', e)
      [['Front-left perspective',Geom::Point3d.new(center.x+distance,center.y-distance,center.z+distance*0.8)],
       ['Front-right perspective',Geom::Point3d.new(center.x-distance,center.y-distance,center.z+distance*0.8)],
       ['Top perspective',Geom::Point3d.new(center.x,center.y-distance*0.7,center.z+distance*1.6)],
       ['Eye-level overview',Geom::Point3d.new(center.x,center.y-distance*1.8,center.z+distance*0.4)]]
    end

    # Use the longest measured cabinet footprint axis as the camera's lateral
    # direction. The first cabinet is not a stable representative for L/U/G
    # layouts: it may belong to a short return whose local axes face a different
    # way from the dominant run.
    def dominant_kitchen_axis(cabinets)
      points = cabinets.flat_map do |cabinet|
        bounds = cabinet.bounds
        8.times.map do |index|
          point = bounds.corner(index)
          [point.x.to_f, point.y.to_f]
        end
      end
      candidates = cabinets.map do |cabinet|
        axis = cabinet.transformation.xaxis
        normalize_xy_axis([axis.x.to_f, axis.y.to_f])
      end.compact
      candidates.concat([[1.0, 0.0], [0.0, 1.0]])
      candidates = candidates.each_with_object([]) do |axis, unique|
        next if unique.any? { |other| dot_xy(axis, other).abs > 0.999 }

        unique << axis
      end
      return [1.0, 0.0] if points.empty?

      candidates.max_by do |axis|
        projections = points.map { |point| dot_xy(point, axis) }
        projections.max - projections.min
      end || [1.0, 0.0]
    rescue StandardError => e
      KitchenCrafter.log_error('dominant_kitchen_axis', e)
      [1.0, 0.0]
    end

    def representative_kitchen_front(cabinets, lateral, perpendicular)
      representative = cabinets.max_by do |cabinet|
        axis = cabinet.transformation.xaxis
        candidate = normalize_xy_axis([axis.x.to_f, axis.y.to_f])
        candidate ? dot_xy(candidate, lateral).abs : 0.0
      end
      transform = representative && representative.transformation
      axis = transform && transform.yaxis
      source = axis && normalize_xy_axis([-axis.x.to_f, -axis.y.to_f])
      return perpendicular unless source

      dot_xy(source, perpendicular) < 0 ? perpendicular.map { |value| -value } : perpendicular
    rescue StandardError => e
      KitchenCrafter.log_error('representative_kitchen_front', e)
      perpendicular
    end

    def normalize_xy_axis(axis)
      length = Math.hypot(axis[0].to_f, axis[1].to_f)
      return nil if length < 0.01

      [axis[0].to_f / length, axis[1].to_f / length]
    end

    def dot_xy(first, second)
      first[0].to_f * second[0].to_f + first[1].to_f * second[1].to_f
    end

    def kitchen_bounds(cabinets)
      bounds=Geom::BoundingBox.new
      cabinets.each{|instance|8.times{|index|bounds.add(instance.bounds.corner(index))}}
      bounds
    end

    def apply_image_rendering_options(render_options,opts,shadow_info = nil)
      style=opts['image_style'].to_s
      unless style=='current'
        (render_options['Texture'] = style == 'textured') rescue KitchenCrafter.swallow('exporter.rb:3471')
        (render_options['EdgeDisplayMode'] = style == 'monochrome' ? 0 : 1) rescue KitchenCrafter.swallow('exporter.rb:3472')
        (render_options['FaceColorMode'] = style == 'monochrome' ? 0 : 1) rescue KitchenCrafter.swallow('exporter.rb:3473')
      end
      if opts['image_clean']
        %w[DisplayDims DisplayText DisplaySectionPlanes DisplaySketchAxes].each{|key|render_options[key]=false rescue KitchenCrafter.swallow('exporter.rb:3476')}
      end
      shadows = export_boolean(opts['image_shadows'], true)
      (render_options['DisplayShadows'] = shadows) rescue KitchenCrafter.swallow('exporter.rb:3478')
      (shadow_info['DisplayShadows'] = shadows) rescue KitchenCrafter.swallow('exporter.rb:3479') if shadow_info
      background=opts['image_background'].to_s
      if background!='model'
        color=background=='brand' ? safe_color(opts['brand_color']) : '#ffffff'
        (render_options['BackgroundColor'] = Sketchup::Color.new(color[1, 2].to_i(16), color[3, 2].to_i(16), color[5, 2].to_i(16))) rescue KitchenCrafter.swallow('exporter.rb:3483')
        %w[DrawGround DrawHorizon DrawSky].each{|key|render_options[key]=false rescue KitchenCrafter.swallow('exporter.rb:3484')}
      end
    end

    # SketchUp 2017 uses the positional View#write_image signature. Keep the
    # options-hash form as a fallback for hosts that only expose the newer API.
    def write_view_image(view, filename, width, height, antialias, transparent,
                         compression = nil)
      begin
        return view.write_image(filename, width, height, antialias, transparent)
      rescue ArgumentError, TypeError
        KitchenCrafter.report_rescue('exporter.rb:3947')
        options = {
          :filename => filename, :width => width, :height => height,
          :antialias => antialias, :transparent => transparent
        }
        options[:compression] = compression unless compression.nil?
        view.write_image(options)
      end
    end

    def capture_view_image(view,title,width,height,index,quality = 0.94,format = 'jpeg')
      safe=title.to_s.gsub(/[^\w-]+/,'_').sub(/^_+|_+$/,'');safe="view_#{index+1}" if safe.empty?
      extension = format.to_s == 'png' ? 'png' : 'jpg'
      path=File.join(Sketchup.temp_dir,"kcs_design_#{index+1}_#{safe}.#{extension}")
      begin
        ok = nil
        write_error = nil
        begin
          ok = write_view_image(
            view, path, width, height, true, false,
            extension == 'png' ? nil : quality
          )
        rescue StandardError => e
          KitchenCrafter.report_rescue('exporter.rb:3969')
          write_error = e
        end
        bytes = File.file?(path) ? File.size(path) : 0
        KitchenCrafter.log_debug("[Kitchen Crafter] image capture title=#{title.inspect} resolution=#{width}x#{height} format=#{extension} ok=#{write_error ? 'error' : ok.inspect} bytes=#{bytes}")
        if write_error
          puts "[Kitchen Crafter] image capture skipped #{title}: #{write_error.message}"
          return nil
        end
        return nil unless ok && bytes > 500

        raw = File.binread(path)
        {title:title.to_s,data:Base64.strict_encode64(raw),data_base64:true,
         pixel_width:width,pixel_height:height,format:extension == 'png' ? 'png' : 'jpeg'}
      rescue StandardError => e
        puts "[Kitchen Crafter] image capture skipped #{title}: #{e.message}"
        nil
      ensure
        begin
          File.delete(path) if File.file?(path)
        rescue StandardError => e
          KitchenCrafter.log_error('capture_view_image cleanup', e)
        end
      end
    end

    # ASCII R12 DXF in real model millimetres. Plan and elevations are separated
    # into named layers so CAD users can restyle or CNC-prep without page scaling.
    def cnc_features_for(record)
      features = []
      spec = record[:spec] || {}
      metadata_array(spec['cnc_features'] || spec['drilling_features'] || spec['machining']).each do |row|
        next unless row.is_a?(Hash)
        x = row['x'] || row[:x] || row['x_mm'] || row[:x_mm]
        z = row['z'] || row[:z] || row['z_mm'] || row[:z_mm] || row['y'] || row[:y]
        next if x.nil? || z.nil?
        type = (row['type'] || row[:type] || row['feature'] || row[:feature]).to_s.downcase
        layer = (row['layer'] || row[:layer]).to_s
        layer = case type
                when /hinge.*cup/ then 'CNC_HINGE_CUP'
                when /hinge.*plate/ then 'CNC_HINGE_PLATE'
                when /handle|pull|knob/ then 'CNC_HANDLE'
                when /system|shelf|32/ then 'CNC_SYSTEM32'
                else 'CNC_DRILL'
                end if layer.empty?
        diameter = (row['diameter'] || row[:diameter] || row['diameter_mm'] || row[:diameter_mm] || 5).to_f
        features << { x: x.to_f, z: z.to_f, diameter: diameter, layer: layer.upcase,
                      label: (row['label'] || row[:label] || type).to_s, source: 'metadata' }
      end
      begin
        walk_cnc_geometry(record[:inst].definition.entities, Geom::Transformation.new, features, [])
      rescue StandardError => geometry_error
        puts "[Kitchen Crafter] CNC geometry scan skipped: #{geometry_error.message}"
      end
      seen = {}
      features.select do |feature|
        key = [feature[:layer], feature[:x].to_f.round(2), feature[:z].to_f.round(2), feature[:diameter].to_f.round(2)]
        next false if seen[key]
        seen[key] = true
      end
    rescue StandardError => e
      puts "[Kitchen Crafter] CNC feature harvest failed: #{e.message}"
      []
    end

    def transformed_local_bounds(bounds, transform)
      points = (0..7).map { |index| bounds.corner(index).transform(transform) }
      xs = points.map { |point| point.x.to_f * IN2MM }
      ys = points.map { |point| point.y.to_f * IN2MM }
      zs = points.map { |point| point.z.to_f * IN2MM }
      { minx: xs.min, maxx: xs.max, miny: ys.min, maxy: ys.max, minz: zs.min, maxz: zs.max }
    end

    def walk_cnc_geometry(entities, parent_transform, features, path)
      entities.each do |entity|
        next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

        name = entity.name.to_s.strip
        next_path = name.empty? ? path : path + [name]
        transform = parent_transform * entity.transformation
        bounds = transformed_local_bounds(entity.definition.bounds, transform)
        cx = (bounds[:minx] + bounds[:maxx]) / 2.0
        cz = (bounds[:minz] + bounds[:maxz]) / 2.0
        case name.downcase
        when 'hinge'
          diameter = (part_attribute_value(entity, 'cup_diameter_mm') ||
                      part_attribute_value(entity, 'cup_diameter') || 35.0).to_f
          hand = part_attribute_value(entity, 'hinge_hand').to_s
          if %w[left right].include?(hand)
            sign = hand == 'right' ? -1 : 1
            inset = part_attribute_value(entity, 'cup_inset_mm') || Builder::HINGE_CUP_INSET
            plane = part_attribute_value(entity, 'cup_plane_mm') || Builder::FRONT_T
            point = transform * Geom::Point3d.new(sign * inset.to_f / IN2MM, plane.to_f / IN2MM, 0)
            cx, cz = point.x.to_f * IN2MM, point.z.to_f * IN2MM
          end
          features << { x: cx, z: cz, diameter: diameter, layer: 'CNC_HINGE_CUP',
                        label: next_path.join(' › '), source: 'geometry' }
          next
        when 'hinge plate'
          spacing = (part_attribute_value(entity, 'plate_hole_spacing') || 27.0).to_f
          diameter = (part_attribute_value(entity, 'plate_hole_diameter') || 5.0).to_f
          [cz - spacing / 2.0, cz + spacing / 2.0].each do |hole_z|
            features << { x: cx, z: hole_z, diameter: diameter, layer: 'CNC_HINGE_PLATE',
                          label: next_path.join(' › '), source: 'geometry' }
          end
          next
        when 'handle', 'knob'
          style = part_attribute_value(entity, 'handle_style').to_s
          next if %w[none integrated edge recessed_pull].include?(style)
          orientation = part_attribute_value(entity, 'handle_orientation').to_s
          cc = (part_attribute_value(entity, 'handle_cc') || part_attribute_value(entity, 'handle_size')).to_f
          diameter = (part_attribute_value(entity, 'fixing_diameter') || 5.0).to_f
          if style == 'leather_tab'
            length = part_attribute_value(entity, 'handle_overall_length')
            length = [[cc * 0.55, 48.0].max, 120.0].min unless length.to_f > 0
            cc = length.to_f * 0.6
          end
          single = %w[knob ring_pull t_bar].include?(style) || cc <= 0.5
          offsets = single ? [0.0] : [-cc / 2.0, cc / 2.0]
          offsets.each do |offset|
            x, z = orientation == 'horizontal' ? [offset, 0] : [0, offset]
            point = transform * Geom::Point3d.new(x / IN2MM, 0, z / IN2MM)
            features << { x: point.x.to_f * IN2MM, z: point.z.to_f * IN2MM,
                          diameter: diameter, layer: 'CNC_HANDLE',
                          label: next_path.join(' › '), source: 'geometry' }
          end
          next
        when 'system holes'
          pitch = (part_attribute_value(entity, 'system_hole_pitch') || 32.0).to_f
          diameter = (part_attribute_value(entity, 'system_hole_diameter') || 5.0).to_f
          cylinders = sub_entities(entity).select { |child| child.is_a?(Sketchup::Group) || child.is_a?(Sketchup::ComponentInstance) }
          if cylinders.empty?
            first_z = bounds[:minz] + diameter / 2.0
            last_z = bounds[:maxz] - diameter / 2.0
            columns = [bounds[:minx] + 1.0, bounds[:maxx] - 1.0].uniq
            columns.each do |column_x|
              index = 0
              while first_z + index * pitch <= last_z + 0.5 && index < 200
                features << { x: column_x, z: first_z + index * pitch, diameter: diameter,
                              layer: 'CNC_SYSTEM32', label: 'System 32 row', source: 'inferred geometry' }
                index += 1
              end
            end
          else
            cylinders.each do |cylinder|
              cylinder_bounds = transformed_local_bounds(cylinder.definition.bounds, transform * cylinder.transformation)
              features << { x: (cylinder_bounds[:minx] + cylinder_bounds[:maxx]) / 2.0,
                            z: (cylinder_bounds[:minz] + cylinder_bounds[:maxz]) / 2.0,
                            diameter: diameter, layer: 'CNC_SYSTEM32', label: 'System 32 row', source: 'geometry' }
            end
          end
          next
        end
        children = sub_entities(entity).select { |child| child.is_a?(Sketchup::Group) || child.is_a?(Sketchup::ComponentInstance) }
        walk_cnc_geometry(children, transform, features, next_path) unless children.empty?
      end
    end

    def dxf_cnc_features(out, record, x, y)
      features = cnc_features_for(record)
      return if features.empty?

      dxf_line(out, x, y, x + 120.0, y, 'CNC_DATUM')
      dxf_line(out, x, y, x, y + 120.0, 'CNC_DATUM')
      dxf_text(out, x + 8.0, y + 135.0, 18.0, "#{record[:num]} CNC DATUM 0,0", 'CNC_ANNOTATION')
      features.each do |feature|
        fx = x + feature[:x].to_f; fz = y + feature[:z].to_f
        dxf_circle(out, fx, fz, [feature[:diameter].to_f / 2.0, 0.5].max, feature[:layer])
      end
      grouped = features.group_by { |feature| [feature[:layer], feature[:diameter].to_f.round(2)] }
      grouped.each_with_index do |((layer, diameter), rows), index|
        dxf_text(out, x + 145.0, y + 25.0 + index * 22.0, 16.0,
                 "#{layer}: #{rows.size} x DIA #{diameter} MM", 'CNC_ANNOTATION')
      end
    end

    def dxf_island_elevation(out, record, x, y, opts)
      spec = record[:spec] || {}
      recipe = island_recipe_hash(spec)
      return unless recipe

      body_height = recipe['body_height'].to_f
      plinth_height = recipe['plinth_h'].to_f
      cabinet_height = body_height + plinth_height
      top_thickness = record[:h].to_f - cabinet_height
      top_thickness = spec['countertop_thickness'].to_f if top_thickness <= 0
      top_thickness = Builder::CTOP_THICK.to_f if top_thickness <= 0
      body_y = y + plinth_height
      top_y = y + cabinet_height
      module_x = x + recipe['left_overhang'].to_f
      reveal = front_reveal_for(spec)
      handle = handle_visual_spec(spec, record[:inst], 'Island')
      convention = swing_for(spec, opts)

      dxf_line(out, module_x, body_y,
               module_x + recipe['modules'].inject(0.0) { |sum, item| sum + item['width'].to_f },
               body_y, 'BASE_DETAIL') if plinth_height > 0
      dxf_polyline(
        out,
        [[x, top_y], [x + record[:w].to_f, top_y],
         [x + record[:w].to_f, top_y + top_thickness], [x, top_y + top_thickness]],
        'WORKTOP_ELEVATION', true
      )

      recipe['modules'].each do |item|
        module_width = item['width'].to_f
        next if module_width <= 0

        front = item['front'].to_s == 'drawers' ? 'drawers' : 'door'
        module_spec = spec.merge(
          'front' => front,
          'drawers' => item['drawers'],
          'doors' => item['doors'],
          'hinge' => item['hinge']
        )
        dxf_line(out, module_x, y, module_x, top_y, 'ISLAND_MODULE')
        if front == 'drawers'
          count = [[item['drawers'].to_i, 1].max, 5].min
          drawer_height = body_height / count
          count.times do |index|
            dxf_front_panel(
              out, module_x + reveal, body_y + index * drawer_height + reveal,
              module_width - 2 * reveal, drawer_height - 2 * reveal,
              spec['style'], handle, 'drawer', item['hinge'], :top,
              frame_width_for(spec)
            )
          end
        else
          dxf_door_panels(
            out, module_x, body_y + reveal, module_width,
            body_height - 2 * reveal, module_spec, handle, :top
          )
          if convention != 'off'
            double = double_door?(item, module_width)
            if double
              dxf_door_swing(out, module_x, body_y, module_width / 2.0,
                             body_height, 'left', convention)
              dxf_door_swing(out, module_x + module_width / 2.0, body_y,
                             module_width / 2.0, body_height, 'right', convention)
            else
              hinge = item['hinge'].to_s == 'right' ? 'right' : 'left'
              dxf_door_swing(out, module_x, body_y, module_width,
                             body_height, hinge, convention)
            end
          end
        end
        module_x += module_width
      end
      dxf_line(out, module_x, y, module_x, top_y, 'ISLAND_MODULE')
    end

    def build_dxf(runs, records, opts)
      out = ["0", "SECTION", "2", "HEADER", "9", "$INSUNITS", "70", "4", "0", "ENDSEC",
             "0", "SECTION", "2", "TABLES", "0", "ENDSEC", "0", "SECTION", "2", "ENTITIES"]
      records.each do |r|
        layer = (r[:category] == 'Wall' || r[:zmin].to_f > 1000) ? 'UPPER' : 'CABINET'
        dxf_polyline(out, r[:foot], layer, true)
        if r[:category].to_s == 'Island'
          recipe = island_recipe_hash(r[:spec] || {})
          if recipe
            front_thickness = (r[:spec] || {})['front_thickness'].to_f
            front_thickness = Builder::FRONT_T.to_f if front_thickness <= 0
            cabinet_depth = recipe['cabinet_depth'].to_f + front_thickness
            front_overhang = recipe['front_overhang'].to_f
            left_overhang = recipe['left_overhang'].to_f
            span = recipe['modules'].inject(0.0) { |sum, item| sum + item['width'].to_f }
            cabinet = island_local_rectangle(
              r, left_overhang, front_overhang, span, cabinet_depth
            )
            dxf_polyline(out, cabinet, 'ISLAND_CABINETS', true) if cabinet
            seam = left_overhang
            recipe['modules'][0...-1].each do |item|
              seam += item['width'].to_f
              edge = island_local_line(
                r, seam, front_overhang, seam, front_overhang + cabinet_depth
              )
              dxf_line(out, edge[0][0], edge[0][1], edge[1][0], edge[1][1],
                       'ISLAND_MODULE') if edge
            end
          end
        end
        if r[:front].to_s == FREESTANDING_FRIDGE_836_FRONT
          freestanding_fridge_836_plan_segments(r).each do |edge|
            dxf_line(out, edge[0][0], edge[0][1], edge[1][0], edge[1][1],
                     'APPLIANCE_DETAIL')
          end
        end
        if r[:front].to_s == FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
          freestanding_fridge_top_freezer_700_plan_segments(r).each do |edge|
            dxf_line(out, edge[0][0], edge[0][1], edge[1][0], edge[1][1],
                     'APPLIANCE_DETAIL')
          end
        end
        if r[:front].to_s == FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT
          freestanding_fridge_bottom_freezer_595_plan_segments(r).each do |edge|
            dxf_line(out, edge[0][0], edge[0][1], edge[1][0], edge[1][1], 'APPLIANCE_DETAIL')
          end
        end
        if r[:front].to_s == FREESTANDING_COOKER_600_FRONT
          freestanding_cooker_600_plan_segments(r).each do |edge|
            dxf_line(out, edge[0][0], edge[0][1], edge[1][0], edge[1][1],
                     'APPLIANCE_DETAIL')
          end
        end
        if r[:front].to_s == FREESTANDING_WASHING_MACHINE_600_FRONT
          freestanding_washing_machine_600_plan_segments(r).each do |edge|
            dxf_line(out, edge[0][0], edge[0][1], edge[1][0], edge[1][1],
                     'APPLIANCE_DETAIL')
          end
          freestanding_washing_machine_600_clearance_segments(r).each do |edge|
            dxf_line(out, edge[0][0], edge[0][1], edge[1][0], edge[1][1],
                     'APPLIANCE_CLEARANCE')
          end
        end
        if r[:front].to_s == WALL_MOUNTED_HOOD_598_FRONT
          wall_mounted_hood_598_plan_segments(r).each do |edge|
            dxf_line(out, edge[0][0], edge[0][1], edge[1][0], edge[1][1],
                     'APPLIANCE_DETAIL')
          end
        end
        if worktop_record?(r)
          slabs = worktop_slabs(r)
          slabs = [{ perimeter: worktop_footprint(r), cutouts: [] }] if slabs.empty?
          slabs.each do |slab|
            dxf_polyline(out, slab[:perimeter], 'WORKTOP_PERIMETER', true)
            codes = worktop_edge_code_map(r, opts)
            slab[:perimeter].each_with_index do |edge_start, edge_index|
              edge_end = slab[:perimeter][(edge_index + 1) % slab[:perimeter].size]
              code = codes[worktop_edge_side(r, edge_start, edge_end)]
              next if code.to_s.empty?
              dxf_text(out, (edge_start[0] + edge_end[0]) / 2.0, (edge_start[1] + edge_end[1]) / 2.0,
                       18.0, code, 'WORKTOP_EDGE_CODES')
            end
            Array(slab[:cutouts]).each do |cutout|
              dxf_polyline(out, cutout, 'WORKTOP_CUTOUT', true)
              centroid = polygon_centroid_2d(cutout)
              formatter = lambda { |mm| "#{mm.to_f.round(1)} mm" }
              dxf_text(out, centroid[0], centroid[1], 18.0,
                       worktop_cutout_description(r, slab[:perimeter], cutout, formatter), 'WORKTOP_CUTOUT_DIMS')
            end
          end
        end
        dxf_text(out, r[:center][0], r[:center][1], 35, r[:num].to_s, 'TAGS')
        dxf_text(out, r[:center][0] + 90, r[:center][1] + 90, 25, "N#{r[:num].to_s[/\d+/]}", 'NOTE_TAGS') if opts['show_note_markers'] && cabinet_has_notes?(r[:spec] || {})
      end
      Array(opts['_context']).each do |c|
        pts = Array(c['foot'])
        pts = [[c['minx'],c['miny']],[c['maxx'],c['miny']],[c['maxx'],c['maxy']],[c['minx'],c['maxy']]] if pts.size < 2
        dxf_polyline(out, pts, "CONTEXT_#{c['kind'].to_s.upcase}", pts.size > 2)
        metadata = metadata_hash(c['metadata'])
        label = [c['name'], metadata['reference'], metadata['service_type']].reject { |value| value.to_s.empty? }.join(' | ')
        dxf_text(out, c['minx'], c['miny'], 22, label, 'CONTEXT_LABELS') unless label.empty?
      end
      plan_bottom = records.flat_map { |r| r[:foot].map { |p| p[1] } }.min.to_f
      highest = runs.flat_map { |run| elevation_items(run) }.map { |r| r[:zmin].to_f + r[:h].to_f }.max.to_f
      y_offset = plan_bottom - [3500.0, highest + 300.0].max
      x_offset = 0.0
      runs.each do |run|
        items = elevation_items(run)
        left = items.map { |r| r[:s] - r[:w] / 2.0 }.min
        next if items.empty?
        right = items.map { |r| r[:s] + r[:w] / 2.0 }.max
        items.each do |r|
          x = x_offset + r[:s] - r[:w] / 2.0 - left
          y = y_offset + r[:zmin].to_f
          dxf_polyline(out, [[x,y],[x+r[:w],y],[x+r[:w],y+r[:h]],[x,y+r[:h]]], 'ELEVATION', true)
          dxf_text(out, x + 20, y + r[:h] - 55, 35, r[:num].to_s, 'TAGS')
          spec = r[:spec] || {}; convention = swing_for(spec, opts)
          if r[:category].to_s == 'Accessories' && %w[countertop worktop open_shelf].include?(r[:front].to_s)
            dxf_cnc_features(out, r, x, y)
            next
          end
          if r[:category].to_s == 'Island'
            dxf_island_elevation(out, r, x, y, opts)
            dxf_cnc_features(out, r, x, y)
            next
          end
          if r[:front].to_s == FREESTANDING_FRIDGE_836_FRONT
            dxf_freestanding_fridge_836_elevation(out, x, y)
            next
          end
          if r[:front].to_s == FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
            dxf_freestanding_fridge_top_freezer_700_elevation(out, x, y)
            next
          end
          if r[:front].to_s == FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT
            dxf_freestanding_fridge_bottom_freezer_595_elevation(out, x, y)
            next
          end
          if r[:front].to_s == FREESTANDING_COOKER_600_FRONT
            dxf_freestanding_cooker_600_elevation(out, x, y)
            next
          end
          if r[:front].to_s == FREESTANDING_WASHING_MACHINE_600_FRONT
            dxf_freestanding_washing_machine_600_elevation(out, x, y)
            next
          end
          if r[:front].to_s == WALL_MOUNTED_HOOD_598_FRONT
            dxf_wall_mounted_hood_598_elevation(out, x, y)
            next
          end
          if r[:front].to_s == BUILT_IN_DISHWASHER_598_FRONT
            dxf_built_in_dishwasher_598_elevation(out, r, x, y)
            dxf_cnc_features(out, r, x, y)
            next
          end
          if r[:front].to_s == UNDER_COUNTER_FRIDGE_FRONT
            dxf_under_counter_fridge_elevation(out, r, x, y)
            dxf_cnc_features(out, r, x, y)
            next
          end
          if WASTE_SORTING_FRONTS.include?(r[:front].to_s)
            dxf_waste_sorting_elevation(out, r, x, y)
            dxf_cnc_features(out, r, x, y)
            next
          end
          legh = (r[:category] == 'Wall' || r[:category] == 'Accessories') ? 0.0 : plinth_height_for(spec)
          body_y = y + legh
          body_h = [r[:h].to_f - legh, 1.0].max
          dxf_line(out, x, body_y, x + r[:w], body_y, 'BASE_DETAIL') if legh > 0
          dxf_fitted_worktop(out, x, y + r[:h], r[:w], spec)
          handle = handle_visual_spec(spec, r[:inst], r[:category])
          grip = r[:category] == 'Wall' ? :bottom : (r[:category] == 'Tall' ? :mixed : :top)
          front = r[:front].to_s
          reveal = front_reveal_for(spec)
          if front == 'drawers'
            count = bounded_drawer_count(spec['drawers'], 3)
            bottom = body_y + reveal
            Builder.drawer_front_heights(body_h, count, spec['drawer_profile'], front, reveal).each do |height|
              dxf_front_panel(out, x + reveal, bottom, r[:w] - 2 * reveal, height,
                              spec['style'], handle, 'drawer', spec['hinge'], :top, frame_width_for(spec))
              bottom += height + reveal
            end
          elsif front == 'custom'
            rows = parse_rows(spec, front)
            total = Array(rows).reduce(0.0) { |sum, row| sum + (row['height'] || row[:height]).to_f }
            cursor = body_y + body_h
            Array(rows).each do |row|
              row_h = total > 0 ? body_h * (row['height'] || row[:height]).to_f / total : 0
              row_type = (row['type'] || row[:type]).to_s
              panel_y = cursor - row_h + reveal
              row_grip = if grip == :mixed
                           panel_y + row_h / 2.0 < body_y + body_h / 2.0 ? :top : :bottom
                         else
                           grip
                         end
              if %w[door drawer drawers].include?(row_type)
                if row_type == 'door'
                  dxf_door_panels(out, x, panel_y, r[:w], row_h - 2 * reveal, spec, handle, row_grip)
                else
                  dxf_front_panel(out, x + reveal, panel_y, r[:w] - 2 * reveal, row_h - 2 * reveal,
                                  spec['style'], handle, 'drawer', spec['hinge'], :top,
                                  frame_width_for(spec))
                end
              end
              cursor -= row_h
            end
          elsif !%w[open open_shelf none].include?(front) && spec['doors'] != 'open'
            dxf_door_panels(out, x, body_y + reveal, r[:w], body_h - 2 * reveal, spec, handle, grip)
          end
          if convention != 'off' && spec['doors'] != 'open' && SWING_FRONTS.include?(r[:front].to_s)
            double = double_door?(spec, r[:w])
            if double
              dxf_door_swing(out, x, body_y, r[:w] / 2.0, body_h, 'left', convention)
              dxf_door_swing(out, x + r[:w] / 2.0, body_y, r[:w] / 2.0, body_h, 'right', convention)
            else
              dxf_door_swing(out, x, body_y, r[:w], body_h, spec['hinge'].to_s == 'right' ? 'right' : 'left', convention)
            end
          end
          dxf_cnc_features(out, r, x, y)
        end
        x_offset += right - left + 500.0
      end
      out.concat(["0", "ENDSEC", "0", "EOF"])
      out.join("\n") + "\n"
    end

    # DXF is dimensioned model geometry. Its fitted slabs must keep the stamped
    # stock thickness instead of inheriting the symbolic SVG cap height.
    def dxf_fitted_worktop(out, x, bottom_y, width, spec)
      return unless export_boolean(spec['countertop'], false)

      thickness = countertop_thickness_for(spec)
      dxf_polyline(
        out,
        [[x, bottom_y], [x + width, bottom_y],
         [x + width, bottom_y + thickness], [x, bottom_y + thickness]],
        'WORKTOP_ELEVATION', true
      )
    end

    def dxf_polyline(out, points, layer, closed = true)
      out.concat(["0","POLYLINE","8",layer,"66","1","70",closed ? "1" : "0"])
      points.each { |x,y| out.concat(["0","VERTEX","8",layer,"10",x.to_f.round(3).to_s,"20",y.to_f.round(3).to_s,"30","0.0"]) }
      out.concat(["0","SEQEND","8",layer])
    end

    def dxf_text(out, x, y, height, value, layer)
      out.concat(["0","TEXT","8",layer,"10",x.to_f.round(3).to_s,"20",y.to_f.round(3).to_s,"30","0.0",
                  "40",height.to_f.to_s,"1",pdf_ascii(value)])
    end

    def dxf_door_swing(out, x, y, width, height, hinge, apex)
      hinge_x = hinge == 'right' ? x + width : x
      latch_x = hinge == 'right' ? x : x + width
      base_x = apex == 'hinge' ? latch_x : hinge_x
      apex_x = apex == 'hinge' ? hinge_x : latch_x
      mid_y = y + height / 2.0
      dxf_line(out, base_x, y, apex_x, mid_y, 'DOOR_SWING')
      dxf_line(out, base_x, y + height, apex_x, mid_y, 'DOOR_SWING')
    end

    def dxf_line(out, x1, y1, x2, y2, layer)
      out.concat(['0','LINE','8',layer,'10',x1.to_f.round(3).to_s,'20',y1.to_f.round(3).to_s,'30','0.0',
                  '11',x2.to_f.round(3).to_s,'21',y2.to_f.round(3).to_s,'31','0.0'])
    end

    def dxf_circle(out, x, y, radius, layer)
      out.concat(['0','CIRCLE','8',layer,'10',x.to_f.round(3).to_s,'20',y.to_f.round(3).to_s,'30','0.0',
                  '40',radius.to_f.round(3).to_s])
    end

    def dxf_door_panels(out, x, y, width, height, spec, handle, grip)
      return if width <= 6 || height <= 6

      reveal = front_reveal_for(spec)
      split = tall_door_split(height, reveal)
      if grip.to_s == 'mixed' && split
        lower, upper = split
        dxf_door_panel_row(out, x, y, width, lower, spec, handle, :top)
        dxf_door_panel_row(out, x, y + lower + reveal, width, upper, spec, handle, :bottom)
      else
        dxf_door_panel_row(out, x, y, width, height, spec, handle, grip)
      end
    end

    def dxf_door_panel_row(out, x, y, width, height, spec, handle, grip)
      double = double_door?(spec, width)
      reveal = front_reveal_for(spec)
      if double
        half = width / 2.0
        dxf_front_panel(out, x + reveal, y, half - 1.5 * reveal, height, spec['style'], handle, 'door', 'left', grip,
                        frame_width_for(spec))
        dxf_front_panel(out, x + half + 0.5 * reveal, y, half - 1.5 * reveal, height, spec['style'], handle, 'door', 'right', grip,
                        frame_width_for(spec))
      else
        hinge = spec['hinge'].to_s == 'right' ? 'right' : 'left'
        dxf_front_panel(out, x + reveal, y, width - 2 * reveal, height, spec['style'], handle, 'door', hinge, grip,
                        frame_width_for(spec))
      end
    end

    def dxf_front_panel(out, x, y, width, height, style, handle, kind, hinge, grip, frame_width_mm = nil)
      return if width <= 2 || height <= 2

      style = 'shaker' if kind.to_s == 'drawer' && style.to_s == 'glass'
      dxf_polyline(out, [[x,y],[x+width,y],[x+width,y+height],[x,y+height]], 'FRONT_DETAIL', true)
      inset = frame_width_mm.to_f
      inset = frame_width_for({}) if inset <= 0
      if %w[shaker glass].include?(style.to_s) && width > 2 * inset && height > 2 * inset
        dxf_polyline(out, [[x+inset,y+inset],[x+width-inset,y+inset],
                           [x+width-inset,y+height-inset],[x+inset,y+height-inset]], 'FRONT_PROFILE', true)
        if style.to_s == 'glass'
          dxf_line(out, x + inset, y + inset, x + width - inset, y + height - inset, 'GLASS')
          dxf_line(out, x + inset, y + height - inset, x + width - inset, y + inset, 'GLASS')
        end
      elsif style.to_s == 'scandi'
        groove_y = grip.to_s == 'bottom' ? y + 24.0 : y + height - 24.0
        dxf_line(out, x + 8.0, groove_y, x + width - 8.0, groove_y, 'INTEGRATED_PULL')
        dxf_line(out, x + 10.0, groove_y + (grip.to_s == 'bottom' ? 4.0 : -4.0),
                 x + width - 10.0, groove_y + (grip.to_s == 'bottom' ? 4.0 : -4.0), 'INTEGRATED_PULL')
      end
      dxf_handle_mark(out, x, y, width, height, handle, kind, hinge, grip)
    end

    def dxf_handle_mark(out, x, y, width, height, handle, kind, hinge, grip)
      return unless handle
      choices = Array(handle[:choices])
      unless choices.empty?
        preferred = if kind.to_s == 'drawer'
                      choices.find { |choice| choice[:style].to_s != 'knob' }
                    elsif grip.to_s == 'bottom'
                      choices.find { |choice| choice[:style].to_s == 'knob' }
                    else
                      choices.find { |choice| choice[:style].to_s != 'knob' }
                    end
        handle = handle.merge(preferred || choices.first)
      end
      style = handle[:style].to_s
      return if style.empty? || %w[none integrated].include?(style)

      orientation = handle[:orientation].to_s
      orientation = kind.to_s == 'drawer' ? 'horizontal' : 'vertical' unless %w[horizontal vertical].include?(orientation)
      pad_x = [[width * 0.12, 45.0].max, 80.0].min
      pad_y = [[height * 0.10, 45.0].max, 90.0].min
      cx = kind.to_s == 'drawer' ? x + width / 2.0 : (hinge.to_s == 'right' ? x + pad_x : x + width - pad_x)
      cy = kind.to_s == 'drawer' ? y + height / 2.0 : (grip.to_s == 'bottom' ? y + pad_y : y + height - pad_y)
      placement = handle[:placement].to_s
      if placement == 'center'
        cx = x + width / 2.0
        cy = y + height / 2.0
      end
      cx = x + pad_x if placement == 'left'
      cx = x + width - pad_x if placement == 'right'
      cy = y + height - pad_y if placement == 'top'
      cy = y + pad_y if placement == 'bottom'
      size = handle[:size].to_f
      size = 128.0 if size <= 0
      available = orientation == 'horizontal' ? width : height
      length = [[size, 48.0].max, available * 0.65].min
      dx = orientation == 'horizontal' ? length / 2.0 : 0.0
      dy = orientation == 'vertical' ? length / 2.0 : 0.0
      x1 = cx - dx; y1 = cy - dy; x2 = cx + dx; y2 = cy + dy
      if style == 'knob'
        dxf_circle(out, cx, cy, 12.0, 'HANDLES')
        dxf_circle(out, cx, cy, 2.5, 'CNC_HANDLE')
      elsif style == 'ring_pull'
        dxf_circle(out, cx, cy, [length / 2.0, 28.0].min, 'HANDLES')
        dxf_circle(out, cx, cy + [length / 2.0, 28.0].min, 5.0, 'HANDLE_FIXINGS')
        dxf_circle(out, cx, cy, 2.5, 'CNC_HANDLE')
      elsif %w[arch bow].include?(style)
        if orientation == 'horizontal'
          dxf_polyline(out, [[x1,cy],[cx,cy+18.0],[x2,cy]], 'HANDLES', false)
        else
          dxf_polyline(out, [[cx,y1],[cx+18.0,cy],[cx,y2]], 'HANDLES', false)
        end
      elsif style == 'recessed_pull'
        rw = orientation == 'horizontal' ? length : 24.0
        rh = orientation == 'vertical' ? length : 24.0
        dxf_polyline(out, [[cx-rw/2.0,cy-rh/2.0],[cx+rw/2.0,cy-rh/2.0],
                           [cx+rw/2.0,cy+rh/2.0],[cx-rw/2.0,cy+rh/2.0]], 'HANDLES', true)
      else
        dxf_line(out, x1, y1, x2, y2, 'HANDLES')
        dxf_circle(out, x1, y1, 4.0, 'HANDLE_FIXINGS')
        dxf_circle(out, x2, y2, 4.0, 'HANDLE_FIXINGS')
        dxf_circle(out, x1, y1, 2.5, 'CNC_HANDLE')
        dxf_circle(out, x2, y2, 2.5, 'CNC_HANDLE')
        if style == 't_bar'
          orientation == 'horizontal' ? dxf_line(out, cx, cy, cx, cy - 18.0, 'HANDLES') : dxf_line(out, cx, cy, cx - 18.0, cy, 'HANDLES')
        end
      end
    end

    def export_warnings(records, runs, skipped = 0, opts = nil)
      warnings = []
      if opts
        warnings << 'Project name is missing from the title block.' if opts['project'].to_s.strip.empty?
        warnings << 'Designer is missing from the title block.' if opts['designer'].to_s.strip.empty?
        warnings << 'Drawing number is missing from the title block.' if opts['drawing_number'].to_s.strip.empty?
        warnings << 'General drawing note is empty; add a site-verification/manufacture disclaimer.' if opts['general_note'].to_s.strip.empty?
        warnings << 'Base font size is below 7 pt and may be unreadable when printed.' if opts['base_font_size'].to_f < 7
        warnings << 'Brand accent is too light for reliable monochrome/low-vision output.' if color_luminance(safe_color(opts['brand_color'])) > 0.78
        international_values = %w[project client address designer checked_by approved_by revision_description general_note brand_name brand_contact wall_names].map { |key| opts[key].to_s }
        international_values.concat(records.flat_map { |record| (record[:spec] || {}).values.select { |value| value.is_a?(String) } })
        if international_values.any? { |value| !windows_1252_safe?(value) }
          warnings << 'Some text is outside the direct-PDF WinAnsi range. SVG and print preview keep Unicode; direct PDF substitutes unsupported glyphs.'
        end
        unless opts['brand_logo'].to_s.strip.empty?
          warnings << 'Company logo could not be read as SVG, PNG or JPEG; the text mark is being used.' unless brand_image_payload(opts['brand_logo'])
        end
        warnings << 'Project link exceeds 78 UTF-8 bytes; the cover uses a clickable link instead of a QR code.' if opts['project_url'].to_s.encode('UTF-8').bytes.length > 78
        warnings << 'Room context is enabled, but no clearly named room/wall/opening/service/install groups were found.' if opts['show_context'] && Array(opts['_context']).empty?
        invalid_refs = revision_refs(opts) - records.map { |r| r[:num].to_s }
        warnings << "Revision cloud refs not found: #{invalid_refs.join(', ')}." unless invalid_refs.empty?
        changed = Array(opts['_changed_refs'])
        warnings << "#{changed.size} cabinet(s) changed since the saved revision baseline; revision clouds were added automatically." unless changed.empty?
        removed = Array(opts['_removed_refs'])
        warnings << "Cabinet references removed since the saved revision baseline: #{removed.join(', ')}." unless removed.empty?
      end
      warnings << "#{skipped} cabinet(s) could not be read and were skipped." if skipped > 0
      refs = records.map { |r| r[:num].to_s }
      duplicate_refs = refs.group_by { |r| r }.select { |ref, list| !ref.empty? && list.size > 1 }.keys
      warnings << "Duplicate cabinet references found: #{duplicate_refs.join(', ')}." unless duplicate_refs.empty?
      amb = records.select { |r| r[:ambiguous] }
      warnings << "#{amb.size} cabinet(s) have ambiguous, non-cardinal facing." unless amb.empty?
      mir = records.select { |r| r[:mirror] }
      warnings << "#{mir.size} mirrored cabinet(s) require hinge/swing review." unless mir.empty?
      distorted = records.select { |r| r[:distorted_transform] }
      unless distorted.empty?
        references = distorted.map { |r| r[:num].to_s }.reject(&:empty?)
        suffix = references.empty? ? '' : ": #{references.join(', ')}"
        warnings << "Scaled or sheared cabinet instances can make stamped dimensions disagree with transformed drawing footprints#{suffix}. Reset instance scale before issuing drawings."
      end
      appliance_missing = records.select do |r|
        %w[oven_housing oven_micro fridge_freezer freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595 freestanding_cooker_600 freestanding_washing_machine_600 built_in_dishwasher_598 under_counter_fridge wall_mounted_hood_598].include?(r[:front].to_s) &&
          !cabinet_has_notes?(r[:spec] || {})
      end
      warnings << "Appliance cabinets missing product/installation notes: #{appliance_missing.map { |r| r[:num] }.join(', ')}." unless appliance_missing.empty?
      fridge_records = records.select { |r| r[:front].to_s == FREESTANDING_FRIDGE_836_FRONT }
      wrong_category = fridge_records.reject { |r| r[:category].to_s == 'Accessories' }
      unless wrong_category.empty?
        warnings << "freestanding refrigerator items must use the Accessories category: #{wrong_category.map { |r| r[:num] }.join(', ')}."
      end
      wrong_size = fridge_records.reject { |r| freestanding_fridge_836_dimensions_match?(r) }
      unless wrong_size.empty?
        warnings << "Freestanding refrigerator items must remain 836 x 1780 x 702 mm (W x H x D): #{wrong_size.map { |r| r[:num] }.join(', ')}."
      end
      lg_fridge_records = records.select do |r|
        r[:front].to_s == FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
      end
      lg_wrong_category = lg_fridge_records.reject do |r|
        r[:category].to_s == 'Accessories'
      end
      unless lg_wrong_category.empty?
        warnings << "460 L top-freezer refrigerator items must use the Accessories category: #{lg_wrong_category.map { |r| r[:num] }.join(', ')}."
      end
      lg_wrong_size = lg_fridge_records.reject do |r|
        freestanding_fridge_top_freezer_700_dimensions_match?(r)
      end
      unless lg_wrong_size.empty?
        warnings << "460 L top-freezer refrigerator items must remain 700 x 1845 x 725 mm (W x H x D): #{lg_wrong_size.map { |r| r[:num] }.join(', ')}."
      end
      cooker_records = records.select do |r|
        r[:front].to_s == FREESTANDING_COOKER_600_FRONT
      end
      cooker_wrong_category = cooker_records.reject do |r|
        r[:category].to_s == 'Accessories'
      end
      unless cooker_wrong_category.empty?
        warnings << "Freestanding cooker items must use the Accessories category: #{cooker_wrong_category.map { |r| r[:num] }.join(', ')}."
      end
      cooker_wrong_size = cooker_records.reject do |r|
        freestanding_cooker_600_dimensions_match?(r)
      end
      unless cooker_wrong_size.empty?
        warnings << "Freestanding cooker items must remain 600 x 900 x 600 mm nominal body size (W x H x D): #{cooker_wrong_size.map { |r| r[:num] }.join(', ')}."
      end
      washing_machine_records = records.select do |r|
        r[:front].to_s == FREESTANDING_WASHING_MACHINE_600_FRONT
      end
      washing_machine_wrong_category = washing_machine_records.reject do |r|
        r[:category].to_s == 'Accessories'
      end
      unless washing_machine_wrong_category.empty?
        warnings << "Freestanding washing-machine items must use the Accessories category: #{washing_machine_wrong_category.map { |r| r[:num] }.join(', ')}."
      end
      washing_machine_wrong_size = washing_machine_records.reject do |r|
        freestanding_washing_machine_600_dimensions_match?(r)
      end
      unless washing_machine_wrong_size.empty?
        warnings << "Freestanding washing-machine items must remain 600 x 850 x 659 mm (W x H x D): #{washing_machine_wrong_size.map { |r| r[:num] }.join(', ')}."
      end
      hood_records = records.select do |r|
        r[:front].to_s == WALL_MOUNTED_HOOD_598_FRONT
      end
      hood_wrong_category = hood_records.reject do |r|
        r[:category].to_s == 'Wall'
      end
      unless hood_wrong_category.empty?
        warnings << "Exterior wall-mounted hood items must use the Wall category: #{hood_wrong_category.map { |r| r[:num] }.join(', ')}."
      end
      hood_wrong_size = hood_records.reject do |r|
        wall_mounted_hood_598_dimensions_match?(r)
      end
      unless hood_wrong_size.empty?
        warnings << "Exterior wall-mounted hood items must remain in a 600 x 630 x 471 mm planning envelope with a centered 598 mm appliance: #{hood_wrong_size.map { |r| r[:num] }.join(', ')}."
      end
      dishwasher_records = records.select do |r|
        r[:front].to_s == BUILT_IN_DISHWASHER_598_FRONT
      end
      dishwasher_wrong_category = dishwasher_records.reject do |r|
        r[:category].to_s == 'Base'
      end
      unless dishwasher_wrong_category.empty?
        warnings << "Fully integrated dishwasher items must use the Base category: #{dishwasher_wrong_category.map { |r| r[:num] }.join(', ')}."
      end
      dishwasher_wrong_opening = dishwasher_records.reject do |r|
        spec = r[:spec] || {}
        front_thickness = spec['front_thickness'].to_f
        front_thickness = Builder::FRONT_T.to_f if front_thickness <= 0
        (r[:w].to_f - BUILT_IN_DISHWASHER_OPENING_WIDTH_MM).abs <= 0.5 &&
          r[:h].to_f >= BUILT_IN_DISHWASHER_OPENING_HEIGHT_MM &&
          r[:d].to_f - front_thickness >= BUILT_IN_DISHWASHER_OPENING_DEPTH_MM
      end
      unless dishwasher_wrong_opening.empty?
        warnings << "Fully integrated dishwasher modules need a 600 x 580 x 820 mm minimum opening (W x D x H): #{dishwasher_wrong_opening.map { |r| r[:num] }.join(', ')}."
      end
      bar_fridge_records = records.select do |r|
        r[:front].to_s == UNDER_COUNTER_FRIDGE_FRONT
      end
      bar_fridge_wrong_category = bar_fridge_records.reject do |r|
        r[:category].to_s == 'Base'
      end
      unless bar_fridge_wrong_category.empty?
        warnings << "Built-in bar-fridge items must use the Base category: #{bar_fridge_wrong_category.map { |r| r[:num] }.join(', ')}."
      end
      bar_fridge_wrong_opening = bar_fridge_records.reject do |r|
        spec = r[:spec] || {}
        front_thickness = spec['front_thickness'].to_f
        front_thickness = Builder::FRONT_T.to_f if front_thickness <= 0
        (r[:w].to_f - UNDER_COUNTER_FRIDGE_OPENING_WIDTH_MM).abs <= 0.5 &&
          r[:h].to_f >= UNDER_COUNTER_FRIDGE_MIN_HEIGHT_MM &&
          r[:d].to_f - front_thickness >= UNDER_COUNTER_FRIDGE_OPENING_DEPTH_MM
      end
      unless bar_fridge_wrong_opening.empty?
        warnings << "Built-in bar-fridge modules need a 600 x 580 x 820 mm minimum opening (W x D x H): #{bar_fridge_wrong_opening.map { |r| r[:num] }.join(', ')}."
      end
      waste_records = records.select do |r|
        WASTE_SORTING_FRONTS.include?(r[:front].to_s)
      end
      waste_wrong_category = waste_records.reject do |r|
        r[:category].to_s == 'Base'
      end
      unless waste_wrong_category.empty?
        warnings << "Integrated waste sorting items must use the Base category: #{waste_wrong_category.map { |r| r[:num] }.join(', ')}."
      end
      waste_wrong_host = waste_records.reject do |r|
        waste_sorting_host_dimensions_match?(r)
      end
      unless waste_wrong_host.empty?
        warnings << "Integrated waste sorting modules need an exact 600 mm width, at least 597 mm depth, and the family-specific minimum height (650 mm pull-out; 710 mm under-sink), plus their protected rear clearance: #{waste_wrong_host.map { |r| r[:num] }.join(', ')}."
      end
      service_missing = records.select do |r|
        spec = r[:spec] || {}
        service = export_boolean(spec['sink'], false)
        service && !%w[plumbing installer].include?(spec['note_category'].to_s)
      end
      warnings << "Sink cabinets without a plumbing/installer note: #{service_missing.map { |r| r[:num] }.join(', ')}." unless service_missing.empty?
      runs.each do |run|
        gaps = []
        overlaps = []
        vertical_run_bands(run[:items]).each do |band|
          band.each_cons(2) do |a, b|
            delta = (b[:s] - b[:w] / 2.0) - (a[:s] + a[:w] / 2.0)
            gaps << delta if delta > 5
            overlaps << delta.abs if delta < -5
            as = a[:spec] || {}; bs = b[:spec] || {}
            ad = as['doors'].to_s.empty? ? 'auto' : as['doors'].to_s
            bd = bs['doors'].to_s.empty? ? 'auto' : bs['doors'].to_s
            a_single = SWING_FRONTS.include?(a[:front].to_s) && !%w[double open].include?(ad) && !(ad == 'auto' && a[:w] > 600)
            b_single = SWING_FRONTS.include?(b[:front].to_s) && !%w[double open].include?(bd) && !(bd == 'auto' && b[:w] > 600)
            if delta.abs <= 30 && a_single && b_single && as['hinge'].to_s == 'right' && bs['hinge'].to_s == 'left' &&
               swing_for(as, opts) != 'off' && swing_for(bs, opts) != 'off'
              warnings << "Potential adjacent door-swing conflict at #{a[:num]} / #{b[:num]} on #{wall_name(run, opts)}; verify hinge handing."
            end
          end
        end
        warnings << "#{wall_name(run, opts)} contains #{gaps.size} gap(s), largest #{gaps.max.round} mm." unless gaps.empty?
        warnings << "#{wall_name(run, opts)} contains #{overlaps.size} overlap(s), largest #{overlaps.max.round} mm." unless overlaps.empty?
        filler_gaps = gaps.select { |gap| gap >= 8 && gap <= 150 }
        warnings << "#{wall_name(run, opts)} has #{filler_gaps.size} gap(s) that may require a measured filler or scribe." unless filler_gaps.empty?
        unsupported = gaps.select { |gap| gap > 600 }
        warnings << "#{wall_name(run, opts)} has #{unsupported.size} span(s) over 600 mm; verify worktop/support requirements." unless unsupported.empty?
      end
      if opts && opts['include_finishes']
        unspecified = finish_schedule_rows(records).count { |row| row[:finish] == 'Not specified' || row[:handle] == 'Not specified' }
        warnings << "#{unspecified} cabinet(s) have incomplete finish or handle selections." if unspecified > 0
      end
      if opts && opts['scale'].to_s != 'fit'
        _pwm, _phm, page_w, page_h = paper_geometry(opts)
        ps = SCREEN_PX_PER_MM / [opts['scale'].to_f, 1.0].max
        xs = records.flat_map { |r| r[:foot].map { |p| p[0] } }
        ys = records.flat_map { |r| r[:foot].map { |p| p[1] } }
        if (xs.max - xs.min) * ps > page_w - 120 || (ys.max - ys.min) * ps > page_h - 190
          warnings << "The kitchen plan does not fit #{opts['paper']} #{opts['orientation']} at 1:#{opts['scale']}; use Fit to sheet or a larger paper size."
        end
        runs.each do |run|
          items = run[:items]
          width = items.map { |r| r[:s] + r[:w] / 2.0 }.max - items.map { |r| r[:s] - r[:w] / 2.0 }.min
          height = items.map { |r| r[:zmin].to_f + r[:h].to_f }.max
          if width * ps > page_w - 120 || height * ps > page_h - 190
            warnings << "#{wall_name(run, opts)} does not fit at 1:#{opts['scale']}; use Fit to sheet or a larger paper size."
          end
        end
      end
      warnings.uniq
    end

    def windows_1252_safe?(value)
      value.to_s.encode('Windows-1252')
      true
    rescue Encoding::UndefinedConversionError, Encoding::InvalidByteSequenceError
      KitchenCrafter.report_rescue('exporter.rb:4317')
      false
    end

    def color_luminance(hex)
      rgb = [hex[1,2], hex[3,2], hex[5,2]].map { |v| v.to_i(16) / 255.0 }
      linear = rgb.map { |v| v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4 }
      0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:4325')
      0.0
    end

    def vertical_run_bands(items)
      lower, upper = items.sort_by { |r| r[:s] }.partition { |r| r[:category] != 'Wall' && r[:zmin].to_f < 1100 }
      [lower, upper].reject(&:empty?)
    end

    # ------------------------------------------------------------------------
    # Harvest
    # ------------------------------------------------------------------------
    # Find stamped cabinets at any nesting depth and retain each occurrence's
    # composed world transform. Selected parent groups include their cabinets.
    def collect_cabinets(model, scope = 'auto', visible_only = false)
      active_transform = Array(model.active_path).reduce(Geom::Transformation.new) do |transform, instance|
        transform * instance.transformation
      end
      active_keys = Array(model.active_path).map { |instance| occurrence_token(instance) }
      sel = []
      model.selection.to_a.each do |entity|
        collect_cabinet_occurrences(entity, active_transform, sel, visible_only, true, [], active_keys)
      end
      return sel if scope.to_s == 'selected'

      all = []
      model.entities.each do |entity| # rubocop:disable SketchupSuggestions/ModelEntities -- drawings traverse the whole model in world coordinates
        collect_cabinet_occurrences(entity, Geom::Transformation.new, all, visible_only, true, [], [])
      end
      return all if scope.to_s == 'all'
      return sel unless sel.empty?

      all
    end

    def collect_cabinet_occurrences(entity, parent_transform, rows, visible_only, parent_visible, stack, path)
      return unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

      own_visible = entity.visible? && (!entity.respond_to?(:layer) || entity.layer.visible?)
      visible = parent_visible && own_visible
      return if visible_only && !visible

      world_transform = parent_transform * entity.transformation
      occurrence_path = path + [occurrence_token(entity)]
      settings = Builder.settings_of(entity)
      if ours?(entity, settings)
        rows << CabinetOccurrence.new(entity, world_transform, occurrence_path.join('/'))
        return
      end

      definition = entity.respond_to?(:definition) ? entity.definition : nil
      child_entities = if definition && definition.respond_to?(:entities)
                         definition.entities
                       elsif entity.respond_to?(:entities)
                         entity.entities
                       end
      return unless child_entities

      definition_id = definition ? definition.object_id : entity.object_id
      return if stack.include?(definition_id)

      next_stack = stack + [definition_id]
      child_entities.each do |child|
        collect_cabinet_occurrences(child, world_transform, rows, visible_only, visible, next_stack, occurrence_path)
      end
    end

    def occurrence_token(entity)
      entity.respond_to?(:persistent_id) ? entity.persistent_id.to_s : entity.entityID.to_s
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:4387')
      entity.object_id.to_s
    end

    def ours?(entity, settings = nil)
      return false unless entity.respond_to?(:definition)

      settings ||= Builder.settings_of(entity)
      return false unless settings
      return false if %w[panel hardware].include?(settings['part_kind'])

      # Auto and Free-design roots are organizational recipe containers. Their
      # child modules carry the real cabinet dimensions and manufacturing
      # geometry, so stopping at the stamped root would export one zero-sized
      # cabinet and hide every nested module.
      return false if settings['auto_layout_role'].to_s == 'root' ||
                      settings['freeform_scene_role'].to_s == 'root'
      !%w[module worktop stool lamp].include?(settings['island_role'].to_s)
    end

    # One cabinet → a flat record in world mm. Position/orientation come from the
    # transform; nominal sizes come from the stamp (authoritative, already mm).
    def harvest(inst)
      tr   = inst.transformation
      spec = Builder.settings_of(inst) || {}
      dbb  = inst.definition.bounds
      width_mm = harvest_dimension_mm(spec, 'width', dbb, 0, inst)
      # SketchUp bounds are X/Y/Z (width/height/depth); cabinet specs are
      # width/height/depth = X/Z/Y. Keep that remapping in the fallback too.
      height_mm = harvest_dimension_mm(spec, 'height', dbb, 2, inst)
      depth_mm = harvest_dimension_mm(spec, 'depth', dbb, 1, inst)

      # Cabinet footprint is parametric, not live bounds: an open door or pulled
      # drawer must not enlarge/shift the plan or split wall runs. Loose
      # accessories use their actual geometry because their stamps intentionally
      # remap dimensions. The fixed washing-machine SKU keeps its published
      # closed-product envelope even when its presentation door is open.
      if spec['category'].to_s == 'Accessories' &&
         spec['front'].to_s != FREESTANDING_WASHING_MACHINE_600_FRONT
        ring = [0, 1, 3, 2].map { |i| tr * dbb.corner(i) }
        zmin = (0..7).map { |i| (tr * dbb.corner(i)).z }.min * IN2MM
      else
        width_in = width_mm / IN2MM
        depth_in = depth_mm / IN2MM
        ring = [[0, 0, 0], [width_in, 0, 0], [width_in, depth_in, 0], [0, depth_in, 0]].map do |x, y, z|
          tr * Geom::Point3d.new(x, y, z)
        end
        zmin = tr.origin.z * IN2MM
      end
      foot = ring.map { |p| [p.x * IN2MM, p.y * IN2MM] }

      # reduce, not Enumerable#sum — SketchUp 2017's Ruby 2.2 predates #sum.
      cx = foot.map { |p| p[0] }.reduce(0.0, :+) / 4.0
      cy = foot.map { |p| p[1] }.reduce(0.0, :+) / 4.0

      facing = unit_xy(tr.yaxis)
      lateral = run_lateral_for(facing)
      cardinal = snap_cardinal(tr.yaxis)
      face_key = if facing.zip(cardinal[:vec]).all? { |a, b| (a - b).abs < 0.0001 }
                   cardinal[:key]
                 else
                   format('%.2f deg', Math.atan2(facing[1], facing[0]) * 180.0 / Math::PI)
                 end
      mirror  = tr.xaxis.cross(tr.yaxis).dot(tr.zaxis) < 0

      {
        inst:     inst,
        spec:     spec,
        category: spec['category'].to_s,
        front:    spec['front'].to_s,
        w:        width_mm,
        h:        height_mm,
        d:        depth_mm,
        foot:     foot,                    # 4 world-XY corners (mm)
        center:   [cx, cy],
        zmin:     zmin,                    # floor offset of this cabinet (mm)
        local_width_axis: [tr.xaxis.x, tr.xaxis.y].map { |v| v / Math.hypot(tr.xaxis.x, tr.xaxis.y) } ,
        local_depth_axis: [tr.yaxis.x, tr.yaxis.y].map { |v| v / Math.hypot(tr.yaxis.x, tr.yaxis.y) } ,
        lateral:  lateral,
        facing:   facing,
        face_key: face_key,
        ambiguous: false,
        mirror:   mirror,
        distorted_transform: distorted_instance_transform?(tr),
        s:        cx * lateral[0] + cy * lateral[1],   # position along the run
        back:     foot.map { |x, y| x * facing[0] + y * facing[1] }.max
      }
    rescue HarvestValidationError
      raise
    rescue StandardError => e
      puts "[Kitchen Crafter] harvest skipped a cabinet: #{e.message}"
      nil
    end

    def harvest_dimension_mm(spec, key, bounds, axis, instance)
      value = begin
        Float(spec[key])
      rescue TypeError, ArgumentError, RangeError
        KitchenCrafter.report_rescue('exporter.rb:5006')
        nil
      end
      return value if value && value.finite? && value > 0

      fallback = if bounds.respond_to?(:width) && bounds.respond_to?(:height) &&
                   bounds.respond_to?(:depth)
                   [bounds.width, bounds.height, bounds.depth][axis].to_f * IN2MM
                 end
      return fallback if fallback && fallback.finite? && fallback > 0

      raise HarvestValidationError,
            "Cabinet #{instance.object_id} has no positive #{key} dimension."
    end

    # ------------------------------------------------------------------------
    # Cluster into wall runs
    # ------------------------------------------------------------------------
    # Bucket by snapped facing → split by back-line offset (parallel rows /
    # islands) → order left-to-right along the run → letter the walls.
    def cluster_runs(records)
      runs = []
      ordinary, islands = records.partition { |record| record[:category].to_s != 'Island' }
      ordinary.group_by { |r| r[:face_key] }.each do |_key, group|
        group.sort_by { |r| r[:back] }.each do |r|
          run = runs.find do |x|
            x[:face_key] == r[:face_key] && (x[:back_ref] - r[:back]).abs <= BACKLINE_SPLIT
          end
          if run
            run[:items] << r
          else
            runs << { face_key: r[:face_key], back_ref: r[:back], items: [r] }
          end
        end
      end
      # Islands are freestanding managed assemblies, not cabinets on the
      # nearest parallel wall. Keep each root as its own documented run even
      # when its backline falls inside the normal wall clustering tolerance.
      islands.each do |record|
        runs << {
          face_key: record[:face_key],
          back_ref: record[:back],
          items: [record],
          island: true
        }
      end

      runs.each { |run| run[:items].sort_by! { |r| r[:s] } }
      # Stable, human wall order: by facing, then by depth offset.
      runs.sort_by! do |run|
        [face_order(run[:face_key]), run[:back_ref], run[:island] ? 1 : 0]
      end
      runs.each_with_index { |run, i| run[:label] = ('A'.ord + i).chr }
      runs
    end

    # ------------------------------------------------------------------------
    # Geometry helpers
    # ------------------------------------------------------------------------
    def distorted_instance_transform?(transform, tolerance = 0.0001)
      axes = [transform.xaxis, transform.yaxis, transform.zaxis]
      return true if axes.any? { |axis| (axis.length.to_f - 1.0).abs > tolerance }

      axes.combination(2).any? do |first, second|
        first.dot(second).to_f.abs > tolerance
      end
    rescue StandardError
      # If the transform cannot be verified, warn rather than certifying drawing
      # dimensions that may disagree with transformed geometry.
      KitchenCrafter.report_rescue('exporter.rb:5072')
      true
    end

    def unit_xy(vec)
      x = vec.x
      y = vec.y
      len = Math.hypot(x, y)
      len < 1e-9 ? [1.0, 0.0] : [x / len, y / len]
    end

    def run_lateral_for(facing)
      vector = Array(facing).map(&:to_f)
      return [1.0, 0.0] unless vector.length >= 2

      # Facing is the cabinet's local +Y / toward-wall direction.  The
      # right-handed world run axis is therefore its clockwise perpendicular.
      [vector[1], -vector[0]]
    end

    # Snap a (mostly horizontal) vector to the nearest cardinal in plan.
    def snap_cardinal(vec)
      x = vec.x
      y = vec.y
      ambiguous = (x.abs - y.abs).abs < CARDINAL_TOL
      if x.abs >= y.abs
        x >= 0 ? card('+X', [1, 0], ambiguous) : card('-X', [-1, 0], ambiguous)
      else
        y >= 0 ? card('+Y', [0, 1], ambiguous) : card('-Y', [0, -1], ambiguous)
      end
    end

    def card(key, vec, ambiguous)
      { key: key, vec: vec, ambiguous: ambiguous }
    end

    def face_order(key)
      { '+Y' => 0, '-X' => 1, '-Y' => 2, '+X' => 3 }[key] || 9
    end

    # ------------------------------------------------------------------------
    # Console report — a development validation surface, not user-facing output.
    # Gated behind debug mode: it runs on every 2D preview and export, and the
    # Warehouse rejects extensions that print to the shared Ruby Console in the
    # production path.
    # ------------------------------------------------------------------------
    def report(runs)
      return unless KitchenCrafter.debug?

      puts '[Kitchen Crafter] === 2D export: detected wall runs ==='
      runs.each do |run|
        items = run[:items]
        total = items.map { |r| r[:w] }.reduce(0, :+)
        puts "  Wall #{run[:label]} (faces #{run[:face_key]}, #{items.size} units, run ≈ #{total.round}mm):"
        items.each do |r|
          flags = []
          flags << 'AMBIGUOUS-FACING' if r[:ambiguous]
          flags << 'MIRRORED' if r[:mirror]
          tag = "#{r[:category]} #{r[:w].round}×#{r[:h].round}"
          puts "      #{tag}  z0=#{r[:zmin].round}mm  #{flags.join(' ')}"
        end
      end
      puts '[Kitchen Crafter] === end ==='
    end

    # ========================================================================
    # SVG rendering
    # ========================================================================
    PX_PER_MM = 0.16        # global drawing scale
    MARGIN    = 40
    GAP       = 70          # vertical gap between panels (px)
    DIM_OFF   = 26          # dimension line offset below a panel (px)

    # Top-down plan
    ROOM_PAD_MM = 50.0      # inferred room outline padding around cabinets
    OVERHANG_MM = 20.0      # worktop overhang shown in plan
    LEGEND_W    = 210       # item legend column width (px)
    PLAN_PAD    = 26        # padding inside the plan area (px)
    LADDER_GAP  = 16        # first dimension row offset off the run (px)
    LADDER_STEP = 18        # spacing between dimension rows (px)
    ROOM_LINE   = '#cccccc'.freeze
    LIGHT       = '#9bb0c9'.freeze

    def build_svg(runs, records, unit)
      factor, ulabel, dec = unit
      fmt = lambda { |mm| "#{(mm / factor).round(dec)}#{ulabel}" }

      # Shared cabinet numbers: the plan tags and the per-cabinet blocks below
      # reference the SAME number (reading order: run A,B,C then left-to-right).
      i = 1
      runs.each { |run| run[:items].each { |r| r[:num] = i; i += 1 } }

      # --- Kitchen top-down PLAN (anchor view) + item legend ----------
      pt       = plan_transform(records, 700, 520)
      plan_svg = build_plan(runs, records, pt, fmt)
      legend   = build_legend(records, fmt, pt[:pxw] + 24, 0)
      plan_h   = [pt[:pxh], legend[:h]].max

      # --- per-cabinet Front+Side+Plan blocks, grouped by wall run -----------
      blocks = []
      runs.each do |run|
        blocks << { header: wall_name(run) }
        run[:items].each { |r| blocks << { block: cabinet_block(r[:spec] || {}, r, fmt) } }
      end
      cuts = cut_list(records)

      content_w = [blocks.map { |b| b[:block] ? b[:block][:w] : 0 }.max.to_f,
                   pt[:pxw] + LEGEND_W, 720].max + 2 * MARGIN
      # Cabinets with saved notes surface on the drawing too: a * by their plan
      # tag and a numbered Notes section under the cut list.
      notes_lines = []
      records.sort_by { |r| stable_ref_sort(r[:num]) }.each do |r|
        s = r[:spec] || {}
        url = safe_external_url(s['note_url'])
        txt = s['note_text'].to_s.strip
        next if url.empty? && txt.empty?

        first = true
        ([url] + txt.split(/\r?\n/)).reject(&:empty?).each do |ln|
          notes_lines << [first ? r[:num].to_s : '', ln]
          first = false
        end
      end

      total_h = MARGIN + 46 + plan_h + 50
      blocks.each { |b| total_h += b[:header] ? 34 : (b[:block][:h] + 22) }
      total_h += 50 + cuts.size * 20 + 60
      total_h += 46 + notes_lines.size * 16 unless notes_lines.empty?

      out = []
      out << %(<?xml version="1.0" encoding="UTF-8"?>)
      out << %(<svg xmlns="http://www.w3.org/2000/svg" width="#{content_w.round}" height="#{total_h.round}" font-family="Helvetica,Arial,sans-serif">)
      out << %(<rect width="100%" height="100%" fill="#ffffff"/>)
      out << %(<text x="#{MARGIN}" y="28" font-size="18" font-weight="bold">Kitchen Crafter — 2D Drawing</text>)
      # Title block: drawings that leave the office need to identify themselves.
      mname = begin
        model = Sketchup.active_model
        p = model ? model.path.to_s : ''
        p.empty? ? '(unsaved model)' : File.basename(p)
      rescue StandardError => e
        KitchenCrafter.log_error('build_svg', e)
        '(unsaved model)'
      end
      out << %(<text x="#{MARGIN}" y="46" font-size="11" fill="#666">#{esc(mname)}  ·  #{records.size} cabinet(s) in #{runs.size} wall run(s)  ·  units: #{ulabel}  ·  #{Time.now.strftime('%Y-%m-%d')}</text>)

      py = MARGIN + 46
      out << %(<text x="#{MARGIN}" y="#{(py - 6).round}" font-size="13" font-weight="bold" fill="#444">KITCHEN PLAN — top view</text>)
      out << %(<g transform="translate(#{MARGIN},#{py.round})">#{plan_svg}</g>)
      out << %(<g transform="translate(#{MARGIN},#{py.round})">#{legend[:svg]}</g>)
      out << scale_bar(MARGIN, py + plan_h + 16, pt[:ps], factor, ulabel, dec)

      y = py + plan_h + 40
      blocks.each do |b|
        if b[:header]
          y += 30
          out << %(<text x="#{MARGIN}" y="#{y.round}" font-size="13" font-weight="bold" fill="#444">#{esc(b[:header])}</text>)
          y += 4
        else
          out << %(<g transform="translate(#{MARGIN},#{y.round})">#{b[:block][:svg]}</g>)
          y += b[:block][:h] + 22
        end
      end

      out << cut_list_svg(cuts, MARGIN, y + 16, fmt)
      unless notes_lines.empty?
        ny = y + 16 + 34 + cuts.size * 20 + 26
        out << %(<text x="#{MARGIN}" y="#{ny.round}" font-size="14" font-weight="bold">Notes</text>)
        notes_lines.each_with_index do |(tag, ln), idx|
          yy = ny + 20 + idx * 16
          out << %(<text x="#{MARGIN}" y="#{yy.round}" font-size="10" font-weight="bold" fill="#{LINE}">#{esc(tag)}</text>) unless tag.empty?
          out << %(<text x="#{MARGIN + 26}" y="#{yy.round}" font-size="10" fill="#333">#{esc(ln)}</text>)
        end
      end
      out << '</svg>'
      out.join("\n")
    end

    # Graphic scale bar (with a midpoint tick) — stays meaningful at any print
    # size, unlike pixel dimensions. Shows 1m, or 0.5m on cramped plans.
    def scale_bar(x, y, ps, factor, ulabel, dec)
      len_mm = 1000.0
      len_mm = 500.0 if len_mm * ps > 260
      px  = len_mm * ps
      lbl = "#{(len_mm / factor).round(dec)}#{ulabel}"
      [
        %(<line x1="#{x}" y1="#{y}" x2="#{(x + px).round(1)}" y2="#{y}" stroke="#444" stroke-width="2"/>),
        %(<line x1="#{x}" y1="#{y - 4}" x2="#{x}" y2="#{y + 4}" stroke="#444"/>),
        %(<line x1="#{(x + px).round(1)}" y1="#{y - 4}" x2="#{(x + px).round(1)}" y2="#{y + 4}" stroke="#444"/>),
        %(<line x1="#{(x + px / 2).round(1)}" y1="#{y - 3}" x2="#{(x + px / 2).round(1)}" y2="#{y + 3}" stroke="#444"/>),
        %(<text x="#{(x + px + 8).round(1)}" y="#{y + 3}" font-size="10" fill="#444">#{esc(lbl)}</text>)
      ].join("\n")
    end

    # World mm → page px transform for the plan, fit to a target box.
    def plan_transform(records, target_w, target_h)
      pts  = plan_drawing_bounds_points(records)
      minx = pts.map { |p| p[0] }.min - ROOM_PAD_MM
      maxx = pts.map { |p| p[0] }.max + ROOM_PAD_MM
      miny = pts.map { |p| p[1] }.min - ROOM_PAD_MM
      maxy = pts.map { |p| p[1] }.max + ROOM_PAD_MM
      bw   = [maxx - minx, 1.0].max
      bh   = [maxy - miny, 1.0].max
      ps   = [target_w / bw, target_h / bh, PX_PER_MM].min
      # SketchUp world Y grows north/up; SVG y grows down → flip.
      w2p  = lambda { |wx, wy| [PLAN_PAD + (wx - minx) * ps, PLAN_PAD + (maxy - wy) * ps] }
      { w2p: w2p, ps: ps, bbox: [minx, miny, maxx, maxy],
        pxw: bw * ps + 2 * PLAN_PAD, pxh: bh * ps + 2 * PLAN_PAD }
    end

    # The plan: room hint, worktop overhang, cabinet rectangles (base/tall solid,
    # wall dashed), per-run dimension ladders, numbered tags.
    def build_plan(runs, records, pt, fmt, opts = nil)
      w2p = pt[:w2p]
      minx, miny, maxx, maxy = pt[:bbox]
      o = []
      ring = [[minx, miny], [maxx, miny], [maxx, maxy], [minx, maxy]]
      o << poly(ring, w2p, ROOM_LINE, 0.8, '3 4')
      o.concat(plan_context_svg(Array(opts && opts['_context']), w2p)) if opts && opts['show_context']

      records.each { |r| o << plan_overhang(r, w2p) if worktop_record?(r) }

      records.each do |r|
        upper = (r[:spec] && export_boolean(r[:spec]['wall'], false)) ||
                r[:category] == 'Wall' || r[:zmin].to_f > 1100
        fill = opts && opts['show_hatches'] ? material_fill_for(r, opts) : 'none'
        if upper
          o << %(<polygon points="#{ptlist(r[:foot], w2p)}" fill="#{fill}" stroke="#{LINE}" stroke-width="1.0" stroke-dasharray="6 3"/>)
        else
          o << %(<polygon points="#{ptlist(r[:foot], w2p)}" fill="#{fill}" stroke="#{LINE}" stroke-width="1.8"/>)
        end
        o.concat(island_plan_overlay(r, w2p)) if r[:category].to_s == 'Island'
        o.concat(freestanding_fridge_836_plan_overlay(r, w2p)) if r[:front].to_s == FREESTANDING_FRIDGE_836_FRONT
        o.concat(freestanding_fridge_top_freezer_700_plan_overlay(r, w2p)) if r[:front].to_s == FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
        o.concat(freestanding_fridge_bottom_freezer_595_plan_overlay(r, w2p)) if r[:front].to_s == FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT
        o.concat(freestanding_cooker_600_plan_overlay(r, w2p)) if r[:front].to_s == FREESTANDING_COOKER_600_FRONT
        o.concat(freestanding_washing_machine_600_plan_overlay(r, w2p)) if r[:front].to_s == FREESTANDING_WASHING_MACHINE_600_FRONT
        o.concat(wall_mounted_hood_598_plan_overlay(r, w2p)) if r[:front].to_s == WALL_MOUNTED_HOOD_598_FRONT
      end

      runs.each { |run| o << plan_ladder(run, pt, fmt) }
      tag_slots = []
      records.each do |r|
        c = w2p.call(r[:center][0], r[:center][1])
        upper = (r[:spec] && export_boolean(r[:spec]['wall'], false)) ||
                r[:category] == 'Wall' || r[:zmin].to_f > 1100
        c = [c[0], c[1] - 30] if upper
        c = collision_free_label(c, tag_slots)
        o << plan_tag(r[:num], c[0], c[1])
        override = drawing_override(r[:num], opts)
        o << %(<text x="#{(c[0]+15).round(1)}" y="#{(c[1]+3).round(1)}" font-size="7" fill="#7c4a08">#{esc(truncate(override,26))}</text>) unless override.empty?
        o << %(<text x="#{(c[0] + 15).round(1)}" y="#{(c[1] - 10).round(1)}" font-size="7" fill="#59616a">S-#{esc(r[:num])}</text>)
        flags = []
        flags << '!' if r[:ambiguous]
        flags << 'M' if r[:mirror]
        unless flags.empty?
          o << %(<text x="#{(c[0] + 10).round(1)}" y="#{(c[1] + 12).round(1)}" font-size="8" font-weight="bold" fill="#b91c1c">#{flags.join}</text>)
        end
        s = r[:spec] || {}
        if opts && opts['show_note_markers'] && cabinet_has_notes?(s)
          o << note_marker(r[:num], c[0] + 16, c[1] - 14)
        end
        if revision_refs(opts).include?(r[:num].to_s)
          pr = page_rect(r[:foot], w2p)
          o << revision_cloud_rect(pr[0] - 7, pr[1] - 7, pr[2] - pr[0] + 14, pr[3] - pr[1] + 14, opts)
        end
      end
      o.join("\n")
    end

    def island_plan_overlay(record, w2p)
      recipe = island_recipe_hash(record[:spec] || {})
      return [] unless recipe

      root_width = record[:w].to_f
      root_depth = record[:d].to_f
      return [] if root_width <= 0 || root_depth <= 0

      front_thickness = (record[:spec] || {})['front_thickness'].to_f
      front_thickness = Builder::FRONT_T.to_f if front_thickness <= 0
      cabinet_depth = recipe['cabinet_depth'].to_f + front_thickness
      front_overhang = recipe['front_overhang'].to_f
      left_overhang = recipe['left_overhang'].to_f
      span = recipe['modules'].inject(0.0) { |sum, item| sum + item['width'].to_f }
      cabinet = island_local_rectangle(
        record, left_overhang, front_overhang, span, cabinet_depth
      )
      return [] unless cabinet

      output = [
        %(<polygon points="#{ptlist(cabinet, w2p)}" fill="none" stroke="#{LINE}" stroke-width="0.9" stroke-dasharray="3 2"/>)
      ]
      seam = left_overhang
      recipe['modules'][0...-1].each do |item|
        seam += item['width'].to_f
        edge = island_local_line(
          record, seam, front_overhang, seam, front_overhang + cabinet_depth
        )
        next unless edge

        a = w2p.call(edge[0][0], edge[0][1])
        b = w2p.call(edge[1][0], edge[1][1])
        output << %(<line x1="#{a[0].round(1)}" y1="#{a[1].round(1)}" x2="#{b[0].round(1)}" y2="#{b[1].round(1)}" stroke="#{LINE}" stroke-width="0.7"/>)
      end
      output
    end

    def island_local_rectangle(record, x, y, width, depth)
      points = [[x, y], [x + width, y], [x + width, y + depth], [x, y + depth]]
      points.map { |px, py| island_local_to_world(record, px, py) }
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:4815')
      nil
    end

    def island_local_line(record, x1, y1, x2, y2)
      [island_local_to_world(record, x1, y1), island_local_to_world(record, x2, y2)]
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:4821')
      nil
    end

    def island_local_to_world(record, x, y)
      foot = Array(record[:foot])
      raise ArgumentError, 'Island footprint is unavailable.' unless foot.size == 4

      width = record[:w].to_f
      depth = record[:d].to_f
      raise ArgumentError, 'Island footprint has zero size.' if width <= 0 || depth <= 0

      origin = foot[0]
      x_axis = [foot[1][0].to_f - origin[0].to_f, foot[1][1].to_f - origin[1].to_f]
      y_axis = [foot[3][0].to_f - origin[0].to_f, foot[3][1].to_f - origin[1].to_f]
      u = x.to_f / width
      v = y.to_f / depth
      [
        origin[0].to_f + x_axis[0] * u + y_axis[0] * v,
        origin[1].to_f + x_axis[1] * u + y_axis[1] * v
      ]
    end

    def collision_free_label(point, occupied, radius = 26)
      x, y = point
      8.times do |attempt|
        break unless occupied.any? { |px, py| (px-x)**2 + (py-y)**2 < radius**2 }
        x += attempt.odd? ? -radius * 0.65 : radius * 0.65
        y -= radius * 0.7
      end
      occupied << [x, y]
      [x, y]
    end

    def plan_context_svg(context, w2p)
      colors = { 'wall' => '#727b84', 'window' => '#4d91b8', 'door' => '#8b6f47', 'appliance' => '#7a8793',
                 'opening' => '#6b8799', 'room' => '#8c96a0', 'floor' => '#9aa3aa', 'ceiling' => '#9aa3aa',
                 'column' => '#59616a', 'beam' => '#59616a', 'plumbing' => '#2680a6',
                 'electrical' => '#c07a21', 'gas' => '#b6552b', 'ventilation' => '#5d7e93',
                 'heating' => '#b04a42', 'data' => '#7357a6', 'lighting' => '#a47b16',
                 'installation' => '#2f6f9f', 'datum' => '#c2413b', 'service' => '#397a70' }
      context.map do |c|
        footprint = Array(c['foot'])
        footprint = [[c['minx'], c['miny']], [c['maxx'], c['miny']], [c['maxx'], c['maxy']], [c['minx'], c['maxy']]] if footprint.size < 2
        page_points = footprint.map { |point| w2p.call(point[0], point[1]) }
        xs = page_points.map { |point| point[0] }; ys = page_points.map { |point| point[1] }
        x = xs.min; y = ys.min
        col = colors[c['kind']] || '#777'
        dash = %w[plumbing electrical gas ventilation heating data lighting service installation datum room ceiling].include?(c['kind']) ? '3 2' : nil
        d = dash ? %( stroke-dasharray="#{dash}") : ''
        shape = if page_points.size == 2
                  %(<polyline points="#{page_points.map { |point| "#{point[0].round(1)},#{point[1].round(1)}" }.join(' ')}" fill="none" stroke="#{col}" stroke-width="#{c['kind'] == 'wall' ? 2.4 : 1.1}"#{d}/>)
                else
                  %(<polygon points="#{page_points.map { |point| "#{point[0].round(1)},#{point[1].round(1)}" }.join(' ')}" fill="none" stroke="#{col}" stroke-width="#{c['kind'] == 'wall' ? 2.4 : 1.1}"#{d}/>)
                end
        metadata = metadata_hash(c['metadata'])
        detail = metadata['reference'] || metadata['service_type'] || metadata['tag']
        label = [c['name'], detail].reject { |value| value.to_s.empty? }.join(' · ')
        %(<g>#{shape}<text x="#{(x + 3).round(1)}" y="#{(y - 3).round(1)}" font-size="7" fill="#{col}">#{esc(truncate(label, 30))}</text></g>)
      end
    end

    def material_fill_for(record, opts)
      presentation = opts['drawing_style'].to_s == 'presentation'
      return presentation ? '#cbd1d6' : '#e4e8eb' if record[:front].to_s == FREESTANDING_FRIDGE_836_FRONT
      return presentation ? '#202225' : '#303236' if record[:front].to_s == FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
      return presentation ? '#777f83' : '#d1d5d7' if record[:front].to_s == FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT
      return presentation ? '#555b60' : '#d6d9dc' if record[:front].to_s == FREESTANDING_COOKER_600_FRONT
      return presentation ? '#ececeb' : '#f6f6f4' if record[:front].to_s == FREESTANDING_WASHING_MACHINE_600_FRONT
      return presentation ? '#bfc6ca' : '#e3e7e9' if record[:front].to_s == WALL_MOUNTED_HOOD_598_FRONT
      return '#f4eee4' if record[:category] == 'Accessories'
      return presentation ? '#dcecf4' : '#eef5f8' if record[:category] == 'Wall'
      return presentation ? '#e8e0d2' : '#f4f1eb' if record[:category] == 'Tall'
      presentation ? '#e6edf4' : '#f2f5f8'
    end

    def elevation_context_svg(run, opts, left, ps, ox, floor_y)
      first = run[:items].first
      lx, ly = first[:lateral]
      fx, fy = first[:facing]
      colors = { 'window' => '#4d91b8', 'door' => '#8b6f47', 'appliance' => '#7a8793',
                 'opening' => '#6b8799', 'column' => '#59616a', 'beam' => '#59616a',
                 'plumbing' => '#2680a6', 'electrical' => '#c07a21', 'gas' => '#b6552b',
                 'ventilation' => '#5d7e93', 'heating' => '#b04a42', 'data' => '#7357a6',
                 'lighting' => '#a47b16', 'installation' => '#2f6f9f', 'datum' => '#c2413b', 'service' => '#397a70' }
      Array(opts['_context']).each_with_object([]) do |c, out|
        next if %w[wall room floor ceiling].include?(c['kind'])
        cx = (c['minx'].to_f + c['maxx'].to_f) / 2.0; cy = (c['miny'].to_f + c['maxy'].to_f) / 2.0
        back = cx * fx + cy * fy
        next if (back - run[:back_ref]).abs > 1800
        corners = Array(c['foot'])
        corners = [[c['minx'], c['miny']], [c['maxx'], c['miny']], [c['maxx'], c['maxy']], [c['minx'], c['maxy']]] if corners.size < 2
        ss = corners.map { |x, y| x.to_f * lx + y.to_f * ly }
        x = ox + (ss.min - left) * ps; w = [((ss.max - ss.min) * ps).abs, 5].max
        y = floor_y - c['maxz'].to_f * ps; h = [(c['maxz'].to_f - c['minz'].to_f) * ps, 5].max
        col = colors[c['kind']] || '#777'
        out << %(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{w.round(1)}" height="#{h.round(1)}" fill="none" stroke="#{col}" stroke-width="1.1" stroke-dasharray="5 3"/>)
        out << %(<text x="#{(x + 3).round(1)}" y="#{(y - 4).round(1)}" font-size="7" fill="#{col}">#{esc(truncate(c['name'], 24))}</text>)
      end
    end

    def revision_refs(opts)
      return [] unless opts
      (opts['revision_refs'].to_s.split(/[;,\s]+/).reject(&:empty?) + Array(opts['_changed_refs']).map(&:to_s)).uniq
    end

    def drawing_override(key, opts)
      return '' unless opts
      pairs = opts['drawing_overrides'].to_s.split(/[;\n]+/).map { |row| row.split('=', 2).map { |v| v.to_s.strip } }
      match = pairs.find { |pair| pair[0].to_s.casecmp(key.to_s).zero? }
      match ? match[1].to_s : ''
    end

    def revision_cloud_rect(x, y, w, h, opts)
      %(<g><rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{w.round(1)}" height="#{h.round(1)}" rx="8" fill="none" stroke="#c2413b" stroke-width="1.4" stroke-dasharray="3 2"/><text x="#{(x + w + 3).round(1)}" y="#{(y + 9).round(1)}" font-size="8" font-weight="bold" fill="#c2413b">REV #{esc(opts['revision'])}</text></g>)
    end

    def ptlist(foot, w2p)
      foot.map { |x, yv| p = w2p.call(x, yv); "#{p[0].round(1)},#{p[1].round(1)}" }.join(' ')
    end

    def poly(corners, w2p, stroke, wt, dash = nil)
      d = dash ? %( stroke-dasharray="#{dash}") : ''
      %(<polygon points="#{ptlist(corners, w2p)}" fill="none" stroke="#{stroke}" stroke-width="#{wt}"#{d}/>)
    end

    # Worktop overhang: shift the two front corners outward (−facing).
    def plan_overhang(r, w2p)
      %(<polygon points="#{ptlist(worktop_footprint(r), w2p)}" fill="none" stroke="#{LIGHT}" stroke-width="0.8"/>)
    end

    def page_rect(foot, w2p)
      pts = foot.map { |x, yv| w2p.call(x, yv) }
      xs = pts.map { |p| p[0] }
      ys = pts.map { |p| p[1] }
      [xs.min, ys.min, xs.max, ys.max]
    end

    # Chained dimension ladder for one run: per-cabinet widths + overall.
    def plan_ladder(run, pt, fmt)
      w2p = pt[:w2p]
      ps  = pt[:ps]
      all_items = run[:items]
      lower = all_items.reject { |r| r[:category] == 'Wall' || r[:zmin].to_f > 1100 }
      items = lower.empty? ? all_items : lower
      rects = items.map { |r| page_rect(r[:foot], w2p) }
      x0 = rects.map { |q| q[0] }.min
      x1 = rects.map { |q| q[2] }.max
      y0 = rects.map { |q| q[1] }.min
      y1 = rects.map { |q| q[3] }.max
      o = []
      edge = items.first[:foot].first(2).map { |x, y| w2p.call(x, y) }
      if (edge[1][0] - edge[0][0]).abs >= (edge[1][1] - edge[0][1]).abs
        yb = y1 + LADDER_GAP
        items.each_with_index { |r, i| o << dim_h(rects[i][0], rects[i][2], yb, fmt.call(r[:w])) }
        o << dim_h(x0, x1, yb + LADDER_STEP, fmt.call((x1 - x0) / ps))
      else                        # vertical run
        xb = x1 + LADDER_GAP
        items.each_with_index { |r, i| o << dim_v(xb, rects[i][1], rects[i][3], fmt.call(r[:w])) }
        o << dim_v(xb + LADDER_STEP, y0, y1, fmt.call((y1 - y0) / ps))
      end
      o.join("\n")
    end

    def plan_tag(num, cx, cy)
      %(<circle cx="#{cx.round(1)}" cy="#{cy.round(1)}" r="12" fill="#fff" stroke="#{LINE}" stroke-width="1.4"/>) +
        %(<text x="#{cx.round(1)}" y="#{(cy + 3).round(1)}" font-size="8" font-weight="bold" text-anchor="middle" fill="#{LINE}">#{num}</text>)
    end

    def cabinet_has_notes?(spec)
      !spec['note_url'].to_s.strip.empty? ||
        !spec['note_text'].to_s.strip.empty? ||
        (!spec['source_url'].to_s.strip.empty? &&
         !spec['product_model'].to_s.strip.empty?)
    end

    def note_marker(ref, cx, cy)
      label = "N#{ref.to_s[/\d+/].to_s.rjust(3, '0')}"
      %(<rect x="#{(cx-14).round(1)}" y="#{(cy-7).round(1)}" width="28" height="14" rx="7" fill="#fff7ed" stroke="#c26b18" stroke-width="1"/>) +
        %(<text x="#{cx.round(1)}" y="#{(cy+2.5).round(1)}" font-size="6.5" font-weight="bold" text-anchor="middle" fill="#9a4f0b">#{esc(label)}</text>)
    end

    # Item legend / schedule, top-right of the plan.
    def build_legend(records, fmt, x, y)
      groups = {}
      records.each do |r|
        front_thickness = if CARCASS_DEPTH_CATEGORIES.include?(r[:category].to_s)
                            front_thickness_for(r[:spec]).round(3)
                          end
        key = [r[:category], r[:front], r[:w], r[:h],
               r[:d], front_thickness]
        (groups[key] ||= []) << r[:num]
      end
      rows = groups.map do |(cat, front, w, h, d, front_thickness), nums|
        {
          nums: nums.sort, cat: cat, front: front, w: w, h: h, d: d,
          front_thickness: front_thickness
        }
      end
                   .sort_by { |g| g[:nums].first }
      legend_lines = []
      rows.each do |g|
        depth = if CARCASS_DEPTH_CATEGORIES.include?(g[:cat].to_s)
                  front_thickness = g[:front_thickness]
                  "#{fmt.call([g[:d] - front_thickness, 0].max)} carc. + #{fmt.call(front_thickness)} front"
                else
                  fmt.call(g[:d])
                end
        line = "#{g[:nums].join(', ')}  #{g[:cat]} #{g[:front]}  #{fmt.call(g[:w])} x #{fmt.call(g[:h])} x #{depth}  qty #{g[:nums].size}"
        legend_lines << wrap_text(line, 38)
      end
      lh = 112 + legend_lines.inject(0) { |sum, lines| sum + [28, lines.size * 11 + 6].max }
      o = []
      o << %(<rect x="#{x}" y="#{y}" width="#{LEGEND_W - 10}" height="#{lh}" fill="#fff" stroke="#{ROOM_LINE}" stroke-width="1"/>)
      o << %(<text x="#{x + 10}" y="#{y + 20}" font-size="11" font-weight="bold">ITEMS</text>)
      yy = y + 38
      legend_lines.each do |lines|
        lines.each_with_index do |part, li|
          o << %(<text x="#{x + 10}" y="#{yy + li * 11}" font-size="8.5">#{esc(part)}</text>)
        end
        yy += [28, lines.size * 11 + 6].max
      end
      yy += 10
      [['base / tall cabinet', LINE, 1.4, nil],
       ['wall (upper) cabinet', LINE, 1.0, '6 3'],
       ['worktop overhang', LIGHT, 0.8, nil]].each do |lbl, col, wt, dash|
        d = dash ? %( stroke-dasharray="#{dash}") : ''
        o << %(<line x1="#{x + 10}" y1="#{yy - 4}" x2="#{x + 40}" y2="#{yy - 4}" stroke="#{col}" stroke-width="#{wt}"#{d}/>)
        o << %(<text x="#{x + 46}" y="#{yy}" font-size="9">#{esc(lbl)}</text>)
        yy += 16
      end
      o << %(<text x="#{x + 10}" y="#{yy + 2}" font-size="8" fill="#888">Dashed rectangle = drawing extents, not measured walls</text>)
      { svg: o.join("\n"), h: lh }
    end

    # ========================================================================
    # Per-cabinet drawing block: FRONT + SIDE + PLAN, architectural line style.
    # ========================================================================
    LINE = '#34507a'.freeze   # drawing line colour
    PLINTH_RECESS = 55.0      # toe-kick setback (mm), for the side notch
    SWING = '#6f8bb3'.freeze  # door-swing annotation lines (secondary to LINE)
    SWING_FRONTS = %w[door glass_door pantry blind custom].freeze  # fronts that get a swing symbol
    SHELF = '#8493a8'.freeze  # internal-shelf hidden lines (dashed)
    SHELF_FRONTS = %w[door glass_door pantry blind].freeze  # fronts that carry interior shelves

    # Door-swing convention (persisted, set from the Extensions menu):
    #   'latch' → symbol points toward the handle/latch side
    #   'hinge' → symbol points toward the hinge side
    #   'off'   → no swing symbols
    def swing_convention
      v = Sketchup.read_default(
        'KitchenCrafter', 'swing_apex',
        # Pre-rename preferences section, so an existing user keeps their choice.
        Sketchup.read_default('KitchenCabinetStudio', 'swing_apex', 'latch')
      ).to_s
      %w[hinge latch off].include?(v) ? v : 'latch'
    end

    def swing_for(spec, export_opts = nil)
      return 'off' if export_opts && !export_opts['show_swings']

      override = spec['swing_override'].to_s
      %w[latch hinge off].include?(override) ? override : swing_convention
    end

    def cabinet_block(spec, rec, fmt, export_opts = nil)
      s   = PX_PER_MM
      w   = rec[:w].to_f
      ht  = rec[:h].to_f
      dt  = rec[:d].to_f
      cat = rec[:category].to_s
      fk  = rec[:front].to_s
      ndr = bounded_drawer_count(spec['drawers'], 3)
      wall = export_boolean(spec['wall'], false) || cat == 'Wall'
      legh = (wall || cat == 'Accessories') ? 0.0 : plinth_height_for(spec)
      if cat == 'Island'
        island = island_block(spec, rec, fmt, export_opts)
        return island if island
      end
      return freestanding_fridge_836_block(rec, fmt) if fk == FREESTANDING_FRIDGE_836_FRONT
      return freestanding_fridge_top_freezer_700_block(rec, fmt) if fk == FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT
      return freestanding_fridge_bottom_freezer_595_block(rec, fmt) if fk == FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT
      return freestanding_cooker_600_block(rec, fmt) if fk == FREESTANDING_COOKER_600_FRONT
      return freestanding_washing_machine_600_block(rec, fmt) if fk == FREESTANDING_WASHING_MACHINE_600_FRONT
      return wall_mounted_hood_598_block(rec, fmt) if fk == WALL_MOUNTED_HOOD_598_FRONT
      return accessory_slab_block(rec, fmt) if cat == 'Accessories' && %w[countertop worktop open_shelf].include?(fk)

      worktop = export_boolean(spec['countertop'], false)
      base_style = (spec['base'] || 'plinth').to_s

      # Door layout + swing symbol. Respect the saved 'doors' choice (auto splits
      # >600mm into a pair); hinge side comes from the cabinet's own stamp.
      hinge = %w[left right].include?(spec['hinge'].to_s) ? spec['hinge'].to_s : 'left'
      dbl   = double_door?(spec, w)
      sc         = swing_for(spec, export_opts)
      swing_apex = (sc != 'off' && SWING_FRONTS.include?(fk)) ? sc : nil
      # Internal shelves as dashed hidden lines (matches build_shelves' even
      # spacing). Only door-type fronts carry shelves; clamp to the builder's 0..6.
      shelves_n  = SHELF_FRONTS.include?(fk) && (!export_opts || export_opts['show_shelves']) ? bounded_shelf_count(spec['shelves'], 1) : 0

      # Custom (sectioned) fronts: the stamp stores rows as a JSON string —
      # parse so the FRONT view draws the real drawer/door stack, not one door.
      rows = nil
      if %w[custom display].include?(fk.to_s)
        rows = parse_rows(spec, fk)
        rows = nil if rows && rows.empty?
      end

      fw = w * s
      fh = ht * s
      sw = dt * s
      pd = dt * s
      lm = 48
      tm = 16
      vgap = 54
      fx  = lm
      sx0 = fx + fw + vgap
      px0 = sx0 + sw + vgap
      fy  = tm

      o = []
      o << plan_tag(rec[:num], 12, 10) if rec[:num]
      o << view_label('FRONT', fx, tm - 10)
      grip = wall ? :bottom : (cat == 'Tall' ? :mixed : :top)
      o.concat(draw_front(fx, fy, w, ht, legh, fk, ndr, dbl, s, worktop, hinge, swing_apex, shelves_n, rows,
                          base_style, spec['style'], handle_visual_spec(spec, rec[:inst], cat), grip,
                          front_reveal_for(spec), frame_width_for(spec), spec))
      o << dim_h(fx, fx + fw, fy + fh + 20, fmt.call(w))
      o << dim_v(fx - 16, fy, fy + fh, fmt.call(ht))

      o << view_label('SIDE', sx0, tm - 10)
      o.concat(draw_side(sx0, fy, dt, ht, legh, s, worktop, shelves_n, base_style))
      depth_label = if CARCASS_DEPTH_CATEGORIES.include?(cat)
                      front_thickness = front_thickness_for(spec)
                      "#{fmt.call([dt - front_thickness, 0].max)} carc. / #{fmt.call(dt)} overall"
                    else
                      fmt.call(dt)
                    end
      o << dim_h(sx0, sx0 + sw, fy + fh + 20, depth_label)

      o << view_label('PLAN', px0, tm - 10)
      o.concat(draw_plan(px0, fy, w, dt, s))
      o << dim_h(px0, px0 + fw, fy + pd + 20, fmt.call(w))

      { w: px0 + fw + 28, h: tm + [fh, pd].max + 50, svg: o.join("\n") }
    end

    def countertop_thickness_for(spec)
      value = begin
        Float((spec || {})['countertop_thickness'])
      rescue TypeError, ArgumentError, RangeError
        KitchenCrafter.report_rescue('exporter.rb:5736')
        nil
      end
      value && value.finite? && value > 0 ? value : Builder::CTOP_THICK.to_f
    end

    def front_thickness_for(spec)
      thickness = (spec || {})['front_thickness'].to_f
      thickness > 0 ? thickness : Builder::FRONT_T.to_f
    end

    # Construction dimensions are stamped in millimetres on each cabinet
    # definition. Export geometry must use those values rather than replaying
    # the dialog defaults, while still giving legacy definitions the same
    # defaults used by Builder.
    def front_reveal_for(spec)
      reveal = (spec || {})['front_reveal'].to_f
      reveal > 0 ? reveal : Builder::REVEAL.to_f
    end

    def frame_width_for(spec)
      width = (spec || {})['frame_width'].to_f
      width > 0 ? width : Builder::SHAKER_STILE.to_f
    end

    def tall_split_height
      Builder.const_defined?(:TALL_SPLIT_H) ? Builder::TALL_SPLIT_H.to_f : 1400.0
    end

    def tall_lower_max
      Builder.const_defined?(:TALL_LOWER_MAX) ? Builder::TALL_LOWER_MAX.to_f : 1200.0
    end

    # `zone` is the clear height between the two outside reveals. Keep this
    # calculation byte-for-byte equivalent to Builder.build_doors: the lower
    # panel is rounded before the seam reveal is removed from the upper panel.
    def tall_door_split(zone, reveal)
      zone = zone.to_f
      reveal = reveal.to_f
      return nil unless zone > tall_split_height

      lower = [(zone * 0.6).round.to_f, tall_lower_max].min
      upper = zone - lower - reveal
      [lower, upper]
    end

    def door_mode_for(spec)
      mode = (spec || {})['doors'].to_s
      mode.empty? ? 'auto' : mode
    end

    def double_door?(spec, width)
      mode = door_mode_for(spec)
      mode == 'double' || (mode == 'auto' && width.to_f > 600)
    end

    def maximum_cabinet_drawers
      Builder.const_defined?(:MAX_CABINET_DRAWERS) ?
        Builder::MAX_CABINET_DRAWERS.to_i : 8
    end

    def maximum_cabinet_shelves
      Builder.const_defined?(:MAX_CABINET_SHELVES) ?
        Builder::MAX_CABINET_SHELVES.to_i : 6
    end

    def bounded_drawer_count(value, fallback = 3)
      count = value.nil? ? fallback.to_i : value.to_i
      count = 1 if count < 1
      maximum = maximum_cabinet_drawers
      count = maximum if count > maximum
      count
    end

    def bounded_shelf_count(value, fallback = 1)
      count = value.nil? ? fallback.to_i : value.to_i
      count = 0 if count < 0
      maximum = maximum_cabinet_shelves
      count = maximum if count > maximum
      count
    end

    # Fixed purchased appliance. Its catalogue dimensions are authoritative and
    # deliberately do not inherit editable cabinet dimensions or construction
    # settings. The same facade primitive is used by detail and wall-elevation
    # sheets so the four-door layout cannot drift between export paths.
    def freestanding_fridge_836_block(rec, fmt)
      s = PX_PER_MM
      width = FREESTANDING_FRIDGE_836_WIDTH_MM
      height = FREESTANDING_FRIDGE_836_HEIGHT_MM
      depth = FREESTANDING_FRIDGE_836_DEPTH_MM
      fw = width * s
      fh = height * s
      sw = depth * s
      lm = 48
      tm = 16
      gap = 54
      fx = lm
      sx = fx + fw + gap
      px = sx + sw + gap
      y = tm

      out = []
      out << plan_tag(rec[:num], 12, 10) if rec[:num]
      out << view_label('FRONT - FREESTANDING_FRIDGE_836', fx, tm - 10)
      out.concat(freestanding_fridge_836_front_svg(fx, y, s))
      out << dim_h(fx, fx + fw, y + fh + 20, fmt.call(width))
      out << dim_v(fx - 16, y, y + fh, fmt.call(height))

      out << view_label('SIDE', sx, tm - 10)
      out.concat(freestanding_fridge_836_side_svg(sx, y, s))
      out << dim_h(sx, sx + sw, y + fh + 20, fmt.call(depth))

      out << view_label('PLAN', px, tm - 10)
      out.concat(freestanding_fridge_836_plan_svg(px, y, s))
      out << dim_h(px, px + fw, y + depth * s + 20, fmt.call(width))
      out << dim_v(px - 16, y, y + depth * s, fmt.call(depth))

      { w: px + fw + 28, h: tm + [fh, depth * s].max + 50, svg: out.join("\n") }
    end

    def freestanding_fridge_836_front_svg(x, y, scale)
      width = FREESTANDING_FRIDGE_836_WIDTH_MM * scale
      height = FREESTANDING_FRIDGE_836_HEIGHT_MM * scale
      centre_gap = [FREESTANDING_FRIDGE_836_CENTER_GAP_MM * scale, 1.0].max
      leaf_width =
        (FREESTANDING_FRIDGE_836_WIDTH_MM -
         FREESTANDING_FRIDGE_836_CENTER_GAP_MM) * scale / 2.0
      right_x =
        x + (FREESTANDING_FRIDGE_836_WIDTH_MM +
             FREESTANDING_FRIDGE_836_CENTER_GAP_MM) * scale / 2.0
      upper_y =
        y + (FREESTANDING_FRIDGE_836_HEIGHT_MM -
             FREESTANDING_FRIDGE_836_UPPER_DOOR_Z_MM -
             FREESTANDING_FRIDGE_836_UPPER_DOOR_HEIGHT_MM) * scale
      upper_height = FREESTANDING_FRIDGE_836_UPPER_DOOR_HEIGHT_MM * scale
      rail_y =
        y + (FREESTANDING_FRIDGE_836_HEIGHT_MM -
             FREESTANDING_FRIDGE_836_UPPER_DOOR_Z_MM) * scale
      rail_height = FREESTANDING_FRIDGE_836_RAIL_HEIGHT_MM * scale
      lower_y =
        y + (FREESTANDING_FRIDGE_836_HEIGHT_MM -
             FREESTANDING_FRIDGE_836_LOWER_DOOR_Z_MM -
             FREESTANDING_FRIDGE_836_LOWER_DOOR_HEIGHT_MM) * scale
      lower_height = FREESTANDING_FRIDGE_836_LOWER_DOOR_HEIGHT_MM * scale
      display_x = x + FREESTANDING_FRIDGE_836_DISPLAY_X_MM * scale
      display_y =
        y + (FREESTANDING_FRIDGE_836_HEIGHT_MM -
             FREESTANDING_FRIDGE_836_DISPLAY_Z_MM -
             FREESTANDING_FRIDGE_836_DISPLAY_HEIGHT_MM) * scale
      display_width = FREESTANDING_FRIDGE_836_DISPLAY_WIDTH_MM * scale
      display_height = FREESTANDING_FRIDGE_836_DISPLAY_HEIGHT_MM * scale
      foot_y = y + (FREESTANDING_FRIDGE_836_HEIGHT_MM - 25.0) * scale
      foot_width = [30.0 * scale, 4.0].max
      foot_height = [25.0 * scale, 3.0].max
      base_y = y + (FREESTANDING_FRIDGE_836_HEIGHT_MM - 37.0) * scale

      out = []
      out << rectline(x, y, width, height)
      [[x, upper_y, leaf_width, upper_height],
       [right_x, upper_y, leaf_width, upper_height],
       [x, lower_y, leaf_width, lower_height],
       [right_x, lower_y, leaf_width, lower_height]].each do |panel|
        out << %(<rect x="#{panel[0].round(1)}" y="#{panel[1].round(1)}" width="#{panel[2].round(1)}" height="#{panel[3].round(1)}" rx="1.3" fill="none" stroke="#{LINE}" stroke-width="1"/>)
      end
      out << %(<rect x="#{(x + leaf_width).round(1)}" y="#{upper_y.round(1)}" width="#{centre_gap.round(1)}" height="#{upper_height.round(1)}" fill="#272b2e"/>)
      out << %(<rect x="#{(x + leaf_width).round(1)}" y="#{lower_y.round(1)}" width="#{centre_gap.round(1)}" height="#{lower_height.round(1)}" fill="#272b2e"/>)
      out << %(<rect x="#{x.round(1)}" y="#{rail_y.round(1)}" width="#{width.round(1)}" height="#{rail_height.round(1)}" fill="#17191b" stroke="#{LINE}" stroke-width="0.7"/>)
      out << %(<rect x="#{display_x.round(1)}" y="#{display_y.round(1)}" width="#{display_width.round(1)}" height="#{display_height.round(1)}" rx="1.2" fill="#20252a" stroke="#111827" stroke-width="0.8"/>)
      out << %(<text x="#{(display_x + display_width / 2.0).round(1)}" y="#{(display_y + 11).round(1)}" font-size="6" text-anchor="middle" fill="#f8fafc">03</text>)
      out << %(<line x1="#{(display_x + 1.5).round(1)}" y1="#{(display_y + display_height * 0.48).round(1)}" x2="#{(display_x + display_width - 1.5).round(1)}" y2="#{(display_y + display_height * 0.48).round(1)}" stroke="#cbd5e1" stroke-width="0.6"/>)
      out << %(<text x="#{(display_x + display_width / 2.0).round(1)}" y="#{(display_y + display_height - 5).round(1)}" font-size="6" text-anchor="middle" fill="#f8fafc">-18</text>)
      out << %(<rect x="#{(x + 20.0 * scale).round(1)}" y="#{base_y.round(1)}" width="#{(width - 40.0 * scale).round(1)}" height="#{(13.0 * scale).round(1)}" fill="#42484e" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<rect x="#{(x + 31.0 * scale).round(1)}" y="#{foot_y.round(1)}" width="#{foot_width.round(1)}" height="#{foot_height.round(1)}" rx="1" fill="#3f4449" stroke="#{LINE}" stroke-width="0.7"/>)
      out << %(<rect x="#{(x + 775.0 * scale).round(1)}" y="#{foot_y.round(1)}" width="#{foot_width.round(1)}" height="#{foot_height.round(1)}" rx="1" fill="#3f4449" stroke="#{LINE}" stroke-width="0.7"/>)
      out
    end

    def freestanding_fridge_836_side_svg(x, y, scale)
      depth = FREESTANDING_FRIDGE_836_DEPTH_MM * scale
      height = FREESTANDING_FRIDGE_836_HEIGHT_MM * scale
      door_pack = FREESTANDING_FRIDGE_836_DOOR_PACK_MM * scale
      rail_y =
        y + (FREESTANDING_FRIDGE_836_HEIGHT_MM -
             FREESTANDING_FRIDGE_836_UPPER_DOOR_Z_MM) * scale
      rail_height = FREESTANDING_FRIDGE_836_RAIL_HEIGHT_MM * scale
      foot_y = y + (FREESTANDING_FRIDGE_836_HEIGHT_MM - 25.0) * scale

      out = [rectline(x, y, depth, height)]
      out << %(<line x1="#{(x + door_pack).round(1)}" y1="#{y.round(1)}" x2="#{(x + door_pack).round(1)}" y2="#{(y + height - 24.0 * scale).round(1)}" stroke="#{LINE}" stroke-width="1"/>)
      out << %(<rect x="#{x.round(1)}" y="#{rail_y.round(1)}" width="#{depth.round(1)}" height="#{rail_height.round(1)}" fill="#4b5563" stroke="none"/>)
      out << %(<rect x="#{(x + 103.0 * scale).round(1)}" y="#{foot_y.round(1)}" width="#{(30.0 * scale).round(1)}" height="#{(25.0 * scale).round(1)}" rx="1" fill="#3f4449" stroke="#{LINE}" stroke-width="0.7"/>)
      out << %(<rect x="#{(x + 635.0 * scale).round(1)}" y="#{foot_y.round(1)}" width="#{(30.0 * scale).round(1)}" height="#{(25.0 * scale).round(1)}" rx="1" fill="#3f4449" stroke="#{LINE}" stroke-width="0.7"/>)
      out
    end

    def freestanding_fridge_836_plan_svg(x, y, scale)
      width = FREESTANDING_FRIDGE_836_WIDTH_MM * scale
      depth = FREESTANDING_FRIDGE_836_DEPTH_MM * scale
      door_return = FREESTANDING_FRIDGE_836_DOOR_PACK_MM * scale
      centre_x = x + width / 2.0
      [
        rectline(x, y, width, depth),
        %(<line x1="#{x.round(1)}" y1="#{(y + door_return).round(1)}" x2="#{(x + width).round(1)}" y2="#{(y + door_return).round(1)}" stroke="#{LINE}" stroke-width="0.9"/>),
        %(<line x1="#{centre_x.round(1)}" y1="#{y.round(1)}" x2="#{centre_x.round(1)}" y2="#{(y + door_return).round(1)}" stroke="#4b5563" stroke-width="1.2"/>)
      ]
    end

    def freestanding_fridge_836_dimensions_match?(record)
      tolerance = 0.5
      (record[:w].to_f - FREESTANDING_FRIDGE_836_WIDTH_MM).abs <= tolerance &&
        (record[:h].to_f - FREESTANDING_FRIDGE_836_HEIGHT_MM).abs <= tolerance &&
        (record[:d].to_f - FREESTANDING_FRIDGE_836_DEPTH_MM).abs <= tolerance
    end

    def waste_sorting_host_dimensions_match?(record)
      spec = record[:spec] || {}
      front = record[:front].to_s
      front_thickness = spec['front_thickness'].to_f
      front_thickness = Builder::FRONT_T.to_f if front_thickness <= 0
      back_thickness = spec['back_thickness'].to_f
      back_thickness = Builder::BACK_T.to_f if back_thickness <= 0
      carrier_depth = front == UNDER_SINK_WASTE_SORTING_600_FRONT ?
                        WASTE_SORTING_20L_DEPTH_MM :
                        WASTE_SORTING_40L_DEPTH_MM
      rear_required = front == UNDER_SINK_WASTE_SORTING_600_FRONT ?
                        UNDER_SINK_WASTE_REAR_SERVICE_MM : 25.0
      rear_clearance = record[:d].to_f - front_thickness -
                       back_thickness - 12.0 - carrier_depth
      plinth_height = spec['plinth_h'].to_f
      plinth_height = 80.0 if plinth_height <= 0
      minimum_height = if front == UNDER_SINK_WASTE_SORTING_600_FRONT
                         [UNDER_SINK_WASTE_SORTING_MIN_HOST_HEIGHT_MM,
                          plinth_height +
                            UNDER_SINK_WASTE_SORTING_MIN_BODY_HEIGHT_MM].max
                       else
                         WASTE_SORTING_MIN_HOST_HEIGHT_MM
                       end
      (record[:w].to_f - WASTE_SORTING_HOST_WIDTH_MM).abs <= 0.5 &&
        record[:h].to_f >= minimum_height &&
        record[:d].to_f >= WASTE_SORTING_MIN_HOST_DEPTH_MM &&
        rear_clearance + 0.5 >= rear_required
    end

    def freestanding_fridge_836_plan_segments(record)
      width = record[:w].to_f
      depth = record[:d].to_f
      return [] if width <= 0 || depth <= 0

      door_return = [FREESTANDING_FRIDGE_836_DOOR_PACK_MM, depth].min
      [
        island_local_line(record, 0.0, door_return, width, door_return),
        island_local_line(record, width / 2.0, 0.0, width / 2.0, door_return)
      ].compact
    end

    def freestanding_fridge_836_plan_overlay(record, w2p)
      freestanding_fridge_836_plan_segments(record).map do |edge|
        a = w2p.call(edge[0][0], edge[0][1])
        b = w2p.call(edge[1][0], edge[1][1])
        %(<line x1="#{a[0].round(1)}" y1="#{a[1].round(1)}" x2="#{b[0].round(1)}" y2="#{b[1].round(1)}" stroke="#{LINE}" stroke-width="0.9"/>)
      end
    end

    def dxf_freestanding_fridge_836_elevation(out, x, y)
      width = FREESTANDING_FRIDGE_836_WIDTH_MM
      centre_gap = FREESTANDING_FRIDGE_836_CENTER_GAP_MM
      leaf_width = (width - centre_gap) / 2.0
      right_x = x + leaf_width + centre_gap
      lower_y = y + FREESTANDING_FRIDGE_836_LOWER_DOOR_Z_MM
      upper_y = y + FREESTANDING_FRIDGE_836_UPPER_DOOR_Z_MM

      [[x, lower_y, leaf_width,
        FREESTANDING_FRIDGE_836_LOWER_DOOR_HEIGHT_MM],
       [right_x, lower_y, leaf_width,
        FREESTANDING_FRIDGE_836_LOWER_DOOR_HEIGHT_MM],
       [x, upper_y, leaf_width,
        FREESTANDING_FRIDGE_836_UPPER_DOOR_HEIGHT_MM],
       [right_x, upper_y, leaf_width,
        FREESTANDING_FRIDGE_836_UPPER_DOOR_HEIGHT_MM]].each do |panel|
        dxf_polyline(out,
                     [[panel[0], panel[1]], [panel[0] + panel[2], panel[1]],
                      [panel[0] + panel[2], panel[1] + panel[3]], [panel[0], panel[1] + panel[3]]],
                     'APPLIANCE_DOORS', true)
      end
      dxf_polyline(out,
                   [[x, y + 800.0], [x + width, y + 800.0],
                    [x + width, y + 832.0], [x, y + 832.0]],
                   'APPLIANCE_HANDLE_RAIL', true)
      dxf_polyline(out,
                   [[x + 20.0, y + 24.0], [x + width - 20.0, y + 24.0],
                    [x + width - 20.0, y + 37.0], [x + 20.0, y + 37.0]],
                   'APPLIANCE_BASE', true)
      [[x + 31.0, y, 30.0, 25.0],
       [x + 775.0, y, 30.0, 25.0]].each do |foot|
        dxf_polyline(out,
                     [[foot[0], foot[1]], [foot[0] + foot[2], foot[1]],
                      [foot[0] + foot[2], foot[1] + foot[3]], [foot[0], foot[1] + foot[3]]],
                     'APPLIANCE_FEET', true)
      end
      display_x = x + FREESTANDING_FRIDGE_836_DISPLAY_X_MM
      display_y = y + FREESTANDING_FRIDGE_836_DISPLAY_Z_MM
      display_width = FREESTANDING_FRIDGE_836_DISPLAY_WIDTH_MM
      display_height = FREESTANDING_FRIDGE_836_DISPLAY_HEIGHT_MM
      dxf_polyline(out,
                   [[display_x, display_y], [display_x + display_width, display_y],
                    [display_x + display_width, display_y + display_height],
                    [display_x, display_y + display_height]],
                   'APPLIANCE_DISPLAY', true)
      dxf_line(out, display_x + 8.0, display_y + display_height * 0.52,
               display_x + display_width - 8.0, display_y + display_height * 0.52,
               'APPLIANCE_DISPLAY')
      dxf_text(out, display_x + 12.0, display_y + display_height - 42.0, 18.0, '03', 'APPLIANCE_DISPLAY')
      dxf_text(out, display_x + 7.0, display_y + 24.0, 18.0, '-18', 'APPLIANCE_DISPLAY')
    end

    def freestanding_fridge_top_freezer_700_block(rec, fmt)
      s = PX_PER_MM
      width = FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH_MM
      height = FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT_MM
      depth = FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH_MM
      fw = width * s
      fh = height * s
      sw = depth * s
      lm = 48
      tm = 16
      gap = 54
      fx = lm
      sx = fx + fw + gap
      px = sx + sw + gap
      y = tm

      out = []
      out << plan_tag(rec[:num], 12, 10) if rec[:num]
      out << view_label('FRONT - 460 L Top-Freezer Refrigerator', fx, tm - 10)
      out.concat(freestanding_fridge_top_freezer_700_front_svg(fx, y, s))
      out << dim_h(fx, fx + fw, y + fh + 20, fmt.call(width))
      out << dim_v(fx - 16, y, y + fh, fmt.call(height))

      out << view_label('SIDE', sx, tm - 10)
      out.concat(freestanding_fridge_top_freezer_700_side_svg(sx, y, s))
      out << dim_h(sx, sx + sw, y + fh + 20, fmt.call(depth))

      out << view_label('PLAN', px, tm - 10)
      out.concat(freestanding_fridge_top_freezer_700_plan_svg(px, y, s))
      out << dim_h(px, px + fw, y + depth * s + 20, fmt.call(width))
      out << dim_v(px - 16, y, y + depth * s, fmt.call(depth))

      { w: px + fw + 28, h: tm + [fh, depth * s].max + 50, svg: out.join("\n") }
    end

    def freestanding_fridge_top_freezer_700_front_svg(x, y, scale)
      width = FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH_MM * scale
      height = FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT_MM * scale
      seam_y = y + (height / scale - FREESTANDING_FRIDGE_TOP_FREEZER_700_SEAM_Z_MM) * scale
      freezer_y = y + (height / scale - FREESTANDING_FRIDGE_TOP_FREEZER_700_FREEZER_Z_MM - FREESTANDING_FRIDGE_TOP_FREEZER_700_FREEZER_HEIGHT_MM) * scale
      fridge_y = y + (height / scale - FREESTANDING_FRIDGE_TOP_FREEZER_700_FRIDGE_Z_MM - FREESTANDING_FRIDGE_TOP_FREEZER_700_FRIDGE_HEIGHT_MM) * scale
      out = [rectline(x, y, width, height)]
      out << %(<rect x="#{(x + 5 * scale).round(1)}" y="#{freezer_y.round(1)}" width="#{(width - 10 * scale).round(1)}" height="#{(FREESTANDING_FRIDGE_TOP_FREEZER_700_FREEZER_HEIGHT_MM * scale).round(1)}" rx="2" fill="#222427" stroke="#{LINE}" stroke-width="1"/>)
      out << %(<rect x="#{(x + 5 * scale).round(1)}" y="#{fridge_y.round(1)}" width="#{(width - 10 * scale).round(1)}" height="#{(FREESTANDING_FRIDGE_TOP_FREEZER_700_FRIDGE_HEIGHT_MM * scale).round(1)}" rx="2" fill="#222427" stroke="#{LINE}" stroke-width="1"/>)
      out << %(<rect x="#{(x + 5 * scale).round(1)}" y="#{(seam_y - 2 * scale).round(1)}" width="#{(width - 10 * scale).round(1)}" height="#{(18 * scale).round(1)}" fill="#8e9194" stroke="#{LINE}" stroke-width="0.7"/>)
      water_x = x + width / 2.0
      water_y = seam_y + 160 * scale
      out << %(<rect x="#{(water_x - 75 * scale).round(1)}" y="#{water_y.round(1)}" width="#{(150 * scale).round(1)}" height="#{(230 * scale).round(1)}" rx="3" fill="#111315" stroke="#{LINE}" stroke-width="0.9"/>)
      out << %(<rect x="#{(water_x - 37 * scale).round(1)}" y="#{(water_y + 185 * scale).round(1)}" width="#{(74 * scale).round(1)}" height="#{(35 * scale).round(1)}" rx="2" fill="#c8cbcc" stroke="#{LINE}" stroke-width="0.7"/>)
      display_x = water_x - 39 * scale
      display_y = y + 180 * scale
      out << %(<rect x="#{display_x.round(1)}" y="#{display_y.round(1)}" width="#{(78 * scale).round(1)}" height="#{(128 * scale).round(1)}" rx="2" fill="#080a0c" stroke="#747a7e" stroke-width="0.8"/>)
      out << %(<text x="#{water_x.round(1)}" y="#{(display_y + 47 * scale).round(1)}" font-size="#{[6 * scale, 5].max.round(1)}" text-anchor="middle" fill="#ccebed">3°</text>)
      out << %(<line x1="#{(display_x + 18 * scale).round(1)}" y1="#{(display_y + 89 * scale).round(1)}" x2="#{(display_x + 60 * scale).round(1)}" y2="#{(display_y + 89 * scale).round(1)}" stroke="#7ec8d1" stroke-width="0.7"/>)
      out << %(<circle cx="#{(x + width - 34 * scale).round(1)}" cy="#{(y + 25 * scale).round(1)}" r="#{[7 * scale, 2].max.round(1)}" fill="#747a7e"/>)
      out
    end

    def freestanding_fridge_top_freezer_700_side_svg(x, y, scale)
      depth = FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH_MM * scale
      height = FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT_MM * scale
      seam_y = y + (height / scale - FREESTANDING_FRIDGE_TOP_FREEZER_700_SEAM_Z_MM) * scale
      [
        rectline(x, y, depth, height),
        %(<line x1="#{x.round(1)}" y1="#{seam_y.round(1)}" x2="#{(x + depth).round(1)}" y2="#{seam_y.round(1)}" stroke="#{LINE}" stroke-width="1"/>),
        %(<line x1="#{(x + 70 * scale).round(1)}" y1="#{y.round(1)}" x2="#{(x + 70 * scale).round(1)}" y2="#{(y + height - 23 * scale).round(1)}" stroke="#{LINE}" stroke-width="1"/>),
        %(<rect x="#{(x + 115 * scale).round(1)}" y="#{(y + 70 * scale).round(1)}" width="#{(470 * scale).round(1)}" height="#{(230 * scale).round(1)}" fill="#16181a" stroke="none"/>),
        %(<rect x="#{(x + 46 * scale).round(1)}" y="#{(y + height - 23 * scale).round(1)}" width="#{(30 * scale).round(1)}" height="#{(18 * scale).round(1)}" fill="#0b0c0d" stroke="#{LINE}" stroke-width="0.7"/>)
      ]
    end

    def freestanding_fridge_top_freezer_700_plan_svg(x, y, scale)
      width = FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH_MM * scale
      depth = FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH_MM * scale
      door_return = 70.0 * scale
      [
        rectline(x, y, width, depth),
        %(<line x1="#{x.round(1)}" y1="#{(y + door_return).round(1)}" x2="#{(x + width).round(1)}" y2="#{(y + door_return).round(1)}" stroke="#{LINE}" stroke-width="0.9"/>),
        %(<line x1="#{(x + width / 2.0).round(1)}" y1="#{y.round(1)}" x2="#{(x + width / 2.0).round(1)}" y2="#{(y + door_return).round(1)}" stroke="#747a7e" stroke-width="1.2"/>)
      ]
    end

    def freestanding_fridge_top_freezer_700_dimensions_match?(record)
      tolerance = 0.5
      (record[:w].to_f - FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH_MM).abs <= tolerance &&
        (record[:h].to_f - FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT_MM).abs <= tolerance &&
        (record[:d].to_f - FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH_MM).abs <= tolerance
    end

    def freestanding_fridge_top_freezer_700_plan_segments(record)
      width = record[:w].to_f
      depth = record[:d].to_f
      return [] if width <= 0 || depth <= 0

      door_return = [70.0, depth].min
      [
        island_local_line(record, 0.0, door_return, width, door_return),
        island_local_line(record, width / 2.0, 0.0, width / 2.0, door_return)
      ].compact
    end

    def freestanding_fridge_top_freezer_700_plan_overlay(record, w2p)
      freestanding_fridge_top_freezer_700_plan_segments(record).map do |edge|
        a = w2p.call(edge[0][0], edge[0][1])
        b = w2p.call(edge[1][0], edge[1][1])
        %(<line x1="#{a[0].round(1)}" y1="#{a[1].round(1)}" x2="#{b[0].round(1)}" y2="#{b[1].round(1)}" stroke="#{LINE}" stroke-width="0.9"/>)
      end
    end

    def dxf_freestanding_fridge_top_freezer_700_elevation(out, x, y)
      width = FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH_MM
      freezer_y = y + FREESTANDING_FRIDGE_TOP_FREEZER_700_FREEZER_Z_MM
      fridge_y = y + FREESTANDING_FRIDGE_TOP_FREEZER_700_FRIDGE_Z_MM
      dxf_polyline(out,
                   [[x, fridge_y], [x + width, fridge_y],
                    [x + width, fridge_y + FREESTANDING_FRIDGE_TOP_FREEZER_700_FRIDGE_HEIGHT_MM],
                    [x, fridge_y + FREESTANDING_FRIDGE_TOP_FREEZER_700_FRIDGE_HEIGHT_MM]],
                   'APPLIANCE_DOORS', true)
      dxf_polyline(out,
                   [[x, freezer_y], [x + width, freezer_y],
                    [x + width, freezer_y + FREESTANDING_FRIDGE_TOP_FREEZER_700_FREEZER_HEIGHT_MM],
                    [x, freezer_y + FREESTANDING_FRIDGE_TOP_FREEZER_700_FREEZER_HEIGHT_MM]],
                   'APPLIANCE_DOORS', true)
      dxf_polyline(out,
                   [[x, y + FREESTANDING_FRIDGE_TOP_FREEZER_700_SEAM_Z_MM],
                    [x + width, y + FREESTANDING_FRIDGE_TOP_FREEZER_700_SEAM_Z_MM],
                    [x + width, y + FREESTANDING_FRIDGE_TOP_FREEZER_700_SEAM_Z_MM + 18.0],
                    [x, y + FREESTANDING_FRIDGE_TOP_FREEZER_700_SEAM_Z_MM + 18.0]],
                   'APPLIANCE_HANDLE_RAIL', true)
      dxf_polyline(out,
                   [[x + 275.0, y + 850.0], [x + 425.0, y + 850.0],
                    [x + 425.0, y + 1080.0], [x + 275.0, y + 1080.0]],
                   'APPLIANCE_WATER_DISPENSER', true)
      dxf_polyline(out,
                   [[x + 311.0, y + 1570.0], [x + 389.0, y + 1570.0],
                    [x + 389.0, y + 1698.0], [x + 311.0, y + 1698.0]],
                   'APPLIANCE_DISPLAY', true)
      dxf_text(out, x + 345.0, y + 1640.0, 18.0, '3', 'APPLIANCE_DISPLAY')
    end

    def freestanding_fridge_bottom_freezer_595_front_svg(x, y, scale)
      out = [rectline(x, y, 595 * scale, 1900 * scale)]
      gradient_id = 'bottom-freezer-' + [x, y, scale].join('-').gsub(/[^a-zA-Z0-9-]/, '_')
      out << %(<defs><linearGradient id="#{gradient_id}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#11161c"/><stop offset="0.55" stop-color="#343a42"/><stop offset="1" stop-color="#89939a"/></linearGradient></defs>)
      [[853, 1039, "url(##{gradient_id})"], [32, 805, '#929ea1']].each do |z, height, fill|
        top = y + (1900 - z - height) * scale
        out << %(<rect x="#{(x + 6 * scale).round(2)}" y="#{top.round(2)}" width="#{(583 * scale).round(2)}" height="#{(height * scale).round(2)}" rx="1" fill="#{fill}" stroke="#252a2d" stroke-width="0.6"/>)
      end
      out << %(<line x1="#{(x + 12 * scale).round(2)}" y1="#{(y + 1058 * scale).round(2)}" x2="#{(x + 583 * scale).round(2)}" y2="#{(y + 1058 * scale).round(2)}" stroke="#a4afb2" stroke-width="0.8"/>)
      [1507, 1557, 1613, 1670].each do |z|
        out << %(<line x1="#{(x + 284 * scale).round(2)}" y1="#{(y + (1900 - z) * scale).round(2)}" x2="#{(x + 311 * scale).round(2)}" y2="#{(y + (1900 - z) * scale).round(2)}" stroke="#899396" stroke-width="0.5"/>)
      end
      out
    end

    def freestanding_fridge_bottom_freezer_595_side_svg(x, y, scale)
      [rectline(x, y, 650 * scale, 1900 * scale),
       %(<line x1="#{(x + 64 * scale).round(2)}" y1="#{y.round(2)}" x2="#{(x + 64 * scale).round(2)}" y2="#{(y + 1875 * scale).round(2)}" stroke="#{LINE}" stroke-width="0.8"/>)]
    end

    def freestanding_fridge_bottom_freezer_595_plan_svg(x, y, scale)
      [rectline(x, y, 595 * scale, 650 * scale),
       %(<line x1="#{x.round(2)}" y1="#{(y + 64 * scale).round(2)}" x2="#{(x + 595 * scale).round(2)}" y2="#{(y + 64 * scale).round(2)}" stroke="#{LINE}" stroke-width="0.8"/>)]
    end

    def freestanding_fridge_bottom_freezer_595_block(rec, fmt)
      scale = PX_PER_MM
      x = 48
      y = 16
      side_x = x + 595 * scale + 54
      plan_x = side_x + 650 * scale + 54
      out = [view_label('FRONT - 330 L Grey Glass Bottom-Freezer Refrigerator', x, 6)]
      out.concat(freestanding_fridge_bottom_freezer_595_front_svg(x, y, scale))
      out << dim_h(x, x + 595 * scale, y + 1900 * scale + 20, fmt.call(595))
      out << dim_v(x - 16, y, y + 1900 * scale, fmt.call(1900))
      out << view_label('SIDE', side_x, 6)
      out.concat(freestanding_fridge_bottom_freezer_595_side_svg(side_x, y, scale))
      out << dim_h(side_x, side_x + 650 * scale, y + 1900 * scale + 20, fmt.call(650))
      out << view_label('PLAN', plan_x, 6)
      out.concat(freestanding_fridge_bottom_freezer_595_plan_svg(plan_x, y, scale))
      out << dim_h(plan_x, plan_x + 595 * scale, y + 650 * scale + 20, fmt.call(595))
      { w: plan_x + 595 * scale + 28, h: y + 1900 * scale + 50, svg: out.join("\n") }
    end

    def freestanding_fridge_bottom_freezer_595_plan_segments(record)
      [island_local_line(record, 0, 64, 595, 64)].compact
    end

    def freestanding_fridge_bottom_freezer_595_plan_overlay(record, w2p)
      freestanding_fridge_bottom_freezer_595_plan_segments(record).map do |edge|
        a = w2p.call(edge[0][0], edge[0][1])
        b = w2p.call(edge[1][0], edge[1][1])
        %(<line x1="#{a[0].round(1)}" y1="#{a[1].round(1)}" x2="#{b[0].round(1)}" y2="#{b[1].round(1)}" stroke="#{LINE}" stroke-width="0.9"/>)
      end
    end

    def dxf_freestanding_fridge_bottom_freezer_595_elevation(out, x, y)
      [[32, 805], [853, 1039]].each do |z, height|
        dxf_polyline(out, [[x + 6, y + z], [x + 589, y + z],
                          [x + 589, y + z + height], [x + 6, y + z + height]],
                     'APPLIANCE_DOORS', true)
      end
      dxf_line(out, x + 12, y + 842, x + 583, y + 842, 'APPLIANCE_HANDLE_RAIL')
    end

    def freestanding_cooker_600_block(rec, fmt)
      scale = PX_PER_MM
      width = FREESTANDING_COOKER_600_WIDTH_MM
      height = FREESTANDING_COOKER_600_HEIGHT_MM
      depth = FREESTANDING_COOKER_600_DEPTH_MM
      front_projection = 58.0
      fw = width * scale
      fh = height * scale
      side_width = (depth + front_projection) * scale
      left = 48
      top = 16
      gap = 54
      front_x = left
      side_x = front_x + fw + gap
      plan_x = side_x + side_width + gap
      y = top

      out = []
      out << plan_tag(rec[:num], 12, 10) if rec[:num]
      out << view_label('FRONT - FREESTANDING COOKER 600', front_x, top - 10)
      out.concat(freestanding_cooker_600_front_svg(front_x, y, scale))
      out << dim_h(front_x, front_x + fw, y + fh + 20, fmt.call(width))
      out << dim_v(front_x - 16, y, y + fh, fmt.call(height))

      out << view_label('SIDE', side_x, top - 10)
      out.concat(freestanding_cooker_600_side_svg(side_x, y, scale))
      body_side_x = side_x + front_projection * scale
      out << dim_h(body_side_x, body_side_x + depth * scale,
                   y + fh + 20, fmt.call(depth))

      out << view_label('PLAN', plan_x, top - 10)
      out.concat(freestanding_cooker_600_plan_svg(plan_x, y, scale))
      out << dim_h(plan_x, plan_x + fw, y + depth * scale + 20,
                   fmt.call(width))
      out << dim_v(plan_x - 16, y, y + depth * scale, fmt.call(depth))

      { w: plan_x + fw + 28,
        h: top + [fh, depth * scale].max + 50,
        svg: out.join("\n") }
    end

    def freestanding_cooker_600_front_svg(x, y, scale)
      width = FREESTANDING_COOKER_600_WIDTH_MM * scale
      height = FREESTANDING_COOKER_600_HEIGHT_MM * scale
      control_y = y + (FREESTANDING_COOKER_600_HEIGHT_MM -
        FREESTANDING_COOKER_600_CONTROL_Z_MM -
        FREESTANDING_COOKER_600_CONTROL_HEIGHT_MM) * scale
      control_h = FREESTANDING_COOKER_600_CONTROL_HEIGHT_MM * scale
      door_y = y + (FREESTANDING_COOKER_600_HEIGHT_MM -
        FREESTANDING_COOKER_600_DOOR_Z_MM -
        FREESTANDING_COOKER_600_DOOR_HEIGHT_MM) * scale
      door_h = FREESTANDING_COOKER_600_DOOR_HEIGHT_MM * scale
      drawer_y = y + (FREESTANDING_COOKER_600_HEIGHT_MM -
        FREESTANDING_COOKER_600_DRAWER_Z_MM -
        FREESTANDING_COOKER_600_DRAWER_HEIGHT_MM) * scale
      drawer_h = FREESTANDING_COOKER_600_DRAWER_HEIGHT_MM * scale
      window_y = y + (FREESTANDING_COOKER_600_HEIGHT_MM - 672.0) * scale
      handle_y = y + (FREESTANDING_COOKER_600_HEIGHT_MM - 699.0) * scale

      out = [rectline(x, y, width, height)]
      out << %(<rect x="#{x.round(1)}" y="#{control_y.round(1)}" width="#{width.round(1)}" height="#{control_h.round(1)}" rx="1.5" fill="#42474b" stroke="#{LINE}" stroke-width="1"/>)
      screen_x = x + 204.0 * scale
      screen_y = control_y + 20.0 * scale
      screen_w = 192.0 * scale
      screen_h = 64.0 * scale
      out << %(<rect x="#{screen_x.round(1)}" y="#{screen_y.round(1)}" width="#{screen_w.round(1)}" height="#{screen_h.round(1)}" rx="2" fill="#111827" stroke="#{LINE}" stroke-width="0.8"/>)
      %w[#db8b37 #71a94d #2e8bad #775a9b].each_with_index do |fill, index|
        out << %(<rect x="#{(screen_x + (14.0 + index * 43.0) * scale).round(1)}" y="#{(screen_y + 17.0 * scale).round(1)}" width="#{(28.0 * scale).round(1)}" height="#{(25.0 * scale).round(1)}" rx="1" fill="#{fill}" stroke="none"/>)
      end
      [92.0, 158.0, 442.0, 508.0].each do |offset|
        cx = x + offset * scale
        cy = control_y + 52.0 * scale
        radius = [19.0 * scale, 2.4].max
        out << %(<circle cx="#{cx.round(1)}" cy="#{cy.round(1)}" r="#{radius.round(1)}" fill="#777d81" stroke="#{LINE}" stroke-width="0.8"/>)
        out << %(<line x1="#{cx.round(1)}" y1="#{(cy - radius * 0.72).round(1)}" x2="#{cx.round(1)}" y2="#{cy.round(1)}" stroke="#f3f4f6" stroke-width="0.8"/>)
      end

      out << %(<rect x="#{(x + 24.0 * scale).round(1)}" y="#{door_y.round(1)}" width="#{(552.0 * scale).round(1)}" height="#{door_h.round(1)}" rx="1.5" fill="#34383b" stroke="#{LINE}" stroke-width="1"/>)
      out << %(<rect x="#{(x + 66.0 * scale).round(1)}" y="#{window_y.round(1)}" width="#{(468.0 * scale).round(1)}" height="#{(384.0 * scale).round(1)}" rx="1.5" fill="#101827" stroke="#59616a" stroke-width="0.8"/>)
      out << %(<rect x="#{(x + 54.0 * scale).round(1)}" y="#{handle_y.round(1)}" width="#{(492.0 * scale).round(1)}" height="#{[18.0 * scale, 2.0].max.round(1)}" rx="2" fill="#666c70" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<circle cx="#{(x + 300.0 * scale).round(1)}" cy="#{(window_y + 192.0 * scale).round(1)}" r="#{[55.0 * scale, 3.0].max.round(1)}" fill="none" stroke="#7b848c" stroke-width="0.8"/>)
      5.times do |index|
        rack_y = window_y + (72.0 + index * 55.0) * scale
        out << %(<line x1="#{(x + 90.0 * scale).round(1)}" y1="#{rack_y.round(1)}" x2="#{(x + 510.0 * scale).round(1)}" y2="#{rack_y.round(1)}" stroke="#828a90" stroke-width="0.6"/>)
      end

      out << %(<rect x="#{(x + 20.0 * scale).round(1)}" y="#{drawer_y.round(1)}" width="#{(560.0 * scale).round(1)}" height="#{drawer_h.round(1)}" rx="1.5" fill="#42474a" stroke="#{LINE}" stroke-width="1"/>)
      out << %(<rect x="#{(x + 268.0 * scale).round(1)}" y="#{(drawer_y + 74.0 * scale).round(1)}" width="#{(64.0 * scale).round(1)}" height="#{[28.0 * scale, 2.5].max.round(1)}" rx="1" fill="#1d2225" stroke="#777d80" stroke-width="0.7"/>)
      foot_y = y + (FREESTANDING_COOKER_600_HEIGHT_MM - 18.0) * scale
      [42.0, 528.0].each do |offset|
        out << %(<rect x="#{(x + offset * scale).round(1)}" y="#{foot_y.round(1)}" width="#{(30.0 * scale).round(1)}" height="#{(18.0 * scale).round(1)}" rx="1" fill="#858a8d" stroke="#{LINE}" stroke-width="0.7"/>)
      end

      deck_h = [18.0 * scale, 2.2].max
      out << %(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{width.round(1)}" height="#{deck_h.round(1)}" fill="#b8bcbd" stroke="#{LINE}" stroke-width="0.9"/>)
      [[18.0, 294.0], [306.0, 582.0]].each do |span|
        out << %(<rect x="#{(x + span[0] * scale).round(1)}" y="#{(y + 2.0 * scale).round(1)}" width="#{((span[1] - span[0]) * scale).round(1)}" height="#{[13.0 * scale, 1.8].max.round(1)}" fill="none" stroke="#25292c" stroke-width="1.2"/>)
      end
      out
    end

    def freestanding_cooker_600_side_svg(x, y, scale)
      body_x = x + 58.0 * scale
      depth = FREESTANDING_COOKER_600_DEPTH_MM * scale
      height = FREESTANDING_COOKER_600_HEIGHT_MM * scale
      out = [rectline(body_x, y, depth, height)]
      control_y = y + 78.0 * scale
      out << %(<rect x="#{(body_x - 42.0 * scale).round(1)}" y="#{control_y.round(1)}" width="#{(42.0 * scale).round(1)}" height="#{(106.0 * scale).round(1)}" fill="#42474b" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<rect x="#{x.round(1)}" y="#{(y + 201.0 * scale).round(1)}" width="#{(58.0 * scale).round(1)}" height="#{[18.0 * scale, 2.0].max.round(1)}" fill="#666c70" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<line x1="#{body_x.round(1)}" y1="#{(y + 664.0 * scale).round(1)}" x2="#{(body_x + depth).round(1)}" y2="#{(y + 664.0 * scale).round(1)}" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<rect x="#{(body_x + 572.0 * scale).round(1)}" y="#{(y - 16.0 * scale).round(1)}" width="#{(20.0 * scale).round(1)}" height="#{(16.0 * scale).round(1)}" fill="#aeb2b3" stroke="#{LINE}" stroke-width="0.8"/>)
      out
    end

    def freestanding_cooker_600_plan_svg(x, y, scale)
      width = FREESTANDING_COOKER_600_WIDTH_MM * scale
      depth = FREESTANDING_COOKER_600_DEPTH_MM * scale
      out = [rectline(x, y, width, depth)]
      [[18.0, 32.0, 276.0, 522.0],
       [306.0, 32.0, 276.0, 522.0]].each do |rect|
        out << %(<rect x="#{(x + rect[0] * scale).round(1)}" y="#{(y + rect[1] * scale).round(1)}" width="#{(rect[2] * scale).round(1)}" height="#{(rect[3] * scale).round(1)}" fill="none" stroke="#{LINE}" stroke-width="0.8"/>)
      end
      [[162.0, 170.0, 50.0], [444.0, 170.0, 25.0],
       [162.0, 420.0, 36.0], [444.0, 420.0, 36.0]].each do |burner|
        out << %(<circle cx="#{(x + burner[0] * scale).round(1)}" cy="#{(y + burner[1] * scale).round(1)}" r="#{[burner[2] * scale, 2.0].max.round(1)}" fill="none" stroke="#{LINE}" stroke-width="0.8"/>)
      end
      out << %(<line x1="#{x.round(1)}" y1="#{(y + 572.0 * scale).round(1)}" x2="#{(x + width).round(1)}" y2="#{(y + 572.0 * scale).round(1)}" stroke="#{LINE}" stroke-width="0.9"/>)
      out
    end

    def freestanding_cooker_600_dimensions_match?(record)
      tolerance = 0.5
      (record[:w].to_f - FREESTANDING_COOKER_600_WIDTH_MM).abs <= tolerance &&
        (record[:h].to_f - FREESTANDING_COOKER_600_HEIGHT_MM).abs <= tolerance &&
        (record[:d].to_f - FREESTANDING_COOKER_600_DEPTH_MM).abs <= tolerance
    end

    def freestanding_cooker_600_plan_segments(record)
      width = record[:w].to_f
      depth = record[:d].to_f
      return [] if width <= 0 || depth <= 0

      lines = [
        [0.0, 572.0, width, 572.0],
        [18.0, 32.0, 18.0, 554.0],
        [294.0, 32.0, 294.0, 554.0],
        [306.0, 32.0, 306.0, 554.0],
        [582.0, 32.0, 582.0, 554.0]
      ]
      lines.map do |line|
        island_local_line(record, line[0], line[1], line[2], line[3])
      end.compact
    end

    def freestanding_cooker_600_plan_overlay(record, w2p)
      freestanding_cooker_600_plan_segments(record).map do |edge|
        a = w2p.call(edge[0][0], edge[0][1])
        b = w2p.call(edge[1][0], edge[1][1])
        %(<line x1="#{a[0].round(1)}" y1="#{a[1].round(1)}" x2="#{b[0].round(1)}" y2="#{b[1].round(1)}" stroke="#{LINE}" stroke-width="0.9"/>)
      end
    end

    def dxf_freestanding_cooker_600_elevation(out, x, y)
      width = FREESTANDING_COOKER_600_WIDTH_MM
      dxf_polyline(
        out,
        [[x, y + FREESTANDING_COOKER_600_CONTROL_Z_MM],
         [x + width, y + FREESTANDING_COOKER_600_CONTROL_Z_MM],
         [x + width, y + FREESTANDING_COOKER_600_CONTROL_Z_MM +
          FREESTANDING_COOKER_600_CONTROL_HEIGHT_MM],
         [x, y + FREESTANDING_COOKER_600_CONTROL_Z_MM +
          FREESTANDING_COOKER_600_CONTROL_HEIGHT_MM]],
        'APPLIANCE_CONTROLS', true
      )
      dxf_polyline(
        out,
        [[x + 24.0, y + FREESTANDING_COOKER_600_DOOR_Z_MM],
         [x + 576.0, y + FREESTANDING_COOKER_600_DOOR_Z_MM],
         [x + 576.0, y + FREESTANDING_COOKER_600_DOOR_Z_MM +
          FREESTANDING_COOKER_600_DOOR_HEIGHT_MM],
         [x + 24.0, y + FREESTANDING_COOKER_600_DOOR_Z_MM +
          FREESTANDING_COOKER_600_DOOR_HEIGHT_MM]],
        'APPLIANCE_DOOR', true
      )
      dxf_polyline(
        out,
        [[x + 66.0, y + 288.0], [x + 534.0, y + 288.0],
         [x + 534.0, y + 672.0], [x + 66.0, y + 672.0]],
        'APPLIANCE_GLASS', true
      )
      dxf_polyline(
        out,
        [[x + 20.0, y + FREESTANDING_COOKER_600_DRAWER_Z_MM],
         [x + 580.0, y + FREESTANDING_COOKER_600_DRAWER_Z_MM],
         [x + 580.0, y + FREESTANDING_COOKER_600_DRAWER_Z_MM +
          FREESTANDING_COOKER_600_DRAWER_HEIGHT_MM],
         [x + 20.0, y + FREESTANDING_COOKER_600_DRAWER_Z_MM +
          FREESTANDING_COOKER_600_DRAWER_HEIGHT_MM]],
        'APPLIANCE_STORAGE', true
      )
      dxf_polyline(
        out,
        [[x + 204.0, y + 736.0], [x + 396.0, y + 736.0],
         [x + 396.0, y + 800.0], [x + 204.0, y + 800.0]],
        'APPLIANCE_DISPLAY', true
      )
      [92.0, 158.0, 442.0, 508.0].each do |offset|
        dxf_circle(out, x + offset, y + 768.0, 19.0, 'APPLIANCE_CONTROLS')
      end
      dxf_line(out, x + 54.0, y + 690.0,
               x + 546.0, y + 690.0, 'APPLIANCE_HANDLE')
      dxf_line(out, x, y + 882.0,
               x + width, y + 882.0, 'APPLIANCE_COOKTOP')
    end

    # Fixed 10 kg front-load washing machine. The overall 600 x 850 x 659 mm
    # envelope and installation clearances are published product data. Facade
    # details are a neutral Kitchen Crafter representation and utility outlet positions are
    # intentionally not invented.
    def freestanding_washing_machine_600_block(rec, fmt)
      scale = PX_PER_MM
      width = FREESTANDING_WASHING_MACHINE_600_WIDTH_MM
      height = FREESTANDING_WASHING_MACHINE_600_HEIGHT_MM
      depth = FREESTANDING_WASHING_MACHINE_600_DEPTH_MM
      side = FREESTANDING_WASHING_MACHINE_600_SIDE_CLEARANCE_MM
      rear = FREESTANDING_WASHING_MACHINE_600_REAR_CLEARANCE_MM
      open_left = FREESTANDING_WASHING_MACHINE_600_OPEN_LEFT_MM
      open_front = FREESTANDING_WASHING_MACHINE_600_OPEN_FRONT_MM
      front_width = width * scale
      front_height = height * scale
      side_width = (depth + rear) * scale
      left = 48
      top = 16
      gap = 54
      front_x = left
      side_x = front_x + front_width + gap
      plan_x = side_x + side_width + gap + open_left * scale
      plan_y = top + open_front * scale
      plan_left = plan_x - open_left * scale

      out = []
      out << plan_tag(rec[:num], 12, 10) if rec[:num]
      out << view_label('FRONT - FREESTANDING FRONT-LOAD WASHING MACHINE',
                        front_x, top - 10)
      out.concat(freestanding_washing_machine_600_front_svg(
                   front_x, top, scale
                 ))
      out << dim_h(front_x, front_x + front_width,
                   top + front_height + 20, fmt.call(width))
      out << dim_v(front_x - 16, top, top + front_height, fmt.call(height))

      out << view_label('SIDE / REAR SERVICE CLEARANCE', side_x, top - 10)
      out.concat(freestanding_washing_machine_600_side_svg(side_x, top, scale))
      out << dim_h(side_x, side_x + depth * scale,
                   top + front_height + 20, fmt.call(depth))
      out << dim_h(side_x + depth * scale,
                   side_x + (depth + rear) * scale,
                   top + front_height + 38, "MIN #{fmt.call(rear)}")

      out << view_label('PLAN / FULL-OPEN DOOR ENVELOPE', plan_left, top - 10)
      out.concat(freestanding_washing_machine_600_plan_svg(
                   plan_x, plan_y, scale
                 ))
      out << dim_h(plan_x, plan_x + front_width,
                   plan_y + (depth + rear) * scale + 20, fmt.call(width))
      out << dim_v(plan_x + (width + side) * scale + 16,
                   plan_y, plan_y + depth * scale, fmt.call(depth))

      note_y = top + front_height + 50
      out << %(<text x="#{front_x}" y="#{note_y.round(1)}" font-size="7" fill="#59616a">SERVICES: electrical + cold-water inlet + drain; exact outlet coordinates are not published - coordinate and verify on site.</text>)
      out << %(<text x="#{front_x}" y="#{(note_y + 13).round(1)}" font-size="7" fill="#9a5b0b">INSTALL: minimum #{side.to_i} mm each side, #{FREESTANDING_WASHING_MACHINE_600_TOP_CLEARANCE_MM.to_i} mm above and #{rear.to_i} mm behind; retain full #{FREESTANDING_WASHING_MACHINE_600_DOOR_OPEN_DEGREES.to_i}° door access.</text>)

      right = plan_x + (width + side) * scale + 36
      plan_bottom = plan_y + (depth + rear) * scale + 48
      { w: right,
        h: [note_y + 22, plan_bottom].max,
        svg: out.join("\n") }
    end

    def freestanding_washing_machine_600_front_svg(x, y, scale)
      width = FREESTANDING_WASHING_MACHINE_600_WIDTH_MM * scale
      height = FREESTANDING_WASHING_MACHINE_600_HEIGHT_MM * scale
      control_y = y + (FREESTANDING_WASHING_MACHINE_600_HEIGHT_MM -
        FREESTANDING_WASHING_MACHINE_600_CONTROL_Z_MM -
        FREESTANDING_WASHING_MACHINE_600_CONTROL_HEIGHT_MM) * scale
      control_h =
        FREESTANDING_WASHING_MACHINE_600_CONTROL_HEIGHT_MM * scale
      control_bottom = control_y + control_h
      door_cx = x +
        FREESTANDING_WASHING_MACHINE_600_DOOR_CENTER_X_MM * scale
      door_cy = y + (FREESTANDING_WASHING_MACHINE_600_HEIGHT_MM -
        FREESTANDING_WASHING_MACHINE_600_DOOR_CENTER_Z_MM) * scale
      outer_radius = [FREESTANDING_WASHING_MACHINE_600_DOOR_OUTER_RADIUS_MM *
        scale, 5.0].max
      glass_radius = [FREESTANDING_WASHING_MACHINE_600_DOOR_GLASS_RADIUS_MM *
        scale, 4.0].max

      out = []
      out << %(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{width.round(1)}" height="#{height.round(1)}" rx="2" fill="#f8f8f6" stroke="#{LINE}" stroke-width="1.2"/>)
      out << %(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{width.round(1)}" height="#{[24.0 * scale, 2.5].max.round(1)}" rx="1.5" fill="#f1f2f0" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<path d="M #{x.round(1)} #{control_bottom.round(1)} C #{(x + 165.0 * scale).round(1)} #{(control_bottom + 3.0 * scale).round(1)}, #{(x + 420.0 * scale).round(1)} #{(control_bottom - 3.0 * scale).round(1)}, #{(x + width).round(1)} #{control_bottom.round(1)}" fill="none" stroke="#{LINE}" stroke-width="0.85"/>)

      drawer_x = x + 25.0 * scale
      drawer_y = control_y + 23.0 * scale
      drawer_w = 222.0 * scale
      drawer_h = 72.0 * scale
      out << %(<rect x="#{drawer_x.round(1)}" y="#{drawer_y.round(1)}" width="#{drawer_w.round(1)}" height="#{drawer_h.round(1)}" rx="1.5" fill="#f4f4f2" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<path d="M #{(drawer_x + 78.0 * scale).round(1)} #{(drawer_y + drawer_h - 8.0 * scale).round(1)} Q #{(drawer_x + drawer_w / 2.0).round(1)} #{(drawer_y + drawer_h + 1.0 * scale).round(1)} #{(drawer_x + drawer_w - 78.0 * scale).round(1)} #{(drawer_y + drawer_h - 8.0 * scale).round(1)}" fill="none" stroke="#8f969b" stroke-width="0.7"/>)
      # Neutral mark: geometric only, with no third-party wordmark or SKU.
      3.times do |index|
        mark_y = drawer_y + (18.0 + index * 7.0) * scale
        out << %(<line x1="#{(drawer_x + 18.0 * scale).round(1)}" y1="#{mark_y.round(1)}" x2="#{(drawer_x + (38.0 + index * 4.0) * scale).round(1)}" y2="#{mark_y.round(1)}" stroke="#7d858b" stroke-width="0.65"/>)
      end

      knob_cx = x + 300.0 * scale
      knob_cy = control_y + 60.0 * scale
      knob_r = [29.0 * scale, 3.8].max
      out << %(<circle cx="#{knob_cx.round(1)}" cy="#{knob_cy.round(1)}" r="#{knob_r.round(1)}" fill="#f5f5f3" stroke="#{LINE}" stroke-width="1"/>)
      out << %(<line x1="#{knob_cx.round(1)}" y1="#{(knob_cy - knob_r + 1).round(1)}" x2="#{knob_cx.round(1)}" y2="#{(knob_cy - knob_r * 0.42).round(1)}" stroke="#4f5961" stroke-width="1"/>)
      9.times do |index|
        angle = (-130.0 + index * 32.5) * Math::PI / 180.0
        x1 = knob_cx + Math.cos(angle) * (knob_r + 2.2)
        y1 = knob_cy + Math.sin(angle) * (knob_r + 2.2)
        x2 = knob_cx + Math.cos(angle) * (knob_r + 4.6)
        y2 = knob_cy + Math.sin(angle) * (knob_r + 4.6)
        out << %(<line x1="#{x1.round(1)}" y1="#{y1.round(1)}" x2="#{x2.round(1)}" y2="#{y2.round(1)}" stroke="#8b9297" stroke-width="0.55"/>)
      end

      panel_x = x + 351.0 * scale
      panel_y = control_y + 22.0 * scale
      panel_w = 224.0 * scale
      panel_h = 76.0 * scale
      out << %(<rect x="#{panel_x.round(1)}" y="#{panel_y.round(1)}" width="#{panel_w.round(1)}" height="#{panel_h.round(1)}" rx="2" fill="#20282e" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<text x="#{(panel_x + 93.0 * scale).round(1)}" y="#{(panel_y + 31.0 * scale).round(1)}" font-size="6" text-anchor="middle" fill="#e5f4ff">0:15</text>)
      5.times do |index|
        button_x = panel_x + (26.0 + index * 39.0) * scale
        out << %(<circle cx="#{button_x.round(1)}" cy="#{(panel_y + 57.0 * scale).round(1)}" r="#{[5.2 * scale, 1.4].max.round(1)}" fill="none" stroke="#c7d2d9" stroke-width="0.55"/>)
      end
      [36.0, 184.0].each do |offset|
        out << %(<rect x="#{(panel_x + offset * scale).round(1)}" y="#{(panel_y + 65.0 * scale).round(1)}" width="#{(30.0 * scale).round(1)}" height="#{[3.0 * scale, 1.0].max.round(1)}" rx="1" fill="#d5dde1" stroke="none"/>)
      end

      out << %(<circle cx="#{door_cx.round(1)}" cy="#{door_cy.round(1)}" r="#{outer_radius.round(1)}" fill="#f8f8f5" stroke="#{LINE}" stroke-width="1.2"/>)
      out << %(<circle cx="#{door_cx.round(1)}" cy="#{door_cy.round(1)}" r="#{(outer_radius * 0.86).round(1)}" fill="#172028" stroke="#414c54" stroke-width="1"/>)
      out << %(<circle cx="#{door_cx.round(1)}" cy="#{door_cy.round(1)}" r="#{glass_radius.round(1)}" fill="#263640" stroke="#101820" stroke-width="1"/>)
      out << %(<ellipse cx="#{(door_cx - 22.0 * scale).round(1)}" cy="#{(door_cy - 25.0 * scale).round(1)}" rx="#{[74.0 * scale, 5.0].max.round(1)}" ry="#{[39.0 * scale, 3.0].max.round(1)}" fill="#7f9bab" fill-opacity="0.18" transform="rotate(-22 #{door_cx.round(1)} #{door_cy.round(1)})"/>)
      out << %(<path d="M #{(door_cx - 93.0 * scale).round(1)} #{(door_cy + 60.0 * scale).round(1)} Q #{door_cx.round(1)} #{(door_cy + 112.0 * scale).round(1)} #{(door_cx + 93.0 * scale).round(1)} #{(door_cy + 60.0 * scale).round(1)}" fill="none" stroke="#91a5af" stroke-width="0.7" opacity="0.7"/>)
      out << %(<circle cx="#{(door_cx - outer_radius + 9.0 * scale).round(1)}" cy="#{door_cy.round(1)}" r="#{[12.0 * scale, 1.8].max.round(1)}" fill="#c8cdd0" stroke="#{LINE}" stroke-width="0.7"/>)
      out << %(<rect x="#{(door_cx + outer_radius - 22.0 * scale).round(1)}" y="#{(door_cy - 20.0 * scale).round(1)}" width="#{[8.0 * scale, 1.5].max.round(1)}" height="#{(40.0 * scale).round(1)}" rx="1" fill="#737c82" stroke="#{LINE}" stroke-width="0.55"/>)

      hatch_x = x + 506.0 * scale
      hatch_y = y + (FREESTANDING_WASHING_MACHINE_600_HEIGHT_MM - 118.0) * scale
      hatch_w = 36.0 * scale
      hatch_h = 58.0 * scale
      out << %(<rect x="#{hatch_x.round(1)}" y="#{hatch_y.round(1)}" width="#{hatch_w.round(1)}" height="#{hatch_h.round(1)}" rx="#{[4.0 * scale, 1.2].max.round(1)}" fill="#f1f2ef" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<line x1="#{(hatch_x + 12.0 * scale).round(1)}" y1="#{(hatch_y + 7.0 * scale).round(1)}" x2="#{(hatch_x + 24.0 * scale).round(1)}" y2="#{(hatch_y + 7.0 * scale).round(1)}" stroke="#8b9297" stroke-width="0.65"/>)
      base_y = y + (FREESTANDING_WASHING_MACHINE_600_HEIGHT_MM - 28.0) * scale
      out << %(<line x1="#{(x + 12.0 * scale).round(1)}" y1="#{base_y.round(1)}" x2="#{(x + width - 12.0 * scale).round(1)}" y2="#{base_y.round(1)}" stroke="#{LINE}" stroke-width="0.8"/>)
      [38.0, 532.0].each do |offset|
        out << %(<rect x="#{(x + offset * scale).round(1)}" y="#{(y + height - 14.0 * scale).round(1)}" width="#{(30.0 * scale).round(1)}" height="#{[14.0 * scale, 2.0].max.round(1)}" rx="1" fill="#646c71" stroke="#{LINE}" stroke-width="0.65"/>)
      end
      out
    end

    def freestanding_washing_machine_600_side_svg(x, y, scale)
      depth = FREESTANDING_WASHING_MACHINE_600_DEPTH_MM * scale
      height = FREESTANDING_WASHING_MACHINE_600_HEIGHT_MM * scale
      rear = FREESTANDING_WASHING_MACHINE_600_REAR_CLEARANCE_MM * scale
      top_clearance =
        FREESTANDING_WASHING_MACHINE_600_TOP_CLEARANCE_MM * scale
      out = []
      out << %(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{depth.round(1)}" height="#{height.round(1)}" rx="1.5" fill="#f7f7f5" stroke="#{LINE}" stroke-width="1.1"/>)
      body_front = FREESTANDING_WASHING_MACHINE_600_DEPTH_MM -
        FREESTANDING_WASHING_MACHINE_600_CABINET_DEPTH_MM
      out << %(<line x1="#{(x + body_front * scale).round(1)}" y1="#{(y + 20.0 * scale).round(1)}" x2="#{(x + body_front * scale).round(1)}" y2="#{(y + height - 28.0 * scale).round(1)}" stroke="#{LINE}" stroke-width="0.85"/>)
      out << %(<path d="M #{(x + body_front * scale).round(1)} #{(y + 171.0 * scale).round(1)} Q #{(x + 8.0 * scale).round(1)} #{(y + 208.0 * scale).round(1)} #{(x + 7.0 * scale).round(1)} #{(y + 388.0 * scale).round(1)} Q #{(x + 8.0 * scale).round(1)} #{(y + 568.0 * scale).round(1)} #{(x + body_front * scale).round(1)} #{(y + 607.0 * scale).round(1)}" fill="none" stroke="#59636a" stroke-width="1"/>)
      [250.0, 350.0, 450.0, 550.0].each do |offset|
        rib_y = y + offset * scale
        out << %(<path d="M #{(x + 96.0 * scale).round(1)} #{rib_y.round(1)} Q #{(x + 334.0 * scale).round(1)} #{(rib_y - 9.0 * scale).round(1)} #{(x + 572.0 * scale).round(1)} #{rib_y.round(1)}" fill="none" stroke="#a2a8ac" stroke-width="0.6"/>)
      end
      out << %(<rect x="#{(x + depth).round(1)}" y="#{y.round(1)}" width="#{rear.round(1)}" height="#{height.round(1)}" fill="#e9f2f5" fill-opacity="0.7" stroke="#397a70" stroke-width="0.8" stroke-dasharray="3 2"/>)
      out << %(<text x="#{(x + depth + rear / 2.0).round(1)}" y="#{(y + 112.0 * scale).round(1)}" font-size="6" text-anchor="middle" fill="#397a70" transform="rotate(90 #{(x + depth + rear / 2.0).round(1)} #{(y + 112.0 * scale).round(1)})">MIN REAR / SERVICE ZONE</text>)
      out << %(<line x1="#{x.round(1)}" y1="#{(y - top_clearance).round(1)}" x2="#{(x + depth + rear).round(1)}" y2="#{(y - top_clearance).round(1)}" stroke="#9a5b0b" stroke-width="0.7" stroke-dasharray="3 2"/>)
      out << %(<line x1="#{x.round(1)}" y1="#{(y - top_clearance).round(1)}" x2="#{x.round(1)}" y2="#{y.round(1)}" stroke="#9a5b0b" stroke-width="0.6"/>)
      out << %(<line x1="#{(x + depth + rear).round(1)}" y1="#{(y - top_clearance).round(1)}" x2="#{(x + depth + rear).round(1)}" y2="#{y.round(1)}" stroke="#9a5b0b" stroke-width="0.6"/>)
      [98.0, 570.0].each do |offset|
        out << %(<rect x="#{(x + offset * scale).round(1)}" y="#{(y + height - 14.0 * scale).round(1)}" width="#{(28.0 * scale).round(1)}" height="#{[14.0 * scale, 2.0].max.round(1)}" rx="1" fill="#646c71" stroke="#{LINE}" stroke-width="0.65"/>)
      end
      out
    end

    def freestanding_washing_machine_600_plan_svg(x, y, scale)
      width = FREESTANDING_WASHING_MACHINE_600_WIDTH_MM * scale
      depth = FREESTANDING_WASHING_MACHINE_600_DEPTH_MM * scale
      side = FREESTANDING_WASHING_MACHINE_600_SIDE_CLEARANCE_MM * scale
      rear = FREESTANDING_WASHING_MACHINE_600_REAR_CLEARANCE_MM * scale
      left = FREESTANDING_WASHING_MACHINE_600_OPEN_LEFT_MM * scale
      front = FREESTANDING_WASHING_MACHINE_600_OPEN_FRONT_MM * scale
      hinge_x = x +
        FREESTANDING_WASHING_MACHINE_600_DOOR_HINGE_X_MM * scale
      hinge_y = y
      leaf = FREESTANDING_WASHING_MACHINE_600_DOOR_LEAF_MM * scale
      angle = -FREESTANDING_WASHING_MACHINE_600_DOOR_OPEN_DEGREES *
        Math::PI / 180.0
      closed_x = hinge_x + leaf
      open_x = hinge_x + Math.cos(angle) * leaf
      open_y = hinge_y + Math.sin(angle) * leaf

      out = []
      out << %(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{width.round(1)}" height="#{depth.round(1)}" fill="#f7f7f5" stroke="#{LINE}" stroke-width="1.1"/>)
      out << %(<line x1="#{x.round(1)}" y1="#{(y + 44.0 * scale).round(1)}" x2="#{(x + width).round(1)}" y2="#{(y + 44.0 * scale).round(1)}" stroke="#{LINE}" stroke-width="0.75"/>)
      out << %(<line x1="#{hinge_x.round(1)}" y1="#{hinge_y.round(1)}" x2="#{closed_x.round(1)}" y2="#{hinge_y.round(1)}" stroke="#59636a" stroke-width="1.1"/>)
      out << %(<circle cx="#{hinge_x.round(1)}" cy="#{hinge_y.round(1)}" r="#{[8.0 * scale, 1.8].max.round(1)}" fill="#fff" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<path d="M #{closed_x.round(1)} #{hinge_y.round(1)} A #{leaf.round(1)} #{leaf.round(1)} 0 0 0 #{open_x.round(1)} #{open_y.round(1)}" fill="none" stroke="#{SWING}" stroke-width="0.85" stroke-dasharray="4 3"/>)
      out << %(<line x1="#{hinge_x.round(1)}" y1="#{hinge_y.round(1)}" x2="#{open_x.round(1)}" y2="#{open_y.round(1)}" stroke="#{SWING}" stroke-width="1.2"/>)

      clearance_x = x -
        FREESTANDING_WASHING_MACHINE_600_SIDE_CLEARANCE_MM * scale
      clearance_y = y
      out << %(<rect x="#{clearance_x.round(1)}" y="#{clearance_y.round(1)}" width="#{(width + side * 2.0).round(1)}" height="#{(depth + rear).round(1)}" fill="none" stroke="#397a70" stroke-width="0.75" stroke-dasharray="3 2"/>)
      out << %(<rect x="#{(x - left).round(1)}" y="#{(y - front).round(1)}" width="#{(width + left).round(1)}" height="#{(depth + front).round(1)}" fill="none" stroke="#9a5b0b" stroke-width="0.7" stroke-dasharray="5 3"/>)
      out << %(<rect x="#{x.round(1)}" y="#{(y + depth).round(1)}" width="#{width.round(1)}" height="#{rear.round(1)}" fill="#e9f2f5" fill-opacity="0.65" stroke="none"/>)
      out
    end

    def freestanding_washing_machine_600_dimensions_match?(record)
      tolerance = 0.5
      (record[:w].to_f -
        FREESTANDING_WASHING_MACHINE_600_WIDTH_MM).abs <= tolerance &&
        (record[:h].to_f -
          FREESTANDING_WASHING_MACHINE_600_HEIGHT_MM).abs <= tolerance &&
        (record[:d].to_f -
          FREESTANDING_WASHING_MACHINE_600_DEPTH_MM).abs <= tolerance
    end

    def freestanding_washing_machine_600_plan_segments(record)
      width = record[:w].to_f
      depth = record[:d].to_f
      return [] if width <= 0 || depth <= 0

      hinge_x = FREESTANDING_WASHING_MACHINE_600_DOOR_HINGE_X_MM
      leaf = FREESTANDING_WASHING_MACHINE_600_DOOR_LEAF_MM
      segment_count = 12
      angle_step = -FREESTANDING_WASHING_MACHINE_600_DOOR_OPEN_DEGREES *
        Math::PI / 180.0 / segment_count.to_f
      lines = [[0.0, 44.0, width, 44.0],
               [hinge_x, 0.0, hinge_x + leaf, 0.0]]
      previous = [hinge_x + leaf, 0.0]
      1.upto(segment_count) do |index|
        angle = angle_step * index
        following = [hinge_x + Math.cos(angle) * leaf,
                     Math.sin(angle) * leaf]
        lines << [previous[0], previous[1], following[0], following[1]]
        previous = following
      end
      lines << [hinge_x, 0.0, previous[0], previous[1]]
      lines.map do |line|
        island_local_line(record, line[0], line[1], line[2], line[3])
      end.compact
    end

    def freestanding_washing_machine_600_clearance_segments(record)
      width = FREESTANDING_WASHING_MACHINE_600_WIDTH_MM
      depth = FREESTANDING_WASHING_MACHINE_600_DEPTH_MM
      side = FREESTANDING_WASHING_MACHINE_600_SIDE_CLEARANCE_MM
      rear = FREESTANDING_WASHING_MACHINE_600_REAR_CLEARANCE_MM
      left = FREESTANDING_WASHING_MACHINE_600_OPEN_LEFT_MM
      front = FREESTANDING_WASHING_MACHINE_600_OPEN_FRONT_MM
      lines = [
        [-side, 0.0, width + side, 0.0],
        [width + side, 0.0, width + side, depth + rear],
        [width + side, depth + rear, -side, depth + rear],
        [-side, depth + rear, -side, 0.0],
        [-left, -front, width, -front],
        [width, -front, width, depth],
        [width, depth, -left, depth],
        [-left, depth, -left, -front]
      ]
      lines.map do |line|
        island_local_line(record, line[0], line[1], line[2], line[3])
      end.compact
    end

    def freestanding_washing_machine_600_plan_overlay(record, w2p)
      detail = freestanding_washing_machine_600_plan_segments(record).map do |edge|
        a = w2p.call(edge[0][0], edge[0][1])
        b = w2p.call(edge[1][0], edge[1][1])
        %(<line x1="#{a[0].round(1)}" y1="#{a[1].round(1)}" x2="#{b[0].round(1)}" y2="#{b[1].round(1)}" stroke="#{LINE}" stroke-width="0.9"/>)
      end
      clearance =
        freestanding_washing_machine_600_clearance_segments(record).map do |edge|
          a = w2p.call(edge[0][0], edge[0][1])
          b = w2p.call(edge[1][0], edge[1][1])
          %(<line x1="#{a[0].round(1)}" y1="#{a[1].round(1)}" x2="#{b[0].round(1)}" y2="#{b[1].round(1)}" stroke="#9a5b0b" stroke-width="0.75" stroke-dasharray="4 3"/>)
        end
      detail + clearance
    end

    def dxf_freestanding_washing_machine_600_elevation(out, x, y)
      width = FREESTANDING_WASHING_MACHINE_600_WIDTH_MM
      control_z = FREESTANDING_WASHING_MACHINE_600_CONTROL_Z_MM
      control_height =
        FREESTANDING_WASHING_MACHINE_600_CONTROL_HEIGHT_MM
      dxf_polyline(
        out,
        [[x, y + control_z], [x + width, y + control_z],
         [x + width, y + control_z + control_height],
         [x, y + control_z + control_height]],
        'APPLIANCE_CONTROLS', true
      )
      dxf_polyline(
        out,
        [[x + 25.0, y + 729.0], [x + 247.0, y + 729.0],
         [x + 247.0, y + 801.0], [x + 25.0, y + 801.0]],
        'APPLIANCE_DETERGENT_DRAWER', true
      )
      dxf_polyline(
        out,
        [[x + 351.0, y + 727.0], [x + 575.0, y + 727.0],
         [x + 575.0, y + 803.0], [x + 351.0, y + 803.0]],
        'APPLIANCE_DISPLAY', true
      )
      dxf_circle(out, x + 300.0, y + 765.0, 29.0,
                 'APPLIANCE_CONTROLS')
      dxf_text(out, x + 421.0, y + 760.0, 18.0, '0:15',
               'APPLIANCE_DISPLAY')
      door_x = x + FREESTANDING_WASHING_MACHINE_600_DOOR_CENTER_X_MM
      door_y = y + FREESTANDING_WASHING_MACHINE_600_DOOR_CENTER_Z_MM
      dxf_circle(out, door_x, door_y,
                 FREESTANDING_WASHING_MACHINE_600_DOOR_OUTER_RADIUS_MM,
                 'APPLIANCE_DOOR')
      dxf_circle(out, door_x, door_y,
                 FREESTANDING_WASHING_MACHINE_600_DOOR_OUTER_RADIUS_MM * 0.86,
                 'APPLIANCE_DOOR')
      dxf_circle(out, door_x, door_y,
                 FREESTANDING_WASHING_MACHINE_600_DOOR_GLASS_RADIUS_MM,
                 'APPLIANCE_GLASS')
      dxf_polyline(
        out,
        [[x + 506.0, y + 60.0], [x + 542.0, y + 60.0],
         [x + 542.0, y + 118.0], [x + 506.0, y + 118.0]],
        'APPLIANCE_SERVICE_HATCH', true
      )
      dxf_line(out, x + 12.0, y + 28.0,
               x + width - 12.0, y + 28.0, 'APPLIANCE_BASE')
      [[x + 38.0, y, 30.0, 14.0],
       [x + 532.0, y, 30.0, 14.0]].each do |foot|
        dxf_polyline(
          out,
          [[foot[0], foot[1]], [foot[0] + foot[2], foot[1]],
           [foot[0] + foot[2], foot[1] + foot[3]],
           [foot[0], foot[1] + foot[3]]],
          'APPLIANCE_FEET', true
        )
      end
    end

    def wall_mounted_hood_598_block(rec, fmt)
      scale = PX_PER_MM
      width = WALL_MOUNTED_HOOD_598_SLOT_WIDTH_MM
      height = WALL_MOUNTED_HOOD_598_HEIGHT_MM
      depth = WALL_MOUNTED_HOOD_598_DEPTH_MM
      front_width = width * scale
      front_height = height * scale
      side_width = depth * scale
      left = 48
      top = 16
      gap = 54
      front_x = left
      side_x = front_x + front_width + gap
      plan_x = side_x + side_width + gap

      out = []
      out << plan_tag(rec[:num], 12, 10) if rec[:num]
      out << view_label('FRONT - 598 MM EXTERIOR HOOD', front_x, top - 10)
      out.concat(wall_mounted_hood_598_front_svg(front_x, top, scale))
      out << dim_h(front_x, front_x + front_width,
                   top + front_height + 20, fmt.call(width))
      out << dim_v(front_x - 16, top, top + front_height, fmt.call(height))

      out << view_label('SIDE', side_x, top - 10)
      out.concat(wall_mounted_hood_598_side_svg(side_x, top, scale))
      out << dim_h(side_x, side_x + side_width,
                   top + front_height + 20, fmt.call(depth))

      out << view_label('PLAN', plan_x, top - 10)
      out.concat(wall_mounted_hood_598_plan_svg(plan_x, top, scale))
      out << dim_h(plan_x, plan_x + front_width,
                   top + depth * scale + 20, fmt.call(width))
      out << dim_v(plan_x - 16, top, top + depth * scale, fmt.call(depth))

      { w: plan_x + front_width + 28,
        h: top + [front_height, depth * scale].max + 50,
        svg: out.join("\n") }
    end

    def wall_mounted_hood_598_front_svg(x, y, scale)
      slot_width = WALL_MOUNTED_HOOD_598_SLOT_WIDTH_MM
      product_width = WALL_MOUNTED_HOOD_598_WIDTH_MM
      height = WALL_MOUNTED_HOOD_598_HEIGHT_MM
      canopy_height = WALL_MOUNTED_HOOD_598_CANOPY_HEIGHT_MM
      fascia_height = WALL_MOUNTED_HOOD_598_FASCIA_HEIGHT_MM
      product_x = x + (slot_width - product_width) * scale / 2.0
      chimney_x = x + (slot_width - WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM) * scale / 2.0
      canopy_y = y + (height - canopy_height) * scale
      fascia_y = y + (height - fascia_height) * scale
      shoulder_left = x + 152.0 * scale
      shoulder_right = x + 448.0 * scale
      product_right = product_x + product_width * scale
      bottom = y + height * scale

      out = []
      out << %(<rect x="#{chimney_x.round(1)}" y="#{y.round(1)}" width="#{(WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM * scale).round(1)}" height="#{((height - canopy_height) * scale).round(1)}" fill="#c7cccf" stroke="#{LINE}" stroke-width="1"/>)
      seam_y = y + 214.0 * scale
      out << %(<line x1="#{chimney_x.round(1)}" y1="#{seam_y.round(1)}" x2="#{(chimney_x + WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM * scale).round(1)}" y2="#{seam_y.round(1)}" stroke="#{LINE}" stroke-width="0.7"/>)
      canopy_points = [
        [shoulder_left, canopy_y], [shoulder_right, canopy_y],
        [product_right, fascia_y], [product_x, fascia_y]
      ].map { |point| "#{point[0].round(1)},#{point[1].round(1)}" }.join(' ')
      out << %(<polygon points="#{canopy_points}" fill="#d7dcdf" stroke="#{LINE}" stroke-width="1.2"/>)
      out << %(<line x1="#{(x + 300.0 * scale).round(1)}" y1="#{canopy_y.round(1)}" x2="#{(x + 300.0 * scale).round(1)}" y2="#{fascia_y.round(1)}" stroke="#a7afb4" stroke-width="0.6"/>)
      out << %(<rect x="#{product_x.round(1)}" y="#{fascia_y.round(1)}" width="#{(product_width * scale).round(1)}" height="#{(fascia_height * scale).round(1)}" fill="#aeb5b9" stroke="#{LINE}" stroke-width="1.1"/>)
      lens_x = x + 76.0 * scale
      lens_y = y + 611.0 * scale
      out << %(<rect x="#{lens_x.round(1)}" y="#{lens_y.round(1)}" width="#{(400.0 * scale).round(1)}" height="#{[7.0 * scale, 1.5].max.round(1)}" rx="1" fill="#fff2c2" stroke="#7c858b" stroke-width="0.6"/>)
      control_x = x + 557.0 * scale
      control_y = fascia_y + fascia_height * scale / 2.0
      out << %(<circle cx="#{control_x.round(1)}" cy="#{control_y.round(1)}" r="#{[9.0 * scale, 2.2].max.round(1)}" fill="#555d62" stroke="#{LINE}" stroke-width="0.7"/>)
      out << %(<line x1="#{control_x.round(1)}" y1="#{control_y.round(1)}" x2="#{control_x.round(1)}" y2="#{(control_y - [7.0 * scale, 1.5].max).round(1)}" stroke="#f5f7f8" stroke-width="0.7"/>)
      out << %(<line x1="#{product_x.round(1)}" y1="#{bottom.round(1)}" x2="#{product_right.round(1)}" y2="#{bottom.round(1)}" stroke="#{LINE}" stroke-width="1.2"/>)
      out
    end

    def wall_mounted_hood_598_side_svg(x, y, scale)
      height = WALL_MOUNTED_HOOD_598_HEIGHT_MM
      depth = WALL_MOUNTED_HOOD_598_DEPTH_MM
      canopy_y = y + (height - WALL_MOUNTED_HOOD_598_CANOPY_HEIGHT_MM) * scale
      fascia_y = y + (height - WALL_MOUNTED_HOOD_598_FASCIA_HEIGHT_MM) * scale
      bottom = y + height * scale
      chimney_depth = WALL_MOUNTED_HOOD_598_CHIMNEY_DEPTH_MM * scale

      out = []
      out << %(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{chimney_depth.round(1)}" height="#{((height - WALL_MOUNTED_HOOD_598_CANOPY_HEIGHT_MM) * scale).round(1)}" fill="#c7cccf" stroke="#{LINE}" stroke-width="1"/>)
      canopy_points = [
        [x, canopy_y], [x + 216.0 * scale, canopy_y],
        [x + depth * scale, fascia_y], [x + depth * scale, bottom],
        [x, bottom]
      ].map { |point| "#{point[0].round(1)},#{point[1].round(1)}" }.join(' ')
      out << %(<polygon points="#{canopy_points}" fill="#d7dcdf" stroke="#{LINE}" stroke-width="1.2"/>)
      out << %(<line x1="#{x.round(1)}" y1="#{fascia_y.round(1)}" x2="#{(x + depth * scale).round(1)}" y2="#{fascia_y.round(1)}" stroke="#{LINE}" stroke-width="0.9"/>)
      5.times do |index|
        vent_y = y + (61.0 + index * 13.0) * scale
        out << %(<line x1="#{(x + 20.0 * scale).round(1)}" y1="#{vent_y.round(1)}" x2="#{(x + 144.0 * scale).round(1)}" y2="#{vent_y.round(1)}" stroke="#6f787e" stroke-width="0.7"/>)
      end
      out
    end

    def wall_mounted_hood_598_plan_svg(x, y, scale)
      slot_width = WALL_MOUNTED_HOOD_598_SLOT_WIDTH_MM
      product_width = WALL_MOUNTED_HOOD_598_WIDTH_MM
      depth = WALL_MOUNTED_HOOD_598_DEPTH_MM
      product_x = x + (slot_width - product_width) * scale / 2.0
      chimney_x = x + (slot_width - WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM) * scale / 2.0
      out = [rectline(product_x, y, product_width * scale, depth * scale)]
      out << %(<line x1="#{(x + 152.0 * scale).round(1)}" y1="#{y.round(1)}" x2="#{product_x.round(1)}" y2="#{(y + depth * scale).round(1)}" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<line x1="#{(x + 448.0 * scale).round(1)}" y1="#{y.round(1)}" x2="#{(product_x + product_width * scale).round(1)}" y2="#{(y + depth * scale).round(1)}" stroke="#{LINE}" stroke-width="0.8"/>)
      out << %(<rect x="#{chimney_x.round(1)}" y="#{y.round(1)}" width="#{(WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM * scale).round(1)}" height="#{(WALL_MOUNTED_HOOD_598_CHIMNEY_DEPTH_MM * scale).round(1)}" fill="none" stroke="#{LINE}" stroke-width="0.9"/>)
      duct_x = x + slot_width * scale / 2.0
      duct_y = y + 84.5 * scale
      out << %(<circle cx="#{duct_x.round(1)}" cy="#{duct_y.round(1)}" r="#{[75.0 * scale, 2.5].max.round(1)}" fill="none" stroke="#6f787e" stroke-width="0.7"/>)
      out
    end

    def wall_mounted_hood_598_dimensions_match?(record)
      tolerance = 0.5
      (record[:w].to_f - WALL_MOUNTED_HOOD_598_SLOT_WIDTH_MM).abs <= tolerance &&
        (record[:h].to_f - WALL_MOUNTED_HOOD_598_HEIGHT_MM).abs <= tolerance &&
        (record[:d].to_f - WALL_MOUNTED_HOOD_598_DEPTH_MM).abs <= tolerance
    end

    def wall_mounted_hood_598_plan_segments(record)
      width = record[:w].to_f
      depth = record[:d].to_f
      return [] if width <= 0 || depth <= 0

      product_x = (width - WALL_MOUNTED_HOOD_598_WIDTH_MM) / 2.0
      chimney_x = (width - WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM) / 2.0
      chimney_right = chimney_x + WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM
      chimney_front = WALL_MOUNTED_HOOD_598_CHIMNEY_DEPTH_MM
      lines = [
        [product_x, depth, 152.0, 0.0],
        [product_x + WALL_MOUNTED_HOOD_598_WIDTH_MM, depth, 448.0, 0.0],
        [152.0, 0.0, 448.0, 0.0],
        [chimney_x, 0.0, chimney_x, chimney_front],
        [chimney_right, 0.0, chimney_right, chimney_front],
        [chimney_x, chimney_front, chimney_right, chimney_front]
      ]
      lines.map do |line|
        island_local_line(record, line[0], line[1], line[2], line[3])
      end.compact
    end

    def wall_mounted_hood_598_plan_overlay(record, w2p)
      wall_mounted_hood_598_plan_segments(record).map do |edge|
        a = w2p.call(edge[0][0], edge[0][1])
        b = w2p.call(edge[1][0], edge[1][1])
        %(<line x1="#{a[0].round(1)}" y1="#{a[1].round(1)}" x2="#{b[0].round(1)}" y2="#{b[1].round(1)}" stroke="#{LINE}" stroke-width="0.9"/>)
      end
    end

    def dxf_wall_mounted_hood_598_elevation(out, x, y)
      product_x = x + (WALL_MOUNTED_HOOD_598_SLOT_WIDTH_MM -
        WALL_MOUNTED_HOOD_598_WIDTH_MM) / 2.0
      product_right = product_x + WALL_MOUNTED_HOOD_598_WIDTH_MM
      chimney_x = x + (WALL_MOUNTED_HOOD_598_SLOT_WIDTH_MM -
        WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM) / 2.0
      chimney_right = chimney_x + WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH_MM
      canopy_top = y + WALL_MOUNTED_HOOD_598_CANOPY_HEIGHT_MM
      fascia_top = y + WALL_MOUNTED_HOOD_598_FASCIA_HEIGHT_MM
      top = y + WALL_MOUNTED_HOOD_598_HEIGHT_MM

      dxf_polyline(
        out,
        [[product_x, fascia_top], [x + 152.0, canopy_top],
         [x + 448.0, canopy_top], [product_right, fascia_top]],
        'APPLIANCE_CANOPY', false
      )
      dxf_polyline(
        out,
        [[product_x, y], [product_right, y],
         [product_right, fascia_top], [product_x, fascia_top]],
        'APPLIANCE_FASCIA', true
      )
      dxf_polyline(
        out,
        [[chimney_x, canopy_top], [chimney_right, canopy_top],
         [chimney_right, top], [chimney_x, top]],
        'APPLIANCE_CHIMNEY', true
      )
      dxf_line(out, chimney_x, y + 416.0,
               chimney_right, y + 416.0, 'APPLIANCE_CHIMNEY')
      dxf_line(out, x + 76.0, y + 12.0,
               x + 476.0, y + 12.0, 'APPLIANCE_LIGHT')
      dxf_circle(out, x + 557.0, y + 17.0, 9.0, 'APPLIANCE_CONTROLS')
    end

    def dxf_under_counter_fridge_elevation(out, record, x, y)
      width = record[:w].to_f
      host_height = record[:h].to_f
      product_height = [[host_height - 10.0,
                         UNDER_COUNTER_FRIDGE_MIN_HEIGHT_MM].max,
                        UNDER_COUNTER_FRIDGE_MAX_HEIGHT_MM].min
      product_x = x + (width - UNDER_COUNTER_FRIDGE_WIDTH_MM) / 2.0
      grille_height = 82.0 +
                      (product_height - UNDER_COUNTER_FRIDGE_MIN_HEIGHT_MM)
      door_bottom = y + grille_height + 4.0
      door_top = y + product_height - 6.0
      frame = 43.0
      rail = 42.0
      glass_left = product_x + frame
      glass_right = product_x + UNDER_COUNTER_FRIDGE_WIDTH_MM - frame
      glass_bottom = door_bottom + rail
      glass_top = door_top - rail

      dxf_polyline(
        out,
        [[product_x, y], [product_x + UNDER_COUNTER_FRIDGE_WIDTH_MM, y],
         [product_x + UNDER_COUNTER_FRIDGE_WIDTH_MM, y + product_height],
         [product_x, y + product_height]],
        'APPLIANCE_BODY', true
      )
      dxf_polyline(
        out,
        [[product_x, y], [product_x + UNDER_COUNTER_FRIDGE_WIDTH_MM, y],
         [product_x + UNDER_COUNTER_FRIDGE_WIDTH_MM, y + grille_height],
         [product_x, y + grille_height]],
        'APPLIANCE_VENT', true
      )
      10.times do |index|
        vent_y = y + 12.0 +
                 index * [(grille_height - 24.0) / 10.0, 4.0].max
        dxf_line(out, product_x + 24.0, vent_y,
                 product_x + UNDER_COUNTER_FRIDGE_WIDTH_MM - 24.0,
                 vent_y, 'APPLIANCE_VENT')
      end
      dxf_polyline(
        out,
        [[product_x, door_bottom],
         [product_x + UNDER_COUNTER_FRIDGE_WIDTH_MM, door_bottom],
         [product_x + UNDER_COUNTER_FRIDGE_WIDTH_MM, door_top],
         [product_x, door_top]],
        'APPLIANCE_DOOR', true
      )
      dxf_polyline(
        out,
        [[glass_left, glass_bottom], [glass_right, glass_bottom],
         [glass_right, glass_top], [glass_left, glass_top]],
        'APPLIANCE_GLASS', true
      )
      3.times do |index|
        shelf_y = glass_bottom +
                  (glass_top - glass_bottom) * (index + 1).to_f / 4.0
        dxf_line(out, glass_left + 10.0, shelf_y,
                 glass_right - 10.0, shelf_y, 'APPLIANCE_INTERIOR')
      end
      hinge = (record[:spec] || {})['hinge'].to_s
      handle_x = hinge == 'left' ?
        product_x + UNDER_COUNTER_FRIDGE_WIDTH_MM - 43.0 : product_x + 43.0
      dxf_line(out, handle_x, door_bottom + 78.0,
               handle_x, door_top - 68.0, 'APPLIANCE_HANDLE')
      dxf_fitted_worktop(out, x, y + host_height, width, record[:spec] || {})
    end

    def dxf_built_in_dishwasher_598_elevation(out, record, x, y)
      spec = record[:spec] || {}
      width = record[:w].to_f
      height = record[:h].to_f
      plinth = plinth_height_for(spec)
      product_x = x + (width - BUILT_IN_DISHWASHER_598_WIDTH_MM) / 2.0
      dxf_polyline(
        out,
        [[product_x, y],
         [product_x + BUILT_IN_DISHWASHER_598_WIDTH_MM, y],
         [product_x + BUILT_IN_DISHWASHER_598_WIDTH_MM,
          y + BUILT_IN_DISHWASHER_598_HEIGHT_MM],
         [product_x, y + BUILT_IN_DISHWASHER_598_HEIGHT_MM]],
        'APPLIANCE_BODY', true
      )
      panel_bottom = [plinth + 2.0, 82.0].max
      panel_top = [BUILT_IN_DISHWASHER_598_HEIGHT_MM - 2.0,
                   height - 2.0].min
      dxf_polyline(
        out,
        [[x + 2.0, y + panel_bottom], [x + width - 2.0, y + panel_bottom],
         [x + width - 2.0, y + panel_top], [x + 2.0, y + panel_top]],
        'APPLIANCE_FURNITURE_FRONT', true
      )
      if height > BUILT_IN_DISHWASHER_OPENING_HEIGHT_MM + 8.0
        dxf_polyline(
          out,
          [[x + 2.0, y + BUILT_IN_DISHWASHER_OPENING_HEIGHT_MM],
           [x + width - 2.0, y + BUILT_IN_DISHWASHER_OPENING_HEIGHT_MM],
           [x + width - 2.0, y + height - 2.0],
           [x + 2.0, y + height - 2.0]],
          'APPLIANCE_INFILL', true
        )
      end
      dxf_line(out, x, y + plinth, x + width, y + plinth,
               'APPLIANCE_PLINTH') if plinth > 0
      dxf_fitted_worktop(out, x, y + height, width, spec)
    end

    def dxf_waste_sorting_elevation(out, record, x, y)
      spec = record[:spec] || {}
      width = record[:w].to_f
      height = record[:h].to_f
      plinth = plinth_height_for(spec)
      body_y = y + plinth
      body_h = [height - plinth, 1.0].max
      utility_h = [WASTE_SORTING_UTILITY_FRONT_HEIGHT_MM,
                   body_h - WASTE_SORTING_BIN_HEIGHT_MM - 44.0].min
      utility_h = [utility_h, 120.0].max
      lower_h = [body_h - utility_h, 1.0].max
      reveal = front_reveal_for(spec)
      front = record[:front].to_s
      handle = handle_visual_spec(spec, record[:inst], record[:category])

      dxf_line(out, x, body_y, x + width, body_y, 'BASE_DETAIL') if plinth > 0
      dxf_front_panel(
        out, x + reveal, body_y + reveal, width - 2.0 * reveal,
        lower_h - 2.0 * reveal, spec['style'], handle, 'drawer',
        spec['hinge'], :top, frame_width_for(spec)
      )
      dxf_front_panel(
        out, x + reveal, body_y + lower_h + reveal,
        width - 2.0 * reveal, utility_h - 2.0 * reveal,
        spec['style'],
        front == UNDER_SINK_WASTE_SORTING_600_FRONT ? nil : handle,
        'drawer', spec['hinge'], :top, frame_width_for(spec)
      )

      product_width = front == UNDER_SINK_WASTE_SORTING_600_FRONT ?
                        WASTE_SORTING_20L_WIDTH_MM :
                        WASTE_SORTING_40L_WIDTH_MM
      product_x = front == UNDER_SINK_WASTE_SORTING_600_FRONT ?
                    x + 19.0 : x + (width - product_width) / 2.0
      product_y = body_y + 16.0
      dxf_polyline(
        out,
        [[product_x, product_y],
         [product_x + product_width, product_y],
         [product_x + product_width,
          product_y + WASTE_SORTING_BIN_HEIGHT_MM],
         [product_x, product_y + WASTE_SORTING_BIN_HEIGHT_MM]],
        'WASTE_SYSTEM_HIDDEN', true
      )
      if front == PULLOUT_WASTE_SORTING_600_FRONT
        dxf_line(out, product_x + product_width / 2.0, product_y,
                 product_x + product_width / 2.0,
                 product_y + WASTE_SORTING_BIN_HEIGHT_MM,
                 'WASTE_SYSTEM_HIDDEN')
        dxf_text(out, product_x + 16.0,
                 product_y + WASTE_SORTING_BIN_HEIGHT_MM / 2.0,
                 18.0, '4 x 10 L', 'WASTE_SYSTEM_NOTES')
      else
        service_x = x + width - UNDER_SINK_WASTE_REAR_SERVICE_MM
        dxf_line(out, service_x, body_y, service_x, body_y + lower_h,
                 'PLUMBING_SERVICE_ZONE')
        dxf_text(out, service_x + 7.0, body_y + 28.0, 16.0,
                 '100 mm SERVICE', 'PLUMBING_SERVICE_ZONE')
        dxf_text(out, product_x + 16.0,
                 product_y + WASTE_SORTING_BIN_HEIGHT_MM / 2.0,
                 18.0, '2 x 10 L', 'WASTE_SYSTEM_NOTES')
      end
      dxf_fitted_worktop(out, x, y + height, width, spec)
    end

    # An Island root owns one finished footprint, but its front elevation is a
    # row of independently configured cabinet modules. Draw virtual module
    # views from the stored recipe while retaining one root record/reference,
    # one worktop, and one aggregate cut list.
    def island_recipe_hash(spec)
      raw = spec && spec['island_recipe']
      recipe = raw.is_a?(String) ? JSON.parse(raw) : raw
      return nil unless recipe.is_a?(Hash)
      return nil unless recipe['modules'].is_a?(Array) && !recipe['modules'].empty?
      return nil unless recipe['modules'].all? { |item| item.is_a?(Hash) }

      recipe
    rescue StandardError => e
      KitchenCrafter.log_error('island_recipe_hash', e)
      nil
    end

    def island_block(spec, rec, fmt, export_opts = nil)
      recipe = island_recipe_hash(spec)
      return nil unless recipe
      modules = recipe['modules']

      s = PX_PER_MM
      width = rec[:w].to_f
      height = rec[:h].to_f
      worktop_depth = (recipe['worktop_depth'] || rec[:d]).to_f
      body_height = recipe['body_height'].to_f
      plinth_height = recipe['plinth_h'].to_f
      cabinet_height = body_height + plinth_height
      top_thickness = height - cabinet_height
      top_thickness = spec['countertop_thickness'].to_f if top_thickness <= 0
      top_thickness = Builder::CTOP_THICK.to_f if top_thickness <= 0
      cabinet_depth = recipe['cabinet_depth'].to_f
      front_thickness = spec['front_thickness'].to_f
      front_thickness = Builder::FRONT_T.to_f if front_thickness <= 0
      module_depth = cabinet_depth + front_thickness
      front_overhang = recipe['front_overhang'].to_f
      left_overhang = recipe['left_overhang'].to_f
      span = modules.inject(0.0) { |sum, item| sum + item['width'].to_f }
      return nil if width <= 0 || height <= 0 || worktop_depth <= 0 || span <= 0

      fw = width * s
      fh = height * s
      side_w = worktop_depth * s
      plan_h = worktop_depth * s
      lm = 48
      tm = 16
      gap = 54
      fx = lm
      sx0 = fx + fw + gap
      px0 = sx0 + side_w + gap
      fy = tm
      module_y = fy + top_thickness * s
      base_style = (spec['base'] || 'plinth').to_s
      handle_info = handle_visual_spec(spec, rec[:inst], 'Island')
      swing = swing_for(spec, export_opts)

      out = []
      out << plan_tag(rec[:num], 12, 10) if rec[:num]
      out << view_label('FRONT - ISLAND', fx, tm - 10)
      out << rectline(fx, fy, fw, [top_thickness * s, 2.0].max)

      module_x = fx + left_overhang * s
      modules.each do |item|
        module_width = item['width'].to_f
        next if module_width <= 0

        front = item['front'].to_s == 'drawers' ? 'drawers' : 'door'
        drawers = front == 'drawers' ? [[item['drawers'].to_i, 1].max, 5].min : 0
        double = double_door?(item, module_width)
        hinge = item['hinge'].to_s == 'right' ? 'right' : 'left'
        shelves = if front == 'door' && (!export_opts || export_opts['show_shelves'])
                    [[item['shelves'].to_i, 0].max, 6].min
                  else
                    0
                  end
        swing_apex = swing != 'off' && front == 'door' ? swing : nil
        out.concat(
          draw_front(
            module_x, module_y, module_width, cabinet_height, plinth_height,
            front, drawers, double, s, false, hinge, swing_apex, shelves, nil,
            base_style, spec['style'], handle_info, :top,
            front_reveal_for(spec), frame_width_for(spec)
          )
        )
        out << dim_h(
          module_x, module_x + module_width * s, fy + fh + 18,
          fmt.call(module_width)
        )
        module_x += module_width * s
      end
      out << dim_h(fx, fx + fw, fy + fh + 40, fmt.call(width))
      out << dim_v(fx - 16, fy, fy + fh, fmt.call(height))

      out << view_label('SIDE', sx0, tm - 10)
      out << rectline(sx0, fy, side_w, [top_thickness * s, 2.0].max)
      out.concat(
        draw_side(
          sx0 + front_overhang * s, module_y, module_depth, cabinet_height,
          plinth_height, s, false, 0, base_style
        )
      )
      out << dim_h(sx0, sx0 + side_w, fy + fh + 40, fmt.call(worktop_depth))

      out << view_label('PLAN', px0, tm - 10)
      out.concat(draw_plan(px0, fy, width, worktop_depth, s))
      cabinet_x = px0 + left_overhang * s
      cabinet_y = fy + front_overhang * s
      out << rectline(cabinet_x, cabinet_y, span * s, module_depth * s)
      seam_x = cabinet_x
      modules[0...-1].each do |item|
        seam_x += item['width'].to_f * s
        out << %(<line x1="#{seam_x.round(1)}" y1="#{cabinet_y.round(1)}" x2="#{seam_x.round(1)}" y2="#{(cabinet_y + module_depth * s).round(1)}" stroke="#{LINE}" stroke-width="0.8"/>)
      end
      out << dim_h(px0, px0 + fw, fy + plan_h + 20, fmt.call(width))
      out << dim_v(px0 - 16, fy, fy + plan_h, fmt.call(worktop_depth))

      {
        w: px0 + fw + 28,
        h: tm + [fh + 56, plan_h + 38].max,
        svg: out.join("\n")
      }
    rescue StandardError => e
      KitchenCrafter.log_error('island_block', e)
      nil
    end

    def accessory_slab_block(rec, fmt)
      s = PX_PER_MM
      w = rec[:w].to_f
      plan_d = rec[:h].to_f
      thick = rec[:d].to_f
      lm = 48; tm = 16; gap = 54
      fw = w * s; front_h = [thick * s, 4].max
      side_w = plan_d * s
      fx = lm; sx = fx + fw + gap; px = sx + side_w + gap; y = tm + 20
      out = []
      out << plan_tag(rec[:num], 12, 10) if rec[:num]
      out << view_label('FRONT', fx, tm - 10) << rectline(fx, y, fw, front_h)
      out << dim_h(fx, fx + fw, y + front_h + 18, fmt.call(w))
      out << view_label('SIDE', sx, tm - 10) << rectline(sx, y, side_w, front_h)
      out << dim_h(sx, sx + side_w, y + front_h + 18, fmt.call(plan_d))
      out << view_label('PLAN', px, tm - 10) << rectline(px, y, fw, plan_d * s)
      out << dim_h(px, px + fw, y + plan_d * s + 18, fmt.call(w))
      out << dim_v(px - 16, y, y + plan_d * s, fmt.call(plan_d))
      { w: px + fw + 28, h: y + [plan_d * s, front_h].max + 48, svg: out.join("\n") }
    end

    def handle_visual_spec(spec, instance = nil, category = nil)
      actual = instance ? actual_handle_choices(instance) : []
      choice = actual.first
      if choice
        tone = choice[:color].to_s =~ /\A#[0-9a-fA-F]{6}\z/ ? choice[:color].to_s : '#9fa4aa'
        choices = actual.map do |item|
          item_tone = item[:color].to_s =~ /\A#[0-9a-fA-F]{6}\z/ ? item[:color].to_s : tone
          { style: item[:style].to_s, size: item[:size].to_f, color: item_tone,
            placement: item[:placement].to_s.empty? ? spec['handle_placement'].to_s : item[:placement].to_s,
            orientation: item[:orientation].to_s.empty? ? spec['handle_orientation'].to_s : item[:orientation].to_s }
        end
        return {
          style: choice[:style].to_s, size: choice[:size].to_f,
          color: tone,
          placement: choice[:placement].to_s.empty? ? spec['handle_placement'].to_s : choice[:placement].to_s,
          orientation: choice[:orientation].to_s.empty? ? spec['handle_orientation'].to_s : choice[:orientation].to_s,
          actual: true, choices: choices
        }
      end

      front_style = spec['style'].to_s
      return { style: 'integrated', size: 0, color: '#59616a' } if front_style == 'scandi'

      style = spec['handle_style'].to_s
      style = 'auto' if style.empty?
      return { style: 'none', size: 0, color: '#59616a' } if style == 'none' || (style == 'auto' && front_style == 'smooth')

      if style == 'auto'
        style = if category.to_s == 'Wall' || export_boolean(spec['wall'], false)
                  'knob'
                else
                  'round_bar'
                end
      end
      tone = spec['handle_color'].to_s =~ /\A#[0-9a-fA-F]{6}\z/ ? spec['handle_color'].to_s : '#9fa4aa'
      { style: style, size: spec['handle_size'].to_f, color: tone,
        placement: spec['handle_placement'].to_s, orientation: spec['handle_orientation'].to_s,
        actual: false }
    end

    def front_style_marks(style, x, y, width, height, grip, frame_inset = nil)
      return [] if width < 8 || height < 8

      mark = '#5c708e'
      case style.to_s
      when 'shaker', 'glass'
        # Shaker/Glass panel edges follow the stamped stile width. Keep the
        # old aspect-based fallback only for callers that do not provide the
        # new construction value (all current drawing paths do provide it).
        inset = frame_inset.to_f
        inset = [[width * 0.12, 5.0].max, 18.0].min if inset <= 0
        ix = x + inset; iy = y + inset; iw = width - 2 * inset; ih = height - 2 * inset
        return [] if iw <= 3 || ih <= 3

        out = [%(<rect x="#{ix.round(1)}" y="#{iy.round(1)}" width="#{iw.round(1)}" height="#{ih.round(1)}" fill="#{style.to_s == 'glass' ? '#eef7fb' : 'none'}" fill-opacity="#{style.to_s == 'glass' ? '0.45' : '0'}" stroke="#{mark}" stroke-width="1.0"/>)]
        if style.to_s == 'glass'
          out << %(<line x1="#{ix.round(1)}" y1="#{iy.round(1)}" x2="#{(ix + iw).round(1)}" y2="#{(iy + ih).round(1)}" stroke="#8da8b9" stroke-width="0.55"/>)
          out << %(<line x1="#{(ix + iw).round(1)}" y1="#{iy.round(1)}" x2="#{ix.round(1)}" y2="#{(iy + ih).round(1)}" stroke="#8da8b9" stroke-width="0.55"/>)
        end
        out
      when 'scandi'
        # The Scandi J-pull is a fixed router profile, so its visual groove
        # offset remains its established scale-aware presentation cue rather
        # than borrowing the Shaker stile width.
        inset = [[width * 0.12, 5.0].max, 18.0].min
        gy = grip.to_s == 'bottom' ? y + height - [inset * 0.55, 10].min : y + [inset * 0.55, 10].min
        direction = grip.to_s == 'bottom' ? -1 : 1
        [
          %(<line x1="#{(x + 3).round(1)}" y1="#{gy.round(1)}" x2="#{(x + width - 3).round(1)}" y2="#{gy.round(1)}" stroke="#{mark}" stroke-width="1.7"/>),
          %(<line x1="#{(x + 5).round(1)}" y1="#{(gy + direction * 3).round(1)}" x2="#{(x + width - 5).round(1)}" y2="#{(gy + direction * 3).round(1)}" stroke="#9aa8b9" stroke-width="0.6"/>)
        ]
      else
        []
      end
    end

    def front_handle_marks(info, x, y, width, height, scale, kind, hinge_side, grip)
      return [] unless info
      choices = Array(info[:choices])
      unless choices.empty?
        preferred = if kind.to_s == 'drawer'
                      choices.find { |choice| choice[:style].to_s != 'knob' }
                    elsif grip.to_s == 'bottom'
                      choices.find { |choice| choice[:style].to_s == 'knob' }
                    else
                      choices.find { |choice| choice[:style].to_s != 'knob' }
                    end
        info = info.merge(preferred || choices.first)
      end
      style = info[:style].to_s
      return [] if style.empty? || style == 'none' || style == 'integrated'

      orientation = info[:orientation].to_s
      orientation = kind.to_s == 'drawer' ? 'horizontal' : 'vertical' unless %w[horizontal vertical].include?(orientation)
      pad_x = [[width * 0.12, 6.0].max, 15.0].min
      pad_y = [[height * 0.10, 7.0].max, 17.0].min
      cx = kind.to_s == 'drawer' ? x + width / 2.0 : (hinge_side.to_s == 'right' ? x + pad_x : x + width - pad_x)
      cy = kind.to_s == 'drawer' ? y + height / 2.0 : (grip.to_s == 'bottom' ? y + height - pad_y : y + pad_y)
      placement = info[:placement].to_s
      if placement == 'center'
        cx = x + width / 2.0
        cy = y + height / 2.0
      end
      cx = x + pad_x if placement == 'left'
      cx = x + width - pad_x if placement == 'right'
      cy = y + pad_y if placement == 'top'
      cy = y + height - pad_y if placement == 'bottom'
      color = safe_color(info[:color])
      requested = info[:size].to_f
      requested = 128.0 if requested <= 0
      available = orientation == 'horizontal' ? width : height
      length = [[requested * scale, 8.0].max, [available - 2 * (orientation == 'horizontal' ? pad_x : pad_y), 34.0].max].min
      length = [length, available * 0.66].min
      half = length / 2.0
      dx = orientation == 'horizontal' ? half : 0.0
      dy = orientation == 'vertical' ? half : 0.0
      x1 = cx - dx; y1 = cy - dy; x2 = cx + dx; y2 = cy + dy
      common = %(stroke="#{color}" stroke-linecap="round")
      case style
      when 'knob'
        [%(<circle cx="#{cx.round(1)}" cy="#{cy.round(1)}" r="3.2" fill="#{color}" stroke="#27364b" stroke-width="0.5"/>),
         %(<circle cx="#{(cx - 0.8).round(1)}" cy="#{(cy - 0.8).round(1)}" r="0.8" fill="#ffffff" fill-opacity="0.65"/>)]
      when 'edge'
        if orientation == 'horizontal'
          [%(<rect x="#{x1.round(1)}" y="#{(cy - 1.7).round(1)}" width="#{length.round(1)}" height="3.4" rx="1" fill="#{color}" stroke="#27364b" stroke-width="0.45"/>)]
        else
          [%(<rect x="#{(cx - 1.7).round(1)}" y="#{y1.round(1)}" width="3.4" height="#{length.round(1)}" rx="1" fill="#{color}" stroke="#27364b" stroke-width="0.45"/>)]
        end
      when 'cup_pull'
        if orientation == 'horizontal'
          [%(<polyline points="#{x1.round(1)},#{(cy - 2).round(1)} #{x1.round(1)},#{(cy + 2).round(1)} #{x2.round(1)},#{(cy + 2).round(1)} #{x2.round(1)},#{(cy - 2).round(1)}" fill="none" #{common} stroke-width="2.2"/>)]
        else
          [%(<polyline points="#{(cx - 2).round(1)},#{y1.round(1)} #{(cx + 2).round(1)},#{y1.round(1)} #{(cx + 2).round(1)},#{y2.round(1)} #{(cx - 2).round(1)},#{y2.round(1)}" fill="none" #{common} stroke-width="2.2"/>)]
        end
      when 'ring_pull'
        [%(<circle cx="#{cx.round(1)}" cy="#{(cy + 2).round(1)}" r="#{[half, 7].min.round(1)}" fill="none" #{common} stroke-width="1.8"/>),
         %(<circle cx="#{cx.round(1)}" cy="#{(cy - [half, 7].min + 1).round(1)}" r="2" fill="#{color}"/>)]
      when 'leather_tab'
        [%(<line x1="#{x1.round(1)}" y1="#{y1.round(1)}" x2="#{x2.round(1)}" y2="#{y2.round(1)}" #{common} stroke-width="4.2"/>),
         %(<circle cx="#{x1.round(1)}" cy="#{y1.round(1)}" r="1.3" fill="#d9c49a"/>)]
      when 'recessed_pull'
        rw = orientation == 'horizontal' ? length : 6.0; rh = orientation == 'vertical' ? length : 6.0
        [%(<rect x="#{(cx - rw / 2).round(1)}" y="#{(cy - rh / 2).round(1)}" width="#{rw.round(1)}" height="#{rh.round(1)}" rx="3" fill="none" #{common} stroke-width="2"/>)]
      when 'arch', 'bow'
        if orientation == 'horizontal'
          [%(<polyline points="#{x1.round(1)},#{cy.round(1)} #{cx.round(1)},#{(cy - 4).round(1)} #{x2.round(1)},#{cy.round(1)}" fill="none" #{common} stroke-width="2.2"/>)]
        else
          [%(<polyline points="#{cx.round(1)},#{y1.round(1)} #{(cx + 4).round(1)},#{cy.round(1)} #{cx.round(1)},#{y2.round(1)}" fill="none" #{common} stroke-width="2.2"/>)]
        end
      else
        marks = [%(<line x1="#{x1.round(1)}" y1="#{y1.round(1)}" x2="#{x2.round(1)}" y2="#{y2.round(1)}" #{common} stroke-width="#{style == 'square_bar' ? '3.0' : '2.3'}"/>)]
        if style == 't_bar'
          stem = 4.0
          marks << (orientation == 'horizontal' ? %(<line x1="#{cx.round(1)}" y1="#{cy.round(1)}" x2="#{cx.round(1)}" y2="#{(cy + stem).round(1)}" #{common} stroke-width="1.2"/>) : %(<line x1="#{cx.round(1)}" y1="#{cy.round(1)}" x2="#{(cx + stem).round(1)}" y2="#{cy.round(1)}" #{common} stroke-width="1.2"/>))
        else
          marks << %(<circle cx="#{x1.round(1)}" cy="#{y1.round(1)}" r="1.2" fill="#{color}"/>)
          marks << %(<circle cx="#{x2.round(1)}" cy="#{y2.round(1)}" r="1.2" fill="#{color}"/>)
        end
        marks
      end
    end

    # FRONT elevation: carcass front with door/drawer divisions, a recessed
    # toe-kick band, and a worktop cap for base cabinets.
    def draw_island_front(x, y, width, height, scale, spec, instance, export_opts = nil)
      recipe = island_recipe_hash(spec)
      return [rectline(x, y, width * scale, height * scale)] unless recipe

      body_height = recipe['body_height'].to_f
      plinth_height = recipe['plinth_h'].to_f
      cabinet_height = body_height + plinth_height
      top_thickness = height.to_f - cabinet_height
      top_thickness = spec['countertop_thickness'].to_f if top_thickness <= 0
      top_thickness = Builder::CTOP_THICK.to_f if top_thickness <= 0
      module_y = y + top_thickness * scale
      module_x = x + recipe['left_overhang'].to_f * scale
      base_style = (spec['base'] || 'plinth').to_s
      handle_info = handle_visual_spec(spec, instance, 'Island')
      swing = swing_for(spec, export_opts)
      output = [rectline(x, y, width * scale, [top_thickness * scale, 2.0].max)]

      recipe['modules'].each do |item|
        module_width = item['width'].to_f
        next if module_width <= 0

        front = item['front'].to_s == 'drawers' ? 'drawers' : 'door'
        drawers = front == 'drawers' ? [[item['drawers'].to_i, 1].max, 5].min : 0
        double = double_door?(item, module_width)
        hinge = item['hinge'].to_s == 'right' ? 'right' : 'left'
        shelves = if front == 'door' && (!export_opts || export_opts['show_shelves'])
                    [[item['shelves'].to_i, 0].max, 6].min
                  else
                    0
                  end
        swing_apex = swing != 'off' && front == 'door' ? swing : nil
        output.concat(
          draw_front(
            module_x, module_y, module_width, cabinet_height, plinth_height,
            front, drawers, double, scale, false, hinge, swing_apex, shelves,
            nil, base_style, spec['style'], handle_info, :top,
            front_reveal_for(spec), frame_width_for(spec)
          )
        )
        module_x += module_width * scale
      end
      output
    rescue StandardError => e
      KitchenCrafter.log_error('draw_island_front', e)
      [rectline(x, y, width * scale, height * scale)]
    end

    def draw_front(x, y, w, ht, legh, fk, ndr, double, s, worktop, hinge = 'left', swing_apex = nil, shelves_n = 0, rows = nil, base_style = 'plinth', door_style = nil, handle_info = nil, door_grip = :top, front_reveal_mm = nil, frame_width_mm = nil, spec = {})
      if WASTE_SORTING_FRONTS.include?(fk.to_s)
        return waste_sorting_front_svg(
          x, y, w, ht, legh, s, worktop, fk, door_style,
          handle_info, base_style, front_reveal_mm, frame_width_mm
        )
      end
      if fk.to_s == BUILT_IN_DISHWASHER_598_FRONT
        return built_in_dishwasher_598_front_svg(
          x, y, w, ht, legh, s, worktop, door_style,
          handle_info, base_style, front_reveal_mm, frame_width_mm
        )
      end
      if fk.to_s == UNDER_COUNTER_FRIDGE_FRONT
        return under_counter_fridge_front_svg(
          x, y, w, ht, s, worktop, hinge
        )
      end

      o = []
      fw = w * s
      body_h = (ht - legh) * s
      reveal_mm = front_reveal_mm.to_f
      reveal_mm = front_reveal_for({}) if reveal_mm <= 0
      frame_mm = frame_width_mm.to_f
      frame_mm = frame_width_for({}) if frame_mm <= 0
      rev = reveal_mm * s
      frame_inset = frame_mm * s
      # A custom layout can mix glazed and solid sections, so the section being
      # drawn may override the cabinet-wide front style.
      row_style = nil
      leaf = lambda do |lx, ly, lw, lh, grip = door_grip, side = hinge, kind = 'door'|
        o << rectline(lx, ly, lw, lh)
        effective_style = row_style || door_style
        visual_style = kind.to_s == 'drawer' && effective_style.to_s == 'glass' ? 'shaker' : effective_style
        o.concat(front_style_marks(visual_style, lx, ly, lw, lh, grip, frame_inset))
        o.concat(front_handle_marks(handle_info, lx, ly, lw, lh, s, kind, side, grip))
      end
      door_row = lambda do |row_y, row_h, grip|
        if double
          half = fw / 2.0
          lw = half - 1.5 * rev
          left_x = x + rev
          right_x = x + half + 0.5 * rev
          leaf.(left_x, row_y, lw, row_h, grip, 'left', 'door')
          leaf.(right_x, row_y, lw, row_h, grip, 'right', 'door')
          if swing_apex
            o.concat(door_swing(left_x, row_y, lw, row_h, 'left', swing_apex))
            o.concat(door_swing(right_x, row_y, lw, row_h, 'right', swing_apex))
          end
        else
          width = fw - 2 * rev
          left_x = x + rev
          leaf.(left_x, row_y, width, row_h, grip, hinge, 'door')
          o.concat(door_swing(left_x, row_y, width, row_h, hinge, swing_apex)) if swing_apex
        end
      end

      o << rectline(x - 7, y - 6, fw + 14, 6) if worktop   # worktop cap, overhanging
      o << rectline_heavy(x, y, fw, body_h)                 # carcass front

      if %w[custom display].include?(fk.to_s) && rows
        # Sectioned front: draw each row (top→bottom) at its true height share.
        total = rows.reduce(0.0) { |sum, r| sum + (r['height'] || r[:height]).to_f }
        total = 1.0 if total <= 0
        ry = y
        rows.each do |row|
          rh_px = body_h * (row['height'] || row[:height]).to_f / total
          rtype = (row['type'] || row[:type]).to_s
          declared = (row['style'] || row[:style]).to_s
          row_style = declared.empty? ? nil : declared
          sy = ry + rev
          sh = rh_px - 2 * rev
          row_grip = if door_grip.to_s == 'mixed'
                       ry + rh_px / 2.0 < y + body_h / 2.0 ? :bottom : :top
                     else
                       door_grip
                     end
          if sh > 2 && rtype != 'open'   # open sections show the bare carcass
            if rtype == 'door'
              door_row.(sy, sh, row_grip)
            elsif %w[drawer drawers].include?(rtype)
              leaf.(x + rev, sy, fw - 2 * rev, sh, :top, hinge, 'drawer')
            end
          end
          ry += rh_px
        end
        row_style = nil
      elsif %w[open open_shelf none].include?(fk.to_s) || (fk == 'door' && spec['doors'] == 'open')
        # Intentionally open: the carcass outline and harvested shelf lines are
        # the front elevation; do not invent a slab door.
      elsif fk == 'drawers'
        n = bounded_drawer_count(ndr, 3)
        top = y + rev
        heights = Builder.drawer_front_heights(ht - legh, n, spec['drawer_profile'], fk, reveal_mm)
        heights.reverse_each do |height|
          dh = height * s
          leaf.(x + rev, top, fw - 2 * rev, dh, :top, hinge, 'drawer')
          top += dh + rev
        end
      else
        dh = body_h - 2 * rev
        split = if door_grip.to_s == 'mixed' && SWING_FRONTS.include?(fk.to_s)
                  tall_door_split((ht - legh) - 2 * reveal_mm, reveal_mm)
                end
        if split
          lower_mm, upper_mm = split
          usable = body_h - 3 * rev
          upper_h = usable * upper_mm / (upper_mm + lower_mm)
          lower_h = usable - upper_h
          door_row.(y + rev, upper_h, :bottom)
          door_row.(y + 2 * rev + upper_h, lower_h, :top)
        else
          door_row.(y + rev, dh, door_grip)
        end
      end

      # Internal shelves — dashed hidden lines across the interior width, evenly
      # spaced like build_shelves (n shelves → n+1 gaps).
      if shelves_n > 0
        (1..shelves_n).each do |i|
          yy = y + body_h * i.to_f / (shelves_n + 1)
          o << shelf_line(x + rev, yy, x + fw - rev)
        end
      end

      if legh > 0
        py = y + body_h
        o << %(<line x1="#{x.round(1)}" y1="#{py.round(1)}" x2="#{(x + fw).round(1)}" y2="#{py.round(1)}" stroke="#{LINE}" stroke-width="1"/>)
        case base_style
        when 'builtin'
          o << rectline(x, py, fw, legh * s)
        when 'legs'
          leg_w = [18 * s, 4].max
          o << rectline(x + fw * 0.15, py, leg_w, legh * s)
          o << rectline(x + fw * 0.85 - leg_w, py, leg_w, legh * s)
        else
          o << rectline(x + 5, py, fw - 10, legh * s)
        end
      end
      o
    end

    # Closed fronts plus restrained hidden-line product cues. The furniture
    # panels remain the primary elevation; dashed outlines identify the fixed
    # purchased carrier and the protected under-sink service zone.
    def waste_sorting_front_svg(x, y, width_mm, height_mm, plinth_mm,
                                scale, worktop, front, door_style,
                                handle_info, base_style = 'plinth',
                                front_reveal_mm = nil, frame_width_mm = nil)
      width = width_mm.to_f * scale
      body_h_mm = [height_mm.to_f - plinth_mm.to_f, 1.0].max
      body_h = body_h_mm * scale
      utility_h_mm = [WASTE_SORTING_UTILITY_FRONT_HEIGHT_MM,
                      body_h_mm - WASTE_SORTING_BIN_HEIGHT_MM - 44.0].min
      utility_h_mm = [utility_h_mm, 120.0].max
      utility_h = utility_h_mm * scale
      lower_h = body_h - utility_h
      split_y = y + utility_h
      reveal_mm = front_reveal_mm.to_f
      reveal_mm = front_reveal_for({}) if reveal_mm <= 0
      frame_mm = frame_width_mm.to_f
      frame_mm = frame_width_for({}) if frame_mm <= 0
      reveal = reveal_mm * scale
      frame_inset = frame_mm * scale
      under_sink = front.to_s == UNDER_SINK_WASTE_SORTING_600_FRONT
      out = []

      out << rectline(x - 7, y - 6, width + 14, 6) if worktop
      out << rectline_heavy(x, y, width, body_h)
      out << rectline(x + reveal, y + reveal,
                      width - 2.0 * reveal,
                      [utility_h - 2.0 * reveal, 1.0].max)
      out.concat(front_style_marks(
        door_style, x + reveal, y + reveal,
        width - 2.0 * reveal,
        [utility_h - 2.0 * reveal, 1.0].max,
        under_sink ? :bottom : :top, frame_inset
      ))
      unless under_sink
        out.concat(front_handle_marks(
          handle_info, x + reveal, y + reveal,
          width - 2.0 * reveal,
          [utility_h - 2.0 * reveal, 1.0].max,
          scale, 'drawer', 'left', :top
        ))
      end
      out << rectline(x + reveal, split_y + reveal,
                      width - 2.0 * reveal,
                      [lower_h - 2.0 * reveal, 1.0].max)
      out.concat(front_style_marks(
        door_style, x + reveal, split_y + reveal,
        width - 2.0 * reveal,
        [lower_h - 2.0 * reveal, 1.0].max, :top, frame_inset
      ))
      out.concat(front_handle_marks(
        handle_info, x + reveal, split_y + reveal,
        width - 2.0 * reveal,
        [lower_h - 2.0 * reveal, 1.0].max,
        scale, 'drawer', 'left', :top
      ))

      product_width_mm = under_sink ? WASTE_SORTING_20L_WIDTH_MM :
                                      WASTE_SORTING_40L_WIDTH_MM
      product_width = product_width_mm * scale
      product_height = WASTE_SORTING_BIN_HEIGHT_MM * scale
      product_x = under_sink ? x + 19.0 * scale :
                               x + (width - product_width) / 2.0
      product_y = y + body_h - product_height - 16.0 * scale
      out << %(<rect x="#{product_x.round(1)}" y="#{product_y.round(1)}" width="#{product_width.round(1)}" height="#{product_height.round(1)}" rx="2" fill="none" stroke="#{SHELF}" stroke-width="0.8" stroke-dasharray="4 3"/>)
      unless under_sink
        mid_x = product_x + product_width / 2.0
        out << %(<line x1="#{mid_x.round(1)}" y1="#{product_y.round(1)}" x2="#{mid_x.round(1)}" y2="#{(product_y + product_height).round(1)}" stroke="#{SHELF}" stroke-width="0.7" stroke-dasharray="4 3"/>)
      end
      label = under_sink ? '2 × 10 L · 20 L' : '4 × 10 L · 40 L'
      out << %(<text x="#{(product_x + product_width / 2.0).round(1)}" y="#{(product_y + product_height / 2.0).round(1)}" font-size="7" text-anchor="middle" fill="#{SHELF}">#{esc(label)}</text>)

      if under_sink
        bowl_w = [260.0 * scale, width * 0.52].min
        bowl_x = x + (width - bowl_w) / 2.0
        bowl_y = y + 18.0 * scale
        out << %(<path d="M #{bowl_x.round(1)} #{bowl_y.round(1)} Q #{(x + width / 2.0).round(1)} #{(bowl_y + 76.0 * scale).round(1)} #{(bowl_x + bowl_w).round(1)} #{bowl_y.round(1)}" fill="none" stroke="#{SHELF}" stroke-width="0.8" stroke-dasharray="4 3"/>)
        service_x = x + width - UNDER_SINK_WASTE_REAR_SERVICE_MM * scale
        out << %(<line x1="#{service_x.round(1)}" y1="#{split_y.round(1)}" x2="#{service_x.round(1)}" y2="#{(y + body_h).round(1)}" stroke="#9a5b0b" stroke-width="0.8" stroke-dasharray="3 2"/>)
      end

      if plinth_mm.to_f > 0
        plinth_y = y + body_h
        if %w[legs metal].include?(base_style.to_s)
          foot_w = [22.0 * scale, 4.0].max
          out << rectline(x + width * 0.12, plinth_y, foot_w,
                          plinth_mm.to_f * scale)
          out << rectline(x + width * 0.88 - foot_w, plinth_y, foot_w,
                          plinth_mm.to_f * scale)
        else
          out << rectline(x + 5, plinth_y, width - 10,
                          plinth_mm.to_f * scale)
        end
      end
      out
    end

    # Empty, front-vented stainless/glass bar-fridge elevation. The appliance
    # stands on the floor inside the 600 mm bay; it does not inherit the host's
    # toe kick or cabinet front.
    def under_counter_fridge_front_svg(x, y, width_mm, height_mm, scale,
                                       worktop, hinge = 'right')
      width = width_mm.to_f * scale
      height = height_mm.to_f * scale
      product_height_mm = [[height_mm.to_f - 10.0,
                            UNDER_COUNTER_FRIDGE_MIN_HEIGHT_MM].max,
                           UNDER_COUNTER_FRIDGE_MAX_HEIGHT_MM].min
      product_width = UNDER_COUNTER_FRIDGE_WIDTH_MM * scale
      product_height = product_height_mm * scale
      product_x = x + (width - product_width) / 2.0
      product_y = y + height - product_height
      grille_mm = 82.0 +
                   (product_height_mm - UNDER_COUNTER_FRIDGE_MIN_HEIGHT_MM)
      grille_height = grille_mm * scale
      door_y = product_y + 6.0 * scale
      door_height = [product_height - grille_height - 10.0 * scale, 1.0].max
      frame = 43.0 * scale
      rail = 42.0 * scale
      glass_x = product_x + frame
      glass_y = door_y + rail
      glass_width = [product_width - 2.0 * frame, 1.0].max
      glass_height = [door_height - 2.0 * rail, 1.0].max
      out = []
      out << rectline(x - 7, y - 6, width + 14, 6) if worktop
      out << rectline_heavy(product_x, product_y, product_width, product_height)
      out << rectline(product_x, product_y + product_height - grille_height,
                      product_width, grille_height)
      10.times do |index|
        vent_y = product_y + product_height - grille_height +
                 (12.0 + index * [(grille_mm - 24.0) / 10.0, 4.0].max) * scale
        out << %(<line x1="#{(product_x + 24.0 * scale).round(1)}" y1="#{vent_y.round(1)}" x2="#{(product_x + product_width - 24.0 * scale).round(1)}" y2="#{vent_y.round(1)}" stroke="#{SHELF}" stroke-width="0.8"/> )
      end
      out << rectline(product_x, door_y, product_width, door_height)
      out << %(<rect x="#{glass_x.round(1)}" y="#{glass_y.round(1)}" width="#{glass_width.round(1)}" height="#{glass_height.round(1)}" fill="#17252b" fill-opacity="0.42" stroke="#{SHELF}" stroke-width="0.8"/> )
      3.times do |index|
        shelf_y = glass_y + glass_height * (index + 1).to_f / 4.0
        out << %(<line x1="#{(glass_x + 10.0 * scale).round(1)}" y1="#{shelf_y.round(1)}" x2="#{(glass_x + glass_width - 10.0 * scale).round(1)}" y2="#{shelf_y.round(1)}" stroke="#{SHELF}" stroke-width="0.8"/> )
      end
      handle_x = hinge.to_s == 'left' ?
        product_x + product_width - 43.0 * scale : product_x + 43.0 * scale
      out << %(<line x1="#{handle_x.round(1)}" y1="#{(door_y + 78.0 * scale).round(1)}" x2="#{handle_x.round(1)}" y2="#{(door_y + door_height - 68.0 * scale).round(1)}" stroke="#8d9498" stroke-width="#{[8.0 * scale, 1.8].max.round(1)}" stroke-linecap="round"/> )
      out
    end

    # Closed furniture elevation over the exact purchased-product outline. The
    # installation opening, top infill and recessed plinth remain legible in
    # technical exports without exposing unsupported hidden dimensions.
    def built_in_dishwasher_598_front_svg(x, y, width_mm, height_mm, plinth_mm,
                                          scale, worktop, door_style,
                                          handle_info, base_style = 'plinth',
                                          front_reveal_mm = nil, frame_width_mm = nil)
      width = width_mm.to_f * scale
      height = height_mm.to_f * scale
      product_width = BUILT_IN_DISHWASHER_598_WIDTH_MM * scale
      product_height = BUILT_IN_DISHWASHER_598_HEIGHT_MM * scale
      product_x = x + (width - product_width) / 2.0
      product_y = y + height - product_height
      reveal_mm = front_reveal_mm.to_f
      reveal_mm = front_reveal_for({}) if reveal_mm <= 0
      frame_mm = frame_width_mm.to_f
      frame_mm = frame_width_for({}) if frame_mm <= 0
      reveal = reveal_mm * scale
      frame_inset = frame_mm * scale
      panel_bottom_mm = [plinth_mm.to_f + 2.0, 82.0].max
      panel_top_mm = [BUILT_IN_DISHWASHER_598_HEIGHT_MM - 2.0,
                      height_mm.to_f - 2.0].min
      panel_y = y + (height_mm.to_f - panel_top_mm) * scale
      panel_h = [panel_top_mm - panel_bottom_mm, 1.0].max * scale
      panel_x = x + reveal
      panel_w = width - 2.0 * reveal
      out = []
      out << rectline(x - 7, y - 6, width + 14, 6) if worktop
      out << rectline_heavy(x, y, width, height)
      out << %(<rect x="#{product_x.round(1)}" y="#{product_y.round(1)}" width="#{product_width.round(1)}" height="#{product_height.round(1)}" fill="none" stroke="#{SHELF}" stroke-width="0.8" stroke-dasharray="4 3"/>)
      out << rectline(panel_x, panel_y, panel_w, panel_h)
      out.concat(front_style_marks(
        door_style, panel_x, panel_y, panel_w, panel_h, :top, frame_inset
      ))
      out.concat(front_handle_marks(
        handle_info, panel_x, panel_y, panel_w, panel_h,
        scale, 'drawer', 'left', :top
      ))

      if height_mm.to_f > BUILT_IN_DISHWASHER_OPENING_HEIGHT_MM + 8.0
        infill_bottom = y +
          (height_mm.to_f - BUILT_IN_DISHWASHER_OPENING_HEIGHT_MM) * scale
        out << rectline(x + reveal, y + reveal,
                        width - 2.0 * reveal,
                        [infill_bottom - y - 2.0 * reveal, 1.0].max)
      end
      control_y = y +
                  (height_mm.to_f - BUILT_IN_DISHWASHER_598_HEIGHT_MM + 55.0) * scale
      out << %(<line x1="#{(product_x + 7).round(1)}" y1="#{control_y.round(1)}" x2="#{(product_x + product_width - 7).round(1)}" y2="#{control_y.round(1)}" stroke="#{SHELF}" stroke-width="0.7" stroke-dasharray="2 2"/>)
      if plinth_mm.to_f > 0
        plinth_y = y + (height_mm.to_f - plinth_mm.to_f) * scale
        if %w[legs metal].include?(base_style.to_s)
          foot_w = [22.0 * scale, 4.0].max
          out << rectline(x + width * 0.12, plinth_y, foot_w,
                          plinth_mm.to_f * scale)
          out << rectline(x + width * 0.88 - foot_w, plinth_y, foot_w,
                          plinth_mm.to_f * scale)
        else
          out << rectline(x + 5, plinth_y, width - 10,
                          plinth_mm.to_f * scale)
        end
      end
      out
    end

    # Door-swing triangle for one leaf. hinge = side the hinges are on
    # ('left'|'right'); apex = which side the point goes ('hinge'|'latch') — the
    # regional convention. Two lines run from the full base edge to the midpoint
    # of the far edge, forming the classic elevation swing symbol.
    def door_swing(dx, dy, dw, dh, hinge, apex)
      hinge_x = hinge == 'right' ? dx + dw : dx
      latch_x = hinge == 'right' ? dx : dx + dw
      base_x  = apex == 'hinge' ? latch_x : hinge_x
      apex_x  = apex == 'hinge' ? hinge_x : latch_x
      ay = dy + dh / 2.0
      [swing_line(base_x, dy, apex_x, ay), swing_line(base_x, dy + dh, apex_x, ay),
       %(<circle cx="#{hinge_x.round(1)}" cy="#{ay.round(1)}" r="2.2" fill="#{SWING}"/>)]
    end

    def swing_line(x1, y1, x2, y2)
      %(<line x1="#{x1.round(1)}" y1="#{y1.round(1)}" x2="#{x2.round(1)}" y2="#{y2.round(1)}" stroke="#{SWING}" stroke-width="0.9" stroke-dasharray="5 3"/>)
    end

    # Horizontal dashed hidden line for an internal shelf.
    def shelf_line(x1, y, x2)
      %(<line x1="#{x1.round(1)}" y1="#{y.round(1)}" x2="#{x2.round(1)}" y2="#{y.round(1)}" stroke="#{SHELF}" stroke-width="1" stroke-dasharray="4 3"/>)
    end

    # SIDE elevation: depth profile with the toe-kick notch at the bottom front
    # (front = left) and a worktop overhang for base cabinets.
    def draw_side(x, y, dt, ht, legh, s, worktop, shelves_n = 0, base_style = 'plinth')
      o = []
      sw = dt * s
      sh = ht * s
      o << rectline(x - 8, y - 6, sw + 8, 6) if worktop     # worktop overhang (front)
      if legh > 0
        if base_style == 'builtin'
          o << rectline(x, y, sw, sh)
          o << %(<line x1="#{x}" y1="#{(y + sh - legh * s).round(1)}" x2="#{x + sw}" y2="#{(y + sh - legh * s).round(1)}" stroke="#{LINE}"/>)
        elsif base_style == 'legs'
          o << rectline(x, y, sw, sh - legh * s)
          leg_w = [18 * s, 4].max
          o << rectline(x + sw * 0.18, y + sh - legh * s, leg_w, legh * s)
          o << rectline(x + sw * 0.82 - leg_w, y + sh - legh * s, leg_w, legh * s)
        else
          pr = PLINTH_RECESS * s
          ph = legh * s
          pts = [[x, y], [x + sw, y], [x + sw, y + sh],
                 [x + pr, y + sh], [x + pr, y + sh - ph], [x, y + sh - ph]]
          o << polyline_closed(pts)
        end
      else
        o << rectline(x, y, sw, sh)
      end
      # Same shelves as the FRONT, seen edge-on: dashed lines across the depth.
      if shelves_n > 0
        body_h = (ht - legh) * s
        (1..shelves_n).each do |i|
          yy = y + body_h * i.to_f / (shelves_n + 1)
          o << shelf_line(x + 4, yy, x + sw - 4)
        end
      end
      o
    end

    # PLAN: dashed top-down footprint.
    def draw_plan(x, y, w, dt, s)
      [%(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{(w * s).round(1)}" height="#{(dt * s).round(1)}" fill="none" stroke="#{LINE}" stroke-width="1.2" stroke-dasharray="6 3"/>)]
    end

    # Architectural glazing notation for a glass door leaf: the frame's inner
    # aperture rectangle + a thin corner-to-corner diagonal pair across it.
    def glass_marks(x, y, w, h)
      m = [w * 0.18, h * 0.18, 9.0].min.round(1)   # frame width, capped
      ax = x + m
      ay = y + m
      aw = w - 2 * m
      ah = h - 2 * m
      return [] if aw < 4 || ah < 4

      d = ->(x1, y1, x2, y2) {
        %(<line x1="#{x1.round(1)}" y1="#{y1.round(1)}" x2="#{x2.round(1)}" y2="#{y2.round(1)}" stroke="#{LINE}" stroke-width="0.7"/>)
      }
      [rectline(ax, ay, aw, ah),
       d.(ax, ay + ah, ax + aw, ay),
       d.(ax, ay + ah * 0.55, ax + aw * 0.45, ay)]
    end

    def rectline(x, y, w, h)
      return '' if w <= 0 || h <= 0

      %(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{w.round(1)}" height="#{h.round(1)}" fill="none" stroke="#{LINE}" stroke-width="1.2"/>)
    end

    def rectline_heavy(x, y, w, h)
      return '' if w <= 0 || h <= 0
      %(<rect x="#{x.round(1)}" y="#{y.round(1)}" width="#{w.round(1)}" height="#{h.round(1)}" fill="none" stroke="#{LINE}" stroke-width="2"/>)
    end

    def hatch_rect(x, y, w, h)
      return [] if w < 8 || h < 8
      count = [(h / 13.0).floor, 20].min
      (1..count).map do |i|
        yy = y + i * h / (count + 1)
        %(<line x1="#{(x + 2).round(1)}" y1="#{yy.round(1)}" x2="#{(x + w - 2).round(1)}" y2="#{yy.round(1)}" stroke="#b8c2cc" stroke-width="0.35"/>)
      end
    end

    def polyline_closed(pts)
      d = pts.map { |px, py| "#{px.round(1)},#{py.round(1)}" }.join(' ')
      %(<polygon points="#{d}" fill="none" stroke="#{LINE}" stroke-width="1.2"/>)
    end

    def view_label(text, x, y)
      %(<text x="#{x.round}" y="#{(y + 8).round}" font-size="10" font-weight="bold" fill="#{LINE}">#{esc(text)}</text>)
    end

    # ========================================================================
    # Cut list — every individual board, harvested one by one from the real
    # geometry of each placed cabinet, with true Length × Width × Thickness.
    # ========================================================================
    # Recurse each placed cabinet into its named part-groups, aggregate
    # identical parts (same cabinet, same part, same size) into a Qty.
    def cut_list(records)
      part_schedules(records)[:panels]
    end

    def part_schedules(records)
      panels = {}
      hardware = {}
      records.each do |r|
        spec = r[:spec] || {}
        cabinet_parts = harvest_parts(r[:inst])
        cabinet_parts.each do |p|
          target = p[:kind] == 'hardware' ? hardware : panels
          display_label = if p[:kind] == 'hardware'
                            hardware_schedule_label(p, spec, r[:inst])
                          elsif r[:category].to_s == 'Island'
                            island_panel_schedule_label(p)
                          else
                            p[:label]
                          end
          key = [display_label, p[:l], p[:w], p[:t], p[:material], p[:grain], p[:edges], p[:geometry]]
          target[key] ||= { refs: [], label: display_label, l: p[:l], w: p[:w], t: p[:t],
                            material: p[:material].to_s.empty? ? 'Unspecified' : p[:material],
                            grain: p[:grain].to_s, edges: p[:edges].to_s,
                            locations: [], qty: 0 }
          target[key][:refs] << r[:num] unless target[key][:refs].include?(r[:num])
          location = p[:label].to_s
          if !location.empty? && !target[key][:locations].include?(location)
            target[key][:locations] << location
          end
          target[key][:qty] += 1
        end
        drawer_count = cabinet_parts.count do |part|
          part[:kind] != 'hardware' && part[:label].to_s =~ /Drawer.* › Front\z/i
        end
        modeled_slides = cabinet_parts.any? do |part|
          leaf = part[:label].to_s.split(' › ').last.to_s
          part[:kind] == 'hardware' &&
            %w[Slide Drawer\ Runner\ Pair].any? { |name| leaf.casecmp(name).zero? }
        end
        # Older cabinets did not contain hardware-tagged runner components, so
        # keep their synthesized runner-set row. New cabinets harvest either the
        # legacy loose Slide members or one purchased Drawer Runner Pair and
        # must not receive a duplicate synthetic row.
        if drawer_count > 0 && !modeled_slides
          runner = spec['runner_type'].to_s
          runner = 'soft-close runner' if runner.empty?
          quality = spec['hardware_quality'].to_s
          label = "Drawer runner set — #{runner.tr('_', ' ')}"
          label += " · #{quality}" unless quality.empty?
          key = [label, 0, 0, 0, '', '', '']
          hardware[key] ||= { refs: [], label: label, l: 0, w: 0, t: 0,
                              material: '', grain: '', edges: '', qty: 0 }
          hardware[key][:refs] << r[:num] unless hardware[key][:refs].include?(r[:num])
          hardware[key][:qty] += drawer_count
        end
      end
      normalize = lambda do |hash|
        hash.values.each { |row| row[:cabinet] = row[:refs].compact.join(',') }
        hash.values.sort_by { |row| [row[:refs].compact.first || 0, row[:label]] }
      end
      { panels: normalize.call(panels), hardware: normalize.call(hardware) }
    end

    # Island module ordinals are installation locations, not manufacturing part
    # identities. Use Builder's stable definition family so equal leaf
    # components aggregate like they do in OpenCutList, while retaining the full
    # paths in each row's locations collection.
    def island_panel_schedule_label(part)
      family = part[:family].to_s.strip
      return part[:label] if family.empty?

      code = part[:part_code].to_s.strip
      code.empty? ? family : "#{code} — #{family}"
    end

    def hardware_schedule_label(part, spec, instance)
      leaf = part[:label].to_s.split(' › ').last.to_s
      case leaf
      when 'Handle', 'Knob'
        "Handle — #{handle_description(spec, instance)}"
      when 'Hinge'
        model = spec['hinge_model'].to_s
        model = 'concealed hinge' if model.empty?
        angle = spec['hinge_angle'].to_f
        "Hinge — #{model.tr('_', ' ')}#{angle > 0 ? " · #{angle.round}°" : ''}"
      when 'Hinge Plate'
        'Hinge mounting plate'
      when 'Slide', 'Drawer Runner Pair'
        runner = spec['runner_type'].to_s
        runner = 'full-extension soft-close' if runner.empty?
        "Drawer runner pair — #{runner.tr('_', ' ')}"
      else
        family = part[:family].to_s.strip
        family.empty? ? (leaf.empty? ? part[:label] : leaf) : family
      end
    end

    def build_cutlist_csv(records, unit)
      factor, ulabel, dec = unit
      schedules = part_schedules(records)
      CSV.generate do |csv|
        csv << ['PANEL CUT LIST']
        csv << ['Cabinet refs', 'Part', "Long (#{ulabel})", "Short (#{ulabel})", "Thickness (#{ulabel})", 'Material', 'Grain', 'Edges', 'Qty']
        schedules[:panels].each do |r|
          csv << [r[:refs].join(','), r[:label], (r[:l] / factor).round(dec), (r[:w] / factor).round(dec),
                  (r[:t] / factor).round(dec), r[:material], r[:grain], r[:edges], r[:qty]]
        end
        csv << []
        csv << ['HARDWARE SCHEDULE']
        csv << ['Cabinet refs', 'Hardware', 'Envelope long', 'Envelope short', 'Envelope thick', 'Qty']
        schedules[:hardware].each do |r|
          csv << [r[:refs].join(','), r[:label], (r[:l] / factor).round(dec), (r[:w] / factor).round(dec),
                  (r[:t] / factor).round(dec), r[:qty]]
        end
      end
    end

    # Walk a placed cabinet's geometry and return one record per leaf board.
    def harvest_parts(inst)
      parts = []
      spec = Builder.settings_of(inst) || {}
      walk_parts(inst.definition.entities, [], parts, inst.transformation, inst.material, spec)
      parts
    rescue StandardError => e
      KitchenCrafter.log_error('harvest_parts', e)
      raise
    end

    # Depth-first walk. A container's own loose faces are one part; named
    # sub-groups (Carcass › Left Side, Drawer 1 › Box › Back, …) recurse so
    # every board is listed individually with its true local size.
    def walk_parts(entities, path, parts, parent_transform, inherited_material = nil, spec = {})
      entities.each do |e|
        next unless e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)

        nm  = (e.name || '').to_s.strip
        np  = nm.empty? ? path : path + [nm]
        transform = parent_transform * e.transformation
        current_material = e.material || inherited_material
        explicit_metadata = explicit_part_metadata(e, np, spec)

        # Hardware is built from many small sub-solids; list it once
        # as a single part using its overall envelope rather than descending.
        if hardware_part?(e, nm)
          parts << make_part_bb(np, e.definition.bounds, 'hardware', transform, current_material, spec, explicit_metadata)
          next
        end

        sub = sub_entities(e)
        faces = sub.grep(Sketchup::Face)
        unless faces.empty?
          part = make_part(np, faces, transform, current_material, spec, explicit_metadata)
          if front_schedule_part_kind(part)
            raw = part_attribute_value(e, Builder::PART_CACHE_ATTRIBUTE)
            signature = raw && JSON.parse(raw)
            front_index = signature.index('front') if signature.is_a?(Array)
            part[:front_style] = signature[front_index + 1] if front_index
          end
          parts << part
        end

        kids = sub.select { |x| x.is_a?(Sketchup::Group) || x.is_a?(Sketchup::ComponentInstance) }
        walk_parts(kids, np, parts, transform, current_material, spec) unless kids.empty?
      end
    end

    def sub_entities(e)
      e.is_a?(Sketchup::ComponentInstance) ? e.definition.entities : e.entities
    end

    # Size a part from the bounding box of its own faces, in their LOCAL frame —
    # so the cut size is correct regardless of how the cabinet was placed.
    def make_part(path, faces, transform, inherited_material = nil, spec = {}, explicit_metadata = {})
      bb = Geom::BoundingBox.new
      faces.each { |f| f.vertices.each { |v| bb.add(v.position) } }
      selected = panel_base_material(faces, inherited_material)
      part = part_from_bb(path, bb, 'panel', selected, transform, spec, explicit_metadata)
      # Edges in part-local coordinates distinguish bored and routed panels
      # with identical envelopes, independent of cabinet placement.
      if faces.all? { |face| face.respond_to?(:edges) }
        segments = faces.flat_map(&:edges).uniq.map do |edge|
          [edge.start, edge.end].map do |vertex|
            vertex.position.to_a.map { |v| (v.to_f * IN2MM).round(3) }
          end.sort
        end
        part[:geometry] = segments.sort
        painted_faces = faces.map do |face|
          finishes = [face.material, face.back_material].map do |finish|
            next unless finish
            [material_name(finish), (finish.color.to_a if finish.respond_to?(:color) && finish.color)]
          end
          next if finishes.compact.empty?
          points = face.vertices.map { |v| v.position.to_a.map { |n| (n.to_f * IN2MM).round(3) } }.sort
          JSON.generate([points, finishes])
        end.compact
        part[:face_finishes] = Digest::SHA256.hexdigest(JSON.generate(painted_faces.sort)) unless painted_faces.empty?
      end
      part
    end

    # Match OpenCutList's effective-material priority for manufactured boards.
    # The panel ComponentInstance owns/inherits its sheet stock, while a narrow
    # face can deliberately carry an Edge-typed band. That Edge face must never
    # replace the board stock in KCS's native cut list. If no usable inherited
    # material exists, fall back to the dominant non-Edge face material.
    def panel_base_material(faces, inherited_material = nil)
      if inherited_material && !Builder.edge_band_material?(inherited_material)
        return inherited_material
      end

      materials = Array(faces).map do |face|
        candidates = []
        candidates << face.material if face.respond_to?(:material)
        candidates << face.back_material if face.respond_to?(:back_material)
        candidates.compact.find { |material| !Builder.edge_band_material?(material) }
      end.compact
      dominant = materials.group_by { |material| material_name(material) }
                          .max_by { |_name, matches| matches.length }
      dominant ? dominant[1].first : nil
    rescue StandardError => e
      KitchenCrafter.log_error('export panel material resolution', e)
      inherited_material unless Builder.edge_band_material?(inherited_material)
    end

    # Size a part straight from a bounding box (used for hardware envelopes).
    def make_part_bb(path, bb, kind = 'panel', transform = Geom::Transformation.new, material = nil, spec = {}, explicit_metadata = {})
      part_from_bb(path, bb, kind, material, transform, spec, explicit_metadata)
    end

    def normalized_part_path(value)
      value.to_s.downcase.gsub(/[\u203a>\\\/]+/, ' ').gsub(/[^a-z0-9]+/, ' ').strip
    end

    def part_attribute_value(entity, key)
      dictionaries = [Builder::ADICT, Builder::LEGACY_ADICT,
                      'KitchenCabinetStudioPart', 'KCS Part',
                      PROJECT_DICT, LEGACY_PROJECT_DICT]
      sources = [entity]
      sources << entity.definition if entity.respond_to?(:definition)
      sources.each do |source|
        dictionaries.each do |dictionary|
          value = source.get_attribute(dictionary, key) rescue KitchenCrafter.swallow('exporter.rb:7490')
          return value unless value.nil? || value.to_s.strip.empty?
        end
      end
      nil
    end

    def explicit_part_metadata(entity, path, spec)
      full = normalized_part_path(path.join(' › '))
      leaf = normalized_part_path(path.last)
      rows = metadata_array(spec['part_metadata'] || spec['parts_metadata'] || spec['fabrication_parts'])
      matched = rows.find do |row|
        candidate = row['path'] || row[:path] || row['label'] || row[:label] || row['name'] || row[:name] || row['part'] || row[:part]
        normalized = normalized_part_path(candidate)
        !normalized.empty? && (normalized == full || normalized == leaf || full.end_with?(" #{normalized}"))
      end
      metadata = matched.is_a?(Hash) ? matched.dup : {}
      aliases = {
        'part_code' => %w[part_code code part_id],
        'part_family' => %w[part_family],
        'material' => %w[material material_name board_material],
        'grain_direction' => %w[grain_direction grain grain_axis],
        'edge_band' => %w[edge_band edges edge_banding],
        'edge_left' => %w[edge_left left_edge], 'edge_right' => %w[edge_right right_edge],
        'edge_top' => %w[edge_top top_edge], 'edge_bottom' => %w[edge_bottom bottom_edge]
      }
      aliases.each do |canonical, keys|
        value = keys.map { |key| part_attribute_value(entity, key) }.find { |candidate| !candidate.nil? }
        metadata[canonical] = value unless value.nil?
      end
      metadata
    rescue StandardError => e
      KitchenCrafter.log_error('explicit_part_metadata', e)
      {}
    end

    def part_metadata_value(metadata, *keys)
      keys.each do |key|
        value = metadata[key.to_s] || metadata[key.to_sym]
        return value unless value.nil? || value.to_s.strip.empty?
      end
      nil
    end

    def explicit_part_edges(metadata)
      value = part_metadata_value(metadata, 'edge_band', 'edges', 'edge_banding')
      if value.is_a?(Hash)
        return value.map { |edge, band| "#{edge.to_s.capitalize}: #{band}" }.join(' · ')
      elsif value.is_a?(Array)
        return value.join(' · ')
      elsif !value.to_s.strip.empty?
        return value.to_s
      end
      labels = [['L', 'edge_left', 'left_edge'], ['R', 'edge_right', 'right_edge'],
                ['T', 'edge_top', 'top_edge'], ['B', 'edge_bottom', 'bottom_edge']]
      labels.map do |label, *keys|
        edge = part_metadata_value(metadata, *keys)
        edge.to_s.strip.empty? ? nil : "#{label}: #{edge}"
      end.compact.join(' · ')
    end

    def material_name(material)
      return '' unless material

      material.respond_to?(:display_name) ? material.display_name.to_s : material.name.to_s
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:7555')
      material.to_s
    end

    def derived_part_grain(path, material, spec)
      stamped = spec['grain_direction'] || spec['grain']
      return stamped.to_s unless stamped.to_s.strip.empty?

      label = path.join(' ').downcase
      name = material_name(material).downcase
      return 'Horizontal' if label.include?('horizontal') || name.include?('horizontal')
      return 'Vertical' if label.include?('vertical') || name.include?('vertical')

      textured = material && material.respond_to?(:texture) && material.texture
      if textured
        matched = export_boolean(spec['match_grain'], false) ||
                  export_boolean(spec['grain_match'], false)
        matched ? 'Panel-directed' : 'As mapped'
      elsif spec['ftype'].to_s == 'color'
        'N/A (solid colour)'
      else
        ''
      end
    rescue StandardError => e
      KitchenCrafter.log_error('derived_part_grain', e)
      ''
    end

    def derived_part_edges(path, spec)
      label = path.join(' ').downcase
      derived = if label =~ /leaf|drawer front|blind front|frame front/
                  '4 sides (derived)'
                elsif label =~ /left side|right side|top|bottom|shelf/
                  'Front edge (derived)'
                elsif label.include?('plinth front')
                  'Top edge (derived)'
                elsif label.include?('back')
                  'None'
                else
                  ''
                end
      slots = finish_slots(spec)
      edge = finish_slot_label(slots, %w[edge edges edge_band], spec['edge'])
      return derived if edge.to_s.empty?
      return edge.to_s if derived.empty? || derived == 'None'

      "#{derived} · #{edge}"
    end

    def part_from_bb(path, bb, kind = 'panel', material = nil, transform = Geom::Transformation.new, spec = {}, explicit_metadata = {})
      # Axis lengths carry accumulated instance scaling while discarding
      # rotations, so an opened/rotated door keeps its true rectangular cut size.
      # Keep real local dimensions through scheduling.  A small precision cap
      # removes inch-conversion noise without turning valid 0.5 mm stock into a
      # different board size before aggregation or CSV generation.
      axis_dims = [bb.width * transform.xaxis.length, bb.height * transform.yaxis.length,
                   bb.depth * transform.zaxis.length].map { |x| (x * IN2MM).to_f.round(3) }
      dims = axis_dims.sort.reverse
      material_label = part_metadata_value(explicit_metadata, 'material', 'material_name', 'board_material').to_s
      material_label = material_name(material) if material_label.empty?
      grain = part_metadata_value(explicit_metadata, 'grain_direction', 'grain', 'grain_axis').to_s
      grain = derived_part_grain(path, material, spec) if grain.empty?
      edges = explicit_part_edges(explicit_metadata)
      edges = derived_part_edges(path, spec) if edges.empty?
      base_label = path.empty? ? '(part)' : path.join(' › ')
      part_code = part_metadata_value(explicit_metadata, 'part_code', 'code', 'part_id').to_s
      part_family = part_metadata_value(explicit_metadata, 'part_family').to_s
      fabrication_metadata_keys = explicit_metadata.keys.map(&:to_s) - ['part_family']
      display_label = part_code.empty? ? base_label : "#{part_code} — #{base_label}"
      { label: display_label, l: dims[0], w: dims[1], t: dims[2],
        x: axis_dims[0], y: axis_dims[1], z: axis_dims[2], kind: kind, material: material_label,
        grain: kind == 'hardware' ? '' : grain,
        edges: kind == 'hardware' ? '' : edges, part_code: part_code,
        family: part_family,
        metadata_source: fabrication_metadata_keys.empty? ? 'derived' : 'explicit' }
    end

    def cut_list_svg(rows, x, y, fmt)
      out = []
      total = rows.reduce(0) { |s, r| s + r[:qty] }
      out << %(<text x="#{x}" y="#{y.round}" font-size="14" font-weight="bold">Cut list — every part (#{total} pieces)</text>)
      yy = y + 22
      cols = %w[Cabinet Part Length Width Thick Qty]
      xs = [0, 150, 430, 520, 610, 690].map { |o| x + o }
      cols.each_with_index { |c, i| out << %(<text x="#{xs[i]}" y="#{yy.round}" font-size="11" font-weight="bold">#{esc(c)}</text>) }
      yy += 6
      out << %(<line x1="#{x}" y1="#{yy.round}" x2="#{x + 720}" y2="#{yy.round}" stroke="#bbb"/>)
      rows.each do |row|
        yy += 20
        vals = [row[:cabinet], row[:label], fmt.call(row[:l]), fmt.call(row[:w]), fmt.call(row[:t]), row[:qty].to_s]
        vals.each_with_index do |v, i|
          out << %(<text x="#{xs[i]}" y="#{yy.round}" font-size="10">#{esc(v)}</text>)
        end
        out << %(<line x1="#{x}" y1="#{(yy + 6).round}" x2="#{x + 720}" y2="#{(yy + 6).round}" stroke="#f0f0f0"/>)
      end
      out.join("\n")
    end

    # --- Small SVG primitives ----------------------------------------------
    def label(text, y)
      %(<text x="0" y="#{(y + 14).round}" font-size="13" font-weight="bold">#{esc(text)}</text>)
    end

    # Horizontal dimension between x1..x2 at baseline yb, 45° slash terminators.
    def dim_h(x1, x2, yb, text)
      [
        slash_h(x1, yb), slash_h(x2, yb),
        %(<line x1="#{x1.round(1)}" y1="#{yb.round(1)}" x2="#{x2.round(1)}" y2="#{yb.round(1)}" stroke="#666"/>),
        %(<text x="#{((x1 + x2) / 2).round(1)}" y="#{(yb - 3).round(1)}" font-size="9" text-anchor="middle" fill="#444">#{esc(text)}</text>)
      ].join("\n")
    end

    def slash_h(x, yb)
      return %(<line x1="#{x.round(1)}" y1="#{(yb-5).round(1)}" x2="#{x.round(1)}" y2="#{(yb+5).round(1)}" stroke="#666"/>) if @dimension_standard == 'manufacturing'
      return %(<circle cx="#{x.round(1)}" cy="#{yb.round(1)}" r="2.2" fill="#fff" stroke="#2f6f9f"/>) if @dimension_standard == 'installation'
      %(<line x1="#{(x - 4).round(1)}" y1="#{(yb + 4).round(1)}" x2="#{(x + 4).round(1)}" y2="#{(yb - 4).round(1)}" stroke="#666"/>)
    end

    # Vertical dimension between y1..y2 at column xb, rotated text, slash ticks.
    def dim_v(xb, y1, y2, text)
      ym = (y1 + y2) / 2.0
      [
        slash_v(xb, y1), slash_v(xb, y2),
        %(<line x1="#{xb.round(1)}" y1="#{y1.round(1)}" x2="#{xb.round(1)}" y2="#{y2.round(1)}" stroke="#666"/>),
        %(<text x="#{(xb - 3).round(1)}" y="#{ym.round(1)}" font-size="9" text-anchor="middle" fill="#444" transform="rotate(-90 #{(xb - 3).round(1)} #{ym.round(1)})">#{esc(text)}</text>)
      ].join("\n")
    end

    def install_dim_v(xb, y1, y2, text)
      dim_v(xb, y1, y2, text).gsub('#666', '#2f6f9f').gsub('#444', '#2f6f9f')
    end

    def slash_v(xb, y)
      return %(<line x1="#{(xb-5).round(1)}" y1="#{y.round(1)}" x2="#{(xb+5).round(1)}" y2="#{y.round(1)}" stroke="#666"/>) if @dimension_standard == 'manufacturing'
      return %(<circle cx="#{xb.round(1)}" cy="#{y.round(1)}" r="2.2" fill="#fff" stroke="#2f6f9f"/>) if @dimension_standard == 'installation'
      %(<line x1="#{(xb - 4).round(1)}" y1="#{(y - 4).round(1)}" x2="#{(xb + 4).round(1)}" y2="#{(y + 4).round(1)}" stroke="#666"/>)
    end

    def short(r)
      "#{r[:category]} #{r[:w].round}"
    end

    def esc(str)
      str.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
    end

    def esc_attr(str)
      esc(str).gsub('"', '&quot;').gsub("'", '&#39;')
    end

    def default_export_dir
      model = Sketchup.active_model
      return nil unless model

      model.path.empty? ? nil : File.dirname(model.path)
    rescue StandardError
      KitchenCrafter.report_rescue('exporter.rb:7703')
      nil
    end

    # Export filenames inherit the model name: smith_kitchen.skp → smith_kitchen_plan.svg
    def default_basename
      model = Sketchup.active_model
      return 'kitchen' unless model

      p = model.path.to_s
      return 'kitchen' if p.empty?

      base = File.basename(p, '.*').gsub(/[^\w-]+/, '_')
      base.empty? ? 'kitchen' : base
    rescue StandardError => e
      KitchenCrafter.log_error('default_basename', e)
      'kitchen'
    end
  end
end

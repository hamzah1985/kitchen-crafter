require 'minitest/autorun'
require 'minitest/mock'
require 'tmpdir'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/exporter'

# Keep this focused test executable by itself. Other combined-suite files also
# provide this method, but all tests stub it around model-dependent behavior.
module Sketchup
  def self.temp_dir
    Dir.tmpdir
  end unless respond_to?(:temp_dir)

  def self.active_model
    nil
  end unless respond_to?(:active_model)
end

module UI
  unless respond_to?(:select_directory)
    def self.select_directory(_options)
      nil
    end
  end

  unless respond_to?(:messagebox)
    def self.messagebox(*_args)
      0
    end
  end
end

MB_YESNO = 4 unless defined?(MB_YESNO)
IDYES = 6 unless defined?(IDYES)

class ExporterTest < Minitest::Test
  Export = KitchenCrafter::Export

  def test_successful_image_capture_is_quiet_unless_debug_is_enabled
    Dir.mktmpdir('kcs-image-console') do |root|
      view = Object.new
      def view.write_image(path, *_args)
        File.binwrite(path, 'image' * 150)
        true
      end
      Sketchup.stub(:temp_dir, root) do
        KitchenCrafter.stub(:debug?, false) do
          assert_output('', '') do
            image = Export.capture_view_image(view, 'Test view', 100, 100, 0)
            assert_equal 100, image[:pixel_width]
          end
        end
        KitchenCrafter.stub(:debug?, true) do
          assert_output(/image capture title=/, '') do
            refute_nil Export.capture_view_image(view, 'Test view', 100, 100, 0)
          end
        end
      end
    end
  end

  def test_recovered_image_failure_is_reported_and_keeps_its_fallback
    view = Object.new
    def view.write_image(*_args)
      raise IOError, 'simulated image failure'
    end
    reports = []
    Dir.mktmpdir('kcs-image-error') do |root|
      Sketchup.stub(:temp_dir, root) do
        KitchenCrafter.stub(:log_error, lambda { |*args| reports << args }) do
          capture_io { assert_nil Export.capture_view_image(view, 'Test view', 100, 100, 0) }
        end
      end
    end
    assert reports.any? { |args| args[1].is_a?(IOError) && args[1].message == 'simulated image failure' }
  end

  def test_bottom_freezer_exports_its_two_real_doors_and_fixed_envelope
    block = Export.freestanding_fridge_bottom_freezer_595_block({}, lambda { |mm| mm.to_s })
    assert_match(/330 L Grey Glass Bottom-Freezer Refrigerator/, block[:svg])
    assert_match(/linearGradient/, block[:svg])
    assert_match(/1900/, block[:svg])
    refute_match(/dispenser|3°|hitachi|homepro/i, block[:svg])
    out = []
    Export.dxf_freestanding_fridge_bottom_freezer_595_elevation(out, 0, 0)
    dxf = out.join("\n")
    assert_includes dxf, 'APPLIANCE_DOORS'
    assert_includes dxf, 'APPLIANCE_HANDLE_RAIL'
    refute_includes dxf, 'APPLIANCE_WATER_DISPENSER'
  end

  def test_qr_padding_always_starts_with_ec_for_odd_length_urls
    data = nil
    Export.stub(:qr_ecc, lambda { |codewords, _degree|
      data = codewords.dup
      Array.new(20, 0)
    }) do
      Export.qr_svg('a', 0, 0, 78)
    end

    assert_equal 80, data.length
    assert_equal [0xec, 0x11], data[3, 2]
  end

  def test_export_option_boolean_strings_cannot_enable_disabled_pages
    options = Export.parse_export_options(JSON.generate(
      'include_plan' => 'false',
      'include_cutlist' => '0',
      'include_hardware' => 'no',
      'include_images' => 'TRUE',
      'show_context' => 'unexpected'
    ))

    assert_equal false, options['include_plan']
    assert_equal false, options['include_cutlist']
    assert_equal false, options['include_hardware']
    assert_equal true, options['include_images']
    assert_equal true, options['show_context'],
                 'an unrecognised persisted value should use the safe default'
  end

  def test_sheet_state_keeps_newly_enabled_export_pages
    pages = [
      { key: 'plan', title: 'Plan', body: '<plan/>' },
      { key: 'elevation-A', title: 'Elevation A', body: '<elevation/>' }
    ]
    state = [{ 'key' => 'plan', 'visible' => true, 'copies' => 1 }]

    result = Export.apply_sheet_state(pages, state)

    assert_equal %w[plan elevation-A], result.map { |page| page[:key] },
                 'a sheet enabled after preview state was captured was dropped'
  end

  def test_unapproved_persisted_brand_logo_path_is_ignored
    Dir.mktmpdir('kc-logo-test') do |dir|
      path = File.join(dir, 'logo.svg')
      File.write(path, '<svg xmlns="http://www.w3.org/2000/svg" width="1" height="1"/>')
      model = ReferenceModel.new
      Sketchup.stub(:active_model, model) do
        options = Export.parse_export_options(JSON.generate('brand_logo' => path))
        assert_equal '', options['brand_logo']
      end
    end
  end

  def test_live_logo_approval_survives_option_normalization_but_is_not_persisted
    Dir.mktmpdir('kc-logo-test') do |dir|
      path = File.join(dir, 'logo.svg')
      File.write(path, '<svg xmlns="http://www.w3.org/2000/svg" width="1" height="1"/>')
      model = ReferenceModel.new
      Sketchup.stub(:active_model, model) do
        approved = Export.approve_brand_logo_path(path)
        assert_equal File.realpath(path), approved
        options = Export.parse_export_options(JSON.generate('brand_logo' => path))
        assert_equal approved, options['brand_logo']
      end
    end
  end

  def test_revision_baseline_requests_persistent_references
    source = File.read(
      File.expand_path('../kitchen_crafter/exporter.rb', __dir__), encoding: 'UTF-8'
    )
    assert_match(/prepare_export\(\s*JSON\.generate\(baseline_opts\),\s*true\s*\)/m, source)
  end

  def test_auto_composed_island_root_is_exported_as_one_island_record
    entity = Struct.new(:definition).new(Object.new)
    KitchenCrafter::Builder.stub(:settings_of, { 'auto_layout_role' => 'island' }) do
      assert Export.ours?(entity),
             'the exporter must harvest the composed island root as one record'
    end
  end

  class ReferenceEntity
    def initialize
      @attributes = {}
    end

    def get_attribute(dictionary, key, fallback = nil)
      @attributes.fetch([dictionary, key], fallback)
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end
  end

  class EqualReferenceEntity
    attr_reader :identity

    def initialize(identity)
      @identity = identity
      @attributes = {}
    end

    def ==(other)
      other.respond_to?(:identity) && identity == other.identity
    end

    def get_attribute(dictionary, key, fallback = nil)
      @attributes.fetch([dictionary, key], fallback)
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end
  end

  class ReferenceOccurrence
    attr_reader :entity, :occurrence_key

    def initialize(entity, occurrence_key)
      @entity = entity
      @occurrence_key = occurrence_key
    end

    def get_attribute(*args)
      entity.get_attribute(*args)
    end

    def set_attribute(*args)
      entity.set_attribute(*args)
    end
  end

  class ReferenceModel
    attr_reader :operations

    def initialize
      @attributes = {}
      @operations = []
    end

    def path
      ''
    end

    def get_attribute(dictionary, key, fallback = nil)
      @attributes.fetch([dictionary, key], fallback)
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end

    def start_operation(name, _disable_ui)
      @operations << [:start, name]
    end

    def commit_operation
      @operations << [:commit]
    end

    def abort_operation
      @operations << [:abort]
    end
  end

  TransformAxes = Struct.new(:xaxis, :yaxis, :zaxis)
  BoundsDimensions = Struct.new(:width, :height, :depth)
  HarvestTransform = Struct.new(:origin, :xaxis, :yaxis, :zaxis) do
    def *(point)
      point
    end
  end
  Scene = Struct.new(:name)

  class ScenePages
    attr_accessor :selected_page

    def initialize(scenes)
      @scenes = scenes
      @selected_page = scenes.first
    end

    def to_a
      @scenes.dup
    end
  end

  class BatchModel
    attr_reader :pages

    def initialize(scenes)
      @pages = ScenePages.new(scenes)
    end
  end

  def test_notes_use_each_cabinets_stamped_front_thickness
    model = ReferenceModel.new
    records = [
      cabinet_record('C001', 15, 615),
      cabinet_record('C002', 25, 625)
    ]
    runs = [{ label: 'A', face_key: '+Y', items: records }]

    text = nil
    Sketchup.stub(:active_model, model) do
      text = Export.build_notes_text(runs, records.length, [1.0, 'mm', 0])
    end

    assert_includes text, '600 × 880 × 600 mm (+15 mm door front)'
    assert_includes text, '600 × 880 × 600 mm (+25 mm door front)'
  end

  def test_large_legend_keeps_all_references_and_the_manufacturing_dimensions
    records = (1..18).map { |i| cabinet_record(format('C%03d', i), 19, 619) }
    legend = Export.build_legend(records, millimetre_formatter, 0, 0)[:svg]
    text = legend.scan(/<text[^>]*font-size="8.5">([^<]*)<\/text>/).flatten
    assert text.all? { |line| line.length <= 38 }
    assert_equal records.map { |r| r[:num] }, text.join(' ').scan(/C\d{3}/)
    assert_includes text.join(' '), '600mm x 880mm x 600mm carc. + 19mm front qty 18'
  end

  def test_services_paginate_and_measure_above_the_floor_below_the_outlet
    floor = { 'kind' => 'floor', 'minx' => 0, 'maxx' => 2000, 'miny' => 0,
              'maxy' => 2000, 'minz' => 2900, 'maxz' => 3000 }
    services = (1..50).map do |i|
      floor.merge('kind' => 'electrical', 'name' => format('Outlet%02d', i),
                  'minz' => 3450, 'maxz' => 3500)
    end
    opts = { '_context' => [floor] + services }
    transform = { w2p: lambda { |x, y| [x, y] } }
    pages = Export.stub(:plan_transform_for_export, transform) do
      Export.stub(:build_plan, '') do
        Export.build_services_pages([], [], [1, 'mm', 0], opts, 1123, 794)
      end
    end
    assert_equal 2, pages.size
    body = pages.map { |page| page[:body] }.join
    assert_equal 50, body.scan('AFF 450 mm').size
    assert_equal services.map { |item| item['name'] }, body.scan(/Outlet\d+/)
    pages.each do |page|
      page[:body].scan(/<text x="873" y="(\d+)"/).flatten.each { |y| assert_operator y.to_i, :<, 704 }
    end
  end

  def test_preflight_swing_warning_requires_two_actual_doors
    left = cabinet_record('C1', 19, 619).merge(s: 300)
    right = cabinet_record('C2', 19, 619).merge(s: 900)
    left[:spec]['hinge'] = 'right'
    right[:spec]['hinge'] = 'left'
    cabinets = [left, right]
    cabinets.each { |r| r[:spec]['swing_override'] = 'hinge' }
    runs = [{ items: cabinets, label: 'A', face_key: '+Y' }]
    warnings = lambda { Export.export_warnings(cabinets, runs, 0, { 'show_swings' => true, 'scale' => 'fit' }).grep(/door-swing conflict/) }
    cabinets.each { |r| r[:spec]['doors'] = 'single' }
    assert_equal 1, warnings.call.size
    cabinets.each { |r| r[:spec]['doors'] = 'open' }
    assert_empty warnings.call
  end

  def test_centre_installation_and_notes_keep_the_project_wall_name
    records = (1..3).map do |i|
      cabinet_record("C00#{i}", 19, 619).merge(s: 300 + 600 * (i - 1))
    end
    run = { label: 'A', face_key: '+Y', items: records }
    opts = { 'datum' => 'center', 'wall_names' => 'A=Sink wall' }
    page = Export.build_installation_page(run, [1, 'mm', 0], opts, 1123, 794)
    assert_equal %w[C002 C001 C003], page[:body].scan(/\d\. (C\d+)/).flatten
    assert_includes page[:title], 'Sink wall'
    notes = Sketchup.stub(:active_model, ReferenceModel.new) do
      Export.build_notes_text([run], 3, [25.4, 'in', 2], opts)
    end
    assert_includes notes, 'Sink wall'
    assert_includes notes, '23.62'
  end

  def test_fallback_front_schedule_and_drawer_elevation_use_real_cut_sizes
    record = cabinet_record('C001', 19, 389).merge(category: 'Wall', h: 800)
    record[:spec]['doors'] = 'single'
    assert_equal [[596, 796]], Export.inferred_front_schedule_parts(record).map { |r| r.values_at(:w, :h) }
    record[:front] = 'drawers'
    record[:spec].merge!('drawers' => 3, 'drawer_profile' => '25_25_50')
    heights = Export.inferred_front_schedule_parts(record).map { |r| r[:h] }
    assert_equal [396, 198, 198], heights
    svg = Export.draw_front(0, 0, 600, 800, 0, 'drawers', 3, false, 1, false,
                            'left', nil, 0, nil, 'plinth', 'smooth', nil, :top, 2, 50, record[:spec]).join
    leaves = svg.scan(/<rect x="2.0" y="([\d.]+)" width="596.0" height="([\d.]+)"/)
    assert_equal [[2, 198], [202, 198], [402, 396]], leaves.map { |r| r.map(&:to_f) }
  end

  def test_glazed_detail_shows_two_shelves_and_note_dimensions_use_selected_units
    spec = { 'category' => 'Wall', 'front' => 'glass_door', 'width' => 600.5, 'height' => 800,
             'depth' => 389, 'shelves' => 2, 'style' => 'shaker', 'note_text' => 'Check fit.' }
    record = cabinet_record('W001', 19, 389).merge(category: 'Wall', front: 'glass_door', w: 600.5, h: 800, spec: spec)
    counts = [false, true].map do |show|
      svg = Export.cabinet_block(spec, record, millimetre_formatter, 'show_shelves' => show)[:svg]
      svg.scan(/stroke-width="1" stroke-dasharray="4 3"/).length
    end
    assert_operator counts.last - counts.first, :>=, 2
    note = Export.export_note_rows([record], [], {}, [25.4, 'in', 2]).first
    assert_equal 'W 23.64 × H 31.5 × D 15.31 in', note[:dims]
  end

  def test_pdf_index_links_survive_a_renamed_and_reordered_cover
    pages = %w[Plan Index Elevation].map { |title| { title: title, w: 1123, h: 794, svg: '<svg/>' } }
    pages[1].merge!(title: 'Project index', cover: true)
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'index.pdf')
      Export.write_vector_pdf(pages, path, {})
      pdf = File.binread(path)
      assert_equal 2, pdf.scan('/Subtype /Link').length
      page_objects = pdf.scan(%r{/Type /Page\s.*?endobj}m)
      assert_equal [false, true, false], page_objects.map { |obj| obj.include?('/Annots') }
    end
  end

  def test_mirrored_worktop_keeps_its_authored_left_and_right_edge_codes
    record = { center: [0, 0], local_width_axis: [-1, 0], local_depth_axis: [0, 1],
               lateral: [1, 0], facing: [0, 1],
               spec: { 'worktop_edge_codes' => { 'left' => 'POLISHED', 'right' => 'RAW' } } }
    codes = Export.worktop_edge_code_map(record)
    assert_equal 'POLISHED', codes[Export.worktop_edge_side(record, [300, 0], [300, 600])]
    assert_equal 'RAW', codes[Export.worktop_edge_side(record, [-300, 0], [-300, 600])]
  end

  def test_vector_pdf_preserves_a_solid_logo_and_a_vertical_appliance_gradient
    solid = '<svg><path d="M 2 2 L 18 2 L 18 18 Z"/></svg>'
    commands = Export.svg_page_to_pdf(solid, 20, 20, 20, 20)
    assert_match(/h\s+f\b/, commands)
    gradient = '<svg><defs><linearGradient id="glass" x2="0" y2="1">' +
               '<stop offset="0" stop-color="#ffffff"/><stop offset="1" stop-color="#333333"/>' +
               '</linearGradient></defs><rect width="20" height="20" fill="url(#glass)"/></svg>'
    bands = Export.svg_page_to_pdf(gradient, 20, 20, 20, 20).scan(/([\d.]+) [\d.]+ [\d.]+ rg [^\n]+ re f/)
    assert_equal 64, bands.size
    assert_operator bands.first.first.to_f, :>, 0.99
    assert_operator bands.last.first.to_f, :<, 0.21
  end

  def test_saved_svg_preserves_each_page_font_and_view_box
    pages = ['Georgia', 'Arial'].map do |font|
      { w: 100, h: 50, svg: %(<svg viewBox="0 0 100 50" font-family="#{font}"><text>Note</text></svg>) }
    end
    svg = REXML::Document.new(Export.pages_to_svg(pages))
    fonts = svg.root.get_elements('g/svg').map { |el| el.attributes['font-family'] }
    assert_equal ['Georgia', 'Arial'], fonts
  end

  def test_direct_pdf_uses_the_jpeg_frame_channel_count
    [1, 3, 4].each do |channels|
      components = (1..channels).map { |i| [i, 0x11, 0].pack('C*') }.join
      data = [0xff, 0xd8, 0xff, 0xc0].pack('C*') +
             [8 + components.bytesize, 8, 12, 8, channels].pack('nCnnC') +
             components + [0xff, 0xd9].pack('C*')
      svg = %(<svg><image href="data:image/jpeg;base64,#{Base64.strict_encode64(data)}"/></svg>)
      image = Export.extract_svg_images(svg).fetch(0)
      assert_equal [8, 12], image.values_at(:pixel_width, :pixel_height)
      assert_equal({ 1 => '/DeviceGray', 3 => '/DeviceRGB', 4 => '/DeviceCMYK' }[channels], image[:color_space])
    end
  end

  def test_legend_separates_equal_envelopes_with_different_front_thicknesses
    records = [
      cabinet_record('C001', 15, 625),
      cabinet_record('C002', 25, 625)
    ]
    legend = Export.build_legend(records, millimetre_formatter, 0, 0)[:svg]

    assert_includes legend, 'C001 Base door 600mm x 880mm x 610mm'
    assert_includes legend, 'carc. + 15mm front qty 1'
    assert_includes legend, 'C002 Base door 600mm x 880mm x 600mm'
    assert_includes legend, 'carc. + 25mm front qty 1'
    assert_equal 2, legend.scan('qty 1').length
    refute_includes legend, 'qty 2'
  end

  def test_cabinet_detail_uses_stamped_front_thickness_for_carcass_depth
    thin = cabinet_record('C001', 15, 625)
    thick = cabinet_record('C002', 25, 625)
    export_options = { 'show_swings' => false, 'show_shelves' => false }

    thin_svg = Export.cabinet_block(
      thin[:spec], thin, millimetre_formatter, export_options
    )[:svg]
    thick_svg = Export.cabinet_block(
      thick[:spec], thick, millimetre_formatter, export_options
    )[:svg]

    assert_includes thin_svg, '610mm carc. / 625mm overall'
    assert_includes thick_svg, '600mm carc. / 625mm overall'
  end

  def test_front_drawings_use_stamped_reveal_and_frame_width
    spec = {
      'category' => 'Base', 'front' => 'door', 'width' => 600.0,
      'height' => 880.0, 'depth' => 619.0, 'wall' => false,
      'front_reveal' => 8.0, 'frame_width' => 90.0,
      'drawers' => 0, 'shelves' => 0, 'style' => 'shaker',
      'handle_style' => 'none', 'countertop' => false,
      'plinth' => true, 'plinth_h' => 80
    }
    record = {
      category: 'Base', front: 'door', w: 600.0, h: 880.0, d: 619.0,
      num: 'C1', inst: nil, spec: spec
    }

    svg = Export.cabinet_block(
      spec, record, millimetre_formatter,
      'show_swings' => false, 'show_shelves' => false
    )[:svg]
    assert_includes svg, '<rect x="49.3" y="17.3" width="93.4"'
    assert_includes svg, '<rect x="63.7" y="31.7" width="64.6"'

    out = []
    Export.dxf_door_panel_row(out, 0, 0, 600, 800, spec, nil, :top)
    dxf = out.join("\n")
    assert_includes dxf, "10\n8.0\n20\n0.0"
    assert_includes dxf, "10\n98.0\n20\n90.0"
  end

  def test_tall_door_split_matches_builder_clear_zone_and_rounding
    assert_equal [950.0, 626.0], Export.tall_door_split(1584.0, 8.0)
    assert_nil Export.tall_door_split(1400.0, 8.0)

    svg = Export.draw_front(
      0, 0, 600, 1600, 0, 'door', 0, false, 1.0, false, 'left', nil,
      0, nil, 'plinth', 'smooth', nil, :mixed, 8.0, 58.0
    ).join("\n")
    assert_includes svg, 'width="584.0" height="626.0"'
    assert_includes svg, 'y="642.0" width="584.0" height="950.0"'

    spec = {
      'front_reveal' => 8.0, 'frame_width' => 58.0,
      'style' => 'smooth', 'doors' => 'single', 'hinge' => 'left'
    }
    out = []
    Export.dxf_door_panels(out, 0, 0, 600, 1584, spec, nil, :mixed)
    dxf = out.join("\n")
    assert_includes dxf, "10\n8.0\n20\n0.0"
    assert_includes dxf, "10\n8.0\n20\n958.0"
  end

  def test_missing_doors_default_to_auto_for_wide_legacy_cabinets
    spec = {
      'category' => 'Base', 'front' => 'door', 'width' => 650.0,
      'height' => 880.0, 'depth' => 619.0, 'style' => 'smooth',
      'handle_style' => 'none', 'drawers' => 0, 'shelves' => 0
    }
    record = {
      category: 'Base', front: 'door', w: 650.0, h: 880.0, d: 619.0,
      num: 'C1', inst: nil, spec: spec
    }
    calls = []
    Export.stub(:draw_front, lambda { |*args| calls << args; [] }) do
      Export.cabinet_block(
        spec, record, millimetre_formatter,
        'show_swings' => false, 'show_shelves' => false
      )
    end
    assert_equal true, calls.first[7]

    rows = Export.stub(:harvest_parts, []) do
      Export.front_schedule_rows([record])
    end
    assert_equal 2, rows.length

    single_spec = spec.merge('doors' => 'single')
    single_record = record.merge(spec: single_spec)
    single_calls = []
    Export.stub(:draw_front, lambda { |*args| single_calls << args; [] }) do
      Export.cabinet_block(
        single_spec, single_record, millimetre_formatter,
        'show_swings' => false, 'show_shelves' => false
      )
    end
    assert_equal false, single_calls.first[7]
  end

  def test_export_count_fallbacks_match_builder_limits
    assert_equal 8, Export.bounded_drawer_count(99, 3)
    assert_equal 1, Export.bounded_drawer_count(-4, 3)
    assert_equal 6, Export.bounded_shelf_count(99, 1)
    assert_equal 0, Export.bounded_shelf_count(-4, 1)

    spec = {
      'category' => 'Base', 'front' => 'drawers', 'drawers' => 99,
      'shelves' => 99, 'height' => 880.0, 'depth' => 619.0
    }
    record = {
      category: 'Base', front: 'drawers', w: 600.0, h: 880.0, d: 619.0,
      num: 'C1', inst: nil, spec: spec
    }
    rows = Export.stub(:harvest_parts, []) do
      Export.front_schedule_rows([record])
    end
    assert_equal 8, rows.length
  end

  def test_harvest_maps_missing_dimensions_from_sketchup_xyz_bounds
    bounds = BoundsDimensions.new(600.0 / 25.4, 619.0 / 25.4, 880.0 / 25.4)
    transform = HarvestTransform.new(
      Geom::Point3d.new(0, 0, 0),
      Geom::Vector3d.new(1, 0, 0), Geom::Vector3d.new(0, 1, 0),
      Geom::Vector3d.new(0, 0, 1)
    )
    definition = Struct.new(:bounds).new(bounds)
    instance = Struct.new(:definition, :transformation).new(definition, transform)
    [{}, { 'height' => 'invalid', 'depth' => 0 }].each do |dimensions|
      spec = { 'category' => 'Base', 'front' => 'door' }.merge(dimensions)
      record = KitchenCrafter::Builder.stub(:settings_of, spec) { Export.harvest(instance) }

      refute_nil record
      assert_in_delta 600.0, record[:w], 0.001
      assert_in_delta 880.0, record[:h], 0.001
      assert_in_delta 619.0, record[:d], 0.001
      assert_in_delta 619.0, record[:foot][2][1], 0.001
    end

    spec = { 'category' => 'Base', 'front' => 'door',
             'width' => 650.0, 'height' => 900.0, 'depth' => 625.0 }
    record = KitchenCrafter::Builder.stub(:settings_of, spec) { Export.harvest(instance) }
    assert_equal [650.0, 900.0, 625.0], [record[:w], record[:h], record[:d]],
                 'valid stamped dimensions must remain authoritative'
  end

  def test_legacy_glass_door_cabinet_still_infers_its_door
    record = { num: 'G1', spec: {}, w: 600.0, h: 880.0, category: 'Base', front: 'glass_door' }
    parts = KitchenCrafter::Export.inferred_front_schedule_parts(record)
    assert_equal ['glass_door'], parts.map { |part| part[:type] }
  end

  def test_front_schedule_does_not_invent_fronts_for_open_cabinets_or_products
    records = %w[open open_shelf none].map do |front|
      cabinet_record('C001', 19, 619).merge(front: front)
    end
    records << cabinet_record('C002', 19, 619).merge(
      spec: { 'doors' => 'open', 'style' => 'smooth' }
    )
    %w[countertop island_countertop filler open_shelf
       freestanding_fridge_836 freestanding_fridge_top_freezer_700
       freestanding_fridge_bottom_freezer_595 freestanding_cooker_600
       freestanding_washing_machine_600].each do |front|
      records << cabinet_record('C003', 19, 619).merge(
        category: 'Accessories', front: front
      )
    end
    records << cabinet_record('C004', 19, 619).merge(
      category: 'Wall', front: 'integrated_hood_600'
    )

    rows = Export.stub(:harvest_parts, []) { Export.front_schedule_rows(records) }

    assert_empty rows, 'no furniture front means no fabrication or hinge-cup row'
  end

  def test_sheet_refresh_preserves_hidden_pages_and_repeat_counts
    pages = %w[Plan Elevation Hardware].map { |key| { key: key, title: key, h: 794, body: '' } }
    state = [{ 'key' => 'Elevation', 'visible' => false },
             { 'key' => 'Hardware', 'copies' => 2 }]
    preview = Export.apply_sheet_state(pages, state, true)
    assert_equal %w[Elevation Hardware Plan], preview.map { |page| page[:key] }
    assert_equal false, preview[0][:visible]
    assert_equal 2, preview[1][:copies]
    saved = preview.map do |page|
      { 'key' => page[:key], 'visible' => page.fetch(:visible, true),
        'copies' => page.fetch(:copies, 1) }
    end
    assert_equal %w[Hardware Hardware Plan], Export.apply_sheet_state(pages, saved).map { |page| page[:key] }
  end

  def test_section_through_sink_opening_leaves_a_void
    outer = [[0, 0, 0], [10, 0, 0], [10, 10, 0], [0, 10, 0]]
    hole = [[2, 4, 0], [8, 4, 0], [8, 6, 0], [2, 6, 0]]
    assert_equal [[[0, 0], [4, 0]], [[6, 0], [10, 0]]],
                 Export.section_face_loops_segments([outer, hole], 5)
  end

  def test_legacy_custom_front_schedule_only_infers_furniture_rows
    spec = { 'rows' => JSON.generate([
      { 'type' => 'open', 'height' => 100 },
      { 'type' => 'oven', 'height' => 300 },
      { 'type' => 'door', 'height' => 250, 'style' => 'glass' },
      { 'type' => 'drawer', 'height' => 150 }
    ]), 'style' => 'smooth' }
    record = cabinet_record('C001', 19, 619).merge(
      front: 'custom', w: 650.0, spec: spec
    )

    rows = Export.stub(:harvest_parts, []) { Export.front_schedule_rows([record]) }

    assert_equal %w[door door drawer], rows.map { |row| row[:type] }
    assert_equal %w[LH RH -], rows.map { |row| row[:hand] }
    assert_equal [322.0, 322.0, 646.0], rows.map { |row| row[:w] }
    assert_equal [246.0, 246.0, 146.0], rows.map { |row| row[:h] }
    assert_equal %w[glass glass smooth], rows.map { |row| row[:style] }

    open_record = record.merge(front: 'display', spec: spec.merge(
      'rows' => [{ 'type' => 'open', 'height' => 800 }]
    ))
    open_rows = Export.stub(:harvest_parts, []) { Export.front_schedule_rows([open_record]) }
    assert_empty open_rows

    no_rows = record.merge(spec: spec.merge('rows' => []))
    fallback = Export.stub(:harvest_parts, []) { Export.front_schedule_rows([no_rows]) }
    assert_equal %w[door door], fallback.map { |row| row[:type] },
                 'an empty custom layout keeps Builder\'s plain-door fallback'
  end

  def test_front_schedule_preserves_named_geometry_for_special_families
    record = cabinet_record('C001', 19, 619).merge(
      front: 'built_in_dishwasher_598'
    )
    part = { label: 'Furniture Door › Leaf', kind: 'panel',
             x: 596.0, z: 731.0, material: 'White', grain: '', edges: '' }

    rows = Export.stub(:harvest_parts, [part]) { Export.front_schedule_rows([record]) }

    assert_equal 1, rows.length
    assert_equal 'geometry', rows.first[:source]
    assert_equal [596.0, 731.0], [rows.first[:w], rows.first[:h]]
  end

  def test_special_furniture_fronts_are_harvested_without_concealed_hinge_cups
    record = cabinet_record('C001', 19, 619)
    labels = ['Dishwasher Furniture Door › Dishwasher Furniture Front',
              'Under-Sink False Front', 'Under-Sink Waste Pull-Out › Front',
              'Pull-Out Pantry › Pull-Out Pantry Front Lower',
              'Pull-Out Pantry › Pull-Out Pantry Front Upper']
    parts = labels.map do |label|
      { label: label, kind: 'panel', x: 596.0, z: 731.0,
        material: 'White', grain: '', edges: '' }
    end
    parts << parts.first.merge(label: 'Plinth Front')
    parts << parts.first.merge(label: 'Top Rail Front')
    parts << parts.first.merge(label: 'Blind Front')
    parts << parts.first.merge(label: 'Wall Blind Fixed Cover')

    rows = Export.stub(:harvest_parts, parts) { Export.front_schedule_rows([record]) }

    assert_equal ['appliance door', 'drawer', 'pullout', 'pullout', 'false front'].sort,
                 rows.map { |row| row[:type] }.sort
    assert_equal ['-'], rows.map { |row| row[:hand] }.uniq
    assert_equal ['geometry'], rows.map { |row| row[:source] }.uniq
  end

  def test_front_part_codes_preserve_the_leaf_kind
    assert_equal 'door', Export.front_schedule_part_kind(
      label: 'P01 — Carcass › Leaf', part_code: 'P01', kind: 'panel'
    )
    assert_equal 'drawer', Export.front_schedule_part_kind(
      label: 'P02 — Front', part_code: 'P02', kind: 'panel'
    )
  end

  def test_dxf_fitted_worktops_use_stamped_thickness_in_every_cabinet_path
    %w[door under_counter_fridge built_in_dishwasher_598
       pullout_waste_sorting_600 under_sink_waste_sorting_600].each do |front|
      [20.0, 38.0, 27.5].each do |thickness|
        record = dxf_cabinet_record(front, 'countertop_thickness' => thickness)
        dxf = Export.stub(:cnc_features_for, []) do
          Export.build_dxf([{ items: [record] }], [record], 'show_swings' => false)
        end
        vertices = dxf_layer_vertices(dxf, 'WORKTOP_ELEVATION')

        assert_equal 4, vertices.length, "#{front} must export one slab outline"
        xs = vertices.map(&:first)
        assert_in_delta record[:w], xs.max - xs.min, 0.001
        ys = vertices.map { |point| point[1] }
        assert_in_delta thickness, ys.max - ys.min, 0.001,
                        "#{front} must retain #{thickness} mm stock"
        assert_in_delta(-3500.0 + record[:h], ys.min, 0.001)
      end
    end
  end

  def test_dxf_fitted_worktop_thickness_defaults_and_disabled_slabs
    [nil, '', 'invalid', 0, -20, Float::NAN, Float::INFINITY].each do |value|
      record = dxf_cabinet_record('door', 'countertop_thickness' => value)
      dxf = Export.stub(:cnc_features_for, []) do
        Export.build_dxf([{ items: [record] }], [record], 'show_swings' => false)
      end
      ys = dxf_layer_vertices(dxf, 'WORKTOP_ELEVATION').map { |point| point[1] }

      assert_in_delta KitchenCrafter::Builder::CTOP_THICK, ys.max - ys.min, 0.001
    end

    record = dxf_cabinet_record('door', 'countertop' => false)
    dxf = Export.stub(:cnc_features_for, []) do
      Export.build_dxf([{ items: [record] }], [record], 'show_swings' => false)
    end
    assert_empty dxf_layer_vertices(dxf, 'WORKTOP_ELEVATION')
  end

  def test_empty_string_plinth_uses_the_default_but_zero_is_preserved
    assert_equal 80.0, Export.plinth_height_for('plinth_h' => '')
    assert_equal 80.0, Export.plinth_height_for('plinth_h' => '   ')
    assert_equal 0.0, Export.plinth_height_for('plinth_h' => 0)
  end

  def test_corrupt_custom_rows_are_rejected_instead_of_becoming_one_door
    error = assert_raises(ArgumentError) do
      Export.parse_rows({ 'rows' => '{not-json' }, 'custom')
    end

    assert_match(/invalid JSON/, error.message)
  end

  def test_malformed_island_module_falls_back_to_a_generic_export_block
    spec = {
      'category' => 'Island',
      'front' => 'island',
      'island_recipe' => { 'modules' => [nil] }
    }
    record = {
      category: 'Island', front: 'island', w: 2400.0, h: 900.0, d: 900.0,
      num: 'I1', inst: nil, spec: spec
    }

    block = Export.cabinet_block(spec, record, millimetre_formatter,
                                 'show_swings' => false, 'show_shelves' => false)

    assert_kind_of Hash, block
    assert_includes block[:svg], 'FRONT'
  end

  def test_part_harvest_does_not_return_a_partial_parts_array
    definition = Object.new
    definition.define_singleton_method(:entities) { [] }
    instance = Object.new
    instance.define_singleton_method(:definition) { definition }
    instance.define_singleton_method(:transformation) { nil }
    instance.define_singleton_method(:material) { nil }

    KitchenCrafter::Builder.stub(:settings_of, {}) do
      Export.stub(:walk_parts, ->(*_args) { raise 'simulated harvest failure' }) do
        assert_raises(RuntimeError) { Export.harvest_parts(instance) }
      end
    end
  end

  def test_file_url_escapes_reserved_path_characters
    assert_equal 'file:///tmp/50%25%20draft%231%3F1.svg',
                 Export.file_url('/tmp/50% draft#1?1.svg')
  end

  def test_output_directories_are_reserved_without_reusing_existing_exports
    Dir.mktmpdir('kcs-export') do |root|
      original = File.join(root, 'kitchen_documentation')
      Dir.mkdir(original)
      marker = File.join(original, 'existing.txt')
      File.write(marker, 'keep')

      second = Export.create_unique_output_directory(root, 'kitchen_documentation')
      third = Export.create_unique_output_directory(root, 'kitchen_documentation')

      assert_equal File.join(root, 'kitchen_documentation_2'), second
      assert_equal File.join(root, 'kitchen_documentation_3'), third
      assert_equal 'keep', File.read(marker)
      assert File.directory?(second)
      assert File.directory?(third)
    end
  end

  def test_scene_names_remain_unique_after_filename_sanitization
    used = {}

    assert_equal 'A_B', Export.unique_sanitized_basename('A/B', used, 'scene')
    assert_equal 'A_B_2', Export.unique_sanitized_basename('A:B', used, 'scene')
    assert_equal 'a_b_3', Export.unique_sanitized_basename('a b', used, 'scene')
    assert_equal 'scene', Export.unique_sanitized_basename('///', used, 'scene')
  end

  def test_bundle_export_preserves_a_preexisting_bundle
    Dir.mktmpdir('kcs-bundle') do |root|
      original = File.join(root, 'kitchen_documentation')
      Dir.mkdir(original)
      marker = File.join(original, 'issued.pdf')
      File.write(marker, 'original issue')

      prepared = [[], [], [1.0, 'mm', 0], {}, []]
      export_stubs = {
        prepare_export: prepared,
        default_export_dir: root,
        default_basename: 'kitchen',
        build_print_pages: [],
        pages_to_svg: '<svg/>',
        build_print_html: '<html/>',
        write_vector_pdf: lambda { |_pages, path, _opts| File.write(path, 'pdf') },
        build_notes_text: 'notes',
        build_cutlist_csv: 'cutlist',
        build_dxf: 'dxf',
        record_export: nil
      }

      UI.stub(:select_directory, root) do
        UI.stub(:messagebox, 0) do
          with_method_stubs(Export, export_stubs) { Export.export_bundle('{}') }
        end
      end

      fresh = File.join(root, 'kitchen_documentation_2')
      assert_equal 'original issue', File.read(marker)
      assert_equal 'pdf', File.read(File.join(fresh, 'kitchen_documentation.pdf'))
      assert_equal '<svg/>', File.read(File.join(fresh, 'kitchen_drawings.svg'))
    end
  end

  def test_batch_export_preserves_same_minute_output_and_unique_scene_files
    scenes = [Scene.new('A/B'), Scene.new('A:B')]
    model = BatchModel.new(scenes)
    fixed_time = Time.local(2026, 8, 16, 12, 34)

    Dir.mktmpdir('kcs-batch') do |root|
      original = File.join(root, 'kitchen_batch_20260816_1234')
      Dir.mkdir(original)
      marker = File.join(original, 'issued.pdf')
      File.write(marker, 'original issue')

      prepared = [[], [], [1.0, 'mm', 0], { '_design_images' => [] }, []]
      prepared_projects = []
      export_stubs = {
        parse_export_options: {},
        default_export_dir: root,
        default_basename: 'kitchen',
        prepare_export: lambda do |json|
          prepared_projects << JSON.parse(json)
          prepared
        end,
        build_print_pages: [],
        pages_to_svg: '<svg/>',
        build_dxf: 'dxf',
        write_vector_pdf: lambda { |_pages, path, _opts| File.write(path, 'pdf') },
        suspend_scene_transitions: [nil, nil],
        restore_scene_transitions: nil,
        record_export: nil
      }

      Time.stub(:now, fixed_time) do
        Sketchup.stub(:active_model, model) do
          UI.stub(:select_directory, root) do
            UI.stub(:messagebox, 0) do
              with_method_stubs(Export, export_stubs) { Export.export_batch('{}') }
            end
          end
        end
      end

      fresh = File.join(root, 'kitchen_batch_20260816_1234_2')
      assert_equal 'original issue', File.read(marker)
      assert_equal 'pdf', File.read(File.join(fresh, 'kitchen_client.pdf'))
      assert_equal 'pdf', File.read(File.join(fresh, 'scenes', 'A_B.pdf'))
      assert_equal 'pdf', File.read(File.join(fresh, 'scenes', 'A_B_2.pdf'))
      assert_equal ['A/B', 'A:B'], prepared_projects.last(2).map { |opts| opts['project'] }
      assert_same scenes.first, model.pages.selected_page
    end
  end

  def test_ephemeral_reference_for_second_cabinet_survives_scope_change
    model = ReferenceModel.new
    records = %w[first second].map.with_index do |key, index|
      { inst: ReferenceOccurrence.new(ReferenceEntity.new, key), s: 600 * index }
    end
    Sketchup.stub(:active_model, model) do
      Export.stub(:collect_cabinets, records.map { |r| r[:inst] }) do
        selected = records.last.dup
        Export.assign_stable_references([selected], [{ items: [selected] }])
        Export.assign_stable_references(records, [{ items: records }])
        assert_equal 'C002', selected[:num]
        assert_equal selected[:num], records.last[:num]
        assert_nil model.get_attribute(Export::PROJECT_DICT, 'occurrence_refs')
      end
    end
  end

  def test_selected_then_all_export_keeps_shared_child_occurrence_references
    model = ReferenceModel.new
    entity = ReferenceEntity.new
    first = ReferenceOccurrence.new(entity, 'root-a/child')
    second = ReferenceOccurrence.new(entity, 'root-b/child')
    all_occurrences = [first, second]
    selected_record = { inst: second, s: 0.0 }
    selected_runs = [{ items: [selected_record] }]
    logged = []

    Sketchup.stub(:active_model, model) do
      Export.stub(:collect_cabinets, all_occurrences) do
        KitchenCrafter.stub(:log_error, lambda { |*args| logged << args }) do
          Export.assign_stable_references(
            [selected_record], selected_runs, true
          )
        end
      end
    end

    selected_ref = selected_record[:num]
    assert_equal 'C002', selected_ref
    assert_nil entity.get_attribute('KitchenCrafter', 'export_ref', nil),
               'a globally repeated entity must not receive one shared reference'
    stored = JSON.parse(
      model.get_attribute(Export::PROJECT_DICT, 'occurrence_refs', '{}')
    )
    assert_equal selected_ref, stored['root-b/child']
    assert_empty logged,
                 'an absent occurrence_refs attribute must not parse an empty string'

    first_record = { inst: first, s: 0.0 }
    second_record = { inst: second, s: 1.0 }
    all_runs = [{ items: [first_record, second_record] }]
    Sketchup.stub(:active_model, model) do
      Export.stub(:collect_cabinets, all_occurrences) do
        Export.assign_stable_references(
          [first_record, second_record], all_runs, true
        )
      end
    end

    assert_equal selected_ref, second_record[:num]
    assert_equal 'C001', first_record[:num]
    stored = JSON.parse(
      model.get_attribute(Export::PROJECT_DICT, 'occurrence_refs', '{}')
    )
    assert_equal first_record[:num], stored['root-a/child']
    assert_equal second_record[:num], stored['root-b/child']
  end

  def test_baseline_persists_duplicate_refs_and_recognizes_hidden_cabinets
    model = ReferenceModel.new
    cabinets = %w[original copy].map do |id|
      occurrence = ReferenceOccurrence.new(ReferenceEntity.new, id)
      occurrence.set_attribute('KitchenCrafter', 'export_ref', 'C001')
      occurrence
    end
    records = cabinets.map.with_index { |instance, index| { inst: instance, s: index } }
    Sketchup.stub(:active_model, model) do
      Export.stub(:collect_cabinets, cabinets) do
        Export.assign_stable_references([records.last], [{ items: [records.last] }])
        assert_equal 'C002', records.last[:num]
        Export.assign_stable_references(records, [{ items: records }], true)
        assert_equal %w[C001 C002], cabinets.map { |cab| cab.get_attribute('KitchenCrafter', 'export_ref') }
        model.set_attribute(Export::PROJECT_DICT, 'revision_snapshot',
                            JSON.generate('C001' => '', 'C002' => '', 'C003' => ''))
        assert_equal ['C003'], Export.revision_removed_refs(model)
      end
    end
  end

  def test_pdf_decodes_interlaced_transparent_rgb_and_packed_grayscale
    chunk = lambda { |key, data| [data.bytesize].pack('N') + key + data + [Zlib.crc32(key + data)].pack('N') }
    [[8, 2, 1, [0, 10, 80, 160], [10,80,160].pack('n*'), [255,255,255]],
     [1, 0, 0, [0, 0], nil, [0,0,0]]].each do |bits, type, interlace, pixels, transparent, expected|
      png = Export::PNG_SIGNATURE + chunk.call('IHDR', [1,1,bits,type,0,0,interlace].pack('NNC5'))
      png += chunk.call('tRNS', transparent) if transparent
      png += chunk.call('IDAT', Zlib.deflate(pixels.pack('C*'))) + chunk.call('IEND', ''.b)
      assert_equal expected, Zlib.inflate(Export.pdf_png_stream(png)[:data]).bytes
    end
  end

  def test_pdf_writes_raster_and_winansi_text_in_the_same_document
    chunk = lambda do |name, data|
      [data.bytesize].pack('N') + name + data + [Zlib.crc32(name + data)].pack('N')
    end
    png = Export::PNG_SIGNATURE +
          chunk.call('IHDR', [1, 1, 8, 2, 0, 0, 0].pack('NNC5')) +
          chunk.call('IDAT', Zlib.deflate([0, 10, 80, 160].pack('C*'))) +
          chunk.call('IEND', ''.b)
    svg = %(<svg><image href="data:image/png;base64,#{Base64.strict_encode64(png)}" width="10" height="10"/>)
    svg << %(<text x="20" y="20">Section #{[183].pack('U')} Cabinet</text></svg>)
    Dir.mktmpdir('kcs-pdf') do |dir|
      path = File.join(dir, 'drawing.pdf')
      pages = [{ title: 'Cabinet section', svg: svg, w: 120, h: 120 }]
      Export.write_vector_pdf(pages, path, {})
      pdf = File.binread(path)
      assert_includes pdf, '/Subtype /Image'
      assert_includes pdf, "Section " + [183].pack('C') + " Cabinet"
      xref = pdf[/startxref\n(\d+)/, 1].to_i
      assert_equal 'xref', pdf.byteslice(xref, 4)
    end
  end

  def test_shared_entities_are_grouped_by_sketchup_equality_not_wrapper_object_id
    model = ReferenceModel.new
    first_entity = EqualReferenceEntity.new('shared-cabinet')
    second_entity = EqualReferenceEntity.new('shared-cabinet')
    first = ReferenceOccurrence.new(first_entity, 'root-a/child')
    second = ReferenceOccurrence.new(second_entity, 'root-b/child')
    occurrences = [first, second]
    first_record = { inst: first, s: 0.0 }
    second_record = { inst: second, s: 1.0 }
    runs = [{ items: [first_record, second_record] }]

    Sketchup.stub(:active_model, model) do
      Export.stub(:collect_cabinets, occurrences) do
        Export.assign_stable_references(
          [first_record, second_record], runs, true
        )
      end
    end

    stored = JSON.parse(model.get_attribute(Export::PROJECT_DICT, 'occurrence_refs', '{}'))
    assert_equal first_record[:num], stored['root-a/child']
    assert_equal second_record[:num], stored['root-b/child']
    assert_nil first_entity.get_attribute('KitchenCrafter', 'export_ref', nil)
    assert_nil second_entity.get_attribute('KitchenCrafter', 'export_ref', nil)
  end

  def test_normal_export_reference_assignment_is_ephemeral
    model = ReferenceModel.new
    entity = ReferenceEntity.new
    occurrence = ReferenceOccurrence.new(entity, 'root-a/child')
    record = { inst: occurrence, s: 0.0 }

    Sketchup.stub(:active_model, model) do
      Export.stub(:collect_cabinets, [occurrence]) do
        Export.assign_stable_references([record], [{ items: [record] }])
      end
    end

    assert_equal 'C001', record[:num]
    assert_empty model.operations,
                 'a non-persistent export reference pass must not create an undo entry'
    assert_nil entity.get_attribute('KitchenCrafter', 'export_ref', nil)
    assert_nil model.get_attribute(Export::PROJECT_DICT, 'occurrence_refs', nil)
  end

  def test_prepare_export_defaults_to_non_persistent_references
    source = File.read(
      File.expand_path('../kitchen_crafter/exporter.rb', __dir__), encoding: 'UTF-8'
    )
    assert_includes source, 'def prepare_export(options_json, persist_references = false)'
    assert_includes source, 'def assign_stable_references(records, runs, persist = false)'
  end

  def test_export_preflight_warns_for_scaled_or_sheared_instances
    unit_mirror = TransformAxes.new(
      Geom::Vector3d.new(-1, 0, 0),
      Geom::Vector3d.new(0, 1, 0),
      Geom::Vector3d.new(0, 0, 1)
    )
    scaled = TransformAxes.new(
      Geom::Vector3d.new(1.25, 0, 0),
      Geom::Vector3d.new(0, 1, 0),
      Geom::Vector3d.new(0, 0, 1)
    )
    sheared = TransformAxes.new(
      Geom::Vector3d.new(1, 0, 0),
      Geom::Vector3d.new(0.2, 1, 0),
      Geom::Vector3d.new(0, 0, 1)
    )

    refute Export.distorted_instance_transform?(unit_mirror),
           'unit mirrors are supported and must not warn'
    assert Export.distorted_instance_transform?(scaled)
    assert Export.distorted_instance_transform?(sheared)

    record = cabinet_record('C009', 19, 619).merge(
      ambiguous: false, mirror: false, distorted_transform: true
    )
    warnings = Export.export_warnings([record], [], 0, nil)
    warning = warnings.find { |message| message.include?('Scaled or sheared') }
    refute_nil warning
    assert_includes warning, 'C009'
  end

  def test_cut_list_keeps_fractional_stock_dimensions_before_grouping
    mm = Export::IN2MM
    identity = TransformAxes.new(
      Geom::Vector3d.new(1, 0, 0), Geom::Vector3d.new(0, 1, 0),
      Geom::Vector3d.new(0, 0, 1)
    )
    part = Export.part_from_bb(
      ['Carcass'], BoundsDimensions.new(600.0 / mm, 412.5 / mm, 18.5 / mm),
      'panel', nil, identity
    )

    assert_equal [600.0, 412.5, 18.5], [part[:l], part[:w], part[:t]]
  end

  def test_mirrored_run_lateral_axis_keeps_the_same_world_order
    assert_equal [1.0, 0.0], Export.run_lateral_for([0, 1])
    assert_equal [-1.0, 0.0], Export.run_lateral_for([0, -1])
  end

  private

  def dxf_cabinet_record(front, options = {})
    cabinet_record('C001', 19, 619).merge(
      front: front, s: 300.0, zmin: 0.0, center: [300.0, 309.5],
      facing: [0, 1], lateral: [1, 0], _worktop_slabs: [],
      foot: [[0, 0], [600, 0], [600, 619], [0, 619]],
      spec: { 'front' => front, 'countertop' => true,
              'style' => 'smooth', 'handle_style' => 'none' }.merge(options)
    )
  end

  def dxf_layer_vertices(dxf, layer)
    pairs = dxf.lines.map(&:strip).each_slice(2).to_a
    entities = []
    pairs.each do |code, value|
      entities << [] if code == '0'
      entities.last << [code, value] unless entities.empty?
    end
    entities.select do |entity|
      entity.include?(['0', 'VERTEX']) && entity.include?(['8', layer])
    end.map do |entity|
      [entity.find { |code, _value| code == '10' }[1].to_f,
       entity.find { |code, _value| code == '20' }[1].to_f]
    end
  end

  def cabinet_record(reference, front_thickness, depth)
    {
      category: 'Base', front: 'door', w: 600.0, h: 880.0,
      d: depth.to_f, num: reference, inst: nil,
      spec: {
        'front_thickness' => front_thickness,
        'hinge' => 'left', 'shelves' => 1, 'style' => 'smooth'
      }
    }
  end

  def millimetre_formatter
    lambda { |millimetres| "#{millimetres.to_f.round}mm" }
  end

  def with_method_stubs(target, stubs, &block)
    pair = stubs.first
    return block.call unless pair

    remaining = stubs.dup
    remaining.delete(pair[0])
    target.stub(pair[0], pair[1]) do
      with_method_stubs(target, remaining, &block)
    end
  end
end

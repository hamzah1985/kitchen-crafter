require 'minitest/autorun'
require 'minitest/mock' # Object#stub; Minitest 6 moved it to the minitest-mock gem

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/island_builder'
require 'kitchen_crafter/exporter'
require 'kitchen_crafter/resizer'
require 'kitchen_crafter/smart_cutouts'

class IslandIntegrationTest < Minitest::Test
  Export = KitchenCrafter::Export
  Builder = KitchenCrafter::Builder
  Resizer = KitchenCrafter::Resizer
  SmartCutouts = KitchenCrafter::SmartCutouts

  FakeTransform = Struct.new(:values) do
    def to_a
      values
    end
  end
  FakeInstance = Struct.new(:transformation)

  class MaterialEntity
    attr_reader :material

    def initialize(material)
      @material = material
    end
  end

  class ExportMaterial
    attr_reader :name

    def initialize(name, ocl_type = nil, edge_owned = false)
      @name = name
      @ocl_type = ocl_type
      @edge_owned = edge_owned
    end

    def display_name
      @name
    end

    def get_attribute(dictionary, key, fallback = nil)
      if dictionary == KitchenCrafter::Builder::OCL_DICT && key == 'type'
        @ocl_type.nil? ? fallback : @ocl_type
      elsif dictionary == KitchenCrafter::Builder::ADICT &&
            key == 'edge_band_material'
        @edge_owned
      else
        fallback
      end
    end
  end

  ExportFace = Struct.new(:material, :back_material)

  class DefinitionEntity
    def definition
      Object.new
    end
  end

  def compact_recipe
    recipe = KitchenCrafter::IslandBuilder.default_recipe
    recipe['modules'].each_with_index do |item, index|
      item['width'] = [600, 400, 400, 600][index]
    end
    recipe
  end

  def island_spec(recipe = compact_recipe)
    {
      'category' => 'Island',
      'front' => 'island',
      'width' => 2000,
      'height' => 900,
      'depth' => 900,
      'style' => 'smooth',
      'base' => 'plinth',
      'front_thickness' => 19,
      'countertop_thickness' => 20,
      'island_recipe_version' => KitchenCrafter::IslandBuilder::RECIPE_VERSION,
      'island_recipe' => JSON.generate(recipe)
    }
  end

  def island_record(recipe = compact_recipe)
    {
      category: 'Island',
      front: 'island',
      w: 2000,
      h: 900,
      d: 900,
      spec: island_spec(recipe),
      inst: nil,
      foot: [[0, 0], [2000, 0], [2000, 900], [0, 900]],
      center: [1000, 450],
      facing: [0, 1],
      lateral: [1, 0],
      face_key: '+Y',
      back: 450,
      s: 1000,
      zmin: 0,
      _worktop_slabs: []
    }
  end

  def test_island_is_always_its_own_export_run
    wall = {
      category: 'Base', face_key: '+Y', back: 420, s: 200,
      w: 400, h: 880, d: 619
    }
    island = island_record

    runs = Export.cluster_runs([wall, island])

    assert_equal 2, runs.length
    assert_equal [wall], runs.find { |run| !run[:island] }[:items]
    assert_equal [island], runs.find { |run| run[:island] }[:items]
  end

  def test_recipe_only_changes_are_revision_changes
    transform = FakeTransform.new(Array.new(16, 0))
    record = island_record.merge(inst: FakeInstance.new(transform))
    first = Export.cabinet_revision_signature(record)
    changed = compact_recipe
    changed['modules'][1]['width'] = 450
    record[:spec] = island_spec(changed)

    refute_equal first, Export.cabinet_revision_signature(record)
  end

  def test_all_build_driving_settings_are_revision_changes
    transform = FakeTransform.new(Array.new(16, 0))
    record = island_record.merge(inst: FakeInstance.new(transform))
    original = {
      'category' => 'Base', 'width' => 600, 'height' => 880, 'depth' => 619,
      'sink_model' => 'apron_ceramic', 'panel_thickness' => 18,
      'auto_layout_recipe' => '{"modules":[{"width_mm":600}]}',
      'freeform_scene' => '{"placements":[{"front":"door"}]}'
    }
    record[:spec] = original
    baseline = Export.cabinet_revision_signature(record)

    %w[sink_model panel_thickness auto_layout_recipe freeform_scene].each do |key|
      changed = original.dup
      changed[key] = "#{changed[key]}-changed"
      record[:spec] = changed
      refute_equal baseline, Export.cabinet_revision_signature(record),
                   "revision signature ignored #{key}"
    end
  end

  def test_revision_signature_is_stable_across_hash_insertion_order
    transform = FakeTransform.new(Array.new(16, 0))
    first = island_record.merge(inst: FakeInstance.new(transform),
                                spec: { 'width' => 600, 'sink_model' => 'quartz_double_760' })
    second = first.merge(spec: { 'sink_model' => 'quartz_double_760', 'width' => 600 })

    assert_equal Export.cabinet_revision_signature(first),
                 Export.cabinet_revision_signature(second)
  end

  def test_export_occurrence_delegates_material_to_the_real_entity
    material = Object.new
    occurrence = Export::CabinetOccurrence.new(MaterialEntity.new(material), nil, '1/2')

    assert_same material, occurrence.material
  end

  def test_native_export_prefers_instance_sheet_stock_over_an_edge_face
    sheet = ExportMaterial.new('Birch Sheet', Builder::OCL_TYPE_SHEET_GOOD)
    edge = ExportMaterial.new('Birch Edge', Builder::OCL_TYPE_EDGE, true)
    faces = [ExportFace.new(edge, nil), ExportFace.new(nil, nil)]

    assert_same sheet, Export.panel_base_material(faces, sheet)
  end

  def test_native_export_ignores_edge_materials_when_falling_back_to_faces
    sheet = ExportMaterial.new('Oak Sheet', Builder::OCL_TYPE_SHEET_GOOD)
    edge = ExportMaterial.new('Oak Edge', Builder::OCL_TYPE_EDGE)
    faces = [ExportFace.new(edge, sheet), ExportFace.new(edge, nil)]

    assert_same sheet, Export.panel_base_material(faces)
    assert_nil Export.panel_base_material([ExportFace.new(edge, nil)])
  end

  def test_export_descends_through_managed_auto_and_freeform_roots
    entity = DefinitionEntity.new

    refute Export.ours?(entity, 'auto_layout_role' => 'root')
    refute Export.ours?(entity, 'freeform_scene_role' => 'root')
    refute Export.ours?(entity, 'island_role' => 'stool')
    refute Export.ours?(entity, 'island_role' => 'lamp')
    assert Export.ours?(entity, 'auto_layout_role' => 'module')
  end

  def test_worktop_fallback_does_not_add_a_second_overhang
    record = island_record

    assert_equal record[:foot], Export.worktop_footprint(record)
  end

  def test_island_detail_and_plan_show_authoritative_module_widths
    record = island_record
    format = lambda { |millimetres| "#{millimetres.to_i}mm" }

    block = Export.island_block(
      record[:spec], record, format,
      'show_swings' => false, 'show_shelves' => false
    )
    overlay = Export.island_plan_overlay(record, lambda { |x, y| [x, y] })

    refute_nil block
    assert_equal 2, block[:svg].scan('600mm').length
    assert_equal 2, block[:svg].scan('400mm').length
    assert overlay.any? { |line| line.include?('x1="600.0"') }
    assert overlay.any? { |line| line.include?('x1="1000.0"') }
    assert overlay.any? { |line| line.include?('x1="1400.0"') }
  end

  def test_dxf_elevation_draws_ten_module_fronts_not_one_aggregate_door
    output = []
    record = island_record

    Export.dxf_island_elevation(
      output, record, 0, 0,
      'show_swings' => false, 'show_shelves' => false
    )

    # Every closed panel polyline repeats its layer in the header, 4 vertices,
    # and SEQEND: 10 visible fronts x 6 layer occurrences.
    assert_equal 60, output.count('FRONT_DETAIL')
    assert_equal 5, output.count('ISLAND_MODULE')
    assert_operator output.count('WORKTOP_ELEVATION'), :>, 0
  end

  def test_native_cut_list_aggregates_island_parts_by_definition_family
    parts = []
    2.times do |module_index|
      4.times do |drawer_index|
        parts << {
          kind: 'panel',
          label: "Island Module #{module_index + 2} › Drawer #{drawer_index + 1} › Front",
          family: 'Front',
          part_code: '',
          l: 596, w: 194, t: 19,
          material: 'KCS Island Front', grain: 'Vertical',
          edges: '4 sides'
        }
      end
    end
    parts << {
      kind: 'panel',
      label: 'Countertop › Countertop',
      family: 'Countertop',
      part_code: '',
      l: 2400, w: 900, t: 20,
      material: 'Countertop Marble', grain: '', edges: ''
    }
    record = island_record.merge(num: 1, inst: Object.new)

    Export.stub(:harvest_parts, parts) do
      panels = Export.part_schedules([record])[:panels]
      fronts = panels.select { |row| row[:label] == 'Front' }
      countertop = panels.find { |row| row[:label] == 'Countertop' }

      assert_equal 1, fronts.length
      assert_equal 8, fronts.first[:qty]
      assert_equal 8, fronts.first[:locations].length
      refute_nil countertop
      assert_equal 1, countertop[:qty]
      assert_equal ['Countertop › Countertop'], countertop[:locations]
    end
  end

  def test_native_hardware_schedule_aggregates_ordinal_island_lamps_by_family
    parts = []
    [
      ['Woven Rattan Pendant Lamp', 'Woven Rattan Pendant Lamp', 1300, 330, 330,
       'Kitchen Crafter Hardware - Woven Rattan Pendant Lamp']
    ].each do |prefix, family, long, short, thick, material|
      3.times do |index|
        parts << {
          kind: 'hardware', label: "#{prefix} #{index + 1}",
          family: family, part_code: '', l: long, w: short, t: thick,
          material: material, grain: '', edges: ''
        }
      end
    end
    record = island_record.merge(num: 1, inst: Object.new)

    Export.stub(:harvest_parts, parts) do
      hardware = Export.part_schedules([record])[:hardware]
      lamp = hardware.find { |row| row[:label] == 'Woven Rattan Pendant Lamp' }

      refute_nil lamp
      assert_equal 3, lamp[:qty]
      assert_equal 3, lamp[:locations].length
    end
  end

  def test_scalar_resizer_rejects_island_roots_and_managed_fixtures
    tool = Resizer::StretchTool.new

    assert tool.send(:managed_island_settings?, 'category' => 'Island')
    assert tool.send(:managed_island_settings?, 'island_role' => 'module')
    assert tool.send(:managed_island_settings?, 'island_role' => 'worktop')
    assert tool.send(:managed_island_settings?, 'island_role' => 'stool')
    assert tool.send(:managed_island_settings?, 'island_role' => 'lamp')
    refute tool.send(:managed_island_settings?, 'category' => 'Base')

    # The root and the continuous worktop have no scalar meaning of their own.
    assert tool.send(:blocking_recipe_settings?, 'category' => 'Island')
    assert tool.send(:blocking_recipe_settings?, 'island_role' => 'worktop')
    assert tool.send(:blocking_recipe_settings?, 'island_role' => 'stool')
    assert tool.send(:blocking_recipe_settings?, 'island_role' => 'lamp')
  end

  # A bay resizes through the island recipe rather than the scalar rebuild, so
  # it is deliberately NOT blocked - see IslandBuilder bay-width drag.
  def test_scalar_resizer_accepts_a_plain_island_bay
    tool = Resizer::StretchTool

    assert tool.island_module_settings?('island_role' => 'module', 'front' => 'door')
    assert tool.island_module_settings?('island_role' => 'module', 'front' => 'drawers')
    refute tool.blocking_recipe_settings?('island_role' => 'module', 'front' => 'door')
  end

  # A cabinet inside a generated kitchen resizes through the kitchen recipe
  # (the Configurator re-fits the run), so it must reach the stretch tool; the
  # kitchen root and its worktop pieces have no scalar size and stay blocked.
  def test_scalar_resizer_accepts_a_generated_kitchen_cabinet
    tool = Resizer::StretchTool
    cabinet = { 'auto_layout_role' => 'module', 'layout_module_id' => 'A3' }

    assert tool.auto_module_settings?(cabinet)
    refute tool.blocking_recipe_settings?(cabinet)
    assert tool.blocking_recipe_settings?('auto_layout_role' => 'root')
    assert tool.blocking_recipe_settings?('auto_layout_role' => 'worktop')
    refute tool.auto_module_settings?('auto_layout_role' => 'module'),
           'a module without its recipe id cannot be written back'
  end

  # Fixed-slot appliance bays must keep their exact 600 mm opening.
  def test_scalar_resizer_rejects_fixed_width_island_bays
    tool = Resizer::StretchTool

    KitchenCrafter::IslandBuilder::EXACT_600_MODULE_FRONTS.each do |front|
      refute tool.island_module_settings?('island_role' => 'module', 'front' => front),
             "#{front} is a fixed 600 mm slot and must not be draggable"
      assert tool.blocking_recipe_settings?('island_role' => 'module', 'front' => front)
    end
  end

  # Depth and height belong to the island as a whole: pinning min == max to the
  # bay's current value makes those two grips inert.
  def test_island_bay_grips_expose_width_only
    tool = Resizer::StretchTool.new
    tool.instance_variable_set(
      :@stamp,
      { 'island_role' => 'module', 'front' => 'door',
        'width' => 600, 'depth' => 580, 'height' => 720 }
    )

    width = tool.send(:axis_info, 0)
    assert_equal 'width', width[:key]
    assert_equal 200, width[:min]
    assert_equal 1200, width[:max]

    [[1, 580], [2, 720]].each do |axis, current|
      info = tool.send(:axis_info, axis)
      assert_equal current, info[:min]
      assert_equal current, info[:max], "axis #{axis} must be pinned for an island bay"
    end
  end

  def test_scalar_resizer_rejects_all_managed_recipe_members
    tool = Resizer::StretchTool

    assert tool.managed_recipe_settings?('auto_layout_role' => 'root')
    assert tool.managed_recipe_settings?('auto_layout_role' => 'module')
    assert tool.managed_recipe_settings?('freeform_scene_role' => 'root')
    assert tool.managed_recipe_settings?('freeform_scene_role' => 'module')
    assert tool.managed_recipe_settings?('island_role' => 'worktop')
    refute tool.managed_recipe_settings?('category' => 'Base')
  end

  def test_scalar_resizer_accepts_rigid_mirrors_but_rejects_scale_and_shear
    point = Geom::Point3d.new(0, 0, 0)
    x = Geom::Vector3d.new(1, 0, 0)
    y = Geom::Vector3d.new(0, 1, 0)
    z = Geom::Vector3d.new(0, 0, 1)
    tool = Resizer::StretchTool

    assert tool.unit_rigid_transform?(Geom::Transformation.axes(point, x, y, z))
    assert tool.unit_rigid_transform?(
      Geom::Transformation.axes(point, Geom::Vector3d.new(-1, 0, 0), y, z)
    )
    refute tool.unit_rigid_transform?(
      Geom::Transformation.axes(point, Geom::Vector3d.new(2, 0, 0), y, z)
    )
    refute tool.unit_rigid_transform?(
      Geom::Transformation.axes(point, x, Geom::Vector3d.new(0.2, 1, 0), z)
    )
  end

  def test_smart_cutouts_accept_island_as_a_managed_worktop_target
    assert SmartCutouts.target_settings?('category' => 'Island')
    assert SmartCutouts.target_settings?(
      'category' => 'Accessories', 'front' => 'countertop'
    )
    refute SmartCutouts.target_settings?(
      'category' => 'Base', 'auto_layout_role' => 'module'
    )
    refute SmartCutouts.target_settings?(
      'category' => 'Base', 'freeform_scene_role' => 'module'
    )
    refute SmartCutouts.target_settings?(
      'category' => 'Base', 'island_role' => 'module'
    )
    refute SmartCutouts.target_settings?(
      'category' => 'Accessories', 'front' => 'countertop',
      'island_role' => 'stool'
    )
    refute SmartCutouts.target_settings?(
      'category' => 'Accessories', 'front' => 'countertop',
      'island_role' => 'lamp'
    )
    refute SmartCutouts.target_settings?('category' => 'Wall')
  end

  # A bay drag must edit the island RECIPE and rebuild the whole island. Going
  # through Builder's scalar rebuild instead would replace the recipe with one
  # ordinary cabinet and strand the neighbouring bays, the plinth and the
  # continuous worktop at their old widths.
  def test_the_bay_drag_rebuilds_through_the_island_recipe
    source = File.read(
      File.expand_path('../kitchen_crafter/resizer.rb', __dir__), encoding: 'UTF-8'
    )
    body = resizer_method_source(source, 'apply_island_module_resize')

    assert_includes body, 'IslandBuilder.recipe_from_settings'
    assert_includes body, "entry['width'] = new_mm"
    assert_includes body, 'IslandBuilder.normalize'
    assert_includes body, 'Main.rebuild_island_instance'
    refute_includes body, 'Main.rebuild_with_finishes'

    # The recipe edit must be inside the operation that rebuilds it.
    start_at = body.index('start_operation')
    assert_operator start_at, :<, body.index('Main.rebuild_island_instance')
    assert_operator body.index('commit_operation'), :>,
                    body.index('Main.rebuild_island_instance')
  end

  # Only the width axis reaches the recipe; the other two are refused outright
  # even if a caller bypasses the pinned grips.
  def test_the_bay_drag_refuses_a_non_width_axis
    source = File.read(
      File.expand_path('../kitchen_crafter/resizer.rb', __dir__), encoding: 'UTF-8'
    )
    body = resizer_method_source(source, 'apply_island_module_resize')

    assert_includes body, 'unless axis.zero?'
    refusal = body.index('unless axis.zero?')
    assert_operator refusal, :<, body.index('IslandBuilder.recipe_from_settings')
  end

  # The drag clamps to the same bounds IslandBuilder.normalize enforces, so a
  # drag can never build a width the recipe would reject.
  def test_the_bay_drag_clamps_to_the_recipe_width_bounds
    assert_equal 200, Resizer::ISLAND_MODULE_MIN_WIDTH
    assert_equal 1200, Resizer::ISLAND_MODULE_MAX_WIDTH

    recipe = KitchenCrafter::IslandBuilder.default_recipe
    recipe['modules'][0]['width'] = Resizer::ISLAND_MODULE_MIN_WIDTH
    assert KitchenCrafter::IslandBuilder.normalize(recipe)

    recipe['modules'][0]['width'] = Resizer::ISLAND_MODULE_MAX_WIDTH
    assert KitchenCrafter::IslandBuilder.normalize(recipe)

    recipe['modules'][0]['width'] = Resizer::ISLAND_MODULE_MAX_WIDTH + 1
    assert_raises(ArgumentError) { KitchenCrafter::IslandBuilder.normalize(recipe) }
  end

  def resizer_method_source(source, name)
    header = source.match(/^([ \t]*)def (?:self\.)?#{Regexp.escape(name)}(?=[(\s]).*$/)
    refute_nil header, "could not locate #{name}"
    tail = source[header.end(0)..]
    peer = tail.match(/^#{Regexp.escape(header[1])}def (?:self\.)?/)
    finish = peer ? header.end(0) + peer.begin(0) : source.length
    source[header.begin(0)...finish]
  end
end

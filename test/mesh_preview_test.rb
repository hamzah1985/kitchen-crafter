require 'minitest/autorun'
require 'minitest/mock'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/mesh_preview'

class MeshPreviewTest < Minitest::Test
  Preview = KitchenCrafter::MeshPreview

  FakeColor = Struct.new(:red, :green, :blue)
  class FakeMaterial
    attr_accessor :name, :color, :alpha, :texture

    def initialize(name = 'Test material', attributes = {})
      @name = name
      @color = FakeColor.new(120, 140, 160)
      @alpha = 1.0
      @texture = nil
      @attributes = attributes
    end

    def get_attribute(_dictionary, key, fallback = nil)
      @attributes.key?(key) ? @attributes[key] : fallback
    end

    def set_attribute(_dictionary, key, value)
      @attributes[key] = value
    end
  end

  def setup
    Preview.instance_variable_set(:@mesh_cache, nil)
    Preview.instance_variable_set(:@mesh_cache_clock, nil)
  end

  # --- per-module parts -----------------------------------------------------
  #
  # The viewer merges geometry by material, so without an explicit module id
  # there is nothing to click, highlight or drag. LayoutBuilder names each
  # placed module instance "<id> <kind>" and IslandBuilder stamps the stable
  # module id because its display name is human-readable. Only that outermost
  # instance claims a part, so a door group inside a cabinet never becomes
  # draggable by itself.

  class FakeInstance
    attr_reader :name

    def initialize(name, attributes = {})
      @name = name
      @attributes = attributes
    end

    def get_attribute(_dictionary, key, fallback = nil)
      @attributes.key?(key) ? @attributes[key] : fallback
    end
  end

  def test_a_placed_module_instance_name_yields_its_module_id
    assert_equal 'A2', Preview.send(:part_id_of, FakeInstance.new('A2 sink'))
    assert_equal 'B10', Preview.send(:part_id_of, FakeInstance.new('B10 storage'))
    assert_equal 'AW1', Preview.send(:part_id_of, FakeInstance.new('AW1 storage'))
  end

  def test_an_island_module_attribute_yields_its_stable_module_id
    assert_equal 'M1', Preview.send(
      :part_id_of,
      FakeInstance.new('Island Module 1', 'island_module_id' => 'M1')
    )
  end

  def test_unnamed_and_inner_groups_claim_no_part
    [nil, '', 'Carcass', 'Corner Door', 'Countertop', 'Base', 'Frame Front',
     'Island Module 1'].each do |name|
      assert_nil Preview.send(:part_id_of, FakeInstance.new(name)),
                 "#{name.inspect} must not be draggable"
    end
  end

  # The root owns the corner slab; it carries the JOIN's id, not a module's.
  # Reading it as a part gave the viewer a phantom cabinet called "C1" that
  # selected a module which does not exist and sat in front of the real corner
  # unit during picking.
  def test_the_root_owned_corner_worktop_is_never_a_part
    ['C1 corner worktop', 'C2 corner worktop', 'Corner worktop C1'].each do |name|
      assert_nil Preview.send(:part_id_of, FakeInstance.new(name)),
                 "#{name.inspect} is the root's slab, not a cabinet"
    end
  end

  # And the builder no longer produces the ambiguous name in the first place.
  def test_layout_builder_names_the_corner_slab_so_it_cannot_read_as_a_module
    source = File.read(File.expand_path('../kitchen_crafter/layout_builder.rb', __dir__),
                       encoding: 'UTF-8')
    assert_includes source, 'instance.name = "Corner worktop #{join[\'id\']}"'
    refute_includes source, 'instance.name = "#{join[\'id\']} corner worktop"'
  end

  def test_parts_index_reports_world_bounds_per_module
    tri = ->(ox, oy) { [ox, oy, 0, ox + 600, oy, 0, ox, oy + 619, 900] }
    buckets = {
      [nil, false, 'A1'] => { positions: tri.call(0, 0), normals: [0, 0, 1] * 3, uvs: nil },
      # Same module, second material — bounds must merge, not duplicate.
      [:other, false, 'A1'] => { positions: tri.call(0, 0), normals: [0, 0, 1] * 3, uvs: nil },
      [nil, false, 'A2'] => { positions: tri.call(600, 0), normals: [0, 0, 1] * 3, uvs: nil },
      [nil, false, nil] => { positions: tri.call(0, 0), normals: [0, 0, 1] * 3, uvs: nil }
    }

    parts = Preview.send(:part_index, buckets)
    assert_equal %w[A1 A2], parts.map { |p| p['id'] }.sort
    a1 = parts.detect { |p| p['id'] == 'A1' }
    assert_equal [0, 0, 0], a1['min']
    assert_equal [600, 619, 900], a1['max']
    a2 = parts.detect { |p| p['id'] == 'A2' }
    assert_equal [600, 0, 0], a2['min']
    # Untagged geometry (the corner worktop) is background, never a part.
    refute_includes parts.map { |p| p['id'] }, nil
  end

  def test_outlines_are_grouped_by_module_so_a_dragged_cabinet_keeps_its_edges
    edges = { 'A1' => [0, 0, 0, 1, 0, 0], nil => [5, 5, 5, 6, 5, 5] }
    groups = Preview.send(:segment_groups, edges, 6)

    tagged = groups.detect { |g| g['part'] == 'A1' }
    refute_nil tagged
    assert_equal [0, 0, 0, 1, 0, 0], tagged['positions']
    background = groups.detect { |g| !g.key?('part') }
    refute_nil background, 'root-owned outlines must still ship, just untagged'
    assert_equal [5, 5, 5, 6, 5, 5], background['positions']
  end

  def test_empty_outline_buckets_are_dropped
    assert_empty Preview.send(:segment_groups, { 'A1' => [] }, 6)
  end

  def test_finish_slot_material_changes_invalidate_cached_meshes
    material = FakeMaterial.new('Oak veneer')
    model = Struct.new(:materials).new({ 'Oak veneer' => material })
    opts = {
      finish_slots: {
        'full' => { 'type' => 'material', 'value' => 'Oak veneer' }
      }
    }
    args = [model, '{"width":800}', 'smooth', 'asis', '', '{}', opts]

    before = Preview.send(:mesh_cache_key, *args)
    material.color.red = 211
    after = Preview.send(:mesh_cache_key, *args)

    refute_equal before, after,
                 'a changed configured finish must not reuse the old material mesh'
  end

  def test_preview_applies_layered_finish_slots_before_collecting_mesh
    source = File.read(File.expand_path('../kitchen_crafter/mesh_preview.rb', __dir__),
                       encoding: 'UTF-8')
    apply_at = source.index('Main.apply_configured_finish_slots(defn, model, opts, active_finish)')
    collect_at = source.index('collect(grp.entities, Geom::Transformation.new, nil, buckets, edges, soft)')

    refute_nil apply_at
    refute_nil collect_at
    assert_operator apply_at, :<, collect_at
  end

  def test_compact_mesh_payload_has_material_references_and_deduplicated_geometry
    triangle = [0, 0, 0, 1, 0, 0, 0, 1, 0]
    normals = [0, 0, 1] * 3
    bucket = { positions: triangle + triangle, normals: normals + normals, uvs: nil }
    # Outlines are keyed by owning module; nil is the layout root's own geometry.
    edges = { nil => [0, 0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0] }
    soft = { nil => [0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 1, 0] }

    payload = JSON.parse(Preview.send(:to_mesh_json, { [nil, false, nil] => bucket }, edges, soft))
    group = payload.fetch('groups').first

    assert_equal %w[edge_groups groups materials parts soft_groups textures], payload.keys.sort
    assert_equal 'm0', group.fetch('mat')
    assert payload.fetch('materials').key?(group.fetch('mat'))
    assert_equal 6, group.fetch('stride')
    assert_equal 18, group.fetch('vertices').length
    assert_equal [0, 1, 2], group.fetch('indices')
    assert_equal Preview::DEFAULT_COLOR, group.fetch('color')
    assert_equal 6, payload.fetch('edge_groups').first.fetch('positions').length
    assert_equal 12, payload.fetch('soft_groups').first.fetch('positions').length
    # No module id on this bucket, so nothing is draggable and no part is named.
    assert_empty payload.fetch('parts')
    refute payload.fetch('edge_groups').first.key?('part')
  end

  def test_uv_payload_uses_eight_float_stride
    bucket = {
      positions: [0, 0, 0, 1, 0, 0, 0, 1, 0],
      normals: [0, 0, 1] * 3,
      uvs: [0, 0, 1, 0, 0, 1]
    }

    compact = Preview.send(:compact_bucket, bucket)

    assert_equal 8, compact[:stride]
    assert_equal 24, compact[:vertices].length
    assert_equal [0, 1, 2], compact[:indices]
  end

  def test_inherited_texture_carries_panel_grain_direction
    texture = Struct.new(:width, :height, :image_width, :image_height, :filename).new(10, 10, 100, 100, '')
    material = FakeMaterial.new('Oak veneer')
    material.texture = texture
    bucket = {
      positions: [0, 0, 0, 1, 0, 0, 0, 1, 0],
      normals: [0, 0, 1] * 3,
      uvs: nil
    }
    identity = Preview.send(:texture_identity, material)
    Preview.instance_variable_set(:@tex_cache, identity => 'data:image/png;base64,OAK')
    payload = JSON.parse(Preview.send(:to_mesh_json,
      { [material, false, nil] => bucket }, {}, {},
      texture_direction: 'horizontal', panel_direction: true))
    group = payload.fetch('groups').first
    assert_equal 'horizontal', group.fetch('panel_texture_direction')
    assert_equal true, group.fetch('match_panel_direction')
  end

  def test_texture_identity_does_not_probe_or_cache_an_external_filename
    texture = Struct.new(:width, :height, :image_width, :image_height, :filename).new(
      10, 10, 100, 100, File.join(Dir.tmpdir, 'kcs-external-texture.png')
    )
    material = FakeMaterial.new('External texture')
    material.texture = texture

    File.stub(:realpath, ->(_path) { flunk 'external texture path was probed' }) do
      identity = Preview.send(:texture_identity, material)
      assert_includes identity, 'untrusted:'
      refute_includes identity, texture.filename
    end
  end

  def test_appliance_printed_mask_is_opaque_while_viewing_window_transmits
    mask = FakeMaterial.new('Appliance Black Printed Glass')
    window = FakeMaterial.new('Appliance Window Glass')
    window.alpha = 0.38

    mask_props = Preview.send(:material_properties, mask)
    window_props = Preview.send(:material_properties, window)

    assert_equal 'coated_glass', mask_props.fetch('kind')
    assert_operator mask_props.fetch('transmission'), :<, 0.05
    assert_equal 1.0, mask_props.fetch('opacity')
    assert_equal 'glass', window_props.fetch('kind')
    assert_operator window_props.fetch('transmission'), :>, 0.8
    assert_in_delta 0.38, window_props.fetch('opacity'), 0.01
  end

  def test_appliance_chassis_and_controls_receive_distinct_pbr_responses
    chassis = Preview.send(:material_properties,
                           FakeMaterial.new('Appliance Galvanized Chassis'))
    knob = Preview.send(:material_properties,
                        FakeMaterial.new('Appliance Machined Knob'))

    assert_equal 'metal', chassis.fetch('kind')
    assert_operator chassis.fetch('roughness'), :>, 0.4
    assert_equal 'metal', knob.fetch('kind')
    assert_operator knob.fetch('metalness'), :>, 0.9
  end

  def test_appliance_seals_markings_and_enamel_remain_dielectric
    seal = Preview.send(:material_properties,
                        FakeMaterial.new('Appliance Door Seal'))
    marking = Preview.send(:material_properties,
                           FakeMaterial.new('Appliance Control Markings'))
    vent = Preview.send(:material_properties,
                        FakeMaterial.new('Appliance Vent Shadow'))
    enamel = Preview.send(:material_properties,
                          FakeMaterial.new('Appliance Enamel Cavity'))

    assert_equal 'rubber', seal.fetch('kind')
    assert_operator seal.fetch('roughness'), :>, 0.8
    assert_equal 'matte_detail', marking.fetch('kind')
    assert_equal 'matte_detail', vent.fetch('kind')
    assert_equal 'enamel', enamel.fetch('kind')
    [seal, marking, vent, enamel].each do |props|
      assert_equal 0.0, props.fetch('metalness')
    end
  end

  def test_combi_microwave_materials_reach_the_intended_pbr_classes
    mask = Preview.send(
      :material_properties,
      FakeMaterial.new('Built-In Combi Microwave Black Ceramic Glass')
    )
    display = Preview.send(
      :material_properties,
      FakeMaterial.new('Built-In Combi Microwave LED Display Glass')
    )
    readout = Preview.send(
      :material_properties,
      FakeMaterial.new('Built-In Combi Microwave White LED Readout')
    )
    tray = Preview.send(
      :material_properties,
      FakeMaterial.new('Built-In Combi Microwave Enamelled Turntable')
    )
    mesh = Preview.send(
      :material_properties,
      FakeMaterial.new('Built-In Combi Microwave Perforated Screen')
    )
    light = Preview.send(
      :material_properties,
      FakeMaterial.new('Built-In Combi Microwave Warm Interior Light')
    )

    assert_equal 'coated_glass', mask.fetch('kind')
    assert_equal 'coated_glass', display.fetch('kind')
    assert_equal 'display', readout.fetch('kind')
    assert_equal 'enamel', tray.fetch('kind')
    assert_equal 'matte_detail', mesh.fetch('kind')
    assert_equal 'display', light.fetch('kind')
    [tray, mesh].each do |props|
      assert_equal 0.0, props.fetch('metalness')
    end
  end

  def test_refrigerator_material_names_reach_the_intended_pbr_classes
    doors = Preview.send(
      :material_properties,
      FakeMaterial.new('Refrigerator Appliance Silver Doors')
    )
    display = Preview.send(
      :material_properties,
      FakeMaterial.new('Refrigerator Display Black Glass')
    )
    feet = Preview.send(
      :material_properties,
      FakeMaterial.new('Refrigerator Stainless Levelling Feet')
    )
    vent = Preview.send(
      :material_properties,
      FakeMaterial.new('Refrigerator Rear Vent Shadow')
    )

    assert_equal 'appliance', doors.fetch('kind')
    assert_equal 'coated_glass', display.fetch('kind')
    assert_equal 'metal', feet.fetch('kind')
    assert_equal 'matte_detail', vent.fetch('kind')
  end

  def test_apron_glaze_receives_a_glossy_ceramic_response
    glaze = Preview.send(:material_properties,
                         FakeMaterial.new('White Glazed Ceramic'))

    assert_equal 'ceramic', glaze.fetch('kind')
    assert_equal 0.0, glaze.fetch('metalness')
    assert_operator glaze.fetch('roughness'), :<, 0.25
    assert_operator glaze.fetch('clearcoat'), :>=, 0.5
  end

  def test_quartz_double_sink_receives_a_matte_composite_response
    quartz = Preview.send(
      :material_properties,
      FakeMaterial.new('Sink Matte White Quartz Acrylic Composite')
    )

    assert_equal 'composite', quartz.fetch('kind')
    assert_equal 0.0, quartz.fetch('metalness')
    assert_operator quartz.fetch('roughness'), :>, 0.6
    assert_operator quartz.fetch('clearcoat'), :<, 0.05
  end

  def test_mesh_cache_is_bounded_and_lru_touched
    7.times { |index| Preview.send(:mesh_cache_store, "k#{index}", "{\"mesh\":#{index}}") }
    cache = Preview.instance_variable_get(:@mesh_cache)
    assert_equal Preview::MESH_CACHE_MAX_ENTRIES, cache.length
    refute cache.key?('k0')

    Preview.send(:mesh_cache_fetch, 'k1')
    Preview.send(:mesh_cache_store, 'k7', '{"mesh":7}')
    cache = Preview.instance_variable_get(:@mesh_cache)
    assert cache.key?('k1')
    refute cache.key?('k2')
  end

  def test_mesh_cache_key_is_stable_but_changes_with_geometry_and_style
    model = Object.new
    args = [model, '{"width":600}', 'shaker', 'color', '#ffffff', '{"detail_quality":"standard"}']
    base = Preview.send(:mesh_cache_key, *args, {})

    assert_equal base, Preview.send(:mesh_cache_key, *args, {})
    refute_equal base, Preview.send(:mesh_cache_key, model, '{"width":800}', 'shaker', 'color', '#ffffff', args[5], {})
    refute_equal base, Preview.send(:mesh_cache_key, model, args[1], 'smooth', 'color', '#ffffff', args[5], {})
  end

  def test_delivery_keeps_generation_separate_from_cached_json
    dialog = Class.new do
      attr_reader :script

      def execute_script(value)
        @script = value
      end
    end.new

    Preview.send(:deliver_mesh, dialog, '{"groups":[]}', 17)

    assert_equal 'setPreviewMesh({"groups":[]}, 17)', dialog.script
  end

  def test_error_delivery_json_escapes_message_and_preserves_generation
    dialog = Class.new do
      attr_reader :script

      def execute_script(value)
        @script = value
      end
    end.new

    Preview.send(:deliver_error, dialog, "bad \"map\"\npath", 19)

    assert_equal 'previewMeshError("bad \\"map\\"\\npath", 19)', dialog.script
  end

  def test_renderer_does_not_reapply_controls_to_explicit_sketchup_uvs
    source = File.read(File.expand_path('../kitchen_crafter/html/app.js', __dir__),
                       encoding: 'UTF-8')

    assert_includes source, '(g.mapped===true&&mappedUV)'
    assert_includes source, '?[uu,vv]:glTransformTextureUV(uu,vv,uvDesc)'
  end

  def test_renderer_contract_contains_maps_stale_guard_and_reusable_upload
    source = File.read(File.expand_path('../kitchen_crafter/html/app.js', __dir__),
                       encoding: 'UTF-8')

    assert_includes source, 'glPreviewResponseIsStale(requestId)'
    assert_includes source, 'uUseNormalMap'
    assert_includes source, 'uUseAoMap'
    assert_includes source, 'gl.bufferSubData(gl.ARRAY_BUFFER,0,td.subarray(0,floatCount))'
    # capturePreview/glCapturePreview only ever existed in the legacy app_v2.js
    # (since deleted) and was never ported into app.js — not part of this
    # contract.
  end

  # SketchUp colorizes a tinted texture (luminance from the image, hue from the
  # colour). Multiplying image × colour squared an uploaded wood against its own
  # average and rendered it far darker and more saturated than the source photo.
  def test_colorized_textures_are_colorized_not_multiplied
    source = File.read(File.expand_path('../kitchen_crafter/html/app.js', __dir__),
                       encoding: 'UTF-8')

    assert_includes source, 'uniform float uColorize;'
    assert_includes source, 'if(uColorize>0.5){'
    assert_includes source, 'float lumTex=dot(texel.rgb,vec3(0.2126,0.7152,0.0722));'
    assert_includes source, 'gl.uniform1f(glLocs.colorize,tg.colorize?1:0);'
    # Plain textured materials still carry a white tint, so their multiply is
    # the identity and the image reaches the screen unchanged.
    assert_includes source, 'var tint=colorized?[cr,cg,cb,alpha]:(desc?[1,1,1,alpha]:[cr,cg,cb,alpha]);'
  end

  # The size-variant material exists only to retile the SAME image. Copying the
  # source colour onto it COLORIZED it — and Material#color on a plain textured
  # material returns the texture's average, so every uploaded finish came back
  # tinted with itself.
  def test_texture_size_variant_is_not_colorized_and_tolerates_rounding
    source = File.read(File.expand_path('../kitchen_crafter/main.rb', __dir__),
                       encoding: 'UTF-8').gsub("\r\n", "\n")
    method_source = source[/def self\.apply_texture_controls.*?^    end$/m].to_s
    refute_empty method_source, 'could not locate apply_texture_controls'

    assert_includes method_source, 'variant.texture = source unless variant.texture'
    assert_includes method_source, 'mat.materialType.to_i == 2'
    refute_match(/variant\.color = mat\.color if mat\.color/, method_source,
                 'the size variant must not be colorized with the source average')
    # 24 in (609.6 mm) vs the panel's 610 mm default must NOT spawn a variant.
    assert_includes method_source, '(texture.width.to_f * 25.4 - width_mm).abs > 0.5'
  end
end

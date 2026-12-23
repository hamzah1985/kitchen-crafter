require 'minitest/autorun'

class OclCompatibilityTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__).freeze
  BUILDER_PATH = File.join(ROOT, 'kitchen_crafter', 'builder.rb').freeze
  ISLAND_BUILDER_PATH = File.join(ROOT, 'kitchen_crafter', 'island_builder.rb').freeze
  MAIN_PATH = File.join(ROOT, 'kitchen_crafter', 'main.rb').freeze
  EXPORTER_PATH = File.join(ROOT, 'kitchen_crafter', 'exporter.rb').freeze
  RESIZER_PATH = File.join(ROOT, 'kitchen_crafter', 'resizer.rb').freeze
  SMART_CUTOUTS_PATH = File.join(ROOT, 'kitchen_crafter', 'smart_cutouts.rb').freeze
  MESH_PREVIEW_PATH = File.join(ROOT, 'kitchen_crafter', 'mesh_preview.rb').freeze
  ACCEPTANCE_PATH = File.join(ROOT, 'scripts', 'mcp_ocl_acceptance.rb').freeze

  def setup
    @builder = File.read(BUILDER_PATH, encoding: 'UTF-8')
    @island_builder = File.read(ISLAND_BUILDER_PATH, encoding: 'UTF-8')
    @main = File.read(MAIN_PATH, encoding: 'UTF-8')
    @exporter = File.read(EXPORTER_PATH, encoding: 'UTF-8')
    @resizer = File.read(RESIZER_PATH, encoding: 'UTF-8')
    @smart_cutouts = File.read(SMART_CUTOUTS_PATH, encoding: 'UTF-8')
    @mesh_preview = File.read(MESH_PREVIEW_PATH, encoding: 'UTF-8')
    @acceptance = File.read(ACCEPTANCE_PATH, encoding: 'UTF-8')
  end

  # Hardware that has a physical envelope must be an OCL-countable component,
  # not a face-bearing SketchUp Group.
  def test_hinge_links_are_hardware_components
    body = method_source(@builder, 'add_hinge_links')

    assert_includes body, 'add_hardware_part'
    assert_match(/['"]Hinge Link['"]/, body)
    refute_match(/parent\.add_group/, body)
  end

  def test_standard_concealed_hinge_has_one_purchased_component_boundary
    build = method_source(@builder, 'add_standard_concealed_hinge')
    route = method_source(@builder, 'add_hinges')

    assert_includes route, 'add_standard_concealed_hinge('
    refute_includes route, 'add_hinge_plate('
    refute_includes route, 'add_hinge_links('
    assert_includes build, 'componentize_group_part('
    assert_match(/['"]Hinge['"]/, build)
    assert_includes build, "'Hinge Cup and Flange'"
    assert_includes build, "'Hinge Mounting Plate and Folded Arm'"
    assert_includes build, "'Hinge Articulated Links'"
    assert_includes build, ':hardware, cache_options'
  end

  def test_standard_concealed_hinge_cache_key_includes_mount_inset
    build = method_source(@builder, 'add_standard_concealed_hinge')

    assert_includes build,
                    '[:mount_inset_mm, layout[:mount_inset_mm].round(3)]'
  end

  def test_live_acceptance_requires_realistic_nested_standard_hinges
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_cabinets')
    inspect = method_source(
      @acceptance, 'inspect_standard_concealed_hinges'
    )

    assert_includes run, 'standard_cabinets = build_test_cabinets(model)'
    assert_includes run,
                    'inspect_standard_concealed_hinges(standard_cabinets)'
    assert_includes build, 'instances << instance'
    assert_includes inspect, 'failures = []'
    assert_includes inspect, "exact_named_descendants(instance, 'Hinge', [])"
    assert_includes inspect, 'CONCEALED_HINGE_INTERNAL_NAMES.first(3)'
    assert_includes @acceptance, "'Hinge Cup and Flange'"
    assert_includes inspect, "'Hinge Mounting Plate and Folded Arm'"
    assert_includes @acceptance, "'Hinge Articulated Links'"
    assert_includes @acceptance, 'hinge visual internals leaked into the cut list'
  end

  def test_catalog_blind_corner_uses_generic_manufacturing_parts_and_live_acceptance_checks_it
    build = method_source(@builder, 'build_blind_corner')
    run = method_source(@acceptance, 'run')
    acceptance_build = method_source(@acceptance, 'build_test_blind_corner')
    inspect = method_source(@acceptance, 'inspect_blind_corner')

    assert_includes build, "'Corner Filler'"
    assert_includes build, "'Corner Filler Return'"
    assert_includes build, "'Blind Front'"
    assert_includes build, 'add_panel('
    assert_includes run, 'blind_corner = build_test_blind_corner(model)'
    assert_includes run, 'inspect_blind_corner(blind_corner)'
    assert_includes acceptance_build, "width: 1270.0"
    assert_includes acceptance_build, "front: :blind"
    assert_includes inspect, 'Sketchup::ComponentInstance'
    assert_includes inspect, 'blind_corner_validated'
  end

  def test_drawer_over_door_blind_profiles_keep_manufactured_leaves_and_one_pullout_boundary
    dispatch = method_source(@builder, 'populate')
    build = method_source(@builder, 'build_base_blind_drawer_door')
    mechanism = method_source(@builder, 'build_blind_corner_mechanism')

    assert_includes dispatch, 'base_blind_drawer_door?(spec)'
    assert_includes dispatch, 'build_base_blind_drawer_door('
    assert_includes build, 'add_drawer('
    assert_includes build, 'add_door('
    assert_includes build, 'add_panel('
    assert_includes build, "'Blind Corner Adjustable Shelf'"
    assert_includes build, "'Blind Corner Drawer Divider'"
    assert_includes build, "'Corner Filler'"
    assert_includes build, "'Corner Filler Return'"
    assert_includes build, "'Plinth Corner Return'"
    assert_includes build, "'Blind Corner Partition'"
    assert_includes build, "'Blind Corner Blind Cover'"
    assert_includes build, 'layout[:filler_return_depth]'
    assert_includes build, 'layout[:plinth_corner_return_depth]'
    refute_includes build, "'Blind Corner Distance Piece'"
    assert_includes build, 'drawer.transform!('
    refute_includes build, 'build_custom_rows'

    assert_includes build, 'build_blind_corner_mechanism('
    assert_includes mechanism, 'opencutlist_hardware_material('
    assert_includes mechanism, "'blind_corner_pullout_mechanism'"
    assert_includes mechanism, 'componentize_group_part('
    assert_includes mechanism, 'detail_quality'
  end

  def test_drawer_over_door_blind_profile_clears_identity_and_stamps_shelf_datums
    normalize = method_source(
      @builder, 'normalize_base_blind_drawer_door_spec'
    )
    clear = method_source(
      @builder, 'clear_base_blind_drawer_door_identity_attributes'
    )
    settings = method_source(
      @builder, 'canonical_base_blind_drawer_door_settings'
    )
    stamp = method_source(@builder, 'stamp')
    rebuild = method_source(@builder, 'rebuild')

    assert_includes normalize,
                    'BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each'
    assert_includes normalize,
                    'normalized[:shelf_width] = BASE_BLIND_DRAWER_DOOR_SHELF_WIDTH'
    assert_includes normalize,
                    'normalized[:shelf_depth] = BASE_BLIND_DRAWER_DOOR_SHELF_DEPTH'
    assert_includes clear, '[ADICT, LEGACY_ADICT].each'
    assert_includes clear, 'entity.delete_attribute(dictionary, key)'
    assert_includes stamp, "'shelf_width_mm' =>"
    assert_includes stamp, "'shelf_depth_mm' =>"
    assert_includes stamp,
                    'clear_base_blind_drawer_door_identity_attributes(defn)'
    assert_includes settings,
                    "result['shelf_width_mm'] = BASE_BLIND_DRAWER_DOOR_SHELF_WIDTH"
    assert_includes settings,
                    "result['shelf_depth_mm'] = BASE_BLIND_DRAWER_DOOR_SHELF_DEPTH"
    assert_includes rebuild, 'spec = normalize_base_blind_drawer_door_spec(spec)'
    assert_includes rebuild, 'stamp(defn, spec, style, opts)'
  end

  def test_drawer_over_door_blind_builtin_and_mechanism_are_origin_authored
    build = method_source(@builder, 'build_base_blind_drawer_door')
    mechanism = method_source(@builder, 'build_blind_corner_mechanism')

    assert_match(
      /build_carcass\(.*?base_style\.to_s == 'builtin'/m,
      build
    )
    assert_includes build, "if show_plinth && base_style.to_s != 'builtin'"
    assert_includes mechanism,
                    'mechanism_anchor = [blind_x, front_t + 42.0, leg_h]'
    assert_includes mechanism,
                    'zz - mechanism_anchor[2]'
    assert_includes mechanism,
                    'arm_start - mechanism_anchor[0]'
    assert_includes mechanism,
                    'BASE_BLIND_DRAWER_DOOR_MECHANISM_ORIGIN_REVISION'
    assert_match(/:hardware, \{\}\s*\)/m, mechanism)
    assert_includes mechanism,
                    'mechanism.transform!(part_at(*mechanism_anchor))'
  end

  def test_live_acceptance_places_and_inspects_both_drawer_door_blind_profiles
    run = method_source(@acceptance, 'run')
    build = method_source(
      @acceptance, 'build_test_drawer_door_blind_corners'
    )
    inspect = method_source(
      @acceptance, 'inspect_drawer_door_blind_corners'
    )
    worker_at = run.index('CutlistGenerateWorker.new')
    build_at = run.index('build_test_drawer_door_blind_corners(model)')

    refute_nil worker_at
    refute_nil build_at
    assert_operator build_at, :<, worker_at
    assert_includes run,
                    'inspect_drawer_door_blind_corners('
    assert_includes run, 'build_test_drawer_door_blind_builtin(model)'
    assert_includes run,
                    'inspect_drawer_door_blind_builtin(drawer_door_blind_builtin)'
    assert_includes run,
                    "result['failures'].concat(drawer_door_blind_structure['failures'])"
    assert_includes run,
                    "result['summary'].merge!(drawer_door_blind_structure['summary'])"

    assert_includes build, 'BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE'
    assert_includes build, 'BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE'
    assert_includes build, "'hinge' => 'left'"
    assert_includes build, "'hinge' => 'right'"
    assert_includes build, 'width: 1275.0'
    assert_includes build, 'height: 880.0'
    assert_includes build, 'depth: 675.0'
    assert_includes build, 'system_depth: 600.0'
    assert_includes build, 'body_depth: 665.0'
    assert_includes build, 'clearance_width: 75.0'

    assert_includes inspect, "'blind_drawer_row_height_mm' => 200.0"
    assert_includes inspect, "'blind_door_row_height_mm' => 600.0"
    assert_includes inspect, "'blind_filler_gap_mm' => 50.0"
    assert_includes inspect, "'blind_filler_board_width_mm' => 70.0"
    assert_includes inspect, "'blind_fitting_clearance_mm' => 5.0"
    assert_includes inspect, "'blind_filler_return_depth_mm' => 71.0"
    assert_includes inspect, "'blind_geometry_revision' => 2.0"
    assert_includes inspect, 'definition.bounds.max.y'
    assert_includes inspect, 'definition.bounds.min.y'
    assert_includes inspect, "'Blind Corner Drawer Divider'"
    assert_includes inspect, "'Corner Filler'"
    assert_includes inspect, "'Corner Filler Return'"
    assert_includes inspect, "'Plinth Corner Return'"
    assert_includes inspect, "'Blind Corner Partition'"
    assert_includes inspect, "'Blind Corner Blind Cover'"
    assert_includes inspect, 'expected_filler_xyz'
    assert_includes inspect, 'expected_return_xyz'
    assert_includes inspect, 'expected_plinth_xyz'
    assert_includes inspect, '[70.0, 21.0, 798.0]'
    assert_includes inspect, '[21.0, 71.0, 798.0]'
    assert_includes inspect, '[18.0, 105.0, 80.0]'
    assert_includes inspect, '[600.0, 18.0, 796.0]'
    assert_includes inspect, "[596.0, 196.0, 21.0]"
    assert_includes inspect, "[596.0, 596.0, 21.0]"
    assert_includes inspect, "mechanism_family = 'Blind Mechanism'"
    assert_includes inspect,
                    "suspension_rail_family = 'Blind Corner Rear Suspension Rail'"
    assert_includes inspect, "owner == 'blind_corner_pullout_mechanism'"
    assert_includes inspect, "owner == 'blind_corner_suspension_rail'"
    assert_includes inspect, "'shelf_width_mm' => 1229.0"
    assert_includes inspect,
                    'BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each'
    assert_includes inspect, 'expected_origin = [38.0, 63.0, 80.0]'
    assert_includes inspect,
                    'BASE_BLIND_DRAWER_DOOR_MECHANISM_ORIGIN_REVISION'
    assert_includes inspect, 'local_min_x >= -5.0'
    assert_includes inspect, 'nested_parts = manufacturing_leaf_paths(mechanism)'
    assert_includes inspect, 'mechanism_quantity == 1'
    assert_includes inspect, 'suspension_quantity == 2'
    assert_includes inspect, 'filler_quantity == 2'
    assert_includes inspect, 'filler_return_quantity == 2'
    assert_includes inspect, 'plinth_return_quantity == 2'
    assert_includes inspect,
                    "filler_rows.first['material_type'] == SHEET_GOOD"
    assert_includes inspect,
                    "filler_return_rows.first['material_type'] == SHEET_GOOD"
    assert_includes inspect,
                    "plinth_return_rows.first['material_type'] == SHEET_GOOD"
    assert_includes inspect, 'drawer_door_blind_pullout_internal_rows'
    assert_includes inspect, 'drawer_door_blind_live_validated'
    builtin = method_source(
      @acceptance, 'inspect_drawer_door_blind_builtin'
    )
    assert_includes builtin, "direct_named_child(carcass, 'Kick Front')"
    assert_includes builtin, 'descendant_face_points(side)'
    assert_includes builtin, 'kick_rear_y = builder::PLINTH_SET + builder::PLINTH_T'
    assert_includes builtin, 'expected_y = [21.0, kick_rear_y, 665.0]'
    assert_includes builtin, '%w[Base Left\\ Foot Right\\ Foot]'
    assert_includes builtin, 'drawer_door_blind_builtin_live_validated'
  end

  def test_live_acceptance_keeps_front_and_compact_wet_hot_checks_plan_only
    lifecycle = method_source(
      @acceptance, 'inspect_configurator_lifecycle_contracts'
    )
    recommendation = method_source(
      @acceptance, 'inspect_l_recommendation_plan'
    )
    probe = method_source(
      @acceptance, 'inspect_base_storage_front_plans'
    )
    compact_wet_hot = method_source(
      @acceptance, 'inspect_compact_l_wet_hot_separator'
    )

    assert_includes recommendation,
                    'inspect_base_storage_front_plans(planning, planner, request)'
    assert_includes recommendation,
                    'inspect_compact_l_wet_hot_separator(planning, planner)'
    assert_includes probe, "%w[drawers doors drawer_door]"
    assert_includes probe,
                    "candidate['layout_preferences']['base_storage_front'] = choice"
    assert_includes probe, "'base_storage_front_plans_validated'"
    assert_includes probe, "entry['front'].to_s == 'custom'"
    assert_includes probe, "entry['kind'].to_s == 'sink'"
    assert_includes probe, "sink['drawers'].to_i == 2"
    assert_includes probe, "fitted-sink front contract"
    assert_includes probe, "base_storage_front_sink_variants"
    assert_includes probe,
                    "rows.map { |row| row['type'].to_s } == %w[drawer door]"
    assert_includes lifecycle,
                    'BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE'
    assert_includes lifecycle,
                    'BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE'
    assert_includes lifecycle,
                    "'configurator_base_blind_product_canonicalized'"
    assert_includes lifecycle,
                    "[1275.0, 880.0, 675.0]"
    assert_includes lifecycle,
                    'BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS'
    assert_includes lifecycle, '.none? do |key|'
    assert_includes compact_wet_hot, "'clear_length_mm' => 3000"
    assert_includes compact_wet_hot, "'clear_length_mm' => 2400"
    assert_includes compact_wet_hot,
                    'same_run_sink_cooking_separator_violations'
    assert_includes compact_wet_hot,
                    'sink_cooking_separator_module?'
    assert_includes compact_wet_hot, 'compact_separator_shapes'
    assert_includes compact_wet_hot, "shape == ['drawers', 1, 0]"
    assert_includes compact_wet_hot,
                    "'l_compact_wet_hot_separator_validated'"
    assert_includes compact_wet_hot, 'separator_widths.min < 200.0'
  end

  def test_live_acceptance_exercises_user_material_name_collisions
    run = method_source(@acceptance, 'run')
    seed = method_source(@acceptance, 'seed_hardware_material_collisions')
    inspect = method_source(@acceptance, 'inspect_hardware_material_collisions')

    assert_includes run, 'seed_hardware_material_collisions(model)'
    assert_includes run, 'inspect_hardware_material_collisions('
    assert_includes seed, "'Hinge Nickel'"
    assert_includes seed, "'Cabinet Handle 202225'"
    assert_includes seed, "'Cabinet Carcass'"
    assert_includes seed, "collisions['structural']"
    assert_includes seed, 'SHEET_MATERIAL_OWNER_ATTRIBUTE'
    assert_includes seed, 'HARDWARE_MATERIAL_COLLISION_PROBES'
    assert_includes @acceptance,
                    "'Kitchen Crafter Hardware - Glazed Ceramic Apron Sink'"
    assert_includes @acceptance, "'Carousel Hardware'"
    assert_includes @acceptance,
                    "'Kitchen Crafter Hardware - Blind Corner Suspension Rail'"
    assert_includes @acceptance, "'Wire Basket Steel'"
    assert_includes @acceptance, "'Built-in Appliance Hardware'"
    assert_includes seed, 'SHEET_GOOD'
    assert_includes inspect, 'HARDWARE'
    assert_includes inspect, "'hardware_material_owner'"
    assert_includes inspect, "'owned_probes'"
    assert_includes inspect, 'SHEET_MATERIAL_OWNER_ATTRIBUTE'
    assert_includes inspect, 'collision_rows'
  end

  def test_each_working_drawer_owns_one_countable_runner_pair
    drawer = method_source(@builder, 'add_drawer')
    runner = method_source(@builder, 'add_drawer_runner_pair')

    assert_equal 1, drawer.scan(/\badd_drawer_runner_pair\b/).length
    assert_match(/unless suppress_interior.*?add_drawer_runner_pair/m, drawer)
    assert_match(/['"]Moving Drawer['"]/, drawer)
    assert_match(/['"]drawer_extension['"]/, drawer)
    assert_equal 1, runner.scan(/\badd_hardware_part\b/).length
    assert_match(/['"]Drawer Runner Pair['"]/, runner)
    assert_includes runner, 'DRAWER_SLIDE_GEOMETRY_REVISION'
    [
      'Fixed Cabinet Members',
      'Intermediate Telescopic Members',
      'Moving Drawer Members',
      'Ball-Bearing Cages',
      'Soft-Close Dampers',
      'Mounting Brackets and Screws'
    ].each do |visual_name|
      assert_includes runner, "'#{visual_name}'"
    end
    assert_includes runner, '=parent!drawer_extension/2'
    assert_includes runner, '=parent!drawer_extension'
    assert_includes @acceptance, 'def inspect_drawer_runner_structure'
    assert_includes @acceptance, 'def validate_drawer_runner_geometry!'
    assert_includes @acceptance, "DRAWER_RUNNER_BOM_FAMILY = 'Drawer Runner Pair'"
  end

  def test_lift_mechanisms_are_hardware_components
    body = method_source(@builder, 'add_lift_up_hardware')

    assert_operator body.scan(/\badd_hardware_part\b/).length, :>=, 2
    assert_match(/['"]Lift Hardware['"]/, body)
    assert_match(/['"]Lift Hardware Fixed['"]/, body)
    refute_match(/(?:add_microbeveled_box|add_box|cyl|strap)\(\s*(?:moving|fixed)\.entities\b/m, body)
  end

  def test_metal_base_is_one_hardware_component
    body = method_source(@builder, 'build_metal_base')

    assert_includes body, 'add_hardware_part'
    assert_match(/['"]Metal Base['"]/, body)
    assert_match(
      /base_part\.material\s*=\s*part_material\s*\|\|\s*opencutlist_hardware_material\(/m,
      body
    )
    refute_match(/base_part\.material\s*=\s*material\(/m, body)
    refute_match(/\bents\.add_face\b/, body)
  end

  def test_island_base_reuses_the_metal_frame_as_a_distinct_hardware_finish
    body = method_source(@builder, 'build_island_plinth')

    assert_includes body, "'Island Base'"
    assert_includes body, 'ISLAND_BASE_COLOR'
    assert_includes body, 'build_metal_base'
    assert_includes body, "'island_shared_base'"
  end

  def test_custom_row_dividers_are_panel_components
    body = method_source(@builder, 'build_custom_rows')

    assert_match(/add_panel\(.*?['"]Divider Panel/m, body)
    refute_match(/add_box\(\s*ensure_struct\.call/m, body)
  end

  def test_end_cover_and_upstand_parts_are_manufacturing_components
    build = method_source(@builder, 'build_finishing_parts')
    plan = method_source(@builder, 'finishing_part_specs')

    assert_includes build, 'add_panel('
    refute_match(/\b(?:add_box|add_microbeveled_box)\s*\(/, build)
    assert_includes plan, "family: cover ? 'Cover Panel' : 'End Panel'"
    assert_includes plan, "family: 'Upstand'"
    assert_includes plan, 'edge_band: :front'
    assert_includes @builder, "'End Panel', 'Cover Panel'"
    assert_match(/populate\(.*?build_finishing_parts.*?tag_opencutlist_materials/m,
                 method_source(@builder, 'build'))
    assert_includes @acceptance, "left_side_panel: 'end'"
    assert_includes @acceptance, "right_side_panel: 'cover'"
    assert_includes @acceptance, 'def validate_finishing_parts_bom'
  end

  def test_live_finishing_validation_matches_dimensioned_opencutlist_names
    validator = Module.new
    validator.const_set(:SHEET_GOOD, 2)
    validator.const_set(
      :FINISHING_BOM_MATERIALS,
      {
        'End Panel' => 'KCS MCP Front',
        'Cover Panel' => 'KCS MCP Front',
        'Upstand' => 'Countertop Marble'
      }
    )
    %w[
      cutlist_name_matches_family?
      cutlist_family_rows
      validate_finishing_parts_bom
    ].each do |name|
      validator.module_eval(method_source(@acceptance, name), ACCEPTANCE_PATH)
    end
    subject = Object.new.extend(validator)
    rows = [
      {
        'name' => 'End Panel 800x600x19 EB-front 6',
        'count' => 2, 'material_type' => 2,
        'material' => 'KCS MCP Front', 'edge_count' => 1
      },
      {
        'name' => 'Cover Panel 880x619x19 EB-front 6',
        'count' => 2, 'material_type' => 2,
        'material' => 'KCS MCP Front', 'edge_count' => 1
      },
      {
        'name' => 'Upstand 600x100x20 6',
        'count' => 2, 'material_type' => 2,
        'material' => 'Countertop Marble', 'edge_count' => 0
      }
    ]
    failures = []

    result = subject.validate_finishing_parts_bom(failures, rows)

    assert_empty failures
    assert_equal 1, result['End Panel'].length
    assert_equal 1, result['Cover Panel'].length
    assert_equal 1, result['Upstand'].length
    assert subject.cutlist_name_matches_family?(
      'End Panel 800x600x19 EB-front 6', 'End Panel'
    )
    refute subject.cutlist_name_matches_family?(
      'End Panel 800x600x19 EB-front 6 - Edge Length 1', 'End Panel'
    )
    refute subject.cutlist_name_matches_family?(
      'End Panel Return 800x600x19', 'End Panel'
    )
  end

  def test_accessory_mounting_solids_are_nested_hardware_components
    body = method_source(@builder, 'build_accessory_mounting')

    assert_match(/add_hardware_part\(.*?['"]Shelf Bracket['"]/m, body)
    assert_match(/add_hardware_part\(.*?['"]Plinth Clip['"]/m, body)
    refute_match(/Filler Cleat|rear_cleats/, body)
    refute_match(
      /(?:add_microbeveled_box|add_box|cyl|strap)\(\s*hardware\.entities\b/m,
      body
    )
  end

  def test_fridge_is_one_collision_safe_hardware_component
    body = method_source(@builder, 'build_freestanding_fridge_836')

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, "'Freestanding Refrigerator'"
    assert_includes body, ':hardware'
    assert_operator(
      @builder[/FREESTANDING_FRIDGE_836_GEOMETRY_REVISION\s*=\s*(\d+)/, 1].to_i,
      :>=, 3
    )
    assert_match(
      /\[:freestanding_fridge_836,\s*FREESTANDING_FRIDGE_836_GEOMETRY_REVISION,\s*REFRIGERATION_GRILLE_GEOMETRY_REVISION\]/m,
      body
    )
    assert_match(/:hardware,\s*\{\}/m, body)
    refute_includes body, 'detail_quality'
    assert_includes body, 'opencutlist_hardware_material'
    assert_includes body, "'freestanding_fridge_836'"
    assert_includes body,
                    "'Kitchen Crafter Hardware - Freestanding Refrigerator Silver'"
  end

  def test_bottom_freezer_is_one_reusable_hardware_purchase_with_visual_groups
    body = method_source(@builder, 'build_freestanding_fridge_bottom_freezer_595')
    assert_includes body, 'componentize_group_part'
    assert_includes body, 'opencutlist_hardware_material'
    assert_includes body, ':bottom_freezer_595'
    assert_includes body, ':hardware'
    refute_includes body, 'detail_quality'
    refute_includes body, 'open_pv'
    %w[build_bottom_freezer_595_shell build_bottom_freezer_595_doors
       build_bottom_freezer_595_controls build_bottom_freezer_595_services].each do |method|
      detail = method_source(@builder, method)
      refute_includes detail, 'add_panel'
      refute_includes detail, 'add_hardware_part'
      refute_includes detail, 'componentize_group_part'
    end
    assert_includes method_source(@acceptance, 'run'), 'build_test_bottom_freezer_595(model)'
    assert_includes method_source(@acceptance, 'validate_bottom_freezer_595_geometry!'), 'pane.manifold?'
  end

  def test_top_freezer_700_is_one_exact_hardware_component
    body = method_source(@builder, 'build_freestanding_fridge_top_freezer_700')
    attributes = method_source(
      @builder, 'freestanding_fridge_top_freezer_700_attributes'
    )

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, 'FREESTANDING_FRIDGE_TOP_FREEZER_700_NAME'
    assert_includes body, ':hardware'
    assert_includes body, ':top_freezer_700'
    assert_includes body, 'FREESTANDING_FRIDGE_TOP_FREEZER_700_GEOMETRY_REVISION'
    assert_includes body, 'build_top_freezer_700_body'
    assert_includes body, 'build_top_freezer_700_display'
    # The fridge door is a plain black face: the modelled water-dispenser
    # recess read as an artefact rather than as a product feature.
    refute_includes body, 'build_top_freezer_700_dispenser'
    assert_includes body,
                    "'Kitchen Crafter Hardware - 460 L Matte Black Top-Freezer Refrigerator'"
    refute_includes body, 'detail_quality'
    assert_includes attributes,
                    "'controls' => 'External temperature display'"
    assert_includes attributes,
                    "'features' => 'Top-freezer configuration; external temperature display'"
    refute_match(
      /inverter compressor|automatic ice maker|smart controls/i,
      attributes
    )
  end

  def test_top_freezer_700_internal_details_are_not_bom_parts
    %w[
      build_top_freezer_700_body
      build_top_freezer_700_doors
      build_top_freezer_700_seam_handle
      build_top_freezer_700_display
      build_top_freezer_700_badge
      build_top_freezer_700_feet_and_rear
    ].each do |method|
      body = method_source(@builder, method)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method} must stay decorative inside the one purchased appliance"
      )
    end
  end

  def test_fridge_internal_details_are_not_bom_parts
    %w[
      build_fridge_836_doors
      build_fridge_836_base_and_feet
      build_fridge_836_top_hinges
      build_fridge_836_touch_display
      build_fridge_836_badge
      build_fridge_836_rear_detail
    ].each do |method|
      body = method_source(@builder, method)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method} must stay decorative inside the one purchased appliance"
      )
    end
  end

  def test_integrated_fridge_540_is_one_fixed_reusable_hardware_component
    body = method_source(@builder, 'build_integrated_fridge_540_product')
    housing = method_source(@builder, 'build_fridge_freezer_housing')

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, 'INTEGRATED_FRIDGE_540_PRODUCT_NAME'
    assert_includes body,
                    "'Kitchen Crafter Hardware - 540 mm Integrated Fridge-Freezer'"
    assert_includes body, 'INTEGRATED_FRIDGE_540_GEOMETRY_REVISION'
    assert_includes body, ':hardware, {}'
    refute_includes body, 'detail_quality'
    assert_includes housing, 'build_integrated_fridge_540_product'
    assert_equal 2, housing.scan(/door_row\(/).length
    assert_includes housing, 'INTEGRATED_FRIDGE_540_FURNITURE_FREEZER_ZONE'
    assert_includes housing, 'INTEGRATED_FRIDGE_540_DOOR_OPEN_DEG'
    refute_includes housing, 'appliance_face'
    refute_includes housing, "add_panel(ents, 'Divider'"
  end

  def test_integrated_fridge_540_realism_stays_inside_the_one_purchased_product
    %w[
      build_integrated_fridge_540_shell
      build_integrated_fridge_540_fridge_compartment
      build_integrated_fridge_540_bottle_rack
      build_integrated_fridge_540_fan_and_controls
      build_integrated_fridge_540_freezer_compartment
      build_integrated_fridge_540_open_bin
      build_integrated_fridge_540_appliance_doors
      build_integrated_fridge_540_inner_door
      build_integrated_fridge_540_door_balcony
      build_integrated_fridge_540_installation_hardware
    ].each do |method|
      body = method_source(@builder, method)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method} must stay decorative inside the one purchased INTEGRATED_FRIDGE_540"
      )
    end

    installation = method_source(
      @builder, 'build_integrated_fridge_540_installation_hardware'
    )
    assert_includes installation, 'emitting no geometry'
    refute_match(/\badd_(?:box|microbeveled_box|hardware_part)\b/, installation)

    fridge = method_source(@builder, 'build_integrated_fridge_540_fridge_compartment')
    freezer = method_source(@builder, 'build_integrated_fridge_540_freezer_compartment')
    assert_includes fridge, 'integrated_fridge_540_interior_liner_layout'
    assert_includes freezer, 'integrated_fridge_540_interior_liner_layout'
    refute_match(/add_box\(liner\.entities,\s*18\.0,\s*34\.0/m, fridge)
    refute_match(/add_box\(liner\.entities,\s*18\.0,\s*34\.0/m, freezer)
  end

  def test_integrated_fridge_540_support_shelf_is_one_open_purchased_hardware_part
    body = method_source(@builder, 'build_integrated_fridge_540_ventilated_support_shelf')
    layout = method_source(@builder, 'integrated_fridge_540_ventilated_shelf_layout')
    carcass = method_source(@builder, 'build_carcass')
    populate = method_source(@builder, 'populate')

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, "'Fixed Ventilated Appliance Shelf'"
    assert_includes body,
                    "'Kitchen Crafter Hardware - Fixed Ventilated Appliance Shelf'"
    assert_includes body, ':hardware, {}'
    refute_includes body, 'add_panel'
    assert_includes layout, 'slot_ranges'
    assert_includes layout, 'free_area_cm2'
    assert_includes carcass, 'hood_service_opening || refrigeration'
    assert_includes carcass, 'd - INTEGRATED_FRIDGE_540_TOP_VENT_DEPTH'
    assert_includes populate, 'build_integrated_fridge_540_ventilated_support_shelf'
    assert_includes populate, 'refrigeration: is_fridge_frz'
  end

  def test_refrigeration_grilles_are_open_revised_and_counted_once
    integrated_layout = method_source(
      @builder, 'refrigeration_grille_layout'
    )
    freestanding_layout = method_source(
      @builder, 'freestanding_refrigeration_grille_layout'
    )
    geometry = method_source(@builder, 'build_open_refrigeration_grille')
    integrated = method_source(@builder, 'build_plinth_ventilation_grille')
    freestanding = method_source(@builder, 'build_fridge_836_base_and_feet')
    fridge = method_source(@builder, 'build_freestanding_fridge_836')
    fridge_attributes = method_source(
      @builder, 'freestanding_fridge_836_attributes'
    )
    populate = method_source(@builder, 'populate')
    base = method_source(@builder, 'build_base_for')

    assert_includes integrated_layout, 'REFRIGERATION_GRILLE_GEOMETRY_REVISION'
    assert_includes freestanding_layout,
                    'REFRIGERATION_GRILLE_GEOMETRY_REVISION'
    assert_includes freestanding_layout,
                    'refrigeration_projected_rectangle_union_area'
    assert_includes freestanding_layout, 'gross_free_area_cm2'
    assert_includes freestanding_layout, 'clip_obstruction_area_cm2'
    assert_includes freestanding_layout, 'free_area_cm2'
    assert_includes integrated, 'build_open_refrigeration_grille'
    assert_includes freestanding, 'build_open_refrigeration_grille'
    assert_includes freestanding, "'Bottom Air Intake Grille'"
    assert_match(
      /(?:add_hardware_part|componentize_group_part).*?['"]Integrated Fridge Plinth Ventilation Grille['"]/m,
      integrated
    )
    assert_includes integrated, ':hardware'
    assert_includes integrated, 'REFRIGERATION_GRILLE_GEOMETRY_REVISION'
    assert_includes fridge, 'FREESTANDING_FRIDGE_836_GEOMETRY_REVISION'
    assert_includes fridge, 'REFRIGERATION_GRILLE_GEOMETRY_REVISION'
    assert_includes freestanding, "'bottom_intake_gross_free_area_cm2'"
    assert_includes freestanding,
                    "'bottom_intake_clip_obstruction_area_cm2'"
    assert_includes freestanding, "'bottom_intake_free_area_cm2'"
    assert_includes fridge_attributes,
                    "'bottom_intake_gross_free_area_cm2'"
    assert_includes fridge_attributes,
                    "'bottom_intake_clip_obstruction_area_cm2'"
    assert_includes fridge_attributes, "'bottom_intake_free_area_cm2'"
    assert_match(
      /base_style == ['"]builtin['"].*?build_plinth_ventilation_grille/m,
      populate,
      'the floor-sided integrated host must receive the same purchased insert'
    )
    assert_match(
      /vented.*?build_plinth_ventilation_grille/m,
      base,
      'the ordinary plinth host must receive the purchased insert'
    )
    refute_match(
      /\b(?:add_hardware_part|componentize_group_part)\s*\(/,
      freestanding,
      'the bottom grille must stay inside the one purchased refrigerator'
    )

    [
      'Pressed Steel Perimeter Frame',
      'Insertion Sleeve',
      'Angled Louvre Blades',
      'Rear Anti-Rattle Bridges'
    ].each do |visual_name|
      assert_includes geometry, "'#{visual_name}'"
    end
    assert_includes geometry, "'Countersunk Mounting Heads'"
    assert_includes geometry, "'Rear Spring Retaining Clips'"

    acceptance_build = method_source(
      @acceptance, 'build_test_integrated_fridge_freezers'
    )
    acceptance_geometry = method_source(
      @acceptance, 'validate_integrated_fridge_grille_geometry!'
    )
    acceptance_interior = method_source(
      @acceptance, 'validate_integrated_fridge_open_interior!'
    )
    acceptance_fronts = method_source(
      @acceptance, 'validate_integrated_fridge_540_furniture_front_alignment!'
    )
    freestanding_geometry = method_source(
      @acceptance, 'validate_freestanding_refrigeration_grille_geometry!'
    )
    shared_geometry = method_source(
      @acceptance, 'validate_open_refrigeration_grille_geometry!'
    )
    acceptance_bom = method_source(
      @acceptance, 'validate_integrated_fridge_grille_bom'
    )
    run = method_source(@acceptance, 'run')
    inspect = method_source(@acceptance, 'inspect_cutlist')
    assert_includes run, 'build_test_integrated_fridge_freezers(model)'
    assert_includes acceptance_build,
                    'INTEGRATED_FRIDGE_GRILLE_BOM_FAMILY'
    assert_includes acceptance_build, 'builder.rebuild'
    assert_includes acceptance_build,
                    'grille_definitions.first.equal?'
    assert_includes acceptance_build,
                    'validate_integrated_fridge_open_interior!'
    assert_includes acceptance_build,
                    'validate_integrated_fridge_540_furniture_front_alignment!'
    assert_includes acceptance_fronts, 'INTEGRATED_FRIDGE_540_FURNITURE_FREEZER_ZONE'
    assert_includes acceptance_fronts, "'Door L'"
    assert_includes acceptance_fronts, "'Leaf'"
    assert_includes acceptance_interior, "'interior_modeled'"
    assert_includes acceptance_interior, "'210 L Refrigerator Compartment'"
    assert_includes acceptance_interior, "'79 L Three-Drawer Freezer Compartment'"
    assert_includes acceptance_geometry,
                    'REFRIGERATION_GRILLE_GEOMETRY_REVISION'
    assert_includes acceptance_geometry, "['Plinth Front', 'Kick Front']"
    assert_includes acceptance_geometry,
                    "base_style == 'builtin' ? 'Kick Front' : 'Plinth Front'"
    assert_includes acceptance_geometry,
                    'validate_open_refrigeration_grille_geometry!'
    assert_includes freestanding_geometry,
                    "'Bottom Air Intake Grille'"
    assert_includes freestanding_geometry,
                    'validate_open_refrigeration_grille_geometry!'
    assert_includes shared_geometry,
                    'assert_refrigeration_ring_open!'
    assert_includes shared_geometry,
                    'validate_refrigeration_louvre_components!'
    assert_includes shared_geometry,
                    'assert_refrigeration_gap!'
    assert_includes @acceptance,
                    'INTEGRATED_FRIDGE_GRILLE_BOM_MATERIAL'
    assert_includes acceptance_bom,
                    'INTEGRATED_FRIDGE_GRILLE_BOM_MATERIAL'
    assert_includes inspect, 'refrigeration_grille_internal_rows'
  end

  def test_integrated_fridge_grille_bom_requires_exact_material_type_and_quantity
    validator = Module.new
    validator.const_set(:HARDWARE, 5)
    validator.const_set(
      :INTEGRATED_FRIDGE_GRILLE_BOM_FAMILY,
      'Integrated Fridge Plinth Ventilation Grille'
    )
    validator.const_set(
      :INTEGRATED_FRIDGE_GRILLE_BOM_MATERIAL,
      'Kitchen Crafter Hardware - Integrated Fridge Plinth Ventilation Grille'
    )
    %w[
      cutlist_name_matches_family?
      cutlist_family_rows
      validate_integrated_fridge_grille_bom
    ].each do |name|
      validator.module_eval(method_source(@acceptance, name))
    end
    subject = Object.new.extend(validator)
    good_row = {
      'name' => 'Integrated Fridge Plinth Ventilation Grille',
      'count' => 2,
      'material_type' => 5,
      'material' =>
        'Kitchen Crafter Hardware - Integrated Fridge Plinth Ventilation Grille'
    }

    failures = []
    rows = subject.validate_integrated_fridge_grille_bom(
      failures, [good_row]
    )
    assert_empty failures
    assert_equal [good_row], rows

    failures = []
    wrong = good_row.merge('material' => 'Generic Hardware')
    subject.validate_integrated_fridge_grille_bom(failures, [wrong])
    assert_equal 1, failures.length
    assert_includes failures.first,
                    'Kitchen Crafter Hardware - Integrated Fridge Plinth Ventilation Grille'
  end

  def test_freestanding_cooker_is_one_reusable_collision_safe_hardware_component
    body = method_source(@builder, 'build_freestanding_cooker_600')

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, "'Freestanding Dual-Fuel Cooker'"
    assert_includes body, ':hardware, {}'
    assert_includes body, 'opencutlist_hardware_material'
    assert_includes body,
                    "'Kitchen Crafter Hardware - 600 mm Freestanding Dual-Fuel Cooker Graphite'"
    assert_includes body, 'FREESTANDING_COOKER_600_GEOMETRY_REVISION'
    assert_includes body, 'open_fraction.round(4)'
    refute_includes body, 'detail_quality'
  end

  def test_freestanding_cooker_realism_stays_inside_the_one_purchased_part
    %w[
      build_freestanding_cooker_600_chassis
      build_freestanding_cooker_600_cooktop
      add_freestanding_cooker_600_burner
      add_freestanding_cooker_600_probes
      add_freestanding_cooker_600_grate
      build_freestanding_cooker_600_controls
      build_freestanding_cooker_600_oven
      build_freestanding_cooker_600_wire_rack
      build_freestanding_cooker_600_door
      build_freestanding_cooker_600_drawer
      build_freestanding_cooker_600_feet
      build_freestanding_cooker_600_services
    ].each do |method|
      body = method_source(@builder, method)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method} must remain grouped detail inside the complete cooker"
      )
    end

    cooktop = method_source(@builder, 'build_freestanding_cooker_600_cooktop')
    controls = method_source(@builder, 'build_freestanding_cooker_600_controls')
    oven = method_source(@builder, 'build_freestanding_cooker_600_oven')
    door = method_source(@builder, 'build_freestanding_cooker_600_door')
    services = method_source(@builder, 'build_freestanding_cooker_600_services')
    assert_includes cooktop, "'Front Left Triple-Ring Burner'"
    assert_includes cooktop, "'Front Right Auxiliary Burner'"
    assert_includes cooktop, "'Twin Continuous Cast-Iron Pan Supports'"
    assert_includes cooktop, '6.0'
    assert_includes controls, "'Smart TFT Touchscreen'"
    assert_includes controls, '4.times do |index|'
    assert_includes oven, '[305.0, 375.0, 445.0, 515.0, 585.0]'
    assert_includes oven, "'81 L Dark-Enamel Oven Cavity'"
    assert_includes oven, "'Removable Telescopic Sliding Rail Pair'"
    assert_includes door, "'Cool-Touch Triple Glass Layers'"
    assert_includes door, 'FREESTANDING_COOKER_600_DOOR_OPEN_PROJECTION'
    assert_includes services, "'Half-Inch BSP Gas Inlet at Published Position'"
    assert_includes services, '[545.0, 586.0, 560.0]'
    drawer = method_source(@builder, 'build_freestanding_cooker_600_drawer')
    assert_includes drawer, "'Stored Removable Small Wok Support'"
  end


  def test_washing_machine_is_one_reusable_collision_safe_hardware_component
    body = method_source(
      @builder, 'build_freestanding_washing_machine_600'
    )

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, "'Generic 600 mm Front-Load Washer'"
    assert_includes body, ':hardware, {}'
    assert_includes body, 'opencutlist_hardware_material'
    assert_includes body,
                    "'Kitchen Crafter Hardware - Generic 600 mm Front-Load Washer White'"
    assert_includes body,
                    'FREESTANDING_WASHING_MACHINE_600_GEOMETRY_REVISION'
    assert_includes body, 'open_fraction.round(4)'
    refute_includes body, 'detail_quality'
  end

  def test_washing_machine_realism_stays_inside_the_one_purchased_part
    %w[
      build_freestanding_washing_machine_600_cabinet
      build_freestanding_washing_machine_600_drum
      build_freestanding_washing_machine_600_controls
      build_freestanding_washing_machine_600_door
      build_freestanding_washing_machine_600_base_and_services
    ].each do |method|
      body = method_source(@builder, method)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method} must remain grouped detail inside the complete washer"
      )
    end

    drum = method_source(
      @builder, 'build_freestanding_washing_machine_600_drum'
    )
    controls = method_source(
      @builder, 'build_freestanding_washing_machine_600_controls'
    )
    door = method_source(
      @builder, 'build_freestanding_washing_machine_600_door'
    )
    services = method_source(
      @builder, 'build_freestanding_washing_machine_600_base_and_services'
    )
    assert_includes drum, "'Individual Rear Drum Perforations'"
    assert_includes drum, "'Continuous Stainless Drum Liner'"
    assert_includes drum, "'Drum Wall Perforation Fields'"
    assert_includes drum, "'Three Stainless Drum Lifters'"
    assert_includes controls, "'Twelve-Program Rotary Selector'"
    assert_includes controls, "'0:15'"
    assert_includes door, "'Broad White Sculpted Door Surround'"
    assert_includes door, 'FREESTANDING_WASHING_MACHINE_600_DOOR_OPEN_DEGREES'
    assert_includes services, "'Three-Quarter-Inch BSP Cold-Water Inlet'"
    assert_includes services, "'Drain Hose Presentation Routing - Position Advisory Only'"
  end

  def test_live_acceptance_checks_washer_convex_safety_glass
    run = method_source(@acceptance, 'run')
    build = method_source(
      @acceptance, 'build_test_freestanding_washing_machines'
    )
    geometry = method_source(
      @acceptance, 'validate_freestanding_washing_machine_geometry!'
    )
    glass = method_source(
      @acceptance, 'validate_washing_machine_convex_glass!'
    )
    topology = method_source(
      @acceptance, 'validate_washing_machine_glass_topology!'
    )
    normals = method_source(
      @acceptance, 'validate_washing_machine_glass_normals!'
    )
    containment = method_source(
      @acceptance, 'validate_washing_machine_glass_containment!'
    )
    bom = method_source(
      @acceptance, 'validate_freestanding_washing_machine_bom'
    )
    inspect = method_source(@acceptance, 'inspect_cutlist')

    assert_includes run, 'build_test_freestanding_washing_machines(model)'
    assert_includes build, 'validate_freestanding_washing_machine_geometry!'
    assert_includes geometry, 'validate_washing_machine_convex_glass!'
    assert_includes glass, "'Convex Smoked Safety Glass'"
    assert_includes glass, 'descendant_face_points(glass)'
    assert_includes glass,
                    'FREESTANDING_WASHING_MACHINE_600_GLASS_RADIUS'
    assert_includes glass,
                    'FREESTANDING_WASHING_MACHINE_600_GLASS_EDGE_Y'
    assert_includes glass,
                    'FREESTANDING_WASHING_MACHINE_600_GLASS_BULGE'
    assert_includes glass,
                    'FREESTANDING_WASHING_MACHINE_600_GLASS_REAR_Y'
    assert_includes glass, 'centre_y + tolerance < edge_front_y'
    assert_includes glass, 'expected_cx = 300.0'
    assert_includes glass, 'expected_cz = 475.0'
    assert_includes glass, 'centre_points.all?'
    assert_includes glass, 'validate_washing_machine_glass_topology!'
    assert_includes glass, 'validate_washing_machine_glass_normals!'
    assert_includes glass, 'validate_washing_machine_glass_containment!'
    assert_includes topology, 'edge.faces.length == 2'
    assert_includes topology,
                    'faces.first.all_connected.grep(Sketchup::Face)'
    assert_includes topology, 'face.outer_loop.vertices'
    assert_includes topology, 'directions[0][0] != directions[1][1]'
    assert_includes topology, 'directions[0][1] != directions[1][0]'
    assert_includes normals,
                    'FREESTANDING_WASHING_MACHINE_600_GLASS_SEGMENTS'
    assert_includes normals,
                    'FREESTANDING_WASHING_MACHINE_600_GLASS_RADIAL_STEPS'
    assert_includes normals, 'face.normal.y.to_f < -0.01'
    assert_includes normals, 'face.normal.y.to_f > 0.99'
    assert_includes normals, 'outward_dot > 0.01'
    assert_includes containment, "'Broad White Sculpted Door Surround'"
    assert_includes containment, 'purchased.definition.bounds'
    assert_includes containment, 'surround_contains'
    assert_includes containment, 'product_contains'
    assert_includes containment, 'centred_in_surround'
    assert_includes bom, "family_rows.first['count'] == 2"
    assert_includes bom, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'washing_machine_internal_rows'
    assert_includes inspect, 'washing_machine_bom_rows'
  end

  def test_washing_machine_has_complete_native_export_views_and_clearances
    %w[
      freestanding_washing_machine_600_block
      freestanding_washing_machine_600_front_svg
      freestanding_washing_machine_600_side_svg
      freestanding_washing_machine_600_plan_svg
      freestanding_washing_machine_600_dimensions_match?
      freestanding_washing_machine_600_plan_segments
      freestanding_washing_machine_600_clearance_segments
      freestanding_washing_machine_600_plan_overlay
      dxf_freestanding_washing_machine_600_elevation
    ].each do |method|
      assert_includes @exporter, "def #{method}", method
    end
    assert_includes @exporter, 'FREESTANDING_WASHING_MACHINE_600_WIDTH_MM = 600.0'
    assert_includes @exporter, 'FREESTANDING_WASHING_MACHINE_600_HEIGHT_MM = 850.0'
    assert_includes @exporter, 'FREESTANDING_WASHING_MACHINE_600_DEPTH_MM = 659.0'
    assert_includes @exporter,
                    'FREESTANDING_WASHING_MACHINE_600_DOOR_OPEN_DEGREES = 150.0'
    assert_includes @exporter, "'APPLIANCE_CLEARANCE'"
    assert_match(/cold-water.*drain/im, @exporter)
    assert_match(/exact outlet coordinates.*not published/im, @exporter)
  end

  def test_exterior_wall_hood_is_one_reusable_hardware_component
    body = method_source(@builder, 'build_wall_mounted_hood_598')
    palette = method_source(@builder, 'wall_mounted_hood_598_palette')

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, 'WALL_MOUNTED_HOOD_598_NAME'
    assert_includes body, 'wall_mounted_hood_598_geometry_signature'
    assert_match(/:hardware,\s*\{\}/m, body)
    assert_includes body, 'stamp_wall_mounted_hood_598(instance.definition)'
    assert_includes body, "'wall_hood_slot_offset_x_mm'"
    assert_includes palette,
                    'Kitchen Crafter Hardware - 598 mm Stainless Wall-Mounted Extractor Hood'
    refute_includes body, 'detail_quality'
  end

  def test_exterior_wall_hood_realism_stays_inside_the_purchased_part
    %w[
      add_wall_mounted_hood_surface
      build_wall_mounted_hood_598_canopy
      build_wall_mounted_hood_598_filter_and_controls
      build_wall_mounted_hood_598_chimney
      build_wall_mounted_hood_598_internals
    ].each do |method|
      body = method_source(@builder, method)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method} must remain grouped detail inside the complete hood"
      )
    end

    geometry = %w[
      build_wall_mounted_hood_598_canopy
      build_wall_mounted_hood_598_filter_and_controls
      build_wall_mounted_hood_598_chimney
      build_wall_mounted_hood_598_internals
    ].map { |method| method_source(@builder, method) }.join("\n")
    [
      '598 x 471 mm Brushed Stainless Pyramidal Canopy',
      'Dishwasher-Safe Aluminium Grease Filter and Mesh',
      'Twin 4 W E14 LED Lamps behind One Frosted Lens',
      'Three-Speed Mechanical Rotary Control',
      'Telescopic 167 x 169 mm Stainless Chimney Covers',
      'Paired Recirculation Vent Grilles',
      '110 W Centrifugal Blower and Motor',
      'Ø150 Exhaust Collar with Ø120 and Ø125 Adaptors',
      'Wall Mounting Rail, Chimney Bracket and Fasteners'
    ].each { |name| assert_includes geometry, name }
    # The coiled flex and moulded plug were removed: they hung off the back of
    # the chimney as floating rings in every view of the hood.
    refute_includes geometry, '1090 mm Power Cord and Moulded Plug'
  end

  def test_gas_hobs_are_one_reusable_hardware_component_per_product
    build = method_source(@builder, 'build_cooktop_accessory')

    assert_equal 1, build.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes build, 'gas_cooktop_product?(product)'
    assert_includes build, 'build_gas_cooktop_visual'
    assert_includes build,
                    '[:kcs_gas_hob, product[:model], product[:geometry_revision]]'
    assert_includes build, 'cache_options = {}'
    assert_includes build, ':hardware, cache_options'
    assert_includes build, 'opencutlist_hardware_material'

    %w[
      build_gas_cooktop_visual
      add_gas_hob_underbody
      add_gas_hob_burner
      add_gas_flame_ports
      add_gas_igniter_and_thermocouple
      add_gas_pan_support
      add_gas_hob_controls
    ].each do |method_name|
      body = method_source(@builder, method_name)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method_name} must remain nested presentation geometry"
      )
    end
  end

  def test_combi_microwave_is_one_reusable_hardware_component
    body = method_source(@builder, 'build_built_in_combi_microwave_595')

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, 'COMBI_MICROWAVE_595_HARDWARE_NAME'
    assert_match(
      /\[:built_in_combi_microwave_595,\s*COMBI_MICROWAVE_595_GEOMETRY_REVISION\]/,
      body
    )
    assert_match(/:hardware,\s*\{\}/m, body)
    refute_includes body, 'detail_quality'
    assert_includes body, 'opencutlist_hardware_material'
    assert_includes body, "'Kitchen Crafter Hardware - Built-In 44 L Combi Microwave'"
    assert_includes body, 'stamp_built_in_combi_microwave_595(instance.definition)'
  end

  def test_combi_microwave_internal_details_are_not_bom_parts
    %w[
      build_combi_microwave_chassis
      build_combi_microwave_cavity
      build_combi_microwave_wire_ring
      build_combi_microwave_vertical_wire_ring
      build_combi_microwave_front
      build_combi_microwave_controls
      add_combi_microwave_display_digit
    ].each do |method|
      body = method_source(@builder, method)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method} must stay decorative inside the one purchased appliance"
      )
    end
  end

  def test_oven_host_reuses_the_same_purchased_combi_definition
    placement = method_source(@builder, 'place_built_in_combi_microwave_595_in_host')
    base = method_source(@builder, 'build_oven_base')
    tall = method_source(@builder, 'build_appliance_tall')
    support = method_source(@builder, 'add_built_in_combi_microwave_595_support_rail')

    assert_includes placement, 'build_built_in_combi_microwave_595(model, ents)'
    assert_includes placement, 'instance.transform!(part_at('
    refute_match(/\b(?:componentize_group_part|add_hardware_part)\s*\(/, placement)
    assert_includes base, 'place_built_in_combi_microwave_595_in_host('
    assert_includes tall, 'place_built_in_combi_microwave_595_in_host('
    assert_includes support, 'add_panel('
    refute_match(/\b(?:componentize_group_part|add_hardware_part)\s*\(/, support)
  end

  def test_dishwasher_is_one_reusable_purchased_hardware_component
    body = method_source(@builder, 'build_built_in_dishwasher_598')

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, 'BUILT_IN_DISHWASHER_598_HARDWARE_NAME'
    assert_includes body, '[:built_in_dishwasher_598, 2,'
    assert_match(/:hardware,\s*\{\}/m, body)
    assert_includes body, 'opencutlist_hardware_material'
    assert_includes body, "'Kitchen Crafter Hardware - Built-In Dishwasher 598'"
    assert_includes body, 'stamp_built_in_dishwasher_598(instance.definition)'
    refute_includes body, 'detail_quality'
  end

  def test_dishwasher_internal_details_stay_decorative_inside_the_product
    %w[
      build_built_in_dishwasher_chassis
      build_built_in_dishwasher_tub
      build_built_in_dishwasher_racks
      build_built_in_dishwasher_wire_rack
      build_built_in_dishwasher_wash_system
      build_built_in_dishwasher_base
      build_built_in_dishwasher_services
      build_built_in_dishwasher_door
    ].each do |method|
      body = method_source(@builder, method)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method} must stay inside the one purchased dishwasher item"
      )
    end
  end

  def test_dishwasher_host_manufactures_one_full_height_front_and_plinth
    body = method_source(@builder, 'build_built_in_dishwasher_module')
    front = method_source(@builder,
                          'add_built_in_dishwasher_furniture_front')

    refute_includes body, 'Dishwasher Top Infill'
    refute_includes body, 'infill_h'
    assert_includes body, "add_panel(\n          base.entities, 'Plinth Front'"
    assert_includes front, "add_shaped_part(\n        door_def.entities, 'Dishwasher Furniture Front'"
    assert_includes front, 'front_signature(style, :top'
    assert_includes front, 'panel_bottom = leg_h.to_f + rv'
    assert_includes front, 'panel_top = host_height.to_f - rv'
  end

  def test_live_acceptance_aggregates_two_dishwasher_products
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_dishwashers')
    geometry = method_source(@acceptance, 'validate_dishwasher_geometry!')
    furniture = method_source(@acceptance,
                              'validate_dishwasher_furniture_front!')
    validate = method_source(@acceptance, 'validate_dishwasher_bom')
    inspect = method_source(@acceptance, 'inspect_cutlist')

    assert_includes run, 'build_test_dishwashers(model)'
    assert_includes build, 'BUILT_IN_DISHWASHER_598_FRONT'
    assert_includes build, "quality: 'draft'"
    assert_includes build, "quality: 'ultra'"
    assert_includes build, 'purchased_definitions.first.equal?'
    assert_includes build, "named_descendant(definition, 'Dishwasher Furniture Front')"
    assert_includes build, "!named_descendant(definition, 'Dishwasher Top Infill')"
    assert_includes build, 'validate_dishwasher_furniture_front!'
    assert_includes geometry, 'BUILT_IN_DISHWASHER_598_WIDTH'
    assert_includes furniture, "panel_width_mm"
    assert_includes furniture, "panel_height_mm"
    assert_includes furniture, 'BUILT_IN_DISHWASHER_HINGE_Z'
    assert_includes geometry, 'BUILT_IN_DISHWASHER_OPENING_DEPTH'
    assert_includes geometry, 'DISHWASHER_INTERNAL_NAMES.reject'
    assert_includes validate, "family_rows.first['count'] == 2"
    assert_includes validate, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'dishwasher_internal_rows'
    assert_includes inspect, 'dishwasher_bom_rows'
  end

  def test_bar_fridge_is_one_reusable_purchased_hardware_component
    body = method_source(@builder, 'build_under_counter_fridge_product')
    fixed = method_source(@builder, 'fixed_product_front?')

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, 'UNDER_COUNTER_FRIDGE_HARDWARE_NAME'
    assert_includes body,
                    '[:under_counter_fridge, UNDER_COUNTER_FRIDGE_GEOMETRY_REVISION,'
    assert_match(/:hardware,\s*\{\}/m, body)
    assert_includes body, 'opencutlist_hardware_material'
    assert_includes body, "'Kitchen Crafter Hardware - 600 mm Built-In Bar Fridge'"
    assert_includes body, 'instance.definition, layout[:installed_height]'
    assert_includes fixed, 'UNDER_COUNTER_FRIDGE_FRONT'
    refute_includes body, 'detail_quality'
  end

  def test_bar_fridge_realism_stays_inside_the_purchased_product
    %w[
      build_under_counter_fridge_chassis
      build_under_counter_fridge_interior
      build_under_counter_fridge_wire_shelf
      build_under_counter_fridge_fan
      build_under_counter_fridge_compressor_base
      build_under_counter_fridge_display
      build_under_counter_fridge_door
    ].each do |method|
      body = method_source(@builder, method)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method} must stay decorative inside the one purchased bar fridge"
      )
    end
  end

  def test_bar_fridge_replaces_the_floor_bay_without_a_cabinet_shell
    normalize = method_source(@builder, 'normalize_fixed_product_spec')
    populate = method_source(@builder, 'populate')
    placement = method_source(@builder, 'build_under_counter_fridge_module')

    assert_includes normalize, 'UNDER_COUNTER_FRIDGE_HOST_WIDTH'
    assert_includes normalize, 'UNDER_COUNTER_FRIDGE_OPENING_HEIGHT'
    assert_includes populate, 'build_under_counter_fridge_module('
    assert_includes placement, 'build_under_counter_fridge_product('
    refute_match(
      /\b(?:add_panel|add_shaped_part|add_hardware_part|build_carcass)\s*\(/,
      placement
    )
  end

  def test_live_acceptance_aggregates_two_empty_bar_fridges
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_bar_fridges')
    geometry = method_source(@acceptance, 'validate_bar_fridge_geometry!')
    intake = method_source(
      @acceptance, 'validate_bar_fridge_intake_geometry!'
    )
    shared_grille = method_source(
      @acceptance, 'validate_open_refrigeration_grille_geometry!'
    )
    validate = method_source(@acceptance, 'validate_bar_fridge_bom')
    inspect = method_source(@acceptance, 'inspect_cutlist')

    assert_includes run, 'build_test_bar_fridges(model)'
    assert_includes build, 'UNDER_COUNTER_FRIDGE_FRONT'
    assert_includes build, "quality: 'draft'"
    assert_includes build, "quality: 'ultra'"
    assert_includes build, 'purchased_definitions.first.equal?'
    assert_includes build, 'manufacturing_leaf_paths(definition)'
    assert_includes geometry, 'UNDER_COUNTER_FRIDGE_OVERALL_DEPTH'
    assert_includes geometry, "'presentation_contents' => 'empty'"
    assert_includes geometry, 'BAR_FRIDGE_INTERNAL_NAMES.reject'
    assert_includes geometry, 'validate_bar_fridge_intake_geometry!'
    assert_includes intake, "'Open Front Compressor Intake Grille'"
    assert_includes intake, 'under_counter_fridge_front_grille_layout'
    assert_includes intake, 'validate_open_refrigeration_grille_geometry!'
    assert_includes intake, "'front_intake_geometry_revision'"
    assert_includes intake, "'front_intake_gross_free_area_cm2'"
    assert_includes intake,
                    "'front_intake_control_obstruction_area_cm2'"
    assert_includes intake, "'front_intake_free_area_cm2'"
    assert_includes intake, 'gross - obstruction - net'
    assert_includes shared_grille,
                    "optional << 'Countersunk Mounting Heads' if layout[:fasteners]"
    assert_includes shared_grille,
                    "optional << 'Rear Spring Retaining Clips' if layout[:clips]"
    assert_includes validate, "family_rows.first['count'] == 2"
    assert_includes validate, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'bar_fridge_internal_rows'
    assert_includes inspect, 'bar_fridge_bom_rows'
  end

  def test_waste_sorter_is_one_reusable_purchased_hardware_component
    body = method_source(@builder, 'build_waste_sorting_product')

    assert_equal 1, body.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes body, 'WASTE_SORTING_40L_HARDWARE_NAME'
    assert_includes body, 'UNDER_SINK_WASTE_SORTING_20L_HARDWARE_NAME'
    assert_includes body, ':waste_sorting_system'
    assert_match(/:hardware,\s*\{\}/m, body)
    assert_includes body, 'opencutlist_hardware_material'
    assert_includes body,
                    "'Kitchen Crafter Hardware - Pull-Out Waste Sorting 40 L'"
    assert_includes body,
                    "'Kitchen Crafter Hardware - Under-Sink Waste Sorting 20 L'"
    assert_includes body, 'stamp_waste_sorting_product(instance.definition'
    refute_includes body, 'detail_quality'
  end

  def test_waste_sorter_internal_details_stay_decorative
    %w[
      build_waste_sorting_product_geometry
      build_waste_sorting_bin
      add_tapered_waste_bin_body
    ].each do |method|
      body = method_source(@builder, method)
      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method} must stay inside the one purchased waste-system item"
      )
    end
  end

  def test_waste_sorting_hosts_manufacture_their_furniture_fronts
    false_front = method_source(@builder, 'add_waste_sorting_false_front')
    pullout = method_source(@builder, 'add_waste_sorting_drawer')

    assert_includes false_front, 'add_shaped_part('
    assert_includes false_front, "'Under-Sink False Front'"
    assert_includes false_front, 'front_signature(style, :top'
    assert_includes false_front,
                    'add_front(front_ents, 0.0, fw, 0.0, height, :top, style)'
    refute_includes false_front,
                    'add_front(front_ents, 0.0, fw, 0.0, height, :bottom, style)'
    assert_includes pullout, 'add_shaped_part('
    assert_includes pullout, "'Front'"
    assert_includes pullout, 'build_waste_sorting_product('
  end

  def test_live_acceptance_aggregates_both_waste_sorting_families
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_waste_sorting_modules')
    geometry = method_source(@acceptance,
                             'validate_waste_sorting_geometry!')
    validate = method_source(@acceptance, 'validate_waste_sorting_bom')
    inspect = method_source(@acceptance, 'inspect_cutlist')

    assert_includes run, 'build_test_waste_sorting_modules(model)'
    assert_includes build, 'PULLOUT_WASTE_SORTING_600_FRONT'
    assert_includes build, 'UNDER_SINK_WASTE_SORTING_600_FRONT'
    assert_includes build, "quality: 'draft'"
    assert_includes build, "quality: 'ultra'"
    assert_includes build, 'definitions.first.equal?(definitions.last)'
    assert_includes build, "'Under-Sink Waste Pull-Out'"
    assert_includes build, "'Waste Sorting Pull-Out'"
    assert_includes build, 'named_descendant(definition, moving_pullout)'
    assert_includes geometry, 'waste_sorting_product_attributes(front)'
    assert_includes geometry, "attrs['overall_height_mm']"
    assert_includes validate, "family_rows.first['count'] == 2"
    assert_includes validate, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'waste_sorting_internal_rows'
    assert_includes inspect, 'waste_sorting_bom_rows'
  end

  def test_full_height_pullout_pantry_has_one_purchased_hardware_boundary
    host = method_source(@builder, 'build_pantry_pullout_tall')
    product = method_source(@builder, 'build_pantry_pullout_product')
    visuals = method_source(
      @builder, 'build_pantry_pullout_product_geometry'
    )

    assert_includes host, 'add_shaped_part('
    assert_includes host, 'build_pantry_pullout_product('
    assert_equal 1, product.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes product, 'PANTRY_PULLOUT_HARDWARE_NAME'
    assert_includes product, ':pantry_pullout_system'
    assert_includes product, ':hardware, {}'
    assert_includes product, 'opencutlist_hardware_material'
    assert_includes product,
                    "'Kitchen Crafter Hardware - Full-Height Pull-Out Pantry'"
    refute_match(
      /\b(?:add_panel|add_shaped_part|add_hardware_part|componentize_group_part)\s*\(/,
      visuals,
      'carrier, runner and basket visuals must stay inside one purchased item'
    )
  end

  def test_live_acceptance_aggregates_pullout_pantry_systems
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_pantry_pullouts')
    validate = method_source(@acceptance, 'validate_pantry_pullout_bom')
    inspect = method_source(@acceptance, 'inspect_cutlist')

    assert_includes run, 'build_test_pantry_pullouts(model)'
    assert_includes build, 'PANTRY_PULLOUT_FRONT'
    assert_includes build, "style: 'scandi'"
    assert_includes build, "style: 'shaker'"
    assert_includes build, 'purchased_definitions.first.equal?'
    assert_includes build, 'PANTRY_PULLOUT_INTERNAL_NAMES.reject'
    assert_includes validate, "family_rows.first['count'] == 2"
    assert_includes validate, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'pantry_pullout_internal_rows'
    assert_includes inspect, 'pantry_pullout_bom_rows'
  end

  def test_integrated_hood_is_one_failure_safe_hardware_component
    accessory = method_source(@builder, 'build_integrated_hood_accessory')
    host = method_source(@builder, 'build_integrated_hood_host_hardware')

    assert_equal 1, accessory.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes accessory, 'INTEGRATED_HOOD_HARDWARE_NAME'
    assert_includes accessory, ':hardware, {}'
    assert_includes accessory, "'Folded Central Housing Shell'"
    assert_includes accessory, "'Folded Top with Ø150 Air Opening'"
    assert_includes accessory, "'Hinge-Clear Side Mounting Channels'"
    assert_includes accessory, "'Open Duct Throat Shadow'"
    refute_match(/shadow\s*=\s*cyl\(/, accessory,
                 'the dark throat must remain an open tube, not a blocking disc')
    assert_includes accessory, 'direction = index.zero? ? -10.0 : 10.0'
    assert_includes accessory, '[side_x + direction, channel_y + 24.0, flange_t + zz]'
    assert_match(/unless instance\.is_a\?\(Sketchup::ComponentInstance\).*?raise/m,
                 accessory)
    assert_match(/rescue StandardError.*?\n\s+raise\s*\n/m, accessory)
    assert_match(/unless instance\.is_a\?\(Sketchup::ComponentInstance\).*?raise/m,
                 host)
  end

  def test_live_acceptance_checks_hood_fold_clearance_and_full_service_path
    build = method_source(@acceptance, 'build_test_integrated_hood_hoods')
    geometry = method_source(@acceptance, 'validate_integrated_hood_geometry!')
    host = method_source(@acceptance, 'validate_integrated_hood_host_carcass!')

    assert_includes build,
                    'validate_integrated_hood_host_carcass!(builder, definition, purchased'
    assert_includes geometry, "'Folded Central Housing Shell'"
    assert_includes geometry, "'Folded Top with Ø150 Air Opening'"
    assert_includes geometry, "'Hinge-Clear Side Mounting Channels'"
    assert_includes geometry, "'Open Duct Throat Shadow'"
    assert_includes geometry, 'INTEGRATED_HOOD_HINGE_RELIEF_DEPTH'
    assert_includes geometry, 'top_solids.length != 4'
    assert_includes geometry, 'solid.bounds.contains?(outlet_centre)'
    assert_includes host, "expected exactly 600 mm"
    assert_includes host, 'hood_service_opening_#{key}_mm'
    assert_includes host, 'hood_outlet_diameter_mm'
    assert_includes host, 'does not contain outlet'
    assert_includes host, 'validate_opening.call(top'
    assert_includes host, 'validate_opening.call(shelf'
  end

  def test_live_acceptance_aggregates_two_fridges
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_fridges')
    geometry = method_source(@acceptance, 'validate_fridge_geometry!')
    intake = method_source(
      @acceptance, 'validate_freestanding_refrigeration_grille_geometry!'
    )
    validate = method_source(@acceptance, 'validate_fridge_bom')
    inspect = method_source(@acceptance, 'inspect_cutlist')

    assert_includes run, 'build_test_fridges(model)'
    assert_includes build, 'FREESTANDING_FRIDGE_836_FRONT'
    assert_includes build, "'width' => builder::FREESTANDING_FRIDGE_836_WIDTH"
    assert_includes build, "'depth' => builder::FREESTANDING_FRIDGE_836_DEPTH"
    assert_includes build, "quality: 'draft'"
    assert_includes build, "quality: 'ultra'"
    assert_includes build, 'validate_fridge_geometry!'
    assert_includes build, 'purchased_definitions.first.equal?'
    assert_includes geometry,
                    '[bounds.width, bounds.height, bounds.depth]'
    assert_includes geometry,
                    'builder::FREESTANDING_FRIDGE_836_WIDTH'
    assert_includes geometry,
                    'builder::FREESTANDING_FRIDGE_836_DEPTH'
    assert_includes geometry,
                    'builder::FREESTANDING_FRIDGE_836_HEIGHT'
    assert_includes geometry,
                    'validate_freestanding_refrigeration_grille_geometry!'
    assert_includes intake, 'freestanding_refrigeration_grille_layout'
    assert_includes intake, "'Base Grille and Levelling Feet'"
    assert_includes intake, 'expected_net_free_area = 71.39'
    assert_includes intake, 'gross_free_area - unique_clip_obstruction'
    assert_includes intake, "'bottom_intake_geometry_revision'"
    assert_includes intake, "'bottom_intake_gross_free_area_cm2'"
    assert_includes intake,
                    "'bottom_intake_clip_obstruction_area_cm2'"
    assert_includes intake, "'bottom_intake_free_area_cm2'"
    assert_includes intake, "['nested Base group', base]"
    assert_includes intake, "['purchased product', purchased]"
    assert_includes intake, 'owner.get_attribute(builder::ADICT, key)'
    assert_includes validate, 'family_rows.first'
    assert_includes validate, "family_rows.first['count'] == 2"
    assert_includes validate, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'fridge_internal_rows'
  end

  def test_live_acceptance_aggregates_two_neutral_top_freezer_products
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_top_freezer_700')
    geometry = method_source(
      @acceptance, 'validate_top_freezer_700_geometry!'
    )
    intake = method_source(
      @acceptance, 'validate_top_freezer_700_intake_geometry!'
    )
    validate = method_source(@acceptance, 'validate_top_freezer_bom')
    inspect = method_source(@acceptance, 'inspect_cutlist')
    internal_names = @acceptance[
      /TOP_FREEZER_INTERNAL_NAMES\s*=\s*\[(.*?)\]\s*\.freeze/m, 1
    ]

    assert_includes run, 'build_test_top_freezer_700(model)'
    assert_includes build, 'FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT'
    assert_includes build, "quality: 'draft'"
    assert_includes build, "quality: 'ultra'"
    assert_includes build, 'validate_top_freezer_700_geometry!'
    assert_includes build, 'purchased_definitions.first.equal?'
    assert_includes geometry, "'manufacturer' => 'Generic'"
    assert_includes geometry, "'capacity_l' => 460"
    assert_includes geometry, "'controls' => 'External temperature display'"
    assert_includes geometry,
                    "'Top-freezer configuration; external temperature display'"
    assert_includes geometry, 'present_forbidden_keys'
    assert_includes geometry, 'unsupported_identity'
    assert_includes geometry, 'automatic ice maker'
    assert_includes geometry, 'inverter compressor'
    assert_includes geometry, 'TOP_FREEZER_INTERNAL_NAMES.reject'
    assert_includes geometry, "'External Water Dispenser'"
    assert_includes geometry, 'validate_top_freezer_700_intake_geometry!'
    assert_includes intake, 'top_freezer_700_refrigeration_grille_layout'
    assert_includes intake, "'Bottom Air Intake Grille'"
    assert_includes intake, 'validate_open_refrigeration_grille_geometry!'
    assert_includes intake, "'bottom_intake_geometry_revision'"
    assert_includes intake, "'bottom_intake_free_area_cm2'"
    assert_includes intake, 'layout[:free_area_cm2].to_f > 0.0'
    assert_includes intake, 'assert_refrigeration_gap!'
    refute_nil internal_names
    refute_includes internal_names, 'External Water Dispenser'
    assert_includes validate, "family_rows.first['count'] == 2"
    assert_includes validate, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'top_freezer_internal_rows'
    assert_includes inspect, 'top_freezer_bom_rows'
    refute_match(/\bLG_FRIDGE(?:_BOM|_INTERNAL)?\b/, @acceptance)
    refute_includes @acceptance, 'lg_fridge_rows'
  end

  def test_live_acceptance_aggregates_two_freestanding_cookers
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_freestanding_cookers')
    geometry = method_source(
      @acceptance, 'validate_freestanding_cooker_geometry!'
    )
    exact_name = method_source(@acceptance, 'exact_named_descendant')
    validate = method_source(
      @acceptance, 'validate_freestanding_cooker_bom'
    )
    inspect = method_source(@acceptance, 'inspect_cutlist')

    assert_includes run, 'build_test_freestanding_cookers(model)'
    assert_includes build, 'FREESTANDING_COOKER_600_FRONT'
    assert_includes build, "quality: 'draft'"
    assert_includes build, "quality: 'ultra'"
    assert_includes build, 'open: 0'
    assert_includes build, 'validate_freestanding_cooker_geometry!'
    assert_includes build, 'purchased_definitions.first.equal?'
    assert_includes geometry, 'FREESTANDING_COOKER_600_HANDLE_PROJECTION'
    assert_includes geometry, 'FREESTANDING_COOKER_600_RENDERED_HEIGHT'
    assert_includes geometry, "'burner_outputs_kw'"
    assert_includes geometry, "'Front Left Triple-Ring Burner' => 6.0"
    assert_includes geometry, 'exact_named_descendant('
    assert_includes geometry, "'Four Front Gas Control Knobs'"
    assert_includes exact_name, 'entity.name.to_s == name.to_s'
    assert_includes geometry, 'knob_count == 4'
    assert_includes geometry, 'rack_count == 5'
    assert_includes geometry, 'glass_count == 3'
    assert_includes geometry, 'COOKER_INTERNAL_NAMES.reject'
    assert_includes validate, "family_rows.first['count'] == 2"
    assert_includes validate, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'cooker_internal_rows'
    assert_includes inspect, 'cooker_bom_rows'
  end

  def test_live_acceptance_aggregates_two_exterior_wall_hoods
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_wall_mounted_hoods')
    geometry = method_source(
      @acceptance, 'validate_wall_mounted_hood_geometry!'
    )
    validate = method_source(
      @acceptance, 'validate_wall_mounted_hood_bom'
    )
    inspect = method_source(@acceptance, 'inspect_cutlist')
    internal_names = @acceptance[
      /WALL_MOUNTED_HOOD_INTERNAL_NAMES\s*=\s*\[(.*?)\]\s*\.freeze/m,
      1
    ]

    assert_includes run, 'build_test_wall_mounted_hoods(model)'
    assert_includes build, 'WALL_MOUNTED_HOOD_598_FRONT'
    assert_includes build, "quality: 'draft'"
    assert_includes build, "quality: 'ultra'"
    assert_includes build, 'validate_wall_mounted_hood_geometry!'
    assert_includes build, 'purchased_definitions.first.equal?'
    assert_includes build, '(offset - 1.0).abs'
    assert_includes geometry, 'WALL_MOUNTED_HOOD_598_WIDTH'
    assert_includes geometry, 'WALL_MOUNTED_HOOD_598_DEPTH'
    assert_includes geometry, 'WALL_MOUNTED_HOOD_598_MIN_EXHAUST_HEIGHT'
    assert_includes geometry, "'wall_hood_min_clearance_gas_hob_mm' => 650"
    assert_includes geometry, 'WALL_MOUNTED_HOOD_INTERNAL_NAMES.reject'
    assert_includes geometry, "'1090 mm Power Cord and Moulded Plug'"
    assert_includes geometry, 'unexpectedly models its service flex'
    refute_nil internal_names
    refute_includes internal_names, '1090 mm Power Cord and Moulded Plug'
    assert_includes validate, "family_rows.first['count'] == 2"
    assert_includes validate, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'wall_mounted_hood_internal_rows'
    assert_includes inspect, 'wall_mounted_hood_bom_rows'
  end

  def test_live_acceptance_aggregates_standalone_and_hosted_combi_microwaves
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_combi_microwaves')
    geometry = method_source(@acceptance, 'validate_combi_microwave_geometry!')
    hosted = method_source(@acceptance, 'validate_hosted_combi_microwave!')
    validate = method_source(@acceptance, 'validate_combi_microwave_bom')
    inspect = method_source(@acceptance, 'inspect_cutlist')

    assert_includes run, 'build_test_combi_microwaves(model)'
    assert_includes build, 'COMBI_MICROWAVE_595_FRONT'
    assert_includes build, "quality: 'draft'"
    assert_includes build, "quality: 'ultra'"
    assert_includes build, "appliance_model: 'built_in_combi_microwave_595'"
    assert_includes build, 'front: :oven_housing'
    assert_includes build, "direct_named_child(host_definition, 'Appliances')"
    assert_includes build, 'validate_combi_microwave_geometry!'
    assert_includes build, 'validate_hosted_combi_microwave!'
    assert_includes build, 'definition.equal?(purchased_definitions.first)'
    assert_includes geometry, 'COMBI_MICROWAVE_595_HANDLE_PROJECTION'
    assert_includes geometry, 'COMBI_MICROWAVE_595_CLOSED_DEPTH_WITH_HANDLE'
    assert_includes geometry, 'COMBI_MICROWAVE_595_INTERNAL_NAMES.reject'
    assert_includes geometry, "'modeled_door_glass_layers' => 3"
    assert_includes geometry, "'product_type' => 'built_in_combi_microwave_oven'"
    assert_includes geometry, 'COMBI_MICROWAVE_595_LEGACY_ATTRIBUTE_KEYS'
    assert_includes hosted, "direct_named_child(carcass, 'Back')"
    assert_includes hosted, "direct_named_child(frame, 'Built-In Combi Microwave Open-Rear Support Rail')"
    assert_includes hosted, "'rear_clearance_mm'"
    assert_includes hosted, "'installation_depth_min_mm'"
    assert_includes hosted, 'COMBI_MICROWAVE_595_NICHE_DEPTH_MIN'
    assert_includes hosted, "'ventilation_free_area_cm2'"
    assert_includes hosted, 'axis_scales.all?'
    assert_includes validate, "family_rows.first['count'] == 3"
    assert_includes validate, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'combi_microwave_internal_rows'
    assert_includes inspect, 'combi_microwave_bom_rows'
  end

  # System-hole guides are annotations, not manufactured solids. They may remain
  # in an organizational group, but that group must contain edges only.
  def test_system_hole_group_contains_no_face_bearing_solids
    body = method_source(@builder, 'build_system_holes')

    assert_includes body, '.add_circle'
    refute_match(/cyl\(\s*holes\.entities\b/m, body)
    refute_match(/add_(?:box|microbeveled_box)\(\s*holes\.entities\b/m, body)
  end

  def test_moisture_liner_uses_panel_components_inside_its_container
    body = method_source(@builder, 'build_moisture_liner')

    assert_includes body, 'add_panel'
    refute_match(/add_box\(\s*liner\.entities\b/m, body)
  end

  def test_edge_banding_is_an_ocl_edge_material_on_the_panel_face
    edge = method_source(@builder, 'apply_edge_band_to_definition')
    faces = method_source(@builder, 'edge_band_faces')
    material = method_source(@builder, 'opencutlist_edge_material')
    panel_factory = method_source(@builder, 'part_definition')

    assert_includes edge, 'edge_band_faces'
    assert_includes edge, 'faces.each'
    assert_includes faces, 'position * direction'
    assert_includes faces, 'tolerance'
    assert_includes material, 'OCL_TYPE_EDGE'
    assert_includes material, "'edge_band_material'"
    assert_includes material, "'thickness'"
    assert_includes material, "'edge_decremented'"
    assert_includes panel_factory, 'edge_band && edge_band.to_s'
    assert_includes panel_factory, 'apply_edge_band_to_definition'
  end

  def test_standalone_accessory_panels_mark_their_exposed_front_edge
    populate = method_source(@builder, 'populate')

    # The open shelf lies flat: its -Y plane really is a narrow edge.
    assert_match(
      /add_panel\(shelf_g\.entities, 'Open Shelf'.*?:front\)/m,
      populate
    )
  end

  # Filler, plinth panel and a filler's kick board stand face-on (thin along
  # Y), so their -Y plane is the visible finished face. Banding it painted the
  # whole face in the Edge material, which finish passes skip, and the filler
  # stayed grey beside white doors.
  def test_face_on_accessory_boards_do_not_band_their_visible_face
    populate = method_source(@builder, 'populate')
    {
      'Filler Panel' => /add_panel\(\s*panel\.entities, 'Filler Panel'[^)]*\)/m,
      'Plinth Panel' => /add_panel\(base\.entities, 'Plinth Panel'[^)]*\)/m,
      'Plinth Front' => /add_panel\(\s*base\.entities, 'Plinth Front', 0, PLINTH_SET[^)]*\)/m
    }.each do |name, pattern|
      call = populate[pattern]
      refute_nil call, "#{name} add_panel call not found"
      refute_includes call, ':front', "#{name} must not edge-band its face"
    end
  end

  def test_live_acceptance_inspects_standalone_accessory_edge_faces
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_accessory_edge_bands')
    inspect = method_source(@acceptance, 'inspect_accessory_edge_bands')

    assert_includes run, 'accessory_edge_bands = build_test_accessory_edge_bands(model)'
    assert_includes run, 'inspect_accessory_edge_bands'
    assert_includes build, "'open_shelf'"
    assert_includes build, "'filler'"
    assert_includes build, "'plinth_panel'"
    assert_includes build, "'plinth_front'"
    assert_includes inspect, "'edge_band'"
    assert_includes inspect, 'OCL_TYPE_EDGE'
    assert_includes inspect, 'face.normal.y'
  end

  def test_edge_finish_scope_targets_face_materials_not_obsolete_groups
    scope = method_source(@main, 'paint_finish_scope')
    repaint = method_source(@builder, 'repaint_edge_bands')

    assert_match(/scope\s*==\s*['"]edge_bands['"]/, scope)
    assert_includes scope, 'Builder.repaint_edge_bands'
    assert_includes repaint, 'collect_edge_banded_parts'
    assert_includes repaint, 'release_shared_part'
    assert_includes repaint, 'target.definition = painted_definition'
    assert_includes repaint, 'apply_edge_band_to_definition'
  end

  def test_build_and_rebuild_type_effective_materials_for_opencutlist
    %w[build rebuild].each do |method_name|
      assert_includes method_source(@builder, method_name),
                      'tag_opencutlist_materials(defn)',
                      "#{method_name} must type materials after geometry and finishes are final"
    end

    tagger = method_source(@builder, 'tag_opencutlist_materials')
    assert_includes tagger, "'part_kind'"
    assert_includes tagger, 'OCL_INHERITED_MATERIAL_ATTRIBUTE'
    assert_match(/entity\.material\s*=\s*mat/, tagger)
    assert_includes tagger, 'OCL_TYPE_HARDWARE'
    assert_includes tagger, 'OCL_TYPE_SHEET_GOOD'
    assert_includes tagger, 'apply_opencutlist_type'
  end

  def test_island_containers_delegate_all_manufactured_geometry_to_builder_parts
    populate = method_source(@island_builder, 'populate')
    build_definition = method_source(@island_builder, 'build_definition')
    island_plinth = method_source(@builder, 'build_island_plinth')
    island_lamps = method_source(@builder, 'build_island_lamps')
    lamp_geometry = method_source(@builder, 'build_island_lamp_geometry')
    stamp_root = method_source(@island_builder, 'stamp_root')

    assert_operator populate.scan('build_definition').length, :>=, 2
    assert_includes build_definition, 'Builder.build'
    assert_includes populate, 'Builder.build_island_plinth'
    assert_includes populate, 'plinth: false'
    assert_includes populate, 'root.entities.add_instance'
    assert_includes populate, "'island_role', 'module'"
    assert_includes populate, "'island_role', 'worktop'"
    assert_includes populate, 'Builder.build_island_lamps'
    refute_includes populate, 'Builder.build_island_stools'
    refute_includes populate, '.add_face'
    refute_includes populate, '.add_group'
    refute_includes stamp_root, "'part'"
    assert_includes island_plinth, 'segments = island_plinth_segments(entries)'
    assert_includes island_plinth, 'segments.each_with_index'
    assert_includes island_plinth,
                    'build_base(target_entities, segment_width'
    assert_includes island_plinth, 'island_floor_opening_count'
    assert_includes island_plinth, "panel.name == 'Plinth Front'"
    assert_includes island_plinth, 'build_adjustable_feet'
    refute_includes island_plinth, '.add_face'
    refute_includes @builder, 'def build_island_stools'
    assert_includes island_lamps, 'componentize_group_part'
    assert_match(/:hardware,\s*\{\}/m, island_lamps)
    assert_includes island_lamps, 'opencutlist_hardware_material'
    assert_includes island_lamps, "'island_woven_pendant_lamp'"
    refute_includes island_lamps, 'add_hardware_part'
    assert_includes lamp_geometry, '.add_group'
    refute_includes lamp_geometry, 'componentize_group_part'
    refute_includes lamp_geometry, 'add_hardware_part'
    assert_includes stamp_root, "'island_lamps'"
    assert_includes stamp_root, "'island_lamp_count'"
    assert_includes stamp_root, "'island_lamp_room_height_mm'"

    stamp_at = populate.rindex('stamp_root')
    tag_at = populate.rindex('Builder.tag_opencutlist_materials(root)')
    refute_nil stamp_at
    refute_nil tag_at
    assert_operator tag_at, :>, stamp_at,
                    'island materials must be typed after its complete hierarchy exists'
  end

  def test_standalone_worktop_name_uses_its_finished_depth
    countertop = method_source(@builder, 'build_countertop')

    assert_includes countertop, 'named_depth = standalone ? d.to_f : yb - yf'
    assert_includes countertop, '[w, named_depth, ctop_t]'
    assert_includes countertop, "part_definition_name('Countertop', w, d, ctop_t)"
    assert_includes countertop, 'ct.definition.name = expected_name'
    assert_includes countertop, 'WORKTOP_SCRIBE_GEOMETRY_REVISION'
    assert_includes countertop, 'start_profile.reverse[0...-1]'
    assert_includes countertop, 'back_points'
    assert_includes countertop, ': start_profile)'
    assert_match(/:\s+end_profile\.reverse\)/, countertop)
  end

  def test_every_island_finish_workflow_retags_the_final_material_tree
    {
      'build_island' => 'defn',
      # The Island editor and the resizer's bay-width drag share one rebuild
      # helper, so the finish-then-tag order is guaranteed there for both.
      'rebuild_island_instance' => 'instance.definition'
    }.each do |method_name, target|
      body = method_source(@main, method_name)
      finish_at = body.rindex('apply_configured_finish_slots')
      tag_at = body.rindex("Builder.tag_opencutlist_materials(#{target})")

      refute_nil finish_at, "#{method_name} does not apply configured finishes"
      refute_nil tag_at, "#{method_name} does not retag final OCL materials"
      assert_operator tag_at, :>, finish_at,
                      "#{method_name} tags before its final finish materials exist"
    end

    %w[rebuild_with_finishes update_settings_selection].each do |method_name|
      body = method_source(@main, method_name)
      rebuild_at = body.index('IslandBuilder.rebuild')
      finish_at = body.rindex('apply_configured_finish_slots')
      tag_at = body.rindex('Builder.tag_opencutlist_materials')

      refute_nil rebuild_at, "#{method_name} does not rebuild managed islands"
      refute_nil finish_at, "#{method_name} does not apply configured finishes"
      refute_nil tag_at, "#{method_name} does not retag final OCL materials"
      assert_operator finish_at, :>, rebuild_at
      assert_operator tag_at, :>, finish_at
    end
  end

  def test_live_acceptance_builds_and_inspects_the_default_island
    loader = method_source(@acceptance, 'load_current_builder')
    build = method_source(@acceptance, 'build_test_island')
    structure = method_source(@acceptance, 'inspect_island_structure')
    export_contract = method_source(@acceptance, 'inspect_island_export_contract')
    waterfalls = method_source(@acceptance, 'inspect_island_waterfalls')
    inspect = method_source(@acceptance, 'inspect_cutlist')

    assert_includes loader, 'ISLAND_BUILDER_PATH'
    assert_includes loader, 'EXPORTER_PATH'
    assert_includes loader, 'KitchenCrafter::IslandBuilder'
    assert_includes loader, 'KitchenCrafter::Export'
    assert_includes build, 'island_builder.default_recipe'
    assert_includes build, "'KCS MCP OpenCutList Island'"
    assert_includes build, "recipe['waterfall'] = 'both'"
    assert_includes build, "base: 'plinth'"
    assert_includes structure, 'Expected four direct module containers'
    assert_includes structure, 'Expected one direct worktop container'
    assert_includes structure, 'Expected one shared Base container'
    assert_includes structure, 'exactly one Island Countertop leaf'
    assert_includes structure, 'exactly the three plinth boards'
    assert_includes export_contract, "record[:category].to_s == 'Island'"
    assert_includes export_contract, 'Export.ours?(instance)'
    assert_includes waterfalls, 'root did not persist a positive waterfall height'
    assert_includes waterfalls, "'island_waterfall_height_mm'"
    assert_includes waterfalls, 'one combined countertop part'
    assert_includes waterfalls, 'separate Island Waterfall parts'
    assert_includes waterfalls, 'manifold?'
    assert_includes inspect, 'island_worktop_rows'
    assert_includes inspect, 'island_front_rows'
    assert_includes inspect, 'island_drawer_front_rows'
    assert_includes inspect, 'island_plinth_rows'
    assert_includes inspect, 'exactly one continuous Countertop leaf part'
    assert_includes inspect, 'separate OpenCutList row'
    assert_includes inspect, 'one Front row with quantity 8'
    assert_includes inspect, 'one front plus two exposed end returns'
  end

  def test_live_acceptance_checks_the_oven_cooktop_fit
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_oven_cooktop')

    assert_includes run, 'build_test_oven_cooktop(model)'
    assert_includes build, "oven['cooktop_model']"
    assert_includes build, "'seamless_worktop' => true"
    assert_includes build, 'cooktop_oven_fit_drop'
    assert_includes build, "'Cooktop Clearance Front'"
    assert_includes build, 'named_descendant'
    assert_includes build, 'actual_cooktop_z'
  end

  def test_live_acceptance_checks_continuous_worktop_geometry_lifecycle_and_ocl_row
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_continuous_worktop')
    corner_build = method_source(
      @acceptance, 'build_test_continuous_corner_worktop'
    )
    inspect = method_source(@acceptance, 'inspect_continuous_worktop')
    corner_inspect = method_source(
      @acceptance, 'inspect_continuous_corner_worktop'
    )
    apertures = method_source(
      @acceptance, 'continuous_worktop_cutouts_open?'
    )

    assert_match(/worktop_planner\s+layout_builder/, @acceptance,
                 'the pure planner must load before its LayoutBuilder consumer')
    assert_includes run, 'build_test_continuous_worktop(model)'
    assert_includes run, 'build_test_continuous_corner_worktop(model)'
    assert_includes run, 'inspect_continuous_corner_worktop'
    assert_includes run, 'continuous_cutlist'
    assert_operator run.scan('CutlistGenerateWorker.new').length, :>=, 2
    assert_includes run, 'error.backtrace.first(20)'
    assert_includes build, "'seamless_worktop' => false"
    assert_includes build, "updated_recipe['build_settings']['seamless_worktop'] = true"
    assert_includes build, "'generic_hob_600'"
    assert_includes build, "['base', 'storage', 600.0]"
    assert_includes build, 'fixture_shape.first(4) == expected_prefix'
    assert_includes build, 'rebuild_in_place'
    assert_includes build, 'initial_definition.instances.to_a.empty?'
    assert_includes build, 'model.definitions.respond_to?(:remove)'
    assert_includes build, 'model.definitions.to_a.include?(initial_definition)'
    assert_includes corner_build, "'seamless_worktop' => true"
    assert_includes corner_build, "countertop_profile: 'bullnose'"
    assert_includes corner_build, 'room_facing_normal_status'
    assert_includes corner_build, "join['levels'].delete('wall')"
    assert_includes inspect, 'manufacturing_leaf_paths'
    assert_includes inspect, "'part_family'"
    assert_includes inspect, "== 'Countertop'"
    assert_includes inspect, "sink_module.definition.get_attribute(builder::ADICT, 'countertop')"
    assert_includes inspect, 'continuous_worktop_cutouts_open?'
    assert_includes inspect, 'WorktopPlanner.plan'
    assert_includes inspect, 'worktop_cutout_profiles'
    assert_includes inspect, 'profiles.length == 3'
    assert_includes inspect, "leaf_rows.first['material_type'] == SHEET_GOOD"
    assert_includes inspect, "leaf_rows.first['count'] == 1"
    assert_includes apertures, 'vertical_face_hits_mm'
    assert_includes apertures, 'hits.empty?'
    assert_includes apertures, 'has_bottom && has_top'
    assert_includes corner_inspect, 'corner_worktop_bridge_width'
    assert_includes corner_inspect, 'edge.hidden?'
    assert_includes corner_inspect, 'leaf.manifold?'
    assert_includes corner_inspect, "'continuous_corner_countertop_manifold' => leaf.manifold?"
    assert_includes corner_inspect, 'expected_scribe'
  end

  def test_live_acceptance_checks_gas_hob_geometry_hosts_and_bom_rows
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_gas_hobs')
    geometry = method_source(@acceptance, 'validate_gas_hob_geometry!')
    highlights = method_source(
      @acceptance, 'validate_gas_hob_edge_highlights!'
    )
    hosts = method_source(@acceptance, 'build_test_gas_hob_hosts')
    bom = method_source(@acceptance, 'validate_gas_hob_bom')
    inspect = method_source(@acceptance, 'inspect_cutlist')

    assert_includes run, 'build_test_gas_hobs(model)'
    assert_includes run, 'build_test_gas_hob_hosts(model)'
    assert_includes build, 'builder::GAS_HOB_600_FRONT'
    assert_includes build, 'builder::GAS_HOB_780_FRONT'
    assert_includes build, "'draft'"
    assert_includes build, "'ultra'"
    assert_includes build, 'purchased_definitions.first.equal?'
    assert_includes geometry, 'product[:rendered_height]'
    assert_includes geometry, "'Ceramic Spark Igniter'"
    assert_includes geometry, "'Thermocouple Flame-Safety Probe'"
    assert_includes geometry, "'Independent Cast-Iron Pan Support'"
    assert_includes geometry, 'validate_gas_hob_edge_highlights!'
    assert_includes geometry, 'manufacturing_leaf_count'
    assert_includes highlights, "'Four Bevelled Glass Edge Highlights'"
    assert_includes highlights, 'components.length == 4'
    assert_includes highlights, 'remaining.first.all_connected'
    assert_includes highlights, '(edge.faces & faces).length == 2'
    assert_includes highlights, 'closed && faces.length > 6'
    assert_includes highlights, 'builder.cooktop_surface_height(product)'
    assert_includes highlights, 'front, left, rear, and right'
    assert_includes hosts, "model: 'generic_gas_hob_600', host_width: 600.0"
    assert_includes hosts, "model: 'generic_gas_hob_780', host_width: 800.0"
    assert_includes hosts, "host_kind: 'oven'"
    assert_includes hosts, "host_kind: 'storage'"
    assert_includes hosts, "host['front'] = 'door'"
    assert_includes hosts, "data[:host_kind] == 'oven'"
    assert_includes hosts, 'elsif clearance_front'
    assert_includes hosts, 'recipe_builder::ADICT_ROLE'
    refute_includes hosts, "get_attribute(builder::ADICT, 'role')"
    assert_includes hosts, 'cooktop_mounting_plane_height(product)'
    assert_includes hosts, 'builder::COOKTOP_INSTALL_CLEARANCE'
    assert_includes hosts, 'cooktop_oven_fit_drop(product)'
    assert_includes bom, "family_rows.first['count'] == 2"
    assert_includes bom, "family_rows.first['material_type'] == HARDWARE"
    assert_includes inspect, 'gas_hob_internal_rows'
    assert_includes inspect, 'gas_hob_600_quantity'
    assert_includes inspect, 'gas_hob_780_quantity'
  end

  def test_live_acceptance_exercises_varied_quartz_sink_hosts_and_bom_rows
    run = method_source(@acceptance, 'run')
    build = method_source(@acceptance, 'build_test_quartz_sink_cabinets')
    inspect = method_source(@acceptance, 'inspect_cutlist')
    validate = method_source(@acceptance, 'validate_quartz_bom_family')

    assert_includes run, 'build_test_quartz_sink_cabinets(model)'
    assert_equal %w[800 1000], build.scan(/\bwidth:\s*(\d+)/).flatten
    assert_equal %w[880 920], build.scan(/\bheight:\s*(\d+)/).flatten
    assert_equal %w[600 650], build.scan(/\bdepth:\s*(\d+)/).flatten
    assert_includes build, "joinery: 'confirmat'"
    assert_includes build, "joinery: 'dowel'"
    assert_includes build, 'builder::QUARTZ_DOUBLE_SINK_MODEL'
    assert_includes build, 'sink_waste: true'
    assert_includes build, 'sink_clips: true'
    assert_includes inspect, 'QUARTZ_BOM_FAMILIES.each'
    assert_includes inspect, 'fitted_sink_worktop_rows'
    assert_includes inspect, 'fitted_sink_worktop_rows.length == 2'
    assert_includes inspect, 'fitted_sink_worktop_quantity'
    assert_includes @acceptance, "'1000x660x20'"
    assert_includes inspect, 'quartz_internal_rows'
    assert_includes inspect, "row['material_type'] == SHEET_GOOD"
    assert_includes validate, "family_rows.first['count'] == 2"
    assert_includes validate, "family_rows.first['material_type'] == HARDWARE"
    assert_includes validate, "start_with?(expected_material)"
  end

  def test_quartz_double_sink_has_exactly_three_ocl_bom_families
    sink = method_source(@builder, 'build_quartz_double_sink')
    faucet = method_source(@builder, 'add_sink_faucet_part')
    pattern =
      /componentize_group_part\s*\(\s*ents,\s*\w+,\s*['"]([^'"]+)['"]/m
    families = sink.scan(pattern).flatten + faucet.scan(pattern).flatten

    assert_equal ['Double Bowl Plumbing', 'Faucet', 'Sink'], families.sort
    assert_equal 2, sink.scan(/\bcomponentize_group_part\s*\(/).length
    assert_equal 1, faucet.scan(/\bcomponentize_group_part\s*\(/).length
    assert_includes sink, 'add_sink_faucet_part'
    assert_includes sink, 'add_overflow_cover'
    assert_includes sink, 'add_quartz_double_mounting_clips'
    assert_match(/QUARTZ_DOUBLE_CLIP_COUNT\s*=\s*9\b/, @builder)
    refute_match(/\badd_sink_faucet\s*\(/, sink)

    sink_part_at = sink.index("ents, g, 'Sink'")
    overflow_at = sink.index('add_overflow_cover')
    clips_at = sink.index('add_quartz_double_mounting_clips')
    waste_guard_at = sink.index('if construction_opts[:sink_waste]')
    plumbing_part_at = sink.index("ents, waste, 'Double Bowl Plumbing'")
    [
      sink_part_at, overflow_at, clips_at, waste_guard_at, plumbing_part_at
    ].each { |position| refute_nil position }
    assert_operator sink_part_at, :>, overflow_at
    assert_operator sink_part_at, :>, clips_at
    assert_operator plumbing_part_at, :>, waste_guard_at
  end

  def test_quartz_double_bom_cache_keys_exclude_host_position
    sink = method_source(@builder, 'build_quartz_double_sink')
    faucet = method_source(@builder, 'add_sink_faucet_part')

    assert_match(
      /\[:quartz_double_760,\s*QUARTZ_DOUBLE_GEOMETRY_REVISION,.*?\]\s*,\s*:hardware/m,
      sink
    )
    assert_includes sink, 'QUARTZ_DOUBLE_OUTER_CORNER_RADIUS'
    assert_includes sink, 'QUARTZ_DOUBLE_SEAM_CORNER_RUN'
    assert_match(/\[:quartz_double_760_plumbing\]\s*,\s*:hardware/m, sink)
    assert_match(/\[:single_lever_kitchen_faucet\]\s*,\s*:hardware/m, faucet)
    assert_match(
      /\{\s*detail_quality:\s*detail_quality,\s*
        sink_clips:\s*construction_opts\[:sink_clips\]\s*\?\s*
        true\s*:\s*false,\s*
        clip_worktop_t:\s*construction_opts\[:sink_clips\]\s*\?\s*
        worktop_t\.round\(2\)\s*:\s*nil\s*\}/mx,
      sink
    )
    assert_operator(
      sink.scan(/\{\s*detail_quality:\s*detail_quality\s*\}/m).length,
      :>=, 1
    )
    assert_match(/\{\s*detail_quality:\s*detail_quality\s*\}/m, faucet)
    assert_includes sink, 'sink_top_z = 0.0'
    assert_includes faucet, 'add_sink_faucet(model, ents, 0.0, 0.0, 0.0)'

    sink_part_at = sink.index("ents, g, 'Sink'")
    sink_move_at = sink.index('g.transform!(sink_transform)')
    plumbing_part_at = sink.index("ents, waste, 'Double Bowl Plumbing'")
    plumbing_move_at = sink.index('waste.transform!(sink_transform)')
    faucet_part_at = faucet.index("ents, faucet, 'Faucet'")
    faucet_move_at = faucet.index('faucet.transform!')
    [
      sink_part_at, sink_move_at, plumbing_part_at, plumbing_move_at,
      faucet_part_at, faucet_move_at
    ].each { |position| refute_nil position }
    assert_operator sink_move_at, :>, sink_part_at
    assert_operator plumbing_move_at, :>, plumbing_part_at
    assert_operator faucet_move_at, :>, faucet_part_at
  end

  def test_quartz_bom_materials_are_owned_and_collision_safe
    sink = method_source(@builder, 'build_quartz_double_sink')
    faucet = method_source(@builder, 'add_sink_faucet')
    plumbing = method_source(@builder, 'add_quartz_double_waste_manifold')
    material = method_source(@builder, 'opencutlist_hardware_material')

    {
      sink => 'quartz_double_760_sink',
      faucet => 'sink_faucet',
      plumbing => 'quartz_double_760_plumbing'
    }.each do |body, owner|
      assert_includes body, 'opencutlist_hardware_material'
      assert_includes body, "'#{owner}'"
    end

    assert_includes material, "'hardware_material_owner'"
    assert_includes material, 'stored_owner.to_s == owner'
    assert_includes material, 'stored_type.to_i == OCL_TYPE_HARDWARE'
    assert_includes material, 'name = "#{base_name} #{suffix}"'
    assert_includes material,
                    'apply_opencutlist_type(mat, OCL_TYPE_HARDWARE)'
  end

  def test_every_purchased_fixture_boundary_owns_its_hardware_material
    expected = {
      'build_sink' => ['glazed_ceramic_apron_sink'],
      'build_sink_accessory' => [
        'sink_accessory_belfast', 'sink_accessory_quartz_white',
        'sink_accessory_composite', 'sink_accessory_stainless'
      ],
      'build_island_lamps' => ['island_woven_pendant_lamp'],
      'build_corner' => ['corner_cabinet_carousel'],
      'build_blind_corner_mechanism' => [
        'blind_corner_pullout_mechanism'
      ],
      'add_wire_basket' => ['wire_basket'],
      'appliance_face' => ['built_in_appliance']
    }

    expected.each do |method_name, owner_keys|
      body = method_source(@builder, method_name)
      assert_includes body, 'opencutlist_hardware_material'
      owner_keys.each do |owner_key|
        assert_includes body, "'#{owner_key}'",
                        "#{method_name} lost its collision-safe owner key"
      end
    end

    refute_includes @builder, 'def tag_island_stool_asset_materials'
  end

  def test_quartz_decorative_shell_builders_do_not_create_ocl_parts
    %w[
      build_decked_plate
      build_realistic_sink_bowl
      add_sink_drain
      add_overflow_cover
      add_quartz_double_mounting_clips
      add_sink_faucet
      add_quartz_double_waste_manifold
      add_sink_waste_trap
    ].each do |method_name|
      body = method_source(@builder, method_name)

      refute_match(
        /\b(?:add_hardware_part|add_shaped_part|componentize_group_part)\s*\(/,
        body,
        "#{method_name} must leave decorative shells inside its owning BOM part"
      )
      refute_match(/\.to_component\b/, body)
      refute_match(
        /set_attribute\(\s*ADICT,\s*['"]part(?:_kind|_family)?['"]/,
        body
      )
    end
  end

  def test_every_normal_finish_workflow_retags_the_final_material_tree
    # Place and Draw share build_cabinet_definition, so the retag order is
    # asserted there once and place_spec/draw_tool must delegate to it.
    {
      'build_cabinet_definition' => 'defn',
      'update_selection' => 'instance.definition',
      'update_settings_selection' => 'instance.definition'
    }.each do |method_name, target|
      body = method_source(@main, method_name)
      finish_at = body.index('apply_configured_finish_slots')
      tag_at = body.index("Builder.tag_opencutlist_materials(#{target})")

      refute_nil finish_at, "#{method_name} does not apply configured finishes"
      refute_nil tag_at, "#{method_name} does not retag final OCL materials"
      assert_operator tag_at, :>, finish_at,
                      "#{method_name} tags before its final finish materials exist"
    end
  end

  def test_place_and_draw_build_through_the_shared_finishing_path
    assert_includes method_source(@main, 'place_spec'), 'build_cabinet_definition('
    draw_source = File.read(File.expand_path('../kitchen_crafter/draw_tool.rb', __dir__))
    assert_includes draw_source, 'KitchenCrafter::Main.build_cabinet_definition('
    refute_match(/Builder\.build\(/, draw_source,
                 'the draw tool must not bypass the shared finishing path')
  end

  def test_live_acceptance_checks_standalone_fixed_widths_and_fixture_guards
    run = method_source(@acceptance, 'run')
    load = method_source(@acceptance, 'load_current_builder')
    probe = method_source(@acceptance, 'inspect_standalone_run_safety')
    assert_includes run, 'standalone_run_safety = inspect_standalone_run_safety'
    assert_includes run, "result['failures'].concat(standalone_run_safety['failures'])"
    assert_includes load, 'STANDALONE_RUN_FILES'
    assert_includes probe, 'BASE_BLIND_DRAWER_DOOR_PROFILES'
    assert_includes probe, 'validate_worktop_conversion!'
    assert_includes probe, 'unknown_saved_hob'
    assert_includes probe, '[575.0] * 4'
  end

  def test_live_acceptance_checks_export_and_edit_lifecycle_regressions
    run = method_source(@acceptance, 'run')
    assert_includes run, 'cutout_retry_contract = inspect_cutout_retry_contract'
    assert_includes run, 'inspect_native_export_fallbacks(model)'
    retry_probe = method_source(@acceptance, 'inspect_cutout_retry_contract')
    assert_includes retry_probe, 'UI.stop_timer(timer)'
    assert_includes retry_probe, 'failed.key?(token)'
    export_probe = method_source(@acceptance, 'inspect_native_export_fallbacks')
    assert_includes export_probe, 'export.harvest(instance)'
    assert_includes export_probe, 'export.front_schedule_rows([record]).empty?'
    assert_includes export_probe, 'export.dxf_fitted_worktop('
    island = method_source(@acceptance, 'inspect_island_export_contract')
    assert_includes island, "'island_resize_placement' => resize_placement"
  end

  def test_managed_auto_finish_rebuild_retags_after_final_finishes
    body = method_source(@main, 'update_auto_finish_selection')
    rebuild_at = body.index('LayoutBuilder.rebuild_in_place')
    finish_at = body.rindex('apply_configured_finish_slots')
    tag_at = body.rindex('Builder.tag_opencutlist_materials')

    refute_nil rebuild_at
    refute_nil finish_at
    refute_nil tag_at
    assert_operator finish_at, :>, rebuild_at
    assert_operator tag_at, :>, finish_at
  end

  def test_directional_tones_keep_sheet_type_and_hardware_is_not_face_painted
    tone = method_source(@builder, 'directional_variant_material')
    directional = method_source(@builder, 'apply_panel_direction_entities')
    carcass = method_source(@builder, 'apply_directional_carcass')

    assert_includes tone, 'copy_opencutlist_type'
    assert_includes tone, 'OCL_TYPE_SHEET_GOOD'
    assert_includes directional, "'part_kind'"
    assert_match(/next if part_kind == ['"]hardware['"]/, directional)
    assert_match(/entity\.material = mat if enabled && part_kind == ['"]panel['"]/, directional)
    assert_includes carcass, "'part_kind'"
    assert_match(/next if part_kind == ['"]hardware['"]/, carcass)
  end

  def test_face_painted_parts_have_finish_aware_persistent_cache_keys
    token = method_source(@builder, 'finish_cache_token_for')
    shaped = method_source(@builder, 'add_shaped_part')
    panel = method_source(@builder, 'part_definition')
    isolation = method_source(@builder, 'isolate_for_face_finish')

    assert_includes token, 'finish_slots'
    assert_includes token, 'texture_rotation'
    assert_includes shaped, 'PART_FINISH_CACHE_ATTRIBUTE'
    assert_includes panel, 'PART_FINISH_CACHE_ATTRIBUTE'
    assert_includes isolation, 'expected_token'
    assert_includes isolation, 'release_shared_part'
  end

  def test_exporter_classifies_hardware_from_part_kind_metadata
    helper = method_source(@exporter, 'hardware_part?')
    walk = method_source(@exporter, 'walk_parts')

    assert_includes helper, "'part_kind'"
    assert_match(/hardware/, helper)
    assert_includes walk, 'hardware_part?'
    assert_match(/make_part_bb\(.*?['"]hardware['"]/m, walk)
  end

  def test_native_exporter_uses_instance_stock_and_excludes_edge_face_materials
    make_part = method_source(@exporter, 'make_part')
    resolver = method_source(@exporter, 'panel_base_material')

    assert_includes make_part, 'panel_base_material'
    assert_includes resolver, 'inherited_material'
    assert_includes resolver, 'Builder.edge_band_material?'
  end

  def test_modeled_slides_do_not_duplicate_the_legacy_runner_schedule
    schedules = method_source(@exporter, 'part_schedules')
    labels = method_source(@exporter, 'hardware_schedule_label')

    assert_includes schedules, 'modeled_slides'
    assert_match(/drawer_count\s*>\s*0\s*&&\s*!modeled_slides/, schedules)
    assert_match(
      /when ['"]Slide['"], ['"]Drawer Runner Pair['"].*?Drawer runner pair/m,
      labels
    )
    assert_match(/else.*?leaf\.empty\?/m, labels)
  end

  def test_native_island_schedule_uses_the_same_stable_part_family_semantics
    schedules = method_source(@exporter, 'part_schedules')
    label = method_source(@exporter, 'island_panel_schedule_label')
    metadata = method_source(@exporter, 'explicit_part_metadata')
    part = method_source(@exporter, 'part_from_bb')
    hardware = method_source(@exporter, 'hardware_schedule_label')

    assert_includes schedules, "r[:category].to_s == 'Island'"
    assert_includes schedules, 'island_panel_schedule_label'
    assert_includes schedules, 'locations'
    assert_includes label, 'part[:family]'
    assert_includes metadata, "'part_family'"
    assert_includes part, 'family: part_family'
    assert_includes hardware, 'part[:family]'
  end

  def test_cached_definition_is_retired_before_a_permanent_edit
    release = method_source(@builder, 'release_shared_part')

    assert_includes release, 'isolate_shared_part'
    assert_includes release, 'forget_part_definition'
    assert_match(/definition\.equal\?\(before\)/, release)
  end

  def test_directional_paint_records_and_compares_definition_finish
    apply = method_source(@builder, 'apply_panel_direction')
    directional_fronts = method_source(@builder, 'apply_directional_fronts')
    isolate = method_source(@builder, 'isolate_shared_part')

    assert_includes apply, 'record_painted_with'
    assert_includes directional_fronts, 'record[:transform]'
    assert_includes directional_fronts, 'record[:path]'
    assert_includes directional_fronts, 'each_with_index'
    assert_includes isolate, "'painted_with'"
    assert_includes isolate, 'entity.make_unique'
    assert_match(/painted\s*==\s*mat\.name/, isolate)
  end

  def test_permanent_face_and_cutout_edits_release_the_cache_master
    side_finish = method_source(@main, 'paint_side_panel_face')
    cut_surface = method_source(@smart_cutouts, 'cut_surface')

    assert_includes side_finish, 'Builder.release_shared_part'
    assert_includes cut_surface, 'Builder.release_shared_part'
    refute_includes cut_surface, 'Builder.isolate_shared_part'
  end

  def test_front_paint_uses_finish_aware_isolation_not_blind_uniqueness
    front_zone = method_source(@main, 'paint_front_zone')
    front_branch = front_zone[/if PAINT_DOOR.*?(?=\n\s*if include_plinth)/m].to_s
    front_component = front_branch[
      /if entity\.is_a\?\(Sketchup::ComponentInstance\).*?(?=\n\s*elsif)/m
    ].to_s
    cabinet = method_source(@main, 'paint_cabinet')
    cabinet_branch = cabinet[/elsif PAINT_DOOR.*?(?=\n\s*else)/m].to_s
    cabinet_component = cabinet_branch[
      /if e\.is_a\?\(Sketchup::ComponentInstance\).*?(?=\n\s*elsif)/m
    ].to_s

    refute_empty front_branch
    refute_empty front_component
    assert_includes front_component, 'Builder.isolate_shared_part'
    refute_includes front_component, 'make_unique'
    refute_empty cabinet_branch
    refute_empty cabinet_component
    assert_includes cabinet_component, 'Builder.isolate_shared_part'
    refute_includes cabinet_component, 'make_unique'
  end

  # A generated filler wraps its 'Filler Panel' board in a 'Carcass' group.
  # Painting only the wrapper left the board on the build-time colour, so
  # fillers did not match a recoloured kitchen.
  def test_filler_boards_follow_the_front_finish_in_every_paint_path
    front_zone = method_source(@main, 'paint_front_zone')
    cabinet = method_source(@main, 'paint_cabinet')
    filler = method_source(@main, 'paint_filler_boards')

    assert_includes @main, "PAINT_FILLER = ['Filler Panel'].freeze"
    assert_includes front_zone, 'PAINT_FILLER.include?(entity.name.to_s)'
    carcass_branch = cabinet[/elsif PAINT_CARC.*?(?=\n\s*elsif PAINT_DOOR)/m].to_s
    assert_includes carcass_branch, 'paint_filler_boards(e, mat)'
    assert_includes filler, 'Builder.isolate_shared_part'
    refute_includes filler, 'make_unique'
  end

  def test_recolor_batches_equivalent_plain_colour_part_definitions
    recolor = method_source(@main, 'recolor_selection')
    isolate_target = method_source(@main, 'isolate_recolor_target')
    batch = method_source(@builder, 'with_finish_isolation_batch')

    assert_includes recolor, 'Builder.with_finish_isolation_batch'
    assert_includes recolor, 'isolate_recolor_target(target)'
    refute_includes recolor, 'targets.each(&:make_unique)'
    assert_includes isolate_target, 'Builder.release_shared_part'
    assert_includes batch, 'ensure'
  end

  def test_resize_and_cutout_rebuilds_use_the_full_finish_pipeline
    helper = method_source(@main, 'rebuild_with_finishes')
    %w[
      apply_texture_controls
      Builder.rebuild
      apply_configured_finish_slots
      stamp_extended_options
      Builder.tag_opencutlist_materials
    ].each { |call| assert_includes helper, call }

    resize = method_source(@resizer, 'apply_resize')
    assert_includes resize, 'Main.rebuild_with_finishes'
    assert_includes resize, 'Main.purge_plugin_orphans'

    cutout = method_source(@smart_cutouts, 'rebuild_target')
    assert_includes cutout, 'build_replacement_with_finishes'
    refute_includes cutout, 'Main.rebuild_with_finishes'
    safe_build = method_source(@smart_cutouts, 'build_replacement_with_finishes')
    %w[
      Builder.build
      apply_configured_finish_slots
      stamp_extended_options
      Builder.tag_opencutlist_materials
    ].each { |call| assert_includes safe_build, call }
    assert_includes cutout, 'replace_target_definition(target, replacement)'
    assert_includes cutout, 'apply_cutouts_with_status'
    assert_includes cutout, 'Could not apply all sink cutouts'
    assert_includes safe_build, 'remove_unused_definition(model, definition)'

    # Cutouts are reconciled as a batch; orphan collection must happen once
    # after every affected target is rebuilt, not once per target.
    reconcile = method_source(@smart_cutouts, 'reconcile')
    assert_includes reconcile, 'apply_cutout_changes(model, changes, desired, cleanup_scope)'
    batch = method_source(@smart_cutouts, 'apply_cutout_changes')
    rebuild_pos = batch.index('changes.each')
    purge_pos = batch.index('Main.purge_plugin_orphans')
    refute_nil rebuild_pos
    refute_nil purge_pos
    assert_operator purge_pos, :>, rebuild_pos
    assert_equal 1, batch.scan('Main.purge_plugin_orphans').length
    assert_includes helper, 'SmartCutouts.saved_cutouts'
    assert_includes helper, 'SmartCutouts.reapply_saved_cutouts'
  end

  def test_selection_updates_preserve_saved_sink_cutouts
    %w[update_selection update_settings_selection].each do |name|
      body = method_source(@main, name)
      assert_includes body, 'SmartCutouts.saved_cutouts'
      assert_includes body, 'SmartCutouts.reapply_saved_cutouts'
    end

    island_rebuild = method_source(@main, 'rebuild_island_instance')
    assert_includes island_rebuild, 'SmartCutouts.saved_cutouts'
    assert_includes island_rebuild, 'SmartCutouts.reapply_saved_cutouts'
  end

  def test_failed_transparent_cutout_reconciliation_does_not_abort_the_user_operation
    reconcile = method_source(@smart_cutouts, 'reconcile')
    assert_includes reconcile, 'operation_transparent = false'
    assert_includes reconcile, 'operation_transparent = true'
    assert_match(
      /if operation_transparent\s+model\.commit_operation\s+else\s+model\.abort_operation/m,
      reconcile
    )
  end

  def test_preview_builds_use_a_separate_definition_name_counter
    build = method_source(@mesh_preview, 'update')
    helper = method_source(@mesh_preview, 'with_preview_definition_names')

    assert_includes build, 'with_preview_definition_names'
    assert_includes helper, '@preview_definition_name_counters'
    assert_includes helper, 'PREVIEW_DEFINITION_NAME_OFFSET'
    assert_includes helper, 'real_counters'
    assert_match(/ensure.*?instance_variable_set/m, helper)
  end

  private

  # Stop at the next peer method so assertions cannot accidentally pass on a
  # later method. Some production helpers are nested in tool classes and are
  # therefore indented more deeply than the module-level helpers.
  def method_source(source, name)
    source = source.to_s.gsub("\r\n", "\n")
    header = source.match(
      /^([ \t]*)def (?:self\.)?#{Regexp.escape(name)}(?=[(\s]).*$/
    )
    body = ''
    if header
      tail = source[header.end(0)..-1]
      peer = tail.match(/^#{Regexp.escape(header[1])}def (?:self\.)?/)
      finish = peer ? header.end(0) + peer.begin(0) : source.length
      body = source[header.begin(0)...finish]
    end
    refute_empty body, "could not locate #{name}"
    body
  end
end

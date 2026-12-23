require 'minitest/autorun'
require 'json'
$LOAD_PATH.unshift(File.expand_path('..', __dir__))
%w[layout_contract layout_recipe layout_openings planning_request layout_upper_planner layout_l_planner layout_migration layout_planner kitchen_sets].each do |name|
  require "kitchen_crafter/#{name}"
end
class KitchenSetsTest < Minitest::Test
  Sets = KitchenCrafter::KitchenSets
  def test_all_twelve_preserve_footprints_with_native_corners_and_one_of_each_work_centre
    expected = [[3000],[3600],[4200],[3000,2100],[3600,2400],[3000,2100],
                [3300],[3900],[4800],[2700,2100],[3300,2400],[3900,2700]]
    assert_equal 12, Sets.catalog.length
    Sets.catalog.each_with_index do |item,index|
      [0,180].each do |rotation|
        recipe = Sets.recipe(item['draft'].merge('rotation'=>rotation))
        assert_equal expected[index], recipe['runs'].map{|r|r['clear_length_mm']}, item['id']
        assert_equal true, recipe['build_settings']['seamless_worktop'], item['id']
        assert_equal recipe, KitchenCrafter::LayoutRecipe.parse(recipe)
        assert_equal 1, recipe['modules'].count{|m|m['kind']=='sink'}
        assert_equal 1, recipe['modules'].count{|m|m['kind']=='oven'}
        assert_equal 1, recipe['modules'].count{|m|m['cooktop_model']}
        assert_equal 1, recipe['modules'].count{|m|m['hood_model']}
        assert_equal(item['separate_fridge'] ? 0 : 1, recipe['modules'].count{|m|m['kind']=='refrigeration'})
        refute recipe['modules'].any?{|m|m['corner_profile']}, 'No invented square corner in new sets'
        if item['shape']=='l'
          corners=recipe['modules'].select{|m|m['kind']=='blind_corner'}
          assert_equal [1270.0,875.0], corners.map{|m|m['width_mm']}
          assert_equal 'wall_blind_corner_875_v2', corners.last['blind_profile']
          assert_equal [619.0,389.0],corners.map{|m|m['depth_mm']}
          assert_equal 669,recipe['joins'][0]['levels']['base']['takeoff_mm']['B']
          assert_equal 475,recipe['joins'][0]['levels']['wall']['takeoff_mm']['B']
        end
        restored=KitchenCrafter::LayoutMigration.migrate_faulty_l_corner(recipe)
        repaired=KitchenCrafter::LayoutPlanner.repair_structural_corners!(restored)
        assert_equal recipe,KitchenCrafter::LayoutRecipe.parse(repaired),'Reopening must preserve authored composition'
      end
    end
  end
  def test_large_sets_use_real_tall_oven_housings_with_independent_cooktop_and_hood
    tall=%w[linear_family linear_large linear_spacious_standard linear_luxury l_large l_extended_family l_premium_large]
    Sets.catalog.each do |item|
      recipe=Sets.recipe(item['draft'])
      oven=recipe['modules'].detect{|m|m['kind']=='oven'}
      assert_equal(tall.include?(item['id']) ? 'tall' : 'base',oven['level'])
      if oven['level']=='tall'
        assert_includes %w[oven_housing oven_micro],oven['front']
        assert_equal [600.0,2280.0,619.0,2],oven.values_at('width_mm','height_mm','depth_mm','drawers')
        refute oven['cooktop_model']
        refute oven['overhead_storage'],'Catalog tall housing already includes its upper storage'
      end
      hood=recipe['modules'].detect{|m|m['hood_model']}
      host=recipe['modules'].detect{|m|m['id']==hood['mirrors_base_module_id']}
      assert host['cooktop_model']
      assert_equal 389,hood['depth_mm']
    end
  end
  def test_designs_vary_composition_and_native_wall_fronts
    assert_equal 12,Sets::DESIGNS.values.map{|d|d[1]}.uniq.length
    glass=Sets.recipe(Sets.draft('linear_large'))
    assert glass['modules'].any?{|m|m['front']=='glass_door'}
    Sets.catalog.each do |item|
      recipe=Sets.recipe(item['draft'])
      refute recipe['modules'].any?{|m|m['level']=='wall' && m['front']=='open_shelf'}, item['id']
      assert recipe['modules'].select{|m|m['level']=='wall'}.all?{|m|m['height_mm']==800}, item['id']
      ordinary=recipe['modules'].select{|m|m['level']=='wall' && m['kind']=='storage' && %w[door glass_door].include?(m['front'])}
      assert ordinary.all?{|m|m['width_mm']<800 && m['doors']=='single'}, item['id']
    end
    luxury=Sets.recipe(Sets.draft('linear_luxury'))
    assert_equal 3,luxury['modules'].count{|m|m['level']=='tall'}
    assert luxury['modules'].any?{|m|m['kind']=='dishwasher'}
    premium=Sets.recipe(Sets.draft('l_premium_large'))
    assert premium['modules'].any?{|m|m['front']=='pantry_pullout' && m['width_mm']==400}
  end
  def test_compact_limits_and_separate_fridge_are_explicit
    recipe=Sets.recipe(Sets.draft('linear_family'))
    assert_match(/600 mm/,recipe['provenance']['kitchen_set_planning_notes'].join(' '))
    assert Sets.catalog.detect{|i|i['id']=='l_large'}['separate_fridge']
    assert_match(/Refrigerator is separate/,Sets.recipe(Sets.draft('l_large'))['provenance']['kitchen_set_planning_notes'].join(' '))
    assert_equal [600,300,600,600,600,300],Sets.draft('linear_compact')['rows'][0].map{|r|r['width_mm']}
  end
  def test_legacy_upper_depth_upgrade_preserves_saved_composition
    legacy=Sets.recipe(Sets.draft('linear_family'))
    legacy['build_settings']['resolved_dimensions']['wall_cabinet_depth_mm']=350
    legacy['modules'].each do |m|
      m['depth_mm']=350 if m['level']=='wall' && !m['hood_model']
      m['doors']='double' if m['level']=='wall' && m['kind']=='storage'
    end
    upgraded=Sets.align_upper_depths(legacy)
    assert_equal 389,upgraded['build_settings']['resolved_dimensions']['wall_cabinet_depth_mm']
    assert_equal 350,legacy['build_settings']['resolved_dimensions']['wall_cabinet_depth_mm']
    assert_equal legacy['modules'].reject{|m|m['level']=='wall'},upgraded['modules'].reject{|m|m['level']=='wall'}
    assert_equal upgraded,Sets.align_upper_depths(JSON.generate(legacy))
    assert_equal upgraded,KitchenCrafter::LayoutRecipe.parse(upgraded)
    assert upgraded['modules'].select{|m|m['level']=='wall' && m['kind']=='storage'}.all?{|m|m['doors']=='single'}

    legacy_shelves=Sets.recipe(Sets.draft('linear_medium_compact'))
    old_shelf=legacy_shelves['modules'].detect{|m|m['level']=='wall' && m['front']=='door' && m['kind']=='storage' && !m['hood_model']}
    refute_nil old_shelf
    old_shelf['front']='open_shelf';old_shelf['height_mm']=300;old_shelf['shelves']=0
    old_width=old_shelf['width_mm']
    converted=Sets.align_upper_depths(legacy_shelves)
    closed=converted['modules'].detect{|m|m['id']==old_shelf['id']}
    assert_equal ['storage','door',800,2],closed.values_at('kind','front','height_mm','shelves')
    assert_equal old_width,closed['width_mm']
    assert_equal old_shelf['id'],closed['id']
  end
  def test_user_edits_validate_appliances_and_separators
    draft=Sets.draft('linear_family')
    draft['rows'][0][2]['width_mm']=700
    assert_equal 4000,Sets.recipe(draft)['runs'][0]['clear_length_mm']
    draft['rows'][0][1]['width_mm']=700
    assert_raises(ArgumentError){Sets.recipe(draft)}
    draft=Sets.draft('linear_compact')
    draft['rows'][0][3],draft['rows'][0][4]=draft['rows'][0][4],draft['rows'][0][3]
    assert_match(/SEPARATOR/,assert_raises(ArgumentError){Sets.recipe(draft)}.message)
    draft=Sets.draft('l_standard');draft['corner']='storage'
    assert_match(/native catalog/,assert_raises(ArgumentError){Sets.recipe(draft)}.message)
    draft=Sets.draft('l_standard');draft['rows'][0][1]['width_mm']=Float::NAN
    assert_raises(ArgumentError){Sets.recipe(draft)}
  end

  def test_custom_sets_can_add_remove_cabinets_without_requiring_appliance_roles
    draft={'preset_id'=>'custom','custom'=>true,'name'=>'Studio cupboards','shape'=>'straight',
           'style_id'=>'smooth','upper_design'=>'glass','corner'=>'blind','rotation'=>0,
           'rows'=>[[{'role'=>'storage','width_mm'=>600},{'role'=>'drawers','width_mm'=>800}]]}
    item=Sets.custom_catalog_item(draft)
    recipe=Sets.recipe(item['draft'])
    assert_equal [1400.0],recipe['runs'].map{|run|run['clear_length_mm']}
    assert_equal 'Studio cupboards',recipe['name']
    assert recipe['provenance']['kitchen_set_custom']
    assert recipe['modules'].any?{|entry|entry['front']=='glass_door'}
    assert recipe['modules'].none?{|entry|entry['hood_model']}
    draft['shape']='l';draft['rows']<<[{'role'=>'storage','width_mm'=>600}]
    l=Sets.recipe(draft)
    assert_equal [2670.0,1269.0],l['runs'].map{|run|run['clear_length_mm']}
    assert_equal [1270.0,875.0],l['modules'].select{|m|m['kind']=='blind_corner'}.map{|m|m['width_mm']}
    draft['name']='';assert_raises(ArgumentError){Sets.custom_catalog_item(draft)}
  end

  def test_length_fitting_preserves_appliances_corners_and_the_input_draft
    source=Sets.draft('linear_compact');before=JSON.generate(source)
    [2500,3500,5000].each do |length|
      fitted=Sets.fit_to_lengths(source,[length]);recipe=Sets.recipe(fitted)
      assert_in_delta length,recipe['runs'][0]['clear_length_mm'],0.001
      assert fitted['rows'][0].select{|r|Sets::FIXED_WIDTH_ROLES.include?(r['role'])}.all?{|r|r['width_mm']==600}
      assert fitted['rows'][0].all?{|r|r['width_mm'].between?(200,1200)}
    end
    assert_equal before,JSON.generate(source)
    assert_raises(ArgumentError){Sets.fit_to_lengths(source,[2000])}
    assert_raises(ArgumentError){Sets.fit_to_lengths(source,[6000])}
    fitted=Sets.fit_to_lengths(Sets.draft('l_standard'),[3300,2300])
    assert_equal [3300.0,2300.0],Sets.recipe(fitted)['runs'].map{|run|run['clear_length_mm']}
  end

  def test_an_oversized_draft_can_fit_back_into_the_supported_length_without_weakening_validation
    draft={'preset_id'=>'custom','custom'=>true,'name'=>'Long storage row','shape'=>'straight',
           'style_id'=>'scandi','upper_design'=>'closed','corner'=>'blind','rotation'=>0,
           'rows'=>[Array.new(16){{'role'=>'storage','width_mm'=>800}}]}
    before=JSON.generate(draft)
    assert_raises(ArgumentError){Sets.recipe(draft)}
    fitted=Sets.fit_to_lengths(draft,[12000])
    assert_equal 12000,Sets.recipe(fitted)['runs'][0]['clear_length_mm']
    assert fitted['rows'][0].all?{|row|row['width_mm']==750}
    assert_equal before,JSON.generate(draft)
    draft['rows'][0][0]['width_mm']=1300
    assert_raises(ArgumentError){Sets.fit_to_lengths(draft,[12000])}
    draft['rows'][0][0]={'role'=>'fridge','width_mm'=>800}
    assert_raises(ArgumentError){Sets.fit_to_lengths(draft,[12000])}
  end
end

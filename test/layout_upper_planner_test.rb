require 'minitest/autorun'
require 'json'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_recipe'
require 'kitchen_crafter/layout_openings'
require 'kitchen_crafter/planning_request'
require 'kitchen_crafter/layout_upper_planner'
require 'kitchen_crafter/layout_l_planner'
require 'kitchen_crafter/layout_planner'

# Milestone 2: the wall band, its spans, and the mirror_base_seams guarantee.
class LayoutUpperPlannerTest < Minitest::Test
  U = KitchenCrafter::LayoutUpperPlanner
  Planner = KitchenCrafter::LayoutPlanner
  P = KitchenCrafter::PlanningRequest
  C = KitchenCrafter::LayoutContract

  DIMS = {
    'base_height_mm' => 880, 'tall_height_mm' => 2080, 'worktop_thickness_mm' => 38,
    'wall_cabinet_depth_mm' => 389, 'wall_cabinet_height_mm' => 600,
    'wall_mount_height_mm' => 1480,
    'min_wall_mount_clearance_above_worktop_mm' => 500
  }.freeze

  # Base lineup as [id, kind, width], laid out from 0.
  def layout(cells)
    positions = {}
    modules = []
    cursor = 0.0
    cells.each do |id, kind, width|
      positions[id] = { 'start' => cursor, 'end' => cursor + width }
      modules << { 'id' => id, 'kind' => kind, 'width_mm' => width,
                   'level' => kind == 'refrigeration' ? 'tall' : 'base' }
      cursor += width
    end
    [modules, positions, cursor]
  end

  def plan(cells, policy = 'mirror_base_seams', reservations = nil)
    modules, positions, length = layout(cells)
    holds = reservations || modules.select { |m| m['level'] == 'tall' }.map do |m|
      { 'code' => 'TALL_UNIT',
        'interval_mm' => [positions[m['id']]['start'], positions[m['id']]['end']],
        'over_module_id' => m['id'] }
    end
    U.plan({ 'id' => 'A', 'clear_length_mm' => length },
           modules, positions, holds, DIMS, policy, 'W')
  end

  # --- the headline guarantee: 60 under 60 ---------------------------------

  def test_side_fillers_beside_full_height_banks_preserve_base_widths
    %w[refrigeration storage].each do |bank_kind|
      [false, true].each do |reverse|
        cells = [['T', bank_kind, 600], ['F', 'filler', 130],
                 ['B', 'storage', 400], ['S', 'sink', 600], ['C', 'storage', 800]]
        cells.reverse! if reverse
        modules, positions, length = layout(cells)
        modules.detect { |entry| entry['id'] == 'T' }['level'] = 'tall'
        hold = { 'code' => 'TALL_UNIT', 'over_module_id' => 'T',
                 'interval_mm' => [positions['T']['start'], positions['T']['end']] }
        _level, uppers = U.plan({ 'id' => 'A', 'clear_length_mm' => length },
          modules, positions, [hold], DIMS, 'mirror_base_seams', 'W')
        expected = reverse ? [800, 600, 400, 130] : [130, 400, 600, 800]
        assert_equal expected, uppers.map { |entry| entry['width_mm'] }
        assert_equal(reverse ? %w[C S B] : %w[B S C],
          uppers.reject { |entry| entry['kind'] == 'filler' }.
            map { |entry| entry['mirrors_base_module_id'] })
        assert_equal 'filler', (reverse ? uppers.last : uppers.first)['kind']
      end
    end
  end

  def test_every_base_cabinet_gets_a_wall_cabinet_of_the_same_width
    level, uppers = plan([%w[A1 storage].push(600), %w[A2 storage].push(600),
                          %w[A3 storage].push(400)])

    assert_equal [600, 600, 400], uppers.map { |m| m['width_mm'] }
    assert_equal %w[A1 A2 A3], uppers.map { |m| m['mirrors_base_module_id'] }
    assert_equal 'full', level['alignment']['achieved']
  end

  def test_a_600_base_carries_a_600_upper
    _level, uppers = plan([['A1', 'sink', 600]])
    assert_equal 600, uppers.first['width_mm']
    assert_equal 'A1', uppers.first['mirrors_base_module_id']
  end

  def test_a_wall_cabinet_over_a_cooktop_gets_the_concealed_integrated_hood
    modules, positions, length = layout([
      ['A1', 'storage', 600], ['A2', 'oven', 600], ['A3', 'storage', 600]
    ])
    modules[1]['cooktop_model'] = { 'id' => 'generic_hob_600', 'version' => 1 }

    _level, uppers = U.plan(
      { 'id' => 'A', 'clear_length_mm' => length }, modules, positions, [], DIMS,
      'mirror_base_seams', 'W'
    )
    hood_host = uppers.detect { |entry| entry['mirrors_base_module_id'] == 'A2' }

    refute_nil hood_host
    assert_equal ['storage', 'door', 600],
                 hood_host.values_at('kind', 'front', 'width_mm')
    assert_equal({ 'id' => 'generic_hood_wall_low', 'version' => 1 },
                 hood_host['hood_model'])
    refute uppers.detect { |entry| entry['mirrors_base_module_id'] == 'A1' }
                  .key?('hood_model')
    refute uppers.detect { |entry| entry['mirrors_base_module_id'] == 'A3' }
                  .key?('hood_model')
  end

  def test_an_oven_without_a_cooktop_does_not_get_an_extractor
    _level, uppers = plan([['A1', 'oven', 600]])

    refute uppers.first.key?('hood_model')
  end

  def test_wall_modules_take_the_configured_height_and_depth
    _level, uppers = plan([%w[A1 storage].push(600)])

    assert_equal 600, uppers.first['height_mm']
    assert_equal 389, uppers.first['depth_mm']
    assert_equal 'wall', uppers.first['level']
    assert_equal 'door', uppers.first['front']
  end

  def test_the_band_mounts_at_the_resolved_height
    level, = plan([%w[A1 storage].push(600)])
    assert_equal 1480, level['mount_height_mm']
  end

  # --- reservations (map 11 phase 5) ---------------------------------------

  def test_a_tall_unit_shortens_the_band_and_leaves_the_base_alone
    level, uppers = plan([['A1', 'refrigeration', 600], %w[A2 storage].push(600),
                          %w[A3 storage].push(600)])

    assert_equal [[600.0, 1800.0]], level['spans_mm']
    assert_equal [600, 600], uppers.map { |m| m['width_mm'] }
    assert_equal %w[A2 A3], uppers.map { |m| m['mirrors_base_module_id'] }

    codes = level['alignment']['exceptions'].map { |e| e['code'] }
    assert_includes codes, 'TALL_OCCUPIES_WALL_BAND'
  end

  def test_a_mid_run_reservation_splits_the_band_into_two_spans
    modules, positions, length = layout([%w[A1 storage].push(600),
                                         %w[A2 hob].push(600),
                                         %w[A3 storage].push(600)])
    hood = [{ 'code' => 'HOOD', 'interval_mm' => [600.0, 1200.0],
              'over_module_id' => 'A2' }]

    level, uppers = U.plan({ 'id' => 'A', 'clear_length_mm' => length },
                           modules, positions, hood, DIMS, 'mirror_base_seams', 'W')

    assert_equal [[0.0, 600.0], [1200.0, 1800.0]], level['spans_mm']
    assert_equal 2, uppers.length
    assert_includes level['alignment']['exceptions'].map { |e| e['code'] },
                    'HOOD_RESERVATION'
  end

  def test_no_wall_module_overhangs_a_reservation
    level, uppers = plan([['A1', 'refrigeration', 600], %w[A2 storage].push(600)])

    reserved = level['reservations'].map { |r| r['interval_mm'] }
    cursor = level['spans_mm'].first[0]
    uppers.each do |entry|
      finish = cursor + entry['width_mm']
      reserved.each do |first, last|
        overlap = [finish, last].min - [cursor, first].max
        assert_operator overlap, :<=, 0.001,
                        "#{entry['id']} overhangs a reservation"
      end
      cursor = finish
    end
  end

  def test_a_run_entirely_reserved_gets_no_wall_band
    level, uppers = plan([['A1', 'refrigeration', 600]])

    assert_nil level
    assert_empty uppers
  end

  # --- the fallback ladder (map 10.6.3) ------------------------------------

  # A base width without a wall counterpart must group into catalog products;
  # automatic planning never emits a custom-width wall cabinet.
  def test_widths_without_a_wall_counterpart_group_into_catalog_width
    level, uppers = plan([%w[A1 storage].push(500), %w[A2 storage].push(300)])

    assert_equal [500, 300], uppers.map { |m| m['width_mm'] }
    assert_equal %w[A1 A2], uppers.map { |m| m['mirrors_base_module_id'] }
    assert_equal 'full', level['alignment']['achieved']
    refute_includes level['alignment']['exceptions'].map { |e| e['resolution'] },
                    'grouped'
    refute_includes level['alignment']['exceptions'].map { |e| e['resolution'] },
                    'custom_width'
  end

  def test_a_grouped_cut_still_lands_on_a_base_seam
    level, = plan([%w[A1 storage].push(500), %w[A2 storage].push(300)])
    assert_equal 'full', level['alignment']['achieved'],
                 'the subset guarantee holds even when cuts are grouped'
  end

  # A span with no exact preset uses the largest catalog cabinet that fits and
  # leaves the remainder as a wall filler.
  def test_a_span_no_preset_covers_uses_catalog_width_plus_filler
    level, uppers = plan([%w[A1 storage].push(450)])

    assert_equal [400, 50], uppers.map { |m| m['width_mm'] }
    assert_equal %w[storage filler], uppers.map { |m| m['kind'] }
    assert_equal [nil, nil], uppers.map { |m| m['mirrors_base_module_id'] }
    assert_equal 'partial', level['alignment']['achieved']
    assert_includes level['alignment']['exceptions'].map { |e| e['resolution'] },
                    'upper_filler'
    refute_includes level['alignment']['exceptions'].map { |e| e['resolution'] },
                    'custom_width'
  end

  def test_a_530_mm_wall_span_uses_catalog_width_plus_filler
    level, uppers = plan([%w[A1 storage].push(530)])

    assert_equal [500, 30], uppers.map { |m| m['width_mm'] }
    assert_equal %w[storage filler], uppers.map { |m| m['kind'] }
    assert uppers.all? do |entry|
      entry['kind'] == 'filler' || C::WALL_CATALOG_WIDTHS.include?(entry['width_mm'])
    end
    assert_equal 'partial', level['alignment']['achieved']
    refute_includes level['alignment']['exceptions'].map { |e| e['resolution'] },
                    'custom_width'
  end

  def test_a_531_mm_span_uses_a_500_cabinet_and_31_mm_terminal_filler
    level, uppers = plan([%w[A1 storage].push(531)])

    assert_equal [500, 31], uppers.map { |entry| entry['width_mm'] }
    assert_equal %w[storage filler], uppers.map { |entry| entry['kind'] }
    assert_equal 'partial', level['alignment']['achieved']
  end

  def test_a_corner_terminal_uses_an_800_cabinet_and_80_mm_fitting_strip
    exceptions = []
    cuts = U.free_cuts([0.0, 880.0], exceptions, true)

    assert_equal [800.0, 80.0], cuts.map { |entry| entry['interval_mm'][1] - entry['interval_mm'][0] }
    assert_equal %w[cabinet filler], cuts.map { |entry| entry['kind'] }
  end

  def test_a_long_corner_terminal_uses_stock_cabinets_before_its_small_fitting_strip
    exceptions = []
    cuts = U.free_cuts([0.0, 1279.0], exceptions, true)

    assert_equal [800.0, 400.0, 79.0],
                 cuts.map { |entry| entry['interval_mm'][1] - entry['interval_mm'][0] }
    assert_equal %w[cabinet cabinet filler], cuts.map { |entry| entry['kind'] }
  end

  def test_a_span_below_the_smallest_wall_width_is_left_open
    modules, positions, length = layout([%w[A1 storage].push(600),
                                         %w[A2 storage].push(600)])
    # Reserve all but 150 mm at the end.
    holds = [{ 'code' => 'OPENING', 'interval_mm' => [0.0, 1050.0] }]

    level, uppers = U.plan({ 'id' => 'A', 'clear_length_mm' => length },
                           modules, positions, holds, DIMS, 'mirror_base_seams', 'W')

    assert_nil level, 'a 150 mm remainder cannot hold the smallest wall cabinet'
    assert_empty uppers
  end

  # A narrow terminal filler is not permission to erase the useful cabinet
  # seams before it. This is the exact 1781 mm pattern produced on the short
  # leg of the canonical L kitchen.
  def test_a_terminal_filler_does_not_collapse_the_whole_span
    level, uppers = plan([%w[A1 storage].push(600),
                          %w[A2 storage].push(800),
                          %w[A3 storage].push(300),
                          %w[A4 filler].push(81)])

    assert_equal [600, 800, 300, 81], uppers.map { |m| m['width_mm'] }
    assert_equal ['A1', 'A2', 'A3', nil],
                 uppers.map { |m| m['mirrors_base_module_id'] }
    assert_equal %w[storage storage storage filler],
                 uppers.map { |m| m['kind'] }
    assert_equal 'full', level['alignment']['achieved']
    assert_operator uppers.select { |m| m['kind'] == 'storage' }
                           .map { |m| m['width_mm'] }.max, :<=, 800
  end

  def test_an_interior_filler_is_repartitioned_into_catalog_cabinets_and_tail
    level, uppers = plan([%w[A1 storage].push(600),
                          %w[A2 filler].push(81),
                          %w[A3 storage].push(600)])

    assert_equal [800, 400, 81], uppers.map { |m| m['width_mm'] }
    assert_equal %w[storage storage filler], uppers.map { |m| m['kind'] }
    assert_equal 'double', uppers.first['doors']
    assert_equal 'partial', level['alignment']['achieved']
    assert_in_delta 1281.0,
                    uppers.inject(0.0) { |sum, entry| sum + entry['width_mm'] },
                    0.001
  end

  # A fixed corner boundary keeps its fitting strip directly against the
  # corner, while releasing the adjacent ordinary base seam for repartition.
  def test_a_raw_corner_boundary_keeps_its_fitting_strip_at_the_corner
    modules = [
      { 'id' => 'B1', 'kind' => 'oven', 'width_mm' => 600, 'level' => 'base' },
      { 'id' => 'B2', 'kind' => 'storage', 'width_mm' => 800, 'level' => 'base' },
      { 'id' => 'B3', 'kind' => 'storage', 'width_mm' => 300, 'level' => 'base' },
      { 'id' => 'B4', 'kind' => 'filler', 'width_mm' => 31, 'level' => 'base' }
    ]
    positions = {
      'B1' => { 'start' => 669.0, 'end' => 1269.0 },
      'B2' => { 'start' => 1269.0, 'end' => 2069.0 },
      'B3' => { 'start' => 2069.0, 'end' => 2369.0 },
      'B4' => { 'start' => 2369.0, 'end' => 2400.0 }
    }

    level, uppers = U.plan(
      { 'id' => 'B', 'clear_length_mm' => 2400 }, modules, positions, [], DIMS,
      'mirror_base_seams', 'BW', 475.0, 2400.0
    )
    assert_equal [194, 600, 800, 300, 31], uppers.map { |m| m['width_mm'] }
    assert_equal %w[filler storage storage storage filler],
                 uppers.map { |m| m['kind'] }
    refute_equal 'open', uppers.first['front']
    assert_equal 'full', level['alignment']['achieved']
  end

  # --- policies -------------------------------------------------------------

  def test_independent_policy_ignores_base_seams
    _level, uppers = plan([%w[A1 storage].push(500), %w[A2 storage].push(300)],
                          'independent')

    assert_equal 1, uppers.length
    assert_equal 800, uppers.first['width_mm']
    assert_nil uppers.first['mirrors_base_module_id']
  end

  def test_independent_policy_still_reserves_the_exact_concealed_hood_host
    modules, positions, length = layout([
      ['A1', 'storage', 500], ['A2', 'oven', 600], ['A3', 'storage', 300]
    ])
    modules[1]['cooktop_model'] = { 'id' => 'generic_hob_600', 'version' => 1 }

    _level, uppers = U.plan(
      { 'id' => 'A', 'clear_length_mm' => length }, modules, positions, [], DIMS,
      'independent', 'W'
    )
    host = uppers.detect { |entry| entry['mirrors_base_module_id'] == 'A2' }

    refute_nil host
    assert_equal 600.0, host['width_mm']
    assert_equal 'generic_hood_wall_low', host['hood_model']['id']
  end

  def test_independent_policy_splits_a_long_span_into_buildable_modules
    level, uppers = plan([%w[A1 storage].push(2381)], 'independent')

    assert_operator uppers.length, :>, 1,
                    'a 2381 mm wall span must not become one oversized cabinet'
    uppers.each do |upper|
      assert_operator upper['width_mm'], :<=, 800,
                      "#{upper['id']} exceeds the recommended 800 mm maximum"
      assert_nil upper['mirrors_base_module_id']
    end
    total = uppers.inject(0.0) { |sum, upper| sum + upper['width_mm'] }
    assert_in_delta 2381.0, total, 0.001
    assert_equal [[0.0, 2381.0]], level['spans_mm']
  end

  def test_the_policy_is_recorded_on_the_level
    level, = plan([%w[A1 storage].push(600)], 'mirror_base_seams')
    assert_equal 'mirror_base_seams', level['alignment']['policy']
  end

  # --- determinism ----------------------------------------------------------

  def test_the_same_input_produces_the_same_band
    first = plan([%w[A1 storage].push(600), %w[A2 storage].push(400)])
    again = plan([%w[A1 storage].push(600), %w[A2 storage].push(400)])

    assert_equal JSON.generate(first), JSON.generate(again)
  end

  # --- end to end through the planner --------------------------------------

  def request(length, seed = 42)
    P.normalize('seed' => seed,
                'alignment_policy' => 'mirror_base_seams',
                'runs' => [{ 'id' => 'A', 'kind' => 'wall',
                             'clear_length_mm' => length,
                             'room_facing_normal_status' => 'user_confirmed' }])
  end

  def test_a_generated_kitchen_carries_a_mirrored_wall_band
    recipe = Planner.generate(request(3600))
    wall = recipe['runs'][0]['levels']['wall']

    refute_nil wall
    assert_equal 'mirror_base_seams', wall['alignment']['policy']
    assert_equal 'full', wall['alignment']['achieved']
    refute_empty wall['module_ids_start_to_end']
  end

  def test_generated_uppers_mirror_their_base_widths_one_to_one
    index = {}
    recipe = Planner.generate(request(3600))
    recipe['modules'].each { |m| index[m['id']] = m }

    uppers = recipe['runs'][0]['levels']['wall']['module_ids_start_to_end']
    mirrored = uppers.map { |id| index[id] }.reject do |m|
      m['mirrors_base_module_id'].nil?
    end

    refute_empty mirrored
    mirrored.each do |upper|
      base = index[upper['mirrors_base_module_id']]
      assert_equal base['width_mm'], upper['width_mm'],
                   "#{upper['id']} does not match #{base['id']}"
    end
  end

  def test_the_fridge_never_gets_a_cabinet_above_it
    recipe = Planner.generate(request(3600))
    index = {}
    recipe['modules'].each { |m| index[m['id']] = m }

    fridge = recipe['modules'].detect { |m| m['kind'] == 'refrigeration' }
    wall = recipe['runs'][0]['levels']['wall']
    reserved = wall['reservations'].detect { |r| r['over_module_id'] == fridge['id'] }

    refute_nil reserved, 'the tall unit must reserve the band above it'
    wall['spans_mm'].each do |span|
      overlap = [span[1], reserved['interval_mm'][1]].min -
                [span[0], reserved['interval_mm'][0]].max
      assert_operator overlap, :<=, 0.001
    end
  end

  def test_a_range_of_runs_all_produce_a_valid_mirrored_band
    [2000, 2400, 3000, 3600, 4200, 5000, 6000].each do |length|
      recipe = Planner.generate(request(length))
      wall = recipe['runs'][0]['levels']['wall']
      next if wall.nil?

      assert_includes %w[full partial], wall['alignment']['achieved'],
                      "run #{length}"
    end
  end
end

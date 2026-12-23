require 'minitest/autorun'

$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/worktop_planner'

class WorktopPlannerTest < Minitest::Test
  Planner = KitchenCrafter::WorktopPlanner

  def member(id, position, overrides = {})
    {
      'id' => id,
      'position_mm' => position,
      'width_mm' => 600,
      'level' => 'base',
      'occupies_levels' => [],
      'kind' => 'storage',
      'front' => 'door',
      'height_mm' => 880,
      'depth_mm' => 620
    }.merge(overrides)
  end

  def plan(entries, options = {})
    Planner.plan(entries, { 'front_thickness_mm' => 20 }.merge(options))
  end

  def test_adjacent_base_members_merge_and_are_sorted_by_position
    spans = plan([member('B', 600), member('A', 0)])

    assert_equal 1, spans.length
    assert_equal 0.0, spans[0]['start_mm']
    assert_equal 1200.0, spans[0]['end_mm']
    assert_equal 880.0, spans[0]['height_mm']
    assert_equal 600.0, spans[0]['frame_depth_mm']
    assert_equal %w[A B], spans[0]['members'].map { |item| item['entry']['id'] }
    assert_equal [0.0, 600.0], spans[0]['members'].map { |item| item['position_mm'] }
  end

  def test_physical_gap_larger_than_epsilon_splits_spans
    spans = plan([member('A', 0), member('B', 600.11)])

    assert_equal 2, spans.length
    assert_equal [0.0, 600.0], [spans[0]['start_mm'], spans[0]['end_mm']]
    assert_in_delta 600.11, spans[1]['start_mm'], 0.0001
    assert_in_delta 1200.11, spans[1]['end_mm'], 0.0001
  end

  def test_position_and_section_differences_within_epsilon_still_merge
    spans = plan([
      member('A', 0),
      member('B', 600.1, 'height_mm' => 880.1, 'depth_mm' => 620.1)
    ])

    assert_equal 1, spans.length
    assert_in_delta 1200.1, spans[0]['end_mm'], 0.0001
  end

  def test_height_or_frame_depth_change_splits_the_surface
    spans = plan([
      member('A', 0),
      member('B', 600, 'height_mm' => 881),
      member('C', 1200, 'height_mm' => 881, 'depth_mm' => 630)
    ])

    assert_equal [[0.0, 600.0], [600.0, 1200.0], [1200.0, 1800.0]],
                 spans.map { |span| [span['start_mm'], span['end_mm']] }
    assert_equal [600.0, 600.0, 610.0],
                 spans.map { |span| span['frame_depth_mm'] }
  end

  def test_tall_occupant_corner_and_fixed_products_break_base_spans
    breakers = [
      member('T', 600, 'level' => 'tall', 'kind' => 'pantry',
             'occupies_levels' => %w[base wall], 'height_mm' => 2080),
      member('O', 1800, 'level' => 'wall', 'occupies_levels' => ['base']),
      member('C', 3000, 'kind' => 'corner'),
      member('R', 4200, 'kind' => 'refrigeration',
             'front' => 'freestanding_fridge_836')
    ]
    entries = [member('A', 0), breakers[0], member('B', 1200), breakers[1],
               member('D', 2400), breakers[2], member('E', 3600), breakers[3],
               member('F', 4800)]

    spans = plan(entries)

    assert_equal %w[A B D E F],
                 spans.map { |span| span['members'][0]['entry']['id'] }
    assert_equal 5, spans.length
  end

  def test_wall_only_members_are_ignored_without_splitting_base_supports
    entries = [
      member('A', 0),
      member('W', 0, 'level' => 'wall', 'kind' => 'storage', 'height_mm' => 600),
      member('B', 600)
    ]

    spans = plan(entries)

    assert_equal 1, spans.length
    assert_equal %w[A B], spans[0]['members'].map { |item| item['entry']['id'] }
  end

  def test_sink_dishwasher_blind_corner_and_filler_are_supports
    entries = [
      member('S', 0, 'kind' => 'sink'),
      member('D', 600, 'kind' => 'dishwasher', 'front' => 'built_in_dishwasher_598'),
      member('B', 1200, 'kind' => 'blind_corner', 'front' => 'blind'),
      member('F', 1800, 'kind' => 'filler', 'front' => 'filler', 'width_mm' => 100)
    ]

    spans = plan(entries)

    assert_equal 1, spans.length
    assert_equal 1900.0, spans[0]['end_mm']
    assert_equal %w[S D B F], spans[0]['members'].map { |item| item['entry']['id'] }
  end

  def test_open_member_bridges_only_when_enabled_and_closed_by_supports
    entries = [
      member('A', 0),
      member('G', 600, 'kind' => 'filler', 'front' => 'open', 'width_mm' => 100),
      member('B', 700)
    ]

    assert_equal 2, plan(entries).length

    spans = plan(entries, 'bridge_open' => true)
    assert_equal 1, spans.length
    assert_equal 1300.0, spans[0]['end_mm']
    assert_equal %w[A G B], spans[0]['members'].map { |item| item['entry']['id'] }
  end

  def test_open_members_never_start_or_end_a_span
    entries = [
      member('L', 0, 'front' => 'open', 'width_mm' => 100),
      member('A', 100),
      member('R', 700, 'front' => 'open', 'width_mm' => 100)
    ]

    spans = plan(entries, 'bridge_open' => true)

    assert_equal 1, spans.length
    assert_equal [100.0, 700.0], [spans[0]['start_mm'], spans[0]['end_mm']]
    assert_equal ['A'], spans[0]['members'].map { |item| item['entry']['id'] }
  end

  def test_open_member_does_not_bridge_a_physical_gap_or_section_change
    gap_entries = [
      member('A', 0),
      member('G', 600, 'front' => 'open', 'width_mm' => 100),
      member('B', 700.11)
    ]
    section_entries = [
      member('A', 0),
      member('G', 600, 'front' => 'open', 'width_mm' => 100),
      member('B', 700, 'height_mm' => 900)
    ]

    assert_equal 2, plan(gap_entries, 'bridge_open' => true).length
    assert_equal 2, plan(section_entries, 'bridge_open' => true).length
  end

  def test_freestanding_cooker_breaks_the_run_without_becoming_a_member
    entries = [
      member('A', 0),
      member('C', 600, 'kind' => 'oven', 'front' => 'freestanding_cooker_600'),
      member('B', 1200)
    ]

    spans = plan(entries)

    assert_equal [%w[A], %w[B]], spans.map { |span| span['members'].map { |item| item['entry']['id'] } }
  end


  def test_freestanding_washing_machine_breaks_the_run
    entries = [
      member('A', 0),
      member('W', 600, 'kind' => 'laundry',
             'front' => 'freestanding_washing_machine_600',
             'height_mm' => 850, 'depth_mm' => 659),
      member('B', 1200)
    ]

    spans = plan(entries)

    member_ids = spans.map do |span|
      span['members'].map { |item| item['entry']['id'] }
    end
    assert_equal [%w[A], %w[B]], member_ids
  end
end

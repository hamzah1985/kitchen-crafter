require 'minitest/autorun'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/auto_layout_builder'

class AutoLayoutBuilderTest < Minitest::Test
  Auto = KitchenCrafter::AutoLayoutBuilder

  def test_three_metre_run_fills_exactly_and_contains_required_fixtures
    recipe = Auto.generate(3000, 42, 'left', 'random')

    assert_equal 3000, recipe['modules'].inject(0) { |sum, item| sum + item['width'] }
    assert_equal 1, recipe['modules'].count { |item| item['kind'] == 'fridge' }
    assert_equal 1, recipe['modules'].count { |item| item['kind'] == 'sink' }
    assert_equal 'fridge', recipe['modules'].first['kind']
  end

  def test_fridge_is_always_on_requested_end
    left = Auto.generate(3000, 7, 'left', 'adjacent')
    right = Auto.generate(3000, 7, 'right', 'adjacent')

    assert_equal 'fridge', left['modules'].first['kind']
    assert_equal 'sink', left['modules'][1]['kind']
    assert_equal 'fridge', right['modules'].last['kind']
    assert_equal 'sink', right['modules'][-2]['kind']
  end

  def test_fridge_defaults_to_right_and_legacy_random_is_migrated_to_right
    default = Auto.generate(3000, 7)
    legacy = Auto.generate(3000, 7, 'random')

    assert_equal 'right', default['fridge_side']
    assert_equal 'fridge', default['modules'].last['kind']
    assert_equal default['modules'], legacy['modules']
    assert_equal 'right', legacy['fridge_side']
  end

  def test_one_cabinet_gap_places_sink_one_module_from_fridge
    recipe = Auto.generate(3000, 3, 'left', 'one_cabinet')

    assert_equal 'fridge', recipe['modules'][0]['kind']
    assert_includes %w[door drawers], recipe['modules'][1]['kind']
    assert_operator recipe['modules'][1]['width'], :>=, 400
    assert_equal 'sink', recipe['modules'][2]['kind']
  end

  def test_seed_is_repeatable_but_can_change_storage_mix
    first = Auto.generate(3000, 99, 'left', 'random')
    again = Auto.generate(3000, 99, 'left', 'random')
    other = Auto.generate(3000, 100, 'left', 'random')

    assert_equal first, again
    refute_equal first['modules'], other['modules']
  end

  # The generator closes awkward residuals with a scribe filler after reserving
  # the mandatory compact wet/hot cabinet.
  def test_awkward_lengths_close_with_a_filler_and_range_limits_still_raise
    recipe = Auto.generate(2010, 1, 'left', 'adjacent')
    total = recipe['modules'].inject(0) { |sum, item| sum + item['width'] }
    assert_equal 2010, total

    separator_error = assert_raises(ArgumentError) do
      Auto.generate(1999, 1, 'left', 'adjacent')
    end
    assert_match(/SINK_COOKING_SEPARATOR_REQUIRED/, separator_error.message)

    error = assert_raises(ArgumentError) { Auto.generate(1200, 1, 'left', 'adjacent') }
    assert_match(/between/, error.message)
  end

  def test_compact_wet_hot_separator_uses_the_one_drawer_catalog_product
    recipe = Auto.generate(2000, 1, 'left', 'adjacent')
    separator = recipe['modules'].detect { |item| item['width'].to_f == 200.0 }

    refute_nil separator
    assert_equal ['drawers', 1], [separator['kind'], separator['drawers']]
  end

  def test_legacy_build_keeps_the_compact_separator_shelf_free
    source = File.read(File.expand_path('../kitchen_crafter/auto_layout_builder.rb', __dir__))

    assert_includes source, 'compact_one_drawer = kind == \'drawers\''
    assert_includes source, 'shelves: fridge || compact_one_drawer ? 0 : 1'
  end

  def test_residual_filler_follows_the_refrigerator_at_the_exposed_end
    %w[left right].each do |side|
      recipe = Auto.generate(2010, 1, side, 'adjacent', false, 'adjacent')
      entries = recipe['modules']
      exterior_to_interior = side == 'left' ? entries : entries.reverse

      assert_equal %w[fridge filler],
                   exterior_to_interior.first(2).map { |item| item['kind'] }, side
    end
  end

  def test_seed_and_run_length_boundaries_do_not_truncate_or_leak_float_errors
    [1.5, Float::NAN, Float::INFINITY, 'not-a-number'].each do |seed|
      error = assert_raises(ArgumentError) do
        Auto.generate(3000, seed, 'left', 'adjacent')
      end
      assert_match(/seed must be (a whole number|finite|numeric)/, error.message)
    end

    [Float::NAN, Float::INFINITY, 'not-a-number'].each do |length|
      error = assert_raises(ArgumentError) do
        Auto.generate(length, 1, 'left', 'adjacent')
      end
      assert_match(/run_length must be (finite|numeric)/, error.message)
    end
  end

  def test_feng_shui_flag_rejects_unknown_values_and_accepts_legacy_spellings
    assert_equal true, Auto.generate(3000, 1, 'left', 'adjacent', nil)['feng_shui']
    assert_equal true, Auto.generate(3000, 1, 'left', 'adjacent', ' YES ')['feng_shui']
    assert_equal true, Auto.generate(3000, 1, 'left', 'adjacent', 1.0)['feng_shui']
    assert_equal false, Auto.generate(3000, 1, 'left', 'adjacent', 'false')['feng_shui']
    assert_equal false, Auto.generate(3000, 1, 'left', 'adjacent', 0.0)['feng_shui']

    error = assert_raises(ArgumentError) do
      Auto.generate(3000, 1, 'left', 'adjacent', 'sometimes')
    end
    assert_match(/feng_shui must be true or false/, error.message)
  end

  def test_oven_sink_gap_rejects_unknown_values_instead_of_replacing_them
    [false, 'oops', 'random'].each do |value|
      error = assert_raises(ArgumentError) do
        Auto.generate(3000, 1, 'left', 'adjacent', true, value)
      end
      assert_match(/oven_sink_gap must be adjacent or one_cabinet/, error.message)
    end

    assert_equal 'one_cabinet',
                 Auto.generate(3000, 1, 'left', 'adjacent', true, nil)['oven_sink_gap']
    legacy = Auto.generate(3000, 1, 'left', 'adjacent', false, 'adjacent')
    assert_equal 'one_cabinet', legacy['oven_sink_gap']
    sink = legacy['modules'].index { |entry| entry['kind'] == 'sink' }
    oven = legacy['modules'].index { |entry| entry['kind'] == 'oven' }
    left, right = [sink, oven].sort
    assert legacy['modules'][(left + 1)...right].any? { |entry|
      %w[door drawers].include?(entry['kind'])
    }
  end

  def test_build_value_lookup_preserves_explicit_false_values
    assert_equal false,
                 Auto.send(:value_of, { 'seed' => false }, 'seed')
    assert_equal false,
                 Auto.send(:value_of, { seed: false }, 'seed')
    assert_nil Auto.send(:value_of, {}, 'seed')
  end

  def test_build_rejects_a_non_object_recipe_before_touching_sketchup
    error = assert_raises(ArgumentError) { Auto.build(nil, false) }
    assert_match(/recipe must be an object/, error.message)
  end
end

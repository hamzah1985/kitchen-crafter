require 'minitest/autorun'
require 'json'

class PresetPreferencesTest < Minitest::Test
  def setup
    source = File.read(File.expand_path('../kitchen_crafter/main.rb', __dir__)).gsub("\r\n", "\n")
    @main = Module.new
    %w[legacy_boolean apply_saved_preset_preferences resolve_catalog_args place_cabinet].each do |name|
      method_source = source[/^    def self\.#{name}\b.*?^    end$/m]
      raise "Missing production method #{name}" unless method_source
      @main.module_eval(method_source, __FILE__)
    end
    @saved = { panel_thickness: 21, handle_style: 'knob', open: 60,
               hide_interior: false, show_appliance_models: true }
    saved = @saved
    @main.define_singleton_method(:user_preset) { |_key| { 'key' => 'user_test' } }
    @main.define_singleton_method(:user_preset_build_args) do |_preset|
      [{ width: 750 }, 'shaker', 'color', '#123456', saved]
    end
    @main.define_singleton_method(:place_spec) { |*args| args }
  end

  def place(preferences)
    @main.place_cabinet('user_test', 'scandi', 'asis', '', preferences)
  end

  def test_global_detail_and_appliance_flags_reach_saved_preset_placement
    result = place(JSON.generate(hide_interior: true, show_appliance_models: false))
    assert_equal [{ width: 750 }, 'shaker', 'color', '#123456'], result[0, 4]
    assert_equal true, result.last[:hide_interior]
    assert_equal false, result.last[:show_appliance_models]
    assert_equal 0, result.last[:open]
    assert_equal 21, result.last[:panel_thickness]
    assert_equal 'knob', result.last[:handle_style]
    assert_equal 60, @saved[:open], 'the saved preset record must not be mutated'
  end

  def test_unrelated_incoming_controls_do_not_replace_saved_construction
    result = place(JSON.generate(panel_thickness: 12, handle_style: 'none'))
    assert_equal @saved, result.last
  end

  def test_no_explicit_preferences_preserves_legacy_callers
    assert_same @saved, place(nil).last
    assert_equal @saved, place('{}').last
  end

  def test_explicit_false_and_legacy_boolean_strings_are_distinguished
    @saved[:hide_interior] = true
    @saved[:show_appliance_models] = false
    result = place(JSON.generate(hide_interior: 'false', show_appliance_models: 'true'))
    assert_equal false, result.last[:hide_interior]
    assert_equal true, result.last[:show_appliance_models]
  end

  def test_invalid_preferences_keep_saved_data_and_report_the_parse_error
    output, = capture_io { assert_same @saved, place('{').last }
    assert_includes output, 'saved preset display preferences ignored'
    assert_equal @saved, place('[]').last
  end
end

require 'minitest/autorun'
require 'minitest/mock'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/continuous_worktop'

module UI
  def self.messagebox(*_args); end unless respond_to?(:messagebox)
end

class ContinuousWorktopTest < Minitest::Test
  CW = KitchenCrafter::ContinuousWorktop

  def cab(x0, width = 600.0, overrides = {})
    { x0: x0, width: width, y: 0.0, z: 0.0, height: 880.0, depth: 619.0 }.merge(overrides)
  end

  def test_plan_run_spans_touching_cabinets_in_any_selection_order
    assert_equal [0.0, 1800.0], CW.plan_run([cab(1200), cab(0), cab(600)])
  end

  def test_plan_run_accepts_mixed_widths_and_tiny_gaps
    assert_equal [-300.0, 1102.0], CW.plan_run([cab(-300, 300), cab(1.0), cab(602.0, 500)])
  end

  def test_plan_run_needs_two_cabinets
    error = assert_raises(ArgumentError) { CW.plan_run([cab(0)]) }
    assert_match(/at least two/, error.message)
  end

  def test_plan_run_rejects_a_gap
    error = assert_raises(ArgumentError) { CW.plan_run([cab(0), cab(650)]) }
    assert_match(/50 mm gap/, error.message)
  end

  def test_plan_run_rejects_overlap
    assert_raises(ArgumentError) { CW.plan_run([cab(0), cab(500)]) }
  end

  def test_plan_run_rejects_misaligned_fronts_heights_and_depths
    assert_raises(ArgumentError) { CW.plan_run([cab(0), cab(600, 600.0, y: 20.0)]) }
    assert_raises(ArgumentError) { CW.plan_run([cab(0), cab(600, 600.0, z: 100.0)]) }
    assert_raises(ArgumentError) { CW.plan_run([cab(0), cab(600, 600.0, height: 720.0)]) }
    assert_raises(ArgumentError) { CW.plan_run([cab(0), cab(600, 600.0, depth: 350.0)]) }
  end

  def test_conversion_rejects_attached_hobs_before_changing_the_model
    model = Object.new
    cabinet = Object.new
    messages = []
    stamp = { 'category' => 'Base', 'front' => 'oven_housing',
              'countertop' => true, 'cooktop_model' => 'generic_hob_600' }
    # This model deliberately implements no mutation or operation API. A fitted
    # hob must be rejected before orientation, rebuild, selection, or cleanup.
    settings = lambda { |entity| entity.equal?(cabinet) ? stamp : {} }
    KitchenCrafter::Builder.stub(:settings_of, settings) do
      UI.stub(:messagebox, lambda { |message| messages << message }) do
        output = capture_io { assert_nil CW.make(model, [Object.new, cabinet]) }.first
        assert_match(/hob|cooktop/i, output)
      end
    end
    assert_equal 1, messages.length
    assert_match(/hob|cooktop/i, messages.first)
    assert_equal true, stamp['countertop']
  end

  def test_worktop_conversion_checks_legacy_sink_flags_and_hob_references
    [{ 'sink' => 'true' }, { 'fixture_model' => 'quartz_double_760' },
     { 'cooktop_model' => 'generic_hob_600' },
     { 'cooktop_model' => 'unknown_saved_hob' }].each do |stamp|
      assert_raises(ArgumentError) { CW.validate_worktop_conversion!(stamp) }
    end
    assert CW.validate_worktop_conversion!('sink' => 'false', 'cooktop_model' => '')
    assert CW.validate_worktop_conversion!({})
  end

  def test_slab_spec_copies_the_template_slab_envelope
    template = { front_y: -40.0, back_y: 600.0, bottom_z: 880.0, top_z: 900.0 }
    spec = CW.slab_spec(0.0, 3600.0, template)
    assert_equal 'Accessories', spec[:category]
    assert_equal :countertop, spec[:front]
    assert_equal 3600.0, spec[:width]
    assert_equal 640.0, spec[:height]
    assert_equal 20.0, spec[:depth]
  end

  def test_slab_opts_drop_cabinet_only_settings
    opts = CW.slab_opts(countertop: true, layout_worktop: true, upstand: true, hinge: 'left',
                        cooktop_model: 'generic_hob_600',
                        countertop_profile: 'bullnose', countertop_thickness: 30)
    assert_equal({ countertop_profile: 'bullnose', countertop_thickness: 30 }, opts)
  end
end

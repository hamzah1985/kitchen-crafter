require 'minitest/autorun'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'

class DiagnosticsTest < Minitest::Test
  def setup
    KitchenCrafter.reset_error_log!
  end

  def test_numeric_context_uses_the_live_log_error_call_site
    output = capture_io do
      log_error_from_first_site
      log_error_from_second_site
    end.first

    headings = output.lines.grep(/^\[Kitchen Crafter\]/)
    assert_equal 2, headings.length
    assert_match(/\[Kitchen Crafter\] diagnostics_test\.rb:\d+: RuntimeError: same error/, headings[0])
    assert_match(/\[Kitchen Crafter\] diagnostics_test\.rb:\d+: RuntimeError: same error/, headings[1])
    refute_includes output, 'builder.rb:1: RuntimeError: same error'

    locations = headings.map { |line| line[/diagnostics_test\.rb:\d+/] }
    refute_equal locations[0], locations[1],
                 'distinct call sites must not share one deduplication bucket'
  end

  def test_descriptive_context_keeps_its_label_and_adds_the_live_location
    output = capture_io do
      KitchenCrafter.log_error('catalog load', RuntimeError.new('descriptive error'))
    end.first

    assert_match(
      /\[Kitchen Crafter\] catalog load \(at diagnostics_test\.rb:\d+\): RuntimeError: descriptive error/,
      output
    )
  end

  def test_modifier_rescue_reports_the_original_swallow_call_site
    result = nil
    output = capture_io do
      result = [swallow_from_first_site, swallow_from_second_site]
    end.first

    assert_equal [:first, :second], result
    headings = output.lines.grep(/^\[Kitchen Crafter\]/)
    assert_equal 2, headings.length
    assert headings.all? { |line| line =~ /diagnostics_test\.rb:\d+/ }
    refute headings.any? { |line| line.include?('builder.rb:2') }

    locations = headings.map { |line| line[/diagnostics_test\.rb:\d+/] }
    refute_equal locations[0], locations[1],
                 'distinct swallow sites must not share one deduplication bucket'
  end

  def test_rescue_body_reports_the_original_report_rescue_call_site
    output = capture_io do
      report_from_rescue_body
    end.first

    assert_match(
      /\[Kitchen Crafter\] diagnostics_test\.rb:\d+: RuntimeError: rescue body error/,
      output
    )
    refute_includes output, 'builder.rb:3: RuntimeError: rescue body error'
  end

  private

  def log_error_from_first_site
    KitchenCrafter.log_error('builder.rb:1', RuntimeError.new('same error'))
  end

  def log_error_from_second_site
    KitchenCrafter.log_error('builder.rb:1', RuntimeError.new('same error'))
  end

  def swallow_from_first_site
    (raise 'same swallow error') rescue KitchenCrafter.swallow('builder.rb:2', :first)
  end

  def swallow_from_second_site
    (raise 'same swallow error') rescue KitchenCrafter.swallow('builder.rb:2', :second)
  end

  def report_from_rescue_body
    raise 'rescue body error'
  rescue StandardError
    KitchenCrafter.report_rescue('builder.rb:3')
  end
end

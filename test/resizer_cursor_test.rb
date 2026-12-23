require 'minitest/autorun'
$LOAD_PATH.unshift(File.expand_path('support', __dir__))
require_relative '../kitchen_crafter/builder'
require_relative '../kitchen_crafter/resizer'

module UI; end

class ResizerCursorTest < Minitest::Test
  def setup
    @platform_method = Sketchup.method(:platform) if Sketchup.respond_to?(:platform)
    @cursor_method = UI.method(:create_cursor) if UI.respond_to?(:create_cursor)
    @paths = []
    paths = @paths
    UI.define_singleton_method(:create_cursor) do |path, x, y|
      raise 'Wrong cursor hotspot' unless x == 16 && y == 16
      paths << path
      paths.length + 100
    end
    KitchenCrafter::Resizer.instance_variable_set(:@cursor_ids, {})
  end

  def teardown
    if @platform_method
      Sketchup.define_singleton_method(:platform, @platform_method)
    else
      Sketchup.singleton_class.send(:remove_method, :platform)
    end
    if @cursor_method
      UI.define_singleton_method(:create_cursor, @cursor_method)
    else
      UI.singleton_class.send(:remove_method, :create_cursor)
    end
    KitchenCrafter::Resizer.instance_variable_set(:@cursor_ids, {})
  end

  def test_platform_vectors_exist_and_native_cursor_ids_are_reused
    Sketchup.define_singleton_method(:platform) { :platform_win }
    2.times { assert_equal 101, KitchenCrafter::Resizer.cursor_id('cursor_resize_h.png') }
    assert_equal ['.svg'], @paths.map { |path| File.extname(path) }
    Sketchup.define_singleton_method(:platform) { :platform_osx }
    %w[h v d].each { |axis| KitchenCrafter::Resizer.cursor_id("cursor_resize_#{axis}.png") }
    assert_equal ['.svg', '.pdf', '.pdf', '.pdf'], @paths.map { |path| File.extname(path) }
    @paths.each { |path| assert File.file?(path) }
  end

  def test_vector_failure_uses_the_existing_png_fallback
    Sketchup.define_singleton_method(:platform) { :platform_win }
    paths = @paths
    UI.define_singleton_method(:create_cursor) do |path, _x, _y|
      paths << path
      raise ArgumentError, 'Vector unsupported by host' if File.extname(path) == '.svg'
      123
    end
    capture_io { assert_equal 123, KitchenCrafter::Resizer.cursor_id('cursor_resize_h.png') }
    assert_equal ['.svg', '.png'], @paths.map { |path| File.extname(path) }
  end
end

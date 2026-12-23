require 'minitest/autorun'

class ThumbnailerFinishTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__).freeze
  SOURCE = File.read(
    File.join(ROOT, 'kitchen_crafter', 'thumbnailer.rb'), encoding: 'UTF-8'
  ).freeze

  def test_both_thumbnail_paths_use_the_saved_finish_pipeline
    assert_equal 2, SOURCE.scan(/defn = build_with_finishes\(/).length,
                 'generate_all and generate_one must both use the shared builder'
    assert_includes SOURCE, 'Main.apply_configured_finish_slots(definition, model, build_opts, active_finish)'
    assert_includes SOURCE, 'Builder.tag_opencutlist_materials(definition)'
  end

  def test_thumbnail_applies_finish_slots_before_tagging_final_materials
    finish_at = SOURCE.index(
      'Main.apply_configured_finish_slots(definition, model, build_opts, active_finish)'
    )
    tag_at = SOURCE.index('Builder.tag_opencutlist_materials(definition)')

    refute_nil finish_at
    refute_nil tag_at
    assert_operator finish_at, :<, tag_at
  end
end

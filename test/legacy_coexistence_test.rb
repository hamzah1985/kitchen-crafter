require 'minitest/autorun'
require 'fileutils'
require 'tmpdir'
require 'json'
require 'open3'
require 'rbconfig'

class LegacyCoexistenceTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)

  def setup
    @scratch = Dir.mktmpdir('kc-legacy-coexistence-')
    @legacy = File.join(@scratch, 'KitchenCabinetStudioData')
    @current = File.join(@scratch, 'profile', 'KitchenCrafterData')
    FileUtils.mkdir_p(File.join(@legacy, 'thumbs'))
    File.write(File.join(@legacy, 'user_presets.json'), '[{"name":"Studio preset"}]')
    File.write(File.join(@legacy, 'thumbs', 'preview.png'), 'existing thumbnail')
  end

  def teardown
    path = File.realpath(@scratch)
    root = File.realpath(Dir.tmpdir)
    raise 'Unexpected fixture cleanup path' unless
      path.start_with?(root + File::SEPARATOR) &&
      File.basename(path).start_with?('kc-legacy-coexistence-')
    FileUtils.remove_entry(path)
  end

  def bootstrap
    program = <<-RUBY
      module KitchenCrafter
        def self.log_error(context, error)
          warn "\#{context}: \#{error.message}"
        end
      end
      require #{File.join(ROOT, 'kitchen_crafter', 'user_data.rb').inspect}
      selected = KitchenCrafter::UserData.directory
      KitchenCrafter::UserData.migrate(ENV.fetch('KC_LEGACY_FIXTURE'),
        File.join(ENV.fetch('KC_LEGACY_FIXTURE'), 'extension'), selected)
      puts JSON.generate('selected' => selected)
    RUBY
    output, errors, status = Open3.capture3(
      { 'KC_LEGACY_FIXTURE' => @scratch, 'LOCALAPPDATA' => File.join(@scratch, 'profile'),
        'APPDATA' => File.join(@scratch, 'profile') }, RbConfig.ruby,
      '-rjson', '-rfileutils', '-rtmpdir', '-', stdin_data: program
    )
    assert status.success?, errors
    JSON.parse(output)['selected']
  end

  def test_first_crafter_start_copies_presets_and_thumbnails_without_moving_studio
    assert_equal @current.tr('\\', '/'), bootstrap.tr('\\', '/')
    %w[user_presets.json thumbs/preview.png].each do |relative|
      assert_equal File.read(File.join(@legacy, relative)),
                   File.read(File.join(@current, relative))
    end
    File.write(File.join(@current, 'user_presets.json'), '[]')
    assert_equal '[{"name":"Studio preset"}]',
                 File.read(File.join(@legacy, 'user_presets.json'))
  end

  def test_existing_crafter_data_is_authoritative_on_every_start
    FileUtils.mkdir_p(@current)
    File.write(File.join(@current, 'user_presets.json'), '[{"name":"Crafter preset"}]')
    2.times { bootstrap }
    assert_equal '[{"name":"Crafter preset"}]',
                 File.read(File.join(@current, 'user_presets.json'))
    assert File.directory?(@legacy)
    assert File.exist?(File.join(@current, 'thumbs', 'preview.png'))
    File.delete(File.join(@current, 'thumbs', 'preview.png'))
    bootstrap
    refute File.exist?(File.join(@current, 'thumbs', 'preview.png')),
           'a completed migration must not resurrect a thumbnail the user deleted'
  end

  def test_dialog_preferences_and_write_fallbacks_do_not_share_studio_storage
    main = File.read(File.join(ROOT, 'kitchen_crafter', 'main.rb'))
    exporter = File.read(File.join(ROOT, 'kitchen_crafter', 'exporter.rb'))
    assert_includes main, "preferences_key: 'com.kitchencrafter.panel'"
    assert_includes exporter, "preferences_key: 'com.kitchencrafter.export'"
    refute_match(/candidates\s*=\s*\[[^\]]*\blegacy\b/m, main)
  end
end

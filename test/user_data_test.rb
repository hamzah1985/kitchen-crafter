require 'minitest/autorun'
require 'minitest/mock'
require 'tmpdir'
require 'fileutils'
require_relative '../kitchen_crafter/user_data'

class UserDataTest < Minitest::Test
  def setup
    @scratch = Dir.mktmpdir('kc-user-data-')
    @plugins = File.join(@scratch, 'Plugins')
    @installed = File.join(@plugins, 'KitchenCrafterData')
    @destination = File.join(@scratch, 'profile', 'KitchenCrafterData')
    @module_dir = File.join(@plugins, 'kitchen_crafter')
    [@installed, @destination, @module_dir].each { |path| FileUtils.mkdir_p(path) }
  end

  def teardown
    path = File.realpath(@scratch)
    raise 'Unexpected fixture path' unless File.basename(path).start_with?('kc-user-data-')

    FileUtils.remove_entry(path)
  end

  def write(root, relative, content)
    path = File.join(root, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, content)
  end

  def test_migration_copies_all_assets_once_and_preserves_existing_data_and_sources
    write(@installed, 'user_presets.json', '["installed"]')
    write(@installed, 'textures/finish.png', 'texture')
    write(@installed, 'thumbs_generated/generation.log', 'log')
    write(@module_dir, 'user_presets.json', '["old support file"]')
    write(@module_dir, 'thumbs/user_1_2.png', 'preset image')
    write(@destination, 'user_presets.json', '["profile"]')

    KitchenCrafter::UserData.migrate(@plugins, @module_dir, @destination)

    assert_equal '["profile"]', File.read(File.join(@destination, 'user_presets.json'))
    assert_equal 'texture', File.read(File.join(@destination, 'textures/finish.png'))
    assert_equal 'log', File.read(File.join(@destination, 'thumbs_generated/generation.log'))
    assert_equal 'preset image', File.read(File.join(@destination, 'thumbs/user_1_2.png'))
    assert_equal '["installed"]', File.read(File.join(@installed, 'user_presets.json'))
    assert_equal '["old support file"]', File.read(File.join(@module_dir, 'user_presets.json'))

    File.delete(File.join(@destination, 'textures/finish.png'))
    KitchenCrafter::UserData.migrate(@plugins, @module_dir, @destination)
    refute File.exist?(File.join(@destination, 'textures/finish.png'))
    assert File.file?(File.join(@installed, 'textures/finish.png'))
  end

  def test_current_installed_store_takes_precedence_over_studio
    studio = File.join(@plugins, 'KitchenCabinetStudioData')
    write(studio, 'user_presets.json', '["studio"]')
    write(@installed, 'user_presets.json', '["crafter"]')
    KitchenCrafter::UserData.migrate(@plugins, @module_dir, @destination)
    assert_equal '["crafter"]', File.read(File.join(@destination, 'user_presets.json'))
    assert_equal '["studio"]', File.read(File.join(studio, 'user_presets.json'))
  end

  def test_no_old_data_does_not_prevent_a_later_real_migration
    Dir.rmdir(@installed)
    KitchenCrafter::UserData.migrate(@plugins, @module_dir, @destination)
    assert_empty Dir.glob(File.join(@destination, '.plugins-data-copied-*'))
    write(@installed, 'textures/later.png', 'later import')
    KitchenCrafter::UserData.migrate(@plugins, @module_dir, @destination)
    assert_equal 'later import', File.read(File.join(@destination, 'textures/later.png'))
  end

  def test_different_sketchup_versions_each_migrate_only_once
    other_plugins = File.join(@scratch, 'Other SketchUp', 'Plugins')
    other_store = File.join(other_plugins, 'KitchenCrafterData')
    write(@installed, 'textures/old.png', 'old asset')
    write(other_store, 'textures/other.png', 'other asset')
    KitchenCrafter::UserData.migrate(@plugins, @module_dir, @destination)
    KitchenCrafter::UserData.migrate(other_plugins, @module_dir, @destination)
    File.delete(File.join(@destination, 'textures/old.png'))
    KitchenCrafter::UserData.migrate(@plugins, @module_dir, @destination)
    refute File.exist?(File.join(@destination, 'textures/old.png'))
    assert_equal 2, Dir.glob(File.join(@destination, '.plugins-data-copied-*')).length
  end
end

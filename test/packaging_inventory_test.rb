require 'minitest/autorun'
require 'fileutils'
require 'open3'
require 'tmpdir'

class PackagingInventoryTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__).freeze
  EXCLUDED_FILE_PATTERNS = [
    '*-HamzahPC*', '*.bak', '*.bak_bugfix*', '_kc_viewer*_snapshot*'
  ].freeze
  EXCLUDED_DIRECTORIES = %w[backups test KitchenCrafterData].freeze
  EXCLUDED_DIRECTORY_PATTERNS = ['_pre_K_backup_*'].freeze

  def test_archive_verifier_excludes_every_non_source_path
    excluded = [
      'kitchen_crafter/runtime-HamzahPC.rb',
      'kitchen_crafter/runtime.rb.bak',
      'kitchen_crafter/builder.rb.bak_bugfix12',
      'kitchen_crafter/html/_kc_viewer8_snapshot_20260830.js',
      'kitchen_crafter/backups/old.rb',
      'kitchen_crafter/test/spec.rb',
      'kitchen_crafter/KitchenCrafterData/user.json',
      'kitchen_crafter/icons/_pre_K_backup_20260823/icon_24.png'
    ]
    script = [
      'import sys',
      'sys.path.insert(0, sys.argv[1])',
      'import verify_rbz as verifier',
      'excluded = [verifier.excluded_source(verifier.ROOT / item) for item in sys.argv[2:-1]]',
      'normal = verifier.excluded_source(verifier.ROOT / sys.argv[-1])',
      'if not (all(excluded) and not normal): raise SystemExit(1)'
    ].join("\n")

    _output, error, status = Open3.capture3(
      { 'PYTHONDONTWRITEBYTECODE' => '1' },
      working_python, '-c', script, ROOT, *excluded,
      'kitchen_crafter/runtime.rb'
    )

    assert status.success?, "verify_rbz exclusion behavior failed: #{error}"
  end

  def test_release_verifier_accepts_plain_source_and_refuses_encoded_or_stale_ruby
    output, error, status = Open3.capture3(
      { 'PYTHONDONTWRITEBYTECODE' => '1' }, working_python,
      File.join(ROOT, 'test', 'verify_plain_package_test.py')
    )
    assert status.success?, "plain-source package regressions failed: #{output}\n#{error}"
    build = File.read(File.join(ROOT, 'build_rbz.sh'), encoding: 'UTF-8')
    refute_match(/ruby\s+"\$ROOT\/obfuscate\.rb"/, build)
  end

  def test_build_preflight_and_staging_use_the_complete_inventory
    build = File.read(File.join(ROOT, 'build_rbz.sh'), encoding: 'UTF-8')
    preflight = build[/Running packaging preflight.*?"\$PYTHON"/m].to_s
    refute_empty preflight
    EXCLUDED_DIRECTORIES.each do |directory|
      assert_includes preflight, "-name '#{directory}'",
                      "preflight must prune #{directory}"
    end
    EXCLUDED_FILE_PATTERNS.each do |pattern|
      assert_includes preflight, "! -name '#{pattern}'",
                      "preflight must skip #{pattern}"
      assert_match(
        /find "\$TMP" -type f -name '#{Regexp.escape(pattern)}' -delete/,
        build,
        "staging must delete #{pattern}"
      )
    end
    assert_includes build, "find \"$ROOT/$FOLDER\" -type f -name '*-HamzahPC*' -print0",
                    'conflict-copy forks must still receive a parseability check'
    EXCLUDED_DIRECTORIES.each do |directory|
      assert_match(/find "\$TMP[^\n]*-name '#{directory}'[^\n]*-exec rm -rf/, build,
                   "staging must remove #{directory}")
    end
    EXCLUDED_DIRECTORY_PATTERNS.each do |pattern|
      assert_includes preflight, "-name '#{pattern}'",
                      "preflight must prune #{pattern}"
      assert_match(/find "\$TMP" -type d -name '#{Regexp.escape(pattern)}'[^\n]*-exec rm -rf/,
                   build, "staging must remove #{pattern}")
    end
  end

  def test_build_uses_the_local_release_metadata_tool
    version_tool = File.join(ROOT, 'scripts', 'version.rb')
    assert File.file?(version_tool), 'the independent checkout needs its local version tool'

    build = File.read(File.join(ROOT, 'build_rbz.sh'), encoding: 'UTF-8')
    assert_includes build, 'VERSIONS="$ROOT/scripts/version.rb"'
    assert_includes build, 'ruby "$VERSIONS" bump-build "$KEY"'

    _output, error, status = Open3.capture3('ruby', version_tool, 'check', 'kitchen_crafter')
    assert status.success?, "version metadata check failed: #{error}"
  end

  def test_first_publish_bootstraps_a_missing_release_ledger
    Dir.mktmpdir('kcs-version-root') do |root|
      scripts = File.join(root, 'scripts')
      html = File.join(root, 'kitchen_crafter', 'html')
      FileUtils.mkdir_p(scripts)
      FileUtils.mkdir_p(html)
      FileUtils.cp(File.join(ROOT, 'scripts', 'version.rb'), scripts)
      FileUtils.cp(File.join(ROOT, 'kitchen_crafter.rb'), root)
      %w[dialog.html export_dialog.html app.js].each do |name|
        FileUtils.cp(File.join(ROOT, 'kitchen_crafter', 'html', name), html)
      end

      version_tool = File.join(scripts, 'version.rb')
      ledger = File.join(scripts, 'released', 'kitchen_crafter.txt')
      refute File.exist?(ledger)
      source = File.read(File.join(ROOT, 'kitchen_crafter.rb'), encoding: 'UTF-8')
      version = source[/VERSION\s*=\s*'([^']+)'/, 1]
      build = source[/BUILD\s*=\s*(\d+)/, 1]

      _output, error, status = Open3.capture3(
        'ruby', version_tool, 'publish', 'kitchen_crafter'
      )

      assert status.success?, "first publish failed: #{error}"
      assert File.file?(ledger), 'first publish did not create the release ledger'
      assert_includes File.read(ledger, encoding: 'UTF-8'), "#{version}\t#{build}\t"
    end
  end

  def test_rubocop_ignores_every_packaging_exclusion
    config = File.read(File.join(ROOT, '.rubocop.yml'), encoding: 'UTF-8')
    EXCLUDED_FILE_PATTERNS.each do |pattern|
      assert_match(/^\s+- '\*\*\/#{Regexp.escape(pattern)}'$/, config)
    end
    EXCLUDED_DIRECTORIES.each do |directory|
      assert_match(/^\s+- '(?:\*\*\/)?#{directory}\/\*\*\/\*'$/, config)
    end
    EXCLUDED_DIRECTORY_PATTERNS.each do |pattern|
      assert_match(/^\s+- '\*\*\/#{Regexp.escape(pattern)}'$/, config)
    end
  end

  private

  def working_python
    @working_python ||= %w[python3 python py].detect do |candidate|
      begin
        _output, _error, status = Open3.capture3(candidate, '-c', 'import sys')
        status.success?
      rescue Errno::ENOENT
        false
      end
    end
    raise 'No working Python interpreter found (tried python3, python, py).' unless
      @working_python

    @working_python
  end

  def write_fixture(root, relative, content)
    path = File.join(root, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.open(path, 'wb') { |file| file.write(content) }
  end
end

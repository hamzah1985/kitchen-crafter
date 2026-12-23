# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
require 'fileutils'
require 'tmpdir'
require 'digest/sha2'
require 'json'
require 'tempfile'

module KitchenCrafter
  # Persistent files belong to the user profile, never the installed Plugins
  # tree. Old stores are read once and copied; neither Studio nor Crafter data
  # is moved, deleted, or overwritten by migration.
  module UserData
    def self.json_path(name)
      unless name.to_s =~ /\A[a-z0-9_]+\.json\z/
        raise ArgumentError, 'Invalid user data filename.'
      end
      path = File.join(directory, name)
      raise IOError, 'User data files cannot be symbolic links.' if File.symlink?(path)
      path
    end

    def self.read_json(name, fallback)
      path = json_path(name)
      return fallback unless File.exist?(path)
      raise IOError, 'User data file is too large.' if File.size(path) > 2 * 1024 * 1024
      JSON.parse(File.read(path, encoding: 'UTF-8'))
    end

    def self.with_library_lock(path)
      File.open("#{path}.lock", 'a+b') do |lock|
        raise IOError, 'Could not lock the library for editing.' unless lock.flock(File::LOCK_EX)
        yield
      end
    end

    def self.write_json(name, value)
      path = json_path(name)
      temporary = Tempfile.new(['.kcs-user-', '.tmp'], File.dirname(path))
      temporary.binmode
      temporary.write(JSON.pretty_generate(value))
      temporary.flush
      begin
        temporary.fsync
      rescue SystemCallError, IOError => error
        KitchenCrafter.log_error('user data flush', error)
      end
      temporary.close
      File.rename(temporary.path, path)
      true
    ensure
      temporary.close! if temporary
    end

    def self.directory
      home = Dir.home
      candidates = if RUBY_PLATFORM =~ /darwin/i
                     [File.join(home, 'Library', 'Application Support', 'KitchenCrafterData')]
                   else
                     [ENV['LOCALAPPDATA'], ENV['APPDATA']].compact.reject(&:empty?).map do |base|
                       File.join(base, 'KitchenCrafterData')
                     end
                   end
      candidates << File.join(home, '.kitchencrafterdata')
      candidates.uniq.each do |path|
        begin
          FileUtils.mkdir_p(path)
          probe = File.join(path, ".write-test-#{Process.pid}-#{Thread.current.object_id}")
          File.open(probe, 'wb') { |file| file.write('ok') }
          File.delete(probe)
          return File.expand_path(path)
        rescue StandardError => e
          KitchenCrafter.log_error('user data directory', e)
        end
      end
      raise IOError, 'Kitchen Crafter cannot create a writable user data folder.'
    end

    def self.legacy_directories(plugins_dir)
      return [] unless plugins_dir && File.directory?(plugins_dir)

      %w[KitchenCrafterData KitchenCabinetStudioData].map do |name|
        File.join(plugins_dir, name)
      end
    end

    def self.copy_missing(source, destination)
      return unless File.directory?(source)
      raise IOError, 'A legacy data folder cannot be a symbolic link.' if File.symlink?(source)

      root = File.realpath(source)
      Dir.glob(File.join(source, '*'), File::FNM_DOTMATCH).each do |path|
        next if %w[. ..].include?(File.basename(path))
        next if File.symlink?(path)

        real = File.realpath(path)
        next unless real.start_with?(root + File::SEPARATOR)

        target = File.join(destination, File.basename(path))
        next if File.symlink?(target)

        if File.directory?(path)
          FileUtils.mkdir_p(target)
          copy_missing(path, target)
        elsif File.file?(path) && !File.exist?(target)
          FileUtils.copy_file(path, target)
        end
      end
    end

    def self.migrate(plugins_dir, module_dir, destination)
      return unless plugins_dir && File.directory?(plugins_dir)

      identity = File.expand_path(plugins_dir).tr('\\', '/')
      identity = identity.downcase if RUBY_PLATFORM =~ /mswin|mingw|cygwin/i
      token = Digest::SHA256.hexdigest(identity)[0, 16]
      marker = File.join(destination, ".plugins-data-copied-v1-#{token}")
      marker_text = "Legacy files copied from #{File.expand_path(plugins_dir)}; originals preserved.\n"
      return if File.file?(marker) && File.read(marker, encoding: 'UTF-8') == marker_text

      stores = legacy_directories(plugins_dir)
      # The current-name store is authoritative if both installed extensions
      # coexist; do not merge two different preset databases.
      source = stores.find { |path| File.directory?(path) }
      copy_missing(source, destination) if source
      presets = File.join(module_dir, 'user_presets.json')
      target = File.join(destination, 'user_presets.json')
      if File.file?(presets) && !File.symlink?(presets) && !File.exist?(target)
        FileUtils.copy_file(presets, target)
      end
      thumbs = File.join(destination, 'thumbs')
      FileUtils.mkdir_p(thumbs)
      Dir.glob(File.join(module_dir, 'thumbs', 'user_*.png')).each do |path|
        target = File.join(thumbs, File.basename(path))
        next if File.symlink?(path) || File.exist?(target)

        FileUtils.copy_file(path, target)
      end
      # A source-tree test or first install with no old files must not mark a
      # migration complete and prevent a later real installed store import.
      old_thumbs = Dir.glob(File.join(module_dir, 'thumbs', 'user_*.png'))
      if source || File.file?(presets) || !old_thumbs.empty?
        File.open(marker, 'wb') { |file| file.write(marker_text) }
      end
    rescue StandardError => e
      KitchenCrafter.log_error('user data migration', e)
      # No marker on failure: the next session retries missing files.
    end
  end
end

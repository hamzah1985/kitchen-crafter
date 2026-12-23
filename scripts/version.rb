#!/usr/bin/env ruby
# frozen_string_literal: true

# Kitchen Crafter release metadata tool.
#
# VERSION identifies an Extension Warehouse release. BUILD identifies one
# exact source/package build and increases on every build. This checkout is
# independently movable, so the tool lives with the plugin rather than relying
# on a sibling directory that may not be present on another machine.

require 'date'
require 'fileutils'

ROOT = File.expand_path('..', __dir__).freeze
LOADER = File.join(ROOT, 'kitchen_crafter.rb').freeze
LEDGER = File.join(__dir__, 'released', 'kitchen_crafter.txt').freeze
MIRRORS = [
  File.join(ROOT, 'kitchen_crafter', 'html', 'dialog.html'),
  File.join(ROOT, 'kitchen_crafter', 'html', 'export_dialog.html'),
  File.join(ROOT, 'kitchen_crafter', 'html', 'app.js')
].freeze
CACHE_BUSTER_ASSETS = %w[
  style.css navigation_ux.css workflow_ux.css compact_ui.css
  compact_builders.css compact_plan.css freeform_scene.js app.js
  compact_builders.js compact_plan.js compact_ui.js
  export_style.css export_ux.css export_app.js
  length_inputs.css length_inputs.js kitchen_sets.css kitchen_sets.js
].freeze
SEMVER = /\A\d+\.\d+\.\d+\z/.freeze
LITERAL = /'[^']*'|"[^"]*"|\d+/.freeze

def read_text(path)
  File.read(path, encoding: 'UTF-8')
end

def read_lines(path)
  File.readlines(path, encoding: 'UTF-8')
end

def constant_index(lines, name)
  lines.index { |line| line =~ /^\s*#{Regexp.escape(name)}\s*=/ }
end

def read_constant(path, name)
  abort("version.rb: missing #{path}") unless File.file?(path)

  lines = read_lines(path)
  index = constant_index(lines, name)
  abort("version.rb: #{name} not found in #{path}") if index.nil?

  match = lines[index].split('=', 2)[1].to_s.match(LITERAL)
  abort("version.rb: could not read #{name} from #{path}") if match.nil?

  value = match[0]
  value.start_with?('"', "'") ? value[1...-1] : value
end

def write_constant(path, name, value)
  lines = read_lines(path)
  index = constant_index(lines, name)
  abort("version.rb: #{name} not found in #{path}") if index.nil?

  lines[index] = lines[index].sub(/(=\s*)(?:'[^']*'|"[^"]*"|\d+)/) do
    old = Regexp.last_match(0)
    quote = old.include?("'") ? "'" : (old.include?('"') ? '"' : '')
    "#{Regexp.last_match(1)}#{quote}#{value}#{quote}"
  end
  File.open(path, 'wb') { |file| file.write(lines.join.encode('UTF-8')) }
end

def state
  {
    :version => read_constant(LOADER, 'VERSION'),
    :build => read_constant(LOADER, 'BUILD')
  }
end

def mirror_content(content, version, build)
  updated = content.gsub(/v\d+\.\d+\.\d+-b\d+/, "v#{version}-b#{build}")
  updated = updated.gsub(/v=\d+\.\d+\.\d+-b\d+/, "v=#{version}-b#{build}")
  updated.gsub(/Kitchen Crafter v\d+\.\d+\.\d+ \(build \d+\)/,
               "Kitchen Crafter v#{version} (build #{build})")
end

def apply_asset_cache_busters(content, version, build)
  token = "v=#{version}-b#{build}"
  CACHE_BUSTER_ASSETS.each do |asset|
    pattern = /#{Regexp.escape(asset)}(?:\?v=[^\"'\s>]+)?/
    content = content.gsub(pattern, "#{asset}?#{token}")
  end
  content
end

def apply_mirrors(version, build)
  MIRRORS.each do |path|
    next unless File.file?(path)

    content = read_text(path)
    updated = mirror_content(content, version, build)
    updated = apply_asset_cache_busters(updated, version, build) if
      path.end_with?('.html')
    if path.end_with?('dialog.html')
      updated = updated.gsub(/>B\d+<\/button>/, ">B#{build}</button>")
    end
    next if updated == content

    File.open(path, 'wb') { |file| file.write(updated.encode('UTF-8')) }
  end
end

def metadata_problems
  current = state
  problems = []
  problems << "VERSION #{current[:version].inspect} is not plain semver X.Y.Z" unless
    current[:version] =~ SEMVER
  problems << "BUILD #{current[:build].inspect} is not a positive integer" unless
    current[:build] =~ /\A[1-9]\d*\z/

  registrar = read_text(LOADER)
  problems << 'kitchen_crafter.rb: extension.version must be VERSION' unless
    registrar =~ /^\s*extension\.version\s*=\s*VERSION\s*$/

  tokens = [
    "v#{current[:version]}-b#{current[:build]}",
    "v=#{current[:version]}-b#{current[:build]}",
    "Kitchen Crafter v#{current[:version]} (build #{current[:build]})"
  ]
  MIRRORS.each do |path|
    if !File.file?(path)
      problems << "mirror target missing: #{path}"
    elsif tokens.none? { |token| read_text(path).include?(token) }
      problems << "mirror #{path} is missing the current version/build token"
    end
  end
  problems
end

def require_clean!
  problems = metadata_problems
  return if problems.empty?

  problems.each { |problem| warn "  #{problem}" }
  abort('version.rb: kitchen_crafter failed metadata validation')
end

def published_versions(required = false)
  unless File.file?(LEDGER)
    abort("version.rb: release ledger missing: #{LEDGER}") if required
    return []
  end

  read_lines(LEDGER).map { |line| line.split("\t", 2).first.to_s.strip }
                   .reject { |version| version.empty? || version.start_with?('#') }
end

def command_get(field)
  current = state
  case field.to_s
  when 'version' then puts current[:version]
  when 'build' then puts current[:build]
  when 'tag' then puts "v#{current[:version]}+#{current[:build]}"
  else abort('usage: version.rb get kitchen_crafter <version|build|tag>')
  end
end

def command_show
  current = state
  puts "Kitchen Crafter #{current[:version]} (build #{current[:build]})"
end

def command_check
  problems = metadata_problems
  if problems.empty?
    puts 'version.rb: kitchen_crafter is clean'
  else
    problems.each { |problem| puts "  #{problem}" }
    exit 1
  end
end

def command_bump_build
  require_clean!
  current = state
  next_build = current[:build].to_i + 1
  write_constant(LOADER, 'BUILD', next_build)
  apply_mirrors(current[:version], next_build)
  puts "Kitchen Crafter: build #{current[:build]} -> #{next_build}"
end

def command_bump_version(part)
  require_clean!
  current = state
  major, minor, patch = current[:version].split('.').map(&:to_i)
  case part.to_s
  when 'major' then major, minor, patch = major + 1, 0, 0
  when 'minor' then minor, patch = minor + 1, 0
  when 'patch' then patch += 1
  else abort('usage: version.rb bump kitchen_crafter <major|minor|patch>')
  end
  next_version = [major, minor, patch].join('.')
  abort("version.rb: #{next_version} is already published") if
    published_versions(true).include?(next_version)

  next_build = current[:build].to_i + 1
  write_constant(LOADER, 'VERSION', next_version)
  write_constant(LOADER, 'BUILD', next_build)
  apply_mirrors(next_version, next_build)
  puts "Kitchen Crafter: #{current[:version]} -> #{next_version} (build #{next_build})"
end

def command_gate
  require_clean!
  current = state
  # A fresh checkout has no release ledger yet. The first publish is allowed
  # to pass the gate; command_publish creates the ledger after this check.
  if published_versions.include?(current[:version])
    abort("version.rb: #{current[:version]} is already published; bump the version first")
  end
  puts "version.rb: #{current[:version]} (build #{current[:build]}) is clear to publish"
end

def command_publish
  command_gate
  current = state
  FileUtils.mkdir_p(File.dirname(LEDGER)) unless Dir.exist?(File.dirname(LEDGER))
  File.open(LEDGER, 'ab') do |file|
    file.write("# version\tbuild\tdate\n") if File.zero?(LEDGER)
    file.write([current[:version], current[:build], Date.today.iso8601].join("\t"))
    file.write("\n")
  end
  puts "version.rb: recorded #{current[:version]} build #{current[:build]}"
end

command = ARGV.shift
key = ARGV.shift
abort('usage: version.rb show|get|check|bump-build|bump|gate|publish kitchen_crafter') if
  key && key != 'kitchen_crafter' && command != 'check'

case command
when 'show' then command_show
when 'get' then command_get(ARGV.shift || 'version')
when 'check' then command_check
when 'bump-build' then command_bump_build
when 'bump' then command_bump_version(ARGV.shift || 'patch')
when 'gate' then command_gate
when 'publish' then command_publish
else abort('usage: version.rb show|get|check|bump-build|bump|gate|publish kitchen_crafter')
end

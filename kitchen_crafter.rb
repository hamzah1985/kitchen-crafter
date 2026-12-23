# Copyright © 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter — SketchUp Extension.

require 'sketchup'
require 'extensions'

module KitchenCrafter
  # Ruby 2.2 on Windows can give __dir__ the wrong encoding when the plugin
  # lives below a non-ASCII user or OneDrive path. Work on a duplicate so the
  # magic constant itself is never mutated.
  PLUGIN_ROOT = File.expand_path(
    __dir__.dup.force_encoding(::Encoding::UTF_8)
  ).freeze
  # Plain semver, unique per Warehouse upload — never publish the same one
  # twice. BUILD is an integer bumped on EVERY build and never appears in
  # extension.version. Both are driven by scripts/version.rb.
  VERSION = '1.0.3'
  BUILD = 330

  unless defined?(@loaded) && @loaded
    extension = SketchupExtension.new(
      'Kitchen Crafter',
      File.join(PLUGIN_ROOT, 'kitchen_crafter', 'main')
    )
    extension.description = 'Design realistic, configurable kitchen cabinets and produce presentation and manufacturing documentation.'
    # Plain semver only — Extension Warehouse review compares this string to the
    # version typed into the listing form; any suffix reads as a mismatch.
    extension.version     = VERSION
    extension.creator     = 'Bogdan Demchenko'
    extension.copyright   = '© 2026 Bogdan Demchenko'

    Sketchup.register_extension(extension, true)
    @loaded = true
  end
end

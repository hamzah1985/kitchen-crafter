require 'minitest/autorun'
require 'minitest/mock'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/island_builder'
require 'kitchen_crafter/layout_contract'
require 'kitchen_crafter/layout_recipe'
require 'kitchen_crafter/layout_migration'
require 'kitchen_crafter/layout_builder'
require 'kitchen_crafter/layout_planner'
require 'kitchen_crafter/freeform_scene'
require 'kitchen_crafter/freeform_builder'
require 'kitchen_crafter/resizer'
require 'kitchen_crafter/native_context_menu'

module KitchenCrafter
  module Main
    def self.open_managed_module_editor(*); end
  end
end unless defined?(KitchenCrafter::Main)

IDYES = 6 unless defined?(IDYES)
MB_YESNO = 4 unless defined?(MB_YESNO)
module UI
  def self.messagebox(*_args)
    0
  end
end unless defined?(UI)

class NativeContextMenuTest < Minitest::Test
  Menu = KitchenCrafter::NativeContextMenu
  IslandBuilder = KitchenCrafter::IslandBuilder
  Menu.const_set(:MF_UNCHECKED, 0) unless Menu.const_defined?(:MF_UNCHECKED, false)
  Menu.const_set(:MF_CHECKED, 1) unless Menu.const_defined?(:MF_CHECKED, false)
  Menu.const_set(:MF_GRAYED, 2) unless Menu.const_defined?(:MF_GRAYED, false)

  class FakeMenu
    attr_reader :labels, :children, :items

    def initialize
      @labels = []
      @children = []
      @items = []
    end

    def add_item(label, &block)
      @labels << label
      item = { label: label, action: block, validation: nil }
      @items << item
      item
    end

    def add_submenu(label)
      child = self.class.new
      @labels << label
      @children << child
      child
    end

    def add_separator
      @labels << :separator
    end

    def all_labels
      @labels + @children.flat_map(&:all_labels)
    end

    def set_validation_proc(item, &block)
      item[:validation] = block
    end

    def find_item(label)
      @items.detect { |item| item[:label].to_s == label.to_s } ||
        @children.map { |child| child.find_item(label) }.compact.first
    end
  end

  class FakeInstance
    attr_accessor :name

    def initialize(name = '')
      @name = name
      @attributes = {}
    end

    def set_attribute(dictionary, key, value)
      (@attributes[dictionary] ||= {})[key] = value
    end

    def get_attribute(dictionary, key, fallback = nil)
      (@attributes[dictionary] || {}).fetch(key, fallback)
    end
  end

  class FakeDefinition
    def initialize(attributes)
      @attributes = attributes
    end

    def attribute_dictionary(dictionary)
      dictionary == KitchenCrafter::Builder::ADICT ? @attributes : nil
    end
  end

  class FakeResizableInstance < Sketchup::ComponentInstance
    def initialize(attributes)
      @definition = FakeDefinition.new(attributes)
    end

    def definition
      @definition
    end

    def transformation
      Geom::Transformation.axes(
        Geom::Point3d.new(0, 0, 0),
        Geom::Vector3d.new(1, 0, 0),
        Geom::Vector3d.new(0, 1, 0),
        Geom::Vector3d.new(0, 0, 1)
      )
    end
  end

  class FakeSelectionModel
    attr_reader :selection

    def initialize(*entities)
      @selection = entities
    end
  end

  class FakeStandaloneInstance
    attr_accessor :name

    def initialize(attributes)
      @name = 'Standalone cabinet'
      @definition = FakeDefinition.new(attributes)
      @instance_attributes = {}
    end

    def definition
      @definition
    end

    def attribute_dictionary(dictionary)
      @instance_attributes[dictionary]
    end

    def set_attribute(dictionary, key, value)
      (@instance_attributes[dictionary] ||= {})[key] = value
    end

    def get_attribute(dictionary, key, fallback = nil)
      (@instance_attributes[dictionary] || {}).fetch(key, fallback)
    end
  end

  def base_entry(id, position = nil)
    entry = {
      'id' => id, 'run_id' => 'A', 'level' => 'base',
      'kind' => 'storage', 'front' => 'door',
      'width_mm' => 600.0, 'height_mm' => 880.0, 'depth_mm' => 619.0,
      'drawers' => 0, 'shelves' => 1
    }
    entry['position_mm'] = position unless position.nil?
    entry
  end

  def auto_document
    left = base_entry('A1')
    right = base_entry('A2')
    {
      'modules' => [left, right],
      'runs' => [{
        'id' => 'A',
        'levels' => {
          'base' => { 'module_ids_start_to_end' => %w[A1 A2] }
        }
      }],
      'build_settings' => {
        'resolved_dimensions' => { 'front_thickness_mm' => 19.0 }
      }
    }
  end

  def island_document
    recipe = IslandBuilder.default_recipe
    recipe['body_height'] = 820
    recipe['modules'][0]['sink_model'] = 'apron_ceramic'
    recipe['modules'][1].merge!(
      'front' => 'oven_housing',
      'appliance_model' => 'generic_oven_600',
      'cooktop_model' => 'generic_hob_600',
      'doors' => 'single'
    )
    recipe['modules'][3]['front'] = 'under_counter_fridge'
    IslandBuilder.normalize(recipe)
  end

  def test_the_native_context_menu_hangs_everything_off_one_named_submenu
    # SketchUp's context menu is shared with every other extension. All of this
    # plugin's entries must sit under a single "Kitchen Crafter" item instead of
    # being appended loose at the top level.
    menu = FakeMenu.new
    root = Menu.native_root_menu(menu)

    refute_same menu, root, 'the plugin must nest its items in a submenu'
    assert_equal [:separator, Menu::NATIVE_ROOT_LABEL], menu.labels
    assert_equal 1, menu.children.length
    assert_same root, menu.children.first
  end

  def test_sink_fallback_matching_allows_imported_fractional_widths
    product = {
      'requirements' => { 'min_width_mm' => 600.0 },
      'fronts' => ['door']
    }
    entry = base_entry('A1')

    Menu.stub(:contract_product, nil) do
      Menu.stub(:contract_items, [product]) do
        Menu.stub(:product_eligible?, true) do
          assert Menu.can_add_sink?(entry, 600.0001, :auto)
        end
      end
    end
  end

  def test_product_eligibility_rejects_corrupt_dimensions_and_requirements
    product = Menu.contract_product('sinks', 'apron_ceramic')
    refute_nil product

    [nil, 0, -1, Float::NAN, Float::INFINITY, 'not-a-dimension'].each do |value|
      entry = base_entry('A1').merge('width_mm' => value)
      refute Menu.product_eligible?(entry, product),
             "corrupt width #{value.inspect} must not enable a menu action"
    end

    corrupt_requirement = {
      'id' => 'corrupt', 'requirements' => { 'min_width_mm' => Float::NAN }
    }
    refute Menu.product_eligible?(base_entry('A1'), corrupt_requirement)
  end

  def test_island_actions_reject_corrupt_entry_dimensions
    entry = {
      'id' => 'M1', 'front' => 'door', 'width_mm' => Float::NAN,
      'height_mm' => 820.0, 'depth_mm' => 619.0
    }
    refute Menu.island_type_available?(entry, 'drawers')
    refute Menu.island_sink_available?(entry, 'apron_ceramic')
    cooktop = Menu.contract_product('cooktops', 'generic_hob_600')
    refute Menu.island_cooktop_available?(entry, cooktop)
    refute Menu.island_replacement_available?(entry, {
      'front' => 'drawers', 'requirements' => {}
    })
  end

  def test_module_identity_is_stamped_on_the_instance
    instance = FakeInstance.new
    entry = base_entry('A7').merge('level' => 'wall')

    Menu.stamp_module_instance(instance, entry)

    assert_equal 'module', instance.get_attribute(
      KitchenCrafter::Builder::ADICT,
      KitchenCrafter::LayoutBuilder::ADICT_ROLE
    )
    assert_equal 'A7', Menu.module_id_for(instance)
    assert_equal 'A', instance.get_attribute(
      KitchenCrafter::Builder::ADICT, Menu::MODULE_RUN_ATTRIBUTE
    )
    assert_equal 'wall', instance.get_attribute(
      KitchenCrafter::Builder::ADICT, Menu::MODULE_LEVEL_ATTRIBUTE
    )
  end

  def test_module_id_falls_back_to_the_legacy_instance_name
    assert_equal 'B4', Menu.module_id_for(FakeInstance.new('B4 storage'))
  end

  def test_resizer_context_target_accepts_standalone_cabinets_but_not_islands
    cabinet = FakeResizableInstance.new(
      'category' => 'Base', 'width' => 600, 'height' => 880, 'depth' => 619
    )
    island = FakeResizableInstance.new(
      'category' => 'Island', 'width' => 2000, 'height' => 900, 'depth' => 900
    )

    assert_same cabinet, Menu.resizer_target_from_selection(
      FakeSelectionModel.new(cabinet)
    )
    assert_nil Menu.resizer_target_from_selection(
      FakeSelectionModel.new(island)
    )
  end

  def test_resizer_ignores_incomplete_or_nonfinite_stamps
    [nil, 0, -1, Float::NAN, Float::INFINITY, 'not-a-dimension'].each do |width|
      instance = FakeResizableInstance.new(
        'category' => 'Base', 'width' => width,
        'height' => 880, 'depth' => 619
      )
      refute KitchenCrafter::Resizer.resizable_entity?(instance)
    end
  end

  def test_auto_exposure_treats_the_first_and_last_outward_sides_as_exposed
    document = auto_document
    left, right = document['modules']

    assert Menu.side_exposed?(document, left, :left)
    refute Menu.side_exposed?(document, left, :right)
    refute Menu.side_exposed?(document, right, :left)
    assert Menu.side_exposed?(document, right, :right)
  end

  def test_standalone_selection_resolves_the_shared_native_menu
    instance = FakeStandaloneInstance.new(
      'category' => 'Base', 'width' => 600, 'height' => 880, 'depth' => 619,
      'front' => 'door', 'kind' => 'storage', 'drawers' => 0, 'shelves' => 1,
      'wall' => false, 'countertop' => true
    )

    context = Menu.context_from_path([instance], nil)
    assert_equal :standalone, context[:root_type]
    assert_equal 'standalone', context[:module_id]
    assert_equal 'door', context[:entry]['front']

    menu = FakeMenu.new
    Menu.stub(:standalone_resize_available?, true) do
      Menu.populate(menu, context)
    end
    assert_includes menu.all_labels, 'Appliances'
    assert_includes menu.all_labels, 'Open / close'
    assert_includes menu.all_labels, 'Finishing Parts'
    assert_includes menu.all_labels, 'Edit cabinet…'
    assert_includes menu.all_labels, 'Resize cabinet (stretch)'
    assert_includes menu.all_labels, 'Copy appearance'
    refute_includes menu.all_labels, 'Kitchen'
  end

  def test_standalone_update_drops_removed_lock_and_last_finishing_fields
    settings = {
      'locked' => true, 'left_side_panel' => 'cover',
      'right_side_panel' => 'end', 'upstand' => true,
      'upstand_height' => 120, 'upstand_thickness' => 22
    }
    entry = {
      'category' => 'Base', 'level' => 'base', 'width_mm' => 600,
      'height_mm' => 880, 'depth_mm' => 619, 'front' => 'door',
      'kind' => 'storage', 'drawers' => 0, 'shelves' => 1
    }

    rebuilt = Menu.standalone_settings_from_entry(settings, entry)

    refute rebuilt.key?('locked'), 'the removed lock flag survived the rebuild'
    %w[left_side_panel right_side_panel upstand upstand_height
       upstand_thickness].each do |key|
      refute rebuilt.key?(key), "removed finishing value #{key} survived the rebuild"
    end
  end

  def test_standalone_entry_rejects_fractional_persisted_counts
    instance = FakeStandaloneInstance.new(
      'category' => 'Base', 'width' => 600, 'height' => 880, 'depth' => 619,
      'front' => 'door', 'kind' => 'storage', 'drawers' => 1.5, 'shelves' => 1
    )

    assert_nil Menu.standalone_entry(instance)

    instance = FakeStandaloneInstance.new(
      'category' => 'Base', 'width' => 600, 'height' => 880, 'depth' => 619,
      'front' => 'door', 'kind' => 'storage', 'drawers' => 1, 'shelves' => 1.5
    )

    assert_nil Menu.standalone_entry(instance)
  end

  def test_standalone_entry_normalizes_legacy_upstand_strings
    instance = FakeStandaloneInstance.new(
      'category' => 'Base', 'width' => 600, 'height' => 880, 'depth' => 619,
      'front' => 'door', 'kind' => 'storage', 'drawers' => 0, 'shelves' => 1,
      'upstand' => 'true'
    )
    assert_equal true, Menu.standalone_entry(instance)['finishing_parts']['upstand']

    instance = FakeStandaloneInstance.new(
      'category' => 'Base', 'width' => 600, 'height' => 880, 'depth' => 619,
      'front' => 'door', 'kind' => 'storage', 'drawers' => 0, 'shelves' => 1,
      'upstand' => 'false'
    )
    assert_nil Menu.standalone_entry(instance)['finishing_parts']
  end

  def test_malformed_standalone_dimensions_are_not_exposed_to_native_actions
    [0, -1, Float::NAN, Float::INFINITY, 'not-a-dimension'].each do |width|
      instance = FakeStandaloneInstance.new(
        'category' => 'Base', 'width' => width, 'height' => 880, 'depth' => 619,
        'front' => 'door', 'kind' => 'storage', 'drawers' => 0, 'shelves' => 1
      )

      refute Menu.standalone_product_instance?(instance)
      assert_nil Menu.standalone_entry(instance)
    end
  end

  def test_material_style_paste_is_shown_after_a_style_has_been_copied
    instance = FakeStandaloneInstance.new(
      'category' => 'Base', 'width' => 600, 'height' => 880, 'depth' => 619,
      'front' => 'door', 'kind' => 'storage'
    )
    context = Menu.context_from_path([instance], nil)
    Menu.instance_variable_set(
      :@material_style_clipboard,
      { 'ftype' => 'color', 'fvalue' => '#FFFFFF', 'opts' => {} }
    )

    menu = FakeMenu.new
    Menu.stub(:standalone_resize_available?, true) do
      Menu.populate(menu, context)
    end

    assert_includes menu.all_labels, 'Copy appearance'
    assert_includes menu.all_labels, 'Paste appearance'
  ensure
    Menu.instance_variable_set(:@material_style_clipboard, nil)
  end

  def test_standalone_accessories_are_not_treated_as_cabinets
    instance = FakeStandaloneInstance.new(
      'category' => 'Accessories', 'width' => 600, 'height' => 520,
      'depth' => 45, 'front' => 'cooktop_600', 'kind' => 'cooktop'
    )

    refute Menu.standalone_product_instance?(instance)
    assert_nil Menu.context_from_path([instance], nil)
  end

  def test_managed_root_context_shows_native_kitchen_actions_without_activation
    menu = FakeMenu.new
    Menu.populate(
      menu,
      root: Object.new, root_type: :auto, module_id: nil,
      entry: nil, document: auto_document, model: nil
    )

    assert_includes menu.all_labels, 'Open Kitchen in Configurator…'
    assert_includes menu.all_labels, 'Open all cabinets'
    assert_includes menu.all_labels, 'Close all cabinets'
    refute_includes menu.all_labels, 'Edit Generated Kitchen Cabinets'
    refute_includes menu.all_labels, 'Exit Kitchen Cabinet Editing'
  end

  def test_native_open_actions_follow_lightweight_detail_mode
    document = auto_document
    document['build_settings']['builder_options'] = {
      'open' => 0, 'hide_interior' => true
    }
    entry = document['modules'].first
    cabinet_context = {
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document, model: nil
    }

    cabinet_menu = FakeMenu.new
    Menu.populate(cabinet_menu, cabinet_context)
    refute_includes cabinet_menu.all_labels, 'Open / close'

    root_menu = FakeMenu.new
    Menu.populate(root_menu, cabinet_context.merge(module_id: nil, entry: nil))
    refute_includes root_menu.all_labels, 'Open all cabinets'
    refute_includes root_menu.all_labels, 'Close all cabinets'

    document['build_settings']['builder_options']['hide_interior'] = false
    detailed_menu = FakeMenu.new
    Menu.populate(detailed_menu, cabinet_context)
    assert_includes detailed_menu.all_labels, 'Open / close'

    island = island_document
    island_root = FakeStandaloneInstance.new(
      'category' => 'Island', 'island_recipe' => JSON.generate(island),
      'hide_interior' => true, 'ftype' => 'asis', 'fvalue' => ''
    )
    island_context = {
      root: island_root, root_type: :island, module_id: nil,
      entry: nil, document: island, model: nil
    }
    island_menu = FakeMenu.new
    Menu.populate(island_menu, island_context)
    refute_includes island_menu.all_labels, 'Open all island cabinets'
    refute_includes island_menu.all_labels, 'Close all island cabinets'

    module_entry = Menu.entries_of(island).first
    module_menu = FakeMenu.new
    Menu.populate(module_menu, island_context.merge(
      module_id: module_entry['id'], entry: module_entry
    ))
    refute_includes module_menu.all_labels, 'Open selected cabinet'
    refute_includes module_menu.all_labels, 'Close selected cabinet'

    standalone = FakeStandaloneInstance.new(
      'category' => 'Base', 'width' => 600, 'height' => 880, 'depth' => 619,
      'front' => 'door', 'kind' => 'storage', 'drawers' => 0, 'shelves' => 1,
      'hide_interior' => true
    )
    standalone_menu = FakeMenu.new
    Menu.populate(standalone_menu, Menu.context_from_path([standalone], nil))
    refute_includes standalone_menu.all_labels, 'Open / close'
  end

  def test_island_context_menu_exposes_appliance_service_and_module_actions
    document = island_document
    root = FakeStandaloneInstance.new(
      'category' => 'Island',
      'island_recipe' => JSON.generate(document),
      'ftype' => 'asis', 'fvalue' => ''
    )

    whole = FakeMenu.new
    Menu.populate(
      whole,
      root: root, root_type: :island, module_id: nil,
      entry: nil, document: document, model: nil
    )
    assert_includes whole.all_labels, 'Open Island in Configurator…'
    assert_includes whole.all_labels, 'Add cabinet module'
    assert_includes whole.all_labels, 'Open all island cabinets'
    assert_includes whole.all_labels, 'Hide cabinet interiors'
    assert_includes whole.all_labels, 'Add lamps'
    assert_includes whole.all_labels, 'Reset island design'
    refute whole.all_labels.any? { |label| label.to_s =~ /Copy to another run/i }

    entries = Menu.entries_of(document)
    sink_context = {
      root: root, root_type: :island, module_id: 'M1',
      entry: entries[0], document: document, model: nil
    }
    sink_menu = FakeMenu.new
    Menu.populate(sink_menu, sink_context)
    assert_includes sink_menu.all_labels, 'Module type'
    assert_includes sink_menu.all_labels, 'Sink'
    assert_includes sink_menu.all_labels, 'Cooktop'
    assert_includes sink_menu.all_labels, 'Built-in bar fridge'
    assert_includes sink_menu.all_labels, 'Waste sorter'
    assert_includes sink_menu.all_labels, 'Under-sink waste'
    assert_includes sink_menu.all_labels, 'Open selected cabinet'
    assert_includes sink_menu.all_labels, 'Close selected cabinet'
    assert_includes sink_menu.all_labels, 'Cabinet replacements'
    assert_includes sink_menu.all_labels, 'Add lamps'
    assert_equal Menu::MF_UNCHECKED,
                 sink_menu.find_item('Open selected cabinet')[:validation].call
    assert_equal Menu::MF_GRAYED,
                 sink_menu.find_item('Close selected cabinet')[:validation].call

    oven_context = sink_context.merge(
      module_id: 'M2', entry: entries[1]
    )
    oven_menu = FakeMenu.new
    Menu.populate(oven_menu, oven_context)
    assert_includes oven_menu.all_labels, 'Oven appliance'
    assert_includes oven_menu.all_labels, 'Standard built-in oven'
    assert_equal Menu::MF_GRAYED,
                 oven_menu.find_item('Edit module width…')[:validation].call

    fridge_context = sink_context.merge(
      module_id: 'M4', entry: entries[3]
    )
    fridge_menu = FakeMenu.new
    Menu.populate(fridge_menu, fridge_context)
    assert_includes fridge_menu.all_labels, 'Built-in bar fridge'
    assert_equal Menu::MF_GRAYED,
                 fridge_menu.find_item('Edit module width…')[:validation].call
    bar_replacement = Menu.contract_product('base_replacements', 'under_counter_fridge')
    assert Menu.island_replacement_available?(entries[0], bar_replacement)
    refute Menu.island_replacement_available?(entries[0].merge('width_mm' => 620), bar_replacement)
  end

  def test_native_island_root_and_module_lamp_toggles_share_recipe_state
    document = island_document
    root = FakeStandaloneInstance.new(
      'category' => 'Island',
      'island_recipe' => JSON.generate(document),
      'ftype' => 'asis', 'fvalue' => ''
    )
    entries = Menu.entries_of(document)
    root_context = {
      root: root, root_type: :island, module_id: nil,
      entry: nil, document: document, model: nil
    }
    module_context = root_context.merge(module_id: 'M1', entry: entries.first)

    lamp_calls = []
    Menu.stub(:island_set_lamps, lambda { |_context, enabled| lamp_calls << enabled }) do
      [root_context, module_context].each do |context|
        menu = FakeMenu.new
        Menu.populate(menu, context)
        item = menu.find_item('Add lamps')
        refute_nil item
        assert_equal Menu::MF_UNCHECKED, item[:validation].call
        item[:action].call
      end
    end
    assert_equal [true, true], lamp_calls,
                 'root and module lamp actions did not both toggle the island recipe on'

    document['lamps'] = true
    root = FakeStandaloneInstance.new(
      'category' => 'Island',
      'island_recipe' => JSON.generate(document),
      'ftype' => 'asis', 'fvalue' => ''
    )
    root_context = root_context.merge(root: root, document: document)
    module_context = module_context.merge(root: root, document: document)
    lamp_calls = []
    Menu.stub(:island_set_lamps, lambda { |_context, enabled| lamp_calls << enabled }) do
      [root_context, module_context].each do |context|
        menu = FakeMenu.new
        Menu.populate(menu, context)
        item = menu.find_item('Remove lamps')
        refute_nil item
        assert_equal Menu::MF_UNCHECKED, item[:validation].call
        item[:action].call
      end
    end
    assert_equal [false, false], lamp_calls,
                 'root and module lamp actions did not both toggle the island recipe off'

    narrow = island_document
    narrow['modules'] = narrow['modules'].first(3)
    narrow = IslandBuilder.normalize(narrow)
    narrow_root = FakeStandaloneInstance.new(
      'category' => 'Island',
      'island_recipe' => JSON.generate(narrow),
      'ftype' => 'asis', 'fvalue' => ''
    )
    narrow_context = {
      root: narrow_root, root_type: :island, module_id: 'M1',
      entry: Menu.entries_of(narrow).first, document: narrow, model: nil
    }
    narrow_menu = FakeMenu.new
    Menu.populate(narrow_menu, narrow_context)
    assert_equal Menu::MF_UNCHECKED,
                 narrow_menu.find_item('Add lamps')[:validation].call,
                 'a narrower island should keep an adaptive lamp count available'

    narrow['lamps'] = true
    active_narrow_menu = FakeMenu.new
    Menu.populate(active_narrow_menu, narrow_context.merge(document: narrow))
    assert_equal Menu::MF_UNCHECKED,
                 active_narrow_menu.find_item('Remove lamps')[:validation].call,
                 'an active lamp layout must remain removable after the span changes'

    tall = island_document
    tall['body_height'] = 1900
    tall = IslandBuilder.normalize(tall)
    tall_context = {
      root: root, root_type: :island, module_id: 'M1',
      entry: Menu.entries_of(tall).first, document: tall, model: nil
    }
    tall_menu = FakeMenu.new
    Menu.populate(tall_menu, tall_context)
    assert_equal Menu::MF_GRAYED,
                 tall_menu.find_item('Add lamps')[:validation].call,
                 'the native menu ignored the fixed 3 m ceiling clearance'
  end

  def test_native_island_capacity_counts_include_waterfall_side_bands
    recipe = IslandBuilder.default_recipe
    recipe['modules'] = 4.times.map do |index|
      {
        'id' => "M#{index + 1}", 'width' => 565, 'front' => 'door',
        'drawers' => 0, 'shelves' => 1, 'hinge' => 'left', 'doors' => 'single'
      }
    end
    normalized = IslandBuilder.normalize(recipe)

    # 4 * 565 = 2260. Both 20 mm waterfall returns bring the finished span to
    # the 2300 mm three-pendant threshold; the cabinet-only calculation used to
    # report the two-pendant layout instead.
    assert_equal 2300, IslandBuilder.finished_width(normalized)
    assert_equal 2300, Menu.island_finished_width(normalized)
    assert_equal 3, KitchenCrafter::Builder.island_lamp_count(
      Menu.island_finished_width(normalized)
    )

    left_only = normalized.merge('waterfall' => 'left')
    assert_equal 2280, Menu.island_finished_width(left_only)
  end

  def test_native_island_entries_keep_the_root_front_thickness
    recipe = island_document
    root = FakeStandaloneInstance.new(
      'category' => 'Island',
      'island_recipe' => JSON.generate(recipe),
      'front_thickness' => 15.0
    )

    document = Menu.document_for_root(root, :island)
    assert_equal 15.0, document[Menu::ISLAND_FRONT_THICKNESS_KEY]

    entry = Menu.entries_of(document).first
    assert_equal 15.0, entry[Menu::ISLAND_FRONT_THICKNESS_KEY]
    assert_in_delta document['cabinet_depth'].to_f + 15.0,
                    entry['depth_mm'].to_f, 0.0001
  end

  def test_native_island_lamp_setter_writes_island_wide_recipe_key
    recipe = {}
    mutation = lambda do |_context, _operation, &block|
      block.call(recipe, { 'id' => 'M1' })
      true
    end

    Menu.stub(:mutate_island, mutation) do
      Menu.island_set_lamps({}, true)
    end

    assert_equal true, recipe['lamps']
  end

  def test_native_island_type_change_preserves_a_valid_door_hinge
    recipe = {
      'modules' => [{ 'id' => 'M1', 'front' => 'drawers', 'hinge' => 'right' }]
    }
    mutation = lambda do |_context, _operation, &block|
      block.call(recipe, recipe['modules'].first)
      true
    end

    Menu.stub(:mutate_island, mutation) do
      Menu.island_set_type({}, 'door')
    end

    assert_equal 'door', recipe['modules'].first['front']
    assert_equal 'right', recipe['modules'].first['hinge']
  end

  def test_native_island_drawer_setting_rejects_fractional_values
    entry = { 'id' => 'M1', 'front' => 'drawers', 'drawers' => 4 }
    context = { module_id: 'M1' }
    mutation = lambda do |_context, _operation, &block|
      block.call({}, entry)
      true
    end

    Menu.stub(:mutate_island, mutation) do
      assert_raises(ArgumentError) do
        Menu.island_set_module_option(context, 'drawers', 2.5)
      end
      Menu.island_set_module_option(context, 'drawers', '3')
    end

    assert_equal 3, entry['drawers']
  end

  def test_native_island_enum_settings_reject_unknown_values
    entry = { 'id' => 'M1', 'front' => 'door', 'doors' => 'single', 'hinge' => 'left' }
    context = { module_id: 'M1' }
    mutation = lambda do |_context, _operation, &block|
      block.call({}, entry)
      true
    end

    Menu.stub(:mutate_island, mutation) do
      assert_raises(ArgumentError) do
        Menu.island_set_module_option(context, 'doors', 'triple')
      end
      assert_raises(ArgumentError) do
        Menu.island_set_module_option(context, 'hinge', 'center')
      end
    end

    assert_equal 'single', entry['doors']
    assert_equal 'left', entry['hinge']
  end

  def test_native_quick_front_rejects_malformed_drawer_counts_and_fronts
    entry = { 'kind' => 'storage', 'front' => 'door', 'drawers' => 0, 'shelves' => 1 }

    assert_raises(ArgumentError) { Menu.apply_front!(entry, 'drawers', 2.5) }
    assert_raises(ArgumentError) { Menu.apply_front!(entry, 'unknown_front', 1) }
    assert_equal 'door', entry['front']
    assert_equal 0, entry['drawers']
  end

  def test_native_shelf_setting_rejects_fractional_counts
    entry = { 'id' => 'A1', 'shelves' => 2, 'drawers' => 0 }
    mutation = lambda do |_context, _operation, &block|
      block.call({}, entry)
      true
    end

    Menu.stub(:mutate_entry, mutation) do
      assert_raises(ArgumentError) { Menu.set_shelves({ module_id: 'A1' }, 1.5) }
      Menu.set_shelves({ module_id: 'A1' }, 4)
    end

    assert_equal 4, entry['shelves']
  end

  def test_native_open_settings_reject_non_numeric_amounts
    entry = { 'id' => 'A1', 'front' => 'door', 'kind' => 'storage', 'open' => 0 }
    mutation = lambda do |_context, _operation, &block|
      block.call({}, entry)
      true
    end

    Menu.stub(:mutate_entry, mutation) do
      assert_raises(ArgumentError) { Menu.set_open({ module_id: 'A1' }, '100percent') }
      Menu.set_open({ module_id: 'A1' }, '100')
    end

    assert_equal 100.0, entry['open']
  end

  def test_native_boolean_mutators_normalize_legacy_strings
    entry = { 'id' => 'A1', 'locked' => true }
    mutation = lambda do |_context, _operation, &block|
      block.call({}, entry)
      true
    end

    Menu.stub(:mutate_entry, mutation) do
      Menu.set_locked({ module_id: 'A1' }, 'false')
      assert_nil entry['locked']
      Menu.set_locked({ module_id: 'A1' }, ' YES ')
    end
    assert_equal true, entry['locked']

    document = { 'build_settings' => { 'seamless_worktop' => 'true' } }
    document_mutation = lambda do |_context, _operation, &block|
      block.call(document)
      true
    end
    Menu.stub(:mutate_document, document_mutation) do
      Menu.toggle_seamless_worktop({})
    end
    assert_equal false, document['build_settings']['seamless_worktop']
  end

  def test_native_menu_lock_state_normalizes_legacy_strings
    unlocked = { 'id' => 'A1', 'kind' => 'storage', 'locked' => 'false' }
    locked = { 'id' => 'A2', 'kind' => 'storage', 'locked' => 'true' }

    assert_equal true, Menu.editable?(unlocked)
    assert_equal false, Menu.editable?(locked)
    assert_equal false, Menu.refrigerator_replaceable?(
      locked.merge('level' => 'tall', 'kind' => 'refrigeration',
                   'front' => 'fridge_freezer'), :auto
    )
  end

  def test_native_finishing_rejects_unknown_side_panel_modes
    assert_raises(RuntimeError) do
      Menu.set_finishing({}, 'left_side', 'hinge')
    end
  end

  def test_native_island_menu_discovers_registry_actions
    contract = JSON.parse(JSON.generate(Menu.context_menu_contract))
    contract['menu_actions'] << {
      'id' => 'test.registry.notes', 'target' => 'island_root', 'kind' => 'item',
      'label' => 'Registry action sentinel', 'group' => 'island_root_options',
      'order' => 999, 'command' => 'open_notes'
    }
    document = island_document
    root = FakeStandaloneInstance.new(
      'category' => 'Island',
      'island_recipe' => JSON.generate(document),
      'ftype' => 'asis', 'fvalue' => ''
    )
    context = {
      root: root, root_type: :island, module_id: nil,
      entry: nil, document: document, model: nil
    }

    Menu.stub(:context_menu_contract, contract) do
      menu = FakeMenu.new
      Menu.populate(menu, context)
      assert_includes menu.all_labels, 'Registry action sentinel'
    end
  end

  def test_native_common_cabinet_and_kitchen_root_discover_registry_actions
    contract = JSON.parse(JSON.generate(Menu.context_menu_contract))
    contract['menu_actions'] << {
      'id' => 'test.registry.cabinet.notes', 'target' => 'cabinet',
      'kind' => 'item', 'label' => 'Universal cabinet sentinel',
      'group' => 'cabinet_finishing', 'order' => 59, 'command' => 'open_notes'
    }
    contract['menu_actions'] << {
      'id' => 'test.registry.kitchen.open', 'target' => 'kitchen_root',
      'kind' => 'item', 'label' => 'Universal kitchen sentinel',
      'group' => 'kitchen_root_cabinets', 'order' => 39,
      'command' => 'kitchen.open_all'
    }
    document = auto_document
    entry = document['modules'].first
    cabinet_context = {
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document, model: nil
    }
    root_context = cabinet_context.merge(module_id: nil, entry: nil)

    Menu.stub(:context_menu_contract, contract) do
      cabinet_menu = FakeMenu.new
      Menu.populate(cabinet_menu, cabinet_context)
      assert_includes cabinet_menu.all_labels, 'Universal cabinet sentinel'

      root_menu = FakeMenu.new
      Menu.populate(root_menu, root_context)
      assert_includes root_menu.all_labels, 'Universal kitchen sentinel'
      refute_includes root_menu.all_labels, 'Fit entire kitchen',
                      'browser-only viewer controls leaked into SketchUp native menus'
    end
  end

  def test_freeform_exposure_uses_real_coordinates_and_gaps
    left = base_entry('F1', 0.0)
    right = base_entry('F2', 650.0)
    document = {
      'schema_id' => KitchenCrafter::FreeformScene::SCHEMA_ID,
      'placements' => [left, right],
      'build_settings' => { 'resolved_dimensions' => {} }
    }

    assert Menu.side_exposed?(document, left, :right),
           'a real 50 mm freeform gap must remain exposed'
    right['position_mm'] = 600.0
    refute Menu.side_exposed?(document, left, :right)
  end

  def test_quick_front_change_clears_incompatible_appliance_fields
    entry = base_entry('A1').merge(
      'kind' => 'sink',
      'front' => 'under_sink_waste_sorting_600',
      'fixture_model' => { 'id' => 'apron_ceramic' },
      'waste_model' => { 'id' => 'generic_under_sink_waste_20l' },
      'rows' => [{ 'type' => 'drawer', 'height' => 400 }]
    )

    Menu.apply_front!(entry, 'drawers', 4)

    assert_equal ['storage', 'drawers', 4, 0],
                 [entry['kind'], entry['front'], entry['drawers'], entry['shelves']]
    refute entry.key?('fixture_model')
    refute entry.key?('waste_model')
    refute entry.key?('rows')
  end

  def test_native_open_shelf_keeps_a_wall_carcass_and_shelves
    document = auto_document
    entry = base_entry('W1').merge(
      'level' => 'wall', 'height_mm' => 800.0, 'depth_mm' => 389.0,
      'front' => 'door', 'kind' => 'storage', 'shelves' => 3
    )
    document['modules'] = [entry]
    document['runs'].first['levels'] = {
      'wall' => { 'module_ids_start_to_end' => ['W1'] }
    }
    context = {
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document, model: nil
    }
    mutation = proc do |_context, _operation, &block|
      block.call(document, entry)
      true
    end

    Menu.stub(:mutate_entry, mutation) do
      menu = FakeMenu.new
      Menu.populate(menu, context)
      action = menu.find_item('Open shelf')
      refute_nil action
      action[:action].call
    end

    assert_equal ['storage', 'wall', 'open_shelf', 3, 0],
                 [entry['kind'], entry['level'], entry['front'],
                  entry['shelves'], entry['drawers']]
  end

  def test_shared_contract_effects_drive_native_cooktop_and_sink_reactions
    cooktop = Menu.contract_items('cooktops').detect do |item|
      item['model'] == 'generic_gas_hob_600'
    end
    sink = Menu.contract_items('sinks').detect do |item|
      item['model'] == 'apron_ceramic'
    end
    refute_nil cooktop
    refute_nil sink
    assert_includes cooktop['clears'], 'sink'
    assert_includes cooktop['clears'], 'fixture_model'
    assert_includes cooktop['clears'], 'waste_model'
    assert_equal true, cooktop['forces']['countertop']
    assert_includes sink['clears'], 'cooktop_model'
    assert_equal true, sink['forces']['countertop']

    sink_host = base_entry('A1').merge(
      'kind' => 'sink',
      'fixture_model' => { 'id' => 'apron_ceramic' },
      'waste_model' => { 'id' => 'generic_under_sink_waste_20l' }
    )
    Menu.apply_contract_effects(sink_host, cooktop)
    assert_equal 'storage', sink_host['kind']
    refute sink_host.key?('fixture_model')
    refute sink_host.key?('waste_model')

    cooktop_host = base_entry('A2').merge(
      'cooktop_model' => { 'id' => 'generic_hob_600' }
    )
    Menu.apply_contract_effects(cooktop_host, sink)
    refute cooktop_host.key?('cooktop_model')
  end

  def test_changed_contract_reaction_runs_through_visible_native_cooktop_toggle
    contract = JSON.parse(JSON.generate(Menu.context_menu_contract))
    cooktop = contract['cooktops'].first
    cooktop['label'] = 'Contract reaction sentinel'
    cooktop['forces']['shelves'] = 4
    cooktop['clears'] |= %w[sink fixture_model waste_model]

    document = auto_document
    entry = document['modules'].first
    entry['kind'] = 'sink'
    entry['fixture_model'] = { 'id' => 'apron_ceramic' }
    entry['waste_model'] = { 'id' => 'generic_under_sink_waste_20l' }
    context = {
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document, model: nil
    }
    mutation = proc do |_context, _operation, &block|
      block.call(document, entry)
      true
    end

    Menu.stub(:context_menu_contract, contract) do
      Menu.stub(:mutate_entry, mutation) do
        menu = FakeMenu.new
        Menu.populate(menu, context)
        item = menu.find_item('Contract reaction sentinel')
        refute_nil item
        assert_equal Menu::MF_UNCHECKED, item[:validation].call
        item[:action].call

        assert_equal 4, entry['shelves']
        assert_equal 'storage', entry['kind']
        refute entry.key?('fixture_model')
        refute entry.key?('waste_model')
        assert_equal cooktop['model'], Menu.model_id(entry['cooktop_model'])

        active_menu = FakeMenu.new
        Menu.populate(active_menu, context)
        active = active_menu.find_item('Contract reaction sentinel')
        refute_nil active
        assert_equal Menu::MF_CHECKED, active[:validation].call
        active[:action].call
        refute entry.key?('cooktop_model'),
               'the checked native product did not execute its shared off-toggle'
        refute_includes active_menu.all_labels, 'Remove Stove / Cooktop'
      end
    end
  end

  def test_native_interprets_changed_requirements_arbitrary_payload_and_toggle_policy
    contract = JSON.parse(JSON.generate(Menu.context_menu_contract))
    cooktop = contract['cooktops'].first
    cooktop['label'] = 'Fully declarative native cooktop'
    cooktop['model'] = 'contract_native_cooktop'
    cooktop['toggle'] = false
    cooktop['requirements']['required_width_mm'] = 601
    cooktop['requirements']['width_tolerance_mm'] = 0
    cooktop['activate'] = {
      'kind' => 'storage', 'front' => 'glass_door',
      'probe_activate' => 'from-activate'
    }
    cooktop['forces']['probe_force'] = 'from-force'
    cooktop['clears'] << 'probe_clear'
    cooktop['references'] = {
      'probe_reference' => {
        'id' => 'contract-reference', 'source' => 'contract-test'
      }
    }

    document = auto_document
    entry = document['modules'].first
    entry['probe_clear'] = 'remove-me'
    context = {
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document, model: nil
    }
    mutation = proc do |_context, _operation, &block|
      block.call(document, entry)
      true
    end

    Menu.stub(:context_menu_contract, contract) do
      Menu.stub(:mutate_entry, mutation) do
        unavailable = FakeMenu.new
        Menu.populate(unavailable, context)
        item = unavailable.find_item(cooktop['label'])
        refute_nil item
        assert_equal Menu::MF_GRAYED, item[:validation].call,
                     'native ignored the changed contract width requirement'

        cooktop['requirements']['required_width_mm'] = 600
        available = FakeMenu.new
        Menu.populate(available, context)
        item = available.find_item(cooktop['label'])
        assert_equal Menu::MF_UNCHECKED, item[:validation].call
        item[:action].call

        assert_equal 'glass_door', entry['front']
        assert_equal 'from-activate', entry['probe_activate']
        assert_equal 'from-force', entry['probe_force']
        refute entry.key?('probe_clear')
        assert_equal({
          'id' => 'contract-reference', 'version' => 1,
          'source' => 'contract-test'
        }, entry['probe_reference'])
        assert_equal cooktop['model'], Menu.model_id(entry['cooktop_model'])

        active_menu = FakeMenu.new
        Menu.populate(active_menu, context)
        active = active_menu.find_item(cooktop['label'])
        assert_equal Menu::MF_GRAYED, active[:validation].call,
                     'native exposed an off-toggle despite toggle:false'
        active[:action].call
        assert_equal cooktop['model'], Menu.model_id(entry['cooktop_model']),
                     'a disabled native action removed a non-toggle product'
      end
    end
  end

  def test_standalone_menu_keeps_sink_and_finishing_dimensions
    stamp = { 'category' => 'Base', 'front' => 'door', 'width' => 600,
              'height' => 880, 'depth' => 619, 'sink' => true,
              'upstand' => true, 'upstand_height' => 225,
              'upstand_thickness' => 22, 'finish_panel_thickness' => 24 }
    KitchenCrafter::Builder.stub(:settings_of, stamp) do
      entry = Menu.standalone_entry(Object.new)
      parts = Menu.finishing_parts({}, entry)
      parts['right_side'] = 'end'
      entry['finishing_parts'] = parts
      edited = Menu.standalone_settings_from_entry(stamp, entry)
      assert_equal [true, 225, 22, 24, 'end'],
                   edited.values_at('sink', 'upstand_height', 'upstand_thickness',
                                    'finish_panel_thickness', 'right_side_panel')
    end
  end

  def test_host_snapshot_transfer_respects_model_identity
    root_type = Struct.new(:persistent_id)
    a, b = Object.new, Object.new
    old_root, replacement = root_type.new(12), root_type.new(35)
    entry = base_entry('A1')
    context = { root: old_root, module_id: 'A1', entry: entry }
    [a, b].each { |model| Menu.capture_host_restore(context.merge(model: model)) }
    Menu.transfer_host_restores(old_root, replacement, a)
    assert_nil Menu.host_restore_for(context.merge(model: a))
    assert_equal entry, Menu.host_restore_for(context.merge(root: replacement, model: a))
    assert_equal entry, Menu.host_restore_for(context.merge(model: b))
  ensure
    [a, b].each { |model| Menu.clear_host_restores_for_model(model) }
  end

  def test_native_host_snapshot_moves_to_the_rebuilt_root
    old_root = Object.new
    new_root = Object.new
    entry = base_entry('A1').merge(
      'front' => 'glass_door', 'shelves' => 4,
      'hinge' => 'right', 'doors' => 'double'
    )
    original = JSON.parse(JSON.generate(entry))

    Menu.capture_host_restore(
      root: old_root, module_id: entry['id'], entry: entry
    )
    Menu.transfer_host_restores(old_root, new_root)

    assert_nil Menu.host_restore_for(
      root: old_root, module_id: entry['id'], entry: entry
    )
    assert_equal original, Menu.host_restore_for(
      root: new_root, module_id: entry['id'], entry: entry
    )
  end

  def test_host_restore_identity_prefers_persistent_ids_and_closes_with_the_model
    root = Object.new
    root.define_singleton_method(:persistent_id) { 712 }
    model = Object.new
    entry = base_entry('A1')
    context = { root: root, module_id: entry['id'], entry: entry, model: model }

    assert_equal [:persistent_id, 712], Menu.entity_identity(root)
    Menu.capture_host_restore(context)
    refute_nil Menu.host_restore_for(context)
    Menu.clear_host_restores_for_model(model)
    assert_nil Menu.host_restore_for(context)
  end

  def test_freestanding_washing_machine_replaces_one_editable_600_base
    entry = base_entry('A1').merge(
      'kind' => 'dishwasher',
      'front' => 'built_in_dishwasher_598',
      'appliance_model' => { 'id' => 'generic_dishwasher_598' },
      'fixture_model' => { 'id' => 'apron_ceramic' },
      'cooktop_model' => { 'id' => 'generic_hob_600' },
      'finishing_parts' => { 'left_side' => 'cover', 'upstand' => true },
      'open' => 100.0,
      '__kcs_hood_restore' => { 'id' => 'old' },
      '__kcs_sink_stove_restore' => { 'id' => 'old' }
    )

    assert Menu.can_replace_with_freestanding_washing_machine?(entry, :auto)
    refute Menu.can_replace_with_freestanding_washing_machine?(
      entry.merge('width_mm' => 599.0), :auto
    )
    refute Menu.can_replace_with_freestanding_washing_machine?(
      entry.merge('level' => 'wall'), :auto
    )
    # Host capability is contract-owned. If a future contract allows this kind,
    # the native consumer must not add a private fixed-product veto.
    assert Menu.can_replace_with_freestanding_washing_machine?(
      entry.merge('kind' => 'oven', 'front' => 'freestanding_cooker_600'), :auto
    )

    Menu.apply_freestanding_washing_machine(entry)

    assert_equal ['base', 'laundry', 'freestanding_washing_machine_600'],
                 [entry['level'], entry['kind'], entry['front']]
    assert_equal [600.0, 850.0, 659.0],
                 [entry['width_mm'], entry['height_mm'], entry['depth_mm']]
    assert_equal [0, 0], [entry['drawers'], entry['shelves']]
    %w[
      appliance_model fixture_model cooktop_model finishing_parts open
      __kcs_hood_restore __kcs_sink_stove_restore
    ].each { |key| refute entry.key?(key), "#{key} survived replacement" }
    refute Menu.can_replace_with_freestanding_washing_machine?(entry, :auto)
  end

  def test_auto_refrigerator_is_replaceable_without_unlocking_tall_reservation
    entry = base_entry('A1').merge(
      'level' => 'tall', 'kind' => 'refrigeration',
      'front' => 'fridge_freezer', 'width_mm' => 600.0,
      'height_mm' => 2080.0, 'depth_mm' => 619.0,
      'occupies_levels' => %w[base wall]
    )

    refute Menu.editable?(entry, :auto)
    assert Menu.refrigerator_replaceable?(entry, :auto)
    assert Menu.replacement_editable?(entry, :auto)
    refute Menu.refrigerator_replaceable?(entry.merge('locked' => true), :auto)
    refute Menu.refrigerator_replaceable?(entry.merge('kind' => 'oven'), :auto)
    refute Menu.refrigerator_replaceable?(entry.merge('front' => 'pantry'), :auto)
  end

  def test_auto_tall_cabinet_exposes_a_native_replacement_action
    document = auto_document
    entry = base_entry('A1').merge(
      'level' => 'tall', 'kind' => 'storage', 'front' => 'door',
      'height_mm' => 2080.0, 'depth_mm' => 619.0,
      'occupies_levels' => %w[base wall]
    )
    document['modules'] = [entry]
    document['runs'].first['levels'] = {
      'base' => { 'module_ids_start_to_end' => ['A1'] }
    }

    assert Menu.tall_cabinet_replaceable?(entry, :auto)
    refute Menu.tall_cabinet_replaceable?(entry.merge('locked' => true), :auto)
    refute Menu.tall_cabinet_replaceable?(entry.merge('kind' => 'filler'), :auto)
    refute Menu.tall_cabinet_replaceable?(entry, :freeform)

    menu = FakeMenu.new
    Menu.populate(
      menu,
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document, model: nil
    )
    action = menu.find_item('Replace Tall Cabinet…')
    refute_nil action
    assert_equal Menu::MF_UNCHECKED, action[:validation].call

    opened = []
    Menu.stub(:open_editor, lambda { |_context, target| opened << target }) do
      action[:action].call
    end
    assert_equal ['replace'], opened
  end

  def test_native_menu_exposes_the_main_setting_families
    document = auto_document
    entry = document['modules'].first
    menu = FakeMenu.new

    Menu.populate(
      menu,
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document, model: nil
    )

    labels = menu.all_labels
    assert_includes labels, 'Edit cabinet…'
    assert_includes labels, 'Materials & hardware…'
    assert_includes labels, 'Cabinet notes…'
    assert_includes labels, 'Change front'
    assert_includes labels, 'Interior storage'
    assert_includes labels, 'Open / close'
    assert_includes labels, 'Appliances'
    assert_includes labels, 'Worktop'
    assert_includes labels, 'Backsplash / upstand'
    assert_includes labels, 'Cabinet replacements'
    assert_includes labels, 'Replace with 10 kg washing machine'
    assert_includes labels, 'Replace with Freestanding cooker'
    assert_includes labels, 'Hinge side'
    assert_includes labels, 'Door layout'
    assert_includes labels, 'Manage cabinet'
    assert_includes labels, 'Kitchen'
    assert_includes labels, 'Remove cabinet — leave gap'
  end

  def run_move_document
    tall = base_entry('A0').merge('level' => 'tall', 'kind' => 'pantry',
                                  'occupies_levels' => %w[base wall])
    gap = base_entry('A3').merge('kind' => 'filler', 'front' => 'open')
    walls = %w[W1 W2 W3].map do |id|
      base_entry(id).merge('level' => 'wall', 'height_mm' => 720.0)
    end
    {
      'modules' => [tall, base_entry('A1'), base_entry('A2'), gap] + walls,
      'runs' => [{
        'id' => 'A',
        'levels' => {
          'base' => { 'module_ids_start_to_end' => %w[A0 A1 A2 A3] },
          # A window splits the wall band: W1 alone, then W2 + W3.
          'wall' => { 'module_ids_start_to_end' => %w[W1 W2 W3],
                      'spans_mm' => [[600.0, 1200.0], [1800.0, 3000.0]] }
        }
      }]
    }
  end

  def test_run_cabinet_menu_offers_move_left_and_right
    document = run_move_document
    entry = document['modules'][1]
    menu = FakeMenu.new
    Menu.populate(
      menu,
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document, model: nil
    )

    left = menu.find_item('Switch with cabinet on left')
    right = menu.find_item('Switch with cabinet on right')
    refute_nil left
    refute_nil right
    # A1's left neighbour is the Tall reservation, which never moves.
    assert_equal Menu::MF_GRAYED, left[:validation].call
    assert_equal Menu::MF_UNCHECKED, right[:validation].call
  end

  def test_move_right_swaps_with_the_next_cabinet_and_into_open_gaps
    document = run_move_document
    mutation = lambda do |_context, _operation, &block|
      block.call(document)
    end

    Menu.stub(:mutate_document, mutation) do
      KitchenCrafter::LayoutRecipe.stub(:parse, ->(value) { value }) do
        Menu.move_entry({ module_id: 'A1', root_type: :auto }, 1)
        assert_equal %w[A0 A2 A1 A3],
                     document['runs'][0]['levels']['base']['module_ids_start_to_end']
        Menu.move_entry({ module_id: 'A1', root_type: :auto }, 1)
        assert_equal %w[A0 A2 A3 A1],
                     document['runs'][0]['levels']['base']['module_ids_start_to_end']
        Menu.move_entry({ module_id: 'W3', root_type: :auto }, -1)
        assert_equal %w[W1 W3 W2],
                     document['runs'][0]['levels']['wall']['module_ids_start_to_end']
      end
    end
  end

  def test_switch_next_to_the_cooking_zone_is_kept_with_a_waiver
    document = run_move_document
    document['modules'][1].merge!('kind' => 'hob')
    document['modules'][3].merge!('kind' => 'sink', 'front' => 'door')
    mutation = lambda do |_context, _operation, &block|
      block.call(document)
    end
    run = document['runs'][0]

    Menu.stub(:mutate_document, mutation) do
      KitchenCrafter::LayoutRecipe.stub(:parse, ->(value) { value }) do
        Menu.stub(:puts, nil) do
          Menu.move_entry({ module_id: 'A2', root_type: :auto }, 1)
        end
        assert_equal %w[A0 A1 A3 A2], run['levels']['base']['module_ids_start_to_end']
        assert_equal true, run['sink_cooking_separator_waived']

        Menu.move_entry({ module_id: 'A2', root_type: :auto }, -1)
        assert_equal %w[A0 A1 A2 A3], run['levels']['base']['module_ids_start_to_end']
        refute run.key?('sink_cooking_separator_waived')
      end
    end
  end

  def test_move_that_breaks_a_layout_safety_rule_is_refused_in_plain_words
    document = run_move_document
    mutation = lambda do |_context, _operation, &block|
      block.call(document)
    end
    refusal = lambda do |_value|
      raise ArgumentError,
            'SINK_COOKING_SEPARATOR_REQUIRED: Run A places sink module A2 ' \
            'and cooking module A1 without an intervening base storage cabinet.'
    end

    Menu.stub(:mutate_document, mutation) do
      KitchenCrafter::LayoutRecipe.stub(:parse, refusal) do
        error = assert_raises(RuntimeError) do
          Menu.move_entry({ module_id: 'A1', root_type: :auto }, 1)
        end
        assert_match(/\ARun A places sink/, error.message)
      end
    end
  end

  def test_move_refuses_run_ends_fixed_neighbours_and_other_wall_spans
    document = run_move_document
    placement, reason = Menu.run_neighbour(document, 'A1', -1)
    assert_nil placement
    assert_match(/fixed in place/, reason)

    placement, reason = Menu.run_neighbour(document, 'A0', 1)
    assert_nil placement
    assert_match(/fixed in place/, reason)

    placement, reason = Menu.run_neighbour(document, 'A3', 1)
    assert_nil placement
    assert_match(/right end/, reason)

    placement, reason = Menu.run_neighbour(document, 'W2', -1)
    assert_nil placement
    assert_match(/separate wall section/, reason)

    document['modules'][2]['locked'] = true
    placement, = Menu.run_neighbour(document, 'A1', 1)
    assert_nil placement
  end

  def test_change_width_in_a_generated_kitchen_goes_through_the_configurator_refit
    calls = []
    editor = ->(root, id, target) { calls << [root, id, target]; true }
    root = Object.new
    context = { root: root, root_type: :auto, module_id: 'A2',
                entry: base_entry('A2').merge('width_mm' => 600.0) }
    KitchenCrafter::Main.stub(:open_managed_module_editor, editor) do
      Menu.stub(:mutate_entry, ->(*) { flunk 'a lone width write cannot satisfy the run fill' }) do
        Menu.set_width(context, 800)
        Menu.set_width(context, 600.375)
      end
    end
    assert_equal [[root, 'A2', 'resize:width:200'], [root, 'A2', 'resize:width:0.375']], calls
  end

  def test_move_items_are_hidden_outside_auto_run_kitchens
    entry = base_entry('A1')
    document = {
      'schema_id' => KitchenCrafter::FreeformScene::SCHEMA_ID,
      'placements' => [entry, base_entry('A2')]
    }
    menu = FakeMenu.new
    Menu.populate(
      menu,
      root: Object.new, root_type: :freeform, module_id: 'A1',
      entry: entry, document: document, model: nil
    )

    refute_includes menu.all_labels, 'Switch with cabinet on left'
    refute_includes menu.all_labels, 'Switch with cabinet on right'
  end

  def test_freeform_remove_keeps_one_manufactured_placement_when_open_gaps_remain
    entry = base_entry('A1')
    document = {
      'schema_id' => KitchenCrafter::FreeformScene::SCHEMA_ID,
      'placements' => [entry, entry.merge('id' => 'OPEN1', 'front' => 'open')]
    }
    context = { entry: entry, module_id: 'A1', root_type: :freeform }
    mutation = lambda do |_context, _operation, &block|
      block.call(document)
    end

    UI.stub(:messagebox, IDYES) do
      Menu.stub(:mutate_document, mutation) do
        error = assert_raises(RuntimeError) { Menu.remove_entry(context) }
        assert_match(/keep at least one cabinet/, error.message)
      end
    end
  end

  def test_native_choices_and_labels_come_from_the_shared_contract
    contract = Menu.context_menu_contract
    assert_equal 'kcs.cabinet_context_menu', contract['schema_id']
    assert_equal [1, 2, 3, 4, 5, 6, 7, 8], Menu.contract_counts('drawer_counts', [])
    assert_equal [0, 1, 2, 3, 4, 5, 6], Menu.contract_counts('shelf_counts', [])
    assert_equal %w[door glass_door open_shelf drawers],
                 contract['cabinet_fronts'].map { |item| item['front'] }

    document = auto_document
    entry = document['modules'].first
    menu = FakeMenu.new
    Menu.populate(
      menu,
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document, model: nil
    )
    labels = menu.all_labels
    %w[cooktops sinks ovens base_replacements].each do |key|
      Menu.contract_items(key).each do |choice|
        # Oven products appear only after their host is installed; the base
        # replacement label still proves that the common product registry was
        # consumed by this ordinary-cabinet menu.
        next if key == 'ovens'

        assert labels.any? { |label| label.to_s.end_with?(choice['label'].to_s) },
               "Missing shared native choice #{choice['label'].inspect}."
      end
    end
    Menu.contract_items('hinge_sides').each do |choice|
      assert_includes labels, choice['label']
    end
    Menu.contract_items('door_layouts').each do |choice|
      assert_includes labels, choice['label']
    end
  end

  def test_fixed_base_replacements_toggle_back_to_a_normal_host
    document = auto_document
    document['build_settings']['resolved_dimensions'].merge!(
      'base_height_mm' => 910.0, 'cabinet_depth_mm' => 640.0
    )
    washer = Menu.contract_items('base_replacements').detect do |item|
      item['front'] == 'freestanding_washing_machine_600'
    end
    cooker = Menu.contract_items('base_replacements').detect do |item|
      item['front'] == 'freestanding_cooker_600'
    end
    entry = document['modules'].first

    assert Menu.can_use_base_replacement?(entry, washer, document, :auto)
    Menu.apply_base_replacement(entry, washer)
    assert_equal ['laundry', 'freestanding_washing_machine_600', 850.0, 659.0],
                 [entry['kind'], entry['front'], entry['height_mm'], entry['depth_mm']]
    assert Menu.base_replacement_active?(entry, washer)
    mutation = proc do |_context, _operation, &block|
      block.call(document, entry)
      true
    end
    Menu.stub(:mutate_entry, mutation) do
      Menu.set_base_replacement({ root_type: :auto }, washer)
    end
    assert_equal ['storage', 'door', 910.0, 640.0, 'left', 'auto'],
                 [entry['kind'], entry['front'], entry['height_mm'], entry['depth_mm'],
                  entry['hinge'], entry['doors']]

    assert Menu.can_use_base_replacement?(entry, cooker, document, :auto)
    Menu.apply_base_replacement(entry, cooker)
    assert_equal ['oven', 'freestanding_cooker_600', 900.0, 600.0],
                 [entry['kind'], entry['front'], entry['height_mm'], entry['depth_mm']]
    Menu.stub(:mutate_entry, mutation) do
      Menu.set_base_replacement({ root_type: :auto }, cooker)
    end
    assert_equal ['storage', 'door'], [entry['kind'], entry['front']]
  end

  def test_native_checked_replacement_restores_the_exact_prior_host_snapshot
    document = auto_document
    entry = document['modules'].first
    entry.merge!(
      'front' => 'glass_door', 'height_mm' => 910.0, 'depth_mm' => 640.0,
      'shelves' => 3, 'hinge' => 'right', 'doors' => 'single',
      'finishing_parts' => { 'left_side' => 'cover', 'upstand' => true }
    )
    original = JSON.parse(JSON.generate(entry))
    washer = Menu.contract_product(
      'base_replacements', 'freestanding_washing_machine_600'
    )
    context = {
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document
    }
    mutation = proc do |_context, _operation, &block|
      block.call(document, entry)
      true
    end

    Menu.stub(:mutate_entry, mutation) do
      assert Menu.set_base_replacement(context, washer)
      assert_equal 'freestanding_washing_machine_600', entry['front']
      assert Menu.set_base_replacement(context, washer)
    end
    assert_equal original, entry
  end

  def test_fixed_exterior_hood_can_return_to_a_regular_wall_host
    document = auto_document
    document['build_settings']['resolved_dimensions'].merge!(
      'wall_cabinet_height_mm' => 920.0, 'wall_cabinet_depth_mm' => 405.0
    )
    entry = base_entry('W1').merge(
      'level' => 'wall', 'kind' => 'hood',
      'front' => 'wall_mounted_hood_598',
      'height_mm' => 630.0, 'depth_mm' => 471.0, 'shelves' => 0
    )

    mutation = proc do |_context, _operation, &block|
      block.call(document, entry)
      true
    end
    Menu.stub(:mutate_entry, mutation) do
      Menu.restore_regular_wall(root_type: :auto)
    end

    assert_equal ['wall', 'storage', 'door', 600.0, 920.0, 405.0, 2],
                 [entry['level'], entry['kind'], entry['front'], entry['width_mm'],
                  entry['height_mm'], entry['depth_mm'], entry['shelves']]
  end

  def test_contract_drives_oven_and_wall_hood_labels_too
    document = auto_document
    oven = document['modules'].first
    oven.merge!(
      'kind' => 'oven', 'front' => 'oven_housing',
      'drawers' => 1, 'shelves' => 0,
      'appliance_model' => { 'id' => 'generic_oven_600' }
    )
    oven_menu = FakeMenu.new
    Menu.populate(
      oven_menu,
      root: Object.new, root_type: :auto, module_id: oven['id'],
      entry: oven, document: document, model: nil
    )
    Menu.contract_items('ovens').each do |choice|
      assert_includes oven_menu.all_labels, choice['label']
    end

    wall = base_entry('W1').merge(
      'level' => 'wall', 'height_mm' => 800.0, 'depth_mm' => 389.0
    )
    document['modules'] = [wall]
    document['runs'].first['levels'] = {
      'wall' => { 'module_ids_start_to_end' => ['W1'] }
    }
    hood_menu = FakeMenu.new
    Menu.populate(
      hood_menu,
      root: Object.new, root_type: :auto, module_id: wall['id'],
      entry: wall, document: document, model: nil
    )
    Menu.contract_items('wall_hoods').each do |choice|
      found = hood_menu.all_labels.any? do |label|
        label.to_s.end_with?(choice['label'].to_s)
      end
      assert found, "Missing shared native hood #{choice['label'].inspect}."
    end
  end

  def test_door_settings_are_only_offered_to_editable_door_fronts
    door = base_entry('A1')
    assert Menu.door_settings?(door, :auto)
    assert Menu.door_settings?(door.merge('front' => 'glass_door'), :auto)
    refute Menu.door_settings?(door.merge('front' => 'drawers'), :auto)
    refute Menu.door_settings?(door.merge('locked' => true), :auto)
    refute Menu.door_settings?(
      door.merge('kind' => 'laundry', 'front' => 'freestanding_washing_machine_600'),
      :auto
    )
  end

  def test_contract_door_settings_mutate_the_selected_entry
    entry = base_entry('A1')
    document = auto_document
    mutation = proc do |_context, _operation, &block|
      block.call(document, entry)
      true
    end

    Menu.stub(:mutate_entry, mutation) do
      Menu.set_door_setting({ root_type: :auto }, 'hinge', 'right')
      Menu.set_door_setting({ root_type: :auto }, 'doors', 'double')
    end

    assert_equal 'right', entry['hinge']
    assert_equal 'double', entry['doors']
  end

  def test_native_menu_labels_the_refrigerator_replacement_exception
    document = auto_document
    entry = document['modules'].first
    entry.merge!(
      'level' => 'tall', 'kind' => 'refrigeration',
      'front' => 'fridge_freezer', 'occupies_levels' => %w[base wall]
    )
    menu = FakeMenu.new

    Menu.populate(
      menu,
      root: Object.new, root_type: :auto, module_id: entry['id'],
      entry: entry, document: document, model: nil
    )

    assert_includes menu.all_labels, 'Replace Refrigerator…'
  end

  # --- editing-context safety ----------------------------------------------
  #
  # Erasing and repopulating a definition SketchUp currently has OPEN for
  # editing makes the rebuilt contents land against the open context's
  # transform: the whole kitchen visibly jumps. Every path that can rebuild a
  # root must unwind to the model context first.

  class FakeModel
    attr_reader :closed, :selection

    def initialize(depth)
      @path = Array.new(depth) { Object.new }
      @closed = 0
      @selection = FakeSelection.new
    end

    def active_path
      @path.empty? ? nil : @path
    end

    def close_active
      @closed += 1
      @path.pop
    end
  end

  class FakeSelection
    attr_reader :added, :cleared

    def initialize
      @added = []
      @cleared = 0
    end

    def clear
      @cleared += 1
    end

    def add(entity)
      @added << entity
    end
  end

  def test_closing_the_edit_context_unwinds_every_open_level
    model = FakeModel.new(3)
    Menu.close_active_contexts(model)

    assert_equal 3, model.closed
    assert_nil model.active_path
  end

  def test_selecting_a_root_leaves_the_edit_context_before_selecting
    model = FakeModel.new(2)
    root = Object.new

    Menu.select_root(root, model)

    assert_equal 2, model.closed, 'select_root must unwind the open edit context'
    assert_equal [root], model.selection.added
    assert_nil model.active_path
  end

  def test_a_model_context_selection_closes_nothing
    model = FakeModel.new(0)
    Menu.select_root(Object.new, model)

    assert_equal 0, model.closed
  end

  # A source-level guard: these paths rebuild or erase a root definition, so the
  # context must be closed before the rebuild rather than after it.
  def test_every_rebuild_path_closes_the_edit_context_first
    source = File.read(
      File.expand_path('../kitchen_crafter/native_context_menu.rb', __dir__),
      encoding: 'UTF-8'
    )
    assert_includes source, 'view ||= model && model.active_view'
    %w[mutate_document rebuild_standalone rebuild_document].each do |name|
      body = menu_method_source(source, name)
      close_at = body.index('close_active_contexts')
      refute_nil close_at, "#{name} does not leave the edit context"

      %w[start_operation entities.clear! rebuild_in_place].each do |marker|
        at = body.index(marker)
        next if at.nil?

        assert_operator close_at, :<, at,
                        "#{name} reaches #{marker} while a context is still open"
      end
    end
  end

  def menu_method_source(source, name)
    header = source.match(/^([ \t]*)def (?:self\.)?#{Regexp.escape(name)}(?=[(\s]).*$/)
    refute_nil header, "could not locate #{name}"
    tail = source[header.end(0)..]
    peer = tail.match(/^#{Regexp.escape(header[1])}def (?:self\.)?/)
    finish = peer ? header.end(0) + peer.begin(0) : source.length
    source[header.begin(0)...finish]
  end
  def test_drawer_profiles_are_checked_and_saved_through_the_native_menu
    entry = auto_document['modules'].first.merge('front' => 'drawers', 'drawers' => 3,
                                                 'drawer_profile' => '25_25_50')
    context = { root_type: :auto, entry: entry }
    menu = FakeMenu.new
    Menu.add_quick_front_menu(menu, context, auto_document, entry)
    equal = menu.find_item('Equal thirds · 33⅓ / 33⅓ / 33⅓')
    deep = menu.find_item('Deep bottom · 25 / 25 / 50')
    assert_equal Menu::MF_CHECKED, deep[:validation].call
    assert_equal Menu::MF_UNCHECKED, equal[:validation].call
    mutation = proc { |_context, _name, &block| block.call({}, entry) }
    Menu.stub(:mutate_entry, mutation) { equal[:action].call }
    assert_equal 'equal', entry['drawer_profile']
    Menu.stub(:mutate_entry, mutation) { deep[:action].call }
    assert_equal '25_25_50', entry['drawer_profile']
    settings = Menu.standalone_settings_from_entry({}, entry)
    assert_equal '25_25_50', settings['drawer_profile']
    Menu.apply_front!(entry, 'drawers', 4)
    assert_equal 'equal', entry['drawer_profile']
    Menu.apply_front!(entry, 'door')
    refute entry.key?('drawer_profile')
    refute Menu.standalone_settings_from_entry(settings, entry).key?('drawer_profile')
    assert_raises(ArgumentError) { Menu.apply_front!(entry, 'drawers', 2, '25_25_50') }
  end

  def test_every_cabinet_drawer_count_opens_a_profile_submenu
    entry = auto_document['modules'].first.merge(
      'front' => 'drawers', 'drawers' => 2, 'drawer_profile' => '30_70'
    )
    context = { root_type: :auto, entry: entry }
    menu = FakeMenu.new
    Menu.add_quick_front_menu(menu, context, auto_document, entry)

    assert_includes menu.all_labels, 'Equal halves · 50 / 50'
    assert_includes menu.all_labels, 'Deep bottom · 30 / 70'
    assert_includes menu.all_labels, 'Equal quarters · 25 / 25 / 25 / 25'
    assert_includes menu.all_labels, 'Deep bottom · 20 / 20 / 30 / 30'
    assert_includes menu.all_labels, 'Custom layout…'
    deep = menu.find_item('Deep bottom · 30 / 70')
    assert_equal Menu::MF_CHECKED, deep[:validation].call

    mutation = proc { |_context, _name, &block| block.call({}, entry) }
    equal = menu.find_item('Equal halves · 50 / 50')
    Menu.stub(:mutate_entry, mutation) { equal[:action].call }
    assert_equal 'equal', entry['drawer_profile']
  end

  def test_island_drawer_menu_uses_the_same_count_profiles
    recipe = IslandBuilder.default_recipe
    entry = recipe['modules'][1].merge(
      'front' => 'drawers', 'drawers' => 2, 'drawer_profile' => '30_70'
    )
    action = Menu.menu_actions_for('island_module', 'native').find do |item|
      item['command'].to_s == 'island.set_drawer_layout'
    end
    refute_nil action
    menu = FakeMenu.new
    Menu.add_island_action_submenu(
      menu, action, { module_id: entry['id'] }, recipe, entry
    )
    assert_includes menu.all_labels, '1 drawer'
    assert_includes menu.all_labels, 'Equal halves · 50 / 50'
    assert_includes menu.all_labels, 'Deep bottom · 30 / 70'
    assert_includes menu.all_labels, 'Equal quarters · 25 / 25 / 25 / 25'
    assert_includes menu.all_labels, 'Deep bottom · 20 / 20 / 30 / 30'
    deep = menu.find_item('Deep bottom · 30 / 70')
    assert_equal Menu::MF_CHECKED, deep[:validation].call
  end

  def test_edit_cabinet_is_first_and_common_drawer_counts_are_profile_submenus
    document = auto_document
    entry = document['modules'].first
    menu = FakeMenu.new
    Menu.populate(menu, root: Object.new, root_type: :auto, entry: entry, document: document)
    assert_equal 'Edit cabinet…', menu.labels.reject { |label| label == :separator }[1]
    front_menu = menu.children.find { |child| child.labels.include?('3 drawers') }
    refute_nil front_menu
    assert_includes front_menu.labels, '2 drawers'
    assert_includes front_menu.labels, '4 drawers'
    assert_includes front_menu.labels, 'More drawer counts'
    refute_includes front_menu.labels, '8 drawers'
  end

end

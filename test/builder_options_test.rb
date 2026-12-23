require 'minitest/autorun'
require 'minitest/mock' # Object#stub; Minitest 6 moved it to the minitest-mock gem

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/resizer'

# Load Main without constructing its SketchUp menu/toolbar. This keeps the
# lifecycle-option tests executable against the real Ruby methods.
module Sketchup
  def self.find_support_file(_name)
    nil
  end

  def self.require(path)
    Kernel.require(path)
  end

  def self.add_observer(_observer)
    nil
  end

  def self.remove_observer(_observer)
    nil
  end

  def self.active_model
    nil
  end
end

module KitchenCrafter
  module Main
    @ui_built = true
  end
end

require 'kitchen_crafter/main'

module UI
  def self.savepanel(*_args)
    nil
  end

  def self.messagebox(*_args)
    0
  end
end

class BuilderOptionsTest < Minitest::Test
  Builder = KitchenCrafter::Builder

  class MaterialStyleDefinitionFake
    def initialize(attributes)
      @attributes = attributes
    end

    def attribute_dictionary(dictionary)
      dictionary == Builder::ADICT ? @attributes : nil
    end
  end

  class MaterialStyleInstanceFake
    def initialize(attributes)
      @definition = MaterialStyleDefinitionFake.new(attributes)
    end

    def definition
      @definition
    end
  end

  class FinishMaterialFake
    attr_accessor :name, :color, :texture

    def initialize(name, texture = nil)
      @name = name
      @texture = texture
      @attributes = {}
    end

    def get_attribute(dictionary, key, default = nil)
      @attributes.fetch([dictionary, key], default)
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end
  end

  class FinishMaterialsFake
    include Enumerable

    def initialize(*materials)
      @materials = {}
      materials.each { |material| @materials[material.name] = material }
    end

    def [](name)
      @materials[name]
    end

    def add(name)
      material = FinishMaterialFake.new(name)
      @materials[name] = material
      material
    end

    def each(&block)
      @materials.values.each(&block)
    end
  end

  FinishModelFake = Struct.new(:materials)

  class FinishTreeDefinitionFake
    attr_accessor :entities, :name, :instances

    def initialize(name, entities = [])
      @name = name
      @entities = entities
      @instances = []
      @attributes = {}
    end

    def get_attribute(dictionary, key, default = nil)
      @attributes.fetch([dictionary, key], default)
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end

    def attribute_dictionary(dictionary)
      return nil unless dictionary == Builder::ADICT

      @attributes
    end
  end

  class FinishTreeNodeFake
    attr_accessor :definition, :material, :name

    def initialize(name, definition)
      @name = name
      @definition = definition
      @attributes = {}
      definition.instances << self
    end

    def get_attribute(dictionary, key, default = nil)
      @attributes.fetch([dictionary, key], default)
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end
  end

  class FinishTreeFaceFake
    attr_accessor :material, :back_material
    attr_reader :normal

    def initialize(normal)
      @normal = normal
    end
  end

  def test_selection_finish_payload_rejects_external_material_and_shows_plugin_default
    texture = Struct.new(:filename, :width, :height).new('/outside/oak.jpg', 24, 48)
    external = FinishMaterialFake.new('Native Oak', texture)
    model = FinishModelFake.new(FinishMaterialsFake.new(external))
    settings = {
      'ftype' => 'material', 'fvalue' => external.name,
      'mat_mode' => 'fronts_only',
      'finish_slots' => JSON.generate(
        'fronts_only' => { 'type' => 'material', 'value' => external.name }
      )
    }

    payload = KitchenCrafter::Main.dialog_finish_settings(settings, model)

    assert_equal false, payload['finish_ui_managed']
    assert_equal 'color', payload['ftype']
    assert_equal '#F5F2ED', payload['fvalue']
    refute_includes JSON.generate(payload['finish_slots']), external.name
    assert_nil KitchenCrafter::Main.resolve_finish(model, 'material', external.name)
  end

  def test_plugin_uploaded_material_is_the_only_material_identity_restored_to_the_dialog
    owned = FinishMaterialFake.new('Kitchen Crafter Finish - Oak')
    KitchenCrafter::Main.mark_plugin_finish_material(owned, 'upload')
    model = FinishModelFake.new(FinishMaterialsFake.new(owned))

    payload = KitchenCrafter::Main.dialog_finish_settings(
      {
        'ftype' => 'material', 'fvalue' => owned.name,
        'finish_scope' => 'fronts_only'
      },
      model
    )

    assert_equal true, payload['finish_ui_managed']
    assert_equal 'material', payload['ftype']
    assert_equal owned.name, payload['fvalue']
    assert_same owned,
                KitchenCrafter::Main.resolve_finish(model, 'material', owned.name)
  end

  def test_plugin_color_allocation_never_adopts_a_same_named_native_material
    collision = FinishMaterialFake.new('Kitchen Crafter Finish #AABBCC')
    collision.color = :native_color
    materials = FinishMaterialsFake.new(collision)
    model = FinishModelFake.new(materials)

    owned = KitchenCrafter::Main.color_material(model, '#aabbcc')

    refute_same collision, owned
    assert_equal :native_color, collision.color
    assert KitchenCrafter::Main.plugin_finish_material?(owned)
    assert_equal 'Kitchen Crafter Finish #AABBCC (2)', owned.name
  end

  def test_native_texture_overrides_round_trip_by_semantic_tree_path
    normal = Struct.new(:x, :y, :z).new(0, -1, 0)
    texture = Struct.new(:filename, :width, :height).new('/outside/oak.jpg', 24, 48)
    native = FinishMaterialFake.new('Native Oak', texture)

    old_face = FinishTreeFaceFake.new(normal)
    old_face.material = native
    old_leaf_definition = FinishTreeDefinitionFake.new('Door leaf', [old_face])
    old_leaf_definition.set_attribute(Builder::ADICT, 'part_family', 'Front')
    old_leaf = FinishTreeNodeFake.new('Leaf', old_leaf_definition)
    old_leaf.material = native
    old_root = FinishTreeNodeFake.new(
      'Cabinet', FinishTreeDefinitionFake.new('Cabinet definition', [old_leaf])
    )

    snapshot = KitchenCrafter::Main.capture_native_texture_overrides(old_root)

    new_face = FinishTreeFaceFake.new(normal)
    new_leaf_definition = FinishTreeDefinitionFake.new('Door leaf rebuilt', [new_face])
    new_leaf_definition.set_attribute(Builder::ADICT, 'part_family', 'Front')
    new_leaf = FinishTreeNodeFake.new('Leaf', new_leaf_definition)
    new_root = FinishTreeNodeFake.new(
      'Cabinet', FinishTreeDefinitionFake.new('Cabinet definition rebuilt', [new_leaf])
    )
    restored = KitchenCrafter::Main.restore_native_texture_overrides(
      new_root, snapshot
    )

    assert_operator restored, :>=, 2
    assert_same native, new_leaf.material
    assert_same native, new_face.material
  end

  def test_material_style_clipboard_contains_finish_state_without_structure_or_hardware
    source = MaterialStyleInstanceFake.new(
      'category' => 'Base', 'width' => 600, 'height' => 880, 'depth' => 619,
      'front' => 'door', 'handle_style' => 'bar', 'ftype' => 'material',
      'fvalue' => 'Oak veneer', 'mat_mode' => 'full', 'finish_scope' => 'full',
      'finish_slots' => JSON.generate(
        'fronts_only' => { 'type' => 'material', 'value' => 'Oak veneer' }
      ), 'panel_direction' => false, 'texture_direction' => 'horizontal',
      'texture_width' => 610.0, 'texture_height' => 2440.0,
      'texture_rotation' => 90, 'texture_offset_x' => 12.0,
      'texture_offset_y' => 4.0, 'texture_match' => 'slip_match'
    )

    style = KitchenCrafter::Main.copy_material_style(source)

    assert_equal 'material', style['ftype']
    assert_equal 'Oak veneer', style['fvalue']
    assert_equal 'full', style['opts']['finish_scope']
    assert_equal false, style['opts']['panel_direction']
    assert_equal 'horizontal', style['opts']['texture_direction']
    assert_equal 90, style['opts']['texture_rotation']
    assert_equal({
      'fronts_only' => { 'type' => 'material', 'value' => 'Oak veneer' }
    }, style['opts']['finish_slots'])
    refute style['opts'].key?('width')
    refute style['opts'].key?('front')
    refute style['opts'].key?('handle_style')
  end

  def test_file_url_escapes_question_marks_in_paths
    assert_equal 'file:///tmp/thumbnail%3Fdraft.png',
                 KitchenCrafter::Main.file_url('/tmp/thumbnail?draft.png')
  end

  def test_generated_thumbnail_urls_accept_every_style_and_ignore_partial_files
    main = KitchenCrafter::Main
    source = File.expand_path(
      '../kitchen_crafter/thumbs/base_300_door__scandi.png', __dir__
    )
    png = File.binread(source)

    Dir.mktmpdir('kcs-generated-thumbs') do |root|
      with_generated_thumbs_dir(root) do
        key = 'base_300_door'
        main::STYLES.each do |style|
          path = main.generated_thumbnail_path(key, style[:key])
          FileUtils.mkdir_p(File.dirname(path))
          File.binwrite(path, png)
        end

        urls = main.builtin_thumbnail_urls(key)
        assert_equal main::STYLES.map { |style| style[:key] }.sort, urls.keys.sort
        urls.values.each do |url|
          assert_match(%r{\Afile://}, url)
          assert_match(%r{\?v=\d+-\d+-\d+\z}, url)
        end

        invalid = main.generated_thumbnail_path(key, 'smooth')
        File.binwrite(invalid, 'partial render' * 200)
        refute main.usable_thumbnail_file?(invalid)
        refute main.builtin_thumbnail_urls(key).key?('smooth')
      end
    end
  end

  def test_shipped_thumbnail_inventory_contains_only_usable_pngs
    main = KitchenCrafter::Main
    files = Dir.glob(File.join(main::THUMBS_DIR, '*.png'))

    refute_empty files
    invalid = files.reject { |path| main.usable_thumbnail_file?(path) }
    assert_empty invalid, "invalid shipped thumbnails: #{invalid.join(', ')}"
  end

  class ObserverSelectionFake
    attr_reader :added_observers, :removed_observers

    def initialize
      @added_observers = []
      @removed_observers = []
    end

    def add_observer(observer)
      @added_observers << observer
      true
    end

    def remove_observer(observer)
      @removed_observers << observer
      true
    end
  end

  class ObserverModelFake
    attr_reader :selection

    def initialize(selection)
      @selection = selection
    end
  end

  def test_managed_edit_token_stays_bound_to_the_root_that_was_opened
    main = KitchenCrafter::Main
    first = Object.new
    second = Object.new
    [first, second].each do |entity|
      entity.define_singleton_method(:definition) { Object.new }
      entity.define_singleton_method(:valid?) { true }
    end
    selection = Object.new
    selection.define_singleton_method(:to_a) { [second] }
    model = ObserverModelFake.new(selection)
    settings = { 'auto_layout_role' => 'root' }

    Builder.stub(:settings_of, lambda { |entity|
      (entity.equal?(first) || entity.equal?(second)) ? settings : nil
    }) do
      token = main.register_managed_edit_target(model, first, 'auto')

      assert_same second, main.resolve_managed_edit_target(model, 'auto'),
                  'legacy selection fallback did not follow the current selection'
      assert_same first, main.resolve_managed_edit_target(model, 'auto', token),
                  'the session token was replaced by another selected Auto root'

      error = assert_raises(ArgumentError) do
        main.resolve_managed_edit_target(model, 'auto', "#{token}-stale")
      end
      assert_match(/no longer available/, error.message)
    end
  ensure
    main.clear_managed_edit_target if main
  end

  # Cabinets moved with the Move tool while the panel had the kitchen loaded
  # used to be put back by the panel's Update: its recipe predates the move.
  def test_panel_update_keeps_cabinets_moved_after_the_kitchen_was_loaded
    main = KitchenCrafter::Main
    layout = KitchenCrafter::LayoutBuilder
    stored = KitchenCrafter::LayoutPlanner.generate(
      KitchenCrafter::PlanningRequest.normalize(
        'seed' => 42,
        'layout_preferences' => { 'fridge_side' => 'left', 'sink_gap' => 'adjacent' },
        'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
                     'room_facing_normal_status' => 'user_confirmed' }]
      )
    )
    base_ids = ->(recipe) { recipe['runs'][0]['levels']['base']['module_ids_start_to_end'] }
    ids = base_ids.call(stored).dup
    # Sink straight beside the hob: kept as arranged, like Switch With Cabinet.
    moved_ids = [ids[0], ids[1], ids[3], ids[4], ids[2]]
    moved = JSON.parse(JSON.generate(stored))
    base_ids.call(moved).replace(moved_ids)
    copy = ->(recipe) { JSON.parse(JSON.generate(recipe)) }
    root = Object.new
    live = [stored, { changed: false }]

    layout.stub(:recipe_from_settings, ->(_settings) { copy.call(stored) }) do
      layout.stub(:live_ordered_recipe, ->(_root, _recipe) { [copy.call(live[0]), live[1]] }) do
        Builder.stub(:settings_of, ->(_entity) { {} }) do
          loaded = main.loaded_live_arrangement(root, {})
          assert_nil loaded[:recipe], 'nothing had moved when the panel loaded'
          main.instance_variable_set(:@managed_edit_target,
                                     entity: root, arrangement: loaded)
          live.replace([moved, { changed: true }])
          sent = copy.call(stored)
          sent['build_settings']['seamless_worktop'] = true

          main.stub(:keep_moved_cabinets?, true) do
            kept = main.update_recipe_with_live_arrangement(root, sent)
            assert_equal moved_ids, base_ids.call(kept)
            assert_equal true, kept['build_settings']['seamless_worktop'],
                         "the panel's own change must still be applied"
          end
          main.stub(:keep_moved_cabinets?, false) do
            assert_same sent, main.update_recipe_with_live_arrangement(root, sent)
          end
          # A run the panel itself rearranged keeps the panel's order.
          mine = copy.call(sent)
          base_ids.call(mine).reverse!
          main.stub(:keep_moved_cabinets?, -> { flunk 'nothing to merge, nothing to ask' }) do
            assert_same mine, main.update_recipe_with_live_arrangement(root, mine)
          end
        end
      end
    end
  ensure
    main.clear_managed_edit_target if main
  end

  class PlacementBehaviorFake
    attr_accessor :always_face_camera, :is2d
  end

  class PlacementDefinitionFake
    attr_reader :behavior

    def initialize
      @behavior = PlacementBehaviorFake.new
      @attributes = {}
    end

    def valid?
      true
    end

    def set_attribute(dictionary, key, value)
      (@attributes[dictionary] ||= {})[key] = value
    end

    def get_attribute(dictionary, key, fallback = nil)
      (@attributes[dictionary] || {}).fetch(key, fallback)
    end
  end

  class PlacementDefinitionsFake
    def initialize
      @definition = PlacementDefinitionFake.new
    end

    def [](name)
      nil
    end

    def add(_name)
      @definition
    end
  end

  class PlacementModelFake
    attr_reader :definitions

    def initialize
      @definitions = PlacementDefinitionsFake.new
    end
  end

  class OrphanDefinitionFake
    attr_reader :name, :instances

    def initialize(name, dictionaries = {}, instances = [])
      @name = name
      @dictionaries = dictionaries
      @instances = instances
    end

    def attribute_dictionary(dictionary)
      @dictionaries[dictionary]
    end
  end

  class DictionaryInstanceFake
    attr_reader :definition

    def initialize(definition, dictionaries = {})
      @definition = definition
      @dictionaries = dictionaries
    end

    def attribute_dictionary(dictionary)
      @dictionaries[dictionary]
    end
  end

  class OrphanDefinitionsFake
    attr_reader :removed

    def initialize(definitions)
      @definitions = definitions
      @removed = []
    end

    def to_a
      @definitions.dup
    end

    def remove(definition)
      @removed << definition
      @definitions.delete(definition)
    end
  end

  class CascadingOrphanDefinitionsFake < OrphanDefinitionsFake
    def initialize(definitions, cascade)
      super(definitions)
      @cascade = cascade
    end

    def remove(definition)
      super
      Array(@cascade[definition]).each { |dependent| dependent.instances.clear }
    end
  end

  OrphanModelFake = Struct.new(:definitions)

  class SinkFakeEntities
    attr_reader :groups

    def initialize
      @groups = []
    end

    def add_group
      SinkFakeGroup.new.tap { |group| @groups << group }
    end
  end

  class SinkFakeGroup
    attr_accessor :name, :material
    attr_reader :entities

    def initialize
      @entities = SinkFakeEntities.new
    end
  end

  class SinkFakeDefinition
    attr_reader :entities

    def initialize
      @entities = SinkFakeEntities.new
      @attributes = {}
    end

    def set_attribute(dict, key, value)
      @attributes[[dict, key]] = value
    end

    def get_attribute(dict, key, fallback = nil)
      @attributes.fetch([dict, key], fallback)
    end

    def delete_attribute(dict, key)
      @attributes.delete([dict, key])
    end
  end

  class WorktopCabinetFake < SinkFakeDefinition
    attr_accessor :definition, :name

    def initialize(definition)
      super()
      @definition = definition
    end
  end

  def test_continuous_worktop_keeps_individual_metadata_on_shared_cabinets
    definition = SinkFakeDefinition.new
    first = WorktopCabinetFake.new(definition)
    second = WorktopCabinetFake.new(definition)
    definition.define_singleton_method(:instances) { [first, second] }
    base = {
      'category' => 'Base', 'front' => 'door', 'style' => 'scandi',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'countertop' => true, 'upstand' => true,
      'upstand_height' => 125, 'upstand_thickness' => 18
    }
    metadata = [
      { 'label' => 'Left cabinet', 'note_text' => 'Water shutoff access',
        'note_url' => 'https://example.com/left', 'note_category' => 'plumbing',
        'locked' => true, 'swing_override' => 'left' },
      { 'label' => 'Right cabinet', 'note_text' => 'Socket access',
        'note_category' => 'electrical', 'locked' => false,
        'swing_override' => 'right' }
    ]
    settings = {}
    [first, second].each_with_index do |cabinet, index|
      settings[cabinet] = base.merge(metadata[index])
      metadata[index].each { |key, value| cabinet.set_attribute(Builder::ADICT, key, value) }
    end
    rebuilds = []
    rebuild = lambda do |_model, target, spec, _style, _stamp, opts|
      rebuilds << target
      refute opts[:countertop]
      assert opts[:layout_worktop], 'the shared slab must continue to support each upstand'
      upstand = Builder.finishing_part_specs(spec, opts).find { |part| part[:kind] == :upstand }
      refute_nil upstand
      assert_equal [125.0, 18.0], upstand.values_at(:height, :depth)
    end
    KitchenCrafter::Main.stub(:rebuild_with_finishes, rebuild) do
      KitchenCrafter::ContinuousWorktop.remove_cabinet_worktops(
        Object.new, [first, second], settings
      )
    end
    assert_equal [definition], rebuilds, 'equivalent cabinets must still rebuild together'
    [first, second].each_with_index do |cabinet, index|
      metadata[index].each do |key, value|
        assert_equal value, cabinet.get_attribute(Builder::ADICT, key), key
      end
      assert_equal metadata[index]['label'], cabinet.name
    end
    assert_nil second.get_attribute(Builder::ADICT, 'note_url')
    assert_equal true, settings[first]['countertop'], 'the snapshot must remain unchanged'
  end

  def test_continuous_worktop_isolates_the_selected_batch_from_other_copies
    original = SinkFakeDefinition.new
    replacement = SinkFakeDefinition.new
    selected = [WorktopCabinetFake.new(original), WorktopCabinetFake.new(original)]
    unselected = WorktopCabinetFake.new(original)
    original.define_singleton_method(:instances) { selected + [unselected] }
    stamp = { 'category' => 'Base', 'front' => 'door', 'width' => 600,
              'height' => 880, 'depth' => 619, 'countertop' => true }
    settings = selected.each_with_object({}) { |cabinet, result| result[cabinet] = stamp.dup }
    rebuilds = []
    release = lambda do |cabinet|
      assert_same selected.first, cabinet
      cabinet.definition = replacement
      cabinet
    end
    Builder.stub(:release_shared_part, release) do
      KitchenCrafter::Main.stub(:rebuild_with_finishes, lambda { |_model, definition, *_args|
        rebuilds << definition
      }) do
        KitchenCrafter::ContinuousWorktop.remove_cabinet_worktops(Object.new, selected, settings)
      end
    end
    assert_equal [replacement], rebuilds
    assert selected.all? { |cabinet| cabinet.definition.equal?(replacement) }
    assert_same original, unselected.definition
  end

  def test_shared_worktop_support_survives_later_cabinet_rebuilds
    definition = SinkFakeDefinition.new
    definition.entities.define_singleton_method(:clear!) { nil }
    spec = { category: 'Base', front: :door, width: 600, height: 880, depth: 619 }
    Builder.stamp(definition, spec, 'scandi', countertop: false,
                  upstand: true, layout_worktop: true)
    assert_equal true, definition.get_attribute(Builder::ADICT, 'layout_worktop')

    # A direct update omits the internal support option. Its stamped value
    # must survive, just as it does through the stamp-to-options resize path.
    with_builder_stubs(populate: ->(*_args) {}, build_finishing_parts: ->(*_args) {},
                       tag_opencutlist_materials: ->(*_args) {}) do
      Builder.rebuild(nil, definition, spec, 'scandi', nil,
                      countertop: false, upstand: true)
    end
    assert_equal true, definition.get_attribute(Builder::ADICT, 'upstand')
    assert_equal true, definition.get_attribute(Builder::ADICT, 'layout_worktop')
    _spec, _style, opts = KitchenCrafter::Main.spec_opts_from_stamp(
      'category' => 'Base', 'front' => 'door', 'width' => 600,
      'height' => 880, 'depth' => 619, 'countertop' => false,
      'upstand' => true, 'layout_worktop' => true
    )
    assert_equal true, opts[:layout_worktop]
    assert Builder.builds_upstand?(spec, opts)

    with_builder_stubs(populate: ->(*_args) {}, build_finishing_parts: ->(*_args) {},
                       tag_opencutlist_materials: ->(*_args) {}) do
      Builder.rebuild(nil, definition, spec, 'scandi', nil,
                      countertop: false, upstand: true, layout_worktop: false)
    end
    assert_equal false, definition.get_attribute(Builder::ADICT, 'upstand')
    assert_equal false, definition.get_attribute(Builder::ADICT, 'layout_worktop')
  end

  CONSTRUCTION_DEFAULTS = {
    panel_thickness: 18.0,
    back_thickness: 16.0,
    front_thickness: 19.0,
    front_reveal: 2.0,
    frame_width: 58.0,
    panel_recess: 8.0,
    edge_radius: 0.8,
    service_void: 50.0,
    detail_quality: 'standard',
    countertop_profile: 'bullnose',
    countertop_thickness: 20.0,
    finish_panel_thickness: 19.0,
    upstand_height: 100.0,
    upstand_thickness: 20.0,
    cooktop_oven_gap: 10.0,
    shelf_pin_mode: 'none',
    joinery: 'confirmat',
    sink_family: 'auto',
    sink_model: 'apron_ceramic',
    sink_clips: true,
    sink_silicone: true,
    sink_waste: true,
    moisture_liner: true,
    plinth_feet: false,
    # nil means "no override": a hand-placed corner keeps assuming the classic
    # 600/370 flanking runs. Only the Auto layout supplies its real band depth.
    corner_run_depth: nil
  }.freeze

  def test_construction_defaults_match_the_authoritative_ui_contract
    assert_equal CONSTRUCTION_DEFAULTS, Builder.normalize_construction_opts({})
    assert_equal CONSTRUCTION_DEFAULTS, Builder::CONSTRUCTION_DEFAULTS
  end

  def test_generated_definitions_are_fixed_three_dimensional_placeable_components
    definition = Builder.add_definition(PlacementModelFake.new, 'Catalog cabinet')

    assert_equal false, definition.behavior.always_face_camera
    assert_equal false, definition.behavior.is2d
    assert_equal Builder::DEFINITION_OWNER_VALUE,
                 definition.get_attribute(
                   Builder::ADICT, Builder::DEFINITION_OWNER_ATTRIBUTE
                 )
  end

  def test_orphan_cleanup_only_removes_scoped_definitions_that_became_unused
    retained_plugin = OrphanDefinitionFake.new(
      'Door 1', Builder::ADICT => {
        Builder::DEFINITION_OWNER_ATTRIBUTE => Builder::DEFINITION_OWNER_VALUE
      }
    )
    retained_legacy = OrphanDefinitionFake.new(
      'Old Drawer 1', Builder::LEGACY_ADICT => { 'category' => 'Base' }
    )
    user_door = OrphanDefinitionFake.new(
      'Door Library Asset', 'dynamic_attributes' => { 'onclick' => 'ANIMATE(...)' }
    )
    user_drawer = OrphanDefinitionFake.new(
      'Corner Drawer Vendor Part', 'dynamic_attributes' => { 'name' => 'drawer' }
    )
    rebuilt_plugin = OrphanDefinitionFake.new(
      'Door 2', { Builder::ADICT => { 'category' => 'Base' } }, [Object.new]
    )
    unrelated_current_dictionary = OrphanDefinitionFake.new(
      'User Notes', Builder::ADICT => { 'note_text' => 'keep this asset' }
    )
    definitions = OrphanDefinitionsFake.new(
      [retained_plugin, retained_legacy, user_door, user_drawer,
       rebuilt_plugin, unrelated_current_dictionary]
    )
    model = OrphanModelFake.new(definitions)
    cleanup_scope = KitchenCrafter::Main.capture_plugin_definition_cleanup_scope(model)
    rebuilt_plugin.instances.clear

    KitchenCrafter::Main.purge_plugin_orphans(model, cleanup_scope)

    assert_equal [rebuilt_plugin], definitions.removed
    assert Builder.definition_owned?(retained_plugin)
    assert Builder.definition_owned?(retained_legacy)
    refute Builder.definition_owned?(user_door)
    refute Builder.definition_owned?(user_drawer)
    refute Builder.definition_owned?(unrelated_current_dictionary)
    assert_includes definitions.to_a, retained_plugin
    assert_includes definitions.to_a, retained_legacy
    assert_includes definitions.to_a, user_door
    assert_includes definitions.to_a, user_drawer
    assert_includes definitions.to_a, unrelated_current_dictionary
  end

  def test_cancelled_placement_cleanup_is_safe_without_definition_list_remove
    definition = OrphanDefinitionFake.new(
      'Cancelled cabinet', Builder::ADICT => {
        Builder::DEFINITION_OWNER_ATTRIBUTE => Builder::DEFINITION_OWNER_VALUE
      }
    )
    old_definition_list = Struct.new(:definitions) do
      def to_a
        definitions
      end
    end.new([definition])

    result = KitchenCrafter::Main.remove_unused_plugin_definition(
      OrphanModelFake.new(old_definition_list), definition
    )

    refute result
    assert_equal [definition], old_definition_list.to_a
  end

  def test_scoped_orphan_cleanup_rechecks_parts_orphaned_by_container_removal
    nested = OrphanDefinitionFake.new(
      'Nested panel',
      { Builder::ADICT => { 'part' => true } },
      [Object.new]
    )
    root = OrphanDefinitionFake.new(
      'Cabinet root',
      { Builder::ADICT => { 'category' => 'Base' } },
      [Object.new]
    )
    definitions = CascadingOrphanDefinitionsFake.new(
      [nested, root], root => [nested]
    )
    model = OrphanModelFake.new(definitions)
    cleanup_scope = KitchenCrafter::Main.capture_plugin_definition_cleanup_scope(model)
    root.instances.clear

    removed = KitchenCrafter::Main.purge_plugin_orphans(model, cleanup_scope)

    assert_equal 2, removed
    assert_equal [root, nested], definitions.removed
    assert_empty definitions.to_a
  end

  def test_settings_merge_legacy_and_current_definition_and_instance_metadata
    definition = OrphanDefinitionFake.new(
      'Legacy cabinet',
      {
        Builder::LEGACY_ADICT => {
          'category' => 'Base', 'width' => 600, 'ftype' => 'legacy-finish'
        },
        Builder::ADICT => { 'ftype' => 'color', 'fvalue' => '#224466' }
      }
    )
    instance = DictionaryInstanceFake.new(
      definition,
      Builder::LEGACY_ADICT => { 'note_text' => 'legacy note', 'locked' => false },
      Builder::ADICT => { 'note_text' => 'current note' }
    )

    settings = Builder.settings_of(instance)

    assert_equal 'Base', settings['category']
    assert_equal 600, settings['width']
    assert_equal 'color', settings['ftype']
    assert_equal '#224466', settings['fvalue']
    assert_equal 'current note', settings['note_text']
    assert_equal false, settings['locked']
  end

  def test_catalog_internal_failure_is_not_disguised_as_an_empty_success
    main = KitchenCrafter::Main
    failure = proc { raise RuntimeError, 'simulated unit lookup failure' }

    error = assert_raises(RuntimeError) do
      capture_io { main.stub(:display_unit, failure) { main.read_catalog } }
    end

    assert_equal 'simulated unit lookup failure', error.message
  end

  def test_catalog_attachment_models_survive_json_option_ingress
    parsed = KitchenCrafter::Main.parse_opts(
      JSON.generate(
        'appliance_model' => 'generic_oven_600',
        'cooktop_model' => 'generic_induction_600',
        'hood_model' => 'integrated_hood_600'
      )
    )

    assert_equal 'generic_oven_600', parsed[:appliance_model]
    assert_equal 'generic_induction_600', parsed[:cooktop_model]
    assert_equal 'integrated_hood_600', parsed[:hood_model]
  end

  def test_parse_opts_does_not_turn_string_false_into_true
    parsed = KitchenCrafter::Main.parse_opts(
      JSON.generate(
        'panel_direction' => 'false', 'hide_interior' => 'false',
        'show_appliance_models' => 'false',
        'plinth_feet' => '0', 'sink_clips' => 'no',
        'finish_modified_in_plugin' => 'false', 'feng_shui' => '0'
      )
    )

    assert_equal false, parsed[:panel_direction]
    assert_equal false, parsed[:hide_interior]
    assert_equal false, parsed[:show_appliance_models]
    assert_equal false, parsed[:plinth_feet]
    assert_equal false, parsed[:sink_clips]
    assert_equal false, parsed[:finish_modified_in_plugin]
    assert_equal false, parsed[:feng_shui]
  end

  def test_integrated_hood_resolves_a_json_model_reference
    reference = { 'id' => 'generic_hood_wall_low', 'version' => 1 }

    product = Builder.integrated_hood_product(reference)

    refute_nil product
    assert_equal 'generic_hood_wall_low', product[:model]
    assert_equal Builder::INTEGRATED_HOOD_LOW_FRONT,
                 Builder.integrated_hood_front_for_model(reference)
  end

  def test_main_rebuild_options_keep_a_fitted_catalog_cooktop
    _spec, _style, opts = KitchenCrafter::Main.spec_opts_from_stamp(
      'category' => 'Base', 'front' => 'door',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'cooktop_model' => 'generic_hob_600'
    )

    assert_equal 'generic_hob_600', opts[:cooktop_model]
  end

  def test_builtin_row_presets_publish_their_complete_layout_to_the_dialog
    main = KitchenCrafter::Main
    catalog = nil
    main.stub(:user_presets, []) { catalog = main.read_catalog }

    custom = catalog.detect { |card| card['file'] == 'base_600_drawer_door' }
    display = catalog.detect { |card| card['file'] == 'tall_600_display_2080' }
    refute_nil custom
    refute_nil display
    custom_rows = custom['rows'].map do |row|
      [row['type'], row['height'], row['style'], row['shelves']]
    end
    display_rows = display['rows'].map do |row|
      [row['type'], row['height'], row['style'], row['shelves']]
    end
    assert_equal [['drawer', 200, nil, nil], ['door', 600, nil, nil]],
                 custom_rows
    assert_equal [['door', 800, 'glass', 2], ['door', 1200, 'shaker', 3]],
                 display_rows
  end

  def test_builtin_catalog_publishes_the_25_25_50_drawer_product
    main = KitchenCrafter::Main
    catalog = nil
    main.stub(:user_presets, []) { catalog = main.read_catalog }

    drawer = catalog.detect { |card| card['file'] == 'base_600_3drawer_25_25_50' }
    refute_nil drawer
    assert_equal ['drawers', 3, '25_25_50'],
                 drawer.values_at('front', 'drawers', 'drawer_profile')
    assert_includes drawer['name'], '25/25/50'
    assert_equal '../thumbs/base_600_3drawer_25_25_50__scandi.png',
                 drawer['thumbs']['scandi']
    assert_equal drawer['thumbs']['scandi'], drawer['thumb']
  end

  def test_wall_mounted_hood_is_listed_with_accessories_but_builds_as_wall
    main = KitchenCrafter::Main
    catalog = nil
    main.stub(:display_unit, [1000.0, 'm', 3]) do
      main.stub(:user_presets, []) { catalog = main.read_catalog }
    end

    hood = catalog.detect { |card| card['file'] == 'wall_mounted_hood_598' }
    refute_nil hood
    assert_equal 'Accessories', hood['category']
    assert_equal 'Wall', hood['build_category']
    assert_equal 'wall_mounted_hood_598', hood['front']
    assert_equal [600, 630, 471], hood.values_at('wmm', 'hmm', 'dmm')
    assert_equal [0.6, 0.63, 0.471], hood.values_at('dw', 'dh', 'dd')
    assert_equal '0.598 m stainless wall-mounted extractor hood', hood['name']
  end

  def test_auto_build_settings_preserve_the_complete_builder_option_bag
    settings = KitchenCrafter::Main.auto_build_settings(
      'smooth',
      panel_thickness: 16,
      back_thickness: 12,
      detail_quality: 'draft',
      handle_style: 'knob',
      base: 'legs',
      plinth_feet: true
    )

    options = settings['builder_options']
    assert_equal 16.0, options['panel_thickness']
    assert_equal 12.0, options['back_thickness']
    assert_equal 'draft', options['detail_quality']
    assert_equal 'knob', options['handle_style']
    assert_equal 'legs', options['base']
    assert_equal true, options['plinth_feet']
  end

  def test_typed_g_auto_controls_become_a_terminal_peninsula_request
    main = KitchenCrafter::Main
    request = main.auto_planning_request(
      {
      'shape' => 'g', 'run_length' => 3000, 'leg_b_length' => 2600,
      'leg_c_length' => 2400, 'peninsula_length' => 1000, 'seed' => 4,
      'fridge_side' => 'left', 'sink_gap' => 'adjacent',
      'oven_sink_gap' => 'one_cabinet', 'feng_shui' => false
      }, 'smooth')

    assert_equal 'g', request['topology']['label']
    assert_equal %w[A B C D], request['runs'].map { |run| run['source_run_id'] }
    assert_equal 'peninsula', request['runs'].last['kind']
    assert_equal 'start', request['topology']['parent_end']
    assert_equal 'end', request['topology']['peninsula_end']
    assert request['runs'].all? do |run|
      run['room_facing_normal_status'] == 'user_confirmed'
    end

    recipe = KitchenCrafter::LayoutPlanner.generate(request)
    assert_equal 'g', recipe['display_label']
    assert_equal 1, recipe['runs'].count { |run| run['kind'] == 'peninsula' }
    assert_equal 'peninsula_terminal', recipe['joins'].last['type']
  end

  def test_typed_u_auto_controls_become_three_connected_wall_runs
    main = KitchenCrafter::Main
    request = main.auto_planning_request(
      { 'shape' => 'u', 'run_length' => 3600, 'leg_b_length' => 2400,
        'leg_c_length' => 2200, 'seed' => 5, 'fridge_side' => 'right',
        'sink_gap' => 'one_cabinet', 'oven_sink_gap' => 'one_cabinet' }, 'smooth'
    )

    assert_equal 'u', request['topology']['label']
    assert_equal %w[A B C], request['runs'].map { |run| run['source_run_id'] }
    assert request['runs'].all? { |run| run['kind'] == 'wall' }
    assert request['runs'].all? { |run| run['origin_mm'].is_a?(Array) && run['direction'].is_a?(Array) }

    recipe = KitchenCrafter::LayoutPlanner.generate(request)
    assert_equal 'u', recipe['display_label']
    assert_equal 3, recipe['runs'].length
    assert_equal 2, recipe['joins'].length
  end

  def test_typed_galley_auto_controls_become_two_parallel_wall_runs
    main = KitchenCrafter::Main
    request = main.auto_planning_request(
      { 'shape' => 'galley', 'run_length' => 3600, 'leg_b_length' => 3300,
        'seed' => 6, 'fridge_side' => 'right', 'sink_gap' => 'adjacent',
        'oven_sink_gap' => 'one_cabinet' }, 'smooth'
    )

    assert_equal 'galley', request['topology']['label']
    assert_equal %w[A B], request['runs'].map { |run| run['source_run_id'] }
    assert request['runs'].all? { |run| run['kind'] == 'wall' }
    assert request['runs'].all? { |run| run['origin_mm'].is_a?(Array) && run['direction'].is_a?(Array) }

    recipe = KitchenCrafter::LayoutPlanner.generate(request)
    assert_equal 'galley', recipe['display_label']
    assert_equal 2, recipe['runs'].length
    assert_empty recipe['joins']
  end

  def test_auto_fridge_side_defaults_right_and_migrates_legacy_random
    main = KitchenCrafter::Main
    default_request = main.auto_planning_request(
      { 'run_length' => 3000, 'sink_gap' => 'adjacent',
        'oven_sink_gap' => 'adjacent' }, 'smooth'
    )
    legacy_request = main.auto_planning_request(
      { 'run_length' => 3000, 'fridge_side' => 'random',
        'sink_gap' => 'adjacent', 'oven_sink_gap' => 'random' }, 'smooth'
    )

    assert_equal 'right', default_request['layout_preferences']['fridge_side']
    assert_equal 'right', legacy_request['layout_preferences']['fridge_side']
    assert_equal 'one_cabinet', default_request['layout_preferences']['oven_sink_gap']
    assert_equal 'one_cabinet', legacy_request['layout_preferences']['oven_sink_gap']
  end

  def test_planning_request_canonicalizes_the_legacy_adjacent_cooking_gap
    request = KitchenCrafter::PlanningRequest.normalize(
      'runs' => [{ 'id' => 'A', 'kind' => 'wall',
                   'clear_length_mm' => 3000,
                   'room_facing_normal_status' => 'user_confirmed' }],
      'layout_preferences' => { 'oven_sink_gap' => 'adjacent' }
    )

    assert_equal 'one_cabinet',
                 request['layout_preferences']['oven_sink_gap']
  end

  def test_auto_planning_preserves_the_legacy_dishwasher_policy
    request = KitchenCrafter::Main.auto_planning_request(
      { 'run_length' => 4200, 'sink_selection' => 'auto',
        'dishwasher_policy' => 'legacy' }, 'smooth'
    )

    assert_equal 'legacy', request['layout_preferences']['dishwasher_policy']
    recipe = KitchenCrafter::LayoutPlanner.generate(request)
    assert_equal false, recipe['provenance']['layout_preferences']['dishwasher']
    assert_equal 'legacy', recipe['provenance']['layout_preferences']['dishwasher_policy']
  end

  def test_typed_and_picked_requests_preserve_each_base_storage_front_choice
    main = KitchenCrafter::Main
    interpreted = KitchenCrafter::LayoutPickInterpreter.interpret(
      [[[0, 0, 0], [3600, 0, 0]]]
    )

    %w[drawers doors drawer_door].each do |choice|
      typed = main.auto_planning_request(
        { 'run_length' => 3600, 'base_storage_front' => choice }, 'smooth'
      )
      picked = main.picked_planning_request(
        interpreted, 'base_storage_front' => choice
      )
      assert_equal choice, typed['layout_preferences']['base_storage_front']
      assert_equal choice, picked['layout_preferences']['base_storage_front']
    end
  end

  def test_config_request_validates_base_storage_front
    request = { 'base_storage_front' => '', 'sink_gap' => '',
                'oven_sink_gap' => '', 'tall_cabinet_policy' => '',
                'tall_cabinet_type' => '' }
    assert KitchenCrafter::Main.validate_config_request!(request)
    assert_equal 'drawers', request['base_storage_front']
    assert_equal 'one_cabinet', request['sink_gap']
    assert_equal 'one_cabinet', request['oven_sink_gap']
    assert_equal 'omit', request['tall_cabinet_policy']
    assert_equal 'oven_micro', request['tall_cabinet_type']
    assert KitchenCrafter::Main.validate_config_request!(
      'base_storage_front' => 'drawer_door'
    )
    assert_raises(RuntimeError) do
      KitchenCrafter::Main.validate_config_request!(
        'base_storage_front' => 'curtains'
      )
    end
  end

  def test_tall_cabinet_preferences_round_trip_through_typed_and_picked_requests
    main = KitchenCrafter::Main
    interpreted = KitchenCrafter::LayoutPickInterpreter.interpret(
      [[[0, 0, 0], [3600, 0, 0]]]
    )

    %w[regular oven oven_micro].each do |type|
      typed = main.auto_planning_request(
        { 'run_length' => 4000, 'tall_cabinet_policy' => 'include',
          'tall_cabinet_type' => type }, 'smooth'
      )
      picked = main.picked_planning_request(
        interpreted, 'tall_cabinet_policy' => 'omit',
        'tall_cabinet_type' => type
      )
      assert_equal ['include', type],
                   typed['layout_preferences'].values_at(
                     'tall_cabinet_policy', 'tall_cabinet_type'
                   )
      assert_equal ['omit', type],
                   picked['layout_preferences'].values_at(
                     'tall_cabinet_policy', 'tall_cabinet_type'
                   )
    end
  end

  def test_config_defaults_include_the_safe_spacing_and_tall_preferences
    recipe = KitchenCrafter::LayoutPlanner.generate(
      KitchenCrafter::PlanningRequest.normalize(
        'seed' => 1,
        'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
                     'room_facing_normal_status' => 'user_confirmed' }]
      )
    )
    payload = KitchenCrafter::Main.config_request_from_recipe(recipe, false)
    assert_equal 'one_cabinet', payload['sink_gap']
    assert_equal 'one_cabinet', payload['oven_sink_gap']
    assert_equal ['omit', 'oven_micro'],
                 payload.values_at('tall_cabinet_policy', 'tall_cabinet_type')
  end

  def test_saved_custom_row_height_accepts_symbol_keys
    main = KitchenCrafter::Main
    preset = {
      'width' => 600, 'height' => 900, 'depth' => 600,
      'category' => 'Base', 'front' => 'custom',
      'rows' => [{ :type => 'door', :height => 740, :shelves => 1 }]
    }

    spec = main.user_preset_build_args(preset).first
    assert_equal 740.0, spec[:rows].first[:height]
    assert_equal 'door', spec[:rows].first[:type]
  end

  def test_planning_seed_bridges_do_not_silently_truncate_fractional_values
    main = KitchenCrafter::Main
    assert_raises(ArgumentError) do
      main.auto_planning_request({ 'run_length' => 3000, 'seed' => 2.5 }, 'smooth')
    end

    interpreted = KitchenCrafter::LayoutPickInterpreter.interpret(
      [[[0, 0, 0], [3000, 0, 0]]]
    )
    assert_raises(ArgumentError) do
      main.picked_planning_request(interpreted, seed: 2.5)
    end
  end

  def test_auto_planning_request_rejects_unknown_feng_shui_values
    main = KitchenCrafter::Main
    assert_equal true, main.auto_planning_request(
      { 'run_length' => 3000, 'feng_shui' => ' YES ' }, 'smooth'
    )['layout_preferences']['feng_shui']
    assert_equal false, main.auto_planning_request(
      { 'run_length' => 3000, 'feng_shui' => 0.0 }, 'smooth'
    )['layout_preferences']['feng_shui']

    error = assert_raises(ArgumentError) do
      main.auto_planning_request(
        { 'run_length' => 3000, 'feng_shui' => 'sometimes' }, 'smooth'
      )
    end
    assert_match(/feng_shui must be true or false/, error.message)
  end

  def test_auto_planning_preserves_zero_seed_and_refuses_falsey_enum_values
    main = KitchenCrafter::Main
    request = main.auto_planning_request(
      { 'run_length' => 3000, 'seed' => 0 }, 'smooth'
    )
    assert_equal 0, request['seed']

    {
      'shape' => false,
      'fridge_side' => false,
      'sink_gap' => false,
      'sink_leg' => false,
      'cooking_leg' => false,
      'hood_type' => false,
      'dishwasher_policy' => false,
      'layout_priority' => false,
      'corner_access' => false,
      'base_storage_front' => false
    }.each_pair do |key, value|
      error = assert_raises(ArgumentError) do
        main.auto_planning_request(
          { 'run_length' => 3000, key => value }, 'smooth'
        )
      end
      assert_match(/Unknown|Unsupported Auto layout shape/, error.message,
                   "#{key} false was silently replaced by its default")
    end
  end

  def test_picked_planning_preserves_zero_seed_and_refuses_malformed_flags
    main = KitchenCrafter::Main
    interpreted = KitchenCrafter::LayoutPickInterpreter.interpret(
      [[[0, 0, 0], [3000, 0, 0]]]
    )
    request = main.picked_planning_request(
      interpreted, 'seed' => 0, 'feng_shui' => false
    )
    assert_equal 0, request['seed']
    assert_equal false, request['layout_preferences']['feng_shui']

    {
      'feng_shui' => 'sometimes',
      'sink_gap' => false,
      'oven_sink_gap' => false,
      'sink_leg' => false,
      'cooking_leg' => false,
      'hood_type' => false,
      'dishwasher_policy' => false,
      'base_storage_front' => false
    }.each_pair do |key, value|
      error = assert_raises(ArgumentError) do
        main.picked_planning_request(interpreted, key => value)
      end
      assert_match(/Unknown|must be true or false/, error.message,
                   "#{key} malformed value was silently rewritten")
    end
  end

  def test_typed_auto_shape_lengths_reject_malformed_numeric_text
    main = KitchenCrafter::Main
    error = assert_raises(ArgumentError) do
      main.auto_planning_request(
        { 'shape' => 'u', 'run_length' => '3600mm',
          'leg_b_length' => 2400, 'leg_c_length' => 2200 }, 'smooth'
      )
    end
    assert_match(/run_length must be numeric/, error.message)

    error = assert_raises(ArgumentError) do
      main.auto_planning_request(
        { 'shape' => 'l', 'run_length' => 3000, 'leg_b_length' => 'not-a-length' },
        'smooth'
      )
    end
    assert_match(/leg_b_length must be numeric/, error.message)
  end

  def test_selected_line_data_drives_the_planner_geometry
    main = KitchenCrafter::Main
    line_data = {
      'display_label' => 'linear',
      'tolerances' => KitchenCrafter::LayoutContract.default_pick_tolerances,
      'topology' => { 'label' => nil },
      'runs' => [{ 'id' => 'A', 'clear_length_mm' => 3200,
                   'origin_mm' => [120, 240], 'direction' => [0, 1],
                   'room_facing_normal' => [-1, 0],
                   'room_facing_normal_status' => 'inferred' }]
    }
    recipe = main.auto_recipe_from_payload(
      { 'selected_line_data' => line_data, 'fridge_side' => 'left',
        'sink_gap' => 'adjacent', 'oven_sink_gap' => 'adjacent',
        'feng_shui' => false }, 'smooth', {}
    )

    run = recipe['runs'].first
    assert_equal 3200, run['clear_length_mm']
    # Selected model edges are wall boundaries. The recipe stores the cabinet
    # front datum one base depth toward the room, while its normal remains
    # inward-facing so the carcass grows back to the selected edge.
    assert_equal [-499.0, 240.0], run['origin_mm']
    assert_equal [0, 1], run['direction']
    assert_equal 'picked_run_edges', recipe['room_input']['mode']
    assert_equal 'wall_boundary', recipe['room_input']['line_reference']
    assert_equal 'left', recipe['provenance']['layout_preferences']['fridge_side']
    assert_equal 'one_cabinet',
                 recipe['provenance']['layout_preferences']['oven_sink_gap']
  end

  def test_selected_line_seed_is_preserved_and_build_defaults_to_room_side
    main = KitchenCrafter::Main
    line_data = {
      'display_label' => 'linear', 'tolerances' => {},
      'topology' => { 'label' => nil },
      'runs' => [{ 'id' => 'A', 'clear_length_mm' => 3200,
                   'origin_mm' => [120, 240], 'direction' => [0, 1],
                   'room_facing_normal' => [-1, 0],
                   'room_facing_normal_status' => 'inferred' }]
    }
    payload = {
      'selected_line_data' => line_data, 'seed' => 37,
      'fridge_side' => 'left', 'sink_gap' => 'adjacent',
      'oven_sink_gap' => 'adjacent', 'feng_shui' => false
    }

    preview = main.auto_recipe_from_payload(payload, 'smooth', {})
    assert_equal 37, preview['provenance']['request_seed']
    assert_equal true, preview['room_input']['room_side_confirmed']
    picked_request = main.auto_picked_planning_request(payload)
    assert_equal 'user_confirmed',
                 picked_request['runs'].first['room_facing_normal_status']
    assert_equal 'one_cabinet',
                 picked_request['layout_preferences']['oven_sink_gap']

    build_recipe = main.auto_recipe_from_payload(payload, 'smooth', {}, true)
    assert_equal 37, build_recipe['provenance']['request_seed']
    assert_equal true, build_recipe['room_input']['room_side_confirmed']

    legacy_recipe = Marshal.load(Marshal.dump(build_recipe))
    legacy_recipe['room_input'].delete('room_side_confirmed')
    assert_equal true, main.assert_confirmed_picked_recipe!(legacy_recipe)

    legacy_recipe['room_input']['room_side_confirmed'] = 'false'
    assert_raises(ArgumentError) do
      main.assert_confirmed_picked_recipe!(legacy_recipe)
    end
  end

  def test_selected_line_room_side_flip_reverses_the_run_without_mirroring
    main = KitchenCrafter::Main
    interpreted = KitchenCrafter::LayoutPickInterpreter.interpret(
      [[[0, 0, 0], [0, 3200, 0]]]
    )
    interpreted['topology']['room_side_flipped'] = true
    recipe = main.auto_recipe_from_payload(
      { 'selected_line_data' => interpreted, 'seed' => 3,
        'sink_gap' => 'adjacent', 'oven_sink_gap' => 'adjacent',
        'feng_shui' => false }, 'smooth', {}
    )

    run = recipe['runs'].first
    assert_equal [-619.0, 3200.0], run['origin_mm']
    assert_equal [0.0, -1.0], run['direction']
    assert_equal [-1.0, 0.0], run['room_facing_normal']
    assert KitchenCrafter::LayoutContract.right_handed_placement?(
      run['direction'], run['room_facing_normal']
    )
  end

  def test_room_side_flip_updates_g_endpoint_and_tee_metadata
    interpreted = {
      'display_label' => 'g',
      'topology' => {
        'label' => 'g', 'room_side_flipped' => true,
        'peninsula_run_id' => 'P', 'parent_run_id' => 'A',
        'peninsula_join_type' => 'peninsula_tee',
        'parent_end' => 'middle', 'peninsula_end' => 'start',
        'attachment_mm' => 800
      },
      'runs' => [
        { 'id' => 'A', 'clear_length_mm' => 3000,
          'origin_mm' => [0, 0], 'end_mm' => [3000, 0],
          'direction' => [1, 0], 'room_facing_normal' => [0, -1] },
        { 'id' => 'P', 'clear_length_mm' => 1200,
          'origin_mm' => [800, 0], 'end_mm' => [800, -1200],
          'direction' => [0, -1], 'room_facing_normal' => [-1, 0] }
      ]
    }

    flipped = KitchenCrafter::Main.flipped_picked_interpretation(interpreted)
    topology = flipped['topology']
    assert_equal 'middle', topology['parent_end']
    assert_equal 'end', topology['peninsula_end']
    assert_equal 2200.0, topology['attachment_mm']
    assert_equal [3000.0, 0.0], flipped['runs'][0]['origin_mm']
    assert_equal [-1.0, 0.0], flipped['runs'][0]['direction']
    assert_equal [0.0, 1.0], flipped['runs'][0]['room_facing_normal']
  end

  def test_room_side_flip_keeps_u_corner_runs_buildable_and_right_handed
    interpreted = KitchenCrafter::LayoutPickInterpreter.interpret(
      [[[0, 0, 0], [0, 2600, 0]],
       [[0, 2600, 0], [2800, 2600, 0]],
       [[2800, 2600, 0], [2800, 0, 0]]]
    )
    interpreted['topology']['room_side_flipped'] = true
    request = KitchenCrafter::Main.picked_planning_request(interpreted, seed: 3)
    recipe = KitchenCrafter::LayoutPlanner.generate(request)

    assert_equal 'u', recipe['display_label']
    assert_equal 2, recipe['joins'].length
    recipe['runs'].each do |run|
      assert KitchenCrafter::LayoutContract.right_handed_placement?(
        run['direction'], run['room_facing_normal']
      ), "#{run['id']} became a mirrored placement after room-side flip"
    end
  end

  def test_selected_line_recommendations_keep_the_default_landing_preferences
    contract = KitchenCrafter::LayoutContract
    interpreted = {
      'display_label' => 'l',
      'tolerances' => contract.default_pick_tolerances,
      'topology' => { 'label' => 'l' },
      'runs' => [
        { 'id' => 'A', 'clear_length_mm' => 3600,
          'origin_mm' => [0, 0], 'direction' => [1, 0],
          'room_facing_normal' => [0, -1],
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'clear_length_mm' => 2400,
          'origin_mm' => [3600, 0], 'direction' => [0, -1],
          'room_facing_normal' => [-1, 0],
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    }

    request = KitchenCrafter::Main.picked_planning_request(interpreted)
    preferences = request['layout_preferences']
    assert_equal 'l', request['topology']['label']
    assert_equal 'wall_boundary', request['topology']['line_reference']
    assert_equal true, preferences['feng_shui']
    assert_equal 'auto', preferences['sink_selection']
    assert_equal 'one_cabinet', preferences['sink_gap']
    assert_equal 'one_cabinet', preferences['oven_sink_gap']
  end

  def test_live_disabled_feng_shui_overrides_stale_recipe_provenance
    main = KitchenCrafter::Main
    recipe = {
      'provenance' => {
        'layout_preferences' => { 'feng_shui' => true }
      }
    }

    disabled = main.auto_validation_options({ feng_shui: false }, recipe)
    refute disabled.key?('preference_ruleset'),
           'an explicit false option was replaced by the recipe\'s older true value'

    inherited = main.auto_validation_options({}, recipe)
    assert_equal true, inherited['preference_ruleset']['enabled']

    enabled = main.auto_validation_options(
      { feng_shui: true },
      'provenance' => { 'layout_preferences' => { 'feng_shui' => false } }
    )
    assert_equal true, enabled['preference_ruleset']['enabled']
  end

  def test_scratch_recipe_is_allowed_to_preview_but_not_generate_with_open_space
    planner = KitchenCrafter::LayoutPlanner
    request = KitchenCrafter::PlanningRequest.normalize(
      'runs' => [{ 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
                   'room_facing_normal_status' => 'user_confirmed' }]
    )
    recipe = planner.generate(request)
    recipe['provenance']['scratch_mode'] = true
    index = recipe['modules'].each_with_object({}) { |entry, result| result[entry['id']] = entry }
    recipe['runs'].first['levels']['base']['module_ids_start_to_end'].each do |id|
      index[id]['kind'] = 'filler'
      index[id]['front'] = 'open'
      index[id]['drawers'] = 0
      index[id]['shelves'] = 0
    end

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.validate_auto_recipe!(recipe, {})
    end
    assert_match(/still has .* mm of open space/, error.message)

    recipe['provenance']['scratch_mode'] = 'true'
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.validate_auto_recipe!(recipe, {})
    end
    assert_match(/Scratch recipe mode must be true or false/, error.message)
  end

  def test_missing_sink_model_does_not_inherit_an_active_quartz_build
    with_construction(sink_model: Builder::QUARTZ_DOUBLE_SINK_MODEL) do
      assert_equal(
        Builder::APRON_CERAMIC_SINK_MODEL,
        Builder.normalize_construction_opts({})[:sink_model]
      )
    end
  end

  def test_fitted_sink_always_owns_a_supporting_base_worktop
    base = { category: 'Base', front: 'door', wall: false, width: 600, depth: 600 }

    assert Builder.builds_countertop?(base, countertop: false, sink: true)
    assert Builder.builds_sink_preparation?(base, countertop: false, sink: true)
    assert Builder.builds_countertop?(base, countertop: true, sink: false)
    refute Builder.builds_countertop?(base, countertop: false, sink: false)
    refute Builder.builds_countertop?(base.merge(wall: true), countertop: false, sink: true)
    refute Builder.builds_countertop?(base.merge(front: 'blind'), countertop: false, sink: true)
    refute Builder.builds_sink_preparation?(base.merge(width: 599), countertop: false, sink: true)
    refute Builder.builds_sink_preparation?(base.merge(depth: 569), countertop: false, sink: true)
    assert Builder.builds_sink_preparation?(base.merge(depth: 570), countertop: false, sink: true)
    assert Builder.builds_sink_preparation?(base.merge(width: 700), countertop: false, sink: true)
    assert Builder.builds_sink_preparation?(base.merge(width: 800), countertop: false, sink: true)

    quartz = {
      countertop: false, sink: true,
      sink_model: Builder::QUARTZ_DOUBLE_SINK_MODEL
    }
    refute Builder.builds_countertop?(base.merge(width: 799), quartz)
    assert Builder.builds_countertop?(base.merge(width: 800), quartz)
    refute Builder.builds_sink_preparation?(base.merge(width: 799), quartz)
    assert Builder.builds_sink_preparation?(base.merge(width: 800), quartz)
    assert Builder.builds_sink_preparation?(base.merge(width: 1200), quartz)
    refute Builder.builds_sink_preparation?(base.merge(width: 800, depth: 569), quartz)

    legacy = quartz.merge(sink_model: Builder::LEGACY_QUARTZ_DOUBLE_SINK_MODEL)
    refute Builder.builds_sink_preparation?(base.merge(width: 799), legacy)
    assert Builder.builds_sink_preparation?(base.merge(width: 800), legacy)

    external = { countertop: false, sink: true, external_worktop: true }
    refute Builder.builds_countertop?(base, external),
           'the layout root owns the physical slab in seamless mode'
    assert Builder.builds_sink_preparation?(base, external),
           'suppressing the local slab must not suppress the fitted sink'
  end

  def test_worktop_predicates_accept_missing_options
    base = { category: 'Base', front: 'door', wall: false, width: 600, depth: 600 }

    refute Builder.builds_countertop?(base, nil)
    refute Builder.builds_sink_preparation?(base, nil)
  end

  def test_builder_boolean_options_accept_legacy_spellings_without_truthiness_leaks
    base = { category: 'Base', front: 'door', wall: false, width: 600, depth: 600 }

    assert_equal true, Builder.boolean_option({ sink: ' YES ' }, :sink, false)
    assert_equal false, Builder.boolean_option({ sink: 'FALSE' }, :sink, true)
    assert Builder.builds_sink_preparation?(base, sink: ' YES ')
    refute Builder.builds_sink_preparation?(base, sink: 'false')
    refute Builder.builds_countertop?(base, countertop: 'false', sink: 'false')

    parts = Builder.finishing_part_specs(
      base.merge(height: 880, plinth_h: 80),
      left_side_panel: 'end', plinth: 'false'
    )
    assert_equal 0.0, parts.first[:z],
                 'a legacy false plinth flag must not lift an end panel'
  end

  def test_appliance_model_visibility_defaults_on_and_accepts_false
    assert_equal true,
                 Builder.boolean_option({}, :show_appliance_models, true)
    assert_equal false,
                 Builder.boolean_option(
                   { show_appliance_models: 'false' },
                   :show_appliance_models, true
                 )
  end

  def test_builder_and_resizer_round_trip_fractional_dimensions
    definition = SinkFakeDefinition.new
    Builder.stamp(
      definition,
      { category: 'Base', front: 'door', wall: false,
        width: 599.5, height: 879.5, depth: 618.5 },
      'smooth', {}
    )

    stamped_dimensions = %w[width height depth].map do |key|
      definition.get_attribute(Builder::ADICT, key)
    end
    assert_equal [599.5, 879.5, 618.5], stamped_dimensions
    spec, _style, _opts = KitchenCrafter::Main.spec_opts_from_stamp(
      'category' => 'Base', 'front' => 'door',
      'width' => 599.5, 'height' => 879.5, 'depth' => 618.5
    )
    assert_equal [599.5, 879.5, 618.5],
                 %i[width height depth].map { |key| spec[key] }
  end

  def test_stamp_clamps_storage_counts_to_geometry_bounds
    definition = SinkFakeDefinition.new
    spec = {
      category: 'Base', front: 'drawers', wall: false,
      width: 600, height: 880, depth: 619,
      drawers: 99, shelves: 99
    }

    Builder.stamp(definition, spec, 'smooth', drawers: 99, shelves: 99)
    assert_equal Builder::MAX_CABINET_DRAWERS,
                 definition.get_attribute(Builder::ADICT, 'drawers')
    assert_equal Builder::MAX_CABINET_SHELVES,
                 definition.get_attribute(Builder::ADICT, 'shelves')

    Builder.stamp(
      definition, spec.merge(front: 'door'), 'smooth',
      drawers: -5, shelves: -2
    )
    assert_equal 0, definition.get_attribute(Builder::ADICT, 'drawers')
    assert_equal 0, definition.get_attribute(Builder::ADICT, 'shelves')
  end

  def test_external_worktop_preserves_sink_deck_height_without_a_local_slab
    cases = [
      [
        {
          category: 'Base', front: 'door', wall: false,
          width: 600, height: 880, depth: 619, plinth_h: 80,
          drawers: 0, shelves: 1
        },
        { sink: true, shelves: 1 },
        918.0
      ],
      [
        {
          category: 'Base', front: Builder::UNDER_SINK_WASTE_SORTING_600_FRONT,
          wall: false, width: 600, height: 710, depth: 597,
          plinth_h: 80, drawers: 1, shelves: 0
        },
        { sink: true, shelves: 0 },
        748.0
      ]
    ]

    cases.each do |spec, family_opts, expected_deck_z|
      sink_decks = []
      countertop_calls = 0
      opts = family_opts.merge(
        countertop: false, external_worktop: true,
        countertop_thickness: 38, front_thickness: 19,
        plinth: false, moisture_liner: true
      )
      definition = SinkFakeDefinition.new
      stubs = {
        material: ->(*_args) { Object.new },
        build_carcass: ->(*_args) { nil },
        build_system_holes: ->(*_args) { nil },
        build_moisture_liner: ->(*_args) { nil },
        build_doors: ->(*_args) { nil },
        build_waste_sorting_fronts: ->(*_args) { nil },
        build_countertop: lambda { |*_args|
          countertop_calls += 1
        },
        build_sink: lambda { |_model, _entities, _width, _depth, deck_z|
          sink_decks << deck_z
        }
      }

      with_builder_stubs(stubs) do
        Builder.populate(nil, definition, spec, 'smooth', nil, opts)
      end
      Builder.stamp(definition, spec, 'smooth', opts)

      assert_equal 0, countertop_calls,
                   "#{spec[:front]} built a duplicate module-owned Countertop"
      assert_equal 1, sink_decks.length
      assert_in_delta expected_deck_z, sink_decks.first, 0.001,
                      "#{spec[:front]} did not stay seated on the external slab"
      assert_equal false,
                   definition.get_attribute(Builder::ADICT, 'countertop')
      assert_equal true, definition.get_attribute(Builder::ADICT, 'sink')
    end
  end

  def test_finishing_part_plan_places_end_cover_and_upstand_at_finished_datums
    spec = {
      category: 'Base', front: 'door', wall: false,
      width: 600, height: 880, depth: 619, plinth_h: 80
    }
    parts = Builder.finishing_part_specs(
      spec,
      left_side_panel: 'end', right_side_panel: 'cover',
      finish_panel_thickness: 19, countertop: true, upstand: true,
      countertop_thickness: 20, upstand_height: 100,
      upstand_thickness: 20
    )

    assert_equal 3, parts.length
    assert_equal(
      ['End Panel', :left, 'end', -19.0, 19.0, 80.0,
       19.0, 600.0, 800.0, :front],
      values_for_finishing_part(parts[0])
    )
    assert_equal(
      ['Cover Panel', :right, 'cover', 600.0, 0.0, 0.0,
       19.0, 619.0, 880.0, :front],
      values_for_finishing_part(parts[1])
    )
    assert_equal(
      ['Upstand', :rear, 'upstand', 0.0, 599.0, 900.0,
       600.0, 20.0, 100.0, nil],
      values_for_finishing_part(parts[2])
    )
  end

  def test_upstand_requires_a_real_or_layout_owned_base_worktop
    base = {
      category: 'Base', front: 'door', wall: false,
      width: 600, height: 880, depth: 619
    }

    refute Builder.builds_upstand?(base, upstand: true, countertop: false)
    assert Builder.builds_upstand?(base, upstand: true, countertop: true)
    assert Builder.builds_upstand?(base, upstand: true, layout_worktop: true)
    refute Builder.builds_upstand?(base.merge(category: 'Wall'),
                                   upstand: true, layout_worktop: true)
    refute Builder.builds_upstand?(base.merge(front: 'blind'),
                                   upstand: true, layout_worktop: true)
  end

  def test_fixed_products_and_structural_shells_reject_side_finishing_parts
    base = { category: 'Base', front: 'door', width: 600, height: 880, depth: 619 }
    assert_equal 'end', Builder.finishing_side_panel_mode(
      base, { left_side_panel: 'end' }, :left_side_panel
    )
    assert_equal 'none', Builder.finishing_side_panel_mode(
      base, { left_side_panel: 'unsupported' }, :left_side_panel
    )
    assert_empty Builder.finishing_part_specs(
      base.merge(category: 'Accessories', front: :freestanding_cooker_600),
      left_side_panel: 'cover', right_side_panel: 'end'
    )
    assert_empty Builder.finishing_part_specs(
      base.merge(front: 'blind'), left_side_panel: 'cover'
    )
  end

  def test_quartz_sink_clearance_keeps_lower_drawers_operational
    calls = []
    hardware = {
      sink_clearance: true,
      sink_depth: Builder.base_sink_overall_height(
        Builder::QUARTZ_DOUBLE_SINK_MODEL
      )
    }

    Builder.stub(:add_drawer, ->(*args) { calls << args.last }) do
      Builder.build_drawers(
        nil, nil, 800, 581, 800, 80, 3,
        'smooth', nil, nil, 0.0, hardware
      )
    end

    assert_equal 210.0, hardware[:sink_depth]
    assert_equal [false, false, true],
                 calls.map { |opts| opts[:sink_clearance] }
    assert_nil calls[0][:sink_box_height]
    assert_in_delta 219.0, calls[1][:sink_box_height], 0.001
    assert_nil calls[2][:sink_box_height]
  end

  def test_25_25_50_drawer_profile_places_the_large_front_at_the_bottom
    profile = Builder::DRAWER_PROFILE_25_25_50
    heights = Builder.drawer_front_heights(800, 3, profile)
    available = 800.0 - 4.0 * Builder.reveal

    assert_equal 3, heights.length
    assert_in_delta available * 0.50, heights[0], 0.001
    assert_in_delta available * 0.25, heights[1], 0.001
    assert_in_delta available * 0.25, heights[2], 0.001
    assert_operator heights[0], :>, heights[1]

    calls = []
    Builder.stub(:add_drawer, ->(*args) { calls << args }) do
      Builder.build_drawers(
        nil, nil, 800, 581, 800, 80, 3,
        'smooth', nil, nil, 0.0, nil, profile
      )
    end

    assert_equal heights, calls.map { |args| args[5] }
    assert_equal [80.0 + Builder.reveal,
                  80.0 + Builder.reveal + heights[0] + Builder.reveal,
                  80.0 + Builder.reveal + heights[0] + Builder.reveal +
                    heights[1] + Builder.reveal],
                 calls.map { |args| args[4] }
  end

  def test_count_specific_deep_bottom_drawer_profiles_are_supported
    two = Builder.drawer_front_heights(800, 2, Builder::DRAWER_PROFILE_30_70)
    available_two = 800.0 - 3.0 * Builder.reveal
    assert_in_delta available_two * 0.70, two[0], 0.001
    assert_in_delta available_two * 0.30, two[1], 0.001

    four = Builder.drawer_front_heights(800, 4, Builder::DRAWER_PROFILE_20_20_30_30)
    available_four = 800.0 - 5.0 * Builder.reveal
    assert_equal 4, four.length
    assert_in_delta available_four * 0.30, four[0], 0.001
    assert_in_delta available_four * 0.30, four[1], 0.001
    assert_in_delta available_four * 0.20, four[2], 0.001
    assert_in_delta available_four * 0.20, four[3], 0.001

    assert_raises(ArgumentError) do
      Builder.drawer_front_heights(800, 3, Builder::DRAWER_PROFILE_30_70)
    end
    assert_raises(ArgumentError) do
      Builder.drawer_profile_for(
        { front: 'drawers', drawers: 2 },
        { drawer_profile: Builder::DRAWER_PROFILE_20_20_30_30 }, 2
      )
    end
  end

  def test_sink_resize_grips_preserve_the_minimum_valid_envelope
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Base', 'front' => 'door', 'sink' => true,
        'panel_thickness' => 18.0, 'back_thickness' => 16.0,
        'front_thickness' => 19.0, 'service_void' => 50.0
      }
    )

    assert_in_delta 600.0, tool.send(:axis_info, 0)[:min], 0.001
    assert_in_delta 570.0, tool.send(:axis_info, 1)[:min], 0.001

    tool.instance_variable_get(:@stamp)['sink_model'] =
      Builder::QUARTZ_DOUBLE_SINK_MODEL
    assert_in_delta 800.0, tool.send(:axis_info, 0)[:min], 0.001
    assert_in_delta 570.0, tool.send(:axis_info, 1)[:min], 0.001

    tool.instance_variable_get(:@stamp)['sink_model'] =
      Builder::LEGACY_QUARTZ_DOUBLE_SINK_MODEL
    assert_in_delta 800.0, tool.send(:axis_info, 0)[:min], 0.001
    assert_in_delta 570.0, tool.send(:axis_info, 1)[:min], 0.001
  end

  def test_freestanding_refrigerator_spec_is_fixed_to_the_product_envelope
    incoming = {
      category: 'Tall',
      width: 600,
      height: 2280,
      depth: 750,
      front: Builder::FREESTANDING_FRIDGE_836_FRONT.to_sym,
      drawers: 4,
      wall: true,
      name: 'Wrong host envelope'
    }

    normalized = Builder.normalize_fixed_product_spec(incoming)

    assert_equal 'Accessories', normalized[:category]
    assert_equal :freestanding_fridge_836, normalized[:front]
    assert_equal 836.0, normalized[:width]
    assert_equal 1780.0, normalized[:height]
    assert_equal 702.0, normalized[:depth]
    assert_equal 0, normalized[:drawers]
    refute normalized[:wall]
    assert_equal Builder::FREESTANDING_FRIDGE_836_NAME, normalized[:name]
    assert_equal 750, incoming[:depth], 'normalization must not mutate caller data'
  end

  def test_freestanding_refrigerator_json_ingress_ignores_editable_dimensions
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Accessories',
      'front' => Builder::FREESTANDING_FRIDGE_836_FRONT,
      'width' => 1200,
      'height' => 2280,
      'depth' => 750
    )

    assert_equal 'Accessories', parsed[:category]
    assert_equal :freestanding_fridge_836, parsed[:front]
    assert_equal 836.0, parsed[:width]
    assert_equal 1780.0, parsed[:height]
    assert_equal 702.0, parsed[:depth]
  end

  def test_freestanding_refrigerator_resize_grips_are_locked_on_all_three_axes
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Accessories',
        'front' => Builder::FREESTANDING_FRIDGE_836_FRONT,
        'width' => 836,
        'height' => 1780,
        'depth' => 702
      }
    )

    expected = [
      ['width', 836.0],
      ['depth', 702.0],
      ['height', 1780.0]
    ]
    expected.each_with_index do |(key, fixed), axis|
      info = tool.send(:axis_info, axis)
      assert_equal key, info[:key]
      assert_equal fixed, info[:min]
      assert_equal fixed, info[:max]
    end
  end

  def test_freestanding_cooker_product_spec_is_fixed_to_the_published_body
    incoming = {
      category: 'Tall', width: 1200, height: 2280, depth: 750,
      front: Builder::FREESTANDING_COOKER_600_FRONT.to_sym,
      drawers: 4, shelves: 7, wall: true, name: 'Wrong host envelope'
    }

    normalized = Builder.normalize_fixed_product_spec(incoming)

    assert_equal 'Accessories', normalized[:category]
    assert_equal :freestanding_cooker_600, normalized[:front]
    assert_equal 600.0, normalized[:width]
    assert_equal 900.0, normalized[:height]
    assert_equal 600.0, normalized[:depth]
    assert_equal 0, normalized[:drawers]
    assert_equal 0, normalized[:shelves]
    refute normalized[:wall]
    assert_equal Builder::FREESTANDING_COOKER_600_NAME, normalized[:name]
    assert_equal 750, incoming[:depth], 'normalization must not mutate caller data'
  end

  def test_fixed_purchased_products_ignore_cabinet_storage_options_when_stamped
    fronts = [
      Builder::COMBI_MICROWAVE_595_FRONT,
      Builder::FREESTANDING_FRIDGE_836_FRONT,
      Builder::FREESTANDING_COOKER_600_FRONT,
      Builder::FREESTANDING_WASHING_MACHINE_600_FRONT,
      Builder::WALL_MOUNTED_HOOD_598_FRONT,
      Builder::INTEGRATED_HOOD_STANDALONE_FRONT
    ] + Builder::COOKTOP_FRONT_KINDS

    fronts.each do |front|
      spec = Builder.normalize_fixed_product_spec(
        category: 'Base', width: 1200, height: 2280, depth: 750,
        front: front.to_sym, drawers: 7, shelves: 6, wall: true
      )
      attributes = {}
      definition = Object.new
      definition.define_singleton_method(:set_attribute) do |dict, key, value|
        attributes[[dict, key]] = value
      end
      definition.define_singleton_method(:delete_attribute) do |dict, key|
        attributes.delete([dict, key])
      end

      assert Builder.fixed_product_front?(spec[:front]), front
      Builder.stamp(definition, spec, 'smooth', drawers: 8, shelves: 5)
      assert_equal 0, attributes[[Builder::ADICT, 'drawers']], front
      assert_equal 0, attributes[[Builder::ADICT, 'shelves']], front
      next unless front == Builder::FREESTANDING_COOKER_600_FRONT

      assert_equal(
        ['Accessories', 600, 900, 600,
         Builder::FREESTANDING_COOKER_600_FRONT, 0, 0],
        %w[category width height depth front drawers shelves].map do |key|
          attributes[[Builder::ADICT, key]]
        end
      )
    end
  end

  def test_freestanding_cooker_json_ingress_ignores_cabinet_dimensions
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Accessories',
      'front' => Builder::FREESTANDING_COOKER_600_FRONT,
      'width' => 800,
      'height' => 880,
      'depth' => 619,
      'drawers' => 3,
      'shelves' => 2
    )

    assert_equal 'Accessories', parsed[:category]
    assert_equal :freestanding_cooker_600, parsed[:front]
    assert_equal [600.0, 900.0, 600.0],
                 [parsed[:width], parsed[:height], parsed[:depth]]
    assert_equal 0, parsed[:drawers]
    assert_equal 0, parsed[:shelves]
  end


  def test_freestanding_washing_machine_spec_and_resize_are_fixed
    incoming = {
      category: 'Base', width: 800, height: 2280, depth: 750,
      front: Builder::FREESTANDING_WASHING_MACHINE_600_FRONT.to_sym,
      drawers: 4, shelves: 7, wall: true
    }
    normalized = Builder.normalize_fixed_product_spec(incoming)

    assert_equal 'Accessories', normalized[:category]
    assert_equal :freestanding_washing_machine_600, normalized[:front]
    assert_equal [600.0, 850.0, 659.0],
                 %i[width height depth].map { |key| normalized[key] }
    assert_equal [0, 0, false],
                 [normalized[:drawers], normalized[:shelves], normalized[:wall]]

    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Accessories',
        'front' => Builder::FREESTANDING_WASHING_MACHINE_600_FRONT,
        'width' => 600, 'height' => 850, 'depth' => 659
      }
    )
    [['width', 600.0], ['depth', 659.0], ['height', 850.0]]
      .each_with_index do |pair, axis|
        info = tool.send(:axis_info, axis)
        assert_equal pair[0], info[:key]
        assert_equal pair[1], info[:min]
        assert_equal pair[1], info[:max]
      end
  end

  def test_bottom_freezer_is_fixed_through_custom_ingress_and_resize
    incoming = { category: 'Wall', width: 1200, height: 800, depth: 389,
                 front: :freestanding_fridge_bottom_freezer_595,
                 drawers: 5, shelves: 6, wall: true }
    normalized = Builder.normalize_fixed_product_spec(incoming)
    assert_equal 'Accessories', normalized[:category]
    assert_equal [595.0, 1900.0, 650.0], normalized.values_at(:width, :height, :depth)
    assert_equal [0, 0, false], normalized.values_at(:drawers, :shelves, :wall)
    assert_equal 1200, incoming[:width]
    spec = KitchenCrafter::Main.spec_from_json({
      'category' => 'Accessories', 'front' => 'freestanding_fridge_bottom_freezer_595',
      'width' => 999, 'height' => 999, 'depth' => 999
    })
    assert_equal normalized.values_at(:width, :height, :depth), spec.values_at(:width, :height, :depth)
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(:@stamp, {
      'category' => 'Accessories', 'front' => normalized[:front].to_s,
      'width' => 595, 'height' => 1900, 'depth' => 650
    })
    [595.0, 650.0, 1900.0].each_with_index do |dimension, axis|
      info = tool.send(:axis_info, axis)
      assert_equal [dimension, dimension], info.values_at(:min, :max)
    end
    preset = KitchenCrafter::Main::PRESETS.find { |entry| entry[:key] == 'appliance_bottom_freezer_595' }
    assert_equal ['Accessories', 595, 1900, 650, true], preset.values_at(:category, :width, :height, :depth, :fixed_dimensions)
  end

  def test_washing_machine_metadata_keeps_clearance_and_open_envelopes
    attributes = Builder.freestanding_washing_machine_600_attributes

    assert_equal Builder::FREESTANDING_WASHING_MACHINE_600_MODEL,
                 attributes['washing_machine_model']
    dimensions = %w[width depth height].map do |dimension|
      attributes["washing_machine_overall_#{dimension}_mm"]
    end
    clearances = %w[left right top rear].map do |side|
      attributes["washing_machine_clearance_#{side}_mm"]
    end
    assert_equal [600.0, 659.0, 850.0], dimensions
    assert_equal 575.0, attributes['washing_machine_cabinet_depth_mm']
    assert_equal [20.0, 20.0, 20.0, 30.0], clearances
    assert_equal [1017.0, 1102.0, 930.0],
                 [attributes['washing_machine_door_open_depth_90_mm'],
                  attributes['washing_machine_door_open_depth_150_mm'],
                  attributes['washing_machine_door_open_width_150_mm']]
  end

  def test_freestanding_cooker_resize_grips_are_locked_on_all_three_axes
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Accessories',
        'front' => Builder::FREESTANDING_COOKER_600_FRONT,
        'width' => 600, 'height' => 900, 'depth' => 600
      }
    )

    expected = [
      ['width', 600.0],
      ['depth', 600.0],
      ['height', 900.0]
    ]
    expected.each_with_index do |(key, fixed), axis|
      info = tool.send(:axis_info, axis)
      assert_equal key, info[:key]
      assert_equal fixed, info[:min]
      assert_equal fixed, info[:max]
    end
  end

  def test_freestanding_cooker_metadata_keeps_both_published_height_envelopes
    attributes = Builder.freestanding_cooker_600_attributes

    assert_equal Builder::FREESTANDING_COOKER_600_MODEL,
                 attributes['product_model']
    assert_equal 600.0, attributes['overall_width_mm']
    assert_equal 600.0, attributes['nominal_body_depth_mm']
    assert_equal 900.0, attributes['nominal_body_height_mm']
    assert_equal 916.0, attributes['highest_cooktop_point_mm']
    assert_equal 58.0, attributes['front_handle_projection_mm']
    assert_equal 42.0, attributes['front_knob_projection_mm']
    assert_equal 470.0, attributes['oven_door_open_projection_mm']
    assert_equal 4, attributes['burner_count']
    assert_equal '6.0;1.5;2.0;2.0', attributes['burner_outputs_kw']
    assert_equal 'Top air mixing', attributes['gas_air_mixing']
    assert_equal 11.5, attributes['total_rated_thermal_input_kw']
    assert_equal 81, attributes['oven_capacity_l']
    assert_equal 17, attributes['oven_program_count']
    assert_equal [11, 6, 2],
                 %w[oven_cooking_program_count oven_special_program_count oven_cleaning_program_count]
                   .map { |key| attributes[key] }
    assert_equal '220-240 V; 50-60 Hz', attributes['electrical_supply']
    assert_equal 15, attributes['approved_flexible_cord_a']
    assert_equal true, attributes['child_lock']
    assert_equal true, attributes['overtemperature_auto_shutdown']
    assert_equal 53, attributes['net_weight_kg']
    assert_equal 600, attributes['cabinet_opening_width_mm']
    assert_equal 650, attributes['minimum_overhead_clearance_mm']
    assert_equal 750, attributes['minimum_extractor_clearance_mm']
    assert_equal 200, attributes['minimum_side_combustible_clearance_mm']
    assert_equal 946, attributes['maximum_adjacent_counter_height_mm']
    assert_equal '1/2 inch BSP; 55 mm from right side; 560 mm above floor',
                 attributes['gas_inlet']
  end

  def test_exterior_wall_hood_spec_is_fixed_to_product_and_planning_envelopes
    incoming = {
      category: 'Base', width: 800, height: 900, depth: 619,
      front: Builder::WALL_MOUNTED_HOOD_598_FRONT.to_sym,
      drawers: 4, shelves: 7, wall: false, name: 'Wrong wall host'
    }

    normalized = Builder.normalize_fixed_product_spec(incoming)

    assert_equal 'Wall', normalized[:category]
    assert_equal :wall_mounted_hood_598, normalized[:front]
    assert_equal [600.0, 630.0, 471.0],
                 [normalized[:width], normalized[:height], normalized[:depth]]
    assert_equal [0, 0, true],
                 [normalized[:drawers], normalized[:shelves], normalized[:wall]]
    assert_equal Builder::WALL_MOUNTED_HOOD_598_NAME, normalized[:name]
    assert_equal 619, incoming[:depth],
                 'normalization must not mutate caller data'
  end

  def test_exterior_wall_hood_json_ingress_ignores_cabinet_dimensions
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Wall',
      'front' => Builder::WALL_MOUNTED_HOOD_598_FRONT,
      'width' => 800,
      'height' => 900,
      'depth' => 619,
      'drawers' => 4,
      'shelves' => 7
    )

    assert_equal ['Wall', :wall_mounted_hood_598, 600.0, 630.0, 471.0],
                 [parsed[:category], parsed[:front], parsed[:width],
                  parsed[:height], parsed[:depth]]
    assert_equal [0, 0, true],
                 [parsed[:drawers], parsed[:shelves], parsed[:wall]]
  end

  def test_exterior_wall_hood_resize_grips_are_locked_on_all_three_axes
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Wall',
        'front' => Builder::WALL_MOUNTED_HOOD_598_FRONT,
        'width' => 600, 'height' => 630, 'depth' => 471
      }
    )

    expected = [
      ['width', 600.0],
      ['depth', 471.0],
      ['height', 630.0]
    ]
    expected.each_with_index do |(key, fixed), axis|
      info = tool.send(:axis_info, axis)
      assert_equal key, info[:key]
      assert_equal fixed, info[:min]
      assert_equal fixed, info[:max]
    end
  end

  def test_combi_microwave_product_spec_is_fixed_to_the_published_envelope
    incoming = {
      category: 'Tall', width: 1200, height: 2280, depth: 750,
      front: Builder::COMBI_MICROWAVE_595_FRONT.to_sym,
      drawers: 4, wall: true, name: 'Wrong host envelope'
    }

    normalized = Builder.normalize_fixed_product_spec(incoming)

    assert_equal 'Accessories', normalized[:category]
    assert_equal :built_in_combi_microwave_595, normalized[:front]
    assert_equal 595.0, normalized[:width]
    assert_equal 455.0, normalized[:height]
    assert_equal 568.0, normalized[:depth]
    assert_equal 0, normalized[:drawers]
    refute normalized[:wall]
    assert_equal Builder::COMBI_MICROWAVE_595_NAME, normalized[:name]
    assert_equal 750, incoming[:depth], 'normalization must not mutate caller data'
  end

  def test_combi_microwave_json_ingress_ignores_editable_cabinet_dimensions
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Accessories',
      'front' => Builder::COMBI_MICROWAVE_595_FRONT,
      'width' => 1200,
      'height' => 2280,
      'depth' => 750
    )

    assert_equal 'Accessories', parsed[:category]
    assert_equal :built_in_combi_microwave_595, parsed[:front]
    assert_equal 595.0, parsed[:width]
    assert_equal 455.0, parsed[:height]
    assert_equal 568.0, parsed[:depth]
  end

  def test_retired_combi_ids_migrate_to_the_exact_combi_microwave
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Accessories',
      'front' => Builder::LEGACY_COMBI_MICROWAVE_595_FRONT,
      'width' => 595, 'height' => 454, 'depth' => 568
    )

    assert_equal Builder::COMBI_MICROWAVE_595_FRONT.to_sym, parsed[:front]
    assert_equal [595.0, 455.0, 568.0],
                 [parsed[:width], parsed[:height], parsed[:depth]]
    assert_equal Builder::COMBI_MICROWAVE_595_HOST_MODEL,
                 Builder.normalized_oven_appliance_model(
                   Builder::LEGACY_COMBI_MICROWAVE_595_HOST_MODEL
                 )
  end

  def test_combi_microwave_resize_grips_are_locked_on_all_three_axes
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Accessories',
        'front' => Builder::COMBI_MICROWAVE_595_FRONT,
        'width' => 595,
        'height' => 455,
        'depth' => 568
      }
    )

    expected = [
      ['width', 595.0],
      ['depth', 568.0],
      ['height', 455.0]
    ]
    expected.each_with_index do |(key, fixed), axis|
      info = tool.send(:axis_info, axis)
      assert_equal key, info[:key]
      assert_equal fixed, info[:min]
      assert_equal fixed, info[:max]
    end
  end

  def test_oven_housing_selects_the_exact_combi_without_becoming_an_accessory
    assert_equal Builder::STANDARD_OVEN_APPLIANCE_MODEL,
                 Builder.normalized_oven_appliance_model(nil)
    assert_equal Builder::COMBI_MICROWAVE_595_HOST_MODEL,
                 Builder.normalized_oven_appliance_model(
                   'id' => Builder::COMBI_MICROWAVE_595_HOST_MODEL
                 )

    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Base', 'front' => 'oven_housing',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'appliance_model' => {
        'id' => Builder::COMBI_MICROWAVE_595_HOST_MODEL, 'version' => 1
      }
    )

    assert_equal 'Base', parsed[:category]
    assert_equal :oven_housing, parsed[:front]
    assert_equal 600.0, parsed[:width]
    assert_equal 880.0, parsed[:height]
    assert_equal 619.0, parsed[:depth]
    assert_equal Builder::COMBI_MICROWAVE_595_HOST_MODEL,
                 parsed[:appliance_model]
  end

  def test_hosted_combi_microwave_uses_the_published_installation_opening
    frame = 4.0
    tall_clear = Builder.built_in_combi_microwave_595_host_clear_height(false)
    base_clear = Builder.built_in_combi_microwave_595_host_clear_height(true)

    assert_equal 450.0, tall_clear
    assert_equal 450.0, base_clear
    assert_equal 454.0,
                 Builder.built_in_combi_microwave_595_host_cavity_pitch(frame, false)
    assert_equal 454.0,
                 Builder.built_in_combi_microwave_595_host_cavity_pitch(frame, true)
    assert_equal 1.5,
                 Builder.built_in_combi_microwave_595_host_mount_z(0, frame, tall_clear)
    assert_equal 1.5,
                 Builder.built_in_combi_microwave_595_host_mount_z(0, frame, base_clear)
    drawer_zone = Builder.built_in_combi_microwave_595_base_drawer_zone(
      800.0, frame
    )
    assert_equal 341.0, drawer_zone
    assert_equal 455.0, 800.0 - drawer_zone - frame
    assert_equal 321.0,
                 Builder.built_in_combi_microwave_595_base_drawer_zone(
                   800.0, frame, 20.0
                 )
    assert_equal 550.0,
                 Builder.built_in_combi_microwave_595_min_carcass_depth(19.0)
  end

  def test_hosted_combi_microwave_depth_resize_keeps_the_published_niche_depth
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Base', 'front' => 'oven_housing',
        'appliance_model' => Builder::COMBI_MICROWAVE_595_HOST_MODEL,
        'front_thickness' => 19, 'back_thickness' => 6,
        'service_void' => 50
      }
    )

    assert_equal 569.0, tool.send(:cabinet_dimension_minimum, 'depth', 300.0)
  end

  def test_construction_dimensions_accept_string_keys_and_clamp_to_supported_ranges
    normalized = Builder.normalize_construction_opts(
      'panel_thickness' => 1,
      'back_thickness' => 99,
      'front_thickness' => 14,
      'front_reveal' => 99,
      'frame_width' => 2,
      'panel_recess' => 99,
      'edge_radius' => 9,
      'service_void' => 999
    )

    assert_equal 12.0, normalized[:panel_thickness]
    assert_equal 20.0, normalized[:back_thickness]
    assert_equal 15.0, normalized[:front_thickness]
    assert_equal 8.0, normalized[:front_reveal]
    assert_equal 40.0, normalized[:frame_width]
    assert_equal 15.0, normalized[:panel_recess]
    assert_equal 5.0, normalized[:edge_radius]
    assert_equal 150.0, normalized[:service_void]
  end

  def test_shaker_dimensions_survive_the_main_option_round_trip
    opts = KitchenCrafter::Main.parse_opts(
      JSON.generate('frame_width' => 90, 'panel_recess' => 12)
    )
    normalized = Builder.normalize_construction_opts(opts)

    assert_equal 90.0, normalized[:frame_width]
    assert_equal 12.0, normalized[:panel_recess]
    assert_includes KitchenCrafter::Main::EXTENDED_OPTION_KEYS, :frame_width
    assert_includes KitchenCrafter::Main::EXTENDED_OPTION_KEYS, :panel_recess
  end

  def test_corner_run_depth_normalization_does_not_require_comparable_clamp
    original = Comparable.instance_method(:clamp) if Comparable.method_defined?(:clamp)
    Comparable.module_eval { undef_method :clamp } unless original.nil?

    normalized = Builder.normalize_construction_opts(corner_run_depth: 999)

    assert_equal 900.0, normalized[:corner_run_depth]
  ensure
    unless original.nil?
      Comparable.module_eval { define_method(:clamp, original) }
    end
  end

  def test_nonpositive_and_nonfinite_construction_values_use_safe_defaults
    normalized = Builder.normalize_construction_opts(
      panel_thickness: -4,
      back_thickness: Float::INFINITY,
      front_thickness: '',
      front_reveal: nil,
      edge_radius: -1,
      service_void: Float::NAN
    )

    assert_equal 18.0, normalized[:panel_thickness]
    assert_equal 16.0, normalized[:back_thickness]
    assert_equal 19.0, normalized[:front_thickness]
    assert_equal 2.0, normalized[:front_reveal]
    assert_equal 0.8, normalized[:edge_radius]
    assert_equal 50.0, normalized[:service_void]
  end

  def test_numeric_dimensions_with_unit_suffixes_do_not_partially_coerce
    normalized = Builder.normalize_construction_opts(
      panel_thickness: '20mm',
      back_thickness: '18 mm',
      front_reveal: '3px',
      edge_radius: '1.5px',
      service_void: '75mm',
      corner_run_depth: '900mm'
    )

    assert_equal 18.0, normalized[:panel_thickness]
    assert_equal 16.0, normalized[:back_thickness]
    assert_equal 2.0, normalized[:front_reveal]
    assert_equal 0.8, normalized[:edge_radius]
    assert_equal 50.0, normalized[:service_void]
    assert_nil normalized[:corner_run_depth]
  end

  def test_construction_enums_accept_every_supported_value
    %w[draft standard ultra].each do |value|
      assert_equal value, Builder.normalize_construction_opts(detail_quality: value)[:detail_quality]
    end
    %w[square half_bullnose bullnose bevel ogee].each do |value|
      assert_equal value, Builder.normalize_construction_opts(countertop_profile: value)[:countertop_profile]
    end
    %w[none system32 front_only].each do |value|
      assert_equal value, Builder.normalize_construction_opts(shelf_pin_mode: value)[:shelf_pin_mode]
    end
    %w[confirmat dowel cam pocket].each do |value|
      assert_equal value, Builder.normalize_construction_opts(joinery: value)[:joinery]
    end
    %w[auto stainless belfast round_prep composite].each do |value|
      assert_equal value, Builder.normalize_construction_opts(sink_family: value)[:sink_family]
    end
    %w[apron_ceramic quartz_double_760].each do |value|
      assert_equal value, Builder.normalize_construction_opts(sink_model: value)[:sink_model]
    end
    assert_equal(
      Builder::QUARTZ_DOUBLE_SINK_MODEL,
      Builder.normalize_construction_opts(
        sink_model: Builder::LEGACY_QUARTZ_DOUBLE_SINK_MODEL
      )[:sink_model]
    )
  end

  def test_legacy_quartz_model_rebuilds_and_stamps_as_the_760_model
    normalized = Builder.normalize_construction_opts(
      sink_model: Builder::LEGACY_QUARTZ_DOUBLE_SINK_MODEL
    )
    assert_equal Builder::QUARTZ_DOUBLE_SINK_MODEL, normalized[:sink_model]

    layout = Builder.base_sink_layout(
      800, 581, Builder::LEGACY_QUARTZ_DOUBLE_SINK_MODEL
    )
    refute_nil layout
    assert_equal Builder::QUARTZ_DOUBLE_SINK_MODEL, layout['sink_model']
    assert_in_delta 760.0, layout['outer_width'], 0.001

    attributes = {}
    definition = Object.new
    definition.define_singleton_method(:set_attribute) do |_dict, key, value|
      attributes[key] = value
    end
    spec = {
      category: 'Base', width: 800, height: 880, depth: 600,
      front: 'door', wall: false
    }
    Builder.stamp(
      definition, spec, 'smooth',
      sink: true, countertop: false,
      sink_model: Builder::LEGACY_QUARTZ_DOUBLE_SINK_MODEL
    )

    assert_equal true, attributes['sink']
    assert_equal Builder::QUARTZ_DOUBLE_SINK_MODEL,
                 attributes['sink_model']
  end

  def test_main_stamps_legacy_quartz_as_canonical_for_every_lifecycle_ingress
    legacy = Builder::LEGACY_QUARTZ_DOUBLE_SINK_MODEL
    main = KitchenCrafter::Main
    preset = {
      'category' => 'Base', 'width' => 800, 'height' => 880, 'depth' => 600,
      'front' => 'door', 'opts' => { 'sink_model' => legacy }
    }
    stamped = {
      'category' => 'Base', 'width' => 800, 'height' => 880, 'depth' => 600,
      'front' => 'door', 'sink_model' => legacy
    }
    option_sets = {
      place: main.parse_opts(JSON.generate('sink_model' => legacy)),
      preset: main.user_preset_build_args(preset)[4],
      rebuild: main.spec_opts_from_stamp(stamped)[2]
    }

    option_sets.each do |flow, opts|
      attributes = {}
      definition = Object.new
      definition.define_singleton_method(:set_attribute) do |_dict, key, value|
        attributes[key] = value
      end

      main.stamp_extended_options(definition, opts)

      assert_equal Builder::QUARTZ_DOUBLE_SINK_MODEL,
                   attributes['sink_model'], flow.to_s
    end
  end

  def test_invalid_construction_enums_fall_back_predictably
    normalized = Builder.normalize_construction_opts(
      detail_quality: 'cinematic', countertop_profile: 'waterfall',
      shelf_pin_mode: 'random', joinery: 'nails', sink_family: 'unknown'
    )

    assert_equal 'standard', normalized[:detail_quality]
    assert_equal 'bullnose', normalized[:countertop_profile]
    assert_equal 'none', normalized[:shelf_pin_mode]
    assert_equal 'confirmat', normalized[:joinery]
    assert_equal 'auto', normalized[:sink_family]
    assert_equal 'apron_ceramic',
                 Builder.normalize_construction_opts(sink_model: 'unknown')[:sink_model]
  end

  def test_construction_booleans_distinguish_missing_true_and_false
    normalized = Builder.normalize_construction_opts(
      'sink_clips' => 'false', 'sink_silicone' => '1',
      'sink_waste' => 0, 'moisture_liner' => 'true'
    )

    refute normalized[:sink_clips]
    assert normalized[:sink_silicone]
    refute normalized[:sink_waste]
    assert normalized[:moisture_liner]
  end

  def test_finish_lifecycle_booleans_normalize_legacy_false_values
    result = KitchenCrafter::Main.finish_options_for_existing(
      nil, {}, { preserve_native_finish: 'false' }, 'color', '#336699'
    )
    assert_equal false, result[:preserve_native_finish]
    assert_equal 'color', result[:ftype]
    assert_equal '#336699', result[:fvalue]

    attributes = {}
    definition = Object.new
    definition.define_singleton_method(:set_attribute) do |_dict, key, value|
      attributes[key] = value
    end
    KitchenCrafter::Main.stamp_extended_options(definition, upstand: 'false')
    assert_equal false, attributes['upstand']
  end

  def test_every_handle_style_and_ui_size_is_accepted
    expected_styles = %w[
      auto round_bar square_bar t_bar arch bow knob edge cup_pull ring_pull
      leather_tab recessed_pull none
    ]
    expected_styles.each { |style| assert_equal style, Builder.normalize_handle_style(style) }
    Builder::HANDLE_SIZES.each { |size| assert_equal size, Builder.normalize_handle_size(size.to_s) }

    assert_equal [64, 96, 128, 160, 192, 256, 320, 480], Builder::HANDLE_SIZES
    assert_equal 'auto', Builder.normalize_handle_style('unsupported')
    assert_equal 128, Builder.normalize_handle_size(72)
    assert_equal 128, Builder.normalize_handle_size('96px')
    assert_equal 128, Builder.normalize_handle_size(96.5)
  end

  def test_saved_custom_rows_accept_symbol_keyed_preset_rows
    preset = {
      'width' => 600, 'height' => 880, 'depth' => 600,
      'front' => 'custom', 'rows' => [{ type: 'door', height: 740 }]
    }

    spec, = KitchenCrafter::Main.user_preset_build_args(preset)
    assert_equal :custom, spec[:front]
    assert_equal 740.0, spec[:rows].first[:height]
    assert_equal 'door', spec[:rows].first[:type]
  end

  def test_front_style_validation_accepts_only_supported_styles
    assert_equal 'shaker', Builder.normalize_front_style('shaker')
    assert_equal 'scandi', Builder.normalize_front_style('unknown')
    assert_equal %w[scandi smooth shaker glass], Builder::SUPPORTED_FRONT_STYLES
  end

  def test_handle_color_and_discrete_choices_are_validated
    assert_equal '#aabbcc', Builder.normalize_handle_color('#AABBCC')
    assert_equal Builder::HDL_COLOR, Builder.normalize_handle_color('brushed steel')
    assert_equal 'center', Builder.normalize_handle_placement('center')
    assert_equal 'auto', Builder.normalize_handle_placement('diagonal')
    assert_equal 'vertical', Builder.normalize_handle_orientation('vertical')
    assert_equal 'auto', Builder.normalize_handle_orientation('diagonal')
    assert_equal 'glass_sided', Builder.normalize_drawer_box_type('glass_sided')
    assert_equal 'timber', Builder.normalize_drawer_box_type('plastic')
  end

  def test_continuous_handle_dimensions_are_clamped_and_metadata_trimmed
    normalized = Builder.normalize_hardware_opts(
      handle_cc: 1,
      handle_overall_length: 2_000,
      handle_diameter: 1,
      handle_projection: 200,
      handle_inset: 2,
      handle_manufacturer: '  Blum  ',
      handle_sku: '  123-A  '
    )

    assert_equal 24.0, normalized[:cc]
    assert_equal 1_400.0, normalized[:overall_length]
    assert_equal 3.0, normalized[:diameter]
    assert_equal 90.0, normalized[:projection]
    assert_equal 10.0, normalized[:inset]
    assert normalized[:inset_explicit]
    assert_equal 'Blum', normalized[:manufacturer]
    assert_equal '123-A', normalized[:sku]
  end

  def test_missing_or_invalid_handle_dimensions_keep_legacy_defaults
    defaults = Builder.normalize_hardware_opts({})
    invalid = Builder.normalize_hardware_opts(
      handle_cc: 0, handle_length: 'bad', handle_diameter: -1,
      handle_projection: Float::INFINITY, handle_inset: ''
    )

    assert_nil defaults[:cc]
    assert_nil defaults[:overall_length]
    assert_nil defaults[:diameter]
    assert_nil defaults[:projection]
    assert_equal 45.0, defaults[:inset]
    refute defaults[:inset_explicit]
    assert_equal 'standard', defaults[:quality]
    assert_equal 105.0, defaults[:hinge_angle]
    assert_equal 'concealed_110', defaults[:hinge_model]

    assert_nil invalid[:cc]
    assert_nil invalid[:overall_length]
    assert_nil invalid[:diameter]
    assert_nil invalid[:projection]
    assert_equal 45.0, invalid[:inset]
    refute invalid[:inset_explicit]
  end

  def test_cabinets_do_not_generate_external_joinery_or_rear_mounting_hardware
    source = builder_source

    refute_includes source, 'def build_basic_joinery'
    refute_includes source, 'def build_wall_suspension'
    refute_includes source, "group.name = 'Joinery'"
    refute_includes source, "group.name = 'Wall Suspension'"
    refute_includes source, "bracket.name = 'Suspension Bracket'"
  end

  def test_mixed_custom_rows_lazily_create_their_structure_group
    source = builder_source
    method_body = source[/def build_custom_rows.*?^    end$/m].to_s

    assert_includes method_body, 'struct = nil'
    assert_includes method_body, 'ensure_struct = lambda do'
    assert_includes method_body, 'build_shelves(ensure_struct.call'
    assert_includes method_body, 'add_panel(ensure_struct.call'
    refute_match /sents\s*=\s*struct\.entities/, method_body
  end

  def test_custom_row_dividers_stop_before_the_back_panel
    source = builder_source
    method_body = source[/def build_custom_rows.*?^    end$/m].to_s

    assert_match(/add_panel\(ensure_struct\.call, "Divider Panel #\{i \+ 1\}",\s+pt, front_t, z, w - 2 \* pt, d - back_t, pt\)/,
                 method_body)
  end

  def test_drawer_bars_anchor_to_shaker_rails_like_doors
    source = builder_source
    drawer_method = source[/def add_drawer_hardware.*?^    end$/m].to_s
    door_method = source[/def add_door_hardware.*?^    end$/m].to_s

    # Smooth drawer fronts centre the pull; shaker fronts mount it centred on
    # the top rail (anchored to the real frame width), matching doors.
    assert_includes drawer_method, "normalize_front_style(front_style) == 'shaker'"
    assert_includes drawer_method, 'dh - frame_w / 2.0'
    assert_includes drawer_method, 'dh / 2.0'
    assert_includes door_method, "%w[shaker glass].include?(front_style.to_s)"
    assert_includes door_method, '[frame_width / 2.0, dh / 2.0].min'
  end

  def test_base_shaker_doors_default_to_horizontal_top_rail_handles
    config = Builder.normalize_hardware_opts({}).merge(cabinet_category: 'Base')

    assert_equal :h, Builder.resolved_hardware_orientation(config, :door, 'shaker')
    assert_equal :h, Builder.resolved_hardware_orientation(config, :door, 'glass')
    assert_equal :v, Builder.resolved_hardware_orientation(config.merge(cabinet_category: 'Wall'), :door, 'shaker')
    assert_equal :v, Builder.resolved_hardware_orientation(config.merge(orientation: 'vertical'), :door, 'shaker')
  end

  def test_standard_doors_build_one_complete_nested_concealed_hinge
    source = builder_source
    method_source = source[/def add_hinges.*?^    end$/m].to_s

    refute_includes method_source, 'add_hinge_cup_recess('
    assert_includes method_source, 'add_standard_concealed_hinge('
    refute_includes method_source, 'add_hinge_door('
    refute_includes method_source, 'add_hinge_plate('
    refute_includes method_source, 'add_hinge_links('
    assert_includes source, "assembly.name = 'Hinge'"
    assert_includes source, "cup.name = 'Hinge Cup and Flange'"
    assert_includes source,
                    "fixed.name = 'Hinge Mounting Plate and Folded Arm'"
    assert_includes source, "links.name = 'Hinge Articulated Links'"
    assert_includes source, "ents, assembly, 'Hinge', signature, :hardware"
  end

  def test_glass_remains_an_internal_front_style_for_catalog_cabinets
    assert_includes Builder::SUPPORTED_FRONT_STYLES, 'glass'
    assert_equal 'glass', Builder.normalize_front_style('glass')

    source = builder_source
    assert_operator source.scan("style = 'glass' if spec[:front].to_s == 'glass_door'").size, :>=, 2
    assert_includes source, '%w[custom display].include?(spec[:front].to_s)'
    # A section's OWN style is an explicit user choice and must survive; only an
    # inherited glass is family-checked against the catalog style.
    assert_includes source, "declared_style = (row[:style] || row['style']).to_s"
    assert_includes source, 'if declared_style.empty? && row_style =='
  end

  def test_glazed_cabinet_detects_every_way_a_cabinet_can_carry_glass
    assert Builder.glazed_cabinet?({ front: :glass_door }, 'scandi')
    assert Builder.glazed_cabinet?({ front: :display }, 'scandi')
    assert Builder.glazed_cabinet?({ front: :door }, 'glass')
    # A single glazed section inside an otherwise solid custom layout counts:
    # "hide interior" must not strip the shelves you see through the pane.
    assert Builder.glazed_cabinet?(
      { front: :custom, rows: [{ type: 'door', height: 800, style: 'glass' },
                               { type: 'door', height: 1200 }] }, 'shaker'
    )
    assert Builder.glazed_cabinet?(
      { front: :custom, rows: [{ 'type' => 'door', 'height' => 800, 'style' => 'glass' }] }, 'shaker'
    )
    refute Builder.glazed_cabinet?({ front: :door }, 'shaker')
    refute Builder.glazed_cabinet?(
      { front: :custom, rows: [{ type: 'drawer', height: 200 }] }, 'shaker'
    )
    refute Builder.glazed_cabinet?({ front: :custom, rows: nil }, 'smooth')
  end

  def test_open_shelving_cabinet_is_not_the_standalone_display_shelf
    cabinet = {
      category: 'Wall', kind: 'storage', front: :open_shelf, wall: true,
      width: 600, height: 800, depth: 389, drawers: 0, shelves: 4
    }
    managed_accessory = cabinet.merge(
      kind: 'open_shelf', height: 300, depth: 38, shelves: 0
    )
    direct_accessory = managed_accessory.merge(category: 'Accessories', kind: nil)

    assert Builder.open_shelving_cabinet?(cabinet)
    refute Builder.open_shelving_cabinet?(managed_accessory)
    refute Builder.open_shelving_cabinet?(direct_accessory)

    definition = SinkFakeDefinition.new
    Builder.stamp(definition, cabinet, 'smooth', shelves: 4, doors: 'double')
    assert_equal 'storage', definition.get_attribute(Builder::ADICT, 'kind')
    assert_equal 'open', definition.get_attribute(Builder::ADICT, 'doors')

    spec, _style, opts = KitchenCrafter::Main.spec_opts_from_stamp(
      'category' => 'Wall', 'kind' => 'storage', 'front' => 'open_shelf',
      'width' => 600, 'height' => 800, 'depth' => 389,
      'wall' => true, 'drawers' => 0, 'shelves' => 4, 'doors' => 'open'
    )
    assert_equal 'storage', spec[:kind]
    assert_equal 'open', opts[:doors]
  end

  def test_open_shelving_builds_a_doorless_carcass_and_accessory_builds_a_slab
    calls = []
    stubs = {
      material: ->(*_args) { Object.new },
      build_carcass: ->(*_args) { calls << :carcass },
      build_system_holes: ->(*_args) { calls << :system_holes },
      build_shelves: ->(*args) { calls << [:shelves, args.last] },
      build_doors: ->(*_args) { calls << :doors },
      add_panel: lambda { |*_args|
        calls << [:accessory_panel, _args[-4], _args[-3], _args[-2], _args[-1]]
      },
      build_accessory_mounting: ->(*_args) { calls << :accessory_mounting }
    }
    cabinet = {
      category: 'Wall', kind: 'storage', front: :open_shelf, wall: true,
      width: 600, height: 800, depth: 389, drawers: 0, shelves: 4
    }
    accessory = {
      category: 'Wall', kind: 'open_shelf', front: :open_shelf, wall: true,
      width: 600, height: 300, depth: 38, drawers: 0, shelves: 0
    }

    with_builder_stubs(stubs) do
      Builder.populate(nil, SinkFakeDefinition.new, cabinet, 'smooth', nil,
                       shelves: 4, plinth: false)
    end
    assert_includes calls, :carcass
    assert_includes calls, [:shelves, 4]
    refute_includes calls, :doors
    refute_includes calls, :accessory_mounting

    calls.clear
    with_builder_stubs(stubs) do
      Builder.populate(nil, SinkFakeDefinition.new, accessory, 'smooth', nil,
                       shelves: 0, plinth: false)
    end
    assert_includes calls, [:accessory_panel, 600.0, 300.0, 38.0, :front]
    assert_includes calls, :accessory_mounting
    refute_includes calls, :carcass
  end

  def test_generated_filler_uses_the_active_front_finish
    front_finish = Object.new
    built_parts = []
    mounting_calls = []
    stubs = {
      add_panel: lambda do |*_args|
        part = SinkFakeGroup.new
        built_parts << part
        part
      end,
      build_accessory_mounting: ->(*args) { mounting_calls << args }
    }
    filler = {
      category: 'Base', kind: 'filler', front: :filler, wall: false,
      width: 50, height: 880, depth: 619, plinth_h: 80,
      drawers: 0, shelves: 0
    }
    definition = SinkFakeDefinition.new

    with_builder_stubs(stubs) do
      Builder.populate(nil, definition, filler, 'smooth',
                       front_finish, plinth: true, drawers: 0, shelves: 0)
    end

    filler_container = definition.entities.groups.find do |group|
      group.name == 'Carcass'
    end
    refute_nil filler_container
    assert_same front_finish, filler_container.material
    assert_same front_finish, built_parts[0].material,
                'the manufactured filler panel must own the front finish'

    plinth_container = definition.entities.groups.find do |group|
      group.name == 'Base'
    end
    refute_nil plinth_container
    assert_same front_finish, plinth_container.material
    assert_same front_finish, built_parts[1].material,
                'the manufactured filler plinth must own the front finish'
    assert_empty mounting_calls,
                 'fillers must not generate rear cleats or other attachments'
  end

  def test_every_generated_filler_family_enters_the_front_finish_pipeline
    families = [
      'Filler Panel', 'Corner Filler', 'Corner Filler Return',
      'Wall Blind Fixed Cover', 'Wall Blind Perpendicular Filler'
    ]

    families.each do |family|
      assert_includes Builder::DIRECTIONAL_FRONT_GROUPS, family
      assert_includes Builder::FACE_FINISH_PART_FAMILIES, family
    end
  end

  def test_open_shelving_resize_axes_follow_the_cabinet_envelope
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Wall', 'kind' => 'storage', 'front' => 'open_shelf',
        'width' => 600, 'height' => 800, 'depth' => 389
      }
    )
    assert_equal %w[width depth height], (0..2).map { |axis| tool.send(:axis_info, axis)[:key] }

    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Wall', 'kind' => 'open_shelf', 'front' => 'open_shelf',
        'width' => 600, 'height' => 300, 'depth' => 38
      }
    )
    assert_equal %w[width height depth], (0..2).map { |axis| tool.send(:axis_info, axis)[:key] }
  end

  def test_hinge_model_selects_the_expected_default_opening_angle
    assert_equal 110.0, Builder.normalize_hardware_opts(hinge_model: 'soft_close_110')[:hinge_angle]
    assert_equal 155.0, Builder.normalize_hardware_opts(hinge_model: 'wide_155')[:hinge_angle]
    assert_equal 170.0, Builder.normalize_hardware_opts(hinge_angle: 999)[:hinge_angle]
    assert_equal 70.0, Builder.normalize_hardware_opts(hinge_angle: 10)[:hinge_angle]
  end

  def test_detail_segment_lod_is_deterministic
    assert_equal 16, Builder.detail_segments({ quality: 'draft' })
    assert_equal 24, Builder.detail_segments({ quality: 'standard' })
    assert_equal 32, Builder.detail_segments({ quality: 'ultra' })
    assert_equal 24, Builder.detail_segments({ quality: 'unknown' })
    assert_equal 3, Builder.detail_segments({ quality: 'draft' }, 3, 5, 7)
    assert_equal 5, Builder.detail_segments({ quality: 'standard' }, 3, 5, 7)
    assert_equal 7, Builder.detail_segments({ quality: 'ultra' }, 3, 5, 7)
  end

  def test_appliance_dimensions_match_published_product_drawings
    assert_equal 599.0, Builder::OVEN_CAV_H
    assert_equal 398.0, Builder::MICRO_CAV_H
    assert_equal 595.0, Builder::APPL_TRIM_W
    assert_equal 595.0, Builder::APPL_OVEN_TRIM_H
    assert_equal 394.0, Builder::APPL_MICRO_TRIM_H
    assert_equal [557.0, 570.0, 549.0],
                 [Builder::APPLIANCE_OVEN_BODY_W,
                  Builder::APPLIANCE_OVEN_BODY_H,
                  Builder::APPLIANCE_OVEN_BODY_D]
    assert_equal [540.0, 350.0, 296.0],
                 [Builder::APPLIANCE_MICRO_BODY_W,
                  Builder::APPLIANCE_MICRO_BODY_H,
                  Builder::APPLIANCE_MICRO_BODY_D]
    assert_equal 20.0, Builder::APPLIANCE_OVEN_FRONT_D
    assert_equal 21.0, Builder::APPLIANCE_MICRO_FRONT_D
    assert_equal 180.0, Builder::CUSTOM_APPL_ROW_MIN_H
  end

  def test_attached_cooktop_reserves_a_generic_fit_gap_below_the_worktop
    product = Builder.cooktop_product_for_model('generic_hob_600')
    refute_nil product
    assert_equal 592.0, product[:width]
    assert_equal 520.0, product[:depth]
    assert_equal 45.0, product[:height]
    assert_equal 43.0, Builder.cooktop_mounting_plane_height(product)

    assert_in_delta 32.9, Builder.cooktop_oven_fit_drop(product), 0.001
    assert_equal 22.0,
                 Builder.normalize_construction_opts('cooktop_oven_gap' => 22)[:cooktop_oven_gap]

    profile = Builder.cooktop_cutout_profile(600, 619, product)
    assert_in_delta 4.0, profile['x'], 0.001
    assert_in_delta 39.5, profile['y'], 0.001
    assert_equal 0.0, profile['radius']
  end

  def test_direct_builder_adds_the_attached_cooktop_at_the_finished_worktop
    spec = {
      category: 'Base', front: 'door', wall: false,
      width: 600, height: 880, depth: 619, plinth_h: 80
    }
    opts = {
      shelves: 0, countertop: true, cooktop_model: 'generic_hob_600',
      countertop_thickness: 38, front_thickness: 19, plinth: false
    }
    attachments = []
    cutouts = []
    stubs = {
      material: ->(*_args) { Object.new },
      build_carcass: ->(*_args) { nil },
      build_system_holes: ->(*_args) { nil },
      build_doors: ->(*_args) { nil },
      build_countertop: lambda { |_model, _entities, _width, _depth, _z, profiles|
        cutouts.concat(Array(profiles))
      },
      build_attached_cooktop_hardware: lambda { |_model, _entities, product,
                                                 width, depth, worktop_top_z|
        attachments << [product, width, depth, worktop_top_z]
      }
    }

    with_builder_stubs(stubs) do
      Builder.populate(nil, SinkFakeDefinition.new, spec, 'smooth', nil, opts)
    end

    assert_equal 1, attachments.length
    product, width, depth, worktop_top_z = attachments.first
    assert_equal 'generic_hob_600', Builder.cooktop_model_for_front(product[:front])
    assert_equal [600.0, 619.0, 918.0], [width, depth, worktop_top_z]
    assert cutouts.any? { |profile| profile['width'] == 592.0 && profile['depth'] == 520.0 }

    position = Builder.attached_cooktop_position(product, width, depth, worktop_top_z)
    assert_in_delta 4.0, position[0], 0.001
    assert_in_delta 39.5, position[1], 0.001
    assert_in_delta 875.1, position[2], 0.001
  end

  def test_managed_builder_defer_keeps_the_cutout_without_a_second_cooktop
    spec = {
      category: 'Base', front: 'door', wall: false,
      width: 600, height: 880, depth: 619, plinth_h: 80
    }
    calls = []
    cutouts = []
    opts = {
      shelves: 0, countertop: true, cooktop_model: 'generic_hob_600',
      defer_cooktop_hardware: true, front_thickness: 19, plinth: false
    }
    stubs = {
      material: ->(*_args) { Object.new },
      build_carcass: ->(*_args) { nil },
      build_system_holes: ->(*_args) { nil },
      build_doors: ->(*_args) { nil },
      build_countertop: lambda { |_model, _entities, _width, _depth, _z, profiles|
        cutouts.concat(Array(profiles))
      },
      build_attached_cooktop_hardware: ->(*_args) { calls << :cooktop }
    }

    with_builder_stubs(stubs) do
      Builder.populate(nil, SinkFakeDefinition.new, spec, 'smooth', nil, opts)
    end

    assert_empty calls
    assert cutouts.any? { |profile| profile['width'] == 592.0 && profile['depth'] == 520.0 }
  end

  def test_attached_cooktop_reference_round_trips_without_retyping_the_host
    host = SinkFakeDefinition.new
    spec = {
      category: 'Base', front: 'door', wall: false,
      width: 600, height: 880, depth: 619, plinth_h: 80
    }
    Builder.stamp(
      host, spec, 'smooth',
      countertop: true, cooktop_model: 'generic_hob_600'
    )

    assert_equal 'generic_hob_600',
                 host.get_attribute(Builder::ADICT, 'cooktop_model')
    assert_nil host.get_attribute(Builder::ADICT, 'cooktop_product_model')
    restored = Builder.with_persisted_cooktop_attachment(host, shelves: 2)
    assert_equal 'generic_hob_600', restored[:cooktop_model]
    explicit_remove = Builder.with_persisted_cooktop_attachment(
      host, cooktop_model: nil
    )
    assert explicit_remove.key?(:cooktop_model)
    assert_nil explicit_remove[:cooktop_model]

    accessory = SinkFakeDefinition.new
    accessory_spec = {
      category: 'Accessories', front: Builder::COOKTOP_600_FRONT,
      wall: false, width: 592, height: 520, depth: 45
    }
    Builder.stamp(accessory, accessory_spec, 'smooth', {})
    assert_equal 'KCS-C600-4Z',
                 accessory.get_attribute(Builder::ADICT, 'cooktop_product_model')
    assert_nil accessory.get_attribute(Builder::ADICT, 'cooktop_model')
  end

  def test_gas_hob_products_preserve_their_published_footprints_and_cutouts
    compact = Builder.cooktop_product_for_model('generic_gas_hob_600')
    wide = Builder.cooktop_product_for_model('generic_gas_hob_780')

    refute_nil compact
    assert_equal [600.0, 520.0, 63.0],
                 compact.values_at(:width, :depth, :height)
    assert_equal [555.0, 475.0, 15.0],
                 compact.values_at(:cutout_width, :cutout_depth, :cutout_radius)
    assert_equal [4.2, 3.3, 1.7], compact[:burner_outputs_kw]
    assert_equal [600.0, 570.0],
                 compact.values_at(:required_host_width, :min_host_depth)
    assert_equal 63.0, Builder.cooktop_surface_height(compact)
    assert_equal 103.0, compact[:rendered_height]

    refute_nil wide
    assert_equal [780.0, 460.0], wide.values_at(:width, :depth)
    assert_equal [700.0, 400.0, 20.0],
                 wide.values_at(:cutout_width, :cutout_depth, :cutout_radius)
    assert_equal [5.0, 5.0, 1.1], wide[:burner_outputs_kw]
    assert_equal [800.0, 570.0],
                 wide.values_at(:required_host_width, :min_host_depth)
    # The official 780 mm drawing has no vertical section. These two values are
    # an explicit presentation split, kept separate from its published XY data.
    assert_equal 108.0, Builder.cooktop_surface_height(wide)
    assert_equal 155.0, wide[:rendered_height]
  end

  def test_gas_hob_cutouts_are_centered_on_their_exact_hosts
    compact = Builder.cooktop_product_for_model('generic_gas_hob_600')
    compact_profile = Builder.cooktop_cutout_profile(600, 619, compact)
    assert_in_delta 22.5, compact_profile['x'], 0.001
    assert_in_delta 62.0, compact_profile['y'], 0.001
    assert_equal [555.0, 475.0, 15.0],
                 compact_profile.values_at('width', 'depth', 'radius')

    wide = Builder.cooktop_product_for_model('generic_gas_hob_780')
    wide_profile = Builder.cooktop_cutout_profile(800, 619, wide)
    assert_in_delta 50.0, wide_profile['x'], 0.001
    assert_in_delta 99.5, wide_profile['y'], 0.001
    assert_equal [700.0, 400.0, 20.0],
                 wide_profile.values_at('width', 'depth', 'radius')
  end

  def test_gas_hob_host_validation_is_exact_and_checks_the_recess
    compact = Builder.cooktop_product_for_model('generic_gas_hob_600')
    assert Builder.validate_cooktop_host!(compact, 600.0, 570.0, 18.0)
    assert Builder.validate_cooktop_host!(compact, 600.4, 619.0, 18.0)

    width_error = assert_raises(ArgumentError) do
      Builder.validate_cooktop_host!(compact, 800.0, 619.0, 18.0)
    end
    assert_match(/exact 600 mm cabinet/, width_error.message)
    depth_error = assert_raises(ArgumentError) do
      Builder.validate_cooktop_host!(compact, 600.0, 569.9, 18.0)
    end
    assert_match(/at least 570 mm cabinet depth/, depth_error.message)
    recess_error = assert_raises(ArgumentError) do
      Builder.validate_cooktop_host!(compact, 600.0, 619.0, 24.0)
    end
    assert_match(/needs 555 mm clear width/, recess_error.message)

    wide = Builder.cooktop_product_for_model('generic_gas_hob_780')
    assert Builder.validate_cooktop_host!(wide, 800.0, 619.0, 50.0)
    assert_raises(ArgumentError) do
      Builder.validate_cooktop_host!(wide, 600.0, 619.0, 18.0)
    end
    assert_raises(ArgumentError) do
      Builder.validate_cooktop_host!(wide, 800.0, 619.0, 51.0)
    end
  end

  def test_gas_hob_oven_reservations_use_the_glass_underside_mounting_plane
    compact = Builder.cooktop_product_for_model('generic_gas_hob_600')
    wide = Builder.cooktop_product_for_model('generic_gas_hob_780')

    assert_equal 55.0, Builder.cooktop_mounting_plane_height(compact)
    assert_equal 100.0, Builder.cooktop_mounting_plane_height(wide)
    assert_in_delta 44.9, Builder.cooktop_oven_fit_drop(compact), 0.001
    assert_in_delta 89.9, Builder.cooktop_oven_fit_drop(wide), 0.001
  end

  def test_gas_hob_geometry_keeps_one_hardware_owner_with_realistic_details
    source = builder_source
    build = source[/def build_gas_cooktop_visual.*?^    end$/m].to_s
    burner = source[/def add_gas_hob_burner.*?^    end$/m].to_s

    assert_includes build, "glass.name = 'Black Tempered-Glass Surface'"
    assert_includes build, 'add_gas_hob_underbody'
    assert_includes build, 'add_gas_hob_controls'
    assert_includes burner, 'add_gas_flame_ports'
    assert_includes burner, 'add_gas_igniter_and_thermocouple'
    assert_includes burner, 'add_gas_pan_support'
    assert_includes source, "support.name = 'Independent Cast-Iron Pan Support'"
    assert_includes source, "thermo.name = 'Thermocouple Flame-Safety Probe'"
    assert_includes source, 'signature = [:kcs_gas_hob, product[:model], product[:geometry_revision]]'
    refute_includes build, 'add_hardware_part',
                    'nested presentation details must not become separate BOM rows'
  end

  def test_appliance_fascia_size_does_not_follow_custom_door_reveal
    source = builder_source
    stack_method = source[/def build_appliance_tall.*?^    end$/m].to_s

    assert_includes stack_method, 'face_w = APPL_TRIM_W'
    assert_includes stack_method,
                    'face_h = kind == :microwave ? APPL_MICRO_TRIM_H : APPL_OVEN_TRIM_H'
    assert_includes stack_method, 'z + (cav_h - face_h) / 2.0'
    refute_includes stack_method, 'cav_h - 2 * rv'
    refute_includes stack_method, '[APPL_TRIM_W, w - 2 * rv].min'
  end

  def test_appliance_housing_rejects_depth_and_opening_that_distort_product_body
    source = builder_source
    stack_method = source[/def build_appliance_tall.*?^    end$/m].to_s
    face_method = source[/def appliance_face.*?^    rescue StandardError => e.*?^    end$/m].to_s

    assert_includes stack_method, 'if d < APPL_MIN_D'
    refute_includes stack_method, 'if d + front_t < APPL_MIN_D'
    assert_includes stack_method, 'opening_w = w - 2 * panel_t'
    assert_includes stack_method, 'opening_w < APPLIANCE_OVEN_BODY_W'
    assert_includes face_method, 'if product_specific'
    refute_includes face_method, 'body_w = [body_w, dx - 2 * trim].min'
    refute_includes face_method, 'body_d = [body_d, cavity_depth.to_f - front_d].min'
  end

  def test_invalid_appliance_housing_builders_raise_instead_of_leaving_a_partial_carcass
    base_error = assert_raises(ArgumentError) do
      Builder.build_oven_base(
        nil, nil, 605, 600, 800, 80, 1, :left, 'slab', nil, nil, 0
      )
    end
    assert_match(/nominal 600 mm cabinet/, base_error.message)

    tall_error = assert_raises(ArgumentError) do
      Builder.build_appliance_tall(
        nil, nil, 605, 600, 2000, 80, 2, :left, [Builder::OVEN_CAV_H],
        'slab', nil, nil, 0
      )
    end
    assert_match(/nominal 600 mm cabinet/, tall_error.message)

    source = builder_source
    base_method = source[/def build_oven_base.*?^    end$/m].to_s
    tall_method = source[/def build_appliance_tall.*?^    end$/m].to_s
    refute_match(/oven base skipped/, base_method)
    refute_match(/appliance tall skipped/, tall_method)
  end

  def test_custom_appliance_rows_stay_generic_in_arbitrary_openings
    source = builder_source
    custom_method = source[/def build_custom_oven_row.*?^    end$/m].to_s
    custom_rows_method = source[/def build_custom_rows.*?^    end$/m].to_s

    assert_includes custom_method, ':custom_microwave'
    assert_includes custom_method, ':custom_oven'
    assert_includes custom_method, 'show_appliance_models'
    assert_includes custom_method, 'if show_appliance_models'
    assert_includes custom_rows_method, 'show_appliance_models'
    refute_match(/height < 420 \? :microwave : :oven/, custom_method)
    assert_includes source, "'Generic built-in appliance'"
    assert_includes source, 'build_small_custom_appliance_front'
    assert_includes source, 'available_depth = cavity_depth.to_f + front_t - front_d'
    refute_includes source, 'body_d = [[cavity_depth.to_f - front_d, 120.0].max'
    assert_includes source, 'small_glass = build_small_custom_appliance_front'
    assert_includes source, 'small_glass[:width] + 20.0'
  end

  def test_custom_row_builder_refuses_an_oven_section_it_would_have_omitted
    error = assert_raises(ArgumentError) do
      Builder.build_custom_rows(
        nil, nil, 600, 600,
        [{ type: 'oven', height: 100 }, { type: 'door', height: 700 }],
        800, 80, 'left', 'slab', nil, nil, 0
      )
    end
    assert_match(/row 1 needs at least 180 mm/, error.message)

    source = builder_source[/def build_custom_rows.*?^    end$/m].to_s
    refute_match(/custom appliance row skipped/, source)
  end

  def test_custom_spec_parser_preserves_the_builder_minimum_for_oven_rows
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Base', 'front' => 'custom',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'rows' => [
        { 'type' => 'oven', 'height' => 100 },
        { 'type' => 'door', 'height' => 700 }
      ]
    )

    assert_equal 180.0, parsed[:rows].first[:height]
    assert_equal 'oven', parsed[:rows].first[:type]
  end

  def test_custom_spec_parser_rejects_nonfinite_and_non_numeric_dimensions
    {
      'width' => Float::NAN,
      'height' => Float::INFINITY,
      'depth' => 'not-a-number'
    }.each do |key, value|
      error = assert_raises(ArgumentError) do
        KitchenCrafter::Main.spec_from_json(
          'category' => 'Base', 'front' => 'custom',
          'width' => 600, 'height' => 880, 'depth' => 619,
          key => value, 'rows' => [{ 'type' => 'door', 'height' => Float::NAN }]
        )
      end
      assert_match(/#{key} must be (numeric|between)/, error.message)
    end

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_from_json(
        'category' => 'Accessories', 'front' => 'countertop',
        'width' => Float::NAN, 'height' => 'not-a-number', 'depth' => Float::INFINITY
      )
    end
    assert_match(/Accessory width must be between/, error.message)
  end

  def test_custom_spec_parser_rejects_fractional_storage_counts
    fractional_drawers = {
      'category' => 'Base', 'front' => 'door',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'drawers' => 1.9, 'shelves' => 1
    }
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_from_json(fractional_drawers)
    end
    assert_match(/Drawers must be a whole number/, error.message)

    fractional_row = fractional_drawers.merge(
      'front' => 'custom', 'drawers' => 0,
      'rows' => [{ 'type' => 'door', 'height' => 800, 'shelves' => 1.5 }]
    )
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_from_json(fractional_row)
    end
    assert_match(/Custom row shelves must be a whole number/, error.message)
  end

  def test_custom_row_ingress_rejects_non_object_rows
    payload = {
      'category' => 'Base', 'front' => 'custom',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'rows' => [nil]
    }
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_from_json(payload)
    end
    assert_match(/rows must contain objects/, error.message)

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.user_preset_build_args(payload.merge(
        'key' => 'user_1700000000_1101', 'drawers' => 0,
        'opts' => {}
      ))
    end
    assert_match(/Saved custom rows must contain objects/, error.message)

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_opts_from_stamp(payload.merge(
        'drawers' => 0, 'shelves' => 0
      ))
    end
    assert_match(/Stored custom rows must contain objects/, error.message)
  end

  def test_custom_row_ingress_rejects_unknown_types_instead_of_building_doors
    payload = {
      'category' => 'Base', 'front' => 'custom',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'rows' => [{ 'type' => 'hinge', 'height' => 800 }]
    }

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_from_json(payload)
    end
    assert_match(/Custom row has unknown type/, error.message)

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.user_preset_build_args(
        payload.merge('key' => 'user_bad_row_type', 'drawers' => 0, 'opts' => {})
      )
    end
    assert_match(/Saved custom row has unknown type/, error.message)

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_opts_from_stamp(
        payload.merge('drawers' => 0, 'shelves' => 0)
      )
    end
    assert_match(/Stored custom row has unknown type/, error.message)
  end

  def test_json_spec_ingress_rejects_unknown_category_and_front_values
    base = {
      'category' => 'Base', 'front' => 'door',
      'width' => 600, 'height' => 880, 'depth' => 619
    }

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_from_json(base.merge('category' => 'Garage'))
    end
    assert_match(/Cabinet category has unknown value/, error.message)

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_from_json(base.merge('front' => 'hinge'))
    end
    assert_match(/Cabinet front has unknown value/, error.message)

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.user_preset_build_args(
        base.merge('category' => 'Garage', 'drawers' => 0, 'opts' => {})
      )
    end
    assert_match(/Saved preset category has unknown value/, error.message)

    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_opts_from_stamp(
        base.merge('front' => 'hinge', 'drawers' => 0)
      )
    end
    assert_match(/Stored cabinet front has unknown value/, error.message)
  end

  def test_saved_preset_parser_rejects_fractional_storage_counts
    base = {
      'category' => 'Base', 'front' => 'door',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'drawers' => 1.5, 'opts' => {}
    }
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.user_preset_build_args(base)
    end
    assert_match(/Saved preset drawers must be a whole number/, error.message)

    custom = base.merge(
      'drawers' => 0, 'front' => 'custom',
      'rows' => [{ 'type' => 'door', 'height' => 800, 'shelves' => 2.5 }]
    )
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.user_preset_build_args(custom)
    end
    assert_match(/Saved custom row shelves must be a whole number/, error.message)

    with_options = base.merge('drawers' => 0, 'opts' => { 'shelves' => 1.5 })
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.user_preset_build_args(with_options)
    end
    assert_match(/Saved preset shelves must be a whole number/, error.message)

    malformed_options = base.merge('drawers' => 0, 'opts' => 'not-a-hash')
    _spec, _style, _ftype, _fvalue, parsed_options =
      KitchenCrafter::Main.user_preset_build_args(malformed_options)
    assert_nil parsed_options[:shelves]
    assert_nil parsed_options[:drawers]
  end

  def test_saved_preset_parser_rejects_nonfinite_dimensions_and_normalizes_oven_rows
    malformed = {
      'category' => 'Base', 'front' => 'door',
      'width' => Float::NAN, 'height' => Float::INFINITY, 'depth' => 'not-a-number',
      'drawers' => 0, 'opts' => {}
    }
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.user_preset_build_args(malformed)
    end
    assert_match(/Invalid width in saved preset/, error.message)

    saved = malformed.merge(
      'width' => 600, 'height' => 880, 'depth' => 619,
      'front' => 'custom',
      'rows' => [{ 'type' => 'oven', 'height' => 100 }]
    )
    parsed = KitchenCrafter::Main.user_preset_build_args(saved).first
    assert_equal 180.0, parsed[:rows].first[:height]
  end

  def test_saved_preset_boolean_strings_round_trip_as_booleans
    saved = {
      'category' => 'Base', 'front' => 'door',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'drawers' => 0,
      'wall' => 'false',
      'opts' => {
        'panel_direction' => 'false', 'hide_interior' => 'false',
        'countertop' => 'false', 'sink' => '0', 'plinth' => 'no'
      }
    }

    spec, _style, _ftype, _fvalue, options =
      KitchenCrafter::Main.user_preset_build_args(saved)
    assert_equal false, spec[:wall]
    assert_equal false, options[:panel_direction]
    assert_equal false, options[:hide_interior]
    assert_equal false, options[:countertop]
    assert_equal false, options[:sink]
    assert_equal false, options[:plinth]
  end

  def test_label_for_does_not_treat_string_false_wall_as_a_wall_card
    label = KitchenCrafter::Main.label_for(
      category: 'Corner', front: :door, wall: 'false',
      width: 880, height: 880, depth: 899
    )

    refute_match(/× H/, label)
  end

  def test_corner_json_false_wall_flag_does_not_select_the_wall_envelope
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Corner', 'front' => 'door', 'wall' => 'false',
      'width' => 880, 'height' => 880, 'depth' => 899
    )

    assert_equal 880.0, parsed[:width]
    assert_equal 880.0, parsed[:height]
    assert_equal 899.0, parsed[:depth]
    assert_equal false, parsed[:wall]
  end

  def test_stamped_parser_rejects_fractional_storage_counts
    base = {
      'category' => 'Base', 'front' => 'door',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'drawers' => 1.5
    }
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_opts_from_stamp(base)
    end
    assert_match(/Stored cabinet drawers must be a whole number/, error.message)

    with_shelves = base.merge('drawers' => 0, 'shelves' => 2.5)
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_opts_from_stamp(with_shelves)
    end
    assert_match(/Stored cabinet shelves must be a whole number/, error.message)

    with_row = base.merge(
      'drawers' => 0,
      'rows' => [{ 'type' => 'door', 'height' => 800, 'shelves' => 2.5 }]
    )
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_opts_from_stamp(with_row)
    end
    assert_match(/Stored custom row shelves must be a whole number/, error.message)
  end

  def test_stamped_parser_rejects_nonfinite_dimensions_and_normalizes_oven_rows
    malformed = {
      'category' => 'Base', 'front' => 'door',
      'width' => Float::NAN, 'height' => 880, 'depth' => 619,
      'drawers' => 0
    }
    error = assert_raises(ArgumentError) do
      KitchenCrafter::Main.spec_opts_from_stamp(malformed)
    end
    assert_match(/Stored cabinet width must be finite and positive/, error.message)

    stamped = malformed.merge(
      'width' => 600, 'front' => 'custom',
      'rows' => [{ 'type' => 'oven', 'height' => 100 }]
    )
    spec, _style, _opts = KitchenCrafter::Main.spec_opts_from_stamp(stamped)
    assert_equal 180.0, spec[:rows].first[:height]
  end

  def test_fixed_fridge_appliance_is_centered_inside_the_planning_slot
    transforms = []
    instance = Object.new
    instance.define_singleton_method(:transform!) { |transformation| transforms << transformation }

    Builder.centre_fixed_fridge_in_slot(instance, 936, 836)

    assert_equal 1, transforms.length
    assert_in_delta 50.0 * Builder::MM, transforms.first.origin[0], 0.000001
    assert_in_delta 0.0, transforms.first.origin[1], 0.000001
    assert_in_delta 0.0, transforms.first.origin[2], 0.000001

    transforms.clear
    Builder.centre_fixed_fridge_in_slot(instance, 836, 836)
    assert_empty transforms, 'a physical-width standalone slot should not shift the appliance'
  end

  def test_resize_minimum_converts_appliance_carcass_depth_to_overall_depth
    source = File.read(File.expand_path('../kitchen_crafter/resizer.rb', __dir__),
                       encoding: 'UTF-8')
    depth_guard = source[/when 'depth'.*?when 'height'/m].to_s

    assert_includes depth_guard, 'Builder::APPL_MIN_D + front_t'
    refute_match(/return \[Builder::APPL_MIN_D,/, depth_guard)
    assert_includes source, '2 * panel + Builder::APPLIANCE_OVEN_BODY_W'
    assert_includes source, "== 'oven' ? Builder::CUSTOM_APPL_ROW_MIN_H"
    assert_includes source, 'old_body * minimum / height'
  end

  def test_custom_microwave_cavity_uses_turntable_not_oven_racks
    source = builder_source
    cavity_method = source[/def build_appliance_cavity.*?^    end$/m].to_s

    assert_includes cavity_method, '%i[microwave custom_microwave].include?'
    assert_includes cavity_method, 'guide_count = compact ? 1 : 5'
    assert_includes cavity_method, "'rack_levels', compact ? 1 : 5"
  end

  def test_appliance_fascias_keep_product_specific_controls_and_editable_detail
    source = builder_source
    method_body = source[/def appliance_face.*?^    rescue StandardError => e.*?^    end$/m].to_s

    assert_includes method_body, "'Built-in appliance'"
    assert_includes method_body, "'11:30'"
    assert_includes method_body, 'add_appliance_flat_handle'
    assert_includes method_body, 'add_appliance_control_knob'
    assert_includes method_body, 'add_appliance_push_button'
    assert_includes source, "door.name = compact ? 'Microwave Door Glass' : 'Oven Door Glass'"
    assert_includes source, "cavity.set_attribute(ADICT, 'rack_levels'"
    refute_includes method_body, 'FULL-HEIGHT control column'
  end

  def test_appliance_trim_controls_and_frame_do_not_float_or_overlap
    source = builder_source
    stack_method = source[/def build_appliance_tall.*?^    end$/m].to_s
    face_method = source[/def appliance_face.*?^    rescue StandardError => e.*?^    end$/m].to_s
    knob_method = source[/def add_appliance_control_knob.*?^    end$/m].to_s

    assert_includes stack_method, 'appliance_frame_t = [[rv * 2.0, 2.0].max, 8.0].min'
    assert_includes face_method, 'side_h = [panel_z - (z + trim), 0.0].max'
    refute_includes face_method, 'add_box(flange.entities, x, y, z + dz - trim'
    assert_includes knob_method, '[kx, y - 1.2, kz]'
    assert_includes face_method, 'g.erase! if defined?(g)'
    assert_includes source, "slots.name = 'Recessed Vent Grilles'"
  end

  def test_appliance_fascia_return_meets_the_cabinet_frame_plane
    source = builder_source
    face_method = source[/def appliance_face.*?^    rescue StandardError => e.*?^    end$/m].to_s
    compact_method = source[/def build_small_custom_appliance_front.*?^    end$/m].to_s

    assert_includes face_method, 'visible_lip_depth = 6.0'
    assert_includes face_method,
                    'frame_return_depth = [front_t - visible_lip_depth, 0.0].max'
    assert_includes face_method,
                    'flange_depth = visible_lip_depth + frame_return_depth'
    assert_includes face_method, 'control_depth = [flange_depth, front_d].min'
    assert_includes face_method, "'frame_return_depth_mm'"
    assert_includes face_method, 'dx - 3.0, control_depth + 1.0, panel_h'
    assert_includes compact_method, 'width - 3.0, control_depth + 1.0, panel_h'
    assert_equal 13.0, Builder::FRONT_T - 6.0
  end

  def test_fixed_width_appliance_reveal_has_vertical_frame_jambs
    source = builder_source
    stack_method = source[/def build_appliance_tall.*?^    end$/m].to_s

    assert_includes stack_method, 'face_x = (w - face_w) / 2.0'
    assert_includes stack_method,
                    'add_panel(of.entities, "Appliance Frame Jamb'
    assert_includes stack_method, '0, 0, z, face_x, front_t, cav_h)'
    assert_includes stack_method, 'face_x + face_w, 0, z'
    assert_includes stack_method, 'w - face_x - face_w, front_t, cav_h'
    assert_in_delta 2.5, (600.0 - Builder::APPL_TRIM_W) / 2.0, 0.001
  end

  def test_countertop_profile_lod_increases_without_changing_endpoints
    profiles = %w[draft standard ultra].map do |quality|
      with_construction(detail_quality: quality, countertop_profile: 'ogee') do
        Builder.countertop_front_profile('ogee', 0.0, 0.0, 20.0)
      end
    end

    assert_equal [7, 13, 25], profiles.map(&:length)
    profiles.each do |profile|
      assert_in_delta 20.0, profile.first.last, 0.0001
      assert_in_delta 0.0, profile.last.last, 0.0001
    end
  end

  def test_adaptive_curve_segments_are_bounded_and_scale_with_arc_length
    small = Builder.adaptive_curve_segments(1, Math::PI, 12, 48, 2)
    medium = Builder.adaptive_curve_segments(10, Math::PI, 12, 48, 2)
    large = Builder.adaptive_curve_segments(1_000, Math::PI * 2, 12, 48, 2)

    assert_equal 12, small
    assert_operator medium, :>, small
    assert_equal 48, large
  end

  def test_definition_allocator_retries_a_deleted_preview_tombstone
    dead_definition = Struct.new(:valid?).new(false)
    live_definition = Struct.new(:valid?).new(true)
    definitions = Class.new do
      attr_reader :added_names

      def initialize(dead_definition, live_definition)
        @dead_definition = dead_definition
        @live_definition = live_definition
        @added_names = []
      end

      def [](_name)
        nil
      end

      def add(name)
        @added_names << name
        @added_names.length == 1 ? @dead_definition : @live_definition
      end
    end.new(dead_definition, live_definition)
    model = Struct.new(:definitions).new(definitions)

    allocated = Builder.add_definition(model, "Preview Tombstone #{object_id}")

    assert_same live_definition, allocated
    assert_equal 2, definitions.added_names.length
    refute_equal definitions.added_names[0], definitions.added_names[1]
  end

  def test_dishwasher_host_normalization_locks_width_and_preserves_larger_run_sizes
    normalized = Builder.normalize_fixed_product_spec(
      category: 'Tall', width: 800, height: 900, depth: 640,
      front: Builder::BUILT_IN_DISHWASHER_598_FRONT.to_sym,
      drawers: 5, wall: true
    )

    assert_equal 'Base', normalized[:category]
    assert_equal :built_in_dishwasher_598, normalized[:front]
    assert_equal 600.0, normalized[:width]
    assert_equal 900.0, normalized[:height]
    assert_equal 640.0, normalized[:depth]
    assert_equal 0, normalized[:drawers]
    refute normalized[:wall]

    minimum = Builder.normalize_fixed_product_spec(
      category: 'Base', width: 400, height: 700, depth: 500,
      front: Builder::BUILT_IN_DISHWASHER_598_FRONT.to_sym
    )
    assert_equal [600.0, 820.0, 599.0],
                 [minimum[:width], minimum[:height], minimum[:depth]]
  end

  def test_dishwasher_json_ingress_uses_the_native_base_module_contract
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Base',
      'front' => Builder::BUILT_IN_DISHWASHER_598_FRONT,
      'width' => 800,
      'height' => 900,
      'depth' => 640,
      'drawers' => 5
    )

    assert_equal ['Base', :built_in_dishwasher_598, 600.0, 900.0, 640.0, 0],
                 [parsed[:category], parsed[:front], parsed[:width],
                  parsed[:height], parsed[:depth], parsed[:drawers]]
  end

  def test_built_in_bar_fridge_json_ingress_preserves_the_preview_front
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Base',
      'front' => Builder::UNDER_COUNTER_FRIDGE_FRONT,
      'width' => 600,
      'height' => 880,
      'depth' => 619
    )

    assert_equal [:under_counter_fridge, 600.0, 880.0, 619.0],
                 [parsed[:front], parsed[:width], parsed[:height], parsed[:depth]]

    # The catalog exposes purchased products as Accessories while retaining a
    # separate Base build category. Direct accessory payloads must resolve to
    # the same floor-standing Base host rather than falling back to a door.
    accessory = KitchenCrafter::Main.spec_from_json(
      'category' => 'Accessories',
      'front' => Builder::UNDER_COUNTER_FRIDGE_FRONT,
      'width' => 600,
      'height' => 880,
      'depth' => 619
    )
    assert_equal ['Base', :under_counter_fridge, 600.0, 880.0, 619.0],
                 [accessory[:category], accessory[:front], accessory[:width],
                  accessory[:height], accessory[:depth]]
  end

  def test_built_in_bar_fridge_resize_width_is_locked_to_its_host_envelope
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Base',
        'front' => Builder::UNDER_COUNTER_FRIDGE_FRONT,
        'width' => Builder::UNDER_COUNTER_FRIDGE_HOST_WIDTH,
        'depth' => Builder::UNDER_COUNTER_FRIDGE_DEFAULT_HOST_DEPTH,
        'height' => Builder::UNDER_COUNTER_FRIDGE_HEIGHT
      }
    )

    width = tool.send(:axis_info, 0)
    assert_equal Builder::UNDER_COUNTER_FRIDGE_HOST_WIDTH, width[:min]
    assert_equal Builder::UNDER_COUNTER_FRIDGE_HOST_WIDTH, width[:max]
    assert_equal 'width', width[:key]
  end

  def test_built_in_bar_fridge_catalog_card_is_an_accessory_with_a_base_build_category
    main = KitchenCrafter::Main
    catalog = nil
    main.stub(:display_unit, [1000.0, 'm', 3]) do
      main.stub(:user_presets, []) { catalog = main.read_catalog }
    end

    bar = catalog.detect { |card| card['file'] == 'base_600_bar_fridge' }
    refute_nil bar
    assert_equal 'Accessories', bar['category']
    assert_equal 'Base', bar['build_category']
    assert_equal 'under_counter_fridge', bar['front']
    assert_equal [600, 880, 619], bar.values_at('wmm', 'hmm', 'dmm')
  end

  def test_unprofiled_wall_blind_json_ingress_preserves_the_880_legacy_envelope
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Wall', 'front' => 'blind',
      'width' => 600, 'height' => 600, 'depth' => 600,
      'blind_door_width' => 700
    )

    assert_equal ['Wall', :blind, 880.0, 800.0, 389.0, 400.0, true],
                 [parsed[:category], parsed[:front], parsed[:width],
                  parsed[:height], parsed[:depth], parsed[:blind_door_width],
                  parsed[:wall]]
    assert_nil parsed[:blind_profile]
  end

  def test_explicit_v2_wall_blind_json_ingress_uses_the_875_control_span
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Wall', 'front' => 'blind',
      'width' => 880, 'height' => 600, 'depth' => 475,
      'blind_profile' => 'wall_blind_corner_875_v2',
      'product_model' => '875 mm Wall Blind-Corner Assembly',
      'blind_door_width' => 700, 'system_depth_mm' => 500,
      'corner_projection_mm' => 389
    )

    assert_equal ['Wall', :blind, 875.0, 800.0, 389.0, 400.0, true],
                 [parsed[:category], parsed[:front], parsed[:width],
                  parsed[:height], parsed[:depth], parsed[:blind_door_width],
                  parsed[:wall]]
    assert_equal 'wall_blind_corner_875_v2', parsed[:blind_profile]
    assert_equal '875 mm Wall Blind-Corner Assembly', parsed[:product_model]
    assert_in_delta 370.0, parsed[:system_depth], 0.001
    assert_in_delta 475.0, parsed[:corner_projection], 0.001
  end

  def test_explicit_v2_wall_blind_json_ingress_preserves_the_300_door_variant
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Wall', 'front' => 'blind',
      'blind_profile' => 'wall_blind_corner_875_v2',
      'product_model' => '875 mm Wall Blind-Corner Assembly',
      'blind_door_width' => 300
    )

    assert_equal [875.0, 800.0, 389.0, 300.0],
                 parsed.values_at(:width, :height, :depth, :blind_door_width)
    assert_in_delta 498.0, parsed[:cover_panel_fixed_cut_width], 0.001
  end

  def test_wall_blind_corner_v2_control_geometry_matches_the_fitting_datums
    left = Builder.wall_blind_corner_875_layout('left')
    right = Builder.wall_blind_corner_875_layout('right')

    assert_equal [875.0, 0.0, 800.0, 370.0, 389.0, 0.0, 400.0,
                  402.0, 398.0, 486.0, -85.0, 85.0, -86.0, 86.0, 1.0],
                 left.values_at(:control_span, :frame_x, :frame_width,
                                :frame_system_depth, :frame_finished_depth,
                                :door_x, :door_width, :cover_x, :cover_width,
                                :return_x, :return_y, :return_depth,
                                :neighbor_start_y, :interface_zone,
                                :fitting_clearance)
    assert_equal [75.0, 475.0, 75.0, 373.0],
                 right.values_at(:frame_x, :door_x, :cover_x, :return_x)
    assert_in_delta 875.0, left[:frame_x] + left[:frame_width] + 75.0, 0.001
    assert_in_delta 875.0, right[:frame_x] + right[:frame_width], 0.001
    assert_in_delta 475.0, left[:frame_finished_depth] + left[:interface_zone], 0.001
    assert_in_delta 86.0, left[:return_depth] + left[:fitting_clearance], 0.001
  end

  def test_wall_blind_corner_300_door_recalculates_both_hands_fixed_cover
    left = Builder.wall_blind_corner_875_layout('left', 389.0, 300.0)
    right = Builder.wall_blind_corner_875_layout('right', 389.0, 300.0)

    assert_equal [300.0, 302.0, 498.0],
                 left.values_at(:door_width, :cover_x, :cover_width)
    assert_equal [575.0, 75.0, 498.0],
                 right.values_at(:door_x, :cover_x, :cover_width)
    assert_in_delta 800.0,
                    left[:door_width] + Builder::REVEAL + left[:cover_width],
                    0.001
  end

  def test_wall_blind_corner_can_absorb_the_aligned_base_corner_footprint
    layout = Builder.wall_blind_corner_875_layout(
      'left', 389.0, 400.0, 1270.0, 669.0
    )

    assert_equal [1270.0, 1195.0, 793.0, -279.0, 279.0],
                 layout.values_at(:control_span, :frame_width, :cover_width,
                                  :return_y, :return_depth)
    assert_in_delta 669.0,
                    layout[:frame_finished_depth] + layout[:interface_zone],
                    0.001
    assert_in_delta layout[:interface_zone],
                    layout[:return_depth] + layout[:fitting_clearance], 0.001
  end

  def test_wall_blind_corner_stamp_retains_current_and_legacy_identity
    cases = [
      [
        {
          category: 'Wall', kind: 'blind_corner', front: :blind, wall: true,
          width: 875, height: 800, depth: 389, drawers: 0, shelves: 3,
          product_model: Builder::WALL_BLIND_CORNER_PRODUCT_MODEL,
          blind_profile: Builder::WALL_BLIND_CORNER_PROFILE
        },
        Builder::WALL_BLIND_CORNER_PRODUCT_MODEL,
        Builder::WALL_BLIND_CORNER_PROFILE
      ],
      [
        {
          category: 'Wall', kind: 'blind_corner', front: :blind, wall: true,
          width: 880, height: 800, depth: 389, drawers: 0, shelves: 3,
          product_model: Builder::WALL_BLIND_CORNER_LEGACY_PRODUCT_MODEL,
          blind_profile: Builder::WALL_BLIND_CORNER_LEGACY_PROFILE
        },
        Builder::WALL_BLIND_CORNER_LEGACY_PRODUCT_MODEL,
        Builder::WALL_BLIND_CORNER_LEGACY_PROFILE
      ]
    ]

    cases.each do |incoming, expected_model, expected_profile|
      definition = SinkFakeDefinition.new
      spec = Builder.normalize_wall_blind_corner_spec(incoming)
      Builder.stamp(
        definition, spec, 'smooth',
        shelves: 3, countertop: false, plinth: false, base: 'builtin'
      )

      assert_equal expected_model,
                   definition.get_attribute(Builder::ADICT, 'product_model')
      assert_equal expected_profile,
                   definition.get_attribute(Builder::ADICT, 'blind_profile')
    end
  end

  def test_versioned_wall_blind_catalog_card_exposes_all_fixed_control_datums
    main = KitchenCrafter::Main
    catalog = nil
    main.stub(:display_unit, [1.0, 'mm', 0]) do
      main.stub(:user_presets, []) { catalog = main.read_catalog }
    end

    card = catalog.detect { |entry| entry['file'] == 'wall_me3002' }
    refute_nil card
    assert_equal ['Wall', 'blind', 875, 800, 389, 370, 400, 3],
                 card.values_at('category', 'front', 'wmm', 'hmm', 'dmm',
                                'system_depth_mm', 'blind_door_width', 'shelves')
    assert_equal 'wall_blind_corner_875_v2', card['blind_profile']
    assert_equal '875 mm Wall Blind-Corner Assembly', card['product_model']
    assert_in_delta 475.0, card['corner_projection_mm'], 0.001

    narrow = catalog.detect { |entry| entry['file'] == 'wall_blind_300' }
    refute_nil narrow
    assert_equal ['Wall', 'blind', 875, 300, 498],
                 narrow.values_at('category', 'front', 'wmm',
                                  'blind_door_width',
                                  'cover_panel_fixed_cut_width_mm')
    assert_equal card['blind_profile'], narrow['blind_profile']
    assert_equal card['product_model'], narrow['product_model']
  end

  def test_original_blind_corner_is_the_visible_base_catalog_default
    main = KitchenCrafter::Main
    catalog = nil
    main.stub(:display_unit, [1.0, 'mm', 0]) do
      main.stub(:user_presets, []) { catalog = main.read_catalog }
    end

    card = catalog.detect { |entry| entry['file'] == 'base_blind_1270' }
    refute_nil card
    assert_equal ['Base', 'blind', 1270, 880, 619, 1],
                 card.values_at('category', 'front', 'wmm', 'hmm', 'dmm', 'shelves')
    assert_nil card['product_model']
    assert_nil card['blind_profile']
    refute catalog.any? { |entry| entry['file'] == 'base_blind_me188_tester' },
           'the ME 188 tester must remain compatibility-only'
  end

  def test_drawer_door_blind_catalog_cards_expose_exact_neutral_profiles
    main = KitchenCrafter::Main
    catalog = nil
    main.stub(:display_unit, [1.0, 'mm', 0]) do
      main.stub(:user_presets, []) { catalog = main.read_catalog }
    end

    expected = {
      'base_blind_1275_drawer_door_shelf' =>
        [Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE, 1],
      'base_blind_1275_drawer_door_pullout' =>
        [Builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE, 0]
    }
    expected.each do |key, profile_and_shelves|
      card = catalog.detect { |entry| entry['file'] == key }
      refute_nil card
      assert_equal ['Base', 'blind', 1275.0, 880.0, 675.0, 1,
                    profile_and_shelves[1], true],
                   card.values_at('category', 'front', 'wmm', 'hmm', 'dmm',
                                  'drawers', 'shelves', 'fixed_dimensions')
      assert_equal [profile_and_shelves[0], 600.0, 600.0, 665.0, 675.0,
                    75.0, 1229.0, 575.0],
                   card.values_at('blind_profile', 'blind_door_width',
                                  'system_depth_mm', 'body_depth_mm',
                                  'rail_depth_mm', 'clearance_width_mm',
                                  'shelf_width_mm', 'shelf_depth_mm')
      %w[product_model manufacturer product_line retailer_sku].each do |field|
        assert_nil card[field], "#{key} must keep #{field} neutral"
      end
    end

    refute catalog.any? { |entry| entry['file'] == 'base_blind_me188_tester' },
           'adding neutral products must not expose the compatibility tester'
  end

  def test_drawer_door_blind_json_ingress_rejects_hostile_product_datums
    profiles = {
      Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE => 1,
      Builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE => 0
    }

    profiles.each do |profile, expected_shelves|
      parsed = KitchenCrafter::Main.spec_from_json(
        'category' => 'Base', 'kind' => 'storage', 'front' => 'blind',
        'width' => 222, 'height' => 333, 'depth' => 444,
        'drawers' => 8, 'shelves' => 8,
        'blind_profile' => profile, 'product_model' => 'retailer identity',
        'blind_door_width' => 250, 'system_depth_mm' => 300,
        'body_depth_mm' => 350, 'rail_depth_mm' => 400,
        'clearance_width_mm' => 25, 'shelf_width_mm' => 500,
        'shelf_depth_mm' => 250
      )

      assert_equal ['Base', 'blind_corner', :blind, 1275.0, 880.0, 675.0,
                    1, expected_shelves, profile],
                   parsed.values_at(:category, :kind, :front, :width, :height,
                                    :depth, :drawers, :shelves, :blind_profile)
      assert_equal [600.0, 600.0, 665.0, 675.0, 75.0, 1229.0, 575.0],
                   parsed.values_at(:blind_door_width, :system_depth,
                                    :body_depth, :rail_depth, :clearance_width,
                                    :shelf_width, :shelf_depth)
      assert_nil parsed[:product_model]
    end
  end

  def test_saved_drawer_door_blind_profiles_override_hostile_persisted_fields
    main = KitchenCrafter::Main
    profiles = {
      Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE => 1,
      Builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE => 0
    }

    profiles.each_with_index do |(profile, expected_shelves), index|
      persisted = {
        'key' => "user_1700000000_22#{index}",
        'name' => 'Cloud merged corner',
        'category' => 'Wall', 'front' => 'drawers',
        'width' => 'not-a-number', 'height' => -50, 'depth' => 1,
        'drawers' => 99, 'shelves' => 99, 'rows' => 'damaged rows',
        'wall' => 'true', 'plinth_h' => 999,
        'blind_profile' => profile,
        'product_model' => 'RETAILER MODEL',
        'manufacturer' => 'RETAILER', 'product_line' => 'PRODUCT LINE',
        'retailer_sku' => 'SKU-123',
        'blind_door_width' => 250, 'system_depth_mm' => 300,
        'body_depth_mm' => 350, 'rail_depth_mm' => 400,
        'clearance_width_mm' => 25, 'shelf_width_mm' => 500,
        'shelf_depth_mm' => 250,
        'opts' => {
          'blind_profile' => profile,
          'drawers' => 8.5, 'shelves' => 8.5, 'plinth' => false,
          'blind_door_width' => 251, 'system_depth_mm' => 301,
          'body_depth_mm' => 351, 'rail_depth_mm' => 401,
          'clearance_width_mm' => 26, 'shelf_width_mm' => 501,
          'shelf_depth_mm' => 251,
          'product_model' => 'OPTIONS RETAILER MODEL',
          'manufacturer' => 'OPTIONS RETAILER',
          'source_url' => 'https://retailer.invalid/product',
          'panel_thickness' => 16.0, 'front_thickness' => 17.0
        }
      }
      Builder::BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each do |key|
        persisted['opts'][key] ||= "stale #{key}"
      end
      persisted.delete('blind_profile') if index == 1
      catalog = nil
      main.stub(:display_unit, [1.0, 'mm', 0]) do
        main.stub(:user_presets, [persisted]) do
          catalog = main.read_catalog
        end
      end
      card = catalog.detect { |entry| entry['file'] == persisted['key'] }

      refute_nil card
      assert_equal ['Base', 'Base', 'blind', 1275.0, 880.0, 675.0,
                    1, expected_shelves, false, true, nil, 80.0],
                   card.values_at(
                     'category', 'build_category', 'front', 'wmm', 'hmm',
                     'dmm', 'drawers', 'shelves', 'wall',
                     'fixed_dimensions', 'rows', 'plinth_h'
                   )
      assert_equal [profile, 600.0, 600.0, 665.0, 675.0, 75.0,
                    1229.0, 575.0],
                   card.values_at(
                     'blind_profile', 'blind_door_width', 'system_depth_mm',
                     'body_depth_mm', 'rail_depth_mm',
                     'clearance_width_mm', 'shelf_width_mm', 'shelf_depth_mm'
                   )
      assert_equal [profile, 1, expected_shelves, true, 600.0, 600.0,
                    665.0, 675.0, 75.0, 1229.0, 575.0],
                   card['opts'].values_at(
                     'blind_profile', 'drawers', 'shelves', 'plinth',
                     'blind_door_width', 'system_depth_mm', 'body_depth_mm',
                     'rail_depth_mm', 'clearance_width_mm',
                     'shelf_width_mm', 'shelf_depth_mm'
                   )
      Builder::BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each do |key|
        assert_nil card[key], "saved neutral card must remove #{key}"
        refute card['opts'].key?(key),
               "saved neutral card options must remove #{key}"
      end

      spec, _style, _ftype, _fvalue, opts =
        main.user_preset_build_args(persisted)
      assert_equal ['Base', 'blind_corner', :blind, 1275.0, 880.0, 675.0,
                    1, expected_shelves, false, nil, 80.0],
                   spec.values_at(
                     :category, :kind, :front, :width, :height, :depth,
                     :drawers, :shelves, :wall, :rows, :plinth_h
                   )
      assert_equal [profile, 600.0, 600.0, 665.0, 675.0, 75.0,
                    1229.0, 575.0],
                   spec.values_at(
                     :blind_profile, :blind_door_width, :system_depth,
                     :body_depth, :rail_depth, :clearance_width,
                     :shelf_width, :shelf_depth
                   )
      refute spec.key?(:product_model)
      assert_equal [1, expected_shelves, true, 16.0, 17.0],
                   opts.values_at(
                     :drawers, :shelves, :plinth, :panel_thickness,
                     :front_thickness
                   )
      assert_equal 'not-a-number', persisted['width'],
                   'catalog normalization must not mutate persisted JSON'
    end
  end

  def test_saving_neutral_blind_profiles_keeps_save_catalog_and_build_in_sync
    main = KitchenCrafter::Main
    profiles = {
      Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE => 1,
      Builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE => 0
    }

    profiles.each do |profile, expected_shelves|
      written = nil
      records = []
      spec_json = JSON.generate(
        'name' => 'Saved neutral corner',
        'category' => 'Base', 'front' => 'blind',
        'width' => 222, 'height' => 333, 'depth' => 444,
        'drawers' => 9, 'shelves' => 9, 'blind_profile' => profile,
        'product_model' => 'RETAILER MODEL',
        'system_depth_mm' => 300, 'body_depth_mm' => 350,
        'rail_depth_mm' => 400, 'clearance_width_mm' => 25,
        'shelf_width_mm' => 500, 'shelf_depth_mm' => 250
      )
      options_json = JSON.generate(
        'drawers' => 7, 'shelves' => 7, 'plinth' => false,
        'blind_profile' => profile, 'product_model' => 'OPTIONS MODEL',
        'retailer_sku' => 'OPTIONS SKU',
        'system_depth_mm' => 301, 'shelf_width_mm' => 501,
        'panel_thickness' => 16.0
      )

      main.stub(:user_presets, records) do
        main.stub(:write_user_presets, lambda { |list|
          written = JSON.parse(JSON.generate(list))
          true
        }) do
          main.stub(:refresh_catalog, nil) do
            KitchenCrafter::Thumbs.stub(:generate_one, true) do
              main.stub(:display_unit, [1.0, 'mm', 0]) do
                main.save_preset(
                  spec_json, 'smooth', 'color', '#ffffff', options_json
                )
              end
            end
          end
        end
      end

      refute_nil written
      saved = written.last
      assert_equal [1275.0, 880.0, 675.0, 1, profile, nil, 600.0,
                    600.0, 665.0, 675.0, 75.0, 1229.0, 575.0, 80.0],
                   saved.values_at(
                     'width', 'height', 'depth', 'drawers', 'blind_profile',
                     'product_model', 'blind_door_width', 'system_depth_mm',
                     'body_depth_mm', 'rail_depth_mm', 'clearance_width_mm',
                     'shelf_width_mm', 'shelf_depth_mm', 'plinth_h'
                   )
      assert_equal [profile, 1, expected_shelves, true, 600.0, 1229.0],
                   saved['opts'].values_at(
                     'blind_profile', 'drawers', 'shelves', 'plinth',
                     'system_depth_mm', 'shelf_width_mm'
                   )
      refute saved['opts'].key?('product_model')
      refute saved['opts'].key?('retailer_sku')

      catalog = nil
      main.stub(:display_unit, [1.0, 'mm', 0]) do
        main.stub(:user_presets, [saved]) { catalog = main.read_catalog }
      end
      card = catalog.detect { |entry| entry['file'] == saved['key'] }
      spec, _style, _ftype, _fvalue, opts =
        main.user_preset_build_args(saved)

      assert_equal [1275.0, 880.0, 675.0, 1, expected_shelves, profile],
                   card.values_at(
                     'wmm', 'hmm', 'dmm', 'drawers', 'shelves',
                     'blind_profile'
                   )
      assert_equal [1275.0, 880.0, 675.0, 1, expected_shelves, profile],
                   spec.values_at(
                     :width, :height, :depth, :drawers, :shelves,
                     :blind_profile
                   )
      assert_equal [1, expected_shelves, true, 16.0],
                   opts.values_at(
                     :drawers, :shelves, :plinth, :panel_thickness
                   )
    end
  end

  def test_drawer_door_blind_resize_locks_all_product_axes
    profiles = [
      Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE,
      Builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE
    ]
    profiles.each do |profile|
      tool = KitchenCrafter::Resizer::StretchTool.allocate
      tool.instance_variable_set(
        :@stamp,
        {
          'category' => 'Base', 'kind' => 'blind_corner', 'front' => 'blind',
          'blind_profile' => profile,
          'width' => 1275, 'height' => 880, 'depth' => 675
        }
      )

      expected = [1275.0, 675.0, 880.0]
      3.times do |axis|
        info = tool.send(:axis_info, axis)
        assert_equal [expected[axis], expected[axis]],
                     info.values_at(:min, :max)
      end
    end
  end

  def test_drawer_door_blind_resize_returns_before_definition_split_or_rebuild
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Base', 'kind' => 'blind_corner', 'front' => 'blind',
        'blind_profile' => Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE,
        'width' => 1275.0, 'height' => 880.0, 'depth' => 675.0
      }
    )
    instance = Struct.new(:transformation).new(:unit_transform)
    tool.instance_variable_set(:@inst, instance)
    split_called = false
    rebuild_called = false

    Builder.stub(:release_shared_part, lambda { |_instance|
      split_called = true
      raise 'fixed resize must return before splitting the definition'
    }) do
      KitchenCrafter::Main.stub(:rebuild_with_finishes, lambda { |*_args|
        rebuild_called = true
        raise 'fixed resize must return before rebuilding geometry'
      }) do
        KitchenCrafter::Resizer::StretchTool.stub(
          :unit_rigid_transform?, true
        ) do
          assert_nil tool.send(:apply_resize, 0, 900.0, false)
          assert_nil tool.send(:apply_resize, 1, 1_200.0, false)
          assert_nil tool.send(:apply_resize, 2, 2_400.0, false)
        end
      end
    end

    refute split_called
    refute rebuild_called
  end

  def test_builder_refuses_structural_fronts_with_incompatible_hosts
    blind = { category: 'Base', kind: 'blind_corner', front: :blind }
    assert Builder.validate_special_front_host!(blind, 1270, 619, 800)
    assert_raises(ArgumentError) do
      Builder.validate_special_front_host!(
        blind.merge(kind: 'storage'), 1270, 619, 800
      )
    end
    assert_raises(ArgumentError) do
      Builder.validate_special_front_host!(
        blind.merge(front: :door), 1270, 619, 800
      )
    end
    assert_raises(ArgumentError) do
      Builder.validate_special_front_host!(blind, 868, 619, 800)
    end

    pantry = { category: 'Tall', kind: 'storage', front: :pantry }
    assert Builder.validate_special_front_host!(pantry, 400, 619, 2000)
    assert_raises(ArgumentError) do
      Builder.validate_special_front_host!(
        pantry.merge(category: 'Base'), 400, 619, 800
      )
    end
    assert_raises(ArgumentError) do
      Builder.validate_special_front_host!(pantry, 149, 619, 2000)
    end
    assert_raises(ArgumentError) do
      Builder.validate_special_front_host!(pantry, 400, 619, 899)
    end

    assert Builder.validate_special_front_host!(
      { category: 'Base', kind: 'filler', front: :open }, 200, 619, 800
    )
    assert_raises(ArgumentError) do
      Builder.validate_special_front_host!(
        { category: 'Base', kind: 'filler', front: :door }, 600, 619, 800
      )
    end
    assert_raises(ArgumentError) do
      Builder.validate_special_front_host!(
        { category: 'Base', kind: 'storage', front: :plinth_panel }, 600, 619, 800
      )
    end
    assert_raises(ArgumentError) do
      Builder.validate_special_front_host!(
        { category: 'Wall', kind: 'open_shelf', front: :door }, 600, 389, 600
      )
    end
  end

  def test_builder_refuses_a_carcass_smaller_than_its_own_construction
    spec = { category: 'Base', kind: 'storage', front: :door }
    with_construction(panel_thickness: 18, back_thickness: 16) do
      assert Builder.validate_basic_carcass_host!(spec, 56, 36, 56)
      assert_raises(ArgumentError) do
        Builder.validate_basic_carcass_host!(spec, 55, 36, 56)
      end
      assert_raises(ArgumentError) do
        Builder.validate_basic_carcass_host!(spec, 56, 35, 56)
      end
      assert_raises(ArgumentError) do
        Builder.validate_basic_carcass_host!(spec, 56, 36, 55)
      end
      assert Builder.validate_basic_carcass_host!(
        spec.merge(kind: 'filler', front: :open), 1, 1, 1
      )
    end
  end

  def test_builder_dimension_boundary_rejects_non_finite_and_non_numeric_values
    valid = { category: 'Base', front: :door, width: 600, height: 880, depth: 619 }
    assert Builder.validate_spec_dimensions!(valid)

    [nil, 0, -1, Float::NAN, Float::INFINITY, 'not-a-dimension'].each do |value|
      error = assert_raises(ArgumentError) do
        Builder.validate_spec_dimensions!(valid.merge(width: value))
      end
      assert_match(/Cabinet width must be finite and positive/, error.message)
    end

    error = assert_raises(ArgumentError) do
      Builder.validate_spec_dimensions!(nil)
    end
    assert_match(/Cabinet specification must be an object/, error.message)
  end

  def test_builder_canonicalizes_string_keyed_specs_at_every_geometry_boundary
    string_spec = {
      'category' => 'Base', 'front' => 'door', 'wall' => false,
      'width' => 600, 'height' => 880, 'depth' => 619,
      'drawers' => 0, 'shelves' => 1
    }
    assert_equal 600, Builder.normalize_spec_keys(string_spec)[:width]
    assert_equal 'door', Builder.normalize_spec_keys(string_spec)[:front]

    calls = []
    stubs = {
      material: ->(*_args) { Object.new },
      build_carcass: ->(*_args) { calls << :carcass },
      build_system_holes: ->(*_args) { calls << :system_holes },
      build_shelves: ->(*_args) { calls << :shelves },
      build_doors: ->(*_args) { calls << :doors }
    }

    with_builder_stubs(stubs) do
      Builder.populate(nil, SinkFakeDefinition.new, string_spec, 'smooth', nil,
                       shelves: 1, plinth: false)
    end

    assert_includes calls, :carcass
    assert_includes calls, :shelves
    assert_includes calls, :doors
  end

  def test_integrated_fridge_catalog_and_geometry_ingress_ignore_generic_storage_controls
    [2080, 2280].each do |height|
      card = KitchenCrafter::Main.preset("tall_600_fridge_freezer_#{height}")
      assert_equal [0, 0], card.values_at(:drawers, :shelves)
      spec = card.merge(drawers: 3, shelves: 2)
      opts = { drawers: 8, shelves: 6, plinth: true, open: 100 }
      normalized_spec, normalized_opts = Builder.integrated_fridge_storage_args(spec, opts)
      assert Builder.validate_storage_counts!(normalized_spec, normalized_opts)
      assert_equal [0, 0], normalized_spec.values_at(:drawers, :shelves)
      assert_equal [0, 0], normalized_opts.values_at(:drawers, :shelves)
      assert_equal 100, normalized_opts[:open]
      assert_equal [3, 2], spec.values_at(:drawers, :shelves)
      assert_equal [8, 6], opts.values_at(:drawers, :shelves)

      calls = []
      stubs = {
        material: ->(*_args) { Object.new },
        build_carcass: ->(*_args) { nil },
        build_system_holes: ->(*_args) { nil },
        build_integrated_fridge_540_ventilated_support_shelf: ->(*_args) { nil },
        build_base_for: ->(*_args) { nil },
        build_fridge_freezer_housing: ->(*args) { calls << args },
        build_shelves: ->(*_args) { flunk 'Generic cabinet shelves must not enter a fridge' }
      }
      with_builder_stubs(stubs) do
        Builder.populate(nil, SinkFakeDefinition.new, spec, 'smooth', nil, opts)
      end
      assert_equal 1, calls.length
      assert_equal height - 80, calls.first[4]
    end
  end

  def test_integrated_fridge_build_and_rebuild_persist_zero_storage_counts
    definition = SinkFakeDefinition.new
    definition.entities.define_singleton_method(:clear!) { nil }
    spec = { 'category' => 'Tall', 'front' => 'fridge_freezer',
             'width' => 600, 'height' => 2280, 'depth' => 619,
             'drawers' => 3, 'shelves' => 2 }
    opts = { 'drawers' => 8, 'shelves' => 6 }
    calls = []
    stubs = {
      add_definition: ->(*_args) { definition },
      add_definition_anchor: ->(*_args) { nil },
      remove_definition_anchor: ->(*_args) { nil },
      build_finishing_parts: ->(*_args) { nil },
      tag_opencutlist_materials: ->(*_args) { nil },
      populate: lambda { |_model, _defn, normalized_spec, _style, _finish, normalized_opts|
        assert Builder.validate_storage_counts!(normalized_spec, normalized_opts)
        calls << [normalized_spec.values_at(:drawers, :shelves),
                  normalized_opts.values_at(:drawers, :shelves)]
      }
    }
    with_builder_stubs(stubs) do
      assert_same definition, Builder.build(nil, spec, 'smooth', nil, opts)
      assert_same definition, Builder.rebuild(nil, definition, spec, 'smooth', nil, opts)
    end
    assert_equal [[[0, 0], [0, 0]], [[0, 0], [0, 0]]], calls
    assert_equal 0, definition.get_attribute(Builder::ADICT, 'drawers')
    assert_equal 0, definition.get_attribute(Builder::ADICT, 'shelves')
  end

  def test_builder_refuses_storage_counts_it_would_otherwise_clamp
    drawers = { category: 'Base', kind: 'storage', front: :drawers,
                drawers: 3, shelves: 0 }
    assert Builder.validate_storage_counts!(drawers, drawers: 8, shelves: 6)
    assert_raises(ArgumentError) do
      Builder.validate_storage_counts!(drawers, drawers: 9, shelves: 0)
    end
    assert_raises(ArgumentError) do
      Builder.validate_storage_counts!(drawers, drawers: 0, shelves: 0)
    end
    assert_raises(ArgumentError) do
      Builder.validate_storage_counts!(drawers, drawers: 3, shelves: 7)
    end

    oven = drawers.merge(kind: 'oven', front: :oven_housing, drawers: 3)
    assert_raises(ArgumentError) do
      Builder.validate_storage_counts!(oven, shelves: 0)
    end

    assert_raises(ArgumentError) do
      Builder.build_custom_rows(
        nil, nil, 600, 600,
        [{ type: 'door', height: 800, shelves: 7 }],
        800, 80, 'left', 'smooth', nil, nil, 0
      )
    end


    fridge = { category: 'Tall', kind: 'refrigeration',
               front: :fridge_freezer, shelves: 0 }
    assert Builder.validate_storage_counts!(fridge)
    assert_raises(ArgumentError) do
      Builder.validate_storage_counts!(fridge, drawers: 1, shelves: 0)
    end
    waste = { category: 'Base', kind: 'waste',
              front: :pullout_waste_sorting_600, drawers: 2, shelves: 0 }
    assert Builder.validate_storage_counts!(waste)
    assert_raises(ArgumentError) do
      Builder.validate_storage_counts!(waste, drawers: 3, shelves: 0)
    end
  end

  def test_builder_refuses_drawer_fronts_too_short_for_the_selected_count
    with_construction(front_reveal: 2) do
      spec = { category: 'Base', kind: 'storage', front: :drawers }
      assert_raises(ArgumentError) do
        Builder.validate_drawer_front_geometry!(spec, 56, 3)
      end
      assert Builder.validate_drawer_front_geometry!(spec, 56, 2)
    end
  end

  def test_me188_json_ingress_keeps_the_fixed_profile_envelope
    parsed = KitchenCrafter::Main.spec_from_json(
      'category' => 'Base', 'front' => 'blind',
      'width' => 600, 'height' => 600, 'depth' => 600,
      'product_model' => 'ME 188 tester', 'blind_profile' => 'me188_tester'
    )

    assert_equal ['Base', :blind, 1275.0, 880.0, 675.0, 600.0, 665.0, 75.0],
                 [parsed[:category], parsed[:front], parsed[:width],
                  parsed[:height], parsed[:depth], parsed[:blind_door_width],
                  parsed[:body_depth], parsed[:clearance_width]]
  end

  def test_me188_geometry_layout_keeps_the_75_mm_zone_and_mirrors_handing
    left = Builder.me188_layout(Builder::ME188_OVERALL_WIDTH, 'left')
    right = Builder.me188_layout(Builder::ME188_OVERALL_WIDTH, 'right')

    assert_equal [0.0, 675.0, 600.0],
                 left.values_at(:door_x, :blind_x, :blind_width)
    assert_equal [675.0, 0.0, 600.0],
                 right.values_at(:door_x, :blind_x, :blind_width)
    assert_equal Builder::ME188_CLEARANCE_WIDTH,
                 left[:blind_x] - left[:door_module_width]
    assert_equal Builder::ME188_CLEARANCE_WIDTH,
                 right[:door_x] - right[:blind_width]

    opts = Builder.effective_me188_options(
      { category: 'Base', front: :blind,
        product_model: Builder::ME188_PRODUCT_MODEL }, {}
    )
    assert_equal [18.0, 21.0, 95.0],
                 [opts[:panel_thickness], opts[:front_thickness], opts[:hinge_angle]]
  end

  def test_neutral_drawer_door_blind_profiles_normalize_to_the_fixed_envelope
    profiles = {
      Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE => 1,
      Builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE => 0
    }

    profiles.each do |profile, shelves|
      incoming = {
        category: 'Base', front: :blind, kind: 'storage',
        width: 600, height: 600, depth: 600, blind_profile: profile,
        product_model: 'retailer identity'
      }
      Builder::BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each do |key|
        incoming[key] = "stale #{key}"
      end
      normalized = Builder.normalize_base_blind_drawer_door_spec(incoming)

      assert_equal [1275.0, 880.0, 675.0],
                   normalized.values_at(:width, :height, :depth)
      assert_equal [600.0, 600.0, 665.0, 675.0, 75.0, 1229.0, 575.0],
                   normalized.values_at(
                     :blind_door_width, :system_depth, :body_depth,
                     :rail_depth, :clearance_width, :shelf_width, :shelf_depth
                   )
      assert_equal [profile, 1, shelves],
                   normalized.values_at(:blind_profile, :drawers, :shelves)
      assert_equal 'blind_corner', normalized[:kind]
      assert_equal 80.0, normalized[:plinth_h]
      Builder::BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each do |key|
        refute normalized.key?(key.to_sym),
               "neutral normalization must remove #{key}"
        refute normalized.key?(key),
               "neutral normalization must remove string #{key}"
      end
      assert Builder.base_blind_drawer_door?(normalized)
      refute Builder.me188_blind_corner?(normalized)
    end
  end

  def test_neutral_drawer_door_blind_layout_mirrors_only_the_access_zone
    with_construction(panel_thickness: 18.0, front_thickness: 21.0,
                      front_reveal: 2.0) do
      left = Builder.base_blind_drawer_door_layout(1275.0, 'left')
      right = Builder.base_blind_drawer_door_layout(1275.0, 'right')

      assert_equal [0.0, 675.0, 600.0],
                   left.values_at(:door_x, :blind_x, :blind_width)
      assert_equal [675.0, 0.0, 600.0],
                   right.values_at(:door_x, :blind_x, :blind_width)
      assert_equal [600.0, 200.0, 600.0],
                   left.values_at(:access_width, :drawer_row_height,
                                  :door_row_height)
      assert_equal [596.0, 196.0, 596.0, 596.0],
                   left.values_at(:drawer_front_width, :drawer_front_height,
                                  :door_front_width, :door_front_height)
      assert_equal left[:shelf_x], right[:shelf_x]
      assert_equal left[:shelf_width], right[:shelf_width]
      assert_equal [600.0, 600.0],
                   [left[:clearance_x], right[:clearance_x]]
      assert_equal [50.0, 70.0, 5.0, 71.0],
                   left.values_at(:filler_gap, :filler_board_width,
                                  :fitting_clearance, :filler_return_depth)
      assert_equal [600.0, 670.0, -50.0],
                   left.values_at(:filler_x, :filler_return_x,
                                  :filler_return_y)
      assert_equal [605.0, 584.0, -50.0],
                   right.values_at(:filler_x, :filler_return_x,
                                   :filler_return_y)
      assert_equal [706.0, 551.0],
                   [left[:plinth_corner_return_x],
                    right[:plinth_corner_return_x]]
      assert_equal [-50.0, 105.0],
                   left.values_at(:plinth_corner_return_y,
                                  :plinth_corner_return_depth)
      assert_in_delta 5.0,
                      left[:blind_x] -
                        (left[:filler_x] + left[:filler_board_width]),
                      0.001,
                      'the left filler must leave the 5 mm fitting tolerance on the blind side'
      assert_in_delta 5.0,
                      right[:filler_x] -
                        (right[:blind_x] + right[:blind_width]),
                      0.001,
                      'the right filler must mirror the 5 mm blind-side fitting tolerance'
      assert_equal 39.0, left[:shelf_y],
                   'the rectangular shelf must begin behind the 21 + 18 mm transition boards'
      assert_equal [644.0, 665.0, 665.0, 10.0, 675.0],
                   left.values_at(:body_depth, :body_envelope_depth,
                                  :rear_rail_y, :rear_rail_depth,
                                  :installed_depth)
      assert_in_delta left[:installed_depth],
                      left[:rear_rail_y] + left[:rear_rail_depth], 0.001

      divider_top = left[:divider_from_frame_bottom] +
                    Builder::BASE_BLIND_DRAWER_DOOR_BOARD_THICKNESS
      drawer_box_low = left[:drawer_from_frame_bottom] + 6.0
      assert_equal 600.0, divider_top
      assert_equal 608.0, drawer_box_low
      assert_operator divider_top, :<, drawer_box_low,
                      'the divider must end below the drawer-box side solids'
      assert_equal [18.0, 764.0],
                   left.values_at(:partition_from_frame_bottom,
                                  :partition_height)
      assert_equal 782.0,
                   left[:partition_from_frame_bottom] + left[:partition_height]
      assert_equal [628.0, 649.0],
                   left.values_at(:divider_depth, :back_panel_y)
      assert_in_delta left[:back_panel_y], 21.0 + left[:divider_depth], 0.001,
                      'the drawer divider must stop at the back-panel front face'
    end
  end

  def test_neutral_drawer_door_blind_profiles_default_to_generic_95_degree_hinges
    shelf_spec = Builder.normalize_base_blind_drawer_door_spec(
      category: 'Base', front: :blind,
      blind_profile: Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE
    )
    pullout_spec = Builder.normalize_base_blind_drawer_door_spec(
      category: 'Base', front: :blind,
      blind_profile: Builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE
    )
    shelf_opts = Builder.effective_base_blind_drawer_door_options(shelf_spec, {})
    pullout_opts = Builder.effective_base_blind_drawer_door_options(pullout_spec, {})

    assert_equal [18.0, 21.0, 2, true, 'concealed_corner_95', 95.0, 1, 1],
                 shelf_opts.values_at(
                   :panel_thickness, :front_thickness, :front_reveal, :plinth,
                   :hinge_model, :hinge_angle, :drawers, :shelves
                 )
    assert_equal [1, 0], pullout_opts.values_at(:drawers, :shelves)

    custom_front = Builder.effective_base_blind_drawer_door_options(
      shelf_spec, front_thickness: 16.0
    )
    assert_equal 16.0, custom_front[:front_thickness],
                 'an explicit non-default construction thickness must remain configurable'
    assert_equal true,
                 Builder.effective_base_blind_drawer_door_options(
                   shelf_spec, plinth: false
                 )[:plinth],
                 'the fixed 880 mm installed envelope must retain its 800 + 80 mm split'
  end

  def test_neutral_blind_pullout_keeps_baskets_below_one_hardware_boundary
    source = builder_source
    mechanism = source[/def build_blind_corner_mechanism.*?^    end$/m].to_s
    basket = source[/def add_wire_basket.*?^    end$/m].to_s
    realization = source[/def build_base_blind_drawer_door.*?^    end$/m].to_s

    assert_includes realization, "'Blind Corner Rear Suspension Rail'"
    assert_includes realization, 'rail_width.round(2)'
    assert_includes realization, 'pt.round(3)'
    assert_includes realization, 'layout[:rear_rail_y]'
    assert_includes realization, 'layout[:rear_rail_depth]'
    assert_includes realization, "'Corner Filler'"
    assert_includes realization, "'Corner Filler Return'"
    assert_includes realization, "'Plinth Corner Return'"
    assert_includes realization, 'layout[:filler_return_depth]'
    assert_includes realization, 'layout[:plinth_corner_return_depth]'
    refute_includes realization, "'Blind Corner Distance Piece'"
    assert_includes mechanism, '"Blind Basket #{index + 1}", false'
    assert_includes basket, 'unless componentize'
    assert_includes basket, "'presentation_only', true"
    assert_includes mechanism, 'componentize_group_part('
    assert_includes mechanism, 'panel_t.round(3)'
    assert_includes mechanism, 'back_t.round(3)'
    assert_includes mechanism, 'front_t.round(3)'
    assert_includes mechanism,
                    'construction_opts[:service_void].to_f.round(3)'
  end

  def test_neutral_drawer_door_blind_stamp_records_layout_without_brand_identity
    cases = {
      Builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE => 'adjustable_shelf',
      Builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE => 'two_shelf_pullout'
    }

    cases.each do |profile, interior|
      spec = Builder.normalize_base_blind_drawer_door_spec(
        category: 'Base', front: :blind, blind_profile: profile
      )
      opts = Builder.effective_base_blind_drawer_door_options(spec, {})
      definition = SinkFakeDefinition.new
      Builder.stamp(definition, spec, 'smooth', opts)

      assert_equal profile,
                   definition.get_attribute(Builder::ADICT, 'blind_profile')
      assert_equal 'drawer_over_door',
                   definition.get_attribute(Builder::ADICT, 'blind_front_layout')
      assert_equal interior,
                   definition.get_attribute(Builder::ADICT, 'blind_interior')
      stamped_rows = %w[blind_access_width_mm blind_drawer_row_height_mm
                         blind_door_row_height_mm].map { |key|
        definition.get_attribute(Builder::ADICT, key)
      }
      assert_equal [600.0, 200.0, 600.0],
                   stamped_rows
      stamped_filler = %w[
        blind_geometry_revision blind_filler_gap_mm
        blind_filler_board_width_mm blind_fitting_clearance_mm
        blind_filler_return_depth_mm
      ].map { |key| definition.get_attribute(Builder::ADICT, key) }
      assert_equal [2, 50.0, 70.0, 5.0, 71.0], stamped_filler
      assert_nil definition.get_attribute(Builder::ADICT, 'product_model')
      assert_equal 'concealed_corner_95',
                   definition.get_attribute(Builder::ADICT, 'hinge_model')
    end
  end

  def test_every_builtin_catalog_front_is_accepted_by_preview_json_ingress
    missing = KitchenCrafter::Main::PRESETS.map do |preset|
      (preset[:front] || :door).to_s
    end.uniq.reject do |front|
      KitchenCrafter::Main::FRONT_KINDS.include?(front)
    end

    assert_empty missing,
                 "catalog fronts missing from Main::FRONT_KINDS: #{missing.join(', ')}"
  end

  def test_fixed_cooktop_and_integrated_hood_grips_are_locked
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    %w[gas_hob_600 cooktop_400 integrated_hood_600 hood_wall_low hood_wall_high].each do |front|
      spec = Builder.normalize_fixed_product_spec(front: front, category: 'Accessories')
      tool.instance_variable_set(:@stamp, spec.transform_keys(&:to_s))
      (0..2).each do |axis|
        info = tool.send(:axis_info, axis)
        assert_equal spec[info[:key].to_sym], info[:min], front
        assert_equal info[:min], info[:max], front
      end
    end
  end

  def test_dishwasher_resize_locks_width_and_protects_opening_depth_and_height
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Base',
        'front' => Builder::BUILT_IN_DISHWASHER_598_FRONT,
        'width' => 600, 'height' => 880, 'depth' => 619,
        'front_thickness' => 22
      }
    )

    width = tool.send(:axis_info, 0)
    depth = tool.send(:axis_info, 1)
    height = tool.send(:axis_info, 2)
    assert_equal [600.0, 600.0], [width[:min], width[:max]]
    assert_equal 602.0, depth[:min]
    assert_equal 820.0, height[:min]
  end

  def test_waste_sorting_hosts_normalize_without_stretching_the_organizers
    pullout = Builder.normalize_fixed_product_spec(
      category: 'Tall', width: 800, height: 920, depth: 640,
      front: Builder::PULLOUT_WASTE_SORTING_600_FRONT.to_sym,
      drawers: 5, shelves: 4, wall: true
    )
    under_sink = Builder.normalize_fixed_product_spec(
      category: 'Wall', width: 400, height: 500, depth: 500,
      front: Builder::UNDER_SINK_WASTE_SORTING_600_FRONT.to_sym,
      drawers: 5, shelves: 4, wall: true
    )

    assert_equal ['Base', :pullout_waste_sorting_600, 600.0, 920.0,
                  640.0, 2, 0, false],
                 [pullout[:category], pullout[:front], pullout[:width],
                  pullout[:height], pullout[:depth], pullout[:drawers],
                  pullout[:shelves], pullout[:wall]]
    assert_equal ['Base', :under_sink_waste_sorting_600, 600.0, 710.0,
                  597.0, 1, 0, false],
                 [under_sink[:category], under_sink[:front],
                  under_sink[:width], under_sink[:height], under_sink[:depth],
                  under_sink[:drawers], under_sink[:shelves],
                  under_sink[:wall]]
  end

  def test_waste_sorting_json_ingress_uses_native_base_contracts
    pullout = KitchenCrafter::Main.spec_from_json(
      'category' => 'Base',
      'front' => Builder::PULLOUT_WASTE_SORTING_600_FRONT,
      'width' => 800, 'height' => 900, 'depth' => 640,
      'drawers' => 5
    )
    under_sink = KitchenCrafter::Main.spec_from_json(
      'category' => 'Base',
      'front' => Builder::UNDER_SINK_WASTE_SORTING_600_FRONT,
      'width' => 400, 'height' => 500, 'depth' => 500,
      'drawers' => 5
    )

    assert_equal [:pullout_waste_sorting_600, 600.0, 900.0, 640.0, 2],
                 [pullout[:front], pullout[:width], pullout[:height],
                  pullout[:depth], pullout[:drawers]]
    assert_equal [:under_sink_waste_sorting_600, 600.0, 710.0, 597.0, 1],
                 [under_sink[:front], under_sink[:width], under_sink[:height],
                  under_sink[:depth], under_sink[:drawers]]
  end

  def test_waste_sorting_resize_locks_width_and_protects_host_clearances
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    [Builder::PULLOUT_WASTE_SORTING_600_FRONT,
     Builder::UNDER_SINK_WASTE_SORTING_600_FRONT].each do |front|
      tool.instance_variable_set(
        :@stamp,
        {
          'category' => 'Base', 'front' => front,
          'width' => 600, 'height' => 880, 'depth' => 619,
          'front_thickness' => 19
        }
      )
      width = tool.send(:axis_info, 0)
      depth = tool.send(:axis_info, 1)
      height = tool.send(:axis_info, 2)
      assert_equal [600.0, 600.0], [width[:min], width[:max]]
      assert_equal 597.0, depth[:min]
      expected_height = front == Builder::UNDER_SINK_WASTE_SORTING_600_FRONT ?
                          710.0 : 650.0
      assert_equal expected_height, height[:min]
    end
  end

  def test_under_sink_waste_resize_preserves_body_clearance_with_tall_plinth
    tool = KitchenCrafter::Resizer::StretchTool.allocate
    tool.instance_variable_set(
      :@stamp,
      {
        'category' => 'Base',
        'front' => Builder::UNDER_SINK_WASTE_SORTING_600_FRONT,
        'width' => 600, 'height' => 880, 'depth' => 619,
        'front_thickness' => 19, 'plinth_h' => 100
      }
    )

    height = tool.send(:axis_info, 2)
    assert_equal 730.0, height[:min]
  end

  def test_texture_identity_does_not_confuse_equal_basenames
    main = KitchenCrafter::Main
    Dir.mktmpdir('kcs-textures') do |root|
      first_dir = File.join(root, 'first')
      second_dir = File.join(root, 'second')
      FileUtils.mkdir_p(first_dir)
      FileUtils.mkdir_p(second_dir)
      first = File.join(first_dir, 'oak.png')
      second = File.join(second_dir, 'oak.png')
      File.open(first, 'wb') { |file| file.write('first') }
      File.open(second, 'wb') { |file| file.write('second') }

      assert main.same_texture_file?(first, first)
      refute main.same_texture_file?(first, second)
    end
  end

  def test_embedded_texture_temp_file_is_removed_when_encoding_fails
    texture = Struct.new(:filename) do
      def write(path)
        File.binwrite(path, 'temporary texture')
        true
      end
    end.new('')
    material = Struct.new(:texture).new(texture)
    before = Dir.glob(File.join(Dir.tmpdir, 'kitchen_crafter_texture_*.png')).sort

    File.stub(:binread, ->(_path) { raise IOError, 'simulated read failure' }) do
      assert_nil KitchenCrafter::Main.material_texture_data_uri(material)
    end

    after = Dir.glob(File.join(Dir.tmpdir, 'kitchen_crafter_texture_*.png')).sort
    assert_equal before, after
  end

  def test_model_texture_path_outside_owned_roots_is_rejected_before_filesystem_access
    texture = Struct.new(:filename).new(File.join(Dir.tmpdir, 'kcs-untrusted-texture.jpg'))
    material = Struct.new(:texture).new(texture)

    File.stub(:realpath, ->(_path) { flunk 'an untrusted model texture must not be probed' }) do
      File.stub(:binread, ->(_path) { flunk 'an untrusted model texture must not be read' }) do
        assert_nil KitchenCrafter::Main.material_texture_data_uri(material)
      end
    end
  end

  def test_packaged_texture_path_is_the_only_direct_source_that_can_be_encoded
    texture_path = File.join(KitchenCrafter::Main::MODULE_DIR, 'icons', 'logo.png')
    texture = Struct.new(:filename).new(texture_path)
    material = Struct.new(:texture).new(texture)

    assert_match(/\Adata:image\/png;base64,/, KitchenCrafter::Main.material_texture_data_uri(material))
  end

  def test_picker_texture_paths_reject_unc_and_uri_forms
    main = KitchenCrafter::Main
    refute main.local_texture_source('\\\\server\\share\\oak.png')
    refute main.local_texture_source('file:///C:/oak.png')
    refute main.local_texture_source('../oak.png')
  end

  def test_malformed_user_preset_does_not_hide_builtins_or_valid_cards
    main = KitchenCrafter::Main
    malformed = {
      'key' => 'user_1700000000_1001', 'category' => 'Base',
      'width' => Object.new, 'height' => 880, 'depth' => 619
    }
    valid = {
      'key' => 'user_1700000000_1002', 'category' => 'Base', 'name' => 'Valid custom',
      'width' => 600, 'height' => 880, 'depth' => 619, 'opts' => 'not-a-hash'
    }
    fractional = {
      'key' => 'user_1700000000_1003', 'category' => 'Base',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'drawers' => 1.5
    }
    catalog = nil

    main.stub(:user_presets, [nil, 'bad', malformed, valid, fractional]) do
      catalog = main.read_catalog
    end

    assert catalog.any? { |card| card['file'] == 'base_600_door' }
    assert catalog.any? { |card| card['file'] == 'user_1700000000_1002' }
    refute catalog.any? { |card| card['file'] == 'user_1700000000_1001' }
    refute catalog.any? { |card| card['file'] == 'user_1700000000_1003' }
  end

  def test_parseable_nonnumeric_preset_dimension_does_not_break_catalog_sort
    main = KitchenCrafter::Main
    malformed = {
      'key' => 'user_1700000000_1011', 'category' => 'Base',
      'width' => 'not-a-number', 'height' => 880, 'depth' => 619
    }
    valid = {
      'key' => 'user_1700000000_1012', 'category' => 'Base',
      'name' => 'Sortable custom',
      'width' => 600, 'height' => 880, 'depth' => 619
    }
    catalog = nil

    main.stub(:user_presets, [malformed, valid]) do
      catalog = main.read_catalog
    end

    assert catalog.any? { |card| card['file'] == 'base_600_door' }
    assert catalog.any? { |card| card['file'] == valid['key'] }
    refute catalog.any? { |card| card['file'] == malformed['key'] }
  end

  def test_saving_a_non_object_options_payload_is_rejected
    main = KitchenCrafter::Main
    captured = nil
    spec_json = JSON.generate(
      'category' => 'Base', 'front' => 'door',
      'width' => 600, 'height' => 880, 'depth' => 619
    )

    main.stub(:user_presets, []) do
      main.stub(:write_user_presets, lambda { |list|
        captured = list
        true
      }) do
        main.stub(:parse_opts, {}) do
          main.stub(:refresh_catalog, nil) do
            KitchenCrafter::Thumbs.stub(:generate_one, nil) do
                main.save_preset(spec_json, 'smooth', 'asis', '', JSON.generate([]))
            end
          end
        end
      end
    end

    assert_nil captured
  end

  def test_user_preset_keys_are_validated_and_thumbnail_paths_are_confined
    main = KitchenCrafter::Main
    valid_key = 'user_1700000000_42'

    Dir.mktmpdir('kcs-user-thumbs') do |root|
      thumbs = File.join(root, 'thumbs')
      with_user_thumbs_dir(thumbs) do
        assert main.valid_user_preset_key?(valid_key)
        refute main.valid_user_preset_key?('user_named_preset')
        refute main.valid_user_preset_key?('../../outside')

        path = main.user_thumbnail_path(valid_key)
        assert_equal File.expand_path(thumbs), File.dirname(path)
        assert_equal "#{valid_key}.png", File.basename(path)
        assert_raises(ArgumentError) { main.user_thumbnail_path('../../outside') }
        assert_raises(ArgumentError) { main.user_thumbnail_path('user_1_2/../../../outside') }
      end
    end
  end

  def test_new_preset_key_skips_an_existing_same_second_nonce
    existing = [
      { 'key' => 'user_1700000000_42' },
      { 'key' => 'user_1700000000_43' }
    ]

    assert_equal 'user_1700000000_44',
                 KitchenCrafter::Main.unique_user_preset_key(
                   existing, 1_700_000_000, 42
                 )
  end

  def test_invalid_persisted_preset_keys_are_ignored_and_never_written
    main = KitchenCrafter::Main
    valid = { 'key' => 'user_1700000000_2001', 'category' => 'Base' }
    duplicate = valid.merge('name' => 'Duplicate')
    invalid = { 'key' => '../../outside', 'category' => 'Base' }

    Dir.mktmpdir('kcs-presets') do |root|
      path = File.join(root, 'user_presets.json')
      File.open(path, 'wb') do |file|
        file.write(JSON.generate([invalid, valid, duplicate]))
      end
      with_user_presets_path(path) do
        assert_equal [valid], main.user_presets
        refute main.write_user_presets([valid, invalid])
        refute main.write_user_presets([valid, duplicate])
        assert_equal [invalid, valid, duplicate], JSON.parse(File.binread(path))
      end
    end
  end

  def test_dialog_selection_observer_rebinds_on_active_model_change
    main = KitchenCrafter::Main
    first_selection = ObserverSelectionFake.new
    second_selection = ObserverSelectionFake.new
    first_model = ObserverModelFake.new(first_selection)
    second_model = ObserverModelFake.new(second_selection)
    app_observer = nil
    removed_app_observers = []
    refreshes = []

    with_main_dialog_observer_state do
      main.instance_variable_set(:@dialog, Object.new)
      add_app_observer = lambda do |observer|
        app_observer = observer
        true
      end
      remove_app_observer = lambda do |observer|
        removed_app_observers << observer
        true
      end
      push_selection = lambda { |force = false| refreshes << [:selection, force] }
      push_lines = lambda { |force = false| refreshes << [:lines, force] }

      Sketchup.stub(:add_observer, add_app_observer) do
        Sketchup.stub(:remove_observer, remove_app_observer) do
          main.stub(:push_selection_state, push_selection) do
            main.stub(:push_selected_line_state, push_lines) do
              assert main.rebind_dialog_selection(first_model, false)
              refute_nil app_observer
              selection_observer = first_selection.added_observers.last
              assert_instance_of KitchenCrafter::Main::SelectionWatcher,
                                 selection_observer
              assert_empty refreshes

              app_observer.onActivateModel(second_model)

              assert_includes first_selection.removed_observers, selection_observer
              assert_includes second_selection.added_observers, selection_observer
              assert_equal [[:selection, true], [:lines, true]], refreshes
              assert_same second_selection,
                          main.instance_variable_get(:@observed_selection)

              assert main.detach_dialog_observers
              assert_includes second_selection.removed_observers, selection_observer
              assert_equal [app_observer], removed_app_observers
              assert_nil main.instance_variable_get(:@observed_selection)
              refute main.instance_variable_get(:@dialog_app_observer_installed)
            end
          end
        end
      end
    end
  end

  def test_selection_bridge_notifies_when_one_cabinet_replaces_another
    main = KitchenCrafter::Main
    calls = []
    dialog = Object.new
    dialog.define_singleton_method(:execute_script) { |script| calls << script }
    cabinet = Struct.new(:definition, :entityID)
    selection = [cabinet.new(Object.new, 31)]
    model = Struct.new(:selection).new(selection)
    flags = %i[@dialog @dialog_ready @selection_callback_model @last_sel_key @last_sel_count]
    original = flags.map { |key| main.instance_variable_get(key) }
    main.instance_variable_set(:@dialog, dialog)
    main.instance_variable_set(:@dialog_ready, true)
    main.instance_variable_set(:@selection_callback_model, model)
    main.instance_variable_set(:@last_sel_key, nil)
    main.stub(:product_settings_of, { 'category' => 'Base' }) do
      main.push_selection_state
      selection.replace([cabinet.new(Object.new, 61)])
      main.push_selection_state
      main.push_selection_state
    end
    assert_equal 2, calls.length
    assert calls.all? { |script| script.include?('setSelectionAvailable(1, 0, true)') }
  ensure
    flags.zip(original).each { |key, value| main.instance_variable_set(key, value) }
  end

  def test_main_reports_an_actionable_message_when_no_model_is_active
    messages = []
    UI.stub(:messagebox, lambda { |message, *_args| messages << message }) do
      assert_nil KitchenCrafter::Main.active_model_or_notify('building a cabinet')
    end

    assert_equal ['Open a SketchUp model before building a cabinet.'], messages
  end

  def test_corrupt_user_preset_file_is_never_overwritten_as_empty
    main = KitchenCrafter::Main
    existing_key = 'user_1700000000_3001'
    new_key = 'user_1700000000_3002'
    Dir.mktmpdir('kcs-presets') do |root|
      path = File.join(root, 'user_presets.json')
      File.open(path, 'wb') { |file| file.write('{broken') }
      with_user_presets_path(path) do
        assert_equal [], main.user_presets
        catalog_error = nil
        capture_io do
          catalog_error = assert_raises(JSON::ParserError) { main.read_catalog }
        end
        refute_empty catalog_error.message
        refute main.write_user_presets([{ 'key' => new_key }])
        assert_equal '{broken', File.binread(path)

        valid = [{ 'key' => existing_key, 'category' => 'Base' }]
        File.open(path, 'wb') { |file| file.write(JSON.generate(valid)) }
        assert_equal valid, main.user_presets
        assert main.write_user_presets(valid + [{ 'key' => new_key }])
        assert_equal 2, JSON.parse(File.binread(path)).length
      end
    end
  end

  def test_preset_write_rechecks_file_after_an_earlier_successful_load
    main = KitchenCrafter::Main
    original = [{ 'key' => 'user_1700000000_3501', 'category' => 'Base' }]
    replacement = [{ 'key' => 'user_1700000000_3502', 'category' => 'Wall' }]

    Dir.mktmpdir('kcs-presets') do |root|
      path = File.join(root, 'user_presets.json')
      File.open(path, 'wb') { |file| file.write(JSON.generate(original)) }
      with_user_presets_path(path) do
        assert_equal original, main.user_presets
        File.open(path, 'wb') { |file| file.write('{cloud-sync-partial') }

        refute main.write_user_presets(replacement)
        assert_equal '{cloud-sync-partial', File.binread(path)
      end
    end
  end

  def test_config_save_rename_failure_keeps_the_previous_file
    main = KitchenCrafter::Main
    payload = {
      'schema_id' => main::CONFIG_FILE_SCHEMA,
      'version' => main::CONFIG_FILE_VERSION,
      'name' => 'Atomic configuration',
      'recipe' => valid_config_recipe
    }

    Dir.mktmpdir('kcs-config') do |root|
      path = File.join(root, 'kitchen.kcsconfig.json')
      File.open(path, 'wb') { |file| file.write('previous configuration') }
      UI.stub(:savepanel, path) do
        File.stub(:rename, lambda { |_from, _to| raise IOError, 'simulated rename failure' }) do
          assert_nil main.save_config_file(JSON.generate(payload))
        end
      end

      assert_equal 'previous configuration', File.binread(path)
      assert_empty Dir.glob(File.join(root, '.kitchen.kcsconfig.json.tmp-*'))
    end
  end

  def test_config_finish_values_are_rejected_before_html_rendering
    main = KitchenCrafter::Main
    base = {
      'schema_id' => main::CONFIG_FILE_SCHEMA,
      'version' => main::CONFIG_FILE_VERSION,
      'name' => 'Safe configuration',
      'recipe' => valid_config_recipe
    }
    safe = base.merge(
      'finish' => {
        'type' => 'material', 'value' => 'Oak', 'color' => '#aabbcc',
        'label' => 'Oak', 'tex' => 'data:image/png;base64,iVBORw0KGgo='
      }
    )
    assert main.validate_config_file!(safe)

    ['javascript:alert(1)', 'data:text/html;base64,PHNjcmlwdD4='].each do |texture|
      payload = base.merge('finish' => safe['finish'].merge('tex' => texture))
      assert_raises(RuntimeError) { main.validate_config_file!(payload) }
    end

    unsafe_slots = base.merge(
      'finish_slots' => {
        'fronts' => {
          'type' => 'color', 'value' => '#112233',
          'color' => '" onload="alert(1)'
        }
      }
    )
    assert_raises(RuntimeError) { main.validate_config_file!(unsafe_slots) }
  end

  def test_config_validation_deep_parses_before_the_browser_can_replace_a_draft
    main = KitchenCrafter::Main
    base = {
      'schema_id' => main::CONFIG_FILE_SCHEMA,
      'version' => main::CONFIG_FILE_VERSION,
      'manual' => true,
      'recipe' => valid_config_recipe
    }

    normalized = Marshal.load(Marshal.dump(base))
    assert main.validate_config_file!(normalized)
    assert_equal KitchenCrafter::LayoutContract::RECIPE_VERSION,
                 normalized['recipe']['recipe_version']
    assert_equal false, normalized['freeform']
    assert_equal 3000.0, normalized['request']['run_length']
    assert_equal 'straight', normalized['request']['shape']
    assert_equal 1, normalized['request']['seed']
    assert_equal 'adjacent', normalized['request']['sink_gap']
    assert_equal 'one_cabinet', normalized['request']['oven_sink_gap']
    assert_equal false, normalized['request']['feng_shui']

    partial_request = Marshal.load(Marshal.dump(base))
    partial_request['request'] = { 'seed' => 0, 'sink_gap' => nil }
    assert main.validate_config_file!(partial_request)
    assert_equal 0, partial_request['request']['seed']
    assert_equal 3000.0, partial_request['request']['run_length']
    assert_equal 'adjacent', partial_request['request']['sink_gap']
    assert_equal 'one_cabinet', partial_request['request']['oven_sink_gap']

    invalid_sink_selection = Marshal.load(Marshal.dump(base))
    invalid_sink_selection['request'] = {
      'run_length' => 3000, 'sink_selection' => 'mystery_bowl'
    }
    assert_raises(RuntimeError) do
      main.validate_config_file!(invalid_sink_selection)
    end

    stale_geometry = Marshal.load(Marshal.dump(base))
    stale_geometry['request'] = {
      'run_length' => 9_000, 'leg_b_length' => 2_600,
      'leg_c_length' => 2_400, 'peninsula_length' => 1_000,
      'shape' => 'u', 'seed' => 0
    }
    assert main.validate_config_file!(stale_geometry)
    assert_equal [3_000.0, 0.0, 0.0, 0.0, 'straight', 0],
                 stale_geometry['request'].values_at(
                   'run_length', 'leg_b_length', 'leg_c_length',
                   'peninsula_length', 'shape', 'seed'
                 ),
                 'stale request geometry must not disagree with its exact recipe'

    missing_version = Marshal.load(Marshal.dump(base))
    missing_version['recipe'].delete('recipe_version')
    error = assert_raises(ArgumentError) do
      main.validate_config_file!(missing_version)
    end
    assert_match(/Unsupported .* version/, error.message)

    malformed_run = Marshal.load(Marshal.dump(base))
    malformed_run['recipe']['runs'] = [nil]
    assert_raises(StandardError) { main.validate_config_file!(malformed_run) }

    malformed_freeform_run = {
      'schema_id' => main::CONFIG_FILE_SCHEMA,
      'version' => main::CONFIG_FILE_VERSION,
      'freeform' => true,
      'recipe' => {
        'schema_id' => KitchenCrafter::FreeformScene::SCHEMA_ID,
        'scene_version' => KitchenCrafter::FreeformScene::SCENE_VERSION,
        'runs' => [nil], 'placements' => []
      }
    }
    error = assert_raises(ArgumentError) do
      main.validate_config_file!(malformed_freeform_run)
    end
    assert_match(/run 1 must be an object/, error.message)

    mismatched_family = Marshal.load(Marshal.dump(base))
    mismatched_family['freeform'] = true
    error = assert_raises(RuntimeError) do
      main.validate_config_file!(mismatched_family)
    end
    assert_match(/workflow does not match/, error.message)

    string_boolean = Marshal.load(Marshal.dump(base))
    string_boolean['manual'] = 'false'
    assert_raises(RuntimeError) { main.validate_config_file!(string_boolean) }

    fractional_version = Marshal.load(Marshal.dump(base))
    fractional_version['version'] = 1.5
    assert_raises(RuntimeError) { main.validate_config_file!(fractional_version) }

    unsafe_freeform = {
      'schema_id' => main::CONFIG_FILE_SCHEMA,
      'version' => main::CONFIG_FILE_VERSION,
      'freeform' => true,
      'recipe' => {
        'schema_id' => KitchenCrafter::FreeformScene::SCHEMA_ID,
        'scene_version' => KitchenCrafter::FreeformScene::SCENE_VERSION,
        'runs' => [{
          'id' => 'A', 'kind' => 'wall',
          'clear_length_mm' => 1e308,
          'levels' => { 'base' => {} }
        }],
        'placements' => []
      }
    }
    error = assert_raises(ArgumentError) do
      main.validate_config_file!(unsafe_freeform)
    end
    assert_match(/no more than 60000 mm/, error.message)

    negative_freeform = Marshal.load(Marshal.dump(unsafe_freeform))
    negative_freeform['recipe']['runs'][0]['clear_length_mm'] = 3_000
    negative_freeform['recipe']['placements'] = [{
      'id' => 'F1', 'run_id' => 'A', 'level' => 'base',
      'position_mm' => 0, 'width_mm' => -600,
      'height_mm' => 880, 'depth_mm' => 619
    }]
    error = assert_raises(ArgumentError) do
      main.validate_config_file!(negative_freeform)
    end
    assert_match(/finite and positive/, error.message)

    long_freeform = Marshal.load(Marshal.dump(unsafe_freeform))
    long_freeform['recipe']['runs'][0]['clear_length_mm'] = 60_000
    long_freeform['request'] = {
      'run_length' => 60_000, 'shape' => 'straight', 'seed' => 0
    }
    assert main.validate_config_file!(long_freeform),
           'a buildable Free Design run was rejected only by portable-config persistence'
    long_freeform['request']['run_length'] = 60_001
    assert_raises(RuntimeError) { main.validate_config_file!(long_freeform) }

    unsafe_request = Marshal.load(Marshal.dump(base))
    unsafe_request['request'] = { 'run_length' => 1e308 }
    assert_raises(RuntimeError) { main.validate_config_file!(unsafe_request) }

    legacy_random = Marshal.load(Marshal.dump(base))
    legacy_random['request'] = {
      'run_length' => 3_000, 'shape' => 'straight', 'seed' => 7,
      'fridge_side' => 'random', 'sink_gap' => 'random',
      'oven_sink_gap' => 'random'
    }
    assert main.validate_config_file!(legacy_random)
    assert_equal 'one_cabinet', legacy_random['request']['oven_sink_gap'],
                 'config normalization must not reintroduce the removed unsafe gap'
  end

  def test_exact_selected_line_build_keeps_the_recipe_shown_in_the_configurator
    main = KitchenCrafter::Main
    line_data = {
      'display_label' => 'linear', 'tolerances' => {},
      'topology' => { 'label' => nil },
      'runs' => [{
        'id' => 'A', 'clear_length_mm' => 3200,
        'origin_mm' => [120, 240], 'direction' => [0, 1],
        'room_facing_normal' => [-1, 0],
        'room_facing_normal_status' => 'inferred'
      }]
    }
    visible = main.auto_recipe_from_payload(
      {
        'selected_line_data' => line_data, 'seed' => 9,
        'sink_gap' => 'adjacent', 'oven_sink_gap' => 'adjacent',
        'feng_shui' => false
      },
      'smooth', {}
    )
    visible['name'] = 'Exact visible selected-line draft'
    visible_ids = visible['modules'].map { |entry| entry['id'] }

    built = main.auto_recipe_from_payload(
      {
        'exact_recipe' => true, 'recipe' => visible,
        'selected_line_data' => line_data, 'seed' => 999
      },
      'smooth', {}, true
    )

    assert_equal 'Exact visible selected-line draft', built['name']
    assert_equal visible_ids, built['modules'].map { |entry| entry['id'] }
    assert_equal true, built['room_input']['room_side_confirmed']
    assert_equal 'picked_run_edges', built['room_input']['mode']

    assert_raises(ArgumentError) do
      main.auto_recipe_from_payload(
        { 'exact_recipe' => true, 'recipe' => visible },
        'smooth', {}, true
      )
    end
  end

  def test_auto_payload_rejects_malformed_mode_flags_instead_of_reinterpreting_them
    recipe = valid_config_recipe

    assert_raises(ArgumentError) do
      KitchenCrafter::Main.auto_recipe_from_payload(
        { 'scratch_mode' => 'false', 'recipe' => recipe }, 'smooth', {}
      )
    end
    assert_raises(ArgumentError) do
      KitchenCrafter::Main.auto_recipe_from_payload(
        { 'manual_runs' => 'false', 'recipe' => recipe }, 'smooth', {}
      )
    end
  end

  def test_auto_payload_rejects_non_object_payloads_before_field_access
    assert_raises(ArgumentError) do
      KitchenCrafter::Main.auto_recipe_from_payload([], 'smooth', {})
    end
    assert_raises(ArgumentError) do
      KitchenCrafter::Main.auto_recipe_from_payload('recipe', 'smooth', {})
    end
  end

  def test_config_reader_caps_the_read_at_the_import_limit
    main = KitchenCrafter::Main
    requested = []
    fake_file = Object.new
    fake_file.define_singleton_method(:read) do |length|
      requested << length
      'config'
    end

    File.stub(:open, lambda { |_path, _mode, &block| block.call(fake_file) }) do
      assert_equal 'config', main.read_config_file('/tmp/oversized.kcsconfig.json')
    end

    assert_equal [main::MAX_CONFIG_FILE_BYTES + 1], requested
  end

  def test_failed_atomic_preset_rename_keeps_previous_file
    main = KitchenCrafter::Main
    Dir.mktmpdir('kcs-presets') do |root|
      path = File.join(root, 'user_presets.json')
      original = [{ 'key' => 'user_1700000000_4001', 'category' => 'Base' }]
      File.open(path, 'wb') { |file| file.write(JSON.generate(original)) }
      with_user_presets_path(path) do
        assert_equal original, main.user_presets
        File.stub(:rename, lambda { |_from, _to| raise IOError, 'simulated rename failure' }) do
          refute main.write_user_presets(
            original + [{ 'key' => 'user_1700000000_4002' }]
          )
        end
        assert_equal original, JSON.parse(File.binread(path))
        assert_empty Dir.glob("#{path}.tmp-*")
      end
    end
  end

  private

  def valid_config_recipe
    KitchenCrafter::Main.auto_recipe_from_payload(
      {
        'run_length' => 3000, 'sink_gap' => 'adjacent',
        'oven_sink_gap' => 'adjacent', 'feng_shui' => false
      },
      'smooth', {}
    )
  end

  def with_user_thumbs_dir(path)
    main = KitchenCrafter::Main
    old_path = main.const_get(:USER_THUMBS_DIR)
    old_migrated = main.instance_variable_get(:@user_data_migrated)
    main.send(:remove_const, :USER_THUMBS_DIR)
    main.const_set(:USER_THUMBS_DIR, path.freeze)
    main.instance_variable_set(:@user_data_migrated, true)
    yield
  ensure
    main.send(:remove_const, :USER_THUMBS_DIR) if main.const_defined?(:USER_THUMBS_DIR, false)
    main.const_set(:USER_THUMBS_DIR, old_path)
    main.instance_variable_set(:@user_data_migrated, old_migrated)
  end

  def with_generated_thumbs_dir(path)
    main = KitchenCrafter::Main
    old_path = main.const_get(:GENERATED_THUMBS_DIR)
    main.send(:remove_const, :GENERATED_THUMBS_DIR)
    main.const_set(:GENERATED_THUMBS_DIR, path.freeze)
    yield
  ensure
    main.send(:remove_const, :GENERATED_THUMBS_DIR) if
      main.const_defined?(:GENERATED_THUMBS_DIR, false)
    main.const_set(:GENERATED_THUMBS_DIR, old_path)
  end

  def with_main_dialog_observer_state
    main = KitchenCrafter::Main
    names = [
      :@dialog, :@dialog_app_observer, :@dialog_app_observer_installed,
      :@sel_observer, :@observed_selection, :@last_sel_count,
      :@last_line_selection_key
    ]
    previous = {}
    names.each do |name|
      previous[name] = [
        main.instance_variable_defined?(name),
        main.instance_variable_get(name)
      ]
    end
    yield
  ensure
    names.each do |name|
      if previous[name][0]
        main.instance_variable_set(name, previous[name][1])
      elsif main.instance_variable_defined?(name)
        main.send(:remove_instance_variable, name)
      end
    end
  end

  def with_user_presets_path(path)
    main = KitchenCrafter::Main
    old_path = main.const_get(:USER_PRESETS_FILE)
    old_migrated = main.instance_variable_get(:@user_data_migrated)
    had_error_state = main.instance_variable_defined?(:@user_presets_load_error)
    old_error = main.instance_variable_get(:@user_presets_load_error)
    main.send(:remove_const, :USER_PRESETS_FILE)
    main.const_set(:USER_PRESETS_FILE, path.freeze)
    main.instance_variable_set(:@user_data_migrated, true)
    main.send(:remove_instance_variable, :@user_presets_load_error) if had_error_state
    yield
  ensure
    main.send(:remove_const, :USER_PRESETS_FILE) if main.const_defined?(:USER_PRESETS_FILE, false)
    main.const_set(:USER_PRESETS_FILE, old_path)
    main.instance_variable_set(:@user_data_migrated, old_migrated)
    if had_error_state
      main.instance_variable_set(:@user_presets_load_error, old_error)
    elsif main.instance_variable_defined?(:@user_presets_load_error)
      main.send(:remove_instance_variable, :@user_presets_load_error)
    end
  end

  def with_builder_stubs(stubs, &block)
    pair = stubs.first
    return block.call if pair.nil?

    remaining = stubs.dup
    remaining.delete(pair[0])
    Builder.stub(pair[0], pair[1]) do
      with_builder_stubs(remaining, &block)
    end
  end

  def values_for_finishing_part(part)
    [part[:family], part[:side], part[:mode], part[:x], part[:y], part[:z],
     part[:width], part[:depth], part[:height], part[:edge_band]]
  end

  def builder_source
    File.read(File.expand_path('../kitchen_crafter/builder.rb', __dir__),
              encoding: 'UTF-8').gsub(/\r\n?/, "\n")
  end

  public

  def test_custom_sets_save_update_and_preserve_a_corrupt_library
    Dir.mktmpdir('kc-set-library-') do |directory|
      KitchenCrafter::UserData.stub(:directory,directory) do
        main=KitchenCrafter::Main
        draft={'preset_id'=>'custom','custom'=>true,'name'=>'Studio set','shape'=>'straight',
               'style_id'=>'smooth','upper_design'=>'closed','corner'=>'blind','rotation'=>0,
               'rows'=>[[{'role'=>'storage','width_mm'=>600},{'role'=>'drawers','width_mm'=>600}]]}
        saved=main.save_kitchen_set(draft)
        assert_match KitchenCrafter::KitchenSets::CUSTOM_ID_PATTERN,saved['id']
        assert_equal [saved],main.custom_kitchen_sets
        updated=saved['draft'].merge('name'=>'Updated studio')
        main.save_kitchen_set(updated)
        assert_equal ['Updated studio'],main.custom_kitchen_sets.map{|item|item['name']}
        path=File.join(directory,'kitchen_sets.json')
        File.binwrite(path,'{corrupt')
        assert_raises(JSON::ParserError){main.save_kitchen_set(draft)}
        assert_equal '{corrupt',File.binread(path)
        assert_empty Dir.glob(File.join(directory,'.kcs-user-*'))
      end
    end
  end

  def test_drawn_set_places_one_managed_root_and_rolls_back_a_failed_build
    main=KitchenCrafter::Main
    operations=[];placed=[];selection=[]
    selection.define_singleton_method(:add){|instance|self << instance}
    entities=Object.new
    entities.define_singleton_method(:add_instance){|definition,transform|instance=Object.new;placed<<[definition,transform,instance];instance}
    model=Struct.new(:entities,:selection).new(entities,selection)
    model.define_singleton_method(:start_operation){|name,_disable|operations<<[:start,name]}
    model.define_singleton_method(:commit_operation){operations<<[:commit]}
    model.define_singleton_method(:abort_operation){operations<<[:abort]}
    plan=KitchenCrafter::SetDrawTool.plan(KitchenCrafter::KitchenSets.draft('linear_compact'),[10,20,300],[3510,20,300])
    definition=Object.new;fail_build=false;tags=[]
    Sketchup.stub(:active_model,model) do
      main.stub(:resolve_finish,:material) do
        main.stub(:apply_texture_controls,:material) do
          main.stub(:front_material_for,:material) do
            main.stub(:apply_configured_finish_slots,0) do
              main.stub(:build_auto_layout_definition,lambda{|*_args|fail_build ? nil : definition}) do
                Builder.stub(:tag_opencutlist_materials,lambda{|root|tags<<root}) do
                  result=main.place_drawn_kitchen_set(model,plan[:recipe],plan[:frame],'scandi','asis','',{})
                  assert_equal [result],selection
                  assert_equal [definition],tags
                  assert_equal [[:start,'Draw Kitchen Set'],[:commit]],operations
                  assert_in_delta 300*Builder::MM,placed[0][1].origin[2],0.001
                  fail_build=true
                  assert_raises(RuntimeError){main.place_drawn_kitchen_set(model,plan[:recipe],plan[:frame],'scandi','asis','',{})}
                  assert_equal [:abort],operations.last
                  assert_equal 1,placed.length
                end
              end
            end
          end
        end
      end
    end
  end

  private

  def with_construction(overrides)
    previous = Builder.instance_variable_get(:@construction_opts)
    Builder.instance_variable_set(:@construction_opts, Builder::CONSTRUCTION_DEFAULTS.merge(overrides))
    yield
  ensure
    Builder.instance_variable_set(:@construction_opts, previous)
  end
end

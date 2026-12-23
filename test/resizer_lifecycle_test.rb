require 'minitest/autorun'
require 'minitest/mock'

$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))

require 'kitchen_crafter/builder'
require 'kitchen_crafter/island_builder'
require 'kitchen_crafter/resizer'

# Load the real context-unwinding helper without constructing SketchUp UI.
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
  def self.messagebox(*_args)
    0
  end
end

class ResizerLifecycleTest < Minitest::Test
  Builder = KitchenCrafter::Builder
  Main = KitchenCrafter::Main
  Resizer = KitchenCrafter::Resizer

  # Local affine math keeps these tests independent of the much smaller shared
  # SketchUp stub and avoids changing Geom for other test files.
  class Transform
    attr_reader :origin, :xaxis, :yaxis, :zaxis

    def initialize(origin, xaxis = [1, 0, 0], yaxis = [0, 1, 0], zaxis = [0, 0, 1])
      @origin = Geom::Point3d.new(origin)
      @xaxis = Geom::Vector3d.new(*xaxis)
      @yaxis = Geom::Vector3d.new(*yaxis)
      @zaxis = Geom::Vector3d.new(*zaxis)
    end

    def vector(vector)
      [xaxis, yaxis, zaxis].map(&:to_a).transpose.map do |row|
        row.zip(vector.to_a).reduce(0.0) { |sum, pair| sum + pair[0] * pair[1] }
      end
    end

    def *(other)
      offset = vector(other.origin)
      self.class.new(
        origin.to_a.zip(offset).map { |left, right| left + right },
        vector(other.xaxis), vector(other.yaxis), vector(other.zaxis)
      )
    end
  end

  Definition = Struct.new(:entities, :instances)

  class Instance < Sketchup::ComponentInstance
    attr_accessor :definition, :transformation, :settings, :parent

    def initialize(settings, transformation, definition = nil)
      @settings = settings
      @transformation = transformation
      @definition = definition || Definition.new([], [self])
    end

    def valid?
      true
    end

    def get_attribute(_dictionary, key, fallback = nil)
      settings.fetch(key, fallback)
    end

    def transform!(translation)
      shift = translation.origin
      shift = shift.to_a if shift.respond_to?(:to_a)
      @transformation = Transform.new(
        transformation.origin.to_a.zip(shift).map { |left, right| left + right },
        transformation.xaxis.to_a, transformation.yaxis.to_a,
        transformation.zaxis.to_a
      )
    end
  end

  class Selection
    attr_reader :entities

    def initialize
      @entities = []
    end

    def clear
      @entities.clear
    end

    def add(entity)
      @entities << entity
    end
  end

  class Model
    attr_reader :events, :selection
    attr_accessor :path, :edit_transform

    def initialize(path = [])
      @path = path
      @events = []
      @selection = Selection.new
    end

    def active_path
      path.empty? ? nil : path
    end

    def close_active
      events << :close
      path.pop
    end

    def start_operation(*_args)
      raise 'definition still open at operation start' if active_path

      events << :start
    end

    def commit_operation
      events << :commit
    end

    def abort_operation
      events << :abort
    end
  end

  def bay_stamp
    {
      'category' => 'Base', 'front' => 'door',
      'island_role' => 'module', 'island_module_id' => 'M1',
      'width' => 600, 'height' => 720, 'depth' => 580
    }
  end

  def island_stamp
    {
      'category' => 'Island', 'style' => 'smooth',
      'width' => 2400, 'height' => 900, 'depth' => 900,
      'island_recipe_version' => KitchenCrafter::IslandBuilder::RECIPE_VERSION,
      'island_recipe' => JSON.generate(KitchenCrafter::IslandBuilder.default_recipe)
    }
  end

  def line_cabinet_stamp
    {
      'category' => 'Base', 'front' => 'drawers', 'style' => 'smooth',
      'width' => 600, 'height' => 880, 'depth' => 619,
      'auto_layout_role' => 'module', 'layout_module_id' => 'A6'
    }
  end

  def with_settings(model)
    Sketchup.stub(:active_model, model) do
      read_settings = lambda do |entity|
        instance = entity.is_a?(Definition) ? entity.instances.first : entity
        instance.settings
      end
      Builder.stub(:settings_of, read_settings) { yield }
    end
  end

  def test_closed_island_bay_transform_includes_translated_rotated_root
    model = Model.new
    root = Instance.new(island_stamp, Transform.new([1000, 2000, 0], [0, 1, 0], [-1, 0, 0]))
    bay = Instance.new(bay_stamp, Transform.new([100, 0, 80]))
    tool = Resizer::StretchTool.new

    with_settings(model) do
      tool.send(:attach, bay, root)
      world = tool.send(:inst_transform)

      assert_equal [1000.0, 2100.0, 80.0], world.origin.to_a
      assert_equal [0.0, 1.0, 0.0], world.xaxis.to_a
    end
  end

  def test_open_island_uses_the_edit_transform_without_applying_root_twice
    root = Instance.new(island_stamp, Transform.new([1000, 2000, 0]))
    bay = Instance.new(bay_stamp, Transform.new([100, 0, 80]))
    model = Model.new([root])
    model.edit_transform = Transform.new([3000, 4000, 0], [0, 1, 0], [-1, 0, 0])
    tool = Resizer::StretchTool.new

    with_settings(model) do
      tool.send(:attach, bay, root)
      world = tool.send(:inst_transform)

      assert_equal [3000.0, 4100.0, 80.0], world.origin.to_a
      assert_equal [0.0, 1.0, 0.0], world.xaxis.to_a
    end
  end

  def test_reattach_preserves_the_selected_copy_after_its_edit_path_closes
    definition = Definition.new([], [])
    first = Instance.new(island_stamp, Transform.new([0, 0, 0]), definition)
    selected = Instance.new(island_stamp, Transform.new([5000, 0, 0]), definition)
    definition.instances = [first, selected]
    replacement = Instance.new(bay_stamp, Transform.new([600, 0, 80]))
    definition.entities = [replacement]
    model = Model.new
    tool = Resizer::StretchTool.new

    with_settings(model) do
      tool.stub(:island_root_for, first) do
        tool.send(:reattach_island_module, selected, 'M1')
        assert_same selected, tool.instance_variable_get(:@island_root)
        assert_equal [5600.0, 0.0, 80.0], tool.send(:inst_transform).origin.to_a
        assert_equal [replacement], model.selection.entities
      end
    end
  end

  def test_scalar_resize_closes_the_edit_context_before_definition_mutation
    stamp = {
      'category' => 'Base', 'front' => 'door', 'style' => 'smooth',
      'width' => 600, 'height' => 880, 'depth' => 600
    }
    cabinet = Instance.new(stamp, Transform.new([1000, 2000, 0]))
    model = Model.new([cabinet])
    tool = Resizer::StretchTool.new

    with_settings(model) do
      tool.send(:attach, cabinet)
      Main.stub(:capture_plugin_definition_cleanup_scope, []) do
        Builder.stub(:release_shared_part, lambda { |instance|
          assert_nil model.active_path
          model.events << :release
          instance
        }) do
          Main.stub(:rebuild_with_finishes, lambda { |_model, _definition, spec, *_rest|
            assert_nil model.active_path
            model.events << :rebuild
            cabinet.settings = stamp.merge('width' => spec[:width])
          }) do
            Main.stub(:purge_plugin_orphans, ->(*_args) { model.events << :purge }) do
              tool.send(:apply_resize, 0, 700, false)
            end
          end
        end
      end
    end

    assert_equal [:close, :start, :release, :rebuild, :purge, :commit], model.events
    assert_equal 700, cabinet.settings['width']
  end

  def test_a_line_cabinet_outside_its_generated_root_resizes_in_place
    model = Model.new
    cabinet = Instance.new(line_cabinet_stamp, Transform.new([100, 20, 0]))
    cabinet.parent = model
    tool = Resizer::StretchTool.new

    with_settings(model) do
      tool.send(:attach, cabinet)
      resize_line_cabinet(tool, model, cabinet, 664)
    end

    assert_equal [:start, :release, :rebuild, :commit], model.events
    assert_equal 664, cabinet.settings['width']
    assert_in_delta 100.0 - 64 * Builder::MM, cabinet.transformation.origin.x
  end

  def test_a_detached_line_cabinet_keeps_its_grips_and_anchor_in_a_rotated_group
    frame = Transform.new([100, 20, 0], [0, 1, 0], [-1, 0, 0])
    container = Instance.new({}, frame)
    local = Transform.new([5, 10, 0])
    cabinet = Instance.new(line_cabinet_stamp, frame * local)
    cabinet.parent = container.definition
    container.definition.entities << cabinet
    model = Model.new([container])
    tool = Resizer::StretchTool.new
    before = cabinet.transformation
    close = model.method(:close_active)

    with_settings(model) do
      tool.send(:attach, cabinet)
      assert_same before, tool.send(:inst_transform)
      model.stub(:close_active, lambda {
        close.call
        cabinet.transformation = local
      }) do
        resize_line_cabinet(tool, model, cabinet, 664)
      end
      world = tool.send(:inst_transform)
      assert_in_delta before.origin.x, world.origin.x
      assert_in_delta before.origin.y + 600 * Builder::MM, world.origin.y + 664 * Builder::MM
      assert_equal [:close, :start, :release, :rebuild, :commit], model.events
    end
  end

  def test_an_attached_line_cabinet_still_dispatches_to_the_generated_recipe
    root = Instance.new({ 'auto_layout_role' => 'root' }, Transform.new([0, 0, 0]))
    cabinet = Instance.new(line_cabinet_stamp, Transform.new([0, 0, 0]))
    cabinet.parent = root.definition
    model = Model.new
    tool = Resizer::StretchTool.new
    calls = []

    with_settings(model) do
      tool.send(:attach, cabinet)
      Main.stub(:open_managed_module_editor, ->(*args) { calls << args }) do
        tool.send(:apply_resize, 0, 664, false)
      end
    end

    assert_equal [[root, 'A6', 'resize:width:64']], calls
    assert_empty model.events
  end

  def test_a_freeform_root_prevents_the_standalone_resize_fallback
    root = Instance.new({ 'freeform_scene_role' => 'root' }, Transform.new([0, 0, 0]))
    cabinet = Instance.new(line_cabinet_stamp, Transform.new([0, 0, 0]))
    cabinet.parent = root.definition
    model = Model.new([root])
    tool = Resizer::StretchTool.new
    messages = []

    with_settings(model) do
      tool.send(:attach, cabinet)
      UI.stub(:messagebox, ->(message) { messages << message }) do
        tool.send(:apply_resize, 0, 664, false)
      end
    end

    assert_equal 1, messages.length
    assert_empty model.events
  end

  def resize_line_cabinet(tool, model, cabinet, width)
    Main.stub(:capture_plugin_definition_cleanup_scope, []) do
      Builder.stub(:release_shared_part, lambda { |entity|
        model.events << :release
        entity
      }) do
        Main.stub(:rebuild_with_finishes, lambda { |_model, _definition, spec, *_rest|
          model.events << :rebuild
          cabinet.settings = cabinet.settings.merge('width' => spec[:width])
        }) do
          Main.stub(:purge_plugin_orphans, nil) do
            tool.send(:apply_resize, 0, width, true)
          end
        end
      end
    end
  end

  def test_island_min_face_resize_keeps_owning_copy_and_opposite_face_after_close
    definition = Definition.new([], [])
    first = Instance.new(island_stamp, Transform.new([0, 0, 0]), definition)
    selected = Instance.new(island_stamp, Transform.new([1000, 2000, 0], [0, 1, 0], [-1, 0, 0]), definition)
    definition.instances = [first, selected]
    bay = Instance.new(bay_stamp, Transform.new([0, 0, 80]))
    definition.entities = [bay]
    model = Model.new([selected])
    model.edit_transform = selected.transformation
    replacement = Instance.new(bay_stamp.merge('width' => 700), bay.transformation)
    tool = Resizer::StretchTool.new

    with_settings(model) do
      tool.send(:attach, bay, selected)
      # Once closed, a shared-definition lookup would find the first copy.
      tool.stub(:island_root_for, first) do
        Main.stub(:capture_plugin_definition_cleanup_scope, []) do
          Builder.stub(:release_shared_part, lambda { |instance|
            assert_nil model.active_path
            assert_same selected, instance
            model.events << :release
            instance
          }) do
            Main.stub(:island_finish_context, [{}, nil, 'asis', '']) do
              Main.stub(:rebuild_island_instance, lambda { |_model, instance, recipe, *_rest|
                assert_nil model.active_path
                assert_same selected, instance
                assert_equal 700, recipe['modules'].first['width']
                model.events << :rebuild
                definition.entities = [replacement]
                instance
              }) do
                Main.stub(:purge_plugin_orphans, ->(*_args) { model.events << :purge }) do
                  tool.send(:apply_island_module_resize, 0, 700, true)
                end
              end
            end
          end
        end
      end
      assert_same selected, tool.instance_variable_get(:@island_root)
    end

    assert_equal [:close, :start, :release, :rebuild, :purge, :commit], model.events
    assert_in_delta 1000.0, selected.transformation.origin.x, 0.00001
    assert_in_delta 2000.0 - 100 * Builder::MM, selected.transformation.origin.y, 0.00001
    assert_equal [0.0, 0.0, 0.0], first.transformation.origin.to_a
  end
end

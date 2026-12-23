require 'minitest/autorun'
require 'minitest/mock'
$LOAD_PATH.unshift(File.expand_path('support', __dir__))
$LOAD_PATH.unshift(File.expand_path('..', __dir__))
require 'kitchen_crafter/builder'
%w[layout_contract layout_recipe layout_openings planning_request layout_upper_planner layout_l_planner layout_migration layout_planner kitchen_sets worktop_planner layout_builder draw_tool set_draw_tool].each do |name|
  require "kitchen_crafter/#{name}"
end

class SetDrawToolTest < Minitest::Test
  Tool = KitchenCrafter::SetDrawTool
  Sets = KitchenCrafter::KitchenSets

  def test_two_picks_fit_the_set_and_place_its_back_on_the_drawn_wall_without_scaling
    start=[100,200,300];ending=[100,3700,300]
    plan=Tool.plan(Sets.draft('linear_compact'),start,ending)
    assert_in_delta 3500,plan[:recipe]['runs'][0]['clear_length_mm'],0.001
    frame=plan[:frame]
    assert_equal start,Tool.world_point(frame,0,619,0)
    assert_equal ending,Tool.world_point(frame,3500,619,0)
    assert_equal [0.0,1.0],frame['x_axis']
    assert_in_delta 1,frame['x_axis'][0]*frame['y_axis'][1]-frame['x_axis'][1]*frame['y_axis'][0],1e-9
    assert plan[:draft]['rows'][0].select{|row|Sets::FIXED_WIDTH_ROLES.include?(row['role'])}.all?{|row|row['width_mm']==600}
    assert_equal 0,plan[:draft]['rotation']
    points=Tool.outline(plan)
    assert_operator points.length,:>,100
    assert_in_delta 300,points.map{|p|p[2]}.min,0.001
    assert_in_delta 2580,points.map{|p|p[2]}.max,0.001
  end

  def test_flipping_a_straight_set_reverses_travel_with_a_proper_rotation
    start=[10,20,0];ending=[3510,20,0]
    plan=Tool.plan(Sets.draft('linear_compact'),start,ending,nil,true)
    assert_equal ending,Tool.world_point(plan[:frame],0,619,0)
    assert_equal start,Tool.world_point(plan[:frame],3500,619,0)
    x,y=plan[:frame].values_at('x_axis','y_axis')
    assert_in_delta 1,x[0]*y[1]-x[1]*y[0],1e-9
  end

  def test_l_sets_use_three_points_with_native_corner_takeoffs_and_a_perpendicular_return
    plan=Tool.plan(Sets.draft('l_standard'),[10,20,0],[3310,20,0],[400,-2280,0])
    assert_equal [3300.0,2300.0],plan[:recipe]['runs'].map{|run|run['clear_length_mm']}
    assert_equal [10.0,20.0,0.0],Tool.world_point(plan[:frame],0,619,0)
    assert_equal [10.0,-2280.0,0.0],Tool.world_point(plan[:frame],0,619-2300,0)
    assert_equal [1270.0,875.0],plan[:recipe]['modules'].select{|m|m['kind']=='blind_corner'}.map{|m|m['width_mm']}
    assert_raises(ArgumentError){Tool.plan(Sets.draft('l_standard'),[0,0,0],[3300,0,0],[0,2000,0])}
    assert_raises(ArgumentError){Tool.plan(Sets.draft('linear_compact'),[0,0,0],[1000,0,0])}
  end

  def test_outline_upper_origins_match_the_real_builder_across_tall_reservations_and_corners
    lb=KitchenCrafter::LayoutBuilder
    custom={'preset_id'=>'custom','custom'=>true,'name'=>'Middle tower','shape'=>'straight',
            'style_id'=>'scandi','upper_design'=>'closed','corner'=>'blind','rotation'=>0,
            'rows'=>[[{'role'=>'storage','width_mm'=>600},{'role'=>'pantry','width_mm'=>600},
                      {'role'=>'cooktop','width_mm'=>600},{'role'=>'storage','width_mm'=>600}]]}
    (Sets.catalog.map{|item|item['draft']}+[custom]).each do |draft|
      recipe=Sets.recipe(draft)
      entries=recipe['modules'].each_with_object({}){|entry,index|index[entry['id']]=entry}
      frame={'origin_mm'=>[0,0,0],'x_axis'=>[1,0],'y_axis'=>[0,1]}
      lines=Tool.outline(:recipe=>recipe,:frame=>frame)
      offset=0
      recipe['runs'].each do |run|
        offset+=run['levels']['base']['module_ids_start_to_end'].length*24
        expected={}
        capture=lambda do |_root,_child,entry,cursor,elevation,owner,*_extra|
          expected[entry['id']]=lb.run_transform(owner,cursor,elevation,lb.depth_offset_mm(entry,owner)).origin.to_a.map{|v|v/KitchenCrafter::Builder::MM}
        end
        lb.stub(:build_leaf,Object.new) do
          lb.stub(:place,capture) do
            lb.stub(:place_wall_blind_corner_unit,capture) do
              lb.populate_wall(nil,nil,recipe,run,entries,recipe['build_settings']['resolved_dimensions'],'scandi',nil,[])
            end
          end
        end
        run['levels']['wall']['module_ids_start_to_end'].each do |id|
          expected.fetch(id).each_with_index do |coordinate,axis|
            assert_in_delta coordinate,lines[offset][axis],0.001,"#{draft['preset_id']} #{id} axis #{axis}"
          end
          offset+=24
        end
      end
      assert_equal lines.length,offset
    end
  end

  class View
    def invalidate; true; end
  end
  class Owner
    attr_reader :changes,:active_view
    def initialize;@changes=[];@active_view=View.new;end
    def select_tool(tool);@changes<<tool;end
  end

  def test_tool_handoff_preserves_the_preview_and_explicit_stop_notifies_once
    model=Owner.new;notifications=[]
    tool=Tool::Tool.new(model,Sets.draft('linear_compact'),nil,lambda{|*_args|flunk 'hover cannot build'},lambda{|draft|notifications<<draft})
    tool.instance_variable_set(:@lines,[Geom::Point3d.new(1,2,3)])
    tool.deactivate(model.active_view)
    assert tool.active?
    assert_equal 1,tool.instance_variable_get(:@lines).length
    tool.finish(nil);tool.finish(nil)
    refute tool.active?
    assert_equal [nil],notifications
    assert_empty model.changes, 'Stopping the owned overlay must not cancel another active tool'
  end

  def test_accept_draws_in_picked_direction_and_returns_editor_rotation
    model = Owner.new
    draft = Sets.draft('linear_compact').merge('rotation' => 180)
    commit = []
    returned = []
    tool = Tool::Tool.new(model, draft, nil, lambda { |*args| commit << args }, lambda { |value| returned << value })
    point = [0, 3500, 0]
    plan = Tool.plan(draft, [0, 0, 0], point)
    tool.instance_variable_set(:@plan, plan)
    accept = lambda { tool.stub(:refresh, nil) { tool.accept(point) } }
    if Sketchup.respond_to?(:active_model)
      Sketchup.stub(:active_model, model) { accept.call }
    else
      accept.call
    end
    assert_equal 0, commit.fetch(0).first.fetch('rotation')
    assert_equal 180, returned.fetch(0).fetch('rotation')
  end

  def test_finishing_the_active_pencil_releases_it_and_an_inactive_suspended_pencil_cannot_resume
    model=Owner.new
    tool=Tool::Tool.new(model,Sets.draft('linear_compact'),nil,lambda{|*_args|},lambda{|_draft|})
    tool.instance_variable_set(:@input_active,true)
    if Sketchup.respond_to?(:active_model)
      Sketchup.stub(:active_model,model){tool.finish(nil)}
    else
      tool.finish(nil)
    end
    assert_equal [nil],model.changes
    tool.resume(model.active_view)
    assert_equal [nil,nil],model.changes
    refute tool.active?
  end
end

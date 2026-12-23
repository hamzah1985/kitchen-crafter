# Disposable native review and screenshots of the twelve complete catalog sets.
# Run through the SketchUp Ruby runner in a new, unsaved, completely empty model.
require 'json'
require 'fileutils'

module KCSKitchenSetsScreenshots
  extend self
  ROOT = File.expand_path('..', File.dirname(__FILE__)).freeze
  OUTPUT = File.join(ROOT, 'outputs', 'kitchen-sets-redesigned').freeze

  def run
    model = Sketchup.active_model
    raise 'Use an unsaved, completely empty disposable model.' unless model &&
      model.path.to_s.empty? && model.entities.to_a.empty?
    FileUtils.mkdir_p(OUTPUT)
    full_gate = nil
    begin
      load File.join(ROOT, 'scripts', 'mcp_ocl_acceptance.rb')
      full_gate = $kcs_ocl_acceptance_result
    rescue LoadError => error
      full_gate = { 'pass' => false, 'stage' => 'OpenCutList dependency', 'failures' => [error.message] }
    end
    model.start_operation('Review Kitchen Sets And Capture Screenshots', true)
    begin
      native = { 'pass' => false, 'failures' => [], 'summary' => {
        'kitchen_set_recipes' => 0, 'kitchen_set_panel_leaves' => 0,
        'kitchen_set_hardware_leaves' => 0 } }
      configure_view(model)
      images = []
      KitchenCrafter::KitchenSets.catalog.each_with_index do |item, index|
        File.write(File.join(OUTPUT, 'progress.json'), JSON.generate('building' => item['name'], 'completed' => images.length))
        recipe = KitchenCrafter::KitchenSets.recipe(item['draft'])
        palette = %w[#E8E5DE #B6B5A8 #6D8074 #DAD4C7 #B89C79 #A7AFB0 #E5DFD0 #B7B9AD #565C5B #CDC6B9 #8B9C98 #7C8178]
        front = KitchenCrafter::Builder.sheet_material(model, 'Kitchen Set Front ' + item['id'], palette[index])
        root = KitchenCrafter::LayoutBuilder.build(model, recipe, front: front)
        raise "Could not build #{item['name']} for review." unless root
        KCSOpenCutListAcceptance.inspect_kitchen_set_leaves(root.entities, nil, native['summary'])
        alignment = KCSOpenCutListAcceptance.inspect_kitchen_set_alignment(root, recipe)
        native['summary']['kitchen_set_recipes'] += 1
        instance = model.entities.add_instance(root, Geom::Transformation.new)
        bounds = instance.bounds
        mm = KitchenCrafter::Builder::MM
        height = (bounds.max.z - bounds.min.z).to_f / mm
        raise "#{item['name']} is missing its full-height upper assembly (#{height} mm)." unless (height - 2280.0).abs < 0.1
        set_camera(model.active_view, bounds)
        filename = format('%02d_%s.png', index + 1, item['id'])
        path = File.join(OUTPUT, filename)
        model.active_view.invalidate
        model.active_view.refresh
        success = model.active_view.write_image(filename: path, width: 1600, height: 1100,
                                                antialias: true, transparent: false)
        raise "Could not capture #{item['name']}." unless success && File.size(path) > 1000
        images << { 'id' => item['id'], 'name' => item['name'], 'file' => filename,
                    'design' => item['description'], 'style_id' => recipe['build_settings']['style_id'],
                    'wall_lengths_mm' => recipe['runs'].map { |run| run['clear_length_mm'] },
                    'height_mm' => height, 'upper_alignment' => alignment,
                    'notes' => recipe['provenance']['kitchen_set_planning_notes'] }
        instance.erase!
      end
      native['pass'] = true
      result = { 'pass' => true, 'screenshots' => images, 'native' => native,
                 'full_opencutlist_gate' => full_gate, 'sketchup_version' => Sketchup.version }
    ensure
      model.abort_operation
    end
    result['empty_after'] = model.entities.to_a.empty?
    File.write(File.join(OUTPUT, 'review.json'), JSON.pretty_generate(result))
    File.write(File.join(OUTPUT, 'progress.json'), JSON.generate('status' => 'complete', 'completed' => result['screenshots'].length))
    result
  end

  def configure_view(model)
    options = model.rendering_options
    {
      'BackgroundColor' => Sketchup::Color.new(242, 242, 237),
      'DisplaySketchAxes' => false, 'DrawGround' => false, 'DrawHorizon' => false,
      'DrawSilhouettes' => false, 'EdgeDisplayMode' => 0, 'DrawDepthCue' => false,
      'DrawLineEnds' => false, 'JitterEdges' => false,
      'AmbientOcclusion' => true, 'AmbientOcclusionDistance' => 150.0,
      'AmbientOcclusionIntensity' => 0.3
    }.each do |key, value|
      begin
        options[key] = value
      rescue StandardError => error
        puts "[Kitchen Sets Review] Rendering option #{key}: #{error.message}"
      end
    end
    model.shadow_info['DisplayShadows'] = false
  end

  def set_camera(view, bounds)
    mm = KitchenCrafter::Builder::MM
    center = bounds.center
    span = (bounds.max.x - bounds.min.x).to_f + (bounds.max.y - bounds.min.y).to_f
    eye = Geom::Point3d.new(center.x + span * 0.6, center.y - span * 1.1, center.z + span * 0.75)
    camera = Sketchup::Camera.new(eye, center, Geom::Vector3d.new(0, 0, 1), false)
    camera.height = [3200.0 * mm, span * 0.72].max
    view.camera = camera
  end
end

$kcs_kitchen_sets_screenshot_result = KCSKitchenSetsScreenshots.run
JSON.generate($kcs_kitchen_sets_screenshot_result)

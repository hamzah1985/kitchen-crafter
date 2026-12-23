# frozen_string_literal: true

require 'json'
require 'digest'

# Disposable live acceptance test for Kitchen Crafter + OpenCutList.
# UI default/draft separation is covered by test/settings_redesign_test.js;
# this harness receives resolved hide_interior/show_appliance_models options.
# Appearance/Interiors/Advanced dimensions retain the same geometry option keys.
#
# Intended to be executed through SketchUp's MCP Ruby runner. It deliberately
# refuses to touch a saved or non-empty model, builds two equivalent ordinary
# cabinets, two differently sized quartz-double sink cabinets, two fixed
# generic freestanding refrigerators, two fixed 460 L top-freezer refrigerators,
# two fixed freestanding dual-fuel cookers, two
# fixed 600 mm freestanding front-load washing machines, two fixed 598 mm
# exterior wall hoods, two standalone 595 mm built-in 44 L combi
# microwaves plus the same product hosted in an oven cabinet, two fixed
# 595 mm built-in bar fridges in 600 mm base bays, two full-height pull-out
# pantry hosts, two
# of each integrated waste-sorting
# family, shallow/medium/deep generic drawer banks, two of each fixed gas-hob
# family, one default four-module island with three pendant lamps, and one picked
# G layout with peninsula panels. A left-access shelf and right-access pull-out
# copy of the neutral 1275 mm drawer-over-door blind corner enter the primary
# cut-list snapshot. Before creating geometry it also validates the four main-fridge
# planner choices (including the 1,200 mm pair as two 600 mm hosts) and the
# preferred 3600 x 2400 mm L recommendation as pure recipes: segmented wall wings, bounded upper
# widths, separated work centres, all three base-storage front choices, the two
# declared landing minima, and the exact
# versioned 875 x 475 mm wall blind-corner control contract. The same plan-only
# check exercises the compact 3000 x 2400 mm L case and requires a real
# base-storage cabinet between its same-run sink and cooking module. It also
# checks the opt-in auto tall-cabinet threshold, explicit include/omit
# policies, and the three tall-type preferences before any geometry. After both
# cut-list workers have completed, an unplaced two-hand geometry probe verifies the
# dedicated 800 x 370 mm frame plus both 300/498 and 400/398 mm door/cover
# variants and their shared 85 mm return manufacturing parts without changing
# established BOM quantities. A second
# plan-only probe checks the Configurator's legacy-v1 right-handed migration,
# fixed-product counts, minimum drawer-front geometry, dismissed-region
# canonicalization, and persisted Free Design safety/request boundaries. Those records are never
# built and cannot change any OpenCutList quantity. A temporary
# unplaced probe also verifies local-origin countertop, handed leaf, and handle
# definition reuse, the explicit KCS definition-ownership marker, and rejection
# of a similarly named foreign Dynamic Component before being removed. The
# harness asks the real OpenCutList
# worker to generate its rows, then aborts the SketchUp operation so the
# temporary geometry and materials are removed. The two
# ordinary cabinets also carry matching end
# panels, cover panels, and rear upstands so those optional manufacturing
# families are exercised by the live worker rather than only by source tests.
# A second unplaced probe builds the standalone Open Shelf, Filler Panel,
# Plinth Panel, and base-run Plinth Front products. The flat Open Shelf must
# carry type-4 Edge material on its exposed narrow front; the three face-on
# boards (thin along Y) must NOT, because their -Y plane is the visible
# finished face. It also confirms that the
# generated filler container uses the same resolved front finish passed to the
# cabinet builder.
module KCSOpenCutListAcceptance
  extend self

  ROOT = File.expand_path('..', File.dirname(__FILE__)).freeze
  BUILDER_PATH = File.join(
    ROOT, 'kitchen_crafter', 'builder.rb'
  ).freeze
  ISLAND_BUILDER_PATH = File.join(
    ROOT, 'kitchen_crafter', 'island_builder.rb'
  ).freeze
  EXPORTER_PATH = File.join(
    ROOT, 'kitchen_crafter', 'exporter.rb'
  ).freeze
  AUTO_LAYOUT_FILES = %w[
    layout_contract layout_openings planning_request layout_recipe
    layout_upper_planner layout_l_planner layout_migration layout_validator layout_planner
    worktop_planner layout_builder kitchen_sets
  ].map { |name| File.join(ROOT, 'kitchen_crafter', "#{name}.rb") }.freeze
  FREEFORM_FILES = %w[freeform_scene freeform_builder].map do |name|
    File.join(ROOT, 'kitchen_crafter', "#{name}.rb")
  end.freeze

  STANDALONE_RUN_FILES = %w[draw_tool set_draw_tool continuous_worktop resizer smart_cutouts].map do |name|
    File.join(ROOT, 'kitchen_crafter', "#{name}.rb")
  end.freeze

  SHEET_GOOD = 2
  HARDWARE = 5
  HARDWARE_MATERIAL_COLLISION_PROBES = {
    'apron_sink' => [
      'Kitchen Crafter Hardware - Glazed Ceramic Apron Sink', '#f7f7f3',
      'glazed_ceramic_apron_sink'
    ],
    'belfast_sink' => [
      'Kitchen Crafter Hardware - Belfast Ceramic Sink', '#f4f2ec',
      'sink_accessory_belfast'
    ],
    'quartz_white_sink' => [
      'Kitchen Crafter Hardware - Quartz White Sink', '#f2f1ec',
      'sink_accessory_quartz_white'
    ],
    'composite_sink' => [
      'Kitchen Crafter Hardware - Composite Sink', '#3b3d3f',
      'sink_accessory_composite'
    ],
    'stainless_sink' => [
      'Kitchen Crafter Hardware - Stainless Sink', '#b8bcc0',
      'sink_accessory_stainless'
    ],
    'island_lamp' => [
      'Kitchen Crafter Hardware - Woven Rattan Pendant Lamp', '#c48a4a',
      'island_woven_pendant_lamp'
    ],
    'carousel' => [
      'Carousel Hardware', '#b8bdc1', 'corner_cabinet_carousel'
    ],
    'blind_corner' => [
      'Corner Mechanism Steel', '#a8adb2',
      'blind_corner_pullout_mechanism'
    ],
    'blind_corner_suspension' => [
      'Kitchen Crafter Hardware - Blind Corner Suspension Rail', '#b7bcc2',
      'blind_corner_suspension_rail'
    ],
    'wire_basket' => [
      'Wire Basket Steel', '#b8bdc1', 'wire_basket'
    ],
    'built_in_appliance' => [
      'Built-in Appliance Hardware', '#777d81', 'built_in_appliance'
    ]
  }.freeze
  ISLAND_LAMP_BOM_FAMILY = 'Woven Rattan Pendant Lamp'.freeze
  ISLAND_LAMP_BOM_MATERIAL =
    'Kitchen Crafter Hardware - Woven Rattan Pendant Lamp'.freeze
  ISLAND_LAMP_MATERIAL_OWNER = 'island_woven_pendant_lamp'.freeze
  ISLAND_LAMP_INTERNAL_NAMES = [
    'Woven Rattan Shade',
    'Clockwise Rattan Weave',
    'Counter-clockwise Rattan Weave',
    'Open Bottom Rim',
    'Woven Top Collar',
    'Black Suspension Cord',
    'Ceiling Canopy',
    'Lamp Socket',
    'Warm Bulb'
  ].freeze
  FINISHING_BOM_MATERIALS = {
    'End Panel' => 'KCS MCP Front',
    'Cover Panel' => 'KCS MCP Front',
    'Upstand' => 'Countertop Marble'
  }.freeze
  QUARTZ_BOM_FAMILIES = [
    'Sink', 'Faucet', 'Double Bowl Plumbing'
  ].freeze
  QUARTZ_BOM_MATERIALS = {
    'Sink' => 'Sink Matte White Quartz Acrylic Composite',
    'Faucet' => 'Faucet Brushed Stainless',
    'Double Bowl Plumbing' => 'Double Bowl Waste Plumbing'
  }.freeze
  QUARTZ_WORKTOP_NAME_TOKENS = [
    '800x620x20',
    '1000x660x20'
  ].freeze
  QUARTZ_INTERNAL_NAMES = [
    'Quartz Double Bowl',
    'Moulded Double Bowl Body',
    'Bowl',
    'Drain',
    'Strainer Basket',
    'Strainer Openings',
    'Strainer Screw',
    'Overflow',
    'Overflow Slot',
    'Mounting Clips',
    'Double Bowl Waste',
    'Waste Trap',
    'Deck Gasket',
    'Mixer Body',
    'Swivel Shadow Line',
    'Swivel Collar',
    'Swivel Gooseneck Spout',
    'Aerator Sleeve',
    'Aerator Collar',
    'Aerator Mesh',
    'Mixer Cartridge Housing',
    'Mixer End Cap',
    'Hot Index',
    'Cold Index',
    'Lever Boss',
    'Mixer Lever',
    'Lever Tip'
  ].freeze
  FRIDGE_BOM_FAMILY =
    'Freestanding Refrigerator'.freeze
  FRIDGE_BOM_MATERIAL =
    'Kitchen Crafter Hardware - Freestanding Refrigerator Silver'.freeze
  BOTTOM_FREEZER_BOM_FAMILY = '330 L Grey Glass Bottom-Freezer Refrigerator'.freeze
  BOTTOM_FREEZER_BOM_MATERIAL = 'Kitchen Crafter Hardware - 330 L Grey Glass Bottom-Freezer Refrigerator'.freeze
  BOTTOM_FREEZER_INTERNAL_NAMES = [
    'Graphite Cabinet Skin and Hinge Caps', 'Right Hinge Covers',
    'Lower Freezer Door', 'Upper Refrigerator Door',
    'Graduated Grey Safety Glass', 'Grey Freezer Safety Glass',
    'Magnetic Gasket Perimeter', 'Refrigerator Underside Pocket Pull',
    'Freezer Top Pocket Pull', 'Fine Polished Handle Lip',
    'Flush Touch Controls and Status Indicators', 'Subtle Status Lamps',
    'Neutral Door Badge', 'Levelling Feet and Rear Service Recess',
    'Folded Rear Cover and Vent Slots'
  ].freeze
  TOP_FREEZER_BOM_FAMILY =
    '460 L Top-Freezer Refrigerator'.freeze
  TOP_FREEZER_BOM_MATERIAL =
    'Kitchen Crafter Hardware - 460 L Matte Black Top-Freezer Refrigerator'.freeze
  INTEGRATED_FRIDGE_GRILLE_BOM_FAMILY =
    'Integrated Fridge Plinth Ventilation Grille'.freeze
  INTEGRATED_FRIDGE_GRILLE_BOM_MATERIAL =
    'Kitchen Crafter Hardware - Integrated Fridge Plinth Ventilation Grille'.freeze
  COOKER_BOM_FAMILY =
    'Freestanding Dual-Fuel Cooker'.freeze
  COOKER_BOM_MATERIAL =
    'Kitchen Crafter Hardware - 600 mm Freestanding Dual-Fuel Cooker Graphite'.freeze
  WASHING_MACHINE_BOM_FAMILY =
    'Generic 600 mm Front-Load Washer'.freeze
  WASHING_MACHINE_BOM_MATERIAL =
    'Kitchen Crafter Hardware - Generic 600 mm Front-Load Washer White'.freeze
  WALL_MOUNTED_HOOD_BOM_FAMILY =
    '598 mm Stainless Wall-Mounted Extractor Hood'.freeze
  WALL_MOUNTED_HOOD_BOM_MATERIAL =
    'Kitchen Crafter Hardware - 598 mm Stainless Wall-Mounted Extractor Hood'.freeze
  INTEGRATED_HOOD_BOM_FAMILY =
    'Integrated Hood Hardware'.freeze
  INTEGRATED_HOOD_BOM_MATERIAL =
    'Integrated Hood Stainless Steel Hardware'.freeze
  COMBI_MICROWAVE_595_BOM_FAMILY =
    'Built-In 44 L Combi Microwave'.freeze
  COMBI_MICROWAVE_595_BOM_MATERIAL =
    'Kitchen Crafter Hardware - Built-In 44 L Combi Microwave'.freeze
  DISHWASHER_BOM_FAMILY =
    '598 mm Fully Integrated Dishwasher'.freeze
  DISHWASHER_BOM_MATERIAL =
    'Kitchen Crafter Hardware - Built-In Dishwasher 598'.freeze
  DISHWASHER_INTERNAL_NAMES = [
    '598 x 550 x 815 mm Folded Chassis',
    'Stainless Steel Wash Tub',
    'Adjustable Upper and Foldable Lower Racks',
    'Dual Spray Arms, Filter and Salt Reservoir',
    'Adjustable Feet and Lower Service Plinth',
    'Rear Water, Drain and Electrical Services',
    'Drop-Down Inner Door and Top Controls'
  ].freeze
  BAR_FRIDGE_BOM_FAMILY = 'Built-In Bar Fridge'.freeze
  BAR_FRIDGE_BOM_MATERIAL =
    'Kitchen Crafter Hardware - 600 mm Built-In Bar Fridge'.freeze
  BAR_FRIDGE_INTERNAL_NAMES = [
    'Black Refrigerated Cabinet',
    'Four Adjustable Levelling Feet',
    'Empty Illuminated Beverage Compartment',
    'Adjustable Shelf Standards',
    'Lower Glass Shelf',
    'Cool White LED Light Strips',
    'Rear Circulation Fan and Guard',
    'Interior Touch Control Strip',
    'Front-Vented Compressor Plinth',
    'Open Front Compressor Intake Grille',
    'Digital Temperature Display 4 C',
    'Reversible Stainless Framed Glass Door',
    'Continuous Magnetic Door Gasket'
  ].freeze
  WASTE_SORTING_BOM_FAMILIES = {
    '40 L Pull-Out Waste Sorting System' =>
      'Kitchen Crafter Hardware - Pull-Out Waste Sorting 40 L',
    '20 L Under-Sink Pull-Out Waste System' =>
      'Kitchen Crafter Hardware - Under-Sink Waste Sorting 20 L'
  }.freeze
  PANTRY_PULLOUT_BOM_FAMILY =
    'Full-Height Pull-Out Pantry System'.freeze
  PANTRY_PULLOUT_BOM_MATERIAL =
    'Kitchen Crafter Hardware - Full-Height Pull-Out Pantry'.freeze
  PANTRY_PULLOUT_INTERNAL_NAMES = [
    'Central Height-Adjustable Carrier Frame',
    'Bottom Full-Extension Soft-Close Runner',
    'Top Stabilising Guide',
    'Front Mounting Cross Rails',
    'Adjustable Wire Basket 1',
    'Adjustable Wire Basket 2',
    'Adjustable Wire Basket 3',
    'Adjustable Wire Basket 4',
    'Adjustable Wire Basket 5',
    'Adjustable Wire Basket 6'
  ].freeze
  DRAWER_RUNNER_BOM_FAMILY = 'Drawer Runner Pair'.freeze
  CONCEALED_HINGE_BOM_FAMILY = 'Hinge'.freeze
  CONCEALED_HINGE_INTERNAL_NAMES = [
    'Hinge Cup and Flange',
    'Hinge Mounting Plate and Folded Arm',
    'Hinge Articulated Links',
    'Hinge Plate',
    'Hinge Link'
  ].freeze
  DRAWER_RUNNER_INTERNAL_NAMES = [
    'Fixed Cabinet Members',
    'Intermediate Telescopic Members',
    'Moving Drawer Members',
    'Ball-Bearing Cages',
    'Soft-Close Dampers',
    'Mounting Brackets and Screws'
  ].freeze
  WASTE_SORTING_INTERNAL_NAMES = [
    'Support Frame and Full-Extension Runners',
    'Telescopic Soft-Close Runner Pair',
    'Ventilated Organic Waste Bin 10 L',
    'Waste Sorting Bin 2 10 L',
    'Waste Sorting Bin 3 10 L',
    'Waste Sorting Bin 4 10 L',
    'Removable Bag-Retaining Ring',
    'Removable Hinged Lid',
    'Waste Stream Marker',
    'Folding Carry Handle',
    'Organic-Waste Ventilation Openings'
  ].freeze
  GAS_HOB_BOM_FAMILIES = {
    '600 mm Three-Burner Black-Glass Gas Hob' =>
      'Kitchen Crafter Hardware - 600 mm Three-Burner Black-Glass Gas Hob',
    '780 mm Three-Burner Black-Glass Gas Hob' =>
      'Kitchen Crafter Hardware - 780 mm Three-Burner Black-Glass Gas Hob'
  }.freeze
  GAS_HOB_INTERNAL_NAMES = [
    'Recessed Steel Valve Box',
    'Removable Underside Service Cover',
    '1.5 V D-Cell Battery Housing',
    'Low-Pressure Gas Inlet and Hose Barb',
    'Bottom-Air Combustion Intake Slots',
    'Continuous Hob Mounting Gasket',
    'Black Tempered-Glass Surface',
    'Four Bevelled Glass Edge Highlights',
    'Matte Enamel Heat Shield',
    'Machined Brass Burner Crown',
    'Inner Brass Flame Crown',
    'Triple-Ring Centre Crown',
    'Removable Burner Cap',
    'Flame Port Ring',
    'Ceramic Spark Igniter',
    'Thermocouple Flame-Safety Probe',
    'Independent Cast-Iron Pan Support',
    'Tapered Metal Knob',
    'Knob Pointer',
    'Flame-Level Marks'
  ].freeze
  COMBI_MICROWAVE_595_INTERNAL_NAMES = [
    '560 x 548 x 445 mm Combi Galvanized Chassis Shell',
    'Pressed Side Folds and Front Mounting Ears',
    'Side and Rear Ventilation Slots',
    'Rear Electrical Terminal Cover',
    '420 x 420 x 250 mm Stainless Cooking Cavity',
    'Two Stainless Rack Levels',
    '360 mm Enamelled Turntable',
    'Included Large Stainless Wire Rack',
    'Included Rectangular Glass Tray',
    'Included Small Circular Wire Rack',
    'Rear Convection Fan and Circular Guard',
    'Warm Interior Light',
    'Built-In Combi Microwave Triple-Glass Drop-Down Door',
    'Black Ceramic Door Mask',
    'Smoked Outer Door Glass',
    'Middle Safety Glass',
    'Inner Heat-Reflective Glass',
    'Perforated Microwave Screen',
    'Continuous Door Seal',
    'Brushed Stainless Pull Handle',
    'Drop-Down Door Hinge Covers',
    'Combi Stainless Twin-Knob Control Fascia',
    'Brushed Stainless Top Cap',
    'Black LED Program Strip',
    'Brushed Stainless Control Band',
    'Combi Digital LED Clock Display',
    '12:30 LED Readout',
    'Combi Program and Multi-Wave Marks',
    'Two Brushed Stainless Rotary Knobs',
    'Six Combi Physical Push Buttons',
    'Button Function Marks',
    'Black Cooling Slot Strip'
  ].freeze
  FRIDGE_INTERNAL_NAMES = [
    'Stainless Steel Look Cabinet',
    'Four Integrated Doors',
    'Integrated Handle Rail',
    'Lower Left Freezer Door',
    'Lower Right Freezer Door',
    'Upper Left Fridge Door',
    'Upper Right Fridge Door',
    'Door Seals and Pocket Shadows',
    'Base Grille and Levelling Feet',
    'Levelling Feet',
    'Top Hinge Covers',
    'External Electronic Touch Display',
    '03 and -18 Temperature Readout',
    'Touch Control Marks',
    'freestanding refrigerator Badge',
    'Rear Compressor Vent',
    'Bottom Air Intake Grille'
  ].freeze
  TOP_FREEZER_INTERNAL_NAMES = [
    'Matte Black Cabinet Shell',
    'Two Door Matte Black Front',
    'Top Freezer Door',
    'Lower Refrigerator Door',
    'Full Width Chrome Pocket Handle Rail',
    'External Temperature Display',
    'Door Badge',
    'Levelling Feet and Rear Vent',
    'Compressor Rear Vent',
    'Bottom Air Intake Grille',
    'Top Hinge Covers'
  ].freeze
  REFRIGERATION_GRILLE_INTERNAL_NAMES = [
    'Pressed Steel Perimeter Frame',
    'Insertion Sleeve',
    'Angled Louvre Blades',
    'Rear Anti-Rattle Bridges',
    'Countersunk Mounting Heads',
    'Rear Spring Retaining Clips'
  ].freeze
  COOKER_INTERNAL_NAMES = [
    '600 x 600 x 900 mm Graphite Chassis',
    'Matte Stainless Cooktop Deck',
    'Four Brass Gas Burners',
    'Twin Continuous Cast-Iron Pan Supports',
    'Raised Rear Cooktop Vent and Backguard',
    'Four Front Gas Control Knobs and Smart TFT Fascia',
    'Smart TFT Touchscreen',
    'Full-Width Oven Cooling Vent Slots',
    '81 L Dark-Enamel Oven Cavity',
    'Five Rack Levels',
    'Chrome Grill Rack',
    'Removable Telescopic Sliding Rail Pair',
    'Air-Fry Basket and Enamel Tray',
    'Fine-Mesh Air-Fry Basket',
    'Rear Convection Fan and Circular Guard',
    'Upper Grill and Lower Heating Elements',
    'Soft-Close Triple-Glass Oven Door',
    'Cool-Touch Triple Glass Layers',
    'Full-Width Brushed Handle',
    'Lower Storage Drawer',
    'Stored Removable Small Wok Support',
    'Four Adjustable Levelling Feet',
    'Rear Gas, Electrical and Anti-Tilt Services',
    'Half-Inch BSP Gas Inlet at Published Position',
    'Rear Safety Stabiliser Chain'
  ].freeze
  WASHING_MACHINE_INTERNAL_NAMES = [
    'Powder-Coated Cabinet and Folded Panels',
    'One-Piece White Cabinet Shell',
    'Sculpted Lower Front Panel',
    'Overhanging White Top Panel',
    'Pressed Side-Panel Stiffening Ribs',
    'Lower-Right Pump Filter and Emergency Drain Hatch',
    '68.6 L Stainless Drum and Door Bellows',
    'Deep Flexible Rubber Bellows',
    'Stainless Loading Aperture Lip',
    'Continuous Stainless Drum Liner',
    'Individual Rear Drum Perforations',
    'Drum Wall Perforation Fields',
    'Three Stainless Drum Lifters',
    'Three-Lobed Drum Hub',
    'Rotary and Touch Control Fascia',
    'Detergent Dispenser Drawer with Blue Insert',
    'Twelve-Program Rotary Selector',
    'Black Touch Panel and 0:15 Readout',
    'Left-Hinged Smoked-Glass Loading Door',
    'Broad White Sculpted Door Surround',
    'Convex Smoked Safety Glass',
    'Left Door Hinge and Pivot Covers',
    'Right-Hand Door Latch',
    'Recessed Plinth and Four Adjustable Feet',
    'Rear Electrical Cold-Water and Drain Services',
    'Three-Quarter-Inch BSP Cold-Water Inlet',
    'Drain Hose Presentation Routing - Position Advisory Only',
    'Electrical Cord Presentation Routing'
  ].freeze
  WALL_MOUNTED_HOOD_INTERNAL_NAMES = [
    '598 x 471 mm Brushed Stainless Pyramidal Canopy',
    'Rolled Brushed Stainless Perimeter Fascia',
    'Folded Canopy Centre Creases',
    'Brushed Stainless Underside Intake Tray',
    'Dishwasher-Safe Aluminium Grease Filter and Mesh',
    'Dense Expanded-Aluminium Filter Weave',
    'Central Grease-Filter Release Latch',
    'Twin 4 W E14 LED Lamps behind One Frosted Lens',
    'Two Warm 4 W E14 LED Light Sources',
    'Three-Speed Mechanical Rotary Control',
    'Telescopic 167 x 169 mm Stainless Chimney Covers',
    'Lower Telescopic Chimney Cover',
    'Upper Recirculation-Vented Chimney Cover',
    'Paired Recirculation Vent Grilles',
    'Telescopic Cover Overlap Seam',
    '110 W Centrifugal Blower and Motor',
    'Ø150 Exhaust Collar with Ø120 and Ø125 Adaptors',
    'Wall Mounting Rail, Chimney Bracket and Fasteners'
  ].freeze

  # Menu profile IDs are persisted into the existing numeric drawer builder.
  # Check their top-to-bottom meaning before the live cabinet/BOM probes.
  def validate_context_drawer_profiles!
    contract = JSON.parse(File.read(File.join(ROOT, 'kitchen_crafter', 'context_menu_contract.json')))
    profiles = contract.fetch('drawer_profiles')
    builder = KitchenCrafter::Builder
    profiles.each do |profile|
      id = builder.normalized_drawer_profile(profile.fetch('id'))
      count = profile.fetch('count').to_i
      heights = builder.drawer_front_heights(720.0, count, id)
      raise 'Invalid context drawer profile.' unless heights.length == count && heights.all? { |height| height > 0.0 }
      if id == '25_25_50'
        raise 'Deep-bottom drawer profile has reversed proportions.' unless
          (heights[0] - heights[1] * 2.0).abs < 0.001 && (heights[1] - heights[2]).abs < 0.001
      elsif id == '30_70'
        raise '30/70 drawer profile has reversed proportions.' unless
          (heights[0] - heights[1] * (7.0 / 3.0)).abs < 0.001
      elsif id == '20_20_30_30'
        raise '20/20/30/30 drawer profile has reversed proportions.' unless
          (heights[0] - heights[1]).abs < 0.001 &&
            (heights[1] - heights[2] * 1.5).abs < 0.001 &&
            (heights[2] - heights[3]).abs < 0.001
      elsif id == 'equal'
        raise 'Equal drawer profile has unequal fronts.' unless heights.max - heights.min < 0.001
      end
    end
  end

  def run
    model = Sketchup.active_model
    safety_error = disposable_model_error(model)
    return failure('safety_gate', safety_error) if safety_error

    load_current_builder
    standalone_run_safety = inspect_standalone_run_safety
    cutout_retry_contract = inspect_cutout_retry_contract
    l_recommendation_plan = inspect_l_recommendation_plan
    configurator_lifecycle = inspect_configurator_lifecycle_contracts
    load_opencutlist_worker

    started = false
    result = nil
    begin
      model.start_operation('KCS OpenCutList Acceptance', true)
      started = true
      validate_context_drawer_profiles!
      validate_scaled_sink_reach!(model)
      hardware_collisions = seed_hardware_material_collisions(model)
      origin_part_reuse = inspect_origin_authored_part_reuse(model)
      standard_cabinets = build_test_cabinets(model)
      blind_corner = build_test_blind_corner(model)
      drawer_door_blind_corners =
        build_test_drawer_door_blind_corners(model)
      build_test_quartz_sink_cabinets(model)
      build_test_fridges(model)
      build_test_top_freezer_700(model)
      build_test_bottom_freezer_595(model)
      build_test_integrated_fridge_freezers(model)
      build_test_freestanding_cookers(model)
      build_test_freestanding_washing_machines(model)
      build_test_wall_mounted_hoods(model)
      build_test_combi_microwaves(model)
      build_test_dishwashers(model)
      build_test_bar_fridges(model)
      build_test_pantry_pullouts(model)
      build_test_waste_sorting_modules(model)
      build_test_drawer_families(model)
      build_test_integrated_hood_hoods(model)
      build_test_gas_hobs(model)
      island_instance = build_test_island(model)
      freeform_instance = build_test_freeform(model)
      drawer_runner_structure = inspect_drawer_runner_structure(model.entities)
      standard_hinge_structure =
        inspect_standard_concealed_hinges(standard_cabinets)
      concealed_hinge_quantity = manufacturing_family_instance_count(
        model.entities, CONCEALED_HINGE_BOM_FAMILY
      )
      model.selection.clear

      cutlist = Ladb::OpenCutList::CutlistGenerateWorker.new(
        auto_orient: true,
        smart_material: true,
        part_folding: false
      ).run
      # Keep the established exact sink/faucet/hardware quantities in the
      # primary snapshot. This second worker sees the same clean fixtures plus
      # one rebuilt continuous-worktop layout and is filtered to that unique
      # leaf definition by inspect_continuous_worktop.
      continuous_worktop = build_test_continuous_worktop(model)
      model.selection.clear
      continuous_cutlist = Ladb::OpenCutList::CutlistGenerateWorker.new(
        auto_orient: true,
        smart_material: true,
        part_folding: false
      ).run
      # Unplaced so it cannot alter either BOM snapshot: this fixture inspects
      # the real profiled/scribed solid at an L blind-corner connection.
      continuous_corner_worktop = build_test_continuous_corner_worktop(model)
      standalone_upstands = inspect_standalone_worktop_upstands(model)
      # This unplaced two-hand wall-corner fixture is deliberately created only
      # after both workers. It can inspect real SketchUp definitions and leaf
      # manufacturing parts without changing either established BOM snapshot.
      wall_blind_corner_875 = build_test_wall_blind_corner_875(model)
      # This root definition remains unplaced, so it cannot alter either BOM
      # snapshot. It verifies that the neutral fixed profile follows the same
      # one-piece L-side and integrated Kick Front contract as ordinary built-in
      # base cabinets instead of adding the retired separate foot assembly.
      drawer_door_blind_builtin =
        build_test_drawer_door_blind_builtin(model)
      # These definitions remain unplaced, so they cannot alter either BOM
      # snapshot. They exercise the accessory panel factories directly and
      # verify that the exposed narrow front face carries the real Edge stock.
      accessory_edge_bands = build_test_accessory_edge_bands(model)
      # Build the picked G after the BOM worker. Its ordinary U-band modules
      # intentionally include the normal ceramic sink and per-module slabs;
      # keeping that structural fixture out of this separate cabinet/BOM
      # aggregation pass makes the assertions describe the intended products.
      g_instance = build_test_g(model)
      oven_cooktop = build_test_oven_cooktop(model)
      gas_hob_hosts = build_test_gas_hob_hosts(model)
      result = inspect_cutlist(
        cutlist, island_instance, g_instance, drawer_runner_structure,
        concealed_hinge_quantity
      )
      kitchen_set_structure = inspect_kitchen_sets(model)
      result['failures'].concat(kitchen_set_structure['failures'])
      result['summary'].merge!(kitchen_set_structure['summary'])
      freeform_structure = inspect_freeform_structure(freeform_instance)
      result['failures'].concat(freeform_structure['failures'])
      result['summary'].merge!(freeform_structure['summary'])
      island_export = inspect_island_export_contract(island_instance)
      result['failures'].concat(island_export['failures'])
      result['summary'].merge!(island_export['summary'])
      continuous_structure = inspect_continuous_worktop(
        continuous_worktop, continuous_cutlist
      )
      result['failures'].concat(continuous_structure['failures'])
      result['summary'].merge!(continuous_structure['summary'])
      continuous_corner_structure = inspect_continuous_corner_worktop(
        continuous_corner_worktop
      )
      result['failures'].concat(continuous_corner_structure['failures'])
      result['summary'].merge!(continuous_corner_structure['summary'])
      result['failures'].concat(standalone_upstands['failures'])
      result['summary'].merge!(standalone_upstands['summary'])
      export_fallbacks = inspect_native_export_fallbacks(model)
      result['failures'].concat(export_fallbacks['failures'])
      result['summary'].merge!(export_fallbacks['summary'])
      result['failures'].concat(cutout_retry_contract['failures'])
      result['summary'].merge!(cutout_retry_contract['summary'])
      result['failures'].concat(standalone_run_safety['failures'])
      result['summary'].merge!(standalone_run_safety['summary'])
      result['failures'].concat(l_recommendation_plan['failures'])
      result['summary'].merge!(l_recommendation_plan['summary'])
      result['failures'].concat(configurator_lifecycle['failures'])
      result['summary'].merge!(configurator_lifecycle['summary'])
      result['failures'].concat(standard_hinge_structure['failures'])
      result['summary'].merge!(standard_hinge_structure['summary'])
      blind_corner_structure = inspect_blind_corner(blind_corner)
      result['failures'].concat(blind_corner_structure['failures'])
      result['summary'].merge!(blind_corner_structure['summary'])
      drawer_door_blind_structure = inspect_drawer_door_blind_corners(
        drawer_door_blind_corners, cutlist
      )
      result['failures'].concat(drawer_door_blind_structure['failures'])
      result['summary'].merge!(drawer_door_blind_structure['summary'])
      drawer_door_blind_builtin_structure =
        inspect_drawer_door_blind_builtin(drawer_door_blind_builtin)
      result['failures'].concat(
        drawer_door_blind_builtin_structure['failures']
      )
      result['summary'].merge!(
        drawer_door_blind_builtin_structure['summary']
      )
      accessory_edge_band_structure = inspect_accessory_edge_bands(
        accessory_edge_bands
      )
      result['failures'].concat(accessory_edge_band_structure['failures'])
      result['summary'].merge!(accessory_edge_band_structure['summary'])
      wall_blind_corner_875_structure = inspect_wall_blind_corner_875(
        wall_blind_corner_875
      )
      result['failures'].concat(wall_blind_corner_875_structure['failures'])
      result['summary'].merge!(wall_blind_corner_875_structure['summary'])
      collision_structure = inspect_hardware_material_collisions(
        hardware_collisions, standard_cabinets, cutlist
      )
      result['failures'].concat(collision_structure['failures'])
      result['summary'].merge!(collision_structure['summary'])
      result['failures'].concat(origin_part_reuse['failures'])
      result['summary'].merge!(origin_part_reuse['summary'])
      result['pass'] = result['failures'].empty?
      result['summary']['oven_cooktop_fit'] = oven_cooktop ? true : false
      result['summary']['gas_hob_host_fits'] = gas_hob_hosts
    rescue StandardError => error
      result = failure(
        'execution',
        "#{error.class}: #{error.message}",
        error.backtrace ? error.backtrace.first(20) : []
      )
    ensure
      model.abort_operation if started
    end
    result
  end

  def disposable_model_error(model)
    return 'SketchUp has no active model.' unless model
    return 'The active model is saved. Open a new blank model first.' unless model.path.to_s.empty?
    return 'The active model is not empty. Open a new blank model first.' unless model.entities.to_a.empty?

    nil
  end

  # Catalog sets use existing managed leaves. Build the twelve native-catalog starters
  # unplaced after both worker snapshots,
  # so this probe cannot change the established aggregation quantities.
  def inspect_kitchen_sets(model)
    failures = []
    summary = { 'kitchen_set_recipes' => 0, 'kitchen_set_panel_leaves' => 0,
                'kitchen_set_hardware_leaves' => 0, 'kitchen_set_open_corner_patches' => 0,
                'kitchen_set_preview_boxes' => 0 }
    expected = [[3000], [3600], [4200], [3000, 2100], [3600, 2400], [3000, 2100],
                [3300], [3900], [4800], [2700, 2100], [3300, 2400], [3900, 2700]]
    KitchenCrafter::KitchenSets.catalog.each_with_index do |item, index|
      drafts = [item['draft']]

      drafts.each do |draft|
        recipe = KitchenCrafter::KitchenSets.recipe(draft)
        unless KitchenCrafter::LayoutBuilder.seamless_worktop?(recipe)
          raise "Kitchen set #{item['id']} lost its continuous worktop setting."
        end
        wall_modules = recipe['modules'].select { |entry| entry['level'] == 'wall' }
        valid_upper_cabinets = !wall_modules.empty? && wall_modules.all? { |entry|
          entry['front'] != 'open_shelf' &&
            (entry['height_mm'].to_f - 800.0).abs < 0.001
        }
        unless valid_upper_cabinets
          raise "Kitchen set #{item['id']} must use closed/glazed 800 mm upper cabinets."
        end
        ordinary_uppers = wall_modules.select { |entry|
          entry['kind'] == 'storage' && %w[door glass_door].include?(entry['front'])
        }
        unless ordinary_uppers.all? { |entry|
                 entry['doors'] == (entry['width_mm'].to_f >= 800.0 ? 'double' : 'single')
               }
          raise "Kitchen set #{item['id']} must use single doors below 800 mm upper width."
        end
        actual = recipe['runs'].map { |run| run['clear_length_mm'] }
        raise "Kitchen set #{item['id']} changed its wall lengths." unless actual == expected[index]
        expected_fridges = item['separate_fridge'] ? 0 : 1
        unless recipe['modules'].count { |entry| entry['kind'] == 'refrigeration' } == expected_fridges
          raise "Kitchen set #{item['id']} changed its refrigerator policy."
        end
        if %w[l_large linear_luxury l_premium_large].include?(item['id']) &&
           !recipe['modules'].any? { |entry| entry['kind'] == 'pantry' && entry['level'] == 'tall' }
          raise "Kitchen set #{item['id']} lost its full-height pantry."
        end
        if item['id'] == 'l_premium_large' &&
           !recipe['modules'].any? { |entry| entry['appliance_model'].is_a?(Hash) && entry['appliance_model']['id'] == 'generic_dishwasher_598' }
          raise 'The Premium Large L kitchen set lost its integrated dishwasher.'
        end
        if item['shape'] == 'l'
          corners = recipe['modules'].select { |entry| entry['kind'] == 'blind_corner' }
          unless corners.map { |entry| entry['width_mm'] } == [1270.0, 875.0] &&
                 corners.last['blind_profile'] == 'wall_blind_corner_875_v2' &&
                 recipe['modules'].none? { |entry| entry['corner_profile'] }
            raise "Kitchen set #{item['id']} must use the native catalog corners."
          end
        end
        root = KitchenCrafter::LayoutBuilder.build(model, recipe)
        raise "Kitchen set #{item['id']} failed: #{KitchenCrafter::LayoutBuilder.last_build_error}" unless root
        summary['kitchen_set_recipes'] += 1
        inspect_kitchen_set_leaves(root.entities, nil, summary)
        inspect_kitchen_set_alignment(root, recipe)
        summary['kitchen_set_preview_boxes'] += inspect_set_draw_alignment(root, recipe)
        if item['shape'] == 'l' && draft['corner'] == 'open'
          runs = recipe['runs'].each_with_object({}) { |run, result| result[run['id']] = run }
          join = recipe['joins'].first
          spot = KitchenCrafter::LayoutBuilder.dead_corner_patch(
            join, join['levels']['base'], runs, recipe['build_settings']['resolved_dimensions']
          )
          unless (spot[:width] - 900.0).abs < 0.001 &&
                 (spot[:depth] - 900.0).abs < 0.001 &&
                 (spot[:point][1] + 281.0).abs < 0.001
            raise "Kitchen set #{item['id']} has an incomplete open-corner worktop."
          end
          summary['kitchen_set_open_corner_patches'] += 1
        end
      end
    end
    custom = { 'preset_id' => 'custom', 'custom' => true, 'name' => 'Custom acceptance set',
               'shape' => 'straight', 'style_id' => 'smooth', 'upper_design' => 'closed',
               'corner' => 'blind', 'rotation' => 0,
               'rows' => [[{'role'=>'storage','width_mm'=>600},{'role'=>'drawers','width_mm'=>600}]] }
    variants = [custom, custom.merge('shape'=>'l','rows'=>custom['rows']+[[{'role'=>'storage','width_mm'=>600}]]),
                KitchenCrafter::KitchenSets.fit_to_lengths(KitchenCrafter::KitchenSets.draft('linear_compact'),[3500])]
    variants.each do |draft|
      recipe = KitchenCrafter::KitchenSets.recipe(draft)
      root = KitchenCrafter::LayoutBuilder.build(model, recipe)
      raise 'A custom/fitted kitchen set failed to build.' unless root
      inspect_kitchen_set_leaves(root.entities, nil, summary)
      inspect_kitchen_set_alignment(root, recipe)
      summary['kitchen_set_preview_boxes'] += inspect_set_draw_alignment(root, recipe)
    end
    summary['custom_and_fitted_set_recipes'] = variants.length
    oversized = custom.merge('rows'=>[Array.new(16){{'role'=>'storage','width_mm'=>800}}])
    repaired = KitchenCrafter::KitchenSets.recipe(KitchenCrafter::KitchenSets.fit_to_lengths(oversized,[12000]))
    unless (repaired['runs'][0]['clear_length_mm']-12000).abs < 0.001 &&
           repaired['modules'].select{|entry|entry['level']=='base'}.all?{|entry|entry['width_mm']==750}
      raise 'An oversized set draft could not be fitted back into the supported length.'
    end
    summary['oversized_set_refit_mm'] = repaired['runs'][0]['clear_length_mm']
    summary['set_draw_lifecycle'] = inspect_set_draw_lifecycle(model)
    { 'failures' => failures, 'summary' => summary }
  rescue StandardError => error
    failures << "Kitchen set acceptance: #{error.class}: #{error.message}"
    { 'failures' => failures, 'summary' => summary }
  end

  def inspect_set_draw_lifecycle(model)
    drawer = KitchenCrafter::SetDrawTool
    count = model.entities.to_a.length
    finished = []
    drawer.start(model, KitchenCrafter::KitchenSets.draft('linear_compact'), nil,
                 lambda { |*_args| raise 'A hover preview attempted to build geometry.' },
                 lambda { |draft| finished << draft })
    tool = drawer.tool
    tool.instance_variable_set(:@anchor,[0.0,0.0,0.0])
    tool.refresh([3500.0,0.0,0.0])
    raise 'The set pencil did not cache a fitted preview.' if tool.instance_variable_get(:@lines).empty?
    model.select_tool(nil)
    raise 'A tool handoff stopped the set pencil session.' unless tool.active?
    overlay = model.respond_to?(:overlays) ? model.overlays.to_a.find { |item| item.overlay_id == drawer::OVERLAY_ID } : nil
    if defined?(Sketchup::Overlay) && model.respond_to?(:overlays)
      raise 'The set pencil overlay did not survive the handoff.' unless overlay && overlay.enabled?
    end
    raise 'Set preview created model geometry.' unless model.entities.to_a.length == count
    active_tool_id = model.tools.active_tool_id if model.respond_to?(:tools)
    tool.finish(nil)
    if model.respond_to?(:tools) && model.tools.active_tool_id != active_tool_id
      raise 'Stopping the set preview changed the tool selected after its handoff.'
    end
    raise 'Set drawing did not finish once.' unless finished == [nil]
    if overlay && model.overlays.to_a.any? { |item| item.overlay_id == drawer::OVERLAY_ID }
      raise 'Set drawing left its overlay registered.'
    end
    { 'pass' => true, 'persistent_overlay' => !overlay.nil? }
  ensure
    tool.finish(nil) if tool && tool.active?
  end

  # Preview insertion points must match the actual module instances, including
  # upper spans separated by fridge/oven/pantry reservations on either leg.
  def inspect_set_draw_alignment(root, recipe)
    builder = KitchenCrafter::Builder
    lb = KitchenCrafter::LayoutBuilder
    frame = { 'origin_mm' => [0,0,0], 'x_axis' => [1,0], 'y_axis' => [0,1] }
    lines = KitchenCrafter::SetDrawTool.outline(:recipe => recipe, :frame => frame)
    instances = {}
    root.entities.each do |entity|
      next unless entity.is_a?(Sketchup::ComponentInstance)
      id = entity.get_attribute(builder::ADICT, lb::MODULE_ID_ATTRIBUTE).to_s
      instances[id] = entity unless id.empty?
    end
    count = 0
    recipe['runs'].each do |run|
      %w[base wall].each do |level|
        band = run['levels'][level]
        next unless band
        band['module_ids_start_to_end'].each do |id|
          instance = instances.fetch(id)
          actual = instance.transformation.origin.to_a.map { |v| v / builder::MM }
          preview = lines[count * 24]
          unless preview && (0..2).all? { |axis| (preview[axis] - actual[axis]).abs < 0.001 }
            raise "Set preview #{id} does not match the built module's insertion point."
          end
          count += 1
        end
      end
    end
    raise 'The set preview contains unexpected boxes.' unless lines.length == count * 24
    count
  end

  # Check the actual placed module transforms, not only the recipe dimensions.
  def inspect_kitchen_set_alignment(root, recipe)
    builder = KitchenCrafter::Builder
    lb = KitchenCrafter::LayoutBuilder
    mm = builder::MM
    if recipe['runs'].length == 2
      corners = recipe['modules'].select { |entry| entry['kind'] == 'blind_corner' }
      unless corners.map { |entry| entry['width_mm'] } == [1270.0, 875.0] &&
             corners.last['blind_profile'] == 'wall_blind_corner_875_v2' &&
             recipe['modules'].none? { |entry| entry['corner_profile'] }
        raise 'The L set must use the native catalog corner families.'
      end
    end
    instances = {}
    root.entities.each do |entity|
      next unless entity.is_a?(Sketchup::ComponentInstance)
      id = entity.get_attribute(builder::ADICT, lb::MODULE_ID_ATTRIBUTE).to_s
      instances[id] = entity unless id.empty?
    end
    entries = recipe['modules'].each_with_object({}) { |entry, index| index[entry['id']] = entry }
    result = { 'runs' => [], 'hoods_centered' => 0 }
    recipe['runs'].each do |run|
      wall = run['levels']['wall']
      next unless wall
      ordinary = wall['module_ids_start_to_end'].map { |id| entries[id] }.select { |entry| !%w[corner blind_corner].include?(entry['kind']) }
      next if ordinary.empty?
      away = run['room_facing_normal'].map { |v| -v.to_f }
      along = run['direction'].map(&:to_f)
      back = run['levels']['base']['cabinet_depth_mm'].to_f
      front = back - wall['cabinet_depth_mm'].to_f
      ordinary.each do |entry|
        instance = instances[entry['id']]
        raise "Missing upper instance #{entry['id']}." unless instance
        point = instance.transformation.origin
        x = point.x.to_f / mm - run['origin_mm'][0].to_f
        y = point.y.to_f / mm - run['origin_mm'][1].to_f
        projection = x * away[0] + y * away[1]
        unless (projection - front).abs < 0.001 &&
               (projection + entry['depth_mm'].to_f - back).abs < 0.001 &&
               (point.z.to_f / mm - wall['mount_height_mm'].to_f).abs < 0.001
          raise "Upper #{entry['id']} is out of the common front/back/height line."
        end
        next unless entry['hood_model'].is_a?(Hash)
        base = instances[entry['mirrors_base_module_id'].to_s]
        raise "Hood #{entry['id']} has no cooking host." unless base
        base_point = base.transformation.origin
        delta_x = (point.x.to_f - base_point.x.to_f) / mm
        delta_y = (point.y.to_f - base_point.y.to_f) / mm
        raise "Hood #{entry['id']} is not centered over its cooktop." unless
          (delta_x * along[0] + delta_y * along[1]).abs < 0.001
        result['hoods_centered'] += 1
      end
      result['runs'] << { 'id' => run['id'], 'front_offset_mm' => front,
                          'rear_wall_mm' => back, 'mount_height_mm' => wall['mount_height_mm'] }
    end
    expected_hoods = recipe['modules'].count { |entry| entry['hood_model'].is_a?(Hash) }
    if recipe['provenance']['kitchen_set_custom'] != true && expected_hoods != 1
      raise 'The starter set must contain one hood.'
    end
    raise 'A set hood is not centered.' unless result['hoods_centered'] == expected_hoods
    result
  end

  def inspect_kitchen_set_leaves(entities, inherited, summary)
    entities.each do |entity|
      next unless entity.is_a?(Sketchup::ComponentInstance) || entity.is_a?(Sketchup::Group)
      definition = entity.is_a?(Sketchup::ComponentInstance) ? entity.definition : nil
      material = entity.material || inherited
      kind = definition ? definition.get_attribute(KitchenCrafter::Builder::ADICT, 'part_kind').to_s : ''
      if %w[panel hardware].include?(kind)
        expected = kind == 'panel' ? SHEET_GOOD : HARDWARE
        actual = material ? material.get_attribute('ladb_opencutlist', 'type', 0).to_i : 0
        raise "Kitchen set #{kind} has material type #{actual}, expected #{expected}." unless actual == expected
        summary[kind == 'panel' ? 'kitchen_set_panel_leaves' : 'kitchen_set_hardware_leaves'] += 1
        next
      end
      children = definition ? definition.entities : entity.entities
      if children.any? { |child| child.is_a?(Sketchup::Face) }
        raise 'A kitchen set organizational container contains manufacturing faces.'
      end
      inspect_kitchen_set_leaves(children, material, summary)
    end
  end

  def load_current_builder
    raise "Current builder source is missing: #{BUILDER_PATH}" unless File.file?(BUILDER_PATH)
    unless File.file?(ISLAND_BUILDER_PATH)
      raise "Current island builder source is missing: #{ISLAND_BUILDER_PATH}"
    end
    raise "Current exporter source is missing: #{EXPORTER_PATH}" unless
      File.file?(EXPORTER_PATH)

    # The installed extension may be an older release. Loading Builder and
    # IslandBuilder exercises the current workspace source without installing
    # or replacing anything in the user's Plugins directory.
    load BUILDER_PATH
    load ISLAND_BUILDER_PATH
    load EXPORTER_PATH
    AUTO_LAYOUT_FILES.each do |path|
      raise "Current Auto Layout source is missing: #{path}" unless File.file?(path)

      load path
    end
    (FREEFORM_FILES + STANDALONE_RUN_FILES).each do |path|
      raise "Current Freeform source is missing: #{path}" unless File.file?(path)

      load path
    end
    if defined?(KitchenCrafter::Builder) &&
       defined?(KitchenCrafter::IslandBuilder) &&
       defined?(KitchenCrafter::LayoutBuilder) &&
       defined?(KitchenCrafter::FreeformBuilder) &&
       defined?(KitchenCrafter::Export)
      return
    end

    raise 'Kitchen Crafter builders did not load.'
  end

  # These plans/guards are pure: they do not alter either BOM snapshot or
  # require Main's UI. Test the same tool ingress used for a stale saved card.
  def inspect_standalone_run_safety
    draw = KitchenCrafter::DrawTool
    builder = KitchenCrafter::Builder
    worktop = KitchenCrafter::ContinuousWorktop
    failures = []
    fixed_cases = %w[built_in_dishwasher_598 pullout_waste_sorting_600
                     under_sink_waste_sorting_600 under_counter_fridge
                     hood_wall_low hood_wall_high].map do |front|
      [{ category: 'Base', front: front.to_sym, width: 575,
         height: 880, depth: 619 }, 2300, [600.0] * 4]
    end
    builder::BASE_BLIND_DRAWER_DOOR_PROFILES.each do |profile|
      fixed_cases << [
        { category: 'Base', front: :blind, blind_profile: profile,
          width: 1000, height: 880, depth: 675 }, 2500, [1275.0] * 2
      ]
    end
    fixed_cases.each do |spec, length, expected|
      tool = draw::Tool.new(nil, spec: spec, style: 'scandi', opts: {})
      widths = tool.send(:plan_for, length, nil)
      unless widths == expected
        failures << "Standalone Draw changed the physical width of #{spec[:front]}."
      end
    end
    ordinary = draw::Tool.new(
      nil, spec: { category: 'Base', front: :door, width: 600,
                   height: 880, depth: 619 }, opts: {}
    )
    failures << 'Standalone Draw stopped fitting ordinary cabinets.' unless
      ordinary.send(:plan_for, 2300, nil) == [575.0] * 4
    rejected = 0
    [{ 'cooktop_model' => 'generic_hob_600' },
     { 'cooktop_model' => 'unknown_saved_hob' },
     { 'sink' => 'true' }].each do |stamp|
      begin
        worktop.validate_worktop_conversion!(stamp)
        failures << 'Standalone worktop conversion accepted a fitted fixture.'
      rescue ArgumentError
        rejected += 1 # The guard is the required outcome; no model is edited.
      end
    end
    # Use stand-ins to prove ownership without cancelling any live user tool.
    owner = Object.new
    other = Object.new
    stops = []
    owner.define_singleton_method(:select_tool) { |_tool| stops << :owner }
    other.define_singleton_method(:select_tool) { |_tool| stops << :other }
    active = Object.new
    active.define_singleton_method(:model) { owner }
    active.define_singleton_method(:active?) { true }
    previous = draw.tool
    begin
      draw.tool = active
      failures << 'Draw Stop cancelled another model tool.' if draw.stop(other)
      failures << 'Draw Stop missed its owning model.' unless draw.stop(owner)
      failures << 'Draw Stop changed the wrong model.' unless stops == [:owner]
    ensure
      draw.tool = previous
    end
    {
      'failures' => failures,
      'summary' => { 'standalone_draw_stop_ownership' => stops == [:owner],
                     'standalone_fixed_width_run_cases' => fixed_cases.length,
                     'standalone_worktop_fixture_guards' => rejected }
    }
  end

  # Unplaced and built after both BOM snapshots: standalone worktop conversion
  # must retain the cabinet-owned upstand and its Sheet Good material, including
  # on a later rebuild whose caller omits the internal worktop-support option.
  def inspect_standalone_worktop_upstands(model)
    builder = KitchenCrafter::Builder
    spec = { category: 'Base', front: :door, width: 600, height: 880, depth: 619 }
    opts = { countertop: true, upstand: true, upstand_height: 125,
             upstand_thickness: 18, countertop_thickness: 27 }
    definition = builder.build(model, spec, 'scandi', nil, opts)
    raise 'Could not build the standalone upstand fixture.' unless definition

    original = exact_named_descendants(definition, 'Backsplash / Upstand', [])
    raise 'Standalone cabinet did not build its original upstand.' unless original.length == 1

    expected_bounds = transformed_definition_bounds_mm(
      original.first, Geom::Transformation.new, builder
    )
    failures = []
    converted = opts.merge(countertop: false, layout_worktop: true)
    later = opts.merge(countertop: false)
    [converted, later].each_with_index do |options, index|
      builder.rebuild(model, definition, spec, 'scandi', nil, options)
      upstands = exact_named_descendants(definition, 'Backsplash / Upstand', [])
      stage = index.zero? ? 'conversion' : 'later rebuild'
      unless upstands.length == 1 && upstands.first.is_a?(Sketchup::ComponentInstance)
        failures << "Standalone worktop #{stage} lost its manufactured upstand."
        next
      end
      bounds = transformed_definition_bounds_mm(
        upstands.first, Geom::Transformation.new, builder
      )
      unchanged = bounds.keys.all? do |key|
        bounds[key].zip(expected_bounds[key]).all? { |a, b| (a - b).abs < 0.001 }
      end
      unless unchanged
        failures << "Standalone worktop #{stage} changed the upstand's dimensions or datum."
      end
      group = direct_children(definition).find { |entity| entity.name.to_s == 'Upstand' }
      material = group.material if group
      unless material && material.get_attribute(builder::OCL_DICT, 'type').to_i == SHEET_GOOD
        failures << "Standalone worktop #{stage} lost the upstand's Sheet Good classification."
      end
      unless definition.get_attribute(builder::ADICT, 'layout_worktop') == true &&
             exact_named_descendants(definition, 'Countertop', []).empty?
        failures << "Standalone worktop #{stage} lost its support stamp or restored a duplicate slab."
      end
    end
    { 'failures' => failures,
      'summary' => { 'standalone_worktop_upstands_preserved' => failures.empty? } }
  end

  # Exercise the real scheduler and cancel its temporary timer synchronously.
  # A private token keeps the user's model queues and failure state untouched.
  def inspect_cutout_retry_contract
    smart = KitchenCrafter::SmartCutouts
    token = Object.new
    failed = smart.instance_variable_get(:@failed_reconcile_states)
    scheduled = smart.instance_variable_get(:@scheduled)
    pending = smart.instance_variable_get(:@reschedule_requested)
    processing = smart.instance_variable_get(:@processing)
    failures = []
    marker = [:failed_before_repair]
    begin
      smart.instance_variable_set(:@processing, false)
      failed[token] = marker
      smart.schedule(token)
      failures << 'A later cutout transaction retained stale failure suppression.' if failed.key?(token)
      timer = scheduled.delete(token)
      UI.stop_timer(timer) if timer
      failures << 'The cutout retry did not schedule a timer.' unless timer
      failed[token] = marker
      smart.instance_variable_set(:@processing, true)
      smart.schedule(token)
      unless failed[token] == marker && pending[token] && !scheduled.key?(token)
        failures << 'An in-flight cutout callback cleared the immediate-loop guard.'
      end
    ensure
      timer = scheduled.delete(token)
      UI.stop_timer(timer) if timer
      failed.delete(token)
      pending.delete(token)
      smart.instance_variable_set(:@processing, processing)
    end
    { 'failures' => failures,
      'summary' => { 'smart_cutout_retry_lifecycle' => failures.empty? } }
  end

  # A line-only temporary legacy cabinet exercises real SketchUp bounds without
  # adding manufactured parts to either earlier OpenCutList snapshot.
  def inspect_native_export_fallbacks(model)
    builder = KitchenCrafter::Builder
    export = KitchenCrafter::Export
    failures = []
    definition = model.definitions.add('KCS MCP Legacy Export Fallback')
    definition.entities.add_line(
      [0, 0, 0], [600, 619, 880].map { |value| value * builder::MM }
    )
    definition.set_attribute(builder::ADICT, 'category', 'Base')
    definition.set_attribute(builder::ADICT, 'front', 'open')
    instance = model.entities.add_instance(definition, Geom::Transformation.new)
    record = export.harvest(instance)
    dims = record && record.values_at(:w, :h, :d)
    unless dims && dims.zip([600, 880, 619]).all? { |actual, expected| (actual - expected).abs < 0.01 }
      failures << 'Legacy export bounds swapped height and depth.'
    end
    if record
      record[:num] = 'LEGACY'
      unless export.front_schedule_rows([record]).empty?
        failures << 'An open legacy cabinet acquired a fictitious furniture front.'
      end
    end
    dxf = []
    export.dxf_fitted_worktop(
      dxf, 0, 880, 600, 'countertop' => true, 'countertop_thickness' => 27.5
    )
    ys = dxf.each_slice(2).select { |code, _value| code.to_s == '20' }
            .map { |_code, value| value.to_f }
    xs = dxf.each_slice(2).select { |code, _value| code.to_s == '10' }.map { |_code, value| value.to_f }
    failures << 'DXF fitted slab width differs from its cabinet.' unless xs.min == 0 && xs.max == 600
    unless ys.min == 880.0 && ys.max == 907.5
      failures << 'DXF worktop outlines ignored the stamped slab thickness.'
    end
    { 'failures' => failures,
      'summary' => { 'native_export_fallbacks' => failures.empty? } }
  ensure
    instance.erase! if instance && instance.valid?
    if definition && definition.valid? && definition.instances.empty? && model.definitions.respond_to?(:remove)
      model.definitions.remove(definition)
    end
  end

  # A product-scoped probe complements the full kitchen gate. It uses the
  # same real worker and fixtures, and never weakens the default full run.
  def run_bottom_freezer_595
    model = Sketchup.active_model
    unless model && model.path.empty? && model.entities.length == 0
      return failure('preflight', 'Use a new, unsaved, completely empty model.')
    end
    load_current_builder
    load_opencutlist_worker
    started = false
    begin
      model.start_operation('KCS Bottom-Freezer Acceptance', true)
      started = true
      build_test_bottom_freezer_595(model)
      cutlist = Ladb::OpenCutList::CutlistGenerateWorker.new(
        auto_orient: true, smart_material: true, part_folding: false
      ).run
      rows = cutlist.groups.to_a.each_with_object([]) do |group, output|
        group.parts.each do |part|
          output << { 'name' => part.name.to_s, 'count' => part.count.to_i,
                      'material' => group.material_name.to_s,
                      'material_type' => group.material_type.to_i }
        end
      end
      failures = []
      family_rows = validate_bottom_freezer_bom(failures, rows)
      failures << 'Bottom-freezer internals or containers leaked into BOM rows.' unless rows == family_rows
      { 'pass' => failures.empty?, 'profile' => 'bottom_freezer_595',
        'failures' => failures, 'rows' => rows,
        'summary' => { 'bottom_freezer_rows' => family_rows.length,
                       'bottom_freezer_quantity' => family_rows.inject(0) { |sum, row| sum + row['count'] } } }
    rescue StandardError => error
      failure('bottom_freezer_595', error.message, error.backtrace)
    ensure
      model.abort_operation if started
    end
  end

  # Use an unplaced fixture so the worker's expected part quantities stay exact.
  def validate_scaled_sink_reach!(model)
    builder = KitchenCrafter::Builder
    mm = builder::MM
    fixture = model.definitions.add('KCS acceptance scaled sink')
    target = fixture.entities.add_group
    slab = target.entities.add_group
    slab.name = 'Countertop'
    builder.add_box(slab.entities, 0, 0, 0, 600, 600, 20)
    sink = fixture.entities.add_group
    profile = { 'x' => 50, 'y' => 50, 'width' => 200, 'depth' => 200,
                'radius' => 0, 'bowl_depth' => 100 }
    counts = [1.0, 2.0].map do |scale|
      sink.transformation = Geom::Transformation.translation([0, 0, 170 * mm]) *
                            Geom::Transformation.scaling(1, 1, scale)
      cuts = []
      KitchenCrafter::SmartCutouts.add_sink_profiles_for_target(cuts, sink, target, [profile], 0)
      cuts.length
    end
    raise "Incorrect cutout counts for unit and scaled sinks: #{counts.inspect}" unless counts == [0, 1]
  end

  def load_opencutlist_worker
    return if defined?(Ladb::OpenCutList::CutlistGenerateWorker)

    Sketchup.require(
      'ladb_opencutlist/ruby/worker/cutlist/cutlist_generate_worker'
    )
    return if defined?(Ladb::OpenCutList::CutlistGenerateWorker)

    raise 'OpenCutList is not installed or its cut-list worker is unavailable.'
  end

  # Configurator persistence and migration are lifecycle gates, not BOM
  # fixtures. Exercise them against the workspace sources before any SketchUp
  # operation so malformed scene/request behavior cannot be hidden by a
  # successful geometry build.
  def inspect_configurator_lifecycle_contracts
    failures = []
    summary = {
      'configurator_legacy_frame_right_handed' => false,
      'configurator_freeform_limits_validated' => false,
      'configurator_freeform_request_roundtrip' => false,
      'configurator_fixed_storage_canonicalized' => false,
      'configurator_drawer_geometry_validated' => false,
      'configurator_open_regions_canonicalized' => false,
      'configurator_base_storage_front_validated' => false,
      'configurator_base_blind_product_canonicalized' => false,
      'configurator_duplicate_freeform_run_ids_rejected' => false,
      'configurator_island_footprint_collision_rejected' => false
    }
    legacy = {
      'recipe_version' => 1,
      'category' => 'Auto Kitchen',
      'name' => 'KCS MCP Legacy Configurator Recipe',
      'run_length' => 3_000,
      'seed' => 0,
      'fridge_side' => 'left',
      'sink_gap' => 'adjacent',
      'modules' => [
        { 'id' => 'A1', 'kind' => 'fridge', 'width' => 600, 'drawers' => 0 },
        { 'id' => 'A2', 'kind' => 'sink', 'width' => 600, 'drawers' => 0 },
        { 'id' => 'A3', 'kind' => 'drawers', 'width' => 600, 'drawers' => 3 },
        { 'id' => 'A4', 'kind' => 'door', 'width' => 1_200, 'drawers' => 0 }
      ]
    }
    migrated = KitchenCrafter::LayoutMigration.migrate(
      legacy,
      'style_id' => 'scandi',
      'resolved_dimensions' => {
        'carcass_thickness_mm' => 18,
        'front_thickness_mm' => 19,
        'worktop_thickness_mm' => 38
      }
    )
    migrated_run = migrated['runs'].first
    summary['configurator_legacy_frame_right_handed'] =
      KitchenCrafter::LayoutContract.right_handed_placement?(
        migrated_run['direction'], migrated_run['room_facing_normal']
      )
    unless summary['configurator_legacy_frame_right_handed']
      failures << 'Legacy Configurator migration emitted a mirrored run frame.'
    end

    fixed_counts_recipe = JSON.parse(JSON.generate(migrated))
    fixed_fridge = fixed_counts_recipe['modules'].find do |entry|
      entry['id'].to_s == 'A1'
    end
    fixed_fridge['drawers'] = 7
    fixed_fridge['shelves'] = 6
    normalized_fixed = KitchenCrafter::LayoutRecipe.parse(fixed_counts_recipe)
    normalized_fridge = normalized_fixed['modules'].find do |entry|
      entry['id'].to_s == 'A1'
    end
    summary['configurator_fixed_storage_canonicalized'] =
      normalized_fridge['drawers'].to_i.zero? &&
      normalized_fridge['shelves'].to_i.zero?
    unless summary['configurator_fixed_storage_canonicalized']
      failures << 'Configurator normalization retained stale storage counts on a fixed fridge.'
    end

    blind_profiles = [
      KitchenCrafter::LayoutRecipe::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE,
      KitchenCrafter::LayoutRecipe::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE
    ]
    normalized_blinds = blind_profiles.each_with_index.map do |profile, index|
      hostile = {
        'id' => "BC#{index + 1}", 'run_id' => 'A', 'level' => 'wall',
        'kind' => 'storage', 'front' => 'door',
        'width_mm' => 1_000, 'height_mm' => 910, 'depth_mm' => 710,
        'drawers' => 5, 'shelves' => 4, 'blind_profile' => profile
      }
      KitchenCrafter::LayoutRecipe::BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS
        .each_with_index do |key, identity_index|
          hostile[identity_index.even? ? key : key.to_sym] =
            "retailer identity #{identity_index}"
        end
      KitchenCrafter::LayoutRecipe.normalize_module(
        hostile, index
      )
    end
    summary['configurator_base_blind_product_canonicalized'] =
      normalized_blinds.each_with_index.all? do |entry, index|
        entry.values_at('level', 'kind', 'front') ==
          %w[base blind_corner blind] &&
          entry.values_at('width_mm', 'height_mm', 'depth_mm') ==
            [1275.0, 880.0, 675.0] &&
          entry.values_at('drawers', 'shelves') == [1, index.zero? ? 1 : 0] &&
          entry.values_at(
            'blind_door_width_mm', 'system_depth_mm', 'body_depth_mm',
            'rail_depth_mm', 'clearance_width_mm', 'shelf_width_mm',
            'shelf_depth_mm'
          ) == [600.0, 600.0, 665.0, 675.0, 75.0, 1229.0, 575.0] &&
          KitchenCrafter::LayoutRecipe::BASE_BLIND_DRAWER_DOOR_IDENTITY_KEYS
            .none? do |key|
              entry.key?(key) || entry.key?(key.to_sym)
            end
      end
    unless summary['configurator_base_blind_product_canonicalized']
      failures << 'Configurator recipe normalization retained a hostile ' \
                  'drawer-door blind-corner footprint or identity.'
    end

    planning_run = [{
      'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3_000,
      'room_facing_normal_status' => 'user_confirmed'
    }]
    default_front_request = KitchenCrafter::PlanningRequest.normalize(
      'runs' => planning_run
    )
    mixed_front_request = KitchenCrafter::PlanningRequest.normalize(
      'layout_preferences' => { 'base_storage_front' => 'drawer_door' },
      'runs' => planning_run
    )
    invalid_front_rejected = false
    begin
      KitchenCrafter::PlanningRequest.normalize(
        'layout_preferences' => { 'base_storage_front' => 'curtain' },
        'runs' => planning_run
      )
    rescue ArgumentError
      invalid_front_rejected = true
    end
    summary['configurator_base_storage_front_validated'] =
      default_front_request['layout_preferences']['base_storage_front'] == 'drawers' &&
      mixed_front_request['layout_preferences']['base_storage_front'] == 'drawer_door' &&
      invalid_front_rejected
    unless summary['configurator_base_storage_front_validated']
      failures << 'Configurator base-storage front defaults or enum validation drifted.'
    end

    impossible_drawers = JSON.parse(JSON.generate(migrated))
    drawer_module = impossible_drawers['modules'].find do |entry|
      entry['id'].to_s == 'A3'
    end
    drawer_module['height_mm'] = 100
    drawer_module['drawers'] = 8
    begin
      KitchenCrafter::LayoutRecipe.parse(impossible_drawers)
      failures << 'Configurator accepted drawer fronts below Builder minimum geometry.'
    rescue ArgumentError
      summary['configurator_drawer_geometry_validated'] = true
    end

    scene = KitchenCrafter::FreeformScene.parse(
      'schema_id' => KitchenCrafter::FreeformScene::SCHEMA_ID,
      'scene_version' => KitchenCrafter::FreeformScene::SCENE_VERSION,
      'name' => 'KCS MCP Configurator Contract',
      'shape' => 'straight',
      'runs' => [{
        'id' => 'A', 'kind' => 'wall',
        'clear_length_mm' => KitchenCrafter::FreeformScene::MAX_RUN_LENGTH_MM,
        'origin_mm' => [0, 0],
        'direction' => [1, 0], 'room_facing_normal' => [0, -1],
        'levels' => { 'base' => {}, 'wall' => {} }
      }],
      'placements' => [],
      'provenance' => {
        'request_seed' => 0,
        'layout_preferences' => { 'feng_shui' => false }
      }
    )
    stamp = {
      KitchenCrafter::FreeformBuilder::SCHEMA_ATTRIBUTE =>
        KitchenCrafter::FreeformScene::SCHEMA_ID,
      KitchenCrafter::FreeformBuilder::ADICT_ROLE => 'root',
      KitchenCrafter::FreeformBuilder::SCENE_ATTRIBUTE => JSON.generate(scene)
    }
    edit_payload = KitchenCrafter::FreeformBuilder.edit_payload(stamp)
    summary['configurator_freeform_request_roundtrip'] =
      edit_payload &&
      edit_payload['run_length'].to_f == KitchenCrafter::FreeformScene::MAX_RUN_LENGTH_MM &&
      edit_payload['seed'] == 0 && edit_payload['feng_shui'] == false
    unless summary['configurator_freeform_request_roundtrip']
      failures << 'Free Design edit payload lost its run length, zero seed, or false preference.'
    end

    occupied_scene = KitchenCrafter::FreeformScene.deep_copy(scene)
    occupied_scene['placements'] = [{
      'id' => 'P1', 'run_id' => 'A', 'level' => 'base',
      'kind' => 'storage', 'front' => 'door',
      'position_mm' => 1_000, 'width_mm' => 600,
      'height_mm' => 880, 'depth_mm' => 619,
      'drawers' => 0, 'shelves' => 1
    }]
    occupied_scene['open_regions'] = [{
      'run_id' => 'A', 'level' => 'base',
      'position_mm' => 500, 'width_mm' => 1_200
    }]
    normalized_regions = KitchenCrafter::FreeformScene.parse(
      occupied_scene
    )['open_regions']
    region_intervals = normalized_regions.map do |region|
      [region['position_mm'].to_f, region['width_mm'].to_f]
    end
    summary['configurator_open_regions_canonicalized'] =
      region_intervals == [[500.0, 500.0], [1_600.0, 100.0]]
    unless summary['configurator_open_regions_canonicalized']
      failures << 'Free Design did not split a dismissed region around its physical cabinet.'
    end

    duplicate_scene = KitchenCrafter::FreeformScene.deep_copy(scene)
    duplicate_scene['runs'] << KitchenCrafter::FreeformScene.deep_copy(
      duplicate_scene['runs'].first
    )
    duplicate_scene['runs'].last['id'] = ' A '
    begin
      KitchenCrafter::FreeformScene.parse(duplicate_scene)
      failures << 'Free Design accepted duplicate normalized run IDs.'
    rescue ArgumentError
      summary['configurator_duplicate_freeform_run_ids_rejected'] = true
    end

    island_interface = {
      'schema_id' => 'kcs.island_recipe', 'recipe_version' => 1,
      'footprint_mm' => { 'width' => 2_400, 'depth' => 900 },
      'clearance_envelope_mm' => {
        'front' => 1_000, 'back' => 1_000, 'left' => 1_000, 'right' => 1_000
      }
    }
    island_collision_recipe = KitchenCrafter::FreeformScene.deep_copy(migrated)
    island_collision_recipe['runs'] << {
      'id' => 'I1', 'kind' => 'island', 'origin_mm' => [0, 0],
      'direction' => [1, 0], 'room_facing_normal' => nil,
      'clear_length_mm' => 2_400,
      'embedded_recipe' => {
        'schema_id' => island_interface['schema_id'],
        'recipe_version' => island_interface['recipe_version']
      },
      'footprint_mm' => island_interface['footprint_mm'],
      'clearance_envelope_mm' => island_interface['clearance_envelope_mm']
    }
    collision_rejected = false
    begin
      KitchenCrafter::LayoutRecipe.normalize(island_collision_recipe)
    rescue ArgumentError => error
      collision_rejected = error.message.include?('Island run I1 and module')
    end
    island_safe_recipe = KitchenCrafter::FreeformScene.deep_copy(migrated)
    island_safe_recipe['runs'] << {
      'id' => 'I1', 'kind' => 'island', 'origin_mm' => [0, 5_000],
      'direction' => [1, 0], 'room_facing_normal' => nil,
      'clear_length_mm' => 2_400,
      'embedded_recipe' => {
        'schema_id' => island_interface['schema_id'],
        'recipe_version' => island_interface['recipe_version']
      },
      'footprint_mm' => island_interface['footprint_mm'],
      'clearance_envelope_mm' => island_interface['clearance_envelope_mm']
    }
    safe_accepted = begin
      KitchenCrafter::LayoutRecipe.normalize(island_safe_recipe)
      true
    rescue ArgumentError
      false
    end
    summary['configurator_island_footprint_collision_rejected'] =
      collision_rejected && safe_accepted
    unless summary['configurator_island_footprint_collision_rejected']
      failures << 'Auto Layout did not reject an island footprint overlapping a manufactured module.'
    end

    oversized = KitchenCrafter::FreeformScene.deep_copy(scene)
    oversized['runs'].first['clear_length_mm'] =
      KitchenCrafter::FreeformScene::MAX_RUN_LENGTH_MM + 1
    begin
      KitchenCrafter::FreeformScene.parse(oversized)
      failures << 'Free Design accepted a run beyond its persisted safety ceiling.'
    rescue ArgumentError
      summary['configurator_freeform_limits_validated'] = true
    end

    { 'failures' => failures, 'summary' => summary }
  rescue StandardError => error
    {
      'failures' => [
        "The pure Configurator lifecycle check failed: #{error.class}: #{error.message}"
      ],
      'summary' => {
        'configurator_legacy_frame_right_handed' => false,
        'configurator_freeform_limits_validated' => false,
        'configurator_freeform_request_roundtrip' => false,
        'configurator_fixed_storage_canonicalized' => false,
        'configurator_drawer_geometry_validated' => false,
        'configurator_open_regions_canonicalized' => false,
        'configurator_base_storage_front_validated' => false,
        'configurator_base_blind_product_canonicalized' => false,
        'configurator_duplicate_freeform_run_ids_rejected' => false,
        'configurator_island_footprint_collision_rejected' => false
      }
    }
  end

  # This is deliberately plan-only. It exercises the automatic recommendation
  # that the Configurator receives, but never hands the recipe to LayoutBuilder,
  # never adds an entity to the model, and therefore cannot affect any of the
  # exact OpenCutList quantities below.
  def inspect_l_recommendation_plan
    planning = KitchenCrafter::PlanningRequest
    planner = KitchenCrafter::LayoutPlanner
    main_fridge_choices = inspect_main_fridge_choices(planning, planner)
    tall_cabinet_plans = inspect_tall_cabinet_plans(planning, planner)
    request = planning.normalize(
      'seed' => 42,
      'alignment_policy' => 'mirror_base_seams',
      'layout_preferences' => {
        'fridge_side' => 'left',
        'sink_gap' => 'one_cabinet',
        'oven_sink_gap' => 'one_cabinet',
        'feng_shui' => true
      },
      'runs' => [
        {
          'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
          'room_facing_normal_status' => 'user_confirmed'
        },
        {
          'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
          'room_facing_normal_status' => 'user_confirmed'
        }
      ]
    )
    recipe = planner.generate(request)
    base_front_plans = inspect_base_storage_front_plans(planning, planner, request)
    compact_wet_hot = inspect_compact_l_wet_hot_separator(planning, planner)
    summary = {
      'l_recommendation_plan_validated' => false,
      'l_recommendation_wall_module_counts' => {},
      'l_recommendation_max_wall_storage_width_mm' => 0.0,
      'l_recommendation_sink_corner_landing_mm' => 0.0,
      'l_recommendation_cooking_outer_landing_mm' => 0.0,
      'l_recommendation_wall_blind_v2_validated' => false,
      'l_compact_wet_hot_separator_validated' => false,
      'l_compact_wet_hot_separator_width_mm' => 0.0
    }
    failures = main_fridge_choices['failures'].dup
    summary.merge!(main_fridge_choices['summary'])
    failures.concat(tall_cabinet_plans['failures'])
    summary.merge!(tall_cabinet_plans['summary'])
    failures.concat(base_front_plans['failures'])
    summary.merge!(base_front_plans['summary'])
    failures.concat(compact_wet_hot['failures'])
    summary.merge!(compact_wet_hot['summary'])

    unless recipe['display_label'].to_s == 'l'
      failures << "The 3600 x 2400 recommendation is #{recipe['display_label'].inspect}, expected L."
    end

    modules = {}
    Array(recipe['modules']).each { |entry| modules[entry['id']] = entry }
    runs = Array(recipe['runs'])
    join = Array(recipe['joins']).detect do |entry|
      entry['type'].to_s == 'inside_corner'
    end
    if runs.length != 2 || join.nil?
      failures << 'The L recommendation does not contain two runs and one inside-corner join.'
      summary['l_recommendation_plan_validated'] = failures.empty?
      return { 'failures' => failures, 'summary' => summary }
    end

    wall_blind_plan = inspect_l_wall_blind_corner_plan(join, modules)
    failures.concat(wall_blind_plan['failures'])
    summary.merge!(wall_blind_plan['summary'])

    wall_counts = {}
    wall_storage_widths = []
    runs.each do |run|
      levels = run['levels'].is_a?(Hash) ? run['levels'] : {}
      wall = levels['wall'].is_a?(Hash) ? levels['wall'] : {}
      wall_ids = Array(wall['module_ids_start_to_end'])
      wall_counts[run['id']] = wall_ids.length
      if wall_ids.length < 2
        failures << "L run #{run['id']} has #{wall_ids.length} wall module(s); " \
                    'expected a segmented wing.'
      end
      wall_ids.each do |id|
        entry = modules[id]
        next unless entry && entry['kind'].to_s == 'storage'

        width = entry['width_mm'].to_f
        wall_storage_widths << width
        if width > 800.001
          failures << "L wall storage #{id} is #{width.round(2)} mm wide; " \
                      'automatic uppers may not exceed 800 mm.'
        end
      end
    end
    summary['l_recommendation_wall_module_counts'] = wall_counts
    summary['l_recommendation_max_wall_storage_width_mm'] =
      wall_storage_widths.empty? ? 0.0 : wall_storage_widths.max

    base_join = join['levels'].is_a?(Hash) ? join['levels']['base'] : nil
    owner_run_id = base_join.is_a?(Hash) ? base_join['owner_run_id'].to_s : ''
    long_run = runs.detect { |run| run['id'].to_s == owner_run_id }
    short_run = runs.detect { |run| run['id'].to_s != owner_run_id }
    if long_run.nil? || short_run.nil?
      failures << 'The L join does not identify one blind-corner owner and one perpendicular run.'
      summary['l_recommendation_plan_validated'] = failures.empty?
      return { 'failures' => failures, 'summary' => summary }
    end

    run_ends = join['run_ends'].is_a?(Hash) ? join['run_ends'] : {}
    long_modules = l_acceptance_base_modules(long_run, modules)
    # Long-leg contract is exterior -> corner.
    long_modules.reverse! if run_ends[long_run['id']].to_s == 'start'
    fridge_index = long_modules.index do |entry|
      entry['kind'].to_s == 'refrigeration'
    end
    sink_index = long_modules.index { |entry| entry['kind'].to_s == 'sink' }
    corner_index = long_modules.index do |entry|
      entry['kind'].to_s == 'blind_corner'
    end
    long_kinds = long_modules.map { |entry| entry['kind'].to_s }
    unless fridge_index == 0 && !sink_index.nil? &&
           corner_index == long_modules.length - 1
      failures << "Long L leg is #{long_kinds.join(' -> ')}; expected " \
                  'fridge -> landing -> sink -> prep -> blind_corner.'
    end
    if fridge_index && sink_index && sink_index > fridge_index
      buffer = long_modules[(fridge_index + 1)...sink_index] || []
      unless buffer.any? { |entry| entry['kind'].to_s == 'storage' }
        failures << 'The L recommendation has no storage cabinet between refrigerator and sink.'
      end
    else
      failures << 'The L recommendation cannot locate refrigerator before sink on the long leg.'
    end
    if sink_index && corner_index && corner_index > sink_index
      landing = long_modules[(sink_index + 1)...corner_index] || []
      sink_landing = l_acceptance_landing_width(landing)
      summary['l_recommendation_sink_corner_landing_mm'] = sink_landing
      if sink_landing < 457.0 - 0.001
        failures << "The sink-to-corner landing is #{sink_landing.round(2)} mm; " \
                    'expected at least 457 mm.'
      end
    else
      failures << 'The L recommendation cannot locate sink before the blind corner.'
    end

    short_modules = l_acceptance_base_modules(short_run, modules)
    # Short-leg contract is corner -> exterior.
    short_modules.reverse! if run_ends[short_run['id']].to_s == 'end'
    oven_index = short_modules.index do |entry|
      %w[oven hob].include?(entry['kind'].to_s)
    end
    short_kinds = short_modules.map { |entry| entry['kind'].to_s }
    if oven_index.nil?
      failures << "Short L leg is #{short_kinds.join(' -> ')} and contains no cooking module."
    else
      corner_buffer = short_modules[0...oven_index] || []
      unless corner_buffer.any? { |entry| entry['kind'].to_s == 'storage' }
        failures << 'The L recommendation has no storage cabinet between corner and oven.'
      end
      outer_landing = short_modules[(oven_index + 1)..-1] || []
      cooking_landing = l_acceptance_landing_width(outer_landing)
      summary['l_recommendation_cooking_outer_landing_mm'] = cooking_landing
      if cooking_landing < 305.0 - 0.001
        failures << "The exterior oven landing is #{cooking_landing.round(2)} mm; " \
                    'expected at least 305 mm.'
      end
    end

    summary['l_recommendation_plan_validated'] = failures.empty?
    { 'failures' => failures, 'summary' => summary }
  rescue StandardError => error
    {
      'failures' => [
        "The pure L recommendation check failed: #{error.class}: #{error.message}"
      ],
      'summary' => {
        'l_recommendation_plan_validated' => false,
        'l_recommendation_wall_blind_v2_validated' => false,
        'l_compact_wet_hot_separator_validated' => false,
        'l_compact_wet_hot_separator_width_mm' => 0.0
      }
    }
  end

  # Plan-only coverage for the Configurator's optional tall-cabinet controls.
  # The shipped default is omit. Explicit auto is intentionally strict:
  # 3,900 mm does not promote a unit, while 3,901 mm does. Include/omit are
  # explicit overrides, and the base oven remains the cooking work centre.
  def inspect_tall_cabinet_plans(planning, planner)
    failures = []
    summary = {
      'tall_auto_threshold_validated' => false,
      'tall_policy_types_validated' => false,
      'tall_base_work_center_validated' => false,
      'tall_terminal_bank_validated' => false
    }
    request_for = lambda do |length, preferences = {}|
      planning.normalize(
        'seed' => 1,
        'layout_preferences' => preferences,
        'runs' => [{
          'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => length,
          'room_facing_normal_status' => 'user_confirmed'
        }]
      )
    end
    extra_tall = lambda do |recipe|
      Array(recipe['modules']).select do |entry|
        entry['level'].to_s == 'tall' && entry['kind'].to_s != 'refrigeration'
      end
    end

    auto = { 'tall_cabinet_policy' => 'auto' }
    at_threshold = planner.generate(request_for.call(3900.0, auto))
    over_threshold = planner.generate(request_for.call(3901.0, auto))
    unless extra_tall.call(at_threshold).empty?
      failures << 'The explicit auto tall-cabinet rule triggered at exactly 3,900 mm.'
    end
    over = extra_tall.call(over_threshold)
    unless over.length == 1 && over.first['kind'].to_s == 'oven' &&
           over.first['front'].to_s == 'oven_micro' &&
           over.first['width_mm'].to_f == 600.0 &&
           over.first['occupies_levels'] == %w[base wall] &&
           over.first['drawers'].to_i == 2 && over.first['shelves'].to_i.zero?
      failures << 'The explicit auto policy did not promote one 600 mm oven/microwave tall unit above 3.9 m.'
    end
    summary['tall_auto_threshold_validated'] = failures.empty?

    omitted = planner.generate(
      request_for.call(5000.0, 'tall_cabinet_policy' => 'omit')
    )
    included = planner.generate(
      request_for.call(3000.0, 'tall_cabinet_policy' => 'include')
    )
    unless extra_tall.call(omitted).empty? && extra_tall.call(included).length == 1
      failures << 'Tall include/omit policies did not override the automatic threshold.'
    end

    type_ok = true
    %w[regular oven oven_micro].each do |type|
      recipe = planner.generate(
        request_for.call(3000.0, 'tall_cabinet_policy' => 'include',
                         'tall_cabinet_type' => type)
      )
      tall = extra_tall.call(recipe).first
      unless tall && tall['kind'].to_s == 'oven' &&
             tall['front'].to_s == 'oven_micro' &&
             tall['width_mm'].to_f == 600.0 &&
             tall['occupies_levels'] == %w[base wall] &&
             tall['drawers'].to_i == 2 && tall['shelves'].to_i.zero?
        type_ok = false
        failures << "Tall cabinet type #{type.inspect} did not produce its catalog family."
      end
      sink = Array(recipe['modules']).detect do |entry|
        entry['kind'].to_s == 'sink'
      end
      unless sink && sink['level'].to_s == 'base'
        type_ok = false
        failures << "Tall cabinet type #{type.inspect} moved the sink out of the base band."
      end
      centers = recipe['work_centers'].is_a?(Hash) ? recipe['work_centers'] : {}
      cooking_center = centers['cooking'].is_a?(Hash) ? centers['cooking'] : {}
      cooking_id = cooking_center['module_id']
      cooking = Array(recipe['modules']).detect do |entry|
        entry['id'].to_s == cooking_id.to_s
      end
      unless cooking && cooking['level'].to_s == 'base'
        type_ok = false
        failures << "Tall cabinet type #{type.inspect} replaced the base cooking work centre."
      end
    end
    summary['tall_policy_types_validated'] = failures.empty? && type_ok
    summary['tall_base_work_center_validated'] = type_ok

    terminal_ok = true
    %w[left right].each do |side|
      recipe = planner.generate(
        request_for.call(3901.0, 'fridge_side' => side,
                         'sink_gap' => 'adjacent',
                         'tall_cabinet_policy' => 'include')
      )
      entries_by_id = Array(recipe['modules']).each_with_object({}) do |entry, index|
        index[entry['id'].to_s] = entry
      end
      run = Array(recipe['runs']).first || {}
      base = (run['levels'] || {})['base'] || {}
      entries = Array(base['module_ids_start_to_end']).map do |id|
        entries_by_id[id.to_s]
      end
      entries.reverse! if side == 'right'
      tall_index = entries.index do |entry|
        entry && entry['level'].to_s == 'tall' &&
          entry['kind'].to_s != 'refrigeration'
      end
      prefix = tall_index.nil? ? [] : entries[0..tall_index]
      valid = !tall_index.nil? &&
              prefix.map { |entry| entry['kind'].to_s }.all? do |kind|
                %w[refrigeration filler storage oven].include?(kind)
              end &&
              prefix[0] && prefix[0]['kind'].to_s == 'refrigeration' &&
              prefix[0...tall_index].all? do |entry|
                entry['kind'].to_s == 'refrigeration' ||
                  entry['kind'].to_s == 'filler'
              end
      unless valid
        terminal_ok = false
        failures << "Tall cabinet placement for fridge side #{side.inspect} left the terminal bank."
      end
    end
    summary['tall_terminal_bank_validated'] = terminal_ok
    { 'failures' => failures, 'summary' => summary }
  rescue StandardError => error
    {
      'failures' => [
        "The pure tall-cabinet check failed: #{error.class}: #{error.message}"
      ],
      'summary' => {
        'tall_auto_threshold_validated' => false,
        'tall_policy_types_validated' => false,
        'tall_base_work_center_validated' => false,
        'tall_terminal_bank_validated' => false
      }
    }
  end

  # Regression for the compact L shown by the Configurator: the wet and hot
  # centres share one run, so an ordinary closed-front base-storage cabinet
  # must remain between them even when the preferred 600 mm preparation bay
  # does not fit. A filler, open interval, or appliance is not a separator.
  def inspect_compact_l_wet_hot_separator(planning, planner)
    request = planning.normalize(
      'seed' => 3,
      'alignment_policy' => 'mirror_base_seams',
      'layout_preferences' => {
        'fridge_side' => 'left',
        'sink_gap' => 'one_cabinet',
        'oven_sink_gap' => 'one_cabinet',
        'feng_shui' => true
      },
      'runs' => [
        {
          'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
          'room_facing_normal_status' => 'user_confirmed'
        },
        {
          'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
          'room_facing_normal_status' => 'user_confirmed'
        }
      ]
    )
    recipe = planner.generate(request)
    failures = []
    unless recipe['display_label'].to_s == 'l'
      failures << "The compact 3000 x 2400 recommendation is " \
                  "#{recipe['display_label'].inspect}, expected L."
    end

    modules = {}
    Array(recipe['modules']).each { |entry| modules[entry['id']] = entry }
    violations = KitchenCrafter::LayoutContract.
      same_run_sink_cooking_separator_violations(
        recipe['runs'], recipe['modules']
      )
    unless violations.empty?
      failures << 'The compact L recommendation violates the mandatory ' \
                  'same-run sink/cooking separator contract.'
    end

    pair_count = 0
    separator_widths = []
    compact_separator_shapes = []
    Array(recipe['runs']).each do |run|
      entries = l_acceptance_base_modules(run, modules)
      sink_indices = []
      cooking_indices = []
      entries.each_with_index do |entry, index|
        contract = KitchenCrafter::LayoutContract
        sink_indices << index if contract.base_sink_module?(entry)
        cooking_indices << index if contract.base_cooking_module?(entry)
      end
      sink_indices.each do |sink_index|
        cooking_indices.each do |cooking_index|
          pair_count += 1
          first, last = [sink_index, cooking_index].sort
          between = entries[(first + 1)...last] || []
          separators = between.select do |entry|
            KitchenCrafter::LayoutContract.
              sink_cooking_separator_module?(entry)
          end
          separator_widths.concat(
            separators.map { |entry| entry['width_mm'].to_f }
          )
          separators.each do |entry|
            next unless (entry['width_mm'].to_f - 200.0).abs <= 0.001

            compact_separator_shapes << [entry['front'].to_s,
                                         entry['drawers'].to_i,
                                         entry['shelves'].to_i]
          end
        end
      end
    end
    if pair_count.zero?
      failures << 'The compact L regression no longer places sink and cooking ' \
                  'on one run, so it does not exercise the reported case.'
    elsif separator_widths.empty?
      failures << 'The compact L recommendation has no real base-storage ' \
                  'cabinet between its sink and cooking module.'
    elsif separator_widths.min < 200.0 - 0.001
      failures << "The compact L wet/hot separator is " \
                  "#{separator_widths.min.round(2)} mm; expected at least 200 mm."
    end
    unless compact_separator_shapes.all? { |shape| shape == ['drawers', 1, 0] }
      failures << 'A 200 mm compact separator lost its one-drawer catalog identity.'
    end

    minimum_width = separator_widths.empty? ? 0.0 : separator_widths.min
    {
      'failures' => failures,
      'summary' => {
        'l_compact_wet_hot_separator_validated' => failures.empty?,
        'l_compact_wet_hot_separator_width_mm' => minimum_width
      }
    }
  rescue StandardError => error
    {
      'failures' => [
        "The compact L wet/hot check failed: #{error.class}: #{error.message}"
      ],
      'summary' => {
        'l_compact_wet_hot_separator_validated' => false,
        'l_compact_wet_hot_separator_width_mm' => 0.0
      }
    }
  end

  # The front preference must be presentation/manufacturing data on otherwise
  # identical ordinary base-storage modules. The fitted sink is the one
  # deliberate work-centre exception: Drawers uses its two-front sink variant,
  # while Doors and Drawer-over-door retain the dedicated sink door. Appliances,
  # fillers, structural corners, and wall/tall cabinets remain unchanged.
  def inspect_base_storage_front_plans(planning, planner, request)
    failures = []
    recipes = {}
    %w[drawers doors drawer_door].each do |choice|
      candidate = JSON.parse(JSON.generate(request))
      candidate['layout_preferences'] ||= {}
      candidate['layout_preferences']['base_storage_front'] = choice
      recipes[choice] = planner.generate(planning.normalize(candidate))
    end

    baseline_non_storage = nil
    counts = {}
    sink_fronts = {}
    recipes.each_pair do |choice, recipe|
      storage = Array(recipe['modules']).select do |entry|
        entry['level'].to_s == 'base' && entry['kind'].to_s == 'storage'
      end
      if storage.empty?
        failures << "The #{choice} base-front probe produced no ordinary base storage."
        next
      end
      counts[choice] = storage.length

      sinks = Array(recipe['modules']).select do |entry|
        entry['level'].to_s == 'base' && entry['kind'].to_s == 'sink'
      end
      if sinks.length != 1
        failures << "The #{choice} base-front probe produced #{sinks.length} fitted sinks; expected one."
      else
        sink = sinks.first
        sink_fronts[choice] = [sink['front'].to_s, sink['drawers'].to_i,
                               sink['shelves'].to_i]
        sink_valid = if choice == 'drawers'
                       sink['front'].to_s == 'drawers' &&
                         sink['drawers'].to_i == 2 &&
                         sink['shelves'].to_i.zero? && sink['rows'].nil?
                     else
                       sink['front'].to_s == 'door' &&
                         sink['drawers'].to_i.zero? &&
                         sink['shelves'].to_i.zero? && sink['rows'].nil?
                     end
        unless sink_valid
          failures << "The #{choice} base-front recipe did not realize its fitted-sink front contract."
        end
      end

      valid = case choice
              when 'drawers'
                storage.all? do |entry|
                  entry['front'].to_s == 'drawers' && entry['drawers'].to_i == 3 &&
                    entry['drawer_profile'].to_s ==
                      KitchenCrafter::LayoutRecipe::DRAWER_PROFILE_25_25_50
                end
              when 'doors'
                storage.all? do |entry|
                  entry['front'].to_s == 'door' && entry['drawers'].to_i.zero? &&
                    entry['shelves'].to_i == 1 && entry['rows'].nil?
                end
              else
                dims = recipe['build_settings']['resolved_dimensions']
                plinth = dims['plinth_height_mm'].to_f
                storage.all? do |entry|
                  rows = Array(entry['rows'])
                  total = rows.inject(0.0) { |sum, row| sum + row['height'].to_f }
                  entry['front'].to_s == 'custom' && entry['drawers'].to_i == 1 &&
                    rows.map { |row| row['type'].to_s } == %w[drawer door] &&
                    (rows.first['height'].to_f - 200.0).abs <= 0.001 &&
                    (total - (entry['height_mm'].to_f - plinth)).abs <= 0.001
                end
              end
      failures << "The #{choice} base-front recipe did not realize its declared front family." unless valid

      requested = recipe['provenance']['requested_layout_preferences'] || {}
      effective = recipe['provenance']['layout_preferences'] || {}
      unless requested['base_storage_front'].to_s == choice &&
             effective['base_storage_front'].to_s == choice
        failures << "The #{choice} base-front choice did not survive requested/effective provenance."
      end

      non_storage = Array(recipe['modules']).reject do |entry|
        entry['level'].to_s == 'base' &&
          %w[storage sink].include?(entry['kind'].to_s)
      end.map do |entry|
        [entry['id'].to_s, entry['level'].to_s, entry['kind'].to_s,
         entry['front'].to_s, entry['width_mm'].to_f]
      end.sort
      baseline_non_storage ||= non_storage
      unless non_storage == baseline_non_storage
        failures << "The #{choice} base-front choice changed a non-storage module."
      end
    end

    {
      'failures' => failures,
      'summary' => {
        'base_storage_front_plans_validated' => failures.empty?,
        'base_storage_front_module_counts' => counts,
        'base_storage_front_sink_variants' => sink_fronts
      }
    }
  rescue StandardError => error
    {
      'failures' => [
        "The base-storage front plan probe failed: #{error.class}: #{error.message}"
      ],
      'summary' => {
        'base_storage_front_plans_validated' => false,
        'base_storage_front_module_counts' => {},
        'base_storage_front_sink_variants' => {}
      }
    }
  end

  # The wall blind corner has three independent control dimensions: its owner
  # span, ordinary rear-placement depth, and perpendicular reservation. Pin all
  # of them in the same pure plan probe so a future refactor cannot silently
  # collapse 875/389/475 back into one overloaded width/depth pair.
  def inspect_l_wall_blind_corner_plan(join, modules)
    failures = []
    summary = {
      'l_recommendation_wall_blind_v2_validated' => false,
      'l_recommendation_wall_blind_profile' => nil,
      'l_recommendation_wall_blind_control_span_mm' => 0.0,
      'l_recommendation_wall_blind_body_depth_mm' => 0.0,
      'l_recommendation_wall_blind_projection_mm' => 0.0,
      'l_recommendation_wall_blind_frame_mm' => [],
      'l_recommendation_wall_blind_cover_cuts_mm' => []
    }
    levels = join['levels'].is_a?(Hash) ? join['levels'] : {}
    wall = levels['wall'].is_a?(Hash) ? levels['wall'] : {}
    corner = modules[wall['module_id']]
    unless corner.is_a?(Hash)
      failures << 'The L recommendation has no declared wall blind-corner module.'
      return { 'failures' => failures, 'summary' => summary }
    end

    expected_profile = 'wall_blind_corner_875_v2'
    unless corner['blind_profile'].to_s == expected_profile
      failures << "The L wall blind profile is #{corner['blind_profile'].inspect}; " \
                  "expected #{expected_profile}."
    end
    expected = {
      'width_mm' => 875.0,
      'depth_mm' => 389.0,
      'corner_projection_mm' => 475.0,
      'frame_width_mm' => 800.0,
      'system_depth_mm' => 370.0,
      'corner_setback_mm' => 75.0,
      'blind_door_width_mm' => 400.0,
      'cover_panel_stock_width_mm' => 620.0,
      'cover_panel_fixed_width_mm' => 398.0,
      'filler_depth_mm' => 85.0,
      'fitting_clearance_mm' => 1.0
    }
    expected.each do |key, value|
      actual = corner[key]
      next if !actual.nil? && (actual.to_f - value).abs <= 0.001

      failures << "The L wall blind #{key} is #{actual.inspect}; expected #{value} mm."
    end

    unless (wall['corner_side_mm'].to_f - 875.0).abs <= 0.001 &&
           (wall['corner_projection_mm'].to_f - 475.0).abs <= 0.001
      failures << 'The L join does not declare the 875 mm owner span and 475 mm projection.'
    end
    run_ids = Array(join['run_ids']).map { |id| id.to_s }
    owner = wall['owner_run_id'].to_s
    neighbor = (run_ids - [owner]).first
    takeoffs = wall['takeoff_mm'].is_a?(Hash) ? wall['takeoff_mm'] : {}
    unless !owner.empty? && neighbor &&
           takeoffs[owner].to_f.abs <= 0.001 &&
           (takeoffs[neighbor].to_f - 475.0).abs <= 0.001
      failures << 'The L wall join does not keep owner takeoff 0 and neighbor takeoff 475 mm.'
    end
    unless (corner['frame_width_mm'].to_f +
            corner['corner_setback_mm'].to_f - 875.0).abs <= 0.001
      failures << 'The L wall blind frame and setback do not total the 875 mm control span.'
    end
    unless (corner['depth_mm'].to_f + corner['filler_depth_mm'].to_f +
            corner['fitting_clearance_mm'].to_f - 475.0).abs <= 0.001
      failures << 'The L wall blind 389 + 85 + 1 mm interface does not total 475 mm.'
    end

    summary['l_recommendation_wall_blind_profile'] = corner['blind_profile'].to_s
    summary['l_recommendation_wall_blind_control_span_mm'] = corner['width_mm'].to_f
    summary['l_recommendation_wall_blind_body_depth_mm'] = corner['depth_mm'].to_f
    summary['l_recommendation_wall_blind_projection_mm'] =
      corner['corner_projection_mm'].to_f
    summary['l_recommendation_wall_blind_frame_mm'] = [
      corner['frame_width_mm'].to_f, corner['system_depth_mm'].to_f, 800.0
    ]
    summary['l_recommendation_wall_blind_cover_cuts_mm'] = [
      corner['filler_depth_mm'].to_f,
      corner['cover_panel_fixed_width_mm'].to_f
    ]
    summary['l_recommendation_wall_blind_v2_validated'] = failures.empty?
    { 'failures' => failures, 'summary' => summary }
  end

  # The planner choice is a product-level preference, while the double
  # integrated option is realized as two adjacent 600 mm hosts. Keep this
  # check pure so the live OpenCutList quantities remain focused on the
  # established product fixtures below.
  def inspect_main_fridge_choices(planning, planner)
    contract = KitchenCrafter::LayoutContract
    failures = []
    summary = {
      'main_fridge_choices_validated' => false,
      'main_fridge_choice_modules' => {}
    }
    runs = [
      { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 4200,
        'room_facing_normal_status' => 'user_confirmed' },
      { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 3000,
        'room_facing_normal_status' => 'user_confirmed' }
    ]

    contract::FRIDGE_MODEL_IDS.each do |model|
      request = planning.normalize(
        'seed' => 42,
        'alignment_policy' => 'mirror_base_seams',
        'layout_preferences' => {
          'fridge_model' => model,
          'fridge_side' => 'left',
          'sink_gap' => 'adjacent',
          'oven_sink_gap' => 'one_cabinet'
        },
        'runs' => runs
      )
      recipe = planner.generate(request)
      fridges = Array(recipe['modules']).select do |entry|
        entry['kind'].to_s == 'refrigeration'
      end
      spec = contract.fridge_model_spec(model)
      expected_count = (spec['module_count'] || 1).to_i
      expected_widths = [spec['module_width_mm'] || spec['width_mm']] * expected_count
      expected_fronts = [spec['front']] * expected_count
      actual_widths = fridges.map { |entry| entry['width_mm'].to_f }
      actual_fronts = fridges.map { |entry| entry['front'].to_s }
      actual_heights = fridges.map { |entry| entry['height_mm'].to_f }
      actual_depths = fridges.map { |entry| entry['depth_mm'].to_f }
      actual_hinges = fridges.map { |entry| entry['hinge'].to_s }
      if fridges.length != expected_count || actual_widths != expected_widths.map(&:to_f)
        failures << "Main fridge #{model} planned #{actual_widths.inspect}; " \
                    "expected #{expected_widths.inspect}."
      end
      if actual_fronts != expected_fronts
        failures << "Main fridge #{model} planned fronts #{actual_fronts.inspect}; " \
                    "expected #{expected_fronts.inspect}."
      end
      if spec['height_mm'] &&
         actual_heights != [spec['height_mm'].to_f] * expected_count
        failures << "Main fridge #{model} planned heights #{actual_heights.inspect}; " \
                    "expected #{[spec['height_mm'].to_f] * expected_count}."
      end
      if spec['depth_mm'] &&
         actual_depths != [spec['depth_mm'].to_f] * expected_count
        failures << "Main fridge #{model} planned depths #{actual_depths.inspect}; " \
                    "expected #{[spec['depth_mm'].to_f] * expected_count}."
      end
      if model == 'integrated_fridge_freezer_1200' && actual_hinges != %w[left right]
        failures << "Main fridge #{model} planned hinges #{actual_hinges.inspect}; " \
                    'expected the two adjacent units to hinge on their outside edges.'
      end
      if recipe['provenance']['layout_preferences']['fridge_model'].to_s != model
        failures << "Main fridge #{model} was not retained in recipe provenance."
      end
      summary['main_fridge_choice_modules'][model] = {
        'count' => fridges.length,
        'widths_mm' => actual_widths,
        'fronts' => actual_fronts,
        'hinges' => actual_hinges,
        'heights_mm' => actual_heights,
        'depths_mm' => actual_depths
      }
    end

    summary['main_fridge_choices_validated'] = failures.empty?
    { 'failures' => failures, 'summary' => summary }
  rescue StandardError => error
    {
      'failures' => [
        "The pure main-fridge choice check failed: #{error.class}: #{error.message}"
      ],
      'summary' => { 'main_fridge_choices_validated' => false }
    }
  end

  def l_acceptance_base_modules(run, modules)
    levels = run['levels'].is_a?(Hash) ? run['levels'] : {}
    base = levels['base'].is_a?(Hash) ? levels['base'] : {}
    Array(base['module_ids_start_to_end']).map { |id| modules[id] }.compact
  end

  def l_acceptance_landing_width(entries)
    supporting = %w[storage pantry open_shelf wine dishwasher waste filler]
    Array(entries).inject(0.0) do |total, entry|
      if entry['level'].to_s == 'base' && supporting.include?(entry['kind'].to_s)
        total + entry['width_mm'].to_f
      else
        total
      end
    end
  end

  def build_test_cabinets(model)
    builder = KitchenCrafter::Builder
    finish = builder.material(model, 'KCS MCP Front', '#d9d4ca')
    opts = acceptance_options('#d9d4ca').merge(
      countertop: true,
      left_side_panel: 'end',
      right_side_panel: 'cover',
      finish_panel_thickness: 19.0,
      upstand: true,
      upstand_height: 100.0,
      upstand_thickness: 20.0
    )
    spec = {
      category: 'Base',
      width: 600,
      height: 880,
      depth: 619,
      front: :door,
      name: 'KCS MCP OpenCutList Base'
    }

    instances = []
    2.times do |index|
      definition = builder.build(model, spec.dup, 'shaker', finish, opts.dup)
      raise "Cabinet #{index + 1} did not build." unless definition
      raise 'Expected refined Shaker profile.' unless
        builder::SHAKER_FACE_SCHEMA_VERSION >= 3 &&
        builder::SHAKER_BEVEL == 4 && builder::SHAKER_GAP == 0.3 &&
        builder::SHAKER_GAP_D == 0.6

      transformation = Geom::Transformation.translation(
        [index * 700.0 * builder::MM, 0, 0]
      )
      instance = model.entities.add_instance(definition, transformation)
      instance.name = "KCS MCP Cabinet #{index + 1}"
      instances << instance
    end
    instances
  end

  # The catalog blind-corner base is a deliberately separate probe from the
  # ordinary two-cabinet hinge fixture above. It exercises the original
  # 1270 x 880 x 619 mm Base envelope and the generic 50 mm filler/hidden-return
  # realization that the configurator and L planner share.
  def build_test_blind_corner(model)
    builder = KitchenCrafter::Builder
    finish = builder.material(model, 'KCS MCP Blind Corner Front', '#4b4d52')
    spec = {
      category: 'Base', width: 1270.0, height: 880.0, depth: 619.0,
      front: :blind, shelves: 1, name: 'Original blind-corner base'
    }
    opts = acceptance_options('#4b4d52').merge(
      shelves: 1, hinge: 'right', doors: 'single', base: 'plinth',
      countertop: false, plinth: true, panel_thickness: 19.0,
      front_thickness: 19.0, front_reveal: 2.0
    )
    definition = builder.build(model, spec, 'smooth', finish, opts)
    raise 'Original blind-corner base did not build.' unless definition

    instance = model.entities.add_instance(
      definition,
      Geom::Transformation.translation([2600.0 * builder::MM, 0, 0])
    )
    raise 'Original blind-corner base did not place.' unless instance

    instance.name = 'Original blind-corner base'
    instance
  end

  def inspect_blind_corner(instance)
    builder = KitchenCrafter::Builder
    failures = []
    definition = instance && instance.respond_to?(:definition) ? instance.definition : nil
    unless definition
      return {
        'failures' => ['Original blind-corner base has no component definition.'],
        'summary' => { 'blind_corner_validated' => false }
      }
    end

    expected = {
      'width' => 1270.0,
      'height' => 880.0,
      'depth' => 619.0,
      'front_thickness' => 19.0
    }
    expected.each do |key, value|
      actual = definition.get_attribute(builder::ADICT, key)
      if value.is_a?(String)
        failures << "Blind-corner attribute #{key} is #{actual.inspect}." unless
          actual.to_s == value
      elsif (actual.to_f - value.to_f).abs > 0.01
        failures << "Blind-corner attribute #{key} is #{actual.inspect}, expected #{value}."
      end
    end

    ['Corner Filler', 'Corner Filler Return', 'Blind Front'].each do |name|
      part = exact_named_descendant(instance, name)
      unless part.is_a?(Sketchup::ComponentInstance)
        failures << "Blind-corner #{name} is not a ComponentInstance manufacturing part."
      end
    end

    {
      'failures' => failures,
      'summary' => {
        'blind_corner_validated' => failures.empty?,
        'blind_corner_width_mm' => expected['width'],
        'blind_corner_depth_mm' => expected['depth'],
        'blind_corner_door_zone_mm' => 601.0
      }
    }
  end

  # Place both neutral drawer-over-door blind-corner interiors before the first
  # OpenCutList worker. The shelf cabinet is left-access and the pull-out cabinet
  # is right-access so the same run exercises both mirrored 600 mm front zones.
  def build_test_drawer_door_blind_corners(model)
    builder = KitchenCrafter::Builder
    finish = builder.material(
      model, 'KCS MCP Drawer-Door Blind Front', '#c9b89d'
    )
    variants = [
      {
        'profile' => builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE,
        'hinge' => 'left', 'access' => 'left',
        'interior' => 'adjustable_shelf', 'x' => 0.0
      },
      {
        'profile' => builder::BASE_BLIND_DRAWER_DOOR_PULLOUT_PROFILE,
        'hinge' => 'right', 'access' => 'right',
        'interior' => 'two_shelf_pullout', 'x' => 1500.0
      }
    ]

    variants.map do |variant|
      spec = {
        category: 'Base', kind: 'blind_corner', front: :blind,
        width: 1275.0, height: 880.0, depth: 675.0, plinth_h: 80.0,
        blind_profile: variant['profile'], blind_door_width: 600.0,
        system_depth: 600.0, body_depth: 665.0, rail_depth: 675.0,
        clearance_width: 75.0, drawers: 1,
        shelves: variant['interior'] == 'adjustable_shelf' ? 1 : 0,
        name: "KCS MCP Drawer-Door Blind #{variant['access'].capitalize}"
      }
      opts = acceptance_options('#c9b89d').merge(
        hinge: variant['hinge'], doors: 'single', base: 'plinth',
        plinth: true, countertop: false, open_preview: 0.0,
        panel_thickness: 18.0, front_thickness: 21.0,
        front_reveal: 2.0, shelves: spec[:shelves], drawers: 1
      )
      definition = builder.build(model, spec, 'smooth', finish, opts)
      raise "Drawer-door blind #{variant['access']} did not build." unless
        definition

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [variant['x'] * builder::MM, 1000.0 * builder::MM, 0]
        )
      )
      raise "Drawer-door blind #{variant['access']} did not place." unless
        instance

      instance.name = "KCS MCP Drawer-Door Blind #{variant['access'].capitalize}"
      variant.merge('instance' => instance)
    end
  end

  def build_test_drawer_door_blind_builtin(model)
    builder = KitchenCrafter::Builder
    finish = builder.material(
      model, 'KCS MCP Drawer-Door Blind Built-In Front', '#c9b89d'
    )
    spec = {
      category: 'Base', kind: 'blind_corner', front: :blind,
      width: 1275.0, height: 880.0, depth: 675.0, plinth_h: 80.0,
      blind_profile: builder::BASE_BLIND_DRAWER_DOOR_SHELF_PROFILE,
      drawers: 1, shelves: 1,
      name: 'KCS MCP Drawer-Door Blind Built-In Kick'
    }
    opts = acceptance_options('#c9b89d').merge(
      hinge: 'left', doors: 'single', base: 'builtin', plinth: true,
      countertop: false, open_preview: 0.0,
      panel_thickness: 18.0, front_thickness: 21.0,
      front_reveal: 2.0, shelves: 1, drawers: 1
    )
    definition = builder.build(model, spec, 'smooth', finish, opts)
    raise 'Drawer-door blind built-in kick did not build.' unless definition

    definition
  end

  def inspect_drawer_door_blind_builtin(definition)
    builder = KitchenCrafter::Builder
    failures = []
    if definition.nil?
      failures << 'Drawer-door blind built-in kick has no definition.'
    else
      if definition.respond_to?(:instances) && !definition.instances.empty?
        failures << 'Drawer-door blind built-in kick probe was placed in the model.'
      end
      carcass = direct_named_child(definition, 'Carcass')
      if carcass.nil?
        failures << 'Drawer-door blind built-in kick has no Carcass container.'
      else
        left = direct_named_child(carcass, 'Left Side')
        right = direct_named_child(carcass, 'Right Side')
        kick = direct_named_child(carcass, 'Kick Front')
        [left, right].each do |side|
          unless drawer_door_blind_panel_part?(side, builder)
            failures << 'Drawer-door blind built-in kick lost one L-shaped side panel.'
            next
          end
          points = descendant_face_points(side)
          ys = points.map { |point| point.y.to_f / builder::MM.to_f }
          zs = points.map { |point| point.z.to_f / builder::MM.to_f }
          # The local side profile must meet the rear edge of the 55 mm
          # recessed, 18 mm thick Kick Front after its 21 mm front-thickness
          # placement translation.
          kick_rear_y = builder::PLINTH_SET + builder::PLINTH_T
          expected_y = [21.0, kick_rear_y, 665.0]
          expected_z = [0.0, 80.0, 880.0]
          y_valid = expected_y.all? do |datum|
            ys.any? { |value| (value - datum).abs <= 0.05 }
          end
          z_valid = expected_z.all? do |datum|
            zs.any? { |value| (value - datum).abs <= 0.05 }
          end
          unless y_valid && z_valid
            failures << 'Drawer-door blind built-in side does not retain the ' \
                        '21/73/665 mm Y and 0/80/880 mm Z L-profile datums.'
          end
        end
        unless drawer_door_blind_panel_part?(kick, builder) &&
               drawer_door_blind_dimensions?(
                 kick, builder, [1275.0, 18.0, 80.0]
               )
          failures << 'Drawer-door blind built-in Kick Front is not a ' \
                      '1275 x 18 x 80 mm manufactured panel.'
        end
      end
      %w[Base Left\ Foot Right\ Foot].each do |name|
        if exact_named_descendant(definition, name)
          failures << "Drawer-door blind built-in retained a separate #{name}."
        end
      end
    end

    {
      'failures' => failures,
      'summary' => {
        'drawer_door_blind_builtin_live_validated' => failures.empty?
      }
    }
  rescue StandardError => error
    {
      'failures' => [
        "Drawer-door blind built-in inspection failed: " \
        "#{error.class}: #{error.message}"
      ],
      'summary' => { 'drawer_door_blind_builtin_live_validated' => false }
    }
  end

  # Validate the exact neutral product datums, its ordinary drawer/hinge
  # machinery, and the single purchased boundary around the pull-out fitting.
  # This inspector intentionally sees the first worker's rows: nested baskets
  # and linkage are presentation geometry and must never become BOM entries.
  def inspect_drawer_door_blind_corners(fixtures, cutlist)
    builder = KitchenCrafter::Builder
    failures = []
    profiles = []
    component_parts = 0
    operational_drawers = 0
    runner_pairs = 0
    hinges_total = 0
    access_origins = {}
    filler_definitions = []
    filler_return_definitions = []
    plinth_return_definitions = []
    mechanism_family = 'Blind Mechanism'
    suspension_rail_family = 'Blind Corner Rear Suspension Rail'
    mechanism_visuals = [
      'Upper Basket', 'Lower Basket', 'Upper Pull-Out Basket',
      'Lower Pull-Out Basket', 'Upper Articulated Arm',
      'Lower Articulated Arm', 'Blind Basket 1', 'Blind Basket 2'
    ]

    Array(fixtures).each_with_index do |fixture, index|
      instance = fixture['instance']
      definition = instance && instance.respond_to?(:definition) ?
        instance.definition : nil
      unless definition
        failures << "Drawer-door blind fixture #{index + 1} has no definition."
        next
      end

      profile = fixture['profile'].to_s
      profiles << profile
      expected_strings = {
        'category' => 'Base', 'kind' => 'blind_corner', 'front' => 'blind',
        'blind_profile' => profile,
        'blind_front_layout' => 'drawer_over_door',
        'blind_interior' => fixture['interior'].to_s
      }
      expected_numbers = {
        'width' => 1275.0, 'height' => 880.0, 'depth' => 675.0,
        'system_depth_mm' => 600.0, 'body_depth_mm' => 665.0,
        'rail_depth_mm' => 675.0, 'clearance_width_mm' => 75.0,
        'shelf_width_mm' => 1229.0, 'shelf_depth_mm' => 575.0,
        'blind_door_width' => 600.0, 'blind_access_width_mm' => 600.0,
        'blind_filler_gap_mm' => 50.0,
        'blind_filler_board_width_mm' => 70.0,
        'blind_fitting_clearance_mm' => 5.0,
        'blind_filler_return_depth_mm' => 71.0,
        'blind_drawer_row_height_mm' => 200.0,
        'blind_door_row_height_mm' => 600.0,
        'blind_geometry_revision' => 2.0
      }
      expected_strings.each do |key, expected|
        actual = definition.get_attribute(builder::ADICT, key)
        failures << "#{profile} attribute #{key} is #{actual.inspect}." unless
          actual.to_s == expected
      end
      expected_numbers.each do |key, expected|
        actual = definition.get_attribute(builder::ADICT, key)
        if (actual.to_f - expected).abs > 0.01
          failures << "#{profile} datum #{key} is #{actual.inspect}; " \
                      "expected #{expected}."
        end
      end
      builder::BASE_BLIND_DRAWER_DOOR_IDENTITY_ATTRIBUTE_KEYS.each do |key|
        [builder::ADICT, builder::LEGACY_ADICT].each do |dictionary|
          value = definition.get_attribute(dictionary, key)
          failures << "#{profile} retained #{dictionary}/#{key} identity." unless
            value.nil?
        end
      end
      physical_rear = definition.bounds.max.y.to_f / builder::MM.to_f
      physical_front = definition.bounds.min.y.to_f / builder::MM.to_f
      physical_width = definition.bounds.max.x.to_f / builder::MM.to_f
      physical_height = definition.bounds.max.z.to_f / builder::MM.to_f
      if (physical_rear - 675.0).abs > 0.05
        failures << "#{profile} physical rear datum is " \
                    "#{physical_rear.round(2)} mm; expected 675 mm."
      end
      if (physical_front + 50.0).abs > 0.05
        failures << "#{profile} physical filler return begins at " \
                    "Y #{physical_front.round(2)} mm; expected -50 mm."
      end
      unless (physical_width - 1275.0).abs <= 0.05 &&
             (physical_height - 880.0).abs <= 0.05
        failures << "#{profile} physical width/height maxima are " \
                    "#{physical_width.round(2)}/#{physical_height.round(2)} mm."
      end

      carcass = exact_named_descendant(instance, 'Carcass')
      unless carcass
        failures << "#{profile} has no Carcass container."
      else
        %w[Left\ Side Right\ Side Bottom Back].each do |name|
          part = direct_named_child(carcass, name)
          unless drawer_door_blind_panel_part?(part, builder)
            failures << "#{profile} #{name} is not a manufactured panel " \
                        'ComponentInstance.'
          else
            component_parts += 1
          end
        end
      end

      ['Blind Corner Drawer Divider', 'Corner Filler',
       'Corner Filler Return', 'Blind Corner Partition',
       'Blind Corner Blind Cover', 'Plinth Corner Return'].each do |name|
        part = exact_named_descendant(instance, name)
        unless drawer_door_blind_panel_part?(part, builder)
          failures << "#{profile} #{name} is not a manufactured panel " \
                      'ComponentInstance.'
        else
          component_parts += 1
        end
      end
      filler = exact_named_descendant(instance, 'Corner Filler')
      filler_return = exact_named_descendant(instance, 'Corner Filler Return')
      plinth_return = exact_named_descendant(instance, 'Plinth Corner Return')
      partition = exact_named_descendant(instance, 'Blind Corner Partition')
      blind_cover = exact_named_descendant(instance, 'Blind Corner Blind Cover')

      if filler && filler.respond_to?(:transformation)
        filler_xyz = drawer_door_blind_origin_mm(filler, builder)
        expected_filler_xyz = fixture['access'] == 'left' ?
          [600.0, 0.0, 82.0] : [605.0, 0.0, 82.0]
        unless drawer_door_blind_close_xyz?(filler_xyz, expected_filler_xyz) &&
               drawer_door_blind_dimensions?(
                 filler, builder, [70.0, 21.0, 798.0]
               )
          failures << "#{profile} corner filler is at " \
                      "#{filler_xyz.map { |value| value.round(2) }.inspect}; " \
                      "expected #{expected_filler_xyz.inspect} mm and " \
                      '70 x 21 x 798 mm.'
        end
        filler_definitions << filler.definition
      end
      if filler_return && filler_return.respond_to?(:transformation)
        return_xyz = drawer_door_blind_origin_mm(filler_return, builder)
        expected_return_xyz = fixture['access'] == 'left' ?
          [670.0, -50.0, 82.0] : [584.0, -50.0, 82.0]
        unless drawer_door_blind_close_xyz?(return_xyz, expected_return_xyz) &&
               drawer_door_blind_dimensions?(
                 filler_return, builder, [21.0, 71.0, 798.0]
               )
          failures << "#{profile} corner filler return is at " \
                      "#{return_xyz.map { |value| value.round(2) }.inspect}; " \
                      "expected #{expected_return_xyz.inspect} mm and " \
                      '21 x 71 x 798 mm.'
        end
        filler_return_definitions << filler_return.definition
      end
      if plinth_return && plinth_return.respond_to?(:transformation)
        plinth_xyz = drawer_door_blind_origin_mm(plinth_return, builder)
        expected_plinth_xyz = fixture['access'] == 'left' ?
          [706.0, -50.0, 0.0] : [551.0, -50.0, 0.0]
        unless drawer_door_blind_close_xyz?(plinth_xyz, expected_plinth_xyz) &&
               drawer_door_blind_dimensions?(
                 plinth_return, builder, [18.0, 105.0, 80.0]
               )
          failures << "#{profile} plinth corner return is at " \
                      "#{plinth_xyz.map { |value| value.round(2) }.inspect}; " \
                      "expected #{expected_plinth_xyz.inspect} mm and " \
                      '18 x 105 x 80 mm.'
        end
        plinth_return_definitions << plinth_return.definition
      end
      if partition && partition.respond_to?(:transformation)
        transition_x = partition.transformation.origin.x.to_f / builder::MM.to_f
        failures << "#{profile} 75 mm transition starts at #{transition_x.round(2)} mm." unless
          (transition_x - 600.0).abs <= 0.05
      end
      if blind_cover && blind_cover.respond_to?(:transformation)
        blind_origin = drawer_door_blind_origin_mm(blind_cover, builder)
        expected_blind_x = fixture['access'] == 'left' ? 675.0 : 0.0
        unless (blind_origin[0] - expected_blind_x).abs <= 0.05 &&
               (blind_origin[1] - 21.0).abs <= 0.05 &&
               (blind_origin[2] - 82.0).abs <= 0.05 &&
               drawer_door_blind_dimensions?(
                 blind_cover, builder, [600.0, 18.0, 796.0]
               )
          failures << "#{profile} blind cover does not mirror opposite its " \
                      '600 mm access zone at the recessed Y=21 mm datum.'
        end
      end

      suspension_rails = exact_named_descendants(
        instance, suspension_rail_family, []
      )
      if suspension_rails.length != 1 ||
         !drawer_door_blind_hardware_part?(suspension_rails.first, builder)
        failures << "#{profile} does not own one Hardware rear suspension rail."
      else
        rail = suspension_rails.first
        installed_depth = entity_attribute(
          rail, builder::ADICT, 'installed_depth_mm'
        ).to_f
        owner = rail.material.get_attribute(
          builder::ADICT, 'hardware_material_owner'
        ).to_s
        failures << "#{profile} rear rail installed depth is #{installed_depth}." unless
          (installed_depth - 675.0).abs <= 0.05
        failures << "#{profile} rear rail material owner is #{owner.inspect}." unless
          owner == 'blind_corner_suspension_rail'
        rail_y = rail.transformation.origin.y.to_f / builder::MM.to_f
        failures << "#{profile} rear rail starts at Y #{rail_y.round(2)} mm." unless
          (rail_y - 665.0).abs <= 0.05
      end

      drawers = exact_named_descendants(instance, 'Drawer 1', [])
      if drawers.length != 1 ||
         !drawers.first.is_a?(Sketchup::ComponentInstance)
        failures << "#{profile} has #{drawers.length} Drawer 1 instances; expected one."
      else
        drawer = drawers.first
        moving = direct_named_child(drawer, 'Moving Drawer')
        box = exact_named_descendant(drawer, 'Box')
        runners = exact_named_descendants(drawer, DRAWER_RUNNER_BOM_FAMILY, [])
        fronts = exact_named_descendants(drawer, 'Front', [])
        if moving.nil? || box.nil?
          failures << "#{profile} drawer is not operational."
        else
          operational_drawers += 1
        end
        unless runners.length == 1 &&
               drawer_door_blind_hardware_part?(runners.first, builder)
          failures << "#{profile} drawer does not own one Hardware runner pair."
        else
          runner_pairs += 1
        end
        unless fronts.length == 1 &&
               drawer_door_blind_panel_part?(fronts.first, builder) &&
               drawer_door_blind_dimensions?(fronts.first, builder,
                                              [596.0, 196.0, 21.0])
          failures << "#{profile} drawer front is not a 596 x 196 x 21 mm " \
                      'manufactured panel.'
        else
          component_parts += 1
        end
        if box
          box_panels = direct_children(box).select do |child|
            drawer_door_blind_panel_part?(child, builder)
          end
          if box_panels.length < 4
            failures << "#{profile} drawer box has only #{box_panels.length} " \
                        'manufactured panel leaves.'
          else
            component_parts += box_panels.length
          end
        end

        drawer_origin = drawer.transformation.origin.x.to_f / builder::MM.to_f
        drawer_z = drawer.transformation.origin.z.to_f / builder::MM.to_f
        expected_drawer_x = fixture['access'] == 'left' ? 2.0 : 677.0
        if (drawer_origin - expected_drawer_x).abs > 0.05
          failures << "#{profile} drawer access origin is " \
                      "#{drawer_origin.round(2)} mm; expected " \
                      "#{expected_drawer_x} mm."
        end
        failures << "#{profile} drawer row starts at Z #{drawer_z.round(2)} mm." unless
          (drawer_z - 682.0).abs <= 0.05
        access_origins["#{fixture['access']}_drawer"] = drawer_origin.round(2)
      end

      door_name = fixture['access'] == 'left' ? 'Door L' : 'Door R'
      doors = exact_named_descendants(instance, door_name, [])
      if doors.length != 1 ||
         !doors.first.is_a?(Sketchup::ComponentInstance)
        failures << "#{profile} has #{doors.length} #{door_name} instances; expected one."
      else
        door = doors.first
        leaves = exact_named_descendants(door, 'Leaf', [])
        unless leaves.length == 1 &&
               drawer_door_blind_panel_part?(leaves.first, builder) &&
               drawer_door_blind_dimensions?(leaves.first, builder,
                                              [596.0, 596.0, 21.0])
          failures << "#{profile} lower door leaf is not a 596 x 596 x 21 mm " \
                      'manufactured panel.'
        else
          component_parts += 1
        end
        door_hinges = exact_named_descendants(door, CONCEALED_HINGE_BOM_FAMILY, [])
        valid_hinges = door_hinges.select do |hinge|
          drawer_door_blind_hardware_part?(hinge, builder)
        end
        unless door_hinges.length == 2 && valid_hinges.length == 2
          failures << "#{profile} lower door has #{valid_hinges.length} valid " \
                      'concealed hinges; expected two.'
        end
        hinges_total += valid_hinges.length

        door_origin = door.transformation.origin.x.to_f / builder::MM.to_f
        door_z = door.transformation.origin.z.to_f / builder::MM.to_f
        expected_door_x = fixture['access'] == 'left' ? 2.0 : 1273.0
        if (door_origin - expected_door_x).abs > 0.05
          failures << "#{profile} door hinge origin is " \
                    "#{door_origin.round(2)} mm; expected #{expected_door_x} mm."
        end
        failures << "#{profile} door row starts at Z #{door_z.round(2)} mm." unless
          (door_z - 82.0).abs <= 0.05
        access_origins["#{fixture['access']}_door"] = door_origin.round(2)
      end

      shelf = exact_named_descendant(instance, 'Blind Corner Adjustable Shelf')
      mechanism = exact_named_descendant(instance, mechanism_family)
      if fixture['interior'] == 'adjustable_shelf'
        unless drawer_door_blind_panel_part?(shelf, builder) &&
               entity_attribute(shelf, builder::ADICT, 'part_width').to_f == 1229.0 &&
               entity_attribute(shelf, builder::ADICT, 'part_depth').to_f == 575.0 &&
               entity_attribute(shelf, builder::ADICT, 'part_height').to_f == 18.0
          failures << "#{profile} does not own the 1229 x 575 x 18 mm shelf panel."
        else
          component_parts += 1
          shelf_origin = shelf.transformation.origin
          shelf_xyz = [shelf_origin.x, shelf_origin.y, shelf_origin.z].map do |value|
            value.to_f / builder::MM.to_f
          end
          expected_shelf_xyz = [23.0, 39.0, 471.0]
          shelf_position_valid = shelf_xyz.each_with_index.all? do |value, coordinate|
            (value - expected_shelf_xyz[coordinate]).abs <= 0.05
          end
          unless shelf_position_valid
            failures << "#{profile} shelf origin is " \
                        "#{shelf_xyz.map { |value| value.round(2) }.inspect}."
          end
        end
        failures << "#{profile} unexpectedly owns a pull-out mechanism." if mechanism
      else
        failures << "#{profile} unexpectedly owns an adjustable shelf." if shelf
        unless drawer_door_blind_hardware_part?(mechanism, builder)
          failures << "#{profile} pull-out is not one Hardware ComponentInstance."
        else
          {
            'mechanism' => 'articulated_blind_corner_pullout',
            'interior_variant' => 'two_shelf_pullout',
            'shelf_count' => 2
          }.each do |key, expected|
            actual = entity_attribute(mechanism, builder::ADICT, key)
            matches = expected.is_a?(Numeric) ? actual.to_i == expected :
              actual.to_s == expected
            failures << "#{profile} pull-out #{key} is #{actual.inspect}." unless
              matches
          end
          material = mechanism.material
          owner = material && material.respond_to?(:get_attribute) ?
            material.get_attribute(
              builder::ADICT, 'hardware_material_owner'
            ).to_s : ''
          failures << "#{profile} pull-out material owner is #{owner.inspect}." unless
            owner == 'blind_corner_pullout_mechanism'
          origin = mechanism.transformation.origin
          origin_xyz = [origin.x, origin.y, origin.z].map do |value|
            value.to_f / builder::MM.to_f
          end
          expected_origin = [38.0, 63.0, 80.0]
          origin_valid = origin_xyz.each_with_index.all? do |value, coordinate|
            (value - expected_origin[coordinate]).abs <= 0.05
          end
          unless origin_valid
            failures << "#{profile} pull-out outer origin is " \
                        "#{origin_xyz.map { |value| value.round(2) }.inspect}; " \
                        "expected #{expected_origin.inspect} mm."
          end
          origin_revision = entity_attribute(
            mechanism, builder::ADICT, 'mechanism_origin_revision'
          ).to_i
          unless origin_revision ==
                 builder::BASE_BLIND_DRAWER_DOOR_MECHANISM_ORIGIN_REVISION
            failures << "#{profile} pull-out origin revision is " \
                        "#{origin_revision}."
          end
          local_bounds = mechanism.definition.bounds
          local_min_x = local_bounds.min.x.to_f / builder::MM.to_f
          local_min_z = local_bounds.min.z.to_f / builder::MM.to_f
          local_max_z = local_bounds.max.z.to_f / builder::MM.to_f
          unless local_min_x >= -5.0 && local_min_x <= 0.05 &&
                 (local_min_z - 145.0).abs <= 0.05 &&
                 local_max_z >= 585.0 && local_max_z <= 590.0
            failures << "#{profile} pull-out local definition bounds begin/end " \
                        "at X/Z #{local_min_x.round(2)}/" \
                        "#{local_min_z.round(2)}..#{local_max_z.round(2)} mm."
          end
          nested_parts = manufacturing_leaf_paths(mechanism)
          unless nested_parts.empty?
            failures << "#{profile} pull-out contains nested manufacturing " \
                        "boundaries: #{nested_parts.map { |item| item['path'].join(' > ') }.join(', ')}."
          end
          mechanism_children = direct_children(mechanism)
          basket_count = mechanism_children.count do |child|
            child.respond_to?(:name) && child.name.to_s =~ /Basket/
          end
          visual_group_count = mechanism_children.count do |child|
            child.is_a?(Sketchup::Group)
          end
          failures << "#{profile} pull-out has #{basket_count} basket visuals; expected two." unless
            basket_count == 2
          failures << "#{profile} pull-out has only #{visual_group_count} " \
                      'presentation groups; expected two baskets and two arms.' unless
            visual_group_count >= 4
        end
      end
    end

    {
      'corner filler' => filler_definitions,
      'corner filler return' => filler_return_definitions,
      'plinth corner return' => plinth_return_definitions
    }.each do |label, definitions|
      unless definitions.length == 2 &&
             definitions.uniq.length == 1
        failures << "The two drawer-door blind profiles do not share one " \
                    "#{label} definition across opposite hands."
      end
    end

    rows = cutlist_rows(cutlist)
    filler_material_prefix = 'KCS MCP Drawer-Door Blind Front'
    filler_rows = cutlist_family_rows(rows, 'Corner Filler').select do |row|
      row['material'].start_with?(filler_material_prefix)
    end
    filler_quantity = filler_rows.inject(0) do |total, row|
      total + row['count'].to_i
    end
    unless filler_rows.length == 1 && filler_quantity == 2 &&
           filler_rows.first['material_type'] == SHEET_GOOD
      failures << 'The two 70 mm drawer-door blind corner fillers did not ' \
                  'aggregate into one Sheet Good row at quantity 2.'
    end
    filler_return_rows = cutlist_family_rows(
      rows, 'Corner Filler Return'
    ).select do |row|
      row['material'].start_with?(filler_material_prefix)
    end
    filler_return_quantity = filler_return_rows.inject(0) do |total, row|
      total + row['count'].to_i
    end
    unless filler_return_rows.length == 1 &&
           filler_return_quantity == 2 &&
           filler_return_rows.first['material_type'] == SHEET_GOOD
      failures << 'The two 50 mm drawer-door blind filler returns did not ' \
                  'aggregate into one Sheet Good row at quantity 2.'
    end
    plinth_return_rows = cutlist_family_rows(
      rows, 'Plinth Corner Return'
    ).select do |row|
      row['material'].start_with?(filler_material_prefix)
    end
    plinth_return_quantity = plinth_return_rows.inject(0) do |total, row|
      total + row['count'].to_i
    end
    unless plinth_return_rows.length == 1 &&
           plinth_return_quantity == 2 &&
           plinth_return_rows.first['material_type'] == SHEET_GOOD
      failures << 'The two drawer-door blind plinth returns did not ' \
                  'aggregate into one Sheet Good row at quantity 2.'
    end
    mechanism_rows = cutlist_family_rows(rows, mechanism_family)
    mechanism_quantity = mechanism_rows.inject(0) do |total, row|
      total + row['count'].to_i
    end
    unless mechanism_rows.length == 1 && mechanism_quantity == 1 &&
           mechanism_rows.first['material_type'] == HARDWARE &&
           mechanism_rows.first['material'].start_with?('Corner Mechanism Steel')
      failures << 'The two-shelf blind pull-out is not exactly one Hardware ' \
                  'OpenCutList boundary.'
    end
    suspension_rows = cutlist_family_rows(rows, suspension_rail_family)
    suspension_quantity = suspension_rows.inject(0) do |total, row|
      total + row['count'].to_i
    end
    unless suspension_rows.length == 1 && suspension_quantity == 2 &&
           suspension_rows.first['material_type'] == HARDWARE &&
           suspension_rows.first['material'].start_with?(
             'Kitchen Crafter Hardware - Blind Corner Suspension Rail'
           )
      failures << 'The two blind-corner rear rails did not aggregate into one ' \
                  'Hardware OpenCutList row at quantity 2.'
    end
    internal_rows = rows.select do |row|
      mechanism_visuals.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end
    end
    unless internal_rows.empty?
      failures << 'Blind pull-out basket/arm visuals leaked into OpenCutList: ' \
                  "#{internal_rows.map { |row| row['name'] }.join(', ')}."
    end

    {
      'failures' => failures,
      'summary' => {
        'drawer_door_blind_live_validated' => failures.empty?,
        'drawer_door_blind_profiles' => profiles,
        'drawer_door_blind_component_parts' => component_parts,
        'drawer_door_blind_operational_drawers' => operational_drawers,
        'drawer_door_blind_runner_pairs' => runner_pairs,
        'drawer_door_blind_concealed_hinges' => hinges_total,
        'drawer_door_blind_access_origins_mm' => access_origins,
        'drawer_door_blind_filler_quantity' => filler_quantity,
        'drawer_door_blind_filler_return_quantity' =>
          filler_return_quantity,
        'drawer_door_blind_plinth_return_quantity' =>
          plinth_return_quantity,
        'drawer_door_blind_pullout_hardware_quantity' => mechanism_quantity,
        'drawer_door_blind_suspension_rail_quantity' => suspension_quantity,
        'drawer_door_blind_pullout_internal_rows' => internal_rows.length
      }
    }
  rescue StandardError => error
    {
      'failures' => [
        "Drawer-door blind live inspection failed: #{error.class}: #{error.message}"
      ],
      'summary' => { 'drawer_door_blind_live_validated' => false }
    }
  end

  def drawer_door_blind_panel_part?(entity, builder)
    entity.is_a?(Sketchup::ComponentInstance) &&
      entity.definition.get_attribute(builder::ADICT, 'part') &&
      entity.definition.get_attribute(builder::ADICT, 'part_kind').to_s == 'panel'
  end

  def drawer_door_blind_hardware_part?(entity, builder)
    return false unless entity.is_a?(Sketchup::ComponentInstance)
    return false unless entity.definition.get_attribute(builder::ADICT, 'part')
    return false unless
      entity.definition.get_attribute(builder::ADICT, 'part_kind').to_s == 'hardware'

    material = entity.material
    material && material.respond_to?(:get_attribute) &&
      material.get_attribute(builder::OCL_DICT, 'type').to_i == HARDWARE
  end

  def drawer_door_blind_origin_mm(entity, builder)
    origin = entity.transformation.origin
    [origin.x, origin.y, origin.z].map do |value|
      value.to_f / builder::MM.to_f
    end
  end

  def drawer_door_blind_close_xyz?(actual, expected)
    actual.each_with_index.all? do |value, index|
      (value.to_f - expected[index].to_f).abs <= 0.05
    end
  end

  def drawer_door_blind_dimensions?(entity, builder, expected)
    return false unless entity && entity.respond_to?(:definition)

    bounds = entity.definition.bounds
    actual = [bounds.width, bounds.height, bounds.depth].map do |value|
      (value.to_f / builder::MM.to_f).round(2)
    end.sort
    wanted = Array(expected).map { |value| value.to_f.round(2) }.sort
    actual.each_with_index.all? do |value, index|
      (value - wanted[index]).abs <= 0.05
    end
  end

  # Build both hands as unplaced definitions after the two cut-list workers have
  # completed. This makes the durable wall family available for real SketchUp
  # hierarchy/bounds inspection without adding instances to either exact BOM
  # snapshot above.
  def build_test_wall_blind_corner_875(model)
    builder = KitchenCrafter::Builder
    finish = builder.material(
      model, 'KCS MCP Wall Blind Corner V2 Front', '#d6d1c7'
    )
    base_spec = {
      category: 'Wall', kind: 'blind_corner', wall: true,
      width: 875.0, height: 800.0, depth: 389.0,
      front: :blind, shelves: 3,
      product_model: '875 mm Wall Blind-Corner Assembly',
      blind_profile: 'wall_blind_corner_875_v2',
      system_depth: 370.0, corner_projection: 475.0
    }

    [300.0, 400.0].each_with_object([]) do |door_width, fixtures|
      %w[left right].each do |hand|
        spec = base_spec.dup
        spec[:blind_door_width] = door_width
        spec[:name] =
          "KCS MCP Wall Blind Corner V2 #{door_width.to_i} #{hand.capitalize}"
        opts = acceptance_options('#d6d1c7').merge(
          shelves: 3, hinge: hand, doors: 'single', base: 'builtin',
          countertop: false, plinth: false,
          panel_thickness: 19.0, front_thickness: 19.0,
          front_reveal: 2.0, wall_corner_neighbor_depth: 389.0
        )
        definition = builder.build(model, spec, 'smooth', finish, opts)
        unless definition
          detail = builder.respond_to?(:last_build_error) ?
                     builder.last_build_error.to_s : ''
          raise "Wall blind-corner v2 #{door_width.to_i} #{hand} hand " \
                "did not build. #{detail}"
        end

        fixtures << {
          'hand' => hand, 'door_width' => door_width,
          'cover_width' => 800.0 - door_width - 2.0,
          'definition' => definition
        }
      end
    end
  end

  def inspect_wall_blind_corner_875(fixtures)
    builder = KitchenCrafter::Builder
    failures = []
    summary = {
      'wall_blind_corner_875_live_validated' => false,
      'wall_blind_corner_875_hands' => [],
      'wall_blind_corner_875_definitions' => 0,
      'wall_blind_corner_875_component_parts' => 0,
      'wall_blind_corner_875_frame_mm' => [800.0, 370.0, 800.0],
      'wall_blind_corner_875_cover_cuts_mm' => [85.0, 398.0, 498.0]
    }
    fixtures = Array(fixtures)
    variants = fixtures.map do |fixture|
      "#{fixture['door_width'].to_i}:#{fixture['hand']}"
    end.sort
    expected_variants = %w[300:left 300:right 400:left 400:right]
    unless fixtures.length == 4 && variants == expected_variants
      failures << "Wall blind-corner live probe variants are #{variants.inspect}; " \
                  "expected #{expected_variants.inspect}."
    end

    fixed_definitions = Hash.new { |hash, key| hash[key] = [] }
    filler_definitions = []
    component_parts = 0
    fixtures.each do |fixture|
      hand = fixture['hand'].to_s
      door_width = fixture['door_width'].to_f
      cover_width = fixture['cover_width'].to_f
      definition = fixture['definition']
      unless definition && definition.respond_to?(:entities)
        failures << "Wall blind-corner #{hand} hand has no definition."
        next
      end

      expected_strings = {
        'category' => 'Wall',
        'kind' => 'blind_corner',
        'front' => 'blind',
        'product_model' => '875 mm Wall Blind-Corner Assembly',
        'blind_profile' => 'wall_blind_corner_875_v2',
        'hinge' => hand
      }
      expected_strings.each do |key, expected|
        actual = definition.get_attribute(builder::ADICT, key)
        next if actual.to_s == expected

        failures << "Wall blind-corner #{hand} #{key} is #{actual.inspect}; " \
                    "expected #{expected.inspect}."
      end
      unless definition.get_attribute(builder::ADICT, 'wall') == true
        failures << "Wall blind-corner #{hand} is not stamped as a wall cabinet."
      end

      expected_numbers = {
        'width' => 875.0,
        'height' => 800.0,
        'depth' => 389.0,
        'blind_door_width' => door_width,
        'system_depth_mm' => 370.0,
        'corner_projection_mm' => 475.0,
        'wall_blind_geometry_revision' => 1.0,
        'corner_control_span_mm' => 875.0,
        'corner_frame_width_mm' => 800.0,
        'corner_setback_mm' => 75.0,
        'corner_frame_system_depth_mm' => 370.0,
        'corner_finished_depth_mm' => 389.0,
        'corner_interface_zone_mm' => 86.0,
        'corner_filler_depth_mm' => 85.0,
        'corner_fitting_clearance_mm' => 1.0,
        'cover_panel_stock_width_mm' => 620.0,
        'cover_panel_fixed_cut_width_mm' => cover_width
      }
      expected_numbers.each do |key, expected|
        actual = definition.get_attribute(builder::ADICT, key)
        next if !actual.nil? && (actual.to_f - expected).abs <= 0.01

        failures << "Wall blind-corner #{hand} #{key} is #{actual.inspect}; " \
                    "expected #{expected} mm."
      end

      frames = exact_named_descendants(
        definition, '800 mm Wall Blind Frame', []
      )
      if frames.length != 1 || !frames.first.is_a?(Sketchup::Group)
        failures << "Wall blind-corner #{hand} has #{frames.length} named " \
                    '800 mm frame organizer(s); expected one Group.'
      end
      frame = frames.first
      fixed_cover = exact_named_descendant(
        definition, "Wall Blind Fixed Cover #{cover_width.to_i} mm"
      )
      filler = exact_named_descendant(
        definition, 'Wall Blind Perpendicular Filler 85 mm'
      )

      expected_parts = [
        [fixed_cover, 'fixed cover', [cover_width, 16.0, 800.0], cover_width],
        [filler, 'perpendicular filler', [16.0, 85.0, 800.0], 85.0]
      ]
      part_bounds = {}
      expected_parts.each do |entry|
        part, label, expected_dimensions, expected_cut = entry
        unless part.is_a?(Sketchup::ComponentInstance)
          failures << "Wall blind-corner #{hand} #{label} is not a " \
                      'ComponentInstance manufacturing part.'
          next
        end

        component_parts += 1
        part_definition = part.definition
        unless part_definition.get_attribute(builder::ADICT, 'part') &&
               part_definition.get_attribute(builder::ADICT, 'part_kind').to_s == 'panel'
          failures << "Wall blind-corner #{hand} #{label} is not stamped as " \
                      'a panel manufacturing leaf.'
        end
        stock = entity_attribute(part, builder::ADICT, 'source_stock_width_mm')
        cut = entity_attribute(part, builder::ADICT, 'installed_cut_width_mm')
        unless (stock.to_f - 620.0).abs <= 0.01 &&
               (cut.to_f - expected_cut).abs <= 0.01
          failures << "Wall blind-corner #{hand} #{label} stock/cut is " \
                      "#{stock.inspect}/#{cut.inspect}; expected 620/#{expected_cut} mm."
        end
        bounds = transformed_definition_bounds_mm(
          part, Geom::Transformation.new, builder
        )
        part_bounds[label] = bounds
        dimensions = wall_blind_bounds_dimensions_mm(bounds)
        unless wall_blind_dimensions_match?(dimensions, expected_dimensions)
          failures << "Wall blind-corner #{hand} #{label} bounds are " \
                      "#{dimensions.inspect}; expected #{expected_dimensions.inspect} mm."
        end
      end

      if filler.is_a?(Sketchup::ComponentInstance)
        clearance = entity_attribute(
          filler, builder::ADICT, 'fitting_clearance_mm'
        )
        unless (clearance.to_f - 1.0).abs <= 0.01
          failures << "Wall blind-corner #{hand} filler clearance is " \
                      "#{clearance.inspect}; expected 1 mm."
        end
      end

      fixed_definitions[door_width.to_i] << fixed_cover.definition if
        fixed_cover.is_a?(Sketchup::ComponentInstance)
      filler_definitions << filler.definition if
        filler.is_a?(Sketchup::ComponentInstance)

      expected_origins = if hand == 'right'
                           {
                             'frame' => [75.0, 0.0, 0.0],
                             'fixed cover' => [75.0, 0.0, 0.0],
                             'perpendicular filler' => [373.0, -85.0, 0.0]
                           }
                         else
                           {
                             'frame' => [0.0, 0.0, 0.0],
                             'fixed cover' => [door_width + 2.0, 0.0, 0.0],
                             'perpendicular filler' => [486.0, -85.0, 0.0]
                           }
                         end
      {
        'frame' => frame,
        'fixed cover' => fixed_cover,
        'perpendicular filler' => filler
      }.each do |label, entity|
        next unless entity && entity.respond_to?(:transformation)

        origin = wall_blind_origin_mm(entity, builder)
        expected_origin = expected_origins[label]
        unless wall_blind_dimensions_match?(origin, expected_origin)
          failures << "Wall blind-corner #{hand} #{label} origin is " \
                      "#{origin.inspect}; expected #{expected_origin.inspect} mm."
        end
      end

      if frame
        frame_bounds = transformed_definition_bounds_mm(
          frame, Geom::Transformation.new, builder
        )
        frame_dimensions = wall_blind_bounds_dimensions_mm(frame_bounds)
        unless wall_blind_dimensions_match?(
          frame_dimensions, [800.0, 370.0, 800.0]
        )
          failures << "Wall blind-corner #{hand} frame bounds are " \
                      "#{frame_dimensions.inspect}; expected [800, 370, 800] mm."
        end
        filler_bounds = part_bounds['perpendicular filler']
        if frame_bounds && filler_bounds
          body_rear = frame_bounds['max'][1]
          filler_front = filler_bounds['min'][1]
          physical_projection = body_rear - filler_front
          unless (body_rear - 389.0).abs <= 0.01 &&
                 (physical_projection - 474.0).abs <= 0.01 &&
                 (physical_projection + 1.0 - 475.0).abs <= 0.01
            failures << "Wall blind-corner #{hand} rear/interface datums are " \
                        "#{body_rear.round(2)}/#{physical_projection.round(2)} mm; " \
                        'expected 389 mm rear, 474 mm physical, and 475 mm with clearance.'
          end
        end
      end
    end

    fixed_definitions.each do |door_width, definitions|
      if definitions.length == 2 && definitions.uniq.length != 1
        failures << "Opposite-hand #{door_width} mm fixed covers do not " \
                    'share one manufacturing definition.'
      end
    end
    if filler_definitions.length == 4 && filler_definitions.uniq.length != 1
      failures << 'Wall blind variants do not share one filler definition.'
    end

    summary['wall_blind_corner_875_hands'] = variants
    summary['wall_blind_corner_875_definitions'] = fixtures.length
    summary['wall_blind_corner_875_component_parts'] = component_parts
    summary['wall_blind_corner_875_live_validated'] = failures.empty?
    { 'failures' => failures, 'summary' => summary }
  rescue StandardError => error
    {
      'failures' => [
        "The live wall blind-corner v2 check failed: #{error.class}: #{error.message}"
      ],
      'summary' => { 'wall_blind_corner_875_live_validated' => false }
    }
  end

  def wall_blind_bounds_dimensions_mm(bounds)
    return nil unless bounds && bounds['min'] && bounds['max']

    (0..2).map do |index|
      (bounds['max'][index] - bounds['min'][index]).round(3)
    end
  end

  def wall_blind_origin_mm(entity, builder)
    origin = entity.transformation.origin
    unit = builder::MM.to_f
    [origin.x.to_f / unit, origin.y.to_f / unit, origin.z.to_f / unit]
  end

  def wall_blind_dimensions_match?(actual, expected, tolerance = 0.05)
    return false unless actual && expected && actual.length == expected.length

    actual.each_with_index.all? do |value, index|
      (value.to_f - expected[index].to_f).abs <= tolerance
    end
  end

  # Equivalent manufactured parts must keep their definition geometry at a
  # stable local origin. Installation height, door hand, and mounting position
  # belong to ComponentInstance transformations and must not split OCL rows.
  # The probe definition is never placed and is removed before the worker runs.
  def inspect_origin_authored_part_reuse(model)
    builder = KitchenCrafter::Builder
    failures = []
    summary = {
      'origin_authored_countertop_reuse' => false,
      'origin_authored_handed_leaf_reuse' => false,
      'origin_authored_handle_reuse' => false,
      'definition_ownership_marker' => false,
      'foreign_dynamic_definition_ignored' => false
    }
    probe = nil
    foreign_dynamic = nil
    previous_model = builder.instance_variable_get(:@build_model)
    previous_construction = builder.instance_variable_get(:@construction_opts)
    unit = builder::MM.to_f

    begin
      builder.instance_variable_set(:@build_model, model)
      builder.instance_variable_set(
        :@construction_opts, builder::CONSTRUCTION_DEFAULTS
      )
      probe = builder.add_definition(model, 'KCS Origin Reuse Probe')
      owner = probe.get_attribute(
        builder::ADICT, builder::DEFINITION_OWNER_ATTRIBUTE
      )
      if owner != builder::DEFINITION_OWNER_VALUE ||
         !builder.definition_owned?(probe)
        failures << 'Builder definitions do not carry explicit KCS ownership.'
      else
        summary['definition_ownership_marker'] = true
      end

      foreign_dynamic = model.definitions.add('Door Foreign Dynamic Probe')
      foreign_dynamic.set_attribute(
        'dynamic_attributes', 'onclick', 'ANIMATE("RotZ",0,90)'
      )
      if builder.definition_owned?(foreign_dynamic)
        failures << 'A foreign Door Dynamic Component was classified as KCS-owned.'
      else
        summary['foreign_dynamic_definition_ignored'] = true
      end

      low = builder.build_countertop(
        model, probe.entities, 600.0, 560.0, 720.0, [], false, 20.0
      )
      high = builder.build_countertop(
        model, probe.entities, 600.0, 560.0, 900.0, [], false, 20.0
      )
      if !low || !high || !low.definition.equal?(high.definition)
        failures << 'Equal countertops at different elevations did not reuse one definition.'
      else
        bounds = low.definition.bounds
        local_min = bounds.min.z.to_f / unit
        local_max = bounds.max.z.to_f / unit
        low_z = low.transformation.origin.z.to_f / unit
        high_z = high.transformation.origin.z.to_f / unit
        unless (local_min - 0.0).abs < 0.01 &&
               (local_max - 20.0).abs < 0.01 &&
               (low_z - 720.0).abs < 0.01 &&
               (high_z - 900.0).abs < 0.01
          failures << 'Countertop elevation leaked into its local definition geometry.'
        else
          summary['origin_authored_countertop_reuse'] = true
        end
      end

      front_material = builder.material(
        model, 'KCS MCP Origin Probe Front', '#b7b3ab'
      )
      hardware = builder.normalize_hardware_opts(
        handle_style: 'round_bar', handle_size: 128,
        handle_orientation: 'horizontal', handle_placement: 'center',
        handle_color: '#202225'
      )
      left = builder.add_door(
        model, probe.entities, 100.0, 0.0, 400.0, 720.0,
        :left, :top, 'smooth', front_material, 0.0, hardware
      )
      right = builder.add_door(
        model, probe.entities, 900.0, 0.0, 400.0, 720.0,
        :right, :top, 'smooth', front_material, 0.0, hardware
      )
      left_leaf = direct_named_child(left, 'Leaf')
      right_leaf = direct_named_child(right, 'Leaf')
      if !left_leaf || !right_leaf ||
         !left_leaf.definition.equal?(right_leaf.definition)
        failures << 'Left- and right-hung equal leaves did not reuse one definition.'
      else
        bounds = left_leaf.definition.bounds
        local_min = bounds.min.x.to_f / unit
        local_max = bounds.max.x.to_f / unit
        left_min = left.transformation.origin.x.to_f / unit +
                   left_leaf.transformation.origin.x.to_f / unit + local_min
        left_max = left.transformation.origin.x.to_f / unit +
                   left_leaf.transformation.origin.x.to_f / unit + local_max
        right_min = right.transformation.origin.x.to_f / unit +
                    right_leaf.transformation.origin.x.to_f / unit + local_min
        right_max = right.transformation.origin.x.to_f / unit +
                    right_leaf.transformation.origin.x.to_f / unit + local_max
        unless (local_min - 0.0).abs < 0.01 &&
               (local_max - 400.0).abs < 0.01 &&
               (left_min - 100.0).abs < 0.01 &&
               (left_max - 500.0).abs < 0.01 &&
               (right_min - 500.0).abs < 0.01 &&
               (right_max - 900.0).abs < 0.01
          failures << 'Canonical handed leaves did not retain their installed spans.'
        else
          summary['origin_authored_handed_leaf_reuse'] = true
        end
      end

      left_handle = direct_named_child(left, 'Handle')
      right_handle = direct_named_child(right, 'Handle')
      if !left_handle || !right_handle ||
         !left_handle.definition.equal?(right_handle.definition)
        failures << 'Equal handles at different mounting points did not reuse one definition.'
      else
        centre = left_handle.definition.bounds.center
        left_x = left_handle.transformation.origin.x.to_f / unit
        right_x = right_handle.transformation.origin.x.to_f / unit
        unless centre.x.to_f.abs / unit < 0.05 &&
               centre.z.to_f.abs / unit < 0.05 &&
               (left_x - 200.0).abs < 0.01 &&
               (right_x + 200.0).abs < 0.01
          failures << 'Handle geometry was not centred locally or lost its mounting transform.'
        else
          summary['origin_authored_handle_reuse'] = true
        end
      end
    rescue StandardError => error
      failures << "Origin-authored part probe failed: #{error.class}: #{error.message}"
    ensure
      builder.instance_variable_set(:@build_model, previous_model)
      builder.instance_variable_set(:@construction_opts, previous_construction)
      begin
        model.definitions.remove(probe) if probe && probe.valid?
        if foreign_dynamic && foreign_dynamic.valid?
          model.definitions.remove(foreign_dynamic)
        end
      rescue StandardError
        nil
      end
    end

    { 'failures' => failures, 'summary' => summary }
  end

  # Reproduce the dangerous real-world case where a user's existing stock
  # material happens to use one of KCS's display names. KCS must leave those
  # Sheet Good classifications untouched and allocate owned Hardware materials
  # for the purchased components instead.
  def seed_hardware_material_collisions(model)
    builder = KitchenCrafter::Builder
    collisions = {
      'hinge' => 'Hinge Nickel',
      'handle' => 'Cabinet Handle 202225'
    }.each_with_object({}) do |(key, name), collisions|
      material = model.materials[name] || model.materials.add(name)
      material.set_attribute(builder::OCL_DICT, 'type', SHEET_GOOD)
      collisions[key] = material
    end

    collisions['owned_probes'] =
      HARDWARE_MATERIAL_COLLISION_PROBES.each_with_object({}) do |entry, probes|
        key, spec = entry
        name, color, owner = spec
        collision = model.materials[name] || model.materials.add(name)
        collision.set_attribute(builder::OCL_DICT, 'type', SHEET_GOOD)
        probes[key] = {
          'collision' => collision,
          'owned' => builder.opencutlist_hardware_material(
            model, name, color, owner
          ),
          'owner' => owner
        }
      end

    # Structural stock uses the same display names as the built-in catalog.
    # Seed the carcass name with a deliberately hostile Hardware type and the
    # plugin ownership marker. This models a material KCS created earlier that
    # the user subsequently retyped: sheet_material must preserve that choice
    # and allocate a separate owned Sheet Good for manufactured panels.
    carcass_name = 'Cabinet Carcass'
    carcass_collision = model.materials[carcass_name] ||
                        model.materials.add(carcass_name)
    carcass_collision.set_attribute(builder::OCL_DICT, 'type', HARDWARE)
    carcass_collision.set_attribute(
      builder::ADICT, builder::SHEET_MATERIAL_OWNER_ATTRIBUTE,
      builder::SHEET_MATERIAL_OWNER_VALUE
    )
    collisions['structural'] = {
      'collision' => carcass_collision,
      'part_name' => 'Carcass'
    }
    collisions
  end

  def inspect_hardware_material_collisions(collisions, instances, cutlist)
    builder = KitchenCrafter::Builder
    failures = []
    hinges = []
    handles = []
    Array(instances).each do |instance|
      hinges.concat(exact_named_descendants(instance, 'Hinge', []))
      handles.concat(exact_named_descendants(instance, 'Handle', []))
    end
    families = { 'hinge' => hinges, 'handle' => handles }
    families.each do |key, parts|
      collision = collisions[key]
      unless collision &&
             collision.get_attribute(builder::OCL_DICT, 'type').to_i == SHEET_GOOD
        failures << "The seeded #{key} name collision was retyped or replaced."
      end
      if parts.empty?
        failures << "No #{key} component was available for material-collision validation."
        next
      end
      parts.each do |part|
        material = part.respond_to?(:material) ? part.material : nil
        material_type = if material && material.respond_to?(:get_attribute)
                          material.get_attribute(builder::OCL_DICT, 'type').to_i
                        else
                          0
                        end
        owner = if material && material.respond_to?(:get_attribute)
                  material.get_attribute(
                    builder::ADICT, 'hardware_material_owner'
                  ).to_s
                else
                  ''
                end
        if material.equal?(collision) || material_type != HARDWARE || owner.empty?
          failures << "A #{key} component reused the colliding user material " \
                      "or lost its owned Hardware classification."
          break
        end
      end
    end

    structural = collisions['structural'] || {}
    structural_collision = structural['collision']
    structural_hosts = []
    Array(instances).each do |instance|
      carcass = exact_named_descendant(
        instance, structural['part_name'] || 'Carcass'
      )
      material = carcass.respond_to?(:material) ? carcass.material : nil
      structural_hosts << material
      material_type = if material && material.respond_to?(:get_attribute)
                        material.get_attribute(builder::OCL_DICT, 'type').to_i
                      else
                        0
                      end
      owner = if material && material.respond_to?(:get_attribute)
                material.get_attribute(
                  builder::ADICT, builder::SHEET_MATERIAL_OWNER_ATTRIBUTE
                ).to_s
              else
                ''
              end
      if material.nil? || material.equal?(structural_collision) ||
         material_type != SHEET_GOOD ||
         owner != builder::SHEET_MATERIAL_OWNER_VALUE
        failures << 'A carcass reused the hostile material name or lost its owned Sheet Good classification.'
        break
      end
    end
    unless structural_collision &&
           structural_collision.get_attribute(builder::OCL_DICT, 'type').to_i == HARDWARE
      failures << 'The seeded Cabinet Carcass collision was retyped or replaced.'
    end

    owned_probes = collisions['owned_probes'] || {}
    owned_probes.each do |key, probe|
      collision = probe['collision']
      owned = probe['owned']
      owner = if owned && owned.respond_to?(:get_attribute)
                owned.get_attribute(
                  builder::ADICT, 'hardware_material_owner'
                ).to_s
              else
                ''
              end
      collision_type = if collision &&
                          collision.respond_to?(:get_attribute)
                         collision.get_attribute(
                           builder::OCL_DICT, 'type'
                         ).to_i
                       else
                         0
                       end
      owned_type = if owned && owned.respond_to?(:get_attribute)
                     owned.get_attribute(builder::OCL_DICT, 'type').to_i
                   else
                     0
                   end
      if !collision || owned.equal?(collision) ||
         collision_type != SHEET_GOOD || owned_type != HARDWARE ||
         owner != probe['owner'].to_s
        failures << "The #{key} material collision did not preserve the " \
                    'user stock and allocate its owned Hardware material.'
      end
    end

    rows = cutlist_rows(cutlist)
    collision_names = families.keys.map do |key|
      material = collisions[key]
      material.respond_to?(:name) ? material.name.to_s : ''
    end
    collision_names.concat(owned_probes.values.map do |probe|
      material = probe['collision']
      material.respond_to?(:name) ? material.name.to_s : ''
    end)
    collision_names << structural_collision.name.to_s if
      structural_collision && structural_collision.respond_to?(:name)
    collision_rows = rows.select do |row|
      collision_names.include?(row['material'].to_s)
    end
    unless collision_rows.empty?
      failures << 'A seeded user Sheet Good material appeared on a KCS hardware row.'
    end
    {
      'failures' => failures,
      'summary' => {
        'hardware_material_collision_families' => families.length,
        'hardware_material_collision_components' =>
          families.values.inject(0) { |total, parts| total + parts.length },
        'owned_hardware_material_collision_probes' => owned_probes.length,
        'structural_material_collision_hosts' => structural_hosts.compact.length,
        'hardware_material_collision_rows' => collision_rows.length
      }
    }
  end

  # Straight cabinet doors retain one complete purchased concealed-hinge
  # component at each station. Cup, folded arm/plate, and link visuals must all
  # remain nested below that Hardware boundary, and the fixed assembly must sit
  # on the cabinet-interior side of the hinge plane.
  def inspect_standard_concealed_hinges(instances)
    builder = KitchenCrafter::Builder
    failures = []
    hinges = []
    Array(instances).each do |instance|
      exact_named_descendants(instance, 'Hinge', []).each do |entity|
        next unless entity.is_a?(Sketchup::ComponentInstance)
        next unless entity.definition.get_attribute(
          builder::ADICT, 'part_family'
        ).to_s == CONCEALED_HINGE_BOM_FAMILY

        hinges << entity
      end
    end
    unless hinges.length == 4
      failures << "Standard cabinets contain #{hinges.length} purchased " \
                  'concealed hinges; expected four (two per door).'
    end
    definitions = hinges.map(&:definition).uniq
    unless hinges.empty? || definitions.length == 1
      failures << 'Equivalent standard concealed hinges did not reuse one definition.'
    end

    hinges.each_with_index do |hinge, index|
      definition = hinge.definition
      revision = definition.get_attribute(
        builder::ADICT, 'hinge_geometry_revision'
      ).to_i
      part_kind = definition.get_attribute(builder::ADICT, 'part_kind').to_s
      material_type = if hinge.material &&
                         hinge.material.respond_to?(:get_attribute)
                        hinge.material.get_attribute(
                          builder::OCL_DICT, 'type'
                        ).to_i
                      else
                        0
                      end
      failures << "Standard hinge #{index + 1} has geometry revision #{revision}." unless
        revision == builder::HINGE_GEOMETRY_REVISION
      failures << "Standard hinge #{index + 1} is not Hardware type 5." unless
        part_kind == 'hardware' && material_type == HARDWARE

      missing = CONCEALED_HINGE_INTERNAL_NAMES.first(3).reject do |name|
        exact_named_descendant(hinge, name)
      end
      unless missing.empty?
        failures << "Standard hinge #{index + 1} is missing nested visuals: " \
                    "#{missing.join(', ')}."
      end

      mount = definition.get_attribute(
        builder::ADICT, 'mount_inset_mm'
      ).to_f
      hand = definition.get_attribute(builder::ADICT, 'hinge_hand').to_s
      fixed = exact_named_descendant(
        hinge, 'Hinge Mounting Plate and Folded Arm'
      )
      relay = definition.get_attribute('dynamic_attributes', '_doorangle_formula')
      failures << "Standard hinge #{index + 1} has no door-angle relay." unless relay == 'PARENT!RotZ'
      [fixed, exact_named_descendant(hinge, 'Hinge Articulated Links')].compact.each do |member|
        formula = member.get_attribute('dynamic_attributes', '_rotz_formula')
        failures << "#{member.name} lacks inverse door rotation." unless formula == '-PARENT!doorangle'
      end
      next unless fixed && fixed.respond_to?(:bounds)

      unit = builder::MM.to_f
      min_x = fixed.bounds.min.x.to_f / unit
      max_x = fixed.bounds.max.x.to_f / unit
      contained = if hand == 'right'
                    max_x <= -mount + 0.05
                  else
                    min_x >= mount - 0.05
                  end
      unless contained
        failures << "Standard hinge #{index + 1} fixed arm crosses the exposed " \
                    "hinge plane (#{min_x.round(3)}..#{max_x.round(3)} mm, " \
                    "mount #{mount.round(3)} mm)."
      end
    end
    {
      'failures' => failures,
      'summary' => {
        'standard_concealed_hinge_instances' => hinges.length,
        'standard_concealed_hinge_definitions' => definitions.length,
        'standard_concealed_hinge_visuals_per_instance' => 3
      }
    }
  end

  # The three purchased quartz-sink products are fixed geometry. Deliberately
  # vary the host envelope, elevation, finish, panel stock, joinery, and other
  # unrelated construction settings so the live cut list proves that product
  # definitions are position-free and still aggregate.
  def build_test_quartz_sink_cabinets(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        width: 800,
        height: 880,
        depth: 600,
        x: 0,
        finish_name: 'KCS MCP Quartz Front A',
        finish_value: '#d8d0c5',
        construction: {
          panel_thickness: 18.0,
          back_thickness: 6.0,
          service_void: 45.0,
          shelf_pin_mode: 'none',
          joinery: 'confirmat',
          countertop_profile: 'square',
          countertop_thickness: 20.0
        }
      },
      {
        width: 1000,
        height: 920,
        depth: 650,
        x: 1150,
        finish_name: 'KCS MCP Quartz Front B',
        finish_value: '#b9c8bd',
        construction: {
          panel_thickness: 16.0,
          back_thickness: 8.0,
          service_void: 75.0,
          shelf_pin_mode: 'system32',
          joinery: 'dowel',
          countertop_profile: 'bullnose',
          countertop_thickness: 20.0
        }
      }
    ]

    cases.each_with_index do |data, index|
      finish = builder.material(
        model, data[:finish_name], data[:finish_value]
      )
      opts = acceptance_options(data[:finish_value]).merge(
        data[:construction]
      ).merge(
        sink: true,
        sink_model: builder::QUARTZ_DOUBLE_SINK_MODEL,
        sink_clips: true,
        sink_waste: true,
        countertop: false
      )
      spec = {
        category: 'Base',
        width: data[:width],
        height: data[:height],
        depth: data[:depth],
        front: :door,
        name: "KCS MCP Quartz Sink Base #{index + 1}"
      }
      definition = builder.build(
        model, spec, 'shaker', finish, opts
      )
      raise "Quartz sink cabinet #{index + 1} did not build." unless definition

      pending = [definition.entities]
      bodies = []
      until pending.empty?
        pending.pop.each do |entity|
          if entity.respond_to?(:name) && entity.name == 'Moulded Double Bowl Body'
            bodies << entity
          elsif entity.is_a?(Sketchup::Group)
            pending << entity.entities
          elsif entity.is_a?(Sketchup::ComponentInstance)
            pending << entity.definition.entities
          end
        end
      end
      raise 'Expected one continuous moulded double-sink body.' unless bodies.length == 1
      body = bodies.first
      unless body.get_attribute(builder::ADICT, 'geometry_revision') == builder::QUARTZ_DOUBLE_GEOMETRY_REVISION && body.manifold?
        raise 'Double-sink body must use the current moulding and be a closed solid.'
      end

      layout = builder.quartz_double_sink_layout(data[:width], data[:depth])
      bowls = layout['bowls']
      split = (bowls[0]['x'] - layout['outer_x'] + bowls[0]['width'] +
               bowls[1]['x'] - layout['outer_x']) / 2.0
      left_outer = builder.quartz_double_outer_loop(0.0, split, :right)
      right_outer = builder.quartz_double_outer_loop(
        split, builder::QUARTZ_DOUBLE_OUTER_W, :left
      )
      seam_edges = lambda do |loop|
        loop.each_index.map do |edge_index|
          [loop[edge_index], loop[(edge_index + 1) % loop.length]]
        end.select do |a, b|
          (a[0] - split).abs < 0.001 && (b[0] - split).abs < 0.001
        end.map { |a, b| [a, b].sort }.sort
      end
      unless builder::QUARTZ_DOUBLE_OUTER_CORNER_RADIUS > 0.1 &&
             builder::QUARTZ_DOUBLE_SEAM_CORNER_RUN > 0.1 &&
             seam_edges.call(left_outer) == seam_edges.call(right_outer)
        raise 'Double-sink deck halves must share tolerance-safe seam vertices.'
      end

      transformation = Geom::Transformation.translation(
        [data[:x] * builder::MM, 2200.0 * builder::MM, 0]
      )
      instance = model.entities.add_instance(definition, transformation)
      raise "Quartz sink cabinet #{index + 1} did not place." unless instance

      instance.name = "KCS MCP Quartz Sink Cabinet #{index + 1}"
    end
  end

  # The FREESTANDING_FRIDGE_836 is a fixed purchased appliance, not a host cabinet. Feed the
  # two builds contradictory host envelopes, categories, finishes, panel stock,
  # joinery, and hardware settings. Builder must normalize both to the same
  # manufacturer envelope and reuse the one purchased-product definition.
  def build_test_fridges(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        category: 'Tall',
        width: 600,
        height: 2080,
        depth: 619,
        wall: true,
        x: 0,
        style: 'shaker',
        quality: 'draft',
        finish_name: 'KCS MCP Fridge Incoming Finish A',
        finish_value: '#dccfc2',
        options: {
          panel_thickness: 18.0,
          back_thickness: 6.0,
          service_void: 45.0,
          shelf_pin_mode: 'none',
          joinery: 'confirmat',
          countertop_profile: 'square',
          handle_style: 'round_bar',
          handle_size: 128,
          base: 'plinth',
          plinth: true
        }
      },
      {
        category: 'Base',
        width: 1200,
        height: 2280,
        depth: 750,
        wall: false,
        x: 1100,
        style: 'smooth',
        quality: 'ultra',
        finish_name: 'KCS MCP Fridge Incoming Finish B',
        finish_value: '#9eb5ad',
        options: {
          panel_thickness: 16.0,
          back_thickness: 8.0,
          service_void: 75.0,
          shelf_pin_mode: 'system32',
          joinery: 'dowel',
          countertop_profile: 'bullnose',
          handle_style: 'edge_pull',
          handle_size: 320,
          base: 'builtin',
          plinth: false
        }
      }
    ]

    purchased_definitions = []
    cases.each_with_index do |data, index|
      finish = builder.material(
        model, data[:finish_name], data[:finish_value]
      )
      opts = acceptance_options(data[:finish_value]).merge(
        data[:options]
      ).merge(
        detail_quality: data[:quality],
        countertop: false,
        drawers: index + 2,
        shelves: index + 1
      )
      spec = {
        category: data[:category],
        width: data[:width],
        height: data[:height],
        depth: data[:depth],
        front: builder::FREESTANDING_FRIDGE_836_FRONT.to_sym,
        drawers: index + 2,
        wall: data[:wall],
        name: "KCS MCP Incoming Fridge Host #{index + 1}"
      }
      definition = builder.build(
        model, spec, data[:style], finish, opts
      )
      raise "freestanding refrigerator #{index + 1} did not build." unless definition

      expected = {
        'category' => 'Accessories',
        'width' => builder::FREESTANDING_FRIDGE_836_WIDTH.to_i,
        'height' => builder::FREESTANDING_FRIDGE_836_HEIGHT.to_i,
        'depth' => builder::FREESTANDING_FRIDGE_836_DEPTH.to_i,
        'front' => builder::FREESTANDING_FRIDGE_836_FRONT
      }
      normalized = expected.all? do |key, value|
        definition.get_attribute(builder::ADICT, key) == value
      end
      unless normalized
        raise "freestanding refrigerator #{index + 1} did not retain its fixed envelope."
      end

      purchased = definition.entities.to_a.find do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.name.to_s == FRIDGE_BOM_FAMILY
      end
      unless purchased
        raise "freestanding refrigerator #{index + 1} has no purchased-product component."
      end
      validate_fridge_geometry!(builder, purchased, index + 1)
      purchased_definitions << purchased.definition

      transformation = Geom::Transformation.translation(
        [data[:x] * builder::MM, 3500.0 * builder::MM, 0]
      )
      instance = model.entities.add_instance(definition, transformation)
      raise "freestanding refrigerator #{index + 1} did not place." unless instance

      instance.name = "KCS MCP Refrigerator Refrigerator #{index + 1}"
    end

    unless purchased_definitions.length == 2 &&
           purchased_definitions.first.equal?(purchased_definitions.last)
      raise 'Draft and ultra FREESTANDING_FRIDGE_836 builds did not reuse one product definition.'
    end
  end

  # The generic 460 L top-freezer refrigerator is a separate fixed purchased
  # product, not a resized instance of the older 836 mm quad-door refrigerator.
  # Vary the incoming
  # host envelopes and construction options to prove exact normalization,
  # realistic native geometry, metadata, and definition reuse.
  def build_test_top_freezer_700(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        category: 'Tall', width: 600, height: 2080, depth: 619,
        wall: true, x: 0, style: 'shaker', quality: 'draft',
        finish_name: 'KCS MCP Top-Freezer Incoming Finish A',
        finish_value: '#d4c9bf',
        options: {
          panel_thickness: 18.0, back_thickness: 6.0,
          service_void: 45.0, shelf_pin_mode: 'none',
          joinery: 'confirmat', handle_style: 'round_bar',
          handle_size: 128, base: 'plinth', plinth: true
        }
      },
      {
        category: 'Base', width: 1200, height: 2280, depth: 750,
        wall: false, x: 1000, style: 'smooth', quality: 'ultra',
        finish_name: 'KCS MCP Top-Freezer Incoming Finish B',
        finish_value: '#a4b4ae',
        options: {
          panel_thickness: 22.0, back_thickness: 8.0,
          service_void: 75.0, shelf_pin_mode: 'system32',
          joinery: 'dowel', handle_style: 'edge_pull',
          handle_size: 320, base: 'builtin', plinth: false
        }
      }
    ]

    purchased_definitions = []
    cases.each_with_index do |data, index|
      finish = builder.material(
        model, data[:finish_name], data[:finish_value]
      )
      opts = acceptance_options(data[:finish_value]).merge(
        data[:options]
      ).merge(
        detail_quality: data[:quality], countertop: false,
        drawers: index + 2, shelves: index + 1
      )
      spec = {
        category: data[:category], width: data[:width],
        height: data[:height], depth: data[:depth],
        front: builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT.to_sym,
        drawers: index + 2, shelves: index + 1, wall: data[:wall],
        name: "KCS MCP Incoming Top-Freezer Host #{index + 1}"
      }
      definition = builder.build(
        model, spec, data[:style], finish, opts
      )
      raise "460 L top-freezer refrigerator #{index + 1} did not build." unless
        definition

      expected = {
        'category' => 'Accessories',
        'width' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH.to_i,
        'height' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT.to_i,
        'depth' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH.to_i,
        'front' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_FRONT,
        'drawers' => 0,
        'shelves' => 0
      }
      normalized = expected.all? do |key, value|
        definition.get_attribute(builder::ADICT, key) == value
      end
      unless normalized
        raise "460 L top-freezer refrigerator #{index + 1} did not retain its fixed envelope."
      end

      purchased = definition.entities.to_a.find do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.name.to_s == TOP_FREEZER_BOM_FAMILY
      end
      unless purchased
        raise "460 L top-freezer refrigerator #{index + 1} has no purchased-product component."
      end
      validate_top_freezer_700_geometry!(builder, purchased, index + 1)
      purchased_definitions << purchased.definition

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 4000.0 * builder::MM, 0]
        )
      )
      raise "460 L top-freezer refrigerator #{index + 1} did not place." unless
        instance

      instance.name = "KCS MCP 460 L Top-Freezer Refrigerator #{index + 1}"
    end

    unless purchased_definitions.length == 2 &&
           purchased_definitions.first.equal?(purchased_definitions.last)
      raise 'Draft and ultra 460 L Top-Freezer Refrigerator builds did not reuse one product definition.'
    end
  end

  # Both catalog heights for the manufactured integrated fridge/freezer host
  # use the same fixed-size purchased plinth grille. Deliberately vary finish,
  # stock, joinery, and preview detail so a construction option cannot fragment
  # the grille's OpenCutList row or change its slot geometry.
  def build_test_bottom_freezer_595(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        category: 'Tall', width: 600, height: 2080, depth: 619,
        wall: true, x: 0, style: 'shaker', quality: 'draft',
        finish_name: 'KCS MCP Bottom-Freezer Incoming Finish A',
        finish_value: '#d4c9bf',
        options: {
          panel_thickness: 18.0, back_thickness: 6.0,
          service_void: 45.0, shelf_pin_mode: 'none',
          joinery: 'confirmat', handle_style: 'round_bar',
          handle_size: 128, base: 'plinth', plinth: true
        }
      },
      {
        category: 'Base', width: 1200, height: 2280, depth: 750,
        wall: false, x: 1000, style: 'smooth', quality: 'ultra',
        finish_name: 'KCS MCP Bottom-Freezer Incoming Finish B',
        finish_value: '#a4b4ae',
        options: {
          panel_thickness: 22.0, back_thickness: 8.0,
          service_void: 75.0, shelf_pin_mode: 'system32',
          joinery: 'dowel', handle_style: 'edge_pull',
          handle_size: 320, base: 'builtin', plinth: false
        }
      }
    ]

    purchased_definitions = []
    cases.each_with_index do |data, index|
      finish = builder.material(
        model, data[:finish_name], data[:finish_value]
      )
      opts = acceptance_options(data[:finish_value]).merge(
        data[:options]
      ).merge(
        detail_quality: data[:quality], countertop: false,
        drawers: index + 2, shelves: index + 1
      )
      spec = {
        category: data[:category], width: data[:width],
        height: data[:height], depth: data[:depth],
        front: builder::FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT.to_sym,
        drawers: index + 2, shelves: index + 1, wall: data[:wall],
        name: "KCS MCP Incoming Bottom-Freezer Host #{index + 1}"
      }
      definition = builder.build(
        model, spec, data[:style], finish, opts
      )
      raise "330 L grey glass bottom-freezer refrigerator #{index + 1} did not build." unless
        definition

      expected = {
        'category' => 'Accessories',
        'width' => builder::FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_WIDTH.to_i,
        'height' => builder::FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_HEIGHT.to_i,
        'depth' => builder::FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_DEPTH.to_i,
        'front' => builder::FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_FRONT,
        'drawers' => 0,
        'shelves' => 0
      }
      normalized = expected.all? do |key, value|
        definition.get_attribute(builder::ADICT, key) == value
      end
      unless normalized
        raise "330 L grey glass bottom-freezer refrigerator #{index + 1} did not retain its fixed envelope."
      end

      purchased = definition.entities.to_a.find do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.name.to_s == BOTTOM_FREEZER_BOM_FAMILY
      end
      unless purchased
        raise "330 L grey glass bottom-freezer refrigerator #{index + 1} has no purchased-product component."
      end
      validate_bottom_freezer_595_geometry!(builder, purchased, index + 1)
      purchased_definitions << purchased.definition

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 7000.0 * builder::MM, 0]
        )
      )
      raise "330 L grey glass bottom-freezer refrigerator #{index + 1} did not place." unless
        instance

      instance.name = "KCS MCP 330 L grey glass Bottom-Freezer Refrigerator #{index + 1}"
    end

    unless purchased_definitions.length == 2 &&
           purchased_definitions.first.equal?(purchased_definitions.last)
      raise 'Draft and ultra 330 L grey glass Bottom-Freezer Refrigerator builds did not reuse one product definition.'
    end
  end

  # Both catalog heights for the manufactured integrated fridge/freezer host
  # use the same fixed-size purchased plinth grille. Deliberately vary finish,
  # stock, joinery, and preview detail so a construction option cannot fragment
  # the grille's OpenCutList row or change its slot geometry.
  def build_test_integrated_fridge_freezers(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        height: 2080, x: 0, style: 'shaker', quality: 'draft',
        finish: '#d7d1c7', panel_thickness: 18.0,
        back_thickness: 6.0, joinery: 'confirmat', base_style: 'plinth',
        open: 0
      },
      {
        height: 2280, x: 800, style: 'smooth', quality: 'ultra',
        finish: '#9fb4aa', panel_thickness: 22.0,
        back_thickness: 8.0, joinery: 'dowel', base_style: 'builtin',
        open: 100
      }
    ]
    grille_definitions = []

    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Integrated Fridge Front #{index + 1}", data[:finish]
      )
      opts = acceptance_options(data[:finish]).merge(
        detail_quality: data[:quality],
        panel_thickness: data[:panel_thickness],
        back_thickness: data[:back_thickness],
        joinery: data[:joinery],
        base: data[:base_style], plinth: true, countertop: false,
        shelves: 6, drawers: 8, open: data[:open]
      )
      spec = {
        category: 'Tall', width: 600, height: data[:height], depth: 619,
        front: :fridge_freezer, drawers: 3, shelves: 2, plinth_h: 80,
        name: "KCS MCP Integrated Fridge #{data[:height]}"
      }
      definition = builder.build(model, spec, data[:style], finish, opts)
      raise "integrated fridge #{index + 1} did not build." unless definition
      unless %w[drawers shelves].all? { |key| definition.get_attribute(builder::ADICT, key) == 0 }
        raise 'integrated fridge retained stale generic cabinet storage counts.'
      end

      # Exercise the same in-place lifecycle used by Edit selected / Update.
      # The rebuild must restore exactly one grille and retain the shared fixed
      # purchased definition rather than leaving the host empty or duplicating
      # the insert after its entities were cleared.
      if index == 1
        before_rebuild = exact_named_descendants(
          definition, INTEGRATED_FRIDGE_GRILLE_BOM_FAMILY
        )
        unless before_rebuild.length == 1
          raise 'integrated fridge lifecycle fixture had no initial plinth grille.'
        end
        before_definition = before_rebuild.first.definition
        rebuilt = builder.rebuild(
          model, definition, spec, data[:style], finish,
          opts.merge(detail_quality: 'standard')
        )
        raise 'integrated fridge lifecycle rebuild did not return its definition.' unless
          rebuilt.equal?(definition)
        after_rebuild = exact_named_descendants(
          definition, INTEGRATED_FRIDGE_GRILLE_BOM_FAMILY
        )
        unless after_rebuild.length == 1 &&
               after_rebuild.first.definition.equal?(before_definition)
          raise 'integrated fridge lifecycle rebuild did not restore exactly ' \
                'one shared plinth-grille definition.'
        end
      end

      grilles = exact_named_descendants(
        definition, INTEGRATED_FRIDGE_GRILLE_BOM_FAMILY
      )
      unless grilles.length == 1 &&
             grilles.first.is_a?(Sketchup::ComponentInstance)
        raise "integrated fridge #{index + 1} has #{grilles.length} " \
              'purchased plinth grilles; expected one ComponentInstance.'
      end
      validate_integrated_fridge_grille_geometry!(
        builder, definition, grilles.first, index + 1
      )
      validate_integrated_fridge_540_furniture_front_alignment!(
        builder, definition, index + 1
      )
      if data[:open].to_f > 0.0
        validate_integrated_fridge_open_interior!(builder, definition, index + 1)
      end
      grille_definitions << grilles.first.definition

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 11_500.0 * builder::MM, 0]
        )
      )
      raise "integrated fridge #{index + 1} did not place." unless instance

      instance.name = "KCS MCP Integrated Fridge #{index + 1}"
    end

    unless grille_definitions.length == 2 &&
           grille_definitions.first.equal?(grille_definitions.last)
      raise 'The 2080 and 2280 integrated fridges did not reuse one plinth ' \
            'ventilation-grille definition.'
    end
  end

  # The complete cooker is one fixed purchased appliance, independent of the
  # cabinet finish and preview quality used by the incoming catalog request.
  # Both closed-door builds must therefore share one Hardware definition while
  # retaining the nominal body and the separately published collision envelope.
  def build_test_freestanding_cookers(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        category: 'Tall', width: 800, height: 2280, depth: 750,
        wall: true, style: 'shaker', quality: 'draft', x: 0,
        finish: '#d2c8bd', open: 0,
        panel_thickness: 25.0, service_void: 0.0
      },
      {
        category: 'Base', width: 1200, height: 880, depth: 619,
        wall: false, style: 'smooth', quality: 'ultra', x: 900,
        finish: '#91a59c', open: 0,
        panel_thickness: 12.0, service_void: 150.0
      }
    ]

    purchased_definitions = []
    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Cooker Incoming Finish #{index + 1}", data[:finish]
      )
      opts = acceptance_options(data[:finish]).merge(
        detail_quality: data[:quality],
        panel_thickness: data[:panel_thickness],
        service_void: data[:service_void],
        countertop: index.zero?, sink: index.zero?,
        plinth: index.zero?, drawers: index + 3, shelves: index + 4,
        open: data[:open]
      )
      spec = {
        category: data[:category], width: data[:width],
        height: data[:height], depth: data[:depth],
        front: builder::FREESTANDING_COOKER_600_FRONT.to_sym,
        drawers: index + 3, shelves: index + 4,
        wall: data[:wall], name: "KCS MCP Incoming Cooker Host #{index + 1}"
      }
      definition = builder.build(model, spec, data[:style], finish, opts)
      raise "freestanding cooker #{index + 1} did not build." unless definition

      expected = {
        'category' => 'Accessories',
        'width' => builder::FREESTANDING_COOKER_600_WIDTH.to_i,
        'height' => builder::FREESTANDING_COOKER_600_BODY_HEIGHT.to_i,
        'depth' => builder::FREESTANDING_COOKER_600_BODY_DEPTH.to_i,
        'front' => builder::FREESTANDING_COOKER_600_FRONT,
        'drawers' => 0,
        'shelves' => 0
      }
      normalized = expected.all? do |key, value|
        definition.get_attribute(builder::ADICT, key) == value
      end
      unless normalized
        raise "freestanding cooker #{index + 1} did not retain its fixed body envelope."
      end

      purchased = definition.entities.to_a.find do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.name.to_s == COOKER_BOM_FAMILY
      end
      unless purchased
        raise "freestanding cooker #{index + 1} has no purchased-product component."
      end
      validate_freestanding_cooker_geometry!(builder, purchased, index + 1)
      purchased_definitions << purchased.definition

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 4500.0 * builder::MM, 0]
        )
      )
      raise "freestanding cooker #{index + 1} did not place." unless instance

      instance.name = "KCS MCP Freestanding Cooker #{index + 1}"
    end

    unless purchased_definitions.length == 2 &&
           purchased_definitions.first.equal?(purchased_definitions.last)
      raise 'Draft and ultra closed-cooker builds did not reuse one product definition.'
    end
  end

  # The washing machine replaces a whole managed-run cabinet and is one fixed
  # purchased appliance. Contradictory host dimensions, cabinet construction,
  # finish, and preview-quality settings must normalize to the published
  # 600 x 659 x 850 mm envelope and reuse one closed-state Hardware definition.
  # A third, unplaced open-state build checks that door motion participates in
  # the cache signature without adding another row to the live cut list.
  def build_test_freestanding_washing_machines(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        category: 'Tall', width: 1200, height: 2280, depth: 400,
        wall: true, style: 'shaker', quality: 'draft', x: 2000,
        finish: '#d7cdc0', panel_thickness: 28.0,
        back_thickness: 3.0, service_void: 0.0,
        joinery: 'confirmat', base: 'plinth'
      },
      {
        category: 'Wall', width: 300, height: 360, depth: 900,
        wall: false, style: 'smooth', quality: 'ultra', x: 2700,
        finish: '#8ca59c', panel_thickness: 10.0,
        back_thickness: 12.0, service_void: 180.0,
        joinery: 'dowel', base: 'builtin'
      }
    ]

    purchased_definitions = []
    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Washing Machine Incoming Finish #{index + 1}",
        data[:finish]
      )
      opts = acceptance_options(data[:finish]).merge(
        detail_quality: data[:quality],
        panel_thickness: data[:panel_thickness],
        back_thickness: data[:back_thickness],
        service_void: data[:service_void],
        joinery: data[:joinery], base: data[:base],
        countertop: index.zero?, sink: !index.zero?,
        # Deliberately nonzero incoming counts prove fixed-product
        # normalization, while remaining inside the public 0..6 input gate.
        plinth: index.zero?, drawers: index + 5, shelves: index + 5,
        hide_interior: false, open: 0
      )
      spec = {
        category: data[:category], width: data[:width],
        height: data[:height], depth: data[:depth],
        front: builder::FREESTANDING_WASHING_MACHINE_600_FRONT.to_sym,
        drawers: index + 5, shelves: index + 5,
        wall: data[:wall],
        name: "KCS MCP Incoming Washing Machine Host #{index + 1}"
      }
      definition = builder.build(model, spec, data[:style], finish, opts)
      unless definition
        raise "freestanding washing machine #{index + 1} did not build."
      end

      expected = {
        'category' => 'Accessories',
        'width' => builder::FREESTANDING_WASHING_MACHINE_600_WIDTH.to_i,
        'height' => builder::FREESTANDING_WASHING_MACHINE_600_HEIGHT.to_i,
        'depth' => builder::FREESTANDING_WASHING_MACHINE_600_DEPTH.to_i,
        'front' => builder::FREESTANDING_WASHING_MACHINE_600_FRONT,
        'drawers' => 0,
        'shelves' => 0
      }
      normalized = expected.all? do |key, value|
        definition.get_attribute(builder::ADICT, key) == value
      end
      unless normalized
        raise "freestanding washing machine #{index + 1} did not retain " \
              'its fixed 600 x 659 x 850 mm envelope.'
      end

      direct_components = definition.entities.to_a.select do |entity|
        entity.is_a?(Sketchup::ComponentInstance)
      end
      unless direct_components.length == 1 &&
             direct_components.first.name.to_s == WASHING_MACHINE_BOM_FAMILY
        names = direct_components.map { |entity| entity.name.to_s }
        raise "freestanding washing machine #{index + 1} has direct " \
              "components #{names.inspect}; expected one " \
              "#{WASHING_MACHINE_BOM_FAMILY.inspect}."
      end
      purchased = direct_components.first
      validate_freestanding_washing_machine_geometry!(
        builder, purchased, index + 1
      )
      purchased_definitions << purchased.definition

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 4500.0 * builder::MM, 0]
        )
      )
      unless instance
        raise "freestanding washing machine #{index + 1} did not place."
      end
      instance.name = "KCS MCP Freestanding Washing Machine #{index + 1}"
    end

    unless purchased_definitions.length == 2 &&
           purchased_definitions.first.equal?(purchased_definitions.last)
      raise 'Draft and ultra closed-washing-machine builds did not reuse one ' \
            'purchased-product definition.'
    end

    open_finish = builder.material(
      model, 'KCS MCP Washing Machine Unplaced Open Finish', '#c2b6aa'
    )
    open_options = acceptance_options('#c2b6aa').merge(
      detail_quality: 'draft', panel_thickness: 30.0,
      back_thickness: 2.0, service_void: 220.0,
      countertop: true, sink: true, plinth: true,
      drawers: 4, shelves: 6, open: 100
    )
    open_spec = {
      category: 'Tall', width: 1800, height: 2600, depth: 300,
      front: builder::FREESTANDING_WASHING_MACHINE_600_FRONT.to_sym,
      drawers: 4, shelves: 6, wall: true,
      name: 'KCS MCP Unplaced Open Washing Machine Signature Check'
    }
    open_definition = builder.build(
      model, open_spec, 'shaker', open_finish, open_options
    )
    raise 'unplaced open washing machine did not build.' unless open_definition

    open_components = open_definition.entities.to_a.select do |entity|
      entity.is_a?(Sketchup::ComponentInstance)
    end
    unless open_components.length == 1
      raise 'unplaced open washing machine does not contain one purchased component.'
    end
    open_purchased = open_components.first
    if open_purchased.definition.equal?(purchased_definitions.first)
      raise 'Open and closed washing machines reused one presentation definition.'
    end
    open_degrees = entity_attribute(
      open_purchased, builder::ADICT, 'washing_machine_door_open_degrees'
    ).to_f
    unless (open_degrees -
            builder::FREESTANDING_WASHING_MACHINE_600_DOOR_OPEN_DEGREES).abs <= 0.02
      raise "Unplaced open washing machine is #{open_degrees} degrees; " \
            "expected #{builder::FREESTANDING_WASHING_MACHINE_600_DOOR_OPEN_DEGREES}."
    end
  end

  # The exterior hood replaces a complete wall cabinet. Contradictory incoming
  # dimensions, categories and construction options must normalize to one
  # 600 mm planning slot containing the same centered 598 mm purchased product.
  def build_test_wall_mounted_hoods(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        category: 'Base', width: 800, height: 900, depth: 619,
        wall: false, style: 'shaker', quality: 'draft', x: 0,
        finish: '#d8cec2', panel_thickness: 25.0, service_void: 0.0
      },
      {
        category: 'Tall', width: 1200, height: 2280, depth: 750,
        wall: true, style: 'smooth', quality: 'ultra', x: 900,
        finish: '#8fa49d', panel_thickness: 12.0, service_void: 150.0
      }
    ]

    purchased_definitions = []
    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Wall Hood Incoming Finish #{index + 1}",
        data[:finish]
      )
      opts = acceptance_options(data[:finish]).merge(
        detail_quality: data[:quality],
        panel_thickness: data[:panel_thickness],
        service_void: data[:service_void],
        countertop: index.zero?, sink: index.zero?, plinth: index.zero?,
        drawers: index + 4, shelves: index + 5
      )
      spec = {
        category: data[:category], width: data[:width],
        height: data[:height], depth: data[:depth],
        front: builder::WALL_MOUNTED_HOOD_598_FRONT.to_sym,
        drawers: index + 4, shelves: index + 5,
        wall: data[:wall],
        name: "KCS MCP Incoming Exterior Hood Host #{index + 1}"
      }
      definition = builder.build(model, spec, data[:style], finish, opts)
      raise "exterior wall hood #{index + 1} did not build." unless definition

      expected = {
        'category' => 'Wall',
        'width' => builder::WALL_MOUNTED_HOOD_598_SLOT_WIDTH.to_i,
        'height' => builder::WALL_MOUNTED_HOOD_598_MIN_EXHAUST_HEIGHT.to_i,
        'depth' => builder::WALL_MOUNTED_HOOD_598_DEPTH.to_i,
        'front' => builder::WALL_MOUNTED_HOOD_598_FRONT,
        'drawers' => 0,
        'shelves' => 0,
        'wall' => true
      }
      normalized = expected.all? do |key, value|
        definition.get_attribute(builder::ADICT, key) == value
      end
      unless normalized
        raise "exterior wall hood #{index + 1} did not retain its fixed planning envelope."
      end

      purchased = definition.entities.to_a.find do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.name.to_s == WALL_MOUNTED_HOOD_BOM_FAMILY
      end
      unless purchased
        raise "exterior wall hood #{index + 1} has no purchased-product component."
      end
      validate_wall_mounted_hood_geometry!(builder, purchased, index + 1)
      purchased_definitions << purchased.definition

      offset = purchased.transformation.origin.x.to_f / builder::MM.to_f
      unless (offset - 1.0).abs <= 0.05
        raise "exterior wall hood #{index + 1} is offset #{offset.round(3)} mm; expected 1 mm."
      end

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 8200.0 * builder::MM, 0]
        )
      )
      raise "exterior wall hood #{index + 1} did not place." unless instance

      instance.name = "KCS MCP Exterior Wall Hood #{index + 1}"
    end

    unless purchased_definitions.length == 2 &&
           purchased_definitions.first.equal?(purchased_definitions.last)
      raise 'Draft and ultra exterior wall hoods did not reuse one product definition.'
    end
  end

  # The fixed Built-In Combi Microwave must ignore every hostile cabinet option, retain its
  # published product dimensions, and aggregate draft/ultra standalone builds
  # plus one exact oven-hosted copy as one purchased Hardware definition. Its
  # 39 mm handle projection is validated as collision geometry outside the
  # official 568 mm product-depth stamp. The hosted copy additionally proves
  # the open-rear, unscaled-envelope and 550 mm installation-depth contract.
  def build_test_combi_microwaves(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        category: 'Base', width: 1200, height: 880, depth: 750,
        wall: true, style: 'scandi', quality: 'draft', x: 0,
        finish: '#d6d0c8'
      },
      {
        category: 'Tall', width: 300, height: 2280, depth: 389,
        wall: false, style: 'shaker', quality: 'ultra', x: 800,
        finish: '#8fa6a0'
      }
    ]

    purchased_definitions = []
    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Combi Incoming Finish #{index + 1}",
        data[:finish]
      )
      opts = acceptance_options(data[:finish]).merge(
        detail_quality: data[:quality],
        panel_thickness: index.zero? ? 12.0 : 25.0,
        service_void: index.zero? ? 0.0 : 150.0,
        countertop: index.zero?,
        sink: index.zero?,
        plinth: index.zero?,
        shelves: index + 4,
        drawers: index + 5,
        hide_interior: !index.zero?
      )
      spec = {
        category: data[:category],
        width: data[:width],
        height: data[:height],
        depth: data[:depth],
        front: builder::COMBI_MICROWAVE_595_FRONT.to_sym,
        drawers: index + 5,
        wall: data[:wall],
        name: "KCS MCP Incoming Combi Host #{index + 1}"
      }
      definition = builder.build(model, spec, data[:style], finish, opts)
      raise "Built-In Combi Microwave #{index + 1} did not build." unless definition

      expected = {
        'category' => 'Accessories',
        'width' => builder::COMBI_MICROWAVE_595_WIDTH.to_i,
        'height' => builder::COMBI_MICROWAVE_595_HEIGHT.to_i,
        'depth' => builder::COMBI_MICROWAVE_595_DEPTH.to_i,
        'front' => builder::COMBI_MICROWAVE_595_FRONT
      }
      normalized = expected.all? do |key, value|
        definition.get_attribute(builder::ADICT, key) == value
      end
      unless normalized
        raise "Built-In Combi Microwave #{index + 1} did not retain its fixed envelope."
      end

      purchased = definition.entities.to_a.find do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.name.to_s == COMBI_MICROWAVE_595_BOM_FAMILY
      end
      unless purchased
        raise "Built-In Combi Microwave #{index + 1} has no purchased-product component."
      end
      validate_combi_microwave_geometry!(builder, purchased, index + 1)
      purchased_definitions << purchased.definition

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 5500.0 * builder::MM, 0]
        )
      )
      raise "Built-In Combi Microwave #{index + 1} did not place." unless instance

      instance.name = "KCS MCP Built-In Combi Microwave #{index + 1}"
    end

    host_finish = builder.material(
      model, 'KCS MCP Hosted Combi Cabinet Front', '#b8aca0'
    )
    host_opts = acceptance_options('#b8aca0').merge(
      appliance_model: 'built_in_combi_microwave_595',
      panel_thickness: 18.0,
      front_thickness: 19.0,
      back_thickness: 6.0,
      drawers: 1,
      shelves: 0,
      countertop: false,
      sink: false,
      plinth: true,
      detail_quality: 'standard'
    )
    host_spec = {
      category: 'Base',
      width: 600,
      height: 880,
      depth: 619,
      front: :oven_housing,
      drawers: 1,
      plinth_h: 80,
      wall: false,
      name: 'KCS MCP Hosted Combi Oven Cabinet'
    }
    host_definition = builder.build(
      model, host_spec, 'smooth', host_finish, host_opts
    )
    raise 'Hosted combi oven cabinet did not build.' unless host_definition

    appliances = direct_named_child(host_definition, 'Appliances')
    unless appliances
      child_names = direct_children(host_definition).map do |entity|
        entity.respond_to?(:name) ? entity.name.to_s : entity.class.to_s
      end
      stamped_model = host_definition.get_attribute(
        builder::ADICT, 'appliance_model'
      )
      stamped_geometry = %w[
        width height depth plinth_h panel_thickness front_thickness
        front_reveal service_void
      ].each_with_object({}) do |key, values|
        values[key] = host_definition.get_attribute(builder::ADICT, key)
      end
      raise 'Hosted combi oven cabinet has no direct Appliances container. ' \
            "Requested selector: #{host_opts[:appliance_model].inspect}; " \
            "stamped selector: #{stamped_model.inspect}; " \
            "stamped geometry: #{stamped_geometry.inspect}; " \
            "direct children: #{child_names.inspect}."
    end

    hosted_products = direct_children(appliances).select do |entity|
      entity.is_a?(Sketchup::ComponentInstance) &&
        entity.name.to_s == COMBI_MICROWAVE_595_BOM_FAMILY
    end
    unless hosted_products.length == 1
      raise 'Hosted combi oven cabinet does not contain exactly one direct ' \
            "#{COMBI_MICROWAVE_595_BOM_FAMILY} component under Appliances."
    end
    hosted_product = hosted_products.first
    validate_combi_microwave_geometry!(builder, hosted_product, 'hosted')
    validate_hosted_combi_microwave!(
      builder, host_definition, appliances, hosted_product
    )
    purchased_definitions << hosted_product.definition

    host_instance = model.entities.add_instance(
      host_definition,
      Geom::Transformation.translation(
        [1800.0 * builder::MM, 5500.0 * builder::MM, 0]
      )
    )
    raise 'Hosted combi oven cabinet did not place.' unless host_instance

    host_instance.name = 'KCS MCP Hosted Combi Oven Cabinet'

    shared_product = purchased_definitions.length == 3 &&
                     purchased_definitions.all? { |definition|
                       definition.equal?(purchased_definitions.first)
                     }
    unless shared_product
      raise 'Standalone and hosted Built-In Combi Microwave builds did not reuse one product definition.'
    end
  end

  # Two differently finished and sized host modules must retain the same exact
  # purchased 598 x 550 x 815 mm machine definition. Each host gets one
  # full-height style-driven furniture door and a separate plinth; a decorative
  # top infill is not part of a fully integrated installation.
  def build_test_dishwashers(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        width: 600, height: 820, depth: 619,
        style: 'shaker', quality: 'draft', x: 0,
        finish: '#d8d0c5', panel_thickness: 18.0,
        front_thickness: 19.0, joinery: 'confirmat', plinth_h: 80
      },
      {
        width: 800, height: 920, depth: 640,
        style: 'smooth', quality: 'ultra', x: 900,
        finish: '#88a39c', panel_thickness: 25.0,
        front_thickness: 22.0, joinery: 'dowel', plinth_h: 80
      }
    ]

    purchased_definitions = []
    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Dishwasher Front #{index + 1}", data[:finish]
      )
      opts = acceptance_options(data[:finish]).merge(
        detail_quality: data[:quality],
        panel_thickness: data[:panel_thickness],
        front_thickness: data[:front_thickness],
        joinery: data[:joinery],
        countertop: true,
        countertop_thickness: index.zero? ? 20.0 : 30.0,
        plinth: true,
        base: 'plinth',
        open: 0,
        shelves: 0,
        drawers: 0
      )
      spec = {
        category: 'Base',
        width: data[:width],
        height: data[:height],
        depth: data[:depth],
        front: builder::BUILT_IN_DISHWASHER_598_FRONT.to_sym,
        drawers: 0,
        shelves: 0,
        plinth_h: data[:plinth_h],
        name: "KCS MCP Incoming Dishwasher Host #{index + 1}"
      }
      definition = builder.build(model, spec, data[:style], finish, opts)
      raise "dishwasher #{index + 1} did not build." unless definition

      expected = {
        'category' => 'Base',
        'width' => builder::BUILT_IN_DISHWASHER_HOST_WIDTH.to_i,
        'front' => builder::BUILT_IN_DISHWASHER_598_FRONT,
        'drawers' => 0
      }
      unless expected.all? do |key, value|
               definition.get_attribute(builder::ADICT, key) == value
             end
        raise "dishwasher #{index + 1} did not retain its host contract."
      end

      fit = builder.built_in_dishwasher_host_fit(
        definition.get_attribute(builder::ADICT, 'width'),
        definition.get_attribute(builder::ADICT, 'depth'),
        definition.get_attribute(builder::ADICT, 'height'),
        data[:front_thickness]
      )
      raise "dishwasher #{index + 1} host does not fit: #{fit[:reason]}" unless fit[:fits]

      purchased = definition.entities.to_a.find do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.name.to_s == DISHWASHER_BOM_FAMILY
      end
      unless purchased
        raise "dishwasher #{index + 1} has no purchased-product component."
      end
      validate_dishwasher_geometry!(builder, purchased, index + 1)
      purchased_definitions << purchased.definition

      unless named_descendant(definition, 'Dishwasher Furniture Front') &&
             !named_descendant(definition, 'Dishwasher Top Infill')
        raise "dishwasher #{index + 1} is missing its manufactured furniture parts."
      end
      validate_dishwasher_furniture_front!(builder, definition, data, index + 1)

      rails = ['Top Rail Front', 'Top Rail Back'].map do |name|
        named_descendant(definition, name)
      end
      rail_z = data[:height] - data[:panel_thickness]
      if rail_z < builder::BUILT_IN_DISHWASHER_OPENING_HEIGHT
        raise 'A worktop rail intrudes into the dishwasher opening.' if rails.any?
      elsif !rails.all?
        raise 'The taller dishwasher host lost its worktop rails.'
      end

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 7000.0 * builder::MM, 0]
        )
      )
      raise "dishwasher #{index + 1} did not place." unless instance

      instance.name = "KCS MCP Dishwasher #{index + 1}"
    end

    unless purchased_definitions.length == 2 &&
           purchased_definitions.first.equal?(purchased_definitions.last)
      raise 'Draft and ultra dishwasher hosts did not reuse one product definition.'
    end
  end

  # The bar fridge is the whole 600 mm floor bay, not a cabinet carcass with a
  # decorative appliance face. Build it through two hostile Base inputs so the
  # live worker must see two instances of one exact purchased Hardware product
  # and none of its realistic interior, glass, shelf, light, fan or grille
  # groups as separate manufactured rows.
  def build_test_bar_fridges(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        style: 'shaker', quality: 'draft', x: 0,
        finish: '#d8d0c5', panel_thickness: 18.0,
        front_thickness: 19.0, joinery: 'confirmat', base: 'plinth'
      },
      {
        style: 'smooth', quality: 'ultra', x: 900,
        finish: '#88a39c', panel_thickness: 25.0,
        front_thickness: 22.0, joinery: 'dowel', base: 'island_base'
      }
    ]

    purchased_definitions = []
    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Bar Fridge Incoming Finish #{index + 1}",
        data[:finish]
      )
      opts = acceptance_options(data[:finish]).merge(
        detail_quality: data[:quality],
        panel_thickness: data[:panel_thickness],
        front_thickness: data[:front_thickness],
        joinery: data[:joinery],
        countertop: false,
        plinth: true,
        base: data[:base],
        open: 0,
        hinge: 'right',
        shelves: index + 5,
        drawers: index + 6,
        left_side_panel: 'cover',
        right_side_panel: 'end',
        upstand: true,
        mat_mode: index.zero? ? 'fronts' : 'full'
      )
      spec = {
        category: 'Wall',
        width: index.zero? ? 550 : 800,
        height: 900,
        depth: 619,
        front: builder::UNDER_COUNTER_FRIDGE_FRONT.to_sym,
        drawers: index + 6,
        shelves: index + 5,
        wall: true,
        plinth_h: 80,
        name: "KCS MCP Incoming Bar Fridge Host #{index + 1}"
      }
      definition = builder.build(model, spec, data[:style], finish, opts)
      raise "bar fridge #{index + 1} did not build." unless definition

      expected = {
        'category' => 'Base',
        'width' => builder::UNDER_COUNTER_FRIDGE_HOST_WIDTH.to_i,
        'height' => 900,
        'depth' => 619,
        'front' => builder::UNDER_COUNTER_FRIDGE_FRONT,
        'drawers' => 0
      }
      unless expected.all? do |key, value|
               definition.get_attribute(builder::ADICT, key) == value
             end
        raise "bar fridge #{index + 1} did not retain its canonical Base contract."
      end

      fit = builder.under_counter_fridge_host_fit(
        definition.get_attribute(builder::ADICT, 'width'),
        definition.get_attribute(builder::ADICT, 'depth'),
        definition.get_attribute(builder::ADICT, 'height'),
        data[:front_thickness]
      )
      raise "bar fridge #{index + 1} host does not fit: #{fit[:reason]}" unless fit[:fits]

      purchased = definition.entities.to_a.find do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.name.to_s == BAR_FRIDGE_BOM_FAMILY
      end
      unless purchased
        raise "bar fridge #{index + 1} has no purchased-product component."
      end
      validate_bar_fridge_geometry!(builder, purchased, index + 1)
      purchased_definitions << purchased.definition

      leaves = manufacturing_leaf_paths(definition)
      unless leaves.length == 1 && leaves.first['entity'].equal?(purchased)
        raise "bar fridge #{index + 1} leaked cabinet or presentation parts " \
              'outside its one purchased-product boundary.'
      end

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 7900.0 * builder::MM, 0]
        )
      )
      raise "bar fridge #{index + 1} did not place." unless instance

      instance.name = "KCS MCP Built-In Bar Fridge #{index + 1}"
    end

    unless purchased_definitions.length == 2 &&
           purchased_definitions.first.equal?(purchased_definitions.last)
      raise 'Draft and ultra bar-fridge hosts did not reuse one product definition.'
    end
  end

  # Two equivalent 400 x 2080 mm front-attached larders use different cabinet
  # styles and preview qualities but must share one purchased mechanism
  # definition. The linked furniture panels remain manufactured leaves while
  # every basket and runner visual stays below the one Hardware boundary.
  def build_test_pantry_pullouts(model)
    builder = KitchenCrafter::Builder
    cases = [
      { style: 'scandi', quality: 'draft', finish: '#d8d0c5', x: 0 },
      { style: 'shaker', quality: 'ultra', finish: '#88a39c', x: 650 }
    ]
    purchased_definitions = []

    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Pull-Out Pantry Front #{index + 1}", data[:finish]
      )
      opts = acceptance_options(data[:finish]).merge(
        detail_quality: data[:quality],
        panel_thickness: 18.0,
        front_thickness: 19.0,
        back_thickness: 16.0,
        joinery: index.zero? ? 'confirmat' : 'dowel',
        countertop: false,
        plinth: true,
        base: 'plinth',
        open: 0,
        shelves: 0,
        drawers: 0
      )
      spec = {
        category: 'Tall', width: 400, height: 2080, depth: 619,
        front: builder::PANTRY_PULLOUT_FRONT.to_sym,
        drawers: 0, shelves: 0, plinth_h: 80,
        name: "KCS MCP Pull-Out Pantry #{index + 1}"
      }
      definition = builder.build(model, spec, data[:style], finish, opts)
      raise "pull-out pantry #{index + 1} did not build." unless definition

      expected = {
        'category' => 'Tall', 'width' => 400,
        'front' => builder::PANTRY_PULLOUT_FRONT,
        'drawers' => 0, 'shelves' => 0,
        'pantry_pullout_tray_count' => 6,
        'pantry_pullout_full_extension' => true,
        'pantry_pullout_soft_close' => true
      }
      unless expected.all? do |key, value|
               definition.get_attribute(builder::ADICT, key) == value
             end
        raise "pull-out pantry #{index + 1} lost its host contract."
      end

      moving = exact_named_descendant(definition, builder::PANTRY_PULLOUT_NAME)
      unless moving && moving.is_a?(Sketchup::ComponentInstance)
        raise "pull-out pantry #{index + 1} has no moving carrier."
      end
      purchased = exact_named_descendant(
        moving, builder::PANTRY_PULLOUT_HARDWARE_NAME
      )
      unless purchased && purchased.is_a?(Sketchup::ComponentInstance)
        raise "pull-out pantry #{index + 1} has no purchased system component."
      end
      missing = PANTRY_PULLOUT_INTERNAL_NAMES.reject do |name|
        exact_named_descendant(purchased, name)
      end
      unless missing.empty?
        raise "pull-out pantry #{index + 1} is missing: #{missing.join(', ')}."
      end
      unless manufacturing_leaf_count(purchased.definition).zero?
        raise "pull-out pantry #{index + 1} leaked visual internals into manufacturing leaves."
      end
      ['Pull-Out Pantry Front Lower',
       'Pull-Out Pantry Front Upper'].each do |name|
        unless exact_named_descendants(moving, name).length == 1
          raise "pull-out pantry #{index + 1} is missing linked furniture panel #{name}."
        end
      end
      purchased_definitions << purchased.definition

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 9300.0 * builder::MM, 0]
        )
      )
      raise "pull-out pantry #{index + 1} did not place." unless instance

      instance.name = "KCS MCP Pull-Out Pantry #{index + 1}"
    end

    unless purchased_definitions.length == 2 &&
           purchased_definitions.first.equal?(purchased_definitions.last)
      raise 'Equivalent pull-out pantry hosts did not reuse one product definition.'
    end
  end

  # Each cabinet front/carcass follows its own style and construction options,
  # while each fixed organizer remains one reusable purchased Hardware item.
  # Build two of both families so the real worker must aggregate each to qty 2.
  def build_test_waste_sorting_modules(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        front: builder::PULLOUT_WASTE_SORTING_600_FRONT,
        style: 'shaker', quality: 'draft', x: 0,
        height: 880, depth: 619, finish: '#d8d0c5',
        panel_thickness: 18.0, front_thickness: 19.0,
        back_thickness: 16.0, joinery: 'confirmat'
      },
      {
        front: builder::PULLOUT_WASTE_SORTING_600_FRONT,
        style: 'smooth', quality: 'ultra', x: 800,
        height: 920, depth: 640, finish: '#88a39c',
        panel_thickness: 22.0, front_thickness: 22.0,
        back_thickness: 8.0, joinery: 'dowel'
      },
      {
        front: builder::UNDER_SINK_WASTE_SORTING_600_FRONT,
        style: 'shaker', quality: 'draft', x: 1700,
        height: 880, depth: 619, finish: '#d7d0c2',
        panel_thickness: 18.0, front_thickness: 19.0,
        back_thickness: 16.0, joinery: 'confirmat'
      },
      {
        front: builder::UNDER_SINK_WASTE_SORTING_600_FRONT,
        style: 'scandi', quality: 'ultra', x: 2500,
        height: 940, depth: 650, finish: '#9aafa6',
        panel_thickness: 25.0, front_thickness: 22.0,
        back_thickness: 8.0, joinery: 'dowel'
      }
    ]
    purchased_definitions = Hash.new { |hash, key| hash[key] = [] }

    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Waste Front #{index + 1}", data[:finish]
      )
      under_sink =
        data[:front] == builder::UNDER_SINK_WASTE_SORTING_600_FRONT
      fixed_drawers = under_sink ? 1 : 2
      opts = acceptance_options(data[:finish]).merge(
        detail_quality: data[:quality],
        panel_thickness: data[:panel_thickness],
        front_thickness: data[:front_thickness],
        back_thickness: data[:back_thickness],
        joinery: data[:joinery],
        countertop: true,
        countertop_thickness: index.even? ? 20.0 : 30.0,
        sink: under_sink,
        sink_model: builder::APRON_CERAMIC_SINK_MODEL,
        plinth: true,
        base: 'plinth',
        open: 0,
        shelves: 0,
        drawers: fixed_drawers
      )
      spec = {
        category: 'Base', width: 600, height: data[:height],
        depth: data[:depth], front: data[:front].to_sym,
        drawers: fixed_drawers, shelves: 0, plinth_h: 80,
        name: "KCS MCP Incoming Waste Host #{index + 1}"
      }
      definition = builder.build(model, spec, data[:style], finish, opts)
      raise "waste sorting host #{index + 1} did not build." unless definition

      expected_drawers = under_sink ? 1 : 2
      expected_model = under_sink ?
        builder::UNDER_SINK_WASTE_SORTING_20L_MODEL :
        builder::WASTE_SORTING_40L_MODEL
      expected = {
        'category' => 'Base', 'width' => 600,
        'front' => data[:front], 'drawers' => expected_drawers,
        'shelves' => 0, 'waste_product_model' => expected_model
      }
      unless expected.all? do |key, value|
               definition.get_attribute(builder::ADICT, key) == value
             end
        raise "waste sorting host #{index + 1} lost its fixed contract."
      end

      fit = builder.waste_sorting_host_fit(
        data[:front],
        definition.get_attribute(builder::ADICT, 'width'),
        definition.get_attribute(builder::ADICT, 'depth'),
        definition.get_attribute(builder::ADICT, 'height'),
        data[:front_thickness]
      )
      unless fit[:fits]
        raise "waste sorting host #{index + 1} does not fit: #{fit[:reason]}"
      end

      family = under_sink ?
        builder::UNDER_SINK_WASTE_SORTING_20L_HARDWARE_NAME :
        builder::WASTE_SORTING_40L_HARDWARE_NAME
      purchased = named_descendant(definition, family)
      unless purchased && purchased.is_a?(Sketchup::ComponentInstance)
        raise "waste sorting host #{index + 1} has no purchased organizer."
      end
      validate_waste_sorting_geometry!(builder, purchased, data[:front],
                                       index + 1)
      purchased_definitions[family] << purchased.definition

      moving_pullout = under_sink ? 'Under-Sink Waste Pull-Out' :
                                    'Waste Sorting Pull-Out'
      waste_pullout = exact_named_descendant(definition, moving_pullout)
      unless waste_pullout
        raise "waste sorting host #{index + 1} has no moving pull-out."
      end
      if under_sink && !named_descendant(definition, 'Under-Sink False Front')
        raise "under-sink waste host #{index + 1} has no fixed false front."
      end
      generic_runner_pairs = exact_named_descendants(
        definition, DRAWER_RUNNER_BOM_FAMILY
      )
      expected_generic_pairs = under_sink ? 0 : 1
      unless generic_runner_pairs.length == expected_generic_pairs
        raise "waste sorting host #{index + 1} has " \
              "#{generic_runner_pairs.length} generic drawer runner pairs; " \
              "expected #{expected_generic_pairs}."
      end
      unless exact_named_descendants(
               waste_pullout, DRAWER_RUNNER_BOM_FAMILY
             ).empty?
        raise "waste sorting host #{index + 1} duplicated a generic runner " \
              'inside the purchased lower pull-out.'
      end

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 8500.0 * builder::MM, 0]
        )
      )
      raise "waste sorting host #{index + 1} did not place." unless instance

      instance.name = "KCS MCP Waste Sorting #{index + 1}"
    end

    purchased_definitions.each do |family, definitions|
      unless definitions.length == 2 &&
             definitions.first.equal?(definitions.last)
        raise "The two #{family} hosts did not reuse one product definition."
      end
    end
  end

  # Ordinary drawers use one purchased runner-pair component per working
  # drawer. Five-, three-, and two-drawer banks exercise the shallow, medium,
  # and deep box families, while their preview amounts exercise closed,
  # partially extended, and fully extended stage positions.
  def build_test_drawer_families(model)
    builder = KitchenCrafter::Builder
    cases = [
      { drawers: 5, family: 'shallow', open: 0, x: 0,
        box_type: 'timber', finish: '#d8d2c8' },
      { drawers: 3, family: 'medium', open: 60, x: 800,
        box_type: 'metal', finish: '#a9b8b1' },
      { drawers: 2, family: 'deep', open: 100, x: 1600,
        box_type: 'glass_sided', finish: '#c2b5aa' }
    ]

    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Drawer Front #{index + 1}", data[:finish]
      )
      opts = acceptance_options(data[:finish]).merge(
        drawers: data[:drawers], shelves: 0,
        drawer_box_type: data[:box_type], open: data[:open],
        countertop: false, plinth: true, base: 'plinth'
      )
      spec = {
        category: 'Base', width: 600, height: 880, depth: 619,
        front: :drawers, drawers: data[:drawers], shelves: 0,
        name: "KCS MCP #{data[:family].capitalize} Drawer Bank"
      }
      definition = builder.build(model, spec, 'shaker', finish, opts)
      raise "#{data[:family]} drawer bank did not build." unless definition

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 10_000.0 * builder::MM, 0]
        )
      )
      raise "#{data[:family]} drawer bank did not place." unless instance

      instance.name = "KCS MCP #{data[:family].capitalize} Drawer Bank"
    end
  end

  # INTEGRATED_HOOD is one purchased appliance reused by three presentation paths:
  # the standalone catalog accessory, the 400 mm low wall host, and the 600 mm
  # high wall host. The hosts remain ordinary style-driven cabinets; only the
  # nested appliance is shared and counted as Hardware.
  def build_test_integrated_hood_hoods(model)
    builder = KitchenCrafter::Builder
    cases = [
      {
        front: builder::INTEGRATED_HOOD_STANDALONE_FRONT.to_sym,
        category: 'Accessories', width: 599, height: 358, depth: 245,
        style: 'smooth', x: 0
      },
      {
        front: builder::INTEGRATED_HOOD_LOW_FRONT.to_sym,
        category: 'Wall', width: 600, height: 400, depth: 389,
        style: 'scandi', x: 800
      },
      {
        front: builder::INTEGRATED_HOOD_HIGH_FRONT.to_sym,
        category: 'Wall', width: 600, height: 600, depth: 389,
        style: 'shaker', x: 1600
      }
    ]

    purchased_definitions = []
    cases.each_with_index do |data, index|
      finish = builder.material(
        model, "KCS MCP Hood Finish #{index + 1}", '#e1dfd8'
      )
      opts = acceptance_options('#e1dfd8').merge(
        countertop: false,
        sink: false,
        plinth: false,
        shelves: index + 1,
        detail_quality: 'standard'
      )
      spec = {
        category: data[:category],
        width: data[:width],
        height: data[:height],
        depth: data[:depth],
        front: data[:front],
        drawers: 0,
        wall: data[:category] == 'Wall',
        name: "KCS MCP INTEGRATED_HOOD #{index + 1}"
      }
      definition = builder.build(model, spec, data[:style], finish, opts)
      raise "INTEGRATED_HOOD build #{index + 1} failed." unless definition

      expected_front = data[:front].to_s
      expected = {
        'category' => data[:category],
        'width' => data[:width],
        'height' => data[:height],
        'depth' => data[:depth],
        'front' => expected_front
      }
      unless expected.all? do |key, value|
               definition.get_attribute(builder::ADICT, key) == value
             end
        raise "INTEGRATED_HOOD build #{index + 1} did not retain its fixed envelope."
      end

      purchased = definition.entities.to_a.find do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.name.to_s == INTEGRATED_HOOD_BOM_FAMILY
      end
      unless purchased
        raise "INTEGRATED_HOOD build #{index + 1} has no purchased-product component."
      end
      validate_integrated_hood_geometry!(builder, purchased, index + 1)
      validate_integrated_hood_host_carcass!(builder, definition, purchased, index + 1) if
        data[:category] == 'Wall'
      purchased_definitions << purchased.definition

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 4500.0 * builder::MM, 0]
        )
      )
      raise "INTEGRATED_HOOD build #{index + 1} did not place." unless instance

      instance.name = "KCS MCP INTEGRATED_HOOD #{index + 1}"
    end

    unless purchased_definitions.length == 3 &&
           purchased_definitions.uniq.length == 1
      raise 'Standalone, low-host, and high-host INTEGRATED_HOOD builds did not reuse one product definition.'
    end
  end

  # Each gas hob is one fixed purchased Hardware part. Build each family twice
  # with deliberately contradictory incoming cabinet sizes, styles, finishes,
  # detail levels, and construction settings. The outer product envelope must
  # normalize to its registry data and both copies must reuse one definition.
  def build_test_gas_hobs(model)
    builder = KitchenCrafter::Builder
    families = [
      { front: builder::GAS_HOB_600_FRONT, x: 0.0 },
      { front: builder::GAS_HOB_780_FRONT, x: 1700.0 }
    ]

    families.each_with_index do |family, family_index|
      product = builder.cooktop_product(family[:front])
      raise "Gas hob product #{family[:front]} is not registered." unless product

      purchased_definitions = []
      2.times do |copy_index|
        finish_value = copy_index.zero? ? '#d8d0c5' : '#8fa6a0'
        finish = builder.material(
          model,
          "KCS MCP Gas Hob Incoming Finish #{family_index + 1}-#{copy_index + 1}",
          finish_value
        )
        opts = acceptance_options(finish_value).merge(
          detail_quality: copy_index.zero? ? 'draft' : 'ultra',
          panel_thickness: copy_index.zero? ? 12.0 : 25.0,
          countertop_thickness: copy_index.zero? ? 20.0 : 40.0,
          countertop: !copy_index.zero?,
          sink: !copy_index.zero?,
          plinth: copy_index.zero?,
          drawers: copy_index + 4,
          shelves: copy_index + 3,
          hide_interior: !copy_index.zero?
        )
        spec = {
          category: copy_index.zero? ? 'Tall' : 'Base',
          width: copy_index.zero? ? 300 : 1200,
          height: copy_index.zero? ? 2280 : 880,
          depth: copy_index.zero? ? 389 : 750,
          front: family[:front].to_sym,
          drawers: copy_index + 4,
          wall: copy_index.zero?,
          name: "KCS MCP Incoming Gas Hob #{family_index + 1}-#{copy_index + 1}"
        }
        definition = builder.build(
          model, spec, copy_index.zero? ? 'scandi' : 'shaker', finish, opts
        )
        raise "Gas hob #{family[:front]} copy #{copy_index + 1} did not build." unless definition

        expected_stamp = {
          'category' => 'Accessories',
          'width' => product[:width].to_i,
          'height' => product[:depth].to_i,
          'depth' => product[:height].to_i,
          'front' => family[:front]
        }
        unless expected_stamp.all? do |key, value|
                 definition.get_attribute(builder::ADICT, key) == value
               end
          raise "Gas hob #{family[:front]} copy #{copy_index + 1} lost its fixed envelope."
        end

        purchased = definition.entities.to_a.find do |entity|
          entity.is_a?(Sketchup::ComponentInstance) &&
            entity.name.to_s == product[:name]
        end
        unless purchased
          raise "Gas hob #{family[:front]} copy #{copy_index + 1} has no purchased-product component."
        end
        validate_gas_hob_geometry!(
          builder, purchased, product,
          "#{family[:front]} copy #{copy_index + 1}"
        )
        purchased_definitions << purchased.definition

        instance = model.entities.add_instance(
          definition,
          Geom::Transformation.translation(
            [
              (family[:x] + copy_index * 850.0) * builder::MM,
              10_500.0 * builder::MM,
              0
            ]
          )
        )
        raise "Gas hob #{family[:front]} copy #{copy_index + 1} did not place." unless instance

        instance.name = "KCS MCP Gas Hob #{family_index + 1}-#{copy_index + 1}"
      end

      unless purchased_definitions.length == 2 &&
             purchased_definitions.first.equal?(purchased_definitions.last)
        raise "The two #{family[:front]} builds did not reuse one product definition."
      end
    end
  end

  def validate_gas_hob_geometry!(builder, purchased, product, label)
    unless purchased.is_a?(Sketchup::ComponentInstance)
      raise "Gas hob #{label} is not a ComponentInstance."
    end

    bounds = purchased.definition.bounds
    unit = builder::MM.to_f
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_max = [bounds.max.x, bounds.max.y, bounds.max.z].map do |value|
      value.to_f / unit
    end
    expected_min = [0.0, 0.0, 0.0]
    expected_max = [
      product[:width].to_f,
      product[:depth].to_f,
      product[:rendered_height].to_f
    ]
    actual_min.zip(expected_min).each do |actual, expected|
      next if (actual - expected).abs <= 0.2

      raise "Gas hob #{label} minimum bound is #{actual_min.inspect}; expected #{expected_min.inspect}."
    end
    actual_max.zip(expected_max).each do |actual, expected|
      next if (actual - expected).abs <= 0.2

      raise "Gas hob #{label} maximum bound is #{actual_max.inspect}; expected #{expected_max.inspect}."
    end

    attributes = {
      'cooktop_product_model' => product[:model],
      'cooktop_width_mm' => product[:width],
      'cooktop_depth_mm' => product[:depth],
      'cooktop_height_mm' => product[:height],
      'cooktop_surface_height_mm' => product[:surface_height],
      'cooktop_mounting_plane_height_mm' => product[:mounting_plane_height],
      'cooktop_rendered_height_mm' => product[:rendered_height],
      'cooktop_required_host_width_mm' => product[:required_host_width],
      'cooktop_min_host_depth_mm' => product[:min_host_depth],
      'cooktop_cutout_width_mm' => product[:cutout_width],
      'cooktop_cutout_depth_mm' => product[:cutout_depth],
      'cooktop_cutout_radius_mm' => product[:cutout_radius],
      'cooktop_burner_count' => product[:burner_count],
      'cooktop_burner_outputs_kw' => product[:burner_outputs_kw].join(','),
      'cooktop_flame_safety' => product[:flame_safety]
    }
    unless attributes.all? do |key, expected|
             purchased.definition.get_attribute(builder::ADICT, key) == expected
           end
      raise "Gas hob #{label} lost its product metadata."
    end

    direct = direct_children(purchased)
    required_direct = [
      'Recessed Steel Valve Box',
      'Removable Underside Service Cover',
      '1.5 V D-Cell Battery Housing',
      'Low-Pressure Gas Inlet and Hose Barb',
      'Continuous Hob Mounting Gasket',
      'Black Tempered-Glass Surface',
      'Four Bevelled Glass Edge Highlights'
    ]
    required_direct.each do |name|
      unless direct.any? { |entity| entity.respond_to?(:name) && entity.name.to_s == name }
        raise "Gas hob #{label} is missing #{name}."
      end
    end
    validate_gas_hob_edge_highlights!(builder, purchased, product, label)
    vents = direct_named_child(purchased, 'Bottom-Air Combustion Intake Slots')
    if product[:air_injection].to_s == 'bottom' && vents.nil?
      raise "Gas hob #{label} is missing its bottom-air intake."
    end
    if product[:air_injection].to_s != 'bottom' && vents
      raise "Gas hob #{label} incorrectly contains a bottom-air intake."
    end

    burners = direct.select do |entity|
      entity.respond_to?(:name) && entity.name.to_s.start_with?('Gas Burner ')
    end
    unless burners.length == product[:burner_count].to_i
      raise "Gas hob #{label} has #{burners.length} burners; expected #{product[:burner_count]}."
    end
    burners.each do |burner|
      [
        'Ceramic Spark Igniter',
        'Thermocouple Flame-Safety Probe',
        'Independent Cast-Iron Pan Support'
      ].each do |name|
        next if direct_named_child(burner, name)

        raise "Gas hob #{label} burner #{burner.name} is missing #{name}."
      end
    end
    controls = direct.select do |entity|
      entity.respond_to?(:name) &&
        entity.name.to_s.start_with?('Push-and-Turn Control Knob ')
    end
    unless controls.length == product[:burner_count].to_i
      raise "Gas hob #{label} has #{controls.length} controls; expected #{product[:burner_count]}."
    end
    unless manufacturing_leaf_count(purchased.definition).zero?
      raise "Gas hob #{label} leaked presentation geometry into manufacturing parts."
    end
    true
  end

  def validate_gas_hob_edge_highlights!(builder, purchased, product, label)
    matches = direct_children(purchased).select do |entity|
      entity.respond_to?(:name) &&
        entity.name.to_s == 'Four Bevelled Glass Edge Highlights'
    end
    unless matches.length == 1 && matches.first.is_a?(Sketchup::Group)
      raise "Gas hob #{label} has #{matches.length} bevelled glass-edge " \
            'highlight groups; expected one.'
    end
    highlights = matches.first
    nested = direct_children(highlights).select do |entity|
      entity.is_a?(Sketchup::Group) ||
        entity.is_a?(Sketchup::ComponentInstance)
    end
    unless nested.empty?
      raise "Gas hob #{label} edge highlights contain nested containers; " \
            'expected four direct solids.'
    end

    remaining = highlights.entities.grep(Sketchup::Face)
    components = []
    until remaining.empty?
      connected = remaining.first.all_connected.grep(Sketchup::Face)
      component = remaining.select { |face| connected.include?(face) }
      remaining -= component
      components << component
    end
    unless components.length == 4
      raise "Gas hob #{label} has #{components.length} connected bevelled " \
            'glass-edge highlight solids; expected exactly four.'
    end
    components.each_with_index do |faces, component_index|
      edges = faces.inject([]) { |all, face| all + face.edges }.uniq
      closed = edges.all? do |edge|
        (edge.faces & faces).length == 2
      end
      next if closed && faces.length > 6

      raise "Gas hob #{label} edge highlight #{component_index + 1} has " \
            "#{faces.length} faces and is #{closed ? 'closed' : 'open'}; " \
            'expected a closed bevelled solid.'
    end

    unit = builder::MM.to_f
    actual_bounds = components.map do |faces|
      points = faces.inject([]) do |all, face|
        all + face.vertices.map(&:position)
      end
      axes = [
        points.map { |point| point.x.to_f / unit },
        points.map { |point| point.y.to_f / unit },
        points.map { |point| point.z.to_f / unit }
      ]
      [axes.map(&:min), axes.map(&:max)]
    end
    width = product[:width].to_f
    depth = product[:depth].to_f
    z0 = builder.cooktop_surface_height(product) + builder::COOKTOP_LAYER_GAP
    z1 = z0 + 0.35
    expected_bounds = [
      [[7.0, 4.0, z0], [width - 7.0, 5.0, z1]],
      [[4.0, 7.0, z0], [5.0, depth - 7.0, z1]],
      [[7.0, depth - 5.0, z0], [width - 7.0, depth - 4.0, z1]],
      [[width - 5.0, 7.0, z0], [width - 4.0, depth - 7.0, z1]]
    ]
    unmatched = expected_bounds.dup
    actual_bounds.each do |actual|
      match_index = unmatched.index do |expected|
        actual[0].zip(expected[0]).all? do |value, target|
          (value - target).abs <= 0.20
        end && actual[1].zip(expected[1]).all? do |value, target|
          (value - target).abs <= 0.20
        end
      end
      unmatched.delete_at(match_index) if match_index
    end
    return if unmatched.empty?

    raise "Gas hob #{label} edge-highlight bounds are " \
          "#{actual_bounds.inspect}; expected front, left, rear, and right " \
          "solids at #{expected_bounds.inspect}."
  end

  # Exercise the collision-prone installation pictured in the issue: a 600 mm
  # built-in oven base with a 600 mm induction cooktop seated into the fitted
  # worktop. This is built after the BOM worker so it validates geometry without
  # changing the cut-list aggregation assertions above.
  def build_test_oven_cooktop(model)
    planning = KitchenCrafter::PlanningRequest
    planner = KitchenCrafter::LayoutPlanner
    builder = KitchenCrafter::Builder
    request = planning.normalize(
      'seed' => 17,
      'runs' => [{
        'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
        'room_facing_normal_status' => 'user_confirmed'
      }]
    )
    recipe = planner.generate(
      request,
      'style_id' => 'shaker',
      'seamless_worktop' => true,
      'builder_options' => { 'cooktop_oven_gap' => 10.0 }
    )
    oven = recipe['modules'].detect { |entry| entry['kind'] == 'oven' }
    raise 'The live recipe did not contain an oven base.' unless oven

    oven['cooktop_model'] = { 'id' => 'generic_hob_600', 'version' => 1 }
    recipe = KitchenCrafter::LayoutRecipe.normalize(recipe)
    definition = KitchenCrafter::LayoutBuilder.build(model, recipe)
    raise 'The oven/cooktop layout did not build.' unless definition

    module_instance = definition.entities.to_a.detect do |entity|
      entity.respond_to?(:definition) && entity.respond_to?(:name) &&
        entity.name.to_s.start_with?("#{oven['id']} ")
    end
    raise 'The oven module was not placed in the live layout.' unless module_instance

    cooktop = named_descendant(module_instance.definition, 'Four-Zone Induction Cooktop')
    raise 'The attached cooktop component was not nested in the oven module.' unless cooktop

    product = builder.cooktop_product_for_model('generic_hob_600')
    worktop_t = recipe['build_settings']['resolved_dimensions']['worktop_thickness_mm'].to_f
    expected_cooktop_z = oven['height_mm'].to_f + worktop_t -
                         builder.cooktop_mounting_plane_height(product) +
                         builder::COOKTOP_INSTALL_CLEARANCE
    actual_cooktop_z = cooktop.transformation.origin.z / builder::MM
    unless (actual_cooktop_z - expected_cooktop_z).abs <= 0.2
      raise "The cooktop is at #{actual_cooktop_z.round(3)} mm; expected its " \
            "mounting plane at #{expected_cooktop_z.round(3)} mm."
    end

    clearance_front = named_descendant(module_instance.definition, 'Cooktop Clearance Front')
    raise 'The oven did not receive a finished cooktop clearance front.' unless clearance_front
    actual_clearance_z = clearance_front.transformation.origin.z / builder::MM
    expected_clearance_z = oven['height_mm'].to_f -
                           builder.cooktop_oven_fit_drop(product)
    unless (actual_clearance_z - expected_clearance_z).abs <= 0.2
      raise "The oven clearance front starts at #{actual_clearance_z.round(3)} mm; " \
            "expected #{expected_clearance_z.round(3)} mm."
    end

    instance = model.entities.add_instance(definition, Geom::Transformation.new)
    raise 'The oven/cooktop layout could not be placed.' unless instance

    instance.name = 'KCS MCP Oven and Cooktop Fit Check'
    instance
  end

  # Exercise both fixed gas-hob attachments after the BOM snapshot. The 600 mm
  # surface sits on an exact 600 mm oven base and reserves its valve box above
  # the oven fascia. The 780 mm surface needs an exact 800 mm storage base: the
  # fixed 595 mm oven family deliberately rejects cabinets wider than 604 mm.
  # Both products use their own glass/deck datum and published opening.
  def build_test_gas_hob_hosts(model)
    planning = KitchenCrafter::PlanningRequest
    planner = KitchenCrafter::LayoutPlanner
    recipe_builder = KitchenCrafter::LayoutBuilder
    recipe_contract = KitchenCrafter::LayoutRecipe
    builder = KitchenCrafter::Builder
    cases = [
      { model: 'generic_gas_hob_600', host_width: 600.0,
        host_kind: 'oven', x: 0.0 },
      { model: 'generic_gas_hob_780', host_width: 800.0,
        host_kind: 'storage', x: 3400.0 }
    ]

    cases.each_with_index do |data, index|
      request = planning.normalize(
        'seed' => 31 + index,
        'runs' => [{
          'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
          'room_facing_normal_status' => 'user_confirmed'
        }]
      )
      recipe = planner.generate(
        request,
        'style_id' => index.zero? ? 'smooth' : 'shaker',
        'seamless_worktop' => true,
        'builder_options' => { 'cooktop_oven_gap' => 10.0 }
      )
      host = recipe['modules'].detect { |entry| entry['kind'] == 'oven' }
      raise "The gas-hob recipe #{index + 1} has no seed base." unless host

      if data[:host_width] > host['width_mm'].to_f
        increase = data[:host_width] - host['width_mm'].to_f
        donor = recipe['modules'].detect do |entry|
          entry['level'] == 'base' && entry['kind'] == 'storage' &&
            entry['width_mm'].to_f - increase >= 300.0
        end
        raise 'The 780 mm gas-hob recipe has no storage width donor.' unless donor

        host['width_mm'] = data[:host_width]
        donor['width_mm'] = donor['width_mm'].to_f - increase
        # Upper seams belong to the planner's original 600 mm lineup; this live
        # fixture tests the deliberately edited base family only.
        recipe['runs'].each { |run| run['levels'].delete('wall') }
        recipe['modules'] = recipe['modules'].reject do |entry|
          entry['level'] == 'wall'
        end
      end
      if data[:host_kind] == 'storage'
        host['kind'] = 'storage'
        host['front'] = 'door'
        host['drawers'] = 0
        host['shelves'] = 1
        host.delete('appliance_model')
      end
      host['cooktop_model'] = { 'id' => data[:model], 'version' => 1 }
      recipe = recipe_contract.normalize(recipe)
      definition = recipe_builder.build(model, recipe)
      raise "Gas-hob host layout #{index + 1} did not build." unless definition

      module_instance = definition.entities.to_a.detect do |entity|
        entity.respond_to?(:definition) && entity.respond_to?(:name) &&
          entity.name.to_s.start_with?("#{host['id']} ")
      end
      raise "Gas-hob host #{index + 1} did not place its base module." unless module_instance

      attachment = module_instance.definition.entities.to_a.detect do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.get_attribute(
            builder::ADICT, recipe_builder::ADICT_ROLE
          ) == 'cooktop'
      end
      raise "Gas-hob host #{index + 1} has no direct cooktop attachment." unless attachment

      product = builder.cooktop_product_for_model(data[:model])
      worktop_t = recipe['build_settings']['resolved_dimensions']['worktop_thickness_mm'].to_f
      expected = [
        (data[:host_width] - product[:width].to_f) / 2.0,
        (-builder::CTOP_OH_F + host['depth_mm'].to_f - product[:depth].to_f) / 2.0,
        host['height_mm'].to_f + worktop_t -
          builder.cooktop_mounting_plane_height(product) +
          builder::COOKTOP_INSTALL_CLEARANCE
      ]
      actual = [
        attachment.transformation.origin.x,
        attachment.transformation.origin.y,
        attachment.transformation.origin.z
      ].map { |value| value.to_f / builder::MM }
      actual.zip(expected).each do |actual_value, expected_value|
        next if (actual_value - expected_value).abs <= 0.2

        raise "Gas-hob host #{index + 1} placed at #{actual.inspect}; expected #{expected.inspect}."
      end

      purchased = direct_children(attachment).detect do |entity|
        entity.is_a?(Sketchup::ComponentInstance) &&
          entity.name.to_s == product[:name]
      end
      raise "Gas-hob host #{index + 1} has no purchased hob component." unless purchased

      validate_gas_hob_geometry!(builder, purchased, product, "attached #{index + 1}")

      clearance_front = named_descendant(
        module_instance.definition, 'Cooktop Clearance Front'
      )
      if data[:host_kind] == 'oven'
        raise "Gas-hob host #{index + 1} has no clearance front." unless clearance_front

        actual_clearance_z = clearance_front.transformation.origin.z / builder::MM
        expected_clearance_z = host['height_mm'].to_f -
                               builder.cooktop_oven_fit_drop(product)
        unless (actual_clearance_z - expected_clearance_z).abs <= 0.2
          raise "Gas-hob host #{index + 1} clearance starts at " \
                "#{actual_clearance_z.round(3)} mm; expected " \
                "#{expected_clearance_z.round(3)} mm."
        end
      elsif clearance_front
        raise "Gas-hob storage host #{index + 1} received an oven clearance front."
      end

      instance = model.entities.add_instance(
        definition,
        Geom::Transformation.translation(
          [data[:x] * builder::MM, 13_000.0 * builder::MM, 0]
        )
      )
      raise "Gas-hob host layout #{index + 1} could not be placed." unless instance

      instance.name = "KCS MCP Gas Hob Host Fit #{index + 1}"
    end
    cases.length
  end

  # Exercise the ownership transition that exposed the original defect: an
  # already placed, per-module kitchen is rebuilt in place with one continuous
  # run-owned slab, an apron sink/faucet, and a recessed hob. The deterministic
  # seed starts with a 600 mm tall fridge, so the rebuilt slab must begin at
  # X=600 rather than pass underneath the appliance.
  def build_test_continuous_worktop(model)
    planning = KitchenCrafter::PlanningRequest
    planner = KitchenCrafter::LayoutPlanner
    recipe_contract = KitchenCrafter::LayoutRecipe
    recipe_builder = KitchenCrafter::LayoutBuilder
    builder = KitchenCrafter::Builder
    request = planning.normalize(
      'seed' => 42,
      'layout_preferences' => {
        'fridge_side' => 'left', 'sink_gap' => 'adjacent'
      },
      'runs' => [{
        'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3000,
        'room_facing_normal_status' => 'user_confirmed'
      }]
    )
    initial_recipe = planner.generate(
      request,
      'style_id' => 'shaker',
      'seamless_worktop' => false,
      'builder_options' => acceptance_options('#d1c5b5').merge(
        countertop_profile: 'bullnose'
      )
    )
    run = initial_recipe['runs'].first
    index = initial_recipe['modules'].each_with_object({}) do |entry, result|
      result[entry['id']] = entry
    end
    base_ids = run['levels']['base']['module_ids_start_to_end']
    base_entries = base_ids.map { |id| index[id] }
    fixture_shape = base_entries.map do |entry|
      [entry['level'], entry['kind'], entry['width_mm'].to_f]
    end
    expected_prefix = [
      ['tall', 'refrigeration', 600.0],
      ['base', 'sink', 600.0],
      ['base', 'storage', 600.0],
      ['base', 'oven', 600.0]
    ]
    unless fixture_shape.first(4) == expected_prefix &&
           base_entries.inject(0.0) { |sum, entry| sum + entry['width_mm'].to_f } == 3000.0
      raise "Continuous-worktop fixture drifted: #{fixture_shape.inspect}."
    end

    # The upper band is independent of this countertop contract and only adds
    # unrelated leaves to the targeted secondary worker.
    run['levels'].delete('wall')
    initial_recipe['modules'] = initial_recipe['modules'].reject do |entry|
      entry['level'].to_s == 'wall'
    end
    initial_recipe['name'] = 'KCS MCP Continuous Worktop Lifecycle'
    initial_recipe['build_settings']['seamless_worktop'] = false
    initial_recipe = recipe_contract.normalize(initial_recipe)
    initial_definition = recipe_builder.build(model, initial_recipe)
    raise 'Initial per-module worktop layout did not build.' unless initial_definition

    original_transform = Geom::Transformation.translation(
      [0, 17_000.0 * builder::MM, 0]
    )
    initial_instance = model.entities.add_instance(
      initial_definition, original_transform
    )
    raise 'Initial continuous-worktop lifecycle fixture did not place.' unless initial_instance

    initial_instance.name = 'KCS MCP Continuous Worktop Lifecycle'
    updated_recipe = JSON.parse(JSON.generate(initial_recipe))
    updated_recipe['build_settings']['seamless_worktop'] = true
    oven = updated_recipe['modules'].detect do |entry|
      entry['kind'].to_s == 'oven'
    end
    raise 'Continuous-worktop fixture lost its oven host.' unless oven

    oven['cooktop_model'] = { 'id' => 'generic_hob_600', 'version' => 1 }
    updated_recipe = recipe_contract.normalize(updated_recipe)
    replacement = recipe_builder.rebuild_in_place(
      model, initial_definition, updated_recipe, nil, false
    )
    raise 'Continuous-worktop in-place rebuild failed.' unless replacement

    instances = replacement.instances.to_a
    unless instances.length == 1
      raise "Continuous-worktop replacement has #{instances.length} live instances; expected 1."
    end
    replacement_instance = instances.first
    replacement_instance.name = 'KCS MCP Continuous Worktop Lifecycle'
    before = original_transform.to_a
    after = replacement_instance.transformation.to_a
    unless before.zip(after).all? { |left, right| (left.to_f - right.to_f).abs <= 1.0e-8 }
      raise 'Continuous-worktop rebuild did not preserve the placed transform.'
    end
    # SketchUp raises when reading the instances of a removed definition.
    # Older hosts keep the obsolete definition, which must be unplaced.
    if model.definitions.to_a.include?(initial_definition)
      unless initial_definition.instances.to_a.empty?
        raise 'Continuous-worktop rebuild left the obsolete root definition placed.'
      end
      if model.definitions.respond_to?(:remove)
        raise 'Continuous-worktop rebuild left the obsolete root definition live.'
      end
    end

    {
      definition: replacement,
      instance: replacement_instance,
      recipe: updated_recipe,
      sink_id: base_entries[1]['id'].to_s,
      fridge_id: base_entries[0]['id'].to_s,
      leaf_name: nil
    }
  end

  # The straight lifecycle fixture above protects ownership, openings and the
  # OCL row. This unplaced L fixture protects the harder geometric case: the
  # non-owning leg must reach the profile's rearmost point and scribe its buried
  # end through the bullnose instead of butting a rectangle against only the
  # 20 mm outer bulge.
  def build_test_continuous_corner_worktop(model)
    planning = KitchenCrafter::PlanningRequest
    planner = KitchenCrafter::LayoutPlanner
    recipe_contract = KitchenCrafter::LayoutRecipe
    recipe_builder = KitchenCrafter::LayoutBuilder
    request = planning.normalize(
      'seed' => 42,
      'layout_preferences' => {
        'fridge_side' => 'left', 'sink_gap' => 'adjacent'
      },
      'runs' => [
        { 'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 3600,
          'room_facing_normal_status' => 'user_confirmed' },
        { 'id' => 'B', 'kind' => 'wall', 'clear_length_mm' => 2400,
          'room_facing_normal_status' => 'user_confirmed' }
      ]
    )
    recipe = planner.generate(
      request,
      'style_id' => 'shaker',
      'seamless_worktop' => true,
      'builder_options' => acceptance_options('#d1c5b5').merge(
        countertop_profile: 'bullnose', countertop_thickness: 20.0
      )
    )
    recipe['runs'].each { |run| run['levels'].delete('wall') }
    recipe['modules'] = recipe['modules'].reject do |entry|
      entry['level'].to_s == 'wall'
    end
    recipe['joins'].each do |join|
      join['levels'].delete('wall') if join['levels'].is_a?(Hash)
    end
    recipe['name'] = 'KCS MCP Continuous Corner Worktop'
    recipe['build_settings']['seamless_worktop'] = true
    recipe = recipe_contract.normalize(recipe)
    definition = recipe_builder.build(model, recipe)
    raise 'Continuous corner-worktop fixture did not build.' unless definition

    join = recipe['joins'].detect { |entry| entry['type'].to_s == 'inside_corner' }
    raise 'Continuous corner-worktop fixture has no inside join.' unless join

    base = (join['levels'] || {})['base'] || {}
    run_ids = Array(join['run_ids']).map(&:to_s)
    owner = (base['owner_run_id'] || run_ids.first).to_s
    neighbor_id = run_ids.detect { |run_id| run_id != owner }
    raise 'Continuous corner-worktop fixture has no non-owning leg.' unless neighbor_id

    { definition: definition, recipe: recipe, neighbor_run_id: neighbor_id }
  end

  # Build accessory definitions without placing them in the model. The first
  # three match the Catalog accessory cards; the fourth follows the base-run
  # filler path so its recessed Plinth Front is covered as well.
  def build_test_accessory_edge_bands(model)
    builder = KitchenCrafter::Builder
    finish = builder.material(
      model, 'KCS MCP Accessory Edge Probe Front', '#c1b5a8'
    )
    base_options = acceptance_options('#c1b5a8')
    fixtures = {
      'open_shelf' => {
        category: 'Accessories', width: 600.0, height: 300.0, depth: 38.0,
        front: :open_shelf, name: 'KCS MCP Accessory Open Shelf Edge Probe'
      },
      'filler' => {
        category: 'Accessories', width: 50.0, height: 880.0, depth: 18.0,
        front: :filler, name: 'KCS MCP Accessory Filler Edge Probe'
      },
      'plinth_panel' => {
        category: 'Accessories', width: 600.0, height: 80.0, depth: 18.0,
        front: :plinth_panel, name: 'KCS MCP Accessory Plinth Edge Probe'
      },
      'plinth_front' => {
        category: 'Base', kind: 'filler', width: 50.0, height: 880.0,
        depth: 18.0, plinth_h: 80.0, front: :filler,
        name: 'KCS MCP Base Filler Plinth Edge Probe'
      }
    }
    result = fixtures.each_with_object({}) do |(key, spec), built|
      definition = builder.build(
        model, spec, 'smooth', finish, base_options.dup
      )
      raise "Accessory edge probe #{key} did not build." unless definition

      built[key] = definition
    end
    result['_front_finish'] = finish
    result
  end

  FACE_ON_ACCESSORY_PROBES = %w[filler plinth_panel plinth_front].freeze

  def inspect_accessory_edge_bands(fixtures)
    builder = KitchenCrafter::Builder
    front_finish = fixtures['_front_finish']
    expected_parts = {
      'open_shelf' => 'Open Shelf',
      'filler' => 'Filler Panel',
      'plinth_panel' => 'Plinth Panel',
      'plinth_front' => 'Plinth Front'
    }
    failures = []
    validated = 0

    expected_parts.each do |key, expected_name|
      definition = fixtures[key]
      unless definition
        failures << "Accessory edge probe #{key} has no definition."
        next
      end
      leaf = manufacturing_leaf_paths(definition).detect do |entry|
        entity = entry['entity']
        entity.respond_to?(:name) && entity.name.to_s == expected_name
      end
      unless leaf && leaf['entity'].respond_to?(:definition)
        failures << "Accessory edge probe #{key} has no #{expected_name} component."
        next
      end

      part_definition = leaf['entity'].definition
      edge = part_definition.get_attribute(builder::ADICT, 'edge_band').to_s
      edge_faces = part_definition.entities.grep(Sketchup::Face).select do |face|
        material = face.material
        type = if material && material.respond_to?(:get_attribute)
                 material.get_attribute(builder::OCL_DICT, 'type').to_i
               else
                 0
               end
        front = face.normal.y.to_f < -0.999
        at_front = (face.bounds.min.y.to_f / builder::MM.to_f).abs <= 0.05
        type == builder::OCL_TYPE_EDGE && front && at_front
      end
      if FACE_ON_ACCESSORY_PROBES.include?(key)
        # Thin along Y: the -Y plane is the visible finished face, never a
        # band. An Edge material there hides the kitchen finish.
        unless edge.empty? && edge_faces.empty?
          failures << "Accessory edge probe #{key} edge-banded its visible " \
                      'room-facing face instead of leaving it for the finish.'
          next
        end
      elsif !(edge == 'front' && !edge_faces.empty?)
        failures << "Accessory edge probe #{key} did not paint the outer front " \
                    'narrow face with an Edge-typed material.'
        next
      end

      if key == 'filler'
        container = direct_named_child(definition, 'Carcass')
        unless container && container.respond_to?(:material) &&
               container.material.equal?(front_finish)
          failures << 'Accessory edge probe filler did not inherit the active '
                      'cabinet front finish.'
          next
        end
      end

      validated += 1
    end

    {
      'failures' => failures,
      'summary' => {
        'accessory_edge_bands_validated' => validated == expected_parts.length,
        'accessory_edge_band_parts_checked' => validated
      }
    }
  rescue StandardError => error
    {
      'failures' => [
        "Accessory edge-band inspection failed: #{error.class}: #{error.message}"
      ],
      'summary' => {
        'accessory_edge_bands_validated' => false,
        'accessory_edge_band_parts_checked' => validated
      }
    }
  end

  def named_descendant(definition, fragment)
    return nil unless definition && definition.respond_to?(:entities)

    definition.entities.to_a.each do |entity|
      return entity if entity.respond_to?(:name) && entity.name.to_s.include?(fragment)
      next unless entity.respond_to?(:definition)

      found = named_descendant(entity.definition, fragment)
      return found if found
    end
    nil
  end

  # Use this when one assembly name is a prefix of another. The cooker control
  # fascia contains a child named "Four Front Gas Control Knobs"; a substring
  # lookup otherwise stops at the outer "... Knobs and Smart TFT Fascia" group.
  def exact_named_descendant(definition, name)
    direct_children(definition).each do |entity|
      return entity if entity.respond_to?(:name) && entity.name.to_s == name.to_s

      found = exact_named_descendant(entity, name)
      return found if found
    end
    nil
  end

  def direct_children(entity)
    source = if entity.respond_to?(:entities)
               entity
             elsif entity.respond_to?(:definition)
               entity.definition
             end
    source ? source.entities.to_a : []
  end

  def exact_named_descendants(entity, name, found = [])
    direct_children(entity).each do |child|
      if child.respond_to?(:name) && child.name.to_s == name.to_s
        found << child
      end
      exact_named_descendants(child, name, found) if child.respond_to?(:definition) ||
                                                     child.respond_to?(:entities)
    end
    found
  end

  def entity_attribute(entity, dictionary, key)
    value = entity.get_attribute(dictionary, key) if
      entity.respond_to?(:get_attribute)
    if value.nil? && entity.respond_to?(:definition)
      value = entity.definition.get_attribute(dictionary, key)
    end
    value
  end

  def direct_named_child(entity, name)
    direct_children(entity).find do |child|
      child.respond_to?(:name) && child.name.to_s == name.to_s
    end
  end

  def validate_integrated_fridge_grille_geometry!(builder, host, grille, index)
    unless grille.is_a?(Sketchup::ComponentInstance)
      raise "integrated fridge #{index} grille is not a ComponentInstance."
    end

    layout = builder.refrigeration_grille_layout
    unless grille.definition.get_attribute(builder::ADICT, 'part_kind').to_s ==
           'hardware'
      raise "integrated fridge #{index} grille is not stamped as Hardware."
    end
    material = grille.material
    material_name = material && material.respond_to?(:name) ? material.name.to_s : ''
    material_type = if material && material.respond_to?(:get_attribute)
                      material.get_attribute(builder::OCL_DICT, 'type').to_i
                    else
                      0
                    end
    unless material_name == INTEGRATED_FRIDGE_GRILLE_BOM_MATERIAL &&
           material_type == HARDWARE
      raise "integrated fridge #{index} grille material is " \
            "#{material_name.inspect}, type #{material_type}; expected " \
            "#{INTEGRATED_FRIDGE_GRILLE_BOM_MATERIAL.inspect}, type 5."
    end

    expected_attributes = {
      'geometry_revision' => builder::REFRIGERATION_GRILLE_GEOMETRY_REVISION,
      'fixed_dimensions' => true,
      'aperture_width_mm' => layout[:aperture_width],
      'aperture_height_mm' => layout[:aperture_height],
      'louvre_count' => layout[:blade_ranges].length,
      'ventilation_free_area_cm2' => layout[:free_area_cm2],
      'ventilation_required_area_cm2' => 200.0
    }
    expected_attributes.each do |key, expected|
      actual = entity_attribute(grille, builder::ADICT, key)
      valid = if expected.is_a?(Numeric)
                (actual.to_f - expected.to_f).abs <= 0.02
              else
                actual == expected
              end
      next if valid

      raise "integrated fridge #{index} grille attribute #{key} is " \
            "#{actual.inspect}; expected #{expected.inspect}."
    end

    unit = builder::MM.to_f
    bounds = grille.definition.bounds
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_max = [bounds.max.x, bounds.max.y, bounds.max.z].map do |value|
      value.to_f / unit
    end
    expected_min = [0.0, refrigeration_layout_min_y(layout), 0.0]
    expected_max = [layout[:width], refrigeration_layout_max_y(layout),
                    layout[:height]]
    assert_refrigeration_bounds!(
      actual_min, actual_max, expected_min, expected_max,
      "integrated fridge #{index} grille"
    )
    validate_open_refrigeration_grille_geometry!(
      builder, grille, layout, "integrated fridge #{index} grille"
    )

    base_style = host.get_attribute(builder::ADICT, 'base').to_s
    expected_kick_name = base_style == 'builtin' ? 'Kick Front' : 'Plinth Front'
    vented_panels = ['Plinth Front', 'Kick Front'].inject([]) do |found, name|
      found + exact_named_descendants(host, name)
    end.select do |panel|
      entity_attribute(
        panel, builder::ADICT, 'plinth_vent_geometry_revision'
      ).to_i == builder::REFRIGERATION_GRILLE_GEOMETRY_REVISION
    end
    unless vented_panels.length == 1 &&
           vented_panels.first.name.to_s == expected_kick_name
      raise "integrated fridge #{index} has #{vented_panels.length} vented " \
            "kick components; expected one #{expected_kick_name.inspect} " \
            "for base style #{base_style.inspect}."
    end
    panel = vented_panels.first
    unless panel.is_a?(Sketchup::ComponentInstance)
      raise "integrated fridge #{index} vented plinth is not a ComponentInstance."
    end
    unless entity_attribute(panel, builder::ADICT, 'plinth_vent_width_mm').to_f ==
             layout[:aperture_width] &&
           entity_attribute(panel, builder::ADICT, 'plinth_vent_height_mm').to_f ==
             layout[:aperture_height]
      raise "integrated fridge #{index} plinth aperture metadata is not " \
            "#{layout[:aperture_width]} x #{layout[:aperture_height]} mm."
    end

    origin = grille.transformation.origin
    grille_origin = [origin.x, origin.y, origin.z].map do |value|
      value.to_f / unit
    end
    host_width = host.get_attribute(builder::ADICT, 'width').to_f
    plinth_height = host.get_attribute(builder::ADICT, 'plinth_h').to_f
    expected_origin = [
      (host_width - layout[:width]) / 2.0,
      builder::PLINTH_SET,
      (plinth_height - layout[:height]) / 2.0
    ]
    grille_origin.zip(expected_origin).each do |actual, expected|
      next if (actual - expected).abs <= 0.2

      raise "integrated fridge #{index} grille origin is " \
            "#{grille_origin.inspect}; expected #{expected_origin.inspect} mm."
    end

    aperture_x = (host_width - layout[:aperture_width]) / 2.0
    aperture_z = (plinth_height - layout[:aperture_height]) / 2.0
    unless (grille_origin[0] + layout[:border_x] - aperture_x).abs <= 0.2 &&
           (grille_origin[2] + layout[:border_z] - aperture_z).abs <= 0.2
      raise "integrated fridge #{index} grille does not align with its " \
            'manufactured plinth aperture.'
    end

    panel_front_y = panel.bounds.min.y.to_f / unit
    frame_back_y = grille_origin[1] + layout[:frame_y][1]
    assert_refrigeration_gap!(
      panel_front_y - frame_back_y,
      "integrated fridge #{index} grille frame to plinth face"
    )
  end

  # The build 270 housing is restored with an exterior-only appliance.
  def validate_integrated_fridge_open_interior!(builder, host, index)
    appliance = exact_named_descendant(host, builder::INTEGRATED_FRIDGE_540_PRODUCT_NAME)
    unless appliance && appliance.is_a?(Sketchup::ComponentInstance)
      raise "integrated fridge #{index} has no purchased appliance."
    end
    unless entity_attribute(appliance, builder::ADICT, 'interior_modeled') == false
      raise "integrated fridge #{index} still advertises an interior."
    end
    ['210 L Refrigerator Compartment', '79 L Three-Drawer Freezer Compartment',
     'Dairy Door Balcony', 'Middle Door Balcony', 'Bottle Door Balcony',
     'Ribbed Freezer Inner Door'].each do |name|
      unless exact_named_descendants(appliance, name).empty?
        raise "integrated fridge #{index} retained #{name}."
      end
    end
  end

  def validate_integrated_fridge_540_furniture_front_alignment!(builder, host, index)
    doors = exact_named_descendants(host, 'Door L') + exact_named_descendants(host, 'Door R')
    raise "integrated fridge #{index} must have two build 270 furniture doors." unless doors.length == 2
    unit = builder::MM.to_f
    plinth = host.get_attribute(builder::ADICT, 'plinth_h').to_f
    frame_height = host.get_attribute(builder::ADICT, 'height').to_f - plinth
    split = builder::INTEGRATED_FRIDGE_540_FURNITURE_FREEZER_ZONE
    doors.sort_by! { |door| door.transformation.origin.z.to_f }
    [split, frame_height - split].each_with_index do |nominal, door_index|
      door = doors[door_index]
      leaf = exact_named_descendant(door, 'Leaf')
      unless leaf && leaf.is_a?(Sketchup::ComponentInstance)
        raise "integrated fridge #{index} has no manufactured door Leaf."
      end
      # Both fixtures use the default 2 mm reveal and rotate only about Z.
      expected_z = plinth + 2.0 + (door_index == 0 ? 0 : split)
      actual_z = door.transformation.origin.z.to_f / unit
      actual_height = leaf.bounds.depth.to_f / unit
      unless (actual_z - expected_z).abs < 0.2 && (actual_height - nominal + 4.0).abs < 0.2
        raise "integrated fridge #{index} furniture door differs from build 270."
      end
    end
    unless exact_named_descendants(host, 'Integrated Fridge Upper Fixed Infill').empty?
      raise "integrated fridge #{index} retained the later upper fixed infill."
    end
  end

  def validate_open_refrigeration_grille_geometry!(builder, owner, layout, label)
    common = [
      'Pressed Steel Perimeter Frame',
      'Insertion Sleeve',
      'Angled Louvre Blades',
      'Rear Anti-Rattle Bridges'
    ]
    optional = []
    optional << 'Countersunk Mounting Heads' if layout[:fasteners]
    optional << 'Rear Spring Retaining Clips' if layout[:clips]
    groups = {}
    (common + optional).each do |name|
      matches = exact_named_descendants(owner, name)
      unless matches.length == 1 && matches.first.is_a?(Sketchup::Group)
        raise "#{label} has #{matches.length} #{name.inspect} visuals; " \
              'expected one Group.'
      end
      visual = matches.first
      if entity_attribute(visual, builder::ADICT, 'part')
        raise "#{label} visual #{name.inspect} leaked into the part hierarchy."
      end
      groups[name] = visual
    end

    frame = groups['Pressed Steel Perimeter Frame']
    sleeve = groups['Insertion Sleeve']
    louvres = groups['Angled Louvre Blades']
    bridges = groups['Rear Anti-Rattle Bridges']
    frame_range = refrigeration_face_bounds(builder, frame, "#{label} frame")
    sleeve_range = refrigeration_face_bounds(builder, sleeve, "#{label} sleeve")
    louvre_range = refrigeration_face_bounds(builder, louvres, "#{label} louvres")
    bridge_range = refrigeration_face_bounds(builder, bridges, "#{label} bridges")

    assert_refrigeration_bounds!(
      frame_range[0], frame_range[1],
      [0.0, layout[:frame_y][0], 0.0],
      [layout[:width], layout[:frame_y][1], layout[:height]],
      "#{label} perimeter frame"
    )
    assert_refrigeration_bounds!(
      sleeve_range[0], sleeve_range[1],
      [layout[:sleeve_outer_x][0], layout[:sleeve_y][0],
       layout[:sleeve_outer_z][0]],
      [layout[:sleeve_outer_x][1], layout[:sleeve_y][1],
       layout[:sleeve_outer_z][1]],
      "#{label} insertion sleeve"
    )
    profile_y = layout[:blade_profile].map { |point| point[0] }
    assert_refrigeration_bounds!(
      louvre_range[0], louvre_range[1],
      [layout[:blade_x][0], profile_y.min, layout[:blade_ranges].first[0]],
      [layout[:blade_x][1], profile_y.max, layout[:blade_ranges].last[1]],
      "#{label} louvres"
    )
    assert_refrigeration_bounds!(
      bridge_range[0], bridge_range[1],
      [layout[:bridge_ranges].first[0], layout[:bridge_y][0],
       layout[:bridge_z][0]],
      [layout[:bridge_ranges].last[1], layout[:bridge_y][1],
       layout[:bridge_z][1]],
      "#{label} rear bridges"
    )

    assert_refrigeration_ring_open!(builder, frame, [layout[:border_x],
                                      layout[:width] - layout[:border_x]],
                                    [layout[:border_z],
                                     layout[:height] - layout[:border_z]],
                                    layout[:frame_y], "#{label} frame")
    assert_refrigeration_ring_open!(
      builder, sleeve, layout[:sleeve_inner_x], layout[:sleeve_inner_z],
      layout[:sleeve_y], "#{label} sleeve"
    )
    validate_refrigeration_louvre_components!(
      builder, louvres, layout, label
    )

    assert_refrigeration_gap!(
      sleeve_range[0][1] - frame_range[1][1],
      "#{label} frame to sleeve"
    )
    assert_refrigeration_gap!(
      bridge_range[0][1] - louvre_range[1][1],
      "#{label} louvres to rear bridges"
    )
    assert_refrigeration_gap!(
      louvre_range[0][0] - layout[:sleeve_inner_x][0],
      "#{label} left louvre end"
    )
    assert_refrigeration_gap!(
      layout[:sleeve_inner_x][1] - louvre_range[1][0],
      "#{label} right louvre end"
    )

    if layout[:fasteners]
      fastener_range = refrigeration_face_bounds(
        builder, groups['Countersunk Mounting Heads'], "#{label} fasteners"
      )
      assert_refrigeration_gap!(
        frame_range[0][1] - fastener_range[1][1],
        "#{label} mounting heads to frame"
      )
    elsif layout[:clips]
      clip_range = refrigeration_face_bounds(
        builder, groups['Rear Spring Retaining Clips'], "#{label} clips"
      )
      assert_refrigeration_gap!(
        clip_range[0][1] - sleeve_range[1][1],
        "#{label} sleeve to retaining clips"
      )
    end
  end

  def validate_refrigeration_louvre_components!(builder, group, layout, label)
    remaining = group.entities.grep(Sketchup::Face)
    components = []
    until remaining.empty?
      connected = remaining.first.all_connected.grep(Sketchup::Face)
      component = remaining.select { |face| connected.include?(face) }
      remaining -= component
      components << component
    end
    unless components.length == layout[:blade_ranges].length
      raise "#{label} has #{components.length} connected louvre blades; " \
            "expected #{layout[:blade_ranges].length}."
    end

    ranges = components.map do |faces|
      points = faces.inject([]) do |all, face|
        all + face.vertices.map(&:position)
      end
      zs = points.map { |point| point.z.to_f / builder::MM.to_f }
      [zs.min, zs.max]
    end.sort_by { |range| range[0] }
    ranges.zip(layout[:blade_ranges]).each do |actual, expected|
      unless (actual[0] - expected[0]).abs <= 0.2 &&
             (actual[1] - expected[1]).abs <= 0.2
        raise "#{label} realized louvre band #{actual.inspect}; expected " \
              "#{expected.inspect} mm."
      end
    end
    layout[:slot_ranges].each do |slot|
      ranges.each do |blade|
        overlap = [slot[1], blade[1]].min - [slot[0], blade[0]].max
        next if overlap <= 0.02

        raise "#{label} open slot #{slot.inspect} is blocked by louvre " \
              "band #{blade.inspect}."
      end
    end
  end

  def assert_refrigeration_ring_open!(builder, group, inner_x, inner_z,
                                      y_range, label)
    faces = group.entities.grep(Sketchup::Face)
    x = (inner_x[0] + inner_x[1]) / 2.0
    z = (inner_z[0] + inner_z[1]) / 2.0
    y_range.each do |y|
      point = Geom::Point3d.new(
        x * builder::MM, y * builder::MM, z * builder::MM
      )
      blocked = faces.any? do |face|
        face.classify_point(point) == Sketchup::Face::PointInside
      end
      raise "#{label} blocks its central air opening at Y=#{y} mm." if blocked
    end
  end

  def refrigeration_face_bounds(builder, entity, label)
    points = descendant_face_points(entity)
    raise "#{label} contains no realized faces." if points.empty?

    coordinates = [
      points.map { |point| point.x.to_f / builder::MM.to_f },
      points.map { |point| point.y.to_f / builder::MM.to_f },
      points.map { |point| point.z.to_f / builder::MM.to_f }
    ]
    [coordinates.map(&:min), coordinates.map(&:max)]
  end

  def assert_refrigeration_bounds!(actual_min, actual_max,
                                   expected_min, expected_max, label)
    matches = actual_min.zip(expected_min).all? do |actual, expected|
      (actual - expected).abs <= 0.2
    end && actual_max.zip(expected_max).all? do |actual, expected|
      (actual - expected).abs <= 0.2
    end
    return if matches

    raise "#{label} bounds are min #{actual_min.inspect}, max " \
          "#{actual_max.inspect}; expected min #{expected_min.inspect}, " \
          "max #{expected_max.inspect} mm."
  end

  def assert_refrigeration_gap!(gap, label)
    return if gap + 0.02 >= 0.30

    raise "#{label} has only #{gap.round(3)} mm non-contact clearance; " \
          'expected at least 0.30 mm.'
  end

  def refrigeration_layout_min_y(layout)
    ranges = [layout[:frame_y], layout[:sleeve_y], layout[:bridge_y]]
    ranges << layout[:fastener_y] if layout[:fastener_y]
    ranges << layout[:clip_y] if layout[:clip_y]
    profile_min = layout[:blade_profile].map { |point| point[0] }.min
    [ranges.map { |range| range[0] }.min, profile_min].min
  end

  def refrigeration_layout_max_y(layout)
    ranges = [layout[:frame_y], layout[:sleeve_y], layout[:bridge_y]]
    ranges << layout[:fastener_y] if layout[:fastener_y]
    ranges << layout[:clip_y] if layout[:clip_y]
    profile_max = layout[:blade_profile].map { |point| point[0] }.max
    [ranges.map { |range| range[1] }.max, profile_max].max
  end

  def validate_integrated_hood_geometry!(builder, purchased, index)
    bounds = purchased.definition.bounds
    unit = builder::MM.to_f
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_size = [bounds.width, bounds.height, bounds.depth].map do |value|
      value.to_f / unit
    end
    # The control projects below the 245 mm main appliance envelope and the
    # vertical collar projects above it. X/Y still pin the exact visible tray.
    valid = actual_min[0].abs <= 0.2 &&
            actual_min[1].abs <= 0.2 &&
            (actual_size[0] - 599.0).abs <= 0.2 &&
            (actual_size[1] - 358.0).abs <= 0.2 &&
            actual_min[2] <= -14.8 && actual_size[2] >= 287.0
    unless valid
      raise(
        "integrated hood appliance #{index} geometry is min #{actual_min.inspect}, " \
        "size #{actual_size.inspect}; expected a 599 x 358 mm underside, a " \
        "15 mm projecting control and a vertical outlet above the 245 mm body."
      )
    end

    body = named_descendant(purchased.definition, 'Concealed 563 mm Galvanised Housing')
    raise "integrated hood appliance #{index} has no concealed 563 mm housing." unless body
    body_bounds = body.bounds
    body_size = [body_bounds.width, body_bounds.height, body_bounds.depth].map do |value|
      value.to_f / unit
    end
    unless (body_size[0] - 563.0).abs <= 0.2 &&
           (body_size[1] - builder::INTEGRATED_HOOD_BODY_DEPTH).abs <= 0.2 &&
           (body_size[2] - 233.0).abs <= 0.2
      raise "integrated hood appliance #{index} concealed body is #{body_size.inspect}; " \
            'expected 563 x 330 x 233 mm.'
    end

    shell = named_descendant(purchased.definition, 'Folded Central Housing Shell')
    raise "integrated hood appliance #{index} has no folded central shell." unless shell
    shell_bounds = shell.bounds
    shell_size = [shell_bounds.width, shell_bounds.height, shell_bounds.depth].map do |value|
      value.to_f / unit
    end
    expected_shell_width = 563.0 - 2.0 * builder::INTEGRATED_HOOD_SIDE_FOLD_WIDTH
    unless (shell_size[0] - expected_shell_width).abs <= 0.2 &&
           (shell_size[1] - builder::INTEGRATED_HOOD_BODY_DEPTH).abs <= 0.2 &&
           (shell_size[2] - 233.0).abs <= 0.2
      raise "integrated hood appliance #{index} folded shell is #{shell_size.inspect}; " \
            "expected #{expected_shell_width} x 330 x 233 mm."
    end

    channels = named_descendant(
      purchased.definition, 'Hinge-Clear Side Mounting Channels'
    )
    raise "integrated hood appliance #{index} has no hinge-clear side channels." unless channels
    channel_min_y = channels.bounds.min.y.to_f / unit
    expected_channel_y = builder::INTEGRATED_HOOD_BODY_FRONT_INSET +
                         builder::INTEGRATED_HOOD_HINGE_RELIEF_DEPTH
    unless (channel_min_y - expected_channel_y).abs <= 0.2
      raise "integrated hood appliance #{index} side channels begin at Y=#{channel_min_y}; " \
            "expected Y=#{expected_channel_y} behind the hinge arms."
    end

    top_fold = named_descendant(
      purchased.definition, 'Folded Top with Ø150 Air Opening'
    )
    raise "integrated hood appliance #{index} has no outlet opening in its top fold." unless top_fold
    top_solids = top_fold.definition.entities.to_a.select do |entity|
      entity.respond_to?(:bounds)
    end
    outlet_centre = Geom::Point3d.new(
      599.0 / 2.0 * unit,
      builder.integrated_hood_outlet_y * unit,
      (245.0 - builder::INTEGRATED_HOOD_SHELL_THICKNESS / 2.0) * unit
    )
    if top_solids.length != 4 || top_solids.any? { |solid| solid.bounds.contains?(outlet_centre) }
      raise "integrated hood appliance #{index} top fold blocks the Ø150 outlet."
    end

    required = [
      'Folded Central Housing Shell',
      'Folded Top with Ø150 Air Opening',
      'Hinge-Clear Side Mounting Channels',
      '599 x 358 mm Brushed Stainless Underside',
      'Removable Aluminium Grease Filter',
      'Dense Grease Filter Mesh',
      'Grease Filter Release Latch',
      'Two 200 mm Warm LED Bars',
      'Central Push-Pop Rotary Control',
      'Single Rotary Control Dial',
      'Vertical Ø150 Outlet with Backdraft Flaps',
      'Open Duct Throat Shadow',
      'Side Mounting Channels and Fasteners'
    ]
    missing = required.reject { |name| named_descendant(purchased.definition, name) }
    return if missing.empty?

    raise "integrated hood appliance #{index} is missing detailed assemblies: " \
          "#{missing.join(', ')}."
  end

  def validate_integrated_hood_host_carcass!(builder, definition, purchased, index)
    host_width = definition.get_attribute(builder::ADICT, 'width').to_f
    unless (host_width - 600.0).abs <= 0.2
      raise "integrated hood host #{index} is #{host_width} mm wide; expected exactly 600 mm."
    end

    carcass = named_descendant(definition, 'Carcass')
    raise "integrated hood host #{index} has no Carcass container." unless carcass

    direct = carcass.definition.entities.to_a
    bottom = direct.find { |entity| entity.respond_to?(:name) && entity.name.to_s == 'Bottom' }
    raise "integrated hood host #{index} incorrectly contains a bottom board." if bottom

    top = direct.find { |entity| entity.respond_to?(:name) && entity.name.to_s == 'Top' }
    raise "integrated hood host #{index} has no service-notched Top component." unless top
    mount_x = purchased.get_attribute(builder::ADICT, 'hood_mount_x_mm').to_f
    mount_y = purchased.get_attribute(builder::ADICT, 'hood_mount_y_mm').to_f
    appliance_width = purchased.get_attribute(
      builder::ADICT, 'hood_appliance_width_mm'
    ).to_f
    outlet_diameter = purchased.get_attribute(
      builder::ADICT, 'hood_outlet_diameter_mm'
    ).to_f
    radius = outlet_diameter / 2.0
    outlet = {
      x0: mount_x + appliance_width / 2.0 - radius,
      x1: mount_x + appliance_width / 2.0 + radius,
      y0: mount_y + builder.integrated_hood_outlet_y - radius,
      y1: mount_y + builder.integrated_hood_outlet_y + radius
    }
    validate_opening = lambda do |panel, label|
      keys = %w[x y width depth]
      values = {}
      keys.each do |key|
        value = panel.get_attribute(
          builder::ADICT, "hood_service_opening_#{key}_mm"
        )
        raise "integrated hood host #{index} #{label} lacks service-notch #{key}." if value.nil?

        values[key.to_sym] = value.to_f
      end
      unless (values[:width] - 200.0).abs <= 0.2 &&
             (values[:depth] - 200.0).abs <= 0.2
        raise "integrated hood host #{index} #{label} service notch is " \
              "#{values[:width]} x #{values[:depth]} mm; expected 200 x 200 mm."
      end
      contains = outlet[:x0] >= values[:x] - 0.2 &&
                 outlet[:x1] <= values[:x] + values[:width] + 0.2 &&
                 outlet[:y0] >= values[:y] - 0.2 &&
                 outlet[:y1] <= values[:y] + values[:depth] + 0.2
      unless contains
        raise "integrated hood host #{index} #{label} service notch " \
              "#{values.inspect} does not contain outlet #{outlet.inspect}."
      end
    end
    validate_opening.call(top, 'top')

    shelves = named_descendant(definition, 'Shelves')
    return unless shelves

    shelves.definition.entities.to_a.each do |shelf|
      next unless shelf.respond_to?(:name) && shelf.name.to_s =~ /\AShelf \d+\z/

      validate_opening.call(shelf, shelf.name.to_s.downcase)
    end
  end

  def validate_combi_microwave_geometry!(builder, purchased, index)
    bounds = purchased.definition.bounds
    unit = builder::MM.to_f
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_size = [bounds.width, bounds.height, bounds.depth].map do |value|
      value.to_f / unit
    end
    expected_min = [0.0, -builder::COMBI_MICROWAVE_595_HANDLE_PROJECTION, 0.0]
    expected_size = [
      builder::COMBI_MICROWAVE_595_WIDTH,
      builder::COMBI_MICROWAVE_595_CLOSED_DEPTH_WITH_HANDLE,
      builder::COMBI_MICROWAVE_595_HEIGHT
    ]
    tolerance = 0.25
    min_matches = actual_min.zip(expected_min).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    size_matches = actual_size.zip(expected_size).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    unless min_matches && size_matches
      raise(
        "Built-In 44 L Combi Microwave #{index} geometry is min #{actual_min.inspect}, " \
        "size #{actual_size.inspect}; expected min #{expected_min.inspect}, " \
        "size #{expected_size.inspect} mm."
      )
    end

    expected_attributes = {
      'product_type' => 'built_in_combi_microwave_oven',
      'installation_type' => 'built-in',
      'fixed_dimensions' => true,
      'geometry_revision' => builder::COMBI_MICROWAVE_595_GEOMETRY_REVISION,
      'capacity_l' => builder::COMBI_MICROWAVE_595_VOLUME_L,
      'overall_width_mm' => builder::COMBI_MICROWAVE_595_WIDTH,
      'overall_depth_mm' => builder::COMBI_MICROWAVE_595_DEPTH,
      'overall_height_mm' => builder::COMBI_MICROWAVE_595_HEIGHT,
      'modeled_cavity_width_mm' => builder::COMBI_MICROWAVE_595_CAVITY_WIDTH,
      'modeled_cavity_depth_mm' => builder::COMBI_MICROWAVE_595_CAVITY_DEPTH,
      'modeled_cavity_height_mm' => builder::COMBI_MICROWAVE_595_CAVITY_HEIGHT,
      'modeled_turntable_diameter_mm' =>
        builder::COMBI_MICROWAVE_595_TURNTABLE_DIAMETER,
      'modeled_door_glass_layers' => 3,
      'control_knob_count' => builder::COMBI_MICROWAVE_595_CONTROL_KNOB_COUNT,
      'control_button_count' => builder::COMBI_MICROWAVE_595_CONTROL_BUTTON_COUNT,
      'electrical_connection_rating_w' => 3300,
      'voltage_v' => 230
    }
    unless expected_attributes.all? do |key, expected|
             actual = purchased.definition.get_attribute(builder::ADICT, key)
             if expected.is_a?(Numeric)
               actual.to_f == expected.to_f
             else
               actual.to_s == expected.to_s
             end
           end
      raise "Built-In 44 L Combi Microwave #{index} did not retain its product metadata."
    end
    legacy_keys = builder::COMBI_MICROWAVE_595_LEGACY_ATTRIBUTE_KEYS
    unless legacy_keys.all? do |key|
             purchased.definition.get_attribute(builder::ADICT, key).nil?
           end
      raise "Built-In 44 L Combi Microwave #{index} retained retired product metadata."
    end

    missing = COMBI_MICROWAVE_595_INTERNAL_NAMES.reject do |name|
      named_descendant(purchased.definition, name)
    end
    return if missing.empty?

    raise "Built-In 44 L Combi Microwave #{index} is missing detailed assemblies: " \
          "#{missing.join(', ')}."
  end

  def validate_hosted_combi_microwave!(builder, host, appliances, purchased)
    expected_host = {
      'category' => 'Base',
      'front' => 'oven_housing',
      'appliance_model' => 'built_in_combi_microwave_595'
    }
    unless expected_host.all? do |key, expected|
             host.get_attribute(builder::ADICT, key).to_s == expected
           end
      raise 'Hosted combi changed the oven cabinet family or appliance selector.'
    end
    expected_host_envelope = {
      'width' => 600.0, 'height' => 880.0, 'depth' => 619.0
    }
    unless expected_host_envelope.all? do |key, expected|
             (host.get_attribute(builder::ADICT, key).to_f - expected).abs <= 0.2
           end
      raise 'Hosted combi changed the 600 x 880 x 619 mm oven-cabinet envelope.'
    end
    if host.get_attribute(builder::ADICT, 'fixed_dimensions') ||
       host.get_attribute(builder::ADICT, 'product_model')
      raise 'Hosted combi incorrectly stamped fixed-product data on its cabinet root.'
    end
    unless direct_children(appliances).include?(purchased)
      raise 'Hosted combi is not a direct child of the Appliances container.'
    end

    tolerance = 0.25
    transformation = purchased.transformation
    axes = [transformation.xaxis, transformation.yaxis, transformation.zaxis]
    axis_scales = axes.map { |axis| axis.length.to_f }
    unless axis_scales.all? { |scale| (scale - 1.0).abs <= 0.0001 }
      raise "Hosted combi is scaled by #{axis_scales.inspect}; expected 1:1:1."
    end

    official_envelope = [
      purchased.definition.get_attribute(builder::ADICT, 'overall_width_mm').to_f * axis_scales[0],
      purchased.definition.get_attribute(builder::ADICT, 'overall_height_mm').to_f * axis_scales[2],
      purchased.definition.get_attribute(builder::ADICT, 'overall_depth_mm').to_f * axis_scales[1]
    ]
    expected_envelope = [
      builder::COMBI_MICROWAVE_595_WIDTH,
      builder::COMBI_MICROWAVE_595_HEIGHT,
      builder::COMBI_MICROWAVE_595_DEPTH
    ]
    unless official_envelope.zip(expected_envelope).all? { |actual, expected|
             (actual - expected).abs <= tolerance
           }
      raise "Hosted combi official envelope is #{official_envelope.inspect}; " \
            "expected 595 x 455 x 568 mm without scaling."
    end
    unless purchased.get_attribute(builder::ADICT, 'hosted_in_oven_module') == true
      raise 'Hosted combi lacks its hosted-in-oven-module marker.'
    end
    opening_height = purchased.get_attribute(
      builder::ADICT, 'host_opening_height_mm'
    ).to_f
    unless (opening_height - builder::COMBI_MICROWAVE_595_NICHE_HEIGHT).abs <= tolerance
      raise "Hosted Base combi opening is #{opening_height} mm; expected the exact " \
            "#{builder::COMBI_MICROWAVE_595_NICHE_HEIGHT} mm niche."
    end

    carcass = direct_named_child(host, 'Carcass')
    raise 'Hosted combi oven cabinet has no direct Carcass container.' unless carcass

    back = direct_named_child(carcass, 'Back')
    raise 'Hosted combi oven cabinet incorrectly contains a rear panel.' if back

    side = direct_named_child(carcass, 'Left Side')
    raise 'Hosted combi oven cabinet has no modeled side depth.' unless side

    frame = direct_named_child(host, 'Appliance Frame')
    raise 'Hosted combi oven cabinet has no Appliance Frame.' unless frame

    rail = direct_named_child(frame, 'Built-In Combi Microwave Open-Rear Support Rail')
    raise 'Hosted combi oven cabinet has no open-rear support rail.' unless rail

    unit = builder::MM.to_f
    modeled_rear_y = side.bounds.max.y.to_f / unit
    product_rear_y = purchased.bounds.max.y.to_f / unit
    rear_gap = modeled_rear_y - product_rear_y
    unless rear_gap > tolerance
      raise "Hosted combi modeled rear clearance is #{rear_gap.round(2)} mm; " \
            'expected positive clearance behind the published product depth.'
    end

    rail_rear_y = rail.bounds.max.y.to_f / unit
    unless (rail_rear_y - product_rear_y).abs <= tolerance
      raise "Hosted combi open-rear support ends at Y=#{rail_rear_y.round(2)} mm; " \
            "expected product rear Y=#{product_rear_y.round(2)} mm."
    end
    unless rail.get_attribute(builder::ADICT, 'rear_open') == true
      raise 'Hosted combi support rail lacks its open-rear marker.'
    end
    metadata_clearance = rail.get_attribute(
      builder::ADICT, 'rear_clearance_mm'
    ).to_f
    unless (metadata_clearance - rear_gap).abs <= tolerance
      raise "Hosted combi rear-clearance metadata is " \
            "#{metadata_clearance.round(2)} mm, but modeled clearance is " \
            "#{rear_gap.round(2)} mm."
    end
    installation_depth = rail.get_attribute(
      builder::ADICT, 'installation_depth_min_mm'
    ).to_f
    unless (installation_depth - builder::COMBI_MICROWAVE_595_NICHE_DEPTH_MIN).abs <= tolerance
      raise "Hosted combi installation depth is #{installation_depth} mm; " \
            "expected #{builder::COMBI_MICROWAVE_595_NICHE_DEPTH_MIN} mm."
    end
    if rail.get_attribute(builder::ADICT, 'ventilation_free_area_cm2')
      raise 'Hosted combi retained the retired unsupported ventilation-area claim.'
    end
  end

  def validate_dishwasher_geometry!(builder, purchased, index)
    bounds = purchased.definition.bounds
    unit = builder::MM.to_f
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_size = [bounds.width, bounds.height, bounds.depth].map do |value|
      value.to_f / unit
    end
    expected_min = [0.0, 0.0, 0.0]
    expected_size = [
      builder::BUILT_IN_DISHWASHER_598_WIDTH,
      builder::BUILT_IN_DISHWASHER_598_DEPTH,
      builder::BUILT_IN_DISHWASHER_598_HEIGHT
    ]
    tolerance = 0.25
    min_matches = actual_min.zip(expected_min).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    size_matches = actual_size.zip(expected_size).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    unless min_matches && size_matches
      raise(
        "dishwasher #{index} geometry is min #{actual_min.inspect}, " \
        "size #{actual_size.inspect}; expected min #{expected_min.inspect}, " \
        "size #{expected_size.inspect} mm."
      )
    end

    expected_attributes = {
      'overall_width_mm' => builder::BUILT_IN_DISHWASHER_598_WIDTH,
      'overall_depth_mm' => builder::BUILT_IN_DISHWASHER_598_DEPTH,
      'overall_height_mm' => builder::BUILT_IN_DISHWASHER_598_HEIGHT,
      'opening_width_mm' => builder::BUILT_IN_DISHWASHER_OPENING_WIDTH,
      'opening_depth_mm' => builder::BUILT_IN_DISHWASHER_OPENING_DEPTH,
      'opening_height_mm' => builder::BUILT_IN_DISHWASHER_OPENING_HEIGHT,
      'place_settings' => 15,
      'program_count' => 6,
      'basket_count' => 2
    }
    unless expected_attributes.all? do |key, expected|
             actual = purchased.definition.get_attribute(builder::ADICT, key)
             actual.to_f == expected.to_f
           end
      raise "dishwasher #{index} did not retain its product metadata."
    end

    missing = DISHWASHER_INTERNAL_NAMES.reject do |name|
      named_descendant(purchased.definition, name)
    end
    return if missing.empty?

    raise "dishwasher #{index} is missing detailed assemblies: " \
          "#{missing.join(', ')}."
  end

  def validate_bar_fridge_geometry!(builder, purchased, index)
    unless purchased.is_a?(Sketchup::ComponentInstance)
      raise "bar fridge #{index} is not a ComponentInstance."
    end

    bounds = purchased.definition.bounds
    unit = builder::MM.to_f
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_size = [bounds.width, bounds.height, bounds.depth].map do |value|
      value.to_f / unit
    end
    expected_min = [0.0, -builder::UNDER_COUNTER_FRIDGE_HANDLE_PROJECTION, 0.0]
    expected_size = [
      builder::UNDER_COUNTER_FRIDGE_WIDTH,
      builder::UNDER_COUNTER_FRIDGE_OVERALL_DEPTH,
      builder::UNDER_COUNTER_FRIDGE_MAX_HEIGHT
    ]
    tolerance = 0.35
    min_matches = actual_min.zip(expected_min).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    size_matches = actual_size.zip(expected_size).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    unless min_matches && size_matches
      raise(
        "bar fridge #{index} geometry is min #{actual_min.inspect}, " \
        "size #{actual_size.inspect}; expected min #{expected_min.inspect}, " \
        "size #{expected_size.inspect} mm."
      )
    end

    material = purchased.material
    material_name = material && material.respond_to?(:name) ? material.name.to_s : ''
    material_type = if material && material.respond_to?(:get_attribute)
                      material.get_attribute(builder::OCL_DICT, 'type').to_i
                    else
                      0
                    end
    part_kind = purchased.definition.get_attribute(builder::ADICT, 'part_kind')
    unless material_name == BAR_FRIDGE_BOM_MATERIAL &&
           material_type == HARDWARE && part_kind.to_s == 'hardware'
      raise "bar fridge #{index} purchased boundary is material " \
            "#{material_name.inspect}, type #{material_type}, part kind " \
            "#{part_kind.inspect}; expected one Hardware product."
    end

    expected_attributes = {
      'product_model' => builder::UNDER_COUNTER_FRIDGE_MODEL,
      'product_type' => 'built_in_beverage_refrigerator',
      'overall_width_mm' => builder::UNDER_COUNTER_FRIDGE_WIDTH,
      'overall_depth_mm' => builder::UNDER_COUNTER_FRIDGE_OVERALL_DEPTH,
      'cabinet_depth_excluding_handle_mm' =>
        builder::UNDER_COUNTER_FRIDGE_DEPTH,
      'overall_height_mm' => builder::UNDER_COUNTER_FRIDGE_MAX_HEIGHT,
      'opening_width_mm' => builder::UNDER_COUNTER_FRIDGE_OPENING_WIDTH,
      'opening_depth_mm' => builder::UNDER_COUNTER_FRIDGE_OPENING_DEPTH,
      'opening_height_mm' => builder::UNDER_COUNTER_FRIDGE_OPENING_HEIGHT,
      'capacity_l' => builder::UNDER_COUNTER_FRIDGE_CAPACITY_L,
      'shelf_count' => 3,
      'presentation_contents' => 'empty'
    }
    unless expected_attributes.all? do |key, expected|
             actual = purchased.definition.get_attribute(builder::ADICT, key)
             if expected.is_a?(Numeric)
               actual.to_f == expected.to_f
             else
               actual.to_s == expected.to_s
             end
           end
      raise "bar fridge #{index} did not retain its product metadata."
    end
    unless purchased.definition.get_attribute(builder::ADICT, 'front_vented') &&
           purchased.definition.get_attribute(builder::ADICT, 'hinge_reversible') &&
           entity_attribute(purchased, builder::ADICT, 'hinge').to_s == 'right' &&
           entity_attribute(purchased, builder::ADICT,
                            'door_open_percent').to_i.zero?
      raise "bar fridge #{index} lost its ventilation, reversible-hinge, or closed-door contract."
    end

    validate_bar_fridge_intake_geometry!(builder, purchased, index)

    missing = BAR_FRIDGE_INTERNAL_NAMES.reject do |name|
      exact_named_descendant(purchased, name)
    end
    raise "bar fridge #{index} is missing detailed assemblies: " \
          "#{missing.join(', ')}." unless missing.empty?

    shelf_count = (1..3).inject(0) do |total, number|
      total + exact_named_descendants(
        purchased, "Empty Adjustable Wire Shelf #{number}"
      ).length
    end
    glass_count = (1..3).inject(0) do |total, number|
      total + exact_named_descendants(
        purchased, "Smoked Toughened Glass Pane #{number}"
      ).length
    end
    unless shelf_count == 3 && glass_count == 3
      raise "bar fridge #{index} has #{shelf_count} empty shelves and " \
            "#{glass_count} glass panes; expected three of each."
    end
    if named_descendant(purchased.definition, 'Bottle') ||
       named_descendant(purchased.definition, 'Beverage Can')
      raise "bar fridge #{index} contains display bottles or cans."
    end
  end

  def validate_bar_fridge_intake_geometry!(builder, purchased, index)
    installed_height = entity_attribute(
      purchased, builder::ADICT, 'overall_height_mm'
    ).to_f
    grille_height = 82.0 + installed_height -
                    builder::UNDER_COUNTER_FRIDGE_MIN_HEIGHT
    layout = builder.under_counter_fridge_front_grille_layout(grille_height)
    intakes = exact_named_descendants(
      purchased, 'Open Front Compressor Intake Grille'
    )
    unless intakes.length == 1 && intakes.first.is_a?(Sketchup::Group)
      raise "bar fridge #{index} has #{intakes.length} front compressor " \
            'intake grilles; expected one presentation Group.'
    end
    intake = intakes.first
    if entity_attribute(intake, builder::ADICT, 'part')
      raise "bar fridge #{index} front intake became a second OpenCutList part."
    end
    validate_open_refrigeration_grille_geometry!(
      builder, intake, layout, "bar fridge #{index} front compressor intake"
    )

    unit = builder::MM.to_f
    origin = intake.transformation.origin
    actual_origin = [origin.x, origin.y, origin.z].map do |value|
      value.to_f / unit
    end
    expected_origin = [5.0, 0.0, 5.0]
    actual_origin.zip(expected_origin).each do |actual, expected|
      next if (actual - expected).abs <= 0.2

      raise "bar fridge #{index} front-intake origin is " \
            "#{actual_origin.inspect}; expected #{expected_origin.inspect} mm."
    end

    intake_bounds = intake.bounds
    intake_min = [intake_bounds.min.x, intake_bounds.min.y,
                  intake_bounds.min.z].map { |value| value.to_f / unit }
    intake_max = [intake_bounds.max.x, intake_bounds.max.y,
                  intake_bounds.max.z].map { |value| value.to_f / unit }
    expected_min = [5.0,
                    refrigeration_layout_min_y(layout), 5.0]
    expected_max = [5.0 + layout[:width],
                    refrigeration_layout_max_y(layout),
                    5.0 + layout[:height]]
    assert_refrigeration_bounds!(
      intake_min, intake_max, expected_min, expected_max,
      "bar fridge #{index} front compressor intake"
    )

    expected_attributes = {
      'front_intake_geometry_revision' => layout[:revision],
      'front_intake_gross_free_area_cm2' => layout[:gross_free_area_cm2],
      'front_intake_control_obstruction_area_cm2' =>
        layout[:control_obstruction_area_cm2],
      'front_intake_free_area_cm2' => layout[:free_area_cm2]
    }
    expected_attributes.each do |key, expected|
      actual = entity_attribute(purchased, builder::ADICT, key).to_f
      next if (actual - expected.to_f).abs <= 0.02

      raise "bar fridge #{index} attribute #{key} is #{actual}; expected " \
            "#{expected} from its realized intake layout."
    end
    gross = layout[:gross_free_area_cm2].to_f
    obstruction = layout[:control_obstruction_area_cm2].to_f
    net = layout[:free_area_cm2].to_f
    unless gross > obstruction && obstruction > 0.0 && net > 0.0 &&
           (gross - obstruction - net).abs <= 0.02
      raise "bar fridge #{index} intake areas are gross #{gross}, control " \
            "obstruction #{obstruction}, net #{net}; expected gross minus " \
            'control obstruction to equal positive net free area.'
    end
  end

  def validate_dishwasher_furniture_front!(builder, host, data, index)
    door = named_descendant(host, 'Dishwasher Furniture Door')
    unless door
      raise "dishwasher #{index} has no full-height furniture door instance."
    end

    host_width = host.get_attribute(builder::ADICT, 'width').to_f
    host_height = host.get_attribute(builder::ADICT, 'height').to_f
    expected_width = host_width - 2.0 * builder::REVEAL
    expected_height = host_height - data[:plinth_h].to_f -
                      2.0 * builder::REVEAL
    actual_width = entity_attribute(
      door, builder::ADICT, 'panel_width_mm'
    ).to_f
    actual_height = entity_attribute(
      door, builder::ADICT, 'panel_height_mm'
    ).to_f
    tolerance = 0.25
    unless (actual_width - expected_width).abs <= tolerance &&
           (actual_height - expected_height).abs <= tolerance
      raise "dishwasher #{index} furniture front is #{actual_width.round(2)} x " \
            "#{actual_height.round(2)} mm; expected full host face " \
            "#{expected_width.round(2)} x #{expected_height.round(2)} mm."
    end
    unless entity_attribute(door, builder::ADICT, 'hinge_z_mm').to_f ==
           builder::BUILT_IN_DISHWASHER_HINGE_Z.to_f
      raise "dishwasher #{index} furniture door lost the appliance hinge datum."
    end
  end

  def validate_waste_sorting_geometry!(builder, purchased, front, index)
    attrs = builder.waste_sorting_product_attributes(front)
    bounds = purchased.definition.bounds
    unit = builder::MM.to_f
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_size = [bounds.width, bounds.height, bounds.depth].map do |value|
      value.to_f / unit
    end
    expected_min = [0.0, 0.0, 0.0]
    expected_size = [
      attrs['overall_width_mm'], attrs['overall_depth_mm'],
      attrs['overall_height_mm']
    ].map(&:to_f)
    tolerance = 0.25
    min_matches = actual_min.zip(expected_min).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    size_matches = actual_size.zip(expected_size).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    unless min_matches && size_matches
      raise(
        "waste sorter #{index} geometry is min #{actual_min.inspect}, " \
        "size #{actual_size.inspect}; expected min #{expected_min.inspect}, " \
        "size #{expected_size.inspect} mm."
      )
    end

    expected_attributes = {
      'product_model' => attrs['product_model'],
      'overall_width_mm' => attrs['overall_width_mm'],
      'overall_depth_mm' => attrs['overall_depth_mm'],
      'overall_height_mm' => attrs['overall_height_mm'],
      'capacity_l' => attrs['capacity_l'],
      'bin_count' => attrs['bin_count'],
      'bin_capacity_l' => 10,
      'rear_service_clearance_mm' => attrs['rear_service_clearance_mm']
    }
    unless expected_attributes.all? do |key, expected|
             actual = purchased.definition.get_attribute(builder::ADICT, key)
             actual.to_s == expected.to_s
           end
      raise "waste sorter #{index} did not retain its product metadata."
    end

    expected_names = [
      'Support Frame and Full-Extension Runners',
      'Telescopic Soft-Close Runner Pair',
      'Ventilated Organic Waste Bin 10 L',
      'Waste Sorting Bin 2 10 L',
      'Removable Bag-Retaining Ring',
      'Removable Hinged Lid',
      'Waste Stream Marker',
      'Folding Carry Handle',
      'Organic-Waste Ventilation Openings'
    ]
    if attrs['bin_count'].to_i == 4
      expected_names.concat([
        'Waste Sorting Bin 3 10 L', 'Waste Sorting Bin 4 10 L'
      ])
    end
    missing = expected_names.reject do |name|
      named_descendant(purchased.definition, name)
    end
    return if missing.empty?

    raise "waste sorter #{index} is missing detailed assemblies: " \
          "#{missing.join(', ')}."
  end

  def validate_fridge_geometry!(builder, purchased, index)
    bounds = purchased.definition.bounds
    unit = builder::MM.to_f
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    # SketchUp names the axes width (X), height (Y), depth (Z).
    actual_size = [bounds.width, bounds.height, bounds.depth].map do |value|
      value.to_f / unit
    end
    expected_min = [0.0, 0.0, 0.0]
    expected_size = [
      builder::FREESTANDING_FRIDGE_836_WIDTH,
      builder::FREESTANDING_FRIDGE_836_DEPTH,
      builder::FREESTANDING_FRIDGE_836_HEIGHT
    ]
    tolerance = 0.2
    min_matches = actual_min.zip(expected_min).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    size_matches = actual_size.zip(expected_size).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    unless min_matches && size_matches
      raise(
        "freestanding refrigerator #{index} geometry is " \
        "min #{actual_min.inspect}, size #{actual_size.inspect}; expected " \
        "min #{expected_min.inspect}, size #{expected_size.inspect} mm."
      )
    end

    validate_freestanding_refrigeration_grille_geometry!(
      builder, purchased, index
    )
  end

  def validate_freestanding_refrigeration_grille_geometry!(builder,
                                                            purchased, index)
    layout = builder.freestanding_refrigeration_grille_layout
    intakes = exact_named_descendants(
      purchased, 'Bottom Air Intake Grille'
    )
    unless intakes.length == 1 && intakes.first.is_a?(Sketchup::Group)
      raise "freestanding refrigerator #{index} has #{intakes.length} " \
            'bottom intake grilles; expected one presentation Group.'
    end
    intake = intakes.first
    if entity_attribute(intake, builder::ADICT, 'part')
      raise "freestanding refrigerator #{index} bottom intake became a " \
            'second OpenCutList part.'
    end
    validate_open_refrigeration_grille_geometry!(
      builder, intake, layout,
      "freestanding refrigerator #{index} bottom intake"
    )

    unit = builder::MM.to_f
    origin = intake.transformation.origin
    actual_origin = [origin.x, origin.y, origin.z].map do |value|
      value.to_f / unit
    end
    expected_origin = [38.0, 4.0, 5.0]
    actual_origin.zip(expected_origin).each do |actual, expected|
      next if (actual - expected).abs <= 0.2

      raise "freestanding refrigerator #{index} bottom intake origin is " \
            "#{actual_origin.inspect}; expected #{expected_origin.inspect} mm."
    end

    intake_bounds = intake.bounds
    intake_min = [intake_bounds.min.x, intake_bounds.min.y,
                  intake_bounds.min.z].map { |value| value.to_f / unit }
    intake_max = [intake_bounds.max.x, intake_bounds.max.y,
                  intake_bounds.max.z].map { |value| value.to_f / unit }
    expected_min = [38.0,
                    4.0 + refrigeration_layout_min_y(layout), 5.0]
    expected_max = [38.0 + layout[:width],
                    4.0 + refrigeration_layout_max_y(layout),
                    5.0 + layout[:height]]
    assert_refrigeration_bounds!(
      intake_min, intake_max, expected_min, expected_max,
      "freestanding refrigerator #{index} bottom intake"
    )

    base = exact_named_descendant(
      purchased, 'Base Grille and Levelling Feet'
    )
    raise "freestanding refrigerator #{index} has no base assembly." unless base
    expected_net_free_area = 71.39
    gross_free_area = layout[:gross_free_area_cm2].to_f
    unique_clip_obstruction = layout[:clip_obstruction_area_cm2].to_f
    net_free_area = layout[:free_area_cm2].to_f
    valid_layout_areas = gross_free_area > 0.0 &&
      unique_clip_obstruction > 0.0 &&
      (gross_free_area - unique_clip_obstruction - net_free_area).abs <= 0.02 &&
      (net_free_area - expected_net_free_area).abs <= 0.02
    unless valid_layout_areas
      raise "freestanding refrigerator #{index} bottom-intake layout is " \
            "gross #{gross_free_area}, unique clip obstruction " \
            "#{unique_clip_obstruction}, net #{net_free_area}; expected " \
            'gross minus unique clip obstruction to equal 71.39 cm2 net.'
    end

    expected_metadata = {
      'bottom_intake_geometry_revision' => layout[:revision].to_i,
      'bottom_intake_gross_free_area_cm2' => gross_free_area,
      'bottom_intake_clip_obstruction_area_cm2' => unique_clip_obstruction,
      'bottom_intake_free_area_cm2' => net_free_area
    }
    [['nested Base group', base], ['purchased product', purchased]].each do |entry|
      owner_label, owner = entry
      expected_metadata.each do |key, expected|
        actual = owner.get_attribute(builder::ADICT, key)
        valid = if key == 'bottom_intake_geometry_revision'
                  actual.to_i == expected.to_i
                else
                  (actual.to_f - expected.to_f).abs <= 0.02
                end
        next if valid

        raise "freestanding refrigerator #{index} #{owner_label} #{key} is " \
              "#{actual.inspect}; expected #{expected.inspect} from " \
              'freestanding_refrigeration_grille_layout.'
      end
    end

    lower_door = exact_named_descendant(
      purchased, 'Lower Left Freezer Door'
    )
    body = exact_named_descendant(
      purchased, 'Stainless Steel Look Cabinet'
    )
    feet = exact_named_descendant(purchased, 'Levelling Feet')
    unless lower_door && body && feet
      raise "freestanding refrigerator #{index} lacks a door, body, or feet " \
            'needed for bottom-intake clearance validation.'
    end
    assert_refrigeration_gap!(
      lower_door.bounds.min.z.to_f / unit - intake_max[2],
      "freestanding refrigerator #{index} intake to lower doors"
    )
    assert_refrigeration_gap!(
      body.bounds.min.y.to_f / unit - intake_max[1],
      "freestanding refrigerator #{index} intake to body"
    )
    assert_refrigeration_gap!(
      feet.bounds.min.y.to_f / unit - intake_max[1],
      "freestanding refrigerator #{index} intake to levelling feet"
    )
  end

  def validate_bottom_freezer_595_geometry!(builder, purchased, index)
    bounds = purchased.definition.bounds
    unit = builder::MM.to_f
    actual = [bounds.width, bounds.height, bounds.depth].map { |length| length.to_f / unit }
    unless actual.zip([595.0, 650.0, 1900.0]).all? { |a, b| (a - b).abs <= 0.05 }
      raise "Bottom-freezer #{index} has incorrect geometry bounds #{actual.inspect}."
    end
    unless [bounds.min.x, bounds.min.y, bounds.min.z].all? { |length| length.abs / unit < 0.001 }
      raise 'Bottom-freezer geometry is not authored at the definition origin.'
    end
    builder.freestanding_fridge_bottom_freezer_595_attributes.each do |key, expected|
      unless purchased.definition.get_attribute(builder::ADICT, key) == expected
        raise "Bottom-freezer did not retain #{key}."
      end
    end
    unless purchased.material && purchased.material.get_attribute('ladb_opencutlist', 'type') == HARDWARE
      raise 'Bottom-freezer has no directly assigned Hardware classification.'
    end
    BOTTOM_FREEZER_INTERNAL_NAMES.each do |name|
      unless !exact_named_descendants(purchased, name, []).empty?
        raise "Bottom-freezer presentation is missing #{name}."
      end
    end
    ['Graduated Grey Safety Glass', 'Grey Freezer Safety Glass'].each do |name|
      pane = exact_named_descendants(purchased, name, []).first
      raise "Bottom-freezer #{name} is not a closed glass solid." unless pane && pane.manifold?
      # Colour seams must not become black horizontal lines in native views.
      pane.entities.grep(Sketchup::Edge).each do |edge|
        next unless edge.faces.length == 2 && edge.faces.all? { |face| face.normal.y < -0.99 }
        raise 'Bottom-freezer gradient has a visible internal edge.' unless edge.hidden?
      end
    end
  end

  def validate_top_freezer_700_geometry!(builder, purchased, index)
    bounds = purchased.definition.bounds
    unit = builder::MM.to_f
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_size = [bounds.width, bounds.height, bounds.depth].map do |value|
      value.to_f / unit
    end
    expected_min = [0.0, 0.0, 0.0]
    expected_size = [
      builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH,
      builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH,
      builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT
    ]
    tolerance = 0.3
    min_matches = actual_min.zip(expected_min).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    size_matches = actual_size.zip(expected_size).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    unless min_matches && size_matches
      raise(
        "460 L top-freezer refrigerator #{index} geometry is " \
        "min #{actual_min.inspect}, size #{actual_size.inspect}; expected " \
        "min #{expected_min.inspect}, size #{expected_size.inspect} mm."
      )
    end

    expected_attributes = {
      'manufacturer' => 'Generic',
      'product_model' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_MODEL,
      'product_type' => 'top_freezer_refrigerator',
      'overall_width_mm' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_WIDTH,
      'overall_depth_mm' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_DEPTH,
      'overall_height_mm' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_HEIGHT,
      'cabinet_width_mm' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_CABINET_WIDTH,
      'cabinet_depth_mm' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_CABINET_DEPTH,
      'cabinet_height_mm' => builder::FREESTANDING_FRIDGE_TOP_FREEZER_700_CABINET_HEIGHT,
      'capacity_l' => 460,
      'capacity_label' => '460 L',
      'freezer_position' => 'top',
      'finish' => 'Matte black',
      'controls' => 'External temperature display',
      'features' =>
        'Top-freezer configuration; external temperature display'
    }
    unless expected_attributes.all? do |key, expected|
             actual = purchased.definition.get_attribute(builder::ADICT, key)
             actual.to_s == expected.to_s
           end
      raise "460 L top-freezer refrigerator #{index} did not retain its product metadata."
    end

    forbidden_keys = %w[
      capacity_cu_ft water_dispenser external_water_dispenser thinq
    ]
    present_forbidden_keys = forbidden_keys.select do |key|
      !purchased.definition.get_attribute(builder::ADICT, key).nil?
    end
    identity = %w[manufacturer product_model controls features].map do |key|
      purchased.definition.get_attribute(builder::ADICT, key).to_s
    end.join(' ')
    unsupported_identity =
      /(?:\blg\b|\bthinq\b|\bdispenser\b|inverter compressor|automatic ice maker|smart controls)/i
    unless present_forbidden_keys.empty? && identity !~ unsupported_identity
      raise "460 L top-freezer refrigerator #{index} retained branded or " \
            'unsupported legacy feature metadata.'
    end

    validate_top_freezer_700_intake_geometry!(builder, purchased, index)

    missing = TOP_FREEZER_INTERNAL_NAMES.reject do |name|
      named_descendant(purchased.definition, name)
    end
    unless missing.empty?
      raise "460 L top-freezer refrigerator #{index} is missing detailed assemblies: " \
            "#{missing.join(', ')}."
    end
    if named_descendant(purchased.definition, 'External Water Dispenser')
      raise "460 L top-freezer refrigerator #{index} unexpectedly models a " \
            'water dispenser on its plain door.'
    end
  end

  def validate_top_freezer_700_intake_geometry!(builder, purchased, index)
    layout = builder.top_freezer_700_refrigeration_grille_layout
    intakes = exact_named_descendants(purchased, 'Bottom Air Intake Grille')
    unless intakes.length == 1 && intakes.first.is_a?(Sketchup::Group)
      raise "460 L top-freezer refrigerator #{index} has #{intakes.length} " \
            'bottom intake grilles; expected one presentation Group.'
    end
    intake = intakes.first
    if entity_attribute(intake, builder::ADICT, 'part')
      raise "460 L top-freezer refrigerator #{index} bottom intake became " \
            'a second OpenCutList part.'
    end
    validate_open_refrigeration_grille_geometry!(
      builder, intake, layout,
      "460 L top-freezer refrigerator #{index} bottom intake"
    )

    unit = builder::MM.to_f
    origin = intake.transformation.origin
    actual_origin = [origin.x, origin.y, origin.z].map do |value|
      value.to_f / unit
    end
    expected_origin = [32.0, 4.0, 4.0]
    actual_origin.zip(expected_origin).each do |actual, expected|
      next if (actual - expected).abs <= 0.2

      raise "460 L top-freezer refrigerator #{index} bottom-intake origin " \
            "is #{actual_origin.inspect}; expected #{expected_origin.inspect} mm."
    end

    intake_bounds = intake.bounds
    intake_min = [intake_bounds.min.x, intake_bounds.min.y,
                  intake_bounds.min.z].map { |value| value.to_f / unit }
    intake_max = [intake_bounds.max.x, intake_bounds.max.y,
                  intake_bounds.max.z].map { |value| value.to_f / unit }
    expected_min = [32.0,
                    4.0 + refrigeration_layout_min_y(layout), 4.0]
    expected_max = [32.0 + layout[:width],
                    4.0 + refrigeration_layout_max_y(layout),
                    4.0 + layout[:height]]
    assert_refrigeration_bounds!(
      intake_min, intake_max, expected_min, expected_max,
      "460 L top-freezer refrigerator #{index} bottom intake"
    )

    base = exact_named_descendant(purchased, 'Levelling Feet and Rear Vent')
    unless base
      raise "460 L top-freezer refrigerator #{index} has no base assembly."
    end
    [base, purchased].each do |owner|
      revision = entity_attribute(
        owner, builder::ADICT, 'bottom_intake_geometry_revision'
      ).to_i
      free_area = entity_attribute(
        owner, builder::ADICT, 'bottom_intake_free_area_cm2'
      ).to_f
      next if revision == layout[:revision].to_i &&
              (free_area - layout[:free_area_cm2].to_f).abs <= 0.02

      raise "460 L top-freezer refrigerator #{index} bottom-intake metadata " \
            "is revision #{revision}, free area #{free_area}; expected " \
            "revision #{layout[:revision]}, #{layout[:free_area_cm2]} cm2."
    end
    unless layout[:free_area_cm2].to_f > 0.0
      raise "460 L top-freezer refrigerator #{index} has no computed " \
            'bottom-intake free area.'
    end

    lower_door = exact_named_descendant(purchased, 'Lower Refrigerator Door')
    body = exact_named_descendant(purchased, 'Matte Black Cabinet Shell')
    unless lower_door && body
      raise "460 L top-freezer refrigerator #{index} lacks the door or body " \
            'needed for intake-clearance validation.'
    end
    assert_refrigeration_gap!(
      lower_door.bounds.min.z.to_f / unit - intake_max[2],
      "460 L top-freezer refrigerator #{index} intake to lower door"
    )
    assert_refrigeration_gap!(
      body.bounds.min.y.to_f / unit - intake_max[1],
      "460 L top-freezer refrigerator #{index} intake to cabinet body"
    )
  end

  def validate_wall_mounted_hood_geometry!(builder, purchased, index)
    bounds = purchased.definition.bounds
    unit = builder::MM.to_f
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_size = [bounds.width, bounds.height, bounds.depth].map do |value|
      value.to_f / unit
    end
    expected_min = [0.0, 0.0, 0.0]
    expected_size = [
      builder::WALL_MOUNTED_HOOD_598_WIDTH,
      builder::WALL_MOUNTED_HOOD_598_DEPTH,
      builder::WALL_MOUNTED_HOOD_598_MIN_EXHAUST_HEIGHT
    ]
    tolerance = 0.3
    min_matches = actual_min.zip(expected_min).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    size_matches = actual_size.zip(expected_size).all? do |actual, expected|
      (actual - expected).abs <= tolerance
    end
    unless min_matches && size_matches
      raise(
        "exterior wall hood #{index} geometry is min #{actual_min.inspect}, " \
        "size #{actual_size.inspect}; expected min #{expected_min.inspect}, " \
        "size #{expected_size.inspect} mm."
      )
    end

    expected_attributes = {
      'wall_hood_product_model' => builder::WALL_MOUNTED_HOOD_598_MODEL,
      'wall_hood_planning_slot_width_mm' =>
        builder::WALL_MOUNTED_HOOD_598_SLOT_WIDTH,
      'wall_hood_overall_width_mm' =>
        builder::WALL_MOUNTED_HOOD_598_WIDTH,
      'wall_hood_overall_depth_mm' =>
        builder::WALL_MOUNTED_HOOD_598_DEPTH,
      'wall_hood_default_overall_height_mm' =>
        builder::WALL_MOUNTED_HOOD_598_MIN_EXHAUST_HEIGHT,
      'wall_hood_exhaust_height_min_mm' =>
        builder::WALL_MOUNTED_HOOD_598_MIN_EXHAUST_HEIGHT,
      'wall_hood_overall_height_max_mm' =>
        builder::WALL_MOUNTED_HOOD_598_MAX_HEIGHT,
      'wall_hood_recirculation_height_min_mm' =>
        builder::WALL_MOUNTED_HOOD_598_MIN_RECIRCULATION_HEIGHT,
      'wall_hood_chimney_width_mm' =>
        builder::WALL_MOUNTED_HOOD_598_CHIMNEY_WIDTH,
      'wall_hood_chimney_depth_mm' =>
        builder::WALL_MOUNTED_HOOD_598_CHIMNEY_DEPTH,
      'wall_hood_outlet_diameter_mm' =>
        builder::WALL_MOUNTED_HOOD_598_OUTLET_DIAMETER,
      'wall_hood_speed_count' => 3,
      'wall_hood_motor_power_w' => 110,
      'wall_hood_total_power_w' => 118,
      'wall_hood_exhaust_airflow_max_m3h' => 400,
      'wall_hood_min_clearance_gas_hob_mm' => 650
    }
    unless expected_attributes.all? do |key, expected|
             actual = purchased.definition.get_attribute(builder::ADICT, key)
             actual.to_s == expected.to_s
           end
      raise "exterior wall hood #{index} did not retain its product metadata."
    end

    missing = WALL_MOUNTED_HOOD_INTERNAL_NAMES.reject do |name|
      named_descendant(purchased.definition, name)
    end
    unless missing.empty?
      raise "exterior wall hood #{index} is missing detailed assemblies: " \
            "#{missing.join(', ')}."
    end
    if named_descendant(
      purchased.definition, '1090 mm Power Cord and Moulded Plug'
    )
      raise "exterior wall hood #{index} unexpectedly models its service flex."
    end
  end

  def validate_freestanding_cooker_geometry!(builder, purchased, index)
    unit = builder::MM.to_f
    bounds = purchased.definition.bounds
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_max = [bounds.max.x, bounds.max.y, bounds.max.z].map do |value|
      value.to_f / unit
    end
    actual_size = [bounds.width, bounds.height, bounds.depth].map do |value|
      value.to_f / unit
    end
    tolerance = 0.3
    collision_envelope =
      actual_min[0].abs <= tolerance &&
      (actual_size[0] - builder::FREESTANDING_COOKER_600_WIDTH).abs <= tolerance &&
      actual_min[1] <= -builder::FREESTANDING_COOKER_600_HANDLE_PROJECTION + tolerance &&
      actual_max[1] >= 640.0 &&
      actual_min[2].abs <= tolerance &&
      (actual_max[2] - builder::FREESTANDING_COOKER_600_RENDERED_HEIGHT).abs <= tolerance
    unless collision_envelope
      raise(
        "freestanding cooker #{index} geometry is min #{actual_min.inspect}, " \
        "max #{actual_max.inspect}, size #{actual_size.inspect}; expected a " \
        "600 mm body width, 58 mm handle projection, rear service projection, " \
        "and 916 mm highest cooktop point."
      )
    end

    expected_attributes = {
      'product_model' => builder::FREESTANDING_COOKER_600_MODEL,
      'overall_width_mm' => builder::FREESTANDING_COOKER_600_WIDTH,
      'nominal_body_depth_mm' => builder::FREESTANDING_COOKER_600_BODY_DEPTH,
      'nominal_body_height_mm' => builder::FREESTANDING_COOKER_600_BODY_HEIGHT,
      'highest_cooktop_point_mm' => builder::FREESTANDING_COOKER_600_RENDERED_HEIGHT,
      'front_handle_projection_mm' =>
        builder::FREESTANDING_COOKER_600_HANDLE_PROJECTION,
      'front_knob_projection_mm' =>
        builder::FREESTANDING_COOKER_600_KNOB_PROJECTION,
      'oven_door_open_projection_mm' =>
        builder::FREESTANDING_COOKER_600_DOOR_OPEN_PROJECTION,
      'burner_count' => 4,
      'total_rated_thermal_input_kw' => 11.5,
      'oven_capacity_l' => 81,
      'oven_program_count' => 17,
      'cabinet_opening_width_mm' => 600
    }
    unless expected_attributes.all? do |key, expected|
             actual = purchased.definition.get_attribute(builder::ADICT, key)
             actual.to_s == expected.to_s
           end
      raise "freestanding cooker #{index} did not retain its product metadata."
    end
    unless purchased.definition.get_attribute(
      builder::ADICT, 'burner_outputs_kw'
    ).to_s == '6.0;1.5;2.0;2.0'
      raise "freestanding cooker #{index} has the wrong burner outputs."
    end
    unless purchased.definition.get_attribute(
      builder::ADICT, 'oven_door_open_degrees'
    ).to_f.abs <= tolerance
      raise "freestanding cooker #{index} was not built in its shared closed state."
    end

    deck = named_descendant(purchased.definition, 'Matte Stainless Cooktop Deck')
    raise "freestanding cooker #{index} has no stainless cooktop deck." unless deck

    deck_bounds = deck.bounds
    deck_min = [deck_bounds.min.x, deck_bounds.min.y, deck_bounds.min.z].map do |value|
      value.to_f / unit
    end
    deck_size = [deck_bounds.width, deck_bounds.height].map do |value|
      value.to_f / unit
    end
    unless deck_min[0].abs <= tolerance && deck_min[1].abs <= tolerance &&
           (deck_min[2] - 882.0).abs <= tolerance &&
           (deck_size[0] - 600.0).abs <= tolerance &&
           (deck_size[1] - 600.0).abs <= tolerance
      raise "freestanding cooker #{index} cooktop deck is min " \
            "#{deck_min.inspect}, size #{deck_size.inspect}; expected " \
            'a 600 x 600 mm deck beginning at Z=882 mm.'
    end

    burners = named_descendant(purchased.definition, 'Four Brass Gas Burners')
    raise "freestanding cooker #{index} has no burner assembly." unless burners

    burner_rows = direct_children(burners).select do |entity|
      entity.respond_to?(:name) && entity.name.to_s.end_with?('Burner')
    end
    outputs = burner_rows.each_with_object({}) do |burner, result|
      result[burner.name.to_s] = burner.get_attribute(
        builder::ADICT, 'output_kw'
      ).to_f
    end
    expected_outputs = {
      'Front Left Triple-Ring Burner' => 6.0,
      'Front Right Auxiliary Burner' => 1.5,
      'Rear Left Semi-Rapid Burner' => 2.0,
      'Rear Right Semi-Rapid Burner' => 2.0
    }
    unless outputs == expected_outputs
      raise "freestanding cooker #{index} burner layout is #{outputs.inspect}; " \
            "expected #{expected_outputs.inspect}."
    end

    knobs = exact_named_descendant(
      purchased.definition, 'Four Front Gas Control Knobs'
    )
    knob_count = if knobs
                   direct_children(knobs).count do |entity|
                     entity.respond_to?(:name) &&
                       entity.name.to_s =~ /\APush-and-Turn Gas Control \d+\z/
                   end
                 else
                   0
                 end
    raise "freestanding cooker #{index} has #{knob_count} gas controls, expected 4." unless knob_count == 4

    racks = named_descendant(purchased.definition, 'Five Rack Levels')
    rack_count = if racks
                   direct_children(racks).count do |entity|
                     entity.respond_to?(:name) &&
                       entity.name.to_s =~ /\ARack Level \d+\z/
                   end
                 else
                   0
                 end
    raise "freestanding cooker #{index} has #{rack_count} rack levels, expected 5." unless rack_count == 5

    glass = named_descendant(purchased.definition, 'Cool-Touch Triple Glass Layers')
    glass_count = if glass
                    direct_children(glass).count do |entity|
                      entity.respond_to?(:name) &&
                        entity.name.to_s =~ /\ASafety Glass Layer \d+\z/
                    end
                  else
                    0
                  end
    raise "freestanding cooker #{index} has #{glass_count} door-glass layers, expected 3." unless glass_count == 3

    missing = COOKER_INTERNAL_NAMES.reject do |name|
      named_descendant(purchased.definition, name)
    end
    return if missing.empty?

    raise "freestanding cooker #{index} is missing detailed assemblies: " \
          "#{missing.join(', ')}."
  end

  def validate_freestanding_washing_machine_geometry!(builder, purchased,
                                                       index)
    unless purchased.is_a?(Sketchup::ComponentInstance)
      raise "freestanding washing machine #{index} is not a ComponentInstance."
    end

    material = purchased.material
    material_name = if material && material.respond_to?(:name)
                      material.name.to_s
                    else
                      ''
                    end
    material_type = if material && material.respond_to?(:get_attribute)
                      material.get_attribute(builder::OCL_DICT, 'type').to_i
                    else
                      0
                    end
    part_kind = purchased.definition.get_attribute(
      builder::ADICT, 'part_kind'
    ).to_s
    part_family = purchased.definition.get_attribute(
      builder::ADICT, 'part_family'
    ).to_s
    unless material_name == WASHING_MACHINE_BOM_MATERIAL &&
           material_type == HARDWARE && part_kind == 'hardware' &&
           part_family == WASHING_MACHINE_BOM_FAMILY
      raise "freestanding washing machine #{index} purchased part is family " \
            "#{part_family.inspect}, kind #{part_kind.inspect}, material " \
            "#{material_name.inspect}, type #{material_type}; expected " \
            "#{WASHING_MACHINE_BOM_FAMILY.inspect}, Hardware type 5, and " \
            "#{WASHING_MACHINE_BOM_MATERIAL.inspect}."
    end

    unit = builder::MM.to_f
    bounds = purchased.definition.bounds
    actual_min = [bounds.min.x, bounds.min.y, bounds.min.z].map do |value|
      value.to_f / unit
    end
    actual_max = [bounds.max.x, bounds.max.y, bounds.max.z].map do |value|
      value.to_f / unit
    end
    tolerance = 0.3
    envelope_valid =
      actual_min[0].abs <= tolerance && actual_min[1].abs <= tolerance &&
      actual_min[2].abs <= tolerance &&
      (actual_max[0] -
       builder::FREESTANDING_WASHING_MACHINE_600_WIDTH).abs <= tolerance &&
      (actual_max[1] -
       builder::FREESTANDING_WASHING_MACHINE_600_DEPTH).abs <= tolerance &&
      (actual_max[2] -
       builder::FREESTANDING_WASHING_MACHINE_600_HEIGHT).abs <= tolerance
    unless envelope_valid
      raise "freestanding washing machine #{index} closed geometry is min " \
            "#{actual_min.inspect}, max #{actual_max.inspect}; expected it " \
            'inside and reaching the fixed 600 x 659 x 850 mm envelope.'
    end

    expected_attributes = {
      'product_model' => builder::FREESTANDING_WASHING_MACHINE_600_MODEL,
      'product_type' => 'freestanding_front_load_washing_machine',
      'installation_type' => 'freestanding',
      'fixed_dimensions' => true,
      'overall_width_mm' =>
        builder::FREESTANDING_WASHING_MACHINE_600_WIDTH,
      'overall_depth_mm' =>
        builder::FREESTANDING_WASHING_MACHINE_600_DEPTH,
      'overall_height_mm' =>
        builder::FREESTANDING_WASHING_MACHINE_600_HEIGHT,
      'capacity_kg' =>
        builder::FREESTANDING_WASHING_MACHINE_600_CAPACITY_KG,
      'drum_capacity_l' =>
        builder::FREESTANDING_WASHING_MACHINE_600_DRUM_CAPACITY_L,
      'maximum_spin_rpm' =>
        builder::FREESTANDING_WASHING_MACHINE_600_MAX_SPIN_RPM,
      'door_hinge' => 'left',
      'geometry_revision' =>
        builder::FREESTANDING_WASHING_MACHINE_600_GEOMETRY_REVISION
    }
    expected_attributes.each do |key, expected|
      actual = entity_attribute(purchased, builder::ADICT, key)
      valid = if expected.is_a?(Numeric)
                (actual.to_f - expected.to_f).abs <= 0.02
              else
                actual == expected
              end
      next if valid

      raise "freestanding washing machine #{index} attribute #{key} is " \
            "#{actual.inspect}; expected #{expected.inspect}."
    end
    model_value = entity_attribute(purchased, builder::ADICT, 'product_model')
    unless model_value.to_s == 'generic_washer_600_10kg'
      raise "freestanding washing machine #{index} model is " \
            "#{model_value.inspect}; expected the generic internal ID."
    end
    open_degrees = entity_attribute(
      purchased, builder::ADICT, 'washing_machine_door_open_degrees'
    ).to_f
    unless open_degrees.abs <= tolerance
      raise "freestanding washing machine #{index} was not built in its " \
            'shared closed state.'
    end

    missing = WASHING_MACHINE_INTERNAL_NAMES.reject do |name|
      named_descendant(purchased.definition, name)
    end
    unless missing.empty?
      raise "freestanding washing machine #{index} is missing detailed " \
            "assemblies: #{missing.join(', ')}."
    end
    validate_washing_machine_convex_glass!(builder, purchased, index)
  end

  def validate_washing_machine_convex_glass!(builder, purchased, index)
    matches = exact_named_descendants(purchased, 'Convex Smoked Safety Glass')
    unless matches.length == 1 && matches.first.is_a?(Sketchup::Group)
      raise "freestanding washing machine #{index} has #{matches.length} " \
            'convex safety-glass groups; expected one.'
    end
    glass = matches.first
    if entity_attribute(glass, builder::ADICT, 'part')
      raise "freestanding washing machine #{index} safety glass became a " \
            'separate OpenCutList part.'
    end
    nested = direct_children(glass).select do |child|
      child.is_a?(Sketchup::Group) ||
        child.is_a?(Sketchup::ComponentInstance)
    end
    unless nested.empty?
      raise "freestanding washing machine #{index} safety glass contains " \
            'unexpected nested containers.'
    end

    faces = direct_children(glass).select do |child|
      child.is_a?(Sketchup::Face)
    end
    edges = direct_children(glass).select do |child|
      child.is_a?(Sketchup::Edge)
    end
    validate_washing_machine_glass_topology!(faces, edges, index)

    points = descendant_face_points(glass)
    if points.empty?
      raise "freestanding washing machine #{index} safety glass has no faces."
    end
    unit = builder::MM.to_f
    coordinates = points.map do |point|
      [point.x.to_f / unit, point.y.to_f / unit, point.z.to_f / unit]
    end
    xs = coordinates.map { |point| point[0] }
    zs = coordinates.map { |point| point[2] }
    cx = (xs.min + xs.max) / 2.0
    cz = (zs.min + zs.max) / 2.0
    expected_cx = 300.0
    expected_cz = 475.0
    coordinate_tolerance = 0.02
    unless (cx - expected_cx).abs <= coordinate_tolerance &&
           (cz - expected_cz).abs <= coordinate_tolerance
      raise "freestanding washing machine #{index} safety-glass centre is " \
            "X=#{cx}, Z=#{cz}; expected X=#{expected_cx}, Z=#{expected_cz}."
    end
    radius = builder::FREESTANDING_WASHING_MACHINE_600_GLASS_RADIUS.to_f
    centre_points = coordinates.select do |point|
      radial = Math.sqrt(
        (point[0] - expected_cx)**2 + (point[2] - expected_cz)**2
      )
      radial <= coordinate_tolerance
    end
    edge_points = coordinates.select do |point|
      radial = Math.sqrt(
        (point[0] - expected_cx)**2 + (point[2] - expected_cz)**2
      )
      (radial - radius).abs <= 0.20
    end
    if centre_points.empty? || edge_points.empty?
      raise "freestanding washing machine #{index} safety glass does not " \
            'contain its expected centre and perimeter vertices.'
    end

    centre_y = centre_points.map { |point| point[1] }.min
    edge_front_y = edge_points.map { |point| point[1] }.min
    rear_y = edge_points.map { |point| point[1] }.max
    expected_edge_y =
      builder::FREESTANDING_WASHING_MACHINE_600_GLASS_EDGE_Y.to_f
    expected_centre_y = expected_edge_y -
      builder::FREESTANDING_WASHING_MACHINE_600_GLASS_BULGE.to_f
    expected_rear_y =
      builder::FREESTANDING_WASHING_MACHINE_600_GLASS_REAR_Y.to_f
    tolerance = 0.20
    valid_profile =
      (centre_y - expected_centre_y).abs <= tolerance &&
      (edge_front_y - expected_edge_y).abs <= tolerance &&
      (rear_y - expected_rear_y).abs <= tolerance &&
      centre_y + tolerance < edge_front_y &&
      (xs.max - xs.min - radius * 2.0).abs <= tolerance &&
      (zs.max - zs.min - radius * 2.0).abs <= tolerance
    unless valid_profile
      raise "freestanding washing machine #{index} safety glass is centre Y " \
            "#{centre_y}, front-edge Y #{edge_front_y}, rear Y #{rear_y}, " \
            "diameter #{(xs.max - xs.min).round(2)} x " \
            "#{(zs.max - zs.min).round(2)} mm; expected a roomward centre " \
            "at Y=#{expected_centre_y}, perimeter Y=#{expected_edge_y}, " \
            "rear Y=#{expected_rear_y}, diameter #{radius * 2.0} mm."
    end

    centred_tip = centre_points.all? do |point|
      (point[0] - expected_cx).abs <= coordinate_tolerance &&
        (point[2] - expected_cz).abs <= coordinate_tolerance
    end
    unless centred_tip
      raise "freestanding washing machine #{index} safety-glass tip is not " \
            'centred exactly at X=300 mm, Z=475 mm.'
    end

    validate_washing_machine_glass_normals!(
      builder, faces, index, expected_cx, expected_cz
    )
    validate_washing_machine_glass_containment!(
      builder, purchased, glass, coordinates, index,
      expected_cx, expected_cz
    )
  end

  def validate_washing_machine_glass_topology!(faces, edges, index)
    if faces.empty? || edges.empty?
      raise "freestanding washing machine #{index} safety glass has no " \
            'realized face-and-edge mesh.'
    end

    invalid_edges = edges.reject { |edge| edge.faces.length == 2 }
    unless invalid_edges.empty?
      incidences = invalid_edges.map { |edge| edge.faces.length }
      raise "freestanding washing machine #{index} safety glass is open or " \
            "non-manifold: #{invalid_edges.length} edges have incident-face " \
            "counts #{incidences.uniq.sort.inspect}; every edge must have 2."
    end

    connected_faces = faces.first.all_connected.grep(Sketchup::Face)
    unless connected_faces.length == faces.length
      raise "freestanding washing machine #{index} safety glass has " \
            "#{connected_faces.length} connected faces out of " \
            "#{faces.length}; expected one closed shell."
    end

    inconsistent = edges.select do |edge|
      directions = edge.faces.map do |face|
        vertices = face.outer_loop.vertices
        direction = nil
        vertices.each_with_index do |first, vertex_index|
          following = vertices[(vertex_index + 1) % vertices.length]
          if (edge.start == first && edge.end == following) ||
             (edge.start == following && edge.end == first)
            direction = [first, following]
            break
          end
        end
        direction
      end
      directions.length != 2 || directions.any? { |direction| direction.nil? } ||
        directions[0][0] != directions[1][1] ||
        directions[0][1] != directions[1][0]
    end
    return if inconsistent.empty?

    raise "freestanding washing machine #{index} safety glass has " \
          "#{inconsistent.length} shared edges with inconsistent face winding."
  end

  def validate_washing_machine_glass_normals!(builder, faces, index, cx, cz)
    unit = builder::MM.to_f
    edge_y = builder::FREESTANDING_WASHING_MACHINE_600_GLASS_EDGE_Y.to_f
    rear_y = builder::FREESTANDING_WASHING_MACHINE_600_GLASS_REAR_Y.to_f
    tolerance = 0.02
    face_coordinates = {}
    faces.each do |face|
      face_coordinates[face] = face.vertices.map do |vertex|
        point = vertex.position
        [point.x.to_f / unit, point.y.to_f / unit, point.z.to_f / unit]
      end
    end
    front_faces = faces.select do |face|
      face_coordinates[face].all? { |point| point[1] <= edge_y + tolerance }
    end
    rear_faces = faces.select do |face|
      face_coordinates[face].all? do |point|
        (point[1] - rear_y).abs <= tolerance
      end
    end
    side_faces = faces - front_faces - rear_faces
    segments = builder::FREESTANDING_WASHING_MACHINE_600_GLASS_SEGMENTS.to_i
    radial_steps =
      builder::FREESTANDING_WASHING_MACHINE_600_GLASS_RADIAL_STEPS.to_i
    expected_front_count = segments * radial_steps
    valid_partition =
      front_faces.length == expected_front_count &&
      side_faces.length == segments && rear_faces.length == 1 &&
      side_faces.all? do |face|
        ys = face_coordinates[face].map { |point| point[1] }
        (ys.min - edge_y).abs <= tolerance &&
          (ys.max - rear_y).abs <= tolerance
      end
    unless valid_partition
      raise "freestanding washing machine #{index} safety-glass face " \
            "partition is front=#{front_faces.length}, " \
            "side=#{side_faces.length}, rear=#{rear_faces.length}; expected " \
            "#{expected_front_count}, #{segments}, 1 with a continuous wall."
    end

    bad_front = front_faces.reject { |face| face.normal.y.to_f < -0.01 }
    bad_rear = rear_faces.reject { |face| face.normal.y.to_f > 0.99 }
    bad_side = side_faces.reject do |face|
      coordinates = face_coordinates[face]
      face_cx = coordinates.inject(0.0) { |sum, point| sum + point[0] } /
        coordinates.length.to_f
      face_cz = coordinates.inject(0.0) { |sum, point| sum + point[2] } /
        coordinates.length.to_f
      normal = face.normal
      outward_dot = normal.x.to_f * (face_cx - cx) +
        normal.z.to_f * (face_cz - cz)
      normal.y.to_f.abs <= 0.01 && outward_dot > 0.01
    end
    return if bad_front.empty? && bad_side.empty? && bad_rear.empty?

    raise "freestanding washing machine #{index} safety-glass normals are " \
          "misoriented on #{bad_front.length} front, #{bad_side.length} " \
          "side, and #{bad_rear.length} rear faces."
  end

  def validate_washing_machine_glass_containment!(builder, purchased, glass,
                                                   coordinates, index, cx, cz)
    surrounds = exact_named_descendants(
      purchased, 'Broad White Sculpted Door Surround'
    )
    unless surrounds.length == 1 && surrounds.first.is_a?(Sketchup::Group)
      raise "freestanding washing machine #{index} has " \
            "#{surrounds.length} named door surrounds; expected one."
    end

    unit = builder::MM.to_f
    glass_min = [0, 1, 2].map do |axis|
      coordinates.map { |point| point[axis] }.min
    end
    glass_max = [0, 1, 2].map do |axis|
      coordinates.map { |point| point[axis] }.max
    end
    surround_bounds = surrounds.first.bounds
    surround_min = [surround_bounds.min.x, surround_bounds.min.y,
                    surround_bounds.min.z].map { |value| value.to_f / unit }
    surround_max = [surround_bounds.max.x, surround_bounds.max.y,
                    surround_bounds.max.z].map { |value| value.to_f / unit }
    product_bounds = purchased.definition.bounds
    product_min = [product_bounds.min.x, product_bounds.min.y,
                   product_bounds.min.z].map { |value| value.to_f / unit }
    product_max = [product_bounds.max.x, product_bounds.max.y,
                   product_bounds.max.z].map { |value| value.to_f / unit }
    tolerance = 0.20
    surround_cx = (surround_min[0] + surround_max[0]) / 2.0
    surround_cz = (surround_min[2] + surround_max[2]) / 2.0
    surround_contains = (0..2).all? do |axis|
      glass_min[axis] + tolerance >= surround_min[axis] &&
        glass_max[axis] - tolerance <= surround_max[axis]
    end
    product_contains = (0..2).all? do |axis|
      glass_min[axis] + tolerance >= product_min[axis] &&
        glass_max[axis] - tolerance <= product_max[axis]
    end
    centred_in_surround =
      (surround_cx - cx).abs <= tolerance &&
      (surround_cz - cz).abs <= tolerance
    return if surround_contains && product_contains && centred_in_surround

    raise "freestanding washing machine #{index} safety glass bounds " \
          "#{glass_min.inspect}..#{glass_max.inspect} are not centred and " \
          'contained by the named door surround and purchased-product envelope.'
  end

  # Exercise the exact new hierarchy: one non-part Island container, ordinary
  # nested Base-module containers, and one non-part worktop wrapper around the
  # single manufactured Island Countertop leaf component.
  def build_test_island(model)
    builder = KitchenCrafter::Builder
    island_builder = KitchenCrafter::IslandBuilder
    finish = builder.material(model, 'KCS MCP Island Front', '#b7c5b0')
    recipe = island_builder.default_recipe
    appliance_recipe = recipe.merge(
      'modules' => %w[built_in_dishwasher_598 oven_housing pullout_waste_sorting_600 under_sink_waste_sorting_600].each_with_index.map do |front, index|
        { 'id' => "M#{index + 1}", 'front' => front, 'width' => 600 }
      end, 'body_height' => 900, 'plinth_h' => 80
    )
    fixture = island_builder.build(model, appliance_recipe, 'shaker', finish, {})
    raise 'Island appliance bays failed to build.' unless fixture
    dishwasher = fixture.entities.grep(Sketchup::ComponentInstance).find do |part|
      part.definition.get_attribute(builder::ADICT, 'island_module_id') == 'M1'
    end
    raise 'Island dishwasher is off the floor.' unless dishwasher &&
      dishwasher.transformation.origin.z.abs < 0.001
    recipe['name'] = 'KCS MCP OpenCutList Island'
    # Exercise the side-return contract as well as the island hierarchy: the
    # combined countertop must reserve its two outer waterfall bands around
    # the first and last cabinet instead of sharing their side-panel volume.
    recipe['waterfall'] = 'both'
    recipe['lamps'] = true
    # acceptance_options deliberately exercises the built-in base for ordinary
    # cabinets. The managed-island fixture verifies the documented default
    # recessed plinth, so do not let that unrelated cabinet choice leak here.
    island_opts = acceptance_options('#b7c5b0').merge(
      mat_mode: 'full', base: 'plinth', countertop_profile: 'bullnose'
    )
    definition = island_builder.build(
      model, recipe, 'shaker', finish, island_opts
    )
    raise 'Kitchen island did not build.' unless definition

    transformation = Geom::Transformation.translation(
      [0, 1000.0 * builder::MM, 0]
    )
    instance = model.entities.add_instance(definition, transformation)
    raise 'Kitchen island did not place.' unless instance

    instance.name = 'KCS MCP Island'
    instance
  end

  # Exercises the same G recipe path as the selected-lines configurator. The
  # direct geometry is intentionally small and square so this acceptance check
  # focuses on the manufactured peninsula leaves: a finished rear panel and a
  # finished free-end panel must both be component instances.
  def build_test_g(model)
    planning = KitchenCrafter::PlanningRequest
    planner = KitchenCrafter::LayoutPlanner
    contract = KitchenCrafter::LayoutContract
    picked = lambda do |id, origin, direction, length, kind = 'wall'|
      {
        'id' => id, 'kind' => kind, 'clear_length_mm' => length,
        'origin_mm' => origin, 'direction' => direction,
        'room_facing_normal' => [direction[1], -direction[0]],
        'room_facing_normal_status' => 'user_confirmed', 'source' => 'picked_edge'
      }
    end
    request = planning.normalize(
      'seed' => 9, 'acquisition_mode' => 'picked_run_edges',
      'pick_tolerances' => contract.default_pick_tolerances,
      'topology' => { 'label' => 'g', 'peninsula_run_id' => 'D',
                      'parent_run_id' => 'C', 'peninsula_join_type' => 'peninsula_terminal' },
      'runs' => [
        picked.call('A', [0, 0], [0, 1], 2600),
        picked.call('B', [2800, 0], [-1, 0], 2800),
        picked.call('C', [2800, 2600], [0, -1], 2600),
        picked.call('D', [1800, 2600], [1, 0], 1000, 'peninsula')
      ]
    )
    recipe = planner.generate(request)
    definition = KitchenCrafter::LayoutBuilder.build(model, recipe)
    raise 'G layout did not build.' unless definition

    instance = model.entities.add_instance(definition, Geom::Transformation.new)
    raise 'G layout did not place.' unless instance

    instance.name = 'KCS MCP G Peninsula'
    instance
  end

  # The reconstructed scratch path: two cabinets placed by coordinate in one
  # scene, with no exact-width filler modules or planner lineup to reflow.
  def build_test_freeform(model)
    builder = KitchenCrafter::Builder
    scene = KitchenCrafter::FreeformScene.parse(
      'schema_id' => KitchenCrafter::FreeformScene::SCHEMA_ID,
      'name' => 'KCS MCP Freeform Scene',
      'shape' => 'straight',
      'build_settings' => {
        'style_id' => 'shaker',
        'builder_options' => acceptance_options('#c7d5df'),
        'resolved_dimensions' => {
          'base_height_mm' => 880,
          'cabinet_depth_mm' => 619,
          'wall_cabinet_height_mm' => 800,
          'wall_cabinet_depth_mm' => 389,
          'wall_mount_height_mm' => 1500,
          'worktop_thickness_mm' => 38,
          'front_thickness_mm' => 19,
          'carcass_thickness_mm' => 18,
          'plinth_height_mm' => 80,
          'tall_height_mm' => 2100
        }
      },
      'runs' => [{
        'id' => 'A', 'kind' => 'wall', 'clear_length_mm' => 2600,
        'origin_mm' => [0, 0], 'direction' => [1, 0],
        'room_facing_normal' => [0, -1],
        'levels' => {
          'base' => { 'cabinet_depth_mm' => 619 },
          'wall' => { 'mount_height_mm' => 1500 }
        }
      }],
      'placements' => [
        { 'id' => 'F1', 'run_id' => 'A', 'level' => 'base', 'kind' => 'storage',
          'front' => 'door', 'position_mm' => 0, 'width_mm' => 600,
          'height_mm' => 880, 'depth_mm' => 619, 'drawers' => 0, 'shelves' => 1 },
        { 'id' => 'F2', 'run_id' => 'A', 'level' => 'wall', 'kind' => 'storage',
          'front' => 'door', 'position_mm' => 900, 'width_mm' => 600,
          'height_mm' => 800, 'depth_mm' => 389, 'drawers' => 0, 'shelves' => 1 }
      ]
    )
    finish = builder.material(model, 'KCS MCP Freeform Front', '#c7d5df')
    definition = KitchenCrafter::FreeformBuilder.build(
      model, scene, { front: finish }, false, false
    )
    raise 'Freeform scene did not build.' unless definition

    instance = model.entities.add_instance(definition, Geom::Transformation.new)
    raise 'Freeform scene did not place.' unless instance

    instance.name = 'KCS MCP Freeform Scene'
    instance
  end

  def acceptance_options(finish_value)
    {
      shelves: 2,
      hinge: 'left',
      doors: 'single',
      base: 'builtin',
      plinth: true,
      countertop: false,
      mat_mode: 'fronts',
      finish_scope: 'fronts',
      ftype: 'color',
      fvalue: finish_value,
      panel_direction: true,
      texture_direction: 'vertical',
      handle_style: 'round_bar',
      handle_size: 128,
      detail_quality: 'standard',
      edge_radius: 0.8,
      joinery: 'confirmat'
    }
  end

  def validate_drawer_box_clearance!(failures, builder, drawer, drawer_name,
                                     drawer_transform)
    box = exact_named_descendant(drawer, 'Box')
    return 0 unless box

    construction = builder.normalize_construction_opts({})
    panel_t = construction[:panel_thickness].to_f
    reveal = construction[:front_reveal].to_f
    unit = builder::MM.to_f
    wall_names = ['Left Side', 'Right Side', 'Back']
    panels = direct_children(box)
    walls = panels.select do |entity|
      wall_names.include?(entity.respond_to?(:name) ? entity.name.to_s : '')
    end
    bottom = panels.find do |entity|
      entity.respond_to?(:name) && entity.name.to_s == 'Bottom'
    end
    unless walls.length == wall_names.length
      failures << "#{drawer_name} Box has #{walls.length} tray walls; expected #{wall_names.length}."
    end
    expected_wall_z = panel_t - reveal
    walls.each do |wall|
      z = wall.transformation.origin.z.to_f / unit
      unless (z - expected_wall_z).abs <= 0.1
        failures << "#{drawer_name} #{wall.name} begins at #{z.round(2)} mm; " \
                    "expected #{expected_wall_z.round(2)} mm above the case datum."
      end
    end
    unless bottom
      failures << "#{drawer_name} Box has no manufactured Bottom panel."
      return walls.length
    end
    moving = direct_named_child(drawer, 'Moving Drawer')
    moving_z = moving ? moving.transformation.origin.z.to_f / unit : 0.0
    floor_z = drawer_transform.origin.z.to_f / unit + moving_z +
              box.transformation.origin.z.to_f / unit +
              bottom.transformation.origin.z.to_f / unit
    unless floor_z + reveal > panel_t
      failures << "#{drawer_name} Box floor at #{floor_z.round(2)} mm does not clear " \
                  'the carcass Bottom.'
    end
    walls.length + 1
  end

  def inspect_drawer_runner_structure(root_entities)
    builder = KitchenCrafter::Builder
    failures = []
    operational_drawers = 0
    false_fronts = 0
    runner_pairs = 0
    box_clearance_checks = 0
    nominal_lengths = []
    travels = []
    visited_paths = 0

    walk = nil
    clearance_fixtures = [
      'KCS MCP Shallow Drawer Bank',
      'KCS MCP Medium Drawer Bank',
      'KCS MCP Deep Drawer Bank'
    ]
    walk = lambda do |entities, depth, parent_transform, fixture_name|
      next if entities.nil? || depth > 14

      entities.to_a.each do |entity|
        next unless entity.is_a?(Sketchup::Group) ||
                    entity.is_a?(Sketchup::ComponentInstance)

        visited_paths += 1
        name = entity.name.to_s
        current_fixture = depth.zero? ? name : fixture_name
        current_transform = parent_transform * entity.transformation
        runner_pairs += 1 if name == DRAWER_RUNNER_BOM_FAMILY
        if name =~ /\ADrawer \d+\z/
          direct = direct_children(entity)
          moving = direct.select do |child|
            child.respond_to?(:name) && child.name.to_s == 'Moving Drawer'
          end
          pairs = direct.select do |child|
            child.respond_to?(:name) &&
              child.name.to_s == DRAWER_RUNNER_BOM_FAMILY
          end
          has_box = !exact_named_descendant(entity, 'Box').nil?
          if has_box || !moving.empty?
            operational_drawers += 1
            if clearance_fixtures.include?(current_fixture)
              box_clearance_checks += validate_drawer_box_clearance!(
                failures, builder, entity, name, current_transform
              )
            end
            failures << "#{name} has #{moving.length} Moving Drawer children; expected 1." unless
              moving.length == 1
            failures << "#{name} has #{pairs.length} Drawer Runner Pair components; expected 1." unless
              pairs.length == 1
            validate_drawer_runner_pair!(
              failures, builder, entity, moving.first, pairs.first, name
            ) if moving.length == 1 && pairs.length == 1
            if pairs.length == 1
              nominal_lengths << entity_attribute(
                pairs.first, builder::ADICT, 'nominal_length_mm'
              ).to_f
              travels << entity_attribute(
                pairs.first, builder::ADICT, 'travel_mm'
              ).to_f
            end
          else
            false_fronts += 1
            failures << "#{name} is a fixed false front but owns a runner pair." unless
              pairs.empty?
          end
        end

        is_part = if entity.respond_to?(:definition)
                    entity.definition.get_attribute(builder::ADICT, 'part')
                  end
        next if is_part

        children = direct_children(entity)
        walk.call(children, depth + 1, current_transform, current_fixture) unless
          children.empty?
      end
    end
    walk.call(root_entities, 0, Geom::Transformation.new, nil)

    if operational_drawers <= 0
      failures << 'No operational generic drawers were found for runner inspection.'
    end
    unless runner_pairs == operational_drawers
      failures << "Found #{runner_pairs} Drawer Runner Pair instances for " \
                  "#{operational_drawers} operational drawers."
    end

    {
      'failures' => failures,
      'summary' => {
        'operational_generic_drawers' => operational_drawers,
        'generic_false_fronts' => false_fronts,
        'drawer_runner_pair_instances' => runner_pairs,
        'drawer_box_clearance_checks' => box_clearance_checks,
        'drawer_runner_min_nominal_length_mm' =>
          nominal_lengths.empty? ? 0.0 : nominal_lengths.min.round(2),
        'drawer_runner_max_travel_mm' =>
          travels.empty? ? 0.0 : travels.max.round(2),
        'drawer_runner_inspected_paths' => visited_paths
      }
    }
  end

  def validate_drawer_runner_pair!(failures, builder, drawer, moving, pair,
                                   drawer_name)
    unless pair.is_a?(Sketchup::ComponentInstance)
      failures << "#{drawer_name} runner pair is not a ComponentInstance."
      return
    end
    part_kind = pair.definition.get_attribute(builder::ADICT, 'part_kind').to_s
    failures << "#{drawer_name} runner pair is not stamped as hardware." unless
      part_kind == 'hardware'
    material_type = if pair.material && pair.material.respond_to?(:get_attribute)
                      pair.material.get_attribute(builder::OCL_DICT, 'type').to_i
                    else
                      0
                    end
    failures << "#{drawer_name} runner pair material is not Hardware type 5." unless
      material_type == HARDWARE

    revision = entity_attribute(
      pair, builder::ADICT, 'slide_geometry_revision'
    ).to_i
    failures << "#{drawer_name} runner pair has geometry revision #{revision}." unless
      revision == builder::DRAWER_SLIDE_GEOMETRY_REVISION
    nominal = entity_attribute(pair, builder::ADICT, 'nominal_length_mm').to_f
    travel = entity_attribute(pair, builder::ADICT, 'travel_mm').to_f
    failures << "#{drawer_name} runner pair has no nominal length." unless nominal > 0
    failures << "#{drawer_name} runner pair has invalid travel #{travel}." unless
      travel > 0 && travel <= nominal

    groups = {}
    DRAWER_RUNNER_INTERNAL_NAMES.each do |name|
      groups[name] = exact_named_descendant(pair.definition, name)
      failures << "#{drawer_name} runner pair is missing #{name}." unless groups[name]
    end

    moving_formula = entity_attribute(
      moving, 'dynamic_attributes', '_formula_y'
    ).to_s.gsub(/\s+/, '').downcase
    unless moving_formula.include?('parent!drawer_extension')
      failures << "#{drawer_name} Moving Drawer does not follow drawer_extension."
    end
    relay_formula = entity_attribute(
      pair, 'dynamic_attributes', '_formula_drawer_extension'
    ).to_s.gsub(/\s+/, '').downcase
    unless relay_formula.include?('parent!drawer_extension')
      failures << "#{drawer_name} runner pair does not relay drawer_extension."
    end
    intermediate = groups['Intermediate Telescopic Members']
    intermediate_formula = entity_attribute(
      intermediate, 'dynamic_attributes', '_formula_y'
    ).to_s.gsub(/\s+/, '').downcase
    unless intermediate_formula.include?('parent!drawer_extension') &&
           (intermediate_formula.include?('/2') ||
            intermediate_formula.include?('*0.5'))
      failures << "#{drawer_name} intermediate stages do not follow half extension."
    end
    runner_moving = groups['Moving Drawer Members']
    runner_formula = entity_attribute(
      runner_moving, 'dynamic_attributes', '_formula_y'
    ).to_s.gsub(/\s+/, '').downcase
    unless runner_formula.include?('parent!drawer_extension')
      failures << "#{drawer_name} moving runner stages do not follow full extension."
    end

    if moving.respond_to?(:transformation) &&
       runner_moving.respond_to?(:transformation) &&
       intermediate.respond_to?(:transformation)
      moving_y = moving.transformation.origin.y.to_f / builder::MM.to_f
      runner_y = runner_moving.transformation.origin.y.to_f /
                 builder::MM.to_f
      middle_y = intermediate.transformation.origin.y.to_f /
                 builder::MM.to_f
      unless (moving_y - runner_y).abs <= 0.08
        failures << "#{drawer_name} carriage and moving runner differ by " \
                    "#{(moving_y - runner_y).abs.round(3)} mm."
      end
      unless (middle_y - moving_y / 2.0).abs <= 0.08
        failures << "#{drawer_name} intermediate runner is not at half the " \
                    'carriage extension.'
      end
    end

    drawer_extension = entity_attribute(
      drawer, 'dynamic_attributes', 'drawer_extension'
    )
    failures << "#{drawer_name} has no drawer_extension driver." if
      drawer_extension.nil?

    validate_drawer_runner_geometry!(
      failures, builder, pair, groups, drawer_name
    )
  end

  # Inspect the realized face geometry, not only its metadata. Each rail stage
  # must occupy its own slice of the 12.7 mm side envelope and the telescoping
  # members must still overlap at the cabinet's current preview extension. This
  # catches both the former nested-solid shimmer and rails that visually detach
  # at full opening.
  def validate_drawer_runner_geometry!(failures, builder, pair, groups,
                                       drawer_name)
    stage_names = [
      'Fixed Cabinet Members',
      'Intermediate Telescopic Members',
      'Moving Drawer Members'
    ]
    stages = stage_names.map do |name|
      points = descendant_face_points(groups[name])
      if points.empty?
        failures << "#{drawer_name} #{name} has no realized face geometry."
      end
      [name, points]
    end
    return if stages.any? { |_name, points| points.empty? }

    stage_points = stages.inject([]) { |all, entry| all.concat(entry[1]) }
    xs = stage_points.map { |point| point.x.to_f }
    centre_x = (xs.min + xs.max) / 2.0
    race_gap = builder::DRAWER_SLIDE_RACE_GAP.to_f
    geometry_tolerance = 0.08

    %w[left right].each do |side|
      ranges = stages.map do |name, points|
        side_points = points.select do |point|
          side == 'left' ? point.x.to_f < centre_x : point.x.to_f > centre_x
        end
        if side_points.empty?
          failures << "#{drawer_name} #{name} is missing its #{side} member."
          next
        end
        xs = side_points.map { |point| point.x.to_f / builder::MM.to_f }
        [xs.min, xs.max, name]
      end.compact.sort_by { |range| range[0] }
      next unless ranges.length == stage_names.length

      ranges.each_cons(2) do |first, second|
        gap = second[0] - first[1]
        next if gap + geometry_tolerance >= race_gap

        failures << "#{drawer_name} #{side} runner stages #{first[2]} and " \
                    "#{second[2]} have only #{gap.round(3)} mm separation; " \
                    "expected #{race_gap.round(3)} mm."
      end
    end

    y_ranges = stages.each_with_object({}) do |entry, output|
      name, points = entry
      ys = points.map { |point| point.y.to_f / builder::MM.to_f }
      output[name] = [ys.min, ys.max]
    end
    [
      ['Fixed Cabinet Members', 'Intermediate Telescopic Members'],
      ['Intermediate Telescopic Members', 'Moving Drawer Members']
    ].each do |first_name, second_name|
      first = y_ranges[first_name]
      second = y_ranges[second_name]
      overlap = [first[1], second[1]].min - [first[0], second[0]].max
      next if overlap + geometry_tolerance >= 45.0

      failures << "#{drawer_name} #{first_name} and #{second_name} retain " \
                  "only #{overlap.round(2)} mm rail engagement; expected at " \
                  'least 45 mm.'
    end
  end

  def descendant_face_points(entity, transform = nil, points = [])
    return points unless entity

    transform ||= Geom::Transformation.new
    if entity.is_a?(Sketchup::Face)
      entity.vertices.each do |vertex|
        points << vertex.position.transform(transform)
      end
      return points
    end
    return points unless entity.respond_to?(:definition) ||
                         entity.respond_to?(:entities)

    local = if entity.respond_to?(:transformation)
              entity.transformation
            else
              Geom::Transformation.new
            end
    combined = transform * local
    direct_children(entity).each do |child|
      if child.is_a?(Sketchup::Face)
        child.vertices.each do |vertex|
          points << vertex.position.transform(combined)
        end
      elsif child.respond_to?(:definition) || child.respond_to?(:entities)
        descendant_face_points(child, combined, points)
      end
    end
    points
  end

  # Enumerate instance paths rather than unique definitions. This deliberately
  # differs from manufacturing_leaf_count: the continuous-worktop assertion
  # must catch two live copies of one shared Countertop definition.
  def manufacturing_leaf_paths(entity, path = [], found = [])
    builder = KitchenCrafter::Builder
    direct_children(entity).each do |child|
      next unless child.respond_to?(:definition) || child.respond_to?(:entities)

      name = child.respond_to?(:name) ? child.name.to_s : ''
      child_path = path + [name]
      definition = child.respond_to?(:definition) ? child.definition : nil
      if definition && definition.get_attribute(builder::ADICT, 'part')
        found << { 'entity' => child, 'path' => child_path }
      else
        manufacturing_leaf_paths(child, child_path, found)
      end
    end
    found
  end

  def transformed_definition_bounds_mm(instance, transform, builder)
    return nil unless instance && instance.respond_to?(:definition)

    combined = transform * instance.transformation
    bounds = instance.definition.bounds
    points = (0..7).map { |index| bounds.corner(index).transform(combined) }
    unit = builder::MM.to_f
    coordinates = [
      points.map { |point| point.x.to_f / unit },
      points.map { |point| point.y.to_f / unit },
      points.map { |point| point.z.to_f / unit }
    ]
    {
      'min' => coordinates.map(&:min),
      'max' => coordinates.map(&:max)
    }
  end

  def vertical_face_hits_mm(definition, x_mm, y_mm, z_min_mm, z_max_mm,
                            builder)
    unit = builder::MM.to_f
    origin = Geom::Point3d.new(
      x_mm.to_f * unit, y_mm.to_f * unit, (z_min_mm.to_f - 1.0) * unit
    )
    direction = Geom::Vector3d.new(0, 0, 1)
    accepted = %w[PointInside PointOnVertex PointOnEdge].each_with_object([]) do |name, codes|
      codes << Sketchup::Face.const_get(name) if Sketchup::Face.const_defined?(name)
    end
    hits = []
    definition.entities.grep(Sketchup::Face).each do |face|
      point = Geom.intersect_line_plane([origin, direction], face.plane)
      next unless point

      z = point.z.to_f / unit
      next if z < z_min_mm.to_f - 0.1 || z > z_max_mm.to_f + 0.1
      next unless accepted.include?(face.classify_point(point))
      next if hits.any? { |existing| (existing - z).abs <= 0.05 }

      hits << z
    end
    hits.sort
  end

  def profile_contains_xy?(profile, x, y)
    x > profile['x'].to_f && x < profile['x'].to_f + profile['width'].to_f &&
      y > profile['y'].to_f && y < profile['y'].to_f + profile['depth'].to_f
  end

  def continuous_worktop_cutouts_open?(leaf, profiles, builder, failures)
    bounds = leaf.definition.bounds
    z_min = bounds.min.z.to_f / builder::MM.to_f
    z_max = bounds.max.z.to_f / builder::MM.to_f
    profiles.each do |profile|
      x0 = profile['x'].to_f
      y0 = profile['y'].to_f
      width = profile['width'].to_f
      depth = profile['depth'].to_f
      cx = x0 + width / 2.0
      cy = y0 + depth / 2.0
      inside = [
        [cx, cy], [x0 + 3.0, cy], [x0 + width - 3.0, cy],
        [cx, y0 + 3.0], [cx, y0 + depth - 3.0]
      ]
      inside.each do |x, y|
        hits = vertical_face_hits_mm(
          leaf.definition, x, y, z_min, z_max, builder
        )
        next if hits.empty?

        failures << "Continuous worktop #{profile['label']} aperture is " \
                    "blocked at [#{x.round(2)}, #{y.round(2)}] by Z hits " \
                    "#{hits.map { |value| value.round(2) }.inspect}."
      end

      outside = [
        [x0 - 3.0, cy], [x0 + width + 3.0, cy],
        [cx, y0 - 3.0], [cx, y0 + depth + 3.0]
      ]
      outside.each do |x, y|
        next if profiles.any? { |other| profile_contains_xy?(other, x, y) }

        hits = vertical_face_hits_mm(
          leaf.definition, x, y, z_min, z_max, builder
        )
        has_bottom = hits.any? { |z| (z - z_min).abs <= 0.1 }
        has_top = hits.any? { |z| (z - z_max).abs <= 0.1 }
        next if has_bottom && has_top

        failures << "Continuous worktop land outside #{profile['label']} " \
                    "is missing slab faces at [#{x.round(2)}, #{y.round(2)}]."
      end
    end
  end

  def cutlist_rows(cutlist)
    cutlist.groups.to_a.each_with_object([]) do |group, rows|
      group.parts.each do |part|
        rows << {
          'name' => part.name.to_s,
          'count' => part.count.to_i,
          'material' => group.material_name.to_s,
          'material_type' => group.material_type.to_i
        }
      end
    end
  end

  def inspect_continuous_corner_worktop(fixture)
    builder = KitchenCrafter::Builder
    recipe_builder = KitchenCrafter::LayoutBuilder
    failures = []
    root = fixture[:definition]
    recipe = fixture[:recipe]
    neighbor_id = fixture[:neighbor_run_id].to_s
    direct = root.entities.to_a
    wrapper = direct.detect do |entity|
      entity.respond_to?(:name) && entity.name.to_s == "#{neighbor_id} worktop"
    end
    if wrapper.nil?
      failures << "Continuous corner worktop #{neighbor_id} wrapper is missing."
      return {
        'failures' => failures,
        'summary' => { 'continuous_corner_profile_scribe' => false }
      }
    end

    unexpected_patches = direct.select do |entity|
      entity.respond_to?(:name) && entity.name.to_s.start_with?('Corner worktop')
    end
    unless unexpected_patches.empty?
      failures << 'Seamless blind corner created a duplicate root corner patch.'
    end

    leaves = manufacturing_leaf_paths(wrapper).select do |item|
      item['entity'].definition.get_attribute(builder::ADICT, 'part_family').to_s ==
        'Countertop'
    end
    if leaves.length != 1
      failures << "Continuous corner wrapper has #{leaves.length} Countertop leaves; expected 1."
      return {
        'failures' => failures,
        'summary' => { 'continuous_corner_profile_scribe' => false }
      }
    end

    leaf = leaves.first['entity']
    failures << 'Continuous corner Countertop is not manifold.' unless leaf.manifold?
    dims = recipe['build_settings']['resolved_dimensions']
    runs = recipe['runs'].each_with_object({}) do |run, result|
      result[run['id'].to_s] = run
    end
    neighbor = runs[neighbor_id]
    join = recipe['joins'].detect do |entry|
      Array(entry['run_ids']).map(&:to_s).include?(neighbor_id) &&
        entry['type'].to_s == 'inside_corner'
    end
    connection = recipe_builder.blind_corner_worktop_connection(
      join, neighbor, dims
    )
    if connection.nil?
      failures << 'Continuous corner connection metadata is missing.'
    else
      bridge = recipe_builder.corner_worktop_bridge_width(
        recipe, dims, connection
      )
      expected_width = neighbor['clear_length_mm'].to_f -
                       connection[:takeoff_mm].to_f + bridge
      actual_width = wrapper.definition.get_attribute(builder::ADICT, 'width').to_f
      unless (actual_width - expected_width).abs <= 0.2
        failures << "Continuous corner slab width is #{actual_width.round(3)} mm; " \
                    "expected #{expected_width.round(3)} mm."
      end

      hidden_edges = leaf.definition.entities.grep(Sketchup::Edge).select do |edge|
        edge.respond_to?(:hidden?) && edge.hidden?
      end
      hidden_x = hidden_edges.flat_map do |edge|
        [edge.start.position.x.to_f, edge.end.position.x.to_f]
      end.map { |value| value / builder::MM.to_f }
      expected_scribe = bridge + builder::CTOP_OH_F.to_f -
                        connection[:clearance_mm].to_f
      if hidden_x.empty?
        failures << 'Continuous corner slab has no hidden scribed-end edges.'
      else
        unless hidden_x.min.abs <= 0.1 &&
               (hidden_x.max - expected_scribe).abs <= 0.2
          failures << "Continuous corner hidden-edge X range is " \
                      "#{hidden_x.min.round(3)}..#{hidden_x.max.round(3)} mm; " \
                      "expected 0..#{expected_scribe.round(3)} mm."
        end
        unique_x = hidden_x.map { |value| value.round(3) }.uniq
        if unique_x.length < 3
          failures << 'Continuous corner end is still rectangular instead of profile-scribed.'
        end
      end
    end

    {
      'failures' => failures,
      'summary' => {
        'continuous_corner_profile_scribe' => failures.empty?,
        'continuous_corner_countertop_manifold' => leaf.manifold?,
        'continuous_corner_countertop_leaves' => leaves.length
      }
    }
  end

  def inspect_continuous_worktop(fixture, cutlist)
    builder = KitchenCrafter::Builder
    recipe_builder = KitchenCrafter::LayoutBuilder
    root = fixture[:definition]
    recipe = fixture[:recipe]
    dims = recipe['build_settings']['resolved_dimensions']
    failures = []
    direct = root.entities.to_a
    worktops = direct.select do |entity|
      entity_attribute(
        entity, builder::ADICT, recipe_builder::ADICT_ROLE
      ).to_s == 'worktop'
    end
    modules = direct.select do |entity|
      entity_attribute(
        entity, builder::ADICT, recipe_builder::ADICT_ROLE
      ).to_s == 'module'
    end
    failures << "Continuous layout has #{worktops.length} worktop wrappers; expected 1." unless
      worktops.length == 1
    failures << 'Continuous layout root is incorrectly stamped as a part.' if
      root.get_attribute(builder::ADICT, 'part')
    wrapper = worktops.first
    if wrapper && wrapper.respond_to?(:definition) &&
       wrapper.definition.get_attribute(builder::ADICT, 'part')
      failures << 'Continuous worktop wrapper is incorrectly stamped as a part.'
    end

    root_leaves = manufacturing_leaf_paths(root)
    countertop_paths = root_leaves.select do |item|
      item['entity'].definition.get_attribute(
        builder::ADICT, 'part_family'
      ).to_s == 'Countertop'
    end
    failures << "Continuous layout has #{countertop_paths.length} Countertop leaves; expected 1." unless
      countertop_paths.length == 1
    modules.each do |mod|
      leaked = manufacturing_leaf_paths(mod).select do |item|
        item['entity'].definition.get_attribute(
          builder::ADICT, 'part_family'
        ).to_s == 'Countertop'
      end
      failures << "Module #{mod.name} owns #{leaked.length} duplicate Countertop leaves." unless
        leaked.empty?
    end

    sink_module = modules.detect do |mod|
      mod.name.to_s.start_with?("#{fixture[:sink_id]} ")
    end
    if sink_module.nil?
      failures << 'Continuous layout sink module is missing.'
    elsif sink_module.definition.get_attribute(builder::ADICT, 'countertop') != false
      failures << 'Continuous layout sink module is stamped as owning a Countertop.'
    end

    leaf = countertop_paths.empty? ? nil : countertop_paths.first['entity']
    if leaf
      failures << 'Continuous Countertop leaf is not a ComponentInstance.' unless
        leaf.is_a?(Sketchup::ComponentInstance)
      failures << 'Continuous Countertop leaf is not stamped as a panel part.' unless
        leaf.definition.get_attribute(builder::ADICT, 'part') &&
        leaf.definition.get_attribute(builder::ADICT, 'part_kind').to_s == 'panel'
      fixture[:leaf_name] = leaf.definition.name.to_s
    end

    if wrapper && leaf
      slab = transformed_definition_bounds_mm(
        leaf, wrapper.transformation, builder
      )
      unless (slab['min'][0] - 600.0).abs <= 0.2 &&
             (slab['max'][0] - 3000.0).abs <= 0.2
        failures << "Continuous slab X envelope is #{slab['min'][0].round(2)}.." \
                    "#{slab['max'][0].round(2)} mm; expected 600..3000 mm."
      end
      fridge = modules.detect do |mod|
        mod.name.to_s.start_with?("#{fixture[:fridge_id]} ")
      end
      if fridge
        fridge_bounds = transformed_definition_bounds_mm(
          fridge, Geom::Transformation.new, builder
        )
        unless (slab['min'][0] - fridge_bounds['max'][0]).abs <= 0.2
          failures << 'Continuous slab overlaps or separates from the tall fridge boundary.'
        end
      else
        failures << 'Continuous layout leading tall fridge module is missing.'
      end

      run = recipe['runs'].first
      base = run && (run['levels'] || {})['base']
      module_index = recipe['modules'].each_with_object({}) do |entry, index|
        index[entry['id'].to_s] = entry
      end
      positioned_entries = []
      if base.is_a?(Hash)
        cursor = recipe_builder.takeoff_at_start(recipe, run, 'base')
        Array(base['module_ids_start_to_end']).each do |module_id|
          entry = module_index[module_id.to_s]
          next unless entry

          positioned_entries << entry.merge('position_mm' => cursor)
          cursor += entry['width_mm'].to_f
        end
      end
      spans = KitchenCrafter::WorktopPlanner.plan(
        positioned_entries,
        'front_thickness_mm' => dims['front_thickness_mm'],
        'bridge_open' => true
      )
      span = spans.detect do |candidate|
        candidate['members'].any? do |member|
          member['entry']['cooktop_model'].is_a?(Hash)
        end
      end
      profiles = if span
                   start_mm, = recipe_builder.seamless_corner_span(
                     recipe, run, dims, span['start_mm'], span['end_mm']
                   )
                   recipe_builder.worktop_cutout_profiles(
                     span['members'], recipe, dims, start_mm
                   )
                 else
                   []
                 end
      unless profiles.length == 3
        failures << "Continuous-worktop recipe generated #{profiles.length} " \
                    'opening profiles; expected sink, faucet, and hob.'
      end
      profiles = profiles.each_with_index.map do |profile, index|
        label = if profile['width'].to_f < 100.0
                  'faucet'
                elsif profile['width'].to_f > 550.0
                  'hob'
                else
                  'sink'
                end
        profile.merge('label' => label, 'profile_index' => index)
      end
      profile = entity_attribute(
        leaf, builder::ADICT, 'countertop_profile'
      ).to_s
      fixture[:countertop_profile] = profile
      unless profile == 'bullnose'
        failures << "Continuous worktop carries profile #{profile.inspect}; expected bullnose."
      end
      continuous_worktop_cutouts_open?(leaf, profiles, builder, failures)
    end

    rows = cutlist_rows(cutlist)
    unless cutlist.errors.empty?
      failures << "Continuous-worktop OpenCutList errors: #{cutlist.errors.join(', ')}"
    end
    leaf_rows = fixture[:leaf_name].to_s.empty? ? [] : rows.select do |row|
      row['name'] == fixture[:leaf_name]
    end
    unless leaf_rows.length == 1 && leaf_rows.first['count'] == 1 &&
           leaf_rows.first['material_type'] == SHEET_GOOD &&
           leaf_rows.first['material'].start_with?('Countertop Marble')
      failures << 'Continuous worktop did not produce exactly one quantity-1 ' \
                  'Countertop Marble Sheet Good row.'
    end
    container_names = [root.name.to_s]
    if wrapper
      container_names << wrapper.name.to_s
      container_names << wrapper.definition.name.to_s if wrapper.respond_to?(:definition)
    end
    modules.each do |mod|
      container_names << mod.name.to_s
      container_names << mod.definition.name.to_s if mod.respond_to?(:definition)
    end
    container_names.reject! { |name| name.empty? || name == fixture[:leaf_name] }
    leaked_rows = rows.select do |row|
      container_names.include?(row['name']) ||
        row['name'].start_with?('Auto Layout Worktop A')
    end
    unless leaked_rows.empty?
      failures << "Continuous-worktop containers leaked into OpenCutList: " \
                  "#{leaked_rows.map { |row| row['name'] }.join(', ')}."
    end

    {
      'failures' => failures,
      'summary' => {
        'continuous_worktop_wrappers' => worktops.length,
        'continuous_worktop_countertop_leaves' => countertop_paths.length,
        'continuous_worktop_ocl_rows' => leaf_rows.length,
        'continuous_worktop_ocl_quantity' =>
          leaf_rows.inject(0) { |total, row| total + row['count'] },
        'continuous_worktop_apertures' => 3,
        'continuous_worktop_rebuild_preserved_instance' =>
          fixture[:instance] && fixture[:instance].definition.equal?(root)
      }
    }
  end

  # The composed Auto Island root is a real export record. This catches the
  # tempting regression where the exporter descends into module/leaf parts and
  # loses the single Island occurrence required by the native schedule.
  def inspect_island_export_contract(instance)
    failures = []
    record = nil
    begin
      record = KitchenCrafter::Export.harvest(instance)
    rescue StandardError => error
      failures << "Island export harvest raised #{error.class}: #{error.message}."
    end
    unless record.is_a?(Hash) && record[:category].to_s == 'Island' &&
           KitchenCrafter::Export.ours?(instance)
      failures << 'The composed Island root was not recognized as one export record.'
    end
    bay = instance.definition.entities.grep(Sketchup::ComponentInstance).detect do |entity|
      island_role(entity) == 'module'
    end
    resize_placement = false
    if bay
      tool = KitchenCrafter::Resizer::StretchTool.new
      tool.send(:attach, bay, instance)
      expected = instance.transformation * bay.transformation
      actual = tool.send(:inst_transform)
      resize_placement = actual.to_a.zip(expected.to_a).all? do |left, right|
        (left - right).abs < 1.0e-7
      end
    end
    failures << 'Island resize grips lost the placed root transform.' unless resize_placement
    {
      'failures' => failures,
      'summary' => {
        'island_resize_placement' => resize_placement,
        'island_export_root_recognized' =>
          record.is_a?(Hash) && record[:category].to_s == 'Island'
      }
    }
  end

  def inspect_island_structure(instance)
    failures = []
    unless instance && instance.respond_to?(:definition)
      return {
        'failures' => ['The island instance is unavailable for structural inspection.'],
        'summary' => {}
      }
    end

    root = instance.definition
    direct = root.entities.to_a
    modules = direct.select { |entity| island_role(entity) == 'module' }
    worktops = direct.select { |entity| island_role(entity) == 'worktop' }
    lamps = direct.select { |entity| island_role(entity) == 'lamp' }
    bases = direct.select do |entity|
      entity.respond_to?(:name) && entity.name.to_s == 'Base' &&
        entity.get_attribute(
          KitchenCrafter::Builder::ADICT, 'island_shared_plinth'
        )
    end
    container_definitions = [root]
    (modules + worktops + bases).each do |entity|
      container_definitions << entity.definition if entity.respond_to?(:definition)
    end
    leaked = container_definitions.compact.select do |definition|
      definition.get_attribute(KitchenCrafter::Builder::ADICT, 'part')
    end
    module_leaf_counts = modules.map do |entity|
      manufacturing_leaf_count(entity.definition)
    end
    all_worktop_families = worktops.empty? ? [] : direct_part_families(worktops.first)
    worktop_families = all_worktop_families.select do |family|
      family == 'Island Countertop'
    end
    plinth_families = bases.empty? ? [] : direct_part_families(bases.first)

    failures << 'The Island root is not stamped as category Island.' unless
      root.get_attribute(KitchenCrafter::Builder::ADICT, 'category').to_s == 'Island'
    failures << "Expected four direct module containers, found #{modules.length}." unless
      modules.length == 4
    failures << "Expected one direct worktop container, found #{worktops.length}." unless
      worktops.length == 1
    failures << "Expected one shared Base container, found #{bases.length}." unless
      bases.length == 1
    failures << 'An Island organizational container is stamped as a manufacturing part.' unless
      leaked.empty?
    failures << 'An Island module contains no manufactured leaf components.' if
      module_leaf_counts.any? { |count| count <= 0 }
    failures << 'The worktop wrapper does not contain exactly one Island Countertop leaf.' unless
      worktop_families == ['Island Countertop']
    expected_plinth = [
      'Plinth Front', 'Plinth Left Return', 'Plinth Right Return'
    ].sort
    failures << 'The shared Base does not contain exactly the three plinth boards.' unless
      plinth_families.sort == expected_plinth
    waterfall_structure = inspect_island_waterfalls(root, modules, worktops)
    failures.concat(waterfall_structure['failures'])
    lamp_structure = inspect_island_lamps(root, lamps)
    failures.concat(lamp_structure['failures'])

    {
      'failures' => failures,
      'summary' => {
        'island_module_containers' => modules.length,
        'island_worktop_containers' => worktops.length,
        'island_base_containers' => bases.length,
        'island_module_leaf_counts' => module_leaf_counts,
        'island_worktop_leaf_families' => worktop_families,
        'island_plinth_leaf_families' => plinth_families
      }.merge(waterfall_structure['summary']).merge(lamp_structure['summary'])
    }
  end

  def inspect_island_waterfalls(root, modules, worktops)
    builder = KitchenCrafter::Builder
    dict = builder::ADICT
    unit = builder::MM.to_f
    tolerance = 0.5
    failures = []
    return { 'failures' => ['The island worktop is unavailable for waterfall inspection.'],
             'summary' => {} } if worktops.empty?

    worktop = worktops.first
    countertop_instances = worktop.definition.entities.to_a.select do |entity|
      next false unless entity.respond_to?(:definition)

      entity.definition.get_attribute(dict, 'part_family').to_s ==
        'Island Countertop'
    end
    legacy_waterfall_instances = worktop.definition.entities.to_a.select do |entity|
      entity.respond_to?(:name) && entity.name.to_s.start_with?('Island Waterfall')
    end
    unless countertop_instances.length == 1
      failures << 'Expected one Island Countertop part carrying the waterfall geometry.'
    end
    unless legacy_waterfall_instances.empty?
      failures << 'The island still contains separate Island Waterfall parts.'
    end

    width = root.get_attribute(dict, 'width').to_f
    thickness = root.get_attribute(dict, 'island_worktop_thickness').to_f
    waterfall_height = root.get_attribute(dict, 'island_waterfall_height').to_f
    if waterfall_height <= 0
      failures << 'The island root did not persist a positive waterfall height.'
    end
    countertop = countertop_instances.first
    waterfall_sides = countertop ?
      entity_attribute(countertop, dict, 'island_waterfall').to_s : ''
    side_count = countertop ?
      entity_attribute(countertop, dict, 'island_waterfall_side_count').to_i : 0
    piece_count = countertop ?
      entity_attribute(countertop, dict, 'island_waterfall_piece_count').to_i : 0
    countertop_profile = countertop ?
      entity_attribute(countertop, dict, 'countertop_profile').to_s : ''
    unless countertop_profile == 'bullnose'
      failures << "Island Countertop profile is #{countertop_profile.inspect}; expected bullnose."
    end
    unless waterfall_sides == 'both' && side_count == 2 && piece_count == 1
      failures << 'The island waterfall sides are not carried by one combined countertop part.'
    end
    if countertop && countertop.respond_to?(:manifold?) && !countertop.manifold?
      failures << 'The Island Countertop waterfall is not one manifold U-shaped solid.'
    end
    overall_height = countertop ?
      entity_attribute(countertop, dict, 'island_countertop_overall_height').to_f : 0.0
    unless (overall_height - thickness - waterfall_height).abs <= tolerance
      failures << "The combined Island Countertop overall height is #{overall_height.round(2)} mm; " \
                  "expected #{(thickness + waterfall_height).round(2)} mm."
    end
    if countertop
      bounds = transformed_definition_bounds_mm(
        countertop, worktop.transformation, builder
      )
      worktop_z = worktop.transformation.origin.z.to_f / unit
      top = countertop.definition.entities.grep(Sketchup::Face).find do |face|
        face.vertices.all? { |vertex| (vertex.position.z / unit - thickness).abs < tolerance }
      end
      if !top || top.bounds.min.y.to_f / unit <= tolerance
        failures << 'The bullnose profile did not shape the front edge of the waterfall worktop.'
      end
      expected_min_z = worktop_z - waterfall_height
      expected_max_z = worktop_z + thickness
      unless bounds &&
             (bounds['min'][0] - 0.0).abs <= tolerance &&
             (bounds['max'][0] - width).abs <= tolerance &&
             (bounds['min'][1] - 0.0).abs <= tolerance &&
             (bounds['max'][1] - root.get_attribute(dict, 'depth').to_f).abs <= tolerance &&
             (bounds['min'][2] - expected_min_z).abs <= tolerance &&
             (bounds['max'][2] - expected_max_z).abs <= tolerance
        failures << "The single Island Countertop bounds are #{bounds.inspect}; " \
                    'expected the top and waterfall to share one envelope.'
      end
    end

    ordered_modules = modules.sort_by do |module_instance|
      entity_attribute(module_instance, dict, 'island_module_index').to_i
    end
    first_module = ordered_modules.first
    last_module = ordered_modules.last
    first_x = first_module ? first_module.transformation.origin.x.to_f / unit : nil
    last_x = last_module ? last_module.transformation.origin.x.to_f / unit : nil
    first_width = first_module ? entity_attribute(first_module, dict, 'island_module_width').to_f : 0.0
    last_width = last_module ? entity_attribute(last_module, dict, 'island_module_width').to_f : 0.0
    left_overhang = root.get_attribute(dict, 'left_overhang').to_f
    right_overhang = root.get_attribute(dict, 'right_overhang').to_f
    expected_first_x = left_overhang + thickness
    expected_last_end = width - right_overhang - thickness
    unless first_x && (first_x - expected_first_x).abs <= tolerance
      failures << "First island module starts at #{first_x} mm; expected #{expected_first_x} mm after the left waterfall band."
    end
    unless last_x && (last_x + last_width - expected_last_end).abs <= tolerance
      failures << "Last island module ends at #{last_x && last_x + last_width} mm; expected #{expected_last_end} mm before the right waterfall band."
    end

    {
      'failures' => failures,
      'summary' => {
        'island_waterfall_instances' => legacy_waterfall_instances.length,
        'island_countertop_with_waterfall_parts' => countertop_instances.length,
        'island_waterfall_side_count' => side_count,
        'island_waterfall_piece_count' => piece_count,
        'island_countertop_profile' => countertop_profile,
        'island_waterfall_manifold' => countertop &&
                                      countertop.respond_to?(:manifold?) &&
                                      countertop.manifold?,
        'island_waterfall_thickness_mm' => thickness,
        'island_waterfall_height_mm' => waterfall_height,
        'island_waterfall_worktop_width_mm' => width,
        'island_waterfall_single_part' => failures.empty?
      }
    }
  end

  def inspect_island_lamps(root, lamps)
    builder = KitchenCrafter::Builder
    dict = builder::ADICT
    unit = builder::MM.to_f
    tolerance = 0.5
    failures = []
    expected_centers = [575.0, 1220.0, 1865.0]
    expected_names = (1..3).map do |index|
      "#{ISLAND_LAMP_BOM_FAMILY} #{index}"
    end

    unless root.get_attribute(dict, 'island_lamps') == true &&
           root.get_attribute(dict, 'island_lamp_count').to_i == 3 &&
           (root.get_attribute(dict, 'island_lamp_room_height_mm').to_f -
             3000.0).abs <= tolerance
      failures << 'The island root did not persist three lamps and the fixed 3000 mm ceiling.'
    end
    unless lamps.length == 3
      failures << "Expected three direct island-role lamp instances, found #{lamps.length}."
    end

    component_lamps = lamps.select do |lamp|
      lamp.is_a?(Sketchup::ComponentInstance)
    end
    unless component_lamps.length == lamps.length
      failures << 'An island lamp is not a direct ComponentInstance.'
    end
    definitions = component_lamps.map(&:definition).uniq
    unless component_lamps.empty? || definitions.length == 1
      failures << 'The three equivalent island lamps did not share one definition.'
    end
    unless lamps.map { |lamp| lamp.respond_to?(:name) ? lamp.name.to_s : '' }.sort ==
           expected_names
      failures << 'Island lamp instance names do not preserve the three ordinals.'
    end

    ordered = component_lamps.sort_by do |lamp|
      entity_attribute(lamp, dict, 'island_lamp_index').to_i
    end
    ordered.each_with_index do |lamp, index|
      definition = lamp.definition
      part = definition.get_attribute(dict, 'part')
      part_kind = definition.get_attribute(dict, 'part_kind').to_s
      part_family = definition.get_attribute(dict, 'part_family').to_s
      material = lamp.respond_to?(:material) ? lamp.material : nil
      material_type = if material && material.respond_to?(:get_attribute)
                        material.get_attribute(builder::OCL_DICT, 'type').to_i
                      else
                        0
                      end
      owner = if material && material.respond_to?(:get_attribute)
                material.get_attribute(dict, 'hardware_material_owner').to_s
              else
                ''
              end
      unless part && part_kind == 'hardware' &&
             part_family == ISLAND_LAMP_BOM_FAMILY &&
             material_type == HARDWARE && owner == ISLAND_LAMP_MATERIAL_OWNER
        failures << "Island lamp #{index + 1} is not the owned Hardware type-5 " \
                    "#{ISLAND_LAMP_BOM_FAMILY} component."
      end

      origin = lamp.transformation.origin
      actual_origin = [origin.x, origin.y, origin.z].map do |value|
        value.to_f / unit
      end
      expected_origin = [expected_centers[index], 450.0, 1700.0]
      unless actual_origin.zip(expected_origin).all? { |actual, expected|
               (actual - expected).abs <= tolerance
             }
        failures << "Island lamp #{index + 1} origin is #{actual_origin.inspect}; " \
                    "expected #{expected_origin.inspect} mm."
      end

      expected_attributes = {
        'island_lamp_index' => index,
        'island_lamp_count' => 3,
        'island_lamp_diameter_mm' => 330.0,
        'island_lamp_shade_height_mm' => 300.0,
        'island_lamp_bottom_clearance_mm' => 800.0,
        'island_lamp_room_height_mm' => 3000.0,
        'island_lamp_countertop_top_mm' => 900.0,
        'island_lamp_shade_bottom_mm' => 1700.0,
        'island_lamp_shade_top_mm' => 2000.0,
        'island_lamp_cord_length_mm' => 970.0,
        'island_lamp_canopy_height_mm' => 30.0,
        'island_lamp_total_drop_mm' => 1300.0
      }
      mismatched = expected_attributes.each_with_object([]) do |entry, keys|
        key, expected = entry
        actual = entity_attribute(lamp, dict, key).to_f
        keys << "#{key}=#{actual}" if (actual - expected.to_f).abs > tolerance
      end
      unless mismatched.empty?
        failures << "Island lamp #{index + 1} has incorrect datums: " \
                    "#{mismatched.join(', ')}."
      end
      unless entity_attribute(lamp, dict, 'purchased_separately') == true
        failures << "Island lamp #{index + 1} is not stamped purchased_separately."
      end

      shade_top = entity_attribute(lamp, dict, 'island_lamp_shade_top_mm').to_f
      cord = entity_attribute(lamp, dict, 'island_lamp_cord_length_mm').to_f
      canopy = entity_attribute(lamp, dict, 'island_lamp_canopy_height_mm').to_f
      room = entity_attribute(lamp, dict, 'island_lamp_room_height_mm').to_f
      unless (shade_top + cord + canopy - room).abs <= tolerance
        failures << "Island lamp #{index + 1} cord does not terminate at the ceiling canopy."
      end

      missing = ISLAND_LAMP_INTERNAL_NAMES.reject do |name|
        exact_named_descendant(lamp, name)
      end
      unless missing.empty?
        failures << "Island lamp #{index + 1} is missing nested visuals: " \
                    "#{missing.join(', ')}."
      end
      shade = exact_named_descendant(lamp, 'Woven Rattan Shade')
      if shade && shade.respond_to?(:bounds)
        bounds = shade.bounds
        size = [bounds.width, bounds.height, bounds.depth].map do |value|
          value.to_f / unit
        end
        unless size.zip([330.0, 330.0, 300.0]).all? { |actual, expected|
                 (actual - expected).abs <= tolerance
               }
          failures << "Island lamp #{index + 1} shade envelope is #{size.inspect}; " \
                      'expected 330x330x300 mm.'
        end
      end
    end

    {
      'failures' => failures,
      'summary' => {
        'island_lamp_instances' => lamps.length,
        'island_lamp_definitions' => definitions.length,
        'island_lamp_centers_mm' => expected_centers,
        'island_lamp_y_mm' => 450.0,
        'island_lamp_shade_bottom_mm' => 1700.0,
        'island_lamp_room_height_mm' => 3000.0
      }
    }
  end

  def island_role(entity)
    dict = KitchenCrafter::Builder::ADICT
    role = entity.get_attribute(dict, 'island_role').to_s
    if role.empty? && entity.respond_to?(:definition)
      role = entity.definition.get_attribute(dict, 'island_role').to_s
    end
    role
  end

  def direct_part_families(container)
    entities = if container.respond_to?(:definition)
                 container.definition.entities
               else
                 container.entities
               end
    entities.to_a.each_with_object([]) do |entity, families|
      next unless entity.respond_to?(:definition)
      next unless entity.definition.get_attribute(
        KitchenCrafter::Builder::ADICT, 'part'
      )

      families << entity.definition.get_attribute(
        KitchenCrafter::Builder::ADICT, 'part_family'
      ).to_s
    end
  end

  def manufacturing_leaf_count(definition, visited = {})
    return 0 unless definition && definition.respond_to?(:entities)

    key = definition.respond_to?(:entityID) ? definition.entityID : definition.object_id
    return 0 if visited[key]

    visited[key] = true
    definition.entities.to_a.inject(0) do |count, entity|
      next count unless entity.respond_to?(:definition)

      child = entity.definition
      if child.get_attribute(KitchenCrafter::Builder::ADICT, 'part')
        count + 1
      else
        count + manufacturing_leaf_count(child, visited)
      end
    end
  end

  # Count real instance multiplicity, including repeated instances of a shared
  # door definition. Stop at every manufacturing boundary because decorative
  # groups below a purchased component belong to that one item.
  def manufacturing_family_instance_count(entities, family, depth = 0)
    return 0 unless entities && entities.respond_to?(:to_a)
    return 0 if depth > 20

    entities.to_a.inject(0) do |count, entity|
      if entity.is_a?(Sketchup::ComponentInstance)
        definition = entity.definition
        if definition.get_attribute(
          KitchenCrafter::Builder::ADICT, 'part'
        ) && definition.get_attribute(
          KitchenCrafter::Builder::ADICT, 'part_family'
        ).to_s == family.to_s
          count + 1
        else
          count + manufacturing_family_instance_count(
            definition.entities, family, depth + 1
          )
        end
      elsif entity.is_a?(Sketchup::Group)
        count + manufacturing_family_instance_count(
          entity.entities, family, depth + 1
        )
      else
        count
      end
    end
  end

  def cutlist_name_matches_family?(name, family)
    value = name.to_s
    escaped = Regexp.escape(family)
    value == family ||
      value =~ /\A#{escaped} \d+\z/ ||
      # Manufactured definitions deliberately carry their cut size, optional
      # edge-band marker and SketchUp uniqueness ordinal in the displayed OCL
      # name: e.g. "End Panel 800x600x19 EB-front 6".
      value =~ /\A#{escaped} \d+x\d+x\d+(?: EB-\S+)?(?: \d+)?\z/
  end

  def cutlist_family_rows(rows, family)
    rows.select do |row|
      cutlist_name_matches_family?(row['name'], family)
    end
  end

  def validate_quartz_bom_family(failures, rows, family)
    expected_material = QUARTZ_BOM_MATERIALS[family]
    family_rows = cutlist_family_rows(rows, family).select do |row|
      row['material'].start_with?(expected_material)
    end
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'].start_with?(expected_material)
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{family} row with quantity 2, Hardware type 5, and " \
      "#{expected_material} material; found #{detail}."
    family_rows
  end

  def validate_fridge_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, FRIDGE_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'].start_with?(
              FRIDGE_BOM_MATERIAL
            )
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{FRIDGE_BOM_FAMILY} row with quantity 2, " \
      "Hardware type 5, and #{FRIDGE_BOM_MATERIAL} material; " \
      "found #{detail}."
    family_rows
  end

  def validate_top_freezer_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, TOP_FREEZER_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'].start_with?(
              TOP_FREEZER_BOM_MATERIAL
            )
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{TOP_FREEZER_BOM_FAMILY} row with quantity 2, " \
      "Hardware type 5, and #{TOP_FREEZER_BOM_MATERIAL} material; " \
      "found #{detail}."
    family_rows
  end

  def validate_bottom_freezer_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, BOTTOM_FREEZER_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'].start_with?(
              BOTTOM_FREEZER_BOM_MATERIAL
            )
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{BOTTOM_FREEZER_BOM_FAMILY} row with quantity 2, " \
      "Hardware type 5, and #{BOTTOM_FREEZER_BOM_MATERIAL} material; " \
      "found #{detail}."
    family_rows
  end

  def validate_integrated_fridge_grille_bom(failures, rows)
    family_rows = cutlist_family_rows(
      rows, INTEGRATED_FRIDGE_GRILLE_BOM_FAMILY
    )
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'] ==
              INTEGRATED_FRIDGE_GRILLE_BOM_MATERIAL
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures << "Expected one #{INTEGRATED_FRIDGE_GRILLE_BOM_FAMILY} row " \
                "with quantity 2, Hardware type 5, and exact material " \
                "#{INTEGRATED_FRIDGE_GRILLE_BOM_MATERIAL}; found #{detail}."
    family_rows
  end

  def validate_freestanding_cooker_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, COOKER_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'].start_with?(COOKER_BOM_MATERIAL)
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{COOKER_BOM_FAMILY} row with quantity 2, " \
      "Hardware type 5, and #{COOKER_BOM_MATERIAL} material; " \
      "found #{detail}."
    family_rows
  end

  def validate_freestanding_washing_machine_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, WASHING_MACHINE_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'] == WASHING_MACHINE_BOM_MATERIAL
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{WASHING_MACHINE_BOM_FAMILY} row with quantity 2, " \
      "Hardware type 5, and exact #{WASHING_MACHINE_BOM_MATERIAL} " \
      "material; found #{detail}."
    family_rows
  end

  def validate_wall_mounted_hood_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, WALL_MOUNTED_HOOD_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'].start_with?(
              WALL_MOUNTED_HOOD_BOM_MATERIAL
            )
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{WALL_MOUNTED_HOOD_BOM_FAMILY} row with quantity 2, " \
      "Hardware type 5, and #{WALL_MOUNTED_HOOD_BOM_MATERIAL} material; " \
      "found #{detail}."
    family_rows
  end

  def validate_combi_microwave_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, COMBI_MICROWAVE_595_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 3 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'].start_with?(
              COMBI_MICROWAVE_595_BOM_MATERIAL
            )
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{COMBI_MICROWAVE_595_BOM_FAMILY} row with quantity 3, " \
      "Hardware type 5, and #{COMBI_MICROWAVE_595_BOM_MATERIAL} material; " \
      "found #{detail}."
    family_rows
  end

  def validate_dishwasher_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, DISHWASHER_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'].start_with?(
              DISHWASHER_BOM_MATERIAL
            )
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{DISHWASHER_BOM_FAMILY} row with quantity 2, " \
      "Hardware type 5, and #{DISHWASHER_BOM_MATERIAL} material; " \
      "found #{detail}."
    family_rows
  end

  def validate_bar_fridge_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, BAR_FRIDGE_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'] == BAR_FRIDGE_BOM_MATERIAL
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{BAR_FRIDGE_BOM_FAMILY} row with quantity 2, " \
      "Hardware type 5, and exact #{BAR_FRIDGE_BOM_MATERIAL} material; " \
      "found #{detail}."
    family_rows
  end

  def validate_waste_sorting_bom(failures, rows)
    WASTE_SORTING_BOM_FAMILIES.each_with_object({}) do |pair, result|
      family, expected_material = pair
      family_rows = cutlist_family_rows(rows, family)
      valid = family_rows.length == 1 &&
              family_rows.first['count'] == 2 &&
              family_rows.first['material_type'] == HARDWARE &&
              family_rows.first['material'].start_with?(expected_material)
      unless valid
        detail = family_rows.map do |row|
          "#{row['name']} x#{row['count']} type #{row['material_type']} " \
            "material #{row['material']}"
        end.join('; ')
        detail = 'no rows' if detail.empty?
        failures <<
          "Expected one #{family} row with quantity 2, Hardware type 5, " \
          "and #{expected_material} material; found #{detail}."
      end
      result[family] = family_rows
    end
  end

  def validate_pantry_pullout_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, PANTRY_PULLOUT_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 2 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'].start_with?(
              PANTRY_PULLOUT_BOM_MATERIAL
            )
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{PANTRY_PULLOUT_BOM_FAMILY} row with quantity 2, " \
      "Hardware type 5, and #{PANTRY_PULLOUT_BOM_MATERIAL} material; " \
      "found #{detail}."
    family_rows
  end

  def validate_integrated_hood_bom(failures, rows)
    family_rows = cutlist_family_rows(rows, INTEGRATED_HOOD_BOM_FAMILY)
    valid = family_rows.length == 1 &&
            family_rows.first['count'] == 3 &&
            family_rows.first['material_type'] == HARDWARE &&
            family_rows.first['material'].start_with?(INTEGRATED_HOOD_BOM_MATERIAL)
    return family_rows if valid

    detail = family_rows.map do |row|
      "#{row['name']} x#{row['count']} type #{row['material_type']} " \
        "material #{row['material']}"
    end.join('; ')
    detail = 'no rows' if detail.empty?
    failures <<
      "Expected one #{INTEGRATED_HOOD_BOM_FAMILY} row with quantity 3, " \
      "Hardware type 5, and #{INTEGRATED_HOOD_BOM_MATERIAL} material; found #{detail}."
    family_rows
  end

  def validate_gas_hob_bom(failures, rows)
    GAS_HOB_BOM_FAMILIES.each_with_object({}) do |pair, result|
      family, expected_material = pair
      family_rows = cutlist_family_rows(rows, family)
      valid = family_rows.length == 1 &&
              family_rows.first['count'] == 2 &&
              family_rows.first['material_type'] == HARDWARE &&
              family_rows.first['material'].start_with?(expected_material)
      unless valid
        detail = family_rows.map do |row|
          "#{row['name']} x#{row['count']} type #{row['material_type']} " \
            "material #{row['material']}"
        end.join('; ')
        detail = 'no rows' if detail.empty?
        failures <<
          "Expected one #{family} row with quantity 2, Hardware type 5, " \
          "and #{expected_material} material; found #{detail}."
      end
      result[family] = family_rows
    end
  end

  def validate_finishing_parts_bom(failures, rows)
    FINISHING_BOM_MATERIALS.each_with_object({}) do |pair, result|
      family, expected_material = pair
      family_rows = cutlist_family_rows(rows, family)
      row = family_rows.first
      edge_valid = family == 'Upstand' || (row && row['edge_count'] > 0)
      valid = family_rows.length == 1 && row['count'] == 2 &&
              row['material_type'] == SHEET_GOOD &&
              row['material'].start_with?(expected_material) && edge_valid
      unless valid
        detail = family_rows.map do |candidate|
          "#{candidate['name']} x#{candidate['count']} type " \
            "#{candidate['material_type']} edges #{candidate['edge_count']} " \
            "material #{candidate['material']}"
        end.join('; ')
        detail = 'no rows' if detail.empty?
        edge_note = family == 'Upstand' ? '' : ', with a real edge-band edge'
        failures <<
          "Expected one #{family} row with quantity 2, Sheet Good type 2, " \
          "#{expected_material} material#{edge_note}; found #{detail}."
      end
      result[family] = family_rows
    end
  end

  def inspect_cutlist(cutlist, island_instance = nil, g_instance = nil,
                      drawer_runner_structure = nil,
                      expected_concealed_hinge_quantity = 0)
    island_structure = inspect_island_structure(island_instance)
    g_structure = inspect_g_structure(g_instance)
    drawer_runner_structure ||= {
      'failures' => ['Drawer runner structure was not inspected.'],
      'summary' => { 'operational_generic_drawers' => 0 }
    }
    groups = cutlist.groups.to_a
    rows = groups.each_with_object([]) do |group, output|
      group.parts.each do |part|
        output << {
          'name' => part.name.to_s,
          'count' => part.count.to_i,
          'material' => group.material_name.to_s,
          'material_type' => group.material_type.to_i,
          'edge_count' => part.edge_count.to_i,
          'edge_pattern' => part.edge_pattern.to_s
        }
      end
    end

    unknown_rows = rows.select { |row| row['material_type'].zero? }
    container_rows = rows.select do |row|
      row['name'] == 'Door' ||
        row['name'] =~ /\ADrawer \d+\z/ ||
        row['name'] =~ /\AIsland Module \d+\z/ ||
        row['name'] == 'KCS MCP Island' ||
        row['name'].start_with?('KCS MCP OpenCutList Base') ||
        row['name'].start_with?('KCS MCP OpenCutList Island') ||
        row['name'].start_with?('KCS MCP Quartz Sink Base') ||
        row['name'].start_with?('KCS MCP Refrigerator Refrigerator') ||
        row['name'].start_with?('KCS MCP Freestanding Cooker') ||
        row['name'].start_with?('KCS MCP Freestanding Washing Machine') ||
        row['name'].start_with?('KCS MCP Exterior Wall Hood') ||
        row['name'].start_with?('KCS MCP Built-In Combi Microwave') ||
        row['name'].start_with?('KCS MCP Hosted Combi') ||
        row['name'].start_with?('KCS MCP Dishwasher') ||
        row['name'].start_with?('KCS MCP Built-In Bar Fridge') ||
        row['name'].start_with?('KCS MCP Pull-Out Pantry') ||
        row['name'].start_with?('KCS MCP Waste Sorting') ||
        row['name'].start_with?('KCS MCP Gas Hob') ||
        row['name'].start_with?('KCS MCP 460 L Top-Freezer Refrigerator') ||
        row['name'].start_with?(
          'freestanding refrigerator 496L Quad Door Refrigerator'
        )
    end
    countertop_rows = rows.select do |row|
      (row['name'].start_with?('Countertop') ||
       row['name'].start_with?('Island Countertop')) &&
        row['material'] == 'Countertop Marble'
    end
    island_worktop_rows = countertop_rows.select do |row|
      row['name'].start_with?('Island Countertop') &&
        row['name'].include?('2440x900x20')
    end
    # A waterfall is now part of the single Island Countertop component. Keep
    # this legacy-family probe so the acceptance run fails loudly if a future
    # change accidentally reintroduces separate side-panel rows.
    island_waterfall_rows = cutlist_family_rows(rows, 'Island Waterfall')
    fitted_sink_worktop_rows = countertop_rows.select do |row|
      QUARTZ_WORKTOP_NAME_TOKENS.any? do |token|
        row['name'].include?(token)
      end
    end
    quartz_internal_rows = rows.select do |row|
      QUARTZ_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end
    end
    fridge_internal_rows = rows.select do |row|
      FRIDGE_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['material'].start_with?('FREESTANDING_FRIDGE_836 ')
    end
    top_freezer_internal_rows = rows.select do |row|
      TOP_FREEZER_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['material'].start_with?('Refrigerator ')
    end
    bottom_freezer_internal_rows = rows.select do |row|
      BOTTOM_FREEZER_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['material'].start_with?('Bottom-Freezer ')
    end
    refrigeration_grille_internal_rows = rows.select do |row|
      REFRIGERATION_GRILLE_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end
    end
    cooker_internal_rows = rows.select do |row|
      COOKER_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['name'] =~ /\A(?:Front|Rear) (?:Left|Right) .* Burner\z/ ||
        row['name'] =~ /\APush-and-Turn Gas Control \d+\z/ ||
        row['material'].start_with?('Cooker ')
    end
    washing_machine_internal_rows = rows.select do |row|
      WASHING_MACHINE_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['material'].start_with?('Washing Machine ')
    end
    wall_mounted_hood_internal_rows = rows.select do |row|
      WALL_MOUNTED_HOOD_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['material'].start_with?('Wall Hood ')
    end
    combi_microwave_internal_rows = rows.select do |row|
      COMBI_MICROWAVE_595_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['material'].start_with?('Built-In Combi Microwave ')
    end
    dishwasher_internal_rows = rows.select do |row|
      DISHWASHER_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['material'].start_with?('Dishwasher ')
    end
    bar_fridge_internal_rows = rows.select do |row|
      BAR_FRIDGE_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['name'] =~ /\AEmpty Adjustable Wire Shelf \d+\z/ ||
        row['name'] =~ /\ASmoked Toughened Glass Pane \d+\z/ ||
        row['material'].start_with?('Bar Fridge ')
    end
    waste_sorting_internal_rows = rows.select do |row|
      WASTE_SORTING_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['material'].start_with?('Waste Sorting ') ||
        row['material'].start_with?('Waste Label ')
    end
    pantry_pullout_internal_rows = rows.select do |row|
      PANTRY_PULLOUT_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['material'].start_with?('Pantry Pull-Out ')
    end
    gas_hob_internal_rows = rows.select do |row|
      GAS_HOB_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['name'] =~ /\AGas Burner \d+ - / ||
        row['name'] =~ /\APush-and-Turn Control Knob \d+\z/ ||
        row['material'].start_with?('Gas Hob ')
    end
    drawer_runner_rows = cutlist_family_rows(rows, DRAWER_RUNNER_BOM_FAMILY)
    drawer_runner_internal_rows = rows.select do |row|
      DRAWER_RUNNER_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end
    end
    concealed_hinge_rows = cutlist_family_rows(
      rows, CONCEALED_HINGE_BOM_FAMILY
    )
    concealed_hinge_internal_rows = rows.select do |row|
      CONCEALED_HINGE_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end
    end
    island_lamp_rows = cutlist_family_rows(rows, ISLAND_LAMP_BOM_FAMILY)
    island_lamp_internal_rows = rows.select do |row|
      ISLAND_LAMP_INTERNAL_NAMES.any? do |name|
        cutlist_name_matches_family?(row['name'], name)
      end || row['name'] =~ /\A(?:Clockwise|Counter-clockwise) Strand \d+\z/ ||
        row['material'].start_with?('Pendant Rattan ') ||
        row['material'].start_with?('Pendant Matte Black ') ||
        row['material'].start_with?('Pendant Warm Bulb ')
    end
    island_front_rows = rows.select do |row|
      row['material'].start_with?('KCS MCP Island Front')
    end
    island_drawer_front_rows = island_front_rows.select do |row|
      row['name'].start_with?('Front')
    end
    island_plinth_rows = rows.select do |row|
      row['material'].start_with?('KCS MCP Island Front') &&
        ['Plinth Front', 'Plinth Left Return', 'Plinth Right Return'].any? { |family|
          row['name'].start_with?(family)
        }
    end
    types = rows.map { |row| row['material_type'] }.uniq.sort
    failures = island_structure['failures'].dup + g_structure['failures'] +
               drawer_runner_structure['failures']
    failures << "OpenCutList errors: #{cutlist.errors.join(', ')}" unless cutlist.errors.empty?
    failures << 'No cut-list rows were generated.' if rows.empty?
    failures << "Unknown-material rows: #{unknown_rows.map { |row| row['name'] }.join(', ')}" unless unknown_rows.empty?
    failures << "Container rows leaked into the cut list: #{container_rows.map { |row| row['name'] }.join(', ')}" unless container_rows.empty?
    failures << 'No Sheet Good parts were generated.' unless types.include?(SHEET_GOOD)
    failures << 'No Hardware parts were generated.' unless types.include?(HARDWARE)
    failures << 'No edge-banded Sheet Good row was detected.' unless rows.any? { |row| row['material_type'] == SHEET_GOOD && row['edge_count'] > 0 }
    failures << 'Equivalent parts did not aggregate to quantity 2 or more.' unless rows.any? { |row| row['count'] >= 2 }
    quartz_bom_rows = {}
    QUARTZ_BOM_FAMILIES.each do |family|
      quartz_bom_rows[family] = validate_quartz_bom_family(
        failures, rows, family
      )
    end
    fridge_bom_rows = validate_fridge_bom(failures, rows)
    top_freezer_bom_rows = validate_top_freezer_bom(failures, rows)
    bottom_freezer_bom_rows = validate_bottom_freezer_bom(failures, rows)
    integrated_fridge_grille_bom_rows =
      validate_integrated_fridge_grille_bom(failures, rows)
    cooker_bom_rows = validate_freestanding_cooker_bom(failures, rows)
    washing_machine_bom_rows =
      validate_freestanding_washing_machine_bom(failures, rows)
    wall_mounted_hood_bom_rows =
      validate_wall_mounted_hood_bom(failures, rows)
    combi_microwave_bom_rows = validate_combi_microwave_bom(failures, rows)
    dishwasher_bom_rows = validate_dishwasher_bom(failures, rows)
    bar_fridge_bom_rows = validate_bar_fridge_bom(failures, rows)
    waste_sorting_bom_rows = validate_waste_sorting_bom(failures, rows)
    pantry_pullout_bom_rows = validate_pantry_pullout_bom(failures, rows)
    integrated_hood_bom_rows = validate_integrated_hood_bom(failures, rows)
    gas_hob_bom_rows = validate_gas_hob_bom(failures, rows)
    finishing_bom_rows = validate_finishing_parts_bom(failures, rows)
    unless fitted_sink_worktop_rows.length == 2 &&
           fitted_sink_worktop_rows.inject(0) { |total, row|
             total + row['count']
           } == 2 &&
           fitted_sink_worktop_rows.all? { |row|
             row['material_type'] == SHEET_GOOD
           }
      failures <<
        'The two fitted quartz-sink Countertops did not produce two ' \
        'Sheet Good rows.'
    end
    unless quartz_internal_rows.empty?
      failures <<
        "Quartz sink internals leaked into the cut list: " \
        "#{quartz_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless fridge_internal_rows.empty?
      failures <<
        "FREESTANDING_FRIDGE_836 internals leaked into the cut list: " \
        "#{fridge_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless top_freezer_internal_rows.empty?
      failures <<
        "460 L top-freezer refrigerator internals leaked into the cut list: " \
        "#{top_freezer_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless bottom_freezer_internal_rows.empty?
      failures << "Bottom-freezer internals leaked into the cut list: #{bottom_freezer_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless refrigeration_grille_internal_rows.empty?
      failures << 'Refrigeration grille visual internals leaked into the cut ' \
                  "list: #{refrigeration_grille_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless cooker_internal_rows.empty?
      failures <<
        "Freestanding cooker internals leaked into the cut list: " \
        "#{cooker_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless washing_machine_internal_rows.empty?
      failures <<
        "Freestanding washing machine internals leaked into the cut list: " \
        "#{washing_machine_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless wall_mounted_hood_internal_rows.empty?
      failures <<
        "Exterior wall hood internals leaked into the cut list: " \
        "#{wall_mounted_hood_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless combi_microwave_internal_rows.empty?
      failures <<
        "Combi microwave internals leaked into the cut list: " \
        "#{combi_microwave_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless dishwasher_internal_rows.empty?
      failures <<
        "Dishwasher internals leaked into the cut list: " \
        "#{dishwasher_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless bar_fridge_internal_rows.empty?
      failures <<
        "Bar-fridge internals leaked into the cut list: " \
        "#{bar_fridge_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless waste_sorting_internal_rows.empty?
      failures <<
        "Waste sorting internals leaked into the cut list: " \
        "#{waste_sorting_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless pantry_pullout_internal_rows.empty?
      failures <<
        "Pull-out pantry internals leaked into the cut list: " \
        "#{pantry_pullout_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless gas_hob_internal_rows.empty?
      failures <<
        "Gas hob internals leaked into the cut list: " \
        "#{gas_hob_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    expected_runner_quantity = drawer_runner_structure['summary'][
      'operational_generic_drawers'
    ].to_i
    actual_runner_quantity = drawer_runner_rows.inject(0) do |total, row|
      total + row['count']
    end
    runner_rows_typed = drawer_runner_rows.all? do |row|
      row['material_type'] == HARDWARE
    end
    unless expected_runner_quantity > 0 &&
           actual_runner_quantity == expected_runner_quantity &&
           runner_rows_typed
      failures << "Expected one Hardware type-5 #{DRAWER_RUNNER_BOM_FAMILY} " \
                  "per operational drawer (#{expected_runner_quantity}); " \
                  "found quantity #{actual_runner_quantity}."
    end
    unless drawer_runner_rows.any? { |row| row['count'] >= 2 }
      failures << 'Equivalent drawer runner pairs did not aggregate into one ' \
                  'OpenCutList row.'
    end
    unless drawer_runner_internal_rows.empty?
      failures << "Drawer runner visual internals leaked into the cut list: " \
                  "#{drawer_runner_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    actual_concealed_hinge_quantity = concealed_hinge_rows.inject(0) do |total, row|
      total + row['count']
    end
    hinge_rows_typed = concealed_hinge_rows.all? do |row|
      row['material_type'] == HARDWARE
    end
    unless expected_concealed_hinge_quantity.to_i > 0 &&
           actual_concealed_hinge_quantity ==
             expected_concealed_hinge_quantity.to_i &&
           hinge_rows_typed
      failures << "Expected one Hardware type-5 #{CONCEALED_HINGE_BOM_FAMILY} " \
                  'component per physical concealed hinge ' \
                  "(#{expected_concealed_hinge_quantity}); found quantity " \
                  "#{actual_concealed_hinge_quantity}."
    end
    unless concealed_hinge_internal_rows.empty?
      failures << "Concealed hinge visual internals leaked into the cut list: " \
                  "#{concealed_hinge_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    island_lamp_quantity = island_lamp_rows.inject(0) do |total, row|
      total + row['count']
    end
    unless island_lamp_rows.length == 1 && island_lamp_quantity == 3 &&
           island_lamp_rows.first['material_type'] == HARDWARE &&
           island_lamp_rows.first['material'].start_with?(ISLAND_LAMP_BOM_MATERIAL)
      detail = island_lamp_rows.map do |row|
        "#{row['name']} x#{row['count']} type #{row['material_type']} " \
          "material #{row['material']}"
      end.join('; ')
      detail = 'no rows' if detail.empty?
      failures << "Expected one #{ISLAND_LAMP_BOM_FAMILY} row with quantity 3, " \
                  "Hardware type 5, and #{ISLAND_LAMP_BOM_MATERIAL} material; " \
                  "found #{detail}."
    end
    unless island_lamp_internal_rows.empty?
      failures << "Island pendant-lamp visual internals leaked into the cut list: " \
                  "#{island_lamp_internal_rows.map { |row| row['name'] }.join(', ')}"
    end
    unless island_worktop_rows.length == 1 &&
           island_worktop_rows.inject(0) { |total, row| total + row['count'] } == 1
      failures << 'The island did not produce exactly one continuous Countertop leaf part.'
    end
    unless island_worktop_rows.any? { |row| row['name'].include?('2440x900x20') }
      failures << 'The island Countertop row is not named for its 2440x900x20 mm envelope.'
    end
    unless island_waterfall_rows.empty?
      failures << 'The island waterfall reappeared as a separate OpenCutList row.'
    end
    if island_front_rows.empty?
      failures << 'No island front leaf parts were detected.'
    elsif island_front_rows.any? { |row| row['material_type'] != SHEET_GOOD }
      failures << 'An island front leaf part was not classified as Sheet Good.'
    end
    unless island_front_rows.any? { |row| row['count'] >= 2 }
      failures << 'Equivalent island front parts did not aggregate.'
    end
    unless island_drawer_front_rows.length == 1 &&
           island_drawer_front_rows.first['count'] == 8
      failures << 'The two four-drawer modules did not aggregate to one Front row with quantity 8.'
    end
    expected_plinth_families = [
      'Plinth Front', 'Plinth Left Return', 'Plinth Right Return'
    ]
    unless expected_plinth_families.all? { |family|
             island_plinth_rows.count { |row| row['name'].start_with?(family) } == 1
           } &&
           island_plinth_rows.inject(0) { |total, row| total + row['count'] } == 3
      failures << 'The island plinth is not one front plus two exposed end returns.'
    end

    {
      'pass' => failures.empty?,
      'stage' => 'complete',
      'failures' => failures,
      'worker_options' => {
        'auto_orient' => true,
        'smart_material' => true,
        'part_folding' => false
      },
      'source' => {
        'builder' => BUILDER_PATH,
        'sha256' => Digest::SHA256.file(BUILDER_PATH).hexdigest,
        'builder_sha256' => Digest::SHA256.file(BUILDER_PATH).hexdigest,
        'island_builder' => ISLAND_BUILDER_PATH,
        'island_builder_sha256' => Digest::SHA256.file(ISLAND_BUILDER_PATH).hexdigest
      },
      'summary' => island_structure['summary'].merge(
        'rows' => rows.length,
        'sheet_good_rows' => rows.count { |row| row['material_type'] == SHEET_GOOD },
        'hardware_rows' => rows.count { |row| row['material_type'] == HARDWARE },
        'unknown_rows' => unknown_rows.length,
        'edge_banded_rows' => rows.count { |row| row['edge_count'] > 0 },
        'aggregated_rows' => rows.count { |row| row['count'] >= 2 },
        'quartz_sink_rows' => quartz_bom_rows['Sink'].length,
        'quartz_sink_quantity' => quartz_bom_rows['Sink'].inject(0) { |total, row| total + row['count'] },
        'quartz_faucet_rows' => quartz_bom_rows['Faucet'].length,
        'quartz_faucet_quantity' => quartz_bom_rows['Faucet'].inject(0) { |total, row| total + row['count'] },
        'quartz_plumbing_rows' => quartz_bom_rows['Double Bowl Plumbing'].length,
        'quartz_plumbing_quantity' => quartz_bom_rows['Double Bowl Plumbing'].inject(0) { |total, row| total + row['count'] },
        'fitted_sink_worktop_rows' => fitted_sink_worktop_rows.length,
        'fitted_sink_worktop_quantity' => fitted_sink_worktop_rows.inject(0) { |total, row| total + row['count'] },
        'quartz_internal_rows' => quartz_internal_rows.length,
        'fridge_rows' => fridge_bom_rows.length,
        'fridge_quantity' => fridge_bom_rows.inject(0) { |total, row| total + row['count'] },
        'bottom_freezer_rows' => bottom_freezer_bom_rows.length,
        'bottom_freezer_quantity' => bottom_freezer_bom_rows.inject(0) { |total, row| total + row['count'] },
        'bottom_freezer_internal_rows' => bottom_freezer_internal_rows.length,
        'top_freezer_rows' => top_freezer_bom_rows.length,
        'top_freezer_quantity' => top_freezer_bom_rows.inject(0) { |total, row|
          total + row['count']
        },
        'integrated_fridge_grille_rows' =>
          integrated_fridge_grille_bom_rows.length,
        'integrated_fridge_grille_quantity' =>
          integrated_fridge_grille_bom_rows.inject(0) do |total, row|
            total + row['count']
          end,
        'freestanding_cooker_rows' => cooker_bom_rows.length,
        'freestanding_cooker_quantity' => cooker_bom_rows.inject(0) { |total, row|
          total + row['count']
        },
        'freestanding_washing_machine_rows' =>
          washing_machine_bom_rows.length,
        'freestanding_washing_machine_quantity' =>
          washing_machine_bom_rows.inject(0) do |total, row|
            total + row['count']
          end,
        'wall_mounted_hood_rows' => wall_mounted_hood_bom_rows.length,
        'wall_mounted_hood_quantity' =>
          wall_mounted_hood_bom_rows.inject(0) do |total, row|
            total + row['count']
          end,
        'combi_microwave_rows' => combi_microwave_bom_rows.length,
        'combi_microwave_quantity' => combi_microwave_bom_rows.inject(0) { |total, row| total + row['count'] },
        'dishwasher_rows' => dishwasher_bom_rows.length,
        'dishwasher_quantity' => dishwasher_bom_rows.inject(0) { |total, row| total + row['count'] },
        'bar_fridge_rows' => bar_fridge_bom_rows.length,
        'bar_fridge_quantity' => bar_fridge_bom_rows.inject(0) do |total, row|
          total + row['count']
        end,
        'waste_sorting_40l_rows' =>
          waste_sorting_bom_rows['40 L Pull-Out Waste Sorting System'].length,
        'waste_sorting_40l_quantity' =>
          waste_sorting_bom_rows['40 L Pull-Out Waste Sorting System']
            .inject(0) { |total, row| total + row['count'] },
        'under_sink_waste_20l_rows' =>
          waste_sorting_bom_rows['20 L Under-Sink Pull-Out Waste System'].length,
        'under_sink_waste_20l_quantity' =>
          waste_sorting_bom_rows['20 L Under-Sink Pull-Out Waste System']
            .inject(0) { |total, row| total + row['count'] },
        'pantry_pullout_rows' => pantry_pullout_bom_rows.length,
        'pantry_pullout_quantity' => pantry_pullout_bom_rows.inject(0) do |total, row|
          total + row['count']
        end,
        'integrated_hood_rows' => integrated_hood_bom_rows.length,
        'integrated_hood_quantity' => integrated_hood_bom_rows.inject(0) { |total, row| total + row['count'] },
        'gas_hob_600_rows' =>
          gas_hob_bom_rows['600 mm Three-Burner Black-Glass Gas Hob'].length,
        'gas_hob_600_quantity' =>
          gas_hob_bom_rows['600 mm Three-Burner Black-Glass Gas Hob']
            .inject(0) { |total, row| total + row['count'] },
        'gas_hob_780_rows' =>
          gas_hob_bom_rows['780 mm Three-Burner Black-Glass Gas Hob'].length,
        'gas_hob_780_quantity' =>
          gas_hob_bom_rows['780 mm Three-Burner Black-Glass Gas Hob']
            .inject(0) { |total, row| total + row['count'] },
        'end_panel_rows' => finishing_bom_rows['End Panel'].length,
        'end_panel_quantity' => finishing_bom_rows['End Panel']
          .inject(0) { |total, row| total + row['count'] },
        'cover_panel_rows' => finishing_bom_rows['Cover Panel'].length,
        'cover_panel_quantity' => finishing_bom_rows['Cover Panel']
          .inject(0) { |total, row| total + row['count'] },
        'upstand_rows' => finishing_bom_rows['Upstand'].length,
        'upstand_quantity' => finishing_bom_rows['Upstand']
          .inject(0) { |total, row| total + row['count'] },
        'fridge_internal_rows' => fridge_internal_rows.length,
        'top_freezer_internal_rows' => top_freezer_internal_rows.length,
        'refrigeration_grille_internal_rows' =>
          refrigeration_grille_internal_rows.length,
        'freestanding_cooker_internal_rows' => cooker_internal_rows.length,
        'freestanding_washing_machine_internal_rows' =>
          washing_machine_internal_rows.length,
        'wall_mounted_hood_internal_rows' =>
          wall_mounted_hood_internal_rows.length,
        'combi_microwave_internal_rows' => combi_microwave_internal_rows.length,
        'dishwasher_internal_rows' => dishwasher_internal_rows.length,
        'bar_fridge_internal_rows' => bar_fridge_internal_rows.length,
        'waste_sorting_internal_rows' => waste_sorting_internal_rows.length,
        'pantry_pullout_internal_rows' => pantry_pullout_internal_rows.length,
        'gas_hob_internal_rows' => gas_hob_internal_rows.length,
        'drawer_runner_rows' => drawer_runner_rows.length,
        'drawer_runner_quantity' => actual_runner_quantity,
        'drawer_runner_internal_rows' => drawer_runner_internal_rows.length,
        'concealed_hinge_rows' => concealed_hinge_rows.length,
        'concealed_hinge_quantity' => actual_concealed_hinge_quantity,
        'concealed_hinge_expected_quantity' =>
          expected_concealed_hinge_quantity.to_i,
        'concealed_hinge_internal_rows' =>
          concealed_hinge_internal_rows.length,
        'island_lamp_rows' => island_lamp_rows.length,
        'island_lamp_quantity' => island_lamp_quantity,
        'island_lamp_internal_rows' => island_lamp_internal_rows.length,
        'island_worktop_rows' => island_worktop_rows.length,
        'island_waterfall_rows' => island_waterfall_rows.length,
        'island_waterfall_quantity' => island_waterfall_rows.inject(0) { |total, row| total + row['count'] },
        'island_front_rows' => island_front_rows.length,
        'island_drawer_front_quantity' => island_drawer_front_rows.inject(0) { |total, row| total + row['count'] },
        'island_plinth_rows' => island_plinth_rows.length
      ).merge(g_structure['summary']).merge(drawer_runner_structure['summary']),
      'rows' => rows
    }
  end

  def inspect_g_structure(instance)
    return {
      'failures' => ['The G instance is unavailable for peninsula inspection.'],
      'summary' => { 'g_peninsula_panel_instances' => 0 }
    } if instance.nil?

    direct = instance.definition.entities.to_a
    panels = direct.select do |entity|
      entity.respond_to?(:name) && entity.name.to_s.start_with?('Peninsula ')
    end
    failures = []
    failures << 'The G layout did not expose both peninsula panel components.' if panels.length < 2
    {
      'failures' => failures,
      'summary' => { 'g_peninsula_panel_instances' => panels.length }
    }
  end

  def inspect_freeform_structure(instance)
    return {
      'failures' => ['The freeform instance is unavailable for structural inspection.'],
      'summary' => { 'freeform_module_instances' => 0 }
    } if instance.nil?

    direct = instance.definition.entities.to_a
    modules = direct.select do |entity|
      entity.respond_to?(:name) && entity.name.to_s =~ /\AF\d+ /
    end
    failures = []
    failures << 'The freeform scene did not expose both placed cabinet components.' unless modules.length == 2
    failures << 'A freeform placed cabinet was not a ComponentInstance.' unless
      modules.all? { |entity| entity.is_a?(Sketchup::ComponentInstance) }
    {
      'failures' => failures,
      'summary' => { 'freeform_module_instances' => modules.length }
    }
  end

  def failure(stage, message, backtrace = [])
    {
      'pass' => false,
      'stage' => stage,
      'failures' => [message.to_s],
      'backtrace' => backtrace
    }
  end
end

$kcs_ocl_acceptance_result = if defined?($kcs_ocl_acceptance_profile) &&
                               $kcs_ocl_acceptance_profile == 'bottom_freezer_595'
                             KCSOpenCutListAcceptance.run_bottom_freezer_595
                           else
                             KCSOpenCutListAcceptance.run
                           end
JSON.generate($kcs_ocl_acceptance_result)

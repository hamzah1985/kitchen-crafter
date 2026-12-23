# Copyright (c) 2026 Bogdan Demchenko.
# SPDX-License-Identifier: GPL-3.0-only
# Kitchen Crafter - SketchUp Extension.

require 'json'

module KitchenCrafter
  # Frozen vocabularies and pure derivations for the Auto Layout recipe v2
  # contract described in AUTOMATED_KITCHEN_LAYOUT_RESEARCH.md (map revision 5).
  #
  # This module is milestone 0 of that map: it holds no SketchUp geometry, calls
  # no SketchUp API, and makes no planning decision. It answers only "is this a
  # legal value" and "what does this value derive to". Recipe parsing, migration,
  # and validation build on top of it.
  #
  # An unknown vocabulary value is an error, never a silent fallback to a
  # default. That rule is what makes the contract a contract.
  module LayoutContract
    module_function

    SCHEMA_ID = 'kcs.auto_layout_recipe'.freeze
    RECIPE_VERSION = 2
    # The recommendation-facing default keeps the refrigerator at the
    # right-hand exterior end. An explicit `fridge_side: 'left'` remains a
    # supported user choice and is never rewritten.
    DEFAULT_FRIDGE_SIDE = 'right'.freeze
    # Main-fridge choices exposed by the Configurator. The under-counter bar
    # fridge remains a catalog/context-menu product, but is not a main-fridge
    # planning choice.
    DEFAULT_FRIDGE_MODEL = 'integrated_fridge_freezer_540'.freeze
    # Ventilation gap held on EACH side of a freestanding fridge so it never
    # sits hard against a cabinet carcass. Mirrors Builder's
    # FREESTANDING_FRIDGE_AIR_GAP.
    FRIDGE_AIR_GAP_MM = 50

    FRIDGE_MODEL_SPECS = {
      'integrated_fridge_freezer_540' => {
        'id' => 'integrated_fridge_freezer_540',
        'front' => 'fridge_freezer',
        'level' => 'tall',
        'width_mm' => 600,
        'module_width_mm' => 600,
        'module_count' => 1,
        'module_model' => 'integrated_fridge_freezer_540',
        'fixed' => false
      }.freeze,
      'integrated_fridge_freezer_1200' => {
        'id' => 'integrated_fridge_freezer_1200',
        'front' => 'fridge_freezer',
        'level' => 'tall',
        'width_mm' => 1200,
        'module_width_mm' => 600,
        'module_count' => 2,
        'module_model' => 'integrated_fridge_freezer_540',
        'fixed' => false
      }.freeze,
      # A freestanding fridge sheds heat sideways, so its PLANNING width is the
      # appliance plus FRIDGE_AIR_GAP_MM on each side. `appliance_width_mm` is
      # the geometry the builder draws, centred in that slot; width_mm /
      # module_width_mm are what the run budget must reserve.
      'freestanding_fridge_836' => {
        'id' => 'freestanding_fridge_836',
        'front' => 'freestanding_fridge_836',
        'level' => 'tall',
        'width_mm' => 836 + 2 * FRIDGE_AIR_GAP_MM,
        'module_width_mm' => 836 + 2 * FRIDGE_AIR_GAP_MM,
        'appliance_width_mm' => 836,
        'air_gap_mm' => FRIDGE_AIR_GAP_MM,
        'module_count' => 1,
        'module_model' => 'freestanding_fridge_836',
        'height_mm' => 1780,
        'depth_mm' => 702,
        'fixed' => true
      }.freeze,
      'bottom_freezer_595' => {
        'id' => 'bottom_freezer_595',
        'front' => 'freestanding_fridge_bottom_freezer_595',
        'level' => 'tall',
        'width_mm' => 595 + 2 * FRIDGE_AIR_GAP_MM,
        'module_width_mm' => 595 + 2 * FRIDGE_AIR_GAP_MM,
        'appliance_width_mm' => 595,
        'air_gap_mm' => FRIDGE_AIR_GAP_MM,
        'module_count' => 1,
        'module_model' => 'bottom_freezer_595',
        'height_mm' => 1900,
        'depth_mm' => 650,
        'fixed' => true
      }.freeze,
      'top_freezer_700' => {
        'id' => 'top_freezer_700',
        'front' => 'freestanding_fridge_top_freezer_700',
        'level' => 'tall',
        'width_mm' => 700 + 2 * FRIDGE_AIR_GAP_MM,
        'module_width_mm' => 700 + 2 * FRIDGE_AIR_GAP_MM,
        'appliance_width_mm' => 700,
        'air_gap_mm' => FRIDGE_AIR_GAP_MM,
        'module_count' => 1,
        'module_model' => 'top_freezer_700',
        'height_mm' => 1845,
        'depth_mm' => 725,
        'fixed' => true
      }.freeze
    }.freeze
    FRIDGE_MODEL_IDS = FRIDGE_MODEL_SPECS.keys.freeze

    def fixed_fridge_spec_for_front(front)
      FRIDGE_MODEL_SPECS.values.find do |product|
        product['fixed'] && product['front'] == front.to_s
      end
    end

    # --- Run and join structure (map 10.4, 5.10.2) ----------------------------

    RUN_KINDS = %w[wall peninsula island].freeze
    JOIN_TYPES = %w[inside_corner peninsula_terminal peninsula_tee].freeze
    PENINSULA_BACK_TREATMENTS = %w[cabinets panel seating_overhang].freeze
    PENINSULA_EXPOSED_ENDS = %w[finished_panel wall].freeze

    # Bands a run may carry module lists for. A `tall` module is not a third
    # band: it lives in the base band and reserves the wall band across its
    # width (map 10.6.2).
    RUN_LEVELS = %w[base wall].freeze

    # What a module *is*, which is not the same question as which band holds it.
    MODULE_LEVELS = %w[base wall tall].freeze
    SIDE_PANEL_MODES = %w[none end cover].freeze

    BAND_FOR_MODULE_LEVEL = {
      'base' => 'base',
      'tall' => 'base',
      'wall' => 'wall'
    }.freeze

    # --- Module kinds (map 10.7.2) -------------------------------------------

    WORK_CENTER_KINDS = %w[
      refrigeration sink hob oven microwave dishwasher laundry waste
    ].freeze
    STORAGE_KINDS     = %w[storage pantry open_shelf wine].freeze
    STRUCTURAL_KINDS  = %w[corner blind_corner filler panel plinth].freeze
    EXTRACTION_KINDS  = %w[hood].freeze
    SURFACE_KINDS     = %w[worktop].freeze

    KINDS = (WORK_CENTER_KINDS + STORAGE_KINDS + STRUCTURAL_KINDS +
             EXTRACTION_KINDS + SURFACE_KINDS).freeze

    # Module levels each kind may occupy. An empty list means the kind is owned
    # by the managed layout root and never appears in a run level - `worktop` is
    # the only such kind today.
    #
    # `hob` is base-only because a cooking surface belongs in a worktop, and
    # `hood` is wall-only because it has nothing to mount to at base level.
    LEVELS_BY_KIND = {
      'refrigeration' => %w[base tall],
      'sink' => %w[base],
      'hob' => %w[base],
      'oven' => %w[base tall],
      'microwave' => %w[base wall tall],
      'dishwasher' => %w[base],
      'laundry' => %w[base],
      'waste' => %w[base],
      'storage' => %w[base wall tall],
      'pantry' => %w[base wall tall],
      'open_shelf' => %w[base wall tall],
      'wine' => %w[base wall tall],
      'corner' => %w[base wall],
      'blind_corner' => %w[base wall],
      'filler' => %w[base wall],
      'panel' => %w[base wall],
      'plinth' => %w[base wall],
      'hood' => %w[wall],
      'worktop' => [].freeze
    }.freeze

    # --- Manufactured fronts (map 10.7.3) ------------------------------------

    # Read from the shipped catalog. Registered fixed-product fronts are allowed
    # to round-trip as run members; unregistered brand-named fronts remain
    # excluded. There is intentionally no `panel`
    # front - `:panel` in Builder is an add_shaped_part part kind, not a cabinet
    # face - so a peninsula's exposed end panel has no front yet.
    # `open` is reserved space, not a part: the run still has to account for its
    # width, but nothing is built there. It is what a cabinet the user removed
    # leaves behind - distinct from `filler`, which IS a real strip of material
    # cut to close a small residual.
    FRONTS = %w[
      door drawers glass_door open_shelf
      fridge_freezer freestanding_fridge_836 freestanding_fridge_top_freezer_700 freestanding_fridge_bottom_freezer_595
      freestanding_cooker_600
      freestanding_washing_machine_600
      oven_housing oven_micro pantry pantry_pullout
      built_in_dishwasher_598 under_counter_fridge
      pullout_waste_sorting_600 under_sink_waste_sorting_600
      blind filler open plinth_panel countertop
      display custom integrated_hood_600 wall_mounted_hood_598
      hood_wall_low hood_wall_high
    ].freeze

    # Fronts that represent a closed, manufactured base storage cabinet. This
    # deliberately excludes structural/reserved fronts (filler/open), open
    # shelving, and every appliance front even when a malformed payload labels
    # the module kind as `storage`.
    BASE_STORAGE_SEPARATOR_FRONTS =
      %w[door drawers glass_door display custom].freeze

    # Run flag written only when the user explicitly switches two cabinets
    # into a sink/cooking pair with no storage between them. The generator
    # still never produces that order; the user's explicit choice is kept and
    # reported as a strong warning instead of refusing the switch.
    SINK_COOKING_SEPARATOR_WAIVER_KEY = 'sink_cooking_separator_waived'.freeze

    # Builder's structural-front envelopes. A blind return consumes the full
    # cabinet depth, a fixed 50 mm filler space and at least a 200 mm leaf.
    BLIND_FILLER_SPACE_MM = 50.0
    BLIND_MIN_DOOR_WIDTH_MM = 200.0
    PANTRY_FRONT_MIN_WIDTH_MM = 150.0
    PANTRY_FRONT_MIN_BODY_HEIGHT_MM = 900.0
    MIN_CARCASS_INTERNAL_SPAN_MM = 20.0
    MAX_CABINET_DRAWERS = 8
    MAX_CABINET_SHELVES = 6
    MIN_DRAWER_FRONT_HEIGHT_MM = 20.0

    # --- Catalog widths (map 10.6.4, 14.1) -----------------------------------

    # Read from the shipped catalog and the current linear planner. The gap
    # between them is the constraint behind map 10.6.4: a base module 450 or 500
    # mm wide has no wall counterpart and can never be mirrored one to one.
    BASE_PLANNER_WIDTHS = [300, 400, 450, 500, 600, 800].freeze
    WALL_CATALOG_WIDTHS = [200, 300, 400, 500, 600, 800].freeze

    PREFERRED_BASE_WIDTHS_FOR_MIRRORING =
      (BASE_PLANNER_WIDTHS & WALL_CATALOG_WIDTHS).freeze

    SMALLEST_WIDTH_BY_LEVEL = {
      'base' => BASE_PLANNER_WIDTHS.min,
      'wall' => WALL_CATALOG_WIDTHS.min
    }.freeze

    # True when a base width has a wall counterpart, so `mirror_base_seams` can
    # reach one-to-one correspondence for it.
    def mirrorable_width?(width_mm)
      width = Float(width_mm)
      return false unless width.finite?

      WALL_CATALOG_WIDTHS.include?(width.round)
    rescue TypeError, ArgumentError, RangeError
      # This helper is used as a predicate while selecting an alignment
      # strategy. A malformed persisted width is not a catalog match; it must
      # not abort an otherwise valid validation report.
      warn "[Kitchen Crafter] layout_contract.rb:245: " + $!.message
      false
    end

    def smallest_width_for(level)
      SMALLEST_WIDTH_BY_LEVEL[level.to_s]
    end

    # --- Run placement handedness (map 5.1) ----------------------------------

    # `Builder` builds every cabinet with its width along local +X, its depth
    # along local +Y, and its front face at y = 0 - verified from the plinth
    # recess and worktop overhang, both of which measure forward from y = 0.
    # A cabinet therefore faces local -Y.
    #
    # Placing a run means mapping local +X onto the run direction and local -Y
    # onto the room-facing normal. That mapping is a pure rotation only when
    # `normal x direction = +Z`; the other pairing is a mirror, and section 5.1
    # forbids negative-scaling a manufactured part without exception.
    #
    # Practical consequence: the room sits 90 degrees clockwise from the run
    # direction. A run laid along +X faces the room at -Y.
    def right_handed_placement?(direction, normal)
      return false unless direction.is_a?(Array) && normal.is_a?(Array)
      return false if direction.length < 2 || normal.length < 2

      dx = Float(direction[0])
      dy = Float(direction[1])
      nx = Float(normal[0])
      ny = Float(normal[1])
      values = [dx, dy, nx, ny]
      return false unless values.all?(&:finite?)

      # A cross-product of +1 alone is not enough: a scaled pair such as
      # direction [2, 0] and normal [0, -0.5] also yields +1 but would place
      # the run with a non-unit transform. Run metadata describes orthonormal
      # axes, so reject scaled vectors before checking handedness.
      direction_length = Math.sqrt((dx * dx) + (dy * dy))
      normal_length = Math.sqrt((nx * nx) + (ny * ny))
      return false unless direction_length.finite? && normal_length.finite?
      return false unless (direction_length - 1.0).abs < 0.001 &&
                          (normal_length - 1.0).abs < 0.001

      cross = (nx * dy) - (ny * dx)
      (cross - 1.0).abs < 0.001
    rescue TypeError, ArgumentError, RangeError
      # Predicates must remain total for malformed recipe metadata. The
      # assertion wrapper still raises a useful error for callers that require
      # a valid placement.
      warn "[Kitchen Crafter] layout_contract.rb:293: " + $!.message
      false
    end

    # The room-facing normal a run direction implies, for callers that would
    # otherwise have to guess the sign.
    def normal_for_direction(direction)
      [Float(direction[1]), -Float(direction[0])]
    end

    def assert_right_handed_placement!(run_id, direction, normal)
      return true if right_handed_placement?(direction, normal)

      expected_normal = begin
        normal_for_direction(direction).inspect
      rescue StandardError
        # Keep malformed metadata from replacing the useful contract error
        # with a secondary TypeError/ArgumentError while formatting it.
        warn "[Kitchen Crafter] layout_contract.rb:311: " + $!.message
        'unavailable for malformed direction'
      end
      raise ArgumentError,
            "Run #{run_id} pairs direction #{direction.inspect} with " \
            "room_facing_normal #{normal.inspect}, which places its cabinets by " \
            'mirroring. Section 5.1 forbids negative-scaled manufactured parts; ' \
            'the right-handed normal for that direction is ' \
            "#{expected_normal}."
    end

    # --- Upper alignment (map 10.6.3) ----------------------------------------

    ALIGNMENT_POLICIES = %w[mirror_base_seams align_where_possible independent].freeze
    ALIGNMENT_ACHIEVED = %w[full partial none].freeze

    ALIGNMENT_EXCEPTION_CODES = %w[
      CORNER_FOOTPRINT_DIFFERS OPENING_ABOVE HOOD_RESERVATION
      TALL_OCCUPIES_WALL_BAND NO_CATALOG_WIDTH MIN_UPPER_WIDTH
    ].freeze

    ALIGNMENT_RESOLUTIONS = %w[
      upper_filler band_shortened span_split grouped left_open open_shelf
      custom_width
    ].freeze

    RESERVATION_CODES = %w[TALL_UNIT HOOD OPENING SERVICE].freeze

    # --- Wall mounting (map 10.6.5) ------------------------------------------

    WALL_TOP_ALIGNMENTS = %w[tall_unit_top fixed_clearance ceiling_offset].freeze

    # --- Openings (map 9.4) --------------------------------------------------

    OPENING_KINDS = %w[window door pass_through archway].freeze
    SWING_DIRECTIONS = %w[into_room out_of_room sliding folding].freeze
    HINGE_SIDES = %w[start end].freeze

    OBSTACLE_CLASSES = %w[
      hard_blocker base_blocker upper_blocker service_anchor
      traffic_portal view_anchor soft_exclusion
    ].freeze

    # --- Provenance and reporting --------------------------------------------

    AUDIT_SOURCES = %w[
      manual picked_edge derived_from_picks selected_face inferred
      manufacturer unknown
    ].freeze

    AUDIT_STATUSES = %w[user_confirmed inferred assumed].freeze

    MODEL_PROVENANCE = %w[
      generic user_measured manufacturer published_reference
    ].freeze

    SEVERITIES = %w[error strong_warning advisory information].freeze

    # --- Pick tolerances (map 9.3.3) -----------------------------------------

    # Proposed defaults requiring validation against real user models, not
    # published figures. Each entry is [default, minimum, maximum].
    PICK_TOLERANCE_BOUNDS = {
      'floor_plane_offset_tolerance_mm' => [25.0, 0.0, 500.0],
      'curve_detect_deviation_mm' => [10.0, 1.0, 100.0],
      'collinear_merge_angle_deg' => [0.5, 0.0, 5.0],
      'collinear_merge_offset_mm' => [2.0, 0.0, 50.0],
      'endpoint_weld_mm' => [25.0, 0.0, 200.0],
      'endpoint_confirm_mm' => [150.0, 0.0, 1000.0],
      'corner_square_tolerance_deg' => [2.0, 0.0, 10.0],
      'non_square_corner_limit_deg' => [15.0, 0.0, 45.0],
      'parallel_tolerance_deg' => [2.0, 0.0, 10.0],
      'min_run_length_mm' => [300.0, 100.0, 1200.0]
    }.freeze

    PICK_TOLERANCE_RECORD_ID = 'pick_tolerances@kcs-1'.freeze

    # --- Preference ruleset (map 8.3) ----------------------------------------

    # Registered here so nothing later has to reshape it. Disabled by default,
    # and capped at advisory: no rule in this layer may reach error severity.
    # The separate Kitchen Crafter invariant requiring one real base storage
    # cabinet between same-run sink and cooking centres is enforced above this
    # optional preference layer; its 600 mm target remains advisory.
    PREFERENCE_RULESET_DEFAULT = {
      'id' => 'feng_shui_soft',
      'version' => 'kcs-1',
      'school' => 'unspecified',
      'enabled' => false,
      'enforcement_ceiling' => 'advisory',
      'tier1_run_graph' => {
        'avoid_wet_hot_same_run_adjacent' => true,
        'min_wet_hot_worktop_interval_mm' => 600,
        'preferred_wet_hot_angle_deg' => 90,
        'discouraged_wet_hot_angle_deg' => [0, 180],
        'avoid_cold_hot_adjacent' => true,
        'min_cold_hot_worktop_interval_mm' => 600,
        'prefer_hot_against_solid_wall' => true,
        'prefer_intervening_prep_between_wet_and_hot' => true
      },
      'tier2_room_graph' => {
        'avoid_hot_under_operable_window' => true,
        'avoid_hot_in_line_with_entry_portal' => true,
        'prefer_cook_sight_line_to_entry_portal' => true,
        'prefer_hot_diagonal_to_entry_portal' => true,
        'avoid_hot_facing_sanitary_door' => true
      },
      'tier3_declared_only' => {
        'dwelling_position' => 'unknown',
        'north_vector' => 'unknown',
        'storey_above_hot' => 'unknown',
        'ceiling_structure_above_hot' => 'unknown',
        'preferred_hot_sectors' => [],
        'avoided_hot_sectors' => [],
        'preferred_wet_sectors' => [],
        'avoided_wet_sectors' => []
      },
      'out_of_scope' => %w[mirrors plants crystals chimes colour clutter]
    }.freeze

    PREFERENCE_RULE_OUTCOMES = %w[satisfied missed not_evaluated].freeze
    PREFERENCE_MAX_SEVERITY = 'strong_warning'.freeze

    # --- Model registry (map 10.8) -------------------------------------------

    # Seeded with the fixtures the implementation already ships plus the generic
    # appliance envelopes the recipe contract references. The superseded sink ID
    # is carried as an alias, which is the pattern Builder already uses and the
    # reason `aliases` exists on every entry.
    #
    # Most seeds are `generic` provenance, so per map 9.2 they support no
    # manufacturer-clearance claim. Fixed INTEGRATED_FRIDGE_540 refrigeration and the neutral
    # dishwasher reference are backed by published technical information.
    # Other cabinet requirements come from the shipped
    # catalog and stay deliberately sparse where it has no corresponding part -
    # an absent field is honest, an invented clearance is not.
    #
    # Generic IDs describe an envelope; an explicitly fixed product may carry
    # its manufacturer and article as durable identity.
    MODEL_REGISTRY = {
      'apron_ceramic' => {
        'id' => 'apron_ceramic',
        'version' => 1,
        'role' => 'sink',
        'cabinet_requirement_mm' => {
          'min_width' => 600, 'min_depth' => 570
        }.freeze,
        'provenance' => 'generic',
        'aliases' => [].freeze
      }.freeze,
      'quartz_double_760' => {
        'id' => 'quartz_double_760',
        'version' => 1,
        'role' => 'sink',
        'cabinet_requirement_mm' => {
          'min_width' => 800, 'min_depth' => 570
        }.freeze,
        'provenance' => 'generic',
        'aliases' => %w[quartz_double_926].freeze
      }.freeze,
      'integrated_fridge_freezer_540' => {
        'id' => 'integrated_fridge_freezer_540',
        'version' => 1,
        'role' => 'refrigeration',
        'appliance_envelope_mm' => {
          'width' => 540, 'depth' => 545, 'height' => 1850
        }.freeze,
        'capacity_l' => { 'fridge' => 210, 'freezer' => 79 }.freeze,
        'cabinet_requirement_mm' => {
          'required_width' => 600, 'width_tolerance' => 4,
          'min_height' => 2080, 'min_depth' => 619,
          'frame_depth' => 600, 'min_cavity_height' => 1856,
          'support_shelf_height' => 20, 'min_side_clearance' => 2,
          'min_vented_plinth_height' => 65,
          'min_ventilated_shelf_width' => 551
        }.freeze,
        'services' => %w[electrical ventilation].freeze,
        'provenance' => 'published_reference',
        'aliases' => [].freeze
      }.freeze,
      'generic_fridge_600' => {
        'id' => 'generic_fridge_600',
        'version' => 1,
        'role' => 'refrigeration',
        # Legacy generic recipes still build the same fixed 540 mm integrated
        # product as the current catalog. Keep their host contract identical so
        # an old ID cannot bypass the physical cavity/ventilation checks.
        'appliance_envelope_mm' => {
          'width' => 540, 'depth' => 545, 'height' => 1850
        }.freeze,
        'cabinet_requirement_mm' => {
          'required_width' => 600, 'width_tolerance' => 4,
          'min_height' => 2080, 'min_depth' => 619,
          'frame_depth' => 600, 'min_cavity_height' => 1856,
          'support_shelf_height' => 20, 'min_side_clearance' => 2,
          'min_vented_plinth_height' => 65,
          'min_ventilated_shelf_width' => 551
        }.freeze,
        'services' => %w[electrical].freeze,
        'provenance' => 'generic',
        'aliases' => [].freeze
      }.freeze,
      'generic_hob_600' => {
        'id' => 'generic_hob_600',
        'version' => 1,
        'role' => 'hob',
        # Presentation induction family retained for existing recipes.
        'cabinet_requirement_mm' => {
          'min_width' => 600, 'mounting_plane_height' => 43
        }.freeze,
        'services' => %w[electrical].freeze,
        'provenance' => 'generic',
        'aliases' => [].freeze
      }.freeze,
      'generic_hob_400' => {
        'id' => 'generic_hob_400',
        'version' => 1,
        'role' => 'hob',
        # Domino cooktops are the compact accessory variant and still require
        # a full 400 mm base module for the declared installation envelope.
        'cabinet_requirement_mm' => {
          'min_width' => 400, 'mounting_plane_height' => 43
        }.freeze,
        'services' => %w[electrical].freeze,
        'provenance' => 'generic',
        'aliases' => [].freeze
      }.freeze,
      # Neutral references for fixed built-in gas hobs. Product identity stays
      # out of customer data; the footprints, cut-outs, burner layouts and
      # operating details come from published manufacturer information.
      'generic_gas_hob_600' => {
        'id' => 'generic_gas_hob_600',
        'version' => 1,
        'role' => 'hob',
        'appliance_envelope_mm' => {
          'width' => 600, 'depth' => 520, 'body_height' => 63
        }.freeze,
        'installation_cutout_mm' => {
          'width' => 555, 'depth' => 475, 'corner_radius' => 15
        }.freeze,
        'cabinet_requirement_mm' => {
          'required_width' => 600, 'min_width' => 600,
          'width_tolerance' => 0.5, 'min_depth' => 570,
          'min_clear_width' => 555, 'clear_width_tolerance' => 0.5,
          'mounting_plane_height' => 55
        }.freeze,
        'services' => %w[gas battery ventilation].freeze,
        'provenance' => 'manufacturer',
        'aliases' => [].freeze
      }.freeze,
      'generic_gas_hob_780' => {
        'id' => 'generic_gas_hob_780',
        'version' => 1,
        'role' => 'hob',
        'appliance_envelope_mm' => {
          'width' => 780, 'depth' => 460
        }.freeze,
        'installation_cutout_mm' => {
          'width' => 700, 'depth' => 400, 'corner_radius' => 20
        }.freeze,
        'cabinet_requirement_mm' => {
          'required_width' => 800, 'min_width' => 800,
          'width_tolerance' => 0.5, 'min_depth' => 570,
          'min_clear_width' => 700, 'clear_width_tolerance' => 0.5,
          'mounting_plane_height' => 100
        }.freeze,
        'services' => %w[gas battery ventilation].freeze,
        'provenance' => 'manufacturer',
        'aliases' => [].freeze
      }.freeze,
      # The hood is recessed into whatever wall cabinet hosts it rather than
      # coming as its own fixed-height unit, so height is a MINIMUM (the body
      # must clear the carcass) and no longer a required exact value. Both ids
      # stay registered so models built against the old host families still
      # resolve and rebuild.
      'generic_hood_wall_low' => {
        'id' => 'generic_hood_wall_low',
        'version' => 1,
        'role' => 'hood',
        # This is a host-family envelope, not a manufacturer clearance claim.
        'cabinet_requirement_mm' => {
          'required_width' => 600, 'min_width' => 600,
          'width_tolerance' => 0.5,
          'min_height' => 260, 'min_depth' => 389,
          'min_clear_width' => 563, 'frame_depth' => 358,
          'min_clear_depth' => 346, 'body_height_before_top_panel' => 233
        }.freeze,
        'services' => %w[electrical ventilation].freeze,
        'provenance' => 'generic',
        'aliases' => [].freeze
      }.freeze,
      'generic_hood_wall_high' => {
        'id' => 'generic_hood_wall_high',
        'version' => 1,
        'role' => 'hood',
        'cabinet_requirement_mm' => {
          'required_width' => 600, 'min_width' => 600,
          'width_tolerance' => 0.5,
          'min_height' => 260, 'min_depth' => 389,
          'min_clear_width' => 563, 'frame_depth' => 358,
          'min_clear_depth' => 346, 'body_height_before_top_panel' => 233
        }.freeze,
        'services' => %w[electrical ventilation].freeze,
        'provenance' => 'generic',
        'aliases' => [].freeze
      }.freeze,
      # Exact fixed wall appliance. The 600 mm value is only its run-planning
      # slot; the purchased stainless product remains 598 mm wide and is
      # centred in that slot by Builder.
      'generic_wall_mounted_hood_598' => {
        'id' => 'generic_wall_mounted_hood_598',
        'version' => 1,
        'role' => 'hood',
        'appliance_envelope_mm' => {
          'width' => 598, 'depth' => 471,
          'height_min_exhaust' => 630,
          'height_min_recirculation' => 715,
          'height_max' => 995
        }.freeze,
        'planning_slot_mm' => { 'width' => 600 }.freeze,
        'chimney_envelope_mm' => { 'width' => 167, 'depth' => 169 }.freeze,
        'minimum_hob_clearance_mm' => {
          'electric' => 500, 'gas' => 650
        }.freeze,
        'services' => %w[electrical ventilation].freeze,
        'provenance' => 'manufacturer',
        'aliases' => [].freeze
      }.freeze,
      'generic_oven_600' => {
        'id' => 'generic_oven_600',
        'version' => 1,
        'role' => 'oven',
        # The 595 mm fascia is a nominal-600 family. `frame_depth` and
        # `min_clear_width` are the actual Builder recess checks after the
        # configured front and side thicknesses are removed.
        'cabinet_requirement_mm' => {
          'required_width' => 600, 'min_width' => 596,
          'width_tolerance' => 4,
          'min_height' => 880, 'min_depth' => 570,
          'frame_depth' => 570, 'min_clear_width' => 557,
          'base_face_height' => 595, 'tall_cavity_height' => 599
        }.freeze,
        'services' => %w[electrical].freeze,
        'provenance' => 'generic',
        'aliases' => [].freeze
      }.freeze,
      # Fixed 595 mm built-in 44 L combi microwave. The superseded generic 44 L
      # ID is ingress-only: resolving it returns this neutral canonical model.
      'built_in_combi_microwave_595' => {
        'id' => 'built_in_combi_microwave_595',
        'version' => 1,
        'role' => 'oven',
        'appliance_envelope_mm' => {
          'width' => 595, 'height' => 455, 'depth' => 568
        }.freeze,
        'installation_opening_mm' => {
          'width_min' => 560, 'width_max' => 568,
          'height' => 450, 'depth_min' => 550,
          'linked_reference_drawing_height' => 445
        }.freeze,
        'cabinet_requirement_mm' => {
          'required_width' => 600, 'min_width' => 600,
          'width_tolerance' => 0.5,
          'min_height' => 880, 'min_depth' => 569,
          'frame_depth' => 570, 'min_clear_width' => 560,
          'base_face_height' => 455, 'tall_clear_height' => 450
        }.freeze,
        'services' => %w[electrical ventilation].freeze,
        'provenance' => 'generic',
        'aliases' => %w[generic_combi_microwave_595].freeze
      }.freeze,
      # Neutral product reference used by the fully integrated 600 mm module.
      'generic_dishwasher_598' => {
        'id' => 'generic_dishwasher_598',
        'version' => 1,
        'role' => 'dishwasher',
        'appliance_envelope_mm' => {
          'width' => 598, 'height' => 815, 'depth' => 550
        }.freeze,
        'installation_opening_mm' => {
          'width' => 600, 'height' => 820, 'depth' => 580
        }.freeze,
        'cabinet_requirement_mm' => {
          'required_width' => 600, 'min_width' => 600,
          'min_height' => 820, 'min_depth' => 599,
          'width_tolerance' => 0.5, 'frame_depth' => 580,
          'frame_depth_tolerance' => 0.5
        }.freeze,
        'services' => %w[electrical water_supply drainage].freeze,
        'provenance' => 'manufacturer',
        'aliases' => [].freeze
      }.freeze,
      # Neutral fixed-envelope references for the two waste-system hosts. The
      # organizer sizes are published product dimensions; the cabinet minima
      # are Kitchen Crafter fit constraints derived from those envelopes plus its own
      # front/back construction and rear service allowance.
      'generic_waste_sorting_40l' => {
        'id' => 'generic_waste_sorting_40l',
        'version' => 1,
        'role' => 'waste',
        'organizer_envelope_mm' => {
          'width' => 547, 'height' => 326, 'depth' => 447
        }.freeze,
        'capacity_l' => 40,
        'bin_count' => 4,
        'cabinet_requirement_mm' => {
          'required_width' => 600, 'min_width' => 600,
          'min_height' => 650, 'min_depth' => 597,
          'width_tolerance' => 0.5, 'min_clear_depth' => 484,
          'clear_depth_tolerance' => 0.5,
          'min_clear_width' => 549
        }.freeze,
        'provenance' => 'manufacturer',
        'aliases' => [].freeze
      }.freeze,
      'generic_under_sink_waste_20l' => {
        'id' => 'generic_under_sink_waste_20l',
        'version' => 1,
        'role' => 'waste',
        'organizer_envelope_mm' => {
          'width' => 265, 'height' => 326, 'depth' => 450
        }.freeze,
        'capacity_l' => 20,
        'bin_count' => 2,
        'rear_service_clearance_mm' => 100,
        'cabinet_requirement_mm' => {
          'required_width' => 600, 'min_width' => 600,
          'min_height' => 710, 'min_body_height' => 630,
          'min_depth' => 597, 'min_clear_depth' => 562,
          'clear_depth_tolerance' => 0.5,
          'width_tolerance' => 0.5
        }.freeze,
        'provenance' => 'manufacturer',
        'aliases' => [].freeze
      }.freeze
    }.freeze

    # =========================================================================
    # Predicates
    # =========================================================================

    def kind?(value)
      KINDS.include?(value.to_s)
    end

    def front?(value)
      FRONTS.include?(value.to_s)
    end

    def fridge_model?(value)
      FRIDGE_MODEL_IDS.include?(value.to_s)
    end

    def fridge_model_spec(value)
      FRIDGE_MODEL_SPECS[value.to_s]
    end

    def run_kind?(value)
      RUN_KINDS.include?(value.to_s)
    end

    def join_type?(value)
      JOIN_TYPES.include?(value.to_s)
    end

    def module_level?(value)
      MODULE_LEVELS.include?(value.to_s)
    end

    # Work-centre identity is derived from normalized module facts, never from
    # the recipe's descriptive `work_centers` metadata. A tall oven is not a
    # countertop cooking centre unless it is represented by a separate base
    # module carrying the cooktop.
    def base_sink_module?(entry)
      entry.is_a?(Hash) && value_of(entry, 'level').to_s == 'base' &&
        value_of(entry, 'kind').to_s == 'sink'
    end

    def base_cooking_module?(entry)
      return false unless entry.is_a?(Hash)
      return false unless value_of(entry, 'level').to_s == 'base'

      kind = value_of(entry, 'kind').to_s
      front = value_of(entry, 'front').to_s
      cooktop = value_of(entry, 'cooktop_model')
      %w[oven hob].include?(kind) || cooktop.is_a?(Hash) ||
        front == 'freestanding_cooker_600'
    end

    # A real base storage cabinet is the minimum physical buffer between a sink
    # and a cooking centre. Appliances, fillers, and reserved open slots do not
    # satisfy that module-count rule.
    def sink_cooking_separator_module?(entry)
      return false unless entry.is_a?(Hash)

      value_of(entry, 'level').to_s == 'base' &&
        value_of(entry, 'kind').to_s == 'storage' &&
        BASE_STORAGE_SEPARATOR_FRONTS.include?(value_of(entry, 'front').to_s) &&
        !value_of(entry, 'cooktop_model').is_a?(Hash)
    end

    # Returns every sink/cooking pair on one run whose authoritative base order
    # contains no qualifying storage cabinet strictly between the two modules.
    # Accept arrays (serialized recipes) or id-keyed hashes (LayoutRecipe's
    # normalized working indexes). Runs the user explicitly waived are skipped
    # unless include_waived is true; their violations then carry 'waived'.
    def same_run_sink_cooking_separator_violations(runs, modules, include_waived = false)
      module_list = modules.is_a?(Hash) ? modules.values : Array(modules)
      module_index = {}
      module_list.each do |entry|
        next unless entry.is_a?(Hash)

        module_index[value_of(entry, 'id').to_s] = entry
      end

      run_list = runs.is_a?(Hash) ? runs.values : Array(runs)
      violations = []
      run_list.each do |run|
        next unless run.is_a?(Hash)

        waived = sink_cooking_separator_waived?(run)
        next if waived && !include_waived

        levels = value_of(run, 'levels')
        base = value_of(levels, 'base')
        ids = Array(value_of(base, 'module_ids_start_to_end'))
        ordered = []
        separator_prefix = [0]
        ids.each_with_index do |module_id, index|
          entry = module_index[module_id.to_s]
          ordered << [index, entry] unless entry.nil?
          count = separator_prefix.last
          count += 1 if sink_cooking_separator_module?(entry)
          separator_prefix << count
        end

        sinks = ordered.select { |record| base_sink_module?(record[1]) }
        cooking = ordered.select { |record| base_cooking_module?(record[1]) }
        sinks.each do |sink_record|
          cooking.each do |cooking_record|
            left = [sink_record[0], cooking_record[0]].min
            right = [sink_record[0], cooking_record[0]].max
            separated = right > left + 1 &&
                        separator_prefix[right] > separator_prefix[left + 1]
            next if separated

            violation = {
              'run_id' => value_of(run, 'id').to_s,
              'sink_module_id' => value_of(sink_record[1], 'id').to_s,
              'cooking_module_id' => value_of(cooking_record[1], 'id').to_s
            }
            violation['waived'] = true if waived
            violations << violation
          end
        end
      end

      violations
    end

    def sink_cooking_separator_waived?(run)
      run.is_a?(Hash) &&
        value_of(run, SINK_COOKING_SEPARATOR_WAIVER_KEY) == true
    end

    def run_level?(value)
      RUN_LEVELS.include?(value.to_s)
    end

    def alignment_policy?(value)
      ALIGNMENT_POLICIES.include?(value.to_s)
    end

    def opening_kind?(value)
      OPENING_KINDS.include?(value.to_s)
    end

    def severity?(value)
      SEVERITIES.include?(value.to_s)
    end

    # Which run level band holds a module of this level. A `tall` module is
    # listed in the base band and reserves the wall band; it is not a band of
    # its own.
    def band_for_module_level(level)
      BAND_FOR_MODULE_LEVEL[level.to_s]
    end

    # A kind with no permitted module level is owned by the managed layout root
    # rather than by a run.
    def root_owned_kind?(kind)
      levels = LEVELS_BY_KIND[kind.to_s]
      !levels.nil? && levels.empty?
    end

    def kind_permits_level?(kind, level)
      levels = LEVELS_BY_KIND[kind.to_s]
      return false if levels.nil?

      levels.include?(level.to_s)
    end

    # A `tall` module consumes the base band and reserves the wall band, so it
    # must declare both.
    def tall_occupies_levels
      %w[base wall].freeze
    end

    # =========================================================================
    # Assertions - raise ArgumentError naming the offending value
    # =========================================================================

    def assert_kind!(value, label = 'kind')
      return value.to_s if kind?(value)

      raise ArgumentError, "Unknown module #{label} #{value.inspect}."
    end

    def assert_front!(value, label = 'front')
      return value.to_s if front?(value)

      raise ArgumentError, "Unknown #{label} #{value.inspect}."
    end

    def assert_module_level!(kind, level)
      level_s = level.to_s
      raise ArgumentError, "Unknown module level #{level.inspect}." unless module_level?(level_s)

      kind_s = assert_kind!(kind)
      if root_owned_kind?(kind_s)
        raise ArgumentError,
              "Kind #{kind_s} is owned by the layout root and cannot occupy a run level."
      end
      unless kind_permits_level?(kind_s, level_s)
        raise ArgumentError,
              "Kind #{kind_s} cannot occupy level #{level_s}; permitted: " \
              "#{LEVELS_BY_KIND[kind_s].join(', ')}."
      end

      level_s
    end

    # Some fronts are not merely decorative door layouts: they select a
    # structural Builder family. Keep their semantic kind/level coupled so a
    # recipe cannot be planned as ordinary storage and then build completely
    # different geometry.
    def assert_front_compatibility!(front, kind, level, label = 'Module')
      front_s = assert_front!(front)
      kind_s = assert_kind!(kind)
      level_s = level.to_s

      if front_s == 'blind' && kind_s != 'blind_corner'
        raise ArgumentError,
              "#{label} uses the blind front but is kind #{kind_s}; " \
              'blind geometry must use kind blind_corner.'
      end
      if kind_s == 'blind_corner' && front_s != 'blind'
        raise ArgumentError,
              "#{label} is kind blind_corner but uses front #{front_s}; " \
              'a blind corner must use the blind front.'
      end
      if front_s == 'pantry' &&
         (level_s != 'tall' || !%w[storage pantry].include?(kind_s))
        raise ArgumentError,
              "#{label} may use the pantry front only as tall storage."
      end
      if kind_s == 'filler' && !%w[filler open].include?(front_s)
        raise ArgumentError,
              "#{label} is kind filler but uses front #{front_s}; " \
              'a filler slot must be a manufactured filler or reserved open space.'
      end
      if %w[filler open].include?(front_s) && kind_s != 'filler'
        raise ArgumentError,
              "#{label} uses structural front #{front_s} but is kind #{kind_s}; " \
              'filler and open slots must use kind filler.'
      end
      if kind_s == 'plinth' && front_s != 'plinth_panel'
        raise ArgumentError,
              "#{label} is kind plinth but uses front #{front_s}; " \
              'a plinth run member must use the plinth_panel front.'
      end
      if front_s == 'plinth_panel' && kind_s != 'plinth'
        raise ArgumentError,
              "#{label} uses a plinth_panel front but is kind #{kind_s}; " \
              'a plinth panel must use kind plinth.'
      end
      if kind_s == 'open_shelf' && front_s != 'open_shelf'
        raise ArgumentError,
              "#{label} is kind open_shelf but uses front #{front_s}."
      end
      if front_s == 'open_shelf' && !%w[storage open_shelf].include?(kind_s)
        raise ArgumentError,
              "#{label} uses an open_shelf front with incompatible kind #{kind_s}."
      end

      true
    end

    # =========================================================================
    # Openings: which band does this opening block (map 9.4.2)
    # =========================================================================

    # Returns 'hard_blocker', 'base_blocker', 'upper_blocker', or nil when the
    # opening reserves nothing.
    #
    # This is the rule that lets a base run continue under a window while the
    # wall band splits around it. Without sill and head heights a window is
    # indistinguishable from a door, which is why both are required.
    def opening_obstacle_class(sill_mm, head_mm, worktop_top_mm,
                               wall_band_bottom_mm, wall_band_top_mm)
      begin
        sill = Float(sill_mm)
        head = Float(head_mm)
        worktop_top = Float(worktop_top_mm)
        band_bottom = Float(wall_band_bottom_mm)
        band_top = Float(wall_band_top_mm)
      rescue TypeError, ArgumentError, RangeError
        raise ArgumentError, 'Opening heights and band limits must be numeric.'
      end
      unless [sill, head, worktop_top, band_bottom, band_top].all?(&:finite?)
        raise ArgumentError, 'Opening heights and band limits must be finite.'
      end
      if sill < 0.0 || head < 0.0
        raise ArgumentError, 'Opening sill and head heights must be non-negative.'
      end
      raise ArgumentError, 'Opening head must be above its sill.' unless head > sill

      blocks_base = sill < worktop_top
      blocks_wall = head > band_bottom && sill < band_top

      return 'hard_blocker' if blocks_base && blocks_wall
      return 'base_blocker' if blocks_base
      return 'upper_blocker' if blocks_wall

      nil
    end

    # An opening with an unknown sill or head is conservatively a hard blocker.
    # Guessing that an opening does not block produces a plan that collides with
    # the building; guessing that it does merely wastes space, and only one of
    # those is discoverable on site.
    def opening_obstacle_class_with_unknowns(sill_mm, head_mm, worktop_top_mm,
                                             wall_band_bottom_mm, wall_band_top_mm)
      return 'hard_blocker' if sill_mm.nil? || head_mm.nil?

      opening_obstacle_class(sill_mm, head_mm, worktop_top_mm,
                             wall_band_bottom_mm, wall_band_top_mm)
    end

    # Only an into_room swing sweeps floor area. Sliding and folding leaves
    # reserve nothing and must not be treated as if they did.
    def swing_sweeps_floor?(swing_direction)
      swing_direction.to_s == 'into_room'
    end

    # =========================================================================
    # Wall mounting height (map 10.6.5)
    # =========================================================================

    # `dims` is a resolved_dimensions hash. Returns the resolved underside
    # height above finished floor. The caller persists the result so that a
    # later change to a default cannot move cabinets in an existing model.
    def resolve_wall_mount_height(mode, dims)
      mode_s = mode.to_s
      raise ArgumentError, "Unknown wall_top_alignment #{mode.inspect}." unless WALL_TOP_ALIGNMENTS.include?(mode_s)

      wall_h = required_number(dims, 'wall_cabinet_height_mm')

      case mode_s
      when 'tall_unit_top'
        required_number(dims, 'tall_height_mm') - wall_h
      when 'fixed_clearance'
        worktop_top(dims) + required_number(dims, 'wall_mount_clearance_above_worktop_mm')
      else # ceiling_offset
        ceiling = value_of(dims, 'ceiling_height_mm')
        if ceiling.nil? || ceiling.to_s == 'unknown'
          raise ArgumentError,
                'ceiling_offset requires a known ceiling height; it must be refused, not guessed.'
        end
        Float(ceiling) - required_number(dims, 'ceiling_offset_mm') - wall_h
      end
    end

    def worktop_top(dims)
      required_number(dims, 'base_height_mm') + required_number(dims, 'worktop_thickness_mm')
    end

    def wall_mount_clearance(dims, mount_height_mm)
      Float(mount_height_mm) - worktop_top(dims)
    end

    # =========================================================================
    # Corner takeoffs on one run (map 5.9.2)
    # =========================================================================

    # A run may carry a join at both ends, which is what makes a U a U. Both
    # takeoffs come out of the same clear length.
    def usable_run_length(clear_length_mm, takeoff_start_mm, takeoff_end_mm)
      Float(clear_length_mm) - Float(takeoff_start_mm) - Float(takeoff_end_mm)
    end

    # Returns [severity_or_nil, code_or_nil, usable]. `smallest_width_mm` is the
    # narrowest supported cabinet for the level being checked, so base and wall
    # reach their verdicts independently.
    def double_takeoff_verdict(clear_length_mm, takeoff_start_mm, takeoff_end_mm,
                               smallest_width_mm)
      usable = usable_run_length(clear_length_mm, takeoff_start_mm, takeoff_end_mm)

      if usable < 0
        ['error', 'CORNER_TAKEOFF_COLLISION', usable]
      elsif usable < Float(smallest_width_mm)
        ['strong_warning', 'CORNER_TO_CORNER_RUN', usable]
      else
        [nil, nil, usable]
      end
    end

    # =========================================================================
    # U inner clearance and G entry gap (map 5.9.3, 5.10.4)
    # =========================================================================

    # Measured between opposing counter frontages, not between walls.
    def inner_clearance(back_run_length_mm, arm_depth_a_mm, arm_depth_c_mm)
      Float(back_run_length_mm) - Float(arm_depth_a_mm) - Float(arm_depth_c_mm)
    end

    def entry_gap(inner_clearance_mm, peninsula_length_mm)
      Float(inner_clearance_mm) - Float(peninsula_length_mm)
    end

    # A G that seals its own entrance is not a compact plan, it is an unusable
    # one, so the low end is an error rather than a warning.
    def entry_gap_severity(gap_mm, walkway_mm, work_aisle_mm)
      gap = Float(gap_mm)
      return 'error' if gap < Float(walkway_mm)
      return 'strong_warning' if gap < Float(work_aisle_mm)

      nil
    end

    # =========================================================================
    # Model registry (map 10.8)
    # =========================================================================

    # Resolves an ID or a superseded alias to its canonical entry. Returns nil
    # when unknown - callers raise, because an unknown model must not fall back
    # to a generic envelope.
    def resolve_model(id, registry = MODEL_REGISTRY)
      wanted = id.to_s
      entry = registry[wanted]
      return entry if entry

      registry.each_value do |candidate|
        aliases = candidate['aliases'] || []
        return candidate if aliases.include?(wanted)
      end
      nil
    end

    def assert_model!(id, registry = MODEL_REGISTRY)
      entry = resolve_model(id, registry)
      return entry if entry

      raise ArgumentError,
            "Unknown appliance or fixture model #{id.inspect}; it is not a registered ID or alias."
    end

    # True when the entry was superseded and reached through an alias, which the
    # report records at information severity.
    def model_alias?(id, registry = MODEL_REGISTRY)
      entry = resolve_model(id, registry)
      !entry.nil? && entry['id'] != id.to_s
    end

    # A manufacturer-clearance claim is only permitted when the number came from
    # the manufacturer. A generic envelope supports fit checking and nothing
    # more.
    def clearance_claim_allowed?(entry)
      !entry.nil? && entry['provenance'].to_s == 'manufacturer'
    end

    # =========================================================================
    # Pick tolerances (map 9.3.3)
    # =========================================================================

    def default_pick_tolerances
      result = {}
      PICK_TOLERANCE_BOUNDS.each_pair { |key, bounds| result[key] = bounds[0] }
      result['record_id'] = PICK_TOLERANCE_RECORD_ID
      result
    end

    def normalize_pick_tolerances(raw)
      source = raw.nil? ? {} : raw
      raise ArgumentError, 'Pick tolerances must be a JSON object.' unless source.is_a?(Hash)

      result = {}
      PICK_TOLERANCE_BOUNDS.each_pair do |key, bounds|
        default, minimum, maximum = bounds
        given = value_of(source, key)
        begin
          value = given.nil? ? default : Float(given)
        rescue TypeError, ArgumentError, RangeError
          raise ArgumentError, "#{key} must be numeric."
        end
        unless value.finite? && value >= minimum && value <= maximum
          raise ArgumentError,
                "#{key} must be between #{minimum} and #{maximum}; got #{value}."
        end
        result[key] = value
      end

      if result['endpoint_confirm_mm'] < result['endpoint_weld_mm']
        raise ArgumentError,
              'endpoint_confirm_mm must be at least endpoint_weld_mm; ' \
              'the confirm band sits above the weld band.'
      end
      if result['non_square_corner_limit_deg'] < result['corner_square_tolerance_deg']
        raise ArgumentError,
              'non_square_corner_limit_deg must be at least corner_square_tolerance_deg.'
      end

      record = value_of(source, 'record_id')
      unless record.nil? || record.to_s == PICK_TOLERANCE_RECORD_ID
        raise ArgumentError,
              "record_id must be #{PICK_TOLERANCE_RECORD_ID.inspect}."
      end
      result['record_id'] = PICK_TOLERANCE_RECORD_ID
      result
    end

    # =========================================================================
    # Preference ruleset (map 8.5)
    # =========================================================================

    def default_preference_ruleset
      deep_copy(PREFERENCE_RULESET_DEFAULT)
    end

    # No rule in the preference layer may reach error severity.
    def clamp_preference_severity(severity)
      value = severity.to_s
      raise ArgumentError, "Unknown severity #{severity.inspect}." unless severity?(value)
      return PREFERENCE_MAX_SEVERITY if value == 'error'

      value
    end

    # =========================================================================
    # Helpers
    # =========================================================================

    def value_of(hash, key)
      return nil unless hash.is_a?(Hash)
      return hash[key] if hash.key?(key)

      symbol = key.to_sym
      hash.key?(symbol) ? hash[symbol] : nil
    end

    def required_number(hash, key)
      raw = value_of(hash, key)
      raise ArgumentError, "Missing required dimension #{key}." if raw.nil?

      begin
        number = Float(raw)
      rescue TypeError, ArgumentError, RangeError => e
        raise ArgumentError, "#{key} must be numeric (#{e.message})."
      end
      raise ArgumentError, "#{key} must be finite." unless number.finite?

      number
    end

    def deep_copy(value)
      case value
      when Hash
        copy = {}
        value.each_pair { |key, item| copy[key] = deep_copy(item) }
        copy
      when Array
        value.map { |item| deep_copy(item) }
      else
        value
      end
    end
  end
end

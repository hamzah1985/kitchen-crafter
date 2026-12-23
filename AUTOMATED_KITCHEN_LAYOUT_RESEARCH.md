# Kitchen layout recipe example

## 10.3 Example from the layout research map

```json
{
  "schema_id": "kcs.auto_layout_recipe",
  "recipe_version": 2,
  "category": "Auto Kitchen Layout",
  "name": "L Kitchen 3080 x 2680",
  "provenance": {
    "planner_version": 1,
    "request_seed": 42,
    "migrated_from": null
  },
  "room_connection": "open",
  "display_label": "l",
  "coordinate_frame": {
    "units": "mm",
    "origin": "layout_root_local",
    "floor_plane": "XY",
    "up_axis": [0, 0, 1],
    "transforms_resolved": true
  },
  "orientation": {
    "requested_rotation_deg": 0,
    "requested_mirror": false,
    "builder_must_reapply": false
  },
  "rulesets": {
    "planning": {
      "id": "nkba_public",
      "version": "kcs-1",
      "source_edition": "public-pdf",
      "market": "US"
    },
    "accessibility": {
      "id": "standard",
      "version": "kcs-1",
      "source_edition": "none"
    },
    "manufacturer_profiles": []
  },
  "room_input": {
    "mode": "manual_runs",
    "boundary": null,
    "obstacles": [],
    "traffic_routes": []
  },
  "input_audit": [
    {
      "path": "runs/A/clear_length_mm",
      "value": 3080,
      "source": "manual",
      "status": "user_confirmed"
    },
    {
      "path": "runs/B/clear_length_mm",
      "value": 2680,
      "source": "manual",
      "status": "user_confirmed"
    }
  ],
  "build_settings": {
    "builder_contract_version": 1,
    "style_id": "scandi",
    "construction_profile": {"id": "kcs_default", "version": 1},
    "resolved_dimensions": {
      "base_height_mm": 880,
      "tall_height_mm": 2080,
      "cabinet_depth_mm": 619,
      "plinth_height_mm": 80,
      "carcass_thickness_mm": 18,
      "front_thickness_mm": 18,
      "worktop_thickness_mm": 38,
      "wall_cabinet_depth_mm": 389,
      "wall_cabinet_height_mm": 600,
      "wall_top_alignment": "tall_unit_top",
      "wall_mount_height_mm": 1480,
      "min_wall_mount_clearance_above_worktop_mm": 500
    },
    "finish_assignments": {
      "carcass": {"material_id": "kcs_default_carcass", "catalog_version": 1},
      "front": {"material_id": "kcs_default_front", "catalog_version": 1},
      "edge": {"material_id": "kcs_default_edge", "catalog_version": 1}
    },
    "hardware_profile": {"id": "kcs_default", "version": 1}
  },
  "runs": [
    {
      "id": "A",
      "kind": "wall",
      "origin_mm": [0, 0],
      "direction": [1, 0],
      "room_facing_normal": [0, -1],
      "clear_length_mm": 3080,
      "levels": {
        "base": {
          "cabinet_depth_mm": 619,
          "module_ids_start_to_end": ["A4", "A3", "A2", "A1"]
        },
        "wall": {
          "cabinet_depth_mm": 389,
          "mount_height_mm": 1480,
          "reservations": [
            {"code": "TALL_UNIT", "interval_mm": [2480, 3080], "over_module_id": "A1"}
          ],
          "spans_mm": [[680, 2480]],
          "module_ids_start_to_end": ["A8", "A5", "A6", "A7"],
          "alignment": {
            "policy": "mirror_base_seams",
            "achieved": "full",
            "exceptions": [
              {"code": "CORNER_FOOTPRINT_DIFFERS", "interval_mm": [680, 880], "resolution": "upper_filler"},
              {"code": "TALL_OCCUPIES_WALL_BAND", "interval_mm": [2480, 3080], "resolution": "band_shortened"}
            ]
          }
        }
      }
    },
    {
      "id": "B",
      "kind": "wall",
      "origin_mm": [0, 0],
      "direction": [0, 1],
      "room_facing_normal": [1, 0],
      "clear_length_mm": 2680,
      "levels": {
        "base": {
          "cabinet_depth_mm": 619,
          "module_ids_start_to_end": ["B3", "B2", "B1"]
        },
        "wall": {
          "cabinet_depth_mm": 389,
          "mount_height_mm": 1480,
          "reservations": [
            {"code": "HOOD", "interval_mm": [1480, 2080], "over_module_id": "B2"}
          ],
          "spans_mm": [[680, 1480], [2080, 2680]],
          "module_ids_start_to_end": ["B6", "B4", "B5"],
          "alignment": {
            "policy": "mirror_base_seams",
            "achieved": "full",
            "exceptions": [
              {"code": "CORNER_FOOTPRINT_DIFFERS", "interval_mm": [680, 880], "resolution": "upper_filler"},
              {"code": "HOOD_RESERVATION", "interval_mm": [1480, 2080], "resolution": "span_split"}
            ]
          }
        }
      }
    }
  ],
  "joins": [
    {
      "id": "C1",
      "type": "inside_corner",
      "run_ids": ["A", "B"],
      "run_ends": {"A": "start", "B": "start"},
      "handedness": "right",
      "measured_angle_deg": 90.0,
      "levels": {
        "base": {
          "solution": "functional_l_corner",
          "takeoff_mm": {"A": 880, "B": 880},
          "worktop_strategy": "two_slabs_seamed"
        },
        "wall": {
          "solution": "functional_l_corner",
          "takeoff_mm": {"A": 680, "B": 680}
        }
      }
    }
  ],
  "modules": [
    {"id": "A1", "run_id": "A", "level": "tall", "occupies_levels": ["base", "wall"], "kind": "refrigeration", "width_mm": 600, "height_mm": 2080, "depth_mm": 619, "front": "fridge_freezer", "drawers": 0, "shelves": 0, "handedness": "right", "appliance_model": {"id": "generic_fridge_600", "version": 1}},
    {"id": "A2", "run_id": "A", "level": "base", "kind": "storage", "width_mm": 600, "height_mm": 880, "depth_mm": 619, "front": "drawers", "drawers": 3, "shelves": 1},
    {"id": "A3", "run_id": "A", "level": "base", "kind": "sink", "width_mm": 600, "height_mm": 880, "depth_mm": 619, "front": "door", "drawers": 0, "shelves": 1, "fixture_model": {"id": "apron_ceramic", "version": 1}},
    {"id": "A4", "run_id": "A", "level": "base", "kind": "storage", "width_mm": 400, "height_mm": 880, "depth_mm": 619, "front": "drawers", "drawers": 3, "shelves": 1},
    {"id": "A5", "run_id": "A", "level": "wall", "kind": "storage", "width_mm": 400, "height_mm": 600, "depth_mm": 389, "front": "door", "drawers": 0, "shelves": 2, "handedness": "left", "mirrors_base_module_id": "A4"},
    {"id": "A6", "run_id": "A", "level": "wall", "kind": "storage", "width_mm": 600, "height_mm": 600, "depth_mm": 389, "front": "door", "drawers": 0, "shelves": 2, "mirrors_base_module_id": "A3"},
    {"id": "A7", "run_id": "A", "level": "wall", "kind": "storage", "width_mm": 600, "height_mm": 600, "depth_mm": 389, "front": "glass_door", "drawers": 0, "shelves": 2, "mirrors_base_module_id": "A2"},
    {"id": "A8", "run_id": "A", "level": "wall", "kind": "filler", "width_mm": 200, "height_mm": 600, "depth_mm": 389, "front": "filler", "drawers": 0, "shelves": 0, "mirrors_base_module_id": null},
    {"id": "B1", "run_id": "B", "level": "base", "kind": "storage", "width_mm": 600, "height_mm": 880, "depth_mm": 619, "front": "door", "drawers": 0, "shelves": 1, "handedness": "left"},
    {"id": "B2", "run_id": "B", "level": "base", "kind": "hob", "width_mm": 600, "height_mm": 880, "depth_mm": 619, "front": "door", "drawers": 0, "shelves": 1, "appliance_model": {"id": "generic_hob_600", "version": 1}},
    {"id": "B3", "run_id": "B", "level": "base", "kind": "storage", "width_mm": 600, "height_mm": 880, "depth_mm": 619, "front": "drawers", "drawers": 3, "shelves": 1},
    {"id": "B4", "run_id": "B", "level": "wall", "kind": "storage", "width_mm": 600, "height_mm": 600, "depth_mm": 389, "front": "door", "drawers": 0, "shelves": 2, "mirrors_base_module_id": "B3"},
    {"id": "B5", "run_id": "B", "level": "wall", "kind": "storage", "width_mm": 600, "height_mm": 600, "depth_mm": 389, "front": "door", "drawers": 0, "shelves": 2, "handedness": "left", "mirrors_base_module_id": "B1"},
    {"id": "B6", "run_id": "B", "level": "wall", "kind": "filler", "width_mm": 200, "height_mm": 600, "depth_mm": 389, "front": "filler", "drawers": 0, "shelves": 0, "mirrors_base_module_id": null}
  ],
  "work_centers": {
    "refrigeration": {"module_id": "A1"},
    "cleanup": {"module_id": "A3", "dishwasher_module_id": null},
    "cooking": {"module_id": "B2"}
  },
  "surfaces": {
    "worktop": {
      "owner": "layout_root",
      "strategy": "two_slabs_seamed",
      "thickness_mm": 38,
      "depth_mm": 635,
      "material": {"material_id": "kcs_default_worktop", "catalog_version": 1},
      "seams": [{"join_id": "C1", "type": "butt"}],
      "cutouts": [
        {"id": "sink_cutout", "module_id": "A3", "model_id": "apron_ceramic", "model_version": 1, "size_mm": [500, 400], "offset_from_module_start_mm": 50},
        {"id": "hob_cutout", "module_id": "B2", "model_id": "generic_hob_600", "model_version": 1, "size_mm": [560, 490], "offset_from_module_start_mm": 20}
      ]
    },
    "plinth": {
      "owner": "layout_root",
      "strategy": "topology_continuous",
      "height_mm": 80,
      "setback_mm": 50,
      "material": {"material_id": "kcs_default_plinth", "catalog_version": 1}
    }
  },
  "assumptions": [
    {"code": "ROOM_BOUNDARY_UNKNOWN", "source": "manual_runs"}
  ]
}
```

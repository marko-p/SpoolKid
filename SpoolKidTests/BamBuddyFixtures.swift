//
//  BamBuddyFixtures.swift
//  SpoolKidTests
//
//  Purpose: Replies from a BamBuddy server, recorded from a live BamBuddy 1.3.2
//  with a fake Bambu printer and a test Spoolman,
//  trimmed to the fields the models read. Two are hand-made: `statusOdd`
//  covers shapes the rig does not produce (null humidity, an empty
//  and a null type, an AMS HT unit, no temperatures), and `assignmentOne` shows a slot
//  assignment, which the rig has none of.
//

import Foundation

nonisolated enum BamBuddyFixtures {
    /// Recorded GET /api/v1/printers/ (trimmed to the FakeX1C entry).
    static let printers = #"""
        [
         {
          "id": 2,
          "name": "FakeX1C",
          "serial_number": "00M00A391800001",
          "model": "X1C",
          "is_active": true
         }
        ]
        """#
    /// Recorded GET /api/v1/printers/2/status with the fake idle and an empty external holder.
    static let statusIdle = #"""
        {
         "connected": true,
         "state": "IDLE",
         "progress": 0.0,
         "remaining_time": 0,
         "layer_num": 0,
         "total_layers": 200,
         "subtask_name": "",
         "firmware_version": "01.08.05.00",
         "temperatures": {
          "bed": 25.0,
          "bed_target": 0.0,
          "nozzle": 26.0,
          "nozzle_target": 0.0,
          "chamber": 31.0
         },
         "ams": [
          {
           "id": 0,
           "humidity": null,
           "temp": 24.5,
           "is_ams_ht": false,
           "tray": [
            {
             "id": 0,
             "tray_color": "F95959FF",
             "tray_type": "PLA",
             "tray_sub_brands": "PLA Basic",
             "tray_info_idx": "GFL99",
             "exists": true
            },
            {
             "id": 1,
             "tray_color": "2850E0FF",
             "tray_type": "PETG",
             "tray_sub_brands": "PETG HF",
             "tray_info_idx": "GFG99",
             "exists": true
            },
            {
             "id": 2,
             "tray_color": "",
             "tray_type": "",
             "tray_sub_brands": "",
             "tray_info_idx": "",
             "exists": false
            },
            {
             "id": 3,
             "tray_color": "",
             "tray_type": "",
             "tray_sub_brands": "",
             "tray_info_idx": "",
             "exists": false
            }
           ]
          }
         ],
         "vt_tray": [
          {
           "id": 254,
           "tray_color": "00000000",
           "tray_type": "",
           "tray_sub_brands": "",
           "tray_info_idx": "",
           "exists": null
          }
         ],
         "id": 2,
         "name": "FakeX1C"
        }
        """#
    /// Recorded GET /api/v1/printers/2/status with the fake printing `Fake Benchy`.
    static let statusPrinting = #"""
        {
         "connected": true,
         "state": "RUNNING",
         "progress": 1.0,
         "remaining_time": 198,
         "layer_num": 2,
         "total_layers": 200,
         "subtask_name": "Fake Benchy",
         "firmware_version": "01.08.05.00",
         "temperatures": {
          "bed": 55.0,
          "bed_target": 55.0,
          "nozzle": 220.0,
          "nozzle_target": 220.0,
          "chamber": 31.0
         },
         "ams": [
          {
           "id": 0,
           "humidity": null,
           "temp": 24.5,
           "is_ams_ht": false,
           "tray": [
            {
             "id": 0,
             "tray_color": "F95959FF",
             "tray_type": "PLA",
             "tray_sub_brands": "PLA Basic",
             "tray_info_idx": "GFL99",
             "exists": true
            },
            {
             "id": 1,
             "tray_color": "2850E0FF",
             "tray_type": "PETG",
             "tray_sub_brands": "PETG HF",
             "tray_info_idx": "GFG99",
             "exists": true
            },
            {
             "id": 2,
             "tray_color": "",
             "tray_type": "",
             "tray_sub_brands": "",
             "tray_info_idx": "",
             "exists": false
            },
            {
             "id": 3,
             "tray_color": "",
             "tray_type": "",
             "tray_sub_brands": "",
             "tray_info_idx": "",
             "exists": false
            }
           ]
          }
         ],
         "vt_tray": [
          {
           "id": 254,
           "tray_color": "33CC66FF",
           "tray_type": "PLA",
           "tray_sub_brands": "",
           "tray_info_idx": "GFL99",
           "exists": null
          }
         ],
         "id": 2,
         "name": "FakeX1C"
        }
        """#
    /// Recorded GET /api/v1/spoolman/status (the URL field is left out).
    static let spoolmanStatus = #"""
        {"enabled": true, "connected": true, "native_tags": true}
        """#
    /// Recorded GET /api/v1/updates/version.
    static let version = #"""
        {"version": "1.3.2", "repo": "maziggy/bambuddy"}
        """#
    /// Recorded GET /api/v1/spoolman/inventory/slot-assignments/all on the rig, which has no assignment.
    static let assignments = #"""
        []
        """#
    /// Hand-made: the field names from the API facts; writing one would be a printer write.
    static let assignmentOne = #"""
        [{"printer_id": 2, "ams_id": 0, "tray_id": 1, "spoolman_spool_id": 48}]
        """#
    /// Recorded GET /api/v1/spoolman/inventory/spools/48 for a disposable spool, trimmed.
    static let spool = #"""
        {
         "id": 48,
         "material": "PLA",
         "rgba": "33CC66FF",
         "brand": "AzureFilm",
         "label_weight": 1000,
         "weight_used": 0.0,
         "created_at": "2026-12-11T00:30:16Z"
        }
        """#
    /// Hand-made: null humidity on a regular unit, a tray with an empty type, an AMS HT unit with one tray, no `temperatures` key, and an empty external holder.
    static let statusOdd = #"""
        {
          "connected": true,
          "state": "IDLE",
          "progress": 0.0,
          "remaining_time": 0,
          "layer_num": 0,
          "total_layers": 0,
          "subtask_name": "",
          "firmware_version": "01.08.05.00",
          "ams": [
            {
              "id": 0,
              "humidity": null,
              "temp": 24.5,
              "is_ams_ht": false,
              "tray": [
                {"id": 0, "tray_color": "F95959FF", "tray_type": "PLA", "tray_sub_brands": "PLA Basic", "exists": true},
                {"id": 1, "tray_color": "", "tray_type": "", "tray_sub_brands": "", "exists": false},
        {"id": 2, "tray_color": null, "tray_type": null, "tray_sub_brands": null, "exists": false}
              ]
            },
            {
              "id": 128,
              "humidity": 40,
              "temp": 31.0,
              "is_ams_ht": true,
              "tray": [
                {"id": 0, "tray_color": "000000FF", "tray_type": "ASA", "tray_sub_brands": "", "exists": true}
              ]
            }
          ],
          "vt_tray": []
        }
        """#
    /// Hand-made: an AMS 2 Pro (unit 0, plain AMS, humidity 23) with two filled trays and an AMS HT (unit 128, humidity 33) with one filled tray,
    /// an external spool, `tray_now` 255 (none loaded), and a printer that reports no drying support.
    static let statusAms2ProWithHT = #"""
        {
          "connected": true,
          "state": "IDLE",
          "progress": 0.0,
          "remaining_time": 0,
          "layer_num": 0,
          "total_layers": 0,
          "subtask_name": "",
          "firmware_version": "01.08.05.00",
          "tray_now": 255,
          "supports_drying": false,
          "supports_drying_while_printing": false,
          "ams": [
            {
              "id": 0,
              "humidity": 23,
              "temp": 24.5,
              "is_ams_ht": false,
              "ams_type": 1,
              "dry_status": 0,
              "dry_time": 0,
              "dry_target_temp": 0,
              "tray": [
                {"id": 0, "tray_color": "F95959FF", "tray_type": "PLA", "tray_sub_brands": "PLA Basic", "exists": true},
                {"id": 1, "tray_color": "2850E0FF", "tray_type": "PETG", "tray_sub_brands": "PETG HF", "exists": true},
                {"id": 2, "tray_color": "", "tray_type": "", "tray_sub_brands": "", "exists": false},
                {"id": 3, "tray_color": "", "tray_type": "", "tray_sub_brands": "", "exists": false}
              ]
            },
            {
              "id": 128,
              "humidity": 33,
              "temp": 30.0,
              "is_ams_ht": true,
              "ams_type": 4,
              "dry_status": 0,
              "dry_time": 0,
              "dry_target_temp": 0,
              "tray": [
                {"id": 0, "tray_color": "000000FF", "tray_type": "ASA", "tray_sub_brands": "", "exists": true}
              ]
            }
          ],
          "vt_tray": [
            {"id": 254, "tray_color": "33CC66FF", "tray_type": "PLA", "tray_sub_brands": "", "exists": true}
          ]
        }
        """#
}

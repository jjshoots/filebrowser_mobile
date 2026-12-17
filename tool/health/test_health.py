import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from wsgiref.util import setup_testing_defaults

import collect
import monitor


class CollectorTests(unittest.TestCase):
    def test_host_uses_labeled_system_and_cpu_temperatures(self):
        with tempfile.TemporaryDirectory() as directory, \
                patch.object(collect, "SYS_CLASS", Path(directory)), \
                patch.object(collect.time, "sleep"):
            def sensor(number, label, value):
                prefix = Path(directory) / "hwmon/hwmon0" / f"temp{number}"
                prefix.parent.mkdir(parents=True, exist_ok=True)
                Path(f"{prefix}_label").write_text(label)
                Path(f"{prefix}_input").write_text(str(value))

            sensor(1, "SYSTIN", 32600)
            sensor(2, "Package id 0", 46000)
            sensor(3, "Package id 1", 49000)
            sensor(4, "Core 0", 56000)
            sensor(5, "Composite", 70000)
            sensor(6, "System", "broken")
            sensor(7, "Motherboard", 200000)
            sensor(8, "System", 90000)
            (Path(directory) / "hwmon/hwmon0/temp8_fault").write_text("1")
            sensor(9, "Board", 75000)
            sensor(10, "System 2", 60000)
            (Path(directory) / "hwmon/hwmon0/temp10_enable").write_text("0")
            host = collect.host()
            self.assertEqual(host.get("systemTemperatureC"), 33)
            self.assertEqual(host.get("cpuTemperatureC"), 49)

    def test_thermal_zones_and_missing_host_sensors(self):
        with tempfile.TemporaryDirectory() as directory, \
                patch.object(collect, "SYS_CLASS", Path(directory)), \
                patch.object(collect.time, "sleep"):
            zone = Path(directory) / "thermal/thermal_zone0"
            zone.mkdir(parents=True)
            (zone / "type").write_text("cpu-thermal\n")
            (zone / "temp").write_text("40900\n")
            host = collect.host()
            self.assertIsNone(host.get("systemTemperatureC"))
            self.assertEqual(host.get("cpuTemperatureC"), 41)
            (zone / "type").write_text("gpu-thermal")
            self.assertIsNone(collect.host().get("cpuTemperatureC"))
            (zone / "type").write_text("board-thermal")
            (zone / "temp").write_text("0")
            self.assertEqual(collect.host().get("systemTemperatureC"), 0)
            (zone / "temp").unlink()
            self.assertIsNone(collect.host().get("systemTemperatureC"))

    def test_pool_metrics_refresh_even_with_cached_smart_readings(self):
        pool = {
            "state": "ONLINE", "error_count": 0, "pool_guid": "private-guid",
            "vdevs": {"archive": {
                "vdev_type": "root", "total_space": 8000, "alloc_space": 5000,
                "read_errors": 0, "write_errors": 0, "checksum_errors": 0,
                "vdevs": {"mirror-0": {"vdev_type": "mirror", "vdevs": {
                    "private-id": {"name": "private-id", "path": "/dev/sda1",
                                   "state": "ONLINE", "checksum_errors": 3},
                    "other": {"name": "private-id", "path": "/dev/disk/by-id/private-id",
                              "state": "FAULTED", "read_errors": 1},
                }}},
            }},
            "l2cache": {"other": {"path": "/dev/sdb2", "state": "ONLINE"}},
            "scan_stats": {"function": "SCRUB", "state": "FINISHED", "end_time": 1000,
                           "processed": 4096, "errors": 0},
        }
        props = {"free": {"value": 3000}, "fragmentation": {"value": 17}}
        with patch.object(collect, "read_json", side_effect=[
            {"pools": {"archive": pool}}, {"pools": {"archive": {"properties": props}}}
        ]) as read, patch.object(collect, "host", return_value={}), \
                patch.object(collect, "cached_drives", return_value=[{"id": "sda"}]):
            report = collect.snapshot()
        self.assertEqual(report["drives"], [{"id": "sda"}])
        self.assertEqual([args.args[1] for args in read.call_args_list], ["status", "list"])
        self.assertNotIn("-L", read.call_args_list[0].args)
        item, = report["pools"]
        self.assertEqual(item["name"], "archive")
        self.assertEqual(item["capacityBytes"], 8000)
        self.assertEqual(item["freeBytes"], 3000)
        self.assertEqual(item["fragmentationPercent"], 17)
        self.assertEqual(item["checksumErrors"], 0)
        self.assertEqual(item["members"][0]["checksumErrors"], 3)
        self.assertEqual(item["members"][0]["role"], "mirror")
        self.assertEqual(item["members"][1]["state"], "FAULTED")
        self.assertEqual(item["members"][2]["role"], "cache")
        self.assertEqual(item["scan"]["endedAt"], 1000)
        self.assertEqual(item["scan"]["processedBytes"], 4096)
        self.assertNotIn("private", json.dumps(report))
        self.assertNotIn("/dev/", json.dumps(report))

    def test_paused_scrub_and_partial_pool_properties(self):
        status = {"pools": {"archive": {
            "state": "DEGRADED", "error_count": -1, "vdevs": [None],
            "scan_stats": {"function": "SCRUB", "state": "SCANNING",
                           "scrub_pause": 1000, "issued": 300, "to_examine": 800,
                           "skipped": 200, "end_time": 0},
        }, "bad": None}}
        with patch.object(collect, "read_json", side_effect=[status, {}]), \
                patch.object(collect, "host", return_value={}):
            pool, = collect.snapshot(include_drives=False)["pools"]
        self.assertIsNone(pool["capacityBytes"])
        self.assertIsNone(pool["dataErrors"])
        self.assertEqual(pool["scan"]["state"], "PAUSED")
        self.assertEqual(pool["scan"]["progressPercent"], 50)
        self.assertIsNone(pool["scan"]["endedAt"])

    def test_host_still_works_without_zfs(self):
        with patch.object(collect, "read_json", return_value={}), \
                patch.object(collect, "host", return_value={"cpuPercent": 0}), \
                patch.object(collect, "has_zfs", return_value=False):
            report = collect.snapshot(include_drives=False)
            self.assertNotIn("pools", report)
            self.assertEqual(report["host"]["cpuPercent"], 0)

    def test_optional_zfs_metadata_can_be_missing_or_partial(self):
        self.assertEqual(collect.zfs_roles(None), {})
        self.assertEqual(collect.zfs_roles({
            "absent": None,
            "empty": {"vdevs": [], "l2cache": None},
            "mixed": {"vdevs": {"bad": None, "valid": {"name": "/dev/sda"}}},
        }), {"sda": "ZFS data"})

    def test_snapshot_replaces_invalid_file_and_restricts_access(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "report.json"
            target.write_bytes(b"broken")
            with patch.object(collect, "host", return_value={"cpuPercent": 0}), \
                    patch.object(collect, "drives", return_value=[]):
                collect.write_snapshot(target)
            report = json.loads(target.read_bytes())
            self.assertEqual(report["host"]["cpuPercent"], 0)
            self.assertEqual(report["version"], 1)
            self.assertEqual(target.stat().st_mode & 0o777, 0o640)
            self.assertEqual(list(target.parent.iterdir()), [target])

    def test_reuse_only_recent_drive_fields_and_keep_original_time(self):
        with patch.object(collect, "read_json", side_effect=[
            {"blockdevices": [{"kname": "sda", "type": "disk", "rota": None}]},
            {"scsi_self_test_0": None, "smart_status": {"passed": True}},
        ]), patch.object(collect.time, "time", return_value=1000):
            disks = collect.drives({})
        self.assertIsNone(disks[0]["kind"])
        self.assertTrue(disks[0]["smartPassed"])
        previous = {"version": 1, "drives": disks}
        with patch.object(collect.time, "time", return_value=1100):
            self.assertEqual(collect.cached_drives(previous)[0]["sampledAt"], 1000)
            for extra in [{"serial_number": "hidden"}, {"sampledAt": None},
                          {"sampledAt": 1200}, {"sampledAt": 500}]:
                self.assertIsNone(collect.cached_drives({
                    "version": 1, "drives": [{**disks[0], **extra}],
                }))

    def test_host_counts_idle_and_iowait_once(self):
        self.assertEqual(collect.cpu_percent((100, 80), (200, 140)), 40)
        self.assertIsNone(collect.cpu_percent((10, 5), (10, 5)))

    def test_ata_history_is_separate_from_smart_result(self):
        raw = {
            "serial_number": "private",
            "smart_status": {"passed": True},
            "smartctl": {"exit_status": 64},
            "ata_smart_error_log": {"summary": {"count": 4}},
            "ata_smart_attributes": {"table": [
                {"id": 197, "raw": {"value": 0}},
                {"id": 5, "raw": {"value": 1}},
            ]},
            "ata_smart_self_test_log": {"standard": {"table": [{
                "type": {"string": "Short"},
                "status": {"string": "Read failure", "passed": False},
                "lifetime_hours": 60,
            }]}},
        }
        data = collect.smart_metrics(raw)
        self.assertIs(data["smartPassed"], True)
        self.assertEqual(data["errors"], 4)
        self.assertEqual(data["pendingSectors"], 0)
        self.assertEqual(data["reallocatedSectors"], 1)
        self.assertIsNone(data["uncorrectableSectors"])
        self.assertTrue(data["selfTestFailed"])
        self.assertEqual(data["selfTestHours"], 60)
        self.assertNotIn("private", json.dumps(data))
        self.assertFalse(collect.smart_metrics({"smartctl": {"exit_status": 8}})["smartPassed"])

    def test_sas_and_nvme_wear_and_unknown_values(self):
        sas = collect.smart_metrics({
            "endurance_used": {"current_percent": 0},
            "scsi_grown_defect_list": 1,
            "scsi_error_counter_log": {
                "read": {"total_uncorrected_errors": 3},
                "write": {"total_uncorrected_errors": 0},
            },
            "scsi_self_test_0": {
                "code": {"string": "Background short"},
                "result": {"string": "Completed", "value": 0},
                "power_on_time": {"hours": 85},
            },
        })
        self.assertEqual(sas["wearPercent"], 0)
        self.assertEqual(sas["grownDefects"], 1)
        self.assertEqual(sas["errors"], 3)
        self.assertEqual(sas["selfTestHours"], 85)
        self.assertEqual(collect.smart_metrics({
            "nvme_smart_health_information_log": {"percentage_used": 42}
        })["wearPercent"], 42)
        missing = collect.smart_metrics({"smartctl": {"exit_status": 2}})
        self.assertIsNone(missing["errors"])
        self.assertIsNone(missing["smartPassed"])

    def test_partition_roles_and_disk_failures(self):
        devices = [
            {"type": "disk", "kname": "sda", "rota": True, "children": [
                {"kname": "sda1", "mountpoints": ["/private"]}]},
            {"type": "disk", "kname": "sdb", "rota": False, "children": [
                {"kname": "sdb1", "mountpoints": ["/"]}]},
            {"type": "disk", "kname": "sdc", "rota": True, "fstype": "ext4"},
            {"type": "loop", "kname": "loop0"},
        ]
        pool = {"vdevs": {"mirror": {"vdev_type": "mirror", "vdevs": {
            "member": {"name": "/dev/sda1"}}}}, "l2cache": {"aux": {"name": "/dev/sdb"}}}
        with patch.object(collect, "read_json", side_effect=[
                {"blockdevices": devices}, {},
                {"smart_status": {"passed": True}}, {}]):
            drives = collect.drives({"pool": pool})
        self.assertEqual(len(drives), 3)
        self.assertIn("mirror", drives[0]["role"].lower())
        self.assertIsNone(drives[0]["smartPassed"])
        self.assertTrue(drives[1]["smartPassed"])
        self.assertIn("System", drives[1]["role"])
        self.assertIn("cache", drives[1]["role"])
        self.assertIn("ext4", drives[2]["role"])
        self.assertNotIn("/private", json.dumps(drives))


class MonitorTests(unittest.TestCase):
    def test_only_authenticated_get_reads_fixed_snapshot(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            token = "d" * 48
            (root / "token").write_text(token)
            report = root / "snapshot"
            app = monitor.create_app(report, root / "token")

            def request(status, method="GET", path="/v1/health", key=token):
                env = {}
                setup_testing_defaults(env)
                env.update(PATH_INFO=path, REQUEST_METHOD=method, HTTP_AUTHORIZATION="Bearer " + key)
                def start(line, headers):
                    self.assertEqual(line.split()[0], str(status))
                    self.assertEqual(dict(headers)["Cache-Control"], "no-store")
                return b"".join(app(env, start))

            request(401, key="incorrect")
            request(404, path="/token")
            request(405, method="POST")
            request(503)
            report.write_bytes(b'{"version":1,"host":{},"drives":[]}')
            self.assertEqual(request(200), report.read_bytes())
            (root / "token").write_bytes(b"")
            request(503, key="")

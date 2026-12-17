"""Collect a Linux host snapshot independently of the HTTP reader."""

import json
import os
import platform
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

SYS_CLASS = Path("/sys/class")


def read_json(*args):
    try:
        result = subprocess.run(
            args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=8, check=False, env={"LC_ALL": "C", "PATH": "/usr/sbin:/usr/bin"},
        )
        # smartctl reports historical errors through its exit status.
        data = json.loads(result.stdout)
        return data if isinstance(data, dict) else {}
    except (OSError, subprocess.TimeoutExpired, ValueError):
        return {}


def get(data, *keys):
    for key in keys:
        if not isinstance(data, dict):
            return None
        data = data.get(key)
    return data


def first(*values):
    return next((v for v in values if v is not None), None)


def smart_metrics(data):
    attributes = {item.get("id"): get(item, "raw", "value")
                  for item in get(data, "ata_smart_attributes", "table") or []}
    nvme = data.get("nvme_smart_health_information_log") or {}
    sas_errors = [get(data, "scsi_error_counter_log", op, "total_uncorrected_errors")
                  for op in ("read", "write", "verify")]
    sas_errors = [v for v in sas_errors if isinstance(v, int)]
    errors = first(get(data, "ata_smart_error_log", "summary", "count"),
                   nvme.get("media_errors"), sum(sas_errors) if sas_errors else None)
    ata = get(data, "ata_smart_self_test_log", "standard", "table") or []
    test = ata[0] if ata else data.get("scsi_self_test_0")
    kind = first(get(test, "type", "string"), get(test, "code", "string"))
    result = first(get(test, "status", "string"), get(test, "result", "string"))
    failed = get(test, "status", "passed") is False or get(test, "result", "value") in (3, 4, 5, 6, 7)
    status = get(data, "smartctl", "exit_status") or 0
    return {
        "smartPassed": False if status & 8 else get(data, "smart_status", "passed"),
        "temperatureC": get(data, "temperature", "current"),
        "powerOnHours": get(data, "power_on_time", "hours"),
        "errors": errors,
        "reallocatedSectors": attributes.get(5),
        "pendingSectors": attributes.get(197),
        "uncorrectableSectors": attributes.get(198),
        "crcErrors": attributes.get(199),
        "wearPercent": first(get(data, "endurance_used", "current_percent"),
                             data.get("scsi_percentage_used_endurance_indicator"),
                             nvme.get("percentage_used")),
        "grownDefects": data.get("scsi_grown_defect_list"),
        "selfTest": " · ".join(filter(None, (kind, result))) if result else None,
        "selfTestHours": first(get(test, "lifetime_hours"), get(test, "power_on_time", "hours")),
        "selfTestFailed": failed,
    }


def descendants(device):
    yield device
    for child in device.get("children", []):
        yield from descendants(child)


def entries(group):
    if isinstance(group, dict):
        yield from (item for item in group.values() if isinstance(item, dict))


def count(value):
    return value if type(value) is int and 0 <= value <= 2**63 - 1 else None


def device_name(entry):
    path = entry.get("path") or entry.get("name")
    if not isinstance(path, str) or "\x00" in path:
        return None
    if path.startswith("/dev/"):
        try:
            path = os.path.realpath(path)
        except (OSError, ValueError):
            return None
    name = path.removeprefix("/dev/")
    if re.fullmatch(r"sd[a-z]+\d*|(?:nvme\d+n\d+|mmcblk\d+)(?:p\d+)?|dm-\d+", name):
        return name
    return None


def pool_devices(pool):
    def visit(nodes, role):
        for entry in entries(nodes):
            kind = entry.get("vdev_type")
            layouts = ("mirror", "raidz", "raidz1", "raidz2", "raidz3", "draid")
            label = kind if role == "data" and kind in layouts else role
            if entry.get("vdevs"):
                yield from visit(entry["vdevs"], label)
            elif kind != "root":
                yield entry, label

    for key, role in (("vdevs", "data"), ("l2cache", "cache"), ("logs", "log"),
                      ("special", "special"), ("dedup", "dedup"), ("spares", "spare")):
        yield from visit(pool.get(key), role)


def zfs_roles(pools):
    return {name: "ZFS " + role for pool in entries(pools)
            for device, role in pool_devices(pool) if (name := device_name(device))}


def zfs_counters(node):
    state = node.get("state")
    return {
        "state": state if state in ("ONLINE", "HEALTHY", "DEGRADED", "FAULTED", "UNAVAIL",
                                    "REMOVED", "OFFLINE", "SUSPENDED", "AVAIL", "INUSE") else None,
        "readErrors": count(node.get("read_errors")),
        "writeErrors": count(node.get("write_errors")),
        "checksumErrors": count(node.get("checksum_errors")),
    }


def zfs_scan(scan):
    kind = get(scan, "function")
    state = get(scan, "state")
    if kind not in ("SCRUB", "RESILVER") or state not in ("SCANNING", "FINISHED", "CANCELED", "PAUSED"):
        return None
    if state == "SCANNING" and kind == "SCRUB" and count(scan.get("scrub_pause")):
        state = "PAUSED"
    progress = None
    total = count(scan.get("to_examine"))
    skipped = count(scan.get("skipped", 0))
    issued = count(scan.get("issued"))
    if (state in ("SCANNING", "PAUSED") and issued is not None
            and skipped is not None and total and total > skipped):
        progress = min(100, round(100 * issued / (total - skipped), 1))
    return {
        "kind": kind, "state": state, "progressPercent": progress,
        "startedAt": count(scan.get("start_time")) or None,
        "endedAt": (count(scan.get("end_time")) or None) if state in ("FINISHED", "CANCELED") else None,
        "examinedBytes": count(scan.get("examined")),
        "processedBytes": count(scan.get("processed")),
        "errors": count(scan.get("errors")),
    }


def zfs_pool(name, pool, properties):
    root = next((node for node in entries(pool.get("vdevs"))
                 if node.get("vdev_type") == "root"), {})
    members = []
    for node, role in pool_devices(pool):
        members.append({
            **zfs_counters(node), "name": device_name(node), "role": role,
            "slowIos": count(node.get("slow_ios")),
        })
    size = first(count(get(properties, "size", "value")), count(root.get("total_space")))
    used = first(count(get(properties, "allocated", "value")), count(root.get("alloc_space")))
    free = count(get(properties, "free", "value"))
    if free is None and size and used is not None and used <= size:
        free = size - used
    return {
        **zfs_counters({**root, "state": pool.get("state")}),
        "name": name, "capacityBytes": size, "allocatedBytes": used, "freeBytes": free,
        "fragmentationPercent": count(get(properties, "fragmentation", "value")),
        "dataErrors": count(pool.get("error_count")), "members": members,
        "scan": zfs_scan(pool.get("scan_stats")),
    }


def has_zfs():
    return Path("/proc/spl/kstat/zfs").is_dir()


def pool_status():
    # Resolving links with -L can omit disk states. Resolve each path locally.
    return read_json("/usr/sbin/zpool", "status", "-j", "-p", "--json-int").get("pools")


def host_snapshot(pools):
    report = {"version": 1, "host": host(), "sampledAt": int(time.time())}
    if not isinstance(pools, dict):
        if has_zfs():
            report["pools"] = None
        return report
    if pools:
        props = read_json("/usr/sbin/zpool", "list", "-j", "-p", "--json-int",
                          "-o", "name,size,allocated,free,fragmentation")
        report["pools"] = [
            zfs_pool(name, pool, get(props, "pools", name, "properties"))
            for name, pool in pools.items() if isinstance(pool, dict)
            and re.fullmatch(r"[a-zA-Z][a-zA-Z0-9_.:-]{0,159}", name)
        ] or None
    return report


def drives(pools):
    inventory = read_json("/usr/bin/lsblk", "-Jbo",
                          "NAME,KNAME,TYPE,SIZE,ROTA,MODEL,TRAN,FSTYPE,MOUNTPOINTS")
    roles = zfs_roles(pools)
    result = []
    for disk in inventory.get("blockdevices", []):
        name = disk.get("kname", "")
        if disk.get("type") != "disk" or not re.fullmatch(r"sd[a-z]+|nvme\d+n\d+|mmcblk\d+", name):
            continue
        labels = []
        for part in descendants(disk):
            if "/" in (part.get("mountpoints") or []):
                labels.append("System")
            elif part.get("fstype") in ("ext4", "xfs", "btrfs"):
                labels.append(part["fstype"] + " data")
            if part.get("kname") in roles:
                labels.append(roles[part["kname"]])
        try:
            raw = read_json("/usr/sbin/smartctl", "-n", "standby", "-j", "-a", "/dev/" + name)
            metrics = smart_metrics(raw)
        except (ValueError, AttributeError, KeyError, TypeError, IndexError):
            metrics = smart_metrics({})
        result.append({
            "id": name, "role": " + ".join(dict.fromkeys(labels)) or None,
            "kind": {True: "HDD", False: "SSD"}.get(disk.get("rota")),
            "model": disk.get("model") or raw.get("model_name"),
            "capacityBytes": disk.get("size"),
            "sampledAt": int(time.time()),
            **metrics,
        })
    return result


def cpu_sample():
    ticks = [int(v) for v in Path("/proc/stat").read_text().splitlines()[0].split()[1:9]]
    return sum(ticks), ticks[3] + ticks[4]


def cpu_percent(before, after):
    total = after[0] - before[0]
    idle = after[1] - before[1]
    return round(100 * (total - idle) / total, 2) if total > 0 and 0 <= idle <= total else None


def sensor_text(path):
    try:
        return path.read_text().strip().lower()
    except (OSError, UnicodeError):
        return ""


def host_temperatures():
    readings = {}

    def record(label, path):
        # A generic "Board" label can refer to a graphics card.
        if re.fullmatch(r"(system|motherboard|mb|chassis)([ _-]?(temp(erature)?|thermal|\d+))?"
                        r"|systin|board[-_]thermal", label):
            field = "systemTemperatureC"
        elif re.fullmatch(r"cpu([ _-]?(temp|thermal|package))?|package id \d+|x86_pkg_temp|tdie", label):
            field = "cpuTemperatureC"
        else:
            return
        try:
            value = int(sensor_text(path))
        except ValueError:
            return
        if -50000 <= value <= 150000:
            degrees = round(value / 1000)
            readings[field] = max(readings.get(field, degrees), degrees)

    for label in SYS_CLASS.glob("hwmon/hwmon*/temp*_label"):
        prefix = label.name.removesuffix("label")
        if (sensor_text(label.with_name(prefix + "fault")) == "1"
                or sensor_text(label.with_name(prefix + "enable")) == "0"):
            continue
        record(sensor_text(label), label.with_name(prefix + "input"))
    for zone in SYS_CLASS.glob("thermal/thermal_zone*"):
        record(sensor_text(zone / "type"), zone / "temp")
    return readings


def host():
    before = cpu_sample()
    time.sleep(1)
    cpu = cpu_percent(before, cpu_sample())
    mem = {line.split(":")[0]: int(line.split()[1]) * 1024
           for line in Path("/proc/meminfo").read_text().splitlines()
           if line.startswith(("MemTotal:", "MemAvailable:"))}
    model = next((line.split(":", 1)[1].strip() for line in Path("/proc/cpuinfo").read_text().splitlines()
                  if line.startswith("model name")), None)
    try:
        hardware = Path("/sys/class/dmi/id/product_name").read_text().strip()
    except OSError:
        hardware = None
    try:
        system = platform.freedesktop_os_release()["PRETTY_NAME"]
    except (OSError, KeyError):
        system = platform.system() + " " + platform.release()
    return {
        "name": platform.node(), "os": system, "cpuModel": model, "hardware": hardware,
        "uptimeSeconds": int(float(Path("/proc/uptime").read_text().split()[0])),
        "cpuPercent": cpu, "logicalCpus": os.cpu_count(),
        **host_temperatures(),
        "ramUsedBytes": mem["MemTotal"] - mem["MemAvailable"] if "MemAvailable" in mem else None,
        "ramTotalBytes": mem["MemTotal"],
    }


def cached_drives(previous):
    if get(previous, "version") != 1:
        return None
    disks = previous.get("drives")
    if not isinstance(disks, list) or not disks:
        return None
    fields = {"id", "role", "kind", "model", "capacityBytes", "sampledAt", *smart_metrics({})}
    for disk in disks:
        stamp = get(disk, "sampledAt")
        if not isinstance(stamp, int) or not 0 <= time.time() - stamp < 300:
            return None
        if set(disk) != fields or any(isinstance(v, (dict, list)) for v in disk.values()):
            return None
    return disks


def snapshot(previous=None, *, include_drives=True):
    pools = pool_status()
    if not include_drives:
        return host_snapshot(pools)
    # Reuse drive samples for five minutes without changing their timestamps.
    disks = cached_drives(previous) or drives(pools)
    return {**host_snapshot(pools), "drives": disks}


def write_snapshot(path):
    try:
        previous = json.loads(path.read_bytes())
    except (FileNotFoundError, ValueError):
        previous = None
    report = snapshot(previous)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
        temp.write(json.dumps(report).encode())
        os.fchmod(temp.fileno(), 0o640)
    os.replace(temp.name, path)


if __name__ == "__main__":
    write_snapshot(Path(sys.argv[1]))

# Private NAS monitor

Use this optional integration to show host and drive readings in **Health** on Android.
FileBrowser sources can share a physical disk. The monitor reads host hardware independently of the selected source.

## Collect a snapshot

Run the collector on the Linux storage host with Python 3.10 or later.
Check that the host provides `/usr/bin/lsblk` for drive discovery and `/usr/sbin/smartctl` for SMART readings.
The collector reads CPU and RAM from `/proc` and hardware details from DMI.
If `/usr/sbin/zpool` supports JSON output, the collector reads pool and device states from `zpool status` and space usage from `zpool list`.
The collector reads existing SMART logs with `smartctl -n standby -j -a`. It never starts a self-test.

1. Choose a private directory outside all shared folders. Allow only the collector to write there.
2. Give the directory a dedicated reader group and set its setgid bit. Snapshots inherit that group and use mode `0640`.
3. Set `HEALTH_SNAPSHOT` to an absolute file path in that directory.
4. From this directory in the source tree, run the following command with your host's existing permission to read SMART data.

```sh
python3 -IB collect.py "$HEALTH_SNAPSHOT"
```

Schedule the command once a minute. Keep the script and its directory under the collector administrator's control.
The collector replaces each snapshot atomically and reuses drive readings for five minutes.
The report includes the host name, hardware, operating system, and kernel device names. It omits serial numbers, mount paths, and raw logs.
Device names can change after a reboot. Check the model and role when identifying a drive.

## Serve the snapshot privately

Keep the web worker separate from the collector. The worker needs read access to two files and no access to storage devices or administration tools.

1. Set `HEALTH_TOKEN_FILE` to a private file path outside the source tree and shared folders.
   Use a dedicated random token of 32–512 characters. Valid characters are `A–Z`, `a–z`, `0–9`, `.`, `_`, `~`, and `-`.
2. To create the token once, run the following command as the reader account. It refuses to overwrite an existing file.

```sh
(umask 077 && set -C && python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > "$HEALTH_TOKEN_FILE")
```

3. Export `HEALTH_SNAPSHOT` and `HEALTH_TOKEN_FILE` in the unprivileged worker's environment.
4. Serve `monitor:application` with a WSGI server bound to loopback. For example, if you use Gunicorn, run the following command from this directory.

```sh
gunicorn --bind 127.0.0.1:8765 monitor:application
```

5. Route only `GET /v1/health` through your private HTTPS proxy. Restrict access to approved devices on your private network, such as a Tailscale tailnet.
6. Forward the authorization header. Disable request header and response body logging. Keep the route off the public internet.

If the private proxy runs on a separate machine, transfer only the snapshot over an authenticated private channel.
Run the web worker beside the proxy. Preserve timestamps and replace the file atomically.

## Verify access and connect a phone

From an approved device on the private network, set `HEALTH_URL` to the full HTTPS address ending in `/v1/health`.
Check access without a token. This command prints only the HTTP status code.

```sh
curl --disable --silent --show-error --proto '=https' \
  --output /dev/null --write-out '%{http_code}\n' "$HEALTH_URL"
```

Expect `401`. If you get `200`, disable the route and check authentication before sharing the address.
If you get a redirect, configure the proxy to serve the endpoint directly.

Share the HTTPS address and token through a private channel, such as a password manager.
Follow [Connect your phone](../../README.md#connect-your-phone) and check that the host sample time advances after the next collection.
If verification fails, the app keeps your previous connection.

**Disconnect** removes the connection from that phone. To revoke the token, replace the token file and update each authorized phone in **Monitor settings**.

## Troubleshoot the connection

If the app can't reach the monitor, check the private network and HTTPS certificate.
Use the final URL because the app refuses redirects.
If the monitor rejects the token, check that the proxy forwards the `Authorization` header.
Then open **Monitor settings** and enter the dedicated token again.

For an **Out of date** reading, check the collector schedule and the host clock.
The collector samples the host every minute and can reuse drive readings for five minutes.

## Interpret readings

The endpoint accepts a bearer token and returns a version 1 JSON object with `sampledAt`, `host`, and `drives`.
Timestamps use Unix seconds. Each drive carries its own sample time. See [the collector](collect.py) for the fields and units.
The phone refreshes every 30 seconds while you use **Health**. Pull to refresh manually.

- CPU usage covers a one-second sample across logical CPUs. RAM usage equals total memory minus available memory.
- The collector reads labeled system and CPU sensors from Linux hardware monitors and thermal zones in `/sys/class`.
  The optional `host.systemTemperatureC` and `host.cpuTemperatureC` fields contain the highest valid reading in each group in degrees Celsius.
  **Health** prefers the system sensor, then the CPU. If both readings are missing, **Hottest drive** shows the highest recent SMART temperature.
  Drive readings can predate the host update. Expand a drive to check its sample time.
- **Out of date** indicates an old reading, a missing or future timestamp, or a failed refresh.
  Host samples expire after two minutes. Drive samples expire after 15 minutes. The app allows one minute of clock skew.
- **Check drive** can reflect historical errors even when SMART passes. Expand the drive to inspect the counters and last self-test.
- **Power-on hours** shows the drive's total hours and the equivalent duration in days and hours.
  **Last self-test** uses the difference between two power-on readings. This interval excludes time when the drive was off.
  If the current reading is missing or stale, the app shows the drive's runtime at the test.
- **Unavailable** means the monitor lacks a reading. Standby drives and unsupported attributes can produce missing values.
- **Endurance used** measures SSD wear when the device reports it. A value of 0% differs from a missing value.

### Temperature ranges

The **Temp** bar spans 0–100 °C. The number shows the actual reading, even outside that range.
The app uses these ranges to color the bar. Check your hardware specifications for operating limits.

| Sensor | Blue (normal) | Yellow (warm) | Red (hot) |
| --- | --- | --- | --- |
| CPU | Under 70 °C | 70–84 °C | 85 °C or higher |
| System or drive | Under 45 °C | 45–54 °C | 55 °C or higher |

## Check ZFS pools

The collector refreshes the optional `pools` list with each host sample, even when it reuses drive readings.
Each entry includes the pool name, state, space usage, error counts, and available device and scan details.
The collector omits device paths, GUIDs, and lists of affected files. It never starts a scrub or changes a pool.

- **Pool errors** shows counters from the pool itself. Device errors can occur even when the pool stays online.
- **Pool devices** shows individual states and counters. A dash means the monitor lacks a counter.
- **Scrub** and **Resilver** show the most recent scan that ZFS reports. During a scan, the percentage estimates progress.
- **Out of date** refers to the host sample or a failed refresh. The scan date can be older than the sample.

If your monitor predates ZFS support, update the collector. The app also accepts reports without `pools`.

To run the isolated monitor tests from the repository root, use `python3 -B -m unittest discover -s tool/health`.

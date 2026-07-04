# ha-deskwatt-mac

Automatically powers a desk workstation on/off from Home Assistant to save energy.

The macOS side publishes the Time Machine backup status **and** the MacBook
battery level to Home Assistant over MQTT, exposing them as two `sensor`s (one
device) via MQTT discovery. Those sensors, plus studio occupancy, drive a single
automation that turns the desk workstation on when you are working and off when
you leave — without cutting power during a backup or before the MacBook is charged.

## Files

| File | Purpose |
|------|---------|
| `deskwatt.sh` | Publishes state (cron) or the discovery config (`--config`) |
| `.mqtt_credentials.template` | Template for the broker credentials → copy to `~/.mqtt_credentials` |
| `.secrets.template` | Template for all dynamic values → copy to `~/.scripts/.secrets` |
| `deskwatt.automation.yaml` | Single on/off automation (readable entity_ids) |
| `docs/CONTROL_LOGIC.md` | The 4-input on/off decision logic (LAN, backup, presence, battery) |

## Prerequisites

- An MQTT broker on the LAN (e.g. Mosquitto add-on) reachable from the Mac.
- Home Assistant with the **MQTT integration** enabled (discovery on).
- macOS: `nc`, `tmutil` and `pmset` are built in. Only `mosquitto_pub` is extra:

  ```bash
  brew install mosquitto
  ```

  Expected at `/opt/homebrew/bin/mosquitto_pub` (Apple Silicon Homebrew default).
  If yours differs, update `MOSQUITTO_PUB` at the top of the script.

## Configuration — step by step

### 1. Install the script

```bash
mkdir -p ~/.scripts
cp deskwatt.sh ~/.scripts/
chmod +x ~/.scripts/deskwatt.sh
```

### 2. Set the broker credentials

Copy the template to `~/.mqtt_credentials` (loaded on every run), fill in the
real broker / username / password, and restrict its permissions:

```bash
cp .mqtt_credentials.template ~/.mqtt_credentials
chmod 600 ~/.mqtt_credentials
```

Then edit `~/.mqtt_credentials` with your broker address and MQTT credentials.
This file holds **only** the connection + credentials; everything else goes in
`~/.scripts/.secrets` (next step).

### 3. Create and fill the secrets file

```bash
cp .secrets.template ~/.scripts/.secrets
chmod 600 ~/.scripts/.secrets
```

Then edit `~/.scripts/.secrets`. The values are grouped:

- **Device identity / sensor names** (`device_*`, `sensor_*`, `battery_*`) —
  used to build the MQTT discovery config. Defaults work as-is; change them if
  you want different entity names.
- **MQTT topics** (`*_topic`) — leave the defaults unless they clash with other
  devices on your broker.
- **`iface`** — the network interface the broker must be reached through
  (input 1). Leave empty for the default route, or set a specific link so the
  script only publishes when you are on the expected LAN:

  ```bash
  networksetup -listallhardwareports   # find your interface (en0 Wi-Fi, en1 Ethernet)
  ipconfig getifaddr en0               # verify it currently has an IPv4
  ```

- **Home Assistant entity_ids** (`ha_*`) — used by the automation. Replace the
  `REPLACE_*` placeholders with your real entity_ids. Find them in
  **Developer Tools → States** (or **Settings → Devices & Services → Entities**):
  - `ha_occupancy` — your studio occupancy `binary_sensor.*`
  - `ha_switch_1`, `ha_switch_2` — the two `switch.*` powering the desk

### 4. Create the device in Home Assistant

Run once to publish the retained discovery config for both sensors:

```bash
~/.scripts/deskwatt.sh --config
```

The device `User1 Mac` then exposes two entities:
`sensor.user1_mac_timemachine` and `sensor.user1_mac_battery`
(from `sensor_object_id` / `battery_object_id`).

> `object_id` only applies on first creation. If an entity with the same
> `unique_id` already exists, remove it in Home Assistant before re-running
> `--config`.

### 5. Publish the first state and verify

```bash
~/.scripts/deskwatt.sh          # publish current state once
tail -n 20 ~/.scripts/deskwatt.log   # check the run
```

In Home Assistant the two sensors should now show a value (a Time Machine phase
and a battery percentage).

### 6. Schedule the state publish

`crontab -e`, every 5 minutes:

```cron
*/5 * * * * /bin/bash $HOME/.scripts/deskwatt.sh >> $HOME/.scripts/deskwatt.log 2>&1
```

> The script already redirects its own output to `deskwatt.log`, so the
> `>> ... 2>&1` in the crontab line is redundant (harmless — keep it or drop it).

### 7. Import the automation

Add the content of `deskwatt.automation.yaml` (Settings → Automations →
Edit in YAML, or `automations.yaml`), replacing the `REPLACE_*` placeholders with
the `ha_*` values from `~/.scripts/.secrets`. It is a single automation with two
triggers (occupied / empty) and a `choose` block that turns the desk on or off,
guarded by the backup and battery states. See `docs/CONTROL_LOGIC.md` for the
full decision logic.

## Usage

```bash
deskwatt.sh            # publish current TM + battery state (cron)
deskwatt.sh --config   # (re)create the device via MQTT discovery
deskwatt.sh --remove   # delete the device (empty retained payload)
```

# Control logic — desk workstation on/off

The desk workstation (two smart switches) is driven by **four inputs**. This
document describes each input, where it is implemented, and how they combine
into the on/off decision.

## Inputs

### 1. LAN presence — MQTT broker reachable through the selected interface
- **Meaning:** if the broker answers *through the configured eth/wifi interface*,
  the Mac is attached to the home LAN on the expected link.
- **Where:** `tm_backup_mqtt.sh`:
  - resolves the interface IPv4 with `ipconfig getifaddr "$iface"` (empty ⇒ link
    down / not active ⇒ skip);
  - binds the reachability probe to that IP: `nc -s "$IFACE_IP" -z -w 3 "$broker" "$port"`,
    so the connection must leave through that specific interface.
  - If `$iface` is empty, falls back to the default route (`nc -z …`).
- **Effect:** a *gate on the publisher*. If the interface is down or the broker is
  unreachable through it, the script exits without publishing, so both the Time
  Machine and battery sensors are **not** updated. This keeps the automations
  from acting on data the Mac cannot currently produce.
- **Note:** the probe binds the source interface; the subsequent `mosquitto_pub`
  uses normal routing (the broker sits on that same LAN subnet, so it routes
  through the same link).

### 2. Backup running — Time Machine phase
- **Meaning:** whether a Time Machine backup is currently in progress.
- **Where:** `tm_backup_mqtt.sh` → `tmutil currentphase` published to
  `sensor.user1_mac_timemachine` (state topic `user1_mac/timemachine/status`).
- **Values:** `BackupNotRunning` when idle; otherwise a phase name
  (`Copying`, `ThinningPostBackup`, `Starting`, …). `NoStatus` if empty.
- **Effect:** **guard** in the turn-off automation — the desk must not be
  powered off while a backup is running.

### 3. Studio presence — occupancy sensor
- **Meaning:** whether the studio is occupied.
- **Where:** Home Assistant occupancy `binary_sensor` (`$ha_occupancy`).
- **Values:** `on` = occupied, `off` = empty.
- **Effect:** the **trigger** for the automation (with debounce windows).

### 4. Battery charge — MacBook battery percentage
- **Meaning:** whether the MacBook is fully charged.
- **Where:** `tm_backup_mqtt.sh` → `pmset -g batt` published to
  `sensor.user1_mac_battery` (state topic `user1_mac/battery/percent`,
  `device_class: battery`, unit `%`).
- **Values:** integer 0–100 (`unknown` if unreadable).
- **Effect:** **guard** in the turn-off automation — the desk must not be
  powered off until the battery is charged (`> 99`), so the MacBook is full
  before losing power.

## Output

Desk workstation power = the two switches `$ha_switch_1` and `$ha_switch_2`,
turned **on** or **off** together.

## Decision

A single automation ("Desktop User1 – Power") reacts to two occupancy triggers
and selects the branch with a `choose` block.

### Turn ON branch — trigger `occupied`
- **Trigger:** occupancy `on` continuously for **2 min**.
- **Condition:** time between **07:00 and 22:00** (working hours).
- **Action:** `switch.turn_on` on both switches.

### Turn OFF branch — trigger `empty`
- **Trigger:** occupancy `off` continuously for **5 min**.
- **Conditions (all must hold):**
  - `sensor.user1_mac_timemachine` == `BackupNotRunning` (input 2)
  - `sensor.user1_mac_battery` > `99` (input 4)
- **Action:** `switch.turn_off` on both switches.

## Logic table (desk output)

| LAN (1) | Occupancy (3) | Backup (2) | Battery (4) | Time 07–22 | Result |
|:---:|:---:|:---:|:---:|:---:|:---|
| up | `on` 2 min | any | any | yes | **Turn ON** |
| up | `on` 2 min | any | any | no  | no change (outside hours) |
| up | `off` 5 min | `BackupNotRunning` | > 99 | any | **Turn OFF** |
| up | `off` 5 min | running            | any  | any | stays ON (backup guard) |
| up | `off` 5 min | `BackupNotRunning` | ≤ 99 | any | stays ON (battery guard) |
| down | any | (stale) | (stale) | any | sensors not updated; guards use last known values |

> Input 1 (LAN) does not appear in the automation conditions — it gates
> *whether inputs 2 and 4 are fresh*. Off the LAN both sensors stop updating and
> hold their last value; the occupancy/time logic still applies.

## Data flow

```
macOS (Mac on LAN)                      Home Assistant
------------------                      --------------
tmutil currentphase   (input 2) ------> sensor.user1_mac_timemachine  --+
pmset -g batt         (input 4) ------> sensor.user1_mac_battery       --+  guards
        |                                                                |
        v                                                                |
tm_backup_mqtt.sh --[nc gate: input 1]--> MQTT broker --discovery--> device "User1 Mac"
                                                                       |
occupancy binary_sensor (input 3) -----------------------------------> triggers
                                                                       |
                                                        "Desktop User1 – Power" automation
                                                                       |
                                                                       v
                                                        switch_1 + switch_2  (desk on/off)
```

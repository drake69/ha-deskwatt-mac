#!/bin/bash
# tm_backup_mqtt.sh
# ---------------------------------------------------------------------------
# Publish the Time Machine status to MQTT for Home Assistant.
#
#   (no argument)   publish STATE only          (cron use, every 5 min)
#   --config        publish the RETAINED discovery config (create/update the device)
#   --remove        delete the device (empty retained payload on the config topic)
#
# Configuration:
#   ~/.mqtt_credentials  -> broker, username, password   (always loaded)
#   ~/.scripts/.secrets  -> everything dynamic (topics, discovery)  (see .secrets.template)
#
# Dependency: mosquitto_pub  ->  brew install mosquitto
# ---------------------------------------------------------------------------

set -u

SCRIPTS_DIR="$HOME/.scripts"
LOG="$SCRIPTS_DIR/tm_backup.log"
CREDENTIALS="$HOME/.mqtt_credentials"
SECRETS="$SCRIPTS_DIR/.secrets"
MOSQUITTO_PUB="/opt/homebrew/bin/mosquitto_pub"

# --- Log rotation: if the log exceeds 5 MB, keep only the last 200 lines ---
if [ -f "$LOG" ] && [ "$(stat -f%z "$LOG")" -gt 5242880 ]; then
  tail -n 200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
fi

# Redirect stdout/stderr to the log (avoids system mail from cron)
exec >> "$LOG" 2>&1

echo "Running at $(date)"

# --- Parse arguments ---
MODE="state"
case "${1:-}" in
  ""|--state) MODE="state" ;;
  --config)   MODE="config" ;;
  --remove)   MODE="remove" ;;
  *) echo "Usage: $0 [--config|--remove]"; exit 2 ;;
esac

# --- Broker credentials (always) ---
if [ ! -f "$CREDENTIALS" ]; then
  echo "ERROR: missing credentials ($CREDENTIALS)"; exit 1
fi
# shellcheck disable=SC1090
source "$CREDENTIALS"          # broker, username, password

# --- Secrets / dynamic configuration ---
if [ -f "$SECRETS" ]; then
  # shellcheck disable=SC1090
  source "$SECRETS"
fi
port="${port:-1883}"
iface="${iface:-}"
state_topic="${state_topic:-user1_mac/timemachine/status}"
battery_state_topic="${battery_state_topic:-user1_mac/battery/percent}"

# --- mosquitto_pub dependency ---
if [ ! -x "$MOSQUITTO_PUB" ]; then
  echo "ERROR: mosquitto_pub not found at $MOSQUITTO_PUB (brew install mosquitto)"; exit 1
fi

# --- Input 1: broker reachable through the SELECTED interface? ---
# When $iface is set, resolve its IPv4 and bind the check to it (nc -s), so the
# connection must leave through that specific eth/wifi link. If the interface has
# no IPv4 (down / not the active link) we are not on the expected LAN -> skip.
if [ -n "$iface" ]; then
  IFACE_IP="$(ipconfig getifaddr "$iface" 2>/dev/null)"
  if [ -z "$IFACE_IP" ]; then
    echo "Interface $iface has no IPv4 (down / not active), skip"; exit 0
  fi
  echo "Reaching broker via $iface ($IFACE_IP)"
  nc_check() { nc -s "$IFACE_IP" -z -w 3 "$broker" "$port" 2>/dev/null; }
else
  nc_check() { nc -z -w 3 "$broker" "$port" 2>/dev/null; }
fi

if ! nc_check; then
  echo "Broker $broker:$port unreachable via ${iface:-default}, skip"; exit 0
fi

pub() { "$MOSQUITTO_PUB" -h "$broker" -p "$port" -u "$username" -P "$password" "$@"; }

case "$MODE" in
  config)
    : "${config_topic:?config_topic not set: create $SECRETS from .secrets.template}"
    : "${battery_config_topic:?battery_config_topic not set: create $SECRETS from .secrets.template}"

    # Shared device block: both sensors belong to the same HA device.
    DEVICE_JSON=$(cat <<EOF
"device": {
    "identifiers": ["${device_id}"],
    "name": "${device_name}",
    "manufacturer": "${manufacturer}",
    "model": "${model}"
  }
EOF
)

    # Sensor 1: Time Machine status
    TM_CONFIG=$(cat <<EOF
{
  "name": "${sensor_name}",
  "object_id": "${sensor_object_id}",
  "unique_id": "${sensor_unique_id}",
  "state_topic": "${state_topic}",
  ${DEVICE_JSON}
}
EOF
)
    echo "Publishing TM discovery config (retained) to $config_topic"
    pub -t "$config_topic" -m "$TM_CONFIG" -r

    # Sensor 2: battery percentage
    BATTERY_CONFIG=$(cat <<EOF
{
  "name": "${battery_name}",
  "object_id": "${battery_object_id}",
  "unique_id": "${battery_unique_id}",
  "state_topic": "${battery_state_topic}",
  "device_class": "battery",
  "unit_of_measurement": "%",
  "state_class": "measurement",
  ${DEVICE_JSON}
}
EOF
)
    echo "Publishing battery discovery config (retained) to $battery_config_topic"
    pub -t "$battery_config_topic" -m "$BATTERY_CONFIG" -r
    ;;

  remove)
    : "${config_topic:?config_topic not set: create $SECRETS from .secrets.template}"
    : "${battery_config_topic:?battery_config_topic not set: create $SECRETS from .secrets.template}"
    echo "Removing device sensors: empty payloads (retained)"
    pub -t "$config_topic" -m "" -r
    pub -t "$battery_config_topic" -m "" -r
    ;;

  state)
    # Input 2 — Time Machine phase
    STATUS="$(tmutil currentphase)"
    [ -z "$STATUS" ] && STATUS="NoStatus"
    echo "TM status: $STATUS -> $state_topic"
    pub -t "$state_topic" -m "$STATUS"

    # Input 4 — battery charge percentage (from pmset)
    BATT="$(pmset -g batt | grep -Eo '[0-9]+%' | head -1 | tr -d '%')"
    [ -z "$BATT" ] && BATT="unknown"
    echo "Battery: ${BATT}% -> $battery_state_topic"
    pub -t "$battery_state_topic" -m "$BATT"
    ;;
esac

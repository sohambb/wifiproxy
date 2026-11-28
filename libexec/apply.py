#!/usr/bin/env python3
"""Turn the transparent proxy on or off to match the current Wi-Fi network.

Run as root by the NetworkManager dispatcher on every network change, at boot,
and by the GUI's "Apply now" button (via pkexec).
"""
import datetime
import fcntl
import ipaddress
import json
import os
import subprocess
import sys

PROFILES = "/etc/wifiproxy/profiles.json"
RELAY_CONF = "/run/wifiproxy/relay.json"
STATE_DIR = "/run/wifiproxy"
STATE = STATE_DIR + "/state.json"
LOCK = "/run/wifiproxy.lock"
RELAY_UNIT = "wifiproxy-relay.service"
TABLE = "wifiproxy"

RULES = """\
destroy table inet {table}

table inet {table} {{
    # Never proxied: loopback, LAN, private ranges, multicast.
    set local4 {{
        type ipv4_addr
        flags interval
        elements = {{ 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16,
                     172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/3 }}
    }}
    set local6 {{
        type ipv6_addr
        flags interval
        elements = {{ ::1, fc00::/7, fe80::/10, ff00::/8 }}
    }}

    # Send outgoing TCP to the relay. VPN tunnels are left alone.
    chain redirect_tcp {{
        type nat hook output priority dstnat; policy accept;
        oifname {{ "lo", "tun*", "wg*" }} return
        ip daddr {proxy} return
        ip daddr @local4 return
        tcp dport 80 redirect to :12380
        meta nfproto ipv4 meta l4proto tcp redirect to :12345
    }}

    # Fail fast on what an HTTP proxy cannot carry, so apps fall back to TCP/IPv4.
    chain reject_unproxyable {{
        type filter hook output priority filter; policy accept;
        oifname {{ "lo", "tun*", "wg*" }} accept
        ip daddr {proxy} accept
        ip daddr @local4 accept
        ip6 daddr @local6 accept
        udp dport {{ 53, 67, 547 }} accept
        meta l4proto udp reject
        meta nfproto ipv6 meta l4proto tcp reject with tcp reset
    }}
}}
"""


def run(*cmd, check=False):
    return subprocess.run(cmd, capture_output=True, text=True, check=check)


def log(msg):
    run("logger", "-t", "wifiproxy", msg)


def load_profiles():
    try:
        with open(PROFILES) as f:
            return json.load(f).get("profiles", [])
    except (OSError, ValueError) as e:
        log(f"cannot read {PROFILES}: {e}")
        return []


def active_ssids():
    out = run("nmcli", "-t", "-f", "UUID,TYPE", "connection", "show", "--active").stdout
    ssids = []
    for line in out.splitlines():
        uuid, _, typ = line.rpartition(":")
        if typ == "802-11-wireless":
            s = run("nmcli", "-g", "802-11-wireless.ssid", "connection", "show", "uuid", uuid).stdout.strip()
            if s:
                ssids.append(s)
    return ssids


def valid(p):
    try:
        ipaddress.IPv4Address(str(p.get("host", "")))
        return bool(p.get("ssid")) and 0 < int(p.get("port", 0)) < 65536
    except (ValueError, TypeError):
        return False


def turn_on(p):
    os.makedirs(os.path.dirname(RELAY_CONF), exist_ok=True)
    tmp = RELAY_CONF + ".tmp"
    with open(tmp, "w") as f:
        json.dump({"host": p["host"], "port": int(p["port"])}, f)
    os.chmod(tmp, 0o644)
    os.replace(tmp, RELAY_CONF)
    run("systemctl", "start", RELAY_UNIT, check=True)
    r = subprocess.run(["nft", "-f", "-"], input=RULES.format(table=TABLE, proxy=p["host"]),
                       capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError("nft: " + r.stderr.strip())


def turn_off():
    run("nft", "destroy", "table", "inet", TABLE)
    run("systemctl", "stop", RELAY_UNIT)


def write_state(ssids, profile, error=None):
    os.makedirs(STATE_DIR, exist_ok=True)
    os.chmod(STATE_DIR, 0o755)
    state = {
        "updated": datetime.datetime.now().isoformat(timespec="seconds"),
        "ssids": ssids,
        "active": profile is not None and error is None,
        "profile": profile,
        "error": error,
    }
    tmp = STATE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(state, f)
    os.chmod(tmp, 0o644)
    os.replace(tmp, STATE)


def apply_once(ssids, profiles):
    match = next((p for p in profiles
                  if p.get("enabled", True) and valid(p) and p["ssid"] in ssids), None)
    error = None
    if match:
        profile = {"ssid": match["ssid"], "host": match["host"], "port": int(match["port"])}
        try:
            turn_on(profile)
        except Exception as e:
            error = str(e)
            turn_off()
    else:
        profile = None
        turn_off()
    write_state(ssids, profile, error)
    if error:
        log(f"error on {profile['ssid']}: {error}")
    elif profile:
        log(f"ON  wifi={profile['ssid']} proxy={profile['host']}:{profile['port']}")
    else:
        log(f"OFF wifi={','.join(ssids) or 'none'}")


def main():
    if os.geteuid() != 0:
        sys.exit("must run as root")
    with open(LOCK, "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        # If the network or profiles change while applying, apply again.
        seen = None
        for _ in range(5):
            now = (active_ssids(), load_profiles())
            if now == seen:
                break
            apply_once(*now)
            seen = now


if __name__ == "__main__":
    main()

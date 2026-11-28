#!/usr/bin/env bash
# Remove Wi-Fi Proxy. Your profiles in /etc/wifiproxy are kept unless you pass --purge.
set -u
[ "$EUID" -eq 0 ] || { echo "run with sudo"; exit 1; }

systemctl disable --now wifiproxy.path wifiproxy-apply.service 2>/dev/null
systemctl stop wifiproxy-relay.service 2>/dev/null
nft destroy table inet wifiproxy 2>/dev/null
pkill -f '^[^ ]*python3? [^ ]*/usr/local/bin/wifiproxy-gui' 2>/dev/null

rm -f /etc/systemd/system/wifiproxy-relay.service /etc/systemd/system/wifiproxy-apply.service \
      /etc/systemd/system/wifiproxy.path /etc/NetworkManager/dispatcher.d/90-wifiproxy \
      /usr/local/bin/wifiproxy-gui /usr/local/share/applications/wifiproxy.desktop \
      /usr/local/share/icons/hicolor/scalable/apps/wifiproxy.svg
rm -rf /run/wifiproxy /usr/local/libexec/wifiproxy
for h in /home/* /root; do rm -f "$h/.config/autostart/wifiproxy.desktop"; done
systemctl daemon-reload

if [ "${1:-}" = --purge ]; then
  rm -rf /etc/wifiproxy
  echo "Wi-Fi Proxy removed, including profiles."
else
  echo "Wi-Fi Proxy removed. Profiles kept in /etc/wifiproxy (use --purge to delete)."
fi

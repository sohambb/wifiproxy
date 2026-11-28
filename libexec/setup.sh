#!/bin/sh
# System setup after the files are in place. Run as root by install.sh and by
# the .deb/.rpm packages. Optional argument: the desktop user who may edit the
# profiles without a password.
set -u
USER_NAME="${1:-}"

install -d -m 755 /etc/wifiproxy
[ -s /etc/wifiproxy/profiles.json ] || echo '{ "profiles": [] }' > /etc/wifiproxy/profiles.json
chmod 644 /etc/wifiproxy/profiles.json
if [ -n "$USER_NAME" ] && [ "$USER_NAME" != root ] && id "$USER_NAME" >/dev/null 2>&1; then
  chown "$USER_NAME":root /etc/wifiproxy/profiles.json
fi

if command -v restorecon >/dev/null 2>&1; then
  restorecon -R /usr/local/libexec/wifiproxy /usr/local/bin/wifiproxy-gui /etc/systemd/system/wifiproxy* \
    /etc/NetworkManager/dispatcher.d/90-wifiproxy /etc/wifiproxy /usr/local/share/applications \
    /usr/local/share/icons 2>/dev/null || true
fi
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q /usr/local/share/applications 2>/dev/null
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q -t /usr/local/share/icons/hicolor 2>/dev/null

# Not booted with systemd (e.g. inside a container build): enable only.
if [ -d /run/systemd/system ]; then
  systemctl daemon-reload
  systemctl enable --now wifiproxy.path
  systemctl enable wifiproxy-apply.service
  systemctl start wifiproxy-apply.service || echo "wifiproxy: apply failed; see: journalctl -t wifiproxy" >&2
else
  systemctl enable wifiproxy.path wifiproxy-apply.service 2>/dev/null || true
fi
exit 0

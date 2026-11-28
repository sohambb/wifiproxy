#!/usr/bin/env bash
# Wi-Fi Proxy installer.
#   curl -fsSL https://raw.githubusercontent.com/sohambb/wifiproxy/main/install.sh | sudo bash
# or, from a clone:  sudo ./install.sh
# Safe to run again to upgrade; your profiles are kept.
set -euo pipefail

REPO="sohambb/wifiproxy"
BRANCH="${WIFIPROXY_BRANCH:-main}"

say()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

[ "$EUID" -eq 0 ] || die "run with sudo, e.g.: curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | sudo bash"
USER_NAME="${WIFIPROXY_USER:-${SUDO_USER:-}}"
[ -n "$USER_NAME" ] && [ "$USER_NAME" != root ] || die "run with sudo from your normal user account (not as root directly)"
USER_HOME=$(getent passwd "$USER_NAME" | cut -d: -f6)
command -v systemctl >/dev/null || die "systemd is required"
command -v nmcli >/dev/null || die "NetworkManager is required (nmcli not found)"

# ---------- dependencies ----------
have_tray() {
  python3 -c 'import gi
for n in ("AyatanaAppIndicator3", "AppIndicator3"):
    try: gi.require_version(n, "0.1"); break
    except ValueError: pass
else: raise SystemExit(1)' 2>/dev/null
}
have_deps() {
  command -v nft >/dev/null && python3 -c 'import gi; gi.require_version("Gtk","3.0")' 2>/dev/null && have_tray
}
. /etc/os-release
family="$ID ${ID_LIKE:-}"
if have_deps; then
  say "Dependencies already installed"
  family=skip
else
  say "Installing dependencies for $PRETTY_NAME"
fi
case "$family" in
  skip) ;;
  *fedora*|*rhel*|*centos*)
    dnf install -y python3 python3-gobject gtk3 nftables polkit
    dnf install -y libayatana-appindicator-gtk3 || warn "tray library not installed; the app still works without a tray icon" ;;
  *debian*|*ubuntu*)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y python3 python3-gi gir1.2-gtk-3.0 nftables
    apt-get install -y gir1.2-ayatanaappindicator3-0.1 || warn "tray library not installed; the app still works without a tray icon" ;;
  *arch*)
    pacman -Sy --needed --noconfirm python python-gobject gtk3 nftables
    pacman -S --needed --noconfirm libayatana-appindicator || warn "tray library not installed; the app still works without a tray icon" ;;
  *suse*)
    zypper --non-interactive install python3 python3-gobject python3-gobject-Gdk typelib-1_0-Gtk-3_0 nftables
    zypper --non-interactive install typelib-1_0-AyatanaAppIndicator3-0_1 || warn "tray library not installed; the app still works without a tray icon" ;;
  *)
    warn "unknown distro '$ID': install python3, PyGObject with GTK 3, and nftables yourself" ;;
esac
command -v nft >/dev/null || die "nftables (nft) is missing"
python3 -c 'import gi; gi.require_version("Gtk","3.0")' 2>/dev/null || die "GTK 3 Python bindings (PyGObject) are missing"

# ---------- source ----------
SRC=""
here=$(dirname "$(readlink -f "${BASH_SOURCE[0]:-}" 2>/dev/null || echo /nonexistent)")
if [ -f "$here/libexec/apply.py" ]; then
  SRC="$here"
else
  command -v curl >/dev/null || die "curl is required"
  TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
  say "Downloading $REPO ($BRANCH)"
  curl -fsSL "https://github.com/$REPO/archive/refs/heads/$BRANCH.tar.gz" | tar -xz -C "$TMP" --strip-components=1
  SRC="$TMP"
fi

# ---------- install ----------
say "Installing files"
systemctl stop wifiproxy.path wifiproxy-relay.service 2>/dev/null || true
install -D -m 755 "$SRC/libexec/apply.py"  /usr/local/libexec/wifiproxy/apply.py
install -D -m 755 "$SRC/libexec/relay.py"  /usr/local/libexec/wifiproxy/relay.py
install -D -m 755 "$SRC/bin/wifiproxy-gui" /usr/local/bin/wifiproxy-gui
install -D -m 755 "$SRC/uninstall.sh"      /usr/local/libexec/wifiproxy/uninstall.sh
install -m 644 "$SRC"/systemd/wifiproxy-relay.service "$SRC"/systemd/wifiproxy-apply.service \
               "$SRC"/systemd/wifiproxy.path /etc/systemd/system/
install -D -m 755 "$SRC/nm-dispatcher/90-wifiproxy" /etc/NetworkManager/dispatcher.d/90-wifiproxy
install -D -m 644 "$SRC/share/wifiproxy.desktop" /usr/local/share/applications/wifiproxy.desktop

# Profiles: owned by you so the app can edit them without a password.
install -d -m 755 /etc/wifiproxy
if [ ! -s /etc/wifiproxy/profiles.json ]; then
  echo '{ "profiles": [] }' > /etc/wifiproxy/profiles.json
fi
chown "$USER_NAME":root /etc/wifiproxy/profiles.json
chmod 644 /etc/wifiproxy/profiles.json

# Tray icon at login for this user.
install -D -m 644 -o "$USER_NAME" -g "$(id -gn "$USER_NAME")" \
  "$SRC/share/wifiproxy-autostart.desktop" "$USER_HOME/.config/autostart/wifiproxy.desktop"

if command -v restorecon >/dev/null; then
  restorecon -R /usr/local/libexec/wifiproxy /usr/local/bin/wifiproxy-gui /etc/systemd/system/wifiproxy* \
    /etc/NetworkManager/dispatcher.d/90-wifiproxy /etc/wifiproxy /usr/local/share/applications/wifiproxy.desktop || true
fi
command -v update-desktop-database >/dev/null && update-desktop-database -q /usr/local/share/applications || true

# ---------- start ----------
say "Starting"
systemctl daemon-reload
systemctl enable --now wifiproxy.path
systemctl enable wifiproxy-apply.service
systemctl start wifiproxy-apply.service

echo
say "Done. Open \"Wi-Fi Proxy\" from your app menu and add a profile."
echo "    Uninstall: sudo /usr/local/libexec/wifiproxy/uninstall.sh"

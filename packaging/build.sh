#!/usr/bin/env bash
# Build the release files into dist/: AppImage, .deb, .rpm and SHA256SUMS.
# Needs: rpmbuild, dpkg-deb, rsvg-convert, curl. On Fedora: sudo dnf install rpm-build dpkg librsvg2-tools
#   or run in a container:  packaging/build.sh --container
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
VERSION=$(cat "$ROOT/VERSION")
DIST="$ROOT/dist"

if [ "${1:-}" = --container ]; then
  podman image exists wifiproxy-build || podman build -t wifiproxy-build -f "$ROOT/packaging/Containerfile" "$ROOT/packaging"
  exec podman run --rm -v "$ROOT:/src:Z" -w /src wifiproxy-build packaging/build.sh
fi

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
rm -rf "$DIST"; mkdir -p "$DIST"

# ---------- the installed file layout, shared by .deb and .rpm ----------
stage() {
  local d=$1
  install -D -m 755 "$ROOT/bin/wifiproxy-gui"      "$d/usr/local/bin/wifiproxy-gui"
  install -D -m 755 "$ROOT/libexec/apply.py"       "$d/usr/local/libexec/wifiproxy/apply.py"
  install -D -m 755 "$ROOT/libexec/relay.py"       "$d/usr/local/libexec/wifiproxy/relay.py"
  install -D -m 755 "$ROOT/libexec/setup.sh"       "$d/usr/local/libexec/wifiproxy/setup.sh"
  install -D -m 644 "$ROOT/share/wifiproxy.desktop" "$d/usr/local/share/applications/wifiproxy.desktop"
  install -D -m 644 "$ROOT/share/wifiproxy.svg"    "$d/usr/local/share/icons/hicolor/scalable/apps/wifiproxy.svg"
  install -D -m 644 "$ROOT/README.md"              "$d/usr/local/share/doc/wifiproxy/README.md"
  install -D -m 644 "$ROOT/LICENSE"                "$d/usr/local/share/doc/wifiproxy/LICENSE"
  install -D -m 644 -t "$d/etc/systemd/system" "$ROOT"/systemd/*
  install -D -m 755 "$ROOT/nm-dispatcher/90-wifiproxy" "$d/etc/NetworkManager/dispatcher.d/90-wifiproxy"
  install -D -m 644 "$ROOT/share/wifiproxy-autostart.desktop" "$d/etc/xdg/autostart/wifiproxy.desktop"
}

# ---------- .deb ----------
DEB="$WORK/deb"; stage "$DEB"; mkdir -p "$DEB/DEBIAN"
cat > "$DEB/DEBIAN/control" <<CTL
Package: wifiproxy
Version: $VERSION
Architecture: all
Maintainer: sohambb <129769951+sohambb@users.noreply.github.com>
Depends: python3, python3-gi, gir1.2-gtk-3.0, nftables, network-manager, systemd, pkexec | policykit-1
Recommends: gir1.2-ayatanaappindicator3-0.1
Section: net
Priority: optional
Homepage: https://github.com/sohambb/wifiproxy
Installed-Size: $(du -sk "$DEB" | cut -f1)
Description: Route all traffic through an HTTP proxy on chosen Wi-Fi networks
 Sends all TCP traffic through an HTTP proxy, transparently via nftables, but
 only while connected to the Wi-Fi networks you choose. Includes a GTK
 settings app and tray icon.
CTL
cat > "$DEB/DEBIAN/postinst" <<'SH'
#!/bin/sh
set -e
[ "$1" = configure ] && sh /usr/local/libexec/wifiproxy/setup.sh "${SUDO_USER:-}"
exit 0
SH
cat > "$DEB/DEBIAN/prerm" <<'SH'
#!/bin/sh
if [ "$1" = remove ]; then
  systemctl disable --now wifiproxy.path wifiproxy-apply.service >/dev/null 2>&1 || true
  systemctl stop wifiproxy-relay.service >/dev/null 2>&1 || true
  nft destroy table inet wifiproxy >/dev/null 2>&1 || true
fi
exit 0
SH
cat > "$DEB/DEBIAN/postrm" <<'SH'
#!/bin/sh
systemctl daemon-reload >/dev/null 2>&1 || true
[ "$1" = purge ] && rm -rf /etc/wifiproxy
exit 0
SH
chmod 755 "$DEB"/DEBIAN/post* "$DEB"/DEBIAN/prerm
dpkg-deb --root-owner-group -Zxz --build "$DEB" "$DIST/wifiproxy_${VERSION}_all.deb" >/dev/null

# ---------- .rpm ----------
RPMSTAGE="$WORK/rpmstage"; stage "$RPMSTAGE"
rpmbuild -bb --quiet --define "_topdir $WORK/rpmbuild" --define "version $VERSION" \
  --define "stage $RPMSTAGE" --define "dist %{nil}" "$ROOT/packaging/wifiproxy.spec"
cp "$WORK"/rpmbuild/RPMS/noarch/*.rpm "$DIST/wifiproxy-${VERSION}-1.noarch.rpm"

# ---------- AppImage ----------
TOOL="$ROOT/.cache/appimagetool-x86_64.AppImage"
if [ ! -x "$TOOL" ]; then
  mkdir -p "$(dirname "$TOOL")"
  curl -fsSL -o "$TOOL" https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage
  chmod +x "$TOOL"
fi
for ARCH in x86_64 aarch64; do
  RUNTIME="$ROOT/.cache/runtime-$ARCH"
  [ -s "$RUNTIME" ] || curl -fsSL -o "$RUNTIME" "https://github.com/AppImage/type2-runtime/releases/download/continuous/runtime-$ARCH"
  APP="$WORK/AppDir-$ARCH"
  install -D -m 755 "$ROOT/packaging/AppRun"       "$APP/AppRun"
  install -D -m 755 "$ROOT/bin/wifiproxy-gui"      "$APP/usr/bin/wifiproxy-gui"
  install -D -m 644 "$ROOT/share/wifiproxy.svg"    "$APP/usr/share/icons/hicolor/scalable/apps/wifiproxy.svg"
  install -D -m 644 "$ROOT/share/wifiproxy.desktop" "$APP/usr/share/applications/wifiproxy.desktop"
  # Full source tree, so the app can install the background service itself.
  mkdir -p "$APP/usr/share/wifiproxy"
  cp -a "$ROOT"/{install.sh,uninstall.sh,bin,libexec,systemd,nm-dispatcher,share,config,LICENSE,README.md} \
        "$APP/usr/share/wifiproxy/"
  cp "$ROOT/share/wifiproxy.desktop" "$ROOT/share/wifiproxy.svg" "$APP/"
  rsvg-convert -w 256 -h 256 "$ROOT/share/wifiproxy.svg" -o "$APP/.DirIcon"
  ARCH=$ARCH "$TOOL" --appimage-extract-and-run --no-appstream --runtime-file "$RUNTIME" "$APP" \
    "$DIST/Wi-Fi_Proxy-${VERSION}-${ARCH}.AppImage" >/dev/null 2>"$WORK/appimagetool.log" \
    || { cat "$WORK/appimagetool.log"; exit 1; }
done

( cd "$DIST" && sha256sum -- * > SHA256SUMS )
ls -l "$DIST"

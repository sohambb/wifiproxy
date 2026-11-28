Name:           wifiproxy
Version:        %{version}
Release:        1%{?dist}
Summary:        Route all traffic through an HTTP proxy on chosen Wi-Fi networks
License:        MIT
URL:            https://github.com/sohambb/wifiproxy
BuildArch:      noarch
Requires:       python3 python3-gobject gtk3 nftables NetworkManager polkit systemd
Recommends:     libayatana-appindicator-gtk3

%description
Sends all TCP traffic through an HTTP proxy, transparently via nftables, but only
while connected to the Wi-Fi networks you choose. Includes a GTK settings app
and tray icon.

%install
cp -a %{stage}/. %{buildroot}/

%post
sh /usr/local/libexec/wifiproxy/setup.sh "${SUDO_USER:-}" || :

%preun
if [ "$1" -eq 0 ]; then
  systemctl disable --now wifiproxy.path wifiproxy-apply.service >/dev/null 2>&1 || :
  systemctl stop wifiproxy-relay.service >/dev/null 2>&1 || :
  nft destroy table inet wifiproxy >/dev/null 2>&1 || :
fi

%postun
systemctl daemon-reload >/dev/null 2>&1 || :

%files
/usr/local/bin/wifiproxy-gui
/usr/local/libexec/wifiproxy
/usr/local/share/applications/wifiproxy.desktop
/usr/local/share/icons/hicolor/scalable/apps/wifiproxy.svg
/usr/local/share/doc/wifiproxy
/etc/systemd/system/wifiproxy-apply.service
/etc/systemd/system/wifiproxy-relay.service
/etc/systemd/system/wifiproxy.path
/etc/NetworkManager/dispatcher.d/90-wifiproxy
/etc/xdg/autostart/wifiproxy.desktop

%changelog
* Sat Nov 28 2026 sohambb - 1.0.0-1
- First release

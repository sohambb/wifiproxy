# Wi-Fi Proxy

Send **all** of your Linux system's TCP traffic through an HTTP proxy, but only
while you're connected to the Wi-Fi networks you choose. Everywhere else, the
proxy is completely off.

Useful on networks (campuses, offices) where the internet only works through an
HTTP proxy, and where setting `http_proxy` only fixes browsers. Apps don't need
any proxy settings: traffic is redirected transparently with nftables.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/sohambb/wifiproxy/main/install.sh | sudo bash
```

Then open **Wi-Fi Proxy** from your app menu, click **+** (Add network), and enter the
Wi-Fi name, proxy IP and port. Changes apply immediately, with no password.

Requires systemd and NetworkManager. The installer handles dependencies on
Fedora/RHEL, Debian/Ubuntu, Arch and openSUSE. Run it again to upgrade; your
profiles are kept.

### Other ways to install

From the [latest release](https://github.com/sohambb/wifiproxy/releases/latest):

- **Fedora/RHEL:** `sudo dnf install ./wifiproxy-*.noarch.rpm`
- **Debian/Ubuntu:** `sudo apt install ./wifiproxy_*_all.deb`
- **AppImage:** `chmod +x Wi-Fi_Proxy-*.AppImage` and run it. The proxy itself
  is a system service, so on first run the app offers to install it (it asks
  for your password once). The AppImage uses your system's Python 3 and GTK 3.

With the .rpm or .deb, if the app says your account can't edit the network
list, click **Allow** once.

## Uninstall

```sh
sudo /usr/local/libexec/wifiproxy/uninstall.sh          # keeps profiles
sudo /usr/local/libexec/wifiproxy/uninstall.sh --purge  # deletes them too
```

If you installed the .rpm or .deb, remove it with `sudo dnf remove wifiproxy`
or `sudo apt remove wifiproxy` instead.

## How it works

- **`wifiproxy-apply.service`** runs on every Wi-Fi change (NetworkManager
  dispatcher), at boot, and whenever `/etc/wifiproxy/profiles.json` changes. It
  turns the proxy on if the current Wi-Fi has an enabled profile, else off.
- **On:** nftables redirects outgoing TCP to a small local relay
  (`wifiproxy-relay.service`), which tunnels it through the proxy with HTTP
  `CONNECT`. Port 80 is forwarded as a normal proxy request instead, since many
  proxies refuse `CONNECT` to port 80. Loopback, private/LAN ranges, and VPN
  interfaces (`tun*`, `wg*`) are never redirected.
- **Off:** the nftables table is deleted and the relay is stopped.

Status: `systemctl status wifiproxy-apply wifiproxy-relay`, or
`journalctl -t wifiproxy`.

## Limitations

- **UDP can't go through an HTTP proxy.** While a profile is active, outgoing
  UDP (except DNS and DHCP) and IPv6 TCP are rejected so apps fall back quickly
  to TCP/IPv4. Games and calls that need UDP need a VPN that runs over TCP.
- The proxy must be given as an **IPv4 address**, and must not need a password.
- For plain-HTTP (port 80) traffic, the proxy is told the destination from the
  request's `Host` header, which the client controls.
- The tray icon needs a desktop with StatusNotifier/AppIndicator support (KDE
  works out of the box; GNOME needs the AppIndicator extension). Without it,
  just open the app from the menu.

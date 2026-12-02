#!/bin/sh
# One-click DNS AdBlock (LuCI + dnsmasq) installer for ZTE ZXHN G1612 (OpenWrt 6.18.55)
# Copy this adblock-bundle/ directory to /tmp/adblock-bundle on the router and run:
#   sh /tmp/adblock-bundle/install_adblock.sh
set -eu

DIR=$(cd "$(dirname "$0")" && pwd)

echo "[1/3] Installing LuCI DNS AdBlock views, menu, ACL, and RPC backend..."
cp -a "$DIR/files/." /

echo "[2/3] Initializing dnsmasq adblock rule files (world-readable 0644)..."
touch /etc/dnsmasq-ad.conf /etc/dnsmasq-ad.user /etc/dnsmasq-ad.white
chmod 644 /etc/dnsmasq-ad.conf /etc/dnsmasq-ad.user /etc/dnsmasq-ad.white

if ! grep -q "conf-file=/etc/dnsmasq-ad.conf" /etc/dnsmasq.conf 2>/dev/null; then
  echo "conf-file=/etc/dnsmasq-ad.conf" >> /etc/dnsmasq.conf
fi

# Ensure dnsmasq does not fail inside ujail when reading /etc/dnsmasq-ad.conf
sed -i -E 's/^([[:space:]]*)(procd_add_jail|procd_set_param capabilities|procd_set_param no_new_privs)/\1# \2/' /etc/init.d/dnsmasq

echo "[3/3] Refreshing LuCI cache and restarting rpcd / dnsmasq / uhttpd..."
rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/
/etc/init.d/rpcd restart
/etc/init.d/dnsmasq restart
/etc/init.d/uhttpd restart
sync
echo "=== DNS ADBLOCK INSTALL COMPLETE ==="

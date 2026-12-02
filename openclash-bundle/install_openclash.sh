#!/bin/sh
# One-click OpenClash + Mihomo (ARMv5 soft-float) installer for ZTE ZXHN G1612 (OpenWrt 6.18.55)
# Prerequisites:
#   1. Flash firmware/g1612-slot1-flash-v6-openclash.bin to owrt_kernel (mtd6) and cold-boot.
#   2. Enable 48MB plugin_data extroot (/overlay >= 38 MB).
#   3. Copy this entire openclash-bundle/ directory to /tmp/openclash-bundle on the router and run:
#        sh /tmp/openclash-bundle/install_openclash.sh
set -eu

DIR=$(cd "$(dirname "$0")" && pwd)
KVER="6.18.55"

echo "[1/7] Installing 12 prebuilt OpenClash kernel modules for Linux $KVER..."
mkdir -p "/lib/modules/$KVER" /etc/modules.d
cp -f "$DIR"/kmods/*.ko "/lib/modules/$KVER/"

cat << 'EOF' > /etc/modules.d/30-tun
tun
EOF
cat << 'EOF' > /etc/modules.d/30-inet-diag
inet_diag
tcp_diag
udp_diag
raw_diag
EOF
cat << 'EOF' > /etc/modules.d/35-nf-conntrack-netlink
nf_conntrack_netlink
EOF
cat << 'EOF' > /etc/modules.d/37-nft-socket
nf_socket_ipv4
nf_socket_ipv6
nft_socket
EOF
cat << 'EOF' > /etc/modules.d/37-nft-tproxy
nf_tproxy_ipv4
nf_tproxy_ipv6
nft_tproxy
EOF

for m in tun inet_diag tcp_diag udp_diag raw_diag nf_conntrack_netlink \
         nf_socket_ipv4 nf_socket_ipv6 nft_socket \
         nf_tproxy_ipv4 nf_tproxy_ipv6 nft_tproxy; do
  insmod "/lib/modules/$KVER/$m.ko" 2>/dev/null || true
done
test -c /dev/net/tun || { echo "ERROR: /dev/net/tun missing! Did you flash v6-openclash kernel?"; exit 1; }

echo "[2/7] Fixing apk feeds and registering local kmod/libc virtual provides..."
for f in /etc/apk/repositories.d/*.list; do
  [ -f "$f" ] && sed -i 's|^https://downloads.openwrt.org/snapshots/targets/sanechips/|# https://downloads.openwrt.org/snapshots/targets/sanechips/|' "$f"
done

if ! grep -q "kmod-tun=6.18.55-r1" /lib/apk/db/installed; then
  sed -i 's|^p:kernel-any$|p:kernel-any kmod-tun=6.18.55-r1 kmod-nft-tproxy=6.18.55-r1 kmod-nft-socket=6.18.55-r1 kmod-inet-diag=6.18.55-r1 kmod-nf-conntrack-netlink=6.18.55-r1|' /lib/apk/db/installed
fi
if ! grep -q "libpthread=1.2.6-r5" /lib/apk/db/installed; then
  sed -i 's|^p:libc-any$|p:libc-any libpthread=1.2.6-r5 librt=1.2.6-r5|' /lib/apk/db/installed
fi

echo "[3/7] Replacing dnsmasq with dnsmasq-full and fixing ujail capability issue..."
echo "nameserver 223.5.5.5" > /etc/resolv.conf
apk update
apk del --no-cache dnsmasq 2>/dev/null || true
apk add --no-cache dnsmasq-full
# Disable ujail in dnsmasq init script to prevent CAP_SETUID/CAP_DAC_OVERRIDE crash loop
sed -i -E 's/^([[:space:]]*)(procd_add_jail|procd_set_param capabilities|procd_set_param no_new_privs)/\1# \2/' /etc/init.d/dnsmasq
/etc/init.d/dnsmasq enable
/etc/init.d/dnsmasq restart

echo "[4/7] Installing luci-app-openclash..."
apk add --no-cache --allow-untrusted "$DIR/luci-app-openclash-0.48.002.apk"

echo "[5/7] Aligning ucode, rpcd, netifd, and wpad ABI (fixes LuCI Lua runtime, RPCError & Wi-Fi)..."
UPG_PKGS=$(apk list -I 2>/dev/null | awk '/^(ucode|rpcd|netifd|hostapd-common)/{sub(/-[0-9].*/,"",$1); print $1}')
apk upgrade --no-cache $UPG_PKGS
apk add --no-cache --upgrade wpad-basic-mbedtls

echo "[6/7] Freeing duplicate UI and deploying soft-float Mihomo core with SHA-256 readback verify..."
rm -f /usr/bin/.apk.* /usr/sbin/.apk.*
rm -rf /usr/share/openclash/ui/metacubexd
ln -sfn /usr/share/openclash/ui/zashboard /usr/share/openclash/ui/metacubexd
mkdir -p /etc/openclash/core

EXP_SHA=$(sha256sum "$DIR/clash_meta" | cut -d' ' -f1)
OK=0
for try in 1 2 3; do
  # Delete first so UBIFS copy-on-write allocates fresh space cleanly
  rm -f /etc/openclash/core/clash_meta
  sync
  # Use 64K fsync chunks to avoid UBIFS LEB-boundary wbuf corruption on large incompressible files
  dd if="$DIR/clash_meta" of=/etc/openclash/core/clash_meta bs=64k conv=fsync 2>/dev/null
  chmod +x /etc/openclash/core/clash_meta
  sync
  sleep 1
  echo 3 > /proc/sys/vm/drop_caches
  GOT_SHA=$(sha256sum /etc/openclash/core/clash_meta | cut -d' ' -f1)
  echo "  clash_meta readback try $try: $GOT_SHA"
  if [ "$GOT_SHA" = "$EXP_SHA" ]; then
    OK=1
    break
  fi
done
test "$OK" = "1" || { echo "ERROR: clash_meta SHA-256 readback mismatch!"; exit 1; }
/etc/openclash/core/clash_meta -v

echo "[7/7] Pre-configuring domestic default DNS + private-LAN port 9090 access..."
uci set openclash.config.append_default_dns='1'
uci set openclash.config.append_wan_dns='1'
uci set openclash.config.enable_custom_dns='1'
if ! uci show openclash | grep -q "223.5.5.5"; then
  uci add openclash dns_servers >/dev/null
  uci set openclash.@dns_servers[-1].enabled='1'
  uci set openclash.@dns_servers[-1].group='nameserver'
  uci set openclash.@dns_servers[-1].type='udp'
  uci set openclash.@dns_servers[-1].ip='223.5.5.5'
  uci set openclash.@dns_servers[-1].port='53'
  uci set openclash.@dns_servers[-1].default_nameserver='1'

  uci add openclash dns_servers >/dev/null
  uci set openclash.@dns_servers[-1].enabled='1'
  uci set openclash.@dns_servers[-1].group='nameserver'
  uci set openclash.@dns_servers[-1].type='udp'
  uci set openclash.@dns_servers[-1].ip='119.29.29.29'
  uci set openclash.@dns_servers[-1].port='53'
  uci set openclash.@dns_servers[-1].default_nameserver='1'

  uci add openclash dns_servers >/dev/null
  uci set openclash.@dns_servers[-1].enabled='1'
  uci set openclash.@dns_servers[-1].group='fallback'
  uci set openclash.@dns_servers[-1].type='https'
  uci set openclash.@dns_servers[-1].ip='dns.alidns.com/dns-query'
  uci set openclash.@dns_servers[-1].port='443'
fi
uci commit openclash

if ! uci show firewall | grep -q "Allow-OpenClash-UI"; then
  uci add firewall rule >/dev/null
  uci set firewall.@rule[-1].name='Allow-OpenClash-UI'
  uci set firewall.@rule[-1].src='wan'
  uci set firewall.@rule[-1].src_ip='192.168.0.0/16'
  uci set firewall.@rule[-1].proto='tcp'
  uci set firewall.@rule[-1].dest_port='9090'
  uci set firewall.@rule[-1].target='ACCEPT'
  uci commit firewall
  fw4 reload
fi

rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/
/etc/init.d/rpcd restart
/etc/init.d/uhttpd restart
sync
echo "=== OPENCLASH INSTALL COMPLETE ==="
df -h / /overlay

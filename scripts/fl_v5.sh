#!/bin/sh
set -e
wget -O /tmp/r.sq ${HTTP_SERVER:-http://192.168.1.100:18085}/g1612-root-v5-acp-idm.squashfs
test "$(sha256sum /tmp/r.sq | cut -d' ' -f1)" = "19471d242de1ab1755b9e0e9e5d44227c666c50870356a66f61f832c96bfe93e"
[ -e /dev/ubi0 ] && ubidetach /dev/ubi_ctrl -d 0 || true
ubiformat /dev/mtd7 -y -q
ubiattach /dev/ubi_ctrl -d 0 -m 7
ubimkvol /dev/ubi0 -n 0 -N rootfs -t static -s 7049216
ok=0
for t in 1 2 3; do
  ubiupdatevol /dev/ubi0_0 /tmp/r.sq
  sync
  echo 3 > /proc/sys/vm/drop_caches
  g=$(sha256sum /dev/ubi0_0 | cut -d' ' -f1)
  echo "TRY_$t=$g"
  if [ "$g" = "19471d242de1ab1755b9e0e9e5d44227c666c50870356a66f61f832c96bfe93e" ]; then
    ok=1
    break
  fi
done
test "$ok" = "1"
ubimkvol /dev/ubi0 -n 1 -N rootfs_data -m
ubidetach /dev/ubi_ctrl -d 0
sync
echo "V5_ROOTFS_VERIFIED"

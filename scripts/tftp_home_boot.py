#!/usr/bin/env python3
"""Home-router Wi-Fi + Serial U-Boot TFTP cold-booter for ZTE ZXHN G1612."""
import os, sys, socket, struct, threading, time, serial, subprocess

IMG_DIR = os.environ.get("IMG_DIR", os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "firmware")))
IMG_FILE = os.path.basename(sys.argv[1]) if len(sys.argv) > 1 else "g1612_ffe_smp.bin"
HOST_IP = os.environ.get("HOST_IP", "192.168.1.100")
TARGET_IP = os.environ.get("TARGET_IP", "192.168.1.250")
GATEWAY_IP = os.environ.get("GATEWAY_IP", "192.168.1.1")
SERIAL_DEV = "/dev/ttyACM0"
STOP = threading.Event()


def tftp_server():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind((HOST_IP, 69))
    sock.settimeout(0.5)
    print(f"[TFTP] Listening on {HOST_IP}:69 (serving {IMG_DIR})", flush=True)
    while not STOP.is_set():
        try:
            pkt, addr = sock.recvfrom(1500)
        except socket.timeout:
            continue
        if len(pkt) < 4 or struct.unpack("!H", pkt[:2])[0] != 1:
            continue
        parts = pkt[2:].split(b"\x00")
        fname = parts[0].decode("ascii", "ignore")
        blksize = 512
        for i in range(2, len(parts) - 1, 2):
            if parts[i].lower() == b"blksize":
                blksize = int(parts[i + 1])
        path = os.path.join(IMG_DIR, os.path.basename(fname))
        print(f"[TFTP] RRQ {fname} (blksize={blksize}) from {addr}", flush=True)
        if not os.path.exists(path):
            sock.sendto(struct.pack("!HH", 5, 1) + b"Not found\x00", addr)
            continue
        data = open(path, "rb").read()
        ts = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        ts.settimeout(2.0)
        if blksize != 512:
            oack = struct.pack("!H", 6) + b"blksize\x00" + str(blksize).encode() + b"\x00"
            ts.sendto(oack, addr)
            try:
                ts.recvfrom(512)
            except socket.timeout:
                pass
        blk, off = 1, 0
        while True:
            chunk = data[off:off + blksize]
            dpkt = struct.pack("!HH", 3, blk & 0xffff) + chunk
            for _ in range(8):
                ts.sendto(dpkt, addr)
                try:
                    ack, _ = ts.recvfrom(512)
                    if len(ack) >= 4 and struct.unpack("!HH", ack[:4]) == (4, blk & 0xffff):
                        break
                except socket.timeout:
                    continue
            if len(chunk) < blksize:
                break
            off += blksize
            blk += 1
        ts.close()
        print(f"[TFTP] Sent {len(data)} bytes OK!", flush=True)
    sock.close()


def main():
    threading.Thread(target=tftp_server, daemon=True).start()
    s = serial.Serial(SERIAL_DEV, 115200, timeout=0.05)

    print(f"[*] Watching {SERIAL_DEV} for U-Boot (please power-cycle G1612 now)...", flush=True)
    buf = b""
    caught = False
    t0 = time.time()
    while time.time() - t0 < 180:
        try:
            d = s.read(1024)
        except serial.SerialException:
            try:
                s.close()
            except Exception:
                pass
            time.sleep(0.3)
            try:
                s = serial.Serial(SERIAL_DEV, 115200, timeout=0.05)
            except Exception:
                pass
            continue
        if d:
            buf += d
            if not caught and (b"Hit any key" in buf or b"Hit 1 to upgrade" in buf or b"autoboot" in buf):
                for _ in range(15):
                    s.write(b"\r\n")
                    time.sleep(0.03)
                caught = True
                time.sleep(0.4)
                s.read(8192)
                print("[*] Caught U-Boot => prompt!", flush=True)
                break
    if not caught:
        print("[!] Timeout waiting for U-Boot!", flush=True)
        STOP.set()
        s.close()
        sys.exit(1)

    def ucmd(cmd, wait=0.4):
        s.write((cmd + "\r\n").encode())
        time.sleep(wait)
        out = s.read(8192).decode("utf-8", "replace")
        print(out, end="", flush=True)
        return out

    ucmd("mw.l 0x00800628 0", 0.3)
    ucmd("watchdog disable", 0.3)
    ucmd(f"setenv ipaddr {TARGET_IP}", 0.3)
    ucmd(f"setenv serverip {HOST_IP}", 0.3)
    ucmd("setenv bootargs console=ttyS0,115200n8", 0.3)

    tbuf = ""
    for attempt in range(3):
        if attempt > 0:
            s.write(b"\x03\r\n")
            time.sleep(0.5)
            s.read(4096)
            print(f"\n[*] Retrying TFTP (attempt {attempt + 1})...", flush=True)
        else:
            time.sleep(2.5)
        tbuf = ucmd(f"tftp 0x42000000 {IMG_FILE}", 0.5)
        t1 = time.time()
        while time.time() - t1 < 35 and "=>" not in tbuf:
            d = s.read(4096).decode("utf-8", "replace")
            if d:
                print(d, end="", flush=True)
                tbuf += d
        if "Bytes transferred" in tbuf:
            break

    if "Bytes transferred" not in tbuf:
        print("\n[!] TFTP failed!", flush=True)
        STOP.set()
        s.close()
        sys.exit(1)

    print(f"\n[*] Booting {IMG_FILE} via bootz 0x42000000...", flush=True)
    s.write(b"bootz 0x42000000\r\n")

    log = open("/tmp/g1612_initramfs_boot.log", "w")
    full = ""
    t2 = time.time()
    shell_ready = False
    while time.time() - t2 < 60:
        d = s.read(4096).decode("utf-8", "replace")
        if d:
            log.write(d)
            log.flush()
            full += d
            if "procd: - init complete -" in full or "Please press Enter to activate this console" in full:
                shell_ready = True
                break

    if not shell_ready:
        print("[!] Timed out waiting for OpenWrt serial shell!", flush=True)
        log.close()
        STOP.set()
        s.close()
        sys.exit(1)

    print(f"[*] OpenWrt console ready at +{time.time() - t2:.1f}s! Waiting 8s for uci-defaults, then setting LAN {TARGET_IP}...", flush=True)
    time.sleep(8)
    s.write(b"\r\n")
    time.sleep(0.5)
    cfg_cmd = (
        f"/etc/init.d/dnsmasq stop; "
        f"uci set dhcp.lan.ignore='1'; uci commit dhcp; "
        f"uci set network.lan.ipaddr='{TARGET_IP}'; "
        f"uci set network.lan.gateway='{GATEWAY_IP}'; "
        f"uci set network.lan.dns='{GATEWAY_IP}'; "
        f"uci commit network; "
        f"/etc/init.d/network reload; sleep 4; ping -c 2 -W 1 {HOST_IP}\r\n"
    )
    s.write(cfg_cmd.encode())
    time.sleep(9)
    log.write(s.read(8192).decode("utf-8", "replace"))
    log.flush()

    up = False
    for _ in range(20):
        p = subprocess.run(["ping", "-c", "1", "-W", "1", TARGET_IP], capture_output=True)
        if p.returncode == 0:
            print(f">>> Initramfs OpenWrt UP at {TARGET_IP} (total +{time.time() - t2:.1f}s)! <<<", flush=True)
            up = True
            break
        time.sleep(1)

    log.close()
    STOP.set()
    s.close()
    sys.exit(0 if up else 1)


if __name__ == "__main__":
    main()

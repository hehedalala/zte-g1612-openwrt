#!/usr/bin/env python3
"""Boot the G1612 OpenWrt image installed in NAND slot 1."""

import re
import sys
import time

import serial

SERIAL_DEVICE = '/dev/ttyACM0'
SLOT1_OFFSET = '0x3980000'
LOAD_ADDRESS = '0x42000000'
PROMPT = rb'(?m)^=> ?(?:\r?$|\s)'


def read_until(port, pattern, timeout):
    deadline = time.monotonic() + timeout
    output = bytearray()
    while time.monotonic() < deadline:
        data = port.read(4096)
        if not data:
            continue
        output.extend(data)
        sys.stdout.buffer.write(data)
        sys.stdout.buffer.flush()
        if re.search(pattern, output):
            return bytes(output)
    raise RuntimeError('Timed out waiting for the G1612 serial console')


def command(port, value, timeout=5):
    port.reset_input_buffer()
    port.write((value + '\r').encode())
    return read_until(port, PROMPT, timeout)


def main():
    with serial.Serial(SERIAL_DEVICE, 115200, timeout=0.15, exclusive=True) as port:
        print('Watching for U-Boot. Restart the G1612 from its web interface if it is in stock firmware.', flush=True)
        port.write(b'\r\nreboot\r\n')
        read_until(port, rb'(?i)hit any key|stop autoboot', 120)
        for _ in range(12):
            port.write(b'\r')
            time.sleep(0.03)
        time.sleep(0.25)

        reply = command(port, 'echo G1612_UBOOT_READY')
        if not re.search(rb'(?m)^G1612_UBOOT_READY\r?$', reply):
            raise RuntimeError('U-Boot did not acknowledge the serial command')

        command(port, 'mw.l 0x00800628 0')
        command(port, 'watchdog disable')
        reply = command(port, f'nand read {LOAD_ADDRESS} {SLOT1_OFFSET} 0x400000', 20)
        if not re.search(rb'4194304 bytes read', reply):
            raise RuntimeError('Reading the OpenWrt kernel from slot 1 failed')

        port.write(f'bootz {LOAD_ADDRESS}\r'.encode())
        read_until(port, rb'Please press Ente|procd: - init -', 50)
        print('OpenWrt started from NAND slot 1.', flush=True)


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, serial.SerialException) as error:
        sys.exit(str(error))

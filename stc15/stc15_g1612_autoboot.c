/*
 * ZTE ZXHN G1612 OpenWrt Auto-Cold-Boot Helper for STC15W408AS-35I-SOP20
 *
 * Compiler : Keil C51 (or SDCC with minor SFR header tweak)
 * Clock    : Internal IRC 11.0592 MHz (select 11.0592MHz in STC-ISP!)
 * UART1    : 115200 bps, 8N1 (P3.0 = RxD -> G1612 TX, P3.1 = TxD -> G1612 RX)
 * Power    : VCC (Pin 8) -> G1612 3.3V, GND (Pin 10) -> G1612 GND
 *            (Add a 0.1uF 104 decoupling capacitor across Pin 8 and Pin 10)
 *
 * Behavior :
 *   1. On power-up, listens on P3.0 (115200 8N1) for U-Boot "any key" prompt.
 *   2. Interrupts autoboot, disables ARM TWD watchdog, loads OpenWrt kernel
 *      from NAND slot 1 (0x3980000, 4 MiB) to 0x42000000, and runs bootz.
 *   3. Switches P3.0/P3.1 to high-impedance input and enters Power-Down sleep
 *      so it never interferes with OpenWrt or an external USB-TTL adapter.
 */

#include <reg51.h>
#include <intrins.h>

/* STC15W408AS special function registers */
sfr AUXR  = 0x8E;
sfr T2H   = 0xD6;
sfr T2L   = 0xD7;
sfr P3M1  = 0xB1;
sfr P3M0  = 0xB2;

/* ~1 ms busy-wait delay at 11.0592 MHz (STC15 1T core) */
static void delay_ms(unsigned int ms)
{
    unsigned int i, j;
    for (i = 0; i < ms; i++) {
        for (j = 0; j < 915; j++) {
            _nop_();
        }
    }
}

static void uart_init_115200(void)
{
    /* P3.0 input, P3.1 quasi-bidirectional */
    P3M1 &= ~0x03;
    P3M0 &= ~0x03;

    SCON = 0x50;        /* 8-bit UART, REN = 1 */
    AUXR |= 0x04;       /* T2x12 = 1 (Timer 2 in 1T mode) */
    AUXR |= 0x01;       /* S1ST2 = 1 (UART1 uses Timer 2) */
    T2L  = 0xE8;        /* 65536 - (11059200 / 4 / 115200) = 0xFFE8 (0% error) */
    T2H  = 0xFF;
    AUXR |= 0x10;       /* T2R = 1 (start Timer 2) */
    RI   = 0;
    TI   = 0;
}

static void uart_send_byte(unsigned char c)
{
    SBUF = c;
    while (!TI);
    TI = 0;
}

static void uart_send_str(const char *s)
{
    while (*s) {
        uart_send_byte((unsigned char)(*s++));
    }
}

static void release_uart_and_sleep(void)
{
    SCON = 0x00;        /* Disable UART */
    AUXR &= ~0x10;      /* Stop Timer 2 */
    P3M1 |= 0x03;       /* P3.0 & P3.1 -> High-Z input (floating) */
    P3M0 &= ~0x03;
    while (1) {
        PCON |= 0x02;   /* Power-Down sleep (<1 uA) until next power cycle */
        _nop_();
        _nop_();
    }
}

/* Match "any key" in incoming U-Boot banner, with ~20s timeout */
static bit wait_for_uboot_prompt(void)
{
    static const char code target[] = "any key";
    unsigned char idx = 0;
    unsigned long timeout = 0;

    /* ~20 seconds timeout at 11.0592 MHz */
    while (timeout < 3000000UL) {
        if (RI) {
            unsigned char c = SBUF;
            RI = 0;
            if (c == (unsigned char)target[idx]) {
                idx++;
                if (target[idx] == '\0') {
                    return 1;
                }
            } else {
                idx = (c == (unsigned char)target[0]) ? 1 : 0;
            }
        }
        timeout++;
    }
    return 0;
}

void main(void)
{
    unsigned char i;

    uart_init_115200();

    if (!wait_for_uboot_prompt()) {
        release_uart_and_sleep();
    }

    /* Interrupt U-Boot autoboot reliably */
    for (i = 0; i < 12; i++) {
        uart_send_byte('\r');
        delay_ms(30);
    }
    delay_ms(300);

    /* Disable ARM TWD hardware watchdog and U-Boot watchdog */
    uart_send_str("mw.l 0x00800628 0\r");
    delay_ms(250);

    uart_send_str("watchdog disable\r");
    delay_ms(250);

    /* Load OpenWrt kernel + DTB from NAND slot 1 (0x3980000, 4 MiB) */
    uart_send_str("nand read 0x42000000 0x3980000 0x400000\r");
    delay_ms(2500);

    /* Boot OpenWrt */
    uart_send_str("bootz 0x42000000\r");
    delay_ms(100);

    /* Float TX/RX and sleep until next power-cycle */
    release_uart_and_sleep();
}

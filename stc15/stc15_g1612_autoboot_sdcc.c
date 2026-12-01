/*
 * ZTE ZXHN G1612 OpenWrt Auto-Cold-Boot Helper for STC15W408AS-35I-SOP20 (SDCC)
 * v2: Push-pull TX during command injection + wait for "bytes read: OK" after
 *     nand read (eliminating fixed-delay race before bootz).
 *
 * Build    : sdcc -mmcs51 stc15_g1612_autoboot_sdcc.c
 *            packihx stc15_g1612_autoboot_sdcc.ihx > stc15_g1612_autoboot.hex
 * Flash    : STC-ISP / stcgal with Internal IRC = 11.0592 MHz (115200 8N1)
 */

#include <stdint.h>

__sfr __at(0x87) PCON;
__sfr __at(0x8E) AUXR;
__sfr __at(0x97) CLK_DIV;
__sfr __at(0x98) SCON;
__sfr __at(0x99) SBUF;
__sfr __at(0xA2) P_SW1;
__sfr __at(0xB1) P3M1;
__sfr __at(0xB2) P3M0;
__sfr __at(0xD6) T2H;
__sfr __at(0xD7) T2L;

__sbit __at(0x98) RI;
__sbit __at(0x99) TI;

static void nop_wait(void)
{
    __asm
        nop
    __endasm;
}

/* ~1 ms busy-wait delay at 11.0592 MHz (STC15 1T core) */
static void delay_ms(uint16_t ms)
{
    uint16_t i, j;
    for (i = 0; i < ms; i++) {
        for (j = 0; j < 915; j++) {
            nop_wait();
        }
    }
}

static void uart_init_115200(void)
{
    /* Ensure system clock /1 and UART1 mapped to P3.0/P3.1 */
    CLK_DIV = 0x00;
    P_SW1 &= 0x3F;

    /* P3.0 (RxD): quasi-bidirectional input; P3.1 (TxD): push-pull output */
    P3M1 &= (uint8_t)~0x03;
    P3M0 = (P3M0 & (uint8_t)~0x01) | 0x02;

    SCON = 0x50;        /* 8-bit UART, REN = 1 */
    AUXR = 0x05;        /* T2x12 = 1 (1T), S1ST2 = 1 (UART1 uses Timer 2), T2R = 0 */
    T2L  = 0xE8;        /* 65536 - (11059200 / 4 / 115200) = 0xFFE8 (0% error) */
    T2H  = 0xFF;
    AUXR = 0x15;        /* T2R = 1 (start Timer 2) */
    RI   = 0;
    TI   = 0;
}

static void uart_send_byte(uint8_t c)
{
    SBUF = c;
    while (!TI);
    TI = 0;
}

static void uart_send_str(const char *s)
{
    while (*s) {
        uart_send_byte((uint8_t)(*s++));
    }
}

static void release_uart_and_sleep(void)
{
    SCON = 0x00;        /* Disable UART */
    AUXR &= (uint8_t)~0x10; /* Stop Timer 2 */
    P3M1 |= 0x03;       /* P3.0 & P3.1 -> High-Z input (floating) */
    P3M0 &= (uint8_t)~0x03;
    while (1) {
        PCON |= 0x02;   /* Power-Down sleep (<1 uA) until next power cycle */
        nop_wait();
        nop_wait();
    }
}

/* Wait for an exact substring on RX with a loop-count timeout */
static uint8_t wait_for_str(const char *target, uint32_t max_loops)
{
    uint8_t idx = 0;
    uint32_t t = 0;

    RI = 0;
    while (t < max_loops) {
        if (RI) {
            uint8_t c = SBUF;
            RI = 0;
            if (c == (uint8_t)target[idx]) {
                idx++;
                if (target[idx] == '\0') {
                    return 1;
                }
            } else {
                idx = (c == (uint8_t)target[0]) ? 1 : 0;
            }
        }
        t++;
    }
    return 0;
}

void main(void)
{
    uint8_t i;

    uart_init_115200();

    /* 1. Wait up to ~20s for U-Boot "Hit any key to stop autoboot" */
    if (!wait_for_str("any key", 8000000UL)) {
        release_uart_and_sleep();
    }

    /* 2. Interrupt U-Boot autoboot reliably */
    for (i = 0; i < 12; i++) {
        uart_send_byte('\r');
        delay_ms(30);
    }
    delay_ms(400);

    /* 3. Disable ARM TWD hardware watchdog and U-Boot watchdog */
    uart_send_str("mw.l 0x00800628 0\r");
    delay_ms(300);

    uart_send_str("watchdog disable\r");
    delay_ms(300);

    /* 4. Load OpenWrt kernel + DTB from NAND slot 1 (0x3980000, 4 MiB) */
    uart_send_str("nand read 0x42000000 0x3980000 0x400000\r");

    /* Wait for U-Boot "bytes read: OK" (or ~6s fallback) before bootz */
    wait_for_str("read: OK", 2500000UL);
    delay_ms(300);

    /* 5. Boot OpenWrt */
    uart_send_str("bootz 0x42000000\r");
    delay_ms(200);

    /* 6. Float TX/RX and sleep until next power-cycle */
    release_uart_and_sleep();
}

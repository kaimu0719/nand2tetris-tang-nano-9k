# 04 Machine Language

## I/O Memory Map

| Symbol       | Address     | Description                              |
| ------------ | ----------- | ---------------------------------------- |
| R0--R15      | 0--15       | General purpose registers                |
| LED          | 4096        | LED output (bit 1:0)                     |
| BUT          | 4097        | Button S2 (bit 0: 1=pressed, 0=released) |
| UART_TX      | 4098        | Write: send byte; read: bit 15 = 1 while full |
| UART_RX      | 4099        | Read: byte, or bit 15 = 1 if none; write: clear |
| SPI          | 4100        | Read/write SPI flash ROM                 |
| SRAM_A       | 4101        | SRAM address for next read/write         |
| SRAM_D       | 4102        | Read/write data from/to SRAM             |
| GO           | 4103        | Switch from BOOT to RUN                  |
| LCD8         | 4104        | Write 8-bit to LCD                       |
| LCD16        | 4105        | Write 16-bit to LCD                      |
| RTP          | 4106        | Read/write 8-bit to RTP                  |
| DEBUG0--DEBUG4 | 4107--4111 | Debug registers (simulation only)       |

## Programs

### leds.asm

Copies `BUT` to `LED` in an infinite loop, so LED0 lights while button S2 is pressed.

### mult.asm

Calculates `R2 = R0 * R1` by repeated addition.
Verifies the result and shows pass/fail via LED:

| LED | Meaning        |
| --- | -------------- |
| 01  | Calculating    |
| 10  | Correct result |
| 11  | Wrong result   |

### screen.asm

Draws a staircase on the 256x256 screen (16 words per row) and sets `LED` to 1 when finished.
Run it on the LCD with `make screen` in `06_IO_Devices/05_Computer`.

### echo.asm

Sends every byte received over UART straight back and shows its low 6 bits on the LEDs.
Run it with `make echo` in `06_IO_Devices/05_Computer`, then open the serial port at 115200 baud.

## Build & Simulate

```bash
cd 05_Computer_Architecture/03_Computer

make leds   # assemble leds.asm and simulate
make mult   # assemble mult.asm and simulate
make wave   # open waveform viewer (GTKWave)
```

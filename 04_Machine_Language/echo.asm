// echo.asm
// Send every byte received over UART straight back,
// and show its low 6 bits on the LEDs.

(LOOP)
// Wait for a byte (bit 15 = 1 while nothing has arrived)
@UART_RX
D=M
@LOOP
D;JLT

@char
M=D
@LED
M=D

// Free the receiver for the next byte (any write clears it)
@UART_RX
M=0

// Wait until the transmitter can take a byte (bit 15 = 1 while it cannot)
(BUSY)
@UART_TX
D=M
@BUSY
D;JLT

@char
D=M
@UART_TX
M=D

@LOOP
0;JMP

// screen.asm
// Draw a staircase on the 256x256 screen of the Tang Nano 9K build
// (16 words per row, not the 32 of the standard Hack screen).
// Block n (n = 1..16) is 16 rows high and has its left n words black.
// LED = 1 when finished.

@SCREEN
D=A
@addr
M=D
@n
M=1

(BLOCK)
@16
D=A
@rows
M=D

(ROW)
@col
M=0

(COL)
  // black if col < n, else white
  @col
  D=M
  @n
  D=D-M
  @BLACK
  D;JLT
  @addr
  A=M
  M=0
  @NEXT
  0;JMP
(BLACK)
  @addr
  A=M
  M=-1
(NEXT)
  @addr
  M=M+1
  @col
  MD=M+1
  @16
  D=D-A
  @COL
  D;JLT

@rows
MD=M-1
@ROW
D;JGT

@n
MD=M+1
@16
D=D-A
@BLOCK
D;JLE

@LED
M=1
(HALT)
@HALT
0;JMP

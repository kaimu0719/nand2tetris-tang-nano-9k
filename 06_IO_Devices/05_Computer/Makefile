ASM = ruby ../../tools/Assembler/main.rb

sim: sim-echo sim-screen

# Simulate screen.asm on the whole board design and check the LCD image
sim-screen: screen.hack
	iverilog -o top_tb.out top.v top_tb.v && vvp top_tb.out

# Simulate echo.asm: send bytes to the UART and check what comes back
sim-echo: echo.hack
	iverilog -o echo_tb.out top.v echo_tb.v && vvp echo_tb.out

# Build with screen.asm / echo.asm in ROM and write it to the board
screen: screen.hack
	./build.sh screen.hack
echo: echo.hack
	./build.sh echo.hack

# Assemble .asm -> .hack
%.hack: ../../04_Machine_Language/%.asm
	$(ASM) $< && mv ../../04_Machine_Language/$@ .

clean:
	rm -f *.out *.vcd *.hack *.json *.fs yosys.log

.PHONY: sim sim-screen sim-echo screen echo clean

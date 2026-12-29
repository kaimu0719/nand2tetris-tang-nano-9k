ASM = ruby ../../tools/Assembler/main.rb

# Simulate screen.asm on the whole board design and check the LCD image
sim: screen.hack
	iverilog -o top_tb.out top.v top_tb.v && vvp top_tb.out

# Build with screen.asm in ROM and write it to the board
screen: screen.hack
	./build.sh screen.hack

# Assemble .asm -> .hack
%.hack: ../../04_Machine_Language/%.asm
	$(ASM) $< && mv ../../04_Machine_Language/$@ .

clean:
	rm -f *.out *.vcd *.hack *.json *.fs yosys.log

.PHONY: sim screen clean

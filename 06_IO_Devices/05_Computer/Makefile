ASM = ruby ../../tools/Assembler/main.rb
JACK_COMPILER = ruby ../../tools/JackCompiler/main.rb
VM_TRANSLATOR = ruby ../../tools/VMTranslator/main.rb

# Instruction ROM size (ROM_DEPTH in Computer.v)
ROM_DEPTH = 16384

# Rebuild Jack programs when a program, Jack OS or a tool changes
JACK_DEPS = $(wildcard jack/*/*.jack ../../tools/JackOS/*.jack ../../tools/*/*.rb)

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

# Build jack/hello, jack/blocks or jack/tetris with Jack OS and write it to the board
hello: hello.hack
	./build.sh hello.hack
blocks: blocks.hack
	./build.sh blocks.hack
tetris: tetris.hack
	./build.sh tetris.hack

# Assemble .asm -> .hack
%.hack: ../../04_Machine_Language/%.asm
	$(ASM) $< && mv ../../04_Machine_Language/$@ .

# Compile jack/NAME/*.jack together with Jack OS -> NAME.hack
%.hack: jack/%/Main.jack $(JACK_DEPS)
	mkdir -p build/$*
	cp ../../tools/JackOS/*.jack jack/$*/*.jack build/$*
	$(JACK_COMPILER) build/$*
	$(VM_TRANSLATOR) build/$*
	$(ASM) build/$*/$*.asm
	@size=$$(wc -l < build/$*/$*.hack); \
	echo "$*:$$size / $(ROM_DEPTH) instructions"; \
	if [ $$size -gt $(ROM_DEPTH) ]; then echo "Error: program does not fit in ROM"; exit 1; fi
	mv build/$*/$*.hack $@

clean:
	rm -f *.out *.vcd *.hack *.json *.fs yosys.log

.PHONY: sim sim-screen sim-echo screen echo hello blocks tetris clean

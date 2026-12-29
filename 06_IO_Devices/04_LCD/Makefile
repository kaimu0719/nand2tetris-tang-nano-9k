sim:
	iverilog -o LCD_tb.out Include.v LCD_tb.v && vvp LCD_tb.out

wave: LCD_tb.vcd
	gtkwave LCD_tb.vcd &

clean:
	rm -f *.out *.vcd

.PHONY: sim wave clean

`default_nettype none
module CPU_tb();

	// IN,OUT
	reg clk=0;
    reg [15:0] inM=0;
   	reg [15:0] instruction=0;
	reg reset=1;
	reg stall=0;
    wire [15:0] outM;
    wire writeM;
    wire [15:0] addressM;
    wire [15:0] pc;
	
	// Part
	CPU CPU(
		.clk(clk),
		.inM(inM),
		.instruction(instruction),
		.reset(reset),
		.stall(stall),
		.outM(outM),
		.writeM(writeM),
		.addressM(addressM),
		.pc(pc)
	);

	reg [15:0] n = 0;

	// Simulation
	always #1 clk=~clk;
	always @(posedge clk) begin
		inM <= $random;
		reset <= (n<=10) || ((n>20) && (n<40));
		stall <= $random;
		// Only legal Hack instructions: A (0xxx...) or C (111x...)
		begin : gen
			reg [15:0] r;
			r = $random;
			instruction <= r[15] ? (r | 16'h6000) : r;
		end
	end

	// Compare	
	reg [15:0] addressM_cmp=0;
	reg [15:0] regD=0;
	reg [15:0] pc_cmp=0;
	reg zx,nx,zy,ny,f,no;
	wire [15:0] out_cmp;
	wire [15:0] x,y;
	wire zr,ng;
	assign x = instruction[10]?(instruction[11]?~0:~regD):(instruction[11]?0:regD);
	assign y = instruction[8]?(instruction[9]?~0:~(instruction[12]?inM:addressM_cmp)):(instruction[9]?0:(instruction[12]?inM:addressM_cmp));
	assign out_cmp = instruction[6]?(instruction[7]?~(x+y):~(x&y)):(instruction[7]?(x+y):(x&y));
	wire comp;
	wire jmp;
	assign comp = instruction[15] && instruction[14] && instruction[13];
	assign zr = (out_cmp==0);
	assign ng = out_cmp[15];
	assign jmp = comp && ((ng&&instruction[2])||(zr&&instruction[1])||(~(ng|zr)&&instruction[0]));
	always @(posedge clk) begin
		// While stalled, A, D and PC hold (reset still clears PC)
		if (!stall) addressM_cmp <= comp?(instruction[5]?out_cmp:addressM_cmp) : instruction;
		if (!stall) regD <= comp?(instruction[4]?out_cmp:regD) : regD;
		pc_cmp <= reset?0 : (stall?pc_cmp:(jmp?addressM_cmp:pc_cmp+1));
	end
	wire writeM_cmp;
	assign writeM_cmp = (comp && !stall)?instruction[3]:0;
	
	reg fail = 0;
	task check;
		// pc and addressM are 15 bits wide in the CPU
		// !== so that X/Z counts as a mismatch
		#1
		if ((pc[14:0] !== pc_cmp[14:0]) || (addressM[14:0] !== addressM_cmp[14:0]) || (outM !== out_cmp) || (writeM !== writeM_cmp)) 
			begin
				$display("FAIL: clk=%1b, inM=%16b, instruction=%16b, reset=%1b, stall=%1b, outM=%16b, writeM=%1b, addressM=%16b, pc=%16b",clk,inM,instruction,reset,stall,outM,writeM,addressM,pc);
				fail=1;
			end
	endtask
	
	// Test  
  	initial begin
  		$dumpfile("CPU_tb.vcd");
  		$dumpvars(0, CPU_tb);
		
		$display("------------------------");
		$display("Testbench: CPU");

		for (n=0; n<1000;n=n+1) 
			check();
		
		if (fail==0) $display("passed");
		$display("------------------------");
		$finish;
	end

endmodule

#!/bin/bash
source ~/oss-cad-suite/environment
TOP=LCD
SRC=../../06_IO_Devices/LCD.v
CST=$(pwd)/MSP2807.cst
yosys -p "read_verilog -I../../06_IO_Devices ${SRC}; synth_gowin -top ${TOP} -json output.json -nobram" && \
nextpnr-gowin --json output.json --write output_pnr.json \
  --device GW1NR-LV9QN88PC6/I5 --cst $CST && \
gowin_pack -d GW1N-9C -o output.fs output_pnr.json && \
openFPGALoader -b tangnano9k output.fs

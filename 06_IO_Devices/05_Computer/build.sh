#!/bin/bash
# build.sh: Hack Computer + LCD を合成して Tang Nano 9K に書き込む
#
# 使い方:
#   ./build.sh                    # ROM 空で合成（CPU 停止状態）
#   ./build.sh path/to/prog.hack  # ROM ファイルを指定して合成

source ~/oss-cad-suite/environment

TOP=top
SRC=top.v
CST=$(pwd)/top.cst
ROM_FILE=${1:-""}

if [ -n "$ROM_FILE" ]; then
    ABS_ROM=$(realpath "$ROM_FILE")
    yosys -l yosys.log << EOF
read_verilog ${SRC}
chparam -set ROM_FILE "${ABS_ROM}" top
synth_gowin -top ${TOP} -json output.json
EOF
else
    yosys -l yosys.log -p "read_verilog ${SRC}; synth_gowin -top ${TOP} -json output.json"
fi

nextpnr-himbaechel --json output.json --write output_pnr.json \
  --device GW1NR-LV9QN88PC6/I5 --vopt family=GW1N-9C --vopt cst="$CST" --freq 27 && \
gowin_pack -d GW1N-9C -o output.fs output_pnr.json && \
openFPGALoader -b tangnano9k output.fs

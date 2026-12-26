#!/bin/bash
# Verilator tests of the CRT / VGA output (src/gb/gb_crt.sv)
set -eo pipefail
cd "$(dirname "$0")"
build() { d=$1; shift
    verilator --binary --timing -j 0 -O3 -Wno-fatal --top-module tb --Mdir $d "$@" tb.sv ../../src/gb/gb_crt.sv >build.log 2>&1 || { cat build.log; exit 1; }
}
run() { sim=$1; set -- $2
    ./$sim/Vtb +size=$1 +vt=$2 +border=$3 +phase=$4 +glitch=${5:-0} +lowlat=${6:-0} | grep -v '^- '
}
build obj_dir
# size  video_type  border  start_phase  lcd_restarts  low_latency
for cfg in "0 0 0 100000" "1 0 0 700000" "2 2 0 33" "2 0 1 400000" "3 0 0 900000" "4 0 0 5000" \
           "4 2 0 250000" "1 5 0 600000" "1 9 1 120000" "3 3 1 800000" \
           "1 0 0 100 1" "2 0 1 100 1" "4 2 0 100 1" "4 2 1 100 1" "1 0 1 100 1" \
           "0 0 0 100000 0 1" "1 0 0 700000 0 1" "2 2 0 33 0 1" "2 0 1 400000 0 1" "3 0 0 900000 0 1" "4 0 0 5000 0 1" \
           "4 2 0 250000 0 1" "1 5 0 600000 0 1" "1 9 1 120000 0 1" "3 3 1 800000 0 1" "1 0 0 700000 0 2"; do
    run obj_dir "$cfg" || { echo "FAIL: $cfg"; exit 1; }
done
echo PASS

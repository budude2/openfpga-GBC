#!/bin/bash
# Verilator test of the link port (src/gb/link.v)
set -eo pipefail
cd "$(dirname "$0")"
verilator --binary --timing -j 0 -O3 -Wno-fatal --top-module tb --Mdir obj_dir tb.sv ../../src/gb/link.v >build.log 2>&1 || { cat build.log; exit 1; }
./obj_dir/Vtb | grep -v '^- '

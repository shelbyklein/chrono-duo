#!/bin/zsh
# Build the headless runner (macOS, clang).
set -e
cd "$(dirname "$0")"
R=../..
clang -O2 -w -c $R/third_party/lakesnes/*.c -I$R/third_party/lakesnes
clang++ -std=c++17 -O2 -o ct-headless ct_headless.cpp $R/core/ct_engine.cpp *.o \
  -I$R/third_party/lakesnes -I$R/third_party/stb -I$R/core
rm -f *.o
echo built ct-headless

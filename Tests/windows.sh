#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
bash Tools/swiftc.sh -parse-as-library Sources/{Layout,Inputs,Movie,Recorder,Panels,Views,Studio}.swift Tests/Windows.swift -o .build/windows
.build/windows "$@"

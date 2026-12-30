#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash Tools/swiftc.sh -D CHECKS -parse-as-library Sources/{Layout,Inputs,Movie,Recorder}.swift Tests/Checks.swift -o .build/checks
folder="$(mktemp -d "$PWD/.build/test.XXXXXXXX")"
.build/checks "$folder"

#!/bin/bash
set -e

# build the project in release mode
printf "Building afm in release mode...\n"
swift build -c release

# ensure the target directory exists
mkdir -p ~/.local/bin

# copy the binary to ~/.local/bin/afm
printf "Installing afm to ~/.local/bin/afm...\n"
cp .build/release/afm ~/.local/bin/afm

printf "Success! afm has been installed to ~/.local/bin/afm.\n"
printf "Make sure ~/.local/bin is in your PATH.\n"

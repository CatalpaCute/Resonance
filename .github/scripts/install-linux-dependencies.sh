#!/usr/bin/env bash
set -euo pipefail

# Use only the runner's signed Ubuntu sources for these system packages.
options=(
  -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/ubuntu.sources
  -o Dir::Etc::sourceparts=-
  -o Acquire::Retries=3
)
sudo apt-get "${options[@]}" update
sudo apt-get "${options[@]}" install -y clang cmake ninja-build pkg-config \
  libgtk-3-dev libstdc++-12-dev libayatana-appindicator3-dev

#!/usr/bin/env bash
# Prepares the Flutter platform folders and fetches packages.
cd "$(dirname "$0")/.." && python3 tool/build.py setup

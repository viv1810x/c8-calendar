#!/bin/bash
# Regenerates the Xcode project from project.yml.
set -e
cd "$(dirname "$0")"
xcodegen generate -q

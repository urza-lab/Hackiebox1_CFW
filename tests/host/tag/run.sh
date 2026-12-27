#!/bin/sh
# Host test of the figure polling.
# SPDX-License-Identifier: GPL-3.0-or-later
set -e
cd "$(dirname "$0")/../../.."
B=build/host; mkdir -p $B
gcc -fsanitize=address,undefined -fno-sanitize-recover=all -g -O1 -Wall -Wno-unused-function -Uunix -Itests/host/cloud/inc -Itests/host/inc -Isrc -Isrc/cc3200 -o $B/tag_test tests/host/tag/harness.c
$B/tag_test

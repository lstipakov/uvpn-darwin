#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# The shared GUI contract's test data (uvpn docs/STATUS.md, test/vectors),
# copied here from a pinned uvpn ref so the tests need no network:
#   scripts/update-vectors.sh pin/7e0d19c
# Records the ref in Vectors/SOURCE.
#
# Copyright (C) 2026 Clavenza Srl
# Author: Lev Stipakov <lev@lestisoftware.fi>

set -eu
ref=${1:?usage: $0 <uvpn ref, e.g. pin/7e0d19c>}
repo=${UVPN_REPO:-lstipakov/uvpn}
dir=$(dirname "$0")/../Packages/UVPNCore/Tests/UVPNCoreTests/Vectors
for f in clean.json peer.json; do
	gh api "repos/$repo/contents/test/vectors/$f?ref=$ref" --jq .content | base64 -d > "$dir/$f"
done
printf '%s %s\n' "$repo" "$ref" > "$dir/SOURCE"

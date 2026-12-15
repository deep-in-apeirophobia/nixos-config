#!/usr/bin/env bash
# Re-pin pkgs/t3code-nightly.json to the newest T3 Code nightly.
#
# The releases API response can't be a flake input: each asset carries a live
# `download_count`, so the bytes (and narHash) change on every refetch. This
# keeps only the fields that change when a new nightly ships.
set -euo pipefail

out="$(dirname "$(realpath "$0")")/t3code-nightly.json"

curl -fsSL https://api.github.com/repos/pingdotgg/t3code/releases \
	| jq --tab '
		[ .[] | select((.draft | not) and .prerelease and (.tag_name | contains("-nightly."))) ][0]
		// error("no nightly release found")
		| . as $r
		| ([ .assets[] | select(.name | endswith("-x86_64.AppImage")) ][0]
			// error("\($r.tag_name) has no x86_64 AppImage asset"))
		| {
			version: ($r.tag_name | ltrimstr("v")),
			url: .browser_download_url,
			sha256: ((.digest // error("no digest for \(.name)")) | ltrimstr("sha256:")),
			page: $r.html_url
		}' > "$out.tmp"

mv "$out.tmp" "$out"
echo "t3code-nightly pinned to $(jq -r .version "$out")"

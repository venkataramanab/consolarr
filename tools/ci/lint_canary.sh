#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Proves the consolarr_lints analyzer plugin is loaded: analyses a file with
# deliberate violations and expects each rule to report.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"

target=apps/consolarr/lib/lint_canary_tmp.dart
build_target=apps/consolarr/lib/build/lint_canary_tmp.dart
cp tools/ci/canary/violations.dart.txt "$target"
mkdir -p "$(dirname "$build_target")"
cp tools/ci/canary/violations.dart.txt "$build_target"
trap 'rm -f "$target" "$build_target"; rmdir "$(dirname "$build_target")" 2>/dev/null || true' EXIT

output=$(dart analyze apps/consolarr 2>&1 || true)
status=0
# The canary names how many reports of consolarr_no_ui_string it plants (one
# per position, so a position that stopped reporting is noticed, not hidden by
# the others).
expected_ui=$(sed -n -E 's|^// EXPECT consolarr_no_ui_string ([0-9]+)$|\1|p' tools/ci/canary/violations.dart.txt)
if ! [[ "$expected_ui" =~ ^[0-9]+$ ]]; then
  echo "::error::tools/ci/canary/violations.dart.txt has no '// EXPECT consolarr_no_ui_string <n>' line."
  exit 1
fi
# Reports in the plain (not the lib/build/) copy of the canary only.
count_in_canary() { # <rule>
  grep -c -E "[[:space:]]lib/lint_canary_tmp\.dart:[0-9]+:[0-9]+ - .*$1" <<<"$output" || true
}
for rule in consolarr_bad_certificate_callback consolarr_no_print; do
  if grep -q "$rule" <<<"$output"; then
    echo "ok: $rule reported"
  else
    echo "::error::$rule did not report on the canary; is the analyzer plugin loaded?"
    status=1
  fi
done
found_ui=$(count_in_canary consolarr_no_ui_string)
if [ "$found_ui" -eq "$expected_ui" ]; then
  echo "ok: consolarr_no_ui_string reported $found_ui times"
else
  echo "::error::consolarr_no_ui_string reported $found_ui times on the canary, expected $expected_ui; a planted position stopped (or started) reporting."
  status=1
fi
# A source directory named build/ is compiled into the app, so it must be
# analyzed (only real build output directories are excluded).
if grep -q "lib/build/lint_canary_tmp.dart.*consolarr_bad_certificate_callback" <<<"$output"; then
  echo "ok: lib/build/ is analyzed"
else
  echo "::error::apps/consolarr/lib/build/ is not analyzed; check the analyzer excludes in analysis_options.yaml."
  status=1
fi
[ "$status" -eq 0 ] || echo "$output"
exit "$status"

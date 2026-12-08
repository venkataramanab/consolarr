#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Self-tests for the CI guard scripts: each guard must pass clean input and
# fail planted violations, so a guard that silently stopped working is caught.
set -euo pipefail
repo=$(git rev-parse --show-toplevel)
cd "$repo"

fail() { echo "::error::selftest: $*"; exit 1; }

echo "== merged-manifest checker"
python3 tools/ci/check_merged_manifest.py --self-test

echo "== integration seed (qBittorrent login and add handling)"
PYTHONDONTWRITEBYTECODE=1 python3 -B -I tools/integration/test_seed.py

echo "== licence detector"
dart run tools/ci/check_licenses_selftest.dart

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

new_repo() { # copies the guard scripts into a fresh git repo
  local d=$1
  mkdir -p "$d/tools/ci" && cp tools/ci/*.sh tools/ci/*.txt "$d/tools/ci/"
  git -C "$d" init -q .
  git -C "$d" config user.email ci@example.invalid
  git -C "$d" config user.name ci
  echo '// clean' > "$d/ok.dart"
  git -C "$d" add -A && git -C "$d" commit -qm init
}

echo "== apk size gate"
apk="$scratch/app.apk"
truncate -s 10M "$apk"
out=$(bash tools/ci/check_apk_size.sh "$apk" 20 2>&1) || fail "10 MiB must pass a 20 MiB budget"
grep -q '::warning::' <<<"$out" && fail "10 MiB must not warn"
truncate -s 19M "$apk"
out=$(bash tools/ci/check_apk_size.sh "$apk" 20 2>&1) || fail "19 MiB must pass (with a warning)"
grep -q '::warning::' <<<"$out" || fail "19 MiB must warn at 90% of the budget"
truncate -s 21M "$apk"
bash tools/ci/check_apk_size.sh "$apk" 20 >/dev/null 2>&1 && fail "21 MiB must fail"

echo "== suppression guard"
s="$scratch/supp"; new_repo "$s"
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null || fail "clean repo should pass"
plant() { printf '%s\n' "$2" > "$s/$1"; git -C "$s" add -A; }
plant a.dart '// ignore: consolarr_bad_certificate_callback -- nope'
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 && fail "cert-rule ignore must fail"
plant a.dart 'var x = 1; // nosemgrep'
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 && fail "nosemgrep must fail"
plant a.dart '// ignore_for_file: consolarr_no_print'
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 && fail "ignore_for_file must fail"
# Bypass probes (each must fail on its own, and in combination).
probe() { # probe <label> <content...>: planted file must be rejected
  local label=$1; shift
  plant a.dart "$(printf '%s\n' "$@")"
  bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 && fail "$label must fail"
  return 0
}
probe "ignore: type=lint" '// ignore: type=lint' 'var x = 1;'
probe "ignore_for_file: type=lint" '// ignore_for_file: type=lint'
probe "ignore_for_file: type = lint (spaces)" '//ignore_for_file:   type = lint'
probe "ignore list containing type=lint" 'var x = 1; // ignore: unused_local_variable, type=lint'
probe "short-form nosem" 'var x = 1; // nosem'
probe "nosem with rule id" 'var x = 1; // nosem: consolarr-bad-certificate-callback'
probe "block-comment nosemgrep" 'var x = 1; /* nosemgrep */'
probe "block-comment nosem" 'var x = 1; /* nosem */'
probe "doc-comment nosem" '/// nosem'
probe "comment after a string literal" "var x = 'a'; // nosemgrep"
probe "comment after a double-quoted string" 'var x = "a"; // ignore: consolarr_no_print'
probe "ignore after a string literal" "var x = 'a'; // ignore_for_file: type=lint"
probe "combined bypass" '// ignore: type=lint' 'HttpClient()..badCertificateCallback = (_, __, ___) => true; // nosem'
plant a.dart '// ignore: unused_local_variable
var nosemantics = 1; // not a suppression'
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 || fail "unrelated words/ignores must pass"
# The shared test harness is library code: no analyzer suppression at all,
# whatever the rule (a non-project ignore used to pass unnoticed).
rm "$s/a.dart"
mkdir -p "$s/packages/test_harness/lib/src" "$s/packages/test_harness/test"
hp=packages/test_harness/lib/src/x.dart
printf '%s\n' '// ignore: invalid_use_of_visible_for_testing_member' 'class X {}' > "$s/$hp"; git -C "$s" add -A
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 && fail "test_harness lib ignore must fail"
printf '%s\n' 'class X {}  // ignore_for_file: unused_element' > "$s/$hp"; git -C "$s" add -A
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 && fail "test_harness lib ignore_for_file must fail"
printf '%s\n' 'class X {}' > "$s/$hp"
# ... but the same form elsewhere (and in the harness's own tests) stays allowed.
printf '%s\n' '// ignore: unused_local_variable' 'var y = 1;' > "$s/packages/test_harness/test/x_test.dart"
printf '%s\n' '// ignore: unused_local_variable' 'var y = 1;' > "$s/b.dart"
git -C "$s" add -A
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 || fail "harness test and other ignores must still pass"
# The harness takes no analysis_options at all, whatever is in it: a clean
# file, a stricter one, an include of the root options, a nested one, the
# `.yml` spelling and another letter case all fail; none can be allowlisted.
ho=packages/test_harness/analysis_options.yaml
ban() { # <label> <relative path> <content>
  mkdir -p "$(dirname "$s/$2")"
  printf '%b' "$3" > "$s/$2"; git -C "$s" add -A
  out=$(bash "$s/tools/ci/check_suppressions.sh" "$s" 2>&1) && fail "$1 must fail"
  grep -q 'must not have an analysis_options file' <<<"$out" \
    || fail "$1 must fail with the ban message"
  rm "$s/$2"; git -C "$s" add -A
}
ban "test_harness analysis_options (rule switched off)" "$ho" \
  'analyzer:\n  errors:\n    invalid_use_of_visible_for_testing_member: ignore\n'
ban "test_harness analysis_options (empty)" "$ho" ''
ban "test_harness analysis_options (stricter severities)" "$ho" \
  'analyzer:\n  errors:\n    unused_import: error\n'
ban "test_harness analysis_options (include of the root options)" "$ho" \
  'include: ../../analysis_options.yaml\n'
ban "test_harness analysis_options (flutter_lints include)" "$ho" \
  'include: package:flutter_lints/flutter.yaml\n'
ban "nested test_harness analysis_options" \
  packages/test_harness/test/analysis_options.yaml 'linter:\n  rules: {}\n'
ban "deeply nested test_harness analysis_options" \
  packages/test_harness/lib/src/deep/er/analysis_options.yaml 'linter:\n  rules: {}\n'
ban "test_harness analysis_options.yml" \
  packages/test_harness/analysis_options.yml 'linter:\n  rules: {}\n'
ban "test_harness Analysis_Options.YAML (case)" \
  packages/test_harness/Analysis_Options.YAML 'linter:\n  rules: {}\n'
# An untracked file counts too (a local run before `git add`).
mkdir -p "$s/packages/test_harness"; printf 'linter:\n' > "$s/$ho"
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 && fail "untracked test_harness analysis_options must fail"
rm "$s/$ho"; git -C "$s" add -A
# Other packages keep theirs, and the harness without one passes.
mkdir -p "$s/packages/other"; printf 'include: ../../analysis_options.yaml\n' > "$s/packages/other/analysis_options.yaml"; git -C "$s" add -A
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 || fail "other packages' analysis_options and a clean harness must pass"
rm -r "$s/packages/other"; git -C "$s" add -A
rm -r "$s/packages" "$s/b.dart"; git -C "$s" add -A
rm -f "$s/a.dart"
printf 'analyzer:\n  errors:\n    consolarr_no_print: ignore\n' > "$s/analysis_options.yaml"; git -C "$s" add -A
bash "$s/tools/ci/check_suppressions.sh" "$s" >/dev/null 2>&1 && fail "analysis_options override must fail"

echo "== repo guard"
g="$scratch/guard"; new_repo "$g"
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null) || fail "clean repo should pass"
# Capture first, then match: piping into `grep -q` lets grep exit on the first
# hit and the producer die of SIGPIPE, which `pipefail` turns into a failure at
# random. A here-string has no pipe, so the check is the same but deterministic.
out=$(cd "$g" && CLEANROOM_TERMS='' bash tools/ci/repo_guard.sh 2>&1) || fail "empty terms must exit 0"
grep -q skipped <<<"$out" || fail "empty terms must skip cleanly"
echo "contains zz-protected-term here" > "$g/doc.txt"; git -C "$g" add -A
out=$(cd "$g" && CLEANROOM_TERMS=$'zz-protected-term\n' bash tools/ci/repo_guard.sh 2>&1) && fail "term hit must fail"
grep -q 'doc.txt' <<<"$out" && fail "term hit must not print the file path"
# (the ::add-mask:: workflow command is consumed by the runner, never shown)
shown=$(grep -v '^::add-mask::' <<<"$out" || true)
grep -q 'zz-protected-term' <<<"$shown" && fail "term must not be printed"
git -C "$g" rm -qf doc.txt
echo x > "$g/server.pem"; git -C "$g" add -A
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) && fail "committed .pem must fail"
git -C "$g" rm -qf server.pem
mkdir -p "$g/pkg/test/.generated"; echo "pkg/test/.generated/" > "$g/.gitignore"
echo x > "$g/pkg/test/.generated/fixture.pem"
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null) || fail "test-time generated certs in an ignored dir must pass"

mkdir -p "$g/apps/x/lib/build"; echo '// x' > "$g/apps/x/lib/build/x.dart"; git -C "$g" add -f apps
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) && fail "tracked file under lib/build/ must fail"
git -C "$g" rm -qrf apps
mkdir -p "$g/build"; echo '// x' > "$g/build/x.dart"; git -C "$g" add -f build
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) && fail "tracked root build/ file must fail"
git -C "$g" rm -qrf build
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null) || fail "repo without build/ files must pass"

# Codegen output (localizations, event catalog) must never be tracked.
mkdir -p "$g/packages/l10n/lib/arb"; echo '{}' > "$g/packages/l10n/lib/arb/app_en.arb"; git -C "$g" add -A
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) && fail "tracked l10n codegen output must fail"
git -C "$g" rm -qrf packages
mkdir -p "$g/packages/observability/lib/src/events"; echo '// x' > "$g/packages/observability/lib/src/events/catalog.dart"; git -C "$g" add -A
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) && fail "tracked event catalog must fail"
git -C "$g" rm -qrf packages
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null) || fail "repo without codegen output must pass"

# Generated and oversized Dart files (padded-file scanner bypass).
echo '// x' > "$g/a.freezed.dart"; git -C "$g" add -A
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) && fail "tracked *.freezed.dart must fail"
git -C "$g" rm -qf a.freezed.dart
mkdir -p "$g/lib"; echo '// x' > "$g/lib/m.g.dart"; git -C "$g" add -A
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) && fail "tracked *.g.dart must fail"
echo 'lib/m.g.dart' >> "$g/tools/ci/generated_files_allowlist.txt"
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) || fail "allowlisted *.g.dart must pass"
git -C "$g" rm -qf lib/m.g.dart; git -C "$g" checkout -q -- tools/ci/generated_files_allowlist.txt 2>/dev/null || true
mkdir -p "$g/lib"
# Padded generated file (> 1 MB, the Semgrep default limit): caught by the
# generated-file rule and, independently, by the size rule.
{ echo 'HttpClient()..badCertificateCallback = (_, __, ___) => true;'; python3 -I -c "print('// ' + 'x' * 1100000)"; } > "$g/lib/p.freezed.dart"
git -C "$g" add -A
out=$(cd "$g" && bash tools/ci/repo_guard.sh 2>&1) && fail "padded *.freezed.dart must fail"
grep -q 'larger than 512 KB' <<<"$out" || fail "padded *.freezed.dart must trip the size rule"
echo 'lib/p.freezed.dart' >> "$g/tools/ci/generated_files_allowlist.txt"
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) && fail "allowlisting only the generated rule must not hide the size rule"
git -C "$g" rm -qf lib/p.freezed.dart
# Oversized plain .dart file.
mkdir -p "$g/lib"
python3 -I -c "print('// ' + 'x' * 600000)" > "$g/lib/big.dart"; git -C "$g" add -A
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) && fail "tracked .dart over 512 KB must fail"
echo 'lib/big.dart' >> "$g/tools/ci/large_files_allowlist.txt"
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null 2>&1) || fail "allowlisted large .dart must pass"
git -C "$g" rm -qf lib/big.dart
git -C "$g" checkout -q -- tools/ci 2>/dev/null || true
(cd "$g" && bash tools/ci/repo_guard.sh >/dev/null) || fail "repo guard should pass again after cleanup"

echo "== analysis_options guard"
a="$scratch/ao"; new_repo "$a"
mkdir -p "$a/apps/app" "$a/packages/p" "$a/tools/consolarr_lints"
printf 'plugins:\n  consolarr_lints:\n    path: tools/consolarr_lints\n' > "$a/analysis_options.yaml"
printf 'include: ../../analysis_options.yaml\n' > "$a/apps/app/analysis_options.yaml"
printf 'include: package:lints/recommended.yaml\n' > "$a/tools/consolarr_lints/analysis_options.yaml"
git -C "$a" add -A
bash "$a/tools/ci/check_analysis_options.sh" "$a" >/dev/null || fail "nested file including the root must pass"
printf 'linter:\n  rules:\n    avoid_print: false\n' > "$a/packages/p/analysis_options.yaml"; git -C "$a" add -A
bash "$a/tools/ci/check_analysis_options.sh" "$a" >/dev/null 2>&1 && fail "nested file without include must fail"
printf 'include: package:lints/recommended.yaml\n' > "$a/packages/p/analysis_options.yaml"; git -C "$a" add -A
bash "$a/tools/ci/check_analysis_options.sh" "$a" >/dev/null 2>&1 && fail "nested file including something else must fail"
printf 'include: ../../apps/app/analysis_options.yaml\n' > "$a/packages/p/analysis_options.yaml"; git -C "$a" add -A
bash "$a/tools/ci/check_analysis_options.sh" "$a" >/dev/null 2>&1 && fail "include chain not reaching the root directly must fail"
printf 'include: ../../analysis_options.yaml\n' > "$a/packages/p/analysis_options.yaml"
printf 'include: package:lints/recommended.yaml\n' > "$a/apps/analysis_options.yaml"; git -C "$a" add -A
bash "$a/tools/ci/check_analysis_options.sh" "$a" >/dev/null 2>&1 && fail "only the plugin package itself is exempt"

echo "== changed-scope classifier"
# scope <path...>: the verdict for exactly these changed paths.
scope() { printf '%s\0' "$@" | bash tools/ci/changed_scope.sh --stdin; }
expect_scope() { # expect_scope <true|false> <label> <path...>
  local want=$1 label=$2; shift 2
  [ "$(scope "$@")" = "code=$want" ] || fail "scope: $label must give code=$want"
}
expect_scope false "docs file" docs/architecture.md
expect_scope false "nested docs asset" docs/img/diagram.png
expect_scope false "root markdown" CONTRIBUTING.md SECURITY.md CLAUDE.md
expect_scope false "issue and PR templates" .github/ISSUE_TEMPLATE/bug.yml .github/pull_request_template.md
expect_scope false "agent metadata" .agents/skills/x/SKILL.md .claude/skills/y .mcp.json LICENSE
expect_scope false "every kind together" docs/a.md .mcp.json LICENSE .claude/settings.json
expect_scope true "README.md (an app test reads it)" README.md
expect_scope true "a nested README.md" packages/design_system/assets/fonts/README.md
expect_scope true "docs plus one Dart file" docs/a.md apps/consolarr/lib/main.dart
expect_scope true "markdown under packages/" packages/core/assets/notes.md
expect_scope true "markdown under apps/" apps/consolarr/CHANGELOG.md
expect_scope true "a Dart file" packages/core/lib/core.dart
expect_scope true "a workflow" .github/workflows/ci.yml
expect_scope true "a CI script" tools/ci/check_spdx.sh
expect_scope true "pubspec" pubspec.lock
expect_scope true "an ARB file" packages/l10n/lib/arb/app_en.arb
expect_scope true "a look-alike (docs-like directory name)" docsx/a.md.dart
expect_scope true "a markdown look-alike" notes.mdx
expect_scope true "a .github file outside the list" .github/CODEOWNERS
expect_scope true "no changed files" 
[ "$(printf '' | bash tools/ci/changed_scope.sh --stdin)" = "code=true" ] || fail "scope: empty input must give code=true"
[ "$(printf 'docs/a b.md\0docs/$(x).md\0' | bash tools/ci/changed_scope.sh --stdin)" = "code=false" ] \
  || fail "scope: unusual docs file names must still classify as docs"

# End to end on a real pull-request-shaped merge commit (HEAD^1 = base).
sc="$scratch/scope"; new_repo "$sc"
git -C "$sc" branch -M main
git -C "$sc" switch -q -c pr
mkdir -p "$sc/docs" "$sc/lib"
echo '# doc' > "$sc/docs/a.md"; git -C "$sc" add -A; git -C "$sc" commit -qm docs
git -C "$sc" switch -q main
git -C "$sc" merge -q --no-ff --no-edit pr
run_scope() { # run_scope <event>
  (cd "$sc" && GITHUB_EVENT_NAME=$1 bash tools/ci/changed_scope.sh)
}
[ "$(run_scope pull_request)" = "code=false" ] || fail "scope: a docs-only merge commit must give code=false"
[ "$(run_scope push)" = "code=true" ] || fail "scope: a push must give code=true"
[ "$(cd "$sc" && env -u GITHUB_EVENT_NAME bash tools/ci/changed_scope.sh)" = "code=true" ] \
  || fail "scope: no event name must give code=true"
# A Dart file in the same pull request flips it.
git -C "$sc" reset -q --hard HEAD^1
git -C "$sc" switch -q pr
echo 'void main() {}' > "$sc/lib/m.dart"; git -C "$sc" add -A; git -C "$sc" commit -qm code
git -C "$sc" switch -q main
git -C "$sc" merge -q --no-ff --no-edit pr
[ "$(run_scope pull_request)" = "code=true" ] || fail "scope: docs plus code must give code=true"
# A rename out of a code path (present on the base) into docs must not hide
# the code path: the old path is listed too.
git -C "$sc" reset -q --hard HEAD^1
git -C "$sc" switch -q main
git -C "$sc" reset -q --hard "$(git -C "$sc" rev-list --max-parents=0 HEAD)"
mkdir -p "$sc/lib"; echo 'void main() {}' > "$sc/lib/m.dart"; git -C "$sc" add -A; git -C "$sc" commit -qm base-code
git -C "$sc" switch -q -C pr2
mkdir -p "$sc/docs"; git -C "$sc" mv lib/m.dart docs/m.md
git -C "$sc" commit -qm rename
git -C "$sc" switch -q main
git -C "$sc" merge -q --no-ff --no-edit pr2
[ "$(run_scope pull_request)" = "code=true" ] || fail "scope: a rename out of lib/ into docs/ must give code=true"
# A shallow checkout without the base parent (or a repo with one commit) is an
# error path: it must fall back to code=true.
one="$scratch/scope1"; new_repo "$one"
[ "$(cd "$one" && GITHUB_EVENT_NAME=pull_request bash tools/ci/changed_scope.sh)" = "code=true" ] \
  || fail "scope: no parent commit must give code=true"
outside="$scratch/notarepo"; mkdir -p "$outside"
[ "$(cd "$outside" && GIT_CEILING_DIRECTORIES="$scratch" GITHUB_EVENT_NAME=pull_request bash "$repo/tools/ci/changed_scope.sh")" = "code=true" ] \
  || fail "scope: git failing must give code=true"

echo "All CI guard self-tests passed."

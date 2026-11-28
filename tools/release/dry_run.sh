#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Usage: dry_run.sh <work-dir>
#
# Exercises the whole release path with a THROWAWAY keystore generated at
# runtime (never committed): negative tests, then every stage of release.yml in
# its order. Each stage runs through `tools/release/stage.sh <stage>`, the exact
# command line release.yml uses; the script fails if release.yml calls anything
# else or a stage that is not run here. Prints digests only. Run from the repository
# root with flutter, keytool and apksigner (APKSIGNER) available.
set -euo pipefail

work="$(cd "${1:?usage: dry_run.sh <work-dir>}" && pwd)"
apksigner="${APKSIGNER:?set APKSIGNER to the apksigner path}"
tag="v0.0.0"
apps=(apps/consolarr/android apps/consolarr_play/android)
version="$(bash tools/release/check_version.sh "v$(grep -E '^version:' apps/consolarr/pubspec.yaml | sed -E 's/^version:[[:space:]]*([0-9.]+).*/\1/')" apps/consolarr/pubspec.yaml apps/consolarr_play/pubspec.yaml)"
echo "== check_version: accepts the matching tag (${version})"

stages_run=()
run_stage() {
  stages_run+=("$1")
  bash tools/release/stage.sh "$@"
}

# release.yml may only call `bash tools/release/stage.sh <stage>` (nothing else
# under tools/release, no extra arguments), and the dry run must run the same
# set of stages.
# Every line of a workflow that mentions tools/release, with or without the
# trailing slash (so `cd tools/release && bash x.sh` is found too), comments
# left out.
release_mentions() { # <workflow>
  grep -n -E 'tools/release([^A-Za-z0-9_-]|$)' "$1" | grep -v '^[0-9]*:[[:space:]]*#' || true
}
# Those that are not exactly `run: bash tools/release/stage.sh <stage>`.
non_stage_calls() { # <workflow>
  release_mentions "$1" | grep -v -E '^[0-9]+:[[:space:]]+run: bash tools/release/stage\.sh [a-z]+$' || true
}

echo "== release.yml calls only the stages this script runs"
calls="$(release_mentions .github/workflows/release.yml)"
bad="$(non_stage_calls .github/workflows/release.yml)"
if [ -n "$calls" ] && [ -n "$bad" ]; then
  echo "FAIL: release.yml has a tools/release call that is not a plain stage.sh stage:"
  echo "$bad"
  exit 1
fi
workflow_stages="$(printf '%s\n' "$calls" | sed -E 's/.*stage\.sh ([a-z]+)$/\1/' | sort -u | tr '\n' ' ')"
echo "release.yml stages: ${workflow_stages}"
# Self-test: other ways to run something under tools/release must be flagged.
for sneaky in 'run: cd tools/release && bash x.sh' 'run: bash tools/release/x.sh' \
  'run: bash tools/release/stage.sh tag extra' 'run: (cd tools/release; ./x.sh)' \
  'run: bash tools/release/stage.sh tag && bash tools/release/x.sh'; do
  printf '    steps:\n      - %s\n' "$sneaky" > "$work/sneaky.yml"
  [ -n "$(non_stage_calls "$work/sneaky.yml")" ] || { echo "FAIL: not flagged in release.yml: ${sneaky}"; exit 1; }
done
printf '        run: bash tools/release/stage.sh tag\n' > "$work/sneaky.yml"
[ -z "$(non_stage_calls "$work/sneaky.yml")" ] || { echo "FAIL: a plain stage call was flagged"; exit 1; }
rm -f "$work/sneaky.yml"
echo "ok: sneaky tools/release calls are flagged"

expect_fail() {
  local what="$1"
  shift
  if "$@" >"$work/neg.log" 2>&1; then
    echo "FAIL: expected failure: ${what}"
    exit 1
  fi
  echo "ok: refused: ${what}"
}

# The last refused command's output (neg.log) must contain a fixed text; a
# failure that happens for another reason must not pass as the expected one.
must_log() { # <text> <what>
  if ! grep -qF -- "$1" "$work/neg.log"; then
    echo "FAIL: ${2}: expected the message to contain: ${1}"
    sed 's/^/  | /' "$work/neg.log"
    exit 1
  fi
  echo "ok: ${2}"
}
must_not_log() { # <text> <what>
  if grep -qF -- "$1" "$work/neg.log"; then
    echo "FAIL: ${2}: the message must not contain: ${1}"
    sed 's/^/  | /' "$work/neg.log"
    exit 1
  fi
  echo "ok: ${2}"
}
# expect_fail that also asserts the error message.
expect_fail_msg() { # <what> <text> <command...>
  local what="$1" text="$2"
  shift 2
  expect_fail "$what" "$@"
  must_log "$text" "message for: ${what}"
}

echo "== every release.yml job that runs tools/release/ checks out the repository first"
bash tools/release/check_workflow_checkout.sh .github/workflows/release.yml
echo "ok: each such job has an actions/checkout step before the first call"
# Self-test: the same workflow with every checkout step's "uses" line removed
# must fail the check. (A copy only; release.yml itself is never modified.)
sed -E 's|uses: actions/checkout@.*|run: "true"|' .github/workflows/release.yml > "$work/no-checkout.yml"
expect_fail "release.yml without its checkout steps" bash tools/release/check_workflow_checkout.sh "$work/no-checkout.yml"
must_log "job 'publish'" "message names the job"
# And with only the publish job's checkout removed (the bug this guards against).
python3 -I - .github/workflows/release.yml "$work/no-publish-checkout.yml" <<'PY'
import sys
src, dst = sys.argv[1:3]
text = open(src, encoding="utf-8").read()
head, publish = text.split("\n  publish:\n", 1)
lines = publish.split("\n")
out, skip = [], False
for line in lines:
    if "uses: actions/checkout@" in line:
        skip = True
        continue
    if skip and line.startswith("        ") :
        continue
    skip = False
    out.append(line)
open(dst, "w", encoding="utf-8").write(head + "\n  publish:\n" + "\n".join(out))
PY
expect_fail "publish job without its checkout step" bash tools/release/check_workflow_checkout.sh "$work/no-publish-checkout.yml"
must_log "job 'publish'" "message names the publish job"
must_not_log "job 'build'" "only the publish job is reported"
rm -f "$work/no-checkout.yml" "$work/no-publish-checkout.yml"

echo "== negative tests"
expect_fail "tag that is not vX.Y.Z" bash tools/release/check_version.sh v1.2.3-rc1 apps/consolarr/pubspec.yaml
for bad in 'v1.2.3-rc1' 'v1.2.3 ::notice::x' 'v1.2.3%0A::error::y' ''; do
  expect_fail "tag stage rejects an invalid tag" env TAG="$bad" GITHUB_REF="refs/tags/$bad" RUNNER_TEMP="$work" \
    bash tools/release/stage.sh tag
  if grep -qF -- "::notice::x" "$work/neg.log" || grep -qF -- "0A::error::y" "$work/neg.log"; then
    echo "FAIL: the raw tag was echoed"
    exit 1
  fi
done
echo "ok: the raw tag was never echoed"
expect_fail "build stage rejects an invalid tag" env TAG='v1.2' RUNNER_TEMP="$work" bash tools/release/stage.sh build
expect_fail "tag that differs from the pubspec" bash tools/release/check_version.sh v99.0.0 apps/consolarr/pubspec.yaml
expect_fail "missing secrets" env -u KEYSTORE_BASE64 -u KEYSTORE_PASSWORD -u KEY_ALIAS -u KEY_PASSWORD \
  RUNNER_TEMP="$work/neg" bash tools/release/stage.sh prepare
must_log "KEYSTORE_BASE64 is empty" "message names the missing secret"
[ ! -e "${apps[0]}/key.properties" ] || { echo "FAIL: key.properties written without secrets"; exit 1; }
expect_fail "invalid base64 keystore" env KEYSTORE_BASE64='!!!' KEYSTORE_PASSWORD=x KEY_ALIAS=x KEY_PASSWORD=x \
  RUNNER_TEMP="$work/neg" bash tools/release/stage.sh prepare
[ ! -e "${apps[1]}/key.properties" ] || { echo "FAIL: key.properties written"; exit 1; }
rm -rf "$work/neg"

echo "== stage tag (in a scratch repository with a local origin)"
root="$(pwd)"
rel_version="$(printf '%s' "$version")"
repo="$work/tagrepo"
rm -rf "$repo" "$work/tagorigin.git"
mkdir -p "$repo/apps/consolarr" "$repo/apps/consolarr_play"
cp apps/consolarr/pubspec.yaml "$repo/apps/consolarr/"
cp apps/consolarr_play/pubspec.yaml "$repo/apps/consolarr_play/"
gitq() { git -C "$repo" -c user.name=dry -c user.email=dry@example.invalid "$@"; }
git init -q --bare "$work/tagorigin.git"
git init -q -b main "$repo"
gitq add . && gitq commit -q -m base
gitq remote add origin "$work/tagorigin.git"
gitq push -q origin main
gitq tag "v${rel_version}"
tag_stage() { # <tag> <ref>
  (cd "$repo" && env TAG="$1" GITHUB_REF="$2" RUNNER_TEMP="$work" GITHUB_OUTPUT="$work/tag-out.txt" \
    bash "$root/tools/release/stage.sh" tag)
}
: > "$work/tag-out.txt"
tag_stage "v${rel_version}" "refs/tags/v${rel_version}" >/dev/null
grep -q '^sha=[0-9a-f]\{40\}$' "$work/tag-out.txt" || { echo "FAIL: the tag stage did not record the sha"; exit 1; }
echo "ok: tag on main accepted"
stages_run+=(tag)
expect_fail "run from a branch instead of the tag" tag_stage "v${rel_version}" "refs/heads/main"
gitq switch -q -c side
gitq commit -q --allow-empty -m side
gitq tag -f "v${rel_version}" >/dev/null
expect_fail "tag not on main" tag_stage "v${rel_version}" "refs/tags/v${rel_version}"
must_log 'is not on main' "message says the tag is not on main"
rm -rf "$repo" "$work/tagorigin.git"

echo "== generate throwaway keystore"
# Random passwords containing a backslash, to prove key.properties escaping.
pw="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 20 || true)"'\x'
keytool -genkeypair -keystore "$work/dry.p12" -storetype PKCS12 \
  -alias dryrun -keyalg RSA -keysize 2048 -validity 2 -dname "CN=Consolarr dry run" \
  -storepass "$pw" -keypass "$pw" 2>/dev/null
export KEYSTORE_BASE64
KEYSTORE_BASE64="$(base64 -w0 "$work/dry.p12")"
export KEYSTORE_PASSWORD="$pw" KEY_PASSWORD="$pw" KEY_ALIAS=dryrun
rm -f "$work/dry.p12"

# Everything below runs exactly as release.yml does: RUNNER_TEMP is the scratch
# root and the commands are the stage.sh stages.
export RUNNER_TEMP="$work"
export TAG="$tag"
export APKSIGNER="$apksigner"

# Never leave signing material behind, even when a step fails.
trap 'bash tools/release/stage.sh cleanup >/dev/null' EXIT

echo "== stage prepare"
run_stage prepare
stat -c '%a %n' "$work/signing/release.jks" "${apps[0]}/key.properties" "${apps[1]}/key.properties"

echo "== stage build"
run_stage build

# Pinned digest: the certificate digest of the throwaway key, read from an APK.
release_apks=("$work"/release/*.apk)
first="${release_apks[0]}"
real="$("$apksigner" verify --print-certs "$first" | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')"
printf '%s' "$real" | grep -Eq '^[0-9a-f]{64}$' || { echo "FAIL: cannot read the digest"; exit 1; }
wrong="$(printf '%s' "$real" | tr '0-9a-f' '1-9a-f0')"

echo "== verify_signature negative tests (wrong pinned digest, v1-only signature)"
expect_fail_msg "wrong pinned certificate digest" "is not signed with the pinned release certificate" env EXPECTED_CERT_SHA256="$wrong" \
  bash tools/release/verify_signature.sh "$work/neg.txt" -- "$first"
expect_fail_msg "malformed pinned certificate digest" "not 64 hex digits" env EXPECTED_CERT_SHA256="not-a-digest" \
  bash tools/release/verify_signature.sh "$work/neg.txt" -- "$first"
# A copy of the real APK re-signed with the v1 (JAR) scheme only.
v1="$work/v1only.p12"
keytool -genkeypair -keystore "$v1" -storetype PKCS12 -alias k -keyalg RSA -keysize 2048 \
  -validity 2 -dname "CN=Consolarr dry run v1" -storepass changeit -keypass changeit 2>/dev/null
cp "$first" "$work/v1only.apk"
"$apksigner" sign --ks "$v1" --ks-pass pass:changeit --key-pass pass:changeit \
  --min-sdk-version 23 --v1-signing-enabled true --v2-signing-enabled false --v3-signing-enabled false \
  "$work/v1only.apk"
rm -f "$v1"
expect_fail_msg "APK without the v2 and v3 signature schemes" "is not verified with the v2 signature scheme" \
  bash tools/release/verify_signature.sh "$work/neg.txt" -- "$work/v1only.apk"
rm -f "$work/v1only.apk"
echo "== verify_signature: an empty pinned digest only warns"
EXPECTED_CERT_SHA256="" bash tools/release/verify_signature.sh "$work/neg.txt" -- "$first" >"$work/warn.log"
grep -q '^::warning::' "$work/warn.log" || { echo "FAIL: no warning for an empty pinned digest"; exit 1; }
echo "ok: warning emitted, verification continued"

echo "== stage verify (the pinned digest, in upper case with colons, must be accepted)"
pinned="$(printf '%s' "$real" | tr 'a-f' 'A-F' | sed 's/../&:/g; s/:$//')"
export GITHUB_OUTPUT="$work/gh-output.txt" GITHUB_STEP_SUMMARY="$work/gh-summary.md"
: > "$GITHUB_OUTPUT"
EXPECTED_CERT_SHA256="$pinned" run_stage verify
{ grep -q '^sums_sha256=[0-9a-f]\{64\}$' "$GITHUB_OUTPUT" && grep -q '^cert_sha256=[0-9a-f]\{64\}$' "$GITHUB_OUTPUT"; } ||
  { echo "FAIL: the verify stage did not record both digests"; exit 1; }
(cd "$work/release" && sha256sum -c SHA256SUMS.txt)

echo "== stage cleanup (right after verify, as in release.yml)"
run_stage cleanup
for f in "$work/signing/release.jks" "${apps[0]}/key.properties" "${apps[1]}/key.properties"; do
  [ ! -e "$f" ] || { echo "FAIL: ${f} still exists"; exit 1; }
done

echo "== verify_signature rejects a different certificate and a debug certificate"
other="$work/other.p12"
for dn in "CN=Someone Else" "CN=Android Debug,O=Android,C=US"; do
  keytool -genkeypair -keystore "$other" -storetype PKCS12 -alias k -keyalg RSA -keysize 2048 \
    -validity 2 -dname "$dn" -storepass changeit -keypass changeit 2>/dev/null
  cp "$first" "$work/resigned.apk"
  "$apksigner" sign --ks "$other" --ks-pass pass:changeit --key-pass pass:changeit "$work/resigned.apk"
  rm -f "$other"
  if [ "$dn" = "CN=Someone Else" ]; then
    expect_fail_msg "mixed signing certificates" "APKs are not all signed by the same certificate" \
      bash tools/release/verify_signature.sh "$work/neg.txt" -- "$work/resigned.apk" "$work"/release/*.apk
  else
    expect_fail_msg "Android debug certificate" "is signed with an Android debug certificate" \
      bash tools/release/verify_signature.sh "$work/neg.txt" -- "$work/resigned.apk"
  fi
done
rm -f "$work/resigned.apk"

echo "== no debug-info in the release files"
for staged in "$work/release"/*; do
  case "$(basename "$staged" | tr '[:upper:]' '[:lower:]')" in
    *symbols*|*debug-info*) echo "FAIL: symbols staged"; exit 1 ;;
  esac
done
ls "$work/debug-info"

echo "== stage publish (with a fake gh): checks, then the draft release"
fake="$work/fakebin"
mkdir -p "$fake" "$work/pub"
cat > "$fake/gh" <<'GH'
#!/usr/bin/env bash
# Fake gh: records calls; FAKE_TAG_SHA is what the tag "points at" now.
echo "gh $*" >> "$FAKE_GH_LOG"
case "$1 $2" in
  "release view") exit 1 ;;
  "release create") exit 0 ;;
  "api --paginate") echo "refs/tags/v0.0.1" ;;
  "api repos/"*) echo "$FAKE_TAG_SHA" ;;
  *) exit 0 ;;
esac
GH
chmod +x "$fake/gh"
rm -rf "$work/pub/release"
cp -r "$work/release" "$work/pub/release"
verified_sha="$(printf 'a%.0s' $(seq 1 40))"
moved_sha="$(printf 'b%.0s' $(seq 1 40))"
sums="$(grep '^sums_sha256=' "$GITHUB_OUTPUT" | cut -d= -f2)"
cert="$(grep '^cert_sha256=' "$GITHUB_OUTPUT" | cut -d= -f2)"
pub_env=(PATH="$fake:$PATH" FAKE_GH_LOG="$work/gh.log" GH_REPO=example/example
  SHA="$verified_sha" RECORDED_SUMS_SHA256="$sums" RECORDED_CERT_SHA256="$cert")
root="$(pwd)"
# The publish stage, run in the staged release directory; VAR=value arguments
# override the environment above.
publish_stage() {
  (cd "$work/pub" && env "${pub_env[@]}" "$@" bash "$root/tools/release/stage.sh" publish)
}

: > "$work/gh.log"
expect_fail "tag moved after verification" publish_stage FAKE_TAG_SHA="$moved_sha"
must_log 'Tag moved after verification' "message says the tag moved"
if grep -q 'release create' "$work/gh.log"; then echo "FAIL: release created although the tag moved"; exit 1; fi

expect_fail "SHA256SUMS.txt changed between jobs" publish_stage FAKE_TAG_SHA="$verified_sha" \
  RECORDED_SUMS_SHA256="$wrong$wrong"
expect_fail "certificate digest changed between jobs" publish_stage FAKE_TAG_SHA="$verified_sha" \
  RECORDED_CERT_SHA256="$wrong"
pub_apks=("$work"/pub/release/*.apk)
first_pub="${pub_apks[0]}"
printf 'x' >> "$first_pub"
expect_fail "an APK changed between jobs" publish_stage FAKE_TAG_SHA="$verified_sha"
cp "$first" "$first_pub"
publish_stage FAKE_TAG_SHA="$verified_sha" >/dev/null
grep -q 'release create v0.0.0 --draft --verify-tag' "$work/gh.log" || { echo "FAIL: no draft release call"; exit 1; }
echo "ok: draft release created when the tag and files match"
stages_run+=(publish)

echo "== the dry run ran every stage release.yml calls"
ran="$(printf '%s\n' "${stages_run[@]}" | sort -u | tr '\n' ' ')"
[ "$ran" = "$workflow_stages" ] || {
  echo "FAIL: release.yml stages (${workflow_stages}) differ from the stages run here (${ran})"
  exit 1
}
echo "ok: same stages (${ran})"
echo "Dry run complete. Certificate SHA-256: $(cat "$work/release/SIGNING-CERT-SHA256.txt")"

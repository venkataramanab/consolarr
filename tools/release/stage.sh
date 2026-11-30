#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Usage: stage.sh <plan|create-tag|tag|prepare|build|verify|cleanup|publish>
#
# The single place that knows the arguments of every tools/release/* script.
# release.yml runs `bash tools/release/stage.sh <stage>` for each step, and
# dry_run.sh runs the very same command, so the dry run cannot drift from the
# workflow (dry_run.sh also fails if release.yml calls anything else).
#
# Environment: TAG (every stage but cleanup), RUNNER_TEMP (scratch root),
# GITHUB_REF/GITHUB_OUTPUT/GITHUB_STEP_SUMMARY (plan, create-tag, tag, verify,
# publish), the four signing secrets (prepare), EXPECTED_CERT_SHA256 (verify),
# SHA, GH_REPO, RECORDED_SUMS_SHA256, RECORDED_CERT_SHA256 (publish).
# plan: GITHUB_EVENT_NAME, GITHUB_SHA, VERSION (manual runs), GH_TOKEN, GH_REPO.
# create-tag: SHA, GH_TOKEN, GH_REPO. tag: CREATED_SHA (only when this run
# created the tag).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
stage="${1:?usage: stage.sh <plan|create-tag|tag|prepare|build|verify|cleanup|publish>}"
tmp="${RUNNER_TEMP:?RUNNER_TEMP must be set}"
android_dirs=(apps/consolarr/android apps/consolarr_play/android)
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
output="${GITHUB_OUTPUT:-/dev/null}"

# Must run before TAG is printed anywhere. Never echoes the value.
require_valid_tag() {
  if ! [[ "${TAG:-}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "::error::The tag is not of the form vMAJOR.MINOR.PATCH." >&2
    exit 1
  fi
}

# Must run before VERSION is printed anywhere. Never echoes the value.
require_valid_version() {
  if ! [[ "${VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "::error::The version is not of the form MAJOR.MINOR.PATCH." >&2
    exit 1
  fi
}

require_valid_sha() { # <sha>
  if ! [[ "$1" =~ ^[0-9a-f]{40}$ ]]; then
    echo "::error::Invalid commit." >&2
    exit 1
  fi
}

# The CI checks that must have succeeded on the commit before a tag is
# created from it. Exactly the job names in ci.yml (and the main ruleset).
required_checks=(
  "Format, analyze, lints, SPDX, l10n"
  "Unit, widget and golden tests"
  "Secrets, dependencies, licences, semgrep, repo guard"
  "Lint workflows"
  "Build consolarr (debug + release size gate)"
  "Build consolarr_play (debug + release size gate)"
)

# The commit passed as $1 must be the current head of main (read from the API,
# not from the checkout).
require_main_head() { # <sha>
  local head
  head="$(gh api "repos/${GH_REPO}/git/ref/heads/main" --jq .object.sha)" || {
    echo "::error::Could not read the main branch." >&2
    exit 1
  }
  if [ "$head" != "$1" ]; then
    echo "::error::This commit is not the current head of main. Run the workflow again on the latest main." >&2
    exit 1
  fi
}

# The tag must not exist yet (exact match; "v1.2.3" is a prefix of "v1.2.30").
require_tag_absent() {
  local refs
  refs="$(gh api --paginate "repos/${GH_REPO}/git/matching-refs/tags/${TAG}" --jq '.[].ref')" || {
    echo "::error::Could not list the tags." >&2
    exit 1
  }
  if printf '%s\n' "$refs" | grep -qxF -- "refs/tags/${TAG}"; then
    echo "::error::The tag ${TAG} already exists. To rebuild it, run this workflow again with the tag itself chosen as the branch or tag to run from, and enter the same version." >&2
    exit 1
  fi
}

# Every required check must have a completed, successful check run of GitHub
# Actions on the commit passed as $1. A missing, queued, running or failed one
# fails.
require_green_checks() { # <sha>
  local runs name found bad=0
  runs="$(gh api --paginate "repos/${GH_REPO}/commits/${1}/check-runs?per_page=100&filter=latest" \
    --jq '.check_runs[] | select(.app.slug == "github-actions") | [.name, .status, (.conclusion // "")] | @tsv')" || {
    echo "::error::Could not read the check runs." >&2
    exit 1
  }
  for name in "${required_checks[@]}"; do
    found="$(printf '%s\n' "$runs" | NAME="$name" awk -F'\t' '$1 == ENVIRON["NAME"] { print $2 "/" $3 }')"
    if [ -z "$found" ]; then
      echo "::error::Required check is missing: ${name}" >&2
      bad=1
    elif printf '%s\n' "$found" | grep -qvx 'completed/success'; then
      echo "::error::Required check has not succeeded: ${name}" >&2
      bad=1
    fi
  done
  [ "$bad" = 0 ] || exit 1
}

case "$stage" in
  plan)
    # Decides what kind of run this is, before anything else is trusted. A
    # manual run validates VERSION first and never prints it unvalidated.
    event="${GITHUB_EVENT_NAME:-}"
    if [ "$event" = workflow_dispatch ]; then
      require_valid_version
      if [ "${TAG:-}" != "v${VERSION}" ]; then
        echo "::error::The tag does not match the version." >&2
        exit 1
      fi
    fi
    require_valid_tag
    if [ "${GITHUB_REF:-}" = "refs/tags/${TAG}" ]; then
      # A pushed tag, or a manual re-run started from the tag itself.
      echo "Release run for the existing tag ${TAG}."
      echo "mode=existing" >> "$output"
      exit 0
    fi
    if [ "$event" != workflow_dispatch ] || [ "${GITHUB_REF:-}" != "refs/heads/main" ]; then
      echo "::error::Run this workflow on the main branch (to release a new version), or from the existing version tag (to rebuild it)." >&2
      exit 1
    fi
    : "${GH_REPO:?}" "${GITHUB_SHA:?}"
    sha="$GITHUB_SHA"
    require_valid_sha "$sha"
    if [ "$(git rev-parse HEAD)" != "$sha" ]; then
      echo "::error::Checked-out commit is not the commit of this run." >&2
      exit 1
    fi
    version="$(bash "$here/check_version.sh" "$TAG" apps/consolarr/pubspec.yaml apps/consolarr_play/pubspec.yaml)"
    require_main_head "$sha"
    require_green_checks "$sha"
    require_tag_absent
    echo "Version ${version} is the head of main (${sha}) and all required checks passed."
    echo "mode=create" >> "$output"
    echo "sha=${sha}" >> "$output"
    ;;

  create-tag)
    # The only stage that writes: an annotated tag on the verified commit,
    # through the API. Everything is checked again right before writing.
    require_valid_tag
    : "${SHA:?}" "${GH_REPO:?}"
    require_valid_sha "$SHA"
    require_main_head "$SHA"
    require_tag_absent
    tag_object="$(gh api -X POST "repos/${GH_REPO}/git/tags" \
      -f tag="$TAG" -f message="Consolarr ${TAG}" -f object="$SHA" -f type=commit \
      -f 'tagger[name]=github-actions[bot]' \
      -f 'tagger[email]=41898282+github-actions[bot]@users.noreply.github.com' \
      --jq .sha)"
    require_valid_sha "$tag_object"
    gh api -X POST "repos/${GH_REPO}/git/refs" -f ref="refs/tags/${TAG}" -f sha="$tag_object" >/dev/null
    current="$(gh api "repos/${GH_REPO}/commits/${TAG}" --jq .sha)"
    if [ "$current" != "$SHA" ]; then
      echo "::error::The new tag does not point at the verified commit." >&2
      exit 1
    fi
    echo "Created the annotated tag ${TAG} on ${SHA}."
    echo "tag=${TAG}" >> "$output"
    echo "sha=${SHA}" >> "$output"
    ;;

  tag)
    require_valid_tag
    # The code that runs must be the code at the tag. A manual re-run has to be
    # started from the tag itself; the one other case is the run that has just
    # created the tag from main (CREATED_SHA is that run's commit).
    if [ -n "${CREATED_SHA:-}" ]; then
      require_valid_sha "$CREATED_SHA"
      if [ "${GITHUB_REF:-}" != "refs/heads/main" ] || [ "$(git rev-parse "refs/tags/${TAG}^{commit}")" != "$CREATED_SHA" ]; then
        echo "::error::The created tag does not point at the commit of this run."
        exit 1
      fi
    elif [ "${GITHUB_REF:-}" != "refs/tags/${TAG}" ]; then
      echo "::error::Run this workflow from the tag ${TAG}."
      exit 1
    fi
    version="$(bash "$here/check_version.sh" "$TAG" apps/consolarr/pubspec.yaml apps/consolarr_play/pubspec.yaml)"
    sha="$(git rev-parse "refs/tags/${TAG}^{commit}")"
    if [ "$sha" != "$(git rev-parse HEAD)" ]; then
      echo "::error::Checked-out commit is not the tag commit."
      exit 1
    fi
    git fetch --no-tags origin main:refs/remotes/origin/main
    if ! git merge-base --is-ancestor "$sha" refs/remotes/origin/main; then
      echo "::error::Tag ${TAG} (${sha}) is not on main."
      exit 1
    fi
    echo "Tag ${TAG} is on main and matches version ${version}."
    echo "sha=${sha}" >> "$output"
    echo "version=${version}" >> "$output"
    ;;

  prepare)
    bash "$here/prepare_signing.sh" "$tmp/signing" "${android_dirs[@]}"
    ;;

  build)
    require_valid_tag
    bash "$here/build_release.sh" "$TAG" "$tmp/release" "$tmp/debug-info"
    ;;

  verify)
    require_valid_tag
    export APKSIGNER="${APKSIGNER:-${ANDROID_HOME:-}/build-tools/35.0.0/apksigner}"
    cd "$tmp/release"
    bash "$here/verify_signature.sh" SIGNING-CERT-SHA256.txt -- ./*.apk
    sha256sum -- ./*.apk | sed 's|  \./|  |' > SHA256SUMS.txt
    cat SHA256SUMS.txt
    sums="$(sha256sum SHA256SUMS.txt | cut -d' ' -f1)"
    cert="$(cat SIGNING-CERT-SHA256.txt)"
    {
      echo "sums_sha256=${sums}"
      echo "cert_sha256=${cert}"
    } >> "$output"
    {
      echo "### Release ${TAG}"
      echo "Signing certificate SHA-256: \`${cert}\`"
      echo '```'
      cat SHA256SUMS.txt
      echo '```'
    } >> "$summary"
    ;;

  cleanup)
    bash "$here/cleanup_signing.sh" "$tmp/signing" "${android_dirs[@]}"
    ;;

  publish)
    require_valid_tag
    bash "$here/publish_release.sh" release
    ;;

  *)
    echo "Unknown stage." >&2
    exit 2
    ;;
esac

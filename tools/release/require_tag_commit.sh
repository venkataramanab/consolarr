#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Usage: require_tag_commit.sh <tag> <sha>
#
# Fails unless the refs/tags/<tag> reference exists, points at an ANNOTATED tag
# object, and that tag object points at the commit <sha>. Reads the tag
# namespace explicitly (git/ref/tags), never `commits/<tag>`, which a branch
# named like the tag could shadow. A lightweight tag (the ref points straight
# at a commit) is refused. Needs `gh`, GH_REPO.
set -euo pipefail

tag="${1:?usage: require_tag_commit.sh <tag> <sha>}"
sha="${2:?usage: require_tag_commit.sh <tag> <sha>}"
: "${GH_REPO:?}"

if ! [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || ! [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then
  echo "::error::Invalid tag or commit." >&2
  exit 1
fi

ref="$(gh api "repos/${GH_REPO}/git/ref/tags/${tag}" --jq '[.object.type, .object.sha] | @tsv')" || {
  echo "::error::Could not read the tag." >&2
  exit 1
}
ref_type="${ref%%$'\t'*}"
ref_sha="${ref#*$'\t'}"
if [ "$ref_type" != tag ]; then
  echo "::error::The tag is not an annotated tag." >&2
  exit 1
fi
if ! [[ "$ref_sha" =~ ^[0-9a-f]{40}$ ]]; then
  echo "::error::Invalid tag object." >&2
  exit 1
fi

obj="$(gh api "repos/${GH_REPO}/git/tags/${ref_sha}" --jq '[.object.type, .object.sha] | @tsv')" || {
  echo "::error::Could not read the tag object." >&2
  exit 1
}
if [ "${obj%%$'\t'*}" != commit ] || [ "${obj#*$'\t'}" != "$sha" ]; then
  echo "::error::The tag does not point at the verified commit." >&2
  exit 1
fi

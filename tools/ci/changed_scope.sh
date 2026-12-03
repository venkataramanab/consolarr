#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Prints `code=false` only when this is a pull request and EVERY changed file
# is documentation or agent metadata; otherwise `code=true`. CI uses it to skip
# the heavy steps (Flutter setup, analysis, tests, builds) of docs-only pull
# requests; the supply-chain, workflow-lint, SPDX, suppression and
# analysis-options checks never depend on it.
#
# Fail-safe by construction: a push, a missing parent commit, a failing git
# call, an empty diff or any path that is not on the list gives `code=true`.
#
# Usage: changed_scope.sh            (pull request checkout, fetch-depth >= 2:
#                                     diffs HEAD^1 against HEAD, the merge
#                                     commit against the base)
#        changed_scope.sh --stdin    (NUL-separated paths on stdin; for tests)
set -uo pipefail

# True (0) when a path is docs-only. `*` in a case pattern also matches `/`.
is_docs_path() {
  case "$1" in
    # An app test reads README.md, so a README anywhere counts as code.
    README.md | */README.md) return 1 ;;
    docs/*) return 0 ;;
    .github/ISSUE_TEMPLATE/* | .github/pull_request_template.md) return 0 ;;
    .agents/* | .claude/* | .mcp.json | LICENSE) return 0 ;;
    # Markdown counts only at the repository root: a markdown file under
    # apps/ or packages/ could be an asset or a test input.
    */*) return 1 ;;
    *.md) return 0 ;;
    *) return 1 ;;
  esac
}

# Reads NUL-separated paths on stdin and prints the verdict.
classify() {
  local n=0 path
  while IFS= read -r -d '' path; do
    n=$((n + 1))
    if ! is_docs_path "$path"; then
      echo "code=true"
      return 0
    fi
  done
  if [ "$n" -eq 0 ]; then
    echo "code=true"
  else
    echo "code=false"
  fi
}

if [ "${1:-}" = "--stdin" ]; then
  classify
  exit 0
fi

if [ "${GITHUB_EVENT_NAME:-}" != "pull_request" ]; then
  echo "code=true"
  exit 0
fi

# --no-renames: a rename out of a code path must list its old path too. The
# list goes through a file so that git's own exit status is checked.
list_file=$(mktemp) || { echo "code=true"; exit 0; }
trap 'rm -f "$list_file"' EXIT
if ! git diff --name-only --no-renames -z HEAD^1 HEAD >"$list_file" 2>/dev/null; then
  echo "code=true"
  exit 0
fi
classify <"$list_file"

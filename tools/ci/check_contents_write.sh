#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Usage: check_contents_write.sh [workflows-dir]   (default .github/workflows)
#
# GitHub Actions is on the version-tag ruleset's bypass list (docs/releasing.md),
# so any job with `contents: write` could create a version tag. Allowed:
#   - release.yml: only the jobs `create-tag` and `publish`;
#   - every other workflow: no job at all.
# A top-level `permissions:` block that grants it, `write-all` and the inline
# `{ contents: write }` form count as a grant too. Needs only python3.
set -euo pipefail

python3 -I - "${1:-.github/workflows}" <<'PY'
import glob
import os
import re
import sys

root = sys.argv[1]
files = sorted(glob.glob(os.path.join(root, "*.yml")) + glob.glob(os.path.join(root, "*.yaml")))
if not files:
    print(f"FAIL: no workflow files found in {root}")
    sys.exit(1)

grant = re.compile(r"(\bcontents:\s*write\b|\bpermissions:\s*write-all\b)")
release_ok = {"create-tag", "publish"}
failures = []
for path in files:
    allowed = release_ok if os.path.basename(path) == "release.yml" else set()
    in_jobs, job = False, "(top level)"
    for lineno, raw in enumerate(open(path, encoding="utf-8"), 1):
        line = raw.rstrip("\n")
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(line) - len(line.lstrip(" "))
        if indent == 0:
            in_jobs = stripped == "jobs:"
            job = "(top level)"
        elif in_jobs and indent == 2 and stripped.endswith(":"):
            job = stripped[:-1]
        code = re.sub(r"\s+#.*$", "", stripped)
        if grant.search(code) and job not in allowed:
            failures.append(f"{path}:{lineno}: {job} grants contents: write")
for f in failures:
    print("FAIL: " + f)
if failures:
    print("Only release.yml jobs create-tag and publish may have contents: write (GitHub Actions can bypass the tag ruleset).")
sys.exit(1 if failures else 0)
PY

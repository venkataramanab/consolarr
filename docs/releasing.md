<!-- SPDX-License-Identifier: GPL-3.0-or-later -->

# Releasing Consolarr

Releases are built and signed by `.github/workflows/release.yml` and published
to **GitHub Releases only**. The workflow creates a **draft** release; the
owner reviews and publishes it by hand. No agent or contributor ever needs to
see the signing key.

```text
Run 1: Run workflow on main + version
       plan -> create tag (annotated) -> dispatch Run 2 on the tag; Run 1 ends

Run 2 (ref refs/tags/vX.Y.Z), or a pushed tag vX.Y.Z:
       plan -> verify (tag on main, matches pubspecs)
            -> build and sign   (environment "release": manual approval)
            -> build provenance (attestation)
            -> draft GitHub Release (APKs, SHA256SUMS.txt, cert digest)
```

Only a run whose ref is the tag builds, signs or publishes. The run on `main`
never touches the secrets, so the `release` environment stays tag-only.

A release starts either from a terminal (push a tag) or from your phone (Run
workflow on `main`, typing only the version): see
[Release from your phone](#release-from-your-phone).

## One-time setup (owner)

### 1. Create the keystore on your own machine

Do this on a machine you trust, never in CI and never in the repository.

```sh
keytool -genkeypair -v \
  -keystore consolarr-release.p12 -storetype PKCS12 \
  -alias consolarr -keyalg RSA -keysize 4096 -validity 10000 \
  -dname "CN=Consolarr, O=Consolarr"
```

`keytool` asks for a password. Use a long random one (a password manager can
generate it). Use the same password for the store and the key (PKCS12 does not
support different ones).

Encode it for the secret:

```sh
base64 -w0 consolarr-release.p12 > consolarr-release.p12.base64   # Linux
base64 -i consolarr-release.p12 | tr -d '\n' > consolarr-release.p12.base64   # macOS
```

Where to keep things:

- Keep the `.p12` and its password in your password manager (or an encrypted
  volume), **and** make at least one **offline backup** (an encrypted USB stick
  or printed password in a safe, kept somewhere other than the primary copy).
- Delete the `.base64` file once the secret is saved.
- Never commit a keystore, not even a test one. `*.p12`, `*.jks`, `*.keystore`
  and `key.properties` are git-ignored, and gitleaks and the repo guard run in
  CI.

Print the certificate digest once. Every digest in the workflow, the release
files and these docs is **lowercase hex without colons**, so convert it the
same way:

```sh
keytool -list -v -keystore consolarr-release.p12 -alias consolarr \
  | grep 'SHA256:' | sed 's/.*SHA256: //' | tr -d ':' | tr 'A-F' 'a-f'
```

Keep the 64-character result: it is the value of the repository variable in
step 3.

### 2. Create the `release` environment and its secrets

Repository **Settings > Environments > New environment**, named exactly
`release`. Under **Environment secrets** (not repository secrets, and not
variables) add:

| Secret | Value |
| --- | --- |
| `KEYSTORE_BASE64` | Contents of `consolarr-release.p12.base64` |
| `KEYSTORE_PASSWORD` | The keystore password |
| `KEY_ALIAS` | `consolarr` |
| `KEY_PASSWORD` | The key password (same as the store password for PKCS12) |

The password values must not contain line breaks.

### 3. Pin the signing certificate (repository variable)

Right after creating the secrets, add the digest from step 1 as a repository
**variable** (not a secret; the digest is public): **Settings > Secrets and
variables > Actions > Variables > New repository variable**, named exactly
`RELEASE_CERT_SHA256`.

The build then fails unless every APK is signed with exactly that
certificate, which protects against a swapped or wrongly generated keystore.
While the variable is empty the build only emits a `::warning::` and
continues, so the **first release can bootstrap**: after it, compare
`SIGNING-CERT-SHA256.txt` with your own record and set the variable before
the next release. The value may be given with or without colons and in any
case; it is normalised (colons and spaces removed, lowercase) before comparing.

### 4. Protect the environment

On the same page:

- **Required reviewers:** add yourself (the owner). Every release then waits
  for your manual approval before any job can read the secrets.
- **Deployment branches and tags:** choose *Selected branches and tags* and add
  a tag rule `v*.*.*`. Jobs that run from anything but a version tag cannot use
  the environment, so the secrets are out of reach of pull requests, forks and
  every branch, `main` included. **Do not add branches.** Releasing from your
  phone does not need one: the run on `main` only creates the tag and starts a
  second run on it, and that second run is what uses the environment.
- Leave "Allow administrators to bypass" off if you do not need it.

Also restrict who can push tags: **Settings > Rules > Rulesets** > new tag
ruleset targeting `v*.*.*`, restricting creation to maintainers. If you do,
the workflow must be allowed to create tags too: see
[Tag ruleset](#tag-ruleset-let-github-actions-create-the-tag).

## Release from your phone

Needs only the GitHub mobile app or a mobile browser. Do **not** use GitHub's
"Create a new release" screen to make the tag: it would create the release
before the workflow runs and break the draft step. Let the workflow make the tag.

1. Bump `version:` in **both** pubspecs and merge it to `main` (as in
   [Releasing](#releasing)), then wait until the checks on the merge commit
   have finished: the workflow refuses to start while one is pending.
2. Open the repository, **Actions > Release > Run workflow**.
3. Set **Branch** to `main`, type the version **without the `v`** (for
   example `0.1.2`) and tap **Run workflow**. (This input used to be `-f tag=`
   in `gh workflow run`; it is now `-f version=`, the version without the `v`.)
4. **Run 1** checks `main` and its CI, creates the tag and starts **run 2** on
   the tag, then ends. Its summary names run 2 and links it (best effort; if
   there is no link, open **Actions > Release** and take the newest run whose
   branch is the tag).
5. Open **run 2** and **approve** the `release` deployment there (the build job
   waits for you). Run 1 never asks for approval. Check that run 2 is for the
   version you typed.
6. When run 2 finishes, open **Releases**, review the **draft** (APKs,
   `SHA256SUMS.txt`, `SIGNING-CERT-SHA256.txt`, notes), compare the certificate
   digest with your record, then tap **Publish release**.

What the run checks before it creates the tag (the `plan` and `create-tag`
jobs; any failure stops the run and nothing is created):

- the version is `MAJOR.MINOR.PATCH` (checked first, before it is printed
  anywhere; it reaches scripts only through `env:`);
- the run is on the `main` branch (any other branch or ref is refused);
- the version equals the `version:` of **both** pubspecs on `main`, ignoring
  `+BUILD`;
- the run's commit is the **current head of `main`**, read again from the API
  (and once more right before the tag is written);
- all six required CI checks have **succeeded** on that commit: *Format,
  analyze, lints, SPDX, l10n*; *Unit, widget and golden tests*; *Secrets,
  dependencies, licences, semgrep, repo guard*; *Lint workflows*; *Build
  consolarr (debug + release size gate)* and *Build consolarr_play (debug +
  release size gate)*. A missing, queued, running or failed one fails the run;
- the tag `vX.Y.Z` does **not exist yet**. If it does, the run fails with a
  message: use the existing-tag path below instead.

Then the `create-tag` job creates an **annotated** tag `vX.Y.Z` (message
`Consolarr vX.Y.Z`, tagger `github-actions[bot]`) on that exact commit through
the API. It checks the CI checks, the head of `main` and the absent tag once
more right before writing, and reads the tag back from the tag namespace
(`git/ref/tags`, never `commits/vX.Y.Z`, which a branch of the same name could
shadow) to prove it is annotated and points at the verified commit.

A tag made with the workflow's token does not start a run, so the `dispatch`
job (`actions: write` and nothing else, no checkout, no secrets) runs
`gh workflow run release.yml --ref vX.Y.Z -f version=X.Y.Z`. Run 1 ends there.
Run 2 has the ref `refs/tags/vX.Y.Z`, so `plan` reports an existing tag and the
same path as a pushed tag runs: verify, build and sign (approval), attestation,
draft release. Only one release per version runs at a time (a shared
concurrency group; run 2 waits for run 1 to finish, which takes seconds).

**Why run 2's actor is `github-actions[bot]`.** Run 2 is started with the
workflow's `GITHUB_TOKEN`, so GitHub records the bot as its actor, not you.
That is deliberate and harmless: the approval gate is the environment's
required reviewer (you), who is not the actor, and the only inputs are a tag
that run 1 verified and the version. A `workflow_dispatch` made with
`GITHUB_TOKEN` does start a run; it is the documented exception to the rule
that events caused by `GITHUB_TOKEN` do not start new runs (see GitHub's
[Triggering a workflow, "Triggering a workflow from a workflow"](https://docs.github.com/en/actions/using-workflows/triggering-a-workflow#triggering-a-workflow-from-a-workflow)).
If the dispatch is ever refused, run 1 fails at `dispatch` with the tag already
created: start **Release > Run workflow** from the tag yourself (see
[Rebuilding a tag that exists](#rebuilding-a-tag-that-exists)).

### Tag ruleset: let GitHub Actions create the tag

If a tag ruleset on `v*.*.*` restricts **creation**, the workflow's token is
blocked too and `create-tag` fails with a rule violation. Add the workflow to
the ruleset's bypass list: **Settings > Rules > Rulesets**, open the tag
ruleset, **Bypass list > Add bypass**, choose **GitHub Actions** (the
`github-actions` integration), save. Keep the restriction for everyone else.

**Trade-off.** The bypass is for the GitHub Actions app as a whole, not for one
workflow: any workflow job with `contents: write` can then create a `v*.*.*`
tag. A tag alone does not reach the signing secrets (the `release` environment
needs the tag-only rule, the required reviewer and a run on that tag, and the
verify job requires the tag to be on `main` and to match the pubspecs), but it
does start a release run you would have to refuse. So the grants are fenced by
a CI guard (`tools/ci/check_contents_write.sh`, run by the repo guard and again
by the release dry run, with negative self-tests): no workflow other than
`release.yml` may grant `contents: write`, and in `release.yml` only the
`create-tag` and `publish` jobs may. Review any change to that guard or to a
workflow's `permissions` as a change to who can create release tags.

### Rebuilding a tag that exists

If `vX.Y.Z` already exists (a failed run, or you pushed it yourself), run
**Release > Run workflow** with the **tag as the branch or tag to run from**
(the same selector as the branch) and the same version (`gh workflow run
release.yml --ref vX.Y.Z -f version=X.Y.Z`; the input is `version`, no longer
`tag`). Starting it from `main`
is refused when the tag exists, and starting it from the tag is refused when it
does not match the version. If a draft already exists, delete the draft first
(keep the tag).

## Releasing

The terminal path, an alternative to the phone path above: you push the tag
yourself and the same workflow takes over.

Before the first release, finish step 3 as far as you can; after it, set
`RELEASE_CERT_SHA256`.

1. Bump `version:` (`MAJOR.MINOR.PATCH+BUILD`) in **both**
   `apps/consolarr/pubspec.yaml` and `apps/consolarr_play/pubspec.yaml` and
   merge it to `main`. Increase `+BUILD` on every release.
2. Tag the merge commit and push the tag:

   ```sh
   git switch main && git pull
   git tag -s vX.Y.Z -m "Consolarr vX.Y.Z"    # or: git tag -a
   git push origin vX.Y.Z
   ```

3. The workflow first checks that the tag is on `main` and that `vX.Y.Z`
   equals the `version:` of both pubspecs. A mismatch fails the run.
4. Open the run in the **Actions** tab and **approve** the `release` deployment
   after checking that the run is for the tag you pushed.
5. When it finishes, open **Releases**. A **draft** exists with:
   - `consolarr-vX.Y.Z-arm64-v8a.apk`, `consolarr-vX.Y.Z-armeabi-v7a.apk` and
     the same two for `consolarr_play`;
   - `SHA256SUMS.txt` and `SIGNING-CERT-SHA256.txt` (the signing certificate's
     SHA-256 digest);
   - generated notes covering the commits since the previous tag.
6. Compare the digest in `SIGNING-CERT-SHA256.txt` with the one you recorded
   in step 1, edit the notes, then **Publish release**.

Re-running: use **Re-run jobs** on the failed run, or start **Release** with
*Run workflow* choosing the **tag as the ref** and entering its version without
the `v`. A run from a branch other than `main` is refused, and from `main` it
creates a new tag (and refuses if the tag exists). If a draft for the tag already exists,
delete the draft first (keep the tag). The obfuscation symbols
(`debug-info-<tag>`, kept 90 days) are a workflow artifact, never a release
asset; keep them if you need to symbolicate a crash.

If a run fails **before the draft release is created** (for example a workflow
bug), nothing was published, so the fix is to move the tag. Merge the fix to
`main`, then delete the tag and re-tag the same version on the fixed commit:

```sh
git push origin :refs/tags/vX.Y.Z                        # delete the remote tag
git tag -d vX.Y.Z                                        # delete the local tag
git switch main && git pull
git tag -a vX.Y.Z <sha> -m "Consolarr vX.Y.Z"            # <sha>: the fixed main commit
git push origin vX.Y.Z
```

This is **only safe while no release for that tag has been published** (no
draft, or a draft you delete first). Once a release is public, never move or
reuse its tag: bump the version and tag a new one.

Per-ABI APKs are published (arm64 for current phones, armeabi-v7a for older
ones). There is no universal APK: each APK must stay inside the 20 MiB size
gate, and mixing split and universal builds would give different version codes
and break upgrades.

### What the workflow guarantees

- Triggers: only version tags and manual runs; never `pull_request`.
- Permissions: `contents: read` by default; the `plan` job also has
  `checks: read`; the `create-tag` and publish jobs alone have
  `contents: write` (a CI guard enforces it); the `dispatch` job alone has
  `actions: write`; the provenance job alone has `id-token: write` and
  `attestations: write`.
- Nothing that touches the signing secrets trusts a branch ref: `verify`,
  `build`, `attest` and `publish` run only when the run's ref is the tag, and
  the `release` environment allows only the tag rule.
- The keystore is decoded to a `600` file in the runner's temp directory, and
  secrets reach scripts only through environment variables. The signing step
  runs before the toolchain setup, so a missing secret fails in seconds.
- Gradle reads `key.properties` through `rootProject.file`, so the workflow
  writes one per app under `apps/*/android/` (mode `600`, git-ignored). Both it
  and the keystore are wiped (`shred`, then removed) by an `if: always()` step
  right after the signatures are verified, **before any artifact upload**, and
  again by a final `if: always()` step.
- The signature is verified with `apksigner` (build-tools 35, `--min-sdk-version
  26`): the v2 **and** v3 schemes must both verify, a debug certificate or two
  different certificates fail the run, and the certificate must equal the pinned
  `RELEASE_CERT_SHA256` (step 3).
- The publish job re-checks the artifact against the SHA-256 sums the build job
  recorded as job outputs, and that the tag still points at the commit the
  verify job checked, before it creates the draft.
- The tag and the version are validated (`vMAJOR.MINOR.PATCH`) as the first
  statement of the first step, before they are printed anywhere. No
  `${{ }}` expression appears inside a `run:` line (the dry run fails
  otherwise).
- Only users with write access to the repository can run the workflow. A
  manual run can only release the head of `main` with green checks and a
  version equal to the pubspecs.
- Same gates as CI: hardened merged manifest and 20 MiB size budget.
- `.github/workflows/release-dry-run.yml` runs this exact path on pull requests
  that touch it, with a throwaway keystore generated at runtime. Each workflow
  step is a single `bash tools/release/stage.sh <stage>` call, and the dry run
  runs the same command lines (it fails if `release.yml` calls anything else).
  Its negative tests cover: a wrong pinned digest, a v1-only signature, mixed
  and debug certificates, a moved tag, files changed between jobs, invalid
  tags and missing secrets, and, for the manual run (stages `plan` and
  `create-tag`, with a fake `gh`): a bad version, a version that differs from
  the pubspecs, a run from another ref, a commit that is not the head of
  `main`, a missing, running or failed required check (also one reported by a
  look-alike app, and one that turns red between `plan` and `create-tag`) and
  a tag that exists. It also covers a lightweight tag and a branch named like
  the tag (both refused by the tag-namespace read), a run on a branch even
  with the old `CREATED_SHA`, and the shape of `release.yml` (the dispatch job
  is `actions: write` only, the build chain runs only on the tag, no
  `${{ }}` in a `run:` line or block).
  It also fails if a `release.yml` job runs a `tools/release/` script without an
  earlier `actions/checkout` step in the same job (`check_workflow_checkout.sh`,
  with a negative self-test).

Threat notes that need no code change: a heap dump of the runner process could
expose the secrets during the build (the environment's required reviewer and
tag-only rule are the control); and `shred` on the runner's copy-on-write disk
is best effort, the runner VM is discarded after the job.

## Verifying a release (for users)

```sh
sha256sum -c SHA256SUMS.txt --ignore-missing      # checksums of what you downloaded
apksigner verify --print-certs consolarr-vX.Y.Z-arm64-v8a.apk
gh attestation verify consolarr-vX.Y.Z-arm64-v8a.apk --repo venkataramanab/consolarr
```

The `SHA-256 digest` printed by `apksigner` (lowercase hex, no colons; convert
with `tr -d ':' | tr 'A-F' 'a-f'` if your tool prints colons) must equal the
signing certificate digest published in [SECURITY.md](../SECURITY.md) and the README (added after
the first release) and in `SIGNING-CERT-SHA256.txt`. Android itself refuses to
install an update signed with a different certificate. In **Obtainium** or
similar, pin that digest. A checksum file next to the APK only proves a download
was not corrupted; the certificate digest, published somewhere else, is what
proves who signed it.

`gh attestation verify` checks the build provenance: the APK was built by the
`release.yml` workflow of this repository from the tagged commit.

## Recovery: if the key is lost

Android only accepts an update signed with the **same** certificate. If the
keystore and all backups are lost, nothing can fix existing installs: you can
only publish under a new key, and users must **uninstall and reinstall** (and
set the app up again, because uninstalling deletes its data). Hence the offline
backup. Before that, check the password manager, the backups and any old
machines.

## Rotation and compromise

- **Routine rotation of the secrets** (a password change): re-encode the
  keystore with the new password, update the four environment secrets (the
  certificate and `RELEASE_CERT_SHA256` stay the same), and run the dry run.
- **Suspected compromise** (a leaked secret, a leaked keystore, a hostile
  approval):
  1. Remove the environment secrets and the `RELEASE_CERT_SHA256` variable
     and disable the workflow.
  2. Delete any draft or release you did not make; revoke the tokens and
     reviewers that were involved.
  3. Generate a **new** keystore (step 1, with a new alias if you like), set
     the new secrets, and publish a security advisory with the new certificate
     digest, the old one and the affected versions.
  4. Because the old certificate cannot be revoked on devices, users have to
     uninstall and reinstall to move to the new key. Tell them so in the
     advisory, and update the digest in `SECURITY.md` and the README.
- Never paste secrets into issues, logs or chat. If a secret may have been
  printed, treat it as compromised.

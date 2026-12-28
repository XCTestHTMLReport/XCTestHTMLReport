# Releasing

A release is cut by a tag. The *Cut release* button
([below](#cutting-a-release)) sets the version and creates the tag; pushing one
by hand still works. Either way the tag push starts
[`.github/workflows/release.yml`](../.github/workflows/release.yml), which does
the rest: it builds a universal `xchtmlreport`, signs it with a Developer
ID Application certificate, has Apple notarize it, attests where it was built,
and publishes it as a GitHub release.

Homebrew and Mint both build from the tag's source, so the archive attached to
the release is for people who download the binary directly. Homebrew picks a
new release up on its own (see [`homebrew-bump.yml`](../.github/workflows/homebrew-bump.yml)).

Two things about those package managers and the tag scheme:

- **Mint takes candidates.** An unpinned `mint install
  XCTestHTMLReport/XCTestHTMLReport` installs the highest tag it can parse as
  semver, pre-releases included, so from `v4.0.0-rc.2` until `v4.0.0` exists
  it installs the candidate. (`4.0.0rc1` was invisible to it only because it
  was not semver.) Anyone who must stay on 3.x pins `@3.0.0`. Homebrew skips
  pre-releases.
- **The first v-prefixed final needs a hand-made formula bump.** The formula's
  `url` is `…/archive/refs/tags/3.0.0.tar.gz`, and the autobump (and
  `homebrew-bump.yml`, which calls the same `brew bump-formula-pr
  --version`) rewrites it by replacing `3.0.0` with `4.0.0`, giving a
  `refs/tags/4.0.0.tar.gz` that does not exist. Step 5 below makes that one
  bump by hand. Once the formula's URL carries the `v`, the replacement works
  again for every release after it.

## Cutting a release

1. Run a [dry run](#dry-run) of `release.yml` from `main` and see it pass. The
   credentials below expire on Apple's schedule, not this project's, and a dry
   run is how you find that out before the tag exists rather than after.
2. If the version deserves hand-written notes, add
   `docs/release-notes/X.Y.Z.md`. A release candidate and its final release
   share the one file. Without it the release carries GitHub's generated notes
   alone.
3. **Press the button.** *Actions → Cut release → Run workflow*, with *Use
   workflow from* left on `main`, the version without its `v` (`4.0.1`, or
   `4.1.0-rc.1` for a candidate), and **Dry run unticked**. Or:

   ```bash
   gh workflow run cut-release.yml --ref main -f version=4.0.1 -f dry_run=false
   ```

   [`cut-release.yml`](../.github/workflows/cut-release.yml) then:

   - checks the version is semver, that its tag does not exist, that it sorts
     above every release tag, and that every check `main`'s ruleset requires
     passed on `main`'s tip (a tip whose CI is still running is refused: run
     it again when it finishes);
   - opens a pull request, as the release App, setting `Version.swift` to
     `let version = "4.0.1"`, waits for its required checks, and squash-merges
     it (if `main` moved meanwhile, it closes that pull request, opens a new
     one on `main`'s tip, and waits again, once);
   - creates the tag `v4.0.1` on the merge commit.

   The tag push starts `release.yml` and, for a stable release,
   `pages-release.yml`, exactly as a tag pushed by hand does, so everything
   below about tags, attestation and the demo site holds for both. The
   button's run takes about as long as `main`'s CI; the release run follows.

   Leave *Dry run* ticked (the default) to check all of that without opening,
   merging, tagging or publishing anything. A dry run may be started from any
   branch, which is how a change to the workflow is tried before it merges;
   its CI check then applies to that branch's tip.

   Any version the button accepts may be typed, major and minor releases
   included: there is no separate step for them. A candidate's version is
   committed to `main` too, so source builds of `main` report it until the
   next release.

   **If it fails part-way,** run it again with the same version. A failed
   required check on the pull request: re-run that check there, then run the
   button again; it picks the open pull request up. Merged but not tagged:
   the second run finds `Version.swift` already saying the version and only
   tags. A failure after the tag exists belongs to `release.yml`, not the
   button.

   **Expect *Demo Site (release)* to go red in `verify`.** The tag is always
   on `main`'s head, which `main`'s own Demo Site run has already deployed,
   and Pages keeps the earlier artifact when a commit is deployed twice
   ([learning](learnings/pages-deploys-are-keyed-by-commit.md)). That red is
   the expected one only when `publish-version` passed and `verify` alone
   failed with `live site declares [<the previous versions>]`. Any other
   `verify` error, such as `could not read …/versions.json`, is a real fault.
   A red `record` or `add-clip` job is neither: it costs only a new clip on the
   start page and changes nothing about the release.
   In the expected case the version is in the `pages-site` store, and
   `/v/<version>/` goes live with the first Demo Site deploy of a *new* commit
   on `main` that starts after `publish-version` finished. A dispatched run on
   an already-deployed `main` does not count. Merging step 4's bump pull
   request does it, but only if you wait until the `publish-version` job of
   *Demo Site (release)* has passed. That job can take more than half an hour
   from the tag push, because it waits for a macOS runner and then generates
   fixtures. For v4.0.1 it finished 37 minutes after the tag, and the bump
   pull request had opened 18 minutes after the tag. A bump merged earlier
   deploys a new commit without the version, and the version then stays off
   the site until another commit lands on `main`. After the bump deploys,
   check that the live `versions.json` lists the version and `/v/<version>/`
   loads. Re-running the failed `verify` job publishes nothing. If
   `publish-version` failed, none of this applies: that is a fault to
   diagnose, not the expected red.
4. After a final release, `release.yml` asks
   [`bump-version.yml`](../.github/workflows/bump-version.yml) to open a pull
   request bumping `Version.swift` to the next patch pre-release (`v4.0.1`
   gives `4.0.2-pre.<sha>`), so builds from `main` never claim a released
   version. For a stable release, merge it only once the `publish-version` job
   of *Demo Site (release)* has passed (see the Demo Site note in step 3).
   The release App opens it, so its CI runs on its own. A candidate gets no
   bump, and neither does a `main` that no longer says the released version.
5. **After `v4.0.0` only, once:** update the Homebrew formula's `url` by hand in
   a homebrew-core pull request, to `…/archive/refs/tags/v4.0.0.tar.gz` with its
   `sha256`. `brew bump-formula-pr` refuses an autobumped formula, and its URL
   rewrite would produce `refs/tags/4.0.0.tar.gz`, which 404s
   ([above](#releasing)).

A release is not re-runnable over a published tag: `gh release create` refuses,
on purpose, rather than swap binaries people have already downloaded.

### Tagging by hand

The fallback, for when the button cannot be used (the App is not set up, or a
release off `main`'s line, which the button refuses). Steps 1, 2, 4 and 5
above still apply; in place of step 3:

1. **For a final release,** land a pull request that sets
   `Sources/XCTestHTMLReport/Version.swift` to the exact version, and tag the
   commit it merges as:

   ```bash
   echo 'let version = "4.0.1"' > Sources/XCTestHTMLReport/Version.swift
   ```

   Homebrew, Mint and `swift build` from the release tarball build the tag's
   source, and report whatever that file says; only the attached binary is
   stamped by the workflow. Keep the line in exactly this shape: the Homebrew
   formula rewrites it with an `inreplace` matching `/let version = ".*"/`.
   Before tagging, check the commit you are about to tag:

   ```bash
   python3 scripts/check_release_version.py v4.0.1
   ```

   The workflow runs the same check first and fails, building nothing, when a
   `vX.Y.Z` tag points at a commit that says anything else. If that happens,
   no release exists yet: delete the tag, land the version, and tag again. A
   candidate needs no such pull request; the workflow stamps its binary, and
   its source build reports whatever `main` said.
2. Tag the commit and push the tag:

   ```bash
   git tag v4.0.1
   git push origin v4.0.1
   ```

   or, for a candidate:

   ```bash
   git tag v4.0.0-rc.2
   git push origin v4.0.0-rc.2
   ```

Only a repository admin, or the release App, can create one: a ruleset
restricts tags of this shape ([why](#secrets)). Tags are v-prefixed
[semver](https://semver.org): `vX.Y.Z`, or `vX.Y.Z-<pre-release>` for a
candidate (`-rc.N` by convention). The `v` belongs to the tag only: the
version the binary reports, the archive name (`xchtmlreport-4.0.0-rc.2.zip`),
the notes file and the demo site's `/v/4.0.0/` path all go without it. A tag
with any pre-release suffix is published as a pre-release and never becomes
"Latest". Tags up to `4.0.0rc1` used the older unprefixed `X.Y.Z` and
`X.Y.ZrcN` forms; they keep their names, and a tag in either form on a new
commit triggers nothing.

### Setting up the release App

Once, by an organization owner. The button cannot use the workflow's own
`GITHUB_TOKEN`: a pull request that token opens gets no CI, a tag it creates
starts no workflow, and the `release tags` ruleset refuses it the tag anyway
([learning](learnings/the-workflow-token-cannot-cut-a-release.md)). A GitHub
App owned by the organization does all three, and is the only actor besides
admins allowed past that ruleset. `main`'s ruleset gets no bypass: the
version reaches `main` through a pull request whose required checks passed.

1. **Create the App.** *github.com/XCTestHTMLReport → Settings → Developer
   settings → GitHub Apps → New GitHub App*.
   - *GitHub App name*: anything unique, for example `XCTestHTMLReport
     release`. It is the author shown on the version pull requests and tags.
   - *Homepage URL*: `https://github.com/XCTestHTMLReport/XCTestHTMLReport`.
   - *Webhook*: untick **Active**.
   - *Repository permissions*: **Contents: Read and write** and **Pull
     requests: Read and write**. (*Metadata: Read-only* is added on its own.)
     Nothing else: no *Workflows* permission, and no organization or account
     permissions. The workflow reads check results with its own
     `GITHUB_TOKEN`, so the App needs no *Checks* access.
   - *Where can this GitHub App be installed?*: **Only on this account**.
   - **Create GitHub App**.
2. **Note the Client ID** shown at the top of the App's *General* page (it
   starts `Iv`). On the same page, under *Private keys*, **Generate a private
   key**; a `.pem` file downloads. GitHub keeps no copy.
3. **Install it on this repository only.** The App's page → *Install App* →
   **Install** next to XCTestHTMLReport → **Only select repositories** →
   `XCTestHTMLReport` → **Install**.
4. **Create the environment.** The repository → *Settings → Environments →
   New environment*, name **`cut-release`** → *Configure environment*. Under
   *Deployment branches and tags* choose **Selected branches and tags** →
   *Add deployment branch or tag rule* → *Ref type* **Branch**, pattern
   **`main`** → *Add rule*. No tag rule: the bump runs on `main` too
   (`bump-version.yml` says why). Create it before merging the pull request
   that adds these workflows; a workflow that names a missing environment
   creates it with no deployment rule at all.
5. **Add the two secrets** to that environment (not to the repository), then
   delete the `.pem`:

   ```bash
   gh secret set RELEASE_APP_CLIENT_ID --env cut-release -R XCTestHTMLReport/XCTestHTMLReport   # prompts: paste the Client ID
   gh secret set RELEASE_APP_PRIVATE_KEY --env cut-release -R XCTestHTMLReport/XCTestHTMLReport < xctesthtmlreport-release.*.private-key.pem
   rm xctesthtmlreport-release.*.private-key.pem
   ```

   Or *Settings → Environments → cut-release → Environment secrets → Add
   environment secret*, pasting the whole `.pem`, header lines included.
6. **Let the App past the tag ruleset.** *Settings → Rules → Rulesets →
   release tags → Bypass list → Add bypass*, choose the App, keep **Always
   allow**, and **Save changes**. Leave *Repository admin* on the list, so
   tagging by hand keeps working. Do not add the App, or *GitHub Actions*, to
   the `main` ruleset.
7. **Leave `main`'s ruleset alone.** It shows *Require an additional approval
   for unattributed Copilot pull requests* switched on (the API calls it
   `require_extra_approval_for_unattributed_changes`). GitHub turned it on for
   every ruleset. It applies only to pull requests Copilot opens under its
   own identity, and with zero required approvals, as here, it has no effect
   ([GitHub's docs](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets)).
   Renovate, also a GitHub App, merges its own pull requests under this
   ruleset (#535, #545). If the ruleset ever requires an approval, the
   button's pull request will wait for it, and so will every other.
8. **Try it:** a dry run of the button from `main`, then a candidate, which
   is the first real exercise of the App.

To replace a leaked or lost key, generate a new one on the App's page, set
`RELEASE_APP_PRIVATE_KEY` again, and delete the old key there.

**What this arrangement trusts.** Anyone who can run a workflow on `main` can
press the button; that is anyone with write access, the same people who could
already dispatch the release dry run. The App's key is reachable only from a
job in `cut-release`, which admits `main` alone, so a branch carrying an
edited workflow cannot mint its token. The App can merge a pull request only
once `main`'s required checks pass, as anyone can, and can create a release
tag, as an admin can.

To make every real release wait for a person, add a required reviewer to
`cut-release` (*Settings → Environments → cut-release → Required
reviewers*). Dry runs never enter it, but `bump-version.yml` does, because it
holds the same key: each stable release then asks for two approvals, one when
the button's `publish` job starts and one when the bump runs after the
release is published. That is the cost of one environment. Giving the bump an
environment of its own, with its own copy of the two secrets, would avoid
it.

## Dry run

This is the dry run of `release.yml`, the build and signing; the button has
its own *Dry run* box ([above](#cutting-a-release)).

*Actions → Release → Run workflow*, or:

```bash
gh workflow run release.yml --ref main
gh workflow run release.yml --ref main -f notarize=true
```

A manual run is always a dry run: it builds, signs and packages version
`0.0.0-dryrun` and publishes nothing, whatever its inputs. Only a tag push
publishes.

Run it from `main`. The workflow builds in one job and signs in another, on a
second runner that never runs what the first one built. The `sign` job belongs
to the `release` environment ([below](#secrets)), which admits `main` and
release tags only: from any other branch the build still runs, and `sign` is
refused before its first step. (The environment would also admit a manual run
started on an existing release tag. That rebuilds and signs that release's
commit under its own version, publishes nothing, and is not a dry run of
`main`.)

`sign` starts by checking every credential, and reports each problem as an
annotation on the run that names the secret at fault:

| The annotation says | What to do |
| --- | --- |
| `not set: …` | Add the named secrets to the `release` environment ([below](#secrets)). |
| `the certificate in BUILD_CERTIFICATE_BASE64 EXPIRED on …` | [Renew the certificate](#renewing-the-signing-certificate). |
| `… expires on …, in under 45 days` (a warning) | The same, before that date. |
| `could not be imported with P12_PASSWORD` | The two secrets are not a matching pair; set both again. |
| `holds no Developer ID Application certificate` | The `.p12` is an Apple Development or Distribution certificate. Export the right one. |
| `but not its private key` | Export from *My Certificates* on the Mac that created the certificate. |
| `Apple's notary service rejected the App Store Connect API key` | [Replace the key](#replacing-the-notarization-key). |

With `notarize=true` it also submits the dry-run build to Apple and checks the
resulting ticket. That is as far as a dry run goes: attesting and publishing
happen in a job that only a tag push runs, so the first real exercise of those
two is a release (a release candidate is a cheap one). Notarizing a build
nobody ships is harmless.

Because the two are separate jobs, one dry run answers two questions
separately: `build` says whether the release build works, and `sign` whether
it can be signed.

Every run of `sign`, dry runs included, is recorded by GitHub as a deployment
to `release` and shows up under *Deployments* on the repository's front page.
That is how environments work, not a sign that something was published.

## What a released binary carries

- **A Developer ID signature**, with the hardened runtime and a secure
  timestamp. The timestamp is why a release stays valid after the certificate
  that signed it expires.
- **Notarization.** A ticket cannot be stapled to a bare executable or a zip,
  so Gatekeeper looks it up online the first time the binary runs. The
  workflow asks Apple the same question before publishing.
- **A build provenance attestation**: a signed statement, kept by GitHub, that
  the archive came out of this workflow at the tag's commit.

Anyone can check all three on a download:

```bash
unzip xchtmlreport-4.0.0.zip
codesign --verify --strict -vv release/xchtmlreport
codesign --verify -R="notarized" --check-notarization -vv release/xchtmlreport
gh attestation verify xchtmlreport-4.0.0.zip --repo XCTestHTMLReport/XCTestHTMLReport \
  --signer-workflow XCTestHTMLReport/XCTestHTMLReport/.github/workflows/release.yml \
  --source-ref refs/tags/v4.0.0
```

The last two flags are what make the attestation mean "this release": without
them, any attestation from any workflow or ref of the repository would pass.

Releases before attestation was added (4.0.0rc1 and earlier) have none.

## Secrets

All five are secrets of the **`release` environment**, not of the repository:

| Secret | What it is |
| --- | --- |
| `BUILD_CERTIFICATE_BASE64` | A `.p12` holding the Developer ID Application certificate **and its private key**, base64-encoded. |
| `P12_PASSWORD` | The password that `.p12` was exported with. |
| `ASC_KEY_ID` | The id of an App Store Connect API key (a *Team* key). |
| `ASC_ISSUER_ID` | The issuer id shown above the key list in App Store Connect. |
| `ASC_PRIVATE_KEY` | That key's `.p8` file, base64-encoded. |

Set one with `--env release`:

```bash
gh secret set NAME --env release -R XCTestHTMLReport/XCTestHTMLReport
```

**What the environment closes.** A repository secret can be read by a workflow
run from any ref, so anyone with write access could push a branch that edits
the workflow and take the Developer ID key, or dispatch the workflow from that
branch and download a signed, notarized build of it. The `release`
environment's deployment rule admits the `main` branch and tags matching
`*.*.*`, and GitHub refuses the signing job for anything else. `*.*.*` covers
`v4.0.0` and `v4.0.0-rc.2` (a `*` matches the `v` and the suffix alike), as
it covered the older `3.0.0` and `4.0.0rc1`; a scheme with fewer than two dots
would need its own rule added under *Settings → Environments → release*.

**What it does not close, and what does.** A tag push runs the workflow as it
stands in the tagged commit, and the rule admits any tag of that shape whatever
it points at. Someone who can push a tag could therefore tag a commit of their
own, not on `main`, that carries an edited workflow, and the signing job would
run it with the secrets. No file in this repository can prevent that, because
the file that would do the preventing is the one being edited.

It is closed by a companion setting, which is in place: the **`release tags`
ruleset** (*Settings → Rules → Rulesets*). It targets tags matching `*.*.*`
and restricts creating, updating and deleting them, with the *Repository
admin* role and the release App as its only bypasses. So only an admin, or
the App acting for the Cut release button, can cut, move or remove a release
tag, which also guards what Homebrew and Mint build from. The App only ever
tags a commit that is on `main` with its required checks passed, and its key
is a secret of the `cut-release` environment, which admits `main` alone
([Setting up the release App](#setting-up-the-release-app)). Write access
alone no longer reaches the secrets by any route.

The two settings are a pair, and each is useless without the other: the
environment without the ruleset leaves the tag route open, and the ruleset
without the environment leaves the branch route open. Change either only with
the other in mind. If the tag scheme ever changes shape, both patterns change
with it. Admins are trusted by this arrangement; to narrow it further, put a
team on the ruleset's bypass list in place of the role, or add a required
reviewer to the environment (every run of the signing job, dry runs included,
then waits for that person's approval).

`main` has a ruleset of its own (pull request required, with required checks
that include the `actions` workflow audit), so the workflow a dry run or a
properly cut tag runs is one that went through review.

A repository-level secret of the same name is still read when the environment
has none, which defeats the point. Once the five are set in the environment,
delete the repository-level ones, along with the three that notarization used
before it moved to an API key (and revoke that app-specific password at
[account.apple.com](https://account.apple.com)):

```bash
gh secret delete BUILD_CERTIFICATE_BASE64 -R XCTestHTMLReport/XCTestHTMLReport
gh secret delete P12_PASSWORD -R XCTestHTMLReport/XCTestHTMLReport
gh secret delete AC_USERNAME -R XCTestHTMLReport/XCTestHTMLReport
gh secret delete AC_PASSWORD -R XCTestHTMLReport/XCTestHTMLReport
gh secret delete AC_TEAM_ID -R XCTestHTMLReport/XCTestHTMLReport
```

Without `--env`, `gh secret delete` removes the repository-level secret and
leaves the environment's alone.

### Renewing the signing certificate

A Developer ID Application certificate lasts five years, and only the
developer account's **Account Holder** can create one — an Admin cannot, and
neither can an App Store Connect API key
([Apple's role table](https://developer.apple.com/help/account/access/roles/)).
The quickest route keeps the private key on the Mac that makes the request:

1. Xcode → Settings → Accounts → select the team → *Manage Certificates…* →
   **+** → *Developer ID Application*.
   (Or by hand: [create a certificate signing request](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request),
   then [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/certificates/add)
   → *Developer ID Application*, and double-click the download.)
2. Keychain Access → *login* → *My Certificates* → right-click
   *Developer ID Application: …* → *Export…* → format *Personal Information
   Exchange (.p12)*, with a new password. It must be exported from *My
   Certificates*, where the certificate has its private key under it.
3. Store both, then delete the file:

   ```bash
   base64 -i DeveloperID.p12 | gh secret set BUILD_CERTIFICATE_BASE64 --env release -R XCTestHTMLReport/XCTestHTMLReport
   gh secret set P12_PASSWORD --env release -R XCTestHTMLReport/XCTestHTMLReport   # prompts
   rm DeveloperID.p12
   ```

4. Run a dry run from `main`.

Apple allows five Developer ID Application certificates at once, so a new one
does not disturb the old. Do not revoke an old Developer ID certificate to tidy
up: revoking, unlike expiring, invalidates everything it ever signed.

### Replacing the notarization key

1. [App Store Connect → Users and Access → Integrations → App Store Connect API](https://appstoreconnect.apple.com/access/integrations/api)
   → *Team Keys* → **+**. Give it the **Developer** role, which is the least
   that can notarize. It must be a Team key: an Individual key cannot use
   `notarytool`.
2. Download the `.p8`. Apple offers it once.
3. Store the three values, then delete the file. The secret is the only copy
   worth keeping; if it is ever lost, make a new key.

   ```bash
   base64 -i AuthKey_XXXXXXXXXX.p8 | gh secret set ASC_PRIVATE_KEY --env release -R XCTestHTMLReport/XCTestHTMLReport
   gh secret set ASC_KEY_ID --env release -R XCTestHTMLReport/XCTestHTMLReport      # the XXXXXXXXXX in the filename
   gh secret set ASC_ISSUER_ID --env release -R XCTestHTMLReport/XCTestHTMLReport   # the UUID above the key list
   rm AuthKey_XXXXXXXXXX.p8
   ```

4. Run a dry run from `main` with `notarize=true`, then revoke the key it
   replaces.

The three `ASC_*` secrets have only ever been set in the environment. If one is
ever set at repository level by mistake, delete it there
(`gh secret delete NAME -R XCTestHTMLReport/XCTestHTMLReport`), for the same
reason as the certificate.

A key made for this repository alone can be revoked without touching anything
else that talks to App Store Connect, which is the reason not to reuse one.

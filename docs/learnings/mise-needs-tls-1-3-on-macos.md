# mise needs TLS 1.3 on macOS to verify attestations

After #534 bumped zizmor to 1.33.1, the pre-commit hook stopped starting on the
maintainer's Mac while CI stayed green. `HK_MISE=1` wraps the hook in `mise x`,
which installs any missing pin first, and the install failed:

```
GitHub artifact attestations verification failed: Workflow verification failed:
expected 'zizmorcore/zizmor/.github/workflows/release-binaries.yml', found
certificate identity: "https://dotcom.releases.github.com"; Trust root error:
TUF error: ... GET https://tuf-repo-cdn.sigstore.dev/17.root.json failed: ...
bad protocol version
```

The first half is a red herring. zizmor's releases are immutable, so each
artifact carries two attestations: GitHub's own release attestation (signed by
`dotcom.releases.github.com`, which never matches the workflow mise expects and
is skipped) and the build provenance from `release-binaries.yml`. The second is
the one that should verify, and it could not, because mise could not load the
Sigstore trust root. The second half is the cause: `bad protocol version` is
Secure Transport refusing a server that only speaks TLS 1.3. Homebrew builds
mise with `native-tls`, which on macOS was Secure Transport (TLS 1.2 at most),
and `tuf-repo-cdn.sigstore.dev` now refuses TLS 1.2. CI never saw this, and
not because of the OS: the `swift` lint job runs mise on `macos-latest` too.
`jdx/mise-action` installs mise's own release binary, which is built with
rustls, on every runner, while the `actions` job that installs zizmor runs on
Linux. Only a Homebrew-built mise is affected. 1.32.0 was already installed
locally, which is why the bump, not the tool, looked like the change.

mise 2026.12.2 fixed it (jdx/mise#16409, #16410), and `mise.toml` now requires
that version with `min_version`.

**When a mise install fails attestation, read the whole error.** mise joins
every failed attestation into one message; the skipped release attestation
comes first, and the real cause is usually last. Check
`curl --tls-max 1.2 https://tuf-repo-cdn.sigstore.dev/timestamp.json` and
`mise --version` before suspecting the tool's release. Never turn attestation
or SLSA verification off to get past it.

# Releasing Flaccy Server

Everything runs from `apps/flaccy` through `scripts/server-release.sh`. Artifacts land in `~/.cache/flaccy-server-release/<version>/`. Nothing is pushed or published without `--publish`; `publish` without it is a dry run.

## Steps

1. Bump `version` in `linux/server/Cargo.toml` (and `Cargo.lock`), write `docs/server/RELEASE-NOTES-<version>.md` (copy `RELEASE-NOTES-1.0.0.md`, edit, delete its `DRAFT:` line), commit on monorepo `master`.
2. Gate on the drills that are not part of `cargo test`: `cargo build --release -p flaccy-server --manifest-path linux/Cargo.toml`, then `cargo test --release --manifest-path linux/Cargo.toml -p flaccy-library --test server_sync -- --ignored` (5000-change page in 500 ms, 165,000-listen backfill inside a minute, restore reseed, cover and a song volume carried between two devices against the real binary), `cargo test --release --manifest-path linux/Cargo.toml -p flaccy-server --test durability -- --ignored` (30 rounds of SIGKILL), and `scripts/server-soak.sh --minutes 30 --release --kills-until 0.05` on Linux (one server process lives the whole run, which is what the memory check judges). Run the same soak on the Mac (`ssh macbook`, a clone of the commit, same script and flags, `ps` gives the memory samples there) and read its "server memory plateaus" line before shipping the Mac binaries.
3. Build from that commit, clean tree: `scripts/server-release.sh build`, `deb`, `rpm`, `macos`, `windows`, `docker`, then `checksums` (it fills `packaging/PKGBUILD` and `packaging/flaccy-server.rb` and writes `SHA256SUMS`). `build` needs zig and cargo-zigbuild, `deb` cargo-deb, `rpm` cargo-generate-rpm, `macos` ssh to `macbook` (cargo and rustup there; it runs the Rust test suites first, then builds in `~/Dev/builds/flaccy-server-release` and removes it), `windows` mingw-w64 (it refuses a program that needs a library Windows does not bring, and asks the server for its version under Wine when that is installed).
4. Rehearse: `scripts/server-release.sh publish --version X.Y.Z` (same as `--dry-run`). It prints what every step would do and lists what blocks a real run.
5. Publish: `scripts/server-release.sh publish --version X.Y.Z --publish`.

Steps, in order: `verify-tree` (master, clean, version matches), `verify-artifacts` (files, SHA256SUMS, built from this commit, rendered templates), `release-notes`, `push-monorepo`, `push-subtree` (split of `apps/flaccy` to `guitaripod/flaccy` master, fast-forward only; it walks the whole history, several minutes, with the stack unlimited, since git's script crashes on 8 MB), `github-release` (`server-vX.Y.Z`, `--latest=false` because `get-flaccy.sh` reads `releases/latest`), `homebrew-tap`, `aur`, `docker`, `verify-release` (downloads every asset and checks its sha256, confirms the release is not latest, reads the tap formula, `git ls-remote` of the AUR repo).

The Windows installer needs no step of its own: `https://midgarcorp.cc/flaccy/server.ps1` redirects to `linux/server/packaging/windows/install.ps1` on the mirror's master, which `push-subtree` publishes and which takes the newest `server-v*` release that carries a Windows zip. A change to it is live with the next push of the mirror, before the release it may need, so it must keep working with the newest release.

## Checking on a real Windows

Nothing here runs Windows, and Wine does not answer for the firewall, console signals, the recycle bin or the startup apps. The check runs on a GitHub runner from a throwaway branch of the mirror: `scripts/server-windows-check/run.sh` packs `linux/`, the zip that `windows` built and a small invented library into a branch called `windows-check`, waits for the run, prints what failed and ends with status 1 if anything did. The workflow runs the Rust suites natively and `check.ps1`: install, set up, stream, convert, kill, update and uninstall, with Windows PowerShell and PowerShell 7, as an account with foreign letters in its name beside another person's server, a double click, and a Defender scan. Run it before a release that touches the server on Windows, `run.sh --install-only` (no Rust suites) after a change to the installer, `run.sh --published` after the release (it runs the website's line against the newest release), and `run.sh --remove` at the end, which deletes the branch.

## Credentials

- `gh` signed in as guitaripod with `repo`; `docker` also needs `write:packages` (`gh auth refresh -s write:packages`). Without it the `docker` step stops and prints that command; `--docker-fallback` attaches `flaccy-server-<v>-docker-amd64.tar.gz` to the release instead.
- SSH to GitHub with push rights to `guitaripod/flaccy`, `guitaripod/homebrew-tap` and the monorepo, and `git-lfs` on PATH.
- SSH key registered on the AUR account that maintains `flaccy-server-bin`; `makepkg` installed.

## Resume

Finished steps are recorded in `publish.state` and skipped on the next run, and each step also checks the remote (existing release, identical tap formula, identical PKGBUILD), so rerunning `--publish` after a failure continues where it stopped. `--only STEP` runs one step again, ignoring the record (`docker-tarball` is only reachable this way or through `--docker-fallback`). Deleting `publish.state` is safe.

The formula says its `version` outright. Until 2026-12-25 it did not, Homebrew took the 64 of `arm64` for the version, and `brew upgrade` moved nobody; `version_scheme 1` lets those installs see a newer one, and it never goes away.

## Rollback

- Release: `gh release delete server-vX.Y.Z -R guitaripod/flaccy --cleanup-tag --yes`. The pushed mirror commit stays.
- Homebrew: in a clone of `guitaripod/homebrew-tap`, `git revert` the `flaccy-server` commit and push.
- AUR: clone `ssh://aur@aur.archlinux.org/flaccy-server-bin.git`, `git revert` the last commit, push. AUR history is never rewritten.
- ghcr image: delete the version in the package settings on GitHub; the tarball asset goes with the release.
- Then delete `publish.state` lines for the steps you undid.

## Not covered

The script cannot notarize the macOS binaries (ad-hoc signed only) or sign the Windows programs, and apart from the Windows check it does not test installs on the target systems; install each package once on a clean machine before announcing.

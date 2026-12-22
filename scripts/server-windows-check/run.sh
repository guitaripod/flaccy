#!/usr/bin/env bash
set -euo pipefail

readonly HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly APP_DIR="$(cd "$HERE/../.." && pwd)"
readonly MIRROR_REPO="guitaripod/flaccy"
readonly MIRROR_URL="git@github.com:$MIRROR_REPO.git"
readonly BRANCH="windows-check"
readonly RELEASE_ROOT="${FLACCY_SERVER_RELEASE_DIR:-$HOME/.cache/flaccy-server-release}"
readonly SOURCES=(linux Core/FlaccyCore/Tests/FlaccyCoreTests/Fixtures)
readonly LONGEST_RUN=$((75 * 60))

usage() {
    cat <<'TEXT'
Usage: scripts/server-windows-check/run.sh [--install-only | --published | --remove]

Checks Flaccy Server on a real Windows, a GitHub runner, as the working tree is now, committed or not: the Rust suites,
and the zip that `scripts/server-release.sh windows` built, installed and used the way a person does. It waits for the
result, prints what failed and ends with status 1 if anything did.

  --install-only  leaves the Rust suites out (about seven minutes instead of twenty)
  --published     only runs the command the website gives, against the newest release
  --remove        deletes the branch the check runs from
TEXT
}

die() {
    echo "server-windows-check: $*" >&2
    exit 1
}

server_version() {
    sed -n 's/^version = "\(.*\)"/\1/p' "$APP_DIR/linux/server/Cargo.toml" | head -1
}

### Every file the build and the tests read, as it is in the working tree. The branch is public, so only what Git knows
### goes along.
pack_sources() {
    (
        cd "$APP_DIR"
        local unknown
        unknown="$(git ls-files -o --exclude-standard "${SOURCES[@]}")"
        [[ -z "$unknown" ]] || die "the check makes these files public, and Git does not know them; git add or delete them first:"$'\n'"$unknown"
        git ls-files -c -z "${SOURCES[@]}" |
            while IFS= read -r -d '' file; do
                [[ -e "$file" ]] && printf '%s\0' "$file"
            done |
            rsync -a --from0 --files-from=- ./ "$1/"
    )
}

### The zip under test with its checksum, where the installer is told to find both.
pack_zip() {
    local version zip
    version="$(server_version)"
    zip="flaccy-server-$version-windows-x86_64.zip"
    [[ -f "$RELEASE_ROOT/$version/$zip" ]] || die "no $RELEASE_ROOT/$version/$zip; run scripts/server-release.sh windows first"
    cp "$RELEASE_ROOT/$version/$zip" "$1/"
    (cd "$1" && sha256sum "$zip" > SHA256SUMS)
}

### Commits it all to a repository of its own and pushes that over the branch. Git must not touch a line ending, or the
### fixtures would no longer be what the tests expect.
push_branch() {
    local folder="$1" message="$2"
    mkdir -p "$folder/.github/workflows" "$folder/check"
    pack_sources "$folder"
    pack_zip "$folder/check"
    bash "$HERE/make-music.sh" "$folder/check/music"
    cp "$HERE"/*.ps1 "$folder/check/"
    cp "$HERE/workflow.yml" "$folder/.github/workflows/windows-check.yml"
    echo "* -text" > "$folder/.gitattributes"
    git -C "$folder" init -q -b "$BRANCH"
    git -C "$folder" add -A -f .
    git -C "$folder" commit -q -m "$message"
    git -C "$folder" push -q --force "$MIRROR_URL" "$BRANCH"
}

find_run() {
    for _ in $(seq 60); do
        gh run list -R "$MIRROR_REPO" --branch "$BRANCH" --commit "$1" --json databaseId --jq '.[0].databaseId // empty' | grep . && return
        sleep 5
    done
    die "GitHub started no run for $1"
}

wait_for_run() {
    local deadline=$((SECONDS + LONGEST_RUN))
    until [[ "$(gh run view "$1" -R "$MIRROR_REPO" --json status --jq .status 2> /dev/null)" == completed ]]; do
        ((SECONDS < deadline)) || die "the run is not over after $((LONGEST_RUN / 60)) minutes"
        sleep 20
    done
}

### What failed, one line each, and how much passed.
report() {
    local log
    log="$(gh run view "$1" -R "$MIRROR_REPO" --log | sed -e 's/\x1b\[[0-9;]*m//g' -e 's/\r$//' -e 's/\t[^\t]*\t[0-9T:.-]*Z /: /')"
    grep -E ': (FAIL  |test .* \.\.\. FAILED|error(\[|:))' <<< "$log" || true
    echo "$(grep -cE ': ok    ' <<< "$log") checks of the installer and $(grep -cE ': test .* \.\.\. ok$' <<< "$log") tests passed"
    gh run view "$1" -R "$MIRROR_REPO" --json jobs,url,conclusion \
        --jq '(.jobs[] | select(.conclusion != "skipped") | "\(.name): \(.conclusion)"), .url, .conclusion' | tee "$WORK_DIR/result"
    [[ "$(tail -1 "$WORK_DIR/result")" == success ]]
}

main() {
    local message="Check Flaccy Server on Windows"
    case "${1:-}" in
        "") ;;
        --install-only) message+=" [install only]" ;;
        --published) message+=" [published]" ;;
        --remove)
            git push "$MIRROR_URL" --delete "$BRANCH"
            return
            ;;
        *)
            usage
            [[ "$1" == --help || "$1" == -h ]]
            return
            ;;
    esac
    WORK_DIR="$(mktemp -d)"
    trap 'rm -rf "$WORK_DIR"' EXIT
    push_branch "$WORK_DIR/branch" "$message"
    local run
    run="$(find_run "$(git -C "$WORK_DIR/branch" rev-parse HEAD)")"
    echo "https://github.com/$MIRROR_REPO/actions/runs/$run"
    rm -rf "$WORK_DIR/branch"
    wait_for_run "$run"
    report "$run"
}

main "$@"

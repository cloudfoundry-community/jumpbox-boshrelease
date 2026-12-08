#!/bin/sh
# bosh-release-release.sh — cut a tagged BOSH release: an rc (GitHub
# prerelease) or a final (release commit + GitHub release).
#
#   bosh-release-release.sh rc|final
#   bosh-release-release.sh base      print the newest clean release tag
#                                     reachable from HEAD (bump's base)
#
# Run by `make release rc|final` (bosh-release.mk), from the repo root.
# It drives the sibling snippets through make: bump (DRYRUN, for the
# version), changelog-deps / changelog-assemble (notes), publish.
#
# Environment (set by bosh-release.mk):
#   MAKE              make to call back into. Default: make
#   RELEASE_NAME      Default: final_name from config/final.yml
#   GITHUB_OWNER      Required. GITHUB_REPO default: <name>-boshrelease
#   TAG_PREFIX        Default: v.  TAG_REMOTE default: origin
#   CHANGELOG_DIR     Default: changelog.d
#   RELEASE_MANIFESTS Manifests whose `releases:` entry a final rewrites.
#                     Default: manifests/*.yml
#   RELEASE_BRANCH    Branch a final pushes its commit to. Default: the
#                     current branch; required on a detached HEAD.
#   RELEASE_DEPS_GREP Subjects of bot bump commits. Default: ^Bumped
#   SKIP_TESTFLIGHT   yes = say in the notes that testflight was skipped
#   DRYRUN            yes = print the version and notes, change nothing
#
# Order, so a failure part-way can be re-run: everything that can fail
# for ordinary reasons (dirty tree, detached HEAD, branch behind, nothing
# to release) is checked before building. The final's commit and the tag
# go to the remote in one atomic push; if that push fails, the local
# commit and tag are removed again. Once pushed, a re-run on the tagged
# commit only publishes.
set -eu

die() { echo "bosh-release: $*" >&2; exit 1; }

prefix=${TAG_PREFIX:-v}

# Clean release tags only — vX.Y.Z or vX.Y.Z-rc.N — so a stray tag
# (v4.0.0.rc1, a nightly) never becomes a base or a match.
#
# Not expr: with a \( \) group expr prints the group, and GNU expr exits 1
# when that is empty — every final tag on Linux — while BSD expr exits 0.
is_release_tag() {
    case $1 in "$prefix"[0-9]*) ;; *) return 1 ;; esac
    printf '%s\n' "${1#"$prefix"}" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$'
}
is_kind() {   # <tag> <kind>
    is_release_tag "$1" || return 1
    case "$2:$1" in rc:*-rc.*) return 0 ;; final:*-*) return 1 ;; final:*) return 0 ;; esac
    return 1
}

kind=${1:-}
case "$kind" in
    base)
        # Newest first; tags made in the same second go by version, with
        # X.Y.Z-rc.N below X.Y.Z (git ranks the suffixed one higher otherwise).
        for t in $(git -c versionsort.suffix=-rc. tag --merged HEAD --sort=-v:refname --sort=-creatordate --list "${prefix}[0-9]*"); do
            is_release_tag "$t" && { echo "$t"; exit 0; }
        done
        exit 0 ;;
    rc|final) ;;
    *) die "usage: $0 rc|final" ;;
esac

self=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/$(basename -- "$0")
M="${MAKE:-make} --no-print-directory -s"
name=${RELEASE_NAME:-$(bosh int config/final.yml --path /final_name)}
owner=${GITHUB_OWNER:?GITHUB_OWNER must be set}
repo=${GITHUB_REPO:-$name-boshrelease}
remote=${TAG_REMOTE:-origin}
cl=${CHANGELOG_DIR:-changelog.d}
manifests=${RELEASE_MANIFESTS:-manifests/*.yml}
deps_grep=${RELEASE_DEPS_GREP:-^Bumped }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

sha() {   # <1|256> <file> — digest only
    if command -v shasum > /dev/null 2>&1; then shasum -a "$1" "$2"; else "sha$1sum" "$2"; fi | cut -d' ' -f1
}
tarball() { echo "releases/$name/$name-$1.tgz"; }

build() {   # <version> [rebuild]
    tgz=$(tarball "$1")
    mkdir -p "$(dirname "$tgz")"
    if [ "$kind" = rc ]; then
        bosh create-release --version "$1" --tarball="$tgz"
    elif [ "${2:-}" = rebuild ]; then
        bosh create-release "releases/$name/$name-$1.yml" --tarball="$tgz"
    else
        bosh create-release --final --version "$1" --tarball="$tgz"
    fi
}

publish() { # <tag> <version> — assets: the tarball and its sha256
    tgz=$(tarball "$2")
    sum="$tmp/$(basename "$tgz").sha256"
    printf '%s  %s\n' "$(sha 256 "$tgz")" "$(basename "$tgz")" > "$sum"
    $M publish TAG="$1" GH_ASSETS="$tgz $sum" PROJECT="$name"
}

published() {   # <tag> — 0 published, 1 not found; anything else stops
    if err=$(gh release view "$1" 2>&1 > /dev/null); then return 0; fi
    case "$err" in *"not found"*|*"Not Found"*) return 1 ;; esac
    die "cannot tell whether $1 is published: $err"
}

[ -z "$(git status --porcelain --untracked-files=no)" ] \
    || die "the working tree has uncommitted changes to tracked files; commit or stash them first"

# ── Re-run: HEAD already carries a tag of this kind ──────────
done_tag=
for t in $(git tag --points-at HEAD --list "${prefix}[0-9]*"); do
    is_kind "$t" "$kind" || continue
    if published "$t"; then done_tag=$t; continue; fi
    echo "== $t is tagged but not published; finishing it"
    v=${t#"$prefix"}
    if [ -z "$(git ls-remote --tags "$remote" "refs/tags/$t")" ]; then
        git push -q "$remote" "refs/tags/$t"
    fi
    if [ ! -f "$(tarball "$v")" ]; then
        build "$v" rebuild
        want=$(git tag -l --format='%(contents)' "$t" | sed -n 's/^  sha1: *//p' | head -n 1)
        got=$(sha 1 "$(tarball "$v")")
        [ "$want" = "$got" ] || die "rebuilt $(tarball "$v") has sha1 $got, but $t records ${want:-none}. Publish the original tarball (make publish TAG=$t GH_ASSETS=...) or cut a new release."
    fi
    publish "$t" "$v"
    echo "== Released $t"
    exit 0
done
[ -z "$done_tag" ] || die "HEAD is already released as $done_tag"

# ── A final pushes a commit: settle the branch before building ─
branch=
if [ "$kind" = final ]; then
    branch=${RELEASE_BRANCH:-$(git symbolic-ref -q --short HEAD || true)}
    [ -n "$branch" ] || die "HEAD is detached; set RELEASE_BRANCH to the branch the release commit goes to"
    git fetch -q "$remote" "refs/heads/$branch" || die "cannot fetch $remote/$branch"
    git merge-base --is-ancestor FETCH_HEAD HEAD \
        || die "HEAD does not contain $remote/$branch; bring it up to date first"
fi

# ── Notes: fragments + bot bumps since the last final ────────
since=$(git describe --tags --abbrev=0 --match "${prefix}[0-9]*" \
        --exclude "${prefix}*-*" --exclude "${prefix}*.*.*.*" 2>/dev/null \
    || git rev-list --max-parents=0 HEAD | tail -n 1)
mkdir -p "$tmp/cl"
cp "$cl"/[0-9]*.md "$tmp/cl/" 2>/dev/null || true
$M changelog-deps CHANGELOG_DIR="$tmp/cl" CHANGELOG_DEPS_SINCE="$since" \
    CHANGELOG_DEPS_GREP="$deps_grep" > /dev/null 2>&1
body=$($M changelog-assemble CHANGELOG_DIR="$tmp/cl")
[ -n "$body" ] || die "nothing to release since $since: no $cl fragments and no '$deps_grep' commits"

# ── Version ──────────────────────────────────────────────────
out=$($M bump "$kind" DRYRUN=yes BUMP_BASE_CMD="sh '$self' base")
tag=${out##* -> }
version=${tag#"$prefix"}
is_kind "$tag" "$kind" || die "bump produced '$tag', not a $kind version (is a ${prefix}X.Y.Z tag reachable from HEAD?)"
url="https://github.com/$owner/$repo/releases/download/$tag/$name-$version.tgz"
source_sha=$(git rev-parse HEAD)

notes() {   # <sha1>
    if [ "${SKIP_TESTFLIGHT:-}" = yes ]; then
        echo "**Testflight was skipped for this release.** It was cut from $source_sha without a passing testflight run."
        echo
    fi
    printf '%s\n\n' "$body"
    cat <<EOF
### Deployment
\`\`\`yml
releases:
- name:    $name
  version: $version
  url:     $url
  sha1:    $1
\`\`\`
EOF
}

if [ "${DRYRUN:-}" = yes ]; then
    echo "DRYRUN: would release $tag ($kind) from $(git rev-parse --short HEAD)${branch:+, pushing to $remote/$branch}"
    notes "<sha1>"
    exit 0
fi

# ── Build ────────────────────────────────────────────────────
build "$version"
sha1=$(sha 1 "$(tarball "$version")")
notes "$sha1" > "$tmp/notes.md"

# Rewrite version/url/sha1 of this release's entry under the top-level
# `releases:` key — only the entry's own keys, quoted or bare names.
# Prints the manifest on stdout and "<found> <rewritten>" on stderr.
rewrite_manifest() {
    awk -v n="$name" -v v="$version" -v u="$url" -v s="$sha1" '
        function unq(x) { gsub(/^["\047]|["\047]$/, "", x); return x }
        /^[^[:space:]#-]/ { inrel = ($0 ~ /^releases:[[:space:]]*$/); inb = 0 }
        inrel && match($0, /^[[:space:]]*-[[:space:]]+/) {
            ind = RLENGTH; inb = 0; rest = substr($0, RLENGTH + 1)
            if (rest ~ /^name:/) {
                val = rest; sub(/^name:[[:space:]]*/, "", val); sub(/[[:space:]]+$/, "", val)
                if (unq(val) == n) { inb = 1; found = 1 }
            }
        }
        inb && match($0, /^[[:space:]]+(version|url|sha1):[[:space:]]*/) {
            lead = $0; sub(/[^[:space:]].*/, "", lead)
            if (length(lead) == ind) {
                key = substr($0, ind + 1); sub(/:.*/, "", key)
                new = (key == "version") ? v : (key == "url") ? u : s
                print substr($0, 1, RLENGTH) new; done++; next
            }
        }
        { print }
        END { print found + 0, done + 0 > "/dev/stderr" }' "$1"
}

pre=$(git rev-parse HEAD)
rollback() {
    git tag -d "$tag" > /dev/null 2>&1 || true
    git reset -q --hard "$pre"   # the tree was clean when we started
    die "$1; nothing was released (local release changes and tag removed)"
}

if [ "$kind" = final ]; then
    for f in $manifests; do
        [ -f "$f" ] || continue
        rewrite_manifest "$f" > "$tmp/m" 2> "$tmp/count"
        read -r found rewritten < "$tmp/count"
        [ "$found" = 1 ] || continue
        [ "$rewritten" = 3 ] || rollback "$f: the $name entry under releases: has $rewritten of version/url/sha1 at its own level, expected 3"
        cat "$tmp/m" > "$f"
        git add -- "$f"
    done
    git rm -q --ignore-unmatch -- "$cl/[0-9]*.md"
    git add -- "releases/$name/$name-$version.yml" .final_builds
    [ ! -f "releases/$name/index.yml" ] || git add -- "releases/$name/index.yml"
    git commit -q -m "release $tag" || rollback "commit failed"
fi
{ printf 'Release %s\n\n' "$tag"; cat "$tmp/notes.md"; } | git tag -a "$tag" -F - || rollback "tagging failed"
if [ "$kind" = final ]; then
    git push -q --atomic "$remote" "HEAD:refs/heads/$branch" "refs/tags/$tag" || rollback "push to $remote failed"
else
    git push -q "$remote" "refs/tags/$tag" || rollback "push to $remote failed"
fi

publish "$tag" "$version"
echo "== Released $tag"

#!/bin/sh
# snippets-merge.sh — three-way merge of vendored files against upstream.
#
#   snippets-merge.sh [-m manifest] [-t tag] [path ...]
#
# base = upstream at the pinned rev, theirs = upstream at the target tag
# (newest v-* unless -t), mine = the local copy. Clean hunks apply;
# conflicts get standard markers. Every applied merge advances the
# manifest entry to the target rev/tag and new as-vendored checksum —
# conflict markers included, so status stays honest afterwards.
#
# Degradations, always named: base unfetchable or base != as-vendored
# checksum → two-way diff printed, file untouched. No provenance → skip,
# pin first. A full merge (no paths) also adds files upstream added after
# the newest pinned tag. DRYRUN=yes previews everything and writes nothing.
# Exit: 0 all clean, 1 conflicts/fallbacks/skips, 2 usage, 3 network.
set -u
# shellcheck disable=SC1007
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=/dev/null
. "$here/snippets-lib.sh"

manifest="$here/snippets.sha256"; target=
while getopts m:t: opt; do
    case $opt in m) manifest=$OPTARG ;; t) target=$OPTARG ;; *) exit 2 ;; esac
done
shift $((OPTIND - 1))
[ -f "$manifest" ] || sl_die "no manifest: $manifest"
# shellcheck disable=SC1007
mdir=$(CDPATH= cd -- "$(dirname -- "$manifest")" && pwd)

tmp=$(mktemp -d) || sl_die "mktemp failed"
trap 'rm -rf "$tmp"' EXIT

if [ -n "$target" ]; then
    line=$(sh "$here/snippets-fetch.sh" -m "$manifest" tag-rev "$target") || exit 3
else
    line=$(sh "$here/snippets-fetch.sh" -m "$manifest" latest-tag) || exit 3
fi
utag=${line%% *}; urev=${line#* }

sl_entries "$manifest" > "$tmp/entries"
rc=0
tab=$(printf '\t')
# shellcheck disable=SC2034
while IFS="$tab" read -r path sha rev tag ven; do
    if [ $# -gt 0 ]; then
        case " $* " in *" $path "*) ;; *) continue ;; esac
    fi
    f="$mdir/$path"
    if [ ! -f "$f" ]; then
        sl_warn "$path: missing locally - skipped"; rc=1; continue
    fi
    if [ "$rev" = "-" ] || [ "$rev" = "unknown" ]; then
        sl_warn "$path: no provenance - run snippets-pin first"; rc=1; continue
    fi
    sh "$here/snippets-fetch.sh" -m "$manifest" file "$path" "$urev" "$tmp/new" 2>/dev/null || {
        sl_warn "$path: not present upstream at $utag - skipped"; rc=1; continue; }
    nsha=$(sl_sha256 "$tmp/new")
    lsha=$(sl_sha256 "$f")
    if [ "$nsha" = "$sha" ] && [ "$lsha" = "$sha" ]; then
        echo "$path: already current"
        continue
    fi
    fallback=
    if ! sh "$here/snippets-fetch.sh" -m "$manifest" file "$path" "$rev" "$tmp/base" 2>/dev/null; then
        fallback="cannot fetch base at $rev"
    elif [ "$(sl_sha256 "$tmp/base")" != "$sha" ]; then
        fallback="base at $rev does not match the as-vendored checksum"
    fi
    if [ -n "$fallback" ]; then
        echo "$path: FALLBACK - $fallback; two-way diff vs $utag follows, file untouched:" >&2
        diff -u "$f" "$tmp/new" >&2 || true
        rc=1; continue
    fi
    if sl_dryrun; then
        echo "DRYRUN: would merge $path: $tag ($rev) -> $utag ($urev)"
        continue
    fi
    # Non-git consumers are silently fine: rev-parse fails, the warning
    # is skipped, nothing else changes.
    if git -C "$mdir" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
        && [ -n "$(git -C "$mdir" status --porcelain -- "$path" 2>/dev/null)" ]; then
        sl_warn "$path: has uncommitted changes in git - pre-merge content is not recoverable from history"
    fi
    cp "$f" "$tmp/work"
    conflicts=0
    git merge-file -L "$path (local)" -L "$path ($tag)" -L "$path ($utag)" \
        "$tmp/work" "$tmp/base" "$tmp/new" || conflicts=$?
    if [ "$conflicts" -ge 127 ]; then
        sl_warn "$path: git merge-file failed ($conflicts)"; rc=1; continue
    fi
    mv "$tmp/work" "$f"
    sl_update_entry "$manifest" "$path" "$nsha" "$urev" "$utag" "$(sl_today)"
    if [ "$conflicts" -gt 0 ]; then
        echo "$path: merged with $conflicts conflict(s) - resolve the markers"
        rc=1
    else
        echo "$path: merged to $utag"
    fi
done < "$tmp/entries"

# Files upstream added after the newest pin are vendored too. A file that
# upstream already had at that pin and this copy lacks was left out on
# purpose, so it stays out. Only a full merge (no paths) adds files.
[ $# -eq 0 ] || exit "$rc"
btag=$(cut -f4 "$tmp/entries" | grep '^v-' | sed 's/^v-//' \
    | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
bline=
[ -z "$btag" ] || bline=$(sh "$here/snippets-fetch.sh" -m "$manifest" tag-rev "v-$btag" 2>/dev/null)
if [ -z "$bline" ] \
    || ! sh "$here/snippets-fetch.sh" -m "$manifest" file snippets.sha256 "${bline#* }" "$tmp/bm" 2>/dev/null \
    || ! sh "$here/snippets-fetch.sh" -m "$manifest" file snippets.sha256 "$urev" "$tmp/um" 2>/dev/null; then
    sl_warn "cannot list upstream files at v-${btag:-?} and $utag - new upstream files not checked"
    exit "$rc"
fi
names() { awk 'NF == 2 && length($1) == 64 { print $2 }' "$1" | sort; }
names "$tmp/bm" > "$tmp/bnames"
cut -f1 "$tmp/entries" | sort > "$tmp/lnames"
names "$tmp/um" | comm -23 - "$tmp/bnames" | comm -23 - "$tmp/lnames" > "$tmp/added"
while read -r path; do
    f="$mdir/$path"
    if [ -e "$f" ]; then
        sl_warn "$path: new upstream but a local file is in the way - skipped"; rc=1; continue
    fi
    if sl_dryrun; then
        echo "DRYRUN: would add $path from $utag"; continue
    fi
    sh "$here/snippets-fetch.sh" -m "$manifest" file "$path" "$urev" "$f" || {
        sl_warn "$path: fetch failed - not added"; rc=1; continue; }
    sl_update_entry "$manifest" "$path" "$(sl_sha256 "$f")" "$urev" "$utag" "$(sl_today)"
    echo "$path: added from $utag"
done < "$tmp/added"
exit "$rc"

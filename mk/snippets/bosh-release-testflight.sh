#!/bin/sh
# bosh-release-testflight.sh — deploy a dev build of a BOSH release on one
# or more stemcells, run its errands, tear it down.
#
#   bosh-release-testflight.sh overrides <manifest> <release> <version> \
#       <vm_type> <network> <disk_type> <os> [<os>...]
#       Print the ops file testflight deploys with. Pure: reads only the
#       manifest. The first OS hosts every instance group; each further
#       OS gets a copy of TESTFLIGHT_PRIMARY_GROUP (default: all) named
#       <group>-<os minus "ubuntu-">.
#   bosh-release-testflight.sh run
#       The whole cycle against BOSH_ENVIRONMENT (bosh CLI env vars).
#       Settings from the environment: TESTFLIGHT_MANIFEST (required),
#       TESTFLIGHT_STEMCELLS, TESTFLIGHT_STEMCELL_FAMILY, RELEASE_NAME,
#       TESTFLIGHT_DEPLOYMENT, TEST_ERRANDS. Missing stemcells are
#       uploaded from bosh.io.
#
# The deployment name is TESTFLIGHT_DEPLOYMENT (default
# <release>-testflight), never an inherited BOSH_DEPLOYMENT: testflight
# deletes its deployment before and after the run, so it must not pick
# up whatever deployment the caller's shell happens to target.
set -eu

VALID_OS="ubuntu-jammy ubuntu-noble ubuntu-resolute"

die() { echo "bosh-release-testflight: $*" >&2; exit 1; }

check_os() {
    for os in "$@"; do
        case " $VALID_OS " in *" $os "*) ;; *) die "unknown stemcell OS: $os (known: $VALID_OS)" ;; esac
    done
}

# "<index> <name>" per instance group, in manifest order.
groups() {
    i=0
    while name=$(bosh int "$1" --path "/instance_groups/$i/name" 2>/dev/null); do
        echo "$i $name"; i=$((i + 1))
    done
}

overrides() {
    [ $# -ge 7 ] || die "usage: overrides <manifest> <release> <version> <vm_type> <network> <disk_type> <os>..."
    manifest=$1 release=$2 version=$3 vm_type=$4 network=$5 disk_type=$6
    shift 6
    check_os "$@"
    first=$1
    primary=${TESTFLIGHT_PRIMARY_GROUP:-all}
    list=$(groups "$manifest")
    [ -n "$list" ] || die "$manifest has no instance groups"
    count=$(echo "$list" | wc -l | tr -d ' ')
    pidx=$(echo "$list" | awk -v g="$primary" '$2 == g { print $1 }')
    head=$(mktemp)
    # shellcheck disable=SC2064 # expand now: $head is local to this call
    trap "rm -f '$head'" EXIT

    {
    cat <<EOF
- type: replace
  path: /name
  value: ${TESTFLIGHT_DEPLOYMENT:-$release-testflight}
- type: replace
  path: /releases/name=$release
  value: {name: $release, version: $version}
- type: replace
  path: /stemcells
  value:
EOF
    for os in "$@"; do echo "  - {alias: $os, os: $os, version: latest}"; done

    echo "$list" | while read -r idx name; do
        cat <<EOF
- type: replace
  path: /instance_groups/name=$name/vm_type
  value: $vm_type
- type: replace
  path: /instance_groups/name=$name/networks
  value: [{name: $network}]
- type: replace
  path: /instance_groups/name=$name/stemcell
  value: $first
EOF
        if bosh int "$manifest" --path "/instance_groups/$idx/persistent_disk_type" > /dev/null 2>&1; then
            cat <<EOF
- type: replace
  path: /instance_groups/name=$name/persistent_disk_type
  value: $disk_type
EOF
        fi
    done
    } > "$head"
    cat "$head"

    shift
    [ $# -gt 0 ] || return 0
    [ -n "$pidx" ] || die "TESTFLIGHT_PRIMARY_GROUP '$primary' is not an instance group in $manifest"
    # Clone the group as it stands after the replaces above, by appending
    # a copy, then renaming the copy by index (two groups share the name
    # until then, so name= paths would be ambiguous).
    body=$(bosh int "$manifest" -o "$head" --path "/instance_groups/$pidx" | sed 's/^/    /')
    n=$count
    for os in "$@"; do
        cat <<EOF
- type: replace
  path: /instance_groups/-
  value:
$body
- type: replace
  path: /instance_groups/$n/name
  value: $primary-${os#ubuntu-}
- type: replace
  path: /instance_groups/$n/stemcell
  value: $os
EOF
        n=$((n + 1))
    done
}

run() {
    : "${TESTFLIGHT_MANIFEST:?TESTFLIGHT_MANIFEST must name the deployment manifest}"
    : "${BOSH_ENVIRONMENT:?BOSH_ENVIRONMENT must be set}"
    stemcells=${TESTFLIGHT_STEMCELLS:-$VALID_OS}
    family=${TESTFLIGHT_STEMCELL_FAMILY:-bosh-warden-boshlite}
    release=${RELEASE_NAME:-$(bosh int config/final.yml --path /final_name)}
    BOSH_DEPLOYMENT=${TESTFLIGHT_DEPLOYMENT:-$release-testflight}
    export BOSH_DEPLOYMENT
    # shellcheck disable=SC2086 # word-split the OS list on purpose
    check_os $stemcells

    tmp=$(mktemp -d)
    trap 'bosh -n delete-deployment --force > /dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

    echo "== Removing any previous $BOSH_DEPLOYMENT"
    bosh -n delete-deployment --force || true

    echo "== Building and uploading a dev release of $release"
    # A version no other upload has: a fresh checkout always builds the
    # same dev version, and a rebased upload is renamed on the director,
    # so deploying the built version would deploy an older release.
    # Deploy exactly this version: "latest" could be another run's upload.
    version="0+dev.$(date -u +%Y%m%d%H%M%S)"
    bosh -n create-release --force --version="$version" --tarball="$tmp/release.tgz"
    bosh -n upload-release "$tmp/release.tgz"

    bosh stemcells > "$tmp/stemcells"
    for os in $stemcells; do
        if grep -qw -- "$os" "$tmp/stemcells"; then
            echo "== Stemcell $os is on the director"
        else
            echo "== Uploading stemcell $family-$os from bosh.io"
            bosh -n upload-stemcell "https://bosh.io/d/stemcells/$family-$os"
        fi
    done

    bosh cloud-config > "$tmp/cloud-config.yml"
    vm_type=$(bosh int "$tmp/cloud-config.yml" --path /vm_types/0/name)
    network=$(bosh int "$tmp/cloud-config.yml" --path /networks/0/name)
    disk_type=$(bosh int "$tmp/cloud-config.yml" --path /disk_types/0/name 2>/dev/null || echo default)

    # Subshell: overrides sets its own EXIT trap, which must not replace
    # this one (it deletes the deployment).
    # shellcheck disable=SC2086
    ( overrides "$TESTFLIGHT_MANIFEST" "$release" "$version" "$vm_type" "$network" "$disk_type" $stemcells ) \
        > "$tmp/overrides.yml"

    echo "== Deploying $BOSH_DEPLOYMENT on: $stemcells"
    bosh -n deploy "$TESTFLIGHT_MANIFEST" -o "$tmp/overrides.yml"

    for errand in ${TEST_ERRANDS:-}; do
        echo "== Running errand $errand"
        bosh -n run-errand "$errand"
    done
    echo "== Testflight passed"
}

case "${1:-}" in
    overrides) shift; overrides "$@" ;;
    run)       shift; run ;;
    *) echo "usage: $0 overrides <manifest> <release> <version> <vm_type> <network> <disk_type> <os>... | run" >&2; exit 2 ;;
esac

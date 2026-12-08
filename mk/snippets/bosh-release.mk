# bosh-release.mk — BOSH release testflight and releases (vendorable)
#
# Thin wrapper over the bosh-release-*.sh components beside it.
#
#   make blobs          download the blobs config/blobs.yml lists
#   make testflight     deploy a dev build on every TESTFLIGHT_STEMCELLS
#                       OS, run TEST_ERRANDS, delete the deployment
#   make release rc     tag vX.Y.Z-rc.N, publish a GitHub prerelease with
#                       the release tarball
#   make release final  vX.Y.Z: final release commit (releases/,
#                       .final_builds/, RELEASE_MANIFESTS entries, swept
#                       changelog.d/), pushed, tagged, published
#
# Needs bump.mk and changelog.mk included, and gh-release.mk beside this
# file (included below). Notes are the changelog.d fragments plus the
# RELEASE_DEPS_GREP commits since the last final; with neither, release
# refuses. A re-run on a commit already tagged but not published only
# publishes.
#
# Settings:
#   RELEASE_NAME        Default: final_name from config/final.yml.
#   TESTFLIGHT_MANIFEST Deployment manifest. Default: ci/manifest.yml
#   TESTFLIGHT_STEMCELLS
#                       Stemcell OS list; the first hosts every instance
#                       group, each further OS gets a copy of
#                       TESTFLIGHT_PRIMARY_GROUP. Default:
#                       ubuntu-jammy ubuntu-noble ubuntu-resolute
#   TESTFLIGHT_PRIMARY_GROUP
#                       Instance group cloned per extra OS. Default: all
#   TESTFLIGHT_STEMCELL_FAMILY
#                       bosh.io stemcell name before the OS, used to
#                       upload a missing stemcell. Default:
#                       bosh-warden-boshlite
#   TESTFLIGHT_DEPLOYMENT
#                       Default: <RELEASE_NAME>-testflight. An exported
#                       BOSH_DEPLOYMENT is ignored on purpose: testflight
#                       deletes the deployment it runs against.
#   TEST_ERRANDS        Errands run after the deploy. Default: none
#   GITHUB_OWNER        Required for release. GITHUB_REPO default:
#                       <RELEASE_NAME>-boshrelease
#   RELEASE_MANIFESTS   Manifests a final rewrites. Default: manifests/*.yml
#   RELEASE_BRANCH      Branch a final pushes to. Default: current branch
#   RELEASE_DEPS_GREP   Bot bump subjects. Default: ^Bumped
#   SKIP_TESTFLIGHT     yes = release says testflight was skipped
#   BUMP_PRERELEASE_STEP (bump.mk) Step of an rc from a final. Default: minor
#   DRYRUN=yes          release prints version + notes, changes nothing
#
# The director comes from the bosh CLI environment (BOSH_ENVIRONMENT,
# BOSH_CLIENT, BOSH_CLIENT_SECRET, BOSH_CA_CERT) — never from a make
# variable, so credentials stay off the command line.

_HIDE ?= _

RELEASE_NAME               ?=
TESTFLIGHT_MANIFEST        ?= ci/manifest.yml
TESTFLIGHT_STEMCELLS       ?= ubuntu-jammy ubuntu-noble ubuntu-resolute
TESTFLIGHT_PRIMARY_GROUP   ?= all
TESTFLIGHT_STEMCELL_FAMILY ?= bosh-warden-boshlite
TESTFLIGHT_DEPLOYMENT      ?=
TEST_ERRANDS               ?=
GITHUB_OWNER               ?=
GITHUB_REPO                ?=
RELEASE_MANIFESTS          ?= manifests/*.yml
RELEASE_BRANCH             ?=
RELEASE_DEPS_GREP          ?= ^Bumped 
SKIP_TESTFLIGHT            ?=

$(_HIDE)BOSH_RELEASE_DIR := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))

PROJECT ?= $(or $(RELEASE_NAME),$(shell bosh int config/final.yml --path /final_name 2>/dev/null))
$(if $(wildcard $($(_HIDE)BOSH_RELEASE_DIR)/gh-release.mk),,$(error bosh-release.mk needs gh-release.mk beside it ($($(_HIDE)BOSH_RELEASE_DIR)) - vendor both))
include $($(_HIDE)BOSH_RELEASE_DIR)/gh-release.mk

$(_HIDE)RELEASE_KIND := $(filter rc final,$(MAKECMDGOALS))
# The script calls back into make. Passed through a variable so the
# recipe text holds no literal $(MAKE): make runs such lines even under
# -n, and `make -n release` must not release anything.
$(_HIDE)SUBMAKE := $(MAKE)

.PHONY: blobs testflight release

blobs: ## Download the release's blobs
	bosh sync-blobs

testflight: ## Deploy a dev build on each stemcell, run errands, tear down
	@RELEASE_NAME='$(RELEASE_NAME)' \
	TESTFLIGHT_MANIFEST='$(TESTFLIGHT_MANIFEST)' \
	TESTFLIGHT_STEMCELLS='$(TESTFLIGHT_STEMCELLS)' \
	TESTFLIGHT_PRIMARY_GROUP='$(TESTFLIGHT_PRIMARY_GROUP)' \
	TESTFLIGHT_STEMCELL_FAMILY='$(TESTFLIGHT_STEMCELL_FAMILY)' \
	TESTFLIGHT_DEPLOYMENT='$(TESTFLIGHT_DEPLOYMENT)' \
	TEST_ERRANDS='$(TEST_ERRANDS)' \
	sh '$($(_HIDE)BOSH_RELEASE_DIR)/bosh-release-testflight.sh' run

release: ## Cut a tagged release: make release rc|final
	@[ "$(words $($(_HIDE)RELEASE_KIND))" = 1 ] || { echo "Usage: make release rc|final" >&2; exit 1; }
	@RELEASE_NAME='$(RELEASE_NAME)' GITHUB_OWNER='$(GITHUB_OWNER)' \
	GITHUB_REPO='$(GITHUB_REPO)' TAG_PREFIX='$(TAG_PREFIX)' TAG_REMOTE='$(TAG_REMOTE)' \
	RELEASE_MANIFESTS='$(RELEASE_MANIFESTS)' RELEASE_BRANCH='$(RELEASE_BRANCH)' \
	RELEASE_DEPS_GREP='$(RELEASE_DEPS_GREP)' SKIP_TESTFLIGHT='$(SKIP_TESTFLIGHT)' \
	CHANGELOG_DIR='$(CHANGELOG_DIR)' DRYRUN='$(DRYRUN)' MAKE='$($(_HIDE)SUBMAKE)' \
	sh '$($(_HIDE)BOSH_RELEASE_DIR)/bosh-release-release.sh' $($(_HIDE)RELEASE_KIND)

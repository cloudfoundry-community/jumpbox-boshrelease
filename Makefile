# jumpbox-boshrelease — build, testflight and release targets.
# The logic lives in the vendored snippets under mk/snippets/
# (GNUMakefile-Snippets; `make snippets-status` reports drift).

.DEFAULT_GOAL := help

TAG_PREFIX           := v
BUMP_TAG_MATCH       := v[0-9]*
GITHUB_OWNER         := cloudfoundry-community
GITHUB_REPO          := jumpbox-boshrelease
TESTFLIGHT_MANIFEST  := ci/manifest.yml
TESTFLIGHT_STEMCELLS := ubuntu-jammy
TEST_ERRANDS         ?= inventory

include mk/snippets/version.mk
include mk/snippets/bump.mk
include mk/snippets/changelog.mk
include mk/snippets/bosh-release.mk
include mk/snippets/snippets.mk
include mk/snippets/help.mk

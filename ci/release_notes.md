# New

- graft v1.49.1 (https://github.com/fivetwenty-io/graft), a
  spruce-compatible YAML merger. `spruce` now runs graft; the original
  spruce stays available as `spruce-orig`. (#121)
- New property `jumpbox.spruce` (`graft`, the default, or `spruce`)
  chooses what `spruce` runs. `sudo spruce-select graft|spruce` switches
  it on a running jumpbox until the jumpbox job next starts (deploy,
  restart or reboot); `spruce-select` alone shows the current choice.
- The `inventory` errand now checks that `graft`, `spruce` and
  `spruce-orig` can merge YAML.

# Updates

- bao (openbao) v2.7.3
- certstrap v1.4.1
- credhub v2.9.64
- nats v0.5.2
- shield v9.0.2
- spiff v1.7.0-beta-10
- spruce v1.35.29 (as `spruce-orig`)
- tofu (opentofu) v1.13.11
- uaa v0.23.0
- yq v4.54.3

# Fixes

- CI blob jobs for credhub, uaa and openbao had stopped picking up new
  releases after upstream changed their file names; spiff's job skipped
  beta-10 because of how semver orders pre-release tags.

# BOSH Release for jumpbox

The `jumpbox` BOSH release sets up a jumpbox for use with BOSH/CF/Concourse,
installing utilities we've found to be generally useful for these tasks, as
well as setting up custom user environments per user.

## Usage

To deploy a jumpbox, you can use the BOSH manifests supplied with the
repository.

```
bosh -e <env> -d jumpbox deploy manifests/jumpbox.yml
```

However, that won't generally be enough, since you should customize the
configuration with your own user accounts and SSH keys.  This repository
ships with an example ops file that you can modify to include your users,
environment setup scripts, and SSH keys.

To deploy that, use the `-o` option to `bosh deploy`:

```
bosh -e <env> -d jumpbox deploy \
  -o manifests/add-user-op.yml \
  manifests/jumpbox.yml
```

The following keys have meaning, for each user account under the
`jumpbox.users` parameter:

  1. `name` (**Required**) - The username for the account.

  2. `shell` - The full path to the user's interactive shell.
     This needs to be an allowed shell (per stemcell config).
     Defaults to `/bin/bash`.

  3. `sudo` (true|false) - Whether or not grant this user the
     ability to sudo as the root (or any other) user.
     Defaults to `false`.

  4. `password` - A (cleartext) password to set for the account.
     By default, users are not able to authenticate via any
     password (and should use `ssh_keys` instead).

  5. `ssh_keys` - A YAML list of SSH keys, in the form
     `algo key-data [comment]`.  Note that the comment
     (usually in the form "username@some.host") is optional,
     and has no bearing on the functionality of the key-based
     authentication.

  6. `env` - The URL of a git-clonable environment repo.
     For an example of what you might put in such a repository,
     see <https://github.com/jhunt/env>.
     By default, no environment repository is assumed.

## Taking Inventory

The `inventory` job is an errand you can colocate on your
jumpboxen.  It will display information about the software
installed on the instance, versions, etc.


### Packages installed

The versions below are illustrative. `INCLUDES.yml` is the source of
truth for what each release actually ships.

golang-1-linux:
- go 1.latest
jumpbox:
- curl (on stemcell)
- git 2.54.0
- tmux 3.6b
  - libevent 2.1.12
- tree 2.3.2
- vim 9.2.0597
- wget 1.25.0
- s3cmd 2.4.0
- zip / unzip (on stemcell)

Precompiled binaries / scripts:
- jumpbox/bins/
  - bbr 1.9.83
  - bosh 7.11.3
  - certstrap 1.4.1
  - cf 8.19.0 (cf8 alias)
  - credhub 2.9.64
  - esuf 0.1.2
  - fly 8.3.4
  - genesis 3.0.14
  - graft 1.49.1 (spruce links to it by default; see spruce-select)
  - jq 1.8.2
  - nats 0.5.2 (natscli)
  - safe 1.27.0
  - shield 9.0.2
  - spiff 1.7.0-beta-10
  - spruce 1.35.29 (installed as spruce-orig)
  - terraform 1.5.7
  - tofu 1.13.11
  - tmate 2.4.0
  - uaa 0.23.0
  - vault 1.14.10
  - bao 2.7.3
  - yq 4.54.3


## Development and Releases

Work lands on the `develop` branch through pull requests; `main`
holds what has been released. `make help` lists the targets.

- **Testflight.** Every push to `develop` runs the `testflight` job
  in the Concourse pipeline (`ci/`): it builds a dev release, deploys
  `ci/manifest.yml` on the Jammy, Noble and Resolute stemcells, runs
  the `inventory` errand and tears it down. `make testflight` does the
  same against the BOSH director in your environment.
- **Release candidates.** The `rc` job (or `make release rc`) cuts a
  tagged GitHub prerelease from `develop`. Releases are patch releases
  unless `rc_step` in `ci/settings.yml` says `minor` or `major`.
- **Final releases.** Merge `develop` into `main` with a merge commit,
  then run the `final` job (or `make release final` on `main`). The
  `final` job runs only once `main`'s tree has passed testflight, and
  merges its release commit back into `develop`. The
  `*-skip-testflight` jobs cut the same releases without that check,
  and the release notes say so.
- **Release notes.** Each change adds a file to `changelog.d/`; the
  notes are assembled from those files, and the blob jobs' "Bumped …"
  commits become a dependency table.
- **Blob bumps.** The jobs in the `blobs` group watch upstream
  releases and commit each new blob to `develop`, where testflight then
  tests it; `ci/version_control.yml` records the version each one
  holds. The compiled packages (git, tmux, vim, wget, tree, s3cmd) are
  bumped by hand. If a blob job fails because a release had no files
  attached when Concourse first fetched it, clear that resource's cache
  (`fly -t <target> clear-resource-cache -r jumpbox-boshrelease/<job>`)
  and run the job again; a plain re-run reuses the empty fetch.
- **Pipeline.** `ci/settings.yml` holds this release's settings and
  blob jobs, `ci/pipeline.yml` the shared structure; `ci/repipe` merges
  them and sets the pipeline.

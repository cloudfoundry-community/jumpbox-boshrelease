[Chores]
- Releases are now cut with `make release rc` (a tagged GitHub
  prerelease) and `make release final`, from develop and main
  respectively; testflight runs on every push to develop, on the jammy
  stemcell.
- Release notes come from per-change files in `changelog.d/` and the
  CI's blob bump commits, which appear as a dependency table, replacing
  `ci/release_notes.md`.

# Fixes

- `cf` (CLI v8) was an empty file in v5.1.4, v5.1.5 and v5.1.6. The
  upstream tarball ships `cf` as a symlink to `cf8`, and blob ingestion
  extracted the symlink instead of the binary. This release carries the
  real cf v8.19.0 binary.

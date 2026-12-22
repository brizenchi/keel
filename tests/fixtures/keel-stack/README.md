# Vendored keel-stack fixtures

Copied verbatim from [brizenchi/keel-stack](https://github.com/brizenchi/keel-stack); do not edit.

| File | Source | Version |
| --- | --- | --- |
| `schema-1.1/health.schema.json` | `.keel-stack/health.schema.json` | health schema `x-schema-version: "1.1"`, `$id` `https://github.com/brizenchi/keel-stack/schemas/health/v1.json`; from keel-stack PR #23 (branch `feat/health-schema-version-keel-origin`, commit `09f63aa`), on top of v0.3.0 (schema 1.0) |

`tests/run.sh` validates every `health.yml` that `keel sync` generates against
this schema. keel writes `generated_by.schema_version: "1.1"`, which keel-stack
v0.3.0 (schema 1.0) does not accept yet. When keel-stack tags the release that
contains PR #23, replace this copy with the one from that tag. When the health
contract gets a new minor version, add it next to this one, bump
`HEALTH_SCHEMA_VERSION` in `template/.keel/bin/keel`, and point the tests at it.

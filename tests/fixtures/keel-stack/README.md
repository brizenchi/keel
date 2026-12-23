# Vendored keel-stack fixtures

Copied verbatim from brizenchi/keel-stack; do not edit. keel-stack is a private
repository, so keel never downloads the schema at run time: the self-test uses
this copy.

| File | Source | Version |
| --- | --- | --- |
| `schema-1.1/health.schema.json` | `.keel-stack/health.schema.json` | keel-stack tag `v0.4.0` (commit `b371f73`); health schema `x-schema-version: "1.1"`, `$id` `https://github.com/brizenchi/keel-stack/schemas/health/v1.json` |

`tests/run.sh` validates every `health.yml` that `keel sync` generates against
this schema. keel writes `generated_by.schema_version: "1.1"`, which needs
keel-stack v0.4.0 or later (v0.3.0 only knows schema 1.0). When the health
contract gets a new minor version, add it next to this one, bump
`HEALTH_SCHEMA_VERSION` in `template/.keel/bin/keel`, and point the tests at it.

# Vendored keel-stack fixtures

Copied verbatim from [brizenchi/keel-stack](https://github.com/brizenchi/keel-stack); do not edit.

| File | Source | Version |
| --- | --- | --- |
| `v0.3.0/health.schema.json` | `.keel-stack/health.schema.json` | tag `v0.3.0` (commit `fdca5f5`) |

`tests/run.sh` validates every `health.yml` that `keel sync` generates against
this schema. When keel-stack changes the health contract, add the new version
next to this one and point the tests at it.

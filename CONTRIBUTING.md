# Contributing

## Making a change

1. Create a branch, and change the module and its tests together.
2. Run `./scripts/tf.sh validate`, `./scripts/tf.sh test` and `./scripts/tf.sh docs`.
3. Open a pull request. Every check has to pass before it can be merged.

## Tests

Every `idp-module-*` repo must have `tests/plan.tftest.hcl`. CI fails if it is missing. It checks what
the module would create and which inputs it refuses. The provider is mocked, so the tests need no
Azure access and create nothing.

When you add an input, add a test for its default, one for an override, and one for each value its
validation refuses.

Mocked tests can't tell you whether Azure accepts a setting. If you change one, deploy an example
before releasing:

```bash
EXAMPLE=complete ./scripts/tf.sh apply
EXAMPLE=complete ./scripts/tf.sh plan      # should show no changes
EXAMPLE=complete ./scripts/tf.sh destroy
```

## Releases

Merging to `main` tags a release, unless only docs, tests, examples, scripts or workflows changed.
The commit messages decide the version:

| Commit message | Release |
|---|---|
| `fix: ...` or anything else | Patch |
| `feat: ...` | Minor |
| `feat!: ...` or `BREAKING CHANGE` | Major |

Removing or renaming an input or output, or anything that makes Azure replace a function app or its host storage, is a breaking
change.

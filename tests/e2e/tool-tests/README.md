# E2E runner checks

Run the runner selection and browser supervisor tests directly:

```sh
moon -C tests/e2e/tool-tests test --deny-warn
```

The executable packages retain the suite orchestration used by existing callers.
The scripts in `tools/` are compatibility launchers; assertions live in the
ordinary MoonBit white-box tests alongside their implementations.

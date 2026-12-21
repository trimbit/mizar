## Summary

<!-- Briefly describe what this pull request changes and why. -->

Fixes #

## Type of Change

- [ ] Bug fix
- [ ] New feature
- [ ] Documentation update
- [ ] Build / CI / Scripts
- [ ] Refactoring (no functional changes)

## Verification

Please check the validations you ran locally on macOS Apple Silicon:

- [ ] `make check-all` passed (shell checks, `VERSION` consistency, `vue-tsc`, Web/Swift/C++ unit tests, and `Mizar.app` bundle verification)
- [ ] If C++ tests were run directly, used `make test-cpp` / `./scripts/test.sh` (isolated `HOME`)

## Checklist

- [ ] Changes stay focused and follow [docs/development-standards.md](docs/development-standards.md)
- [ ] `CHANGELOG.md` and docs updated for user-visible behavior or config changes
- [ ] No secrets, credentials, personal paths, or `mizar_state.json` data included
- [ ] No `git submodule` entries introduced (`third-party/` is vendored)
- [ ] Contributions are compatible with `GPL-3.0-only`

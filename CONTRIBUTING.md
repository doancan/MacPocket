# Contributing

Thanks for your interest in MacPocket.

## Setup

You need an Apple Silicon Mac with the macOS and Xcode versions required by
`Package.swift`. See [Getting started](docs/development/getting-started.md).

```sh
make build
make verify   # app and package tests + localization check; must pass before you push
```

## Workflow

1. Open an issue for anything larger than a small fix so the approach can be agreed.
2. Branch from `main` using `feature/`, `fix/`, `chore/`, `refactor/` or `docs/`.
3. Add tests with the change. Bug fixes start with a failing regression test.
4. Add or update English translations for any new text
   ([Localization](docs/development/localization.md)).
5. Keep documentation in step with the code ([docs/README.md](docs/README.md)).
6. Use [Conventional Commits](https://www.conventionalcommits.org/), for example
   `fix(clipboard): avoid rewriting unchanged history`. The pull request title is checked the same way,
   because squash merging makes it the commit message.
7. A change users can notice (`feat`, `fix`, `perf`) adds a changelog fragment,
   `changelog.d/<branch-name>.md`, with its entries in English and Turkish
   ([how](changelog.d/README.md)), and leaves `CHANGELOG.md` and `CHANGELOG.tr.md` alone. A change they
   cannot notice gets the `no-changelog` label instead.
8. Open a pull request describing the user-visible change and how you verified it. `main` accepts only
   squash merges whose **verify** and **PR rules** checks pass.

Read the [conventions](docs/architecture/conventions.md) first. Changes that add a
dependency, a process or a privileged operation need a
[decision record](docs/decisions/README.md) and a security review of the new surface.

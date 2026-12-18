# Clipboard Agent Tools: Agent Guide

This file routes tasks to files and lists the rules for working in the repository.

## Documentation

| Topic | File |
|---|---|
| Pitch, requirements, install commands | `README.md` |
| Hosts, layout, SDK, tests, CI | `docs/development.md` |
| Versions, checklist, npm publishing | `docs/releasing.md` |
| Plugin navigation and editing rules | `plugins/clipboard-copy/AGENTS.md` |
| Plugin behavior and topic docs | `plugins/clipboard-copy/README.md` |
| Released changes | `plugins/clipboard-copy/CHANGELOG.md` |

Plugin changes start at `plugins/clipboard-copy/AGENTS.md`.

## Before editing

- Do not `git add` or commit until asked. Commit messages use conventional-commit format.
- Run the checks before asking for review (`docs/development.md` §Testing).
- The Codex and Pi local-install commands alter the user's Codex and Pi configuration. Run them only when the task is to install locally (`docs/development.md` §Local validation).
- A change to `package.json` `files` changes what npm publishes; update the description of the published files to match (`docs/development.md` §Hosts).

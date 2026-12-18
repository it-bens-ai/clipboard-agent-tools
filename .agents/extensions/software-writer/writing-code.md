## Named-value assignments

- `project.stacks` =
  - `bash` — `plugins/**/*.sh`, `.github/scripts/*.sh`, `plugin-tests/**/*.{bats,bash,sh}`. `plugins/clipboard-copy/shared/mcpserver_core.sh` is vendored from bash-mcp-sdk at the release pinned in `.mcp-sdk.lock`; never edit it by hand, re-vendor it with `.github/scripts/vendor-mcp-sdk.sh`.
  - `typescript` — the Pi extension `plugins/clipboard-copy/pi/*.ts`, its tests `plugin-tests/clipboard-copy/pi/*.ts`, and `plugin-tests/clipboard-copy/fixtures/pi/*.ts`. Node runs the `.ts` files directly; `tsconfig.json` only type-checks (`noEmit`, `erasableSyntaxOnly`), and `eslint.config.mjs` lints. Imports name the `.ts` extension.
- `code.primitives` =
  Before calling a helper below that has a heading in `plugins/clipboard-copy/docs/architecture.md` §Key functions, read its contract there. The invariant column names only what a caller must not lose.
  | Call shape | Raw primitive | Helper | Invariant carried |
  |---|---|---|---|
  | Pick the clipboard backend | Ad hoc `command -v` checks at the call site | `_clipboard_detect_backend` (`mcp-server-clipboard/lib/clipboard.sh`) | One OS-scoped cascade with no side effects; every unmatched case falls through to `osc52` |
  | Send bytes to the clipboard | Calling `pbcopy` / `wl-copy` / `xclip` / `xsel` / `clip.exe` / `clip`, or `_clipboard_write_backend`, directly | `_clipboard_send_stdin <backend> <bytes>` (`mcp-server-clipboard/lib/clipboard.sh`) | Backend stderr is captured under `MCP_CALL_TMPDIR` and reaches the result only on failure; OSC 52 never goes to stdout; an unknown backend ID is refused |
  | Hand an OSC 52 sequence to a host without a terminal (Pi) | Writing the sequence to a file by hand | `_clipboard_osc52_handoff <seq>`, then `_clipboard_handoff_note` after the copy summary (`mcp-server-clipboard/lib/clipboard.sh`) | The directory passes `_clipboard_check_handoff_dir`; the file is owner-only; the `OSC 52 handoff: <file name>` note is the result's last line, which the Pi extension parses |
  | Base64-encode the OSC 52 payload | Raw `base64` | `_clipboard_b64` (`mcp-server-clipboard/lib/clipboard.sh`) | No line wraps on GNU, BSD, or `openssl`; an encoder failure fails the call |
  | Read a tool argument | Hand-parsed JSON | `tool_clipboard_copy`: `jq -e` checks `.text`, then `jq -j '.text'` writes it to `$MCP_CALL_TMPDIR/text`; `tool_clipboard_copy_file`: `jq -r '.path // empty'` | NUL bytes and trailing newlines in `.text` survive; a missing argument produces an error text result and is never defaulted; a path's trailing newlines are stripped |
  | Validate a tool argument's shape | Ad hoc `[[ ]]` checks in the tool function | the tool's `inputSchema` in `mcp-server-clipboard/tools.json`, enforced by `shared/mcpserver_core.sh` before the tool runs | The core checks type, `pattern`, and `additionalProperties: false`, and refuses a schema keyword it does not enforce, such as `minLength` |
  | Validate a file argument | Ad hoc `[[ ]]` chains | the guard chain in `tool_clipboard_copy_file` (`mcp-server-clipboard/lib/clipboard.sh`) | Empty, missing, non-regular, and unreadable paths each get their own error; the schema's `"pattern": "^/"` enforces an absolute path |
  | Dispatch a JSON-RPC tool call | Ad hoc `case` on the tool name | `handle_tools_call` → `tool_<name>()` (`shared/mcpserver_core.sh`) | Only a tool `tools.json` declares runs |
  | Log from the server | `echo` | `log <level> <message>` (`shared/mcpserver_core.sh`) | stdout carries JSON-RPC responses only; code that runs during a tool call does not call `log` |
  | Reject a blocked Bash command | Ad hoc `echo … >&2; exit 2` | `block_clipboard <tool> <hint>` (`hooks/scripts/lib/common.sh`) | Exit 2 is the deny signal; the message stays host-neutral; entry scripts call `validate_clipboard_host` first |
  | Block a clipboard write that has a paste mode (`xclip`, `xsel`) | A `grep` pattern for the tool name | `check_paste_segments <tool> <paste-ERE> <hint>` (`hooks/scripts/check-clipboard.sh`) | Every call segment of the tool must carry the paste flag; a scan that fails blocks |
  | Read the PreToolUse command | Ad hoc JSON parsing in the entry script | `parse_hook_input` (`hooks/scripts/lib/common.sh`) | Sets `COMMAND`; an empty command allows |
  | Run a hook script from the Pi extension | `spawn` at the call site | `runScript` / `runGate`, with `describeFailure` for the failure text (`plugins/clipboard-copy/pi/gate.ts`) | Sets `CLIPBOARD_COPY_HOST=pi`; never rejects; any outcome other than exit 0 or 2 blocks with a `failure` |
  | Write a handed-off OSC 52 sequence to Pi's terminal | `readFileSync` and `process.stdout.write` | `handBack` (`plugins/clipboard-copy/pi/index.ts`), over `readHandoffFile` and `removeEntry` | The file is opened without following a link and must be a regular file owned by the user; it is removed after reading; only a recognized OSC 52 prefix is written, and only in `tui` mode with a TTY |
  | Create the handoff directory | `mkdtemp` | `createHandoffDirectory` (`plugins/clipboard-copy/pi/index.ts`) | The path is resolved with `realpath` and set to `0700`, as `_clipboard_check_handoff_dir` requires |
  | Pass a value into the MCP server's environment | A raw string in the server `env` | `escapeEnvironmentValue` (`plugins/clipboard-copy/pi/index.ts`) | `$` becomes `$$`, because Pi expands `$NAME` in env values |
  | Name a clipboard-copy tool as Pi sees it | A hand-written `mcp__…` string | `mcpToolName` (`plugins/clipboard-copy/pi/index.ts`) | Every character outside `[A-Za-z0-9_]` becomes `_` |
  | Read a hook script's directive output | `JSON.parse` at the call site | `readAdditionalContext` (`plugins/clipboard-copy/pi/index.ts`) | Returns the context or a named problem; never throws |
  | Return a replacement tool result | An object literal | `textResult` (`plugins/clipboard-copy/pi/index.ts`) | One text block, mirrored as the MCP `CallToolResult` in `structuredContent` |
- `code.di_pattern` = Bash. A tool function `tool_<name>()` receives the JSON arguments string as `$1` and writes its user-visible result to stdout; `run_mcp_server` dispatches it by name when `tools.json` declares the tool. Context enters through environment variables exported at the entry point: `mcp-server-clipboard/server.sh` sets `SCRIPT_DIR`, `SHARED_DIR`, `MCP_CONFIG_FILE`, `MCP_TOOLS_LIST_FILE`, and `MCP_LOG_STDERR`; `hooks/scripts/session-start.sh` resolves its prompt path from its own location. `CLIPBOARD_COPY_HOST` is unset on Claude Code and Codex and `pi` on Pi; both hook scripts exit 1 on any other value. The Pi extension sets it and `CLIPBOARD_COPY_OSC52_DIR` for the server. Clipboard utilities resolve from `PATH`, so tests substitute stubbed executables and a `PATH`-only mock directory rather than mocking calls.
- `code.export_conventions` =
  - A new MCP tool is a `tool_<name>()` in `mcp-server-clipboard/lib/clipboard.sh` plus a schema entry in `mcp-server-clipboard/tools.json`; `tools/list` advertises only the tools that file declares, and `handle_tools_call` runs only a declared tool, so a function without a schema entry is not callable. Read `plugins/clipboard-copy/AGENTS.md` §Navigation before adding one.
  - Hook logic shared by more than one script lives in `hooks/scripts/lib/common.sh`; the entry scripts source it and stay thin.
  - Scripts open with `#!/usr/bin/env bash` or `#!/bin/bash`, and BATS suites with `#!/usr/bin/env bats`. Every executable script runs under `set -euo pipefail`: `server.sh`, `shared/mcpserver_core.sh`, both hook entry scripts, and `.github/scripts/*.sh`. The sourced libraries `lib/clipboard.sh` and `lib/common.sh` do not set it and inherit it from the script that sources them.
- `code.footgun_additions` =
  - OSC 52 output must reach `/dev/tty`, or the handoff file when `CLIPBOARD_COPY_OSC52_DIR` is set. Writing the escape sequence to stdout corrupts the JSON-RPC stream.
  - Shared hook and directive text stays host-neutral. Pi-only wording goes in `hooks/prompts/host-pi.md` or behind `CLIPBOARD_COPY_HOST=pi`, as in `block_clipboard`.
  - A tool function's stdout and stderr both become the MCP `content[].text`. Neither `echo` diagnostics nor `log` calls belong in code that runs during a tool call; only the result text and error messages are printed there.
  - The hook launchers resolve the plugin root from `PLUGIN_ROOT` or `CLAUDE_PLUGIN_ROOT` and fail when neither is set. No cwd-relative fallback; `plugin-tests/clipboard-copy/plugin_launch.bats` asserts it.
  - Size is read with `wc -c` and the padding stripped (`tr -d ' '` in `tool_clipboard_copy_file`, `${bytes//[[:space:]]/}` in `tool_clipboard_copy`) because `wc` pads the count differently across platforms.
  - `hooks/hooks.json` carries the hook registration for both hosts. Changing a command there needs a matching assertion in `plugin_launch.bats`.
- `comments.preserve_patterns` =
  - The `# Tools: clipboard_copy, clipboard_copy_file` header line in `mcp-server-clipboard/lib/clipboard.sh`
  - The `# Globals set by parse_hook_input:` block above `parse_hook_input` in `hooks/scripts/lib/common.sh`
  - The `# Args:` blocks documenting `block_clipboard` and `tool_clipboard_copy`
- `domain.terms` = `clipboard_copy`, `clipboard_copy_file`, `backend` (one of `pbcopy`, `wl-copy`, `xclip`, `xsel`, `clip-exe`, `clip`, `osc52`), `clip-exe` (the backend ID for WSL's `clip.exe`), `OSC 52`, `SessionStart directive`, `PreToolUse block`, `plugin root`, `PLUGIN_ROOT`, `CLAUDE_PLUGIN_ROOT`, `additionalContext`, `CLIPBOARD_COPY_HOST`, `CLIPBOARD_COPY_OSC52_DIR`, `OSC 52 handoff` (the file the server leaves for the Pi extension to write to the terminal)
- `docs.surfaces` =
  | Surface | Owns | Shape | Single-owner |
  |---|---|---|---|
  | `README.md` | Marketplace pitch, requirements, per-host install commands, pointers into the docs | Root README | enforced |
  | `AGENTS.md` | Routing to the repository docs, repository working rules for agents | LLM pointer file | enforced |
  | `docs/development.md` | Host model (Claude Code, Codex, Pi), repository layout, vendored MCP SDK, test commands, CI, local validation | Architecture document | enforced |
  | `docs/releasing.md` | Version bumps, pre-release checklist, npm publishing | Procedural guide | enforced |
  | `plugins/clipboard-copy/README.md` | Plugin introduction, tool summary, index of the plugin docs | Module README | enforced |
  | `plugins/clipboard-copy/AGENTS.md` | Task-to-file navigation, plugin editing rules for agents, routing to the plugin docs | LLM pointer file | enforced |
  | `plugins/clipboard-copy/docs/tools.md` | Tool arguments, result text, schema validation, startup failure on a bad `tools.json`, no-echo rule in the tool descriptions | Module topic guide | enforced |
  | `plugins/clipboard-copy/docs/backends.md` | Backend detection order, native utilities, OSC 52 fallback, supported terminals | Module topic guide | enforced |
  | `plugins/clipboard-copy/docs/hooks.md` | Plugin-root resolution, SessionStart directive, Bash block matrix, hook exit codes, unsupported host | Module topic guide | enforced |
  | `plugins/clipboard-copy/docs/pi.md` | Pi package wiring, supported Pi and Node versions, Pi tool names, Pi directive, Pi Bash check, OSC 52 on Pi | Module topic guide | enforced |
  | `plugins/clipboard-copy/docs/troubleshooting.md` | Failure symptoms and fixes | Module topic guide | enforced |
  | `plugins/clipboard-copy/docs/architecture.md` | Plugin file layout, MCP wire flow, key function contracts | Architecture document | enforced |
  | `plugins/clipboard-copy/docs/testing.md` | Plugin test suites and tags, mocking helpers, manual smoke tests, Codex smoke test | Module topic guide | enforced |
  | `plugins/clipboard-copy/CHANGELOG.md` | Released changes per version | Changelog | exempt: each entry restates what its release changed |

  Runtime prompt text under `plugins/clipboard-copy/hooks/prompts/` is a runtime file, not a documentation surface.

## Post-Step-6

After editing a `.sh` file, run `shellcheck --shell=bash` on it when ShellCheck is installed, then run `.bats/bats-core/bin/bats -r plugin-tests/`. After editing a `.ts` file, run `npm run typecheck`, `npm run lint`, and `npm test`. On pushes to `main` and on pull requests, when they touch the paths filtered in `.github/workflows/ci.yml`, CI runs `.github/scripts/check-versions.sh`, the type-check, lint, and Node tests, then ShellCheck over `plugins`, `plugin-tests`, and `.github/scripts`, then the SDK pin check and BATS. It runs them twice: against the oldest supported Pi (`pi-version` in `ci.yml`) and against the Pi pinned in `package.json` devDependencies.

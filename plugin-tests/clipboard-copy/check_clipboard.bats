#!/usr/bin/env bats
# bats file_tags=clipboard-copy,hook

load 'test_helper/common_setup'

SCRIPT="check-clipboard.sh"

# =============================================================================
# BLOCK — clipboard-write commands at start of a command segment
# =============================================================================

# bats test_tags=block,pbcopy
@test "blocks pbcopy with stdin redirect" {
    assert_hook_blocks "$SCRIPT" "pbcopy < file.txt" "clipboard_copy MCP tool"
}

# bats test_tags=block,pbcopy
@test "blocks pbcopy piped from another command" {
    assert_hook_blocks "$SCRIPT" "echo hi | pbcopy" "clipboard_copy"
}

# bats test_tags=block,pbcopy
@test "blocks pbcopy with a quoted argument" {
    assert_hook_blocks "$SCRIPT" 'pbcopy < "quoted file.txt"' "clipboard_copy"
}

# Run the hook with a JSON payload read from a file, so a command larger than
# the kernel's argument limit can go in on stdin.
# Arguments: script, payload file.
run_hook_from_file() {
    local script="$1" payload="$2"
    run bash "${SCRIPTS_DIR}/${script}" < "$payload"
}

# Build a payload whose command starts with the given line and continues with
# 2 MB of filler, then run the hook on it from a file.
# A pipe into `grep -q` lets grep exit at its first match; the writer then dies
# of SIGPIPE, and `set -o pipefail` turns that into a failed check, so the hook
# would allow the command. The tail is far larger than the pipe buffer on
# either platform, which keeps the writer writing long enough for the race to
# hit. Each of the four tools' checks is an independent line, so each gets its
# own case.
# Arguments: script, first line of the command.
run_hook_on_large_command() {
    local script="$1" first_line="$2"
    local command_file="${BATS_TEST_TMPDIR}/command"
    local payload="${BATS_TEST_TMPDIR}/payload"
    {
        printf '%s\n' "$first_line"
        head -c 2000000 /dev/zero | tr '\0' 'a'
    } > "$command_file"
    jq -Rs '{tool_input: {command: .}}' "$command_file" > "$payload"

    run_hook_from_file "$script" "$payload"
}

# bats test_tags=block,pbcopy,large
@test "blocks pbcopy at the start of a command longer than the pipe buffer" {
    run_hook_on_large_command "$SCRIPT" 'pbcopy < f.txt'
    assert_failure 2
}

# bats test_tags=block,wl-copy,large
@test "blocks wl-copy at the start of a command longer than the pipe buffer" {
    run_hook_on_large_command "$SCRIPT" 'wl-copy < f.txt'
    assert_failure 2
}

# bats test_tags=block,clip,large
@test "blocks clip.exe at the start of a command longer than the pipe buffer" {
    run_hook_on_large_command "$SCRIPT" 'clip.exe < f.txt'
    assert_failure 2
}

# bats test_tags=block,clip,large
@test "blocks clip at the start of a command longer than the pipe buffer" {
    run_hook_on_large_command "$SCRIPT" 'clip < f.txt'
    assert_failure 2
}

# bats test_tags=block,pbcopy
@test "blocks pbcopy after && chain" {
    run_hook "$SCRIPT" "cd /tmp && pbcopy < f.txt"
    assert_failure 2
}

# bats test_tags=block,pbcopy
@test "blocks pbcopy after ; separator" {
    run_hook "$SCRIPT" "date ; pbcopy < f.txt"
    assert_failure 2
}

# bats test_tags=block,wl-copy
@test "blocks wl-copy piped" {
    assert_hook_blocks "$SCRIPT" "echo hi | wl-copy" "clipboard_copy"
}

# bats test_tags=block,clip
@test "blocks clip.exe piped" {
    run_hook "$SCRIPT" "ls | clip.exe"
    assert_failure 2
}

# bats test_tags=block,clip
@test "blocks bare clip command" {
    run_hook "$SCRIPT" "echo hi | clip"
    assert_failure 2
}

# bats test_tags=block,xclip
@test "blocks xclip with no flags (defaults to copy mode)" {
    run_hook "$SCRIPT" "echo hi | xclip"
    assert_failure 2
}

# bats test_tags=block,xclip
@test "blocks xclip -i" {
    run_hook "$SCRIPT" "echo hi | xclip -i"
    assert_failure 2
}

# bats test_tags=block,xclip
@test "blocks xclip -selection clipboard (no -o)" {
    run_hook "$SCRIPT" "echo hi | xclip -selection clipboard"
    assert_failure 2
}

# bats test_tags=block,xsel
@test "blocks xsel --clipboard --input" {
    run_hook "$SCRIPT" "echo hi | xsel --clipboard --input"
    assert_failure 2
}

# bats test_tags=block,xsel
@test "blocks xsel -bi" {
    run_hook "$SCRIPT" "echo hi | xsel -bi"
    assert_failure 2
}

# bats test_tags=block,xclip
@test "blocks xclip write before a later xclip paste" {
    run_hook "$SCRIPT" "xclip -i < f; xclip -o"
    assert_failure 2
}

# bats test_tags=block,xclip
@test "blocks xclip write after an xclip paste pipe" {
    run_hook "$SCRIPT" "xclip -o | xclip -i"
    assert_failure 2
}

# bats test_tags=block,xsel
@test "blocks xsel write before a later xsel paste" {
    run_hook "$SCRIPT" "xsel -i < f && xsel -o"
    assert_failure 2
}

# bats test_tags=block,xsel
@test "blocks xsel write after an xsel paste pipe" {
    run_hook "$SCRIPT" "xsel --output | xsel --input"
    assert_failure 2
}

# =============================================================================
# BLOCK MESSAGE — tool names as the host spells them
# =============================================================================

# Run the hook on a command with the given CLIPBOARD_COPY_HOST, "unset" for none.
# Arguments: host, command.
run_hook_on_host() {
    local -a host_env=(-u CLIPBOARD_COPY_HOST)
    [[ "$1" == "unset" ]] || host_env=("CLIPBOARD_COPY_HOST=$1")
    run_hook "$SCRIPT" "$2" "${host_env[@]}"
}

# bats test_tags=block,host
@test "without CLIPBOARD_COPY_HOST the block message names the tools unprefixed" {
    run_hook_on_host unset "echo hi | pbcopy"

    assert_failure 2
    assert_output "Use the clipboard_copy MCP tool instead.

Bad command detected: echo hi | pbcopy

Use clipboard_copy with the text directly, or clipboard_copy_file with an absolute path when the content is already on disk.

The clipboard-copy MCP tool:
  - Auto-detects the right backend per OS (pbcopy / wl-copy / xclip / xsel / clip.exe / clip)
  - Falls back to OSC 52 over SSH and in headless environments"
}

# bats test_tags=block,host
@test "on pi the block message names the tools as a codemode script calls them" {
    run_hook_on_host pi "echo hi | pbcopy"

    assert_failure 2
    assert_output "Call tools.mcp__clipboard_copy__clipboard_copy(...) from a codemode script instead.

Bad command detected: echo hi | pbcopy

Use tools.mcp__clipboard_copy__clipboard_copy(...) with the text directly, or tools.mcp__clipboard_copy__clipboard_copy_file(...) with an absolute path when the content is already on disk.

The clipboard-copy MCP tool:
  - Auto-detects the right backend per OS (pbcopy / wl-copy / xclip / xsel / clip.exe / clip)
  - Falls back to OSC 52 over SSH and in headless environments"
}

# bats test_tags=block,host
@test "an unsupported CLIPBOARD_COPY_HOST fails a clipboard write with a message naming the value" {
    run_hook_on_host codex "echo hi | pbcopy"

    assert_failure 1
    assert_output 'clipboard-copy: unsupported CLIPBOARD_COPY_HOST "codex"; expected pi or unset'
}

# bats test_tags=block,message,xclip
@test "an xclip block message carries the xclip paste-flag hint" {
    run_hook "$SCRIPT" "echo hi | xclip -selection clipboard"

    assert_failure 2
    assert_line "Use clipboard_copy with the text directly, or clipboard_copy_file with an absolute path when the content is already on disk. (xclip -o / -out for paste is allowed.)"
}

# bats test_tags=block,message,xsel
@test "an xsel block message carries the xsel paste-flag hint" {
    run_hook "$SCRIPT" "echo hi | xsel --clipboard"

    assert_failure 2
    assert_line "Use clipboard_copy with the text directly, or clipboard_copy_file with an absolute path when the content is already on disk. (xsel -o / --output for paste is allowed.)"
}

# bats test_tags=allow,host
@test "an unsupported CLIPBOARD_COPY_HOST fails a command that writes no clipboard" {
    run_hook_on_host codex "git status"

    assert_failure 1
    assert_output 'clipboard-copy: unsupported CLIPBOARD_COPY_HOST "codex"; expected pi or unset'
}

# bats test_tags=block,host
@test "on pi a hint's qualified tool name gets the codemode call form without a second prefix" {
    run env CLIPBOARD_COPY_HOST=pi bash -c 'source "$1"; COMMAND="echo hi | pbcopy"; block_clipboard clipboard_copy "Use mcp__clipboard_copy__clipboard_copy_file when the content is on disk, or clipboard_copy for inline text."' _ "${SCRIPTS_DIR}/lib/common.sh"

    assert_failure 2
    assert_line "Use tools.mcp__clipboard_copy__clipboard_copy_file(...) when the content is on disk, or tools.mcp__clipboard_copy__clipboard_copy(...) for inline text."
}

# bats test_tags=block,host,pi
@test "on pi a hint keeps a tool already written as a codemode call" {
    run env CLIPBOARD_COPY_HOST=pi bash -c 'source "$1"; COMMAND="echo hi | pbcopy"; block_clipboard clipboard_copy "Call tools.mcp__clipboard_copy__clipboard_copy_file(...) when the content is on disk."' _ "${SCRIPTS_DIR}/lib/common.sh"

    assert_failure 2
    assert_line "Call tools.mcp__clipboard_copy__clipboard_copy_file(...) when the content is on disk."
}

# bats test_tags=block,host,pi
@test "on pi an already-qualified tool argument is not prefixed twice" {
    run env CLIPBOARD_COPY_HOST=pi bash -c 'source "$1"; COMMAND="echo hi | pbcopy"; block_clipboard mcp__clipboard_copy__clipboard_copy_file "Use clipboard_copy_file with an absolute path."' _ "${SCRIPTS_DIR}/lib/common.sh"

    assert_failure 2
    assert_line "Call tools.mcp__clipboard_copy__clipboard_copy_file(...) from a codemode script instead."
}

# bats test_tags=block,host,pi
@test "on pi a bare tool argument is prefixed once" {
    run env CLIPBOARD_COPY_HOST=pi bash -c 'source "$1"; COMMAND="echo hi | pbcopy"; block_clipboard clipboard_copy_file "Use clipboard_copy_file with an absolute path."' _ "${SCRIPTS_DIR}/lib/common.sh"

    assert_failure 2
    assert_line "Call tools.mcp__clipboard_copy__clipboard_copy_file(...) from a codemode script instead."
}

# =============================================================================
# ALLOW — paste reads, unrelated commands, false-positive guards
# =============================================================================

# bats test_tags=allow,paste
@test "allows pbpaste" {
    run_hook "$SCRIPT" "pbpaste"
    assert_success
}

# bats test_tags=allow,paste
@test "allows wl-paste" {
    run_hook "$SCRIPT" "wl-paste"
    assert_success
}

# bats test_tags=allow,paste
@test "allows xclip -o (paste mode, first-arg flag)" {
    run_hook "$SCRIPT" "xclip -o > out.txt"
    assert_success
}

# bats test_tags=allow,paste
@test "allows xclip -selection clipboard -out" {
    run_hook "$SCRIPT" "xclip -selection clipboard -out"
    assert_success
}

# bats test_tags=allow,paste
@test "allows xsel -o" {
    run_hook "$SCRIPT" "xsel -o"
    assert_success
}

# bats test_tags=allow,paste
@test "allows xsel --clipboard --output" {
    run_hook "$SCRIPT" "xsel --clipboard --output"
    assert_success
}

# bats test_tags=allow,xclip
@test "allows xclip paste piped to grep" {
    run_hook "$SCRIPT" "xclip -o | grep x"
    assert_success
}

# bats test_tags=allow,paste,xclip
@test "allows xclip -selection clipboard -o directly before a pipe" {
    run_hook "$SCRIPT" "xclip -selection clipboard -o|grep x"
    assert_success
}

# bats test_tags=allow,xclip,xsel
@test "allows xclip paste followed by xsel paste" {
    run_hook "$SCRIPT" "xclip -o; xsel -o"
    assert_success
}

# bats test_tags=allow,xclip,xsel
@test "allows xsel paste followed by xclip paste" {
    run_hook "$SCRIPT" "xsel -o && xclip -out"
    assert_success
}

# bats test_tags=allow,xclip
@test "allows a word ending in xclip before an xclip paste" {
    # The segment pattern needs a separator or the start of the line before
    # the tool name and whitespace after it, so "12345xclip" is not a call.
    run_hook "$SCRIPT" "echo 12345xclip -i; ls | xclip -o"
    assert_success
}

# bats test_tags=allow,unrelated
@test "allows unrelated git command" {
    run_hook "$SCRIPT" "git status"
    assert_success
}

# bats test_tags=allow,unrelated
@test "allows unrelated command with a quoted argument" {
    run_hook "$SCRIPT" 'printf "%s" "quoted value"'
    assert_success
}

# bats test_tags=allow,unrelated
@test "allows unrelated ls command" {
    run_hook "$SCRIPT" "ls -la /tmp"
    assert_success
}

# bats test_tags=allow,false-positive
@test "does not trigger on 'clipper' (substring of clip)" {
    run_hook "$SCRIPT" "clipper --help"
    assert_success
}

# bats test_tags=allow,false-positive
@test "does not trigger on 'echo clipboard-test'" {
    run_hook "$SCRIPT" "echo clipboard-test"
    assert_success
}

# bats test_tags=allow,false-positive
@test "does not trigger on 'grep clip file.txt' (clip is the search term)" {
    run_hook "$SCRIPT" "grep clip file.txt"
    assert_success
}

# bats test_tags=allow,false-positive,xclip
@test "does not trigger on a word that starts with xclip but is not a call" {
    run_hook "$SCRIPT" "echo xclipo -i"
    assert_success
}

# =============================================================================
# Robustness
# =============================================================================

# bats test_tags=robust
@test "empty command passes through (allow)" {
    run bash -c 'printf "%s" "{\"tool_input\":{\"command\":\"\"}}" | bash "$1"' \
        _ "${SCRIPTS_DIR}/${SCRIPT}"
    assert_success
}

#!/bin/bash
# Shared functions for the clipboard-copy hook scripts. Claude Code and Codex
# run them as hooks; the Pi extension runs them directly.
#
# Globals set by parse_hook_input:
#   COMMAND - The bash command being checked

# Read the JSON tool-call input from stdin and extract .tool_input.command.
# Exits 0 (allow) when the command field is empty. Input that is not JSON
# fails loudly instead: jq reports it on stderr and its non-zero status ends
# the script.
parse_hook_input() {
    local input
    input=$(cat)
    COMMAND=$(echo "$input" | jq -r '.tool_input.command // empty')
    if [[ -z "$COMMAND" ]]; then
        exit 0
    fi
}

# Reject a CLIPBOARD_COPY_HOST this plugin does not support. Claude Code and
# Codex leave it unset; the Pi extension sets it to pi.
validate_clipboard_host() {
    case "${CLIPBOARD_COPY_HOST:-}" in
        ""|pi)
            ;;
        *)
            printf 'clipboard-copy: unsupported CLIPBOARD_COPY_HOST "%s"; expected pi or unset\n' "${CLIPBOARD_COPY_HOST}" >&2
            exit 1
            ;;
    esac
}

# Block the command with a formatted hint and exit 2 (deny).
# With CLIPBOARD_COPY_HOST=pi, the message names the tools in the form a pi
# codemode script calls them.
# Args:
#   $1 = MCP tool to suggest (e.g. "clipboard_copy")
#   $2 = hint shown to the model
block_clipboard() {
    local tool="$1"
    local hint="$2"
    local instead="Use the ${tool} MCP tool instead."

    if [[ "${CLIPBOARD_COPY_HOST:-}" == "pi" ]]; then
        # On Pi, name the tool and every tool name in the hint as a codemode call.
        tool="tools.mcp__clipboard_copy__${tool}(...)"
        instead="Call ${tool} from a codemode script instead."
        hint=$(printf '%s' "$hint" | sed -E 's/(clipboard_copy(_file)?)/tools.mcp__clipboard_copy__\1(...)/g')
    fi

    {
        echo "${instead}"
        echo ""
        echo "Bad command detected: ${COMMAND}"
        echo ""
        echo "${hint}"
    } >&2
    exit 2
}

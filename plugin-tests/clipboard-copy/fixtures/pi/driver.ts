// Scripted model for pi_e2e.bats. Registers the faux provider (model faux/faux-1), answers each
// model request with the next turn of the $SCENARIO script, and records every request's messages
// in $TRACE so the suite can assert the system prompt section the package extension adds.
import { appendFileSync, readdirSync, writeFileSync } from "node:fs";
import {
  fauxAssistantMessage,
  fauxProvider,
  type FauxResponseFactory,
  fauxText,
  fauxToolCall,
  type ToolCall,
} from "@earendil-works/pi-ai";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

function requiredEnvironmentVariable(name: string): string {
  const value = process.env[name];
  if (value === undefined || value === "") {
    throw new Error(`driver.ts: ${name} must be set`);
  }
  return value;
}

const SCENARIO = requiredEnvironmentVariable("SCENARIO");
const TRACE = requiredEnvironmentVariable("TRACE");
const FILE_PATH = requiredEnvironmentVariable("CLIPBOARD_COPY_FILE");
// Only the `tui` scenario sets it: interactive pi keeps waiting for editor input after the last
// turn, so the suite needs a marker to close the pipe it holds open on pi's stdin.
const SETTLE_FILE = process.env.SETTLE_FILE;
// eslint-disable-next-line sonarjs/publicly-writable-directories -- the suite points TMPDIR at its own directory
const TMPDIR = process.env.TMPDIR;

/**
Records the entries under $TMPDIR before each model request in the scenarios that hand OSC 52 off
through it. The request that follows the tool call runs after the extension's tool_result handler
and before pi's session_shutdown removes the whole handoff directory, so the suite can tell
whether the handler deleted the handoff file itself.
*/
function recordTemporaryDirectoryEntries(): void {
  if (TMPDIR === undefined || TMPDIR === "" || (SCENARIO !== "osc52" && SCENARIO !== "tui")) {
    return;
  }
  appendFileSync(`${TRACE}.tmpdir`, `${JSON.stringify(readdirSync(TMPDIR, { recursive: true }))}\n`);
}

/**
A codemode call whose script returns the awaited result of one clipboard-copy tool call.
*/
function codemodeCall(tool: string, args: Record<string, string>, id: string): ToolCall {
  return fauxToolCall("codemode", { code: `return await tools.${tool}(${JSON.stringify(args)});` }, { id });
}

const copyText = codemodeCall("mcp__clipboard_copy__clipboard_copy", { text: "hello pi" }, "copy-text");

const copyFile = codemodeCall("mcp__clipboard_copy__clipboard_copy_file", { path: FILE_PATH }, "copy-file");

// The text is q"b\s, LF, cr, CR, `t` ${x}, LF. Its literal is written by hand as host-pi.md tells the
// model to: a double-quoted string with \ as \\, " as \", LF as \n and CR as \r, never JSON.stringify.
const copyEscaped = fauxToolCall(
  "codemode",
  { code: 'return await tools.mcp__clipboard_copy__clipboard_copy({ text: "q\\"b\\\\s\\ncr\\r`t` ${x}\\n" });' },
  { id: "copy-escaped" },
);

// Pi validates the arguments before the server runs, so a call without text rejects in the script.
const copyWithoutText = fauxToolCall(
  "codemode",
  {
    code: "try { return { resolved: await tools.mcp__clipboard_copy__clipboard_copy({}) }; } catch (error) { return { threw: error.message }; }",
  },
  { id: "copy-without-text" },
);

const bashPbcopy = fauxToolCall("bash", { command: "printf x | pbcopy" }, { id: "bash-pbcopy" });

/**
One assistant turn per model request; the last turn ends the run with plain text.
*/
const SCENARIOS: Record<string, (ToolCall | ToolCall[] | string)[]> = {
  codemode: [copyText, copyFile, copyEscaped, copyWithoutText, bashPbcopy, "done"],
  osc52: [codemodeCall("mcp__clipboard_copy__clipboard_copy", { text: "osc52 pi" }, "copy-text-osc52"), "done"],
  tui: [codemodeCall("mcp__clipboard_copy__clipboard_copy", { text: "osc52 pi" }, "copy-text-tui"), "done"],
};

const turns = SCENARIOS[SCENARIO];
if (turns === undefined) {
  throw new Error(`driver.ts: unknown SCENARIO ${SCENARIO}`);
}

const responses: FauxResponseFactory[] = turns.map((turn) => (context) => {
  recordTemporaryDirectoryEntries();
  appendFileSync(TRACE, `${JSON.stringify(context.messages)}\n`);
  return fauxAssistantMessage(typeof turn === "string" ? fauxText(turn) : turn);
});

export default function driver(pi: ExtensionAPI): void {
  const faux = fauxProvider();
  faux.setResponses(responses);
  pi.registerProvider(faux.provider);
  // Interactive pi blocks on its editor after the last turn, so the `tui` scenario ends through
  // ctx.shutdown(). The marker file tells the suite pi has settled, which closes the pipe it holds
  // open on stdin; pi then exits normally, which runs session_shutdown.
  if (SETTLE_FILE !== undefined) {
    pi.on("agent_settled", (_event, ctx) => {
      writeFileSync(SETTLE_FILE, "settled\n");
      ctx.shutdown();
    });
  }
}

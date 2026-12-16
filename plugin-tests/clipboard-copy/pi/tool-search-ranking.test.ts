import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import test, { type TestContext } from "node:test";
import { fileURLToPath } from "node:url";
import { createMcpToolName } from "@earendil-works/pi-mcp";
import clipboardCopy from "../../../plugins/clipboard-copy/pi/index.ts";
import { registerOnFakePi } from "./fake-pi.ts";
import { makeTemporaryDirectory } from "./temporary-directory.ts";

const PLUGIN_DIR = fileURLToPath(new URL("../../../plugins/clipboard-copy", import.meta.url));
const SERVER_NAME = "clipboard-copy";

interface ToolDefinition {
  description: string;
  inputSchema: Record<string, unknown>;
  name: string;
}

interface DiscoveryTool {
  description: string;
  inputSchema: Record<string, unknown>;
  name: string;
}

interface DiscoveryModule {
  searchCatalog: (catalog: { namespaces: never[]; tools: DiscoveryTool[] }, query: string, limit: number) => DiscoveryTool[];
}

interface McpHelpersModule {
  isMcpInputSchemaDeclarable: (schema: unknown) => boolean;
  mcpServerSummary: (description: string | undefined, instructions: string | undefined) => string;
}

// Mirrors the limit Pi applies to a server description before it is ranked; longer text is cut.
const MAX_SERVER_DESCRIPTION_CHARS = 250;

// A non-literal specifier keeps tsc from resolving it, since pi-codemode before 1.9.0 has no "./discovery" export.
const DISCOVERY_SPECIFIER = ["@earendil-works/pi-codemode", "discovery"].join("/");

function installedPiVersion(): string {
  const entry = fileURLToPath(import.meta.resolve("@earendil-works/pi-coding-agent"));
  const file = path.join(path.dirname(path.dirname(entry)), "package.json");
  const manifest = JSON.parse(readFileSync(file, "utf8")) as { name?: unknown; version?: unknown };
  if (manifest.name !== "@earendil-works/pi-coding-agent" || typeof manifest.version !== "string") {
    throw new Error(`${file} is not the pi-coding-agent manifest with a string "version"`);
  }
  return manifest.version;
}

// From 1.9.0, Pi ranks `tool_search` through `searchCatalog`, checks MCP input schemas with
// `isMcpInputSchemaDeclarable`, and cuts server descriptions to 250 characters; earlier releases do none of this.
function skipReason(version: string): false | string {
  const [major, minor] = version.split(".").map(Number);
  if (major === undefined || minor === undefined || !Number.isSafeInteger(major) || !Number.isSafeInteger(minor)) {
    throw new TypeError(`pi-coding-agent version "${version}" does not start with major.minor`);
  }
  return major === 1 && minor < 9 ? `pi ${version} has no searchCatalog or isMcpInputSchemaDeclarable; both exist from 1.9.0` : false;
}

const PI_VERSION = installedPiVersion();
const SKIP = skipReason(PI_VERSION);

async function loadDiscovery(): Promise<DiscoveryModule> {
  const loaded = (await import(DISCOVERY_SPECIFIER)) as Record<string, unknown>;
  if (typeof loaded.searchCatalog !== "function") {
    throw new TypeError(`${DISCOVERY_SPECIFIER} has no function export "searchCatalog" on pi ${PI_VERSION}`);
  }
  return loaded as unknown as DiscoveryModule;
}

async function loadMcpHelpers(): Promise<McpHelpersModule> {
  const loaded = (await import("@earendil-works/pi-mcp")) as Record<string, unknown>;
  for (const exportName of ["isMcpInputSchemaDeclarable", "mcpServerSummary"]) {
    if (typeof loaded[exportName] !== "function") {
      throw new TypeError(`@earendil-works/pi-mcp has no function export "${exportName}" on pi ${PI_VERSION}`);
    }
  }
  return loaded as unknown as McpHelpersModule;
}

function loadCatalog(): ToolDefinition[] {
  const file = path.join(PLUGIN_DIR, "mcp-server-clipboard", "tools.json");
  const catalog = JSON.parse(readFileSync(file, "utf8")) as { tools: unknown };
  if (!Array.isArray(catalog.tools) || catalog.tools.length === 0) {
    throw new Error(`${file} has no tools`);
  }
  for (const [index, tool] of catalog.tools.entries()) {
    const candidate = tool as Record<string, unknown>;
    if (typeof candidate.name !== "string" || candidate.name === "") {
      throw new TypeError(`${file} tool at index ${String(index)} has no non-empty string "name"`);
    }
    if (typeof candidate.description !== "string") {
      throw new TypeError(`${file} tool "${candidate.name}" has no string "description"`);
    }
    if (typeof candidate.inputSchema !== "object" || candidate.inputSchema === null || Array.isArray(candidate.inputSchema)) {
      throw new TypeError(`${file} tool "${candidate.name}" has no object "inputSchema"`);
    }
  }
  return catalog.tools as ToolDefinition[];
}

/**
The server description the extension registers when its session starts.
*/
async function registeredDescription(t: TestContext): Promise<string> {
  const fake = registerOnFakePi(clipboardCopy);
  const start = fake.handlers.get("session_start");
  const shutdown = fake.handlers.get("session_shutdown");
  if (start === undefined || shutdown === undefined) {
    throw new Error("the extension registered no session_start or no session_shutdown handler");
  }
  await start({ reason: "startup", type: "session_start" }, { cwd: makeTemporaryDirectory(t), hasUI: false, mode: "print" });
  const server = fake.servers.get(SERVER_NAME);
  // Removes the handoff directory the session start created.
  await shutdown({ reason: "quit", type: "session_shutdown" }, {});
  if (server?.description === undefined || server.description.trim() === "") {
    throw new Error(`the extension registered no "${SERVER_NAME}" server with a non-empty description`);
  }
  return server.description;
}

test("pi declares every tool's input schema and ranks the whole server description", { skip: SKIP }, async (t) => {
  // Fail vector: a tool input schema pi would not declare, so tool_search never offers the tool; a
  // server description longer than pi keeps, so pi ranks a cut version of it.
  const { isMcpInputSchemaDeclarable, mcpServerSummary } = await loadMcpHelpers();
  const description = mcpServerSummary(await registeredDescription(t), undefined);

  assert.deepEqual(
    loadCatalog()
      .filter((tool) => !isMcpInputSchemaDeclarable(tool.inputSchema))
      .map((tool) => tool.name),
    [],
    "tools whose input schema pi would not declare, and so would never find in tool_search",
  );
  assert.ok(
    description.length <= MAX_SERVER_DESCRIPTION_CHARS,
    `the server description has ${String(description.length)} characters; pi cuts it at ${String(MAX_SERVER_DESCRIPTION_CHARS)}`,
  );
});

test("the server description shares no search term with any tool name", { skip: SKIP }, async (t) => {
  // Fail vector: a description word such as "clipboard", "copy", "file", or "mcp", which every tool
  // document then carries and which blurs the ranking between the tools. A search for the
  // description finds a name-only document exactly when a description term is a name term.
  const { searchCatalog } = await loadDiscovery();
  const names = loadCatalog().flatMap((tool) => [tool.name, createMcpToolName(SERVER_NAME, tool.name)]);
  const catalog = {
    namespaces: [],
    tools: names.map((name) => ({ description: "", inputSchema: { type: "object" }, name })),
  };

  const description = await registeredDescription(t);
  const control = { namespaces: [], tools: [{ description, inputSchema: { type: "object" }, name: "control" }] };

  // A description without a search term, only stop words or punctuation, would find nothing either way.
  assert.equal(searchCatalog(control, description, 1).length, 1, "the server description has no search term");
  assert.deepEqual(
    searchCatalog(catalog, description, names.length).map((tool) => tool.name),
    [],
  );
});

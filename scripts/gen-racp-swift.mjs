#!/usr/bin/env node
/**
 * Generate the Slyy iOS client's RACP models from the vendored contract,
 * `contract/racp.schema.json`, into `Codable` Swift structs in SlyyCore.
 *
 *   node scripts/gen-racp-swift.mjs           write RacpModels.swift
 *   node scripts/gen-racp-swift.mjs --check   fail if it is stale (CI)
 *
 * Unknown enum values decode to `.unknown(raw)`, so a newer Host (minor
 * protocol additions) never crashes an older phone. Needs Node 18+, no
 * dependencies.
 */
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const schemaPath = join(root, "contract/racp.schema.json");
const swiftPath = join(root, "ios/SlyyCore/Sources/SlyyCore/RacpModels.swift");

/** The subset of the contract the phone uses. Order is output order. */
const ROOTS = [
  "RequestContext", "Cursor", "RemoteError", "Limits", "Policy", "InitializeParams", "InitializeResult",
  "HostSummary", "ProjectSummary", "Session", "Turn", "ItemSummary", "ApprovalRequest", "ApprovalResponse",
  "ApprovalResult", "InputRequest", "InputResponse", "SessionSnapshot", "EventEnvelope", "DeviceSummary",
  "IssuePairingResult", "PairResult",
];

const ENUM_NAMES = new Map([
  ["approver,controller,owner,viewer", "RacpRole"],
  ["accept-edits,ask,auto", "PermissionMode"],
  ["agent,goal,plan", "SessionMode"],
  ["aborted,error,idle,running,waiting_permission", "SessionStatus"],
  ["awaiting_approval,inactive,planning", "PlanningState"],
  ["canceled,completed,failed,interrupted,queued,running,waiting_approval,waiting_input", "TurnStatus"],
  ["queue,reject_if_busy", "TurnAdmission"],
  ["compaction,message,tool", "ItemType"],
  ["completed,streaming", "ItemStatus"],
  ["host,session", "EventScope"],
  ["goal,plan,tool", "ApprovalKind"],
  ["high,low,medium", "Risk"],
  ["allow-once,allow-session,approve,deny,reject", "ApprovalDecision"],
  ["canceled,expired,resolved", "ApprovalStatus"],
  ["RACP-GRPC,RACP-HTTP,RACP-WS", "Binding"],
  ["offline,online", "HostStatus"],
]);

const schemas = JSON.parse(readFileSync(schemaPath, "utf8"));
const pascal = (text) => text.replace(/(^|[^A-Za-z0-9]+)([A-Za-z0-9])/g, (_, __, c) => c.toUpperCase());
const camel = (text) => {
  const p = pascal(/^[A-Z0-9-]+$/.test(text) ? text.toLowerCase() : text);
  return p.charAt(0).toLowerCase() + p.slice(1);
};

// ---------------------------------------------------------------------------
// Schema → neutral type model
// ---------------------------------------------------------------------------

/** @type {Map<string, {name: string, values: string[]}>} */
const enums = new Map();
/** @type {Map<string, {name: string, fields: Array<{name: string, type: any, required: boolean}>}>} */
const structs = new Map();
const structByShape = new Map();
const canonical = (schema) => JSON.stringify(schema);

for (const name of ROOTS) structByShape.set(canonical(schemas[name]), name);

function enumFor(values, fallbackName) {
  const key = [...values].sort().join(",");
  if (!enums.has(key)) enums.set(key, { name: ENUM_NAMES.get(key) ?? fallbackName, values });
  return { kind: "enum", name: enums.get(key).name };
}

function typeOf(schema, ownerName, propName) {
  if (schema.anyOf) {
    if (schema.anyOf.every((member) => "const" in member)) {
      return enumFor(schema.anyOf.map((member) => member.const), ownerName + pascal(propName));
    }
    const nonNull = schema.anyOf.filter((member) => member.type !== "null");
    if (nonNull.length === 1 && nonNull.length < schema.anyOf.length) {
      return { kind: "nullable", of: typeOf(nonNull[0], ownerName, propName) };
    }
    return { kind: "json" };
  }
  switch (schema.type) {
    case "string": return { kind: "string" };
    case "integer": return { kind: "int" };
    case "number": return { kind: "double" };
    case "boolean": return { kind: "bool" };
    case "array": return { kind: "array", of: typeOf(schema.items ?? {}, ownerName, propName.replace(/s$/, "")) };
    case "object": return { kind: "struct", name: structFor(schema, ownerName + pascal(propName)) };
    default: return { kind: "json" };
  }
}

function structFor(schema, name) {
  const shape = canonical(schema);
  const existing = structByShape.get(shape);
  const finalName = existing ?? name;
  if (structs.has(finalName)) return finalName;
  structByShape.set(shape, finalName);
  const entry = { name: finalName, fields: [] };
  structs.set(finalName, entry);
  const required = new Set(schema.required ?? []);
  for (const [prop, propSchema] of Object.entries(schema.properties ?? {})) {
    entry.fields.push({ name: prop, type: typeOf(propSchema, finalName, prop), required: required.has(prop) });
  }
  return finalName;
}

for (const name of ROOTS) {
  if (!schemas[name]) throw new Error(`schema ${name} missing from ${relative(root, schemaPath)}`);
  structFor(schemas[name], name);
}

const header = "// GENERATED by scripts/gen-racp-swift.mjs from contract/racp.schema.json.\n// Do not edit; run `node scripts/gen-racp-swift.mjs`.\n";

// ---------------------------------------------------------------------------
// Swift
// ---------------------------------------------------------------------------

const SWIFT_KEYWORDS = new Set(["default", "protocol", "case", "class", "struct", "enum", "func", "in", "is", "as", "self", "Type", "repeat", "return", "where", "operator", "extension", "import", "init", "internal", "public", "private", "static", "subscript", "var", "let", "switch", "while", "for", "if", "else", "do", "catch", "throw", "try", "true", "false", "nil", "super", "break", "continue", "defer", "guard", "fallthrough"]);
const swiftIdent = (name) => (SWIFT_KEYWORDS.has(name) ? `\`${name}\`` : name);

function swiftType(type) {
  switch (type.kind) {
    case "string": return "String";
    case "int": return "Int";
    case "double": return "Double";
    case "bool": return "Bool";
    case "json": return "JSONValue";
    case "enum": case "struct": return type.name;
    case "array": return `[${swiftType(type.of)}]`;
    case "nullable": return `${swiftType(type.of)}?`;
    default: throw new Error(`unknown kind ${type.kind}`);
  }
}

function swiftFile() {
  const out = [header, "import Foundation\n"];
  for (const { name, values } of enums.values()) {
    const cases = values.map((value) => ({ value, ident: swiftIdent(camel(value)) }));
    out.push(`public enum ${name}: Codable, Hashable, Sendable {`);
    out.push(`    case ${cases.map((c) => c.ident).join(", ")}`);
    out.push("    case unknown(String)\n");
    out.push("    public init(rawValue: String) {");
    out.push("        switch rawValue {");
    for (const c of cases) out.push(`        case ${JSON.stringify(c.value)}: self = .${c.ident.replace(/`/g, "")}`);
    out.push("        default: self = .unknown(rawValue)");
    out.push("        }\n    }\n");
    out.push("    public var rawValue: String {");
    out.push("        switch self {");
    for (const c of cases) out.push(`        case .${c.ident.replace(/`/g, "")}: return ${JSON.stringify(c.value)}`);
    out.push("        case .unknown(let raw): return raw");
    out.push("        }\n    }\n");
    out.push("    public init(from decoder: Decoder) throws {");
    out.push("        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))\n    }\n");
    out.push("    public func encode(to encoder: Encoder) throws {");
    out.push("        var container = encoder.singleValueContainer()");
    out.push("        try container.encode(rawValue)\n    }");
    out.push("}\n");
  }
  for (const { name, fields } of structs.values()) {
    out.push(`public struct ${name}: Codable, Equatable, Sendable {`);
    for (const field of fields) {
      const type = swiftType(field.type);
      const optional = !field.required && !type.endsWith("?") ? "?" : "";
      out.push(`    public var ${swiftIdent(field.name)}: ${type}${optional}`);
    }
    out.push("");
    const params = fields.map((field) => {
      const type = swiftType(field.type);
      return field.required ? `${swiftIdent(field.name)}: ${type}` : `${swiftIdent(field.name)}: ${type}${type.endsWith("?") ? "" : "?"} = nil`;
    });
    out.push(`    public init(${params.join(", ")}) {`);
    for (const field of fields) out.push(`        self.${field.name} = ${swiftIdent(field.name)}`);
    out.push("    }");
    out.push("}\n");
  }
  return out.join("\n");
}

const output = swiftFile();
if (process.argv.includes("--check")) {
  let current = null;
  try {
    current = readFileSync(swiftPath, "utf8");
  } catch {
    // Missing counts as stale.
  }
  if (current !== output) {
    console.error(`stale generated file: ${relative(root, swiftPath)}`);
    console.error("run `node scripts/gen-racp-swift.mjs` and commit the result");
    process.exit(1);
  }
  console.log("RacpModels.swift matches contract/racp.schema.json");
} else {
  mkdirSync(dirname(swiftPath), { recursive: true });
  writeFileSync(swiftPath, output);
  console.log(`wrote ${relative(root, swiftPath)}`);
}

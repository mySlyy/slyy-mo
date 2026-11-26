#!/usr/bin/env node
/**
 * Check the iOS app's localizations, which nothing else verifies before a
 * device shows a raw key:
 *
 * - every `.strings` line parses;
 * - en and de have the same keys per table, with the same `%@` count;
 * - every dotted key literal in the Swift sources (`"chat.send"`) exists in
 *   `Localizable.strings`, and every key there is still used.
 *
 *   node scripts/check-strings.mjs
 */
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const app = join(root, "ios/Slyy");
const languages = ["en", "de"];
const problems = [];

function parse(path) {
  const entries = new Map();
  readFileSync(path, "utf8").split("\n").forEach((line, index) => {
    const text = line.trim();
    if (!text || text.startsWith("//")) return;
    const match = /^"((?:[^"\\]|\\.)+)"\s*=\s*"((?:[^"\\]|\\.)*)";$/.exec(text);
    if (!match) problems.push(`${relative(root, path)}:${index + 1}: cannot parse`);
    else if (entries.has(match[1])) problems.push(`${relative(root, path)}:${index + 1}: duplicate key ${match[1]}`);
    else entries.set(match[1], match[2]);
  });
  return entries;
}

const tables = new Map();
for (const language of languages) {
  const dir = join(app, `${language}.lproj`);
  for (const file of readdirSync(dir).filter((name) => name.endsWith(".strings"))) {
    if (!tables.has(file)) tables.set(file, new Map());
    tables.get(file).set(language, parse(join(dir, file)));
  }
}

const formats = (value) => (value.match(/%(?:\d+\$)?[@dfs]/g) ?? []).length;
for (const [file, byLanguage] of tables) {
  const [base, ...others] = languages;
  const reference = byLanguage.get(base) ?? new Map();
  for (const language of others) {
    const entries = byLanguage.get(language) ?? new Map();
    for (const key of reference.keys()) if (!entries.has(key)) problems.push(`${language}.lproj/${file}: missing ${key}`);
    for (const key of entries.keys()) if (!reference.has(key)) problems.push(`${base}.lproj/${file}: missing ${key}`);
    for (const [key, value] of reference) {
      if (entries.has(key) && formats(entries.get(key)) !== formats(value)) problems.push(`${file}: ${key} has different format arguments`);
    }
  }
}

function swiftFiles(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) =>
    entry.isDirectory() ? swiftFiles(join(dir, entry.name)) : entry.name.endsWith(".swift") ? [join(dir, entry.name)] : [],
  );
}

const localizable = tables.get("Localizable.strings")?.get("en") ?? new Map();
const used = new Set();
for (const file of swiftFiles(app)) {
  // SF Symbol names (`systemImage: "bubble.left"`) look like keys; skip them.
  for (const [, key] of readFileSync(file, "utf8").matchAll(/(?<!system(?:Image|Name): )"([a-z]+(?:\.[A-Za-z]+)+)"/g)) {
    used.add(key);
    if (!localizable.has(key)) problems.push(`${relative(root, file)}: key ${key} is not in Localizable.strings`);
  }
}
for (const key of localizable.keys()) if (!used.has(key)) problems.push(`Localizable.strings: ${key} is never used`);

if (problems.length) {
  for (const problem of problems) console.error(problem);
  process.exit(1);
}
console.log(`localizations consistent (${languages.join(", ")}; ${localizable.size} keys)`);

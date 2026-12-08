// Checks the Setup script before Inno Setup compiles it.
//
// Inno Setup takes everything between the quotes of a Source entry as ONE file name. A list of files
// separated by commas is therefore not "three files": the compiler looks for a single file whose name
// contains commas and stops with
//   Error on line N in almarwa.iss: Source file "...\a.dll,...\b.dll,...\c.dll" does not exist.
// That is how run 48120751994 and 48121465069 failed, after every other job was green.
//
// Usage: node installer/almarwa-iss.test.mjs
// Exit code 0 = the [Files] section is written the way Inno reads it; 1 = a problem (the message says which).

import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const script = readFileSync(join(here, 'almarwa.iss'), 'utf8');

/** The three files the program and the database programs cannot start without. */
const REQUIRED = ['msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll'];
/** Both folders that get a copy of the runtime beside them. */
const DESTINATIONS = ['{app}\\server', '{app}\\server\\backend\\node_modules\\@embedded-postgres\\windows-x64\\native\\bin'];

const fail = [];
const sourceLines = [];
let section = '';
for (const [i, raw] of script.split(/\r?\n/).entries()) {
  const line = raw.trim();
  const header = /^\[([A-Za-z]+)\]$/.exec(line);
  if (header) { section = header[1]; continue; }
  if (section !== 'Files' || !/^Source:/i.test(line)) continue;
  const quoted = /^Source:\s*"([^"]*)"/i.exec(line);
  const at = `line ${i + 1}`;
  if (!quoted) { fail.push(`${at}: Source has no quoted path`); continue; }
  const path = quoted[1];
  sourceLines.push({ at, path, line });

  // 1. one file per Source entry
  if (path.includes(',')) {
    fail.push(`${at}: Source holds a comma-separated list ("${path}"). Inno reads that as one file name and the build stops with "Source file ... does not exist". Write one Source line per file.`);
  }
  // 2. no empty path
  if (path.trim() === '') fail.push(`${at}: Source path is empty`);
}

// 3. each required runtime file is copied, on its own line, to both destinations, and is never optional
for (const dll of REQUIRED) {
  for (const dest of DESTINATIONS) {
    const hits = sourceLines.filter((s) => s.path.toLowerCase().endsWith(`\\${dll}`) && s.line.includes(`DestDir: "${dest}"`));
    if (hits.length === 0) { fail.push(`no Source line copies ${dll} to ${dest}`); continue; }
    if (hits.length > 1) fail.push(`${dll} is copied to ${dest} by ${hits.length} Source lines (${hits.map((h) => h.at).join(', ')}); keep one`);
    if (/skipifsourcedoesntexist/i.test(hits[0].line)) fail.push(`${hits[0].at}: ${dll} is required, so it must not carry skipifsourcedoesntexist`);
  }
}

// 4. the runtime folder the [Files] section reads from is still defined and still the build output
if (!/#define\s+VCRuntimeDir\s+"[^"]*runner\\Release"/.test(script)) {
  fail.push('{#VCRuntimeDir} no longer points at the Windows build output (app\\build\\windows\\x64\\runner\\Release)');
}

if (fail.length) {
  for (const f of fail) console.error(`FAIL ${f}`);
  process.exit(1);
}
console.log(`ok      ${sourceLines.length} Source lines, one file each`);
console.log(`ok      ${REQUIRED.join(', ')} copied to ${DESTINATIONS.length} folders, none optional`);

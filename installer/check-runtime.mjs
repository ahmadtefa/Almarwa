// Checks that the Windows package carries the Visual C++ runtime beside the program.
//
// A Windows PC that never had the VC++ redistributable stops the app at start-up with
// "The code execution cannot proceed because VCRUNTIME140_1.dll was not found". The app build puts the
// runtime in its output folder (app/windows/CMakeLists.txt), the Setup copies it beside the exe, beside the
// server and beside the database programs, and this check is the last gate before the Setup is packed.
//
// Usage: node installer/check-runtime.mjs [folder]
//        (default: app/build/windows/x64/runner/Release)
// Exit code 0 = every required file is there; 1 = a file is missing (the message says which).

import { existsSync, readdirSync, statSync } from 'node:fs';
import { join, resolve } from 'node:path';

/** The three files the program links against. A release build cannot start without them. */
const REQUIRED = ['msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll'];
/** Shipped when the toolset has them; a program that needs one of these finds it beside the exe too. */
const ALSO = ['concrt140.dll', 'msvcp140_1.dll', 'msvcp140_2.dll', 'msvcp140_atomic_wait.dll', 'msvcp140_codecvt_ids.dll'];
/** A debug runtime must never ship: it means the release build picked up the wrong toolset. */
const DEBUG = /^(msvcp|vcruntime|concrt|vcamp|vccorlib|vcomp)\d*(_[a-z0-9]+)*d\.dll$/i;

const dir = resolve(process.argv[2] ?? 'app/build/windows/x64/runner/Release');
if (!existsSync(dir) || !statSync(dir).isDirectory()) {
  console.error(`مجلد بناء الويندوز مش موجود: ${dir}\nابنِ البرنامج الأول: cd app && flutter build windows --release`);
  process.exit(1);
}

const files = new Map(readdirSync(dir).map((f) => [f.toLowerCase(), f]));
const missing = REQUIRED.filter((f) => !files.has(f));
const present = REQUIRED.filter((f) => files.has(f));
const extra = ALSO.filter((f) => files.has(f));
const debug = [...files.keys()].filter((f) => DEBUG.test(f));

for (const f of present) console.log(`ok      ${f}`);
for (const f of extra) console.log(`ok      ${f} (extra)`);
for (const f of ALSO.filter((f) => !files.has(f))) console.log(`missing ${f} (optional)`);
for (const f of debug) console.log(`DEBUG   ${f} — a release build must not need this`);

if (debug.length) {
  console.error(`\nمجلد البناء فيه ملفات تشغيل Debug (${debug.join(', ')}). ده معناه إن البناء مش Release نضيف. متحزمش الـSetup كده.`);
  process.exit(1);
}
if (missing.length) {
  console.error(`\nمجلد البناء ناقصه ملفات تشغيل Visual C++: ${missing.join(', ')}`);
  console.error('من غير الملفات دي البرنامج مش بيفتح على جهاز ويندوز نضيف. راجع app/windows/CMakeLists.txt وابنِ تاني.');
  process.exit(1);
}
console.log(`\nتمام: ${REQUIRED.length} ملفات تشغيل أساسية موجودة جنب البرنامج في ${dir}`);

#!/usr/bin/env node
// Vendor-only licence tool (do NOT ship to customers). Keep private.pem secret.
//   node license-tool.js keygen                      -> private.pem (keep!) + public.pem (put in backend/license-public-key.txt)
//   node license-tool.js sign <machineId> <days|YYYY-MM-DD> <seats>
const crypto = require('node:crypto');
const fs = require('node:fs');
const [cmd, ...a] = process.argv.slice(2);
if (cmd === 'keygen') {
  if (fs.existsSync('private.pem')) { console.error('private.pem already exists, not overwriting.'); process.exit(1); }
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
  fs.writeFileSync('private.pem', privateKey.export({ type: 'pkcs8', format: 'pem' }), { mode: 0o600 });
  fs.writeFileSync('public.pem', publicKey.export({ type: 'spki', format: 'pem' }));
  console.log('Wrote private.pem (secret) and public.pem (safe to publish).');
} else if (cmd === 'sign') {
  const [machine, dur, seatsS] = a;
  const seats = Number(seatsS ?? 2);
  if (!machine || !dur || !Number.isInteger(seats) || seats < 1) { console.error('usage: sign <machineId> <days|YYYY-MM-DD> <seats>'); process.exit(1); }
  const exp = /^\d+$/.test(dur) ? new Date(Date.now() + Number(dur) * 86400000).toISOString() : new Date(dur + 'T23:59:59Z').toISOString();
  const p = Buffer.from(JSON.stringify({ m: machine, exp, seats })).toString('base64url');
  const key = crypto.createPrivateKey(fs.readFileSync(process.env.PRIVATE_KEY ?? 'private.pem'));
  console.log(`${p}.${crypto.sign(null, Buffer.from(p), key).toString('base64url')}`);
  console.error(`machine ${machine}, expires ${exp}, seats ${seats}`);
} else { console.error('commands: keygen | sign'); process.exit(1); }

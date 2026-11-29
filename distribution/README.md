Put the vendor PUBLIC key here as `public-key.pem` (Ed25519, SPKI PEM, begins with `-----BEGIN PUBLIC KEY-----`).
The Setup build installs it next to the backend. Never put a private key in this repo.

Current vendor public key fingerprint: F932-38B0-CDC0-A81D-345F-160C-F8DC-DBB7 (the same key as KAYAN's `public-key-next.pem`; the matching private key stays with the vendor). The generator panel shows the same fingerprint for the private key it holds. If they differ, Lite refuses every key.

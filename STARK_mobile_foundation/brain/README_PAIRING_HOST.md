# STARK pairing host wrapper

The stock Freefall `serve` command is unchanged. STARK's mobile, enrollment, and owner-admin routes are mounted only by the explicit wrapper in `stark_pairing_host.py`.

## Host prerequisites

- Use the pinned Freefall submodule revision from this repository.
- Run on a supported macOS or Windows host. macOS uses the login Keychain; Windows uses per-user Credential Manager. Other platforms fail closed.
- Install the pinned Python dependencies used by the host: `cryptography==51.0.1`; on macOS also `pyobjc-framework-Security==13.1`. The pinned Freefall environment supplies its WebSocket and platform dependencies.
- The host owner context must provide `FREEFALL_OWNER_TOKEN`. Freefall's `take_owner_token()` reads it once and removes it from the environment. Never print or log this value.
- Keep the pairing database in a dedicated user-owned private directory. The wrapper enforces a private directory on POSIX and the authority restricts the database file.

## Loopback-only development

From the repository root, with the pinned Freefall package available:

```sh
export PYTHONPATH="$PWD/vendor/freefall/src:$PWD/STARK_mobile_foundation/brain"
python -m stark_pairing_host_cli --database "$HOME/.stark/pairing.sqlite3"
```

The default bind is `127.0.0.1:8765`. The iPad can use loopback only when the host service actually runs on that same device; a different computer's loopback is not reachable from the iPad.

## Remote WSS deployment

Remote binding is disabled unless `--allow-remote` is supplied. A remote bind also requires a valid certificate/key pair and exact Origin allowlist. The STARK iPad client sends `Origin: https://stark.local`.

Do not enable remote binding until the host certificate chain and hostname, firewall, Origin allowlist, owner-token provisioning, audit retention, and deployment threat model have been reviewed. A syntactically valid command is not evidence that a deployment is safe.

## Routes

- `/v1/session`: pinned Freefall desktop owner route.
- `/v1/mobile-pairing`: ticket-bound pairing request and one-time credential redemption.
- `/v1/mobile-admin`: owner-authenticated approval/rejection, revocation, and key management.
- `/v1/mobile-session`: per-device HMAC authentication and text-only dry-run mobile session.

The mobile routes are not enabled by the stock Freefall server. No computer-control executor is mounted by this wrapper.

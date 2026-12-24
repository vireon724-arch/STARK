# STARK Cloud Gateway — deployment runbook

This runbook prepares a self-hosted Docker deployment. **It does not deploy anything by itself.** A trusted adult must own/review the hosting and API accounts, approve costs and data handling, and perform the account-side setup. Never paste credentials into chat or commit them.

## Before deployment

1. A parent/legal guardian reviews OpenAI account eligibility, terms, privacy/data flow, and billing/spend limits. The developer is under 18; do not create or activate paid API billing without adult supervision and permission.
2. Create a Google Cloud project with an iOS OAuth client for bundle ID `com.vireonlabs.stark`. Native iOS Google Sign-In is **not yet wired** in the app, so the gateway can be deployed and health-checked but authenticated app chat cannot yet be enabled.
3. Provision a Linux Docker host with a stable HTTPS domain, firewall, TLS reverse proxy, backups, monitoring, and a secret-management process.
4. Use a strong randomly generated alphanumeric Redis password (avoid URL-reserved punctuation for this Compose template).
5. Create a server-side OpenAI API key only in the host's protected environment/secret manager. Never add it to the iPad app, GitHub, or this repository.

## Configure

- Copy `.env.example` to `.env` on the deployment host only.
- Set `STARK_ENV=production`.
- Set `GOOGLE_OAUTH_CLIENT_ID` to the iOS OAuth client ID.
- Set `OPENAI_API_KEY` in the host's secret manager or protected `.env` file.
- Set `OPENAI_MODEL=gpt-6.3-astra` (or a model approved by the account owner).
- Set `STARK_ALLOWED_ORIGINS` to the exact approved HTTPS origin(s), comma-separated. Do not use `*`.
- Set `STARK_RATE_LIMIT_PER_MINUTE` to a conservative limit and set an output-token cap.
- Set `REDIS_PASSWORD` in the host's protected Compose environment. Compose injects an internal Redis URL; Redis is not published to the host network.
- Protect `.env` with owner-only file permissions and ensure it is excluded from backups/source control where appropriate.

## Start and verify

Run from this directory on the deployment host:

```sh
docker compose -f compose.yaml config
docker compose -f compose.yaml up -d --build
docker compose -f compose.yaml ps
curl --fail http://127.0.0.1:8080/health
```

Expected health response: `{"status":"ok","service":"stark-cloud-gateway"}`.

Place a TLS reverse proxy in front of the loopback-only port. Do not expose port 8080 or Redis directly to the public internet. Verify HTTPS, certificate renewal, firewall rules, Redis persistence, rate limiting, container restart behavior, log redaction, backup access, and spend alerts before any real user traffic.

## Current integration gate

The gateway accepts Google ID tokens and proxies text to the OpenAI Responses API, but **the native iOS Google sign-in flow and Cloud Brain client are not integrated yet**. This deployment is not usable by the STARK iPad app until that client work, a reviewed privacy notice, and end-to-end tests are complete. Local Brain remains the default/offline experience.

## Voice

STARK voice input and spoken replies run locally through Apple Speech and AVSpeechSynthesizer. They do not need this cloud gateway and do not upload microphone audio. The new voice flow is user-started while the app is foregrounded; it is not an always-listening wake-word service. Voice-issued device/app actions still require the same on-screen approval as typed commands.

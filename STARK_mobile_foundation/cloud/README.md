# STARK Cloud Gateway (foundation)

This service is an optional cloud inference gateway. STARK's on-device Local Brain remains the default and continues to work offline. The iPad app must never contain an OpenAI API key.

## What is implemented

- OpenAI **Responses API** proxy; no legacy Assistants API.
- Google ID-token verification on the server (the iOS sign-in client ID is an audience, not a secret).
- Per-user request throttling backed by Redis in production.
- Strict request size, message-count, role, and output-token limits.
- Exact-origin CORS allowlist.
- `store=False` for Responses requests; this gateway does not create server-side chat history.
- No prompt or response body logging.
- No model-provided tools are passed to OpenAI from this gateway.

## Not deployed / not enabled

This is source code only. It is not a live endpoint and cloud mode must remain disabled in the iPad app until a trusted adult has reviewed the account, billing, privacy notice, hosting, and operating limits. Under-18 users need parent/legal-guardian permission to use OpenAI services. See OpenAI's Terms of Use.

## Local development

1. Use Python 3.11+.
2. Copy `.env.example` to `.env` and set:
   - `GOOGLE_OAUTH_CLIENT_ID` to the iOS OAuth client ID (not a client secret).
   - `OPENAI_API_KEY` in the backend environment only.
   - `STARK_ALLOWED_ORIGINS` to exact HTTPS origins.
   - `REDIS_URL` for rate limiting.
3. Install `requirements.txt`.
4. Run `uvicorn app:app --host 127.0.0.1 --port 8080`.

Production refuses to start without Redis. Do not expose the development server directly to the public internet. Put it behind HTTPS, configure a platform secret store, Redis with TLS/authentication, monitoring, spend limits, and an explicit privacy policy before deployment.

## API

`POST /v1/chat`

Header: `Authorization: Bearer <Google ID token>`

Body:
```json
{
  "messages": [
    {"role": "user", "content": "Hello"}
  ]
}
```

Only `user` and `assistant` messages are accepted. The final message must be from the user. Server-side instructions are fixed in code. Model, tool list, output limits, and storage behavior cannot be overridden by the client.

## Remaining setup

- Google Cloud project and iOS OAuth client ID.
- Adult-supervised OpenAI API account, billing/spend limit, and API key creation.
- Hosting provider, HTTPS domain, Redis instance, and secret store.
- Privacy notice and retention/data-flow review.
- Native iOS sign-in and cloud-mode UI integration.
- End-to-end tests using test credentials, then device testing.

Never commit `.env`, API keys, OAuth client secrets, signing files, or production tokens.

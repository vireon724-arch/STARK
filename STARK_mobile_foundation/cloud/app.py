from __future__ import annotations

import asyncio
import hashlib
import os
import time
from collections import defaultdict, deque
from contextlib import asynccontextmanager
from typing import Literal

from fastapi import Depends, FastAPI, Header, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from google.auth.transport.requests import Request as GoogleRequest
from google.oauth2 import id_token
from openai import AsyncOpenAI, OpenAIError
from pydantic import BaseModel, ConfigDict, Field, field_validator
from redis.asyncio import Redis


ENV = os.getenv("STARK_ENV", "development").strip().lower()
GOOGLE_CLIENT_ID = os.getenv("GOOGLE_OAUTH_CLIENT_ID", "").strip()
OPENAI_MODEL = os.getenv("OPENAI_MODEL", "gpt-6.3-astra").strip()
OPENAI_API_KEY = os.getenv("OPENAI_API_KEY", "").strip()
REDIS_URL = os.getenv("REDIS_URL", "").strip()
RATE_LIMIT = int(os.getenv("STARK_RATE_LIMIT_PER_MINUTE", "10"))
MAX_OUTPUT_TOKENS = min(max(int(os.getenv("STARK_MAX_OUTPUT_TOKENS", "700")), 64), 1200)
ALLOWED_ORIGINS = [
    item.strip().rstrip("/")
    for item in os.getenv("STARK_ALLOWED_ORIGINS", "").split(",")
    if item.strip()
]
SERVER_INSTRUCTIONS = (
    "You are STARK, an assistant. Be accurate, concise, and transparent about "
    "uncertainty. Do not claim to perform actions on the user's device. "
    "No external tools are available in this cloud gateway."
)


class ChatMessage(BaseModel):
    model_config = ConfigDict(extra="forbid")
    role: Literal["user", "assistant"]
    content: str = Field(min_length=1, max_length=6000)

    @field_validator("content")
    @classmethod
    def content_not_blank(cls, value: str) -> str:
        if not value.strip():
            raise ValueError("message content cannot be blank")
        return value


class ChatRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    messages: list[ChatMessage] = Field(min_length=1, max_length=12)

    @field_validator("messages")
    @classmethod
    def valid_turn_order(cls, messages: list[ChatMessage]) -> list[ChatMessage]:
        if messages[-1].role != "user":
            raise ValueError("the last message must be from the user")
        total_bytes = sum(len(message.content.encode("utf-8")) for message in messages)
        if total_bytes > 24_000:
            raise ValueError("combined message content exceeds 24 KB")
        return messages


class ChatResponse(BaseModel):
    text: str
    model: str


class SlidingWindowLimiter:
    """Development-only limiter. Production must use Redis."""

    def __init__(self) -> None:
        self._events: dict[str, deque[float]] = defaultdict(deque)

    def allow(self, key: str, limit: int, now: float | None = None) -> bool:
        current = now if now is not None else time.monotonic()
        events = self._events[key]
        while events and current - events[0] >= 60:
            events.popleft()
        if len(events) >= limit:
            return False
        events.append(current)
        return True


limiter = SlidingWindowLimiter()
redis_client: Redis | None = None
openai_client: AsyncOpenAI | None = None


@asynccontextmanager
async def lifespan(_: FastAPI):
    global redis_client, openai_client

    if not GOOGLE_CLIENT_ID:
        raise RuntimeError("GOOGLE_OAUTH_CLIENT_ID must be configured")
    if not OPENAI_API_KEY:
        raise RuntimeError("OPENAI_API_KEY must be configured on the server")
    if RATE_LIMIT < 1:
        raise RuntimeError("STARK_RATE_LIMIT_PER_MINUTE must be positive")
    if ENV == "production" and not REDIS_URL:
        raise RuntimeError("REDIS_URL is mandatory in production")

    if REDIS_URL:
        redis_client = Redis.from_url(REDIS_URL, encoding="utf-8", decode_responses=True)
        await redis_client.ping()

    openai_client = AsyncOpenAI(api_key=OPENAI_API_KEY, timeout=35.0, max_retries=1)
    try:
        yield
    finally:
        if openai_client:
            await openai_client.close()
            openai_client = None
        if redis_client:
            await redis_client.aclose()
            redis_client = None


app = FastAPI(
    title="STARK Cloud Gateway",
    version="0.1.0",
    lifespan=lifespan,
    docs_url=None if ENV == "production" else "/docs",
    redoc_url=None,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=ALLOWED_ORIGINS,
    allow_credentials=False,
    allow_methods=["POST", "GET"],
    allow_headers=["Authorization", "Content-Type"],
)


async def authenticated_user(authorization: str | None = Header(default=None)) -> dict:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Bearer ID token required")
    token = authorization[7:].strip()
    if not token or len(token) > 8192:
        raise HTTPException(status_code=401, detail="Invalid bearer token")
    try:
        claims = await asyncio.to_thread(
            id_token.verify_oauth2_token,
            token,
            GoogleRequest(),
            GOOGLE_CLIENT_ID,
        )
    except Exception:
        raise HTTPException(status_code=401, detail="Google identity could not be verified")
    if claims.get("iss") not in ("accounts.google.com", "https://accounts.google.com"):
        raise HTTPException(status_code=401, detail="Invalid token issuer")
    if claims.get("email_verified") is not True or not claims.get("sub"):
        raise HTTPException(status_code=403, detail="Verified Google account required")
    return {"sub": str(claims["sub"])}


async def enforce_rate_limit(user_sub: str) -> None:
    key = "stark:cloud:rate:" + hashlib.sha256(user_sub.encode("utf-8")).hexdigest()
    if redis_client is not None:
        try:
            count = await redis_client.incr(key)
            if count == 1:
                await redis_client.expire(key, 60)
            if count > RATE_LIMIT:
                raise HTTPException(status_code=429, detail="Cloud request limit reached")
        except HTTPException:
            raise
        except Exception:
            raise HTTPException(status_code=503, detail="Rate limiter unavailable")
    elif ENV == "production":
        raise HTTPException(status_code=503, detail="Production rate limiter unavailable")
    elif not limiter.allow(key, RATE_LIMIT):
        raise HTTPException(status_code=429, detail="Cloud request limit reached")


@app.get("/health")
async def health() -> dict[str, str]:
    return {"status": "ok", "service": "stark-cloud-gateway"}


@app.post("/v1/chat", response_model=ChatResponse)
async def chat(
    payload: ChatRequest,
    request: Request,
    user: dict = Depends(authenticated_user),
) -> ChatResponse:
    if request.headers.get("content-length"):
        try:
            if int(request.headers["content-length"]) > 48_000:
                raise HTTPException(status_code=413, detail="Request too large")
        except ValueError:
            raise HTTPException(status_code=400, detail="Invalid content length")

    await enforce_rate_limit(user["sub"])
    if openai_client is None:
        raise HTTPException(status_code=503, detail="Cloud provider is not configured")

    try:
        response = await openai_client.responses.create(
            model=OPENAI_MODEL,
            instructions=SERVER_INSTRUCTIONS,
            input=[
                {"role": message.role, "content": message.content}
                for message in payload.messages
            ],
            max_output_tokens=MAX_OUTPUT_TOKENS,
            store=False,
        )
    except OpenAIError:
        # Do not return provider diagnostics or credentials to the mobile client.
        raise HTTPException(status_code=502, detail="Cloud provider request failed")

    output = (response.output_text or "").strip()
    if not output:
        raise HTTPException(status_code=502, detail="Cloud provider returned no text")
    return ChatResponse(text=output[:12_000], model=OPENAI_MODEL)

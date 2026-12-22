"""Owner-authenticated pairing administration WebSocket route.

The embedding host must expose this route only through an authenticated,
confidential transport and must apply connection/rate limits before dispatch.
No route is enabled unless an OwnerPairingAdmin instance is explicitly passed
to the router.
"""
from __future__ import annotations

import asyncio
import json
import re
from typing import Any

from owner_pairing_admin import OwnerPairingAdmin
from mobile_gateway import _confidential_transport

_ROUTE = "/v1/mobile-admin"
_MAX_MESSAGE_BYTES = 16 * 1024
_ID = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
_REQUEST_ID = re.compile(r"^[0-9a-f]{64}$")


class MobileAdminGateway:
    def __init__(self, admin: OwnerPairingAdmin):
        if admin is None:
            raise ValueError("owner-authenticated pairing administration is required")
        self._admin = admin

    @staticmethod
    def _decode(raw: Any) -> dict[str, Any]:
        if not isinstance(raw, str) or len(raw.encode("utf-8")) > _MAX_MESSAGE_BYTES:
            raise ValueError("invalid admin message")
        value = json.loads(raw)
        if (
            not isinstance(value, dict)
            or set(value) != {"type", "data"}
            or not isinstance(value.get("type"), str)
            or not isinstance(value.get("data"), dict)
        ):
            raise ValueError("invalid admin envelope")
        return value

    @staticmethod
    async def _send(websocket: Any, kind: str, data: dict[str, Any]) -> None:
        await websocket.send(json.dumps(
            {"type": kind, "data": data}, separators=(",", ":")
        ))

    @staticmethod
    def _request_scope(data: dict[str, Any]) -> tuple[str, str]:
        action = data.get("action")
        if action == "ticket.create":
            if set(data) != {"action"}:
                raise ValueError("invalid ticket request")
            return action, "new"
        if action == "pairing.list":
            if set(data) != {"action"}:
                raise ValueError("invalid list request")
            return action, "pending"
        if action == "pairing.approve":
            if set(data) != {"action", "request_id", "device_id"}:
                raise ValueError("invalid approval request")
            request_id, device_id = data.get("request_id"), data.get("device_id")
            if not isinstance(request_id, str) or not _REQUEST_ID.fullmatch(request_id):
                raise ValueError("invalid pairing request")
            if not isinstance(device_id, str) or not _ID.fullmatch(device_id):
                raise ValueError("invalid device identifier")
            return action, request_id + ":" + device_id
        if action == "pairing.reject":
            if set(data) != {"action", "request_id"}:
                raise ValueError("invalid rejection request")
            request_id = data.get("request_id")
            if not isinstance(request_id, str) or not _REQUEST_ID.fullmatch(request_id):
                raise ValueError("invalid pairing request")
            return action, request_id
        if action == "device.list":
            if set(data) != {"action"}:
                raise ValueError("invalid device-list request")
            return action, "active"
        if action == "device.revoke":
            if set(data) != {"action", "device_id"}:
                raise ValueError("invalid revocation request")
            device_id = data.get("device_id")
            if not isinstance(device_id, str) or not _ID.fullmatch(device_id):
                raise ValueError("invalid device identifier")
            return action, device_id
        if action == "key.rotate":
            if set(data) != {"action"}:
                raise ValueError("invalid key rotation request")
            return action, "active"
        if action == "key.retire":
            if set(data) != {"action", "key_id"}:
                raise ValueError("invalid key retirement request")
            key_id = data.get("key_id")
            if not isinstance(key_id, str) or not re.fullmatch(r"[A-Za-z0-9._-]{1,64}", key_id):
                raise ValueError("invalid pairing key identifier")
            return action, key_id
        raise ValueError("unsupported owner operation")

    async def __call__(self, websocket: Any) -> None:
        if getattr(getattr(websocket, "request", None), "path", None) != _ROUTE:
            await websocket.close(1008, "admin route only")
            return
        if not _confidential_transport(websocket):
            await websocket.close(1008, "secure transport required")
            return
        try:
            async with asyncio.timeout(10):
                start = self._decode(await websocket.recv())
                if start["type"] != "admin.start":
                    raise ValueError("owner authorization required")
                action, resource_id = self._request_scope(start["data"])
                nonce = self._admin.issue_challenge(action, resource_id)
                await self._send(websocket, "admin.challenge", {
                    "action": action,
                    "resource_id": resource_id,
                    "nonce": nonce,
                })

                proof_event = self._decode(await websocket.recv())
                proof_data = proof_event["data"]
                proof = proof_data.get("proof") if proof_event["type"] == "admin.proof" else None
                if (
                    set(proof_data) != {"nonce", "action", "resource_id", "proof"}
                    or proof_data.get("nonce") != nonce
                    or proof_data.get("action") != action
                    or proof_data.get("resource_id") != resource_id
                ):
                    proof = "invalid"

                result: dict[str, Any]
                if action == "ticket.create":
                    ticket = self._admin.create_ticket(nonce, proof)
                    result = {"ticket": ticket}
                elif action == "pairing.list":
                    result = {"pending": self._admin.list_pending(nonce, proof)}
                elif action == "pairing.approve":
                    self._admin.approve(
                        nonce, proof, start["data"]["request_id"], start["data"]["device_id"]
                    )
                    result = {"approved": True}
                elif action == "pairing.reject":
                    self._admin.reject(nonce, proof, start["data"]["request_id"])
                    result = {"rejected": True}
                elif action == "device.list":
                    result = {"devices": self._admin.list_devices(nonce, proof)}
                elif action == "device.revoke":
                    await self._admin.revoke(nonce, proof, start["data"]["device_id"])
                    result = {"revoked": True}
                elif action == "key.rotate":
                    previous_key_id, active_key_id = self._admin.rotate_key(nonce, proof)
                    result = {
                        "previous_key_id": previous_key_id,
                        "active_key_id": active_key_id,
                    }
                else:
                    self._admin.retire_key(nonce, proof, start["data"]["key_id"])
                    result = {"retired_key_id": start["data"]["key_id"]}

                await self._send(websocket, "admin.result", {
                    "ok": True, "action": action, "result": result
                })
        except asyncio.CancelledError:
            raise
        except Exception:
            # Never disclose whether a request, device, or owner token exists.
            try:
                await websocket.close(1008, "owner administration rejected")
            except Exception:
                pass

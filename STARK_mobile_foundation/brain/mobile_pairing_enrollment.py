"""Ticket-based mobile pairing request and one-time credential redemption."""
from __future__ import annotations

import asyncio
import json
import re
from typing import Any

from mobile_gateway import _confidential_transport
from persistent_mobile_pairing import PersistentMobilePairingAuthority, PersistentPairingError

_ROUTE = "/v1/mobile-pairing"
_MAX_MESSAGE_BYTES = 16 * 1024
_DEVICE_ID = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
_DEVICE_NAME = re.compile(r"^[^\x00-\x1f\x7f]{1,64}$")


class MobilePairingEnrollmentGateway:
    """Bearer-ticket enrollment route; ticket is bound to one device identifier."""

    def __init__(self, authority: PersistentMobilePairingAuthority):
        if authority is None:
            raise ValueError("persistent pairing authority is required")
        self._authority = authority

    @staticmethod
    def _decode(raw: Any) -> dict[str, Any]:
        if not isinstance(raw, str) or len(raw.encode("utf-8")) > _MAX_MESSAGE_BYTES:
            raise ValueError("invalid pairing message")
        value = json.loads(raw)
        if (
            not isinstance(value, dict)
            or set(value) != {"type", "data"}
            or not isinstance(value.get("type"), str)
            or not isinstance(value.get("data"), dict)
        ):
            raise ValueError("invalid pairing envelope")
        return value

    @staticmethod
    async def _send(websocket: Any, kind: str, data: dict[str, Any]) -> None:
        await websocket.send(json.dumps(
            {"type": kind, "data": data}, separators=(",", ":")
        ))

    async def __call__(self, websocket: Any) -> None:
        if getattr(getattr(websocket, "request", None), "path", None) != _ROUTE:
            await websocket.close(1008, "pairing route only")
            return
        if not _confidential_transport(websocket):
            await websocket.close(1008, "secure transport required")
            return
        try:
            async with asyncio.timeout(10):
                event = self._decode(await websocket.recv())
                data = event["data"]
                if event["type"] == "pairing.request":
                    if set(data) != {"ticket", "device_id", "device_name"}:
                        raise ValueError("invalid pairing request")
                    device_id, device_name = data["device_id"], data["device_name"]
                    if not isinstance(device_id, str) or not _DEVICE_ID.fullmatch(device_id):
                        raise ValueError("invalid device identifier")
                    if (
                        not isinstance(device_name, str)
                        or not _DEVICE_NAME.fullmatch(device_name.strip())
                        or len(device_name.strip().encode("utf-8")) > 64
                    ):
                        raise ValueError("invalid device name")
                    self._authority.request_pairing(data["ticket"], device_name.strip(), device_id)
                    await self._send(websocket, "pairing.pending", {
                        "device_id": device_id, "status": "pending"
                    })
                    return

                if event["type"] == "pairing.redeem":
                    if set(data) != {"ticket", "device_id"}:
                        raise ValueError("invalid redemption request")
                    device_id = data["device_id"]
                    if not isinstance(device_id, str) or not _DEVICE_ID.fullmatch(device_id):
                        raise ValueError("invalid device identifier")
                    try:
                        approved_device_id, credential = self._authority.take_approved_credential(
                            data["ticket"], expected_device_id=device_id
                        )
                    except PersistentPairingError:
                        await self._send(websocket, "pairing.unavailable", {
                            "device_id": device_id,
                            "message": "Pairing is not approved or the ticket is unavailable.",
                        })
                        return
                    await self._send(websocket, "pairing.credential", {
                        "device_id": approved_device_id,
                        "credential": credential.hex(),
                    })
                    return

                raise ValueError("unsupported pairing operation")
        except asyncio.CancelledError:
            raise
        except Exception:
            try:
                await websocket.close(1008, "pairing request rejected")
            except Exception:
                pass

#!/usr/bin/env python3
"""Tiny localhost-only RFC 6455 server for STARK transport smoke tests."""
import base64
import hashlib
import json
import socket
import struct
import sys

HOST = "127.0.0.1"
PORT = 8765
GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


def read_exact(conn, count):
    chunks = []
    remaining = count
    while remaining:
        chunk = conn.recv(remaining)
        if not chunk:
            raise RuntimeError("client disconnected during WebSocket frame")
        chunks.append(chunk)
        remaining -= len(chunk)
    return b"".join(chunks)


def read_frame(conn):
    first, second = read_exact(conn, 2)
    opcode = first & 0x0F
    masked = bool(second & 0x80)
    length = second & 0x7F
    if length == 126:
        length = struct.unpack("!H", read_exact(conn, 2))[0]
    elif length == 127:
        length = struct.unpack("!Q", read_exact(conn, 8))[0]
    if length > 16384:
        raise RuntimeError("test client frame exceeded 16 KB")
    mask = read_exact(conn, 4) if masked else b""
    payload = read_exact(conn, length)
    if masked:
        payload = bytes(value ^ mask[i % 4] for i, value in enumerate(payload))
    return opcode, payload


def send_text(conn, value):
    payload = json.dumps(value, separators=(",", ":")).encode()
    if len(payload) < 126:
        header = bytes((0x81, len(payload)))
    else:
        header = bytes((0x81, 126)) + struct.pack("!H", len(payload))
    conn.sendall(header + payload)


def main():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        listener.bind((HOST, PORT))
        listener.listen(1)
        listener.settimeout(20)
        conn, _ = listener.accept()
        with conn:
            conn.settimeout(10)
            request = b""
            while b"\r\n\r\n" not in request:
                request += conn.recv(4096)
                if len(request) > 16384:
                    raise RuntimeError("oversized WebSocket upgrade request")
            headers = {}
            for line in request.decode("latin1").split("\r\n")[1:]:
                if ":" in line:
                    key, value = line.split(":", 1)
                    headers[key.strip().lower()] = value.strip()
            key = headers.get("sec-websocket-key")
            if not key:
                raise RuntimeError("missing Sec-WebSocket-Key")
            accept = base64.b64encode(hashlib.sha1((key + GUID).encode()).digest()).decode()
            conn.sendall((
                "HTTP/1.1 101 Switching Protocols\r\n"
                "Upgrade: websocket\r\n"
                "Connection: Upgrade\r\n"
                f"Sec-WebSocket-Accept: {accept}\r\n\r\n"
            ).encode())

            opcode, payload = read_frame(conn)
            if opcode != 1:
                raise RuntimeError("expected text session.create frame")
            first = json.loads(payload)
            if first.get("type") != "session.create" or first.get("data", {}).get("mode") != "dry-run":
                raise RuntimeError("unexpected session.create payload")
            send_text(conn, {
                "type": "session.created",
                "id": "smoke-event-1",
                "ts": 1,
                "session": "stark-smoke-session",
                "data": {"session": "stark-smoke-session", "brain": "STARK-CI-Mock"}
            })

            opcode, payload = read_frame(conn)
            if opcode != 1:
                raise RuntimeError("expected text input.text.append frame")
            second = json.loads(payload)
            if second.get("type") != "input.text.append" or second.get("data", {}).get("text") != "STARK smoke test":
                raise RuntimeError("unexpected input.text.append payload")
            send_text(conn, {
                "type": "say",
                "id": "smoke-event-2",
                "ts": 2,
                "session": "stark-smoke-session",
                "data": {"text": "mock reply received"}
            })
            print("STARK WebSocket smoke server: handshake and text exchange verified.")


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"STARK WebSocket smoke server failed: {error}", file=sys.stderr)
        sys.exit(1)

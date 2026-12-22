"""Command-line entry point for the opt-in STARK pairing host wrapper."""
from __future__ import annotations

import argparse
import asyncio
from pathlib import Path

from stark_pairing_host import make_server_ssl_context, serve_with_pairing


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Run the pinned Freefall Brain with STARK's secure mobile pairing routes."
    )
    parser.add_argument("--config", help="Freefall configuration file.")
    parser.add_argument(
        "--database",
        default=str(Path.home() / ".stark" / "pairing.sqlite3"),
        help="Private persistent pairing database path.",
    )
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument(
        "--allow-remote",
        action="store_true",
        help="Explicitly allow a non-loopback listener; TLS and exact --origin values are mandatory.",
    )
    parser.add_argument("--tls-cert", help="TLS certificate chain PEM for remote/WSS hosting.")
    parser.add_argument("--tls-key", help="TLS private key PEM for remote/WSS hosting.")
    parser.add_argument(
        "--origin",
        action="append",
        dest="origins",
        help="Exact allowed Origin. Repeat for each trusted client origin; remote hosting must include https://stark.local.",
    )
    args = parser.parse_args()

    if bool(args.tls_cert) != bool(args.tls_key):
        parser.error("--tls-cert and --tls-key must be supplied together")
    if args.allow_remote and not args.origins:
        parser.error("--allow-remote requires at least one exact --origin value")

    from freefall.config import load_config

    tls_context = (
        make_server_ssl_context(args.tls_cert, args.tls_key)
        if args.tls_cert and args.tls_key else None
    )
    config = load_config(args.config)
    asyncio.run(
        serve_with_pairing(
            config,
            database_path=args.database,
            host=args.host,
            port=args.port,
            ssl_context=tls_context,
            origins=args.origins,
            allow_remote=args.allow_remote,
        )
    )


if __name__ == "__main__":
    main()

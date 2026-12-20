# Persistent pairing registry status

The SQLite implementation uses explicit autocommit mode and explicit `BEGIN IMMEDIATE` transactions for atomic state transitions. CI validates persistence, challenge replay prevention, revocation, and fail-closed credential decryption. The external AEAD provider remains a required host integration; the test cipher is not production cryptography.

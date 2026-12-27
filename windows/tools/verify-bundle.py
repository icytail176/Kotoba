"""Match a Tauri Windows installer payload against its original build, without writing it."""
from hashlib import sha256
from pathlib import Path
import sys

MARKER = b'__TAURI_BUNDLE_TYPE_VAR_'
# Raw Windows binary from W2, Actions run 51934205508.
W2_HASH = 'c41743b82e261ab06250361d880441b43a5ad72a22538d6eb1f6e8f74425006b'


def verify(payload, kind, original):
    # tauri-utils::platform::bundle_type changes these three bytes at packaging.
    marker = MARKER + {'nsis': b'NSS', 'msi': b'MSI'}[kind]
    if payload.count(marker) != 1:
        raise ValueError('Unexpected Tauri installer identifier')
    raw = payload.replace(marker, MARKER + b'UNK')
    if original == 'W2':
        if sha256(raw).hexdigest() != W2_HASH:
            raise ValueError('Expected the published W2 executable')
    elif raw != Path(original).read_bytes():
        raise ValueError('Installed executable differs from the candidate build')
    print(kind, 'payload verified, installed SHA-256', sha256(payload).hexdigest())


if __name__ == '__main__':
    source, kind, expected = sys.argv[1:]
    verify(sys.stdin.buffer.read() if source == '-' else Path(source).read_bytes(), kind, expected)

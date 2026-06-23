# post-quantum-nginx

Minimal Debian 13 container running NGINX with post-quantum key exchange enabled
by default. No oqs-provider or liboqs needed — OpenSSL 3.5 has native PQC support.

## Why Debian 13

Debian 13 (Trixie) ships OpenSSL 3.5, which includes NIST-standardized PQC
algorithms in the default provider:

- `X25519MLKEM768` — hybrid ECDH + ML-KEM-768 (preferred)
- `SecP256r1MLKEM768` — hybrid ECDH (P-256) + ML-KEM-768
- `MLKEM768` — pure ML-KEM-768
- `X25519`, `prime256v1` — classical fallback

No systemd overrides, no `OPENSSL_CONF`, no external `.so`. It just works.

## Build

```bash
podman build -t pqc-nginx -f Containerfile .
```

## Run

```bash
podman run -d --name pqc-nginx -p 443:443 -p 80:80 pqc-nginx
```

## Test

From any host with OpenSSL >= 3.2 (Debian 13, Ubuntu 24.10+, etc.):

```bash
echo Q | openssl s_client -groups X25519MLKEM768 -tls1_3 -connect localhost:443 2>&1 | grep 'Negotiated TLS1.3 group'
```

Expected output:

```
Negotiated TLS1.3 group: X25519MLKEM768
```

To test inside a container (no host PQC OpenSSL needed, rootless podman):

```bash
podman run --rm debian:13 \
  bash -c "apt-get update -qq && apt-get install -y -qq openssl && \
  echo Q | openssl s_client -groups X25519MLKEM768 -tls1_3 -connect host.containers.internal:443 2>&1 | grep 'Negotiated TLS1.3 group'"
```

Or with bridge networking (requires rootful podman):

```bash
podman run --rm --network host debian:13 \
  bash -c "apt-get update -qq && apt-get install -y -qq openssl && \
  echo Q | openssl s_client -groups X25519MLKEM768 -tls1_3 -connect localhost:443 2>&1 | grep 'Negotiated TLS1.3 group'"
```

## Classical client

Clients without PQC support (older OpenSSL, non-PQC browsers) fall back to
`X25519` or `prime256v1` — standard ECDHE. No regression.

```bash
curl -sk https://localhost/
```

## Certificates and CAs with PQC

### The two layers of TLS 1.3

PQC only changes one of them today:

- **Key Exchange (KEM)** — negotiates the symmetric session key. PQC today: yes — protects against "harvest now, decrypt later."
- **Server Authentication (Signature)** — proves the server owns the cert's private key. PQC today: no — requires a real-time quantum computer to forge, not an immediate threat.

This means **certificates stay classical (ECDSA/RSA)**. CAs — Let's Encrypt, commercial
CAs, internal PKI — work exactly as they always have. The PQC protection is at the
KEM layer, which operates independently of the certificate's signature algorithm.

### Why this still matters

An attacker recording TLS traffic today can store it. When quantum computers arrive,
they'll break the classical key exchange retroactively and decrypt the session.
But they can't retroactively forge a certificate signature — that requires a
quantum computer in real time during the handshake.

So: **PQC KEM now, PQC certs later (2027+).**

### Let's Encrypt

Nothing changes. certbot issues classical ECDSA or RSA certificates as usual:

```bash
# On the host, before starting the container:
certbot certonly --standalone -d yourdomain.com

# Then mount the certs into the container:
podman run -d --name pqc-nginx \
  -p 443:443 -p 80:80 \
  -v /etc/letsencrypt/live/yourdomain.com/fullchain.pem:/etc/nginx/ssl/server.crt \
  -v /etc/letsencrypt/live/yourdomain.com/privkey.pem:/etc/nginx/ssl/server.key \
  pqc-nginx
```

### Quadlet (systemd service)

The included `pqc-nginx.container` lets podman run this as a systemd unit.
Requires podman ≥ 4.4.

```bash
# Build the image
podman build -t pqc-nginx -f Containerfile .

# Install the Quadlet
sudo install -m 644 pqc-nginx.container /etc/containers/systemd/

# Set SELinux context if enforcing
sudo restorecon -v /etc/containers/systemd/pqc-nginx.container

# Reload and start
sudo systemctl daemon-reload
sudo systemctl start pqc-nginx

# Enable on boot
sudo systemctl enable pqc-nginx
```

Quadlet auto-update (`podman auto-update`) is enabled — rebuild the image
and run `sudo podman auto-update` to roll it in, or let the timer handle it.

### Let's Encrypt MTCs (future)

Let's Encrypt [announced in June 2026](https://letsencrypt.org/2026/06/03/pq-certs)
that they plan to issue Merkle Tree Certificates, a post-quantum certificate format.
Target: staging in late 2026, production in 2027. When MTCs arrive, these servers
will need an OpenSSL update to support them — Debian 13's OpenSSL 3.5 will receive
backported patches.

The PQC KEM protection deployed today remains valid regardless of future cert
format changes.

## Architecture

```
Client                          NGINX (Debian 13, OpenSSL 3.5)
  |                                    |
  |--- ClientHello ------------------>|
  |    key_shares: X25519MLKEM768      |
  |                                    | 1. KEM: select X25519MLKEM768 (PQ-safe)
  |<-- ServerHello -------------------|    hybrid ECDH + ML-KEM-768
  |    key_share: X25519MLKEM768      |
  |    certificate: ECDSA P-256       | 2. Auth: classical ECDSA signature
  |                                    |    (same as any non-PQC server)
  |--- Finished --------------------->|
  |<-- Finished ----------------------|
  |                                    |
  |    [PQ-protected session]         |    Symmetric key is quantum-safe
```

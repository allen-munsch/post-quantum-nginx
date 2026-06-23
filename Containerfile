FROM debian:13

RUN apt-get update && apt-get install -y --no-install-recommends \
    nginx openssl ca-certificates certbot python3-certbot-nginx cron \
    && rm -rf /var/lib/apt/lists/*

# Generate self-signed ECDSA cert for dev/testing.
# In production, mount real certs to /etc/nginx/ssl/ or use certbot.
# Certs are classical (ECDSA/RSA) — PQC KEM handles key exchange separately.
RUN mkdir -p /etc/nginx/ssl && \
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout /etc/nginx/ssl/server.key \
    -out /etc/nginx/ssl/server.crt \
    -nodes -subj "/CN=localhost" -days 365

COPY nginx-pqc.conf /etc/nginx/sites-available/default

RUN rm -f /etc/nginx/sites-enabled/default && \
    ln -s /etc/nginx/sites-available/default /etc/nginx/sites-enabled/

EXPOSE 443 80

STOPSIGNAL SIGQUIT
CMD ["nginx", "-g", "daemon off;"]

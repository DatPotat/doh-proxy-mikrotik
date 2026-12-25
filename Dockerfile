FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e

RUN apk upgrade --no-cache && apk add --no-cache dnscrypt-proxy ca-certificates

CMD ["dnscrypt-proxy", "-config", "/config/dnscrypt-proxy.toml"]

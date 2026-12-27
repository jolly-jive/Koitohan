FROM alpine:3.24

# The alpine image is not rebuilt for each security fix of its packages
# (busybox, openssl, zlib), so upgrade them here. A rebuild picks up new
# fixes only with --pull --no-cache.
RUN apk upgrade --no-cache \
 && apk add --no-cache chrony tzdata

COPY entrypoint.sh /entrypoint.sh

EXPOSE 123/udp

ENTRYPOINT ["/entrypoint.sh"]

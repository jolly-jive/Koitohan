FROM alpine:3.24

# The alpine image is not rebuilt for each security fix of its packages
# (busybox, openssl, zlib), so upgrade them here. A rebuild picks up new
# fixes only with --pull --no-cache.
RUN apk upgrade --no-cache \
 && apk add --no-cache tftp-hpa nftables setpriv tzdata \
 && addgroup -g 1000 tftpd \
 && adduser -D -H -u 1000 -G tftpd -s /sbin/nologin tftpd

COPY entrypoint.sh /entrypoint.sh
COPY syslog.conf /etc/syslog.conf
COPY tftpd.remap /etc/tftpd.remap

EXPOSE 69/udp

ENTRYPOINT ["/entrypoint.sh"]

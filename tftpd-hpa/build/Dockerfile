FROM alpine:3.24

RUN apk add --no-cache tftp-hpa nftables setpriv tzdata \
 && addgroup -g 1000 tftpd \
 && adduser -D -H -u 1000 -G tftpd -s /sbin/nologin tftpd

COPY entrypoint.sh /entrypoint.sh
COPY syslog.conf /etc/syslog.conf
COPY tftpd.remap /etc/tftpd.remap

EXPOSE 69/udp

ENTRYPOINT ["/entrypoint.sh"]

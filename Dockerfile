FROM golang:1-alpine AS lfs-transfer

RUN go install github.com/charmbracelet/git-lfs-transfer@latest

FROM alpine

RUN apk add --no-cache git git-lfs openssh-server \
    && adduser -D -u 10001 -h /srv/git -s /bin/sh git

COPY --from=lfs-transfer /go/bin/git-lfs-transfer /usr/local/bin/git-lfs-transfer
COPY sshd_config /etc/ssh/sshd_config
COPY ssh-command-wrapper.sh /usr/local/bin/ssh-command-wrapper
COPY entrypoint.sh /usr/local/bin/entrypoint
RUN chmod 0755 /usr/local/bin/ssh-command-wrapper /usr/local/bin/entrypoint

USER 10001
EXPOSE 2222
ENTRYPOINT ["/usr/local/bin/entrypoint"]

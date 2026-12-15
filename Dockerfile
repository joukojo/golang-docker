FROM golang:1.27.5-trixie

WORKDIR /app

RUN apt-get update && apt-get dist-upgrade -y && \
    apt-get install -y git && \
    useradd -m gopher && \
    chown -R gopher:gopher /app /go

USER gopher
RUN     go install golang.org/x/vuln/cmd/govulncheck@latest


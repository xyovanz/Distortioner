FROM golang:1.22-bullseye AS build
WORKDIR /go/src/distortioner
COPY app/go.mod app/go.sum ./
RUN go mod download && go build github.com/mattn/go-sqlite3
COPY app .
RUN go test ./...
ARG DISTORTIONER_VERSION=dev
RUN go build -trimpath -ldflags="-s -w -X main.Version=$DISTORTIONER_VERSION"

FROM ghcr.io/graynk/ffmpegim AS release
WORKDIR /app
USER root
RUN mkdir -p /app/data && chown 10001:10001 /app/data
COPY --from=build /go/src/distortioner/distortioner /app/distortioner
USER 10001:10001
ENV HOME=/tmp DISTORTIONER_READY_FILE=/tmp/distortioner.ready
HEALTHCHECK --interval=2s --timeout=1s --start-period=20s --retries=5 CMD test -f /tmp/distortioner.ready
ENTRYPOINT ["/app/distortioner"]

# syntax=docker/dockerfile:1.7
# Supply the upstream Git context explicitly; no upstream implementation is vendored.
FROM --platform=$BUILDPLATFORM golang:1.26@sha256:6e59e17a20f13c102e49d82dffab66d41cffe6c266b225d82794328aea859ab5 AS build
ARG TARGETOS
ARG TARGETARCH
ENV CGO_ENABLED=0 GOTOOLCHAIN=local GOMAXPROCS=2
WORKDIR /upstream
COPY --from=upstream go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY --from=upstream . ./
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build go test -p 2 ./...
COPY policy/ /policy/
RUN --mount=type=cache,target=/root/.cache/go-build go run /policy/guard.go
COPY policy/direct_test.go /upstream/openbsp_direct_policy_test.go
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build go test -p 2 -run TestOpenBSPDirectPolicyOnly ./...
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build GOOS=$TARGETOS GOARCH=$TARGETARCH go build -p 2 -trimpath -ldflags="-s -w" -o /out/bridge .
WORKDIR /probe
COPY probe/ ./
RUN --mount=type=cache,target=/root/.cache/go-build go test ./... && GOOS=$TARGETOS GOARCH=$TARGETARCH go build -trimpath -ldflags="-s -w" -o /out/healthcheck .

FROM gcr.io/distroless/static-debian12:nonroot@sha256:afa5c872c891853ca7fcf1f12c3edb23f7eeef36189728842dd51042ff57f7ab
LABEL org.opencontainers.image.source="https://github.com/matiasbattocchia/open-bsp-whatsmeow" \
      org.opencontainers.image.revision="31ac6f6e962c3bd098350802b79551f447cc5cd7" \
      biz.vastech.openbsp.environment="staging"
LABEL biz.vastech.openbsp.policy="direct-only-v1"
COPY --from=build /out/bridge /bridge
COPY --from=build /out/healthcheck /healthcheck
USER 65532:65532
EXPOSE 8081
ENTRYPOINT ["/bridge"]

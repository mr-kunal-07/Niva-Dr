# syntax=docker/dockerfile:1
FROM node:24-bookworm-slim AS ui
WORKDIR /src/client
COPY client/package.json client/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY client/prepare-voice.mjs ./
COPY client/src/tinyAssets.json ./src/
RUN node prepare-voice.mjs
COPY client/ ./
RUN npm run build

# Run speech recognition inside the service. No recordings go to a model API.
FROM debian:bookworm-slim AS voice
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates build-essential cmake curl patch
WORKDIR /build
# Match the VAD thread count to -t and reuse the first encoder pass in auto mode.
COPY server/whisper-cpu.patch /tmp/whisper-cpu.patch
RUN curl -fLsS --retry 3 https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/4979e04f5dcaccb36057e059bbaed8a2f5288315 -o whisper.tgz \
    && echo "ec8e33f4c838ed459ad0a23da255c0262f150a6f54839a17e504ddf1495305d5  whisper.tgz" | sha256sum -c - \
    && tar -xzf whisper.tgz --strip-components=1 \
    && patch --batch --fuzz=0 -p1 < /tmp/whisper-cpu.patch \
    && cmake -S . -B out -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=ON \
    && cmake --build out --target whisper-cli --parallel 2 \
    && mkdir -p /opt/voice && cp out/bin/whisper-cli LICENSE /opt/voice/
WORKDIR /opt/voice
RUN curl -fLsS --retry 3 https://huggingface.co/ggerganov/whisper.cpp/resolve/f281eb45af861ab5e5297d23694b7d46e090c02c/ggml-tiny-q5_1.bin -o tiny.bin \
    && echo "818710568da3ca15689e31a743197b520007872ff9576237bda97bd1b469c3d7  tiny.bin" | sha256sum -c - \
    && curl -fLsS --retry 3 https://huggingface.co/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v5.1.2.bin -o silero.bin \
    && echo "29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf  silero.bin" | sha256sum -c -
RUN curl -fLsS --retry 3 https://supabase-downloads.s3-ap-southeast-1.amazonaws.com/prod/ssl/prod-ca-2021.crt -o /tmp/supabase.crt \
    && echo "700723581420dd1ac98fd7e9ac529f0ef210eadcaf87fc868a3ad7d114c2f3b7  /tmp/supabase.crt" | sha256sum -c -

FROM golang:1.27.5-bookworm AS api
WORKDIR /src/server
COPY server/go.mod server/go.sum ./
RUN go mod download
COPY server/ ./
ENV CGO_ENABLED=0
COPY --from=voice /opt/voice /opt/voice
# Exercise the exact Linux pipe with real speech as well as silence.
# This fixture is part of the verified whisper.cpp archive, only in the test stage.
COPY --from=voice /build/samples/jfk.wav ./testdata/whisper-speech.wav
RUN test -x /opt/voice/whisper-cli && go test -count=1 -v ./... && go build -trimpath -ldflags="-s -w" -o /bin/niva .

# Pin the signed release served by Profile. Keep signing material out of the image.
FROM voice AS installer
WORKDIR /tmp
RUN curl --proto '=https' --proto-redir '=https' -fLsS --retry 3 https://github.com/mr-kunal-07/Niva-Dr/releases/download/v1.0.4/Niva-Clinic.apk -o Niva-Clinic.apk \
    && echo "c15ac88c6056bdd3d4bfdcae5f96f0540344b53d7fb77a975ae0afa81ac0e644  Niva-Clinic.apk" | sha256sum -c -

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libstdc++6 \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /opt/niva/server
COPY --from=voice /tmp/supabase.crt /opt/niva/supabase.crt
COPY --from=voice /opt/voice /opt/voice
RUN /opt/voice/whisper-cli --help >/dev/null 2>&1
COPY --from=ui /src/client/dist /opt/niva/client/dist
COPY --from=api /bin/niva /opt/niva/server/niva
COPY --from=installer ["/tmp/Niva-Clinic.apk", "/opt/niva/mobile apk/Niva-Clinic.apk"]
ENV GOMEMLIMIT=160MiB GOMAXPROCS=2 PORT=10000
USER 65532:65532
EXPOSE 10000
ENTRYPOINT ["/opt/niva/server/niva"]

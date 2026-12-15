# Build and runtime stages use the same Alpine release, so the bundled Erlang
# runtime (include_erts) finds the same musl/OpenSSL it was built against.
# Versions are pinned so Dependabot can bump them deliberately.
FROM hexpm/elixir:1.20.5-erlang-29.2-alpine-3.24.4 AS build

# +JMsingle keeps the JIT working when the image is built under QEMU emulation.
ENV ERL_FLAGS="+JMsingle true"
ENV MIX_ENV=prod
RUN mix local.hex --force && \
    mix local.rebar --force

WORKDIR /app

COPY mix.exs mix.lock ./

RUN mix deps.get --only prod

COPY . .

RUN mix compile
RUN mix release



FROM alpine:3.24.4
ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

RUN apk add --no-cache ca-certificates libstdc++ ncurses-libs openssl zlib bash curl

WORKDIR /app
RUN chown nobody /app
ENV MIX_ENV="prod"

COPY --from=build --chown=nobody:root /app/_build/prod/rel/open_plaato_keg ./

RUN mkdir -p /db && chown nobody /db

USER nobody

# Version and source repository shown in the UI (e.g. 2026.12.0 or
# 2026.12.0+8920f7a), set by the Docker publish workflow; see OpenPlaatoKeg.Version. Last, so a new version
# doesn't invalidate the cached layers above.
ARG APP_VERSION=""
ARG APP_SOURCE_URL=""
ENV APP_VERSION=${APP_VERSION} APP_SOURCE_URL=${APP_SOURCE_URL}

CMD ["./bin/open_plaato_keg", "start"]

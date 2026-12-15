# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Open Plaato Keg is an Elixir application that reverse-engineers the Blynk protocol used by Plaato Keg homebrew devices, allowing local operation without the discontinued Plaato cloud service. It acts as a local Blynk server replacement, decoding TCP data from keg hardware and exposing it via HTTP REST API, WebSocket, MQTT, and BarHelper integrations.

## Build & Development Commands

```bash
# Install dependencies
mix deps.get

# Run the application locally
mix run --no-halt

# Run all tests (alias runs with --no-start)
mix test

# Run a single test file
mix test test/decoder_test.exs

# Run a specific test by line number
mix test test/decoder_test.exs:42

# Lint with Credo
mix credo

# Build a Docker image
docker build -t open-plaato-keg .

# Build an Elixir release
mix release
```

## Required Toolchain

Defined in `.tool-versions` (for asdf): Elixir 1.16.2-otp-26, Erlang 26.2.5.

## Architecture

### Data Flow

Raw TCP bytes from Plaato Keg hardware go through a three-stage decoding pipeline:

1. **BlynkProtocol** (`blynk_protocol.ex`) — Decodes/encodes the binary Blynk wire protocol (command type, message ID, length, body). Also provides `encode_command/3` for sending commands back to the keg.
2. **PlaatoProtocol** (`plaato_protocol.ex`) — Interprets Blynk commands into Plaato-specific operations (login with auth token, hardware pin writes, internal metadata).
3. **PlaatoData** (`plaato_data.ex`) — Maps Plaato virtual pin numbers to meaningful keg properties (amount_left, temperature, firmware_version, etc.).

### Connection Handling

- **KegConnectionHandler** — ThousandIsland TCP handler; one per keg connection. Spawns a per-connection `KegDataProcessor` GenServer (not globally named, to support multiple kegs). Registers sockets in `KegSocketRegistry` for bi-directional communication.
- **KegDataProcessor** — Per-connection GenServer that decodes incoming data and fans out to all publishers (KegData store, WebSocket, Metrics, MQTT, BarHelper) based on configuration.
- **KegCommander** (`keg_commander.ex`) — Sends commands back to connected kegs via `KegSocketRegistry` (tare, calibrate, set OG/FG, etc.).

### Storage

- Uses Erlang `:dets` for persistence. Two tables are opened at startup:
  - `:keg_data` — keg scale state, stored at `DATABASE_FILE_PATH`.
  - `:airlock_data` — airlock/fermentation device state, stored as `airlock_data.bin` in the same directory.
- **KegData** model (`models/keg_data.ex`) — Reads/writes keg state to `:keg_data` DETS; merges incoming property updates.
- **AirlockData** model (`models/airlock_data.ex`) — Reads/writes airlock state (temperature, bubbles_per_min, label, Grainfather settings) to `:airlock_data` DETS. Airlocks are identified by a caller-chosen string ID (not a Blynk token).

### HTTP Layer

- **HttpRouter** (`http_router.ex`) — Plug/Bandit router serving:
  - REST API for kegs: `/api/kegs`, `/api/kegs/devices`, `/api/kegs/connected`, `/api/kegs/:id`, and command endpoints `/api/kegs/:id/*` (tare, calibrate, beer-style, og, fg, abv, unit, keg-mode, sensitivity, etc.).
  - REST API for airlocks: `/api/airlocks`, `/api/airlocks/:id`, `/api/airlocks/:id/data` (POST temperature/bubbles_per_min), `/api/airlocks/:id/label`, `/api/airlocks/:id/grainfather`.
  - `/api/metrics` (Prometheus), `/api/alive`, `/ws` (WebSocket upgrade), static files.
- **WebSocketHandler** — Broadcasts updates to browser clients via `WebSocketConnectionRegistry`. Keg updates send raw keg JSON; airlock updates send `%{type: "airlock", data: ...}`.

### Airlock & Grainfather Integration

- **AirlockData** devices are external (not Blynk hardware); clients POST data directly to `/api/airlocks/:id/data`.
- **Grainfather** (`grainfather.ex`) — On each airlock data submission, optionally forwards temperature, bubbles-per-minute, and specific gravity to the Grainfather community API. Throttled to at most once per 15 minutes per airlock (persisted via `grainfather_last_sent_at` in DETS). Per-airlock Grainfather settings (`grainfather_enabled`, `grainfather_unit`, `grainfather_specific_gravity`) are configured via `/api/airlocks/:id/grainfather`.

### Supervision Tree

`OpenPlaatoKeg.Supervisor` starts (conditionally): MQTT client (Tortoise), BarHelper GenServer, WebSocket connection registry, Keg socket registry, TCP listener (ThousandIsland), HTTP server (Bandit).

### Configuration

All runtime config is in `config/runtime.exs` via environment variables. The `ConfigTools` module (`config_tools.ex`) provides typed env var parsing (`:boolean`, `:integer`, `:string`, `:key_value_csv`). See README for the full environment variable reference.

## Operations (this fork)

- **Remotes:** `origin` is the user's fork, `upstream` is DarkJaeger/open-plaato-keg (a quiet one-person project). The fork is the primary line; check upstream occasionally and cherry-pick useful PRs with `git cherry-pick -x` to keep the author.
- **Develop in a separate worktree**, never in the folder the server runs from. A dev server needs other ports and its own `DATABASE_FILE_PATH` (two servers on one set of DETS files corrupt them); copy the real data to try things, and delete the copy afterwards.
- **Tests:** `MIX_ENV=test mix test`. Also run `mix hex.audit` after dependency changes; it must report no advisories. The build has no compiler warnings, keep it that way.
- **Deploy** to the macOS (launchd) server: `local/deploy-mac.sh [branch]`. It snapshots the setup through the API, backs up the database, updates, compiles, restarts and checks that the kegs reconnect and the setup is unchanged (exit 2 = setup differs). HTML/JS-only changes need no restart because static files are served from `priv`.
- **Release:** `local/release.sh [--close 5,8] [vYYYY.M.N]` from a clean `master`: tests, next date-based (CalVer) tag, push, waits for the GitHub Actions build (Docker image `:latest` + GitHub release), closes the listed issues. Only `v20*` tags count; upstream's `v0.1.x` tags are ignored. Then deploy.
- **Commit messages and issues:** put `Refs #N` on its own line in the body of any commit that belongs to an issue (one line per issue). The release notes then get an **Issues** section with each issue's number and title as links. Use `Refs`, not `Closes`/`Fixes`: those keywords close the issue as soon as the commit reaches `master`, whereas issues should close when the release is made (`local/release.sh --close N`).
- **Updates on Docker/Pi:** `docker-compose.pi.yaml` runs the server with the maintained Watchtower fork (`nickfedor/watchtower`) in API-only mode. The System page checks GitHub's latest release daily (`UpdateChecker`), shows a pop-up once per version, and **Update now** (`Updater.trigger/0`) saves a backup in `<db folder>/backups/` and calls Watchtower's `POST /v1/update?async=true`. No background auto-updates.
- **Docker image:** `ghcr.io/<owner>/open-plaato-keg`, `:latest` = latest release, `:edge` = `master`. The Release workflow (`release.yaml`) is disabled on the fork.
- **Conventions for new code:** escape anything inserted into HTML (`escapeHtml`, `textContent`); state-changing endpoints require the `X-Requested-With` header (`require_same_origin/1`); validate and cap inputs from files and requests; secrets (tokens, API keys) live in `app_config.json` (mode 0600) and are never returned by `GET /api/config`; keep test data free of anyone's real recipes or names.

## Testing

Tests use `--no-start` (the application is not started during tests). Journey tests in `test/journeys/` cover end-to-end scenarios. The `assert_value` library is available for snapshot-style assertions.

## Key Conventions

- Keg IDs are 32-character hex strings (the Blynk auth token).
- Keg properties flow as keyword lists through the decode pipeline.
- User-defined fields (beer style, OG, FG, ABV, keg date) are prefixed with `my_` and stored only in the local DETS database.
- The app version is read from `.release/version` at compile time.

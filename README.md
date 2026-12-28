# Weekly Local Events Monitor

Ruby library and command-line tool that scrapes Austin-area event listings
from several public sources, aggregates them, and can optionally send a
Telegram digest. It is a plain Ruby project — there is no Rails app and no
database. Scheduling (for example, running the CLI from cron) is up to you;
the code itself contains no scheduler.

## Features

- **Multi-source scraping:** Austin Chronicle, Do512, Community Impact,
  Eventbrite (public Austin HTML, plus an authenticated API source with
  automatic venue discovery — see below), ACL Live, Stubb's, Paramount Austin,
  Visit Cedar Park, and the City of Cedar Park's public RSS calendar
  (`cedar_park`, the authoritative default Cedar Park source).
- **Aggregation:** normalizes prices, deduplicates, filters by date range,
  sorts by date, and enriches events (venue geocoding, category normalization).
- **Telegram alerts (opt-in):** sends the aggregated digest via
  `WeeklyLocalEvents::Notifier` when a run requests notification
  (`bin/weekly_local_events --notify`).

## Pipeline

```
Config → ScraperRegistry (active sources) → Scrapers → Aggregator (normalize prices, dedupe, date filter, sort, enrich) → Notifier (Telegram) → Summary
```

A scraper failure is logged and does not stop the other sources. Notification
is only sent when the run asks for it (`--notify` / `notify: true`); a dry run
never sends.

## Dependencies

Direct gems only (see `Gemfile`): `activesupport` and `activemodel` (~> 7.2)
are used directly — **no Rails**. Other runtime gems: `dotenv`, `httparty`,
`nokogiri`, `pdf-reader`, `rake`, `tzinfo`. Test/development gems include
RSpec, RuboCop, VCR/WebMock, FactoryBot, Faker, and SimpleCov.

## Installation

### Prerequisites

- Ruby >= 3.0 (the `Gemfile` allows `>= 3.0`; RuboCop targets Ruby 3.3)
- `bundler`

### Steps

```bash
cd /path/to/personal-event-notifier
bundle install
```

## Configuration

Settings come from `~/.hermes/weekly_local_events/config.yml` (if present),
with allowlisted environment variables overriding YAML values. The YAML files
under `config/` in this repo are examples only and are not loaded. A normal
`Config.new` also requires `notification_channel_id` and `telegram_bot_token`
to be set (in YAML or via the environment); the library-only
`Config.defaults_only` path waives that requirement.

Copy `.env.example` to `.env` and fill in the values:

```bash
cp .env.example .env
```

The CLIs `bin/weekly_local_events` and `bin/run` call
`WeeklyLocalEvents::Config.load_env_file` **before** constructing `Config`
(or `Application`, which constructs one), so the project-root `.env` is loaded
with dotenv's non-overriding semantics (pre-existing environment values win).
`Config#initialize` does **not** auto-load `.env` — library users who want it
must call `Config.load_env_file` explicitly first.

### Environment variables (`Config::ENV_ALLOWLIST`)

Only these variables are copied into `Config`; arbitrary environment
variables are ignored. The two list variables are parsed as comma-separated
(CSV) lists.

| Variable | Config key | Description |
|----------|------------|-------------|
| `AUSTIN_EVENT_SITES` | `sites` | Comma-separated list of event sites to scrape (CSV) |
| `ENABLED_SCRAPERS` | `enabled_scrapers` | Comma-separated list of active scraper names (CSV); overrides `sites` when set |
| `NOTIFICATION_CHANNEL_ID` | `notification_channel_id` | Telegram channel ID (get from @getmyid_bot) |
| `TELEGRAM_BOT_TOKEN` | `telegram_bot_token` | Telegram bot token (get from @BotFather) |
| `LOG_LEVEL` | `log_level` | `debug`, `info`, `warn`, `error`, or `fatal` (default: `info`/`INFO`) |
| `DATE_RANGE_DAYS` | `date_range_days` | Days ahead to keep events for (default: `7`) |
| `REQUEST_TIMEOUT` | `request_timeout` | HTTP timeout in seconds (default: `30`) |
| `REQUEST_DELAY` | `request_delay` | Delay between requests in seconds (default: `2`) |
| `MAX_RETRIES` | `max_retries` | HTTP retry budget (default: `3`) |
| `MAX_EVENTS_PER_BATCH` | `max_events_per_batch` | Maximum events per batch (default: `10`) |
| `CACHED_FIXTURE_PATH` | `cached_fixture_path` | Path to a cached HTML/JSON/VCR fixture replayed when a live route is blocked |
| `ENABLE_CEDAR_PARK_CALENDAR` | `enable_cedar_park_calendar` | `true` opts in to the archived-only `cedar_park_calendar` source (default: off) |
| `EVENTBRITE_SOURCES_PATH` | `eventbrite_sources_path` | Optional explicit JSON file of Eventbrite API source entries; overrides automatic venue discovery |
| `EVENTBRITE_DISCOVERY_CACHE_PATH` | `eventbrite_discovery_cache_path` | Cache file for discovered Eventbrite venues (default: `~/.hermes/weekly_local_events/eventbrite_discovered_sources.json`) |
| `EVENTBRITE_DISCOVERY_TTL_DAYS` | `eventbrite_discovery_ttl_days` | How long a discovery cache stays fresh (default: `30`) |
| `EVENTBRITE_DISCOVERY_MAX_PAGES` | `eventbrite_discovery_max_pages` | Pages to inspect per discovery listing URL (default: `1`) |
| `EVENTBRITE_DISCOVERY_MAX_SOURCES` | `eventbrite_discovery_max_sources` | Maximum discovered venues to keep (default: `20`) |

The Eventbrite **credential** variables are deliberately **not** in the
allowlist; they are read explicitly by the Eventbrite gate/client (see the
Eventbrite section below): `EVENTBRITE_PRIVATE_TOKEN`,
`EVENTBRITE_CLIENT_ID`, `EVENTBRITE_CLIENT_SECRET`, plus the helper variables
`EVENTBRITE_REDIRECT_URI` and `EVENTBRITE_TEST_EVENT_ID` used by the OAuth
helper and `bin/eventbrite_smoke_test`. They still work when placed in `.env`,
because the CLI loads `.env` into `ENV` before constructing `Config`.

### Scraper sources

Defaults (verify in code: `Config::DEFAULTS[:sites]` and
`ScraperRegistry::DEFAULT_SCRAPERS`):

- `Config::DEFAULTS[:sites]` =
  `austin_chronicle do512 community_impact eventbrite_austin eventbrite_api visit_cedar_park cedar_park`
- `ScraperRegistry::DEFAULT_SCRAPERS` = the same seven plus
  `acl_live stubbss paramount_austin` (ten in total)

`eventbrite_api` is credential-gated rather than opt-in: it registers and runs
when Eventbrite credentials are present, and it discovers Austin venues
automatically. Without credentials the registry simply skips it.

How the active list is chosen: `Config` derives `enabled_scrapers` from the
YAML/env `enabled_scrapers` if set, else `sites`, else
`Config::DEFAULTS[:sites]`. `ScraperRegistry#active` likewise prefers
`config.enabled_scrapers`, else `config.sites`, else `DEFAULT_SCRAPERS`
(the no-config fallback). An **explicitly empty** source list is not the
default — it returns all registered scrapers.

The active source names are configured in the config file the loader actually reads,
`~/.hermes/weekly_local_events/config.yml` (the YAML files under `config/` are examples
and are not loaded):

```yaml
notification_channel_id: "-1004330304115"
telegram_bot_token: "123456:ABC-DEF"
# The ScraperRegistry::DEFAULT_SCRAPERS list:
enabled_scrapers:
  - austin_chronicle
  - do512
  - community_impact
  - eventbrite_austin
  - eventbrite_api
  - acl_live
  - stubbss
  - paramount_austin
  - visit_cedar_park
  # Authoritative live Cedar Park route (same public RSS feed as
  # cedar_park_rss); the HTML/API paths are Cloudflare-blocked.
  - cedar_park
# Optional offline fallback for Akamai-blocked sources:
cached_fixture_path: ./spec/fixtures/vcr_cassettes/visit_cedar_park_events.yml
# eventbrite_api runs whenever Eventbrite credentials are present. It
# discovers Austin venues automatically; eventbrite_sources is an optional
# explicit override (see the Eventbrite section below).
# Opt-in (OFF by default; see the section below):
# enable_cedar_park_calendar: true  # also list cedar_park_calendar above to run it
```

| Source name | Site | Notes |
|-------------|------|-------|
| `austin_chronicle` | austinchronicle.com | HTML calendar |
| `do512` | do512.com | HTML listings |
| `community_impact` | communityimpact.com | HTML calendar (JSON-LD) |
| `eventbrite_austin` | eventbrite.com | Public HTML Austin listings; **no token required** |
| `acl_live` | acllive.com | HTML events calendar |
| `stubbss` | stubbs.net | HTML listings |
| `paramount_austin` | paramountaustin.com | HTML listings |
| `visit_cedar_park` | visitcedarparktexas.com | Simpleview JSON API; see caveat below |
| `cedar_park` | cedarparktexas.gov | **Authoritative default.** Public CivicEngage RSS feed; see caveat below |
| `cedar_park_rss` | cedarparktexas.gov | Registered, **not** a default: reads the same RSS feed as `cedar_park`. Explicit opt-in only — enabling both fetches the feed twice |
| `cedar_park_calendar` | cedarparktexas.gov | **Opt-in, OFF by default.** Archived Wayback snapshot only; never live data |
| `eventbrite_api` | eventbriteapi.com | **Credential-gated.** Authenticated Eventbrite API v3 with automatic Austin venue discovery; an explicit source list/path is optional (see below) |
| `austin_chronicle_rss`, `austin_chronicle_combined` | austinchronicle.com | Registered variants, not defaults; run only when explicitly listed |

`cedar_park` is the authoritative default Cedar Park source; `cedar_park_rss`
is registered but deliberately absent from both default lists, so the default
run never fetches the same feed twice.

When explicitly listed, `cedar_park_rss` reads the city's unauthenticated feed at
<https://www.cedarparktexas.gov/RSSFeed.aspx?ModID=58&CID=All-calendar.xml>
(HTTP 200, `text/xml`; recon observed 15 items and a 30-second cache). Event dates and times come
from the feed's `calendarEvent` fields in `America/Chicago`; `<pubDate>` is only
publication time. Every event carries an `eid:<id>` tag and a dedupe key
`cedar_park_rss:<id>`; cancelled titles are tagged `cancelled`, and the feed has
no price. The network-free replay cassette is
`spec/fixtures/vcr_cassettes/cedar_park_calendar_rss.yml`.

Only the *archived* 2023 copy of that feed had zero items. The other
`cedarparktexas.gov` paths (`/calendar.aspx`, `/iCalendar.aspx`, `/api/...`)
remain Cloudflare-blocked, so the older Wayback HTML fixture is **fallback
only**. Details and the corrected history are in `docs/cedar_park_recon.md`.

### Cedar Park (`cedar_park`): Cloudflare caveat and cassette refresh

`cedar_park` is the authoritative live Cedar Park source. It reads the same
unauthenticated CivicEngage RSS feed (HTTP 200, `text/xml`, no credentials)
through `BaseScraper#http_get`, so the configured headers, user agent and
timeouts apply. Every event has an absolute
`https://www.cedarparktexas.gov/Calendar.aspx?EID=<id>` link, an `eid:<id>` tag
and a `cedar_park:<id>` dedupe key. Dates and times come from the namespaced
`calendarEvent` fields in `America/Chicago`; `<pubDate>` is publication time and
is never used as the event start. An event that shares a title with another
source is kept when the venue differs — the Aggregator dedupes on venue + date
+ normalized title.

**Anti-bot caveat:** the RSS feed is not blocked, but the HTML calendar and API
paths on `cedarparktexas.gov` are behind Cloudflare (403 or an interstitial body
even with HTTP 200). Do not point `cedar_park` at those paths. The archived 2026
Wayback HTML snapshot is historical fallback only, parsed by
`CedarParkCalendarScraper`, and is never presented as live. See
`docs/cedar_park_recon.md`.

The network-free replay cassettes are
`spec/fixtures/vcr_cassettes/cedar_park_calendar_rss.yml` (live feed) and
`spec/fixtures/vcr_cassettes/cedar_park_events.yml` (archived HTML). To refresh
them with the cassette-recording command, run:

```bash
bundle exec ruby bin/record_vcr_cassettes
```

Cassettes carry no credentials, cookies or API keys, and the archive capture
timestamp is recorded in the cassette header so the snapshot stays auditable.

### Cedar Park calendar (`cedar_park_calendar`): archived-only, opt-in

`CedarParkCalendarScraper` parses the CivicEngage month grid from a dated Wayback
snapshot (`spec/fixtures/cedar_park_events.html`, captured 2026-02-07). The live
`/calendar.aspx`, `/iCalendar.aspx` and `/api/...` paths on `cedarparktexas.gov`
are Cloudflare-blocked, so there is **no proven live fetch path** for this
source. Its events are historical and are **never presented as live/current** in
the digest.

Registration is gated by an opt-in flag that defaults to `false`:

```yaml
# ~/.hermes/weekly_local_events/config.yml
enable_cedar_park_calendar: true   # default: false
enabled_scrapers:
  # ... other sources ...
  - cedar_park_calendar            # also list it to make it active
```

With the flag off (the default), the scraper is not registered at all, so
adding `cedar_park_calendar` to `enabled_scrapers` alone has no effect — both
steps are required. Use this only for deliberate historical-coverage runs; for
normal digests use the live `cedar_park` RSS source above. See
`docs/cedar_park_recon.md` for the full recon.

### Visit Cedar Park: Akamai and JS-shell caveat

The public Visit Cedar Park HTML sits behind an Akamai wall. Events are read from
the Simpleview REST JSON endpoint instead, using a short-lived runtime token that
is never committed. A denial can arrive with HTTP 200 as a client-side widget shell
containing `layoutjsContainer` but no `"docs"` payload; the fetcher treats that
as a block, never retries a 403, applies bounded `Retry-After` backoff to 429/503,
and falls back to a configured cached JSON file or VCR cassette rather than raising
into the digest.

To refresh the recorded response with the cassette-recording command (the
runtime token is fetched outside the cassette and redacted to `TOKEN_REDACTED`):

```bash
bundle exec ruby bin/record_vcr_cassettes
```

### Eventbrite: two different sources

- **`eventbrite_austin` (default, public HTML):** scrapes the public Austin
  listings pages on eventbrite.com. It needs **no token** and no Eventbrite
  credentials at all.
- **`eventbrite_api` (credential-gated, authenticated API v3):** reads events
  through the authenticated Eventbrite API v3 (`EventbriteApiScraper` →
  `EventbriteScraper`). It registers automatically when
  `Config#eventbrite_api_enabled?` is true, which now means **usable
  credentials only**.

Eventbrite's API v3 has no city-wide event search, so the API source discovers
Austin venues from the public discovery pages and turns the most frequently
listed venues into `/v3/venues/<id>/events/` sources. This is the default; you
do **not** need to maintain a venue list. Discovery results are cached with a
TTL (30 days by default) under
`~/.hermes/weekly_local_events/eventbrite_discovered_sources.json`, and the
cache is refreshed automatically. `EVENTBRITE_DISCOVERY_*` environment
variables tune the cache path, TTL, page count, and source cap.

Credentials for the API source are read **explicitly** from the environment by
the gate/client — they are not `Config::ENV_ALLOWLIST` keys (see above):
`EVENTBRITE_PRIVATE_TOKEN`, or both `EVENTBRITE_CLIENT_ID` and
`EVENTBRITE_CLIENT_SECRET`.

An explicit source list remains available as an override. Set either an
`eventbrite_sources` YAML array in `~/.hermes/weekly_local_events/config.yml`
or a JSON file pointed to by `eventbrite_sources_path` /
`EVENTBRITE_SOURCES_PATH`. When either is present, discovery is skipped.
Entries are hashes such as `{"endpoint": "/v3/venues/<id>/events/"}`
(organizer endpoints work the same way); pagination follows `?page=N`:

```yaml
# ~/.hermes/weekly_local_events/config.yml
enabled_scrapers:
  - eventbrite_api
# Optional override; omit this to use automatic venue discovery.
eventbrite_sources:
  - endpoint: "/v3/venues/123456/events/"
```

```json
// Optional EVENTBRITE_SOURCES_PATH override
[{"endpoint": "/v3/venues/123456/events/"}]
```

To get credentials for the API source:

1. Log in at <https://www.eventbrite.com/platform/> and choose **Get a Free API Key**.
2. On the [API Keys page](https://www.eventbrite.com/platform/api-keys/), copy the private token into `EVENTBRITE_PRIVATE_TOKEN` in `.env`. This is the simplest option for a single account.
3. For multi-user OAuth, register an app to obtain `EVENTBRITE_CLIENT_ID`, `EVENTBRITE_CLIENT_SECRET` and a redirect URI. Start the server-side flow with `WeeklyLocalEvents::EventbriteClient#authorization_url` and exchange the returned `code` with `#exchange_code`, then store the resulting private token securely.

Eventbrite does not support the `client_credentials` grant; use a private token or the authorization-code flow.

Verify the credentials with a real API call:

```bash
bin/eventbrite_smoke_test <known_event_id>
```

Never commit `.env`; only `.env.example` belongs in source control.

### Anti-bot cached fixture fallback

Scrapers that use `AntiBotFetcher` degrade gracefully behind bot walls. A 403,
429 or an interstitial body (detected by content such as "Just a moment" or
"Attention Required", even with HTTP 200) is logged as a warning and never
raises into the run. With no fixture configured the scraper returns no
events for that page.

To replay a previously captured page instead, set `cached_fixture_path` in
the config the loader actually reads — `~/.hermes/weekly_local_events/config.yml`
(or the allowlisted `CACHED_FIXTURE_PATH` environment variable):

```yaml
cached_fixture_path: ./spec/fixtures/cached_calendar_with_events.html
```

When every live route (primary, regional variants and the headless browser)
is blocked, the fetcher logs a warning and parses that cached HTML. Missing,
empty or interstitial-looking fixture files are rejected and yield no events.
Record provenance in the fixture header and cite archived captures with their
archive date — cached data is never presented as live.

## Usage

### Main Entry Point

`bin/weekly_local_events` loads the project `.env`, builds a `Config`, then
runs scrape → aggregate → (notify only with `--notify`) → `Summary`. It exits
non-zero on a configuration error, a failed requested notification, or when no
events are found. Useful options: `--json`, `--notify`, `--dry-run`,
`--days N`, and `--log-level LEVEL`; the `weekly_local_sites all|<name>`
subcommand runs the active scrapers or one named scraper. `bin/run` is a
minimal runner that loads `.env` and calls `Application#run` with defaults
(no Telegram notification is sent).

```bash
# Run the full flow (no Telegram send unless --notify is given)
bin/weekly_local_events

# Or using bundle exec
bundle exec ruby bin/weekly_local_events

# Send the Telegram digest; dry-run never sends
bin/weekly_local_events --notify --days 7
bin/weekly_local_events --dry-run --json --days 14
```

### Offline source plan: `weekly_local_sites list`

`weekly_local_sites list` prints the resolved plan for a run — which sources
are active and why, which are registered but won't run, notification status,
and warnings for unknown names in the configured lists. It is completely
offline: it loads the project `.env` with non-overriding semantics (like the
real pipeline) but skips required-credentials validation and never constructs
a Notifier or scraper HTTP client, so it makes no network calls and works with
an empty `HOME` and no credentials. `--json` may precede the subcommand
and emits one JSON object with `resolved_from`, `enabled`, `sources`
(`name`, `active`, `reason`), `notifications_configured`, and `warnings`.
Unknown names produce warnings but still exit 0; malformed YAML in
`~/.hermes/weekly_local_events/config.yml` exits 2 with a message on stderr.

```bash
bin/weekly_local_events weekly_local_sites list
```

```text
Resolved sources from: defaults
Notifications: NOT configured (TELEGRAM_BOT_TOKEN / NOTIFICATION_CHANNEL_ID missing)
Warnings: none
Sources:
  austin_chronicle           active (default)
  austin_chronicle_rss       inactive (not in enabled list)
  austin_chronicle_combined  inactive (not in enabled list)
  do512                      active (default)
  community_impact           active (default)
  eventbrite_austin          active (default)
  acl_live                   inactive (not in enabled list)
  stubbss                    inactive (not in enabled list)
  paramount_austin           inactive (not in enabled list)
  visit_cedar_park           active (default)
  cedar_park_rss             inactive (not in enabled list)
  cedar_park                 active (default)
  cedar_park_calendar        inactive (opt-in flag enable_cedar_park_calendar off)
  eventbrite_api             inactive (Eventbrite credentials not configured)
```

```bash
bin/weekly_local_events --json weekly_local_sites list
```

```json
{"resolved_from":"defaults","enabled":["austin_chronicle","do512","community_impact","eventbrite_austin","visit_cedar_park","cedar_park"],"sources":[{"name":"austin_chronicle","active":true,"reason":"default"},{"name":"austin_chronicle_rss","active":false,"reason":"not in enabled list"},{"name":"austin_chronicle_combined","active":false,"reason":"not in enabled list"},{"name":"do512","active":true,"reason":"default"},{"name":"community_impact","active":true,"reason":"default"},{"name":"eventbrite_austin","active":true,"reason":"default"},{"name":"acl_live","active":false,"reason":"not in enabled list"},{"name":"stubbss","active":false,"reason":"not in enabled list"},{"name":"paramount_austin","active":false,"reason":"not in enabled list"},{"name":"visit_cedar_park","active":true,"reason":"default"},{"name":"cedar_park_rss","active":false,"reason":"not in enabled list"},{"name":"cedar_park","active":true,"reason":"default"},{"name":"cedar_park_calendar","active":false,"reason":"opt-in flag off"},{"name":"eventbrite_api","active":false,"reason":"credentials not configured"}],"notifications_configured":false,"warnings":[]}
```

### Rake Tasks

```bash
rake test:unit         # Run unit specs (spec/unit)
rake test:integration  # Run integration specs (spec/integration)
rake test:contract     # Run contract specs (spec/contract; VCR replay, never live)
rake test:e2e          # Run end-to-end subprocess specs (spec/e2e)
rake test              # Run unit + integration + contract specs (progress format)
rake test:all          # Run every spec, including subprocess e2e specs
rake lint              # Run RuboCop
rake format            # Auto-fix RuboCop offenses (safe correctors only: rubocop -a)
rake                   # Default: runs tests (rake test)
```

## Development

### Run Tests

The suite is split into four layers — unit, integration, contract, and e2e —
each with its own rake task. See [`docs/TESTING.md`](docs/TESTING.md) for how
to run each split, where a new spec belongs, and the rules that keep the
suite network-free and fast.

```bash
rake test:unit         # spec/unit        (~1-3s)
rake test:integration  # spec/integration (~7s)
rake test:contract     # spec/contract    (~1s; VCR replay, record: :none)
rake test:e2e          # spec/e2e         (~5s; subprocess, network-free)
rake test              # unit + integration + contract (default)
rake test:all          # every spec, including e2e (~12s)
```

### Run Linter

```bash
rake lint
```

### Run Linter with Auto-fix

```bash
rake format
```

`.rubocop_todo.yml` now contains only per-file `Metrics/*` exclusions; there
are no blanket disables in that file. Prefer refactoring over adding entries.

### Test Coverage

SimpleCov starts unconditionally in `spec/spec_helper.rb`, so coverage is
collected on every spec run (report under `coverage/`):

```bash
rake test
```

### Recorded HTTP responses (VCR)

Tests never call live sites. `spec/spec_helper.rb` configures VCR with
`record: :none`, so any request without a matching cassette raises
`VCR::Errors::UnhandledHTTPRequestError` instead of reaching the network.

Cassettes are committed under `spec/fixtures/vcr_cassettes/`. To record or
refresh them — `bin/record_vcr_cassettes` is the only live-HTTP command in the
test tooling — run:

```bash
bundle exec ruby bin/record_vcr_cassettes
```

In a spec, wrap the request with `VCR.use_cassette("cassette_name") { ... }` and
feed the recorded HTML into the scraper's `parse_response`.

## Architecture

```
lib/weekly_local_events.rb          # Entry point; defines WeeklyLocalEvents.run/config/…
lib/weekly_local_events/
├── application.rb                  # Orchestrator: scrape → aggregate → notify → Summary
├── config.rb                       # Config (YAML + ENV_ALLOWLIST; .env only via load_env_file)
├── scraper_registry.rb             # Registered scrapers; active/defaults and opt-in gating
├── source_plan.rb                  # Offline resolution of the effective source plan
├── aggregator.rb                   # Normalize prices, dedupe, date filter, sort, enrich
├── notifier.rb                     # Telegram Notifier and TelegramResponse
├── summary.rb                      # Run Summary (total, per-source tallies, events, notification)
├── notification_result.rb          # Notification outcome value object
├── event.rb, venue.rb              # Data models
├── base_scraper.rb                 # Base scraper (HTTP, retries, rate limiting)
├── anti_bot_fetcher.rb             # Bot-wall-tolerant fetch with cached-fixture fallback
├── headless_browser_fetcher.rb     # Headless-browser fetch fallback
├── archived_snapshot_fetcher.rb    # Archived (Wayback) snapshot validation/fetch
├── rate_limiter.rb, event_store.rb # Throttling; structured event persistence (Eventbrite API runner)
├── eventbrite_client.rb            # Eventbrite API v3 auth client (private token / OAuth code flow)
├── eventbrite_api_client.rb        # Rate-limited Eventbrite API v3 client
├── eventbrite_source_discovery.rb  # Public-page venue discovery + TTL cache for eventbrite_api
├── version.rb                      # Gem version
├── scrapers/                       # One scraper class per source (incl. eventbrite_api,
│                                   # eventbrite_austin, cedar_park, cedar_park_rss,
│                                   # cedar_park_calendar, visit_cedar_park)
└── utils/
    └── date_helper.rb              # DateHelper class
```

## Project Structure

```
bin/                  # Executable scripts (weekly_local_events, run,
                      # eventbrite_smoke_test, scrape_eventbrite,
                      # scraper-do512, record_vcr_cassettes)
config/               # Example YAML only — not loaded at runtime
docs/                 # Recon notes (cedar_park_recon.md, visit_cedar_park_recon.md, …)
lib/                  # Library code (see Architecture above)
spec/                 # RSpec tests (VCR cassettes under spec/fixtures/vcr_cassettes/)
.env.example          # Environment template
Gemfile               # Dependencies
Rakefile              # Task definitions (test, lint, format)
LICENSE               # MIT License
```

## License

MIT License — see [LICENSE](LICENSE) for details.

# Testing

SDLC guide to the automated test suite: how it is layered, how to run each
layer, where a new spec belongs, and the rules that keep the suite fast and
completely off the live network.

The non-negotiable property: **no spec ever makes a live HTTP request.**
WebMock disables real connections (`spec/support/webmock.rb`:
`WebMock.disable_net_connect!`, localhost excepted) and VCR is configured
with `record: :none` and
`allow_http_connections_when_no_cassette = false`
(`spec/support/vcr.rb`), so an unmatched request raises instead of silently
reaching the network — `VCR::Errors::UnhandledHTTPRequestError` for cassette
requests, `WebMock::NetConnectNotAllowedError` otherwise. Specs stub the
environment too (dummy `NOTIFICATION_CHANNEL_ID` / `TELEGRAM_BOT_TOKEN`
values, no Eventbrite credentials), so neither local runs nor CI need any
real secret.

## The pyramid

`spec/` is split into four layers by directory. Counts and timings below are
local-machine figures and will vary; they are included to show the costs are
in the seconds, not minutes.

| Split | Path | Examples | Typical time | What it covers |
|-------|------|----------|--------------|----------------|
| Unit | `spec/unit/` | 256 | ~1–3s | One class/module at a time: value objects, `Aggregator` normalization/dedupe, `Config`, `RateLimiter` with fake clock/sleeper, factories. No HTTP boundary. |
| Integration | `spec/integration/` | 723 | ~7s | Components wired together across a boundary: scrapers parsing fixture HTML/JSON with WebMock-stubbed HTTP, `Notifier`, `ScraperRegistry`, `Application` orchestration, retry/rate-limit behavior with stubbed sleep. |
| Contract | `spec/contract/` | 27 | ~1s | Recorded HTTP interactions replayed verbatim from VCR cassettes (`record: :none`, never live): recorded HTML/JSON parsed into events, and the VCR configuration itself. |
| E2E | `spec/e2e/` | 5 | ~5s | The real `bin/weekly_local_events` binary in a subprocess (via `Open3`, clean environment), network-free paths only: `--help`, argument validation, exit codes. |

```
        /  e2e  \        5 ex, subprocess, network-free paths only
       / contract \       27 ex, VCR replay (record: :none)
      / integration \     723 ex, WebMock boundary
     /     unit     \     256 ex, isolated objects, per-save gate
```

Integration is the widest layer by example count — scrapers are mostly
boundary/parsing code — but unit is still the cheapest to run and the layer
to reach for first. `rake test` (the local default and pre-merge gate) runs
unit + integration + contract and deliberately excludes the subprocess e2e
specs; `rake test:all` runs everything.

## How to run

Rake tasks (from `Rakefile`), rspec by path, and rspec by derived-metadata
tag are equivalent ways to select a split. Every spec file requires
`spec_helper` explicitly, so runs do not depend on the (gitignored, untracked)
`.rspec` file being present.

| Split | Rake task | RSpec by path | RSpec by tag |
|-------|-----------|---------------|--------------|
| Unit | `bundle exec rake test:unit` | `bundle exec rspec spec/unit` | `bundle exec rspec spec --tag type:unit` |
| Integration | `bundle exec rake test:integration` | `bundle exec rspec spec/integration` | `bundle exec rspec spec --tag type:integration` |
| Contract | `bundle exec rake test:contract` | `bundle exec rspec spec/contract` | `bundle exec rspec spec --tag type:contract` |
| E2E | `bundle exec rake test:e2e` | `bundle exec rspec spec/e2e` | `bundle exec rspec spec --tag type:e2e` |
| Unit + integration + contract | `bundle exec rake test` (also the default `rake`) | — | — |
| Everything | `bundle exec rake test:all` | `bundle exec rspec spec` | — |

The `type:<split>` tags are not written in the spec files: `spec_helper.rb`
assigns them via `define_derived_metadata` from the file path
(`/spec/unit/` → `:unit`, and so on for the other three splits). Moving a
spec file to another split directory re-tags it automatically.

Useful everyday forms:

```bash
bundle exec rspec spec/unit/weekly_local_events/aggregator_spec.rb          # one file
bundle exec rspec spec/unit/weekly_local_events/aggregator_spec.rb:42       # one example by line
bundle exec rake test:contract                                              # one split, via rake
```

Typical timings: unit ~1–3s, integration ~7s, contract ~1s, e2e ~5s,
`test:all` ~12s in total.

### Lint

`bundle exec rake lint` runs RuboCop (target Ruby 3.3, per `.rubocop.yml`);
`bundle exec rake format` applies safe autocorrections (`rubocop -a`).
RuboCop's configured scope covers the library and specs and also includes
the `script/manual/` scripts (they are among its target files — keep them
offense-free too); Markdown under `docs/` is not Ruby and is out of scope.

## Where does a new spec belong?

Ask in this order, and use the first split that fits:

1. **Does it run `bin/` in a subprocess?** → `spec/e2e/`. Only network-free
   paths may be exercised this way (help text, invalid arguments, missing
   config): the subprocess gets a clean environment (Telegram/notification
   variables scrubbed, `HOME` pointed at an empty tmpdir so no
   `~/.hermes` config is read), so anything that needs credentials or the
   network cannot work there anyway. See
   `spec/e2e/weekly_local_events/cli_binary_spec.rb` for the pattern
   (`Open3`, `REPO_ROOT`, scrubbed env, tmpdir `HOME`).
2. **Must it replay a real recorded HTTP interaction verbatim?** →
   `spec/contract/`, using `VCR.use_cassette('name')` with a cassette under
   `spec/fixtures/vcr_cassettes/`. Use this when the point is "this exact
   response body parses into these events" and the cassette is the fixture.
3. **Does it cross a boundary?** (HTTP stubbed with WebMock, several
   components interacting, a scraper fed fixture HTML through
   `parse_response`, notifier/registry/application wiring) →
   `spec/integration/`.
4. **Otherwise** (one object or module, pure logic, stubbed clock/sleeper,
   factories) → `spec/unit/`. This is the default: pick the smallest split
   that proves the behavior.

When a spec would need both a recorded cassette and broader wiring, play it
safe: keep the cassette replay assertions in contract and the wiring in
integration rather than mixing them.

## Rules

### No real sleeping

Never make a spec wait on `Kernel.sleep`. Real delays make the suite slow
and flaky, and CI pays for every second of them. The existing patterns:

- Pass `rate_limit_delay: 0` in hash configs for scrapers/fetchers whose
  retry backoff scales with the rate-limit delay (most integration scraper
  specs do this).
- Where a class forces a non-zero delay (e.g. `AclLiveScraper` forces 3.0),
  stub sleep on the instance: `allow(instance).to receive(:sleep)`.
- Prefer injected collaborators where the code offers them: fake clock and
  sleeper lambdas (`clock: -> { 0.0 }`, `sleeper: ->(seconds) {}`) as in the
  `RateLimiter` unit spec and `VisitCedarParkScraper` integration spec.
- If behavior genuinely must pass time, assert on the recorded sleep
  arguments (e.g. `have_received(:sleep).with(0.25).once`) instead of
  experiencing the wait.

### No live network, ever

- WebMock-stub every HTTP call in integration specs; cassette-replay in
  contract specs. An unstubbed request fails loudly (see above) — that
  failure is the guardrail working, not a nugget to work around by allowing
  connections.
- Refreshing cassettes is the **only** live-HTTP operation in the test
  tooling, and it is a manual command, never part of a spec run (specs use
  `record: :none`, so running them can never record):

  ```bash
  bundle exec ruby bin/record_vcr_cassettes                        # all sources
  VCR_RECORD_ONLY=cedar_park_events bundle exec ruby bin/record_vcr_cassettes
  ```

  Review the resulting cassette diff before committing: provenance headers
  (capture time, redaction policy) must be present, no tokens/cookies may be
  stored, and interstitial/Cloudflare bodies are rejected by the recorder's
  validation. See the README's VCR section for which sources are recorded.

- True live-digest verification (a real end-to-end run against live sites,
  including sending a Telegram digest) stays **manual**: use the scripts in
  `script/manual/` (`test_application.rb`, `test_run.rb`,
  `verify_application.rb`) and `bin/record_vcr_cassettes`. Nothing live runs
  in CI or in `rake test:all`.

### Fixtures and cassettes

- Fixtures live under `spec/fixtures/` (HTML/JSON/PDF inputs, plus
  `spec/fixtures/vcr_cassettes/` for cassettes). Both are committed test
  data.
- Resolve them through the shared helpers from `spec/spec_helper.rb` —
  `spec_fixture_path(*parts)` and `vcr_cassette_path(*parts)` (both built on
  `SPEC_ROOT`) — not `__dir__`-relative paths, so moving a spec between
  splits never breaks its references.
- The plural `specs/` directory no longer exists; test code lives under
  `spec/`, and prose/recon notes live under `docs/`. Manual (non-RSpec)
  verification scripts live under `script/manual/`.

## CI

`.github/workflows/ci.yml` runs on push and pull requests to `main` and
`add_bigpickle_fixes` (stacked-PR bases during the reorg; trim to `main`
once those merge), on manual `workflow_dispatch`, and on a weekly schedule
(Mondays 06:00 UTC) so cassette/contract drift surfaces even with no PR open.
A `concurrency` group cancels superseded runs for the same ref, and the
workflow requests only `contents: read`.

Each job maps 1:1 to a rake task, runs on `ubuntu-latest` with a 10-minute
timeout (generous headroom for cold caches; the suite itself is ~12s), and
uses `ruby/setup-ruby@v1` with Ruby 3.3 (matching RuboCop's
`TargetRubyVersion`; the `Gemfile` allows `>= 3.0`) and `bundler-cache: true`:

| Job | Command |
|-----|---------|
| `lint` | `bundle exec rake lint` |
| `unit` | `bundle exec rake test:unit` |
| `integration` | `bundle exec rake test:integration` |
| `contract` | `bundle exec rake test:contract` |
| `e2e` | `bundle exec rake test:e2e` |
| `ci-success` | Aggregate: needs all five jobs above, fails if any of them did not succeed, echoes success otherwise — one status check to require for merges. |

Notes:

- **No secrets.** Tests stub credentials and never touch the network, so CI
  needs no `secrets.*`, Eventbrite tokens, or Telegram tokens.
- **No committed lockfile.** `Gemfile.lock` is gitignored, so the first run
  after a `Gemfile` change resolves dependencies fresh from the `Gemfile`:
  setup-ruby's bundler cache generates a lockfile on the runner when none is
  present (and hashes it for the cache key) and installs into a
  runner-managed `vendor/bundle` path. The committed tree needs neither a
  lockfile nor a `vendor/` directory. The local `.bundle/config`
  (`BUNDLE_PATH: vendor/bundle`) is likewise gitignored and is not present
  in CI checkouts, so CI never depends on your working tree's `vendor/`.
- Because the jobs run in parallel and independently, a failure names its
  split directly (e.g. a red `contract` job with green everything else
  points at cassette drift, not at the library code).

## Coverage

SimpleCov starts unconditionally in `spec/spec_helper.rb` (skipping `/spec/`
and `/.bundle/`, grouping `lib/` as “Libraries”), so every spec run collects
coverage into `coverage/` (gitignored). Run `bundle exec rake test:all` for
the full-suite number — ~90.8% line coverage at the time of writing; narrower
runs (e.g. `test:unit` alone) report partial numbers that exclude code only
the other splits exercise.

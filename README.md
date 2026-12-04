# asterism-tutor

[Japanese](README.ja.md)

The parent's side of Family mruby's AI helper. A CRuby gem that takes requests from the
AI Helper app on a Family mruby device (P4-Nano, Tab5) over Asterism, calls an LLM, checks
the code that comes back and returns it. It runs on a parent's PC, or as a container next to
an Asterism console on a server ([docs/install.md](docs/install.md)).

> Status: a prototype (fmruby-core, doc/ai_coding). Its behaviour and its settings will change.

```
device (AI Helper app) --Asterism router--> asterism-tutor (this gem) --> the LLM's API
                                             key, knowledge bundle, checks, log, limits
```

## What a parent should know

- **The device never holds the LLM key.** The device talks to this gem only, never to the
  LLM provider. The key lives only in the environment variable `ANTHROPIC_API_KEY` of the
  process that runs the gem (never in the settings file or the log).
- **What is sent to the LLM provider**: the text the child typed, the editor's current
  document (when the child chose to send it, and for hints and fixes), the error text of the
  last run, the last few exchanges of the same device (the request in short and the answer's
  explanation), and this gem's knowledge bundle (how to write a Family mruby app, the API's
  types, a table of pitfalls, samples; nothing about the child). When the LLM looks something
  up (below), the lines it found in the Family mruby sources go to it too. The device's name (its
  Asterism node ID) and file locations are not sent, except the document's name.
- **The log**: every request, the document sent, the instructions to the LLM, the answer,
  the usage with an estimated cost and the checks' results are kept as JSONL in
  `~/.local/share/asterism-tutor/log/tutor-YYYY-MM-DD.jsonl` (in the container, the volume's
  `log/`). The gem never deletes it.
  A parent can read it (one JSON object per line; `ev` is `ask`, `llm`, `check`, `retry`,
  `edits_fallback`, `result`, `refused` and so on). With edits, `llm` and `check` say the form
  asked for (`form`: `edits` or `code`), `check` the edits in the answer and those that did not
  fit, and `result`'s `used` the edits put in, the answers whose edits did not fit and whether
  the whole document was asked for at last (`fallback`). The calls that move a document
  are recorded too, without their content, so a lost answer shows where it stopped:
  `doc_begin` and `doc_piece` on the way in (bytes, the piece's number), `fetch` for each
  `result` and `result_piece` call (the ticket, the piece's number and bytes) and `ack`; each
  with `ms`, the time the helper took to answer, and `error` when it refused.
- **The parent decides what is allowed**: the devices that may ask (`devices`), the daily
  limits on requests and cost, and whether "make" and "fix it for me" are on. The AI's role
  and rules (words a child can read, refuse anything that is not about programming, say that
  it is an AI, say so when it does not know) are in `data/rules_ja.md`; they go into the
  bundle and to the LLM with every request.
- **Where the knowledge comes from**: the gem clones the public Family mruby sources
  (fmruby-core and asterism, from GitHub) and makes the bundle from them, for the device's
  firmware version (its release tag, or `develop` for a version being developed). It fetches
  them at start and once a day; when it cannot, it goes on with what it has, and with nothing
  fetched yet, with the bundle in the gem. The LLM may also search and read those sources
  (read only, only the paths in `sources.search`, up to 4 rounds a request). This needs `git`
  and the network to GitHub; `sources.enabled = false` turns it off (the bundle in the gem,
  no look-ups).
- The AI does not operate the device. It returns an explanation and the comments or the code
  to put into the editor's document (the device puts them in, after asking and after keeping
  a backup).
- For users under 18, the LLM provider asks organizations to follow additional guidelines.
  Whether they apply as they are to a parent running this for their own child has not been
  checked. Read them before handing this out as an organization (a workshop, for example).

## Running it

Needs Ruby 3.4, docker (the tests' router) and `bundle install` (asterism 0.14, prism 1.9.0,
anthropic 1.80, tomlrb).

```sh
bundle install
cp config/tutor.toml.example tutor.toml      # write only what you change
# without an LLM (a fake one)
bundle exec exe/asterism-tutor --config tutor.toml --llm fake
# with a real LLM (Anthropic): the key goes in the environment only
ANTHROPIC_API_KEY="$(cat path/to/anthropic_api_key)" bundle exec exe/asterism-tutor --config tutor.toml --llm anthropic
```

The model and the limits can be set in the settings file (`llm.model`, `limits.*`) or by
options at start (the options win). At start it prints the model and the limits in one line.

```
bundle exec exe/asterism-tutor --config tutor.toml --llm anthropic --model claude-sonnet-5-5 --per-day 30 --cost-per-day 2
```

- The router is `network.router`. For the zenohd of the Family mruby simulation's stack it is
  `tcp/127.0.0.1:7447` (the same router the device inside the simulation sees as
  `tcp/zenohd:7447`).
- On the network it is `<node>/tutor/helper` (the default node ID is `tutor`). A device looks
  for `*/tutor/helper`.
- To join a TLS router with an Asterism console's certificate (.tar), give the .tar's path
  as `network.credentials`.
- `asterism-tutor status` says whether a running gem (the same settings) is joined to its
  router with the helper exposed: exit 0 when it is, 1 when not (the router is away, it is
  stopping), 2 when there is no fresh status (not running, hung). It reads
  `<state_dir>/status.json`, which the gem writes every 2 s; no port is opened for it.
- SIGTERM (and Ctrl-C): no new requests (a device is told the helper is stopping), the ones
  being worked on get `jobs.stop_grace_s` (8 s) to end, and what is left is failed as
  `stopped`; a device reads that from `status`, `result` and `pending` once the gem is back.
  A request left being worked on by a gem that was killed is failed the same way at the next
  start.
- What survives a restart: the records (`log_dir`), the results a device has not fetched yet
  (`<state_dir>/tickets/`, one file per request) and the day's counts and cost (read back from
  the records). The documents being sent in pieces and the conversation so far (forgotten
  after `talk.forget_min` anyway) do not.
- Inside a program that already has an Asterism connection (a console, for example):

  ```ruby
  require "tutor"
  server = Tutor::Server.new(Tutor::Config.load("tutor.toml"))
  server.attach(net)          # net: the connection from Asterism.connect; exposes the helper
  ```

## Settings (`tutor.toml`)

Every key and its default: `config/tutor.toml.example`. The options of the command go over
the environment, the environment over the file, the file over the defaults. The main ones:

| Key | Default | Meaning |
|---|---|---|
| `network.devices` | `["*"]` | The node IDs that may ask. `*` is any (for development). On a plain TCP router an ID is only a claim (it prevents mix-ups); the binding rule is the ACL of an mTLS router |
| `llm.provider` | `fake` | `fake` (for tests) or `anthropic` |
| `llm.model` | `claude-haiku-5-5` | `claude-sonnet-5-5` also works. Prices are in `llm.prices` |
| `limits.per_device_per_day` | 50 | Requests per device per day. Over it, the device gets the reason |
| `limits.cost_per_day_usd` | 1.0 | The cost of all devices per day (an estimate from the usage). Over it, the device gets the reason |
| `llm.max_tokens` | 32000 | Tokens of one answer, thinking included (a "make" answer for a new app is the whole app). The call is streamed, so a large value needs nothing else |
| `llm.timeout_s` | 300 | Seconds for one answer, its look-ups included. A call that runs out of time is counted at its most (the prompt, and `max_tokens` as output) in the daily cost |
| `limits.retries` | 2 | Times the LLM is asked again when an answer cannot be used: code that failed the checks, an empty `<code>`, or an answer cut by `max_tokens`. The request is sent again as it was (the mode, the child's text, the document), with what to avoid as a rule; the answer that failed is left out, and the explanation is about the child's document (the child never saw that answer). A cut answer is asked for again shorter (a whole document, compact) |
| `edits.enabled` | true | "Make" and "fix it for me" on a document the device sent: the LLM writes only the changes (`<edit>` blocks: lines copied from the document and the lines that take their place), the gem puts them into the document, and the device gets the whole document as before. Each edit's old lines must be found exactly once in the document as it was sent (whitespace at the end of a line and CRLF do not count); one that does not fit fails the whole answer, so nothing half changed reaches the device. The checks run on the whole result. A new app (no document, or an empty one) is still written whole; the LLM may also write the whole document when it rewrites most of it. `false`: always the whole document |
| `edits.retries` | 1 | Answers whose edits do not fit that are asked for again as edits (the failing old lines quoted); after them, or on the last answer `limits.retries` leaves, the whole document is asked for instead, and that gets at least one answer |
| `modes.make` / `modes.fix` | true | Turn "make" and "fix it for me" off. When a request is too vague to tell what to make or fix, the LLM may ask back instead of writing code; the device gets that as an answer (the explanation only) |
| `talk.turns` / `talk.forget_min` | 4 / 30 | Exchanges kept as the conversation so far, and the minutes until they are forgotten |
| `store.result_hours` | 24 | Hours a result is kept for a device that has not fetched it |
| `store.log_dir` | `~/.local/share/asterism-tutor/log` | Where the log goes |
| `store.state_dir` | `~/.local/share/asterism-tutor/state` | The results not fetched yet (`tickets/`) and `status.json` |
| `jobs.stop_grace_s` | 8 | On SIGTERM, how long the requests being worked on are waited for |
| `sources.enabled` | true | Clone the Family mruby sources and make the bundle from them (false: the bundle in the gem, no look-ups) |
| `sources.dir` | `sources` next to `store.state_dir` | Where the clones and the bundles made from them go (about 7 MB for two versions) |
| `sources.core` / `sources.asterism` | the public GitHub repositories | Where to clone from (any git URL or path) |
| `sources.branch` | `develop` | fmruby-core's ref for a firmware version with no release tag |
| `sources.search` | `sig/**/*`, `flash/app/**/*`, `lib/gems/*/mrblib/**/*`, `flash/usr/share/doc/**/*`, `doc/reference/**/*` | What the LLM may search and read (globs in fmruby-core) |
| `sources.exclude` | `flash/app/test/**/*`, `flash/app/game/mahjong/**/*` | Left out of that (and not checked out) |
| `sources.rb_max_kb` | 32 | A `.rb` file in `flash/app/` bigger than this is left out of that too (the libraries are searched whatever their size) |
| `sources.refresh_hours` | 24 | How often the sources are fetched again |
| `lookup.rounds` | 4 | Rounds of look-ups in one request (0: no tools); then the LLM answers with what it has |
| `lookup.hits` / `lookup.lines` | 30 / 120 | Lines a search returns / lines a read returns, at most |

The environment (a container's `.env`; an empty value is the same as none):

| Variable | Key |
|---|---|
| `ASTERISM_TUTOR_CONFIG` | the settings file (when `--config` is not given) |
| `ASTERISM_TUTOR_ROUTER` | `network.router` (empty: the router the credentials name) |
| `ASTERISM_TUTOR_CREDENTIALS` | `network.credentials` |
| `ASTERISM_TUTOR_NODE` | `network.node` |
| `ASTERISM_TUTOR_DEVICES` | `network.devices` (comma separated) |
| `ASTERISM_TUTOR_LLM` / `ASTERISM_TUTOR_MODEL` | `llm.provider` / `llm.model` |
| `ASTERISM_TUTOR_PER_DAY` / `ASTERISM_TUTOR_COST_PER_DAY` | `limits.per_device_per_day` / `limits.cost_per_day_usd` |
| `ASTERISM_TUTOR_LOG_DIR` / `ASTERISM_TUTOR_STATE_DIR` | `store.log_dir` / `store.state_dir` |
| `ASTERISM_TUTOR_MAKE` / `ASTERISM_TUTOR_FIX` | `modes.make` / `modes.fix` (true or false) |
| `ASTERISM_TUTOR_STOP_GRACE` | `jobs.stop_grace_s` |
| `ASTERISM_TUTOR_SOURCES` / `ASTERISM_TUTOR_SOURCES_DIR` | `sources.enabled` (true or false) / `sources.dir` |
| `ASTERISM_TUTOR_LOOKUP_ROUNDS` | `lookup.rounds` |
| `ANTHROPIC_API_KEY` | the LLM key (only here, never in a file of settings) |

A day of the limits (and of the log's files) is the local date of the process (`TZ`; the
container's default is `Asia/Tokyo`, `TUTOR_TZ` in `deploy/vps/.env`). A request that failed
only because the gem stopped (`stopped`) is not counted in the day's requests; its LLM cost is.

## What a device calls (`<node>/tutor/helper`)

Every method is `caller: :from` (the caller's node ID tells devices apart). A refusal is not
an exception but `{"error" => kind, "message" => text for the child}`.

| Method | Arguments | Returns |
|---|---|---|
| `hello(info)` | `{"fw", "lang", "host"}` | `{"ok", "modes", "piece", "doc_max", "used", "max", "name"}` |
| `doc_begin(bytes)` | the document's size in bytes | `{"doc" => id}` |
| `doc_piece(doc, i, text)` | the piece's number (from 0) and the piece (up to `piece` bytes, from hello) | `{"have" => bytes received}` |
| `ask(req)` | below | `{"ticket" => id}` |
| `status(ticket)` | | `{"state", "message"}` (`queued`, `thinking`, `checking`, `done`, `failed`, `cancelled`) |
| `result(ticket)` | | `{"kind" => "answer"/"hint"/"doc", "explain", "hints", "left_out", "doc_bytes", "pieces", "base_ver", "bundle"}`; a failure is `{"error", "message"}` |
| `result_piece(ticket, i)` | | `{"i", "text"}` (a piece of the document to put in) |
| `rebase(ticket, doc)` | `{"doc" => id}` or `{"doc_text" => document}`, and `"ver"` | `{"ticket" => new id}` (fits the hints to the document as it is now; no LLM call) |
| `cancel(ticket)` / `ack(ticket)` / `new_talk()` | | `{"ok" => true}` |
| `pending()` | | `[[ticket, state], ...]` (this device's results it has not `ack`ed) |

`req`: `{"mode" => "ask"/"hint"/"make"/"fix", "text", "doc" => id or "doc_text" => document (up to `piece` bytes), "file", "ver", "cy", "cx", "error", "fw", "lang"}`.
A fix asked for as hints is `mode: "hint"` with `error`.

## Tests

```sh
bundle exec rake test      # unit tests + end-to-end tests with a router (docker, asterism_tutor_zenohd, 127.0.0.1:17520); every LLM is fake
bundle exec rake unit      # only the ones without a router
ruby test/sender.rb --router tcp/127.0.0.1:17520 --node fmruby-test01 ask "What is a variable?"   # one request by hand (in place of a device)
ruby test/sender.rb --credentials fmruby-aaaaaa.tar ask "What is a variable?"   # the same through an mTLS router, with a console's certificate
```

## The knowledge bundle and the look-ups

Every request carries a bundle of one firmware version: the rules (`data/rules_ja.md`), how to
write an app (`data/app_guide.md`, the skill `fmrb-app-new`), the API's types (the type lines of
`sig/*.rbs` with one-line summaries), the editor's templates, the table of pitfalls
(asterism's `docs/ruby_features.md`, the app VM's "ng" and "differs" rows), the checks'
patterns (`checks.json`) and three samples. The same sources give the same bundle byte for
byte (it is the cached part of every request). `lib/tutor/bundle_maker.rb` makes it.

Where it comes from (`Tutor::Knowledge`):

1. `bundle.dir` set: the parent's own bundles (`index.json`, `<fw>/`).
2. Otherwise the sources (`Tutor::Sources`): fmruby-core at the device's version (the release
   tag of that name, or `sources.branch` when there is none) and asterism's `main`, cloned
   shallow, partial and sparse (only the bundle's paths and the search scope; no
   `components/`, no submodules) into `sources.dir`, one snapshot per ref. A refresh clones a
   changed commit beside the old one and swaps it in; a request keeps the snapshot it started
   with. Fetched at start, every `sources.refresh_hours`, and when a device asks for a version
   for the first time. The app guide is not in a public repository, so it is the gem's copy.
3. Nothing fetched (no network, GitHub down, never fetched): the snapshot on disk, and
   with none the bundle in the gem (`bundles/<fw>/`; when there is none for a device's
   version, the nearest older one, and the log gets `bundle_fallback`).

The log's `knowledge` record says which one a request used (the ref and the commits),
`sources` records each fetch (seconds, disk, or the error), and `asterism-tutor status` shows
the snapshots, when they were fetched and the last errors.

With the sources there, the LLM gets two tools: `search_source` (a string or a Ruby regular
expression, over the files in `sources.search`; "path:line: text", `lookup.hits` lines of 200
characters at most) and `read_source` (a path the search showed and a range of lines,
`lookup.lines` at most). They only read, inside that scope: a path is looked up in an index of
the regular files there (made without following symbolic links), so `..`, an absolute path or
a link cannot reach anything else, and nothing from the LLM goes to a command. Up to
`lookup.rounds` rounds a request (and with less than a third of `llm.timeout_s` left, no more);
then it answers with what it found. The rules for them (`data/tools_ja.md`): answer at once when
the bundle is enough; use only what the types or the samples and guides use; do not show what
was read to the child. Each round is in the log (`llm` with `round` and `tool_calls`, `tool`
with what was searched or read and what came back) and its cost counts in the daily limit;
`result` has the request's rounds, calls, tokens and cost (`used`).

The bundle in the gem is made from a family-mruby checkout (it refreshes `data/app_guide.md`
from the checkout's skill too):

```sh
ruby tools/make_bundle.rb --root /path/to/family-mruby     # bundles/3.1.0/ and bundles/index.json
```

The rules and the bundle's documents are in Japanese (the AI Helper's users are children
who read Japanese).

## On a server

`deploy/vps/` runs the gem as a container (image `ghcr.io/ruby-asterism/asterism-tutor`,
built for each tag `v<version>` by `.github/workflows/image.yml`) next to an Asterism
console, with a certificate of its own and the devices allowed by a role of the console's
router. The steps: [docs/install.md](docs/install.md).

## Not checked yet

- Whether an app it made really runs on the device (the checks are the syntax and the
  spellings in the table of pitfalls; no type diagnosis, and nothing is run).
- The checks' table of pitfall names looks at the names of calls, so a method of the same
  name in the child's own class can match by mistake (the ones `def`ined in the same document
  are left out).
- Whether the provider's guidelines for users under 18 apply to this use.

## License

MIT (`LICENSE`).

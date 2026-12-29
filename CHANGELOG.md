# Changelog

## 0.4.2

- What the LLM is told about `Regexp` follows the device's firmware version: from 3.7.0 it is
  there (the rules say how to use it, and the check lets it through), before that it is not.
  The text for an older device is the same as before, byte for byte.
- A bundle on disk is made again when the gem's own part of it changed (the rules, the app
  guide, the maker). It was made again only when a source repository had a new commit.

## 0.4.1

- The piece of a document in one call (`store.piece`, given to the device in `hello`) is 1536
  bytes by default (was 8192), both ways: the document a device sends (`doc_piece`, and
  `doc_text` inline) and the answer it fetches (`result_piece`). A piece and its call then fit
  in one zenoh batch of the device (2048 bytes), so a slow path to the device has less to carry
  in each call before the device's 6 s limit. A 10 KB document is 7 calls instead of 2. The
  device takes any size it is given (up to 8192); its calls and the answers are unchanged.
  `ASTERISM_TUTOR_PIECE` sets it; it is held between 256 and 8192.
- The calls that move a document are recorded (without content): `doc_begin`, `doc_piece`,
  `fetch` (`call` `result` or `result_piece`: the ticket, the piece's number, its bytes and how
  many there are) and `ack`, each with `ms` (the time the helper took) and `error` when it
  refused. A lost answer shows where it stopped.

## 0.4.0

- "Make" and "fix it for me" on a document the device sent: the LLM writes only the changes,
  as `<edit>` blocks (the lines copied from the document in `<old>`, the lines that take their
  place in `<new>`), and the gem puts them into the document. The device still gets the whole
  document; what it calls and what it receives are unchanged. A small request on a large app
  is a small answer (fewer output tokens, less time, no answer cut by `max_tokens`).
- The edits are applied strictly: every `<old>` is matched against the document as it was sent
  and must be found there exactly once (whitespace at the end of a line and CRLF do not count;
  old lines copied with the prompt's line numbers are read without them), and no two edits may
  share a line. One that does not fit fails the whole answer. The checks (syntax, the device's
  Ruby, the app class, the `#---fmrb` comment) run on the whole result, as before.
- An answer whose edits do not fit is asked for again (the request restated, the failing old
  lines quoted), `edits.retries` times (1); then the whole document is asked for, and it gets at
  least one answer even when `limits.retries` is used up.
- A new app (no document, or an empty one) is still written whole, and the LLM may write the
  whole document in `<code>` when it rewrites most of it. "Hint" and "ask" are unchanged.
  `edits.enabled = false` asks for the whole document always.
- The records: `llm`, `check` and `retry` say the form asked for (`form`), `check` the edits and
  those that did not fit, `edits_fallback` when the whole document is asked for, and `result`'s
  `used` the edits put in, `edit_fails` and `fallback`.
- `rules_ja.md` (and the bundle in the gem) tells the LLM about `<edit>`.
- A "make" or "fix" answer that only asks back (or declines), with no `<code>` and no `<edit>`
  tag at all, goes to the device as an answer (kind `answer`, the explanation only), as in
  "ask"; it is not a failed check and is not asked again. The LLM is told to write the code
  whenever the request is clear (a small app for a slightly vague one) and to ask back only
  when it cannot tell what to make or fix (0.3.3 forbade asking back). The records say
  `asked_back`. An answer with an empty or unclosed `<code>` is still asked again.

## 0.3.3

- `llm.max_tokens` is 32000 (was 8000) and `llm.timeout_s` 300 (was 120). A "make" answer
  holds the whole app, and the thinking counts too: apps of 5-6 KB were cut at 8000. The
  call to the LLM is streamed (the SDK refuses a plain call whose `max_tokens` may take over
  10 minutes); `llm.timeout_s` is still the time of the whole answer. A call that runs out of
  time is counted at its most (the prompt, and `max_tokens` as output) in the daily cost.
- An answer cut by `max_tokens` is never used. It is asked for again shorter: the whole
  document, compact (short `# AI:` comments, no features nobody asked for).
- Asking again keeps the child's request. The answer that failed is left out, and the request
  is sent again as it was (the mode, the child's text, the document), with what to avoid as a
  rule (the lines that failed the checks are quoted). The explanation is about the change to
  the child's document; it no longer talks about "the previous answer", which the child never
  saw. After look-ups, what was found stays.
- "Make" and "fix it for me" ask for `<code>` every time: a vague request gets a small app and
  a word on how to ask next, not a question back (each of those cost an answer asked again).
- The log has a `retry` record with the request sent again; a `check` record says `cut`.

## 0.3.2

- The check for iterators without a block (the device has no Enumerator) no longer flags
  `each` with arguments: `conn.each("*/talk_board/board")` (Asterism::Connection#each,
  which returns an Array) was reported as a pitfall and made the LLM answer again. A call
  with arguments is flagged only for the iterators that take them (`upto`, `downto`, `step`,
  `each_with_object`, `with_index`, `each_line`).

## 0.3.1

- `search_source` reads its pattern as a regular expression first and, when it is not a valid
  one or finds nothing as one, as plain text. The LLM had to say `regexp: true` and did not
  always, so `a|b|c` found nothing and a round of look-ups was lost. `regexp: false` still
  means plain text only.
- The Japanese README and the texts the LLM reads call the knowledge bundle "バンドル"
  (they said "束"). The bundle in the gem is made again with them.

## 0.3.0

The knowledge comes from the Family mruby sources, and the LLM can look things up.

- The gem clones fmruby-core and asterism from their public repositories (shallow, partial,
  sparse: only the bundle's paths and the search scope; no `components/`, no submodules) and
  makes each request's bundle from them (`Tutor::Sources`, `Tutor::BundleMaker`). The device's
  firmware version picks fmruby-core's ref: the release tag of that name, else `develop`.
  One snapshot per ref in `sources.dir`; a changed commit is cloned beside the old one and
  swapped in, and a request keeps the snapshot it started with. Fetched at start, once a day
  (`sources.refresh_hours`) and when a version is asked for the first time. When the fetch
  fails, the snapshot on disk; with none, the bundle in the gem (kept, made again from
  develop with the picture API and the types of Asterism for apps). The same sources give the same bundle byte for byte.
- The app guide (the skill `fmrb-app-new`) is not in a public repository: the gem keeps a copy
  in `data/app_guide.md`, which `tools/make_bundle.rb` refreshes from a local checkout.
- Two tools for the LLM, read only: `search_source` and `read_source`, over `sources.search`
  (sig, flash/app, the mrblib of lib/gems, the device's guides, doc/reference) minus
  `sources.exclude` (flash/app/test, the mahjong app) and the apps (`.rb` files in
  `flash/app/`) over `sources.rb_max_kb` (32); the libraries are searched whatever their size. Paths are looked up in an index made without following links, so nothing outside can
  be read; the search runs in Ruby. Up to `lookup.rounds` (4) rounds a request, then it
  answers with what it has; no new look-up with less than a third of `llm.timeout_s` left
  (the time limit is now for one answer with its look-ups). Their rules are
  `data/tools_ja.md`. The fake LLM can call them (`[[search ...]]`, `[[read ...]]`,
  `[[lookup_loop]]`).
- The log: `knowledge` (the bundle a request used), `sources` (each fetch), `tool` (each look-up),
  `llm` with `round` and `tool_calls`, `result` with `used` (rounds, calls, tokens, cost); every
  round's cost counts in the daily limit. `asterism-tutor status` shows the snapshots and the
  last errors.
- Settings: `[sources]` and `[lookup]`; `ASTERISM_TUTOR_SOURCES`, `ASTERISM_TUTOR_SOURCES_DIR`,
  `ASTERISM_TUTOR_LOOKUP_ROUNDS`. An LLM call that times out is the error `timeout`.
- The image has git and a volume `sources` (`/sources`).
- The comment at the head of an app that says its name and its window's size (`#---fmrb` to
  `#---`, which the device reads) is no longer left to the LLM alone. It left it out of new
  apps at times, and dropped it as an unneeded comment when asked to fix one. The rules and
  the make/fix prompts now say what it is and that it stays; the check reads it the way the
  device does (the first 512 bytes, before the first line of code, closed). Fix: when the
  document had one and the answer has none, the document's own is put back with no question
  to the LLM. Make: the LLM is asked again, and after the last retry the old document's or
  a default one (the class's name, 200x140) is put in. A fix to a document that never had
  one is left alone.

## 0.2.2

- The Japanese messages a device shows call the gem "AI ホスト" (the stop and stopping messages; the device's own text says the same from Family mruby develop of 2026-11-20).
- `deploy/vps/update.sh`: the status it asks the running container for reads no input, so it does not wait on the terminal (seen once with `sudo-rs` on Ubuntu 26.04 over ssh; the cause is not pinned down).

## 0.2.1

- Ruby 3.4.13 in the image (`ruby:3.4.13-slim`), for the Regexp and String case conversion fixes of 2026-11-18 (heap overflows, a double free and out-of-bounds reads in 3.4.0-3.4.12).
  No change in the gem.

## 0.2.0

Runs as a container next to an Asterism console (docs/install.md).

- Every main setting can come from the environment (`ASTERISM_TUTOR_*`; options over the
  environment over the file over the defaults), so a `.env` is enough.
- The results a device has not fetched yet are kept on disk (`store.state_dir`, one file per
  request) and survive a restart; the day's counts and cost were already read back from the
  records.
- `asterism-tutor status`: whether the running gem is joined to its router with the helper
  exposed (for a healthcheck; it reads `status.json`, no port).
- SIGTERM: no new requests, the ones being worked on get `jobs.stop_grace_s` (8 s), the rest
  are failed as `stopped` (also at the next start, for a gem that was killed). A request
  during the stop gets the error `stopping`. A request failed as `stopped` is not counted in
  the device's requests of the day (the LLM cost it already made is).
- The container's day (the limits and the records' files) is Japan's by default
  (`TUTOR_TZ=Asia/Tokyo`).
- docs/install.md: the browser build's users, with the role `tutor` given per user (Asterism
  console 0.4.2 or later).
- `deploy/vps/`: the Dockerfile, the compose files, `env.example`, `update.sh`; the image
  `ghcr.io/ruby-asterism/asterism-tutor` built for each tag `v<version>` (amd64).
- `test/sender.rb --credentials` calls through an mTLS router with a console's certificate;
  its application is `ai_helper`, the device's.
- The repository is public: `LICENSE` (MIT), `README.md` in English with the Japanese one
  as `README.ja.md`.

## 0.1.0

The prototype: the helper object (`<node>/tutor/helper`), the fake and Anthropic LLMs, the
knowledge bundle for firmware 3.1.0, the checks (Prism and the table of pitfalls), the daily
limits, the JSONL log, options for the model and the limits.

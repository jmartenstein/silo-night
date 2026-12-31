# Drop-down Optimization: Performance & Relevance

This document tracks the performance and relevance bottlenecks in the "Show Add" search drop-down (`GET /api/v1/search` and `public/javascript/default.js`), the status of original proposals, newly identified latency bottlenecks, and the recommended implementation roadmap.

---

## Original Proposals — Current Status

### 1. "Local First" Search Strategy — ⚠️ Partially Resolved (issue #69)

**Implemented:** `MetadataService#search_shows` queries local shows via `Show.where(Sequel.ilike(:name, "%#{title}%")).limit(5)`, maps them to the unified suggestion format, and deduplicates incoming TMDB/TVMaze results against them.

**Remaining Gaps:**
- **Zero latency benefit today:** Local SQLite queries (~1–2 ms) still block inside the same HTTP request while `MetadataService#search_shows` waits for both TMDB and TVMaze to finish. Users see a blank drop-down until external APIs respond.
- **Lazy metadata lookups:** Each local `Show` reads `year`, `genres`, `poster_path`, and `runtime` without eager-loading `:metadata`.
- **Unpopulated `external_ids`:** Local matches currently return `{ tmdb_id: nil, tvmaze_id: nil }` instead of reading IDs from `show.metadata`.

**Follow-up:** Tracked in **#103** (progressive local-first split).

---

### 2. Popularity-based Relevance Filtering — ⚠️ Mostly Resolved (issue #70)

**Implemented:** `MetadataService#search_shows` filters TMDB results to `popularity > 5.0` and TVMaze results to `weight > 30`, removing low-interest/obscure titles.

**Remaining Gap:**
- **No merged popularity sorting:** Results are currently appended in fixed order (`local → TVMaze → TMDB`) rather than sorted by popularity/relevance across providers.

**Follow-up:** Sorting remote results by relevance/popularity is folded into **#103**.

---

### 3. Persistent Search Cache — 🔲 Open (issue #71)

**Status:** Not yet implemented (no `search_caches` migration in `db/migrations/` and no caching layer in `MetadataService#search_shows`).

**Architectural Note:** A database cache eliminates external calls for repeated *exact* queries across sessions and protects API rate limits, **but it does not solve cold typing latency** because intermediate prefixes (`"the b"` → `"the be"` → `"the bear"`) are cache misses. When implemented (after #103), it should cache **remote** results only so newly added local shows are never hidden by stale cache rows.

---

## Newly Identified Latency Bottlenecks

Code review of `lib/metadata_service.rb`, `lib/services/search.rb`, `lib/api_client.rb`, and `public/javascript/default.js` identified three additional high-impact bottlenecks not covered in the original proposals:

1. **Sequential external search calls + no HTTP reuse or timeouts (#102):**
   - While issue #83 parallelized `MetadataService#get_show_metadata`, `MetadataService#search_shows` still executes TMDB and TVMaze searches **sequentially** (`T(TMDB) + T(TVMaze)` instead of `max(...)`).
   - `Services::Search.search` creates a fresh `MetadataService` and fresh `Faraday` connections on every request, paying TCP + TLS handshake overhead twice per keystroke.
   - `ApiClient` sets no HTTP `timeout`/`open_timeout` and synchronously sleeps `1s + 2s + 4s` (`MAX_RETRIES = 3`) on 429/5xx/connection errors—allowing a single slow or rate-limited provider to stall a live typeahead request for 7–60+ seconds.

2. **Blocking local vs. remote delivery (#103):**
   - Combining local SQLite lookups and external API fetches into a single response holds instant local results hostage behind remote network latency.

3. **Frontend fetch hygiene and lack of client-side caching (#101):**
   - `public/javascript/default.js` does not cancel in-flight fetches (`AbortController`), allowing slower earlier responses to overwrite newer keystrokes.
   - There is no in-memory query cache, so backspacing or re-typing re-triggers the full server search waterfall.
   - Remote searches fire on 2-character queries (`query.length >= 2`), and the UI displays no loading indicator while waiting on the network.

---

## Recommended Implementation Order

| Priority | Issue | Layer | Why This Order |
| :--- | :--- | :--- | :--- |
| **1** | **#102** — Parallelize `MetadataService#search_shows`, reuse HTTP connections, add fast search timeouts | Backend | Lowest risk (no API contract or UI changes) and immediate ~40–50% drop in cold-search latency plus protection against multi-second upstream hangs. Every subsequent improvement benefits from a fast remote path. |
| **2** | **#101** — Add `AbortController`, client-side query cache, prefix filtering, and loading states in `default.js` | Frontend | Pure frontend win (can be worked in parallel with #102). Fixes out-of-order race conditions, cuts redundant typing/backspace traffic by ~50–70%, and lays clean cancellation/caching groundwork before introducing two-phase fetches. |
| **3** | **#103** — Split local (`scope=local`) and remote (`scope=remote`) search phases + popularity sorting | Backend + Frontend | Builds cleanly on #102 and #101. Unlocks <20 ms time-to-first-result for known shows, fixes the local `:metadata` N+1, and completes relevance sorting on remote results. |
| **4** | **#71** — Implement Persistent Search Cache (`search_caches`) | Backend + DB | Best tackled once #103 splits local and remote search so the table caches remote results cleanly (without hiding newly added local shows or requiring cache-schema rework). Provides cross-session speedups and rate-limit resilience. |

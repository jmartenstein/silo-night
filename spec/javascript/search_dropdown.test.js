'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const DEFAULT_JS_PATH = path.resolve(__dirname, '../../public/javascript/default.js');
const searchModule = require(DEFAULT_JS_PATH);

function createDeferred() {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

function createFakeTimers() {
  let nextId = 1;
  const tasks = new Map();

  return {
    setTimeoutFn(fn, delay) {
      const id = nextId++;
      tasks.set(id, { fn, delay });
      return id;
    },
    clearTimeoutFn(id) {
      tasks.delete(id);
    },
    flushAll() {
      const pending = Array.from(tasks.entries());
      tasks.clear();
      for (const [, task] of pending) {
        task.fn();
      }
    },
    pendingCount() {
      return tasks.size;
    }
  };
}

function createMockElements() {
  return {
    searchInput: { value: '', oninput: null },
    suggestionsDiv: {
      innerHTML: '',
      contains: () => false
    }
  };
}

function jsonResponse(data, { ok = true, status = 200 } = {}) {
  return {
    ok,
    status,
    statusText: ok ? 'OK' : 'Internal Server Error',
    async json() {
      return data;
    }
  };
}

function createAbortError() {
  const err = new Error('The operation was aborted.');
  err.name = 'AbortError';
  return err;
}

async function flushMicrotasks() {
  for (let i = 0; i < 6; i += 1) {
    await Promise.resolve();
  }
}

test('exports search helpers for unit testing without browser globals', () => {
  assert.equal(typeof searchModule.normalizeQuery, 'function');
  assert.equal(typeof searchModule.filterSuggestionsByQuery, 'function');
  assert.equal(typeof searchModule.createQueryCache, 'function');
  assert.equal(typeof searchModule.createSearchController, 'function');
  assert.equal(typeof searchModule.renderSuggestionsHtml, 'function');
  assert.equal(searchModule.MIN_REMOTE_QUERY_LENGTH, 3);
});

test('normalizeQuery trims whitespace and lowercases input', () => {
  assert.equal(searchModule.normalizeQuery('  The Bear  '), 'the bear');
  assert.equal(searchModule.normalizeQuery('SILO'), 'silo');
  assert.equal(searchModule.normalizeQuery('   '), '');
  assert.equal(searchModule.normalizeQuery(null), '');
  assert.equal(searchModule.normalizeQuery(undefined), '');
});

test('filterSuggestionsByQuery performs case-insensitive substring matching', () => {
  const shows = [
    { name: 'The Bear', year: 2022, genres: ['Drama'] },
    { name: 'The Wire', year: 2002, genres: ['Crime'] },
    { name: 'The Expanse', year: 2015, genres: ['Sci-Fi'] },
    { name: 'Bear Grylls', year: 2006, genres: ['Reality'] }
  ];

  const filtered = searchModule.filterSuggestionsByQuery(shows, '  THE B  ');
  assert.deepEqual(filtered.map(s => s.name), ['The Bear']);

  const bearMatches = searchModule.filterSuggestionsByQuery(shows, 'bear');
  assert.deepEqual(bearMatches.map(s => s.name), ['The Bear', 'Bear Grylls']);
});

test('createQueryCache normalizes keys, evicts LRU entries, expires TTL, and finds longest prefix', () => {
  let currentTime = 1000;
  const cache = searchModule.createQueryCache({
    maxEntries: 3,
    ttlMs: 5000,
    now: () => currentTime
  });

  cache.set('  The  ', [{ name: 'The Bear' }, { name: 'The Wire' }]);
  cache.set('the b', [{ name: 'The Bear' }]);
  cache.set('silo', [{ name: 'Silo' }]);

  // Normalized exact lookup
  assert.deepEqual(cache.get('THE'), [{ name: 'The Bear' }, { name: 'The Wire' }]);
  // Accessing 'the' refreshed its recency, so 'the b' is now least-recently-used.
  cache.set('severance', [{ name: 'Severance' }]);
  assert.equal(cache.size(), 3);
  assert.equal(cache.get('the b'), undefined);
  assert.ok(cache.get('the'));
  assert.ok(cache.get('silo'));
  assert.ok(cache.get('severance'));

  // Longest prefix match
  cache.set('the be', [{ name: 'The Bear' }]);
  const prefixMatch = cache.findPrefixMatch('The Bear');
  assert.ok(prefixMatch);
  assert.equal(prefixMatch.key, 'the be');
  assert.deepEqual(prefixMatch.results, [{ name: 'The Bear' }]);

  // TTL expiration
  currentTime += 6000;
  assert.equal(cache.get('the be'), undefined);
  assert.equal(cache.findPrefixMatch('the bear'), null);
});

test('enforces 3-character trimmed minimum before firing remote search', async () => {
  const { searchInput, suggestionsDiv } = createMockElements();
  const timers = createFakeTimers();
  const fetchCalls = [];

  const controller = searchModule.createSearchController({
    searchInput,
    suggestionsDiv,
    fetchFn: (url, opts) => {
      fetchCalls.push({ url, opts });
      return Promise.resolve(jsonResponse([{ name: 'Silo', year: 2023, genres: ['Sci-Fi'] }]));
    },
    setTimeoutFn: timers.setTimeoutFn,
    clearTimeoutFn: timers.clearTimeoutFn
  });

  for (const shortQuery of ['', '   ', 's', 'si', '  si  ']) {
    controller.handleInput(shortQuery);
    timers.flushAll();
    await flushMicrotasks();
    assert.equal(fetchCalls.length, 0, `should not fetch for "${shortQuery}"`);
    assert.equal(suggestionsDiv.innerHTML, '');
  }

  controller.handleInput('  sil  ');
  timers.flushAll();
  await flushMicrotasks();

  assert.equal(fetchCalls.length, 1);
  assert.equal(fetchCalls[0].url, '/api/v1/search?q=sil');
  assert.match(suggestionsDiv.innerHTML, /Silo/);
});

test('renders loading state while cold query is pending and "No shows found" for empty results', async () => {
  const { searchInput, suggestionsDiv } = createMockElements();
  const timers = createFakeTimers();
  const deferred = createDeferred();

  const controller = searchModule.createSearchController({
    searchInput,
    suggestionsDiv,
    fetchFn: () => deferred.promise,
    setTimeoutFn: timers.setTimeoutFn,
    clearTimeoutFn: timers.clearTimeoutFn
  });

  controller.handleInput('nonexistent-show-12345');
  assert.match(suggestionsDiv.innerHTML, /suggestion-loading/);
  assert.match(suggestionsDiv.innerHTML, /Searching/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /No shows found/);

  timers.flushAll();
  assert.match(suggestionsDiv.innerHTML, /suggestion-loading/);

  deferred.resolve(jsonResponse([]));
  await flushMicrotasks();

  assert.match(suggestionsDiv.innerHTML, /suggestion-empty/);
  assert.match(suggestionsDiv.innerHTML, /No shows found/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /suggestion-loading/);
  assert.deepEqual(controller.getCurrentSuggestions(), []);
});

test('aborts in-flight fetch via AbortController when query changes or clears and ignores AbortError', async () => {
  const { searchInput, suggestionsDiv } = createMockElements();
  const timers = createFakeTimers();
  const requests = [];

  const controller = searchModule.createSearchController({
    searchInput,
    suggestionsDiv,
    fetchFn: (url, opts) => {
      const deferred = createDeferred();
      const record = { url, signal: opts.signal, deferred };
      opts.signal.addEventListener('abort', () => {
        deferred.reject(createAbortError());
      });
      requests.push(record);
      return deferred.promise;
    },
    setTimeoutFn: timers.setTimeoutFn,
    clearTimeoutFn: timers.clearTimeoutFn
  });

  // Start first request
  controller.handleInput('the');
  timers.flushAll();
  assert.equal(requests.length, 1);
  assert.equal(requests[0].signal.aborted, false);

  // Change query while first request is still in flight -> must abort first request
  controller.handleInput('the bear');
  assert.equal(requests[0].signal.aborted, true);

  timers.flushAll();
  assert.equal(requests.length, 2);
  assert.equal(requests[1].signal.aborted, false);

  requests[1].deferred.resolve(jsonResponse([{ name: 'The Bear', year: 2022, genres: ['Drama'] }]));
  await flushMicrotasks();

  assert.match(suggestionsDiv.innerHTML, /The Bear/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /suggestion-loading/);

  // Start a third request, then clear input -> must abort and clear dropdown
  controller.handleInput('severance');
  timers.flushAll();
  assert.equal(requests.length, 3);
  assert.equal(requests[2].signal.aborted, false);

  controller.handleInput('se');
  assert.equal(requests[2].signal.aborted, true);
  await flushMicrotasks();
  assert.equal(suggestionsDiv.innerHTML, '');
});

test('prevents out-of-order stale responses from overwriting newer results even if fetch ignores abort', async () => {
  const { searchInput, suggestionsDiv } = createMockElements();
  const timers = createFakeTimers();
  const requests = [];

  const controller = searchModule.createSearchController({
    searchInput,
    suggestionsDiv,
    fetchFn: (url, opts) => {
      const deferred = createDeferred();
      // Intentionally do NOT reject on opts.signal abort to verify stale-response guard
      requests.push({ url, signal: opts.signal, deferred });
      return deferred.promise;
    },
    setTimeoutFn: timers.setTimeoutFn,
    clearTimeoutFn: timers.clearTimeoutFn
  });

  controller.handleInput('the');
  timers.flushAll();

  controller.handleInput('the bear');
  timers.flushAll();

  assert.equal(requests.length, 2);
  assert.equal(requests[0].signal.aborted, true);

  // Newer request resolves first
  requests[1].deferred.resolve(jsonResponse([{ name: 'The Bear', year: 2022, genres: ['Drama'] }]));
  await flushMicrotasks();
  assert.match(suggestionsDiv.innerHTML, /The Bear/);

  // Older stale request resolves later
  requests[0].deferred.resolve(jsonResponse([{ name: 'The Wire', year: 2002, genres: ['Crime'] }]));
  await flushMicrotasks();

  assert.match(suggestionsDiv.innerHTML, /The Bear/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /The Wire/);
  assert.deepEqual(controller.getCurrentSuggestions().map(s => s.name), ['The Bear']);
});

test('serves repeat and backspaced queries immediately from normalized in-memory cache with zero network calls', async () => {
  const { searchInput, suggestionsDiv } = createMockElements();
  const timers = createFakeTimers();
  const fetchCalls = [];

  const responses = {
    '/api/v1/search?q=the': [
      { name: 'The Bear', year: 2022, genres: ['Drama'] },
      { name: 'The Wire', year: 2002, genres: ['Crime'] }
    ],
    '/api/v1/search?q=the%20bear': [
      { name: 'The Bear', year: 2022, genres: ['Drama'] }
    ],
    '/api/v1/search?q=zzz': []
  };

  const controller = searchModule.createSearchController({
    searchInput,
    suggestionsDiv,
    fetchFn: (url) => {
      fetchCalls.push(url);
      return Promise.resolve(jsonResponse(responses[url] || []));
    },
    setTimeoutFn: timers.setTimeoutFn,
    clearTimeoutFn: timers.clearTimeoutFn
  });

  // Fetch "the"
  controller.handleInput('the');
  timers.flushAll();
  await flushMicrotasks();
  assert.equal(fetchCalls.length, 1);

  // Fetch "the bear"
  controller.handleInput('the bear');
  timers.flushAll();
  await flushMicrotasks();
  assert.equal(fetchCalls.length, 2);

  // Backspace to "the" -> instant cache hit, zero timers/fetches
  controller.handleInput('the');
  assert.equal(timers.pendingCount(), 0);
  assert.equal(fetchCalls.length, 2);
  assert.match(suggestionsDiv.innerHTML, /The Bear/);
  assert.match(suggestionsDiv.innerHTML, /The Wire/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /suggestion-loading/);

  // Re-type with different casing and whitespace -> instant cache hit
  controller.handleInput('  THE BEAR  ');
  assert.equal(timers.pendingCount(), 0);
  assert.equal(fetchCalls.length, 2);
  assert.match(suggestionsDiv.innerHTML, /The Bear/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /The Wire/);

  // Empty results are not cached so transient upstream timeouts do not poison retries
  controller.handleInput('zzz');
  timers.flushAll();
  await flushMicrotasks();
  assert.equal(fetchCalls.length, 3);
  assert.match(suggestionsDiv.innerHTML, /No shows found/);

  controller.handleInput('the');
  controller.handleInput('ZZZ');
  assert.equal(timers.pendingCount(), 1);
  timers.flushAll();
  await flushMicrotasks();
  assert.equal(fetchCalls.length, 4);
  assert.match(suggestionsDiv.innerHTML, /No shows found/);
});

test('immediately narrows cached prefix results while refined query is in flight', async () => {
  const { searchInput, suggestionsDiv } = createMockElements();
  const timers = createFakeTimers();
  const selected = [];
  const pendingFetches = [];

  const controller = searchModule.createSearchController({
    searchInput,
    suggestionsDiv,
    fetchFn: (url) => {
      const deferred = createDeferred();
      pendingFetches.push({ url, deferred });
      return deferred.promise;
    },
    onSelectSuggestion: (s) => selected.push(s),
    setTimeoutFn: timers.setTimeoutFn,
    clearTimeoutFn: timers.clearTimeoutFn
  });

  // Prime cache with "the"
  controller.handleInput('the');
  timers.flushAll();
  pendingFetches[0].deferred.resolve(jsonResponse([
    { name: 'The Bear', year: 2022, genres: ['Drama'] },
    { name: 'The Wire', year: 2002, genres: ['Crime'] },
    { name: 'The Expanse', year: 2015, genres: ['Sci-Fi'] }
  ]));
  await flushMicrotasks();

  // Refine query to "the b" -> immediately narrows cached results before debounce or network
  controller.handleInput('the b');
  assert.match(suggestionsDiv.innerHTML, /The Bear/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /The Wire/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /The Expanse/);
  assert.match(suggestionsDiv.innerHTML, /suggestion-loading/);
  assert.deepEqual(controller.getCurrentSuggestions().map(s => s.name), ['The Bear']);

  // Remote fetch fires after debounce and replaces with fresh server results
  timers.flushAll();
  assert.equal(pendingFetches.length, 2);
  assert.equal(pendingFetches[1].url, '/api/v1/search?q=the%20b');

  pendingFetches[1].deferred.resolve(jsonResponse([
    { name: 'The Bear', year: 2022, genres: ['Drama'] },
    { name: 'The Boys', year: 2019, genres: ['Action'] }
  ]));
  await flushMicrotasks();

  assert.match(suggestionsDiv.innerHTML, /The Bear/);
  assert.match(suggestionsDiv.innerHTML, /The Boys/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /suggestion-loading/);

  // Refined query with zero local prefix matches shows loading, not premature empty state
  controller.handleInput('the z');
  assert.match(suggestionsDiv.innerHTML, /suggestion-loading/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /No shows found/);

  timers.flushAll();
  pendingFetches[2].deferred.resolve(jsonResponse([]));
  await flushMicrotasks();

  assert.match(suggestionsDiv.innerHTML, /No shows found/);
  assert.doesNotMatch(suggestionsDiv.innerHTML, /suggestion-loading/);

  // Selecting an instant prefix-filtered suggestion cancels pending fetch and invokes callback
  controller.handleInput('the bo');
  assert.deepEqual(controller.getCurrentSuggestions().map(s => s.name), ['The Boys']);
  assert.equal(timers.pendingCount(), 1);

  controller.selectSuggestion(0);
  assert.equal(timers.pendingCount(), 0);
  assert.equal(suggestionsDiv.innerHTML, '');
  assert.equal(searchInput.value, 'The Boys');
  assert.equal(selected.length, 1);
  assert.equal(selected[0].name, 'The Boys');
});

test('handles HTTP/network errors without caching failures or sticking in loading state', async () => {
  const { searchInput, suggestionsDiv } = createMockElements();
  const timers = createFakeTimers();
  let attempt = 0;

  const controller = searchModule.createSearchController({
    searchInput,
    suggestionsDiv,
    fetchFn: () => {
      attempt += 1;
      if (attempt === 1) {
        return Promise.resolve(jsonResponse({ error: 'boom' }, { ok: false, status: 500 }));
      }
      return Promise.resolve(jsonResponse([{ name: 'Silo', year: 2023, genres: ['Sci-Fi'] }]));
    },
    setTimeoutFn: timers.setTimeoutFn,
    clearTimeoutFn: timers.clearTimeoutFn
  });

  controller.handleInput('silo');
  timers.flushAll();
  await flushMicrotasks();

  assert.doesNotMatch(suggestionsDiv.innerHTML, /suggestion-loading/);
  assert.equal(controller.cache.get('silo'), undefined);

  // Subsequent search should retry and succeed
  controller.handleInput('silo');
  timers.flushAll();
  await flushMicrotasks();

  assert.equal(attempt, 2);
  assert.match(suggestionsDiv.innerHTML, /Silo/);
});

test('coalesces rapid consecutive keystrokes within debounce window into a single fetch', async () => {
  const { searchInput, suggestionsDiv } = createMockElements();
  const timers = createFakeTimers();
  const fetchCalls = [];

  const controller = searchModule.createSearchController({
    searchInput,
    suggestionsDiv,
    fetchFn: (url) => {
      fetchCalls.push(url);
      return Promise.resolve(jsonResponse([{ name: 'The Bear', year: 2022, genres: ['Drama'] }]));
    },
    setTimeoutFn: timers.setTimeoutFn,
    clearTimeoutFn: timers.clearTimeoutFn
  });

  controller.handleInput('the');
  controller.handleInput('the b');
  controller.handleInput('the be');
  controller.handleInput('the bear');
  assert.equal(timers.pendingCount(), 1);

  timers.flushAll();
  await flushMicrotasks();

  assert.deepEqual(fetchCalls, ['/api/v1/search?q=the%20bear']);
  assert.match(suggestionsDiv.innerHTML, /The Bear/);
});

test('renderSuggestionsHtml escapes HTML special characters and applies metadata fallbacks', () => {
  const html = searchModule.renderSuggestionsHtml([
    { name: 'Law & Order: <SVU>', year: null, genres: [], poster_path: '/img/a"b.jpg' }
  ]);

  assert.match(html, /Law &amp; Order: &lt;SVU&gt;/);
  assert.match(html, /N\/A &bull; No genres/);
  assert.match(html, /src="\/img\/a&quot;b\.jpg"/);
  assert.match(html, /onclick="selectSuggestion\(0\)"/);
});

test('loads cleanly as a classic browser script, wires DOM handlers, and cancels search on outside click', () => {
  const code = fs.readFileSync(DEFAULT_JS_PATH, 'utf8');
  const appendedStyles = [];
  const searchInput = { value: '', oninput: null };
  const suggestionsDiv = { innerHTML: '', contains: (target) => target === suggestionsDiv };
  const timers = createFakeTimers();
  const signals = [];

  const sandbox = {
    console,
    setTimeout: timers.setTimeoutFn,
    clearTimeout: timers.clearTimeoutFn,
    AbortController,
    fetch: (url, opts) => {
      signals.push(opts.signal);
      return new Promise(() => {});
    },
    window: { location: { pathname: '/user/alice/schedule/edit' } },
    document: {
      head: { appendChild: (el) => appendedStyles.push(el) },
      createElement: (tag) => ({ tagName: tag, id: '', innerHTML: '' }),
      getElementById: (id) => {
        if (id === 'show-search') return searchInput;
        if (id === 'suggestions') return suggestionsDiv;
        return null;
      },
      querySelectorAll: () => [],
      querySelector: () => null,
      onclick: null
    }
  };

  vm.runInNewContext(code, sandbox);

  assert.equal(typeof sandbox.window.selectSuggestion, 'function');
  assert.equal(typeof searchInput.oninput, 'function');
  assert.equal(typeof sandbox.document.onclick, 'function');
  assert.equal(appendedStyles.length, 1);
  assert.equal(appendedStyles[0].id, 'suggestion-styles');
  assert.match(appendedStyles[0].innerHTML, /\.suggestion-status/);

  // Simulate typing and starting a fetch, then clicking outside
  searchInput.value = 'silo';
  searchInput.oninput.call(searchInput);
  timers.flushAll();
  assert.equal(signals.length, 1);
  assert.equal(signals[0].aborted, false);
  assert.match(suggestionsDiv.innerHTML, /Searching/);

  // Click inside dropdown should not clear or abort
  sandbox.document.onclick({ target: suggestionsDiv });
  assert.equal(signals[0].aborted, false);

  // Click outside should abort in-flight request and clear dropdown
  sandbox.document.onclick({ target: { tagName: 'BODY' } });
  assert.equal(signals[0].aborted, true);
  assert.equal(suggestionsDiv.innerHTML, '');
});

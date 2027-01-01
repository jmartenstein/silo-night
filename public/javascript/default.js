// default.js

function initRemoveButtons() {
  document.querySelectorAll("ul#show.list .remove").forEach(function(btn) {
    btn.onclick = function() {
      var li = this.parentElement;
      var showName = li.querySelector('.name').textContent.trim();
      removeShow(showName, li);
    }
  });
}

function removeShow(name, li) {
  var username = window.location.pathname.split('/')[2];
  if (!username) return;

  fetch('/api/v1/user/' + username + '/shows/' + encodeURIComponent(name), {
    method: 'DELETE'
  })
  .then(response => {
    if (response.ok) li.remove();
  });
}

// --- Availability AJAX ---
function initAvailabilityForm() {
  var availForm = document.getElementById('availability-form');
  if (availForm) {
    availForm.onsubmit = function(e) {
      e.preventDefault();
      var formData = new FormData(this);
      var username = window.location.pathname.split('/')[2];
      
      fetch('/user/' + username + '/availability', {
        method: 'POST',
        body: formData
      })
      .then(response => {
        if (response.ok) {
          // Show a brief success indicator if needed
          var btn = availForm.querySelector('input[type="submit"]');
          var originalValue = btn.value;
          btn.value = 'Saved';
          setTimeout(() => btn.value = originalValue, 2000);
        }
      });
    };
  }
}

// --- Drag and Drop Logic ---

function initDraggable() {
  var items = document.querySelectorAll("ul#show.list li");
  items.forEach(function(item) {
    item.draggable = true;
    item.addEventListener('dragstart', handleDragStart);
    item.addEventListener('dragover', handleDragOver);
    item.addEventListener('dragenter', handleDragEnter);
    item.addEventListener('dragleave', handleDragLeave);
    item.addEventListener('drop', handleDrop);
    item.addEventListener('dragend', handleDragEnd);
  });
}

var dragSourceItem = null;

function handleDragStart(e) {
  dragSourceItem = this;
  e.dataTransfer.effectAllowed = 'move';
  this.classList.add('dragging');
}

function handleDragOver(e) {
  if (e.preventDefault) e.preventDefault();
  
  if (dragSourceItem !== this) {
    var rect = this.getBoundingClientRect();
    var midpoint = rect.top + rect.height / 2;
    if (e.clientY < midpoint) {
      this.classList.add('over-top');
      this.classList.remove('over-bottom');
    } else {
      this.classList.add('over-bottom');
      this.classList.remove('over-top');
    }
  }
  
  return false;
}

function handleDragEnter(e) {
}

function handleDragLeave(e) {
  this.classList.remove('over-top');
  this.classList.remove('over-bottom');
}

function handleDrop(e) {
  if (e.stopPropagation) e.stopPropagation();
  
  this.classList.remove('over-top');
  this.classList.remove('over-bottom');

  if (dragSourceItem !== this) {
    var list = this.parentNode;
    var rect = this.getBoundingClientRect();
    var midpoint = rect.top + rect.height / 2;
    
    if (e.clientY < midpoint) {
      list.insertBefore(dragSourceItem, this);
    } else {
      list.insertBefore(dragSourceItem, this.nextSibling);
    }
    
    saveNewOrder();
  }
  return false;
}

function handleDragEnd() {
  this.classList.remove('dragging');
  var items = document.querySelectorAll("ul#show.list li");
  items.forEach(function(item) {
    item.classList.remove('over-top');
    item.classList.remove('over-bottom');
  });
}

function saveNewOrder() {
  var username = window.location.pathname.split('/')[2];
  if (!username) return;

  var showNames = Array.from(document.querySelectorAll("ul#show.list li"))
    .map(li => li.querySelector('.name').textContent.trim());

  fetch('/api/v1/user/' + username + '/shows/reorder', {
    method: 'POST',
    body: JSON.stringify(showNames),
    headers: { 'Content-Type': 'application/json' }
  });
}

// --- Search Suggestion Logic ---

var MIN_REMOTE_QUERY_LENGTH = 3;
var DEBOUNCE_MS = 300;
var DEFAULT_CACHE_MAX_ENTRIES = 100;
var DEFAULT_CACHE_TTL_MS = 5 * 60 * 1000;

var searchInput = null;
var suggestionsDiv = null;
var searchController = null;

// Cache of full suggestion objects so metadata survives
// past selectSuggestion and can be forwarded to the POST /shows endpoint.
var currentSuggestions = [];

function normalizeQuery(query) {
  if (query === null || query === undefined) return '';
  return String(query).trim().toLowerCase();
}

function escapeHtml(value) {
  return String(value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function filterSuggestionsByQuery(suggestions, query) {
  if (!Array.isArray(suggestions)) return [];
  var normalized = normalizeQuery(query);
  if (!normalized) return suggestions.slice();
  return suggestions.filter(function(s) {
    return s && typeof s.name === 'string' && s.name.toLowerCase().indexOf(normalized) !== -1;
  });
}

function createQueryCache(options) {
  var opts = options || {};
  var maxEntries = typeof opts.maxEntries === 'number' ? opts.maxEntries : DEFAULT_CACHE_MAX_ENTRIES;
  var ttlMs = typeof opts.ttlMs === 'number' ? opts.ttlMs : DEFAULT_CACHE_TTL_MS;
  var now = typeof opts.now === 'function' ? opts.now : Date.now;
  var entries = new Map();

  function isExpired(entry) {
    return ttlMs > 0 && (now() - entry.timestamp) > ttlMs;
  }

  function get(query) {
    var key = normalizeQuery(query);
    if (!key || !entries.has(key)) return undefined;
    var entry = entries.get(key);
    if (isExpired(entry)) {
      entries.delete(key);
      return undefined;
    }
    // Refresh LRU order
    entries.delete(key);
    entries.set(key, entry);
    return entry.results;
  }

  function set(query, results) {
    var key = normalizeQuery(query);
    if (!key) return;
    if (entries.has(key)) {
      entries.delete(key);
    }
    entries.set(key, { results: results, timestamp: now() });
    while (entries.size > maxEntries) {
      var oldestKey = entries.keys().next().value;
      entries.delete(oldestKey);
    }
  }

  function findPrefixMatch(query) {
    var normalized = normalizeQuery(query);
    if (!normalized || normalized.length < 2) return null;
    for (var len = normalized.length - 1; len >= 1; len -= 1) {
      var prefix = normalized.slice(0, len);
      if (!entries.has(prefix)) continue;
      var entry = entries.get(prefix);
      if (isExpired(entry)) {
        entries.delete(prefix);
        continue;
      }
      return { key: prefix, results: entry.results };
    }
    return null;
  }

  function clear() {
    entries.clear();
  }

  function size() {
    return entries.size;
  }

  return {
    get: get,
    set: set,
    findPrefixMatch: findPrefixMatch,
    clear: clear,
    size: size
  };
}

function renderSuggestionsHtml(suggestions, options) {
  var opts = options || {};
  var items = Array.isArray(suggestions) ? suggestions : [];
  var loading = Boolean(opts.loading);
  var empty = Boolean(opts.empty);

  if (items.length === 0 && !loading && !empty) {
    return '';
  }

  var html = '<ul id="suggestions-list">';
  items.forEach(function(s, index) {
    var genreText = s.genres && s.genres.length > 0 ? s.genres.join(', ') : 'No genres';
    var yearText = s.year ? String(s.year) : 'N/A';

    html += '<li onclick="selectSuggestion(' + index + ')">';
    if (s.poster_path) {
      html += '<img src="' + escapeHtml(s.poster_path) + '" class="suggestion-poster" />';
    }
    html += '<div class="suggestion-info">';
    html += '<strong>' + escapeHtml(s.name || '') + '</strong>';
    html += '<div class="meta">' + escapeHtml(yearText) + ' &bull; ' + escapeHtml(genreText) + '</div>';
    html += '</div>';
    html += '</li>';
  });

  if (loading) {
    html += '<li class="suggestion-status suggestion-loading" role="status" aria-live="polite">Searching...</li>';
  } else if (items.length === 0 && empty) {
    html += '<li class="suggestion-status suggestion-empty" role="status" aria-live="polite">No shows found</li>';
  }

  html += '</ul>';
  return html;
}

function renderSuggestions(suggestions, options) {
  var items = Array.isArray(suggestions) ? suggestions : [];
  currentSuggestions = items;
  if (!suggestionsDiv) return;
  suggestionsDiv.innerHTML = renderSuggestionsHtml(items, options);
}

function createSearchController(options) {
  var opts = options || {};
  var inputEl = opts.searchInput || null;
  var dropdownEl = opts.suggestionsDiv || null;
  var fetchFn = opts.fetchFn || (typeof fetch !== 'undefined' ? function(url, fetchOpts) { return fetch(url, fetchOpts); } : null);
  var AbortControllerCtor = opts.AbortControllerCtor || (typeof AbortController !== 'undefined' ? AbortController : null);
  var cache = opts.cache || createQueryCache();
  var debounceMs = typeof opts.debounceMs === 'number' ? opts.debounceMs : DEBOUNCE_MS;
  var minQueryLength = typeof opts.minQueryLength === 'number' ? opts.minQueryLength : MIN_REMOTE_QUERY_LENGTH;
  var setTimeoutFn = opts.setTimeoutFn || function(fn, ms) { return setTimeout(fn, ms); };
  var clearTimeoutFn = opts.clearTimeoutFn || function(id) { return clearTimeout(id); };
  var onSuggestionsChange = typeof opts.onSuggestionsChange === 'function' ? opts.onSuggestionsChange : null;
  var onSelectSuggestion = typeof opts.onSelectSuggestion === 'function' ? opts.onSelectSuggestion : null;

  var debounceTimer = null;
  var activeController = null;
  var latestRequestId = 0;
  var currentItems = [];

  function updateView(items, renderOpts) {
    currentItems = Array.isArray(items) ? items : [];
    if (onSuggestionsChange) {
      onSuggestionsChange(currentItems);
    }
    if (dropdownEl) {
      dropdownEl.innerHTML = renderSuggestionsHtml(currentItems, renderOpts);
    }
  }

  function cancel() {
    if (debounceTimer !== null) {
      clearTimeoutFn(debounceTimer);
      debounceTimer = null;
    }
    if (activeController) {
      activeController.abort();
      activeController = null;
    }
    latestRequestId += 1;
  }

  function clear() {
    cancel();
    updateView([], { loading: false, empty: false });
  }

  function handleInput(rawQuery) {
    var query = rawQuery !== undefined ? rawQuery : (inputEl ? inputEl.value : '');
    var trimmedQuery = String(query || '').trim();
    var normalizedQuery = normalizeQuery(trimmedQuery);

    cancel();

    if (normalizedQuery.length < minQueryLength) {
      updateView([], { loading: false, empty: false });
      return;
    }

    // 1. Exact cache hit: render immediately with zero network calls.
    var cached = cache.get(normalizedQuery);
    if (cached !== undefined) {
      updateView(cached, { loading: false, empty: cached.length === 0 });
      return;
    }

    // 2. Prefix cache hit: immediately narrow visible suggestions while awaiting remote results.
    var prefixMatch = cache.findPrefixMatch(normalizedQuery);
    var preliminaryItems = prefixMatch
      ? filterSuggestionsByQuery(prefixMatch.results, normalizedQuery)
      : [];

    updateView(preliminaryItems, { loading: true, empty: false });

    // 3. Debounced remote fetch with AbortController + out-of-order response guard.
    var requestId = latestRequestId;
    debounceTimer = setTimeoutFn(function() {
      debounceTimer = null;
      if (requestId !== latestRequestId || !fetchFn) return;

      var controller = AbortControllerCtor ? new AbortControllerCtor() : null;
      activeController = controller;
      var fetchOptions = controller ? { signal: controller.signal } : {};

      Promise.resolve(
        fetchFn('/api/v1/search?q=' + encodeURIComponent(trimmedQuery), fetchOptions)
      )
        .then(function(response) {
          if (!response || !response.ok) {
            throw new Error('Search request failed');
          }
          return response.json();
        })
        .then(function(data) {
          if (requestId !== latestRequestId) return;
          if (controller && controller.signal && controller.signal.aborted) return;
          if (activeController === controller) {
            activeController = null;
          }
          var results = Array.isArray(data) ? data : [];
          if (results.length > 0) {
            cache.set(normalizedQuery, results);
          }
          updateView(results, { loading: false, empty: results.length === 0 });
        })
        .catch(function(err) {
          if (err && err.name === 'AbortError') return;
          if (requestId !== latestRequestId) return;
          if (controller && controller.signal && controller.signal.aborted) return;
          if (activeController === controller) {
            activeController = null;
          }
          updateView(currentItems, { loading: false, empty: false });
        });
    }, debounceMs);
  }

  function selectSuggestion(index) {
    var suggestion = currentItems[index];
    if (!suggestion) return null;
    if (inputEl) {
      inputEl.value = suggestion.name;
    }
    clear();
    if (onSelectSuggestion) {
      onSelectSuggestion(suggestion);
    }
    return suggestion;
  }

  function getCurrentSuggestions() {
    return currentItems;
  }

  if (inputEl) {
    inputEl.oninput = function() {
      handleInput(this.value);
    };
  }

  return {
    handleInput: handleInput,
    cancel: cancel,
    clear: clear,
    selectSuggestion: selectSuggestion,
    getCurrentSuggestions: getCurrentSuggestions,
    cache: cache
  };
}

function initSearch() {
  searchInput = document.getElementById('show-search');
  suggestionsDiv = document.getElementById('suggestions');

  if (!searchInput) return;

  // Add styles for suggestions only if they don't exist
  if (!document.getElementById('suggestion-styles')) {
    var style = document.createElement('style');
    style.id = 'suggestion-styles';
    style.innerHTML = `
      #suggestions-list {
        position: absolute;
        top: 0;
        left: 0;
        right: 0;
        background: var(--bg-color);
        border: 1px solid var(--border-color);
        border-top: none;
        z-index: 1000;
        list-style: none;
        margin: 0;
        padding: 0;
        box-shadow: 0 4px 6px rgba(0,0,0,0.05);
      }
      #suggestions-list li {
        padding: var(--spacing-sm);
        cursor: pointer;
        border-bottom: 1px solid var(--border-color);
        display: flex;
        align-items: center;
        gap: var(--spacing-md);
      }
      #suggestions-list li:hover {
        background-color: var(--hover-bg);
      }
      #suggestions-list li.suggestion-status {
        cursor: default;
        color: var(--dim-color);
        font-size: 0.85em;
        justify-content: flex-start;
      }
      #suggestions-list li.suggestion-status:hover {
        background-color: transparent;
      }
      .suggestion-poster {
        width: 40px;
        height: 60px;
        object-fit: cover;
        border-radius: 2px;
        flex-shrink: 0;
      }
      .suggestion-info {
        flex: 1;
        min-width: 0;
      }
      #suggestions-list li strong {
        display: block;
        white-space: nowrap;
        overflow: hidden;
        text-overflow: ellipsis;
      }
      #suggestions-list li .meta {
        font-size: 0.8em;
        color: var(--dim-color);
        white-space: nowrap;
        overflow: hidden;
        text-overflow: ellipsis;
      }
      ul#show.list li.dragging {
        opacity: 0.5;
        background: var(--hover-bg);
      }
      ul#show.list li.over-top {
        border-top: 2px solid var(--accent-color);
      }
      ul#show.list li.over-bottom {
        border-bottom: 2px solid var(--accent-color);
      }
    `;
    document.head.appendChild(style);
  }

  searchController = createSearchController({
    searchInput: searchInput,
    suggestionsDiv: suggestionsDiv,
    onSuggestionsChange: function(items) {
      currentSuggestions = items;
    },
    onSelectSuggestion: function(suggestion) {
      // Pass the full cached suggestion so the server can skip MetadataService.
      addShow(suggestion);
    }
  });
}

function handleSelectSuggestion(index) {
  if (searchController) {
    searchController.selectSuggestion(index);
    return;
  }
  var suggestion = currentSuggestions[index];
  if (!suggestion) return;
  if (searchInput) searchInput.value = suggestion.name;
  if (suggestionsDiv) suggestionsDiv.innerHTML = '';
  // Pass the full cached suggestion so the server can skip MetadataService.
  addShow(suggestion);
}

function addShow(suggestion) {
  var username = window.location.pathname.split('/')[2];
  if (!username) return;

  // Accepts either a plain name string (backwards compat) or a full suggestion object.
  var payload = (typeof suggestion === 'string')
    ? { name: suggestion }
    : {
        name:         suggestion.name,
        year:         suggestion.year         || null,
        genres:       suggestion.genres        || [],
        poster_path:  suggestion.poster_path   || null,
        runtime:      suggestion.runtime       || null,
        external_ids: suggestion.external_ids  || {}
      };

  fetch('/api/v1/user/' + username + '/shows', {
    method: 'POST',
    body: JSON.stringify(payload),
    headers: { 'Content-Type': 'application/json' }
  })
  .then(response => {
    if (!response.ok) {
      throw new Error('Failed to add show: ' + response.statusText);
    }
    return response.json();
  })
  .then(data => {
    renderShows(data);
    if (searchInput) searchInput.value = '';
  })
  .catch(error => {
    console.error('Error:', error);
  });
}

function renderShows(shows) {
  var showList = document.querySelector('ul#show.list');
  if (!showList) return;

  showList.innerHTML = '';
  shows.forEach(function(s) {
    var li = document.createElement('li');
    li.className = 'list-item';
    
    if (s.poster_url) {
      var img = document.createElement('img');
      img.src = s.poster_url;
      img.className = 'show-poster';
      li.appendChild(img);
    }

    var infoDiv = document.createElement('div');
    infoDiv.className = 'show-info';

    var nameSpan = document.createElement('span');
    nameSpan.className = 'name';
    nameSpan.textContent = s.name;
    infoDiv.appendChild(nameSpan);
    
    li.appendChild(infoDiv);

    var runtimeSpan = document.createElement('span');
    runtimeSpan.className = 'runtime';
    runtimeSpan.textContent = s.runtime + ' minutes';
    li.appendChild(runtimeSpan);

    var removeSpan = document.createElement('span');
    removeSpan.className = 'remove';
    removeSpan.innerHTML = '&times;';
    li.appendChild(removeSpan);
    
    showList.appendChild(li);
  });
  initRemoveButtons();
  initDraggable();
}

// Run browser initializers only in a DOM environment
if (typeof document !== 'undefined' && typeof window !== 'undefined') {
  window.selectSuggestion = handleSelectSuggestion;
  initAvailabilityForm();
  initSearch();
  initRemoveButtons();
  initDraggable();

  document.onclick = function(e) {
    if (searchInput && suggestionsDiv && e.target !== searchInput && !suggestionsDiv.contains(e.target)) {
      if (searchController) {
        searchController.clear();
      } else {
        suggestionsDiv.innerHTML = '';
      }
    }
  };
}

if (typeof module !== 'undefined' && module.exports) {
  module.exports = {
    MIN_REMOTE_QUERY_LENGTH: MIN_REMOTE_QUERY_LENGTH,
    DEBOUNCE_MS: DEBOUNCE_MS,
    DEFAULT_CACHE_MAX_ENTRIES: DEFAULT_CACHE_MAX_ENTRIES,
    DEFAULT_CACHE_TTL_MS: DEFAULT_CACHE_TTL_MS,
    normalizeQuery: normalizeQuery,
    escapeHtml: escapeHtml,
    filterSuggestionsByQuery: filterSuggestionsByQuery,
    createQueryCache: createQueryCache,
    renderSuggestionsHtml: renderSuggestionsHtml,
    createSearchController: createSearchController
  };
}

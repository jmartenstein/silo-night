require_relative 'tmdb_adapter'
require_relative 'tvmaze_adapter'

class MetadataService
  TMDB_GENRE_MAP = {
    10759 => 'Action & Adventure',
    16 => 'Animation',
    35 => 'Comedy',
    80 => 'Crime',
    99 => 'Documentary',
    18 => 'Drama',
    10751 => 'Family',
    10762 => 'Kids',
    9648 => 'Mystery',
    10763 => 'News',
    10764 => 'Reality',
    10765 => 'Sci-Fi & Fantasy',
    10766 => 'Soap',
    10767 => 'Talk',
    10768 => 'War & Politics',
    37 => 'Western'
  }

  TMDB_IMAGE_BASE_URL = 'https://image.tmdb.org/t/p/w500'.freeze

  attr_reader :tmdb_adapter, :tvmaze_adapter

  def initialize(tmdb_adapter = TmdbAdapter.new, tvmaze_adapter = TvmazeAdapter.new)
    @tmdb_adapter = tmdb_adapter
    @tvmaze_adapter = tvmaze_adapter
  end

  def get_show_metadata(title)
    # Fetch from TMDB and TVMaze concurrently to reduce latency from
    # sum(T(tmdb), T(tvm)) to max(T(tmdb), T(tvm)).
    tmdb_thread = Thread.new do
      results = @tmdb_adapter.search_shows_by_title(title)
      results.any? ? @tmdb_adapter.fetch_show_by_id(results.first['id']) : nil
    end

    tvmaze_thread = Thread.new do
      results = @tvmaze_adapter.search_shows_by_title(title)
      results.any? ? @tvmaze_adapter.fetch_show_by_id(results.first['id']) : nil
    end

    tmdb_show = tmdb_thread.value
    tvmaze_show = tvmaze_thread.value

    return nil if tmdb_show.nil? && tvmaze_show.nil?

    unify_metadata(tmdb_show, tvmaze_show)
  end

  def search_shows(title)
    # Local Query Implementation
    suggestions = []
    local_shows = Show.where(Sequel.ilike(:name, "%#{title}%")).limit(5)
    local_shows.each do |show|
      suggestions << {
        name: show.name,
        year: show.respond_to?(:year) ? show.year : nil,
        genres: show.respond_to?(:genres) ? (show.genres || []) : [],
        poster_path: show.poster_path,
        runtime: show.respond_to?(:runtime) ? show.runtime : nil,
        external_ids: { tmdb_id: nil, tvmaze_id: nil }
      }
    end

    tmdb_thread = Thread.new do
      (@tmdb_adapter.search_shows_by_title(title) || []).select { |s| s['popularity'].to_f > 5.0 }
    rescue StandardError => e
      warn "TMDB search failed for '#{title}': #{e.message}"
      []
    end

    tvmaze_thread = Thread.new do
      (@tvmaze_adapter.search_shows_by_title(title) || []).select { |s| s['weight'].to_i > 30 }
    rescue StandardError => e
      warn "TVMaze search failed for '#{title}': #{e.message}"
      []
    end

    tmdb_results = tmdb_thread.value
    tvmaze_results = tvmaze_thread.value

    # Map TVMaze results
    tvmaze_results.each do |tvm|
      year = extract_year(tvm['premiered'])
      
      # Deduplication: check if already in suggestions (from local)
      # If local show year is nil, treat it as a match by name alone
      next if suggestions.any? { |s| s[:name].downcase == tvm['name'].downcase && (s[:year].nil? || year.nil? || s[:year] == year) }
      
      # Try to find matching TMDB result for poster fallback
      tmdb_match = tmdb_results.find { |tmdb| tmdb['name'].downcase == tvm['name'].downcase && extract_year(tmdb['first_air_date']) == year }
      
      poster_path = tvm.dig('image', 'medium')
      if poster_path.nil? && tmdb_match && tmdb_match['poster_path']
        poster_path = "https://image.tmdb.org/t/p/w500#{tmdb_match['poster_path']}"
      end

      rt = tvm['averageRuntime'] || tvm['runtime']
      runtime = rt ? "#{rt} minutes" : nil

      suggestions << {
        name: tvm['name'],
        year: year,
        genres: tvm['genres'] || [],
        poster_path: poster_path,
        runtime: runtime,
        external_ids: {
          tmdb_id: tmdb_match ? tmdb_match['id'] : nil,
          tvmaze_id: tvm['id']
        }
      }
    end

    # Add TMDB results if they don't already exist (by name and year)
    tmdb_results.each do |tmdb|
      year = extract_year(tmdb['first_air_date'])
      # Deduplication: check if already in suggestions
      next if suggestions.any? { |s| s[:name].downcase == tmdb['name'].downcase && (s[:year].nil? || year.nil? || s[:year] == year) }
      
      genres = (tmdb['genre_ids'] || []).map { |id| TMDB_GENRE_MAP[id] }.compact
      poster_path = tmdb['poster_path'] ? "#{TMDB_IMAGE_BASE_URL}#{tmdb['poster_path']}" : nil
      suggestions << {
        name: tmdb['name'],
        year: year,
        genres: genres,
        poster_path: poster_path,
        runtime: nil,
        external_ids: { tmdb_id: tmdb['id'], tvmaze_id: nil }
      }
    end

    suggestions
  end

  private

  def extract_year(date_string)
    return nil if date_string.nil? || date_string.empty?
    date_string.split('-').first.to_i
  end

  def unify_metadata(tmdb_data, tvmaze_data)
    genres = []
    genres += tmdb_data['genres'].map { |g| g['name'] } if tmdb_data && tmdb_data['genres']
    genres += tvmaze_data['genres'] if tvmaze_data && tvmaze_data['genres']
    genres = genres.compact.uniq

    poster_path = nil
    if tmdb_data && tmdb_data['poster_path']
      poster_path = "https://image.tmdb.org/t/p/w500#{tmdb_data['poster_path']}"
    elsif tvmaze_data && tvmaze_data.dig('image', 'medium')
      poster_path = tvmaze_data.dig('image', 'medium')
    end

    overview = tmdb_data&.fetch('overview', nil)
    overview ||= tvmaze_data&.fetch('summary', nil)&.gsub(/<[^>]*>/, '') # TVMaze uses HTML

    year = extract_year(tmdb_data&.fetch('first_air_date', nil))
    year ||= extract_year(tvmaze_data&.fetch('premiered', nil))

    {
      name:        tmdb_data&.fetch('name', nil) || tvmaze_data&.fetch('name', nil),
      year:        year,
      runtime:     calculate_runtime(tmdb_data, tvmaze_data),
      genres:      genres,
      poster_path: poster_path,
      overview:    overview,
      external_ids: {
        tmdb_id:   tmdb_data&.fetch('id', nil),
        tvmaze_id: tvmaze_data&.fetch('id', nil)
      }
    }
  end

  def calculate_runtime(tmdb_data, tvmaze_data)
    # TMDB has episode_run_time as an array.
    # TVMaze has runtime (average per episode) and averageRuntime.
    
    rt = nil
    if tmdb_data && tmdb_data['episode_run_time']&.any?
      rt = tmdb_data['episode_run_time'].first
    end
    
    rt ||= tvmaze_data&.fetch('averageRuntime', nil) || tvmaze_data&.fetch('runtime', nil)
    
    rt ? "#{rt} minutes" : "unknown"
  end
end

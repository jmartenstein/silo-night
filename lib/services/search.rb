require 'metadata_service'

module Services
  class Search
    SEARCH_TIMEOUT = 2
    SEARCH_OPEN_TIMEOUT = 1
    SEARCH_MAX_RETRIES = 0
    MUTEX = Mutex.new

    def self.search(query)
      metadata_service.search_shows(query)
    end

    def self.metadata_service
      MUTEX.synchronize do
        @metadata_service ||= MetadataService.new(
          TmdbAdapter.new(
            ENV['TMDB_API_KEY'],
            timeout: SEARCH_TIMEOUT,
            open_timeout: SEARCH_OPEN_TIMEOUT,
            max_retries: SEARCH_MAX_RETRIES
          ),
          TvmazeAdapter.new(
            timeout: SEARCH_TIMEOUT,
            open_timeout: SEARCH_OPEN_TIMEOUT,
            max_retries: SEARCH_MAX_RETRIES
          )
        )
      end
    end

    def self.reset!
      MUTEX.synchronize do
        @metadata_service = nil
      end
    end
  end
end

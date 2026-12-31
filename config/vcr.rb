require 'vcr'

VCR.configure do |config|
  config.cassette_library_dir = File.expand_path('../spec/fixtures/vcr_cassettes', __dir__)
  config.hook_into :webmock
  config.filter_sensitive_data('<TMDB_API_KEY>') { ENV['TMDB_API_KEY'] }
end

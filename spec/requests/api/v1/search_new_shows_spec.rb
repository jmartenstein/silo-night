require 'spec_helper'

RSpec.describe 'API v1 Search for New Shows' do
  shared_examples 'a searchable new show' do |query, cassette_name|
    it "returns '#{query}' from at least one raw upstream provider", vcr: { cassette_name: cassette_name, record: :new_episodes } do
      tmdb_results = TmdbAdapter.new.search_shows_by_title(query)
      tvmaze_results = TvmazeAdapter.new.search_shows_by_title(query)

      tmdb_names = tmdb_results.map { |s| s['name'].to_s.downcase }
      tvmaze_names = tvmaze_results.map { |s| s['name'].to_s.downcase }

      expect(tmdb_names + tvmaze_names).to include(query.downcase)
    end

    it "returns '#{query}' from GET /api/v1/search", vcr: { cassette_name: cassette_name, record: :new_episodes } do
      get '/api/v1/search', { q: query }

      expect(last_response.status).to eq(200)
      json = JSON.parse(last_response.body)
      expect(json).to be_an(Array)
      expect(json.map { |s| s['name'].to_s.downcase }).to include(query.downcase)
    end
  end

  describe 'East of Eden' do
    include_examples 'a searchable new show', 'East of Eden', 'search/east_of_eden'
  end

  describe 'Neuromancer' do
    include_examples 'a searchable new show', 'Neuromancer', 'search/neuromancer'
  end
end

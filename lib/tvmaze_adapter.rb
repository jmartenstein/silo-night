require_relative 'api_client'

class TvmazeAdapter
  BASE_URL = 'https://api.tvmaze.com'

  attr_reader :client

  def initialize(client: nil, **client_options)
    @client = client || ApiClient.new(BASE_URL, {}, {}, **client_options)
  end

  def fetch_show_by_id(tvmaze_id)
    response = @client.get("shows/#{tvmaze_id}")
    return nil unless response&.success?

    JSON.parse(response.body)
  end

  def search_shows_by_title(title)
    response = @client.get("search/shows", { q: title })
    return [] unless response&.success?

    # TVMaze search results wrap each show in a 'show' object
    JSON.parse(response.body).map { |res| res['show'] }.compact
  end
end

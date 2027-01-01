require 'spec_helper'
require 'rack/test'
require 'silo_night'

RSpec.describe 'API v1 Search', type: :request do
  include Rack::Test::Methods

  def app
    Sinatra::Application
  end

  it 'returns a 200 OK and formatted search results', vcr: { record: :new_episodes } do
    get '/api/v1/search', { q: 'The Expanse' }

    expect(last_response.status).to eq(200)
    json = JSON.parse(last_response.body)
    expect(json).to be_an(Array)
    expect(json.first['name']).to eq('The Expanse')
  end

  it 'still returns 200 OK with local and surviving provider results when one provider times out' do
    create(:show, :with_metadata, name: 'The Bear', poster_path: '/local-bear.jpg')

    stub_request(:get, %r{https://api\.themoviedb\.org/3/search/tv}).to_timeout
    stub_request(:get, %r{https://api\.tvmaze\.com/search/shows}).to_return(
      status: 200,
      headers: { 'Content-Type' => 'application/json' },
      body: [
        {
          'show' => {
            'id' => 999,
            'name' => 'Bear Grylls',
            'premiered' => '2022-06-23',
            'genres' => ['Documentary'],
            'image' => { 'medium' => 'https://static.tvmaze.com/bear.jpg' },
            'averageRuntime' => 45,
            'weight' => 80
          }
        }
      ].to_json
    )

    expect_any_instance_of(ApiClient).not_to receive(:sleep)

    get '/api/v1/search', { q: 'Bear' }

    expect(last_response.status).to eq(200)
    json = JSON.parse(last_response.body)
    expect(json.map { |s| s['name'] }).to include('The Bear', 'Bear Grylls')
  end
end

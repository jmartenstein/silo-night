require 'spec_helper'
require 'metadata_service'
require 'tmdb_adapter'
require 'tvmaze_adapter'

RSpec.describe MetadataService, type: :unit do
  let(:tmdb_adapter) { instance_double(TmdbAdapter) }
  let(:tvmaze_adapter) { instance_double(TvmazeAdapter) }
  let(:service) { MetadataService.new(tmdb_adapter, tvmaze_adapter) }

  describe '#get_show_metadata' do
    let(:title) { 'Breaking Bad' }
    let(:tmdb_search_results) { [{ 'id' => 1396 }] }
    let(:tmdb_show_details) do
      {
        'id' => 1396,
        'name' => 'Breaking Bad',
        'first_air_date' => '2008-01-20',
        'episode_run_time' => [45],
        'genres' => [{ 'name' => 'Drama' }],
        'poster_path' => '/poster.jpg',
        'overview' => 'Heisenberg is born.'
      }
    end
    let(:tvmaze_search_results) { [{ 'id' => 169 }] }
    let(:tvmaze_show_details) do
      {
        'id' => 169,
        'name' => 'Breaking Bad',
        'premiered' => '2008-01-20',
        'averageRuntime' => 45,
        'genres' => ['Drama', 'Crime'],
        'image' => { 'medium' => 'tvmaze_poster.jpg' },
        'summary' => '<p>Heisenberg is born.</p>'
      }
    end

    before do
      allow(tmdb_adapter).to receive(:search_shows_by_title).with(title).and_return(tmdb_search_results)
      allow(tmdb_adapter).to receive(:fetch_show_by_id).with(1396).and_return(tmdb_show_details)
      allow(tvmaze_adapter).to receive(:search_shows_by_title).with(title).and_return(tvmaze_search_results)
      allow(tvmaze_adapter).to receive(:fetch_show_by_id).with(169).and_return(tvmaze_show_details)
    end

    it 'returns unified metadata' do
      result = service.get_show_metadata(title)
      expect(result[:name]).to eq('Breaking Bad')
      expect(result[:runtime]).to eq('45 minutes')
      expect(result[:genres]).to contain_exactly('Drama', 'Crime')
      expect(result[:year]).to eq(2008)
      expect(result[:poster_path]).to eq('https://image.tmdb.org/t/p/w500/poster.jpg')
      expect(result[:overview]).to eq('Heisenberg is born.')
      expect(result[:external_ids][:tmdb_id]).to eq(1396)
      expect(result[:external_ids][:tvmaze_id]).to eq(169)
    end

    it 'falls back to TVMaze if TMDB search fails' do
      allow(tmdb_adapter).to receive(:search_shows_by_title).with(title).and_return([])
      result = service.get_show_metadata(title)
      expect(result[:name]).to eq('Breaking Bad')
      expect(result[:poster_path]).to eq('tvmaze_poster.jpg')
      expect(result[:year]).to eq(2008)
    end

    it 'returns nil if neither provider finds the show' do
      allow(tmdb_adapter).to receive(:search_shows_by_title).with(title).and_return([])
      allow(tvmaze_adapter).to receive(:search_shows_by_title).with(title).and_return([])
      result = service.get_show_metadata(title)
      expect(result).to be_nil
    end
  end

  describe '#search_shows' do
    let(:title) { 'Breaking Bad' }
    let(:tmdb_results) do
      [
        { 'id' => 1396, 'name' => 'Breaking Bad', 'first_air_date' => '2008-01-20', 'genre_ids' => [18], 'poster_path' => '/bb.jpg', 'popularity' => 10.0 }
      ]
    end
    let(:tvmaze_results) do
      [
        { 'id' => 169, 'name' => 'Breaking Bad', 'premiered' => '2008-01-20', 'genres' => ['Drama', 'Crime'], 'image' => { 'medium' => 'tvm_bb.jpg' }, 'weight' => 50 }
      ]
    end

    before do
      allow(tmdb_adapter).to receive(:search_shows_by_title).with(title).and_return(tmdb_results)
      allow(tvmaze_adapter).to receive(:search_shows_by_title).with(title).and_return(tvmaze_results)
    end

    it 'returns a list of suggestions with name, year, genres, and poster_path' do
      results = service.search_shows(title)
      expect(results).to be_an(Array)
      expect(results.first[:name]).to eq('Breaking Bad')
      expect(results.first[:year]).to eq(2008)
      expect(results.first[:genres]).to contain_exactly('Drama', 'Crime')
      expect(results.first[:poster_path]).to eq('tvm_bb.jpg')
    end

    it 'correctly formats TMDB poster path when TVMaze result is missing' do
      allow(tvmaze_adapter).to receive(:search_shows_by_title).with(title).and_return([])
      results = service.search_shows(title)
      expect(results.first[:poster_path]).to eq('https://image.tmdb.org/t/p/w500/bb.jpg')
    end

    it 'includes local database results' do
      # Mock the local database show
      local_show = double('Show', name: 'Breaking Bad', year: 2008, genres: ['Drama'], poster_path: '/local.jpg', runtime: '45 minutes')
      
      # Mock the chainable Sequel dataset
      dataset = double('Dataset')
      allow(dataset).to receive(:limit).and_return([local_show])
      allow(Show).to receive(:where).and_return(dataset)

      results = service.search_shows(title)
      expect(results).to include(
        hash_including(name: 'Breaking Bad', year: 2008, genres: ['Drama'], poster_path: '/local.jpg', runtime: '45 minutes')
      )
    end

    it 'executes TMDB and TVMaze searches concurrently' do
      mutex = Mutex.new
      cv = ConditionVariable.new
      in_flight = 0
      both_in_flight = false

      sync = lambda do
        begin
          mutex.synchronize do
            in_flight += 1
            if in_flight == 2
              both_in_flight = true
              cv.broadcast
            else
              cv.wait(mutex, 0.25)
            end
          end
        ensure
          mutex.synchronize { in_flight -= 1 }
        end
      end

      allow(tmdb_adapter).to receive(:search_shows_by_title).with(title) do
        sync.call
        tmdb_results
      end
      allow(tvmaze_adapter).to receive(:search_shows_by_title).with(title) do
        sync.call
        tvmaze_results
      end

      results = service.search_shows(title)

      expect(both_in_flight).to be true
      expect(results.map { |r| r[:name] }).to include('Breaking Bad')
    end

    it 'returns local and TVMaze results gracefully when TMDB raises an error' do
      local_show = double('Show', name: 'Better Call Saul', year: 2015, genres: ['Drama'], poster_path: '/bcs.jpg', runtime: '50 minutes')
      dataset = double('Dataset')
      allow(dataset).to receive(:limit).and_return([local_show])
      allow(Show).to receive(:where).and_return(dataset)

      allow(tmdb_adapter).to receive(:search_shows_by_title).with(title).and_raise(Faraday::TimeoutError.new('execution expired'))
      allow(service).to receive(:warn)

      results = service.search_shows(title)

      expect(results.map { |r| r[:name] }).to contain_exactly('Better Call Saul', 'Breaking Bad')
    end

    it 'returns local and TMDB results gracefully when TVMaze raises an error' do
      local_show = double('Show', name: 'Better Call Saul', year: 2015, genres: ['Drama'], poster_path: '/bcs.jpg', runtime: '50 minutes')
      dataset = double('Dataset')
      allow(dataset).to receive(:limit).and_return([local_show])
      allow(Show).to receive(:where).and_return(dataset)

      allow(tvmaze_adapter).to receive(:search_shows_by_title).with(title).and_raise(StandardError.new('connection reset'))
      allow(service).to receive(:warn)

      results = service.search_shows(title)

      expect(results.map { |r| r[:name] }).to contain_exactly('Better Call Saul', 'Breaking Bad')
    end

    it 'returns local results gracefully when both providers fail' do
      local_show = double('Show', name: 'Better Call Saul', year: 2015, genres: ['Drama'], poster_path: '/bcs.jpg', runtime: '50 minutes')
      dataset = double('Dataset')
      allow(dataset).to receive(:limit).and_return([local_show])
      allow(Show).to receive(:where).and_return(dataset)

      allow(tmdb_adapter).to receive(:search_shows_by_title).with(title).and_raise(Faraday::TimeoutError.new('tmdb timeout'))
      allow(tvmaze_adapter).to receive(:search_shows_by_title).with(title).and_raise(Faraday::TimeoutError.new('tvmaze timeout'))
      allow(service).to receive(:warn)

      results = service.search_shows(title)

      expect(results.map { |r| r[:name] }).to eq(['Better Call Saul'])
    end
  end
end

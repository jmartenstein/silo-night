require 'spec_helper'

RSpec.describe 'user_all_schema.json contract' do
  let(:show_payload) do
    {
      'id' => 3,
      'name' => 'The Afterparty',
      'runtime' => 36,
      'uri_safe_name' => 'the+afterparty',
      'poster_url' => 'https://image.tmdb.org/t/p/w500/afterparty.jpg'
    }
  end

  let(:show_without_poster) do
    show_payload.merge('id' => 4, 'name' => 'Firefly', 'uri_safe_name' => 'firefly', 'poster_url' => nil)
  end

  let(:empty_schedule) do
    {
      'Monday' => [],
      'Tuesday' => [],
      'Wednesday' => [],
      'Thursday' => [],
      'Friday' => [],
      'Saturday' => [],
      'Sunday' => []
    }
  end

  let(:populated_payload) do
    {
      'user' => { 'name' => 'steph' },
      'config' => { 'days' => 't,w,th,f', 'time' => '85m' },
      'today' => 'Thursday',
      'tonight' => [show_payload],
      'shows' => [show_payload, show_without_poster],
      'schedule' => empty_schedule.merge('Thursday' => [show_payload])
    }
  end

  let(:empty_user_payload) do
    {
      'user' => { 'name' => 'new_user' },
      'config' => {},
      'today' => 'Monday',
      'tonight' => [],
      'shows' => [],
      'schedule' => empty_schedule
    }
  end

  it 'validates a populated user payload' do
    expect(validate_contract('user_all_schema', populated_payload)).to be true
  end

  it 'validates an empty/new user payload' do
    expect(validate_contract('user_all_schema', empty_user_payload)).to be true
  end

  it 'keeps embedded user and show definitions aligned with user_schema and show_schema' do
    user_all_schema = JSON.parse(File.read(File.expand_path('../../contracts/user_all_schema.json', __dir__)))
    user_schema = JSON.parse(File.read(File.expand_path('../../contracts/user_schema.json', __dir__)))
    show_schema = JSON.parse(File.read(File.expand_path('../../contracts/show_schema.json', __dir__)))

    expect(user_all_schema.dig('definitions', 'user')).to eq(user_schema)
    expect(user_all_schema.dig('definitions', 'show')).to eq(show_schema)
  end

  %w[user config today tonight shows schedule].each do |required_key|
    it "rejects payloads missing the required top-level key '#{required_key}'" do
      invalid = populated_payload.reject { |k, _| k == required_key }
      expect { validate_contract('user_all_schema', invalid) }.to raise_error(JSON::Schema::ValidationError)
    end
  end

  it 'rejects unexpected top-level keys' do
    invalid = populated_payload.merge('extra' => true)
    expect { validate_contract('user_all_schema', invalid) }.to raise_error(JSON::Schema::ValidationError)
  end

  it 'rejects an invalid weekday name for today' do
    invalid = populated_payload.merge('today' => 'Funday')
    expect { validate_contract('user_all_schema', invalid) }.to raise_error(JSON::Schema::ValidationError)
  end

  it 'rejects a schedule missing any day of the week' do
    invalid = populated_payload.merge('schedule' => empty_schedule.reject { |k, _| k == 'Sunday' })
    expect { validate_contract('user_all_schema', invalid) }.to raise_error(JSON::Schema::ValidationError)
  end

  it 'rejects a schedule with an unexpected day key' do
    invalid = populated_payload.merge('schedule' => empty_schedule.merge('Holiday' => []))
    expect { validate_contract('user_all_schema', invalid) }.to raise_error(JSON::Schema::ValidationError)
  end

  it 'rejects invalid user objects' do
    invalid = populated_payload.merge('user' => { 'name' => 'steph', 'admin' => true })
    expect { validate_contract('user_all_schema', invalid) }.to raise_error(JSON::Schema::ValidationError)
  end

  it 'rejects invalid show objects in shows, tonight, and schedule' do
    bad_show = show_payload.reject { |k, _| k == 'runtime' }

    expect { validate_contract('user_all_schema', populated_payload.merge('shows' => [bad_show])) }
      .to raise_error(JSON::Schema::ValidationError)
    expect { validate_contract('user_all_schema', populated_payload.merge('tonight' => [bad_show])) }
      .to raise_error(JSON::Schema::ValidationError)
    expect { validate_contract('user_all_schema', populated_payload.merge('schedule' => empty_schedule.merge('Monday' => [bad_show]))) }
      .to raise_error(JSON::Schema::ValidationError)
  end
end

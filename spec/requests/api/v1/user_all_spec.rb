require 'spec_helper'

RSpec.describe 'API v1 User All' do
  describe 'GET /api/v1/user/:name/all' do
    context 'when the user exists with populated data' do
      let!(:show1) do
        create(:show, :with_metadata, name: 'The Equalizer', runtime: '60', poster_path: '/equalizer.jpg')
      end
      let!(:show2) do
        create(:show, :with_metadata, name: 'The Afterparty', runtime: '36', poster_path: '/afterparty.jpg')
      end
      let!(:show3) do
        create(:show, :with_metadata, name: 'Firefly', runtime: '45', poster_path: nil)
      end

      let(:persisted_config) { { 'days' => 't,w,th,f', 'time' => '85m' } }
      let(:persisted_schedule) do
        { 'Thursday' => [{ 'name' => show2.name, 'poster_path' => '/afterparty.jpg' }] }.to_json
      end

      let!(:user) do
        create(
          :user,
          name: 'steph',
          config: persisted_config.to_json,
          schedule: persisted_schedule
        )
      end

      before do
        user.add_show(show1)
        user.add_show(show2)
        user.add_show(show3)
        # Reorder shows explicitly so order differs from insertion order
        DB[:shows_users].where(user_id: user.id, show_id: show3.id).update(show_order: 0)
        DB[:shows_users].where(user_id: user.id, show_id: show1.id).update(show_order: 1)
        DB[:shows_users].where(user_id: user.id, show_id: show2.id).update(show_order: 2)
      end

      it 'returns 200 OK with application/json and validates against user_all_schema' do
        allow(Clock).to receive(:today).and_return(Date.new(2026, 1, 1)) # Thursday

        get '/api/v1/user/steph/all'

        expect(last_response.status).to eq(200)
        expect(last_response.content_type).to include('application/json')

        json = JSON.parse(last_response.body)
        expect(validate_contract('user_all_schema', json)).to be true
        expect(validate_contract('user_schema', json['user'])).to be true
        json['shows'].each { |show| expect(validate_contract('show_schema', show)).to be true }

        expect(json.keys).to match_array(%w[user config today tonight shows schedule])
        expect(json['user']).to eq({ 'name' => 'steph' })
        expect(json['config']).to eq(persisted_config)
        expect(json['today']).to eq('Thursday')
        expect(json['shows'].map { |s| s['name'] }).to eq(['Firefly', 'The Equalizer', 'The Afterparty'])
        expect(json['schedule'].keys).to eq(%w[Monday Tuesday Wednesday Thursday Friday Saturday Sunday])
        expect(json['tonight']).to eq(json['schedule']['Thursday'])
        expect(json['tonight'].map { |s| s['name'] }).to eq(['The Afterparty'])
      end

      it 'matches existing /config, /shows, and /schedule endpoint outputs' do
        allow(Clock).to receive(:today).and_return(Date.new(2026, 1, 1)) # Thursday

        get '/api/v1/user/steph/all'
        all_json = JSON.parse(last_response.body)

        get '/api/v1/user/steph/config'
        config_json = JSON.parse(last_response.body)

        get '/api/v1/user/steph/shows'
        shows_json = JSON.parse(last_response.body)

        get '/api/v1/user/steph/schedule'
        schedule_json = JSON.parse(last_response.body)

        expect(all_json['config']).to eq(config_json)
        expect(all_json['shows']).to eq(shows_json)
        expect(all_json['schedule']).to eq(schedule_json)
      end

      it 'returns an empty tonight array when nothing is scheduled for today' do
        allow(Clock).to receive(:today).and_return(Date.new(2026, 1, 5)) # Monday

        get '/api/v1/user/steph/all'

        expect(last_response.status).to eq(200)
        json = JSON.parse(last_response.body)
        expect(validate_contract('user_all_schema', json)).to be true
        expect(json['today']).to eq('Monday')
        expect(json['tonight']).to eq([])
        expect(json['schedule']['Thursday'].map { |s| s['name'] }).to eq(['The Afterparty'])
      end

      it 'is read-only and does not mutate persisted user.schedule or call MetadataService' do
        allow(Clock).to receive(:today).and_return(Date.new(2026, 1, 1))
        expect_any_instance_of(User).not_to receive(:generate_schedule)
        expect(MetadataService).not_to receive(:new)

        get '/api/v1/user/steph/all'

        expect(last_response.status).to eq(200)
        expect(user.reload.schedule).to eq(persisted_schedule)
      end
    end

    context 'when the user is brand new with empty config, schedule, and no shows' do
      let!(:empty_user) do
        User.create(name: 'brand_new_user', config: {}.to_json, schedule: {}.to_json)
      end

      it 'returns 200 OK with empty structures conforming to user_all_schema' do
        allow(Clock).to receive(:today).and_return(Date.new(2026, 1, 5)) # Monday

        get '/api/v1/user/brand_new_user/all'

        expect(last_response.status).to eq(200)
        expect(last_response.content_type).to include('application/json')

        json = JSON.parse(last_response.body)
        expect(validate_contract('user_all_schema', json)).to be true
        expect(json['user']).to eq({ 'name' => 'brand_new_user' })
        expect(json['config']).to eq({})
        expect(json['today']).to eq('Monday')
        expect(json['tonight']).to eq([])
        expect(json['shows']).to eq([])
        expect(json['schedule']).to eq({
          'Monday' => [],
          'Tuesday' => [],
          'Wednesday' => [],
          'Thursday' => [],
          'Friday' => [],
          'Saturday' => [],
          'Sunday' => []
        })
      end
    end

    context 'when the user does not exist' do
      it 'returns 404 Not Found with the standardized Presenters::Error JSON payload' do
        get '/api/v1/user/nonexistent_user/all'

        expect(last_response.status).to eq(404)
        expect(last_response.content_type).to include('application/json')

        json = JSON.parse(last_response.body)
        expect(json).to eq({
          'error' => {
            'message' => 'User not found',
            'code' => 404
          }
        })
      end
    end
  end
end

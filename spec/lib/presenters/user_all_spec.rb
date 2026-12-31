require 'spec_helper'
require 'presenters/user_all'

RSpec.describe Presenters::UserAll do
  let!(:user) { create(:user, name: 'steph') }
  let!(:show1) { create(:show, :with_metadata, name: 'The Equalizer', runtime: '60', poster_path: '/equalizer.jpg') }
  let!(:show2) { create(:show, :with_metadata, name: 'The Afterparty', runtime: '36', poster_path: nil) }

  describe '#to_h' do
    context 'with populated user data' do
      let(:config) { { 'days' => 't,w,th,f', 'time' => '85m' } }
      let(:schedule_presenter) do
        Presenters::Schedule.new({ 'Thursday' => [{ 'name' => show2.name }] })
      end

      subject(:presenter) do
        described_class.new(
          user: user,
          config: config,
          shows: [show1, show2],
          schedule_presenter: schedule_presenter,
          today: 'Thursday'
        )
      end

      it 'formats the full bundle matching user_all_schema.json' do
        result = presenter.to_h

        expect(result.keys).to eq(%i[user config today tonight shows schedule])
        expect(result[:user]).to eq({ name: 'steph' })
        expect(result[:config]).to eq(config)
        expect(result[:today]).to eq('Thursday')
        expect(result[:shows]).to eq([
          Presenters::Show.new(show1).to_h,
          Presenters::Show.new(show2).to_h
        ])
        expect(result[:schedule].keys).to eq(Presenters::Schedule::DAYS)
        expect(result[:tonight]).to eq(result[:schedule]['Thursday'])
        expect(result[:tonight].map { |s| s[:name] }).to eq(['The Afterparty'])

        json = JSON.parse(result.to_json)
        expect(validate_contract('user_all_schema', json)).to be true
      end

      it 'calls schedule_presenter.to_h only once when deriving schedule and tonight' do
        expect(schedule_presenter).to receive(:to_h).once.and_call_original

        result = presenter.to_h

        expect(result[:tonight]).to eq(result[:schedule]['Thursday'])
      end

      it 'returns an empty array for tonight when no shows are scheduled for today' do
        monday_presenter = described_class.new(
          user: user,
          config: config,
          shows: [show1, show2],
          schedule_presenter: schedule_presenter,
          today: 'Monday'
        )

        result = monday_presenter.to_h

        expect(result[:today]).to eq('Monday')
        expect(result[:tonight]).to eq([])
        expect(result[:schedule]['Thursday'].map { |s| s[:name] }).to eq(['The Afterparty'])

        json = JSON.parse(result.to_json)
        expect(validate_contract('user_all_schema', json)).to be true
      end
    end

    context 'with empty/new user data' do
      it 'handles empty config, empty shows, and empty schedule cleanly' do
        presenter = described_class.new(
          user: user,
          config: {},
          shows: [],
          schedule_presenter: Presenters::Schedule.new({}),
          today: 'Monday'
        )

        result = presenter.to_h

        expect(result[:user]).to eq({ name: 'steph' })
        expect(result[:config]).to eq({})
        expect(result[:today]).to eq('Monday')
        expect(result[:tonight]).to eq([])
        expect(result[:shows]).to eq([])
        expect(result[:schedule].keys).to eq(Presenters::Schedule::DAYS)
        expect(result[:schedule].values).to all(eq([]))

        json = JSON.parse(result.to_json)
        expect(validate_contract('user_all_schema', json)).to be true
      end

      it 'handles nil config, nil shows, and nil schedule_presenter cleanly' do
        presenter = described_class.new(
          user: user,
          config: nil,
          shows: nil,
          schedule_presenter: nil,
          today: 'Sunday'
        )

        result = presenter.to_h

        expect(result[:config]).to eq({})
        expect(result[:shows]).to eq([])
        expect(result[:tonight]).to eq([])
        expect(result[:schedule].keys).to eq(Presenters::Schedule::DAYS)
        expect(result[:schedule].values).to all(eq([]))

        json = JSON.parse(result.to_json)
        expect(validate_contract('user_all_schema', json)).to be true
      end
    end
  end
end

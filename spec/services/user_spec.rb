require 'spec_helper'
require 'services/user'

RSpec.describe Services::User, type: :unit do
  describe '.all_data' do
    it 'returns nil when no user with the given name exists' do
      expect(described_class.all_data('nonexistent_user')).to be_nil
    end

    context 'when the user exists with populated data' do
      let!(:show_a) { create(:show, :with_metadata, name: 'The Equalizer', runtime: '60', poster_path: '/equalizer.jpg') }
      let!(:show_b) { create(:show, :with_metadata, name: 'The Afterparty', runtime: '36', poster_path: '/afterparty.jpg') }
      let!(:show_c) { create(:show, :with_metadata, name: 'Firefly', runtime: '45', poster_path: '/firefly.jpg') }

      let(:persisted_schedule) do
        { 'Thursday' => [{ 'name' => show_b.name, 'poster_path' => '/afterparty.jpg' }] }.to_json
      end

      let!(:user) do
        create(
          :user,
          name: 'steph',
          config: { 'days' => 't,w,th,f', 'time' => '85m' }.to_json,
          schedule: persisted_schedule
        )
      end

      before do
        user.add_show(show_a)
        user.add_show(show_b)
        user.add_show(show_c)
        # Explicitly reorder shows so DB order differs from insertion order
        DB[:shows_users].where(user_id: user.id, show_id: show_c.id).update(show_order: 0)
        DB[:shows_users].where(user_id: user.id, show_id: show_a.id).update(show_order: 1)
        DB[:shows_users].where(user_id: user.id, show_id: show_b.id).update(show_order: 2)
      end

      it 'returns the assembled user bundle preserving shows_users.show_order' do
        allow(Clock).to receive(:today).and_return(Date.new(2026, 1, 1)) # Thursday

        result = described_class.all_data('steph')

        expect(result.keys).to contain_exactly(:user, :config, :shows, :schedule_presenter, :today)
        expect(result[:user]).to eq(user)
        expect(result[:config]).to eq({ 'days' => 't,w,th,f', 'time' => '85m' })
        expect(result[:shows].map(&:name)).to eq(['Firefly', 'The Equalizer', 'The Afterparty'])
        expect(result[:schedule_presenter]).to be_a(Presenters::Schedule)
        expect(result[:schedule_presenter].to_h['Thursday'].map { |s| s[:name] }).to eq(['The Afterparty'])
        expect(result[:today]).to eq('Thursday')
      end

      it 'derives today from Date.today via Clock.today when Clock has no override' do
        Clock.set_today(nil)
        allow(Date).to receive(:today).and_return(Date.new(2026, 1, 5)) # Monday

        result = described_class.all_data('steph')

        expect(result[:today]).to eq('Monday')
      end

      it 'is read-only and does not mutate user.schedule or invoke external APIs' do
        allow(Clock).to receive(:today).and_return(Date.new(2026, 1, 1))
        expect_any_instance_of(::User).not_to receive(:generate_schedule)
        expect(MetadataService).not_to receive(:new)

        described_class.all_data('steph')

        expect(user.reload.schedule).to eq(persisted_schedule)
      end
    end

    context 'when the user has empty config, empty schedule, and zero shows' do
      let!(:empty_user) do
        ::User.create(name: 'fresh_user', config: {}.to_json, schedule: {}.to_json)
      end

      it 'returns clean empty values without raising errors' do
        allow(Clock).to receive(:today).and_return(Date.new(2026, 1, 5)) # Monday

        result = described_class.all_data('fresh_user')

        expect(result[:user]).to eq(empty_user)
        expect(result[:config]).to eq({})
        expect(result[:shows]).to eq([])
        expect(result[:schedule_presenter]).to be_a(Presenters::Schedule)
        expect(result[:schedule_presenter].to_h.values).to all(eq([]))
        expect(result[:today]).to eq('Monday')
      end

      it 'handles nil config and nil schedule columns cleanly' do
        nil_user = ::User.create(name: 'nil_user', config: nil, schedule: nil)
        allow(Clock).to receive(:today).and_return(Date.new(2026, 1, 5))

        result = described_class.all_data('nil_user')

        expect(result[:user]).to eq(nil_user)
        expect(result[:config]).to eq({})
        expect(result[:shows]).to eq([])
        expect(result[:schedule_presenter]).to be_a(Presenters::Schedule)
        expect(result[:schedule_presenter].to_h.values).to all(eq([]))
      end
    end
  end
end

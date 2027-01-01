require 'spec_helper'
require 'services/search'

RSpec.describe Services::Search do
  after do
    described_class.reset!
  end

  describe '.metadata_service' do
    it 'reuses the same MetadataService and adapter clients across consecutive searches' do
      first_service = described_class.metadata_service
      second_service = described_class.metadata_service

      expect(first_service).to equal(second_service)
      expect(first_service.tmdb_adapter.client).to equal(second_service.tmdb_adapter.client)
      expect(first_service.tvmaze_adapter.client).to equal(second_service.tvmaze_adapter.client)
    end

    it 'configures bounded timeouts and zero retries for interactive search' do
      service = described_class.metadata_service

      [service.tmdb_adapter.client, service.tvmaze_adapter.client].each do |client|
        expect(client.timeout).to be <= 4
        expect(client.open_timeout).to be <= 3
        expect(client.max_retries).to eq(0)
      end
    end

    it 'creates a fresh instance after .reset!' do
      first_service = described_class.metadata_service
      described_class.reset!
      second_service = described_class.metadata_service

      expect(second_service).not_to equal(first_service)
    end
  end
end

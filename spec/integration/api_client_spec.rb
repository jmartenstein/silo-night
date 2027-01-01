require 'spec_helper'
require 'api_client'

# this file manages a suite of integration tests, which tests the API Client's
# resiliency with interacting with external services (such as TMDB); even though
# it is grouped with unit tests, it needs to be tagged as an integration test

RSpec.describe ApiClient, :integration do
  let(:base_url) { 'https://www.google.com' }
  let(:client) { ApiClient.new(base_url) }

  describe '#get' do
    it 'returns successful response', vcr: { record: :new_episodes } do
      response = client.get('')
      expect(response.status).to eq(200)
    end


    it 'retries on 429' do
      # Need to allow sleep to be mocked to avoid slow tests
      allow(client).to receive(:sleep)

      stub_request(:get, "#{base_url}/rate-limited")
        .to_return(status: 429, headers: { 'Retry-After' => '1' }).then
        .to_return(status: 200, body: 'ok after retry')

      response = client.get('rate-limited')
      expect(response.status).to eq(200)
      expect(response.body).to eq('ok after retry')
      expect(client).to have_received(:sleep).with(1)
    end

    it 'retries on 500' do
      allow(client).to receive(:sleep)

      stub_request(:get, "#{base_url}/server-error")
        .to_return(status: 500).then
        .to_return(status: 200, body: 'ok after 500')

      response = client.get('server-error')
      expect(response.status).to eq(200)
      expect(response.body).to eq('ok after 500')
      expect(client).to have_received(:sleep).with(2) # First retry delay is 2^1 * RETRY_DELAY = 2
    end

    it 'gives up after max retries' do
      allow(client).to receive(:sleep)

      stub_request(:get, "#{base_url}/persistent-error")
        .to_return(status: 500)

      response = client.get('persistent-error')
      expect(response.status).to eq(500)
      expect(client).to have_received(:sleep).exactly(3).times
    end

    it 'gracefully handles connection errors' do
      allow(client).to receive(:sleep)

      stub_request(:get, "#{base_url}/conn-error")
        .to_raise(Faraday::ConnectionFailed.new('failed'))

      response = client.get('conn-error')
      expect(response).to be_nil
      expect(client).to have_received(:sleep).exactly(3).times
    end

    it 'configures explicit timeout and open_timeout on the Faraday connection' do
      fast_client = ApiClient.new(base_url, {}, {}, timeout: 2, open_timeout: 1, max_retries: 0)

      expect(fast_client.connection.options.timeout).to eq(2)
      expect(fast_client.connection.options.open_timeout).to eq(1)
      expect(fast_client.max_retries).to eq(0)
    end

    it 'does not retry or sleep on 500 when max_retries is 0' do
      fast_client = ApiClient.new(base_url, {}, {}, timeout: 2, open_timeout: 1, max_retries: 0)
      allow(fast_client).to receive(:sleep)

      stub_request(:get, "#{base_url}/fast-500").to_return(status: 500)

      response = fast_client.get('fast-500')
      expect(response.status).to eq(500)
      expect(fast_client).not_to have_received(:sleep)
    end

    it 'does not retry or sleep on 429 when max_retries is 0' do
      fast_client = ApiClient.new(base_url, {}, {}, timeout: 2, open_timeout: 1, max_retries: 0)
      allow(fast_client).to receive(:sleep)

      stub_request(:get, "#{base_url}/fast-429")
        .to_return(status: 429, headers: { 'Retry-After' => '5' })

      response = fast_client.get('fast-429')
      expect(response.status).to eq(429)
      expect(fast_client).not_to have_received(:sleep)
    end

    it 'returns nil immediately on timeout without sleeping when max_retries is 0' do
      fast_client = ApiClient.new(base_url, {}, {}, timeout: 2, open_timeout: 1, max_retries: 0)
      allow(fast_client).to receive(:sleep)

      stub_request(:get, "#{base_url}/slow").to_timeout

      response = fast_client.get('slow')
      expect(response).to be_nil
      expect(fast_client).not_to have_received(:sleep)
    end

    it 'reuses a persistent Net::HTTP connection across consecutive requests' do
      stub_request(:get, "#{base_url}/first").to_return(status: 200, body: 'one')
      stub_request(:get, "#{base_url}/second").to_return(status: 200, body: 'two')

      seen_http_ids = []
      allow_any_instance_of(Net::HTTP).to receive(:request).and_wrap_original do |method, *args, &block|
        seen_http_ids << method.receiver.object_id
        method.call(*args, &block)
      end

      first = client.get('first')
      second = client.get('second')

      expect(first.body).to eq('one')
      expect(second.body).to eq('two')
      expect(seen_http_ids.size).to eq(2)
      expect(seen_http_ids.uniq.size).to eq(1)
    end

    it 'safely serves concurrent requests from its persistent connection pool' do
      stub_request(:get, "#{base_url}/concurrent").to_return(status: 200, body: 'ok')

      threads = 6.times.map do
        Thread.new { client.get('concurrent') }
      end

      responses = threads.map(&:value)
      expect(responses.map(&:status)).to all(eq(200))
      expect(responses.map(&:body)).to all(eq('ok'))
    end
  end
end

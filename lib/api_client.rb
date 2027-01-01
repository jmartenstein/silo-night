require 'faraday'
require 'faraday/adapter/net_http'
require 'json'

class ApiClient
  MAX_RETRIES = 3
  RETRY_DELAY = 1 # second
  DEFAULT_TIMEOUT = 5
  DEFAULT_OPEN_TIMEOUT = 2
  POOL_SIZE = 5
  POOL_TIMEOUT = 5
  KEEP_ALIVE_TIMEOUT = 30

  class HttpPool
    def initialize(size:, timeout:, &creator)
      @size = size
      @timeout = timeout
      @creator = creator
      @available = []
      @created = 0
      @mutex = Mutex.new
      @cv = ConditionVariable.new
    end

    def with
      conn = checkout
      begin
        yield conn
      ensure
        checkin(conn)
      end
    end

    private

    def checkout
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @timeout
      @mutex.synchronize do
        loop do
          return @available.pop unless @available.empty?

          if @created < @size
            @created += 1
            break
          end

          remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
          if remaining <= 0
            raise Faraday::TimeoutError, "Timed out waiting for persistent HTTP connection after #{@timeout}s"
          end

          @cv.wait(@mutex, remaining)
        end
      end

      begin
        @creator.call
      rescue StandardError
        @mutex.synchronize do
          @created -= 1
          @cv.signal
        end
        raise
      end
    end

    def checkin(conn)
      @mutex.synchronize do
        @available.push(conn)
        @cv.signal
      end
    end
  end

  class PersistentNetHttpAdapter < Faraday::Adapter::NetHttp
    def initialize(app = nil, opts = {}, &block)
      super
      @pools = {}
      @pools_mutex = Mutex.new
    end

    def connection(env)
      pool = pool_for(env)
      pool.with do |http|
        configure_request(http, env[:request])
        yield http
      end
    end

    private

    def pool_for(env)
      port = env[:url].port || (env[:url].scheme == 'https' ? 443 : 80)
      key = [env[:url].scheme, env[:url].hostname, port]

      @pools_mutex.synchronize do
        @pools[key] ||= HttpPool.new(size: POOL_SIZE, timeout: POOL_TIMEOUT) do
          build_connection(env).tap do |http|
            http.keep_alive_timeout = KEEP_ALIVE_TIMEOUT if http.respond_to?(:keep_alive_timeout=)
          end
        end
      end
    end

    def request_with_wrapped_block(http, env)
      retried_stale = false
      begin
        http.start unless http.started?
        http.request(create_request(env)) do |response|
          save_http_response(env, response)

          if block_given?
            response.read_body do |chunk|
              yield(chunk)
            end
          end
        end
      rescue EOFError, IOError, Errno::ECONNRESET, Errno::EPIPE
        close_quietly(http)
        raise if retried_stale || env[:method] != :get

        retried_stale = true
        retry
      rescue StandardError
        close_quietly(http)
        raise
      end
    end

    def close_quietly(http)
      http.finish if http.started?
    rescue IOError
      nil
    end
  end

  attr_reader :connection, :timeout, :open_timeout, :max_retries

  def initialize(
    base_url,
    headers = {},
    params = {},
    timeout: DEFAULT_TIMEOUT,
    open_timeout: DEFAULT_OPEN_TIMEOUT,
    max_retries: MAX_RETRIES
  )
    @timeout = timeout
    @open_timeout = open_timeout
    @max_retries = max_retries

    @connection = Faraday.new(url: base_url) do |faraday|
      faraday.request :url_encoded
      faraday.adapter PersistentNetHttpAdapter
      faraday.headers.merge!(headers)
      faraday.params.merge!(params)
      faraday.options.timeout = @timeout if @timeout
      faraday.options.open_timeout = @open_timeout if @open_timeout
    end
  end

  def get(path, params = {})
    retries = 0
    begin
      loop do
        response = @connection.get(path, params)

        if response.status == 429
          # Handle Rate Limiting
          retry_after = response.headers['Retry-After']&.to_i || (RETRY_DELAY * (2**retries))
          if retries < @max_retries
            retries += 1
            sleep(retry_after)
            next # Loop again
          end
        elsif response.status >= 500
          # Handle Transient Server Errors
          if retries < @max_retries
            retries += 1
            sleep(RETRY_DELAY * (2**retries))
            next # Loop again
          end
        end

        return response
      end
    rescue Faraday::Error
      # Handle Connection & Timeout Errors
      if retries < @max_retries
        retries += 1
        sleep(RETRY_DELAY * (2**retries))
        retry
      end
      nil
    end
  end
end

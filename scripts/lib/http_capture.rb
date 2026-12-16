require "digest"
require "fileutils"
require "json"
require "net/http"
require "uri"

# Shared HTTP capture client with optional SHA-256 disk caching, polite per-request
# delays, redirect following, 429/5xx Retry-After handling, and transient retries.
module HttpCapture
  class Client
    DEFAULT_HEADERS = { "User-Agent" => "Mozilla/5.0", "Accept" => "application/json" }.freeze

    def initialize(
      cache_dir: nil,
      cache_ext: "",
      refresh: false,
      headers: DEFAULT_HEADERS,
      delay: 0,
      open_timeout: 15,
      read_timeout: 30,
      retries: 0,
      min_retry_after: 30,
      retry_on_rate_limit: true,
      retry_on_5xx: true,
      retry_on_error: false,
      backoff: nil,
      warn_on_rate_limit: false,
      max_redirects: 0
    )
      @cache_dir = cache_dir
      @cache_ext = cache_ext
      @refresh = refresh
      @headers = headers
      @delay = delay
      @open_timeout = open_timeout
      @read_timeout = read_timeout
      @retries = retries
      @min_retry_after = min_retry_after
      @retry_on_rate_limit = retry_on_rate_limit
      @retry_on_5xx = retry_on_5xx
      @retry_on_error = retry_on_error
      @backoff = backoff
      @warn_on_rate_limit = warn_on_rate_limit
      @max_redirects = max_redirects
    end

    def get(url, delay: @delay, headers: @headers)
      cache = cache_path(url)
      return File.read(cache, encoding: "UTF-8") if cache && !@refresh && File.file?(cache)

      body = fetch_with_retries(url, delay: delay, headers: headers)
      if cache
        FileUtils.mkdir_p(@cache_dir)
        File.write(cache, body)
      end
      body
    end

    def json(url, **options)
      JSON.parse(get(url, **options))
    end

    def reachable?(host, port: 443, open_timeout: 10, read_timeout: 10)
      Net::HTTP.start(host, port, use_ssl: port == 443, open_timeout: open_timeout, read_timeout: read_timeout) do |http|
        http.head("/").is_a?(Net::HTTPResponse)
      end
    rescue StandardError
      false
    end

    private

    def cache_path(url)
      return nil unless @cache_dir

      File.join(@cache_dir, "#{Digest::SHA256.hexdigest(url)}#{@cache_ext}")
    end

    def fetch_with_retries(url, delay:, headers:)
      attempts = 0
      loop do
        begin
          sleep delay if delay&.positive?
          response = request_once(url, headers: headers, remaining_redirects: @max_redirects)
          if retryable_response?(response)
            attempts += 1
            raise "#{url} returned #{response.code} too often" if attempts > @retries

            wait = [ response["Retry-After"].to_i, @min_retry_after ].max
            warn "Rate limited on #{url}; waiting #{wait}s" if @warn_on_rate_limit
            sleep wait if wait.positive?
            next
          end
          raise "#{url} returned #{response.code}" unless response.is_a?(Net::HTTPSuccess)

          return response.body.dup.force_encoding("UTF-8")
        rescue StandardError
          raise unless @retry_on_error

          attempts += 1
          raise if attempts > @retries

          wait = @backoff&.call(attempts)
          sleep wait if wait&.positive?
        end
      end
    end

    def retryable_response?(response)
      return false if @retries <= 0

      (@retry_on_rate_limit && response.is_a?(Net::HTTPTooManyRequests)) ||
        (@retry_on_5xx && response.is_a?(Net::HTTPServerError))
    end

    def request_once(url, headers:, remaining_redirects:)
      uri = URI(url)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
        open_timeout: @open_timeout, read_timeout: @read_timeout) do |http|
        http.get(uri.request_uri, headers)
      end
      if response.is_a?(Net::HTTPRedirection) && remaining_redirects.positive?
        return request_once(URI.join(url, response.fetch("location")).to_s, headers: headers, remaining_redirects: remaining_redirects - 1)
      end
      response
    end
  end
end

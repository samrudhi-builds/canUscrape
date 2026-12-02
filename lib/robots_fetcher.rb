# frozen_string_literal: true

require "net/http"
require "openssl"
require "timeout"
require_relative "robots_policy"

class RobotsFetcher
  class Error < StandardError; end

  MAX_BYTES = 512 * 1024
  MAX_REDIRECTS = 5
  REDIRECTS = %w[301 302 303 307 308].freeze
  Result = Struct.new(:url, :status, :body)

  def fetch(url)
    visited = []
    Timeout.timeout(30) do
      loop do
        visited << url
        Net::HTTP.start(url.hostname, url.port, use_ssl: url.scheme == "https",
                        open_timeout: 5, read_timeout: 10, write_timeout: 5, max_retries: 0, ignore_eof: false) do |http|
          request = Net::HTTP::Get.new(url.request_uri, "User-Agent" => "canUscrape-audit-bot",
                                                       "Accept-Encoding" => "identity")
          http.request(request) do |response|
            return Result.new(url, response.code, read_policy(response)) unless REDIRECTS.include?(response.code)

            raise Error, "robots.txt exceeded the five-redirect limit." if visited.size > MAX_REDIRECTS

            url = redirect_url(url, response["location"])
            raise Error, "robots.txt redirect loop." if visited.include?(url)

            # Leave the response block before Net::HTTP drains a redirect body.
            break
          end
        end
      end
    end
  rescue Timeout::Error, Errno::ETIMEDOUT
    raise Error, "robots.txt request timed out. Treat crawling as disallowed until a retry succeeds."
  rescue OpenSSL::SSL::SSLError
    raise Error, "TLS verification or handshake failed. Treat crawling as disallowed."
  rescue SocketError, SystemCallError, IOError, Net::ProtocolError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError
    raise Error, "Could not read robots.txt from the server. Treat crawling as disallowed."
  end

  private

  def redirect_url(base, location)
    if location.to_s.empty? || location.match?(/[[:space:][:cntrl:]]/)
      raise Error, "Invalid or missing robots.txt redirect location."
    end

    uri = RobotsPolicy.web_url(base.merge(location).to_s)
    raise Error, "Invalid robots.txt redirect URL." unless uri

    uri.fragment = nil
    uri
  rescue URI::Error, ArgumentError
    raise Error, "Invalid robots.txt redirect URL."
  end

  def read_policy(response)
    return unless response.is_a?(Net::HTTPSuccess)
    raise Error, "HTTP 206 returned a partial policy." if response.code == "206"
    raise Error, "Server returned HTML in place of robots.txt." if response.content_type == "text/html"
    unless [nil, "identity"].include?(response["content-encoding"]&.downcase)
      raise Error, "Unsupported robots.txt content encoding."
    end

    body = +"".b
    response.read_body do |chunk|
      raise Error, "robots.txt exceeds the 512 KiB audit limit." if body.bytesize + chunk.bytesize > MAX_BYTES

      body << chunk
    end
    body
  end
end

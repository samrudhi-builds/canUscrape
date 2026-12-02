# frozen_string_literal: true

gem "minitest", "~> 5.0"
require "minitest/autorun"
require "minitest/mock"
require "stringio"
require_relative "../bin/can_u_scrape"

class CliTest < Minitest::Test
  # Replace only the HTTP connection. The CLI still builds each request,
  # follows the Location header and consumes body chunks via Net::HTTP's API.
  def run_cli(args, *replies)
    @requests = []
    out = StringIO.new
    err = StringIO.new
    connect = lambda do |host, port, **settings, &session|
      requests = @requests
      http = Object.new
      http.define_singleton_method(:request) do |request, &read|
        requests << [host, port, request.path, request["User-Agent"], settings[:use_ssl]]
        reply = replies.shift
        raise "Unexpected HTTP request" unless reply
        raise reply if reply.is_a?(Exception)

        read.call(reply)
      end
      session.call(http)
    end
    code = Net::HTTP.stub(:start, connect) { CanUScrape.run(args, out: out, err: err) }
    assert_empty replies
    [code, out.string, err.string]
  end

  def response(code = "200", body = "", headers = {})
    reply = Net::HTTPResponse::CODE_TO_OBJ.fetch(code).new("1.1", code, "")
    headers.each { |key, value| reply[key] = value }
    reply.define_singleton_method(:read_body) { |&read| Array(body).each(&read) }
    reply
  end

  def test_fetches_only_the_policy_and_evaluates_original_path_query_and_agent
    body = "user-agent: *\ndisallow: /\nuser-agent: Reader\ndisallow: /news?sort=new$\nsitemap: https://maps.example/s.xml"
    code, out, err = run_cli(%w[-u Reader https://example.org:8443/news?sort=new#top], response("200", body))
    assert_equal 0, code
    assert_empty err
    assert_includes out, "Crawling:   disallowed"
    assert_includes out, "Rule:       Disallow: /news?sort=new$"
    assert_includes out, "https://maps.example/s.xml"
    assert_equal [["example.org", 8443, "/robots.txt", "canUscrape-audit-bot", true]], @requests
  end

  def test_second_argument_overrides_url_path
    code, out, = run_cli(%w[https://example.org/ignored /wanted], response)
    assert_equal 0, code
    assert_includes out, "Path:       /wanted"
    assert_includes out, "allowed (no matching rule)"
  end

  def test_robots_file_is_implicitly_allowed
    code, out, = run_cli(%w[https://example.org/robots.txt], response("200", "user-agent: *\ndisallow: /"))
    assert_equal 0, code
    assert_includes out, "implicitly allowed"
  end

  def test_five_redirects_including_relative_and_cross_host
    hops = %w[/first next https://cdn.example:8080/rules /moved rules/new].map { |loc| response("302", "", "Location" => loc) }
    code, out, = run_cli(%w[https://example.org/original], *hops, response("200", "user-agent: *\ndisallow: /original"))
    assert_equal 0, code
    assert_includes out, "Final URL:  https://cdn.example:8080/rules/new"
    assert_includes out, "Rule:       Disallow: /original"
    assert_equal %w[/robots.txt /first /next /rules /moved /rules/new], @requests.map { |r| r[2] }
  end

  def test_loop_redirect_limit_and_invalid_locations
    [%w[/robots.txt], %w[/1 /2 /3 /4 /5 /6], [nil], ["ftp://example.org/a"], ["https://name:pw@example.org/a"], ["/bad location"]].each do |locations|
      replies = locations.map { |loc| response("301", "", loc ? { "Location" => loc } : {}) }
      code, _, err = run_cli(%w[https://example.org], *replies)
      assert_equal 1, code
      assert_match(/redirect/i, err)
    end
  end

  def test_http_statuses_do_not_produce_a_false_policy_decision
    { "401" => /denied/, "403" => /denied/, "404" => /unavailable/, "410" => /unavailable/,
      "429" => /Rate limited/, "503" => /disallowed/, "304" => /No policy/ }.each do |status, message|
      code, out, err = run_cli(%w[https://example.org], response(status))
      assert_equal 1, code
      assert_includes out, status
      assert_match message, out + err
      refute_includes out, "Crawling:"
    end
  end

  def test_network_and_tls_failures
    [SocketError.new, Errno::ECONNREFUSED.new, Net::ReadTimeout.new,
     OpenSSL::SSL::SSLError.new, EOFError.new, Net::HTTPBadResponse.new, Net::HTTPHeaderSyntaxError.new].each do |failure|
      code, out, err = run_cli(%w[https://example.org], failure)
      assert_equal 1, code
      assert_match(/Treat crawling as disallowed/, err)
      refute_includes out, "Crawling:"
    end
  end

  def test_rejects_incomplete_or_unreadable_bodies
    [response("206"), response("200", "", "Content-Type" => "text/html; charset=UTF-8"),
     response("200", "", "Content-Encoding" => "br"),
     response("200", ["a" * RobotsFetcher::MAX_BYTES, "b"])].each do |reply|
      code, out, err = run_cli(%w[https://example.org], reply)
      assert_equal 1, code
      assert_match(/Audit error/, err)
      refute_includes out, "Crawling:"
    end
  end

  def test_accepts_full_limit_and_empty_success
    [response("204"), response("200", "#" * RobotsFetcher::MAX_BYTES)].each do |reply|
      code, out, = run_cli(%w[https://example.org], reply)
      assert_equal 0, code
      assert_includes out, "allowed (no matching rule)"
    end
  end

  def test_invalid_inputs_and_help_never_connect
    [[], %w[example.org], %w[ftp://example.org], %w[https://], %w[https://example.org:99999],
     %w[https://user:pass@example.org], %w[--user-agent XX/2 https://example.org],
     %w[https://example.org relative], %w[https://example.org /bad%xx],
     %w[https://example.org /a extra], ["https://example.org", "/\e[31m"]].each do |args|
      code, _, err = run_cli(args)
      assert_equal 2, code
      assert_includes err, "Usage:"
      assert_empty @requests
    end
    code, out, = run_cli(["--help"])
    assert_equal 0, code
    assert_includes out, "Usage:"
  end
end

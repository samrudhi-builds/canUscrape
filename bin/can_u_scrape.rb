#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../lib/robots_fetcher"

class CanUScrape
  def self.run(args, out: $stdout, err: $stderr, fetcher: RobotsFetcher.new)
    agent = "*"
    options = OptionParser.new do |opts|
      opts.banner = "Usage: can_u_scrape.rb [--user-agent TOKEN] URL [/path?query]"
      opts.on("-u", "--user-agent TOKEN", "Crawler product token to evaluate (default: *)") { |token| agent = token }
      opts.on("-h", "--help", "Show this help") { out.puts opts; return 0 }
    end
    args = options.parse(args)
    raise ArgumentError, "Supply a site URL and optionally one path." unless (1..2).cover?(args.size)
    raise ArgumentError, "Invalid crawler product token." unless RobotsPolicy::TOKEN.match?(agent)

    site = RobotsPolicy.web_url(args.first)
    raise ArgumentError, "Supply an absolute HTTP(S) URL without credentials." unless site

    path = args[1] || site.request_uri
    unless path.valid_encoding? && path.start_with?("/") && !path.match?(/[\p{Cc}\p{Cf}\p{Z}#]|%(?![\da-fA-F]{2})/)
      raise ArgumentError, "Supply a path starting with / and percent-encode spaces or fragments."
    end

    url = site.dup
    url.path, url.query, url.fragment = "/robots.txt", nil, nil
    out.puts "Policy:     #{url}"
    result = fetcher.fetch(url)
    out.puts "Final URL:  #{result.url}" if result.url != url
    out.puts "HTTP:       #{result.status}"
    case result.status.to_i
    when 200..299
      print_policy(out, result.body, agent, path)
      0
    when 404, 410
      out.puts "Policy unavailable. The site returned no robots.txt rules."
      1
    when 401, 403
      err.puts "Server denied the robots.txt request. Policy unknown."
      1
    when 429
      err.puts "Rate limited. Wait before trying again."
      1
    when 500..599
      err.puts "Policy unreachable. Treat crawling as disallowed until a retry succeeds."
      1
    else
      err.puts "No policy evaluated for this HTTP response."
      1
    end
  rescue OptionParser::ParseError, ArgumentError => e
    err.puts "Input error: #{e.message.dump[1...-1]}", options
    2
  rescue RobotsFetcher::Error => e
    err.puts "Audit error: #{e.message}"
    1
  end

  def self.print_policy(out, body, agent, path)
    policy = RobotsPolicy.new(body)
    out.puts "User-agent: #{agent}", "Path:       #{path}"
    if RobotsPolicy.normalize(path) == "/robots.txt"
      out.puts "Crawling:   allowed (robots.txt is implicitly allowed)"
    elsif (rule = policy.match(agent, path))
      out.puts "Crawling:   #{rule.allow? ? 'allowed' : 'disallowed'}", "Rule:       #{rule.kind.capitalize}: #{rule.pattern}"
    else
      out.puts "Crawling:   allowed (no matching rule)"
    end
    out.puts "Sitemaps:   #{policy.sitemaps.size}", policy.sitemaps.map { |url_string| "  #{url_string}" }
  end
  private_class_method :print_policy
end

exit CanUScrape.run(ARGV) if $PROGRAM_NAME == __FILE__

# frozen_string_literal: true

require "uri"

class RobotsPolicy
  TOKEN = /\A(?:[a-zA-Z_-]+|\*)\z/
  Group = Struct.new(:agents, :rules)

  # Normalize unreserved escapes and UTF-8. Encoded separators stay distinct
  # from structural ones, e.g. /a%2Fb and /a/b are different paths.
  def self.normalize(text)
    text.gsub(/%[\da-fA-F]{2}|[^\x00-\x7F]|[\$*]/) do |part|
      if part.start_with?("%")
        byte = part[1..].hex.chr
        byte.match?(/[a-zA-Z0-9._~-]/) ? byte : part.upcase
      else
        part.bytes.map { |byte| format("%%%02X", byte) }.join
      end
    end
  end

  class Rule
    attr_reader :kind, :pattern, :specificity

    def initialize(kind, pattern)
      @kind = kind
      @pattern = pattern
      @exact = pattern.end_with?("$")
      @parts = pattern.delete_suffix("$").split("*", -1).map { |part| RobotsPolicy.normalize(part) }
      @specificity = @parts.join("*").bytesize + (@exact ? 1 : 0)
    end

    # Match the literal pieces in order without turning remote text into a regexp.
    def matches?(path)
      first = @parts.first
      return false unless path.start_with?(first)
      return !@exact || path == first if @parts.one?

      last = @parts.last
      return false if @exact && !path.end_with?(last)

      offset = first.bytesize
      @parts[1...-1].each do |part|
        found = path.index(part, offset)
        return false unless found

        offset = found + part.bytesize
      end
      @exact ? offset <= path.bytesize - last.bytesize : !path.index(last, offset).nil?
    end

    def allow?
      @kind == "allow"
    end
  end

  attr_reader :sitemaps

  def initialize(body)
    @groups = []
    sitemaps = {}
    group = nil
    saw_rule = false

    body.b.delete_prefix("\uFEFF".b).split(/\r\n?|\n/).each do |line|
      line.force_encoding("UTF-8")
      next unless line.valid_encoding?

      field, separator, value = line.partition("#").first.partition(":")
      next if separator.empty?

      value = value.strip
      field = field.strip.downcase
      case field
      when "user-agent"
        next unless TOKEN.match?(value)

        if group.nil? || saw_rule
          group = Group.new([], [])
          @groups << group
          saw_rule = false
        end
        group.agents << value.downcase
      when "allow", "disallow"
        next unless group
        next unless value.empty? || (value.start_with?("/", "*") && !value.match?(/[\p{Cc}\p{Cf}\p{Z}]/))

        saw_rule = true
        group.rules << Rule.new(field, value) unless value.empty?
      when "sitemap"
        sitemaps[value] = true if self.class.web_url(value)
      end
    end
    @sitemaps = sitemaps.keys
  end

  def self.web_url(text)
    return if text.empty? || !text.ascii_only? || text.match?(/[[:space:][:cntrl:]]|%(?![a-fA-F0-9]{2})/)

    uri = URI.parse(text)
    uri if uri.is_a?(URI::HTTP) && !uri.host.to_s.empty? && !uri.userinfo && (1..65535).cover?(uri.port)
  rescue URI::Error, ArgumentError
    nil
  end

  def match(agent, target)
    groups = @groups.select { |group| group.agents.include?(agent.downcase) }
    groups = @groups.select { |group| group.agents.include?("*") } if groups.empty?
    path = self.class.normalize(target)
    groups.flat_map(&:rules).select { |rule| rule.matches?(path) }
          .max_by { |rule| [rule.specificity, rule.allow? ? 1 : 0] }
  end
end

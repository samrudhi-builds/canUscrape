# frozen_string_literal: true

gem "minitest", "~> 5.0"
require "minitest/autorun"
require_relative "../lib/robots_policy"

class PolicyTest < Minitest::Test
  def test_prefix_is_anchored_and_case_sensitive
    policy = RobotsPolicy.new("User-agent: *\nDisallow: /archive\n")
    assert_equal "disallow", policy.match("*", "/archive/2025").kind
    %w[/ /news /news/archive /Archive].each { |path| assert_nil policy.match("*", path) }
  end

  def test_consecutive_agents_and_repeated_groups
    policy = RobotsPolicy.new(<<~POLICY)
      User-agent: *
      Disallow: /
      User-agent: ExampleBot

      Sitemap: https://example.org/sitemap.xml
      User-agent: OtherBot
      Disallow: /one
      User-agent: EXAMPLEBOT
      Disallow: /two
    POLICY
    assert_equal "/one", policy.match("examplebot", "/one").pattern
    assert_equal "/two", policy.match("ExampleBot", "/two").pattern
    assert_nil policy.match("OtherBot", "/two")
    assert_nil policy.match("ExampleBot", "/three")
    assert_equal "/", policy.match("ExampleBotNews", "/three").pattern
  end

  def test_empty_rules_still_separate_groups
    policy = RobotsPolicy.new("user-agent: *\ndisallow: /\nuser-agent: ReadBot\ndisallow:\nuser-agent: NextBot\nallow: /x")
    assert_nil policy.match("ReadBot", "/x")
    assert_equal "allow", policy.match("NextBot", "/x").kind
  end

  def test_case_insensitive_fields_comments_and_line_endings
    policy = RobotsPolicy.new("\uFEFFDisallow: /orphan\r uSeR-AGENT : *\r\n\tDISALLOW : /books # note\nallow: /books/free\n")
    assert_nil policy.match("*", "/orphan")
    assert_equal "/books", policy.match("*", "/books/more").pattern
    assert_equal "allow", policy.match("*", "/books/free").kind
  end

  def test_longest_match_and_allow_ties_in_either_order
    ["allow: /news\ndisallow: /news", "disallow: /news\nallow: /news"].each do |tied|
      policy = RobotsPolicy.new("user-agent: *\n#{tied}\ndisallow: /news/drafts\nallow: /news/drafts/published")
      assert policy.match("*", "/news").allow?
      refute policy.match("*", "/news/drafts/a").allow?
      assert policy.match("*", "/news/drafts/published/a").allow?
    end
  end

  def test_wildcards_end_anchor_and_literal_punctuation
    policy = RobotsPolicy.new("user-agent: *\ndisallow: *.pdf$\nallow: /docs/*/index?view=*$")
    assert_nil policy.match("*", "/docXpdf")
    assert_nil policy.match("*", "/doc.pdf?print")
    assert_equal "*.pdf$", policy.match("*", "/one/two/doc.pdf").pattern
    assert policy.match("*", "/docs//index?view=").allow?
    assert policy.match("*", "/docs/topics/index?view=short").allow?
  end

  def test_anchored_suffix_can_occur_more_than_once_but_cannot_overlap
    policy = RobotsPolicy.new("user-agent: *\ndisallow: /abc*bc$\nallow: /abc*mid*end$")
    assert_nil policy.match("*", "/abc")
    assert policy.match("*", "/abc-mid-end-end").allow?
    assert_equal "/abc*bc$", policy.match("*", "/abcbc").pattern
  end

  def test_octets_escaped_unreserved_characters_and_encoded_separators
    policy = RobotsPolicy.new("user-agent: *\ndisallow: /café\ndisallow: /foo%2fbar\ndisallow: /literal%2A%24$")
    assert_equal "/café", policy.match("*", "/%63af%C3%a9").pattern
    assert_equal "/foo%2fbar", policy.match("*", "/foo%2Fbar").pattern
    assert_nil policy.match("*", "/foo/bar")
    assert_equal "/literal%2A%24$", policy.match("*", "/literal*$").pattern
    assert_nil policy.match("*", "/literal-anything")
  end

  def test_extracts_distinct_absolute_sitemaps_across_groups
    policy = RobotsPolicy.new(<<~POLICY)
      SITEMAP: https://example.org/maps/index.xml # main
      User-agent: ReadBot
      Sitemap: https://example.org/maps/index.xml
      Sitemap: /relative.xml
      Sitemap: file:///local.xml
      Sitemap: https://
      Disallow: /
      Sitemap: https://maps.example.org/en.xml?lang=en
    POLICY
    assert_equal ["https://example.org/maps/index.xml", "https://maps.example.org/en.xml?lang=en"], policy.sitemaps
    assert_nil policy.match("Other", "/")
  end

  def test_skips_malformed_lines_including_invalid_utf8_and_control_sequences
    policy = RobotsPolicy.new("user-agent: *\ndisallow: /\xff\ndisallow: /\e[31m\nbroken\ndisallow: /valid".b)
    assert_nil policy.match("*", "/")
    assert_equal "/valid", policy.match("*", "/valid").pattern
  end
end

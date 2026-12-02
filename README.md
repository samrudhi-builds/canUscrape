# canUscrape

canUscrape is a Ruby command-line tool for checking what a site's `robots.txt` asks a crawler to do. Give it a URL and it prints the crawling decision, the rule that explains it, and any sitemap URLs the site declares. It checks one path at a time and only requests the policy file and its redirects.

![Terminal audit of ruby-lang.org showing the matching Allow rule and the site's sitemap](docs/terminal.png)

## Install

Use Ruby with its standard HTTP and OpenSSL libraries. The project is tested with Ruby 3.4.10. The CLI needs no additional gems.

```sh
git clone https://github.com/samrudhi-builds/canUscrape.git
cd canUscrape
ruby bin/can_u_scrape.rb --help
```

## Usage

```sh
# Check the path in the URL against the wildcard user-agent group.
ruby bin/can_u_scrape.rb https://www.ruby-lang.org/en/

# Evaluate a named crawler's policy for a particular path and query.
ruby bin/can_u_scrape.rb --user-agent ExampleBot https://example.org '/news?lang=en'
```

A separate path overrides the path and query in the URL. Quote paths containing shell characters, and percent-encode spaces. Use an absolute HTTP or HTTPS URL without credentials. URL fragments are ignored. The audit request identifies itself as `canUscrape-audit-bot` regardless of the crawler selected for evaluation.

### Example output

Captured from Ruby's website on 2 December 2026. Its policy can change.

```text
Policy:     https://www.ruby-lang.org/robots.txt
HTTP:       200
User-agent: *
Path:       /en/
Crawling:   allowed
Rule:       Allow: /
Sitemaps:   1
  https://www.ruby-lang.org/sitemap.xml
```

## How rules are evaluated

- Crawler names match case-insensitively. All groups naming the selected crawler contribute rules. If none match, the wildcard groups apply.
- Paths match from the beginning and are case-sensitive. The longest matching rule wins, with `Allow` preferred on ties. Rules support `*` wildcards, a trailing `$` end marker, and percent-encoded paths.
- A path with no matching rule is allowed by the policy. The policy file itself is implicitly allowed.
- Absolute HTTP and HTTPS sitemap declarations are printed once each, in file order. They apply across crawler groups.

The matching rules come from the [Robots Exclusion Protocol (RFC 9309)](https://www.rfc-editor.org/rfc/rfc9309.html).

## Errors and limits

| Exit | Meaning |
| --- | --- |
| `0` | The audit produced a decision, including a disallow result, or help was displayed. |
| `1` | The audit could not evaluate a complete policy. Read the HTTP status or error message. |
| `2` | The command needs a valid URL, path or crawler token. |

A 404 or 410 means the server returned no policy file. A 401 or 403 means it refused the policy request. On a 429, wait before retrying. For server or network failures, treat crawling as disallowed until a later request succeeds.

Each invocation fetches a fresh policy and follows up to five HTTP redirects, including across hosts. Redirected rules apply to the original site's path. The request has a 30-second overall deadline. Partial responses, HTML responses labelled as such, and files larger than 512 KiB produce an audit error. Extensions such as `Crawl-delay`, sitemap contents and page-level robots directives are outside the audit.

## Responsible use

Use canUscrape to review published crawler guidance. An allow result grants no permission to collect data. A disallow result alone establishes neither the existence of a resource nor a security vulnerability. The CLI does not visit the evaluated path or test its access controls. Respect the site's terms and the scope of any authorized assessment.

## Tests

The tests use Minitest 5 and mock the HTTP connection. They run offline after Minitest is installed.

```sh
gem install minitest -v '~> 5.0'
ruby -Itest -e 'Dir["test/*_test.rb"].sort.each { |file| require_relative file }'
```

[MIT license](LICENSE.md)

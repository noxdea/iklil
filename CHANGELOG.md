# Changelog

## 0.1.2 — 2026-12-28

- Parse large XML feeds in 15 to 20% less time.
- Show the name of RSS authors given as `ada@example.com (Ada)` or `Ada <ada@example.com>`, and the address of Atom authors without a name.
- Date a channel by `pubDate`, `dc:date`, or `dcterms:modified` if it has no `lastBuildDate`, and an entry by `dcterms:issued`.
- Read feeds that should be UTF-8 but have only Windows-1252 accents, and repair punctuation that was converted as Latin-1.
- Decode Base64 text in Atom feeds, and leave out embedded binary data. Both were shown as Base64.
- Add `Entry#base_url`, the `xml:base` for relative links in the content.
- Read `modified`, `issued`, and `tagline` of Atom 0.3 feeds, use the `logo` of an Atom feed without an `icon`, and
  read the `managingEditor` of an RSS channel as its author.
- Use `itunes:subtitle` or `itunes:summary` for a channel without a description.

## 0.1.1 — 2026-12-24

- Add `Entry#image`, the widest picture that Media RSS, iTunes, an image enclosure, or JSON Feed offers.
- Use the description in a `media:group`, as in YouTube feeds, and `itunes:summary` when an entry has no other text.
- Read `dc:subject` as a category, and `atom:updated` and `dcterms:modified` of RSS items as the update date.
- Read articles with more than 10 KB of escaped characters. One such entry, common in GitHub release
  feeds, lost the whole feed.
- Add `Subscription#group`, so OPML groups survive import and export.
- Read podcast artwork into `Feed#icon`, `itunes:duration` into `Enclosure#duration`, and
  enclosures inside `media:group`. Durations are now always whole seconds.
- Keep the attributes of attribute-only extension elements such as `media:thumbnail`.
- Decode feeds in every declared encoding. Shift_JIS, EUC-JP, ISO-8859-1, and all other
  non-UTF-8 declarations produced mojibake or an error.
- Parse JSON Feed bytes that contain non-ASCII characters, version 1.0 `author` objects,
  attachment sizes, and non-string scalars.
- Repair bare `&`, undeclared prefixes, unescaped HTML, and truncation at any byte, and
  report the repair as a warning. OPML files get the same repair.
- Stop deleting the whole feed when its DOCTYPE has no internal subset, as in RSS 0.91.
- Decode all HTML 4 entities, and leave references inside CDATA untouched.
- Prefer RSS elements over namespaced elements of the same name, such as `atom:link`.
- Report a `description` that contains HTML markup, and an HTML Atom `summary` used as
  content, as `:html`.
- Use a permalink `guid` as `Entry#url` when `link` is missing.
- Resolve relative URLs that contain non-ASCII characters, and tolerate a relative `xml:base`.
- Report excessively nested feeds and dates without a year instead of raising
  `SystemStackError` or inventing a date.
- Stop loading the `cgi` library, which Ruby 4.0 no longer ships.
- Declare the REXML dependency, so that `require "iklil"` works under Bundler.

## 0.1.0 — 2026-09-21

- Initial release.

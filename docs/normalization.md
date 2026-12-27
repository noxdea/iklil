# Feed normalization

Iklil maps each supported input to the same `Feed`, `Entry`, and `Enclosure`
models. Missing values remain `nil`; malformed values add a warning to
`Feed#diagnostics` rather than aborting the complete feed. XML that had to be
repaired, such as a truncated download, adds the warning `repaired malformed XML`.

| Common field | RSS 2.0 / RSS 0.9x | RSS 1.0 | Atom 1.0 | JSON Feed |
| --- | --- | --- | --- | --- |
| `id` | `guid`, then `link`, then SHA-256 | `rdf:about`, then `link`, then SHA-256 | `id`, then link, then SHA-256 | `id`, then `url`, then SHA-256 |
| `title` | `title` | `title` | `title` | `title` |
| `published_at` | `pubDate`, `date`, `dcterms:issued` | `dc:date`, `dcterms:issued` | `published` | `date_published` |
| `updated_at` | `lastBuildDate`, then `dc:date`, `atom:updated`, or `dcterms:modified` | same | `updated` | `date_modified` |
| `authors` | name in `author` or `dc:creator`, such as `ada@example.com (Ada)`, or else the whole text; a channel's `managingEditor` | same | `name`, then `email` | `name`, then `url` |
| `Feed#updated_at` | `lastBuildDate`, then `pubDate`, `dc:date`, `dcterms:modified` | `dc:date`, then `dcterms:modified` | `updated` | `date_modified` |
| `summary` | `description`, then `itunes:summary`, then `media:description` | same | `summary`, then `media:description` | `summary` |
| `content` | `content:encoded`, then `summary` | same | `content`, then `summary` | `content_html`, then `content_text`, then `summary` |
| `content_type` | `:html` for `content:encoded` or a `description` that contains HTML markup, otherwise `:text` | same | `type="html"`/`xhtml` => `:html`, of whichever element supplied the content | `content_html` => `:html`, otherwise `:text` |
| `url` | `link`, then a permalink `guid` | `link` | alternate `link` | `url`, then `external_url` |
| `enclosures` | `enclosure`, `media:content` | same | `link rel="enclosure"` | `attachments` |
| `categories` | `category` and `dc:subject` | same | `category` | `tags` |
| `image` | widest of `media:thumbnail`, `media:content`, `itunes:image`, and an image `enclosure` | same | widest of `media:thumbnail`, `media:content`, and an image `link rel="enclosure"` | `image`, then `banner_image` |
| `Feed#icon` | `image/url`, then `itunes:image` | `image/url` | `icon`, then `logo` | `icon` |

Relative URLs are resolved against the caller's `base_url` and inherited
`xml:base` values. Links inside `content` stay as written; resolve them against
`Entry#base_url`, the `xml:base` that applies to the content, or without one against
the entry's `url`. `Enclosure#duration` is in whole seconds, and falls back to
`itunes:duration` for RSS.

Atom 0.3 feeds are read as Atom 1.0, with `modified`, `issued`, and `tagline` in place
of `updated`, `published`, and `subtitle`. Base64 text is decoded, and `content` is
`nil` for an embedded picture or other binary data.

Namespace fields not needed for the common model are kept in `Entry#extensions`
under their original qualified name. Text becomes a `String`. An element with
child elements, or with attributes but no text, becomes a `Hash`. Repeated
elements become an `Array`.

# frozen_string_literal: true

module Iklil
  class Parser
    ROOT_TAG = /\A(?>\s+|<\?.*?\?>|<!--.*?-->|<!DOCTYPE[^>\[]*(?:\[.*?\]\s*)?>)*+<([A-Za-z_][\w:.-]*)([^>]*)/im
    HTML_MARKUP = %r{
      </?(?:a|abbr|b|blockquote|br|code|del|div|dl|em|figure|h[1-6]|hr|i|iframe|img|li|ol|p|pre|q|s|small|span|strong|sub|sup|table|td|th|tr|u|ul|video)(?:\s[^<>]*)?/?> |
      &(?:\#\d+|\#x\h+|[a-z][a-z0-9]*);
    }ix
    IMAGE_URL = /\.(?:avif|gif|jpe?g|png|webp)(?:\?|\z)/i
    HTML_TYPES = %w[html xhtml text/html application/xhtml+xml].freeze

    class << self
      def parse(bytes, base_url:, encoding:)
        data = bytes.respond_to?(:read) ? bytes.read : bytes
        return parse_json(data, base_url: base_url) if json_object?(data)

        document, repaired = XML.document(Preprocess.call(data, encoding: encoding))
        root = document.root
        return empty_feed(detect(data), "feed has no root element") unless root

        feed = case XML.local_name(root)
               when "rss" then parse_rss(root, base_url: base_url)
               when "RDF", "rdf" then parse_rss1(root, base_url: base_url)
               when "feed" then parse_atom(root, base_url: base_url)
               else return empty_feed(nil, "unsupported feed root #{root.name.inspect}")
               end
        return feed unless repaired

        feed.with(diagnostics: [Diagnostic.new(severity: :warning, message: "repaired malformed XML", path: nil), *feed.diagnostics])
      rescue JSON::ParserError => error
        empty_feed(:json_feed, "invalid JSON Feed: #{error.message}")
      rescue REXML::ParseException => error
        empty_feed(detect(data), "invalid XML: #{error.message}")
      rescue SystemStackError
        empty_feed(detect(data), "feed is nested too deeply")
      rescue StandardError => error
        empty_feed(detect(data), "could not parse feed: #{error.message}")
      end

      def detect(bytes)
        data = (bytes.respond_to?(:read) ? bytes.read : bytes).to_s
        if json_object?(data)
          return :json_feed if json_feed?(JSON.parse(json_text(data)))

          return nil
        end

        text = Preprocess.decode(Preprocess.strip_bom(data.b), Preprocess.sniff_encoding(data))
        name, attributes = text.match(ROOT_TAG)&.captures
        case name&.split(":")&.last
        when "rss"
          attributes[/\bversion\s*=\s*["']([^"']+)/i, 1].to_s.start_with?("0.9") ? :rss09 : :rss2
        when "RDF", "rdf"
          :rss1
        when "feed"
          :atom
        end
      rescue JSON::ParserError
        json_text(data).match?(%r{"version"\s*:\s*"https?:\\?/\\?/jsonfeed\.org\\?/version\\?/1}i) ? :json_feed : nil
      end

      private

      def json_object?(data)
        data.to_s.b.match?(/\A(?:\xEF\xBB\xBF)?\s*\{/n)
      end

      def json_feed?(value)
        value.is_a?(Hash) && value["version"].to_s.match?(%r{jsonfeed\.org/version/1})
      end

      def json_text(data)
        Preprocess.strip_bom(data.to_s.b).force_encoding(Encoding::UTF_8).scrub("\uFFFD")
      end

      def parse_rss(root, base_url:)
        diagnostics = []
        channel = XML.child(root, "channel") || root
        feed_base = XML.base_url(base_url, channel)
        items = XML.children(channel, "item")
        items = XML.children(root, "item") if items.empty?
        entries = items.map.with_index do |item, index|
          rss_entry(item, base_url: XML.base_url(feed_base, item), diagnostics: diagnostics, path: "channel/item[#{index}]")
        end
        self_url = XML.children(channel).filter_map do |node|
          next unless XML.local_name(node) == "link" && XML.attribute(node, "rel") == "self"

          XML.resolve_url(XML.attribute(node, "href"), feed_base)
        end.first
        Feed.new(
          title: XML.deep_text(XML.child(channel, "title")),
          subtitle: XML.markup(XML.child(channel, "description") || XML.child(channel, "subtitle") || XML.child(channel, "summary")),
          url: self_url || feed_base,
          site_url: XML.resolve_url(XML.path_text(channel, "link"), feed_base),
          updated_at: date_value(first_text(channel, %w[lastBuildDate pubDate date modified updated]), diagnostics, "channel/lastBuildDate"),
          language: XML.path_text(channel, "language"),
          icon: rss_icon(channel, feed_base),
          authors: rss_authors(channel),
          entries: entries,
          format: root.attributes["version"].to_s.start_with?("0.9") ? :rss09 : :rss2,
          diagnostics: diagnostics
        )
      end

      def parse_rss1(root, base_url:)
        diagnostics = []
        channel = XML.child(root, "channel") || root
        feed_base = XML.base_url(base_url, channel)
        entries = XML.children(root, "item").map.with_index do |item, index|
          rss_entry(item, base_url: XML.base_url(feed_base, item), diagnostics: diagnostics, path: "item[#{index}]")
        end
        Feed.new(
          title: XML.deep_text(XML.child(channel, "title")),
          subtitle: XML.markup(XML.child(channel, "description") || XML.child(channel, "subtitle") || XML.child(channel, "summary")),
          url: feed_base,
          site_url: XML.resolve_url(XML.path_text(channel, "link"), feed_base),
          updated_at: date_value(first_text(channel, %w[date modified]), diagnostics, "channel/date"),
          language: XML.path_text(channel, "language"),
          icon: rss_icon(root, feed_base),
          authors: rss_authors(channel),
          entries: entries,
          format: :rss1,
          diagnostics: diagnostics
        )
      end

      def parse_atom(root, base_url:)
        diagnostics = []
        feed_base = XML.base_url(base_url, root)
        links = XML.children(root, "link")
        self_url = links.find { |link| XML.attribute(link, "rel").to_s == "self" }
        site_url = links.find { |link| [nil, "alternate"].include?(XML.attribute(link, "rel")) }
        entries = XML.children(root, "entry").map.with_index do |entry, index|
          atom_entry(entry, base_url: XML.base_url(feed_base, entry), diagnostics: diagnostics, path: "entry[#{index}]")
        end
        Feed.new(
          title: atom_line(XML.child(root, "title")),
          subtitle: atom_line(XML.child(root, "subtitle") || XML.child(root, "tagline")),
          url: XML.resolve_url(XML.attribute(self_url, "href"), feed_base) || feed_base,
          site_url: XML.resolve_url(XML.attribute(site_url, "href"), feed_base),
          updated_at: date_value(first_text(root, %w[updated modified]), diagnostics, "updated"),
          language: XML.attribute(root, "lang"),
          icon: XML.resolve_url(first_text(root, %w[icon logo]), feed_base),
          authors: atom_authors(root),
          entries: entries,
          format: :atom,
          diagnostics: diagnostics
        )
      end

      def parse_json(bytes, base_url:)
        diagnostics = []
        value = JSON.parse(json_text(bytes))
        return empty_feed(nil, "JSON document is not JSON Feed 1.x") unless json_feed?(value)

        feed_base = base_url
        entries = Array(value["items"]).each_with_index.each_with_object([]) do |(item, index), result|
          if item.is_a?(Hash)
            result << json_entry(item, base_url: feed_base, diagnostics: diagnostics, path: "items[#{index}]")
          else
            diagnostics << Diagnostic.new(severity: :warning, message: "item is not an object", path: "items[#{index}]")
          end
        end
        Feed.new(
          title: json_string(value["title"]), subtitle: json_string(value["description"]),
          url: XML.resolve_url(json_string(value["feed_url"]), feed_base) || feed_base,
          site_url: XML.resolve_url(json_string(value["home_page_url"]), feed_base),
          updated_at: date_value(value["date_modified"], diagnostics, "date_modified"),
          language: json_string(value["language"]), icon: XML.resolve_url(json_string(value["icon"]), feed_base),
          authors: json_authors(value["authors"] || value["author"]),
          entries: entries, format: :json_feed, diagnostics: diagnostics
        )
      end

      def rss_entry(item, base_url:, diagnostics:, path:)
        guid_node = XML.child(item, "guid")
        guid = XML.text(guid_node) || XML.attribute(item, "about")
        link = XML.resolve_url(XML.path_text(item, "link") || permalink(guid_node), base_url)
        encoded = XML.child(item, "encoded")
        media = media_nodes(item)
        summary = XML.markup(XML.child(item, "description") || XML.child(item, "summary") || media_description(media))
        content = encoded ? XML.markup(encoded) : summary
        content_type = encoded || content&.match?(HTML_MARKUP) ? :html : :text
        published = first_text(item, %w[pubDate date issued])
        updated = first_text(item, %w[lastBuildDate date updated modified])
        Entry.new(
          id: guid || link || stable_id(item, content), title: XML.deep_text(XML.child(item, "title")), url: link,
          summary: summary, content: content, content_type: content_type,
          published_at: date_value(published, diagnostics, "#{path}/pubDate"),
          updated_at: date_value(updated, diagnostics, "#{path}/lastBuildDate"), authors: rss_authors(item),
          categories: %w[category subject].flat_map { |name| XML.children(item, name).filter_map { |node| XML.text(node) } }.uniq,
          enclosures: rss_enclosures(item, base_url),
          extensions: XML.extension_values(item, known: %w[title link guid description pubDate date lastBuildDate author category enclosure]),
          image: media_image(media, base_url), base_url: content_base(encoded || item, base_url)
        )
      end

      def atom_entry(entry, base_url:, diagnostics:, path:)
        links = XML.children(entry, "link")
        link = links.find { |node| [nil, "alternate"].include?(XML.attribute(node, "rel")) }
        media = media_nodes(entry)
        body = XML.child(entry, "content")
        summary, summary_type = atom_text(XML.child(entry, "summary") || media_description(media))
        content, content_type = atom_text(body)
        content, content_type = summary, summary_type if content.nil?
        Entry.new(
          id: XML.path_text(entry, "id") || XML.resolve_url(XML.attribute(link, "href"), base_url) || stable_id(entry, content),
          title: atom_line(XML.child(entry, "title")), url: XML.resolve_url(XML.attribute(link, "href"), base_url),
          summary: summary, content: content, content_type: content_type,
          published_at: date_value(first_text(entry, %w[published issued]), diagnostics, "#{path}/published"),
          updated_at: date_value(first_text(entry, %w[updated modified]), diagnostics, "#{path}/updated"),
          authors: atom_authors(entry), categories: XML.children(entry, "category").filter_map { |node| XML.attribute(node, "term") || XML.text(node) },
          enclosures: links.filter_map do |node|
            next unless XML.attribute(node, "rel") == "enclosure"
            Enclosure.new(url: XML.resolve_url(XML.attribute(node, "href"), base_url), type: XML.attribute(node, "type"), length: integer(XML.attribute(node, "length")), duration: nil, title: XML.attribute(node, "title"))
          end,
          extensions: XML.extension_values(entry, known: %w[id title link summary content published updated author category]),
          image: media_image(media, base_url), base_url: content_base(body || entry, base_url)
        )
      end

      def json_entry(item, base_url:, diagnostics:, path:)
        html = json_string(item["content_html"])
        summary = json_string(item["summary"])
        content = html || json_string(item["content_text"]) || summary
        content_type = html ? :html : :text
        url = XML.resolve_url(json_string(item["url"]) || json_string(item["external_url"]), base_url)
        attachments = Array(item["attachments"]).filter_map do |attachment|
          next unless attachment.is_a?(Hash) && attachment["url"]
          Enclosure.new(url: XML.resolve_url(attachment["url"], base_url), type: json_string(attachment["mime_type"]), length: integer(attachment["size_in_bytes"]), duration: seconds(attachment["duration_in_seconds"]), title: json_string(attachment["title"]))
        end
        Entry.new(
          id: json_string(item["id"]) || url || stable_id(item, content),
          title: json_string(item["title"]), url: url, summary: summary, content: content,
          content_type: content_type, published_at: date_value(item["date_published"], diagnostics, "#{path}/date_published"),
          updated_at: date_value(item["date_modified"], diagnostics, "#{path}/date_modified"), authors: json_authors(item["authors"] || item["author"]),
          categories: Array(item["tags"]).filter_map { |tag| json_string(tag) }, enclosures: attachments,
          extensions: item.reject { |key, _| %w[id title url content_html content_text summary date_published date_modified author authors tags attachments].include?(key) },
          image: XML.resolve_url(json_string(item["image"]) || json_string(item["banner_image"]), base_url)
        )
      end

      def first_text(element, names)
        names.lazy.filter_map { |name| XML.path_text(element, name) }.first
      end

      def rss_authors(element)
        %w[author creator managingEditor].flat_map { |name| XML.children(element, name).filter_map { |node| XML.text(node) } }.map { |value| author_name(value) }.uniq
      end

      # RSS 2.0 authors are addresses such as "ada@example.com (Ada)".
      def author_name(value)
        name = value[/\A[^\s@()]+@[^\s@()]+\s*\((.+)\)\z/, 1] || value[/\A([^<>()]+?)\s*[<(][^\s@<>()]+@[^\s@<>()]+[>)]\z/, 1]
        name ? name.strip.delete_prefix('"').delete_suffix('"') : value
      end

      def atom_authors(element)
        XML.children(element, "author").filter_map do |author|
          XML.deep_text(XML.child(author, "name")) || XML.text(author) || XML.path_text(author, "email")
        end.uniq
      end

      def json_authors(author)
        (author.is_a?(Hash) ? [author] : Array(author)).filter_map { |value| value.is_a?(Hash) ? (value["name"] || value["url"]) : value }.map(&:to_s).reject(&:empty?).uniq
      end

      def json_string(value)
        value.to_s if value.is_a?(String) || value.is_a?(Numeric)
      end

      def atom_text(node)
        return [nil, :text] unless node

        type = XML.attribute(node, "type").to_s.downcase
        if base64?(node, type)
          value = decoded(node)
          return [value, value&.match?(HTML_MARKUP) ? :html : :text]
        end
        [XML.markup(node), HTML_TYPES.include?(type) || node.has_elements? ? :html : :text]
      end

      def atom_line(node)
        node && base64?(node, XML.attribute(node, "type").to_s.downcase) ? decoded(node) : XML.deep_text(node)
      end

      # Atom 1.0 encodes media other than text and XML, and Atom 0.3 whatever says so.
      def base64?(node, type)
        return false if node.has_elements?

        XML.attribute(node, "mode") == "base64" || (type.include?("/") && !type.match?(%r{\Atext/|[/+]xml\b|html}) && XML.text(node).to_s.match?(%r{\A[\w+/\s]+={0,2}\z}))
      end

      # Pictures and other binary data are no text to show.
      def decoded(node)
        value = XML.text(node).to_s.unpack1("m").force_encoding(Encoding::UTF_8)
        value.strip if value.valid_encoding? && value.match?(/\S/) && !value.include?("\0")
      end

      # The address that xml:base declares for relative links in the content.
      def content_base(node, base_url)
        declared = node
        declared = declared.parent until !declared.is_a?(REXML::Element) || XML.attribute(declared, "base")
        XML.base_url(base_url, node) if declared.is_a?(REXML::Element)
      end

      # RSS 2.0 makes a guid the item's address unless isPermaLink says otherwise.
      def permalink(guid)
        value = XML.text(guid)
        value if value&.match?(%r{\Ahttps?://}i) && XML.attribute(guid, "isPermaLink").to_s.downcase != "false"
      end

      def rss_icon(element, base_url)
        value = XML.children(element, "image").filter_map { |image| XML.path_text(image, "url") || XML.attribute(image, "href") }.first
        XML.resolve_url(value, base_url)
      end

      def rss_enclosures(item, base_url)
        duration = XML.path_text(item, "duration")
        nodes = XML.children(item) + XML.children(item, "group").flat_map { |group| XML.children(group) }
        nodes.filter_map do |node|
          next unless %w[enclosure content].include?(XML.local_name(node)) && (node.name == "enclosure" || XML.attribute(node, "url"))
          Enclosure.new(url: XML.resolve_url(XML.attribute(node, "url"), base_url), type: XML.attribute(node, "type"), length: integer(XML.attribute(node, "length") || XML.attribute(node, "fileSize")), duration: seconds(XML.attribute(node, "duration") || duration), title: XML.attribute(node, "title"))
        end
      end

      # The children of an entry, and what Media RSS nests in its groups and contents.
      def media_nodes(entry, parent = entry)
        XML.children(parent).flat_map do |node|
          nested = %w[group content].include?(XML.local_name(node)) && node.prefix != entry.prefix
          nested ? [node, *media_nodes(entry, node)] : [node]
        end
      end

      def media_description(nodes)
        nodes.find { |node| XML.local_name(node) == "description" }
      end

      # The widest picture that a feed offers for an entry.
      def media_image(nodes, base_url)
        images = nodes.filter_map { |node| (url = image_url(node)) && [XML.attribute(node, "width").to_i, url] }
        XML.resolve_url(images.max_by(&:first)&.last, base_url)
      end

      def image_url(node)
        name = XML.local_name(node)
        url = XML.attribute(node, "url") || XML.attribute(node, "href")
        return url || XML.path_text(node, "url") if %w[thumbnail image].include?(name)
        return unless url && (%w[content enclosure].include?(name) || XML.attribute(node, "rel") == "enclosure")

        kind = XML.attribute(node, "medium") || XML.attribute(node, "type")
        url if kind ? kind.start_with?("image") : url.match?(IMAGE_URL)
      end

      def date_value(value, diagnostics, path)
        return nil if value.nil? || value.to_s.strip.empty?

        date = DateTime.parse(value.to_s)
        # DateTime.parse fills in the current date for a bare weekday or time.
        raise ArgumentError if (Date._parse(value.to_s).keys & %i[year cwyear]).empty?

        date.to_time
      rescue ArgumentError, TypeError
        diagnostics << Diagnostic.new(severity: :warning, message: "invalid date #{value.inspect}", path: path)
        nil
      end

      def integer(value)
        value.to_i if value.to_s.match?(/\A\s*\d{1,18}\s*\z/)
      end

      # Accepts seconds, MM:SS, and HH:MM:SS.
      def seconds(value)
        return unless value.to_s.match?(/\A\s*(?:\d{1,9}:){0,2}\d{1,9}(?:\.\d+)?\s*\z/)

        value.to_s.split(":").reduce(0) { |total, part| (total * 60) + part.to_i }
      end

      def stable_id(value, content)
        source = value.respond_to?(:expanded_name) ? XML.inner_xml(value) : value.to_s
        Digest::SHA256.hexdigest([source, content].join("\u0000"))
      end

      def empty_feed(format, message)
        Feed.new(title: nil, subtitle: nil, url: nil, site_url: nil, updated_at: nil, language: nil, icon: nil, authors: [], entries: [], format: format, diagnostics: [Diagnostic.new(severity: :error, message: message, path: nil)])
      end
    end
  end
end

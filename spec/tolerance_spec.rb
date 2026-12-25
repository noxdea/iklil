# frozen_string_literal: true

RSpec.describe Iklil do
  def rss(channel, item = "")
    <<~XML
      <rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/"
        xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:media="http://search.yahoo.com/mrss/">
        <channel>#{channel}<item>#{item}</item></channel>
      </rss>
    XML
  end

  def entry(item, **options) = described_class.parse(rss("", item), **options).entries.first
  def warnings(feed) = feed.diagnostics.map(&:message)

  describe "XML repair" do
    it "keeps a feed whose DOCTYPE has no internal subset" do
      doctype = '<!DOCTYPE rss PUBLIC "-//Netscape Communications//DTD RSS 0.91//EN" "http://my.netscape.com/rss-0.91.dtd">'
      feed = described_class.parse(%(<?xml version="1.0"?>#{doctype}<rss version="0.91"><channel><title>T</title></channel></rss>))

      expect(feed.title).to eq("T")
      expect(feed.diagnostics).to be_empty
    end

    it "escapes bare ampersands and decodes HTML entities" do
      feed = described_class.parse(rss("<title>AT&T r&eacute;sum&eacute; &#146; &nope;</title><link>https://e.test/?a=1&b=2</link>"))

      expect(feed.title).to eq("AT&T résumé ’ &nope;")
      expect(feed.site_url).to eq("https://e.test/?a=1&b=2")
    end

    it "leaves CDATA sections untouched" do
      html = "<!DOCTYPE html><p>r&eacute;sum&eacute; &nope; <!-- x --></p>"

      expect(entry("<description><![CDATA[#{html}]]></description>").content).to eq(html)
    end

    it "recovers entries from a feed truncated at any byte" do
      source = rss("<title>T</title>", "<title>One</title><link>/1</link></item><item><title>Two</title>" \
        "<content:encoded><![CDATA[<p>Body</p>]]></content:encoded>").b
      complete = source.index("</item>")
      (complete..source.bytesize).each do |length|
        feed = described_class.parse(source.byteslice(0, length))

        expect(feed.entries.first&.title).to eq("One"), "lost after #{length} bytes"
      end
      feed = described_class.parse(source.byteslice(0, source.index("dy</p>")))
      expect(feed.entries.last.content).to eq("<p>Bo")
      expect(warnings(feed)).to eq(["repaired malformed XML"])
      expect(feed).to be_valid
    end

    it "accepts undeclared prefixes and unescaped HTML" do
      feed = described_class.parse("<rss version='2.0'><channel><item><dc:creator>Al</dc:creator><description><p>a<br>b</p></description></item></channel></rss>")

      expect(feed.entries.first.authors).to eq(["Al"])
      expect(feed.entries.first.content).to eq("<p>a<br>b</p>")
      expect(feed.entries.first).to be_html
    end

    it "reports excessive nesting instead of exhausting the stack" do
      feed = described_class.parse(rss("", "#{"<x>" * 20_000}#{"</x>" * 20_000}"))

      expect(warnings(feed)).to eq(["feed is nested too deeply"])
    end

    it "reads an article with more escaped markup than REXML expands by default" do
      html = "<p>a &amp; b</p>" * 5_000
      feed = described_class.parse(rss("", "<description>#{CGI.escapeHTML(html)}</description>"))

      expect(warnings(feed)).to be_empty
      expect(feed.entries.first.content).to eq(html)
    end

    it "never expands custom entities" do
      feed = described_class.parse('<!DOCTYPE rss [<!-- don\'t > ] --><!ENTITY a ">]"><!ENTITY b "&a;&a;">]><rss version="2.0"><channel><title>&b;</title></channel></rss>')

      expect(feed.title).to eq("&b;")
    end
  end

  describe "encodings" do
    {
      "Shift_JIS" => ["Windows-31J", "日本①"], "EUC-JP" => ["EUC-JP", "日本"], "ISO-2022-JP" => ["ISO-2022-JP", "日本"],
      "windows-1251" => ["Windows-1251", "Привет"], "ISO-8859-1" => ["Windows-1252", "café “q”"], "GB2312" => ["GB18030", "中文"]
    }.each do |label, (encoding, text)|
      it "decodes declared #{label}" do
        source = %(<?xml version="1.0" encoding="#{label}"?><rss version="2.0"><channel><title>#{text}</title></channel></rss>)

        expect(described_class.parse(source.encode(encoding).b).title).to eq(text)
        expect(described_class.parse(source).title).to eq(text)
      end
    end

    it "reads text that is not UTF-8 without a declaration as Windows-1252" do
      source = rss("<title>España – “café”</title>").sub(/<\?xml.*?\?>/, "")
      expect(described_class.parse(source.encode("Windows-1252").b).title).to eq("España – “café”")
      expect(described_class.parse(source.b.sub("é".b, "é\xFF".b)).title).to eq("España – “café\uFFFD”")
      expect(described_class.parse("<rss version='2.0'><channel><title>日".b.byteslice(0..-2)).title).to eq("\uFFFD")
    end

    it "repairs Windows-1252 punctuation converted as Latin-1" do
      expect(described_class.parse(rss("<title>don\u0092t\u0085</title>")).title).to eq("don’t…")
    end

    it "detects UTF-16 with and without a byte order mark" do
      source = '<?xml version="1.0" encoding="UTF-16"?><rss version="2.0"><channel><title>日本</title></channel></rss>'
      ["UTF-16LE", "UTF-16BE"].each do |encoding|
        [source, "\uFEFF#{source}"].each do |text|
          bytes = text.encode(encoding).b
          expect(described_class.parse(bytes).title).to eq("日本")
          expect(described_class.detect(bytes)).to eq(:rss2)
        end
      end
    end
  end

  describe "RSS fields" do
    it "does not confuse namespaced elements with RSS elements" do
      feed = described_class.parse(rss(
        '<atom:link href="https://e.test/feed" rel="self"/><link>https://e.test/</link>',
        '<media:title>M</media:title><title>T</title><media:thumbnail url="t.png"/>'
      ))

      expect([feed.url, feed.site_url]).to eq(["https://e.test/feed", "https://e.test/"])
      expect(feed.entries.first.title).to eq("T")
      expect(feed.entries.first.extensions).to eq("media:title" => "M", "media:thumbnail" => { "url" => "t.png" })
    end

    it "keeps repeated structured extensions apart" do
      extensions = entry("<media:group><media:title>a</media:title></media:group><media:group><media:title>b</media:title></media:group>").extensions

      expect(extensions).to eq("media:group" => [{ "media:title" => "a" }, { "media:title" => "b" }])
    end

    it "uses a permalink guid as the address" do
      expect(entry("<guid>https://e.test/1</guid>").url).to eq("https://e.test/1")
      expect(entry('<guid isPermaLink="false">https://e.test/1</guid>').url).to be_nil
    end

    it "recognizes HTML descriptions" do
      expect(entry("<description>&lt;p&gt;x&lt;/p&gt;</description>")).to be_html
      expect(entry("<description>AT&amp;amp;T</description>")).to be_html
      expect(entry("<description>1 &lt; 2, List&lt;String&gt;, AT&amp;T</description>")).to be_text
    end

    it "reads podcast artwork, durations, and media groups" do
      feed = described_class.parse(rss(
        '<itunes:image href="/cover.jpg"/>',
        '<enclosure url="/a.mp3" length="5" type="audio/mpeg"/><itunes:duration>1:02:03</itunes:duration>' \
        '<media:group><media:content url="/b.mp4" duration="61.5"/></media:group>'
      ), base_url: "https://e.test/")

      expect(feed.icon).to eq("https://e.test/cover.jpg")
      expect(feed.entries.first.enclosures.map { |item| [item.url, item.length, item.duration] })
        .to eq([["https://e.test/a.mp3", 5, 3723], ["https://e.test/b.mp4", nil, 61]])
    end

    it "chooses the widest picture of an entry" do
      expect(entry('<media:thumbnail url="/s.jpg" width="75"/><media:group><media:content url="/v.mp4" type="video/mp4" width="1920"/>' \
        '<media:content url="/v" type="video/mp4"><media:thumbnail url="/l.jpg" width="640"/></media:content></media:group>',
        base_url: "https://e.test/").image).to eq("https://e.test/l.jpg")
      {
        '<itunes:image href="https://e.test/a"/>' => "https://e.test/a",
        '<enclosure url="https://e.test/b" type="image/png" length="1"/>' => "https://e.test/b",
        '<media:content url="https://e.test/c" medium="image"/>' => "https://e.test/c",
        '<media:content url="https://e.test/d.jpg?w=1"/>' => "https://e.test/d.jpg?w=1",
        '<enclosure url="https://e.test/e.jpg" type="audio/mpeg" length="1"/>' => nil,
        "<link>https://e.test/f.jpg</link>" => nil
      }.each { |item, image| expect(entry(item).image).to eq(image), item }
    end

    it "falls back to module elements" do
      fields = entry("<itunes:summary>Notes</itunes:summary><atom:updated>2026-01-02T00:00:00Z</atom:updated>" \
        '<category>a</category><dc:subject xmlns:dc="http://purl.org/dc/elements/1.1/">b</dc:subject>')

      expect([fields.content, fields.updated_at, fields.categories]).to eq(["Notes", Time.utc(2026, 1, 2), %w[a b]])
    end

    it "shows the names of authors that are given as addresses" do
      {
        "ada@e.test (Ada Lovelace)" => "Ada Lovelace", "Ada &lt;ada@e.test&gt;" => "Ada", '"Ada L." &lt;ada@e.test&gt;' => "Ada L.",
        "Ada (ada@e.test)" => "Ada", "ada@e.test" => "ada@e.test", "Ada (guest)" => "Ada (guest)"
      }.each { |author, name| expect(entry("<author>#{author}</author>").authors).to eq([name]) }
    end

    it "dates a channel by its other elements" do
      %w[pubDate dc:date dcterms:modified].each do |name|
        feed = described_class.parse(%(<rss version="2.0" xmlns:dc="urn:dc" xmlns:dcterms="urn:t"><channel><#{name}>2026-01-02T03:04:05Z</#{name}></channel></rss>))
        expect(feed.updated_at).to eq(Time.utc(2026, 1, 2, 3, 4, 5))
      end
    end

    it "rejects dates without a year" do
      feed = described_class.parse(rss("", "<pubDate>Monday</pubDate>"))

      expect(feed.entries.first.published_at).to be_nil
      expect(warnings(feed)).to eq(['invalid date "Monday"'])
    end
  end

  describe "Atom content" do
    def atom_entry(body, attributes = "")
      described_class.parse(%(<feed xmlns="http://www.w3.org/2005/Atom" #{attributes}><entry>#{body}</entry></feed>)).entries.first
    end

    it "keeps the type of a summary used as content" do
      expect(atom_entry('<summary type="html">&lt;p&gt;x&lt;/p&gt;</summary>')).to be_html
    end

    it "reads the description and picture of a video" do
      video = atom_entry("<title>T</title><m:group><m:content url='https://e.test/v' type='video/mp4'/>" \
        "<m:thumbnail url='https://e.test/t.jpg'/><m:description>About &lt;b&gt;</m:description></m:group>",
        'xmlns:m="http://search.yahoo.com/mrss/"')

      expect([video.summary, video.content, video.content_type, video.image]).to eq(["About <b>", "About <b>", :text, "https://e.test/t.jpg"])
      expect(atom_entry("<summary>S</summary><m:group><m:description>D</m:description></m:group>", 'xmlns:m="x"').content).to eq("S")
      expect(atom_entry("<content type='xhtml'><div><img src='x'/></div></content>").image).to be_nil
    end

    it "serializes XHTML void elements as HTML" do
      content = atom_entry('<content type="xhtml"><div>a<br/>b<img src="x"/></div></content>').content

      expect(content).to eq('<div>a<br>b<img src="x"></div>')
    end

    it "survives a relative xml:base without a base URL" do
      expect(atom_entry('<link href="x"/>', 'xml:base="/blog/"').url).to eq("x")
    end
  end

  describe "URLs" do
    it "resolves relative URLs with non-ASCII characters and spaces" do
      expect(entry("<link>/記事/1 x</link>", base_url: "https://e.test/").url).to eq("https://e.test/%E8%A8%98%E4%BA%8B/1%20x")
      expect(entry("<link>https://e.test/記事</link>", base_url: "https://e.test/").url).to eq("https://e.test/記事")
    end
  end

  describe "JSON Feed" do
    def json(feed = {}, **item)
      described_class.parse(JSON.generate({ version: "https://jsonfeed.org/version/1", title: "日本", items: [item] }.merge(feed)).b, base_url: "https://e.test/")
    end

    it "reads binary input with and without a byte order mark" do
      expect(json(content_text: "本文").entries.first.content).to eq("本文")
      bytes = "\uFEFF#{JSON.generate(version: "https://jsonfeed.org/version/1", title: "日本")}".b
      expect(described_class.parse(bytes).title).to eq("日本")
    end

    it "accepts the author object of version 1.0" do
      expect(json(author: { name: "Al" }).entries.first.authors).to eq(["Al"])
    end

    it "reads the picture of an item" do
      expect(json(image: "/a.png").entries.first.image).to eq("https://e.test/a.png")
      expect(json(banner_image: "/b.png").entries.first.image).to eq("https://e.test/b.png")
    end

    it "coerces scalar fields and ignores the others" do
      feed = json({ icon: "/i.png", feed_url: [] }, id: 5, external_url: "/x", tags: ["a", nil],
        attachments: [{ url: "/a.mp3", size_in_bytes: 12, duration_in_seconds: 1.5 }])
      item = feed.entries.first

      expect(feed.icon).to eq("https://e.test/i.png")
      expect([item.id, item.url, item.categories]).to eq(["5", "https://e.test/x", ["a"]])
      expect(item.enclosures.map(&:to_h)).to eq([{ url: "https://e.test/a.mp3", type: nil, length: 12, duration: 1, title: nil }])
    end
  end

  describe "OPML" do
    it "keeps groups across a round trip" do
      source = [{ title: "A&B", xml_url: "https://a.test/?x=1&y=2", group: "News" }, { title: "C\u0001", xml_url: "https://c.test/" }]
      result = described_class.parse_opml(described_class.render_opml(source))

      expect(result.map(&:group)).to eq(["News", nil])
      expect(described_class.parse_opml(described_class.render_opml(result))).to eq(result)
    end

    it "repairs malformed files and rejects other input" do
      result = described_class.parse_opml("<opml><body><outline text='G'><outline text='A&B' xmlUrl='https://a.test/?x&y'/>")

      expect(result.map { |item| [item.title, item.xml_url, item.group] }).to eq([["A&B", "https://a.test/?x&y", "G"]])
      expect { described_class.parse_opml("nope") }.to raise_error(Iklil::Error)
    end
  end
end

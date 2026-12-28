# frozen_string_literal: true

RSpec.describe Iklil do
  RSS = <<~XML
    <?xml version="1.0"?>
    <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/">
      <channel xml:base="https://example.test/news/">
        <title>News</title><link>/</link><description>Updates</description>
        <item><guid>one</guid><title>One</title><link>one.html</link>
          <pubDate>Tue, 02 Jan 2024 12:00:00 GMT</pubDate>
          <description>Summary &amp; more</description>
          <content:encoded>&lt;p&gt;Body&lt;/p&gt;</content:encoded>
          <category>ruby</category>
        </item>
      </channel>
    </rss>
  XML

  it "parses and normalizes RSS 2.0" do
    feed = described_class.parse(RSS, base_url: "https://example.test/")
    expect(feed.format).to eq(:rss2)
    expect(feed.site_url).to eq("https://example.test/")
    expect(feed.entries.first.url).to eq("https://example.test/news/one.html")
    expect(feed.entries.first.content_type).to eq(:html)
    expect(feed.entries.first.categories).to eq(["ruby"])
    expect(feed.entries.first.published_at).to be_a(Time)
  end

  it "parses Atom and JSON Feed" do
    atom = '<feed xmlns="http://www.w3.org/2005/Atom"><title>Atom</title><entry><id>a</id><title>A</title><updated>2024-01-01T00:00:00Z</updated><link href="/a"/></entry></feed>'
    json = { version: "https://jsonfeed.org/version/1.1", title: "JSON", items: [{ id: "j", title: "J", content_text: "text" }] }.to_json
    expect(described_class.parse(atom).entries.first.id).to eq("a")
    expect(described_class.parse(json).entries.first.content_type).to eq(:text)
  end

  it "repairs common broken XML without exposing entities" do
    broken = "\xEF\xBB\xBF<rss version='2.0'><channel><title>A&nbsp;B</title><item><title>cut".b
    feed = described_class.parse(broken)
    expect(feed.title).to eq("A B")
    expect(feed.entries.first.title).to eq("cut")

    xxe = '<!DOCTYPE rss [<!ENTITY secret SYSTEM "file:///etc/passwd">]><rss version="2.0"><channel><title>&secret;</title></channel></rss>'
    expect(described_class.parse(xxe).title).not_to include("root:")
  end

  it "round trips OPML subscriptions" do
    subscriptions = [Iklil::Subscription.new(title: "Ruby", xml_url: "https://example.test/feed.xml", html_url: "https://example.test", type: "rss", text: "Ruby", description: nil, language: "en")]
    result = described_class.parse_opml(described_class.render_opml(subscriptions, title: "Feeds"))
    expect(result.first.xml_url).to eq("https://example.test/feed.xml")
    expect(result.first.title).to eq("Ruby")
  end

  it "decodes Base64 text and leaves out binary data" do
    feed = Iklil.parse(<<~XML)
      <feed xmlns="http://www.w3.org/2005/Atom"><title mode="base64">#{["Notes"].pack("m0")}</title>
        <entry><id>1</id><content type="application/octet-stream">#{["<b>\u00e9t\u00e9</b>"].pack("m")}</content></entry>
        <entry><id>2</id><content type="image/png">#{["\x89PNG\0\xff".b].pack("m")}</content><summary>A picture</summary></entry>
        <entry><id>3</id><content type="application/json">{"a": 1}</content></entry>
        <entry><id>4</id><content type="text/plain">Notes</content></entry>
      </feed>
    XML
    expect(feed.title).to eq("Notes")
    expect(feed.entries.map(&:content)).to eq(["<b>\u00e9t\u00e9</b>", "A picture", '{"a": 1}', "Notes"])
    expect(feed.entries.map(&:content_type)).to eq(%i[html text text text])
  end

  it "reads Atom 0.3 dates and taglines, and the logo" do
    feed = Iklil.parse('<feed version="0.3" xmlns="http://purl.org/atom/ns#"><tagline>Short</tagline><modified>2004-01-02T00:00:00Z</modified>' \
      "<logo>/logo.png</logo><entry><issued>2004-01-01T00:00:00Z</issued><modified>2004-01-03T00:00:00Z</modified></entry></feed>", base_url: "https://example.com/feed")
    expect([feed.subtitle, feed.icon, feed.updated_at]).to eq(["Short", "https://example.com/logo.png", Time.utc(2004, 1, 2)])
    expect([feed.entries.first.published_at, feed.entries.first.updated_at]).to eq([Time.utc(2004, 1, 1), Time.utc(2004, 1, 3)])
  end

  it "tells the declared base of relative links in the content" do
    feed = Iklil.parse('<feed xmlns="http://www.w3.org/2005/Atom" xml:base="/blog/"><entry><id>1</id><content xml:base="2024/">x</content></entry>' \
      "<entry><id>2</id></entry></feed>", base_url: "https://example.com/feed")
    expect(feed.entries.map(&:base_url)).to eq(%w[https://example.com/blog/2024/ https://example.com/blog/])
    expect(Iklil.parse("<rss><channel><item><title>x</title></item></channel></rss>", base_url: "https://example.com/").entries.first.base_url).to be_nil
  end

  it "reads the managing editor of a channel" do
    expect(Iklil.parse("<rss><channel><managingEditor>ada@example.com (Ada)</managingEditor></channel></rss>").authors).to eq(["Ada"])
  end

  it "parses RSS 1.0, whose items follow the channel" do
    feed = Iklil.parse(<<~XML, base_url: "https://e.test/feed")
      <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <channel rdf:about="https://e.test/"><title>News</title><link>/home</link><description>Updates</description></channel>
        <item rdf:about="https://e.test/1"><title>One</title><link>/one</link><dc:date>2024-01-02</dc:date><dc:creator>Ada</dc:creator></item>
        <item><title>Two</title><link>/two</link></item>
      </rdf:RDF>
    XML

    expect([feed.format, feed.title, feed.subtitle, feed.url, feed.site_url]).to eq([:rss1, "News", "Updates", "https://e.test/feed", "https://e.test/home"])
    expect(feed.entries.map { |entry| [entry.id, entry.url, entry.title, entry.authors] })
      .to eq([["https://e.test/1", "https://e.test/one", "One", ["Ada"]], ["https://e.test/two", "https://e.test/two", "Two", []]])
    expect(feed.entries.first.published_at).to eq(Time.utc(2024, 1, 2))
  end

  it "tells the links, authors, and categories of an Atom feed apart" do
    feed = Iklil.parse(<<~XML, base_url: "https://e.test/")
      <feed xmlns="http://www.w3.org/2005/Atom"><link rel="self" href="/feed"/><link rel="alternate" href="/home"/>
        <author><email>ada@e.test</email></author><author>Bob</author><author><name>Cy</name><email>cy@e.test</email></author>
        <entry><link href="/1"/><link rel="enclosure" href="/1.mp3" type="audio/mpeg"/><category term="a"/><category>b</category></entry>
      </feed>
    XML

    expect([feed.url, feed.site_url, feed.authors]).to eq(["https://e.test/feed", "https://e.test/home", ["ada@e.test", "Bob", "Cy"]])
    entry = feed.entries.first
    expect([entry.id, entry.url, entry.categories, entry.enclosures.map(&:url)]).to eq(["https://e.test/1", "https://e.test/1", %w[a b], ["https://e.test/1.mp3"]])
  end

  it "gives entries without an ID or a link a stable one" do
    source = "<rss><channel><item><title>x</title></item><item><title>y</title></item></channel></rss>"
    ids = Iklil.parse(source).entries.map(&:id)
    expect(ids.uniq.length).to eq(2)
    expect(Iklil.parse(source).entries.map(&:id)).to eq(ids)
  end

  it "detects the format of a document, whole or cut off" do
    {
      '{"version":"https://jsonfeed.org/version/1.1"}' => :json_feed,
      '{"version":"https:\\/\\/jsonfeed.org\\/version\\/1","items":[' => :json_feed,
      '{"version":"2"}' => nil, '{"version":' => nil, "[1]" => nil, "" => nil, "<html/>" => nil,
      '<rss version="0.91"/>' => :rss09, '<rss version="2.0"/>' => :rss2, "<!-- c --><rdf:RDF" => :rss1, "<atom:feed>" => :atom
    }.each { |source, format| expect([source, Iklil.detect(source)]).to eq([source, format]) }
  end

  it "reports documents without a feed as errors, and lesser problems as warnings" do
    ['{"a":1}', "[1]", ""].each { |source| expect(Iklil.parse(source).valid?).to be(false) }
    feed = Iklil.parse('{"version":"https://jsonfeed.org/version/1","items":[1,{"id":"a","attachments":[2,{"title":"no URL"}]}]}')
    expect(feed.valid?).to be(true)
    expect(feed.diagnostics.map { |diagnostic| [diagnostic.warning?, diagnostic.path] }).to eq([[true, "items[0]"]])
    expect(feed.entries.map { |entry| [entry.id, entry.enclosures] }).to eq([["a", []]])
  end

  it "keeps only character references that XML allows" do
    title = ->(text) { Iklil.parse("<rss><channel><title>|#{text}|</title></channel></rss>").title }
    expect(title.call("&#x41;&#X42;&#67;&#9;&#x20;&#xD7FF;&#xE000;&#xFFFD;&#x10000;&#x10FFFF;")).to eq("|ABC\t \uD7FF\uE000\uFFFD\u{10000}\u{10FFFF}|")
    %w[&#8; &#11; &#12; &#14; &#31; &#xD800; &#xDFFF; &#xFFFE; &#x110000;].each { |reference| expect(title.call(reference)).to eq("|#{reference}|") }
    expect(title.call("&#127;&#128;&#159;&#160;&EACUTE;&Eacute;")).to eq("|\u007F€Ÿ\u00A0éÉ|")
  end

  it "fills in what a subscription leaves out" do
    opml = Iklil.render_opml([{ xml_url: "https://a.test/", title: "A" }, { "xml_url" => "https://b.test/", "text" => "B", "type" => "atom", "html_url" => "" }])
    expect(opml).not_to include("htmlUrl")
    expect(Iklil.parse_opml(opml).map { |item| [item.title, item.text, item.type, item.group] }).to eq([["A", "A", "rss", nil], ["B", "B", "atom", nil]])
    lower = Iklil.parse_opml('<opml><body><outline text="C" xmlurl="https://c.test/feed" htmlurl="https://c.test/"/></body></opml>').first
    expect([lower.xml_url, lower.html_url]).to eq(["https://c.test/feed", "https://c.test/"])
  end

  it "ignores durations that are not times" do
    durations = ["90", "1:30", "1:02:03", " 5 ", "1:30.7", "x", "1:2:3:4", "-1"].map do |text|
      Iklil.parse("<rss xmlns:i='urn:i'><channel><item><enclosure url='u'/><i:duration>#{text}</i:duration></item></channel></rss>").entries.first.enclosures.first.duration
    end
    expect(durations).to eq([90, 90, 3723, 5, 90, nil, nil, nil])
  end

  it "reads an RSS feed's own address, and items beside the channel" do
    feed = Iklil.parse(<<~XML, base_url: "https://e.test/")
      <rss xmlns:atom="http://www.w3.org/2005/Atom"><channel><link>/home</link><atom:link rel="hub" href="/hub"/><atom:link rel="self" href="/feed"/>
        <subtitle>S</subtitle></channel><item><title>One</title></item></rss>
    XML
    expect([feed.url, feed.site_url, feed.subtitle, feed.entries.map(&:title)]).to eq(["https://e.test/feed", "https://e.test/home", "S", ["One"]])
  end
end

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
end

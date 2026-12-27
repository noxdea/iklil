# frozen_string_literal: true

module Iklil
  Diagnostic = Data.define(:severity, :message, :path) do
    def warning?
      severity == :warning
    end
  end

  Enclosure = Data.define(:url, :type, :length, :duration, :title)

  Entry = Data.define(
    :id, :title, :url, :summary, :content, :content_type,
    :published_at, :updated_at, :authors, :categories, :enclosures, :extensions, :image, :base_url
  ) do
    def initialize(image: nil, base_url: nil, **fields)
      super(image: image, base_url: base_url, **fields)
    end

    def html?
      content_type == :html
    end

    def text?
      content_type == :text
    end
  end

  Feed = Data.define(
    :title, :subtitle, :url, :site_url, :updated_at, :language, :icon,
    :authors, :entries, :format, :diagnostics
  ) do
    def valid?
      !diagnostics.any? { |diagnostic| diagnostic.severity == :error }
    end
  end

  Subscription = Data.define(
    :title, :xml_url, :html_url, :type, :text, :description, :language, :group
  ) do
    def initialize(group: nil, **fields)
      super(group: group, **fields)
    end
  end
end

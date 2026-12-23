# frozen_string_literal: true

module Iklil
  module XML
    VOID_ELEMENTS = %w[area br col hr img input source track wbr].freeze

    module_function

    # Returns the document, and whether it had to be repaired first.
    def document(text)
      [parse(text), false]
    rescue REXML::ParseException
      repaired = Preprocess.rebalance(text)
      raise if repaired.empty?

      [parse(repaired), true]
    end

    # REXML refuses text whose references expand to more than 10 KB, as in any long
    # article. Preprocess leaves no reference that is longer expanded than written, so
    # the size of the input is a safe limit.
    def parse(text)
      document = REXML::Document.new(text)
      document.entity_expansion_text_limit = text.bytesize if document.respond_to?(:entity_expansion_text_limit=)
      document
    end

    def local_name(element)
      element.name.to_s.split(":").last
    end

    # Prefers the parent's own vocabulary, so that atom:link or media:title cannot
    # shadow the RSS element of the same name.
    def child(element, name)
      candidates = children(element, name)
      candidates.find { |item| item.prefix == element.prefix } || candidates.first
    end

    def children(element, name = nil)
      return [] unless element

      element.select { |item| item.is_a?(REXML::Element) && (name.nil? || local_name(item) == name) }
    end

    def text(element)
      return nil unless element

      value = element.grep(REXML::Text).map(&:value).join.strip
      value.empty? ? nil : value
    end

    def attribute(element, name)
      return nil unless element

      element.attributes.each_attribute do |attribute|
        return attribute.value if attribute.expanded_name == name || attribute.name == name || attribute.name.split(":").last == name
      end
      nil
    end

    def path_text(element, *names)
      names.reduce(element) { |current, name| child(current, name) }.then { |node| text(node) }
    end

    def base_url(base, element)
      resolve_url(attribute(element, "base"), base) || base
    end

    def resolve_url(value, base)
      value = value.to_s.strip
      return nil if value.empty?
      return value if base.nil? || base.empty?

      begin
        URI.join(base, value).to_s
      rescue URI::InvalidURIError
        value.match?(/\A[a-z][a-z0-9+.-]*:/i) ? value : URI.join(escape_url(base), escape_url(value)).to_s
      end
    rescue URI::Error
      value
    end

    def escape_url(url)
      url.gsub(/[^!#-;=?-Z_a-z~]|%(?!\h\h)/) { |character| character.bytes.map { |byte| format("%%%02X", byte) }.join }
    end

    def tree_text(element)
      element.map do |node|
        case node
        when REXML::Text then node.value
        when REXML::Element then tree_text(node)
        end
      end.join
    end

    def deep_text(element)
      return nil unless element

      value = tree_text(element).strip
      value.empty? ? nil : value
    end

    # The text of an element whose value may be markup, escaped or not.
    def markup(element)
      element&.has_elements? ? inner_xml(element).strip : text(element)
    end

    def inner_xml(element)
      return "" unless element

      element.map do |node|
        case node
        when REXML::Text then CGI.escapeHTML(node.value)
        when REXML::Element
          attributes = node.attributes.each_attribute.map { |attribute| " #{attribute.expanded_name}=\"#{CGI.escapeHTML(attribute.value.to_s)}\"" }
          opening = "<#{node.name}#{attributes.join}>"
          VOID_ELEMENTS.include?(node.name) ? opening : "#{opening}#{inner_xml(node)}</#{node.name}>"
        end
      end.join
    end

    def extension_values(element, known: [])
      children(element).each_with_object({}) do |node, result|
        local = local_name(node)
        next if known.include?(local) && child(element, local).prefix == node.prefix

        key = node.expanded_name.to_s
        value = extension_value(node)
        previous = result[key]
        result[key] = if result.key?(key)
                        (previous.is_a?(Array) ? previous : [previous]) + [value]
                      else
                        value
                      end
      end
    end

    def extension_value(node)
      attributes = node.attributes.each_attribute.reject { |attribute| attribute.prefix == "xmlns" || attribute.expanded_name == "xmlns" }
        .to_h { |attribute| [attribute.expanded_name, attribute.value] }
      return attributes.merge(extension_values(node)) if node.has_elements?

      text(node) || (attributes.empty? ? "" : attributes)
    end
  end
end

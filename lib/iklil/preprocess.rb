# frozen_string_literal: true

require "strscan"

module Iklil
  # Converts untrusted XML bytes into a UTF-8, non-executable XML document.
  # DTDs are removed before REXML sees the input; REXML must never resolve
  # external entities from a feed.
  module Preprocess
    module_function

    XML_DECLARATION = /\A\s*<\?xml\s[^>]*?encoding\s*=\s*["']([^"']+)["']/im
    # HTML 4 character entities as name_codepoint.
    NAMED_ENTITIES = %w[
      AElig_c6 Aacute_c1 Acirc_c2 Agrave_c0 Alpha_391 Aring_c5 Atilde_c3 Auml_c4 Beta_392 Ccedil_c7
      Chi_3a7 Dagger_2021 Delta_394 ETH_d0 Eacute_c9 Ecirc_ca Egrave_c8 Epsilon_395 Eta_397 Euml_cb
      Gamma_393 Iacute_cd Icirc_ce Igrave_cc Iota_399 Iuml_cf Kappa_39a Lambda_39b Mu_39c Ntilde_d1 Nu_39d
      OElig_152 Oacute_d3 Ocirc_d4 Ograve_d2 Omega_3a9 Omicron_39f Oslash_d8 Otilde_d5 Ouml_d6 Phi_3a6
      Pi_3a0 Prime_2033 Psi_3a8 Rho_3a1 Scaron_160 Sigma_3a3 THORN_de Tau_3a4 Theta_398 Uacute_da Ucirc_db
      Ugrave_d9 Upsilon_3a5 Uuml_dc Xi_39e Yacute_dd Yuml_178 Zeta_396 aacute_e1 acirc_e2 acute_b4
      aelig_e6 agrave_e0 alefsym_2135 alpha_3b1 and_2227 ang_2220 aring_e5 asymp_2248 atilde_e3 auml_e4
      bdquo_201e beta_3b2 brvbar_a6 bull_2022 cap_2229 ccedil_e7 cedil_b8 cent_a2 chi_3c7 circ_2c6
      clubs_2663 cong_2245 copy_a9 crarr_21b5 cup_222a curren_a4 dArr_21d3 dagger_2020 darr_2193 deg_b0
      delta_3b4 diams_2666 divide_f7 eacute_e9 ecirc_ea egrave_e8 empty_2205 emsp_2003 ensp_2002
      epsilon_3b5 equiv_2261 eta_3b7 eth_f0 euml_eb euro_20ac exist_2203 fnof_192 forall_2200 frac12_bd
      frac14_bc frac34_be frasl_2044 gamma_3b3 ge_2265 hArr_21d4 harr_2194 hearts_2665 hellip_2026
      iacute_ed icirc_ee iexcl_a1 igrave_ec image_2111 infin_221e int_222b iota_3b9 iquest_bf isin_2208
      iuml_ef kappa_3ba lArr_21d0 lambda_3bb lang_2329 laquo_ab larr_2190 lceil_2308 ldquo_201c le_2264
      lfloor_230a lowast_2217 loz_25ca lrm_200e lsaquo_2039 lsquo_2018 macr_af mdash_2014 micro_b5
      middot_b7 minus_2212 mu_3bc nabla_2207 nbsp_a0 ndash_2013 ne_2260 ni_220b not_ac notin_2209
      nsub_2284 ntilde_f1 nu_3bd oacute_f3 ocirc_f4 oelig_153 ograve_f2 oline_203e omega_3c9 omicron_3bf
      oplus_2295 or_2228 ordf_aa ordm_ba oslash_f8 otilde_f5 otimes_2297 ouml_f6 para_b6 part_2202
      permil_2030 perp_22a5 phi_3c6 pi_3c0 piv_3d6 plusmn_b1 pound_a3 prime_2032 prod_220f prop_221d
      psi_3c8 rArr_21d2 radic_221a rang_232a raquo_bb rarr_2192 rceil_2309 rdquo_201d real_211c reg_ae
      rfloor_230b rho_3c1 rlm_200f rsaquo_203a rsquo_2019 sbquo_201a scaron_161 sdot_22c5 sect_a7 shy_ad
      sigma_3c3 sigmaf_3c2 sim_223c spades_2660 sub_2282 sube_2286 sum_2211 sup_2283 sup1_b9 sup2_b2
      sup3_b3 supe_2287 szlig_df tau_3c4 there4_2234 theta_3b8 thetasym_3d1 thinsp_2009 thorn_fe tilde_2dc
      times_d7 trade_2122 uArr_21d1 uacute_fa uarr_2191 ucirc_fb ugrave_f9 uml_a8 upsih_3d2 upsilon_3c5
      uuml_fc weierp_2118 xi_3be yacute_fd yen_a5 yuml_ff zeta_3b6 zwj_200d zwnj_200c
    ].to_h { |entry| entry.split("_").then { |name, code| [name, code.hex] } }.freeze
    # Labels that Ruby does not know, or that browsers decode as a superset of the
    # named charset. See https://encoding.spec.whatwg.org/#names-and-labels.
    ENCODING_LABELS = {
      "ascii" => "Windows-1252", "us-ascii" => "Windows-1252", "latin1" => "Windows-1252",
      "iso-8859-1" => "Windows-1252", "iso-8859-9" => "Windows-1254", "tis-620" => "Windows-874",
      "shift_jis" => "Windows-31J", "shift-jis" => "Windows-31J", "sjis" => "Windows-31J",
      "x-sjis" => "Windows-31J", "euc-jp" => "CP51932", "x-euc-jp" => "CP51932",
      "euc-kr" => "CP949", "ks_c_5601-1987" => "CP949", "gb2312" => "GB18030", "gbk" => "GB18030",
      # A document that could be read this far as ASCII is not in UTF-16.
      "utf-16" => "UTF-8", "utf-16le" => "UTF-8", "utf-16be" => "UTF-8"
    }.freeze

    C1_CONTROL = /[\u0080-\u009F]/

    XML_PROLOG = /\A\s*<\?xml\s[^>]*>/
    DOCTYPE = /
      \A((?>\s+|<\?.*?\?>|<!--.*?-->)*+)
      <!DOCTYPE(?>[^\[>"']|"[^"]*"|'[^']*')*+
      (?:\[(?>[^\]"'<]|"[^"]*"|'[^']*'|<!--.*?-->|<)*+\]\s*)?>
    /imx
    UNSAFE_MARKUP = /
      <!\[CDATA\[.*?(?:\]\]>|\z) | <!--.*?(?:-->|\z) | <!(?:DOCTYPE|ENTITY)\b[^>]*>? |
      &(?!(?-i:amp|lt|gt|quot|apos);)(?:(\#\d{1,8}|\#x\h{1,8}|[a-z][a-z0-9]*);)?
    /imx

    def call(bytes, encoding: :auto)
      source = (bytes.respond_to?(:read) ? bytes.read : bytes).to_s
      text = decode(strip_bom(source.b), encoding == :auto ? sniff_encoding(source) : encoding)
      strip_control_chars(neutralize(text.sub(XML_PROLOG, "").sub(DOCTYPE, "\\1")))
    end

    def strip_bom(bytes)
      bytes.sub(/\A(?:\xEF\xBB\xBF|\xFF\xFE|\xFE\xFF)/n, "")
    end

    def sniff_encoding(source)
      bytes = source.b
      return Encoding::UTF_8 if bytes.start_with?("\xEF\xBB\xBF".b)
      return Encoding::UTF_16LE if bytes.start_with?("\xFF\xFE".b, "<\0".b)
      return Encoding::UTF_16BE if bytes.start_with?("\xFE\xFF".b, "\0<".b)
      # The caller already converted the text, so a leftover declaration is stale.
      return source.encoding if source.encoding != Encoding::BINARY && !source.ascii_only? && source.valid_encoding?

      label = bytes.byteslice(0, 512)[XML_DECLARATION, 1]&.strip
      label ? Encoding.find(ENCODING_LABELS.fetch(label.downcase, label)) : Encoding::UTF_8
    rescue ArgumentError
      Encoding::UTF_8
    end

    def decode(bytes, encoding)
      source = encoding.is_a?(Encoding) ? encoding : Encoding.find(encoding.to_s)
      source = Encoding::Windows_1252 if source == Encoding::UTF_8 && western?(bytes)
      bytes.dup.force_encoding(source).encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "\uFFFD").scrub("\uFFFD")
    rescue Encoding::ConverterNotFoundError, TypeError
      bytes.dup.force_encoding(Encoding::UTF_8).scrub("\uFFFD")
    end

    # Whether text that should be UTF-8 has accents, but none in UTF-8. A download may end inside a character.
    def western?(bytes)
      text = bytes.byteslice(0, [bytes.bytesize - 3, 0].max).force_encoding(Encoding::UTF_8)
      !text.valid_encoding? && text.scrub("").ascii_only?
    end

    # Removes comments and DTDs, and escapes references that XML does not define.
    # CDATA sections pass through, because their content is not XML.
    def neutralize(text)
      text.gsub(UNSAFE_MARKUP) do |markup|
        reference = Regexp.last_match(1)
        if reference
          repair_reference(reference)
        elsif markup == "&"
          "&amp;"
        else
          markup.start_with?("<![") ? markup : ""
        end
      end
    end

    def repair_reference(reference)
      code = if reference.start_with?("#")
               windows_1252(reference.match?(/\A#x/i) ? reference[2..].to_i(16) : reference[1..].to_i)
             else
               NAMED_ENTITIES[reference] || NAMED_ENTITIES[reference.downcase]
             end
      code && xml_character?(code) ? "&##{code};" : "&amp;#{reference};"
    end

    # Browsers read references to C1 controls as Windows-1252.
    def windows_1252(code)
      return code unless code.between?(0x80, 0x9F)

      [code].pack("C").force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8, undef: :replace).ord
    end

    def strip_control_chars(text)
      text = text.delete("\x00-\x08\x0B\x0C\x0E-\x1F\x7F\uFFFE\uFFFF")
      # Windows-1252 punctuation that was converted as if it were Latin-1.
      text.match?(C1_CONTROL) ? text.gsub(C1_CONTROL) { |character| [windows_1252(character.ord)].pack("U") } : text
    end

    def xml_character?(number)
      number == 9 || number == 10 || number == 13 || number.between?(0x20, 0xD7FF) ||
        number.between?(0xE000, 0xFFFD) || number.between?(0x10000, 0x10FFFF)
    end

    NAME = /[A-Za-z_][\w:.-]*/
    ATTRIBUTE = /\s*(#{NAME})\s*=\s*(?:"([^"<]*)"|'([^'<]*)'|([^\s"'<>]+))/
    HTML_VOID_ELEMENTS = %w[br hr img input].freeze
    MAX_REPAIR_DEPTH = 256

    # Rewrites a damaged document as a well-formed one: closes what was left open by a
    # truncated download, drops what cannot be read, and declares missing prefixes. It
    # is only used after REXML rejects the document.
    def rebalance(text)
      scanner = StringScanner.new(text)
      output = +""
      open = []
      names = []
      root_end = nil
      until scanner.eos? || (root_end && open.empty?)
        if (chunk = scanner.scan(/[^<]+/))
          output << chunk.gsub("]]>", "]]&gt;") unless open.empty?
        elsif (chunk = scanner.scan(/<!\[CDATA\[.*?(?:\]\]>|\z)/m))
          output << chunk.delete_suffix("]]>") << "]]>" unless open.empty?
        elsif scanner.skip(%r{</(#{NAME})[^<>]*>?}o)
          depth = open.rindex(scanner[1])
          output << "</#{open.pop}>" while depth && open.length > depth
        elsif scanner.skip(/<(#{NAME})/o)
          name = scanner[1]
          attributes = read_attributes(scanner)
          tag_end = scanner.scan(%r{[^<>]*?/?>})
          next if tag_end.nil? && scanner.skip(/[^<]*\z/)
          next if open.length >= MAX_REPAIR_DEPTH

          names.push(name, *attributes.keys)
          output << "<#{name}"
          root_end ||= output.length
          output << attributes.map { |key, value| " #{key}=\"#{value}\"" }.join
          empty = tag_end&.end_with?("/>") || HTML_VOID_ELEMENTS.include?(name) || (name == "link" && attributes.key?("href"))
          output << (empty ? "/>" : ">")
          open << name unless empty
        elsif !scanner.skip(/<\?[^>]*>?/)
          output << "&lt;" unless open.empty?
          scanner.getch
        end
      end
      output << "</#{open.pop}>" until open.empty?
      declare_prefixes(output, names, root_end)
    end

    def read_attributes(scanner)
      attributes = {}
      while scanner.skip(ATTRIBUTE)
        value = scanner[2] || scanner[3] || scanner[4]
        attributes[scanner[1]] ||= value.gsub('"', "&quot;")
      end
      attributes
    end

    def declare_prefixes(output, names, root_end)
      used = names.filter_map { |name| name[/\A([^:]+):/, 1] }.uniq - %w[xml xmlns]
      missing = used - names.filter_map { |name| name[/\Axmlns:(.+)/, 1] }
      return output if missing.empty?

      output.insert(root_end, missing.map { |prefix| " xmlns:#{prefix}=\"urn:iklil:undeclared:#{prefix}\"" }.join)
    end
  end
end

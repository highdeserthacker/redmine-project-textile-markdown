# frozen_string_literal: true

require 'open3'
require 'shellwords'
require 'cgi/escape'                                  # CGI.escapeHTML and unescapeHTML only; full 'cgi' is gone in Ruby 4.0

module RedmineProjectTextFormat
  # Converts Redmine Textile to Redmine CommonMark with Pandoc.
  #
  # Redmine's own syntax is put aside first, as placeholders, so that Pandoc
  # can't change it: macros ({{...}}), wiki links ([[...]]), Redmine links
  # (#123, r123, commit:..., attachment:..., document#1, ...) and <pre> blocks.
  # Pandoc converts the rest (-f textile-smart -t gfm --wrap=preserve: no
  # "smart" quotes or dashes, so text stays as typed), and the
  # placeholders are put back. Several texts go to Pandoc in one call,
  # separated by marker paragraphs; if the markers don't come back intact,
  # each text of that batch is converted on its own.
  class Converter
    class Error < RedmineProjectTextFormat::Error; end

    PANDOC_ARGS = %w(-f textile-smart -t gfm --wrap=preserve).freeze
    SEPARATOR = 'RPTFSEPARATOR'
    BATCH_ITEMS = 100
    BATCH_BYTES = 512 * 1024
    BLOCK_MACROS = %w(collapse).freeze  # block macros whose text is wiki text

    def self.settings
      Setting.plugin_redmine_project_text_format || {}
    end

    def initialize(command: nil, timeout: nil)
      s = self.class.settings
      @command = (command || s['pandoc_command']).to_s.strip.presence || 'pandoc'
      @timeout = (timeout || s['pandoc_timeout']).to_i
      @timeout = 120 if @timeout <= 0
    end

    attr_reader :command, :timeout

    # First line of `pandoc --version`, or nil if Pandoc can't be run.
    def version
      out, _err, status = run(['--version'], '')
      status.success? ? out.lines.first.to_s.strip : nil
    rescue Error, SystemCallError
      nil
    end

    def available?
      !version.nil?
    end

    def convert(text)
      convert_many([text]).first
    end

    # Converts an array of Textile texts; returns an array of CommonMark texts.
    # Blank texts come back unchanged.
    def convert_many(texts)
      results = texts.map {|t| t.to_s.strip.empty? ? t : nil}
      todo = texts.each_index.select {|i| results[i].nil?}
      todo.each_slice(BATCH_ITEMS).each do |slice|
        batch_bytes(slice, texts).each do |group|
          converted = convert_batch(group.map {|i| texts[i]})
          group.each_with_index {|i, k| results[i] = converted[k]}
        end
      end
      results
    end

    private

    def batch_bytes(indexes, texts)
      groups = [[]]
      size = 0
      indexes.each do |i|
        len = texts[i].to_s.bytesize
        if groups.last.any? && size + len > BATCH_BYTES
          groups << []
          size = 0
        end
        groups.last << i
        size += len
      end
      groups
    end

    def convert_batch(texts)
      prepared = texts.map {|t| Protected.new(t)}
      if prepared.size > 1
        input = prepared.each_with_index.map {|p, k| "#{p.source}\n\n#{SEPARATOR}#{k}\n\n"}.join
        output = pandoc(input)
        parts = output.split(/^#{SEPARATOR}(\d+)\s*$/)
        # split gives [text0, "0", text1, "1", ..., rest]
        chunks = []
        expected = 0
        ok = true
        parts.each_slice(2) do |chunk, marker|
          break if marker.nil?

          ok &&= marker.to_i == expected
          expected += 1
          chunks << chunk
        end
        if ok && chunks.size == prepared.size
          return prepared.each_with_index.map {|p, k| finish(p, chunks[k])}
        end
      end
      prepared.map {|p| finish(p, pandoc(p.source))}
    end

    def finish(prepared, markdown)
      text = markdown.to_s.gsub(/\r\n?/, "\n").strip
      text = plain_line_breaks(text) if Redmine::Configuration['common_mark_enable_hardbreaks'] != false
      text = escape_single_tildes(text)
      text = compact_tables(text)
      text = unescape_in_urls(text)
      nested = prepared.nested.map {|open, inner, close| [open, inner.present? ? convert(inner) : inner, close]}
      text = prepared.restore(text, nested)
      text = resolve_lt(text)
      prepared.crlf ? text.gsub("\n", "\r\n") : text
    end

    # Pandoc pads table columns to the widest cell, which makes long cells
    # hard to edit. The padding is squeezed out (GFM ignores it); code
    # blocks are left alone.
    def compact_tables(text)
      fence = nil
      text.lines.map do |line|
        if fence
          fence = nil if line.start_with?(fence)
          line
        elsif (m = line.match(/\A(`{3,}|~{3,})/))
          fence = m[1]
          line
        elsif line.match?(/\A\|.*\|[ \t]*\n?\z/)
          if line.match?(/\A\|(?:[ \t]*:?-+:?[ \t]*\|)+[ \t]*\n?\z/)
            line.gsub(/[ \t]*(:?)-+(:?)[ \t]*(?=\|)/) { "#{$1}---#{$2}" }
          else
            line.gsub(/(?<!\\)\|[ \t]{2,}/, '| ').gsub(/[ \t]{2,}(?=\|)/, ' ')
          end
        else
          line
        end
      end.join
    end

    # Redmine's CommonMark treats a single newline as a line break (the
    # default common_mark_enable_hardbreaks), so Pandoc's explicit hard-break
    # markers (two trailing spaces, or a backslash) aren't needed. Code
    # blocks are left alone.
    def plain_line_breaks(text)
      fence = nil
      text.lines.map do |line|
        if fence
          fence = nil if line.start_with?(fence)
          line
        elsif (m = line.match(/\A(`{3,}|~{3,})/))
          fence = m[1]
          line
        else
          line.sub(/(?: {2,}|\\)\n\z/, "\n")
        end
      end.join
    end

    # Redmine's CommonMark reads a single ~ pair as strikethrough (H~2~O);
    # Textile showed it as typed. Escape lone tildes, except in code and URLs.
    # Pandoc's own strikethrough is ~~...~~ and is left alone.
    def escape_single_tildes(text)
      fence = nil
      text.lines.map do |line|
        if fence
          fence = nil if line.start_with?(fence)
          line
        elsif (m = line.match(/\A(`{3,}|~{3,})/))
          fence = m[1]
          line
        elsif line.start_with?('    ', "\t")
          line
        else
          line.gsub(%r{(`+).*?\1|https?://\S+|(?<![~\\])~(?!~)}) {|m| m == '~' ? '\\~' : m}
        end
      end.join
    end

    # GFM auto-links a bare URL up to the next space, so Pandoc's escapes
    # (\[ \] \_ \*) right after it, as in pasted JSON, would show inside the
    # link. Within such a run they aren't needed: removed. Code is left alone.
    def unescape_in_urls(text)
      fence = nil
      text.lines.map do |line|
        if fence
          fence = nil if line.start_with?(fence)
          line
        elsif (m = line.match(/\A(`{3,}|~{3,})/))
          fence = m[1]
          line
        else
          line.gsub(%r{(`+).*?\1|(?<![\[(<])https?://\S+}) do |m|
            m.start_with?('`') ? m : m.gsub(/\\([\[\]_*])/, '\1')
          end
        end
      end.join
    end

    # A protected < (Protected::LT) shows as typed: &lt; in text, < in code.
    def resolve_lt(text)
      return text unless text.include?(Protected::LT)

      fence = nil
      text.lines.map do |line|
        if fence
          fence = nil if line.start_with?(fence)
          line.tr(Protected::LT, '<')
        elsif (m = line.match(/\A(`{3,}|~{3,})/))
          fence = m[1]
          line.tr(Protected::LT, '<')
        else
          line.gsub(/(`+).*?\1|#{Protected::LT}/o) {|m| m == Protected::LT ? '&lt;' : m.tr(Protected::LT, '<')}
        end
      end.join
    end

    def pandoc(input)
      out, err, status = run(PANDOC_ARGS, input)
      raise Error, "pandoc failed (#{status.exitstatus}): #{err.to_s.strip[0, 300]}" unless status.success?

      out.force_encoding('UTF-8')
    end

    def run(args, input)
      cmd = Shellwords.split(@command) + args
      Open3.popen3(*cmd) do |stdin, stdout, stderr, wait|
        writer = Thread.new do
          stdin.write(input)
        rescue IOError, Errno::EPIPE
          nil
        ensure
          stdin.close unless stdin.closed?
        end
        out = Thread.new {stdout.read}
        err = Thread.new {stderr.read}
        unless wait.join(@timeout)
          begin
            Process.kill('KILL', wait.pid)
          rescue StandardError
            nil
          end
          raise Error, "pandoc timed out after #{@timeout} s"
        end
        writer.join
        [out.value.to_s, err.value.to_s, wait.value]
      end
    rescue Errno::ENOENT => e
      raise Error, "pandoc not found (#{@command}): #{e.message}"
    end

    # A Textile text with Redmine syntax replaced by placeholders.
    class Protected
      LT = "\u0001"  # a < that must show as typed; resolved after restore

      attr_reader :source, :nested, :crlf

      def initialize(text)
        @map = {}
        @nested = []
        @count = 0
        @crlf = text.to_s.include?("\r\n")
        t = flush_left(text.to_s.gsub(/\r\n?/, "\n"))
        t = protect_pre(t)
        t = protect_indented_blocks(t)
        t = protect_macros(t)
        t = protect_quoted_tables(t)
        t = protect_mixed_lists(t)
        t = protect_indented_paragraphs(t)
        t = t.gsub(/!?\[\[[^\]\n]+\]\]/) {|m| key('I', m)}
        t = protect_links(t)
        t = strip_table_attributes(t)
        t = join_multiline_cells(t)
        t = normalize_table_cells(t)
        t = protect_titled_links(t)
        t = protect_non_links(t)
        t = protect_paren_spans(t)
        t = t.gsub(/\((?:c|r|tm)\)/i) {|m| key('I', m)}  # Redmine's Textile shows these as typed
        t = t.gsub(/\?{3,}/) {|m| key('I', m)}  # ???? as typed; Pandoc reads ??..?? as a citation
        t = protect_acronyms(t)
        t = protect_html_like(t)
        t = protect_line_starts(t)
        # Pandoc reads a line starting with [word] as a Textile link alias and
        # drops it. Redmine's Textile has no link aliases and shows such lines
        # as typed, so a leading [ is always protected.
        t = t.gsub(/^\[(?!\[)/) { key('I', '[') }
        @source = t
      end

      # Puts the protected parts back. nested holds the converted text of
      # block macros, in the order they were found.
      def restore(text, nested)
        out = text.dup
        nested.each_with_index do |(open, inner, close), k|
          # close nil: an inline part (a list item), else a block macro.
          @map["RPTFN#{k}X"] =
            if open == :quote
              inner.to_s.split("\n", -1).map {|l| l.strip.empty? ? '>' : "> #{l}"}.join("\n")
            elsif close.nil?
              "#{open}#{inner}"
            else
              "#{open}\n#{inner}\n#{close}"
            end
        end
        # Placeholders may contain other placeholders: repeat until none are left.
        # In a table row, a | in a restored part ([[Page|Label]]) would split
        # the cell, so it's escaped there (GFM removes the escape).
        5.times do
          replaced = out.lines.map do |line|
            table_row = line.lstrip.start_with?('|')
            line.gsub(/RPTF[BIN]\d+X/) do |k|
              value = @map.fetch(k, k)
              table_row ? value.gsub(/(?<!\\)\|/) { '\\|' } : value
            end
          end.join
          break if replaced == out

          out = replaced
        end
        out
      end

      private

      def key(kind, value)
        @count += 1
        k = "RPTF#{kind}#{@count}X"
        @map[k] = value
        k
      end

      def protect_pre(text)
        text.gsub(%r{<pre(?:\s[^>]*)?>(.*?)</pre>}mi) do
          inner = Regexp.last_match(1)
          lang = nil
          if (m = inner.match(%r{\A\s*<code(?:\s+class="([^"]*)")?\s*>(.*)</code>\s*\z}mi))
            lang = m[1].to_s[/\A(?:language-)?([\w+\-#.]+)/, 1]
            inner = m[2]
          end
          # Kept exactly: Redmine's Textile shows entities in <pre> as typed, as a code block does.
          inner = inner.sub(/\A\n/, '').sub(/\n\z/, '')
          fence = '```'
          fence += '`' while inner.include?(fence)
          "\n\n#{key('B', "#{fence}#{lang}\n#{inner}\n#{fence}")}\n\n"
        end
      end

      # Redmine's Textile shows a paragraph that starts with a space or a tab
      # (after a blank line, or at the very start) as a code block. Kept so.
      # As Redmine's Textile (clean_white_space, flush_left): when every line
      # is indented, the whole text is moved left (tabs count as 4 spaces),
      # so it isn't an indented block.
      def flush_left(text)
        lines = text.split("\n", -1)
        widths = lines.reject(&:blank?).map {|l| l[/\A[ \t]*/].gsub("\t", '    ').size}
        cut = widths.min.to_i
        return text if cut.zero?

        lines.map {|l| l.blank? ? l : l.sub(/\A[ \t]*/) {|ws| ws.gsub("\t", '    ')[cut..].to_s}}.join("\n")
      end

      def protect_indented_blocks(text)
        text.gsub(/(\A|\n[ \t]*\n)([ \t]+\S[^\n]*(?:\n(?![ \t]*\n)[^\n]*)*)/) do
          lead = Regexp.last_match(1)
          lines = Regexp.last_match(2).lines.map(&:rstrip)
          cut = lines.reject(&:empty?).map {|l| l[/\A[ \t]*/].size}.min.to_i
          body = lines.map {|l| l[cut..].to_s}.join("\n")
          # Redmine renders each part of an indented block with the block
          # rules first; only a part that none applies to is code. Tables
          # are such a rule, so an indented table stays a table.
          parts = body.split(/\n[ \t]*\n/).map do |part|
            if part.rstrip.end_with?('|') && part.match?(/^\|/)
              part
            else
              fence = '```'
              fence += '`' while part.include?(fence)
              key('B', "#{fence}\n#{part}\n#{fence}")
            end
          end
          "#{lead}\n#{parts.join("\n\n")}\n\n"
        end
      end

      # Pandoc can't read Textile lists that mix bullets and numbers (*#, #*).
      # Such a list is rebuilt as a CommonMark list here; each item's text is
      # converted on its own (nested).
      def protect_mixed_lists(text)
        text.gsub(/(?:^[*#]+[ \t]+[^\n]*(?:\n|\z))+/) do |block|
          markers = block.lines.map {|l| l[/\A[*#]+/]}
          next block unless markers.join.chars.uniq.size > 1

          widths = []
          lines = block.lines.map do |line|
            marker = line[/\A[*#]+/]
            widths = widths.first(marker.size - 1)
            mark = marker[-1] == '#' ? '1. ' : '- '
            indent = ' ' * widths.sum
            widths << mark.size
            @nested << ["#{indent}#{mark}", line.sub(/\A[*#]+[ \t]+/, '').chomp, nil]
            "RPTFN#{@nested.size - 1}X"
          end
          "\n\n#{key('B', lines.join("\n"))}\n\n"
        end
      end

      # p(. and p((. indent a paragraph (1em per parenthesis): kept with an
      # indented block, which Redmine's CommonMark allows (padding-left).
      def protect_indented_paragraphs(text)
        text.gsub(/^p(\(+)(\)*)\.[ \t]+([^\n]*(?:\n(?![ \t]*\n)[^\n]*)*)/) do
          em = Regexp.last_match(1).size
          body = Regexp.last_match(3)
          open = key('B', "<div style=\"padding-left:#{em}em;\">")
          close = key('B', '</div>')
          "\n\n#{open}\n\n#{body}\n\n#{close}\n\n"
        end
      end

      # Redmine's Textile makes "text":target a link only when the target
      # starts with /, scheme://, www. or mailto: (redcloth3 LINK_RE). Pandoc
      # is looser (and pairs quotes differently): pasted JSON such as
      # "name":"value" became broken links. So the quote before any ": whose
      # target isn't one of those is kept as text.
      def protect_non_links(text)
        text.gsub(%r{"(?=:(?!/|[a-zA-Z]+://|www\.|mailto:))}) { key('I', '"') }
      end

      # _(text)_, *(text)*, +(text)+: an emphasised phrase in parentheses.
      # Pandoc reads the (...) as a Textile class and drops the text; Redmine
      # shows the phrase. The ( is kept as text.
      def protect_paren_spans(text)
        text.gsub(/(?<![[:alnum:]])([_*+\-]{1,2})\((?=[^()\n]*\)\1(?![[:alnum:]]))/) do
          "#{Regexp.last_match(1)}#{key('I', '(')}"
        end
      end

      # Table, row and cell styles and classes (table{...}. line, {...}. |row,
      # |{...}. cell) stop Pandoc from reading the table, and CommonMark can't
      # keep them (reported as W6). Removed, so the table itself converts.
      CELL_MODS = %r{(?:[_<>=]|\\\d+|/\d+)*}.source  # kept: header, alignment, spans
      def strip_table_attributes(text)
        text.lines.filter_map do |line|
          if line.match?(/\Atable(?:\{[^}\n]*\}|\([^)\n]*\)|\[[^\]\n]*\])*\.[ \t]*\n?\z/)
            nil
          else
            line = line.sub(/\A([ \t]*)(?:\([^)\n]*\)|\{[^}\n]*\}|[<>=^~])+\.[ \t]*(?=\|)/, '\\1')
            if line.lstrip.start_with?('|')
              # A cell prefix: header, alignment, spans (kept); vertical alignment
              # (^ - ~), {style}, (class) (dropped: Pandoc drops the whole row for them).
              line = line.gsub(/\|((?:[_<>=^~-]|\\\d+|\/\d+|\{[^}\n]*\}|\([^)\n]*\))+)\.([ \t]|$)/) do
                prefix = Regexp.last_match(1)
                space = Regexp.last_match(2)
                kept = prefix.gsub(/\{[^}\n]*\}|\([^)\n]*\)|[\^~-]/, '')
                # At the end of a line, an empty placeholder keeps the line from
                # ending in | (which would end the row: Redmine joins it).
                tail = space.empty? ? key('I', '') : space
                kept.empty? ? "|#{tail}" : "|#{kept}.#{tail}"
              end
            end
            line
          end
        end.join
      end

      # Redmine's Textile (TABLE_RE) finds a table in a block (between blank
      # lines) from the first line starting with | to the block's end, when
      # the block ends with |: text above it in the block is a paragraph of
      # its own. Pandoc needs a blank line there, so one is added. In the
      # table, a row ends only at a newline after a |; any other newline is
      # a line break in the cell, so a cell can run over many lines. Pandoc
      # (and GFM) need a row on one line, so the row is joined, each line
      # break kept as a protected <br>.
      def join_multiline_cells(text)
        text.split(/(\n[ \t]*\n+)/, -1).map do |block|
          next block unless block.rstrip.end_with?('|')

          # A row may start with one space (TABLE_RE's " ?").
          start = block.index(/^ ?\|/)
          next block unless start

          before = block[0...start]
          table = block[start..].gsub(/^ (?=\|)/, '')
          # As Redmine: after a |, a newline is a line break only when the next
          # line doesn't start a row ({ or |) or a list or heading marker.
          # A newline at the end of the text is not a line break.
          table = table.gsub(/([^|\s])[ \t]*\n(?=[ \t]*\S)/) { "#{Regexp.last_match(1)} #{key('I', '<br>')} " }.
            gsub(/\|[ \t]*\n(?=[ \t]*\S)(?![ \t]*(?:[#*=]+(?:\s|$)|[{|]))/) { "| #{key('I', '<br>')} " }
          before.empty? ? table : "#{before}\n#{table}"
        end.join
      end

      # GFM has one header row and one alignment per column; Textile has a
      # header flag and an alignment on each cell. Pandoc takes a column's
      # alignment from any cell that has one, and drops the header flag of
      # cells below the first row. So, per table: a column keeps an
      # alignment only if all its body cells share it (else none, as most
      # of them were), and a header cell below the first row becomes bold.
      CELL_RE = /\A(_?)((?:[<>=]|\\\d+|\/\d+)*)\.(?=[ \t]|\z)(.*)\z/m
      def normalize_table_cells(text)
        text.split(/(\n[ \t]*\n+)/, -1).map do |block|
          lines = block.split("\n", -1)
          next block unless lines.any? && lines.all? {|l| l.blank? || l.match?(/\A[ \t]*\|.*\|[ \t]*\z/)}

          rows = lines.map {|l| l.blank? ? nil : l.strip[1..-2].split('|', -1).map {|c| split_cell(c)}}
          body = rows.each_with_index.reject {|r, k| r.nil? || (k == 0 && r.all? {|c| c[:header]})}.map(&:first)
          head = rows.first if rows.first&.all? {|c| c[:header]}
          width = rows.compact.map(&:size).max.to_i
          width.times do |col|
            aligns = body.map {|r| r[col] && r[col][:align]}.compact.uniq
            if aligns.size == 1
              head[col][:align] = '' if head && head[col]
            else
              rows.compact.each {|r| r[col][:align] = '' if r[col]}
            end
          end
          rows.each_with_index.map do |r, k|
            next lines[k] if r.nil?

            '|' + r.map {|c| join_cell(c, k > 0 || head.nil?)}.join('|') + '|'
          end.join("\n")
        end.join
      end

      def split_cell(cell)
        m = cell.match(CELL_RE)
        return {:header => false, :align => '', :spans => '', :text => cell} unless m

        {:header => m[1] == '_', :align => m[2].gsub(/[^<>=]/, ''), :spans => m[2].gsub(/[<>=]/, ''), :text => m[3]}
      end

      def join_cell(cell, body)
        text = cell[:text]
        bold = cell[:header] && body && text.strip.present?
        text = text.sub(/\A([ \t]*)(.*?)([ \t]*)\z/m) { "#{$1}#{key('I', '**')}#{$2}#{key('I', '**')}#{$3}" } if bold
        mods = "#{cell[:header] && !body ? '_' : ''}#{cell[:align]}#{cell[:spans]}"
        mods.empty? ? text : "#{mods}. #{text.lstrip}"
      end

      # "text(title)":url, which Pandoc reads as a link without its title.
      def protect_titled_links(text)
        text.gsub(%r{"([^"\n(]+)\(([^)\n]+)\)":([^\s"<>]+?)(?=[.,;:!?)\]]*(?:\s|\z))}) do
          label, title, url = Regexp.last_match.captures
          key('I', "[#{label}](#{url} \"#{title.gsub('"', '&quot;')}\")")
        end
      end

      # AB(Full name): Redmine's Textile shows "AB" with the full name as a
      # tooltip (<abbr>; redcloth3 #pgl: 2+ capitals, then a word boundary).
      # It runs between tags, so never when the parentheses hold a URL or an
      # email address (already links). Kept so. Placeholders (RPTF...X) skipped.
      def protect_acronyms(text)
        text.gsub(/\b(?!RPTF)([A-Z][A-Z0-9]{1,})\b\(((?:(?!https?:|www\.|mailto:)[^()\n@])+)\)/) do
          key('I', %(<abbr title="#{CGI.escapeHTML(Regexp.last_match(2))}">#{Regexp.last_match(1)}</abbr>))
        end
      end

      # Redmine's Textile shows HTML tags as typed (except <pre>, <code>,
      # <notextile> and comments): <phone>, <Contact Name>, <b>. CommonMark
      # would hide or render them, so their < is kept as text. It becomes
      # &lt; outside code and < inside code (see Converter#resolve_lt).
      def protect_html_like(text)
        text.gsub(%r{<(?=/?[A-Za-z])(?!/?(?:code|notextile)\b)}) { key('I', LT) }
      end

      # Line starts that are plain text in Redmine's Textile but structure in
      # CommonMark: "1. ", "- ", "+ " (lists), and === or --- under a line
      # (headings). A > line is a quote in both, so it's kept as a quote.
      def protect_line_starts(text)
        previous = ''
        text.lines.map do |line|
          out =
            if (m = line.match(/\A([ \t]*)(\d+)([.)])([ \t]+\S)/))
              "#{m[1]}#{key('I', "#{m[2]}\\#{m[3]}")}#{line[(m[1].size + m[2].size + 1)..]}"
            elsif (m = line.match(/\A([ \t]*)([-+])([ \t]+\S)/))
              "#{m[1]}#{key('I', "\\#{m[2]}")}#{line[(m[1].size + 1)..]}"
            elsif previous.strip != '' && (m = line.match(/\A([ \t]*)(=+|-{2,})[ \t]*$/))
              "#{m[1]}#{key('I', "\\#{m[2]}")}#{line[(m[1].size + m[2].size)..]}"
            elsif (m = line.match(/\A([ \t]*)(>+)/))
              "#{m[1]}#{key('I', m[2].chars.join(' '))}#{line[(m[1].size + m[2].size)..]}"
            else
              line
            end
          previous = line
          out
        end.join
      end

      # Redmine's Textile quotes lines starting with > and renders what follows
      # the markers as ordinary blocks, so a table there is a table in the
      # quote. A one-level quote holding a table is converted on its own
      # (nested) and quoted again line by line; GFM allows tables in quotes.
      def protect_quoted_tables(text)
        text.gsub(/(?:^>[^\n]*(?:\n|\z))+/) do |run|
          lines = run.split("\n")
          next run unless lines.all? {|l| l[/\A[> ]+/].count('>') == 1}

          inner = lines.map {|l| l.sub(/\A[> ]+/, '')}.join("\n")
          next run unless inner.split(/\n[ \t]*\n/).any? {|b| b.rstrip.end_with?('|') && b.match?(/^ ?\|/)}

          @nested << [:quote, inner, nil]
          "\n#{key('B', "RPTFN#{@nested.size - 1}X")}\n#{run.end_with?("\n") ? "\n" : ''}"
        end
      end

      def protect_macros(text)
        text.gsub(ApplicationHelper::MACROS_RE) do
          m = Regexp.last_match
          full = m[0]
          name = m[4].to_s
          block = m[7]
          if m[2].blank? && block.present? && BLOCK_MACROS.include?(name)
            open = full[0, full.index(block)]
            @nested << [open, block.strip, '}}']
            "\n\n#{key('B', "RPTFN#{@nested.size - 1}X")}\n\n"
          elsif block.present?
            "\n\n#{key('B', full)}\n\n"
          else
            key('I', full)
          end
        end
      end

      def protect_links(text)
        text.gsub(ApplicationHelper::LINKS_RE) do
          m = Regexp.last_match
          # Leave HTML links and @mentions to Pandoc (Textile's @code@ uses @ too).
          if m[:tag_content] || m[:sep4]
            m[0]
          else
            leading = m[:leading].to_s
            leading + key('I', m[0][leading.length..])
          end
        end
      end
    end
    private_constant :Protected
  end
end

# frozen_string_literal: true

require 'csv'

module RedmineProjectTextFormat
  # The conversion warning log: things a user should look at, or fix by hand,
  # after a conversion, each with a link to the item.
  #
  #   W1 rendering changed a lot          W6 style or class lost
  #   W2 merged table cells               W7 block macro with Textile inside
  #   W3 table without a header           W8 include across formats
  #   W4 mixed list rebuilt               W9 failed to convert
  #   W5 image float lost
  module Warnings
    CATEGORIES = %w(W1 W2 W3 W4 W5 W6 W7 W8 W9).freeze

    PRE = %r{<pre(?:\s[^>]*)?>.*?</pre>}mi
    MERGED_CELLS = %r{^\s*\|.*?[\\/]\d+\.}
    MIXED_LIST = /^(?:\*+#|#+\*)[*#]*[ \t]/
    IMAGE_FLOAT = %r{![<>][^\s!]+!}
    # A class or style that CommonMark can't keep: on headings, tables, quotes, table rows,
    # and a class on a paragraph (a paragraph's style and indent are kept).
    STYLE_LOST = /^(?:(?:h[1-6]|table|bq)[<>=()]*(?:\{[^}\n]*\}|\([^)\n]+\))[^.\s]*\.(?:\s|$)|p[<>=]*\([^)\n(]+\)[^.\s]*\.\s|\s*(?:\([^)\n]*\)|\{[^}\n]*\})+\.\s*\|)/

    def self.label(category)
      ::I18n.t("rptf_warning_#{category}")
    end

    def self.hint(category)
      ::I18n.t("rptf_warning_hint_#{category}")
    end

    # [[category, detail], ...] for one current text (Textile source) whose
    # rendering matched by ratio.
    def self.categories_for(textile, ratio, threshold)
      found = []
      found << ['W1', "#{(ratio * 100).round}%"] if ratio < threshold
      src = textile.to_s.gsub(/\r\n?/, "\n").gsub(PRE, '')
      found << ['W2', nil] if src.match?(MERGED_CELLS)
      found << ['W3', nil] if headerless_table?(src)
      found << ['W4', nil] if src.match?(MIXED_LIST)
      found << ['W5', nil] if src.match?(IMAGE_FLOAT)
      found << ['W6', nil] if src.match?(STYLE_LOST)
      blocks = src.scan(ApplicationHelper::MACROS_RE).select do |m|
        m[1].blank? && m[6].present? && !Converter::BLOCK_MACROS.include?(m[3].to_s)
      end
      found << ['W7', blocks.map {|m| m[3]}.uniq.join(', ')] if blocks.any?
      found
    end

    # A Textile table (a block of lines starting with |) with no |_. header cell.
    def self.headerless_table?(src)
      src.split(/\n[ \t]*\n/).any? do |block|
        lines = block.lines.map(&:strip).reject {|l| l.empty? || l.match?(/\Atable(\([^)]*\))?[^.]*\.\z/)}
        lines.any? && lines.all? {|l| l.start_with?('|')} && lines.none? {|l| l.include?('|_.')}
      end
    end

    def self.build(category, project, item, detail = nil)
      {
        :category => category, :project_id => project.id, :kind => item.kind.to_s,
        :record_id => item.record.id, :label => item.label.to_s[0, 255],
        :url => url_for(item.kind, item.record, project), :detail => detail.to_s[0, 255].presence
      }
    end

    # W8 for one cross-format include link. The item is the including page.
    def self.include_warning(project, link)
      owner = ::Project.find_by(:id => link['from_project_id'])
      return nil unless owner

      {
        :category => 'W8', :project_id => project.id, :kind => 'wiki_content', :record_id => nil,
        :label => "Wiki page #{link['from']} includes #{link['to']}"[0, 255],
        :url => routes.project_wiki_page_path(owner, link['from_title']),
        :detail => ::I18n.t(:rptf_text_other_project_format, :project => link['other_project'],
                            :text_format => RedmineProjectTextFormat.format_label(link['other_format']))[0, 255]
      }
    end

    def self.routes
      Rails.application.routes.url_helpers
    end

    # Path of the page where the item is seen and edited.
    def self.url_for(kind, record, project)
      r = routes
      case kind.to_sym
      when :project then r.settings_project_path(project)
      when :issue then r.issue_path(record.id)
      when :journal then r.issue_path(record.journalized_id, :anchor => "change-#{record.id}")
      when :journal_detail then r.issue_path(record.journal.journalized_id, :anchor => "change-#{record.journal_id}")
      when :wiki_content then r.project_wiki_page_path(project, record.page.title)
      when :wiki_version then r.project_wiki_page_path(project, record.page.title, :version => record.version)
      when :message then r.board_message_path(record.board_id, record.id)
      when :news then r.news_path(record.id)
      when :comment then r.news_path(record.commented_id)
      when :document then r.document_path(record.id)
      when :custom_value
        record.customized.is_a?(::Issue) ? r.issue_path(record.customized_id) : r.settings_project_path(project)
      end
    rescue StandardError
      nil
    end

    # Absolute URL, from Administration > Settings (host name, protocol), for the CSV.
    def self.absolute(path)
      return path if path.blank? || Setting.host_name.blank?

      "#{Setting.protocol}://#{Setting.host_name.sub(%r{/\z}, '')}#{path}"
    end

    def self.to_csv(warnings)
      CSV.generate do |csv|
        csv << [::I18n.t(:rptf_label_category), ::I18n.t(:rptf_label_category_name), ::I18n.t(:label_project),
                ::I18n.t(:rptf_label_item), ::I18n.t(:rptf_label_link), ::I18n.t(:rptf_label_detail)]
        warnings.each do |w|
          csv << [w.category, label(w.category), w.project&.identifier, w.label, absolute(w.url), w.detail]
        end
      end
    end
  end
end

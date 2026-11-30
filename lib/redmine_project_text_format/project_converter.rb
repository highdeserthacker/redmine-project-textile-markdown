# frozen_string_literal: true

require 'cgi/escape'                                  # CGI.escapeHTML and unescapeHTML only; full 'cgi' is gone in Ruby 4.0

module RedmineProjectTextFormat
  # All formatted text of one project, and its conversion from Textile to
  # CommonMark. Writes use update_columns: no callbacks, journals,
  # notifications or updated_on changes.
  #
  # Warnings (see Warnings) are collected for current content only (what
  # users can edit); history (old wiki versions, description history) is
  # converted and counted.
  class ProjectConverter
    Item = Struct.new(:kind, :record, :attr, :label, :text)

    # Raised by convert! when items failed; carries the report.
    class FailedItems < RedmineProjectTextFormat::Error
      attr_reader :report

      def initialize(report)
        @report = report
        super("#{report['failures'].size} items failed to convert; nothing was written")
      end
    end

    FLAG_BELOW = 0.9    # W1: rendered words in common below this
    MS_PER_ITEM = 8     # time estimate: Pandoc measured at 5.3 ms/text batched (2026-11-28), plus writes
    HISTORY_KINDS = %i(wiki_version journal_detail).freeze

    attr_reader :project

    # warnings: an array to append warning hashes to (see Warnings.build).
    def initialize(project, converter: nil, progress: nil, warnings: nil)
      @project = project
      @converter = converter || Converter.new
      @progress = progress
      @warnings = warnings
    end

    # Converts one moved or copied issue: description, notes, and the
    # description history (journal details).
    def self.convert_issue!(issue, converter: Converter.new)
      items = []
      items << Item.new(:issue, issue, :description, "Issue ##{issue.id}", issue.read_attribute(:description))
      ::Journal.where(:journalized_type => 'Issue', :journalized_id => issue.id).find_each do |j|
        items << Item.new(:journal, j, :notes, "Journal ##{j.id}", j.notes)
        ::JournalDetail.where(:journal_id => j.id, :property => 'attr', :prop_key => 'description').find_each do |d|
          items << Item.new(:journal_detail, d, :old_value, "Journal detail ##{d.id}", d.old_value)
          items << Item.new(:journal_detail, d, :value, "Journal detail ##{d.id}", d.value)
        end
      end
      items.reject! {|i| i.text.blank?}
      converted = converter.convert_many(items.map(&:text))
      items.each_with_index {|item, k| write(item, converted[k])}
      items.size
    end

    def self.write(item, text)
      record = item.record
      if record.is_a?(::WikiContentVersion)
        record.text = text
        record.update_columns(:data => record.data, :compression => record.compression)
      else
        record.update_columns(item.attr => text)
      end
    end

    def self.read(record, attr)
      record.is_a?(::WikiContentVersion) && attr == :text ? record.text : record.read_attribute(attr)
    end

    # [kind, scope, attributes] for every kind of formatted text in the project.
    def scopes
      pid = project.id
      issues = ::Issue.table_name
      journals = ::Journal.table_name
      issue_journals = ::Journal.joins("INNER JOIN #{issues} ON #{issues}.id = #{journals}.journalized_id").
        where(:journalized_type => 'Issue').where(issues => {:project_id => pid})
      list = [
        [:project, ::Project.where(:id => pid), [:description]],
        [:issue, ::Issue.where(:project_id => pid).where.not(:description => [nil, '']), [:description]],
        [:journal, issue_journals.where.not(:notes => [nil, '']), [:notes]],
        [:journal_detail,
         ::JournalDetail.joins(:journal).joins("INNER JOIN #{issues} ON #{issues}.id = #{journals}.journalized_id").
           where(journals => {:journalized_type => 'Issue'}).where(issues => {:project_id => pid}).
           where(:property => 'attr', :prop_key => 'description'),
         [:old_value, :value]],
        [:wiki_content, ::WikiContent.joins(:page => :wiki).where(::Wiki.table_name => {:project_id => pid}), [:text]],
        [:wiki_version, ::WikiContentVersion.joins(:page => :wiki).where(::Wiki.table_name => {:project_id => pid}), [:text]],
        [:message, ::Message.joins(:board).where(::Board.table_name => {:project_id => pid}), [:content]],
        [:news, ::News.where(:project_id => pid), [:description]],
        [:comment, ::Comment.where(:commented_type => 'News', :commented_id => ::News.where(:project_id => pid).select(:id)), [:content]],
        [:document, ::Document.where(:project_id => pid).where.not(:description => [nil, '']), [:description]]
      ]
      formatted_fields = ::CustomField.where("format_store LIKE ?", '%text_formatting: full%').pluck(:id)
      if formatted_fields.any?
        list << [:custom_value,
                 ::CustomValue.where(:custom_field_id => formatted_fields).
                   where("(customized_type = 'Issue' AND customized_id IN (?)) OR (customized_type = 'Project' AND customized_id = ?)",
                         ::Issue.where(:project_id => pid).select(:id), pid),
                 [:value]]
      end
      list
    end

    # Rows per kind (journal details count twice: old and new value).
    def counts
      scopes.to_h {|kind, scope, attrs| [kind, scope.count * attrs.size]}
    end

    def total
      counts.values.sum
    end

    def estimate_seconds
      (total * MS_PER_ITEM / 1000.0).ceil
    end

    # {{include}} links into or out of this project whose other side is in
    # another project, with that project's format.
    def include_links
      links = []
      ::WikiContent.where("text LIKE ?", '%{{include(%').includes(:page => {:wiki => :project}).find_each do |content|
        owner = content.page&.wiki&.project
        next unless owner

        content.text.to_s.scan(/\{\{include\(([^)]*)\)\}\}/).flatten.each do |arg|
          target = ::Wiki.find_page(arg.to_s.strip, :project => owner)
          target_project = target&.wiki&.project
          next unless target_project && target_project.id != owner.id
          next unless owner.id == project.id || target_project.id == project.id

          other = owner.id == project.id ? target_project : owner
          links << {
            'direction' => owner.id == project.id ? 'out' : 'in',
            'from' => "#{owner.identifier}:#{content.page.title}",
            'to' => "#{target_project.identifier}:#{target.title}",
            'from_project_id' => owner.id, 'from_title' => content.page.title,
            'other_project' => other.identifier,
            'other_format' => RedmineProjectTextFormat.format_for(other)
          }
        end
      end
      links
    end

    # Converts everything in memory, writes nothing. Returns a report.
    def dry_run
      report = base_report('dryrun')
      each_chunk(:lock => false) do |items|
        convert_chunk(items, report) {|item, text| warn_about(report, item, text)}
      end
      finish_report(report)
    end

    # Converts and writes everything, then sets the project to CommonMark.
    # With transaction: false, the caller holds the transaction (several
    # projects at once). Raises FailedItems if any item failed.
    def convert!(transaction: true)
      raise Error, "#{project.identifier} is already CommonMark" if
        RedmineProjectTextFormat.format_for(project) == RedmineProjectTextFormat::COMMON_MARK

      work = lambda do
        report = base_report('convert')
        each_chunk(:lock => true) do |items|
          convert_chunk(items, report) do |item, text|
            warn_about(report, item, text)
            self.class.write(item, text)
          end
        end
        raise FailedItems, finish_report(report) if report['failures'].any?

        project.update_column(:text_formatting, RedmineProjectTextFormat::COMMON_MARK)
        finish_report(report)
      end
      transaction ? ::ActiveRecord::Base.transaction { work.call } : work.call
    end

    private

    def base_report(mode)
      @started = Time.now
      @done = 0
      @total = total
      report = {
        'mode' => mode, 'project' => project.identifier, 'pandoc' => @converter.version,
        'counts' => counts.transform_keys(&:to_s), 'total' => @total, 'converted' => 0,
        'failures' => [], 'warnings' => Hash.new(0)
      }
      include_links.each do |link|
        next if link['other_format'] == RedmineProjectTextFormat::COMMON_MARK

        add_warning(report, Warnings.include_warning(project, link))
      end
      report
    end

    def finish_report(report)
      report['seconds'] = (Time.now - @started).round(1)
      report
    end

    def add_warning(report, warning)
      return unless warning

      report['warnings'][warning[:category]] += 1
      @warnings&.push(warning)
    end

    # W1 to W7 for current content.
    def warn_about(report, item, text)
      return if HISTORY_KINDS.include?(item.kind)

      ratio = similarity(item.text, text)
      Warnings.categories_for(item.text, ratio, FLAG_BELOW).each do |category, detail|
        add_warning(report, Warnings.build(category, project, item, detail))
      end
    end

    def each_chunk(lock:)
      scopes.each do |kind, scope, attrs|
        scope = scope.lock if lock
        scope.find_in_batches(:batch_size => 100) do |records|
          items = records.flat_map do |record|
            attrs.map {|attr| Item.new(kind, record, attr, label(kind, record, attr), self.class.read(record, attr))}
          end
          skipped = items.count {|i| i.text.blank?}
          tick(skipped)
          yield items.reject {|i| i.text.blank?}
        end
      end
    end

    def convert_chunk(items, report)
      return if items.empty?

      texts = items.map(&:text)
      converted =
        begin
          @converter.convert_many(texts)
        rescue Converter::Error
          # find the failing items one by one
          texts.map do |t|
            @converter.convert(t)
          rescue Converter::Error => e
            e
          end
        end
      items.each_with_index do |item, k|
        result = converted[k]
        if result.is_a?(Exception)
          report['failures'] << {'label' => item.label, 'error' => result.message[0, 300]}
          add_warning(report, Warnings.build('W9', project, item, result.message[0, 300]))
        else
          yield item, result
          report['converted'] += 1
        end
      end
      tick(items.size)
    end

    def tick(count)
      @done += count
      @progress&.call(@done, @total)
    end

    def label(kind, record, attr)
      case kind
      when :issue then "Issue ##{record.id}"
      when :journal then "Note ##{record.id} on issue ##{record.journalized_id}"
      when :journal_detail then "Description history ##{record.id} (#{attr})"
      when :wiki_content then "Wiki page #{record.page&.title}"
      when :wiki_version then "Wiki page #{record.page&.title} v#{record.version}"
      when :message then "Forum message ##{record.id}: #{record.subject}"
      when :news then "News ##{record.id}: #{record.title}"
      when :comment then "News comment ##{record.id}"
      when :document then "Document ##{record.id}: #{record.title}"
      when :custom_value then "Custom field value ##{record.id}"
      else "Project #{record.identifier}: description"
      end
    end

    # Share of words that the Textile and the CommonMark renderings have in
    # common (2 * common / (a + b)), as a rough check of a conversion.
    def similarity(textile, markdown)
      a = words(Redmine::WikiFormatting.to_html(RedmineProjectTextFormat::TEXTILE, textile.to_s))
      b = words(Redmine::WikiFormatting.to_html(RedmineProjectTextFormat::COMMON_MARK, markdown.to_s))
      return 1.0 if a.empty? && b.empty?

      ta = a.tally
      tb = b.tally
      common = ta.sum {|w, c| [c, tb[w].to_i].min}
      2.0 * common / (a.size + b.size)
    rescue StandardError
      0.0
    end

    # Words of the rendered text. Tags become spaces, so words on either side
    # of a <br> or a cell boundary stay apart.
    def words(html)
      CGI.unescapeHTML(html.to_s.gsub(/<[^>]*>/, ' ')).downcase.scan(/[[:alnum:]]+/)
    end
  end
end

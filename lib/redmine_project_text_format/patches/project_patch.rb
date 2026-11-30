# frozen_string_literal: true

module RedmineProjectTextFormat
  module Patches
    # Project: format column, default for new projects, copies keep the
    # source's format, and the format can only be set freely while the
    # project has no text (otherwise it changes through a conversion).
    module ProjectPatch
      def self.prepended(base)
        base.class_eval do
          safe_attributes 'text_formatting',
                          :if => lambda {|project, _user| project.new_record? || !project.rptf_has_text?}

          validates :text_formatting,
                    :inclusion => {:in => lambda {|_| Redmine::WikiFormatting.format_names.to_a}},
                    :allow_blank => true

          after_initialize :rptf_default_text_formatting
        end
      end

      def rptf_default_text_formatting
        return unless new_record? && has_attribute?(:text_formatting) && self[:text_formatting].blank?

        self.text_formatting = RedmineProjectTextFormat::DEFAULT_FOR_NEW
      end

      # A copy takes the source's format: its copied wiki, issues and boards
      # are written in it.
      def copy(project, options={})
        source = project.is_a?(::Project) ? project : ::Project.find(project)
        self.text_formatting = RedmineProjectTextFormat.format_for(source) if has_attribute?(:text_formatting)
        super
      end

      # True if the project holds any formatted text.
      def rptf_has_text?
        return false if new_record?
        return true if description.present?

        pid = id
        issues = ::Issue.table_name
        ::Issue.where(:project_id => pid).where.not(:description => [nil, '']).exists? ||
          ::Journal.joins("INNER JOIN #{issues} ON #{issues}.id = #{::Journal.table_name}.journalized_id").
            where(:journalized_type => 'Issue').where(issues => {:project_id => pid}).
            where.not(:notes => [nil, '']).exists? ||
          ::WikiContent.joins(:page => :wiki).where(::Wiki.table_name => {:project_id => pid}).exists? ||
          ::Message.joins(:board).where(::Board.table_name => {:project_id => pid}).exists? ||
          ::News.where(:project_id => pid).exists? ||
          ::Document.where(:project_id => pid).where.not(:description => [nil, '']).exists?
      end

      # A queued or running conversion that covers this project (itself, or as
      # a sub-project of another one).
      def rptf_conversion_running
        ::ProjectTextFormatConversion.where(:state => %w(queued running)).
          where("project_id = ? OR project_ids LIKE ?", id, "%#{id}%").
          order(:id).reverse_each.detect {|c| c.scope_projects.map(&:id).include?(id)}
      end
    end
  end
end

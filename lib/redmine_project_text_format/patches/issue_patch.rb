# frozen_string_literal: true

module RedmineProjectTextFormat
  module Patches
    # Moving or copying an issue between projects with different formats:
    # Textile to CommonMark is allowed when the user ticks "convert text", and
    # the issue's text is then converted; CommonMark to Textile is refused.
    module IssuePatch
      def self.prepended(base)
        base.class_eval do
          attr_reader :convert_text_format

          safe_attributes 'convert_text_format'
          validate :rptf_validate_format_move
          after_save :rptf_convert_after_move
        end
      end

      def convert_text_format=(value)
        @convert_text_format = (value == true || value.to_s == '1')
        RedmineProjectTextFormat::Current.move_conversion_confirmed = true if @convert_text_format
      end

      # [from, to] projects if this save moves or copies the issue to another project.
      def rptf_move_projects
        if new_record? && @copied_from && @copied_from.project_id != project_id
          [@copied_from.project, project]
        elsif persisted? && project_id_changed? && project_id_was
          [::Project.find_by(:id => project_id_was), project]
        end
      end

      # [from_format, to_format] if they differ for this move, else nil.
      def rptf_move_formats
        from, to = rptf_move_projects
        return nil unless from && to

        formats = [RedmineProjectTextFormat.format_for(from), RedmineProjectTextFormat.format_for(to)]
        formats.first == formats.last ? nil : formats
      end

      def rptf_move_text_present?
        description.present? ||
          (persisted? && ::Journal.where(:journalized => self).where.not(:notes => [nil, '']).exists?) ||
          @current_journal&.notes.present?
      end

      private

      def rptf_convert_confirmed?
        @convert_text_format || RedmineProjectTextFormat::Current.move_conversion_confirmed
      end

      def rptf_validate_format_move
        formats = rptf_move_formats
        return unless formats && rptf_move_text_present?

        target = project&.name.to_s
        if formats == [RedmineProjectTextFormat::TEXTILE, RedmineProjectTextFormat::COMMON_MARK]
          errors.add(:base, ::I18n.t(:rptf_error_issue_move_confirm, :project => target)) unless rptf_convert_confirmed?
        else
          errors.add(:base, ::I18n.t(:rptf_error_issue_move_refused, :project => target,
                                     :text_format => RedmineProjectTextFormat.format_label(formats.last)))
        end
      end

      def rptf_convert_after_move
        from =
          if previously_new_record?
            @copied_from&.project
          elsif saved_change_to_project_id?
            ::Project.find_by(:id => project_id_before_last_save)
          end
        return unless from && rptf_convert_confirmed?
        return unless RedmineProjectTextFormat.format_for(from) == RedmineProjectTextFormat::TEXTILE &&
                      RedmineProjectTextFormat.format_for(project) == RedmineProjectTextFormat::COMMON_MARK

        RedmineProjectTextFormat::ProjectConverter.convert_issue!(self)
      end
    end
  end
end

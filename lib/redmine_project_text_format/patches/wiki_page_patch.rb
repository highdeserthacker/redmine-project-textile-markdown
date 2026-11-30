# frozen_string_literal: true

module RedmineProjectTextFormat
  module Patches
    # Moving a wiki page to a wiki of a project with a different format is
    # refused (0.1.0): the rename form has no hook for a "convert text" box.
    module WikiPagePatch
      def self.prepended(base)
        base.class_eval do
          validate :rptf_validate_wiki_move
        end
      end

      private

      def rptf_validate_wiki_move
        return unless persisted? && wiki_id_changed? && wiki_id_was

        from = ::Wiki.find_by(:id => wiki_id_was)&.project
        to = wiki&.project
        from_format = RedmineProjectTextFormat.format_for(from)
        to_format = RedmineProjectTextFormat.format_for(to)
        return if from_format.nil? || to_format.nil? || from_format == to_format
        return if content.nil? || content.text.blank?

        errors.add(:base, ::I18n.t(:rptf_error_wiki_move_refused,
                                   :project => to.name,
                                   :text_format => RedmineProjectTextFormat.format_label(to_format)))
      end
    end
  end
end

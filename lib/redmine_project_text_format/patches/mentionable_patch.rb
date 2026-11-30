# frozen_string_literal: true

module RedmineProjectTextFormat
  module Patches
    # Mention scanning skips code blocks, whose syntax depends on the format.
    # Use the format of the object's own project.
    module MentionablePatch
      def scan_for_mentioned_users(content)
        RedmineProjectTextFormat.with_format(RedmineProjectTextFormat.format_for_object(self)) { super }
      end
    end
  end
end

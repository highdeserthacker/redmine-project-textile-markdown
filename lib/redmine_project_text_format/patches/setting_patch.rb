# frozen_string_literal: true

module RedmineProjectTextFormat
  module Patches
    # Prepended to Setting's singleton class. Every core reader of
    # Setting.text_formatting (formatter, toolbar, help, mail handler,
    # mentions, quote reply, ...) then follows the project in context.
    module SettingPatch
      def text_formatting
        RedmineProjectTextFormat.current_format.presence || super
      end
    end
  end
end

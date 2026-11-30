# frozen_string_literal: true

module RedmineProjectTextFormat
  module Patches
    # Makes the controller known to the request scope. @project is read only
    # when the format is asked for (in views), so the order of before_actions
    # doesn't matter.
    module ApplicationControllerPatch
      def process_action(*args)
        RedmineProjectTextFormat::Current.controller = self
        super
      end
    end
  end
end

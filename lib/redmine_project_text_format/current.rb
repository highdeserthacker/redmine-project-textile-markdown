# frozen_string_literal: true

module RedmineProjectTextFormat
  # Per-request (and per-job) state. Rails resets CurrentAttributes around
  # every request and every job, so nothing leaks between them.
  class Current < ActiveSupport::CurrentAttributes
    attribute :controller            # the controller handling the request
    attribute :format_stack          # formats pushed by with_format
    attribute :move_conversion_confirmed # user ticked "convert text" for a move in this request
  end
end

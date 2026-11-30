# frozen_string_literal: true

# Runs a project text conversion in the background, so that the user waits
# on a progress page rather than on a request that may time out.
class ProjectTextFormatConversionJob < ApplicationJob
  def perform(conversion_id)
    conversion = ProjectTextFormatConversion.find_by(:id => conversion_id)
    return unless conversion && conversion.state == 'queued'

    user_was = User.current
    User.current = conversion.user || User.anonymous
    RedmineProjectTextFormat::ConversionRunner.run(conversion)
  ensure
    User.current = user_was if defined?(user_was)
  end
end

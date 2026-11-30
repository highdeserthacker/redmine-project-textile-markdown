# frozen_string_literal: true

module RedmineProjectTextFormat
  module Patches
    # Incoming email: HTML-to-text conversion, hard-break handling and mention
    # scanning follow the target project's format.
    module MailHandlerPatch
      private

      def receive_issue
        project = begin
          target_project
        rescue StandardError
          nil
        end
        RedmineProjectTextFormat.with_project_format(project) { super }
      end

      def receive_issue_reply(issue_id, from_journal=nil)
        project = ::Issue.find_by(id: issue_id)&.project
        RedmineProjectTextFormat.with_project_format(project) { super }
      end

      def receive_journal_reply(journal_id)
        journal = ::Journal.find_by(id: journal_id)
        RedmineProjectTextFormat.with_project_format(RedmineProjectTextFormat.owner_project(journal)) { super }
      end

      def receive_message_reply(message_id)
        project = ::Message.find_by(id: message_id)&.project
        RedmineProjectTextFormat.with_project_format(project) { super }
      end

      def receive_news_reply(news_id)
        project = ::News.find_by(id: news_id)&.project
        RedmineProjectTextFormat.with_project_format(project) { super }
      end

      def receive_comment_reply(comment_id)
        comment = ::Comment.find_by(id: comment_id)
        RedmineProjectTextFormat.with_project_format(RedmineProjectTextFormat.owner_project(comment)) { super }
      end
    end
  end
end

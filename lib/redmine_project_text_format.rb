# frozen_string_literal: true

# Core rules of the plugin: which text format applies where.
#
# Setting.text_formatting is patched to return, in order:
#   1. the innermost format pushed with with_format (object scope: the
#      project that owns the text being rendered),
#   2. the format of the current controller's @project (request scope:
#      toolbars, previews, help, section editing),
#   3. the stored global setting.
module RedmineProjectTextFormat
  DEFAULT_FOR_NEW = 'common_mark'
  TEXTILE = 'textile'
  COMMON_MARK = 'common_mark'

  class Error < StandardError; end

  # Formats this Redmine knows, as [label, name] for selects. CommonMark first.
  def self.format_options
    names = Redmine::WikiFormatting.format_names.to_a
    [[COMMON_MARK, ::I18n.t(:rptf_format_common_mark)], [TEXTILE, ::I18n.t(:rptf_format_textile)]].
      select {|name, _| names.include?(name)}.
      map {|name, label| [label, name]}
  end

  def self.format_label(name)
    format_options.detect {|_, n| n == name}&.first || name.to_s
  end

  # The stored global setting, bypassing the patched reader.
  def self.global_format
    Setting[:text_formatting].to_s
  end

  # Format of a project: its own setting, else the global one. nil if no project.
  def self.format_for(project)
    return nil unless project.is_a?(::Project)

    value = project.has_attribute?(:text_formatting) ? project[:text_formatting] : nil
    value.presence || global_format
  end

  # The project that owns an object holding formatted text, or nil.
  def self.owner_project(obj)
    case obj
    when nil then nil
    when ::Project then obj
    when ::CustomValue then owner_project(obj.customized)
    when ::Comment then owner_project(obj.commented)
    else
      obj.respond_to?(:project) ? obj.project : nil
    end
  rescue StandardError
    nil
  end

  def self.format_for_object(obj)
    format_for(owner_project(obj))
  end

  # Runs the block with the given format in object scope. Nests.
  def self.with_format(format)
    return yield if format.blank?

    stack = (Current.format_stack ||= [])
    stack.push(format)
    begin
      yield
    ensure
      stack.pop
    end
  end

  def self.with_project_format(project, &block)
    with_format(format_for(project), &block)
  end

  # The format the patched Setting.text_formatting returns, or nil for the global one.
  def self.current_format
    stack = Current.format_stack
    return stack.last if stack.present?

    controller = Current.controller
    project = controller&.instance_variable_get(:@project)
    format_for(project)
  end

  def self.apply_patches
    {
      ::Setting.singleton_class => Patches::SettingPatch,
      ::ApplicationHelper => Patches::ApplicationHelperPatch,
      ::ApplicationController => Patches::ApplicationControllerPatch,
      ::HelpController => Patches::HelpControllerPatch,
      ::Project => Patches::ProjectPatch,
      ::Issue => Patches::IssuePatch,
      ::WikiPage => Patches::WikiPagePatch,
      ::MailHandler => Patches::MailHandlerPatch,
      ::Redmine::Acts::Mentionable::InstanceMethods => Patches::MentionablePatch,
      ::Redmine::WikiFormatting::Textile::Helper => Patches::WikiToolbarPatch,
      ::Redmine::WikiFormatting::CommonMark::Helper => Patches::WikiToolbarPatch
    }.each do |target, patch|
      target.prepend(patch) unless target.ancestors.include?(patch)
    end
    Hooks # load the view hooks
  end
end

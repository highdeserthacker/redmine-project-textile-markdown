# frozen_string_literal: true

# Adds the per-project format. Existing projects get the current global
# format, so that nothing changes for them.
class AddTextFormattingToProjects < ActiveRecord::Migration[7.2]
  def up
    add_column :projects, :text_formatting, :string, :limit => 30, :null => true
    global = Setting[:text_formatting].to_s.presence || 'textile'
    execute("UPDATE #{quote_table_name('projects')} SET text_formatting = #{quote(global)}")
  end

  def down
    remove_column :projects, :text_formatting
  end
end

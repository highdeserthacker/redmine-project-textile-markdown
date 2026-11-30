# frozen_string_literal: true

class CreateProjectTextFormatConversions < ActiveRecord::Migration[7.2]
  def change
    create_table :project_text_format_conversions do |t|
      t.integer :project_id, :null => false
      t.text :project_ids                          # JSON: this project and the chosen sub-projects
      t.integer :user_id
      t.string :mode, :limit => 10, :null => false
      t.string :state, :limit => 10, :null => false, :default => 'queued'
      t.integer :previous_status
      t.integer :total
      t.integer :done_count
      t.text :message
      t.text :report, :limit => 16.megabytes
      t.datetime :started_on
      t.datetime :finished_on
      t.datetime :created_on
      t.datetime :updated_on
    end
    add_index :project_text_format_conversions, :project_id
  end
end

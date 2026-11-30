# frozen_string_literal: true

# The conversion warning log: one row per warning, no upper bound.
class CreateProjectTextFormatWarnings < ActiveRecord::Migration[7.2]
  def change
    create_table :project_text_format_warnings do |t|
      t.integer :conversion_id, :null => false
      t.integer :project_id
      t.string :category, :limit => 4, :null => false
      t.string :kind, :limit => 30
      t.integer :record_id
      t.string :label
      t.string :url, :limit => 1024
      t.string :detail
    end
    add_index :project_text_format_warnings, [:conversion_id, :category]
  end
end

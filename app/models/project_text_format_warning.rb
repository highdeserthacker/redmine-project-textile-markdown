# frozen_string_literal: true

# One entry of a conversion's warning log: what to look at, with a link.
class ProjectTextFormatWarning < ApplicationRecord
  belongs_to :conversion, :class_name => 'ProjectTextFormatConversion'
  belongs_to :project, :optional => true
end

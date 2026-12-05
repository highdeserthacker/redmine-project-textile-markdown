# frozen_string_literal: true

resources :projects, :only => [] do
  resources :text_format_conversions, :controller => 'project_text_format_conversions',
                                      :only => [:new, :create, :show] do
    member do
      post :restore
      get :warnings
    end
  end
end

get 'projects/:id/text_format', :to => 'project_text_formats#show', :as => 'project_text_format'

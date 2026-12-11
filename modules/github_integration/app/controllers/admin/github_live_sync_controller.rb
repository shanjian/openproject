# frozen_string_literal: true

#-- copyright
# OpenProject is an open source project management software.
# Copyright (C) the OpenProject GmbH
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License version 3.
#
# OpenProject is a fork of ChiliProject, which is a fork of Redmine. The copyright follows:
# Copyright (C) 2006-2013 Jean-Philippe Lang
# Copyright (C) 2010-2013 the ChiliProject Team
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License
# as published by the Free Software Foundation; either version 2
# of the License, or (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program; if not, write to the Free Software
# Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
#
# See COPYRIGHT and LICENSE files for more details.
#++

module Admin
  ##
  # Administration page for the instance wide settings of GitHub live sync (see
  # OpenProject::GithubIntegration::LiveSync): the GitHub access token, where to
  # search and the user pull requests and branches are linked as. Projects can
  # override them (see Projects::Settings::GithubController).
  #
  # The token is never rendered back into the page. Leaving the field empty keeps
  # the saved token, which is why this does not use the generic plugin settings
  # form (it replaces all settings with what was submitted).
  class GithubLiveSyncController < ApplicationController
    LiveSync = OpenProject::GithubIntegration::LiveSync

    layout "admin"

    menu_item :admin_github_live_sync

    before_action :require_admin
    before_action :load_configuration

    def show
      @values = stored_values
    end

    def update
      input = LiveSync::FormInput.from(params)
      @values = input.values
      problems = problems_with(input)

      if problems.empty?
        store_settings(input)
        redirect_to admin_github_live_sync_path, notice: t(:notice_successful_update)
      else
        flash.now[:error] = problems.join(" ")
        render :show, status: :unprocessable_entity
      end
    end

    # Always checks what is saved, not what is typed into the form.
    def check
      @values = stored_values
      @check = LiveSync::ConnectionCheck.new(@configuration).call if @configuration.enabled?

      render :show
    end

    private

    def load_configuration
      @configuration = LiveSync::Configuration.current
      @projects_overriding = GithubProjectSetting.count
    end

    def stored_values
      stored = Hash(Setting.plugin_openproject_github_integration)

      {
        scopes: @configuration.scopes.join("\n"),
        user_login: User.find_by(id: stored["github_user_id"].presence)&.login.to_s,
        ttl: stored["github_live_search_ttl"].to_s
      }
    end

    def problems_with(input)
      LiveSync::Validations.scope_problems(input.scopes) +
        user_problems(input.user_login) +
        LiveSync::Validations.ttl_problems(input.ttl)
    end

    def user_problems(login)
      return [] if login.blank? || User.active.find_by_login(login)

      [t("github_live_sync.errors.unknown_user", login:)]
    end

    def store_settings(input)
      stored = Hash(Setting.plugin_openproject_github_integration)

      Setting.plugin_openproject_github_integration = stored.merge(
        "github_access_token" => input.token_for(stored["github_access_token"]),
        "github_live_search_scopes" => input.normalized_scopes,
        "github_user_id" => user_id_for(input.user_login),
        "github_live_search_ttl" => input.ttl_value
      )
    end

    def user_id_for(login)
      User.active.find_by_login(login)&.id if login.present?
    end
  end
end

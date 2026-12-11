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

module Projects
  module Settings
    ##
    # Where a project looks for pull requests and branches on GitHub, overriding the
    # instance wide settings of GitHub live sync (see Admin::GithubLiveSyncController).
    # The token is optional: without one, the instance's token is used.
    #
    # Work packages of other projects are never linked, even if a pull request
    # mentions them.
    class GithubController < Projects::SettingsController
      LiveSync = OpenProject::GithubIntegration::LiveSync

      menu_item :settings_github

      before_action :require_github_module
      before_action :load_setting

      def show
        @values = stored_values
      end

      def update
        input = LiveSync::FormInput.from(params)
        assign(input)
        problems = problems_with(input)

        if problems.empty?
          @setting.save!
          redirect_to project_settings_github_path(@project), notice: t(:notice_successful_update)
        else
          rerender(input, problems)
        end
      end

      # Goes back to the instance wide settings.
      def destroy
        @setting.destroy! if @setting.persisted?

        redirect_to project_settings_github_path(@project), notice: t("github_live_sync.project.reset")
      end

      # Always checks what is saved, not what is typed into the form.
      def check
        @values = stored_values
        @check = LiveSync::ConnectionCheck.new(@configuration).call if @configuration.enabled?

        render :show
      end

      private

      # Like the other settings pages, this is for those who may edit the project.
      def authorize
        do_authorize(:edit_project)
      end

      def require_github_module
        render_404 unless @project.module_enabled?(:github)
      end

      def load_setting
        # What applies now, before anything is assigned to the setting
        @configuration = LiveSync::Configuration.for(@project)
        @setting = @project.github_project_setting || @project.build_github_project_setting
        # Whether the project has a token of its own, whatever is typed into the form
        @own_token = @setting.access_token.present?
      end

      def assign(input)
        @setting.assign_attributes(access_token: input.token_for(@setting.access_token),
                                   search_scopes: input.scopes,
                                   search_ttl: input.ttl_value)
      end

      def problems_with(input)
        # The time is checked as entered too, as "12.5" would pass for 12 once read
        LiveSync::Validations.ttl_problems(input.ttl) + (@setting.valid? ? [] : @setting.errors.full_messages)
      end

      def stored_values
        { scopes: @setting.search_scopes.to_s.tr(" ", "\n"), ttl: @setting.search_ttl.to_s }
      end

      def rerender(input, problems)
        @values = input.values
        flash.now[:error] = problems.uniq.join(" ")

        render :show, status: :unprocessable_entity
      end
    end
  end
end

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

module API
  module V3
    module GithubBranches
      class GithubBranchesByWorkPackageAPI < ::API::OpenProjectAPI
        after_validation do
          authorize_in_work_package(:show_github_content, work_package: @work_package)
          # Most recently updated first
          @github_branches = @work_package.github_branches.order(github_updated_at: :desc, id: :desc)
        end

        resources :github_branches do
          get do
            # Asks GitHub for new and deleted branches first (if configured), so the
            # work package does not depend on webhooks reaching OpenProject.
            OpenProject::GithubIntegration::LiveSync.refresh_branches(@work_package)

            path = api_v3_paths.github_branches_by_work_package(@work_package.id)
            GithubBranchCollectionRepresenter.new(@github_branches,
                                                  @github_branches.count,
                                                  self_link: path,
                                                  current_user:)
          end
        end
      end
    end
  end
end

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

module OpenProject::GithubIntegration
  ##
  # Brings the GitHub data of a work package up to date by asking the GitHub API,
  # instead of waiting for webhooks.
  #
  # Webhooks need GitHub to reach OpenProject, which is not possible for an
  # instance behind a VPN or firewall. Live sync only needs OpenProject to be able
  # to reach api.github.com. It is called when the pull requests or branches of a
  # work package are requested (i.e. when the GitHub tab, or the work package's
  # tab badge, is loaded) and stores what it finds with the very same services
  # the webhook handlers use. Everything is then served from the database as
  # usual, so the webhooks and live sync can be used side by side.
  #
  # Live sync is off unless an access token and at least one search scope are
  # configured, see {Configuration}. It never raises: when GitHub cannot be
  # reached (or rate limits us), the data already stored is served.
  module LiveSync
    module_function

    def refresh_pull_requests(work_package)
      Refresher.call(work_package, :pull_requests) do |config, client|
        PullRequestSync.new(work_package, config:, client:).call
      end
    end

    def refresh_branches(work_package)
      Refresher.call(work_package, :branches) do |config, client|
        BranchSync.new(work_package, config:, client:).call
      end
    end
  end
end

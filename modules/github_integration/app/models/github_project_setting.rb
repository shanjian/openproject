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

##
# The live sync settings of a single project, overriding the instance wide ones
# (see OpenProject::GithubIntegration::LiveSync::Configuration.for).
#
# A project overrides the instance settings by saying where to search. The token
# is optional: without one, the instance's token is used.
class GithubProjectSetting < ApplicationRecord
  belongs_to :project, optional: false

  validates :project_id, uniqueness: true
  validate :settings_are_usable

  before_save :normalize_search_scopes

  # Whether the project searches on its own, instead of with the instance wide settings.
  def overriding?
    search_scopes.present?
  end

  private

  def settings_are_usable
    problems = OpenProject::GithubIntegration::LiveSync::Validations.scope_problems(search_scopes)
    problems += OpenProject::GithubIntegration::LiveSync::Validations.ttl_problems(search_ttl)
    problems << I18n.t("github_live_sync.errors.project_needs_scopes") if search_scopes.blank?

    problems.each { |problem| errors.add(:base, problem) }
  end

  # Saves the places to search the way they are read.
  def normalize_search_scopes
    self.search_scopes = OpenProject::GithubIntegration::LiveSync::Configuration
                           .new({ "github_live_search_scopes" => search_scopes })
                           .scopes
                           .join(" ")
  end
end

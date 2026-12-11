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

module OpenProject::GithubIntegration::LiveSync
  ##
  # What the settings forms (instance wide and per project) check before saving.
  # Returns the problems as messages, so every form says the same.
  module Validations
    TTL_RANGE = (10..3600)

    module_function

    def scope_problems(raw)
      config = Configuration.new({ "github_live_search_scopes" => raw })
      problems = []

      if config.ignored_scope_entries.any?
        problems << I18n.t("github_live_sync.errors.ignored_scopes", entries: config.ignored_scope_entries.join(", "))
      end
      problems << I18n.t("github_live_sync.errors.too_many_scopes", max: Configuration::MAX_SCOPES) if config.too_many_scopes?

      problems
    end

    # @param raw [String, Integer, nil] as entered, `nil` and empty stand for the default
    def ttl_problems(raw)
      return [] if raw.blank? || TTL_RANGE.cover?(Integer(raw.to_s, exception: false))

      [I18n.t("github_live_sync.errors.invalid_ttl", min: TTL_RANGE.min, max: TTL_RANGE.max)]
    end
  end
end

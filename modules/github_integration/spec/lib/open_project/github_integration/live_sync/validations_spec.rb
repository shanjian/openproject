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

require_relative "../../../../spec_helper"

RSpec.describe OpenProject::GithubIntegration::LiveSync::Validations do
  describe ".scope_problems" do
    it "has none for usable places" do
      expect(described_class.scope_problems("acme other/repo")).to be_empty
      expect(described_class.scope_problems(nil)).to be_empty
    end

    it "names the entries that are not understood" do
      expect(described_class.scope_problems("acme a/b/c we!rd")).to contain_exactly(
        I18n.t("github_live_sync.errors.ignored_scopes", entries: "a/b/c, we!rd")
      )
    end

    it "complains about too many" do
      raw = (1..21).map { |i| "org#{i}" }.join(" ")

      expect(described_class.scope_problems(raw)).to contain_exactly(
        I18n.t("github_live_sync.errors.too_many_scopes", max: 20)
      )
    end
  end

  describe ".ttl_problems" do
    it "has none for empty or usable values" do
      [nil, "", " ", "10", "3600", 60].each do |value|
        expect(described_class.ttl_problems(value)).to be_empty, "expected #{value.inspect} to be fine"
      end
    end

    it "complains about the others" do
      ["9", "3601", "abc", "12.5", "-1", 0].each do |value|
        expect(described_class.ttl_problems(value)).to contain_exactly(
          I18n.t("github_live_sync.errors.invalid_ttl", min: 10, max: 3600)
        ), "expected #{value.inspect} to be rejected"
      end
    end
  end
end

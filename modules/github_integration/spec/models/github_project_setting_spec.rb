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

require "spec_helper"

RSpec.describe GithubProjectSetting do
  subject(:setting) { build(:github_project_setting, project:, **attributes) }

  let(:project) { create(:project) }
  let(:attributes) { {} }

  it { is_expected.to be_valid }

  it "belongs to a project" do
    setting.project = nil

    expect(setting).not_to be_valid
  end

  it "is removed with the project" do
    setting.save!

    expect { project.destroy }.to change(described_class, :count).by(-1)
  end

  it "is available from the project" do
    setting.save!

    expect(project.reload.github_project_setting).to eq(setting)
  end

  it "exists once per project" do
    setting.save!

    expect(build(:github_project_setting, project:)).not_to be_valid
  end

  describe "#overriding?" do
    it { is_expected.to be_overriding }

    context "without places to search" do
      let(:attributes) { { search_scopes: "" } }

      it { is_expected.not_to be_overriding }
    end
  end

  describe "places to search" do
    context "when missing" do
      let(:attributes) { { search_scopes: " " } }

      it "is invalid, as the project would not override anything" do
        expect(setting).not_to be_valid
        expect(setting.errors.full_messages).to eq([I18n.t("github_live_sync.errors.project_needs_scopes")])
      end
    end

    context "with entries that are not understood" do
      let(:attributes) { { search_scopes: "acme not/a/repo" } }

      it "is invalid and names them" do
        expect(setting).not_to be_valid
        expect(setting.errors.full_messages.to_sentence).to include("not/a/repo")
      end
    end

    context "with too many" do
      let(:attributes) { { search_scopes: (1..21).map { |i| "org#{i}" }.join(" ") } }

      it { is_expected.not_to be_valid }
    end

    it "saves them the way they are read" do
      setting.search_scopes = "repo:acme/api, org:acme\nacme"
      setting.save!

      expect(setting.reload.search_scopes).to eq("acme/api acme")
    end
  end

  describe "time between checks" do
    it "may be left empty" do
      expect(build(:github_project_setting, project:, search_ttl: nil)).to be_valid
    end

    it "is between 10 and 3600 seconds" do
      expect(build(:github_project_setting, project:, search_ttl: 10)).to be_valid
      expect(build(:github_project_setting, project:, search_ttl: 3600)).to be_valid
      expect(build(:github_project_setting, project:, search_ttl: 9)).not_to be_valid
      expect(build(:github_project_setting, project:, search_ttl: 3601)).not_to be_valid
    end
  end
end

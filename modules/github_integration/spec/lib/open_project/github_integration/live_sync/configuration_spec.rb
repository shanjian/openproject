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

RSpec.describe OpenProject::GithubIntegration::LiveSync::Configuration do
  subject(:config) { described_class.new(settings) }

  let(:settings) do
    { "github_access_token" => "ghp_secret", "github_live_search_scopes" => "acme" }
  end

  describe ".current" do
    it "reads the plugin settings" do
      allow(Setting).to receive(:plugin_openproject_github_integration).and_return(settings)

      expect(described_class.current).to be_enabled
    end

    it "is disabled when nothing is configured" do
      expect(described_class.current).not_to be_enabled
    end
  end

  describe "#enabled?" do
    it { is_expected.to be_enabled }

    context "without a token" do
      let(:settings) { { "github_live_search_scopes" => "acme" } }

      it { is_expected.not_to be_enabled }
    end

    context "without scopes" do
      let(:settings) { { "github_access_token" => "ghp_secret" } }

      it { is_expected.not_to be_enabled }
    end

    context "with only unusable scopes" do
      let(:settings) { { "github_access_token" => "ghp_secret", "github_live_search_scopes" => "not/a/scope" } }

      it { is_expected.not_to be_enabled }
    end

    context "with settings given with symbol keys" do
      let(:settings) { { github_access_token: "ghp_secret", github_live_search_scopes: "acme" } }

      it { is_expected.to be_enabled }
    end
  end

  describe "#scopes" do
    subject(:scopes) { config.scopes }

    let(:settings) { { "github_live_search_scopes" => raw } }

    context "with repositories and owners separated by spaces, commas and new lines" do
      let(:raw) { "acme, other/repo\nuser:alice  org:umbrella repo:corp/tool" }

      it "distinguishes them" do
        expect(scopes.map { |scope| [scope.kind, scope.name] })
          .to eq([[:owner, "acme"],
                  [:repository, "other/repo"],
                  [:owner, "alice"],
                  [:owner, "umbrella"],
                  [:repository, "corp/tool"]])
      end

      it "turns them into search qualifiers" do
        expect(scopes.map(&:qualifier))
          .to eq(%w[user:acme repo:other/repo user:alice user:umbrella repo:corp/tool])
      end
    end

    context "with an array" do
      let(:raw) { ["acme", "other/repo"] }

      it { expect(scopes.map(&:qualifier)).to eq(%w[user:acme repo:other/repo]) }
    end

    context "with entries that could smuggle in other search qualifiers" do
      let(:raw) { %(acme "evil" is:private repo:noslash a/b/c in:body -user:x) }

      it "keeps only the valid ones" do
        expect(scopes.map(&:qualifier)).to eq(%w[user:acme])
      end
    end

    it "writes them the way they are entered" do
      config = described_class.new({ "github_live_search_scopes" => "acme other/repo" })

      expect(config.scopes.join(" ")).to eq("acme other/repo")
    end

    context "with duplicates" do
      let(:raw) { "acme org:acme user:acme" }

      it { expect(scopes.size).to eq(1) }
    end

    context "with more scopes than allowed" do
      let(:raw) { (1..50).map { |i| "owner#{i}" }.join(" ") }

      it { expect(scopes.size).to eq(described_class::MAX_SCOPES) }
    end

    context "with nothing" do
      let(:raw) { nil }

      it { is_expected.to eq([]) }
    end
  end

  describe "#ignored_scope_entries and #too_many_scopes?" do
    let(:settings) { { "github_live_search_scopes" => raw } }

    context "with entries that are not understood" do
      let(:raw) { "acme is:private other/repo a/b/c" }

      it "names them" do
        expect(config.ignored_scope_entries).to eq(%w[is:private a/b/c])
        expect(config.too_many_scopes?).to be(false)
      end
    end

    context "with only valid entries" do
      let(:raw) { "acme other/repo" }

      it "has none" do
        expect(config.ignored_scope_entries).to eq([])
      end
    end

    context "with more valid entries than are used" do
      let(:raw) { (1..21).map { |i| "owner#{i}" }.join(" ") }

      it "tells" do
        expect(config.too_many_scopes?).to be(true)
        expect(config.scopes.size).to eq(20)
      end
    end
  end

  describe "#ttl" do
    subject { config.ttl }

    it { is_expected.to eq(60) }

    context "when configured" do
      let(:settings) { { "github_live_search_ttl" => "300" } }

      it { is_expected.to eq(300) }
    end

    context "when configured as too small" do
      let(:settings) { { "github_live_search_ttl" => 1 } }

      it { is_expected.to eq(10) }
    end

    context "when configured as too large" do
      let(:settings) { { "github_live_search_ttl" => 1_000_000 } }

      it { is_expected.to eq(3600) }
    end

    context "when configured as garbage" do
      let(:settings) { { "github_live_search_ttl" => "soon" } }

      it { is_expected.to eq(60) }
    end
  end

  describe "#user" do
    subject { config.user }

    it { is_expected.to eq(User.system) }

    context "with a configured user" do
      let(:user) { create(:user) }
      let(:settings) { { "github_user_id" => user.id } }

      it { is_expected.to eq(user) }
    end

    context "with a configured user that does not exist" do
      let(:settings) { { "github_user_id" => 0 } }

      it { is_expected.to eq(User.system) }
    end
  end

  describe "#token_fingerprint" do
    it "tells tokens apart without being the token" do
      other = described_class.new({ "github_access_token" => "ghp_other" })

      expect(config.token_fingerprint).to eq(described_class.new(settings).token_fingerprint)
      expect(config.token_fingerprint).not_to eq(other.token_fingerprint)
      expect(config.token_fingerprint).not_to include("ghp_secret")
    end

    it "is something even without a token" do
      expect(described_class.new({}).token_fingerprint).to be_present
    end
  end

  describe "#may_link?" do
    let(:project) { create(:project) }
    let(:work_package) { create(:work_package, project:) }

    it "allows every work package for the instance wide settings" do
      expect(config).to be_may_link(work_package)
      expect(config).to be_may_link(create(:work_package))
    end

    context "with the settings of a project" do
      subject(:config) { described_class.new(settings, project:) }

      it "allows the work packages of the project only" do
        expect(config).to be_may_link(work_package)
        expect(config).not_to be_may_link(create(:work_package))
      end
    end
  end

  describe ".for" do
    subject(:config) { described_class.for(project) }

    let(:project) { create(:project) }
    let(:instance) do
      { "github_access_token" => "ghp_instance", "github_live_search_scopes" => "instance-org",
        "github_live_search_ttl" => 120, "github_user_id" => create(:user).id }
    end
    let(:override) { {} }

    before do
      allow(Setting).to receive(:plugin_openproject_github_integration).and_return(instance)
      create(:github_project_setting, project:, **override) if override
    end

    context "without settings of its own" do
      let(:override) { nil }

      it "has those of the instance" do
        expect(config.token).to eq("ghp_instance")
        expect(config.scopes.map(&:to_s)).to eq(["instance-org"])
        expect(config).not_to be_project_override
        expect(config.user).to eq(User.find(instance["github_user_id"]))
      end
    end

    context "without a project" do
      let(:project) { nil }
      let(:override) { nil }

      it "has those of the instance" do
        expect(config.scopes.map(&:to_s)).to eq(["instance-org"])
      end
    end

    context "with places to search of its own" do
      let(:override) { { search_scopes: "acme other/repo" } }

      it "searches there instead of where the instance does" do
        expect(config.scopes.map(&:to_s)).to eq(%w[acme other/repo])
      end

      it "takes the token and time between checks of the instance" do
        expect(config.token).to eq("ghp_instance")
        expect(config.ttl).to eq(120)
        expect(config).to be_enabled
      end

      it "is the settings of the project" do
        expect(config).to be_project_override
        expect(config.project).to eq(project)
      end

      it "links as the system user, whatever user is set for the instance" do
        expect(config.user).to eq(User.system)
      end

      it "does not change the settings of the instance" do
        config

        expect(described_class.current.scopes.map(&:to_s)).to eq(["instance-org"])
      end
    end

    context "with a token and time between checks of its own" do
      let(:override) { { search_scopes: "acme", access_token: "ghp_project", search_ttl: 30 } }

      it "uses them" do
        expect(config.token).to eq("ghp_project")
        expect(config.ttl).to eq(30)
      end
    end

    context "with a token of its own, but the instance has none" do
      let(:instance) { {} }
      let(:override) { { search_scopes: "acme", access_token: "ghp_project" } }

      it "is enabled" do
        expect(config).to be_enabled
      end
    end

    context "with places to search of its own, but no token anywhere" do
      let(:instance) { {} }
      let(:override) { { search_scopes: "acme" } }

      it "is not enabled" do
        expect(config).not_to be_enabled
      end
    end

    context "with settings that were emptied" do
      let(:override) { nil }

      before { GithubProjectSetting.new(project:, access_token: "ghp_project").save!(validate: false) }

      it "has those of the instance" do
        expect(config.token).to eq("ghp_instance")
        expect(config).not_to be_project_override
      end
    end
  end
end

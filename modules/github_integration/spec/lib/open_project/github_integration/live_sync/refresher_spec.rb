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

RSpec.describe OpenProject::GithubIntegration::LiveSync::Refresher do
  let(:work_package) { create(:work_package) }
  let(:other_work_package) { create(:work_package) }
  let(:settings) { { "github_access_token" => "ghp_secret", "github_live_search_scopes" => "acme" } }
  let(:cache) { ActiveSupport::Cache::MemoryStore.new }
  let(:runs) { [] }

  before do
    allow(Rails).to receive(:cache).and_return(cache)
    allow(Setting).to receive(:plugin_openproject_github_integration).and_return(settings)
    allow(OpenProject.logger).to receive(:warn)
    allow(OpenProject.logger).to receive(:error)
  end

  def refresh(record = work_package, kind = :pull_requests)
    described_class.call(record, kind) do |_config, _client|
      runs << [record.id, kind]
      yield if block_given?
    end
  end

  it "runs the sync with the configuration and a client" do
    expect { |sync| described_class.call(work_package, :branches, &sync) }
      .to yield_with_args(OpenProject::GithubIntegration::LiveSync::Configuration,
                          OpenProject::GithubIntegration::LiveSync::Client)
  end

  context "without a token" do
    let(:settings) { { "github_live_search_scopes" => "acme" } }

    it "does not run" do
      refresh

      expect(runs).to be_empty
    end
  end

  context "without scopes" do
    let(:settings) { { "github_access_token" => "ghp_secret" } }

    it "does not run" do
      refresh

      expect(runs).to be_empty
    end
  end

  describe "throttling" do
    it "runs once within the ttl" do
      refresh
      travel(59.seconds) { refresh }

      expect(runs.size).to eq(1)
    end

    it "runs again after the ttl" do
      refresh
      travel(61.seconds) { refresh }

      expect(runs.size).to eq(2)
    end

    context "with a configured ttl" do
      let(:settings) { super().merge("github_live_search_ttl" => 300) }

      it "waits that long" do
        refresh
        travel(250.seconds) { refresh }
        travel(301.seconds) { refresh }

        expect(runs.size).to eq(2)
      end
    end

    it "runs independently for every work package and kind" do
      refresh(work_package, :pull_requests)
      refresh(work_package, :branches)
      refresh(other_work_package, :pull_requests)
      refresh(other_work_package, :branches)

      expect(runs).to contain_exactly([work_package.id, :pull_requests],
                                      [work_package.id, :branches],
                                      [other_work_package.id, :pull_requests],
                                      [other_work_package.id, :branches])
    end
  end

  describe "concurrency" do
    it "syncs while holding a lock for the work package and the kind" do
      allow(OpenProject::Mutex).to receive(:with_advisory_lock).and_call_original

      refresh(work_package, :branches)

      expect(OpenProject::Mutex)
        .to have_received(:with_advisory_lock)
              .with(WorkPackage, "github_live_sync_branches_#{work_package.id}", timeout_seconds: 10)
    end

    it "does not sync when another request did so while it was waiting for the lock" do
      allow(OpenProject::Mutex).to receive(:with_advisory_lock) do |*, &block|
        cache.write("github_live_sync/pull_requests/#{work_package.id}", true)
        block.call
      end

      refresh

      expect(runs).to be_empty
    end

    it "does not sync when the lock cannot be obtained in time" do
      allow(OpenProject::Mutex).to receive(:with_advisory_lock).and_return(false)

      expect { refresh }.not_to raise_error
      expect(runs).to be_empty
    end
  end

  describe "failures" do
    it "does not let an error escape, but logs it" do
      error = StandardError.new("boom")

      expect { refresh { raise error } }.not_to raise_error
      expect(OpenProject.logger).to have_received(:error).with(error)
    end

    it "tries again soon after an error" do
      refresh { raise "boom" }
      travel(19.seconds) { refresh }
      travel(21.seconds) { refresh }

      expect(runs.size).to eq(2)
    end

    it "does not let errors of the infrastructure escape either" do
      allow(cache).to receive(:exist?).and_raise(StandardError, "cache down")

      expect { refresh }.not_to raise_error
      expect(OpenProject.logger).to have_received(:error).with(an_instance_of(StandardError))
      expect(runs).to be_empty
    end

    context "when GitHub rate limits us" do
      before do
        refresh { raise OpenProject::GithubIntegration::LiveSync::Client::RateLimited, 120 }
        runs.clear
      end

      it "logs it" do
        expect(OpenProject.logger).to have_received(:warn).with(/paused: GitHub rate limit reached/)
      end

      it "pauses syncing of all work packages until the limit is over" do
        travel(100.seconds) { refresh(other_work_package) }
        expect(runs).to be_empty

        travel(121.seconds) { refresh(other_work_package) }
        expect(runs).to eq([[other_work_package.id, :pull_requests]])
      end
    end

    context "when GitHub rejects the token" do
      before do
        refresh { raise OpenProject::GithubIntegration::LiveSync::Client::Unauthorized }
        runs.clear
      end

      it "logs an error" do
        expect(OpenProject.logger).to have_received(:error).with(/paused: GitHub rejected the configured access token/)
      end

      it "pauses syncing for a while, so that the token is not tried over and over" do
        travel(9.minutes) { refresh(other_work_package) }
        expect(runs).to be_empty

        travel(11.minutes) { refresh(other_work_package) }
        expect(runs.size).to eq(1)
      end
    end
  end

  describe "settings of a project" do
    let(:project) { create(:project) }
    let(:project_work_package) { create(:work_package, project:) }
    let(:configurations) { [] }

    before do
      create(:github_project_setting, project:, search_scopes: "project-org", access_token: "ghp_project")
    end

    def refresh_with_configuration(record)
      described_class.call(record, :pull_requests) { |config, _client| configurations << config }
    end

    it "are used for the work packages of the project" do
      refresh_with_configuration(project_work_package)

      expect(configurations.map { |config| [config.scopes.map(&:to_s), config.token, config.project] })
        .to eq([[%w[project-org], "ghp_project", project]])
    end

    it "do not apply to other projects" do
      refresh_with_configuration(work_package)

      expect(configurations.map { |config| [config.scopes.map(&:to_s), config.token, config.project] })
        .to eq([[%w[acme], "ghp_secret", nil]])
    end

    it "run for a project even if the instance has no live sync set up" do
      allow(Setting).to receive(:plugin_openproject_github_integration).and_return({})
      refresh_with_configuration(project_work_package)
      refresh_with_configuration(work_package)

      expect(configurations.map(&:project)).to eq([project])
    end

    context "when the token of the project is rate limited" do
      before do
        described_class.call(project_work_package, :pull_requests) do
          raise OpenProject::GithubIntegration::LiveSync::Client::RateLimited, 120
        end
      end

      it "pauses that project only" do
        refresh_with_configuration(project_work_package)
        refresh(work_package)

        expect(configurations).to be_empty
        expect(runs).to eq([[work_package.id, :pull_requests]])
      end
    end

    context "when the token of the instance is rate limited" do
      before do
        refresh { raise OpenProject::GithubIntegration::LiveSync::Client::RateLimited, 120 }
        runs.clear
      end

      it "pauses the projects using it, but not those with a token of their own" do
        refresh(create(:work_package))
        refresh_with_configuration(project_work_package)

        expect(runs).to be_empty
        expect(configurations.size).to eq(1)
      end
    end

    context "when the project has no token of its own" do
      before do
        GithubProjectSetting.find_by!(project:).update!(access_token: nil)
        project.reload
        refresh { raise OpenProject::GithubIntegration::LiveSync::Client::Unauthorized }
      end

      it "is paused together with the instance, as they share the token" do
        refresh_with_configuration(project_work_package)

        expect(configurations).to be_empty
      end
    end
  end
end

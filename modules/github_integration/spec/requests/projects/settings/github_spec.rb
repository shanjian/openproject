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

RSpec.describe "Project settings for GitHub live sync", :skip_csrf, :webmock, type: :rails_request do
  shared_let(:project) { create(:project, enabled_module_names: %w[work_package_tracking github]) }

  let(:permissions) { %i[edit_project] }
  let(:user) { create(:user, member_with_permissions: { project => permissions }) }
  let(:instance) { {} }

  before do
    Setting.plugin_openproject_github_integration = Hash(Setting.plugin_openproject_github_integration).merge(instance)
    login_as(user)
  end

  def setting = GithubProjectSetting.find_by(project_id: project.id)

  def submit(to: project, **values)
    patch project_settings_github_path(to), params: { github_live_sync: values }
  end

  context "without the permission to edit the project" do
    let(:permissions) { %i[view_project] }

    it "denies access to the page" do
      get project_settings_github_path(project)

      expect(response).to have_http_status(:forbidden)
    end

    it "does not save anything" do
      expect { submit(access_token: "ghp_x", scopes: "acme") }.not_to change(GithubProjectSetting, :count)
      expect(response).to have_http_status(:forbidden)
    end

    it "does not remove anything" do
      create(:github_project_setting, project:)

      expect { delete project_settings_github_path(project) }.not_to change(GithubProjectSetting, :count)
      expect(response).to have_http_status(:forbidden)
    end
  end

  context "when the GitHub module is not enabled for the project" do
    shared_let(:plain_project) { create(:project, enabled_module_names: %w[work_package_tracking]) }

    let(:user) { create(:user, member_with_permissions: { plain_project => permissions }) }

    it "has no page" do
      get project_settings_github_path(plain_project)

      expect(response).to have_http_status(:not_found)
    end

    it "does not save anything" do
      expect { submit(to: plain_project, scopes: "acme") }.not_to change(GithubProjectSetting, :count)
      expect(response).to have_http_status(:not_found)
    end
  end

  context "when an admin" do
    let(:user) { create(:admin) }

    it "can use it" do
      get project_settings_github_path(project)

      expect(response).to have_http_status(:ok)
    end
  end

  describe "GET /projects/:id/settings/github" do
    before { get project_settings_github_path(project) }

    it "shows the form" do
      expect(response).to have_http_status(:ok)
      expect(page.find_field("GitHub access token", type: "password").value).to be_blank
      expect(page).to have_field("Places to search")
      expect(page).to have_field("Seconds between checks")
      expect(page).to have_no_field("Link as user")
      expect(page).to have_no_field("Remove this project's token")
      expect(page).to have_no_button("Use the settings of the instance")
    end

    it "is part of the project settings menu, where it is highlighted" do
      expect(page).to have_css("a.settings-github-menu-item.selected", text: "GitHub")
    end

    it "says that live sync is off when there is nothing to use" do
      expect(page).to have_text("Live sync is off for this project")
    end

    context "when the instance has live sync set up" do
      let(:instance) { { "github_access_token" => "ghp_instance", "github_live_search_scopes" => "instance-org" } }

      it "says that the settings of the instance are used" do
        expect(page).to have_text("This project uses the settings of the instance.")
        expect(page.find_field("GitHub access token")["placeholder"]).to include("token of the instance is used")
      end

      it "does not show the settings of the instance" do
        expect(response.body).not_to include("ghp_instance")
        expect(page).to have_field("Places to search", with: "")
      end
    end

    context "with settings of its own" do
      let!(:own) do
        create(:github_project_setting, project:, search_scopes: "acme other/repo", access_token: "ghp_project", search_ttl: 90)
      end

      before { get project_settings_github_path(project) }

      it "shows them, but never the token" do
        expect(response.body).not_to include("ghp_project")
        expect(page).to have_text("This project uses its own settings.")
        expect(page).to have_field("Places to search", with: "acme\nother/repo")
        expect(page).to have_field("Seconds between checks", with: "90")
        expect(page.find_field("GitHub access token")["placeholder"]).to include("token of its own")
        expect(page).to have_field("Remove this project's token", type: "checkbox")
      end

      it "offers to go back to the settings of the instance" do
        expect(page).to have_button("Use the settings of the instance")
      end
    end
  end

  describe "PATCH /projects/:id/settings/github" do
    let(:instance) { { "github_access_token" => "ghp_instance", "github_live_search_scopes" => "instance-org" } }

    context "with valid values" do
      before { submit(access_token: " ghp_project ", scopes: "repo:acme/api, acme\nacme", ttl: "45") }

      it "saves them for the project" do
        expect(setting).to have_attributes(access_token: "ghp_project", search_scopes: "acme/api acme", search_ttl: 45)
      end

      it "goes back to the page, saying so" do
        expect(response).to redirect_to(project_settings_github_path(project))
        follow_redirect!

        expect(page).to have_text("Successful update")
        expect(page).to have_text("This project uses its own settings.")
        expect(response.body).not_to include("ghp_project")
      end

      it "leaves the settings of the instance and other projects alone" do
        other = create(:project, enabled_module_names: %w[github])

        expect(Setting.plugin_openproject_github_integration).to include(instance)
        expect(GithubProjectSetting.where.not(project_id: project.id)).to be_empty
        expect(other.reload.github_project_setting).to be_nil
      end
    end

    context "without a token or time between checks" do
      before { submit(scopes: "acme") }

      it "saves the places only, using the instance's token and time between checks" do
        expect(setting).to have_attributes(access_token: nil, search_scopes: "acme", search_ttl: nil)
        expect(OpenProject::GithubIntegration::LiveSync::Configuration.for(project.reload).token).to eq("ghp_instance")
      end
    end

    context "with settings saved already" do
      let!(:own) { create(:github_project_setting, project:, search_scopes: "old", access_token: "ghp_old", search_ttl: 30) }

      it "keeps the saved token when the field is left empty" do
        submit(access_token: "", scopes: "acme")

        expect(setting).to have_attributes(access_token: "ghp_old", search_scopes: "acme")
      end

      it "replaces the token" do
        submit(access_token: "ghp_new", scopes: "acme")

        expect(setting.access_token).to eq("ghp_new")
      end

      it "removes the token on request" do
        submit(remove_token: "1", scopes: "acme")

        expect(setting.access_token).to be_nil
      end

      it "prefers a new token to removing the old one" do
        submit(access_token: "ghp_new", remove_token: "1", scopes: "acme")

        expect(setting.access_token).to eq("ghp_new")
      end

      it "empties the time between checks" do
        submit(scopes: "acme", ttl: "")

        expect(setting.search_ttl).to be_nil
      end

      it "does not create another setting" do
        expect { submit(scopes: "acme") }.not_to change(GithubProjectSetting, :count)
      end
    end

    context "without places to search" do
      let!(:own) { create(:github_project_setting, project:, search_scopes: "old") }

      before { submit(access_token: "ghp_new", scopes: " ", ttl: "70") }

      it "saves nothing, as the project would not override anything" do
        expect(response).to have_http_status(:unprocessable_entity)
        expect(setting).to have_attributes(search_scopes: "old", access_token: nil, search_ttl: nil)
        expect(page).to have_text("Enter at least one place to search")
      end

      it "keeps what was entered, but not the token" do
        expect(page).to have_field("Seconds between checks", with: "70")
        expect(response.body).not_to include("ghp_new")
      end
    end

    context "with places to search that are not understood" do
      before { submit(access_token: "ghp_new", scopes: "acme a/b/c") }

      it "saves nothing and says which" do
        expect(response).to have_http_status(:unprocessable_entity)
        expect(setting).to be_nil
        expect(page).to have_text("a/b/c")
        expect(page).to have_field("Places to search", with: "acme a/b/c")
      end
    end

    context "with too many places to search" do
      before { submit(scopes: (1..21).map { |i| "org#{i}" }.join(" ")) }

      it "saves nothing" do
        expect(response).to have_http_status(:unprocessable_entity)
        expect(setting).to be_nil
      end
    end

    ["5", "3601", "abc", "12.5"].each do |ttl|
      it "rejects #{ttl.inspect} as seconds between checks" do
        submit(scopes: "acme", ttl:)

        expect(response).to have_http_status(:unprocessable_entity)
        expect(setting).to be_nil
        expect(page).to have_text("between 10 and 3600")
      end
    end

    it "does not take over parameters that are not part of the form" do
      submit(scopes: "acme", project_id: create(:project).id, id: 1)

      expect(setting).to have_attributes(project_id: project.id, search_scopes: "acme")
    end
  end

  describe "DELETE /projects/:id/settings/github" do
    let!(:own) { create(:github_project_setting, project:) }
    let!(:other) { create(:github_project_setting) }

    it "removes the settings of the project, so that those of the instance apply again" do
      delete project_settings_github_path(project)

      expect(response).to redirect_to(project_settings_github_path(project))
      expect(setting).to be_nil
      expect(GithubProjectSetting.exists?(other.id)).to be(true)
      follow_redirect!
      expect(page).to have_text("This project now uses the settings of the instance.")
    end

    it "is fine when there is nothing to remove" do
      own.destroy!

      delete project_settings_github_path(project)

      expect(response).to redirect_to(project_settings_github_path(project))
    end
  end

  describe "POST /projects/:id/settings/github/check" do
    let(:api) { "https://api.github.com" }

    def json(body, status: 200)
      { status:, body: body.to_json, headers: { "Content-Type" => "application/json" } }
    end

    context "without anything to use" do
      it "does not ask GitHub" do
        post project_settings_github_check_path(project)

        expect(response).to have_http_status(:ok)
        expect(page).to have_text("Live sync is off for this project")
        expect(WebMock).not_to have_requested(:any, /github/)
      end
    end

    context "with settings of its own" do
      before do
        create(:github_project_setting, project:, search_scopes: "acme other/missing", access_token: "ghp_project")
        stub_request(:get, "#{api}/rate_limit")
          .to_return(**json({ "resources" => { "search" => { "limit" => 30, "remaining" => 28 },
                                               "core" => { "limit" => 5000, "remaining" => 4990 } } }))
        stub_request(:get, "#{api}/user").to_return(**json({ "login" => "octocat" }))
        stub_request(:get, "#{api}/users/acme").to_return(**json({ "login" => "acme" }))
        stub_request(:get, "#{api}/repos/other/missing").to_return(**json({ "message" => "Not Found" }, status: 404))
      end

      it "reports on the token and the places of the project" do
        post project_settings_github_check_path(project)

        expect(page).to have_text("GitHub accepted the token.")
        expect(page).to have_text("It belongs to octocat.")
        expect(page).to have_css("li", text: "acme: found")
        expect(page).to have_css("li", text: "other/missing: not found")
      end

      it "authenticates with the token of the project, which it does not show" do
        post project_settings_github_check_path(project)

        expect(WebMock).to have_requested(:get, "#{api}/rate_limit").with(headers: { "Authorization" => "Bearer ghp_project" })
        expect(response.body).not_to include("ghp_project")
      end
    end

    context "with the token of the instance" do
      let(:instance) { { "github_access_token" => "ghp_instance", "github_live_search_scopes" => "instance-org" } }

      before do
        create(:github_project_setting, project:, search_scopes: "acme")
        stub_request(:get, /api.github.com/).to_return(**json({ "message" => "Bad credentials" }, status: 401))
      end

      it "uses it, and says when it is rejected" do
        post project_settings_github_check_path(project)

        expect(WebMock).to have_requested(:get, "#{api}/rate_limit").with(headers: { "Authorization" => "Bearer ghp_instance" })
        expect(page).to have_text("GitHub rejected the token")
      end
    end
  end
end

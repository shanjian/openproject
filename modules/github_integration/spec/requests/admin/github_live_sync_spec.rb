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

RSpec.describe "Admin GitHub live sync settings", :skip_csrf, :webmock, type: :rails_request do
  let(:admin) { create(:admin) }
  let(:stored) { {} }

  before do
    Setting.plugin_openproject_github_integration = Hash(Setting.plugin_openproject_github_integration).merge(stored)
    login_as(admin)
  end

  def settings = Hash(Setting.plugin_openproject_github_integration)

  def submit(values)
    patch admin_github_live_sync_path, params: { github_live_sync: values }
  end

  context "when not an admin" do
    let(:admin) { create(:user) }

    it "denies access to the page" do
      get admin_github_live_sync_path

      expect(response).to have_http_status(:forbidden)
    end

    it "does not save anything" do
      expect { submit(access_token: "ghp_x", scopes: "acme") }.not_to change { settings }
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "GET /admin/github_live_sync" do
    before { get admin_github_live_sync_path }

    it "shows the form and that live sync is off" do
      expect(response).to have_http_status(:ok)
      expect(page.find_field("GitHub access token", type: "password").value).to be_blank
      expect(page).to have_field("Places to search")
      expect(page).to have_field("Link as user")
      expect(page).to have_field("Seconds between checks")
      expect(page).to have_text("Live sync is off")
      expect(page).to have_no_field("Remove the saved token")
    end

    it "is part of the administration menu, where it is highlighted" do
      expect(page).to have_css("a.admin-github-live-sync-menu-item.selected", text: "GitHub live sync")
    end

    it "does not mention projects when none has settings of its own" do
      expect(page).to have_no_text("of their own")
      expect(page).to have_no_text("settings of its own")
    end

    context "with projects that have settings of their own" do
      before do
        create_list(:github_project_setting, 2)
        get admin_github_live_sync_path
      end

      it "says how many" do
        expect(page).to have_text("2 projects use settings of their own.")
      end
    end

    context "with the settings saved" do
      let(:user) { create(:user, login: "github-bot") }
      let(:stored) do
        { "github_access_token" => "ghp_very_secret", "github_live_search_scopes" => "acme other/repo",
          "github_user_id" => user.id, "github_live_search_ttl" => 120 }
      end

      it "shows them, but never the token" do
        expect(response.body).not_to include("ghp_very_secret")
        expect(page.find_field("GitHub access token").value).to be_blank
        expect(page.find_field("GitHub access token")["placeholder"]).to include("A token is saved")
        expect(page).to have_field("Remove the saved token", type: "checkbox")
        expect(page).to have_field("Places to search", with: "acme\nother/repo")
        expect(page).to have_field("Link as user", with: "github-bot")
        expect(page).to have_field("Seconds between checks", with: "120")
        expect(page).to have_text("Live sync is on")
      end
    end
  end

  describe "PATCH /admin/github_live_sync" do
    let!(:user) { create(:user, login: "github-bot") }
    let(:stored) do
      { "github_access_token" => "ghp_old", "github_live_search_scopes" => "old-org", "unrelated" => "kept" }
    end

    it "saves the settings and leaves the others alone" do
      submit(access_token: " ghp_new ", scopes: "acme, other/repo\nacme", user_login: "GitHub-Bot", ttl: "120")

      expect(response).to redirect_to(admin_github_live_sync_path)
      expect(settings).to include("github_access_token" => "ghp_new",
                                  "github_live_search_scopes" => "acme other/repo",
                                  "github_user_id" => user.id,
                                  "github_live_search_ttl" => 120,
                                  "unrelated" => "kept")
    end

    it "tells that it was saved" do
      submit(scopes: "acme")
      follow_redirect!

      expect(page).to have_text(I18n.t(:notice_successful_update))
    end

    it "keeps the saved token when the field is left empty" do
      submit(access_token: "", scopes: "acme")

      expect(settings["github_access_token"]).to eq("ghp_old")
    end

    it "removes the token on request" do
      submit(remove_token: "1", scopes: "acme")

      expect(settings["github_access_token"]).to be_nil
    end

    it "prefers a new token to removing the old one" do
      submit(access_token: "ghp_new", remove_token: "1", scopes: "acme")

      expect(settings["github_access_token"]).to eq("ghp_new")
    end

    it "empties what is left empty" do
      submit(scopes: "", user_login: "", ttl: "")

      expect(settings).to include("github_live_search_scopes" => nil, "github_user_id" => nil,
                                  "github_live_search_ttl" => nil)
    end

    context "with places to search that are not understood" do
      before { submit(access_token: "ghp_new", scopes: "acme is:private evil/repo/x") }

      it "saves nothing and says which" do
        expect(response).to have_http_status(:unprocessable_entity)
        expect(page).to have_text("not understood: is:private, evil/repo/x")
        expect(settings["github_access_token"]).to eq("ghp_old")
      end

      it "keeps what was entered, but not the token" do
        expect(page).to have_field("Places to search", with: "acme is:private evil/repo/x")
        expect(response.body).not_to include("ghp_new")
      end
    end

    context "with too many places to search" do
      it "saves nothing" do
        submit(scopes: (1..21).map { |i| "owner#{i}" }.join(" "))

        expect(response).to have_http_status(:unprocessable_entity)
        expect(page).to have_text("At most 20 places")
        expect(settings["github_live_search_scopes"]).to eq("old-org")
      end
    end

    context "with a user that does not exist" do
      it "saves nothing" do
        submit(scopes: "acme", user_login: "nobody")

        expect(response).to have_http_status(:unprocessable_entity)
        expect(page).to have_text("no active user with the login nobody")
        expect(settings["github_live_search_scopes"]).to eq("old-org")
      end
    end

    context "with a locked user" do
      let!(:user) { create(:locked_user, login: "github-bot") }

      it "saves nothing" do
        submit(scopes: "acme", user_login: "github-bot")

        expect(response).to have_http_status(:unprocessable_entity)
      end
    end

    %w[5 3601 abc 12.5].each do |ttl|
      it "rejects #{ttl.inspect} as seconds between checks" do
        submit(scopes: "acme", ttl:)

        expect(response).to have_http_status(:unprocessable_entity)
        expect(page).to have_text("between 10 and 3600")
        expect(settings["github_live_search_scopes"]).to eq("old-org")
      end
    end
  end

  describe "POST /admin/github_live_sync/check" do
    let(:api) { "https://api.github.com" }
    let(:stored) { { "github_access_token" => "ghp_secret", "github_live_search_scopes" => "acme other/missing" } }

    def json(body, status: 200)
      { status:, body: body.to_json, headers: { "Content-Type" => "application/json" } }
    end

    context "without a token or places to search" do
      let(:stored) { { "github_access_token" => nil, "github_live_search_scopes" => nil } }

      it "does not ask GitHub" do
        post check_admin_github_live_sync_path

        expect(response).to have_http_status(:ok)
        expect(page).to have_text("Live sync is off")
        expect(WebMock).not_to have_requested(:any, /github/)
      end
    end

    context "when GitHub accepts the token" do
      before do
        stub_request(:get, "#{api}/rate_limit")
          .to_return(**json({ "resources" => { "search" => { "limit" => 30, "remaining" => 28 },
                                               "core" => { "limit" => 5000, "remaining" => 4990 } } }))
        stub_request(:get, "#{api}/user").to_return(**json({ "login" => "octocat" }))
        stub_request(:get, "#{api}/users/acme").to_return(**json({ "login" => "acme" }))
        stub_request(:get, "#{api}/repos/other/missing").to_return(**json({ "message" => "Not Found" }, status: 404))
      end

      it "reports who the token belongs to, the limits and which places can be seen" do
        post check_admin_github_live_sync_path

        expect(page).to have_text("GitHub accepted the token.")
        expect(page).to have_text("It belongs to octocat.")
        expect(page).to have_text("28 of 30 searches")
        expect(page).to have_text("4990 of 5000 other requests")
        expect(page).to have_css("li", text: "acme: found")
        expect(page).to have_css("li", text: "other/missing: not found")
      end

      it "authenticates with the saved token" do
        post check_admin_github_live_sync_path

        expect(WebMock).to have_requested(:get, "#{api}/rate_limit")
                             .with(headers: { "Authorization" => "Bearer ghp_secret" })
      end

      it "does not show the token" do
        post check_admin_github_live_sync_path

        expect(response.body).not_to include("ghp_secret")
      end
    end

    context "when GitHub rejects the token" do
      before { stub_request(:get, /api.github.com/).to_return(**json({ "message" => "Bad credentials" }, status: 401)) }

      it "says so" do
        post check_admin_github_live_sync_path

        expect(page).to have_text("GitHub rejected the token")
      end
    end

    context "when GitHub cannot be reached" do
      before { stub_request(:get, /api.github.com/).to_timeout }

      it "says so" do
        post check_admin_github_live_sync_path

        expect(page).to have_text("GitHub could not be asked")
      end
    end

    context "when GitHub limits the requests" do
      before do
        stub_request(:get, /api.github.com/)
          .to_return(status: 403, body: "{}", headers: { "Retry-After" => "42", "Content-Type" => "application/json" })
      end

      it "says when to retry" do
        post check_admin_github_live_sync_path

        expect(page).to have_text("Try again in 42 seconds")
      end
    end
  end
end

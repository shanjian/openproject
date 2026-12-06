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
# along with this program. If not, see <https://www.gnu.org/licenses/>.
#
# See COPYRIGHT and LICENSE files for more details.
#++

require "rails_helper"

RSpec.describe "GET work packages sidebar menu", type: :rails_request do
  shared_let(:project) { create(:project) }

  current_user { create(:user, member_with_permissions: { project => %i[view_work_packages] }) }

  let(:menu) { Capybara.string(response.body) }

  def entry(title)
    menu.find("a.op-submenu--item-action", text: title)
  end

  before { get "/work_packages/menu" }

  it "responds successfully" do
    expect(response).to have_http_status(:ok)
  end

  it "links the shared work package entries straight to their queries" do
    %w[shared_with_users shared_with_me].each do |query_key|
      href = entry(I18n.t("js.work_packages.default_queries.#{query_key}"))[:href]

      expect(href).to start_with(work_packages_path)
      expect(href).to include("name=#{query_key}")
      expect(href).to include("query_props=")
    end
  end

  it "does not render any enterprise icon" do
    expect(menu).to have_no_css(".upsell-colored")
    expect(menu).to have_no_css("[aria-label='#{I18n.t(:label_enterprise_edition)}']")
  end
end

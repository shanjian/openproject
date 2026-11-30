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

RSpec.describe Queries::Versions::Filters::KindFilter do
  include_context "filter tests"
  let(:values) { ["release"] }
  let(:model) { Version }

  it_behaves_like "basic query filter" do
    let(:class_key) { :kind }
    let(:human_name) { "Kind" }
    let(:type) { :list }
    let(:model) { Version }

    describe "#allowed_values" do
      it "returns the localized version kinds" do
        expect(instance.allowed_values)
          .to eq [["Sprint", "sprint"], ["Release", "release"]]
      end
    end
  end

  describe "POST #toggle_project_custom_field" do
    shared_let(:visible_cf) { create(:string_project_custom_field, projects: [project]) }
    shared_let(:admin_only_cf) { create(:string_project_custom_field, :admin_only, projects: [project]) }

    before do
      user.members.first.roles.first.add_permission!(:view_project_attributes)
    end

    def toggle(custom_field)
      post toggle_project_custom_field_project_settings_creation_wizard_path(project),
           params: { project_custom_field_project_mapping: { custom_field_id: custom_field.id } }
    end

    def creation_wizard_enabled?(custom_field)
      custom_field.project_custom_field_project_mappings.find_by(project:).creation_wizard
    end

    it "toggles a visible project custom field" do
      expect { toggle(visible_cf) }.to change { creation_wizard_enabled?(visible_cf) }

      expect(response).to have_http_status(:ok)
    end

    it "is 404 for an admin only project custom field" do
      expect { toggle(admin_only_cf) }.not_to change { creation_wizard_enabled?(admin_only_cf) }

      expect(response).to have_http_status(:not_found)
    end
  end
end

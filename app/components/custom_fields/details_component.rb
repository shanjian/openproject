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
#
module CustomFields
  class DetailsComponent < ApplicationComponent
    include ApplicationHelper
    include OpPrimer::ComponentHelpers
    include OpTurbo::Streamable

    alias_method :custom_field, :model

    def form_url
      if model.new_record?
        model.type == "ProjectCustomField" ? admin_settings_project_custom_fields_path : custom_fields_path
      else
        model.type == "ProjectCustomField" ? admin_settings_project_custom_field_path(model) : custom_field_path(model)
      end
    end

    def form_method
      model.new_record? ? :post : :put
    end

    def show_top_banner?
      case custom_field.field_format
      when "hierarchy", "weighted_item_list", "list"
        persisted_cf_has_no_items_or_projects?
      else
        false
      end
    end

    def top_banner_text
      case custom_field.field_format
      when "hierarchy", "weighted_item_list", "list"
        I18n.t("custom_fields.admin.notice.remember_items_and_projects")
      end
    end

    def persisted_cf_has_no_items_or_projects?
      if custom_field.list? && custom_field.custom_options.empty?
        if custom_field.respond_to?(:projects)
          custom_field.projects.empty?
        end

        true
      end

      custom_field.persisted? &&
        custom_field.hierarchical_list? &&
        custom_field.hierarchy_root.children.empty? &&
        custom_field.projects.empty?
    end
  end
end

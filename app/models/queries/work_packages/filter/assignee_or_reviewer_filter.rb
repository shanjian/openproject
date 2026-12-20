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

# Matches work packages in which the given principals are either the assignee
# or the reviewer, e.g. "everything I work on or have to review".
#
# A positive operator ("is", "is not empty") matches when either column does,
# a negated one ("is not", "is empty") only when both do: "Roy is neither the
# assignee nor the reviewer".
class Queries::WorkPackages::Filter::AssigneeOrReviewerFilter <
  Queries::WorkPackages::Filter::PrincipalBaseFilter
  COLUMNS = %w[assigned_to_id reviewer_id].freeze
  NEGATED_OPERATORS = %w[! !*].freeze

  def type
    :list_optional
  end

  def human_name
    I18n.t("query_fields.assignee_or_reviewer")
  end

  def self.key
    :assignee_or_reviewer
  end

  def where
    conjunction = NEGATED_OPERATORS.include?(operator) ? " AND " : " OR "
    principal_ids = values_replaced

    COLUMNS
      .map { |column| "(#{operator_strategy.sql_for_field(principal_ids, self.class.model.table_name, column)})" }
      .join(conjunction)
  end
end

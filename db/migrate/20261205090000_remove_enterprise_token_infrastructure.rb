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

# This fork runs every Enterprise feature unconditionally and no longer ships the Enterprise
# token machinery, so the data that only that machinery used is dropped:
#
# * the installed Enterprise tokens,
# * the stored Enterprise trial keys (rows of the generic tokens table), and
# * each user's record of which Enterprise banners they dismissed.
#
# Reversible in structure only: rolling back recreates the empty table and column, the dropped
# rows are not restored.
class RemoveEnterpriseTokenInfrastructure < ActiveRecord::Migration[8.1]
  def up
    drop_table :enterprise_tokens
    execute "DELETE FROM tokens WHERE type = 'Token::EnterpriseTrialKey'"
    remove_column :user_preferences, :dismissed_enterprise_banners
  end

  def down
    add_column :user_preferences, :dismissed_enterprise_banners, :jsonb, null: false, default: {}

    create_table :enterprise_tokens do |t|
      t.text :encoded_token
      t.timestamps precision: nil
      t.date :valid_from
      t.date :valid_until

      t.index %i[valid_from valid_until]
    end
  end
end

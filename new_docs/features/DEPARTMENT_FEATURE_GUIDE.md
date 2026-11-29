# Departments — User Guide

Departments let you describe your company as a tree of organizational units (for example `Engineering / Frontend`), put each person into one unit, and tag work packages with the unit they belong to.

A **Department** is a regular **Group** that is flagged as an *organizational unit* and can have a parent. Departments and informal groups live side by side, but only departments take part in the organization tree.

This guide covers the Department tree, the Department user attribute, and the **Department** custom field format for work packages. For how to run OKRs with these units, see [Department and Team OKR Process](../customization/Department%20and%20Team%20OKR%20Process.md) and [Company OKR Framework](../customization/Company%20OKR%20Framework.md). The board and the importer that build on these units are described in [OKR Board](OKR_BOARD_FEATURE_GUIDE.md) and [Markdown work package import](MARKDOWN_IMPORT_FEATURE_GUIDE.md).

---

## Key concepts

- **Organization** — the administration page where you build the tree. The tree's top is labelled with your **Organization name** (default `My Organization`).
- **Department** — one node of the tree. It can have any number of sub-departments, to any depth, and it can have members.
- **One department per user** — a user belongs to at most one department. They can still be members of any number of normal groups.
- **Department field** — a work package custom field whose value is one department. It is a separate thing from a user's own department, but both read the same tree.

Available to everyone: no Enterprise license is needed.

---

## One-time admin setup

### Build the organization tree

1. Go to **Administration → Users and permissions → Organization**.
2. Click the pencil next to the organization name to rename the top of the tree (optional).
3. Click **Add → Add department**, type a **Department name** and click **Add**. This creates a top-level department.
4. Click a department in the tree on the left to open it. Use **Add → Add department** there to create a sub-department, or **Add → Add user** to put a person in it.

Each department row in the list has an actions menu (the `⋮` button):

- **Edit** — rename it, and manage the **Projects** and **Global roles** tabs. Because a department is a group, you can give it project memberships and roles like any other group.
- **Add sub-department** and **Add user**.
- **Change parent** — pick a new parent in the dialog and click **Select**.
- **Delete** — removes the department (see *Limits and gotchas* for what happens to its sub-departments and field values).

### Put users in departments

There are two ways:

- **From the Organization page:** open the department, choose **Add → Add user**, pick the user and click **Add**. Use **Remove** in a user's row menu to take them out.
- **From the user's account:** **Administration → Users and permissions → Users →** (user) → **Department** select. Choose a department, or the blank option to remove the user from theirs. This field only appears for administrators and only on existing users.

If the user is already in another department, you are asked **Move user to this department?** and the dialog tells you which department they are leaving. Confirm with **Move user**. Choosing a department in the user's account moves the user directly, without this question.

### Create the Department custom field

1. Go to **Administration → Custom fields**, open the **Work packages** tab and click **New custom field → Department**.
2. Enter a **Name** (for example `Organizational unit`).
3. Optionally tick **Required**. Tick **Used as a filter** if you want to filter the work package table by this field; without it the filter is not offered.
4. Tick **For all projects**, or enable it per project afterwards. Only "For all projects" fields can be used as a filter in cross-project work package lists; a field enabled per project is filterable inside those projects.
5. Save, then add the field to the work package **types** that should carry it (for example Objective and Key Result) in the type's **Form configuration**.

Notes:

- The Department format is offered for **work package** custom fields only, not for projects, versions or time entries.
- It is always a **single** value; there is no multi-select option.
- The form also shows generic text options (Default value, Min/Max length, Regular expression, Searchable). They do not suit this format, so leave them empty.

---

## How to use it

### Set the department on a work package

Open the work package and set the Department field. The dropdown lists **every department** in tree order, each labelled with its full path, such as `Engineering / Frontend`. Any level can be chosen: the company root, a department or a team. The value is shown the same way (the full path) on the work package page. The field is optional unless you made it required.

### Filter by department

In a work package view, add a filter named after your custom field and pick one or more departments. The choices only contain departments (there is no "Me" entry).

- **Exact match only.** Filtering by `Engineering` shows work packages set to `Engineering` itself, not those set to `Engineering / Frontend`. To see both, select both.
- Operators are the ones other list-style custom fields offer: **is (OR)**, **is (AND)**, **is not**, **is empty** and **is not empty**. A work package has only one department, so **is (AND)** with two departments never matches; use **is (OR)**.

### Group and sort by department

- **Group by** the field to get one group per department. Two different departments that share a name (for example `Support` under both `IT` and `HR`) stay separate groups, but the group header shows only the department's own name, not its path.
- **Sorting** by the field orders by the department's own name, not by its full path. Work packages without a value sort first when ascending and last when descending.

### Where a user's department shows up

- The user's **profile page** (with a briefcase icon).
- The user **hover card**.
- **My account** — shown read-only; users cannot move themselves.

### Spot departments in the Groups list

In **Administration → Users and permissions → Groups**, groups that are departments carry a **Department** label next to their name, so you can tell them from informal groups. Their structure is managed on the Organization page.

---

## API

- **Groups:** `GET /api/v3/groups/{id}` returns `organizationalUnit` (true/false) and, for departments with a parent, a `parent` link.
  - `POST /api/v3/groups` with `"organizationalUnit": true` creates a department.
  - `PATCH` with a `parent` link moves it. Changing `organizationalUnit` on an existing group is rejected with 422 and ignored.
  - Adding a user who is already in another department is rejected with 422: *User X is already a member of department Y.*
- **Work packages:** the field appears as a link with the schema type `Department`. Set it with `{"href": "/api/v3/groups/{id}"}`; the link title is the full path. The update form lists all departments as allowed values. A plain group (not a department) is refused with *is not set to one of the allowed values.*
- **Filter values:** the allowed values of the filter come from `/api/v3/principals` narrowed by the `organizationalUnit` filter.

---

## Permissions

| Action | Who |
| :--- | :--- |
| Open the Organization page; add, edit, move, delete departments; add or remove members | Administrators only |
| Change a user's department (user edit form) | Administrators only |
| Create or change departments through the API | Administrators only |
| Create the Department custom field | Administrators (Administration → Custom fields) |
| Set, filter and group by the Department field | Same as any work package field: whoever can edit or see the work package |
| See the list of departments in the field dropdown and the filter | Everyone — not limited by project or group membership |

Departments are organizational information, so the department values are visible to any user who can see the field, even if they are not members of that department's projects or groups.

---

## Limits and gotchas

- **Names:** a regular group name must be unique across all groups. A department name must be unique only among its siblings, so `Support` may exist under `IT` and `HR`.
- **Tree rules:** a department cannot become its own descendant (*would create a circular group hierarchy*), and a department cannot have a normal group as parent (*must have the same organizational unit setting as the group*).
- **Department flag is permanent:** a group is a department only if it was created as one on the Organization page (or through the API). You cannot convert in either direction later.
- **Deleting a department:** its sub-departments are not deleted; they become top-level departments. Deletion runs in the background.
- **Deleted departments and the field:** work packages that pointed to a deleted department are not cleared. They show the old id followed by *not found* until someone sets a new value.
- **No rollup:** filtering and grouping never include sub-departments (see Design notes).
- **No directory sync:** departments are maintained by hand. There is no LDAP/AD import of organizational units.

---

## Design notes

- **Why a flag on Group:** departments reuse groups so they can already hold members, project memberships and roles. The word "Department" is kept in the UI to match upstream OpenProject, even though a unit can be a team or the whole company.
- **Why not the Hierarchy custom field format:** that format builds a separate tree per field and needs an Enterprise license. The Department format reads the one shared organization tree, so a user's department and a work package's department always refer to the same unit.
- **Why exact match:** version 1 deliberately does not roll sub-departments up into their parent. The filter has its own implementation, so descendant-inclusive matching can be added later without touching other custom field formats.
- **Why grouping uses the id, not the name:** names repeat across branches, and the unique index on group names was relaxed so that sibling-scoped names can be stored (placeholder users keep their global uniqueness).
- **Why anyone can pick any department:** the field is meant for reporting across the whole company, so it is not limited by the viewer's project visibility.

---

## Related guides

- **[OKR Board](OKR_BOARD_FEATURE_GUIDE.md)** — quick filters by department or team, with a scope switch for the layers above or below a unit.
- **[Markdown work package import](MARKDOWN_IMPORT_FEATURE_GUIDE.md)** — set the Department field from a pasted outline, by full path (for example `Engineering / Frontend`) or by a unique name.
- **[Company OKR Framework](../customization/Company%20OKR%20Framework.md)** and **[Department and Team OKR Process](../customization/Department%20and%20Team%20OKR%20Process.md)** — the OKR process itself: what Objectives and Key Results are, the fields they carry, and how reviews work.

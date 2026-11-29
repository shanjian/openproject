# OKR Board — User Guide

The **OKR Board** is a project page that shows a project's work packages (your Objectives and Key Results) and lets you slice them in two clicks: by **organizational unit** (company, department or team) and by **version** (usually the quarter). A three-way scope switch lets one unit pick also cover "everything above it" or "one level down".

It is a normal work package table with a quick-filter bar on top. It is **not** a Kanban board, and the usual filter panel stays available underneath.

For the OKR process itself (what Objectives and Key Results are, which fields they carry, how reviews work), see [Company OKR Framework](../customization/Company%20OKR%20Framework.md) and [Department and Team OKR Process](../customization/Department%20and%20Team%20OKR%20Process.md). For how to create departments and teams, see [the Department guide](DEPARTMENT_FEATURE_GUIDE.md). To create a quarter's Objectives and Key Results from a pasted outline, see [Markdown work package import](MARKDOWN_IMPORT_FEATURE_GUIDE.md).

---

## Who it is for

- **Executives and department heads** who need "my team", "my team plus the layers above it" or "my team plus its sub-teams" for a given quarter, without building filters by hand.
- **Administrators** who set the page up once per OKR project.

---

## Key concepts

- **Organizational unit** — a department or team from the organization tree (a group flagged as an organizational unit). Units can be nested, e.g. Company, Marketing, Audience Development.
- **Department field** — a work package custom field of format **Department**. It holds one organizational unit per work package. The board filters on this field.
- **Version** — the built-in **Version** field of a work package, used here as the OKR quarter (e.g. `2026 Q3`).

---

## One-time admin setup

The board is generic: it works in any project that meets the conditions below. Nothing is tied to a particular project name.

1. **Create the organization tree.** Add your company, departments and teams under **Administration → Users and permissions → Organization**. See [the Department guide](DEPARTMENT_FEATURE_GUIDE.md).
2. **Create exactly one Department custom field for work packages.**
   - Go to **Administration → Custom fields → Work packages**, create a field with **Format: Department**.
   - Keep **Used as a filter** checked (it is checked by default).
   - Enable it for the OKR project (or tick **For all projects**) **and** for at least one work package type that the project has active (for example Objective and Key Result).
3. **Create at least one version** in the project (**Project settings → Versions**), for example one per quarter. Versions shared into the project from elsewhere count too.
4. **Enable the module.** In the project, go to **Project settings → Modules** and switch on **OKR Board**. An **OKR Board** entry then appears in the project menu, right below **Work packages**.
5. **Grant the permission.** Members need **View OKR Board** (and **View work packages**). See *Permissions* below, especially for existing installations.

If the project does not meet steps 2 and 3, the menu entry still shows, but the page shows a set-up message instead (see *Limits and gotchas*).

### Optional: ready-made saved views (script)

Besides the board, the repository ships a script that creates **static public saved views** for an OKR project. It is a different tool: the board filters interactively, the script pre-builds one view per department.

- **File:** `scripts/create_okr_saved_views.rb`
- **What it creates** (as public views, owned by the System user): *Company Objectives*, one *Department Objectives - <name>* and one *Team Objectives - <name>* per department under the root, *Key Results*, and *At-Risk OKRs*. All are pinned to one version.
- **How an administrator runs it** (packaged installation):

  ```bash
  sudo OKR_VERSION="2026 Q3" openproject run bundle exec rails runner scripts/create_okr_saved_views.rb
  ```

  `OKR_VERSION` is required and must be the exact name of an existing version in the project. The script stops with an error if it is missing.
- **It expects this naming:** project identifier `company-okrs`; work package types `Objective` and `Key Result`; custom fields named `Organization Unit` (format Department) and `OKR Health` (plus optional `Confidence`, `Baseline`, `Target`, `Current Metric`, `Progress %`, `Last Check-in`); a top-level department named `Company`. If your names differ, adjust the script first (the project identifier is a constant at the top; the other names are looked up inside the script).
- **Safe to re-run.** It updates its own views in place and removes views it created earlier for departments that no longer exist. It never touches public views created by people.
- **Re-run it** whenever the quarter changes and whenever a department or team is added, removed or moved. The views do not follow the organization tree on their own. The board does not have this limitation, because it reads the tree live.

---

## Opening the board

1. Open the project.
2. Click **OKR Board** in the project menu.

The page shows a breadcrumb (project name, then **OKR Board**), the quick-filter bar, the standard **Filter** button and, below, the work package table. The table starts from the project's default work package view, which normally means **open work packages only**, so closed items stay hidden until you change the status filter. Clicking a work package opens it in the usual side panel.

The page has no toolbar buttons (no create, settings or export button). Use the work package table of the project for those.

---

## Using the board, step by step

1. **Pick a version.** Open the second dropdown (it starts as **All versions**) and choose the quarter. Choose **All versions** to remove the version filter again.
2. **Pick an organizational unit.** Open the first dropdown (it starts as **All units**) and choose a unit. Units are shown with one "— " prefix per level of depth, so a team under a department looks like `— Audience Development`. Choose **All units** to remove the unit filter.
3. **Choose a scope.** As soon as a unit is selected, three radio buttons appear:
   - **Just this unit** — only work packages assigned to that unit.
   - **This and everything above** — that unit plus its parent, grandparent and so on up to the top. For a top-level unit this is the same as "Just this unit".
   - **This and one level down** — that unit plus its **direct** children only (not grandchildren).
4. **Refine further** with the **Filter** button: type, status, accountable person, and so on. The quick filters and the filter panel change the same underlying filters, so they always agree.
5. **Share or bookmark.** The selection is stored in the page address. Copy the address, or reload the page, and the same unit, scope and version come back.

> Example: to see your team's own OKRs for the quarter, pick your team and **Just this unit**. To see the team together with its sub-teams, pick **This and one level down**.

---

## The quick filters in detail

| Control | Choices | What it does |
| :--- | :--- | :--- |
| **Organizational unit** dropdown | **All units**, then every organizational unit at every depth | Filters the Department field to the unit, or to the unit plus the other units of the chosen scope (a work package matches if it is assigned to any of them) |
| **Scope** radio buttons | **Just this unit**, **This and everything above**, **This and one level down** | Decides which units go into that filter. Only shown while a unit is selected |
| **Version** dropdown | **All versions**, then the project's versions | Sets the standard Version filter to the chosen version |

Details worth knowing:

- **Any unit can be selected**, not just top-level departments, so a team nested several levels deep can be chosen directly.
- **Everyone sees every unit** in the dropdown, whatever their group or project memberships.
- **The scope choice is remembered** while you switch to another unit; it is not reset to "Just this unit".
- **The Version list** shows only **Sprint-type** versions of the project (including versions shared into it), newest name first, and includes locked and closed ones. **Release-type** versions are not offered here.
- **The native filter panel is linked.** If you change or remove the Department or Version filter there, the dropdowns follow. If you set several units by hand in the panel, the dropdown shows the first one.
- **Deleted units and versions** that a bookmark still points to are dropped from the filter automatically, and the dropdown goes back to **All units** / **All versions**.

---

## Permissions

| Action | Permission |
| :--- | :--- |
| See the **OKR Board** menu entry and open the page | **View OKR Board** (project module **OKR Board** must be enabled) |
| See any rows in the table | **View work packages** (also checked by the page itself) |
| Enable the module on a project | **Select project modules**, under **Project settings → Modules** |
| Grant the permission to roles | Administrators, under **Administration → Users and permissions → Roles and permissions** |

**View OKR Board** is a view permission only. It does not give access to any work package the user could not see before.

**Defaults.** On a fresh installation the **Non member**, **Member** and **Reader** roles receive **View OKR Board** automatically. Default roles are created only when the database is first seeded, so on an **existing installation** nobody gets the permission automatically: tick **View OKR Board** on each role that should use it.

---

## Limits and gotchas

- **"OKR Board isn't set up yet."** The page shows this instead of the table when the project has no qualifying Department field, more than one, or no version. The message lists what is missing. The menu entry stays visible in the meantime.
- **A Department field only counts if it is all three of:** enabled for the project (or for all projects), enabled on at least one **active** type of the project, and **Used as a filter**. A field that is attached to the project but not to any of its types does not count.
- **Exactly one Department field.** Two qualifying fields give the same set-up message. The board never guesses which one to use. Remove the field you do not need from the project or its types.
- **The unit list is not re-sorted in the browser.** It keeps the order in which the server returns the units. Indentation shows depth, but do not rely on each unit appearing directly under its parent.
- **One unit and one version at a time.** For several versions, or an arbitrary set of units, use the **Filter** panel.
- **The set-up check counts any version**, but the Version dropdown offers only Sprint-type ones. A project that has only Release-type versions opens the board with an empty Version dropdown.
- **No access without the module.** If the module is not enabled on the project, or the role lacks **View OKR Board**, access is denied.
- **Saved views are separate.** Views made by the script do not follow the board's selection.

---

## Design notes

- **Dedicated module, not a change to the shared filter sidebar.** The board is its own project module (**OKR Board**) so projects that do not do OKRs are unaffected.
- **Scope maths happens in the browser.** The page loads the full list of organizational units once and works out "above" and "one level down" from each unit's parent. The result is an ordinary multi-value filter on the Department field; the server needs no hierarchy logic for the board.
- **The set-up check runs on the server.** Whether the board is usable is decided before the page loads, which is why the set-up message is a plain page rather than an empty table.
- **Same data source as the filter panel.** Both dropdowns read their options from the same filter definitions the native filter panel uses, so the quick filters and the panel offer the same values.
- **Not built:** an OKR health quick filter, staleness flags, a "My OKRs" filter, defaulting the version to the current quarter, and automatic creation of saved views.

---

## Related guides

- **[Departments](DEPARTMENT_FEATURE_GUIDE.md)** — the organization tree and the Department field this board filters on.
- **[Markdown work package import](MARKDOWN_IMPORT_FEATURE_GUIDE.md)** — create a quarter's Objectives and Key Results from a pasted outline, then view them here by unit and version.
- **[Company OKR Framework](../customization/Company%20OKR%20Framework.md)** and **[Department and Team OKR Process](../customization/Department%20and%20Team%20OKR%20Process.md)** — the OKR process itself: what Objectives and Key Results are, the fields they carry, and how reviews work.

# Markdown Work Package Import — User Guide

The Markdown import lets you paste a structured Markdown outline into a project and create a whole hierarchy of work packages in one action, after checking a preview of exactly what will be created. It was built for quarterly OKR planning, but it knows nothing about OKRs: it works with any work package types and fields your project has.

For the OKR process itself, see [Company OKR Framework](../customization/Company%20OKR%20Framework.md) and [Department and Team OKR Process](../customization/Department%20and%20Team%20OKR%20Process.md). This guide covers only the importer. To view the imported OKRs by unit and quarter, see the [OKR Board](OKR_BOARD_FEATURE_GUIDE.md); the organizational units that the `Organizational Unit` attribute refers to are described in the [Departments](DEPARTMENT_FEATURE_GUIDE.md) guide.

---

## Key concepts

- **Outline** — a Markdown document in which heading depth is the work package hierarchy.
- **Preview** — a read-only rendering of the outline as it would be created. Nothing is written until you confirm.
- **Import run** — the record of one confirmed import: its status, the work packages it created, and any items it skipped.
- The import is **create-only**. It never changes an existing work package.

---

## Turning it on (one-time, per project)

The importer is switched off everywhere by default, including in new projects. Two things must be in place.

**1. Enable the project module.** A project administrator opens **Project settings → Modules** and ticks **Work package import**. It requires the **Work packages** module; OpenProject refuses to enable it otherwise. When the module is off, the menu entry is hidden and the page is forbidden, even for administrators.

**2. Give a role the permission.** An administrator opens **Administration → Roles and permissions**, edits the role, and in the **Work package import** section ticks **Import work packages** ("Allows users to create work packages in bulk by importing a Markdown outline."). The role cannot be saved unless it also includes the permissions the importer relies on:

| Also required | Why |
| :--- | :--- |
| **View work packages** | To see the result. |
| **Add work packages** | Every item is created as the importing user. |
| **Manage work package hierarchies** | Needed to set a parent on every item below the top level. |
| **Assign versions** | Needed whenever the document sets a `Version`. |

Optional: **Delete work packages** adds the **Undo this import** link to the result page. It is not implied by the import permission.

> A background worker must be running. The creation step runs as a background job, so with no worker the result page stays at `queued`.

---

## Where to find it

Open the project, then **Work packages** in the sidebar. **Import from Markdown** sits in that submenu directly after the saved views. It only appears when the module is enabled for the project and you hold the permission. The page is titled **Import work packages from Markdown**.

---

## The document format

An outline has three parts: optional front matter, headings that define items, and, under each heading, optional attributes and a description.

### Headings define items and hierarchy

Each item is a heading in the form `Type: Subject`.

- **Type** is the exact name of a work package type enabled in the project (spelling and capitalisation matter). The text before the **first** colon is the type, so a subject may itself contain colons.
- **`KR`** is accepted as shorthand for the type **Key Result**. If the project has a type literally named `KR`, that type is used instead.
- **Heading depth is the hierarchy.** An item's parent is the nearest earlier heading that is exactly one level shallower. The first heading sets the root depth, so the document may start at `#` or `##`.
- Depth may not skip a level, and no later heading may be shallower than the root.
- Several roots at the root depth are allowed.
- A heading without `Type:` is an error, because the whole text is read as a type name.
- **Subjects are plain text.** Bold, italic, underscore emphasis, inline code and backslash escapes are removed from the subject (`**retention**` becomes `retention`; `\$50` becomes `$50`). Underscores inside words, such as `user_name`, are kept.

### Attributes

Attributes are `- Name: value` lines placed **directly under the heading**.

- There must be **no blank line** between the heading and the first attribute, and none between attributes. The block ends at the first line that is not a `- Name: value` line.
- Only `-` bullets count. `*` bullets, indented bullets and bullets without a colon are not attributes; they end the block and become part of the description.
- Each name may appear only once per item.
- A `- Name: value` line that comes after prose is just description text.
- Names are matched exactly. See *Attribute names and values* below.

### Description

Everything after the attribute block, up to the next heading, is the item's **description**, kept as Markdown. An item without prose gets an **empty** description; the type's default description text is not applied.

### Front matter and inheritance

Lines before the first heading are **front matter**: document-wide defaults such as `Version`.

- Front matter may be fenced with `---` lines (the opening `---` must be on the very first line) or may simply be `Key: value` lines at the top.
- Front matter lines need a colon, a key may not repeat, and a fenced block must be closed.
- A front matter key `Project` is ignored. The import always goes into the project you start it from.

**Inheritance:** front matter and every attribute written on an item flow down to all items below it, unless a lower item writes its own value. Write `Version` and `Organizational Unit` once at the top instead of on every line. Take care with attributes that belong to one item (for example `Confidence` or `Baseline`): they also flow to everything beneath it.

An inherited attribute that does not exist for an item's type is skipped silently, so a Task can inherit an Objective's department without error. An attribute written on the item itself that matches nothing is an error. A misspelled key in front matter is therefore ignored without warning.

### Attribute names and values

Built-in names (exact spelling):

| Name | Field | Accepted value |
| :--- | :--- | :--- |
| `Accountable`, `Assignee` | Accountable, Assignee | Email address, or display name |
| `Version` | Version | Name of a version defined **in this project** |
| `Status` | Status | Status name |
| `Priority` | Priority | Priority name |
| `Start date`, `Finish date` | Dates | `YYYY-MM-DD` |

Any other name must equal the name of a custom field that is enabled for the item's type **and** for the project. Values by field format:

| Format | Accepted value |
| :--- | :--- |
| User | Email, or display name (exact match ignoring case; ambiguity is an error) |
| Organizational unit (department) | Full path `Marketing / Retention` (with spaces around `/`), or a leaf name that is unique |
| List | The option text |
| Hierarchy | Full path `Parent / Child` |
| Version | Version name in this project |
| Date | `YYYY-MM-DD` |
| Integer, decimal | A number; a trailing `%` is ignored |
| Boolean | `yes`, `no`, `true`, `false` |
| Text, string | Used as written |

Only **active** users are found. Organizational units are matched only against organizational-unit groups, never against ordinary groups of the same name.

---

## A worked example

```markdown
---
Version: FY2026 Q3
---

# Objective: Increase subscriber **retention**
- Accountable: jane.doe@example.com
- Organizational Unit: Marketing / Retention

We expect retention gains to come mainly from onboarding improvements.

## KR: Increase annual renewals from 65% to 75%
- Accountable: sam.lee@example.com
- Baseline: 65%
- Target: 75%
- Confidence: 75%

### Task: Rework the renewal reminder sequence
```

This assumes the project has the types Objective, Key Result and Task, a version named `FY2026 Q3`, the two users, and custom fields named `Organizational Unit`, `Baseline`, `Target` and `Confidence`. It creates three work packages:

| Item | Parent | Notes |
| :--- | :--- | :--- |
| Objective "Increase subscriber retention" | none | Version FY2026 Q3, Accountable Jane Doe, unit Marketing / Retention, one-line description. The `**` markers are gone from the subject. |
| Key Result "Increase annual renewals from 65% to 75%" | the Objective | `KR` resolved to Key Result. Version and unit inherited, Accountable overridden to Sam Lee, Baseline 65, Target 75, Confidence 75. |
| Task "Rework the renewal reminder sequence" | the Key Result | Inherits Version, unit, Accountable (Sam Lee) and the Key Result's metrics. Metrics the Task type does not have are skipped silently. |

All three are created in the status **Draft** (see *Statuses* below).

---

## Running an import

1. Open **Work packages → Import from Markdown**, paste the outline into the text box and click **Preview**.
2. Read the preview (below). If anything is wrong, edit the text and click **Preview** again.
3. Click **Create work packages**. You land on the **Import result** page.
4. The page shows `Status: queued`, then `running`, then `succeeded` or `failed`. It does not refresh itself, so reload it.
5. On success, the page lists links to the created work packages and any skipped duplicates.

**Create work packages** creates exactly the text that was previewed. If you change the text box after previewing, preview again first.

### Reading the preview

Each item is shown indented by its heading depth: the type in bold, then the subject, then one line per attribute with the match spelled out (for example `Accountable: Jane Doe (jane.doe@example.com)` or the full unit path). Inherited attributes are listed too. The description appears as the raw text you typed.

- A type with an automatic subject pattern shows **computed on creation** instead of the typed subject.
- Defaults you did not write, such as the Draft status, are not listed.
- Errors appear under the item with `Line N: message`; parse errors appear above the preview.
- While any error remains, **Create work packages** is disabled.
- Duplicates show a **Will be skipped** notice and do not block the import.

### Statuses

Items get the status named **Draft** when the instance has one; otherwise the instance default applies. An explicit `Status:` attribute (on the item or in front matter) wins. The status, whichever it is, must be part of the item type's workflow, or OpenProject falls back to the default status. See *Configuring the Statuses* in the Department and Team OKR Process guide.

---

## Re-importing and duplicates

Re-importing is safe: an item that already exists is skipped, not created twice.

An item is a **duplicate** when another work package in the same project, or an earlier item in the same document, has:

- the same subject, compared ignoring case (after the subject cleanup above), and
- the same organizational-unit value or values. Items with no unit match only work packages with no unit.

Work package type, version and status are **not** compared, and the match includes closed work packages. If several existing work packages match, the oldest is used.

What happens to a duplicate:

- It is **not created**, and the existing work package is **not changed**.
- Its children are created under the existing (or earlier) work package, so re-importing an extended document adds only what is new.
- It is listed as a warning on the preview and on the result page.
- Types with an automatic subject pattern are never treated as duplicates.

Because the version is not compared, an item that continues into the next quarter needs a different subject, or must be copied by hand.

---

## Undo

If you hold **Delete work packages**, a succeeded run shows **Undo this import** ("This will delete every work package this import created. Continue?"). It deletes only the work packages that run created; work packages that were skipped as duplicates are never touched. As anywhere in OpenProject, deleting a work package also deletes work packages below it, including any you added under an imported item afterwards.

---

## Limits and error messages

- **All or nothing.** The whole import is one transaction. If any item fails, nothing is created, the run is `failed`, and the page shows `Line N: message` for the first failure.
- **Notifications are not sent** for imported work packages.
- **No item limit** is built in.
- **Paste only.** There is no file upload, and the import cannot update existing work packages, run on a schedule, or span several projects.
- **Normal rules apply.** Items are checked by the usual create validation as the importing user, and OpenProject's own messages are shown against the item's heading line.

Document errors (shown with the line number):

| Message | Meaning |
| :--- | :--- |
| `malformed front matter line` | A fenced front matter line has no colon. |
| `unterminated front matter` | The opening `---` has no closing `---`. |
| `duplicate front matter key "X"` | A front matter key is repeated. |
| `unexpected content before any heading` | Text without a colon appears before the first heading (or `---` is not on line 1). |
| `attribute bullet before any heading` | A `- Name: value` line comes before any heading. |
| `heading depth skips a level` | For example `#` followed directly by `###`. |
| `heading depth is shallower than the document root` | A later heading is above the first heading's level. |
| `duplicate attribute key "X"` | An item repeats an attribute. |
| `unknown or disabled work package type "X"` | No such type in this project, or the heading lacks `Type:`. |
| `Name: no field named "Name" on type "T"` | The attribute is not a built-in name or an enabled custom field. |
| `Accountable: no user found with email "…"` / `named "…"` | No active user matches. |
| `… matches more than one user` | Display name is ambiguous; use the email. |
| `Version: no version named "X" in this project` | The version is not defined in this project. |
| `… no status named` / `no priority named` | Unknown status or priority. |
| `… is not a valid ISO date (YYYY-MM-DD)` | Date format. |
| `… is not a valid int value` / `bool value` | Number or yes/no/true/false expected. |
| `… is not an option of <field>` | List value not among the options. |
| `no organizational unit at path "…"` / `named "…"` | Unit not found. |
| `… matches more than one organizational unit; use the full path` | Leaf name is ambiguous. |

---

## Design notes

- **The importer is generic.** It looks field names up in the project's actual configuration, so renamed or new fields need no code change. The only built-in conveniences are the `KR` alias and the `Draft` default status name.
- **Gating is by project module.** The permission is registered inside its own module, and OpenProject checks a permission's module before the administrator shortcut, so the module alone hides the menu and blocks the page for everyone. The permission name was kept so existing role assignments carried over.
- **The preview is a check, not a promise.** Creation parses and resolves the text again when the job runs, so duplicates are judged at that moment. Problems that only appear once parents exist, such as a missing hierarchy permission, show up at creation as a rolled-back `failed` run.
- **Every run keeps its full source text.** There is no list of past runs; a result page is reachable by its address and by users with the import permission in that project.
- **Undo needs its own permission** on purpose; adding delete rights to the import permission would let importers delete any work package.

---

## Related guides

- **[OKR Board](OKR_BOARD_FEATURE_GUIDE.md)** — view imported Objectives and Key Results by organizational unit and version.
- **[Departments](DEPARTMENT_FEATURE_GUIDE.md)** — the organization tree and the Department field that the import fills in.
- **[Company OKR Framework](../customization/Company%20OKR%20Framework.md)** and **[Department and Team OKR Process](../customization/Department%20and%20Team%20OKR%20Process.md)** — the OKR process itself: what Objectives and Key Results are, the fields they carry, and how reviews work.

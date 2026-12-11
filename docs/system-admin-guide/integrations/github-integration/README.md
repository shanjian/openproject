---
sidebar_navigation:
  title: GitHub integration - Documentation
  priority: 900
description: Integrate the GitHub pull request workflow into OpenProject.
keywords: github integration
---
# GitHub integration

OpenProject offers an integration with GitHub pull requests (PRs) to link software development closely to planning and specification. You can create pull requests in GitHub and link them directly to OpenProject work packages.

## Overview

OpenProject work packages will directly display information from GitHub in a separate tab.

![GitHub tab in an OpenProject work package](openproject-system-guide-github-integation-github-tab-in-wp.png)

The GitHub tab shows all PRs linked to a work package with their corresponding statuses (e.g. 'Open' or 'Merged') as well as the state (e.g. 'success' or 'queued') of the GitHub actions configured to run for a PR. PRs and work packages are in an n:m relationship, so a work package can be linked to multiple PRs and a PR can be linked to multiple work packages.

Below the pull requests, the tab lists the branches that were pushed to GitHub for the work package (see [Branches](#branches)).

Additionally, in your OpenProject work package, the GitHub integration supports you in creating a branch straight from the work package and the corresponding pull request.

![Git snippets dropdown menu under GitHub tab in OpenProject work package](openproject-system-guide-github-integation-github-git-snippets.png)

Pull request activities will also appear in the Activity tab when the pull request is:

* first referenced (usually when opened)
* marked ready for review
* merged
* closed

![Github comments on Activity tab of an OpenProject work package](openproject-system-guide-github-integation-github-activity-tab.png)

## Configuration

To enable the integration, you must configure both OpenProject and GitHub.

### OpenProject

First, create a user in OpenProject to make the comments. Add this user to each project with a role that grants permission to view and comment on work packages. 

First you will need to create a user in OpenProject that has the permission to make comments. We recommend creating a dedicated role and assigning this role to the user. This role only requires two permissions, *View work packages* and *Add notes*, which you will find in the Work packages and Gantt charts section under [Roles and Permissions](../../users-permissions/roles-permissions/).

![GitHub role with necessary permissions in OpenProject administration](openproject-system-guide-github-integation-github-new-role.png)

![GitHub user added as member to project with respective role](openproject-system-guide-github-integation-github-new-user.png)

Once the user is created you need to generate an OpenProject API token for this user (you will need it on the GitHub side). For this you have to:

1. Login as the newly created user
2. Go to [Account settings](../../../user-guide/account-settings/) (click on the Avatar in the top right corner and select *Account settings*)
3. Go to [*Access Tokens*](../../../user-guide/account-settings/#access-tokens)
4. Click on **+ API token**

> [!IMPORTANT]
> Make sure you copy the generated key and securely save it, as you will not be able to retrieve it later.

You can then configure the necessary webhook in GitHub. 

Finally you will need to activate the GitHub module under [Project settings](../../../user-guide/projects/project-settings/modules/) so that all information pulling through from GitHub will be shown in the work packages.

![GitHub module is activated under Project settings -> Modules in OpenProject project](openproject-system-guide-github-integation-github-module.png)

To see the 'GitHub' tab, users need the **Show GitHub content** permission. Ensure this is granted to all roles that require access

### GitHub

In GitHub you have to set up a webhook in each repository to be integrated with OpenProject.

![Create the webhook in GitHub](openproject-system-guide-github-integation-github-webhook.png)

Only two settings need to be configured in the webhook.
The **Content Type** has to be `application/json`.
The **Payload URL** must point to your OpenProject server's GitHub webhook endpoint (`/webhooks/github`).

> [!NOTE]
> For the events that should be triggered by the webhook, please select "Send me everything".

> [!NOTE]
> If you select individual events instead, include **Pushes**. Without it, branches are not listed in the GitHub tab.

> [!IMPORTANT]
> OpenProject only supports the following GitHub events:
>
> - check_run
> - issue_comment
> - ping
> - pull_request
> - push
>
> If the GitHub webhook sends an event that OpenProject does not support, a 404 error is returned by OpenProject.

You will need the API key you copied earlier in OpenProject. Append it to the *Payload URL* as a simple GET parameter named `key`. In the end the URL should look something like this:

`https://myopenproject.com/webhooks/github?key=42`

_Earlier version may have used the `api_key` parameter. In OpenProject 10.4, it is `key`._

Now the integration is set up on both sides and you can use it.

## Alternative: OpenProject asks GitHub (no webhooks)

Webhooks only work when GitHub can reach OpenProject. If your OpenProject runs behind a VPN or a firewall, you can let OpenProject ask GitHub instead. For this, OpenProject only needs to be able to make outgoing HTTPS requests to `api.github.com`; nothing has to be opened for GitHub, and no webhook has to be created.

Whenever someone opens a work package, OpenProject searches the repositories you configured for pull requests that mention the work package (see [Branches](#branches) for how branches are matched) and stores what it finds, just like it does for webhooks. Because the GitHub tab and the counter on its tab header both request this data, the tab is up to date as soon as the work package is opened. Both ways can be used side by side.

### Setup

1. Create an access token on GitHub, preferably for a dedicated GitHub user. It only needs read access: for a fine-grained token, **Pull requests**, **Checks** and **Contents** (read-only) on the repositories to look at. For a classic token, the `repo` scope is needed for private repositories, and no scope at all for public ones.
2. In OpenProject, go to *Administration* > *GitHub live sync* and fill in the form. These settings apply to all projects, unless a project has settings of its own (see [below](#settings-per-project)):

    | Field                       | Meaning                                                                                                                                                                                                                                                                  |
    | --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
    | **GitHub access token**     | The token from step 1. It is never shown again after saving: leave the field empty to keep the saved token, enter a new one to replace it, or tick **Remove the saved token**. The token is also used for the deploy status check, if enabled.                           |
    | **Places to search**        | One per line, or separated by spaces or commas. An entry is either a repository (`owner/repository`) or an owner (`my-organization`, covering all repositories of that user or organization). At most 20 entries. Entries that are not understood are rejected on saving. |
    | **Link as user**            | The login of the OpenProject user pull requests and branches are linked as, i.e. the user created under [OpenProject](#openproject). Only work packages this user may see and comment on are linked. Left empty, the system user is used, which may link to *every* work package, so **set this**. |
    | **Seconds between checks**  | How long to wait before asking GitHub again about the same work package. Between 10 and 3600, empty for the default of 60.                                                                                                                                                |

3. Click **Save**, then **Check connection**. OpenProject asks GitHub whether it accepts the saved token, whose token it is, how many requests are left, and whether each place to search can be seen. A place that is *not found* is either misspelled or not accessible to the token.
4. Open a work package that is mentioned in a pull request, or that has a branch named as described under [Branches](#branches). The GitHub tab shows them after a moment.

Live sync is switched off until both a token and at least one place to search are saved. The values are stored in the plugin settings (`Setting.plugin_openproject_github_integration`, with the keys `github_access_token`, `github_live_search_scopes`, `github_user_id` and `github_live_search_ttl`), so they can also be set from the Rails console.

### Settings per project

The settings above apply to all projects. A project can use settings of its own instead, for example to look at other repositories, or to use a token that can only see the repositories of that project. A project administrator (anybody who may edit the project) does this under *Project settings* > *GitHub*, which is available when the GitHub module is enabled for the project.

| Field                       | Meaning                                                                                                                                                                              |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **GitHub access token**     | Optional. Without one, the token of the instance is used. Handled like the instance's token: it is never shown again, and an empty field keeps it. Tick **Remove this project's token** to use the instance's again. |
| **Places to search**        | Required. They *replace* the places of the instance for this project. The same rules apply.                                                                                          |
| **Seconds between checks**  | Optional. Without one, the setting of the instance is used.                                                                                                                          |

A few things to know about them:

* A project that saved places to search uses its settings **instead of** the instance's, not in addition to them. To go back to the settings of the instance, use **Use the settings of the instance**, which removes the settings of the project.
* Only work packages of the project itself are linked, even if a pull request or branch mentions work packages of other projects. Other projects are not affected. There is no *Link as user* here: as the project can only link its own work packages, the system user is used.
* The settings are not inherited by subprojects, and they are not copied when a project is copied. A project that does not have the GitHub module enabled does not show anything from GitHub, whichever settings exist.
* The token of a project does not need the instance to have live sync set up. A project can use live sync on its own, with a token and places of its own.
* **Check connection** on that page checks what is saved for the project, with the token the project uses.
* The tokens are stored as they are in the database, like other credentials in the settings of OpenProject (for example the SMTP password). Use read-only tokens, limited to the repositories needed.
* The administration page tells how many projects use settings of their own.

### What to expect

* Pull requests are found when their description contains `OP#<work package ID>` or a link to the work package, like for webhooks. Mentions in comments (which webhooks pick up through the `issue_comment` event) are not searched for.
* Only branches following the pattern `<type>/<work package ID>-<title>` are looked for, in lowercase. Branches that are named with `OP#<work package ID>` instead are kept up to date once they are known (for example from a webhook), but not discovered.
* Branches are looked up per repository, which costs one request per repository each time a work package is refreshed. At most 20 repositories are looked at: the ones listed explicitly (`owner/repository`) first, then the most recently pushed to of the owners. If you have more, list the relevant repositories explicitly.
* Nothing is added to the Activity tab: that is driven by events, and without webhooks there are none. Only the contents of the GitHub tab are brought up to date. Work packages nobody opens are not refreshed.
* The first time a work package is opened, loading its GitHub tab takes a second or two longer. After that, GitHub is asked at most once per `github_live_search_ttl` seconds for the same work package.
* GitHub limits how often it can be asked (30 searches per minute and 5,000 other requests per hour for a token). When the limit is reached, or GitHub cannot be reached at all, OpenProject keeps showing what it has stored and tries again later. The reasons are written to the log with the prefix "GitHub live sync".
* Only GitHub.com is supported, not GitHub Enterprise Server.

## Using GitHub integration

### Branches

The **Branches** section of the GitHub tab lists the branches that were pushed to GitHub for a work package, each with its repository, its latest commit and the time of its last update. It does not need a pull request: a branch shows up as soon as it is pushed.

OpenProject assigns a pushed branch to a work package when the branch name

* follows the pattern `<type>/<work package ID>-<title>`, which is what the **Branch name** Git snippet produces (for example `bug/42-fix-the-crash` for work package 42 of the type *Bug*), or
* contains the code `OP#<work package ID>` (for example `hotfix-OP#42`).

The user the webhook acts as (see [OpenProject](#openproject)) has to be allowed to see and comment on the work package, just like for pull requests. A branch can belong to several work packages by combining both ways.

Branches are recorded when they are pushed, so branches pushed before the **Pushes** event was enabled in the webhook are not listed. Deleting a branch on GitHub removes it from the list. Unlike pull requests, pushes do not add an entry to the Activity tab.

### Using a Git Desktop Client

As pull requests are based on branches, a new branch needs to be created first. For that, open the GitHub tab in your OpenProject work package detail view. Click on 'Git snippets' to extend the menu. First, copy the branch name by clicking the corresponding button.

![Copy branch name Git snippet from OpenProject Github tab Git snippets menu](openproject-system-guide-github-integation-github-tab-branch-name-snippet.png)

Then, open your GitHub desktop client. There, you create your branch with the name you copied from your OpenProject work package. That way, all the branches will follow a common pattern and as the OpenProject ID is included in the branch name, it will be easy to see the connection between a PR and a work package when taking a look at a list of PRs on GitHub.

![Enter new branch git snippet to your git desktop client](openproject-system-guide-github-desktop-create-branch.png)

Once you click the *Create branch* button, you can directly publish that branch in the next step.

![Publish branch with GitHub Desktop client](openproject-system-guide-github-desktop-publish-branch.png)

With the branch opened, you can start the actual development work using whatever tool you prefer, to alter your codebase.

![GitHub changes](openproject-system-guide-github-integation-github-changes.png)

Once your changes are complete, create a commit. To do that, copy the suggested *Commit message* from the *Git snippets* dropdown menu. It is based on the title and the URL of the work package.

![Commit message in the Git snippets dropdown menu under Github dropdown menu in OpenProject work package](openproject-system-guide-github-integation-github-tab-in-wp-commit-message.png)

A URL pointing to a work package within a pull request description or a comment will lead to the two entities becoming linked. Using the value in the 'Commit message' input thus helps you to establish that link. The link needs to be in the PR and not in a commit but GitHub will use the first commit message as the proposed branch description (as long as there is only one commit).

![Commit message in Github Desktop client](openproject-system-guide-github-integation-commit-message-in-desktop-client.png)

You can now create your pull request by clicking the *Commit* button. Title and comment with the link to the respective OpenProject work package will be prefilled, at least if there is only one commit to the branch. Because of this one commit limitation and if the policy is to create a branch as early as possible, there is a third option in the 'Git snippets' menu ('Create branch with empty commit') that will open a branch and add an empty commit to it in one command. Using this option, one can first create the branch quickly and have it linked to the work package right from the beginning. Commits can of course be added to the branch (and PR) after that.

The branch description can be amended before a PR is created giving the opportunity to further describe the changes. To help with that, it is also possible to copy parts of the work package description since the description can be displayed in the markdown format. Links to additional work packages can also be included in the PR description.

Instead of inserting a full link to the work package, you can reference it by adding 'OP#87' (where 87 is the work package ID) to the pull request description.

![Create pull request in the GitHub web interface](openproject-system-guide-github-integation-create-pr.png)

Click on **Create pull request** and your pull request will be opened. You can then assign it for a review or further modify your PR by adding a new commit. Once the PR is finalized, you can merge it by clicking the respective button.

![Merge an opened GitHub pull request](openproject-system-guide-github-integation-merge-pr.png)

In OpenProject you will see the changes of the PR status under Activity tab. Under GitHub tab you will also see the status change of all the configured GitHub Actions.

![PR changes displayed under OpenProject work package Activity tab](openproject-system-guide-github-integation-github-pr-merged.png)

### Using the Command Line Interface

If you prefer to work with Git via the Command Line Interface (CLI), you can follow a similar process to create and manage pull requests, by following same steps as you would if using a Git Desktop Client. 

You can copy the branch name from the OpenProject work package as described in the Git snippets section above. Then, create and switch to a new branch in your local repository. Modify the necessary files in your repository. Once you are satisfied with the changes, stage and commit them, using the suggested commit message from OpenProject.

![Git snippet to create a new branch in GitHub entered into command line interface](openproject-system-guide-github-integration-branch-git-snippet-cli.png)

When using a CLI you can also use the **Create branch with empty commit** Git snippet. 

![Git snippet to create a branch with empty commit under GitHub tab in a work package in OpenProject](openproject-system-guide-github-integration-git_snippet_empty_commit.png)

The advantage of using this snippet is that there is no need to first create a branch and then copy a separate Git snippet for the commit. A new branch will be created from your current branch along with an empty commit, which when pushed to GitHub will link back to the work package. 

![Git snippet to create a new branch with empty commit in GitHub entered into command line interface](openproject-system-guide-github-integration-branch-and-commit-git-snippet-cli.png)

Continue your work as you normally would, push the branch to GitHub and create a pull request.

![New GitHub pull request created by git snippet entered into CLI](openproject-system-guide-github-new_pull_request_in_github.png)

Changes to the pull request will be tracked under GitHub tab of OpenProject work package, from which git snippets were copied. 

![Pull request changes displayed in an OpenProject work package](openproject-system-guide-github-cli-snippet-work-package.png)

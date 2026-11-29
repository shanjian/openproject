# Shareable Invitation and Password-Reset Links — Admin Guide

An administrator can generate a one-time **invitation link** or **password reset link** for a user and hand it over directly (chat, phone, in person) instead of sending an e-mail. Use it when e-mail delivery is unavailable, slow, or the user's mailbox is not trusted.

The link is the same kind of link OpenProject would put into an e-mail. It is consumed by the same screens, so the recipient sees nothing unusual.

---

## When to use it

- **Onboarding without e-mail:** the instance cannot send mail, or the invitation mail never arrives.
- **Password reset without e-mail:** a user is locked out of their mailbox and asks you to help.
- **Switching a user's sign-in method:** an invitation link makes the user choose a new password again (see *Limits and gotchas*).

---

## Generating a link

1. Go to **Administration → Users and permissions → Users** and click the user's name.
   - With the **Edit users** permission (and for administrators) this opens the edit page. The actions are in the **More** (⋯) menu in the page header.
   - With only **Create users**, this opens the profile page. The actions are buttons in the page header.
2. Choose one of:
   - **Copy invitation link** — for new, invited or existing users who should (re)activate their account.
   - **Copy password reset link** — for active users who should choose a new password.
3. A dialog opens, titled **Invitation link** or **Password reset link**, showing the link and a copy button (**Copy to clipboard**).
4. Copy the link and send it to the user over a channel you trust. Click **Close**.

No e-mail is sent. The link is shown once; it cannot be displayed again later. To get another one, generate a new one (this cancels the old one).

The dialog for the reset link says: *"Share this link with the user so they can set a new password. It expires after 1 day."* The invitation dialog says: *"Share this link with the user so they can activate their account and choose a password."*

**When a button is missing or fails**

- **Copy invitation link** is not offered on your own account.
- **Copy password reset link** is only offered for users who are **active** and are allowed to change their password in OpenProject. It is hidden for locked or not-yet-activated users, for LDAP users, for users who sign in only through single sign-on, and on instances where password login is disabled.
- If a reset link is requested anyway for such a user, you get the error *"A password reset link cannot be generated for this user (they must be active and allowed to change their password)."* and no link is created.
- A non-administrator cannot generate an invitation link for an administrator account: *"Only administrators can change the status of administrator users."*

---

## What the recipient experiences

**Invitation link**

1. Opening the link takes the user to a registration page, **Welcome to (your application title)**.
2. They enter their name, login or e-mail (not asked for LDAP users), a password with confirmation, any required profile fields, and accept the consent notice if your instance uses one.
3. On submit the account is activated and they are signed in (*"Welcome, your account has been activated. You are logged in now."*).

Variations: LDAP users are sent to the sign-in page (*"Please login as (login) to activate your account."*); on instances that use single sign-on directly, they are sent on to the provider; if password login is disabled they get *"Please login to activate your account."* on the sign-in page.

**Password reset link**

1. Opening the link shows a **Forgot your password?** page with **New password** and **Confirmation** fields and a **Save** button.
2. After a successful save the user is sent to the sign-in page, with *"Password was successfully updated. All other sessions tied to your account have been invalidated."*
3. A rejected password (for example, too weak) shows the form again; the link keeps working.

**A link that no longer works**

- An invalid, replaced or already used invitation link leads to the sign-in page with *"Invalid activation token"* (or *"The account has already been activated."* if self-registration is enabled and the account is already active).
- An **expired invitation link** shows *"The activation email has expired. We sent you a new one…"*. OpenProject then tries to e-mail a fresh link. If e-mail is the problem, generate a new link yourself.
- An invalid, expired, replaced or already used **password reset link** silently sends the user to the home page, with no message.

---

## Security and expiry

**Treat the link like a password.** Anyone who has it can activate the account or set its password, and so becomes that user. Send it only over a channel you trust and only to the right person.

| | Invitation link | Password reset link |
| :--- | :--- | :--- |
| **Valid for** | The activation period of your instance: **7 days by default** | **1 day** from the moment you generate it |
| **Change the period** | **Administration → Authentication → Login and registration → Registration** tab, **Activation email expires after** | Fixed |
| **Used up when** | The account is activated. Opening the link alone does not use it up. | The password is changed successfully. Opening the link or a rejected password does not use it up. |

**Earlier links are cancelled.**
- A new invitation link, or **Send invitation**, replaces every earlier invitation link for that user.
- A new password reset link replaces every earlier reset link, including one that was e-mailed. The same happens if the user later requests a reset by e-mail.
- A reset link also stops working if the user signs in normally before using it.

**What happens to the account.**
- Generating an **invitation link** takes effect immediately, before the link is used. The user's status becomes **invited** (if it was not already), their current password and linked single sign-on identities are removed, and they cannot sign in until they finish the invitation. Existing browser sessions stop working because the account is no longer active.
- Using a **password reset link** signs the user out of their other sessions and removes their "remember me" sign-ins.
- Generating a **password reset link** does not change the account until it is used.

**Logging.** OpenProject does not write an audit entry when a link is generated or used, and the link value is kept out of the request logs. It only logs an error if generation fails, and an information line when a password is changed. If you need to know who shared a link, record it yourself.

**Link address.** The link is built from the instance's configured host name (**Administration → System settings → General → Host name**) and protocol setting, like links in e-mails — not from the address you happen to be using in your browser. If recipients get a wrong address, fix that setting first.

---

## Permissions

| Action | Who can do it |
| :--- | :--- |
| **Copy invitation link** | Instance administrators, and users with the global permission **Create users**. Not for your own account. Only administrators may do it for an administrator account. |
| **Copy password reset link** | Instance administrators, and users with the global permission **Edit users**. |

Both permissions include **View all users and groups**. Grant them in **Administration → Users and permissions → Roles and permissions** on a global role.

**Known gap in this build:** the invitation link is blocked for administrator accounts unless you are an administrator, but the **password reset link has no such restriction**. A non-administrator with **Edit users** can generate a reset link for an active administrator account and use it to set that account's password. Grant **Edit users** only to people you would trust with administrator accounts. Likewise, **Create users** lets someone generate an invitation link for any non-administrator account they can see and take that account over.

---

## Limits and gotchas

- **The invitation link locks the user out at once.** It wipes the password and single sign-on links and sets the status to invited the moment you generate it, not when the user opens it. The same applies to **Send invitation**. The change is applied to any account that is not already invited, including locked ones.
- **Do not open the link yourself.** The dialog shows the link as a clickable link. Use the copy button; opening it in your own browser starts the recipient's flow there.
- **Generating again cancels the previous link.** If a user says the link "does not work", check that nobody generated a newer one.
- **The "Enable password reset" setting does not affect admin links.** It (under **Administration → Authentication → Login and registration → Passwords**) controls only the self-service "Forgot your password?" request page. Admin-generated reset links keep working when it is off. They do not work when password login is disabled for the whole instance.
- **Self-service reset e-mails now last 3 days** (previously 1 day). Admin-generated reset links stay at 1 day.
- **Reset links do not work for LDAP or single-sign-on-only users.** Their password is managed elsewhere.

---

## Design notes

- Reset links from this feature are shorter-lived (1 day) than e-mailed ones (3 days) on purpose: a chat message is normally read within minutes, a mailbox may sit unread.
- The invitation link uses the same mechanism as **Send invitation** and differs only in that nothing is mailed. That is why it resets the account's credentials in the same way.
- On the edit page the link actions are in the **More** menu because the page header can hold at most five top-level actions.

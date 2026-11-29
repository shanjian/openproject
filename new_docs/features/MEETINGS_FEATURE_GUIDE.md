# Meetings — User Guide

This guide covers the changes to **Meetings** in this build: ready-made repeat options for meeting series, who is e-mailed about what, cancelling and restoring meetings, in-app responses (RSVP), the calendar subscription feed, time zones, and choosing the scope when you update or close a recurring meeting.

Each section is self-contained: read or search for just the one you need. For the standard Meetings features, see the OpenProject documentation.

---

## Contents

- [Recurring meetings: repeat presets and custom rules](#recurring-meetings-repeat-presets-and-custom-rules)
- [Meeting emails: who is notified of what](#meeting-emails-who-is-notified-of-what)
- [Cancelling and restoring meetings](#cancelling-and-restoring-meetings)
- [Meeting responses (RSVP)](#meeting-responses-rsvp)
- [Calendar subscription feed](#calendar-subscription-feed)
- [Choosing a time zone when creating a meeting](#choosing-a-time-zone-when-creating-a-meeting)
- [Updating and closing recurring meetings with a scope](#updating-and-closing-recurring-meetings-with-a-scope)
- [Cancelling or ending a series and what calendar clients show](#cancelling-or-ending-a-series-and-what-calendar-clients-show)
- [Design notes](#design-notes)

---

## Recurring meetings: repeat presets and custom rules

When you create or edit a **recurring meeting** (a meeting series), the **Frequency** drop-down offers ready-made choices. Their labels are worked out from the **start date** you picked. With a start date of Friday, 4 September, for example:

- **Daily**
- **Weekly on Friday**
- **Monthly on the first Friday**
- **Annually on September 4**
- **Every working day**
- **Custom…**

Change the start date and the labels update to match. When you open an existing series for editing, the drop-down shows the choice that matches its stored rule, or **Custom…** when no ready-made choice fits (for example an interval of 2).

- **Every working day** follows your instance's configured working days and skips non-working days. It is not a fixed Monday to Friday rule.
- **Monthly on the first Friday** uses the position of the start date in its month ("first", "second", and so on) and the start date's weekday.
- **Annually on September 4** repeats on the month and day of the start date.

### Custom rules

Choose **Custom…** to show the detail fields:

- **Frequency** - every day, week, month or year, or every working day.
- **Interval** - "every N" days, weeks, months or years, from 1 to 100. Not shown for working days.
- **Repeats on** (weekly) - tick one or more weekdays, for example Monday, Wednesday and Friday. If you tick none, the weekday of the start date is used.
- **Repeats by** (monthly and yearly) - **On day N**, where N is the day of the month of the start date, or **On the last day of the month**. Yearly rules always use the month of the start date.

Under all of this, **Meeting series ends** takes **never**, **after a specific date** or **after a number of occurrences** (at most 1000).

Examples:

- A stand-up every Monday, Wednesday and Friday: **Custom…**, **Every week**, tick the three days.
- Every second week on Tuesday and Thursday: **Custom…**, **Every week**, interval 2, tick the two days.
- Every month on the last day: **Custom…**, **Every month**, **Repeats by** the last day of the month.

### Live preview

Below the schedule fields a preview updates as you type. It shows:

- a summary line such as "Every 2 weeks on Monday, Wednesday, Friday at 5:00 PM (time zone)", with the end date when one is set, plus the number of meetings when the series ends after a set count;
- the **next five meetings** with date and weekday;
- a hint "The first meeting of this series takes place on ..." when the first meeting is not on the start date. This happens, for example, when you untick the start date's weekday in a weekly rule;
- a hint "Months with fewer than N days will be skipped." for day-of-month rules on day 29 or later.

Check the preview before saving: it is built from the same rule that creates the meetings.

### Changing an existing series

- Changing the repeat rule, the start date or time, or the end of a series reschedules the future occurrences and notifies participants (see **Meeting emails: who is notified of what**).
- If the series has an end date or occurrence count, the new rule must still cover every open meeting that already exists. Otherwise the save is refused with "There are N open meetings in the series that are not covered by the new schedule. Adjust the schedule to include all existing meetings."
- Series created before these options existed keep their behaviour: a weekly series stays on its start date's weekday.

### Limits and gotchas

- There is no field for an arbitrary day of the month. The day follows the start date, or you choose the last day. A "monthly on day 31" series therefore needs a start date on the 31st, and months with fewer days are skipped (the preview warns you).
- There is no "does not repeat" choice: one-time versus recurring is decided when you create the meeting.
- **Known issue (unconfirmed):** the **Repeats by** list also offers **On a specific weekday…** with an ordinal (first, second, last, …) and a weekday. The live preview handles it, but saving a series with a weekday that differs from the start date's may be refused, because that field is missing from the form's list of writable fields. The presets such as **Monthly on the first Friday** do not use it. Test this option on your instance before relying on it.
- Meeting time zone and the scope of an edit ("apply to this and all future occurrences") are covered in their own sections.

---

## Meeting emails: who is notified of what

Meeting emails fall into two groups. **Informational** mails (updated, closed, reopened) can be switched off by the organizer and by each person. **Cancellation** mails cannot be switched off, because they carry the calendar entry that removes the meeting from people's calendars.

| Event | Who receives it | When | Subject | Calendar file attached |
| :--- | :--- | :--- | :--- | :--- |
| **Updated** (title, start time, duration or location changed) | Participants | About 5 minutes after the first change | `[Project] Meeting 'Title' has been updated` | Yes (updated invite) |
| **Series updated** (schedule of a series changed) | Invited participants of the series | About 5 minutes after the first change | `[Project] Meeting series 'Title' has been updated` | Yes |
| **Closed** | Participants | Immediately | `[Project] Closed: Meeting 'Title'` | No |
| **Reopened** (closed meeting goes back to open or in progress) | Participants | Immediately | `[Project] Reopened: Meeting 'Title'` | No |
| **Cancelled** | Participants | Immediately | `[Project] Cancelled: Meeting 'Title'` | Yes (cancels the entry) |

- **Updates are batched.** Several edits within five minutes produce one email that compares the old and new title, date and time, and location. The mail names the person who made the first edit. If the meeting is cancelled or closed before the mail goes out, it is dropped. Series updates are also dropped once the series has ended.
- **Closing** a meeting tells participants that the agenda and outcomes are final. Closed and reopened mails are not sent for series templates.
- **Reopening** only counts when a meeting goes from closed back to open or in progress. Other ways into the open state, such as finishing a draft, do not send a "reopened" mail.
- Changes to the agenda, participants or attachments do not trigger the "updated" mail. Adding or removing a participant has its own mails.

### Who can switch notifications off

There are two independent switches, and both apply to updated, closed, reopened and series-updated mails:

1. **Organizer: Email calendar updates.** In the meeting's side panel, the **Email calendar updates** section turns emails for that meeting on or off for everyone. For a series, change it on the series template (the occurrences follow it). The section is shown to people who can edit the meeting, and not while the meeting is a draft.
2. **Each person: personal setting.** In **Account settings**, a person can untick **Meeting updated or closed**. It is on by default. It also covers the "reopened" and "series updated" mails.

The personal setting is in two places, and both change the same value:

- **Account settings > Notification settings**, section **Non-participating**, checkbox **Meeting updated or closed** (next to **Participant responses to my meetings**).
- **Account settings > Email reminders**, section **Email alerts for other items (that are not work packages)**, same two checkboxes.

### What nothing can switch off

- **Cancellation mails** are sent to every participant even when the organizer has muted the meeting and even when the person has opted out of meeting mails. This covers cancelling a meeting, deleting a meeting that was already published, deleting or ending a series, and removing someone from a meeting (that person gets their own cancellation).
- **Restoring** a cancelled meeting sends a fresh invitation to every participant, even on a muted meeting, so calendars add the event again.
- **Invitations and "participant added / removed" mails** are controlled only by the organizer switch, not by the personal setting.
- Nothing is sent for **draft** meetings or draft series, because no invitation was ever sent.

### Limits and gotchas

- The personal setting is global. It cannot be turned on per project: the API rejects a project-specific value that enables it.
- A person who opted out will not receive the updated calendar invite either, so their calendar entry can go stale until the next mail that reaches them. Cancellations still reach them.
- Closed meetings send no "updated" mail at all, even if someone with permission edits a detail afterwards.
- The five-minute batching window is fixed; it cannot be configured.

---

## Cancelling and restoring meetings

There are four different ways a meeting can go away. Pick the one that matches what you want to keep.

| You want to | Use | Needs permission | Keeps agenda and minutes |
| :--- | :--- | :--- | :--- |
| Call off a one-time meeting but keep its content | **Cancel meeting** | Edit meetings | Yes, and it can be restored |
| Remove a one-time meeting for good | **Delete meeting** | Delete meetings | No |
| Skip one meeting of a series | **Cancel this occurrence** | Delete meetings | No (content not in the template is lost) |
| Stop or remove a whole series | **End meeting series** or **Delete meeting series** | Edit meetings (end), Delete meetings (delete) | Past occurrences stay when you end it |

### Cancel a one-time meeting

1. Open the meeting and use the **...** menu in the page header.
2. Choose **Cancel meeting**. The dialog "Cancel this meeting?" explains that all participants are notified and the meeting is removed from their calendars, while agenda items and outcomes are kept.
3. Confirm with **Cancel meeting**.

What happens:

- The meeting gets the state **Cancelled**. A **Cancelled** label appears next to its title in the meetings list and in the side panel. Cancelled meetings stay in the list and the page stays viewable.
- Every participant receives the cancellation mail with the calendar entry removal. The organizer's mute switch does not apply.
- Any update mail still waiting in the five-minute window is discarded, so nothing arrives after the cancellation.
- The meeting is **read-only**. Any attempt to change it is rejected with "This meeting is cancelled and cannot be edited. Restore it first." The status selector is hidden.

**Cancel meeting** is offered only for one-time meetings that are **Open** or **In progress**, to people with the **Edit meetings** permission. It is not offered for drafts (delete them instead), closed meetings, templates, or meetings that belong to a series.

### Restore a cancelled meeting

Open the cancelled meeting and use **Restore meeting** in the side panel (also needs **Edit meetings**). The meeting returns to the state it had before the cancellation (open or in progress) and every participant gets a new invitation. This is sent even when email updates are switched off.

### Delete versus cancel

**Delete meeting** removes the meeting and its content permanently. Participants still receive the cancellation mail, except for drafts and templates, which were never announced. Use **Cancel meeting** when the agenda or minutes are worth keeping, or when people should see that the meeting was called off. Organizers with **Edit meetings** but without **Delete meetings** can cancel and restore, but not delete.

### Cancel one occurrence of a series

On an occurrence, the header menu offers **Cancel this occurrence** instead of **Cancel meeting**. The invited participants get the cancellation mail for that date, and the series carries on with the next occurrence. Anything on the occurrence that is not in the series template is lost.

### End or delete a series

- **End meeting series** (**End series now**) deletes all future open or scheduled occurrences and stops the series. Participants receive a cancellation for each future occurrence that already existed and an **Ended: Meeting series 'Title'** mail with the shortened calendar entry. Past occurrences are kept. Both mails are sent even when email updates are off.
- **Delete meeting series** removes the series and all its occurrences. Invited participants receive a series cancellation mail unless the series is still a draft.

### Limits and gotchas

- You cannot change a cancelled meeting's state except by restoring it. This holds for the API as well as the page.
- A queued response digest for the meeting is discarded when it is cancelled (see the next section).

---

## Meeting responses (RSVP)

Invited participants can say whether they will attend, and organizers see the answers at a glance.

### How invitees respond

- **From a calendar app or mail client:** accept, tentatively accept or decline the invitation. OpenProject records the reply as before, provided your instance receives incoming email.
- **In OpenProject:** open the meeting and look at the **Participants** section of the side panel. A **Your response:** row shows three buttons, **Accepted**, **Maybe** and **Declined**. Your current answer is highlighted with a check mark, so the row doubles as a reminder of what you answered.

The row is shown only when all of these are true:

- you are an **invited** participant of the meeting;
- the meeting is **Open** or **In progress** (not a draft, closed, cancelled, or a template);
- you have the **View meetings** permission. No other permission is needed.

A meeting whose date has passed but which is still open still shows the row.

**One-time meetings:** a click saves the answer straight away and shows "Your response has been saved."

**Occurrences of a recurring meeting:** a click opens a dialog **Respond: Accepted** (or Maybe, Declined) with **Apply to**:

- **This occurrence** (the default) changes only this meeting.
- **This and all future occurrences** also changes your answer on the series template and on every future occurrence that has already been created, replacing earlier answers on those. Occurrences created later inherit your answer from the template. Past occurrences are never touched.

Confirm with **Save response**. If the answer cannot be saved, you see "Your response could not be recorded. You may not be an invited participant, or the meeting is closed."

### What the organizer sees

- Next to each participant in the side panel list, a coloured status: **Accepted**, **Maybe** or **Declined**. Participants without an answer show no status; people marked as attended show **Attended**. The list is sorted accepted, maybe, declined, then no response.
- A **summary line** above the list, for example **3 accepted · 1 tentative · 1 declined · 2 pending**. It counts invited participants only. "No response" and "unknown" are both counted as pending. Segments with a count of zero are left out, and the line is hidden when nobody is invited. It also appears on a series template page.
- Comments sent along with an email reply are kept. The in-app buttons do not take a comment, and answering again in the app clears an older comment, so a new answer is never shown next to an outdated reason.

### Organizer digest email

When people respond, the **author** of the meeting (or series) gets one batched email:

- The first response opens a **10-minute window**. All responses in that window are combined in a single mail. Later responses start a new window.
- Subject: `[Project] Responses for 'Title'`. The body lists one line per response: name, status, and, for a series, the occurrence date or **All future occurrences**, followed by the comment if there is one. A link at the end opens the meeting or series.
- Answers given by the author themselves are not included. If nothing else remains, no mail is sent.
- A "this and all future occurrences" answer shows as one line, not one per occurrence.
- The digest is turned off by the author's personal setting **Participant responses to my meetings** (on by default). It is found in the same two places as the meeting update setting (see **Meeting emails: who is notified of what**). It is **not** affected by the organizer's **Email calendar updates** switch.
- The digest is email only. There is no notification-centre entry for it.
- A digest that is still queued is dropped when the meeting is cancelled or the series is ended, so it never arrives after the cancellation. A meeting that was merely closed still sends its digest.

### Limits and gotchas

- Replies sent from a calendar app that apply to a whole series only fill in occurrences that still have no answer. The in-app "this and all future occurrences" choice overwrites all future ones.
- Answers to an occurrence that has not been created yet are kept and applied when it is created, but they do not trigger a digest.
- Only answers recorded after this feature was installed can appear in a digest. Existing answers were not given a response time.
- There is no way to export responses, filter the participant list by answer, add a comment in the app, or delegate an invitation to someone else.
- Only **Accepted**, **Maybe** and **Declined** can be set from the app. You cannot set yourself back to "no response".

---

## Calendar subscription feed

Every user can subscribe an external calendar (Outlook, Google Calendar, Apple Calendar, Thunderbird, ...) to their meetings. The feed is a standard iCalendar (`.ics`) URL that the calendar client polls.

**Getting the URL**
1. Open the **Meetings** list and use the **⋮** menu → **Subscribe to calendar** (or open **Access tokens** in your account settings and use **iCalendar for meetings**).
2. Give the token a name (for example "My phone") and click **Create subscription**.
3. Copy the URL shown once and paste it into your calendar client as a subscription. It has the form `/meetings/ical/<token>.ics`.

Treat the URL like a password: anyone who has it can read all your meetings. You can revoke it in the same place; the feed for that token then stops working. The menu entry only appears when an administrator has enabled **iCalendar subscriptions**.

**What the feed contains**
- Every meeting you are a participant of and are allowed to see.
- **One-time meetings** from the start of today onwards. Meetings from earlier days are not included.
- **Meeting series** as one repeating event, with an exception date for every cancelled occurrence.
- Every occurrence that has already been opened (created) as its own entry attached to the series, carrying its own title, location, time and participants.
- Attendees with their response status (accepted, tentative, declined, needs action).
- Times in the meeting's own time zone, so daylight saving changes follow the meeting's home zone (see *Choosing a time zone*).

**How fast does a change arrive?**
- The feed advertises a refresh interval of **15 minutes** (it used to be 6 hours).
- The calendar client decides how often it actually polls. Many clients have their own refresh setting that overrides the advertised value, so set it yourself (in Thunderbird: the calendar's refresh option).
- A subscription is pull-based: instant push is not possible. The meeting page and the email notifications remain the real-time channels.

**What was fixed**
- **Series edits now reach the calendar.** Editing only the schedule of a series (frequency, weekdays, end, time zone, ...) previously changed nothing in the feed, so clients kept the old recurrence while only the next occurrence updated. Schedule-only edits are now detected by clients.
- **Series title, location and duration changes** are carried over to the already-opened occurrences in a way clients can see. Before, the new title appeared in OpenProject but not in subscribed calendars.
- **Rescheduled occurrences are visible**: when a series schedule change moves an opened occurrence to a new time, that move is now picked up by calendar clients.
- **Ended series no longer show future phantom events** (see *Cancelling or ending a series*).
- **One-time meetings are rendered in their own time zone** instead of the zone of the person who downloads the feed.
- **Valid end times**: a series entry whose schedule had advanced past its first occurrence used to end before it started. The end time is now computed from the current occurrence.

**Limits and gotchas**
- The feed does not mark a **cancelled one-time meeting** as cancelled: it is still listed as confirmed. The cancellation email removes it from calendars that received the invitation, but a feed-only subscriber may keep seeing it.
- Past one-time meetings are not in the feed. Past occurrences of an active series that were opened are.
- A meeting you only see through the project but are not a participant of is not in your feed.
- The daylight saving rules embedded in the feed cover the span of the entries plus six months on either side; for a series without an end date that is about five years ahead.
- What a client does with a cancelled entry (hide it, or show it struck through) is the client's decision.

## Choosing a time zone when creating a meeting

The create and edit forms for **one-time meetings** and **recurring meetings** have a **Time zone** select next to date, start time and duration. The date and time you type are interpreted in the zone you select, not in your own zone.

**Default value**
- Your profile time zone (account settings → **Language and region**).
- If you have no time zone saved in your profile and you are creating a new meeting, your browser's time zone is preselected, provided it is one of the options. You can still change it.
- If neither applies, the instance default time zone is used. In this fork the shipped default is `America/New_York`; an administrator can change it with the **Users default time zone** setting in the Administration (Users settings); a blank value means UTC.

**The list**
- The first entries are 20 common zones, labelled city-first with the offset for the meeting's own date, for example `(UTC-04:00) New York (US East) — America/New_York`. Because the offset is computed for the meeting date, New York shows `-04:00` in July and `-05:00` in January.
- Below them a greyed-out divider **── All time zones ──** introduces every other zone, so no zone is out of reach.
- The common zones are New York, Toronto, Los Angeles / San Francisco, Mexico City, São Paulo, London, Paris, Berlin, Stockholm, Madrid, Rome, Prague, Bratislava, Bucharest, Tokyo, Seoul, Taipei, Sydney, Auckland and UTC.
- The same curated list and divider are used on the time zone select in your account settings and on the administrator's default time zone setting. Those two offer 18 common zones: Stockholm and Bratislava are left out because they are the same time as Berlin and Prague, and a profile must store the canonical zone. For meetings all 20 are offered.

**Live check under the time field**
The start time field shows the zone abbreviation that applies on that date, for example `EDT` or `EST`. It refreshes when you change the date, the time or the zone. Users who may only edit meetings (not create them) get this live caption too.

**Daylight saving**
- A series keeps its wall-clock time in the series' zone. A 10:00 series in New York stays at 10:00 New York before and after the US clock change.
- The calendar feed and invitations carry the zone together with its daylight saving rules, so clients shift the entry correctly. Participants in a zone that changes its clocks on a different date see the meeting move by an hour in their own calendar for the weeks in between.
- Lists, the meeting page and emails show times in the viewer's own zone; the selected zone only controls how the entered time is read.

**Editing**
- **One-time meetings**: the zone can be changed in the details form of the meeting.
- **Series**: set the zone when you create the series or later in the series edit dialog. Meetings that were opened from the series follow the series' zone; the **Time zone** select on an individual occurrence is disabled and shows the series zone.
- If your own zone differs from the series' zone, the series edit dialog shows a warning **Time zone difference**: the dates shown refer to the series' zone, not your local zone.
- Changing **only** the zone of an existing meeting or series keeps the same moment in time and shows it in the new zone (10:00 UTC becomes 12:00 in Berlin). To hold the clock time, also re-enter the time.
- Changing the zone of a series is treated as a schedule change, so participants receive the usual schedule-updated email (unless email updates are muted). Changing only the zone of a one-time meeting does not send an email.

**Gotchas**
- Meetings created before this feature have no stored zone and are read in the viewer's own zone. Their feed entries use the zone of the feed owner.
- An unknown zone name is rejected with a validation error.

## Updating and closing recurring meetings with a scope

**Updating a series: "Apply changes to"**

When you edit an existing series (the series edit dialog, not the create dialog and not a single occurrence), the form ends with a radio group **Apply changes to**:
- **This and all future occurrences** (default).
- **All occurrences**.

What the choice controls:
- The detail fields **title**, **location** and **duration** are copied to the occurrences that were already opened. **This and all future occurrences** covers occurrences that have not started yet. **All occurrences** also covers earlier ones that are not closed.
- Only the fields you actually changed in this edit are copied. An occurrence whose location you edited by hand keeps it unless you change the location of the series.
- **Closed and cancelled occurrences are never touched**, so past minutes stay accurate.
- **Dates and times are always forward-only**, whatever you choose. A schedule change moves the future opened occurrences; past occurrences keep their time.
- No email is sent per occurrence: participants get the single series-updated email. The synced occurrences are marked changed, so calendar clients pick them up.
- Editing a single occurrence stays "only this occurrence": no chooser appears there.

**Closing an occurrence: "Apply to"**

**Close meeting** (the button in the side panel, or **Closed** in the status menu) opens a confirmation dialog: "Closing this meeting will prevent further changes to its agenda and outcomes."

For an occurrence of a series whose scheduled start has already passed, the dialog offers **Apply to**:
- **Only this occurrence** (default): closes this occurrence only.
- **This occurrence and all future occurrences**: closes this occurrence and ends the series with this occurrence's date (in the series' time zone) as the last day.

Ending the series this way does the same as **End meeting series**. Upcoming meetings of the series that were already opened are cancelled and removed, upcoming dates are dropped, and participants get the cancellation and series-ended emails regardless of the mute setting.

**Limits and gotchas**
- One-time meetings and occurrences that have **not started yet** show no scope choice. They can only be closed on their own.
- A forged request for **This occurrence and all future occurrences** on an occurrence that has not started is refused with: "This occurrence cannot end the series because it has not started yet. Close only this occurrence instead."
- Closing and ending are two separate steps. If the occurrence was closed but ending the series failed, you see "The occurrence was closed, but ending the series failed. Use End meeting series to retry." and the occurrence stays closed.
- If the meeting changed elsewhere meanwhile, you see "The meeting was changed elsewhere. Reload and try closing it again."
- Re-opening a closed occurrence does not restart a series that was ended.
- The close actions need the **Edit meetings** permission, the same as ending a series.

## Cancelling or ending a series and what calendar clients show

**Deleting an active series** (series menu → **Delete meeting series**, needs the **Delete meetings** permission)
- Participants who were invited receive a cancellation email with an iCalendar attachment, even when email updates are muted. Draft series send nothing.
- Every entry in that attachment is marked cancelled: the series itself, each opened occurrence and the placeholder entries kept for pending responses. Marking only the series was not enough: clients could keep individual occurrences.
- A participant who is removed from a series receives the same cancellation for the series.

**Ending a series** (series menu → **End meeting series** → **End series now**) keeps the meetings that already took place and deletes the future open or scheduled occurrences. The same happens when you close an occurrence with **This occurrence and all future occurrences**.

**Ended series in the feed**

A series counts as ended once its last occurrence lies in the past. This happens when you use **End meeting series**, when you close with **This occurrence and all future occurrences**, or when the schedule simply runs out (end date or number of occurrences reached).

For an ended series the feed contains:
- The **past occurrences that were opened and not cancelled**, each as a standalone, confirmed entry with its own identifier. They keep the history visible.
- **One cancelled entry for the series itself**, dated in the past. It tells a client that cached the old repeating event to remove it. It is part of every feed generation, not only the first one after the end, so a client that polls late or subscribes later still receives it.
- **No** repeating rule, **no** entry with a future start, **no** placeholders for pending responses and **no** cancelled past occurrences.

The series-ended email attaches the same content. The cancellation email for a deleted ended series contains only the cancelled series entry: past meetings are not cancelled, because they took place.

**Active series in the feed**
- One repeating entry plus one entry per opened occurrence. A cancelled occurrence appears as an exception date on the repeating entry.
- Occurrence entries are tied to the repeating entry by their original start time, so a moved or edited occurrence replaces just that date.

---

## Design notes

**Recurrence, notifications and RSVP**

- **Cancellation mail is never muted.** The organizer switch and the personal opt-out only govern informational mail. This is deliberate: the cancellation carries the calendar entry removal.
- **The personal opt-out is read from the user's global notification setting only.** Project-specific rows are ignored, and the setting is rejected at project level.
- **Batching uses the background job queue.** Update mails wait 5 minutes and digests wait 10 minutes, so the background worker must be running for these mails to go out. Jobs still waiting are removed when a meeting is cancelled or a series ends.
- **Database changes** are added by migrations: new columns on recurring meetings (weekdays, repeat-by mode, month day, week of the month, weekday), on meetings (the state before cancellation), on meeting participants (response time) and on notification settings (the two meeting settings, default on). Existing weekly series are backfilled with their start weekday.
- **Time stamps for responses are not backfilled**, so the digest only reports answers given after the upgrade.
- **Translations:** the new texts are in the English source file only. Other languages receive them through the usual translation process, so non-English users may see English text until then.

**Calendar feed, time zones and scope**

- The subscription feed is read-only and per user. It is limited to meetings the user participates in and can view.
- The 15-minute refresh interval is only a hint; real polling is controlled by the client.
- The common-zones list is shared code (`Users::CommonTimeZones`); adding a city means adding its identifier and a label key in the core locale file. Profile pages use a shorter identifier list than meetings.
- Occurrences never hold their own zone; the series zone always wins.
- Closing with scope and ending the series are separate commits, not one transaction, because the series-ended emails are sent immediately.

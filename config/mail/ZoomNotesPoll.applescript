-- ZoomNotesPoll.applescript
-- ------------------------------------------------------------------
-- Polled by a LaunchAgent (via zoom-poll.sh). For every Zoom AI Companion
-- summary still in the PDQ Inbox, oldest first, ONE AT A TIME:
--   1. save the raw email to a temp file
--   2. run zoomnotesreader's bin/process-email on it, which extracts your
--      action items, drops duplicates of your open tasks via Claude, and
--      writes the new ones to Nextcloud
--   3. on success: mark read and move to "📋 Zoom Notes"
--      on failure: leave it in the Inbox so the next poll retries it
--
-- The move is just tidying up. What prevents reprocessing is process-email's
-- done list (by Message-ID), because Apple Mail's moves don't always reach the
-- Exchange server and filed emails can come back.
--
-- One at a time matters: each email is checked against the tasks the
-- previous one just created, so back-to-back meetings don't duplicate.
--
-- File and shell work happens OUTSIDE `tell application "Mail"`: inside it,
-- those commands are sent to Mail and run in its sandbox.
-- Avoid naming a variable "inbox": it's a reserved Mail term.
-- ------------------------------------------------------------------

property processor : "/Users/bogdan/repos/misc/zoomnotesreader/bin/process-email"
property zoomSender : "no-reply@zoom.us"
property subjectPrefix : "Meeting assets for"
property targetAccount : "PDQ"
property targetMailbox : "📋 Zoom Notes"
property ntfyTopic : "https://ntfy.sh/bogdan-email-notifs"
property failMarker : "~/Library/Caches/zoomnotesreader.lastfail"
property maxAgeDays : 7

-- Only look at recent summaries. Apple Mail's moves don't always reach the
-- Exchange server, so old, already-filed emails can reappear in the Inbox.
-- process-email also keeps a done list and skips anything old; this filter
-- just avoids opening those emails at all.
set cutoff to (current date) - (maxAgeDays * days)

tell application "Mail"
	set sourceBox to mailbox "Inbox" of account targetAccount
	set queue to (messages of sourceBox whose sender contains zoomSender and subject starts with subjectPrefix and date received > cutoff)
end tell

-- Mail lists newest first; process oldest first.
repeat with msg in (reverse of queue)
	set theSubject to ""
	try
		tell application "Mail"
			set theSubject to (subject of msg) as text
			set src to source of msg
		end tell

		set tmp to do shell script "mktemp -t zoomnotes"
		my writeFile(tmp, src)
		try
			do shell script quoted form of processor & " " & quoted form of tmp
		on error errMsg number errNum
			do shell script "rm -f " & quoted form of tmp
			error errMsg number errNum
		end try
		do shell script "rm -f " & quoted form of tmp

		tell application "Mail"
			set read status of msg to true
			set mailbox of msg to mailbox targetMailbox of account targetAccount
		end tell
	on error errMsg number errNum
		my notifyFailure(theSubject, errMsg & " (" & errNum & ")")
	end try
end repeat

on writeFile(p, txt)
	set f to open for access (POSIX file p) with write permission
	try
		set eof of f to 0
		write txt to f as «class utf8»
		close access f
	on error e number n
		close access f
		error e number n
	end try
end writeFile

-- At most one failure ping per hour, so an outage (e.g. Nextcloud down)
-- doesn't ping every 3 minutes while the poll keeps retrying. Details are in
-- ~/Library/Logs/zoomnotesreader.log.
on notifyFailure(theSubject, errMsg)
	try
		set body to "Will retry. " & theSubject & linefeed & errMsg & linefeed & "Log: ~/Library/Logs/zoomnotesreader.log"
		do shell script "f=" & failMarker & "; if [ -z \"$(find \"$f\" -mmin -60 2>/dev/null)\" ]; then touch \"$f\"; /usr/bin/curl -sS -m 10 -H 'Title: Zoom notes processing failed' -H 'Tags: warning' -H 'Priority: high' -d " & quoted form of body & " " & quoted form of ntfyTopic & " >/dev/null 2>&1; fi"
	end try
end notifyFailure

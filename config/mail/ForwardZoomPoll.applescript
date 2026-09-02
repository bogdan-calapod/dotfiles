-- ForwardZoomPoll.applescript
-- ------------------------------------------------------------------
-- Standalone poll (driven by a LaunchAgent, NOT a Mail rule).
--
-- Apple Mail's local "Run AppleScript" rules do not reliably fire on
-- Exchange/M365 push-delivered mail, so we scan the Inbox ourselves on a
-- timer instead. The "work queue" is any Zoom summary still sitting in the
-- PDQ Inbox; the "done" marker is having been moved out to "📋 Zoom Notes".
--
-- Per matching message it:
--   1. redirects it to zoomnotes@noahbox.org and sends (client-initiated
--      send, which the M365 tenant allows — unlike server auto-forwarding)
--   2. marks it read
--   3. moves it to "📋 Zoom Notes" under account "PDQ"  ← removes it from queue
--   4. pings ntfy as a heartbeat (success or error)
--
-- Order matters: the move is LAST because moving invalidates the message
-- reference. Each message is wrapped in try so one failure can't abort the
-- rest of the batch, and so a send that succeeds is always followed by the
-- move (minimising the resend window).
--
-- Idempotency: success ends with the message OUT of the Inbox, so the next
-- poll won't see it again. The time gate lives in the shell wrapper.
-- ------------------------------------------------------------------

property forwardTo : "zoomnotes@noahbox.org"
property zoomSender : "no-reply@zoom.us"
property subjectPrefix : "Meeting assets for"
property targetAccount : "PDQ"
property targetMailbox : "📋 Zoom Notes"
property ntfyTopic : "https://ntfy.sh/bogdan-email-notifs"

tell application "Mail"
	set targetBox to mailbox targetMailbox of account targetAccount
	set sourceBox to mailbox "Inbox" of account targetAccount

	-- Snapshot the queue up front. Moving messages mutates the collection,
	-- so we grab the matching messages, then act on each with a fresh guard.
	set queue to (messages of sourceBox whose sender contains zoomSender and subject starts with subjectPrefix)

	repeat with msg in queue
		try
			-- Re-check: the message may have been handled/moved since the
			-- snapshot, or not actually match. Guard before acting.
			set theSender to (sender of msg) as text
			set theSubject to (subject of msg) as text
			if (theSender contains zoomSender) and (theSubject starts with subjectPrefix) then

				-- 1. redirect + send
				set outMsg to redirect msg without opening window
				tell outMsg
					make new to recipient at end of to recipients with properties {address:forwardTo}
					send
				end tell

				-- 2. mark read
				set read status of msg to true

				-- 4. heartbeat (while the reference is still valid)
				my notify("Zoom summary redirected", theSubject)

				-- 3. move LAST (invalidates the reference)
				set mailbox of msg to targetBox
			end if
		on error errMsg number errNum
			my notify("Zoom redirect FAILED (" & errNum & ")", errMsg)
		end try
	end repeat
end tell

-- Best-effort ntfy ping. Never let a notification failure surface as an
-- error; swallow everything.
on notify(theTitle, theBody)
	try
		set safeTitle to my asciiOnly(theTitle)
		do shell script "/usr/bin/curl -sS -m 10 -H " & quoted form of ("Title: " & safeTitle) & " -H " & quoted form of "Tags: email" & " -d " & quoted form of theBody & " " & quoted form of ntfyTopic & " >/dev/null 2>&1"
	end try
end notify

-- HTTP header values can't carry non-ASCII (emoji in subjects break the
-- Title header), so strip the title down to printable ASCII.
on asciiOnly(s)
	set out to ""
	repeat with c in characters of s
		set n to id of c
		if n ≥ 32 and n ≤ 126 then set out to out & c
	end repeat
	if out is "" then set out to "Notification"
	return out
end asciiOnly

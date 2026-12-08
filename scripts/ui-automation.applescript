-- ui-automation.applescript
-- ChargeGarden interactive-UI accessibility queries.
--
-- Contract: every subcommand returns ONE leading status line:
--   PASS|message     action/query succeeded with the expected result
--   FAIL|message     action ran, expected result was not observed
--   BLOCKED|message  macOS Accessibility permission is not available to osascript
--   PRECOND|message  app/view/element missing or arguments wrong (not a permission problem)
--   DATA|value       machine-readable value for the shell runner to interpret
-- Diagnostic subcommands (tree/find) may append extra "ROW|..." lines after the status line.
--
-- This file only READS the accessibility tree and clicks already-identified buttons.
-- It never changes charging settings and never touches the helper.

property APP_NAME : "ChargeGarden"

on run argv
	if (count of argv) < 1 then return "PRECOND|usage: ui-automation.applescript <probe|tree|find|state|point|click> [args]"
	set cmd to item 1 of argv

	if cmd is "probe" then return probeAX()
	if cmd is "tree" then return treeCmd(argv)
	if cmd is "find" then return findCmd(argv)
	if cmd is "state" then return stateCmd(argv)
	if cmd is "point" then return pointCmd(argv)
	if cmd is "click" then return clickCmd(argv)
	if cmd is "clickhelp" then return clickHelpCmd(argv)

	return "PRECOND|unknown subcommand: " & cmd
end run

-- ---------------------------------------------------------------------------
-- Permission probe. Reading System Events' process list requires Accessibility
-- authorization for osascript; error -1719/-25211 ("not allowed") means blocked.
-- ---------------------------------------------------------------------------
on probeAX()
	try
		tell application "System Events"
			set n to count of processes
		end tell
		return "PASS|Accessibility authorized for osascript (System Events sees " & (n as text) & " processes)"
	on error errMsg number errNum
		return "BLOCKED|Accessibility NOT authorized for osascript (error " & (errNum as text) & "): " & errMsg
	end try
end probeAX

-- ---------------------------------------------------------------------------
-- Snapshot the whole ChargeGarden accessibility tree into plain lists so later
-- queries never hold live element references (which can dangle).
-- Row layout: {role, name, description, help, value, x, y, w, h}
-- ---------------------------------------------------------------------------
on axSnap()
	set snapshotRows to {}
	tell application "System Events"
		tell process APP_NAME
			set elems to entire contents
			repeat with e in elems
				set r to ""
				set nm to ""
				set ds to ""
				set hp to ""
				set vl to ""
				try
					set r to (role of e) as text
				end try
				try
					set nm to (name of e) as text
				end try
				try
					set ds to (description of e) as text
				end try
				try
					set hp to (help of e) as text
				end try
				try
					set vl to (value of e) as text
				end try
				set px to 0
				set py to 0
				set ww to 0
				set hh to 0
				try
					set p to position of e
					set px to (item 1 of p) as integer
					set py to (item 2 of p) as integer
				end try
				try
					set s to size of e
					set ww to (item 1 of s) as integer
					set hh to (item 2 of s) as integer
				end try
				set end of snapshotRows to {r, nm, ds, hp, vl, px, py, ww, hh}
			end repeat
		end tell
	end tell
	return snapshotRows
end axSnap

-- Guard used by every query: probe first, then snapshot, with clean classification.
on rowsOrStatus()
	set p to probeAX()
	if p starts with "BLOCKED" then return {p, {}}
	try
		set rs to axSnap()
	on error errMsg number errNum
		return {"PRECOND|Accessibility tree unavailable for " & APP_NAME & " (error " & (errNum as text) & "): " & errMsg, {}}
	end try
	return {"", rs}
end rowsOrStatus

on rowText(r, idx)
	try
		return (item idx of r) as text
	on error
		return ""
	end try
end rowText

on rowNum(r, idx)
	try
		return (item idx of r) as integer
	on error
		return 0
	end try
end rowNum

on rowMatches(r, needle)
	repeat with idxRef in {2, 3, 4, 5}
		if (rowText(r, (contents of idxRef)) contains needle) then return true
	end repeat
	return false
end rowMatches

-- ---------------------------------------------------------------------------
-- tree [max] : diagnostic dump of the accessibility tree.
-- ---------------------------------------------------------------------------
on treeCmd(argv)
	set g to rowsOrStatus()
	set statusLine to item 1 of g
	if statusLine is not "" then return statusLine
	set rs to item 2 of g
	set lim to 400
	if (count of argv) >= 2 then set lim to (item 2 of argv) as integer
	set out to "DATA|" & (count of rs) & " elements (showing up to " & (lim as text) & ")"
	set i to 0
	repeat with r in rs
		set i to i + 1
		if i > lim then exit repeat
		set out to out & linefeed & "ROW|" & rowText(r, 1) & tab & rowText(r, 2) & tab & rowText(r, 3) & tab & rowText(r, 4) & tab & "(" & (rowNum(r, 6) as text) & "," & (rowNum(r, 7) as text) & ")" & tab & (rowNum(r, 8) as text) & "x" & (rowNum(r, 9) as text)
	end repeat
	return out
end treeCmd

-- ---------------------------------------------------------------------------
-- find <needle> : diagnostic search over name/description/help/value.
-- ---------------------------------------------------------------------------
on findCmd(argv)
	if (count of argv) < 2 then return "PRECOND|usage: find <needle>"
	set needle to item 2 of argv
	set g to rowsOrStatus()
	set statusLine to item 1 of g
	if statusLine is not "" then return statusLine
	set rs to item 2 of g
	set out to "DATA|elements matching '" & needle & "'"
	repeat with r in rs
		if rowMatches(r, needle) then
			set out to out & linefeed & "ROW|" & rowText(r, 1) & tab & rowText(r, 2) & tab & rowText(r, 3) & tab & rowText(r, 4) & tab & "(" & (rowNum(r, 6) as text) & "," & (rowNum(r, 7) as text) & ")" & tab & (rowNum(r, 8) as text) & "x" & (rowNum(r, 9) as text)
		end if
	end repeat
	return out
end findCmd

-- ---------------------------------------------------------------------------
-- state <key> : machine-readable current UI state.
--   popoverOpen | quitCount | editMode | order
-- ---------------------------------------------------------------------------
-- The open check only needs one control's help text. Avoid collecting every
-- property of the menu bar and popover before looking for that control.
on popoverState()
	set permission to probeAX()
	if permission starts with "BLOCKED" then return permission
	try
		tell application "System Events"
			set appElements to entire contents of process APP_NAME
			repeat with candidate in appElements
				set uiElement to contents of candidate
				try
					if role of uiElement is "AXButton" then
						set buttonHelp to help of uiElement
						if buttonHelp is not missing value then
							if buttonHelp contains "Open Dashboard and Settings" or buttonHelp contains "Press and hold to edit the popover" then return "DATA|true"
						end if
					end if
				end try
			end repeat
		end tell
	on error errMsg number errNum
		return "PRECOND|Popover controls unavailable (error " & (errNum as text) & "): " & errMsg
	end try
	return "DATA|false"
end popoverState

on stateCmd(argv)
	if (count of argv) < 2 then return "PRECOND|usage: state <popoverOpen|dashboardOpen|quitCount|editMode|order>"
	set wantedKey to item 2 of argv
	if wantedKey is "popoverOpen" then return popoverState()
	set g to rowsOrStatus()
	set statusLine to item 1 of g
	if statusLine is not "" then return statusLine
	set rs to item 2 of g

	if wantedKey is "dashboardOpen" then
		set found to false
		repeat with r in rs
			if (rowText(r, 2) is "Dashboard") and (rowText(r, 1) contains "text") then set found to true
		end repeat
		return "DATA|" & (found as text)
	end if

	if wantedKey is "quitCount" then
		set cnt to 0
		repeat with r in rs
			set role to rowText(r, 1)
			if (role contains "button") and (rowText(r, 2) is "Quit") then set cnt to cnt + 1
		end repeat
		return "DATA|" & (cnt as text)
	end if

	if wantedKey is "editMode" then
		-- Popover edit mode shows an "Add Widgets" card and a "Done" button.
		set editing to false
		repeat with r in rs
			if (rowText(r, 2) contains "Add Widgets") then set editing to true
		end repeat
		if not editing then
			set popoverOpen to false
			repeat with r in rs
				if (rowText(r, 4) contains "Press and hold to edit the popover") then set popoverOpen to true
			end repeat
			if popoverOpen then
				repeat with r in rs
					if ((rowText(r, 1) contains "button") and (rowText(r, 2) is "Done")) then set editing to true
				end repeat
			end if
		end if
		return "DATA|" & (editing as text)
	end if

	if wantedKey is "order" then
		return orderSignature(rs)
	end if

	return "PRECOND|unknown state key: " & key
end stateCmd

-- Build a positional signature of dashboard/popover widgets using the "Drag to
-- reorder" handles and the nearest text just below each handle (the card title).
on orderSignature(rs)
	set handles to {}
	repeat with r in rs
		if (rowText(r, 2) contains "Drag to reorder") then set end of handles to r
	end repeat
	if (count of handles) is 0 then return "PRECOND|no 'Drag to reorder' handles found (enter Edit layout / Edit popover first)"

	set pairs to {}
	repeat with h in handles
		set hx to rowNum(h, 6)
		set hy to rowNum(h, 7)
		set hh to rowNum(h, 9)
		set hcy to hy + (hh / 2)
		set best to ""
		set bestdy to 1000000
		repeat with r in rs
			set ry to rowNum(r, 7)
			set rh to rowNum(r, 9)
			set rcy to ry + (rh / 2)
			set dy to rcy - hcy
			set nm2 to rowText(r, 2)
			if (dy > 2) and (dy < 70) and (dy < bestdy) and (nm2 is not "") and (nm2 does not contain "Drag to reorder") and (nm2 is not "Quit") and (nm2 does not contain "energy impact") then
				set best to nm2
				set bestdy to dy
			end if
		end repeat
		if best is "" then set best to "(untitled)"
		set end of pairs to {hx, hy, best}
	end repeat

	-- Sort by y, then x (simple insertion sort).
	set i to 2
	repeat while i <= (count of pairs)
		set j to i
		repeat while j > 1
			set a to item j of pairs
			set b to item (j - 1) of pairs
			set ay to item 2 of a
			set byVal to item 2 of b
			set swapIt to false
			if ay < byVal then
				set swapIt to true
			else if ay = byVal and (item 1 of a) < (item 1 of b) then
				set swapIt to true
			end if
			if swapIt then
				set item j of pairs to b
				set item (j - 1) of pairs to a
				set j to j - 1
			else
				set j to 0
			end if
		end repeat
		set i to i + 1
	end repeat

	set sig to ""
	repeat with p in pairs
		set sig to sig & (item 3 of p) & " > "
	end repeat
	return "DATA|" & sig
end orderSignature

-- ---------------------------------------------------------------------------
-- point <key> : screen coordinates (DATA|x,y) for a mouse action.
--   energy | hold | handle:1 | handle:2 | handle:3
-- ---------------------------------------------------------------------------
on pointCmd(argv)
	if (count of argv) < 2 then return "PRECOND|usage: point <energy|hold|handle:N>"
	set wantedKey to item 2 of argv
	set g to rowsOrStatus()
	set statusLine to item 1 of g
	if statusLine is not "" then return statusLine
	set rs to item 2 of g

	if wantedKey is "energy" then
		-- The Energy row's LevelBar has an accessibility label ending in "energy impact".
		set chosen to missing value
		repeat with r in rs
			if (rowMatches(r, "energy impact")) then
				set chosen to r
				exit repeat
			end if
		end repeat
		if chosen is missing value then
			-- Fallback: card title "Apps Using Significant Energy", hover just below it.
			repeat with r in rs
				if (rowMatches(r, "Apps Using Significant Energy")) then
					set cx to rowNum(r, 6) + (rowNum(r, 8) / 2)
					set cy to rowNum(r, 7) + rowNum(r, 9) + 30
					return "DATA|" & ((cx as integer) as text) & "," & ((cy as integer) as text)
				end if
			end repeat
			return "PRECOND|no Energy row or 'Apps Using Significant Energy' card found (open Dashboard with the High Usage Apps widget)"
		end if
		return pointData(chosen)
	end if

	if wantedKey is "hold" then
		-- Bottom-edge grabber: help "Press and hold to edit the popover"; otherwise the
		-- bottom-most element named "Edit popover" with the button role.
		set chosen to missing value
		repeat with r in rs
			if (rowText(r, 4) contains "Press and hold to edit the popover") then
				set chosen to r
				exit repeat
			end if
		end repeat
		if chosen is missing value then
			set bestY to -1
			repeat with r in rs
				if (rowText(r, 2) is "Edit popover") and (rowText(r, 1) contains "button") then
					if (rowNum(r, 7) > bestY) then
						set chosen to r
						set bestY to rowNum(r, 7)
					end if
				end if
			end repeat
		end if
		if chosen is missing value then return "PRECOND|popover bottom edge ('Edit popover' / 'Press and hold to edit the popover') not found — open the popover first"
		return pointData(chosen)
	end if

	if key starts with "handle:" then
		set nStr to text 8 thru -1 of key
		set n to (nStr as integer)
		set handles to {}
		repeat with r in rs
			if (rowText(r, 2) contains "Drag to reorder") then set end of handles to r
		end repeat
		if (count of handles) is 0 then return "PRECOND|no 'Drag to reorder' handles found (enter Edit layout / Edit popover first)"
		if n < 1 or n > (count of handles) then return "PRECOND|handle index out of range: " & nStr
		-- Sort handles top-to-bottom, left-to-right for stable numbering.
		set i to 2
		repeat while i <= (count of handles)
			set j to i
			repeat while j > 1
				set a to item j of handles
				set b to item (j - 1) of handles
				set ay to rowNum(a, 7)
				set byVal to rowNum(b, 7)
				set swapIt to false
				if ay < byVal then
					set swapIt to true
				else if ay = byVal and rowNum(a, 6) < rowNum(b, 6) then
					set swapIt to true
				end if
				if swapIt then
					set item j of handles to b
					set item (j - 1) of handles to a
					set j to j - 1
				else
					set j to 0
				end if
			end repeat
			set i to i + 1
		end repeat
		return pointData(item n of handles)
	end if

	return "PRECOND|unknown point key: " & key
end pointCmd

on pointData(r)
	set cx to rowNum(r, 6) + (rowNum(r, 8) / 2)
	set cy to rowNum(r, 7) + (rowNum(r, 9) / 2)
	return "DATA|" & ((cx as integer) as text) & "," & ((cy as integer) as text)
end pointData

-- ---------------------------------------------------------------------------
-- click <button name> : press an already-identified AX button by exact name.
-- ---------------------------------------------------------------------------
on clickCmd(argv)
	if (count of argv) < 2 then return "PRECOND|usage: click <button name>"
	set nm to item 2 of argv
	set p to probeAX()
	if p starts with "BLOCKED" then return p
	try
		tell application "System Events"
			tell process APP_NAME
				set elems to entire contents
				repeat with e in elems
					try
						set ename to (name of e) as text
						set erole to (role of e) as text
						if ename is nm and erole contains "button" then
							click e
							return "PASS|clicked button '" & nm & "'"
						end if
					end try
				end repeat
			end tell
		end tell
	on error errMsg number errNum
		return "FAIL|click '" & nm & "' failed (error " & (errNum as text) & "): " & errMsg
	end try
	return "PRECOND|no button named '" & nm & "' found in " & APP_NAME
end clickCmd

-- ---------------------------------------------------------------------------
-- clickhelp <text> : click the first element whose AX help contains <text>.
-- Useful for icon-only buttons (e.g. the popover gear, help "Open Dashboard and Settings").
-- ---------------------------------------------------------------------------
on clickHelpCmd(argv)
	if (count of argv) < 2 then return "PRECOND|usage: clickhelp <help text>"
	set needle to item 2 of argv
	set p to probeAX()
	if p starts with "BLOCKED" then return p
	try
		tell application "System Events"
			tell process APP_NAME
				set elems to entire contents
				repeat with e in elems
					try
						set eh to (help of e) as text
						if eh contains needle then
							click e
							return "PASS|clicked element with help containing '" & needle & "'"
						end if
					end try
				end repeat
			end tell
		end tell
	on error errMsg number errNum
		return "FAIL|clickhelp '" & needle & "' failed (error " & (errNum as text) & "): " & errMsg
	end try
	return "PRECOND|no element with help containing '" & needle & "' found in " & APP_NAME
end clickHelpCmd

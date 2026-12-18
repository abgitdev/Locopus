on run sessionTTYs
	with timeout of 8 seconds
		tell application id "com.apple.Terminal"
			repeat with terminalWindow in windows
				repeat with terminalTab in tabs of terminalWindow
					if (tty of terminalTab) is in sessionTTYs then
						set windowID to id of terminalWindow
						set selected of terminalTab to true
						set miniaturized of window id windowID to false
						set frontmost of window id windowID to true
						activate
						return "shown"
					end if
				end repeat
			end repeat
		end tell
	end timeout
	return "missing"
end run

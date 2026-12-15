# Browser tab hygiene

When you open tabs in the user's Chrome via the local_chrome tool, close the tabs you opened once the task is done. Close only tabs whose URLs you opened — never close tabs the user opened themselves.

The reliable form loops per window (note: `close (every tab of every window whose ...)` looks like it works but silently closes nothing — the `whose` filter has to bind per window):

```sh
osascript <<'EOF'
tell application "Google Chrome"
  repeat with w in windows
    close (every tab of w whose URL contains "<url-substring>")
  end repeat
end tell
EOF
```

Match on the URLs you actually opened, and leave the user's own tabs alone.

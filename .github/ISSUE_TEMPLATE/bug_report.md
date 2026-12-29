---
name: Bug report
about: Report a bug or macOS compatibility issue in PadFlow
title: "[Bug]: "
labels: bug
assignees: ''
---

## Summary
A clear and concise description of what happened.

## Environment
- **PadFlow version:** e.g. `v1.0.0`
- **macOS version:** e.g. `macOS 15.3 (Sequoia)` / `macOS 26.x (Tahoe)`
- **Mac model:** e.g. `MacBook Pro 14" (M3)`
- **Trackpad:** Built-in / Magic Trackpad / Both
- **External monitor (if brightness-related):** Model & connection (USB-C / DisplayPort / HDMI)

## Steps to Reproduce
1. ...
2. ...
3. ...

## Expected vs. Actual Behavior
- **Expected:**
- **Actual:**

## Optional Diagnostic Logs
If relevant, run this command while reproducing the issue and paste the output below *(logs contain only categorical routing states — never raw touch coordinates or media titles)*:

```bash
log stream --predicate 'subsystem == "local.padflow"' --level info
```

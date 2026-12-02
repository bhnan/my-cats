This directory adapts the MIT-licensed SkyLightBridge from Nocta, itself based
on Lakr233's MIT-licensed SkyLightWindow:
https://github.com/aNasiusA/nocta/blob/main/Sources/LockScreen/SkyLightBridge.swift
https://github.com/Lakr233/SkyLightWindow

Local changes: expose the class to Stage and isolate it to the main actor;
report initialization failures and verify absolute-level readback. The Nocta
source declares SLSShowSpaces and the window-adoption function as returning an
error code. On macOS 27 those return values do not reliably indicate success;
we treat them as void and verify the window ordering separately. See the public
CGSInternal / yabai declarations and https://github.com/tgtools123/NUEM/issues/6.

The upstream URLs follow their current main branches rather than a fixed tag.
Review upstream changes and rerun the no-lock and MacBook tests when updating:
private macOS APIs are unsupported and their ABI can change.

Run `scripts/update-nocta-skylight.sh` to fetch the then-current upstream main
and reapply `local.patch` without fuzzy matching. The updater fails closed if
the safety adaptation no longer applies. Each update requires code review and
both the simulated and real-lock-screen tests before release.

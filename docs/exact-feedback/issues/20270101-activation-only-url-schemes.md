# Registered custom URL schemes always go to navigation

**Status:** Open
**Systems:** Apple URL activation
**Severity:** P3
**Date:** 2027-01-01

Registering an iOS URL scheme via the manifest makes the app available to the
system. Exact also translates the URL's authority and path to an in-app location
on both cold and warm delivery. A chat app wanted the system activation alone.
Finding the shared ingress and checking the packaging path took about four
minutes. A manifest option that discards a scheme at ingress would let the app
use the existing host unchanged.

# Provide a revocable in-memory image source

- Status: Open
- Systems: Apple host, image loading
- Severity: P3
- Author: Codex
- Date: 2027-01-01

A chat app wanted to render a private thumbnail held by an Apple native module.
The raster loader tests show that data URLs render in memory. That route puts
the image bytes in the renderer-facing view state. The app needs to replace a
thumbnail when access changes and keep its bytes out of state snapshots.

Looking through the image reference, renderer and loader tests took a few
minutes. The app deferred thumbnails. A documented native image provider that
resolves opaque handles and invalidates resolved images would cover this path.

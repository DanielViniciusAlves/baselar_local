# Baselar coding standards

Review-time guidance for judgement calls that lint, type checks, and tests cannot enforce. Apply these when reviewing a diff. Mechanical violations belong in an automated check, not here.

## Authentication and sessions

- Resolve identity during SSR and render auth-dependent UI from that state on first paint. Use `ClientOnly` only for UI that genuinely cannot render on the server; auth controls behind it appear late and leave users unable to act until hydration completes.
- Keep the server boundary authoritative. Middleware and server helpers validate with `getClaims()` or `getUser()`, and server routes resolve identity before reading or mutating data.
- Guard client-side navigation with global route middleware that reads the same auth state. Server middleware only runs on server requests; SPA transitions and back-forward cache restores do not re-check it.
- Accept post-auth redirect targets only when they resolve to an internal path. Prefer URL parsing and an origin check over string prefix tests, and cover the edge cases with tests.
- Read and write session cookies through the Supabase SDK or h3 helpers. Manual header parsing duplicates framework behavior and can throw on malformed input.
- Treat authentication and session changes as runtime changes: they need the auth smoke checks described in `AGENTS.md`.

## SSR and hydration

- Keep template-facing refs as top-level bindings or computed values, not nested composable properties.
- Keep the root layout free of client-only top-level awaits. Defer client initialization to an effect or plugin, or seed the state on the server.
- Fix server/client state divergence at the source so the SSR and hydration trees match.

## Server behavior

- Authenticated responses are private and non-cacheable.
- API authentication failures return 401 without revealing protected resource existence.
- New server routes and auth-dependent UI get a unit test for pure logic and a smoke check for the runtime flow.

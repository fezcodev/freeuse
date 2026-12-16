# FreeUse

- Read README.md and UPSTREAM.md before changing component boundaries. The imported engines are source, not submodules. Keep fixes in the engine that implements the behavior; do not substitute an installed global copy during development.
- Keep transport, lifecycle, and access policy in packages/bridge. Pass the engines' tool schemas and results through unchanged except for authorization. Do not weaken the desktop allowlist, hard-deny rules, live pause checks, or HTTP authentication.
- Keep development opt-in. No implicit service installation, default bridge config, browser registration, or changes to a user's running agents. Test with temporary configs and fake engines or disconnected sockets unless explicitly asked for a live test.
- Run npm test for JS changes. For native or packaging changes also run npm run build, npm run test:native, and npm run test:smoke on the relevant platform. Report which platforms were actually exercised.
- Keep source attribution and third-party licenses. Do not publish either package, push release tags, or run deployment steps as part of a routine change.

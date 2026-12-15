# 2.0.0

Dream 2.0 adds request body limits, caching validators and conditional requests for static files, a trailing-slash middleware, and automatic `HEAD` handling. It also changes some defaults and observable behavior.

### Changes and improvements
- **Breaking:** `Dream.run` and `Dream.serve` enforce a 10 MiB request body limit by default. Pass a larger `~max_body_size`, or `~max_body_size:max_int` to disable it. The limit is implemented by `Dream.body_size_limit`, which is also available as middleware (#456, #461).
- `Dream.router` now sends `HEAD` requests to matching `GET` routes, while explicit `Dream.head` routes keep precedence. Applications that relied on `HEAD` returning 404 must add explicit `Dream.head` routes (#460).
- **Breaking:** Route patterns with duplicate parameter names are rejected when the router is built (#484).
- **Breaking:** `Dream.with_site_prefix` was somewhat broken, especially in combination with wildcards. Now it stores a separate site prefix, automatically uses it for the default cookie path and prepends it to root-relative `Location` headers, and leaves wildcard prefixes alone. Use `Dream.site_prefix` when generating URLs for response bodies (#444).
- `Dream.static` accepts `GET` and `HEAD`, emits a content-derived `ETag` and `Last-Modified`, and may answer with `304 Not Modified`. It does not emit `Cache-Control`; freshness policy is left to the application (#454, #462, #483, #487).
- Empty request paths (`""`) are normalized to `"/"` (#464).
- `Dream.serve` now ignores `SIGPIPE` by default, like `Dream.run` already did. Both accept `~ignore_sigpipe:false` to opt out of the process-wide handler (#429).
- The bundled GraphiQL page loads JavaScript and CSS from esm.sh at runtime, and GraphiQL was updated to 6.x with local storage scoped by endpoint and default query. Deployments that restrict network access or set a Content Security Policy may need to allow esm.sh (#465, #466).
- Add `Dream.trailing_slash` middleware with `Strict`, `Drop`, `Append`, `Redirect_drop`, and `Redirect_append` policies (#463).
- Allow choosing the sub-log of `Dream.logger` with `?log` (#424), and let debug messages follow the initialized log level (#425).
- Use ISO 8601 / RFC 3339 timestamps in server logs (#394).
- Use `DREAM_PORT` as the default port when `~port` is not passed (#456, #461).
- Accept tab-indented EML templates (#427).
- Improve performance when using EML templates (#397).
- `Dream.split_target` gives `/` for an absolute-form target with an empty path, such as `http://h`, and `""` for an authority-form target, such as `www.example.com:80`, which has no path (#479).

### Packaging, docs, and CI
- **Breaking:** Require OCaml >= 4.13 (#459) and Dune >= 3.22 for the new cram tests (#396).
- Clean up dependencies, dropping `cstruct` (#445) and `emile` (#450) and build the GraphiQL page without `Str` (#446).
- Remove ReScript example as ReScript 12 no longer supports `.ml` files (#447).
- Add a cram test suite covering the examples (#396, #442, #469), expect tests (#485, #493), and comparative tests imported from other HTTP implementations' test suites (#478).
- Clean up CI (#457, #426, #458).

# 1.0.1

Dream 1.0.1 adds security hardening.

### Security fixes
- Parse `Cookie:` pairs at the first `=`, so values containing `=` are kept, and return cookies in header order (#476, #477).
- Validate `Set-Cookie` fields: reject empty cookie names, and check names, values, `Domain`, `Path`, `Expires`, `Max-Age`, the 4096-byte limit, `SameSite=None` without `Secure`, and the cookie name prefixes. Support the `__Http-` and `__Host-Http-` prefixes (#490, #495).
- Validate request and response header names and values. Invalid incoming headers are answered with `400 Bad Request`; invalid application headers raise `Invalid_argument` (#497).
- Percent-encode `Location` values that are not valid URI references, so they can no longer inject headers (#494).
- Serve only regular files from `Dream.from_filesystem`; devices and FIFOs now return `404 Not Found` (#480).
- Reject NUL bytes in static file paths (#496).
- Stop `Dream.from_form_urlencoded` from modifying its argument, which made `Dream.form` corrupt the cached request body on OCaml 5.5 (#488).
- Keep `associated_data` when falling back to an old secret during decryption, so key rotation no longer invalidates cookies, sessions, and CSRF tokens (#448).
- Keep all path components of a request target that begins with `//`, instead of letting `Uri` read the first component as a host and drop it (#449).

# 1.0.0

This release brings support for OCaml 5.5 and marks the completed transition to the camlworks organization and, with it, more active maintenance. 1.0.0 does not mean that Dream is feature complete or bug free, only that we use semantic versioning from now on. Stay tuned for more regular releases in the future!

### Additions and improvements
- Require an initialization call for `Dream.memory_sessions`. Fix `Dream.memory_sessions` when combined with `Dream.scope` (@boechat107, #385)
- Shut down server on SIGTERM/SIGINT even when running in docker (@yawaramin, #406)
- Clean up socket file before binding to it if started as Unix socket server (@yawaramin, #407)
- Add `post_connect` option to `sql_pool` (@gahr, #422)
- Suppress EML template detection inside OCaml comments (@MavenRain, #431)

### Miscellaneous
- Move project to new camlworks organization (#417)
- Update dependencies and support OCaml 5.5 (@lthms, @bensmrs, #381, #415, #434, #439)
- Support latest Mirage version (@boechat107, @hannesm, #383, #393, #395)
- Improve documentation (@aantron, @sabine, @yawaramin, @funwithcthulhu, @blendux, #372, #391, #403, #404, #423, #433)
- Improve examples (@asymmetric, @mostafatouny, @yotamN, @yawaramin, #366, #370, #379, #380, #386, #405)
- CI fixes (#416, #418, #435)

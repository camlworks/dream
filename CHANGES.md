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

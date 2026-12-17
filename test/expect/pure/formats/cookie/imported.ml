(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

(* Cookie test vectors adapted from the test suites of other web frameworks and
   standard libraries. Each expectation below records Dream's current behavior;
   when the upstream suite expects something different, an "Upstream:" comment
   says what it expects. Each test starts with an "Origin:" comment naming the
   upstream test and line it comes from, or saying that it was added for Dream.

   Sources (inputs adapted, not code copied):

   - Go net/http, src/net/http/cookie_test.go (BSD-3-Clause)
     https://github.com/golang/go/blob/5e9534e62225b2f58f3b4b3d410e63f29f6566f5/src/net/http/cookie_test.go
   - jshttp/cookie 2.0.2, src/parse-cookie.spec.ts and
     src/stringify-set-cookie.spec.ts (MIT)
     https://github.com/jshttp/cookie/tree/a437ef03993af559900010f62c294647589c29db/src
   - Werkzeug, tests/test_http.py (BSD-3-Clause)
     https://github.com/pallets/werkzeug/blob/0f43c6ebd426039e4b99ec22535c2c8a2ec2f69f/tests/test_http.py
   - CPython, Lib/test/test_http_cookies.py (PSF-2.0)
     https://github.com/python/cpython/blob/59829477e0b03008c23e6901d655a1e9b0bb2c62/Lib/test/test_http_cookies.py *)

let parse string =
  string
  |> Dream.from_cookie
  |> List.map (fun (name, value) -> Printf.sprintf "%S=%S" name value)
  |> String.concat "; "
  |> Printf.printf "[%s]\n"

let show = Printf.printf "%S\n"

let show_or_exn f =
  match f () with
  | header -> show header
  | exception Invalid_argument message ->
    Printf.printf "Invalid_argument %S\n" message

(* Parsing Cookie: headers. *)

(* Origin: Go cookie_test.go, TestParseCookie (L742), lines L750-L778. *)
let%expect_test _ =
  parse "Cookie-1=v$1";
  parse "Cookie-1=v$1;c2=v2";
  parse "k1=";
  parse "equal-not-found";
  parse "=v1";
  parse "k1=\\";
  [%expect
    {|
    ["Cookie-1"="v$1"]
    ["Cookie-1"="v$1"; "c2"="v2"]
    ["k1"=""]
    []
    []
    ["k1"="\\"]
    |}]
(* Upstream (Go): "=v1" (empty name), "equal-not-found" (no '='), and a value
     of a single backslash (not a cookie-octet) are errors. Dream drops "=v1"
     and "equal-not-found" too, as it drops any piece with no name. No action
     on the backslash: the application receives it as sent, and it cannot be
     read as another cookie. *)

(* Origin: Go cookie_test.go, readCookiesTests (L439). *)
let%expect_test _ =
  parse "Cookie-1=\"v$1\"; c2=\"v2\"";
  parse "Cookie-1=\"v$1\"; c2=v2;";
  [%expect
    {|
    ["Cookie-1"="\"v$1\""; "c2"="\"v2\""]
    ["Cookie-1"="\"v$1\""; "c2"="v2"]
    |}]
(* Upstream (Go): quotes around values are stripped. No action: a user agent
     returns a cookie-value as it received it in Set-Cookie (RFC 10025 §4.2.2),
     quotes included, and Dream.to_set_cookie sends a quoted value as given,
     so values round-trip. Go, Werkzeug and CPython strip the quotes because
     their serializers add them; Dream's raises Invalid_argument instead. *)

(* Origin: Go cookie_test.go, TestParseCookie (L782) and readCookiesTests
   (L499): at most defaultCookieMaxNum = 3000 cookies are accepted. *)
let%expect_test _ =
  let header = String.concat ";" (List.init 3001 (fun _ -> "a=")) in
  Printf.printf "%i\n" (List.length (Dream.from_cookie header));
  [%expect {| 3001 |}]
(* Upstream (Go): more than defaultCookieMaxNum = 3000 cookies makes
     ParseCookie fail with errCookieNumLimitExceeded and readCookies return no
     cookies. No action: RFC 10025 §6.1 asks a user agent to store at least
     3000 cookies in total, which does not limit how many a Cookie header may
     carry; a server bounds the header's size instead. *)

(* Origin: jshttp/cookie parse-cookie.spec.ts, L15-L74 and L93. *)
let%expect_test _ =
  parse "foo=bar";
  parse "FOO    = bar;   baz  =   raz";
  parse " \t ";
  parse "foo=; bar=";
  parse "f=;b=";
  parse "email=%20%22%2c%3b%2f";
  parse "  foo  =  \"bar\"  ";
  parse " foo = \" a b c \" ";
  parse " = bar ";
  parse "   =   ";
  parse "\tfoo\t=\tbar\t";
  parse "foo=%1;bar=bar";
  parse "foo=bar;fizz  ;  buzz";
  parse "  fizz; foo=  bar";
  parse "toString=foo;valueOf=bar";
  [%expect
    {|
    ["foo"="bar"]
    ["FOO"="bar"; "baz"="raz"]
    []
    ["foo"=""; "bar"=""]
    ["f"=""; "b"=""]
    ["email"="%20%22%2c%3b%2f"]
    ["foo"="\"bar\""]
    ["foo"="\" a b c \""]
    []
    []
    ["foo"="bar"]
    ["foo"="%1"; "bar"="bar"]
    ["foo"="bar"]
    ["foo"="bar"]
    ["toString"="foo"; "valueOf"="bar"]
    |}]
(* Upstream (jshttp): values are percent-decoded by default, and " = bar "
     and "   =   " give a cookie with the empty name. No action on decoding:
     Dream returns raw values (see Dream.from_cookie and Dream.all_cookies), so
     an application decodes whatever encoding it chose when setting them. No
     action on empty names either: Dream drops them on purpose, as Go does:
     servers MUST NOT produce nameless cookies (RFC 10025 §4.1.1), and
     Dream.to_set_cookie refuses to. *)

(* Origin: CPython test_http_cookies.py, test_unquote (L110). *)
let%expect_test _ =
  parse "a=\"b=\\\"\"";
  [%expect {| ["a"="\"b=\\\"\""] |}]
(* Upstream (CPython): the value of a is "b=\"" once unquoted. No action:
     values are returned as sent, quotes included (see Go's readCookiesTests
     above). *)

(* Origin: Werkzeug test_http.py, test_parse_cookie (L380). *)
let%expect_test _ =
  parse
    "dismiss-top=6; CP=null*; PHPSESSID=0a539d42abc001cdc762809248d4beed;a=42; \
     b=\"\\\";\"; ; fo234{=bar;blub=Blah; \
     \"__Secure-c\"=d;==__Host-eq=bad;__Host-eq=good;";
  [%expect
    {| ["dismiss-top"="6"; "CP"="null*"; "PHPSESSID"="0a539d42abc001cdc762809248d4beed"; "a"="42"; "b"="\"\\\""; "fo234{"="bar"; "blub"="Blah"; "\"__Secure-c\""="d"; "__Host-eq"="good"] |}]
(* Upstream (Werkzeug): the quoted name "__Secure-c" and "==__Host-eq=bad"
     are dropped, as a guard against cookie prefix spoofing, and b is
     "\";". No action on the names: neither yields a cookie named
     __Secure-c or __Host-eq, since the first keeps its quotes and the second
     is split at its first '=', gets the empty name and is dropped. No action on
     b either: values are returned as sent, quotes included (see Go's
     readCookiesTests above). *)

(* Origin: Werkzeug test_http.py, test_cookie_quoting (L433) and
   test_parse_set_cookie_directive (L436). *)
let%expect_test _ =
  parse "foo=\"foo\\054bar\"";
  parse "foo=\"?foo\"; version=\"0.1\";";
  [%expect
    {|
    ["foo"="\"foo\\054bar\""]
    ["foo"="\"?foo\""; "version"="\"0.1\""]
    |}]
(* Upstream (Werkzeug): values are unquoted and octal escapes decoded:
     foo="foo,bar", then foo="?foo" and version="0.1". No action on
     unquoting: values are returned as sent (see Go's readCookiesTests
     above). The octal escapes need no action either: they are a Python
     convention, not part of RFC 10025. *)

(* Origin: Werkzeug test_http.py, test_cookie_unicode_key_value (L452). The
   upstream string is the Latin-1 reading of these UTF-8 bytes. *)
let%expect_test _ =
  parse "\xf0\x9f\x8d\xaa=\xf0\x9f\x90\xad";
  [%expect {| ["\240\159\141\170"="\240\159\144\173"] |}]

(* Origin: CPython test_http_cookies.py, test_basic (L15-L42). Only the
   name=value parts are portable: CPython also reads Set-Cookie attributes
   from these strings. *)
let%expect_test _ =
  parse "chips=ahoy; vienna=finger";
  parse "keebler=\"E=mc2; L=\\\"Loves\\\"; fudge=;\"";
  parse "key:term=value:term";
  parse "a=b; c=[; d=r; f=h";
  [%expect
    {|
    ["chips"="ahoy"; "vienna"="finger"]
    ["keebler"="\"E=mc2"; "L"="\\\"Loves\\\""; "fudge"=""]
    ["key:term"="value:term"]
    ["a"="b"; "c"="["; "d"="r"; "f"="h"]
    |}]
(* Upstream (CPython): the quoted keebler value spans the ';' and is one
     cookie. No action: a cookie-value cannot contain ';', even quoted (RFC
     10025 §4.1.1), so a conforming server never sends one. *)

(* Origin: CPython test_http_cookies.py, test_extra_spaces (L258). *)
let%expect_test _ =
  parse "eggs  =  scrambled  ;  secure  ;  path  =  bar   ; foo=foo   ";
  [%expect {| ["eggs"="scrambled"; "path"="bar"; "foo"="foo"] |}]
(* Upstream (CPython): "path=bar" and "secure" are parsed as attributes of
     the "eggs" cookie, so only "eggs" and "foo" are cookies. No action:
     from_cookie parses a Cookie: header, which has no attributes; a bare
     "secure" has no '=' and is ignored, and "path=bar" is a cookie pair. *)

(* Origin: CPython test_http_cookies.py, test_invalid_cookies (L293) and
   test_illegal_chars (L317). *)
let%expect_test _ =
  parse "]foo=x";
  parse "[foo=x";
  parse "blah]foo=x";
  parse "Set-Cookie: foo=bar";
  parse "a=b; c,d=e";
  [%expect
    {|
    ["]foo"="x"]
    ["[foo"="x"]
    ["blah]foo"="x"]
    ["Set-Cookie: foo"="bar"]
    ["a"="b"; "c,d"="e"]
    |}]
(* Upstream (CPython): all rejected entirely. No action: these names are not
     tokens (RFC 10025 §4.1.1), but the application receives them as sent, and
     none can be read as another cookie. *)

(* Serializing Set-Cookie: values. *)

(* Origin: Go cookie_test.go, writeSetCookiesTests (L20), cookies 1-11 and
   13-16 (L25-L87). Go orders attributes differently; the order has no
   meaning. Dream has no Partitioned attribute, so cookie-16 omits it. No
   action on Partitioned: it is a feature Dream does not offer. *)
let%expect_test _ =
  show_or_exn (fun () -> Dream.to_set_cookie "cookie-1" "v$1");
  show_or_exn (fun () -> Dream.to_set_cookie "cookie-2" "two" ~max_age:3600.);
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-3" "three" ~domain:".example.com");
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-4" "four" ~path:"/restricted/");
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-5" "five" ~domain:"wrong;bad.abc");
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-6" "six" ~domain:"bad-.abc");
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-7" "seven" ~domain:"127.0.0.1");
  show_or_exn (fun () -> Dream.to_set_cookie "cookie-8" "eight" ~domain:"::1");
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-9" "expiring" ~expires:1257894000.);
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-10" "expiring-1601" ~expires:(-11644469939.));
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-11" "invalid-expiry" ~expires:(-11676092339.));
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-13" "samesite-lax" ~same_site:`Lax);
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-14" "samesite-strict" ~same_site:`Strict);
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-15" "samesite-none" ~same_site:`None);
  show_or_exn (fun () ->
      Dream.to_set_cookie "cookie-16" "partitioned" ~same_site:`None
        ~secure:true ~path:"/");
  [%expect
    {|
    "cookie-1=v$1"
    "cookie-2=two; Max-Age=3600"
    "cookie-3=three; Domain=example.com"
    "cookie-4=four; Path=/restricted/"
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"wrong;bad.abc\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"bad-.abc\""
    "cookie-7=seven; Domain=127.0.0.1"
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"::1\""
    "cookie-9=expiring; Expires=Tue, 10 Nov 2009 23:00:00 GMT"
    "cookie-10=expiring-1601; Expires=Mon, 01 Jan 1601 01:01:01 GMT"
    "cookie-11=invalid-expiry; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "cookie-13=samesite-lax; SameSite=Lax"
    "cookie-14=samesite-strict; SameSite=Strict"
    Invalid_argument "Dream.to_set_cookie: SameSite=None requires the Secure attribute"
    "cookie-16=partitioned; Path=/; Secure; SameSite=None" |}]
(* Upstream (Go): invalid domains ("wrong;bad.abc", "bad-.abc", "::1") are
     omitted, cookie-11's Expires, before 1601, is omitted, and cookie-15 is
     sent without Secure. No action: Dream raises Invalid_argument for the
     invalid domains (RFC 10025 §4.1.1) and for SameSite=None without Secure,
     which makes user agents ignore the cookie (§5.7), and clamps cookie-11's
     Expires to 1601, so that it still deletes the cookie. *)

(* Origin: Go cookie_test.go, writeSetCookiesTests (L92-L152): special values,
   the empty value, and invalid names. *)
let%expect_test _ =
  show_or_exn (fun () -> Dream.to_set_cookie "special-1" "a z");
  show_or_exn (fun () -> Dream.to_set_cookie "special-2" " z");
  show_or_exn (fun () -> Dream.to_set_cookie "special-3" "a ");
  show_or_exn (fun () -> Dream.to_set_cookie "special-4" " ");
  show_or_exn (fun () -> Dream.to_set_cookie "special-5" "a,z");
  show_or_exn (fun () -> Dream.to_set_cookie "special-6" ",z");
  show_or_exn (fun () -> Dream.to_set_cookie "special-7" "a,");
  show_or_exn (fun () -> Dream.to_set_cookie "special-8" ",");
  show_or_exn (fun () -> Dream.to_set_cookie "empty-value" "");
  show_or_exn (fun () -> Dream.to_set_cookie "\t" "");
  show_or_exn (fun () -> Dream.to_set_cookie "\r" "");
  show_or_exn (fun () -> Dream.to_set_cookie "a\nb" "v");
  show_or_exn (fun () -> Dream.to_set_cookie "a\rb" "v");
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"a z\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \" z\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"a \""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \" \""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"a,z\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \",z\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"a,\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \",\""
    "empty-value="
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"\\t\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"\\r\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"a\\nb\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"a\\rb\"" |}]
(* Upstream (Go): values containing a space or comma are double-quoted;
     cookies with invalid names are not emitted at all. No action: Dream
     raises Invalid_argument for both (RFC 10025 §4.1.1). *)

(* Origin: Go cookie_test.go, TestCookieSanitizeValue (L555) and
   TestCookieSanitizePath (L591). *)
let%expect_test _ =
  show_or_exn (fun () -> Dream.to_set_cookie "a" "foo;bar");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "foo\\bar");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "foo\"bar");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "\x00\x7e\x7f\x80");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~path:"/path with space/");
  show_or_exn (fun () ->
      Dream.to_set_cookie "a" "b" ~path:"/just;no;semicolon\x00orstuff/");
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"foo;bar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"foo\\\\bar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"foo\\\"bar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"\\000~\\127\\128\""
    "a=b; Path=/path with space/"
    Invalid_argument "Dream.to_set_cookie: invalid cookie path \"/just;no;semicolon\\000orstuff/\"" |}]
(* Upstream (Go): invalid bytes are removed: cookie values drop ';', '\',
     '"', controls and non-ASCII; cookie paths drop ';', controls and
     non-ASCII. No action: Dream raises Invalid_argument instead (RFC 10025
     §4.1.1). *)

(* Origin: jshttp/cookie stringify-set-cookie.spec.ts, "should URL-encode
   value" (L15) and "should pass through roundtrip-safe cookie-octet values"
   (L24). *)
let%expect_test _ =
  show_or_exn (fun () -> Dream.to_set_cookie "foo" "bar +baz");
  show_or_exn (fun () ->
      Dream.to_set_cookie "foo"
        "!#$&'()*+-./0123456789:<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[]^_`abcdefghijklmnopqrstuvwxyz{|}~");
  [%expect
    {xxx|
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"bar +baz\""
    "foo=!#$&'()*+-./0123456789:<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[]^_`abcdefghijklmnopqrstuvwxyz{|}~" |xxx}]
(* Upstream (jshttp): "bar +baz" is percent-encoded by default. No action: Dream
     raises Invalid_argument for it, since a space is not a cookie-octet (RFC
     10025 §4.1.1). *)

(* Origin: jshttp/cookie stringify-set-cookie.spec.ts, invalid names (L76),
   values (L147), domains (L103) and paths (L240). *)
let%expect_test _ =
  List.iter
    (fun name -> show_or_exn (fun () -> Dream.to_set_cookie name "v"))
    ["foo\n"; "foo\xe2\xa0\x8a"; "foo=bar"; "foo;bar"; "foo bar"; "foo\tbar"];
  List.iter
    (fun value -> show_or_exn (fun () -> Dream.to_set_cookie "foo" value))
    ["+\n"; "foo bar"; "foo\tbar"; "foo;bar"; "foo\xe2\xa0\x8a"];
  List.iter
    (fun domain ->
      show_or_exn (fun () -> Dream.to_set_cookie "foo" "bar" ~domain))
    [
      "example.com\n";
      "sub.example.com\x00";
      "my site.org";
      "domain..com";
      "example.com; Path=/";
      "example.com /* inject a comment */";
    ];
  List.iter
    (fun path -> show_or_exn (fun () -> Dream.to_set_cookie "foo" "bar" ~path))
    [
      "/\n";
      "/foo\x00";
      "/path/with\rnewline";
      "/; Path=/sensitive-data";
      "/login\"><script>alert(1)</script>";
    ];
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"foo\\n\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"foo\\226\\160\\138\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"foo=bar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"foo;bar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"foo bar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"foo\\tbar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"+\\n\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"foo bar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"foo\\tbar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"foo;bar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"foo\\226\\160\\138\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"example.com\\n\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"sub.example.com\\000\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"my site.org\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"domain..com\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"example.com; Path=/\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"example.com /* inject a comment */\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie path \"/\\n\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie path \"/foo\\000\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie path \"/path/with\\rnewline\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie path \"/; Path=/sensitive-data\""
    "foo=bar; Path=/login\"><script>alert(1)</script>" |}]
(* Upstream (jshttp): every input in this test throws. Dream raises
     Invalid_argument for all of them but the last path. No action on that
     one: it consists of av-octets (RFC 10025 §4.1.1) and cannot inject an
     attribute. *)

(* Origin: jshttp/cookie stringify-set-cookie.spec.ts, "with expires option"
   (L158-L198): an invalid date, years outside 1601-9999 (L168), years inside
   (L179), and a fractional second (L190). Each timestamp is Jan 1 of the
   year, UTC. *)
let%expect_test _ =
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires:nan);
  List.iter
    (fun expires ->
      show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires))
    [
      -62198755200. (* -1 *);
      -62167219200. (* 0 *);
      -60620832000. (* 49 *);
      -60589296000. (* 50 *);
      -59989680000. (* 69 *);
      -59042995200. (* 99 *);
      -11676096000. (* 1600 *);
      253402300800. (* 10000 *);
    ];
  List.iter
    (fun expires ->
      show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires))
    [-11644473600. (* 1601 *); 0. (* 1970 *); 253370764800. (* 9999 *)];
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires:977653859.9);
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: invalid expiration date"
    "a=b; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "a=b; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "a=b; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "a=b; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "a=b; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "a=b; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "a=b; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "a=b; Expires=Fri, 31 Dec 9999 23:59:59 GMT"
    "a=b; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "a=b; Expires=Thu, 01 Jan 1970 00:00:00 GMT"
    "a=b; Expires=Fri, 01 Jan 9999 00:00:00 GMT"
    "a=b; Expires=Sun, 24 Dec 2000 10:30:59 GMT" |}]
(* Upstream (jshttp): an invalid date, and years before 1601 or after 9999,
     throw. No action: Dream raises Invalid_argument for the invalid date
     and clamps the other dates to 1601-9999, so that a past date still
     deletes the cookie. *)

(* Origin: jshttp/cookie stringify-set-cookie.spec.ts, "with maxAge option"
   (L202-L219). *)
let%expect_test _ =
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:infinity);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:3.14);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:1e21);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:1000.);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:0.);
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: invalid Max-Age inf"
    "a=b; Max-Age=3"
    "a=b; Max-Age=1000000000000000000000"
    "a=b; Max-Age=1000"
    "a=b; Max-Age=0" |}]
(* Upstream (jshttp): Infinity, 3.14 and 1e21 throw. Dream raises
     Invalid_argument for Infinity. No action on the others: Dream sends 3.14
     rounded down, and 1e21 as an integer, which a user agent reduces to its
     own limit (RFC 10025 §5.5). *)

(* Origin: Werkzeug test_http.py, test_dump_cookie (L397). Werkzeug defaults to
   Path=/, so it is passed explicitly where the upstream output has it. *)
let%expect_test _ =
  show_or_exn (fun () ->
      Dream.to_set_cookie "foo" "bar baz blub" ~max_age:360. ~http_only:true
        ~path:"/");
  show_or_exn (fun () -> Dream.to_set_cookie "key" "xxx/" ~path:"/");
  show_or_exn (fun () -> Dream.to_set_cookie "key" "xxx=");
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"bar baz blub\""
    "key=xxx/; Path=/"
    "key=xxx=" |}]
(* Upstream (Werkzeug): "bar baz blub" is double-quoted. No action: Dream
     raises Invalid_argument for it (RFC 10025 §4.1.1). *)

(* Origin: Werkzeug test_http.py, test_cookie_quoting (L430),
   test_cookie_domain_resolving (L439) and test_cookie_unicode_dumping
   (L443). *)
let%expect_test _ =
  show_or_exn (fun () -> Dream.to_set_cookie "foo" "?foo" ~path:"/");
  show_or_exn (fun () ->
      Dream.to_set_cookie "foo" "bar" ~domain:"\xe2\x98\x83.com" ~path:"/");
  show_or_exn (fun () -> Dream.to_set_cookie "foo" "\xe2\x98\x83" ~path:"/");
  [%expect
    {|
    "foo=?foo; Path=/"
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"\\226\\152\\131.com\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"\\226\\152\\131\"" |}]
(* Upstream (Werkzeug): the domain is IDNA-encoded (xn--n3h.com), and the
     value is octal-escaped: "\"\\342\\230\\203\"". No action: Dream raises
     Invalid_argument for both instead of encoding them. A non-ASCII Domain
     makes user agents ignore the cookie entirely (RFC 10025 §5.7, step 8), so
     the caller must pass an A-label (xn--n3h.com). A value must be
     cookie-octets (§4.1.1), which the caller can produce with
     Dream.to_base64url; octal escapes are a Python convention. *)

(* Origin: Werkzeug test_http.py, test_cookie_maxsize (L473). *)
let%expect_test _ =
  let show_size ?path name value =
    let name_and_value = String.length name + String.length value in
    match Dream.to_set_cookie ?path name value with
    | cookie ->
      Printf.printf "name+value=%i serialized=%i: accepted\n" name_and_value
        (String.length cookie)
    | exception Invalid_argument message ->
      Printf.printf "name+value=%i: Invalid_argument %S\n" name_and_value
        message
  in
  let value length = String.make length 'b' in
  (* Werkzeug's two sizes, with its default Path=/. Its values are
     "bar" * 1360 ^ "b" and "bar" * 1360 ^ "ba"; only the lengths matter. *)
  show_size ~path:"/" "foo" (value 4081);
  show_size ~path:"/" "foo" (value 4082);
  (* RFC 10025 §5.6 limits name + value to 4096 octets, so 4096 is accepted
     and 4097 is rejected. Attributes are not part of that sum: Path adds
     only to the serialized length and has its own 1024-octet limit. *)
  show_size "a" (value 4095);
  show_size ~path:"/" "a" (value 4095);
  show_size "a" (value 4096);
  [%expect
    {|
    name+value=4084 serialized=4093: accepted
    name+value=4085 serialized=4094: accepted
    name+value=4096 serialized=4097: accepted
    name+value=4096 serialized=4105: accepted
    name+value=4097: Invalid_argument "Dream.to_set_cookie: cookie name and value exceed 4096 bytes" |}]
(* Upstream (Werkzeug): the first serializes to 4093 bytes with its default
     "; Path=/"; the second to 4094 and triggers a "cookie is too large"
     warning. No action: user agents ignore a cookie whose name and value
     exceed 4096 octets, or an attribute value over 1024 octets (RFC 10025
     §5.6), so Dream.to_set_cookie raises Invalid_argument past those limits,
     as the 4097-octet case shows. The 4096-octet boundary cookie grows to
     4105 bytes with Path=/, so the whole Set-Cookie line may exceed 4096
     octets; user agents set their own count limits (§6.1). *)

(* Origin: CPython test_http_cookies.py, test_extended_encode (L174),
   test_comment_quoting (L323), test_set_secure_httponly_attrs (L205) and
   test_setter (L392). *)
let%expect_test _ =
  show_or_exn (fun () -> Dream.to_set_cookie "val" "some,funky;stuff");
  show_or_exn (fun () -> Dream.to_set_cookie "foo" "\xc2\xa9");
  show_or_exn (fun () ->
      Dream.to_set_cookie "Customer" "WILE_E_COYOTE" ~secure:true
        ~http_only:true);
  show_or_exn (fun () -> Dream.to_set_cookie "foo bar" "v");
  show_or_exn (fun () -> Dream.to_set_cookie "foo@bar" "v");
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"some,funky;stuff\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"\\194\\169\""
    "Customer=WILE_E_COYOTE; Secure; HttpOnly"
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"foo bar\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"foo@bar\"" |}]
(* Upstream (CPython): "some,funky;stuff" becomes
     "\"some\\054funky\\073stuff\"", the value is "\"\\251\"", and the names
     "foo bar" and "foo@bar" are rejected. The octal escapes need no action
     (see above). Dream raises Invalid_argument for the invalid names and
     values (RFC 10025 §4.1.1). *)

(* Origin: not from an upstream suite; added for Dream. The full attribute
   set, and SameSite=None without Secure. *)
let%expect_test _ =
  show_or_exn (fun () ->
      Dream.to_set_cookie "c" "v" ~path:"/" ~domain:"example.com" ~expires:0.
        ~max_age:3600. ~secure:true ~http_only:true ~same_site:`Lax);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~same_site:`None);
  [%expect
    {|
    "c=v; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=3600; Domain=example.com; Path=/; Secure; HttpOnly; SameSite=Lax"
    Invalid_argument "Dream.to_set_cookie: SameSite=None requires the Secure attribute" |}]

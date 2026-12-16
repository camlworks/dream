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
